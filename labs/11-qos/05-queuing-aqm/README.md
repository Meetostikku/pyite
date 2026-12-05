# Queuing, scheduling and AQM

## Before you start

- `qos-diffserv`: the marks this lab sorts by, and `r1`'s priority band for EF.
- `qos-policing-shaping`: the token bucket, which polices the voice lane in Part 3.
- `tcp-queues-ecn-fq-codel` (optional): CoDel and flow queuing in detail.

## Scenario

The branch office from `qos-diffserv` has a new video room system, `cam`, which marks its video
`AF41`. `r1` already marks the phones' traffic Expedited Forwarding (EF), remarks the data Local Area Network (LAN) to
best effort, and trusts `cam`'s marks. But its queue towards head office only knows two kinds of
packet: EF, and everything else. Video stutters whenever someone uploads.

In this lab you give video its own lane, see what strict priority does when a lane gets greedy,
replace it with a scheduler that shares by weight, put a cap on the voice lane, and keep the
best-effort lane's queue short.

| Node | Role | Interfaces |
|---|---|---|
| `phone` | desk phone (host) | eth1 `192.168.1.10/24` |
| `cam` | video room system (host) | eth1 `192.168.4.10/24` |
| `pc` | laptop (host) | eth1 `192.168.3.10/24` |
| `r1` | office router (FRR) | eth1 `192.168.1.1/24` voice, marks EF; eth3 `192.168.3.1/24` data, remarks to 0; eth4 `192.168.4.1/24` video, trusted; eth2 `10.0.1.0/31` → r2, shaped to 4 Mbit/s |
| `r2` | provider router (FRR) | eth1 `10.0.1.1/31`; eth2 `192.168.2.1/24`; adds 10 ms each way |
| `server` | head office (host) | eth1 `192.168.2.10/24`; iperf3 on ports 5201–5203 |

Each host's gateway is `r1`'s address on its LAN (`.1`). `r1`'s queue towards `r2` is built with
Linux `tc`: a Hierarchy Token Bucket (HTB) class shapes the line to 4 megabits per second (Mbit/s),
and a scheduler under it, `10:`, decides which band sends next.

```bash on:r1
tc qdisc show dev eth2
tc filter show dev eth2 parent 10:
```

## Concepts for this lab

This section covers what the Parts use. `qos-reading-rates-and-queues` goes deeper, and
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

None of them matters unless a queue actually forms. That's why `r1` shapes the line to 4 Mbit/s with
`htb` at the top of the tree: it makes `r1`'s port the bottleneck, so the queues, and the decisions,
happen where you control them, not somewhere further on.

### How long a queue makes you wait

A packet's wait is the bytes queued ahead of it divided by the rate they leave at. At 4 Mbit/s,
500,000 bytes leave a second, so a queue of 100 full-size packets, 150,000 bytes, takes 300 ms to
drain. A queue's **length** in packets or bytes is what tools show; its **delay** is what users
feel. The same 100 packets would take 0.12 ms on a 10 Gbit/s link.

### Schedulers

| Scheduler | How it picks | Strength | Weakness |
|---|---|---|---|
| first in, first out | one queue, in arrival order | simple | no classes at all |
| **strict priority** | the highest non-empty queue, always | lowest possible delay for the top queue | a busy top queue **starves** the others |
| **weighted round robin** | each queue in turn, a number of packets per turn | shares the line by weight | big packets get more than their share |
| **Deficit Round Robin** (DRR) | each queue in turn, a number of **bytes** per turn (its quantum) | fair in bytes, whatever the packet sizes | no delay guarantee for any one class |
| **Enhanced Transmission Selection** (ETS) | the first bands strict, the rest DRR | the usual design: a strict lane for voice, shares for the rest | the strict lane still needs a cap |

DRR keeps a **deficit counter** per queue. Each turn adds the queue's quantum; the queue sends
packets while the counter covers the next one, and keeps what's left for next time. Worked through
with quanta 3,000 and 2,000 bytes and 1,500-byte packets:

| Turn | Video queue (quantum 3,000) | Upload queue (quantum 2,000) |
|---|---|---|
| 1 | counter 3,000: sends 2 packets, 0 left | counter 2,000: sends 1 packet, 500 left |
| 2 | counter 3,000: sends 2 packets, 0 left | counter 2,500: sends 1 packet, 1,000 left |
| 3 | counter 3,000: sends 2 packets, 0 left | counter 3,000: sends 2 packets, 0 left |

Over three turns video sends 6 packets and the upload 4: 60% and 40%, exactly the ratio of the
quanta. A queue that's empty when its turn comes is skipped and its counter reset, so the other
queue gets the whole line: weights are **minimums**, not limits.

### Why strict priority needs a cap

Strict priority is the only scheduler that gives a class near-zero queueing delay, which voice needs.
But it does that by letting the class take everything. Request for Comments (RFC) 3246 §2.10 requires that a priority
implementation of Expedited Forwarding (EF) include "some means to limit the damage", such as a
token bucket, and drop what exceeds it. So a strict lane is always paired with a policer sized for
the calls the network is meant to carry.

### Drops: tail drop and active queue management

A plain queue drops only when it's full, **tail drop**. That has three problems:

- the queue sits full, so every packet waits the maximum time (**bufferbloat**);
- many Transmission Control Protocol (TCP) flows lose packets at the same moment and all slow down together, then all speed up
  together (**global synchronisation**), so the line swings between idle and overloaded;
- a few aggressive flows can hold most of the queue.

**Active queue management** (AQM) drops, or marks, a few packets *before* the queue is full, so TCP
senders slow down while the queue is still short:

| Scheme | Watches | Decides |
|---|---|---|
| **Random Early Detection** (RED) | the queue's average length in bytes | a drop probability that rises from `min` to `max`; tuned per link speed |
| **CoDel** (Controlled Delay, RFC 8289) | how long packets have waited | if the shortest wait stays above a 5 ms **target** for a 100 ms **interval**, drop, and drop more often until it falls |
| **fq_codel** (RFC 8290) | the same, per flow | each flow gets its own queue (1,024 by default), served by DRR, each with CoDel: a ping never waits behind an upload |

### ECN: a mark instead of a drop

The bottom two bits of the Differentiated Services (DS) field are **Explicit Congestion Notification** (ECN, RFC 3168):

| Bits | Meaning |
|---|---|
| `00` | the sender doesn't support ECN |
| `10` or `01` | ECN-capable transport, ECT(0) or ECT(1) |
| `11` | **Congestion Experienced**: a router set it instead of dropping |

The receiver echoes Congestion Experienced back to the sender in its TCP acknowledgements, and the sender slows down as
if a packet had been lost, without the loss or the retransmission. Both ends must agree to use ECN
when the connection opens. Linux's default, `tcp_ecn = 2`, accepts ECN when the other side asks for
it but doesn't ask itself, which is why Part 4 switches `pc` to `1` to request it.

## Part 1 — Strict priority

### A lane that always goes first

A **scheduler** decides, each time the line is free, which queue sends the next packet. The simplest
useful one is **strict priority**: queues are ranked, and a queue sends only when every queue above it
is empty. `r1`'s `prio` scheduler has three bands. Band `10:1` holds EF; `10:2` is empty; everything
else, video included, lands in `10:3`.

Send video and an upload at once (**Video from cam, 2 Mbit/s** and **Upload from pc** in **Tests**):
the video's packets wait in `10:3` behind up to 100 upload packets, a quarter of a second, and some
are lost when the queue is full:

```text
[  5]   0.00-6.28   sec  1.42 MBytes  1.90 Mbits/sec  3.363 ms  6/1036 (0.58%)  receiver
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
text: "Simulated. After Task 1: video in band 10:2, the upload in 10:3."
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
    class-map match-any VOICE
     match dscp ef
    policy-map WAN-OUT
     class VOICE
      priority
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-n1.html
```

Run the 2 Mbit/s video with the upload again: the video now arrives with no loss (`0/1036`) and
jitter, the variation in delay, under a millisecond. Then the new camera: **Predict:** `cam` sends 5 Mbit/s of `AF41`, more than the whole
line. What happens to `pc`'s upload?

### What if video sends more than the line?

Start **Upload from pc (10 s)**, then **Video from cam, 5 Mbit/s** two seconds later. The upload's
two-second intervals tell the story:

```text
[  5]   0.00-2.00   sec  1.12 MBytes  4.72 Mbits/sec    0   83.4 KBytes
[  5]   2.00-4.00   sec   384 KBytes  1.57 Mbits/sec    2   1.41 KBytes
[  5]   4.00-6.00   sec  0.00 Bytes  0.00 bits/sec    1   1.41 KBytes
[  5]   6.00-8.00   sec   256 KBytes  1.05 Mbits/sec    0    143 KBytes
```

### What happened

While the video ran, the upload got nothing at all: its window collapsed to one packet
(`1.41 KBytes`) and stayed there. Band `10:2` was never empty, so `prio` never served `10:3`. That's
**starvation**, and it isn't a bug: it's exactly what strict priority promises. The scheduler can't
tell "important" from "greedy"; it only knows rank.

Strict priority is safe only for a class that is small and predictable. Voice is (a call is about
100 kilobits per second); video isn't.

## Part 2 — Sharing by weight

### Take turns, in proportion

A weighted scheduler serves queues in turn, each getting a share of the line in proportion to its
weight. A busy class can use whatever the others leave, but can't take what another class is waiting
to use. **Deficit Round Robin (DRR)** does this with bytes: each turn, a queue's credit grows by its
**quantum**, and it may send packets while its credit covers them. Weights of 3,000 and 2,000 bytes
give two busy queues 60% and 40% of what's left after any strict band.

Linux's **Enhanced Transmission Selection (ETS)** scheduler, named after the Institute of Electrical and Electronics Engineers (IEEE) 802.1Qaz data
centre standard, combines both: its first bands are strict, the rest share by DRR. That's the design
every QoS guide recommends: one small strict lane for voice, weights for the rest.

```show
title: ETS takes turns by weight
text: "Simulated. Band 10:1 strict; 10:2 has quantum 3000, 10:3 has 2000."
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

Run the upload and the 5 Mbit/s video together again, then read the bands:

```bash on:r1
tc -s class show dev eth2
```

### What happened

```text
[  5]   2.00-4.00   sec   640 KBytes  2.62 Mbits/sec    0    107 KBytes
[  5]   4.00-6.00   sec   512 KBytes  2.10 Mbits/sec    0    133 KBytes
[  5]   6.00-8.00   sec   384 KBytes  1.57 Mbits/sec   29    129 KBytes
[  5]   0.00-5.58   sec  1.53 MBytes  2.30 Mbits/sec  4.266 ms  1050/2156 (49%)  receiver
```

The upload kept moving, at roughly its 40% while the video was busy. The video, offered 5 Mbit/s,
got about 2.3 and lost half its packets in band `10:2`'s queue: `tc -s class` shows thousands of
drops in `10:2` and almost none in `10:3`. The greedy class now pays for its own greed.

Weights are minimums, not caps: before and after the video, the upload had the whole line. That's
the property that makes weighted scheduling safe where strict priority isn't.

## Part 3 — Policing the priority lane

### A strict lane needs a ceiling

Voice keeps its strict band, so the starvation of Part 1 is still possible: anything marked EF beats
everything. Request for Comments (RFC) 3246 §2.10 says so plainly: a priority implementation of EF must limit the damage EF
can do to other traffic, and §3 asks the edge to police EF to an agreed rate. The fix is a policer,
from `qos-policing-shaping`, on the EF filter itself.

**Predict:** a broken phone floods 3 Mbit/s, all marked EF by `r1`. What happens to `cam`'s pings and
`pc`'s upload? Run **Phone floods EF, 3 Mbit/s** with an upload and a ping from `cam`:

```text
rtt min/avg/max/mdev = 502.320/541.713/594.014/33.043 ms, pipe 2      cam's pings
[  5]   0.00-8.02   sec  2.86 MBytes  2.99 Mbits/sec  1.235 ms  0/2072 (0%)  receiver   the flood
[  5]   0.00-10.26  sec  1.75 MBytes  1.43 Mbits/sec                  receiver   the upload
```

```show
title: A ceiling on the strict band
text: "Simulated. After Task 3, EF passes a 500 kbit/s policer before it's queued."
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

**Task 3.** Replace the EF filter with one that also polices EF to 500 kilobits per second (kbit/s),
room for several calls, with a 10-kilobyte (KB) burst:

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

The flood now gets 494 kbit/s and loses 83%; the upload is back to 3.35 Mbit/s. A broken phone can
now hurt only other calls, and only by the share voice was given. Real calls inside the 500 kbit/s
pass untouched: the policer drops only what exceeds it. Sizing that ceiling is a planning decision:
too low and the fifth call breaks up.

## Part 4 — Keeping queues short

### Bufferbloat inside a class

Scheduling decides *who* goes next; it doesn't make any queue shorter. Band `10:3` is a 100-packet
first-in, first-out queue, 300 milliseconds (ms) at 4 Mbit/s, and a Transmission Control Protocol (TCP) upload keeps it full, because
TCP speeds up until it sees loss. Run **pc pings server during its own upload**:

```text
rtt min/avg/max/mdev = 226.684/270.373/317.580/31.959 ms, pipe 2
```

That's the bufferbloat of `tcp-queues-ecn-bufferbloat`, now inside one class.

### Drop a little, early

**Active Queue Management (AQM)** drops a few packets before the queue is full, so senders slow down
while it's still short. The first widely deployed scheme is **Random Early Detection (RED)**,
from 1993 (RFC 2309, now RFC 7567). RED tracks the *average* queue length:

| Average queue | RED does |
|---|---|
| below `min` (6,000 bytes) | nothing |
| between `min` and `max` (18,000 bytes) | drops (or marks) arriving packets with a probability that rises towards `probability` (10%) |
| above `max` | drops every arriving packet (Linux, with `ecn` set, marks a packet that supports ECN instead, unless you add `harddrop`) |

Averaging lets short bursts through. Randomness spreads the drops across flows, so they don't all
back off at once. The catch is the tuning: `min` and `max` are in bytes, so they're right for one
link speed only. CoDel (Controlled Delay, RFC 8289) fixed that by judging time spent waiting instead
of bytes queued; `fq_codel` (RFC 8290) adds a queue per flow.

With the `ecn` flag, RED **marks** instead of dropping when the sender supports Explicit Congestion
Notification (ECN): it sets the two ECN bits to Congestion Experienced, and the sender slows down as if it
had lost a packet, without losing one.

```mermaid
flowchart TD
  A["packet for band 10:3"] --> Q{"average queue?"}
  Q -->|"< min"| E["queue it"]
  Q -->|"min to max"| R{"random draw"}
  R -->|"most"| E
  R -->|"a few"| M{"sender uses ECN?"}
  M -->|yes| C["mark it, queue it"]
  M -->|no| D["drop it"]
  Q -->|"> max"| D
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
rtt min/avg/max/mdev = 25.468/34.251/40.440/4.643 ms
  marked 0 early 72 pdrop 0 other 0                       pc without ECN
[  5]   0.00-8.00   sec  3.75 MBytes  3.93 Mbits/sec    0             sender
  marked 78 early 72 pdrop 0 other 0                      after the ECN run
```

The ping fell from 270 ms to 34, and the upload still ran at the full line rate. RED's 72 `early`
drops, spread over eight seconds, kept TCP's window just big enough to fill the line without
filling the queue. With ECN, the same signals arrived as 78 marks and TCP retransmitted nothing.

Each class now has the behaviour its traffic needs: a short, capped strict lane for voice, a
guaranteed share for video, and a best-effort lane that shares what's left and keeps its queue short.
Try `fq_codel` in place of RED (`tc qdisc replace dev eth2 parent 10:3 handle 15: fq_codel`): the ping
during the upload drops to about 23 ms, because pings get their own flow queue.

## Implementation notes

- **Changing a scheduler's kind.** `tc qdisc replace` with the same handle and a different kind fails
  with "Invalid qdisc name"; delete it first, or graft the new one under a new handle (as Task 4 does
  with `13:`).
- **Starvation reaches the control channel.** In Part 1, a TCP connection *opened* during the 5 Mbit/s
  video couldn't even complete its handshake: its Synchronise (SYN) packet sat in the starved band. iperf3 reported the
  test only after the video ended, so measure starvation with a connection that is already running.
- **ETS in hardware.** On data centre switches, ETS is the IEEE 802.1Qaz feature that `tc ets` is named
  after; the same strict-plus-weighted design is configured per traffic class, often with Priority
  Flow Control, which a later module covers.
- **Weighted RED.** Cisco's `random-detect dscp-based` runs one RED profile per Differentiated Services Code Point (DSCP) inside a class,
  so `AF13` is dropped before `AF11`: the drop precedences of RFC 2597.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check qos-queuing-aqm
```

## Further consideration

1. Video got 60% by weight, but it's unresponsive User Datagram Protocol (UDP): when it exceeds its share it loses packets
   inside its own class. Would you rather police video at the edge, or let the scheduler drop it?
   What does each choice do to the picture?
2. Your EF ceiling is 500 kbit/s. How would you size it for 40 phones, and what happens when the 41st
   call starts? What would call admission control add?
3. RED's thresholds are in bytes and CoDel's in milliseconds. If this line were upgraded to
   100 Mbit/s without changing the config, which would still work and why?
4. Strict priority, ETS and RED are all local to `r1`. What does `r2` need to do for the office's
   classes to hold on the way back from head office?

## Reference

- [RFC 3246 §2.10, §3](https://www.rfc-editor.org/rfc/rfc3246#section-2.10): EF in a priority queue must be rate-limited (Concepts, Part 3)
- [RFC 8289](https://www.rfc-editor.org/rfc/rfc8289) and [RFC 8290](https://www.rfc-editor.org/rfc/rfc8290): CoDel's target and interval, fq_codel's flow queues (Concepts)
- [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168#section-5): ECN codepoints in the IP header (Concepts)
- [Linux ip-sysctl: tcp_ecn](https://docs.kernel.org/networking/ip-sysctl.html): the values 0, 1 and 2 (Concepts)
- [RFC 3246 §2.10, §3](https://www.rfc-editor.org/rfc/rfc3246): EF needs a limit on the damage a priority queue can do, and policing at the edge (Part 3)
- [RFC 2597 §2, §6](https://www.rfc-editor.org/rfc/rfc2597): Assured Forwarding classes, AF41, and drop precedence (Part 2, Implementation notes)
- [RFC 4594 §4](https://www.rfc-editor.org/rfc/rfc4594): service classes: telephony in EF, conferencing in AF4x (Parts 1–3)
- [RFC 7567](https://www.rfc-editor.org/rfc/rfc7567): IETF recommendations for active queue management, replacing RFC 2309 (Part 4)
- [RFC 8289](https://www.rfc-editor.org/rfc/rfc8289), [RFC 8290](https://www.rfc-editor.org/rfc/rfc8290): CoDel and FQ-CoDel (Part 4)
- [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168#section-5): ECN codepoints and the CE mark (Part 4)
- [Floyd and Jacobson, "Random Early Detection Gateways for Congestion Avoidance" (1993)](https://www.icir.org/floyd/papers/red/red.html): the original RED (Part 4)
- [tc-prio(8)](https://man7.org/linux/man-pages/man8/tc-prio.8.html), [tc-ets(8)](https://man7.org/linux/man-pages/man8/tc-ets.8.html), [tc-red(8)](https://man7.org/linux/man-pages/man8/tc-red.8.html), [tc-police(8)](https://man7.org/linux/man-pages/man8/tc-police.8.html): the schedulers, RED and the policer used here
- [Cisco IOS QoS command reference, A–C](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-a1.html), [N–P](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-n1.html), [Q–R](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html): `bandwidth percent`, `priority`, `random-detect`
