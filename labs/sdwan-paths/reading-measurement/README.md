# Measuring a path: STAMP, one-way delay and honest probes

## Introduction

**What this lesson is about.** `paths-primer` described path selection as a loop that starts with **measure**. Every later step trusts
that first number, so this lesson is about getting it right. `wan-sd-wan-by-hand` measured with `ping`:
easy, available everywhere, and blind in ways that matter. Here you meet the standard way to measure a
path, the Simple Two-way Active Measurement Protocol (STAMP), the clocks it depends on, and the one rule
Software-Defined Wide Area Network (SD-WAN) probes break most often: a probe must be treated like the traffic it speaks for.

The definitions of delay, jitter and loss are in `wan-reading-sd-wan` and aren't repeated. This lesson
asks how each one is measured, and what can make the measurement lie. Where the `paths-steer` labs compute
a number in their own way, this lesson shows the lab's formula next to the standard one.

**Where it came from.** The framework for these measurements, Request for Comments (RFC) 2330 of 1998, is introduced in `paths-primer`. On
top of it came the metrics and, later, three protocols to carry test packets, each from a different team.

*OWAMP, TWAMP and STAMP.* The One-Way Active Measurement Protocol (OWAMP) came first, in September 2006, from Stanislav Shalunov, Benjamin
Teitelbaum, Jeff W. Boote and Matthew J. Zekauskas of Internet2 with Anatoly Karp of the University of
Wisconsin-Madison. Their problem: measurement platforms for one-way delay and loss already existed, but no
standard let them start test streams or exchange packets "in an interoperable manner". Their hope was to make
one-way delay measurement "as commonplace as measurement of round-trip time" with ping ([RFC 4656 §1](https://www.rfc-editor.org/rfc/rfc4656.html#section-1)).

The Two-Way Active Measurement Protocol (TWAMP) followed in October 2008, from Kaynam Hedayat of Brix Networks, Roman M. Krzanowski of Verizon, Al Morton
of AT&T Labs, Kiho Yum of Juniper Networks and Jozef Z. Babiarz of Nortel Networks. OWAMP "does not
accommodate round-trip or two-way measurements", and two-way measurements were common because they need no
clock synchronization between the two ends ([RFC 5357 §1](https://www.rfc-editor.org/rfc/rfc5357.html#section-1)).
STAMP, in March 2020, is by Greg Mirsky and Guo Jun of ZTE Corporation, Henrik Nydell of Accedian Networks and
Richard Foote of Nokia ([RFC 8762](https://www.rfc-editor.org/rfc/rfc8762.html)).

*The one-way delay metric.* RFC 7679, from January 2016 and edited by Al Morton of AT&T Labs, replaced RFC 2679, the
one-way delay metric Guy Almes, Sunil Kalidindi and Matthew J. Zekauskas of Advanced Network & Services wrote in
September 1999 ([RFC 2679](https://www.rfc-editor.org/rfc/rfc2679.html)). The clock terms and their examples carried
over, and so did the case for measuring each way: the path back may cross different routers from the path
out ("asymmetric paths"), and even the same path can queue differently in each direction (RFC 2679 §2.1).
The clocks and the two forms of delay variation have their own short histories, in folds in the sections
that teach them.

**Where it's used today.** The protocols are in routers today: Juniper's list of supported standards says both versions of its
router operating system (OS), Junos OS and Junos OS Evolved, support TWAMP (RFC 5357), and Junos OS Evolved supports STAMP (RFC 8762)
([Juniper, supported measurement standards](https://networkingdocs.hpe.com/documentation/us/en/software/junos/standards/topics/concept/rpm.html)).

**Where this lesson fits.** This is the second lesson of the SD-WAN paths module, after `paths-primer` and
before `paths-reading-policy`, which takes the honest numbers from here into decisions. The `paths-steer`
labs, from `paths-steer-stamp` on, run each measurement on a real network.

## Before you start

- The first lesson of this module: path selection as a loop of measure, smooth, decide and act, run once per class of traffic.
- The SD-WAN reading in the overlays module: the definitions of delay, jitter and loss, and the smoothed jitter a phone reports.
- The quality of service (QoS) module: marking packets with a Differentiated Services Code Point (DSCP), and queues that serve one mark before another.
- How the Transmission Control Protocol (TCP) acknowledges what it receives, and that a voice call is a stream of Real-time Transport Protocol (RTP) packets carried over the User Datagram Protocol (UDP).

## Three ways to measure

**The problem.** Before an edge can decide which path to use, it has to observe how each path behaves. Watching real user traffic costs no extra bandwidth, but it tells you nothing about a backup link that is sitting idle—and an idle backup link is the very path you need to trust before moving calls onto it. Sending your own test packets measures idle paths on demand, but injecting synthetic traffic uses bandwidth and can slightly perturb the queues you are trying to observe.

The Internet Engineering Task Force (IETF) group that defines these measurements is called Internet Protocol (IP) Performance Metrics (IPPM), and its framework is Request for Comments (RFC) 2330 ([RFC 2330](https://www.rfc-editor.org/rfc/rfc2330.html)). RFC 7799 sorts its methods into three kinds so engineers can pick the right trade-off for each job:

| Kind | What it does | Example |
|---|---|---|
| Active | sends its own packets, made for measuring (with a sequence number and usually a timestamp) | `ping`, STAMP |
| Passive | only watches real traffic and must "not add, change, or remove packets" | the round-trip time a host's Transmission Control Protocol (TCP) keeps per connection; the jitter a phone reports for its Real-time Transport Protocol (RTP) stream in RTP Control Protocol (RTCP) reports |
| Hybrid | changes real traffic slightly so it can be measured | Alternate-Marking (RFC 9341): flip one header bit every few seconds and count marked packets at both ends |

An SD-WAN edge mostly measures actively. It needs a number for every path all the time, including the
paths no traffic uses right now, because those are the ones it may move traffic to. Passive numbers
tell you how real calls went, which is the better evidence afterwards. RFC 7799 also notes the cost: active
methods "influence the quantities measured to some degree". The section on passive numbers, further down,
shows what they can tell an SD-WAN team.

```show
title: Three ways to get a number for a path
text: Step through an active probe, a passive report and a hybrid mark on a branch with two paths, one of them idle.
simplifies: One packet per method; the tunnels, the far edge's reflector and the counting at both ends are drawn as single steps.
stage:
  nodes:
    phone: {at: [80, 210], kind: phone, label: branch phone}
    br1: {at: [300, 210], kind: router, label: branch edge}
    mpls: {at: [560, 90], kind: cloud, label: "private WAN (in use)"}
    inet: {at: [560, 330], kind: cloud, label: "Internet (idle)"}
    hq: {at: [840, 210], kind: router, label: head office edge}
  links:
    - phone-br1
    - br1-mpls
    - br1-inet
    - mpls-hq
    - inet-hq
simulate:
  - caption: "Active: the edge sends its own test packet over each path, the idle Internet path too, and a reflector at head office answers."
    send:
      - {path: [br1, inet, hq], label: STAMP test packet, color: "#1c7ed6"}
      - {path: [hq, inet, br1], label: answer, color: "#1c7ed6", at: 1}
    ports: {br1:inet: {text: measured, tone: ok}}
  - caption: "Passive: the phone's own RTCP report says how its call fared. Nothing extra is sent, but only the path the call uses is described."
    send:
      - {path: [phone, br1, mpls, hq], label: RTCP report, color: "#2b8a3e"}
    ports: {br1:mpls: {text: from real calls, tone: ok}}
  - caption: "Hybrid: the edge flips one bit in real packets for a while, and both ends count the marked ones. Again only a path with traffic gets a number."
    send:
      - {path: [phone, br1, mpls, hq], label: "voice, marked", color: "#e8590c"}
  - caption: "In the end, only the active probe gave the idle Internet path a number, and that path is where traffic would go next. That is why edges probe."
    ports: {br1:inet: {text: only active, tone: warn}}
```

```quiz
question: "br1's voice uses the private WAN, and the Internet path carries nothing right now. Which method can tell br1 whether voice would be fine on the Internet?"
choices:
  - text: "Active probes sent over the Internet path"
    correct: true
    why: "Only a method that sends its own packets can measure a path that carries no traffic."
  - text: "The phones' RTCP reports"
    why: "They describe the path the call uses, the private WAN. The Internet path carries no call, so no report describes it."
  - text: "Alternate-Marking on the voice packets"
    why: "Hybrid methods mark real packets. With no voice on the Internet path there is nothing to mark there."
```

## What ping tells you, and what it hides

`ping` sends an Internet Control Message Protocol (ICMP) echo request and times the reply. RFC 2681, the
IPPM round-trip delay metric, accepts ping as a round-trip measurement, with a warning: "a router may not
handle an ICMP request in the fast path", and load on the replying host shows up in the result. Three
things follow for an SD-WAN edge.

- **One number for two directions.** A round trip is the forward delay plus the return delay plus the time
  the far end took to answer. When it grows, ping can't say which part grew.
- **The answering time is hidden.** A busy far end adds its own delay to the result.
- **It is the wrong kind of packet.** Saying a path has "20 ms of delay" is incomplete until you say *which* packet you sent.

RFC 2330, the IPPM framework, says "the value of the metric depends on the type of IP packet(s) used to make the measurement", and calls the packet's kind its **Type-P**: its protocol, ports, size and marking (§13). It names firewalls and Resource Reservation Protocol (RSVP) reservations as places where the distinction matters.

An ICMP echo is not a User Datagram Protocol (UDP) voice packet, so a device that treats them differently, as firewalls and Quality of Service (QoS) queues can, gives different numbers; that example is the lab's, not the RFC's.

In `paths-steer-one-way` the lab's provider node `mpls` delays only what it sends toward the branch, by
40 ms, with netem, the Linux tool that adds delay or loss on purpose. From the branch edge `br1`, `ping` prints `time=40.5 ms`, the same as when the delay sat on the other
direction a lab earlier. The lab's STAMP tool, `nf-stamp`, prints `forward 0.306 ms  return 40.319 ms`
for the same tunnel.

```show
title: The same 40 ms, two stories
text: Step through ping and STAMP on the run in paths-steer-one-way, with 40 ms of delay on the way toward br1 only.
simplifies: One packet each from the lab's three; the tunnel's encryption is left out. Values from the paths-steer-one-way README (Task 1 output).
stage:
  nodes:
    br1: {at: [150, 210], kind: router, label: "br1 (branch)"}
    mpls: {at: [500, 210], kind: cloud, label: private WAN}
    hq: {at: [850, 210], kind: router, label: "hq (head office)"}
  links:
    - br1-mpls
    - mpls-hq
start:
  ports: {mpls:br1: {text: "netem 40 ms", tone: warn}}
simulate:
  - caption: br1's echo request reaches hq through the private WAN without delay.
    send:
      - {path: [br1, mpls, hq], label: echo request, color: "#e8590c"}
  - caption: hq's echo reply waits 40 ms on its way toward br1. ping prints time=40.5 ms, one number for both ways.
    send:
      - {path: [hq, mpls, br1], label: echo reply, color: "#e8590c"}
    ports: {br1:mpls: {text: ping 40.5 ms, tone: warn}}
  - caption: A STAMP test packet takes the same tunnel. Its timestamps split the time, forward 0.306 ms and return 40.319 ms.
    send:
      - {path: [br1, mpls, hq], label: "forward 0.306 ms", color: "#1c7ed6"}
      - {path: [hq, mpls, br1], label: "return 40.319 ms", color: "#1c7ed6", at: 1}
  - caption: In the end STAMP places all of the delay on the way toward br1. Moving br1's own traffic would not help; hq is the edge that must move.
    ports: {br1:mpls: {text: return 40.3 ms, tone: bad}, hq:mpls: {text: forward 0.3 ms, tone: ok}}
```

```quiz
question: "ping from br1 to hq stays at 0.6 ms all afternoon, while calls on the same tunnel break up. What is the most likely reason ping misses the problem?"
choices:
  - text: "The ICMP echo is a different Type-P from the voice packets, so a device that sorts by protocol, port or marking can treat it differently"
    correct: true
    why: "RFC 2330: a metric's value depends on the packet type. Something on the path is treating voice's packets worse than ICMP's."
  - text: "ping measures only one direction"
    why: "ping measures the round trip, both directions added up. Its blind spot here is the kind of packet, not the direction."
  - text: "0.6 ms is too small to read"
    why: "A round trip of 0.6 ms is a normal reading on this lab's links. The number is fine; it describes the wrong traffic."
```

## STAMP: a sender, a reflector and four timestamps

**The problem and why STAMP was designed.** STAMP is RFC 8762 (2020). It grew out of the Two-Way Active Measurement Protocol (TWAMP, RFC 5357), which itself built on the One-Way Active Measurement Protocol (OWAMP, RFC 4656). TWAMP required a separate control protocol over TCP port 862 to negotiate every test session before a single probe could fly. TWAMP's Appendix I describes TWAMP Light, which drops the control protocol; RFC 8762 does not say why operators wanted that, only that there was interest in a more straightforward mechanism with a separation of control (configuration or orchestration) from the test function.

RFC 8762 §1, citing Broadband Forum work, says interoperability among TWAMP Light implementations is difficult because "the composition and operation of TWAMP Light were not sufficiently specified". STAMP solves this by specifying the test packets tightly while leaving session setup to whatever orchestrator or configuration system manages the device—and keeping unauthenticated packets wire-compatible with TWAMP Light.

STAMP has two roles.

- The **Session-Sender** sends test packets over UDP, by default to port 862.
- The **Session-Reflector** receives each one and sends a reply back. A reply is the same size as the
  packet it answers, so both directions carry the same load.

```mermaid
sequenceDiagram
  participant S as Session-Sender (branch edge)
  participant R as Session-Reflector (head office edge)
  Note over S: T1 = sender's clock at send
  S->>R: Sequence Number, Timestamp T1
  Note over R: T2 = reflector's clock on arrival
  Note over R: T3 = reflector's clock at reply
  R->>S: its own Sequence Number, T3, T2, copies of the sender's number and T1, the TTL it saw
  Note over S: T4 = sender's clock on arrival
```

The sender's base packet is small: a Sequence Number (4 octets, starting at zero), a Timestamp (8 octets), an Error Estimate (2 octets) and 30 octets of must-be-zero padding, 44 octets in all. Those 30 zero octets exist so the request is as large as the base reflected packet, the symmetrical-size idea of RFC 6038 (RFC 8762 §4.2). The RFCs give no further reason; that equal sizes make forward and return packets meet the same size-dependent effects is the lab's inference, and neither RFC mentions amplification.

Each field in the reflector's 44-octet reply has a specific job in separating forward delay, return delay, and reflector processing time:

| Reply field | What it holds |
|---|---|
| Sequence Number | the reflector's own count (stateful) or a copy of the sender's (stateless), below |
| Timestamp | **T3**, the reflector's clock "at the start of transmitting" the reply |
| Receive Timestamp | **T2**, the reflector's clock when the test packet arrived |
| Session-Sender Sequence Number, Timestamp, Error Estimate | copies of what the sender sent, so **T1** comes back |
| Session-Sender TTL | the Time To Live (TTL) the test packet still had when it arrived at the reflector |

The fourth time, **T4**, is the sender's clock when the reply arrives; it never travels. The names T1 to T4
are the ones the Network Time Protocol (NTP) uses for the same four moments (RFC 5905 §8), and RFC 8972, the
STAMP extensions, calls the reflector's two times T2 and T3.

Timestamps use NTP's 64-bit format by default. A flag in the Error Estimate field, Z, says when they use the
Precision Time Protocol (PTP) format instead.

### From four timestamps to three delays

- **Round trip:** (T4 − T1) − (T3 − T2). The time the packet was away, minus the time it spent inside the
  reflector. RFC 5357 says the difference between the reflector's two timestamps "is the amount of time the
  packet was in transition in the Session-Reflector"; ping can't subtract it.
- **Forward delay**, sender to reflector: T2 − T1.
- **Return delay**, reflector to sender: T4 − T3.

The round trip uses each clock only against itself (T4 and T1 are both the sender's, T3 and T2 both the
reflector's), so it is right whatever the two clocks say. The one-way figures subtract one clock from the
other, so they are only as good as the agreement between the clocks.

**A worked example** (numbers chosen for the example, not measured). The forward path takes 20 ms, the
return path 60 ms, the reflector takes 0.3 ms to answer, and the clocks agree. Written in milliseconds from
the moment of sending: T1 = 0, T2 = 20.0, T3 = 20.3, T4 = 80.3.

| What | Formula | Result |
|---|---|---|
| Round trip | (80.3 − 0) − (20.3 − 20.0) | 80.0 ms |
| Forward | 20.0 − 0 | 20.0 ms |
| Return | 80.3 − 20.3 | 60.0 ms |
| What ping would suggest | half of about 80 ms each way | 40 ms each way, wrong in both directions |

```show
title: One STAMP exchange, and a delay ping can't place
text: Step through one test packet, its reply, and then the same exchange with delay added on the return path only.
simplifies: One tunnel drawn as one link; delays are the example's chosen numbers, not a measurement. The reflector's 0.3 ms is left out of the captions after the first step.
stage:
  nodes:
    br1: {at: [150, 200], label: "branch edge (sender)"}
    hq: {at: [850, 200], label: "head office (reflector)"}
  links:
    - {br1-hq: tunnel}
simulate:
  - caption: The sender writes T1 into the packet and sends it to the reflector's UDP port 862.
    send:
      - {from: br1, to: hq, label: "seq 0, T1 = 0", color: "#1c7ed6"}
    ports: {br1:hq: {text: T1 = 0, tone: ok}}
  - caption: The reflector notes T2 = 20.0 on arrival and T3 = 20.3 as it replies, and copies T1 back. The forward trip took 20 ms.
    send:
      - {from: hq, to: br1, label: "T1, T2 = 20.0, T3 = 20.3", color: "#c2255c"}
    ports: {hq:br1: {text: T2 20.0 / T3 20.3, tone: ok}}
  - caption: The reply arrives at T4 = 80.3. Round trip 80.0 ms, forward 20.0 ms, return 60.0 ms. A ping would report about 80 ms and nothing else.
    ports: {br1:hq: {text: T4 = 80.3, tone: ok}}
  - caption: Now 40 ms more delay appears on the return path only. Ping's round trip grows to about 120 ms, and ping can't say which way.
    send:
      - {from: hq, to: br1, label: "+40 ms on the return", color: "#c92a2a"}
    ports: {br1:hq: {text: RTT 120, tone: bad}}
  - caption: STAMP's timestamps say it. Forward is still 20 ms (T2 − T1); return is now 100 ms (T4 − T3). The fault is in the direction toward the branch.
    ports: {br1:hq: {text: return 100 ms, tone: bad}, hq:br1: {text: forward 20 ms, tone: ok}}
```

Knowing the direction matters for policy and for the ticket. RFC 7679, the one-way delay metric, lists the
reasons to measure each way: paths are often asymmetric, "round-trip measurements actually measure the
performance of two distinct paths together", and queues can differ even on symmetric paths. An edge can
only steer what it sends, so a return-path problem is for the far edge's policy to fix. `paths-steer-one-way`
lets you see ping blame the wrong side.

```quiz
question: "A STAMP sender records T1 = 0 ms and T4 = 50 ms. The reply carries T2 = 30 ms and T3 = 31 ms. What is the round-trip delay?"
choices:
  - text: "49 ms"
    correct: true
    why: "(T4 − T1) − (T3 − T2) = 50 − 1 = 49 ms: the millisecond the packet spent inside the reflector is taken out."
  - text: "50 ms"
    why: "That is what a ping-like measurement would show; it includes the reflector's 1 ms of processing."
  - text: "30 ms"
    why: "That is T2 − T1, the forward delay, and only if the two clocks agree."
```

### Stateless and stateful reflectors: which way was a packet lost?

**The trade-off.** RFC 8762 defines two reflector modes so operators can trade memory on the reflector against directional visibility.

A **stateless** reflector keeps zero per-session state and simply copies the sender's sequence number into its reply. That needs no per-session state on the reflector, at a cost: when a reply doesn't come, the sender knows only that the round trip failed, not whether the test packet died on the way out or its reply died on the way back.

A **stateful** reflector keeps its own counter per session and puts it in each reply, and then, in RFC 8762's words, "both near-end (forward) and far-end (backward) packet loss can be computed".

The lab's `nf-stamp` reflector is stateful: its number is the count of test packets it has received from
that sender so far. When answers go missing, the sender compares two gaps at the next answer that arrives.
The sender's copied-back numbers jump over every packet whose answer is missing. The reflector's count
moves on by one for each test packet that reached it. Reading those two gaps side by side tells you which
direction dropped the packets:

- **A gap in the sender's numbers alone**, while the reflector's count moves on by just one: the reflector
  never saw the missing packets. They were lost on the way out.
- **A gap in both**, the same size: the reflector counted the missing packets and answered them. The
  answers were lost on the way back.
- **A gap in both, but a smaller one in the reflector's count**: some of each. The packets the reflector
  counted died on the way back, the rest on the way out.

This is the same rule `paths-steer-one-way` uses, with the same numbers as its table.

```show
title: The reflector's count tells the way
text: Step through three answers that arrive at br1, with the sender's number and the reflector's count in each, from the table in paths-steer-one-way.
simplifies: Only the answers that arrive are drawn; the test packets and answers that were lost are counted in the captions. Numbers from the paths-steer-one-way README's table.
stage:
  nodes:
    br1: {at: [150, 210], kind: router, label: "br1 (sender)"}
    hq: {at: [850, 210], kind: router, label: "hq (stateful reflector)"}
  links:
    - {br1-hq: tunnel}
simulate:
  - caption: "An answer arrives with sender's number 10 and reflector's count 10. Every test packet so far was received and answered."
    send:
      - {from: hq, to: br1, label: "sender 10, count 10", color: "#1c7ed6"}
    ports: {br1:hq: {text: nothing lost, tone: ok}}
  - caption: "The next answer carries sender 13 and count 11. Packets 11 and 12 are missing, and the reflector counted only one more packet, 13 itself."
    send:
      - {from: hq, to: br1, label: "sender 13, count 11", color: "#1c7ed6"}
  - caption: The reflector never saw 11 and 12, so both were lost on the way out, toward hq.
    ports: {br1:hq: {text: 2 lost forward, tone: bad}}
  - caption: "Then sender 16 and count 14 arrive. Packets 14 and 15 are missing, and the count moved on by three, so the reflector got both missing packets."
    send:
      - {from: hq, to: br1, label: "sender 16, count 14", color: "#1c7ed6"}
  - caption: In the end br1 knows all four losses. 11 and 12 died on the way to hq; the answers to 14 and 15 died on the way back to br1.
    ports: {br1:hq: {text: "2 forward, 2 return", tone: bad}, hq:br1: {text: 2 answers lost, tone: bad}}
```

<details class="deeper"><summary>Going deeper: how nf-stamp settles the losses, and what it can't settle</summary>

The sender's code is in `labs/sdwan-paths/steer/configs/edge-init.sh` (the `nf-stamp` file it writes). When an
answer arrives, its `_settle()` step takes the sender numbers skipped since the last answer, and the number of
packets the reflector counted in between (its count now, minus its count last time, minus one for this
packet). That many of the skipped packets were lost on the way back; the rest on the way out.

- **Counts, not names.** The two numbers say how many were lost each way, not which ones. `nf-stamp` labels
  the first of the skipped packets "forward" and the rest "return"; the totals are right, the labels on single
  packets are a guess.
- **Losses after the last answer.** A packet is counted as lost when its answer is more than one second
  overdue (the sender's `wait`). If no later answer ever arrives, no count can settle it, and `nf-stamp send`
  prints it as "lost (forward or return)". In `paths-steer-one-way` Task 3, 2 of 14 losses ended that way.
- **What an edge judges.** The agent's `judged()` rule counts, against a class's loss limit, the losses on
  this edge's own way out plus the ones whose way isn't known yet. Return losses are left to the far edge,
  which measures that direction as its own way out.
- **Reordering.** A late answer that arrives after a newer one is dropped by the sender as already given up.
  The settling rule assumes answers arrive in order, which holds on the lab's links.

</details>

```quiz
question: "An answer arrives with sender's number 20 and reflector's count 18. The next answer to arrive carries sender 24 and count 20. How many test packets were lost each way?"
choices:
  - text: "Two on the way out, one on the way back"
    correct: true
    why: "21, 22 and 23 are missing. The count moved on by 2, one for 24 and one for a missing packet the reflector got, so one answer died on the way back and two packets never reached the reflector."
  - text: "Three on the way out"
    why: "Then the reflector would have counted only packet 24, and its count would read 19, not 20."
  - text: "Three on the way back"
    why: "Then the reflector would have counted all three missing packets plus 24, and its count would read 22."
```

### Authenticated mode

**The problem and why this design.** Unauthenticated STAMP packets carry no integrity protection, so on a path an attacker can reach, the numbers a controller acts on could be altered; RFC 8762 does not discuss steering. In **authenticated mode** each packet carries a Hashed Message Authentication Code (HMAC), specifically HMAC with the Secure Hash Algorithm SHA-256, truncated to 16 octets, and the base packet grows to 112 octets. STAMP uses HMAC-SHA-256 where TWAMP uses HMAC-SHA-1 (§4.6); the RFC does not say why. It leaves key distribution out ("outside the scope of this specification") so an external orchestrator, or a management system that uses the YANG data modeling language, can provision per-session keys.

Authentication protects integrity only; for confidentiality the RFC says STAMP must use a secured transport, for example an IPsec tunnel. Inside the SD-WAN's encrypted tunnels, the tunnel provides that.

## Clocks: when one-way numbers are real

The one-way delays above assumed the two clocks agree. RFC 7679 separates four ways a clock can be wrong:

| Term | Meaning | RFC 7679's example |
|---|---|---|
| synchronization | how far two clocks disagree with each other | one host 5.4 ms ahead of another |
| accuracy | how far a clock is from Coordinated Universal Time (UTC) | 27.1 ms behind UTC |
| resolution | the smallest step the clock moves in | an old host ticking every 10 ms |
| skew | how fast the error changes | gaining 1.3 ms per hour |

The first row is what this lesson calls the **clock offset**: how far one clock reads ahead of the other at
the same moment. For delay, only the offset (and resolution) count: "When computing delays, we are
interested only in the differences between clock values". If the reflector's clock is a fixed amount ahead,
every forward delay comes out that much too long and every return delay that much too short.

Take the worked example again with the reflector's clock 5 ms ahead: T2 reads 25.0 and T3 25.3, so forward
shows 25 ms and return 55 ms. The round trip is still 80.0 ms. An error that shows up with opposite signs
in the two directions, and leaves the round trip unchanged, is the signature of a clock offset, not of the
network. On a fast path the offset can be larger than the delay itself, and then one direction comes out
negative: no packet arrives before it was sent, so a negative one-way delay is always a clock problem.

```show
title: A clock offset moves time from one direction to the other
text: Step through a real exchange from paths-steer-stamp, then the same timestamps as a reflector whose clock ran 5 ms ahead would have written them.
simplifies: "Times are shown as microseconds past 04:05:40 in the lab's run (seq 0, paths-steer-stamp README, Task 2). The 5 ms offset is applied by hand for the example; in the lab both clocks are the same."
stage:
  nodes:
    br1: {at: [150, 210], kind: router, label: "br1 (sender clock)"}
    hq: {at: [850, 210], kind: router, label: "hq (reflector clock)"}
  links:
    - {br1-hq: tunnel}
simulate:
  - caption: br1 sends seq 0 at T1 = .855294. hq's clock reads T2 = .855648 when it arrives and T3 = .855663 when it answers.
    send:
      - {from: br1, to: hq, label: "T1 .855294", color: "#1c7ed6"}
    ports: {hq:br1: {text: "T2 .855648, T3 .855663", tone: ok}}
  - caption: The answer arrives at T4 = .855963. Forward 0.354 ms, return 0.300 ms, round trip 0.654 ms, as nf-stamp printed.
    send:
      - {from: hq, to: br1, label: "T4 .855963", color: "#1c7ed6"}
    ports: {br1:hq: {text: "fwd 0.354, ret 0.300", tone: ok}}
  - caption: Now suppose hq's clock ran 5 ms ahead. It would write T2 = .860648 and T3 = .860663 for the same moments.
    ports: {hq:br1: {text: "T2, T3 + 5 ms", tone: warn}}
  - caption: Forward would read 5.354 ms and return −4.700 ms. The round trip is still 0.654 ms, because it never mixes the two clocks.
    ports: {br1:hq: {text: "fwd 5.354, ret −4.700", tone: bad}}
  - caption: In the end the negative return delay gives it away. Packets can't arrive before they leave, so the clocks disagree, by about 5 ms.
    ports: {br1:hq: {text: clock offset, tone: bad}}
```

### How good can clocks be?

- **NTP.** RFC 7679: "Ordinary application of NTP may allow synchronization to within several msec, but this
  depends on the stability and symmetry of delay properties among those NTP agents used, and this delay is
  what we are trying to measure."

  The reason is in NTP's own formula. It estimates the offset between two
  clocks as ½[(T2 − T1) + (T3 − T4)] (RFC 5905 §8), which is exact only if both directions take the same
  time. In the example (20 ms out, 60 ms back) the estimate is off by half the difference, 20 ms. So NTP over
  the very path you want to measure can't make one-way results on that path trustworthy.
- **GPS.** RFC 7679 names receivers for the Global Positioning System (GPS) as one way to reach
  "within several tens of usec".
- **PTP.** The Precision Time Protocol, standard 1588 of the Institute of Electrical and Electronics Engineers (IEEE), is built for this; the `services-ptp` lab shows it. STAMP can
  carry its timestamp format.

RFC 8972 lets a reflector say how good its timestamps are. Its Timestamp Information extension reports the
clock's source (NTP, PTP, GPS and others, or "Local free-running") and how each timestamp was taken:
with hardware assistance, by software on the host, or by the control plane.

**In the labs** every node is a container on the same Linux kernel. Linux time namespaces "do not virtualize
the CLOCK_REALTIME clock" (time_namespaces(7)), so every container reads the same wall clock and one-way
results are meaningful there. That makes the lab a fair place to learn the method, and it is not how a real
branch and head office stand. Across the Internet you'd use STAMP's round trip and its loss per direction,
and trust one-way delay only with a time source the edges share.

<details class="deeper"><summary>Going deeper: the Error Estimate field, and a clock that drifts</summary>

Every STAMP timestamp travels with a 2-octet **Error Estimate**, in the format OWAMP defined (RFC 4656 §4.1.2):

| Bits | Name | Meaning |
|---|---|---|
| 1 | S | set if the clock is synchronized to UTC from an external source |
| 1 | Z | in STAMP, set when the timestamp uses PTP's format instead of NTP's (RFC 8762) |
| 6 | Scale | a power of two |
| 8 | Multiplier | must not be zero |

The error is Multiplier × 2^−32 × 2^Scale seconds. Written in hexadecimal, `0x8001` would be S = 1, Scale 0,
Multiplier 1: an error of 2^−32 s, about 0.23 nanoseconds. `nf-stamp` writes `8C01` (the `ERR_EST` line in its source): S = 1, Scale 12, Multiplier 1, which is
2^12 × 2^−32 s, about 1 microsecond.

That is a fixed value the lab writes, not a measurement; a comment beside it notes that the `time.time()` it calls resolves
about a quarter of a microsecond. A real sender should fill the field from its clock's actual state, and a receiver
should read it before trusting a one-way figure.

**Skew** is the fourth row of RFC 7679's table, and it matters for long measurements. A clock that gains
1.3 ms per hour adds 1.3 ms to the offset every hour, so forward delay seems to creep up and return delay
down, slowly and in step. Over a 10-second window that is a few microseconds, far below what an edge
decides on; over a day it is tens of milliseconds. RFC 5481's remark that the error cancels "as long as the
error is constant" is the reason delay variation tolerates offset but not unlimited skew.

**Where the clocks came from.** NTP's research project at the University of Delaware names David Mills, graduate students and many
volunteers as the researchers involved; NTP's version 1 specification is RFC 1059, from July 1988
([NTP research project](https://www.eecis.udel.edu/~mills/ntp.html)). Version 4, RFC 5905 of June 2010, still lists Dr.
David L. Mills of the University of Delaware first among its authors
([RFC 5905](https://www.rfc-editor.org/rfc/rfc5905.html)).

PTP was written for measurement and control systems: IEEE 1588-2002 is titled "Standard for a Precision Clock
Synchronization Protocol for Networked Measurement and Control Systems", and was revised in 2008 and 2019
([IEEE 1588-2008](https://standards.ieee.org/ieee/1588/4355/)).

</details>

```quiz
question: "STAMP from br1 to hq reports forward 12.4 ms, return −11.9 ms and round trip 0.5 ms. What do you conclude?"
choices:
  - text: "hq's clock reads about 12 ms ahead of br1's; the path itself is fast"
    correct: true
    why: "A negative one-way delay can only come from the clocks. The round trip, which uses each clock only against itself, says the path takes 0.5 ms."
  - text: "The forward path has 12 ms of queueing delay"
    why: "Then the round trip would be at least 12 ms. It is 0.5 ms, so the 12 ms is only in the clocks' disagreement."
  - text: "Answers are overtaking test packets on the way back"
    why: "Nothing arrives before it is sent. Reordering changes which answer comes first, not the sign of a delay."
```

## Delay variation: two ways to count it

`wan-reading-sd-wan` showed RTP's smoothed jitter, the number a phone reports. IPPM defines delay
variation from one-way delays, in two forms that answer different questions (RFC 5481 compares them).

- **IP Packet Delay Variation (IPDV, RFC 3393):** each packet's delay minus the previous packet's. It can be
  negative, its mean is usually zero, and it shows how quickly the delay changes.
- **Packet Delay Variation (PDV):** each packet's delay minus the smallest delay in the interval. It is
  never negative, and it shows how far behind the fastest packet the others arrive.

Both subtract delay from delay, so a constant clock offset cancels: RFC 5481 notes the error "will cancel as
long as the error is constant". Delay variation is therefore trustworthy even where one-way delay isn't, as
long as the clocks don't drift much during the interval.

For a service level, RFC 5481 prefers PDV: "The one-sided PDV distribution can be constrained with a single
statistic, such as an upper percentile". IPDV is two-sided and has "no universal summary statistic"
([RFC 5481](https://www.rfc-editor.org/rfc/rfc5481.html)).

**Why PDV anchors to the minimum delay.** A voice receiver's **jitter buffer** (RFC 5481 says de-jitter buffer) holds
every packet long enough to smooth the stream (§7.1.2). The packet with the minimum delay is aligned to wait the longest in the buffer, and packets with longer delays than the buffer accommodates are discarded.

The RFC says the range (max minus min) or the 99.9th percentile of PDV is closely related to the buffer size needed, and a 99th percentile figure tells how long waiting lets 99% of late packets arrive for use by forward error correction (FEC, which the next lesson explains). A limit such as "99th percentile PDV
under 20 ms" (an example, not a standard) means something a voice engineer can use; "jitter 5 ms" doesn't
until you say which formula.

### The formulas, side by side

So here are the formulas, the lab's included. The `paths-steer` agent summarizes each probe stream over its
window with `summarize()` (in `steer/configs/edge-init.sh`, and the same code in `ctl.sh`).

| Figure | How it is computed | Where |
|---|---|---|
| the lab's **delay** | plain mean of the answered probes' one-way delays in the window | `summarize()`: `delay_forward`, `delay_return` |
| the lab's **jitter** | mean of the absolute change from one answered probe's delay to the next one's: the mean of \|IPDV\| over consecutive probes | `summarize()`: `jitter_forward`, `jitter_return` |
| IPDV | one packet's delay minus a chosen earlier packet's, signed; consecutive packets are the usual choice | RFC 3393 |
| PDV | each packet's delay minus the smallest in the interval; summarized by a high percentile | RFC 5481 |
| RTP interarrival jitter | the change in transit time between consecutive RTP packets, absolute, smoothed: J = J + (\|D\| − J) / 16 | RFC 3550 §6.4.1 |

The lab's jitter and RTP's jitter start from the same thing, the absolute IPDV of consecutive packets. RTP
smooths it so recent packets weigh most; the lab takes a plain mean over 10 seconds of probes. Neither is PDV.
So voice's limit, written `jitter: 40` in the lab's intent, means "mean absolute change between consecutive
probes, forward direction, over 10 seconds, above 40 ms".

```show
title: Three real probes, three delay variation figures
text: Step through the forward delays of three STAMP probes from paths-steer-stamp and work out IPDV, PDV and the lab's jitter from them.
simplifies: "Three probes (seq 0 to 2, br1 to 10.201.0.2, paths-steer-stamp README, Task 2); the agent's window holds about a hundred. Rounded as summarize() rounds, to 0.01 ms."
stage:
  nodes:
    br1: {at: [150, 210], kind: router, label: "br1 (sender)"}
    hq: {at: [850, 210], kind: router, label: "hq (reflector)"}
  links:
    - {br1-hq: tunnel}
simulate:
  - caption: Three probes arrive with forward delays of 0.354, 0.266 and 0.341 ms.
    send:
      - {from: br1, to: hq, label: "0.354 / 0.266 / 0.341 ms", color: "#1c7ed6"}
    ports: {hq:br1: {text: 3 delays, tone: ok}}
  - caption: "IPDV, each delay minus the one before: −0.088 ms, then +0.075 ms. Signed, so a mean of them would nearly cancel."
    ports: {hq:br1: {text: "IPDV −0.088, +0.075", tone: info}}
  - caption: "PDV, each delay minus the smallest (0.266): 0.088, 0 and 0.075 ms. Never negative; the largest, 0.088 ms, is how much buffer would cover these three."
    ports: {hq:br1: {text: "PDV 0.088, 0, 0.075", tone: info}}
  - caption: "The lab's jitter is the mean of the absolute IPDV values: (0.088 + 0.075) / 2 = 0.08 ms. Its delay is the plain mean, 0.32 ms."
    ports: {br1:hq: {text: "jitter 0.08, delay 0.32", tone: ok}}
  - caption: In the end the three figures say 0.08, 0.088 and two signed steps about the same probes. A jitter number means nothing until you know which one it is.
    ports: {br1:hq: {text: say which formula, tone: warn}}
```

<details class="deeper"><summary>Going deeper: RTP's jitter formula, and why it needs no synchronized clocks</summary>

RFC 3550 defines, for two RTP packets i and j, D(i,j) = (Rj − Ri) − (Sj − Si): the difference in their
arrival times R minus the difference in their RTP timestamps S. Rearranged, it is (Rj − Sj) − (Ri − Si),
the change in each packet's "relative transit time". The sender's and receiver's clocks never have to agree,
because the unknown offset is in both transit times and cancels: the same reason IPDV tolerates an offset.

The receiver updates its estimate with every packet: J(i) = J(i−1) + (|D(i−1,i)| − J(i−1)) / 16. The 1/16
is a gain: each new packet moves the estimate a sixteenth of the way toward its own |D|. RFC 3550 says the
gain gives "a good noise reduction ratio while maintaining a reasonable rate of convergence". With a packet
every 20 ms, a sudden change in jitter shows mostly within a few dozen packets, under a second of audio.

The lab's mean of |IPDV| over a 10-second window weighs every probe the same and forgets a probe the
moment it leaves the window. Both are fair choices; they give different numbers from the same packets.
RFC 3393 adds one more detail: IPDV is defined for a chosen pair of packets (its "selection function"),
and "consecutive packets" is one choice. In the lab, a lost probe is simply skipped, so a pair can span a
gap.

**Where the comparison came from.** RFC 5481 was written in March 2009 by Al Morton of AT&T Labs and Benoit Claise of Cisco Systems, as
an applicability statement comparing the two forms ([RFC 5481](https://www.rfc-editor.org/rfc/rfc5481.html)).

</details>

```quiz
question: "Two forward delay streams, in ms. Stream A: 20, 20, 20, 20, 60. Stream B: 20, 35, 20, 35, 20. Which stream does the lab's jitter rate worse, and which needs the larger jitter buffer?"
choices:
  - text: "The lab's jitter rates B worse (15 ms against 10 ms), but A needs the larger buffer (PDV 40 ms against 15 ms)"
    correct: true
    why: "Mean |IPDV|: A has one 40 ms step in four (10 ms), B four 15 ms steps (15 ms). PDV: A's slowest packet is 40 ms behind its fastest, B's only 15 ms."
  - text: "B is worse on both"
    why: "B swings often but by only 15 ms. A's one late packet is 40 ms behind, and a buffer must cover it."
  - text: "A is worse on both"
    why: "A's mean |IPDV| is 40 ms spread over four steps, 10 ms, below B's 15 ms."
```

## Loss, one way

RFC 7680 defines one-way loss per packet: 0 if it arrived, 1 if it didn't arrive "within the loss threshold
waiting time, Tmax". Three of its rules matter for probes:

- A packet that arrives too late counts as lost. The RFC's comment: "An audio playback packet, for example,
  that arrives only after the playback point may as well have been lost." Pick Tmax to match the class.
  `nf-stamp`'s Tmax is one second, the sender's `wait`.
- A corrupted packet counts as lost.
- A duplicated packet counts once, as received.

The other limit is arithmetic. A window of N probes can only show loss in steps of 1/N: with five probes,
0%, 20%, 40% and so on. To show 1% at all you need at least a hundred probes in the window. The
`paths-steer` agent sends ten probes a second per path and class and judges the last 10 seconds
(`probe: {every: 0.1, window: 10}` in the intent), so its window holds about a hundred.

A hundred is needed, and it is not enough. Loss is random, so a window counts a sample of it. On a path
that really loses 1%, the chance that 100 probes all arrive is 0.99^100, about 37%: in more than a third of
the windows the edge sees no loss at all. The voice class leaves a path above 1%, which takes 2 or more
lost probes in 100. The table shows how often a window at each true loss rate stays at or below the limit.

| True loss on the path | Windows with no loss | Windows at or below 1% (0 or 1 lost of 100) |
|---|---|---|
| 1% | 37% | 74% |
| 2% | 13% | 40% |
| 5% | 0.6% | 3.7% |

So one window at 1% says little: a 2% path passes the voice limit in four windows out of ten. A 5% path is
caught almost every time. `paths-reading-policy` uses this when it sets windows and hold times.

```show
title: A hundred probes, three paths
text: Step through what a 10-second window of 100 probes sees on paths that really lose 1%, 2% and 5%, against the voice limit of 1%.
simplifies: "The percentages are binomial chances for 100 independent probes, worked out from the true loss rates; a real path's losses can come in bursts."
stage:
  nodes:
    br1: {at: [150, 210], kind: router, label: "br1 (sender)"}
    hq: {at: [850, 210], kind: router, label: "hq (reflector)"}
  links:
    - {br1-hq: tunnel}
simulate:
  - caption: br1 sends 100 probes in 10 seconds. The voice limit breaks at 2 or more lost, since 1 lost is exactly 1%.
    send:
      - {from: br1, to: hq, label: 100 probes in 10 s, color: "#1c7ed6"}
    ports: {br1:hq: {text: "limit: > 1%", tone: info}}
  - caption: The path really loses 1%. In 37% of windows no probe is lost; in 74% the window shows 1% or less.
    ports: {br1:hq: {text: "1%: 74% pass", tone: warn}}
  - caption: The path really loses 2%, twice the limit. Still 40% of windows show 1% or less.
    ports: {br1:hq: {text: "2%: 40% pass", tone: bad}}
  - caption: The path really loses 5%. Only 3.7% of windows stay at 1% or less, so nearly every window catches it.
    ports: {br1:hq: {text: "5%: 3.7% pass", tone: ok}}
  - caption: In the end a hundred probes can show 1% loss but can't reliably tell 1% from 2%. Longer windows, or several windows in a row, can.
    ports: {br1:hq: {text: one window is noisy, tone: warn}}
```

<details class="deeper"><summary>Going deeper: the arithmetic, and the metered path's ten probes</summary>

If each probe is lost independently with probability p, the number lost out of N follows a binomial
distribution. The chance that none of N is lost is (1 − p)^N; the chance of exactly one is N × p × (1 − p)^(N−1).
For N = 100 and p = 0.01: 0.99^100 ≈ 0.366, and 100 × 0.01 × 0.99^99 ≈ 0.370, so 0 or 1 lost happens about
74% of the time. For p = 0.02 the two are 0.133 and 0.271; for p = 0.05, 0.006 and 0.031.

On a metered transport the lab probes once a second (`metered_every: 1` in `ctl.sh`), so its window holds 10
probes and each lost one is 10% of it. That saves the metered link's data, and it means the window can't show
anything between 0% and 10%.

Real loss is often bursty: a queue overflows and several packets in a row are lost, then none for a while.
Bursts make windows even more uneven than the binomial numbers, because a window either catches a burst or
misses it.

</details>

```quiz
question: "A path really loses 2% of packets. The voice limit is 1% over a window of 100 probes. What will the edge most likely see?"
choices:
  - text: "Some windows above the limit and some below, changing from one window to the next"
    correct: true
    why: "About 40% of 100-probe windows show 0 or 1 lost at 2% true loss, so the verdict flips. Hold times and longer views are there to smooth that."
  - text: "Every window shows 2%"
    why: "2% is the average. Each window counts a random sample: 0, 1, 2, 3 or more lost probes."
  - text: "No window can show more than 1%, because a probe is only 1% of the window"
    why: "Each lost probe is 1%; three lost probes show 3%."
```

## When to send: periodic or random

**The problem.** Networks are full of hidden rhythms: router schedulers, periodic routing updates, link-layer framing cycles, and token-bucket shapers that refill on fixed ticks. `sla-steer` probes exactly once a second, and the `paths-steer` agent exactly every 0.1 seconds. RFC 2330 §11.1 warns that if the metric is itself periodic and the periods agree (or one is a multiple of the other), periodic sampling sees only part of the behavior, and that predictable sampling is open to manipulation if a component behaves differently just when samples arrive.

**Why Poisson sampling.** RFC 2330 §11.1.1 prefers exponentially distributed gaps (**Poisson sampling**) because new samples cannot be predicted, the sampling is unbiased, it is not prone to inducing synchronization, and it is not prone to manipulation by anticipating samples. STAMP doesn't fix the interval between test packets, so a sender is free to randomize it.

```show
title: A probe in step with the problem
text: Step through a path that drops packets for a short moment every second, probed once a second on the same beat, then at random gaps.
simplifies: "An example, not a measurement: the 1-second beat and the short drop are chosen to show RFC 2330's warning."
stage:
  nodes:
    br1: {at: [150, 210], kind: router, label: "br1 (sender)"}
    hq: {at: [850, 210], kind: router, label: "hq (reflector)"}
  links:
    - {br1-hq: tunnel}
start:
  ports: {hq:br1: {text: "drops at :00.5 each second", tone: warn}}
simulate:
  - caption: Something on the path drops packets for a moment at half past every second. The probes leave on the whole second.
    send:
      - {from: br1, to: hq, label: "probe at :00.0", color: "#1c7ed6"}
    ports: {br1:hq: {text: 0% loss, tone: ok}}
  - caption: Every probe lands between the drops, second after second. The path looks perfect while real traffic loses packets.
    send:
      - {from: br1, to: hq, label: "probe at :01.0", color: "#1c7ed6"}
  - caption: The sender switches to random gaps. Some probes now land on the drops.
    send:
      - {from: br1, to: hq, label: "probe at :02.5", color: "#1c7ed6", drop: "dropped"}
    ports: {br1:hq: {text: loss seen, tone: bad}}
  - caption: In the end the random probes show the loss in about the share of time it lasts. The periodic ones never saw it at all.
    ports: {br1:hq: {text: unbiased estimate, tone: ok}}
```

```quiz
question: "A provider's shaper empties its bucket on a fixed 100 ms cycle, and br1's probes leave every 100 ms. What should you change to measure what voice really gets?"
choices:
  - text: "Send the probes at random gaps with the same average rate"
    correct: true
    why: "Random gaps can't stay in step with a cycle, so the probes sample every part of it. RFC 2330 recommends Poisson sampling for this."
  - text: "Send probes twice as often, every 50 ms"
    why: "50 ms is still in step with a 100 ms cycle: every probe falls at one of two fixed points in it."
  - text: "Make the probes larger"
    why: "Size is part of Type-P, but it doesn't fix the timing problem; the probes would still arrive at the same point in each cycle."
```

## Passive numbers: what real traffic already tells you

Active probes say how a path treats test packets. Passive numbers come from the traffic itself, so they
describe what users really got, with the limit that they exist only where traffic runs. Two sources are
useful to an SD-WAN team, and both are measured by the hosts at the ends, not by the edge in between.

**TCP's own round-trip time.** Every TCP sender times its segments against their acknowledgments, because it
needs a round-trip time (RTT) to set its retransmission timer. RFC 6298 keeps a smoothed RTT (SRTT) and its
variation (RTTVAR), each updated with every new sample. On Linux, `ss -ti` prints them per connection as
`rtt:<srtt>/<rttvar>` in milliseconds (ss(8)). `-t` asks for TCP sockets and `-i` for TCP's internal
information. In `tcp-flow-control-window-scaling` one run printed `rtt:103.57/1.756`: about 104 ms round
trip, varying by under 2 ms.

The catch for an SD-WAN edge: it forwards users' TCP, it doesn't end it. `ss` on the edge lists only the
edge's own connections, such as the agent's calls to the controller. The users' RTTs live on the users'
hosts and servers, or in a device that watches the flows go past.

**RTCP reports.** A phone sends RTCP reports alongside each RTP stream (RFC 3550 §6.4). A Receiver Report
carries, for each stream it receives: the fraction lost since the last report, the cumulative number lost,
the interarrival jitter, and two times for the round trip. In `voip-rtp-quality-jitter-and-loss`, the phone's
`phone quality` output prints the result as an `RTT msec` line, 0.305 to 0.808 ms on the lab's local area networks (LANs).

The round trip from RTCP works like STAMP's. A Sender Report carries the sender's NTP time. The other end
echoes its middle 32 bits as the "last SR timestamp" and adds the delay since last Sender Report (DLSR),
how long it held the report before answering. On arrival at time A, the sender computes A − last SR − DLSR:
the time away, minus the time spent at the far end, as STAMP subtracts T3 − T2.

```show
title: A round trip from RTCP, with RFC 3550's own numbers
text: Step through the example in RFC 3550 §6.4.1, where a Sender Report goes out and a Receiver Report comes back.
simplifies: "The numbers are RFC 3550's Figure 2, in seconds of NTP time; the report's other fields are left out."
stage:
  nodes:
    a: {at: [150, 210], kind: phone, label: "phone A (sends SR)"}
    b: {at: [850, 210], kind: phone, label: "phone B (answers)"}
  links:
    - {a-b: RTP and RTCP}
simulate:
  - caption: Phone A sends a Sender Report stamped 46853.125 s of NTP time.
    send:
      - {from: a, to: b, label: "Sender Report, 46853.125 s", color: "#2b8a3e"}
    ports: {a:b: {text: "sent 46853.125", tone: ok}}
  - caption: Phone B holds it 5.250 s before its next Receiver Report, which echoes the timestamp and says how long it waited (DLSR).
    send:
      - {from: b, to: a, label: "last SR 46853.125, DLSR 5.250", color: "#c2255c"}
    ports: {b:a: {text: "held 5.250 s", tone: info}}
  - caption: The Receiver Report arrives when A's clock reads 46864.500 s.
    ports: {a:b: {text: "arrived 46864.500", tone: ok}}
  - caption: "In the end A works out 46864.500 − 46853.125 − 5.250 = 6.125 s of round trip, using only its own clock for the two times it subtracts."
    ports: {a:b: {text: "RTT 6.125 s", tone: ok}}
```

<details class="deeper"><summary>Going deeper: where passive numbers fall short for path selection</summary>

- **Only paths with traffic.** A passive number exists for the path a call or a connection is on. The idle
  path, the one the edge might move traffic to, has none.
- **At the ends, not at the edge.** TCP's RTT is on the hosts; RTCP is between the phones (or a phone and a
  private branch exchange (PBX)). An edge would have to parse the traffic to read it.
- **Encrypted reports.** Secure RTP (SRTP, RFC 3711) can encrypt RTCP's report contents as well as the voice,
  and then a device in the path can't read them at all. The IP telephony module's SRTP lab encrypts calls this way.
- **TCP's RTT includes the far host.** A delayed acknowledgment or a busy server adds to the sample, just as a
  busy reflector would, and no field takes it out.
- **The better evidence afterwards.** For a ticket such as "calls were bad at 3 p.m.", the phones' own
  reports are the record of what users heard. Probes are the record of what the edge believed.

</details>

```quiz
question: "You want the round-trip time users' file transfers get between the branch and head office. Where do you run `ss -ti`?"
choices:
  - text: "On a branch PC or the head office file server, where the TCP connections end"
    correct: true
    why: "TCP's RTT is kept by the two hosts at the ends of each connection. Those are the only places `ss` can show it."
  - text: "On br1, the branch edge, because every transfer goes through it"
    why: "The edge forwards the packets but doesn't end the connections; `ss` there lists only the edge's own sockets."
  - text: "On the provider's router in the middle"
    why: "It forwards packets too, and has no TCP state for users' connections."
```

## A probe must be treated like its class

A probe stands in for a class of traffic. Its number is only meaningful if the network treats it the same
way: same tunnel, same marking, same queue at every hop that sorts traffic.

RFC 4594 maps Telephony to the Differentiated Services Code Point (DSCP) Expedited Forwarding (EF), and the
`qos` module put EF into a priority queue. A probe sent with the default marking waits in the default queue
instead.

```show
title: A probe in the wrong queue reports the wrong path
text: Step through an edge whose voice is marked EF and whose probe isn't, while a backup fills the default queue.
simplifies: The edge's two queues are drawn as nodes in front of one WAN link; the far end and the reflector's queues are left out.
stage:
  nodes:
    phone: {at: [80, 90], kind: phone, label: phone}
    backup: {at: [80, 330], kind: server, label: "backup + probe"}
    pq: {at: [400, 90], label: "priority queue (EF)"}
    dq: {at: [400, 330], label: default queue}
    wan: {at: [720, 210], label: private WAN link}
    hq: {at: [930, 210], label: head office}
  links:
    - {phone-pq: EF}
    - {backup-dq: unmarked}
    - pq-wan
    - dq-wan
    - wan-hq
simulate:
  - caption: A large backup starts. Its packets fill the default queue; voice, marked EF, still leaves first from the priority queue.
    send:
      - {path: [backup, dq, wan, hq], label: backup, color: "#e8590c"}
      - {path: [phone, pq, wan, hq], label: voice, color: "#2b8a3e"}
    ports: {dq:backup: {text: queue filling, tone: warn}}
  - caption: The probe, sent unmarked, waits behind the backup. It reports high delay and some loss for the private WAN.
    send:
      - {path: [backup, dq, wan, hq], label: probe, color: "#1c7ed6", drop: "late"}
  - caption: The policy believes the probe and moves voice to broadband, although voice was doing well. The probe measured the backup's queue, not the path voice uses.
    send:
      - {path: [phone, pq, wan, hq], label: "voice was fine", color: "#2b8a3e"}
  - caption: The fix is a probe of voice's Type-P. Marked EF, the probe takes the priority queue and reports what voice actually gets, so voice stays.
    send:
      - {path: [phone, pq, wan, hq], label: "probe, EF", color: "#1c7ed6"}
    ports: {dq:backup: null}
```

The opposite mistake also happens: a probe in the priority queue keeps reporting a clean path while
unmarked business traffic suffers. Probe each class you steer, with that class's marking. The lab's agent
does: it sends a probe stream per class mark, with that class's DSCP, and `nf-stamp`'s reflector answers with
the DSCP the test packet arrived with.

Three more places where the probe and its class can be treated differently:

- **The tunnel header.** Inside a tunnel the marking that providers see is on the outer header. RFC 2983 §3.1
  describes two models: a **uniform** tunnel copies the inner DSCP to the outer header and copies the outer
  value back on decapsulation, so the tunnel has no impact on traffic conditioning, whereas a **pipe**
  tunnel hides the nodes between ingress and egress, and the egress uses the inner DSCP and discards the
  outer one. Linux's WireGuard chooses isolation by default: it writes no DSCP on the
  outer header and copies only the Explicit Congestion Notification (ECN) bits
  (`drivers/net/wireguard/send.c`, commented "0 for no outer TOS: no leak"). A provider queue sorting by DSCP
  then sees voice and probes as default traffic. `paths-steer-overlay-qos` captures the outer header on the
  wire and shows how the edge can let the provider see voice.
- **The reply.** The far end must reply with the same marking, or the return direction is measured in another
  class. RFC 5357 requires TWAMP's reflector to use the session's DSCP for its replies. RFC 8972's Class of
  Service extension lets a STAMP sender ask for a DSCP on the reply and learn what DSCP arrived at the
  reflector, which shows a provider rewriting markings.
- **The size.** A 44-octet probe and a 1,400-octet packet don't behave the same where links are slow or
  fragmentation happens. STAMP's reply matches the size the sender chose, and RFC 8972 adds padding to test
  larger sizes.

```quiz
question: "br1 marks voice and its probes EF inside a WireGuard tunnel that copies no DSCP to the outer header. The provider gives EF a priority queue, and its default queue is full. What do the probes report?"
choices:
  - text: "The default queue's delay, which is also what voice gets, because the provider sees both as unmarked"
    correct: true
    why: "In a pipe tunnel the provider sees only the outer header. Probe and voice share its default queue, so the probe is honest about voice, and both miss the priority queue."
  - text: "The priority queue's delay, because the probes are marked EF"
    why: "The EF mark is on the inner header, hidden inside the encrypted tunnel. The provider queues by the outer one."
  - text: "Nothing: WireGuard drops marked packets"
    why: "WireGuard carries them; it only leaves the outer header's DSCP at zero."
```

## Security lens

- **An open reflector is a tool for others.** It answers anyone who sends to UDP 862. RFC 8762 requires that
  STAMP's control and management "MUST use the secured transport" and that test load be "carefully
  estimated". Answer only on tunnel addresses, and only from your own edges.
- **Forged results steer traffic.** If the probe crosses anything you don't control, use authenticated mode
  so a third party can't fake fast or slow replies. Inside the encrypted overlay the tunnel already protects
  them.
- **Measurement data maps your network.** Delay per path, per site, over time shows where your links and
  providers are. Keep the results where your other monitoring data is protected.

## Summary

- Active measurement sends its own packets, passive measurement watches real traffic, and hybrid measurement marks real traffic. Only active probes give a number for an idle path, which is why edges probe.
- Ping gives one number for two directions, hides the time the far end took to answer, and sends a packet that devices can treat differently from voice.
- STAMP's four timestamps give the forward delay (T2 − T1), the return delay (T4 − T3) and a round trip without the reflector's own time.
- The round trip is right whatever the two clocks say. One-way delays are only as good as the agreement between the clocks, and a negative one is always a clock problem.
- A stateful reflector's own count tells the sender how many packets were lost on the way out and how many on the way back. A stateless reflector can't.
- Delay variation cancels a constant clock offset. A jitter figure means something only with its formula: IPDV, PDV, RTP's jitter and the lab's jitter differ for the same packets.
- A window of N probes shows loss in steps of 1/N, and it is a random sample: a path that loses 2% shows 1% or less in about 40% of 100-probe windows.
- A probe must take the same tunnel, marking and queue as the class it stands for, or it reports a path that class never gets.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Active, passive, hybrid | sending test packets, only watching real traffic, or changing real traffic slightly to measure it | Three ways to measure |
| Type-P | the kind of packet a measurement used: its protocol, ports, size and marking | What ping tells you |
| STAMP | a standard format for test packets over UDP, with session setup left to a management system | STAMP |
| Session-Sender, Session-Reflector | the end that sends test packets, and the end that answers each one | STAMP |
| Stateful reflector | a reflector that counts the packets it receives per session and puts the count in each reply | Stateless and stateful reflectors |
| Clock offset | how far one clock reads ahead of the other at the same moment | Clocks |
| Skew | how fast a clock's error changes | Clocks |
| IP Packet Delay Variation (IPDV) | each packet's delay minus the previous packet's | Delay variation |
| Packet Delay Variation (PDV) | each packet's delay minus the smallest delay in the interval | Delay variation |
| Tmax | how long to wait before an unanswered packet counts as lost | Loss, one way |
| Poisson sampling | sending probes at random, exponentially distributed gaps, so they can't stay in step with the network | When to send |
| Uniform and pipe tunnels | a tunnel that copies the inner marking to the outer header, and one that keeps the two apart | A probe must be treated like its class |

## Check your understanding

1. A branch's round trip to head office rose from 30 ms to 90 ms. What does ping tell you about where the
   delay is, and what does STAMP add?

   <details class="deeper"><summary>Answer</summary>

   Ping only says the sum of both directions, and the far end's answering time, grew by 60 ms. STAMP's T2 −
   T1 and T4 − T3 say which direction grew (if the clocks agree), and T3 − T2 shows whether the reflector
   itself became slow.

   </details>

2. STAMP shows forward delay up by 8 ms and return delay down by 8 ms, and the round trip is unchanged. What
   happened?

   <details class="deeper"><summary>Answer</summary>

   Most likely the reflector's clock moved 8 ms ahead, for example after an NTP correction. A network change
   wouldn't shorten one direction by exactly what it lengthened the other while leaving the sum the same.

   </details>

3. Why can an SD-WAN edge trust a delay variation figure from two clocks that disagree by several
   milliseconds, but not a one-way delay figure?

   <details class="deeper"><summary>Answer</summary>

   Delay variation subtracts one packet's delay from another's, so a constant offset cancels. One-way delay
   contains the offset in full.

   </details>

4. With a stateless reflector, br1's answers stop for five seconds. What can br1 say about the direction of
   the loss, and what would a stateful reflector have added?

   <details class="deeper"><summary>Answer</summary>

   Nothing about direction: a stateless reflector copies only br1's own numbers, so a missing answer looks the
   same whichever way it died. A stateful reflector's count, in the first answer after the gap, says how many
   of the missing test packets reached it, so br1 can split the losses into way out and way back.

   </details>

5. The voice class's probe is sent without a DSCP marking. During a big backup it reports high delay and
   voice moves to broadband, though calls were clear. Why?

   <details class="deeper"><summary>Answer</summary>

   The probe waited in the default queue behind the backup, while voice, marked EF, used the priority queue.
   The probe measured a different class's treatment. Marking the probe like voice fixes it.

   </details>

## Where you'll see this

- `paths-steer-stamp`: the lab's STAMP reflector on each edge, a sender, the four timestamps read from real
  replies, and ping beside it.
- `paths-steer-one-way`: delay added on one direction only; ping blames the wrong side, STAMP doesn't. Loss
  on one direction, placed by the stateful reflector's count.
- `paths-steer-controller-loop`: the controller scoring each path per class from STAMP results, summarized
  with the delay and jitter formulas above.
- `paths-steer-overlay-qos`: the outer header's DSCP on the wire, and what the provider's queue can see.
- `paths-troubleshooting`: three tickets worked from the probes' own numbers, per direction, as evidence.
- `voip-rtp-quality-jitter-and-loss`: RTCP reports, a phone's jitter and RTT from real calls.
- `tcp-flow-control-window-scaling`: `ss -ti` and TCP's own RTT on a host.
- `services-ptp`: the clocks one-way measurement needs.
- `qos-diffserv`, `voip-qos-marking`: the EF marking the voice probe must share.

## Reference

- [RFC 8762](https://www.rfc-editor.org/rfc/rfc8762.html): Mirsky, Jun (ZTE Corporation), Nydell (Accedian Networks) and Foote (Nokia), STAMP, March 2020; §1 (interoperability of TWAMP Light, separation of control and test), §4 (stateless and stateful reflectors), §4.1 (UDP port 862), §4.2.1 and §4.3.1 (packet formats, 44 octets), §4.4 (HMAC-SHA-256 truncated to 128 bits, 112 octets), §4.5 (confidentiality), §4.6 (TWAMP Light interworking), §7 (security)
- [RFC 8972](https://www.rfc-editor.org/rfc/rfc8972.html): STAMP Optional Extensions, §4.3 Timestamp Information and §5.4, §5.5 (synchronization sources, timestamping methods), §4.4 Class of Service TLV
- [RFC 5357](https://www.rfc-editor.org/rfc/rfc5357.html): Hedayat, Krzanowski, Morton, Yum and Babiarz, TWAMP, October 2008; §1 (OWAMP has no two-way measurement, two-way needs no clock synchronization), §3.1 (control on TCP port 862), §3.5 (the DSCP of reflected test packets), §4.2.1 (Receive Timestamp, time in the reflector), Appendix I (TWAMP Light)
- [RFC 4656](https://www.rfc-editor.org/rfc/rfc4656.html): Shalunov, Teitelbaum, Karp, Boote and Zekauskas (Internet2, University of Wisconsin-Madison), OWAMP, September 2006; §1 (no interoperable standard for one-way tests, "as commonplace as" ping), §4.1.2 (the timestamp and Error Estimate format: S, Z, Scale, Multiplier)
- [RFC 5905 §8](https://www.rfc-editor.org/rfc/rfc5905.html#section-8): NTP's T1 to T4, offset and round-trip delay formulas; header and authors' addresses (Mills, University of Delaware, first author; June 2010)
- University of Delaware, [NTP research project](https://www.eecis.udel.edu/~mills/ntp.html): David Mills, graduate students and volunteers; RFC 1059, NTP version 1, July 1988
- IEEE, [IEEE 1588-2008](https://standards.ieee.org/ieee/1588/4355/): Standard for a Precision Clock Synchronization Protocol for Networked Measurement and Control Systems; supersedes 1588-2002, superseded by 1588-2019
- [RFC 2679](https://www.rfc-editor.org/rfc/rfc2679.html): Almes, Kalidindi and Zekauskas (Advanced Network & Services), A One-way Delay Metric for IPPM, September 1999, its clock terms and examples, §2.1 (asymmetric paths, asymmetric queueing) (Introduction)
- [RFC 7679](https://www.rfc-editor.org/rfc/rfc7679.html): Almes, Kalidindi, Zekauskas and Morton (editor), One-Way Delay Metric, January 2016, obsoletes RFC 2679; §1.1 (why one-way), §2 (synchronization, accuracy, resolution, skew), §3.5 (NTP and GPS), §3.7.1 (errors from clocks)
- Juniper, [Supported RPM, TWAMP, STAMP, and Benchmarking Test Standards](https://networkingdocs.hpe.com/documentation/us/en/software/junos/standards/topics/concept/rpm.html): TWAMP (RFC 5357) on Junos OS and Junos OS Evolved, STAMP (RFC 8762) on Junos OS Evolved (Introduction)
- [RFC 7680](https://www.rfc-editor.org/rfc/rfc7680.html): One-Way Loss Metric, §2.4 and §2.5 (Tmax, late, corrupted and duplicated packets)
- [RFC 3393](https://www.rfc-editor.org/rfc/rfc3393.html): IP Packet Delay Variation, selection functions; [RFC 5481](https://www.rfc-editor.org/rfc/rfc5481.html): Morton and Claise, Packet Delay Variation Applicability Statement, March 2009, §4.1, §4.2, §7.1, §7.1.2 (minimum-delay anchor, de-jitter buffer sizing, high percentiles)
- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html): RTP, §6.4.1 (Receiver Report fields, interarrival jitter J = J + (|D| − J)/16, round trip A − LSR − DLSR and its Figure 2 example), Appendix A.8
- [RFC 6298](https://www.rfc-editor.org/rfc/rfc6298.html) §2: TCP's SRTT and RTTVAR; [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-t`, `-i` and the `rtt:` field
- [RFC 3711](https://www.rfc-editor.org/rfc/rfc3711.html) §3.4: SRTCP, encrypted and authenticated RTCP
- [RFC 2330](https://www.rfc-editor.org/rfc/rfc2330.html): Paxson, Almes, Mahdavi and Mathis, IPPM Framework, May 1998 (header and authors' addresses), §11.1 and §11.1.1 (periodic and Poisson sampling), §13 (packets of Type P)
- [RFC 2681 §2.6](https://www.rfc-editor.org/rfc/rfc2681.html#section-2.6): Round-trip Delay Metric, ping as a round-trip measure and its uncertainties
- [RFC 7799](https://www.rfc-editor.org/rfc/rfc7799.html): Active and Passive Metrics and Methods, §3.4, §3.6, §3.8; [RFC 9341](https://www.rfc-editor.org/rfc/rfc9341.html): Alternate-Marking Method
- [RFC 4594](https://www.rfc-editor.org/rfc/rfc4594.html): Figure 3, Telephony → EF; [RFC 2983](https://www.rfc-editor.org/rfc/rfc2983.html) §3.1: uniform and pipe tunnel models
- [Linux drivers/net/wireguard/send.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/drivers/net/wireguard/send.c): the outer header's DS field, ECN only (`ip_tunnel_ecn_encap(0, …)`)
- [time_namespaces(7)](https://man7.org/linux/man-pages/man7/time_namespaces.7.html): CLOCK_REALTIME is not virtualized
- The lab's own files: `labs/sdwan-paths/steer/configs/edge-init.sh` (`nf-stamp`: stateful reflector, `_settle()`, `wait`, `ERR_EST`; `summarize()` and `judged()`), `steer/configs/ctl.sh` (probe defaults `every: 0.1`, `window: 10`, `metered_every: 1`); outputs from the `paths-steer-stamp` and `paths-steer-one-way` READMEs
