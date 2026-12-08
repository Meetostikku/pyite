# BBR: a model instead of a loss signal

## Scenario

Reno and CUBIC both find the link's limit by filling `r1`'s queue until it overflows. You saw the
cost in the last lab: the round trip grew from 40 ms to 140 ms. In this lab `client2` switches to
Bottleneck Bandwidth and Round-trip propagation time (BBR), which tries to find the limit without
filling the queue, and then you'll see how it gets on with Reno.

## Concepts for this lab

In `tcp-congestion-control-aimd` you saw loss-based algorithms (Reno and CUBIC) intentionally fill
the router's queue until it overflows (see `tcp-reading-congestion` for the full comparison). That
couples high throughput to high queueing delay, and collapses throughput whenever a link loses
packets to random noise.

### BBR's model: `BtlBw` and `RTprop`

**Bottleneck Bandwidth and Round-trip propagation time (BBR)**, designed at Google in 2016, builds
an explicit model of the path from two continuous measurements instead of treating packet loss as
congestion:

- **Bottleneck bandwidth (`bw` / `BtlBw`):** the maximum delivery rate observed over the last ~10
  round trips, computed from how fast bytes are acknowledged.
- **Minimum round-trip time (`mrtt` / `RTprop`):** the lowest round-trip time (RTT) seen over the
  last 10 seconds, representing the path's empty-queue propagation delay.

Their product (`bw × mrtt`) is the **bandwidth-delay product (BDP)**. BBR **paces** packets evenly
at `bw` (using a pacing gain) and caps data in flight at `cwnd_gain × BDP` (typically `2 × BDP` in
cruise mode so delayed acknowledgements (ACKs) don't stall the pipe).

```show
title: From two measurements to a window
text: Simulated. Step through client2 turning timed ACKs into its model of the WAN.
simplifies: Measurements are shown once; BBR updates them on every ACK.
tables:
  "client2: BBR's model":
    columns: [quantity, value]
    rows:
      - [bw (max delivery rate), "?"]
      - [mrtt (min RTT), "?"]
      - [BDP = bw × mrtt, "?"]
      - [inflight cap = 2 × BDP, "?"]
simulate:
  - caption: Each ACK tells client2 how many bytes were delivered and how long the round trip took. The fastest delivery rate over the last ~10 round trips is bw, about 9.7 Mbit/s here.
    send:
      - {path: [client2, r1, r2, server], label: data, color: "#e8590c"}
      - {path: [server, r2, r1, client2], label: ACKs (timed), color: "#c2255c", at: 2.1}
    tables: {"client2: BBR's model": {set: [[bw (max delivery rate), "9.7 Mbit/s"]]}}
  - caption: The lowest RTT in the last 10 seconds is mrtt, 40 ms, the WAN with r1's queue empty.
    tables: {"client2: BBR's model": {set: [[mrtt (min RTT), "40 ms"]]}}
  - caption: Their product is the BDP, about 48 KB or 35 segments. BBR paces at bw and lets at most twice that be in flight, so delayed ACKs don't stall the pipe.
    tables: {"client2: BBR's model": {set: [[BDP = bw × mrtt, "~35 segments"], [inflight cap = 2 × BDP, "~70 segments"]]}}
    ports: {client2:eth1: {text: paced 9.7 Mbit/s, tone: ok}}
```

### BBR's four-state cycle

1. **Startup:** paces at `2.89×` to double the sending rate every RTT until delivery rate plateaus
   for three rounds (meaning the bottleneck is full).
2. **Drain:** paces at `1 / 2.89×` to empty the queue built during Startup.
3. **ProbeBW (cruise):** cycles through 8 RTTs of pacing gains (`1.25, 0.75, 1, 1, 1, 1, 1, 1`),
   briefly probing 25% faster to discover new bandwidth and then 25% slower to drain any queue that
   probe created.
4. **ProbeRTT:** if 10 seconds pass without a new minimum RTT, BBR briefly drops `cwnd` to 4
   segments for 200 ms so queues drain and it can re-measure `mrtt`.

<details class="deeper"><summary>Going deeper: pacing, and where Linux does it</summary>

Reno and CUBIC send a burst whenever ACKs open the window. BBR instead spaces packets in time at its
pacing rate: at 9.7 Mbit/s a 1,500-byte packet leaves every 1.24 ms. Linux implements pacing in one of
two places:

- the **`fq` queueing discipline** (`tc qdisc replace dev eth1 root fq`), which holds each socket's
  packets until their departure time and is the most efficient choice on busy servers;
- **the Transmission Control Protocol (TCP) stack's own pacing timer**, used automatically since
  Linux 4.13 (2017) when no `fq` is installed, at some extra processor cost per packet.

`ss -ti` prints the result as `pacing_rate` (and `delivery_rate`, the latest sample). BBR sets the
pacing rate to `pacing_gain × bw`, so in Startup it is 2.89 times the estimate and in the ProbeBW
drain phase 0.75 times. Without pacing, BBR's model would still be right but its packets would
arrive at the bottleneck in bursts and build exactly the queues it tries to avoid.

</details>

```show
title: ProbeBW's eight-round cycle, and ProbeRTT
text: Simulated. Step through BBR's cruise and its ten-second check of the empty-path delay.
tables:
  "client2: BBR":
    columns: [state, pacing gain, r1 queue]
    rows:
      - [ProbeBW, "1", "~0"]
simulate:
  - caption: Probe up. For one round trip client2 paces 25% above bw. If the bottleneck had spare room, the delivery rate would rise; here it can't, so a small queue forms at r1.
    send:
      - {path: [client2, r1, r2, server], label: "×1.25", color: "#e8590c"}
    ports: {r1:eth2: {text: small queue, tone: warn}}
    tables: {"client2: BBR": {set: [[ProbeBW, "1.25", small]]}}
  - caption: Drain. The next round trip paces 25% below bw, emptying what the probe queued.
    send:
      - {path: [client2, r1, r2, server], label: "×0.75", color: "#2b8a3e"}
    ports: {r1:eth2: {text: empty, tone: ok}}
    tables: {"client2: BBR": {set: [[ProbeBW, "0.75", "~0"]]}}
  - caption: Cruise. Six round trips at exactly bw, and then the cycle repeats.
    send:
      - {path: [client2, r1, r2, server], label: "×1 (6 RTTs)", color: "#e8590c"}
    tables: {"client2: BBR": {set: [[ProbeBW, "1", "~0"]]}}
  - caption: ProbeRTT. Ten seconds have passed without a new minimum RTT, so client2 drops to 4 segments for 200 ms. Every queue drains and it re-measures mrtt, then returns to ProbeBW.
    send:
      - {path: [client2, r1, r2, server], label: 4 segments, color: "#1c7ed6"}
    tables: {"client2: BBR": {set: [[ProbeRTT, cwnd 4, empty]]}}
```

### BBRv1 versus loss-based flows

Linux's default `bbr` module is **BBRv1**, which does not cut its pacing rate on packet loss. When
sharing a bottleneck with Reno or CUBIC, the outcome depends heavily on **router buffer depth**: in
a deep buffer (> 2× BDP), Reno fills the queue until BBR hits its `2 × BDP` inflight cap and yields
a fair share; in a shallow buffer (< BDP), frequent drops hammer Reno's `cwnd` down while BBRv1
keeps pacing at its measured bandwidth and takes nearly the entire link. BBRv2 and BBRv3 add
explicit reactions to high loss and Explicit Congestion Notification (ECN) marks to solve this.

<details class="deeper"><summary>Going deeper: what BBRv1 does on loss, and what v3 changes</summary>

**BBRv1 isn't completely blind to loss.** During fast recovery Linux's `tcp_bbr.c` applies packet
conservation for the first round trip (send one new packet per packet delivered), then returns to
its model. It also has a **policer detector**: if it sees heavy loss (about 20%) while the delivery
rate stays oddly constant, it concludes a traffic policer is dropping everything above a fixed rate,
and paces at that long-term rate for 48 round trips. What it never does is cut its rate because a
packet was dropped, which is the behaviour this lab's shallow-queue result shows.

**Known side effects of v1.** Studies after its release (for example Hock, Bless and Zitterbart,
2017) found high retransmission rates in shallow buffers, and an RTT bias opposite to Reno's: since
the in-flight cap is 2 × BDP, a flow with a longer RTT gets a bigger cap and a larger share.

**BBRv3** (the current IETF draft, `draft-ietf-ccwg-bbr`) keeps the model and adds bounds on data in
flight learned from loss: if more than about 2% of packets are lost in a probing round, it records
that in-flight level as a long-term ceiling (`inflight_longterm` in the draft, `inflight_hi` in
earlier versions) and stays below it. ProbeBW is split into explicit `DOWN`, `CRUISE`, `REFILL` and `UP` phases. Mainline Linux still
ships v1 as `bbr`; v3 comes from Google's kernel tree.

</details>

```mermaid
stateDiagram-v2
  [*] --> Startup
  Startup --> Drain: delivery rate plateaus (3 RTTs)
  Drain --> ProbeBW: inflight <= BDP
  ProbeBW --> ProbeRTT: 10 s without new min RTT
  ProbeRTT --> ProbeBW: after 200 ms (cwnd = 4 segs)
  note right of Startup: pacing gain 2.89×
  note right of Drain: pacing gain 0.35×
  note right of ProbeBW: 8-RTT cycle (1.25, 0.75, 1×6)
```

```show
title: Deep queue or shallow, Reno against BBRv1
text: Simulated. Step through the same two flows with r1's queue at 100 packets, then 15.
tables:
  "r1 queue and shares":
    columns: [queue, client1 Reno, client2 BBR]
    rows: []
simulate:
  - caption: Deep queue, 100 packets, about three BDPs. Reno grows until the queue overflows, filling it; BBR's inflight cap of 2 × BDP keeps it from claiming more.
    send:
      - {path: [client1, r1, r2, server], label: Reno fills queue, color: "#e8590c"}
      - {path: [client2, r1, r2, server], label: BBR capped, color: "#1c7ed6", at: 0.3}
    ports: {r1:eth2: {text: limit 100 · full, tone: warn}}
    tables: {"r1 queue and shares": {set: [["100 packets", about half, about half]]}}
  - caption: Shallow queue, 15 packets, less than half a BDP. It overflows constantly, so r1 drops packets from both flows all the time.
    send:
      - {path: [client1, r1], label: Reno, color: "#e8590c", drop: queue full}
      - {path: [client2, r1], label: BBR, color: "#1c7ed6", drop: queue full, at: 0.3}
    ports: {r1:eth2: {text: limit 15 · drops, tone: bad}}
  - caption: Reno halves on every drop and collapses. BBRv1 doesn't cut its rate on loss, keeps pacing at its measured bw, and takes most of the link.
    send:
      - {path: [client2, r1, r2, server], label: BBR keeps pacing, color: "#1c7ed6"}
    tables: {"r1 queue and shares": {set: [["15 packets", collapses, most of the link]]}}
```

## Before you start

- `tcp-congestion-control-aimd`: additive increase, multiplicative decrease (AIMD), Reno and CUBIC.

## Measure the pipe, don't overflow it

Think of BBR like driving by watching the road ahead and the speed of the car in front, rather than
speeding up until you bump into it.

```mermaid
flowchart TD
  A["Startup: double until<br/>delivery rate stops growing"] --> B["Drain: empty the<br/>queue that made"]
  B --> C["ProbeBW: pace at bw,<br/>probe up and down"]
  C -->|"every ~10 s"| D["ProbeRTT: send little,<br/>re-measure min RTT"]
  D --> C
```

```show
title: BBR measures the pipe
text: "Simulated. Live: start the upload in Task 1 while the card runs."
live:
  link: r1:eth2
  filter: tcp port 5202
tables:
  "client2: BBR's model":
    columns: [estimate, value]
    rows:
      - [bottleneck rate, "?"]
      - [shortest round trip, "?"]
simulate:
  - caption: Startup. client2 doubles its sending rate each round trip and times every ACK.
    send:
      - {path: [client2, r1, r2, server], label: "faster each RTT", color: "#e8590c"}
      - {path: [server, r2, r1, client2], label: "ACKs, timed", color: "#c2255c", at: 0.9}
    tables: {"client2: BBR's model": {set: [[shortest round trip, measured]]}}
  - caption: The delivery rate stops growing. That plateau is the bottleneck's rate, and the extra has queued at r1.
    ports: {r1:eth2: {text: "queue built", tone: warn}}
    tables: {"client2: BBR's model": {set: [[bottleneck rate, measured]]}}
  - caption: Drain. client2 sends below that rate for a moment, so r1's queue empties.
    send:
      - {path: [client2, r1, r2, server], label: "slower", color: "#2b8a3e"}
    ports: {r1:eth2: {text: "queue empty", tone: ok}}
  - caption: Cruise. client2 paces at the measured rate, and now and then probes a little faster, to see if more is free.
    send:
      - {path: [client2, r1, r2, server], label: "paced at the rate", color: "#e8590c"}
```

**Predict:** CUBIC kept the round trip between 100 and 140 ms. What will BBR's be, and how many
retransmissions will `iperf3` count?

**Task 1.** Switch `client2` to BBR, then upload alone and log the window:

```bash on:client2
sysctl -w net.ipv4.tcp_congestion_control=bbr
iperf3 -c 192.168.2.10 -p 5202 -t 10 -b 20M | tail -4 &
cwnd-log 10; wait
```

While another upload runs, `ss -ti` shows BBR's model:

```bash on:client2
iperf3 -c 192.168.2.10 -p 5202 -t 6 -b 20M >/dev/null & sleep 3
ss -tni dst 192.168.2.10:5202; wait
```

### What happened

```text
 time  cwnd  ssthresh  rtt_ms
  1.0    78        42  51.866
  4.2    80        42  51.043
  9.8    80        42  49.645
[  5]   0.00-10.00  sec  12.5 MBytes  10.5 Mbits/sec    0             sender
bbr:(bw:9690608bps,mrtt:40.321,pacing_gain:1,cwnd_gain:2)
```

Reading every field of the `bbr:(...)` block in `ss -tni`:

- `bw:9690608bps`: BBR's measured bottleneck delivery rate (~9.69 Mbit/s, matching our 10 Mbit/s
  Wide Area Network (WAN) minus headers).
- `mrtt:40.321`: BBR's measured minimum RTT (40.3 ms, matching `r1`–`r2`'s 20 ms each way).
- `pacing_gain:1`: currently cruising in ProbeBW at 1.0× the measured `bw`.
- `cwnd_gain:2`: inflight cap set to `2 × BDP` (~70–80 segments) to absorb delayed ACKs without
  stalling.

BBR achieved the full 10 Mbit/s with **zero retransmissions**, a flat `cwnd` (no sawtooth), and an
RTT near 50 ms instead of 140 ms — cutting queueing delay by almost 90 ms.

```show
title: Task 1, BBR alone on the WAN
text: Simulated, from the output above. Step through BBR's upload and its effect on r1's queue.
tables:
  "client2: upload":
    columns: [measure, CUBIC (earlier), BBR]
    rows:
      - [RTT, "100–140 ms", "-"]
      - [cwnd shape, sawtooth, "-"]
      - [retransmissions, "several", "-"]
simulate:
  - caption: Startup and Drain find the WAN's rate, 9.69 Mbit/s, and its empty-queue RTT, 40.3 ms.
    send:
      - {path: [client2, r1, r2, server], label: Startup · Drain, color: "#e8590c"}
      - {path: [server, r2, r1, client2], label: ACKs (timed), color: "#c2255c", at: 2.1}
  - caption: client2 cruises at pacing gain 1 with about 80 segments in flight, roughly 2 × BDP. r1's queue stays short and nothing overflows.
    send:
      - {path: [client2, r1, r2, server], label: "paced 9.7 Mbit/s", color: "#2b8a3e"}
    ports: {r1:eth2: {text: short queue, tone: ok}}
    tables: {"client2: upload": {set: [[RTT, "100–140 ms", "~50 ms"], [cwnd shape, sawtooth, "flat, ~80"], [retransmissions, "several", "0"]]}}
```

```quiz
question: "Both CUBIC and BBR filled the 10 Mbit/s WAN. Why was BBR's round trip about 50 ms instead of 100–140 ms?"
choices:
  - text: "BBR paces at the measured bottleneck rate and caps what's in flight, so it never fills r1's queue to find the limit"
    correct: true
    why: "Loss-based CUBIC grows until the queue overflows; BBR aims for about one BDP of data plus a little, so little waits in the queue."
  - text: "BBR sends smaller packets, which cross the WAN faster"
    why: "BBR uses the same 1,448-byte segments; the difference is how much sits in r1's queue."
  - text: "BBR's traffic gets priority at r1"
    why: "r1 has one first-in, first-out queue and treats both algorithms the same."
```

```quiz
question: "`ss` shows `bbr:(bw:9690608bps,mrtt:40.321,...)`. What BDP does client2 compute?"
choices:
  - text: "About 48 KB, roughly 35 segments: 9.69 Mbit/s × 0.0403 s ÷ 8"
    correct: true
    why: "bw × mrtt is the volume of the pipe; BBR then allows up to cwnd_gain × BDP, here about 70–80 segments, in flight."
  - text: "About 390 KB: 9.69 Mbit/s × 0.0403 s"
    why: "That is in bits; dividing by 8 gives bytes."
  - text: "9.69 Mbit/s; BBR doesn't compute a BDP"
    why: "The product of bw and mrtt is exactly the BDP; it sets BBR's inflight cap."
```

## Sharing with Reno

**Predict:** `client1` (Reno) and `client2` (BBR) upload together through the 100-packet queue. Who
gets more?

```bash on:client1
iperf3 -c 192.168.2.10 -t 15 -b 20M | grep receiver
```

```bash on:client2
iperf3 -c 192.168.2.10 -p 5202 -t 15 -b 20M | grep receiver
```

```text
client1 (Reno):  5.42 Mbits/sec   receiver
client2 (BBR):   4.03 Mbits/sec   receiver
```

Roughly even, with Reno slightly ahead: Reno fills the deep 100-packet queue (~3× BDP), which makes
BBR hit its `2 × BDP` inflight cap and settle at a modest share. Now try a shallow queue.

### What if: a shallow queue

Cut `r1`'s queue to 15 packets (less than half the 35-segment BDP), run both uploads again, then put
it back:

```bash on:r1
tc qdisc change dev eth2 root netem delay 20ms rate 10mbit limit 15
```

```text
client1 (Reno):  0.28 Mbits/sec   receiver
client2 (BBR):   6.69 Mbits/sec   receiver
```

```bash on:r1
tc qdisc change dev eth2 root netem delay 20ms rate 10mbit limit 100
```

With a shallow queue, drops happen constantly. Reno halves `cwnd` on every drop and collapses to
0.28 Mbit/s; BBRv1 ignores the drops, keeps pacing at its measured rate, and claims the link.
Neither buffer size produces guaranteed fairness between BBRv1 and loss-based flows without router
flow isolation.

```quiz
question: "With r1's queue cut to 15 packets, Reno got 0.28 Mbit/s and BBR 6.69 Mbit/s. Why?"
choices:
  - text: "A queue smaller than the BDP overflows constantly; Reno halves on every drop, while BBRv1 doesn't react to loss"
    correct: true
    why: "Loss is Reno's only congestion signal, so frequent drops crush it; BBRv1 keeps pacing at its measured rate."
  - text: "BBR resends lost packets faster than Reno"
    why: "Both resend lost data; the difference is how much each cuts its sending rate after a loss."
  - text: "r1 drops only Reno's packets"
    why: "r1's queue is first in, first out and drops whatever arrives when it is full."
```

```quiz
question: "With the deep 100-packet queue, why did BBR get slightly less than Reno?"
choices:
  - text: "Reno fills the deep queue, and BBR's 2 × BDP inflight cap stops it from claiming more"
    correct: true
    why: "Queued Reno packets raise the RTT BBR sees; with its window capped, BBR's share stays modest."
  - text: "BBR backs off whenever it sees a loss"
    why: "BBRv1 doesn't cut its rate on loss; the cap on what it keeps in flight is what limits it."
  - text: "Reno's packets are smaller, so more of them fit in the queue"
    why: "Both use full-size segments; the queue holds whatever arrives."
```

## Verify

```console
labctl check tcp-congestion-control-bbr
```

## Security lens

- A sender's choice of congestion control affects everyone on the bottleneck, and it's set on the
  host, not in the network. A single host switching algorithm can take most of a shallow link.
- Notice it: one flow keeps a steady rate with retransmissions while others collapse;
  `ss -ti` on the host names the algorithm (`bbr`, `cubic`, `reno`).
- Stop it: per-flow queuing on the router (`tcp-queues-ecn`) gives each flow its share whatever
  algorithm it uses.

## Further consideration

1. BBR keeps queues short when it's alone. Why might a video service choose it for its servers, and
   what would you check before switching a whole data centre over?
2. Both results above were "unfair" in opposite directions. What would a router have to do to make
   the share fair regardless of what the senders run?

## Reference

- [draft-ietf-ccwg-bbr](https://datatracker.ietf.org/doc/draft-ietf-ccwg-bbr/): BBR congestion control, the bandwidth and min-RTT model and its phases
- [Cardwell et al., "BBR: Congestion-Based Congestion Control", ACM Queue 2016](https://queue.acm.org/detail.cfm?id=3022184): the original design
- [RFC 5681 §3](https://www.rfc-editor.org/rfc/rfc5681#section-3): Reno, for the comparison
- [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html) and [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `tcp_congestion_control` and the `bbr:` fields

- [Linux tcp_bbr.c](https://github.com/torvalds/linux/blob/master/net/ipv4/tcp_bbr.c): BBRv1 as shipped, recovery and the policer detector
- [tc-fq(8)](https://man7.org/linux/man-pages/man8/tc-fq.8.html): the fair-queue scheduler that paces packets
- Hock, Bless and Zitterbart, "Experimental Evaluation of BBR Congestion Control", IEEE ICNP 2017: v1's fairness and retransmissions
- [Linux commit 218af599fa63, "tcp: internal implementation for pacing"](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/commit/?id=218af599fa635b107cfe10acf3249c4dfe5e4123), May 2017: TCP's own pacing timer when `fq` is absent
- [Kernelnewbies, Linux 4.13](https://kernelnewbies.org/Linux_4.13): release containing TCP internal pacing
- [Linux `tcp_bbr.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_bbr.c?h=v6.8): `bbr_high_gain` 2.885, ProbeBW gains 5/4 and 3/4, `bbr_lt_loss_thresh` 50/256 (about 20%), `bbr_lt_bw_max_rtts` 48
- [draft-ietf-ccwg-bbr](https://datatracker.ietf.org/doc/draft-ietf-ccwg-bbr/): BBRv3's `LossThresh` 2%, `inflight_longterm`, and ProbeBW's DOWN, CRUISE, REFILL and UP phases
