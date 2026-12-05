# Inbound policy, RFC 8212 default-deny, and forwarding

## Scenario

Both `r1` (Autonomous System (AS) 65001) and `r2` (AS 65002) now export their loopbacks and customer Local Area Networks (LANs), and each router sees the other's prefixes sitting in `Adj-RIB-In`. Yet neither router has installed them, so `h1` still cannot reach `h2`. In this lab you add explicit Request for Comments (RFC) 8212 inbound policies and verify end-to-end forwarding across both Autonomous Systems (ASes).

| Node | Platform | Role / AS | Loopback | Interfaces |
|---|---|---|---|---|
| `r1` | FRR | Border router, AS 65001 | `10.255.0.1/32` (`lo`) | `eth1` `10.0.12.0/31` → `r2`, `eth2` `192.168.1.1/24` → `h1` |
| `r2` | FRR | Border router, AS 65002 | `10.255.0.2/32` (`lo`) | `eth1` `10.0.12.1/31` → `r1`, `eth2` `192.168.2.1/24` → `h2` |
| `h1` | Host | Customer host (AS 65001) | — | `eth1` `192.168.1.10/24` → `r1` (gw `192.168.1.1`) |
| `h2` | Host | Customer host (AS 65002) | — | `eth1` `192.168.2.10/24` → `r2` (gw `192.168.2.1`) |

## Concepts for this lab

In the previous lab (`bgp-ebgp-fundamentals-export-rib-frr`), `r1` and `r2` attached export policies so both prefixes crossed `r1–r2` into each router's `Adj-RIB-In`. Yet neither router installed them because of the inbound half of **RFC 8212**: without an explicit import policy, eBGP routes sitting in `Adj-RIB-In` are blocked before `Loc-RIB` (`bgp ebgp-requires-policy` on FRR, on by default).

Why does RFC 8212 invert Border Gateway Protocol's (BGP's) historical "accept everything" default? If an operator brings up an eBGP session and forgets an inbound filter, a misconfigured customer or peer can advertise thousands of more-specific prefixes (or another provider's table) and pull global traffic through the wrong network. Default-deny ensures a session does nothing until you explicitly declare which prefixes are allowed in and out.

```mermaid
flowchart LR
  ARI["Adj-RIB-In<br/>raw received"] -->|route-map in| LOC["Loc-RIB<br/>*> best path"]
  LOC -->|distance 20| RT["Routing table (zebra)<br/>B>* route"]
  RT -->|next-hop lookup| FIB["Kernel FIB<br/>eth1 -> 10.0.12.1"]
```

When you attach route-map `import-as65002` inbound on `r1`, follow what happens step by step to `192.168.2.0/24`:

1. **In-memory re-evaluation:** Because `soft-reconfiguration inbound` (from the previous lab) keeps raw received routes in `Adj-RIB-In`, attaching a new inbound route-map re-evaluates them immediately without dropping Transmission Control Protocol (TCP) or requesting a `ROUTE-REFRESH` (RFC 2918) from `r2`. (Older routers that discarded rejected routes on arrival had to send `ROUTE-REFRESH` — or tear down TCP — to recover them.)
2. **Sequence matching:** `192.168.2.0/24` matches sequence 10 (prefix-list `from-as65002`, an exact match) and is permitted. A more-specific `/25` or an unexpected prefix would miss it and hit the route-map's implicit deny.
3. **Best-path and `Loc-RIB`:** Accepted routes enter `Loc-RIB` and are marked `*>` (valid, best).
4. **Route preference and next-hop resolution:** `Loc-RIB` submits `192.168.2.0/24` to the main route table, where FRR's `zebra` compares it against static and Interior Gateway Protocol (IGP) routes by **administrative distance**: `20` for eBGP and `200` for Internal BGP (iBGP) (SR Linux calls it route preference and uses `170` for both). Because `NEXT_HOP 10.0.12.1` resolves directly over `eth1`, `zebra` programs the route into the Linux kernel's Forwarding Information Base (FIB).

In `show` output, watch the transition in two places: `show bgp summary` changes `State/PfxRcd` from `(Policy)` to `2`, and the two prefixes appear in `show bgp ipv4 unicast`. If a peer ever advertises an unexpected prefix — for instance, a more-specific `/25` inside `192.168.2.0/24` — it still appears in `received-routes` (`Adj-RIB-In`) but not in the BGP table, and `PfxRcd` doesn't count it, making policy audits straightforward without packet captures.

Remember that Border Gateway Protocol (BGP) is strictly a **control-plane** protocol. It never adds a header or encapsulates user packets; it simply installs `192.168.2.0/24 → 10.0.12.1` into `r1`'s FIB so plain Internet Protocol (IP) packets from `h1` flow hop by hop to `h2`. See `bgp-reading-sessions-and-ribs` for the full three-RIB pipeline.

## Before you start

- `bgp-ebgp-fundamentals-export-rib-frr`: Border Gateway Protocol (BGP) Routing Information Base (RIB) model and export policy.

## RFC 8212 default-deny and end-to-end forwarding

For over twenty years, most routers defaulted to "accept and advertise everything" on External Border Gateway Protocol (eBGP) sessions with no policy attached. Missing inbound filters still cause major outages: on June 24, 2019, a small corporate network (AS 396531) leaked thousands of more-specific `/24` routes to Verizon (AS 701). Because Verizon did not filter them on ingress, it propagated them globally and pulled traffic for Cloudflare, Amazon, and other major services down a tiny corporate link for roughly two hours.

**RFC 8212** changed the rule in 2017: on any eBGP session without an explicit import policy, routes in `Adj-RIB-In` **must not** enter `Loc-RIB`. Inspect `r1`'s route counters right now to see it in action:

```on:r1
show bgp summary
show bgp ipv4 unicast neighbors 10.0.12.1 received-routes
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.1       4      65002        36        37        4    0    0 00:01:02     (Policy)        2 N/A
```

Both prefixes arrived from `r2` (they're in `received-routes`), and FRR's default
`bgp ebgp-requires-policy` blocked both before `Loc-RIB`: `(Policy)` instead of a count.

```show
title: End-to-end ICMP between h1 (AS65001) and h2 (AS65002)
text: After Task 1 installs both BGP routes into each router's FIB, forward traffic crosses r1 → r2 and replies return via r2 → r1.
simulate:
  - {path: [h1, r1, r2, h2], label: "ICMP echo", color: "#e8590c", every: 3}
  - {path: [h2, r2, r1, h1], label: "echo reply", color: "#c2255c", every: 3, at: 1.5}
```

**Predict:** Once you attach an import policy accepting only `10.255.0.2/32` and `192.168.2.0/24`, what will `show bgp summary` show under `State/PfxRcd`? Why would `no bgp ebgp-requires-policy` instead be dangerous at a real Internet border?

**Task 1.** On `r1`, create prefix-list `from-as65002` (`10.255.0.2/32` and `192.168.2.0/24`), wrap it in route-map `import-as65002`, and attach it inbound to peer group `ebgp`:

```on:r1
configure terminal
ip prefix-list from-as65002 seq 10 permit 10.255.0.2/32
ip prefix-list from-as65002 seq 20 permit 192.168.2.0/24
route-map import-as65002 permit 10
 match ip address prefix-list from-as65002
exit
router bgp 65001
 address-family ipv4 unicast
  neighbor ebgp route-map import-as65002 in
end
```

Do the mirror image on `r2`, accepting only AS 65001's loopback and customer LAN:

```on:r2
configure terminal
ip prefix-list from-as65001 seq 10 permit 10.255.0.1/32
ip prefix-list from-as65001 seq 20 permit 192.168.1.0/24
route-map import-as65001 permit 10
 match ip address prefix-list from-as65001
exit
router bgp 65002
 address-family ipv4 unicast
  neighbor ebgp route-map import-as65001 in
end
```

Inspect `r1`'s session, its BGP table (`Loc-RIB`) and the BGP routes in its routing table:

```on:r1
show bgp summary
show bgp ipv4 unicast
show ip route bgp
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

`PfxRcd` is now `2`, and both `10.255.0.2/32` and `192.168.2.0/24` appear as `*>` in the BGP table
and as `B>*` in the routing table with distance `20`:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.1       4      65002        64        65        6    0    0 00:02:27            2        2 N/A

     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.0.12.0/31     0.0.0.0                  0         32768 ?
 *>  10.255.0.1/32    0.0.0.0                  0         32768 ?
 *>  10.255.0.2/32    10.0.12.1                0             0 65002 ?
 *>  172.20.20.0/24   0.0.0.0                  0         32768 ?
 *>  192.168.1.0/24   0.0.0.0                  0         32768 ?
 *>  192.168.2.0/24   10.0.12.1                0             0 65002 ?

B>* 10.255.0.2/32 [20/0] via 10.0.12.1, eth1, weight 1, 00:00:12
B>* 192.168.2.0/24 [20/0] via 10.0.12.1, eth1, weight 1, 00:00:12
```

In the BGP table, `*>` means **valid** (`*`) and **best** (`>`), and `65002 ?` is the `AS_PATH`
followed by the `ORIGIN` code. In the routing table, `B` is the source (BGP), `>` marks the
selected route, and `*` means it's installed in the kernel's FIB; `[20/0]` is the administrative
distance (`20` for eBGP) and the metric. `show bgp neighbors 10.0.12.1` now lists both
`Route map for incoming advertisements is *import-as65002` and the outgoing `*export-local`, and
its `Route Refresh` count hasn't moved: `r1` re-read its own `Adj-RIB-In` copy instead of asking
`r2` to send everything again.

Now test end-to-end Internet Control Message Protocol (ICMP) forwarding from **Tests** (**Traceroute h1 → h2** and **Traceroute h2 → h1**), or directly on `h1`:

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
ping -c3 -W1 192.168.2.10
```

You should see three hops (`192.168.1.1` → `10.0.12.1` → `192.168.2.10`) and `0% packet loss`. Start **Steady ping h1 → h2 (60 s)** and open **Flows** to watch bidirectional packets cross `h1–r1–r2–h2`.

### What happened

Attaching `import-as65002` made FRR re-evaluate the routes already sitting in its `Adj-RIB-In` copy without dropping Transmission Control Protocol (TCP) or sending a `ROUTE_REFRESH`. Both prefixes matched sequence 10, entered `Loc-RIB` (`PfxRcd 2`), resolved `NEXT_HOP 10.0.12.1` to `eth1`, and were programmed into the kernel's Forwarding Information Base (FIB). Without `soft-reconfiguration inbound`, FRR would have sent `r2` a `ROUTE_REFRESH` to get the routes again.

BGP is strictly a control-plane protocol: it never encapsulates user packets. Once both routers resolved the remote LAN's `NEXT_HOP` into their FIBs, `h1`'s packets crossed `r1 → r2 → h2` and `h2`'s replies returned along `r2 → r1 → h1`.

<details class="deeper"><summary>Going deeper: RFC 8212 and route preference across vendors</summary>

**RFC 8212 defaults:** FRR 10.4 with `frr defaults traditional` enforces RFC 8212 (`bgp ebgp-requires-policy`, on by default since FRR 7.4), whereas `frr defaults datacenter` disables it. SR Linux has the same default as `ebgp-default-policy import-reject-all true` and `export-reject-all true`.

**Route preference / administrative distance:** FRR uses Cisco-style administrative distances (`20` for eBGP, `200` for Internal Border Gateway Protocol (iBGP)), whereas SR Linux installs BGP routes with preference `170` for both.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ebgp-fundamentals-import-rfc8212-frr
```

## Security lens

- Turning off RFC 8212 (`no bgp ebgp-requires-policy`) or accepting `0.0.0.0/0` lets a peer hijack traffic by announcing more-specific subnets (such as `192.168.1.0/25` inside your own `/24`) or leaking thousands of unrelated routes.
- A peer flooding millions of random prefixes can exhaust router memory and crash BGP.
- Notice it: compare `received-routes` with `PfxRcd` in `show bgp summary` for 10.0.12.1.
- Stop it: enforce explicit prefix-lists, configure `neighbor … maximum-prefix`, and validate origins with Resource Public Key Infrastructure (RPKI) Route Origin Validation (ROV) (`inet-rpki-rov`).

## Further consideration

1. Suppose `r2` suddenly advertised `192.168.2.0/25` (a more-specific subnet inside `192.168.2.0/24`). Would `import-as65002` accept or reject it, and why did the 2019 Verizon leak depend on more-specific `/24` announcements?
2. Beyond a static prefix-list, what additional controls belong in an inbound policy at a real Internet Exchange Point (IXP) — bogon filtering, max-prefix limits, Internet Routing Registry (IRR) prefix lists, and RPKI ROV — and what failure mode does each prevent?

## Reference

- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212): Default External BGP (EBGP) Route Propagation Behavior without Policies
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp ebgp-requires-policy`, `soft-reconfiguration inbound` and route-maps
- Cloudflare, [How Verizon and a BGP Optimizer Knocked Large Parts of the Internet Offline Today](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/) (June 2019): missing inbound filter route leak incident
