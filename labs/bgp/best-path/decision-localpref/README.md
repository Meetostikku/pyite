# The decision process, Weight vs LOCAL_PREF, and eBGP over iBGP

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol that runs between separately run networks, each an **Autonomous System (AS)**. Every route carries path attributes, among them the `AS_PATH`, the list of ASes the route has crossed, and a router rejects a route that already lists its own AS. `bgp-ebgp-fundamentals-fsm-session` tells the protocol's full story, and `bgp-primer` covers the basics.

**The problem.** Inside one organization, an Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS) picks the path with the lowest total link cost. Between separate ASes that doesn't work. Each AS keeps its internal link costs to itself. And business matters more than hop count. Gao and Rexford's guideline is to prefer a route through a customer over one through a peer or provider, in part because an Internet Service Provider (ISP) does not have to pay its customer to carry traffic ([Gao and Rexford, §V](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf)). An operator may also rank a free peer above paid transit.

**Where the answer came from.** A 1990 guide to applying BGP in the Internet named the difficulty. A distance-vector protocol such as the Routing Information Protocol (RIP) compares one number per path, such as a hop count. Between ASes there is no universally agreed-upon metric, and each AS may have its own criteria for judging paths. The guide's answer was a function that gives each feasible path a *degree of preference*, with the criteria set in the router's configuration, and the path with the highest degree wins ([Request for Comments (RFC) 1164 §4.1](https://www.rfc-editor.org/rfc/rfc1164.html#section-4.1)). Today's specification, RFC 4271, still calls the first phase of its decision process the calculation of the degree of preference (§9.1.1).

**One AS, one decision.** A router may hold several paths to one prefix, and every router in the AS makes its own choice. The specification adds a hard requirement: BGP speakers inside one AS must not make conflicting choices that would cause forwarding loops (RFC 4271 §9.1.2). That is why the choice follows a fixed list of rules, and why the AS needs a way to share one preference among all its routers.

**Why LOCAL_PREF was added.** BGP had no such attribute before version 4. A 1995 report on the new version gives the reason: a local operator should be able to override the standard choice of path without configuring the preference on each router ([RFC 1773, Metrics](https://www.rfc-editor.org/rfc/rfc1773.html)). The report also noted that a common default would help routers from different vendors work together in one AS. The specification still doesn't define one (RFC 4277 §8).

**Where this lab fits.** This is the first of four labs in the best-path series of the BGP module, and it comes after the Internal BGP (iBGP) and route-reflection series (`bgp-ibgp-route-reflection-route-reflection`). Here you trace the whole decision list and steer the AS's outbound traffic with its first standard step, `LOCAL_PREF`. The next labs take the later steps one at a time: `as-path-prepending` (path length and `ORIGIN`, and influencing inbound traffic), `med-comparison` (the Multi-Exit Discriminator) and `multipath-ecmp` (sharing traffic over tied paths).

## Before you start

- `bgp-ibgp-route-reflection-route-reflection`: Internal Border Gateway Protocol (iBGP) sessions between loopbacks, `next-hop-self`, and route reflection.

You should also know that a router can use a route only if it can reach the route's next hop, and that each route carries path attributes: values, such as the list of networks it has crossed, that travel with it.

## Scenario

<!-- only: srl -->
Your network is **Autonomous System (AS) 65001**. It is dual-homed to two upstream Internet Service Providers (ISPs): `isp1` (AS 65100) and `isp2` (AS 65200). You have two border routers:
<!-- /only -->
<!-- only: frr -->
Your network is **Autonomous System (AS) 65001**. It is dual-homed to two upstream Internet Service Providers (ISPs): `isp1` (AS 65100) and `isp2` (AS 65200). You have two border routers, both running FRRouting (FRR):
<!-- /only -->

<!-- only: srl -->
- `edge1` (Nokia SR Linux) connects to both ISPs and to host `h1`.
- `edge2` (FRRouting (FRR)) connects to `isp2` only. It runs Intermediate System to Intermediate System (IS-IS) Level 2 with `edge1`, plus an Internal Border Gateway Protocol (iBGP) session between the two loopbacks.
<!-- /only -->
<!-- only: frr -->
- `edge1` connects to both ISPs and to host `h1`.
- `edge2` connects to `isp2` only. It runs Intermediate System to Intermediate System (IS-IS) Level 2 with `edge1`, plus an Internal Border Gateway Protocol (iBGP) session between the two loopbacks.
<!-- /only -->

Both ISPs reach `dst` (AS 65300). `dst` originates `192.168.2.0/24`, where `h2` lives, and four test prefixes, `198.51.100.0/24` to `198.51.103.0/24`. In this lab you trace the Border Gateway Protocol (BGP) decision waterfall. Then you use `LOCAL_PREF` to steer outbound traffic for the whole AS.

| Node | Platform | Role / AS | Loopback | Interfaces |
|---|---|---|---|---|
<!-- only: srl -->
| `edge1` | SR Linux | Primary border, AS 65001 | `10.255.0.1/32` | `e1-1` → `isp1`, `e1-2` → `isp2`, `e1-3` → `edge2`, `e1-4` `192.168.1.1/24` → `h1` |
<!-- /only -->
<!-- only: frr -->
| `edge1` | FRR | Primary border, AS 65001 | `10.255.0.1/32` | `eth1` → `isp1`, `eth2` → `isp2`, `eth3` → `edge2`, `eth4` `192.168.1.1/24` → `h1` |
<!-- /only -->
| `edge2` | FRR | Secondary border, AS 65001 | `10.255.0.2/32` | `eth1` → `edge1`, `eth2` `10.0.4.0/31` → `isp2` |
| `isp1`, `isp2` | FRR | Transit A / B, AS 65100 / 65200 | `10.255.0.3/32`, `.4/32` | `isp1` → `edge1`, `dst`; `isp2` → `edge1`, `edge2`, `dst` |
| `dst` | FRR | Destination, AS 65300 | `10.255.0.5/32` | `eth1` → `isp1`, `eth2` → `isp2`, `eth3` `192.168.2.1/24` → `h2` |

## Concepts for this lab

**The gist.** So BGP doesn't add up costs. A route carries **path attributes**, and a router may hold several routes, here called paths, to one prefix. When it does, it compares them against a fixed list of rules, top to bottom. The first rule where one path is better decides, and nothing below it is looked at. This lab calls that list the **decision waterfall**. Request for Comments (RFC) 4271 §9.1 defines the standard steps, and vendors add a few of their own.

The steps, numbered as in the table in the first Part:

<!-- only: srl -->
- **Step 0, highest Weight** (FRR and Cisco only). A number local to one router, never put on the wire. The default is `0` for received routes and `32768` for routes the router originates. Nokia's documented SR Linux best-path list has no Weight step ([Nokia SR Linux BGP documentation](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html)).
<!-- /only -->
<!-- only: frr -->
- **Step 0, highest Weight** (FRR and Cisco only). A number local to one router, never put on the wire. The default is `0` for received routes and `32768` for routes the router originates. It isn't in the RFC, and Nokia's documented SR Linux best-path list has no Weight step ([Nokia SR Linux BGP documentation](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html)).
<!-- /only -->
- **Step 1, highest `LOCAL_PREF`** (common default `100`, attribute type `5`, RFC 4271 §5.1.5). A well-known discretionary 32-bit unsigned number. It travels over iBGP to every router in your AS, and is stripped at External BGP (eBGP) borders. It sits at the top of the RFC waterfall, so it is the main tool for steering the whole AS's outbound traffic.
- **Step 2, locally originated** beats received.
- **Step 3, shortest `AS_PATH`**: fewest AS hops. The attribute lists the ASes the route has crossed.
- **Step 4, lowest BGP ORIGIN Path Attribute (`ORIGIN`)**. It records how the route first entered BGP: `i` (IGP) < `e` (the legacy Exterior Gateway Protocol (EGP)) < `?` (incomplete).
- **Step 5, lowest Multi-Exit Discriminator (MED)**. A number a neighbor AS attaches to its routes to say which of several links between you it prefers. By default it is compared only between paths from the same neighbor AS.
- **Step 6, eBGP over iBGP**: a direct external exit beats crossing your own backbone.
- **Step 7, lowest IGP cost to `NEXT_HOP`**, the address the route tells you to send packets toward. This is **hot-potato routing**: hand outbound packets to the neighbor AS at your nearest exit, so the neighbor carries them the rest of the way.
- **Step 8, multipath**: if the paths tie through step 7 and sharing is allowed, install several of them for forwarding. The router still picks one of them as best, at step 9.
- **Step 9, the last resorts**, in this order:
<!-- only: srl -->
  - **9a, the oldest eBGP path** (RFC 5004). This is FRR's default, to avoid churn, unless `bgp bestpath compare-routerid` is set.
<!-- /only -->
<!-- only: frr -->
  - **9a, the oldest eBGP path** (RFC 5004). This is FRR's default, to avoid churn, unless `bgp bestpath compare-routerid` is set, as it is on both `edge1` and `edge2` here.
<!-- /only -->
  - **9b, the lowest Router ID**, or `ORIGINATOR_ID` for reflected routes.
  - **9c, the shortest `CLUSTER_LIST`**, the list of reflectors a reflected route has passed.
  - **9d, the lowest peer Internet Protocol (IP) address.**

RFC 4271 §9.1.2.2(f) and (g) define 9b and 9d. Route reflection adds the originator and cluster-list rules ([RFC 4456 §9](https://www.rfc-editor.org/rfc/rfc4456.html#section-9)).

**One set of numbers.** This series counts Weight as step 0, because it isn't in the RFC, and uses the numbers above everywhere. Other sources count differently. RFC 4271 uses letters. FRR 10.4's documentation starts at 1 with weight, so its router-ID check is number 11. Compare rules by name, not by number, when you read them.

```mermaid
flowchart TD
  W["0. Highest Weight"] --> L["1. Highest LOCAL_PREF"]
  L --> O["2. Locally originated"]
  O --> P["3. Shortest AS_PATH"]
  P --> G["4. Lowest ORIGIN"]
  G --> M["5. Lowest MED"]
  M --> E["6. eBGP over iBGP"]
  E --> I["7. Lowest IGP cost"]
  I --> X["8. Multipath if tied"]
  X --> R["9. Last resorts: 9a oldest eBGP path, 9b Router ID, 9c CLUSTER_LIST, 9d peer IP"]
```

RFC 4271 frames this as three phases: rate each route, pick one per prefix, advertise only the winner. A fold in the first Part explains them in plain terms.

**Set once, obeyed everywhere.** LOCAL_PREF was added in BGP version 4 so that an operator could override the standard choice without configuring every router (see the Introduction). You'll do exactly that in Task 1, setting a value on one router and watching the other obey. The specification doesn't define a default: 100 is common practice, not a rule in the RFC (RFC 4277 §8). So where vendors mix, set the values you depend on rather than trusting the default.

**Where to read the decision.**

<!-- only: srl -->
- On FRR (`edge2`), the table view `show bgp ipv4 unicast` marks the winner with `>`. A path learned over iBGP shows `i`. The `LocPrf` column is blank on eBGP routes, which means the implicit default `100`. The per-prefix view, `show bgp ipv4 unicast <prefix>`, ends the winner's entry with `best (<reason>)`.
- On SR Linux (`edge1`), `show network-instance default protocols bgp routes ipv4 prefix <prefix> detail` marks the winner `<Best,Valid,Used,>`. Every path that lost prints the step it lost at, under `Tie Break Reason`.
<!-- /only -->
<!-- only: frr -->
The table view, `show bgp ipv4 unicast`, marks the winner with `>`. A path learned over iBGP shows `i`. The `LocPrf` column is blank on eBGP routes, which means the implicit default `100`. The per-prefix view, `show bgp ipv4 unicast <prefix>`, ends the winner's entry with `best (<reason>)`.

Read that reason with care. FRR doesn't sort all the paths at once. It walks the list and compares the best-so-far with the next path, one pair at a time. The reason it prints is the step that decided the **last** comparison the winner took part in. It is not always the step where every loser fell out. With three paths, one may have lost on `ORIGIN` while the label says `Peer Type`, because the winner's last duel was against an iBGP path. When the reason surprises you, compare the paths' attributes yourself, from the top of the waterfall down.
<!-- /only -->

For a worked tie-break walkthrough and the full iBGP model, see `bgp-reading-ibgp-and-best-path`.

## The BGP decision waterfall and `LOCAL_PREF`

RFC 4271 §9.1 defines a strict **tie-breaking waterfall**. It applies to every route whose `NEXT_HOP` is reachable and whose `AS_PATH` has no loop. These are the RFC's own steps, with this series' numbers. The missing numbers are the vendor and route-reflection additions:

```mermaid
flowchart TD
  S1["1. Highest LOCAL_PREF"] -->|tie| S3["3. Shortest AS_PATH"]
  S3 -->|tie| S4["4. Lowest ORIGIN (i < e < ?)"]
  S4 -->|tie| S5["5. Lowest MED (same neighbor AS)"]
  S5 -->|tie| S6["6. eBGP over iBGP"]
  S6 -->|tie| S7["7. Lowest IGP cost to NEXT_HOP"]
  S7 -->|tie| S9["9b. Lowest Router ID, then 9d. lowest peer IP"]
```

It works like booking a flight with strict rules: first choose your preferred airline (`LOCAL_PREF`), if tied choose fewest stops (`AS_PATH`), if tied choose a direct exit over a transfer (`eBGP > iBGP`), and so on.

Inspect the starting BGP tables on `edge1` and `edge2`:

<!-- only: srl -->
```on:edge1
show network-instance default protocols bgp routes ipv4 summary
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
show bgp summary
show bgp ipv4 unicast
```

```vendors
ios-xe:
  cmd: |
    show ip bgp summary
    show ip bgp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp summary
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-s-commands-stee-4.html
```
<!-- /only -->

```on:edge2
show bgp ipv4 unicast
```

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show bgp ipv4 unicast
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
junos:
  cmd: show route protocol bgp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-peering-sessions.html
sros:
  cmd: show router bgp routes
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1224-ebgp-def-reject-policy-md-cli.html
```
<!-- /only -->
<!-- only: frr -->
`edge1` has three sessions up (`isp1`, `isp2`, and `edge2` over iBGP) and three paths for each remote prefix:
<!-- /only -->

<!-- only: srl -->
Three tie-breakers are already at work:
<!-- /only -->
<!-- only: frr -->
```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65100        18         9        6    0    0 00:00:44            5        1 isp1
10.0.2.1        4      65200        16         9        6    0    0 00:00:44            5        1 isp2
10.255.0.2      4      65001         5         7        6    0    0 00:00:17            5        6 edge2

     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   0.0.0.0                  0         32768 i
 *>  192.168.2.0/24   10.0.1.1                               0 65100 65300 i
 *                    10.0.2.1                               0 65200 65300 i
 * i                  10.255.0.2                    100      0 65200 65300 i
 *>  198.51.100.0/24  10.0.1.1                               0 65100 65300 i
 *                    10.0.2.1                               0 65200 65300 i
 * i                  10.255.0.2                    100      0 65200 65300 i
 ...
 *>  198.51.103.0/24  10.0.2.1                               0 65200 65300 i
 * i                  10.255.0.2                    100      0 65200 65300 i
 *                    10.0.1.1                               0 65100 65300 ?
```
<!-- /only -->

<!-- only: srl -->
- On `edge1`, `198.51.103.0/24` chooses `isp2` (`ORIGIN i`) over `isp1` (`ORIGIN ?`) at Step 4.
<!-- /only -->
<!-- only: frr -->
Several tie-breakers are already at work:

- On `edge1`, `198.51.103.0/24` chooses `isp2` (`ORIGIN i`) over `isp1` (`ORIGIN ?`) at Step 4. `edge2`'s iBGP copy loses at Step 6 (`eBGP > iBGP`).
<!-- /only -->
- On `edge1`, `192.168.2.0/24` ties all the way down to Router ID (Step 9b). `isp1` wins, because `10.255.0.3` is lower than `10.255.0.4`.
<!-- only: srl -->
- On `edge2`, every prefix arrives twice: over eBGP from `isp2` (`10.0.4.1`) and over iBGP from `edge1` (`10.255.0.1`). `edge2` picks `isp2` at Step 6 (`eBGP > iBGP`).
<!-- /only -->
<!-- only: frr -->
- `edge1`'s own local area network (LAN) shows Weight `32768` and next hop `0.0.0.0`. It is locally originated, by `network 192.168.1.0/24`.
- On `edge2`, every prefix arrives twice: over eBGP from `isp2` (`10.0.4.1`) and over iBGP from `edge1` (`10.255.0.1`). `edge2` picks `isp2` at Step 6.
<!-- /only -->

Step through both decisions on the lab's routers before you change anything:

<!-- only: srl -->
```show
title: Three tie-breakers already deciding routes
text: Simulated. The starting state, one decision at a time.
tables:
  "Who wins, and at which step":
    columns: [router, prefix, winner, step]
    rows: []
simulate:
  - caption: isp1 and isp2 both offer 198.51.103.0/24 to edge1 with AS_PATH length 2. isp1's route has ORIGIN incomplete (?), isp2's has ORIGIN IGP (i).
    send:
      - {from: isp1, to: edge1, label: "103/24 len 2, ORIGIN ?", color: "#2b8a3e"}
      - {from: isp2, to: edge1, label: "103/24 len 2, ORIGIN i", color: "#2b8a3e"}
  - caption: LOCAL_PREF ties at 100 and the path lengths tie, so step 4 decides. IGP (i) beats incomplete (?), and isp2 wins.
    ports: {edge1:e1-2: {text: "best: ORIGIN", tone: ok}}
    tables: {"Who wins, and at which step": {set: [[edge1, "198.51.103.0/24", isp2, "4 ORIGIN"]]}}
  - caption: For 192.168.2.0/24 everything ties, right through IGP cost. edge1 falls back on router ID, and isp1's 10.255.0.3 is lower than isp2's 10.255.0.4.
    ports: {edge1:e1-2: null}
    tables: {"Who wins, and at which step": {set: [[edge1, "192.168.2.0/24", isp1, "9b router ID"]]}}
  - caption: edge2 hears every prefix twice, over eBGP from isp2 and over iBGP from edge1. With everything else tied, step 6 prefers the eBGP path through isp2.
    send:
      - {from: isp2, to: edge2, label: "eBGP path", color: "#2b8a3e"}
      - {from: edge1, to: edge2, label: "iBGP path", color: "#1c7ed6"}
    ports: {edge2:eth2: {text: "best: eBGP", tone: ok}}
    tables: {"Who wins, and at which step": {set: [[edge2, "all four", isp2, "6 eBGP > iBGP"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Three tie-breakers already deciding routes
text: Simulated. The starting state, one decision at a time.
tables:
  "Who wins, and at which step":
    columns: [router, prefix, winner, step]
    rows: []
simulate:
  - caption: isp1 and isp2 both offer 198.51.103.0/24 to edge1 with AS_PATH length 2. isp1's route has ORIGIN incomplete (?), isp2's has ORIGIN IGP (i).
    send:
      - {from: isp1, to: edge1, label: "103/24 len 2, ORIGIN ?", color: "#2b8a3e"}
      - {from: isp2, to: edge1, label: "103/24 len 2, ORIGIN i", color: "#2b8a3e"}
  - caption: LOCAL_PREF ties at 100 and the path lengths tie, so step 4 decides. IGP (i) beats incomplete (?), and isp2 wins.
    ports: {edge1:eth2: {text: "best: ORIGIN", tone: ok}}
    tables: {"Who wins, and at which step": {set: [[edge1, "198.51.103.0/24", isp2, "4 ORIGIN"]]}}
  - caption: For 192.168.2.0/24 everything ties, right through IGP cost. edge1 falls back on router ID, and isp1's 10.255.0.3 is lower than isp2's 10.255.0.4.
    ports: {edge1:eth2: null}
    tables: {"Who wins, and at which step": {set: [[edge1, "192.168.2.0/24", isp1, "9b router ID"]]}}
  - caption: edge2 hears every prefix twice, over eBGP from isp2 and over iBGP from edge1. With everything else tied, step 6 prefers the eBGP path through isp2.
    send:
      - {from: isp2, to: edge2, label: "eBGP path", color: "#2b8a3e"}
      - {from: edge1, to: edge2, label: "iBGP path", color: "#1c7ed6"}
    ports: {edge2:eth2: {text: "best: eBGP", tone: ok}}
    tables: {"Who wins, and at which step": {set: [[edge2, "all four", isp2, "6 eBGP > iBGP"]]}}
```
<!-- /only -->

<!-- only: frr -->
```on:edge2
show bgp ipv4 unicast 198.51.100.0/24
```
<!-- /only -->

<!-- only: srl -->
What the routers themselves printed for those three decisions, before Task 1:
<!-- /only -->
<!-- only: frr -->
```text
BGP routing table entry for 198.51.100.0/24, version 2
Paths: (2 available, best #1, table default)
  Advertised to peers:
  10.255.0.1
  65200 65300
    10.0.4.1 from 10.0.4.1 (10.255.0.4)
      Origin IGP, valid, external, best (Peer Type)
  65100 65300
    10.255.0.1 (metric 20) from 10.255.0.1 (10.255.0.1)
      Origin IGP, localpref 100, valid, internal
```
<!-- /only -->

<!-- only: srl -->
```show
title: "Three decisions, in the routers' own words"
text: Each path's AS path, ORIGIN and the reason it lost, from edge1's route detail and edge2's show bgp.
simplifies: Two paths per decision; edge1's third, iBGP copy of each prefix (it lost on ebgp-route) is left out.
scene:
  type: table
  from: "bgp-best-path-decision-localpref, VM run before Task 1, edge1 route detail and edge2 show bgp"
tables:
  "Who wins, and why":
    columns: [path, at, AS path, ORIGIN, result]
    rows:
      - ["198.51.103.0/24 via isp1", edge1, "65100 65300", "? incomplete", "Valid"]
      - ["198.51.103.0/24 via isp2", edge1, "65200 65300", "i IGP", "Best,Valid,Used"]
      - ["192.168.2.0/24 via isp1", edge1, "65100 65300", "i IGP", "Best,Valid,Used"]
      - ["192.168.2.0/24 via isp2", edge1, "65200 65300", "i IGP", "Valid"]
      - ["198.51.100.0/24 via isp2", edge2, "65200 65300", "i IGP", "valid, external, best"]
      - ["198.51.100.0/24 via edge1", edge2, "65100 65300", "i IGP", "valid, internal"]
simulate:
  - caption: "198.51.103.0/24: both paths are 2 ASes long, so ORIGIN decides. IGP (i) beats incomplete (?), and edge1 prints Tie Break Reason: origin on isp1's path."
    tables: {"Who wins, and why": {set: [["198.51.103.0/24 via isp1", edge1, "65100 65300", "? incomplete", "lost: origin"]]}}
    mark: {"Who wins, and why": {"198.51.103.0/24 via isp1": {ORIGIN: bad, result: bad}, "198.51.103.0/24 via isp2": {ORIGIN: ok, result: ok}}}
  - caption: "192.168.2.0/24: everything ties, right through IGP cost. edge1 falls back on the peer's router ID: isp1's 10.255.0.3 is lower than isp2's 10.255.0.4."
    tables: {"Who wins, and why": {set: [["192.168.2.0/24 via isp2", edge1, "65200 65300", "i IGP", "lost: peer-router-id"]]}}
    mark: {"Who wins, and why": {"192.168.2.0/24 via isp1": {result: ok}, "192.168.2.0/24 via isp2": {result: bad}}}
  - caption: "On edge2 (FRR) the same prefix arrives over eBGP from isp2 and over iBGP from edge1, both with LOCAL_PREF 100. eBGP beats iBGP, and FRR names the step: best (Peer Type)."
    tables: {"Who wins, and why": {set: [["198.51.100.0/24 via isp2", edge2, "65200 65300", "i IGP", "best (Peer Type)"]]}}
    mark: {"Who wins, and why": {"198.51.100.0/24 via isp2": {result: ok}, "198.51.100.0/24 via edge1": {result: muted}}}
```
<!-- /only -->
<!-- only: frr -->
`(metric 20)` is the IS-IS cost to the iBGP next hop `10.255.0.1`: the number Step 7 would compare. `(10.255.0.4)` after `from` is the peer's Router ID.
<!-- /only -->

| Step | Attribute / rule | Preferred | Scope |
|---|---|---|---|
<!-- only: srl -->
| 0 | **Weight** *(FRR/Cisco only; not on SR Linux)* | Highest | Local router only |
<!-- /only -->
<!-- only: frr -->
| 0 | **Weight** *(FRR/Cisco only, not in the RFC)* | Highest | Local router only |
<!-- /only -->
| 1 | **Local Preference (`LOCAL_PREF`)** (RFC 4271 §9.1.1) | Highest (default `100`) | Local AS (iBGP only) |
| 2 | **Locally originated** | Local over received | Local router |
| 3 | **`AS_PATH` length** (RFC 4271 §9.1.2.2(a)) | Shortest | Global |
| 4 | **`ORIGIN`** (RFC 4271 §9.1.2.2(b)) | `IGP (i)` < `EGP (e)` < `Incomplete (?)` | Global |
| 5 | **Multi-Exit Discriminator (`MED`)** (RFC 4271 §9.1.2.2(c)) | Lowest (same neighbor AS) | Adjacent ASes |
| 6 | **Peer type** (RFC 4271 §9.1.2.2(d)) | eBGP over iBGP | Local router |
| 7 | **IGP cost to `NEXT_HOP`** (RFC 4271 §9.1.2.2(e)) | Lowest (hot-potato) | Local AS |
| 8 | **Multipath** | Several tied paths installed, if allowed | Local router |
| 9a | **Oldest eBGP path** (RFC 5004) | The one already selected (FRR's default) | Local router |
| 9b | **Router ID** (RFC 4271 §9.1.2.2(f)) | Lowest; the originator's ID if reflected | Local router |
| 9c | **Cluster-list length** (RFC 4456 §9) | Shortest | Local router |
| 9d | **Peer IP address** (RFC 4271 §9.1.2.2(g)) | Lowest | Local router |

Here is the whole walk for one prefix, 192.168.2.0/24 on edge1 before Task 1. edge1 holds three paths: one from each provider, and edge2's iBGP copy of isp2's.

| Step | via isp1 | via isp2 | via edge2 | Result |
|---|---|---|---|---|
<!-- only: srl -->
| 0 Weight | not used | not used | not used | SR Linux has no such step |
<!-- /only -->
<!-- only: frr -->
| 0 Weight | 0 | 0 | 0 | tie |
<!-- /only -->
| 1 LOCAL_PREF | 100 | 100 | 100 | tie |
| 2 locally originated | no | no | no | tie |
| 3 AS_PATH length | 2 | 2 | 2 | tie |
| 4 ORIGIN | i | i | i | tie |
| 5 MED | none | none | none | tie |
| 6 peer type | eBGP | eBGP | iBGP | edge2's copy is out |
| 7 IGP cost | same | same | out | tie |
<!-- only: srl -->
| 8 multipath | one path allowed | one path allowed | out | nothing to share |
| 9a oldest path | not used | not used | out | SR Linux goes to Router ID |
<!-- /only -->
<!-- only: frr -->
| 8 multipath | not enabled | not enabled | out | nothing to share (and the neighbor ASes differ) |
| 9a oldest path | skipped | skipped | out | compare-routerid is set |
<!-- /only -->
| 9b Router ID | 10.255.0.3 | 10.255.0.4 | out | isp1 wins |

The first six rows decide nothing, one row removes a path, and the last row picks the winner. Task 1 changes a single value in row 1, for another prefix, and none of the rows below it will matter.

Because Weight stays inside one router, operators use **`LOCAL_PREF`** (Step 1) to steer **every** router in an AS toward a chosen exit.

**Predict:** Once `edge1` stamps `local-preference 200` on `198.51.100.0/24` inbound from `isp1`, will `edge2` stick with its direct eBGP peer `isp2` (`10.0.4.1`) or switch to the iBGP path through `edge1` (`10.255.0.1`)?

<!-- only: srl -->
**Task 1.** On `edge1` (SR Linux), add prefix-set `pfx-lp` matching `198.51.100.0/24` and statement `10` in policy `import-isp1` setting `local-preference 200`:
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `edge1`, add prefix-list `pfx-lp` matching `198.51.100.0/24` and a new sequence `10` in route-map `import-isp1` (already applied inbound from `isp1`, with a catch-all `permit 100`) that sets `local-preference 200`:
<!-- /only -->

<!-- only: srl -->
```on:edge1
enter candidate
set / routing-policy prefix-set pfx-lp prefix 198.51.100.0/24 mask-length-range exact
set / routing-policy policy import-isp1 statement 10 match prefix prefix-set pfx-lp
set / routing-policy policy import-isp1 statement 10 action policy-result accept
set / routing-policy policy import-isp1 statement 10 action bgp local-preference set 200
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
configure terminal
ip prefix-list pfx-lp seq 10 permit 198.51.100.0/24
route-map import-isp1 permit 10
 match ip address prefix-list pfx-lp
 set local-preference 200
end
```
<!-- /only -->

<!-- only: srl -->
```vendors
junos:
  cmd: |
    set policy-options policy-statement import-isp1 term 1 from route-filter 198.51.100.0/24 exact
    set policy-options policy-statement import-isp1 term 1 then local-preference 200
    set policy-options policy-statement import-isp1 term 1 then accept
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/basic-routing-policies.html
sros:
  cmd: |
    /configure policy-options prefix-list "pfx-lp" prefix 198.51.100.0/24 type exact
    /configure policy-options policy-statement "import-isp1" entry 10 from prefix-list ["pfx-lp"]
    /configure policy-options policy-statement "import-isp1" entry 10 action action-type accept
    /configure policy-options policy-statement "import-isp1" entry 10 action local-preference 200
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/route-policies.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    route-map import-isp1 permit 10
     # match 198.51.100.0/24 here, as in the FRR config
     set local-preference 200
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-external-sp-0.html
junos:
  cmd: |
    # pfx-lp: a policy-options prefix-list holding 198.51.100.0/24
    set policy-options policy-statement import-isp1 term lp from prefix-list pfx-lp
    set policy-options policy-statement import-isp1 term lp then local-preference 200
    set policy-options policy-statement import-isp1 term lp then accept
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/policy-configuring-actions-in-routing-policy-terms.html
```

Sequence `10` runs before `100`, so only `198.51.100.0/24` gets the new value. Every other prefix falls through to `permit 100` unchanged. You don't need to reset the session. FRR notices the changed route-map, waits out its `bgp route-map delay-timer` (5 seconds by default), and re-runs the inbound policy over the routes it already has.
<!-- /only -->

Inspect `198.51.100.0/24` on both `edge1` and `edge2`:

<!-- only: srl -->
```on:edge1
show network-instance default protocols bgp routes ipv4 prefix 198.51.100.0/24 detail
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
show bgp ipv4 unicast 198.51.100.0/24
```

```vendors
ios-xe:
  cmd: show ip bgp 198.51.100.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 198.51.100.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp routes 198.51.100.0/24 detail
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```
<!-- /only -->

```on:edge2
show bgp ipv4 unicast 198.51.100.0/24
```

<!-- only: frr -->
On `edge1`, `isp1`'s path now carries `localpref 200` and wins with `best (Local Pref)`:

```text
  65100 65300
    10.0.1.1 from 10.0.1.1 (10.255.0.3)
      Origin IGP, localpref 200, valid, external, best (Local Pref)
  65200 65300
    10.0.2.1 from 10.0.2.1 (10.255.0.4)
      Origin IGP, valid, external
```

The iBGP path from `edge2` has disappeared from `edge1`'s list. Why? A BGP router advertises only its own best path, and `edge2`'s best path is now one it learned over iBGP. iBGP split horizon forbids passing an iBGP-learned route to another iBGP peer ([RFC 4271 §9.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2)), so `edge2` withdrew its copy. (And `ISP-OUT` lets only `192.168.1.0/24` out to `isp2`, so `edge2` prints `Not advertised to any peer`.)

<!-- /only -->
On `edge2`, the best path flipped from direct eBGP (`10.0.4.1`) to iBGP (`10.255.0.1`) with `best (Local Pref)`:
<!-- only: frr -->

```text
  Not advertised to any peer
  65100 65300
    10.255.0.1 (metric 20) from 10.255.0.1 (10.255.0.1)
      Origin IGP, localpref 200, valid, internal, best (Local Pref)
  65200 65300
    10.0.4.1 from 10.0.4.1 (10.255.0.4)
      Origin IGP, valid, external
```

and in `show bgp ipv4 unicast` on `edge2`:
<!-- /only -->

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>i 198.51.100.0/24  10.255.0.1                    200      0 65100 65300 i
 *                    10.0.4.1                               0 65200 65300 i
```

How to read FRR's table columns:

- `*` means valid, and `>` marks the best path. The `i` after them means learned over iBGP, here from `edge1` (`10.255.0.1`).
- `Metric` is the MED. It is blank when the route carries none.
- `LocPrf` is `200` on the iBGP path. It is blank on the eBGP path, which means the implicit default `100`.
- `Weight` is `0` on both.
- `Path` lists the `AS_PATH`, followed by the `ORIGIN` code (`i`).

The change reached `edge2` in one iBGP UPDATE. Press **▶ Live** to catch the next one on `edge1–edge2`, or step through the two messages:

<!-- only: srl -->
```show
title: LOCAL_PREF 200 propagates across iBGP and overrides edge2's direct eBGP exit
text: After Task 1 sets LOCAL_PREF 200 on edge1 for 198.51.100.0/24, edge1 advertises it over iBGP to edge2, overriding edge2's direct eBGP path to isp2.
live: {link: "edge1:e1-3", filter: "tcp port 179", match: UPDATE, label: "iBGP UPDATE (LP 200)", color: "#2b8a3e"}
simulate:
  - caption: isp1's eBGP UPDATE for 198.51.100.0/24 carries no LOCAL_PREF; the attribute never crosses an AS border. edge1's inbound policy import-isp1 stamps LOCAL_PREF 200 on it as it arrives.
    send:
      - {from: isp1, to: edge1, label: "eBGP UPDATE 198.51.100.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65100 65300, NEXT_HOP: 10.0.1.1}, tag: [NLRI, AS_PATH]}
    ports: {edge1:e1-1: {text: "LP 200", tone: ok}}
  - caption: edge1's new best path goes to edge2 over iBGP with LOCAL_PREF 200 inside and NEXT_HOP edge1's loopback, 10.255.0.1. On edge2, 200 beats the direct isp2 path's default 100 at step 1.
    send:
      - {from: edge1, to: edge2, label: "iBGP UPDATE (LP=200, NH=.1)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65100 65300, LOCAL_PREF: "200", NEXT_HOP: 10.255.0.1}, new: [LOCAL_PREF], tag: [LOCAL_PREF, NEXT_HOP]}
    ports: {edge2:eth1: {text: "best: LP 200", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: LOCAL_PREF 200 propagates across iBGP and overrides edge2's direct eBGP exit
text: After Task 1 sets LOCAL_PREF 200 on edge1 for 198.51.100.0/24, edge1 advertises it over iBGP to edge2, overriding edge2's direct eBGP path to isp2.
live: {link: "edge1:eth3", filter: "tcp port 179", match: UPDATE, label: "iBGP UPDATE (LP 200)", color: "#2b8a3e"}
simulate:
  - caption: isp1's eBGP UPDATE for 198.51.100.0/24 carries no LOCAL_PREF; the attribute never crosses an AS border. edge1's inbound route-map import-isp1 stamps LOCAL_PREF 200 on it as it arrives.
    send:
      - {from: isp1, to: edge1, label: "eBGP UPDATE 198.51.100.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65100 65300, NEXT_HOP: 10.0.1.1}, tag: [NLRI, AS_PATH]}
    ports: {edge1:eth1: {text: "LP 200", tone: ok}}
  - caption: edge1's new best path goes to edge2 over iBGP with LOCAL_PREF 200 inside and NEXT_HOP edge1's loopback, 10.255.0.1. On edge2, 200 beats the direct isp2 path's default 100 at step 1.
    send:
      - {from: edge1, to: edge2, label: "iBGP UPDATE (LP=200, NH=.1)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65100 65300, LOCAL_PREF: "200", NEXT_HOP: 10.255.0.1}, new: [LOCAL_PREF], tag: [LOCAL_PREF, NEXT_HOP]}
    ports: {edge2:eth1: {text: "best: LP 200", tone: ok}}
```
<!-- /only -->

### What happened

`edge1` stamped `LOCAL_PREF = 200` on `198.51.100.0/24` and sent it over iBGP to `edge2`. Because `LOCAL_PREF` (Step 1) outranks `eBGP > iBGP` (Step 6), `edge2` abandoned its direct link to `isp2` and forwarded `198.51.100.0/24` across the internal link to `edge1`.

On the wire, the change is one 7-byte path attribute in the iBGP `UPDATE` that `edge1` sends to
`edge2` for `198.51.100.0/24` (RFC 4271 §4.3):

```figure
type: header
title: The LOCAL_PREF attribute edge1 sends to edge2 for 198.51.100.0/24 after Task 1
note: "Path attribute layout from RFC 4271 §4.3; LOCAL_PREF from §5.1.5."
fields:
  - {name: Optional, short: O, bits: 1, value: 0, about: "well-known: every BGP speaker understands it"}
  - {name: Transitive, short: T, bits: 1, value: 1, about: "always 1 for a well-known attribute"}
  - {name: Partial, short: P, bits: 1, value: 0}
  - {name: Extended Length, short: E, bits: 1, value: 0, about: "the length fits in one byte"}
  - {name: Unused flags, short: Unused, bits: 4, value: 0}
  - {name: Attribute Type Code, short: Type, bits: 8, value: "5 (LOCAL_PREF)"}
  - {name: Attribute Length, short: Length, bits: 8, value: 4}
  - {name: Value, bits: 32, value: 200, highlight: true, about: "an unsigned 32-bit number: higher is preferred"}
```

The flags byte is `0x40`, and the whole attribute is `40 05 04 00 00 00 c8`.

Two rules in RFC 4271
§5.1.5 keep it inside the AS. A speaker includes `LOCAL_PREF` in every `UPDATE` to an internal peer,
and must not send it to an external peer. If one arrives from an external peer anyway, the receiver
ignores it. (Confederations, which split one AS into sub-ASes, are the exception: [RFC 5065 §5.2](https://www.rfc-editor.org/rfc/rfc5065.html#section-5.2), which replaced the RFC 3065 that RFC 4271 cites, lifts the restriction.) That's why `isp2`'s route on `edge2` shows
the default `100`: `edge2` assigned it on import; it didn't come from `isp2`.

<!-- only: srl -->
```show
title: One LOCAL_PREF on edge1 moves edge2's exit
text: Simulated, in the order Task 1 produced it.
tables:
  "edge2: 198.51.100.0/24":
    columns: [path, LocPrf, type, result]
    rows:
      - [via isp2 10.0.4.1, "100", eBGP, best]
      - [via edge1 10.255.0.1, "100", iBGP, "-"]
simulate:
  - caption: edge1's import policy import-isp1 sets LOCAL_PREF 200 on 198.51.100.0/24 as it arrives from isp1. edge1 now prefers isp1 for this prefix.
    send: [{from: isp1, to: edge1, label: "UPDATE 198.51.100.0/24", color: "#2b8a3e"}]
    ports: {edge1:e1-1: {text: "LP 200", tone: ok}}
  - caption: edge1 sends its new best path to edge2 over iBGP. LOCAL_PREF travels with it.
    send: [{from: edge1, to: edge2, label: "iBGP LP 200 NH .1", color: "#2b8a3e"}]
  - caption: edge2 compares at step 1. 200 beats the eBGP path's default 100, so the iBGP path wins before step 6 is ever reached.
    ports: {edge2:eth1: {text: "best: LP 200", tone: ok}, edge2:eth2: {text: lost at step 1, tone: muted}}
    tables: {"edge2: 198.51.100.0/24": {set: [[via isp2 10.0.4.1, "100", eBGP, "lost: LP"], [via edge1 10.255.0.1, "200", iBGP, best]]}}
  - caption: Traffic edge2 forwards for 198.51.100.0/24 now crosses the internal link and leaves AS 65001 through isp1, though edge2 has its own link to isp2.
    send: [{path: [edge2, edge1, isp1, dst], label: "dst 198.51.100.1", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: One LOCAL_PREF on edge1 moves edge2's exit
text: Simulated, in the order Task 1 produced it.
tables:
  "edge2: 198.51.100.0/24":
    columns: [path, LocPrf, type, result]
    rows:
      - [via isp2 10.0.4.1, "100", eBGP, best]
      - [via edge1 10.255.0.1, "100", iBGP, "-"]
simulate:
  - caption: edge1's inbound route-map import-isp1 sets LOCAL_PREF 200 on 198.51.100.0/24 as it arrives from isp1. edge1 now prefers isp1 for this prefix.
    send: [{from: isp1, to: edge1, label: "UPDATE 198.51.100.0/24", color: "#2b8a3e"}]
    ports: {edge1:eth1: {text: "LP 200", tone: ok}}
  - caption: edge1 sends its new best path to edge2 over iBGP. LOCAL_PREF travels with it.
    send: [{from: edge1, to: edge2, label: "iBGP LP 200 NH .1", color: "#2b8a3e"}]
  - caption: edge2 compares at step 1. 200 beats the eBGP path's default 100, so the iBGP path wins before step 6 is ever reached.
    ports: {edge2:eth1: {text: "best: LP 200", tone: ok}, edge2:eth2: {text: lost at step 1, tone: muted}}
    tables: {"edge2: 198.51.100.0/24": {set: [[via isp2 10.0.4.1, "100", eBGP, "lost: LP"], [via edge1 10.255.0.1, "200", iBGP, best]]}}
  - caption: Traffic edge2 forwards for 198.51.100.0/24 now crosses the internal link and leaves AS 65001 through isp1, though edge2 has its own link to isp2.
    send: [{path: [edge2, edge1, isp1, dst], label: "dst 198.51.100.1", color: "#e8590c"}]
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: Weight, oldest eBGP path, and vendor differences</summary>

<!-- only: srl -->
**Weight:** Cisco-style Weight is not part of RFC 4271. FRR 10.4 implements it above `LOCAL_PREF` (default `0` for received routes, `32768` for locally originated routes); SR Linux 25.10 omits Weight and relies on `LOCAL_PREF`.
<!-- /only -->
<!-- only: frr -->
**Weight:** Cisco-style Weight is not part of RFC 4271. FRR 10.4 implements it above `LOCAL_PREF` (default `0` for received routes, `32768` for locally originated routes), set with `set weight` in an inbound route-map or `neighbor X weight N`. Because it never leaves the router, it steers only that one router, which is why `LOCAL_PREF` is the AS-wide tool. Nokia's SR Linux best-path list has no Weight step.
<!-- /only -->

<!-- only: srl -->
**Oldest eBGP path vs Router ID (RFC 5004):** FRR prefers the oldest established eBGP path by default to avoid churn when a lower-Router-ID peer flaps — unless `bgp bestpath compare-routerid` is configured (included in `edge2.conf` for deterministic tie-breaking). SR Linux compares Router ID deterministically at Step 9b by default and prints the losing step under `Tie Break Reason`.
<!-- /only -->
<!-- only: frr -->
**Oldest eBGP path vs Router ID (RFC 5004):** FRR prefers the oldest established eBGP path by default to avoid churn when a lower-Router-ID peer flaps — unless `bgp bestpath compare-routerid` is configured. Both `edge1` and `edge2` have it, so this lab's results don't depend on which session came up first; without it, restarting the lab could flip `192.168.2.0/24` between `isp1` and `isp2`. FRR prints `best (Older Path)` when that rule decides.
<!-- /only -->

**Where the oldest-path rule came from.** RFC 5004 says the idea was inspired by a route oscillation observed in one operator's network in 1998, and that the algorithm was implemented and deployed at that time ([§7](https://www.rfc-editor.org/rfc/rfc5004.html#section-7)). Its argument is that the router ID of an external peer is, to you, just a random number ([§1](https://www.rfc-editor.org/rfc/rfc5004.html#section-1)), so switching a working path for a lower number only creates churn.

The price is that the answer now depends on history: two routers with the same paths can choose differently because the paths arrived in a different order. Comparing router IDs instead is repeatable, but FRR's documentation warns of its own side effect: the router with the lowest ID may attract all the traffic for otherwise equal paths.

</details>

<details class="deeper"><summary>Going deeper: the three phases of RFC 4271 §9.1, in plain terms</summary>

RFC 4271 doesn't describe a "waterfall" directly. It splits the work into three phases, and the
waterfall is the inside of Phase 2:

1. **Phase 1, how much do I like each route?** For every route received over eBGP, local policy
   computes a *degree of preference*; in practice that is the `LOCAL_PREF` your import policy sets
   (or the default 100). For a route received over iBGP, the degree of preference *is* its
   `LOCAL_PREF`, already decided by the border router that learned it.
2. **Phase 2, pick one per prefix.** Throw out routes whose `NEXT_HOP` can't be resolved and routes
   with your own AS in `AS_PATH`. Among the rest, prefer the highest degree of preference; if there
   is a tie, apply the tie-break rules of §9.1.2.2 in order: path length, `ORIGIN`, MED within a
   neighbor AS, eBGP over iBGP, IGP cost, router ID, peer address. The winner goes into `Loc-RIB`
   and the forwarding table.
3. **Phase 3, tell others.** Run export policy over the winner, per peer, and fill `Adj-RIB-Out`.
   Only the winner is ever advertised, which is why a router can't tell its peers about its backup
   paths without Advertisement of Multiple Paths (ADD-PATH, [RFC 7911 §1](https://www.rfc-editor.org/rfc/rfc7911.html#section-1)).

Weight, "locally originated" and "oldest eBGP path" are vendor additions slotted into this frame.
The RFC steps are shared. So two routers from different vendors, with the same attributes in front
of them, normally pick the same winner. The exceptions are a vendor-specific step (FRR's weight, SR
Linux's route-table preference) or a knob such as `always-compare-med`.

**Phase 2 is per prefix.** The RFC defines the decision for each distinct destination ([§9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1)) and lets an implementation use any algorithm that gives the same results. By the lesson's own reasoning, that is what lets a router rerun the decision only for the prefix an `UPDATE` changed, instead of for the whole table.

</details>

<details class="deeper"><summary>Going deeper: designing LOCAL_PREF, and why Weight can loop traffic</summary>

**An example scheme.** One approach is to set `LOCAL_PREF` on import by business relationship, so the cheapest exit wins wherever it is. Gao and Rexford's guideline requires only that customer routes rank above peer and provider routes, and they suggest giving each kind of route its own range of values ([§V](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf)). The numbers below are the lesson's own illustration, and the reasons in the last column are its own too, except the first:

| Learned from | Example `LOCAL_PREF` | Why |
|---|---|---|
| a customer | 200 (or 120) | they pay you; carrying their traffic earns money |
| a settlement-free peer | 150 (or 100) | free, but you don't earn on it |
| a transit provider | 100 (or 80) | you pay per megabit |
| a backup link | 50 | use only if nothing else is left |

What matters is that every border router applies the same scheme, so the whole AS agrees on one exit per prefix. The policy labs later in this module build it with communities.

**Why "the same everywhere" matters.** RFC 4271 calls it critical that speakers within an AS do not make conflicting route-selection decisions that cause forwarding loops ([§9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2)). Packets inside the AS are forwarded hop by hop, each router using its own best path. If two routers disagree about the exit and each one's exit lies through
the other, packets bounce between them until their Time to Live (TTL) runs out. `LOCAL_PREF` avoids that for the exit choice, by the lesson's reasoning, because the router that sets it tells everyone else in the same `UPDATE`.

Weight breaks that guarantee. Suppose `edge1` gave weight 500 to the iBGP path via `edge2`
(preferring `isp2`) and `edge2` gave weight 500 to the iBGP path via `edge1` (preferring `isp1`).
Each now forwards `198.51.100.0/24` to the other, and the packet loops across `edge1–edge2`. Weight
is safe only for decisions that don't send traffic to another router in your AS.

**Hot potato and cold potato.** These are common operator terms. The definitions here are the lesson's own. Left alone, step 7 (lowest IGP cost) hands traffic to the neighbor
at the exit nearest to where it entered your network: *hot potato*, cheapest for you. A network
that wants to carry traffic further on its own backbone, for quality or because the neighbor pays
for it, overrides that with `LOCAL_PREF` or by honoring the neighbor's MED: *cold potato*.

</details>

```quiz
question: "After Task 1, `edge2` uses the iBGP path through `edge1` for `198.51.100.0/24`, though it has a direct eBGP path. Why?"
choices:
  - text: "The iBGP path has a shorter AS_PATH"
    why: "Both paths have length 2 (`65100 65300` and `65200 65300`). The decision is made earlier."
  - text: "LOCAL_PREF 200 is compared at step 1, before eBGP over iBGP at step 6"
    correct: true
    why: "The waterfall stops at the first difference. LOCAL_PREF differs, so peer type is never looked at."
  - text: "`edge1` has the lower router ID"
    why: "Router ID is the last resort; it's only reached if every earlier step ties."
```

<!-- only: srl -->
```quiz
question: "Why set LOCAL_PREF on `edge1` instead of Weight, to steer the whole AS?"
choices:
  - text: "Weight is never sent to other routers, so it only changes `edge1`'s own choice"
    correct: true
    why: "LOCAL_PREF travels over iBGP to every router in the AS, so `edge2` makes the same choice. Weight stays inside one router (and SR Linux has none)."
  - text: "Weight is compared after LOCAL_PREF"
    why: "On FRR and Cisco, Weight is compared before LOCAL_PREF. The problem is its scope, not its position."
  - text: "LOCAL_PREF is also sent to `isp1` and `isp2`"
    why: "LOCAL_PREF is stripped at eBGP borders. It steers only your own AS."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why set LOCAL_PREF on `edge1` instead of Weight, to steer the whole AS?"
choices:
  - text: "Weight is never sent to other routers, so it only changes `edge1`'s own choice"
    correct: true
    why: "LOCAL_PREF travels over iBGP to every router in the AS, so `edge2` makes the same choice. Weight stays inside one router."
  - text: "Weight is compared after LOCAL_PREF"
    why: "On FRR, Weight is compared before LOCAL_PREF. The problem is its scope, not its position."
  - text: "LOCAL_PREF is also sent to `isp1` and `isp2`"
    why: "LOCAL_PREF is stripped at eBGP borders. It steers only your own AS."
```
<!-- /only -->

```quiz
question: "On `edge1`, `198.51.103.0/24` arrives from `isp1` with ORIGIN `?` and from `isp2` with ORIGIN `i`, both with AS_PATH length 2. Which wins?"
choices:
  - text: "`isp2`, because IGP (`i`) is preferred over incomplete (`?`) at step 4"
    correct: true
    why: "LOCAL_PREF and AS_PATH length tie, so ORIGIN decides: `i` < `e` < `?`, lowest wins."
  - text: "`isp1`, because it has the lower router ID"
    why: "Router ID is only reached if ORIGIN, MED, peer type and IGP cost all tie. ORIGIN already differs."
  - text: "Both, as equal-cost multipath (ECMP)"
    why: "Multipath needs a tie through step 7; these routes differ at step 4."
```
<!-- only: frr -->

## Explore: the waterfall, live, on every router

So far you have read the waterfall out of `show bgp` text: one router, one prefix, and a reason in
brackets that names only the last comparison. The viewer lays the same decision out as a table, read
live from the router. It can also show every router's choice for that prefix on the map at once. That
second view answers the question this lab is about: does the whole AS agree on one exit?

The table has one row per step, in FRR's order (FRR 10.4 documentation, *Route Selection*): Weight,
`LOCAL_PREF`, locally originated, `AS_PATH` length, `ORIGIN`, MED, eBGP over iBGP, IGP cost, then
the last-resort rules. Each column is one path. A ✕ marks the path that drops out at a row, and a ✓
marks the winner on the row that **decides**. The table stops at that row, because nothing below it
is ever looked at (RFC 4271 §9.1.2.2: the tie-break rules apply only while paths are still tied).

Under the table, the viewer prints FRR's own answer next to its own, so you can check one against
the other. Step through what you are about to see:

```show
title: One LOCAL_PREF, read live on every router
text: Simulated from our runs of this lab, after Task 1. Your timings will differ.
tables:
  "Everyone's choice for 198.51.100.0/24":
    columns: [router, best path's neighbor, reason]
    rows:
      - [edge1, isp1 (eBGP), Local Pref]
      - [edge2, edge1 (iBGP), Local Pref]
      - [isp1, dst (eBGP), First path received]
      - [isp2, dst (eBGP), First path received]
simulate:
  - caption: edge2 holds two paths for 198.51.100.0/24. Weight ties at 0, then LOCAL_PREF 200 (via edge1) beats 100 (via isp2) at row 1. The waterfall stops there, and FRR's own reason agrees, Local Pref.
    ports: {edge2:eth1: {text: "best: LP 200", tone: ok}, edge2:eth2: {text: "out at row 1", tone: muted}}
  - caption: Everyone's choice follows the best next hop router by router. edge2 points at edge1, edge1 at isp1, isp1 at dst, which originates the prefix. The whole AS leaves through isp1.
    send:
      - {path: [edge2, edge1, isp1, dst], label: "best next hops", color: "#2b8a3e"}
      - {from: isp2, to: dst, label: "isp2's own best", color: "#1c7ed6"}
  - caption: The lever. edge1's route-map now sets LOCAL_PREF 100 instead of 200, and edge1 sends edge2 an iBGP UPDATE with the new value.
    send:
      - {from: edge1, to: edge2, label: "iBGP UPDATE LP 100", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65100 65300, LOCAL_PREF: "100", NEXT_HOP: 10.255.0.1}, tag: [LOCAL_PREF]}
    ports: {edge1:eth1: {text: "LP 100", tone: warn}}
  - caption: On edge2, LOCAL_PREF, AS_PATH length and ORIGIN now tie, and MED is not compared across neighbor ASes. The deciding row moves down to row 6, eBGP over iBGP, and isp2 wins with reason Peer Type.
    ports: {edge2:eth1: {text: "out at row 6", tone: muted}, edge2:eth2: {text: "best: Peer Type", tone: ok}}
    tables: {"Everyone's choice for 198.51.100.0/24": {set: [[edge1, isp1 (eBGP), Router ID], [edge2, isp2 (eBGP), Peer Type], [isp1, dst (eBGP), First path received], [isp2, dst (eBGP), First path received]]}}
  - caption: The two border routers now leave through different ISPs, each through its own eBGP link. Setting LOCAL_PREF back to 200 brings edge2 back to edge1 at row 1.
    send:
      - {path: [edge1, isp1, dst], label: "edge1's exit", color: "#e8590c"}
      - {path: [edge2, isp2, dst], label: "edge2's exit", color: "#e8590c", at: 0.2}
```

1. On the lab page, click **⛶ Open the viewer**. In the viewer, open the **Routing** tab and click
   **BGP best path**. Pick **Router** `edge2` and type `198.51.100.0/24` in **Prefix**. The tab reads the router again every 4 seconds, so it
   follows changes you make in a terminal.

2. Read the table. It has one column per path: **edge1** (`iBGP · next hop 10.255.0.1`) and
   **isp2** (`eBGP · next hop 10.0.4.1`). Row 0, **Weight**, is `0` for both: a tie. Row 1,
   **LOCAL_PREF**, is `200 ✓` against `100 ✕` and says **decides**. Below the table: **Best: edge1,
   decided at rule 1, LOCAL_PREF.** and then **Router's own answer: best edge1, reason “Local Pref”.**
   Both agree, in our runs. Check the router's own words in a terminal:

   ```on:edge2
   show bgp ipv4 unicast 198.51.100.0/24
   ```

   The winning path ends `best (Local Pref)`, the same reason the viewer quotes. The map draws an
   arrow from `edge2` to each path's neighbor: solid for the best path (to `edge1`), dashed for the
   other (to `isp2`).

<details class="deeper"><summary>Going deeper: two more prefixes, read live</summary>

**A prefix that falls further.** Choose **Router** `edge1` and **Prefix** `198.51.103.0/24`.
Three paths: `isp2`, `edge2`'s iBGP copy, and `isp1`. In our runs the table runs down to row 6.
Rows 0 to 3 tie. At row 4, **ORIGIN**, `isp1` drops out (`incomplete` against `IGP`). Row 6,
**eBGP over iBGP**, decides between the two that are left: `isp2` wins. The router's own answer
says reason “Peer Type”.

That is the effect the Concepts section warned about. FRR compares two
paths at a time and names the step of the winner's last comparison. The table applies each row to
all paths at once, and shows you both steps that removed a path.

**Router ID, and why not the older path.** Pick **Router** `dst`, **Prefix** `192.168.1.0/24`
(`h1`'s LAN, which `dst` hears from `isp1` and from `isp2`). Everything ties down to row 9b, **Router ID**: `10.255.0.3` (`isp1`)
beats `10.255.0.4` (`isp2`), and FRR's reason is “Router ID”.

`dst` doesn't have `bgp bestpath compare-routerid`, so why didn't row 9a, **Oldest eBGP path**, keep one of them?
Because that rule keeps a path only if it was *already selected*: in FRR's source
(`bgp_path_info_cmp()` in `bgpd/bgp_route.c`) the check tests each path for the
`BGP_PATH_SELECTED` flag, and if neither has it, it falls through to Router ID. In our runs both
paths arrived in the same second (their **Last update** times in `show bgp` were equal), so neither
had been selected yet.

For contrast, pick **Router** `isp2` with the same prefix: in our runs it
heard `edge1`'s path 22 seconds before `edge2`'s, had already selected it, and its reason is
“Older Path”.

</details>

3. Back to **Router** `edge2`, **Prefix** `198.51.100.0/24`. Tick **Everyone's choice**. The table
   under the waterfall lists each BGP router's choice; in our runs:

   | router | best path's neighbor | reason |
   |---|---|---|
   | `dst` | originates it | First path received |
   | `edge1` | `isp1` (eBGP) | Local Pref |
   | `edge2` | `edge1` (iBGP) | Local Pref |
   | `isp1` | `dst` (eBGP) | First path received |
   | `isp2` | `dst` (eBGP) | First path received |

   On the map, each router now has one arrow to the neighbor its best path came from, and `dst` is
   ringed as the origin. Follow the arrows from `edge2`: `edge2` → `edge1` → `isp1` → `dst`. That is
   the AS-wide agreement `LOCAL_PREF` buys: `edge1` set the value once and `edge2` follows it.
   (In our runs FRR printed “First path received” on every router holding a single path: nothing to
   compare.)

4. Pull the lever. On `edge1`, change sequence `10` of `import-isp1` from 200 to 100, the same value
   every other path already has:

   ```on:edge1
   configure terminal
   route-map import-isp1 permit 10
    set local-preference 100
   end
   ```

   Watch the viewer. In our runs `edge2` changed its mind 6 to 7 seconds later: the route-map delay
   timer (5 seconds by default), then one iBGP `UPDATE`. The waterfall on `edge2` grows:

   - Row 1 is now `100` against `100`, a tie.
   - `AS_PATH` length (`2` each) and `ORIGIN` (`IGP` each) tie too.
   - MED isn't compared, because the two paths come from different neighbor ASes (65100 and 65200).
   - Row 6, **eBGP over iBGP**, decides for **isp2**. The router's own answer: best `isp2`, reason
     “Peer Type”.

   In **Everyone's choice**, `edge2` now points at `isp2` (Peer Type). `edge1` still points at
   `isp1`, now decided by Router ID. The two border routers leave the AS through different ISPs.
   That's not a loop, because each uses its own eBGP link. But the AS no longer has one exit for
   this prefix.

5. Restore Task 1's value, so the lab's checks pass again:

   ```on:edge1
   configure terminal
   route-map import-isp1 permit 10
    set local-preference 200
   end
   ```

   Within a few seconds `edge2`'s waterfall shrinks back to two rows, with `LOCAL_PREF` deciding, and
   the arrows on the map join up into one chain through `isp1` again.

### What happened

The deciding row is simply the first row where the paths differ. (RFC 4271 §9.1.2.2 walks the
tie-breaks in order, and stops at the first one that leaves a single path.) Task 1 made the paths
differ at row 1, so everything below it was irrelevant. Setting `LOCAL_PREF` back to the common
value of 100 removed that difference. The decision fell through to the next row where the paths
still differed: peer type, which on `edge2` always favors its own eBGP link. The lever didn't change
any rule; it only changed which rule got the first say.

**Everyone's choice** shows why `LOCAL_PREF` is the AS-wide tool. With it, one decision on `edge1`
travels in the iBGP `UPDATE` and both border routers reach the same answer for the same reason. Without
it, each router falls back on rules that look at its own situation (its own eBGP link, the router IDs
of its own peers), and two routers in one AS can pick two different exits.

```quiz
question: "After you set LOCAL_PREF back to 100 on `edge1`, at which row does `edge2`'s waterfall decide `198.51.100.0/24`?"
choices:
  - text: "Row 6, eBGP over iBGP: every earlier row ties, and isp2 is edge2's eBGP path"
    correct: true
    why: "LOCAL_PREF (100 each), AS_PATH length (2 each) and ORIGIN (IGP each) tie, and MED isn't compared across different neighbor ASes, so peer type is the first row that differs."
  - text: "Row 1, LOCAL_PREF, because edge1 still sets a value"
    why: "Setting 100 makes both paths equal at row 1. A row only decides when the paths differ."
  - text: "Row 9b, Router ID, as on edge1"
    why: "edge1 has two eBGP paths left after row 6, so it goes on to Router ID. edge2 has one eBGP and one iBGP path, so row 6 already separates them."
```

```quiz
question: "On `dst`, `192.168.1.0/24` is decided by Router ID, though `dst` doesn't have `bgp bestpath compare-routerid`. Why didn't the oldest-path rule (9a) decide?"
choices:
  - text: "The rule keeps only a path that was already selected, and in our runs neither had been"
    correct: true
    why: "FRR's bgp_path_info_cmp() checks the BGP_PATH_SELECTED flag on each path. Both paths arrived together, so neither carried it, and the comparison went on to Router ID."
  - text: "The rule applies only to iBGP paths"
    why: "The opposite: FRR applies it only when both paths are eBGP."
  - text: "Router ID is checked before the oldest path"
    why: "The oldest-path rule is step 9a and Router ID is step 9b, so the oldest path is checked first."
```
<!-- /only -->

## Summary

- BGP doesn't add up costs. It compares the paths to one prefix against a fixed list of rules, and the first rule where one path is better decides.
- LOCAL_PREF is step 1. It travels over iBGP to every router in the AS and is never sent to another AS, so it steers the whole AS's outbound traffic.
- edge2 normally prefers its own eBGP path at step 6. You set LOCAL_PREF 200 on edge1, and edge2 moved to the iBGP path through edge1, because step 1 comes first.
<!-- only: srl -->
- SR Linux prints a Tie Break Reason on every path that lost. FRR prints one reason on the winner, such as best (Local Pref).
<!-- /only -->
<!-- only: frr -->
- FRR prints one reason, on the winner: the step that decided its last comparison. A losing path may have dropped out at another step, so compare the attributes yourself.
- In the viewer you set LOCAL_PREF back to 100. Row 1 tied, the decision fell to row 6, and the two border routers left through different providers.
<!-- /only -->
- Weight, step 0 on FRR and Cisco, stays inside one router. That is why it can't steer an AS, and why it can make two routers point at each other.
<!-- only: srl -->
- The last resorts, steps 9a to 9d, find a single winner, not a better path. A route decided by Router ID was not chosen by any policy of yours.
<!-- /only -->
<!-- only: frr -->
- The last resorts, steps 9a to 9d, come at the bottom of the waterfall. Router ID is only reached if every earlier step ties, which is why edge1 picks isp1 for 192.168.2.0/24.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Decision waterfall | The fixed list of rules, compared top to bottom, that picks one path per prefix | Concepts for this lab |
| Path attribute | A value that travels with a BGP route and describes it | Concepts for this lab |
| Weight | FRR and Cisco's step 0: a preference local to one router, never sent | Concepts for this lab |
| LOCAL_PREF | The AS-wide preference, highest wins; sent over iBGP, never over eBGP | Concepts for this lab |
| ORIGIN | How the route first entered BGP: IGP, then EGP, then incomplete | Concepts for this lab |
| MED | The neighbor AS's hint about which link it prefers; lowest wins | Concepts for this lab |
| Hot-potato routing | Handing traffic to the neighbor AS at your nearest exit (step 7) | Concepts for this lab |
<!-- only: srl -->
| Router ID | The router's 32-bit BGP identifier; the lowest wins at step 9b | The BGP decision waterfall and LOCAL_PREF |
<!-- /only -->
<!-- only: frr -->
| Router ID | The BGP identifier of the router (the peer's, for a received route); the lowest wins at step 9b | The BGP decision waterfall and LOCAL_PREF |
<!-- /only -->
| Degree of preference | The RFC's name for how much a router likes a route: in practice, LOCAL_PREF | The BGP decision waterfall and LOCAL_PREF |
<!-- only: srl -->
| Tie Break Reason | SR Linux's note on a losing path: the step at which it lost | Concepts for this lab |
<!-- /only -->
<!-- only: frr -->
| Everyone's choice | The viewer's list of each router's best path for one prefix | Explore: the waterfall, live, on every router |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-best-path-decision-localpref
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-best-path-decision-localpref-frr
```
<!-- /only -->

## Security lens

- `LOCAL_PREF` is the highest RFC 4271 tie-breaker. An attacker who can inject a route with a raised `LOCAL_PREF` inside your AS can attract all outbound traffic for any prefix. So can one who abuses a customer-signaled community that sets `LOCAL_PREF`.
<!-- only: srl -->
- Notice it: audit unexpected `LOCAL_PREF` values with `show bgp ipv4 unicast 198.51.100.0/24` on FRR or `show network-instance default protocols bgp routes ipv4 summary` on SR Linux.
<!-- /only -->
<!-- only: frr -->
- Notice it: audit unexpected `LOCAL_PREF` values with `show bgp ipv4 unicast` (the `LocPrf` column) and `show route-map` (which shows how often each sequence matched).
<!-- /only -->
- Stop it: strip untrusted communities at every eBGP edge, restrict which peers can trigger `LOCAL_PREF` policies, and authenticate iBGP sessions.

## Further consideration

1. Why is `LOCAL_PREF` stripped before sending an eBGP `UPDATE`? What would happen to global routing if an external peer could inject `LOCAL_PREF 999999` into your AS?
2. By default, Step 7 (lowest IGP cost to `NEXT_HOP`) implements **hot-potato routing**. When does a transit ISP override hot-potato with `LOCAL_PREF` instead?

## Reference

- P. Traina, [Experience with the BGP-4 protocol](https://www.rfc-editor.org/rfc/rfc1773.html), RFC 1773, March 1995, section Metrics, and [RFC 4277 §8](https://www.rfc-editor.org/rfc/rfc4277.html#section-8), January 2006: why LOCAL_PREF was added; no default value defined, 100 common (Introduction, Concepts)
<!-- only: srl -->
- [RFC 4271 §4.3, §5.1.5, §9.1 and §9.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): path attribute flags and layout; phase 1, the calculation of the degree of preference (Introduction); `LOCAL_PREF` type 5, sent to internal peers only and ignored from external ones (What happened); the BGP Decision Process
<!-- /only -->
<!-- only: frr -->
- [RFC 4271 §4.3, §5.1.5, §9.1 and §9.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): path attribute flags and layout; phase 1, the calculation of the degree of preference (Introduction); `LOCAL_PREF` type 5, sent to internal peers only and ignored from external ones (What happened); the BGP Decision Process, and tie-breaks applied only while paths are still tied (Explore)
<!-- /only -->
- [L. Gao and J. Rexford, Stable Internet Routing Without Global Coordination, IEEE/ACM ToN 2001](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf): §V, Guideline A, customer routes preferred over peer and provider routes (Introduction); a range of local-pref values per route type
- J. Honig, D. Katz, M. Mathis, Y. Rekhter and J. Yu, [Application of the Border Gateway Protocol in the Internet](https://www.rfc-editor.org/rfc/rfc1164.html), RFC 1164, June 1990, §4.1 Path Selection: one metric in distance-vector protocols such as RIP, no universally agreed-upon metric between ASes, and a degree of preference per path set in configuration (Introduction)
- [RFC 5004](https://www.rfc-editor.org/rfc/rfc5004.html): Avoid BGP Best Path Transitions from One External to Another; §1 and §5, router ID as a random number and the non-determinism of keeping the older path; §7, the 1998 oscillation case behind the idea (Going deeper)
<!-- only: srl -->
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html): `routing-policy` `local-preference` action; BGP best path selection list (no Weight step)
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): best-path selection algorithm; sample output with `weight 32768` on locally sourced routes; the side effect of comparing router IDs (Going deeper)
<!-- /only -->
- [Cisco, Select BGP Best-path Algorithm, step 1](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/13753-25.html): WEIGHT is Cisco-specific and local to the router
- [Cisco, Examine Border Gateway Protocol Case Studies, Weight Attribute](https://www.cisco.com/en/US/tech/tk365/technologies_tech_note09186a00800c95bb.shtml): 32768 for locally originated paths, 0 for others
<!-- only: frr -->
- [FRRouting 10.4 BGP Documentation, Route Selection](https://docs.frrouting.org/en/latest/bgp.html#route-selection): FRR's order of the best-path steps, and the already-selected external check (9a in this series) skipped under `bgp bestpath compare-routerid` (Explore); `set local-preference`; sample output with `weight 32768` on locally sourced routes; the side effect of comparing router IDs (Going deeper)
- [FRR source, `bgp_path_info_cmp()` in `bgpd/bgp_route.c` (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_route.c): the older-path rule keeps a path only if it carries `BGP_PATH_SELECTED`, else falls through to Router ID (Explore)
<!-- /only -->
- [RFC 4271 §9.1.2 and §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): the critical requirement that speakers in one AS do not make conflicting selection decisions (Introduction); tie-breaks (f) BGP Identifier and (g) peer address
- [FRR 10.4 BGP documentation, Route Selection](https://github.com/FRRouting/frr/blob/stable/10.4/doc/user/bgp.rst): the numbered list that starts at 1 with weight; the router-ID check is number 11 (Concepts)
- [RFC 4456 §9](https://www.rfc-editor.org/rfc/rfc4456.html#section-9): ORIGINATOR_ID treated as the BGP Identifier; shorter CLUSTER_LIST preferred
- [RFC 5065 §5.2](https://www.rfc-editor.org/rfc/rfc5065.html#section-5.2): LOCAL_PREF restriction lifted inside a confederation (obsoletes RFC 3065)
- [RFC 7911 §1](https://www.rfc-editor.org/rfc/rfc7911.html#section-1): the base specification advertises one path per prefix; ADD-PATH changes that
<!-- only: frr -->
- [Nokia SR Linux 25.10 BGP documentation, BGP best path selection](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html): the criteria list has no Weight step
- [FRR source, bgp_routemap.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_routemap.c): the set weight route-map command; also bgpd.h and bgp_main.c: the route-map delay timer defaults to 5 seconds
<!-- /only -->
