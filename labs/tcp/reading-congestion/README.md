# Congestion, queues and delay

## Introduction

**The problem.** The flow-control labs showed a receiver protecting itself with its receive window. This lesson is
about the part of the path nobody owns on the sender's behalf: the routers in between, and their
queues. When senders together offer a link more than it carries, its queue fills and packets are
dropped. If the senders answer by resending faster, the network can end up busy and useless at
once. Congestion control is the set of rules each sender follows so that this doesn't happen.

**Where it came from.** It happened. In October 1986 the early Internet fell into exactly that state,
and the first section, *A road with no traffic lights*, tells the story: the collapse, the
thousandfold drop in throughput between two Berkeley sites, and the fix Van Jacobson and Michael
Karels published in 1988. The collapse had been predicted. The name congestion collapse comes from John Nagle of Ford Aerospace, who
described it in January 1984, almost three years before the October 1986 collapse. His company had
pushed its own network into that state on purpose and found that it was stable ([RFC
896](https://www.rfc-editor.org/rfc/rfc896.html)). The algorithms have stories of their own:
`tcp-congestion-control-slow-start` tells who named slow start, and `tcp-congestion-control-aimd`
who designed CUBIC.

**Where this lesson fits.** It is the background for the congestion-control and queue labs that follow. You'll see why
senders must slow down, how much data a path holds and where delay comes from. Then come three
congestion-control algorithms that decide how fast to go, and the ways routers can signal congestion
before queues bloat. It comes after the flow-control series (`tcp-flow-control-bdp` is its last
lab) and before `tcp-congestion-control-slow-start`, `tcp-congestion-control-aimd` and
`tcp-congestion-control-bbr`, then the queue labs from `tcp-queues-ecn-bufferbloat` on.

## Before you start

This lesson builds on two earlier parts of the course:

- The Transmission Control Protocol (TCP) primer and the flow-control labs in this module:
  acknowledgments, the receive window, and the two ways a sender finds a loss, by repeated
  acknowledgments or by a timeout.
- The basics labs: a router holds packets in a queue while a link is busy.

## A road with no traffic lights

Picture a motorway where every driver decides alone how fast to join, and no one can see the
traffic ahead. When a junction backs up, cars queue. If drivers react to the queue by sending *more*
cars because their first ones "didn't arrive", the jam only gets worse.

That is what happened to the early Internet in October 1986. The Transmission Control Protocol (TCP)
had no congestion window, so a sender could put a whole receive window of data on the network at
once. It resent what it judged lost, and nothing told senders to slow down. Queues filled, packets
were dropped, and the retransmissions filled the queues again.

Between Lawrence Berkeley Laboratory and the University of California, Berkeley, 400 yards apart,
throughput fell from 32 kbit/s to 40 bit/s, nearly a thousand times less. The links were busy the
whole time, carrying copies of packets that would be dropped anyway. That is **congestion
collapse**.

```play
zoom: next
say: >-
  Picture a highway where every driver decides alone how fast to join, and no one can see the traffic ahead.
  When a junction backs up, cars queue. If the drivers react by sending even more cars, because their first
  ones didn't arrive, the jam only gets worse. That is what happened to the early Internet, in October 1986.
  The Transmission Control Protocol, TCP, had no congestion window then, so it resent what it judged lost, and
  nothing told senders to slow down. Queues filled, packets were dropped, and the retransmissions filled the queues
  again. The links were busy the whole time, carrying copies of packets that would be dropped anyway. That
  is called congestion collapse.
mark: [(none), "a router's queue fills", "senders resend, and nothing slows them down", ["a router's queue fills", "packets are dropped", "senders resend, and nothing slows them down"], "senders resend, and nothing slows them down", ["a router's queue fills", "packets are dropped", "senders resend, and nothing slows them down"], "links busy with copies, almost nothing delivered", ["a router's queue fills", "packets are dropped", "senders resend, and nothing slows them down", "links busy with copies, almost nothing delivered"]]
```

```mermaid
flowchart LR
  A["a router's queue fills"] --> B["packets are dropped"]
  B --> C["senders resend, and nothing slows them down"]
  C --> A
  C --> D["links busy with copies, almost nothing delivered"]
```

```play
show: next
say: >-
  Here are two senders, a bottleneck router, and one receiver. The bottleneck's queue onto the next link is
  already 80 percent full. Both senders now push data at the bottleneck, and its outgoing link can't carry it
  all. The queue fills, and sender 2's packet is dropped. In 1986, TCP had no congestion window, so when
  sender 2's timer fires, it resends, with nothing telling it to slow down, into the same full queue, and
  sender 1 does the same.
  Both copies are dropped. Now copies of the same packets fill the queue. The link between the two routers is
  busy all the time, but much of what crosses it is duplicates, or gets dropped further on. Goodput, the
  useful data that reaches the receiver, collapses. Between Lawrence Berkeley Laboratory and the University
  of California, Berkeley, 400 yards apart, throughput fell from 32 kilobits per second to 40 bits per
  second, nearly a thousand times less.
card: [{still: 0}, ~, 1, ~, 2, ~, 3, ~, 4, ~]
mark: [[sender 1, sender 2, bottleneck, receiver], "queue 80%", bottleneck, "queue full", "queue full", ~, ~, "20 Mbit/s", "goodput ≈ 0", ["goodput ≈ 0", "32 kbit/s → 40 bit/s"]]
```

```show
title: Congestion collapse in four steps
text: Step through two senders that resend into a full queue, with nothing telling them to slow down.
simplifies: Two senders and one queue stand for the 1986 Internet; real collapse involved many hosts and many round trips.
stage:
  nodes:
    s1: {at: [40, 40], label: sender 1, kind: host}
    s2: {at: [40, 220], label: sender 2, kind: host}
    r1: {at: [260, 130], label: bottleneck}
    r2: {at: [480, 130]}
    rx: {at: [700, 130], label: receiver, kind: host}
  links: [s1-r1, s2-r1, {r1-r2: 20 Mbit/s}, r2-rx]
start:
  ports: {r1:r2: {text: queue 80%, tone: warn}}
simulate:
  - caption: Both senders push data at r1, whose egress link onto r1–r2 is the bottleneck. The queue there fills.
    send:
      - {path: [s1, r1, r2, rx], label: data, color: "#e8590c"}
      - {path: [s2, r1], label: data, color: "#e8590c", drop: queue full}
    ports: {r1:r2: {text: queue full, tone: bad}}
  - caption: 1986 TCP had no congestion window. sender 2's timer fires and it resends, with nothing telling it to slow down, adding more packets to the same full queue.
    send:
      - {path: [s2, r1], label: resend, color: "#c92a2a", drop: queue full}
      - {path: [s1, r1], label: resend, color: "#c92a2a", drop: queue full, at: 0.3}
  - caption: Copies of the same packets now fill the queue. The r1–r2 link is busy all the time, but much of what crosses it is duplicates or gets dropped further on.
    send:
      - {path: [s1, r1, r2, rx], label: duplicate copy, color: "#868e96"}
  - caption: Goodput, the useful data that reaches the receiver, collapses, 32 kbit/s down to 40 bit/s in 1986. The fix was for each sender to treat loss as a sign to slow down.
    ports: {rx:r2: {text: goodput ≈ 0, tone: bad}, r2:rx: {text: "32 kbit/s → 40 bit/s", tone: bad}}
```

The fix, from Van Jacobson and Michael Karels in 1988, still governs the Internet: **each sender
keeps a congestion window (cwnd), treats loss as a sign of congestion, and slows down**. Nobody in
the core enforces it. It works because nearly every TCP implementation plays by the same cooperative
rule.

```play
zoom: next
say: >-
  The fix, from Van Jacobson and Michael Karels in 1988, still governs the Internet. Each sender keeps a
  congestion window, treats loss as a sign of congestion, and slows down. Nobody in the core enforces it. It
  works because nearly every TCP implementation plays by the same cooperative rule.
mark: [(none), ["each sender keeps a congestion window (cwnd)", "treats loss as a sign of congestion", "slows down"], "nobody in the core enforces it", "nearly every TCP implementation plays by the same cooperative rule"]
```

```mermaid
flowchart LR
  W["each sender keeps a congestion window (cwnd)"] --> L["treats loss as a sign of congestion"]
  L --> S["slows down"]
  N["nobody in the core enforces it"] --> R["nearly every TCP implementation plays by the same cooperative rule"]
```

<details class="deeper"><summary>Going deeper: the acknowledgment (ACK) clock, the other half of Jacobson's fix</summary>

Jacobson's paper rests on a principle he called **conservation of packets**: once a connection is
running at full speed, a new packet should enter the network only when an old one has left it. The
signal that one has left is its acknowledgment.

That gives TCP a free clock. Packets leave the bottleneck link spaced by its serialization time, 1.2
ms apart for 1,500-byte packets at 10 Mbit/s. The receiver acknowledges them as they arrive, so the
ACKs come back with the same 1.2 ms spacing. If the sender transmits one new packet per ACK, it
automatically sends at the bottleneck's rate, without ever measuring it.

This **self-clocking** is why a steady TCP flow doesn't need a timer per packet, and why things go
wrong when ACKs are bunched up by Wi-Fi or by an ACK-thinning middlebox: the clock ticks in bursts,
so the sender bursts too. Pacing, used by the model-based algorithm later in this lesson and by
Linux's `fq` scheduler, replaces the ACK clock with a real one.

</details>

```quiz
question: "In 1986 the links between Berkeley sites were busy all the time, yet almost nothing got through. Why?"
choices:
  - text: "The links were carrying copies of packets that would be dropped anyway, resent into queues that were already full"
    correct: true
    why: "That loop of full queue, drop and resend is congestion collapse: busy links, almost no useful delivery."
  - text: "The links had failed and were only carrying errors"
    why: "The links worked; they were full of retransmissions, not errors."
  - text: "Receivers were advertising zero windows"
    why: "Receive windows protect receivers; the problem was in the routers' queues, which nothing protected."
```

**Why more memory is no cure.** Congestion collapse is stable: once in it, the network stays there.
More memory in the routers does not help. It only delays the collapse, and makes it worse when it
comes ([Request for Comments (RFC) 896](https://www.rfc-editor.org/rfc/rfc896.html)).

**Why treat loss as the signal?** Jacobson and Karels gave a practical reason. A lost packet is a
message that every existing network already delivers, with nothing to change. A rival proposal
needed a new bit in the packet header, and every gateway changed to set it. They also judged damage
in transit to be rare on most paths, far below 1%, so a loss probably meant a full queue ([Jacobson
and Karels, 1988](https://ee.lbl.gov/papers/congavoid.pdf)). The rest of this lesson is partly the
story of where that bargain stops working: noisy links, oversized buffers and shallow ones.

## How much a path holds: the bandwidth-delay product

Before asking how fast to send, ask how much data has to be "on the road" to keep a path busy. That
is the **bandwidth-delay product (BDP)**: the bottleneck link rate multiplied by the base round-trip
time (RTT).

Take a 20 Mbit/s path with a 50 ms round trip: 20,000,000 bits per second × 0.05 s = 1,000,000 bits,
or 125 kilobytes (KB). A sender must have 125 KB sent and not yet acknowledged to fill that path.
With less, it sends what it may, then waits for acknowledgments (ACKs) while the bottleneck link
sits idle.

It is a pipe of water: the BDP is the volume of the pipe. A tap that pours in less than that, then
waits for the first drop to come out of the far end before pouring again, leaves the pipe mostly
empty.

```play
zoom: next
say: >-
  Before asking how fast to send, ask how much data has to be on the road to keep a path busy. That is the
  bandwidth-delay product, or BDP: the bottleneck link rate, multiplied by the base round-trip time. Take a
  20 megabit per second path, with a 50 millisecond round trip. 20,000,000 bits per second, times 0.05
  seconds, is 1,000,000 bits, or 125 kilobytes. A sender must have 125 kilobytes sent, and not yet
  acknowledged, to fill that path. With less, it sends what it may, then waits for acknowledgments, while
  the bottleneck link sits idle. Think of a pipe of water: the BDP is the volume of the pipe. A tap that
  pours in less than that, then waits for the first drop to come out of the far end before pouring again,
  leaves the pipe mostly empty. And whatever goes in beyond the BDP spills into the router's queue, where it
  adds queueing delay.
mark: [(none), ["Bottleneck bandwidth (pipe width, e.g. 20 Mbit/s)", "Propagation RTT (pipe length, e.g. 50 ms)"], ~, "BDP = 125 KB in flight (pipe full, 0 ms queue)", ~, ["below the BDP", "Pipe partly empty (link sits idle)"], "BDP = 125 KB in flight (pipe full, 0 ms queue)", ["below the BDP", "Pipe partly empty (link sits idle)"], ["above the BDP", "Excess spills into router queue (adds queueing delay)"]]
```

```mermaid
flowchart LR
  B["Bottleneck bandwidth (pipe width, e.g. 20 Mbit/s)"] --> P["BDP = 125 KB in flight (pipe full, 0 ms queue)"]
  R["Propagation RTT (pipe length, e.g. 50 ms)"] --> P
  P --> E{"Bytes in flight?"}
  E -- "below the BDP" --> U["Pipe partly empty (link sits idle)"]
  E -- "above the BDP" --> Q["Excess spills into router queue (adds queueing delay)"]
```

```play
zoom: next
say: >-
  Here is the BDP of three paths. A home link to a nearby server, at 50 megabits per second with a 10
  millisecond round trip, holds 62.5 kilobytes, about 43 segments of 1,448 bytes. An office link across a
  country, at 20 megabits per second and 50 milliseconds, holds 125 kilobytes, about 86 segments. A data
  center link across an ocean, at 10 gigabits per second and 100 milliseconds, holds 125 megabytes, about
  86,300 segments. That last row is why window scaling and large socket buffers matter. An unscaled 64
  kilobyte window holds only about 45 segments, and leaves that link 99.95 percent empty.
mark: [(none), [a home link to a nearby server, 50 Mbit/s, 10 ms, 62.5 KB, "~43"], [an office link across a country, 20 Mbit/s, 50 ms, 125 KB, "~86"], [a data center link across an ocean, 10 Gbit/s, 100 ms, 125 megabytes (MB), "~86,300"], ~, ~]
```

| Path | Rate | Round trip | BDP | Segments (1,448 B) |
|---|---|---|---|---|
| a home link to a nearby server | 50 Mbit/s | 10 ms | 62.5 KB | ~43 |
| an office link across a country | 20 Mbit/s | 50 ms | 125 KB | ~86 |
| a data center link across an ocean | 10 Gbit/s | 100 ms | 125 megabytes (MB) | ~86,300 |

The last row is why window scaling and large socket buffers matter: an unscaled 64 KB window holds
about 45 segments (65,535 / 1,448), leaving a 10 Gbit/s transoceanic link 99.95% empty.

```play
show: next
think: 4
wait: 1
say: >-
  Here is one sender on that 20 megabit per second, 50 millisecond path, whose BDP is 125 kilobytes. First,
  sender 1 keeps only 64 kilobytes in flight: it sends them all toward the receiver, then waits for the
  first acknowledgments to come back, 50 milliseconds later. Its window is used up before the first
  acknowledgment returns, so the bottleneck link sits idle about half the time. Now it keeps 125 kilobytes
  in flight, exactly the BDP, and an acknowledgment arrives just as the window runs out. The link is busy
  all the time, and the queue stays empty. What would twice the BDP in flight buy it?
card: [{still: 0}, 1, ~, 2, ~, ~]
mark: [[sender 1, "20 Mbit/s"], sender 1, ["64 KB", "~half the time", empty, idle gaps], sender 1, ["125 KB (= BDP)", always, empty, "full · no queue"], ~]
```

```show
title: Under, at, and over the BDP
text: Step through one sender on a 20 Mbit/s, 50 ms path whose BDP is 125 KB.
simplifies: One sender, a steady stream drawn as single frames; the numbers are the lesson's own example.
stage:
  nodes:
    s1: {at: [40, 40], label: sender 1, kind: host}
    s2: {at: [40, 220], label: sender 2, kind: host}
    r1: {at: [260, 130], label: bottleneck}
    r2: {at: [480, 130]}
    rx: {at: [700, 130], label: receiver, kind: host}
  links: [s1-r1, s2-r1, {r1-r2: 20 Mbit/s}, r2-rx]
tables:
  "sender 1":
    columns: [in flight, link busy, queue at r1]
    rows: []
simulate:
  - caption: sender 1 keeps 64 KB in flight. It is used up before the first ACK returns 50 ms later, so the bottleneck link sits idle about half the time.
    send:
      - {path: [s1, r1, r2, rx], label: "64 KB", color: "#e8590c"}
      - {path: [rx, r2, r1, s1], label: ACKs, color: "#c2255c", at: 2.4}
    tables: {"sender 1": {set: [["64 KB", "~half the time", empty]]}}
    ports: {r1:r2: {text: idle gaps, tone: muted}}
  - caption: With 125 KB in flight, exactly the BDP, an ACK arrives just as the window runs out. The link is busy all the time and the queue stays empty.
    send:
      - {path: [s1, r1, r2, rx], label: "125 KB", color: "#2b8a3e"}
    tables: {"sender 1": {set: [["125 KB (= BDP)", always, empty]]}}
    ports: {r1:r2: {text: full · no queue, tone: ok}}
  - caption: With 250 KB in flight, the link can't go any faster. The extra 125 KB waits in r1's queue, adding 50 ms of queueing delay to every packet and not one bit per second of speed.
    send:
      - {path: [s1, r1, r2, rx], label: "250 KB", color: "#c92a2a"}
    tables: {"sender 1": {set: [["250 KB", always, "125 KB = +50 ms"]]}}
    ports: {r1:r2: {text: standing queue, tone: bad}}
```

```play
show: "Under, at, and over the BDP"
say: >-
  Nothing but delay. With 250 kilobytes in flight, twice the BDP, the sender pushes harder, but the link
  can't go any faster. The extra 125 kilobytes waits in the bottleneck's queue, adding 50 milliseconds of
  queueing delay to every packet, and not one bit per second of speed.
card: [{still: 2}, 3, ~]
mark: [(none), sender 1, ["250 KB", always, "125 KB = +50 ms", standing queue]]
```

```quiz
question: "A sender keeps twice the BDP in flight on a 20 Mbit/s path. What does the extra buy it?"
choices:
  - text: "Twice the throughput"
    why: "The bottleneck link is already full at one BDP; it can't send faster than 20 Mbit/s."
  - text: "Nothing but queueing delay: the extra waits in the bottleneck's queue"
    correct: true
    why: "Beyond the BDP, bytes in flight spill into the router's buffer, so every packet waits longer and throughput stays the same."
  - text: "Protection against loss, because the queue keeps copies"
    why: "A router queue holds packets once, in order; it keeps no copies and resends nothing."
```

## Where delay comes from

One round trip is the sum of four components:

- **Propagation delay:** the time for the physical signal to travel. Light in silica fiber covers
  about 200 km per millisecond, so London to New York (~5,570 km) is about 28 ms each way, whatever
  hardware you buy.
- **Serialization delay:** the time to clock a packet's bits onto the wire. A 1,500-byte packet
  (12,000 bits) takes 1.2 ms at 10 Mbit/s, but only 1.2 microseconds at 10 Gbit/s.
- **Processing delay:** routers and hosts inspecting headers and looking up routes. Small next to
  the other three on most paths.
- **Queueing delay:** the time a packet waits behind other packets in a router's egress buffer. This
  is the only part that changes with load, and it can swing from 0 ms to several seconds.

```play
zoom: next
say: >-
  One round trip is the sum of four parts. Propagation delay is the time for the physical signal to travel.
  Light in silica fiber covers about 200 kilometers per millisecond, so London to New York, about 5,570
  kilometers, is about 28 milliseconds each way, whatever hardware you buy. Serialization delay is the time
  to clock a packet's bits onto the wire. A 1,500-byte packet, 12,000 bits, takes 1.2 milliseconds at 10
  megabits per second, but only 1.2 microseconds at 10 gigabits per second. Processing delay is routers and
  hosts inspecting headers and looking up routes, small next to the other three on most paths. Queueing delay is the time a
  packet waits behind other packets, in a router's outgoing buffer. It is the only part that changes with
  load, and it can swing from 0 milliseconds to several seconds.
mark: [[one round trip, "propagation: fixed by distance", "serialization: fixed by link speed", "processing: small", "queueing: grows with load"], "propagation: fixed by distance", "London to New York, ~5,570 km at ~200 km per ms: about 28 ms each way", "serialization: fixed by link speed", "1,500 bytes: 1.2 ms at 10 Mbit/s, 1.2 µs at 10 Gbit/s", ["processing: small", "small next to the other three on most paths"], "queueing: grows with load", "0 ms to several seconds"]
```

```mermaid
flowchart LR
  P["propagation: fixed by distance"] --- P1["London to New York, ~5,570 km at ~200 km per ms: about 28 ms each way"]
  S["serialization: fixed by link speed"] --- S1["1,500 bytes: 1.2 ms at 10 Mbit/s, 1.2 µs at 10 Gbit/s"]
  X["processing: small"] --- X1["small next to the other three on most paths"]
  Q["queueing: grows with load"] --- Q1["0 ms to several seconds"]
  P1 --> T["one round trip"]
  S1 --> T
  X1 --> T
  Q1 --> T
```

```play
show: next
say: >-
  Here sender 2 pings the receiver across the bottleneck, with 10 milliseconds of propagation each way. The
  link is idle, so the ping meets an empty queue at the bottleneck, and the reply comes straight back. Its
  round trip is about 21 milliseconds: 20 of propagation, and about 1 of serialization and processing. Now
  sender 1 starts a bulk upload with a big window. The bottleneck's outgoing queue fills, and never drains:
  a standing queue. Sender 2 sends the same ping again, and this time it has to wait behind the whole
  backlog. Here, that is 380 milliseconds of queueing. Only queueing delay grew; distance, link speed and
  processing did not change.
card: [{still: 0}, 1, ~, 2, ~, 3, ~, ~]
mark: [[sender 2, receiver, propagation, "20"], [queueing, "0", "-"], [propagation, "20", serialization + processing, "~1"], sender 1, standing queue, sender 2, [queueing, "0", "~380"], [propagation, "20", serialization + processing, "~1", "~380"]]
```

```show
title: A ping behind a standing queue
text: Step through a ping crossing an idle bottleneck, then the same ping during an upload.
simplifies: One router's queue stands for the whole path; propagation is 10 ms each way, and the numbers are rounded.
stage:
  nodes:
    s1: {at: [40, 40], label: sender 1, kind: host}
    s2: {at: [40, 220], label: sender 2, kind: host}
    r1: {at: [260, 130], label: bottleneck}
    r2: {at: [480, 130]}
    rx: {at: [700, 130], label: receiver, kind: host}
  links: [s1-r1, s2-r1, {r1-r2: 20 Mbit/s}, r2-rx]
tables:
  "the ping's round trip (ms)":
    columns: [part, idle, during upload]
    rows:
      - [propagation, "20", "20"]
      - [serialization + processing, "~1", "~1"]
      - [queueing, "0", "-"]
simulate:
  - caption: The link is idle. sender 2's ping meets an empty queue at r1 and comes back in about 21 ms.
    send:
      - {path: [s2, r1, r2, rx], label: ping, color: "#1c7ed6"}
      - {path: [rx, r2, r1, s2], label: reply, color: "#c2255c", at: 2.4}
  - caption: sender 1 starts a bulk upload with a big window. r1's egress queue onto the bottleneck fills and never drains, a standing queue.
    send:
      - {path: [s1, r1], label: bulk upload, color: "#e8590c"}
    ports: {r1:r2: {text: standing queue, tone: bad}}
  - caption: The same ping now waits behind the whole backlog, here 380 ms of it. Only queueing delay grew; distance, link speed and processing did not change.
    send:
      - {path: [s2, r1, r2, rx], label: ping (waits), color: "#1c7ed6"}
    tables: {"the ping's round trip (ms)": {set: [[queueing, "0", "~380"]]}}
```

```quiz
question: "Which part of a round trip can swing from 0 ms to seconds as load changes?"
choices:
  - text: "Propagation delay"
    why: "Propagation is set by distance and the speed of light in fiber; load doesn't change it."
  - text: "Serialization delay"
    why: "Serialization is set by packet size and link speed, both fixed."
  - text: "Queueing delay"
    correct: true
    why: "It is the wait behind other packets in a router's buffer, so it grows with the backlog."
```

A queue exists to absorb short bursts: two packets arriving at the same instant at a link that can
only send one at a time. That is healthy. Trouble starts when a queue never empties: a **standing
queue**. Every packet entering it waits for the entire backlog ahead of it, including a ping, a
Domain Name System (DNS) query, or a video call's audio frame.

A queue so oversized that it holds hundreds of milliseconds or seconds of standing backlog is called
**bufferbloat**. Here is the twist: a loss-based sender grows its congestion window until a packet
is dropped. A classic **tail-drop** First-In, First-Out (FIFO) queue drops only when the buffer is
completely full. So a loss-based sender keeps that queue as full as it can.

```play
zoom: next
say: >-
  A queue exists to absorb short bursts: two packets arriving at the same instant, at a link that can only
  send one at a time. That is healthy. Trouble starts when a queue never empties: a standing queue. Every
  packet entering it waits for the entire backlog ahead of it, including a ping, a DNS query, or a video
  call's audio frame. A queue so oversized that it holds hundreds of milliseconds, or seconds, of standing
  backlog is called bufferbloat. Here is the twist: a loss-based sender grows its congestion window until a
  packet is dropped. A classic tail-drop, first-in first-out queue drops only when the buffer is completely
  full. So a loss-based sender keeps that queue as full as it can.
mark: [["a burst: two packets arrive at the same instant", "the queue absorbs it: healthy"], "the queue absorbs it: healthy", "a standing queue never empties", "every packet waits for the entire backlog ahead of it", "hundreds of milliseconds or seconds of backlog: bufferbloat", "a loss-based sender grows its window until a packet is dropped", "a tail-drop FIFO queue drops only when completely full", "the sender keeps that queue as full as it can"]
```

```mermaid
flowchart LR
  B["a burst: two packets arrive at the same instant"] --> H["the queue absorbs it: healthy"]
  S["a standing queue never empties"] --> W["every packet waits for the entire backlog ahead of it"]
  W --> BB["hundreds of milliseconds or seconds of backlog: bufferbloat"]
  L["a loss-based sender grows its window until a packet is dropped"] --> T["a tail-drop FIFO queue drops only when completely full"]
  T --> F["the sender keeps that queue as full as it can"]
```

<details class="deeper"><summary>Going deeper: turning a buffer size into a delay</summary>

A queue's delay is its size divided by the rate it drains at. That is all the arithmetic you need to
spot bufferbloat:

| Buffer | Link rate | Delay when full |
|---|---|---|
| 1 MB | 1 Gbit/s | 8 ms |
| 1 MB | 10 Mbit/s | 800 ms |
| 256 KB | 1 Mbit/s (a slow uplink) | about 2 s |

The same buffer that is harmless on a fast port adds most of a second on a slow one. A buffer
sized in bytes or packets for a fast port is far too deep when the same box drains at a slow
rate. The classic rule of thumb, one BDP of buffer per port, was shown by Appenzeller,
Keslassy and McKeown (2004) to be far too much on links carrying many flows: about BDP ÷ √N is
enough for N long-lived flows.

</details>

## Slow start and Reno: add a little, halve on loss

A new connection does not know the path's BDP. Sending a megabyte at once could overwhelm a slow
link; sending one segment per round trip would take forever to reach 10 Gbit/s. So TCP opens with
**slow start** (Request for Comments (RFC) 5681 §3.1):

1. Start with an **initial window** (10 segments on modern Linux, per RFC 6928).
2. For every segment acknowledged, add 1 segment to `cwnd`. That **doubles** `cwnd` every round
   trip: 10 → 20 → 40 → 80 → 160.
3. Stop doubling at the first loss, or when `cwnd` reaches the **slow-start threshold (`ssthresh`)**,
   or when a heuristic like Linux's **HyStart** sees the round-trip time rising because a queue is
   starting to build.

```play
zoom: next
say: >-
  A new connection does not know the path's BDP. Sending a megabyte at once could overwhelm a slow link, and
  sending one segment per round trip would take forever to reach 10 gigabits per second. So TCP opens with
  slow start, from RFC 5681. It starts with an initial window, 10 segments on modern Linux, per RFC 6928.
  For every segment acknowledged, it adds one segment to the congestion window, so the window doubles every
  round trip: 10, 20, 40, 80, 160. It stops doubling at the first loss, or when the window reaches the
  slow-start threshold, or when a heuristic like Linux's HyStart sees the round-trip time rising, because a
  queue is starting to build. John Nagle suggested the name in March 1987, to replace "soft-start"; the
  doubling is only slow compared with sending the entire receive window at once.
mark: [(none), ~, "slow start (RFC 5681 §3.1)", "initial window: 10 segments (RFC 6928)", "each ACKed segment adds 1: cwnd doubles every round trip, 10 → 20 → 40 → 80 → 160", ["stop at the first loss", "stop when cwnd reaches the slow-start threshold (ssthresh)", "stop when HyStart sees the round trip rising"], "each ACKed segment adds 1: cwnd doubles every round trip, 10 → 20 → 40 → 80 → 160"]
```

```mermaid
flowchart LR
  SS["slow start (RFC 5681 §3.1)"] --> I["initial window: 10 segments (RFC 6928)"]
  I --> D["each ACKed segment adds 1: cwnd doubles every round trip, 10 → 20 → 40 → 80 → 160"]
  D --> S1["stop at the first loss"]
  D --> S2["stop when cwnd reaches the slow-start threshold (ssthresh)"]
  D --> S3["stop when HyStart sees the round trip rising"]
```

The name is relative. Doubling every round trip is only slow compared with blasting the entire
receive window on packet one.

Once out of slow start, classic **Reno** enters **congestion avoidance**, governed by one rule:
**Additive Increase, Multiplicative Decrease (AIMD)**:

- **Additive increase:** for every full round trip without loss, add **1 segment** to `cwnd` (roughly
  `1 / cwnd` per ACK).
- **Multiplicative decrease:** on a loss signaled by three duplicate ACKs (repeats that ask for the
  same missing data), set `ssthresh` and `cwnd` to **half** of the current flight size (**fast
  recovery**). On a harsh retransmission timeout (RTO), cut `ssthresh` to half and reset `cwnd` all
  the way back to 1 segment, restarting slow start.

```play
zoom: next
say: >-
  Once out of slow start, classic Reno enters congestion avoidance, governed by one rule: additive increase,
  multiplicative decrease, or AIMD. Additive increase: for every full round trip without a loss, add one
  segment to the window. Multiplicative decrease: on a loss signaled by three duplicate acknowledgments, set
  the threshold and the window to half of the current flight size. That is called fast recovery. Then the
  slow climb starts again, until the next loss.
mark: [["congestion avoidance: add 1 segment per RTT", "halve cwnd (ssthresh = cwnd / 2): fast recovery"], "congestion avoidance: add 1 segment per RTT", "halve cwnd (ssthresh = cwnd / 2): fast recovery", ~, ["congestion avoidance: add 1 segment per RTT", "loss"]]
```

```mermaid
flowchart LR
  A["slow start: double every RTT"] -->|"loss, or cwnd reaches ssthresh"| C["halve cwnd (ssthresh = cwnd / 2): fast recovery"]
  C --> D["congestion avoidance: add 1 segment per RTT"]
  D -->|"loss"| C
```

```play
show: next
say: >-
  Here is one Reno sender, sender 1, in slow start with 10 segments, and no threshold yet. Ten segments go
  out, each acknowledgment adds a segment, and the window doubles every round trip: 10, 20, then 40. The
  window has reached 40 segments, still in slow start. Then, at 80 segments, the bottleneck's queue
  overflows and one segment is dropped, so three duplicate acknowledgments come back to the sender. That is
  the loss signal. Multiplicative decrease: Reno halves its window to 40, and sets the threshold to 40, so
  slow start is over. Additive increase: each loss-free round trip now adds one segment, 41, 42, 43, a slow
  climb until the next loss halves it again. That climb and drop is the sawtooth. Had the loss been found
  by the retransmission timeout instead, with no duplicate acknowledgments, Reno would set the threshold to
  half, and the window to one segment, and start slow start again.
card: [{still: 0}, 1, ~, 2, ~, 3, 4, ~, 5]
mark: [[sender 1, slow start, "10", "∞"], sender 1, [sender 1, slow start, "40", "∞"], sender 1, overflow, [sender 1, congestion avoidance, "40"], sender 1, [sender 1, congestion avoidance, "43…", "40"], [sender 1, after a timeout, "1", half]]
```

```show
title: Slow start, then add one, halve on loss
text: Step through one Reno sender's congestion window, round trip by round trip.
simplifies: One sender; several round trips are folded into some steps, and the loss is a single drop at r1.
stage:
  nodes:
    s1: {at: [40, 40], label: sender 1, kind: host}
    s2: {at: [40, 220], label: sender 2, kind: host}
    r1: {at: [260, 130], label: bottleneck}
    r2: {at: [480, 130]}
    rx: {at: [700, 130], label: receiver, kind: host}
  links: [s1-r1, s2-r1, {r1-r2: 20 Mbit/s}, r2-rx]
tables:
  "sender 1: Reno":
    columns: [sender, phase, cwnd (segments), ssthresh]
    rows:
      - [sender 1, slow start, "10", "∞"]
simulate:
  - caption: Slow start. 10 segments go out; each ACK adds a segment, so cwnd doubles every round trip, 10, 20, 40.
    send:
      - {path: [s1, r1, r2, rx], label: "10, 20, 40 segments", color: "#e8590c"}
    tables: {"sender 1: Reno": {set: [[sender 1, slow start, "40", "∞"]]}}
  - caption: At 80 segments, r1's queue overflows and one segment is dropped. Three duplicate ACKs come back.
    send:
      - {path: [s1, r1], label: "80 segments", color: "#e8590c", drop: queue full}
      - {path: [rx, r2, r1, s1], label: dup ACK ×3, color: "#c2255c", at: 0.6}
    ports: {r1:r2: {text: overflow, tone: bad}}
  - caption: Multiplicative decrease. Reno halves its window to 40 and sets ssthresh to 40. Slow start is over.
    ports: {r1:r2: null}
    tables: {"sender 1: Reno": {set: [[sender 1, congestion avoidance, "40", "40"]]}}
  - caption: Additive increase. Each loss-free round trip adds one segment, 41, 42, 43, a slow climb until the next loss halves it again. That climb and drop is the sawtooth.
    send:
      - {path: [s1, r1, r2, rx], label: "41, 42, 43…", color: "#e8590c"}
    tables: {"sender 1: Reno": {set: [[sender 1, congestion avoidance, "43…", "40"]]}}
  - caption: Had the loss been found by the RTO instead, with no duplicate ACKs, Reno would set ssthresh to half and cwnd to 1 segment, and start slow start again.
    tables: {"sender 1: Reno": {set: [[sender 1, after a timeout, "1", half]]}}
```

Plot `cwnd` over time and you get a **sawtooth**: a steady linear climb, a sudden drop to half, and
another linear climb. Halving is what makes AIMD fair. If one sender holds 80 segments and another
holds 20, adding 1 to each keeps the gap at 60. Halving drops them to 40 and 10, cutting the gap in
half to 30. Repeated cycles pull competing flows toward equal shares.

```play
show: next
say: >-
  Halving is what makes AIMD fair. Here sender 1 has 80 segments in flight, and sender 2, which started
  later, has 20. Adding one segment to each, every round trip, would keep the gap at 60 forever. Then the
  queue overflows, and both senders see a loss: halving takes 40 segments from sender 1, but only 10 from
  sender 2. So the gap drops to 30. Both climb one segment per round trip again, to 65 and 35, until the
  next loss halves them, to 32 and 17. Each cycle shrinks the gap, from 60 to 30 to 15, so the two converge
  on equal shares.
card: [{still: 0}, 1, ~, 2, ~, 3, ~]
mark: [(none), [sender 1, "80", sender 2, "20"], "60", [sender 1, sender 2], [sender 1, "40", "30", sender 2, "10"], [sender 1, "32", sender 2, "17"], [sender 1, "32", "15", sender 2, "17"]]
```

```show
title: Halving pulls two senders toward fair shares
text: Step through two Reno senders sharing r1's bottleneck.
simplifies: Both senders see a loss at the same moment, and windows are in segments.
stage:
  nodes:
    s1: {at: [40, 40], label: sender 1, kind: host}
    s2: {at: [40, 220], label: sender 2, kind: host}
    r1: {at: [260, 130], label: bottleneck}
    r2: {at: [480, 130]}
    rx: {at: [700, 130], label: receiver, kind: host}
  links: [s1-r1, s2-r1, {r1-r2: 20 Mbit/s}, r2-rx]
tables:
  "windows (segments)":
    columns: [sender, cwnd, gap]
    rows:
      - [sender 1, "80", "60"]
      - [sender 2, "20", "-"]
simulate:
  - caption: sender 1 has 80 segments in flight and sender 2, which started later, has 20. Adding one each round trip would keep the gap at 60 forever.
    send:
      - {path: [s1, r1, r2, rx], label: "80", color: "#e8590c"}
      - {path: [s2, r1, r2, rx], label: "20", color: "#1c7ed6"}
  - caption: The queue overflows and both see a loss. Halving takes 40 segments from sender 1 but only 10 from sender 2. The gap drops to 30.
    send:
      - {path: [s1, r1], label: loss, color: "#c92a2a", drop: queue full}
      - {path: [s2, r1], label: loss, color: "#c92a2a", drop: queue full}
    tables: {"windows (segments)": {set: [[sender 1, "40", "30"], [sender 2, "10", "-"]]}}
  - caption: Both climb one per round trip again, to 65 and 35, until the next loss halves them to 32 and 17. Each cycle shrinks the gap, so the two converge on equal shares.
    tables: {"windows (segments)": {set: [[sender 1, "32", "15"], [sender 2, "17", "-"]]}}
```

Reno's weakness is high-BDP paths. Its throughput is roughly proportional to
`MSS / (RTT × √loss)`. The maximum segment size (MSS) is the most data one segment carries.
Climbing back one segment per round trip after a halving is painfully slow when the
window is huge. On a 10 Gbit/s, 100 ms path (BDP ≈ 86,300 segments), halving drops `cwnd`
to 43,150 segments; adding one per 100 ms takes over **70 minutes** to recover from a single packet
loss.

```play
zoom: next
say: >-
  Reno's weakness is paths with a high bandwidth-delay product. Climbing back one segment per round trip
  after a halving is painfully slow when the window is huge. On a 10 gigabit per second, 100 millisecond
  path, the BDP is about 86,300 segments. One lost packet halves the window, to 43,150 segments. Adding one
  segment every 100 milliseconds, Reno takes over 70 minutes to recover.
mark: [(none), "adding 1 per 100 ms round trip takes over 70 minutes to recover", "10 Gbit/s, 100 ms path: BDP ≈ 86,300 segments", "one loss halves cwnd to 43,150 segments", "adding 1 per 100 ms round trip takes over 70 minutes to recover"]
```

```mermaid
flowchart LR
  A["10 Gbit/s, 100 ms path: BDP ≈ 86,300 segments"] --> B["one loss halves cwnd to 43,150 segments"]
  B --> C["adding 1 per 100 ms round trip takes over 70 minutes to recover"]
```

<details class="deeper"><summary>Going deeper: the Mathis formula, worked</summary>

Mathis, Semke, Mahdavi and Ott (1997) derived Reno's long-run rate from its sawtooth. If one packet
in every 1/p is lost, the window oscillates between W/2 and W, and averaging over a cycle gives:

**throughput ≈ (MSS ÷ RTT) × C ÷ √p**, with C = √(3/2) ≈ 1.22, where MSS is the maximum segment
size.

Worked example: MSS 1,448 bytes (11,584 bits), RTT 100 ms, loss 0.01% (p = 0.0001). MSS ÷ RTT is
115,840 bit/s; C ÷ √p is 1.22 ÷ 0.01 = 122. Throughput ≈ 14 Mbit/s, however fast the link. Double the
RTT and it halves; quadruple the loss and it halves. That is why a long path with a tiny, steady
loss rate (a dirty fiber, a flaky line card) can't be fixed by buying bandwidth, and why the
formula is the first thing to reach for when a transfer is slow "for no reason".

</details>

```quiz
question: "Why does Reno take over 70 minutes to recover from one loss on a 10 Gbit/s, 100 ms path?"
choices:
  - text: "After halving to about 43,000 segments, it adds one segment per 100 ms round trip"
    correct: true
    why: "43,000 round trips × 100 ms is over 70 minutes; additive increase is far too slow for a huge window."
  - text: "Slow start has to begin again from 10 segments"
    why: "A loss found by duplicate ACKs halves the window; only a timeout restarts slow start."
  - text: "The receiver's window is too small for 10 Gbit/s"
    why: "The example assumes enough receive window; the slow part is Reno's linear climb."
```

```quiz
question: "Two Reno senders hold 80 and 20 segments. Why does halving on loss, rather than subtracting 10 from each, make them fair?"
choices:
  - text: "Halving takes more from the bigger window, so the gap shrinks at every loss"
    correct: true
    why: "80 and 20 become 40 and 10, a gap of 30 instead of 60. Subtracting the same amount from both leaves the gap unchanged."
  - text: "Halving makes both windows equal immediately"
    why: "40 and 10 are still unequal; they converge over several cycles."
  - text: "The receiver tells the bigger sender to slow down"
    why: "Nobody tells a sender; the shrinking gap is purely a property of the multiply-and-add rule."
```

## CUBIC: grow by the clock

**CUBIC** (RFC 9438), the default on Linux, Windows and macOS, keeps loss as its signal but replaces
Reno's linear ramp with a cubic function of **elapsed time** `t` since the last loss:

- On a loss, CUBIC records the peak window (`W_max`) and cuts `cwnd` to **70%** (`β = 0.7`), a
  gentler drop than Reno's 50%.
- As time `t` passes, `cwnd` grows rapidly at first (**concave** phase) to recover quickly toward
  `W_max`.
- Near `W_max`, the curve flattens into a plateau so the sender spends most of its time right near
  the link's true capacity without overflowing the queue.
- If no loss occurs past `W_max`, the curve bends upward again (**convex** phase) to probe for newly
  available bandwidth.

```play
zoom: next
say: >-
  CUBIC, from RFC 9438, is the default on Linux, Windows and macOS. It keeps loss as its signal, but replaces
  Reno's linear ramp with a cubic function of the time since the last loss. On a loss, CUBIC records the
  peak window, called W max, and cuts the window to 70 percent. That is a gentler drop than Reno's 50
  percent. As time passes, the window grows rapidly at first, in the concave phase, to recover quickly
  toward W max. Near W max, the curve flattens into a plateau, so the sender spends most of its time right
  near the link's true capacity, without overflowing the queue. If no loss occurs past W max, the curve
  bends upward again, in the convex phase, to probe for newly available bandwidth. Reno, by contrast, climbs
  one segment per round trip, and is cut to half again at the next loss: its sawtooth.
mark: [(none), ["Linear climb: +1 seg / RTT", "Concave: fast climb to W_max, then flat plateau"], ["Packet loss at peak W_max", "CUBIC: cut cwnd to 70%"], "Reno (AIMD): cut cwnd to 50%", "Concave: fast climb to W_max, then flat plateau", ~, "Convex: curve upward to probe for more bandwidth", ["Linear climb: +1 seg / RTT", "Next loss → cut to 50% (sawtooth)"]]
```

```mermaid
flowchart LR
  L["Packet loss at peak W_max"] --> R1["Reno (AIMD): cut cwnd to 50%"]
  R1 --> R2["Linear climb: +1 seg / RTT"]
  R2 --> R3["Next loss → cut to 50% (sawtooth)"]
  L --> C1["CUBIC: cut cwnd to 70%"]
  C1 --> C2["Concave: fast climb to W_max, then flat plateau"]
  C2 --> C3["Convex: curve upward to probe for more bandwidth"]
```

```play
show: next
say: >-
  Here sender 1 runs CUBIC, with a window of 100 segments before a loss. A loss at 100 segments makes CUBIC
  record W max as 100, and cut its window to 70 percent. The window is now 70, a gentler cut than Reno's
  half. In the concave phase, growth is fast at first, a function of the time since the loss, so the window
  climbs quickly back toward 100. It has already reached 95. Then comes the plateau, as the window nears the
  old peak of 100 segments. Near W max the curve flattens, so CUBIC spends a long time just below the level
  that last caused a loss. No loss came, so in the convex phase the curve bends upward again, to probe for
  bandwidth that has freed up. The window passes the old peak, to 120, until the next loss sets a new W max.
card: [{still: 0}, 1, ~, 2, ~, 3, ~, 4, ~]
mark: [[sender 1, before the loss, "100", "-"], sender 1, [sender 1, after the cut, "70", "100"], sender 1, [sender 1, concave, "95", "100"], sender 1, [sender 1, plateau, "~100", "100"], sender 1, [sender 1, convex, "120", "100"]]
```

```show
title: CUBIC's curve after one loss
text: Step through CUBIC's window from a loss back to the old peak and beyond.
simplifies: One sender, window in segments, times rounded; the real curve is a smooth cubic of the time since the loss.
stage:
  nodes:
    s1: {at: [40, 40], label: sender 1, kind: host}
    s2: {at: [40, 220], label: sender 2, kind: host}
    r1: {at: [260, 130], label: bottleneck}
    r2: {at: [480, 130]}
    rx: {at: [700, 130], label: receiver, kind: host}
  links: [s1-r1, s2-r1, {r1-r2: 20 Mbit/s}, r2-rx]
tables:
  "sender 1: CUBIC":
    columns: [sender, phase, cwnd, W_max]
    rows:
      - [sender 1, before the loss, "100", "-"]
simulate:
  - caption: A loss at a window of 100 segments. CUBIC records W_max = 100 and cuts cwnd to 70%, to 70, a gentler cut than Reno's half.
    send:
      - {path: [s1, r1], label: loss, color: "#c92a2a", drop: queue full}
    tables: {"sender 1: CUBIC": {set: [[sender 1, after the cut, "70", "100"]]}}
  - caption: Concave phase. Growth is fast at first, a function of the time since the loss, so cwnd climbs quickly back toward 100.
    send:
      - {path: [s1, r1, r2, rx], label: "70 → 95", color: "#e8590c"}
    tables: {"sender 1: CUBIC": {set: [[sender 1, concave, "95", "100"]]}}
  - caption: Plateau. Near W_max the curve flattens, so CUBIC spends a long time just below the level that last caused a loss.
    send:
      - {path: [s1, r1, r2, rx], label: "≈ 100", color: "#2b8a3e"}
    tables: {"sender 1: CUBIC": {set: [[sender 1, plateau, "~100", "100"]]}}
  - caption: Convex phase. No loss came, so the curve bends upward again to probe for bandwidth that has freed up, until the next loss sets a new W_max.
    send:
      - {path: [s1, r1, r2, rx], label: "100 → 120", color: "#e8590c"}
    tables: {"sender 1: CUBIC": {set: [[sender 1, convex, "120", "100"]]}}
```

Because growth follows wall-clock time rather than round-trip count, a 100 ms flow recovers almost
as quickly as a 10 ms flow. On short, low-BDP paths, CUBIC deliberately mimics Reno (**TCP-friendly
region**) so it does not starve older Reno flows.

```play
zoom: next
say: >-
  Because CUBIC's growth follows wall-clock time, rather than the number of round trips, a 100 millisecond
  flow recovers almost as quickly as a 10 millisecond flow. On short paths with a low BDP, CUBIC
  deliberately mimics Reno, in what is called the TCP-friendly region, so it does not starve older Reno
  flows. Still, both Reno and CUBIC are loss-based. They only learn where the ceiling is by pushing past
  it, and overflowing the router's queue.
mark: [["growth follows wall-clock time, not round-trip count", "a 100 ms flow recovers almost as quickly as a 10 ms flow"], ["short, low-BDP paths", "CUBIC mimics Reno (TCP-friendly region), so older Reno flows don't starve"], "Reno and CUBIC are loss-based", "they learn where the ceiling is only by overflowing the router's queue"]
```

```mermaid
flowchart LR
  T["growth follows wall-clock time, not round-trip count"] --> F["a 100 ms flow recovers almost as quickly as a 10 ms flow"]
  S["short, low-BDP paths"] --> M["CUBIC mimics Reno (TCP-friendly region), so older Reno flows don't starve"]
  L["Reno and CUBIC are loss-based"] --> P["they learn where the ceiling is only by overflowing the router's queue"]
```

<details class="deeper"><summary>Going deeper: CUBIC's curve as a formula</summary>

RFC 9438 §4.2 defines the window as a function of the time t since the last reduction:

**W(t) = C × (t − K)³ + W_max**, with C = 0.4 and **K = ∛(W_max × (1 − β) ÷ C)**, β = 0.7.

K is the time the curve takes to climb back to W_max. Worked example: a loss at W_max = 100 segments
cuts the window to 70. K = ∛(100 × 0.3 ÷ 0.4) = ∛75 ≈ 4.2 seconds. For the first couple of seconds
the curve rises steeply, then flattens as t nears 4.2 s (the plateau around W_max), then rises again
past it.

Notice the RTT appears nowhere: a 10 ms flow and a 100 ms flow follow the same curve in seconds,
which is what makes CUBIC fairer between short and long paths than Reno.

CUBIC also computes what Reno would have reached in the same time (the "Reno-friendly" window,
RFC 9438 §4.3) and uses whichever is larger. On short, low-BDP paths Reno's estimate wins, so CUBIC
behaves exactly like Reno there.

</details>

CUBIC's standard explains the odd shape: the window should spend most of its time near the size
where the last loss happened, because that is where the network is judged to be best used. The
gentler cut to 70% has a price, which the authors state openly: flows take longer to settle into
equal shares ([RFC 9438 §3.4](https://www.rfc-editor.org/rfc/rfc9438.html#section-3.4)).

Still, both Reno and CUBIC are **loss-based**: they only learn where the ceiling is by pushing past
it and overflowing the router's queue.

```quiz
question: "Why does a CUBIC flow on a 100 ms path recover from a loss almost as fast as one on a 10 ms path?"
choices:
  - text: "Its growth is a function of time since the loss, not of the number of round trips"
    correct: true
    why: "Reno adds one segment per RTT, so a long path climbs ten times slower; CUBIC's curve follows the clock."
  - text: "It ignores losses on long paths"
    why: "CUBIC is loss-based on every path; it cuts to 70% on each loss."
  - text: "It cuts the window less on long paths"
    why: "The cut is always to 70%; what differs is how growth is timed."
```

## BBR: measure the pipe instead

**Bottleneck Bandwidth and Round-trip propagation time (BBR)**, designed at Google in 2016, takes a
model-based approach instead of treating packet loss as the primary signal. It continuously tracks
two quantities:

- **Bottleneck bandwidth (`BtlBw`):** the maximum delivery rate observed over a recent window of
  round trips, measured from how quickly bytes are acknowledged.
- **Minimum round-trip time (`RTprop`):** the smallest RTT observed over the last 10 seconds, which
  approximates the path's propagation delay when queues are empty.

Their product (`BtlBw × RTprop`) is the BDP. BBR **paces** packets evenly at `BtlBw` rather than
sending bursts, aiming to keep the pipe full and the bottleneck queue nearly empty.

```play
zoom: next
say: >-
  BBR, short for Bottleneck Bandwidth and Round-trip propagation time, was designed at Google in 2016.
  Instead of treating packet loss as its main signal, it builds a model of the path. It keeps measuring two
  things. The first is the bottleneck bandwidth: the highest delivery rate seen over a recent window of round
  trips, measured from how quickly bytes are acknowledged. The second is the minimum round-trip time: the
  smallest RTT seen over the last 10 seconds, which approximates the path's propagation delay when queues
  are empty. Their product is the BDP. BBR paces packets evenly at the bottleneck bandwidth, rather than
  sending bursts, aiming to keep the pipe full and the bottleneck queue nearly empty.
mark: [(none), ~, ["bottleneck bandwidth (BtlBw): the maximum delivery rate over recent round trips", "minimum RTT (RTprop): the smallest RTT in the last 10 seconds"], "bottleneck bandwidth (BtlBw): the maximum delivery rate over recent round trips", "minimum RTT (RTprop): the smallest RTT in the last 10 seconds", "BtlBw × RTprop = the BDP", "pace evenly at BtlBw: pipe full, queue nearly empty"]
```

```mermaid
flowchart LR
  B["bottleneck bandwidth (BtlBw): the maximum delivery rate over recent round trips"] --> P["BtlBw × RTprop = the BDP"]
  R["minimum RTT (RTprop): the smallest RTT in the last 10 seconds"] --> P
  P --> G["pace evenly at BtlBw: pipe full, queue nearly empty"]
```

It cycles through four states:

```play
zoom: next
say: >-
  BBR cycles through four states. Startup doubles the sending rate each round trip, with a pacing gain of
  about 2.89, until the measured delivery rate stops growing for three rounds, meaning the bottleneck is
  full. Drain then slows down, with a pacing gain of about 1 over 2.89, to empty the queue that Startup
  built. ProbeBW is the cruise: it cycles through 8 round trips of pacing gains. One round probes 25 percent
  faster, to see if more bandwidth has freed up, the next drains 25 percent slower, to clear any queue that
  probe created, and six rounds cruise at 1. If no new minimum RTT has been seen for 10 seconds, ProbeRTT
  briefly drops the window to 4 segments for 200 milliseconds, so all queues drain, and BBR can re-measure
  the true empty-queue delay.
mark: [[Startup, Drain, ProbeBW, ProbeRTT], [Startup, "delivery rate stops growing"], [Drain, "inflight <= BDP"], ProbeBW, ~, [ProbeRTT, "10 s without new min RTT", "200 ms elapsed"]]
```

```mermaid
stateDiagram-v2
  direction LR
  [*] --> Startup
  Startup --> Drain: delivery rate stops growing
  Drain --> ProbeBW: inflight <= BDP
  ProbeBW --> ProbeRTT: 10 s without new min RTT
  ProbeRTT --> ProbeBW: 200 ms elapsed
```

1. **Startup:** doubles the sending rate each round trip (pacing gain ≈ 2.89) until the measured
   delivery rate stops growing for three rounds, meaning the bottleneck is full.
2. **Drain:** slows down (pacing gain ≈ 1 / 2.89) to empty the queue that Startup built.
3. **ProbeBW (cruise):** cycles through 8 round trips of pacing gains (`1.25, 0.75, 1, 1, 1, 1, 1, 1`).
   One round probes 25% faster to see if more bandwidth has freed up; the next drains 25% slower to
   clear any queue that probe created; six rounds cruise at `1.0`.
4. **ProbeRTT:** if no new minimum RTT has been seen for 10 seconds, BBR briefly drops `cwnd` to
   4 segments for 200 ms so all queues drain and it can re-measure the true empty-queue delay.

<details class="deeper"><summary>Going deeper: how BBR measures delivery rate</summary>

Every time an ACK arrives, BBR computes a **delivery rate sample**: the bytes newly acknowledged since
a reference packet was sent, divided by the time that took. Linux records, for every packet sent, how
many bytes had been delivered at that moment and when; when that packet is acknowledged, the
difference gives the sample (the rate-sampling method of the Internet-Draft draft-cheng-iccrg-delivery-rate-estimation).

- `BtlBw` is the **maximum** of these samples over the last 10 round trips. A maximum, because
  nothing can be delivered faster than the bottleneck allows, so the highest rate seen is the best
  estimate of it.
- `RTprop` is the **minimum** RTT over the last 10 seconds. A minimum, because queues only ever add
  delay.

BBR then sets two limits: the pacing rate (gain × `BtlBw`, gain 1.25, 0.75 or 1 in ProbeBW) and a
ceiling on data in flight of `cwnd_gain × BDP` (2 × BDP in v1), which bounds the queue if the model
is wrong. In Linux, `ss -ti` prints the model directly: `bbr:(bw:…,mrtt:…,pacing_gain:…,cwnd_gain:…)`.
Mainline Linux ships BBRv1 as `bbr`; BBRv3 is available from Google's own kernel tree.

</details>

```play
show: next
say: >-
  Here is a real 13-second BBR upload from the BBR lab, read from the sender about every 10 milliseconds, on
  a 10 megabit per second, 40 millisecond path. In Startup, BBR paces at 2.89 times its bandwidth estimate,
  which ss prints as 2.88672. In under a second, the estimate reaches the link's 9.6 megabits per second, and
  the window grows from 11 to 116 segments, building a queue at the router. In Drain, the gain drops to
  0.34375, about 1 over 2.89, until what is in flight is back down to one BDP, and the router's queue is
  empty. In ProbeBW, the gain cycles 1.25, 0.75, and then 1 for about six round trips, at the measured 9.6
  megabits per second. The window stays near 78 to 82 segments. About 10 seconds after the minimum RTT was
  last measured, ProbeRTT drops the window to 4 segments, so every queue drains. The new minimum is 42.6
  milliseconds, and a quarter second later, BBR is back in ProbeBW.
card: [{still: 0}, 1, ~, 2, 3, ~, 4, ~]
mark: [(none), "2.88672", ["11 → 116", "0.12 to 0.78"], ["0.34375", "116 → 86", "0.78 to 0.87"], ["1.25, 0.75, 1, …", "0.87 to 10.0"], "78 to 82", ["4", "10.22 to 10.47"], "10.22 to 10.47"]
```

```show
title: BBR's four states
text: Step through one 13-second BBR upload, read from ss on the sender, and the state each reading shows.
simplifies: "A throwaway run of tcp-congestion-control-bbr: client2 uploads alone over the 10 Mbit/s, 40 ms path. One reading per state; the many ProbeBW cycles are folded into one column."
scene:
  type: lanes
  from: "tcp-congestion-control-bbr, ss -tni on client2 every ~10 ms during iperf3 (throwaway run, Dec 20)"
  lanes: [{gain: pacing gain}, {cwnd: cwnd (segments)}, {when: seconds in}]
  slots: [{startup: "fill the pipe (Startup)"}, {drain: "empty queue (Drain)"}, {probebw: "cruise (ProbeBW)"}, {probertt: "re-measure (ProbeRTT)"}]
simulate:
  - caption: Startup. BBR paces at 2.89 times its bandwidth estimate (ss prints 2.88672), so the rate doubles each round trip. In under a second the estimate reaches the link's 9.6 Mbit/s and cwnd 116 segments, with a queue built at r1.
    pins: {now: startup}
    mark: {gain.startup: "2.88672", cwnd.startup: "11 → 116", when.startup: "0.12 to 0.78"}
  - caption: Drain. The gain drops to 0.34375, about 1/2.89, until what is in flight is back down to one bandwidth-delay product and r1's queue is empty.
    pins: {now: drain}
    mark: {gain.drain: {text: "0.34375", tone: info}, cwnd.drain: "116 → 86", when.drain: "0.78 to 0.87"}
  - caption: ProbeBW. The gain cycles 1.25, 0.75 and then 1 for about six round trips, at the measured 9.6 Mbit/s. cwnd stays near 78 to 82 segments.
    pins: {now: probebw}
    mark: {gain.probebw: "1.25, 0.75, 1, …", cwnd.probebw: "78 to 82", when.probebw: "0.87 to 10.0"}
  - caption: ProbeRTT. About 10 seconds after the minimum RTT was last measured, cwnd drops to 4 segments so every queue drains. The new minimum is 42.6 ms, and a quarter second later BBR is back in ProbeBW.
    pins: {now: probertt}
    mark: {gain.probertt: "1", cwnd.probertt: {text: "4", tone: warn}, when.probertt: "10.22 to 10.47"}
```

The catch with the original BBR (BBRv1, the version mainline Linux ships as `bbr`) is sharing a
bottleneck with loss-based flows. BBRv1 builds its model from delivery rate and round-trip time and
does not cut its rate on each loss, so how it shares a link with Reno and CUBIC depends on buffer
depth. In a deep queue, Reno and CUBIC fill the buffer, and BBR's `cwnd_gain = 2` caps how much BBR
keeps in flight.

Newer versions add explicit reactions to loss and to Explicit Congestion Notification (ECN) marks.
The current draft, BBRv3, responds when loss in a round exceeds 2% and supports several kinds of ECN
response ([BBR draft
§3.7](https://datatracker.ietf.org/doc/html/draft-ietf-ccwg-bbr-04#section-3.7)).

```play
zoom: next
say: >-
  The catch with the original BBR, BBRv1, the version mainline Linux ships, is sharing a bottleneck with
  loss-based flows. BBRv1 largely ignores packet loss, so fairness depends on buffer depth. In a deep queue,
  Reno and CUBIC fill the buffer, and BBR's congestion window gain of 2 limits it to a modest share. In a
  shallow queue, smaller than one BDP, frequent drops crush Reno and CUBIC, while BBR cruises ahead and
  takes most of the link. Newer versions, BBRv2 and BBRv3, add explicit reactions to high loss and to
  Explicit Congestion Notification marks, to fix this.
mark: [(none), ["deep queue", "shallow queue (smaller than one BDP)"], ["deep queue", "Reno and CUBIC fill the buffer; BBR's cwnd_gain = 2 limits it to a modest share"], ["shallow queue (smaller than one BDP)", "frequent drops crush Reno and CUBIC; BBR takes most of the link"], ["BBRv2 and BBRv3", "add reactions to high loss and ECN marks"]]
```

```mermaid
flowchart LR
  D["deep queue"] --> D1["Reno and CUBIC fill the buffer; BBR's cwnd_gain = 2 limits it to a modest share"]
  S["shallow queue (smaller than one BDP)"] --> S1["frequent drops crush Reno and CUBIC; BBR takes most of the link"]
  N["BBRv2 and BBRv3"] --> N1["add reactions to high loss and ECN marks"]
```

```quiz
question: "BBR measures bottleneck bandwidth and minimum RTT. What does it do with their product?"
choices:
  - text: "Treats it as the BDP and aims to keep about that much in flight, paced at the bottleneck rate"
    correct: true
    why: "BtlBw × RTprop is the pipe's volume: enough to keep the link full without building a queue."
  - text: "Uses it as the point to halve its window"
    why: "BBRv1 doesn't halve on loss; it follows its model of the path."
  - text: "Sends it to the receiver as its receive window"
    why: "The receive window is the receiver's own; BBR is a sender-side algorithm."
```

```quiz
question: "A BBRv1 flow and a CUBIC flow share a bottleneck with a queue much smaller than one BDP. What tends to happen?"
choices:
  - text: "They share the link equally"
    why: "Their signals differ: frequent drops in a shallow queue hit CUBIC hard but barely affect BBRv1."
  - text: "BBR takes most of the link, because it largely ignores the frequent drops that crush CUBIC"
    correct: true
    why: "In shallow queues loss is frequent; CUBIC cuts on every loss while BBRv1 keeps pacing at its measured rate."
  - text: "CUBIC takes most of the link, because it fills the queue"
    why: "That is the deep-queue case, where BBR's cwnd gain caps it to a modest share."
```

**Why Google's engineers gave up on loss.** The BBR specification is polite about its predecessors:
loss-based control worked well for years because it suited the paths of its time. Then paths changed
in two directions. Fast long-haul links got switches with shallow buffers, which drop packets in
brief bursts even when the link is mostly idle. Home links got deep buffers, which loss-based
senders keep full. For scale, it says CUBIC can only sustain 10 Gbit/s over a 100 ms round trip if
there are more than 40 seconds between losses ([BBR draft
§1](https://datatracker.ietf.org/doc/html/draft-ietf-ccwg-bbr-04#section-1)).

## Routers can help: active queue management and ECN

So far, senders do all the guessing while routers blindly buffer packets until memory runs out.
Routers can cooperate in three complementary ways:

- **Active Queue Management (AQM)** drops a packet *before* the queue is full, as soon as packets
  have been waiting too long. **Controlled Delay (CoDel)** (RFC 8289) tracks each packet's **sojourn
  time**: how long it actually sat in the queue. Say the minimum sojourn time stays above **5 ms**
  (the *target*) for an entire **100 ms** (the *interval*). Then CoDel drops one packet to signal
  TCP to slow down. If the standing queue persists, it drops more often (`interval / √count`).
  Short bursts that drain in under 100 ms pass untouched.
- **Flow Queuing (FQ)** hashes each packet's 5-tuple (both addresses, both ports and the protocol)
  into its own small queue, and serves the queues in turns (Deficit Round Robin). **FQ-CoDel**
  (RFC 8290) serves new or sparse flows, such as pings, DNS lookups and voice packets, ahead of
  bulk uploads. RFC 8290 §1 describes this as reducing head-of-line blocking from bursty traffic, and §4.1 says its default flow hash needs no explicit traffic classification.
- **ECN** (RFC 3168) lets an AQM router *mark* a packet instead of dropping it. No packet is lost and
  nothing is retransmitted.
  - *The mark:* two bits in the Internet Protocol (IP) header carry the signal. `00` is `Not-ECT` (not
    ECN-Capable Transport: drop me). `10` (`ECT(0)`) and `01` (`ECT(1)`) mean ECN-capable. `11` is
    `CE`, Congestion Experienced.
  - *The way back:* when a router sets `CE`, the receiver echoes it with TCP's `ECE` (ECN-Echo) flag.
    The sender cuts `cwnd` and replies with `CWR` (Congestion Window Reduced).

```play
zoom: next
say: >-
  So far, senders do all the guessing, while routers blindly buffer packets until memory runs out. Routers
  can cooperate in three complementary ways. Active queue management drops a packet before the queue is
  full, as soon as packets have been waiting too long. Flow queuing gives each flow its own small queue,
  and serves the queues in turns. And Explicit Congestion Notification lets a router mark a packet,
  instead of dropping it.
mark: [(none), ["AQM: drop before the queue is full (CoDel)", "flow queuing: one small queue per flow (FQ-CoDel)", "ECN: mark a packet instead of dropping it"], "AQM: drop before the queue is full (CoDel)", "flow queuing: one small queue per flow (FQ-CoDel)", "ECN: mark a packet instead of dropping it"]
```

```mermaid
flowchart LR
  R["routers cooperate"] --> A["AQM: drop before the queue is full (CoDel)"]
  R --> F["flow queuing: one small queue per flow (FQ-CoDel)"]
  R --> E["ECN: mark a packet instead of dropping it"]
```

```play
show: next
say: >-
  Controlled Delay, or CoDel, from RFC 8289, tracks each packet's sojourn time: how long it actually sat in
  the queue. First, a burst arrives at the bottleneck, and drains within a few milliseconds. Packets waited,
  but not for a whole interval, so CoDel does nothing: bursts are what queues are for. Next, sender 1 keeps
  more than the BDP in flight, so a standing queue forms. Even the shortest wait in the queue now stays above
  the 5 millisecond target, here at 30 milliseconds. After a whole 100 millisecond interval above the target,
  CoDel drops one packet. That is long before the buffer is full, and sender 1 sees the loss, and cuts its
  window. If
  the queue stays, CoDel drops again, sooner each time: the interval divided by the square root of the drop
  count. Once the shortest wait falls below 5 milliseconds, it stops.
card: [{still: 0}, 1, ~, 2, ~, 3, ~, ~, 4]
mark: [[min sojourn time, "1 ms"], sender 1, [above 5 ms for, "-"], sender 1, [min sojourn time, "30 ms", above 5 ms for, "growing", standing queue], sender 1, [above 5 ms for, "100 ms → drop", sender 1], ~, [min sojourn time, "4 ms", "≈ 5 ms"]]
```

```show
title: CoDel drops on time, not on a full buffer
text: Step through a standing queue at r1 and CoDel's response.
simplifies: One queue at r1's egress onto r1–r2; the numbers are CoDel's defaults, 5 ms target and 100 ms interval.
stage:
  nodes:
    s1: {at: [40, 40], label: sender 1, kind: host}
    s2: {at: [40, 220], label: sender 2, kind: host}
    r1: {at: [260, 130], label: bottleneck}
    r2: {at: [480, 130]}
    rx: {at: [700, 130], label: receiver, kind: host}
  links: [s1-r1, s2-r1, {r1-r2: 20 Mbit/s}, r2-rx]
tables:
  "r1: CoDel":
    columns: [item, value]
    rows:
      - [min sojourn time, "1 ms"]
      - [above 5 ms for, "-"]
simulate:
  - caption: A burst arrives and drains within a few milliseconds. Packets waited, but not for a whole interval, so CoDel does nothing. Bursts are what queues are for.
    send:
      - {path: [s1, r1, r2, rx], label: burst, color: "#e8590c"}
  - caption: sender 1 keeps more than the BDP in flight, so a standing queue forms. Even the shortest wait in the queue stays above 5 ms.
    send:
      - {path: [s1, r1], label: bulk, color: "#e8590c"}
    ports: {r1:r2: {text: standing queue, tone: warn}}
    tables: {"r1: CoDel": {set: [[min sojourn time, "30 ms"], [above 5 ms for, "growing"]]}}
  - caption: After a whole 100 ms interval above target, CoDel drops one packet, long before the buffer is full. sender 1 sees the loss and cuts its window.
    send:
      - {path: [s1, r1], label: data, color: "#c92a2a", drop: CoDel drop}
    tables: {"r1: CoDel": {set: [[above 5 ms for, "100 ms → drop"]]}}
  - caption: If the queue stays, CoDel drops again sooner each time (interval ÷ √count). Once the shortest wait falls below 5 ms, it stops.
    ports: {r1:r2: {text: "≈ 5 ms", tone: ok}}
    tables: {"r1: CoDel": {set: [[min sojourn time, "4 ms"], [above 5 ms for, "-"]]}}
```

```play
show: next
say: >-
  Flow queuing hashes each packet's five-tuple, both addresses, both ports and the protocol, into its own
  small queue, and serves the queues in turns. Here, sender 1's upload has filled its own flow queue at the
  bottleneck with 200 packets. Then a ping from sender 2 hashes into a different, empty queue, and as a new,
  sparse flow, FQ-CoDel, from RFC 8290, serves it first. The ping crossed without waiting behind the 200
  bulk packets, and its reply comes back, while the upload carries on with its share of the link. So pings,
  DNS lookups and voice packets go ahead of bulk uploads, which ends head-of-line blocking without any
  manual traffic classification.
card: [{still: 0}, 1, 2, 3, ~]
mark: [(none), "bulk queue: 200", sender 2, ["new flow · first", "bulk queue: 200"], "new flow · first"]
```

```show
title: Flow queuing lets the ping skip the upload
text: Step through a ping and a bulk upload sharing r1 under FQ-CoDel.
simplifies: Two flows; FQ-CoDel really keeps 1,024 queues and serves them by deficit round robin.
stage:
  nodes:
    s1: {at: [40, 40], label: sender 1, kind: host}
    s2: {at: [40, 220], label: sender 2, kind: host}
    r1: {at: [260, 130], label: bottleneck}
    r2: {at: [480, 130]}
    rx: {at: [700, 130], label: receiver, kind: host}
  links: [s1-r1, s2-r1, {r1-r2: 20 Mbit/s}, r2-rx]
start:
  ports: {r1:r2: {text: "bulk queue: 200", tone: warn}}
simulate:
  - caption: sender 1's upload has filled its own flow queue at r1 with 200 packets.
    send:
      - {path: [s1, r1], label: bulk, color: "#e8590c"}
  - caption: sender 2's ping hashes, by its addresses and ports, into a different, empty queue. As a new, sparse flow it is served first.
    send:
      - {path: [s2, r1, r2, rx], label: ping, color: "#1c7ed6"}
    ports: {r1:s2: {text: new flow · first, tone: ok}}
  - caption: The ping crossed without waiting behind the 200 bulk packets, and the upload carries on with its share of the link. Nobody had to classify the traffic.
    send:
      - {path: [rx, r2, r1, s2], label: reply, color: "#c2255c"}
```

```play
zoom: next
say: >-
  Explicit Congestion Notification, or ECN, from RFC 3168, lets an active queue management router mark a
  packet instead of dropping it. Two bits in the IP header carry the signal. Not-ECT means the transport is
  not ECN-capable: drop me. ECT zero and ECT one both mean ECN-capable. And CE, with both bits set, means
  Congestion Experienced.
mark: [(none), ["00", "10", "01", "11"], ["00", "Not-ECT", "not ECN-capable: drop me"], ["10", "ECT(0)", "01", "ECT(1)", "ECN-capable"], ["11", "CE", "Congestion Experienced"]]
```

| ECN bits | Name | Meaning |
|---|---|---|
| `00` | `Not-ECT` | not ECN-capable: drop me |
| `10` | `ECT(0)` | ECN-capable |
| `01` | `ECT(1)` | ECN-capable |
| `11` | `CE` | Congestion Experienced |

```show
title: ECN marks instead of dropping
text: Step through one Congestion Experienced mark in a real upload, from router to sender and back.
simplifies: "A throwaway run of tcp-queues-ecn-ecn with ECN on and fq_codel on r1. The first marked packet and its echo; times are when server's and client's captures saw each packet, counted from the marked one's arrival. r2 is left out."
scene:
  type: ladder
  parties: [{client: client (sender)}, {r1: r1 (fq_codel)}, {server: server (receiver)}]
  from: "tcp-queues-ecn-ecn, tcpdump on client and server, tc on r1 (throwaway run, Dec 20)"
simulate:
  - caption: client asked for ECN in its handshake, so its data packets carry ECT(0) in the IP header, "mark me instead of dropping me".
    send: [{from: client, to: r1, label: "data, may mark (ECT(0))"}]
  - caption: r1's queue has stayed above CoDel's 5 ms target, so instead of dropping this segment it sets the IP bits to Congestion Experienced (CE). server's capture shows tos 0x3,CE.
    send:
      - from: r1
        to: server
        label: "data, marked (CE)"
        time: "0 ms"
        pdu: {proto: IPv4 + TCP data, ToS: "0x3 (CE)", Seq: "2325935032:2325936480", Len: "1448"}
        tag: [ToS]
  - caption: server echoes the mark. Its ACK for exactly that segment carries the ECN-Echo flag, which tcpdump prints as E.
    send:
      - from: server
        to: client
        label: "ACK + echo (ECE) [.E]"
        time: "+10.3 ms"
        pdu: {proto: TCP ACK, Flags: ". E (ACK, ECE)", Ack: "2325936480"}
        tag: [Flags, Ack]
  - caption: 10 µs later client has cut its window, as it would for a loss, and says so with Congestion Window Reduced on its next segment, printed W.
    send:
      - from: client
        to: server
        label: "data + slowed (CWR) [.W]"
        time: "+10.3 ms"
        pdu: {proto: TCP data, Flags: ". W (ACK, CWR)", Seq: "2325984264:2325985712"}
        tag: [Flags]
    mark: {client: {text: window cut, tone: warn}}
  - caption: Until that CWR segment arrives, server keeps setting ECE on every ACK.
    send:
      - {from: server, to: client, label: "ACK + ECE", time: "+10.9 ms"}
      - {from: server, to: client, label: "ACK + ECE", time: "+12.6 ms"}
  - caption: "Over the whole 10-second upload r1 marked 23 packets and dropped none, and iperf3 counted 0 resends: the sender slowed down without losing anything."
    mark: {r1: {text: "ecn_mark 23, dropped 0", tone: ok}, client: {text: 0 resends, tone: ok}}
```

```play
zoom: next
say: >-
  Here is one real mark, captured in the ECN lab, with F Q CoDel on the router r1. The client asked for ECN in
  its handshake, so its data packets carry ECT zero in the IP header: mark me instead of dropping me. The
  router's queue has stayed above CoDel's 5 millisecond target, so instead of dropping this segment, it sets
  the IP bits to Congestion Experienced. The server's capture shows the type of service byte as hex 3,
  Congestion Experienced. The server echoes the mark: its acknowledgment for exactly that segment carries the
  ECN-Echo flag, which tcpdump prints as E. Ten microseconds later, the client has cut its window, as it
  would for a loss, and says so with Congestion Window Reduced on its next segment, printed W. Until that
  segment arrives, the server keeps setting ECN-Echo on every acknowledgment. Over the whole 10-second
  upload, the router marked 23 packets and dropped none, and iperf3 counted zero resends. The sender slowed
  down without losing anything.
mark: [["client (sender)", "r1 (fq_codel)", "server (receiver)"], "data, may mark (ECT(0))", "data, marked (CE), tos 0x3,CE, 0 ms", ~, "ACK + echo (ECE) [.E], +10.3 ms", ["window cut", "data + slowed (CWR) [.W], +10.3 ms"], ["ACK + ECE, +10.9 ms", "ACK + ECE, +12.6 ms"], "10-second upload: r1 marked 23, dropped 0, iperf3 counted 0 resends", ~]
```

```mermaid
sequenceDiagram
  participant C as client (sender)
  participant R as r1 (fq_codel)
  participant S as server (receiver)
  C->>R: data, may mark (ECT(0))
  R->>S: data, marked (CE), tos 0x3,CE, 0 ms
  S->>C: ACK + echo (ECE) [.E], +10.3 ms
  Note over C: window cut
  C->>S: data + slowed (CWR) [.W], +10.3 ms
  S->>C: ACK + ECE, +10.9 ms
  S->>C: ACK + ECE, +12.6 ms
  Note over C,S: 10-second upload: r1 marked 23, dropped 0, iperf3 counted 0 resends
```

```quiz
question: "Why does CoDel judge a queue by how long packets wait in it, not by how many packets it holds?"
choices:
  - text: "Waiting time means the same at any link speed; a packet count does not"
    correct: true
    why: "50 packets take 60 ms to drain at 10 Mbit/s but 60 µs at 10 Gbit/s; a 5 ms target works on both without tuning."
  - text: "Counting packets is too slow for a router"
    why: "Routers count packets easily; the count just doesn't say how much delay they add."
  - text: "Packets that wait longer are more likely to be duplicates"
    why: "Waiting time says nothing about duplicates; it measures queueing delay."
```

```quiz
question: "A router marks a packet CE instead of dropping it. What does the sender do?"
choices:
  - text: "Resends the marked packet"
    why: "The marked packet was delivered; nothing is resent."
  - text: "Nothing, because no packet was lost"
    why: "The mark is a congestion signal just like a loss; ignoring it would defeat it."
  - text: "Cuts its window, as for a loss, and sets CWR, with no retransmission"
    correct: true
    why: "The receiver echoes CE with ECE; the sender reacts and confirms with CWR. Congestion is signaled without losing data."
```

**Low Latency, Low Loss and Scalable throughput (L4S)** (RFC 9330–9332) takes ECN a step further.
Senders mark their packets `ECT(1)`. A dual-queue router puts them in a separate, very shallow
queue and marks them as soon as queueing reaches about 1 ms (the example threshold in RFC 9332 Appendix B). Scalable senders (like TCP Prague) react
in proportion to each mark, rather than halving on every one.

```play
zoom: next
say: >-
  Low Latency, Low Loss and Scalable throughput, or L four S, from RFC 9330 to RFC 9332, takes ECN a step
  further. Senders mark their packets ECT one. A dual-queue router puts them in a separate, very shallow
  queue, and marks them as soon as queueing reaches about 1 millisecond. Scalable senders, like TCP Prague,
  react in proportion to each mark, rather than halving on every one.
mark: [(none), "senders mark their packets ECT(1)", ["a dual-queue router puts them in a separate, very shallow queue", "it marks them as soon as queueing reaches ~1 ms"], "scalable senders (like TCP Prague) react in proportion to each mark"]
```

```mermaid
flowchart LR
  S["senders mark their packets ECT(1)"] --> D["a dual-queue router puts them in a separate, very shallow queue"]
  D --> M["it marks them as soon as queueing reaches ~1 ms"]
  M --> P["scalable senders (like TCP Prague) react in proportion to each mark"]
```

**Why CoDel has no knobs.** An older AQM algorithm needed settings that proved hard to predict, so
it was not turned on by default. CoDel's first goal was to need no adjusting in normal use ([RFC
8289 §1](https://www.rfc-editor.org/rfc/rfc8289.html#section-1); the fold below tells the longer story).

<details class="deeper"><summary>Going deeper: why AQM took so long</summary>

The Internet Engineering Task Force (IETF) recommended AQM in 1998,
together with one algorithm for it, Random Early Detection (RED). RED works with the right settings,
but the right settings proved hard to predict, so it was not turned on by default. In 2015 the IETF
kept the advice and dropped RED from it, asking instead for algorithms that tune themselves ([RFC
7567 §1.2](https://www.rfc-editor.org/rfc/rfc7567.html#section-1.2)). CoDel's designers, Kathleen
Nichols and Van Jacobson, made that their first goal ([RFC 8289
§1](https://www.rfc-editor.org/rfc/rfc8289.html#section-1)).

</details>

## What goes wrong and how you'd see it

- **Bufferbloat:** idle pings are low (e.g. 20 ms), but the moment an upload starts, pings spike to
  hundreds of milliseconds while router drop counters stay near zero.
- **Random non-congestion loss:** a noisy link loses 1–2% of packets; Reno and CUBIC collapse to a
  fraction of link speed because they interpret every drop as congestion, while BBR holds much
  closer to line rate.
- **Shallow-buffer unfairness:** a BBRv1 flow and a Reno/CUBIC flow share a queue smaller than one
  BDP. Reno and CUBIC see frequent drops and cut their windows, while BBRv1 does not cut on each
  loss, so BBR can take a much larger share of the link than its fair half. The
  tcp-congestion-control-bbr lab measures this.

```play
zoom: next
say: >-
  Here is how these problems look when you meet them. Bufferbloat: idle pings are low, say 20 milliseconds,
  but the moment an upload starts, pings spike to hundreds of milliseconds, while router drop counters stay
  near zero. Random loss that isn't congestion: a noisy link loses 1 to 2 percent of packets. Reno and CUBIC
  collapse to a fraction of link speed, because they read every drop as congestion, while BBR holds much
  closer to line rate. Shallow-buffer unfairness: a BBRv1 flow and a Reno or CUBIC flow share a tiny queue,
  and Reno's throughput collapses, while BBR takes almost the entire link.
mark: [["bufferbloat", "random non-congestion loss", "shallow-buffer unfairness"], ["bufferbloat", "idle pings ~20 ms; once an upload starts, hundreds of ms; drop counters near zero"], ["random non-congestion loss", "a noisy link loses 1–2%"], "Reno and CUBIC collapse; BBR holds much closer to line rate", ["shallow-buffer unfairness", "BBRv1 and Reno or CUBIC share a tiny queue: Reno collapses, BBR takes almost the entire link"]]
```

```mermaid
flowchart LR
  B["bufferbloat"] --> B1["idle pings ~20 ms; once an upload starts, hundreds of ms; drop counters near zero"]
  N["random non-congestion loss"] --> N1["a noisy link loses 1–2%"]
  N1 --> N2["Reno and CUBIC collapse; BBR holds much closer to line rate"]
  U["shallow-buffer unfairness"] --> U1["BBRv1 and Reno or CUBIC share a tiny queue: Reno collapses, BBR takes almost the entire link"]
```

```play
show: next
say: >-
  Here the last hop to the receiver is a noisy radio link, which loses about 2 percent of packets at random.
  Sender 1 sends data, and one packet is lost to radio noise, even though the bottleneck's queue is empty, so
  the path is not congested. A CUBIC sender reads every loss as congestion, and cuts to 70 percent, again
  and again, so it settles at a fraction of the link. A BBRv1 sender paces at the delivery rate it
  measured, and barely reacts to random loss, so it stays near link speed.
card: [{still: 0}, 1, 2, 3]
mark: [receiver, [sender 1, "queue empty"], "CUBIC · far below link", "BBR · near link rate"]
```

```show
title: Noise loss, not congestion
text: Step through a radio link that loses 2% of packets with no queue at all.
simplifies: One sender at a time on the same path; the loss is random corruption on r2–receiver, not a full queue.
stage:
  nodes:
    s1: {at: [40, 40], label: sender 1, kind: host}
    s2: {at: [40, 220], label: sender 2, kind: host}
    r1: {at: [260, 130], label: bottleneck}
    r2: {at: [480, 130]}
    rx: {at: [700, 130], label: receiver, kind: host}
  links: [s1-r1, s2-r1, {r1-r2: 20 Mbit/s}, r2-rx]
start:
  ports: {r1:r2: {text: queue empty, tone: ok}}
simulate:
  - caption: The last hop to the receiver is noisy and loses about 2% of packets at random. r1's queue is empty; the path is not congested.
    send:
      - {path: [s1, r1, r2, rx], label: data, color: "#e8590c"}
      - {path: [s1, r1, r2, rx], label: data, color: "#e8590c", at: 0.4, drop: radio noise}
  - caption: A CUBIC sender reads every loss as congestion and cuts to 70%, again and again, so it settles at a fraction of the link.
    ports: {s1:r1: {text: CUBIC · far below link, tone: bad}}
  - caption: A BBRv1 sender paces at the delivery rate it measured and barely reacts to random loss, so it stays near link speed.
    ports: {s1:r1: {text: BBR · near link rate, tone: ok}}
```

## Seen in a running lab

In `tcp-congestion-control-slow-start`, client1 uploads for eight seconds across a 10 Mbit/s link
with 20 ms of delay each way, through a router queue that holds 100 packets. The path's BDP is
10,000,000 × 0.04 = 400,000 bits, about 50 KB or 35 segments of 1,448 bytes. The lab's `cwnd-log`
helper samples the sender's congestion window (in segments), `ssthresh` and round-trip time every
fifth of a second. At the lab's start client1 uses CUBIC (`net.ipv4.tcp_congestion_control` reads `cubic`):

```play
zoom: next
say: >-
  Here is the same story in a running lab. In the slow-start lab, client1 uploads for eight seconds across a
  10 megabit per second link, with 20 milliseconds of delay each way, through a router queue that holds 100
  packets. The path's BDP is 10,000,000 bits per second, times 0.04 seconds: 400,000 bits, about 50
  kilobytes, or 35 segments of 1,448 bytes.
mark: [(none), ["10 Mbit/s", "20 ms", "100 packets"], ["10 Mbit/s", "20 ms", "100 packets", "400,000 bits: about 50 KB, or 35 segments of 1,448 bytes"]]
```

| Link | Delay each way | Router queue | BDP (10,000,000 × 0.04) |
|---|---|---|---|
| 10 Mbit/s | 20 ms | 100 packets | 400,000 bits: about 50 KB, or 35 segments of 1,448 bytes |

```play
zoom: next
say: >-
  client1 runs an eight-second iperf3 upload with CUBIC, and the lab's logging helper samples the sender's
  congestion window, in segments, its slow-start threshold, and its round-trip time, every fifth of a
  second. The window starts at the initial 10 segments, and a fifth of a second later it is at 60: slow
  start's doubling. Then the slow-start threshold appears, at 59, with no loss yet. That is HyStart: it saw
  the round trips growing, ended slow start, and recorded the window at that moment as the threshold. From
  there the window grows more slowly, but it is already well past the 35 segments the link holds. So the
  extra packets wait in the router's queue, and the round trip climbs from about 40 milliseconds toward 140.
  At 2.1 seconds, the queue overflows and a packet is lost. CUBIC cuts the window from about 121 to 86,
  roughly 0.7 times, since Linux's CUBIC uses 717 over 1024, and sets the threshold to match.
mark: [["iperf3 -c 192.168.2.10 -t 8 -b 20M", "time  cwnd  ssthresh  rtt_ms"], ["0.2    10         -  72.441", "0.4    60        59  55.181"], "0.4    60        59  55.181", ~, ["0.6    69        59  79.355", "0.8    78        59  88.965"], ["79.355", "88.965", "138.857"], "2.1    86        86 136.032", ["1.9   121        59 138.857", "2.1    86        86 136.032"]]
```

```text
client1# iperf3 -c 192.168.2.10 -t 8 -b 20M | tail -4 &
client1# cwnd-log 8
 time  cwnd  ssthresh  rtt_ms
  0.2    10         -  72.441
  0.4    60        59  55.181
  0.6    69        59  79.355
  0.8    78        59  88.965
...
  1.9   121        59 138.857
  2.1    86        86 136.032
  2.3    89        86 104.012
```

```play
zoom: next
say: >-
  The same happens again at 4.4 seconds. iperf3 counts 9 retransmissions, and 9.43 megabits per second
  delivered. The link stayed full the whole time, and every segment beyond 35 bought only queueing delay.
mark: [["4.2   117        86 140.318", "4.4    94        82  141.08"], ["10.2 Mbits/sec    9", "9.43 Mbits/sec"], "9.43 Mbits/sec"]
```

```text
...
  4.2   117        86 140.318
  4.4    94        82  141.08
  4.6    83        82  99.015
...
  7.8   100        82 121.101
  8.0   100        82 120.976
[  5]   0.00-8.00   sec  9.75 MBytes  10.2 Mbits/sec    9             sender
[  5]   0.00-8.12   sec  9.12 MBytes  9.43 Mbits/sec                  receiver
```

The window starts at the initial 10 segments and is at 60 a fifth of a second later: slow start's
doubling. Then `ssthresh` appears at 59 with no loss yet. That is HyStart: it saw the round trips
growing and ended slow start, recording the window at that moment as `ssthresh`. From there the
window grows more slowly, but it is already well past the 35 segments the link holds, so the extra
packets wait in the router's queue and the round trip climbs from about 40 ms toward 140 ms.

At 2.1 s the queue overflows and a packet is lost: CUBIC cuts the window from about 121 to 86, roughly
0.7 times (Linux's CUBIC uses 717/1024), and sets `ssthresh` to match. The same happens again at
4.4 s. iperf3 counts 9 retransmissions (`Retr` column) and 9.43 Mbit/s delivered: the link stayed
full the whole time, and every segment beyond 35 bought only queueing delay.

```show
title: The trace from tcp-congestion-control-slow-start
text: Step through the cwnd-log trace above, phase by phase.
simplifies: Eight rows of the 40-row trace, and iperf3's two summary lines.
scene: {type: terminal, host: client1, prompt: "client1#", from: "tcp-congestion-control-slow-start, cwnd-log and iperf3 on client1 (README output)"}
simulate:
  - caption: The window starts at the initial 10 segments, and a fifth of a second later it is 60. That is slow start's doubling.
    run:
      cmd: cwnd-log 8
      out: |2
         time  cwnd  ssthresh  rtt_ms
          0.2    10         -  72.441
          0.4    60        59  55.181
      hl: {"10         -": info, "60": warn}
  - caption: ssthresh is 59 with no loss yet. HyStart saw the round trips grow and ended slow start, keeping that window as ssthresh.
    run: {hl: {"59": ok}}
  - caption: Past the 35 segments the link holds, the extra packets wait in r1's queue, and the round trip climbs toward 140 ms.
    run:
      out: |2
          0.8    78        59  88.965
        ...
          1.9   121        59 138.857
      hl: {"138.857": warn, "121": warn}
  - caption: At 2.1 s the queue overflows and a packet is lost. CUBIC cuts the window from 121 to 86, about 0.7 times, and sets ssthresh to match.
    run:
      out: "  2.1    86        86 136.032"
      hl: {"86        86": bad}
  - caption: Nine resends in all, and 9.43 Mbit/s delivered. The link stayed full; every segment beyond 35 bought only queueing delay.
    run:
      out: |
        [  5]   0.00-8.00   sec  9.75 MBytes  10.2 Mbits/sec    9             sender
        [  5]   0.00-8.12   sec  9.12 MBytes  9.43 Mbits/sec                  receiver
      hl: {"9.43 Mbits/sec": ok, "    9 ": warn}
```

## Summary

- Congestion collapse happens when senders keep resending into full queues. The links stay busy, but
  they carry copies, and almost nothing useful arrives. The cure is that each sender keeps a
  congestion window and treats loss as a sign to slow down.
- The bandwidth-delay product is the amount of data a path holds. Less in flight leaves the link
  idle; more only adds waiting time in a queue.
- A round trip is made of propagation, serialization, processing and queueing delay. Only queueing
  delay changes with load.
- Slow start doubles the window each round trip. Reno then adds one segment per round trip and
  halves the window on a loss, which pulls competing senders toward equal shares.
- CUBIC cuts to 70% on a loss and grows by the time since that loss, so a long path recovers almost
  as quickly as a short one. Like Reno, it finds the limit only by overflowing a queue.
- BBR measures the bottleneck's rate and the smallest round trip, and paces its data to match their
  product. How the original version shares a link with Reno or CUBIC depends on the depth of the
  queue.
- Routers can help in three ways: drop early when packets wait too long, give each flow its own
  queue, or mark packets instead of dropping them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Congestion collapse | Busy links that carry mostly copies of packets, while almost nothing useful is delivered | A road with no traffic lights |
| Congestion window (cwnd) | The sender's own limit on data in flight, cut when loss signals congestion | A road with no traffic lights |
| Bandwidth-delay product (BDP) | The bottleneck rate times the base round-trip time: the data needed in flight to fill the path | How much a path holds: the bandwidth-delay product |
| Queueing delay | The time a packet waits behind others in a router's buffer | Where delay comes from |
| Standing queue | A queue that never empties, so every packet waits for the whole backlog | Where delay comes from |
| Bufferbloat | An oversized buffer that holds hundreds of milliseconds or seconds of standing backlog | Where delay comes from |
| Slow-start threshold (ssthresh) | The window size at which doubling stops | Slow start and Reno: add a little, halve on loss |
| AIMD | Additive increase, multiplicative decrease: add one segment per round trip, halve on a loss | Slow start and Reno: add a little, halve on loss |
| CUBIC | A loss-based algorithm whose window follows a cubic curve of the time since the last loss | CUBIC: grow by the clock |
| BBR | An algorithm that paces by the measured bottleneck rate and minimum round trip, not by loss | BBR: measure the pipe instead |
| Active Queue Management (AQM) | Dropping or marking a packet before the queue is full | Routers can help: active queue management and ECN |
| Explicit Congestion Notification (ECN) | Marking a packet to signal congestion instead of dropping it | Routers can help: active queue management and ECN |

## Check your understanding

1. A backup runs over a 100 Mbit/s path with a 40 ms round trip. How much must be in flight to
   fill it?

   <details class="deeper"><summary>Answer</summary>

   100,000,000 × 0.04 = 4,000,000 bits, or 500 KB (about 345 segments of 1,448 bytes). A window
   smaller than that can't fill the path, whatever the link speed.

   </details>

2. During an upload, a ping across the same link goes from 20 ms to 400 ms. Which part of the round
   trip grew?

   <details class="deeper"><summary>Answer</summary>

   Queueing delay. Propagation, serialization and processing don't change with load. The upload is
   keeping a bloated queue full, and every ping waits behind it.

   </details>

3. Why does halving the window on loss make two senders converge on fair shares, while subtracting
   a fixed amount wouldn't?

   <details class="deeper"><summary>Answer</summary>

   Halving takes more from the bigger window than from the smaller one, so the gap shrinks at every
   loss. Subtracting the same amount from both, like adding the same amount to both, leaves the gap
   unchanged.

   </details>

4. A link loses packets now and then to radio noise, not congestion. Which kind of algorithm suffers
   more, loss-based or one like BBR?

   <details class="deeper"><summary>Answer</summary>

   Loss-based. Reno and CUBIC read every loss as congestion and cut their window. BBRv1 paces at
   the delivery rate it measured, so random loss costs it far less.

   </details>

5. Why does CoDel measure how long packets wait in the queue (sojourn time) instead of counting how
   many packets are in it?

   <details class="deeper"><summary>Answer</summary>

   Packet count depends on link speed: 50 packets take 60 ms to drain at 10 Mbit/s, but only 60 µs
   at 10 Gbit/s. Sojourn time (5 ms target, 100 ms interval) works automatically at any link speed
   without manual tuning.

   </details>

## Where you'll see this

- `tcp-congestion-control-slow-start`: the congestion window doubling, HyStart, and a bigger initial window.
- `tcp-congestion-control-aimd`: Reno's sawtooth, and Reno sharing with CUBIC.
- `tcp-congestion-control-bbr`: BBR's measurements, and BBR against Reno in deep and shallow queues.
- `tcp-queues-ecn-bufferbloat`: a full queue turned into delay for everyone.
- `tcp-queues-ecn-fq-codel`: active queue management and flow queuing on a router.
- `tcp-queues-ecn-ecn`: ECN marking instead of dropping, and L4S in outline.

## Reference

- [Linux net/ipv4/tcp_cubic.c](https://github.com/torvalds/linux/blob/master/net/ipv4/tcp_cubic.c): `beta = 717` (717/1024 ≈ 0.7) and HyStart setting `snd_ssthresh` to the current window when it exits slow start (Seen in a running lab)
- Van Jacobson, ["Congestion Avoidance and Control"](https://ee.lbl.gov/papers/congavoid.pdf), SIGCOMM 1988: the October 1986 collapse (32 kbit/s to 40 bit/s), conservation of packets and self-clocking
- Appenzeller, Keslassy and McKeown, ["Sizing Router Buffers"](https://dl.acm.org/doi/10.1145/1015467.1015499), SIGCOMM 2004: BDP ÷ √N for N long-lived flows
- Mathis, Semke, Mahdavi and Ott, ["The Macroscopic Behavior of the TCP Congestion Avoidance Algorithm"](https://dl.acm.org/doi/10.1145/263932.264023), ACM CCR, 1997: throughput ≈ (MSS ÷ RTT) × C ÷ √p
- [RFC 5681 §3.1](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.1): slow start, congestion avoidance, `ssthresh`, fast recovery and the RTO restart
- [RFC 6928](https://www.rfc-editor.org/rfc/rfc6928.html): the 10-segment initial window
- [RFC 9438 §4.2–4.3](https://www.rfc-editor.org/rfc/rfc9438.html#section-4.2): CUBIC's window function, C = 0.4, β = 0.7, and the Reno-friendly region
- [draft-cheng-iccrg-delivery-rate-estimation](https://datatracker.ietf.org/doc/draft-cheng-iccrg-delivery-rate-estimation/): delivery rate samples
- Cardwell et al., ["BBR: Congestion-Based Congestion Control"](https://queue.acm.org/detail.cfm?id=3022184), ACM Queue, 2016: BtlBw and RTprop
- [Linux `tcp_bbr.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_bbr.c?h=v6.8): 10-round bandwidth window, 10 s min-RTT window, ProbeBW gains 5/4 and 3/4, `cwnd_gain` 2
- [google/bbr](https://github.com/google/bbr): Google's tree carrying BBRv3
- [RFC 8289](https://www.rfc-editor.org/rfc/rfc8289.html): CoDel, sojourn time, the 5 ms target and 100 ms interval
- [RFC 8290 §1.3, §4.1](https://www.rfc-editor.org/rfc/rfc8290.html#section-4.1): FQ-CoDel hashes the 5-tuple into flow queues
- [RFC 7567](https://www.rfc-editor.org/rfc/rfc7567.html): IETF recommendations on active queue management; §1.2: RED not on by default, self-tuning AQM asked for (Going deeper: why AQM took so long)
- [RFC 3168 §5–6](https://www.rfc-editor.org/rfc/rfc3168.html#section-5): the ECN codepoints in the IP header and TCP's ECE and CWR flags
- [RFC 9330](https://www.rfc-editor.org/rfc/rfc9330.html): the L4S architecture (with RFC 9331 for `ECT(1)` and RFC 9332 for the dual queue)
- J. Nagle, ["Congestion Control in IP/TCP Internetworks" (RFC 896)](https://www.rfc-editor.org/rfc/rfc896.html), January 1984: congestion collapse named, reproduced and found stable; why more gateway memory doesn't help (Introduction)
- [RFC 9438 §3](https://www.rfc-editor.org/rfc/rfc9438.html#section-3): CUBIC's design principles, the plateau and the 0.7 decrease factor
- [RFC 8290 §1, §4.1](https://www.rfc-editor.org/rfc/rfc8290.html#section-1): head-of-line blocking from bursty traffic; the default flow hash needs no explicit classification
- [RFC 9332 Appendix B](https://www.rfc-editor.org/rfc/rfc9332.html#appendix-B): the 1 ms queue-delay threshold of the example native L4S AQM
- [draft-ietf-ccwg-bbr-04 §3.7](https://datatracker.ietf.org/doc/html/draft-ietf-ccwg-bbr-04#section-3.7): BBRv3's ECN options; the 2% loss threshold is BBR.LossThresh
- [draft-ietf-ccwg-bbr-04 §1](https://datatracker.ietf.org/doc/html/draft-ietf-ccwg-bbr-04#section-1): why loss-based control struggles with shallow and deep buffers
