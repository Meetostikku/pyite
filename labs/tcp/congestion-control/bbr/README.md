# BBR: a model instead of a loss signal

## Introduction

**The problem.** Reno and CUBIC, the loss-based algorithms of `tcp-congestion-control-aimd`, find a
link's limit by filling the router's queue until it overflows. Loss is their signal, so a full queue,
and the delay it brings, is the price of finding the limit, and a link that loses packets to noise
looks to them like a full one. *Concepts for this lab* puts numbers on both costs.

**Where it came from.** Bottleneck Bandwidth and Round-trip propagation time (BBR) measures the path
instead. **Whose ideas BBR builds on.** The authors thank Len Kleinrock for his work on the theory underlying
congestion control, and Larry Brakmo for pioneering the Vegas algorithms, which they say presaged many
elements of BBR ([BBR draft,
Acknowledgments](https://datatracker.ietf.org/doc/html/draft-ietf-ccwg-bbr-04)).

**Where this lab fits.** This is the last of three labs in the congestion-control series, after
`tcp-congestion-control-slow-start` and `tcp-congestion-control-aimd`. The queue series comes next,
starting with `tcp-queues-ecn-bufferbloat`, and looks at the same queue from the router's side.

## Before you start

- `tcp-congestion-control-aimd`: additive increase, multiplicative decrease (AIMD), Reno and CUBIC, and
  how a loss-based sender fills the router's queue.
- The slow-start lab earlier in this series: the congestion window, and reading the cwnd-log trace.

## Scenario

Reno and CUBIC both find the link's limit by filling `r1`'s queue until it overflows. You saw the
cost in the last lab: the round trip grew from 40 ms to 140 ms. In this lab `client2` switches to
Bottleneck Bandwidth and Round-trip propagation time (BBR), which tries to find the limit without
filling the queue, and then you'll see how it gets on with Reno.

## Concepts for this lab

In `tcp-congestion-control-aimd` you saw the loss-based algorithms, Reno and CUBIC, fill the
router's queue on purpose until it overflows. (For the full comparison, see
`tcp-reading-congestion`.) That has two costs:

- **High throughput means high delay.** Loss is their signal, so they keep growing the window until a
  queue overflows. Deep buffers then make a long queue ("bufferbloat").
- **Random loss hurts.** On a link that loses packets to noise, they read every loss as congestion
  and their throughput collapses. The BBR draft's example: with 1% loss on a 100 ms path, a
  loss-based sender can sustain at most about 3 Mbit/s
  ([BBR draft §1](https://datatracker.ietf.org/doc/html/draft-ietf-ccwg-bbr-04#section-1)).

### BBR's model: `BtlBw` and `RTprop`

**The gist.** Instead of pushing until something breaks, BBR measures the pipe and sends at the
rate it measured. **Bottleneck Bandwidth and Round-trip propagation time (BBR)** was published by Google
authors in 2016 ([Cardwell et al., 2016](https://research.google/pubs/bbr-congestion-based-congestion-control-2/)).
Its first version, BBRv1, does not treat packet loss as its congestion signal. It builds a model of the
path from two measurements it keeps taking:

- **Bottleneck bandwidth (`bw` / `BtlBw`):** the highest delivery rate seen over the last ~10 round
  trips. BBR works it out from how fast bytes are acknowledged.
- **Minimum round-trip time (`mrtt` / `RTprop`):** the lowest round-trip time (RTT) seen in the last
  10 seconds. That stands for the path's delay with the queue empty.

Multiply them (`bw × mrtt`) and you get the **bandwidth-delay product (BDP)**, the data that fits in
the pipe. BBR uses the model in two ways:

- It **paces** packets: it spaces them evenly at `bw`, scaled by a **pacing gain**.
- It caps data in flight at `cwnd_gain × BDP`. In cruise that is typically `2 × BDP`, so delayed
  acknowledgments (ACKs) don't stall the pipe.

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

**What changed since 1988?** BBR's own specification says loss-based control worked well for many
years because it was well matched to the range of bandwidth-delay products then common. It names two
problems today. With shallow buffers, a brief burst causes loss even though the link is lightly used.
With deep last-mile buffers, loss-based senders fill them and cause bufferbloat. In numbers: to
hold 10 Gbit/s over a 100 ms round trip, CUBIC needs a loss rate below 0.000003%, more than 40
seconds between losses ([BBR draft
§1](https://datatracker.ietf.org/doc/html/draft-ietf-ccwg-bbr-04#section-1)).

**What measuring costs.** In steady state BBR periodically sends faster for a moment to probe for more capacity, then
slower to drain any queue that probing built. When needed it also briefly lowers its rate to probe
for a lower minimum round-trip time ([BBR draft
§3.3](https://datatracker.ietf.org/doc/html/draft-ietf-ccwg-bbr-04#section-3.3)). Those are what
two of the states below are for.

### BBR's four-state cycle

BBR moves through four states. The gains and timers below are BBRv1's, as in Linux's tcp_bbr.c
([v6.8](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/tcp_bbr.c)); the BBRv3 draft uses
different values (for example a ProbeRTT interval of 5 seconds):

1. **Startup: find the rate.** BBR paces at `2.89×` its estimate, which doubles the sending rate
   every RTT. When the delivery rate stops growing for three rounds, the bottleneck is full.
2. **Drain: empty the queue.** BBR paces at `1 / 2.89×` to empty the queue Startup built.
3. **ProbeBW (cruise): hold the rate, and check it.** BBR cycles through 8 RTTs of pacing gains:
   `1.25, 0.75, 1, 1, 1, 1, 1, 1`. The 25% faster round looks for new bandwidth. The 25% slower one
   drains any queue that probe created.
4. **ProbeRTT: re-measure the empty path.** If 10 seconds pass without a new minimum RTT, BBR drops
   `cwnd` to 4 segments for 200 ms. Queues drain, and it can measure `mrtt` again.

<details class="deeper"><summary>Going deeper: pacing, and where Linux does it</summary>

Reno and CUBIC send a burst whenever ACKs open the window. BBR instead spaces packets in time at its
pacing rate: at 9.7 Mbit/s a 1,500-byte packet leaves every 1.24 ms. Linux implements pacing in one of
two places:

- the **`fq` queueing discipline** (`tc qdisc replace dev eth1 root fq`), which holds each socket's
  packets until their departure time. BBR's pacing was first handled by `fq` for performance;
- **the Transmission Control Protocol (TCP) stack's own pacing timer**, used automatically since
  Linux 4.13 (2017) when no fq is installed, the commit that added it says it does not account for header sizes, and fq does.

`ss -ti` prints the result as `pacing_rate` (and `delivery_rate`, the latest sample). BBR sets the
pacing rate to `pacing_gain × bw`, so in Startup it is 2.89 times the estimate and in the ProbeBW
drain phase 0.75 times. Without pacing, BBR's model would still be right but its packets would
arrive at the bottleneck in bursts and build exactly the queues it tries to avoid.

</details>

```show
title: ProbeBW's eight-round cycle, and ProbeRTT
text: Step through one ProbeBW cycle and the ProbeRTT that follows, read from ss on client2 in a real upload.
simplifies: "A throwaway run of this lab: client2 uploads alone with BBR, and ss -tni is sampled about every 10 ms. One cycle of the many is shown; the six cruise round trips are one column."
scene:
  type: lanes
  from: "tcp-congestion-control-bbr, ss -tni on client2 every ~10 ms during iperf3 (throwaway run, Dec 20)"
  lanes: [{gain: pacing gain}, {cwnd: cwnd (segments)}, {when: seconds in}]
  slots: [{up: probe up (1 RTT)}, {down: drain (1 RTT)}, {cruise: cruise (6 RTTs)}, {rtt: "re-measure (ProbeRTT)"}]
simulate:
  - caption: Probe up. For one round trip client2 paces 25% above its 9.63 Mbit/s estimate. The bottleneck is already full, so the delivery rate can't rise; the extra waits in r1's queue.
    pins: {now: up}
    mark: {gain.up: {text: "1.25", tone: warn}, cwnd.up: "80", when.up: "1.13"}
  - caption: Drain. The next round trip paces 25% below the estimate, emptying what the probe queued.
    pins: {now: down}
    mark: {gain.down: {text: "0.75", tone: ok}, cwnd.down: "78", when.down: "1.19"}
  - caption: Cruise. About 0.25 s, six round trips of 41 ms, at exactly the estimate. Then the cycle repeats; this run went through it about 26 times before ProbeRTT.
    pins: {now: cruise}
    mark: {gain.cruise: "1", cwnd.cruise: "78", when.cruise: "1.23 to 1.48"}
  - caption: ProbeRTT. About 10 seconds after the last new minimum RTT, cwnd drops to 4 segments so every queue drains, and mrtt is measured again, 42.6 ms. A quarter second later client2 is back in ProbeBW with cwnd 80.
    pins: {now: rtt}
    mark: {gain.rtt: "1", cwnd.rtt: {text: "4", tone: warn}, when.rtt: "10.22 to 10.47"}
```

### BBRv1 versus loss-based flows

Linux's default `bbr` module, as in the 6.8 kernel this lab runs, is **BBRv1**. It does not cut its pacing rate when a packet is lost.
So when it shares a bottleneck with Reno or CUBIC, the result depends heavily on the **router's
buffer depth**:

| Buffer | What happens |
|---|---|
| Deep (more than 2 × BDP) | Reno fills the queue until BBR hits its `2 × BDP` inflight cap. In this lab's runs the two ended up with shares of a similar size. |
| Shallow (less than one BDP) | Frequent drops hammer Reno's `cwnd` down. BBRv1 keeps pacing at its measured bandwidth and takes nearly the whole link. |

BBRv3, the version in the current IETF draft, addresses this by bounding its data in flight
when loss in a probing round exceeds a threshold (2% by default), and by treating marks from
Explicit Congestion Notification (ECN) as congestion on connections that use ECN
([BBR draft](https://datatracker.ietf.org/doc/html/draft-ietf-ccwg-bbr-04)).

<details class="deeper"><summary>Going deeper: what BBRv1 does on loss, and what v3 changes</summary>

**BBRv1 isn't completely blind to loss.** During fast recovery Linux's `tcp_bbr.c` applies packet
conservation for the first round trip (send one new packet per packet delivered), then returns to
its model. It also has a **policer detector**: if it sees heavy loss (about 20%) while the delivery
rate stays oddly constant, it concludes a traffic policer is dropping everything above a fixed rate,
and paces at that long-term rate for 48 round trips. What it never does is cut its rate because a
packet was dropped, which is the behavior this lab's shallow-queue result shows.

**Known side effects of v1.** A reproduction study (Jaeger et al., 2019) found that BBRv1 has high
retransmission rates in shallow buffers, because it does not read loss as congestion, and that
with several flows, groups with a longer RTT claimed a bigger share overall. Reno's bias runs the
other way: Request for Comments (RFC) 9438 §3.3 says its throughput favors the shorter RTT.

**BBRv3** (the IETF draft `draft-ietf-ccwg-bbr`) keeps the model and adds bounds on data in
flight learned from loss: if the loss rate in a probing round exceeds LossThresh (2% by default),
it records the in-flight level as a long-term ceiling (`inflight_longterm` in the draft, `inflight_hi` in Google's v3 code) and stays below it.
ProbeBW is split into explicit `DOWN`, `CRUISE`, `REFILL` and `UP` phases. Mainline Linux ships v1 as `bbr`: Google's BBR repository
lists the mainline kernel's tcp_bbr.c under "v1 releases" and publishes v3 on a separate branch
([google/bbr](https://github.com/google/bbr)).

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
  - caption: Deep queue, 100 packets, about three BDPs. Reno grows until the queue overflows, filling it; BBR's inflight cap of 2 × BDP limits what it claims. The split varies from run to run.
    send:
      - {path: [client1, r1, r2, server], label: Reno fills queue, color: "#e8590c"}
      - {path: [client2, r1, r2, server], label: BBR capped, color: "#1c7ed6", at: 0.3}
    ports: {r1:eth2: {text: limit 100 · full, tone: warn}}
    tables: {"r1 queue and shares": {set: [["100 packets", "2.2–5.4 Mbit/s", "4.0–7.1 Mbit/s"]]}}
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

Compare that with CUBIC in the last lab. BBR filled the 10 Mbit/s link with **zero
retransmissions** and a flat `cwnd`, with no sawtooth. Its RTT stayed near 50 ms instead of 140 ms,
almost 90 ms less queueing delay.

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
client1 (Reno):  5.20 Mbits/sec   receiver
client2 (BBR):   4.23 Mbits/sec   receiver
```

In that run Reno came out slightly ahead, and another gave 5.42 and 4.03. But the split swings a lot
from run to run. Four later runs gave Reno 2.22 to 4.92 Mbit/s and BBR 4.50 to 7.14, with BBR ahead
in three of them.

To see why, look at `r1`'s queue and at both senders halfway through, seven seconds into the
15-second run:

```bash on:r1
tc -s qdisc show dev eth2
```

```text
 Sent 8363498 bytes 5557 pkt (dropped 93, overlimits 0 requeues 0)
 backlog 125662b 83p requeues 0
```

```text
client1 (ss -tni):  reno ... rtt:115.656/1.423 ... cwnd:54
client2 (ss -tni):  bbr:(bw:4700648bps,mrtt:42.866,pacing_gain:1,cwnd_gain:2) ... rtt:116.422/2.421 ... cwnd:46
```

(These are the data connections only; `ss` also lists `iperf3`'s control connections.)

**The queue is nearly full.** `backlog ... 83p` means `r1`'s netem, the Linux network emulator that
makes this WAN slow, holds 83 of its 100 packets. The packets in its delay line count too. A second
later it held 96. `dropped 93` counts every packet the queue has dropped since the lab started.

**Both senders wait in it.** Both see a round trip of about 116 ms, though the empty path is 40 ms.
So 76 ms of each round trip is waiting in that queue. Reno keeps it full, because loss is its
congestion signal.

**Each share is window ÷ round trip.** Each sender gets roughly what it has in flight divided by
the round trip:

- Reno: 54 segments × 1,448 bytes × 8 ÷ 0.1157 s ≈ 5.4 Mbit/s.
- BBR: 46 × 1,448 × 8 ÷ 0.1164 s ≈ 4.6 Mbit/s.

**Why BBR stops there.** BBR's `bw` already says `4.70` Mbit/s, its measured share. Its window is
held near `cwnd_gain` × `bw` × `mrtt`. That cap is built on the 42.9 ms empty-path RTT it remembers,
not the 116 ms it actually sees. BBR never pushes the queue to find more, so in this run it settled
just below Reno.

In a run where BBR came out ahead, `ss` halfway through showed BBR with `bw:8783344bps` and
`cwnd:74` at a 64 ms round trip, and Reno with `cwnd:15` at 134 ms. BBR's estimate, and so its cap,
had started higher. Your numbers will differ. Now try a shallow queue.

### What if: a shallow queue

Cut `r1`'s queue to 15 packets (less than half the 35-segment BDP), run both uploads again, then put
it back:

```bash on:r1
tc qdisc change dev eth2 root netem delay 20ms rate 10mbit limit 15
```

```text
client1 (Reno):  69.7 Kbits/sec   receiver
client2 (BBR):   6.97 Mbits/sec   receiver
```

That run; another gave Reno 0.28 Mbit/s and BBR 6.69. Halfway through:

```text
r1:       backlog 21196b 14p
client1:  reno ... rtt:42.421/0.482 ... cwnd:1 ... retrans:1/60
client2:  bbr:(bw:7794600bps,mrtt:41,pacing_gain:1,cwnd_gain:2) ... rtt:42.476/0.617 ... cwnd:66 ... retrans:5/468
```

The queue is full at 14 of its 15 packets. Yet the round trip is only 42 ms, barely above the empty
path's 40. Why? netem's `limit` counts every packet it holds while doing the delay (tc-netem(8)).
So the 20 ms delay line itself uses most of the 15, and almost nothing can wait beyond it.

Now compare the senders. Reno's window is down to `1` segment, with 60 segments retransmitted so far.
BBR has retransmitted 468, far more. But BBR doesn't treat loss as a reason to slow down: its `bw`
says 7.79 Mbit/s, and it keeps pacing at that.

```bash on:r1
tc qdisc change dev eth2 root netem delay 20ms rate 10mbit limit 100
```

With a shallow queue, drops happen constantly. Reno halves `cwnd` on every drop and collapses to
almost nothing. BBRv1 ignores the drops, keeps pacing at its measured rate, and claims the link.

So neither buffer size guarantees a fair share between BBRv1 and loss-based flows. For that, the
router itself has to keep flows apart.

```show
title: "Reno and BBR on one bottleneck, deep and shallow queue"
text: Simulated, from the deep- and shallow-queue runs above. Numbers from one run of each experiment; the split varies a little per run.
tables:
  "r1 eth2 queue":
    columns: [queue limit, backlog, RTT seen]
    rows:
      - [100 packets, "-", "-"]
  "share of 10 Mbit/s":
    columns: [sender, deep queue, shallow queue]
    rows:
      - [client1 · Reno, "-", "-"]
      - [client2 · BBR, "-", "-"]
start:
  ports: {r1:eth2: {text: "limit 100", tone: info}}
simulate:
  - caption: "Both upload at once through r1's 100-packet queue. Reno grows its window until the queue overflows, so the queue sits 83 to 96 packets deep and both see a 116 ms round trip, 40 ms of path and 76 ms of waiting."
    send:
      - {path: [client1, r1, r2, server], label: "Reno · cwnd 54", color: "#1c7ed6"}
      - {path: [client2, r1, r2, server], label: "BBR · cwnd 46", color: "#e8590c", at: 0.3}
    ports: {r1:eth2: {text: "83p queued", tone: warn}}
    tables: {"r1 eth2 queue": {set: [[100 packets, "83–96 packets", "116 ms"]]}}
  - caption: "Each gets about window ÷ RTT: Reno 5.20 Mbit/s, BBR 4.23. BBR's cap is built on the 42.9 ms empty-path RTT, so it won't push the queue for more."
    tables: {"share of 10 Mbit/s": {set: [[client1 · Reno, "5.20 Mbit/s", "-"], [client2 · BBR, "4.23 Mbit/s", "-"]]}}
  - caption: "The queue is cut to 15 packets, hardly more than the 20 ms delay line itself. It overflows constantly: every few round trips both senders lose packets."
    ports: {r1:eth2: {text: "limit 15 · full", tone: bad}}
    send:
      - {path: [client1, r1], label: "Reno segment", color: "#1c7ed6", drop: "queue full"}
      - {path: [client2, r1], label: "BBR segment", color: "#e8590c", drop: "queue full", at: 0.3}
    tables: {"r1 eth2 queue": {set: [[15 packets, "14 packets", "42 ms"]]}}
  - caption: "Reno halves on each loss and ends with a window of 1 segment. BBRv1 retransmits (468 so far) but keeps pacing at its measured 7.79 Mbit/s."
    send:
      - {path: [client2, r1, r2, server], label: "BBR · paced", color: "#e8590c"}
    tables: {"share of 10 Mbit/s": {set: [[client1 · Reno, "5.20 Mbit/s", "69.7 kbit/s"], [client2 · BBR, "4.23 Mbit/s", "6.97 Mbit/s"]]}}
```

```show
title: Reno's upload on the WAN
text: Live. Run both uploads while the card is active; compare with the card "BBR measures the pipe" above (port 5202).
live:
  link: r1:eth2
  filter: tcp port 5201
  label: "Reno"
  color: "#1c7ed6"
```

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
question: "In the run shown with the deep 100-packet queue, why did BBR get slightly less than Reno?"
choices:
  - text: "Reno fills the deep queue, and BBR's 2 × BDP inflight cap stops it from claiming more"
    correct: true
    why: "Queued Reno packets raise the RTT BBR sees; with its window capped, BBR's share stays modest."
  - text: "BBR backs off whenever it sees a loss"
    why: "BBRv1 doesn't cut its rate on loss; the cap on what it keeps in flight is what limits it."
  - text: "Reno's packets are smaller, so more of them fit in the queue"
    why: "Both use full-size segments; the queue holds whatever arrives."
```

## Summary

- Loss-based senders find the limit by overflowing a queue. That costs delay when buffers are deep, and
  throughput when losses have nothing to do with congestion.
- BBR measures two things instead: the highest recent delivery rate and the lowest recent round trip.
  Their product is the bandwidth-delay product, its estimate of what the pipe holds.
- BBR paces packets at the measured rate and caps the data in flight, typically at twice the
  bandwidth-delay product.
- It cycles through four states: Startup finds the rate, Drain empties the queue, ProbeBW holds the rate
  and checks it, and ProbeRTT measures the empty path again.
- Alone on the link, BBR filled 10 Mbit/s with no retransmissions and a round trip near 50 ms, where
  CUBIC had reached 140 ms.
- Sharing with Reno depends on the buffer. In the deep queue the shares were of a similar size and swung
  from run to run; in the shallow queue BBRv1 took nearly the whole link.
- No buffer size guarantees a fair share between BBRv1 and loss-based flows. The router has to keep the
  flows apart.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Bottleneck bandwidth (BtlBw) | The highest delivery rate seen over about the last 10 round trips | BBR's model |
| Minimum round-trip time (RTprop) | The lowest round trip seen in the last 10 seconds, standing for the path with its queue empty | BBR's model |
| Pacing | Spacing packets evenly in time at a chosen rate, instead of sending them in bursts | BBR's model |
| Pacing gain | The factor BBR applies to its measured rate, for example 1.25 to probe or 0.75 to drain | BBR's four-state cycle |
| Inflight cap | The most data BBR keeps in flight, typically twice the bandwidth-delay product | BBR's model |
| ProbeBW | The cruising state, which cycles through eight round trips of pacing gains | BBR's four-state cycle |
| ProbeRTT | A short drop to 4 segments that lets queues drain, so the minimum round trip can be measured again | BBR's four-state cycle |
| BBRv1 | The version in Linux's default module; it does not cut its pacing rate when a packet is lost | BBRv1 versus loss-based flows |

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
   what would you check before switching a whole data center over?
2. Both results above were "unfair" in opposite directions. What would a router have to do to make
   the share fair regardless of what the senders run?

## Reference

- [draft-ietf-ccwg-bbr](https://datatracker.ietf.org/doc/draft-ietf-ccwg-bbr/): BBR congestion control, the bandwidth and min-RTT model and its phases; BBRv3's `LossThresh` 2%, `inflight_longterm`, and ProbeBW's DOWN, CRUISE, REFILL and UP phases
- [Cardwell et al., "BBR: Congestion-Based Congestion Control", ACM Queue 14(5), 2016](https://research.google/pubs/bbr-congestion-based-congestion-control-2/): the original design and its publication year
- Jaeger, Scholz, Raumer, Geyer and Carle, ["Reproducible Measurements of TCP BBR Congestion Control"](https://www.net.in.tum.de/fileadmin/bibtex/publications/papers/ComCom-2019-TCP-BBR.pdf), Computer Communications, 2019: v1's retransmissions in shallow buffers and RTT bias
- [RFC 9438 §3.3](https://www.rfc-editor.org/rfc/rfc9438.html#section-3.3): Reno's throughput ratio between flows of different RTTs
- [google/bbr](https://github.com/google/bbr): mainline tcp_bbr.c is listed as v1; v3 is published separately
- [RFC 5681 §3](https://www.rfc-editor.org/rfc/rfc5681.html#section-3): Reno, for the comparison
- [Linux tcp_bbr.c](https://github.com/torvalds/linux/blob/master/net/ipv4/tcp_bbr.c): BBRv1 as shipped, recovery and the policer detector
- [Linux `tcp_bbr.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_bbr.c?h=v6.8): `bbr_high_gain` 2.885, ProbeBW gains 5/4 and 3/4, `bbr_lt_loss_thresh` 50/256 (about 20%), `bbr_lt_bw_max_rtts` 48
- [Linux commit 218af599fa63, "tcp: internal implementation for pacing"](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/commit/?id=218af599fa635b107cfe10acf3249c4dfe5e4123), May 2017: TCP's own pacing timer when `fq` is absent
- [Kernelnewbies, Linux 4.13](https://kernelnewbies.org/Linux_4.13): release containing TCP internal pacing
- [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html) and [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `tcp_congestion_control` and the `bbr:` fields
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): the network emulator; `limit` is the most packets the qdisc may hold when doing delay
- [tc-fq(8)](https://man7.org/linux/man-pages/man8/tc-fq.8.html): the fair-queue scheduler that paces packets
- Live output from this lab (Linux 6.8): `tc -s qdisc` backlog and `ss -tni` for both senders halfway through the deep- and shallow-queue runs, and the iperf3 results of each
- [draft-ietf-ccwg-bbr-04](https://datatracker.ietf.org/doc/html/draft-ietf-ccwg-bbr-04), October 2025: §1 why loss-based control struggles with shallow and deep buffers, the 0.000003% and 1% loss examples, and BBRv3's ECN and 2% loss handling; §3.3 the probing states; Acknowledgments, Kleinrock and Brakmo
