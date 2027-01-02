# AIMD: Reno's sawtooth and CUBIC's curve

## Introduction

**The problem.** In `tcp-congestion-control-slow-start` you watched slow start double the congestion window (`cwnd`).
It stopped at the slow-start threshold (`ssthresh`) or at a loss. (For the full overview, see
`tcp-reading-congestion`.) After slow start, Transmission Control Protocol (TCP) moves into
**congestion avoidance**. This is where Reno and CUBIC behave very differently. Both must keep testing a link whose
spare capacity changes as other traffic comes and goes, and still share it fairly.

**Where it came from.** Reno's rule is Additive Increase, Multiplicative Decrease (AIMD). **Credit for the scheme.** Jacobson and Karels gave credit for additive increase and multiplicative
decrease: they had copied the scheme after hearing Raj Jain present it ([Jacobson and Karels,
1988](https://ee.lbl.gov/papers/congavoid.pdf)).

**CUBIC's authors.** CUBIC was described in a 2008 paper by Sangtae Ha, Injong Rhee and Lisong Xu, as the
header of Linux's own source file notes.

**Where this lab fits.** This is the second of three labs in the congestion-control series. It
follows `tcp-congestion-control-slow-start` and comes before `tcp-congestion-control-bbr`, which
drops loss as the signal altogether.

## Before you start

- `tcp-congestion-control-slow-start`: the congestion window (cwnd), slow start, the slow-start
  threshold (ssthresh), and reading them with the cwnd-log helper.
- The Transmission Control Protocol (TCP) basics lesson: duplicate acknowledgments, fast retransmit and the retransmission timeout.

## Scenario

Slow start finds roughly how much the link takes. After that, a sender has to keep testing, because
other traffic comes and goes. In this lab you switch `client1` to the classic rule, Reno, watch its
window, then let it share the link with `client2`, which uses Linux's default, CUBIC.

## Concepts for this lab

### Reno and AIMD (Request for Comments (RFC) 5681 §3)

**The gist.** After slow start, the sender keeps probing gently: it adds a little while things go
well and cuts hard when a packet is lost. Classic **Reno** does this with a rule called **Additive
Increase, Multiplicative Decrease (AIMD)**:

- **Additive increase.** For every round-trip time (RTT) without loss, `cwnd` grows by **one
  segment**. In practice that is about `1 / cwnd` of a segment per acknowledgment (ACK).
- **Multiplicative decrease.** When duplicate ACKs signal a loss (fast recovery), Reno sets
  `ssthresh = cwnd / 2` and cuts `cwnd` to **50%**. (RFC 5681 equation 4 takes half of the data in flight, which is about
  cwnd.) After a full retransmission timeout, it cuts `cwnd` all the way back to 1 segment.

Plotted over time, `cwnd` draws a **sawtooth**. The loss at the tip of each tooth is not a fault. It
is how a loss-based algorithm learns that the router's queue has overflowed.

**Why halve?** Halving is what makes AIMD fair (Chiu and Jain, 1989). Say flow A holds 80 segments
and flow B holds 20. Adding 1 per RTT to both keeps the gap at 60. Halving both gives 40 and 10, so
the gap halves to 30. Cycle after cycle, the flows are pulled toward equal shares.

```show
title: Halving closes the gap between two Reno flows
text: Step through five queue overflows that client1 and client2 shared in a real run, both flows on Reno.
simplifies: "A throwaway run of this lab: client1 uploaded for 20 s and client2 joined a few seconds later for 16 s. Each cell is cwnd in segments just before and just after one overflow, read from each client's cwnd-log; the climbs between are left out."
scene:
  type: lanes
  from: "tcp-congestion-control-aimd, iperf3 and cwnd-log on both clients, Reno (throwaway run, Dec 20)"
  lanes: [client1, client2, {gap: gap (segments)}]
  slots: [{o1: overflow 1}, {o2: overflow 2}, {o3: overflow 3}, {o4: overflow 4}, {o5: overflow 5}]
simulate:
  - caption: client2 is still in slow start when r1's queue first overflows. client1 halves from 105 to 53 segments, client2 from 20 to 11, and the gap halves from 85 to 42.
    pins: {now: o1}
    mark: {client1.o1: "105 → 53", client2.o1: "20 → 11", gap.o1: {text: 85 → 42, tone: warn}}
  - caption: Both add one segment per round trip, so the gap stays the same while they climb. At the next overflow both halve again, and the gap halves with them.
    pins: {now: o2}
    mark: {client1.o2: "80 → 41", client2.o2: "37 → 19", gap.o2: {text: 43 → 22, tone: warn}}
  - caption: Climb, overflow, halve. The gap is now 11 segments.
    pins: {now: o3}
    mark: {client1.o3: "70 → 35", client2.o3: "48 → 24", gap.o3: {text: 22 → 11, tone: info}}
  - caption: The two windows are within a handful of segments of each other.
    pins: {now: o4}
    mark: {client1.o4: "65 → 32", client2.o4: "54 → 27", gap.o4: {text: 11 → 5, tone: ok}}
  - caption: After the fifth overflow the windows are 31 and 28. Each cycle halves the gap, so the flows converge on equal shares, as Chiu and Jain predicted.
    pins: {now: o5}
    mark: {client1.o5: "62 → 31", client2.o5: "56 → 28", gap.o5: {text: 6 → 3, tone: ok}}
```

<details class="deeper"><summary>Going deeper: why AIMD converges, and how "+1 per RTT" is done per ACK</summary>

**Chiu and Jain's picture.** Plot flow A's rate on one axis and flow B's on the other. The fair
points lie on the diagonal (A = B); the efficient points lie on the line A + B = link rate. Additive
increase moves the pair at 45°, parallel to the diagonal, so it never changes the gap. Multiplicative
decrease moves the pair straight toward the origin, which shrinks the gap in proportion. Each
increase-then-decrease cycle therefore ends closer to the diagonal. They showed that AIMD converges to a fair and efficient state from any starting point
([Chiu and Jain, 1989](https://doi.org/10.1016/0169-7552(89)90019-6)).

**Per ACK.** RFC 5681 §3.1 implements "+1 segment per round trip" as `cwnd += SMSS × SMSS / cwnd`
on every ACK, where SMSS is the sender's maximum segment size: with `cwnd` segments acknowledged in
a round trip, the increments add up to one segment. Linux keeps an integer counter instead
(`snd_cwnd_cnt` in `tcp_cong_avoid_ai()`): each acknowledged segment adds one to it, and when it
reaches `cwnd` the window grows by one and the counter resets.

**RTT unfairness.** Reno adds one segment per *round trip*, so a flow with a 10 ms RTT grows ten times
faster than one with 100 ms. Two Reno flows only converge to equal shares if their RTTs are equal.

RFC 9438 §3.3 says Reno's throughput ratio is linear in the inverse RTT ratio (about ten to one here)
when losses hit the flows at different times, and quadratic (about a hundred to one) when they hit
at the same time. Outside its Reno-friendly region, CUBIC's window grows at a rate independent of RTT, which
keeps the ratio linear in every case, so the RFC calls it an improvement over Reno
([RFC 9438 §3.3](https://www.rfc-editor.org/rfc/rfc9438.html#section-3.3)).

</details>

**Why not climb faster?** Van Jacobson and Michael Karels considered the obvious alternative in
1988: multiply the window on the way up as well as on the way down. They called it a mistake,
because the window would swing wildly and average out to poor throughput. It is easy to push a
network into saturation and hard for it to recover, so guessing too high costs more than guessing
too low. Small, constant steps up and large steps down fit that lopsided cost ([Jacobson and
Karels, 1988](https://ee.lbl.gov/papers/congavoid.pdf)).

**Reno's flaw is scale.** Take a 10 Gbit/s link with a 100 ms round trip. Its bandwidth-delay
product (BDP), the data that fits in flight, is about 86,000 segments. After a halving, adding one
segment per 100 ms takes over an hour to climb back.

### CUBIC: wall-clock growth (RFC 9438 §4)

**CUBIC** is the default congestion control in Linux's stock kernel configuration (distributions and
administrators can change it; [Linux Kconfig](https://github.com/torvalds/linux/blob/master/net/ipv4/Kconfig)). It still reacts to loss, like Reno, but it
recovers much faster on high-BDP paths:

- **A smaller cut.** On a loss, CUBIC remembers the peak window, `W_max`. It cuts `cwnd` to **70%**
  (`β = 0.7`) instead of 50%.
- **Growth by the clock.** It then grows `cwnd` as a cubic function of the **time `t` since the last
  loss**: `W(t) = C(t − K)³ + W_max`. The curve has three phases:
  1. **Concave:** it climbs fast at first.
  2. **Plateau:** it flattens out near `W_max`, so it spends most of its time close to the link's
     capacity.
  3. **Convex:** it curves upward again, to probe for more bandwidth.
- **Fast on long paths, fair on short ones.** Growth follows wall-clock time, not the number of
  round trips, so long paths recover quickly. Short, low-BDP paths are different, like this lab's
  10 Mbit/s Wide Area Network (WAN). There CUBIC uses a **Reno-friendly region** that matches Reno's
  rate, so it shares fairly with older Reno flows.

**Why that shape?** The standard gives the reason for the plateau: the
network is judged to be best used near the window where the last loss happened, so the sender should
linger there ([RFC 9438 §3.1](https://www.rfc-editor.org/rfc/rfc9438.html#section-3.1)). The cut to
70% is a compromise. It keeps more of a large window after each loss, but two flows then take longer
to settle into equal shares than they would with Reno's 50% ([RFC 9438
§3.4](https://www.rfc-editor.org/rfc/rfc9438.html#section-3.4)).

<details class="deeper"><summary>Going deeper: CUBIC's details in RFC 9438 and Linux</summary>

- **The curve.** `W(t) = C(t − K)³ + W_max`, with C = 0.4 and `K = ∛(W_max × (1 − β) / C)` (RFC 9438
  §4.2). After a loss at W_max = 100 segments, K is about 4.2 seconds: CUBIC plans to be back at
  100 four seconds later, whatever the RTT.
- **Reno-friendly region (§4.3).** CUBIC also estimates the window Reno would have now, `W_est`, using
  an additive increase scaled so that a 0.7 cut gives the same average rate as Reno's 0.5. If
  `W_est` is larger, CUBIC uses it. On this lab's 40 ms, 35-segment path it is likely to be the
  case, which would explain why the two flows share nearly equally.
- **Fast convergence (§4.7).** If a loss comes at a lower window than the last W_max, another flow has
  probably joined. CUBIC then remembers a further reduced W_max, `cwnd × (1 + β) / 2`, where `cwnd` is the window
  at the loss (so 85% of it). It then plateaus lower and releases bandwidth to the newcomer sooner.
- **In Linux.** `tcp_cubic.c` uses β = 717/1024 ≈ 0.7 and exposes `beta`, `fast_convergence`,
  `tcp_friendliness` and the HyStart switches under `/sys/module/tcp_cubic/parameters/`. The
  algorithm can be chosen system-wide (`net.ipv4.tcp_congestion_control`), per route (`ip route …
  congctl reno`) or per socket (the `TCP_CONGESTION` option); `sysctl
  net.ipv4.tcp_available_congestion_control` lists what is loaded.

</details>

```mermaid
flowchart TD
  P["Queue overflows at W_max"] --> R1["client1 (Reno): cut cwnd to 50%"]
  R1 --> R2["Linear climb: +1 seg / RTT"]
  R2 --> R3["Next loss → 50% cut<br/>(sawtooth)"]
  P --> C1["client2 (CUBIC): cut cwnd to 70%"]
  C1 --> C2["Concave climb → plateau near W_max"]
  C2 --> C3["Convex probe past W_max<br/>(driven by wall-clock time t)"]
```

```show
title: CUBIC after a loss, by the clock
text: Simulated. Step through client2's window under CUBIC after one loss.
simplifies: Window in segments and times rounded; on this short path CUBIC's Reno-friendly region keeps it close to Reno.
tables:
  "client2: CUBIC":
    columns: [phase, cwnd, W_max]
    rows:
      - [at the loss, "100", "-"]
simulate:
  - caption: r1 drops one of client2's segments at a window of 100. CUBIC remembers W_max = 100 and cuts cwnd to 70%.
    send:
      - {path: [client2, r1], label: segment, color: "#c92a2a", drop: queue full}
    tables: {"client2: CUBIC": {set: [[after the cut, "70", "100"]]}}
  - caption: Concave climb. Growth depends on time since the loss, fast at first, back toward 100.
    send:
      - {path: [client2, r1, r2, server], label: "70 → 95", color: "#1c7ed6"}
    tables: {"client2: CUBIC": {set: [[concave, "95", "100"]]}}
  - caption: Plateau. Near W_max the curve is almost flat, so client2 spends most of its time just under the window that last overflowed r1.
    tables: {"client2: CUBIC": {set: [[plateau, "~100", "100"]]}}
  - caption: Convex probe. With no loss past W_max, growth speeds up again to look for more bandwidth, until r1 drops again.
    send:
      - {path: [client2, r1, r2, server], label: "100 → 115", color: "#1c7ed6"}
    tables: {"client2: CUBIC": {set: [[convex, "115", "100"]]}}
```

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

**Predict:** the window peaks near 117 segments. Where will it restart after a loss, and how many
seconds will it take to climb back, at one segment per round trip of about 100 ms?

**Task 1.** Switch `client1` to Reno, then upload for 12 seconds and log the window:

```bash on:client1
sysctl -w net.ipv4.tcp_congestion_control=reno
iperf3 -c 192.168.2.10 -t 12 -b 20M | tail -4 &
cwnd-log 12; wait
```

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

- **`0.8 s → 1.3 s`: the loss and the halving.** `r1`'s 100-packet queue overflowed at
  `cwnd = 117`: about 35 segments (the BDP) on the wire, plus ~82 queued. Reno set `ssthresh` to
  `58` (half of 117) and halved `cwnd`.
- **`1.3 s → 7.1 s`: the climb.** `cwnd` climbed linearly by 1 segment per RTT
  (`61 → 66 → ... → 116`). `rtt_ms` climbed right alongside it, from 73 ms to 139 ms, as `r1`'s
  queue refilled.
- **`7.5 s`: the next tooth.** The queue overflowed again, and `cwnd` halved back to `59`. Each
  tooth took ~60 round trips (~6 seconds).

```show
title: One tooth of client1's Reno sawtooth
text: Step through the trace above, a loss, the halving and the six-second climb.
simplifies: Five rows of the 12-second trace; the rows in between are left out.
scene: {type: terminal, host: client1, prompt: "#", from: "tcp-congestion-control-aimd Task 1, cwnd-log on client1 (README output)"}
simulate:
  - caption: At 117 segments, about 35 on the wire and 82 queued, r1's 100-packet queue is full. The RTT has grown to 126 ms.
    run:
      cmd: cwnd-log 12
      out: |2
         time  cwnd  ssthresh  rtt_ms
          0.8   117       117 126.061
      hl: {"117": bad, "126.061": warn}
  - caption: r1 drops a segment and Reno halves. ssthresh becomes 58 and cwnd 61. The queue drains, and the RTT falls to 73 ms.
    run:
      out: "  1.3    61        58  72.626"
      hl: {"58": warn, "61": info, "72.626": ok}
  - caption: Now one segment per round trip. Half a second later cwnd is 66, and the queue is refilling.
    run:
      out: |2
          1.7    66        58  78.528
          ...
      hl: {"66": info}
  - caption: After about 60 round trips cwnd reaches 116, and the RTT has climbed with it, to 139 ms.
    run:
      out: "  7.1   116        58 139.051"
      hl: {"116": warn, "139.051": warn}
  - caption: The queue overflows again at 7.5 s and cwnd halves to 59. Each tooth is about 6 seconds.
    run:
      out: "  7.5    59        59 131.056"
      hl: {"59        59": bad}
```

```quiz
question: "In client1's Reno trace, why does `rtt_ms` climb from 73 to 139 ms while cwnd climbs from 61 to 116?"
choices:
  - text: "Every segment beyond the BDP waits in r1's queue, so a bigger window means a longer queue and a longer round trip"
    correct: true
    why: "The link can't go faster than 10 Mbit/s, so extra window only adds queueing delay until the queue overflows."
  - text: "The WAN's propagation delay grows with load"
    why: "Propagation is fixed at 20 ms each way; only queueing changes."
  - text: "server is slower to acknowledge bigger windows"
    why: "server's ACKs are prompt; the delay is in r1's queue."
```

```quiz
question: "After the loss at 117 segments, Reno's window restarts near 61. Why not at 1?"
choices:
  - text: "The loss was found by duplicate ACKs, so Reno halves; only a timeout resets cwnd to 1"
    correct: true
    why: "Duplicate ACKs prove later segments are arriving, so the path still works and halving is enough."
  - text: "61 is the BDP of the path"
    why: "The BDP is about 35 segments; 61 is half of 117 (plus segments acknowledged during recovery)."
  - text: "The receiver's window limits it to 61"
    why: "The receive window is much larger; the halving comes from Reno."
```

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

Neither flow pushes the other off the link. The split varies from run to run, so run it twice
before you judge. Other runs gave 5.0 and 4.4 Mbit/s, and once about two to one (6.2 and 3.3), with
either algorithm ahead.

Why so even? On this short, low-BDP path, CUBIC runs in its Reno-friendly region and behaves much
like Reno. That is by design, so it does not push older senders aside. Both flows react to the same
queue-overflow drops at `r1`, and AIMD pulls their shares together.

```show
title: Reno and CUBIC on one bottleneck
text: Simulated, from the result above. Step through two flows reacting to the same drops.
tables:
  "throughput (Mbit/s)":
    columns: [flow, algorithm, share]
    rows:
      - [client1, Reno, "-"]
      - [client2, CUBIC, "-"]
simulate:
  - caption: client1 (Reno) and client2 (CUBIC) both upload through r1's 10 Mbit/s bottleneck, and the queue fills.
    send:
      - {path: [client1, r1, r2, server], label: Reno, color: "#e8590c"}
      - {path: [client2, r1, r2, server], label: CUBIC, color: "#1c7ed6"}
    ports: {r1:eth2: {text: queue full, tone: bad}}
  - caption: r1 drops segments from both flows as the queue overflows. Reno halves; CUBIC cuts to 70%.
    send:
      - {path: [client1, r1], label: loss, color: "#c92a2a", drop: queue full}
      - {path: [client2, r1], label: loss, color: "#c92a2a", drop: queue full}
  - caption: On this short, low-BDP path, CUBIC's Reno-friendly region grows about as fast as Reno, so neither flow takes most of the link. The exact split varies from run to run.
    tables: {"throughput (Mbit/s)": {set: [[client1, Reno, "4.37"], [client2, CUBIC, "5.13"]]}}
```

```quiz
question: "Why didn't CUBIC take most of the link from Reno on this WAN?"
choices:
  - text: "On a short, low-BDP path, CUBIC runs in its Reno-friendly region and grows about as fast as Reno"
    correct: true
    why: "CUBIC was designed not to push older Reno flows aside where Reno would do fine; its advantage shows on long, fast paths."
  - text: "CUBIC ignores losses, but r1 was not dropping any"
    why: "r1 dropped segments from both flows; CUBIC reacts to loss by cutting to 70%."
  - text: "Reno and CUBIC are the same algorithm on Linux"
    why: "They differ in their cut (50% versus 70%) and in how they grow; here the difference is small."
```

## Summary

- After slow start, a sender keeps probing in congestion avoidance. Reno adds one segment per round trip
  and halves its window when duplicate ACKs signal a loss, which draws a sawtooth.
- Adding the same amount keeps the gap between two flows, and halving shrinks it. Cycle after cycle, the
  flows move toward equal shares.
- Reno's climb is slow on long, fast paths: one segment per round trip can take over an hour to refill a
  10 Gbit/s link with a 100 ms round trip.
- CUBIC cuts to 70% and then grows by the time since the last loss: fast at first, flat near the old
  peak, then upward again. On short, low-BDP paths it behaves much like Reno.
- You logged one Reno tooth: a loss at 117 segments, a restart near 60, and a climb of about 60 round
  trips. The round trip rose with the window, because the extra segments waited in the router's queue.
- You ran Reno and CUBIC side by side. Neither pushed the other off the link, and the exact split changed
  from run to run.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Congestion avoidance | The phase after slow start, in which the sender probes gently for more capacity | Concepts for this lab |
| Additive increase | Growing the window by one segment for each round trip without loss | Reno and AIMD |
| Multiplicative decrease | Cutting the window by a fixed share on a loss; Reno cuts it to 50% | Reno and AIMD |
| Sawtooth | The shape of the window over time: a slow climb, a loss, a sharp cut | Reno and AIMD |
| Bandwidth-delay product (BDP) | The data that fits in flight on a path | Reno and AIMD |
| CUBIC | Congestion control that grows the window as a cubic function of the time since the last loss | CUBIC: wall-clock growth |
| W_max | The peak window at the last loss, which CUBIC remembers and climbs back toward | CUBIC: wall-clock growth |
| Reno-friendly region | Where CUBIC matches Reno's rate, on short, low-BDP paths | CUBIC: wall-clock growth |

## Verify

```console
labctl check tcp-congestion-control-aimd
```

## Security lens

- AIMD's fairness assumes every sender follows the rules. One that never halves takes
  most of the link from everyone who does.
- Notice it: one flow keeps its rate while others collapse after each loss; per-flow counters on the
  router (`tc -s` on a per-flow queue) show it.
- Stop it: a router that gives each flow its own queue (`tcp-queues-ecn`) enforces fairness instead
  of trusting the senders.

## Further consideration

1. AIMD shares fairly per *connection*. A browser can open several connections to one site. What does that
   do to the person next to you, and what would be fairer?
2. Reno reads every loss as congestion. On a radio link that loses packets to noise, what happens to
   its window, and what could a sender do differently?

## Reference

- [RFC 5681 §3](https://www.rfc-editor.org/rfc/rfc5681.html#section-3): congestion avoidance and fast recovery (Reno)
- [RFC 5681 §3.1](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.1): `cwnd += SMSS × SMSS / cwnd` per ACK in congestion avoidance
- [RFC 9438 §4](https://www.rfc-editor.org/rfc/rfc9438.html#section-4), [§4.2](https://www.rfc-editor.org/rfc/rfc9438.html#section-4.2): CUBIC's window function, C = 0.4, β = 0.7
- [RFC 9438 §4.3, §4.7](https://www.rfc-editor.org/rfc/rfc9438.html#section-4.3): the Reno-friendly region and fast convergence
- Chiu and Jain, ["Analysis of the Increase and Decrease Algorithms for Congestion Avoidance in Computer Networks"](https://doi.org/10.1016/0169-7552(89)90019-6), Computer Networks and ISDN Systems 17(1), 1989: why AIMD converges to fair and efficient shares
- [Linux tcp_cubic.c](https://github.com/torvalds/linux/blob/master/net/ipv4/tcp_cubic.c): β = 717/1024 and module parameters
- [Linux `tcp_cong.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_cong.c?h=v6.8): `tcp_cong_avoid_ai()` and its `snd_cwnd_cnt` counter
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_congestion_control`
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): per-route `congctl`
- [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html): `TCP_CONGESTION`, `tcp_congestion_control`, `tcp_available_congestion_control`
- V. Jacobson (Lawrence Berkeley Laboratory) and M. Karels (University of California at Berkeley), ["Congestion Avoidance and Control"](https://ee.lbl.gov/papers/congavoid.pdf), SIGCOMM 1988, slightly revised: why additive rather than multiplicative increase, and the credit to Jain
- [RFC 9438 §3](https://www.rfc-editor.org/rfc/rfc9438.html#section-3): CUBIC's design principles; §3.1 the plateau, §3.3 RTT-fairness (Reno's linear or quadratic ratio), §3.4 the 0.7 decrease factor and its slower convergence
- [RFC 9438 §4.7](https://www.rfc-editor.org/rfc/rfc9438.html#section-4.7): fast convergence sets W_max to cwnd × (1 + β) / 2 when cwnd is below the previous W_max
- [RFC 5681 §3.1](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.1): equation 4, ssthresh = max(FlightSize / 2, 2 × SMSS), and the loss window of 1 segment after a timeout
- [Linux Kconfig, net/ipv4](https://github.com/torvalds/linux/blob/master/net/ipv4/Kconfig): the default congestion control is CUBIC in the stock configuration
- [Linux tcp_cubic.c v6.8](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/tcp_cubic.c): the header comment credits Ha, Rhee and Xu's 2008 paper (Introduction)
