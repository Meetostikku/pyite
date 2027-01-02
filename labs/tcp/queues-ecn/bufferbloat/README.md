# Bufferbloat: where delay under load comes from

## Introduction

**The problem.** Routers hold packets in a queue while their outgoing link is busy, and a queue
absorbs brief bursts. But a deep queue in front of a slow link, fed by senders that speed up until
something is lost, stays full. Every packet then waits its turn, a video call's included, and the
round trip grows from milliseconds to a second or more. That is **bufferbloat**, and
`tcp-reading-congestion` introduced it among the sources of delay.

**Where it came from.** **A warning from 1985.** Early packet switches were built with as little storage as possible, because
memory was expensive, so congestion was seen as a matter of running out of buffers. John Nagle asked the
opposite question: what if a switch never ran out? He found that it would still become congested: with
first-in-first-out queuing, at least two switches and a finite packet lifetime, an overloaded network of
such switches drops all packets. He tried it with a machine holding several megabytes of memory, and saw
916 datagrams queued in the switch at peak, with a 9,600 baud line on the far side ([Request for Comments (RFC)
970](https://www.rfc-editor.org/rfc/rfc970.html)).

**Where this lab fits.** This is the first of three labs in the queue series, after the
congestion-control series (`tcp-congestion-control-bbr`). You measure the delay an upload adds and
try the obvious fix, a short queue. Next, `tcp-queues-ecn-fq-codel` manages the queue by time, and
`tcp-queues-ecn-ecn` signals congestion without dropping anything.

## Before you start

- `tcp-congestion-control-aimd`: loss-based senders such as Reno and CUBIC grow their congestion window
  until the router's queue overflows and a packet is lost.

## Scenario

People in the office say video calls break up "whenever someone uploads anything". The Wide Area
Network (WAN) link is 10 Mbit/s and a ping to `server` takes 20 ms. In this lab you measure the ping
during an upload, find where the extra time goes, and try the obvious fix.

| Node | Role | Address |
|---|---|---|
| `client` | office PC | `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | office router (FRR): shapes the WAN to 10 Mbit/s, with a 1000-packet queue | eth1 `192.168.1.1/24`, eth2 `10.0.1.0/31` |
| `r2` | data center router (FRR): adds 10 ms each way | eth1 `10.0.1.1/31`, eth2 `192.168.2.1/24` |
| `server` | iperf3 on Transmission Control Protocol (TCP) port 5201 | `192.168.2.10/24` |

## Concepts for this lab

### Where round-trip delay comes from

A packet's round-trip time (RTT) is the sum of four delays:

| Delay | What it is | In this lab |
|---|---|---|
| **Propagation** | the distance the signal travels | 10 ms each way, 20 ms in all |
| **Serialization** | clocking the bits onto the wire | 1.2 ms for 1,500 bytes at 10 Mbit/s |
| **Processing** | the router looking up where to send it | microseconds |
| **Queueing** | waiting behind other packets in a router's outgoing buffer | 0 when idle |

Only queueing delay changes under load.

```show
title: Adding up one ping's round trip
text: Simulated. Step through a ping across the idle WAN, delay by delay.
tables:
  "the ping's round trip (ms)":
    columns: [delay, ms]
    rows: []
simulate:
  - caption: The echo request leaves client. Clocking 1,500 bytes onto r1's 10 Mbit/s WAN takes 1.2 ms (a ping is smaller and faster still); that is serialization.
    send:
      - {path: [client, r1], label: echo request, color: "#1c7ed6"}
    tables: {"the ping's round trip (ms)": {set: [[serialization, "≤ 1.2"]]}}
  - caption: r2 adds 10 ms on the way out, standing in for distance; that is propagation. Routers spend microseconds looking up routes, processing.
    send:
      - {path: [r1, r2, server], label: echo request, color: "#1c7ed6"}
    tables: {"the ping's round trip (ms)": {set: [[propagation (out), "10"], [processing, "~0.01"]]}}
  - caption: The reply takes another 10 ms of propagation back. With r1's queue empty, queueing adds nothing, so the ping reads about 20 ms.
    send:
      - {path: [server, r2, r1, client], label: echo reply, color: "#c2255c"}
    tables: {"the ping's round trip (ms)": {set: [[propagation (back), "10"], [queueing, "0 (idle)"]]}}
  - caption: Of the four, only queueing changes when the link is busy. The rest of this lab is about that one number.
    ports: {r1:eth2: {text: "queueing = ?", tone: warn}}
```

### Tail-drop FIFO queues and bufferbloat

Packets sometimes arrive faster than a link can send them. Every router interface has a buffer to
absorb these brief bursts. The simplest queue is **First-In, First-Out (FIFO)** with **tail drop**
(`pfifo` in Linux `tc`). Packets leave in the exact order they arrived. A new packet is dropped only
when the buffer is 100% full.

**Bufferbloat** (Gettys and Nichols, 2011; Request for Comments (RFC) 7567 §2) is what happens when
a router combines two things:

1. **An oversized tail-drop buffer.** Here it is 1,000 packets of 1,500 bytes, 1.5 megabytes (MB).
   Draining it at 10 Mbit/s takes `1,000 × 12,000 bits / 10 Mbit/s = 1.2 seconds`.
2. **A loss-based TCP sender**, like CUBIC or Reno. It grows its congestion window until a packet is
   dropped. Tail drop only drops when the buffer is completely full. So CUBIC fills the entire
   1,000-packet queue and keeps it full. That is called a **standing queue**.

```show
title: Tail drop waits until the buffer is full
text: Simulated. Step through CUBIC filling r1's 1,000-packet FIFO.
tables:
  "r1: pfifo limit 1000":
    columns: [packets queued, wait at the tail, drops]
    rows:
      - ["0", "0 ms", "0"]
simulate:
  - caption: client's upload offers more than 10 Mbit/s. The extra joins the tail of r1's queue, and nothing is dropped, because there is room.
    send:
      - {path: [client, r1], label: upload, color: "#e8590c"}
    ports: {r1:eth2: {text: filling, tone: warn}}
    tables: {"r1: pfifo limit 1000": {set: [["200", "240 ms", "0"]]}}
  - caption: CUBIC sees no loss, so it keeps growing its window, and the queue keeps growing with it.
    send:
      - {path: [client, r1], label: more upload, color: "#e8590c"}
    tables: {"r1: pfifo limit 1000": {set: [["600", "720 ms", "0"]]}}
  - caption: Only when all 1,000 places are taken does tail drop discard the next arrival. By then a packet at the tail waits 1.2 seconds.
    send:
      - {path: [client, r1], label: next packet, color: "#c92a2a", drop: buffer full}
    ports: {r1:eth2: {text: "1000/1000", tone: bad}}
    tables: {"r1: pfifo limit 1000": {set: [["1000", "1.2 s", "1"]]}}
  - caption: CUBIC cuts to 70% and grows again. The queue barely drains before it is refilled, a standing queue that every other packet must wait behind.
```

Now think of every other flow sharing that FIFO queue: a ping, a Domain Name System (DNS) query, a
voice or video packet. Each one enters at the tail and waits behind hundreds of upload packets.

The International Telecommunication Union's Telecommunication Standardization Sector (ITU-T)
[G.114](https://www.itu.int/rec/T-REC-G.114) says highly interactive uses, such as voice calls and video conferencing, can be affected by
delays much lower than its 400 ms planning limit.

**Why buffers grew.** Memory got cheap. The designers of Controlled Delay (CoDel), the subject of the
next lab, blame growing memory
density for an exponential rise in buffer sizes, felt most at the consumer edge of the Internet
([RFC 8289 §1](https://www.rfc-editor.org/rfc/rfc8289.html#section-1)). A large buffer looks like a
gift, since fewer packets are dropped. The cost is hidden in the waiting time, and a loss-based
sender finds out only when the last place is taken. Even unlimited storage would not prevent
congestion ([RFC 970](https://www.rfc-editor.org/rfc/rfc970.html); see the Introduction).

<details class="deeper"><summary>Going deeper: reading <code>tc -s qdisc</code>, and turning a backlog into a delay</summary>

`tc -s qdisc show dev eth2 parent 1:10` prints the queue under `r1`'s shaper followed by its
counters:

- `Sent … bytes … pkt`: everything this queue has passed to the shaper since it was created.
- `dropped`: packets discarded, here only by tail drop when all `limit` places were taken.
- `overlimits`: times a packet had to wait because the rate limit said "not yet". It belongs to the
  shaper (`htb`) more than to `pfifo`.
- `backlog …b …p`: what is queued *right now*, in bytes and packets.

The backlog converts straight into delay: bytes × 8 ÷ link rate. Take a backlog of 1,095,000
bytes: 1,095,000 × 8 ÷ 10,000,000 bit/s ≈ 0.88 s. That is the extra time a packet joining the tail
would wait. This one sum is the fastest way to prove a delay complaint is a queue and not distance.

</details>

<details class="deeper"><summary>Going deeper: how much delay is too much</summary>

The International Telecommunication Union's recommendation [G.114](https://www.itu.int/rec/T-REC-G.114) recalls that earlier versions said
that keeping one-way delay below 150 ms meant most applications would not be significantly
affected. It also says 400 ms should not be exceeded for general network planning, and that highly
interactive tasks can be affected by much lower delays.

Engineers measure this as **latency under load**: ping while the link is saturated, or better, time
small request/response exchanges. An idle ping test never shows bufferbloat, so tools were built to
make it visible:

- `flent` ([tests](https://flent.org/tests.html)) runs the Realtime Response Under Load (RRUL) test: four TCP uploads and four downloads
  with ping and User Datagram Protocol (UDP) round-trip measurements at the same time.
- The Internet Engineering Task Force (IETF) draft *Responsiveness under Working Conditions*
  defines a "responsiveness" score in Round Trips Per Minute (RPM), measured with the link loaded.

</details>

### Why simply shrinking the FIFO isn't enough

Cut the FIFO from 1,000 packets to 30 and the worst queueing delay is `30 × 1.2 ms = 36 ms`. That
restores interactive latency. But a fixed packet limit is a blunt instrument, for two reasons:

- **Too small drops harmless bursts.** A short burst that would have drained quickly gets cut, and
  throughput suffers.
- **The right size keeps moving.** The "right" packet count changes with every link speed and RTT.

Active Queue Management (AQM), in the next lab, solves both problems at once.

<details class="deeper"><summary>Going deeper: the queues inside the sending host</summary>

The router is not the only place a queue can hide. On the sending Linux host, a packet passes
through the socket's send buffer, the interface's queueing discipline (qdisc) and the network card's
transmit ring before it reaches the wire. Each can hold a standing queue, and two kernel features
keep them short:

- **TCP Small Queues** caps how many bytes one socket may have in the qdisc and driver at once
  (about a millisecond's worth at the flow's pacing rate, and never more than
  `net.ipv4.tcp_limit_output_bytes`, 1 MB by default, when the socket isn't paced). The rest
  stays in the socket, where newer data can still be merged or reprioritized
  ([ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html)).
- **Byte Queue Limits (BQL)** sizes the driver's transmit ring in bytes, adjusting it so the card
  never runs dry but holds no more than it needs. `/sys/class/net/<dev>/queues/tx-0/byte_queue_limits/`
  shows the current limit.

With both in place, the queue that matters is the qdisc, which is where `fq_codel` (next lab) sits.
The kernel's own default qdisc (`net.core.default_qdisc`) is `pfifo_fast`, but systemd's shipped
sysctl settings switch it to `fq_codel`, so a system that ships those settings runs `fq_codel` ([50-default.conf](https://github.com/systemd/systemd/blob/main/sysctl.d/50-default.conf)).

</details>

```mermaid
flowchart TD
  U["Upload + ping arrive at r1<br/>(10 Mbit/s WAN)"] --> D["1,000-packet FIFO<br/>(1.5 MB standing queue)"]
  U --> S["30-packet FIFO<br/>(45 KB max queue)"]
  D --> D2["Ping waits at tail:<br/>up to 1.2 s drain delay"]
  S --> S2["Ping waits at tail:<br/>up to 36 ms drain delay<br/>(but drops harmless bursts)"]
```

```show
title: A short FIFO drops a harmless burst
text: Simulated. Step through a 30-packet queue meeting a brief burst from an idle sender.
tables:
  "r1: pfifo limit 30":
    columns: [moment, queued, dropped]
    rows:
      - [idle, "0", "0"]
simulate:
  - caption: The link is idle. client sends a burst of 40 back-to-back packets, say a web page at the start of a connection.
    send:
      - {path: [client, r1], label: "burst of 40", color: "#e8590c"}
  - caption: Only 30 fit. The last 10 are dropped, although the queue would have drained in under 50 ms and harmed nobody.
    send:
      - {path: [client, r1], label: last 10, color: "#c92a2a", drop: queue full (30)}
    ports: {r1:eth2: {text: "30/30", tone: bad}}
    tables: {"r1: pfifo limit 30": {set: [[burst, "30", "10"]]}}
  - caption: The sender cuts its window and resends, slowing a transfer that caused no lasting queue. And 30 is only right for this speed; at 1 Gbit/s, 30 packets drain in 0.36 ms.
    send:
      - {path: [client, r1, r2, server], label: resends, color: "#c92a2a"}
    ports: {r1:eth2: {text: empty, tone: ok}}
```

For the broader overview of delay components, bufferbloat and AQM, see `tcp-reading-congestion`.

## A queue is a waiting room

Think of a FIFO queue as a supermarket with one till. The till scans at the same speed however long
the line is. So the longer the line, the longer *everyone* waits, including the shopper holding one
item.

```mermaid
flowchart TD
  A["client sends at 20 Mbit/s"] --> Q["r1 queue: up to 1000 packets"]
  Q -->|"10 Mbit/s"| B["r2 and server"]
  P["a ping"] --> Q
```

```show
title: One upload, one long queue
text: "Simulated. Live: run the upload below while the card runs."
live:
  link: r1:eth2
  filter: icmp
start:
  ports:
    r1:eth2: {text: "queue empty", tone: ok}
simulate:
  - caption: The upload arrives at r1 faster than the WAN carries it. The extra waits in the queue.
    send:
      - {path: [client, r1], label: "upload", color: "#e8590c"}
    ports: {r1:eth2: {text: "queue growing", tone: warn}}
  - caption: CUBIC keeps growing its window until something is lost. With room for 1000 packets, that takes a long time.
    send:
      - {path: [client, r1], label: "more upload", color: "#e8590c"}
    ports: {r1:eth2: {text: "queue: hundreds", tone: bad}}
  - caption: A ping arrives. It joins the back of the same queue, behind every upload packet.
    send:
      - {path: [client, r1], label: "ping", color: "#1c7ed6"}
  - caption: Only when the packets ahead of it have left does the ping cross the WAN.
    send:
      - {path: [r1, r2, server], label: "ping, late", color: "#1c7ed6"}
```

**Predict:** an upload offers 20 Mbit/s into the 10 Mbit/s link. What will the ping to `server` be
during the upload: 20 ms, a little more, or much more?

Ping with the link idle, then during an upload (or run **Ping server, link idle** and **Ping server
during an upload** from **Tests**):

```bash on:client
ping -c 5 -i 0.3 192.168.2.10 | tail -1
iperf3 -c 192.168.2.10 -t 10 -b 20M | tail -3 &
sleep 4; ping -c 10 -i 0.3 192.168.2.10 | tail -1; wait
```

```bash on:r1
tc -s qdisc show dev eth2 parent 1:10
```

### What happened

A sample run:

```text
rtt min/avg/max/mdev = 20.172/26.205/46.008/9.925 ms               ← idle
rtt min/avg/max/mdev = 294.444/362.599/431.255/43.397 ms, pipe 2   ← during the upload
```

How to read `ping`'s summary line:

- `min/avg/max/mdev` are the shortest, average and longest RTT samples, and their standard deviation.
- `pipe 2` means two pings were in flight at once, because each took longer than the 0.3 s between
  them.

**The ping.** During the upload, the average ping jumped from ~20–30 ms to **363 ms**, peaking at
431 ms. It was within a millisecond of that in each of our three runs. That is about eighteen times the idle ping.

**The queue.** Meanwhile, `tc -s qdisc show` on `r1` reports `dropped 0`. The 1,000-packet buffer
never overflowed during the 10-second run. So CUBIC never saw a drop, and it kept growing the
standing queue. Given a longer upload, the delay would climb all the way to 1.2 seconds.

The link wasn't too slow; the queue was too deep.

```show
title: The same ping, idle and behind the upload
text: Step through the two ping summaries from the sample run.
simplifies: ping's summary lines only; the ten per-ping lines and iperf3's output are left out.
scene: {type: terminal, host: client, prompt: "#", from: "tcp-queues-ecn-bufferbloat, ping on client (README sample run)"}
simulate:
  - caption: With the link idle, a round trip takes about 20 ms, the WAN's own delay.
    run:
      cmd: ping -c 5 -i 0.3 192.168.2.10 | tail -1
      out: "rtt min/avg/max/mdev = 20.172/26.205/46.008/9.925 ms"
      hl: {"20.172/26.205": ok}
  - caption: During the upload the same ping waits behind it in r1's queue, 363 ms on average. pipe 2 means two pings were in flight at once.
    run:
      cmd: ping -c 10 -i 0.3 192.168.2.10 | tail -1
      out: "rtt min/avg/max/mdev = 294.444/362.599/431.255/43.397 ms, pipe 2"
      hl: {"362.599": bad, "pipe 2": warn}
```

```quiz
question: "During the upload the ping jumped to about 363 ms, yet `tc -s` on r1 showed `dropped 0`. What was happening?"
choices:
  - text: "The 1,000-packet buffer never filled, so CUBIC saw no loss and kept a growing standing queue"
    correct: true
    why: "Tail drop only signals when the buffer is full; until then CUBIC keeps growing its window and every packet waits longer."
  - text: "The WAN became slower during the upload"
    why: "The WAN still carried 10 Mbit/s; the delay was waiting in r1's queue, not a slower link."
  - text: "The ping was dropped and resent"
    why: "Ping doesn't resend, and nothing was dropped; each ping simply waited behind the upload."
```

```quiz
question: "Why is a 1,000-packet buffer on a 10 Mbit/s link a problem but might be fine on a 10 Gbit/s link?"
choices:
  - text: "1,000 packets take 1.2 s to drain at 10 Mbit/s but only 1.2 ms at 10 Gbit/s"
    correct: true
    why: "What matters is how long the queue makes packets wait, and that depends on link speed."
  - text: "Faster links never queue"
    why: "Any link can queue when traffic arrives faster than it sends; the wait is just shorter."
  - text: "10 Gbit/s routers drop packets earlier"
    why: "A tail-drop FIFO drops only when full on any link; the difference is the drain time."
```

## The obvious fix: a short queue

**Predict:** 30 packets take 36 ms to drain. What will the ping be now, and what will the upload pay
for it?

**Task 1.** Cut `r1`'s queue to 30 packets, then measure again:

```bash on:r1
tc qdisc replace dev eth2 parent 1:10 handle 10: pfifo limit 30
tc qdisc show dev eth2 parent 1:10
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet2
     hold-queue 30 out
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/interface/command/ir-cr-book/ir-f1.html
```

```bash on:client
iperf3 -c 192.168.2.10 -t 10 -b 20M | grep -E 'sender|receiver' &
sleep 4; ping -c 10 -i 0.3 192.168.2.10 | tail -1; wait
```

### What happened

```text
rtt min/avg/max/mdev = 37.933/47.681/54.332/4.444 ms
[  5]   0.00-10.00  sec  11.8 MBytes  9.86 Mbits/sec   12             sender
```

The average ping fell from 363 ms to **48 ms**: the 20 ms base RTT plus ~28 ms average wait in the
30-packet queue. Jitter (`mdev`) dropped from 43 ms to 4.4 ms.

The upload still filled the 10 Mbit/s link (`9.86 Mbits/sec`). It paid with 12 retransmissions
(watch `dropped` rise in `tc -s`), and those drops were the loss signal CUBIC needed.

Still, a fixed 30-packet FIFO drops harmless bursts and must be retuned for every link speed. The
next lab replaces it with `fq_codel`.

```show
title: Task 1, a 30-packet queue
text: Simulated, from the output above. Step through the same upload and ping with r1's short queue.
tables:
  "results":
    columns: [measure, 1000 packets, 30 packets]
    rows:
      - [ping avg, "363 ms", "-"]
      - [upload, "~10 Mbit/s", "-"]
      - [retransmissions, "0", "-"]
simulate:
  - caption: The upload fills r1's queue, but now it holds only 30 packets, at most 36 ms of waiting.
    send:
      - {path: [client, r1], label: upload, color: "#e8590c"}
    ports: {r1:eth2: {text: "≤ 30 packets", tone: warn}}
  - caption: The queue overflows quickly, so tail drop discards packets early and CUBIC gets its loss signal; 12 segments are resent.
    send:
      - {path: [client, r1], label: segment, color: "#c92a2a", drop: queue full (30)}
    tables: {"results": {set: [[retransmissions, "0", "12"]]}}
  - caption: A ping waits behind at most 30 packets and comes back in about 48 ms. The upload still fills the link at 9.86 Mbit/s.
    send:
      - {path: [client, r1, r2, server], label: ping, color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: reply, color: "#c2255c", at: 2.1}
    tables: {"results": {set: [[ping avg, "363 ms", "48 ms"], [upload, "~10 Mbit/s", "9.86 Mbit/s"]]}}
```

```quiz
question: "After cutting the queue to 30 packets, the upload still ran at 9.86 Mbit/s. Why didn't the shorter queue slow it down?"
choices:
  - text: "A queue only has to cover bursts; the link stays busy as long as the queue rarely empties, and CUBIC now gets earlier loss signals"
    correct: true
    why: "The deep queue added delay, not throughput. With 30 packets the link is still full and CUBIC backs off before building a huge backlog."
  - text: "The upload switched to a different path"
    why: "There is only one path, through r1's WAN interface."
  - text: "Short queues never drop packets"
    why: "It dropped 12 segments; those losses are exactly what kept CUBIC's window in check."
```

```quiz
question: "Why isn't a fixed 30-packet FIFO the real fix for bufferbloat?"
choices:
  - text: "It drops harmless bursts, and the right size changes with every link speed and RTT"
    correct: true
    why: "A packet count is the wrong unit: 30 packets is 36 ms at 10 Mbit/s and 0.36 ms at 1 Gbit/s. Active queue management judges by time instead."
  - text: "It makes the upload much slower"
    why: "The upload still ran at 9.86 Mbit/s."
  - text: "Pings still take over 300 ms"
    why: "Pings fell to about 48 ms with the short queue."
```

## Summary

- A round trip is the sum of propagation, serialization, processing and queueing delay. Only queueing
  delay changes under load.
- A tail-drop queue drops a packet only when it is completely full. A loss-based sender keeps growing
  until that drop, so it fills the whole queue and keeps it full.
- The harm of a queue is the time it takes to drain. A thousand full-size packets take 1.2 seconds at
  10 Mbit/s.
- You measured a ping of about 20 ms on the idle link and about 363 ms during an upload, with no packet
  dropped. The queue was too deep; the link was not too slow.
- You cut the queue to 30 packets. The ping fell to about 48 ms, the upload still filled the link, and the
  price was 12 retransmissions.
- A fixed short queue is not the real fix. It drops harmless bursts, and the right size changes with the
  link speed and the round trip.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Queueing delay | Time spent waiting behind other packets in a router's outgoing buffer | Where round-trip delay comes from |
| Serialization delay | Time to clock a packet's bits onto the wire | Where round-trip delay comes from |
| FIFO | First-In, First-Out: packets leave in the order they arrived | Tail-drop FIFO queues and bufferbloat |
| Tail drop | Dropping a new packet only when the buffer is completely full | Tail-drop FIFO queues and bufferbloat |
| Standing queue | A queue that a loss-based sender fills and keeps full | Tail-drop FIFO queues and bufferbloat |
| Bufferbloat | The added delay when an oversized tail-drop buffer meets a loss-based sender | Tail-drop FIFO queues and bufferbloat |
| Backlog | What is queued at this moment, in bytes and packets | Tail-drop FIFO queues and bufferbloat |
| Active Queue Management (AQM) | The next lab's answer to both faults of a fixed short queue | Why simply shrinking the FIFO isn't enough |

## Verify

```console
labctl check tcp-queues-ecn-bufferbloat
```

## Security lens

- A big queue lets any one sender, a backup or a single upload, add a second of delay for everyone
  sharing the link. No attack needed, just a busy colleague.
- Notice it: ping while the link is busy, not idle; `tc -s qdisc` on the router shows the `backlog`.
- Stop it: active queue management and per-flow queues (next lab), on the router in front of the
  slow link, which is where the queue builds.

## Further consideration

1. Suppose the bloated queue is in a cable or Digital Subscriber Line (DSL) modem that you can't change. How
   can a router you *do* control move the queue to itself?
2. Why is "add more buffer" the wrong answer to packet loss on a link that's simply full?

## Reference

- [Gettys and Nichols, "Bufferbloat: Dark Buffers in the Internet", ACM Queue 2011](https://queue.acm.org/detail.cfm?id=2071893): the name and the problem
- [RFC 7567 §2](https://www.rfc-editor.org/rfc/rfc7567.html#section-2): why large queues hurt, and what AQM is for
- [ITU-T G.114](https://www.itu.int/rec/T-REC-G.114): one-way transmission time limits for voice
- [tc-pfifo(8)](https://man7.org/linux/man-pages/man8/tc-pfifo.8.html) and [tc-htb(8)](https://man7.org/linux/man-pages/man8/tc-htb.8.html): the queue and the shaper on `r1`
- [tc(8)](https://man7.org/linux/man-pages/man8/tc.8.html): `Sent`, `dropped`, `overlimits`, `backlog`
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_limit_output_bytes`, default 1 MB (1048576, set in tcp_ipv4.c)
- [Linux `tcp_output.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_output.c?h=v6.8): `tcp_small_queue_check()`, the TCP Small Queues limit
- [Linux sysctl/net](https://docs.kernel.org/admin-guide/sysctl/net.html): `default_qdisc`, default `pfifo_fast`
- [systemd `sysctl.d/50-default.conf`](https://github.com/systemd/systemd/blob/main/sysctl.d/50-default.conf): sets `net.core.default_qdisc = fq_codel`
- [Linux `sysfs-class-net-queues` ABI v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/Documentation/ABI/testing/sysfs-class-net-queues?h=v6.8): `byte_queue_limits` under `/sys/class/net/<dev>/queues/tx-<n>/`
- [Flent, the FLExible Network Tester](https://flent.org/): the RRUL test
- [draft-ietf-ippm-responsiveness](https://datatracker.ietf.org/doc/draft-ietf-ippm-responsiveness/): Responsiveness under Working Conditions, round trips per minute
- J. Nagle, ["On Packet Switches With Infinite Storage" (RFC 970)](https://www.rfc-editor.org/rfc/rfc970.html), December 1985: why unlimited buffers don't prevent congestion, and the 916-packet experiment
- [RFC 8289 §1](https://www.rfc-editor.org/rfc/rfc8289.html#section-1): growing memory density and the rise in buffer sizes
