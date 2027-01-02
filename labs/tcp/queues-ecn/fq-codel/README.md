# Active queue management: fq_codel

## Introduction

**The problem.** In `tcp-queues-ecn-bufferbloat` you saw two failures. A deep First-In, First-Out (FIFO) queue
causes bufferbloat. A tiny FIFO drops harmless bursts. (For the overview, see
`tcp-reading-congestion`.) `fq_codel` solves both by combining two separate mechanisms: CoDel
decides *when* to drop, and flow queuing decides *whose turn* it is.

**Where it came from.** Both halves are older than the name. **Fair queuing, 1985.** John Nagle pointed out that a FIFO rewards bad manners. His cure was a
separate queue for each sending host, served in turn, one packet each ([Request for Comments (RFC)
970](https://www.rfc-editor.org/rfc/rfc970.html)).

**CoDel and FQ-CoDel.** Kathleen Nichols and Van Jacobson designed CoDel to have no knobs to turn in
normal use ([RFC 8289 §1](https://www.rfc-editor.org/rfc/rfc8289.html#section-1)). FQ-CoDel grew out
of the community effort against bufferbloat, and was first developed in the Linux kernel ([RFC 8290
§1](https://www.rfc-editor.org/rfc/rfc8290.html#section-1)). Dave Taht and Eric Dumazet are among
the authors of that RFC.

**Where this lab fits.** This is the second of three labs in the queue series. It follows
`tcp-queues-ecn-bufferbloat`, where a short queue cut the delay but dropped bursts, and comes before
`tcp-queues-ecn-ecn`, which replaces the drops with marks.

## Before you start

- `tcp-queues-ecn-bufferbloat`: a loss-based sender fills a deep queue, a full queue is delay for
  everyone, and a very short one drops harmless bursts.

## Scenario

A 30-packet queue brought the ping down to about 48 ms during an upload. But it drops bursts and
needs retuning whenever the link changes. In this lab you replace it with `fq_codel`, which manages
the queue by *time* and gives each flow its own line.

You may already be running it. The kernel's built-in default is still `pfifo_fast`, but a number of
Linux distributions switch it ([Request for Comments (RFC) 8290 §1](https://www.rfc-editor.org/rfc/rfc8290.html#section-1)). On the Ubuntu virtual machine (VM) these labs run in,
`sysctl net.core.default_qdisc` answers `fq_codel`. That is set by
`/etc/sysctl.d/10-bufferbloat.conf`, from Ubuntu's `procps` package.

## Concepts for this lab

### CoDel: managing queues by sojourn time (RFC 8289)

**The gist.** Don't wait for the buffer to fill. Watch how long packets wait, and tell the sender to
slow down as soon as the wait stays too long. That idea is called **Active Queue Management (AQM)**:
it signals Transmission Control Protocol (TCP) senders to slow down *before* the buffer is full.

**Controlled Delay (CoDel)** measures time, not packets, because how long a packet count takes to
drain depends on the link speed. It timestamps every packet as it joins the queue. When the packet
leaves, CoDel works out its **sojourn time**: how long it actually waited. Two settings drive it:

- **Target (`5 ms`):** the standing queueing delay CoDel accepts.
- **Interval (`100 ms`):** roughly the round-trip time (RTT) of a typical connection on the terrestrial
  Internet. That is long enough for a sender to react to a drop, and for a normal burst to dissipate
  ([RFC 8289 §4](https://www.rfc-editor.org/rfc/rfc8289.html#section-4)).

**The rule.** Suppose even the *shortest* sojourn time stays above `5 ms` for a whole `100 ms`
interval. Then a standing queue has formed. CoDel enters its **dropping state** and drops one packet
from the *head* of the queue, so the sender hears about it at once instead of after the queue
drains. If the standing queue persists, CoDel drops again, sooner each time: after
`interval / √count`, so 100 ms, 71 ms, 58 ms, 50 ms… It leaves the dropping state as soon as the
sojourn time dips below `5 ms`.

**Where 5 ms and 100 ms come from.** CoDel's designers wanted an algorithm with no knobs to turn in
normal use. Earlier AQMs were hard to configure and had not been widely deployed ([RFC 8289
§1](https://www.rfc-editor.org/rfc/rfc8289.html#section-1)). So the two constants had to suit a wide
range of links.

The interval gives a sender time to react to a drop, and 100 ms worked well for round trips from 10
ms to 1 second. The target came from simulations: below 5 ms some links were no longer kept full,
and above it very little was gained ([RFC 8289
§4.3](https://www.rfc-editor.org/rfc/rfc8289.html#section-4.3)). The cost is at the edges: a lone
transfer with a round trip above 100 ms can see more drops than it should.

<details class="deeper"><summary>Going deeper: before CoDel there was RED, and CoDel's state machine in full</summary>

**Random Early Detection (RED)** (Floyd and Jacobson, 1993) is an older AQM. It tracks an *average
queue length* and drops arriving packets with a probability that rises linearly from zero at a
minimum threshold up to a maximum probability at a maximum threshold ([RFC 2309
§3](https://www.rfc-editor.org/rfc/rfc2309.html)). RFC 2309 (1998) recommended it as the default.

RFC 7567 (2015) says RED works with the right parameters, but predicting them proved difficult, so
RED has not been enabled by default and its use is limited. It no longer recommends RED or any other
specific algorithm as the default, and prefers AQMs that tune themselves ([RFC 7567
§1.2](https://www.rfc-editor.org/rfc/rfc7567.html#section-1.2)). CoDel's answer was to measure delay
directly and use constants meant to work across a wide range of links.

**CoDel step by step** (RFC 8289 §5, simplified), checked on every dequeue:

1. If the packet's sojourn time is below target (or the queue holds less than one maximum transmission unit (MTU)), clear
   `first_above_time` and send the packet.
2. Otherwise, if `first_above_time` is unset, set it to now + interval and send the packet.
3. If now has passed `first_above_time`, the queue has been above target for a whole interval: enter
   the **dropping state**, drop this packet, and schedule the next drop at now + interval ÷ √count.
4. In the dropping state, drop again each time the schedule comes due, increasing `count`, until a
   sojourn time below target ends the state.

One refinement keeps CoDel from starting over too gently: if it re-enters the dropping state soon
after leaving it (within 16 intervals in the RFC's pseudocode), `count` resumes near where it left off
rather than at 1, because the standing queue evidently came straight back.

</details>

Because CoDel measures **time** instead of packets, its `5 ms` / `100 ms` defaults work unchanged on
a 10 Mbit/s Wide Area Network (WAN) and on a 10 Gbit/s data center link. Meanwhile a huge `limit`
(10,240 packets) stays free to absorb short bursts.

```show
title: CoDel's dropping state
text: Simulated. Step through a standing queue at r1 and CoDel's drops, coming closer together until the queue is short.
simplifies: One flow's queue; sojourn times rounded. Real CoDel checks every dequeued packet.
tables:
  "r1: CoDel":
    columns: [moment, min sojourn, action]
    rows:
      - [burst, "3 ms", none]
simulate:
  - caption: A burst arrives and drains. Some packets wait 20 ms, but within 100 ms one leaves after waiting under 5 ms, so CoDel does nothing.
    send:
      - {path: [client, r1, r2, server], label: burst, color: "#e8590c"}
  - caption: client's upload builds a standing queue. For a whole 100 ms interval, even the shortest wait stays above 5 ms. CoDel enters dropping state and drops the packet at the head of the queue, so the news reaches client as early as possible.
    send:
      - {path: [client, r1], label: upload, color: "#e8590c"}
      - {path: [r1, r2], label: head packet, color: "#c92a2a", drop: CoDel drop 1}
    ports: {r1:eth2: {text: dropping state, tone: bad}}
    tables: {"r1: CoDel": {set: [[standing queue, "40 ms", "drop, next in 100 ms"]]}}
  - caption: The queue is still above target, so the next drop comes sooner, after 100 ÷ √2 ≈ 71 ms, then 58, then 50 ms.
    send:
      - {path: [r1, r2], label: head packet, color: "#c92a2a", drop: CoDel drop 2}
    tables: {"r1: CoDel": {set: [[standing queue, "15 ms", "drop, next in 71 ms"]]}}
  - caption: client has cut its window. The shortest wait dips below 5 ms and CoDel leaves dropping state. The upload keeps the link full with a queue of a few milliseconds.
    ports: {r1:eth2: {text: "≈ 5 ms", tone: ok}}
    tables: {"r1: CoDel": {set: [[controlled, "4 ms", none]]}}
```

### Flow queuing: FQ-CoDel (RFC 8290)

**The gist.** Give every conversation its own short line, and serve the lines in turn. Then a ping
never waits behind someone else's upload. RFC 8290 calls this **Flow Queue CoDel (FQ-CoDel)**;
Linux's version is `fq_codel`. It works in three steps:

1. **Sort by flow.** It hashes each packet's 5-tuple (protocol, source and destination Internet
   Protocol (IP) addresses, and ports) into one of **1,024** sub-queues (`flows 1024`).
2. **CoDel per queue.** Each sub-queue runs its own CoDel.
3. **Take turns.** It serves the sub-queues with **Deficit Round Robin (DRR)**: each gets a
   `quantum` of 1,514 bytes per turn.

**Small flows go first.** FQ-CoDel keeps two lists: **new (sparse) flows** and **old (bulk) flows**.
A flow that sends less than one `quantum` per turn stays on the sparse list: a ping, a Domain Name
System (DNS) query, or a voice frame. The sparse list is served **ahead** of bulk uploads. So small
packets no longer wait behind big ones (head-of-line blocking), with no manual Quality of Service
(QoS) rules.

**Why separate queues are fairer.** A FIFO rewards bad manners: whoever sends the most packets gets
the most of the link. With a queue for each sender, served in turn, sending more only lengthens your
own wait ([RFC 970](https://www.rfc-editor.org/rfc/rfc970.html)). FQ-CoDel applies the idea to flows
rather than hosts, and counts bytes rather than packets.

<details class="deeper"><summary>Going deeper: what happens at the 10,240-packet limit, and hash collisions</summary>

**Overload.** If packets arrive so fast that the total limit (10,240 packets, or the 32 megabyte (MB)
`memory_limit`) is reached anyway, `fq_codel` doesn't drop the arriving packet as a FIFO would. It
finds the flow with the largest backlog in bytes and drops packets from the head of *that* queue:
half of them, up to `drop_batch` (64 by default), counted in `drop_overlimit` (RFC 8290 §4.1). A flood therefore costs the flooder,
not the ping that arrives during it.

**Collisions.** 1,024 buckets is plenty for a home or office link, but flows are assigned by hash, so
two flows can share a bucket and then share its CoDel state and its turn. RFC 8290 §5.3 puts the
probability of no collision for 100 flows at 90.78%, and says an 8-way set-associative hash, as in
Cake, brings it to about 100%. Linux's `cake` also can share by host before flow.

**When the flow ends.** A new flow whose queue empties isn't forgotten at once: it moves to the
end of the old list. Otherwise it could reappear as a new queue before the old queues were served,
and a flow sending at just the right rate could starve them indefinitely (RFC 8290 §4.2).

</details>

```mermaid
flowchart TD
  P["Arriving packet on r1 eth2"] --> H["5-tuple hash<br/>(proto, src/dst IP and ports)"]
  H --> Q["1,024 per-flow queues"]
  Q --> N["New / sparse flow list<br/>(served first: ping, DNS, voice)"]
  Q --> O["Old / bulk flow list<br/>(served next: DRR quantum 1,514 B)"]
  N --> C["Per-queue CoDel<br/>(target 5 ms, interval 100 ms)"]
  O --> C
  C --> OUT["Dequeue to WAN (or drop/mark head)"]
```

```show
title: Deficit round robin, sparse flows first
text: Simulated. Step through two uploads and a ping sharing r1 under fq_codel.
simplifies: Two bulk flows and one ping, each served one quantum (1,514 bytes, one full frame) per turn.
tables:
  "r1: fq_codel lists":
    columns: [list, flows]
    rows:
      - [new (sparse), "-"]
      - [old (bulk), "upload A, upload B"]
simulate:
  - caption: Two uploads from client, to different server ports, hash into two different queues. r1 serves them in turns, one quantum of 1,514 bytes each, so each gets half the WAN.
    send:
      - {path: [client, r1, r2, server], label: upload A, color: "#e8590c"}
      - {path: [client, r1, r2, server], label: upload B, color: "#2b8a3e", at: 0.4}
  - caption: A ping arrives. Its flow had no queue, so it lands in a new queue on the sparse list.
    send:
      - {path: [client, r1], label: ping, color: "#1c7ed6"}
    tables: {"r1: fq_codel lists": {set: [[new (sparse), ping]]}}
  - caption: The sparse list is served before the bulk list, so the ping leaves next, ahead of both uploads' backlogs.
    send:
      - {path: [r1, r2, server], label: ping, color: "#1c7ed6"}
    ports: {r1:eth2: {text: ping first, tone: ok}}
  - caption: The ping's queue is empty again and its flow is finished. Had it kept sending more than a quantum per turn, it would have moved to the bulk list and waited its turn like any upload.
    tables: {"r1: fq_codel lists": {set: [[new (sparse), "-"]]}}
```

## Judge the queue by how long packets wait

Go back to the supermarket queue of the bufferbloat lab. Flow queuing adds an express till for
shoppers with one item. CoDel keeps the main lines short, so nobody stands waiting for minutes.

```mermaid
flowchart TD
  A["packet arrives"] --> H["hash the flow:<br/>addresses + ports"]
  H --> Q1["upload's queue"]
  H --> Q2["ping's queue"]
  Q1 --> S["take turns:<br/>one quantum each"]
  Q2 --> S
  S --> C{"waited > 5 ms<br/>for 100 ms?"}
  C -->|yes| D["drop, or mark (next lab)"]
  C -->|no| L["send to r2"]
```

```show
title: A queue per flow, judged by time
text: Simulated. What fq_codel does with the same upload and ping.
start:
  ports:
    r1:eth2: {text: "2 flow queues", tone: info}
simulate:
  - caption: The upload and a ping arrive at r1. fq_codel hashes each packet's addresses and ports, and puts each flow in its own queue.
    send:
      - {path: [client, r1], label: "upload", color: "#e8590c"}
      - {path: [client, r1], label: "ping", color: "#1c7ed6", at: 0.3}
  - caption: r1 takes turns between the queues. The ping's queue is short, so it goes next, not after hundreds of upload packets.
    send:
      - {path: [r1, r2, server], label: "ping", color: "#1c7ed6"}
  - caption: The upload's own packets have waited more than 5 ms for 100 ms. CoDel drops one.
    send:
      - {path: [client, r1], label: "upload", color: "#e8590c", drop: "waited too long"}
  - caption: client sees the loss and slows down, so the upload's queue shrinks back to a few milliseconds.
    send:
      - {path: [server, r2, r1, client], label: "dup ACKs", color: "#c2255c"}
    ports: {r1:eth2: {text: "queues short", tone: ok}}
```

**Predict:** the queue may now hold 10,240 packets, far more than the 1000 that caused the trouble.
What will the ping be during the upload?

**Task 1.** Replace `r1`'s queue with `fq_codel`, then measure the ping during an upload:

```bash on:r1
tc qdisc replace dev eth2 parent 1:10 handle 20: fq_codel
tc qdisc show dev eth2 parent 1:10
```

```vendors
ios-xe:
  cmd: |
    policy-map WAN-OUT
     class class-default
      fair-queue
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-d1.html
```

Cisco's `fair-queue` in class-default spreads flows across a number of dynamic queues, the FQ half.
Cisco's documentation says it can be used with queue-limit or random-detect, which handle the drops.

```bash on:client
iperf3 -c 192.168.2.10 -t 10 -b 20M | grep -E 'sender|receiver' &
sleep 4; ping -c 10 -i 0.3 192.168.2.10 | tail -1; wait
```

```bash on:r1
tc -s qdisc show dev eth2 parent 1:10
```

### What happened

```text
rtt min/avg/max/mdev = 20.615/21.218/21.897/0.391 ms
[  5]   0.00-10.00  sec  11.5 MBytes  9.65 Mbits/sec   24             sender
qdisc fq_codel 20: parent 1:10 limit 10240p flows 1024 quantum 1514 target 5ms interval 100ms ...
 Sent 12458933 bytes 8258 pkt (dropped 24, overlimits 0 requeues 0)
  maxpacket 1514 drop_overlimit 0 new_flow_count 18 ecn_mark 0
```

Reading every field of `tc -s qdisc show`:

- **`limit 10240p flows 1024 quantum 1514 target 5ms interval 100ms`: the RFC 8290 defaults.** Room
  for 10,240 packets in bursts, 1,024 flow buckets, one Ethernet frame per DRR turn, and CoDel's
  5 ms / 100 ms thresholds.
- **`dropped 24` vs `drop_overlimit 0`: drops by choice, not for lack of space.** CoDel dropped 24
  packets on purpose, to hold the upload's standing queue near 5 ms. **Zero** packets were dropped
  for hitting the 10,240-packet buffer limit.
- **`new_flow_count 18`: small flows served first.** This counts how many times a queue went on the
  new list (a flow arriving while its queue was idle, like each ping), which is served ahead of the
  old list ([kernel source](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/sched/sch_fq_codel.c?h=v6.8)). That kept the ping RTT at **21.2 ms**
  (`mdev 0.39 ms`), the same as an idle link. The upload still ran at `9.65 Mbits/sec`.
- **`ecn_mark 0`: nothing marked yet.** No packets were marked instead of dropped, because the sender
  hasn't enabled Explicit Congestion Notification (ECN) yet (next lab). `fq_codel` is ready to mark:
  that is on by default, and the full first line shows it as `ecn` (see below). But `client` has
  `net.ipv4.tcp_ecn = 2`, the Linux default. It accepts ECN when the other side asks, but never asks
  itself. So every upload packet arrived not ECN-capable, and CoDel had to drop.

**Measured: one drop, one retransmission.** We ran Task 1 five times. The drop count moved between
24 and 29. Each time, `iperf3`'s `Retr` column on `client` read the same number as the new drops on
`r1`. So every packet CoDel dropped cost the upload exactly one retransmission, and nothing else was
lost.

The full `tc -s` output also shows `memory_limit 32Mb ecn drop_batch 64` on the first line. At the
end it shows `new_flows_len 1 old_flows_len 1`: the lengths of the two lists when the counters were
read.

We also repeated the measurement with two uploads at once (`iperf3 -P 2`), under both queues:

| `r1`'s queue | Uploads | Ping average during upload | Upload rates |
|---|---|---|---|
| `pfifo limit 30` (before Task 1) | 1 | 48.6 ms | 9.86 Mbit/s, 12 retransmissions |
| `fq_codel` | 1 | 21.3 ms | 9.65 Mbit/s, 24 retransmissions |
| `pfifo limit 30` | 2 | 51.8 ms | 5.87 and 3.98 Mbit/s |
| `fq_codel` | 2 | 21.5 ms | 5.03 and 5.03 Mbit/s |

Idle, the ping averaged about 21 ms: the 10 ms of delay each way that `r2`'s `netem` adds. Under
`fq_codel` the ping stays there whatever the uploads do. The two uploads split the link exactly, one
quantum each per round. Under the FIFO they split it however their losses happened to fall.

Notice that `fq_codel` drops more than the 30-packet FIFO here. It drops by waiting time, long before
the buffer is full. The FIFO only drops when it's full, which in this lab is about 36 ms of queue at
10 Mbit/s.

**A trap when you measure again.** Running the same `tc qdisc replace ... fq_codel` a second time
did *not* reset the counters. Our second run read `dropped 48` and `new_flow_count 33`, the totals
of both runs. Replacing a queue with an identical one leaves it in place. To start from zero, run
`tc qdisc del dev eth2 parent 1:10` first, or subtract.

```show
title: Pings leaving r1 during the upload
text: Live. Keep this card active while client runs the upload and the ping; with fq_codel each echo request leaves r1 within a few milliseconds of arriving.
live:
  link: r1:eth2
  filter: icmp
  label: ICMP
  color: "#1c7ed6"
```

```show
title: Task 1, the same upload under fq_codel
text: Simulated, from the output above. Step through what r1's counters recorded.
tables:
  "r1: tc -s qdisc":
    columns: [counter, value]
    rows:
      - [dropped (CoDel), "0"]
      - [drop_overlimit, "0"]
      - [new_flow_count, "0"]
simulate:
  - caption: The upload fills its own flow queue. When it stands above 5 ms for 100 ms, CoDel drops at the head; over 10 seconds it drops 24 packets.
    send:
      - {path: [client, r1], label: upload, color: "#e8590c"}
      - {path: [r1, r2], label: head packet, color: "#c92a2a", drop: CoDel, at: 0.6}
    tables: {"r1: tc -s qdisc": {set: [[dropped (CoDel), "24"]]}}
  - caption: The 10,240-packet limit is never reached, so drop_overlimit stays 0. The big limit only absorbs bursts; CoDel keeps the queue short by time.
    ports: {r1:eth2: {text: "queue ≈ 5 ms", tone: ok}}
  - caption: Each ping arrives as a new sparse flow and is served first. new_flow_count counts those, and the pings come back in 21.2 ms, as if the link were idle.
    send:
      - {path: [client, r1, r2, server], label: ping, color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: reply, color: "#c2255c", at: 2.1}
    tables: {"r1: tc -s qdisc": {set: [[new_flow_count, "18"]]}}
```

```show
title: r1's counters, in tc's own words
text: Step through the tc -s output from Task 1, one counter at a time.
simplifies: The first two lines of tc's output trimmed with "..."; the memory and list-length fields are left out.
scene:
  type: terminal
  host: r1
  prompt: "#"
  from: "tcp-queues-ecn-fq-codel Task 1, tc -s on r1 (README output)"
simulate:
  - caption: r1's queue is fq_codel with the RFC 8290 defaults. CoDel's 5 ms target and 100 ms interval are on the first line.
    run:
      cmd: tc -s qdisc show dev eth2 parent 1:10
      out: |
        qdisc fq_codel 20: parent 1:10 limit 10240p flows 1024 quantum 1514 target 5ms interval 100ms ...
         Sent 12458933 bytes 8258 pkt (dropped 24, overlimits 0 requeues 0)
          maxpacket 1514 drop_overlimit 0 new_flow_count 18 ecn_mark 0
      hl: {"target 5ms interval 100ms": info}
  - caption: CoDel dropped 24 packets on purpose, to keep the upload's queue near 5 ms. None was dropped for lack of space.
    run: {hl: {"dropped 24": warn, "drop_overlimit 0": ok}}
  - caption: Each ping came as a new sparse flow and was served first, 18 times in all. No packet was ECN-marked, because client never asked for ECN.
    run: {hl: {"new_flow_count 18": ok, "ecn_mark 0": muted}}
```

```quiz
question: "fq_codel's limit is 10,240 packets, ten times the FIFO that caused bufferbloat. Why doesn't the ping suffer?"
choices:
  - text: "CoDel drops by waiting time, keeping each queue near 5 ms, and the ping gets its own queue served first"
    correct: true
    why: "The limit only matters for bursts; `drop_overlimit 0` shows it was never reached. Time-based drops and flow isolation keep latency low."
  - text: "fq_codel gives the upload less bandwidth"
    why: "The upload still ran at 9.65 Mbit/s; the ping simply doesn't wait behind it."
  - text: "The ping is sent on a different link"
    why: "Every packet leaves through r1's eth2; fq_codel decides the order."
```

```quiz
question: "`tc -s` shows `dropped 24` and `drop_overlimit 0`. What do those mean together?"
choices:
  - text: "CoDel deliberately dropped 24 packets to signal the upload, and none were dropped for lack of space"
    correct: true
    why: "Drops by choice, early and from the head, are AQM at work; overlimit drops would mean the buffer was full."
  - text: "24 packets were lost on the WAN and none at r1"
    why: "Both counters belong to r1's queue; the WAN in this lab loses nothing."
  - text: "The buffer filled 24 times"
    why: "That would show in drop_overlimit, which is 0."
```

```quiz
question: "Why does CoDel drop from the head of the queue rather than the tail?"
choices:
  - text: "So the sender learns of the loss as soon as possible, without waiting for the whole queue to drain first"
    correct: true
    why: "A tail drop is noticed only after everything ahead of it is delivered; a head drop creates a gap right away."
  - text: "Because the head packet is always the largest"
    why: "Packet size has nothing to do with it; the position decides how soon the sender notices."
  - text: "Because head packets are older and probably duplicates"
    why: "They are not duplicates; dropping one is a congestion signal, not a cleanup."
```

## Summary

- Active queue management tells senders to slow down before the buffer is full, instead of waiting
  for it to overflow.
- CoDel judges a queue by how long packets wait in it, because the delay behind a packet count
  depends on the link speed. The same settings therefore suit slow and fast links.
- CoDel acts when even the shortest wait stays above 5 ms for a whole 100 ms. It then drops one
  packet from the head of the queue, and drops again sooner each time while the queue persists.
- Flow queuing gives each flow its own queue and serves the queues in turn. Flows that send little
  are served first, so a ping doesn't wait behind an upload.
- You replaced r1's queue with fq_codel. The ping stayed near 21 ms during an upload that still ran
  at 9.65 Mbit/s.
- The 24 drops were all CoDel's choice; the 10,240-packet limit was never reached. Each drop cost
  the upload one retransmission.
- With two uploads at once, fq_codel split the link evenly, while the plain FIFO split it however
  the losses happened to fall.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Active Queue Management (AQM) | Signaling senders to slow down before the buffer is full | CoDel: managing queues by sojourn time (RFC 8289) |
| Sojourn time | How long a packet actually waited in the queue | CoDel: managing queues by sojourn time (RFC 8289) |
| Target | The standing queueing delay CoDel accepts, 5 ms | CoDel: managing queues by sojourn time (RFC 8289) |
| Interval | How long the shortest wait must stay above the target before CoDel acts, 100 ms | CoDel: managing queues by sojourn time (RFC 8289) |
| Dropping state | CoDel's state while a standing queue persists: it drops from the head, sooner each time | CoDel: managing queues by sojourn time (RFC 8289) |
| Flow queuing | Giving each flow its own queue and serving the queues in turn | Flow queuing: FQ-CoDel (RFC 8290) |
| Deficit Round Robin (DRR) | Serving the queues in turns of one quantum each, 1,514 bytes here | Flow queuing: FQ-CoDel (RFC 8290) |
| Sparse flow | A flow that sends less than one quantum per turn, and is served ahead of bulk flows | Flow queuing: FQ-CoDel (RFC 8290) |

## Verify

```console
labctl check tcp-queues-ecn-fq-codel
```

## Security lens

- Flow queuing shares the link per *flow*. A host that opens hundreds of flows (or fakes their ports)
  gets hundreds of shares.
- Notice it: `new_flow_count` climbing fast in `tc -s qdisc`, or one host with many connections in a
  capture.
- Stop it: `cake`, a newer Linux queue, can share fairly per host first and per flow second
  (`dual-srchost`, `dual-dsthost`).

## Further consideration

1. CoDel drops a packet to tell a sender to slow down. What does that cost the flow that loses it,
   and is there a way to send the same message without losing anything? (The next lab.)
2. Why does AQM belong on the router in front of the slowest link, and what happens if it's
   configured one hop too far away?

## Reference

- [RFC 8289](https://www.rfc-editor.org/rfc/rfc8289.html): CoDel, target 5 ms and interval 100 ms (§4); by K. Nichols, V. Jacobson, A. McGregor and J. Iyengar, January 2018; §1 the design goals, §4.2 and §4.3 the reasons for 100 ms and 5 ms
- [RFC 8289 §5](https://www.rfc-editor.org/rfc/rfc8289.html#section-5): CoDel's dequeue logic and control law
- [RFC 8290](https://www.rfc-editor.org/rfc/rfc8290.html): FQ-CoDel, the flow queuing scheduler (§4) and its defaults (§5); §1 its origins in the bufferbloat effort and the Linux kernel; January 2018
- [RFC 8290 §4.1–4.2](https://www.rfc-editor.org/rfc/rfc8290.html#section-4.1): FQ-CoDel enqueue (drop from the fattest queue when full) and dequeue (new and old lists)
- [RFC 7567](https://www.rfc-editor.org/rfc/rfc7567.html): IETF recommendations for active queue management (BCP 197); [§1.2](https://www.rfc-editor.org/rfc/rfc7567.html#section-1.2) replaces the earlier RED recommendation with a call for AQMs that need no tuning
- Floyd and Jacobson, "Random Early Detection Gateways for Congestion Avoidance", IEEE/ACM Transactions on Networking, 1993: RED
- [RFC 2309 §3](https://www.rfc-editor.org/rfc/rfc2309.html): RED as described in 1998 (average queue size, minimum and maximum thresholds) and its recommendation as the default
- [Cisco IOS XE QoS command reference, fair-queue (class-default)](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-d1.html): dynamic queues, usable with `queue-limit` or `random-detect` (vendor tab)
- [RFC 8290 §5.3](https://www.rfc-editor.org/rfc/rfc8290.html#section-5.3): hash collision probabilities and set-associative hashing
- [tc-fq_codel(8)](https://man7.org/linux/man-pages/man8/tc-fq_codel.8.html): parameters, defaults and statistics
- [Linux `sch_fq_codel.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/sched/sch_fq_codel.c?h=v6.8): defaults `limit` 10,240, `flows` 1,024, `memory_limit` 32 MB, `drop_batch_size` 64; `fq_codel_drop()`
- [tc-cake(8)](https://man7.org/linux/man-pages/man8/tc-cake.8.html): set-associative hashing and per-host fairness
- [Linux kernel ip-sysctl, `tcp_ecn`](https://docs.kernel.org/networking/ip-sysctl.html): 2 = accept ECN when requested, don't request it (the default)
- Ubuntu `procps` package, `/etc/sysctl.d/10-bufferbloat.conf`: `net.core.default_qdisc = fq_codel`, its comment calling `pfifo_fast` the default it improves on; read in the lab VM (Ubuntu, kernel 6.8)
- Live output from this lab: five Task 1 runs (`dropped` 24 to 29, each equal to `Retr`), the one- and two-upload comparison under `pfifo` and `fq_codel`, and the counters kept across `tc qdisc replace`
- J. Nagle, ["On Packet Switches With Infinite Storage" (RFC 970)](https://www.rfc-editor.org/rfc/rfc970.html), December 1985: one queue per source host, served in turn
