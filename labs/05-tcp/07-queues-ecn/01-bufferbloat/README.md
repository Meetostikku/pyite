# Bufferbloat: where delay under load comes from

## Scenario

People in the office say video calls break up "whenever someone uploads anything". The Wide Area
Network (WAN) link is 10 Mbit/s and a ping to `server` takes 20 ms. In this lab you measure the ping
during an upload, find where the extra time goes, and try the obvious fix.

| Node | Role | Address |
|---|---|---|
| `client` | office PC | `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | office router (FRR): shapes the WAN to 10 Mbit/s, with a 1000-packet queue | eth1 `192.168.1.1/24`, eth2 `10.0.1.0/31` |
| `r2` | data centre router (FRR): adds 10 ms each way | eth1 `10.0.1.1/31`, eth2 `192.168.2.1/24` |
| `server` | iperf3 on Transmission Control Protocol (TCP) port 5201 | `192.168.2.10/24` |

## Concepts for this lab

### Where round-trip delay comes from

A packet's round-trip time (RTT) is the sum of four delays: **propagation** (distance — here 10 ms
each way = 20 ms), **serialisation** (clocking bits onto the wire — 1.2 ms for 1,500 bytes at
10 Mbit/s), **processing** (microseconds), and **queueing** (waiting behind other packets in a
router's egress buffer). Only queueing delay changes under load.

### Tail-drop FIFO queues and bufferbloat

Every router interface has a buffer to absorb brief bursts when packets arrive faster than the link
can transmit them. The simplest queue is **First-In, First-Out (FIFO)** with **tail drop**
(`pfifo` in Linux `tc`): packets leave in the exact order they arrived, and new packets are dropped
only when the buffer is 100% full.

**Bufferbloat** (Gettys & Nichols, 2011; Request for Comments (RFC) 7567 §2) happens when a router
combines two things:

1. **An oversized tail-drop buffer** (here 1,000 packets of 1,500 bytes = 1.5 megabytes (MB), which
   takes `1,000 × 12,000 bits / 10 Mbit/s = 1.2 seconds` to drain at 10 Mbit/s).
2. **A loss-based TCP sender** (like CUBIC or Reno), which grows its congestion window until a
   packet drops. Because tail drop only drops when the buffer is completely full, CUBIC fills the
   entire 1,000-packet queue and holds it full as a **standing queue**.

Every other flow sharing that FIFO queue — a ping, a Domain Name System (DNS) query, or a voice/video
packet (which needs under ~150 ms one-way to feel interactive) — enters at the tail and waits behind
hundreds of upload packets.

### Why simply shrinking the FIFO isn't enough

Cutting the FIFO from 1,000 packets to 30 packets caps maximum queueing delay at `30 × 1.2 ms =
36 ms`, restoring interactive latency. However, a fixed packet limit is a blunt instrument: too small
and it drops harmless short bursts (starving throughput), and the "right" packet count changes with
every link speed and RTT. Active Queue Management (next lab) solves both problems at once.

```mermaid
flowchart TD
  U["Upload + ping arrive at r1<br/>(10 Mbit/s WAN)"] --> D["1,000-packet FIFO<br/>(1.5 MB standing queue)"]
  U --> S["30-packet FIFO<br/>(45 KB max queue)"]
  D --> D2["Ping waits at tail:<br/>up to 1.2 s drain delay"]
  S --> S2["Ping waits at tail:<br/>up to 36 ms drain delay<br/>(but drops harmless bursts)"]
```

For the broader overview of delay components, bufferbloat and AQM, see `tcp-reading-congestion`.

## Before you start

- `tcp-congestion-control-aimd`: loss-based senders fill the queue until it overflows.

## A queue is a waiting room

Think of a FIFO queue like a supermarket with one till: the till scans at the same speed regardless
of line length, so the longer the line, the longer *everyone* waits — including the shopper holding
one item.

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

```text
rtt min/avg/max/mdev = 20.158/29.569/51.523/11.260 ms      ← idle
rtt min/avg/max/mdev = 247.240/316.461/385.674/43.811 ms   ← during the upload
```

In `ping`'s summary line, `min/avg/max/mdev` are the shortest, average, longest and standard
deviation of the RTT samples. During the upload, average ping jumped from ~20–30 ms to **316 ms**
(peaking at 386 ms) — well past the ~150 ms one-way threshold where video calls break up. Meanwhile,
`tc -s qdisc show` on `r1` reports `dropped 0`: the 1,000-packet buffer never overflowed during the
10-second run, so CUBIC never saw a drop and kept growing the standing queue. Given a longer upload,
latency would climb all the way to 1.2 seconds. The link wasn't too slow; the queue was too deep.

## The obvious fix: a short queue

**Task 1.** Cut `r1`'s queue to 30 packets, then measure again:

```bash on:r1
tc qdisc replace dev eth2 parent 1:10 handle 10: pfifo limit 30
tc qdisc show dev eth2 parent 1:10
```

```bash on:client
iperf3 -c 192.168.2.10 -t 10 -b 20M | grep -E 'sender|receiver' &
sleep 4; ping -c 10 -i 0.3 192.168.2.10 | tail -1; wait
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet2
     hold-queue 30 out
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/interface/command/ir-cr-book/ir-f1.html
```

**Predict:** 30 packets take 36 ms to drain. What will the ping be now, and what will the upload pay
for it?

### What happened

```text
rtt min/avg/max/mdev = 37.933/47.681/54.332/4.444 ms
[  5]   0.00-10.00  sec  11.8 MBytes  9.86 Mbits/sec   12             sender
```

Average ping fell from 316 ms to **48 ms** (20 ms base RTT + ~28 ms average wait in the 30-packet
queue), with jitter (`mdev`) dropping from 44 ms to 4.4 ms. The upload still filled the 10 Mbit/s
link (`9.86 Mbits/sec`), paying 12 retransmissions (`dropped` rising in `tc -s`) so CUBIC got the
loss signal it needed. Still, a fixed 30-packet FIFO drops harmless bursts and must be retuned for
every link speed; the next lab replaces it with `fq_codel`.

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

1. Home routers often have the bloated queue in the cable or Digital Subscriber Line (DSL) modem, which you can't change. How
   can a router you *do* control move the queue to itself?
2. Why is "add more buffer" the wrong answer to packet loss on a link that's simply full?

## Reference

- [Gettys and Nichols, "Bufferbloat: Dark Buffers in the Internet", ACM Queue 2011](https://queue.acm.org/detail.cfm?id=2071893): the name and the problem
- [RFC 7567 §2](https://www.rfc-editor.org/rfc/rfc7567#section-2): why large queues hurt, and what AQM is for
- [tc-pfifo(8)](https://man7.org/linux/man-pages/man8/tc-pfifo.8.html) and [tc-htb(8)](https://man7.org/linux/man-pages/man8/tc-htb.8.html): the queue and the shaper on `r1`
