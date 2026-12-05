# Congestion, queues and delay

The flow-control labs showed a receiver protecting itself with its receive window. This lesson is
about the part of the path nobody owns on the sender's behalf: the routers in between, and their
queues. It is the background for the congestion-control and queue labs that follow: why senders must slow
down, how much data a path holds, where delay comes from, how three congestion-control algorithms
decide how fast to go, and how routers can signal congestion before queues bloat.

## A road with no traffic lights

Picture a motorway where every driver decides alone how fast to join, and no one can see the
traffic ahead. When a junction backs up, cars queue. If drivers react to the queue by sending *more*
cars because their first ones "didn't arrive", the jam only gets worse.

That is what happened to the early Internet in October 1986. The Transmission Control Protocol (TCP)
then resent lost packets as fast as it could, and nothing told senders to slow down. Queues filled,
packets were dropped, the retransmissions filled the queues again, and between Lawrence Berkeley
Laboratory and the University of California, Berkeley — 400 yards apart — throughput fell from
32 kbit/s to 40 bit/s, nearly a thousand times less. The links were busy the whole time, carrying
copies of packets that would be dropped anyway. That is **congestion collapse**.

```mermaid
flowchart TD
  A["a router's queue fills"] --> B["packets are dropped"]
  B --> C["senders resend, at full speed"]
  C --> A
  C --> D["links busy with copies,<br/>almost nothing delivered"]
```

The fix, from Van Jacobson and Michael Karels in 1988, still governs the Internet: **each sender
keeps a congestion window (cwnd), treats loss as a sign of congestion, and slows down**. Nobody in
the core enforces it. It works because nearly every TCP implementation plays by the same cooperative
rule.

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
fewer than 45 segments, leaving a 10 Gbit/s transoceanic link 99.95% empty.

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

A queue exists to absorb short bursts: two packets arriving at the same instant at a link that can
only send one at a time. That is healthy. Trouble starts when a queue never empties — a **standing
queue**. Every packet entering it waits for the entire backlog ahead of it, including a ping, a
Domain Name System (DNS) query, or a video call's audio frame.

A queue so oversized that it holds hundreds of milliseconds or seconds of standing backlog is called
**bufferbloat**. Here is the twist: a loss-based sender grows its congestion window until a packet
is dropped. With a classic **tail-drop** First-In, First-Out (FIFO) queue, drops only happen when
the buffer is completely full — so a loss-based sender actively keeps the queue as full as it can.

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

Plot `cwnd` over time and you get a **sawtooth**: a steady linear climb, a sudden drop to half, and
another linear climb. Halving is what makes AIMD fair. If one sender holds 80 segments and another
holds 20, adding 1 to each keeps the gap at 60. Halving drops them to 40 and 10, cutting the gap in
half to 30. Repeated cycles pull competing flows toward equal shares.

```mermaid
flowchart TD
  L["Packet loss at peak W_max"] --> R1["Reno (AIMD): cut cwnd to 50%"]
  R1 --> R2["Linear climb: +1 seg / RTT"]
  R2 --> R3["Next loss → cut to 50%<br/>(sawtooth)"]
  L --> C1["CUBIC: cut cwnd to 70%"]
  C1 --> C2["Concave: fast climb to W_max,<br/>then flat plateau"]
  C2 --> C3["Convex: curve upward to probe<br/>for more bandwidth"]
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

Reno's weakness is high-BDP paths. Because throughput is roughly proportional to
`MSS / (RTT × √loss)`, climbing back one segment per round trip after a halving is painfully slow
when the window is huge. On a 10 Gbit/s, 100 ms path (BDP ≈ 86,300 segments), halving drops `cwnd`
to 43,150 segments; adding one per 100 ms takes over **70 minutes** to recover from a single packet
loss.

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

Because growth follows wall-clock time rather than round-trip count, a 100 ms flow recovers almost
as quickly as a 10 ms flow. On short, low-BDP paths, CUBIC deliberately mimics Reno (**TCP-friendly
region**) so it does not starve older Reno flows.

Still, both Reno and CUBIC are **loss-based**: they only learn where the ceiling is by pushing past
it and overflowing the router's queue.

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

The catch with original BBR (v1, which Linux runs by default) is sharing a bottleneck with
loss-based flows. Because BBRv1 largely ignores packet loss, fairness depends on buffer depth: in a
deep queue, Reno/CUBIC fill the buffer and BBR's `cwnd_gain = 2` limits it to a modest share; in a
shallow queue (smaller than one BDP), frequent drops crush Reno/CUBIC while BBR cruises ahead and
takes most of the link. Newer versions (BBRv2 and BBRv3) add explicit reactions to high loss and
Explicit Congestion Notification (ECN) marks to fix this.

## Routers can help: active queue management and ECN

So far, senders do all the guessing while routers blindly buffer packets until memory runs out.
Routers can co-operate in three complementary ways:

- **Active Queue Management (AQM)** drops a packet *before* the queue is full, as soon as packets
  have been waiting too long. **Controlled Delay (CoDel)** (RFC 8289) tracks each packet's **sojourn
  time** (how long it actually sat in the queue). If the minimum sojourn time stays above **5 ms**
  (the *target*) for an entire **100 ms** (*interval*), CoDel drops one packet to signal TCP to slow
  down — and drops more frequently (`interval / √count`) if the standing queue persists. Short
  bursts that drain in under 100 ms pass untouched.
- **Flow Queuing (FQ)** hashes each packet's 4-tuple into its own small queue and serves queues in
  turns (Deficit Round Robin). **FQ-CoDel** (RFC 8290) gives new or sparse flows — such as pings,
  DNS lookups and voice packets — priority ahead of bulk uploads, eliminating head-of-line blocking
  without any manual traffic classification.
- **Explicit Congestion Notification (ECN)** (RFC 3168) lets an AQM router *mark* a packet instead
  of dropping it. Two bits in the Internet Protocol (IP) header carry the signal: `00` (`Not-ECT`,
  drop me), `10` (`ECT(0)`, ECN-capable) or `01` (`ECT(1)`), and `11` (`CE`, Congestion
  Experienced). When a router sets `CE`, the receiver echoes it back with TCP's `ECE` flag, and the
  sender cuts `cwnd` and replies with `CWR` — zero packets lost and zero retransmissions.

**Low Latency, Low Loss and Scalable throughput (L4S)** (RFC 9330–9332) takes ECN a step further:
senders mark packets `ECT(1)`, a dual-queue router places them in a separate ultra-shallow queue
and marks them as soon as queueing reaches ~1 ms, and scalable senders (like TCP Prague) react
proportionally to each mark rather than halving on every one.

## What goes wrong and how you'd see it

- **Bufferbloat:** idle pings are low (e.g. 20 ms), but the moment an upload starts, pings spike to
  hundreds of milliseconds while router drop counters stay near zero.
- **Random non-congestion loss:** a noisy link loses 1–2% of packets; Reno and CUBIC collapse to a
  fraction of link speed because they interpret every drop as congestion, while BBR holds much
  closer to line rate.
- **Shallow-buffer unfairness:** a BBRv1 flow and a Reno/CUBIC flow share a tiny queue; Reno's
  throughput collapses while BBR takes almost the entire link.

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
