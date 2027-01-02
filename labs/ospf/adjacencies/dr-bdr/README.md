# Broadcast networks, DR/BDR election, and 2-Way state

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: each router
floods a description of its own links, and every router computes its routes from the map they all
share. Routers first become neighbors with Hello packets. The previous lab,
`ospf-adjacencies-hellos`, tells OSPF's story and brings two neighbors to `Full`.

**The problem: many routers on one wire.** A shared Ethernet switch puts many routers on one
network. If every pair of them kept its own adjacency and traded every update, the adjacencies and
the flooding would grow with the square of the number of routers. So on a shared network, OSPF elects
one router to speak for the wire, and a standby.

**Where it came from.** The first link-state protocol ran on the Advanced Research Projects Agency
Network (ARPANET), whose switches were joined by serial lines, each linking just two of them. The
idea of a Designated Router (DR) for a broadcast network came from a link-state design for the
International Organization for Standardization (ISO) protocol Intermediate System to Intermediate
System (IS-IS): one router per network, which describes the network in a single Link-State
Advertisement (LSA). OSPF's working group enhanced the idea and added multicast, so one packet
reaches every router on the wire (Request for Comments (RFC) 2328 §1.3). It also added a Backup
Designated Router (BDR) that is kept in sync, so that losing the DR doesn't mean waiting for a new
one to synchronize (RFC 1245 §3.5).

**Where this lab fits.** This is the second of four labs in the adjacency series. It keeps the Local Area Network (LAN)
from `hellos`, adds two more routers and watches the election. The next lab, `p2p`, shows when a
link needs no election at all, and `mtu-exstart` finds a neighbor stuck halfway to `Full`.

## Before you start

<!-- only: srl -->
- `ospf-adjacencies-hellos`: how Open Shortest Path First (OSPF) routers find each other with Hellos, which Hello settings must match, and what the neighbor states from Down through 2-Way to Full mean.
<!-- /only -->
<!-- only: frr -->
- `ospf-adjacencies-hellos-frr`: how Open Shortest Path First (OSPF) routers find each other with Hellos, which Hello settings must match, and what the neighbor states from Down through 2-Way to Full mean.
<!-- /only -->

## Scenario

<!-- only: srl -->
`r2` and `r4` (FRRouting (FRR)) are now `Full` on the shared Area 0 Ethernet Local Area Network (LAN) (`10.0.10.0/24`). `r2` is the Designated Router (DR), the router that speaks for the LAN, with `priority 50`. `r4` is a DROther, an ordinary router without that role, with `priority 0`. Now you bring the two Nokia SR Linux routers (`r1` and `r3`) onto the LAN. You watch how Open Shortest Path First version 2 (OSPFv2) elects a Backup Designated Router (BDR) without disrupting the live DR.
<!-- /only -->
<!-- only: frr -->
`r2` and `r4` (FRRouting (FRR)) are now `Full` on the shared Area 0 Ethernet Local Area Network (LAN) (`10.0.10.0/24`). `r2` is the Designated Router (DR), the router that speaks for the LAN, with `priority 50`. `r4` is a DROther, an ordinary router without that role, with `priority 0`. Now you bring the other two FRR routers (`r1` and `r3`) onto the LAN. You watch how Open Shortest Path First version 2 (OSPFv2) elects a Backup Designated Router (BDR) without disrupting the live DR.
<!-- /only -->

| Node | Platform | Role | Loopback (Router ID) | LAN Interface |
|------|----------|------|----------------------|---------------|
<!-- only: srl -->
| `r1` | SR Linux | Area 0 router (`priority 100`) | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.10.1/24` → sw1 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | Area 0 router (`priority 100`) | `10.255.0.1/32` (`lo`) | `eth1` `10.0.10.1/24` → sw1 |
<!-- /only -->
| `r2` | FRR | Area 0 DR (`priority 50`) | `10.255.0.2/32` (`lo`) | `eth1` `10.0.10.2/24` → sw1 |
<!-- only: srl -->
| `r3` | SR Linux | Area 0 router (`priority 0`) | `10.255.0.3/32` (`system0`) | `e1-1` `10.0.10.3/24` → sw1 |
<!-- /only -->
<!-- only: frr -->
| `r3` | FRR | Area 0 router (`priority 0`) | `10.255.0.3/32` (`lo`) | `eth1` `10.0.10.3/24` → sw1 |
<!-- /only -->
| `r4` | FRR | Area 0 DROther (`priority 0`) | `10.255.0.4/32` (`lo`) | `eth1` `10.0.10.4/24` → sw1 |

<!-- only: srl -->
```play
say: In the last lesson, r2 and r4 became full neighbors on this shared LAN. r2 has priority 50 and is the Designated
  Router, the DR. r4 has priority 0 and is an ordinary router (DROther). Now the two Nokia SR Linux routers, r1
  and r3, join the LAN. This lesson is about who gets which role when they do, why a LAN elects a Designated Router
  at all, and why two healthy routers can sit in two-way forever.
focus: []
show: r1 and r3 join the LAN
card: [0, ~, ~, {still: 2}]
```

```show
title: r1 and r3 join the LAN
text: "r2 (priority 50) is DR and r4 (priority 0) is DROther, Full with each other on sw1's LAN. r1 and r3 have no OSPF yet."
simplifies: Roles and priorities only; the Hellos that keep r2 and r4 Full are not drawn.
start:
  ports:
    r2:eth1: {text: "DR · pri 50", tone: ok}
    r4:eth1: {text: "DROther · pri 0", tone: muted}
tables:
  "LAN roles":
    columns: [router, priority, Router ID, role]
    rows:
      - [r2, "50", 10.255.0.2, DR]
      - [r4, "0", 10.255.0.4, DROther]
simulate:
  - caption: r1 enables OSPF on the LAN with priority 100, double r2's.
    ports: {r1:e1-1: {text: "? · pri 100", tone: warn}}
    tables: {"LAN roles": {set: [[r1, "100", 10.255.0.1, "?"]]}}
    send:   # field values from a capture of this lab (sw1's LAN, 2026-12-20)
      - path: [r1, sw1, r2]
        label: "Hello · pri 100"
        pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Priority: 100, Hello/Dead: 10/40 s, DR: 0.0.0.0,
              BDR: 0.0.0.0, Neighbors: none}
        tag: [Priority, DR]
        new: [Priority]
      - path: [r2, sw1, r1]
        at: 1.2
        label: "Hello · DR 10.0.10.2"
        pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Priority: 50, Hello/Dead: 10/40 s, DR: 10.0.10.2,
              BDR: 0.0.0.0, Neighbors: "10.255.0.1, 10.255.0.4"}
        tag: [DR, BDR]
        new: [DR]
  - caption: r3 enables OSPF with priority 0.
    ports: {r3:e1-1: {text: "? · pri 0", tone: warn}}
    tables: {"LAN roles": {set: [[r3, "0", 10.255.0.3, "?"]]}}
    send:
      - path: [r3, sw1, r2]
        label: "Hello · pri 0"
        pdu: {proto: OSPF Hello, Router ID: 10.255.0.3, Priority: 0, Hello/Dead: 10/40 s, DR: 0.0.0.0,
              BDR: 0.0.0.0, Neighbors: none}
        tag: [Priority]
        new: [Priority]
  - caption: "r3 and r4 both have priority 0: neither can ever be DR or BDR. Which state will they reach with each other?"
    ports: {r3:e1-1: {text: "? · pri 0", tone: warn}, r4:eth1: {text: "DROther · pri 0", tone: muted}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: r1 and r3 join the LAN
text: "r2 (priority 50) is DR and r4 (priority 0) is DROther, Full with each other on sw1's LAN. r1 and r3 have no OSPF yet."
simplifies: Roles and priorities only; the Hellos that keep r2 and r4 Full are not drawn.
start:
  ports:
    r2:eth1: {text: "DR · pri 50", tone: ok}
    r4:eth1: {text: "DROther · pri 0", tone: muted}
tables:
  "LAN roles":
    columns: [router, priority, Router ID, role]
    rows:
      - [r2, "50", 10.255.0.2, DR]
      - [r4, "0", 10.255.0.4, DROther]
simulate:
  - caption: r1 enables OSPF on the LAN with priority 100, double r2's.
    ports: {r1:eth1: {text: "? · pri 100", tone: warn}}
    tables: {"LAN roles": {set: [[r1, "100", 10.255.0.1, "?"]]}}
  - caption: r3 enables OSPF with priority 0.
    ports: {r3:eth1: {text: "? · pri 0", tone: warn}}
    tables: {"LAN roles": {set: [[r3, "0", 10.255.0.3, "?"]]}}
  - caption: "r3 and r4 both have priority 0: neither can ever be DR or BDR. Which state will they reach with each other?"
    ports: {r3:eth1: {text: "? · pri 0", tone: warn}, r4:eth1: {text: "DROther · pri 0", tone: muted}}
```
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
In `ospf-adjacencies-hellos` you saw how matching Hellos walk a neighbor from `Down` to `Full`; for the full theory on all network types, read `ospf-reading-adjacencies-and-network-types`. This lab adds **broadcast DR/BDR election**, **`2-Way` state**, and the **`224.0.0.5` / `224.0.0.6` multicast split**.
<!-- /only -->
<!-- only: frr -->
In `ospf-adjacencies-hellos-frr` you saw how matching Hellos walk a neighbor from `Down` to `Full`; for the full theory on all network types, read `ospf-reading-adjacencies-and-network-types`. This lab adds **broadcast DR/BDR election**, **`2-Way` state**, and the **`224.0.0.5` / `224.0.0.6` multicast split**.
<!-- /only -->

### Why shared LANs elect a DR and BDR

Imagine 10 routers plugged into one Ethernet switch. If every router formed a `Full` adjacency with every other router, the LAN would carry `10 × 9 / 2 = 45` adjacencies. Request for Comments (RFC) 2328 says the DR concept reduces the number of adjacencies, the routing protocol traffic (such as Link-State Advertisement (LSA) flooding) and the size of the link-state database ([RFC 2328 §1.2](https://www.rfc-editor.org/rfc/rfc2328.html#section-1)). In general, `N` routers need `N × (N − 1) / 2` full-mesh adjacencies.

On broadcast LANs, OSPF solves this by electing one router to speak for the LAN, the **Designated Router**, and a standby, the **Backup Designated Router** (RFC 2328 §7.2, §9.4). Think of a meeting with a chair (DR) and a deputy (BDR). Instead of 10 people talking over each other, everyone reports to the chair and the deputy, and the chair announces each update once to the room.

- Every other router (a **DROther**) forms `Full` adjacencies **only** with the DR and BDR. That cuts the count from `N × (N − 1) / 2` down to `2N − 3`.
- Two DROthers see each other in Hellos and deliberately stop in **`2-Way`** (RFC 2328 §10.4). `2-Way/DROther` between two DROthers is **healthy**.
- DROthers send Link State Updates (LSUs) to **`224.0.0.6`** (AllDRouters). Only the DR and BDR join this multicast group. The DR then floods the updates to everyone on **`224.0.0.5`** (AllSPFRouters).
<!-- only: srl -->

```play
say: 'Imagine six routers on one switch. If every router formed a full adjacency with every other, that''s
  six times five over two: 15 adjacencies, and every LSA would cross the switch 15 times. So on a broadcast
  LAN, OSPF elects one router to speak for the LAN, the Designated Router, and a standby, the Backup
  Designated Router, or BDR. Think of a meeting with a chair and a deputy: everyone reports to them, and the
  chair announces each update once to the room. Every other router, an ordinary router, goes Full only with
  the DR and the BDR: two times six minus three, nine adjacencies instead of 15. Two ordinary routers see
  each other in Hellos and deliberately stop at two-way.'
show: next
card: [0, 1, 2, ~, 3, 4]
```
<!-- /only -->

```show
title: Six routers on one LAN, with and without a DR
text: Each line is an adjacency, not a cable; all six routers plug into one switch.
simplifies: Each line is an adjacency between two routers, not a cable; the switch they share is not drawn. Solid is Full, dashed is 2-Way.
stage:
  nodes:
    A: {at: [300, 20], label: pri 10}
    B: {at: [470, 100], label: pri 9}
    C: {at: [470, 260], label: pri 1}
    D: {at: [300, 340], label: pri 1}
    E: {at: [130, 260], label: pri 1}
    F: {at: [130, 100], label: pri 1}
  links: [A-B, A-C, A-D, A-E, A-F, B-C, B-D, B-E, B-F, C-D, C-E, C-F, D-E, D-F, E-F]
tables:
  "Full adjacencies":
    columns: [design, formula, count]
    rows: []
simulate:
  - caption: "Full mesh: every router goes Full with every other. 6 × 5 ÷ 2 = 15 adjacencies, and every LSA crosses the switch once per adjacency."
    tables: {"Full adjacencies": {set: [[full mesh, "N(N−1)/2", "15"]]}}
  - caption: "The LAN elects A, the highest priority, as DR, and B as BDR."
    ports: {A:B: {text: DR, tone: ok}, B:A: {text: BDR, tone: info}}
  - caption: "The other four go Full with A and B only: 2N − 3 = 9 adjacencies instead of 15."
    links: {C:D: none, C:E: none, C:F: none, D:E: none, D:F: none, E:F: none}
    tables: {"Full adjacencies": {set: [[DR and BDR, "2N − 3", "9"]]}}
  - caption: C, D, E and F still hear each other's Hellos, and stop at 2-Way on purpose (dashed). That is healthy, not a fault.
    links: {C:D: blocked, C:E: blocked, C:F: blocked, D:E: blocked, D:F: blocked, E:F: blocked}
    send:
      - {from: C, to: D, label: Hello, color: "#1c7ed6"}
      - {from: E, to: F, label: Hello, color: "#1c7ed6", at: 0.3}
```

### Election rules and non-preemption

1. **Wait Timer (`40 s`):** a newly enabled broadcast interface enters `Waiting`. It runs a Wait Timer equal to `RouterDeadInterval` (`40 s`, RFC 2328 §9) before it holds an election, so that it first learns who the DR and BDR already are. The RFC says this "prevents unnecessary changes of (Backup) Designated Router" (RFC 2328 §9.1).
   - The wait ends early on the `BackupSeen` event: a Hello from a neighbor that declares itself BDR, or declares itself DR while no BDR exists. That Hello proves an election already happened.
   - A router with `priority 0` skips `Waiting` altogether and goes straight to `DROther` (RFC 2328 §9.3).
2. **Highest Router Priority wins** (`0`–`255`, an 8-bit field; FRR's default is `1`, per the [FRR OSPFv2 documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html)). The highest Router ID breaks ties. **`priority 0`** means ineligible: the router can never become DR or BDR.
3. **BDR is elected first, then DR (RFC 2328 §9.4).** The calculation has two stages:
   - First, among eligible routers that have not declared themselves DR, it picks the best candidate as **BDR**. It prefers routers already declaring themselves BDR, then the highest priority, then the highest Router ID.
   - Next, it picks the **DR** among routers declaring themselves DR. If nobody has declared itself DR yet, the newly elected BDR is promoted to DR at once, and the election runs a second pass to choose a new BDR.
4. **Non-preemptive:** a higher-priority router that joins a stable LAN later **cannot** take over from the live DR or BDR. Replacing a working DR makes the LAN's network node look like an entirely new node, so the LAN and its routers originate new LSAs, and connectivity may be lost until the databases converge again (RFC 2328 §7.3).

For example, suppose Router A (`priority 10`) boots alone on a LAN and becomes DR after `40 s`. Router B (`priority 20`) joins next and takes the open BDR slot without disturbing Router A. If Router C (`priority 50`) joins later, it becomes a DROther.

Only when Router A fails does Router B promote from BDR to DR. It does so as soon as A is declared dead (by the dead interval, or by Bidirectional Forwarding Detection (BFD)), with no Wait Timer, because B is already `Full` with every router. Router C then wins the open BDR slot.

<!-- only: srl -->
```play
say: 'The election follows four rules. First, a new interface waits one Dead interval, 40 seconds, before
  it holds an election, unless a Hello shows that an election already happened. A router with priority
  0 skips the wait and goes straight to the ordinary router role. Second, the highest priority wins, from 0 to 255, and
  the highest Router ID breaks a tie. Priority 0 means never DR or BDR. Third, the BDR is chosen first,
  then the DR. If no one claims to be DR yet, the new BDR is promoted, and a second pass picks a new BDR.
  Fourth, and most surprising: there''s no preemption. A better router that joins later cannot take over
  from a working DR, because replacing the DR tears down adjacencies across the LAN and makes every router
  in the area rerun its shortest path calculation.'
show: next
view: card
card: [0, 2, 3, 4, 5, 6, 7, 8, ~]
```

<!-- /only -->
```show
title: The election rules, on this LAN
text: The four rules, with this lab's routers as the candidates.
simplifies: The rules only; the Hellos that carry priorities and claims are not drawn.
tables:
  "Wait Timer on a new interface":
    columns: [when, what happens]
    rows: []
  "Candidates":
    columns: [router, priority, Router ID, "can be DR or BDR?"]
    rows: []
  "Election order":
    columns: [pass, picks]
    rows: []
simulate:
  - caption: "Rule 1: a new interface listens for one Dead interval, 40 s, before it holds an election."
    tables: {"Wait Timer on a new interface": {set: [["0 s", "interface up: listening (Waiting)"], ["40 s", "Wait Timer ends: hold the election"]]}}
  - caption: "Unless a Hello shows an election already happened: a neighbor that claims BDR, or claims DR while there is no BDR."
    tables: {"Wait Timer on a new interface": {set: [[sooner, "a Hello names a BDR, or a DR and no BDR: elect now"]]}}
  - caption: A router with priority 0 skips the wait and goes straight to ordinary router (DROther). It can never be DR or BDR.
    tables: {"Candidates": {set: [[r3, "0", 10.255.0.3, never], [r4, "0", 10.255.0.4, never]]}}
  - caption: "Rule 2: the highest priority wins, from 0 to 255; the highest Router ID breaks a tie."
    tables: {"Candidates": {set: [[r1, "100", 10.255.0.1, "yes, priority 100"], [r2, "50", 10.255.0.2, "yes, priority 50"]]}}
  - caption: Priority 0 means never DR or BDR, whatever else happens.
    tables: {"Candidates": {set: [[r3, "0", 10.255.0.3, never], [r4, "0", 10.255.0.4, never]]}}
  - caption: "Rule 3: the BDR is chosen first, then the DR."
    tables: {"Election order": {set: [["1", "BDR: the best router not claiming DR"], ["2", "DR: the best router claiming DR"]]}}
  - caption: If no router claims DR yet, the new BDR moves up to DR and the first pass runs again for a new BDR.
    tables: {"Election order": {set: [["3", "nobody claims DR: the BDR moves up, pass 1 runs again"]]}}
  - caption: "Rule 4: no preemption. A better router that joins later never replaces a working DR or BDR."
    tables: {"Election order": {set: [[never, "replace a working DR or BDR, whatever its priority"]]}}
```

<!-- only: srl -->
```mermaid
stateDiagram-v2
  direction LR
  state "<b>Off</b><br/><small>Down</small>" as Down
  state "<b>Listening</b><br/>Wait Timer runs<br/><small>Waiting</small>" as Waiting
  state "<b>Ordinary router</b><br/><small>DROther</small>" as DROther
  state "<b>Backup router</b><br/><small>Backup (BDR)</small>" as Backup
  state "<b>Designated router</b><br/><small>DR</small>" as DR
  [*] --> Down
  Down --> Waiting: interface up
  Waiting --> DROther: not elected
  Waiting --> Backup: elected BDR
  Waiting --> DR: elected DR
  DROther --> Backup: DR or BDR changed
  Backup --> DR: DR fails (at once)
```

```play
say: Here are the interface states that come out of it. First off, which the RFC calls Down. Then listening while
  the Wait Timer runs; the RFC calls it Waiting. Then one of three roles. Designated router, backup router, or an
  ordinary router, which the RFC calls DROther. A backup that is already Full with everyone becomes the designated
  router at once when the DR fails, with no second wait.
zoom: prev
mark:
- null
- 'Off'
- Listening
- - Designated router
  - Backup router
  - Ordinary router
- null
- - Backup router
  - DR fails (at once)
  - Designated router
wait: 2
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

**What the RFC says about these choices.** Accepting the sitting DR, whatever its priority, makes it harder to predict who will be DR. In return, the DR changes less often, and every change can cost some connectivity while the databases catch up. So RFC 2328 advises setting priorities so that the most dependable router ends up as DR ([RFC 2328 §7.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-7)). The BDR exists because a new DR would otherwise have to form an adjacency with every router first, and the LAN couldn't carry transit traffic while it did ([RFC 2328 §7.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-7)).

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
DROthers' acknowledgments (also sent to `224.0.0.6`) clear the BDR's lists. If the DR fails to flood it,
the BDR ends up retransmitting the update (RFC 2328 §13.3, step 4), so the update can still arrive while the DR is failing.

Acknowledgments on a LAN are mostly **delayed**: a router collects acks for a short delay (RFC 2328 §13.5 asks only
that it be shorter than the retransmission interval; FRR uses 1 second, per `lib/libospf.h`) and sends them in one LS Ack packet. Hearing the DR flood your own LSA back counts as an **implied**
acknowledgment (§13, step 7a), so the originator needs no separate ack from the DR.

</details>

<!-- only: srl -->
### Reading SR Linux vs FRR neighbor and interface output
<!-- /only -->
<!-- only: frr -->
```show
title: Routers A, B and C join one at a time
text: Three routers on one switch, joining in turn, then A fails.
simplifies: The 40-second Wait Timer and the Hellos are compressed into single steps.
stage:
  nodes:
    sw: {at: [300, 150], kind: switch}
    A: {at: [80, 40], label: pri 10}
    B: {at: [520, 40], label: pri 20}
    C: {at: [300, 300], label: pri 50}
  links: [sw-A, sw-B, sw-C]
start:
  links: {A:sw: down, B:sw: down, C:sw: down}
tables:
  "Roles":
    columns: [router, priority, role]
    rows: []
simulate:
  - caption: A (priority 10) boots alone. It listens for 40 s, hears no one, and becomes DR.
    links: {A:sw: up}
    ports: {A:sw: {text: DR, tone: ok}}
    tables: {"Roles": {set: [[A, "10", DR]]}}
  - caption: B (priority 20) joins. The BDR slot is empty, so B takes it, and A stays DR.
    links: {B:sw: up}
    ports: {B:sw: {text: BDR, tone: info}}
    tables: {"Roles": {set: [[B, "20", BDR]]}}
  - caption: C (priority 50) joins last. Both roles are taken, so C is an ordinary router despite the best priority.
    links: {C:sw: up}
    ports: {C:sw: {text: DROther, tone: muted}}
    tables: {"Roles": {set: [[C, "50", DROther]]}}
  - caption: A fails. B is already Full with every router, so it becomes DR at once, with no Wait Timer.
    links: {A:sw: down}
    ports: {A:sw: {text: failed, tone: bad}, B:sw: {text: DR, tone: ok}}
    tables: {"Roles": {set: [[A, "10", "-"], [B, "20", DR]]}}
  - caption: C wins the open BDR slot.
    ports: {C:sw: {text: BDR, tone: info}}
    tables: {"Roles": {set: [[C, "50", BDR]]}}
```
<!-- /only -->

<!-- only: srl -->
When you compare `r1`/`r3` (SR Linux) with `r2`/`r4` (FRR), two display differences stand out:
<!-- /only -->
<!-- only: frr -->
### Reading FRR neighbor and interface output
<!-- /only -->

<!-- only: srl -->
- FRR `show ip ospf neighbor` combines state and role (`Full/DR`, `Full/Backup`, `2-Way/DROther`). SR Linux prints the state in lowercase (`full`, `two-way`) and shows the DR/BDR roles in `show network-instance default protocols ospf interface`.
- In `show ip ospf interface eth1` on FRR, `Multicast group memberships:` proves who joined `OSPFDesignatedRouters` (`224.0.0.6`). `Adjacent with neighbor` counts only `Full` adjacencies, not `2-Way` DROthers.
<!-- /only -->
<!-- only: frr -->
Two commands answer two different questions:
<!-- /only -->

<!-- only: srl -->
```play
say: 'A worked example. Router A, priority 10, boots alone and becomes DR after 40 seconds. Router B,
  priority 20, joins and takes the empty BDR slot without disturbing A. Router C, priority 50, joins last
  and is only an ordinary router, even though it has the best priority. Only when A fails does B move up to DR.
  Then C wins the open BDR slot.'
show: next
card: [0, 1, 2, 3, 4, 5]
```

```show
title: Routers A, B and C join one at a time
text: Three routers on one switch, joining in turn, then A fails.
simplifies: The 40-second Wait Timer and the Hellos are compressed into single steps.
stage:
  nodes:
    sw: {at: [300, 150], kind: switch}
    A: {at: [80, 40], label: pri 10}
    B: {at: [520, 40], label: pri 20}
    C: {at: [300, 300], label: pri 50}
  links: [sw-A, sw-B, sw-C]
start:
  links: {A:sw: down, B:sw: down, C:sw: down}
tables:
  "Roles":
    columns: [router, priority, role]
    rows: []
simulate:
  - caption: A (priority 10) boots alone. It listens for 40 s, hears no one, and becomes DR.
    links: {A:sw: up}
    ports: {A:sw: {text: DR, tone: ok}}
    tables: {"Roles": {set: [[A, "10", DR]]}}
  - caption: B (priority 20) joins. The BDR slot is empty, so B takes it, and A stays DR.
    links: {B:sw: up}
    ports: {B:sw: {text: BDR, tone: info}}
    tables: {"Roles": {set: [[B, "20", BDR]]}}
  - caption: C (priority 50) joins last. Both roles are taken, so C is an ordinary router despite the best priority.
    links: {C:sw: up}
    ports: {C:sw: {text: DROther, tone: muted}}
    tables: {"Roles": {set: [[C, "50", DROther]]}}
  - caption: A fails. B is already Full with every router, so it becomes DR at once, with no Wait Timer.
    links: {A:sw: down}
    ports: {A:sw: {text: failed, tone: bad}, B:sw: {text: DR, tone: ok}}
    tables: {"Roles": {set: [[A, "10", "-"], [B, "20", DR]]}}
  - caption: C wins the open BDR slot.
    ports: {C:sw: {text: BDR, tone: info}}
    tables: {"Roles": {set: [[C, "50", BDR]]}}
```
<!-- /only -->
<!-- only: frr -->
- `show ip ospf neighbor` answers "who are my neighbors, and what role does each one hold?". Its `State` column combines the adjacency state and the **neighbor's** role (`Full/DR`, `Full/Backup`, `2-Way/DROther`).
- `show ip ospf interface eth1` answers "what role do **I** hold on this LAN?". Its `State` line says `DR`, `Backup`, `DROther` or `Waiting`. In the same output, `Multicast group memberships:` proves who joined `OSPFDesignatedRouters` (`224.0.0.6`). `Adjacent with neighbor` counts only `Full` adjacencies, not `2-Way` DROthers.
<!-- /only -->

## Bringing r1 and r3 onto the LAN

Right now the LAN has a DR (`r2`) but no BDR: `r4` has priority 0, so it can't take the slot. If `r2` failed now, no router would be standing by. In this part two more routers join, one eligible to be DR or BDR and one not, and you watch which roles they get.

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: the Network-LSA, and SR Linux vs FRR display</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: the Wait Timer and the Network-LSA in FRR, and how FRR displays roles</summary>
<!-- /only -->

<!-- only: srl -->
Once elected, the DR also originates a single **Type 2 Network-LSA**. It represents the entire LAN as one vertex in the topology graph (explored in `ospf-lsdb-spf-lsa-flooding`).
<!-- /only -->
<!-- only: frr -->
While the Wait Timer (under Concepts) runs, FRR shows `State Waiting` in `show ip ospf interface`. Once elected, the DR also originates a single **Type 2 Network-LSA**. It represents the entire LAN as one vertex in the topology graph (explored in `ospf-lsdb-spf-lsa-flooding-frr`).
<!-- /only -->

<!-- only: srl -->
**SR Linux vs FRR differences you will see here** (the neighbor output format is under Concepts):
- **DR/BDR display:** OSPF Hello packets carry the DR and BDR as Internet Protocol (IP) interface addresses (`10.0.10.2`). FRR displays both the Router ID and the interface IP. SR Linux's `show ... ospf interface` table displays Router IDs (`10.255.0.2`).
- **Passive loopback state:** FRR shows passive `lo` as `Network Type LOOPBACK, Cost: 0`. SR Linux shows passive `system0.0` as `Oper: Wait` (DR `0.0.0.0`) for the first 40 seconds, while its Wait Timer runs. After that it shows `Oper: DR` (no Hellos, as it has no neighbors to hear).
- **Hello Options bits:** in this lab both platforms send Options `0x02` in their Hellos, only the `E`-bit (we captured `r1`'s and `r4`'s Hellos; `tcpdump` prints `Options [External]` for both). The Opaque-LSA `O`-bit belongs in Database Description (DD) packets, where Opaque capability is negotiated (RFC 5250 §3.1).
<!-- /only -->
<!-- only: frr -->
**Reading the roles in FRR:**
- **Neighbor output:** `show ip ospf neighbor` prints `<State>/<Role>` (`Full/DR`, `Full/Backup`, `2-Way/DROther`), where the role is the neighbor's, not yours. Your own role is the `State` line of `show ip ospf interface` (`State DR`, `State Backup`, `State DROther`).
- **DR/BDR identity:** OSPF Hello packets carry the DR and BDR as interface addresses (`10.0.10.2`), not Router IDs. FRR maps them back and prints both: `Designated Router (ID) 10.255.0.2 Interface Address 10.0.10.2/24`.
- **Passive loopback:** a passive `lo` sends no Hellos and shows `Network Type LOOPBACK, Cost: 0`: it is advertised as a stub `/32` in the Router-LSA, nothing more.
- **Options bits:** `show ip ospf neighbor <id> detail` prints the Hello Options as `*|-|-|-|-|-|E|-`: only the `E` bit (external routes allowed, so not a stub area) is set. FRR advertises Opaque-LSA support (the `O` bit, RFC 5250 §3.1) in Database Description (DD) packets rather than in Hellos.
<!-- /only -->

</details>

**Predict.** `r2` is currently DR with `priority 50`, and `r4` is DROther with `priority 0` (so no BDR exists yet). When `r1` joins with **`priority 100`** and `r3` joins with **`priority 0`**, who ends up as DR, who becomes BDR, and what state will `r3` and `r4` reach with each other?

<!-- only: srl -->
```play
say: Right now the LAN has a DR, r2, but no BDR, because r4's priority is 0. If r2 failed now, no router would be
  standing by. r1 will join with priority 100, double r2's 50. r3 will join with priority 0. Who ends up DR? Who
  becomes BDR? And what state will r3 and r4 reach with each other? Pause and decide.
focus: []
show: r1 and r3 join the LAN
card: [0, ~, 1, 2, ~, ~, 3]
mark:
- null
- ~
- ~
- ~
- '?'
- '?'
- - r3
  - r4
- null
think: 4
wait: 1
```
<!-- /only -->
<!-- only: frr -->
**Task 1.** Enable OSPFv2 Area `0.0.0.0` on `r1` (`eth1` with `priority 100`, passive `lo`) and `r3` (`eth1` with `priority 0`, passive `lo`). Ethernet is `broadcast` by default, so no network type is needed:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router ospf
 ospf router-id 10.255.0.1
 log-adjacency-changes detail
exit
interface lo
 ip ospf area 0.0.0.0
 ip ospf passive
exit
interface eth1
 ip ospf area 0.0.0.0
 ip ospf priority 100
exit
end
```
<!-- /only -->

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

<!-- only: srl -->
```play
say: 'Task 1. On r1 we enable OSPF version 2 in area 0: the loopback system0.0 as passive, and the LAN interface
  ethernet-1/1.0 as broadcast, with priority 100.'
zoom: prev
focus: [r1]
```
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
router ospf
 ospf router-id 10.255.0.3
 log-adjacency-changes detail
exit
interface lo
 ip ospf area 0.0.0.0
 ip ospf passive
exit
interface eth1
 ip ospf area 0.0.0.0
 ip ospf priority 0
exit
end
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
Wait up to 40 seconds for convergence (if `r1` shows `State Waiting`, its Wait Timer is still running), then inspect interface roles and neighbors on `r1`, `r3`, and `r4`:
<!-- /only -->

<!-- only: srl -->
```play
solve: 1
focus:
- r1
- r3
say: 'r3 gets the same, with priority 0. The solution is being committed on both SR Linux routers now. Then we
  give the LAN a few seconds to converge.'
zoom: prev
type_at: [1]
wait: 15
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip ospf interface eth1
show ip ospf neighbor
```
<!-- /only -->

<!-- only: srl -->
Wait ~15 seconds for convergence, then inspect interface roles and neighbors on `r1`, `r3`, and `r4`:

```play
say: On r1, the interface table shows the result. On ethernet-1/1.0 the Designated Router is 10.255.0.2, that's
  r2, and the Backup is 10.255.0.1, r1 itself. r1's priority of 100 didn't unseat r2. SR Linux shows the roles
  here, per interface. The neighbor table below lists r2, r3 and r4, with the state in lower case, full.
focus:
- r1
run: next
type_at: [0, 4]
highlight:
- BDR
- full
mark:
- null
- - 10.255.0.2
  - 10.255.0.1
- ~
- - 10.255.0.2
  - 10.255.0.1
  - BDR
- full
wait: 5
```

```on:r1
show network-instance default protocols ospf interface
show network-instance default protocols ospf neighbor
```

```on:r3
show network-instance default protocols ospf neighbor
```
<!-- /only -->
<!-- only: frr -->
```on:r3
show ip ospf neighbor
```
<!-- /only -->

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
<!-- only: srl -->

```play
say: 'And on r4, an FRR router, one table tells the whole story, because FRR prints the state and the role
  together. r1, priority 100, Full/Backup. r2, priority 50,
  Full/DR. And r3, priority 0, 2-Way/DROther. That last line is not a fault: two ordinary routers stop at two-way
  on purpose. The interface output agrees: Neighbor Count is 3, Adjacent neighbor count is 2, and r4 is a member
  of OSPFAllRouters only.'
focus:
- r4
run: next
type_at: [0, 5]
highlight:
- Full/Backup
- Full/DR
- 2-Way/DROther
- Adjacent neighbor count is 2
- OSPFAllRouters
mark:
- null
- Full/Backup
- - Full/Backup
  - Full/DR
- - Full/Backup
  - Full/DR
  - 2-Way/DROther
- ~
- - Full/Backup
  - Full/DR
  - 2-Way/DROther
  - Neighbor Count is 3
  - Adjacent neighbor count is 2
  - OSPFAllRouters
check: true
wait: 5
```
<!-- /only -->

```on:r4
show ip ospf neighbor
show ip ospf interface eth1
```

On `r4`, confirm both the non-preempted DR/BDR roles and the healthy `2-Way/DROther` state with `r3`:

<!-- only: srl -->
```text
Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.1      100 Full/Backup     22.418s           37.582s 10.0.10.1       eth1:10.0.10.4                       0     0     0
10.255.0.2       50 Full/DR         1m42s             34.119s 10.0.10.2       eth1:10.0.10.4                       0     0     0
10.255.0.3        0 2-Way/DROther   18.904s           31.096s 10.0.10.3       eth1:10.0.10.4                       0     0     0
```
<!-- /only -->
<!-- only: frr -->
```text
Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.1      100 Full/Backup     10.919s           39.068s 10.0.10.1       eth1:10.0.10.4                       0     0     0
10.255.0.2       50 Full/DR         34.991s           30.013s 10.0.10.2       eth1:10.0.10.4                       0     0     0
10.255.0.3        0 2-Way/DROther   40.911s           39.088s 10.0.10.3       eth1:10.0.10.4                       0     0     0
```
<!-- /only -->

#### Measured: the election and the flooding on this LAN

<!-- only: srl -->
We ran Task 1 in this lab with a capture on `r4:eth1`. `r1`'s first Hello carried priority 100 and nothing else yet: no DR, no BDR, no neighbors. About 5 seconds later, `r2`'s regular Hello arrived, declaring itself DR with no BDR. (When it arrives depends on where `r2` is in its 10-second Hello cycle; 5–6 s in our runs.) That is the `BackupSeen` event, so `r1` stopped waiting and ran the election at once. Its next Hello, 2 ms later, read:
<!-- /only -->
<!-- only: frr -->
We ran Task 1 in this lab (Dec 2026) with a capture on `r4:eth1`. We configured `r1` and then, 3 s later, `r3`. `r1`'s first Hello left 50 ms after its configuration: 44 bytes, priority 100, and nothing else yet (no DR, no BDR, no neighbors). `r2` had sent its regular Hello 0.4 s before `r1` existed. So `r1` heard nothing useful until `r2`'s next one, 9.6 s later.
<!-- /only -->

<!-- only: srl -->
```text
10.0.10.1 > 224.0.0.5: OSPFv2, Hello, length 52
  Options [External]
  Hello Timer 10s, Dead Timer 40s, Mask 255.255.255.0, Priority 100
  Designated Router 10.0.10.2, Backup Designated Router 10.0.10.1
```
<!-- /only -->
<!-- only: frr -->
That Hello listed `10.255.0.1` and declared `r2` DR with no BDR. Both conditions of the `BackupSeen` event were met (RFC 2328 §9.2): a neighbor declared itself DR with no BDR, and `r1` was listed in that neighbor's Hello. So `r1` stopped waiting and ran the election at once. Within 1 ms it sent its first Database Description (DD) packet to `r4`, and its next Hello read:
<!-- /only -->

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant r1
  participant r2
  Note over r1: t = 0, OSPF on: listening (Waiting)
  r1->>r2: Hello · priority 100 · DR none · BDR none · no neighbors
  Note over r2: about 5 s later, its regular Hello
  r2->>r1: Hello · DR 10.0.10.2 · BDR none
  Note over r1: BackupSeen: stop waiting, elect now
  r1->>r2: Hello, 2 ms later · DR 10.0.10.2 · BDR 10.0.10.1
```
<!-- /only -->
<!-- only: frr -->
```text
10.0.10.1 > 224.0.0.5: OSPFv2, Hello, length 56
  Options [External]
  Hello Timer 10s, Dead Timer 40s, Mask 255.255.255.0, Priority 100
  Designated Router 10.0.10.2, Backup Designated Router 10.0.10.1
  Neighbor List: 10.255.0.2 10.255.0.3 10.255.0.4
```
<!-- /only -->

<!-- only: srl -->
Hellos go to `224.0.0.5`, so every router on the LAN gets them; the ladder shows only `r1` and `r2`.
<!-- /only -->
<!-- only: frr -->
So `r1` became BDR about 10 s after it started, not 40. How long it takes depends only on when the DR's next Hello falls, anything up to one Hello interval. `r4`'s neighbor table showed `r1` and `r3` as `Init/DROther` at first (it had heard them, they had not yet heard it), then `r1` `Full/Backup` and `r3` `2-Way/DROther` 5 s later.
<!-- /only -->

<!-- only: srl -->
So `r1` became BDR within one Hello interval of starting, not after 40 s. One detail from the same capture: `r3`'s first full Hello, sent before it had heard `r2`, named `10.0.10.1` as DR. A few seconds later (3.5–4.1 s in our runs), after `r2`'s Hello, every router named `10.0.10.2`. Hellos say what each router currently believes, and the beliefs converge as Hellos arrive. On `r4`, `r1` showed `Init/DROther` for a few seconds (about 8 s in one run) and then `Full/Backup`.
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: r1's Hello body once the LAN settled (20 bytes, then 4 per neighbor)
fields:
  - {name: Network Mask, bits: 32, value: "255.255.255.0", about: "Must match on a broadcast network"}
  - {name: Hello Interval, bits: 16, value: 10, about: "Seconds; must match"}
  - {name: Options, bits: 8, value: "0x02", about: "Only E: FRR sends no O-bit in Hellos"}
  - {name: Rtr Pri, bits: 8, value: 100, highlight: true, about: "0x64; r3 and r4 send 0"}
  - {name: Router Dead Interval, bits: 32, value: 40, about: "Seconds; must match"}
  - {name: Designated Router, bits: 32, value: "10.0.10.2", highlight: true, about: "r2's interface address, not its Router ID"}
  - {name: Backup Designated Router, bits: 32, value: "10.0.10.1", highlight: true, about: "r1 itself"}
  - {name: Neighbor, bits: 96, value: "10.255.0.2 · 10.255.0.3 · 10.255.0.4", about: "Router IDs r1 has heard from in the last Dead Interval"}
```
<!-- /only -->

<!-- only: srl -->
```play
say: 'How fast was that election? We captured it on r4''s eth1. r1''s first Hello carried priority 100 and nothing
  else yet: no DR, no BDR, no neighbors. About five seconds later r2''s regular Hello arrived, declaring itself
  DR with no BDR. That Hello proves an election already happened, so r1 stopped waiting and ran the election at
  once. Its next Hello, two milliseconds later, named 10.0.10.2 as DR and itself, 10.0.10.1, as BDR. So r1 became
  BDR within one Hello interval, not after 40 seconds.'
zoom: prev
mark:
- null
- null
- Hello · priority 100 · DR none · BDR none · no neighbors
- Hello · DR 10.0.10.2 · BDR none
- 'BackupSeen: stop waiting, elect now'
- Hello, 2 ms later · DR 10.0.10.2 · BDR 10.0.10.1
- ~
```
<!-- /only -->
<!-- only: frr -->
The bytes as captured: `ffff ff00 000a 02 64 0000 0028 0a00 0a02 0a00 0a01` and three Router IDs. The OSPF packet is 56 bytes: the 24-byte OSPF header, these 20 bytes and 3 × 4. `r1`'s first Hello was the same up to the Dead Interval, then eight zero bytes for DR and BDR and no neighbors: 44 bytes.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
The flooding that followed shows the multicast split. `r3` and `r4`, the DROthers, sent their LS Updates and LS Acks with destination `224.0.0.6` (Ethernet destination `01:00:5e:00:00:06`). The DR `r2` and the BDR `r1` sent theirs to `224.0.0.5`, as RFC 2328 §13.3 and §13.5 describe. `r2`'s Network-LSA changed twice in that second as the LAN filled: sequence `0x80000001` had listed `r2` and `r4`, `0x80000002` added `r1`, `0x80000003` added `r3`.
<!-- /only -->

<!-- only: srl -->
The bytes as captured: `ffff ff00 000a 02 64 0000 0028 0a00 0a02 0a00 0a01` and three Router IDs. The OSPF packet is 56 bytes: the 24-byte OSPF header, these 20 bytes and 3 × 4.
<!-- /only -->
<!-- only: frr -->
One more thing shows in the `RXmtL` column. For about 15 s after `r1` went `Full`, `r4`'s neighbor table showed `RXmtL 3` against `10.255.0.1`: three LSAs `r4` had sent `r1` and was still waiting for `r1` to acknowledge.
<!-- /only -->

<!-- only: srl -->
```play
say: 'This is r1''s Hello body once the LAN settled: the mask, the 10 and 40 second timers, priority 100, the DR
  and BDR fields, and then three neighbors. Notice that the DR and BDR fields hold interface addresses, while the
  neighbor list holds Router IDs. That mix-up catches a lot of people reading captures.'
zoom: prev
mark:
- null
- - Designated Router
  - Backup Designated Router
  - Neighbor
wait: 2
```
<!-- /only -->
<!-- only: frr -->
Every 5 s (the `Retransmit 5` interval), `r4` resent whatever was still unacknowledged. It sent it as an LS Update addressed to `10.0.10.1` itself, not to a multicast group, and `r1`'s acknowledgments came back unicast too. RFC 2328 §13.6 asks exactly that: retransmissions go "directly to the neighbor". The list then emptied. `show ip ospf interface eth1` on `r4` keeps a running total in its `LSA retransmissions:` line (10 by then).
<!-- /only -->

<!-- only: srl -->
The flooding that followed shows the multicast split. `r3`, a DROther, sent its Router-LSA with destination `224.0.0.6` (Ethernet destination `01:00:5e:00:00:06`). 0.2 ms later, the DR `r2` flooded it to everyone with destination `224.0.0.5`. `r3` sent its LS Ack to `224.0.0.6` too. `r1`, as BDR, sent its own LS Updates and LS Acks to `224.0.0.5`, as the DR and BDR do (RFC 2328 §13.3 and §13.5).
<!-- /only -->
<!-- only: frr -->
On `r4`, `show ip ospf interface eth1` sums it up: `State DROther, Priority 0`, `Neighbor Count is 3, Adjacent neighbor count is 2`, `Multicast group memberships: OSPFAllRouters`. `r1` and `r2` both show `Adjacent neighbor count is 3` and join `OSPFAllRouters OSPFDesignatedRouters`. The DR's Network-LSA, from `show ip ospf database network` on `r4`, lists all four routers:
<!-- /only -->

<!-- only: srl -->
SR Linux shows the roles per interface on `r1`. This table is from more than 40 seconds after Task 1; before that, `system0.0` reads `0.0.0.0` and `Wait` while its Wait Timer runs:

```text
| If Name          Area Id   Designated Rtr   Bkup Desig Rtr   Adm   Oper |
| ethernet-1/1.0   0.0.0.0   10.255.0.2       10.255.0.1       Up    BDR  |
| system0.0        0.0.0.0   10.255.0.1       0.0.0.0          Up    DR   |
```

`r1`'s neighbor table lists `r2`, `r3` and `r4` all `full`; `r3`'s lists `r1` and `r2` `full` and `r4` `two-way`. On `r4`, `show ip ospf interface eth1` sums it up: `State DROther, Priority 0`, `Neighbor Count is 3, Adjacent neighbor count is 2`, `Multicast group memberships: OSPFAllRouters`.

```play
say: 'The DR also originates one Network-LSA for the whole LAN. On r4 it lists all four routers attached,
  40 bytes in all. That''s a 20-byte LSA header, a 4-byte mask, and four Router IDs.'
zoom: next
label: show ip ospf database network, on r4
mark:
- null
- 'Length: 40'
- - 'Length: 40'
  - 'Network Mask: /24'
  - 'Attached Router: 10.255.0.1'
  - 'Attached Router: 10.255.0.2'
  - 'Attached Router: 10.255.0.3'
  - 'Attached Router: 10.255.0.4'
```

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
<!-- /only -->
<!-- only: frr -->
```text
  LS Type: network-LSA
  Link State ID: 10.0.10.2 (address of Designated Router)
  Advertising Router: 10.255.0.2
  LS Seq Number: 80000003
  Length: 40

  Network Mask: /24
        Attached Router: 10.255.0.1
        Attached Router: 10.255.0.2
        Attached Router: 10.255.0.3
        Attached Router: 10.255.0.4
```
<!-- /only -->

40 bytes: the 20-byte LSA header, the 4-byte mask and four 4-byte Router IDs (RFC 2328 §A.4.3).

Also compare `Multicast group memberships:` in `show ip ospf interface eth1` on `r2` versus `r4`: `r2` (DR) joins both `OSPFAllRouters` (`224.0.0.5`) and `OSPFDesignatedRouters` (`224.0.0.6`), while `r4` (DROther) joins only `OSPFAllRouters`.

<!-- only: srl -->
```play
show: next
focus:
- r1
- r2
- r3
- r4
- sw1
say: 'Now the flooding, which shows the multicast split. Only the DR and the BDR, r2 and r1, joined 224.0.0.6.
  r3 has a new LSA and sends one update to 224.0.0.6. The switch delivers the frame to every port, but only r2
  and r1 joined that group, so r4 ignores it. r2 then floods the LSA once to everyone on 224.0.0.5, and r3 hearing
  its own LSA come back counts as the DR''s acknowledgment. r4 acknowledges to 224.0.0.6, so the DR and the BDR
  both know it has the update.'
card: [0, 1, 2, ~, 3, 4]
```

<!-- /only -->
Step through what those memberships mean when DROther `r3` floods a changed LSA on the LAN:

<!-- only: srl -->
```show
title: "DR/BDR multicast split on the shared LAN"
text: "Live mode captures OSPF Hellos and LS Updates on r1:e1-1 after Task 1. Simulate steps through one flood: DROther to the DR and BDR on 224.0.0.6, then the DR to everyone on 224.0.0.5."
video_text: How one new LSA crosses the shared LAN.
live: {link: "r1:e1-1", filter: "proto 89", match: "Hello|LS Update", label: "OSPF LAN", color: "#1c7ed6"}
start:
  ports:
    r2:eth1: {text: "DR · in .5 + .6", tone: ok}
    r1:e1-1: {text: "BDR · in .5 + .6", tone: info}
    r3:e1-1: {text: "DROther · in .5", tone: muted}
    r4:eth1: {text: "DROther · in .5", tone: muted}
simulate:
  - caption: "Only r2 (DR) and r1 (BDR) joined 224.0.0.6 (AllDRouters) as well as 224.0.0.5. r3 and r4 joined only 224.0.0.5."
    ports:
      r2:eth1: {text: "DR · in .5 + .6", tone: ok}
      r1:e1-1: {text: "BDR · in .5 + .6", tone: info}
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
      - {path: [r4, sw1], label: "LSAck → 224.0.0.6", color: "#1c7ed6", at: 0.5, speed: 2000}
      - {path: [sw1, r2], label: "LSAck → 224.0.0.6 (DR)", color: "#1c7ed6", at: 2.6, speed: 1800, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.4, Dst address: 224.0.0.6 AllDRouters, Acks: Router-LSA 10.255.0.3}, tag: [Dst address, Acks]}
      - {path: [sw1, r1], label: "LSAck → 224.0.0.6 (BDR)", color: "#1c7ed6", at: 2.6, speed: 1800, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.4, Dst address: 224.0.0.6 AllDRouters, Acks: Router-LSA 10.255.0.3}, tag: [Dst address, Acks]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: "DR/BDR multicast split on the shared LAN"
text: "Live mode captures OSPF Hellos and LS Updates on r1:eth1 after Task 1. Simulate steps through one flood: DROther to the DR and BDR on 224.0.0.6, then the DR to everyone on 224.0.0.5."
live: {link: "r1:eth1", filter: "proto 89", match: "Hello|LS Update", label: "OSPF LAN", color: "#1c7ed6"}
start:
  ports:
    r2:eth1: {text: "DR · in .5 + .6", tone: ok}
    r1:eth1: {text: "BDR · in .5 + .6", tone: info}
    r3:eth1: {text: "DROther · in .5", tone: muted}
    r4:eth1: {text: "DROther · in .5", tone: muted}
simulate:
  - caption: "Only r2 (DR) and r1 (BDR) joined 224.0.0.6 (AllDRouters) as well as 224.0.0.5. r3 and r4 joined only 224.0.0.5."
    ports:
      r2:eth1: {text: "DR · in .5 + .6", tone: ok}
      r1:eth1: {text: "BDR · in .5 + .6", tone: info}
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
      - {path: [r4, sw1], label: "LSAck → 224.0.0.6", color: "#1c7ed6", at: 0.5, speed: 2000}
      - {path: [sw1, r2], label: "LSAck → 224.0.0.6 (DR)", color: "#1c7ed6", at: 2.6, speed: 1800, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.4, Dst address: 224.0.0.6 AllDRouters, Acks: Router-LSA 10.255.0.3}, tag: [Dst address, Acks]}
      - {path: [sw1, r1], label: "LSAck → 224.0.0.6 (BDR)", color: "#1c7ed6", at: 2.6, speed: 1800, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.4, Dst address: 224.0.0.6 AllDRouters, Acks: Router-LSA 10.255.0.3}, tag: [Dst address, Acks]}
```
<!-- /only -->

### What happened

Even though `r1` arrived with `priority 100`, double `r2`'s `50`, `r2` stayed **DR**. `r1` took the open **BDR** slot, because RFC 2328 §9.4 never preempts a live DR. Meanwhile `r3` and `r4` (`priority 0`) became DROthers. They reached `Full` with both the DR and the BDR, and stopped at `2-Way` with each other.

<!-- only: srl -->
```play
say: So what happened? r1 arrived with double r2's priority, yet r2 stayed DR, because a live DR is never preempted.
  r1 took the open BDR slot. r3 and r4, with priority 0, became ordinary routers.
show: Non-preemption, then an instant BDR takeover
card: [1, ~, 2, 3]
```

```play
say: They are Full with the DR and the BDR. And two-way with each other.
show: next
card: [1, 2]
```

```show
title: Who is Full with whom on sw1
text: The four routers after Task 1. Each line is an adjacency, not a cable; all four plug into sw1.
simplifies: Adjacencies only; the switch is not drawn. Solid is Full, dashed is 2-Way.
stage:
  nodes:
    r2: {at: [470, 40], label: DR}
    r1: {at: [130, 40], label: BDR}
    r3: {at: [130, 280], label: DROther}
    r4: {at: [470, 280], label: DROther}
  links: [r1-r2, r1-r3, r1-r4, r2-r3, r2-r4, r3-r4]
start:
  links: {r1:r3: none, r1:r4: none, r2:r3: none, r2:r4: none, r3:r4: none}
simulate:
  - caption: r3 and r4 go Full with the DR, r2, and with the BDR, r1. r1 and r2 are Full with each other too.
    links: {r1:r3: up, r1:r4: up, r2:r3: up, r2:r4: up}
  - caption: r3 and r4 stop at 2-Way with each other (dashed). That is healthy, not a fault.
    links: {r3:r4: blocked}
```

<!-- /only -->
Count the adjacencies on this lab's four-router LAN with and without a DR:

<!-- only: srl -->
```play
show: next
say: 'Count the adjacencies on this four-router LAN. A full mesh needs four times three over two, six.
  With a DR and BDR, it''s two times four minus three: five. On ten routers, it''s 45 against 17. The
  saving grows fast with every router you add.'
card: [0, 1, 2, 3]
```

```show
title: Full mesh versus DR and BDR on sw1
text: r1–r4 all sit on 10.0.10.0/24. Count the Full adjacencies each way.
simplifies: Roles are the ones this lab ends with; with only four routers the saving is small, with ten it is 45 against 17.
tables:
  "Full adjacencies on the LAN":
    columns: [design, formula, 4 routers, 10 routers]
    rows: []
simulate:
  - caption: If every router went Full with every other, 4 routers would need 4 × 3 ÷ 2 = 6 adjacencies, and every LSA would cross sw1 once per adjacency.
    tables: {"Full adjacencies on the LAN": {set: [[full mesh, "N(N−1)/2", "6", ""]]}}
  - caption: With a DR (r2) and BDR (r1), each DROther goes Full with those two only. That's 2N − 3 = 5 adjacencies.
    ports:
      r2:eth1: {text: DR, tone: ok}
      r1:e1-1: {text: BDR, tone: info}
      r3:e1-1: {text: DROther, tone: muted}
      r4:eth1: {text: DROther, tone: muted}
    tables: {"Full adjacencies on the LAN": {set: [[DR and BDR, "2N − 3", "5", ""]]}}
  - caption: "On ten routers: 45 for a full mesh, 17 with a DR and BDR."
    tables: {"Full adjacencies on the LAN": {set: [[full mesh, "N(N−1)/2", "6", "45"], [DR and BDR, "2N − 3", "5", "17"]]}}
  - caption: The one pair left out, r3 and r4, see each other's Hellos and stop at 2-Way on purpose. That is healthy, not a fault.
    send:
      - {path: [r3, sw1, r4], label: "Hello · seen r4", pdu: {proto: OSPF Hello, Router ID: 10.255.0.3, Priority: 0, DR: 10.0.10.2, BDR: 10.0.10.1, Neighbors: "10.255.0.4, 10.255.0.1, 10.255.0.2"}, tag: [Neighbors], color: "#1c7ed6"}
      - {path: [r4, sw1, r3], label: "Hello · seen r3", pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Priority: 0, DR: 10.0.10.2, BDR: 10.0.10.1, Neighbors: "10.255.0.1, 10.255.0.2, 10.255.0.3"}, tag: [Neighbors], color: "#1c7ed6", at: 0.4}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Full mesh versus DR and BDR on sw1
text: r1–r4 all sit on 10.0.10.0/24. Count the Full adjacencies each way.
simplifies: Roles are the ones this lab ends with; with only four routers the saving is small, with ten it is 45 against 17.
tables:
  "Full adjacencies on the LAN":
    columns: [design, formula, 4 routers, 10 routers]
    rows: []
simulate:
  - caption: If every router went Full with every other, 4 routers would need 4 × 3 ÷ 2 = 6 adjacencies, and every LSA would cross sw1 once per adjacency.
    tables: {"Full adjacencies on the LAN": {set: [[full mesh, "N(N−1)/2", "6", ""]]}}
  - caption: With a DR (r2) and BDR (r1), each DROther goes Full with those two only. That's 2N − 3 = 5 adjacencies.
    ports:
      r2:eth1: {text: DR, tone: ok}
      r1:eth1: {text: BDR, tone: info}
      r3:eth1: {text: DROther, tone: muted}
      r4:eth1: {text: DROther, tone: muted}
    tables: {"Full adjacencies on the LAN": {set: [[DR and BDR, "2N − 3", "5", ""]]}}
  - caption: "On ten routers: 45 for a full mesh, 17 with a DR and BDR."
    tables: {"Full adjacencies on the LAN": {set: [[full mesh, "N(N−1)/2", "6", "45"], [DR and BDR, "2N − 3", "5", "17"]]}}
  - caption: The one pair left out, r3 and r4, see each other's Hellos and stop at 2-Way on purpose. That is healthy, not a fault.
    send:
      - {path: [r3, sw1, r4], label: "Hello · seen r4", pdu: {proto: OSPF Hello, Router ID: 10.255.0.3, Priority: 0, DR: 10.0.10.2, BDR: 10.0.10.1, Neighbors: "r1, r2, r4"}, tag: [Neighbors], color: "#1c7ed6"}
      - {path: [r4, sw1, r3], label: "Hello · seen r3", pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Priority: 0, DR: 10.0.10.2, BDR: 10.0.10.1, Neighbors: "r1, r2, r3"}, tag: [Neighbors], color: "#1c7ed6", at: 0.4}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: the election algorithm, run on this LAN</summary>

Worked example: the election at the moment `r1` (priority 100) and `r3` (priority 0) join. Eligible: `r1` (100,
declares nothing yet) and `r2` (50, declares itself DR). `r3` and `r4` have priority 0 and are not
in the list. Step 2: nobody declares BDR; of the routers not declaring DR, only `r1` remains, so
`r1` is BDR. Step 3: `r2` declares itself DR, so `r2` stays DR. Priority never compared `r1` with
`r2`: that is non-preemption, a property of the algorithm, not an extra rule.

</details>

<!-- only: srl -->
**Try a quick "what if":** run `clear ip ospf interface eth1` on `r2`. Watch `r1` promote itself from BDR to DR at once, with no 40-second delay, while `r2` rejoins as BDR (either DR/BDR order passes the lab checks).
<!-- /only -->
<!-- only: frr -->
**Try a quick "what if":** run `clear ip ospf interface eth1` on `r2`. Within seconds `r4` lists `r1` as `Full/DR`. The BDR promoted itself with no 40-second delay, while `r2` rejoins as BDR (either DR/BDR order passes the lab checks).
<!-- /only -->

<!-- only: srl -->
When we tried it, `r1`'s next Hello already named itself DR (`Designated Router 10.0.10.1`). It came within milliseconds of `r2`'s first Hello after the reset (40 ms after the command in one run, 2 ms after `r2`'s Hello in another). `r2` came back as `Init/DROther` on `r4`, then `Full/Backup` a few seconds later (4–8 s in our runs: it waits for `r4`'s next Hello).

```play
show: next
focus:
- r1
- r2
say: Now the what-if. If you reset r2's LAN interface with clear ip ospf interface eth1, r1 promotes itself
  from BDR to DR at once. When we tried it, r1's next Hello already named itself DR, within milliseconds
  of r2's first Hello after the reset. No 40-second wait, because the BDR was already Full with every router.
  r2 came back as an ordinary router on r4 at first. Then, a few seconds later, it was Full/Backup.
card: [{still: 4}, 5, 6, ~, 7, 8]
```
<!-- /only -->
<!-- only: frr -->
When we tried it, `r2` restarted the interface and sent a fresh 44-byte Hello declaring no DR. `r4`'s next Hello, 2 s after the command, named `10.0.10.1` as both DR and BDR. `r1`'s next one, 3 s after, named itself DR. That is RFC 2328 §9.4 step 3 working as written: with nobody declaring DR, the DR becomes "the same as the newly elected Backup Designated Router". `r2` was `Full/Backup` on `r4` about 3 s after the command. Once `r2`'s own Hello declared it BDR, every router's Hellos read DR `10.0.10.1`, BDR `10.0.10.2`.
<!-- /only -->

Step through Task 1 and the "what if" on the LAN:

<!-- only: srl -->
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
  - caption: r1's priority 100 is the highest, but the working DR is never replaced. The empty BDR slot goes to r1.
    ports: {r1:e1-1: {text: BDR, tone: info}}
    tables: {"LAN roles": {set: [[r1, "100", BDR]]}}
  - caption: r3 and r4 have priority 0, so they are ordinary routers (DROther).
    ports: {r3:e1-1: {text: DROther, tone: muted}, r4:eth1: {text: DROther, tone: muted}}
    tables: {"LAN roles": {set: [[r3, "0", DROther], [r4, "0", DROther]]}}
  - caption: r3 and r4 go Full with r2 and r1, and stay at 2-Way with each other. The LAN is settled.
  - caption: "What if: clear ip ospf interface eth1 on r2. r2 drops out, and r1, already Full with everyone, becomes DR at once with no 40-second wait."
    ports: {r2:eth1: {text: restarting, tone: bad}, r1:e1-1: {text: DR, tone: ok}}
    tables: {"LAN roles": {set: [[r1, "100", DR], [r2, "50", "-"]]}}
  - caption: r1's next Hello already names itself DR, within milliseconds of r2's first Hello after the reset.
    send:
      - {path: [r1, sw1, r4], label: "Hello · DR 10.0.10.1", color: "#1c7ed6"}
  - caption: r2 comes back as an ordinary router on r4 at first (Init/DROther).
    ports: {r2:eth1: {text: DROther, tone: muted}}
    tables: {"LAN roles": {set: [[r2, "50", DROther]]}}
  - caption: A few seconds later r2 is Full/Backup, the open BDR slot. It doesn't take DR back, for the same reason r1 couldn't take it earlier.
    ports: {r2:eth1: {text: BDR, tone: info}}
    tables: {"LAN roles": {set: [[r2, "50", BDR]]}}
```
<!-- /only -->
<!-- only: frr -->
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
  - caption: r1's priority 100 is the highest, but the working DR is never replaced. The empty BDR slot goes to r1.
    ports: {r1:eth1: {text: BDR, tone: info}}
    tables: {"LAN roles": {set: [[r1, "100", BDR]]}}
  - caption: r3 and r4 have priority 0, so they are ordinary routers (DROther).
    ports: {r3:eth1: {text: DROther, tone: muted}, r4:eth1: {text: DROther, tone: muted}}
    tables: {"LAN roles": {set: [[r3, "0", DROther], [r4, "0", DROther]]}}
  - caption: r3 and r4 go Full with r2 and r1, and stay at 2-Way with each other. The LAN is settled.
  - caption: "What if: clear ip ospf interface eth1 on r2. r2 drops out, and r1, already Full with everyone, becomes DR at once with no 40-second wait."
    ports: {r2:eth1: {text: restarting, tone: bad}, r1:eth1: {text: DR, tone: ok}}
    tables: {"LAN roles": {set: [[r1, "100", DR], [r2, "50", "-"]]}}
  - caption: r2 comes back and takes the open BDR slot. It doesn't take DR back, for the same reason r1 couldn't take it earlier.
    ports: {r2:eth1: {text: BDR, tone: info}}
    tables: {"LAN roles": {set: [[r2, "50", BDR]]}}
```

```show
title: Who is Full with whom on sw1
text: The four routers after Task 1. Each line is an adjacency, not a cable; all four plug into sw1.
simplifies: Adjacencies only; the switch is not drawn. Solid is Full, dashed is 2-Way.
stage:
  nodes:
    r2: {at: [470, 40], label: DR}
    r1: {at: [130, 40], label: BDR}
    r3: {at: [130, 280], label: DROther}
    r4: {at: [470, 280], label: DROther}
  links: [r1-r2, r1-r3, r1-r4, r2-r3, r2-r4, r3-r4]
start:
  links: {r1:r3: none, r1:r4: none, r2:r3: none, r2:r4: none, r3:r4: none}
simulate:
  - caption: r3 and r4 go Full with the DR, r2, and with the BDR, r1. r1 and r2 are Full with each other too.
    links: {r1:r3: up, r1:r4: up, r2:r3: up, r2:r4: up}
  - caption: r3 and r4 stop at 2-Way with each other (dashed). That is healthy, not a fault.
    links: {r3:r4: blocked}
```
<!-- /only -->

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

## Summary

- On a shared LAN, OSPF elects a Designated Router (DR) and a Backup Designated Router (BDR), so that not every pair of
  routers has to become Full. Ten routers need 17 adjacencies instead of 45.
- Every other router, a DROther, becomes Full only with the DR and the BDR. Two DROthers stop at 2-Way with each other,
  which is healthy.
- A DROther sends its updates to 224.0.0.6, which only the DR and BDR join. The DR then floods each update to everyone
  on 224.0.0.5.
- The highest priority wins an open role, and the highest Router ID breaks a tie. A router with priority 0 can never
  hold one.
- A working DR or BDR keeps its role when a router with a higher priority joins. Replacing a DR means new LSAs, and
  connectivity may be lost until the databases converge again.
- When the DR fails, the BDR takes over at once, because it is already Full with every router.
- You added r1 with priority 100 and r3 with priority 0. r1 took the open BDR role, r2 stayed DR, and r3 and r4 stopped
  at 2-Way with each other.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Designated Router (DR) | The router elected to speak for the LAN; it floods each update to everyone once | Why shared LANs elect a DR and BDR |
| Backup Designated Router (BDR) | The standby, Full with every router, that takes over when the DR fails | Why shared LANs elect a DR and BDR |
| DROther | A router that is neither DR nor BDR | Why shared LANs elect a DR and BDR |
| 2-Way | Two routers hear each other but don't synchronize; normal between two DROthers | Why shared LANs elect a DR and BDR |
| AllDRouters | The multicast address 224.0.0.6, joined only by the DR and BDR | Why shared LANs elect a DR and BDR |
| Router Priority | A number from 0 to 255; the highest wins an open role, and 0 means ineligible | Election rules and non-preemption |
| Wait Timer | One dead interval (40 seconds) spent listening before a new interface holds an election | Election rules and non-preemption |
| BackupSeen | The event, a Hello showing that an election already happened, that ends the wait early | Election rules and non-preemption |
| Non-preemptive | A router that joins later can't take the role of a working DR or BDR | Election rules and non-preemption |
| Network-LSA (Type 2) | The LSA the DR originates to describe the whole LAN | Bringing r1 and r3 onto the LAN |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-adjacencies-dr-bdr
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-adjacencies-dr-bdr-frr
```
<!-- /only -->

## Security lens

- A rogue router on the LAN that advertises `priority 255` takes the BDR or DR slot the next time either is vacant (any restart of the DR or BDR). On a LAN that comes up from cold, it becomes DR outright. That puts the attacker in control of flooding and of the Type 2 Network-LSA for the entire segment.
<!-- only: srl -->
- Notice it: `show ip ospf interface eth1` (FRR) or `show network-instance default protocols ospf interface` (SR Linux) shows an unexpected DR or BDR IP/Router ID.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show ip ospf interface eth1` shows an unexpected `Designated Router (ID)` or `Backup Designated Router (ID)`.
<!-- /only -->
- Stop it: use cryptographic OSPF authentication on broadcast segments. Set `priority 0` on routers that should never be DR/BDR. Prefer point-to-point links over shared LANs between routers (the next lab).
<!-- only: srl -->

```play
say: 'A security note. Picture a rogue router on the LAN, sending Hellos with priority 255. It takes the DR or BDR
  slot the next time either is vacant, and with it control of flooding for the whole segment. Authenticate OSPF on
  broadcast segments, set priority 0 on routers that should never be DR, and prefer point-to-point links between
  routers, which is the next lesson. That''s DR and BDR: one chair, one deputy, no preemption, and two-way between
  DROthers is healthy. Now reset the lab and try it yourself with the workbook.'
show: next
card: [0, 1, 2, 3]
```
<!-- /only -->

```show
title: A rogue router with priority 255
text: An unknown router plugs into sw1 and claims the highest priority there is.
simplifies: Not a run of this lab; the roles follow the election rules above. Hellos are drawn to one router, not to the group.
stage:
  nodes:
    sw1: {at: [300, 160], kind: switch}
    r1: {at: [80, 40]}
    r2: {at: [520, 40]}
    r3: {at: [80, 290]}
    r4: {at: [520, 290]}
    rogue: {at: [300, 330], label: pri 255}
  links: [sw1-r1, sw1-r2, sw1-r3, sw1-r4, sw1-rogue]
start:
  ports:
    r2:sw1: {text: DR, tone: ok}
    r1:sw1: {text: BDR, tone: info}
    r3:sw1: {text: DROther, tone: muted}
    r4:sw1: {text: DROther, tone: muted}
simulate:
  - caption: The rogue sends Hellos with priority 255. Both roles are taken, so for now it is an ordinary router.
    send: [{path: [rogue, sw1, r2], label: "Hello · priority 255", color: "#c92a2a"}]
    ports: {rogue:sw1: {text: DROther, tone: warn}}
  - caption: r2 restarts. r1 moves up to DR at once, and the vacant BDR slot goes to the highest priority, the rogue's 255.
    ports: {r2:sw1: {text: restarting, tone: bad}, r1:sw1: {text: DR, tone: ok}, rogue:sw1: {text: BDR, tone: bad}}
  - caption: With OSPF authentication on the LAN, the rogue's Hellos fail the check and are dropped, so it never becomes a neighbor.
    send: [{path: [rogue, sw1], label: "Hello · no valid key", color: "#c92a2a", drop: "auth fails"}]
    ports: {r2:sw1: {text: BDR, tone: info}, rogue:sw1: {text: ignored, tone: muted}}
```

## Further consideration

1. If an access switch on a shared LAN boots faster than two core routers and wins DR with `priority 1`, core routers with `priority 100` will not preempt it. How should priorities (`priority 0` on non-core nodes) make DR placement boot-order-independent?
2. Why does RFC 2328 §9 define the `Wait Timer = RouterDeadInterval` (`40 s`) on broadcast links, and why do modern routed fabrics avoid broadcast segments altogether?

## Reference

- [RFC 2328 §7.2](https://www.rfc-editor.org/rfc/rfc2328.html#section-7): Designated Router role and adjacency reduction on broadcast networks
- [RFC 2328 §8.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-8): Multicast `224.0.0.5` and `224.0.0.6` on broadcast links
- [RFC 2328 §9 to §9.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-9): Wait Timer length (§9), the Waiting state (§9.1), BackupSeen (§9.2), and the DR/BDR election (§9.4)
- [RFC 2328 §12.4.2](https://www.rfc-editor.org/rfc/rfc2328.html#section-12): Network-LSA contents
- [RFC 2328 §13.3 and §13.5](https://www.rfc-editor.org/rfc/rfc2328.html#section-13): flooding on a LAN, the BDR's role, and implied and delayed acknowledgments
- [FRR lib/libospf.h](https://github.com/FRRouting/frr/blob/stable/10.4/lib/libospf.h): `OSPF_ACK_DELAY_DEFAULT 1` (seconds)
- [RFC 2328 §10.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): `AdjOK?` and why DROthers stop in `2-Way`
<!-- only: srl -->
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux `network-instance protocols ospf` hierarchy
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html): FRR `ospfd` neighbor and interface output, and the defaults (priority 1, Hello 10 s, dead interval 40 s)
- [RFC 2328 §9.2 BackupSeen, §9.4 step 3, §13.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-9): the event that ends the Wait Timer early (needs two-way communication), DR = BDR when nobody declares DR, retransmissions sent directly to the neighbor
<!-- /only -->
- [RFC 2328 §A.3.2 and §A.4.3](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A): Hello packet and Network-LSA formats
<!-- only: srl -->
- [RFC 5250 §3.1](https://www.rfc-editor.org/rfc/rfc5250.html#section-3.1): the O-bit in Database Description packets
- Live output from this lab (Dec 2026): Hellos (with hex), LS Updates and LS Acks captured on `r4:eth1` during Task 1 and the "what if"; SR Linux interface and neighbor tables on `r1` and `r3`; `show ip ospf interface eth1`, neighbor table and Network-LSA on `r4`
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html): FRR `ospfd` neighbor and interface output, and the defaults (priority 1, Hello 10 s, dead interval 40 s)
<!-- /only -->
<!-- only: frr -->
- Live output from this lab (Dec 2026): Hellos (with hex), DD, LS Updates and LS Acks captured on `r4:eth1` during Task 1 and the "what if"; neighbor tables every 5 s, `show ip ospf interface eth1` and the Network-LSA on `r4`; interface summaries on `r1` and `r2`
<!-- /only -->
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2328.html), RFC 2328, April 1998: why a sitting DR is kept (§7.3), why there is a Backup DR (§7.4), and why a DR reduces adjacencies (§1.2); the ARPANET's serial lines, the Designated Router from the ISO IS-IS proposal, and OSPF's enhanced DR and multicast (§1.3) (Introduction)
- J. Moy, ["OSPF Protocol Analysis"](https://www.rfc-editor.org/rfc/rfc1245.html), RFC 1245, 1991: the Backup DR, so a cutover doesn't wait for synchronization (§3.5) (Introduction)
