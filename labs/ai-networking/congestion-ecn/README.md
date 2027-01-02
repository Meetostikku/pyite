# Congestion signaling with ECN

## Introduction

**What this lab is about.** When several senders converge on one switch port, its queue fills. An
ordinary switch waits until the buffer overflows and then drops packets, and every packet behind
the burst waits through the full queue first. Explicit Congestion Notification (ECN) lets the switch
warn the senders earlier, by marking packets instead of dropping them. In this lab you turn ECN on,
set the thresholds at which a switch starts marking, and watch the marks and the queue on the wire.

**The problem it solves.** Artificial Intelligence (AI) fabrics cannot afford the drop. Their
Remote Direct Memory Access (RDMA) traffic recovers badly from loss, so the network has to slow
senders before the buffer is full. The Concepts section explains why.

**A recap, and this lab's own story.** `ai-reading-lossless-ethernet-ecn-dcqcn` tells where ECN
came from. In short, K. K. Ramakrishnan and Raj Jain published a one-bit congestion signal, DECbit, in 1990; the ECN standard, Request for Comments (RFC) 3168, cites it as RJ90 ([RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5)). Sally Floyd showed in 1994 what a similar mark could do for the Transmission Control Protocol (TCP) ([Floyd, 1994](https://www.icir.org/floyd/papers/tcp_ecn.4.pdf)). RFC 3168 made it a standard in 2001. The marking scheme you configure, Random Early Detection (RED), was designed by Sally Floyd and Van Jacobson in 1993 ([Floyd and Jacobson, 1993](https://www.icir.org/floyd/papers/early.twocolumn.pdf)). Data Center Quantized Congestion Notification (DCQCN), the RDMA scheme that Part 3 compares, came from authors at Microsoft and Mellanox ([Zhu et al., 2015](https://conferences.sigcomm.org/sigcomm/2015/pdf/papers/p523.pdf)).

**Where this lab fits.** This is the module's third hands-on lab, after `ai-cluster-fabrics` and
`ai-ecmp-elephant-flows`, and it follows the reading `ai-reading-lossless-ethernet-ecn-dcqcn`. The
next lab, `ai-fabric-failover`, turns from a full queue to a failed link.

## Before you start

- `ai-ecmp-elephant-flows`: why Artificial Intelligence (AI) collectives create elephant flows (a few long, very large transfers) and sudden bursts on switch ports.
- `ai-reading-lossless-ethernet-ecn-dcqcn`: Internet Protocol (IP) Explicit Congestion Notification (ECN) codepoints, Transmission Control Protocol (TCP) ECN-Echo (ECE) and Congestion Window Reduced (CWR) feedback, Random Early Detection (RED) marking curves, Data Center Quantized Congestion Notification (DCQCN), and Priority Flow Control (PFC) trade-offs.
- `qos-queuing-aqm` (recommended): Active Queue Management (AQM), RED, and Linux `tc`.
- TCP in outline: the three-way handshake, acknowledgments, retransmission, and the congestion window that limits how much a sender has in flight.

## Scenario

Two Graphics Processing Unit (GPU) senders, `gpu1` and `gpu2`, transmit to one GPU receiver, `gpu3`. Their traffic crosses two leaf switches that run FRRouting (FRR), `leaf1` and `leaf2`. This is a classic **incast**: several senders converge on one egress port, `leaf1` `eth3`. That bottleneck link is shaped to 6 megabits per second (Mbit/s) with a 100-packet tail-drop queue. `leaf2` adds 5 milliseconds (ms) of propagation delay.

Right now ECN is off on every host. `leaf1` drops packets only when its buffer overflows. Queuing delay spikes to ~200 ms and TCP has to retransmit. Your job has four steps:

1. Enable ECN on the endpoints.
2. Configure RED with ECN marking thresholds on `leaf1`.
3. Watch congestion signaling work with zero drops for ECN-capable flows.
4. Compare how DCQCN and PFC work on real Remote Direct Memory Access (RDMA) fabrics.

| Node | Role | Interfaces |
|---|---|---|
| `gpu1` | GPU sender 1 (host) | eth1 `192.168.1.10/24` → `leaf1` |
| `gpu2` | GPU sender 2 (host) | eth1 `192.168.2.10/24` → `leaf1` |
| `leaf1` | Bottleneck leaf (FRR) | eth1 `192.168.1.1/24` → `gpu1`; eth2 `192.168.2.1/24` → `gpu2`; eth3 `10.0.1.0/31` → `leaf2` (shaped 6 Mbit/s) |
| `leaf2` | Receiver leaf (FRR) | eth1 `10.0.1.1/31` → `leaf1` (5 ms delay); eth2 `192.168.3.1/24` → `gpu3` |
| `gpu3` | GPU receiver (host) | eth1 `192.168.3.10/24` → `leaf2`; iperf3 on ports 5201 and 5202 |

## Concepts for this lab

This section teaches every mechanism the tasks use so you can complete the lab even if you skipped the reading lessons. For deeper background on DCQCN and PFC, see `ai-reading-lossless-ethernet-ecn-dcqcn`.

**Why AI fabrics cannot rely on tail drop.** Ordinary TCP discovers congestion only when a switch buffer fills completely and drops a packet at the tail. A big buffer that fills like this makes every packet wait, and that extra waiting is called **bufferbloat**. On a 6 Mbit/s link, a 100-packet queue of 1,500-byte frames holds `150,000 bytes = 1.2 Mbits`. That adds `200 ms` of queuing delay before a single packet drops.

AI clusters have a worse problem. Many run RDMA over Converged Ethernet (RoCE) version 2. There, one dropped packet could force the RDMA hardware in the DCQCN paper (Mellanox ConnectX-3 Pro) to throw away everything after the gap. It then resent from that sequence number onward (**go-back-N**), and the whole training step could stall ([Zhu et al., 2015](https://conferences.sigcomm.org/sigcomm/2015/pdf/papers/p523.pdf)). So AI fabrics signal congestion **before** the buffer fills.

- **IP ECN codepoints.** Request for Comments (RFC) 3168 §5 reuses the two lowest bits of the IP header's Differentiated Services (DS) byte. They sit right after the 6-bit Differentiated Services Code Point (DSCP), and they hold four values:

```figure
type: header
title: The IP header's Differentiated Services byte
note: "Layout from RFC 2474 §3. ECN bits from RFC 3168 §5."
fields:
  - {name: Differentiated Services Code Point, short: DSCP, bits: 6, about: "Traffic class: which queue the packet gets"}
  - {name: Explicit Congestion Notification, short: ECN, bits: 2, highlight: true, about: "00 Not-ECT, 10 ECT(0), 01 ECT(1), 11 CE (congestion experienced)"}
```

| Bits | Name | Meaning |
|---|---|---|
| `00` | `Not-ECT` | Endpoint does not support ECN; a congested switch must drop, never mark. |
| `10` | `ECT(0)` | ECN-Capable Transport. Classic ECN TCP sets this one; in Linux, `INET_ECN_xmit` sets `ECT(0)`. |
| `01` | `ECT(1)` | The second ECN-Capable Transport codepoint, now used by Low Latency, Low Loss and Scalable throughput (L4S) senders (RFC 9331). |
| `11` | `CE` | Congestion Experienced — overwritten by a switch when its queue crosses the marking threshold. |

Notice the safety rule. Some packets arrive as `Not-ECT` (`00`): an Internet Control Message Protocol (ICMP) ping, for example, or traffic from a host with `tcp_ecn=0`. RED **cannot** mark such a packet `CE`, so it must drop it instead.

Why make every packet declare itself? ECN had to spread one machine at a time. If switches marked everybody, hosts that knew ECN would slow down while the rest carried on, and nobody would gain by turning it on ([RFC 3168 §20.1](https://www.rfc-editor.org/rfc/rfc3168.html#section-20.1)). With the declaration, a host has a reason to turn ECN on at once: its packets are marked where others are dropped.

What a mark buys is time: a drop must be noticed and resent, while a marked packet arrives and carries the news with it.

**TCP ECN handshake and feedback loop (RFC 3168 §6).** The two ends agree on ECN during the TCP three-way handshake. An ECN-capable sender sets both **ECE** and **CWR** on its Synchronize (`SYN`) packet. An ECN-capable receiver replies with `ECE=1` on its `SYN-ACK`. From then on, the sender marks its data packets `ECT(0)`.

Now the loop runs. When `leaf1` overwrites `ECT(0)` with `CE`, `gpu3` sets `ECE=1` on its next Acknowledgment (ACK). `gpu1` cuts its congestion window, without losing or retransmitting a packet. It then sets `CWR=1` on its next data segment, so `gpu3` stops echoing `ECE`.

The echo repeats on every ACK until the CWR flag arrives, because ACKs can be lost and a single echo might never get back ([RFC 3168 §6.1.3](https://www.rfc-editor.org/rfc/rfc3168.html#section-6.1.3)).

The price is precision. The sender learns that something was marked, not how much. It reacts at most once per round trip and cuts as if it had lost a packet. The standard asks for that same response on purpose: if a mark and a drop drew different responses, flows on different paths could be treated unfairly ([RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5)).

**RED marking thresholds (`Kmin`, `Kmax`, `Pmax`).** A switch running RED with ECN does not watch the raw queue. It tracks a smoothed average of the queue depth, an exponentially weighted moving average (EWMA). It compares that average against two byte thresholds:

- Below `min` ($K_{min}$, `6,000` bytes here, ~4 packets): marking probability is **0%**. Brief bursts pass untouched.
- Between `min` and `max` ($K_{max}$, `18,000` bytes, ~12 packets): marking probability rises in a straight line. It goes from `0%` up to `probability` ($P_{max}$, `0.1` = 10%). For example, at `12,000` bytes (halfway), `leaf1` marks about `5%` of arriving `ECT` packets `CE`.
- Above `max`: Linux RED with `ecn` marks **every** `ECT` packet `CE` (a forced mark). It drops every `Not-ECT` packet (a forced drop).
- The real queue can never grow past the hard `limit` (`60,000` bytes). A packet that would push it past is dropped, whatever its ECN bits.

```mermaid
flowchart LR
  A["Average queue below Kmin<br/>(6,000 bytes)<br/>mark 0%"] --> B["Between Kmin and Kmax<br/>(6,000 to 18,000 bytes)<br/>mark probability rises linearly<br/>0% to Pmax (10%)"]
  B --> C["Above Kmax<br/>(18,000 bytes)<br/>mark every ECT packet,<br/>drop Not-ECT;<br/>tail drop at the hard limit"]
```

Why a ramp and a random draw, instead of one line in the sand? RED was designed against two faults of a tail-drop queue. When it overflows, many connections lose packets at the same moment and slow down together, which leaves the link partly idle. And a queue that simply cuts bursts punishes senders for being bursty, not for being heavy. A random draw spreads the slowdowns out, and the flow sending the most packets is the likeliest to be picked ([Floyd and Jacobson, 1993](https://www.icir.org/floyd/papers/early.twocolumn.pdf)).

The smoothed average costs you speed. RED ignores a short burst, as intended, and by the same token it is slower to notice a real queue build or drain (the lesson's own reasoning).

And the thresholds are yours to get right. Floyd and Jacobson note that keeping the average queue too low leaves the output link underutilized. Set them too high and, in our own reading, the delay is back before the first mark. That difficulty is why RED is no longer the recommended default for the Internet. In 2015 the Internet Engineering Task Force (IETF) withdrew its old advice to use RED as the default for the Internet, and asked for methods that need no tuning ([RFC 7567 §4.3](https://www.rfc-editor.org/rfc/rfc7567.html#section-4.3)).

<details class="deeper"><summary>Going deeper: what Linux RED does above max</summary>

The Linux RED code (`net/sched/sch_red.c`) has two kinds of action. Between `min` and `max` it makes a **probabilistic** decision: a random draw picks some packets. Above `max` it makes a **hard** decision for every packet. In both cases, with `ecn` set, an `ECT` packet is marked `CE` and a `Not-ECT` packet is dropped. The kernel keeps four separate counts, `prob_mark`, `forced_mark`, `prob_drop` and `forced_drop`, and `tc` shows their sums as `marked` and `early`.

Two options change the hard case. `harddrop` drops even `ECT` packets above `max`, and `nodrop` queues `Not-ECT` packets instead of dropping them. RFC 3168 §7 itself recommends dropping, not marking, once the average queue passes the upper threshold. So `harddrop` follows the RFC. The lab leaves it off, so that only `Not-ECT` packets are ever dropped early.

</details>

**DCQCN on hardware RoCEv2 fabrics.** RoCEv2 runs over User Datagram Protocol (UDP), so it has no TCP `ECE`/`CWR` flags to carry the signal back. **DCQCN** (Zhu et al., 2015) keeps the same switch ECN thresholds (`Kmin`, `Kmax`, `Pmax`). Instead of a TCP echo, the receiving Network Interface Card (NIC) sends a small RoCEv2 **Congestion Notification Packet (CNP)** back to the sender. The sending NIC cuts its hardware pacing rate and gradually recovers once CNPs stop. The paper's NICs sent at most one CNP per flow every 50 microseconds; NVIDIA's current default (`min_time_between_cnps`) is 4 microseconds per port.

The split of work follows what switches already offered. The authors note that RED marking is supported on all modern switches, so the switch only marks and the new logic lives in the NIC. CNPs are limited because, in the paper's words, processing a marked packet and generating the CNP are expensive operations.

Because a DCQCN flow starts at full speed with no slow start, a sudden incast can still outrun the feedback. That gap is what PFC is there to cover.

**PFC** (Institute of Electrical and Electronics Engineers (IEEE) 802.1Qbb) is a separate tool: a Layer 2 pause frame per priority class. It halts an upstream port when an ingress buffer nears overflow. It prevents drops, but it causes **head-of-line blocking**: innocent traffic in the same class has to wait too. It can also spread pauses across the fabric.

So ECN marking should start well below the PFC pause threshold, so the senders slow down first. The DCQCN paper requires that PFC not be reached before the switch has a chance to mark. That rule is about where marking *starts*. The authors worked out a limit of 21.75 kilobytes (KB) for it on their testbed, while `Kmax`, where the ramp ends, was 200 KB (Zhu et al., 2015 §4 and Figure 14).

PFC also uses up buffer. Packets keep arriving while a pause travels up the cable, so each lossless class needs spare room, called **headroom**, on every port. Microsoft reported that its switches, with 9 or 12 megabytes of buffer, could afford only two such classes out of the eight the standard allows, one for real-time traffic and one for bulk data ([Guo et al., 2016 §2](https://courses.grainger.illinois.edu/cs598hpn/fa2019/papers/microsoftrdma.pdf)). With so few classes, unrelated traffic has to share one, and a pause stops every flow in its class.

<details class="deeper"><summary>Going deeper: Linux tcp_ecn values</summary>

Linux's `net.ipv4.tcp_ecn` says what a host accepts on incoming connections and what it asks for on outgoing ones. `0` turns ECN off both ways. `1` asks for ECN on outgoing `SYN` packets and accepts it on incoming ones. `2`, the default, accepts ECN when the peer asks but never asks itself. Newer kernels add `3`, `4` and `5`, which bring in Accurate ECN (AccECN), a richer feedback scheme that counts marks instead of just flagging them. In this lab all three hosts start at `0` so you can see tail-drop behavior first.

Why would a host accept ECN but not ask? The kernel documentation gives no reason for the default. The standard does record a hazard on the asking side: some firewalls and load balancers took a SYN, the first packet of a TCP connection, with these new bits for a port scan, and dropped or reset it ([RFC 3168 §6.1.1.1](https://www.rfc-editor.org/rfc/rfc3168.html#section-6.1.1.1)). Accepting carries no such risk. Linux also has a fallback, on by default, that retries without ECN when an ECN SYN gets nowhere. In a fabric you run yourself there are no unknown middleboxes, so asking is safe.

The consequence is easy to miss: two Linux hosts left at the default never use ECN with each other, because neither one asks.

Even with ECN negotiated, RFC 3168 §6.1.1 says a host must not set `ECT` on the SYN or SYN-ACK itself, and §6.1.5 says retransmitted data is sent `Not-ECT`. So a few packets of an ECN connection can still only be dropped, never marked.

</details>

## Part 1 — ECN codepoints on the wire

### Baseline: tail drop and bufferbloat without ECN

Before changing anything, run **Ping during load: gpu1 → gpu3** and **Single flow: gpu1 → gpu3, 8 Mbit/s (6 s)** in **Tests**, then check `leaf1`'s egress queue. Linux calls the queue on an interface, together with its rules, a **queuing discipline (qdisc)**:

```bash on:leaf1
tc -s qdisc show dev eth3 parent 1:10
```

Before Task 1, `leaf1` prints:

```text
qdisc pfifo 10: parent 1:10 limit 100p
 Sent 3254585 bytes 2177 pkt (dropped 6, overlimits 0 requeues 0) 
 backlog 0b 0p requeues 0
```

Reading the fields:
- `qdisc pfifo 10: parent 1:10 limit 100p`: a 100-packet first-in-first-out tail-drop queue attached under the 6 Mbit/s Hierarchy Token Bucket (HTB) class `1:10`.
- `Sent 3254585 bytes 2177 pkt`: cumulative traffic dequeued out `eth3`.
- `dropped 6`: tail drops once the 100-packet buffer filled up — matching the TCP retransmits you saw in `iperf3`, the traffic generator the tests use.

Without ECN, `gpu1` sends `Not-ECT` (`00`) packets and `leaf1` lets its 100-packet `pfifo` fill completely (~200 ms of queuing delay) before dropping packets at the tail. TCP reacts only after losing packets and retransmitting them.

```show
title: Bufferbloat, then a tail drop
text: "The baseline before Task 1. gpu1 sends 8 Mbit/s into leaf1's 6 Mbit/s egress interface eth3, which runs a 100-packet pfifo. Run Single flow: gpu1 → gpu3, 8 Mbit/s (6 s) to watch the real upload leave gpu1, or step through the queue."
live: {link: "gpu1:eth1", filter: "tcp port 5201", label: "data · Not-ECT", color: "#1c7ed6"}
tables:
  "leaf1: eth3 parent 1:10":
    columns: [qdisc, backlog, dropped]
    rows:
      - [pfifo limit 100p, "0p", "0"]
simulate:
  - caption: gpu1 sends faster than eth3 drains. Packets carry ECN bits 00 (Not-ECT), because tcp_ecn is 0.
    send:
      - path: [gpu1, leaf1]
        label: data
        color: "#e8590c"
        pdu: {proto: IPv4 + TCP, Src IP: gpu1, Dst IP: gpu3, ECN: "00 Not-ECT"}
        tag: [ECN]
  - caption: The queue grows until it holds 100 packets, about 200 ms of waiting at 6 Mbit/s. Every packet behind it, including gpu1's pings, waits that long.
    tables: {"leaf1: eth3 parent 1:10": {set: [[pfifo limit 100p, "100p", "0"]]}}
    ports: {leaf1:eth3: {text: "full · ~200 ms", tone: bad}}
    send: [{path: [leaf1, leaf2, gpu3], label: "ping · +200 ms", color: "#e8590c"}]
  - caption: The next packet finds no room and is dropped at the tail. gpu1 notices only later, through duplicate acknowledgments, and retransmits.
    send: [{from: gpu1, to: leaf1, label: data, color: "#e8590c", drop: "pfifo full · tail drop"}]
    tables: {"leaf1: eth3 parent 1:10": {set: [[pfifo limit 100p, "100p", "6"]]}}
```

**Predict:** If you enable `tcp_ecn=1` on `gpu1`, `gpu2`, and `gpu3` right now — while `leaf1` still runs `pfifo` — will `leaf1` mark any packets `CE`, or will queuing delay stay ~200 ms?

**Task 1.** Enable ECN (`net.ipv4.tcp_ecn=1`) on `gpu1`, `gpu2`, and `gpu3`.

```bash on:gpu1
sysctl -w net.ipv4.tcp_ecn=1
```

```bash on:gpu2
sysctl -w net.ipv4.tcp_ecn=1
```

```bash on:gpu3
sysctl -w net.ipv4.tcp_ecn=1
```

```vendors
ios-xe:
  cmd: |
    policy-map AI-FABRIC
     class class-default
      random-detect ecn
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html
junos:
  cmd: |
    set class-of-service drop-profiles ECN-PROFILE interpolate fill-level [ 10 30 ]
    set class-of-service drop-profiles ECN-PROFILE interpolate drop-probability [ 0 10 ]
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/drop-profiles-edit-cos.html
```

Re-run **Ping during load: gpu1 → gpu3** in **Tests**.

### What happened

Even though `gpu1` and `gpu3` now negotiate ECN and set `ECT(0)` on every data packet, `leaf1` still runs plain `pfifo`, which never inspects or sets ECN bits. The queue still fills to 100 packets and drops at the tail. ECN is a two-sided contract: endpoints must opt in (`ECT`), **and** the congested switch must run an ECN-capable queue.

This is what a half-finished rollout looks like in production, and it is quiet. The handshake succeeds, captures show ECN-capable packets, and nothing is worse than before, so everyone believes ECN is on. Only the queue counters say otherwise.

In this lab, at least, the rollout order does not matter much (the lesson's own reasoning from RFC 3168 §20.1): with hosts first, nothing is marked until the queue can mark, and with switches first, hosts that have not opted in just keep getting drops. On a real network, remember the middlebox hazard described in the last fold of the Concepts section.

The opt-in itself is two bits of the TCP header's flags byte. RFC 3168 §6.1.1 calls a `SYN` with
both ECE and CWR set an "ECN-setup SYN", and a `SYN-ACK` with ECE set and CWR clear an "ECN-setup
SYN-ACK". This is `gpu1`'s `SYN`:

```figure
type: header
width: 8
title: Control bits of gpu1's ECN-setup SYN
note: "Flag order from RFC 9293 §3.1; the ECN-setup SYN from RFC 3168 §6.1.1."
fields:
  - {name: Congestion Window Reduced, short: CWR, bits: 1, value: 1, highlight: true}
  - {name: ECN-Echo, short: ECE, bits: 1, value: 1, highlight: true}
  - {name: Urgent, short: URG, bits: 1, value: 0}
  - {name: Acknowledgment, short: ACK, bits: 1, value: 0}
  - {name: Push, short: PSH, bits: 1, value: 0}
  - {name: Reset, short: RST, bits: 1, value: 0}
  - {name: Synchronize, short: SYN, bits: 1, value: 1}
  - {name: Finish, short: FIN, bits: 1, value: 0}
```

Why does the `SYN-ACK` differ? Some faulty TCPs simply copy those bits back from the `SYN`. A `SYN-ACK`
with both bits set would look the same as their reply. So the answer must have CWR clear, to prove the
receiver really understood (RFC 3168 §6.1.1.2).

The handshake itself normally carries no ECT codepoint. RFC 3168 §6.1.1 says a host must not set ECT
on a `SYN` or `SYN-ACK`, so ECT first appears on the data packets that follow. RFC 8311 §4.3 later
relaxed that rule, but only for experiments documented in their own RFCs.

```show
title: ECN on the hosts alone changes nothing
text: "After Task 1, the hosts negotiate ECN, but leaf1 still runs pfifo. Run Single flow: gpu1 → gpu3, 8 Mbit/s (6 s) to watch the real handshake: the SYN carries ECE and CWR."
live: {link: "gpu1:eth1", filter: "tcp port 5201", match: "SYN"}
start:
  ports: {leaf1:eth3: {text: pfifo, tone: warn}}
simulate:
  - caption: gpu1 and gpu3 negotiate ECN in the handshake.
    send:
      - path: [gpu1, leaf1, leaf2, gpu3]
        label: SYN
        color: "#1c7ed6"
        pdu: {proto: TCP SYN, ECE: "1", CWR: "1"}
      - path: [gpu3, leaf2, leaf1, gpu1]
        label: SYN-ACK
        color: "#1c7ed6"
        at: 0.5
        pdu: {proto: TCP SYN-ACK, ECE: "1"}
  - caption: Data now leaves gpu1 marked ECT(0), ready to be marked.
    send:
      - path: [gpu1, leaf1]
        label: data
        color: "#e8590c"
        pdu: {proto: IPv4 + TCP, ECN: "10 ECT(0)"}
        tag: [ECN]
  - caption: pfifo never looks at ECN bits. The queue still fills to 100 packets and drops at the tail. Both sides of the contract are needed.
    ports: {leaf1:eth3: {text: "pfifo full", tone: bad}}
    send: [{from: gpu1, to: leaf1, label: "ECT(0) data", color: "#e8590c", drop: "pfifo tail drop"}]
```

For comparison, here is the whole loop once `leaf1` also runs an ECN-capable queue, which Part 2 sets up. Both ends agree on ECN in the handshake, the switch marks instead of dropping, and the receiver echoes the mark:

```mermaid
sequenceDiagram
  participant S as gpu1 (sender)
  participant L as leaf1 (6 Mbit/s)
  participant R as gpu3 (receiver)
  S->>L: SYN (ECE, CWR)
  L->>R: SYN (ECE, CWR)
  R->>S: SYN-ACK (ECE)
  S->>L: Data (IP ECN = ECT(0))
  Note over L: Queue > Kmin (6 KB)
  L->>R: Data (IP ECN = CE)
  R->>S: ACK (TCP ECE = 1)
  Note over S: Cuts cwnd, zero drops
  S->>R: Data (TCP CWR = 1)
```

```show
title: ECN handshake and congestion feedback loop
text: "Both endpoints negotiate ECN first, then leaf1 marks CE instead of dropping. After Task 2, run Single flow: gpu1 → gpu3, 8 Mbit/s (6 s) to watch real CE-marked packets arrive at leaf2."
live: {link: "leaf2:eth1", filter: "ECN CE", label: "data · CE", color: "#e8590c"}
start:
  ports:
    leaf1:eth3: {text: "6 Mbit/s · queue", tone: info}
simulate:
  - caption: With tcp_ecn=1, gpu1 and gpu3 negotiate ECN during the TCP handshake and send data marked ECT(0).
    send:
      - {path: [gpu1, leaf1, leaf2, gpu3], label: "data · ECT(0)", color: "#1c7ed6"}
  - caption: When leaf1's queue crosses Kmin, leaf1 rewrites ECT(0) to CE instead of dropping the packet.
    ports:
      leaf1:eth3: {text: "queue > Kmin · CE", tone: warn}
    send:
      - {path: [leaf1, leaf2, gpu3], label: "data · CE", color: "#e8590c"}
  - caption: gpu3 echoes ECE in its TCP ACK, and gpu1 slows down without retransmitting a single packet.
    send:
      - {path: [gpu3, leaf2, leaf1, gpu1], label: "ACK · ECE", color: "#2b8a3e"}
    ports:
      leaf1:eth3: {text: "queue drains", tone: ok}
```

The same loop as it happened in a run of this lab after Task 2, from captures on gpu1 and gpu3 during the 8 Mbit/s test:

```show
title: One ECN round trip, from a real upload
text: The iperf3 data connection from gpu1 to gpu3, captured at both hosts. leaf1 sits between them and does the marking.
simplifies: One connection of the two iperf3 opens (the data one); one packet stands for each kind. The CE mark is seen arriving at gpu3, and leaf1's tc counters show it was leaf1 that set it. Times are counted from the SYN.
scene:
  type: ladder
  from: "ai-congestion-ecn after Task 2, tcpdump -v on gpu1 eth1 and gpu3 eth1, iperf3 -b 8M"
  parties: [{gpu1: "gpu1 (sender)"}, {leaf1: "leaf1 (RED queue)"}, {gpu3: "gpu3 (receiver)"}]
simulate:
  - caption: "gpu1 opens the connection with a SYN that has ECE and CWR set, tcpdump's flags [SEW]: \"I can do ECN\". The SYN itself is Not-ECT (tos 0x0), as RFC 3168 requires."
    send:
      - {from: gpu1, to: gpu3, label: "SYN, ECE+CWR: I can do ECN", time: "0 ms", pdu: {proto: TCP SYN, Flags: "[SEW]", ECE: "1", CWR: "1", IP ECN: "00 Not-ECT"}, tag: [Flags]}
  - caption: "gpu3 agrees: its SYN-ACK carries ECE only, flags [S.E]. ECN is on for this connection."
    send:
      - {from: gpu3, to: gpu1, label: "SYN-ACK, ECE: so can I", time: "+0.15 ms", pdu: {proto: TCP SYN-ACK, Flags: "[S.E]", ECE: "1", CWR: "0"}, tag: [Flags]}
    mark: {gpu1: {text: ECN agreed, tone: ok}, gpu3: {text: ECN agreed, tone: ok}}
  - caption: "Data leaves gpu1 marked ECN-capable, ECT(0). It arrives at leaf1 faster than the 6 Mbit/s link drains, the queue passes Kmin, and RED changes the mark to CE instead of dropping the packet. 51 ms after the SYN gpu3 receives bytes 28998 to 30446 marked CE (tos 0x3)."
    send:
      - {from: gpu1, to: leaf1, label: "data, ECT(0)", pdu: {proto: IPv4 + TCP, IP ECN: "10 ECT(0)"}, tag: [IP ECN]}
      - {from: leaf1, to: gpu3, label: "data 28998:30446, now CE", pdu: {proto: IPv4 + TCP, IP ECN: "11 CE", Seq: "28998:30446"}, new: [IP ECN], tag: [IP ECN]}
    mark: {leaf1: {text: "queue past Kmin: CE", tone: warn}}
  - caption: "gpu3 sees CE and sets ECE on its acknowledgment, the one for those same bytes (ack 30446). It reaches gpu1 56.5 ms after the SYN."
    send:
      - {from: gpu3, to: gpu1, label: "ACK 30446, ECE: you were marked", pdu: {proto: TCP ACK, Flags: "[.E]", Ack: "30446", ECE: "1"}, new: [ECE], tag: [Flags]}
  - caption: "gpu1 cuts its congestion window, as it would for one lost packet, and its very next segment carries CWR, flags [.W]: \"I have slowed down\". Nothing was lost or sent twice."
    send:
      - {from: gpu1, to: leaf1, label: "data 69542, CWR: window cut", time: "+56.6 ms", pdu: {proto: IPv4 + TCP, Flags: "[.W]", Seq: "69542", CWR: "1", IP ECN: "10 ECT(0)"}, new: [CWR], tag: [Flags]}
    mark: {gpu1: {text: window cut, tone: info}}
  - caption: "The queue stays near Kmin, so marks keep coming: every ACK carries ECE, and gpu1 sends CWR again about once a round trip. The test's result: 5.77 Mbit/s sent with 0 retransmits, and leaf1's RED counted 110 marks and 0 drops."
    send:
      - {from: gpu1, to: leaf1, label: "CWR again", time: "+112.8 ms"}
      - {from: gpu1, to: leaf1, label: "CWR again", time: "+151.4 ms"}
    mark: {leaf1: {text: "marked 110, pdrop 0", tone: ok}, gpu1: {text: "0 retransmits", tone: ok}}
```

```quiz
question: "After Task 1, gpu1 marks its packets ECT(0) but leaf1 still drops at the tail. Why?"
choices:
  - text: "leaf1 still runs pfifo, which never inspects or sets ECN bits"
    correct: true
    why: "ECN needs ECN-capable endpoints and an ECN-capable queue at the bottleneck."
  - text: "gpu3 didn't agree to ECN in the handshake"
    why: "All three hosts have tcp_ecn=1, so the handshake succeeds and data is sent ECT(0)."
  - text: "The queue limit is too small for ECN"
    why: "Size doesn't matter; pfifo has no marking logic at any size."
```

```quiz
question: "Before Task 1, why did ping round-trip times climb to about 200 ms during the upload?"
choices:
  - text: "The pings waited behind a full 100-packet queue draining at 6 Mbit/s"
    correct: true
    why: "150,000 bytes at 6 Mbit/s take about 200 ms to drain; that's bufferbloat."
  - text: "leaf1 dropped the pings and gpu1 resent them"
    why: "ping doesn't resend; the long times are pure queuing delay."
  - text: "leaf1 deliberately delays ICMP"
    why: "pfifo treats every packet alike; ping simply queued behind the bulk traffic."
```

## Part 2 — Configuring ECN marking thresholds with RED

### Setting `Kmin`, `Kmax`, and `Pmax` on the bottleneck leaf

Replace `leaf1`'s `pfifo` under the 6 Mbit/s HTB class `1:10` with Linux `tc red ... ecn`. The parameters follow the shape of a DCQCN switch profile, scaled down for a 6 Mbit/s link:

- `min 6000` ($K_{min}$ = 6 kilobytes (KB), roughly four 1,500-byte packets): marking starts early. At 6 Mbit/s, 6,000 bytes drain in 8 ms and 18,000 bytes in 24 ms, so a queue held between them waits far less than the full `pfifo`'s 200 ms.
- `max 18000` ($K_{max}$ = 18 KB, twelve packets): marking probability ramps linearly from 0% at 6 KB to 10% (`probability 0.1`, $P_{max}$) at 18 KB.
- `limit 60000`: hard ceiling on the real (not average) queue, 60 KB. A packet that would push the queue past it is dropped, whatever its ECN bits.
- `avpkt 1500 burst 7`: together set how quickly the average follows the real queue. A larger `burst` makes the average more sluggish, so longer bursts get through before marking starts. The tc-red(8) guideline, (min + min + max) / (3 × avpkt), gives 30,000 / 4,500 ≈ 7.
- `bandwidth 6mbit`: lets RED age the average down after the queue has sat idle. It does not shape traffic; the HTB class does that.
- `ecn`: tells RED to mark `ECT` packets `CE` instead of dropping them.

```mermaid
flowchart TD
  P["Packet arrives at leaf1 eth3"] --> Q{"Average queue depth?"}
  Q -->|"below 6 KB (Kmin)"| E["Enqueue unmarked"]
  Q -->|"6–18 KB (Kmin..Kmax)"| R{"Random draw ≤ P(q)?"}
  R -->|no| E
  R -->|yes| C{"IP header ECT?"}
  C -->|yes| M["Mark CE (11), enqueue"]
  C -->|no| D["Drop packet (early)"]
  Q -->|"above 18 KB (Kmax)"| C
```

**Predict:** After replacing `pfifo` with `red ... ecn` on `leaf1` `eth3`, what will happen to (1) the ping round-trip time during `gpu1`'s upload, (2) TCP retransmits in `iperf3`, and (3) RED's `marked` vs `early` counters?

**Task 2.** Replace `pfifo` on `leaf1` `eth3` (parent `1:10`) with RED and ECN marking.

```bash on:leaf1
tc qdisc replace dev eth3 parent 1:10 handle 13: red limit 60000 min 6000 max 18000 \
  avpkt 1500 burst 7 bandwidth 6mbit probability 0.1 ecn
tc qdisc show dev eth3 parent 1:10
```

```vendors
ios-xe:
  cmd: |
    policy-map AI-FABRIC
     class class-default
      random-detect
      random-detect ecn
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html
eos:
  cmd: |
    interface Ethernet1
     tx-queue 0
      random-detect ecn minimum-threshold 6 kbytes maximum-threshold 18 kbytes max-mark-probability 10
  doc: https://www.arista.com/en/um-eos/eos-qos
```

Run **Ping during load: gpu1 → gpu3** and **Single flow: gpu1 → gpu3, 8 Mbit/s (6 s)** in **Tests**, then inspect **leaf1 ECN marking counters (tc -s qdisc)**:

```bash on:leaf1
tc -s qdisc show dev eth3 parent 1:10
```

```vendors
ios-xe:
  cmd: show policy-map interface GigabitEthernet0/0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html
```

A typical `tc -s qdisc` output after the load test looks like this:

```text
qdisc red 13: parent 1:10 limit 60000b min 6000b max 18000b ecn 
 Sent 3770440 bytes 2510 pkt (dropped 1, overlimits 103 requeues 0) 
 backlog 0b 0p requeues 0
  marked 102 early 1 pdrop 0 other 0 
```

Reading every counter on the bottom line:

- `marked 102`: `ECT` packets that RED marked `CE` and **forwarded** instead of dropping, slowing `gpu1`'s TCP sender with **0 retransmits**. The kernel adds random marks (between `min` and `max`) and forced marks (above `max`) into this one number.
- `early 1`: packets RED picked but could only drop because they were `Not-ECT`, again random plus forced.
  - An ICMP `ping` is `Not-ECT` (`00`) and cannot be marked.
  - ECN TCP sends very few `Not-ECT` packets: its SYN, and any retransmissions. So with only TCP running, `early` normally stays at or near `0`.
- `pdrop 0`: drops because the real queue reached `limit` (`60000b`); `0` proves the buffer never overflowed.
- `overlimits 103`: every time RED decided to act, mark or drop, so here `marked` + `early`.

### What happened

Three things changed:

- Queuing delay collapsed from ~200 ms to roughly 13–25 ms.
- `iperf3` kept the full ~5.7 Mbit/s TCP payload rate with **zero** retransmissions.
- `tc -s qdisc` showed a rising `marked` counter with `pdrop 0`.

RED held the average queue near `Kmin`. Its `CE` marks slowed `gpu1` down before the buffer ever filled.

The link carried the same traffic with a much shorter queue. That is the case against the deep buffer: the ~200 ms of waiting bought no throughput. As the lesson's own reasoning, a sender only needs enough queued to keep the link busy while it recovers from a cut, and everything above that is delay for whoever shares the port, like the ping.

<details class="deeper"><summary>Going deeper: the lab's thresholds next to DCQCN's</summary>

The DCQCN paper tested 40 gigabit per second (Gbps) links and settled on `Kmin` 5 KB, `Kmax` 200 KB and `Pmax` 1%. In its 20-machine incast test, the switch counter showed the queue never exceeding 100 KB, which is 20 microseconds of waiting at 40 Gbps. This lab's link is about 6,700 times slower, so the same few kilobytes mean milliseconds: 6 KB is 8 ms at 6 Mbit/s.

The lab's `Pmax` of 10% is also ten times the paper's. With only two slow TCP senders, a higher marking probability makes the effect easy to see in a few seconds of traffic. The shape is what carries over: start marking early, ramp gently, and keep `limit` far above `max`.

</details>

Step through the marking that held the queue near Kmin, first in general, then for this upload with a ping alongside it:

```show
title: RED marking curve on leaf1 eth3
text: "Between Kmin (6 KB) and Kmax (18 KB), leaf1 marks ECT flows instead of dropping. After Task 2, run Single flow: gpu1 → gpu3, 8 Mbit/s (6 s) and Two-GPU incast: gpu2 sends 5 Mbit/s (6 s) together to watch the real CE marks reach leaf2."
live: {link: "leaf2:eth1", filter: "ECN CE", label: "CE marked", color: "#e8590c"}
start:
  ports:
    leaf1:eth3: {text: "RED · 6–18 KB", tone: info}
simulate:
  - caption: gpu1 and gpu2 both burst toward gpu3, pushing leaf1 eth3's queue above 6 KB (Kmin).
    send:
      - {path: [gpu1, leaf1], label: "ECT(0) · 8M", color: "#1c7ed6"}
      - {path: [gpu2, leaf1], label: "ECT(0) · 5M", color: "#2b8a3e", at: 0.15}
    ports:
      leaf1:eth3: {text: "queue 10 KB · mark", tone: warn}
  - caption: leaf1 marks selected packets CE and forwards them; neither flow loses a packet.
    send:
      - {path: [leaf1, leaf2, gpu3], label: "CE marked", color: "#e8590c"}
  - caption: Both senders back off proportionally, holding the queue near Kmin with low latency.
    ports:
      leaf1:eth3: {text: "steady · ~15 ms", tone: ok}
```

```show
title: RED marks TCP and drops ping
text: "After Task 2, during gpu1's upload, with Kmin 6,000 bytes and Kmax 18,000 bytes on leaf1 eth3. Run Ping during load: gpu1 → gpu3 to watch the real CE-marked data arrive at leaf2; no ping ever carries the mark."
live: {link: "leaf2:eth1", filter: "ECN CE", label: "data · CE", color: "#e8590c"}
tables:
  "leaf1: tc -s qdisc (red 13:)":
    columns: [marked, early, pdrop]
    rows:
      - ["0", "0", "0"]
start:
  ports: {leaf1:eth3: {text: "red · ecn", tone: info}}
simulate:
  - caption: The average queue passes Kmin. RED's random draw picks a TCP packet, sees ECT(0), rewrites it CE and forwards it.
    send:
      - path: [gpu1, leaf1, leaf2, gpu3]
        label: data · CE
        color: "#e8590c"
        pdu: {proto: IPv4 + TCP, ECN: "11 CE (was ECT(0))"}
        new: [ECN]
    tables: {"leaf1: tc -s qdisc (red 13:)": {set: [["1", "0", "0"]]}}
    ports: {leaf1:eth3: {text: "~6 KB", tone: warn}}
  - caption: gpu3 echoes ECE, and gpu1 trims its window. No retransmission, and the queue stays near Kmin, so the wait is about 13–25 ms, not 200 ms.
    send:
      - path: [gpu3, leaf2, leaf1, gpu1]
        label: ACK · ECE
        color: "#c2255c"
        pdu: {proto: TCP ACK, ECE: "1"}
    tables: {"leaf1: tc -s qdisc (red 13:)": {set: [["102", "0", "0"]]}}
  - caption: A ping arrives as Not-ECT. When the draw picks it, RED can't mark it, so it drops it early.
    send:
      - from: gpu1
        to: leaf1
        label: ping
        color: "#e8590c"
        drop: "Not-ECT · early drop"
        pdu: {proto: IPv4 + ICMP, ECN: "00 Not-ECT"}
    tables: {"leaf1: tc -s qdisc (red 13:)": {set: [["102", "1", "0"]]}}
```

The counters themselves, read before and after the two load tests in one run of this lab:

```show
title: leaf1's RED counters across the load tests
text: tc -s on leaf1's bottleneck queue, the single-flow test, and the ping during load, run one after the other after Task 2.
simplifies: Each tc output is cut to the RED queue (parent 1:10); iperf3 is filtered to its summary lines, as in the Tests panel.
scene: [{type: terminal, id: leaf1, host: "root@leaf1", prompt: "#", from: "ai-congestion-ecn after Task 2, tc -s on leaf1"}, {type: terminal, id: gpu1, host: "root@gpu1", prompt: "#", from: "ai-congestion-ecn after Task 2, iperf3 and ping"}]
simulate:
  - caption: "Right after Task 2, RED on leaf1's eth3 has seen nothing: every counter is 0."
    run:
      leaf1:
        cmd: tc -s qdisc show dev eth3 parent 1:10
        out: |
          qdisc red 13: parent 1:10 limit 60000b min 6000b max 18000b ecn
           Sent 0 bytes 0 pkt (dropped 0, overlimits 0 requeues 0)
           backlog 0b 0p requeues 0
            marked 0 early 0 pdrop 0 other 0
        hl: {"marked 0 early 0 pdrop 0": muted}
  - caption: "gpu1 pushes 8 Mbit/s at a 6 Mbit/s link for 6 s. TCP settles at 5.77 Mbit/s with 0 in the retransmit column."
    run:
      gpu1:
        cmd: iperf3 -c 192.168.3.10 -b 8M -t 6 | grep -E 'sender|receiver'
        out: |
          [  5]   0.00-6.00   sec  4.12 MBytes  5.77 Mbits/sec    0             sender
          [  5]   0.00-6.02   sec  4.00 MBytes  5.57 Mbits/sec                  receiver
        hl: {"5.77 Mbits/sec    0": ok}
  - caption: "RED marked 110 packets CE and dropped none: early 0, pdrop 0. overlimits counts every time RED acted, here the same 110."
    run:
      leaf1:
        cmd: tc -s qdisc show dev eth3 parent 1:10
        out: |
          qdisc red 13: parent 1:10 limit 60000b min 6000b max 18000b ecn
           Sent 4532042 bytes 3012 pkt (dropped 0, overlimits 110 requeues 0)
           backlog 0b 0p requeues 0
            marked 110 early 0 pdrop 0 other 0
        hl: {"marked 110": ok, "early 0 pdrop 0": ok}
  - caption: "The Tests panel's ping-during-load test, in two parts: first a second 7 s upload starts in the background."
    run:
      gpu1:
        cmd: "iperf3 -c 192.168.3.10 -b 8M -t 7 >/dev/null 2>&1 &"
  - caption: "Two seconds in, a ping runs alongside it: no loss, and about 14 ms round trip instead of the 200 ms of a full pfifo queue."
    run:
      gpu1:
        cmd: "sleep 2; ping -c 8 -i 0.3 192.168.3.10 | tail -2; wait"
        out: |
          8 packets transmitted, 8 received, 0% packet loss, time 2107ms
          rtt min/avg/max/mdev = 11.212/13.961/19.597/3.276 ms
        hl: {"0% packet loss": ok, "11.212/13.961/19.597": info}
  - caption: "marked has climbed to 221; early is still 0. RED never happened to pick a ping in this run, so nothing was dropped. In the run printed above it picked one, which is the early 1 there: a Not-ECT packet can only be dropped."
    run:
      leaf1:
        cmd: tc -s qdisc show dev eth3 parent 1:10
        out: |
          qdisc red 13: parent 1:10 limit 60000b min 6000b max 18000b ecn
           Sent 9806260 bytes 6519 pkt (dropped 0, overlimits 221 requeues 0)
           backlog 0b 0p requeues 0
            marked 221 early 0 pdrop 0 other 0
        hl: {"marked 221": ok, "early 0": info}
```

> **Think about it:** What would happen if you set `gpu1` back to `net.ipv4.tcp_ecn=0` while RED stays configured with `ecn`? Try it briefly (`sysctl -w net.ipv4.tcp_ecn=0`, run the test, then set it back to `1`) and watch `early` drops vs `marked`.

```quiz
question: "After Task 2, tc -s qdisc shows marked 102, early 1, pdrop 0. What does early 1 most likely count?"
choices:
  - text: "A Not-ECT packet, such as a ping, that RED picked and could only drop"
    correct: true
    why: "ECT packets are marked; Not-ECT ones selected by the random draw are dropped early."
  - text: "A TCP packet that overflowed the 60,000-byte limit"
    why: "Overflow drops are counted as pdrop, which is 0."
  - text: "A packet RED marked twice"
    why: "A packet is marked once; early counts drops, not marks."
```

```quiz
question: "Why does RED with ECN cut queuing delay from about 200 ms to about 20 ms?"
choices:
  - text: "CE marks make gpu1 slow down once the average queue passes Kmin, so the queue never builds up"
    correct: true
    why: "The sender backs off long before the buffer fills, keeping the queue short."
  - text: "RED makes the link faster"
    why: "The link is still 6 Mbit/s; only the queue length changed."
  - text: "RED drops every packet above Kmin"
    why: "With ECN it marks ECT packets instead of dropping them; retransmits stay at zero."
```

## Part 3 — DCQCN feedback and PFC trade-offs

### Watching a two-GPU incast, and how hardware RoCEv2 differs

Start **Single flow: gpu1 → gpu3, 8 Mbit/s (6 s)** and **Two-GPU incast: gpu2 sends 5 Mbit/s (6 s)** together in **Tests**. Both flows share the 6 Mbit/s link (~3 Mbit/s each) while `leaf1` marks `CE` packets on both streams.

On a real RoCEv2 AI cluster, the switch performs this exact ECN marking step, while the NICs replace TCP's `ECE`/`CWR` with **DCQCN**:

1. The receiving RDMA NIC sees `CE` and sends a small **CNP** back to the sender. CNPs are rate-limited: the DCQCN paper used at most one per flow every 50 microseconds, and NVIDIA's current default is one per port every 4 microseconds.
2. The sending RDMA NIC cuts its transmission rate and gradually ramps back up once CNPs stop arriving.
3. **PFC** sits behind ECN as a last-resort safety net. Sometimes an incast burst arrives faster than one round trip of DCQCN feedback. Then the switch sends an IEEE 802.1Qbb **PFC pause** frame upstream. The pause halts that traffic class before the buffer overflows.

**Predict:** Why should ECN marking start (at $K_{min}$) *below* the PFC pause threshold on an AI switch port?

### What happened

In the two-GPU incast, ECN kept both flows sharing the 6 Mbit/s link smoothly, without tail drops.

On a lossless RoCEv2 fabric, the order of the thresholds matters. Start marking ($K_{min}$) well below the PFC pause threshold, and DCQCN has time to slow the senders end to end. Start marking above it, and PFC fires first: it halts upstream links and spreads congestion backwards across the fabric before ECN gets a chance to act. That is the order the DCQCN paper's requirement rules out.

```show
title: Two senders, one link, both slowed by marks
text: "The two-GPU incast in Part 3, gpu1 at 8 Mbit/s and gpu2 at 5 Mbit/s into a 6 Mbit/s link. Run Single flow: gpu1 → gpu3, 8 Mbit/s (6 s) and Two-GPU incast: gpu2 sends 5 Mbit/s (6 s) together to watch real CE marks from both flows reach leaf2."
live: {link: "leaf2:eth1", filter: "ECN CE", label: "CE marked", color: "#e8590c"}
start:
  ports: {leaf1:eth3: {text: "red · ecn · 6 Mbit/s", tone: info}}
simulate:
  - caption: Together the senders offer 13 Mbit/s for a 6 Mbit/s egress interface. The queue passes Kmin.
    send:
      - {path: [gpu1, leaf1], label: "8M offered", color: "#e8590c"}
      - {path: [gpu2, leaf1], label: "5M offered", color: "#e8590c"}
    ports: {leaf1:eth3: {text: past Kmin, tone: warn}}
  - caption: RED marks CE on packets of both flows, roughly in proportion to how much each sends.
    send:
      - {path: [leaf1, leaf2, gpu3], label: "gpu1 · CE", color: "#e8590c"}
      - {path: [leaf1, leaf2, gpu3], label: "gpu2 · CE", color: "#e8590c", at: 0.2}
  - caption: gpu3 echoes ECN-Echo (ECE) to both senders, and each backs off. They settle near 3 Mbit/s each with no tail drops. On RoCEv2 hardware the echo would be a Congestion Notification Packet (CNP) from the receiving NIC.
    send:
      - {path: [gpu3, leaf2, leaf1, gpu1], label: ECE, color: "#c2255c"}
      - {path: [gpu3, leaf2, leaf1, gpu2], label: ECE, color: "#c2255c", at: 0.2}
    ports: {leaf1:eth1: {text: "~3M", tone: ok}, leaf1:eth2: {text: "~3M", tone: ok}}
```

On a hardware RoCEv2 fabric, the same incast plays out with DCQCN and PFC. Step through ECN acting first, then what happens when it is missing or tuned too late:

```show
title: DCQCN vs PFC pause storm during a sharp incast
text: Simulated. Hardware RoCEv2 and Priority Flow Control (PFC) cannot run in containers. This card compares ECN first with PFC only.
start:
  ports:
    leaf1:eth3: {text: "ECN 6 KB · PFC higher", tone: info}
simulate:
  - caption: Under DCQCN, leaf1 marks CE from 6 KB (Kmin). gpu3's NIC sends a Congestion Notification Packet (CNP), and gpu1 and gpu2 slow down before the buffer nears the PFC threshold.
    send:
      - {path: [leaf1, leaf2, gpu3], label: "RoCEv2 · CE", color: "#e8590c"}
      - {path: [gpu3, leaf2, leaf1, gpu1], label: "CNP", color: "#2b8a3e", at: 0.3}
    ports:
      leaf1:eth3: {text: "no PFC needed", tone: ok}
  - caption: If ECN is missing or tuned too late, leaf1's buffer hits the PFC threshold and sends a Layer 2 PAUSE upstream.
    ports:
      leaf1:eth3: {text: "PFC PAUSE!", tone: bad}
    send:
      - {from: leaf1, to: gpu1, label: "PFC PAUSE", color: "#c92a2a"}
      - {from: leaf1, to: gpu2, label: "PFC PAUSE", color: "#c92a2a"}
  - caption: The pause halts ALL flows in that priority class. That includes innocent traffic headed for ports that are not congested (head-of-line blocking).
    ports:
      leaf1:eth1: {text: "paused · HoL", tone: warn}
      leaf1:eth2: {text: "paused · HoL", tone: warn}
```

```quiz
question: "On a RoCEv2 fabric, what plays the role TCP's ECE flag plays in this lab?"
choices:
  - text: "A Congestion Notification Packet sent by the receiving NIC"
    correct: true
    why: "RoCEv2 runs over UDP, so DCQCN uses a separate CNP to carry the congestion signal back."
  - text: "A PFC pause frame from the switch"
    why: "PFC is a hop-by-hop pause, not an end-to-end congestion echo."
  - text: "The CE mark itself"
    why: "CE travels forward to the receiver; something still has to carry it back to the sender."
```

```quiz
question: "What happens if the PFC pause threshold is set below Kmin?"
choices:
  - text: "PFC pauses upstream links before ECN marks anything, spreading congestion backwards"
    correct: true
    why: "The blunt tool fires first, causing head-of-line blocking and possible pause storms."
  - text: "ECN and PFC both fire at the same time, which is ideal"
    why: "The goal is ECN first and PFC only rarely; firing together still pauses innocent traffic."
  - text: "Nothing changes, because PFC and ECN are independent"
    why: "They work separately, ECN on the egress queue and PFC on the ingress queue, but their thresholds decide which acts first. That is why the two must be set together."
```

## Implementation notes

- **Linux `tc qdisc replace` handle quirk.** Replacing `pfifo` (handle `10:`) with `red` under the same handle `10:` fails with `Invalid qdisc name`. A fresh handle (`13:`) swaps the qdisc cleanly in one command.
- **No RoCEv2 or PFC in containerlab.** Linux virtual Ethernet (veth) pairs, the links between the lab's containers, do not implement IEEE 802.1Qbb PFC pause frames or RDMA hardware offload. So this lab runs real IP ECN codepoints (`ECT(0)` → `CE`) and real `tc red` thresholds over TCP. You see the exact switch marking mechanics. DCQCN CNPs and PFC pause propagation are modeled in the simulated cards.
- **Byte thresholds vs delay thresholds.** `tc red` uses byte thresholds (`min`/`max`), just like switch hardware weighted RED profiles (`Kmin`/`Kmax`). Byte thresholds must be retuned if the link speed changes. `fq_codel` (RFC 8290) measures how long each packet waits (its sojourn time) instead, so it adapts across link speeds.

## Summary

- ECN lets a congested switch mark a packet CE instead of dropping it, but only if the sender declared itself capable with ECT. A Not-ECT packet can only be dropped.
- Without ECN, the 100-packet queue on the 6 Mbit/s link filled completely. Every packet waited about 200 ms, and TCP slowed down only after losing data.
- Turning ECN on at the hosts alone changed nothing, because the plain tail-drop queue never looks at the ECN bits. The hosts and the congested queue both have to take part.
- With RED and ECN on the bottleneck, delay fell to roughly 13–25 ms, throughput stayed the same, and TCP retransmitted nothing.
- RED compares a smoothed average queue with two thresholds. Below Kmin it marks nothing, between them it marks a rising random share, and above Kmax Linux marks every ECT packet.
- The queue counters tell the story: marked counts packets that were signaled and forwarded, early counts Not-ECT packets RED could only drop, and pdrop counts overflow.
- On RoCEv2 hardware the switch marks in the same way, but the receiving card sends a CNP and the sending card cuts its rate. That scheme is DCQCN.
- PFC is the safety net behind ECN. Marking has to start well below the PFC threshold, or the pause fires first and stops innocent traffic too.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Incast | Several senders converging on one egress port | Scenario |
| Bufferbloat | The extra waiting a large, full buffer adds to every packet | Concepts for this lab |
| ECT and Not-ECT | The sender's declaration in the IP header that it does, or does not, understand ECN marks | Concepts for this lab |
| CE | Congestion Experienced: the mark a switch writes when its queue passes the threshold | Concepts for this lab |
| ECE and CWR | TCP flags: the receiver's echo of a mark, and the sender's reply that it has slowed down | Concepts for this lab |
| RED | Random Early Detection: acts on a random share of packets as the average queue grows | Concepts for this lab |
| Kmin, Kmax, Pmax | Where the marking ramp starts and ends, and the marking probability at its end | Concepts for this lab |
| Qdisc | Queuing discipline: the queue on a Linux interface, together with its rules | Part 1 |
| Forced mark | A mark on every ECT packet because the average queue is above the upper threshold | Concepts for this lab |
| DCQCN and CNP | Congestion control in network cards, and the notification packet the receiver sends back | Part 3 |
| PFC | Priority Flow Control: a Layer 2 pause for one priority class | Part 3 |
| Head-of-line blocking | Innocent traffic waiting because its whole class is paused | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ai-congestion-ecn
```

## Further consideration

1. Suppose a 400-gigabit AI fabric has a 10-microsecond round-trip time across the spines. How many bytes are "in flight" (the bandwidth-delay product) on one link, and why does that number set a floor on how small $K_{min}$ can be without under-utilizing the link?
2. If one misbehaving host ignores ECN and CNPs while PFC is enabled on the fabric, how can that single host cause a **PFC pause storm** that slows down unrelated training jobs on other leaves?
3. Why do some modern AI Ethernet designs (such as Ultra Ethernet) aim to eliminate PFC altogether by adding selective retransmission and packet spraying at the transport layer?
4. In Part 2, you marked packets on `leaf1` `eth3` (egress). On a real multi-port switch with a shared packet buffer, why is ECN marking also applied at egress queues rather than ingress ports?

## Reference

- [RFC 3168 §5, §6.1, §7](https://www.rfc-editor.org/rfc/rfc3168.html): IP ECN codepoints (`Not-ECT`, `ECT(0)`, `ECT(1)`, `CE`), TCP `ECE`/`CWR` signaling, the ECN-setup SYN and SYN-ACK and no `ECT` on them (§6.1.1), why the SYN-ACK clears CWR (§6.1.1.2), no `ECT` on retransmissions (§6.1.5), drop above the upper threshold (§7), DECbit cited as RJ90 (§5), standard in 2001 (Introduction, Concepts, Parts 1–2)
- [RFC 3168 §6.1.1.1](https://www.rfc-editor.org/rfc/rfc3168.html#section-6.1.1.1), [§6.1.3](https://www.rfc-editor.org/rfc/rfc3168.html#section-6.1.3), [§20.1](https://www.rfc-editor.org/rfc/rfc3168.html#section-20.1): middleboxes that drop an ECN SYN, why the echo repeats, why senders declare support (Concepts, tcp_ecn fold)
- [Floyd, "TCP and Explicit Congestion Notification", 1994](https://www.icir.org/floyd/papers/tcp_ecn.4.pdf): ECN for TCP before it was a standard (Introduction)
- [Floyd and Jacobson, "Random Early Detection Gateways for Congestion Avoidance", 1993](https://www.icir.org/floyd/papers/early.twocolumn.pdf): RED's goals, synchronized slowdowns under tail drop, and the DECbit scheme it follows (Introduction, Concepts)
- [Guo et al., "RDMA over Commodity Ethernet at Scale", SIGCOMM (Association for Computing Machinery Special Interest Group on Data Communication conference) 2016](https://courses.grainger.illinois.edu/cs598hpn/fa2019/papers/microsoftrdma.pdf) §2: headroom, and only two lossless classes (Concepts)
- [RFC 9293 §3.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.1): TCP control bits CWR, ECE, URG, ACK, PSH, RST, SYN, FIN (Part 1)
- [RFC 8311 §4.3](https://www.rfc-editor.org/rfc/rfc8311.html#section-4.3): ECT on SYN and SYN-ACK allowed for documented experiments (Part 1)
- [RFC 9331 §2](https://www.rfc-editor.org/rfc/rfc9331.html): L4S senders use `ECT(1)` (Concepts)
- [Linux include/net/inet_ecn.h](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/inet_ecn.h): `INET_ECN_xmit` sets `ECT(0)` (Concepts)
- [Linux ip-sysctl.rst, `tcp_ecn`](https://docs.kernel.org/networking/ip-sysctl.html): values 0–5, AccECN, default 2, and the fallback to a SYN without ECN (tcp_ecn fold)
- [Linux net/sched/sch_red.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/sched/sch_red.c): probabilistic and forced marks and drops, `harddrop`, `nodrop`, how `marked`, `early`, `pdrop` and `overlimits` are counted (Concepts, Part 2)
- [Zhu et al., "Congestion Control for Large-Scale RDMA Deployments", SIGCOMM (Association for Computing Machinery Special Interest Group on Data Communication conference) 2015](https://conferences.sigcomm.org/sigcomm/2015/pdf/papers/p523.pdf): DCQCN, `Kmin` 5 KB / `Kmax` 200 KB / `Pmax` 1% at 40 Gbps, queue under 100 KB, CNP every 50 µs per flow, go-back-N on ConnectX-3 Pro, marking must begin before PFC is reached, with a testbed limit of 21.75 KB for the start of marking (§4), no slow start, RED supported on all modern switches, authors from Microsoft and Mellanox (Introduction, Concepts, Parts 2–3)
- [NVIDIA DOCA, DCQCN CC parameters](https://networking-docs.nvidia.com/doca/sdk/dcqcn-cc-parameters): `min_time_between_cnps` default 4 µs (Concepts, Part 3)
- [RFC 7567](https://www.rfc-editor.org/rfc/rfc7567.html): IETF recommendations for Active Queue Management (Part 2); §1.4 and [§4.3](https://www.rfc-editor.org/rfc/rfc7567.html#section-4.3) on RED no longer being the default and on tuning (Concepts)
- [RFC 8290](https://www.rfc-editor.org/rfc/rfc8290.html): Flow Queue CoDel (Implementation notes)
- [tc(8)](https://man7.org/linux/man-pages/man8/tc.8.html): qdisc is short for queuing discipline (Part 1)
- [tc-red(8)](https://man7.org/linux/man-pages/man8/tc-red.8.html): `min`, `max`, `probability`, `limit`, `burst` guideline, `avpkt`, `bandwidth`, `ecn`, `harddrop` (Part 2)
- [Cisco IOS QoS Command Reference, Q–R](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html), [S–Z](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-s1.html): `random-detect ecn`, `show policy-map interface` (Parts 1–2)
- [Arista EOS QoS User Manual](https://www.arista.com/en/um-eos/eos-qos): `random-detect ecn` thresholds (Part 2)
- [Juniper Junos CoS drop-profiles](https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/drop-profiles-edit-cos.html): RED fill-level and probability profiles (Part 1)
