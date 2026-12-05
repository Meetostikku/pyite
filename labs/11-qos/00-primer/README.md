# QoS basics

A video call stutters while someone in the next room uploads holiday photos. Nothing is broken: one
link is simply asked to carry more than it can, and the call's packets wait in line behind the
photos. This module is about deciding who waits and who goes first. This lesson comes first: the
ideas the labs then show you live, with no commands.

## Where the trouble starts: a queue at a busy link

A router receives packets on fast links and sends them out of a slower one, say from a 1 gigabit
per second office network onto a 100 megabit per second line to the Internet. While less than
100 megabits per second is headed out, every packet leaves at once. When more arrives than can
leave, the extra waits in a **queue**, a buffer in front of the outgoing link.

A queue is a good thing for short bursts: it smooths them out. But while it's full, every packet
waits its turn, and when it overflows the router has to drop packets. With no other rule, the router
treats every packet alike: first come, first served, and drop whatever arrives when the queue is
full. That's **best effort**, and the Internet runs on it.

```mermaid
flowchart TD
  A["office network:<br/>1 Gbit/s arriving"] --> Q["queue:<br/>packets wait their turn"]
  Q --> L["Internet line:<br/>100 Mbit/s leaving"]
  Q -.->|"queue full"| D["dropped"]
```

Best effort is fine until the traffic sharing the queue wants different things. A photo upload
doesn't care if a packet waits 200 milliseconds; a voice call does, and a lost voice packet is a
gap in someone's sentence. **Quality of Service (QoS)** is the set of tools that let a network treat
some traffic better than other traffic **at the busy link**. On an idle link there's no queue, so
there's nothing to improve: QoS only matters where congestion happens.

## The toolbox

Every QoS design is built from the same handful of steps, applied in this order as a packet passes
through a router:

1. **Classify**: decide what the packet is, a call, a backup, a web page.
2. **Mark**: write the class into the packet, so routers further on needn't work it out again.
3. **Police** or **shape**: hold a class to an agreed rate.
4. **Queue and schedule**: give each class its own queue and decide which queue sends next.
5. **Drop early**: keep queues short by dropping or marking a few packets before they're full.

```mermaid
flowchart TD
  IN["packet arrives"] --> C["classify"]
  C --> M["mark"]
  M --> P["police or shape"]
  P --> Q["queue per class"]
  Q --> S["scheduler picks<br/>the next queue"]
  S --> OUT["packet leaves"]
```

## Marking: DiffServ and DSCP

Classifying a packet by looking deep inside it is slow work, so it's done once, at the edge, and the
result is written into the packet's Internet Protocol (IP) header. The model for this is **Differentiated Services (DiffServ)**:
a few classes, marked in every packet, and each router treats each class in an agreed way.

The mark is the **Differentiated Services Code Point (DSCP)**: the top six bits of one byte of the
IPv4 header, or of the Traffic Class byte in IPv6. The bottom two bits of the
same byte belong to **Explicit Congestion Notification (ECN)**, met at the end of this lesson.

```figure
type: header
title: The DS byte, the second byte of the IPv4 header (RFC 2474 §3, RFC 3168 §5)
width: 8
fields:
  - {name: DSCP, bits: 6, highlight: true, about: "Differentiated Services Code Point: the traffic class"}
  - {name: ECN, bits: 2, about: "Explicit Congestion Notification: a router's way to say the queue is filling"}
```

A DSCP value is just a number from 0 to 63. What it means is a **Per-Hop Behaviour (PHB)**: how
each router should treat that packet. A few values are agreed everywhere:

| Name | DSCP | Behaviour | Typical traffic |
|---|---|---|---|
| Default | 0 | best effort | almost everything |
| `EF` | 46 | low delay, low loss, small and policed | voice |
| `AF41` | 34 | a guaranteed share, low drop priority | video calls |
| `AF11` to `AF13` | 10, 12, 14 | one share, three drop priorities | business data |
| `CS6` | 48 | network control | routing protocols |
| `CS1` | 8 | less than best effort | backups, updates |

**Expedited Forwarding (EF)** says "send me first, but there's not much of me". **Assured Forwarding
(AF)** is four classes, each with its own share of the link, and three levels of **drop precedence**
inside each class: in `AF1x` the second digit says which packets to drop first if the class's queue
fills. The **class selectors**, `CS0` to `CS7`, line up with the older three-bit "IP precedence" field
that DSCP replaced.

## Trust boundaries: who gets to mark?

If marking a packet `EF` gets it to the front of the queue, any program could mark all its packets
`EF`. So a network decides where marks are believed, the **trust boundary**. Outside it, marks are
ignored or rewritten. Inside, routers act on them without checking.

A common design: the access switch trusts the desk phones, which mark their own voice `EF`, and
rewrites everything from a laptop to 0 unless it matches a known application. At the edge with
another network, marks from outside are usually reset to the classes this network sells. That
rewriting is **remarking**.

Think of priority boarding at an airport. The airline decides who boards first, at the gate, using
your ticket. Passengers don't get to write "priority" on their own boarding pass.

## Policing and shaping: holding traffic to a rate

A provider sells a customer 20 megabits per second on a 1 gigabit per second port. Something has to
hold the customer to 20. There are two ways to do it, and both measure with a **token bucket**.

A bucket fills with tokens at the agreed rate; each token lets one byte through. A packet that finds
enough tokens takes them and goes. When the line is quiet, tokens pile up, up to the bucket's size,
the **burst**, so a short burst can go at full speed. Example: 10 megabits per second with a 125,000-byte
bucket, a tenth of a second's worth.

```mermaid
flowchart TD
  T["tokens added<br/>at the agreed rate"] --> B["bucket:<br/>holds up to the burst size"]
  P["packet arrives"] --> Q{"enough tokens?"}
  B --> Q
  Q -->|yes| G["sent now"]
  Q -->|no, policer| X["dropped or remarked"]
  Q -->|no, shaper| W["waits for tokens"]
```

What happens to a packet that finds the bucket empty is the whole difference:

- A **policer** drops it, or remarks it to a class that's dropped first. It never delays anything.
- A **shaper** holds it in a queue until tokens arrive. It never drops, until its own queue is full.

That difference matters to Transmission Control Protocol (TCP) traffic, which speeds up until it
sees loss. A policer gives TCP sudden losses: the connection halves its rate, speeds up again, hits
the limit and loses again, a sawtooth that often averages well below the rate you paid for. A shaper
adds a little delay but delivers a smooth stream at the rate. Providers often police what comes in;
customers shape what they send, so the policer never fires.

The burst size matters too. A bucket smaller than one round trip's worth of a TCP connection's data
drops packets from every burst, and the connection never reaches the rate it's allowed.

## Queues and the scheduler

Once packets are sorted into classes, each class gets its own queue at the outgoing link, and a
**scheduler** decides which queue sends the next packet. There are two basic kinds, and most
designs use both:

- **Strict priority**: the priority queue always goes first, whenever it has a packet. Perfect for
  voice, whose packets then barely wait. Dangerous for everything else: if the priority queue never
  empties, the other queues never send, which is **starvation**. So the priority class is always
  policed to a small share.
- **Weighted** scheduling: the remaining queues take turns, each sending in proportion to its weight,
  say 40, 30 and 20 percent of what's left. A busy class can use spare capacity, but can't take
  another class's share.

```mermaid
flowchart TD
  V["voice queue<br/>(strict priority, policed)"] --> S{"scheduler"}
  A["video: weight 40"] --> S
  B["business data: weight 30"] --> S
  C["best effort: weight 20"] --> S
  S --> L["outgoing link"]
```

## Bufferbloat and dropping early

You might think the fix for drops is a bigger buffer. It isn't. A queue that's always full drops as
much as a small one, and also makes every packet wait for the whole queue. Several megabytes of
buffer in front of a home connection can add a second of delay for everything, calls and games
included. That's **bufferbloat**.

The deeper cause is that TCP keeps sending faster until a packet is lost, and a big buffer delays
that loss, so the queue grows to fill whatever room it has. A full queue dropping whatever arrives
last, **tail drop**, also tends to hit many connections at once, so they all slow down together and
then speed up together.

**Active Queue Management (AQM)** drops a few packets **before** the queue is full, telling senders
to slow down while the queue is still short:

- **Random Early Detection (RED)** starts dropping a small, random share of packets once the average
  queue passes a threshold, more as it grows. It works, but its thresholds are hard to set well.
- **CoDel** ("controlled delay") watches how long packets wait, not how many there are. If the
  shortest wait stays above about 5 milliseconds for 100 milliseconds, it drops one, then drops a
  little faster until the delay comes back down.
- **fq_codel** gives each flow its own small queue, serves them in turn, and runs CoDel on each. A ping
  or a call no longer waits behind a bulk upload at all.

Better still than dropping is **marking**. With Explicit Congestion Notification, a router that would
drop a packet sets a mark in those two spare bits instead; the receiver reports it to the sender, and
the sender slows down as if a packet had been lost, without losing it. The labs preview it here, and
the module on artificial intelligence (AI) cluster networks uses it in earnest.

## Check your understanding

1. A link is 10 percent busy and calls on it still sound choppy. Will adding QoS on that link help?

   <details class="deeper"><summary>Answer</summary>

   Almost certainly not. With no congestion there's no queue, so there's nothing for QoS to reorder.
   Look for the busy link somewhere else on the path, or for loss that isn't caused by queues.

   </details>

2. A laptop marks all its traffic `EF`. What should the access switch do, and why?

   <details class="deeper"><summary>Answer</summary>

   Remark it to 0, or to whatever class policy gives that application. The laptop is outside the
   trust boundary; believing it would let one machine crowd every call out of the priority queue.

   </details>

3. A customer is held to 20 megabits per second and file transfers average only 12. Which tool is
   holding them, a policer or a shaper, and what would help?

   <details class="deeper"><summary>Answer</summary>

   Most likely a policer: its drops make each TCP connection halve its rate and climb back, so the
   average falls well short. Shaping to just under 20 before the policer, or a larger burst, would help.

   </details>

4. Why is a strict priority queue always paired with a policer?

   <details class="deeper"><summary>Answer</summary>

   Without a limit, a busy priority class would send all the time and starve every other queue.
   Policing it keeps it to a small share, so everyone else still gets the rest.

   </details>

## Where you'll see this

- `qos-diffserv`: classifying, DSCP marks and per-hop behaviours, the trust boundary and remarking.
- `qos-policing-shaping`: the token bucket, policer versus shaper, burst sizes and what each does to TCP.
- `qos-queuing-aqm`: strict priority and weighted scheduling, bufferbloat, RED, CoDel and fq_codel,
  and a first look at ECN.
- `qos-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
- `ai-congestion-ecn`: ECN marking in an AI cluster fabric.
