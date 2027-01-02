# Slow start and the congestion window

## Introduction

**The problem.** A sender already has one limit, the receive window (`rwnd`). It stops the sender
from overrunning the receiver. Nothing in it protects the routers in between.

In October 1986 that gap caused a real outage. Transmission Control Protocol (TCP) senders had no
congestion control yet. Between Lawrence Berkeley Laboratory and the University of California,
Berkeley, throughput fell from 32 kbit/s to 40 bit/s, a factor of a thousand. This was the first of
a series of **congestion collapses**, and Jacobson and Karels traced much of it to how the 4.3BSD
TCP of the time behaved under congestion ([Jacobson and Karels, 1988](https://ee.lbl.gov/papers/congavoid.pdf)). The reading `tcp-reading-congestion` tells the whole story; this lab starts from the fix.

**Where it came from.** The fix was a second window and a way to grow it. **The name.** Jacobson and Karels first presented slow start in February 1987 as "soft-start", after a
technique electronics engineers use to limit the surge when a circuit is switched on. John Nagle
suggested "slow-start" in March 1987, and they adopted it at once ([Jacobson and Karels,
1988](https://ee.lbl.gov/papers/congavoid.pdf)).

**The 10-segment window.** The larger first window that Linux uses today came much later. Request for Comments (RFC) 6928 was written by a Google team: Jerry Chu, Nandita Dukkipati, Yuchung
Cheng and Matt Mathis ([RFC 6928](https://www.rfc-editor.org/rfc/rfc6928.html)).

**Where this lab fits.** This is the first of three labs in the congestion-control series, after
the reading `tcp-reading-congestion`. Two uploads share one bottleneck, and you watch the congestion
window find it. Next, `tcp-congestion-control-aimd` follows the window after slow start ends, and
`tcp-congestion-control-bbr` tries a sender that models the path instead.

## Before you start

- `tcp-flow-control-bdp`: the receive window, and the bandwidth-delay product (how much data fits in
  flight on a path).
- The Transmission Control Protocol (TCP) basics lesson: acknowledgments, duplicate acknowledgments and the round-trip time.

## Scenario

Two office PCs, `client1` and `client2`, upload to `server` across one Wide Area Network (WAN) link,
`r1`–`r2`: 10 Mbit/s, 20 ms each way, with room for 100 packets in `r1`'s queue. Each upload offers
20 Mbit/s, twice what the link carries. Nobody tells the senders how fast the link is. In this series
you'll watch them find out.

| Node | Role | Address |
|---|---|---|
| `client1` | office PC | `192.168.1.10/24`, gateway `192.168.1.1` |
| `client2` | office PC | `192.168.3.10/24`, gateway `192.168.3.1` |
| `r1` | office router (FRR), the bottleneck | eth1 `192.168.1.1/24`, eth3 `192.168.3.1/24`, eth2 `10.0.1.0/31` → r2 |
| `r2` | data center router (FRR) | eth1 `10.0.1.1/31`, eth2 `192.168.2.1/24` |
| `server` | iperf3 on ports 5201 and 5202 | `192.168.2.10/24`, gateway `192.168.2.1` |

## Concepts for this lab

### Why the congestion window exists

**The fix.** In 1988 Van Jacobson and Michael Karels gave the sender a second limit of its own: the
**congestion window (`cwnd`)**. It is counted in segments (or bytes). A sender may never have more
unacknowledged data in flight than the smaller of the two windows, `min(cwnd, rwnd)`.

Routers don't announce how fast their links are, so the sender has to find out by probing. Each
returning acknowledgment (ACK) lets `cwnd` grow. A lost packet tells it to back off.

### Slow start, `initcwnd`, `ssthresh` and HyStart

A brand-new connection has no idea whether it crosses a 1 Mbit/s link or a 10 Gbit/s one. **Slow
start** (Request for Comments (RFC) 5681 §3.1) finds the rough answer in a few round trips. The
target is the path's **bandwidth-delay product (BDP)**: the link's rate times the round-trip time
(RTT), which is how much data fits "in the pipe" at once.

1. **Start small.** The **initial congestion window (`initcwnd`)** is **10 segments**, about 14.5
   kilobytes (KB). RFC 6928 raised it from between 2 and 4 segments in 2013, so short web pages finish in
   fewer round trips.
2. **Double every round trip.** During slow start, every segment acknowledged adds 1 segment to
   `cwnd`. So the window doubles each round trip: 10, 20, 40, 80, 160. "Slow" is relative. It is
   only slow compared with blasting the whole receive window on the first packet.
3. **Stop at the threshold, or at a loss.** Slow start ends when `cwnd` reaches the **slow-start
   threshold (`ssthresh`)**, which starts out infinite on a new connection. It also ends at the first
   lost packet. Then `ssthresh` is set to half of the peak (Reno) or 70% of it (CUBIC), and the
   sender switches to the gentler **congestion avoidance**.
4. **Leave early when delay rises (HyStart).** On Linux, CUBIC (Linux's default
   algorithm, taught in the next lab) runs **Hybrid Slow Start (HyStart)**. It watches for round trips getting longer, or for ACKs arriving in long, tight
   trains. Either means a queue is starting to build (here, the RTT climbs above the base 40 ms).
   HyStart then sets `ssthresh` to the current `cwnd` and leaves slow start early. Plain slow start can overshoot the path and cause high
   packet loss, which this early exit avoids ([RFC 9406 §1](https://www.rfc-editor.org/rfc/rfc9406.html#section-1)).

**Why ramp up at all?** A running connection is paced by its own ACKs: each one that comes back
tells the sender that a packet has left the network, so another may enter. A new connection has no
ACKs yet, so it has no pacing. Slow start is how the 1988 design gets that clock started ([Jacobson and Karels,
1988](https://ee.lbl.gov/papers/congavoid.pdf)).

**Why 10 segments?** The initial window had stayed at 4 KB for a decade. By the time RFC 6928 was
written, web objects had grown much larger, and only a small share fitted: the RFC's example is that
about 10% of Google's search responses did. The cost its authors accept is a bigger opening burst, which
can overflow a router with small buffers ([RFC 6928
§6](https://www.rfc-editor.org/rfc/rfc6928.html#section-6)).

<details class="deeper"><summary>Going deeper: how Linux's HyStart decides</summary>

Linux's CUBIC module (`tcp_cubic.c`) runs two HyStart detectors during slow start, once `cwnd` has
reached at least 16 segments (`hystart_low_window`):

- **Delay increase.** In each round trip it takes the minimum RTT of the first 8 ACKs and compares
  it with the connection's lowest RTT ever seen. If the new value is higher by more than a threshold
  of one eighth of the minimum RTT, clamped between 4 ms and 16 ms, a queue is building. On this
  40 ms path the threshold is 5 ms, so a rise from 40 to 55 ms trips it easily.
- **ACK train.** Back-to-back ACKs arriving closely spaced for longer than about half the minimum
  RTT (the full minimum RTT when the socket is paced) mean the window already covers the path's capacity.

Either detector sets `ssthresh = cwnd` and slow start ends. The sysctl-like module parameters
`hystart` and `hystart_detect` in `/sys/module/tcp_cubic/parameters/` switch it off or pick a detector.
HyStart++ (RFC 9406) is the standardized successor: instead of stopping, it switches to a gentler
"conservative slow start" for a few rounds, in case the delay rise was a false alarm.

</details>

<details class="deeper"><summary>Going deeper: details that change real slow-start traces</summary>

- **Delayed ACKs and byte counting.** RFC 5681 grows `cwnd` by at most one segment per ACK. With a
  receiver that acknowledges every second segment, that is only 1.5× per round trip. Linux counts
  segments acknowledged rather than ACKs received, so cwnd really does double. Its source comment
  calls this "something better" than Appropriate Byte Counting (RFC 3465).
- **Slow start after idle.** RFC 5681 §4.1 says a connection idle for longer than one retransmission timeout (RTO) should
  restart from the initial window, since what it learned may be stale. Linux does this by default
  (`net.ipv4.tcp_slow_start_after_idle = 1`), which is why a keep-alive connection that pauses
  between requests can be slower than you'd expect.
- **Per-destination memory.** Linux keeps RTT estimates per destination (`ip tcp_metrics show`) to
  seed the RTO of the next connection. Current kernels don't reuse a cached `ssthresh` by default
  (`net.ipv4.tcp_no_ssthresh_metrics_save = 1`), so each new connection slow-starts from scratch.
- **Initial receive window.** `initcwnd` has a partner on the route, `initrwnd`, which sets how much
  the *receiver* offers before autotuning. Both have to be large for a big first flight to help.

</details>

```mermaid
flowchart TD
  S1["RTT 1: cwnd = 10<br/>(initcwnd)"] --> S2["RTT 2: cwnd = 20"]
  S2 --> S3["RTT 3: cwnd = 40"]
  S3 --> D{"HyStart sees<br/>RTT rising?"}
  D -- "yes (early exit)" --> H["Exit at cwnd ≈ 88<br/>(sets ssthresh, avoids burst loss)"]
  D -- "no (pure doubling)" --> O["RTT 4: cwnd = 80 → 160<br/>(overshoots queue, burst drops)"]
```

```show
title: HyStart leaves slow start before the queue overflows
text: Simulated. Step through doubling, a rising round trip, and the early exit.
simplifies: Round trips are folded into steps; real ACK trains and RTT samples are continuous.
tables:
  "client1: CUBIC":
    columns: [round trip, cwnd, ssthresh, RTT]
    rows:
      - ["1", "10", "∞", "40 ms"]
simulate:
  - caption: Slow start doubles cwnd each round trip, 10, 20, 40. While the window stays under the bandwidth-delay product (BDP), nothing queues and the round-trip time (RTT) stays at the base 40 ms.
    send:
      - {path: [client1, r1, r2, server], label: "10 → 20 → 40", color: "#e8590c"}
    tables: {"client1: CUBIC": {set: [["3", "40", "∞", "40 ms"]]}}
  - caption: Past the BDP, the extra segments wait in r1's queue, and the RTT samples start rising above 40 ms.
    send:
      - {path: [client1, r1], label: "88 segments", color: "#e8590c"}
    ports: {r1:eth2: {text: queue building, tone: warn}}
    tables: {"client1: CUBIC": {set: [["5", "88", "∞", "55 ms"]]}}
  - caption: HyStart sees the delay jump and sets ssthresh to about the current window. Slow start ends before a single packet is dropped. From here, growth is the gentle congestion avoidance.
    tables: {"client1: CUBIC": {set: [["5", "88", "88", "55 ms"]]}}
    ports: {client1:eth1: {text: HyStart exit, tone: ok}}
  - caption: Without HyStart, doubling would carry on to 80 and 160 segments in the next round trips, overrunning the 100-packet queue and dropping a burst of packets at once.
    send:
      - {path: [client1, r1], label: "160 segments", color: "#c92a2a", drop: queue overflow}
```

For the full background on congestion collapse, the BDP, Reno, CUBIC and Bottleneck Bandwidth and
Round-trip propagation time (BBR), see `tcp-reading-congestion`.

## Watch slow start find the link

```mermaid
flowchart TD
  A["new connection<br/>cwnd = 10"] --> B["each ACK: cwnd + 1<br/>(doubles per round trip)"]
  B --> C{"loss, HyStart, or<br/>cwnd >= ssthresh?"}
  C -->|no| B
  C -->|yes| D["ssthresh = what worked<br/>enter congestion avoidance"]
```

Each client has a small helper, `cwnd-log`. It polls `ss -ti` five times a second and prints four
columns for its busiest connection to `server`:

| Column | Meaning |
|---|---|
| `time` | seconds since the log started |
| `cwnd` | the congestion window, in segments |
| `ssthresh` | the slow-start threshold, in segments (`-` while still infinite) |
| `rtt_ms` | the smoothed RTT, in milliseconds |

```show
title: Slow start doubles every round trip
text: "Simulated. Live: start the upload below while the card runs."
live:
  link: r1:eth2
  filter: tcp port 5201
tables:
  "client1: congestion window":
    columns: [round trip, cwnd]
    rows:
      - [1, 10 segments]
simulate:
  - caption: A new connection starts with the initial window, 10 segments, and sends them all.
    send:
      - {path: [client1, r1, r2, server], label: "10 segments", color: "#e8590c"}
  - caption: Each of the 10 ACKs adds a segment, so the next round trip may carry 20.
    send:
      - {path: [server, r2, r1, client1], label: "10 ACKs", color: "#c2255c"}
    tables: {"client1: congestion window": {set: [[2, 20 segments]]}}
  - caption: And 40 after that. The window doubles every round trip, until something says stop.
    send:
      - {path: [client1, r1, r2, server], label: "20, then 40", color: "#e8590c"}
      - {path: [server, r2, r1, client1], label: "ACKs", color: "#c2255c", at: 1}
    tables: {"client1: congestion window": {set: [[3, 40 segments]]}}
  - caption: Once client1 sends faster than the WAN carries, the extra waits in r1's queue, and round trips grow longer.
    send:
      - {path: [client1, r1], label: "80 segments", color: "#e8590c"}
    ports: {r1:eth2: {text: "queue filling", tone: warn}}
```

**Predict:** the link carries 10 Mbit/s and a round trip takes 40 ms. How many segments of 1,448
bytes is that per round trip (the BDP)? How many round trips will slow start need to get there?

Upload for eight seconds and watch:

```bash on:client1
iperf3 -c 192.168.2.10 -t 8 -b 20M | tail -4 &
cwnd-log 8; wait
```

A sample run (yours will differ a little):

```text
 time  cwnd  ssthresh  rtt_ms
  0.2    10         -  52.523
  0.4    87         -  54.537
  0.7    96        88 111.248
  ...
  1.3   123        88 141.018
  1.5    86        86 117.556
```

### What happened

Read the `cwnd-log` trace line by line:

- **`0.2 s`: still in slow start.** `cwnd = 10` and `ssthresh = -`. In other runs the first sample
  already read `20`, one round trip further on. The first `rtt_ms` sits at or above the 40 ms base
  RTT (40 to 91 ms in our runs).
- **`0.4 s`: HyStart leaves slow start.** In about five round trips, slow start grew `cwnd` from 10
  to 87. The path's BDP is only **~35 segments** (`10 Mbit/s × 0.04 s ÷ 1,448 bytes`). So the extra
  segments queued at `r1`, and the RTT rose. CUBIC's **HyStart** saw that and set `ssthresh = 88`.
  It left slow start *before* any packet was dropped.
- **HyStart's exit point varies.** It depends on the timing of the ACKs, so it moves from run to
  run. `ssthresh` was 88 in about half of our 16 runs, and anywhere from 28 to 167 in the rest (38
  in four runs in a row on another day).
- **`0.7 s – 1.3 s`: congestion avoidance.** `cwnd` now climbs much more slowly, from 96 to 123 (a
  peak of 114 to 123 in our runs). Meanwhile `r1`'s 100-packet queue fills, and `rtt_ms` reaches
  141 ms.
- **`1.5 s`: the first loss.** `r1`'s queue overflows. In our runs this happened between 1.1 and
  2.8 s: the earlier HyStart left slow start, the later. CUBIC cuts `cwnd` to ~70%
  (`123 × 0.7 ≈ 86`) and sets `ssthresh = 86` (83 to 86 in our runs).

```show
title: What the cwnd-log trace shows
text: Simulated, from the trace above. Step through the first two seconds of client1's upload.
tables:
  "cwnd-log":
    columns: [time, cwnd, ssthresh, rtt_ms]
    rows:
      - ["0.2", "10", "-", "53"]
simulate:
  - caption: Slow start doubles the window. In about five round trips cwnd reaches 87, well past the BDP of about 35 segments.
    send:
      - {path: [client1, r1, r2, server], label: "10 → 87", color: "#e8590c"}
    tables: {"cwnd-log": {set: [["0.4", "87", "-", "55"]]}}
  - caption: HyStart has set ssthresh to 88. Congestion avoidance grows cwnd slowly to 123, and the extra fills r1's 100-packet queue, so the RTT climbs to 141 ms.
    send:
      - {path: [client1, r1], label: "cwnd 123", color: "#e8590c"}
    ports: {r1:eth2: {text: queue 100/100, tone: bad}}
    tables: {"cwnd-log": {set: [["1.3", "123", "88", "141"]]}}
  - caption: The queue overflows and a packet is dropped. CUBIC cuts cwnd to about 70%, 123 × 0.7 ≈ 86, and sets ssthresh to 86.
    send:
      - {path: [client1, r1], label: segment, color: "#c92a2a", drop: queue full}
    ports: {r1:eth2: {text: draining, tone: warn}}
    tables: {"cwnd-log": {set: [["1.5", "86", "86", "118"]]}}
```

```show
title: The trace, line by line
text: Step through the sample run's cwnd-log output, one phase at a time.
simplifies: Five rows of the 8-second trace; the rows in between are left out.
scene: {type: terminal, host: client1, prompt: "#", from: "tcp-congestion-control-slow-start, cwnd-log on client1 (README sample run)"}
simulate:
  - caption: At 0.2 s the upload is still in slow start. cwnd is the initial 10 and there is no ssthresh yet.
    run:
      cmd: cwnd-log 8
      out: |2
         time  cwnd  ssthresh  rtt_ms
          0.2    10         -  52.523
      hl: {"10         -": info}
  - caption: A fifth of a second later cwnd is 87, well past the BDP of about 35 segments. HyStart saw the RTT rise and will set ssthresh.
    run:
      out: "  0.4    87         -  54.537"
      hl: {"87": warn}
  - caption: ssthresh is 88, so slow start is over and cwnd now grows slowly. The extra segments wait in r1's queue, and the RTT doubles to 111 ms.
    run:
      out: "  0.7    96        88 111.248"
      hl: {"88": ok, "111.248": warn}
  - caption: cwnd reaches 123 and the round trip 141 ms, with r1's 100-packet queue full.
    run:
      out: |2
          ...
          1.3   123        88 141.018
      hl: {"123": warn, "141.018": bad}
  - caption: The queue overflows. CUBIC cuts cwnd to about 70%, 123 × 0.7 ≈ 86, and sets ssthresh to 86.
    run:
      out: "  1.5    86        86 117.556"
      hl: {"86        86": bad}
```

```quiz
question: "The path's BDP is about 35 segments, yet cwnd reached 123 before the first loss. Where were the extra 88 segments?"
choices:
  - text: "Waiting in r1's 100-packet queue, which is why the RTT rose from 40 to 141 ms"
    correct: true
    why: "Anything in flight beyond the BDP can't go faster than the link; it queues at the bottleneck and adds delay."
  - text: "Lost and resent"
    why: "No loss happened until about 1.5 s; the queue absorbed them."
  - text: "In server's receive buffer, waiting to be read"
    why: "Data in the receive buffer has been acknowledged and is no longer in flight."
```

```quiz
question: "What made client1 leave slow start at a window of about 88, before any packet was lost?"
choices:
  - text: "HyStart saw the RTT rise above the base 40 ms and set ssthresh"
    correct: true
    why: "Rising delay means a queue is building; leaving early avoids the burst of drops pure doubling would cause."
  - text: "The receive window capped it at 88"
    why: "The receive window is far larger; ssthresh appearing in the trace is the sign of a slow-start exit."
  - text: "A duplicate ACK"
    why: "No loss happened at 0.4 s, so there were no duplicate ACKs."
```

## A bigger first flight

**Task 1.** Many web pages fit in a few dozen segments, so a bigger initial window saves round trips
on every new connection. Give `client1`'s route an initial window of 20, then capture the first
flight of a new upload:

```bash on:client1
ip route replace default via 192.168.1.1 initcwnd 20
timeout 5 tcpdump -n -i eth1 -c 40 'tcp port 5201 and greater 1000' 2>/dev/null | awk '{print $1}' > /tmp/t.txt &
sleep 0.5; iperf3 -c 192.168.2.10 -t 2 -b 20M >/dev/null; sleep 1
cut -c7-12 /tmp/t.txt | uniq -c | head -4
```

### What happened

The first line of output counts the full-size data segments that left within the same millisecond.
It now reads **20**, where it was 10 before.

So a raised `initcwnd` saves a full round trip on short transfers, which cuts page load time. The
cost is a bigger first burst into the first bottleneck queue along the path.

```show
title: initcwnd 20, a bigger first flight
text: Simulated, after Task 1. Step through the first round trip of a new upload.
tables:
  "client1: first round trip":
    columns: [initcwnd, segments before the first ACK]
    rows:
      - ["10 (default)", "10"]
simulate:
  - caption: Before Task 1, a new connection's first flight is 10 segments, and then client1 waits 40 ms for ACKs.
    send:
      - {path: [client1, r1, r2, server], label: "10 segments", color: "#e8590c"}
  - caption: With initcwnd 20 on the route, the first flight is 20 segments leaving in the same millisecond. A page of up to 20 segments now needs one round trip less.
    send:
      - {path: [client1, r1, r2, server], label: "20 segments", color: "#2b8a3e"}
    tables: {"client1: first round trip": {set: [["20 (route)", "20"]]}}
  - caption: The price is a bigger first burst into r1's queue, on every new connection, before client1 knows anything about the path.
    ports: {r1:eth2: {text: bigger burst, tone: warn}}
```

```quiz
question: "Why does raising initcwnd from 10 to 20 make short web pages load faster?"
choices:
  - text: "A page of 11 to 20 segments now fits in the first flight, saving a whole round trip"
    correct: true
    why: "Slow start would otherwise send 10, wait a round trip, then send the rest. On short transfers round trips, not bandwidth, decide the time."
  - text: "It doubles the link's bandwidth for new connections"
    why: "The link still carries 10 Mbit/s; only the first flight is bigger."
  - text: "It makes slow start double faster"
    why: "Slow start still doubles once per round trip; it just starts from 20."
```

## Summary

- The receive window protects only the receiver. The congestion window is the sender's second limit, and it
  protects the routers and links in between.
- A new connection knows nothing about its path, so it starts with 10 segments and doubles its window
  every round trip.
- Slow start ends at the slow-start threshold, at the first loss, or, with CUBIC on Linux, when HyStart
  sees the round trip getting longer.
- In your trace the window passed the path's bandwidth-delay product of about 35 segments. The extra
  segments waited in the router's queue, and the round trip grew from 40 to 141 ms.
- When the queue overflowed, CUBIC cut the window to about 70% and set the threshold to match.
- You raised the initial window on the client's route to 20 segments. That saves a round trip on short
  transfers, and it costs a bigger first burst into the bottleneck queue.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Congestion window (cwnd) | The sender's own limit on unacknowledged data, set by what the network seems able to carry | Why the congestion window exists |
| Congestion collapse | A severe fall in throughput under load, such as October 1986's fall from 32 kbit/s to 40 bit/s | Why the congestion window exists |
| Slow start | Doubling the window every round trip to find roughly what the path carries | Slow start, initcwnd, ssthresh and HyStart |
| Initial window (initcwnd) | The window a new connection starts with, 10 segments | Slow start, initcwnd, ssthresh and HyStart |
| Slow-start threshold (ssthresh) | The window size at which slow start gives way to congestion avoidance | Slow start, initcwnd, ssthresh and HyStart |
| HyStart | Hybrid Slow Start: leaving slow start early because the round trip is getting longer | Slow start, initcwnd, ssthresh and HyStart |
| Bandwidth-delay product (BDP) | The link's rate times the round-trip time: how much data fits in the pipe at once | Slow start, initcwnd, ssthresh and HyStart |

## Verify

```console
labctl check tcp-congestion-control-slow-start
```

## Security lens

- Congestion control is voluntary. A sender that ignores it, or a client that cheats by acknowledging
  data it hasn't received yet ("optimistic ACKs"), can push a sender faster than the network allows
  ([Savage et al., 1999](https://homes.cs.washington.edu/~tom/pubs/CCR99.html)).
- Notice it: one flow holding the queue full while others back off; `tc -s qdisc show dev eth2` on
  `r1` shows the drops, and a capture shows which flow keeps sending.
- Stop it: per-flow queuing on the router (`tcp-queues-ecn`) protects other flows from one that
  misbehaves.

## Further consideration

1. A content network raises its initial window to 50 segments. Who gains, and who pays for it?
2. Why is it safer for a sender to learn the network's capacity by probing than to be told it?

## Reference

- [RFC 5681 §3.1](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.1): slow start, cwnd and ssthresh; at most one segment per ACK in slow start
- [RFC 5681 §4.1](https://www.rfc-editor.org/rfc/rfc5681.html#section-4.1): restarting after an idle period
- [RFC 6928](https://www.rfc-editor.org/rfc/rfc6928.html): increasing TCP's initial window; §4 the 4 KB window that lasted a decade, §5.2 the growth of web objects, §6 the disadvantages
- [RFC 9406](https://www.rfc-editor.org/rfc/rfc9406.html): HyStart++, conservative slow start (CSS_ROUNDS = 5), and why plain slow start overshoots (§1)
- Savage, Cardwell, Wetherall and Anderson, ["TCP Congestion Control with a Misbehaving Receiver"](https://homes.cs.washington.edu/~tom/pubs/CCR99.html), ACM SIGCOMM Computer Communication Review 29(5), 1999: optimistic ACKing
- [RFC 3465](https://www.rfc-editor.org/rfc/rfc3465.html): Appropriate Byte Counting
- [Jacobson and Karels, "Congestion Avoidance and Control" (1988)](https://ee.lbl.gov/papers/congavoid.pdf): the 1986 collapse and slow start; the name's origin (footnote 2); starting the ACK clock
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `initcwnd` and `initrwnd`
- [ip-tcp_metrics(8)](https://man7.org/linux/man-pages/man8/ip-tcp_metrics.8.html): the per-destination metrics cache
- [Linux tcp_cubic.c](https://github.com/torvalds/linux/blob/master/net/ipv4/tcp_cubic.c): HyStart, leaving slow start on rising delay
- [Linux `tcp_cubic.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_cubic.c?h=v6.8): `hystart_low_window` 16, `HYSTART_MIN_SAMPLES` 8, delay threshold min RTT ÷ 8 clamped to 4–16 ms, ACK-train threshold, `hystart` and `hystart_detect` parameters
- [Linux `tcp_cong.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_cong.c?h=v6.8): `tcp_slow_start()` grows `cwnd` by segments acknowledged
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_slow_start_after_idle`, `tcp_no_ssthresh_metrics_save`
