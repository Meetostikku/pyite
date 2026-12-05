# Inbound policy, RFC 8212 default-deny, and forwarding

## Scenario

Both `r1` (Autonomous System (AS) 65001) and `r2` (AS 65002) now export their loopbacks and customer Local Area Networks (LANs), and each router sees the other's prefixes sitting in `Adj-RIB-In`. Yet neither router has installed them, so `h1` still cannot reach `h2`. In this lab you add explicit Request for Comments (RFC) 8212 inbound policies and verify end-to-end forwarding across both Autonomous Systems (ASes).

| Node | Platform | Role / AS | Loopback | Interfaces |
|---|---|---|---|---|
| `r1` | SR Linux | Border router, AS 65001 | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.12.0/31` → `r2`, `e1-2` `192.168.1.1/24` → `h1` |
| `r2` | SR Linux | Border router, AS 65002 | `10.255.0.2/32` (`system0`) | `e1-1` `10.0.12.1/31` → `r1`, `e1-2` `192.168.2.1/24` → `h2` |
| `h1` | Host | Customer host (AS 65001) | — | `eth1` `192.168.1.10/24` → `r1` (gw `192.168.1.1`) |
| `h2` | Host | Customer host (AS 65002) | — | `eth1` `192.168.2.10/24` → `r2` (gw `192.168.2.1`) |

## Concepts for this lab

In the previous lab (`bgp-ebgp-fundamentals-export-rib`), `r1` and `r2` attached export policies so both prefixes crossed `r1–r2` into each router's `Adj-RIB-In`. Yet neither router installed them because of the inbound half of **RFC 8212**: without an explicit import policy, eBGP routes sitting in `Adj-RIB-In` are blocked before `Loc-RIB` (`ebgp-default-policy import-reject-all true` on SR Linux; `bgp ebgp-requires-policy` on Free Range Routing (FRR) `traditional`).

Why does RFC 8212 invert Border Gateway Protocol's (BGP's) historical "accept everything" default? If an operator brings up an eBGP session and forgets an inbound filter, a misconfigured customer or peer can advertise thousands of more-specific prefixes (or another provider's table) and pull global traffic through the wrong network. Default-deny ensures a session does nothing until you explicitly declare which prefixes are allowed in and out.

```mermaid
flowchart LR
  ARI["Adj-RIB-In<br/>raw received"] -->|import-policy| LOC["Loc-RIB<br/>u*> best path"]
  LOC -->|pref 170| RT["Route Table<br/>active route"]
  RT -->|next-hop lookup| FIB["FIB<br/>e1-1 -> 10.0.12.1"]
```

When you attach `import-as65002` on `r1`, follow what happens step by step to `192.168.2.0/24`:

1. **In-memory re-evaluation:** Because SR Linux keeps raw received routes in `Adj-RIB-In`, attaching a new `import-policy` re-evaluates them immediately without dropping Transmission Control Protocol (TCP) or requesting a `ROUTE-REFRESH` (RFC 2918) from `r2`. (Older routers that discarded rejected routes on arrival had to send `ROUTE-REFRESH` — or tear down TCP — to recover them.)
2. **Statement matching:** `192.168.2.0/24` matches statement 10 (`prefix-set from-as65002`, `mask-length-range exact`) and is accepted. A more-specific `/25` or an unexpected prefix would miss statement 10 and hit `default-action reject`.
3. **Best-path and `Loc-RIB`:** Accepted routes enter `Loc-RIB` and are marked `u*>` (used in the Forwarding Information Base (FIB), valid, best).
4. **Route preference and next-hop resolution:** `Loc-RIB` submits `192.168.2.0/24` to the main route table, where it competes against static and Interior Gateway Protocol (IGP) routes by **route preference** (called administrative distance on FRR/Cisco): SR Linux assigns Border Gateway Protocol (BGP) preference `170` to both eBGP and Internal BGP (iBGP), whereas FRR assigns `20` to eBGP and `200` to iBGP. Because `NEXT_HOP 10.0.12.1` resolves directly over `ethernet-1/1.0`, the route is programmed into the FIB.

In `show` output, watch the transition in two places: `afi-safi ipv4-unicast` flips from `active-routes 0, rejected-routes 2` to `active-routes 2, rejected-routes 0`, and `show network-instance default protocols bgp routes ipv4 summary` upgrades the status flags from blank to `u*>`. If a peer ever advertises an unexpected prefix — for instance, a more-specific `/25` inside `192.168.2.0/24` — it still appears in `received-routes` (`Adj-RIB-In`) while `rejected-routes` increments by one, making policy audits straightforward without packet captures.

Remember that Border Gateway Protocol (BGP) is strictly a **control-plane** protocol. It never adds a header or encapsulates user packets; it simply installs `192.168.2.0/24 → 10.0.12.1` into `r1`'s FIB so plain Internet Protocol (IP) packets from `h1` flow hop by hop to `h2`. See `bgp-reading-sessions-and-ribs` for the full three-RIB pipeline.

## Before you start

- `bgp-ebgp-fundamentals-export-rib`: Border Gateway Protocol (BGP) Routing Information Base (RIB) model and export policy.

## RFC 8212 default-deny and end-to-end forwarding

For over twenty years, most routers defaulted to "accept and advertise everything" on External Border Gateway Protocol (eBGP) sessions with no policy attached. Missing inbound filters still cause major outages: on June 24, 2019, a small corporate network (AS 396531) leaked thousands of more-specific `/24` routes to Verizon (AS 701). Because Verizon did not filter them on ingress, it propagated them globally and pulled traffic for Cloudflare, Amazon, and other major services down a tiny corporate link for roughly two hours.

**RFC 8212** changed the rule in 2017: on any eBGP session without an explicit import policy, routes in `Adj-RIB-In` **must not** enter `Loc-RIB`. Inspect `r1`'s route counters right now to see it in action:

```on:r1
info from state network-instance default protocols bgp neighbor 10.0.12.1 afi-safi ipv4-unicast
```

```text
    received-routes 2
    sent-routes 2
    active-routes 0
    rejected-routes 2
```

Both prefixes arrived from `r2` (`received-routes 2`), and SR Linux's default `ebgp-default-policy import-reject-all true` blocked both before `Loc-RIB` (`active-routes 0`, `rejected-routes 2`).

```show
title: End-to-end ICMP between h1 (AS65001) and h2 (AS65002)
text: After Task 1 installs both BGP routes into each router's FIB, forward traffic crosses r1 → r2 and replies return via r2 → r1.
simulate:
  - {path: [h1, r1, r2, h2], label: "ICMP echo", color: "#e8590c", every: 3}
  - {path: [h2, r2, r1, h1], label: "echo reply", color: "#c2255c", every: 3, at: 1.5}
```

**Predict:** Once you attach an import policy accepting only `10.255.0.2/32` and `192.168.2.0/24`, what will happen to `received-routes`, `active-routes`, and `rejected-routes`? Why would disabling `import-reject-all` instead be dangerous at a real Internet border?

**Task 1.** On `r1`, create prefix-set `from-as65002` (`10.255.0.2/32` and `192.168.2.0/24`, `exact`), wrap it in `import-as65002`, and attach it to peer-group `ebgp`:

```on:r1
enter candidate
set / routing-policy prefix-set from-as65002 prefix 10.255.0.2/32 mask-length-range exact
set / routing-policy prefix-set from-as65002 prefix 192.168.2.0/24 mask-length-range exact
set / routing-policy policy import-as65002 statement 10 match prefix prefix-set from-as65002
set / routing-policy policy import-as65002 statement 10 action policy-result accept
set / routing-policy policy import-as65002 default-action policy-result reject
set / network-instance default protocols bgp group ebgp import-policy [ import-as65002 ]
commit now
```

Do the mirror image on `r2`, accepting only AS 65001's loopback and customer LAN:

```on:r2
enter candidate
set / routing-policy prefix-set from-as65001 prefix 10.255.0.1/32 mask-length-range exact
set / routing-policy prefix-set from-as65001 prefix 192.168.1.0/24 mask-length-range exact
set / routing-policy policy import-as65001 statement 10 match prefix prefix-set from-as65001
set / routing-policy policy import-as65001 statement 10 action policy-result accept
set / routing-policy policy import-as65001 default-action policy-result reject
set / network-instance default protocols bgp group ebgp import-policy [ import-as65001 ]
commit now
```

Inspect `r1`'s BGP `Loc-RIB` and active route table:

```on:r1
show network-instance default protocols bgp routes ipv4 summary
show network-instance default route-table ipv4-unicast summary
```

```vendors
ios-xe:
  cmd: |
    show bgp ipv4 unicast
    show ip route bgp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: |
    show route protocol bgp
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

Both `10.255.0.2/32` and `192.168.2.0/24` now appear as `u*>` (used, valid, best) in the BGP RIB and `Active: True` with route preference `170` in the route table:

```text
+--------+----------------+-----------+-----+---------+-----------+
| Status | Network        | Next Hop  | MED | LocPref | Path Val  |
+========+================+===========+=====+=========+===========+
| u*>    | 10.255.0.2/32  | 10.0.12.1 |     |         | i[65002]  |
| u*>    | 192.168.2.0/24 | 10.0.12.1 |     |         | i[65002]  |
+--------+----------------+-----------+-----+---------+-----------+
```

In that summary table, `u*>` means the route is **used** in the FIB (`u`), **valid** (`*`), and **best** (`>`). `Path Val` combines the `ORIGIN` code (`i` = IGP) with the `AS_PATH` (`[65002]`). In the four `afi-safi ipv4-unicast` counters you checked earlier, `received-routes` is `Adj-RIB-In`, `sent-routes` is `Adj-RIB-Out`, `active-routes` is the subset promoted to `Loc-RIB` (now `2`), and `rejected-routes` is the subset dropped by import policy (now `0`).

Now test end-to-end Internet Control Message Protocol (ICMP) forwarding from **Tests** (**Traceroute h1 → h2** and **Traceroute h2 → h1**), or directly on `h1`:

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
ping -c3 -W1 192.168.2.10
```

You should see three hops (`192.168.1.1` → `10.0.12.1` → `192.168.2.10`) and `0% packet loss`. Start **Steady ping h1 → h2 (60 s)** and open **Flows** to watch bidirectional packets cross `h1–r1–r2–h2`.

### What happened

Attaching `import-as65002` made SR Linux re-evaluate the routes already sitting in `Adj-RIB-In` without dropping Transmission Control Protocol (TCP) or sending a `ROUTE_REFRESH`. Both prefixes matched statement 10, entered `Loc-RIB` (`active-routes 2`, `rejected-routes 0`), resolved `NEXT_HOP 10.0.12.1` to `ethernet-1/1.0`, and were programmed into the Forwarding Information Base (FIB).

BGP is strictly a control-plane protocol: it never encapsulates user packets. Once both routers resolved the remote LAN's `NEXT_HOP` into their FIBs, `h1`'s packets crossed `r1 → r2 → h2` and `h2`'s replies returned along `r2 → r1 → h1`.

<details class="deeper"><summary>Going deeper: RFC 8212 and route preference across vendors</summary>

**RFC 8212 defaults:** SR Linux 25.10 enables `ebgp-default-policy import-reject-all true` and `export-reject-all true` by default. Free Range Routing (FRR) 10.4 with `frr defaults traditional` likewise enforces RFC 8212 (`bgp ebgp-requires-policy` on by default since FRR 7.4), whereas `frr defaults datacenter` disables it.

**Route preference / administrative distance:** SR Linux installs BGP routes in the route table with preference `170` for both eBGP and Internal Border Gateway Protocol (iBGP), whereas FRR uses Cisco-style administrative distances (`20` for eBGP, `200` for iBGP).

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ebgp-fundamentals-import-rfc8212
```

## Security lens

- Turning off RFC 8212 (`import-reject-all false`) or accepting `0.0.0.0/0` lets a peer hijack traffic by announcing more-specific subnets (such as `192.168.1.0/25` inside your own `/24`) or leaking thousands of unrelated routes.
- A peer flooding millions of random prefixes can exhaust router memory and crash BGP.
- Notice it: watch `rejected-routes` and `received-routes` in `info from state network-instance default protocols bgp neighbor 10.0.12.1 afi-safi ipv4-unicast`.
- Stop it: enforce explicit `exact` prefix-sets, configure `prefix-limit-received` (max-prefix), and validate origins with Resource Public Key Infrastructure (RPKI) Route Origin Validation (ROV) (`inet-rpki-rov`).

## Further consideration

1. Suppose `r2` suddenly advertised `192.168.2.0/25` (a more-specific subnet inside `192.168.2.0/24`). Would `import-as65002` accept or reject it, and why did the 2019 Verizon leak depend on more-specific `/24` announcements?
2. Beyond a static `prefix-set`, what additional controls belong in an inbound policy at a real Internet Exchange Point (IXP) — bogon filtering, max-prefix limits, Internet Routing Registry (IRR) prefix lists, and RPKI ROV — and what failure mode does each prevent?

## Reference

- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212): Default External BGP (EBGP) Route Propagation Behavior without Policies
- [Nokia SR Linux 25.10 BGP & Routing Policy Documentation](https://documentation.nokia.com/srlinux/): `ebgp-default-policy` and `import-policy`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp ebgp-requires-policy`
- Cloudflare, [How Verizon and a BGP Optimizer Knocked Large Parts of the Internet Offline Today](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/) (June 2019): missing inbound filter route leak incident
