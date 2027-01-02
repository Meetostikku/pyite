# Queuing, scheduling and AQM

## Introduction

**What it is.** At a busy port a router decides three things about every packet: which queue it
joins, which queue sends next, and whether to drop or mark it before the queue is full. The second is
**scheduling**; the third is active queue management (AQM). A scheduler divides the line between
classes, and queue management keeps each queue short. `qos-primer` tells the module's story, and
`qos-reading-rates-and-queues` explains each scheduler and algorithm in depth.

**Where it came from.** Demers, Keshav and Shenker described fair queuing in 1989. M. Shreedhar
and George Varghese presented Deficit Round Robin (DRR) in 1995 ([Efficient Fair Queuing using
Deficit Round Robin](https://people.cs.rutgers.edu/~sn624/552-S24/papers/drr.pdf)). Sally Floyd and
Van Jacobson of Lawrence Berkeley Laboratory published Random Early Detection (RED) in 1993 ([Random
Early Detection Gateways](https://www.icir.org/floyd/papers/early.twocolumn.pdf)). In practice the
tuning was enough to keep RED switched off by default, and in 2015 the Internet Engineering Task
Force (IETF) stopped recommending it as the default ([Request for Comments (RFC) 7567
§1.2](https://www.rfc-editor.org/rfc/rfc7567.html#section-1.2)).

Explicit Congestion Notification (ECN), a mark instead of a drop, took a while to become possible.
K. Ramakrishnan, Sally Floyd and David Black standardized the mark in September 2001, in [RFC
3168](https://www.rfc-editor.org/rfc/rfc3168.html). The problem of queues that stay full got its name
later: Jim Gettys and Kathleen Nichols described it as bufferbloat in 2011 ([Bufferbloat: Dark
Buffers in the Internet](https://web.mit.edu/6.033/2015/wwwdocs/papers/gettys.pdf)).

**Where this lab fits.** This is the third hands-on lab of the QoS module, after `qos-diffserv`
marked the traffic and `qos-policing-shaping` held it to a rate. Here you give each class its own lane
and keep the lanes short. `qos-troubleshooting` closes the module.

## Before you start

- `qos-diffserv`: the marks this lab sorts by, and `r1`'s priority band for Expedited Forwarding (EF).
- `qos-policing-shaping`: the token bucket, which polices the voice lane in Part 3, and how the
  Transmission Control Protocol (TCP) reacts to loss.
- `tcp-queues-ecn-fq-codel` (optional): Controlled Delay (CoDel) and flow queuing in detail.

## Scenario

The branch office from `qos-diffserv` has a new video room system, `cam`, which marks its video
`AF41`. That is an Assured Forwarding (AF) mark, the one Request for Comments (RFC) 4594 suggests
for video calls. `r1` already marks the phones' traffic EF and remarks the data Local Area Network
(LAN) to best effort. It trusts `cam`'s marks. But its queue towards head office only knows two kinds
of packet: EF, and everything else. Video stutters whenever someone uploads.

In this lab you:

- give video its own lane, and see what strict priority does when a lane gets greedy;
- replace it with a scheduler that shares by weight;
- put a cap on the voice lane;
- keep the best-effort lane's queue short.

| Node | Role | Interfaces |
|---|---|---|
| `phone` | desk phone (host) | eth1 `192.168.1.10/24` |
| `cam` | video room system (host) | eth1 `192.168.4.10/24` |
| `pc` | laptop (host) | eth1 `192.168.3.10/24` |
| `r1` | office router (FRR) | eth1 `192.168.1.1/24` voice, marks EF; eth3 `192.168.3.1/24` data, remarks to 0; eth4 `192.168.4.1/24` video, trusted; eth2 `10.0.1.0/31` → r2, shaped to 4 Mbit/s |
| `r2` | provider router (FRR) | eth1 `10.0.1.1/31`; eth2 `192.168.2.1/24`; adds 10 ms each way |
| `server` | head office (host) | eth1 `192.168.2.10/24`; iperf3 on ports 5201–5203 |

Each host's gateway is `r1`'s address on its LAN (`.1`). `r1`'s queue towards `r2` is built with
Linux `tc`. A Hierarchy Token Bucket (HTB) class shapes the line to 4 megabits per second (Mbit/s).
A scheduler under it, `10:`, decides which band sends next. A **band** is one of the scheduler's
queues; this lab also calls it a lane.

```bash on:r1
tc qdisc show dev eth2
tc filter show dev eth2 parent 10:
```

## Concepts for this lab

This section covers what the Parts use. `qos-reading-rates-and-queues` goes deeper.
`qos-diffserv` and `qos-policing-shaping` built the marking and the rate limits this lab starts
from.

### Three decisions at a busy port

Every packet leaving a congested port goes through three separate decisions, and each has its own
tool:

| Decision | Tool | In this lab |
|---|---|---|
| which queue does it join? | a **classifier** | `flower` filters on the Differentiated Services Code Point (DSCP) |
| which queue sends next? | a **scheduler** | `prio` (Part 1), then `ets` (Part 2) |
| should it be dropped, or marked, before the queue is full? | **queue management** | a policer on the voice class (Part 3), early drops (Part 4) |

None of them matters unless a queue actually forms. So `r1` shapes the line to 4 Mbit/s, with
`htb` at the top of its queue tree. That makes `r1`'s port the bottleneck. The queues, and the
decisions, then happen where you control them, not somewhere further on.

Keeping the decisions apart is deliberate. A scheduler divides bandwidth between classes; queue
management decides how long a queue may get. They solve different problems at different speeds, and
a network may well need both ([RFC 7567
§2.1](https://www.rfc-editor.org/rfc/rfc7567.html#section-2.1)). It also helps when something looks
wrong: a class that gets too little needs a different scheduler or weight, while a class that waits
too long needs a shorter queue.

### How long a queue makes you wait

A packet's wait is the bytes queued ahead of it, divided by the rate they leave at. At 4 Mbit/s,
500,000 bytes leave a second. So a queue of 100 full-size packets (150,000 bytes) takes
300 milliseconds (ms) to drain. The same 100 packets would take 0.12 ms on a 10 Gbit/s link.

Tools show a queue's **length**, in packets or bytes. Users feel its **delay**.

That gap is an old source of trouble. A queue length that is harmless on a fast link is ruinous on a
slow one, yet one size of buffer often has to serve many speeds. A 128-kilobyte buffer, for example,
takes about a third of a second to empty at 3 Mbit/s and about a second at 1 Mbit/s (the lesson's
own arithmetic). The general problem, excessively large and frequently full buffers, is called
**bufferbloat** ([Bufferbloat: Dark Buffers in the
Internet](https://web.mit.edu/6.033/2015/wwwdocs/papers/gettys.pdf)).

### Schedulers

Each time the line is free, a **scheduler** picks which queue sends next. These are the common ways
to pick:

| Scheduler | How it picks | Strength | Weakness |
|---|---|---|---|
| first in, first out | one queue, in arrival order | simple | no classes at all |
| **strict priority** | the highest non-empty queue, always | lowest possible delay for the top queue | a busy top queue **starves** the others |
| **weighted round robin** | each queue in turn, a number of packets per turn | shares the line by weight | big packets get more than their share |
| **Deficit Round Robin** (DRR) | each queue in turn, a number of **bytes** per turn (its quantum) | fair in bytes, whatever the packet sizes | no delay guarantee for any one class |
| **Enhanced Transmission Selection** (ETS) | the first bands strict, the rest DRR | the usual design: a strict lane for voice, shares for the rest | the strict lane still needs a cap |

DRR keeps a **deficit counter** per queue. Each turn adds the queue's quantum to it. The queue
sends packets while the counter covers the next one, and keeps what's left for its next turn. Here
it is worked through with quanta of 3,000 and 2,000 bytes and 1,500-byte packets:

| Turn | Video queue (quantum 3,000) | Upload queue (quantum 2,000) |
|---|---|---|
| 1 | counter 3,000: sends 2 packets, 0 left | counter 2,000: sends 1 packet, 500 left |
| 2 | counter 3,000: sends 2 packets, 0 left | counter 2,500: sends 1 packet, 1,000 left |
| 3 | counter 3,000: sends 2 packets, 0 left | counter 3,000: sends 2 packets, 0 left |

Over three turns, video sends 6 packets and the upload 4: 60% and 40%, exactly the ratio of the
quanta. A queue that's empty when its turn comes is skipped, and its counter is reset. The other
queue then gets the whole line. So weights are **minimums**, not limits.

The deficit counter looks like bookkeeping, but it's the invention. Plain round robin counts
packets, so a queue of large packets takes more than its share. The exact cure, fair queuing, keeps
packets sorted by when they should finish. Its work grows with the logarithm of the number of active
flows.

DRR is the middle road: take simple turns and remember what each queue is still owed. The work per
packet stays the same however many queues there are, provided each quantum is at least the largest
packet, which suits hardware ([Efficient Fair Queuing using Deficit Round
Robin](https://people.cs.rutgers.edu/~sn624/552-S24/papers/drr.pdf)).

### Why strict priority needs a cap

Voice needs almost no queueing delay. Strict priority is the simplest scheduler that provides it: a
voice packet waits at most for the packet already on the wire ([RFC 3247
§5.1.1](https://www.rfc-editor.org/rfc/rfc3247.html#section-5.1.1)). Weighted schedulers can be
built to serve voice well too, with somewhat more delay or jitter ([RFC 2598
§2.2](https://www.rfc-editor.org/rfc/rfc2598.html#section-2.2)). Strict priority's price is
different. It lets the class take everything.

RFC 3246 §2.10 requires that a priority implementation of EF include "some means to limit the
damage", such as a token bucket, and drop what exceeds it. So a strict lane is always paired with a
policer, sized for the calls the network is meant to carry.

The cap protects the calls as well as everybody else. A queue stays empty only while packets arrive
more slowly than they can leave. Let in more voice than the lane was sized for, and the lane fills
like any other queue, and every call in it suffers. The voice class was conceived as a kind of
private wire, with assured bandwidth ([RFC 2598
§1](https://www.rfc-editor.org/rfc/rfc2598.html#section-1)). A wire has a size.

### Drops: tail drop and active queue management

A plain queue drops only when it's full. That's **tail drop**, and it has three problems:

- The queue sits full, so every packet waits the maximum time (**bufferbloat**).
- Many Transmission Control Protocol (TCP) flows lose packets at the same moment. They all slow
  down together, then all speed up together (**global synchronization**). The line swings between
  idle and overloaded.
- A few aggressive flows can hold most of the queue.

None of this means buffers are bad. They exist to soak up bursts, and a queue can only do that if it
is normally nearly empty. That leads to a result that sounds backwards: keeping queues short can
give *more* throughput as well as less delay, because there is room left for the next burst ([RFC
7567 §2](https://www.rfc-editor.org/rfc/rfc7567.html#section-2)).

**Active queue management** (AQM) drops, or marks, a few packets *before* the queue is full, so TCP
senders slow down while the queue is still short:

| Scheme | Watches | Decides |
|---|---|---|
| **Random Early Detection** (RED) | the queue's average length (Linux counts bytes) | a drop probability that rises from `min` to `max`; tuned per link speed |
| **CoDel** (Controlled Delay, RFC 8289) | how long packets have waited | if the shortest wait stays above a 5 ms **target** for a 100 ms **interval**, drop, and drop more often until it falls |
| **fq_codel** (Flow Queue CoDel, RFC 8290) | the same, per flow | each flow gets its own queue (1,024 by default), served by DRR, each with CoDel: a ping rarely waits behind an upload |

### ECN: a mark instead of a drop

Dropping a packet is a rough way to tell a sender to slow down: the data has to be sent again. A
mark says the same thing without the loss.

Without it, a sender can learn about congestion only by losing something, because the network offers
no other sign. That is fine for a file, which can wait for the repeat, and poor for a short exchange
or anything a person is waiting for ([RFC 3168
§1](https://www.rfc-editor.org/rfc/rfc3168.html#section-1)).

The Differentiated Services (DS) field is the byte in the IPv4 header that carries the DSCP in its
top six bits (RFC 2474 §3). Its bottom two bits are **Explicit Congestion Notification** (ECN,
RFC 3168):

| Bits | Meaning |
|---|---|
| `00` | the sender doesn't support ECN |
| `10` or `01` | ECN-capable transport, ECT(0) or ECT(1) |
| `11` | **Congestion Experienced** (CE): a router set it instead of dropping |

The receiver echoes Congestion Experienced back to the sender in its TCP acknowledgments, with the
ECN-Echo (ECE) flag. The sender then slows down as if a packet had been lost, without the loss or
the retransmission.

Both ends must agree to use ECN when the connection opens. Linux's default, `tcp_ecn = 2`, accepts
ECN when the other side asks for it, but doesn't ask itself. That's why Part 4 switches `pc` to `1`,
to request it.

A marked sender must slow down as much as it would for one lost packet ([RFC 3168
§5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5)). The rule is about fairness: the RFC
says that a different response to a mark than to a drop could treat flows unfairly, because a router
may drop one flow's packet but mark another's at the same level of congestion.

## Part 1 — Strict priority

### A lane that always goes first

A **scheduler** decides, each time the line is free, which queue sends the next packet. The simplest
useful one is **strict priority**: queues are ranked, and a queue sends only when every queue above it
is empty. `r1`'s `prio` scheduler has three bands. Band `10:1` holds EF; `10:2` is empty; everything
else, video included, lands in `10:3`.

Send video and an upload at once: in **Tests**, run **Video from cam, 2 Mbit/s (10 s)** and
**Upload from pc (10 s)**. The video's packets wait in `10:3` behind up to 100 upload packets, up to
300 ms. Some are lost when the queue is full:

```text
[  5]   0.00-10.29  sec  2.38 MBytes  1.94 Mbits/sec  3.116 ms  4/1727 (0.23%)  receiver
```

The fix looks obvious: give video its own band, above best effort.

```mermaid
flowchart TD
  A["packet for r2"] --> F{"DSCP?"}
  F -->|"EF (46)"| B1["10:1"]
  F -->|"AF41 (34): Task 1"| B2["10:2"]
  F -->|other| B3["10:3"]
  B1 --> S["prio: highest<br/>non-empty band first"]
  B2 --> S
  B3 --> S
  S --> L["htb: 4 Mbit/s to r2"]
```

```show
title: Strict priority, one band at a time
text: "After Task 1: video in band 10:2, the upload in 10:3. Run Video from cam, 2 Mbit/s (10 s) and Upload from pc (10 s) together to watch both share r1's WAN link."
live: {link: "r1:eth2", filter: "udp port 5202 or tcp port 5201"}
start:
  ports:
    r1:eth2: {text: "prio · 3 bands", tone: info}
simulate:
  - caption: Video from cam and the upload from pc arrive together. Video goes to band 10:2, the upload to 10:3.
    send:
      - {path: [cam, r1], label: "video · AF41", color: "#1c7ed6"}
      - {path: [pc, r1], label: "upload · 0", color: "#e8590c", at: 0.2}
  - caption: Band 10:2 isn't empty, so it sends. Band 10:3 waits.
    send:
      - {path: [r1, r2, server], label: "video", color: "#1c7ed6"}
  - caption: Only when 10:2 is empty does the upload get the line, in the gaps between video packets.
    send:
      - {path: [r1, r2, server], label: "upload", color: "#e8590c"}
```

**Task 1.** Add a filter that sends `AF41` (`tos 0x88`) to band `10:2`:

```bash on:r1
tc filter replace dev eth2 parent 10: pref 20 handle 1 protocol ip flower ip_tos 0x88/0xfc classid 10:2
tc filter show dev eth2 parent 10:
```

```vendors
ios-xe:
  cmd: |
    class-map match-any VIDEO
     match dscp af41
    policy-map WAN-OUT
     class VIDEO
      priority
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-n1.html
```

Run the 2 Mbit/s video with the upload again. The video now arrives with no loss (`0/1727`), and
its jitter, the variation in delay, stays under a millisecond.

Now the new camera. **Predict:** `cam` sends 5 Mbit/s of `AF41`, more than the whole line. How much
does `pc`'s upload get while the video runs, and what does its TCP window do?

### What if video sends more than the line?

On `pc`, start an upload that reports every two seconds and runs long enough to outlast the video.
Two or three seconds later, run **Video from cam, 5 Mbit/s (10 s)** in **Tests**:

```bash on:pc
iperf3 -c 192.168.2.10 -t 16 -b 10M -i 2
```

The upload's two-second intervals tell the story (the video ran from about 3 s to 13 s):

```text
[  5]   0.00-2.00   sec  1.12 MBytes  4.72 Mbits/sec    0   83.4 KBytes
[  5]   2.00-4.00   sec   896 KBytes  3.67 Mbits/sec    0    122 KBytes
[  5]   4.00-6.00   sec  0.00 Bytes  0.00 bits/sec    2   1.41 KBytes
[  5]   6.00-8.00   sec  0.00 Bytes  0.00 bits/sec    1   1.41 KBytes
[  5]   8.00-10.00  sec  0.00 Bytes  0.00 bits/sec    0   1.41 KBytes
[  5]  10.00-12.00  sec  0.00 Bytes  0.00 bits/sec    1   1.41 KBytes
[  5]  12.00-14.00  sec   256 KBytes  1.05 Mbits/sec    0    143 KBytes
```

### What happened

While the video ran, the upload got nothing at all. Its window collapsed to one packet
(`1.41 KBytes`) and stayed there. Band `10:2` was never empty, so `prio` never served `10:3`.

That's **starvation**, and it isn't a bug: it's exactly what strict priority promises. The scheduler
can't tell "important" from "greedy"; it only knows rank. So strict priority is safe only for a
class that is small and predictable. Voice is (a call is about 100 kilobits per second, kbit/s);
video isn't.

```show
title: 5 Mbit/s of video starves the upload
text: "Step through the What if above, strict priority with video in band 10:2. Or start Upload from pc (10 s), then Video from cam, 5 Mbit/s (10 s), and watch the upload's real packets all but stop on r1's WAN link."
live: {link: "r1:eth2", filter: "tcp port 5201", label: "upload", color: "#1c7ed6"}
tables:
  "pc's upload":
    columns: [interval, rate, window]
    rows:
      - [0–2 s, 4.72 Mbit/s, 83.4 KB]
simulate:
  - caption: The upload has the line to itself and fills it.
    send:
      - {path: [pc, r1, r2, server], label: upload, color: "#e8590c"}
  - caption: cam starts 5 Mbit/s of AF41, more than the whole 4 Mbit/s line. Band 10:2 now always has a packet waiting.
    send:
      - {path: [cam, r1, r2, server], label: "video · AF41", color: "#1c7ed6", pdu: {proto: IPv4 UDP, Source: 192.168.4.10, Destination: 192.168.2.10, DSCP: 34 (AF41), tos: "0x88"}}
    ports: {r1:eth2: {text: "10:2 never empty", tone: warn}}
  - caption: prio only serves 10:3 when 10:2 is empty, which is never. The upload's packets wait, time out, and its window collapses to one packet.
    send:
      - {path: [pc, r1], label: upload, color: "#c92a2a", drop: starved}
    tables: {"pc's upload": {set: [[4–6 s, 0.00 Mbit/s, 1.41 KB]]}}
  - caption: When the video stops, 10:2 empties and the upload slowly climbs back.
    tables: {"pc's upload": {set: [[12–14 s, 1.05 Mbit/s, 143 KB]]}}
```

```quiz
question: "Video at 5 Mbit/s sits in strict-priority band 10:2. Why does pc's upload get nothing at all?"
choices:
  - text: "prio serves 10:3 only when 10:2 is empty, and a class sending more than the line is never empty"
    correct: true
    why: "That's starvation, and it's what strict priority promises: rank, not fairness."
  - text: "The video's packets are larger"
    why: "Size doesn't matter to prio; only whether a higher band has a packet."
  - text: "The upload was policed"
    why: "No policer is configured in Part 1; the upload's packets just never get a turn."
```

```quiz
question: "Which traffic is strict priority safe for?"
choices:
  - text: "A class that is small and predictable, like voice at about 100 kbit/s per call"
    correct: true
    why: "Such a class rarely keeps its band busy, so the others still get turns."
  - text: "The most important traffic, whatever its rate"
    why: "The scheduler can't tell important from greedy; a big class starves the rest."
  - text: "Bulk uploads, so they finish sooner"
    why: "TCP uploads always fill their queue, which would starve everything below."
```

## Part 2 — Sharing by weight

### Take turns, in proportion

A weighted scheduler serves queues in turn. Each queue gets a share of the line in proportion to
its weight. A busy class can use whatever the others leave, but it can't take what another class is
waiting to use.

**DRR** does this with bytes (see Concepts). Each turn, a queue's credit grows by its **quantum**,
and it may send packets while its credit covers them. Weights of 3,000 and 2,000 bytes give two busy
queues 60% and 40% of what's left after any strict band.

Linux's **ETS** scheduler is named after the Institute of Electrical and Electronics Engineers
(IEEE) 802.1Qaz data center standard. It combines both: its first bands are strict, and the rest
share by DRR. That's a common Quality of Service (QoS) design: one small strict lane for voice,
weights for the rest.

The standard's authors faced the same choice as this office. Strict priority
alone suited small, urgent traffic and failed bursty, heavy traffic, and one Ethernet had to carry
both ([IEEE 802.1Qaz](https://1.ieee802.org/dcb/802-1qaz/)).

```show
title: ETS takes turns by weight
text: "Band 10:1 strict; 10:2 has quantum 3000, 10:3 has 2000. After Task 2, run Video from cam, 5 Mbit/s (10 s) and Upload from pc (10 s) together to watch both take turns on r1's WAN link."
live: {link: "r1:eth2", filter: "udp port 5202 or tcp port 5201"}
start:
  ports:
    r1:eth2: {text: "ets · 1 strict", tone: info}
simulate:
  - caption: Video and the upload both have packets waiting. EF's strict band is empty, so DRR's turn begins.
    send:
      - {path: [cam, r1], label: "video", color: "#1c7ed6"}
      - {path: [pc, r1], label: "upload", color: "#e8590c", at: 0.2}
  - caption: Band 10:2 gets 3,000 bytes of credit and sends two video packets.
    send:
      - {path: [r1, r2, server], label: "video ×2", color: "#1c7ed6"}
  - caption: Then band 10:3 gets 2,000 bytes and sends one upload packet, keeping the 500 left over for its next turn.
    send:
      - {path: [r1, r2, server], label: "upload ×1", color: "#e8590c"}
    ports: {r1:eth2: {text: "60% / 40%", tone: ok}}
```

**Predict:** with weights 3,000 and 2,000, what share does the upload get while 5 Mbit/s of video
runs? And how much of the video is lost?

**Task 2.** Replace `prio` with ETS: three bands, the first strict, then quanta 3,000 and 2,000. A
scheduler can't change kind in place, so delete it (which removes its filters and queues too) and
build the new one:

```bash on:r1
tc qdisc del dev eth2 parent 1:10
tc qdisc add dev eth2 parent 1:10 handle 10: ets bands 3 strict 1 quanta 3000 2000 priomap 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2
tc filter add dev eth2 parent 10: pref 10 handle 1 protocol ip flower ip_tos 0xb8/0xfc classid 10:1
tc filter add dev eth2 parent 10: pref 20 handle 1 protocol ip flower ip_tos 0x88/0xfc classid 10:2
tc qdisc add dev eth2 parent 10:1 handle 101: pfifo limit 100
tc qdisc add dev eth2 parent 10:2 handle 102: pfifo limit 100
tc qdisc add dev eth2 parent 10:3 handle 103: pfifo limit 100
```

```vendors
ios-xe:
  cmd: |
    policy-map WAN-OUT
     class VIDEO
      bandwidth percent 60
     class class-default
      bandwidth percent 40
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-a1.html
```

Run the upload on `pc` and the 5 Mbit/s video again, the same way, then read the bands:

```bash on:r1
tc -s class show dev eth2
```

### What happened

```text
[  5]   4.00-6.00   sec   384 KBytes  1.57 Mbits/sec    0    144 KBytes
[  5]   6.00-8.00   sec   256 KBytes  1.05 Mbits/sec   20    120 KBytes
[  5]   8.00-10.00  sec   768 KBytes  3.15 Mbits/sec    0    150 KBytes
[  5]  10.00-12.00  sec   384 KBytes  1.57 Mbits/sec    9    110 KBytes
[  5]   0.00-10.58  sec  2.92 MBytes  2.31 Mbits/sec  3.225 ms  2202/4315 (51%)  receiver
```

The upload kept moving, at roughly its 40% while the video was busy. The video, offered 5 Mbit/s,
got about 2.3 and lost half its packets in band `10:2`'s queue. `tc -s class` shows thousands of
drops in `10:2` and almost none in `10:3`. The greedy class now pays for its own greed.

Weights are minimums, not caps: before and after the video, the upload had the whole line. That's
the property that makes weighted scheduling safe where strict priority isn't.

```show
title: Weights are minimums, not caps
text: "Step through the upload before, during and after the 5 Mbit/s video, with ETS. Or run Video from cam, 5 Mbit/s (10 s) and Upload from pc (10 s) after Task 2 and watch the upload keep crossing r1's WAN link while the video plays."
live: {link: "r1:eth2", filter: "tcp port 5201", label: "upload", color: "#1c7ed6"}
simplifies: DRR rounds are summarized as the share each band ends up with.
tables:
  "line share at r1 eth2":
    columns: [moment, video 10:2, upload 10:3]
    rows:
      - [no video, "0", 4 Mbit/s]
simulate:
  - caption: Before the video starts, band 10:2 is empty, so the upload takes the whole line. An idle class lends its share.
    send:
      - {path: [pc, r1, r2, server], label: upload, color: "#e8590c"}
  - caption: Video arrives at 5 Mbit/s. Each round, 10:2 gets 3,000 bytes and 10:3 gets 2,000. The upload keeps about 40 percent.
    send:
      - {path: [cam, r1, r2, server], label: video, color: "#1c7ed6"}
      - {path: [pc, r1, r2, server], label: upload, color: "#e8590c", at: 0.3}
    tables: {"line share at r1 eth2": {set: [[video at 5 Mbit/s, about 2.3 Mbit/s, about 1.6 Mbit/s]]}}
  - caption: Video offered more than its share, so its own queue overflows. It loses half its packets; the upload loses almost none.
    send:
      - {path: [cam, r1], label: video, color: "#c92a2a", drop: 10:2 queue full}
  - caption: The video stops and the upload has the whole line again.
    tables: {"line share at r1 eth2": {set: [[after video, "0", 4 Mbit/s]]}}
```

```show
title: The upload's intervals, strict priority against ETS
text: Step through pc's two-second intervals while cam's 5 Mbit/s video runs, before and after Task 2.
simplifies: The intervals before and after the video, and the sender's own summary, are trimmed.
scene: {type: terminal, host: pc, prompt: "#", from: "qos-queuing-aqm, iperf3 -i 2 on pc (outputs above)"}
simulate:
  - caption: "Strict priority: the higher band always goes first. The video starts at about 3 s, and from then on band 10:2 is never empty, so the upload gets 0 bits/sec and its window falls to one packet."
    run:
      cmd: iperf3 -c 192.168.2.10 -t 16 -b 10M -i 2
      out: |
        [  5]   2.00-4.00   sec   896 KBytes  3.67 Mbits/sec    0    122 KBytes
        [  5]   4.00-6.00   sec  0.00 Bytes  0.00 bits/sec    2   1.41 KBytes
        [  5]   6.00-8.00   sec  0.00 Bytes  0.00 bits/sec    1   1.41 KBytes
        [  5]   8.00-10.00  sec  0.00 Bytes  0.00 bits/sec    0   1.41 KBytes
        [  5]  10.00-12.00  sec  0.00 Bytes  0.00 bits/sec    1   1.41 KBytes
      hl: {0.00 bits/sec: bad, 1.41 KBytes: bad}
  - caption: "After Task 2 the bands take turns by weight (ETS). The same test: the upload keeps moving at roughly its 40 percent while the video runs."
    run:
      cmd: iperf3 -c 192.168.2.10 -t 16 -b 10M -i 2
      out: |
        [  5]   4.00-6.00   sec   384 KBytes  1.57 Mbits/sec    0    144 KBytes
        [  5]   6.00-8.00   sec   256 KBytes  1.05 Mbits/sec   20    120 KBytes
        [  5]   8.00-10.00  sec   768 KBytes  3.15 Mbits/sec    0    150 KBytes
        [  5]  10.00-12.00  sec   384 KBytes  1.57 Mbits/sec    9    110 KBytes
      hl: {1.57 Mbits/sec: ok}
  - caption: The video pays for its own greed. Offered 5 Mbit/s, it got 2.31 and lost half its packets in band 10:2's queue.
    run:
      cmd: iperf3 -u -c 192.168.2.10 -p 5202 -b 5M -t 10 --dscp AF41 | grep receiver
      out: "[  5]   0.00-10.58  sec  2.92 MBytes  2.31 Mbits/sec  3.225 ms  2202/4315 (51%)  receiver"
      hl: {2202/4315 (51%): warn}
```

```quiz
question: "With ETS quanta 3,000 and 2,000 and 5 Mbit/s of video, who pays for the video's greed?"
choices:
  - text: "The video itself: it gets its weighted share and loses the excess in its own queue, while the upload keeps about 40 percent"
    correct: true
    why: "DRR stops a busy class taking what another class is waiting to use."
  - text: "The upload, which is starved as before"
    why: "That was strict priority; ETS gives 10:3 its turn every round."
  - text: "Voice, which loses its strict band"
    why: "Voice stays strict in band 10:1 and isn't affected."
```

```quiz
question: "Before the video starts, the upload gets the whole 4 Mbit/s even with a weight of 2,000. Why?"
choices:
  - text: "Weights are minimums: an empty class's share is used by whoever is waiting"
    correct: true
    why: "That's why weighted scheduling is safe where strict priority isn't: nobody is capped or starved."
  - text: "ETS isn't active until a second class sends"
    why: "It's always active; with one busy band, that band gets every turn."
  - text: "The weight applies only to UDP"
    why: "Weights apply to bands, whatever the transport."
```

<details class="deeper"><summary>Going deeper: choosing quanta, and ETS on real switches</summary>

**Quantum size.** DRR is fair in bytes over many turns, but a queue whose quantum is smaller than
its packets has to skip turns to save up: with a 500-byte quantum and 1,500-byte packets it sends
once every third turn, so its traffic goes out in lumps. The usual rule is a quantum of at least
one maximum-size packet, and weights expressed as multiples of it, which is why this lab uses 3,000
and 2,000 (two and one-and-a-third full packets). When a band needs a quantum you didn't give, Linux
`ets` uses the interface's Maximum Transmission Unit (MTU) plus its link-layer header (1,514 bytes
on Ethernet).

**Order of service.** In `ets`, all strict bands are served first, in band order; only when every
strict band is empty does DRR run over the sharing bands. The `priomap` says which band a packet
goes to when no filter matched: here everything defaults to band index 2, `10:3`.

**On switches.** 802.1Qaz ETS gives each traffic class a guaranteed share of the link that can grow
when other classes leave capacity unused ([IEEE 802.1Qaz](https://1.ieee802.org/dcb/802-1qaz/)).
Switch vendors commonly configure it as a percentage per class (for example 50/30/20) rather than
quanta, and the eight 802.1Q priority values (the Priority Code Point, PCP) select the class; that
is the lesson's summary, not the standard's text. It is often paired with Priority-based Flow
Control, a separate standard that pauses one class instead of dropping it.

</details>

## Part 3 — Policing the priority lane

### A strict lane needs a ceiling

Voice keeps its strict band, so the starvation of Part 1 is still possible: anything marked EF beats
everything. RFC 3246 §2.10 says so plainly: a priority implementation of EF must limit the damage
EF can do to other traffic. Its §3 asks the edge to police EF to an agreed rate. The fix is a
policer, from `qos-policing-shaping`, on the EF filter itself.

**Predict:** a broken phone floods 3 Mbit/s, all marked EF by `r1`. What happens to `cam`'s pings and
`pc`'s upload? Run **Phone floods EF, 3 Mbit/s (8 s)** together with an upload and a ping from
`cam`:

```text
rtt min/avg/max/mdev = 502.320/541.713/594.014/33.043 ms, pipe 2      cam's pings
[  5]   0.00-8.02   sec  2.86 MBytes  2.99 Mbits/sec  1.235 ms  0/2072 (0%)  receiver   the flood
[  5]   0.00-10.26  sec  1.75 MBytes  1.43 Mbits/sec                  receiver   the upload
```

`cam`'s pings waited about half a second in this run; in our other runs they waited 0.65 to 1 s,
depending on when the pings started. Either way they sit behind the flood.

```show
title: A ceiling on the strict band
text: "After Task 3, EF passes a 500 kbit/s policer before it's queued. Run Phone floods EF, 3 Mbit/s (8 s) to watch only the policed EF leave r1."
live: {link: "r1:eth2", filter: "DSCP EF", label: "EF", color: "#2b8a3e"}
start:
  ports:
    r1:eth2: {text: "EF: no limit", tone: warn}
simulate:
  - caption: The phone sends 3 Mbit/s. r1 marks it EF, and the filter sends it to the strict band.
    send:
      - {path: [phone, r1], label: "EF flood", color: "#c92a2a"}
  - caption: With a policer on the filter, only 500 kbit/s of EF finds tokens. The rest is dropped before it reaches a queue.
    send:
      - {path: [phone, r1], label: "EF over 500k", color: "#c92a2a", drop: "policed"}
    ports: {r1:eth2: {text: "EF ≤ 500 kbit/s", tone: ok}}
  - caption: Bands 10:2 and 10:3 get the other 3.5 Mbit/s back.
    send:
      - {path: [r1, r2, server], label: "video + upload", color: "#2b8a3e"}
```

**Task 3.** Replace the EF filter with one that also polices EF to 500 kbit/s, room for several
calls, with a 10-kilobyte (KB) burst:

```bash on:r1
tc filter replace dev eth2 parent 10: pref 10 handle 1 protocol ip flower ip_tos 0xb8/0xfc \
  classid 10:1 action police rate 500kbit burst 10k drop
tc -s filter show dev eth2 parent 10:
```

Run the flood, the upload and `cam`'s pings again.

### What happened

```text
[  5]   0.00-8.02   sec   484 KBytes   494 Kbits/sec  1.130 ms  1729/2071 (83%)  receiver   the flood
[  5]   0.00-10.03  sec  4.00 MBytes  3.35 Mbits/sec                  receiver   the upload
	action order 1:  police 0x1 rate 500Kbit burst 10Kb mtu 2Kb action drop overhead 0b
	Sent 3089516 bytes 2096 pkt (dropped 1730, overlimits 1730 requeues 0)
```

The flood now gets 494 kbit/s and loses 83%. The upload is back to 3.35 Mbit/s. A broken phone can
now hurt only other calls, and only by the share voice was given.

Real calls inside the 500 kbit/s pass untouched, because the policer drops only what exceeds it.
Sizing that ceiling is a planning decision: too low and the fifth call breaks up.

```show
title: A broken phone, before and after the EF policer
text: "Step through the 3 Mbit/s EF flood with and without Task 3. Or run Phone floods EF, 3 Mbit/s (8 s) before and after Task 3 to watch the real EF leave r1 eth2."
live: {link: "r1:eth2", filter: "DSCP EF", label: "EF", color: "#c92a2a"}
tables:
  "what each got":
    columns: [traffic, no cap, capped at 500 kbit/s]
    rows: []
simulate:
  - caption: A broken phone floods 3 Mbit/s. r1 marks it EF on ingress interface eth1, and the filter sends it to the strict band.
    send:
      - {path: [phone, r1], label: "EF flood", color: "#c92a2a", pdu: {proto: IPv4 UDP, Source: 192.168.1.10, Destination: 192.168.2.10, DSCP: 46 (EF)}}
  - caption: With no cap the flood takes 3 of the 4 Mbit/s first. cam's pings wait half a second to a second, and the upload gets what's left.
    send:
      - {path: [r1, r2, server], label: flood, color: "#c92a2a"}
    tables: {"what each got": {set: [[the flood, 2.99 Mbit/s, "-"], [the upload, 1.43 Mbit/s, "-"]]}}
  - caption: With the policer on the EF filter, only 500 kbit/s finds tokens. The rest is dropped before it can queue.
    send:
      - {path: [phone, r1], label: over 500k, color: "#c92a2a", drop: policed}
    tables: {"what each got": {set: [[the flood, 2.99 Mbit/s, 494 kbit/s (83% lost)], [the upload, 1.43 Mbit/s, 3.35 Mbit/s]]}}
  - caption: Real calls inside 500 kbit/s pass untouched. A broken phone can now hurt only other calls, and only within voice's share.
    send:
      - {path: [phone, r1, r2, server], label: call, color: "#2b8a3e"}
```

```quiz
question: "Why does the EF policer sit on the filter, in front of the strict band?"
choices:
  - text: "So excess EF is dropped before it can queue, and the strict band can never take more than 500 kbit/s"
    correct: true
    why: "RFC 3246 asks a priority EF implementation to limit the damage EF can do to other traffic."
  - text: "So EF packets get remarked to best effort"
    why: "This policer drops; remarking would be a different action."
  - text: "Because strict bands can't have queues"
    why: "Band 10:1 has its own pfifo; the policer limits what reaches it."
```

```quiz
question: "What is the risk of setting the voice cap too low?"
choices:
  - text: "Once real calls together exceed it, the policer drops their packets and the newest calls break up"
    correct: true
    why: "The cap must fit the planned number of calls; a policer can't tell a real call from a flood."
  - text: "Voice moves to best effort"
    why: "The policer drops excess; it doesn't move it."
  - text: "Nothing; the cap only matters for floods"
    why: "It applies to all EF traffic, real calls included."
```

## Part 4 — Keeping queues short

### Bufferbloat inside a class

Scheduling decides *who* goes next; it doesn't make any queue shorter. Band `10:3` is a 100-packet
first-in, first-out queue, which is 300 ms at 4 Mbit/s. A TCP upload keeps it full, because TCP
speeds up until it sees loss. Run **pc pings server during its own upload**:

```text
rtt min/avg/max/mdev = 226.684/270.373/317.580/31.959 ms, pipe 2
```

That's the bufferbloat of `tcp-queues-ecn-bufferbloat`, now inside one class.

```show
title: The upload's own ping waits behind it
text: "Step through pc pinging server during its own upload, before Task 4. Or run pc pings server during its own upload to watch the real pings leave r1."
live: {link: "r1:eth2", filter: "ICMP", match: "request|reply"}
tables:
  "band 10:3":
    columns: [field, value]
    rows:
      - [queue, empty]
simulate:
  - caption: TCP speeds up until it sees loss, and band 10:3's 100-packet queue doesn't drop until it's full.
    send:
      - {path: [pc, r1], label: upload, color: "#e8590c"}
    tables: {"band 10:3": {set: [[queue, "100 packets · 300 ms"]]}}
    ports: {r1:eth2: {text: "10:3 full", tone: bad}}
  - caption: pc's ping is best effort too. It joins the back of the same queue and waits about 270 ms. Voice and video are fine; this class isn't.
    send:
      - {path: [pc, r1, r2, server], label: ping (270 ms), color: "#c2255c"}
```

### Drop a little, early

**AQM** drops a few packets before the queue is full, so senders slow down while it's still short.
The classic scheme is **RED**. Its designers argued that the router should do the noticing, since each
sender sees only its own packets and only the router sees the whole queue ([Random Early Detection
Gateways](https://www.icir.org/floyd/papers/early.twocolumn.pdf)). RED tracks the *average* queue
length:

| Average queue | RED does |
|---|---|
| below `min` (6,000 bytes) | nothing |
| between `min` and `max` (18,000 bytes) | drops (or marks) arriving packets with a probability that rises towards `probability` (10%) |
| above `max` | drops every arriving packet (Linux, with `ecn` set, marks a packet that supports ECN instead, unless you add `harddrop`) |

Averaging lets short bursts through. Randomness spreads the drops across flows, so they don't all
back off at once.

The catch is the tuning: `min` and `max` are in bytes, so they're right for one link speed only.
CoDel (RFC 8289) avoids the tuning by judging time spent waiting instead of bytes queued. `fq_codel`
(RFC 8290) adds a queue per flow.

With the `ecn` flag, RED **marks** instead of dropping when the sender supports ECN. It sets the two
ECN bits to Congestion Experienced. The sender slows down as if it had lost a packet, without losing
one.

```mermaid
flowchart TD
  A["packet for band 10:3"] --> Q{"average queue?"}
  Q -->|"below min"| E["queue it"]
  Q -->|"min to max"| R{"random draw"}
  R -->|"most"| E
  R -->|"a few"| M{"sender uses ECN?"}
  M -->|yes| C["mark it, queue it"]
  M -->|no| D["drop it"]
  Q -->|"above max"| D
```

**Predict:** what will the ping be during the upload with RED, and what will RED's counters show?

**Task 4.** Put RED with ECN marking under band `10:3`:

```bash on:r1
tc qdisc replace dev eth2 parent 10:3 handle 13: red limit 60000 min 6000 max 18000 \
  avpkt 1500 burst 7 bandwidth 4mbit probability 0.1 ecn
```

```vendors
ios-xe:
  cmd: |
    policy-map WAN-OUT
     class class-default
      bandwidth percent 40
      random-detect dscp-based
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html
```

Run **pc pings server during its own upload** and read the counters:

```bash on:r1
tc -s qdisc show dev eth2 parent 10:3
```

Then let `pc` ask for ECN (`sysctl -w net.ipv4.tcp_ecn=1` on `pc`), run it again, and put it back to
the default (`2`).

### What happened

```text
rtt min/avg/max/mdev = 28.625/33.668/41.506/3.704 ms
  marked 0 early 40 pdrop 0 other 0                       pc without ECN
[  5]   0.00-8.00   sec  3.62 MBytes  3.80 Mbits/sec    0             sender
  marked 79 early 40 pdrop 0 other 0                      after the ECN run
```

The ping fell from 270 ms to 34 ms, and the upload still ran at the full line rate. RED's 40
`early` drops, spread over eight seconds, kept TCP's window just big enough to fill the line without
filling the queue. With ECN, the signals arrived as 79 marks instead, and TCP retransmitted nothing.
Your counts will differ a little. In our runs, the run without ECN got 40 to 49 early drops, and the
ECN run 75 to 79 marks.

Each class now has the behavior its traffic needs:

- voice: a short, capped strict lane;
- video: a guaranteed share;
- best effort: shares what's left, and keeps its queue short.

Try `fq_codel` in place of RED (`tc qdisc replace dev eth2 parent 10:3 handle 15: fq_codel`). The
ping during the upload drops to about 23 ms, because pings get their own flow queue.

<details class="deeper"><summary>Going deeper: what RED's counters count, and the bits a mark flips</summary>

The four numbers in `tc -s qdisc show` come straight from the kernel's RED code (`net/sched/sch_red.c`,
`red_dump_stats()`):

| Counter | Counts | In this lab |
|---|---|---|
| `marked` | packets RED set to Congestion Experienced instead of dropping, between `min` and `max` or above `max` | 79, all from the ECN run |
| `early` | packets RED itself dropped: the random drops between `min` and `max`, plus forced drops above `max` | 40, all from the run without ECN |
| `pdrop` | packets the queue under RED refused because its `limit` (60,000 bytes) was full | 0: RED kept the queue far below it |
| `other` | not filled in by the current kernel's RED | always 0 |

The counters run from the moment the qdisc was created, which is why the second line still shows the
first run's 40 `early` drops.

With `ecn` set, RED marks only a packet whose sender said it can take a mark; any other packet chosen
for a "mark" is dropped and counted in `early`. That is why the run with `tcp_ecn = 2` got 40 drops and
no marks: `pc` didn't ask for ECN, so its packets carried `00` in the ECN bits. With `tcp_ecn = 1`, Linux
TCP sends its data packets as ECT(0), and a mark changes only the two low bits of the DS field
(RFC 3168 §5). Here is one of the 79 marked upload packets as it leaves `r1`:

```figure
type: header
title: DS field of a marked upload packet from pc
note: "Layout from RFC 2474 §3 and RFC 3168 §5; ECT(0) as Linux TCP sets it (INET_ECN_xmit())."
width: 8
fields:
  - {name: DSCP, bits: 6, value: 0, about: "best effort: neither EF nor AF41, so band 10:3"}
  - {name: ECN, bits: 2, value: "11", highlight: true, about: "was 10, ECT(0); RED set Congestion Experienced"}
```

The kernel sets the bits with `IP_ECN_set_ce()` (`include/net/inet_ecn.h`), which also patches the
IPv4 header checksum in place, because the DS field is covered by it. A packet that arrives already
marked Congestion Experienced by an earlier router passes unchanged and is counted as a mark.

</details>

```show
title: RED drops a few early, or marks with ECN
text: "Step through Task 4 on band 10:3, without and then with ECN from pc. Run Upload from pc with ECN (10 s) to watch real CE-marked packets leave r1."
live: {link: "r1:eth2", filter: "ECN CE", label: "CE", color: "#e8590c"}
tables:
  "10:3 RED counters":
    columns: [run, early, marked, ping]
    rows: []
simulate:
  - caption: The average queue passes min, 6,000 bytes. RED drops a few arriving packets at random, so TCP slows down while the queue is still short.
    send:
      - {path: [pc, r1], label: upload, color: "#c92a2a", drop: RED early drop}
    tables: {"10:3 RED counters": {set: [[pc without ECN, "40", "0", 34 ms]]}}
  - caption: pc now asks for ECN in the TCP handshake, so its data carries ECT(0).
    send:
      - {path: [pc, r1], label: "upload ECT(0)", color: "#1c7ed6", pdu: {proto: IPv4 TCP, Source: 192.168.3.10, Destination: 192.168.2.10, Dst port: "5201", ECN: 10 (ECT 0)}}
  - caption: Instead of dropping, RED sets Congestion Experienced. server echoes it with the ECN-Echo (ECE) flag and pc slows down, with nothing lost.
    send:
      - {path: [r1, r2, server], label: "upload CE", color: "#f08c00", pdu: {proto: IPv4 TCP, Source: 192.168.3.10, Destination: 192.168.2.10, ECN: 11 (CE)}, new: [ECN]}
      - {path: [server, r2, r1, pc], label: ACK ECE, color: "#2b8a3e", at: 1.2, pdu: {proto: TCP, Flags: ACK ECE}}
    tables: {"10:3 RED counters": {set: [[pc with ECN, "40", "79", 34 ms]]}}
  - caption: With fq_codel instead, the ping gets its own flow queue and waits about 23 ms.
    send:
      - {path: [pc, r1, r2, server], label: ping, color: "#2b8a3e"}
```

```show
title: RED's counters, without and with ECN
text: Step through tc's view of band 10:3 after each of the two runs in Task 4.
simplifies: Only the counter line of each tc -s output; the qdisc's settings line is left out.
scene: {type: terminal, host: "pc and r1", prompt: "#", from: "qos-queuing-aqm Task 4, ping, iperf3 and tc -s (outputs above)"}
simulate:
  - caption: pc pings server during its own upload. The ping stays at 34 ms, down from 270 ms with the plain queue.
    run:
      cmd: "iperf3 -c 192.168.2.10 -t 8 -b 10M >/dev/null & sleep 3; ping -c 10 -i 0.3 192.168.2.10 | tail -1"
      out: rtt min/avg/max/mdev = 28.625/33.668/41.506/3.704 ms
      hl: {28.625/33.668/41.506: ok}
  - caption: pc didn't ask for congestion marks (ECN), so every signal the early-drop queue (RED) sent was a drop. 40 early drops kept the queue short; none was a full-queue drop (pdrop 0).
    run:
      cmd: tc -s qdisc show dev eth2 parent 10:3
      out: "  marked 0 early 40 pdrop 0 other 0"
      hl: {early 40: warn, pdrop 0: ok}
  - caption: With congestion marks turned on in pc (tcp_ecn = 1), the upload runs at the line rate with no retransmissions (Retr 0).
    run:
      cmd: "iperf3 -c 192.168.2.10 -t 8 -b 10M | grep sender"
      out: "[  5]   0.00-8.00   sec  3.62 MBytes  3.80 Mbits/sec    0             sender"
      hl: {3.80 Mbits/sec: ok}
  - caption: The signals arrived as 79 marks instead. The early count still shows the first run's 40, because the counters run from when the qdisc was created.
    run:
      cmd: tc -s qdisc show dev eth2 parent 10:3
      out: "  marked 79 early 40 pdrop 0 other 0"
      hl: {marked 79: ok, early 40: muted}
```

```quiz
question: "After Task 4, the ping during the upload falls from 270 ms to 34 ms while the upload still runs at the line rate. How?"
choices:
  - text: "RED's few early drops keep TCP's window just big enough to fill the line without filling the queue"
    correct: true
    why: "Signaling congestion early keeps the queue short; the line stays busy because a short queue is enough."
  - text: "RED gives pings priority"
    why: "RED doesn't classify; the ping is shorter because the whole queue is."
  - text: "RED lowers the line rate"
    why: "The upload measured 3.80 Mbit/s, close to the full 4 Mbit/s line."
```

```quiz
question: "Why are RED's `min` and `max` hard to set well?"
choices:
  - text: "They're in bytes, so they're right for one link speed only; CoDel judges time waited instead"
    correct: true
    why: "6,000 bytes is 12 ms at 4 Mbit/s but under 0.1 ms at 1 Gbit/s."
  - text: "They have to match the sender's window"
    why: "RED doesn't know senders' windows; the problem is bytes versus time."
  - text: "Linux ignores them"
    why: "Linux uses them; the counters show early drops between them."
```

<details class="deeper"><summary>Going deeper: what fq_codel does differently</summary>

`fq_codel` combines a scheduler and an AQM in one qdisc, and its Linux defaults (RFC 8290 §5.2) are
designed to work on most links without tuning: 1,024 flow queues, a DRR quantum of 1,514 bytes, CoDel's 5 ms target
and 100 ms interval, a 10,240-packet limit, and ECN marking on.

1. **Hash each packet to a flow queue.** The 5-tuple (addresses, protocol, ports) is hashed to one
   of the 1,024 queues, so the ping and the upload almost always land in different queues.
2. **New flows first.** A queue that was empty and just received a packet goes on a *new flows*
   list, served before the *old flows* list. A sparse flow (a ping, a name lookup, a voice packet that
   arrives every 20 ms) is new every time it shows up, so it jumps ahead of every bulk flow. That
   "sparse flow optimization" is why the ping drops to about 23 ms, nearly the idle round trip.
3. **CoDel in every queue.** Each flow queue measures its own sojourn time and drops or marks on
   its own, so the upload's queue is kept to a few milliseconds without touching anyone else.
4. **Overflow drops from the fattest flow.** If the whole qdisc hits its limit, it drops from the
   flow with the most bytes queued, not from the packet that just arrived, so a newcomer is not
   punished for someone else's backlog ([RFC 8290 §4](https://www.rfc-editor.org/rfc/rfc8290.html#section-4)).

What it doesn't do: it doesn't know about classes. Inside one `fq_codel`, a call and a game are just
two sparse flows. That's why designs like this lab keep Differentiated Services (DiffServ) classes
on top and put `fq_codel` (or RED) inside the best-effort class.

The specification calls this *flow queueing* rather than fair queueing, because flows that build a
queue are treated differently from flows that do not ([RFC 8290
§1.3](https://www.rfc-editor.org/rfc/rfc8290.html#section-1.3)). The scheme grew out of a community
effort against bufferbloat ([RFC 8290 §1](https://www.rfc-editor.org/rfc/rfc8290.html#section-1)).
It is also candid about limits: two flows can hash to the same queue (§1.2), and it is commonly
deployed with several service tiers, based on DiffServ marks, on top (§6.1).

</details>

## Part 5 — Explore: levers and runs

### Change one thing, run, compare

You built each piece of `r1`'s queue by hand. Now try what-ifs without typing `tc`: open the
**Viewer** and its **Experiments** tab. Along the top is a strip of levers:

| Lever | What it sets on `r1` (egress interface `eth2`) |
|---|---|
| **Scheduler** | Strict priority (`prio`, Part 1), ETS with voice strict and the rest by weight (Task 2), or weights only, with no strict lane |
| **Voice cap** | The policer on EF in front of the strict band (Task 3) |
| **Video weight**, **Best-effort weight** | The ETS quanta of bands `10:2` and `10:3` (only with a weighted scheduler) |
| **Best-effort queue** | What sits under band `10:3`: a 100-packet tail-drop queue, RED with ECN (Task 4), or `fq_codel` |
| **pc asks for ECN** | `net.ipv4.tcp_ecn` on `pc`: 1 asks for ECN on its connections, 2 (the default) only answers |
| **Voice sends**, **Video sends**, **Upload offers** | What each class sends during a run (0: nothing) |

**▶ Run** rebuilds `r1`'s queue from the levers. Then, for 10 seconds, it sends all three classes at
once:

- `phone` sends User Datagram Protocol (UDP) traffic to port 5203 (EF);
- `cam` sends UDP to port 5202 (AF41);
- `pc` runs a TCP upload to port 5201.

Beside each runs a ping probe in the same class, five a second. `r1`'s queues are read once a second
(`tc -s -j qdisc show` and `tc -s -j class show`). **Commands run** shows every command it typed.
**Reset** puts back the finished design of Tasks 1 to 4.

The result is a verdict line (open **Why** for the reasons), then a table with one row per class:

- **Data delivered**: what `server` received, in Mbit/s, beside what the class offered.
- **Queue delay**: each probe's round trip minus the idle round trip, while the load ran.
- **Drops**: in the class's queue, and by a policer; **ECN marks**: packets marked instead of dropped.

Under it is a chart: the queue delay of each class over time, one line per class, on a log scale
(so 1 ms and 1 s both fit). **Pin this run** keeps a run. The next run is drawn over it, the pinned
run in gray, and every cell says "pinned: …".

```show
title: Three queues at r1's egress interface eth2
text: "Simulated, with the numbers of a real run (run 2b below). Strict priority, video at 5 Mbit/s."
start:
  ports:
    r1:eth2: {text: "prio · 4 Mbit/s", tone: info}
tables:
  "r1 eth2: queues":
    columns: [band, class, waiting, drops]
    rows:
      - ["10:1", voice EF, empty, "0"]
      - ["10:2", video AF41, empty, "0"]
      - ["10:3", best effort, empty, "0"]
simulate:
  - caption: Voice from phone, video from cam and the upload from pc arrive at r1 together. Each lands in its class's queue on the egress interface eth2.
    send:
      - {path: [phone, r1], label: "voice · EF", color: "#2b8a3e"}
      - {path: [cam, r1], label: "video · AF41", color: "#1c7ed6", at: 0.15}
      - {path: [pc, r1], label: "upload · 0", color: "#e8590c", at: 0.3}
    tables: {"r1 eth2: queues": {set: [["10:1", voice EF, 1 packet, "0"], ["10:2", video AF41, 3 packets, "0"], ["10:3", best effort, 2 packets, "0"]]}}
  - caption: The scheduler always looks at band 10:1 first. Voice is waiting, so voice goes, and waits about 1.6 ms.
    send:
      - {path: [r1, r2, server], label: "voice", color: "#2b8a3e"}
    tables: {"r1 eth2: queues": {set: [["10:1", voice EF, empty, "0"]]}}
  - caption: Voice is empty, so band 10:2 goes next. Video offers 5 Mbit/s into a 4 Mbit/s line, so 10:2 is never empty.
    send:
      - {path: [r1, r2, server], label: "video", color: "#1c7ed6"}
      - {path: [r1, r2, server], label: "video", color: "#1c7ed6", at: 0.3}
    tables: {"r1 eth2: queues": {set: [["10:2", video AF41, 100 packets (full), "0"]]}}
  - caption: Video's queue is full at 100 packets, so the next video packet is dropped at the tail. In the real run, 990 of them.
    send:
      - {path: [cam, r1], label: "video", color: "#1c7ed6", drop: "queue full"}
    ports: {r1:eth2: {text: "10:2 full", tone: warn}}
    tables: {"r1 eth2: queues": {set: [["10:2", video AF41, 100 packets (full), "990"]]}}
  - caption: Band 10:3 is never reached. The upload's packets, and pc's probes, sit in the queue for seconds and then die there. Best effort delivered 0.00 Mbit/s.
    send:
      - {path: [pc, r1], label: "upload", color: "#e8590c", drop: "starved"}
    ports: {r1:eth2: {text: "10:3 starved", tone: bad}}
    tables: {"r1 eth2: queues": {set: [["10:3", best effort, "waits 8.3 s", "60"]]}}
```

```show
title: A full queue against RED, in band 10:3
text: "With the numbers of runs 3a and 3b below: one TCP upload in the best-effort band. After Task 4, run Upload from pc with ECN (10 s) to watch the real CE marks leave r1."
live: {link: "r1:eth2", filter: "ECN CE", label: "CE", color: "#e8590c"}
start:
  ports:
    r1:eth2: {text: "10:3 tail drop", tone: info}
tables:
  "band 10:3":
    columns: [queue, waiting, drops, ECN marks]
    rows:
      - [tail drop, empty, "0", "0"]
simulate:
  - caption: pc's upload speeds up until something tells it to stop. With a tail-drop queue, nothing does until all 100 packets are taken.
    send:
      - {path: [pc, r1], label: "upload", color: "#e8590c"}
      - {path: [pc, r1], label: "upload", color: "#e8590c", at: 0.2}
      - {path: [pc, r1], label: "upload", color: "#e8590c", at: 0.4}
    tables: {"band 10:3": {set: [[tail drop, "100 packets: 391 ms", "29", "0"]]}}
  - caption: A ping from pc queues behind the whole upload and waits 391 ms. The line is busy all the time, but the queue never drains.
    send:
      - {path: [pc, r1, r2, server], label: "ping waits 391 ms", color: "#c2255c"}
  - caption: RED drops a few packets early, while the average queue is still between min and max. TCP slows down at the first loss, before the queue is full.
    ports: {r1:eth2: {text: "10:3 RED", tone: ok}}
    send:
      - {path: [pc, r1], label: "upload", color: "#e8590c", drop: "RED: early drop"}
    tables: {"band 10:3": {set: [[RED, "a few packets: 35 ms", "43", "0"]]}}
  - caption: When pc asks for ECN, RED marks the packet Congestion Experienced instead of dropping it. The server echoes the mark and pc slows down without losing data.
    send:
      - {path: [pc, r1, r2, server], label: "upload · CE mark", color: "#2b8a3e"}
      - {path: [server, r2, r1, pc], label: "ACK · ECE", color: "#2b8a3e", at: 0.6}
    tables: {"band 10:3": {set: [[RED + ECN, "a few packets: 33 ms", "3", "86"]]}}
```

```show
title: Why the strict lane needs a cap
text: "With the numbers of runs 4a and 4b below: phone floods EF at 3 Mbit/s. Run Phone floods EF, 3 Mbit/s (8 s) after Task 3 to watch the capped EF leave r1."
live: {link: "r1:eth2", filter: "DSCP EF", label: "EF", color: "#2b8a3e"}
start:
  ports:
    r1:eth2: {text: "EF cap 500 kbit/s", tone: ok}
tables:
  "what each class got":
    columns: [class, delivered]
    rows:
      - [voice EF, "–"]
      - [video AF41, "–"]
      - [best effort, "–"]
simulate:
  - caption: A broken phone sends 3 Mbit/s, all marked EF. The policer in front of band 10:1 lets 500 kbit/s through and drops the rest before it can queue.
    send:
      - {path: [phone, r1, r2, server], label: "voice", color: "#2b8a3e"}
      - {path: [phone, r1], label: "voice", color: "#2b8a3e", at: 0.3, drop: "over the cap"}
    tables: {"what each class got": {set: [[voice EF, "0.42 of 3 Mbit/s"], [video AF41, "1.99 of 2"], [best effort, "1.36"]]}}
  - caption: Raise the cap to 4,000 kbit/s and nothing stops the flood. Band 10:1 always goes first, so it takes most of the line.
    ports: {r1:eth2: {text: "EF cap 4000", tone: warn}}
    send:
      - {path: [phone, r1, r2, server], label: "voice", color: "#2b8a3e"}
      - {path: [phone, r1, r2, server], label: "voice", color: "#2b8a3e", at: 0.3}
      - {path: [cam, r1], label: "video", color: "#1c7ed6", at: 0.5, drop: "queue full"}
    tables: {"what each class got": {set: [[voice EF, "2.99 of 3"], [video AF41, "0.22 of 2"], [best effort, "0.10"]]}}
```

**Predict:** in each run below, which class waits, and which loses data?

1. **Reset**, **▶ Run**, **Pin this run**: the finished design, with video at 2 Mbit/s.
2. **Video sends** 5 Mbit/s, **▶ Run**. Then **Scheduler** Strict priority, **▶ Run**.
3. **Reset**. **Best-effort queue** Tail drop, **▶ Run**, pin it. Then RED with ECN, **▶ Run**; then
   **pc asks for ECN** Yes, **▶ Run**; then fq_codel, **▶ Run**.
4. **Reset**. **Voice sends** 3000 kbit/s, **▶ Run**. Then **Voice cap** 4000 kbit/s, **▶ Run**.

**Reset** when you're done, so the checks see the finished design.

### What happened

| Run | Levers | Voice | Video | Best effort |
|---|---|---|---|---|
| 1 | Finished design | 0.10 of 0.10 Mbit/s, 1.6 ms | 1.99 of 2, 7.6 ms | 1.67 Mbit/s, 32 ms, 53 drops |
| 2a | Video 5 Mbit/s | 0.10, 1.6 ms | 2.26 of 5, 480 ms, 2,297 drops | 1.46, 38 ms |
| 2b | … and strict priority | 0.10, 1.6 ms | 3.70 of 5, 287 ms, 990 drops | **0.00**, 8.3 s, 44 of 63 probes lost |
| 3a | Tail drop | 0.10, 1.5 ms | 1.96 of 2, 7.6 ms | 1.75, **391 ms**, 29 drops |
| 3b | RED | 0.10, 1.6 ms | 1.99 of 2, 7.2 ms | 1.67, 35 ms, 43 drops |
| 3c | RED, `pc` asks for ECN | 0.10, 1.5 ms | 1.99 of 2, 7.0 ms | 1.67, 33 ms, 3 drops, **86 marks** |
| 3d | fq_codel (`pc` still asks for ECN) | 0.10, 1.6 ms | 2.00 of 2, 7.4 ms | 1.67, **4.3 ms**, 0 drops, 39 marks |
| 4a | Voice 3000 kbit/s | 0.42 of 3, 1.5 ms, 16,153 policed | 1.99 of 2, 9.5 ms | 1.36, 39 ms |
| 4b | … and voice cap 4000 | 2.99 of 3, 2.0 ms | **0.22** of 2, 4.0 s | **0.10**, 664 ms |

Your numbers will differ a little from run to run. Another set of the same runs gave 417 ms for
3a, 72 marks and 6 drops for 3c, 3.0 ms for 3d, and in 2b not one best-effort probe came back at all;
the pattern was the same every time.

Voice kept under 2 ms of queue delay in every run with a strict lane: its band goes first, so it
never waits behind the others. The verdict of run 1 says so: "Voice · EF kept 1.6 ms of queue delay
while Best effort · upload waited 32 ms".

Run 2a is ETS doing its job. Video offered more than the line, so it got its weight's share (3,000
of 5,000 bytes a round, about 2.3 Mbit/s). Its own queue filled to half a second, while best effort
kept its 1.5 Mbit/s. In run 2b, strict priority served video first. Best effort got nothing, and its
probes waited 8 seconds: "Best effort · upload was starved".

Runs 3a to 3d are Part 4 again. The tail-drop queue held 391 ms of upload. RED cut it to 35 ms, at
the same rate, by dropping 43 packets early. With ECN, 86 marks did the same job with only 3 drops.
fq_codel gave the probe its own flow queue, so it waited about 4 ms.

Run 4a is Part 3. The cap passed about 0.4 Mbit/s of voice and policed the rest, and video and the
upload hardly noticed. Lift the cap (4b), and a broken phone takes the whole strict lane. Video falls
to 0.22 Mbit/s with 4 s of queue, and the upload nearly stops (0.10 Mbit/s). A strict lane needs a
ceiling.

```quiz
question: "Run 2a (ETS) and run 2b (strict priority) both send video at 5 Mbit/s. Why does best effort get 1.46 Mbit/s in one and 0.00 in the other?"
choices:
  - text: "ETS gives band 10:3 its weighted turn every round; strict priority serves it only when video's band is empty, which is never"
    correct: true
    why: "Same traffic, same line: only the scheduler changed."
  - text: "Run 2b also turned off the voice cap"
    why: "Only the scheduler lever changed between 2a and 2b."
  - text: "Video sent more in run 2b"
    why: "Both offered 5 Mbit/s; 2b delivered more video because it starved best effort."
```

```quiz
question: "In run 4b the voice cap is raised to 4,000 kbit/s and the phone floods 3 Mbit/s. What happens to video?"
choices:
  - text: "It falls to 0.22 Mbit/s with 4 s of queue, because the uncapped strict band takes most of the line"
    correct: true
    why: "A strict lane needs a ceiling; raising it above the flood removes the protection."
  - text: "Nothing; video has its own weighted share"
    why: "Weighted shares are of what's left after the strict band, which is almost nothing here."
  - text: "Video is policed instead of voice"
    why: "The policer is only on the EF filter."
```

## Implementation notes

- **Changing a scheduler's kind.** `tc qdisc replace` with the same handle and a different kind fails
  with "Invalid qdisc name"; delete it first, or graft the new one under a new handle (as Task 4 does
  with `13:`).
- **Starvation reaches the control channel.** In Part 1, a TCP connection *opened* during the 5 Mbit/s
  video couldn't even complete its handshake: its Synchronize (SYN) packet sat in the starved band.
  iperf3 reported the test only after the video ended. So measure starvation with a connection that
  is already running.
- **ETS in hardware.** On data center switches, ETS is the IEEE 802.1Qaz feature that `tc ets` is named
  after. The same strict-plus-weighted design is configured per traffic class, often with
  Priority-based Flow Control, which a later module covers.
- **Weighted RED.** Cisco's `random-detect dscp-based` runs one RED profile per DSCP inside a class.
  So `AF13` is dropped before `AF11`: the drop precedences of RFC 2597.

## Summary

- Three decisions happen at a busy port: which queue a packet joins, which queue sends next, and whether
  a packet is dropped or marked early. Each has its own tool.
- A packet's wait is the bytes queued ahead of it divided by the rate they leave at.
- You gave video a strict lane, and 5 Mbit/s of it starved the upload completely. Strict priority knows
  rank, not fairness.
- You replaced it with ETS, which shares by weight. The upload kept its share, and the video lost its own
  excess. Weights are minimums, not caps.
- A strict lane needs a ceiling. You policed voice to 500 kbit/s, so a broken phone can hurt only other
  calls.
- You put RED under the best-effort band. The ping during an upload fell from about 270 ms to about
  34 ms, and the line stayed busy.
- With ECN, RED marked packets instead of dropping them, and TCP retransmitted nothing.
- You compared the designs run against run: only the scheduler, the cap or the queue changed, and the
  class that waited or lost data changed with it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Scheduler | Picks which queue sends each time the line is free | Schedulers |
| Strict priority | The highest non-empty queue always sends first | Schedulers, Part 1 |
| Starvation | A queue is never served because a higher one is never empty | Part 1 |
| Deficit Round Robin (DRR) | Queues take turns, each sending a number of bytes per turn | Schedulers, Part 2 |
| Quantum | The bytes a queue's credit grows by each turn | Schedulers, Part 2 |
| Enhanced Transmission Selection (ETS) | The first bands strict, the rest sharing by weight | Schedulers, Part 2 |
| Tail drop | Dropping only when the queue is full | Drops |
| Bufferbloat | Large, frequently full buffers that make every packet wait | How long a queue makes you wait |
| Active queue management (AQM) | Dropping or marking a few packets before the queue is full | Drops |
| Random Early Detection (RED) | Drops or marks with a probability that rises with the average queue | Part 4 |
| Congestion Experienced (CE) | The ECN mark a router sets instead of dropping | ECN |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check qos-queuing-aqm
```

## Further consideration

1. Video got 60% by weight, but it's unresponsive UDP: when it exceeds its share, it loses packets
   inside its own class. Would you rather police video at the edge, or let the scheduler drop it?
   What does each choice do to the picture?
2. Your EF ceiling is 500 kbit/s. How would you size it for 40 phones, and what happens when the 41st
   call starts? What would call admission control add?
3. RED's thresholds are in bytes and CoDel's in milliseconds. If this line were upgraded to
   100 Mbit/s without changing the config, which would still work and why?
4. Strict priority, ETS and RED are all local to `r1`. What does `r2` need to do for the office's
   classes to hold on the way back from head office?

## Reference

- [Linux `net/sched/sch_red.c`](https://github.com/torvalds/linux/blob/master/net/sched/sch_red.c): `red_enqueue()` (mark only ECT packets, otherwise drop; `harddrop` above `max`) and `red_dump_stats()` (`marked`, `early`, `pdrop`) (Going deeper: RED's counters)
- [Linux `include/net/inet_ecn.h`](https://github.com/torvalds/linux/blob/master/include/net/inet_ecn.h): `INET_ECN_xmit()` sets ECT(0); `IP_ECN_set_ce()` sets Congestion Experienced and updates the IPv4 checksum (Going deeper: RED's counters)
- [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5): the ECN field in the IP header, its codepoints ECT(0), ECT(1) and CE, and the CE mark (Concepts, Part 4, Going deeper: RED's counters); [RFC 3168](https://www.rfc-editor.org/rfc/rfc3168.html): its authors, September 2001 (Introduction)
- [RFC 2474 §3](https://www.rfc-editor.org/rfc/rfc2474.html#section-3): the DS field and its 6-bit DSCP (Concepts, Going deeper: RED's counters)
- [RFC 3246 §2.10, §3](https://www.rfc-editor.org/rfc/rfc3246.html#section-2.10): EF in a priority queue must be rate-limited, to limit the damage it can do to other traffic, and the edge polices EF (Concepts, Part 3)
- [RFC 8289](https://www.rfc-editor.org/rfc/rfc8289.html): CoDel, its target and interval (Concepts, Part 4)
- [Linux ip-sysctl: tcp_ecn](https://docs.kernel.org/networking/ip-sysctl.html): the values 0, 1 and 2 (Concepts)
- [RFC 2597 §2, §6](https://www.rfc-editor.org/rfc/rfc2597.html): Assured Forwarding classes, AF41, and drop precedence (Part 2, Implementation notes)
- [RFC 4594 §4](https://www.rfc-editor.org/rfc/rfc4594.html): service classes: telephony in EF, conferencing in AF4x (Scenario, Parts 1–3)
- [RFC 7567](https://www.rfc-editor.org/rfc/rfc7567.html): IETF recommendations for active queue management, replacing RFC 2309 (Introduction, Part 4)
- [Floyd and Jacobson, "Random Early Detection Gateways for Congestion Avoidance" (1993)](https://www.icir.org/floyd/papers/red/red.html): the original RED (Part 4)
- [tc-prio(8)](https://man7.org/linux/man-pages/man8/tc-prio.8.html), [tc-ets(8)](https://man7.org/linux/man-pages/man8/tc-ets.8.html) (also: strict bands first, then DRR, in Going deeper: quanta and ETS), [tc-red(8)](https://man7.org/linux/man-pages/man8/tc-red.8.html), [tc-police(8)](https://man7.org/linux/man-pages/man8/tc-police.8.html): the schedulers, RED and the policer used here
- [Cisco IOS QoS command reference, A–C](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-a1.html), [N–P](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-n1.html), [Q–R](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html): `bandwidth percent`, `priority`, `random-detect`
- [Linux kernel `net/sched/sch_ets.c`](https://github.com/torvalds/linux/blob/master/net/sched/sch_ets.c): strict bands first, then DRR; default quantum from `psched_mtu()` (Going deeper: quanta and ETS)
- [RFC 8290 §1.3, §4, §5.2](https://www.rfc-editor.org/rfc/rfc8290.html): FQ-CoDel's flow queues (Concepts, Part 4); new and old flow lists, drops from the largest queue, Linux defaults 1,024 queues, quantum 1,514, limit 10,240, ECN on (Going deeper: fq_codel)
- [RFC 7567 §2.1](https://www.rfc-editor.org/rfc/rfc7567.html#section-2.1): scheduling and queue management as complementary; [§1.2](https://www.rfc-editor.org/rfc/rfc7567.html#section-1.2): why RED isn't the default (Introduction); [§2](https://www.rfc-editor.org/rfc/rfc7567.html#section-2): the drawbacks of tail drop (Concepts, Part 4)
- [RFC 3247 §5.1.1](https://www.rfc-editor.org/rfc/rfc3247.html#section-5.1.1) and [RFC 2598 §2.2](https://www.rfc-editor.org/rfc/rfc2598.html#section-2.2): schedulers that can serve EF, and EF as a virtual leased line (Concepts)
- [RFC 8290 §1](https://www.rfc-editor.org/rfc/rfc8290.html#section-1): flow queueing and its limits (Going deeper: what fq_codel does differently)
- Jim Gettys and Kathleen Nichols, ["Bufferbloat: Dark Buffers in the Internet"](https://web.mit.edu/6.033/2015/wwwdocs/papers/gettys.pdf), ACM Queue, 2011 (Introduction, Concepts)
- M. Shreedhar and George Varghese, ["Efficient Fair Queuing using Deficit Round Robin"](https://people.cs.rutgers.edu/~sn624/552-S24/papers/drr.pdf), SIGCOMM 1995 (Introduction, Concepts)
- Sally Floyd and Van Jacobson, ["Random Early Detection Gateways for Congestion Avoidance"](https://www.icir.org/floyd/papers/early.twocolumn.pdf), IEEE/ACM Transactions on Networking, August 1993 (Introduction, Part 4)
- Demers, Keshav and Shenker, "Analysis and Simulation of a Fair Queueing Algorithm", SIGCOMM 1989, as described in the Shreedhar and Varghese paper above (Introduction, Concepts)
- IEEE 802.1 Working Group, [802.1Qaz, Enhanced Transmission Selection](https://1.ieee802.org/dcb/802-1qaz/): the problem ETS solves (Part 2)
