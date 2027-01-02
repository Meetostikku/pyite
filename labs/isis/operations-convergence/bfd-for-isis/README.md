# Sub-second failure detection: BFD for IS-IS (RFC 6213)

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) notices a dead neighbor when its
Hellos stop arriving for the whole hold time (`isis-reading-operations-security`). In
`spf-backoff-throttling` you made the routers recompute quickly once they know about a failure.

**The problem this lab is about.** Fast recalculation only helps after a router realizes a link is
dead. Some media, Ethernet among them, don't signal every failure in the path, and routing protocol
Hellos are a slow way to find out. Bidirectional Forwarding Detection (BFD), published as Request for
Comments (RFC) 5880 by D. Katz and D. Ward in June 2010, was built to detect such failures quickly
([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html)). RFC 6213, in April 2011, added a way
for IS-IS neighbors to tell each other that they use it.

**Where this lab fits.** In the previous lab you cut the Shortest Path First (SPF) reaction time to
`50 ms`. This lab adds **sub-second detection of silent failures** with BFD. It is the fourth of five
labs in the operations series; `hmac-md5-auth` comes last.

## Before you start

<!-- only: srl -->
- `isis-reading-operations-security`: Bidirectional Forwarding Detection (BFD) timers, User Datagram Protocol (UDP) port 3784, and Request for Comments (RFC) 6213 Type-Length-Value (TLV) 148.
- `isis-operations-convergence-spf-backoff-throttling` and `routing-bfd`: Shortest Path First (SPF) backoff timers and BFD Control sessions.
<!-- /only -->
<!-- only: frr -->
- `isis-reading-operations-security`: Bidirectional Forwarding Detection (BFD) and Request for Comments (RFC) 6213.
- `isis-operations-convergence-spf-backoff-throttling-frr` and `routing-bfd`: Shortest Path First (SPF) backoff timers and BFD Control sessions.
<!-- /only -->

## Scenario

<!-- only: srl -->
All four routers now react to Link State Protocol Data Unit (LSP) changes in `50 ms`, thanks to RFC 8405 SPF backoff. But a silent Layer 2 failure can drop frames on the active south path (`r1–r3–r4`) while the link carrier stays up. Then Intermediate System to Intermediate System (IS-IS) still waits `27–30 seconds` for its hold time to expire. The hold time, which the packets call the Holding Time, is how long a router waits after the last Hello before it declares a neighbor dead. In this lab you bind BFD to IS-IS across `r1–r3` and `r3–r4`, asking for `300 ms × 3 = 900 ms`.
<!-- /only -->
<!-- only: frr -->
All four routers now react to Link State Protocol Data Unit (LSP) changes in `50 ms`, thanks to RFC 8405 SPF backoff. But a silent Layer 2 failure can drop frames on the south path (`r1–r3–r4`) while the link carrier stays up. Then Intermediate System to Intermediate System (IS-IS) still waits `27–30 seconds` for its hold time to expire. The hold time, which the packets call the Holding Time, is how long a router waits after the last Hello before it declares a neighbor dead. In this lab you bind BFD (`300 ms × 3 = 900 ms`) to IS-IS across `r1–r3` and `r3–r4`.
<!-- /only -->

<!-- only: srl -->
The SR Linux routers here run BFD no faster than once a second, so detection in this lab takes up to `3 s` (you'll see why under Task 1). And faster detection only helps if there is another path to move to. The Explore part measures that too, with `r2` drained by Lab 1's overload bit and with the north path back in service.
<!-- /only -->
<!-- only: frr -->
The south path carries all `h1 ↔ h2` traffic right now only because `r2` is still in overload from the first lab of this series. By metric alone the north path (`10 + 10 + 10 = 30`) beats the south (`30 + 10 + 10 = 50`). So the north path is the primary one once `r2` leaves overload.
<!-- /only -->

<!-- only: srl -->
| Node | Platform | BFD-protected interfaces | BFD timer units |
|------|----------|--------------------------|-----------------|
| `r1` | Nokia Service Router Linux (SR Linux) | `ethernet-1/2.0` → `r3` | Microseconds (`300000` µs) |
| `r3` | SR Linux | `ethernet-1/1.0` → `r1`, `ethernet-1/2.0` → `r4` | Microseconds (`300000` µs) |
| `r4` | FRRouting (FRR) | `eth2` → `r3` | Milliseconds (`300` ms) |
<!-- /only -->
<!-- only: frr -->
| Node | BFD-protected interfaces | BFD profile |
|------|--------------------------|-------------|
| `r1` | `eth2` → `r3` | `isis-fast`: `300 ms` × `3` |
| `r3` | `eth1` → `r1`, `eth2` → `r4` | `isis-fast`: `300 ms` × `3` |
| `r4` | `eth2` → `r3` | `isis-fast`: `300 ms` × `3` |
| `r2` | none (north path, idle) | — |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
**The problem: a link that dies quietly.** Imagine a Layer 2 transport switch or optical transponder between `r3` and `r4`. It starts silently dropping frames, but keeps the physical Ethernet carrier `up` on both routers. Because the ports stay `up`, IS-IS waits the full hold time (`27–30 s`) before declaring the neighbor dead and rerouting.
<!-- /only -->
<!-- only: frr -->
**The problem: a link that dies quietly.** Imagine a Layer 2 transport switch or optical transponder between `r3` and `r4`. It starts silently dropping frames, but keeps the physical Ethernet carrier `up` on both routers. Because the ports stay `up`, IS-IS waits the full hold time (`30 s` with FRRouting (FRR)'s defaults) before declaring the neighbor dead and rerouting.
<!-- /only -->

<!-- only: srl -->
The hold time comes from the Hello timers. FRRouting (FRR) defaults to a 3-second Hello with a multiplier of 10 (30 s), and SR Linux defaults to 9 seconds with a multiplier of 3 (27 s) on point-to-point interfaces ([FRR source](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h), [SR Linux model, written in Yet Another Next Generation (YANG)](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang)).

Faster Hellos are not the standard answer, so a `100 ms` Hello interval is not the fix: RFC 5882 notes that IS-IS Hellos have a minimum detection time of one second, and says BFD can supplement them for smaller times ([RFC 5882 §10.1](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.1)).
<!-- /only -->
<!-- only: frr -->
Faster Hellos are not the standard answer, so a `100 ms` Hello interval is not the fix: RFC 5882 notes that IS-IS Hellos have a minimum detection time of one second, and says BFD can supplement them for smaller times ([RFC 5882 §10.1](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.1)). FRR's defaults are a 3-second Hello with a multiplier of 10 ([FRR source](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h)).
<!-- /only -->

Step through a silent failure on `r3–r4` with IS-IS Hellos alone:

<!-- only: srl -->
```show
title: A silent failure, detected by Hellos only
text: A device between r3 and r4 starts dropping every frame, but both Ethernet ports stay up.
simplifies: Times squeezed into steps; only r3's side is followed.
start:
  ports:
    r3:e1-2: {text: "carrier up", tone: ok}
    r4:eth2: {text: "carrier up", tone: ok}
tables:
  "r3's adjacency to r4":
    columns: [field, value]
    rows:
      - [state, Up]
      - [hold timer, "30 s"]
simulate:
  - caption: The transponder fails silently. r4's Hellos stop arriving, but carrier stays up, so nothing tells r3 the link is gone.
    send: [{from: r4, to: r3, label: IIH, color: "#c92a2a", drop: "lost in transit", pdu: {proto: IS-IS P2P IIH, Holding Time: 30 s}}]
  - caption: r3 keeps forwarding traffic for h2 into the dead link while the hold timer counts down.
    send: [{path: [h1, r1, r3], label: "dst 192.168.2.10", color: "#c92a2a", drop: "r3–r4 silently dead"}]
    tables: {"r3's adjacency to r4": {set: [[hold timer, "12 s left"]]}}
  - caption: Only when the 30 s hold time runs out does r3 declare r4 down, flood a new LSP and let SPF reroute. Everything sent in between was lost.
    ports: {r3:e1-2: {text: "adj Down after 30 s", tone: bad}}
    tables: {"r3's adjacency to r4": {set: [[state, Down], [hold timer, expired]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A silent failure, detected by Hellos only
text: A device between r3 and r4 starts dropping every frame, but both Ethernet ports stay up.
simplifies: Times squeezed into steps; only r3's side is followed.
start:
  ports:
    r3:eth2: {text: "carrier up", tone: ok}
    r4:eth2: {text: "carrier up", tone: ok}
tables:
  "r3's adjacency to r4":
    columns: [field, value]
    rows:
      - [state, Up]
      - [hold timer, "30 s"]
simulate:
  - caption: The transponder fails silently. r4's Hellos stop arriving, but carrier stays up, so nothing tells r3 the link is gone.
    send: [{from: r4, to: r3, label: IIH, color: "#c92a2a", drop: "lost in transit", pdu: {proto: IS-IS P2P IIH, Holding Time: 30 s}}]
  - caption: r3 keeps forwarding traffic for h2 into the dead link while the hold timer counts down.
    send: [{path: [h1, r1, r3], label: "dst 192.168.2.10", color: "#c92a2a", drop: "r3–r4 silently dead"}]
    tables: {"r3's adjacency to r4": {set: [[hold timer, "12 s left"]]}}
  - caption: Only when the 30 s hold time runs out does r3 declare r4 down, flood a new LSP and let SPF reroute. Everything sent in between was lost.
    ports: {r3:eth2: {text: "adj Down after 30 s", tone: bad}}
    tables: {"r3's adjacency to r4": {set: [[state, Down], [hold timer, expired]]}}
```
<!-- /only -->

**The fix: a dedicated heartbeat.** The IS-IS Hellos can keep their normal timers (`3–9 s`) while **BFD** (RFC 5880 / RFC 5881) supplements them with sub-second detection ([RFC 5882 §10.1](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.1)). Think of it as a heartbeat monitor on the link: two routers send each other tiny packets at a fixed rate, and a few missed beats mean the link is dead.

How it works:
<!-- only: srl -->
- BFD packets are small and fixed-format, sent on UDP port `3784`. Single-hop packets carry Time to Live (TTL) `255`.
- RFC 5880 §2 intends BFD to run in a component of the forwarding engine, so it does not share fate with the routing protocol process. It may also run in the control engine, which can miss some kinds of failure ([RFC 5880 §2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2)). FRR runs it in its own daemon, bfdd.
- The two ends negotiate the rate as `max(local_tx, remote_rx)`, and declare failure after `detection-multiplier` missed packets.
<!-- /only -->
<!-- only: frr -->
- BFD packets are small and fixed-format, sent on User Datagram Protocol (UDP) port `3784`. Single-hop packets carry Time to Live (TTL) `255`.
- RFC 5880 §2 intends BFD to run in a component of the forwarding engine, so it does not share fate with the routing protocol process. It may also run in the control engine, which can miss some kinds of failure ([RFC 5880 §2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2)). FRR runs it in its own daemon, `bfdd` ([FRR BFD docs](https://docs.frrouting.org/en/latest/bfd.html)).
- The two ends negotiate the rate as `max(local_tx, remote_rx)`, and declare failure after `detect-multiplier` missed packets.
<!-- /only -->
- With `300 ms` intervals and multiplier `3`, detection takes `300 ms × 3 = 900 ms`: **30× faster** than the IS-IS hold time.

<!-- only: srl -->
Watch the units: SR Linux takes **microseconds** (`300000`), whereas FRR takes **milliseconds** (`300`).
<!-- /only -->
<!-- only: frr -->
FRR's BFD timers are in **milliseconds** (`transmit-interval 300`). Some other vendors take microseconds, so read the units on any platform you configure.
<!-- /only -->

Step through the same failure with BFD at `300 ms × 3`:

<!-- only: srl -->
```show
title: BFD notices in 900 ms
text: r3 (SR Linux, 300000 microseconds) and r4 (FRR, 300 ms) exchange BFD Control packets on UDP port 3784.
simplifies: Three intervals squeezed into steps, at Task 1's 300 ms; the Explore runs below show SR Linux in this lab sending only once a second, so real detection there takes up to 3 s.
tables:
  "r3's BFD session to r4":
    columns: [field, value]
    rows:
      - [state, Up]
      - [packets missed, "0 of 3"]
simulate:
  - caption: While the link works, each side sends a small fixed-format Control packet every 300 ms, with destination port 3784 and TTL 255.
    send:
      - {from: r3, to: r4, label: BFD Control, color: "#2b8a3e", pdu: {proto: BFD Control, State: Up, Detect Mult: "3", Min Tx: 300 ms, Min Rx: 300 ms, Dst port: UDP 3784, TTL: "255"}, tag: [State]}
      - {from: r4, to: r3, label: BFD Control, color: "#2b8a3e", at: 0.4, pdu: {proto: BFD Control, State: Up, Detect Mult: "3", Min Tx: 300 ms, Min Rx: 300 ms, Dst port: UDP 3784, TTL: "255"}, tag: [State]}
  - caption: The link fails silently. r4's packets stop arriving. After one, then two missed intervals the session is still Up.
    send: [{from: r4, to: r3, label: BFD Control, color: "#c92a2a", drop: "lost in transit", pdu: {proto: BFD Control, State: Up}}]
    tables: {"r3's BFD session to r4": {set: [[packets missed, "2 of 3"]]}}
  - caption: The third miss, 900 ms after the failure, takes the session Down. BFD tells IS-IS at once, which drops the adjacency and floods a new LSP without waiting for the 30 s hold time.
    ports: {r3:e1-2: {text: "BFD down, adj Down", tone: bad}}
    tables: {"r3's BFD session to r4": {set: [[state, Down], [packets missed, "3 of 3"]]}}
    send: [{from: r3, to: r1, label: "LSP r3 (no r4)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, IS Reach: r1 30}, new: [IS Reach]}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: BFD notices in 900 ms
text: bfdd on r3 and r4 exchange BFD Control packets every 300 ms on UDP port 3784.
simplifies: Three intervals squeezed into steps; real packets flow in both directions all the time.
tables:
  "r3's BFD session to r4":
    columns: [field, value]
    rows:
      - [state, Up]
      - [packets missed, "0 of 3"]
simulate:
  - caption: While the link works, each side sends a small fixed-format Control packet every 300 ms, with destination port 3784 and TTL 255.
    send:
      - {from: r3, to: r4, label: BFD Control, color: "#2b8a3e", pdu: {proto: BFD Control, State: Up, Detect Mult: "3", Min Tx: 300 ms, Min Rx: 300 ms, Dst port: UDP 3784, TTL: "255"}, tag: [State]}
      - {from: r4, to: r3, label: BFD Control, color: "#2b8a3e", at: 0.4, pdu: {proto: BFD Control, State: Up, Detect Mult: "3", Min Tx: 300 ms, Min Rx: 300 ms, Dst port: UDP 3784, TTL: "255"}, tag: [State]}
  - caption: The link fails silently. r4's packets stop arriving. After one, then two missed intervals the session is still Up.
    send: [{from: r4, to: r3, label: BFD Control, color: "#c92a2a", drop: "lost in transit", pdu: {proto: BFD Control, State: Up}}]
    tables: {"r3's BFD session to r4": {set: [[packets missed, "2 of 3"]]}}
  - caption: The third miss, 900 ms after the failure, takes the session Down. bfdd tells isisd at once, which drops the adjacency and floods a new LSP without waiting for the 30 s hold time.
    ports: {r3:eth2: {text: "BFD down, adj Down", tone: bad}}
    tables: {"r3's BFD session to r4": {set: [[state, Down], [packets missed, "3 of 3"]]}}
    send: [{from: r3, to: r1, label: "LSP r3 (no r4)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, IS Reach: r1 30}, new: [IS Reach]}]
```
<!-- /only -->

<!-- only: srl -->
**Coordinating BFD with IS-IS: RFC 6213 TLV 148.** Without coordination, each router has to guess whether its neighbor runs BFD. RFC 6213 §2 describes the costly wrong guess. IS-IS Hellos don't ride in IPv4, so they can keep flowing while IPv4 forwarding to the neighbor is broken. A restarting router whose BFD session can't come up can't tell "no BFD there" from "BFD can't get through". So it brings the adjacency up anyway and may send traffic into the broken path. (The fold below tells how this gap got there.)
<!-- /only -->
<!-- only: frr -->
**Coordinating BFD with IS-IS: RFC 6213 Type-Length-Value (TLV) 148.** Without coordination, each router has to guess whether its neighbor runs BFD. RFC 6213 §2 describes the costly wrong guess. IS-IS Hellos don't ride in IPv4, so they can keep flowing while IPv4 forwarding to the neighbor is broken. A restarting router whose BFD session can't come up can't tell "no BFD there" from "BFD can't get through". So it brings the adjacency up anyway and may send traffic into the broken path. (The fold below tells how this gap got there.)
<!-- /only -->

<details class="deeper"><summary>Going deeper: how the TLV 148 gap got there</summary>

The earlier rules, in RFC 5882, let routers with and without BFD work side by side, so an IS-IS adjacency didn't have to wait for a BFD session. That assumes Hellos and data packets fail together. Christian Hopps and Les Ginsberg, who wrote RFC 6213 in April 2011, call it "not a fair assumption", because IS-IS doesn't use IPv4 or IPv6 to send its Hellos ([RFC 6213 §2](https://www.rfc-editor.org/rfc/rfc6213.html#section-2)).

</details>

<!-- only: srl -->
**RFC 6213 §3** solves this with **TLV 148 (*BFD-Enabled*)** in IS-IS Hellos. It lists each pair of Multi-Topology ID (MT-ID) and Network Layer Protocol Identifier (NLPID) that requires BFD. Both peers advertise BFD protection explicitly in their Hellos, and hold the adjacency out of forwarding until BFD reaches `UP`.
<!-- /only -->
<!-- only: frr -->
**RFC 6213 §3** solves this with **TLV 148 (*BFD-Enabled*)** in IS-IS Hellos. It lists each pair of Multi-Topology ID (MT-ID) and Network Layer Protocol Identifier (NLPID) that requires BFD. Both peers advertise BFD protection explicitly in their Hellos, and hold the adjacency out of forwarding until BFD reaches `Up`.
<!-- /only -->

Step through the flap TLV 148 prevents, in a what-if where only `r3` has BFD on `r3–r4`:

<!-- only: srl -->
```show
title: BFD on one end only
text: A what-if, with BFD for IS-IS on r3 e1-2 but not on r4 eth2.
simplifies: The cycle is drawn once; without coordination it repeats for as long as the mismatch lasts.
simulate:
  - caption: Without coordination, r3's adjacency comes Up on Hellos alone, and r3 asks its BFD process for a session to r4.
    ports: {r3:e1-2: {text: "adj Up", tone: ok}}
    send: [{from: r3, to: r4, label: "BFD Control (Down)", color: "#1c7ed6", pdu: {proto: BFD Control, State: Down}, tag: [State]}]
  - caption: r4 runs no BFD and never answers, so r3's session never reaches Up. An implementation that treats that as a failure drops IS-IS, the Hellos bring it back, and the cycle starts again; one that ignores it leaves the link silently unprotected.
    ports: {r3:e1-2: {text: "adj flapping", tone: bad}}
  - caption: With RFC 6213, each Hello carries TLV 148 saying "I want BFD for IPv4 in MT-ID 0". r3 can see r4 doesn't offer it, so the two ends agree on what to expect instead of flapping. That is why Task 1 sets include-bfd-tlv true on the SR Linux ends and isis bfd on FRR, on both ends of each link.
    send:
      - {from: r3, to: r4, label: "IIH + TLV 148", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, BFD-Enabled: "MT 0, NLPID 0xcc"}, tag: [BFD-Enabled]}
      - {from: r4, to: r3, label: "IIH, no TLV 148", color: "#1c7ed6", at: 0.4, pdu: {proto: IS-IS P2P IIH, BFD-Enabled: none}, tag: [BFD-Enabled]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: BFD on one end only
text: A what-if, with isis bfd on r3 eth2 but not on r4 eth2.
simplifies: The cycle is drawn once; without coordination it repeats for as long as the mismatch lasts.
simulate:
  - caption: Without coordination, r3's adjacency comes Up on Hellos alone, and r3 asks bfdd for a session to r4.
    ports: {r3:eth2: {text: "adj Up", tone: ok}}
    send: [{from: r3, to: r4, label: "BFD Control (Down)", color: "#1c7ed6", pdu: {proto: BFD Control, State: Down}, tag: [State]}]
  - caption: r4 runs no BFD and never answers, so r3's session never reaches Up. An implementation that treats that as a failure drops IS-IS, the Hellos bring it back, and the cycle starts again; one that ignores it leaves the link silently unprotected.
    ports: {r3:eth2: {text: "adj flapping", tone: bad}}
  - caption: With RFC 6213, each Hello carries TLV 148 saying "I want BFD for IPv4 in MT-ID 0". r3 can see r4 doesn't offer it, so the two ends agree on what to expect instead of flapping. On FRR, that is why you enable isis bfd on both ends, as Task 1 does.
    send:
      - {from: r3, to: r4, label: "IIH + TLV 148", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, BFD-Enabled: "MT 0, NLPID 0xcc"}, tag: [BFD-Enabled]}
      - {from: r4, to: r3, label: "IIH, no TLV 148", color: "#1c7ed6", at: 0.4, pdu: {proto: IS-IS P2P IIH, BFD-Enabled: none}, tag: [BFD-Enabled]}
```
<!-- /only -->

<!-- only: srl -->
**How the session comes up.** Once Task 1 commits, IS-IS registers each active neighbor as a BFD client. BFD then exchanges `Down → Init → Up` Control packets on UDP `3784` with `TTL = 255`.

Configured at `300 ms × 3`, detection would be `900 ms`; in this lab SR Linux runs its sessions at `1000 ms` (`active-transmit-interval 1000000`), so it is `3 s`. If three consecutive BFD probes are missed, BFD notifies IS-IS immediately. IS-IS tears down the adjacency and floods a new LSP within `10 ms` (the lab's lsp-generation initial-wait), and SPF reroutes in `50 ms` (the lab's SPF initial-wait).
<!-- /only -->
<!-- only: frr -->
**How the session comes up.** Once Task 1 is applied, IS-IS registers each active neighbor as a BFD client. BFD then exchanges `Down → Init → Up` Control packets on UDP `3784` with `TTL = 255`, and locks in `300 ms × 3 = 900 ms` detection. If three consecutive BFD probes are missed, BFD notifies IS-IS immediately. IS-IS tears down the adjacency and floods a new LSP, and SPF reroutes in `50 ms`.
<!-- /only -->

Step through the session coming Up on `r3–r4` after Task 1:

<!-- only: srl -->
```show
title: Down, Init, Up
text: The BFD session on r3–r4 coming up while Task 1 was applied, from a capture on r4 eth2.
simplifies: The first eight Control packets, 2 s in all; the ones after keep the same fields. Times are counted from r3's first packet.
scene:
  type: ladder
  from: "isis-operations-convergence-bfd-for-isis, capture on r4 eth2, FRR 10.4.1 and SR Linux 25.10.1"
  parties: [{r3: "r3 (SR Linux)"}, {r4: "r4 (FRR)"}]
start: {mark: {r3: {text: no session yet, tone: muted}, r4: {text: no session yet, tone: muted}}}
simulate:
  - caption: r3 starts sending BFD Control packets in state Down. It names its own session number, 16386, and leaves Your Discriminator at 0 because it hasn't heard r4 yet. It sends one about every second.
    send:
      - {from: r3, to: r4, label: "BFD: down, hears no one", time: "0 s", pdu: {proto: BFD Control, State: Down, My Discr: "16386", Your Discr: "0", Min TX: 1000 ms, Detect Mult: "3"}, tag: [State]}
      - {from: r3, to: r4, label: "BFD: down, hears no one", time: "+0.76 s", pdu: {proto: BFD Control, State: Down, My Discr: "16386", Your Discr: "0"}, tag: [State]}
    mark: {r3: {text: "down", tone: muted}}
  - caption: r4 has its session now. It heard r3, so it answers in state Init and echoes r3's number back as Your Discriminator.
    send: [{from: r4, to: r3, label: "BFD: init, I hear 16386", time: "+1.205 s", pdu: {proto: BFD Control, State: Init, My Discr: "2718319019", Your Discr: "16386"}, new: [State, Your Discr], tag: [State]}]
    mark: {r4: {text: "init: hears r3", tone: warn}}
  - caption: 4 ms later r3 sees its own number come back and goes Up, echoing r4's number. r4 goes Up too.
    send:
      - {from: r3, to: r4, label: "BFD: up, I hear 2718319019", time: "+1.209 s", pdu: {proto: BFD Control, State: Up, My Discr: "16386", Your Discr: "2718319019"}, new: [State, Your Discr], tag: [State]}
    mark: {r3: {text: "up", tone: ok}, r4: {text: "up", tone: ok}}
  - caption: Now r4 asks for its faster timers, 300 ms, with the Poll flag set. r3 answers with the Final flag, still offering 1000 ms. The session runs at the slower side's rate.
    send:
      - {from: r4, to: r3, label: "BFD: up, poll, 300 ms", time: "+1.209 s", pdu: {proto: BFD Control, State: Up, Flags: Poll, Min TX: 300 ms, Min RX: 300 ms}, new: [Flags, Min TX], tag: [Flags]}
      - {from: r3, to: r4, label: "BFD: up, final, 1000 ms", time: "+1.211 s", pdu: {proto: BFD Control, State: Up, Flags: Final, Min TX: 1000 ms, Min RX: 1000 ms}, new: [Flags], tag: [Flags]}
  - caption: From here both send Up packets with no flags. Fifteen seconds later r4's show bfd peers reads Status up, local timers 300 ms, remote timers 1000 ms, detect multiplier 3, so r4 declares r3 dead after 3 s of silence.
    send:
      - {from: r3, to: r4, label: "BFD: up", time: "+1.523 s", pdu: {proto: BFD Control, State: Up, My Discr: "16386", Your Discr: "2718319019"}}
      - {from: r4, to: r3, label: "BFD: up", time: "+1.972 s", pdu: {proto: BFD Control, State: Up, My Discr: "2718319019", Your Discr: "16386"}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Down, Init, Up
text: The BFD session on r3–r4 coming up while Task 1 was applied, from a capture on r4 eth2.
simplifies: The first ten Control packets, 0.6 s in all; the ones after keep the same fields. Times are counted from r3's first packet.
scene:
  type: ladder
  from: "isis-operations-convergence-bfd-for-isis-frr, capture on r4 eth2, pyite/frr image"
  parties: [{r3: "r3 (FRR)"}, {r4: "r4 (FRR)"}]
start: {mark: {r3: {text: no session yet, tone: muted}, r4: {text: no session yet, tone: muted}}}
simulate:
  - caption: r3 sends a BFD Control packet in state Down. It names its own session number, 2296899835, and leaves Your Discriminator at 0 because it hasn't heard r4 yet. Until the session is Up it offers only the slow start rate, 1000 ms.
    send:
      - {from: r3, to: r4, label: "BFD: down, hears no one", time: "0 s", pdu: {proto: BFD Control, State: Down, My Discr: "2296899835", Your Discr: "0", Min TX: 1000 ms, Detect Mult: "3"}, tag: [State]}
    mark: {r3: {text: "down", tone: muted}}
  - caption: 46 ms later r4 has its session too. It heard r3, so it answers in state Init and echoes r3's number back as Your Discriminator.
    send: [{from: r4, to: r3, label: "BFD: init, I hear r3", time: "+0.046 s", pdu: {proto: BFD Control, State: Init, My Discr: "1293721370", Your Discr: "2296899835", Min TX: 1000 ms}, new: [State, Your Discr], tag: [State]}]
    mark: {r4: {text: "init: hears r3", tone: warn}}
  - caption: Under a millisecond later r3 sees its own number come back and goes Up, echoing r4's number. In the same packet it asks for the profile's 300 ms with the Poll flag set. r4 goes Up and polls for 300 ms too.
    send:
      - {from: r3, to: r4, label: "BFD: up, poll, 300 ms", time: "+0.047 s", pdu: {proto: BFD Control, State: Up, Flags: Poll, My Discr: "2296899835", Your Discr: "1293721370", Min TX: 300 ms}, new: [State, Flags, Min TX], tag: [State, Flags]}
      - {from: r4, to: r3, label: "BFD: up, poll, 300 ms", time: "+0.047 s", pdu: {proto: BFD Control, State: Up, Flags: Poll, Min TX: 300 ms, Min RX: 300 ms}, new: [State, Flags, Min TX], tag: [State, Flags]}
    mark: {r3: {text: "up", tone: ok}, r4: {text: "up", tone: ok}}
  - caption: Each answers the other's Poll with the Final flag, also at 300 ms. Both ends agree, so the session runs at 300 ms.
    send:
      - {from: r4, to: r3, label: "BFD: up, final, 300 ms", time: "+0.048 s", pdu: {proto: BFD Control, State: Up, Flags: Final, Min TX: 300 ms, Min RX: 300 ms}, new: [Flags], tag: [Flags]}
      - {from: r3, to: r4, label: "BFD: up, final, 300 ms", time: "+0.048 s", pdu: {proto: BFD Control, State: Up, Flags: Final, Min TX: 300 ms, Min RX: 300 ms}, new: [Flags], tag: [Flags]}
  - caption: From here both send Up packets with no flags, each a little under 300 ms after its last. Fifteen seconds later r4's show bfd peers reads Status up, local and remote timers 300 ms, detect multiplier 3, so either end declares the other dead after 900 ms of silence.
    send:
      - {from: r4, to: r3, label: "BFD: up", time: "+0.321 s", pdu: {proto: BFD Control, State: Up, My Discr: "1293721370", Your Discr: "2296899835"}}
      - {from: r3, to: r4, label: "BFD: up", time: "+0.353 s", pdu: {proto: BFD Control, State: Up, My Discr: "2296899835", Your Discr: "1293721370"}}
      - {from: r4, to: r3, label: "BFD: up", time: "+0.565 s"}
      - {from: r3, to: r4, label: "BFD: up", time: "+0.617 s"}
```
<!-- /only -->

```figure
type: header
title: "TLV 148 BFD-Enabled"
note: "Layout from RFC 6213 §6."
fields:
  - {name: "Type", bits: 8, value: "148"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow: 3 for every topology and protocol pair"}
  - {name: "Reserved", bits: 4, value: 0, about: "Unused, sent as zero"}
  - {name: "MT ID", short: "MT-ID", bits: 12, about: "Multi-Topology ID that BFD protects; 0 is the default topology"}
  - {name: "NLPID", bits: 8, highlight: true, about: "Network Layer Protocol Identifier of the protected protocol: 0xcc IPv4, 0x8e IPv6"}
```

<details class="deeper"><summary>Going deeper: what a BFD session is, packet by packet, and how TLV 148 gates IS-IS</summary>

A BFD session is two routers sending each other small control packets at an agreed rate, over UDP
port 3784 for single-hop sessions (RFC 5881). Each packet is 24 bytes and carries, among others (TX is transmit, RX is receive):

| Field | Size | What it does |
|---|---|---|
| State | 2 bits | AdminDown, Down, Init or Up |
| Detect Mult | 1 byte | how many packets may be missed (3 here) |
| My Discriminator | 4 bytes | the sender's session number |
| Your Discriminator | 4 bytes | the neighbor's number, echoed (0 until known) |
| Desired Min TX Interval | 4 bytes (µs) | how fast the sender wants to send |
| Required Min RX Interval | 4 bytes (µs) | how fast it can receive |

The session comes up with its own three-way handshake (RFC 5880 §6.2): Down → Init when a packet
saying Down arrives, Init → Up when one saying Init or Up arrives. The rate each side uses is the
slower of its own transmit wish and the neighbor's receive limit, so a slow line card slows the
whole session safely. Detection time is that rate times the *neighbor's* Detect Mult.

The **TTL 255** rule ([RFC 5881 §5](https://www.rfc-editor.org/rfc/rfc5881.html#section-5)) is a cheap anti-spoofing check: a single-hop BFD packet must arrive with TTL 255 when BFD authentication is off, which only a sender on the same link can produce, because every router hop
lowers it.

BFD only *reports*. When the session goes Down, IS-IS drops the adjacency at once instead of
waiting for its Holding Time; everything after that (new LSP, SPF) is ordinary IS-IS. A link that
flaps BFD repeatedly therefore causes repeated SPF runs, and SPF backoff (RFC 8405) is what limits how often they run.

**How TLV 148 gates the adjacency** (RFC 6213 §3). BFD is *required* for a topology and protocol
pair only when both ends list it in TLV 148. When it is required, the adjacency may not move from
Initializing to Up until the BFD session is Up, and goes Down whenever the session does.

While the
neighbor isn't usable, a point-to-point router keeps advertising three-way state Down in its Hellos
(RFC 5303), and a router on a shared Local Area Network (LAN) leaves the neighbor's Media Access Control (MAC) address out of its TLV 6, so the neighbor
sees the hold as well.

Turning BFD on for a running adjacency doesn't tear it down at once: RFC 6213 §4 suggests the router stop refreshing the Holding Time until BFD comes up, so the adjacency survives if BFD is Up before the Holding Time runs out.

</details>

## Binding BFD to IS-IS (RFC 6213)

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: SR Linux vs FRR BFD units and JavaScript Object Notation (JSON) paths</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: how FRR ties BFD to IS-IS</summary>
<!-- /only -->

<!-- only: srl -->
SR Linux configures BFD timers in **microseconds** (`300000` = `300 ms`) and exposes sessions under `info from state bfd | as json` (`"session-state": "UP"`). FRR configures BFD profiles in **milliseconds** (`300`), spawns the BFD peer dynamically once IS-IS comes `Up`, and reports state via `show bfd peers` (or `show bfd peers json`).
<!-- /only -->
<!-- only: frr -->
In FRR, BFD runs in its own daemon, `bfdd`. A `bfd` / `profile` block holds the timers, in **milliseconds**. `isis bfd` on an interface asks `bfdd` for a session to each IS-IS neighbor on that link, and `isis bfd profile` picks the timers. You never type a peer address: `bfdd` creates the peer when the adjacency comes `Up`, and `show bfd peers` (or `show bfd peers json`, JavaScript Object Notation, JSON) lists it. When BFD declares the session `down`, `isisd` drops the adjacency at once instead of waiting for the hold time.
<!-- /only -->

</details>

<!-- only: srl -->
Once Task 1 is in, BFD runs beside IS-IS on the south path. Step through what it keeps doing on `r3`–`r4` while nothing is wrong:
<!-- /only -->
<!-- only: frr -->
Here is the steady state Task 1 builds on `r3–r4`, once both ends run BFD:
<!-- /only -->

<!-- only: srl -->
```show
title: BFD Control frames (UDP 3784) protecting the active south path r3–r4
text: After Task 1, Live mode animates real BFD Control packets on r3–r4. Simulate steps through the steady keepalive and what a run of missed packets would mean.
live: {link: "r3:e1-2", filter: "udp port 3784", match: "Up", label: "BFD Up", color: "#2b8a3e"}
simulate:
  - caption: "r3 and r4 each send BFD Control packets with State Up, UDP destination port 3784 and TTL 255, asking for a 300 ms interval. (SR Linux in this lab won't go faster than once a second, as the runs below show.)"
    send:
      - {from: r3, to: r4, label: "BFD Control (Up, 300 ms)", color: "#2b8a3e", pdu: {proto: "BFD Control", State: "Up", "Min Tx": "300 ms", "Detect Mult": "3"}, tag: [State, "Min Tx"]}
      - {from: r4, to: r3, label: "BFD Control (Up, 300 ms)", color: "#2b8a3e", at: 0.4, pdu: {proto: "BFD Control", State: "Up", "Min Tx": "300 ms", "Detect Mult": "3"}, tag: [State, "Min Tx"]}
  - caption: "Every packet that arrives restarts the receiver's detection timer. IS-IS Hellos still run every few seconds, but it's these small packets that prove, many times between Hellos, that r3–r4 is passing traffic both ways."
    send:
      - {from: r3, to: r4, label: "BFD Control (Up, 300 ms)", color: "#2b8a3e", pdu: {proto: "BFD Control", State: "Up", "Min Tx": "300 ms"}, tag: [State]}
      - {from: r4, to: r3, label: "BFD Control (Up, 300 ms)", color: "#2b8a3e", at: 0.4, pdu: {proto: "BFD Control", State: "Up", "Min Tx": "300 ms"}, tag: [State]}
  - caption: "If three in a row stop arriving, BFD declares the session Down and tells IS-IS at once. IS-IS drops the r3–r4 adjacency and floods new LSPs, without waiting for its own holding time to run out."
    send:
      - {from: r4, to: r3, label: "BFD Control (lost)", color: "#c92a2a", drop: "3 missed: Down"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: BFD Control frames (UDP 3784) protecting r3–r4, the path in use while r2 is in overload
text: After Task 1, Live mode animates real BFD Control packets on r3–r4 (every 300 ms). Simulate shows BFD keeping both ends verified.
live: {link: "r3:eth2", filter: "udp port 3784", match: "Up", label: "BFD Up", color: "#2b8a3e"}
start:
  ports:
    r3:eth2: {text: BFD Up, tone: ok}
    r4:eth2: {text: BFD Up, tone: ok}
simulate:
  - caption: r3 sends a BFD Control packet out eth2 with destination address 10.0.4.1 and destination port 3784. It says State Up and asks for one packet every 300 ms, with a multiplier of 3.
    send:
      - {from: r3, to: r4, label: "BFD Control (Up, 300 ms)", color: "#2b8a3e", pdu: {proto: BFD Control, Source IP: 10.0.4.0, Destination IP: 10.0.4.1, Dst port: "3784", State: Up, Min TX/RX: 300/300 ms, Detect mult: "3"}, tag: [State, Min TX/RX]}
  - caption: r4 does the same in the other direction, with destination address 10.0.4.0. Each side now knows the other is alive and forwarding, which a Hello every 3 s can't prove as quickly.
    send:
      - {from: r4, to: r3, label: "BFD Control (Up, 300 ms)", color: "#2b8a3e", pdu: {proto: BFD Control, Source IP: 10.0.4.1, Destination IP: 10.0.4.0, Dst port: "3784", State: Up, Min TX/RX: 300/300 ms, Detect mult: "3"}, tag: [State, Min TX/RX]}
  - caption: This repeats every 300 ms in both directions. If three in a row go missing, 900 ms, bfdd declares the session down and isisd drops the adjacency at once instead of waiting out the 30 s hold time.
    send:
      - {from: r3, to: r4, label: "BFD Control (Up)", color: "#2b8a3e"}
      - {from: r4, to: r3, label: "BFD Control (Up)", color: "#2b8a3e", at: 0.3}
      - {from: r3, to: r4, label: "BFD Control (Up)", color: "#2b8a3e", at: 0.6}
      - {from: r4, to: r3, label: "BFD Control (Up)", color: "#2b8a3e", at: 0.9}
```
<!-- /only -->

<!-- only: srl -->
**Predict.** Before enabling BFD on `r1–r3` and `r3–r4`, predict how many `UP` BFD sessions `r3` will report, and which neighbors they go to. Will `r4`'s `show bfd peers` list `r2`?
<!-- /only -->
<!-- only: frr -->
**Predict.** Before enabling BFD, predict how many BFD peers `r3` will list, and which neighbors they go to. Will `r4`'s `show bfd peers` list `r2`? And since you never type a peer address, how will `show bfd peers` say where each session came from?
<!-- /only -->

<!-- only: srl -->
**Task 1.** Enable BFD (`300 ms` tx/rx, multiplier `3`) and IS-IS BFD tracking across the active south path — `r1–r3` (SR Linux ↔ SR Linux) and `r3–r4` (SR Linux ↔ FRR):
<!-- /only -->
<!-- only: frr -->
**Task 1.** Enable BFD (`300 ms` tx/rx, multiplier `3`) and IS-IS BFD tracking on both links of the south path, which carries the traffic while `r2` is in overload, `r1–r3` and `r3–r4`:
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / bfd subinterface ethernet-1/2.0 admin-state enable
set / bfd subinterface ethernet-1/2.0 desired-minimum-transmit-interval 300000
set / bfd subinterface ethernet-1/2.0 required-minimum-receive 300000
set / bfd subinterface ethernet-1/2.0 detection-multiplier 3
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv4-unicast enable-bfd true
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv4-unicast include-bfd-tlv true
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
bfd
 profile isis-fast
  detect-multiplier 3
  transmit-interval 300
  receive-interval 300
 exit
exit
interface eth2
 isis bfd
 isis bfd profile isis-fast
exit
end
```
<!-- /only -->

<!-- only: srl -->
```on:r3
enter candidate
set / bfd subinterface ethernet-1/1.0 admin-state enable
set / bfd subinterface ethernet-1/1.0 desired-minimum-transmit-interval 300000
set / bfd subinterface ethernet-1/1.0 required-minimum-receive 300000
set / bfd subinterface ethernet-1/1.0 detection-multiplier 3
set / bfd subinterface ethernet-1/2.0 admin-state enable
set / bfd subinterface ethernet-1/2.0 desired-minimum-transmit-interval 300000
set / bfd subinterface ethernet-1/2.0 required-minimum-receive 300000
set / bfd subinterface ethernet-1/2.0 detection-multiplier 3
set / network-instance default protocols isis instance core interface ethernet-1/1.0 ipv4-unicast enable-bfd true
set / network-instance default protocols isis instance core interface ethernet-1/1.0 ipv4-unicast include-bfd-tlv true
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv4-unicast enable-bfd true
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv4-unicast include-bfd-tlv true
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
bfd
 profile isis-fast
  detect-multiplier 3
  transmit-interval 300
  receive-interval 300
 exit
exit
interface eth1
 isis bfd
 isis bfd profile isis-fast
exit
interface eth2
 isis bfd
 isis bfd profile isis-fast
exit
end
```
<!-- /only -->

```on:r4
configure terminal
bfd
 profile isis-fast
  detect-multiplier 3
  transmit-interval 300
  receive-interval 300
 exit
exit
interface eth2
 isis bfd
 isis bfd profile isis-fast
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet2
     bfd interval 300 min_rx 300 multiplier 3
     isis bfd
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-a1.html
eos:
  cmd: |
    interface Ethernet2
     bfd interval 300 min-rx 300 multiplier 3
     isis bfd
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Verify both BFD sessions are `UP` on `r3` and `r4`:

<!-- only: srl -->
```on:r3
info from state bfd
```
<!-- /only -->
<!-- only: frr -->
```on:r3
show bfd peers brief
show isis neighbor detail
```

On `r3`, both south-path sessions are up, one per IS-IS neighbor, and `show isis neighbor detail` ends each neighbor with `BFD is active, status Up`:

```text
SessionId  LocalAddress                             PeerAddress                             Status
=========  ============                             ===========                             ======
3549711386 10.0.2.1                                 10.0.2.0                                up
890509431  10.0.4.0                                 10.0.4.1                                up
```
<!-- /only -->

```on:r4
show bfd peers
```

<!-- only: srl -->
On `r3`, `total-bfd-sessions 2` shows both `10.0.2.0` (`r1`) and `10.0.4.1` (`r4`), with `subscribed-protocols ISIS-0` and `session-state UP`. On `r4`, `show bfd peers` reports only `10.0.4.0` on `eth2`, in status `up`: `r4–r2` has no BFD. Open **Capture** on `r3–r4` with the **BFD** preset for `BFD Control` frames (UDP `3784`), and with the **IS-IS** preset for TLV 148.
<!-- /only -->
<!-- only: frr -->
`r4` shows the timers both ends agreed on:

```text
	peer 10.0.4.0 local-address 10.0.4.1 vrf default interface eth2
		Status: up
		Peer Type: dynamic
		Local timers:
			Detect-multiplier: 3
			Receive interval: 300ms
			Transmission interval: 300ms
```

`Peer Type: dynamic` means IS-IS asked for this session; nobody configured a BFD peer by hand.
<!-- /only -->

### What happened

<!-- only: srl -->
IS-IS registered both neighbors as BFD clients. SR Linux takes microseconds (`300000`) while FRR takes milliseconds (`300`), so both ends asked for `300 ms`. But in `info from state bfd` on `r3`, both sessions show `active-transmit-interval 1000000` and `active-receive-interval 1000000`. `r4`'s `show bfd peers` lists `r3`'s remote timers as `1000ms`. SR Linux in this lab runs BFD once a second. Detection is therefore `1 s × 3 = 3 s` rather than `900 ms`. That is still about 10× faster than the 27–30 s hold time, without overloading the IS-IS daemon.
<!-- /only -->
<!-- only: frr -->
IS-IS registered each south-path neighbor as a BFD client. `bfdd` built one session per neighbor with the `isis-fast` timers: `300 ms × 3 = 900 ms` detection. That makes silent-failure detection about 30 times faster than the `27–30 s` hold time, without making the IS-IS daemon send faster Hellos.
<!-- /only -->

<!-- only: srl -->
> **Think about it:** On a link where you can't change the far end's configuration, would you rather the adjacency come up without BFD protection, or stay down until BFD works? What does each choice risk for traffic?
<!-- /only -->
<!-- only: frr -->
> **Think about it:** BFD is enabled on `r1–r3` and `r3–r4` but not on `r1–r2`. If `r2–r4` fails silently, how long does traffic that uses the north path keep disappearing, and what does that tell you about where BFD belongs?
<!-- /only -->

<!-- only: srl -->
```quiz
question: "A transponder between r3 and r4 starts dropping frames silently, with carrier still up. Before Task 1, how long until r3 reroutes?"
choices:
  - text: "Up to the IS-IS hold time, 27 to 30 s here"
    correct: true
    why: "Nothing at the physical layer changes, so only missing Hellos reveal the failure, and r3 waits for the whole hold time."
  - text: "At once, because the interface goes down"
    why: "Carrier stays up in a silent failure; the interface never goes down. That is exactly the case BFD is for."
  - text: "50 ms, thanks to the SPF backoff from the previous lab"
    why: "SPF backoff only starts once something triggers it. Here nothing does until the hold time expires."
```
<!-- /only -->
<!-- only: frr -->
Here is that north-path failure, step by step:

```show
title: The link BFD doesn't watch
text: A what-if after Task 1, with r2 out of overload again, so traffic uses the north path, the primary one by metric, when r2–r4 fails silently.
simplifies: Times squeezed into steps; r2's view only.
start:
  ports:
    r3:eth1: {text: "BFD up", tone: ok}
    r3:eth2: {text: "BFD up", tone: ok}
simulate:
  - caption: r2–r4 fails silently. r2 has no BFD session to r4, so only the IS-IS hold timer can notice.
    ports: {r2:eth2: {text: "no BFD", tone: warn}}
    send: [{path: [h1, r1, r2], label: "dst 192.168.2.10", color: "#c92a2a", drop: "r2–r4 silently dead"}]
  - caption: Traffic on the north path is lost for up to the 30 s hold time, however fast the south path's BFD is.
    ports: {r2:eth2: {text: "lost up to 30 s", tone: bad}}
  - caption: BFD protects only the links it runs on. It belongs on every link that carries traffic, primary paths first.
```

```quiz
question: "A transponder between r3 and r4 starts dropping frames silently, with carrier still up. Before Task 1, how long until r3 reroutes?"
choices:
  - text: "Up to the IS-IS hold time, about 30 s with FRR's defaults"
    correct: true
    why: "Nothing at the physical layer changes, so only missing Hellos reveal the failure, and r3 waits for the whole hold time."
  - text: "At once, because the interface goes down"
    why: "Carrier stays up in a silent failure; the interface never goes down. That is exactly the case BFD is for."
  - text: "50 ms, thanks to the SPF backoff from the previous lab"
    why: "SPF backoff only starts once something triggers it. Here nothing does until the hold time expires."
```
<!-- /only -->

```quiz
question: "Why not just send IS-IS Hellos every 100 ms instead of running BFD?"
choices:
  - text: "BFD is a low-overhead check designed for fast detection, and it can run in the forwarding engine"
    correct: true
    why: "RFC 5882 §10.1 gives IS-IS Hellos a minimum detection time of one second and says BFD can supplement them when a smaller time is needed."
  - text: "BFD replaces the IS-IS Hellos, so the adjacency no longer needs them"
    why: "The Hellos stay, with their normal timers. BFD runs beside them and reports when packets stop arriving."
  - text: "Fast Hellos can't detect a silent failure"
    why: "Hellos do detect it, because a dead link carries no Hellos either. They are just not built to notice it in well under a second."
```

```quiz
question: "What does TLV 148 in an IS-IS Hello say?"
choices:
  - text: "Which topology and protocol pairs the sender wants BFD to protect, such as MT-ID 0 with NLPID 0xcc"
    correct: true
    why: "Both ends can see whether the other expects BFD, so neither has to guess: BFD gates the adjacency only when both ends ask for it (RFC 6213 §3.1)."
  - text: "The BFD timers the sender wants to use"
    why: "Timers are negotiated by BFD itself in its Control packets, not carried in IS-IS."
  - text: "The UDP port of the BFD session"
    why: "Single-hop BFD always uses UDP 3784; TLV 148 carries only topology and protocol."
```

## Explore: break r3–r4 and measure it

### Change one thing, run, compare

You bound BFD to IS-IS by hand. Now measure what it buys. Open the **Viewer** and its **Experiments** tab. Along
the top is a strip of levers for this lab:

| Lever | What it sets | The commands it types |
|---|---|---|
| **Failure** | What breaks a second into the run: `r3–r4` *goes silent* (every frame dropped, both interfaces stay up, as when a switch or optical box in the middle fails), or the cable is pulled (both interfaces go down) | nothing: the run puts it in and repairs it |
<!-- only: srl -->
| **BFD on r1–r3–r4** | Task 1's BFD for IS-IS, on or off | `r1`, `r3`: `... ipv4-unicast enable-bfd true` (and `include-bfd-tlv`); `r4`: `isis bfd`, `isis bfd profile isis-fast` (or the `no` forms) |
| **North path r1–r2–r4** | What the north path is while the south one carries the traffic. *Drained*: Lab 1's overload bit on `r2`. *Backup*: the bit cleared and the north metric raised to 50, so the south path (cost 40) stays in use and the north one (cost 60) waits behind it. *Primary*: the bit cleared, metric 10, so the north path (cost 20) carries the traffic | `r2`: `set-overload-bit` (or `no set-overload-bit`); `r1`: `... interface ethernet-1/1.0 level 2 metric 50`; `r4`: `interface eth1`, `isis metric 50` |
<!-- /only -->
<!-- only: frr -->
| **BFD on r1–r3–r4** | Task 1's BFD for IS-IS, on or off | `r1`, `r3`, `r4`: the `bfd` profile `isis-fast` and, on the south-path interfaces, `isis bfd`, `isis bfd profile isis-fast` (or the `no` forms) |
| **North path r1–r2–r4** | What the north path is while the south one carries the traffic. *Drained*: Lab 1's overload bit on `r2`. *Backup*: the bit cleared and the north metric raised to 50, so the south path (cost 40 from `r1` to `r4`) stays in use and the north one (cost 60) waits behind it. *Primary*: the bit cleared, metric 10, so the north path (cost 20) carries the traffic | `r2`: `set-overload-bit` (or `no set-overload-bit`); `r1`, `r4`: `interface eth1`, `isis metric 50` (or `no isis metric`) |
<!-- /only -->

**▶ Run** sets the levers, waits until the `r3–r4` adjacency and its BFD session are up again, then
starts a probe: `h1` pings `h2` about 100 times a second. A second later the failure goes in, and the
run follows IS-IS until traffic is back, then repairs the link. **Commands run** shows every line it
typed. **Reset** puts back the series' design: BFD on, `r2` drained.

A run gives four tiles:

| Tile | Measured from … to … |
|---|---|
| **Downtime** | the last answer before the gap, to the first one after it |
| **Detected in** | the failure, to the first router declaring its neighbor down |
| **Flooded to all** | the first copy of the new LSP on any link, to the last router receiving it (matched by its LSP ID and sequence number) |
| **Probes lost** | the probe packets that got no answer |

Under them is a verdict in plain words (open **Why**).

Then comes the **event strip**: one lane for the probe and one per router, on a time axis that grows by tens.
<!-- only: srl -->
■ is an adjacency going down, ▲ a new LSP sent, ● a router receiving it, ➜ a route changing, ✔
traffic back.
<!-- /only -->
<!-- only: frr -->
■ is an adjacency going down, ▲ a new LSP sent, ● a router receiving it, Σ an SPF run, ➜ a route
changing, ✔ traffic back.
<!-- /only -->

<!-- only: srl -->
The list under the strip says where each event was measured: `r4`'s FRR log and routes,
and the recorder's captures on every link. `r1` and `r3` run SR Linux, which keeps its logs and routes
out of reach; the strip shows when they noticed by the first new LSP they sent. **Pin this run** keeps a
run: the next one is drawn gray under it, and every tile says "pinned: …".
<!-- /only -->
<!-- only: frr -->
The list under the strip says where each event was measured: each router's
FRR log and routes, and the recorder's captures on every link. **Pin this run** keeps a run: the next
one is drawn gray under it, and every tile says "pinned: …".
<!-- /only -->

<!-- only: srl -->
```show
title: BFD against the hold time, on a silent failure
text: "Simulated, with the numbers of runs 1 and 2 below: the north path is the backup, and r3–r4 stops carrying frames while both interfaces stay up."
start:
  ports:
    r3:e1-2: {text: "BFD up", tone: ok}
    r4:eth2: {text: "BFD up", tone: ok}
tables:
  "Runs":
    columns: [run, detected in, downtime, probes lost]
    rows:
      - [BFD on, "–", "–", "–"]
      - [BFD off, "–", "–", "–"]
simulate:
  - caption: h1's probe crosses the south path, r1–r3–r4 (cost 40); the north path, with its metric raised to 50 per link, waits behind it (cost 60). BFD packets cross r3–r4 once a second in each direction, and IS-IS Hellos every few seconds.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "probe", color: "#e8590c"}
      - {from: r3, to: r4, label: "BFD Up", color: "#1c7ed6", at: 0.3, pdu: {proto: "BFD Control", State: "Up"}}
      - {from: r4, to: r3, label: "BFD Up", color: "#1c7ed6", at: 0.6, pdu: {proto: "BFD Control", State: "Up"}}
  - caption: Something between r3 and r4 starts dropping every frame. Both interfaces stay up, so neither router is told; the probe's packets are lost.
    links: {r3:e1-2: blocked}
    send:
      - {path: [h1, r1, r3, r4], label: "probe", color: "#e8590c", drop: "silent link"}
      - {from: r4, to: r3, label: "BFD Up", color: "#1c7ed6", at: 0.4, drop: "silent link", pdu: {proto: "BFD Control", State: "Up"}}
  - caption: Three BFD packets in a row never arrive. BFD declares the session down and tells IS-IS at once. In run 1, r3 sent its new LSP 2.73 s after the failure; r4 logged the neighbor down at 2.90 s.
    ports: {r3:e1-2: {text: "BFD down", tone: bad}, r4:eth2: {text: "BFD down", tone: bad}}
    tables: {"Runs": {set: [[BFD on, "2.73 s", "…", "…"]]}}
  - caption: r3 and r4 each flood a new LSP without the r3–r4 adjacency. It reaches every router in about 2.5 ms.
    send:
      - {from: r3, to: r1, label: "LSP r3", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00"}}
      - {from: r1, to: r2, label: "LSP r3", color: "#1c7ed6", at: 0.4, pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00"}}
      - {from: r2, to: r4, label: "LSP r3", color: "#1c7ed6", at: 0.8, pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00"}}
  - caption: The routers run SPF and move to the north path. r4's route back toward h1 now points at r2; traffic is back 3.13 s after the failure.
    send:
      - {path: [h1, r1, r2, r4, h2], label: "probe", color: "#2b8a3e"}
    tables: {"Runs": {set: [[BFD on, "2.73 s", "3.13 s", "277"]]}}
  - caption: Run 2, BFD off. Now only the Hellos can tell. r4 waits out the hold time from the last Hello it heard, 25.2 s after the failure, and only then floods and reroutes.
    ports: {r3:e1-2: {text: "hold time", tone: warn}, r4:eth2: {text: "hold time", tone: warn}}
    tables: {"Runs": {set: [[BFD off, "25.2 s", "25.4 s", "2,252"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: BFD against the hold time, on a silent failure
text: "Simulated, with the numbers of one measured run of each kind below: the north path is the backup, and r3–r4 stops carrying frames while both interfaces stay up."
start:
  ports:
    r3:eth2: {text: "BFD up", tone: ok}
    r4:eth2: {text: "BFD up", tone: ok}
tables:
  "Runs":
    columns: [run, detected in, downtime, probes lost]
    rows:
      - [BFD on, "–", "–", "–"]
      - [BFD off, "–", "–", "–"]
simulate:
  - caption: h1's probe crosses the south path, r1–r3–r4 (cost 40); the north path, with its metric raised to 50 per link, waits behind it (cost 60). BFD packets cross r3–r4 every 300 ms in each direction, and IS-IS Hellos every 3 seconds.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "probe", color: "#e8590c"}
      - {from: r3, to: r4, label: "BFD Up", color: "#1c7ed6", at: 0.3, pdu: {proto: "BFD Control", State: "Up", Desired Min TX: 300 ms}}
      - {from: r4, to: r3, label: "BFD Up", color: "#1c7ed6", at: 0.6, pdu: {proto: "BFD Control", State: "Up", Desired Min TX: 300 ms}}
  - caption: Something between r3 and r4 starts dropping every frame. Both interfaces stay up, so neither router is told; the probe's packets are lost.
    links: {r3:eth2: blocked}
    send:
      - {path: [h1, r1, r3, r4], label: "probe", color: "#e8590c", drop: "silent link"}
      - {from: r4, to: r3, label: "BFD Up", color: "#1c7ed6", at: 0.4, drop: "silent link", pdu: {proto: "BFD Control", State: "Up"}}
  - caption: Three BFD packets in a row never arrive. BFD declares the session down and tells IS-IS at once. In this run r3 noticed 0.73 s after the failure and sent its new LSP straight away.
    ports: {r3:eth2: {text: "BFD down", tone: bad}}
    tables: {"Runs": {set: [[BFD on, "0.73 s", "…", "…"]]}}
  - caption: r3's new LSP, without the r3–r4 adjacency, reaches every router within 0.6 ms. After their 50 ms first SPF wait, r1 and r3 move their routes toward h2 to the north path at 0.80 s.
    send:
      - {from: r3, to: r1, label: "LSP r3", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00"}}
      - {from: r1, to: r2, label: "LSP r3", color: "#1c7ed6", at: 0.4, pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00"}}
      - {from: r2, to: r4, label: "LSP r3", color: "#1c7ed6", at: 0.8, pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00"}}
  - caption: The replies from h2 still die, because r4 keeps its route toward h1 through r3 until its own BFD notices, at 0.89 s. Its route moves to r2 at 1.10 s, and traffic is back after 1.11 s.
    ports: {r4:eth2: {text: "BFD down", tone: bad}}
    send:
      - {path: [h1, r1, r2, r4, h2], label: "probe", color: "#2b8a3e"}
    tables: {"Runs": {set: [[BFD on, "0.73 s", "1.11 s", "81"]]}}
  - caption: BFD off. Now only the Hellos can tell. r4 waits out the hold time from the last Hello it heard, 27.4 s after the failure in this run, and only then floods and reroutes.
    ports: {r3:eth2: {text: "hold time", tone: warn}, r4:eth2: {text: "hold time", tone: warn}}
    tables: {"Runs": {set: [[BFD off, "27.4 s", "27.9 s", "2,062"]]}}
```
<!-- /only -->

<!-- only: srl -->
**Predict:** the card showed runs 1 and 2. Before you run the rest, predict two things. If the cable is pulled instead (run 3), does BFD still decide the downtime? And with the north path drained, as Lab 1 left it (run 4), where can the traffic go when `r3–r4` fails?
<!-- /only -->
<!-- only: frr -->
**Predict:** the card showed one run with BFD on and one with BFD off. Before you run the rest, predict two things. If the cable is pulled instead (run 3), does BFD still decide the downtime? And with the north path drained, as Lab 1 left it (run 4), where can the traffic go when `r3–r4` fails?
<!-- /only -->

1. **Reset**, set **North path** to Backup, then **▶ Run**. **Pin this run**.
2. **BFD on r1–r3–r4** Off, **▶ Run**. (It takes about half a minute.)
3. **BFD** On, **Failure** Pull the r3–r4 cable, **▶ Run**.
4. **Failure** silent again, **North path** Drained, **▶ Run**. (It runs its full 45 seconds.)
5. **North path** Primary, **▶ Run**.

Pick any earlier run from the list to read it again, and pin a different one to compare against.
**Reset** when you're done, so the checks see the finished design.

### What happened

<!-- only: srl -->
| Run | Levers | Detected in | Flooded to all | Downtime | Probes lost |
|---|---|---|---|---|---|
| 1 | Silent, BFD on, north backup | 2.73 s (BFD; `r3`'s new LSP shows it) | 2.6 ms | 3.13 s | 277 |
| 2 | Silent, BFD off, north backup | 25.2 s (hold time, `r4`) | 2.4 ms | 25.4 s | 2,252 |
| 3 | Cable pulled, BFD on, north backup | 4.5 ms (interface down, `r4`) | 2.3 ms | 73 ms | 5 |
| 4 | Silent, BFD on, north drained | 2.65 s (BFD, `r4`) | 1.9 ms | never back in the 45 s run | 4,028 |
| 5 | Silent, BFD on, north primary | 2.78 s (BFD, `r4`) | 2.2 ms | none | 0 |
<!-- /only -->
<!-- only: frr -->
Each row below is several runs on the PYITE virtual machine (the last column says how many), given as
the lowest and highest value measured. Yours will land somewhere near them, not on them.
<!-- /only -->

<!-- only: srl -->
Run 1 against run 2 is this lab in one line: BFD noticed the failure in 2.73 s; without it the hold
time took 25.2 s. The hold time counts from the last Hello heard, so it ran out 25.2 s after the
failure, not the full 27–30 s.
<!-- /only -->
<!-- only: frr -->
| Run | Levers | Detected in | Flooded to all | Downtime | Probes lost | Runs |
|---|---|---|---|---|---|---|
| 1 | Silent, BFD on, north backup | 0.65–0.76 s (BFD) | 0.4–0.8 ms | 0.78–1.11 s | 57–94 | 6 |
| 2 | Silent, BFD off, north backup | 27.4–29.4 s (hold time) | 0.5–3.5 ms | 27.9–35.0 s | 2,062–3,089 | 6 |
| 3 | Cable pulled, BFD on, north backup | 4.6–6.2 ms (interface down, `r3`) | 0.3–0.5 ms | 170–185 ms | 14–15 | 4 |
| 4 | Silent, BFD on, north drained | 0.70–0.78 s (BFD) | 0.3–0.5 ms | never back in the 45 s run | 3,754–4,004 | 3 |
| 5 | Silent, BFD on, north primary | 0.67–0.74 s (BFD) | 0.3–0.4 ms | none | 0 | 4 |
<!-- /only -->

<!-- only: srl -->
BFD took 2.7 s, not the 900 ms of Task 1's `300 ms × 3`. Look at `show bfd peers` on `r4`: under
**Remote timers**, `r3` sends and wants to receive every 1000 ms. SR Linux in this lab will not run BFD
faster than once a second, and each end declares the session down after three missed packets at the
other side's pace. So detection here is up to 3 s; with both ends at 300 ms it would be up to 900 ms.
<!-- /only -->
<!-- only: frr -->
Run 1 against run 2 is this lab in one line: BFD noticed the failure in under 0.8 s; without it the
hold time took 27 to 29 s. The hold time (30 s here) counts from the last Hello heard, which came up to
3 s before the failure. In one of six runs the outage lasted 35.0 s: `r3` noticed at 27.4 s, `r4` at 29.8 s,
and `r4`'s route back toward `h1` moved only at 35.0 s.
<!-- /only -->

<!-- only: srl -->
Run 3 is the cable pull. Both interfaces lost carrier, so `r4` knew in 4.5 ms, whatever BFD was doing.
Traffic was back in 73 ms: the new LSPs reached every router in 2.3 ms, and the routers' 50 ms
SPF wait from the previous lab did the rest.
<!-- /only -->
<!-- only: frr -->
BFD took 0.65 to 0.76 s, less than Task 1's `300 ms × 3 = 900 ms`. The 900 ms count from the
last BFD packet heard, which arrived up to 300 ms before the failure.
<!-- /only -->

<!-- only: srl -->
Run 4 is the design as Lab 1 left it. BFD noticed in 2.65 s, and `r4` removed its route toward `h1` 60
ms later. But no other route came. `r2` still had its overload bit set, so the others leave it out of
every path for transit traffic. With the south path down there was no path at all. The verdict says
so: traffic never came back. Fast detection is no use without somewhere to go.
<!-- /only -->
<!-- only: frr -->
Yet run 1's downtime spread from
0.78 to 1.11 s. The strip shows why. `r3` and `r4` each notice at their own moment, up to 154 ms apart
in these runs.

The first new LSP moved only some routes, about 62 ms later (the previous lab's 50 ms
first SPF wait). The routes in the other direction stayed on the dead link until the second router's
own BFD fired. They moved about 215 ms after that, close to the 200 ms second wait (`short-delay 200`).
Only when both noticed within 50 ms of each other did every route move at once: 0.78 s.

Run 3 is the cable pull. Both interfaces lost carrier, so `r3` knew in about 5 ms whatever BFD was
doing. Each router then sent its new LSP about 100 ms after it noticed (105 to 111 ms after the pull),
where in the BFD runs it went out within half a millisecond. With the 50 ms SPF wait after that, the
routes moved at 166 to 174 ms and the outage lasted 170 to 185 ms.

Run 4 is the design as Lab 1 left it. BFD noticed in 0.70 to 0.78 s, and the routers removed their
routes between `h1` and `h2` (the first about 64 ms after the first new LSP). But no other route came. `r2` still had
its overload bit set, so the others leave it out of every path for transit traffic. With the south path
down there was no path at all. The verdict says so: traffic never came back. Fast detection is no use
without somewhere to go.
<!-- /only -->

Run 5 shows the other side: with `r2` back in service the north path is cheaper (cost 20 against 40),
so the probe never crossed `r3–r4`. BFD still noticed the failure, and IS-IS still flooded it, but no
traffic was lost.

<!-- only: srl -->
In every run the flood took a few milliseconds. Detection, and a path to move to, are what decide the
downtime.
<!-- /only -->
<!-- only: frr -->
In every run the flood took a few milliseconds at most. Detection, and a path to move to, are what decide
the downtime.
<!-- /only -->

<!-- only: srl -->
```quiz
question: "In run 4 (silent failure, BFD on, north path drained) BFD noticed in 2.65 s. Why did traffic never come back?"
choices:
  - text: "r2 still had its overload bit set, so with r3–r4 down no router could build a path through r2"
    correct: true
    why: "Overload removes r2 from every transit path. The south path was gone and the north path was forbidden, so there was nowhere to move to."
  - text: "BFD failed to tell IS-IS about the failure"
    why: "BFD did its job; r4 removed its route toward h1 60 ms later. What was missing was an alternative path."
  - text: "The new LSPs never reached r1"
    why: "The flood took about 2 ms in every run. The LSDBs agreed; they just held no usable path."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "In run 4 (silent failure, BFD on, north path drained) BFD noticed in under 0.8 s. Why did traffic never come back?"
choices:
  - text: "r2 still had its overload bit set, so with r3–r4 down no router could build a path through r2"
    correct: true
    why: "Overload removes r2 from every transit path. The south path was gone and the north path was forbidden, so there was nowhere to move to."
  - text: "BFD failed to tell IS-IS about the failure"
    why: "BFD did its job; the routers removed their routes, the first about 64 ms after the first new LSP. What was missing was an alternative path."
  - text: "The new LSPs never reached r1"
    why: "The flood took under a millisecond in run 4. The LSDBs agreed; they just held no usable path."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Task 1 asks for 300 ms × 3 = 900 ms, yet run 1 detected the failure in 2.73 s. Why?"
choices:
  - text: "SR Linux in this lab sends BFD no faster than once a second, and each end declares the session down after three missed packets at the other side's pace"
    correct: true
    why: "show bfd peers on r4 lists r3's remote timers as 1000 ms. Three missed packets at that rate is up to 3 s."
  - text: "BFD waits for the IS-IS hold time before acting"
    why: "BFD runs independently of the hold time; run 2, with BFD off, is the one that waited 25.2 s."
  - text: "The SPF backoff added two seconds"
    why: "The previous lab set the first SPF wait to 50 ms. The time went into detection, not SPF."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "In run 1, BFD noticed in 0.65 to 0.76 s, yet the outage lasted anything from 0.78 to 1.11 s. What made the difference?"
choices:
  - text: "How far apart r3 and r4 noticed: routes toward the router that noticed second stayed on the dead link until then, and its SPF then waited about 200 ms more"
    correct: true
    why: "When both noticed within 50 ms, one SPF moved every route and the outage was 0.78 s. Otherwise the routes in the second router's direction moved about 215 ms after its own detection."
  - text: "The flood was slower in some runs"
    why: "The flood took under a millisecond each time."
  - text: "Some runs fell back to the IS-IS hold time"
    why: "BFD noticed in every run with BFD on; the hold time is run 2."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Run 3 pulled the cable instead. Why was downtime only 73 ms, with or without BFD's help?"
choices:
  - text: "Both interfaces lost carrier, so r4 knew in 4.5 ms; flooding and the 50 ms SPF wait did the rest"
    correct: true
    why: "A hard failure is reported by the interface itself. BFD matters for silent failures, where carrier stays up."
  - text: "BFD runs faster when a cable is pulled"
    why: "BFD's rate doesn't change; the interface going down simply beat it."
  - text: "The north path was primary in run 3"
    why: "Run 3 used the north path as backup, like runs 1 and 2; traffic still had to move."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Run 3 pulled the cable instead. Why was the downtime about 180 ms, not the few milliseconds it took to notice?"
choices:
  - text: "Each router sent its new LSP about 100 ms after the interface went down, and SPF waited 50 ms after that"
    correct: true
    why: "The strip shows the LSPs at 105 to 111 ms and the routes moving at 166 to 174 ms. Detection was quick; the waits after it made up the rest."
  - text: "BFD had to time out first"
    why: "With the cable pulled, both interfaces lost carrier at once, so BFD wasn't needed to notice."
  - text: "The north path was drained in run 3"
    why: "Run 3 used the north path as backup, like runs 1 and 2; traffic moved to it."
```
<!-- /only -->

## Summary

<!-- only: srl -->
- A link can fail silently: frames are lost while the carrier stays up. IS-IS alone notices only when its hold time runs out, 27 to 30 seconds after the last Hello.
<!-- /only -->
<!-- only: frr -->
- A link can fail silently: frames are lost while the carrier stays up. IS-IS alone notices only when its hold time runs out, 30 seconds after the last Hello.
<!-- /only -->
- BFD exchanges small packets at a fixed rate and declares a failure after a set number of missed packets. At 300 ms and a multiplier of 3, that takes 900 ms.
- The two ends run at the slower of one side's transmit interval and the other side's receive interval, so one slow router slows detection for both.
- BFD only reports. IS-IS then drops the adjacency and floods a new LSP, and SPF finds another path.
- TLV 148 tells the neighbor which topologies and protocols the sender runs BFD for. When both ends list one, the adjacency may not come Up until the BFD session is Up.
<!-- only: srl -->
- You bound BFD to IS-IS on r1–r3 and r3–r4. SR Linux ran its sessions once a second, so detection took up to 3 seconds: 2.73 s in run 1, against 25.2 s without BFD.
<!-- /only -->
<!-- only: frr -->
- You bound BFD to IS-IS on r1–r3 and r3–r4. BFD noticed a silent failure in under 0.8 seconds; without it, the hold time took 27 to 29 seconds.
<!-- /only -->
- A pulled cable was noticed in milliseconds without BFD's help. With the north path drained, traffic never came back, so fast detection helps only when another path exists.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Silent failure | A link that drops frames while its carrier stays up | Concepts for this lab |
| Hold time (Holding Time) | How long a router waits after the last Hello before it declares a neighbor dead | Scenario |
| Bidirectional Forwarding Detection (BFD) | A heartbeat of small, fixed-format packets that detects a dead link quickly | Concepts for this lab |
| Detection multiplier | The number of missed packets after which BFD declares a failure | Concepts for this lab |
| Detection time | The agreed interval multiplied by the detection multiplier | Concepts for this lab |
| Discriminator | The number each side uses to identify its BFD session | Concepts for this lab |
| BFD-Enabled (TLV 148) | The Hello field that lists each topology and protocol pair the sender runs BFD for | Concepts for this lab |
| TTL 255 rule | A single-hop BFD packet must arrive with a TTL of 255, which only a sender on the same link can produce | Concepts for this lab |
<!-- only: frr -->
| bfdd | The separate FRR daemon that runs BFD sessions for IS-IS | Binding BFD to IS-IS (RFC 6213) |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-operations-convergence-bfd-for-isis
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-operations-convergence-bfd-for-isis-frr
```
<!-- /only -->

Then continue with **Next lab ▶**.

## Security lens

- Unauthenticated single-hop BFD runs over UDP port `3784`. An on-link attacker who spoofs a `BFD Control` packet with state `Down` (or `AdminDown`) can tear down the IS-IS adjacency in milliseconds.
- Control-plane policing that accidentally rate-limits UDP `3784` during a traffic burst will drop BFD packets and bounce healthy backbone links.
<!-- only: srl -->
- Notice it: `show bfd peers` on FRR or `info from state bfd` on SR Linux shows rapid `session-state` flaps and rising diagnostic `Control Detection Time Expired` counters.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show bfd peers` shows rapid status flaps and rising diagnostic `Control Detection Time Expired` counters.
<!-- /only -->
- Stop it: enforce the Generalized TTL Security Mechanism (`TTL = 255`, RFC 5881) on single-hop BFD. Prioritize UDP `3784` in control-plane queues, and authenticate BFD/IS-IS where untrusted Layer 2 gear sits in the path.

## Further consideration

1. With `300 ms` BFD and `50 ms` SPF `initial-wait`, `r3` detects a cut on `r3–r4` faster than `r1` updates its Forwarding Information Base (FIB). Explain how transient forwarding micro-loops form during non-synchronized convergence ([RFC 5715](https://www.rfc-editor.org/rfc/rfc5715.html)), and how a local convergence delay limits them ([RFC 8333](https://www.rfc-editor.org/rfc/rfc8333.html)).
2. Why keep the IS-IS Hello timers at `3–9 s` after enabling `300 ms` BFD, instead of lowering the IS-IS Hellos too (RFC 5882 §10.1)?

## Reference

- [RFC 6213 §2–§4 and §6](https://www.rfc-editor.org/rfc/rfc6213.html): IS-IS BFD-Enabled TLV 148 for coordinating BFD and IS-IS adjacencies; the problem TLV 148 solves (§2) and how it gates the adjacency (§3, §4); the TLV layout (§6); why RFC 5882 allowed the gap (§2); April 2011 (Introduction)
- [RFC 5882 §10.1](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.1): IS-IS Hellos have a one-second minimum detection time; BFD supplements them
- [RFC 5715](https://www.rfc-editor.org/rfc/rfc5715.html) and [RFC 8333](https://www.rfc-editor.org/rfc/rfc8333.html): micro-loops and the local convergence delay
- [FRR isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): default Hello interval 3 s and multiplier 10
- [RFC 5881, §5](https://www.rfc-editor.org/rfc/rfc5881.html#section-5): BFD for Internet Protocol version 4 (IPv4) and IPv6 single hops; TTL 255 when BFD authentication is off (§5)
<!-- only: srl -->
- [SR Linux 25.10.1 YANG, srl_nokia-isis.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang): Hello interval default 9 s on point-to-point interfaces, multiplier 3
- [Nokia SR Linux 25.7 IS-IS guide](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): BFD support for IS-IS (`bfd subinterface`, `enable-bfd`, `include-bfd-tlv`)
- [FRRouting BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): bfdd as a separate daemon
<!-- /only -->
<!-- only: frr -->
- [FRRouting BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `bfd`, `profile`, `show bfd peers`
<!-- /only -->
- [FRRouting 10.4 IS-IS & BFD Documentation](https://docs.frrouting.org/en/latest/isisd.html): `bfd profile` and `isis bfd`
- [RFC 5880 §2, §4.1, §6.2, §6.8.2, §6.8.4](https://www.rfc-editor.org/rfc/rfc5880.html#section-4.1): BFD design (forwarding-plane placement, §2), Control packet format, session state machine, timer negotiation and detection time; by D. Katz and D. Ward, June 2010; Ethernet and some failures give no hardware signal, and Hellos are slow (§1; Introduction)
