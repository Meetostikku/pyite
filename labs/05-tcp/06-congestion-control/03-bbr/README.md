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

### BBR's four-state cycle

1. **Startup:** paces at `2.89×` to double the sending rate every RTT until delivery rate plateaus
   for three rounds (meaning the bottleneck is full).
2. **Drain:** paces at `1 / 2.89×` to empty the queue built during Startup.
3. **ProbeBW (cruise):** cycles through 8 RTTs of pacing gains (`1.25, 0.75, 1, 1, 1, 1, 1, 1`),
   briefly probing 25% faster to discover new bandwidth and then 25% slower to drain any queue that
   probe created.
4. **ProbeRTT:** if 10 seconds pass without a new minimum RTT, BBR briefly drops `cwnd` to 4
   segments for 200 ms so queues drain and it can re-measure `mrtt`.

### BBRv1 versus loss-based flows

Linux's default `bbr` module is **BBRv1**, which does not cut its pacing rate on packet loss. When
sharing a bottleneck with Reno or CUBIC, the outcome depends heavily on **router buffer depth**: in
a deep buffer (> 2× BDP), Reno fills the queue until BBR hits its `2 × BDP` inflight cap and yields
a fair share; in a shallow buffer (< BDP), frequent drops hammer Reno's `cwnd` down while BBRv1
keeps pacing at its measured bandwidth and takes nearly the entire link. BBRv2 and BBRv3 add
explicit reactions to high loss and Explicit Congestion Notification (ECN) marks to solve this.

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

**Predict:** CUBIC kept the round trip between 100 and 140 ms. What will BBR's be, and how many
retransmissions will `iperf3` count?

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
