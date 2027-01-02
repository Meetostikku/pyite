# Fast convergence, maintenance and graceful restart

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: each router
floods a description of its own links, and every router computes its routes from the map they all
share. The `ospf-primer` lesson tells OSPF's full story, in which fast recovery after a failure was
the first networks' main reason to switch to it.

Getting Open Shortest Path First (OSPF) routes into the table is only half the job. In production, links fail, optics flap, routers need software upgrades and daemons reload, all while real traffic is flowing.

This lesson breaks **convergence**, the time it takes the network to settle on new paths, into five timed stages. Then it explains four tools engineers use to keep packet loss near zero: **Bidirectional Forwarding Detection (BFD)**, **exponential throttling**, **stub-router `max-metric`** and **Graceful Restart**.

**Where it came from.** Each of these tools arrived long after OSPF itself, as its own standard:
BFD in 2010, the first stub-router memo in 2001, Graceful Restart in 2003, and a standard back-off
for SPF in 2018. Each Part gives that tool's own history in a "Going deeper" box.

**Where this lesson fits.** This is the last reading of the OSPF module, after `ospf-reading-ospfv3`.
It goes with the `ospf-convergence-bfd`, `ospf-convergence-throttling`, `ospf-convergence-max-metric`
and `ospf-convergence-graceful-restart` labs. The module ends with `ospf-troubleshooting`.

## Before you start

This lesson assumes the earlier OSPF reading lessons: neighbor states and the Hello and dead intervals; Link-State Advertisements (LSAs), how they are flooded and acknowledged, and what a Router-LSA contains; and how Shortest Path First (SPF) picks the path with the lowest total cost.

## The five stages of OSPF convergence

When a primary transit link fails, traffic keeps dropping until every router moves to the backup path. Total failover time is the sum of **five stages**:

```play
zoom: next
say: >-
  Getting OSPF routes into the table is only half the job. In production, links fail, optics flap, and
  routers reload, all while real traffic is flowing. When a primary transit link fails, traffic keeps
  dropping until every router moves to the backup path. That total failover time, called convergence, is the
  sum of five stages. First, failure detection: noticing that the neighbor is unreachable. Second, LSA
  origination: building a new link-state advertisement, a Type 1 Router-LSA, without the failed link. Third,
  LSA flooding: carrying the Link State Update across the area. Fourth, the SPF calculation: waiting out the
  Shortest Path First schedule delay, then running Dijkstra's algorithm. And fifth, the Forwarding
  Information Base, or FIB, update: programming the new next hops into the kernel or the hardware forwarding
  plane.
mark: [(none), ~, ~, ["Stage 1:failure detection", "Stage 2:LSA origination", "Stage 3:LSA flooding", "Stage 4:SPF calculation", "Stage 5:FIB update"], "Stage 1:failure detection", "Stage 2:LSA origination", "Stage 3:LSA flooding", "Stage 4:SPF calculation", "Stage 5:FIB update"]
```

```mermaid
flowchart LR
  S1["Stage 1:<br/>failure detection"] --> S2["Stage 2:<br/>LSA origination"] --> S3["Stage 3:<br/>LSA flooding"] --> S4["Stage 4:<br/>SPF calculation"] --> S5["Stage 5:<br/>FIB update"]
```

1. **Failure detection:** noticing that the neighbor is unreachable. Take a silent failure: a switch or optical transport drops frames while the Ethernet carrier stays up. With default OSPF timers, noticing that takes up to **`40` seconds** (`RouterDeadInterval`).
2. **LSA origination:** building a new Link-State Advertisement (LSA), a Type 1 Router-LSA without the failed link. Request for Comments (RFC) 2328 only limits how *often* this can happen. `MinLSInterval`, **`5` seconds**, is the minimum time between two versions of the same LSA (§12.4). A first change after a quiet period is originated at once. A second change within 5 seconds of the last one waits for the rest of that interval.
3. **LSA flooding:** carrying the Link State Update (LSU) across the area. The time per hop depends on link latency, how busy each router's processor is, and any pacing the implementation applies.
4. **SPF calculation:** waiting out the Shortest Path First (SPF) schedule delay, then running Dijkstra's algorithm. The delay is a setting, and defaults differ by vendor and release. This lesson's example uses `1` second. FRRouting (FRR) 10.4 starts with `0` ms and a `50` ms hold (`OSPF_SPF_DELAY_DEFAULT` and `OSPF_SPF_HOLDTIME_DEFAULT` in its `lib/libospf.h`). The run itself takes longer the bigger the area and the slower the processor.
5. **Forwarding Information Base (FIB) update:** programming the new next hops into the kernel or hardware forwarding plane.

What sets each stage's time, with this lesson's example timers:

```play
zoom: next
say: >-
  Each stage costs time for a different reason. Take a silent failure: a switch or optical transport drops
  frames while the Ethernet carrier stays up. With default OSPF timers, noticing that takes up to 40 seconds,
  the RouterDeadInterval. LSA origination is limited only in how often it can happen. RFC 2328's
  MinLSInterval, 5 seconds, is the minimum time between two versions of the same LSA. So a first change
  after a quiet period goes out at once, and a further change within 5 seconds waits for the rest of that
  interval. Flooding takes as long as the link latency, the routers' busy processors and any pacing allow. The
  SPF schedule delay is a setting whose default differs by vendor and release: this lesson's example uses 1
  second, and FRR 10.4 starts with 0 milliseconds and a 50 millisecond hold. The FIB update is work, not a
  timer: from a kernel route update on a software router to reprogramming hardware tables on a large chassis,
  where it can grow with the number of routes that change.
mark: [(none), ~, [1. Failure detection, "RouterDeadInterval, on a silent failure", up to 40 s], [2. LSA origination, "MinLSInterval: the minimum time between two versions of one LSA", "at once; a further change within 5 s waits up to 5 s"], ~, "at once; a further change within 5 s waits up to 5 s", [3. LSA flooding, "link latency, processor load, pacing", "work, not a timer: depends on the platform"], [4. SPF calculation, "the SPF schedule delay, then Dijkstra's algorithm", "1 s; FRR 10.4: 0 ms, then a 50 ms hold"], [5. FIB update, "programming new next hops into the forwarding plane", "work, not a timer: it can grow with the routes that change"]]
```

| Stage | What sets its time | With the example timers |
|---|---|---|
| 1. Failure detection | `RouterDeadInterval`, on a silent failure | up to 40 s |
| 2. LSA origination | `MinLSInterval`: the minimum time between two versions of one LSA | at once; a further change within 5 s waits up to 5 s |
| 3. LSA flooding | link latency, processor load, pacing | work, not a timer: depends on the platform |
| 4. SPF calculation | the SPF schedule delay, then Dijkstra's algorithm | 1 s; FRR 10.4: 0 ms, then a 50 ms hold |
| 5. FIB update | programming new next hops into the forwarding plane | work, not a timer: it can grow with the routes that change |

```play
zoom: same
say: >-
  Add up the example timers: the 40-second dead interval and a 1-second SPF delay. Stages 1 and 4 cost about
  41 seconds of avoidable waiting for a single failure. A flapping link makes it worse, because MinLSInterval
  adds up to 5 seconds to every further change that follows within 5 seconds of the last. Stages 3 and 5 are
  work, and how long they take depends on the platform. So tuning convergence means shrinking stages 1, 2 and
  4, safely: without destabilizing the network during a storm of flaps.
mark: [[up to 40 s, "1 s; FRR 10.4: 0 ms, then a 50 ms hold"], [1. Failure detection, "RouterDeadInterval, on a silent failure", up to 40 s, 4. SPF calculation, "the SPF schedule delay, then Dijkstra's algorithm", "1 s; FRR 10.4: 0 ms, then a 50 ms hold"], "at once; a further change within 5 s waits up to 5 s", [3. LSA flooding, "link latency, processor load, pacing", "work, not a timer: depends on the platform", 5. FIB update, "programming new next hops into the forwarding plane", "work, not a timer: it can grow with the routes that change"], [1. Failure detection, "RouterDeadInterval, on a silent failure", up to 40 s, 2. LSA origination, "MinLSInterval: the minimum time between two versions of one LSA", "at once; a further change within 5 s waits up to 5 s", 4. SPF calculation, "the SPF schedule delay, then Dijkstra's algorithm", "1 s; FRR 10.4: 0 ms, then a 50 ms hold"]]
```

Add up the example timers: the 40-second dead interval and a 1-second SPF delay. Stages 1 and 4 cost about **41 seconds** of avoidable waiting for a single failure.

A flapping link makes it worse. MinLSInterval adds up to 5 seconds to every *further* change that follows within 5 seconds of the last.

Stages 3 and 5 are not timers but work, and how long they take depends on the platform. Stage 5 in particular ranges from a kernel route update on a software router to reprogramming hardware tables on a large chassis. There it can grow with the number of routes that change.

So tuning convergence means shrinking stages 1, 2 and 4, safely: without destabilizing the network during a storm of flaps.

Step through one silent failure with default timers and watch the clock:

```play
show: next
say: >-
  Now watch the clock in one real run. In the BFD lab, the link between r1 and r2 goes silent, with frames
  dropped and the carrier up, while BFD is off and the Hellos use the default 10 and 40 seconds. The link stops passing frames, but both interfaces stay up, so nothing tells OSPF, and the
  lab's probes from h1 start getting lost. Stage 1: only the Hellos can tell, so r2 waits out its 40-second
  dead interval. It ran out 31.9 seconds after the failure, not 40, because it counts from the last Hello
  heard, which came about 8 seconds before the failure. Stage 2: the last change to r2's Router-LSA is long
  past, so the new one, without the r1 to r2 link, goes out at once. Stage 3: the new LSA reached every
  router 5.3 milliseconds after it first appeared on a link. Stages 4 and 5: each router waits its SPF delay,
  about a second on r1, which runs SR Linux, then runs SPF and programs the FIB. Traffic took the south path
  33.0 seconds after the failure, and 2,925 probes were lost. So with default timers and a silent failure,
  which stage costs the most time?
card: [{still: 0}, ~, 1, 2, ~, 3, 4, 5, ~, ~]
mark: [(none), ~, ["no signal: wait", "lost"], "dead interval ends", ["dead interval ends", "31.9 s: neighbor dead"], "at once", "5.3 ms to all", "SPF delay, then FIB", ["back: 2,925 lost", "33.0 s: traffic back"], (none)]
think: 4
wait: 1
```

```show
title: Five stages on the clock, with default timers
text: "One real run: the r1–r2 link of ospf-convergence-bfd goes silent (frames dropped, carrier up) with BFD off and the default 10 s / 40 s Hellos. r3 is the backup path."
simplifies: One run's measured times; each stage is a row, and the columns are the moments it starts or ends. Stage 2 and the FIB update are too quick to see on this clock.
scene:
  type: lanes
  from: "ospf-convergence-bfd Explore runs 1 and 2, the What happened table (README values)"
  lanes: [{detect: "1 detect"}, {orig: "2 originate"}, {flood: "3 flood"}, {spf: "4-5 SPF and FIB"}, {probe: "h1's probes"}]
  slots: [{fail: "0 s: link goes silent"}, {dead: "31.9 s: neighbor dead"}, {flooded: "+5.3 ms: flooded"}, {back: "33.0 s: traffic back"}]
simulate:
  - caption: "The r1–r2 link stops passing frames, but both interfaces stay up, so nothing tells OSPF. The lab's probes from h1 start getting lost."
    pins: {now: fail}
    mark: {detect.fail: {text: "no signal: wait", tone: warn}, probe.fail: {text: "lost", tone: bad}}
  - caption: "Stage 1. Only the Hellos can tell, so r2 waits out its 40 s dead interval. It ran out 31.9 s after the failure, not 40: it counts from the last Hello heard, which came about 8 s before the failure."
    pins: {now: dead}
    mark: {detect.dead: {text: "dead interval ends", tone: bad}, probe.dead: {text: "still lost", tone: bad}}
  - caption: "Stage 2. The last change to r2's Router-LSA is long past, so the new one, without the r1–r2 link, goes out at once."
    mark: {orig.dead: {text: "at once", tone: ok}}
  - caption: "Stage 3. The new LSA reached every router 5.3 ms after it first appeared on a link."
    pins: {now: flooded}
    mark: {flood.flooded: {text: "5.3 ms to all", tone: ok}}
  - caption: "Stages 4 and 5. Each router waits its SPF delay (r1, on SR Linux, about a second), runs SPF and programs the FIB. Traffic took the south path 33.0 s after the failure: 2,925 probes lost."
    pins: {now: back}
    mark: {spf.back: {text: "SPF delay, then FIB", tone: info}, probe.back: {text: "back: 2,925 lost", tone: ok}}
  - caption: "Almost all of it was stage 1. The same run with BFD on detected the failure in 2.51 s and lost 3.35 s of traffic; the flood took 2.0 ms."
    mark: {detect.fail: {text: "BFD: 2.51 s", tone: info}}
```

```play
show: Five stages on the clock, with default timers
say: >-
  Detection. Almost all of the 33 seconds was stage 1, waiting out the dead interval, while flooding took
  milliseconds. The same run with BFD on detected the failure in 2.51 seconds and lost 3.35 seconds of
  traffic, and its flood took 2.0 milliseconds. BFD is the next Part.
card: [{still: 5}, ~, 6, ~]
mark: ["no signal: wait", ["dead interval ends", "5.3 ms to all"], "BFD: 2.51 s", (none)]
```

```quiz
question: "With default timers and a silent failure, which stage costs the most time?"
choices:
  - text: "Flooding the new LSA across the area"
    why: "Flooding is work, not a timer. The 40-second wait before it is far longer."
  - text: "Detection: waiting out the 40-second dead interval"
    correct: true
    why: "Without a carrier-loss signal, OSPF only notices when Hellos stop for RouterDeadInterval, by far the longest stage."
  - text: "Running Dijkstra's algorithm"
    why: "How long the run takes depends on the area and the processor, but the wait in this stage is the schedule delay: 1 second in this lesson's example."
```

## Stage 1: Fast detection with BFD (RFC 5880 / 5881)

Why not just lower OSPF Hello timers to `100` ms? Because OSPF runs inside the router's control-plane Central Processing Unit (CPU) alongside database flooding and SPF. Under heavy load, OSPF Hellos can be delayed long enough to tear down healthy adjacencies across the network.

**BFD** (RFC 5880) solves this by separating "is the link alive?" from routing. Think of a smoke detector wired to a building's sprinklers. A tiny, dedicated detector checks continuously at high speed, and it only wakes OSPF when packets actually stop arriving.

```play
zoom: next
say: >-
  Detection was the slow stage. So why not just lower the OSPF Hello timers to 100 milliseconds? Because
  OSPF runs inside the router's control-plane CPU, alongside database flooding and SPF. Under heavy load, a
  single busy second starves the OSPF Hellos and tears down healthy adjacencies across the network.
  Bidirectional Forwarding Detection, or BFD, from RFC 5880, solves this by keeping the check of whether the
  link is alive separate from routing. Think of a smoke detector wired to a building's sprinklers. A tiny, dedicated
  detector checks continuously at high speed, and it only wakes OSPF when packets actually stop arriving.
mark: [(none), "OSPF Hellos every 100 ms", "OSPF on the control-plane CPU:Hellos, flooding and SPF", ["one busy second", "healthy adjacenciestorn down"], "BFD: a tiny, dedicatedcheck at high speed", ~, ["BFD: a tiny, dedicatedcheck at high speed", "packets actually stop", "BFD wakes OSPF"]]
```

```mermaid
flowchart LR
  W["OSPF Hellos every 100 ms"] --> H
  H["OSPF on the control-plane CPU:<br/>Hellos, flooding and SPF"] -- "one busy second" --> T["healthy adjacencies<br/>torn down"]
  B["BFD: a tiny, dedicated<br/>check at high speed"] -- "packets actually stop" --> O["BFD wakes OSPF"]
```

- Single-hop BFD sends small control packets to **User Datagram Protocol (UDP) port `3784`**, with **Time to Live (TTL) = 255** (RFC 5881 §5). This is the Generalized TTL Security Mechanism: a packet arriving with `TTL < 255` was routed in from off the link, so it is dropped.
- Each router advertises its `Desired Min TX Interval`, `Required Min RX Interval` and `Detect Multiplier` (TX is transmit, RX is receive). The slower side sets the pace:

  `Effective TX = max(local Desired Min TX, remote Required Min RX)`

  `Detection Time = neighbor Effective TX × neighbor Detect Multiplier`

- With `300 ms` intervals and multiplier `3`, three missed packets declare the link dead in **`900 ms`**. That is over 44 times faster than OSPF's 40-second Dead timer.
- How short an interval a router will accept depends on where BFD runs. In software on the control-plane processor, the platform sets a minimum that depends on the model and its load. Offloaded to the forwarding hardware, such as an Application-Specific Integrated Circuit (ASIC), it can go much lower. Check the vendor's documented minimum for the exact model. In `ospf-convergence-bfd`, see what this lab's routers actually negotiate.
- Without strict mode, OSPF asks BFD for a session only once the neighbor is up, so BFD can't stop a bad adjacency from forming. FRR, for example, starts a neighbor's BFD session when the neighbor reaches `2-Way` (`ospf_bfd_trigger_event()` in `ospfd/ospf_bfd.c`). **OSPF BFD Strict-Mode (RFC 9355)** goes one step further. It holds OSPF in `Init` until BFD is already `Up`, so OSPF can't flap `Init → Full → Down` over a broken link.

```play
zoom: next
say: >-
  Single-hop BFD sends small control packets to UDP port 3784, with a Time to Live of 255. This is the
  Generalized TTL Security Mechanism: a packet that arrives with a TTL below 255 was routed in from off the
  link, so it is dropped. Each router advertises three values: its Desired Min TX Interval, its Required Min
  RX Interval and its Detect Multiplier, where TX is transmit and RX is receive. The slower side sets the
  pace: the effective transmit interval is the larger of the local Desired Min TX and the remote Required Min
  RX. And the detection time is the neighbor's effective transmit interval times the neighbor's Detect
  Multiplier. With 300-millisecond intervals and a multiplier of 3, three missed packets declare the link
  dead in 900 milliseconds, over 44 times faster than OSPF's 40-second Dead timer. How short an interval a
  router will accept depends on where BFD runs. In software on the control-plane processor, the platform
  sets a minimum that depends on the model and its load, while offloaded to the forwarding hardware, it can
  go much lower. Without strict mode, OSPF asks BFD for a session only once the neighbor is up, so BFD can't
  stop a bad adjacency from forming: FRR, for example, starts it at two-way. OSPF BFD strict mode, from RFC
  9355, holds OSPF in Init until BFD is already Up, so OSPF can't flap from Init to Full to Down over a
  broken link.
mark: [["Single-hop packets", "UDP port 3784, TTL 255 (RFC 5881 §5)"], ["A packet with TTL below 255", "routed in from off the link: dropped"], ["Each router advertises", "Desired Min TX, Required Min RX, Detect Multiplier"], ["Effective TX", "max(local Desired Min TX, remote Required Min RX)"], ["Detection Time", "neighbor Effective TX × neighbor Detect Multiplier"], ["300 ms intervals, multiplier 3", "dead in 900 ms: over 44 times faster than 40 s"], ["Shortest interval accepted", "in software: a platform minimum; offloaded to hardware: much lower"], ~, ["Without strict mode", "BFD starts once the neighbor is up (FRR: at 2-Way)"], ["Strict mode (RFC 9355)", "OSPF held in Init until BFD is Up"]]
```

| BFD | What the lesson says |
|---|---|
| Single-hop packets | UDP port 3784, TTL 255 (RFC 5881 §5) |
| A packet with TTL below 255 | routed in from off the link: dropped |
| Each router advertises | Desired Min TX, Required Min RX, Detect Multiplier |
| Effective TX | max(local Desired Min TX, remote Required Min RX) |
| Detection Time | neighbor Effective TX × neighbor Detect Multiplier |
| 300 ms intervals, multiplier 3 | dead in 900 ms: over 44 times faster than 40 s |
| Shortest interval accepted | in software: a platform minimum; offloaded to hardware: much lower |
| Without strict mode | BFD starts once the neighbor is up (FRR: at 2-Way) |
| Strict mode (RFC 9355) | OSPF held in Init until BFD is Up |

Step through two routers agreeing BFD timers, then the same failure:

```play
show: next
say: >-
  Now watch two routers agree on BFD timers. r1 asks for 300 milliseconds, while r2, a containerized router,
  can't receive faster than every 1000 milliseconds, and both use a multiplier of 3. Each sends BFD control
  packets to UDP port 3784 with a TTL of 255, advertising its desired transmit interval, its required
  receive interval and its multiplier. r1 may only send as fast as r2 can receive: the larger of 300 and
  1000, so 1000 milliseconds. r2 then declares r1 dead after 1000 times 3, or 3 seconds of silence, and r1
  does the same. Then the link fails silently, and three intervals pass with nothing received. After 3
  seconds, BFD goes Down and tells OSPF at once, which drops the neighbor without waiting 40 seconds. Between
  two 300-millisecond hardware peers, it would have been 900 milliseconds.
card: [{still: 0}, ~, 1, 2, ~, 3, 4, ~]
mark: [(none), [r1, r2], (none), ["r1 → r2", "1000 ms"], ["r1 → r2", "r2 → r1", "1000 ms", "3 s"], (none), [r1, r2, "BFD Down → OSPF", "BFD Down"], (none)]
```

```show
title: The slower side sets the BFD pace
text: r1 asks for 300 ms; r2, a containerized router, can't receive faster than every 1000 ms. Both use multiplier 3.
simplifies: Two routers only; BFD packets every second are shown as single frames.
stage:
  nodes:
    r1: {at: [80, 120], label: "300 ms · ×3"}
    r2: {at: [440, 120], label: "min RX 1000 ms · ×3"}
  links: [r1-r2]
tables:
  "Negotiated BFD":
    columns: [direction, effective TX, detection time]
    rows: []
simulate:
  - caption: Each router sends BFD control packets with UDP destination port 3784 and TTL 255, advertising its desired TX, required RX and multiplier. A packet arriving with a lower TTL came from off the link and is dropped.
    send:
      - {from: r1, to: r2, label: "BFD · TX 300 · RX 300", pdu: {proto: BFD Control, Dst port: UDP 3784, TTL: 255, Desired Min TX: 300 ms, Required Min RX: 300 ms, Detect Mult: 3}, tag: [Desired Min TX, Required Min RX], color: "#1c7ed6"}
      - {from: r2, to: r1, label: "BFD · RX 1000", pdu: {proto: BFD Control, Dst port: UDP 3784, TTL: 255, Required Min RX: 1000 ms, Detect Mult: 3}, tag: [Required Min RX], color: "#1c7ed6", at: 1.5}
  - caption: r1 may only send as fast as r2 can receive, max(300, 1000) = 1000 ms. r2 then declares r1 dead after 1000 × 3 = 3 seconds of silence, and r1 does the same.
    tables: {"Negotiated BFD": {set: [["r1 → r2", 1000 ms, 3 s], ["r2 → r1", 1000 ms, 3 s]]}}
    ports: {r1:r2: {text: BFD Up, tone: ok}, r2:r1: {text: BFD Up, tone: ok}}
  - caption: The link fails silently. Three intervals pass with nothing received.
    links: {r1:r2: down}
    send: [{from: r2, to: r1, label: BFD, pdu: {proto: BFD Control, State: Up, Sent every: 1000 ms}, tag: [State], color: "#1c7ed6", drop: lost}]
  - caption: After 3 seconds BFD goes Down and tells OSPF at once, which drops the neighbor without waiting 40 seconds. Between two 300 ms hardware peers it would have been 900 ms.
    ports: {r1:r2: {text: BFD Down → OSPF, tone: bad}, r2:r1: {text: BFD Down, tone: bad}}
```

<details class="deeper"><summary>Going deeper: the BFD packet and state machine (RFC 5880 §4.1, §6.2)</summary>

A BFD control packet is 24 bytes without authentication: version and diagnostic code, the session state, flags, the Detect Multiplier, a length, two 32-bit discriminators, and the three intervals in microseconds (`Desired Min TX`, `Required Min RX` and `Required Min Echo RX`, TX meaning transmit and RX receive). The **discriminators** are how each side names the session: My Discriminator is chosen locally, and Your Discriminator echoes the peer's once learned, so many sessions can share one pair of addresses.

A session has four states. **AdminDown** means switched off. From **Down**, a router that hears the peer report Down moves to **Init**, and one that hears Init moves straight to **Up**; from Init, hearing Init or Up moves it to **Up**. That three-way handshake means neither side declares Up until both have heard each other. While a session is Down, both sides send slowly (at least one second apart, §6.8.3) and only speed up once Up. A timer change is applied with a Poll/Final exchange so both sides switch at the same moment.

The **Diagnostic** field tells you why a session went down: `1` Control Detection Time Expired (packets stopped), `3` Neighbor Signaled Session Down, `7` Administratively Down. It is the first thing to read in `show bfd peers` output after a flap.

**Echo mode** (§6.4) sends packets that the peer simply loops back through its forwarding plane, testing that path without the peer's control plane; single-hop BFD uses UDP port 3785 for it (RFC 5881). RFC 5882 describes how clients such as OSPF should react to BFD events.

**BFD as an adviser.** The description of BFD's advisory role, and the request for a single session per path, come from Dave Katz and Dave Ward, then at Juniper ([RFC 5882 §2](https://www.rfc-editor.org/rfc/rfc5882.html#section-2)).

</details>

BFD's role is advisory: BFD reports that a path has gone, and OSPF then uses its own rules to decide what to do about it. One session per path is enough however many protocols want to know, because a second one would add nothing ([RFC 5882 §2](https://www.rfc-editor.org/rfc/rfc5882.html#section-2)).

```quiz
question: "Why use BFD instead of just setting OSPF Hellos to 100 ms?"
choices:
  - text: "OSPF Hello timers can't go below 1 second"
    why: "Some platforms allow sub-second Hellos. The real issue is where Hellos are processed."
  - text: "Hellos share the control-plane CPU with flooding and SPF, so a busy moment could drop healthy adjacencies"
    correct: true
    why: "BFD is a tiny, dedicated check (it can run in hardware) that only wakes OSPF when packets really stop."
  - text: "BFD packets carry routes, so convergence is faster"
    why: "BFD carries no routes at all, only liveness. OSPF still floods LSAs and runs SPF after BFD reports a failure."
```

## Stages 2 and 4: Exponential SPF and LSA throttling

BFD tells OSPF about a failure in milliseconds. A `1,000 ms` SPF delay then throws that speed away. So does a `5,000 ms` `MinLSInterval`, as soon as a second change follows the first within 5 seconds, as it does on a flapping link.

Yet setting both delays to `0 ms` creates the opposite hazard. A faulty optic flapping 50 times per second would overload router CPUs across the whole area.

```play
zoom: next
say: >-
  BFD tells OSPF about a failure in milliseconds. A 1,000-millisecond SPF delay then throws that speed away.
  So does a 5,000-millisecond MinLSInterval, as soon as a second change follows the first within 5 seconds,
  as it does on a flapping link. Yet setting both delays to 0 milliseconds creates the opposite hazard. A
  faulty optic flapping 50 times per second would overload router CPUs across the whole area.
mark: ["BFD: failure knownin milliseconds", "a 1,000 ms SPF delay", "a 5,000 ms MinLSInterval,for a second change within 5 s", "both delays at 0 ms", ["an optic flapping50 times per second", "router CPUs overloadedacross the area"]]
```

```mermaid
flowchart LR
  B["BFD: failure known<br/>in milliseconds"] --> S["a 1,000 ms SPF delay"]
  B --> M["a 5,000 ms MinLSInterval,<br/>for a second change within 5 s"]
  Z["both delays at 0 ms"] -- "an optic flapping<br/>50 times per second" --> C["router CPUs overloaded<br/>across the area"]
```

Modern OSPF solves both problems with **three-stage exponential throttling**:

- **`initial-wait` (e.g., `50 ms`):** for SPF, the delay before reacting to the **first** event after a quiet period. It adds only 50 ms to a real link cut, and still catches the other events the same failure causes.
- **`second-wait` (e.g., `200 ms`):** delay if a **second** event arrives before the hold timer resets.
- **`max-wait` (e.g., `5000 ms`):** each additional rapid flap doubles the wait up to this ceiling, shielding the CPU during a storm. Measured on SR Linux `r1` in `ospf-convergence-throttling` after Task 1: SR Linux records each full SPF run's time in its state, to 0.1 s. During a storm of about 120 link changes 0.13 s apart, the runs came 0.2, 0.4, 0.8, 1.6 and 3.2 s apart, then 5.0 s apart at the cap.

```play
zoom: next
say: >-
  Modern OSPF solves both problems with three-stage exponential throttling. For SPF, the initial wait, for
  example 50 milliseconds, is the delay before reacting to the first event after a quiet period. It adds
  only 50 milliseconds to a real link cut, and still catches the other events the same failure causes. The
  second wait, for example 200 milliseconds, is the delay if a second event arrives before the hold timer
  resets. And each additional rapid flap doubles the wait, up to the max wait, for example 5000
  milliseconds, shielding the CPU during a storm.
mark: [["initial-wait", "50 ms", "the first event after a quiet period", "second-wait", "200 ms", "a second event before the hold timer resets", "max-wait", "5000 ms", "the ceiling: each further rapid flap doubles the wait up to it"], ["initial-wait", "50 ms", "the first event after a quiet period"], ~, ["second-wait", "200 ms", "a second event before the hold timer resets"], ["max-wait", "5000 ms", "the ceiling: each further rapid flap doubles the wait up to it"]]
```

| Wait | Example | When it applies |
|---|---|---|
| `initial-wait` | 50 ms | the first event after a quiet period |
| `second-wait` | 200 ms | a second event before the hold timer resets |
| `max-wait` | 5000 ms | the ceiling: each further rapid flap doubles the wait up to it |

```play
zoom: next
say: >-
  Here is that doubling, measured on SR Linux r1 in the throttling lab after its Task 1. During a storm of
  about 120 link changes 0.13 seconds apart, the full SPF runs came 0.2, 0.4, 0.8, 1.6 and 3.2 seconds
  apart. Then they came 5.0 seconds apart, at the cap.
mark: ["1st SPF run", ["0.2 s", "0.4 s", "0.8 s", "1.6 s", "3.2 s"], "then every5.0 s (cap)"]
```

```mermaid
flowchart LR
  E1["1st SPF run"] -- "0.2 s" --> E2["2nd"] -- "0.4 s" --> E3["3rd"] -- "0.8 s" --> E4["4th"] -- "1.6 s" --> E5["5th"] -- "3.2 s" --> EM["then every<br/>5.0 s (cap)"]
```

The LSA side doesn't always use the first wait the same way.

- **SR Linux 25.10.** Its `lsa-generate` setting `lsa-initial-wait` is the "first waiting period between" two originations. That is the description in its Yet Another Next Generation (YANG) data model. It is not a delay before the first one. Measured in `ospf-convergence-throttling`:
  - **The first LSA.** After a link pull, `r1` sent its new Router-LSA 125–134 ms later, both with the default `lsa-initial-wait 5000` and with `50` (three runs each).
  - **The next one.** What the wait changed was the *next* Router-LSA on a flapping link. It came about 5.8 s after the first with the default, and 238–266 ms after it with Task 1's `50 / 200` (just over `lsa-second-wait`).
  - **A fast storm.** In a fast storm, the later gaps doubled too, to the 5 s cap.
- **FRR 10.4** doesn't hold a changed Router-LSA at all (measured in `ospf-convergence-throttling-frr`).

```play
zoom: next
say: >-
  The LSA side doesn't always use the first wait the same way. On SR Linux 25.10, the setting
  lsa-initial-wait is, in the words of its YANG data model, the first waiting period between two
  originations, not a delay before the first one. Measured in the throttling lab, r1 sent its new
  Router-LSA 125 to 134 milliseconds after a link pull, both with the default lsa-initial-wait of 5000 and
  with 50. What the wait changed was the next Router-LSA on a flapping link: about 5.8 seconds after the
  first with the default, and 238 to 266 milliseconds after it with Task 1's 50 and 200, just over
  lsa-second-wait. In a fast storm, the later gaps doubled too, up to the 5-second cap. FRR 10.4 doesn't
  hold a changed Router-LSA at all. So in these labs, the LSA throttle, on SR Linux only, paces a flapping
  link, and on both platforms, a single failure waits for the SPF throttle.
mark: [(none), ["SR Linux 25.10, first LSA", "sent 125–134 ms after a link pull, with lsa-initial-wait 5000 or 50"], ~, ["SR Linux 25.10, next LSA", "about 5.8 s later by default; 238–266 ms with 50 / 200"], ["SR Linux 25.10, fast storm", "the later gaps doubled too, to the 5 s cap"], ["FRR 10.4", "doesn't hold a changed Router-LSA at all"], ["SR Linux 25.10, next LSA", "about 5.8 s later by default; 238–266 ms with 50 / 200", "SR Linux 25.10, fast storm", "the later gaps doubled too, to the 5 s cap"]]
```

| Platform | The LSA throttle, as measured |
|---|---|
| SR Linux 25.10, first LSA | sent 125–134 ms after a link pull, with `lsa-initial-wait` 5000 or 50 |
| SR Linux 25.10, next LSA | about 5.8 s later by default; 238–266 ms with `50 / 200` |
| SR Linux 25.10, fast storm | the later gaps doubled too, to the 5 s cap |
| FRR 10.4 | doesn't hold a changed Router-LSA at all |

So in these labs the LSA throttle (SR Linux only) paces a flapping link. On both platforms, a single failure waits for the SPF throttle.

Step through a flapping link with `50 / 200 / 5000 ms` throttling:

```play
show: next
say: >-
  Now a real storm, from the throttling lab after its Task 1, with SR Linux r1 at 50, 200 and 5000
  milliseconds. r2's end of the r1 to r2 link goes down and up 8 times in 4.9 seconds, and then, after a
  quiet 48 seconds, it flaps once more. The first change comes after a quiet minute, and r1's new Router-LSA
  leaves 117 milliseconds after the link goes down, the time to notice. Nothing holds it back. As the link
  keeps flapping, its next LSA waits 246 milliseconds, with a second wait of 200, and then about 650
  milliseconds each. So 16 changes go out as just 9 LSAs. SPF is held back too: r1's full SPF counter went
  from 5 to 11 by 1.3 seconds after the storm. That's 6 runs for 16 changes, each run catching several. 48
  seconds later, with the backoff long reset, one flap: r1's LSAs follow the down by 156 milliseconds and the
  up by 15 milliseconds. Fast again for a single event.
card: [{still: 0}, ~, 1, ~, 2, ~, 3, ~, 4, ~]
mark: [(none), ["the storm, 4.9 s", "a quiet 48 s later"], ["1: down", "1, at +117 ms"], ~, "9", ["16 in 4.9 s", "9"], "6 runs", ["6 runs", "16 in 4.9 s"], ["2: down, up", "2, at +156 and +394 ms"], ~]
```

```show
title: Fast for the first event, patient during a storm
text: "One real storm in ospf-convergence-throttling after its Task 1 (SR Linux r1 at 50 / 200 / 5000 ms): r2's end of the r1–r2 link goes down and up 8 times in 4.9 s. Then, after a quiet 48 s, one more flap."
simplifies: "r1's LSAs as captured on its link to r3, and its SPF counter read before and after; the exact SPF run times aren't on the wire."
scene:
  type: lanes
  from: "ospf-convergence-throttling after Task 1, 8 flaps of r2 eth1, capture on r1 e1-3 (run Dec 21)"
  lanes: [{changes: "link changes"}, {lsas: "r1's new LSAs"}, {spf: "r1's SPF runs"}]
  slots: [{first: "first change"}, {storm: "the storm, 4.9 s"}, {quiet: "a quiet 48 s later"}]
simulate:
  - caption: "The first change after a quiet minute: r1's new Router-LSA leaves 117 ms after the link goes down, the time to notice. Nothing holds it back."
    pins: {now: first}
    mark: {changes.first: {text: "1: down", tone: bad}, lsas.first: {text: "1, at +117 ms", tone: ok}}
  - caption: "The link keeps flapping. Its next LSA waits 246 ms (second-wait 200 ms), then about 650 ms each: 16 changes go out as 9 LSAs."
    pins: {now: storm}
    mark: {changes.storm: {text: "16 in 4.9 s", tone: bad}, lsas.storm: {text: "9", tone: warn}}
  - caption: "SPF is held back too. r1's full SPF counter went from 5 to 11 by 1.3 s after the storm: 6 runs for 16 changes, each run catching several."
    mark: {spf.storm: {text: "6 runs", tone: warn}}
  - caption: "48 s later, with the backoff long reset, one flap: r1's LSAs follow the down by 156 ms and the up by 15 ms. Fast again for a single event."
    pins: {now: quiet}
    mark: {changes.quiet: "2: down, up", lsas.quiet: {text: "2, at +156 and +394 ms", tone: ok}}
```

Each vendor built its own version of "fast first, patient in a storm". SR Linux doubles its wait, as
measured above; FRR 10.4 lengthens it in equal steps (the box below). RFC 8405 explains why
that mix became a problem. Link-state routers compute their routes separately, so their tables agree
only if they hold the same LSDB and compute at about the same time. With a different back-off in
each implementation, routers in a mixed network ran SPF after different delays, sometimes from
different versions of the database.

While routers disagree, a **micro-loop** can form: a router that has already switched sends traffic
to a neighbor that still points back at it, and packets bounce between the two until the slower one
catches up (RFC 5715 §2). Different delays made such loops more likely and longer. **RFC 8405's
answer is one standard back-off algorithm, with suggested defaults of 50 ms, 200 ms and 5 s, so that
every router in an area waits the same time and computes at nearly the same moment.** It shortens
micro-loops; it doesn't prevent them all.

```play
show: next
say: >-
  Each vendor built its own version of fast first, patient in a storm. SR Linux doubles its wait, as
  measured above, while FRR 10.4 lengthens it in equal steps. RFC 8405, from June 2018, explains why that
  mix became a problem. Link-state routers compute their routes separately, so their tables agree only if
  they hold the same database and compute at about the same time. Here r2 sends traffic for r3's subnet by
  way of r1, the cheaper path. The link between r1 and r3 fails, and r1, with the shorter back-off, runs SPF
  first. Its new path to r3 goes through r2. But r2 hasn't run SPF yet, and still points back at r1, so the
  packets bounce between the two. That is a micro-loop. When r2's own, longer delay ends, it runs SPF,
  switches to its direct link, and the loop ends. RFC 8405's answer is one standard back-off algorithm, with
  suggested defaults of 50 milliseconds, 200 milliseconds and 5 seconds, so that every router in an area
  waits the same time and computes at nearly the same moment. It shortens micro-loops, but doesn't prevent
  them all.
card: [{still: 0}, ~, ~, ~, 1, 2, 3, 4, ~, 5, 6, ~]
mark: [(none), ~, (none), ~, ["via r1", r2], [down, r1], ["now via r2", r1], ["still via r1: loop", r2], "still via r1: loop", ["now direct", r2], ["same delay, same moment", r1, r2], "same delay, same moment"]
```

```show
title: Different back-offs make a micro-loop
text: r2 reaches r3's subnet through r1. The r1–r3 link fails, and r1's back-off is shorter than r2's.
simplifies: Three routers and one subnet; the delays are relative, not measured, and flooding is left out.
stage:
  nodes:
    r1: {at: [40, 40], label: shorter back-off}
    r2: {at: [460, 40], label: longer back-off}
    r3: {at: [250, 250], label: "10.3.0.0/24"}
  links: [{r1-r2: cost 10}, {r1-r3: cost 10}, {r2-r3: cost 30}]
start:
  ports: {r2:r1: {text: via r1, tone: info}}
simulate:
  - caption: r2 sends traffic for 10.3.0.0/24 by way of r1, a cost of 20 against 30 on its own link.
    send: [{path: [r2, r1, r3], label: "dst 10.3.0.1", color: "#e8590c"}]
  - caption: The r1–r3 link fails.
    links: {r1:r3: down}
    ports: {r1:r3: {text: down, tone: bad}}
  - caption: r1's shorter back-off ends first. Its SPF finds the new path to r3 through r2.
    ports: {r1:r2: {text: now via r2, tone: info}}
  - caption: r2 hasn't run SPF yet and still points at r1, so packets bounce between the two. That is a micro-loop.
    send: [{path: [r2, r1, r2, r1], label: "dst 10.3.0.1", color: "#c92a2a", drop: TTL runs out}]
    ports: {r2:r1: {text: "still via r1: loop", tone: bad}}
  - caption: r2's longer delay ends. It runs SPF, switches to its direct link, and the loop ends.
    send: [{path: [r2, r3], label: "dst 10.3.0.1", color: "#e8590c"}]
    ports: {r2:r1: null, r2:r3: {text: now direct, tone: ok}}
  - caption: "RFC 8405: one algorithm with the same values on every router, so both run SPF at nearly the same moment. Micro-loops get shorter, though not every one disappears."
    ports: {r1:r2: {text: "same delay, same moment", tone: ok}}
```

Pair throttling with a matching **`lsa-arrival` (`MinLSArrival`, e.g., `100 ms`)**: the minimum spacing between accepted copies of the same LSA. Keep `lsa-arrival` **less than or equal to** your neighbor's LSA `second-wait` (`lsa-second-wait` on SR Linux), for example `100 ms <= 200 ms`. Here is why. Say a neighbor correctly sends a second update `200 ms` after the first, while your `lsa-arrival` is still `1000 ms`. You will silently drop that second update.

<details class="deeper"><summary>Going deeper: throttle algorithms, FRR's version, and micro-loops</summary>

Vendors implement the "fast first, slow under storm" idea differently. SR Linux's three-value scheme above (initial, second and maximum wait) doubles in between, as measured.

RFC 8405's standard back-off is a state machine with `QUIET`, `SHORT_WAIT` and `LONG_WAIT` states. It uses a short delay for the first events and a long delay once events keep coming (`TIME_TO_LEARN`). A `HOLDDOWN` timer must expire quietly before the router returns to `QUIET`.

FRR 10.4 uses `timers throttle spf <delay> <initial-hold> <max-hold>`, with defaults `0`, `50` and `5000` ms (`ospf_spf_calculate_schedule()` in FRR's `ospfd/ospf_spf.c`):

- It runs the first SPF after `delay`.
- An event that arrives within the hold time of the last SPF waits out the rest of that hold.
- Each such event lengthens the hold by one more `initial-hold` step (50, 100, 150 ms …), up to `max-hold`. That growth is linear, not doubling.
- An event after a quiet hold resets it.

FRR shows a MinLSInterval of `5000` ms (`OSPF_MIN_LS_INTERVAL`, `timers throttle lsa all`). But FRR 10.4 checks it only for opaque LSAs (`ospf_lsa_refresh_delay()` is called only from `ospfd/ospf_opaque.c`), so its Router-LSAs go out as soon as they change. Acceptance is limited by MinLSArrival (`timers lsa min-arrival`, `1000` ms by default, `OSPF_MIN_LS_ARRIVAL`).

RFC 5715 describes micro-loops in full and surveys the main ways to avoid them, such as ordering the FIB updates.

**Why there are two LSA timers.** The gap between the two RFC 2328 timers is itself a repair. Before 1997 a router accepted a new copy of an LSA only every 5 seconds, the same interval at which its owner was allowed to send one. That sounds fair, but RFC 2178 says it led to unwanted retransmissions even when the sender obeyed its limit, blaming the coarseness of some clocks and differing clock speeds in neighboring routers. It split the two and cut the receiver's limit to 1 second ([RFC 2178 Appendix G.5](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.5)).

**One back-off for every vendor.** RFC 8405, the standard back-off algorithm, was published in June 2018 ([RFC 8405](https://www.rfc-editor.org/rfc/rfc8405.html)).

</details>

The receiver's limit (MinLSArrival, 1 second) is shorter than the sender's (MinLSInterval, 5 seconds) on purpose. When the two were equal, small clock differences between neighbors caused unwanted retransmissions ([RFC 2178 Appendix G.5](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.5)).

```quiz
question: "A link has been stable for an hour and then fails once. With `50 / 200 / 5000 ms` SPF throttling, how long does a router wait before running SPF?"
choices:
  - text: "5000 ms, to be safe"
    why: "max-wait is only reached during a storm of repeated events. A first event after a quiet period gets initial-wait."
  - text: "50 ms"
    correct: true
    why: "initial-wait applies to the first change after a quiet period, so a real failure is handled almost at once."
  - text: "200 ms"
    why: "second-wait applies only to a second event arriving before the hold timer resets."
```

## Planned maintenance: stub-router `max-metric` (RFC 6987)

Say you need to upgrade or reboot a core router. Simply shutting down its interfaces drops packets in flight while the neighbors detect the cut and reconverge. Raising metrics one interface at a time across dozens of links is error-prone.

```play
zoom: next
say: >-
  Say you need to upgrade or reboot a core router. Simply shutting down its interfaces drops packets in
  flight while the neighbors detect the cut and reconverge. Raising metrics one interface at a time across
  dozens of links is error-prone. RFC 6987, which replaced RFC 3137, provides a single clean switch:
  max-metric router-lsa on FRR, and overload on SR Linux. When you turn it on, the draining router
  re-originates its Type 1 Router-LSA.
mark: [(none), ["Shut its interfaces", "packets in flight droppedwhile neighbors reconverge"], ["Raise metrics oneinterface at a time", "error-prone acrossdozens of links"], "One switch: max-metric router-lsa (FRR)or overload (SR Linux)", "RFC 6987: re-originatesits Router-LSA"]
```

```mermaid
flowchart LR
  A["Shut its interfaces"] --> A2["packets in flight dropped<br/>while neighbors reconverge"]
  B["Raise metrics one<br/>interface at a time"] --> B2["error-prone across<br/>dozens of links"]
  C["One switch: max-metric router-lsa (FRR)<br/>or overload (SR Linux)"] --> C2["RFC 6987: re-originates<br/>its Router-LSA"]
```

**RFC 6987** (which replaced RFC 3137) provides a single clean switch: **`max-metric router-lsa`** on FRR and **`overload`** on SR Linux. When you turn it on, the draining router re-originates its Type 1 Router-LSA with:

- Every **non-stub link** (Point-to-Point, Transit Network and Virtual Link) set to **`65535` (`0xffff`, `MaxLinkMetric`)** — the largest value a 16-bit Router-LSA link metric can hold.
- Every **stub link** (including its own loopback and directly attached host subnets) left at its **normal cost**.

```play
zoom: next
say: >-
  Every non-stub link, point-to-point, transit network and virtual link, is set to 65535, called MaxLinkMetric, the largest
  value a 16-bit Router-LSA link metric can hold. Every stub link, including its own loopback and directly
  attached host subnets, is left at its normal cost. Think of a road sign: local traffic only, through
  traffic use the detour. The neighbors keep their Full adjacencies, and shift all transit traffic onto
  other paths while the old path still works. So only brief micro-loops during the recomputation can cost
  packets, not a dead link. And the neighbors still reach the draining router's loopback for management.
mark: [["Non-stub: Point-to-Point, Transit Network and Virtual Link", "65535 (0xffff, MaxLinkMetric), the largest 16-bit link metric"], ["Stub: its own loopback, directly attached host subnets", "its normal cost"], ["Non-stub: Point-to-Point, Transit Network and Virtual Link", "65535 (0xffff, MaxLinkMetric), the largest 16-bit link metric", "Stub: its own loopback, directly attached host subnets", "its normal cost"], ["Non-stub: Point-to-Point, Transit Network and Virtual Link", "65535 (0xffff, MaxLinkMetric), the largest 16-bit link metric"], ~, ["Stub: its own loopback, directly attached host subnets", "its normal cost"]]
```

| Link in the draining router's Router-LSA | Its metric with max-metric on |
|---|---|
| Non-stub: Point-to-Point, Transit Network and Virtual Link | 65535 (`0xffff`, `MaxLinkMetric`), the largest 16-bit link metric |
| Stub: its own loopback, directly attached host subnets | its normal cost |

Think of a road sign reading *"Local Traffic Only, Through Traffic Use Detour."* The neighbors keep their `Full` adjacencies. They shift all **transit** traffic onto other paths while the old path still works. So only brief micro-loops during the recomputation can cost packets, not a dead link. And they still reach the draining router's loopback for management.

Note that `0xffff` (`65535`, `MaxLinkMetric`) is **not** `LSInfinity` (`0xffffff`, `16,777,215`, used in 24-bit summary and external metrics). If every other path also fails during maintenance, routers can still fall back to the path through the draining router, as a last resort.

```play
zoom: next
say: >-
  Note that 65535, MaxLinkMetric, is not LSInfinity, 16,777,215, which is used in 24-bit summary and
  external metrics. So if every other path also fails during maintenance, routers can still fall back to
  the path through the draining router, as a last resort.
mark: [["MaxLinkMetric", "65535 (0xffff)", "16-bit Router-LSA link metrics", "LSInfinity", "16,777,215 (0xffffff)", "24-bit summary and external metrics"], ["MaxLinkMetric", "65535 (0xffff)", "16-bit Router-LSA link metrics"]]
```

| Name | Value | Used in |
|---|---|---|
| `MaxLinkMetric` | 65535 (`0xffff`) | 16-bit Router-LSA link metrics |
| `LSInfinity` | 16,777,215 (`0xffffff`) | 24-bit summary and external metrics |

Step through draining `r2` before an upgrade:

```play
show: next
say: >-
  Now drain r2 before an upgrade. r2, in the north, is the primary transit router, and its loopback,
  10.255.0.2, must stay reachable for the upgrade. Before maintenance, with a cost of 10 on every link, h1's
  traffic for h2 goes via r2, the lowest-cost path. You enable max-metric on FRR, or overload on SR Linux,
  on r2, and r2 re-floods its Router-LSA to both of its neighbors, r1 and r4. In it, every non-stub link
  carries 65535, while its stub links, such as its loopback, keep their normal cost. The adjacencies stay
  Full, so nothing is lost while traffic moves: every router recomputes, and h1's traffic for h2 now goes
  via r3. A ping with destination 10.255.0.2 still reaches r2 directly, because the loopback is a stub link
  at its normal cost. Only traffic through r2 is pushed away. Now suppose the south path through r3 fails
  too, during the work. What happens to h1's traffic for h2?
card: [{still: 0}, ~, 1, 2, ~, 3, 4, ~, ~, ~]
mark: [r2, r2, [h1, r1, r2, r4, h2], r2, [r2, "65535"], r3, r2, r2, r3, (none)]
think: 4
wait: 1
```

```show
title: max-metric moves transit traffic off r2, but not management
text: r2 (north) is the primary transit router. Its loopback 10.255.0.2 must stay reachable for the upgrade.
simplifies: One flow and one management ping; costs are 10 per link before the change.
stage:
  nodes:
    h1: {at: [40, 130], kind: host}
    r1: {at: [220, 130], label: west}
    r2: {at: [430, 30], label: "north · lo 10.255.0.2"}
    r3: {at: [430, 230], label: south}
    r4: {at: [640, 130], label: east}
    h2: {at: [820, 130], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r4-h2]
simulate:
  - caption: Before maintenance, h1's traffic for h2 goes via r2, the lowest-cost path.
    send: [{path: [h1, r1, r2, r4, h2], label: "dst h2", color: "#e8590c"}]
  - caption: You enable max-metric (FRR) or overload (SR Linux) on r2. It re-floods its Router-LSA with every non-stub link at 65535 and its stub links, such as its loopback, at their normal cost.
    send:
      - {from: r2, to: r1, label: "Router-LSA · transit 65535", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, Transit metric: 65535, Stub metric: unchanged}, tag: [Transit metric], color: "#1c7ed6"}
      - {from: r2, to: r4, color: "#1c7ed6", at: 1}
    ports: {r2:r1: {text: "65535", tone: warn}, r2:r4: {text: "65535", tone: warn}}
  - caption: Adjacencies stay Full, so nothing is lost while traffic moves. Every router recomputes, and h1's traffic now goes via r3.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst h2", color: "#e8590c"}]
  - caption: A ping with destination 10.255.0.2 still reaches r2 directly, because the loopback is a stub link at its normal cost. Only traffic through r2 is pushed away.
    send: [{path: [r1, r2], label: "ping dst 10.255.0.2", color: "#e8590c"}]
  - caption: 65535 is large but not infinite. If r3's path failed too during the work, routers would still use r2 as a last resort.
```

```play
show: max-metric moves transit traffic off r2, but not management
say: >-
  It goes via r2, as a last resort. 65535 is large but not infinite, so with no cheaper path left, SPF still
  uses r2. Nothing turns max-metric off by itself, except an on-startup timer.
card: [{still: 4}, 5, ~]
mark: [r2, "65535", (none)]
```

The same mechanism prevents **Border Gateway Protocol (BGP) transit black holes** after a reboot (`on-startup` / `overload-on-boot`). OSPF holds `65535` on transit links for a configured time after boot (FRR: `max-metric router-lsa on-startup <seconds>`). You choose the time to cover how long BGP takes to load its full table on that platform.

```play
zoom: next
say: >-
  That on-startup timer is the same mechanism, used to prevent transit black holes for the Border Gateway
  Protocol, BGP, after a reboot. OSPF holds 65535 on transit links for a configured time after boot: on FRR,
  max-metric router-lsa on-startup, in seconds, and on SR Linux, overload-on-boot. You choose the time to
  cover how long BGP takes to load its full table on that platform.
mark: ["router reboots", ["OSPF holds 65535 on transit linksfor a configured time", "FRR: max-metric router-lsa on-startupSR Linux: overload-on-boot"], "BGP loads its full table"]
```

```mermaid
flowchart LR
  R["router reboots"] --> H["OSPF holds 65535 on transit links<br/>for a configured time"] --> B["BGP loads its full table"]
  F["FRR: max-metric router-lsa on-startup<br/>SR Linux: overload-on-boot"] -.-> H
```

<details class="deeper"><summary>Going deeper: what max-metric can and cannot do, and the H-bit (RFC 8770)</summary>

Because `65535` is only a very large cost, a max-metric router is still used when it is the only path, which is usually what you want during maintenance. It also leaves the router's own prefixes reachable. But it is not "never use me": a path of many ordinary links can add up to more than 65535 (seven links of cost 10,000 do), and then the max-metric router wins again.

RFC 8770 adds a stronger switch, the **H-bit** (host) in the Router-LSA flags: routers that support it remove an H-bit router from transit paths entirely, while still reaching the router itself. Every router in the area must support it for the guarantee to hold, so it is opt-in.

FRR offers three forms: `max-metric router-lsa administrative` (on until removed), `on-startup <seconds>` (after the daemon starts) and `on-shutdown <seconds>` (before it stops, so neighbors move away before the adjacencies drop). A forgotten `administrative` is the classic mistake, and it shows as `65535` on every non-stub link in that router's Router-LSA.

**Where the stub router came from.** Planned maintenance was only one of the reasons for this feature. The first version, RFC 3137 in 2001, lists a router in trouble first: one with a very high processor load, or without enough memory to hold every LSA. Bringing a router into or out of the network gracefully comes second. ([RFC 3137 §1](https://www.rfc-editor.org/rfc/rfc3137.html#section-1))

</details>

The method gives real benefits only where there is some redundancy; with no other path, traffic still goes through the stub router ([RFC 3137 §1](https://www.rfc-editor.org/rfc/rfc3137.html#section-1)).

```quiz
question: "During maintenance, `r2` has `max-metric` on and the south path via `r3` also fails. What happens to traffic from `h1` with destination `h2`?"
choices:
  - text: "It is dropped, because r2's transit links are unreachable"
    why: "65535 (MaxLinkMetric) is a high cost, not LSInfinity. The links are still usable."
  - text: "It goes via r2 as a last resort"
    correct: true
    why: "max-metric only makes r2 the most expensive choice. With no cheaper path left, SPF still uses it."
  - text: "r2 automatically turns max-metric off"
    why: "Nothing turns it off automatically (except an on-startup timer). SPF simply picks the only path left."
```

## Control-plane reload: Graceful Restart (RFC 3623)

Sometimes the hardware stays up and only the OSPF software daemon (`ospfd`) reloads. The kernel or hardware FIB keeps forwarding packets meanwhile (**Non-Stop Forwarding**). In plain OSPF, restarting the daemon drops adjacencies and causes needless churn across the network.

**OSPF Graceful Restart (RFC 3623)** coordinates a quiet control-plane reload between two roles, in four steps:

1. **The restarting router** sends a link-local **Grace-LSA (a Type 9 Opaque LSA, RFC 5250; the box below opens one up)** out every interface before it restarts. The Grace-LSA carries three Type-Length-Value (TLV) fields:
   - **Grace Period**, in seconds. RFC 3623 says it should not exceed 1800.
   - **Restart Reason**, such as `1` = software restart or `2` = software reload/upgrade.
   - On multi-access links, the router's **Internet Protocol (IP) Interface Address**.
2. **Helper Mode.** Neighbors with Helper Mode on keep advertising the restarting router as **`Full`** in their Router-LSAs and Network-LSAs during the grace period. The rest of the area sees no topology change at all. Traffic keeps flowing through the restarting router's intact FIB.
3. **Resync and exit.** When `ospfd` comes back up, it re-forms its `Full` adjacencies and resynchronizes its Link-State Database (LSDB). Then it flushes its Grace-LSA (`MaxAge`), and the helpers leave Helper Mode cleanly.
4. **Strict LSA Checking (RFC 3623 §3.2).** What if *another* link in the area fails while the restarting router's FIB is frozen? Forwarding through a stale FIB can create a routing loop. With **strict LSA checking** on, a helper that sees *any* topology LSA change aborts Helper Mode at once. It tears down the stale adjacency, so the network reconverges safely.

```play
zoom: next
say: >-
  Sometimes the hardware stays up, and only the OSPF software daemon reloads. The kernel or hardware FIB
  keeps forwarding packets meanwhile, which is called Non-Stop Forwarding. In plain OSPF, restarting the
  daemon drops adjacencies and causes needless churn across the network. OSPF Graceful Restart, from RFC
  3623, coordinates a quiet control-plane reload between two roles. First, the restarting router sends a
  link-local Grace-LSA, a Type 9 Opaque LSA, out every interface before it restarts. Second, Helper Mode:
  neighbors with Helper Mode on keep advertising the restarting router as Full in their Router-LSAs and
  Network-LSAs during the grace period. The rest of the area sees no topology change at all, and traffic
  keeps flowing through the restarting router's intact FIB. Third, resync and exit: when the daemon comes
  back up, it re-forms its Full adjacencies and resynchronizes its Link-State Database. Then it flushes its
  Grace-LSA, at MaxAge, and the helpers leave Helper Mode cleanly.
mark: ["ospfd reloads (FIB stays intact)", ~, (none), ["Restarting Router", "Helper Router"], "Type 9 Grace-LSA (Grace Period, Reason)", "Keeps R2 Full in Router-LSA", ["Keeps R2 Full in Router-LSA", "ospfd reloads (FIB stays intact)"], "Hellos + DD resync -> flush Grace-LSA", ["Hellos + DD resync -> flush Grace-LSA", "Exits Helper Mode cleanly"]]
```

```mermaid
sequenceDiagram
  participant R2 as Restarting Router
  participant R1 as Helper Router
  R2->>R1: Type 9 Grace-LSA (Grace Period, Reason)
  Note over R2: ospfd reloads (FIB stays intact)
  Note over R1: Keeps R2 Full in Router-LSA
  R2->>R1: Hellos + DD resync -> flush Grace-LSA
  Note over R1: Exits Helper Mode cleanly
```

```play
zoom: next
say: >-
  The Grace-LSA carries three Type-Length-Value fields. First, the Grace Period, in seconds: RFC 3623 says it
  should not exceed 1800. Then the Restart Reason, such as 1 for a software restart, or 2 for a software
  reload or upgrade. And on multi-access links, the router's IP Interface Address.
mark: [["Grace Period", "Restart Reason", "IP Interface Address"], ["Grace Period", "seconds; RFC 3623: should not exceed 1800"], ["Restart Reason", "such as 1 = software restart, 2 = software reload/upgrade"], ["IP Interface Address", "the router's address, on multi-access links"]]
```

| Grace-LSA TLV | What it carries |
|---|---|
| Grace Period | seconds; RFC 3623: should not exceed 1800 |
| Restart Reason | such as 1 = software restart, 2 = software reload/upgrade |
| IP Interface Address | the router's address, on multi-access links |

<details class="deeper"><summary>Going deeper: inside the Grace-LSA (RFC 3623 Appendix A)</summary>

The Grace-LSA is an ordinary 20-byte LSA header followed by Type-Length-Value fields. In the header,
LS type `9` makes it link-local (it never leaves the link it was sent on), and the 32-bit Link State
ID is split into Opaque Type `3` (grace) and Opaque ID `0`. LS age starts at 0, and that age is the
clock: the grace period ends when the LS age passes the Grace Period value, or when the restarting
router flushes the LSA. For the same reason, the DoNotAge bit is never set on it.

The body, on a broadcast link such as Ethernet:

```figure
type: header
title: "Grace-LSA body on a broadcast link: three TLVs"
note: "Layout from RFC 3623 Appendix A."
fields:
  - {name: Type, bits: 16, value: 1}
  - {name: Length, bits: 16, value: 4}
  - {name: Grace Period, bits: 32, highlight: true, about: "Seconds the helpers keep the router Full; RFC 3623 says it should not exceed 1800"}
  - {name: Type, bits: 16, value: 2}
  - {name: Length, bits: 16, value: 1}
  - {name: Reason, bits: 8, about: "0 unknown, 1 software restart, 2 software reload/upgrade, 3 switch to redundant control processor"}
  - {name: Padding, bits: 24, value: 0, about: "TLVs are padded to 4-byte alignment; the padding isn't counted in Length"}
  - {name: Type, bits: 16, value: 3}
  - {name: Length, bits: 16, value: 4}
  - {name: IP interface address, short: "Interface address", bits: 32, about: "Required on broadcast, NBMA and point-to-multipoint links: helpers identify the restarting router by it"}
```

Types 1 and 2 must always be present. Type 3 is needed only on links where several routers share a
subnet, because there a helper knows its neighbors by interface address rather than by Router ID.
A helper that doesn't recognize a TLV type ignores it.

</details>

Step through a graceful restart, and one that strict LSA checking aborts:

```play
show: next
say: >-
  Now watch a graceful restart: r2's OSPF daemon reloads, and r1 and r4 are the helpers. Before reloading, r2 sends a Grace-LSA, a link-local Type 9 Opaque LSA, out every
  interface, with a grace period of 120 seconds and the reason, a software restart. Then the daemon
  restarts: r2 sends no Hellos, but its FIB is intact, and h1's traffic for h2 still flows through r2 on the
  old FIB. r1 and r4 enter Helper Mode and keep listing r2 as Full in their Router-LSAs, so the rest of the
  area sees no change. The daemon comes back, re-forms its adjacencies, resynchronizes its database and
  flushes the Grace-LSA, which now carries the maximum LS age, MaxAge. The helpers exit cleanly, and nothing
  was lost. Another time, the r3 to r4 link fails during the grace period, r3 floods a changed Router-LSA,
  and both helpers abort Helper Mode at once. That is the fourth step, strict LSA checking: a helper that
  sees any topology LSA change aborts Helper Mode. That matters because r2's frozen FIB knows nothing of the failure,
  so forwarding through r2 could loop. Aborting tears down the stale adjacency, so the network reconverges
  safely.
card: [{still: 1}, 1, 2, ~, 3, ~, 4, ~, ~, ~]
mark: [[r1, r4, r2], r2, [h1, r1, r2, r4, h2], [r1, r4, "helper · Full"], r2, [r1, r4, "Full"], [r3, r1, r4, "helper aborted"], [r1, r4, "helper aborted"], r2, [r1, r4, "helper aborted"]]
```

```show
title: Helpers keep a restarting router Full, unless the topology moves
text: r2's ospfd reloads while its FIB keeps forwarding. r1 and r4 are helpers.
simplifies: The grace period is compressed into a few steps; the resync after restart is one step.
stage:
  nodes:
    h1: {at: [40, 130], kind: host}
    r1: {at: [220, 130], label: "west · helper"}
    r2: {at: [430, 40], label: "north · restarting"}
    r3: {at: [430, 220], label: south}
    r4: {at: [640, 130], label: "east · helper"}
    h2: {at: [820, 130], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r4-h2]
simulate:
  - caption: Before reloading, r2 sends a Grace-LSA (a link-local Type 9 Opaque LSA) out every interface, with a grace period and the reason, a software restart.
    send:
      - {from: r2, to: r1, label: "Grace-LSA · 120 s", pdu: {proto: OSPF LS Update, LSA: Grace-LSA (Type 9), Opaque Type: 3, Scope: link-local, Grace Period: 120 s, Reason: 1 software restart}, tag: [Grace Period, Reason], color: "#1c7ed6"}
      - {from: r2, to: r4, color: "#1c7ed6", at: 1}
  - caption: ospfd restarts. r2 sends no Hellos, but its FIB is intact. r1 and r4 enter Helper Mode and keep listing r2 as Full in their Router-LSAs, so the rest of the area sees no change.
    ports: {r1:r2: {text: helper · Full, tone: ok}, r4:r2: {text: helper · Full, tone: ok}}
    send: [{path: [h1, r1, r2, r4, h2], label: "dst h2 (old FIB)", color: "#e8590c"}]
  - caption: ospfd comes back, re-forms its adjacencies, resynchronizes its database and flushes the Grace-LSA. Helpers exit cleanly; nothing was lost.
    send:
      - {from: r2, to: r1, label: "Grace-LSA · MaxAge", pdu: {proto: OSPF LS Update, LSA: Grace-LSA (Type 9), LS Age: 3600 (MaxAge)}, tag: [LS Age], new: [LS Age], color: "#2b8a3e"}
      - {from: r2, to: r4, color: "#2b8a3e", at: 1}
    ports: {r1:r2: {text: Full, tone: ok}, r4:r2: {text: Full, tone: ok}}
  - caption: Another time, the r3–r4 link fails during the grace period. r2's frozen FIB knows nothing of it, so forwarding through r2 could loop. With strict LSA checking, the helpers see the changed LSA and abort at once.
    links: {r3:r4: down}
    send: [{from: r3, to: r1, label: "LSU r3 · r4 link down", pdu: {proto: OSPF LS Update, LSA: Router-LSA of r3, Removed: link to r4}, tag: [Removed], color: "#c92a2a"}]
    ports: {r1:r2: {text: helper aborted, tone: bad}, r4:r2: {text: helper aborted, tone: bad}}
```

Watch for one subtle interaction with BFD. If BFD runs in software inside the restarting router's control plane, BFD goes `Down` during the reload and tears down OSPF anyway. The exception is BFD offloaded to hardware that advertises the **Control Plane Independent (`C`) bit** (RFC 5880 §4.1).

```play
zoom: next
say: >-
  Watch for one subtle interaction with BFD. If BFD runs in software inside the restarting router's control
  plane, BFD goes Down during the reload and tears down OSPF anyway. The exception is BFD offloaded to
  hardware that advertises the Control Plane Independent bit, the C bit, from RFC 5880.
mark: [(none), ["BFD in software, in the restartingrouter's control plane", "goes Down during the reload", "tears down OSPF anyway"], ["BFD offloaded to hardware that advertisesthe Control Plane Independent (C) bit", "the exception"]]
```

```mermaid
flowchart LR
  S["BFD in software, in the restarting<br/>router's control plane"] --> D["goes Down during the reload"] --> T["tears down OSPF anyway"]
  H["BFD offloaded to hardware that advertises<br/>the Control Plane Independent (C) bit"] --> U["the exception"]
```

Why does plain OSPF abandon a restarting router whose hardware still forwards? RFC 3623 says this is intentional: a router that is rebuilding its database is out of step with the others, and avoiding it keeps loops and black holes to a minimum. Graceful Restart is safe only under two conditions, a topology that stays stable and a forwarding table that survives the restart. If the topology changes, it falls back to an ordinary restart ([RFC 3623 §1](https://www.rfc-editor.org/rfc/rfc3623.html#section-1)).

```quiz
question: "While `r2` restarts gracefully, what do routers elsewhere in the area see?"
choices:
  - text: "r2's links disappear, then come back"
    why: "That's an ordinary restart. With Graceful Restart, helpers keep advertising r2 as Full, so nothing changes."
  - text: "No change at all in the LSDB"
    correct: true
    why: "Helpers keep r2 in their Router-LSAs during the grace period, so no new topology LSAs are flooded and nobody re-runs SPF."
  - text: "A Grace-LSA flooded across the whole area"
    why: "The Grace-LSA is a Type 9, link-local Opaque LSA. Only r2's direct neighbors see it."
```

## What goes wrong and how you see it

- **Unexpectedly slow BFD failover:** one peer enforces a higher minimum interval (for example, a software BFD that only accepts `1000 ms`). So the negotiated detection time is `3 s` instead of `900 ms`. Look at both the local and the remote negotiated timers in the BFD peer state.
- **LSA arrival drops during failover:** `lsa-arrival` is higher than a neighbor's `lsa-second-wait`. Correct rapid updates are discarded until the next 5-second retransmission.
- **Forgotten `max-metric` after maintenance:** traffic stays pinned on lower-capacity backup paths long after an upgrade finishes. Look in the router's Type 1 Router-LSA for `TOS 0 Metric: 65535`.

  TOS means Type of Service. The TOS 0 metric is the link's one required metric (RFC 2328 A.4.2); per-TOS metrics survive only for backward compatibility (§12.3).
- **Graceful Restart aborted or ignored:** without `capability opaque` (RFC 5250), Grace-LSAs can't be exchanged. Or an unrelated link flap triggers Strict LSA Checking, which aborts Helper Mode at once.

The four at a glance:

```play
zoom: next
say: >-
  Here is what goes wrong, and how you see it. Unexpectedly slow BFD failover: one peer enforces a higher
  minimum interval, for example a software BFD that only accepts 1000 milliseconds. So the negotiated
  detection time is 3 seconds instead of 900 milliseconds: look at both the local and the remote negotiated
  timers in the BFD peer state. LSA arrival drops during failover: lsa-arrival is higher than a neighbor's
  lsa-second-wait, so correct rapid updates are discarded until the next 5-second retransmission. A forgotten
  max-metric after maintenance: traffic stays pinned on lower-capacity backup paths long after an upgrade
  finishes. Look in the router's Type 1 Router-LSA for TOS 0 Metric: 65535. TOS means Type of Service, and
  the TOS 0 metric is the link's one required metric. And Graceful Restart aborted or ignored: without
  capability opaque, Grace-LSAs can't be exchanged, or an unrelated link flap triggers strict LSA checking,
  which aborts Helper Mode at once.
mark: [(none), ["Slow BFD failover: 3 s, not 900 ms", "one peer only accepts 1000 ms"], ["Slow BFD failover: 3 s, not 900 ms", "one peer only accepts 1000 ms", "both the local and the remote negotiated timers in the BFD peer state"], ["LSA arrival drops during failover", "lsa-arrival above a neighbor's lsa-second-wait", "correct rapid updates discarded until the next 5-second retransmission"], ["Forgotten max-metric after maintenance", "traffic pinned on lower-capacity backup paths"], ["Forgotten max-metric after maintenance", "traffic pinned on lower-capacity backup paths", "TOS 0 Metric: 65535 in the router's Router-LSA"], ~, ["Graceful Restart aborted or ignored", "no capability opaque, or a flap trips strict LSA checking", "Grace-LSAs not exchanged, or Helper Mode aborted at once"]]
```

| Problem | Cause | How you see it |
|---|---|---|
| Slow BFD failover: 3 s, not 900 ms | one peer only accepts 1000 ms | both the local and the remote negotiated timers in the BFD peer state |
| LSA arrival drops during failover | `lsa-arrival` above a neighbor's `lsa-second-wait` | correct rapid updates discarded until the next 5-second retransmission |
| Forgotten max-metric after maintenance | traffic pinned on lower-capacity backup paths | `TOS 0 Metric: 65535` in the router's Router-LSA |
| Graceful Restart aborted or ignored | no `capability opaque`, or a flap trips strict LSA checking | Grace-LSAs not exchanged, or Helper Mode aborted at once |

Step through the `lsa-arrival` trap from the list above:

```play
show: next
say: >-
  Now step through the lsa-arrival trap. r2 uses a second wait of 200 milliseconds, but r1 was left at an
  lsa-arrival of 1000 milliseconds. r2's link goes down, and r2 floods a new Router-LSA, which r1 accepts.
  The link comes back 200 milliseconds later, and r2 correctly sends the next version, but it arrives sooner
  than r1's lsa-arrival of 1000 milliseconds, so r1 discards it as too soon. So r1 runs on the stale copy.
  It is up to date again only when r2's retransmission arrives, 5 seconds later. Setting lsa-arrival to 100
  milliseconds, no more than r2's second wait, avoids the gap.
card: [{still: 0}, ~, 1, 2, ~, 3, ~]
mark: [(none), [r1, r2], [r2, r1], [r2, r1, "stale LSA"], ["stale LSA", r1], [r1, "up to date"], r1]
```

```show
title: lsa-arrival larger than the neighbor's second-wait drops a real update
text: r2 uses second-wait 200 ms; r1 was left at lsa-arrival 1000 ms.
simplifies: One LSA, two versions 200 ms apart; acknowledgments other than the missing one are left out.
stage:
  nodes:
    r1: {at: [80, 120], label: "lsa-arrival 1000 ms"}
    r2: {at: [440, 120], label: "second-wait 200 ms"}
  links: [r1-r2]
simulate:
  - caption: r2's link goes down and r2 floods a new Router-LSA. r1 accepts it.
    send: [{from: r2, to: r1, label: "LSU r2 · seq …06", pdu: {proto: OSPF LS Update, LSA: Router-LSA of r2, Seq: "0x80000006"}, tag: [Seq], color: "#1c7ed6"}]
  - caption: The link comes back 200 ms later and r2, correctly, sends the next version. It arrives sooner than r1's lsa-arrival of 1000 ms, so r1 discards it as too soon.
    send: [{from: r2, to: r1, label: "LSU r2 · seq …07", pdu: {proto: OSPF LS Update, LSA: Router-LSA of r2, Seq: "0x80000007", Since last copy: 200 ms}, tag: [Seq, Since last copy], new: [Seq], color: "#1c7ed6", drop: "< lsa-arrival"}]
    ports: {r1:r2: {text: stale LSA, tone: bad}}
  - caption: r1 runs on the stale copy until r2's retransmission, 5 seconds later. Setting lsa-arrival to 100 ms, no more than r2's second-wait, avoids the gap.
    send: [{from: r2, to: r1, label: "LSU · retransmit (5 s)", pdu: {proto: OSPF LS Update, LSA: Router-LSA of r2, Seq: "0x80000007", Kind: retransmission}, tag: [Seq, Kind], color: "#1c7ed6"}]
    ports: {r1:r2: {text: up to date, tone: ok}}
```

## Seen in a running lab

The four convergence labs show each tool's state in a few `show` commands.

**BFD's negotiated timers.** On an FRR router in `ospf-convergence-bfd`, the BFD peer table gives
the local and remote intervals and the detection time the slower side imposed:

```text
r4# show bfd peers
BFD Peers:
	peer 10.0.3.0 vrf default interface eth1
		ID: 4179953423
		Remote ID: 1889814722
		Active mode
		Status: up
		Uptime: 44 second(s)
		Diagnostics: ok
		Remote diagnostics: ok
		Peer Type: dynamic
		RTT min/avg/max: 0/0/0 usec
		Local timers:
			Detect-multiplier: 3
			Receive interval: 300ms
			Transmission interval: 300ms
			Echo receive interval: 50ms
			Echo transmission interval: disabled
		Remote timers:
			Detect-multiplier: 3
			Receive interval: 300ms
			Transmission interval: 300ms
			Echo receive interval: 50ms
```

This is r4's session with r2 (`10.0.3.0`), both FRR. `ID` and `Remote ID` are the two
discriminators: r4's own, and the one r2 chose, which r4 echoes in every packet. `Peer Type:
dynamic` means OSPF asked for the session (`ip ospf bfd` on the interface) rather than a static
`peer` line. Both sides run FRR's defaults, 300 ms with multiplier 3, so neither has to slow the
other down and each declares the link dead after 3 × 300 ms = 900 ms of silence. `Diagnostics: ok`
is the diagnostic code of the last state change; after a failure it names the cause, such as
control detection time expired.

**A drained router's Router-LSA.** In `ospf-convergence-max-metric`, `r2`'s own Router-LSA with
transit links at `65535` and its loopback still at its normal cost:

```text
r4# show ip ospf database router 10.255.0.2
...
  LS Seq Number: 80000006
  Checksum: 0xfc94
  Length: 84

   Number of Links: 5

    Link connected to: another Router (point-to-point)
     (Link ID) Neighboring Router ID: 10.255.0.1
     (Link Data) Router Interface address: 10.0.1.1
      Number of TOS metrics: 0
       TOS 0 Metric: 65535

    Link connected to: Stub Network
     (Link ID) Net: 10.0.1.0
     (Link Data) Network Mask: 255.255.255.254
      Number of TOS metrics: 0
       TOS 0 Metric: 10

    Link connected to: another Router (point-to-point)
     (Link ID) Neighboring Router ID: 10.255.0.4
     (Link Data) Router Interface address: 10.0.3.0
      Number of TOS metrics: 0
       TOS 0 Metric: 65535

    Link connected to: Stub Network
     (Link ID) Net: 10.0.3.0
     (Link Data) Network Mask: 255.255.255.254
      Number of TOS metrics: 0
       TOS 0 Metric: 10

    Link connected to: Stub Network
     (Link ID) Net: 10.255.0.2
     (Link Data) Network Mask: 255.255.255.255
      Number of TOS metrics: 0
       TOS 0 Metric: 0
```

r4 reads r2's LSA after `max-metric router-lsa administrative`. Only the two point-to-point links,
the ones other routers would cross to go through r2, carry `65535`. Every stub keeps its cost: the
two `/31` link subnets at 10 and the loopback `10.255.0.2/32` at 0, so r2 itself stays reachable at
its normal cost.

Step through the same two readings from a fresh run of each lab (BFD discriminators are new numbers every run):

```play
show: next
say: >-
  The four convergence labs show each tool's state in a few show commands. Here are two readings on r4, an
  FRR router, from a fresh run of each lab. In the BFD lab, show bfd peers lists r4's session with r2, at
  10.0.3.0, both FRR. ID and Remote ID are the two discriminators: r4's own, and the one r2 chose, which r4
  echoes in every packet. Peer Type dynamic means OSPF asked for the session, with ip ospf bfd on the
  interface, rather than a static peer line. Diagnostics ok is the diagnostic code of the last state change,
  and after a failure it names the cause, such as control detection time expired. Further down are the
  timers. Both sides run FRR's defaults, 300 milliseconds with multiplier 3, so neither has to slow the other
  down. Each declares the link dead after 3 times 300 milliseconds, or 900 milliseconds of silence.
card: [{still: 0}, ~, 1, ~, ~, ~, 2, ~, ~]
mark: [(none), (none), "peer 10.0.3.0", ["ID: 3699775036", "Remote ID: 373050698"], "Peer Type: dynamic", "Diagnostics: ok", (none), ["Detect-multiplier: 3", "300ms"], ~]
```

```show
title: Reading BFD timers and a drained Router-LSA on r4
text: "r4 (FRR) after Task 1 of ospf-convergence-bfd, then after Task 1 of ospf-convergence-max-metric."
simplifies: "Two labs' readings on one terminal; the RTT and echo lines and FRR's TOS lines are left out."
scene: {type: terminal, host: "r4 (FRR 10.4.1)", prompt: "r4#", from: "ospf-convergence-bfd and ospf-convergence-max-metric, r4 after Task 1 (runs Dec 21)"}
simulate:
  - caption: "r4's BFD session with r2. ID is r4's discriminator, Remote ID is r2's. Peer Type dynamic: OSPF asked for the session."
    run:
      cmd: show bfd peers
      out: |
        	peer 10.0.3.0 vrf default interface eth1
        		ID: 3699775036
        		Remote ID: 373050698
        		Status: up
        		Diagnostics: ok
        		Peer Type: dynamic
      hl: {"Status: up": ok, "Peer Type: dynamic": info}
  - caption: "Both ends run FRR's 300 ms with multiplier 3, so neither slows the other: 3 × 300 ms = 900 ms of silence and the link is declared dead."
    run:
      cmd: ""
      out: |
        		Local timers:
        			Detect-multiplier: 3
        			Receive interval: 300ms
        			Transmission interval: 300ms
        		Remote timers:
        			Detect-multiplier: 3
        			Receive interval: 300ms
        			Transmission interval: 300ms
      hl: {"300ms": ok, "Detect-multiplier: 3": info}
  - caption: "In the max-metric lab: r2's Router-LSA after max-metric router-lsa administrative. Both point-to-point links read 65535."
    run:
      cmd: show ip ospf database router 10.255.0.2
      out: |2
          LS Seq Number: 80000006
            Link connected to: another Router (point-to-point)
             (Link ID) Neighboring Router ID: 10.255.0.1
               TOS 0 Metric: 65535
            Link connected to: another Router (point-to-point)
             (Link ID) Neighboring Router ID: 10.255.0.4
               TOS 0 Metric: 65535
      hl: {"65535": warn}
  - caption: "The stubs keep their costs, the loopback at 0, so r2 itself stays reachable at its normal cost while no one crosses it."
    run:
      cmd: ""
      out: |2
            Link connected to: Stub Network
             (Link ID) Net: 10.255.0.2
               TOS 0 Metric: 0
      hl: {"Metric: 0": ok}
```

```play
show: Reading BFD timers and a drained Router-LSA on r4
say: >-
  In the max-metric lab, r4 reads r2's Router-LSA after max-metric router-lsa administrative. Only the two
  point-to-point links, the ones other routers would cross to go through r2, carry 65535. The stubs keep
  their costs: r2's loopback, 10.255.0.2, is still at 0. So r2 itself stays reachable at its normal cost,
  while no one crosses it.
card: [3, ~, 4, ~]
mark: ["show ip ospf database router 10.255.0.2", ["point-to-point", "65535"], ["Net: 10.255.0.2", "Metric: 0"], ~]
```

**A Grace-LSA in the database.** During the graceful restart in `ospf-convergence-graceful-restart`,
a helper's database briefly holds the Type 9 opaque LSA with the grace period and reason. This is
`r4` a few seconds after `r2` ran `graceful-restart prepare ip ospf` and its `ospfd` stopped:

```play
zoom: next
say: >-
  During the graceful restart in the graceful-restart lab, a helper's database briefly holds the Type 9
  opaque LSA. This is r4, a few seconds after r2 ran graceful-restart prepare ip ospf and its OSPF daemon
  stopped. For an opaque LSA, the Link State ID is split in two: the first byte is the Opaque Type, 3 for a
  Grace-LSA, and the other three bytes the Opaque ID, 0, which FRR prints as 3.0.0.0. The O in Options is the
  opaque capability bit. The 16 bytes of data are the two TLVs: a 120-second grace period, and reason 1,
  software restart.
mark: ["Link-Local Opaque-LSA (Area 0.0.0.0)", "Advertising Router: 10.255.0.2", ["Link State ID: 3.0.0.0", "Opaque-Type 3 (Grace-LSA)", "Opaque-ID   0x0"], "*|O|-|-|-|-|E|-", ["Opaque-Info: 16 octets of data", "Grace period:120", "Restart reason:Software restart"]]
```

```text
r4# show ip ospf database opaque-link
...
                Link-Local Opaque-LSA (Area 0.0.0.0)

  LS age: 4
  Options: 0x42 : *|O|-|-|-|-|E|-
  LS Flags: 0x6
  LS Type: Link-Local Opaque-LSA
  Link State ID: 3.0.0.0 (Link-Local Opaque-Type/ID)
  Advertising Router: 10.255.0.2
  LS Seq Number: 80000002
  Checksum: 0xd9a3
  Length: 36

  Opaque-Type 3 (Grace-LSA)
  Opaque-ID   0x0
  Opaque-Info: 16 octets of data
  TLV info:
   Grace period:120
   Restart reason:Software restart
```

For an opaque LSA the Link State ID is split in two: the first byte is the Opaque Type (3, Grace-LSA)
and the other three the Opaque ID (0), which FRR prints as `3.0.0.0`. The `O` in Options is the opaque
capability bit. The 16 bytes of data are the two TLVs: a 120 s grace period and reason 1, software
restart.

**The helper at work.** Whether `r4` then actually helps is a separate decision. Here is `r4` about
15 s into the same kind of restart:

```play
zoom: next
say: >-
  Whether r4 then actually helps is a separate decision. Here is r4 about 15 seconds into the same kind of
  restart. It is helping one neighbor, r2, and is counting down the 120-second grace period that r2 asked
  for. Supported Graceful restart interval, 1800, is the longest grace period r4 would accept. Last Helper
  exit Reason is about the previous helper session: an earlier try had ended with Topology Change.
mark: [(none), (none), ["Number of Active neighbours in graceful restart: 1", "Routerid : 10.255.0.2", "Received Grace period : 120(in seconds).", "Remaining GraceTime:104(in seconds)."], "Supported Graceful restart interval: 1800(in seconds).", "Last Helper exit Reason :Topology Change"]
```

```text
r4# show ip ospf graceful-restart helper detail

       OSPF Router with ID (10.255.0.4)

 Graceful restart helper support enabled.
 Strict LSA check is enabled.
 Helper supported for Planned and Unplanned Restarts.
 Supported Graceful restart interval: 1800(in seconds).
 Last Helper exit Reason :Topology Change
 Number of Active neighbours in graceful restart: 1
 Neighbour 1 :
   Address  : 10.0.3.0
   Routerid : 10.255.0.2
   Received Grace period : 120(in seconds).
   Actual Grace period : 120(in seconds)
   Remaining GraceTime:104(in seconds).
   Graceful Restart reason: Software restart.
```

`r4` is helping one neighbor, `r2`, and is counting down the 120 s grace period that `r2` asked for.
`Supported Graceful restart interval: 1800` is the longest grace period `r4` would accept. Its
`show ip ospf neighbor` still listed `r2` as `Full` with an uptime of 3m12s, so the adjacency was
never torn down. `Last Helper exit Reason` is about the *previous* helper session: an earlier try
of ours had ended with `Topology Change`. After `r2`'s new `ospfd` came back and flushed its
Grace-LSA, the same line read `Successful graceful restart`.

That earlier failure is worth knowing about. In that try, BFD was still bound to OSPF on `r2`'s
links. Right after the Grace-LSA, `r2` lost its BFD session to `r1` and dropped `r1`
(`Full -> Deleted (InactivityTimer)`). `r2` then flooded a Router-LSA without the `r1` link, and
strict LSA checking on `r4` treated that changed Router-LSA as a topology change. Graceful restart
and BFD have to be planned together; the lab removes BFD before its restart.

```play
zoom: next
say: >-
  That earlier failure is worth knowing about. In that try, BFD was still bound to OSPF on r2's links. Right
  after the Grace-LSA, r2 lost its BFD session to r1 and dropped r1. r2 then flooded a Router-LSA without
  the r1 link, and strict LSA checking on r4 treated that changed Router-LSA as a topology change. Graceful
  restart and BFD have to be planned together, so the lab removes BFD before its restart.
mark: [(none), "BFD still bound to OSPFon r2's links", "r2 loses BFD to r1and drops r1", ["r2 floods a Router-LSAwithout the r1 link", "strict LSA checking on r4:Topology Change"], "the lab removes BFDbefore its restart"]
```

```mermaid
flowchart LR
  B["BFD still bound to OSPF<br/>on r2's links"] --> D["r2 loses BFD to r1<br/>and drops r1"] --> F["r2 floods a Router-LSA<br/>without the r1 link"] --> S["strict LSA checking on r4:<br/>Topology Change"]
  P["the lab removes BFD<br/>before its restart"]
```

## Summary

- Failover time is the sum of five stages: detecting the failure, building a new LSA, flooding it, running SPF, and
  updating the forwarding table.
- With default timers and a silent failure, detection dominates: OSPF can take 40 seconds to notice.
- Bidirectional Forwarding Detection (BFD) finds a failure with small, frequent packets. The slower side sets the
  pace: 300 ms intervals and a multiplier of 3 give 900 ms.
- Exponential throttling reacts fast to a first event and waits longer during a storm of flaps. Neighbors must
  accept a new copy of an LSA at least as often as it may be sent.
- While routers disagree about the path, a micro-loop can form. Using the same back-off on every router shortens it but
  does not always prevent it.
- For maintenance, max-metric sets a router's non-stub links to 65,535. Traffic moves away while the adjacencies stay
  Full, and the router remains a last resort.
- Graceful Restart keeps traffic flowing while only the OSPF software reloads. Neighbors keep advertising the router as Full,
  unless the topology changes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Convergence | The time the network takes to settle on new paths | The five stages of OSPF convergence |
| Forwarding Information Base (FIB) | The next hops programmed into the kernel or hardware forwarding plane | The five stages of OSPF convergence |
| Bidirectional Forwarding Detection (BFD) | A small, dedicated check that tells OSPF when packets stop arriving | Stage 1: Fast detection with BFD (RFC 5880 / 5881) |
| Detection time | The neighbor's effective transmit interval times its Detect Multiplier | Stage 1: Fast detection with BFD (RFC 5880 / 5881) |
| Exponential throttling | Short waits for the first events and longer ones, up to a cap, in a storm | Stages 2 and 4: Exponential SPF and LSA throttling |
| MinLSArrival | The minimum spacing between accepted copies of the same LSA | Stages 2 and 4: Exponential SPF and LSA throttling |
| Micro-loop | Packets bouncing between a router that has switched paths and one that has not | Stages 2 and 4: Exponential SPF and LSA throttling |
| Stub router (max-metric) | A router that advertises 65,535 on its non-stub links so that others avoid it | Planned maintenance: stub-router max-metric (RFC 6987) |
| Graceful Restart | A coordinated reload of the OSPF software while forwarding continues | Control-plane reload: Graceful Restart (RFC 3623) |
| Grace-LSA | The link-local LSA that announces a restart and its grace period | Control-plane reload: Graceful Restart (RFC 3623) |
| Helper Mode | Neighbors keep advertising the restarting router as Full | Control-plane reload: Graceful Restart (RFC 3623) |
| Strict LSA checking | A helper stops helping at once if any topology LSA changes | Control-plane reload: Graceful Restart (RFC 3623) |

## Check your understanding

1. Router `r1` configures BFD `300 ms / 300 ms / multiplier 3`, while containerized `r2` advertises a `1000 ms` minimum receive interval with multiplier `3`. What is the effective detection time?

   <details class="deeper"><summary>Answer</summary>

   `max(300 ms, 1000 ms) × 3 = 3000 ms` (`3` seconds). The slower side always governs the negotiated BFD transmit rate.

   </details>

2. Why should `lsa-arrival` (`100 ms`) always be less than or equal to your neighbors' `lsa-second-wait` (`200 ms`)?

   <details class="deeper"><summary>Answer</summary>

   If a neighbor legitimately sends a second LSA update `200 ms` after the first, a receiver with a larger `lsa-arrival` (say `1000 ms`) will discard it as arriving too soon, delaying convergence until the neighbor's 5-second retransmission timer fires.

   </details>

3. When you enable RFC 6987 `max-metric router-lsa` on a transit router, why can you still ping its loopback while through-traffic moves to the backup path?

   <details class="deeper"><summary>Answer</summary>

   RFC 6987 raises only the **non-stub** links (Point-to-Point, Transit Network and Virtual Link) in the Router-LSA to `65535` (`MaxLinkMetric`). **Stub** links — including the router's own loopback — keep their normal cost (`0`), so management traffic still reaches it directly.

   </details>

4. Why is **Strict LSA Checking** important whenever Graceful Restart Helper Mode is enabled?

   <details class="deeper"><summary>Answer</summary>

   While a restarting router's control plane is offline, its FIB is frozen. If another link in the area fails during the grace period, neighbors routing through that frozen FIB could form a forwarding loop. Strict LSA Checking aborts Helper Mode immediately on any topology LSA change.

   </details>

## Where you'll see this

- `ospf-convergence-bfd`: binding BFD to OSPF across SR Linux and FRR, comparing hardware vs software timer floors, and running a live link-failure drill.
- `ospf-convergence-throttling`: replacing fixed 5-second LSA and 1-second SPF waits with three-stage exponential throttling (`50 / 200 / 5000 ms`).
- `ospf-convergence-max-metric`: draining transit traffic off `r2` with RFC 6987 `65535` while verifying its loopback stays reachable.
- `ospf-convergence-graceful-restart`: enabling RFC 3623 Graceful Restart, Opaque LSA capability, Helper Mode, and Strict LSA Checking across SR Linux and FRR.

## Reference

- [RFC 5880 §4.1, §6.2, §6.4, §6.8.3](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.2), [RFC 5881](https://www.rfc-editor.org/rfc/rfc5881.html) and [RFC 5882](https://www.rfc-editor.org/rfc/rfc5882.html): BFD packet and the Control Plane Independent bit, states, Echo (UDP 3785), slow rate while not Up, TTL 255 on single-hop sessions (RFC 5881 §5), and how clients react.
- [RFC 9355](https://www.rfc-editor.org/rfc/rfc9355.html): OSPF BFD strict mode.
- B. Decraene and others, ["Shortest Path First (SPF) Back-Off Delay Algorithm for Link-State IGPs"](https://www.rfc-editor.org/rfc/rfc8405.html), RFC 8405, June 2018: consistent tables need the same LSDB and computation at about the same time; different implementations' back-off algorithms raise the chance and length of micro-loops in multi-vendor networks (§1); the state machine (§5); suggested defaults of 50 ms, 200 ms and 5000 ms and the same values on every router in an area (§6); it reduces but doesn't prevent micro-loops (§8)
- M. Shand and S. Bryant, ["A Framework for Loop-Free Convergence"](https://www.rfc-editor.org/rfc/rfc5715.html), RFC 5715, 2010: what a micro-loop is, caused by inconsistent FIBs during convergence, a looping packet lasting until the FIBs agree or its TTL expires (§2); a router closer to the failure revising its routes before one farther away, and ordered FIB updates among the ways to prevent them (§6.7)
- [RFC 6987](https://www.rfc-editor.org/rfc/rfc6987.html) and [RFC 8770](https://www.rfc-editor.org/rfc/rfc8770.html): stub-router MaxLinkMetric; the H-bit.
- [RFC 3623](https://www.rfc-editor.org/rfc/rfc3623.html): graceful restart, Grace-LSA, grace period not above 1800 s; Appendix A: Opaque Type 3, LS age as the grace clock, never DoNotAge, the three TLVs and 4-byte padding; why OSPF normally routes around a restarting router, and the two conditions for staying (§1)
- [RFC 2328 §12.4 and Appendix B](https://www.rfc-editor.org/rfc/rfc2328.html#section-12): MinLSInterval is the minimum time between two originations of the same LSA, 5 seconds.
- [FRR 10.4 source, `ospfd/ospf_opaque.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_opaque.c): the only caller of `ospf_lsa_refresh_delay()`, so MinLSInterval holds only opaque LSAs.
- [FRR 10.4 source, `lib/libospf.h`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/libospf.h), [`ospfd/ospf_spf.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_spf.c) and [`ospfd/ospf_bfd.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_bfd.c): SPF and LSA timer defaults, linear hold growth, BFD session start at 2-Way.
- [Nokia SR Linux 25.10 YANG, `srl_nokia-ospf.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): `timers spf-wait` and `lsa-generate` defaults, `lsa-arrival`, `overload` and `overload-on-boot`.
- D. Katz and D. Ward, ["Generic Application of Bidirectional Forwarding Detection (BFD)"](https://www.rfc-editor.org/rfc/rfc5882.html), RFC 5882, June 2010: BFD as an adviser, and one session per path (§2)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2178.html), RFC 2178, July 1997: why the receiver's limit was cut from 5 seconds to 1 (Appendix G.5)
- D. Katz and D. Ward, ["Bidirectional Forwarding Detection (BFD)"](https://www.rfc-editor.org/rfc/rfc5880.html), RFC 5880, June 2010, and J. Moy, P. Pillay-Esnault and A. Lindem, ["Graceful OSPF Restart"](https://www.rfc-editor.org/rfc/rfc3623.html), RFC 3623, November 2003: publication dates (Introduction)
- A. Retana, L. Nguyen, R. White, A. Zinin and D. McPherson, ["OSPF Stub Router Advertisement"](https://www.rfc-editor.org/rfc/rfc3137.html), RFC 3137, June 2001: the situations it was written for, and the need for redundancy (§1)
