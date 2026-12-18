# Broadcast networks, DR/BDR election, and 2-Way state

## Before you start

- `ospf-adjacencies-hellos`: Open Shortest Path First (OSPF) Hello parameters and the neighbor state machine.

## Scenario

`r2` and `r4` (FRRouting (FRR)) are now `Full` on the shared Area 0 Ethernet Local Area Network (LAN) (`10.0.10.0/24`). `r2` is the Designated Router (DR) with `priority 50`, and `r4` is a DROther with `priority 0`. Now you bring the two Nokia SR Linux routers (`r1` and `r3`) onto the LAN. You watch how Open Shortest Path First version 2 (OSPFv2) elects a Backup Designated Router (BDR) without disrupting the live DR.

| Node | Platform | Role | Loopback (Router ID) | LAN Interface |
|------|----------|------|----------------------|---------------|
| `r1` | SR Linux | Area 0 router (`priority 100`) | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.10.1/24` → sw1 |
| `r2` | FRR | Area 0 DR (`priority 50`) | `10.255.0.2/32` (`lo`) | `eth1` `10.0.10.2/24` → sw1 |
| `r3` | SR Linux | Area 0 router (`priority 0`) | `10.255.0.3/32` (`system0`) | `e1-1` `10.0.10.3/24` → sw1 |
| `r4` | FRR | Area 0 DROther (`priority 0`) | `10.255.0.4/32` (`lo`) | `eth1` `10.0.10.4/24` → sw1 |

## Concepts for this lab

In `ospf-adjacencies-hellos` you saw how matching Hellos walk a neighbor from `Down` to `Full`; for the full theory on all network types, read `ospf-reading-adjacencies-and-network-types`. This lab adds **broadcast DR/BDR election**, **`2-Way` state**, and the **`224.0.0.5` / `224.0.0.6` multicast split**.

### Why shared LANs elect a DR and BDR

Imagine 10 routers plugged into one Ethernet switch. If every router formed a `Full` adjacency with every other router, the LAN would carry `10 × 9 / 2 = 45` adjacencies. Every single Link-State Advertisement (LSA) would flood across the same switch 45 times. In general, `N` routers need `N × (N − 1) / 2` full-mesh adjacencies.

On broadcast LANs, OSPF solves this by electing one router to speak for the LAN, the **Designated Router**, and a standby, the **Backup Designated Router** (Request for Comments (RFC) 2328 §7.2, §9.4). Think of a meeting with a chair (DR) and a deputy (BDR). Instead of 10 people talking over each other, everyone reports to the chair and the deputy, and the chair announces each update once to the room.

- Every other router (a **DROther**) forms `Full` adjacencies **only** with the DR and BDR. That cuts the count from `N × (N − 1) / 2` down to `2N − 3`.
- Two DROthers see each other in Hellos and deliberately stop in **`2-Way`** (RFC 2328 §10.4). `2-Way/DROther` between two DROthers is **healthy**.
- DROthers send Link State Updates (LSUs) to **`224.0.0.6`** (AllDRouters). Only the DR and BDR join this multicast group. The DR then floods the updates to everyone on **`224.0.0.5`** (AllSPFRouters).

### Election rules and non-preemption

1. **Wait Timer (`40 s`):** a newly enabled broadcast interface enters `Waiting`. It runs a Wait Timer equal to `RouterDeadInterval` (`40 s`, RFC 2328 §9.2) before it holds an election, so that it doesn't crown itself DR before it has heard its neighbors. The wait ends early on the `BackupSeen` event: a Hello from a neighbor that declares itself BDR, or declares itself DR while no BDR exists. That Hello proves an election already happened. A router with `priority 0` skips `Waiting` altogether and goes straight to `DROther` (RFC 2328 §9.3).
2. **Highest Router Priority wins** (`0`–`255`, default `1`). The highest Router ID breaks ties. **`priority 0`** means ineligible: the router can never become DR or BDR.
3. **BDR is elected first, then DR (RFC 2328 §9.4).** The calculation has two stages. First, among eligible routers that have not declared themselves DR, it picks the best candidate as **BDR**. It prefers routers already declaring themselves BDR, then the highest priority, then the highest Router ID. Next, it picks the **DR** among routers declaring themselves DR. If nobody has declared itself DR yet, the newly elected BDR is promoted to DR at once, and the election runs a second pass to choose a new BDR.
4. **Non-preemptive:** a higher-priority router that joins a stable LAN later **cannot** take over from the live DR or BDR. Preempting a working DR would tear down adjacencies across the LAN. It would force a new Type 2 Network-LSA and trigger a network-wide Shortest Path First (SPF) recalculation.

For example, suppose Router A (`priority 10`) boots alone on a LAN and becomes DR after `40 s`. Router B (`priority 20`) joins next and takes the open BDR slot without disturbing Router A. If Router C (`priority 50`) joins later, it becomes a DROther. Only when Router A fails does Router B promote from BDR to DR. It does so as soon as A is declared dead (by the dead interval, or by Bidirectional Forwarding Detection (BFD)), with no Wait Timer, because B is already `Full` with every router. Router C then wins the open BDR slot.

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Waiting: InterfaceUp
  Waiting --> DROther: BackupSeen / WaitTimer
  Waiting --> Backup: elected BDR
  Waiting --> DR: elected DR
  DROther --> Backup: DR/BDR change
  Backup --> DR: DR fails (instant)
```

<details class="deeper"><summary>Going deeper: the election algorithm, step by step (RFC 2328 §9.4)</summary>

The election is not a vote. Each router runs the same calculation on what the Hellos say, so all of
them reach the same answer. Each router builds a list of eligible routers (priority above 0, in
`2-Way` or better, plus itself), each with the DR and BDR it *declares* in its Hello. Then:

1. **Note the current DR and BDR** (from this router's own last Hello).
2. **Elect the BDR** among routers that do *not* declare themselves DR. Prefer those that declare
   themselves BDR; among those, highest priority, then highest Router ID. If none declares itself
   BDR, take the highest priority / Router ID of the rest.
3. **Elect the DR** among routers that declare themselves DR, highest priority then Router ID. If
   none does, the new BDR becomes DR.
4. **If this router's own role changed** (it became or stopped being DR or BDR), run steps 2–3 once
   more so it can't end up holding both roles.
5. Any router whose role changed re-evaluates `AdjOK?`: new DR/BDR → form adjacencies with
   everyone; lost a role → tear down adjacencies with the other DROthers.


</details>

<details class="deeper"><summary>Going deeper: what the DR adds to the database, and what the BDR actually does</summary>

The DR originates the LAN's **Network-LSA** (type 2). Its Link State ID is the DR's *interface
address* on the LAN (`10.0.10.2`), its Advertising Router is the DR's Router ID (`10.255.0.2`), and
its body is the subnet mask plus the Router IDs of every router `Full` with the DR, the DR included.
Each router on the LAN lists the LAN in its own Router-LSA as a **transit** link whose Link ID is
that same DR interface address. SPF joins the two: router → network vertex → router, with cost 0
from the network back to each router.

Because the Network-LSA's ID is the DR's address, a DR change replaces it: the old DR's Network-LSA
is flushed, the new DR originates one with a new ID, every router on the LAN re-originates its
Router-LSA, and every router in the area runs SPF. That's the real cost behind non-preemption.

The BDR originates nothing for the LAN (only its own Router-LSA) and doesn't flood back onto it. It hears every update a DROther sends to
`224.0.0.6`, installs it, and puts it on its retransmission lists. If the DR floods it, the
DROthers' acknowledgments (also sent to `224.0.0.6`) clear the BDR's lists. If the DR stays silent
for a whole retransmission interval (5 s), the BDR's own retransmissions deliver the LSA (RFC 2328
§13.3). So the LAN keeps working even while the DR is dying but not yet declared dead.

Acknowledgments on a LAN are mostly **delayed**: a router collects acks for a short delay (RFC 2328 asks only
that it be shorter than the retransmission interval; FRR uses 1 second) and sends them in one LS Ack packet. Hearing the DR flood your own LSA back counts as an **implied**
acknowledgment (§13.5), so the originator needs no separate ack from the DR.

</details>

### Reading SR Linux vs FRR neighbor and interface output

When you compare `r1`/`r3` (SR Linux) with `r2`/`r4` (FRR), two display differences stand out:

- FRR `show ip ospf neighbor` combines state and role (`Full/DR`, `Full/Backup`, `2-Way/DROther`). SR Linux prints the state in lowercase (`full`, `two-way`) and shows the DR/BDR roles in `show network-instance default protocols ospf interface`.
- In `show ip ospf interface eth1` on FRR, `Multicast group memberships:` proves who joined `OSPFDesignatedRouters` (`224.0.0.6`). `Adjacent with neighbor` counts only `Full` adjacencies, not `2-Way` DROthers.

## Bringing r1 and r3 onto the LAN

Right now the LAN has a DR (`r2`) but no BDR: `r4` has priority 0, so it can't take the slot. If `r2` failed now, no router would be standing by. In this part two more routers join, one eligible to be DR or BDR and one not, and you watch which roles they get.

<details class="deeper"><summary>Going deeper: the Network-LSA, and SR Linux vs FRR display</summary>

Once elected, the DR also originates a single **Type 2 Network-LSA**. It represents the entire LAN as one vertex in the topology graph (explored in `ospf-lsdb-spf-lsa-flooding`).

**SR Linux vs FRR differences you will see here** (the neighbor output format is under Concepts):
- **DR/BDR display:** OSPF Hello packets carry the DR and BDR as Internet Protocol (IP) interface addresses (`10.0.10.2`). FRR displays both the Router ID and the interface IP. SR Linux's `show ... ospf interface` table displays Router IDs (`10.255.0.2`).
- **Passive loopback state:** FRR shows passive `lo` as `Network Type LOOPBACK, Cost: 0`. SR Linux shows passive `system0.0` as `Oper: Wait` (DR `0.0.0.0`) for the first 40 seconds, while its Wait Timer runs. After that it shows `Oper: DR` (no Hellos, as it has no neighbors to hear).
- **Hello Options bits:** in this lab both platforms send Options `0x02` in their Hellos, only the `E`-bit (we captured `r1`'s and `r4`'s Hellos; `tcpdump` prints `Options [External]` for both). The Opaque-LSA `O`-bit belongs in Database Description (DD) packets, where Opaque capability is negotiated (RFC 5250 §3.1).

</details>

**Predict.** `r2` is currently DR with `priority 50`, and `r4` is DROther with `priority 0` (so no BDR exists yet). When `r1` joins with **`priority 100`** and `r3` joins with **`priority 0`**, who ends up as DR, who becomes BDR, and what state will `r3` and `r4` reach with each other?

**Task 1.** Enable OSPFv2 Area `0.0.0.0` on `r1` (`ethernet-1/1.0` broadcast with `priority 100`, passive `system0.0`) and `r3` (`ethernet-1/1.0` broadcast with `priority 0`, passive `system0.0`):

```on:r1
enter candidate
set / network-instance default protocols ospf instance main admin-state enable
set / network-instance default protocols ospf instance main version ospf-v2
set / network-instance default protocols ospf instance main router-id 10.255.0.1
set / network-instance default protocols ospf instance main area 0.0.0.0 interface system0.0 passive true
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/1.0 interface-type broadcast
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/1.0 priority 100
commit now
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     router-id 10.255.0.1
     passive-interface Loopback0
    interface Loopback0
     ip ospf 1 area 0
    interface GigabitEthernet1
     ! Ethernet is broadcast by default
     ip ospf 1 area 0
     ip ospf priority 100
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
junos:
  cmd: |
    set routing-options router-id 10.255.0.1
    set protocols ospf area 0.0.0.0 interface lo0.0 passive
    # Ethernet is broadcast by default
    set protocols ospf area 0.0.0.0 interface ge-0/0/0.0 priority 100
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/interface-edit-protocols-ospf.html
sros:
  cmd: |
    # MD-CLI; Ethernet is broadcast by default
    /configure router "Base" router-id 10.255.0.1
    /configure router "Base" ospf 0 admin-state enable
    /configure router "Base" ospf 0 area 0.0.0.0 interface "system" passive true
    /configure router "Base" ospf 0 area 0.0.0.0 interface "to-r4" priority 100
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r3
enter candidate
set / network-instance default protocols ospf instance main admin-state enable
set / network-instance default protocols ospf instance main version ospf-v2
set / network-instance default protocols ospf instance main router-id 10.255.0.3
set / network-instance default protocols ospf instance main area 0.0.0.0 interface system0.0 passive true
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/1.0 interface-type broadcast
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/1.0 priority 0
commit now
```

Wait ~15 seconds for convergence, then inspect interface roles and neighbors on `r1`, `r3`, and `r4`:

```on:r1
show network-instance default protocols ospf interface
show network-instance default protocols ospf neighbor
```

```on:r3
show network-instance default protocols ospf neighbor
```

```vendors
ios-xe:
  cmd: show ip ospf neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
junos:
  cmd: show ospf neighbor
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: show router ospf neighbor
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r4
show ip ospf neighbor
show ip ospf interface eth1
```

On `r4`, confirm both the non-preempted DR/BDR roles and the healthy `2-Way/DROther` state with `r3`:

```text
Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.1      100 Full/Backup     22.418s           37.582s 10.0.10.1       eth1:10.0.10.4                       0     0     0
10.255.0.2       50 Full/DR         1m42s             34.119s 10.0.10.2       eth1:10.0.10.4                       0     0     0
10.255.0.3        0 2-Way/DROther   18.904s           31.096s 10.0.10.3       eth1:10.0.10.4                       0     0     0
```

#### Measured: the election and the flooding on this LAN

We ran Task 1 in this lab with a capture on `r4:eth1`. `r1`'s first Hello carried priority 100 and nothing else yet: no DR, no BDR, no neighbors. About 5 seconds later, `r2`'s regular Hello arrived, declaring itself DR with no BDR. (When it arrives depends on where `r2` is in its 10-second Hello cycle; 5–6 s in our runs.) That is the `BackupSeen` event, so `r1` stopped waiting and ran the election at once. Its next Hello, 2 ms later, read:

```text
10.0.10.1 > 224.0.0.5: OSPFv2, Hello, length 52
  Options [External]
  Hello Timer 10s, Dead Timer 40s, Mask 255.255.255.0, Priority 100
  Designated Router 10.0.10.2, Backup Designated Router 10.0.10.1
```

So `r1` became BDR within one Hello interval of starting, not after 40 s. One detail from the same capture: `r3`'s first full Hello, sent before it had heard `r2`, named `10.0.10.1` as DR. A few seconds later (3.5–4.1 s in our runs), after `r2`'s Hello, every router named `10.0.10.2`. Hellos say what each router currently believes, and the beliefs converge as Hellos arrive. On `r4`, `r1` showed `Init/DROther` for a few seconds (about 8 s in one run) and then `Full/Backup`.

```figure
type: header
title: r1's Hello body once the LAN settled (20 bytes, then 4 per neighbor)
fields:
  - {name: Network Mask, bits: 32, value: "255.255.255.0", about: "Must match on a broadcast network"}
  - {name: Hello Interval, bits: 16, value: 10, about: "Seconds; must match"}
  - {name: Options, bits: 8, value: "0x02", about: "Only E: no O-bit in Hellos from either platform here"}
  - {name: Rtr Pri, bits: 8, value: 100, highlight: true, about: "0x64; r3 and r4 send 0"}
  - {name: Router Dead Interval, bits: 32, value: 40, about: "Seconds; must match"}
  - {name: Designated Router, bits: 32, value: "10.0.10.2", highlight: true, about: "r2's interface address, not its Router ID"}
  - {name: Backup Designated Router, bits: 32, value: "10.0.10.1", highlight: true, about: "r1 itself"}
  - {name: Neighbor, bits: 96, value: "10.255.0.4 · 10.255.0.3 · 10.255.0.2", about: "Router IDs r1 has heard from in the last Dead Interval"}
```

The bytes as captured: `ffff ff00 000a 02 64 0000 0028 0a00 0a02 0a00 0a01` and three Router IDs. The OSPF packet is 56 bytes: the 24-byte OSPF header, these 20 bytes and 3 × 4.

The flooding that followed shows the multicast split. `r3`, a DROther, sent its Router-LSA with destination `224.0.0.6` (Ethernet destination `01:00:5e:00:00:06`). 0.2 ms later, the DR `r2` flooded it to everyone with destination `224.0.0.5`. `r3` sent its LS Ack to `224.0.0.6` too. `r1`, as BDR, sent its own LS Updates and LS Acks to `224.0.0.5`, as the DR and BDR do (RFC 2328 §13.3 and §13.5).

SR Linux shows the roles per interface on `r1`. This table is from more than 40 seconds after Task 1; before that, `system0.0` reads `0.0.0.0` and `Wait` while its Wait Timer runs:

```text
| If Name          Area Id   Designated Rtr   Bkup Desig Rtr   Adm   Oper |
| ethernet-1/1.0   0.0.0.0   10.255.0.2       10.255.0.1       Up    BDR  |
| system0.0        0.0.0.0   10.255.0.1       0.0.0.0          Up    DR   |
```

`r1`'s neighbor table lists `r2`, `r3` and `r4` all `full`; `r3`'s lists `r1` and `r2` `full` and `r4` `two-way`. On `r4`, `show ip ospf interface eth1` sums it up: `State DROther, Priority 0`, `Neighbor Count is 3, Adjacent neighbor count is 2`, `Multicast group memberships: OSPFAllRouters`.

The DR's Network-LSA, from `show ip ospf database network` on `r4`, lists all four routers:

```text
  LS Type: network-LSA
  Link State ID: 10.0.10.2 (address of Designated Router)
  Advertising Router: 10.255.0.2
  Length: 40
  Network Mask: /24
        Attached Router: 10.255.0.1
        Attached Router: 10.255.0.2
        Attached Router: 10.255.0.3
        Attached Router: 10.255.0.4
```

40 bytes: the 20-byte LSA header, the 4-byte mask and four 4-byte Router IDs (RFC 2328 §A.4.3).

Also compare `Multicast group memberships:` in `show ip ospf interface eth1` on `r2` versus `r4`: `r2` (DR) joins both `OSPFAllRouters` (`224.0.0.5`) and `OSPFDesignatedRouters` (`224.0.0.6`), while `r4` (DROther) joins only `OSPFAllRouters`.

Step through what those memberships mean when DROther `r3` floods a changed LSA on the LAN:

```show
title: "DR/BDR multicast split on the shared LAN"
text: "Live mode captures OSPF Hellos and LS Updates on r1:e1-1 after Task 1. Simulate steps through one flood: DROther to the DR and BDR on 224.0.0.6, then the DR to everyone on 224.0.0.5."
live: {link: "r1:e1-1", filter: "proto 89", match: "Hello|LS Update", label: "OSPF LAN", color: "#1c7ed6"}
simulate:
  - caption: "r3, a DROther, has a new Router-LSA. It sends one LS Update with destination address 224.0.0.6 (AllDRouters). sw1 delivers the frame to every port, but only r2 (DR) and r1 (BDR) joined that group, so only they take it; r4 ignores it."
    send:
      - {path: [r3, sw1, r2], label: "LSU → 224.0.0.6 (DR)", color: "#e8590c", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Dst address: 224.0.0.6 AllDRouters, LSA: Router-LSA 10.255.0.3}, tag: [Dst address]}
      - {path: [r3, sw1, r1], label: "LSU → 224.0.0.6 (BDR)", color: "#e8590c", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Dst address: 224.0.0.6 AllDRouters, LSA: Router-LSA 10.255.0.3}, tag: [Dst address]}
      - {path: [r3, sw1, r4], label: "LSU → 224.0.0.6", color: "#e8590c", drop: "not in 224.0.0.6"}
  - caption: "r2, the DR, floods the LSA once to everyone with destination address 224.0.0.5 (AllSPFRouters). r1 and r4 install it. r3 hears its own LSA come back, which counts as r2's acknowledgment. r1, the BDR, doesn't flood: it only stands ready in case r2 fails."
    send:
      - {path: [r2, sw1, r1], label: "LSU → 224.0.0.5 (flood)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Dst address: 224.0.0.5 AllSPFRouters, LSA: Router-LSA 10.255.0.3}, tag: [Dst address]}
      - {path: [r2, sw1, r3], label: "LSU → 224.0.0.5 (flood)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Dst address: 224.0.0.5 AllSPFRouters, LSA: Router-LSA 10.255.0.3}, tag: [Dst address]}
      - {path: [r2, sw1, r4], label: "LSU → 224.0.0.5 (flood)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Dst address: 224.0.0.5 AllSPFRouters, LSA: Router-LSA 10.255.0.3}, tag: [Dst address]}
  - caption: "r4, another DROther, acknowledges the new LSA. It sends its LS Ack with destination address 224.0.0.6 too, so the DR and the BDR both know r4 has it. One update crossed the LAN twice instead of once per pair of routers."
    send:
      - {path: [r4, sw1, r2], label: "LS Ack → 224.0.0.6", color: "#1c7ed6", pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.4, Dst address: 224.0.0.6 AllDRouters, Acks: Router-LSA 10.255.0.3}, tag: [Dst address, Acks]}
      - {path: [r4, sw1, r1], label: "LS Ack → 224.0.0.6", color: "#1c7ed6", pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.4, Dst address: 224.0.0.6 AllDRouters, Acks: Router-LSA 10.255.0.3}, tag: [Dst address, Acks]}
```

### What happened

Even though `r1` arrived with `priority 100`, double `r2`'s `50`, `r2` stayed **DR**. `r1` took the open **BDR** slot, because RFC 2328 §9.4 never preempts a live DR. Meanwhile `r3` and `r4` (`priority 0`) became DROthers. They reached `Full` with both the DR and the BDR, and stopped at `2-Way` with each other.

Count the adjacencies on this lab's four-router LAN with and without a DR:

```show
title: Full mesh versus DR and BDR on sw1
text: r1–r4 all sit on 10.0.10.0/24. Count the Full adjacencies each way.
simplifies: Roles are the ones this lab ends with; with only four routers the saving is small, with forty it is huge.
tables:
  "Full adjacencies on the LAN":
    columns: [design, formula, count]
    rows: []
simulate:
  - caption: If every router went Full with every other, 4 routers would need 4 × 3 ÷ 2 = 6 adjacencies, and every LSA would cross sw1 once per adjacency.
    tables: {"Full adjacencies on the LAN": {set: [[full mesh, "N(N−1)/2", "6"]]}}
  - caption: With a DR (r2) and BDR (r1), each DROther goes Full with those two only. That's 2N − 3 = 5 adjacencies; for 40 routers it would be 77 instead of 780.
    ports:
      r2:eth1: {text: DR, tone: ok}
      r1:e1-1: {text: BDR, tone: info}
      r3:e1-1: {text: DROther, tone: muted}
      r4:eth1: {text: DROther, tone: muted}
    tables: {"Full adjacencies on the LAN": {set: [[DR and BDR, "2N − 3", "5"]]}}
  - caption: The one pair left out, r3 and r4, see each other's Hellos and stop at 2-Way on purpose. That is healthy, not a fault.
    send:
      - {path: [r3, sw1, r4], label: "Hello · seen r4", pdu: {proto: OSPF Hello, Router ID: 10.255.0.3, Priority: 0, DR: 10.0.10.2, BDR: 10.0.10.1, Neighbors: "r1, r2, r4"}, tag: [Neighbors], color: "#1c7ed6"}
      - {path: [r4, sw1, r3], label: "Hello · seen r3", pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Priority: 0, DR: 10.0.10.2, BDR: 10.0.10.1, Neighbors: "r1, r2, r3"}, tag: [Neighbors], color: "#1c7ed6", at: 0.4}
```

<details class="deeper"><summary>Going deeper: the election algorithm, run on this LAN</summary>

Worked example: the election at the moment `r1` (priority 100) and `r3` (priority 0) join. Eligible: `r1` (100,
declares nothing yet) and `r2` (50, declares itself DR). `r3` and `r4` have priority 0 and are not
in the list. Step 2: nobody declares BDR; of the routers not declaring DR, only `r1` remains, so
`r1` is BDR. Step 3: `r2` declares itself DR, so `r2` stays DR. Priority never compared `r1` with
`r2`: that is non-preemption, a property of the algorithm, not an extra rule.

</details>

**Try a quick "what if":** run `clear ip ospf interface eth1` on `r2`. Watch `r1` promote itself from BDR to DR at once, with no 40-second delay, while `r2` rejoins as BDR (either DR/BDR order passes the lab checks). When we tried it, `r1`'s next Hello already named itself DR (`Designated Router 10.0.10.1`). It came within milliseconds of `r2`'s first Hello after the reset (40 ms after the command in one run, 2 ms after `r2`'s Hello in another). `r2` came back as `Init/DROther` on `r4`, then `Full/Backup` a few seconds later (4–8 s in our runs: it waits for `r4`'s next Hello).

Step through Task 1 and the "what if" on the LAN:

```show
title: Non-preemption, then an instant BDR takeover
text: r2 (priority 50) is DR and r4 (priority 0) is DROther. r1 (priority 100) and r3 (priority 0) join.
simplifies: Hellos and the 40-second waits are compressed into single steps.
start:
  ports:
    r2:eth1: {text: DR, tone: ok}
    r4:eth1: {text: DROther, tone: muted}
tables:
  "LAN roles":
    columns: [router, priority, role]
    rows:
      - [r2, "50", DR]
      - [r4, "0", DROther]
simulate:
  - caption: r1 and r3 enable OSPF. r2's Hellos name a DR (10.0.10.2) but no BDR yet.
    send:
      - {path: [r2, sw1, r1], label: "Hello · DR .2 · BDR none", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Priority: 50, DR: 10.0.10.2, BDR: 0.0.0.0, Neighbors: 10.255.0.4}, tag: [DR, BDR], color: "#1c7ed6"}
      - {path: [r2, sw1, r3], label: "Hello · DR .2 · BDR none", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Priority: 50, DR: 10.0.10.2, BDR: 0.0.0.0, Neighbors: 10.255.0.4}, tag: [DR, BDR], color: "#1c7ed6"}
  - caption: r1's priority 100 is the highest, but the working DR is never replaced. The empty BDR slot goes to r1; r3 has priority 0 and becomes a DROther.
    ports: {r1:e1-1: {text: BDR, tone: info}, r3:e1-1: {text: DROther, tone: muted}}
    tables: {"LAN roles": {set: [[r1, "100", BDR], [r3, "0", DROther]]}}
  - caption: r3 and r4 go Full with r2 and r1, and stay at 2-Way with each other.
    send:
      - {path: [r3, sw1, r2], label: "DD · adjacency", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.3, Flags: I|M|MS}, tag: [Flags], color: "#2b8a3e"}
      - {path: [r4, sw1, r1], label: "DD · adjacency", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.4, Flags: I|M|MS, MTU: 1500}, tag: [Flags], color: "#2b8a3e"}
  - caption: "What if: clear ip ospf interface eth1 on r2. r2 drops out, and r1, already Full with everyone, becomes DR at once with no 40-second wait."
    ports: {r2:eth1: {text: restarting, tone: bad}, r1:e1-1: {text: DR, tone: ok}}
    tables: {"LAN roles": {set: [[r1, "100", DR], [r2, "50", "-"]]}}
  - caption: r2 comes back and takes the open BDR slot. It doesn't take DR back, for the same reason r1 couldn't take it earlier.
    ports: {r2:eth1: {text: BDR, tone: info}}
    tables: {"LAN roles": {set: [[r2, "50", BDR]]}}
```

> **Think about it:** Why does OSPF keep a BDR already `Full` with every router on the LAN instead of simply running a fresh election when the DR crashes?

```quiz
question: "`r3` and `r4` show each other in `2-Way/DROther` and stay there. Why don't they go `Full`?"
choices:
  - text: "Their Hello timers differ"
    why: "Then they wouldn't be neighbors at all: mismatched timers stop them before `Init`, so they could never reach `2-Way`."
  - text: "Neither is the DR or BDR"
    correct: true
    why: "On a broadcast network, DROthers go `Full` only with the DR and BDR. `2-Way` between two DROthers is normal and healthy."
  - text: "A Maximum Transmission Unit (MTU) mismatch"
    why: "An MTU mismatch stalls neighbors in `ExStart`, after `2-Way`. These two never try to start the database exchange."
  - text: "Priority `0` stops them forming any adjacency"
    why: "Priority `0` only means a router can't become DR or BDR. `r3` and `r4` still go `Full` with `r2` and `r1`."
```

```quiz
question: "`r2` (priority 50) is already DR when `r1` joins with priority 100. What does `r1` become?"
choices:
  - text: "DR, because the highest priority wins"
    why: "Priority only counts when there's a slot to fill. OSPF never takes the role away from a working DR, because that would reset adjacencies across the LAN."
  - text: "BDR"
    correct: true
    why: "The BDR slot was open (`r3` and `r4` have priority 0 and can't take it), so `r1` fills it without disturbing `r2`."
  - text: "DROther, until `r2` fails"
    why: "`r1` would be a DROther only if a BDR already existed. Here the slot was empty, so `r1` takes it at once."
```

```quiz
question: "`r3`, a DROther, sends a Link State Update with destination address `224.0.0.6`. Which routers receive it?"
choices:
  - text: "Every OSPF router on the LAN"
    why: "That's `224.0.0.5` (AllSPFRouters). DROthers like `r4` don't join `224.0.0.6`."
  - text: "Only the DR, `r2`"
    why: "The BDR joins `224.0.0.6` too, so it holds the same database and can take over the moment the DR fails."
  - text: "The DR and the BDR, `r2` and `r1`"
    correct: true
    why: "`224.0.0.6` (AllDRouters) is joined only by the DR and BDR. The DR then floods the update to everyone on `224.0.0.5`."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-adjacencies-dr-bdr
```

## Security lens

- A rogue router on the LAN that advertises `priority 255` takes the BDR or DR slot the next time either is vacant (any restart of the DR or BDR). On a LAN that comes up from cold, it becomes DR outright. That puts the attacker in control of flooding and of the Type 2 Network-LSA for the entire segment.
- Notice it: `show ip ospf interface eth1` (FRR) or `show network-instance default protocols ospf interface` (SR Linux) shows an unexpected DR or BDR IP/Router ID.
- Stop it: use cryptographic OSPF authentication on broadcast segments. Set `priority 0` on routers that should never be DR/BDR. Prefer point-to-point links over shared LANs between routers (the next lab).

## Further consideration

1. If an access switch on a shared LAN boots faster than two core routers and wins DR with `priority 1`, core routers with `priority 100` will not preempt it. How should priorities (`priority 0` on non-core nodes) make DR placement boot-order-independent?
2. Why does RFC 2328 §9.2 require `Wait Timer = RouterDeadInterval` (`40 s`) on broadcast links, and why do modern routed fabrics avoid broadcast segments altogether?

## Reference

- [RFC 2328 §7.2](https://www.rfc-editor.org/rfc/rfc2328#section-7.2): Designated Router role and adjacency reduction on broadcast networks
- [RFC 2328 §8.1](https://www.rfc-editor.org/rfc/rfc2328#section-8.1): Multicast `224.0.0.5` and `224.0.0.6` on broadcast links
- [RFC 2328 §9.2 & §9.4](https://www.rfc-editor.org/rfc/rfc2328#section-9.4): Wait Timer and non-preemptive DR/BDR election
- [RFC 2328 §12.4.2](https://www.rfc-editor.org/rfc/rfc2328#section-12.4.2): Network-LSA contents
- [RFC 2328 §13.3 and §13.5](https://www.rfc-editor.org/rfc/rfc2328#section-13.3): flooding on a LAN, the BDR's role, and implied and delayed acknowledgments
- [FRR `lib/libospf.h`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/libospf.h): `OSPF_ACK_DELAY_DEFAULT 1` (seconds)
- [RFC 2328 §10.4](https://www.rfc-editor.org/rfc/rfc2328#section-10.4): `AdjOK?` and why DROthers stop in `2-Way`
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux `network-instance protocols ospf` hierarchy
- [RFC 2328 §A.3.2 and §A.4.3](https://www.rfc-editor.org/rfc/rfc2328#appendix-A.3.2): Hello packet and Network-LSA formats
- [RFC 5250 §3.1](https://www.rfc-editor.org/rfc/rfc5250#section-3.1): the O-bit in Database Description packets
- Live output from this lab (Dec 2026): Hellos (with hex), LS Updates and LS Acks captured on `r4:eth1` during Task 1 and the "what if"; SR Linux interface and neighbor tables on `r1` and `r3`; `show ip ospf interface eth1`, neighbor table and Network-LSA on `r4`
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): FRR `ospfd` neighbor and interface output
