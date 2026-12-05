# Active queue management: fq_codel

## Scenario

A 30-packet queue brought the ping down to about 48 ms during an upload, but it drops bursts and
needs retuning whenever the link changes. In this lab you replace it with `fq_codel`, Linux's default
queue on most interfaces, which manages the queue by *time* and gives each flow its own line.

## Concepts for this lab

In `tcp-queues-ecn-bufferbloat` you saw that a deep First-In, First-Out (FIFO) queue causes
bufferbloat while a tiny FIFO drops harmless bursts (see `tcp-reading-congestion` for the overview).
`fq_codel` solves both by combining two independent mechanisms.

### CoDel: managing queues by sojourn time (Request for Comments (RFC) 8289)

**Active Queue Management (AQM)** signals Transmission Control Protocol (TCP) senders to slow down
*before* the buffer fills up. Instead of counting packets (whose drain time varies with link speed),
**Controlled Delay (CoDel)** timestamps every packet on enqueue and measures its **sojourn time**
(how long it actually waited) on dequeue:

- **Target (`5 ms`):** the acceptable standing queueing delay.
- **Interval (`100 ms`):** roughly one typical Internet round-trip time (RTT), long enough for a
  sender to react to a drop and for harmless bursts to drain.
- **The rule:** if the *minimum* sojourn time stays above `5 ms` for an entire `100 ms` interval,
  CoDel enters dropping state and drops one packet from the head of the queue (so the sender hears
  about it immediately, not after draining the queue). If the standing queue persists, CoDel drops
  again after `interval / √count` (100 ms, 71 ms, 58 ms, 50 ms…), exiting dropping state as soon as
  sojourn time dips below `5 ms`.

Because CoDel measures **time** instead of packets, its `5 ms` / `100 ms` defaults work unchanged on
a 10 Mbit/s Wide Area Network (WAN) and a 10 Gbit/s data centre link, while a huge `limit` (10,240
packets) remains free to absorb transient bursts.

### Flow Queuing (FQ-CoDel, RFC 8290)

**Flow Queuing** hashes each packet's 5-tuple (protocol, source/destination Internet Protocol (IP)
and ports) into one of **1,024** sub-queues (`flows 1024`), each running its own CoDel instance, and
schedules them with **Deficit Round Robin (DRR)** using a `quantum` of 1,514 bytes per turn.

Crucially, FQ-CoDel maintains two lists: **new (sparse) flows** and **old (bulk) flows**. A flow
that sends less than one `quantum` (such as a ping, a Domain Name System (DNS) query, or a voice
frame) stays in the sparse list and is served **ahead** of bulk uploads — eliminating head-of-line
blocking without manual Quality of Service (QoS) rules.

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

## Before you start

- `tcp-queues-ecn-bufferbloat`: a full queue is delay for everyone.

## Judge the queue by how long packets wait

Back at the supermarket: Flow Queuing adds an express till for shoppers with one item, while CoDel
keeps the main lines short so nobody stands waiting for minutes.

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

**Task 1.** Replace `r1`'s queue with `fq_codel`, then measure the ping during an upload:

```bash on:r1
tc qdisc replace dev eth2 parent 1:10 handle 20: fq_codel
tc qdisc show dev eth2 parent 1:10
```

```bash on:client
iperf3 -c 192.168.2.10 -t 10 -b 20M | grep -E 'sender|receiver' &
sleep 4; ping -c 10 -i 0.3 192.168.2.10 | tail -1; wait
```

```bash on:r1
tc -s qdisc show dev eth2 parent 1:10
```

```vendors
ios-xe:
  cmd: |
    policy-map WAN-OUT
     class class-default
      fair-queue
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-d1.html
```

Cisco's `fair-queue` gives each flow its own queue, the FQ half; the drop decision is a separate
command (`queue-limit` or `random-detect`).

**Predict:** the queue may now hold 10,240 packets, far more than the 1000 that caused the trouble.
What will the ping be during the upload?

### What happened

```text
rtt min/avg/max/mdev = 20.615/21.218/21.897/0.391 ms
[  5]   0.00-10.00  sec  11.5 MBytes  9.65 Mbits/sec   24             sender
qdisc fq_codel 20: parent 1:10 limit 10240p flows 1024 quantum 1514 target 5ms interval 100ms ...
 Sent 12458933 bytes 8258 pkt (dropped 24, overlimits 0 requeues 0)
  maxpacket 1514 drop_overlimit 0 new_flow_count 18 ecn_mark 0
```

Reading every field of `tc -s qdisc show`:

- `limit 10240p flows 1024 quantum 1514 target 5ms interval 100ms`: the RFC 8290 defaults — room for
  10,240 packets in bursts, 1,024 flow buckets, one Ethernet frame per DRR turn, and CoDel's 5 ms /
  100 ms thresholds.
- `dropped 24` vs `drop_overlimit 0`: CoDel intentionally dropped 24 packets to hold the upload's
  standing queue near 5 ms, while **zero** packets were dropped for hitting the 10,240-packet
  buffer limit.
- `new_flow_count 18`: how many times a sparse flow (like each ping) received priority ahead of
  bulk flows — keeping ping RTT at **21.2 ms** (`mdev 0.39 ms`), indistinguishable from an idle
  link, while the upload still ran at `9.65 Mbits/sec`.
- `ecn_mark 0`: no packets were marked instead of dropped because the sender hasn't enabled Explicit
  Congestion Notification (ECN) yet (next lab).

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

- [RFC 8289](https://www.rfc-editor.org/rfc/rfc8289): CoDel, target 5 ms and interval 100 ms (§4)
- [RFC 8290](https://www.rfc-editor.org/rfc/rfc8290): FQ-CoDel, the flow queuing scheduler (§4) and its defaults (§5)
- [RFC 7567](https://www.rfc-editor.org/rfc/rfc7567): IETF recommendations for active queue management (BCP 197)
- [tc-fq_codel(8)](https://man7.org/linux/man-pages/man8/tc-fq_codel.8.html): parameters and statistics
