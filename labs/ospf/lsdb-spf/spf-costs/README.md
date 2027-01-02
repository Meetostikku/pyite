# Reference bandwidth and Dijkstra's SPF by hand

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: every router
holds the same map of the network, the Link-State Database (LSDB), and computes its own routes from
it. The first lab of this series, `ospf-lsdb-spf-lsa-flooding`, shows how that map is flooded, and
`ospf-adjacencies-hellos` tells OSPF's story.

**The problem: the map has numbers on it.** Every link in the map carries a cost, and Shortest Path
First (SPF) picks the path with the lowest total. Those costs decide where the traffic goes. If
nobody sets them, each router works one out from the link's speed with a formula that isn't in the
standard, and two vendors can get different answers for the same cable.

**Where the algorithm comes from.** Edsger Dijkstra published it in 1959, in a three-page note whose method grows a tree one nearest branch at a time ([Dijkstra, 1959](https://ir.cwi.nl/pub/9256/9256D.pdf)).

**Cost doesn't have to mean speed.** An administrator can assign the metric to stand for any combination of network characteristics, such as delay, bandwidth and dollar cost (Request for Comments (RFC) 1245, [§2.0](https://www.rfc-editor.org/rfc/rfc1245.html#section-2.0)). The bandwidth formula only fills in a default. A backup link that is fast but billed by the gigabyte is a fair reason to set a high cost by hand.

**Where the examples of a metric come from.** Delay, bandwidth and dollar cost are the examples in John Moy's 1991 analysis of OSPF ([RFC 1245 §2.0](https://www.rfc-editor.org/rfc/rfc1245.html#section-2.0)).

**Where this lab fits.** This is the second of three labs in the LSDB and SPF series. It keeps the
diamond and the database from `lsa-flooding`, sets the costs on purpose, and runs SPF by hand. The
next lab, `ecmp`, looks at what happens when two paths tie.

## Before you start

<!-- only: srl -->
- `ospf-lsdb-spf-lsa-flooding`: what Type 1 Router and Type 2 Network advertisements contain, the Designated Router (DR) that
<!-- /only -->
<!-- only: frr -->
- `ospf-lsdb-spf-lsa-flooding-frr`: what Type 1 Router and Type 2 Network advertisements contain, the Designated Router (DR) that
<!-- /only -->
  originates the Type 2, and how reliable flooding gives every router the same database.

## Scenario

<!-- only: srl -->
All four routers in the Area 0 diamond share the same synchronized Link-State Database (LSDB), including `r4`'s new `10.255.104.4/32` prefix from the last lab. Right now each vendor works out link metrics from a different default reference bandwidth. Nokia SR Linux uses **400 Gbps** (`metric 16`); FRRouting (FRR) uses **100 Gbps** (`cost 10`). The result is asymmetric costs that nobody planned. In this lab you align reference bandwidth and link costs across all four routers and check Dijkstra's Shortest Path First (SPF) math by hand.
<!-- /only -->
<!-- only: frr -->
All four routers in the Area 0 diamond share the same synchronized Link-State Database (LSDB), including `r4`'s new `10.255.104.4/32` prefix from the last lab. Right now every link costs `10`, the value FRRouting (FRR) derives from its default reference bandwidth, so the costs say nothing about which links you prefer. In this lab you set one reference bandwidth on all four routers, apply an explicit cost plan, and check Dijkstra's Shortest Path First (SPF) math by hand.
<!-- /only -->

| Node | Platform | Target Reference Bandwidth | Target Interface Costs |
|------|----------|---------------------|------------------------|
<!-- only: srl -->
| `r1` | SR Linux | `200000000` kbps (200 Gbps) | `e1-1.0` (`r2`): `10`, `e1-2.0` (`r3`): `15` |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | `200000` Mbps (200 Gbps) | `eth1` (`r2`): `10`, `eth2` (`r3`): `15` |
<!-- /only -->
| `r2` | FRR | `200000` Mbps (200 Gbps) | `eth1` (`r1`): `10`, `eth2` (`r4`): `20` |
<!-- only: srl -->
| `r3` | SR Linux | `200000000` kbps (200 Gbps) | `e1-1.0` (`r1`): `15`, `e1-2.0` (`r4`): `15` |
<!-- /only -->
<!-- only: frr -->
| `r3` | FRR | `200000` Mbps (200 Gbps) | `eth1` (`r1`): `15`, `eth2` (`r4`): `15` |
<!-- /only -->
| `r4` | FRR | `200000` Mbps (200 Gbps) | `eth1` (`r2`): `20`, `eth2` (`r3`): `15` |

## Concepts for this lab

<!-- only: srl -->
In `ospf-lsdb-spf-lsa-flooding` you inspected Type 1 Router and Type 2 Network Link-State Advertisements (LSAs) and traced reliable flooding. This lab adds three ideas: **reference bandwidth**, **outgoing link costs**, and **Dijkstra's two-phase SPF algorithm**. For the full theory, read `ospf-reading-lsas-lsdb-and-spf`.
<!-- /only -->
<!-- only: frr -->
In `ospf-lsdb-spf-lsa-flooding-frr` you inspected Type 1 Router and Type 2 Network Link-State Advertisements (LSAs) and traced reliable flooding. This lab adds three ideas: **reference bandwidth**, **outgoing link costs**, and **Dijkstra's two-phase SPF algorithm**. For the full theory, read `ospf-reading-lsas-lsdb-and-spf`.
<!-- /only -->

### How OSPF computes link costs

A link's **cost** says how much Open Shortest Path First (OSPF) dislikes sending traffic over it. SPF adds up the costs along each path and picks the lowest total. You can set every cost by hand, or let OSPF work out a default from the link's speed:

`Cost = Reference Bandwidth / Interface Bandwidth`, as a whole number (minimum `1`, maximum `65535` because the LSA metric field is 16 bits).

Request for Comments (RFC) 2328 doesn't define this formula. It only says every interface has an output cost: a configurable value greater than zero (Appendix C.3). The formula is a vendor convention, and even the rounding differs. FRR rounds to the *nearest* whole number (`ospf_if_get_output_cost()` adds 0.5); an implementation that simply divides would round down.

With a 200 Gbps reference the lab's link speeds divide exactly, so the difference doesn't show here. With 100 Gbps on a 40 Gbps link it would: 2.5 rounds to 3 on FRR, and to 2 with plain division.

The classic default reference is `100 Mbps`: Cisco's auto-cost reference-bandwidth command defaults to it ([Cisco Internetwork Operating System (IOS) XE command reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-a1.html)), and FRR's documentation still states it. That clamped every 1 Gbps link to cost `1` (`floor(100 / 1000) = 0`, raised to the minimum `1`), and every 10 Gbps and 100 Gbps link too. OSPF could no longer tell those speeds apart.

A **`200 Gbps`** reference tells them apart again: a 100G link costs `2`, a 25G link `8`, a 10G link `20`, and a 1G link `200`.

<!-- only: srl -->
Modern vendors raised their defaults **to different numbers and in different units**:
<!-- /only -->
<!-- only: frr -->
Modern implementations raised that default, but **not to the same number, nor in the same unit**. Cisco's Internetwork Operating System (IOS) still uses 100 Mbit/s unless you change it ([Cisco `auto-cost` reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-a1.html)). FRR 10.4 uses **`100000` Mbit/s (100 Gbps)**. Each veth here reports `BW 10000 Mbit`, so `100000 / 10000` gives the `Cost: 10` you saw on every link. Mix routers with different references, and the same link gets different costs at each end.
<!-- /only -->

<!-- only: srl -->
- **SR Linux 25.10** defaults to **`400000000` kbps (400 Gbps)** → `metric 16` on 25 Gbps links.
- **FRR 10.4** defaults to **`100000` Mbps (100 Gbps)** → `cost 10` on 10 Gbps Linux veth links. FRR uses the speed the kernel reports for the interface. An interface with no reported speed counts as 10 Gbps, so container links cost 10 either way. Beware the docs here. FRR's documentation still says the default is 100 Mbps, and the source comment next to `OSPF_DEFAULT_REF_BANDWIDTH 100000` says kbps. But `ospf_if_get_output_cost()` divides that 100000 by the interface speed in Mbps, so it acts as 100 Gbps. The lab's `cost 10` confirms it.
<!-- /only -->
<!-- only: frr -->
Beware the docs here. FRR's documentation still says the default is 100 Mbit/s, and the source comment next to `OSPF_DEFAULT_REF_BANDWIDTH 100000` says kbit/s. But `ospf_if_get_output_cost()` divides that 100000 by the interface speed in Mbit/s, so it acts as 100 Gbit/s, which is what this `Cost: 10` shows. An interface with no reported speed is treated as 10 Gbit/s.
<!-- /only -->

<!-- only: srl -->
That mismatch is why `r1` currently reaches `10.255.0.4/32` at cost **`26`** (`16 + 10`) over the north path instead of following a symmetric cost plan.
<!-- /only -->
<!-- only: frr -->
That is why `r1` currently reaches `10.255.0.4/32` at cost **`20`** over a path that nobody chose: every link is just `10`. Watch the unit. FRR's `auto-cost reference-bandwidth` is in Mbit/s, while Nokia SR Linux's reference-bandwidth, for example, is in kbit/s ([SR Linux Yet Another Next Generation (YANG) model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang)).
<!-- /only -->

<!-- only: srl -->
Step through where that `26` comes from, one outgoing interface at a time:
<!-- /only -->
<!-- only: frr -->
Step through where every `10` comes from, and what the reference bandwidth alone would do:
<!-- /only -->

<!-- only: srl -->
```show
title: Mixed vendor defaults price the diamond unevenly
text: SR Linux routers (r1, r3) default to metric 16; FRR routers (r2, r4) default to cost 10. Each router prices only its own outgoing interfaces.
simplifies: Only the costs on the way to r4's loopback are shown; r4's loopback stub adds 0.
start:
  ports:
    r1:e1-1: {text: out 16, tone: info}
    r1:e1-2: {text: out 16, tone: info}
    r2:eth2: {text: out 10, tone: info}
    r3:e1-2: {text: out 16, tone: info}
tables:
  "r1: paths to 10.255.0.4/32":
    columns: [path, cost]
    rows: []
simulate:
  - caption: North path. r1 pays its own outgoing metric on e1-1 (16), then r2 pays its outgoing cost on eth2 (10). Total 26.
    send: [{path: [r1, r2, r4], label: "north · 16 + 10", color: "#e8590c"}]
    tables: {"r1: paths to 10.255.0.4/32": {set: [["r1 e1-1, r2, r4", "26"]]}}
  - caption: South path. r1 pays 16 on e1-2, then r3 pays 16 into the r3–r4 LAN, and the Network-LSA's edge out to r4 adds 0. Total 32.
    send: [{path: [r1, r3, r4], label: "south · 16 + 16", color: "#e8590c"}]
    tables: {"r1: paths to 10.255.0.4/32": {set: [["r1 e1-2, r3, r4", "32"]]}}
  - caption: SPF keeps only the cheapest, so r1 uses north alone. The two paths differ only because two vendors picked different defaults, not because the links differ.
    ports: {r1:e1-1: {text: best · 26, tone: ok}, r1:e1-2: {text: "32 · unused", tone: muted}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: One formula, the same cost on every veth
text: Each veth reports 10000 Mbit/s. Watch the cost FRR derives as the reference bandwidth changes.
simplifies: All four routers behave alike; only r1's two interfaces are shown with chips.
tables:
  "Cost of a 10 Gbit/s veth":
    columns: [reference bandwidth, formula, cost]
    rows: []
simulate:
  - caption: FRR 10.4's default reference is 100000 Mbit/s. 100000 ÷ 10000 = 10, so every link in the diamond costs 10, and r1 reaches r4 at 10 + 10 = 20 by either path.
    ports: {r1:eth1: {text: cost 10, tone: info}, r1:eth2: {text: cost 10, tone: info}}
    tables: {"Cost of a 10 Gbit/s veth": {set: [[100000 Mbit/s (default), "100000 ÷ 10000", "10"]]}}
  - caption: Raising the reference to 200000 Mbit/s on its own would double every cost to 20. The paths would still tie, because every link is the same speed.
    ports: {r1:eth1: {text: cost 20, tone: info}, r1:eth2: {text: cost 20, tone: info}}
    tables: {"Cost of a 10 Gbit/s veth": {set: [[200000 Mbit/s, "200000 ÷ 10000", "20"]]}}
  - caption: An explicit ip ospf cost on an interface overrides the formula. That is how the plan in this lab gives r1–r2 cost 10 and r1–r3 cost 15.
    ports: {r1:eth1: {text: cost 10 (set), tone: ok}, r1:eth2: {text: cost 15 (set), tone: ok}}
```
<!-- /only -->

### Outgoing cost and asymmetric paths

OSPF always charges a link's cost in the **outgoing** direction. The cost that counts is the one advertised by the router sending traffic onto that link (RFC 2328 §16.1). Say Router A sets cost `10` on its end of a cable, and Router B sets cost `50` on the other end. Traffic from A to B pays `10`; return traffic from B to A pays `50`. Across a mesh, that can push the two directions onto completely different paths. So always configure matching reference bandwidth and explicit interface costs on **both** ends of every transit link.

The reason is where the cost is written down. A router's cost for a link lives only in that router's own Router-LSA (Type 1), as one entry per link (RFC 2328 §A.4.2). Here is `r1`'s entry for its point-to-point link to `r2`, as it stands before Task 1:

<!-- only: srl -->
```figure
type: header
title: One link entry in r1's Router-LSA, its point-to-point link to r2
note: "Layout from RFC 2328 §A.4.2. The LSA header and the V, E, B flags and link count come before the first entry."
fields:
  - {name: Link ID, bits: 32, value: 10.255.0.2, about: "for a point-to-point link, the neighbor's Router ID"}
  - {name: Link Data, bits: 32, value: 10.0.1.0, about: "r1's own interface address, used to work out the next hop"}
  - {name: Type, bits: 8, value: 1, about: "1 point-to-point, 2 transit network, 3 stub network, 4 virtual link"}
  - {name: "# TOS", bits: 8, value: 0, about: "no per-TOS metrics follow"}
  - {name: Metric, bits: 16, value: 16, highlight: true, about: "r1's outgoing cost on e1-1"}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: One link entry in r1's Router-LSA, its point-to-point link to r2
note: "Layout from RFC 2328 §A.4.2. The LSA header and the V, E, B flags and link count come before the first entry."
fields:
  - {name: Link ID, bits: 32, value: 10.255.0.2, about: "for a point-to-point link, the neighbor's Router ID"}
  - {name: Link Data, bits: 32, value: 10.0.1.0, about: "r1's own interface address, used to work out the next hop"}
  - {name: Type, bits: 8, value: 1, about: "1 point-to-point, 2 transit network, 3 stub network, 4 virtual link"}
  - {name: "# TOS", bits: 8, value: 0, about: "no per-TOS metrics follow"}
  - {name: Metric, bits: 16, value: 10, highlight: true, about: "r1's outgoing cost on eth1"}
```
<!-- /only -->

`r2`'s Router-LSA has its own entry for the same cable, with Link ID `10.255.0.1` and *its* outgoing cost. SPF from `r1` reads `r1`'s entry on the way out to `r2`; SPF at `r2` reads `r2`'s entry on the way back. Nothing forces the two numbers to agree. The 16-bit field is also where the `65535` ceiling on a link cost comes from.

```mermaid
flowchart LR
  A["Router A"] -- "A to B: cost 10" --> B["Router B"]
  B -- "B to A: cost 50" --> A
```

Step through what "outgoing" means on one cable:

<!-- only: srl -->
```show
title: Each end prices its own direction
text: Suppose r2's eth1 were set to cost 50 while r1's e1-1 stays at 10.
simplifies: A what-if on one link, not this lab's settings; the other links are ignored.
start:
  ports:
    r1:e1-1: {text: out 10, tone: info}
    r2:eth1: {text: out 50, tone: warn}
simulate:
  - caption: A packet leaving r1 on e1-1 is charged r1's outgoing cost, 10. r2's setting doesn't matter in this direction.
    send: [{from: r1, to: r2, label: "charged 10", color: "#e8590c"}]
  - caption: The reply leaving r2 on eth1 is charged r2's outgoing cost, 50. Across a mesh, 50 may lose to some other path, so the reply could come back a completely different way.
    send: [{from: r2, to: r1, label: "charged 50", color: "#c2255c"}]
  - caption: Matching the reference bandwidth and setting the same cost on both ends of every transit link keeps both directions on the same path.
    ports: {r2:eth1: {text: out 10, tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Each end prices its own direction
text: Suppose r2's eth1 were set to cost 50 while r1's eth1 stays at 10.
simplifies: A what-if on one link, not this lab's settings; the other links are ignored.
start:
  ports:
    r1:eth1: {text: out 10, tone: info}
    r2:eth1: {text: out 50, tone: warn}
simulate:
  - caption: A packet leaving r1 on eth1 is charged r1's outgoing cost, 10. r2's setting doesn't matter in this direction.
    send: [{from: r1, to: r2, label: "charged 10", color: "#e8590c"}]
  - caption: The reply leaving r2 on eth1 is charged r2's outgoing cost, 50. Across a mesh, 50 may lose to some other path, so the reply could come back a completely different way.
    send: [{from: r2, to: r1, label: "charged 50", color: "#c2255c"}]
  - caption: Matching the reference bandwidth and setting the same cost on both ends of every transit link keeps both directions on the same path.
    ports: {r2:eth1: {text: out 10, tone: ok}}
```
<!-- /only -->

### Dijkstra's two-phase SPF (RFC 2328 §16.1)

The plain idea: each router works out the cheapest way to every other router, starting from itself and growing outward. It always finishes the closest unfinished router (or network) next. Every router does this on its own, as the root of its own Shortest Path Tree (SPT) at cost `0`. It keeps a candidate list of the vertices (routers and networks) it can reach but hasn't finished:

1. **Phase 1 (transit graph):** take the lowest-cost candidate off the list and add it to the SPT. Then look at every link in that vertex's LSA:
   - Check **two-way connectivity**: the vertex at the other end must list a link back.
   - Compute `total_cost = vertex_cost + link_metric`, and update the candidate list.
   - When two paths tie on cost, keep **both** next hops.
   - Edges leaving a Type 2 Network-LSA to an attached router always cost **`0`**, so a broadcast Local Area Network (LAN) is charged once, not twice.
2. **Phase 2 (stub networks):** walk every router in the finished SPT. Attach each of its Type 3 stub prefixes, such as `/32` loopbacks at cost `0` or `/31` transit subnets. Each one gets that router's total cost plus the stub's own cost, and the router's next hop(s).

OSPF's version of the algorithm reads each link's cost from the LSA of the router at that end (RFC 2328 §16.1), so different costs on the two ends of a link don't upset SPF at all.

### Reading `show ip ospf route` on FRR

Here is how to read one route in `show ip ospf route`:

- `N` marks an intra-area network route. Later labs show `N IA` (inter-area) and `N E1` / `N E2` (external). `R` marks a router entry for an Area Border Router (ABR) or Autonomous System Boundary Router (ASBR).
- `[30]` is the total cost SPF computed.
- `area: 0.0.0.0` is the area the route came from.
- Each `via <next-hop>, <interface>` line is one equal-cost path.

<!-- only: srl -->
On SR Linux, `show network-instance default route-table ipv4-unicast prefix <prefix>` shows the winning `Metric` and the active `Next-hop` column.

Step through `r4`'s table as it reads once this lab's costs are in (Task 1), one route at a time:

```show
title: Reading r4's OSPF routes, line by line
text: show ip ospf route on r4 (FRR) after Task 1, with r1, r2 and r3's loopbacks.
simplifies: Only the three loopback routes; the link subnets in the same table read the same way.
scene: {type: terminal, host: "r4 (FRR 10.4.1)", prompt: "r4#", from: "ospf-lsdb-spf-spf-costs, r4 after Task 1 (README output)"}
simulate:
  - caption: "The nearest first: r3's loopback costs 15. N means a network inside this area (intra-area), and the one via line is the one way there: 10.0.4.1, r3's address on the LAN, out eth2."
    run:
      cmd: show ip ospf route
      out: |
        ============ OSPF network routing table ============
        N    10.255.0.3/32         [15] area: 0.0.0.0
                                   via 10.0.4.1, eth2
      hl: {"[15]": info, "via 10.0.4.1, eth2": ok}
  - caption: "r2's loopback costs 20, out eth1 with r2's address 10.0.3.0 as the next hop: the cost 20 you put on eth1."
    run:
      cmd: ""
      out: |
        N    10.255.0.2/32         [20] area: 0.0.0.0
                                   via 10.0.3.0, eth1
      hl: {"[20]": info, "via 10.0.3.0, eth1": ok}
  - caption: "r1's loopback costs 30 both ways round the diamond, so there are two via lines: two equal paths, and FRR keeps both."
    run:
      cmd: ""
      out: |
        N    10.255.0.1/32         [30] area: 0.0.0.0
                                   via 10.0.3.0, eth1
                                   via 10.0.4.1, eth2
      hl: {"[30]": warn, "via 10.0.3.0, eth1": ok, "via 10.0.4.1, eth2": ok}
```
<!-- /only -->
<!-- only: frr -->
That list is OSPF's own result. `show ip route <prefix>` shows what zebra actually installed in the routing table: `Known via "ospf", distance 110, metric 30` and one `* <next-hop>, via <interface>` line per installed path.
<!-- /only -->

## Reference bandwidth and Dijkstra's SPF

Now give every router a **200 Gbps** reference and the explicit, symmetric costs in the diagram. Then you can trace Dijkstra's two-phase SPF (RFC 2328 §16.1) from `r1` by hand:

```mermaid
flowchart LR
  R1["r1"] -- "10" --- R2["r2"]
  R2 -- "20" --- R4["r4"]
  R1 -- "15" --- R3["r3"]
  R3 -- "15 (LAN DR)" --- N["Net 10.0.4.1<br/>Type 2"]
  N -- "0" --- R4
```

| Step | Popped vertex | Total cost | Next hop(s) from `r1` | Newly relaxed candidates |
|------|---------------|------------|-----------------------|--------------------------|
| 1 | `r1` (root) | `0` | — (self) | `(r2, 10, via 10.0.1.1)`, `(r3, 15, via 10.0.2.1)` |
<!-- only: srl -->
| 2 | `r2` | `10` | `10.0.1.1` (`e1-1`) | `(r4, 10+20=30, via 10.0.1.1)` |
| 3 | `r3` | `15` | `10.0.2.1` (`e1-2`) | `(Net 10.0.4.1, 15+15=30, via 10.0.2.1)` |
| 4 | `Net 10.0.4.1` (Type 2) | `30` | `10.0.2.1` (`e1-2`) | `(r4, 30+0=30, via 10.0.2.1)` — **ties `r4` (30)!** |
<!-- /only -->
<!-- only: frr -->
| 2 | `r2` | `10` | `10.0.1.1` (`eth1`) | `(r4, 10+20=30, via 10.0.1.1)` |
| 3 | `r3` | `15` | `10.0.2.1` (`eth2`) | `(Net 10.0.4.1, 15+15=30, via 10.0.2.1)` |
| 4 | `Net 10.0.4.1` (Type 2) | `30` | `10.0.2.1` (`eth2`) | `(r4, 30+0=30, via 10.0.2.1)` — **ties `r4` (30)!** |
<!-- /only -->
| 5 | `r4` | **`30`** | **`10.0.1.1` and `10.0.2.1`** | — |

Notice the Type 2 Network-LSA's zero-cost edge. It keeps the `r3–r4` broadcast LAN at cost `15`, not `30`. That creates an exact **30 vs 30** tie between north and south.

Step through the same table on the topology:

<!-- only: srl -->
```show
title: r1 runs Dijkstra on the planned costs
text: Each step moves the cheapest candidate into the Shortest Path Tree and relaxes its links.
simplifies: Uses the planned symmetric costs before you configure them; SPF itself runs in microseconds.
start:
  ports:
    r1:e1-1: {text: "10", tone: info}
    r2:eth2: {text: "20", tone: info}
    r1:e1-2: {text: "15", tone: info}
    r3:e1-2: {text: 15 · LAN DR, tone: info}
tables:
  "r1's SPF":
    columns: [vertex, cost, next hops, status]
    rows:
      - [r1, "0", self, tree]
simulate:
  - caption: r1 is the root at cost 0. Its point-to-point links put r2 at 10 (via 10.0.1.1) and r3 at 15 (via 10.0.2.1) on the candidate list.
    tables: {"r1's SPF": {set: [[r2, "10", 10.0.1.1, candidate], [r3, "15", 10.0.2.1, candidate]]}}
  - caption: r2 (10) is cheapest, so it joins the tree. Its link to r4 adds r4 at 10 + 20 = 30 via 10.0.1.1.
    tables: {"r1's SPF": {set: [[r2, "10", 10.0.1.1, tree], [r4, "30", 10.0.1.1, candidate]]}}
  - caption: r3 (15) joins. Its transit link adds the LAN vertex Net 10.0.4.1 at 15 + 15 = 30 via 10.0.2.1.
    tables: {"r1's SPF": {set: [[r3, "15", 10.0.2.1, tree], [Net 10.0.4.1, "30", 10.0.2.1, candidate]]}}
  - caption: Net 10.0.4.1 joins at 30. Its edge out to r4 costs 0, so r4 is reached at 30 via 10.0.2.1 as well. That ties the north path, so SPF keeps both next hops.
    tables: {"r1's SPF": {set: [[Net 10.0.4.1, "30", 10.0.2.1, tree], [r4, "30", "10.0.1.1, 10.0.2.1", candidate]]}}
  - caption: r4 joins the tree at 30. In Phase 2 its loopback stub 10.255.0.4/32 (cost 0) attaches at 30 with both next hops. Whether r1 installs both is the Predict below.
    tables: {"r1's SPF": {set: [[r4, "30", "10.0.1.1, 10.0.2.1", tree], [10.255.0.4/32, "30", "10.0.1.1, 10.0.2.1", stub]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: r1 runs Dijkstra on the planned costs
text: Each step moves the cheapest candidate into the Shortest Path Tree and relaxes its links.
simplifies: Uses the planned symmetric costs before you configure them; SPF itself runs in microseconds.
start:
  ports:
    r1:eth1: {text: "10", tone: info}
    r2:eth2: {text: "20", tone: info}
    r1:eth2: {text: "15", tone: info}
    r3:eth2: {text: 15 · LAN DR, tone: info}
tables:
  "r1's SPF":
    columns: [vertex, cost, next hops, status]
    rows:
      - [r1, "0", self, tree]
simulate:
  - caption: r1 is the root at cost 0. Its point-to-point links put r2 at 10 (via 10.0.1.1) and r3 at 15 (via 10.0.2.1) on the candidate list.
    tables: {"r1's SPF": {set: [[r2, "10", 10.0.1.1, candidate], [r3, "15", 10.0.2.1, candidate]]}}
  - caption: r2 (10) is cheapest, so it joins the tree. Its link to r4 adds r4 at 10 + 20 = 30 via 10.0.1.1.
    tables: {"r1's SPF": {set: [[r2, "10", 10.0.1.1, tree], [r4, "30", 10.0.1.1, candidate]]}}
  - caption: r3 (15) joins. Its transit link adds the LAN vertex Net 10.0.4.1 at 15 + 15 = 30 via 10.0.2.1.
    tables: {"r1's SPF": {set: [[r3, "15", 10.0.2.1, tree], [Net 10.0.4.1, "30", 10.0.2.1, candidate]]}}
  - caption: Net 10.0.4.1 joins at 30. Its edge out to r4 costs 0, so r4 is reached at 30 via 10.0.2.1 as well. That ties the north path, so SPF keeps both next hops.
    tables: {"r1's SPF": {set: [[Net 10.0.4.1, "30", 10.0.2.1, tree], [r4, "30", "10.0.1.1, 10.0.2.1", candidate]]}}
  - caption: r4 joins the tree at 30. In Phase 2 its loopback stub 10.255.0.4/32 (cost 0) attaches at 30 with both next hops. Whether r1 installs both is the Predict below.
    tables: {"r1's SPF": {set: [[r4, "30", "10.0.1.1, 10.0.2.1", tree], [10.255.0.4/32, "30", "10.0.1.1, 10.0.2.1", stub]]}}
```
<!-- /only -->

<!-- only: srl -->
**Predict.** After you configure those symmetric costs on all four routers, both north (`r1–r2–r4`) and south (`r1–r3–r4`) cost `30`. Will `r4` (FRR) and `r1` (SR Linux) both install two next hops to each other's loopbacks, or will they behave differently?
<!-- /only -->
<!-- only: frr -->
**Predict.** After you configure those symmetric costs on all four routers, both north (`r1–r2–r4`) and south (`r1–r3–r4`) cost `30`. Will `r4` and `r1` both install two next hops to each other's loopbacks, or will they behave differently?
<!-- /only -->

<!-- only: srl -->
**Task 1.** Set a unified **200 Gbps** reference bandwidth on all four routers (`200000000` kbps on SR Linux, `200000` Mbps on FRR) and configure the explicit symmetric link costs (`r1–r2`: `10`, `r2–r4`: `20`, `r1–r3`: `15`, `r3–r4`: `15`):
<!-- /only -->
<!-- only: frr -->
**Task 1.** Set a unified **200 Gbps** reference bandwidth (`200000` Mbit/s) on all four routers and configure the explicit symmetric link costs (`r1–r2`: `10`, `r2–r4`: `20`, `r1–r3`: `15`, `r3–r4`: `15`):
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols ospf instance main reference-bandwidth 200000000
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/1.0 metric 10
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/2.0 metric 15
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
interface eth1
 ip ospf cost 10
exit
interface eth2
 ip ospf cost 15
exit
router ospf
 auto-cost reference-bandwidth 200000
exit
end
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    router ospf 1
     auto-cost reference-bandwidth 200000
    interface GigabitEthernet1
     ip ospf cost 10
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: |
    # SR OS reference-bandwidth is in kbps (200000000 = 200 Gbps)
    /configure router "Base" ospf 0 reference-bandwidth 200000000
    /configure router "Base" ospf 0 area 0.0.0.0 interface "to-r2" metric 10
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r2
configure terminal
interface eth1
 ip ospf cost 10
exit
interface eth2
 ip ospf cost 20
exit
router ospf
 auto-cost reference-bandwidth 200000
exit
end
```

<!-- only: srl -->
```on:r3
enter candidate
set / network-instance default protocols ospf instance main reference-bandwidth 200000000
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/1.0 metric 15
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/2.0 metric 15
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
interface eth1
 ip ospf cost 15
exit
interface eth2
 ip ospf cost 15
exit
router ospf
 auto-cost reference-bandwidth 200000
exit
end
```
<!-- /only -->

```on:r4
configure terminal
interface eth1
 ip ospf cost 20
exit
interface eth2
 ip ospf cost 15
exit
router ospf
 auto-cost reference-bandwidth 200000
exit
end
```

Compare your hand table against `r4`'s SPF table and `r1`'s routing table:

```on:r4
show ip ospf route
```

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 10.255.0.4/32
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 10.255.0.4/32
```
<!-- /only -->

Every cost on `r4` matches our hand calculation (`r3`: `15`, `r2`: `20`, `r1`: `30` via **both** `10.0.3.0` and `10.0.4.1`):

```text
============ OSPF network routing table ============
N    10.255.0.1/32         [30] area: 0.0.0.0
                           via 10.0.3.0, eth1
                           via 10.0.4.1, eth2
N    10.255.0.2/32         [20] area: 0.0.0.0
                           via 10.0.3.0, eth1
N    10.255.0.3/32         [15] area: 0.0.0.0
                           via 10.0.4.1, eth2
```

<!-- only: frr -->
`r1`, by contrast, still lists a single next hop at the same cost:

```text
Routing entry for 10.255.0.4/32
  Known via "ospf", distance 110, metric 30, best
  Last update 00:00:03 ago
  * 10.0.1.1, via eth1, weight 1
```

<!-- /only -->
### What happened

You can check `r4`'s output with the same algorithm, run from `r4`. `r4` pays 15 into the LAN (`eth2`), and the Network-LSA's free edge puts `r3` at **15**. The next hop is `10.0.4.1`, `r3`'s own address on the LAN; SPF reads it from the Link Data of `r3`'s transit link. `eth1` puts `r2` at **20**, next hop `10.0.3.0`. Then `r1` is 15 + 15 = 30 via `r3` and 20 + 10 = 30 via `r2`: a tie, so both next hops are kept. Every line of the output is one of those numbers.

<!-- only: srl -->
Updating costs made every router re-originate its Type 1 Router-LSA and re-run RFC 2328 §16.1 SPF. Both `r1` and `r4` computed exact total cost **`30`** — yet look at `r1`: `r4` installed **two** next hops while `r1` installed **only one**! Fixing that multipath difference is the next lab.
<!-- /only -->
<!-- only: frr -->
Updating costs made every router re-originate its Type 1 Router-LSA and re-run RFC 2328 §16.1 SPF. Both `r1` and `r4` computed exact total cost **`30`**. Yet look at `r1`: `r4` installed **two** next hops while `r1` installed **only one**! Both run the same software, so the difference is configuration; finding and fixing it is the next lab.
<!-- /only -->

<details class="deeper"><summary>Going deeper: route preference and administrative distance</summary>

<!-- only: srl -->
FRR assigns administrative distance `110` to OSPF routes, while SR Linux assigns route preference `10` to internal Open Shortest Path First version 2 (OSPFv2) routes (`external-preference` defaults to `150`). FRR 10.4 defaults to `auto-cost reference-bandwidth 100000` (Mbps) and omits `100000` from `show running-config`.
<!-- /only -->
<!-- only: frr -->
FRR gives OSPF routes administrative distance `110` (the `[110/30]` in `show ip route`): when two protocols offer the same prefix, the lower distance wins. Other vendors pick other numbers (Nokia gives internal Open Shortest Path First version 2 (OSPFv2) routes preference `10` and externals `150`), so the same two protocols can win in a different order on another box. FRR 10.4 defaults to `auto-cost reference-bandwidth 100000` (Mbit/s) and omits that default from `show running-config`.
<!-- /only -->

Once you change it, `show running-config` prints the new value, ` auto-cost reference-bandwidth 200000`. `ospfd` writes a comment above that line, `! Important: ensure reference bandwidth is consistent across all routers`, but `vtysh` drops comment lines, so you won't see it there.

<!-- only: srl -->
The warning you can see comes when you remove a changed value with `no auto-cost reference-bandwidth`: `% OSPF: Reference bandwidth is changed.` and `Please ensure reference bandwidth is consistent across all routers`, FRR's own warning about exactly the asymmetry this lab fixed.

Administrative distance only matters *between* protocols (an OSPF route versus a static route for the same prefix). Inside OSPF, the choice is cost, after the route-type order intra-area → inter-area → external (RFC 2328 §11, §16).
<!-- /only -->
<!-- only: frr -->
The warning you can see comes when you remove a changed value with `no auto-cost reference-bandwidth`: `% OSPF: Reference bandwidth is changed.` and `Please ensure reference bandwidth is consistent across all routers`, FRR's own warning about mixed references. A reference of 200 Gbit/s alone would make every 10 Gbit/s veth cost `20`; the explicit `ip ospf cost` overrides that per interface.
<!-- /only -->

</details>

<!-- only: srl -->
```quiz
question: "Before Task 1, why did `r1` reach `10.255.0.4/32` only over the north path?"
choices:
  - text: "The north links are faster than the south links"
    why: "The links are the same kind. The difference came from SR Linux and FRR using different reference bandwidths."
  - text: "North cost 26 (16 + 10) and south cost 32 (16 + 16), so north was strictly cheaper"
    correct: true
    why: "SR Linux charged 16 on each of its outgoing links and FRR 10, and the south path crosses two SR Linux interfaces."
  - text: "The r3–r4 LAN is counted twice in SPF"
    why: "The Network-LSA's edge out costs 0, so the LAN is charged once. South was 32 because both of its paid hops were SR Linux."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Before Task 1, every link showed `Cost: 10`. Where did that number come from?"
choices:
  - text: "FRR's default reference bandwidth (100000 Mbit/s) divided by each veth's 10000 Mbit/s"
    correct: true
    why: "Cost = reference ÷ interface bandwidth, so 100000 ÷ 10000 = 10 on every veth."
  - text: "It is OSPF's fixed default for every interface"
    why: "The cost comes from a formula, so it changes with the interface speed and with the reference bandwidth."
  - text: "The routers negotiated it in their Hellos"
    why: "Costs are never negotiated. Each router computes its own outgoing cost and advertises it in its Router-LSA."
```
<!-- /only -->

```quiz
question: "Why does the `r3–r4` broadcast LAN add only `15` to the south path, not `30`?"
choices:
  - text: "The DR halves the cost of a broadcast segment"
    why: "Nothing is halved. The LAN is a vertex with a paid edge in and a free edge out."
  - text: "Entering the Network-LSA vertex costs r3's 15; leaving it for r4 costs 0"
    correct: true
    why: "A Network-LSA carries no metric, so its edges out to attached routers cost 0 and the LAN is paid for once."
  - text: "Only r4's cost on eth2 is counted"
    why: "On the way to r4, r3 is the sender, so r3's outgoing cost (15) counts. r4's eth2 cost counts for traffic in the other direction."
```

<!-- only: srl -->
```quiz
question: "You set `ip ospf cost 50` on `r2` `eth1` only. Which traffic does that change?"
choices:
  - text: "Traffic with r2 eth1 as its egress interface, such as r4's traffic with destination r1"
    correct: true
    why: "Cost is charged in the outgoing direction, so only paths that leave r2 through eth1 get more expensive."
  - text: "Traffic sent by r1, with r2 eth1 as its ingress interface"
    why: "r1's traffic is charged r1's own outgoing cost on e1-1. r2's setting doesn't touch it."
  - text: "Both directions, because OSPF averages the two ends"
    why: "OSPF never averages or negotiates. Each end prices its own direction, which is how asymmetric paths happen."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "You set `ip ospf cost 50` on `r2` `eth1` only. Which traffic does that change?"
choices:
  - text: "Traffic with r2 eth1 as its egress interface, such as r4's traffic with destination r1"
    correct: true
    why: "Cost is charged in the outgoing direction, so only paths that leave r2 through eth1 get more expensive."
  - text: "Traffic sent by r1, with r2 eth1 as its ingress interface"
    why: "r1's traffic is charged r1's own outgoing cost on eth1. r2's setting doesn't touch it."
  - text: "Both directions, because OSPF averages the two ends"
    why: "OSPF never averages or negotiates. Each end prices its own direction, which is how asymmetric paths happen."
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: choosing costs in a real network</summary>

Reference bandwidth is a convenience, not a law. You can set **explicit costs** on core links, as Task 1 does, because a speed-derived cost can't express everything an operator may want:
"prefer the new fiber over the old one at the same speed", or "keep traffic off the transatlantic
link unless the other path fails". A speed-derived cost also follows the interface's reported speed, so if that speed changes the
cost changes with it, and traffic can move.

Two habits keep costs predictable:

- **Same reference everywhere, set explicitly.** A migration that changes the reference on half the
  routers makes every link between old and new routers asymmetric until the second half is done.
- **Leave headroom.** The metric is 16 bits, so 65,535 is the most any single link can cost. Pick
  values like 10, 100, 1,000 so you can later add a link that must sit "between" two existing ones.

A cost of 65,535 in a Router-LSA is not "unreachable" in RFC 2328: only summary and external LSAs have a
true unreachable value (LSInfinity, 0xFFFFFF, with their 24-bit metrics). RFC 6987 uses 65,535 (MaxLinkMetric) to make a router *unattractive* rather than unusable, though routers that follow the older RFC 1247 calculation discard such links ([RFC 6987 §3, §4](https://www.rfc-editor.org/rfc/rfc6987.html#section-3)).

</details>

## Summary

- A link's cost is a number from 1 to 65,535, and Shortest Path First (SPF) picks the path with the lowest total.
- The usual default, reference bandwidth divided by interface bandwidth, is a vendor convention, not part of RFC
<!-- only: srl -->
  2328. Defaults differ between vendors, so two ends of one link can disagree.
<!-- /only -->
<!-- only: frr -->
  2328. Defaults differ between implementations, so routers with different references give one link two costs.
<!-- /only -->
- A cost counts only in the outgoing direction, because each router writes its own cost in its own Router-LSA. Set
  both ends of a link, or the two directions can take different paths.
- SPF always finishes the closest unfinished router or network next. It then attaches the stub prefixes in a second
  phase.
- Leaving a Network-LSA costs 0, so a broadcast LAN is charged once.
<!-- only: srl -->
- You gave all four routers the same reference and matching explicit costs, which replaced the unplanned total of 26
  from r1 to r4.
<!-- /only -->
<!-- only: frr -->
- You gave all four routers the same reference and matching explicit costs, which replaced the default of 10 on every
  link.
<!-- /only -->
- Your hand calculation from r1 gave a tie at 30 between north and south, and r4's SPF table showed the same number
  with two next hops.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Cost (metric) | How much OSPF dislikes sending traffic over a link; lower is preferred | How OSPF computes link costs |
| Reference bandwidth | The number divided by an interface's speed to get its default cost | How OSPF computes link costs |
| Outgoing cost | The cost set by the router that sends traffic onto the link, the only one that counts | Outgoing cost and asymmetric paths |
| Shortest Path Tree (SPT) | The cheapest paths from one router, the root at cost 0, to everything else | Dijkstra's two-phase SPF (RFC 2328 §16.1) |
| Vertex | A router or a network in the SPF calculation | Dijkstra's two-phase SPF (RFC 2328 §16.1) |
| Candidate list | The vertices SPF can reach but has not finished yet | Dijkstra's two-phase SPF (RFC 2328 §16.1) |
| Two-way connectivity check | SPF uses a link only if the vertex at the other end lists a link back | Dijkstra's two-phase SPF (RFC 2328 §16.1) |
| Stub network | A prefix attached to one router, added to the finished tree in phase 2 | Dijkstra's two-phase SPF (RFC 2328 §16.1) |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-lsdb-spf-spf-costs
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-lsdb-spf-spf-costs-frr
```
<!-- /only -->

## Security lens

- An attacker who compromises one router, or injects a forged Type 1 Router-LSA with link metric `1`, can pull traffic onto a path they control. This is called metric manipulation, or traffic attraction. It lets them eavesdrop, or inspect traffic as a man in the middle.
<!-- only: srl -->
- Notice it: `show ip ospf route` (FRR) or `show network-instance default route-table ipv4-unicast summary` (SR Linux) shows an unexpected lower metric or changed next hop.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show ip ospf route` or `show ip route ospf` shows an unexpected lower metric or changed next hop.
<!-- /only -->
- Stop it: authenticate OSPF adjacencies, audit OSPF interface metrics in configuration management, and monitor unexpected next-hop shifts via telemetry.

## Further consideration

1. What happens if `r3` sets cost `15` and `r4` sets cost `50` on the same broadcast LAN `10.0.4.0/30`? Because edges out of the Type 2 Network-LSA cost `0`, trace how forward and return paths diverge.
<!-- only: srl -->
2. Why is it dangerous to change `auto-cost reference-bandwidth` on only half of a multi-vendor network during a migration?
<!-- /only -->
<!-- only: frr -->
2. Why is it dangerous to change `auto-cost reference-bandwidth` on only half of a network during a migration?
<!-- /only -->

## Reference

- [RFC 2328 §A.4.2](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A): Router-LSA layout, link types, Link ID and Link Data, and the 16-bit metric
- [RFC 2328 §16.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): Dijkstra's SPF calculation, Type 2 zero-cost edges, and stub phase
- [RFC 2328 §16.1.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): next-hop calculation (next hop on a LAN taken from the neighbor's Router-LSA)
- [RFC 2328 Appendix C.3](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-C): interface output cost is configuration, not a formula
<!-- only: frr -->
- [Cisco IOS IP Routing: OSPF Command Reference, `auto-cost`](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-a1.html): Command Default 100 Mbps
<!-- /only -->
- [FRR 10.4 source, `lib/libospf.h` and `ospfd/ospf_interface.c`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/libospf.h): default reference bandwidth (100,000 Mbps), default interface bandwidth (10 Gbps) and rounding
<!-- only: srl -->
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `reference-bandwidth` (kbps) and interface `metric`
- [Nokia SR Linux 25.10 YANG, `srl_nokia-ospf.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): defaults `reference-bandwidth 400000000` kbps, `preference 10`, `external-preference 150`
<!-- /only -->
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `auto-cost reference-bandwidth` (Mbps), `ip ospf cost`, and `show ip ospf route`
- Live output from `ospf-lsdb-spf-spf-costs-frr` (FRR 10.4.1, Dec 2026): `show running-config` after `auto-cost reference-bandwidth 200000`, also with `vtysh -d ospfd`, and the warning printed by `no auto-cost reference-bandwidth`
<!-- only: srl -->
- [Cisco IOS XE auto-cost command reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-a1.html): the 100 Mbps default reference bandwidth
<!-- /only -->
<!-- only: frr -->
- [Nokia SR Linux 25.10 YANG model, srl_nokia-ospf.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): `reference-bandwidth` unit (kbps)
<!-- /only -->
- [RFC 6987 §3 and §4](https://www.rfc-editor.org/rfc/rfc6987.html#section-3): MaxLinkMetric (0xFFFF) and how older routers treat it
- J. Moy, ["OSPF Protocol Analysis"](https://www.rfc-editor.org/rfc/rfc1245.html), RFC 1245, July 1991: what a metric can stand for (§2.0) (Introduction)
- E. W. Dijkstra, ["A Note on Two Problems in Connexion with Graphs"](https://ir.cwi.nl/pub/9256/9256D.pdf), Numerische Mathematik 1, pp. 269–271, 1959: publication year and the nearest-branch-first construction (Introduction)
