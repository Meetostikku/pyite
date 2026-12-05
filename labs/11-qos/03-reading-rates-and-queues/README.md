# Rates and queues: buckets, schedulers and AQM

`qos-reading-diffserv-classes` explained the label. This lesson is about what a router does with
it: how it **measures** a rate, how it **limits** traffic to one, how it **shares** a busy link
between queues and how it keeps those queues **short**. There are no commands here; the labs
`qos-policing-shaping` and `qos-queuing-aqm` put each piece on a real link.

## Rates: bits, bytes and bursts

Two small traps first:

- Link rates are in **bits** per second, and buffers and bursts are usually in **bytes**. 1 Mbit/s
  is 125,000 bytes per second.
- A link never sends "at 3 Mbit/s". It sends each packet at its full line rate, then is idle. A
  rate is only ever an **average over some time**, and the question is always: over how long?

That's why every rate limit has two numbers: a rate, and a **burst** saying how far ahead of the
average traffic may get.

## The token bucket

The token bucket is how nearly every device measures a rate.

```mermaid
sequenceDiagram
  participant T as Rate r
  participant K as Bucket (holds b)
  participant P as Packet of n bytes
  T->>K: add tokens at rate r (extra spill away)
  P->>K: ask for n tokens
  alt at least n tokens
    K-->>P: conforms, takes n tokens
  else fewer than n tokens
    K-->>P: exceeds, nothing taken
  end
```

1. Tokens drip into a bucket at rate *r*, for example 1 Mbit/s, so 125,000 bytes' worth a second.
2. The bucket holds at most *b* bytes of tokens; extra tokens spill away.
3. A packet of *n* bytes **conforms** if there are at least *n* tokens. It takes them.
4. If there aren't enough, the packet **exceeds**, and the device decides what to do with it.

The guarantee: over any period *T*, conforming traffic is at most **r × T + b**. A worked example
with *r* = 1 Mbit/s and *b* = 25,000 bytes:

| Period | Most that conforms | As an average |
|---|---|---|
| 10 ms | 1,250 + 25,000 = 26,250 bytes | 21 Mbit/s |
| 100 ms | 12,500 + 25,000 = 37,500 bytes | 3 Mbit/s |
| 1 s | 125,000 + 25,000 = 150,000 bytes | 1.2 Mbit/s |
| 10 s | 1,250,000 + 25,000 = 1,275,000 bytes | 1.02 Mbit/s |

Over short periods the burst dominates; over long ones the rate does. The burst must be at least
one full-size packet, or a large packet can never conform at all.

### Meters and colours

A **meter** uses buckets to give each packet a colour:

| Meter | Buckets | Colours |
|---|---|---|
| single rate, two colour | one: Committed Information Rate (CIR) and Committed Burst Size (CBS) | green, red |
| single rate, three colour (srTCM, Request for Comments (RFC) 2697) | CIR with CBS, plus an Excess Burst Size (EBS) bucket that catches unused tokens | green, yellow, red |
| two rate, three colour (trTCM, RFC 2698) | CIR with CBS, and a Peak Information Rate (PIR) with its own peak burst | green up to CIR, yellow up to PIR, red above |

What happens to each colour is policy: usually green is sent, yellow is sent remarked to a higher
drop precedence (`AF41` to `AF42`), and red is dropped.

## Policers and shapers

The same bucket gives two very different tools:

```mermaid
flowchart LR
  subgraph P["policer"]
    A1["packet"] --> M1{"tokens?"}
    M1 -- yes --> S1["send now"]
    M1 -- no --> D1["drop or remark"]
  end
  subgraph S["shaper"]
    A2["packet"] --> Q2["queue"] --> M2{"tokens?"}
    M2 -- yes --> S2["send"]
    M2 -- no --> W2["wait for tokens"]
  end
```

| | Policer | Shaper |
|---|---|---|
| excess traffic | dropped or remarked at once | held in a queue until tokens arrive |
| adds delay | no | yes, the queue |
| needs a buffer | no | yes |
| usual place | where traffic **enters**: a provider policing a customer to the contract | where traffic **leaves**: a customer smoothing to the contract before the provider polices it |

**TCP and policers.** A policer drops bursts of packets at once, with no warning. The Transmission Control Protocol (TCP) reads loss as
congestion and cuts its window, with CUBIC to 0.7 of what it was (RFC 9438 §4.6). Then it grows
back, overshoots the bucket, loses a burst, and cuts again: the familiar saw-tooth, and throughput
well below the policed rate if the burst is too small. A shaper delays instead of dropping, so TCP
sees a rising round-trip time and settles smoothly near the rate. A policer's burst should cover at
least a round trip's worth of traffic at the rate; one vendor rule of thumb is rate × 1.5 × the typical
round-trip time.

## Schedulers: who goes next

When a port has several queues and the link is busy, a **scheduler** chooses which queue sends the
next packet. When the link isn't busy, nothing waits and the scheduler doesn't matter.

| Scheduler | How it chooses | Good at | Risk |
|---|---|---|---|
| First-In, First-Out (FIFO) | one queue, in order | simple | a bulk flow delays everyone |
| Strict Priority (SP) | always the highest non-empty queue | lowest possible delay for that queue | starves the others if it never empties |
| Weighted Round Robin (WRR) | *w* packets from each queue in turn | simple shares | counts packets, so big packets get more |
| Deficit Round Robin (DRR) | each queue earns a **quantum** of bytes per round | byte-accurate shares, cheaply | a little burstier than WFQ |
| Weighted Fair Queuing (WFQ) | sends the packet that would finish first in an ideal fluid share | the fairest | costly to compute |

**Deficit round robin step by step.** Two queues, quanta 1,500 and 500 bytes, both full of 1,000-byte
packets:

1. Round 1: queue A's deficit becomes 1,500; it sends one packet (500 left). Queue B's becomes 500:
   too little for 1,000, so it sends nothing and keeps the 500.
2. Round 2: A has 2,000, sends two packets (0 left). B has 1,000, sends one (0 left).
3. Over the two rounds A sent 3,000 bytes and B 1,000: the 3 : 1 ratio of the quanta.

Real designs combine them: one **strict-priority** queue for voice, **policed** so it can't starve
the rest (RFC 3246 §2.10 asks for exactly that), and DRR or WFQ shares for the other classes. The
Ethernet standard for the same idea is **Enhanced Transmission Selection** (ETS, Institute of Electrical and Electronics Engineers (IEEE) 802.1Qaz),
which mixes strict bands and bandwidth-share bands.

**Hierarchies.** A Hierarchy Token Bucket (HTB), as Linux calls it, gives each class a guaranteed **rate** and a
**ceiling**: a class may borrow unused bandwidth from its parent up to its ceiling, and lends what
it doesn't use. That's how a 100 Mbit/s port is shaped to a 20 Mbit/s contract and then shared
inside it.

## How big should a buffer be?

A queue absorbs bursts, so the link stays busy while senders react. The classic rule (Villamizar
and Song, 1994) is one **bandwidth-delay product**: rate × round-trip time. At 1 Gbit/s and 100 ms
that's 12.5 megabytes (MB). With many flows sharing a link their bursts average out, and Appenzeller, Keslassy
and McKeown (2004) showed that rate × RTT ÷ √*n* is enough for *n* flows.

Too much buffer is its own failure: **bufferbloat**. A full queue doesn't drop, it just delays: a
1 MB buffer on a 10 Mbit/s uplink holds 800 ms of traffic. One upload fills it, TCP never sees loss
until it's full, and every other packet, including every voice packet, waits behind it.

## Active queue management

Tail drop (drop only when full) keeps queues full. **Active Queue Management** (AQM) drops or marks
early, so TCP slows down while the queue is still short:

| AQM | Watches | Idea |
|---|---|---|
| Random Early Detection (RED, Floyd and Jacobson 1993) | average queue length | between a minimum and a maximum threshold, drop with a rising probability |
| Controlled Delay (CoDel, RFC 8289) | how long each packet waited | if the shortest wait stayed above a **target** (5 ms) for a whole **interval** (100 ms), drop, and drop faster until it falls |
| fq_codel (RFC 8290) | per-flow queues | hashes flows into queues (1,024 by default), serves them DRR-style, runs CoDel in each |
| Proportional Integral controller Enhanced (PIE, RFC 8033) | estimated queue delay | adjusts a drop probability towards a target delay (15 ms in RFC 8033's defaults) |

RED needs tuning to each link, and most links never got it. CoDel's insight is that delay, not
length, is what hurts, and that a good queue drains within a round trip: a queue that never drops
below the target is a standing queue, not a burst.

## Explicit Congestion Notification

Dropping is a crude signal: the packet is lost and must be sent again. **Explicit Congestion
Notification** (ECN, RFC 3168) lets an AQM **mark** a packet instead, in the two low bits of the Differentiated Services (DS)
byte:

| Bits | Meaning |
|---|---|
| `00` | Not ECN-Capable Transport: the sender doesn't understand marks, so drop it |
| `10` | ECT(0): ECN-capable |
| `01` | ECT(1): ECN-capable; now used by L4S |
| `11` | Congestion Experienced: a router marked it |

```mermaid
sequenceDiagram
  participant S as sender
  participant R as router with AQM
  participant D as receiver
  S->>R: data, ECT(0)
  R->>D: data, marked Congestion Experienced
  D->>S: ACK with the ECE flag
  Note over S: cuts its window as if a packet were lost
  S->>D: next data with the CWR flag
```

Both ends agree to use ECN in the TCP handshake. Linux by default accepts ECN when the other side
asks but doesn't ask itself. **Low Latency, Low Loss and Scalable throughput** (L4S, RFC 9330) builds
on ECT(1): senders that react to every mark in proportion get a separate, very shallow queue.

## What goes wrong, and how you'd see it

| Symptom | Likely cause | Seen as |
|---|---|---|
| throughput well under the contracted rate, with a saw-tooth | a policer with too little burst | drops counted on the policer |
| hundreds of milliseconds of delay under load | bufferbloat: a big FIFO | a ping rising during an upload |
| one class gets nothing | a strict-priority queue with no limit | its queue's drop counter climbing |
| shares don't match the design | weights in packets with mixed sizes, or the wrong queue | per-queue byte counters |

## Check your understanding

1. A token bucket has a rate of 2 Mbit/s and a burst of 50,000 bytes. What's the most that can
   conform in 200 ms?

   <details class="deeper"><summary>Answer</summary>

   2 Mbit/s is 250,000 bytes per second, so 50,000 bytes in 200 ms; plus the 50,000-byte burst gives
   100,000 bytes, an average of 4 Mbit/s over that 200 ms.

   </details>

2. A provider polices a customer to 10 Mbit/s and the customer's downloads only reach 6. What
   could the customer change on their side, and why does it help?

   <details class="deeper"><summary>Answer</summary>

   Shape their own outgoing traffic to just under 10 Mbit/s, so it arrives smooth and conforms; TCP
   then sees delay rather than bursts of loss. (Only the provider can change the policer's burst.)

   </details>

3. Three queues use DRR with quanta of 3,000, 1,500 and 1,500 bytes, and all are always full. What
   share of the link does each get?

   <details class="deeper"><summary>Answer</summary>

   50 %, 25 % and 25 %: shares follow the quanta, 3,000 : 1,500 : 1,500.

   </details>

4. Why does CoDel watch how long packets waited rather than how many are queued?

   <details class="deeper"><summary>Answer</summary>

   The same number of packets means different delays on different links and packet sizes; delay is
   what applications feel, and a target in milliseconds works on any link without tuning.

   </details>

5. An uplink is 20 Mbit/s and has a 2 MB FIFO. How much delay can the queue add?

   <details class="deeper"><summary>Answer</summary>

   2 MB is 16 Mbit, which takes 0.8 s to send at 20 Mbit/s.

   </details>

## Where you'll see this

- `qos-policing-shaping`: a policer and a shaper on the same link, and TCP's reaction to each.
- `qos-queuing-aqm`: strict priority with shares, bufferbloat, and fq_codel with ECN.
- `tcp-reading-congestion`: how TCP's congestion control reacts to loss and marks.

## Reference

- [RFC 2697](https://www.rfc-editor.org/rfc/rfc2697) and [RFC 2698](https://www.rfc-editor.org/rfc/rfc2698): single-rate and two-rate three-colour markers
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246): Expedited Forwarding, and policing it (§2.10)
- [RFC 9438](https://www.rfc-editor.org/rfc/rfc9438): CUBIC, the multiplicative decrease (§4.6)
- [RFC 7567](https://www.rfc-editor.org/rfc/rfc7567): the IETF's AQM recommendations
- [RFC 8289](https://www.rfc-editor.org/rfc/rfc8289): CoDel
- [RFC 8290](https://www.rfc-editor.org/rfc/rfc8290): fq_codel
- [RFC 8033](https://www.rfc-editor.org/rfc/rfc8033): PIE
- [RFC 3168](https://www.rfc-editor.org/rfc/rfc3168): ECN
- [RFC 9330](https://www.rfc-editor.org/rfc/rfc9330): the L4S architecture
- M. Shreedhar and G. Varghese, "Efficient Fair Queuing using Deficit Round Robin", SIGCOMM 1995
- S. Floyd and V. Jacobson, "Random Early Detection Gateways for Congestion Avoidance", IEEE/ACM Transactions on Networking, 1993
- G. Appenzeller, I. Keslassy and N. McKeown, "Sizing Router Buffers", SIGCOMM 2004
- IEEE 802.1Q, the Enhanced Transmission Selection clause (formerly 802.1Qaz)
