# AIMD: Reno's sawtooth and CUBIC's curve

## Scenario

Slow start finds roughly how much the link takes. After that, a sender has to keep testing, because
other traffic comes and goes. In this lab you switch `client1` to the classic rule, Reno, watch its
window, then let it share the link with `client2`, which uses Linux's default, CUBIC.

## Concepts for this lab

In `tcp-congestion-control-slow-start` you watched slow start double the congestion window (`cwnd`)
until it hit the slow-start threshold (`ssthresh`) or a loss (see `tcp-reading-congestion` for the
full overview). Once out of slow start, Transmission Control Protocol (TCP) enters **congestion
avoidance** — where Reno and CUBIC take very different shapes.

### Reno and AIMD (Request for Comments (RFC) 5681 §3)

Classic **Reno** governs congestion avoidance with **Additive Increase, Multiplicative Decrease
(AIMD)**:

- **Additive increase:** for every round-trip time (RTT) without loss, grow `cwnd` by **+1 segment**
  (roughly `1 / cwnd` per acknowledgement (ACK)).
- **Multiplicative decrease:** on a loss signalled by duplicate ACKs (fast recovery), set
  `ssthresh = cwnd / 2` and cut `cwnd` to **50%**. (On a full retransmission timeout, `cwnd` resets
  all the way to 1 segment.)

Over time, `cwnd` draws a **sawtooth** — and the loss at the tip of every tooth is not a fault, it
is how a loss-based algorithm detects that the router's queue has overflowed. Halving is what makes
AIMD fair (Chiu & Jain, 1989): if flow A holds 80 segments and flow B holds 20, adding 1 per RTT
keeps the gap at 60, whereas halving drops them to 40 and 10, cutting the gap in half to 30.
Repeated cycles pull competing flows toward equal shares.

Reno's flaw is scale: on a 10 Gbit/s, 100 ms link (bandwidth-delay product (BDP) ≈ 86,000 segments), adding 1 segment per
100 ms after a halving takes over an hour to climb back.

### CUBIC: wall-clock growth (RFC 9438 §4)

**CUBIC**, Linux's default congestion control, fixes Reno's high-BDP recovery while staying
loss-based:

- On loss, CUBIC remembers the peak window `W_max` and cuts `cwnd` to **70%** (`β = 0.7`) instead
  of 50%.
- It then grows `cwnd` as a cubic function of **time `t` since the last loss** (`W(t) = C(t − K)³ +
  W_max`): rapidly at first (**concave** phase), flattening into a plateau near `W_max` where it
  spends most of its time near link capacity, then curving upward (**convex** phase) to probe for
  more bandwidth.
- Because growth depends on wall-clock time rather than RTT count, long paths recover quickly. On
  short, low-BDP paths like our 10 Mbit/s Wide Area Network (WAN), CUBIC uses a **TCP-friendly
  region** that matches Reno's rate so it shares fairly with older Reno flows.

```mermaid
flowchart TD
  P["Queue overflows at W_max"] --> R1["client1 (Reno): cut cwnd to 50%"]
  R1 --> R2["Linear climb: +1 seg / RTT"]
  R2 --> R3["Next loss → 50% cut<br/>(sawtooth)"]
  P --> C1["client2 (CUBIC): cut cwnd to 70%"]
  C1 --> C2["Concave climb → plateau near W_max"]
  C2 --> C3["Convex probe past W_max<br/>(driven by wall-clock time t)"]
```

## Before you start

- `tcp-congestion-control-slow-start`: cwnd, slow start and ssthresh.

## Add a little, halve on loss

```mermaid
flowchart TD
  A["cwnd = W"] --> B{"loss in this<br/>round trip?"}
  B -->|no| C["cwnd = cwnd + 1"]
  C --> B
  B -->|yes| D["cwnd = cwnd / 2"]
  D --> B
```

```show
title: Add one per round trip, halve on loss
text: "Simulated. Live: start the upload in Task 1 while the card runs."
live:
  link: r1:eth2
  filter: tcp port 5201
tables:
  "client1: cwnd":
    columns: [moment, cwnd]
    rows:
      - [now, W]
simulate:
  - caption: A round trip with no loss. client1 adds one segment to its window.
    send:
      - {path: [client1, r1, r2, server], label: "W segments", color: "#e8590c"}
      - {path: [server, r2, r1, client1], label: "all ACKed", color: "#c2255c", at: 0.9}
    tables: {"client1: cwnd": {set: [[now, W + 1]]}}
  - caption: And another. The window creeps up, and so does r1's queue.
    send:
      - {path: [client1, r1, r2, server], label: "W+1 segments", color: "#e8590c"}
    tables: {"client1: cwnd": {set: [[now, W + 2]]}}
    ports: {r1:eth2: {text: "queue full", tone: bad}}
  - caption: The queue overflows and r1 drops a segment. That loss is the only sign Reno gets.
    send:
      - {path: [client1, r1], label: "segment", color: "#e8590c", drop: "queue full"}
  - caption: client1 learns of the loss and halves its window. The queue drains, and the climb starts again.
    send:
      - {path: [server, r2, r1, client1], label: "dup ACKs", color: "#c2255c"}
    tables: {"client1: cwnd": {set: [[now, (W + 2) / 2]]}}
    ports: {r1:eth2: {text: "queue draining", tone: ok}}
```

**Task 1.** Switch `client1` to Reno, then upload for 12 seconds and log the window:

```bash on:client1
sysctl -w net.ipv4.tcp_congestion_control=reno
iperf3 -c 192.168.2.10 -t 12 -b 20M | tail -4 &
cwnd-log 12; wait
```

**Predict:** the window peaks near 117 segments. Where will it restart after a loss, and how many
seconds will it take to climb back, at one segment per round trip of about 100 ms?

### What happened

```text
 time  cwnd  ssthresh  rtt_ms
  0.8   117       117 126.061
  1.3    61        58  72.626
  1.7    66        58  78.528
  ...
  7.1   116        58 139.051
  7.5    59        59 131.056
```

Look at how every column moves in lockstep:

- `0.8 s → 1.3 s`: `r1`'s 100-packet queue overflowed at `cwnd = 117` (35 BDP segments on the wire +
  ~82 queued). Reno cut `ssthresh` to `58` (half of 117) and halved `cwnd`.
- `1.3 s → 7.1 s`: as `cwnd` climbed linearly by 1 segment per RTT (`61 → 66 → ... → 116`), `rtt_ms`
  climbed right alongside it from 73 ms to 139 ms as `r1`'s queue refilled.
- `7.5 s`: queue overflow again, and `cwnd` halved back to `59`. Each sawtooth took ~60 round trips
  (~6 seconds).

## CUBIC: growth by the clock

**Predict:** now both clients upload at once, `client1` with Reno, `client2` with CUBIC. Will they
share the link equally?

```bash on:client1
iperf3 -c 192.168.2.10 -t 15 -b 20M | grep -E 'sender|receiver'
```

```bash on:client2
iperf3 -c 192.168.2.10 -p 5202 -t 15 -b 20M | grep -E 'sender|receiver'
```

Start them within a second of each other (or run both uploads from **Tests**).

### What happened

```text
client1 (Reno):   4.37 Mbits/sec   receiver
client2 (CUBIC):  5.13 Mbits/sec   receiver
```

Close to half of the 10 Mbit/s link each. On this short, low-BDP path, CUBIC operates in its
TCP-friendly region and behaves closely like Reno so it does not push older senders aside. Both
flows react to the same queue-overflow drops at `r1`, and AIMD pulls their shares together.

## Verify

```console
labctl check tcp-congestion-control-aimd
```

## Security lens

- AIMD's fairness assumes every sender follows the rules. One that never halves (some "download
  accelerators" did) takes most of the link from everyone who does.
- Notice it: one flow keeps its rate while others collapse after each loss; per-flow counters on the
  router (`tc -s` on a per-flow queue) show it.
- Stop it: a router that gives each flow its own queue (`tcp-queues-ecn`) enforces fairness instead
  of trusting the senders.

## Further consideration

1. AIMD shares fairly per *connection*. A browser opens six connections to one site. What does that
   do to the person next to you, and what would be fairer?
2. Reno reads every loss as congestion. On a radio link that loses packets to noise, what happens to
   its window, and what could a sender do differently?

## Reference

- [RFC 5681 §3](https://www.rfc-editor.org/rfc/rfc5681#section-3): congestion avoidance and fast recovery (Reno)
- [RFC 9438 §4](https://www.rfc-editor.org/rfc/rfc9438#section-4): CUBIC's window function, β = 0.7
- Chiu and Jain, "Analysis of the increase and decrease algorithms for congestion avoidance in computer networks", Computer Networks and ISDN Systems 17(1), 1989: why AIMD converges on fairness
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_congestion_control`
