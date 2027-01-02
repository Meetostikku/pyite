# Interface MTU mismatch in ExStart

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: each router
floods a description of its own links, and every router computes its routes from the map they all
share. Two routers become neighbors with Hello packets, then copy each other's map before they are
`Full`. The first lab of this series, `ospf-adjacencies-hellos`, tells OSPF's story.

**The problem: a link that carries small packets but not big ones.** Every interface has a Maximum
Transmission Unit (MTU), the largest packet it sends in one piece. If the two ends of a link disagree,
small packets such as Hellos still get through, but large ones don't. OSPF's database exchange, the
Database Description (DD) packets two neighbors trade once they have met, is where OSPF compares the
two values, and it refuses to go on when they don't fit.

**When the check arrived.** The OSPF specification of March 1994, Request for Comments (RFC) 1583, had no MTU field in its Database Description packets ([RFC 1583 Appendix A.3.3](https://www.rfc-editor.org/rfc/rfc1583.html#appendix-A.3.3)). RFC 2178 added it in July 1997 ([RFC 2178 Appendix G.9](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.9)).

**Where this lab fits.** This is the last of four labs in the adjacency series. It keeps the direct
`r1–r2` link that `p2p` put into OSPF. After it, the reading `ospf-reading-lsas-lsdb-and-spf` and the
`ospf-lsdb-spf-*` labs look at the map the neighbors trade once they are `Full`.

## Before you start

<!-- only: srl -->
- `ospf-adjacencies-p2p`: what the point-to-point network type changes, and how to set it for Open Shortest Path First (OSPF) on `r1–r2`.
<!-- /only -->
<!-- only: frr -->
- `ospf-adjacencies-p2p-frr`: what the point-to-point network type changes, and how to set it for Open Shortest Path First (OSPF) on `r1–r2`.
<!-- /only -->
- The first lab of this series: the neighbor states from Down to Full, and what each one proves.

## Scenario

<!-- only: srl -->
In the last lab you configured the direct `r1–r2` `/31` link (`10.0.1.0/31`) as Open Shortest Path First version 2 (OSPFv2) `point-to-point`. Both routers passed `2-Way` and then froze in **`ExStart`**. In this lab you capture the repeating Database Description (DD) packets and find why both ends are stuck. Then you fix the underlying Internet Protocol (IP) Interface Maximum Transmission Unit (MTU) on `r1` and verify end-to-end loopback reachability across the whole Area 0 topology.
<!-- /only -->
<!-- only: frr -->
In the last lab you configured the direct `r1–r2` `/31` link (`10.0.1.0/31`) as Open Shortest Path First version 2 (OSPFv2) `point-to-point`. Both routers passed `2-Way` and then froze in **`ExStart`**. In this lab you capture the repeating Database Description (DD) packets and find why both ends are stuck. Then you fix the underlying Interface Maximum Transmission Unit (MTU) on `r1` and verify end-to-end loopback reachability across the whole Area 0 topology.
<!-- /only -->

<!-- only: srl -->
| Node | Platform | Loopback (Router ID) | Direct Point-to-Point (P2P) Interface | Current IP MTU |
<!-- /only -->
<!-- only: frr -->
| Node | Platform | Loopback (Router ID) | Direct Point-to-Point (P2P) Interface | Current MTU |
<!-- /only -->
|------|----------|----------------------|----------------------|----------------|
<!-- only: srl -->
| `r1` | Nokia SR Linux | `10.255.0.1/32` (`system0`) | `e1-2` `10.0.1.0/31` → r2 | `1400` |
| `r2` | FRRouting (FRR) | `10.255.0.2/32` (`lo`) | `eth2` `10.0.1.1/31` → r1 | `1500` |

```play
say: In the last lesson the direct link between r1 and r2 became point-to-point, passed two-way at once, and then
  froze in exchange start (ExStart). This lesson finds out why. It explains the Database Description packet, how
  two neighbors agree who leads the database exchange, and the MTU check that's holding them. Then we fix the real
  cause on the live lab and watch the adjacency finish.
focus:
- r1
- r2
show: "MTU mismatch loop in ExStart on r1–r2"
card: 0
```
<!-- /only -->
<!-- only: frr -->
| `r1` | FRRouting (FRR) | `10.255.0.1/32` (`lo`) | `eth2` `10.0.1.0/31` → r2 | `1400` |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `eth2` `10.0.1.1/31` → r1 | `1500` |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
In `ospf-adjacencies-p2p` you configured `r1–r2` as `point-to-point` and watched both ends pass `2-Way`, only to stall in `ExStart`. For the full neighbor state machine, read `ospf-reading-adjacencies-and-network-types`. This lab explains the **DD packet**, **Leader/Follower negotiation**, and the **Interface MTU check**.
<!-- /only -->
<!-- only: frr -->
In `ospf-adjacencies-p2p-frr` you configured `r1–r2` as `point-to-point` and watched both ends pass `2-Way`, only to stall in `ExStart`. For the full neighbor state machine, read `ospf-reading-adjacencies-and-network-types`. This lab explains the **DD packet**, **Leader/Follower negotiation**, and the **Interface MTU check**.
<!-- /only -->

### Why OSPF checks MTU in ExStart

The MTU is the largest packet an interface can carry in one piece. When two neighbors disagree on it, the big packets of one are lost at the other.

Older OSPF (Request for Comments (RFC) 1583) had no MTU field in its Database Description packets, so routers could not compare MTUs while peering ([RFC 1583 Appendix A.3.3](https://www.rfc-editor.org/rfc/rfc1583.html#appendix-A.3.3) shows two zero bytes where the MTU now sits). With mismatched MTUs, RFC 2178 says, "large packets are prevented from being successfully transferred from one router to the other, impairing OSPF's flooding algorithm".

RFC 2178 (carried into **RFC 2328 §10.6**) added a 16-bit **Interface MTU** field to every DD packet (Type 2, Appendix A.3.3). The same packet carries a 32-bit `DD Sequence Number` and three control flags: `I` (Init), `M` (More) and `MS` (Master/Slave, renamed **Leader/Follower** in RFC 9454).

<!-- only: srl -->
```play
say: 'The MTU is the largest packet an interface can carry in one piece. When two neighbors disagree on
  it, the big packets from one are lost at the other. The original OSPF, RFC 1583, didn''t check it while
  peering. Two routers with mismatched MTUs reached Full happily, because the first packets they swap
  are small. They broke later, the first time the router with the bigger MTU sent a full-size Link State
  Update: the other side dropped it, the sender resent it every 5 seconds, and the databases never converged.
  So RFC 2178, carried into RFC 2328 §10.6, added an Interface MTU field to every Database Description
  packet.'
show: next
card: [0, ~, ~, 1, 2, 3]
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: OSPFv2 Database Description body, as sent in ExStart
note: "Layout from RFC 2328 Appendix A.3.3."
fields:
  - {name: Interface MTU, bits: 16, highlight: true, about: "Largest packet the sender's interface can carry without fragmenting"}
  - {name: DN, bits: 1, about: "Used in LSAs only (RFC 4576); no meaning in a DD packet"}
  - {name: O, bits: 1, about: "Opaque LSAs supported"}
  - {name: DC, bits: 1, about: "Demand circuits supported"}
  - {name: L, bits: 1, about: "Link-local signaling data follows"}
  - {name: "N/P", bits: 1, about: "N: NSSA-capable (Hello); P: translate to Type 5 (Type 7 LSA)"}
  - {name: MC, bits: 1, about: "Multicast extensions supported"}
  - {name: E, bits: 1, about: "External routing capable; 0 in a stub area or NSSA"}
  - {name: MT, bits: 1, about: "Multi-topology routing supported"}
  - {name: Reserved, short: Rsv, bits: 5, value: 0, about: "Unused, always zero"}
  - {name: I, bits: 1, value: 1, about: "Init: this is the first DD packet"}
  - {name: M, bits: 1, value: 1, about: "More: more DD packets follow"}
  - {name: MS, bits: 1, value: 1, about: "Master/Slave (Leader/Follower): 1 means the sender claims to lead the exchange"}
  - {name: DD Sequence Number, short: DD Seq, bits: 32, about: "Numbers each DD packet; the Leader chooses the start"}
  - {name: LSA Headers, bits: var, about: "20-byte headers listing the sender's LSAs (empty in ExStart)"}
```
<!-- /only -->

```show
title: "Before the MTU check: Full first, stuck later"
text: Two routers whose MTUs differ, before and after RFC 2178 added the MTU check.
simplifies: Not a run of this lab; generic routers A and B, and the whole bring-up drawn as one step.
stage:
  nodes:
    A: {at: [100, 120], label: "A · MTU 1500"}
    B: {at: [500, 120], label: "B · MTU 1400"}
  links: [A-B]
start:
  ports:
    A:B: {text: "Down", tone: muted}
    B:A: {text: "Down", tone: muted}
simulate:
  - caption: "RFC 1583: nothing checks the MTU. The Hellos and the first Database Description packets are small, so they pass, and A and B reach Full."
    send:
      - {from: A, to: B, label: "Hello · DD (small)", color: "#1c7ed6"}
      - {from: B, to: A, label: "Hello · DD (small)", color: "#1c7ed6", at: 0.4}
    ports: {A:B: {text: Full, tone: ok}, B:A: {text: Full, tone: ok}}
  - caption: "Later A sends a full-size 1500-byte Link State Update. B can take only 1400, so it drops it. A resends it every 5 seconds, and the databases never converge, while the neighbors still show Full."
    send:
      - {from: A, to: B, label: "LS Update · 1500 bytes", color: "#c92a2a", drop: "1500 > 1400"}
    ports: {A:B: {text: "Full · resending", tone: bad}, B:A: {text: "Full · LSDB stale", tone: bad}}
  - caption: "RFC 2178, now RFC 2328 §10.6: every DD packet carries the Interface MTU. B drops A's DD in ExStart, so the fault shows up at once, as a neighbor stuck in ExStart."
    send:
      - {from: A, to: B, label: "DD · MTU 1500", color: "#c92a2a", drop: "1500 > 1400"}
    ports: {A:B: {text: ExStart, tone: warn}, B:A: {text: ExStart, tone: warn}}
```
<!-- only: srl -->

```figure
type: header
title: OSPFv2 Database Description body, as sent in ExStart
note: "Layout from RFC 2328 Appendix A.3.3."
fields:
  - {name: Interface MTU, bits: 16, highlight: true, about: "Largest packet the sender's interface can carry without fragmenting"}
  - {name: DN, bits: 1, about: "Used in LSAs only (RFC 4576); no meaning in a DD packet"}
  - {name: O, bits: 1, about: "Opaque LSAs supported"}
  - {name: DC, bits: 1, about: "Demand circuits supported"}
  - {name: L, bits: 1, about: "Link-local signaling data follows"}
  - {name: "N/P", bits: 1, about: "N: NSSA-capable (Hello); P: translate to Type 5 (Type 7 LSA)"}
  - {name: MC, bits: 1, about: "Multicast extensions supported"}
  - {name: E, bits: 1, about: "External routing capable; 0 in a stub area or NSSA"}
  - {name: MT, bits: 1, about: "Multi-topology routing supported"}
  - {name: Reserved, short: Rsv, bits: 5, value: 0, about: "Unused, always zero"}
  - {name: I, bits: 1, value: 1, about: "Init: this is the first DD packet"}
  - {name: M, bits: 1, value: 1, about: "More: more DD packets follow"}
  - {name: MS, bits: 1, value: 1, about: "Master/Slave (Leader/Follower): 1 means the sender claims to lead the exchange"}
  - {name: DD Sequence Number, short: DD Seq, bits: 32, about: "Numbers each DD packet; the Leader chooses the start"}
  - {name: LSA Headers, bits: var, about: "20-byte headers listing the sender's LSAs (empty in ExStart)"}
```

```play
say: 'Here''s that Database Description packet. After the common header: the 16-bit Interface MTU, the options,
  and three control flags. I for Init, M for More, and MS, which marks the Leader, the role once called master.
  Then a 32-bit sequence number, and the headers of the LSAs being described.'
zoom: prev
mark:
- null
- [Interface MTU, a, O, b, L, c, d, E, e, I, M, f]
- [I, M, f]
- - DD Sequence Number
  - DD Seq
  - LSA Headers
wait: 2
```
<!-- /only -->

**Why refuse the neighbor instead of just logging a warning?** RFC 2178 explains that the harm isn't limited to OSPF. The same mismatch can create "black holes" for users' traffic, because large packets can't get through. A router that receives a DD packet advertising an MTU larger than it can receive drops it, which keeps the adjacency from forming and tells both flooding and user traffic to avoid the link ([RFC 2178 Appendix G.9](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.9)).

### How `ExStart` and `Exchange` work step by step

When two neighbors enter `ExStart`, both send empty DD packets with `I=1, M=1, MS=1`, an initial sequence number, and their local Interface MTU. Two rules govern whether they advance to `Exchange`:

<!-- only: srl -->
1. **Asymmetric MTU rejection:** If an incoming DD packet advertises an Interface MTU **larger** than the receiving interface can accept, the router drops the packet (RFC 2328 §10.6). SR Linux also counts it in `Bad MTUs`. A smaller-or-equal MTU is accepted. The adjacency therefore never reaches `Full`.
<!-- /only -->
<!-- only: frr -->
1. **Asymmetric MTU rejection:** If an incoming DD packet advertises an Interface MTU **larger** than the receiving interface can accept, the router drops the packet (RFC 2328 §10.6). A smaller-or-equal MTU is accepted. The adjacency therefore never reaches `Full`.
   - Some implementations count these drops (a `Bad MTUs` counter on some vendors).
   - FRR keeps no counter; `ospfd` only writes a warning, Packet[DD]: Neighbor ... MTU ... is larger than ..., to its log (ospfd/ospf_packet.c), so unless FRR logging is on, the packet capture is your proof.
<!-- /only -->
2. **Leader/Follower election:** The router with the **higher Router ID** becomes **Leader** and controls the `DD Sequence Number`. The Follower must accept the Leader's sequence number and reply with `I=0, MS=0` before either side enters `Exchange`.

Once in `Exchange`, the Leader sends DD packets carrying Link-State Advertisement (LSA) headers from its Link-State Database (LSDB). It increments the sequence number by `1` on each poll. The Follower acknowledges each packet by echoing that sequence number and attaching its own LSA headers.

Only the Leader runs a retransmission timer. If no echo arrives within **`RxmtInterval` (`5 s` by default in FRR, which is also the RFC 2328 Appendix C sample value for a Local Area Network, or LAN)**, it resends its last DD packet. The Follower simply repeats its last reply when it sees a duplicate (RFC 2328 §10.8). In `ExStart`, before the roles are settled, both routers believe they lead, so both retransmit. That is the 5-second rhythm you'll see in the capture.

After both clear `M=0`, any missing or newer LSAs are fetched with Link State Request and Link State Update (LSU) packets in `Loading`, until both reach `Full`.

<!-- only: srl -->
```play
say: 'When two neighbors enter exchange start, both send an empty Database Description packet with all three
  flags set, a starting sequence number, and their own interface MTU. Two rules decide whether they move
  on. One: if an incoming packet advertises an MTU larger than the receiving interface can take, the router
  drops it without a word and counts a bad MTU. A smaller or equal MTU is fine. Two: the higher Router
  ID becomes Leader and owns the sequence number. The Follower must take the Leader''s number and reply
  with I and MS cleared before either side enters Exchange.'
show: next
view: card
card: [0, ~, 1, 2, 3, 4]
```
<!-- /only -->
<!-- only: frr -->
```show
title: The two ExStart rules, on r1–r2
text: Each router checks the MTU in every incoming DD packet, and the two Router IDs pick the Leader.
simplifies: Only the two checks that decide ExStart; the sequence numbers are left out.
tables:
  "MTU check on an incoming DD packet":
    columns: [receiver, its MTU, DD says, result]
    rows: []
  "Who leads the exchange":
    columns: [router, Router ID, role, job]
    rows: []
simulate:
  - caption: "r1 (ip-mtu 1400) gets r2's DD saying 1500: larger than it can take, so r1 drops it. FRR keeps no counter and logs nothing at the default level."
    tables: {"MTU check on an incoming DD packet": {set: [[r1, "1400", "1500", "dropped, silently (FRR keeps no counter)"]]}}
  - caption: "r2 (MTU 1500) gets r1's DD saying 1400: smaller is fine, so r2 accepts it."
    tables: {"MTU check on an incoming DD packet": {set: [[r2, "1500", "1400", accepted]]}}
  - caption: "10.255.0.2 is the higher Router ID, so r2 is the Leader and owns the sequence number."
    tables: {"Who leads the exchange": {set: [[r2, 10.255.0.2, Leader, sets the DD sequence number]]}}
  - caption: "r1 must follow: take r2's number and reply with I and MS cleared. Until it does, neither side enters Exchange."
    tables: {"Who leads the exchange": {set: [[r1, 10.255.0.1, Follower, "echoes it, I and MS cleared"]]}}
```
<!-- /only -->

<!-- only: srl -->
```show
title: The two ExStart rules, on r1–r2
text: Each router checks the MTU in every incoming DD packet, and the two Router IDs pick the Leader.
simplifies: Only the two checks that decide ExStart; the sequence numbers are left out.
tables:
  "MTU check on an incoming DD packet":
    columns: [receiver, its MTU, DD says, result]
    rows: []
  "Who leads the exchange":
    columns: [router, Router ID, role, job]
    rows: []
simulate:
  - caption: "r1 (ip-mtu 1400) gets r2's DD saying 1500: larger than it can take, so r1 drops it and counts a Bad MTU."
    tables: {"MTU check on an incoming DD packet": {set: [[r1, "1400", "1500", "dropped · Bad MTUs +1"]]}}
  - caption: "r2 (MTU 1500) gets r1's DD saying 1400: smaller is fine, so r2 accepts it."
    tables: {"MTU check on an incoming DD packet": {set: [[r2, "1500", "1400", accepted]]}}
  - caption: "10.255.0.2 is the higher Router ID, so r2 is the Leader and owns the sequence number."
    tables: {"Who leads the exchange": {set: [[r2, 10.255.0.2, Leader, sets the DD sequence number]]}}
  - caption: "r1 must follow: take r2's number and reply with I and MS cleared. Until it does, neither side enters Exchange."
    tables: {"Who leads the exchange": {set: [[r1, 10.255.0.1, Follower, "echoes it, I and MS cleared"]]}}
```
<!-- /only -->
<!-- only: frr -->
```mermaid
sequenceDiagram
  participant A as Router A (RID 10.0.0.1, MTU 1400)
  participant B as Router B (RID 10.0.0.2, MTU 1500)
  B->>A: DD (I=1, M=1, MS=1, MTU 1500)
  Note over A: 1500 > 1400 -> drop!
  A->>B: DD (I=1, M=1, MS=1, MTU 1400)
  Note over B: 1400 <= 1500 OK, but B is Leader (waits for I=0, MS=0)
  Note over A,B: Both retransmit every 5 s (RxmtInterval) in ExStart
```
<!-- /only -->

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant A as Router A (RID 10.0.0.1, MTU 1400)
  participant B as Router B (RID 10.0.0.2, MTU 1500)
  B->>A: DD (I=1, M=1, MS=1, MTU 1500)
  Note over A: 1500 > 1400 -> drop! Bad MTUs++
  A->>B: DD (I=1, M=1, MS=1, MTU 1400)
  Note over B: 1400 <= 1500 OK, but B is Leader (waits for I=0, MS=0)
  Note over A,B: Both retransmit every 5 s (RxmtInterval) in ExStart
```
<!-- /only -->
<!-- only: frr -->
### Reading FRR's `ExStart` clues
<!-- /only -->

<!-- only: srl -->
```play
say: 'Here''s the trap, drawn as a sequence. Router B, MTU 1500, sends first. Router A, MTU 1400, drops it: 1500
  is too big. A''s packet, at 1400, is fine for B. But B has the higher Router ID, so B is the Leader and waits
  for A to follow. A never heard B, so it never follows. Only the Leader retransmits, every 5 seconds, but in exchange
  start both still believe they lead, so both resend, every 5 seconds, forever.'
zoom: prev
mark:
- null
- DD (I=1, M=1, MS=1, MTU 1500)
- 1500 > 1400 -> drop! Bad MTUs++
- DD (I=1, M=1, MS=1, MTU 1400)
- 1400 <= 1500 OK, but B is Leader (waits for I=0, MS=0)
- 1500 > 1400 -> drop! Bad MTUs++
- Both retransmit every 5 s (RxmtInterval) in ExStart
wait: 2
```
<!-- /only -->
<!-- only: frr -->
FRR spreads the evidence over three commands, so read them together:
<!-- /only -->

<!-- only: srl -->
### Reading `show ... ospf neighbor detail` on SR Linux
<!-- /only -->
<!-- only: frr -->
- `show ip ospf neighbor` prints **`ExStart/-`** for the `eth2` neighbor, and its `Up Time` keeps growing while the state never changes. The Finite State Machine (FSM) is stuck, not flapping.
- `show ip ospf interface eth2` prints the MTU `ospfd` puts in its own DD packets (**`MTU 1400 bytes`** on `r1`, `1500` on `r2`). It also prints `MTU mismatch detection: enabled` (the check is on) and **`Adjacent neighbor count is 0`**: the neighbor is known but not adjacent.
- `show ip ospf neighbor 10.255.0.2 detail` prints **`Thread Database Description Retransmision on`** for the `eth2` neighbor: the 5-second DD retransmit timer is running because no reply ever arrives. (The typo `Retransmision` is FRR's own.)
<!-- /only -->

<!-- only: srl -->
In `show network-instance default protocols ospf neighbor detail`, `Neighbor State: exstart` shows the stuck Finite State Machine (FSM) state. A steadily rising **`Bad MTUs`** counter, going up every 5-second `RxmtInterval`, proves the router is dropping incoming DD packets whose advertised MTU exceeds its own `ip-mtu`. On FRR, `show ip ospf neighbor` shows `ExStart/-`, and `show ip ospf interface eth2` confirms the local `MTU 1500 bytes`.
<!-- /only -->
<!-- only: frr -->
The capture ties it together: the same `DD Flags [Init, More, Master]` packets repeat every 5 seconds from both ends.
<!-- /only -->

<details class="deeper"><summary>Going deeper: which MTU the field carries, and why vendors disagree about it</summary>

<!-- only: srl -->
The Interface MTU in a DD packet is the **IP MTU**: the largest IP packet, header included, that the
<!-- /only -->
<!-- only: frr -->
The Interface MTU in a DD packet is the **Internet Protocol (IP) MTU**: the largest IP packet, header included, that the
<!-- /only -->
interface can send without fragmenting (RFC 2328 Appendix A.3.3). On Ethernet the default is 1500
bytes of IP, which travels in a 1514-byte frame (plus 4 bytes of frame check sequence, and 4 more
per 802.1Q tag). On virtual links, which have no interface of their own, the field is 0.

Vendors name and count MTUs differently, which is the usual root cause of this fault in production:

<!-- only: frr -->
- **Linux and FRR** use the kernel interface MTU, which is already an IP-level value: `MTU 1500
  bytes` in `show ip ospf interface eth2`, and the value Task 1 changes with `ip link`.
<!-- /only -->
- **SR Linux** has a port `mtu` (the Layer 2 frame, header included) and a subinterface `ip-mtu`
<!-- only: srl -->
  (the IP packet). OSPF advertises the `ip-mtu`, the value Task 1 changes, unless the OSPF
  interface's own `mtu` is set lower (SR Linux Yet Another Next Generation (YANG) data model, OSPF interface `mtu`).
- **Linux and FRR** use the kernel interface MTU, which is already an IP-level value: `MTU 1500
  bytes` in `show ip ospf interface eth2`.
<!-- /only -->
<!-- only: frr -->
  (the IP packet); OSPF advertises the `ip-mtu`, unless the OSPF interface's own `mtu` is set lower.
<!-- /only -->
- **Junos** separates the media MTU of the physical interface, which includes the Layer 2 overhead,
  from the protocol MTU of each family. Juniper's table for one router family (`PTX`) lists, for Ethernet ports, a media MTU of
  1514 and an IPv4 MTU of 1500 (Juniper, "Media MTU"). Defaults vary by platform and release.

So "both sides set to 9000" can still mismatch by 14 bytes when one side means a frame and the other
an IP packet. Always compare the value OSPF actually advertises: the DD capture or the neighbor
detail output, not the configuration.

`ip ospf mtu-ignore` (FRR) and its equivalents tell the receiver to skip the comparison. The sender
still advertises its real MTU. RFC 2328 Appendix A.1 asks implementations to keep OSPF packets
within the interface MTU, so updates are split across several LS Update packets. But a single LSA
larger than the MTU (a Router-LSA with hundreds of links) still forces IP fragmentation, and those
fragments are exactly what a smaller-MTU neighbor drops.

</details>

<!-- only: srl -->
```play
say: 'On SR Linux, the neighbor detail view shows that trap directly: the state reads exstart, and a Bad
  MTUs counter climbs every 5 seconds, each one a dropped packet. On FRR, the neighbor stays ExStart/-.'
show: "MTU mismatch loop in ExStart on r1–r2"
card: [3, 4]
```

```show
title: Reading r1's neighbor detail while stuck in ExStart
text: "r1's view of r2 on the r1–r2 link before Task 1, read twice. The state is stuck and one counter keeps climbing."
simplifies: "The detail block trimmed to the lines the text reads (SR Linux prints about 20 per neighbor); the r1–r2 link only, not r1's three LAN neighbors."
scene: {type: terminal, host: "r1 (SR Linux 25.10.1)", prompt: "A:r1#", from: "ospf-adjacencies-mtu-exstart before Task 1, r1 (throwaway run, Dec 21)"}
simulate:
  - caption: "The short table first. r2 shows up twice: full across the LAN, and exstart on ethernet-1/2.0, the point-to-point link. Exstart is where the routers agree who leads the database swap."
    run:
      cmd: show network-instance default protocols ospf neighbor
      out: |
        | Interface-Name         Rtr Id            State        Pri   RetxQ    Time Before Dead |
        | ethernet-1/1.0         10.255.0.2        full         50    0        36               |
        | ethernet-1/2.0         10.255.0.2        exstart      1     0        38               |
      hl: {"exstart": bad, "full": ok}
  - caption: "Time Before Dead is fresh (38 s of 40): the Hellos are getting through. So the trouble is not the Hello checks but the step after them."
  - caption: "The detail for that neighbor. Neighbor State still reads exstart, and Bad MTUs is 12: twelve DD packets from r2 that r1 dropped because they claimed a bigger MTU than its own."
    run:
      cmd: show network-instance default protocols ospf neighbor detail
      out: |
        Neighbor Rtr Id : 10.255.0.2 Interface: ethernet-1/2.0
        Neighbor IP Addr : 10.0.1.1
        Neighbor State   : exstart
        Bad MTUs         : 12
      hl: {"exstart": bad, "Bad MTUs         : 12": bad}
  - caption: "r1's own IP MTU on that link: 1400. r2 advertises 1500, so every DD from r2 is too big for r1."
    run:
      cmd: info from state interface ethernet-1/2 subinterface 0 ip-mtu
      out: |
            ip-mtu 1400
      hl: {"1400": warn}
  - caption: "The same detail read 24 s later: still exstart, and Bad MTUs is up to 16. The counter climbs with every DD r2 resends, every 5 s."
    run:
      cmd: show network-instance default protocols ospf neighbor detail
      out: |
        Neighbor Rtr Id : 10.255.0.2 Interface: ethernet-1/2.0
        Neighbor State   : exstart
        Bad MTUs         : 16
      hl: {"exstart": bad, "Bad MTUs         : 16": bad}
```

<!-- /only -->
## Finding and fixing the MTU mismatch on r1–r2

<!-- only: srl -->
Right now `r1 ethernet-1/2.0` has `ip-mtu 1400`, while `r2 eth2` has IP MTU `1500`:
<!-- /only -->
<!-- only: frr -->
Right now the Linux interface `r1 eth2` has MTU `1400`, while `r2 eth2` has MTU `1500`. FRR's `ospfd` takes the Interface MTU straight from the kernel interface; there is no separate OSPF MTU knob:
<!-- /only -->

<!-- only: srl -->
1. `r1` (`1400`) receives `r2`'s DD packet advertising `Interface MTU: 1500`. Because `1500 > 1400`, `r1` drops it and increments `Bad MTUs`.
<!-- /only -->
<!-- only: frr -->
1. `r1` (`1400`) receives `r2`'s DD packet advertising `Interface MTU: 1500`. Because `1500 > 1400`, `r1` drops it.
<!-- /only -->
2. `r2` (`1500`) receives `r1`'s DD packet advertising `Interface MTU: 1400`. `1400 <= 1500` passes the MTU check!
3. Yet `r2` **still stays in `ExStart`** because `r2` has the higher Router ID (`10.255.0.2 > 10.255.0.1`). As **Leader**, `r2` waits for `r1` to echo its sequence number (`I=0, MS=0`). But `r1` keeps dropping `r2`'s packets, so it never replies. Both retransmit `I|M|MS` every 5 seconds, forever.

<!-- only: srl -->
```play
say: 'In this lab r1''s ethernet-1/2.0 has an IP MTU of 1400, while r2''s eth2 has 1500. r1 receives r2''s packet
  advertising 1500, which is too big, so r1 drops it and counts a bad MTU. r2 receives r1''s packet advertising
  1400. That passes. Yet r2 still stays in exchange start, because 10.255.0.2 is higher than 10.255.0.1: r2 is the
  Leader, and it''s waiting for r1 to echo its sequence number. r1 never does.'
focus:
- r1
- r2
show: "MTU mismatch loop in ExStart on r1–r2"
card: [0, 1, 2]
```

<!-- /only -->
Step through that loop, one DD packet at a time:

<!-- only: srl -->
```play
show: next
focus:
- r1
- r2
say: Five seconds later r2 resends the same packet, and r1 drops it again, so its Bad MTUs counter climbs. r1
  resends too, and the loop repeats until the MTUs match.
card: [3, 4]
```
<!-- /only -->
<!-- only: frr -->
```show
title: "MTU mismatch loop in ExStart on r1–r2"
text: "Live mode captures the repeating DB Description packets on r1:eth2 every 5 s before Task 1. Simulate steps through why neither side ever leaves ExStart."
live: {link: "r1:eth2", filter: "proto 89", match: "DB Description", label: "DD (ExStart)", color: "#c92a2a"}
start:
  ports:
    r1:eth2: {text: "MTU 1400", tone: warn}
    r2:eth2: {text: "MTU 1500", tone: info}
simulate:
  - caption: "r2 sends an empty DD packet with I, M and MS set, advertising Interface MTU 1500. r1's eth2 has a kernel MTU of only 1400, so r1 drops the packet."
    send:
      - {from: r2, to: r1, label: "DD (I|M|MS, MTU 1500)", color: "#c92a2a", drop: "MTU 1500 > 1400", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: I|M|MS, MTU: 1500, LSA headers: 0}, tag: [Flags, MTU]}
    ports: {r1:eth2: {text: "drops DD", tone: bad}}
  - caption: "r1 sends its own DD packet with MTU 1400. 1400 fits within r2's 1500, so r2 accepts it. But r2 has the higher Router ID (10.255.0.2), so r2 is Leader and waits for r1 to answer as Follower, with I=0 and MS=0, echoing r2's sequence number."
    send:
      - {from: r1, to: r2, label: "DD (I|M|MS, MTU 1400)", color: "#1c7ed6", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: I|M|MS, MTU: 1400, LSA headers: 0}, tag: [Flags, MTU]}
    ports: {r2:eth2: {text: "Leader · waiting", tone: warn}}
  - caption: "No answer arrives within the 5-second RxmtInterval, so r2 retransmits the same DD packet. r1 drops it again for the same reason. FRR shows this timer as Thread Database Description Retransmision on."
    send:
      - {from: r2, to: r1, label: "DD retransmit (MTU 1500)", color: "#c92a2a", drop: "MTU 1500 > 1400", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: I|M|MS, MTU: 1500, LSA headers: 0}, tag: [Flags, MTU]}
    ports: {r2:eth2: {text: "DD rexmit on", tone: warn}}
  - caption: "r1 retransmits too. r1 never hears from the Leader, so it can never reply as Follower, and r2 never gets that reply. Both stay in ExStart, every 5 seconds, until the MTUs match."
    send:
      - {from: r1, to: r2, label: "DD retransmit (MTU 1400)", color: "#1c7ed6", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: I|M|MS, MTU: 1400, LSA headers: 0}, tag: [Flags, MTU]}
```
<!-- /only -->

<!-- only: srl -->
```show
title: "MTU mismatch loop in ExStart on r1–r2"
text: "Live mode captures the repeating DB Description packets on r1:e1-2 every 5 s before Task 1. Simulate steps through why neither side ever leaves ExStart."
live: {link: "r1:e1-2", filter: "proto 89", match: "DB Description", label: "DD (ExStart)", color: "#c92a2a"}
start:
  ports:
    r1:e1-2: {text: "ip-mtu 1400", tone: warn}
    r2:eth2: {text: "MTU 1500", tone: info}
simulate:
  - caption: "r2 sends an empty DD packet with I, M and MS set, advertising Interface MTU 1500. r1's e1-2 can only take 1400, so r1 drops the packet and adds one to its Bad MTUs counter."
    send:
      - {from: r2, to: r1, label: "DD (I|M|MS, MTU 1500)", color: "#c92a2a", drop: "MTU 1500 > 1400", bad: [MTU], pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: I|M|MS, MTU: 1500, LSA headers: 0}, tag: [Flags, MTU]}
    ports: {r1:e1-2: {text: "Bad MTUs 1", tone: bad}}
  - caption: "r1 sends its own DD packet with MTU 1400. 1400 fits within r2's 1500, so r2 accepts it. But r2 has the higher Router ID (10.255.0.2), so r2 is Leader and waits for r1 to answer as Follower, with I=0 and MS=0, echoing r2's sequence number."
    send:
      - {from: r1, to: r2, label: "DD (I|M|MS, MTU 1400)", color: "#1c7ed6", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: I|M|MS, MTU: 1400, LSA headers: 0}, tag: [Flags, MTU]}
    ports: {r2:eth2: {text: "Leader · waiting", tone: warn}}
  - caption: "No answer arrives within the 5-second RxmtInterval, so r2 retransmits the same DD packet. r1 drops it again for the same reason, and the counter climbs."
    send:
      - {from: r2, to: r1, label: "DD retransmit (MTU 1500)", color: "#c92a2a", drop: "MTU 1500 > 1400", bad: [MTU], pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: I|M|MS, MTU: 1500, LSA headers: 0}, tag: [Flags, MTU]}
    ports: {r1:e1-2: {text: "Bad MTUs 2", tone: bad}}
  - caption: "r1 retransmits too. r1 never hears from the Leader, so it can never reply as Follower, and r2 never gets that reply. Both stay in ExStart, every 5 seconds, until the MTUs match."
    send:
      - {from: r1, to: r2, label: "DD retransmit (MTU 1400)", color: "#1c7ed6", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: I|M|MS, MTU: 1400, LSA headers: 0}, tag: [Flags, MTU]}
```
<!-- /only -->
<!-- only: frr -->
Confirm both clues before fixing the link. Open **Capture** on `r1:eth2` (**OSPF** preset) to see `MTU: 1500` vs `MTU: 1400` in the DD packets, repeating every 5 seconds. Then compare the MTU each end uses, and look at the stuck neighbor:
<!-- /only -->

<!-- only: srl -->
```show
title: The same DD every 5 s, read off the wire
text: "A real capture on r2's eth2 before Task 1. The Hellos pass both ways; only the Database Description (DD) packets from r2 die at r1."
simplifies: Eight packets from the first 12 s of the capture; the loop runs on the same way until Task 1.
scene:
  type: ladder
  from: "ospf-adjacencies-mtu-exstart, capture on r2 eth2 before Task 1 (throwaway run, Dec 21)"
  parties: [{r1: "r1 (ip-mtu 1400)"}, {r2: "r2 (MTU 1500)"}]
start: {mark: {r1: {text: "ExStart", tone: warn}, r2: {text: "ExStart", tone: warn}}}
simulate:
  - caption: "r1 sends an empty DD with I, M and MS set: \"I'd like to lead\". It carries r1's MTU, 1400, and sequence number 4. 1400 fits r2's 1500, so r2 takes it, but r2 has the higher Router ID and keeps the lead."
    send:
      - {from: r1, to: r2, label: "DD I|M|MS, MTU 1400, seq 4", time: "0 s", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: "I, M, MS", MTU: "1400", DD seq: "4"}, tag: [MTU]}
  - caption: "r2's Hello lists r1, so the Hellos are fine. 5 ms later r2, the Leader, sends its own DD: MTU 1500, sequence 1155178666. 1500 is more than r1's 1400, so r1 drops it and adds one to Bad MTUs."
    send:
      - {from: r2, to: r1, label: "Hello, I hear 10.255.0.1", time: "+1.227 s", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Hello/Dead: 10/40 s, Neighbors: 10.255.0.1}, tag: [Neighbors]}
      - {from: r2, to: r1, label: "DD I|M|MS, MTU 1500", time: "+1.232 s", drop: "too big", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: "I, M, MS", MTU: "1500", DD seq: "1155178666"}, tag: [MTU]}
    mark: {r1: {text: "Bad MTUs +1", tone: bad}}
  - caption: "r1's Hello lists r2 too. Both see each other, which is why both stay past two-way and keep trying to swap databases."
    send:
      - {from: r1, to: r2, label: "Hello", time: "+1.463 s", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Hello/Dead: 10/40 s, Neighbors: 10.255.0.2}, tag: [Neighbors]}
  - caption: "No reply comes, so each resends the very same packet: r1 still with sequence 4, r2 still with 1155178666. r1 drops r2's again."
    send:
      - {from: r1, to: r2, label: "DD again, seq 4", time: "+4.849 s", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: "I, M, MS", MTU: "1400", DD seq: "4"}, tag: [DD seq]}
      - {from: r2, to: r1, label: "DD again, MTU 1500", time: "+6.233 s", drop: "too big", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: "I, M, MS", MTU: "1500", DD seq: "1155178666"}, tag: [DD seq]}
  - caption: "And again, 5 s later. r2's DD leaves every 5.00 s, its retransmit interval. Nothing changes until one MTU does."
    send:
      - {from: r1, to: r2, label: "DD, seq 4", time: "+9.450 s", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: "I, M, MS", MTU: "1400", DD seq: "4"}, tag: [DD seq]}
      - {from: r2, to: r1, label: "DD again, MTU 1500", time: "+11.233 s", drop: "too big", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: "I, M, MS", MTU: "1500", DD seq: "1155178666"}, tag: [DD seq]}
    mark: {r1: {text: "still ExStart", tone: bad}, r2: {text: "still ExStart", tone: bad}}
```

Confirm both clues before fixing the link. Open **Capture** on `r1:e1-2` (**OSPF** preset) to see `Interface MTU: 1500` vs `Interface MTU: 1400` repeating every 5 seconds. Then check `Bad MTUs` on `r1`:

```play
say: 'Now the evidence on the live lab. On r1, the neighbor detail for r2 on ethernet-1/2.0 shows the state, exstart,
  and the Bad MTUs counter. It grows by one every 5 seconds. The second command shows the interface''s ip-mtu: 1400.'
focus:
- r1
run: next
highlight:
- exstart
- Bad MTUs
- '1400'
wait: 6
```

```on:r1
show network-instance default protocols ospf neighbor detail
info from state interface ethernet-1/2 subinterface 0 ip-mtu
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip ospf interface eth2
show ip ospf neighbor
show ip ospf neighbor 10.255.0.2 detail
```
<!-- /only -->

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

<!-- only: srl -->
```text
Neighbor Rtr Id : 10.255.0.2 Interface: ethernet-1/2.0
Neighbor State   : exstart
Bad MTUs         : 11
```
<!-- /only -->
<!-- only: frr -->
```text
    10.0.1.0 > 224.0.0.5: OSPFv2, Database Description, length 32
	Options [External], DD Flags [Init, More, Master], MTU: 1400, Sequence: 0x510bdb67
    10.0.1.1 > 224.0.0.5: OSPFv2, Database Description, length 32
	Options [External], DD Flags [Init, More, Master], MTU: 1500, Sequence: 0x58fd4e23
```

The `eth2` entry of `show ip ospf neighbor 10.255.0.2 detail` on `r1` (the first entry is the same neighbor on `eth1`) shows the stuck state and the running DD retransmit timer:

```text
 Neighbor 10.255.0.2, interface address 10.0.1.1
    In the area 0.0.0.0 via interface eth2 local interface IP 10.0.1.0
    Neighbor priority is 1, State is ExStart/-, Role is DROther,    2 state changes
    0 LSA retransmissions
    Most recent state change statistics:
      Progressive change 52.750s ago
    No designated router on this network
    No backup designated router on this network
    Options 2 *|-|-|-|-|-|E|-
    Dead timer due in 37.253s
    Database Summary List 0
    Link State Request List 0
    Link State Retransmission List 0
    Thread Inactivity Timer on
    Thread Database Description Retransmision on
```
<!-- /only -->

**Predict.** When you raise `r1`'s MTU to `1500`, will the stuck adjacency simply carry on from `ExStart`, or start over? And roughly how long will it take from there to `Full`?

<!-- only: srl -->
```play
say: When we raise r1's MTU to 1500, will the stuck adjacency carry on from exchange start, or start over? And
  how long will it take to reach Full? Pause and decide.
show: Fixing the MTU lets ExStart finish
card: 0
think: 4
wait: 1
```
<!-- /only -->
<!-- only: frr -->
**Task 1.** In `r1`'s Linux shell, fix the actual interface MTU on `eth2` to `1500` so both ends of `r1–r2` match (do not mask the problem with `mtu-ignore`):
<!-- /only -->

<!-- only: srl -->
**Task 1.** Fix the actual IP MTU on `r1` (`ethernet-1/2.0`) to `1500` so both ends of `r1–r2` match (do not mask the problem with `mtu-ignore`):
<!-- /only -->
<!-- only: frr -->
```sh on:r1
ip link set eth2 mtu 1500
```
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / interface ethernet-1/2 subinterface 0 ip-mtu 1500
commit now
```
<!-- /only -->
<!-- only: frr -->
Verify that `r1–r2` reaches `Full/-` and run **Ping all loopbacks from r1** in the **Tests** panel:
<!-- /only -->

<!-- only: srl -->
```play
solve: 1
focus:
- r1
say: 'Task 1. We fix the real problem: r1''s ethernet-1/2.0 gets an IP MTU of 1500, the same as r2. Not
  mtu-ignore, which would only silence the check. The solution is being committed on r1 now.'
zoom: prev
wait: 10
```

Verify that `r1–r2` reaches `full` / `Full/-` and run **Ping all loopbacks from r1** in the **Tests** panel:

```play
say: On r1, the neighbor table shows r2 on ethernet-1/2.0 full again. The route table below lists the three loopbacks
  OSPF installed, with owner ospfv2. And in the Tests panel, Ping all loopbacks from r1 reaches r2, r3 and r4.
focus:
- r1
run: next
highlight:
- full
mark:
- ethernet-1/2.0         10.255.0.2        full
- ospfv2
- ['# Tests: Ping all loopbacks from r1', 0% packet loss]
test: Ping all loopbacks from r1
wait: 6
```

```on:r1
show network-instance default protocols ospf neighbor
show network-instance default route-table ipv4-unicast summary
```

```play
say: On r2, r1 at 10.0.1.0 is Full/-, the dash because a point-to-point link has no DR or BDR.
focus:
- r2
run: next
highlight:
- Full/-
check: true
wait: 4
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip ospf neighbor
show ip route ospf
```
<!-- /only -->

```on:r2
show ip ospf neighbor
```

### What happened

<!-- only: srl -->
Raising `ip-mtu` to `1500` took effect at once. In this lab SR Linux restarted the neighbor on `ethernet-1/2.0` when the MTU changed: right after the commit, `r1` lists `r2` there as `init`. Within a few seconds the pair went back through `ExStart`. This time `r1` accepted `r2`'s `Interface MTU: 1500` DD packets and followed `r2` as Leader (`10.255.0.2 > 10.255.0.1`), and both routers reached `Full`.
<!-- /only -->
<!-- only: frr -->
Zebra, the FRR daemon that tracks the kernel's interfaces, told `ospfd` about the new MTU at once, and `ospfd` reset the interface. The `eth2` neighbor starts over from `Down` (its `Up Time` restarts near zero). This time `r1` accepted `r2`'s `MTU: 1500` DD packet and acknowledged `r2` as Leader (`10.255.0.2 > 10.255.0.1`). Both routers marched from `ExStart` to `Full` in about a second.
<!-- /only -->

<!-- only: srl -->
Fixing the real MTU beats adding `ip ospf mtu-ignore`, because `mtu-ignore` only silences the control-plane check. Large LS Updates, or 1500-byte data packets with Don't Fragment set, would still black-hole on the 1400-byte link.
<!-- /only -->
<!-- only: frr -->
Fixing the real MTU beats adding `ip ospf mtu-ignore` (with it, FRR's `MTU mismatch detection: enabled` line in `show ip ospf interface` turns off). `mtu-ignore` only silences the control-plane check. Large LS Updates, or 1500-byte data packets with Don't Fragment set, would still black-hole on the 1400-byte link.
<!-- /only -->

<details class="deeper"><summary>Going deeper: containerlab veth MTU and default link costs</summary>

<!-- only: srl -->
- **Containerlab veth MTU vs SR Linux `ip-mtu`:** Linux veth links created by containerlab default to MTU `9500` ([containerlab network docs](https://containerlab.dev/manual/network/)), whereas SR Linux 25.10 takes the default `ip-mtu` from /system/mtu/default-ip-mtu, which defaults to `1500`, so a new subinterface gets `ip-mtu 1500` (srl_nokia-mtu.yang). Without setting FRR interfaces to MTU `1500` at boot in `series.yaml`, every SR Linux ↔ FRR adjacency would immediately stall in `ExStart`.
- **Default link cost:** in `show ... ospf interface`, SR Linux shows `Oper Metric: 16` while FRR shows `Cost: 10`. We explain reference bandwidth and Shortest Path First (SPF) cost calculation in the `ospf-lsdb-spf` series.
<!-- /only -->
<!-- only: frr -->
- **Containerlab veth MTU:** Linux veth links created by containerlab default to MTU `9500` ([containerlab network docs](https://containerlab.dev/manual/network/)). This lab sets every router interface to `1500` at boot (the `exec:` lines in `series.yaml`) except `r1 eth2`, which it sets to `1400` on purpose. Any two OSPF routers whose interface MTUs differ stall in `ExStart` the same way.
- **Default link cost:** `show ip ospf interface` shows `Cost: 10` on every link; the `ospf-lsdb-spf-frr` series explains where that number comes from (reference bandwidth and interface bandwidth).
<!-- /only -->

</details>

<!-- only: srl -->
```play
say: 'What happened? Raising the MTU took effect at once. SR Linux restarted the neighbor when the MTU changed:
  right after the commit, r1 listed r2 in init. Within a few seconds the pair went back through exchange start.
  This time r1 accepted r2''s 1500-byte packets, followed r2 as Leader, and both reached Full.'
show: Fixing the MTU lets ExStart finish
card: [1, 2, 2, 3, 4]
```
<!-- /only -->
<!-- only: frr -->
> **Think about it:** If `r1` had Router ID `10.255.0.99` (higher than `r2`'s `10.255.0.2`) while still having MTU `1400` vs `1500`, what two states would `r1` and `r2` get stuck in instead of `ExStart` / `ExStart`?
<!-- /only -->

Step through the fix as it played out on `r1`–`r2`:

<!-- only: srl -->
```play
focus: []
say: Fixing the real MTU beats mtu-ignore, because mtu-ignore only hides the problem in the control plane. Large
  updates, or full size data packets that may not be fragmented, would still vanish on the 1400-byte link, just as
  they did before OSPF checked the MTU.
show: "Before the MTU check: Full first, stuck later"
card: 2
```
<!-- /only -->
<!-- only: frr -->
```show
title: Fixing the MTU lets ExStart finish
text: r1 eth2 goes from MTU 1400 to 1500; r2 eth2 is already 1500.
simplifies: The 5-second retransmissions and the database exchange are compressed into single steps.
start:
  ports:
    r1:eth2: {text: MTU 1400 · ExStart, tone: bad}
    r2:eth2: {text: MTU 1500 · ExStart, tone: bad}
simulate:
  - caption: "Before Task 1: r2's DD packets say MTU 1500, more than r1's 1400, so r1 drops them. r1's DD packets (1400) are accepted by r2, but r2, as Leader, keeps waiting for r1 to echo its sequence number."
    send:
      - {from: r2, to: r1, label: "DD · I/M/MS · MTU 1500", color: "#c92a2a", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: I|M|MS, MTU: 1500, LSA headers: 0}, tag: [Flags, MTU], drop: "1500 > 1400"}
      - {from: r1, to: r2, label: "DD · I/M/MS · MTU 1400", color: "#1c7ed6", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: I|M|MS, MTU: 1400, LSA headers: 0}, tag: [Flags, MTU], at: 0.4}
  - caption: ip link set eth2 mtu 1500 on r1. Zebra tells ospfd, which resets the interface, so the eth2 neighbor starts again from Down.
    ports: {r1:eth2: {text: MTU 1500 · Down, tone: warn}}
  - caption: Hellos bring them back to 2-Way and ExStart. Now r1 accepts r2's DD with MTU 1500, and since 10.255.0.2 is higher, r2 leads and r1 echoes its sequence number.
    send:
      - {from: r2, to: r1, label: "DD · I/M/MS · MTU 1500", color: "#1c7ed6", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: I|M|MS, MTU: 1500, LSA headers: 0}, tag: [Flags, MTU]}
      - {from: r1, to: r2, label: "DD · echo seq · headers", color: "#2b8a3e", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: "M (I=0, MS=0)", MTU: 1500, DD seq: echoes r2's, LSA headers: several}, tag: [Flags, DD seq], at: 0.4}
    ports: {r1:eth2: {text: Follower, tone: info}, r2:eth2: {text: Leader, tone: info}}
  - caption: They trade LSA headers, request and send whatever is missing, and reach Full/- in about a second.
    send:
      - {from: r2, to: r1, label: "DD · headers", color: "#2b8a3e", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: M|MS, MTU: 1500, LSA headers: several}, tag: [Flags, LSA headers]}
      - {from: r1, to: r2, label: LS Request, pdu: {proto: OSPF LS Request, Router ID: 10.255.0.1, Wants: Router-LSA 10.255.0.2}, tag: [Wants], color: "#e8590c", at: 0.4}
      - {from: r2, to: r1, label: LS Update, pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2}, tag: [LSA], color: "#2b8a3e", at: 0.8}
    ports: {r1:eth2: {text: Full/-, tone: ok}, r2:eth2: {text: Full/-, tone: ok}}
```
<!-- /only -->

<!-- only: srl -->
```show
title: Fixing the MTU lets ExStart finish
text: r1 ethernet-1/2.0 goes from ip-mtu 1400 to 1500; r2 eth2 is already 1500.
simplifies: The 5-second retransmissions and the database exchange are compressed into single steps.
start:
  ports:
    r1:e1-2: {text: ip-mtu 1400 · ExStart, tone: bad}
    r2:eth2: {text: MTU 1500 · ExStart, tone: bad}
simulate:
  - caption: "Before Task 1: r2's DD packets say MTU 1500, more than r1's 1400, so r1 drops them. r1's DD packets (1400) are accepted by r2, but r2, as Leader, keeps waiting for r1 to echo its sequence number."
    send:
      - {from: r2, to: r1, label: "DD · I/M/MS · MTU 1500", color: "#c92a2a", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: I|M|MS, MTU: 1500, LSA headers: 0}, tag: [Flags, MTU], bad: [MTU], drop: "1500 > 1400"}
      - {from: r1, to: r2, label: "DD · I/M/MS · MTU 1400", color: "#1c7ed6", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: I|M|MS, MTU: 1400, LSA headers: 0}, tag: [Flags, MTU], at: 0.4}
  - caption: "Task 1 commits ip-mtu 1500 on r1. SR Linux restarts the neighbor on ethernet-1/2.0: right after the commit, r1 lists r2 there as init."
    ports: {r1:e1-2: {text: ip-mtu 1500 · init, tone: warn}}
  - caption: Within a few seconds they are back in ExStart. Now r1 accepts r2's DD with MTU 1500, and since 10.255.0.2 is higher, r2 leads and r1 echoes its sequence number.
    send:
      - {from: r2, to: r1, label: "DD · I/M/MS · MTU 1500", color: "#1c7ed6", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: I|M|MS, MTU: 1500, DD seq: 86187858, LSA headers: 0}, tag: [Flags, MTU]}
      - {from: r1, to: r2, label: "DD · echo seq · headers", color: "#2b8a3e", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: none, MTU: 1500, DD seq: 86187858, LSA headers: 5}, tag: [Flags, DD seq], new: [DD seq], at: 0.4}
    ports: {r1:e1-2: {text: Follower, tone: info}, r2:eth2: {text: Leader, tone: info}}
  - caption: r2 answers with the next sequence number, floods its Router-LSA, r1 acknowledges it, and they reach Full.
    send:
      - {from: r2, to: r1, label: "DD · next seq", color: "#2b8a3e", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: MS, MTU: 1500, DD seq: 86187859, LSA headers: 0}, tag: [Flags, DD seq]}
      - {from: r2, to: r1, label: LS Update, pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2, Seq: "0x8000000c"}, tag: [LSA], color: "#2b8a3e", at: 0.4}
      - {from: r1, to: r2, label: LS Ack, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.1, LSA: Router-LSA 10.255.0.2, Seq: "0x8000000c"}, tag: [LSA], color: "#e8590c", at: 0.8}
    ports: {r1:e1-2: {text: full, tone: ok}, r2:eth2: {text: Full/-, tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "`r1 eth2`'s MTU is 1400 and `r2 eth2`'s is 1500. Which router drops the other's Database Description (DD) packets?"
choices:
  - text: "`r1` drops `r2`'s packets"
    correct: true
    why: "A router rejects a DD packet whose Interface MTU is larger than its own interface can receive. `r2` advertises 1500, more than `r1`'s 1400, so `r1` drops it."
  - text: "`r2` drops `r1`'s packets"
    why: "A smaller advertised MTU is fine: `r2` can receive anything up to 1500 bytes, so it accepts `r1`'s 1400."
  - text: "Both drop each other's packets"
    why: "The check is one-sided: only an MTU bigger than the receiver's own is rejected, so only `r1` drops packets."
  - text: "Neither: OSPF compares MTU in Hellos"
    why: "Hellos carry no MTU. The Interface MTU field is in the DD packets of `ExStart`, which is why the neighbors stall there and not earlier."
```
<!-- /only -->

<!-- only: srl -->
> **Think about it:** If `r1` had Router ID `10.255.0.99` (higher than `r2`'s `10.255.0.2`) while still having MTU `1400` vs 1500, what two states would `r1` and `r2` get stuck in instead of `ExStart` / `ExStart`?
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why fix the MTU on `r1` instead of adding `ip ospf mtu-ignore`?"
choices:
  - text: "FRR doesn't support `mtu-ignore`"
    why: "FRR has `ip ospf mtu-ignore`. The trouble is what it hides, not whether it exists."
  - text: "`mtu-ignore` hides the check, but packets over 1400 bytes would still be lost on the link"
    correct: true
    why: "The adjacency would reach `Full`, but large Link State Updates and full-size data packets with Don't Fragment set would still be dropped at `r1`'s 1400-byte interface."
  - text: "The check is cosmetic, so either fix is as good"
    why: "The check exists because mismatched MTUs really lose large packets: routers that skipped it reached `Full` and then dropped big updates."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "`r1`'s `ip-mtu` is 1400 and `r2`'s interface MTU is 1500. Which router drops the other's Database Description (DD) packets?"
choices:
  - text: "`r1` drops `r2`'s packets"
    correct: true
    why: "A router rejects a DD packet whose Interface MTU is larger than its own interface can receive. `r2` advertises 1500, more than `r1`'s 1400, so `r1` drops it and counts a Bad MTU."
  - text: "`r2` drops `r1`'s packets"
    why: "A smaller advertised MTU is fine: `r2` can receive anything up to 1500 bytes, so it accepts `r1`'s 1400."
  - text: "Both drop each other's packets"
    why: "The check is one-sided: only an MTU bigger than the receiver's own is rejected, so only `r1` drops packets."
  - text: "Neither: OSPF compares MTU in Hellos"
    why: "Hellos carry no MTU. The Interface MTU field is in the DD packets of `ExStart`, which is why the neighbors stall there and not earlier."
```

```quiz
question: "Why fix the MTU on `r1` instead of adding `ip ospf mtu-ignore`?"
choices:
  - text: "FRR doesn't support `mtu-ignore`"
    why: "FRR has `ip ospf mtu-ignore`. The trouble is what it hides, not whether it exists."
  - text: "`mtu-ignore` hides the check, but packets over 1400 bytes would still be lost on the link"
    correct: true
    why: "The adjacency would reach `Full`, but large Link State Updates and full-size data packets with Don't Fragment set would still be dropped at `r1`'s 1400-byte interface."
  - text: "The check is cosmetic, so either fix is as good"
    why: "The check exists because mismatched MTUs really lose large packets: RFC 1583 routers skipped it, reached `Full`, and then dropped big updates."
```

```quiz
question: "Once the MTUs match, which router leads the DD exchange on `r1`–`r2`?"
choices:
  - text: "`r1`, the SR Linux router"
    why: "The vendor makes no difference: the router with the higher Router ID leads."
  - text: "`r2`, because its Router ID is higher"
    correct: true
    why: "`10.255.0.2` is higher than `10.255.0.1`, so `r2` leads and picks the DD sequence numbers; `r1` follows."
  - text: "Whichever router has the larger MTU"
    why: "MTU only decides whether a DD packet is accepted. The leader is chosen by Router ID."
  - text: "The DR"
    why: "A point-to-point link has no DR. Even on a LAN, the leader is chosen for each adjacency by Router ID, not by DR role."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Once the MTUs match, which router leads the DD exchange on `r1`–`r2`?"
choices:
  - text: "`r1`, because its MTU changed last"
    why: "Changing the MTU only reset the adjacency. The router with the higher Router ID leads."
  - text: "`r2`, because its Router ID is higher"
    correct: true
    why: "`10.255.0.2` is higher than `10.255.0.1`, so `r2` leads and picks the DD sequence numbers; `r1` follows."
  - text: "Whichever router has the larger MTU"
    why: "MTU only decides whether a DD packet is accepted. The leader is chosen by Router ID."
  - text: "The DR"
    why: "A point-to-point link has no DR. Even on a LAN, the leader is chosen for each adjacency by Router ID, not by DR role."
```
<!-- /only -->

## Summary

- The Maximum Transmission Unit (MTU) is the largest packet an interface can carry in one piece. OSPF sends it in
  Database Description (DD) packets, not in Hellos, so a mismatch shows up only in ExStart.
- A router drops a DD packet that advertises a larger MTU than it can receive, and accepts a smaller or equal one.
  Only one side rejects packets.
- Both sides get stuck all the same. The Leader waits for an answer that the other router never sends, because that
  router dropped the question.
- In ExStart both routers believe they lead, so both resend their DD packets every 5 seconds.
- The check protects more than OSPF. On a mismatched link, large updates and users' large packets would be lost while
  the neighbors looked healthy.
- Telling OSPF to ignore the MTU only silences the check. The packets are still too big for the link.
<!-- only: srl -->
- You read 1400 on r1 and 1500 on r2, watched r1's count of bad MTUs rise, and raised r1 to 1500. The pair then reached
<!-- /only -->
<!-- only: frr -->
- You read 1400 on r1 and 1500 on r2, saw both values in the DD packets, and raised r1 to 1500. The pair then reached
<!-- /only -->
  Full.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
<!-- only: srl -->
| Interface MTU | The largest IP packet, header included, that an interface can send without fragmenting | Reading show ... ospf neighbor detail on SR Linux |
<!-- /only -->
<!-- only: frr -->
| Interface MTU | The largest IP packet, header included, that an interface can send without fragmenting | Reading FRR's ExStart clues |
<!-- /only -->
| Database Description (DD) packet | The packet that carries the MTU, a sequence number and the headers of a router's LSAs | Why OSPF checks MTU in ExStart |
| Init, More and Master/Slave flags | The three control flags: first packet, more to follow, and "I claim to lead" | Why OSPF checks MTU in ExStart |
| ExStart | The state in which neighbors check the MTU and settle who leads | How ExStart and Exchange work step by step |
| Leader | The router with the higher Router ID; it controls the sequence number | How ExStart and Exchange work step by step |
| Follower | The other router; it echoes the Leader's sequence number | How ExStart and Exchange work step by step |
| RxmtInterval | How long a router waits for an answer before it resends; 5 seconds by default | How ExStart and Exchange work step by step |
<!-- only: srl -->
| Bad MTUs | SR Linux's count of DD packets dropped because their MTU was too large | Reading show ... ospf neighbor detail on SR Linux |
| MTU ignore | A setting that tells the receiver to skip the comparison; it doesn't fix the link | Reading show ... ospf neighbor detail on SR Linux |
<!-- /only -->
<!-- only: frr -->
| MTU ignore | A setting that tells the receiver to skip the comparison; it doesn't fix the link | Reading FRR's ExStart clues |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-adjacencies-mtu-exstart
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-adjacencies-mtu-exstart-frr
```
<!-- /only -->

## Security lens

- Masking an MTU mismatch with `mtu-ignore` hides a broken data plane. It can be exploited to cause silent fragmentation drops, or to stall LSDB synchronization once an area grows large enough to send full-MTU LS Updates.
<!-- only: srl -->
- An attacker on a shared link can also flood bogus DD packets with oversized MTU fields to churn `Bad MTUs` counters and disrupt adjacency bring-up.
- Notice it: `show network-instance default protocols ospf neighbor detail` (SR Linux) shows rising `Bad MTUs`, and `show ip ospf neighbor` (FRR) stays stuck in `ExStart`.
<!-- /only -->
<!-- only: frr -->
- An attacker on a shared link can also flood bogus DD packets with oversized MTU fields to keep neighbors stuck in `ExStart` and disrupt adjacency bring-up.
- Notice it: `show ip ospf neighbor` stays stuck in `ExStart`, and a capture shows DD packets with different `MTU:` values from each end.
<!-- /only -->
- Stop it: authenticate OSPF packets and verify end-to-end Path MTU with `ping -M do -s 1472` rather than bypassing the RFC 2328 MTU check.
<!-- only: srl -->

```play
say: 'One last point. A rising Bad MTUs counter, or a neighbor stuck in exchange start, is the sign to look for.
  Verify the path MTU end to end, and authenticate OSPF, rather than switching the check off. That completes the
  series: Hellos must match, a LAN elects a DR and BDR, point-to-point links skip the election, and exchange start
  checks the MTU before any map is exchanged. Now reset the lab and try it yourself with the workbook.'
focus: []
show: "MTU mismatch loop in ExStart on r1–r2"
card: [~, 3]
```
<!-- /only -->

## Further consideration

1. Describe two concrete ways `ip ospf mtu-ignore` can later break either the OSPF control plane (as the LSDB grows) or the data plane (Path MTU Discovery, tunnels, Multiprotocol Label Switching (MPLS) labels).
2. Why does RFC 2328 §10.6 reject a DD packet only when the neighbor's MTU is *larger* than the local interface MTU, rather than requiring strict equality?

## Reference

- [RFC 2328 §10.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): Receiving Database Description packets and Interface MTU rejection
- [RFC 2328 Appendix A.3.3](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A): Database Description packet wire format
- [RFC 1583 Appendix A.3.3](https://www.rfc-editor.org/rfc/rfc1583.html#appendix-A.3.3): the DD packet of 1994 had no MTU field
- [RFC 2178 Appendix G.9](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.9): MTU added to Database Description packets (1997); why a mismatch blocks the adjacency instead of only being logged
- [RFC 2328 §10.8](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): only the Leader retransmits DD packets; Appendix C: the sample RxmtInterval
- [RFC 2328 Appendix A.1](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A): OSPF packet sizes and IP fragmentation
- [RFC 9454](https://www.rfc-editor.org/rfc/rfc9454.html): Update to OSPF terminology (Leader/Follower for Master/Slave)
<!-- only: srl -->
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux ip-mtu and OSPF neighbor detail
- [FRR ospfd/ospf_packet.c](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_packet.c), [ospf_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_vty.c) and [ospf_interface.c](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_interface.c): the `ospfd` DD MTU check and its warning, ip ospf mtu-ignore, and the interface reset on an MTU change
<!-- /only -->
<!-- only: frr -->
- [FRR ospfd/ospf_packet.c](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_packet.c), [ospf_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_vty.c) and [ospf_interface.c](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_interface.c): the DD MTU check and its warning, `ip ospf mtu-ignore`, and the interface reset on an MTU change
<!-- /only -->
- [containerlab, Network: Link MTU](https://containerlab.dev/manual/network/): veth links default to an MTU of 9500
- [Juniper Junos, "Media MTU"](https://networkingdocs.hpe.com/documentation/us/en/software/junos/interfaces-fundamentals/topics/topic-map/media-mtu.html): media MTU versus protocol MTU, default values by platform (Table 4: PTX Ethernet 1514 media, 1500 IPv4)
<!-- only: srl -->
- [Nokia SR Linux 25.10 YANG, srl_nokia-mtu.yang and srl_nokia-interfaces.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/system/srl_nokia-mtu.yang): /system/mtu/default-ip-mtu defaults to 1500; the subinterface ip-mtu takes its default from it
<!-- /only -->
- [Nokia SR Linux 25.10 YANG, `srl_nokia-ospf.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): OSPF interface `mtu`, capped at the subinterface IP-MTU
