# Default route injection into the EVPN fabric

## Before you start

- `dc-border-leaf-external-ebgp-type-5`: the External Border Gateway Protocol (eBGP) session between `border1` and `wan1`, and the import policy you build on here.

## Scenario

`h1` can now reach the partner subnet `203.0.113.0/24`. But `wan1` also hosts a simulated Internet service at `198.51.100.1/32`, and nobody advertises a route for it, so `h1` gets `Destination Net Unreachable`. You won't flood about a million external prefixes into every compute leaf. Instead, `wan1` sends one default route (`0.0.0.0/0`), and `border1` carries it into the fabric as an Ethernet Virtual Private Network (EVPN) Route Type 5.

| Node | Role | Change in this lab |
|------|------|--------------------|
| `wan1` (FRRouting (FRR), Autonomous System (AS) `65200`) | External Wide Area Network (WAN) router | Originate `0.0.0.0/0` toward `10.0.100.0` |
| `border1` (SR Linux) | Border leaf | Permit `0.0.0.0/0` in `prefix-set wan-prefixes` |
| `leaf1` (SR Linux) | Compute leaf | Installs `0.0.0.0/0` in `tenant-a` from EVPN (`bgp-evpn`); no change needed |

## Concepts for this lab

In lab 2, `border1` took `203.0.113.0/24` from `wan1` and re-originated it into EVPN as a Route Type 5. Here one route stands in for every external prefix: **dynamic default-route injection**. (`dc-reading-evpn-irb-border` covers the whole border leaf design.)

### Protecting compute-leaf forwarding tables with `0.0.0.0/0`

**The problem.** An Internet edge router can hold the full Internet table: about 1.09 million Internet Protocol version 4 (IPv4) prefixes, and it grows every year. A top-of-rack compute leaf's hardware table, its Forwarding Information Base (FIB), depends on the model and forwarding profile. It is often far smaller. Flooding every external prefix into every leaf wastes that memory. Worse, every rack switch must reprogram its table each time some Internet route flaps. And all that work buys nothing: every external packet leaves through the same border leaf anyway.

**The fix.** Send the leaves one route that says "anything you don't know, give to the border". That is the default route, `0.0.0.0/0`. It solves both scale and churn.

**Where it comes from.** On `wan1`, `neighbor 10.0.100.0 default-originate` advertises **`0.0.0.0/0`** over eBGP. It does so even though `wan1`'s own Routing Information Base (RIB) has no default route.

**What `border1` lets in.** `border1`'s import policy `import-wan` has one statement: accept what `prefix-set wan-prefixes` lists. That list holds `203.0.113.0/24` only. Everything else meets the `default-action`, which is `policy-result reject`. This explicit policy is what Request for Comments (RFC) 8212 asks of every eBGP session.

**Where it goes next.** A route that `import-wan` accepts lands in `tenant-a`'s route table. `border1` then re-originates it as one more **EVPN Route Type 5** (RFC 9136 §4.4). It travels in the Layer 3 Virtual Extensible LAN (VXLAN) Network Identifier (L3 VNI) `50000`, with BGP next hop `10.255.0.12`. `leaf1` installs one FIB entry that covers every unknown external destination, `198.51.100.1` included.

**Why learn it, not configure it.** You could write a static default on `border1` and redistribute it into EVPN. A learned default is safer. If the `border1`–`wan1` link or session fails, the learned route disappears. `border1` then withdraws its Type 5 default at once. In a design with a second border leaf (`border2`), the compute leaves move to it. A static default would stay, and `border1` would keep pulling in tenant traffic it can't deliver.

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

**How the default lives with other routes.** The default doesn't replace anything in `leaf1`'s `tenant-a` table. The leaf picks a route by longest prefix match (LPM): the entry with the most matching bits wins. Traffic to the local subnet `192.168.10.0/24` or the partner prefix `203.0.113.0/24` matches its `/24`. Any other destination, such as `198.51.100.1`, falls through to `0.0.0.0/0`. It is then tunneled in L3 VNI `50000` to `border1`.

With two border leaves, both advertise `0.0.0.0/0`, each with its own Route Distinguisher (RD). Compute leaves can then share outbound traffic across both with Equal-Cost Multi-Path (ECMP). Each leaf still holds a single default prefix.

```show
title: Longest prefix match with a default in the table
text: leaf1's tenant-a after Task 1, as leaf1 printed it in a run of this lab, and two pings from h1 looked up in it.
simplifies: The /32 host routes for .1 and .255 are left out. Which rows match was worked out with python3's ipaddress module.
scene:
  type: table
  from: "dc-border-leaf-default-route-injection after Task 1, leaf1 tenant-a route-table; python3 ipaddress"
tables:
  "leaf1: tenant-a":
    columns: [prefix, type, next hop]
    rows:
      - [0.0.0.0/0, bgp-evpn, "10.255.0.12 (border1), vxlan"]
      - [10.0.100.0/31, bgp-evpn, "10.255.0.12 (border1), vxlan"]
      - [192.168.10.0/24, local, irb0.10]
      - [203.0.113.0/24, bgp-evpn, "10.255.0.12 (border1), vxlan"]
  "lookups from h1":
    columns: [destination, rows that match, winner]
    rows: []
simulate:
  - caption: "After Task 1, leaf1's tenant-a holds 6 routes. Three come from border1 as EVPN Type 5, all with next hop border1's VTEP 10.255.0.12 over VXLAN, and one of them is the new default, 0.0.0.0/0."
    mark: {"leaf1: tenant-a": {0.0.0.0/0: info}}
  - caption: "h1 pings ext1 at 203.0.113.10. Two rows contain it: 0.0.0.0/0 and 203.0.113.0/24. The longer one, /24, wins. The ping gets 2 of 2 replies."
    tables: {"lookups from h1": {set: [[203.0.113.10, "0.0.0.0/0, 203.0.113.0/24", "/24, 2/2 replies"]]}}
    mark: {"leaf1: tenant-a": {203.0.113.0/24: ok, 0.0.0.0/0: muted}, "lookups from h1": {203.0.113.10: ok}}
  - caption: "h1 pings 198.51.100.1, which no one advertises. Only 0.0.0.0/0 contains it, so the default carries it to border1, and from there to wan1: 2 of 2 replies."
    tables: {"lookups from h1": {set: [[198.51.100.1, "0.0.0.0/0", "/0, 2/2 replies"]]}}
    mark: {"leaf1: tenant-a": {0.0.0.0/0: ok, 203.0.113.0/24: muted}, "lookups from h1": {198.51.100.1: ok}}
  - caption: "Every destination outside the fabric now costs leaf1 one row, the default, however many routes wan1 holds."
    mark: {"leaf1: tenant-a": {0.0.0.0/0: info}}
```

<details class="deeper"><summary>Going deeper: what a default route hides, and designs with two border leaves</summary>

A default route trades information for table space: the compute leaf no longer knows *which* external destinations exist, only where to send everything it does not know. That trade has consequences worth knowing before you rely on it.

**The encoding.** A Type 5 default is an ordinary Type 5 route with IP Prefix Length `0` and IP Prefix `0.0.0.0` (RFC 9136 §3.1). It carries the same route target, Router's MAC (RMAC) and L3 VNI as any other prefix in the tenant, so nothing on the receiving leaf treats it specially; longest-prefix match simply picks it last.

Here is that route's EVPN Network Layer Reachability Information (NLRI) as `border1` sends it:

```figure
type: header
title: border1's Type 5 route for the default, 0.0.0.0/0, in tenant-a
note: "Layout from RFC 9136 §3.1 (Length 34 for IPv4; the label field carries a VNI on VXLAN)."
fields:
  - {name: Route Type, short: Type, bits: 8, value: 5}
  - {name: Length, bits: 8, value: 34}
  - {name: Route Distinguisher, short: RD, bytes: 8}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: 0, about: "all zero: no ESI overlay index"}
  - {name: Ethernet Tag ID, bits: 32, value: 0}
  - {name: IP Prefix Length, short: Len, bits: 8, value: 0, highlight: true}
  - {name: IP Prefix, bits: 32, value: 0.0.0.0, highlight: true, about: "always 4 bytes, even for a /0"}
  - {name: GW IP Address, bits: 32, value: 0.0.0.0, about: "all zero: no gateway overlay index"}
  - {name: MPLS Label, bits: 24, value: 50000, about: "carries the L3 VNI on a VXLAN fabric"}
```

Unlike a plain BGP prefix, where a `/0` would take no prefix bytes at all (RFC 4271 §4.3), the Type 5 layout is fixed: every IPv4 Type 5 route is 34 bytes after the type and length, whatever its prefix length (RFC 9136 §3.1).

**What the leaf can no longer see.** Say the WAN loses one external prefix but keeps sending the default. The compute leaf keeps tunneling that traffic to the border leaf, which then drops it. It may return an Internet Control Message Protocol (ICMP) Destination Unreachable. Only the loss of the default itself moves traffic. A common middle ground is to import a few important external prefixes (partners, cloud on-ramps) as specifics, and cover the rest with the default. This lab does exactly that with `203.0.113.0/24`.

**Two border leaves.** Each border learns its own default from its own WAN router and re-originates it with its own Route Distinguisher (RD). So compute leaves see two Type 5 defaults with different next hops. They can spread flows across them if multipath is enabled in the tenant's Virtual Routing and Forwarding (VRF) instance. Three things to watch:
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

## Part 1 — Why compute leaves prefer a default route

One learned `0.0.0.0/0` route gives every compute leaf a way out to every external destination, for the cost of a single FIB entry:

```mermaid
flowchart LR
  W1["wan1 (FRR)<br/>default-originate"] -->|"eBGP 0.0.0.0/0"| B1["border1<br/>import-wan accepts 0.0.0.0/0"]
  B1 -->|"EVPN Type 5: 0.0.0.0/0<br/>(L3 VNI 50000)"| L1["leaf1<br/>ip-vrf tenant-a"]
```

**Predict.** If you configure `neighbor 10.0.100.0 default-originate` on `wan1` *without* updating `border1`'s `import-wan` policy, will `border1` install `0.0.0.0/0`? Why or why not?

**Task 1.** On `wan1` (FRR), originate a default route (`0.0.0.0/0`) toward `border1` (`10.0.100.0`). On `border1` (SR Linux), add `0.0.0.0/0` to `prefix-set wan-prefixes` so `import-wan` accepts it and re-originates it into EVPN Route Type 5.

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

Before you change `border1`, look at what it did with `wan1`'s offer. Run this after the `wan1` step and before the `border1` step. It lists every route `wan1` sent, used or not:

```on:border1
show network-instance tenant-a protocols bgp neighbor 10.0.100.1 received-routes ipv4
```

```text
|  Status             Network                     Path-id                Next Hop               MED                                LocPref                              AsPath             Origin     |
+=====================================================================================================================================================================================================+
|            0.0.0.0/0                   0                           10.0.100.1                  -                                                                 [65200]                    i       |
|            192.168.10.0/24             0                           10.0.100.1                  -                                                                 [65200, 65102]             i       |
|   u*>      203.0.113.0/24              0                           10.0.100.1                  -                                                                 [65200]                    i       |
3 received BGP routes : 1 used 1 valid
```

Three routes arrived and one is used:

- **`0.0.0.0/0`** arrived with AS path `[65200]` and no status flags: `import-wan` rejected it. Its only statement matches `prefix-set wan-prefixes`, which lists `203.0.113.0/24` only. Its `default-action` is `reject`.
  `wan1` sent it although its own routing table has no default route. The FRR manual says `default-originate` advertises the default "irrespective of whether a default route exists in the BGP table". On `wan1`, `show bgp ipv4 unicast neighbors 10.0.100.0 advertised-routes` prints `Originating default network 0.0.0.0/0`.
- **`192.168.10.0/24`** is the tenant's own subnet coming back from `wan1`. Its AS path already holds `65102`, `border1`'s own AS. So eBGP loop prevention throws it away (RFC 4271 §9.1.2).
- **`203.0.113.0/24`** is the partner prefix from the last lab: `u*>`, used, valid, best.

The neighbor summary (`show network-instance tenant-a protocols bgp neighbor`) says the same in numbers: `[Rx/Active/Tx]` reads `[3/1/1]`. Now let the default in:

```on:border1
enter candidate
set / routing-policy prefix-set wan-prefixes prefix 0.0.0.0/0 mask-length-range exact
commit now
```

Run the neighbor summary again. It now reads `[3/2/1]`: the default became active without a session reset. `border1` simply ran the route it already held through the new policy.

Check that `0.0.0.0/0` is in `leaf1`'s `tenant-a` route table as a `bgp-evpn` route (the columns are explained under "Reading the `show` output in this lab"):

```on:leaf1
show network-instance tenant-a route-table ipv4-unicast prefix 0.0.0.0/0
```

Then look at the EVPN route that carried it:

```on:leaf1
show network-instance default protocols bgp routes evpn route-type 5 prefix 0.0.0.0/0 detail
```

```text
Route Distinguisher: 10.255.0.12:500
ip-prefix-len      : 0
ip-prefix          : 0.0.0.0/0
neighbor           : 10.255.0.1
  Path 1: <Best,Valid,Used,>
    Label             : 50000
    BGP next-hop      : 10.255.0.12
    AS Path           :  i [65200]
    Communities       : [target:65500:50000, mac-nh:1a:c5:00:ff:00:00, bgp-tunnel-encap:VXLAN]
    RR Attributes     : Originator-ID 10.255.0.12, Cluster-List is [10.255.0.1]
...
neighbor           : 10.255.0.2
  Path 1: <Valid,>
    Tie Break Reason  : peer-ip
```

(Output shortened.) Each line is part of the RFC 9136 Type 5 route:

- **`ip-prefix-len 0`, `ip-prefix 0.0.0.0/0`**: the default is an ordinary Type 5 route with prefix length 0.
- **`Label 50000`**: for VXLAN this field carries the VNI, here the L3 VNI of `tenant-a`.
- **`BGP next-hop 10.255.0.12`**: `border1`'s VXLAN Tunnel Endpoint (VTEP) loopback, the outer destination address of every packet that uses this route.
- **`target:65500:50000`** is the tenant's Route Target, which is why `leaf1` imports it into `tenant-a`; **`mac-nh:1a:c5:00:ff:00:00`** is `border1`'s Router's Media Access Control (MAC) address, the inner destination MAC; **`bgp-tunnel-encap:VXLAN`** says which encapsulation to use. The Router's MAC is per deploy: yours will differ.
- **Two copies**, one reflected by each spine (`Cluster-List` names the reflector). They are identical, so `leaf1` picks one by the lowest peer address (`Tie Break Reason: peer-ip`).

Finally, test reachability from `h1`:

```bash on:h1
ping -c 4 -W 1 198.51.100.1
```

```text
4 packets transmitted, 4 received, 0% packet loss, time 3065ms
```

Step through the whole chain, from `wan1`'s first offer to `h1`'s ping:

```show
title: "One default route, from wan1 to the tenant tables"
text: Simulated, Task 1. Values from this lab's outputs; the Router's MAC and the spine a packet takes differ per run.
tables:
  "border1: tenant-a 0.0.0.0/0":
    columns: [state, route]
    rows:
      - [received, "not used (import-wan)"]
  "leaf1: tenant-a 0.0.0.0/0":
    columns: [state, route]
    rows: []
simulate:
  - caption: "default-originate makes wan1 send 0.0.0.0/0 although its own routing table has no default. border1's import-wan matches only prefix-set wan-prefixes, 203.0.113.0/24, so the default-action reject drops it."
    send:
      - {from: wan1, to: border1, label: "UPDATE 0.0.0.0/0", color: "#1c7ed6", drop: "import-wan reject", pdu: {proto: BGP UPDATE, NLRI: 0.0.0.0/0, AS_PATH: "65200", NEXT_HOP: 10.0.100.1}, tag: [NLRI]}
  - caption: "0.0.0.0/0 joins wan-prefixes. border1 runs the route it already received through import-wan again, without a session reset, and installs it in tenant-a with next hop 10.0.100.1."
    tables: {"border1: tenant-a 0.0.0.0/0": {set: [[received, "active · bgp via 10.0.100.1"]]}}
    ports: {border1:e1-3: {text: "[3/2/1]", tone: ok}}
  - caption: "border1 re-originates the default into EVPN as a Type 5 route: VNI 50000, next hop its VTEP 10.255.0.12, the tenant's Route Target and its Router's MAC. Both spines reflect it to leaf1."
    send:
      - {path: [border1, spine1, leaf1], label: "Type 5 0.0.0.0/0", color: "#2b8a3e", pdu: {proto: BGP UPDATE EVPN, Route: "Type 5 0.0.0.0/0", RD: "10.255.0.12:500", Label (VNI): "50000", Next hop: 10.255.0.12, RT: "65500:50000", Router MAC: "1a:c5:00:ff:00:00"}, tag: [Route, Label (VNI)]}
      - {path: [border1, spine2, leaf1], label: "Type 5 0.0.0.0/0", color: "#2b8a3e"}
  - caption: "leaf1 imports it into tenant-a as a bgp-evpn route to 10.255.0.12 (indirect/vxlan). It is the only route for destinations with no longer match."
    tables: {"leaf1: tenant-a 0.0.0.0/0": {set: [[active, "bgp-evpn via 10.255.0.12 · vxlan"]]}}
  - caption: "h1 pings 198.51.100.1. leaf1 matches the default and sends the packet in VNI 50000 to border1, which routes it in tenant-a out of ethernet-1/3 to wan1."
    send:
      - {path: [h1, leaf1, spine1, border1, wan1], label: "echo · dst 198.51.100.1", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.10.10, Destination IP: 198.51.100.1}, tag: [Destination IP]}
```

```show
title: wan1's UPDATE with the default on the border1–wan1 link
text: Live. Turn on default-originate on wan1 (or clear the session) while the card is active.
live:
  link: border1:e1-3
  filter: BGP
  match: UPDATE
```

### What happened

`import-wan` rejects whatever `wan-prefixes` doesn't list. So `wan1`'s `0.0.0.0/0` sat unused in `border1`'s received routes until you added it to `wan-prefixes`. Once it was accepted into `tenant-a`, `border1` advertised it at once as an EVPN Route Type 5 in L3 VNI `50000`. `leaf1` now reaches every external destination, `198.51.100.1` included, through a single FIB entry.

<details class="deeper"><summary>Going deeper: FRR default-originate without a local default route</summary>

In FRR, `neighbor 10.0.100.0 default-originate` advertises `0.0.0.0/0` unconditionally, even when `wan1`'s own RIB has no `0.0.0.0/0` entry. In this lab, `show ip route 0.0.0.0/0` on `wan1` finds nothing. Add a route map with `match` clauses, and FRR originates the default only while the match succeeds (FRR BGP manual, `neighbor PEER default-originate`). In designs with two WAN links, operators often use such a `route-map` condition, so `wan1` originates `0.0.0.0/0` only while its own upstream provider session is healthy.

</details>

```quiz
question: "wan1 sends 0.0.0.0/0 but border1's wan-prefixes still lists only 203.0.113.0/24. What does border1 do?"
choices:
  - text: "Rejects the default, because import-wan doesn't match it and eBGP is default-deny"
    correct: true
    why: "A prefix-set match with `exact` covers only 203.0.113.0/24, and import-wan's default action rejects everything else."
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
    why: "Either way it's one entry; the difference is failure behavior."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-border-leaf-default-route-injection
```

## Security lens

- If a border leaf originates a static `0.0.0.0/0` into EVPN, not tied to its live session with `wan1`, a WAN link failure turns `border1` into a silent blackhole. Every outbound flow in `tenant-a` dies there.
- Notice it: on `border1`, `show network-instance tenant-a protocols bgp neighbor` shows `10.0.100.1` down. Yet on `leaf1`, `show network-instance tenant-a route-table ipv4-unicast prefix 0.0.0.0/0` still points to `10.255.0.12`.
- Stop it: learn `0.0.0.0/0` from `wan1` (as in this lab), or make origination depend on a live upstream route. Then `border1` withdraws the default as soon as `wan1` goes away.

## Further consideration

1. Suppose you add a *second* border leaf (`border2`), both advertising `0.0.0.0/0` into EVPN Route Type 5. How does `leaf1` share outbound traffic across them, and what happens if `border1`'s link to `wan1` fails?
2. A conditional default on `wan1` tracks its upstream provider. What should that condition match, and what would the fabric see if the upstream session flapped every few seconds?

## Reference

- [RFC 9136 §3.1](https://www.rfc-editor.org/rfc/rfc9136#section-3.1): IP Prefix Advertisement in EVPN; the IPv4 route NLRI, Length 34, fixed 4-byte IP Prefix and GW IP fields, zero ESI and GW IP when not an overlay index (Going deeper: the encoding); the MPLS Label field carries the VNI for VXLAN (the `detail` output in Task 1)
- [RFC 4271 §4.3](https://www.rfc-editor.org/rfc/rfc4271#section-4.3): plain BGP NLRI prefix padded only to a byte boundary (Going deeper: the encoding)
- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136#section-4.4): EVPN Route Type 5 default-route propagation
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212#section-3): explicit import and export policy on every eBGP session
- [RFC 4271 §9.1.2 and §9.1.2.2 (g)](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2): routes with an AS loop are excluded; ties broken by the lowest peer address
- [RFC 9135 §8.1](https://www.rfc-editor.org/rfc/rfc9135#section-8.1): the Router's MAC extended community (`mac-nh` in SR Linux output)
- [FRR 10.4 BGP manual, `neighbor PEER default-originate`](https://docs.frrouting.org/en/latest/bgp.html): the `default-originate` configuration; advertised "irrespective of whether a default route exists in the BGP table"; route maps with match clauses make it conditional (Task 1, Going deeper)
- [CIDR Report](https://www.cidr-report.org/as2.0/): current size of the IPv4 routing table, about 1.09 million prefixes in December 2026 (opening)
