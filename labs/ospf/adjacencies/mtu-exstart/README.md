# Interface MTU mismatch in ExStart

## Before you start

- `ospf-adjacencies-p2p`: point-to-point Open Shortest Path First (OSPF) configuration on `r1–r2`.

## Scenario

In the last lab you configured the direct `r1–r2` `/31` link (`10.0.1.0/31`) as Open Shortest Path First version 2 (OSPFv2) `point-to-point`. Both routers passed `2-Way` and then froze in **`ExStart`**. In this lab you capture the repeating Database Description (DD) packets and find why both ends are stuck. Then you fix the underlying Internet Protocol (IP) Interface Maximum Transmission Unit (MTU) on `r1` and verify end-to-end loopback reachability across the whole Area 0 topology.

| Node | Platform | Loopback (Router ID) | Direct Point-to-Point (P2P) Interface | Current IP MTU |
|------|----------|----------------------|----------------------|----------------|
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

## Concepts for this lab

In `ospf-adjacencies-p2p` you configured `r1–r2` as `point-to-point` and watched both ends pass `2-Way`, only to stall in `ExStart`. For the full neighbor state machine, read `ospf-reading-adjacencies-and-network-types`. This lab explains the **DD packet**, **Leader/Follower negotiation**, and the **Interface MTU check**.

### Why OSPF checks MTU in ExStart

The MTU is the largest packet an interface can carry in one piece. When two neighbors disagree on it, the big packets of one are lost at the other.

Older OSPF (Request for Comments (RFC) 1583) did not check the MTU during peering. Two routers with mismatched MTUs reached `Full` happily, because the first packets they swap are small. They broke later, the first time the router with the larger MTU sent a full-size Link State Update (LSU). The receiver with the smaller MTU dropped the oversized frame on arrival. The sender retransmitted the same oversized packet every 5 seconds, and the databases never converged.

RFC 2178 (1997, carried into **RFC 2328 §10.6**) added a 16-bit **Interface MTU** field to every DD packet (Type 2, Appendix A.3.3). The same packet carries a 32-bit `DD Sequence Number` and three control flags: `I` (Init), `M` (More) and `MS` (Master/Slave, renamed **Leader/Follower** in RFC 9454).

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

```figure
type: header
title: OSPFv2 Database Description body, as sent in ExStart
note: "Layout from RFC 2328 Appendix A.3.3."
fields:
  - {name: Interface MTU, bits: 16, highlight: true, about: "Largest packet the sender's interface can carry without fragmenting"}
  - {name: DN, bits: 1, about: "Down bit: loop prevention for VPN routes"}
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

### How `ExStart` and `Exchange` work step by step

When two neighbors enter `ExStart`, both send empty DD packets with `I=1, M=1, MS=1`, an initial sequence number, and their local Interface MTU. Two rules govern whether they advance to `Exchange`:

1. **Asymmetric MTU rejection:** If an incoming DD packet advertises an Interface MTU **larger** than the receiving interface can accept, the router silently drops the packet and increments its `Bad MTUs` counter. A smaller-or-equal MTU is accepted.
2. **Leader/Follower election:** The router with the **higher Router ID** becomes **Leader** and controls the `DD Sequence Number`. The Follower must accept the Leader's sequence number and reply with `I=0, MS=0` before either side enters `Exchange`.

Once in `Exchange`, the Leader sends DD packets carrying Link-State Advertisement (LSA) headers from its Link-State Database (LSDB). It increments the sequence number by `1` on each poll. The Follower acknowledges each packet by echoing that sequence number and attaching its own LSA headers.

Only the Leader runs a retransmission timer. If no echo arrives within **`RxmtInterval` (default `5 s`, RFC 2328 §9)**, it resends its last DD packet. The Follower simply repeats its last reply when it sees a duplicate (RFC 2328 §10.8). In `ExStart`, before the roles are settled, both routers believe they lead, so both retransmit. That is the 5-second rhythm you'll see in the capture. After both clear `M=0`, any missing or newer LSAs are fetched with Link State Request and LSU packets in `Loading`, until both reach `Full`.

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

### Reading `show ... ospf neighbor detail` on SR Linux

In `show network-instance default protocols ospf neighbor detail`, `Neighbor State: exstart` shows the stuck Finite State Machine (FSM) state. A steadily rising **`Bad MTUs`** counter, going up every 5-second `RxmtInterval`, proves the router is dropping incoming DD packets whose advertised MTU exceeds its own `ip-mtu`. On FRR, `show ip ospf neighbor` shows `ExStart/-`, and `show ip ospf interface eth2` confirms the local `MTU 1500 bytes`.

<details class="deeper"><summary>Going deeper: which MTU the field carries, and why vendors disagree about it</summary>

The Interface MTU in a DD packet is the **IP MTU**: the largest IP packet, header included, that the
interface can send without fragmenting (RFC 2328 Appendix A.3.3). On Ethernet the default is 1500
bytes of IP, which travels in a 1514-byte frame (plus 4 bytes of frame check sequence, and 4 more
per 802.1Q tag). On virtual links, which have no interface of their own, the field is 0.

Vendors name and count MTUs differently, which is the usual root cause of this fault in production:

- **SR Linux** has a port `mtu` (the Layer 2 frame, header included) and a subinterface `ip-mtu`
  (the IP packet). OSPF advertises the `ip-mtu`, the value Task 1 changes, unless the OSPF
  interface's own `mtu` is set lower (SR Linux Yet Another Next Generation (YANG) data model, OSPF interface `mtu`).
- **Linux and FRR** use the kernel interface MTU, which is already an IP-level value: `MTU 1500
  bytes` in `show ip ospf interface eth2`.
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

## Finding and fixing the MTU mismatch on r1–r2

Right now `r1 ethernet-1/2.0` has `ip-mtu 1400`, while `r2 eth2` has IP MTU `1500`:

1. `r1` (`1400`) receives `r2`'s DD packet advertising `Interface MTU: 1500`. Because `1500 > 1400`, `r1` drops it and increments `Bad MTUs`.
2. `r2` (`1500`) receives `r1`'s DD packet advertising `Interface MTU: 1400`. `1400 <= 1500` passes the MTU check!
3. Yet `r2` **still stays in `ExStart`** because `r2` has the higher Router ID (`10.255.0.2 > 10.255.0.1`). As **Leader**, `r2` waits for `r1` to echo its sequence number (`I=0, MS=0`). But `r1` keeps dropping `r2`'s packets, so it never replies. Both retransmit `I|M|MS` every 5 seconds, forever.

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

Step through that loop, one DD packet at a time:

```play
show: next
focus:
- r1
- r2
say: Five seconds later r2 resends the same packet, and r1 drops it again, so its Bad MTUs counter climbs. r1
  resends too, and the loop repeats until the MTUs match.
card: [3, 4]
```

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

```text
Neighbor Rtr Id : 10.255.0.2 Interface: ethernet-1/2.0
Neighbor State   : exstart
Bad MTUs         : 11
```

**Predict.** When you raise `r1`'s MTU to `1500`, will the stuck adjacency simply carry on from `ExStart`, or start over? And roughly how long will it take from there to `Full`?

```play
say: When we raise r1's MTU to 1500, will the stuck adjacency carry on from exchange start, or start over? And
  how long will it take to reach Full? Pause and decide.
show: Fixing the MTU lets ExStart finish
card: 0
think: 4
wait: 1
```

**Task 1.** Fix the actual IP MTU on `r1` (`ethernet-1/2.0`) to `1500` so both ends of `r1–r2` match (do not mask the problem with `mtu-ignore`):

```on:r1
enter candidate
set / interface ethernet-1/2 subinterface 0 ip-mtu 1500
commit now
```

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

```on:r2
show ip ospf neighbor
```

### What happened

Raising `ip-mtu` to `1500` took effect at once. In this lab SR Linux restarted the neighbor on `ethernet-1/2.0` when the MTU changed: right after the commit, `r1` lists `r2` there as `init`. Within a few seconds the pair went back through `ExStart`. This time `r1` accepted `r2`'s `Interface MTU: 1500` DD packets and followed `r2` as Leader (`10.255.0.2 > 10.255.0.1`), and both routers reached `Full`.

Fixing the real MTU beats adding `ip ospf mtu-ignore`, because `mtu-ignore` only silences the control-plane check. Large LS Updates, or 1500-byte data packets with Don't Fragment set, would still black-hole on the 1400-byte link.

<details class="deeper"><summary>Going deeper: containerlab veth MTU and default link costs</summary>

- **Containerlab veth MTU vs SR Linux `ip-mtu`:** Linux veth links created by containerlab default to MTU `9500`, whereas SR Linux 25.10 defaults to `ip-mtu 1500`. Without setting FRR interfaces to MTU `1500` at boot in `series.yaml`, every SR Linux ↔ FRR adjacency would immediately stall in `ExStart`.
- **Default link cost:** in `show ... ospf interface`, SR Linux shows `Oper Metric: 16` while FRR shows `Cost: 10`. We explain reference bandwidth and Shortest Path First (SPF) cost calculation in the `ospf-lsdb-spf` series.

</details>

```play
say: 'What happened? Raising the MTU took effect at once. SR Linux restarted the neighbor when the MTU changed:
  right after the commit, r1 listed r2 in init. Within a few seconds the pair went back through exchange start.
  This time r1 accepted r2''s 1500-byte packets, followed r2 as Leader, and both reached Full.'
show: Fixing the MTU lets ExStart finish
card: [1, 2, 2, 3, 4]
```

Step through the fix as it played out on `r1`–`r2`:

```play
focus: []
say: Fixing the real MTU beats mtu-ignore, because mtu-ignore only hides the problem in the control plane. Large
  updates, or full size data packets that may not be fragmented, would still vanish on the 1400-byte link, just as
  they did before OSPF checked the MTU.
show: "Before the MTU check: Full first, stuck later"
card: 2
```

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

> **Think about it:** If `r1` had Router ID `10.255.0.99` (higher than `r2`'s `10.255.0.2`) while still having MTU `1400` vs `1500`, what two states would `r1` and `r2` get stuck in instead of `ExStart` / `ExStart`?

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-adjacencies-mtu-exstart
```

## Security lens

- Masking an MTU mismatch with `mtu-ignore` hides a broken data plane. It can be exploited to cause silent fragmentation drops, or to stall LSDB synchronization once an area grows large enough to send full-MTU LS Updates.
- An attacker on a shared link can also flood bogus DD packets with oversized MTU fields to churn `Bad MTUs` counters and disrupt adjacency bring-up.
- Notice it: `show network-instance default protocols ospf neighbor detail` (SR Linux) shows rising `Bad MTUs`, and `show ip ospf neighbor` (FRR) stays stuck in `ExStart`.
- Stop it: authenticate OSPF packets and verify end-to-end Path MTU with `ping -M do -s 1472` rather than bypassing the RFC 2328 MTU check.

```play
say: 'One last point. A rising Bad MTUs counter, or a neighbor stuck in exchange start, is the sign to look for.
  Verify the path MTU end to end, and authenticate OSPF, rather than switching the check off. That completes the
  series: Hellos must match, a LAN elects a DR and BDR, point-to-point links skip the election, and exchange start
  checks the MTU before any map is exchanged. Now reset the lab and try it yourself with the workbook.'
focus: []
show: "MTU mismatch loop in ExStart on r1–r2"
card: [~, 3]
```

## Further consideration

1. Describe two concrete ways `ip ospf mtu-ignore` can later break either the OSPF control plane (as the LSDB grows) or the data plane (Path MTU Discovery, tunnels, Multiprotocol Label Switching (MPLS) labels).
2. Why does RFC 2328 §10.6 reject a DD packet only when the neighbor's MTU is *larger* than the local interface MTU, rather than requiring strict equality?

## Reference

- [RFC 2328 §10.6](https://www.rfc-editor.org/rfc/rfc2328#section-10.6): Receiving Database Description packets and Interface MTU rejection
- [RFC 2328 Appendix A.3.3](https://www.rfc-editor.org/rfc/rfc2328#appendix-A.3.3): Database Description packet wire format
- [RFC 2178 Appendix G.9](https://www.rfc-editor.org/rfc/rfc2178#appendix-G.9): MTU added to Database Description packets (1997)
- [RFC 2328 §10.8](https://www.rfc-editor.org/rfc/rfc2328#section-10.8): only the Leader retransmits DD packets
- [RFC 2328 Appendix A.1](https://www.rfc-editor.org/rfc/rfc2328#appendix-A.1): OSPF packet sizes and IP fragmentation
- [RFC 9454](https://www.rfc-editor.org/rfc/rfc9454): Update to OSPF terminology (Leader/Follower for Master/Slave)
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux `ip-mtu` and OSPF neighbor detail
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): FRR `ospfd` MTU detection
- [Juniper Junos, "Media MTU"](https://networkingdocs.hpe.com/documentation/us/en/software/junos/interfaces-fundamentals/topics/topic-map/media-mtu.html): media MTU versus protocol MTU, default values by platform (Table 4: PTX Ethernet 1514 media, 1500 IPv4)
- [Nokia SR Linux 25.10 YANG, `srl_nokia-ospf.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): OSPF interface `mtu`, capped at the subinterface IP-MTU
