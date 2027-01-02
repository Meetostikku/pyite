# BFD: fast failure detection

## Introduction

**What BFD is.** Bidirectional Forwarding Detection (BFD) is a small heartbeat protocol between two routers. Its only job is to notice, fast, that the path to a neighbor has stopped working, and to tell the routing software that relies on that neighbor.

**The problem it solves: a port that stays up while the neighbor is dead.** Unplug a cable straight from a router and the Ethernet carrier drops. The router notices at once and withdraws the routes that use that port. Put an Ethernet switch, a media converter or an optical transport network in the middle, though, and the picture changes. The remote router can freeze or stop forwarding while the local port stays **up**.

Static routes have no keepalive at all, so a frozen next hop blackholes traffic for ever. Dynamic routing protocols do send hellos, but their defaults wait tens of seconds. FRRouting's Open Shortest Path First (OSPF) dead interval defaults to 40 s ([FRR OSPF](https://docs.frrouting.org/en/stable-10.4/ospfd.html)). The Border Gateway Protocol (BGP) specification suggests a 90 s hold time ([Request for Comments (RFC) 4271 §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10)), and FRR defaults to 180 s ([FRR BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html)). RFC 5880 §1 says the detection times of existing protocols are no better than a second.

**Where it came from.** The reading `routing-reading-forwarding-and-liveness` tells BFD's story. In short: BFD was proposed in June 2003 by D. Katz of Juniper Networks and D. Ward of Cisco Systems, in an Internet-Draft, the working paper of the Internet Engineering Task Force (IETF) ([draft-katz-ward-bfd-00](https://www.ietf.org/archive/id/draft-katz-ward-bfd-00.txt)). It became [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html) in June 2010.

**Where this lab fits.** This is the module's second hands-on lab. It keeps the four-router diamond of `routing-static`, with backup paths through r3 already in place, and adds the one thing a static route lacks: a way to notice that its next hop has died. After it, the module turns to IPv6 with the reading `routing-reading-ipv6-nd-and-mtu` and the lab `routing-ipv6-nd`.

## Before you start

This lab assumes the static routing lab:

<!-- only: srl -->
- `routing-static`: static routes and their next hops; floating backups, which are second static routes that wait behind the primary; the Routing Information Base (RIB), where a router chooses its routes, vs the Forwarding Information Base (FIB), the table it forwards with; and SR Linux next-hop groups.
<!-- /only -->
<!-- only: frr -->
- `routing-static-frr`: static routes and their next hops; floating backups, which are second static routes that wait behind the primary; the Routing Information Base (RIB), where a router chooses its routes, vs the Forwarding Information Base (FIB), the table it forwards with; and Next-Hop Tracking.
<!-- /only -->

No earlier contact with BFD is needed.

## Scenario

<!-- only: srl -->
Two hosts — **h1** (`192.168.1.10`) on the west Local Area Network (LAN) and **h2** (`192.168.2.10`) on the east LAN — already reach each other across a four-router diamond. Traffic normally flows across the north transit router **r2** (`h1 → r1 → r2 → r4 → h2`).
<!-- /only -->
<!-- only: frr -->
Two hosts — **h1** (`192.168.1.10`) on the west Local Area Network (LAN) and **h2** (`192.168.2.10`) on the east LAN — already reach each other across a four-router diamond of FRRouting (FRR) routers. Traffic normally flows across the north transit router **r2** (`h1 → r1 → r2 → r4 → h2`).
<!-- /only -->

<!-- only: srl -->
Both edge routers already have backup paths via the south transit router **r3**: **r1** (SR Linux) has `backup-next-hop-group to-r3`, and **r4** (FRRouting (FRR)) has a floating static route with Administrative Distance (AD) `50`.
<!-- /only -->
<!-- only: frr -->
Both edge routers already have backup paths via the south transit router **r3**: **r1** and **r4** each have a floating static route with Administrative Distance (AD) `50`. Every router starts with `no ip nht resolve-via-default`, so a static route's next hop resolves through a real route or not at all (`routing-static-frr`, Part 3).
<!-- /only -->

The problem is failure detection. Static routes have no hello protocol at all: if **r2** stops forwarding while the Ethernet link stays up (for example across a switch or optical transport), traffic blackholes forever. Your job is to add **Bidirectional Forwarding Detection (BFD)** across both links of the north path, verify asymmetric timers and sub-second failover, and compare Asynchronous mode with Echo mode.

| Node | Platform | Role | Loopback | Interfaces |
|------|----------|------|----------|------------|
| h1 | Alpine host | West client | — | `eth1` `192.168.1.10/24` → r1 |
<!-- only: srl -->
| r1 | SR Linux | West edge | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3, `e1-3` `192.168.1.1/24` → h1 |
<!-- /only -->
<!-- only: frr -->
| r1 | FRR | West edge | `10.255.0.1/32` (`lo`) | `eth1` `10.0.1.0/31` → r2, `eth2` `10.0.2.0/31` → r3, `eth3` `192.168.1.1/24` → h1 |
<!-- /only -->
| r2 | FRR | Primary transit | `10.255.0.2/32` (`lo`) | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| r3 | FRR | Backup transit | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.0/31` → r4 |
| r4 | FRR | East edge | `10.255.0.4/32` (`lo`) | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.1/31` → r3, `eth3` `192.168.2.1/24` → h2 |
| h2 | Alpine host | East server | — | `eth1` `192.168.2.10/24` → r4 |

<!-- only: srl -->
Connect with `labctl connect routing-bfd r1`, or click any node in the topology.
<!-- /only -->
<!-- only: frr -->
Connect with `labctl connect routing-bfd-frr r1`, or click any node in the topology.
<!-- /only -->

## Concepts for this lab

The background reading `routing-reading-forwarding-and-liveness` goes further into Internet Protocol (IP) forwarding and fast liveness detection. You don't need it first: everything this lab uses to build and inspect BFD is taught here and in the Parts.

### The fix: one fast heartbeat for everyone

<!-- only: srl -->
**BFD** (RFC 5880) takes liveness out of the routing protocols. It is one lightweight heartbeat that works in milliseconds, designed to run inside the forwarding engine where forwarding and control are separate ([RFC 5880 §2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2)). When a neighbor stops answering, BFD tells every routing client that asked about it, such as `staticd`, `ospfd`, `bgpd` or SR Linux's `static_route_mgr`. BFD itself never changes a route; its clients do (Part 3).
<!-- /only -->
<!-- only: frr -->
**BFD** (RFC 5880) takes liveness out of the routing protocols. It is one lightweight heartbeat that works in milliseconds, designed to run inside the forwarding engine where forwarding and control are separate ([RFC 5880 §2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2)). When a neighbor stops answering, BFD tells every routing client that asked about it, such as FRR's `staticd`, `ospfd` and `bgpd`, all fed by the `bfdd` daemon. BFD itself never changes a route; its clients do (Part 3).
<!-- /only -->

**Why one protocol for all.** RFC 5880's introduction names the gap: detection times in the existing protocols "are no better than a second", which "represents a great deal of lost data at gigabit rates". It also sets a second goal: one mechanism for any media and any protocol layer, "to avoid a proliferation of different methods" ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)).

This lab shows that goal at work: every routing client asks the same BFD process, and no protocol has to speed up its own hellos.

### What a BFD packet carries

Single-hop BFD for IP (RFC 5881) sends a fixed 24-byte Control packet to User Datagram Protocol (UDP) destination port **3784**. The source port is an ephemeral one in `49152–65535`.

Without authentication, every single-hop BFD packet leaves with **Time to Live (TTL) = 255**, and a receiver discards any packet whose TTL is not 255 ([RFC 5881 §5](https://www.rfc-editor.org/rfc/rfc5881.html#section-5)). This is the Generalized TTL Security Mechanism (GTSM, RFC 5082). An attacker's packet from off the link has crossed at least one router, so it arrives with TTL `254` or less. That makes it hard for a remote attacker to spoof packets that tear down a single-hop session; RFC 5881 §9 says the check makes the packets not trivially spoofable.

```figure
type: header
title: BFD Control packet
note: "Layout from RFC 5880 §4.1."
fields:
  - {name: Version, short: Vers, bits: 3, value: 1, about: "BFD version"}
  - {name: Diagnostic, short: Diag, bits: 5, highlight: true, about: "Why the session last left Up"}
  - {name: State, short: Sta, bits: 2, highlight: true, about: "Session state: 0 AdminDown, 1 Down, 2 Init, 3 Up"}
  - {name: P, bits: 1, about: "Poll: sender asks for a reply carrying Final"}
  - {name: F, bits: 1, about: "Final: reply to a Poll"}
  - {name: C, bits: 1, about: "Control Plane Independent: BFD keeps running if the control plane restarts"}
  - {name: A, bits: 1, about: "Authentication Present: an auth section follows"}
  - {name: D, bits: 1, about: "Demand mode: sender relies on demand mode instead of periodic packets"}
  - {name: M, bits: 1, about: "Multipoint: reserved for point-to-multipoint BFD, must be 0"}
  - {name: Detect Mult, bits: 8, about: "Detection Multiplier: missed packets tolerated before declaring the session down"}
  - {name: Length, bits: 8, about: "Length of the whole BFD packet in bytes (24 with no authentication)"}
  - {name: My Discriminator, short: My Disc, bits: 32, about: "Sender's non-zero session ID"}
  - {name: Your Discriminator, short: Your Disc, bits: 32, about: "Session ID learned from the peer (0 until heard)"}
  - {name: Desired Min TX Interval, short: Min TX, bits: 32, about: "Fastest rate the sender wants to transmit, in microseconds"}
  - {name: Required Min RX Interval, short: Min RX, bits: 32, about: "Fastest rate the sender can receive, in microseconds"}
  - {name: Required Min Echo RX Interval, short: Echo RX, bits: 32, about: "Fastest echo rate the sender supports (0 = no echo)"}
```

Four fields matter most in this lab:

- **My Discriminator**: a non-zero 32-bit number each side picks to name the session.
- **Your Discriminator**: the peer's My Discriminator, echoed back. It is `0` until the peer has been heard.
- **Sta** (2 bits): the session state, `0 = AdminDown`, `1 = Down`, `2 = Init`, `3 = Up` (RFC 5880 §4.1).
- **Diag** (5 bits): why the session last went down, for example `1 = Control Detection Time Expired`, `3 = Neighbor Signaled Session Down`, `7 = Administratively Down`.

### The three-way handshake

A session moves **Down → Init → Up** (RFC 5880 §6.2). Neither router says `Up` until it sees its own discriminator come back. That proves both directions of the link work.

**Worked example.** Router A picks `My Disc = 0x11111111` and sends `Sta=Down, Your Disc=0`.

1. B receives it and learns A's discriminator. B replies `Sta=Init, My Disc=0x22222222, Your Disc=0x11111111`.
2. A sees its own discriminator echoed in B's `Init`. Now A knows both directions are live, so it sends `Sta=Up, Your Disc=0x22222222`.
3. That moves B to `Up`.

If the fiber from B to A were cut, A would never hear B. B would stay stuck in `Init` and A in `Down`, so neither side would send traffic into a one-way link. Part 1 runs this handshake for real.

### Timers: each direction runs at its own speed

Unlike OSPF hellos, which must match between neighbors ([RFC 2328 §10.5](https://www.rfc-editor.org/rfc/rfc2328.html#section-10.5)), BFD timers don't have to match (RFC 5880 §6.8.3–§6.8.4). Each router advertises three values:

- **Desired Min Transmit (TX) Interval**: the fastest it wants to send.
- **Required Min Receive (RX) Interval**: the fastest it can receive.
- **Detect Mult**: how many packets in a row may go missing before it declares a failure.

For each direction, the slower side sets the pace:

- **Actual send interval** = `max(local Desired Min TX, remote Required Min RX)`.
- **Detection time** (how long until you notice the peer died) = `remote Detect Mult × remote actual send interval`.

**Worked example.** Router A advertises `TX = 50 ms, RX = 50 ms, Mult = 3`. Router B advertises `TX = 200 ms, RX = 150 ms, Mult = 5`.

| | Send interval | Detection time |
|---|---|---|
| A sends | `max(50, 150) = 150 ms` | B detects A dead after `3 × 150 ms = 450 ms` |
| B sends | `max(200, 50) = 200 ms` | A detects B dead after `5 × 200 ms = 1,000 ms` |

Timers can change on an `Up` session without dropping it. The router that changes them sets the **Poll (`P`)** bit, and the peer replies with **Final (`F`)**; then both apply the new rate. RFC 5880 §6.8.7 also subtracts 0–25% random jitter from each transmit interval, to avoid self-synchronization with other systems on the same subnetwork. Part 2 does the maths on this lab's routers.

### Two modes: Asynchronous and Echo

In **Asynchronous mode**, the two routers' BFD daemons send each other Control packets on UDP `3784`. **Echo mode** (RFC 5880 §3.2, RFC 5881 §4) adds fast packets on UDP `3785`. The sender addresses each Echo packet to its *own* IP in this lab, but sends it to the neighbor's Media Access Control (MAC) address. RFC 5881 §4 requires only that the destination makes the neighbor forward the packet back.

The neighbor's forwarding plane loops the Echo straight back, without waking its BFD daemon. The RFC says this truly tests only the forwarding path of the remote system ([RFC 5880 §3.2](https://www.rfc-editor.org/rfc/rfc5880.html#section-3.2)). Control packets carry on over UDP `3784`. Part 4 turns it on.

### Reading the `show` output in this lab

| Output / field | Meaning |
|---|---|
<!-- only: srl -->
| `Status: up` / `session-state up` | Both peers completed the three-way handshake |
| `Local timers` / `Remote timers` (FRR) | Configured TX, RX, and multiplier on this router versus what the peer advertised |
| `active-transmit-interval` / `active-receive-interval` (SR Linux) | Negotiated intervals in microseconds (`1000000` = 1,000 ms floor on virtual SR Linux) |
| `remote-multiplier` (SR Linux) | The peer's `Detect Mult`, which `r1` multiplies by `r2`'s transmit interval to compute detection time |
| `Echo transmission interval` (FRR, under Local timers) | A number in ms instead of `disabled` confirms UDP `3785` data-plane echo packets are running alongside UDP `3784` control packets |
<!-- /only -->
<!-- only: frr -->
| `Status: down` / `init` / `up` (`show bfd peer`) | The session state; `up` means both peers completed the three-way handshake |
| `ID` / `Remote ID` (`show bfd peer`) | This router's My Discriminator and the peer's (the Your Discriminator it echoes); `Remote ID: 0` means the peer has never been heard |
| `Local timers` / `Remote timers` (`show bfd peer`) | TX, RX, and multiplier this router advertises versus what the peer advertised; FRR prints the advertised values, so you work out the negotiated rate yourself |
| `Diagnostics: control detection time expired` (`show bfd peer`) | The Diag code: why the session last left `Up` (here, Detect Mult packets in a row went missing) |
| `Echo receive interval` / `Echo transmission interval` (`show bfd peer`) | Printed for every session. `Echo receive interval: 50ms` is the shortest gap between the peer's echo packets this router will accept (Required Min Echo RX Interval, RFC 5880 §4.1); `Echo transmission interval: disabled` means this router sends no echoes. With `echo-mode` on (Part 4) it shows a rate, and UDP `3785` echo packets run alongside the UDP `3784` Control packets |
<!-- /only -->

## Part 1 — Why BFD exists and the three-way handshake

### The idea

OSPF and BGP carry their own hellos and keepalives, but their default timers are slow: 40 seconds for OSPF in FRR, and a 90-second suggested (180-second FRR default) hold time for BGP (see Concepts). RFC 5880 §1 calls detection times of a second or more too long for some applications. Static routes have no keepalives at all.

**BFD** (RFC 5880) solves this by separating *liveness detection* from routing. It is a small heartbeat that runs in milliseconds. Because RFC 5880 §2 intends it to live in the forwarding engine, it does not share fate with the routing protocol engine. Think of a hospital heart monitor. Instead of each specialist (OSPF, BGP, static routing) checking the patient's pulse on their own schedule, one dedicated monitor watches all the time. It alerts every specialist who asked the instant the pulse stops.

### How it works

Single-hop BFD for IP (RFC 5881) rides over UDP destination port **3784** with TTL set to **255**. That is the GTSM check from Concepts: packets from more than one hop away are dropped. Each router picks a unique, non-zero 32-bit **My Discriminator** (the RFC says it should be random, RFC 5880 §6.8.1) to identify the session and echoes the peer's discriminator back as **Your Discriminator**.

To prevent one side from declaring a broken one-way link healthy, BFD uses a three-way handshake across four states (RFC 5880 §4.1, §6.2):

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: Hear peer Down
  Down --> Up: Hear peer Init
  Init --> Up: Hear peer Init or Up
  Up --> Down: Detect timer expires or peer Down
```

1. Both sides start in **Down** (`Your Discriminator = 0`) and send `Down` packets.
2. When `r2` hears `r1`'s `Down`, `r2` learns `r1`'s discriminator and moves to **Init**.
3. When `r1` hears `r2`'s `Init` echoing `r1`'s own discriminator, `r1` knows both directions work and moves to **Up**.
4. When `r2` hears `r1`'s `Up`, `r2` moves to **Up** too.

<!-- only: srl -->
```show
title: The handshake, field by field
text: Step through the first BFD packets on the r1–r2 link when Task 1 is committed, as captured on r2's eth1.
simplifies: "Five of the packets, and the fields the handshake uses; the flags other than Poll and Final are left out. Times are from r1's first captured Down."
scene:
  type: ladder
  parties: [{r1: "r1 (SR Linux)"}, {r2: "r2 (FRR)"}]
  from: "routing-bfd Task 1, tcpdump on r2 eth1, decoded with tshark 4.2"
simulate:
  - caption: "r1 is already sending Down, about every 0.75 s. Its own session ID (My Discriminator) is 0x00004001. Your Discriminator is 0, because it hasn't heard r2. UDP port 3784, TTL 255."
    send:
      - from: r1
        to: r2
        label: "Down, your discr. 0"
        time: "0 ms"
        pdu: {proto: BFD Control, Source IP: "10.0.1.0", Destination IP: "10.0.1.1", Dst port: UDP 3784, TTL: "255", State: Down, My Disc: "0x00004001", Your Disc: "0x00000000", Detect Mult: "3"}
        tag: [State, Your Disc]
    mark: {r1: {text: Down, tone: muted}, r2: {text: no session yet, tone: muted}}
  - caption: "Task 1 adds bfd to r2's static route. r2 hears r1's Down, records 0x00004001 and moves to Init, echoing it back. Its own ID is 0xddeb9d4f."
    send:
      - from: r2
        to: r1
        label: "Init, echoes 0x00004001"
        time: "+1132 ms"
        pdu: {proto: BFD Control, Source IP: "10.0.1.1", Destination IP: "10.0.1.0", State: Init, My Disc: "0xddeb9d4f", Your Disc: "0x00004001", Detect Mult: "3"}
        new: [State, Your Disc]
        tag: [State, Your Disc]
    mark: {r2: {text: Init, tone: info}}
  - caption: "r1 sees its own ID come back, so it knows r2 hears it. Both directions work, and r1 goes Up 3 ms later."
    send:
      - from: r1
        to: r2
        label: "Up, echoes 0xddeb9d4f"
        time: "+1135.5 ms"
        pdu: {proto: BFD Control, State: Up, My Disc: "0x00004001", Your Disc: "0xddeb9d4f"}
        new: [State, Your Disc]
        tag: [State]
    mark: {r1: {text: Up, tone: ok}}
  - caption: "r2 hears Up and goes Up too. In the same packet it sets the Poll bit to ask for its own timers: send every 300 ms, receive every 300 ms."
    send:
      - from: r2
        to: r1
        label: "Up + Poll: 300 ms / 300 ms"
        time: "+1135.6 ms"
        pdu: {proto: BFD Control, State: Up, Poll (P): "1", Desired Min TX: "300000 µs", Required Min RX: "300000 µs"}
        new: [Poll (P)]
        tag: [State, Poll (P)]
    mark: {r2: {text: Up, tone: ok}}
  - caption: "r1 answers with the Final bit. It still offers 1,000,000 µs both ways, the virtual SR Linux floor, so both sides send about once a second. show bfd peer on r2 lists the IDs as 3723205967 and 16385."
    send:
      - from: r1
        to: r2
        label: "Up + Final: 1000 ms / 1000 ms"
        time: "+1137.7 ms"
        pdu: {proto: BFD Control, State: Up, Final (F): "1", Desired Min TX: "1000000 µs", Required Min RX: "1000000 µs"}
        new: [Final (F)]
        tag: [Final (F)]
```
<!-- /only -->
<!-- only: frr -->
While a session is not Up, RFC 5880 §6.8.3 makes each side send no faster than once per second, so a router with no partner doesn't flood the link.

```show
title: The handshake, field by field
text: r1 (10.0.1.0) and r2 (10.0.1.1) bring up BFD on the r1–r2 link. Discriminators are example values.
tables:
  BFD state:
    columns: [router, state, knows peer disc]
    rows: [[r1, Down, "no"], [r2, Down, "no"]]
simulate:
  - caption: r1 sends Down with My Discriminator 0x11 and Your Discriminator 0, because it hasn't heard r2 yet. Destination UDP port 3784, TTL 255.
    send: [{from: r1, to: r2, label: "Down", color: "#1c7ed6", pdu: {proto: BFD Control, Source IP: "10.0.1.0", Destination IP: "10.0.1.1", Dst port: UDP 3784, TTL: "255", State: Down, My Disc: "0x11", Your Disc: "0", Detect Mult: "3"}, tag: [State, Your Disc]}]
  - caption: r2 learns r1's discriminator and moves to Init, echoing it back as Your Discriminator.
    tables: {BFD state: {set: [[r2, Init, "yes"]]}}
    send: [{from: r2, to: r1, label: "Init", color: "#1c7ed6", pdu: {proto: BFD Control, Source IP: "10.0.1.1", Destination IP: "10.0.1.0", State: Init, My Disc: "0x22", Your Disc: "0x11"}, new: [State, Your Disc], tag: [State, Your Disc]}]
  - caption: r1 sees its own discriminator come back, so it knows r2 hears it. Both directions work, and r1 goes Up.
    tables: {BFD state: {set: [[r1, Up, "yes"]]}}
    send: [{from: r1, to: r2, label: "Up", color: "#2b8a3e", pdu: {proto: BFD Control, State: Up, My Disc: "0x11", Your Disc: "0x22"}, new: [State], tag: [State]}]
  - caption: r2 hears Up and goes Up too. From now on each side expects a packet every interval.
    tables: {BFD state: {set: [[r2, Up, "yes"]]}}
    send: [{from: r2, to: r1, label: "Up", color: "#2b8a3e"}]
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: every state transition, AdminDown and diagnostic codes</summary>

A fourth state, **AdminDown**, signals a planned shutdown. The session state then says nothing about whether the path works, so the remote router knows the session was disabled intentionally ([RFC 5880 §6.2](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.2), [RFC 5882 §3.2](https://www.rfc-editor.org/rfc/rfc5882.html#section-3.2)). The full machine is small enough to list every transition (RFC 5880 §6.2 and §6.8.6). "Timer" means the detection time passed with no packet received.

| Local state | Receives `Down` | Receives `Init` | Receives `Up` | Receives `AdminDown` | Timer expires |
|---|---|---|---|---|---|
| `Down` | → `Init` | → `Up` | stays `Down` | stays `Down` | (not running) |
| `Init` | stays `Init` | → `Up` | → `Up` | → `Down`, diag 3 | → `Down`, diag 1 |
| `Up` | → `Down`, diag 3 | stays `Up` | stays `Up` | → `Down`, diag 3 | → `Down`, diag 1 |

Two rows explain most of what you see in this lab. A router in Down stays there until its peer reports `Down` or Init, because the peer must first agree that the session is down (RFC 5880 §6.2); a peer still reporting `Up` doesn't move it, and a session can't reach `Up` without passing through the handshake again. And a router that hears `Down` while `Up` drops at once, because the peer is reporting its own session as down, for example after it stopped hearing this router.

Every BFD Control packet also carries a 5-bit **Diagnostic** code that `show bfd` prints as the reason for the last state change:

| Code | Meaning | Who sets it |
|---|---|---|
| `0` | No Diagnostic | Session never failed |
| `1` | Control Detection Time Expired | The router that stopped hearing packets |
| `2` | Echo Function Failed | The router whose echo packets stopped coming back |
| `3` | Neighbor Signaled Session Down | The router whose peer said `Down` first |
| `7` | Administratively Down | The router where someone disabled the session |

So after a one-way failure, one side shows `1` and the other `3`: the `1` tells you which direction lost packets. While a session is not `Up`, RFC 5880 §6.8.3 also requires the router to send no faster than once a second, whatever the configured interval; the RFC says this keeps the bandwidth of sessions that are not Up negligible, particularly where a neighbor may not be running BFD.

</details>

<!-- only: srl -->
```show
title: BFD three-way handshake on r1–r2
text: Run Task 1 with Live mode active to capture real UDP/3784 BFD packets on r1–r2, or press Simulate to step through Down → Init → Up.
live:
  link: r1:e1-1
  filter: udp port 3784
  color: "#1c7ed6"
simulate:
  - caption: "Both sides start Down. r1 sends a BFD Control packet to r2 on UDP port 3784 with State Down and Your Discriminator 0, because it hasn't heard r2 yet."
    send:
      - from: r1
        to: r2
        label: "BFD Down (YourDisc=0)"
        color: "#1c7ed6"
        pdu: {proto: BFD Control, Source IP: 10.0.1.0, Destination IP: 10.0.1.1, Destination port: 3784, State: Down, My Disc: r1's own, Your Disc: 0}
        tag: [State, Your Disc]
  - caption: "r2 hears r1's Down, records r1's discriminator and moves to Init. Its packet echoes r1's discriminator back as Your Discriminator."
    send:
      - from: r2
        to: r1
        label: "BFD Init (echo r1 disc)"
        color: "#1c7ed6"
        pdu: {proto: BFD Control, Source IP: 10.0.1.1, Destination IP: 10.0.1.0, Destination port: 3784, State: Init, My Disc: r2's own, Your Disc: r1's}
        new: [State, Your Disc]
        tag: [State, Your Disc]
  - caption: "r1 sees its own discriminator echoed back, so it knows both directions work. It goes Up and says so."
    send:
      - from: r1
        to: r2
        label: "BFD Up"
        color: "#2b8a3e"
        pdu: {proto: BFD Control, Source IP: 10.0.1.0, Destination IP: 10.0.1.1, State: Up, My Disc: r1's own, Your Disc: r2's}
        new: [State, Your Disc]
        tag: [State]
  - caption: "r2 hears Up and goes Up too. From now on each side sends Control packets on its interval and declares the session down if too many in a row go missing."
    send:
      - {from: r2, to: r1, label: "BFD Up", color: "#2b8a3e"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: BFD three-way handshake on r1–r2
text: Run Task 1 with Live mode active to capture real UDP/3784 BFD packets on r1–r2, or press Simulate to step through Down → Init → Up.
live:
  link: r1:eth1
  filter: udp port 3784
  color: "#1c7ed6"
simulate:
  - caption: r1 (10.0.1.0) has heard nothing yet, so it sends Down with Your Discriminator 0 to UDP port 3784, at most once a second.
    send: [{from: r1, to: r2, label: "BFD Down (YourDisc=0)", color: "#1c7ed6", pdu: {proto: BFD Control, Source IP: "10.0.1.0", Destination IP: "10.0.1.1", Dst port: UDP 3784, State: Down, Your Disc: "0"}, tag: [State, Your Disc]}]
  - caption: r2 (10.0.1.1) hears r1's Down, moves to Init and echoes r1's discriminator back.
    send: [{from: r2, to: r1, label: "BFD Init (echo r1 disc)", color: "#1c7ed6", pdu: {proto: BFD Control, Source IP: "10.0.1.1", Destination IP: "10.0.1.0", State: Init, Your Disc: "r1's discriminator"}, new: [State, Your Disc], tag: [State, Your Disc]}]
  - caption: r1 sees its own discriminator in r2's Init, so it knows both directions work, and goes Up. r2 hears that Up and goes Up too.
    send:
      - {from: r1, to: r2, label: "BFD Up", color: "#2b8a3e", pdu: {proto: BFD Control, State: Up}, tag: [State]}
      - {from: r2, to: r1, label: "BFD Up", at: 0.7, color: "#2b8a3e", pdu: {proto: BFD Control, State: Up}, tag: [State]}
```
<!-- /only -->

**Predict:** If you enable BFD on `r1` first — before configuring BFD on `r2` — what state will `r1`'s BFD session sit in, and will `r1`'s static route `192.168.2.0/24` stay on `r2` or fail over to `r3`?

<!-- only: srl -->
**Task 1.** Enable BFD on `r1` `ethernet-1/1.0` with 100 ms transmit, 100 ms receive (SR Linux configures timers in **microseconds**: `100000`), and multiplier `3`, and bind BFD to `next-hop-groups group to-r2 nexthop 1`. Then enable BFD on `r2`'s static route toward `192.168.1.0/24`:
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `r1`, create BFD profile `fast100` (100 ms transmit, 100 ms receive, multiplier `3`) and re-enter the primary static route with `bfd profile fast100`. Then enable BFD on `r2`'s static route toward `192.168.1.0/24`. On both routers you remove the plain route and enter it again with the `bfd` option (on FRR 10.4, entering the line again with the option would also replace it):
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / bfd subinterface ethernet-1/1.0 admin-state enable
set / bfd subinterface ethernet-1/1.0 desired-minimum-transmit-interval 100000
set / bfd subinterface ethernet-1/1.0 required-minimum-receive 100000
set / bfd subinterface ethernet-1/1.0 detection-multiplier 3
set / network-instance default next-hop-groups group to-r2 nexthop 1 failure-detection enable-bfd local-address 10.0.1.0
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
bfd
 profile fast100
  transmit-interval 100
  receive-interval 100
  detect-multiplier 3
 exit
exit
no ip route 192.168.2.0/24 10.0.1.1
ip route 192.168.2.0/24 10.0.1.1 bfd profile fast100
end
```

If you want to see the Predict happen, run the next two commands now, before you configure `r2`:

```on:r1
show bfd peers
show ip route 192.168.2.0/24
```

```text
	peer 10.0.1.1 vrf default
		ID: 3118248628
		Remote ID: 0
		Active mode
		Status: down
...
Routing entry for 192.168.2.0/24
  Known via "static", distance 50, metric 0, best
  * 10.0.2.1, via eth2, weight 1
```

`Remote ID: 0` is `Your Discriminator = 0`: `r1` has never heard from `r2`. Now finish the task on `r2`:
<!-- /only -->

```on:r2
configure terminal
no ip route 192.168.1.0/24 10.0.1.0
ip route 192.168.1.0/24 10.0.1.0 bfd
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet0/1
     bfd interval 100 min_rx 100 multiplier 3
    ip route static bfd GigabitEthernet0/1 10.0.1.0
    ip route 192.168.1.0 255.255.255.0 GigabitEthernet0/1 10.0.1.0
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/iproute_bfd/configuration/15-e/irbfd-bfd-static-route-supp.html
junos:
  cmd: |
    set routing-options static route 192.168.1.0/24 next-hop 10.0.1.0
    set routing-options static route 192.168.1.0/24 bfd-liveness-detection minimum-interval 100
    set routing-options static route 192.168.1.0/24 bfd-liveness-detection multiplier 3
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/bfd-liveness-detection-edit-routing-options.html
```

Verify the BFD session on both `r1` and `r2`:

<!-- only: srl -->
```on:r1
info from state / bfd network-instance default
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show bfd peers
show ip route 192.168.2.0/24
```
<!-- /only -->

```on:r2
show bfd peers
```

```vendors
ios-xe:
  cmd: show bfd neighbors details
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/iproute_bfd/configuration/15-e/irbfd-bfd-static-route-supp.html
```

<!-- only: srl -->
Open **Capture** on `r1–r2` with the **BFD** preset (`udp port 3784`). You will see steady BFD Control packets with `State: Up (3)` and `TTL: 255`.
<!-- /only -->
<!-- only: frr -->
On `r1` the session is up, and the primary route is back:

```text
	peer 10.0.1.1 vrf default
		ID: 3118248628
		Remote ID: 254428371
		Active mode
		Status: up
		Local timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
			Echo receive interval: 50ms
			Echo transmission interval: disabled
		Remote timers:
			Detect-multiplier: 3
			Receive interval: 300ms
			Transmission interval: 300ms
			Echo receive interval: 50ms
```

Open **Capture** on `r1–r2` with the **BFD** preset (`udp port 3784`). Each packet's IP header shows `ttl 255`, sent to port `3784`:

```text
IP (tos 0xc0, ttl 255, id 30918, offset 0, flags [DF], proto UDP (17), length 52)
    10.0.1.0.49152 > 10.0.1.1.3784:
```

tcpdump guesses a protocol from the port numbers, and it decodes packets from source port `49152` as an unrelated `BCM-LI-SHIM` header. Ignore that line; packets from other source ports decode as `BFDv1` (you'll see one in Part 4).
<!-- /only -->

### What happened

<!-- only: srl -->
While only `r1` had BFD enabled, `r1` sent `Down` packets and received no reply, so `r1` considered `to-r2` down and shifted traffic to `to-r3`. Once `r2` enabled BFD on `192.168.1.0/24`, `r2` answered `r1`'s `Down` with `Init`, both sides completed the three-way handshake to `Up`, and `r1` restored `to-r2` as active.
<!-- /only -->
<!-- only: frr -->
While only `r1` had BFD enabled, `r1` sent `Down` packets (about once a second, the not-Up rate) and received no reply, so `staticd` treated `10.0.1.1` as unusable and the AD `50` route via `r3` took over. Once `r2` enabled BFD, `r2` answered `r1`'s `Down` with `Init`, both sides completed the three-way handshake to `Up`, and `r1` restored the primary route. `r2` used FRR's defaults (300 ms, multiplier 3), which is why `r1` sees `Remote timers: 300ms`.
<!-- /only -->

<!-- only: srl -->
```show
title: Only one side configured - BFD holds the route down
text: The state between enabling BFD on r1 and on r2 in Task 1.
tables:
  "r1: 192.168.2.0/24":
    columns: [group, BFD, used]
    rows: [[to-r2, Down, "no"], [to-r3, "-", "yes (backup)"]]
simulate:
  - caption: r1 sends Down packets every interval. r2 has no BFD session, so nothing answers.
    send: [{from: r1, to: r2, label: "BFD Down", color: "#1c7ed6", drop: "r2: no session"}]
  - caption: r1 treats the to-r2 next hop as failed and uses the backup group, so h1's traffic egresses e1-2 toward r3.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: Once r2 binds BFD to its own static route, the handshake completes and r1 moves traffic back to to-r2.
    tables: {"r1: 192.168.2.0/24": {set: [[to-r2, Up, "yes"], [to-r3, "-", "no (backup)"]]}}
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#2b8a3e"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Only one side configured - BFD holds the route down
text: The state between enabling BFD on r1 and on r2 in Task 1.
tables:
  "r1: 192.168.2.0/24":
    columns: [next hop, distance, BFD, used]
    rows: [["10.0.1.1 (r2)", "1", Down, "no"], ["10.0.2.1 (r3)", "50", "-", "yes"]]
simulate:
  - caption: r1 sends Down packets every interval. r2 has no BFD session, so nothing answers.
    send: [{from: r1, to: r2, label: "BFD Down", color: "#1c7ed6", drop: "r2: no session"}]
  - caption: staticd treats 10.0.1.1 as unusable and the distance-50 route takes over, so h1's traffic egresses eth2 toward r3.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: Once r2 binds BFD to its own static route, the handshake completes and r1 restores the primary route.
    tables: {"r1: 192.168.2.0/24": {set: [["10.0.1.1 (r2)", "1", Up, "yes"], ["10.0.2.1 (r3)", "50", "-", "no"]]}}
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#2b8a3e"}]
```
<!-- /only -->

> **Think about it:** Why does RFC 5881 require `TTL = 255` on single-hop BFD packets? What attack would become possible if routers accepted BFD Control packets with any TTL?

```quiz
question: "Why does r1 move to Up only after it receives a packet whose Your Discriminator is r1's own value?"
choices:
  - text: "That proves r2 is receiving r1's packets, so the link works in both directions"
    correct: true
    why: "Hearing r2 alone shows only one direction. The echoed discriminator shows the other direction works too."
  - text: "Because discriminators are passwords that authenticate r2"
    why: "Discriminators identify the session; authentication is a separate, optional section."
  - text: "Because r1 must wait for r2's routes first"
    why: "BFD carries no routes. It only proves the forwarding path is alive."
```

```quiz
question: "Single-hop BFD packets must arrive with TTL 255. What does this protect against?"
choices:
  - text: "A spoofed BFD packet from a remote attacker: anything that crossed a router would arrive with TTL 254 or less"
    correct: true
    why: "This is the Generalized TTL Security Mechanism (GTSM). Only a device on the same link can deliver TTL 255."
  - text: "Packets looping for ever"
    why: "Any TTL limits loops. 255 is chosen so that receiving it proves the sender is one hop away."
  - text: "BFD packets being forwarded too slowly"
    why: "TTL has nothing to do with speed."
```

## Part 2 — Asymmetric timer negotiation

### The idea

Unlike OSPF — where mismatched hello or dead timers prevent an adjacency from forming at all — BFD lets each router pick its own speed. A high-capacity core router and a modest branch router do not need identical timers; they negotiate the fastest rate both sides can safely handle, independently in each direction.

Even better, you can change BFD timers on a live link without dropping the session.

### How it works

Every BFD Control packet carries three timer parameters (RFC 5880 §6.8.3–§6.8.4):

- **Desired Min TX Interval:** the fastest interval this router *wants* to send packets.
- **Required Min RX Interval:** the fastest interval this router can *receive* packets.
- **Detect Mult:** how many consecutive missed packets from the remote side trigger a failure.

For each direction, the slower side sets the pace:

| Value | Formula |
|---|---|
| `r1` actual send interval | `max(r1 Desired TX, r2 Required RX)` |
| `r2` actual send interval | `max(r2 Desired TX, r1 Required RX)` |
| `r2` detection time (noticing `r1` died) | `r1 Detect Mult × r1 actual send interval` |
| `r1` detection time (noticing `r2` died) | `r2 Detect Mult × r2 actual send interval` |

Notice the subtlety in RFC 5880 §6.8.4: each router uses the **remote** router's `Detect Mult` to compute its own detection time. When one side changes timers on an `Up` session, it sends a packet with the **Poll (`P`)** bit set. The neighbor replies with the **Final (`F`)** bit set, and the new rate takes effect without the session going down:

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant r1 as r1 (1000ms floor, Mult 3)
  participant r2 as r2 (300/200ms, Mult 4)
  r2->>r1: Control [P=1] TX=300ms, RX=200ms, Mult=4
  r1->>r2: Control [F=1] TX=1000ms, RX=1000ms, Mult=3
  Note over r1,r2: Both send every 1000ms, detect is 3s (r2) vs 4s (r1)
```
<!-- /only -->
<!-- only: frr -->
```mermaid
sequenceDiagram
  participant r1 as r1 (100/100ms, Mult 3)
  participant r2 as r2 (300/200ms, Mult 4)
  r2->>r1: Control [P=1] TX=300ms, RX=200ms, Mult=4
  r1->>r2: Control [F=1] TX=100ms, RX=100ms, Mult=3
  Note over r1,r2: r1 sends every 200ms, r2 every 300ms
```
<!-- /only -->

<!-- only: srl -->
**Predict:** Virtual SR Linux enforces a 1,000 ms floor on BFD TX/RX intervals even when you configure `100000` µs (you saw `active-transmit-interval 1000000` in Task 1). When you configure `r2` with `TX=300 ms, RX=200 ms, Mult=4`, calculate (1) how often `r2` will actually send to `r1`, (2) `r2`'s detection time for `r1`, and (3) `r1`'s detection time for `r2`.
<!-- /only -->
<!-- only: frr -->
**Predict:** `r1` asks for `TX=100 ms, RX=100 ms, Mult=3`. When you configure `r2` with `TX=300 ms, RX=200 ms, Mult=4`, calculate (1) how often each router will actually send, (2) `r2`'s detection time for `r1`, and (3) `r1`'s detection time for `r2`.
<!-- /only -->

<!-- only: srl -->
**Task 2.** On `r2` (FRR), create BFD profile `asym-srl` (`transmit-interval 300`, `receive-interval 200`, `detect-multiplier 4`) and apply it to the static route toward `r1`:
<!-- /only -->
<!-- only: frr -->
**Task 2.** On `r2`, create BFD profile `asym` (`transmit-interval 300`, `receive-interval 200`, `detect-multiplier 4`) and apply it to the static route toward `r1`:
<!-- /only -->

<!-- only: srl -->
```on:r2
configure terminal
bfd
 profile asym-srl
  transmit-interval 300
  receive-interval 200
  detect-multiplier 4
 exit
exit
no ip route 192.168.1.0/24 10.0.1.0 bfd
ip route 192.168.1.0/24 10.0.1.0 bfd profile asym-srl
end
```
<!-- /only -->
<!-- only: frr -->
```on:r2
configure terminal
bfd
 profile asym
  transmit-interval 300
  receive-interval 200
  detect-multiplier 4
 exit
exit
ip route 192.168.1.0/24 10.0.1.0 bfd profile asym
end
```
<!-- /only -->

<!-- only: srl -->
Inspect the negotiated session details on both `r2` and `r1`:
<!-- /only -->
<!-- only: frr -->
Inspect the session on both ends:
<!-- /only -->

```on:r2
show bfd peer 10.0.1.0
```

<!-- only: srl -->
```on:r1
info from state / bfd network-instance default
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show bfd peer 10.0.1.1
```
<!-- /only -->

<!-- only: srl -->
Check `r2`'s output (`Local timers` vs `Remote timers`) and `r1`'s `active-transmit-interval`, `active-receive-interval`, and `remote-multiplier`.
<!-- /only -->
<!-- only: frr -->
`r2` shows its own values under `Local timers` and what `r1` advertised under `Remote timers`:

```text
		Status: up
		Uptime: 9 second(s)
		Local timers:
			Detect-multiplier: 4
			Receive interval: 200ms
			Transmission interval: 300ms
		Remote timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
```

`Uptime` kept counting from Task 1: entering the route again with a new profile replaced the line in place, so the session never went down while the timers changed. (Had you removed the route first with `no ip route … bfd`, the session would have lost its only client and been deleted, and FRR would have built a new one with a new `ID` and `Uptime` back at zero.)
<!-- /only -->

### What happened

<!-- only: srl -->
Because virtual SR Linux floors its Required Min RX to `1000 ms`, `r2` slowed its actual transmit rate from `300 ms` to `max(300, 1000) = 1000 ms`. Even though both sides send once per second, their detection times are still asymmetric because of their multipliers: `r2` detects `r1` dead in `3 × 1000 ms = 3000 ms`, while `r1` detects `r2` dead in `4 × 1000 ms = 4000 ms`.
<!-- /only -->
<!-- only: frr -->
FRR prints the *advertised* values, not the result, so you do the negotiation yourself. `r1` sends at `max(100, 200) = 200 ms`, because `r2` said it can't receive faster than 200 ms. `r2` sends at `max(300, 100) = 300 ms`. Detection times are asymmetric too, because each side multiplies by the *other* side's multiplier: `r2` declares `r1` dead after `3 × 200 ms = 600 ms` of silence, while `r1` waits `4 × 300 ms = 1200 ms` for `r2`.
<!-- /only -->

<!-- only: srl -->
On hardware routers without a virtual timer floor, the exact same formula would yield `max(100, 200) = 200 ms` from `r1` (`600 ms` detect) and `max(300, 100) = 300 ms` from `r2` (`1200 ms` detect). In both cases, the session stays `Up` throughout the change via the Poll/Final handshake.
<!-- /only -->
<!-- only: frr -->
The change rode on a Poll/Final exchange, so the session stayed `Up` throughout.
<!-- /only -->

<!-- only: srl -->
```show
title: Each direction runs at its own speed
text: Task 2 on hardware without the virtual 1,000 ms floor. r1 offers TX 100 ms, RX 100 ms, Mult 3; r2 offers TX 300 ms, RX 200 ms, Mult 4.
tables:
  Negotiated:
    columns: [direction, send interval, detect time]
    rows: [["r1 sends", "max(100, 200) = 200 ms", "r2 detects r1: 3 × 200 = 600 ms"], ["r2 sends", "max(300, 100) = 300 ms", "r1 detects r2: 4 × 300 = 1200 ms"]]
simulate:
  - caption: r2 changes its timers on a live session, so it sets the Poll bit and advertises its new values.
    send: [{from: r2, to: r1, label: "Poll", color: "#1c7ed6", pdu: {proto: BFD Control, State: Up, Poll (P): "1", Desired Min TX: 300 ms, Required Min RX: 200 ms, Detect Mult: "4"}, tag: [Poll (P), Detect Mult]}]
  - caption: r1 answers with the Final bit. Both apply the new rates, and the session never leaves Up.
    send: [{from: r1, to: r2, label: "Final", color: "#2b8a3e", pdu: {proto: BFD Control, State: Up, Final (F): "1", Desired Min TX: 100 ms, Required Min RX: 100 ms, Detect Mult: "3"}, tag: [Final (F)]}]
  - caption: Each side detects failure using the remote side's multiplier times the remote side's send interval. That's why r1's detect time (1200 ms) uses r2's Mult 4.
```

```show
title: In this lab, both directions send about once a second
text: Step through the four seconds after Task 2's Poll and Final, as captured on r2's eth1.
simplifies: "Each packet's time only, counted from r1's Final; the fields are the same in every packet."
scene:
  type: lanes
  lanes: [{r1: "r1 → r2"}, {r2: "r2 → r1"}]
  slots: [{a: "0–1 s"}, {b: "1–2 s"}, {c: "2–3 s"}, {d: "3–4 s"}]
  from: "routing-bfd Task 2, tcpdump on r2 eth1, decoded with tshark 4.2; show bfd peer on r2"
simulate:
  - caption: "r2 sets the Poll bit with TX 300 ms, RX 200 ms and Detect Mult 4. r1 answers Final 2.7 ms later, and the session never leaves Up. In the first second r1 sends at +0.25 s and r2 at +0.99 s."
    pins: {now: a}
    mark: {r1.a: {text: "+0.25 s", tone: info}, r2.a: {text: "+0.99 s", tone: info}}
  - caption: "r1 requires 1,000 ms, so r2 can't send faster than that, whatever it asks for. Each sender spaces its packets a little under the interval, as RFC 5880 §6.8.7 allows."
    pins: {now: b}
    mark: {r1.b: {text: "+1.02 s, +1.79 s", tone: info}, r2.b: {text: "+1.78 s", tone: info}}
  - caption: "Same pace in the third second: r1 at +2.55 s, r2 at +2.77 s."
    pins: {now: c}
    mark: {r1.c: {text: "+2.55 s", tone: info}, r2.c: {text: "+2.77 s", tone: info}}
  - caption: "The rates match, but the detect times don't. r2 waits for 3 of r1's packets: 3 × 1,000 ms = 3 s. r1 uses r2's Detect Mult 4: 4 × 1,000 ms = 4 s."
    pins: {now: d}
    mark: {r1.d: {text: "+3.32 s · r2 waits 3 s", tone: warn}, r2.d: {text: "+3.69 s · r1 waits 4 s", tone: warn}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Each direction runs at its own speed
text: Task 2. r1 offers TX 100 ms, RX 100 ms, Mult 3; r2 offers TX 300 ms, RX 200 ms, Mult 4.
tables:
  Negotiated:
    columns: [direction, send interval, detect time]
    rows: [["r1 sends", "max(100, 200) = 200 ms", "r2 detects r1: 3 × 200 = 600 ms"], ["r2 sends", "max(300, 100) = 300 ms", "r1 detects r2: 4 × 300 = 1200 ms"]]
simulate:
  - caption: r2 changes its timers on a live session, so it sets the Poll bit and advertises its new values.
    send: [{from: r2, to: r1, label: "Poll", color: "#1c7ed6", pdu: {proto: BFD Control, State: Up, Poll (P): "1", Desired Min TX: 300 ms, Required Min RX: 200 ms, Detect Mult: "4"}, tag: [Poll (P), Detect Mult]}]
  - caption: r1 answers with the Final bit. Both apply the new rates, and the session never leaves Up.
    send: [{from: r1, to: r2, label: "Final", color: "#2b8a3e", pdu: {proto: BFD Control, State: Up, Final (F): "1", Desired Min TX: 100 ms, Required Min RX: 100 ms, Detect Mult: "3"}, tag: [Final (F)]}]
  - caption: Each side detects failure using the remote side's multiplier times the remote side's send interval. That's why r1's detect time (1200 ms) uses r2's Mult 4.
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: the Poll sequence rules, and why they're ordered that way</summary>

A timer change is dangerous on a live session: if one side starts sending slower before the other side has stretched its detection time, the other side declares the session dead for no reason. RFC 5880 §6.8.3 orders every change to prevent that.

- Any change to `Desired Min TX` or `Required Min RX` starts a **Poll sequence**: the router sets `P` on every packet until a packet with `F` comes back.
- **Slowing down your sending** (raising `Desired Min TX`): keep sending at the *old*, faster rate until the `F` arrives. Only then slow down, because by then the peer has seen the new value and lengthened its detection time.
- **Asking for faster packets** (lowering `Required Min RX`): keep timing the peer out with the *old*, longer detection time until the `F` arrives, so the peer has a chance to speed up first.
- **The peer lowers its `Required Min RX`**: you must start sending at the faster rate at once (RFC 5880 §6.8.3); faster packets can't cause a false failure.
- A changed `Detect Mult` needs no Poll (RFC 5880 §6.8.12); it simply applies to the next detection time the peer calculates.

A `Required Min RX` of `0` means "don't send me periodic packets at all", which a router uses when it only wants Echo or Demand mode.

**Demand mode** (the `D` bit, RFC 5880 §6.6) goes further: once `Up`, a system can ask the other to stop periodic Control packets, and sends a short Poll sequence only when it wants to check the path, relying on some other means (such as Echo) in between. RFC 5880 §3.2 describes it as useful where periodic packets would be onerous, such as a system with a very large number of sessions.

</details>

> **Think about it:** Why does RFC 5880 §6.8.7 apply up to 25% random jitter (subtracting 0–25% from each transmit interval) when sending BFD packets? What could go wrong if every system on a subnetwork transmitted in lockstep?

<!-- only: srl -->
```quiz
question: "r1 has Required Min RX 1,000 ms and r2 has Desired Min TX 300 ms. How often does r2 actually send to r1?"
choices:
  - text: "Every 1,000 ms, because the slower of r2's TX wish and r1's RX limit sets the pace"
    correct: true
    why: "r2 must never send faster than r1 says it can receive: max(300, 1000) = 1000 ms."
  - text: "Every 300 ms, because each side sends at its own desired rate"
    why: "The desired rate is only a wish. The receiver's required minimum caps it."
  - text: "The session won't come up with mismatched timers"
    why: "Unlike OSPF hellos, BFD timers are negotiated, so mismatches are fine."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "r1 has Desired Min TX 100 ms and r2 has Required Min RX 200 ms. How often does r1 actually send to r2?"
choices:
  - text: "Every 200 ms, because the slower of r1's TX wish and r2's RX limit sets the pace"
    correct: true
    why: "r1 must never send faster than r2 says it can receive: max(100, 200) = 200 ms."
  - text: "Every 100 ms, because each side sends at its own desired rate"
    why: "The desired rate is only a wish. The receiver's required minimum caps it."
  - text: "The session won't come up with mismatched timers"
    why: "Unlike OSPF hellos, BFD timers are negotiated, so mismatches are fine."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "r2 uses Detect Mult 4 and sends every 1,000 ms. r1 uses Mult 3. How long does r1 take to declare r2 dead?"
choices:
  - text: "4,000 ms: r1 uses the remote side's multiplier times r2's actual send interval"
    correct: true
    why: "Each router tells the other how many packets it may miss. RFC 5880 §6.8.4."
  - text: "3,000 ms: r1 uses its own multiplier"
    why: "r1's Mult 3 is what r2 uses to detect r1, not the other way round."
  - text: "900 ms, FRR's default"
    why: "The defaults are replaced by the negotiated values once the session is up."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "r2 uses Detect Mult 4 and sends every 300 ms. r1 uses Mult 3. How long does r1 take to declare r2 dead?"
choices:
  - text: "1,200 ms: r1 uses the remote side's multiplier times r2's actual send interval"
    correct: true
    why: "Each router tells the other how many packets it may miss. RFC 5880 §6.8.4."
  - text: "900 ms: r1 uses its own multiplier"
    why: "r1's Mult 3 is what r2 uses to detect r1, not the other way round."
  - text: "300 ms: one missed packet"
    why: "The defaults are replaced by the negotiated values once the session is up."
```
<!-- /only -->

## Part 3 — Sub-second failover for static routes

### The idea

Right now, `r1–r2` is protected by BFD, but `r2–r4` is not. If `r2` stops forwarding toward `r4`, `r4` still believes its primary route (`192.168.1.0/24` via `10.0.3.0`) is healthy because `r4 eth1` is still up. Return traffic from `h2` to `h1` gets blackholed at `r2`.

<!-- only: srl -->
Binding BFD to `r4`'s primary static route closes the gap. The moment `bfdd` declares `10.0.3.0` down, it reports that to its client, and the primary route is withdrawn so that the AD `50` floating backup via `r3` takes over within about a second.
<!-- /only -->
<!-- only: frr -->
Binding BFD to `r4`'s primary static route closes the gap. The moment `bfdd` declares `10.0.3.0` down, it reports that to `staticd` (through zebra), which stops installing the primary route, and the AD `50` floating backup via `r3` takes over within about a second. FRR's static route monitoring removes a route from the Routing Information Base while its BFD session is down ([FRR BFD](https://docs.frrouting.org/en/stable-10.4/bfd.html)).
<!-- /only -->

### How it works

<!-- only: srl -->
BFD itself never touches the routing table; it acts as a fast event source for routing clients (`staticd` on FRR, `static_route_mgr` on SR Linux):
<!-- /only -->
<!-- only: frr -->
BFD itself never touches the routing table; it acts as a fast event source for routing clients (`staticd`, `ospfd`, `bgpd` on FRR):
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart TD
  A[BFD session to 10.0.3.0 goes Down] --> B[bfdd notifies staticd / zebra]
  B --> C[Primary route AD 1 via r2 withdrawn from FIB]
  C --> D[Floating backup AD 50 via r3 promoted into FIB]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart TD
  A[BFD session to 10.0.3.0 goes Down] --> B[bfdd notifies staticd]
  B --> C[Primary route AD 1 via r2 withdrawn from FIB]
  C --> D[Floating backup AD 50 via r3 promoted into FIB]
```
<!-- /only -->

<!-- only: srl -->
```show
title: BFD-triggered failover from r2 to r3
text: When r2 stops answering BFD, both r1 and r4 withdraw their primary routes and shift h1–h2 traffic onto r3 within a second.
simulate:
  - caption: "Normally h1's traffic for h2 goes north, on the distance-1 static routes: h1 → r1 → r2 → r4 → h2."
    send:
      - {path: [h1, r1, r2, r4, h2], label: "Normal traffic via r2", color: "#2b8a3e"}
  - caption: "r2 stops answering. r4's BFD session to 10.0.3.0 misses its packets three intervals in a row and goes Down; r1's session to r2 does the same."
    send:
      - {from: r4, to: r2, label: "BFD: no reply", color: "#c92a2a", drop: "r2 silent"}
    ports: {r4:eth1: {text: "BFD Down", tone: bad}, r1:e1-1: {text: "BFD Down", tone: bad}}
  - caption: "BFD tells the static route process, which withdraws the primary routes and promotes the backups via r3. Within a second traffic flows h1 → r1 → r3 → r4 → h2."
    send:
      - {path: [h1, r1, r3, r4, h2], label: "Failover traffic via r3", color: "#e8590c"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: BFD-triggered failover from r2 to r3
text: When r2 stops answering BFD, both r1 and r4 withdraw their primary routes and shift h1–h2 traffic onto r3 within a second or so.
simulate:
  - caption: Normal state. h1's traffic for h2 crosses r1, r2 and r4, and BFD sessions run on r1–r2 and r2–r4.
    send: [{path: [h1, r1, r2, r4, h2], label: "Normal traffic via r2", color: "#2b8a3e"}]
  - caption: r2 stops answering. r1 and r4 each miss Detect Mult packets in a row, so bfdd declares the session Down and tells staticd.
    ports: {r1:eth1: {text: "BFD Down", tone: bad}, r4:eth1: {text: "BFD Down", tone: bad}}
    send: [{from: r4, to: r2, label: "BFD timeout (Down)", color: "#c92a2a", drop: "r2 not answering"}]
  - caption: staticd withdraws each distance-1 route via r2, and the distance-50 floating routes via r3 enter the FIB. Traffic flows through r3 within a second or so.
    send: [{path: [h1, r1, r3, r4, h2], label: "Failover traffic via r3", color: "#e8590c"}]
```
<!-- /only -->

```show
title: Before Task 3 - the unprotected r2–r4 link
text: r1–r2 runs BFD; r2–r4 does not. r2 stops forwarding toward r4, but r4's eth1 stays up.
tables:
  "r4: 192.168.1.0/24":
    columns: [next hop, distance, in FIB]
    rows: [["10.0.3.0 (r2)", "1", "yes"], ["10.0.4.0 (r3)", "50", "no"]]
simulate:
  - caption: h2's replies egress r4's eth1 toward r2, where they die. Nothing tells r4, because its interface is still up.
    ports: {r4:eth1: {text: "up, no BFD", tone: warn}}
    send: [{path: [h2, r4, r2], label: "dst 192.168.1.10", color: "#c92a2a", drop: "r2 not forwarding"}]
  - caption: After Task 3, r4's BFD session to 10.0.3.0 misses three packets in a row and goes Down. zebra removes the distance-1 route and installs the floating one.
    ports: {r4:eth1: {text: "BFD Down", tone: bad}}
    tables: {"r4: 192.168.1.0/24": {set: [["10.0.3.0 (r2)", "1", "no (BFD down)"], ["10.0.4.0 (r3)", "50", "yes"]]}}
  - caption: Return traffic now egresses eth2 toward r3, under a second after the failure.
    send: [{path: [h2, r4, r3, r1, h1], label: "dst 192.168.1.10", color: "#2b8a3e"}]
```

**Predict:** Once `r2–r4` runs BFD and `r2` freezes while `h1` pings `h2` at 5 packets/second, roughly how many pings will be lost before traffic switches to `r3`? Use the detection times from Part 2.

**Task 3.** Enable BFD on the `r2–r4` static routes on both `r2` and `r4`:

```on:r2
configure terminal
no ip route 192.168.2.0/24 10.0.3.1
ip route 192.168.2.0/24 10.0.3.1 bfd
end
```

```on:r4
configure terminal
no ip route 192.168.1.0/24 10.0.3.0
ip route 192.168.1.0/24 10.0.3.0 bfd
end
```

<!-- only: srl -->
Verify the new `r2–r4` BFD session on `r4`:
<!-- /only -->
<!-- only: frr -->
Verify the new `r2–r4` session on `r4`:
<!-- /only -->

```on:r4
show bfd peers
show ip route 192.168.1.0/24
```

```vendors
ios-xe:
  cmd: |
    show bfd neighbors
    show ip route 192.168.1.0
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/iproute_bfd/configuration/15-e/irbfd-bfd-static-route-supp.html
junos:
  cmd: show route 192.168.1.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```

**What if r2 freezes?** A frozen router is the case BFD exists for: its links stay up, but nothing comes back. Start **Steady ping h1 → h2 (30 s)** from the **Tests** panel. While it runs, make `r2` drop everything it receives, in its Linux shell:

```bash on:r2
for i in eth1 eth2; do tc qdisc add dev $i clsact; tc filter add dev $i ingress matchall action drop; done
```

Then look at both edges and trace the path:

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
info from state / bfd network-instance default
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 192.168.2.0/24
show bfd peer 10.0.1.1
```
<!-- /only -->

```on:r4
show ip route 192.168.1.0/24
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

<!-- only: srl -->
In one run, `r1`'s route to `192.168.2.0/24` showed no primary next hop, only the backup `10.0.2.0/31 (indirect/local)` on `ethernet-1/2.0`, and its session to `r2`:
<!-- /only -->
<!-- only: frr -->
```text
Routing entry for 192.168.2.0/24
  Known via "static", distance 50, metric 0, best
  * 10.0.2.1, via eth2, weight 1
...
		Status: init
		Diagnostics: control detection time expired
```
<!-- /only -->

<!-- only: srl -->
```text
        session-state INIT
        remote-session-state DOWN
        ...
        local-diagnostic-code DETECTION_TIMEOUT
```
<!-- /only -->
<!-- only: frr -->
```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.037 ms
 2  10.0.2.1  0.017 ms
 3  10.0.4.1  0.019 ms
 4  192.168.2.10  0.020 ms
```
<!-- /only -->

<!-- only: srl -->
```text
Routing entry for 192.168.1.0/24
  Known via "static", distance 50, metric 0, best
  * 10.0.4.0, via eth2, weight 1
```

```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.587 ms
 2  10.0.2.1  0.370 ms
 3  10.0.4.1  0.414 ms
 4  192.168.2.10  0.421 ms
```

Both edges moved to `r3`. In one run of a 40-ping version, the steady ping lost 12 packets (`40 packets transmitted, 28 received, 30% packet loss`); the count varies from run to run. Unfreeze `r2` and watch the traceroute return to `10.0.1.1`:
<!-- /only -->
<!-- only: frr -->
Both edges moved to `r3`. The steady ping lost a handful of packets (`40 packets transmitted, 32 received, 20% packet loss` in one run of a 40-ping version). Unfreeze `r2` and watch the traceroute return to `10.0.1.1`:
<!-- /only -->

```bash on:r2
for i in eth1 eth2; do tc qdisc del dev $i clsact; done
```

### What happened

<!-- only: srl -->
`r2` stopped hearing anything but kept sending, so its neighbors stopped hearing *answers*. `r4`'s session went `Up → Down` after FRR's default `3 × 300 ms`. `zebra` removed `10.0.3.0` from the kernel FIB, and the floating backup via `10.0.4.0` (`r3`) became active.

`r1`'s session to `r2` timed out too (`DETECTION_TIMEOUT`), and SR Linux switched the next-hop group to its backup, `to-r3`. `r1`'s side is the slower one: in this virtual lab that session runs at the `1000 ms` floor from Part 2.

`r1` then shows `INIT`: it still hears `r2`'s `DOWN` packets (they leave `r2` fine), but `r2` never hears `r1`, so the handshake can't complete. Nothing in the topology changed, and no link went down.
<!-- /only -->
<!-- only: frr -->
`r2` stopped hearing anything but kept sending, so its neighbors stopped hearing *answers*. `r4`'s session went `Up → Down` after `3 × 300 ms`; `r1`'s after `4 × 300 ms` (Part 2's asymmetry). `r1` then shows `Status: init`: it still hears `r2`'s `Down` packets (they leave `r2` fine), but `r2` never hears `r1`, so the handshake can't complete. Each `staticd` withdrew its BFD-bound route, and the floating backups via `r3` took over. Nothing in the topology changed, and no link went down.
<!-- /only -->

<details class="deeper"><summary>Going deeper: what single-hop BFD can't see</summary>

<!-- only: srl -->
Try pulling only the `r2–r4` cable instead (`labctl link routing-bfd r2:eth2 down`). `r4` fails over, but the ping keeps losing most packets: in one run, `40 packets transmitted, 16 received, +2 errors, 60% packet loss`, and the traceroute stops at `r1`.
<!-- /only -->
<!-- only: frr -->
Try pulling only the `r2–r4` cable instead (`labctl link routing-bfd-frr r2:eth2 down`). `r4` fails over within a second, but the ping keeps losing most packets: in one run, `40 packets transmitted, 10 received, 75% packet loss`.
<!-- /only -->

<!-- only: srl -->
The `r1–r2` session is still `Up`, because `r1` and `r2` can still hear each other, so `r1` keeps sending to `r2`, which has no route left to `192.168.2.0/24` and answers with an Internet Control Message Protocol (ICMP) "network unreachable" error (the `+2 errors`). Single-hop BFD tells you a neighbor is alive, not that the neighbor's onward path works. A routing protocol (or multi-hop BFD between the edges) covers that. Bring the link back up when you're done.
<!-- /only -->
<!-- only: frr -->
The `r1–r2` session is still `Up`, because `r1` and `r2` can still hear each other, so `r1` keeps sending to `r2`, which has no route left to `192.168.2.0/24`. Single-hop BFD tells you a neighbor is alive, not that the neighbor's onward path works. A routing protocol (or multi-hop BFD between the edges) covers that. Bring the link back up when you're done.
<!-- /only -->

</details>

```quiz
question: "When r4's BFD session to 10.0.3.0 goes Down, which part of r4 removes the primary route?"
choices:
  - text: "BFD only reports the event; staticd and zebra withdraw the route and promote the floating backup"
    correct: true
    why: "BFD is a liveness service. Its clients (static routes, OSPF, BGP) decide what to do with the news."
  - text: "bfdd edits the kernel routing table itself"
    why: "BFD never touches the routing table directly."
  - text: "Nothing: BFD only logs the failure"
    why: "A static route bound with bfd is withdrawn as soon as the session goes Down."
```

```quiz
question: "Pinging at 5 packets a second with r4's 300 ms × 3 detection, roughly how many pings are lost in r4's direction when r2 freezes?"
choices:
  - text: "About five: detection takes about 900 ms, then the backup is installed"
    correct: true
    why: "900 ms at 5 per second is four or five packets. A plain static route would lose all of them for ever if the port stayed up."
  - text: "None: BFD fails over before the first packet is lost"
    why: "BFD must miss three packets before declaring the peer down; packets sent during that time are lost."
  - text: "Several hundred, as with OSPF's 40-second dead timer"
    why: "That's the slow detection BFD is there to replace."
```

<details class="deeper"><summary>Going deeper: the failover timeline, and which detector fired</summary>

A failover takes the sum of several steps, and only the first is BFD:

1. **Detection.** BFD's detection time: the peer's multiplier times the negotiated interval, 900 ms with FRR's defaults, counted from the last packet heard (RFC 5880 §6.8.4). The failure itself falls somewhere between two packets, so the outage seen at this step is between about 600 and 900 ms.
2. **Notification.** The BFD daemon tells its clients. On FRR, `bfdd` tells `staticd` (through `zebra`); on SR Linux, the BFD manager tells `static_route_mgr` through the next-hop group that asked for the session.
3. **Route change.** The client withdraws the route, and the RIB promotes the next best one, here the distance-50 floating static.
<!-- only: srl -->
4. **FIB programming.** The new route is written into the forwarding plane: on FRR, `zebra` sends the change to the Linux kernel over netlink; SR Linux uses its own forwarding programming. How long it takes depends on the platform, how many routes change, and whether they share a next-hop object that can be updated once; on the small software routers in this lab it's too quick to notice next to the detection time.
<!-- /only -->
<!-- only: frr -->
4. **FIB programming.** The new route is written into the forwarding plane: on FRR, zebra sends the change to the Linux kernel over netlink; SR Linux uses its own forwarding programming. How long it takes depends on the platform, how many routes change, and whether they share a next-hop object that can be updated once; on the small software routers in this lab it's too quick to notice next to the detection time.
<!-- /only -->
5. **The other direction.** Traffic is two-way. The return path only heals when the router at the other end does the same, on its own BFD session and with its own detection time.

So with 300 ms × 3 and pings every 200 ms, expect four or five lost pings in each direction that BFD protects.

**Carrier beats BFD.** When you take a link down with **Take link down** or `labctl link`, the interface itself loses carrier, and routes that use that interface are withdrawn at once, without waiting for BFD. BFD earns its keep in the failures that keep the carrier up: a frozen neighbor, a broken switch in the middle, a one-way fiber, a forwarding-plane bug.

FRR's `bfdd` doesn't react to the carrier loss itself (its zebra adapter disables sessions only when an interface is deleted, and has no handler for link down), so after a cable pull the session still times out with `Control Detection Time Expired`, but the route on the dead interface is already gone by then. To tell which detector acted, compare the route change's timing with the interface event, not the BFD diagnostic.

**One session, many clients.** A router should keep one BFD session per data path, however many clients ask for it (RFC 5882 §2), and clients of the same control protocols must share it (§4.4). If static routes, OSPF and BGP all watch `10.0.3.0`, they share one session, and one detection wakes all three.

</details>

## Part 4 — Asynchronous mode vs Echo mode

### The idea

In Asynchronous mode (Parts 1–3), every BFD packet travels up to the neighbor's BFD daemon (control plane) to be processed. A system with many BFD sessions, very short packet intervals, or both can run out of processor time ([RFC 5880 §7](https://www.rfc-editor.org/rfc/rfc5880.html#section-7)).

**BFD Echo mode** (RFC 5880 §3.2, RFC 5881 §4) shifts the fast heartbeat into the neighbor's **forwarding plane**. Router A sends a UDP port **3785** packet addressed to *its own* IP address, but to B's Ethernet MAC address. Router B doesn't hand it to `bfdd` at all. Its normal IP forwarding table simply routes the packet straight back to A.

### How it works

Echo mode does not replace Asynchronous Control packets; it runs alongside them. Control packets on UDP **3784** still maintain the session and negotiate parameters, while fast Echo packets on UDP **3785** handle sub-second liveness:

```mermaid
sequenceDiagram
  participant r2 as r2 (FRR)
  participant r4 as r4 (FRR)
  Note over r2,r4: Async mode (UDP 3784): control plane to control plane
  r2->>r4: BFD Control (UDP 3784)
  r4->>r2: BFD Control (UDP 3784)
  Note over r2,r4: Echo mode (UDP 3785): looped by neighbor FIB
  r4->>r2: Echo (dst=10.0.3.1, UDP 3785)
  r2-->>r4: Looped by r2 FIB back to 10.0.3.1
```

Echo relies on the neighbor looping a packet straight back to the sender on the same link. RFC 5883 §3 says Echo MUST NOT be used over multiple hops, because intermediate hops would route the packets back and the whole path would not be verified.

So Echo mode only works on **single-hop** links. On some platforms it also doesn't work together with unicast Reverse Path Forwarding (uRPF): Cisco's Internetwork Operating System (IOS) documentation says sessions flap when both are enabled ([Cisco IOS BFD](https://www.cisco.com/en/US/docs/ios-xml/ios/iproute_bfd/configuration/15-1s/irb-bi-fwd-det.html)). RFC 5881 §2 likewise says ingress filtering is incompatible with the way Echo packets are sent.

<!-- only: srl -->
```show
title: BFD Echo mode (UDP 3785) alongside Control (UDP 3784)
text: After Task 4, Live mode on r2–r4 shows fast 50 ms Echo loops on UDP 3785 alongside Control packets on UDP 3784.
live:
  link: r2:eth2
  filter: udp port 3785 or udp port 3784
  color: "#2b8a3e"
simulate:
  - caption: "r4 sends a BFD Echo packet on UDP port 3785, addressed to itself, 10.0.3.1, but with r2's MAC as the destination MAC. r2's BFD daemon never sees it."
    send:
      - from: r4
        to: r2
        label: "Echo dst=10.0.3.1 (UDP 3785)"
        color: "#e8590c"
        pdu: {proto: BFD Echo, Destination MAC: r2 eth2's MAC, Source IP: 10.0.3.1, Destination IP: 10.0.3.1, Destination port: 3785}
        tag: [Destination IP, Destination MAC]
  - caption: "r2's FIB looks up 10.0.3.1, finds it directly connected out of eth2 and forwards the packet straight back. Each Echo that returns proves r2's forwarding works, every 50 ms."
    send:
      - {from: r2, to: r4, label: "Echo looped by FIB", color: "#c2255c"}
  - caption: "Control packets on UDP port 3784 keep running alongside, at a slower rate, to keep the session itself up."
    send:
      - from: r2
        to: r4
        label: "Control (UDP 3784)"
        color: "#1c7ed6"
        pdu: {proto: BFD Control, Source IP: 10.0.3.0, Destination IP: 10.0.3.1, Destination port: 3784, State: Up}
        tag: [Destination port, State]
```
<!-- /only -->
<!-- only: frr -->
```show
title: BFD Echo mode (UDP 3785) alongside Control (UDP 3784)
text: After Task 4, Live mode on r2–r4 shows fast 50 ms Echo loops on UDP 3785 alongside Control packets on UDP 3784.
live:
  link: r2:eth2
  filter: udp port 3785 or udp port 3784
  color: "#2b8a3e"
simulate:
  - caption: r4 sends an Echo packet addressed to itself, 10.0.3.1, on UDP port 3785, but with r2's MAC as the destination MAC, so it goes to r2.
    send: [{from: r4, to: r2, label: "Echo dst=10.0.3.1 (UDP 3785)", color: "#e8590c", pdu: {proto: BFD Echo, Source IP: "10.0.3.1", Destination IP: "10.0.3.1", Dst port: UDP 3785, Dst MAC: r2 eth2}, tag: [Destination IP, Dst port]}]
  - caption: r2's forwarding plane sees 10.0.3.1 is connected on eth2 and sends the packet straight back. r2's BFD daemon never sees it, so the loop tests r2's forwarding every 50 ms.
    send: [{from: r2, to: r4, label: "Echo looped by FIB", color: "#c2255c", pdu: {proto: BFD Echo, Source IP: "10.0.3.1", Destination IP: "10.0.3.1", Dst MAC: r4 eth1}, new: [Dst MAC], tag: [Dst MAC]}]
  - caption: Control packets on UDP port 3784 still run between the two daemons, more slowly, to keep the session and its parameters.
    send: [{from: r2, to: r4, label: "Control (UDP 3784)", color: "#1c7ed6", pdu: {proto: BFD Control, Source IP: "10.0.3.0", Destination IP: "10.0.3.1", Dst port: UDP 3784, State: Up}, tag: [Dst port, State]}]
```
<!-- /only -->

**Predict:** When you open **Capture** on `r2–r4` after enabling Echo mode with a 50 ms echo interval, what destination IP address and UDP port will you see inside the Echo packets sent by `r4` (`10.0.3.1`)?

<!-- only: srl -->
**Task 4.** On both `r2` and `r4` (FRR), create BFD profile `fast-echo` (`transmit-interval 100`, `receive-interval 100`, `detect-multiplier 3`, `echo-mode`, `echo transmit-interval 50`, `echo receive-interval 50`) and bind it to the `r2–r4` static routes:
<!-- /only -->
<!-- only: frr -->
**Task 4.** On both `r2` and `r4`, create BFD profile `fast-echo` (`transmit-interval 100`, `receive-interval 100`, `detect-multiplier 3`, `echo-mode`, `echo transmit-interval 50`, `echo receive-interval 50`) and bind it to the `r2–r4` static routes:
<!-- /only -->

```on:r2
configure terminal
bfd
 profile fast-echo
  transmit-interval 100
  receive-interval 100
  detect-multiplier 3
  echo-mode
  echo transmit-interval 50
  echo receive-interval 50
 exit
exit
no ip route 192.168.2.0/24 10.0.3.1 bfd
ip route 192.168.2.0/24 10.0.3.1 bfd profile fast-echo
end
```

```on:r4
configure terminal
bfd
 profile fast-echo
  transmit-interval 100
  receive-interval 100
  detect-multiplier 3
  echo-mode
  echo transmit-interval 50
  echo receive-interval 50
 exit
exit
no ip route 192.168.1.0/24 10.0.3.0 bfd
ip route 192.168.1.0/24 10.0.3.0 bfd profile fast-echo
end
```

<!-- only: srl -->
Verify Echo mode on `r4`, and capture `udp port 3785 or udp port 3784` on `r2–r4`:
<!-- /only -->
<!-- only: frr -->
Verify Echo mode on `r4`, then capture on its link to `r2`:
<!-- /only -->

```on:r4
show bfd peer 10.0.3.0
```

<!-- only: srl -->
In `show bfd peer 10.0.3.0`, look under **Local timers** for `Echo transmission interval: 50ms` (it read `disabled` before Task 4). Under **Remote timers**, look for `Echo receive interval: 50ms`. In **Capture**, watch UDP `3785` packets with `src=10.0.3.1, dst=10.0.3.1` looping every 50 ms.
<!-- /only -->
<!-- only: frr -->
```text
		Local timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
			Echo receive interval: 50ms
			Echo transmission interval: 50ms
```

```bash on:r4
timeout 2 tcpdump -lnei eth1 -c 6 udp port 3785
timeout 2 tcpdump -lnvi eth1 -c 2 udp port 3784
```

```text
aa:c1:ab:64:db:a6 > aa:c1:ab:11:31:98, ethertype IPv4 (0x0800), length 66: 10.0.3.1.3785 > 10.0.3.1.3785: BFD, Echo, length: 24
aa:c1:ab:11:31:98 > aa:c1:ab:64:db:a6, ethertype IPv4 (0x0800), length 66: 10.0.3.1.3785 > 10.0.3.1.3785: BFD, Echo, length: 24
aa:c1:ab:11:31:98 > aa:c1:ab:64:db:a6, ethertype IPv4 (0x0800), length 66: 10.0.3.0.3785 > 10.0.3.0.3785: BFD, Echo, length: 24
aa:c1:ab:64:db:a6 > aa:c1:ab:11:31:98, ethertype IPv4 (0x0800), length 66: 10.0.3.0.3785 > 10.0.3.0.3785: BFD, Echo, length: 24
```

```text
    10.0.3.0.49153 > 10.0.3.1.3784: BFDv1, length: 24
	Control, State Up, Flags: [none], Diagnostic: No Diagnostic (0x00)
	Detection Timer Multiplier: 3 (300 ms Detection time), BFD Length: 24
	My Discriminator: 0x13ae8cf0, Your Discriminator: 0xb9dcb2b4
	  Desired min Tx Interval:     100 ms
	  Required min Rx Interval:    100 ms
	  Required min Echo Interval:   50 ms
```
<!-- /only -->

### What happened

<!-- only: srl -->
With Echo mode active, `r4` sends UDP `3785` packets addressed to itself (`10.0.3.1`) with `r2`'s Ethernet MAC. `r2`'s Linux FIB looks up `10.0.3.1`, finds it directly connected out `eth2`, and forwards the packet straight back without touching `r2`'s BFD daemon. That tests `r2`'s actual forwarding path every 50 ms, while Control packets continue on UDP `3784`.
<!-- /only -->
<!-- only: frr -->
With Echo mode active, `r4` sends UDP `3785` packets from and to itself (`10.0.3.1 > 10.0.3.1`), framed to `r2`'s MAC (`aa:c1:ab:11:31:98` in our run; containerlab picks new MACs at each start). `r2`'s kernel looks up `10.0.3.1`, finds it directly connected out `eth2`, and sends the packet straight back, with the MACs swapped, without touching `r2`'s BFD daemon. `r2` does the same in the other direction (`10.0.3.0 > 10.0.3.0`).

Each echo tests the neighbor's real forwarding path every 50 ms, while Control packets on UDP `3784` keep the session and carry `Required min Echo Interval: 50 ms`, the field that tells the peer echoes are welcome.
<!-- /only -->

```show
title: An Echo packet tests r2's forwarding, not its BFD daemon
text: After Task 4, r4 (10.0.3.1) sends Echo packets every 50 ms on the r2–r4 link.
simulate:
  - caption: r4 sends a packet with source and destination address both 10.0.3.1, destination UDP port 3785, but r2's MAC as the destination MAC.
    send: [{from: r4, to: r2, label: "Echo", color: "#e8590c", pdu: {proto: BFD Echo, Source IP: "10.0.3.1", Destination IP: "10.0.3.1", Dst port: UDP 3785, Dst MAC: r2 eth2}, tag: [Destination IP, Dst port]}]
  - caption: r2's forwarding table sees destination 10.0.3.1 is connected on eth2 and sends it straight back. r2's BFD daemon never sees it.
    send: [{from: r2, to: r4, label: "Echo looped", color: "#c2255c"}]
  - caption: If r2's forwarding plane hangs, the echoes stop coming back and r4 knows within 3 × 50 ms, even if r2's control plane is still sending Control packets on UDP 3784.
    send: [{from: r4, to: r2, label: "Echo", color: "#c92a2a", drop: "r2 forwarding stuck"}]
```

```quiz
question: "Why does Echo mode only work on single-hop sessions?"
choices:
  - text: "The neighbor must loop the packet straight back on the same link; across several routers the return path isn't guaranteed to test the same hop"
    correct: true
    why: "An Echo is addressed to the sender itself and relies on the directly connected neighbor forwarding it back."
  - text: "Because UDP port 3785 can't cross routers"
    why: "Ports don't limit hops. The design depends on the next hop looping the packet."
  - text: "Because Echo packets use TTL 1"
    why: "The single-hop rule comes from how the loop works, not from a TTL value."
```

```quiz
question: "What does Echo mode test that Asynchronous Control packets alone don't?"
choices:
  - text: "The neighbor's actual forwarding path, since Echo packets are looped by its forwarding table rather than read by its BFD process"
    correct: true
    why: "A router whose control plane works but whose forwarding is stuck would still answer Control packets."
  - text: "The neighbor's routing protocol adjacencies"
    why: "BFD doesn't look at OSPF or BGP state at all."
  - text: "Nothing; Echo is just a faster copy of Control"
    why: "Control packets go to the BFD daemon; Echo packets never reach it."
```

<details class="deeper"><summary>Going deeper: the rules Echo packets follow</summary>

An Echo packet is only useful if the neighbor's forwarding plane sends it straight back, so RFC 5881 §4 constrains how it's addressed:

- **Destination address**: chosen so the neighbor forwards it back to the sender. Usually the sender's own address, as in this lab.
- **Destination MAC**: the neighbor's, so the frame is delivered to the neighbor even though the IP destination is the sender itself.
<!-- only: srl -->
- **Source address**: should be chosen so the neighbor doesn't send an ICMP Redirect. The neighbor receives the packet on one interface and forwards it out of the same interface, which, with a source on that subnet, meets the conditions under which a router may send a Redirect ([RFC 1812 §5.2.7.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.7.2)). The RFC therefore recommends a source outside the link's subnet, and not an IPv6 link-local address, unless the sender knows the neighbor won't send Redirects.
<!-- /only -->
<!-- only: frr -->
- **Source address**: should be chosen so the neighbor doesn't send an Internet Control Message Protocol (ICMP) Redirect. The neighbor receives the packet on one interface and forwards it out of the same interface, which, with a source on that subnet, meets the conditions under which a router may send a Redirect ([RFC 1812 §5.2.7.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.7.2)). The RFC therefore recommends a source outside the link's subnet, and not an IPv6 link-local address, unless the sender knows the neighbor won't send Redirects.
<!-- /only -->
- **Contents**: a local matter, because only the sending system processes them. The only requirement is enough information to match the looped packet to the right session (RFC 5880 §5).

When Echo is running, the Control packets no longer carry the fast detection, so RFC 5880 §6.8.3 says a router should raise its `Required Min RX` for Control packets to at least one second. How many lost Echo packets count as a failure is left to the implementation (RFC 5880 §6.8.5). A failure detected this way sets diagnostic `2`, Echo Function Failed, which tells you the neighbor's forwarding path broke while its control plane may still be answering.

</details>

> **Think about it:** Why can't Echo mode work on a multi-hop BFD session (say, between two loopbacks three routers apart)?

## Implementation notes

<!-- only: srl -->
| Behavior | Nokia SR Linux 25.10 | FRRouting 10.4 | Standard / RFC note |
|---|---|---|---|
| **Timer units & floor** | Microseconds (`100000` = 100 ms); virtual SR Linux 25.10 overrides TX/RX below `1000000` µs (1 s) to `1000000` µs | Milliseconds (`100` = 100 ms); no 1 s floor | RFC 5880 encodes all intervals on the wire in microseconds; negotiation (`max(TX, remote RX)`) adapts automatically to the slower side. |
| **Static route binding** | Enabled per `nexthop` inside a `next-hop-group` (`failure-detection enable-bfd local-address <ip>`) | Inline on `ip route <prefix> <nh> bfd [profile <name>]` | Both keep BFD decoupled from route installation; SR Linux groups many routes onto one next-hop group session. |
| **Echo mode** | Not used on the `r1–r2` session (Asynchronous mode only) | Supported via `echo-mode` on single-hop peers (UDP 3785) | RFC 5880 §3.2 makes Echo mode optional; if a peer advertises `Required Min Echo RX = 0`, Echo is not used. |
| **Default timers** | Interface BFD timers configured explicitly | Default `transmit-interval 300`, `receive-interval 300`, `detect-multiplier 3` | Asymmetric negotiation (RFC 5880 §6.8.3) lets SR Linux and FRR interoperate without matching defaults. |
<!-- /only -->
<!-- only: frr -->
| Behavior | FRRouting 10.4 | Standard / other vendors |
|---|---|---|
| **Timer units** | Milliseconds (`100` = 100 ms) | RFC 5880 encodes intervals in microseconds on the wire. Cisco and Junos configure milliseconds; Nokia SR Linux configures microseconds. |
| **What `show bfd peer` prints** | Each side's *advertised* TX/RX/multiplier, not the negotiated rate | Negotiation is `max(local TX, remote RX)` per direction (RFC 5880 §6.8.3); compute it yourself. |
| **Static route binding** | Inline on `ip route <prefix> <nh> bfd [profile <name>]`; to change it, remove and re-enter the line | Cisco: `ip route static bfd`; Junos: `bfd-liveness-detection` under the static route. |
| **Echo mode** | `echo-mode` in a profile, single-hop peers only (UDP 3785) | RFC 5880 §3.2 makes Echo optional; a peer that advertises `Required Min Echo RX = 0` gets no echoes. |
| **Default timers** | `transmit-interval 300`, `receive-interval 300`, `detect-multiplier 3` | Asymmetric negotiation (RFC 5880 §6.8.3) lets routers with different defaults interoperate. |
| **Slow start** | A session that isn't Up sends about once a second | RFC 5880 §6.8.3 requires at least 1 s while not Up. |
<!-- /only -->

## Summary

- A port can stay up while the neighbor behind it is dead. Static routes have no keepalive, so they send traffic into a dead next hop for as long as the port stays up.
- BFD is one lightweight heartbeat that every routing client can share. BFD only reports the failure; its clients change the routes.
- A session goes from Down through Init to Up. A router reaches Up only after it sees its own discriminator echoed back, which proves that both directions of the link work.
- Each direction runs at its own speed: the send interval is the larger of the sender's desired interval and the receiver's required minimum.
- A router's detection time is the remote side's Detect Mult times the remote side's actual send interval, so the two ends can notice a failure at different times.
- You bound BFD to static routes on both links of the north path, froze the transit router while its links stayed up, and saw both edges move to the backup path.
- Single-hop BFD shows that the neighbor is alive, not that the neighbor's onward path works.
- Echo mode has the neighbor's forwarding table loop packets back to the sender. It tests the forwarding path, runs beside the Control packets, and works only over a single hop.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| BFD (Bidirectional Forwarding Detection) | a lightweight heartbeat that detects a dead neighbor in milliseconds and tells the routing clients that asked | The fix: one fast heartbeat for everyone |
| Control packet | the 24-byte packet, sent to UDP port 3784, that carries the session state and timers | What a BFD packet carries |
| Discriminator | a non-zero 32-bit number each side picks to name the session, echoed back by the peer | What a BFD packet carries |
| GTSM (Generalized TTL Security Mechanism) | the check that a packet arrives with TTL 255, so it can't have crossed a router | What a BFD packet carries |
| Diagnostic code | the reason a session last went down | What a BFD packet carries |
| Detect Mult | how many packets in a row may go missing before a failure is declared | Timers: each direction runs at its own speed |
| Detection time | how long a router takes to notice that its peer died | Timers: each direction runs at its own speed |
| Poll and Final | the bits two routers exchange to change timers without dropping the session | Timers: each direction runs at its own speed |
| Asynchronous mode | the mode in which the two BFD daemons send each other Control packets | Two modes: Asynchronous and Echo |
| Echo mode | extra packets on UDP port 3785 that the neighbor's forwarding plane loops straight back | Two modes: Asynchronous and Echo |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check routing-bfd
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check routing-bfd-frr
```
<!-- /only -->

## Further consideration

1. **False positives vs fast failover:** Setting BFD to `10 ms × 3 = 30 ms` catches real faults almost instantly, but any delay longer than the detection time can flap the session and trigger an unnecessary routing storm. How do you choose BFD timers for a software router versus a hardware-offloaded core router?
2. **BFD damping and hold-down:** If a flaky optical link flaps ten times a second, sub-second BFD makes routing protocols reconverge ten times a second. How do BFD hold-down timers and interface carrier-delay protect the control plane?
3. **Single-hop vs multi-hop BFD:** Multi-hop BFD uses UDP port **4784** (RFC 5883) instead of 3784 and drops the `TTL = 255` requirement. Why would you run multi-hop BFD between BGP loopbacks, and what happens if an intermediate Equal-Cost Multi-Path (ECMP) link fails?
4. **Fate sharing with hardware offload:** RFC 5880 §2 intends BFD to run in the forwarding engine rather than the control engine, which is why the packet has a Control Plane Independent bit. What failure mode happens if the main control plane hangs while the line-card BFD engine keeps answering hellos?

## Reference

<!-- only: srl -->
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): Bidirectional Forwarding Detection (BFD) — §3.2 Asynchronous vs Echo mode, §6.2 state machine, §6.8.3–§6.8.4 timer negotiation and detection time, §6.8.7 jitter (Parts 1–4)
<!-- /only -->
<!-- only: frr -->
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): Bidirectional Forwarding Detection (BFD) — §3.2 Asynchronous vs Echo mode, §6.2 state machine, §6.8.3–§6.8.4 timer negotiation, the 1 s rate while not Up, and detection time, §6.8.7 jitter (Parts 1–4)
<!-- /only -->
- [RFC 5881](https://www.rfc-editor.org/rfc/rfc5881.html): BFD for IPv4 and IPv6 (Single Hop) — UDP port 3784, Echo port 3785, source ports 49152–65535 (§4), the TTL = 255 check and its authentication exception (§5), the security statement (§9), and ingress filtering versus Echo (§2) (Parts 1, 4)
- [RFC 5882 §2](https://www.rfc-editor.org/rfc/rfc5882.html#section-2): Generic Application of BFD — one session per data path shared by several clients (§2, §4.4), AdminDown handling (§3.2) (Part 3 fold)
- [RFC 5883](https://www.rfc-editor.org/rfc/rfc5883.html): BFD for Multihop Paths — UDP port 4784 and the TTL = 255 check not working across hops (§3, §5), Echo must not be used over multiple hops (§3) (Part 4, Further consideration)
- [RFC 4271 §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10): BGP, suggested default HoldTime of 90 seconds (Concepts, Part 1)
- [RFC 2328 §10.5](https://www.rfc-editor.org/rfc/rfc2328.html#section-10.5): OSPF Hello packets must match HelloInterval and RouterDeadInterval (Part 2)
- [RFC 1812 §5.2.7.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.7.2): when a router may send an ICMP Redirect (Echo fold)
- FRR [OSPF](https://docs.frrouting.org/en/stable-10.4/ospfd.html) (ip ospf dead-interval default 40 s) and [BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html) (default hold time 180 s, keepalive 60 s) documentation (Concepts, Part 1)
<!-- only: srl -->
- [Nokia SR Linux BFD Configuration](https://documentation.nokia.com/srlinux/22-3/SR_Linux_Book_Files/Configuration_Basics_Guide/configb-bfd.html) (22.3 page; timer values are in microseconds; the lab's 25.10 behavior is from its own output): `/bfd subinterface` timers in microseconds and `next-hop-groups` `enable-bfd` (Parts 1–2, Implementation notes)
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 Static Routing](https://docs.frrouting.org/en/latest/static.html): `ip route ... bfd [profile]` (Parts 1, 3)
<!-- /only -->
- [RFC 5880 §2, §5, §6.2, §6.8.1, §6.8.3–§6.8.7, §6.8.12](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.8.3): state transitions and diagnostics, Poll-sequence timer rules, one-second rate while not Up, Echo-mode Required Min RX, detection time, Echo failure (diag 2), jitter, Detect Mult changes without a Poll (state, Poll, timeline and Echo folds)
- [RFC 5881 §4](https://www.rfc-editor.org/rfc/rfc5881.html#section-4): Echo packet addressing and the source-address rule that avoids Redirects (Echo fold)
- [FRRouting 10.4 BFD (`bfdd`)](https://docs.frrouting.org/en/latest/bfd.html): BFD profiles, `ip route ... bfd`, `echo-mode`, and `show bfd peer` (Parts 1–4, Implementation notes); default 300 ms intervals and multiplier 3, and BFD static route monitoring (timeline fold); [FRR source, `bfdd/ptm_adapter.c`](https://github.com/FRRouting/frr/blob/stable/10.4/bfdd/ptm_adapter.c): sessions disabled only when the interface is deleted (timeline fold)
- [Cisco IOS: Bidirectional Forwarding Detection](https://www.cisco.com/en/US/docs/ios-xml/ios/iproute_bfd/configuration/15-1s/irb-bi-fwd-det.html): echo mode and uRPF together make sessions flap (Part 4)
<!-- only: frr -->
- Other vendors in the implementation table: [Cisco IOS BFD](https://www.cisco.com/en/US/docs/ios-xml/ios/iproute_bfd/configuration/15-1s/irb-bi-fwd-det.html) (bfd interval in milliseconds, ip route static bfd); [Junos bfd-liveness-detection for static routes](https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/bfd-liveness-detection-edit-routing-options.html) (minimum-interval in milliseconds); [Nokia SR Linux 22.3 BFD](https://documentation.nokia.com/srlinux/22-3/SR_Linux_Book_Files/Configuration_Basics_Guide/configb-bfd.html) (timer values in microseconds)
- [FRR source, bfdd/ptm_adapter.c](https://github.com/FRRouting/frr/blob/stable/10.4/bfdd/ptm_adapter.c): a session whose reference count reaches zero is deleted, so removing a route's only BFD client removes the session (Part 2)
- Live output from this lab (FRR 10.4.1, Dec 2026): `show bfd peers` on `r1` after Task 1 and on `r4` after Task 4, with the `Echo` lines before and after `echo-mode`
- [RFC 5880 §4.1](https://www.rfc-editor.org/rfc/rfc5880.html#section-4.1): Required Min Echo RX Interval, the minimum interval between received Echo packets a system supports
<!-- /only -->
- D. Katz and D. Ward, [draft-katz-ward-bfd-00](https://www.ietf.org/archive/id/draft-katz-ward-bfd-00.txt), IETF Internet-Draft, June 2003: the first BFD proposal, authors and companies (Introduction)
- D. Katz and D. Ward, [RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1), June 2010: detection times no better than a second, and one mechanism to avoid a proliferation of methods (Introduction; Concepts)
