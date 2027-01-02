# OSPF troubleshooting

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: routers become
neighbors, flood descriptions of their own links until they all hold the same map, and compute
their routes from it, area by area. The OSPF basics lesson, `ospf-primer`, and the first lab,
`ospf-adjacencies-hellos`, tell its story.

**The problem: one symptom, many stages.** A route only reaches the forwarding table after several
steps have worked, each depending on the one before: two routers accept each other as neighbors,
they synchronize their databases, each router computes its routes, and the routes are installed. A
fault at any of these steps often looks the same from far away: a host that can't be reached.
Troubleshooting OSPF is mostly about finding the step where things stop, by reading what the routers
report rather than guessing.

**Why OSPF makes you look.** OSPF seldom tells the other side what went wrong. A router that finds a
problem with a received packet usually just discards it (Request for Comments (RFC) 2328 §8.2,
§10.5). The evidence is in each router's own state: its neighbor table, its database and its routes.

**Where this lab fits.** This is the module's last lab. It draws on the earlier labs and readings of
the module together, and it teaches a method: check each stage in order, form a hypothesis, then
verify it with one targeted change. The Concepts section lays the method out as four stages, and each
ticket is a chance to walk them.

## Before you start

<!-- only: srl -->
Finish the `ospf-adjacencies` through `ospf-convergence` series (`ospf-adjacencies-hellos` through `ospf-convergence-graceful-restart`). This final lab pulls together Open Shortest Path First (OSPF) neighbor formation, Link-State Database (LSDB) inspection, multi-area summaries, and area design across SR Linux and FRR.
<!-- /only -->
<!-- only: frr -->
Finish the `ospf-adjacencies-frr` through `ospf-convergence-frr` series (`ospf-adjacencies-hellos-frr` through `ospf-convergence-graceful-restart-frr`). This final lab pulls together Open Shortest Path First (OSPF) neighbor formation, Link-State Database (LSDB) inspection, multi-area summaries, and area design on FRR.
<!-- /only -->

You should already know:

- how OSPF neighbors find each other with Hellos, and what each neighbor state up to Full means;
- what Router-LSAs, Network-LSAs and Summary-LSAs describe, and how they are flooded;
- how the shortest path first calculation turns the database into routes;
- what an Area Border Router (ABR) does, and why every area connects to Area 0;
- how to read OSPF show output and a packet capture.

## Scenario

An overnight maintenance window left a multi-area OSPF network broken in six places. Six routers connect three host Local Area Networks (LANs) — `h1` in Area 1, `h2` in Area 2, and `h3` in Area 0 — plus three internal service prefixes (`172.16.2.0/24` and `172.16.3.0/24` on `r1`, and `172.16.1.0/24` on `r5`).

All Layer 1 and Layer 2 links are up, and every directly connected pair of routers can ping each other. Your job is to work through six open incident tickets. Diagnose each root cause from live router state and packet captures. Then restore full reachability for all hosts and service prefixes, without breaking the parts of the network that work.

| Node | Platform | Role | Loopback | Interfaces |
|------|----------|------|----------|------------|
| `h1` | Host | Area 1 client | — | `eth1` `192.168.1.10/24` (gw `192.168.1.1`) |
<!-- only: srl -->
| `r1` | SR Linux | Area 1 router | `10.255.0.1/32` (`system0`), `lo0.1–2` `172.16.2–3.1/24` | `e1-1` `192.168.1.1/24` → h1, `e1-2` `10.0.1.0/31` → r2 |
| `r2` | SR Linux | Area Border Router (ABR), Area 1–Area 0 | `10.255.0.2/32` (`system0`) | `e1-1` `10.0.1.1/31` → r1, `e1-2` `10.0.2.0/31` → r3 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | Area 1 router | `10.255.0.1/32` (`lo`), `lo0` `172.16.2–3.1/24` | `eth1` `192.168.1.1/24` → h1, `eth2` `10.0.1.0/31` → r2 |
| `r2` | FRR | Area Border Router (ABR), Area 1–Area 0 | `10.255.0.2/32` (`lo`) | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.2.0/31` → r3 |
<!-- /only -->
| `r3` | FRRouting (FRR) | Area 0 core router | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r2, `eth2` `10.0.3.0/31` → r4, `eth3` `10.0.5.0/31` → r6 |
| `r4` | FRR | ABR, Area 0–Area 2 | `10.255.0.4/32` (`lo`) | `eth1` `10.0.3.1/31` → r3, `eth2` `10.0.4.0/31` → r5 |
| `r5` | FRR | Area 2 router | `10.255.0.5/32`, `172.16.1.1/24` (`lo`) | `eth1` `10.0.4.1/31` → r4, `eth2` `192.168.2.1/24` → h2 |
| `h2` | Host | Area 2 server | — | `eth1` `192.168.2.10/24` (gw `192.168.2.1`) |
| `r6` | FRR | Area 0 branch router | `10.255.0.6/32` (`lo`) | `eth1` `10.0.5.1/31` → r3, `eth2` `192.168.3.1/24` → h3 |
| `h3` | Host | Area 0 client | — | `eth1` `192.168.3.10/24` (gw `192.168.3.1`) |

## Concepts for this lab

This final lab draws on every OSPF mechanism taught in `ospf-reading-adjacencies-and-network-types`, `ospf-reading-lsas-lsdb-and-spf`, and `ospf-reading-areas-external-and-stubs`. Don't guess at configuration lines. Isolate each incident with OSPF's **four-stage pipeline**: check each stage in order, from the wire up to the Forwarding Information Base (FIB).

### Why OSPF troubleshooting is a four-stage funnel

Think of OSPF as a water pipe from a pump to a tap. If no water leaves the pump (Stage 1), inspecting the tap filter (Stage 4) only wastes time. Each OSPF stage depends on the one before it. So once you know *which* stage stopped, only a small set of protocol checks is left:

- **Stage 1 — Link and Hello validation (Request for Comments (RFC) 2328 §8.2, §10.5).** OSPF packets ride directly inside Internet Protocol (IP), as protocol number 89. Hellos go to `224.0.0.5` (AllSPFRouters). A router checks every incoming Hello against a list of rules, in both the common header and the Hello body.

<!-- only: srl -->
  Only a Hello that passes them all creates a neighbor entry (`Down → Init`). A Hello that fails is dropped. So ping works fine across the cable, yet `show ... ospf neighbor` stays empty.
<!-- /only -->
<!-- only: frr -->
  Only a Hello that passes them all creates a neighbor entry (`Down → Init`). A Hello that fails is dropped. So ping works fine across the cable, yet `show ip ospf neighbor` stays empty.
<!-- /only -->
- **Stage 2 — Neighbor Finite State Machine (FSM) and database exchange (RFC 2328 §10.6).** Once both routers list each other in their Hellos, they are `2-Way`. Then they walk through the database-sync states. First they agree which of them is the Leader (RFC 2328 calls it the master); the Leader owns the sequence numbers. Next they swap Link-State Advertisement (LSA) headers in Database Description (DD) packets. Last they fetch the LSAs they lack with Link State Request and Link State Update (LSU) packets.

<!-- only: srl -->
  When this stage fails, the neighbor shows in the table but stays stuck before `Full`. You see repeating DD packets on the wire, and rising error counters in `neighbor detail`.
<!-- /only -->
<!-- only: frr -->
  When this stage fails, the neighbor shows in the table but stays stuck before `Full`. You see repeating DD packets on the wire, and the same state in every `neighbor detail` you take.
<!-- /only -->
- **Stage 3 — LSDB and Shortest Path First (SPF) consistency (RFC 2328 §12.4, §16.1).** Reaching `Full` only proves that two neighbors hold the same LSAs. It never promises that they install routes across the link.

  SPF is Dijkstra's algorithm, run in two phases. Phase 1 walks the graph of routers and transit networks. It adds a link only if it passes a **two-way connectivity check**: each end must describe the link to the other. Phase 2 then attaches host and loopback prefixes. If two routers describe their shared link inconsistently in their LSAs, the adjacency stays `Full` while SPF silently skips the link.
- **Stage 4 — Inter-area boundaries and FIB forwarding (RFC 2328 §16.2).** `Full` adjacencies and healthy area databases are still not the whole story. The ABRs, the routers that join two areas, carry prefixes between areas through Area `0.0.0.0` as Type 3 Summary-LSAs.

  Then every router forwards by **longest-prefix match** in its FIB: it must use the most specific matching route ([RFC 1812 §2.2.5.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-2.2.5.2)). Compare the ABRs' Type 3 LSAs with each router's routing table, and run a hop-by-hop `traceroute`. Together they pinpoint the exact router where packets turn off course or drop.

<!-- only: srl -->
### Correlating three independent views across SR Linux and FRR
<!-- /only -->
<!-- only: frr -->
### Correlating three independent views
<!-- /only -->

<!-- only: srl -->
In this multi-vendor network (Nokia SR Linux and FRR), the configuration syntax differs a lot between platforms. Yet both speak exactly the same RFC 2328 wire format. Before you change any configuration, correlate three independent views:
<!-- /only -->
<!-- only: frr -->
Configuration tells you what someone meant to set up. The network only acts on what each router really sends and installs. Every router here speaks the same RFC 2328 wire format. Before you change any configuration, correlate three independent views:
<!-- /only -->

1. **Live packet captures (`proto 89`):** Capture five seconds of OSPF traffic on a failing link. It shows the exact header and body fields each router really sends on the wire. That can be faster than reading running configurations line by line.
<!-- only: srl -->
2. **Interface and neighbor detail:** On SR Linux, `show network-instance default protocols ospf interface detail` shows each interface's settings, and `neighbor detail` shows each neighbor's FSM state. On FRR, `show ip ospf interface` and `show ip ospf neighbor detail` report live timers, interface roles, retransmission queues, and adjacency state.
3. **LSDB, OSPF routing table, and `traceroute`:** Read the database with `show ip ospf database` on FRR (it decodes the LSA bodies) or `show network-instance default protocols ospf database` on SR Linux. Compare it with `show ip ospf route`, `route-table` and `traceroute`. That cleanly separates faults in what is advertised (control plane) from faults in forwarding (data plane).
<!-- /only -->
<!-- only: frr -->
2. **Interface and neighbor detail:** `show ip ospf interface` and `show ip ospf neighbor detail` report live timers, interface roles and network types, the values each side uses, retransmission queues, and adjacency state. FRR's show commands list no per-reason discard counters. So when a neighbor never appears, compare the two ends' interface output field by field, and confirm with the capture.
3. **LSDB, OSPF routing table, and `traceroute`:** Read the database with `show ip ospf database` (add `router`, `summary` or `external` to decode the LSA bodies). Compare it with `show ip ospf route`, `show ip route` and `traceroute`. That cleanly separates faults in what is advertised (control plane) from faults in forwarding (data plane).
<!-- /only -->

### Why triage order matters during a multi-fault outage

In a multi-area OSPF domain, Area `0.0.0.0` (the backbone) is the hub that connects every other area (RFC 2328 §3.1). When several incidents hit at once, restore the backbone and ABR adjacencies first. That steadies the inter-area LSAs, so the remaining area, topology and forwarding symptoms show up cleanly, one at a time.

## Diagnostic method

Treat OSPF as a four-stage pipeline: **Control-plane reachability → Neighbor state (`Down → Full`) → LSDB consistency → Routing table & FIB**. Never jump straight to editing configuration. Prove which stage stopped first.

<!-- only: srl -->
```mermaid
flowchart TD
  S1["1. Ping direct link"] --> S2["2. Neighbor state?"]
  S2 -->|Empty| C1["Inspect Hello fields & captures"]
  S2 -->|Stuck before Full| C2["Inspect neighbor detail counters & DD packets"]
  S2 -->|Full, no routes| C3["Inspect Router/Network LSAs & interface config"]
  S2 -->|Routes present, packets drop| C4["Traceroute & inspect ABR summaries / FIB"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart TD
  S1["1. Ping direct link"] --> S2["2. Neighbor state?"]
  S2 -->|Empty| C1["Inspect Hello fields & captures"]
  S2 -->|Stuck before Full| C2["Inspect neighbor detail & DD packets"]
  S2 -->|Full, no routes| C3["Inspect Router/Network LSAs & interface config"]
  S2 -->|Routes present, packets drop| C4["Traceroute & inspect ABR summaries / FIB"]
```
<!-- /only -->

<!-- only: srl -->
Keep these diagnostic commands handy on both platforms:
<!-- /only -->
<!-- only: frr -->
Keep these diagnostic commands handy on every router:
<!-- /only -->

<!-- only: srl -->
```on:r2
show network-instance default protocols ospf interface detail
show network-instance default protocols ospf neighbor detail
show network-instance default protocols ospf database
```
<!-- /only -->
<!-- only: frr -->
```on:r2
show ip ospf interface
show ip ospf neighbor detail
show ip ospf database
```
<!-- /only -->

```on:r3
show ip ospf interface
show ip ospf neighbor detail
show ip ospf database
show ip ospf route
```
<!-- only: frr -->

```vendors
ios-xe:
  cmd: show ip ospf neighbor detail
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
junos:
  cmd: show ospf neighbor detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: show router ospf neighbor detail
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```
<!-- /only -->

You can also open **Capture** on any link with the **OSPF** preset (`proto 89`), or replay past control-plane exchanges in **Flows → History**.

## Part 1 — Adjacency tickets (Tasks 1–3)

Three transit links fail to reach `Full` state. Work from west to east so the backbone comes up cleanly.

```show
title: A healthy OSPF adjacency, from ping to Full
text: Step through what a working point-to-point link does at each stage, and which view shows it. Simulated.
tables:
  "Triage by stage":
    columns: [stage, healthy sign, where to look]
    rows:
      - ["0 · link", "ping answers", "ping across the /31"]
  "r2: OSPF neighbors":
    columns: [neighbor, state]
    rows:
      - [10.255.0.1, Down]
simulate:
  - caption: "Start at the wire. r1 pings r2's end of 10.0.1.0/31. If this fails, the problem is below OSPF; in this lab every directly connected pair answers."
    send:
      - path: [r1, r2]
        label: ICMP echo
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source IP: 10.0.1.0, Destination IP: 10.0.1.1}
      - path: [r2, r1]
        label: ICMP echo reply
        color: "#c2255c"
        at: 1.0
        pdu: {proto: ICMP Echo Reply, Source IP: 10.0.1.1, Destination IP: 10.0.1.0}
  - caption: "Stage 1, Hellos. r1 multicasts a Hello to 224.0.0.5 (AllSPFRouters) in IP protocol 89. r2 runs every check in RFC 2328 §10.5 on it. A Hello that fails any one of them is dropped, and no neighbor entry ever appears."
    send:
      - path: [r1, r2]
        label: Hello
        color: "#1c7ed6"
        pdu: {proto: OSPF Hello, Source IP: 10.0.1.0, Destination IP: 224.0.0.5, Router ID: 10.255.0.1, Area ID: 0.0.0.1}
    tables:
      "r2: OSPF neighbors": {set: [[10.255.0.1, Init]]}
      "Triage by stage": {set: [["1 · Hello", "neighbor listed", "capture both directions, interface detail"]]}
  - caption: "r2 accepted the Hello, so it lists r1 (Init) and puts r1's Router ID in its own Hellos. r1 sees itself listed and moves to 2-Way; r1's next Hello lists r2, and r2 moves to 2-Way too."
    send:
      - path: [r2, r1]
        label: "Hello, lists r1"
        color: "#1c7ed6"
        pdu: {proto: OSPF Hello, Source IP: 10.0.1.1, Destination IP: 224.0.0.5, Router ID: 10.255.0.2, Area ID: 0.0.0.1, Neighbors: 10.255.0.1}
        new: [Neighbors]
      - path: [r1, r2]
        label: "Hello, lists r2"
        color: "#1c7ed6"
        at: 1.0
        pdu: {proto: OSPF Hello, Source IP: 10.0.1.0, Destination IP: 224.0.0.5, Router ID: 10.255.0.1, Area ID: 0.0.0.1, Neighbors: 10.255.0.2}
        new: [Neighbors]
    tables:
      "r2: OSPF neighbors": {set: [[10.255.0.1, 2-Way]]}
  - caption: "Stage 2, database exchange. On a point-to-point link both routers go from 2-Way to ExStart and send empty Database Description (DD) packets to settle who is Leader (master in RFC 2328): the higher Router ID, here r2 (10.255.0.2). Each DD is checked as RFC 2328 §10.6 describes."
    send:
      - path: [r1, r2]
        label: DD (I, M, MS)
        color: "#1c7ed6"
        pdu: {proto: OSPF DB Description, Source IP: 10.0.1.0, Router ID: 10.255.0.1, Area ID: 0.0.0.1, Flags: "I, M, MS"}
      - path: [r2, r1]
        label: DD (I, M, MS)
        color: "#1c7ed6"
        at: 0.4
        pdu: {proto: OSPF DB Description, Source IP: 10.0.1.1, Router ID: 10.255.0.2, Area ID: 0.0.0.1, Flags: "I, M, MS"}
    tables:
      "r2: OSPF neighbors": {set: [[10.255.0.1, ExStart]]}
      "Triage by stage": {set: [["2 · DD exchange", "ExStart → Exchange → Loading → Full", "neighbor detail, repeating DD packets"]]}
  - caption: "In Exchange the DD packets carry Link-State Advertisement (LSA) headers. Each side asks for the LSAs it lacks with a Link State Request, receives them in a Link State Update and acknowledges them. With nothing left to ask for, the neighbor is Full. A neighbor that keeps falling back to ExStart or Exchange stopped in this stage."
    send:
      - {path: [r2, r1], label: DD (LSA headers), color: "#1c7ed6"}
      - {path: [r1, r2], label: LS Request, color: "#1c7ed6", at: 0.9}
      - {path: [r2, r1], label: LS Update, color: "#2b8a3e", at: 1.8}
      - {path: [r1, r2], label: LS Ack, color: "#2b8a3e", at: 2.7}
    tables:
      "r2: OSPF neighbors": {set: [[10.255.0.1, Full]]}
```

<!-- only: srl -->
```show
title: A healthy point-to-point adjacency, read on both vendors
text: "A baseline to compare against, taken from another lab: a working SR Linux to FRR point-to-point link (r1–r2 in ospf-adjacencies-mtu-exstart, after its fix). Not this lab's links."
simplifies: "One reading from another lab, with FRR's column padding narrowed and SR Linux's detail trimmed to the lines a check reads; its LAN neighbors are left out."
scene: {type: terminal, host: "r2 (FRR), then r1 (SR Linux)", prompt: "#", from: "ospf-adjacencies-mtu-exstart after Task 1, r1–r2 link (throwaway run, Dec 21)"}
simulate:
  - caption: "On FRR: Full, and a dash for the role, because a point-to-point link has no DR. Dead Time stays between 30 and 40 s as Hellos keep arriving. Nothing waits in the three lists."
    run:
      cmd: show ip ospf neighbor
      out: |
        Neighbor ID Pri State        Up Time Dead Time Address   Interface      RXmtL RqstL DBsmL
        10.255.0.1    1 Full/-       1m01s     38.841s 10.0.1.0  eth2:10.0.1.1      0     0     0
      hl: {"Full/-": ok, "38.841s": info}
  - caption: "On SR Linux, the short table says the same: full, and Time Before Dead counting down from 40."
    run:
      cmd: show network-instance default protocols ospf neighbor
      out: |
        | Interface-Name         Rtr Id            State        Pri   RetxQ    Time Before Dead |
        | ethernet-1/2.0         10.255.0.2        full         1     0        34               |
      hl: {"full": ok}
  - caption: "The detail view. On a point-to-point link there is no DR or BDR, so both read 0.0.0.0. The state is full and the retransmit queue is empty."
    run:
      cmd: show network-instance default protocols ospf neighbor detail
      out: |
        Neighbor Rtr Id : 10.255.0.2 Interface: ethernet-1/2.0
        Neighbor IP Addr : 10.0.1.1
        Local IF IP Addr : 10.0.1.0
        Area Id          : 0.0.0.0
        Designated Rtr   : 0.0.0.0
        Backup Desig Rtr : 0.0.0.0
        Neighbor State   : full
        Retrans Q Length : 0
      hl: {"Neighbor State   : full": ok, "0.0.0.0": muted}
  - caption: "Further down, the error counters. On a healthy neighbor every one reads 0. On a broken one, the counter that climbs names the check that failed."
    run:
      cmd: ""
      out: |
        Bad Nbr States   : 0
        LSA Inst fails   : 0
        Bad Seq Nums     : 0
        Bad MTUs         : 0
        Bad Packets      : 0
        LSA not in LSDB  : 0
        Option Mismatches: 0
        Nbr Duplicates   : 0
      hl: {": 0": ok}
```

<!-- /only -->
```show
title: Live OSPF Hellos on r2–r3
text: "Watch the Hellos both routers send on r2–r3, one dot per real packet. Each dot's tag shows header fields the capture decoded; open Capture with the OSPF preset to read every field of both directions."
live: {link: "r3:eth1", filter: "proto 89", match: "Hello", label: Hello, color: "#1c7ed6"}
```

**Predict.** Before opening a single configuration file, compare the three symptoms below: which two tickets will show an **empty** neighbor table (Stage 1 Hello drops), and which ticket will show a neighbor **stuck before `Full`** (Stage 2 DD exchange)?

**Task 1.** Ticket 1 (`r1–r2`, Area 1): `h1` cannot reach any destination beyond `r1`, and `r1` and `r2` have no OSPF adjacency across `10.0.1.0/31`. Inspect OSPF interface and area state on `r1` and `r2`, capture packets on `r1–r2`, find the cause, and bring `r1–r2` to `Full`.

<!-- only: srl -->
**Task 2.** Ticket 2 (`r2–r3`, Area 0): `r2` and `r3` discover each other across `10.0.2.0/31`. Yet the adjacency stalls before `Full`, and no routes cross between `r2` and `r3`. Inspect neighbor detail counters on `r2` and packet captures on `r2–r3`, fix the underlying cause without masking it, and verify `r2–r3` reaches `Full`.
<!-- /only -->
<!-- only: frr -->
**Task 2.** Ticket 2 (`r2–r3`, Area 0): `r2` and `r3` discover each other across `10.0.2.0/31`. Yet the adjacency stalls before `Full`, and no routes cross between `r2` and `r3`. Inspect neighbor detail on `r2` and packet captures on `r2–r3`, fix the underlying cause without masking it, and verify `r2–r3` reaches `Full`.
<!-- /only -->

**Task 3.** Ticket 3 (`r3–r4`, Area 0): `r3` and `r4` can ping across `10.0.3.0/31`, yet neither router lists the other as an OSPF neighbor. Compare OSPF interface parameters and captured packets on both ends of `r3–r4`, find the cause, and verify `r3–r4` reaches `Full`.

<!-- only: srl -->
Once Tasks 1–3 are resolved, verify that `r1`, `r2`, `r3`, and `r4` form a continuous `Full` chain across Area 1 and Area 0. Explain to yourself *which* RFC 2328 packet check rejected each of the three links (`Hello` validation in §10.5 vs `Database Description` validation in §10.6) and why each produced a different symptom in `show ... neighbor`.
<!-- /only -->
<!-- only: frr -->
Once Tasks 1–3 are resolved, verify that `r1`, `r2`, `r3`, and `r4` form a continuous `Full` chain across Area 1 and Area 0. Explain to yourself *which* RFC 2328 packet check rejected each of the three links (`Hello` validation in §10.5 vs `Database Description` validation in §10.6) and why each produced a different symptom in `show ip ospf neighbor`.
<!-- /only -->

## Part 2 — Topology, identity, and forwarding tickets (Tasks 4–6)

With the main backbone adjacencies up, three subtler failures remain — including one where the neighbor table already says `Full`, and one where packets leave `h3` cleanly only to vanish mid-network.

```mermaid
flowchart LR
  S3["Stage 3: LSDB & SPF<br/>Check Router/Network LSAs"] --> S4["Stage 4: ABR & FIB<br/>Check Type 3 summaries + traceroute"]
```

```show
title: After Full, SPF, ABR summaries and the forwarding path
text: Step through what has to happen after an adjacency is Full before traffic flows end to end. Simulated.
tables:
  "Triage by stage":
    columns: [stage, healthy sign, where to look]
    rows:
      - ["2 · DD exchange", "neighbor Full", "neighbor detail"]
  "r4: OSPF routes to Area 2":
    columns: [prefix, next hop]
    rows: []
simulate:
  - caption: "Inside Area 2, r5 floods its Router-LSA to r4 in a Link State Update (LSU), and r4 acknowledges it. Both routers now hold the same Area 2 database. That is all Full promises."
    send:
      - path: [r5, r4]
        label: LS Update
        color: "#1c7ed6"
        pdu: {proto: OSPF LS Update, Router ID: 10.255.0.5, Area ID: 0.0.0.2, LSA type: Router-LSA (1), Adv router: 10.255.0.5}
      - {path: [r4, r5], label: LS Ack, color: "#2b8a3e", at: 1.0}
  - caption: "r4 runs Shortest Path First (SPF, RFC 2328 §16.1). Phase 1 adds r5 to the tree only if r4's Router-LSA lists a link to r5 and r5's Router-LSA lists a link back to r4 (the two-way check). Phase 2 then attaches r5's stub prefixes. To check it, read both Router-LSAs with show ip ospf database router, side by side."
    tables:
      "r4: OSPF routes to Area 2": {set: [[10.255.0.5/32, r5], [192.168.2.0/24, r5]]}
      "Triage by stage": {set: [["3 · LSDB & SPF", "routes for the area's prefixes", "Router-LSAs of both ends, show ip ospf route"]]}
  - caption: "r4 is an Area Border Router (ABR): it summarizes Area 2 into Area 0 as Type 3 Summary-LSAs, and r3 floods them on to r6. r2 does the same for Area 1. Each Area 0 router can list who advertised what with show ip ospf database summary."
    send:
      - path: [r4, r3]
        label: "LS Update, Type 3"
        color: "#1c7ed6"
        pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, Area ID: 0.0.0.0, LSA type: Summary-LSA (3), Adv router: 10.255.0.4}
      - path: [r2, r3]
        label: "LS Update, Type 3"
        color: "#1c7ed6"
        at: 0.4
        pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area ID: 0.0.0.0, LSA type: Summary-LSA (3), Adv router: 10.255.0.2}
      - {path: [r3, r6], label: "LS Update, Type 3", color: "#1c7ed6", at: 1.4}
  - caption: "Packets follow longest-prefix match in each router's Forwarding Information Base (FIB). A traceroute from h3 to 172.16.2.1, which lives on r1, should cross r6, r3 and r2."
    send:
      - path: [h3, r6, r3, r2, r1]
        label: traceroute probe
        color: "#e8590c"
        pdu: {proto: UDP (traceroute), Source IP: 192.168.3.10, Destination IP: 172.16.2.1}
  - caption: "Each router where a probe's Time to Live (TTL) runs out answers with an Internet Control Message Protocol (ICMP) Time Exceeded, so the hop list shows how far packets got; the destination itself, r1, answers the last probe with ICMP Port Unreachable. At the last hop that answers, read that router's route to the destination and the Type 3 Summary-LSAs it holds, and which ABR originated each."
    send:
      - {path: [r6, h3], label: Time Exceeded, color: "#c2255c"}
      - {path: [r3, r6, h3], label: Time Exceeded, color: "#c2255c", at: 0.6}
      - {path: [r2, r3, r6, h3], label: Time Exceeded, color: "#c2255c", at: 1.2}
      - {path: [r1, r2, r3, r6, h3], label: Port Unreachable, color: "#c2255c", at: 1.8, pdu: {proto: ICMP Port Unreachable, Source IP: 172.16.2.1, Destination IP: 192.168.3.10}}
    tables:
      "Triage by stage": {set: [["4 · ABR & FIB", "every hop answers up to the destination", "traceroute, ABR routing tables, Type 3 LSAs"]]}
```

**Predict.** Ticket 4's neighbors are already `Full`, yet `r4` has no route into Area 2. `r4` is the ABR for Area 2. Which other routers would you expect to be missing Area 2's prefixes too, and why? For Ticket 6, write down the hops you expect from `h3` to `172.16.1.1` in Area 2 before you trace them, so you have something to compare against.


**Task 4.** Ticket 4 (`r4–r5`, Area 2): Check `show ip ospf neighbor` on `r4` and `r5`: the adjacency already shows `Full`. Yet `r4` has **no OSPF route** to `h2` (`192.168.2.0/24`) or to `r5`'s loopback (`10.255.0.5/32`). Inspect the Area 2 LSDB (`show ip ospf database router`) and the OSPF interface state on both routers. Find why SPF rejects the link, and fix it so `r4` installs Area 2's routes.

**Task 5.** Ticket 5 (`r3–r6`, Area 0 branch): `h3` (`192.168.3.10`) is cut off from the rest of the network, and `r3` shows no adjacency on `eth3` (`10.0.5.0/31`). Inspect the OSPF process state and captured Hello headers on `r3` and `r6`. Find the cause, and confirm `r3` learns `192.168.3.0/24`.

**Task 6.** Ticket 6 (Service prefixes `172.16.1.1` and `172.16.2.1`): Once Tickets 1–5 are fixed, run **Traceroute h3 → 172.16.2.1 (Area 1 service)** and **Traceroute h3 → 172.16.1.1 (Area 2 service)** from the **Tests** panel. `172.16.2.1` lives on `r1` in Area 1, yet packets from `h3` never reach `r1`. Inspect the Area 0 Type 3 Summary-LSAs and the routing tables on ABRs `r2` and `r4`. Find where the packets stop and why. Fix the cause without breaking reachability elsewhere. Then confirm that both service prefixes and all three hosts (`h1`, `h2`, `h3`) reach one another.

### What happened

After all six tickets pass, step back and map each failure back to the four-stage pipeline:

- **Hello-stage drops** never create a neighbor entry — look at interface parameters, area configuration, and packet captures.
<!-- only: srl -->
- **Database-exchange stalls** leave a neighbor stuck before `Full` — inspect neighbor detail counters and repeating DD packets.
<!-- /only -->
<!-- only: frr -->
- **Database-exchange stalls** leave a neighbor stuck before `Full` — inspect neighbor detail and repeating DD packets.
<!-- /only -->
- **Post-Full SPF failures** hide inside the LSDB even when `show ip ospf neighbor` looks healthy.
- **Forwarding-stage failures** appear when you trace packets against longest-prefix match and ABR routing tables.

## Implementation notes

<!-- only: srl -->
- **Diagnostic counters across vendors:** SR Linux `show network-instance default protocols ospf interface detail` and `neighbor detail` show the interface settings and neighbor states side by side. FRR `ospfd` exposes full decoded LSAs directly via `show ip ospf database router` and `summary` alongside `show ip ospf interface` and `neighbor detail`.
<!-- /only -->
<!-- only: frr -->
- **What FRR shows, and what it doesn't:** FRR `ospfd` decodes full LSAs (`show ip ospf database router`, `summary`) and shows every interface parameter (`show ip ospf interface`) and neighbor state (`show ip ospf neighbor detail`), but it shows no per-reason counter of the packets it drops.

  Some vendors keep them (Nokia SR Linux's OSPF model has per-reason counters such as bad-area and bad-mtu, for example). FRR's `neighbor detail` reports state and queues, not drop reasons. On FRR the packet capture is the drop counter: if one side sends and the other never answers, compare the fields in the captured packets.
<!-- /only -->
- **When a change doesn't seem to apply on FRR:** some `ospfd` changes only apply when the OSPF process restarts. If a fix you're sure of changes nothing, run `clear ip ospf process` on that router and check again. That command drops every neighbor and clears the LSDB, and they rebuild (FRR documentation), so use it deliberately.

## Summary

- OSPF works in four stages, each depending on the one before it: Hellos, database exchange, SPF, then routes between
  areas and forwarding.
- Find the first stage that stopped. Only a small set of checks is left once you know it.
- Compare three independent views before you change anything: captures, interface and neighbor detail, and the database
  with the routing table.
- When several incidents hit at once, restore the backbone and the ABR adjacencies first.
- You worked six tickets from symptom to cause, and restored reachability between all hosts and service prefixes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Four-stage pipeline | Checking OSPF in order, from the wire up to the forwarding table | Why OSPF troubleshooting is a four-stage funnel |
| Hello | The packet that creates a neighbor entry if it passes every check | Why OSPF troubleshooting is a four-stage funnel |
| Database Description (DD) packet | The packet that carries LSA headers while two neighbors compare databases | Why OSPF troubleshooting is a four-stage funnel |
| Link-State Database (LSDB) | The set of LSAs a router holds, which SPF reads | Why OSPF troubleshooting is a four-stage funnel |
| Shortest Path First (SPF) | Dijkstra's algorithm, run in two phases: routers and transit networks, then prefixes | Why OSPF troubleshooting is a four-stage funnel |
| Area Border Router (ABR) | A router that joins two areas and carries prefixes between them | Why OSPF troubleshooting is a four-stage funnel |
| Type 3 Summary-LSA | The LSA an ABR uses to announce a prefix from another area | Why OSPF troubleshooting is a four-stage funnel |
| Forwarding Information Base (FIB) | The table each router uses to forward packets | Why OSPF troubleshooting is a four-stage funnel |
| Backbone | Area 0, the hub that connects every other area | Why triage order matters during a multi-fault outage |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-troubleshooting
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-troubleshooting-frr
```
<!-- /only -->

## Further consideration

1. **Why "neighbor is Full" is never proof of reachability:** Ticket 4 and Ticket 6 both leave healthy `Full` adjacencies while dropping production traffic. What checks belong in an automated post-change verification suite beyond checking neighbor state?
<!-- only: srl -->
2. **Reading captures vs reading show commands:** When two vendors disagree on an OSPF link (like SR Linux ↔ FRR), why can capturing five seconds of `proto 89` packets be faster than comparing running configs line by line?
<!-- /only -->
<!-- only: frr -->
2. **Reading captures vs reading show commands:** When two routers disagree on an OSPF link (and in real networks they can come from different vendors), why can capturing five seconds of `proto 89` packets be faster than comparing running configs line by line?
<!-- /only -->
3. **Clean address planning across areas:** How should an enterprise allocate address space per OSPF area so inter-area routing stays simple and predictable as the network grows?
4. **Incident triage order under pressure:** During a live outage with six simultaneous tickets like this lab, why did fixing Area 0 and ABR adjacencies first make Tickets 4–6 dramatically easier to isolate?

## Reference

- [RFC 2328 §8.2](https://www.rfc-editor.org/rfc/rfc2328.html#section-8.2): OSPF packet header checks (Part 1)
- [RFC 2328 §10.5](https://www.rfc-editor.org/rfc/rfc2328.html#section-10.5): a received Hello that fails a check is dropped (Introduction)
- [RFC 2328 §3.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-3.1): the backbone connects the areas (triage order)
- [RFC 1812 §2.2.5.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-2.2.5.2): routers must forward on the longest matching prefix (Part 2)
- [RFC 2328 §10.5–§10.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): Receiving Hello packets and Database Description packets (Part 1)
- [RFC 2328 §12.4.1–§12.4.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-12): Router-LSA link types, Network-LSAs, and ABR Summary-LSA origination (Part 2)
- [RFC 2328 §16.1–§16.2](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): Intra-area SPF graph matching and inter-area route calculation (Part 2)
<!-- only: srl -->
- [Nokia SR Linux 25.10 OSPF Troubleshooting Commands](https://documentation.nokia.com/srlinux/): `show network-instance default protocols ospf interface detail` and `neighbor detail` (Parts 1–2)
- [Nokia SR Linux 25.10 YANG, srl_nokia-ospf.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): per-reason OSPF packet counters such as bad-area and bad-mtu in the neighbor and interface statistics
- [Learn SR Linux, "Troubleshooting OSPF"](https://learn.srlinux.dev/cli/show-commands/ospf/): the neighbor and database show commands for OSPF (Parts 1–2)
<!-- /only -->
<!-- only: frr -->
- [Nokia SR Linux 25.10 YANG, srl_nokia-ospf.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): per-reason OSPF packet counters such as bad-area and bad-mtu
<!-- /only -->
- [FRRouting 10.4 OSPFv2 Show Commands](https://docs.frrouting.org/en/latest/ospfd.html): `show ip ospf interface`, `neighbor`, `database`, and `route` (Parts 1–2); the clear ip ospf process command (Implementation notes)
