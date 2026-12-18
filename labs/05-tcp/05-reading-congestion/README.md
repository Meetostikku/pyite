# Congestion, queues and delay

The flow-control labs showed a receiver protecting itself with its receive window. This lesson is
about the part of the path nobody owns on the sender's behalf: the routers in between, and their
queues. It is the background for the congestion-control and queue labs that follow. You'll see why
senders must slow down, how much data a path holds and where delay comes from. Then come three
congestion-control algorithms that decide how fast to go, and the ways routers can signal congestion
before queues bloat.

## A road with no traffic lights

Picture a motorway where every driver decides alone how fast to join, and no one can see the
traffic ahead. When a junction backs up, cars queue. If drivers react to the queue by sending *more*
cars because their first ones "didn't arrive", the jam only gets worse.

That is what happened to the early Internet in October 1986. The Transmission Control Protocol (TCP)
then resent lost packets as fast as it could, and nothing told senders to slow down. Queues filled,
packets were dropped, and the retransmissions filled the queues again. Between Lawrence Berkeley
Laboratory and the University of California, Berkeley, 400 yards apart, throughput fell from
32 kbit/s to 40 bit/s, nearly a thousand times less. The links were busy the whole time, carrying
copies of packets that would be dropped anyway. That is **congestion collapse**.

```mermaid
flowchart TD
  A["a router's queue fills"] --> B["packets are dropped"]
  B --> C["senders resend, at full speed"]
  C --> A
  C --> D["links busy with copies,<br/>almost nothing delivered"]
```

```show
title: Congestion collapse in four steps
text: Step through two senders that resend at full speed into a full queue.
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
  - caption: 1986 TCP had no congestion window. sender 2's timer fires and it resends at full speed, adding more packets to the same full queue.
    send:
      - {path: [s2, r1], label: resend, color: "#c92a2a", drop: queue full}
      - {path: [s1, r1], label: resend, color: "#c92a2a", drop: queue full, at: 0.3}
  - caption: Copies of the same packets now fill the queue. The r1–r2 link is busy all the time, but much of what crosses it is duplicates or gets dropped further on.
    send:
      - {path: [s1, r1, r2, rx], label: duplicate copy, color: "#868e96"}
  - caption: Goodput, the useful data that reaches the receiver, collapses, 32 kbit/s down to 40 bit/s in 1986. The fix was for each sender to treat loss as a sign to slow down.
    ports: {rx:r2: {text: goodput ≈ 0, tone: bad}}
```

The fix, from Van Jacobson and Michael Karels in 1988, still governs the Internet: **each sender
keeps a congestion window (cwnd), treats loss as a sign of congestion, and slows down**. Nobody in
the core enforces it. It works because nearly every TCP implementation plays by the same cooperative
rule.

<details class="deeper"><summary>Going deeper: the acknowledgement (ACK) clock, the other half of Jacobson's fix</summary>

Jacobson's paper rests on a principle he called **conservation of packets**: once a connection is
running at full speed, a new packet should enter the network only when an old one has left it. The
signal that one has left is its acknowledgement.

That gives TCP a free clock. Packets leave the bottleneck link spaced by its serialisation time,
1.2 ms apart for 1,500-byte packets at 10 Mbit/s. The receiver acknowledges them as they arrive, so
the ACKs come back with the same 1.2 ms spacing. If the sender transmits one new packet per ACK, it
automatically sends at the bottleneck's rate, without ever measuring it. This **self-clocking** is
why a steady TCP flow doesn't need a timer per packet, and why things go wrong when ACKs are bunched
up by Wi-Fi or by an ACK-thinning middlebox: the clock ticks in bursts, so the sender bursts too.
Pacing, used by the model-based algorithm later in this lesson and by Linux's `fq` scheduler,
replaces the ACK clock with a real one.

</details>

```quiz
question: "In 1986 the links between Berkeley sites were busy all the time, yet almost nothing got through. Why?"
choices:
  - text: "The links were carrying copies of packets that would be dropped anyway, because senders resent at full speed into full queues"
    correct: true
    why: "That loop of full queue, drop and immediate resend is congestion collapse: busy links, almost no useful delivery."
  - text: "The links had failed and were only carrying errors"
    why: "The links worked; they were full of retransmissions, not errors."
  - text: "Receivers were advertising zero windows"
    why: "Receive windows protect receivers; the problem was in the routers' queues, which nothing protected."
```

## How much a path holds: the bandwidth-delay product

Before asking how fast to send, ask how much data has to be "on the road" to keep a path busy. That
is the **bandwidth-delay product (BDP)**: the bottleneck link rate multiplied by the base round-trip
time (RTT).

Take a 20 Mbit/s path with a 50 ms round trip: 20,000,000 bits per second × 0.05 s = 1,000,000 bits,
or 125 kilobytes (KB). A sender must have 125 KB sent and not yet acknowledged to fill that path.
With less, it sends what it may, then waits for acknowledgements (ACKs) while the bottleneck link
sits idle.

It is a pipe of water: the BDP is the volume of the pipe. A tap that pours in less than that, then
waits for the first drop to come out of the far end before pouring again, leaves the pipe mostly
empty.

```mermaid
flowchart TD
  B["Bottleneck bandwidth<br/>(pipe width, e.g. 20 Mbit/s)"] --> P["BDP = 125 KB in flight<br/>(pipe full, 0 ms queue)"]
  R["Propagation RTT<br/>(pipe length, e.g. 50 ms)"] --> P
  P --> E{"Bytes in flight?"}
  E -- "< BDP" --> U["Pipe partly empty<br/>(link sits idle)"]
  E -- "> BDP" --> Q["Excess spills into router queue<br/>(adds queueing delay)"]
```

| Path | Rate | Round trip | BDP | Segments (1,448 B) |
|---|---|---|---|---|
| a home link to a nearby server | 50 Mbit/s | 10 ms | 62.5 KB | ~43 |
| an office link across a country | 20 Mbit/s | 50 ms | 125 KB | ~86 |
| a data centre link across an ocean | 10 Gbit/s | 100 ms | 125 megabytes (MB) | ~86,300 |

The last row is why window scaling and large socket buffers matter: an unscaled 64 KB window holds
about 45 segments (65,535 / 1,448), leaving a 10 Gbit/s transoceanic link 99.95% empty.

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

- **Propagation delay:** the time for the physical signal to travel. Light in silica fibre covers
  about 200 km per millisecond, so London to New York (~5,570 km) is about 28 ms each way, whatever
  hardware you buy.
- **Serialisation delay:** the time to clock a packet's bits onto the wire. A 1,500-byte packet
  (12,000 bits) takes 1.2 ms at 10 Mbit/s, but only 1.2 microseconds at 10 Gbit/s.
- **Processing delay:** routers and hosts inspecting headers and looking up routes. Usually tens of
  microseconds.
- **Queueing delay:** the time a packet waits behind other packets in a router's egress buffer. This
  is the only part that changes with load, and it can swing from 0 ms to several seconds.

```mermaid
flowchart TD
  P["propagation:<br/>fixed by distance"] --> T["one round trip"]
  S["serialisation:<br/>fixed by link speed"] --> T
  X["processing:<br/>small"] --> T
  Q["queueing:<br/>grows with load"] --> T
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
      - [serialisation + processing, "~1", "~1"]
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
    why: "Propagation is set by distance and the speed of light in fibre; load doesn't change it."
  - text: "Serialisation delay"
    why: "Serialisation is set by packet size and link speed, both fixed."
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

<details class="deeper"><summary>Going deeper: turning a buffer size into a delay</summary>

A queue's delay is its size divided by the rate it drains at. That is all the arithmetic you need to
spot bufferbloat:

| Buffer | Link rate | Delay when full |
|---|---|---|
| 1 MB | 1 Gbit/s | 8 ms |
| 1 MB | 10 Mbit/s | 800 ms |
| 256 KB | 1 Mbit/s (a slow uplink) | about 2 s |

The same buffer that is harmless on a fast port adds most of a second on a slow one. Vendors sized
buffers in bytes or packets for the fastest rate a box might run at, and home routers often ran them
at a few megabits. The classic rule of thumb, one BDP of buffer per port, was shown by Appenzeller,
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

"Slow start" is a 1988 joke: exponential doubling is only slow compared with blasting the entire
receive window on packet one.

Once out of slow start, classic **Reno** enters **congestion avoidance**, governed by one rule:
**Additive Increase, Multiplicative Decrease (AIMD)**:

- **Additive increase:** for every full round trip without loss, add **1 segment** to `cwnd` (roughly
  `1 / cwnd` per ACK).
- **Multiplicative decrease:** on a loss signalled by three duplicate ACKs, set `ssthresh` and `cwnd`
  to **half** of the current flight size (**fast recovery**). On a harsh retransmission timeout
  (RTO), cut `ssthresh` to half and reset `cwnd` all the way back to 1 segment, restarting slow
  start.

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
    columns: [phase, cwnd (segments), ssthresh]
    rows:
      - [slow start, "10", "∞"]
simulate:
  - caption: Slow start. 10 segments go out; each ACK adds a segment, so cwnd doubles every round trip, 10, 20, 40.
    send:
      - {path: [s1, r1, r2, rx], label: "10, 20, 40 segments", color: "#e8590c"}
    tables: {"sender 1: Reno": {set: [[slow start, "40", "∞"]]}}
  - caption: At 80 segments, r1's queue overflows and one segment is dropped. Three duplicate ACKs come back.
    send:
      - {path: [s1, r1], label: "80 segments", color: "#e8590c", drop: queue full}
      - {path: [rx, r2, r1, s1], label: dup ACK ×3, color: "#c2255c", at: 0.6}
    ports: {r1:r2: {text: overflow, tone: bad}}
  - caption: Multiplicative decrease. Reno halves its window to 40 and sets ssthresh to 40. Slow start is over.
    ports: {r1:r2: null}
    tables: {"sender 1: Reno": {set: [[congestion avoidance, "40", "40"]]}}
  - caption: Additive increase. Each loss-free round trip adds one segment, 41, 42, 43, a slow climb until the next loss halves it again. That climb and drop is the sawtooth.
    send:
      - {path: [s1, r1, r2, rx], label: "41, 42, 43…", color: "#e8590c"}
    tables: {"sender 1: Reno": {set: [[congestion avoidance, "43…", "40"]]}}
  - caption: Had the loss been found by the RTO instead, with no duplicate ACKs, Reno would set ssthresh to half and cwnd to 1 segment, and start slow start again.
```

Plot `cwnd` over time and you get a **sawtooth**: a steady linear climb, a sudden drop to half, and
another linear climb. Halving is what makes AIMD fair. If one sender holds 80 segments and another
holds 20, adding 1 to each keeps the gap at 60. Halving drops them to 40 and 10, cutting the gap in
half to 30. Repeated cycles pull competing flows toward equal shares.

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

```mermaid
flowchart TD
  A["slow start:<br/>double every RTT"] --> B{"loss or<br/>cwnd >= ssthresh?"}
  B -->|no| A
  B -->|yes| C["halve cwnd (ssthresh = cwnd / 2)"]
  C --> D["congestion avoidance:<br/>add 1 segment per RTT"]
  D --> E{"loss?"}
  E -->|no| D
  E -->|yes| C
```

Reno's weakness is high-BDP paths. Its throughput is roughly proportional to
`MSS / (RTT × √loss)`. The maximum segment size (MSS) is the most data one segment carries.
Climbing back one segment per round trip after a halving is painfully slow when the
window is huge. On a 10 Gbit/s, 100 ms path (BDP ≈ 86,300 segments), halving drops `cwnd`
to 43,150 segments; adding one per 100 ms takes over **70 minutes** to recover from a single packet
loss.

<details class="deeper"><summary>Going deeper: the Mathis formula, worked</summary>

Mathis, Semke, Mahdavi and Ott (1997) derived Reno's long-run rate from its sawtooth. If one packet
in every 1/p is lost, the window oscillates between W/2 and W, and averaging over a cycle gives:

**throughput ≈ (MSS ÷ RTT) × C ÷ √p**, with C = √(3/2) ≈ 1.22, where MSS is the maximum segment
size.

Worked example: MSS 1,448 bytes (11,584 bits), RTT 100 ms, loss 0.01% (p = 0.0001). MSS ÷ RTT is
115,840 bit/s; C ÷ √p is 1.22 ÷ 0.01 = 122. Throughput ≈ 14 Mbit/s, however fast the link. Double the
RTT and it halves; quadruple the loss and it halves. That is why a long path with a tiny, steady
loss rate (a dirty fibre, a flaky line card) can't be fixed by buying bandwidth, and why the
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

```mermaid
flowchart TD
  L["Packet loss at peak W_max"] --> R1["Reno (AIMD): cut cwnd to 50%"]
  R1 --> R2["Linear climb: +1 seg / RTT"]
  R2 --> R3["Next loss → cut to 50%<br/>(sawtooth)"]
  L --> C1["CUBIC: cut cwnd to 70%"]
  C1 --> C2["Concave: fast climb to W_max,<br/>then flat plateau"]
  C2 --> C3["Convex: curve upward to probe<br/>for more bandwidth"]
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
    columns: [phase, cwnd, W_max]
    rows:
      - [before the loss, "100", "-"]
simulate:
  - caption: A loss at a window of 100 segments. CUBIC records W_max = 100 and cuts cwnd to 70%, to 70, a gentler cut than Reno's half.
    send:
      - {path: [s1, r1], label: loss, color: "#c92a2a", drop: queue full}
    tables: {"sender 1: CUBIC": {set: [[after the cut, "70", "100"]]}}
  - caption: Concave phase. Growth is fast at first, a function of the time since the loss, so cwnd climbs quickly back toward 100.
    send:
      - {path: [s1, r1, r2, rx], label: "70 → 95", color: "#e8590c"}
    tables: {"sender 1: CUBIC": {set: [[concave, "95", "100"]]}}
  - caption: Plateau. Near W_max the curve flattens, so CUBIC spends a long time just below the level that last caused a loss.
    send:
      - {path: [s1, r1, r2, rx], label: "≈ 100", color: "#2b8a3e"}
    tables: {"sender 1: CUBIC": {set: [[plateau, "~100", "100"]]}}
  - caption: Convex phase. No loss came, so the curve bends upward again to probe for bandwidth that has freed up, until the next loss sets a new W_max.
    send:
      - {path: [s1, r1, r2, rx], label: "100 → 120", color: "#e8590c"}
    tables: {"sender 1: CUBIC": {set: [[convex, "120", "100"]]}}
```

Because growth follows wall-clock time rather than round-trip count, a 100 ms flow recovers almost
as quickly as a 10 ms flow. On short, low-BDP paths, CUBIC deliberately mimics Reno (**TCP-friendly
region**) so it does not starve older Reno flows.

<details class="deeper"><summary>Going deeper: CUBIC's curve as a formula</summary>

RFC 9438 §4.2 defines the window as a function of the time t since the last reduction:

**W(t) = C × (t − K)³ + W_max**, with C = 0.4 and **K = ∛(W_max × (1 − β) ÷ C)**, β = 0.7.

K is the time the curve takes to climb back to W_max. Worked example: a loss at W_max = 100
segments cuts the window to 70. K = ∛(100 × 0.3 ÷ 0.4) = ∛75 ≈ 4.2 seconds. For the first couple of
seconds the curve rises steeply, then flattens as t nears 4.2 s (the plateau around W_max), then
rises again past it. Notice the RTT appears nowhere: a 10 ms flow and a 100 ms flow follow the same
curve in seconds, which is what makes CUBIC fairer between short and long paths than Reno.

CUBIC also computes what Reno would have reached in the same time (the "Reno-friendly" window,
RFC 9438 §4.3) and uses whichever is larger. On short, low-BDP paths Reno's estimate wins, so CUBIC
behaves exactly like Reno there.

</details>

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
sending bursts, aiming to keep the pipe full and the bottleneck queue nearly empty. It cycles
through four states:

```mermaid
stateDiagram-v2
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

```show
title: BBR's four states
text: Step through BBR finding the pipe, draining its queue, cruising and re-measuring.
simplifies: One sender; each state is one step, and the real Startup and ProbeBW last several round trips.
stage:
  nodes:
    s1: {at: [40, 40], label: sender 1, kind: host}
    s2: {at: [40, 220], label: sender 2, kind: host}
    r1: {at: [260, 130], label: bottleneck}
    r2: {at: [480, 130]}
    rx: {at: [700, 130], label: receiver, kind: host}
  links: [s1-r1, s2-r1, {r1-r2: 20 Mbit/s}, r2-rx]
tables:
  "sender 1: BBR model":
    columns: [state, BtlBw, RTprop, pacing gain]
    rows:
      - [Startup, measuring, measuring, "2.89"]
simulate:
  - caption: Startup. BBR doubles its rate each round trip and watches the delivery rate. When three rounds bring no growth, the bottleneck is full; it has also built a queue at r1.
    send:
      - {path: [s1, r1, r2, rx], label: "rate ×2 per RTT", color: "#e8590c"}
    ports: {r1:r2: {text: queue built, tone: warn}}
    tables: {"sender 1: BBR model": {set: [[Startup, "20 Mbit/s", "50 ms", "2.89"]]}}
  - caption: Drain. It paces below the measured rate, gain 1/2.89, until what is in flight is back down to one BDP and the queue at r1 has emptied.
    send:
      - {path: [s1, r1, r2, rx], label: slower, color: "#1c7ed6"}
    ports: {r1:r2: {text: empty, tone: ok}}
    tables: {"sender 1: BBR model": {set: [[Drain, "20 Mbit/s", "50 ms", "0.35"]]}}
  - caption: ProbeBW. It paces evenly at the measured 20 Mbit/s, with one round 25% faster to look for spare bandwidth and the next 25% slower to clear what that probe queued.
    send:
      - {path: [s1, r1, r2, rx], label: "paced 1.25, 0.75, 1…", color: "#2b8a3e"}
    tables: {"sender 1: BBR model": {set: [[ProbeBW, "20 Mbit/s", "50 ms", "1.25 / 0.75 / 1"]]}}
  - caption: ProbeRTT. No lower RTT has been seen for 10 seconds, so BBR drops to 4 segments for 200 ms, letting every queue drain so it can re-measure the empty-path delay. Then it returns to ProbeBW.
    send:
      - {path: [s1, r1, r2, rx], label: 4 segments, color: "#1c7ed6"}
    tables: {"sender 1: BBR model": {set: [[ProbeRTT, "20 Mbit/s", "50 ms (re-checked)", "cwnd 4"]]}}
```

The catch with the original BBR (BBRv1, the version mainline Linux ships as `bbr`) is sharing a
bottleneck with loss-based flows. BBRv1 largely ignores packet loss, so fairness depends on buffer
depth. In a deep queue, Reno and CUBIC fill the buffer, and BBR's `cwnd_gain = 2` limits it to a
modest share. In a shallow queue (smaller than one BDP), frequent drops crush Reno and CUBIC, while
BBR cruises ahead and takes most of the link. Newer versions (BBRv2 and BBRv3) add explicit reactions to high loss and
Explicit Congestion Notification (ECN) marks to fix this.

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

## Routers can help: active queue management and ECN

So far, senders do all the guessing while routers blindly buffer packets until memory runs out.
Routers can co-operate in three complementary ways:

- **Active Queue Management (AQM)** drops a packet *before* the queue is full, as soon as packets
  have been waiting too long. **Controlled Delay (CoDel)** (RFC 8289) tracks each packet's **sojourn
  time**: how long it actually sat in the queue. Say the minimum sojourn time stays above **5 ms**
  (the *target*) for an entire **100 ms** (the *interval*). Then CoDel drops one packet to signal
  TCP to slow down. If the standing queue persists, it drops more often (`interval / √count`).
  Short bursts that drain in under 100 ms pass untouched.
- **Flow Queuing (FQ)** hashes each packet's 5-tuple (both addresses, both ports and the protocol)
  into its own small queue, and serves the queues in turns (Deficit Round Robin). **FQ-CoDel**
  (RFC 8290) serves new or sparse flows, such as pings, DNS lookups and voice packets, ahead of
  bulk uploads. That ends head-of-line blocking without any manual traffic classification.
- **ECN** (RFC 3168) lets an AQM router *mark* a packet instead of dropping it. Two bits in the
  Internet Protocol (IP) header carry the signal. `00` is `Not-ECT` (not ECN-Capable Transport:
  drop me). `10` (`ECT(0)`) and `01` (`ECT(1)`) mean ECN-capable. `11` is `CE`, Congestion
  Experienced. When a router sets `CE`, the receiver echoes it back with TCP's `ECE` (ECN-Echo)
  flag. The sender cuts `cwnd` and replies with `CWR` (Congestion Window Reduced). No packet is
  lost and nothing is retransmitted.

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

```show
title: ECN marks instead of dropping
text: Step through one Congestion Experienced mark, from router to sender and back.
simplifies: One marked packet and its echo; a real flow sees ECE on every ACK until the sender answers with CWR.
stage:
  nodes:
    s1: {at: [40, 40], label: sender 1, kind: host}
    s2: {at: [40, 220], label: sender 2, kind: host}
    r1: {at: [260, 130], label: bottleneck}
    r2: {at: [480, 130]}
    rx: {at: [700, 130], label: receiver, kind: host}
  links: [s1-r1, s2-r1, {r1-r2: 20 Mbit/s}, r2-rx]
start:
  ports: {r1:r2: {text: queue over target, tone: warn}}
simulate:
  - caption: sender 1's packets carry ECT(0) in the IP header, meaning this flow understands ECN.
    send:
      - {path: [s1, r1], label: "data ECT(0)", color: "#e8590c"}
  - caption: r1's AQM would have dropped this packet. Because it is ECN-capable, r1 sets the two bits to CE, Congestion Experienced, and forwards it.
    send:
      - {path: [r1, r2, rx], label: "data CE", color: "#e8590c"}
  - caption: The receiver echoes the mark by setting the ECE flag on its ACKs.
    send:
      - {path: [rx, r2, r1, s1], label: "ACK ECE", color: "#c2255c"}
  - caption: sender 1 cuts its window as it would for a loss, and sets CWR on its next segment to say so. No packet was lost and nothing was resent.
    send:
      - {path: [s1, r1, r2, rx], label: "data CWR", color: "#2b8a3e"}
    ports: {r1:r2: {text: queue shrinking, tone: ok}}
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
    why: "The receiver echoes CE with ECE; the sender reacts and confirms with CWR. Congestion is signalled without losing data."
```

**Low Latency, Low Loss and Scalable throughput (L4S)** (RFC 9330–9332) takes ECN a step further.
Senders mark their packets `ECT(1)`. A dual-queue router puts them in a separate, very shallow
queue and marks them as soon as queueing reaches ~1 ms. Scalable senders (like TCP Prague) react
in proportion to each mark, rather than halving on every one.

## What goes wrong and how you'd see it

- **Bufferbloat:** idle pings are low (e.g. 20 ms), but the moment an upload starts, pings spike to
  hundreds of milliseconds while router drop counters stay near zero.
- **Random non-congestion loss:** a noisy link loses 1–2% of packets; Reno and CUBIC collapse to a
  fraction of link speed because they interpret every drop as congestion, while BBR holds much
  closer to line rate.
- **Shallow-buffer unfairness:** a BBRv1 flow and a Reno/CUBIC flow share a tiny queue; Reno's
  throughput collapses while BBR takes almost the entire link.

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
packets wait in the router's queue and the round trip climbs from about 40 ms towards 140 ms.

At 2.1 s the queue overflows and a packet is lost: CUBIC cuts the window from about 121 to 86, roughly
0.7 times (Linux's CUBIC uses 717/1024), and sets `ssthresh` to match. The same happens again at
4.4 s. iperf3 counts 9 retransmissions (`Retr` column) and 9.43 Mbit/s delivered: the link stayed
full the whole time, and every segment beyond 35 bought only queueing delay.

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

   Queueing delay. Propagation, serialisation and processing don't change with load. The upload is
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
- [RFC 5681 §3.1](https://www.rfc-editor.org/rfc/rfc5681#section-3.1): slow start, congestion avoidance, `ssthresh`, fast recovery and the RTO restart
- [RFC 6928](https://www.rfc-editor.org/rfc/rfc6928): the 10-segment initial window
- [RFC 9438 §4.2–4.3](https://www.rfc-editor.org/rfc/rfc9438#section-4.2): CUBIC's window function, C = 0.4, β = 0.7, and the Reno-friendly region
- [draft-cheng-iccrg-delivery-rate-estimation](https://datatracker.ietf.org/doc/draft-cheng-iccrg-delivery-rate-estimation/): delivery rate samples
- Cardwell et al., ["BBR: Congestion-Based Congestion Control"](https://queue.acm.org/detail.cfm?id=3022184), ACM Queue, 2016: BtlBw and RTprop
- [Linux `tcp_bbr.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_bbr.c?h=v6.8): 10-round bandwidth window, 10 s min-RTT window, ProbeBW gains 5/4 and 3/4, `cwnd_gain` 2
- [google/bbr](https://github.com/google/bbr): Google's tree carrying BBRv3
- [RFC 8289](https://www.rfc-editor.org/rfc/rfc8289): CoDel, sojourn time, the 5 ms target and 100 ms interval
- [RFC 8290 §1.3, §4.1](https://www.rfc-editor.org/rfc/rfc8290#section-4.1): FQ-CoDel hashes the 5-tuple into flow queues
- [RFC 7567](https://www.rfc-editor.org/rfc/rfc7567): IETF recommendations on active queue management
- [RFC 3168 §5–6](https://www.rfc-editor.org/rfc/rfc3168#section-5): the ECN codepoints in the IP header and TCP's ECE and CWR flags
- [RFC 9330](https://www.rfc-editor.org/rfc/rfc9330): the L4S architecture (with RFC 9331 for `ECT(1)` and RFC 9332 for the dual queue)
