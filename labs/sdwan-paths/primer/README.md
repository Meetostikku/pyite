# Choosing a path: the decision loop

## Introduction

**What path selection is.** A branch with two or three ways out, say a private Wide Area Network (WAN)
line, broadband and a mobile router, has to choose which one each kind of traffic takes, and change its
mind when a path gets worse. That choice, made again and again from measurements, is **path selection**,
and it is the job of a Software-Defined WAN (SD-WAN) edge that this module is about.

**The problem it solves.** `wan-reading-sd-wan` gave you the words: delay, jitter and loss, a service level per class of traffic, and
a probe window. `wan-sd-wan-by-hand` built the smallest working version: a shell script, `sla-steer`, that
pings each tunnel once a second, averages the last five answers and moves voice when the private WAN gets slow. The `wan-overlay-mesh` labs then spread the overlay over many sites. This module
goes back to that small script and asks what a careful SD-WAN version needs. How do you measure a path so the
number means what you think? When do you move traffic, and when do you leave it alone?

**Where it came from.** SD-WAN's own story, overlays over several transports, is told in
`wan-reading-sd-wan`. The pieces of the loop this module studies are older than SD-WAN, and most of them
come from other corners of networking.

The classes come from Differentiated Services (DiffServ). Request for Comments (RFC) 2474, published in December 1998 by Kathleen Nichols, Steven Blake, Fred Baker and
David L. Black, defined the Differentiated Services (DS) field in the headers of Internet Protocol (IP) versions 4
and 6, and obsoleted RFC 1349, the earlier Type of Service (TOS) definition. It kept only "limited" backward
compatibility with the old IP Precedence values, and made "no attempt" to keep it with the TOS bits
([RFC 2474 §4](https://www.rfc-editor.org/rfc/rfc2474.html#section-4)). Its authors modeled the split on the
Internet's original separation of forwarding from routing: simple per-packet behaviors in the forwarding path, with
the harder policy work kept apart. The service-class guide came later: RFC 4594 is from August 2006, by Jozef
Babiarz and Kwok Ho Chan of Nortel Networks and Fred Baker of Cisco Systems
([RFC 4594](https://www.rfc-editor.org/rfc/rfc4594.html)).

The way paths are measured comes from the Internet Engineering Task Force's (IETF's) work on IP performance metrics, whose framework, RFC 2330, was written in May 1998 by
Vern Paxson of Lawrence Berkeley National Laboratory with Guy Almes, Jamshid Mahdavi and Matt Mathis
([RFC 2330](https://www.rfc-editor.org/rfc/rfc2330.html)). Smoothing a noisy number is as old as the
Transmission Control Protocol's (TCP's) round-trip estimate: RFC 6298 says Van Jacobson originated the algorithm in his 1988 paper "Congestion Avoidance and
Control" ([RFC 6298 §8](https://www.rfc-editor.org/rfc/rfc6298.html#section-8)). The E-model, Bidirectional
Forwarding Detection (BFD), route flap damping and multipath forwarding each have a story of their own,
told in a "Going deeper" fold in the section that teaches them.

**Where it's used today.** Commercial SD-WAN runs this loop under its own names. Cisco's Catalyst SD-WAN, as
one example, calls it application-aware routing: it tracks loss, latency and jitter on the tunnels between
its edges, and when a tunnel stops meeting an application's service level, it redirects that traffic to
the best available path, and readjusts as the network recovers
([Cisco, Application-Aware Routing](https://www.cisco.com/c/en/us/td/docs/routers/sdwan/configuration/policies/ios-xe-17/policies-book-xe/application-aware-routing.html)).

**Where this lesson fits.** This is the first lesson of the SD-WAN paths module, which follows the overlays module, and it is the map. It treats path selection as what engineers call a **control loop**, the
same kind of loop a thermostat runs, and names the four ways such a loop goes wrong. The two lessons after
it, `paths-reading-measurement` and `paths-reading-policy`, take the loop apart step by step, and the
`paths-steer` labs build each part.

## Before you start

- The SD-WAN reading in the overlays module: tunnels over several transports, what delay, jitter and loss are, and a service level per class of traffic.
- The lab in that module that builds an SD-WAN by hand: a routing table per class, and a script that moves voice when its tunnel gets slow.
- The quality of service (QoS) module: marking packets, and queues that serve one mark before another.
- How the Transmission Control Protocol (TCP) works: acknowledgments, resending, and a congestion window that shrinks after loss.
- What a routing protocol's hello or keepalive is for. You don't need to have set up Bidirectional Forwarding Detection (BFD); this lesson says what it does.

## What an application asks of a path

**The problem.** A single branch link carries voice calls, interactive web sessions, and overnight backups all at once. Giving every individual application its own routing decision and its own queue is more granularity than most policies need. Yet treating every packet the same fails even faster, because a link that feels completely normal to a file transfer can ruin a phone call.

**Why service classes exist.** Request for Comments (RFC) 4594, the Internet Engineering Task Force (IETF) guide to Differentiated Services (DiffServ) service classes, groups applications into service classes and rates each class's tolerance to loss, delay, and jitter (§2.3, Figure 2). Its notes say a "Yes" for jitter means the endpoint buffers data, so moderate network-induced delay variation does not hurt it; applications over TCP are the example it gives. Because those tolerances differ, the path-selection loop has to run once per class of traffic, not once per link. Three of RFC 4594's rows show how wide that gap is:

| RFC 4594 service class | Traffic | Tolerance to loss | to delay | to jitter |
|---|---|---|---|---|
| Telephony | fixed-size small packets, constant rate, low-rate flows | very low | very low | very low |
| Low-Latency Data | bursty short-lived elastic flows (its example: web-based ordering) | low | low to medium | yes |
| High-Throughput Data | bursty long-lived elastic flows (store and forward) | low | medium to high | yes |

A "yes" for jitter means, in the RFC's words, that the data "is buffered in the endpoint": Transmission
Control Protocol (TCP) applications don't mind. The same path, at the same moment, can be right for a
backup and wrong for a phone call. So an edge keeps one decision per class, and the classes come from
marking and classification, which the `qos` module taught and the `sdwan-apps` module takes further.

The marks that carry a class across the network are part of DiffServ, which kept the per-packet work in routers
simple and the policy decisions apart from it ([RFC 2474 §1](https://www.rfc-editor.org/rfc/rfc2474.html#section-1)).

The `paths-steer` labs write those tolerances as numbers in the controller's intent file. Voice leaves a
path above 150 ms of one-way delay, 40 ms of jitter or 1% loss; bulk transfers, port 5201, leave only above
5% loss. In `paths-steer-hysteresis` the private WAN loses 3% of its packets in bursts. The card shows what
the two classes make of that same path.

```show
title: One path, two classes, two answers
text: Step through how the paths-steer intent judges one private WAN that loses 3% of its packets.
simplifies: Only loss is drawn; the two classes' delay and jitter limits are met. The 3% is the loss the hysteresis lab sets with flaky; the controller measures each class with its own probes.
scene:
  type: table
  from: "paths-steer intent (paths-steer-controller-loop, Concepts) and flaky 3% in paths-steer-hysteresis"
tables:
  intent:
    columns: [class, leaves a path above, private WAN loss, verdict]
    rows:
      - [voice, "150 ms, 40 ms, 1% loss", "0%", meets]
      - [bulk, "5% loss", "0%", meets]
simulate:
  - caption: "A clean private WAN: both classes' limits are met, and each class can have its first choice."
    mark: {intent: {voice: {verdict: ok}, bulk: {verdict: ok}}}
  - caption: "A burst starts: the private WAN loses 3% of what it carries. Voice's limit is 1%, so the path fails for voice."
    tables: {intent: {set: [[voice, "150 ms, 40 ms, 1% loss", "3%", breaks]]}}
    mark: {intent: {voice: {private WAN loss: bad, verdict: bad}}}
  - caption: "The same 3% is inside bulk's 5%. A transfer resends what was lost and hardly notices, so the path still passes for bulk."
    tables: {intent: {set: [[bulk, "5% loss", "3%", meets]]}}
    mark: {intent: {bulk: {private WAN loss: warn, verdict: ok}}}
  - caption: "In the end voice moves to the Internet and bulk may stay: one decision per class, made from one path's numbers."
    mark: {intent: {voice: {verdict: bad}, bulk: {verdict: ok}}}
```

```quiz
question: "A branch's broadband has 80 ms of one-way delay, 2 ms of jitter and 2% loss right now. With the paths-steer intent (voice leaves above 150 ms, 40 ms or 1%; bulk above 5% loss), what should the edge do?"
choices:
  - text: "Keep bulk on broadband and keep voice off it"
    correct: true
    why: "2% breaks voice's 1% loss limit, while bulk's only limit is 5% loss. Each class is judged by its own limits."
  - text: "Move every class off broadband, because one limit is broken"
    why: "Limits belong to a class. A path that fails voice can still be the right path for a transfer."
  - text: "Keep both: 80 ms is well under 150 ms"
    why: "Delay is fine, but voice leaves a path that breaks any one of its limits, and loss is over."
```

## What a call hears: R-factor and Mean Opinion Score

**The problem.** Limits like "1% loss" are a stand-in for something nobody can probe directly: how a call sounds to the person on it. G.107 states its purpose as a calculation planners can use to assess the combined effect of several transmission parameters on conversational quality; the Recommendation does not give a history of why it was needed.

**Why the E-model was built this way.** International Telecommunication Union (ITU-T) Recommendation G.107 defines the **E-model** as a transmission planning tool for assessing the combined effects of several transmission parameters on conversational quality. Its stated basis is that psychological factors on the psychological scale are additive (§7), and G.107 itself notes that this additivity "has not been checked to a satisfactory extent". The model turns each impairment into a penalty subtracted from a single **transmission rating factor, R**, from 0 (extremely bad) to 100 (very high quality). With every input at its default, R comes out at 93.2.

**What it buys us, and the trade-off.** Turning raw probe numbers into R lets an operator budget network delay and loss against a concrete quality target. The trade-off is that the prediction is only as honest as the parameters you feed into it for the **codec**, the scheme that turns speech into packets and back: assuming a generous concealment factor for a basic codec overstates call quality.

R maps to a **Mean Opinion Score (MOS)** on the familiar 1-to-5 scale with a fixed formula (G.107 Annex B), and the table below—taken from G.107's guide via G.109—shows where each band lands so you can read what a loss limit really promises a caller:

| R at least | MOS at least | User satisfaction |
|---|---|---|
| 90 | 4.34 | very satisfied |
| 80 | 4.03 | satisfied |
| 70 | 3.60 | some users dissatisfied |
| 60 | 3.10 | many users dissatisfied |
| 50 | 2.58 | nearly all users dissatisfied |

Loss enters R through the **effective equipment impairment factor**, which grows with the percentage of
packets lost and shrinks with the codec's **packet-loss robustness factor**: how well its Packet Loss
Concealment (PLC) hides a gap. Delay enters through a delay impairment that stays at zero up to 100 ms of
mouth-to-ear delay in G.107's default class and grows after that. Mouth-to-ear includes the codec and the
**jitter buffer**, where the receiver holds packets for a short time to even out their arrival, so the network's own share of a voice delay budget is smaller than the whole budget.

The softphones in the `paths-steer` labs don't print an R or a MOS. They print what goes into one: `call
dump_q` reports packets lost, discarded, duplicated and reordered, and the jitter it saw. You can compute R
from that yourself, and the card does it for a call from `paths-steer-duplication`.

```show
title: From the phone's loss count to a score
text: Step through srv's receive statistics for a G.711 call with 5% random loss on each tunnel, without and with duplication, and what G.107 makes of them.
simplifies: "R is worked out with G.107's default inputs and its default robustness factor (4.3); delay is left out because the lab's paths add under 1 ms. A phone whose concealment is better than the default loses less of R."
scene:
  type: terminal
  host: "root@srv"
  prompt: "#"
  from: "paths-steer-duplication, call dump_q on srv (Part 3)"
simulate:
  - caption: "Without duplication, the phone counted 81 of its packets lost: 4.0%."
    run:
      cmd: grep -A3 'RX pt=' /var/log/phone.log | tail -4
      out: |
               RX pt=0, last update:00h:00m:01.742s ago
                  total 1.9Kpkt 312.1KB (390.2KB +IP hdr) @avg=61.4Kbps/76.8Kbps
                  pkt loss=81 (4.0%), discrd=0 (0.0%), dup=0 (0.0%), reord=0 (0.0%)
      hl: {"pkt loss=81 (4.0%)": bad}
  - caption: "G.107: the loss impairment is 95 × 4.0 / (4.0 + 4.3) ≈ 45.8, so R ≈ 93.2 − 45.8 = 47.4 and MOS ≈ 2.4. That is under the bottom row of the guide: nearly all users dissatisfied."
    run:
      hl: {"(4.0%)": bad}
  - caption: "With duplication on, the same 5% on each path cost the call nothing: the phone dropped 1556 duplicates and lost no packet."
    run:
      cmd: grep -A3 'RX pt=' /var/log/phone.log | tail -4
      out: |
               RX pt=0, last update:00h:00m:02.072s ago
                  total 3.3Kpkt 532.4KB (665.6KB +IP hdr) @avg=121.4Kbps/151.7Kbps
                  pkt loss=0 (0.0%), discrd=1 (0.0%), dup=1556 (46.8%), reord=24 (0.7%)
      hl: {"pkt loss=0 (0.0%)": ok, "dup=1556": info}
  - caption: "No loss leaves R at its default 93.2, MOS 4.41: very satisfied. In the end the same two lossy paths gave a bad call alone and a good one together."
    run:
      hl: {"pkt loss=0 (0.0%)": ok}
```

<details class="deeper"><summary>Going deeper: the formulas, and what bursts do to them</summary>

The E-model (G.107 §7) is a sum of impairments taken off a starting value:

R = Ro − Is − Id − Ie,eff + A

| Term | What it stands for | In this module |
|---|---|---|
| Ro | the basic signal-to-noise ratio: noise on the line and in the room | defaults |
| Is | impairments at the same time as speech: loudness, sidetone, quantizing | defaults |
| Id | impairments from delay: talker echo, listener echo, and Idd, pure delay | Idd is 0 while the absolute one-way delay Ta is at most 100 ms (the default class's mT) |
| Ie,eff | the codec and packet loss | the part that moves |
| A | the advantage factor: what users forgive for mobility or reach | 0 for a desk phone (Table 2) |

All defaults together give R = 93.2 (§7.7). The loss term is Equation 7-29:

Ie,eff = Ie + (95 − Ie) × Ppl / (Ppl / BurstR + Bpl)

- **Ie** is the codec's impairment with no loss; G.107's default is 0, and G.113 Appendix I lists values per codec.
- **Ppl** is the packet loss in percent.
- **Bpl** is the codec's packet-loss robustness; the default is 4.3. G.107 Table 3 note 5 says it "must match the codec, packet size and packet loss concealment" in use. A larger Bpl makes the same loss cost less.
- **BurstR** is the burst ratio: 1 when losses are independent, more than 1 when they come in bursts. `netem`'s plain `loss` drops packets independently, so the labs' loss has BurstR = 1.

Worked with the defaults:

| Loss | Ie,eff | R | MOS |
|---|---|---|---|
| 0% | 0 | 93.2 | 4.41 |
| 1%, voice's leave limit in `paths-steer` | 17.9 | 75.3 | 3.83 |
| 2% | 30.2 | 63.0 | 3.26 |
| 4.0%, the call above | 45.8 | 47.4 | 2.44 |

MOS from R (Annex B, for 0 < R < 100): MOS = 1 + 0.035 R + R (R − 60) (100 − R) × 7 × 10⁻⁶. Below R = 0 the
score is 1, from R = 100 it is 4.5.

Bursts matter because of BurstR. With BurstR = 2, the denominator's first term halves, so Ie,eff rises
for the same average loss. That is why a path that loses 1% in bursts sounds worse than one that loses 1%
at random, and why `flaky`'s on-and-off loss in `paths-steer-hysteresis` is harsher than its average says.
G.107 notes its predictions for BurstR above 2 hold only below 2% loss.

**Where the E-model came from.** The ITU-T first approved G.107 on 3 December 1998, under the title "The E-model: a computational
model for use in transmission planning". It has been revised many times since, and the edition this lesson works
from, in force today, is from June 2015 ([ITU-T G.107 (12/98)](https://www.itu.int/rec/T-REC-G.107-199812-S/en),
[G.107 (06/15)](https://www.itu.int/rec/T-REC-G.107-201506-I/en)).

</details>

```quiz
question: "A team sets voice's loss limit at 1%. With G.107's default inputs and no delay to speak of, what does that limit promise a caller at its worst?"
choices:
  - text: "R about 75, MOS about 3.8: in the band where some users are dissatisfied"
    correct: true
    why: "Ie,eff = 95 × 1 / (1 + 4.3) ≈ 17.9, so R ≈ 93.2 − 17.9 = 75.3, between the 70 and 80 rows of G.107's guide."
  - text: "MOS 4.4, as on a lossless call: 1% is too little to hear"
    why: "4.41 is the score with no loss at all. With the default robustness factor, 1% takes about 18 points off R."
  - text: "Nothing can be said until someone listens to the call"
    why: "That is what the E-model is for: a planning estimate from the measured loss, delay and codec, before anyone listens."
```

## The loop: measure, smooth, decide, act

**The problem.** Traditional routing protocols only ask whether a neighbor is reachable; once a route is installed, the router stops asking how well the path is performing. Performance-based path selection has to keep checking, because a link can stay up while queues build and calls degrade. Worse, the moment the edge moves traffic to fix a problem, it changes the load on both paths—which changes what the next measurement will see.

As an analogy, a thermostat faces the same feedback problem: it measures the room, ignores a draft that lasts a second, decides whether the room is too cold, and switches the heating. Path selection runs the same four-step loop, per class, all day. Because each step feeds the next, a mistake anywhere in the loop—bad probes, a twitchy window, a single threshold, or moving too much traffic—shows up as bad user experience.

```mermaid
flowchart LR
  m["Measure<br/>probe each path"] --> s["Smooth<br/>a window or a<br/>running average"]
  s --> d["Decide<br/>which path meets<br/>the class's limits"]
  d --> a["Act<br/>point the class<br/>at that path"]
  a -- "traffic moves, and<br/>that changes what<br/>the next probe sees" --> m
```

Each step has choices, and each choice changes how the whole loop behaves. Reading the table below shows how the small shell script from the previous module compares with the careful design this module builds:

| Step | The question it answers | In `sla-steer` | Where this module goes deeper |
|---|---|---|---|
| Measure | which packet, how often, in which direction | one ping per tunnel per second, round trip only | `paths-reading-measurement`: the Simple Two-way Active Measurement Protocol (STAMP), one-way delay, probes marked like the class |
| Smooth | how many results count, and how much the newest one weighs | the last five pings, plain average | `paths-reading-policy`: windows, averages against percentiles |
| Decide | which limits, which path first, what if none passes | preferred tunnel, then fallback, else stay | `paths-reading-policy`: thresholds, hysteresis, preference lists, metered links |
| Act | which packets move, and when | one route in the class's table, so every packet moves at once | `paths-reading-policy`: per-flow against per-packet steering, sticky flows |

Smoothing is everywhere in networking, and two examples you have met show the range. TCP smooths its
round-trip time (RTT) estimate by giving each new sample a weight of 1/8 (RFC 6298). The Real-time
Transport Protocol (RTP) smooths jitter with a gain of 1/16 (RFC 3550 §6.4.1, worked through in
`wan-reading-sd-wan`). Both blend the newest number into an old one, so one strange sample moves the result
only a little.

A window of five plain values, as in `sla-steer`, is the opposite: every sample weighs a
fifth, and the oldest drops out completely.

The `paths-steer` labs run the same four steps with more care. Each edge sends ten STAMP test packets a
second per tunnel and per class mark, keeps the last ten seconds, and every two seconds the controller
applies each class's limits and the edge points the class's routing table at the chosen tunnel. The card
reads one round of that loop from a run of `paths-steer-controller-loop`, during a brownout: a path that still
carries packets, but badly (the next section comes back to it).

```show
title: One brownout through the four steps
text: Step through br1's own view of the loop after 5% loss started on the private WAN at 05:46:33.
simplifies: One round's output, trimmed to the voice lines; every number is from the run.
scene:
  type: terminal
  host: "root@br1"
  prompt: "#"
  from: "paths-steer-controller-loop, sdwan-agent on br1, run on Dec 24 (Part 3)"
simulate:
  - caption: "Measure: 99 probes per tunnel and mark in the window. On the private WAN tunnel wgm-hq, 5 of the voice-marked (DSCP 46) probes were lost on the way there and none on the way back."
    run:
      cmd: sdwan-agent paths
      out: |
        measured 1 s ago; classes chosen by the controller
        tunnel   dscp probes loss % there/back delay there   back jitter there   back
        wgi-hq     46     99      0        0/0        0.21   0.27         0.03   0.19
        wgm-hq     46     99    5.1        5/0        0.21   0.25         0.03   0.13
        class voice: via inet
      hl: {"5.1        5/0": bad}
  - caption: "Smooth: the window turns 99 results into one number per direction, 5.1% loss. One lost probe alone moves it by about 1%."
    run:
      hl: {"99    5.1": warn}
  - caption: "Decide: the controller compared that with voice's 1% limit at 05:46:39, six seconds after the loss began, and chose the Internet tunnel."
    run:
      cmd: grep "class voice" /var/log/sdwan-agent.log
      out: |
        05:46:39 class voice: now via wgi-hq (controller)
      hl: {"now via wgi-hq": ok}
  - caption: "Act: the agent pointed voice's table at wgi-hq. The per-tunnel counters show it in the end: 855 voice packets went into wgm-hq, and 547 into wgi-hq after the move."
    run:
      cmd: nft list counters table ip sdwan
      out: |
        counter voice_wgm_hq {
            packets 855 bytes 160428
        counter voice_wgi_hq {
            packets 547 bytes 102836
      hl: {"packets 547": ok}
```

The arrow at the bottom of the drawing is the part that makes this a control problem and not just a
measurement. When the loop moves traffic off a busy link, that link gets less busy, so the next probes say
it's fine again. A loop that doesn't allow for its own effect can chase itself.

```quiz
question: "An edge measures voice's path with unmarked pings, while voice itself is marked for a priority queue. The pings look fine during an afternoon of choppy calls. Which step of the loop is wrong?"
choices:
  - text: "Measure: the probes are not treated like the traffic they stand for"
    correct: true
    why: "A queue that sorts by the mark gives voice and unmarked pings different treatment, so the pings report a path voice never gets. Probes marked like the class fix it (paths-reading-measurement)."
  - text: "Smooth: the window is too long"
    why: "A shorter window would only report the same wrong numbers sooner."
  - text: "Act: the edge moves the wrong packets"
    why: "Nothing moves at all, because the measurements never cross the limit."
```

## Dead or just bad: liveness and service level

**The problem.** Two different questions get asked of a path, and trying to answer both with one tool creates trouble. **Is it alive?** A dead path loses everything, so a tiny hello that stops arriving is enough to notice. **Is it good enough for this class?** A path in a **brownout** still carries packets, just late or with some missing, and only numbers measured over time can say so.

**Why BFD exists.** RFC 5880 §1 says the Hello mechanisms in routing protocols give detection times no better than a second, and that they detect a failure between routing protocol engines rather than between forwarding engines. Bidirectional Forwarding Detection (BFD) aims at low-overhead, short-duration detection between adjacent forwarding engines, as a single mechanism for any media and protocol layer, to avoid a proliferation of methods. §2 says it is intended to run in the forwarding engine, which decouples it from the fate of the routing protocol engine, and the Control Plane Independent bit in §4.1 announces that.

Each end sends small hellos at an agreed interval, and a session is declared down when none arrives for the **detection time**: the far end's detect multiplier times the agreed interval (RFC 5880 §6.8.4). With the defaults of the FRRouting (FRR) software, 300 ms and a multiplier of 3 ([FRR BFD](https://docs.frrouting.org/en/latest/bfd.html)), that is 900 ms, as `wan-sd-wan-by-hand` set up; the hold time of the Border Gateway Protocol (BGP) there was 180 s.

**What it buys us, and what it leaves out.** BFD buys one blackout-detection mechanism that, at the timers above, notices in under a second, and that can run apart from the routing daemon. What BFD does not do is grade a path. A hello that arrives 150 ms late still arrives, and it still resets the timer. So BFD stays up through a brownout, and service-level probes such as the STAMP packets in this module are what see it.

A product may use the same packets for both jobs: Cisco's Catalyst SD-WAN guide says application-aware routing "uses the BFD Hello packets to measure the loss, latency, and jitter on the links", one hello a second by default. The packet is the same; the questions asked of the results differ.

```show
title: A late hello is still a hello
text: Step through BFD and a service-level probe on the private WAN, first in a brownout, then in a blackout.
simplifies: "One BFD session and one probe stream on one tunnel. The timers are FRR's BFD defaults (300 ms, multiplier 3); the 150 ms delay is the brownout in wan-sd-wan-by-hand."
stage:
  nodes:
    br1: {at: [120, 200], label: branch edge}
    mpls: {at: [500, 200], label: private WAN}
    hq: {at: [880, 200], label: head office edge}
  links:
    - {br1-mpls: tunnel}
    - {mpls-hq: tunnel}
simulate:
  - caption: "A normal path. A BFD hello every 300 ms keeps the session up, and the probes report under 1 ms."
    send:
      - {path: [br1, mpls, hq], label: "BFD hello", color: "#1c7ed6", pdu: {proto: "BFD Control", Desired Tx: "300 ms", Required Rx: "300 ms", Detect mult: "3"}}
      - {path: [br1, mpls, hq], label: "probe: under 1 ms", color: "#2b8a3e"}
    ports: {br1:mpls: {text: "BFD up", tone: ok}}
  - caption: "A brownout: the provider adds 150 ms. Every hello is 150 ms late but none is missed, so the detection time never runs out and BFD stays up."
    send:
      - {path: [br1, mpls, hq], label: "BFD hello, 150 ms late", color: "#1c7ed6"}
    ports: {br1:mpls: {text: "BFD up", tone: ok}, mpls:hq: {text: "+150 ms", tone: warn}}
  - caption: "The probes see what BFD cannot: one-way delay near 150 ms, over voice's limit. The service-level loop moves voice; routing hasn't noticed a thing."
    send:
      - {path: [br1, mpls, hq], label: "probe: 150 ms", color: "#e8590c"}
    ports: {br1:mpls: {text: "voice moves", tone: warn}}
  - caption: "A blackout: the path stops carrying anything. Three hellos in a row go missing, 900 ms, and BFD declares the session down, so routing drops the path in under a second."
    send:
      - {path: [br1, mpls, hq], label: "BFD hello", color: "#1c7ed6", drop: "path dead"}
    ports: {br1:mpls: {text: "BFD down", tone: bad}, mpls:hq: {text: "dead", tone: bad}}
```

<details class="deeper"><summary>Going deeper: BFD on a lossy path, and why it isn't a loss meter</summary>

BFD's timer counts silence, not loss. The session goes down only when every hello of a detection time is
lost in a row. If each packet is lost independently with probability p, the chance that three in a row are
lost is p³:

| Loss on the path | Three in a row lost (p³) | What BFD does |
|---|---|---|
| 1% | 0.0001% | stays up; the loss is invisible to it |
| 5% | about 0.01% | stays up; voice's 1% limit was broken long ago |
| 40% | 6.4% | goes down and up again often, since at a few hellos a second a 6.4% chance comes round within seconds |

So on a moderately lossy path BFD says nothing at all, and on a very lossy one it flaps, which is worse
than either answer. That is why products keep the two jobs apart even when one packet serves both: a short
multiplier for liveness, and a window of many results for loss, delay and jitter.

The STAMP-based loop in this module sees a dead path too: every probe in the window is lost, and loss of
100% breaks any limit. It just sees it no sooner than the window lets it, which is the reason a fast
liveness check sits next to the service-level loop instead of inside it.

**Where BFD came from.** RFC 5880 was published in June 2010 by Dave Katz and Dave Ward, both of Juniper Networks, as a Standards
Track protocol that "operates independently of media, data protocols, and routing protocols"
([RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html)).

</details>

```quiz
question: "BFD on br1's private WAN tunnel runs at 300 ms with a multiplier of 3. The provider adds 400 ms of delay, steadily, and loses nothing. What does BFD report?"
choices:
  - text: "Up: hellos still arrive every 300 ms, only later, so the detection time never runs out"
    correct: true
    why: "The detection time counts the gap between hellos received. A steady extra delay shifts every hello by the same amount, so the gaps stay 300 ms."
  - text: "Down: 400 ms is more than the 300 ms interval"
    why: "The interval is how often hellos are sent, not how long they may take. A late hello still restarts the timer."
  - text: "Down after 900 ms, the detection time"
    why: "That needs three intervals with no hello at all. Here every hello arrives; the probes, not BFD, are what see the delay."
```

## Four ways the loop goes wrong

### Too slow

Time to react is roughly the time the window needs to fill with enough bad results to cross the limit,
plus the time to act. `sla-steer` makes that easy to count: one probe a second, and the voice class needs
the average of five to exceed its limit. In the measured run quoted in `wan-reading-sd-wan`, the private
WAN gained 150 ms of delay at 09:57:01, and voice moved at 09:57:05, after four slow probes.

```show
title: The window fills, then voice moves
text: Step through sla-steer's five-probe average on the private WAN tunnel as 150 ms of delay arrives, from the run quoted in wan-reading-sd-wan.
simplifies: Only the private WAN line and the voice class are shown; voice's limit is 100 ms. There is no 09:57:03 because the loop takes longer than a second once probes are slow.
scene:
  type: table
  from: "throwaway run of wan-sd-wan-by-hand, /run/sla-steer/status on edge1, as quoted in wan-reading-sd-wan"
tables:
  "sla-steer status":
    columns: [time, wgm average of 5, voice via]
    rows:
      - ["09:57:00", 0.9 ms, wgm]
simulate:
  - caption: "Before the brownout every probe comes back in under a millisecond; voice uses its preferred tunnel, wgm."
    mark: {"sla-steer status": {"09:57:00": ok}}
  - caption: "One slow probe in five lifts the average to 33.1 ms; two lift it to 65.2 ms. Both are inside 100 ms, so voice stays."
    tables: {"sla-steer status": {set: [["09:57:01", 33.1 ms, wgm], ["09:57:02", 65.2 ms, wgm]]}}
    mark: {"sla-steer status": {"09:57:00": null, "09:57:01": {wgm average of 5: warn}, "09:57:02": {wgm average of 5: warn}}}
  - caption: "Three slow probes: 96.8 ms, just inside the limit. Still no move."
    tables: {"sla-steer status": {set: [["09:57:04", 96.8 ms, wgm]]}}
    mark: {"sla-steer status": {"09:57:01": null, "09:57:02": null, "09:57:04": {wgm average of 5: warn}}}
  - caption: "Four slow probes: 127.9 ms breaks the limit, and voice moves to wgi. In the end the call spent four seconds on a slow path, the price of not jumping on one probe."
    tables: {"sla-steer status": {set: [["09:57:05", 127.9 ms, wgi]]}}
    mark: {"sla-steer status": {"09:57:04": null, "09:57:05": {wgm average of 5: bad, voice via: ok}}}
```

Products choose very differently. Cisco's Catalyst SD-WAN, as one example, collects measurements in
buckets of a poll interval ("By default, the poll interval is 10 minutes") and classifies a tunnel from the
last six buckets by default, about an hour. Its guide says the defaults are chosen "to provide damping of
sorts" and to "prevent frequent reclassification (flapping)". Neither choice is wrong: they answer
different questions. A five-second loop rescues a phone call during a brownout. An hour-long one avoids
moving traffic on noise and tells you which provider has been bad today.

<details class="deeper"><summary>Going deeper: counting the reaction time from the window</summary>

**A delay limit and an average.** With a window of N plain values, a path that was at d₀ and jumps to d₁
crosses a limit L after the smallest k slow probes where (k × d₁ + (N − k) × d₀) / N > L. For `sla-steer`:
N = 5, d₀ ≈ 1 ms, d₁ ≈ 150 ms, L = 100 ms. Three slow probes give about 91 ms, four about 121 ms, so k = 4:
four seconds at one probe a second, which is what the run shows. (The measured averages run a little higher
than this sum, because the slow probes took a little more than 150 ms.)

A bigger jump needs fewer probes: a
jump to 600 ms crosses after one.

**A loss limit and a count.** Loss over a window of N probes moves in steps of 100/N %. The
`paths-steer` window holds 100 probes (ten a second for ten seconds), so voice's "more than 1%" means at
least two lost probes in the window. At 5% loss a probe is lost every 20 on average, so two losses take
about 40 probes, four seconds, plus up to one two-second round for the controller to decide and the edge to
act. The run in the card "One brownout through the four steps" moved voice six seconds after the loss began.

**What makes it faster.** More probes a second, a shorter window, a lower limit, or a smoothing rule that
weighs new results more. Each also makes the loop react to shorter, smaller events, which is the next
section's problem.

</details>

```quiz
question: "An edge keeps 20 probe results, one a second, and voice's delay limit is 100 ms on the average. The path normally answers in 2 ms and jumps to 300 ms. About how long until voice moves?"
choices:
  - text: "About 7 seconds"
    correct: true
    why: "Average after k slow probes ≈ (300k + 2(20 − k)) / 20. Six give about 92 ms, seven about 106 ms, so the seventh slow probe crosses 100 ms."
  - text: "20 seconds: the whole window has to be slow"
    why: "An average crosses the limit as soon as enough slow values are in it; how many depends on how far the jump goes past the limit."
  - text: "1 second: the first slow probe is three times the limit"
    why: "One slow probe in twenty adds only 300 / 20 = 15 ms to the average."
```

### Flapping

Make the loop fast and it gets nervous. Take a voice limit of 5% loss and a window of five probes: one
lost probe is 20%, so the path fails while that probe is in the window and passes when it ages out. On a
path that loses a probe now and then, voice moves away and back every few seconds. Each move can cost the
call a burst of late or lost packets while it settles on the new path.

The window in `paths-steer` is finer, a hundred probes, but the same thing happens with one threshold. In
`paths-steer-hysteresis` the private WAN loses 3% for 15 seconds, then nothing for 15 seconds, over and
over. The measurements are right every time, and voice still moves four times a minute.

```show
title: Right measurements, nervous decisions
text: Step through the controller's log while 3% loss comes and goes every 15 seconds on the private WAN.
simplifies: Four of the run's moves and the controller's count; times and limits are from the run.
scene:
  type: terminal
  host: "root@ctl"
  prompt: "#"
  from: "paths-steer-hysteresis, sdwan-ctl on ctl, run on Dec 25 (Part 1)"
simulate:
  - caption: "A burst pushes br1's window past voice's 1% limit, and voice leaves. 14 seconds later the window holds under 1% again, and voice goes back."
    run:
      cmd: sdwan-ctl log | grep "br1 voice"
      out: |
        09:57:07 br1 voice: mpls -> inet (mpls: loss 2 % > 1 %)
        09:57:21 br1 voice: inet -> mpls (mpls meets the limits again)
      hl: {"mpls -> inet": warn, "inet -> mpls": warn}
  - caption: "The next burst does the same 22 seconds on. Voice leaves, and is back ten seconds later, before the burst is even over."
    run:
      cmd: ""
      out: |
        09:57:43 br1 voice: mpls -> inet (mpls: loss 3.1 % > 1 %)
        09:57:53 br1 voice: inet -> mpls (mpls meets the limits again)
      hl: {"mpls -> inet": warn, "inet -> mpls": warn}
  - caption: "In the end the controller counts four moves in the last minute for a fault that never changed. One threshold, crossed both ways, is the problem."
    run:
      cmd: sdwan-ctl paths br1 | tail -1
      out: |
          class voice: via mpls, 4 moves in the last 60 s
      hl: {"4 moves": bad}
```

Routing protocols met this decades ago. BGP route flap damping (RFC 2439) gives a route a penalty each
time it is withdrawn, suppresses it above a **cutoff threshold**, and uses it again only when the penalty
has decayed below a lower **reuse threshold**. Two different thresholds, one to leave and a stricter one to
come back, is the idea called **hysteresis**, and `paths-reading-policy` applies it to paths. Damping was designed
in the 1990s, when a flood of routing updates could overload routers and spread from one to the next.

The BGP story also carries a warning about over-damping. RFC 7196 reports that damping, as first
configured, "was found to severely penalize sites for being well connected", and many operators turned it
off. RFC 7196's explanation is that topological richness amplifies the number of update messages, and damping penalizes those messages. Its recommendation is to raise the router's maximum penalty and to configure suppress thresholds of no less than 6,000, or 12,000 for conservative operators, so that only very frequently flapping prefixes are damped (§6).

In SD-WAN the same trade-off plausibly applies (this lesson's reasoning, not the RFC's): a hold time that is too aggressive traps traffic on a slower
or metered fallback long after the primary link has recovered.

<details class="deeper"><summary>Going deeper: where route flap damping came from</summary>

Damping was first proposed in RIPE 178 (a document of RIPE, Réseaux IP Européens), in February
1998, and in RFC 2439 that November ([RFC 7196 §1](https://www.rfc-editor.org/rfc/rfc7196.html#section-1)). RFC
2439's authors, Curtis Villamizar, Ravi Chandra and Ramesh Govindan, describe the problem they faced: a widely
deployed BGP implementation could fail under a high volume of routing updates, its failure added load to other
routers, and in the worst case "a stable oscillation could result". Such cases, they wrote, "have already been
observed in practice" ([RFC 2439 §1](https://www.rfc-editor.org/rfc/rfc2439.html)). The mechanisms they describe let
routing instability be contained at an Autonomous System (AS) border router next to the instability.

RFC 7196 is from May 2014, by Cristel Pelsser and Randy Bush of Internet Initiative Japan, with Keyur Patel, Pradosh
Mohapatra and Olaf Maennel. It points to the RIPE routing working group's 2006 document RIPE 378 for operators turning
damping off, and to its 2013 RIPE 580, which recommends that damping is usable with some changes to the parameters. The
measurements behind it showed how uneven the churn is: only 3% of the prefixes caused 36% of the BGP messages at one
router over a week ([RFC 7196 §1](https://www.rfc-editor.org/rfc/rfc7196.html#section-1)).

</details>

```quiz
question: "A team shortens its probe window from 60 results to 5 so that voice moves faster. What new problem should they expect?"
choices:
  - text: "Voice flapping between paths on links with occasional loss"
    correct: true
    why: "With five results, one lost probe is 20% loss, so a single loss can move voice and its ageing out moves it back."
  - text: "Voice never moving at all"
    why: "A shorter window reacts sooner, not later; it moves voice on smaller and briefer problems."
  - text: "Probes using too much bandwidth"
    why: "The window size doesn't change how many probes are sent, only how many results are kept."
```

### Moving the wrong flows

The act step chooses which packets change path, and there are three ways to get it wrong.

**Steering single packets.** An edge could send each packet down whichever tunnel looks best at that
moment, or alternate between tunnels to use both. RFC 2991, about multipath forwarding, explains why per-packet spraying breaks more than it fixes ([RFC 2991](https://www.rfc-editor.org/rfc/rfc2991.html)). When paths have different delays, packets "arrive out of
order", and TCP can take a gap as a sign of loss: classic TCP (RFC 5681) resends after three duplicate
acknowledgments, wasting bandwidth and, per RFC 5681's fast-retransmit rules, cutting the congestion window for nothing.

Per-packet forwarding also
causes the effective Path Maximum Transmission Unit (MTU) to fluctuate when tunnels have different MTUs,
breaking Path MTU Discovery, and scatters diagnostic probes across paths so tools like ping and traceroute
report misleading results.

```show
title: One flow sprayed over two paths arrives out of order
text: Step through three packets of one download, sent alternately over a slow and a fast tunnel.
simplifies: Two tunnels with fixed delays and no queues; in a real network the delays change too, which makes the reordering worse, not better.
stage:
  nodes:
    br1: {at: [120, 200], label: branch edge}
    mpls: {at: [500, 60], label: "private WAN: slower"}
    inet: {at: [500, 340], label: "broadband: faster"}
    hq: {at: [880, 200], label: head office edge}
  links:
    - {br1-mpls: tunnel 1}
    - {mpls-hq: tunnel 1}
    - {br1-inet: tunnel 2}
    - {inet-hq: tunnel 2}
simulate:
  - caption: Per-packet steering. Packet 1 takes tunnel 1, packet 2 takes tunnel 2, packet 3 takes tunnel 1 again.
    send:
      - {path: [br1, mpls, hq], label: "packet 1", color: "#e8590c"}
      - {path: [br1, inet, hq], label: "packet 2", color: "#e8590c"}
      - {path: [br1, mpls, hq], label: "packet 3", color: "#e8590c"}
  - caption: Packet 2 took the faster path, so it reaches the head office before packet 1. TCP at the receiver sees a gap where packet 1 should be.
    send:
      - {path: [br1, inet, hq], label: "packet 2 first", color: "#c92a2a"}
  - caption: Steady streams of this make TCP resend data that was only late (RFC 2991). Per-flow steering keeps all of a flow's packets on one tunnel, so they stay in order.
    send:
      - {path: [br1, mpls, hq], label: "1, 2, 3 in order", color: "#2b8a3e"}
```

<details class="deeper"><summary>Going deeper: how Linux TCP copes with reordering today</summary>

The three-duplicate-acknowledgment rule is the classic one, and it is still the one RFC 2991 and RFC 5681
describe. RFC 2991 was written in November 2000 by Dave Thaler of Microsoft and Christian E. Hopps
of NextHop Technologies ([RFC 2991](https://www.rfc-editor.org/rfc/rfc2991.html)). RFC 8985 §3.3.1 explains why a fixed packet count breaks down on modern networks: small
application-limited flights or wireless retransmissions often reorder packets in patterns that never match
a static count of three. Linux therefore adds time-based loss detection
(`net.ipv4.tcp_recovery = 1`), Recent Acknowledgment (RACK) with Tail Loss Probe (TLP), RFC 8985. Its
authors are Yuchung Cheng, Neal Cardwell, Nandita Dukkipati and Priyaranjan Jha of Google, and it was
published in February 2021 ([RFC 8985](https://www.rfc-editor.org/rfc/rfc8985.html)):

- **RACK decides by time.** A segment counts as lost when a segment sent after it has been delivered and
  it is still missing after about one round trip plus a **reordering window** (RFC 8985 §3.3.1). The
  window starts at a quarter of the smallest round trip seen (§6.2).
- **The window learns.** When the receiver reports, with a duplicate selective acknowledgment, that a
  resend was needless, RACK widens the window by another quarter round trip for each round trip that
  brings such a report, up to one smoothed round trip (§6.2, step 4).
- **Linux also tracks a reordering level** per connection, starting at 3 (`tcp_reordering`) and allowed to
  grow to 300 (`tcp_max_reordering`). The kernel documentation names "per packet load balancing" as the
  case for raising that ceiling.
- **TLP** sends one probe about two round trips after the last data when nothing has been acknowledged,
  so a lost last segment is found without waiting for a retransmission timeout (§7).

So a modern sender is far more tolerant of reordering than the classic rule. It still pays. Until the
window has grown, it resends late segments. Once it has, a real loss on that connection is noticed later,
by the width of the window. And the far end's firewall or the application sees the jumbled order whatever
the sender does. Per-flow steering avoids all of it.

</details>

**Moving a flow in the middle.** Even per-flow steering moves flows when the decision changes. A
download that switches tunnels halfway sees one jump in delay and, for a moment, packets from both paths. A
stateful firewall that saw the flow start on one path may not see the rest of it, the problem
`firewall-inspection-asymmetry` builds. The fix, keeping old flows where they started and moving only new
ones, is **flow stickiness**, in `paths-reading-policy`.

**Moving more than you meant.** A class is defined by a rule. If the rule for voice matches more than
voice, a brownout moves the backup with the calls, and the backup fills the path the calls needed.

```quiz
question: "Why do SD-WAN edges usually steer whole flows instead of single packets?"
choices:
  - text: "Packets of one flow on paths with different delays arrive out of order, and TCP can treat that as loss"
    correct: true
    why: "RFC 2991 describes the effect. Classic TCP resends after three duplicate acknowledgments; even Linux's time-based RACK resends late segments until its reordering window has grown."
  - text: "Per-packet steering is not possible with policy routing"
    why: "It's possible (round-robin multipath exists); it's avoided because of what it does to flows."
  - text: "Per-flow steering gives each flow more bandwidth"
    why: "It doesn't add bandwidth; it keeps each flow's packets on one path so they stay in order."
```

### Crowding the path you moved to

The last failure is the loop's own effect, the arrow at the bottom of the drawing. Moving traffic onto a
path adds load to it, and the probes measure that load. It happens at one site, and across many sites at
once.

#### At one site: self-induced congestion

A branch's broadband is sold at a rate below the edge's interface speed, so when it fills,
the queue builds in the provider's equipment, where the edge's marks may count for nothing. Now let a
brownout on the private WAN move the bulk transfers onto broadband too. The transfers fill the broadband
link, its queue grows, and voice, sharing that queue, gets the delay and loss it was moved to escape. The
loop's probes see the broadband path go bad, and the decision that caused it looks like a provider fault.
This is **self-induced congestion**.

Duplication has the same trap: sending every voice packet down both
paths doubles voice's load, which helps against random loss and hurts on a link that is already full.

```show
title: The move that fills the fallback
text: Step through one branch where a brownout moves both voice and bulk onto a broadband link slower than the edge's port.
simplifies: One branch, one bottleneck in the provider's equipment, no numbers; the step that measures this is paths-steer-overlay-qos.
stage:
  nodes:
    br1: {at: [120, 200], label: branch edge}
    mpls: {at: [500, 60], label: private WAN}
    inet: {at: [500, 340], label: broadband}
    hq: {at: [880, 200], label: head office edge}
  links:
    - br1-mpls
    - mpls-hq
    - br1-inet
    - inet-hq
start:
  ports: {inet:hq: {text: lightly used, tone: ok}}
simulate:
  - caption: "A normal day: voice on the private WAN, bulk transfers on broadband, which has room to spare."
    send:
      - {path: [br1, mpls, hq], label: voice}
      - {path: [br1, inet, hq], label: bulk}
  - caption: "A brownout on the private WAN. The policy lets both classes fall back, so voice and bulk now share broadband."
    send:
      - {path: [br1, inet, hq], label: "voice moves", color: "#e8590c"}
      - {path: [br1, inet, hq], label: "bulk", color: "#868e96"}
    ports: {inet:hq: {text: "queue growing", tone: warn}, mpls:hq: {text: brownout, tone: bad}}
  - caption: "The transfers fill the provider's queue. Voice waits behind them and some of it is dropped; the edge's own priority queue never saw the backlog."
    send:
      - {path: [br1, inet, hq], label: "voice", color: "#c92a2a", drop: "provider queue full"}
    ports: {inet:hq: {text: full, tone: bad}}
  - caption: "In the end the probes report broadband as bad too, and the loop has nowhere good left. The fixes are moving only the classes the fallback can carry, and shaping the edge to broadband's real rate so the queue forms where the edge's priorities apply."
    send:
      - {path: [br1, inet, hq], label: "probe: loss", color: "#c92a2a"}
```

```quiz
question: "After a brownout moved voice and bulk onto broadband, calls are choppy and the probes show broadband losing packets. Broadband was clean an hour ago. What should you suspect first?"
choices:
  - text: "The move itself: bulk filled broadband's queue, and voice is suffering from traffic the loop put there"
    correct: true
    why: "Probes measure the path with today's load on it. Moving bulk added that load; moving only voice, or shaping the edge to broadband's rate, avoids it."
  - text: "A second provider fault, on broadband this time"
    why: "Possible, but the timing points at the move. Check what the loop moved onto the path before blaming the provider."
  - text: "The probes are wrong, because broadband was clean an hour ago"
    why: "The probes are measuring correctly; the path changed because the traffic on it changed."
```

#### At many sites: the herd

The same thing scaled up doesn't show at a single site. A company has two hundred branches, all on the same
private WAN provider and the same policy. The provider has a bad afternoon. Every edge sees the same
brownout within the same few seconds, and every edge moves voice and business traffic to broadband at
once. This lesson calls that a **herd**.

```show
title: Every edge makes the same choice at once
text: Step through three branches with the same policy reacting to one provider's brownout.
simplifies: Three branches stand for many; the head office's broadband link is drawn as the one shared bottleneck. Timings are not to scale.
stage:
  nodes:
    br1: {at: [100, 80], label: branch 1}
    br2: {at: [100, 230], label: branch 2}
    br3: {at: [100, 380], label: branch 3}
    mpls: {at: [480, 120], label: private WAN provider}
    inet: {at: [480, 340], label: Internet}
    hq: {at: [880, 230], label: head office}
  links:
    - br1-mpls
    - br2-mpls
    - br3-mpls
    - br1-inet
    - br2-inet
    - br3-inet
    - {mpls-hq: private WAN}
    - {inet-hq: broadband}
start:
  ports: {hq:inet: {text: lightly used, tone: ok}}
simulate:
  - caption: Normal day. Every branch sends voice over the private WAN; the head office's broadband carries web traffic.
    send:
      - {path: [br1, mpls, hq], label: voice}
      - {path: [br2, mpls, hq], label: voice}
      - {path: [br3, mpls, hq], label: voice}
  - caption: The provider has a brownout. Each edge's probes see it within seconds, and each edge's policy picks the same fallback.
    send:
      - {path: [br1, inet, hq], label: "voice moves", color: "#e8590c"}
      - {path: [br2, inet, hq], label: "voice moves", color: "#e8590c"}
      - {path: [br3, inet, hq], label: "voice moves", color: "#e8590c"}
    ports: {hq:inet: {text: full, tone: bad}}
  - caption: Now the head office's broadband is full and fails the voice limit at every branch, while the private WAN, emptied, starts to look good again.
    send:
      - {path: [br1, inet, hq], label: "lossy", color: "#c92a2a", drop: "queue full"}
  - caption: With no damping, everyone moves back together, and the cycle repeats. The defenses are hold times, moving only what the fallback can carry, and a controller that sees all sites at once.
    send:
      - {path: [br1, mpls, hq], label: "back again", color: "#1c7ed6"}
      - {path: [br2, mpls, hq], label: "back again", color: "#1c7ed6"}
      - {path: [br3, mpls, hq], label: "back again", color: "#1c7ed6"}
    ports: {hq:inet: null}
```

Each edge decided correctly from what it could see. The fault is in the design: many independent loops
watch the same thing and act on the same signal.

RFC 2330, the framework for Internet Protocol (IP) Performance Metrics, warns about the measurement version of
this: "repeated periodic perturbations can drive a network into a state of synchronization". It recommends random
intervals between samples to avoid such effects ([RFC 2330](https://www.rfc-editor.org/rfc/rfc2330.html)). The
same reasoning applies to decisions. Four defenses come back in this module:

- **Hold times and hysteresis** (`paths-reading-policy`): an edge waits before moving back, so a second
  stampede doesn't follow the first.
- **Move only what fits.** Moving voice, which is small, is cheap; moving everything is what overloads the
  fallback. Policies name the classes that may move.
- **A controller that sees all sites.** `wan-reading-overlay-control` described decisions no single edge
  can make, such as "this provider has been bad at twenty sites since noon".
- **Path selection can't fix a full queue it can't see.** If the congestion is in the branch's own queue,
  every tunnel sits behind it; if it is in the provider's, the edge's priorities never apply. That is a job
  for shaping and queuing, from the `qos` module, and `paths-steer-overlay-qos` builds it over the tunnels:
  the edge shaped to the transport's real rate, and the marks carried where the provider can see them.

<details class="deeper"><summary>Going deeper: herds are a timing problem, so break the timing</summary>

A herd needs three things at once: the same signal, the same rule, and the same moment. Each defense takes
one away.

- **The same moment.** RFC 2330 §11.1 recommends random (Poisson) sampling for measurements because fixed
  intervals can lock onto periodic events in the network. Applied to decisions, it means hold timers that
  differ a little per site, so the moves back after a brownout spread out instead of landing together.
- **The same rule.** Not every site needs the same fallback. Spreading which branches prefer which
  provider, or capping how many sites may move a class to one hub link, keeps one failure from becoming
  one destination.
- **The same signal, read alone.** A controller that sees all sites can tell "twenty branches on one
  provider went bad at once" from "one branch's link is bad", and can move sites in batches while watching
  the shared link.

The cost of the first two is that some sites wait longer or use a second-best path while others move. That
is the same trade as hysteresis: a calmer network, in return for some sites not being on their best path
for a while.

</details>

```quiz
question: "Two hundred branches share one private WAN provider and one policy. During a brownout, which change does most to keep the head office's broadband from being swamped?"
choices:
  - text: "Let only voice fall back, and give each site a slightly different hold time before moving back"
    correct: true
    why: "Voice is small, so the fallback can carry it from every site, and spread-out hold times stop the sites returning in one stampede."
  - text: "Probe faster at every branch, so each edge reacts sooner"
    why: "Faster probes make the edges react together even sooner; the shared link fills just as surely."
  - text: "Lower the loss limit for every class, so more traffic leaves the bad provider"
    why: "That moves more traffic onto the shared fallback, which is exactly what overloads it."
```

## What this module builds

| Lesson or lab | Part of the loop |
|---|---|
| `paths-reading-measurement` | measure: ping against STAMP, one-way delay and clocks, delay variation, loss, probes marked like their class |
| `paths-reading-policy` | smooth, decide, act: windows, thresholds and hysteresis, sticky flows, preference lists, metered links, duplication and forward error correction |
| `paths-steer-stamp`, `paths-steer-one-way` | measure with the lab's STAMP sender and reflector, and see ping blame the wrong direction |
| `paths-steer-controller-loop` | the whole loop run by the lab's controller from STAMP results |
| `paths-steer-hysteresis`, `paths-steer-sticky-flows` | flapping measured, then fixed; running flows kept on their path |
| `paths-steer-three-transports` | a metered Long-Term Evolution (LTE) link used only as last resort |
| `paths-steer-duplication` | voice down both paths at once |
| `paths-steer-overlay-qos` | when the fault is a queue, not a path: marks across the tunnels, shaping to the transport's rate, self-induced congestion |
| `paths-troubleshooting` | three tickets where the loop does the wrong thing |

```show
title: Where each failure is answered
text: Step through the four ways the loop goes wrong, and the lessons and labs that answer each.
simplifies: One row per lesson or lab; several answer more than one failure, and each is marked where it does most.
scene:
  type: table
  from: "labs/sdwan-paths/module.yaml and steer/series.yaml: this module's lessons and labs"
tables:
  module:
    columns: [lesson or lab, answers]
    rows:
      - [paths-reading-measurement, ""]
      - [paths-steer-stamp, ""]
      - [paths-steer-one-way, ""]
      - [paths-steer-controller-loop, ""]
      - [paths-reading-policy, ""]
      - [paths-steer-hysteresis, ""]
      - [paths-steer-sticky-flows, ""]
      - [paths-steer-three-transports, ""]
      - [paths-steer-duplication, ""]
      - [paths-steer-overlay-qos, ""]
      - [paths-troubleshooting, ""]
simulate:
  - caption: "Measure first: numbers that mean what they say, in the right direction, for the right class. Too slow and too nervous both start here."
    tables: {module: {set: [[paths-reading-measurement, measure], [paths-steer-stamp, measure], [paths-steer-one-way, measure], [paths-steer-controller-loop, the whole loop]]}}
    mark: {module: {paths-reading-measurement: ok, paths-steer-stamp: ok, paths-steer-one-way: ok, paths-steer-controller-loop: ok}}
  - caption: "Flapping: windows, hysteresis and hold times, then measured in a lab."
    tables: {module: {set: [[paths-reading-policy, "flapping, wrong flows"], [paths-steer-hysteresis, flapping]]}}
    mark: {module: {paths-reading-policy: ok, paths-steer-hysteresis: ok}}
  - caption: "Moving the wrong flows: sticky flows keep running transfers where they started."
    tables: {module: {set: [[paths-steer-sticky-flows, wrong flows]]}}
    mark: {module: {paths-steer-sticky-flows: ok}}
  - caption: "Crowding a path: what may use the expensive or small fallback, a second copy of voice, and the queue under the tunnels."
    tables: {module: {set: [[paths-steer-three-transports, crowding], [paths-steer-duplication, "loss, crowding"], [paths-steer-overlay-qos, crowding]]}}
    mark: {module: {paths-steer-three-transports: ok, paths-steer-duplication: ok, paths-steer-overlay-qos: ok}}
  - caption: "In the end, paths-troubleshooting mixes them: three tickets, and finding which step of the loop is at fault is the work."
    tables: {module: {set: [[paths-troubleshooting, all of them]]}}
    mark: {module: {paths-troubleshooting: info}}
```

```quiz
question: "Voice calls at one branch are choppy. The probes for every tunnel are clean, and voice hasn't moved all day. Where in this module would you look first?"
choices:
  - text: "The queues, not the paths: the edge's own queue or the probes' marks (paths-steer-overlay-qos, paths-reading-measurement)"
    correct: true
    why: "Clean probes with bad calls mean either the probes aren't treated like voice, or the trouble is in a queue every tunnel sits behind. Steering can't fix either."
  - text: "Hysteresis: the loop is too calm to move voice"
    why: "Hysteresis delays moving back. Here no path breaks a limit, so there is nothing to move to."
  - text: "Sticky flows: the calls are stuck on an old path"
    why: "Every path measures clean, so no path is better than the one the calls are on."
```

## Security lens

- **Measurements steer traffic.** Whoever can forge, delay or drop probe packets can move a class onto a
  path of their choosing. Probe only inside the encrypted tunnels, and use authenticated measurement where
  the probe crosses anything you don't control (`paths-reading-measurement`).
- **Degrading one link is a way to push traffic to another.** A flood on a branch's broadband makes the loop
  move traffic elsewhere. The fallback must be as protected as the preferred path: a policy should never
  fall back to a path that skips encryption or inspection.
- **Log every decision.** A record of which class moved, when and why is the evidence for "the calls broke
  at 14:02", and it shows a stampede across sites that no single edge would notice.

## Summary

- Applications tolerate loss, delay and jitter differently, so an edge makes one path decision per class of traffic, not one per link.
- The E-model turns measured loss and delay into a rating R, and R into a Mean Opinion Score (MOS). With G.107's defaults, 1% loss leaves R at about 75, where some users are dissatisfied.
- Path selection is a control loop of four steps: measure, smooth, decide and act. Acting moves traffic, and that changes what the next probe measures.
- BFD answers whether a path is alive. Probes measured over a window answer whether it is good enough for a class, so only they see a brownout.
- Reaction time is about the time the window needs to collect enough bad results to cross the limit. Everything that makes the loop faster also makes it react to smaller events, so it flaps more.
- Two thresholds, one to leave and a stricter one to come back, calm a flapping loop. Damping that is too strong keeps traffic on a fallback after the first path has recovered.
- Edges steer whole flows, because packets of one flow sprayed over paths with different delays arrive out of order, and TCP can take that for loss.
- Moving traffic loads the path it moves to. One site can congest its own fallback, and many sites with the same policy can swamp a shared link together.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Service class | a group of applications with the same tolerance to loss, delay and jitter | What an application asks of a path |
| E-model, R | G.107's planning model: impairments subtracted from one rating, from 0 (extremely bad) to 100 (very high quality) | What a call hears |
| Mean Opinion Score (MOS) | call quality on a 1-to-5 scale, worked out from R with a fixed formula | What a call hears |
| Control loop | measure, smooth, decide, act, over and over, where each act changes the next measurement | The loop |
| Window | the recent probe results that count toward a decision | The loop |
| Brownout | a path that still carries packets, but late or with some missing | Dead or just bad |
| Detection time | how long BFD waits without a hello before it declares a session down | Dead or just bad |
| Flapping | traffic moving away and back again and again, because the measurements keep crossing one limit | Flapping |
| Hysteresis | one threshold to leave a path and a stricter one to come back | Flapping |
| Flow stickiness | keeping running flows where they started, and moving only new ones | Moving the wrong flows |
| Self-induced congestion | a path that goes bad because of the traffic the loop moved onto it | At one site |
| Herd | many edges with the same policy moving to the same path at the same moment | At many sites |

## Check your understanding

1. An edge probes once a second, keeps the last ten results and moves voice when their average breaks the
   limit. Roughly how long does a sudden, large delay increase take to move voice, and what would make it
   faster?

   <details class="deeper"><summary>Answer</summary>

   Some seconds: enough slow probes have to enter the window to pull the average of ten over the limit, so
   the bigger the increase, the fewer are needed. More probes per second, a shorter window, or a rule that
   weighs the newest results more would all react sooner, and all of them also make the loop more likely to
   flap.

   </details>

2. Why does a voice class with a 5% loss limit flap on a path that loses one probe in ten, when the window
   holds five probes?

   <details class="deeper"><summary>Answer</summary>

   One lost probe in a window of five is 20% loss, so the path fails whenever a lost probe is in the window
   and passes when it has aged out. The window's resolution (20% steps) is far coarser than the limit (5%).

   </details>

3. BFD on a tunnel stays up all afternoon while calls over it break up. How can both be true?

   <details class="deeper"><summary>Answer</summary>

   BFD only asks whether hellos keep arriving. A path with extra delay, or with a few percent of loss, still
   delivers almost every hello in time, so BFD stays up. The calls need the path to be good, not just alive,
   and only service-level probes measured over a window can tell.

   </details>

4. A call's phone reports 2% of its packets lost, at random. Using G.107's defaults, is that a call most
   people would be satisfied with?

   <details class="deeper"><summary>Answer</summary>

   No. The loss impairment is 95 × 2 / (2 + 4.3) ≈ 30.2, so R ≈ 93.2 − 30.2 = 63, MOS about 3.3: G.107's
   guide puts that between "many users dissatisfied" (60) and "some users dissatisfied" (70). A codec with
   better concealment would score higher, which is why the robustness factor must match the codec.

   </details>

5. Two hundred branches run the same policy. Why can a brownout on the private WAN end with the head
   office's broadband overloaded, and what stops it?

   <details class="deeper"><summary>Answer</summary>

   Every edge sees the brownout at the same moment and picks the same fallback, so the shared broadband
   link gets everyone's traffic at once. Moving only small classes, hold times before moving back, and a
   controller that sees all sites limit it.

   </details>

## Where you'll see this

- `paths-reading-measurement`: the measure step, done properly.
- `paths-reading-policy`: smoothing, thresholds, hysteresis and sticky flows.
- `paths-steer-controller-loop`: the loop run by the lab's controller, with a brownout and voice moving.
- `paths-steer-hysteresis`: flaps per minute measured with and without hysteresis.
- `paths-steer-sticky-flows`: per-packet against per-flow steering, and running flows that keep their path.
- `paths-steer-duplication`: a call's loss with and without a second copy, read from the phone.
- `paths-steer-overlay-qos`: queues under the tunnels, shaping to the transport's rate, and self-induced congestion.
- `paths-troubleshooting`: three tickets where the loop does the wrong thing, or the right thing to no effect.
- `wan-sd-wan-by-hand`: the five-probe `sla-steer` loop this lesson starts from, and BFD for the dead-path case.
- `routing-bfd`: the BFD protocol itself.
- `voip-rtp-quality-jitter-and-loss` and `voip-reading-voice-quality-and-qos`: a phone's loss and jitter statistics, and voice quality scores.

## Reference

- [RFC 4594](https://www.rfc-editor.org/rfc/rfc4594.html): Configuration Guidelines for DiffServ Service Classes, §2.3 and Figure 2 (tolerance to loss, delay and jitter per service class, endpoint buffering) and its notes; header (Babiarz, Chan, Baker; August 2006)
- [RFC 2474](https://www.rfc-editor.org/rfc/rfc2474.html): Nichols, Blake, Baker and Black, Definition of the Differentiated Services Field (DS Field) in the IPv4 and IPv6 Headers, December 1998; obsoletes RFC 1349, §1 (forwarding and policy kept apart, after forwarding and routing), §4 (limited compatibility with IP Precedence, none with the TOS bits)
- [ITU-T G.107 (06/2015)](https://www.itu.int/rec/T-REC-G.107-201506-I/en): The E-model; introduction and §7 (transmission planning rationale, psychological additivity, R = Ro − Is − Id − Ie,eff + A), Equation 7-29 (Ie,eff), Table 1 (delay classes, mT = 100 ms), Table 3 (defaults, R = 93.2, Bpl 4.3), Annex B (MOS from R, Table B.1 from G.109)
- [ITU-T G.107 (12/98)](https://www.itu.int/rec/T-REC-G.107-199812-S/en): ITU-T's page for the first edition, approved 1998-12-03, titled "The E-model: a computational model for use in transmission planning"; [G.107 (06/15)](https://www.itu.int/rec/T-REC-G.107-201506-I/en), approved 2015-06-29, status in force
- [ITU-T G.113](https://www.itu.int/rec/T-REC-G.113): Appendix I, Ie and Bpl values per codec
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): Bidirectional Forwarding Detection, §1–§2 (Hello detection times, single mechanism for any media, forwarding-plane design), §4.1 (Control Plane Independent bit) and §6.8.4 (detection time); header and abstract (Katz and Ward, Juniper Networks, June 2010)
- [FRR BFD](https://docs.frrouting.org/en/latest/bfd.html): bfdd peer defaults, transmit and receive interval 300 ms, detect multiplier 3
- [RFC 6298 §2](https://www.rfc-editor.org/rfc/rfc6298.html#section-2): TCP's smoothed RTT, alpha = 1/8; [§8](https://www.rfc-editor.org/rfc/rfc6298.html#section-8): the algorithm originated by Van Jacobson, "Congestion Avoidance and Control" (1988)
- [RFC 3550 §6.4.1](https://www.rfc-editor.org/rfc/rfc3550.html#section-6.4.1): RTP interarrival jitter, gain 1/16
- [RFC 2439](https://www.rfc-editor.org/rfc/rfc2439.html): Villamizar, Chandra and Govindan, BGP Route Flap Damping, November 1998; §1 (implementations failing under update volume, stable oscillation observed in practice, instability contained at the border router), §4.2 cutoff and reuse thresholds
- [RFC 7196](https://www.rfc-editor.org/rfc/rfc7196.html): Making Route Flap Damping Usable (Pelsser, Bush, Patel, Mohapatra, Maennel; May 2014; abstract and §1: first proposed in RIPE 178 and RFC 2439, damping penalized well-connected sites, operators turning it off per RIPE 378, RIPE 580's recommendation, 3% of prefixes causing 36% of messages; §6: recommended suppress thresholds and maximum penalty)
- [RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2): Thaler and Hopps, Multipath Issues in Unicast and Multicast Next-Hop Selection, November 2000 (reordering and TCP fast retransmit)
- [RFC 5681 §3.2](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.2): TCP fast retransmit after three duplicate acknowledgments
- [RFC 8985](https://www.rfc-editor.org/rfc/rfc8985.html): Cheng, Cardwell, Dukkipati and Jha (Google), The RACK-TLP Loss Detection Algorithm for TCP, February 2021, §3.3 (time-based detection, reordering window), §6.2 step 4 (window adaptation), §7 (TLP)
- [Linux kernel IP sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_recovery` (RACK, default 0x1), `tcp_reordering` (3), `tcp_max_reordering` (300)
- [RFC 2330 §11.1](https://www.rfc-editor.org/rfc/rfc2330.html#section-11.1): Paxson, Almes, Mahdavi and Mathis, Framework for IP Performance Metrics, May 1998, §11.1.1 Poisson sampling, periodic sampling and synchronization, random additive and Poisson sampling
- Cisco, [Catalyst SD-WAN Policies Configuration Guide, release 17: Application-Aware Routing](https://www.cisco.com/c/en/us/td/docs/routers/sdwan/configuration/policies/ios-xe-17/policies-book-xe/application-aware-routing.html): tracks loss, latency and jitter on the tunnels and redirects traffic that misses its service level (Introduction); poll interval 10 minutes, multiplier 6, "damping of sorts"; BFD hellos used to measure loss, latency and jitter, 1 s by default
- [pjsua CLI](https://docs.pjsip.org/en/latest/specific-guides/other/cli_cmd.html): `call dump_q`, the statistics the labs' softphones print
- Labs `paths-steer-controller-loop` (run Dec 24), `paths-steer-hysteresis` (run Dec 25) and `paths-steer-duplication` (Part 3): the outputs in this lesson's cards
- Lab `wan-sd-wan-by-hand` and lesson `wan-reading-sd-wan`: the `sla-steer` window, the measured brownout run (09:57:01 to 09:57:05), and BFD's 900 ms detection against BGP's 180 s hold time
