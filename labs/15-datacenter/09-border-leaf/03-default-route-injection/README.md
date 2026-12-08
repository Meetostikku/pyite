# Default route injection into the EVPN fabric

## Scenario

`h1` can now reach partner subnet `203.0.113.0/24`, but `wan1` also hosts a simulated Internet service at `198.51.100.1/32` that is not advertised as a specific prefix—so `h1` gets `Destination Net Unreachable`. Rather than flooding hundreds of thousands of external prefixes into every compute leaf, you originate a single default route (`0.0.0.0/0`) from `wan1` and inject it into Ethernet Virtual Private Network (EVPN) Route Type 5 via `border1`.

| Node | Role | Change in this lab |
|------|------|--------------------|
| `wan1` (FRRouting, Autonomous System (AS) `65200`) | External Wide Area Network (WAN) Router | Originate `0.0.0.0/0` toward `10.0.100.0` |
| `border1` (SR Linux) | Border Leaf | Permit `0.0.0.0/0` in `prefix-set wan-prefixes` |
| `leaf1` (SR Linux) | Compute Leaf | Install `0.0.0.0/0` in `tenant-a` via `bgp-evpn` |

## Concepts for this lab

In lab 2 `border1` re-originated `203.0.113.0/24` from `wan1` into EVPN Route Type 5 (`dc-reading-evpn-irb-border` covers the full border leaf architecture). Here you replace full external tables with **dynamic default-route injection**.

### Protecting compute-leaf FIB scale with `0.0.0.0/0`

A production Internet or enterprise WAN edge router can hold a full Internet table, hundreds of thousands of IPv4 prefixes and growing every year, whereas a top-of-rack compute leaf's Longest Prefix Match (LPM) Forwarding Information Base (FIB) capacity depends on its model and forwarding profile and is often far smaller. Flooding every external prefix into every compute leaf exhausts switch memory and forces every rack switch to reprogram its hardware table whenever an external Internet route flaps, even though every external packet exits through the exact same border leaf anyway.

Dynamic default-route injection solves both scale and churn cleanly. On `wan1`, `neighbor 10.0.100.0 default-originate` advertises a single **`0.0.0.0/0`** prefix over External Border Gateway Protocol (eBGP) even when `wan1`'s own Routing Information Base (RIB) has no default route. Because `border1` enforces Request for Comments (RFC) 8212 §3 default-deny on eBGP and its `wan-prefixes` prefix-set currently matches only `203.0.113.0/24`, `border1` rejects `0.0.0.0/0` until you explicitly add `0.0.0.0/0 mask-length-range exact` to `wan-prefixes`.

Once `import-wan` accepts `0.0.0.0/0` into `tenant-a`'s active route table, `border1` automatically re-originates `0.0.0.0/0` as a single **EVPN Route Type 5** (RFC 9136 §4.4) over Layer 3 Virtual Extensible LAN Network Identifier (L3 VNI) `50000` with BGP next hop `10.255.0.12`. Compute leaf `leaf1` installs one FIB entry covering all unknown external destinations (including `198.51.100.1/32`).

Learning `0.0.0.0/0` dynamically from `wan1` is far safer than configuring a static default route on `border1` and redistributing it into EVPN. If the `border1–wan1` link or BGP session fails, `border1` withdraws `0.0.0.0/0` from EVPN immediately—letting compute leaves fail over cleanly to a second border leaf (`border2`) in redundant designs instead of silently blackholing tenant traffic into an isolated border switch.

```show
title: A learned default follows the WAN session
text: Simulated. 0.0.0.0/0 learned from wan1, then the border1–wan1 link fails.
tables:
  "leaf1: tenant-a":
    columns: [prefix, next hop]
    rows:
      - [192.168.10.0/24, local]
      - [0.0.0.0/0, "10.255.0.12 · VNI 50000"]
simulate:
  - caption: h1 sends to 198.51.100.1. leaf1 matches only the default and tunnels it to border1, which sends it on to wan1.
    send: [{path: [h1, leaf1, spine1, border1, wan1], label: "dst 198.51.100.1", color: "#e8590c"}]
  - caption: The border1–wan1 link fails. The eBGP session drops and the learned 0.0.0.0/0 leaves border1's tenant-a table.
    links: {border1:e1-3: down}
  - caption: With the route gone, border1 withdraws its Type 5 for 0.0.0.0/0. leaf1 stops sending external traffic toward a border leaf that has no way out; with a second border leaf, it would now use that one.
    send: [{path: [border1, spine2, leaf1], label: "WITHDRAW type 5 · 0/0", color: "#c92a2a"}]
    tables: {"leaf1: tenant-a": {del: [0.0.0.0/0]}}
```

Inside `leaf1`'s `tenant-a` FIB, `0.0.0.0/0` coexists cleanly with specific routes through standard Longest Prefix Match (LPM). Traffic to local subnet `192.168.10.0/24` or specific partner prefix `203.0.113.0/24` always matches its longer `/24` entry first, while any unknown external destination (such as `198.51.100.1`) falls through to `0.0.0.0/0` and encapsulates over L3 VNI `50000` toward `border1`. In a dual-border-leaf fabric, both `border1` and `border2` advertise `0.0.0.0/0` with distinct Route Distinguishers, letting compute leaves load-share outbound north-south traffic across both border leaves using Equal-Cost Multi-Path (ECMP) while keeping each compute leaf's FIB footprint to a single default prefix.

```show
title: Longest prefix match with a default in the table
text: Simulated. leaf1's tenant-a after this lab, and three packets from h1.
tables:
  "leaf1: tenant-a":
    columns: [prefix, next hop]
    rows:
      - [192.168.10.0/24, local irb0.10]
      - [203.0.113.0/24, "border1 · VNI 50000"]
      - [0.0.0.0/0, "border1 · VNI 50000"]
simulate:
  - caption: A packet for ext1, 203.0.113.10, matches both 203.0.113.0/24 and 0.0.0.0/0. The /24 is longer, so it wins.
    send: [{path: [h1, leaf1, spine1, border1, wan1, ext1], label: "dst 203.0.113.10 · /24", color: "#e8590c"}]
  - caption: A packet for 198.51.100.1 matches nothing more specific, so it falls through to 0.0.0.0/0, also toward border1.
    send: [{path: [h1, leaf1, spine2, border1, wan1], label: "dst 198.51.100.1 · /0", color: "#c2255c"}]
  - caption: Every external destination costs leaf1 a single FIB entry, however many routes wan1 holds.
```

<details class="deeper"><summary>Going deeper: what a default route hides, and designs with two border leaves</summary>

A default route trades information for table space: the compute leaf no longer knows *which* external destinations exist, only where to send everything it does not know. That trade has consequences worth knowing before you rely on it.

**The encoding.** A Type 5 default is an ordinary Type 5 route with Internet Protocol (IP) Prefix Length `0` and IP Prefix `0.0.0.0` (RFC 9136 §3.1). It carries the same route target, Router's MAC (RMAC) and L3 VNI as any other prefix in the tenant, so nothing on the receiving leaf treats it specially; longest-prefix match simply picks it last.

**What the leaf can no longer see.** If the WAN loses one external prefix but keeps sending the default, the compute leaf keeps tunnelling that traffic to the border leaf, which then drops it (and may return an Internet Control Message Protocol (ICMP) Destination Unreachable). Only the loss of the default itself moves traffic. A common middle ground is to import a few important external prefixes (partners, cloud on-ramps) as specifics and cover the rest with the default; this lab does exactly that with `203.0.113.0/24`.

**Two border leaves.** Each border learns its own default from its own WAN router and re-originates it with its own RD, so compute leaves see two Type 5 defaults with different next hops and can spread flows across them if multipath is enabled in the tenant's Virtual Routing and Forwarding (VRF) instance. Three things to watch:
- *Asymmetric return paths.* A flow can leave through `border1` and come back through `border2`. A stateful firewall that sees only one direction of a flow may drop it, so such designs either share firewall state or steer both directions through the same border.
- *A border that loses its WAN session.* Its own default disappears, so it may import the other border's Type 5 default and forward through the fabric to it. That is correct as long as each border learns its default from the WAN and never re-advertises a default it learned from the fabric.
- *A static default instead of a learned one.* It never goes away, so a border with a dead WAN link keeps attracting traffic it cannot deliver. Making the default conditional on a WAN route avoids that.

</details>

### Reading the `show` output in this lab

In `show network-instance tenant-a route-table ipv4-unicast prefix 0.0.0.0/0` on `leaf1`:

| Column | Expected value | Meaning |
|---|---|---|
| `Prefix` | `0.0.0.0/0` | Default route covering all unknown external destinations |
| `Route Type` | `bgp-evpn` | Learned from `border1` via EVPN Route Type 5 |
| `Active` | `True` | Programmed in `tenant-a`'s FIB on `leaf1` |
| `Next-hop (Type)` | `10.255.0.12/32 (indirect/vxlan)` | Encapsulated over L3 VNI `50000` toward `border1` |

## Before you start

- `dc-border-leaf-external-ebgp-type-5`: external External Border Gateway Protocol (eBGP) peering between `border1` and `wan1`.

## Why compute leaves prefer a default route

One dynamic `0.0.0.0/0` route gives every compute leaf full external reachability at the cost of a single FIB entry:

```mermaid
flowchart LR
  W1["wan1 (FRR)<br/>default-originate"] -->|"eBGP 0.0.0.0/0"| B1["border1<br/>import-wan accepts 0.0.0.0/0"]
  B1 -->|"EVPN Type 5: 0.0.0.0/0<br/>(L3 VNI 50000)"| L1["leaf1<br/>ip-vrf tenant-a"]
```

**Predict.** If you configure `neighbor 10.0.100.0 default-originate` on `wan1` *without* updating `border1`'s `import-wan` policy, will `border1` install `0.0.0.0/0`? Why or why not?

**Task 1.** On `wan1` (FRRouting), originate a default route (`0.0.0.0/0`) toward `border1` (`10.0.100.0`). On `border1` (SR Linux), add `0.0.0.0/0` to `prefix-set wan-prefixes` so `import-wan` accepts it and re-originates it into EVPN Route Type 5.

```on:wan1
configure terminal
router bgp 65200
 address-family ipv4 unicast
  neighbor 10.0.100.0 default-originate
 exit-address-family
end
```

```vendors
eos:
  cmd: |
    router bgp 65200
     neighbor 10.0.100.0 default-originate
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

```on:border1
enter candidate
set / routing-policy prefix-set wan-prefixes prefix 0.0.0.0/0 mask-length-range exact
commit now
```

Verify `0.0.0.0/0` appears in `leaf1`'s `tenant-a` route table as `bgp-evpn` and test reachability to `198.51.100.1` from `h1`:

```on:leaf1
show network-instance tenant-a route-table ipv4-unicast prefix 0.0.0.0/0
```

```bash on:h1
ping -c 4 -W 1 198.51.100.1
```

### What happened

Because `border1` enforces RFC 8212 default-deny on eBGP, `wan1`'s `0.0.0.0/0` was rejected until `0.0.0.0/0` joined `wan-prefixes`. Once accepted into `tenant-a`, `border1` immediately advertised `0.0.0.0/0` as an EVPN Route Type 5 prefix over L3 VNI `50000`, giving `leaf1` full external reachability (`198.51.100.1`) at the cost of a single FIB entry.

<details class="deeper"><summary>Going deeper: FRRouting default-originate without a local default route</summary>

In FRRouting, `neighbor 10.0.100.0 default-originate` advertises `0.0.0.0/0` unconditionally even when `wan1`'s own Routing Information Base (RIB) has no `0.0.0.0/0` entry. In dual-WAN designs, operators often attach a `route-map` condition so `wan1` only originates `0.0.0.0/0` while its own upstream provider session is healthy.

</details>

```quiz
question: "wan1 sends 0.0.0.0/0 but border1's wan-prefixes still lists only 203.0.113.0/24. What does border1 do?"
choices:
  - text: "Rejects the default, because import-wan doesn't match it and eBGP is default-deny"
    correct: true
    why: "A prefix-set match with `exact` covers only 203.0.113.0/24; RFC 8212 drops everything not explicitly accepted."
  - text: "Accepts it, because 0.0.0.0/0 covers 203.0.113.0/24"
    why: "Prefix-set matching asks whether the route equals an entry (with its mask range), not whether it covers one."
  - text: "Accepts it but doesn't re-originate it"
    why: "It never enters tenant-a, so there's nothing to re-originate."
```

```quiz
question: "Why is learning 0.0.0.0/0 from wan1 safer than a static default on border1?"
choices:
  - text: "If the WAN session fails, the learned default disappears and border1 withdraws it from EVPN"
    correct: true
    why: "Leaves then stop sending to a border leaf that has no exit; a static default would keep attracting traffic into a blackhole."
  - text: "Static routes can't be carried in EVPN"
    why: "They can be redistributed into Type 5; the problem is that they don't react to the WAN failing."
  - text: "A learned default uses less FIB space"
    why: "Either way it's one entry; the difference is failure behaviour."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-border-leaf-default-route-injection
```

## Security lens

- If a border leaf statically originates `0.0.0.0/0` into EVPN without tying it to `wan1`'s live Border Gateway Protocol (BGP) session, a WAN link failure turns `border1` into a silent traffic blackhole for every outbound flow in `tenant-a`.
- Notice it: `show network-instance tenant-a protocols bgp neighbor` on `border1` shows `10.0.100.1` down while `show network-instance tenant-a route-table ipv4-unicast prefix 0.0.0.0/0` on `leaf1` still points to `10.255.0.12`.
- Stop it: always learn `0.0.0.0/0` dynamically from `wan1` (as in this lab) or condition origination on a live upstream route so `border1` withdraws `0.0.0.0/0` immediately when `wan1` goes down.

## Further consideration

1. Suppose you deploy a *second* border leaf (`border2`) for redundancy, both advertising `0.0.0.0/0` into EVPN Route Type 5. How does `leaf1` load-balance outbound traffic across both border leaves, and what happens if `border1`'s WAN link to `wan1` fails?
2. Why is learning `0.0.0.0/0` dynamically from `wan1` safer than configuring a static default route on `border1` and redistributing it into EVPN?

## Reference

- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136#section-4.4): EVPN Route Type 5 default-route propagation
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212#section-3): Default eBGP filtering on border leaf sessions
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `default-originate` configuration
- [RFC 9136 §3.1](https://www.rfc-editor.org/rfc/rfc9136#section-3.1): IP Prefix Advertisement in Ethernet VPN (EVPN)
