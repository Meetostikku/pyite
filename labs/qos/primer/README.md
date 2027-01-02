# QoS basics

## Introduction

**The problem.** A video call stutters while someone in the next room uploads holiday photos. Nothing is broken: one
link is simply asked to carry more than it can, and the call's packets wait in line behind the
photos. This module is about deciding who waits and who goes first. This lesson gives you the
ideas first, with no commands. The labs then show each one live.

**What it is.** Quality of Service (QoS) is the name for the tools that decide that order at a busy
link: which packets wait, which go first, and which are dropped when there is no room. It never makes
the link faster. It only spends the capacity there is, according to a policy.

**Where it came from.** The question is old. In December 1985 John Nagle showed that even a router
with endless memory fails when overloaded, because packets wait until they expire: what matters is
the order in which it sends ([RFC 970](https://www.rfc-editor.org/rfc/rfc970.html)). In 1988 David
Clark of the Massachusetts Institute of Technology (MIT) told how voice helped split the Internet's
first protocol into the Internet Protocol (IP), the Transmission Control Protocol (TCP) and the User
Datagram Protocol (UDP). He also sketched a gateway that sends delay-sensitive datagrams first, and
noted that most implementations didn't do it yet ([Clark,
1988](https://www.cs.princeton.edu/courses/archive/spring23/cos461/papers/Clark88.pdf)). The section
"Why the Internet only promises best effort" below tells that story step by step.

Two designs followed. Integrated Services reserved capacity for each call at every router;
Differentiated Services (DiffServ), designed in 1998, writes a class into each packet instead ([RFC
2474 §1](https://www.rfc-editor.org/rfc/rfc2474.html#section-1), [RFC 2475
§1.1](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.1)). The section "Marking: DiffServ and
DSCP" explains why the second one won.

**Where it's used today.** These tools ship in everyday equipment. Web browsers that support Web
Real-Time Communication (WebRTC) calls have default Differentiated Services Code Point (DSCP) marks
for their traffic ([RFC 8837 §1](https://www.rfc-editor.org/rfc/rfc8837.html#section-1)), and RFC
8325 maps such marks onto Wi-Fi's own priority levels ([RFC
8325](https://www.rfc-editor.org/rfc/rfc8325.html)). Queue management is built in too. The fq_codel
queue is in the mainline Linux kernel and on by default in a number of Linux distributions ([RFC
8290 §1](https://www.rfc-editor.org/rfc/rfc8290.html#section-1)). The Data-Over-Cable Service
Interface Specification (DOCSIS) 3.1 requires cable modems to run an active queue management
algorithm, a variant of Proportional Integral controller Enhanced (PIE), on the traffic they send upstream ([RFC 8034
§2](https://www.rfc-editor.org/rfc/rfc8034.html#section-2)).

**Where this lesson fits.** This is the first lesson of the QoS module, and it tells the whole story
once. `qos-reading-diffserv-classes` goes deeper into marks and classes, and `qos-diffserv` puts them
on real packets. `qos-reading-rates-and-queues` covers buckets, schedulers and queue management in
depth, `qos-policing-shaping` and `qos-queuing-aqm` build them, and `qos-troubleshooting` closes the
module.

## Before you start

This lesson assumes you know what an Internet Protocol (IP) packet and its header are, and that a
router forwards packets from one link to another. It also helps to know that the Transmission Control
Protocol (TCP) resends data that gets lost. The rest is explained here.

## Where the trouble starts: a queue at a busy link

A router receives packets on fast links and sends them out of a slower one, say from a 1 gigabit
per second office network onto a 100 megabit per second line to the Internet. While less than
100 megabits per second is headed out, every packet leaves at once. When more arrives than can
leave, the extra waits in a **queue**: a buffer in front of the outgoing link.

A queue is a good thing for short bursts: it smooths them out. But while it's full, every packet
waits its turn. When it overflows, the router has to drop packets. With no other rule, the router
treats every packet alike. First come, first served, and drop whatever arrives when the queue is
full. That's **best effort**, and the Internet runs on it.

It's tempting to think of that queue as a small technical detail. It is not. Picture a router with
endless memory, one that never has to drop anything for lack of room. It still fails when
overloaded: packets wait so long that they expire before they arrive. The question that matters
isn't how much a router can store but **in what order it sends** ([RFC
970](https://www.rfc-editor.org/rfc/rfc970.html)). Every tool in this module is an answer to that
question.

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

```show
title: A queue forms only when more arrives than can leave
text: Step through the edge router's egress queue toward the Internet.
simplifies: One queue, first come first served; rates are rounded and the queue is drawn as a count.
stage:
  nodes:
    phone: {at: [40, 30], kind: host, label: desk phone}
    laptop: {at: [40, 230], kind: host}
    r1: {at: [280, 130], label: edge router}
    net: {at: [540, 130], label: the Internet}
  links: [{phone-r1: 1 Gbit/s}, {laptop-r1: 1 Gbit/s}, {r1-net: 100 Mbit/s}]
tables:
  "r1: egress queue toward the Internet":
    columns: [arriving, leaving, queue]
    rows:
      - [60 Mbit/s, 60 Mbit/s, empty]
simulate:
  - caption: 60 Mbit/s heads out on a 100 Mbit/s line. Every packet leaves at once; there's nothing to wait behind.
    send:
      - {path: [laptop, r1, net], label: upload, color: "#868e96"}
      - {path: [phone, r1, net], label: voice, color: "#2b8a3e", at: 0.3}
  - caption: The upload grows to 300 Mbit/s. Only 100 can leave, so the rest waits in the queue, and the voice packet waits behind it.
    tables: {"r1: egress queue toward the Internet": {set: [[300 Mbit/s, 100 Mbit/s, "growing · 200 ms wait"]]}}
    send:
      - {path: [laptop, r1], label: upload ×3, color: "#868e96"}
      - {path: [phone, r1, net], label: voice (late), color: "#e8590c", at: 0.4}
    ports: {r1:net: {text: queue filling, tone: warn}}
  - caption: The queue is full. Whatever arrives next is dropped, whatever it is, tail drop. A lost voice packet is a gap in a sentence.
    tables: {"r1: egress queue toward the Internet": {set: [[300 Mbit/s, 100 Mbit/s, full]]}}
    send:
      - {path: [phone, r1], label: voice, color: "#c92a2a", drop: queue full}
    ports: {r1:net: {text: tail drop, tone: bad}}
```

```quiz
question: "A link is 10 percent busy and calls on it still sound choppy. Will QoS on that link help?"
choices:
  - text: "Almost certainly not: with no congestion there's no queue for QoS to reorder"
    correct: true
    why: "QoS only acts where packets wait. Look for the busy link elsewhere on the path, or loss with another cause."
  - text: "Yes, priority queuing always lowers delay"
    why: "Priority only helps when there is a queue to jump; on an idle link every packet already goes at once."
  - text: "Yes, marking the calls as voice fixes choppy audio anywhere"
    why: "A mark changes nothing by itself; it only tells a busy router how to treat the packet."
```

### Why the Internet only promises best effort

Best effort wasn't an accident; it was a choice, and a voice call helped force it. In the 1970s the
Internet's designers started with a single protocol, the Transmission Control Protocol (TCP), that
delivered every byte reliably and in order. Then came jobs it didn't fit, among them digitized
speech for teleconferencing.

Speech needs packets to arrive on a steady beat, not perfectly. When a packet
went missing, TCP held back every later packet until the lost one had been sent again, a wait of
many round-trip times that broke up the sound. A missing packet, by contrast, is easy to live with:
the receiver plays a moment of silence and the listener barely notices.

Voice, and a remote debugger that also had no use for reliability, made the designers **split the one
protocol in two**:

- The Internet Protocol (IP) underneath carries **datagrams**, single packets with no promise of
  delivery, order or delay: best effort.
- TCP builds reliability on top for the applications that want it.
- The User Datagram Protocol (UDP) hands the bare datagram to applications, such as voice, that would
  rather lose a packet than wait for it.

A gateway (a router) can then serve both: put the delay-sensitive datagrams at the head of the queue,
and the reliable stream's packets at the back. **That is the idea QoS puts into routers**. The network
still promises nothing per flow (one conversation, such as one call or one upload), but at the busy
link it can decide who goes first. The rest of this lesson is the toolbox for doing it.

```show
title: Why voice made the Internet best effort
text: Step through a voice packet lost on an early, TCP-only path, and then the split into IP, TCP and UDP.
simplifies: One sender, one gateway and one receiver stand for the 1970s Internet; Clark's 1988 paper gives no timings, so none are drawn.
stage:
  nodes:
    tx: {at: [40, 130], kind: host, label: voice sender}
    gw: {at: [300, 130], label: gateway}
    rx: {at: [560, 130], kind: host, label: listener}
  links: [tx-gw, gw-rx]
simulate:
  - caption: One reliable protocol carries everything. A voice packet is lost on the way.
    send:
      - {path: [tx, gw, rx], label: speech 1, color: "#2b8a3e"}
      - {path: [tx, gw], label: speech 2, color: "#c92a2a", drop: lost, at: 0.3}
      - {path: [tx, gw, rx], label: speech 3, color: "#2b8a3e", at: 0.6}
  - caption: Reliable delivery holds speech 3 back until speech 2 is resent, many round-trip times later. The sound breaks up while the listener waits.
    send:
      - {path: [tx, gw, rx], label: speech 2 again, color: "#e8590c"}
    ports: {rx:gw: {text: "holding speech 3", tone: bad}}
  - caption: The fix was to split the protocol. IP carries best-effort datagrams; UDP lets voice skip the resend, and the listener hears a short silence instead of a long gap.
    send:
      - {path: [tx, gw], label: speech 2, color: "#c92a2a", drop: lost}
      - {path: [tx, gw, rx], label: speech 3 (UDP), color: "#2b8a3e", at: 0.4}
    ports: {rx:gw: {text: "gap = short silence", tone: ok}}
  - caption: Clark's 1988 sketch, delay-sensitive datagrams to the head of the gateway's queue, is what QoS priority queues do today.
    ports: {gw:rx: {text: "voice first in the queue", tone: info}}
    send:
      - {path: [tx, gw, rx], label: voice (front of queue), color: "#2b8a3e"}
```

## The toolbox

Every QoS design is built from the same handful of steps, applied in this order as a packet passes
through a router:

1. **Classify**: decide what the packet is, a call, a backup, a web page.
2. **Mark**: write the class into the packet, so routers further on needn't work it out again.
3. **Police** or **shape**: hold a class to an agreed rate.
4. **Queue and schedule**: give each class its own queue and decide which queue sends next.
5. **Drop early**: keep queues short by dropping or marking a few packets before they're full.

Why so many small tools and not one switch marked "quality"? The people who designed this model, in
1998, standardized the per-hop behaviors (how each router treats a marked packet; the next section
explains them) and left the building of services to each network. Their stated reasons: the
behaviors will evolve less rapidly than the mechanisms behind them, and building services from them
was too new to standardize ([RFC 2474 §1](https://www.rfc-editor.org/rfc/rfc2474.html#section-1)).

```mermaid
flowchart TD
  IN["packet arrives"] --> C["classify"]
  C --> M["mark"]
  M --> P["police or shape"]
  P --> Q["queue per class"]
  Q --> S["scheduler picks<br/>the next queue"]
  S --> OUT["packet leaves"]
```

```show
title: One packet through the toolbox
text: Step through a voice packet and an upload packet at the edge router.
simplifies: All five steps are drawn at one router; in a real network classifying and marking happen at the edge, queuing at every busy link.
stage:
  nodes:
    phone: {at: [40, 30], kind: host, label: desk phone}
    laptop: {at: [40, 230], kind: host}
    r1: {at: [280, 130], label: edge router}
    net: {at: [540, 130], label: the Internet}
  links: [{phone-r1: 1 Gbit/s}, {laptop-r1: 1 Gbit/s}, {r1-net: 100 Mbit/s}]
simulate:
  - caption: Classify. r1 recognizes the phone's packet as a call and the laptop's as a photo upload.
    send:
      - {path: [phone, r1], label: call, color: "#2b8a3e"}
      - {path: [laptop, r1], label: upload, color: "#868e96", at: 0.2}
    ports: {r1:phone: {text: class voice, tone: info}, r1:laptop: {text: class default, tone: muted}}
  - caption: Mark. It writes the class into each packet's Internet Protocol (IP) header as a number, its Differentiated Services Code Point (DSCP), so routers further on can read it instead of working it out again.
    ports: {r1:phone: {text: "DSCP 46", tone: info}, r1:laptop: {text: "DSCP 0", tone: muted}}
  - caption: Police or shape, then queue. Voice is held to a small rate and goes into its own queue; the upload goes into the best-effort queue.
    ports: {r1:net: {text: "2 queues", tone: info}}
  - caption: Schedule. The scheduler picks the voice queue first, then the upload, onto the 100 Mbit/s line.
    send:
      - {path: [r1, net], label: call, color: "#2b8a3e"}
      - {path: [r1, net], label: upload, color: "#868e96", at: 0.4}
```

```quiz
question: "Why is classifying done once at the edge and the result written into the packet?"
choices:
  - text: "Looking deep into packets is slow; a mark lets every later router decide from one header field"
    correct: true
    why: "That's the Differentiated Services (DiffServ) idea: classify once, mark, and treat by mark at every hop."
  - text: "Routers in the core can't read IP headers"
    why: "They read IP headers all the time; they just shouldn't repeat deep inspection at every hop."
  - text: "The mark encrypts the class"
    why: "The mark is a plain six-bit number that anyone can read or rewrite."
```

## Marking: DiffServ and DSCP

An earlier plan for quality on the Internet didn't use labels. It was called Integrated Services,
and it worked like booking a table: each call reserved its share of capacity at every router on the
way, and every router kept the booking. That gives a real guarantee, but the list of bookings grows
with every call, and the advice for using it was to stay off the big, fast backbones ([RFC 2208
§2.1](https://www.rfc-editor.org/rfc/rfc2208.html#section-2.1)).

The plan that followed turned the problem around. Classifying a packet by looking deep inside it is
slow work. So it's done once, at the edge, and the result is written into the packet's Internet
Protocol (IP) header. Routers in the middle keep no list at all ([RFC 2475
§1.1](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.1)). The model for this is
**Differentiated Services (DiffServ)**. There are a few classes, every packet carries its class, and
each router treats each class in an agreed way.

The mark is the **Differentiated Services Code Point (DSCP)**. It is the top six bits of the second
byte of the IPv4 header; in IPv6 it sits in the Traffic Class byte. The bottom two bits of the same
byte belong to **Explicit Congestion Notification (ECN)**, which you meet at the end of this lesson.

```figure
type: header
title: The DS byte, the second byte of the IPv4 header
note: "Layout from RFC 2474 §3 and RFC 3168 §5."
width: 8
fields:
  - {name: DSCP, bits: 6, highlight: true, about: "Differentiated Services Code Point: the traffic class"}
  - {name: ECN, bits: 2, about: "Explicit Congestion Notification: a router's way to say the queue is filling"}
```

A DSCP value is just a number from 0 to 63. What it means is a **Per-Hop Behavior (PHB)**: how
each router should treat that packet. Three families of names cover most of the standard values:

- **Expedited Forwarding (EF)** says "send me first, but there's not much of me".
- **Assured Forwarding (AF)** is four classes, each with its own share of the link. Inside each class
  are three levels of **drop precedence**. In `AF1x`, the second digit says which packets to drop
  first if the class's queue fills.
- The **class selectors**, `CS0` to `CS7`, line up with the older three-bit "IP precedence" field
  that DSCP replaced.

Agreement on the names isn't agreement on the treatment. A network may map any value to any behavior
it likes, and a router that meets a value it doesn't know is expected to treat it as best effort and
leave the mark alone ([RFC 2474 §3](https://www.rfc-editor.org/rfc/rfc2474.html#section-3)). So a
mark is a request that means something inside the networks that have agreed on it, and only there.

The values you'll meet most often:

| Name | DSCP | Behavior | Typical traffic |
|---|---|---|---|
| Default | 0 | best effort | almost everything |
| `EF` | 46 | low delay, low loss, small and policed | voice |
| `AF41` | 34 | an assured share, low drop priority | video calls |
| `AF11` to `AF13` | 10, 12, 14 | one share, three drop priorities | bulk data |
| `CS6` | 48 | network control | routing protocols |
| `CS1` | 8 | less than best effort | low-priority bulk data |

```show
title: DSCP and ECN share one byte
text: Step through two packets leaving the edge router and how the next router treats them.
simplifies: The next router is drawn as the Internet node; every router there is assumed to honor the agreed classes.
stage:
  nodes:
    phone: {at: [40, 30], kind: host, label: desk phone}
    laptop: {at: [40, 230], kind: host}
    r1: {at: [280, 130], label: edge router}
    net: {at: [540, 130], label: the Internet}
  links: [{phone-r1: 1 Gbit/s}, {laptop-r1: 1 Gbit/s}, {r1-net: 100 Mbit/s}]
simulate:
  - caption: The phone's packet carries DSCP 46, EF, in the top six bits of the DS byte. The bottom two bits are ECN.
    send:
      - {path: [phone, r1, net], label: voice EF, color: "#2b8a3e", pdu: {proto: IPv4, DSCP: 46 (EF), ECN: "00", DS byte: "0xb8"}}
  - caption: A backup marked CS1, DSCP 8, asks for less than best effort. When the link is busy, it may wait longer than ordinary traffic.
    send:
      - {path: [laptop, r1, net], label: backup CS1, color: "#868e96", pdu: {proto: IPv4, DSCP: 8 (CS1), ECN: "00", DS byte: "0x20"}}
  - caption: Some bulk data is marked AF12, for example a file transfer. It shares AF1's queue with AF11 and AF13. If that queue fills, AF13 is dropped first, then AF12, then AF11.
    send:
      - {path: [laptop, r1, net], label: data AF12, color: "#1c7ed6", pdu: {proto: IPv4, DSCP: 12 (AF12), Class: AF1, Drop prec: medium}}
```

```quiz
question: "What does the second digit in `AF12` tell a router?"
choices:
  - text: "Its drop precedence inside class AF1: medium, dropped after AF13 but before AF11"
    correct: true
    why: "AF has four classes, each with three drop levels; the first digit is the class, the second the drop precedence."
  - text: "It's the second-highest priority queue"
    why: "AF classes are separate shares, not a priority order; the second digit is about dropping."
  - text: "It's DSCP 12 sent twice"
    why: "AF12 does happen to be DSCP 12, but the name encodes class 1, drop precedence 2."
```

```quiz
question: "Which bits of the IPv4 DS byte are the DSCP, and what uses the rest?"
choices:
  - text: "The top six bits are the DSCP; the bottom two are ECN"
    correct: true
    why: "That's why DSCP values run 0 to 63, and why ECN marks can be set without touching the class."
  - text: "All eight bits are DSCP"
    why: "Only six; values above 63 don't exist."
  - text: "The top three bits are DSCP; the rest are unused"
    why: "The top three are the old IP precedence, which the class selectors line up with; DSCP uses six."
```

<details class="deeper"><summary>Going deeper: reading a DSCP value in binary</summary>

The six DSCP bits are not arbitrary: the names encode the bits, so you can decode any value by
hand.

- **Class selectors** use only the top three bits: `CSn` is `n × 8`. `CS6` is `110 000` = 48. Those
  three bits are exactly the old IP precedence field, defined in Request for Comments (RFC) 791. A
  router that only understands precedence still sees `CS6` as precedence 6.
- **Assured Forwarding** `AFxy` is `8x + 2y`: class `x` (1–4) in the top three bits, drop
  precedence `y` (1–3) in the next two, and a final `0`. `AF41` = 32 + 2 = 34 = `100 010`; `AF13` =
  8 + 6 = 14 = `001 110`. The higher `y`, the sooner the packet is dropped within its class.
- **Expedited Forwarding** is 46 = `101 110`. A precedence-only router reads its top three bits as
  precedence 5. The RFC recommends the value without saying why it was picked.

The whole byte (DSCP plus the two ECN bits) is what tools often print as `tos`. A packet marked
`EF` with no ECN shows as `tos 0xb8`: 46 shifted left two bits, `101110 00`. If you see `tos 0xb8`
in a capture, that's voice.

The class table above follows RFC 4594's guidelines. One newer value is worth knowing: **Lower
Effort** (`LE`, DSCP 1, RFC 8622) replaces `CS1` for traffic that should only use capacity nobody
else wants, because some networks treat `CS1` as *better* than default.

</details>

## Trust boundaries: who gets to mark?

If marking a packet `EF` gets it to the front of the queue, any program could mark all its packets
`EF`. So a network decides where marks are believed, the **trust boundary**. Outside it, marks are
ignored or rewritten. Inside, routers act on them without checking.

Why not check everywhere? The standard does not require routers inside the network to check marks
before using them, and it depends on the boundary routers instead. It is frank about the risk this leaves: a false mark
steals capacity meant for others, and enough false marks can shut the real calls out. It therefore
puts the duty on the routers at the edge ([RFC 2474
§7.1](https://www.rfc-editor.org/rfc/rfc2474.html#section-7.1)).

A common design: the access switch trusts the desk phones, which mark their own voice `EF`, and
rewrites everything from a laptop to 0 unless it matches a known application. At the edge with
another network, marks from outside are usually reset to the classes this network sells. That
rewriting is **remarking**.

Think of priority boarding at an airport. The airline decides who boards first, at the gate, using
your ticket. Passengers don't get to write "priority" on their own boarding pass.

```show
title: The trust boundary at the edge router
text: Step through a phone and a laptop both claiming EF.
simplifies: r1 is drawn as the access device that enforces the boundary.
stage:
  nodes:
    phone: {at: [40, 30], kind: host, label: desk phone}
    laptop: {at: [40, 230], kind: host}
    r1: {at: [280, 130], label: edge router}
    net: {at: [540, 130], label: the Internet}
  links: [{phone-r1: 1 Gbit/s}, {laptop-r1: 1 Gbit/s}, {r1-net: 100 Mbit/s}]
start:
  ports: {r1:phone: {text: trusted, tone: ok}, r1:laptop: {text: not trusted, tone: warn}}
simulate:
  - caption: The desk phone marks its voice EF. It's inside the trust boundary, so r1 keeps the mark.
    send:
      - {path: [phone, r1, net], label: voice EF, color: "#2b8a3e", pdu: {proto: IPv4, DSCP: 46 (EF)}}
  - caption: A laptop program marks all its traffic EF, hoping to jump the queue. The laptop is outside the boundary, so r1 remarks the packets to 0.
    send:
      - {path: [laptop, r1], label: "claims EF", color: "#e8590c", pdu: {proto: IPv4, DSCP: 46 (EF)}}
      - {path: [r1, net], label: remarked 0, color: "#868e96", at: 1.2, pdu: {proto: IPv4, DSCP: 0 (default)}, new: [DSCP]}
    ports: {r1:laptop: {text: "EF → 0", tone: warn}}
```

```quiz
question: "A laptop marks all its traffic `EF`. What should the access switch do?"
choices:
  - text: "Remark it to 0, or to whatever class policy gives that application"
    correct: true
    why: "The laptop is outside the trust boundary; believing it would let one machine crowd every call out of the priority queue."
  - text: "Trust it, since EF is a standard value"
    why: "Standard values are exactly what a misbehaving program would copy."
  - text: "Drop all its traffic"
    why: "Remarking fixes the class without punishing the user's legitimate traffic."
```

## Policing and shaping: holding traffic to a rate

A provider sells a customer 20 megabits per second on a 1 gigabit per second port. Something has to
hold the customer to 20. There are two ways to do it, and both measure with a **token bucket**.

A bucket fills with tokens at the agreed rate; each token lets one byte through. A packet that finds
enough tokens takes them and goes. When the line is quiet, tokens pile up, up to the bucket's size,
the **burst**, so a short burst can go at full speed. Example: 10 megabits per second with a 125,000-byte
bucket, a tenth of a second's worth.

The bucket solves a problem that is easy to miss. A link never runs at 20 megabits per second if it
was built for a thousand; it sends a packet at full speed, then rests. So "20 megabits per second"
is always an average, and somebody has to say how far ahead of the average a sender may run. That's
the bucket's size.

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
the limit and loses again, a sawtooth that often averages well below the rate you paid for.

A shaper adds a little delay but delivers a smooth stream at the rate. Providers often police what
comes in; customers shape what they send, so the policer never fires.

This isn't only theory. A study published in 2016 looked at 270 billion packets sent to networks
around the world and found that loss rates were on average six times higher in policed traces, and
that policing affected video playback quality ([An Internet-Wide Analysis of Traffic
Policing](https://research.google/pubs/an-internet-wide-analysis-of-traffic-policing/)).

One likely reason policing survives (the lesson's own reasoning) is that it is cheap: a counter per
customer, where a shaper needs room to store every packet it holds back.

The burst size matters too. A TCP connection sends in bursts, up to a whole **window** of data at a
time (the window is how much it may send before it must wait for acknowledgments). A bucket too
small for those bursts drops packets from every one, and the connection never reaches the rate it's
allowed.

<details class="deeper"><summary>Going deeper: the leaky bucket</summary>

**The leaky bucket.** This meter, related to the token bucket, was described by Jonathan Turner in
1986 ([Leaky bucket](https://en.wikipedia.org/wiki/Leaky_bucket)).

</details>

```show
title: Policer and shaper, same bucket, different answer
text: Step through one TCP upload, second by second, through a 4 Mbit/s policer alone and then with a 3.8 Mbit/s shaper ahead of it.
simplifies: "A run of qos-policing-shaping (Tasks 1 and 3): the policer's bucket holds 4 KB, the shaper's 3 KB (burst 2999b). Rates are iperf3's per-second figures."
scene:
  type: lanes
  lanes: [{pol: policer only}, {shp: shaper first}]
  slots: [{s1: "1 s"}, {s2: "2 s"}, {s3: "3 s"}, {s4: "4 s"}, {s5: "5 s"}, {s6: "6 s"}, {s7: "7 s"}, {s8: "8 s"}]
  from: "qos-policing-shaping Tasks 1 and 3, iperf3 3.17.1 -i 1 on pc, tc -s on r1 and r2"
simulate:
  - caption: "The policer alone. Every burst TCP sends empties the small bucket, and the policer drops the rest at once: 32 packets in the first second."
    pins: {now: s3}
    mark: {pol.s1: {text: "1.05 Mbit/s, 32 resent", tone: bad}, pol.s2: {text: "1.05 Mbit/s, 12 resent", tone: warn}, pol.s3: {text: "1.05 Mbit/s, 14 resent", tone: warn}}
  - caption: TCP backs off at every loss and never climbs far. One second moves nothing at all. Over 8 s the server receives 784 kbit/s of a 4 Mbit/s contract.
    pins: {now: s8}
    mark: {pol.s4: {text: "0.00, 13 resent", tone: bad}, pol.s5: {text: 1.05 Mbit/s, tone: warn}, pol.s6: {text: 1.05 Mbit/s, tone: warn}, pol.s7: {text: 1.05 Mbit/s, tone: warn}, pol.s8: {text: 1.05 Mbit/s, tone: warn}}
  - caption: "Now r1 shapes to 3.8 Mbit/s first. Packets over the rate wait in its queue for tokens instead of being dropped, so they reach the policer already spaced out."
    pins: {now: s4}
    mark: {shp.s1: {text: "4.19 Mbit/s, 4 resent", tone: ok}, shp.s2: {text: "4.19 Mbit/s, 1 resent", tone: ok}, shp.s3: {text: "3.15 Mbit/s, 1 resent", tone: ok}, shp.s4: {text: "4.19 Mbit/s, 1 resent", tone: ok}}
  - caption: "The upload holds near the shaped rate: 3.51 Mbit/s at the server, 10 resent in all. The policer dropped nothing more; the shaper dropped its 10 itself, when its own queue filled. The price is waiting: a ping during the upload averages 69 ms."
    pins: {now: s8}
    mark: {shp.s5: {text: 3.15 Mbit/s, tone: ok}, shp.s6: {text: 4.19 Mbit/s, tone: ok}, shp.s7: {text: "3.15 Mbit/s, 0 resent", tone: ok}, shp.s8: {text: 4.19 Mbit/s, tone: ok}}
```

```quiz
question: "A customer is held to 20 Mbit/s and file transfers average only 12. Policer or shaper, and what would help?"
choices:
  - text: "Most likely a policer; shaping just under 20 Mbit/s before it, or a larger burst, would help"
    correct: true
    why: "Policer drops make TCP halve its rate and climb back, so the average falls short of the limit."
  - text: "A shaper; replacing it with a policer would help"
    why: "A shaper delays instead of dropping, so TCP usually gets close to the rate."
  - text: "Neither; TCP can never reach a configured rate"
    why: "With a shaper or a large enough burst, it gets close."
```

```quiz
question: "What happens to a packet that finds the token bucket empty?"
choices:
  - text: "A policer drops or remarks it; a shaper holds it until tokens arrive"
    correct: true
    why: "Same measurement, different action: that is the whole difference between the two."
  - text: "Both tools drop it"
    why: "A shaper queues it; it drops only when its own queue is full."
  - text: "Both tools delay it"
    why: "A policer never delays anything."
```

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

Using both kinds is a way of matching the tool to the traffic. A call is small and steady, so
letting it go first costs the others almost nothing. A video or a backup will use whatever it is
given, so it needs a share and not a rank. The standard for the voice class insists on the limit: a
priority queue must come with a way to cap the harm it can do to other traffic ([RFC 3246
§2.10](https://www.rfc-editor.org/rfc/rfc3246.html#section-2.10)).

```mermaid
flowchart TD
  V["voice queue<br/>(strict priority, policed)"] --> S{"scheduler"}
  A["video: weight 40"] --> S
  B["business data: weight 30"] --> S
  C["best effort: weight 20"] --> S
  S --> L["outgoing link"]
```

```show
title: Strict priority, weights, and starvation
text: Step through the scheduler choosing the next packet at r1.
simplifies: Two weighted queues are drawn instead of three; the voice policer's limit is a round number.
stage:
  nodes:
    phone: {at: [40, 30], kind: host, label: desk phone}
    laptop: {at: [40, 230], kind: host}
    r1: {at: [280, 130], label: edge router}
    net: {at: [540, 130], label: the Internet}
  links: [{phone-r1: 1 Gbit/s}, {laptop-r1: 1 Gbit/s}, {r1-net: 100 Mbit/s}]
tables:
  "r1: queues toward the Internet":
    columns: [queue, waiting, share]
    rows:
      - [voice (priority), 1 packet, "first, policed to 10%"]
      - [video (weight 40), 3 packets, 40 of what's left]
      - [best effort (weight 20), 5 packets, 20 of what's left]
simulate:
  - caption: A voice packet is waiting, so the scheduler sends it first, whatever else is queued.
    send:
      - {path: [r1, net], label: voice, color: "#2b8a3e"}
  - caption: With voice empty, the weighted queues take turns, video about twice as often as best effort.
    send:
      - {path: [r1, net], label: video, color: "#1c7ed6"}
      - {path: [r1, net], label: video, color: "#1c7ed6", at: 0.3}
      - {path: [r1, net], label: best effort, color: "#868e96", at: 0.6}
  - caption: Without the voice policer, a flood in the priority queue would keep it busy forever and the other queues would never send. That's starvation.
    send:
      - {path: [phone, r1], label: flood, color: "#c92a2a", drop: over the policed rate}
    ports: {r1:phone: {text: policed, tone: warn}}
```

```show
title: Strict priority against weights, interval by interval
text: Step through a real run of qos-queuing-aqm, where 5 Mbit/s of video meets an upload on a 4 Mbit/s line.
simplifies: "Two of the lab's bands; the video's rate is its receiver's steady rate while it runs, about 3 s to 13 s into the upload."
scene:
  type: lanes
  lanes: [{sv: "video, strict"}, {su: "upload, strict"}, {wv: "video, weighted"}, {wu: "upload, weighted"}]
  slots: [{s0: "0–2 s"}, {s2: "2–4 s"}, {s4: "4–6 s"}, {s6: "6–8 s"}, {s8: "8–10 s"}, {s10: "10–12 s"}, {s12: "12–14 s"}, {s14: "14–16 s"}]
  from: "qos-queuing-aqm Tasks 1 and 2, iperf3 -i 2 on pc, iperf3 UDP on cam (server side)"
simulate:
  - caption: Strict priority first. The upload has the 4 Mbit/s line to itself.
    pins: {now: s0}
    mark: {su.s0: {text: 5.24 Mbit/s, tone: ok}, su.s2: {text: 4.72 Mbit/s, tone: ok}}
  - caption: "The video starts at about 3 s, in the higher band. It always goes first, and gets 3.89 Mbit/s of the 4."
    pins: {now: s4}
    mark: {sv.s4: {text: 3.89 Mbit/s, tone: info}, sv.s6: {text: 3.89 Mbit/s, tone: info}, sv.s8: {text: 3.89 Mbit/s, tone: info}, su.s4: {text: 3.67 Mbit/s, tone: warn}}
  - caption: "The upload's band is never served: 0.00 bits/sec for 10 s, and its window falls to one packet (1.41 KBytes). That's starvation."
    pins: {now: s10}
    mark: {su.s6: {text: "0.00", tone: bad}, su.s8: {text: "0.00", tone: bad}, su.s10: {text: "0.00", tone: bad}, su.s12: {text: "0.00", tone: bad}, su.s14: {text: "0.00", tone: bad}, sv.s10: {text: 3.89 Mbit/s, tone: info}}
  - caption: "After Task 2 the bands take turns by weight (ETS). Same test: the video now gets 2.33 Mbit/s, and loses half its packets in its own queue."
    pins: {now: s4}
    mark: {wu.s0: {text: 4.72 Mbit/s, tone: ok}, wu.s2: {text: 4.72 Mbit/s, tone: ok}, wv.s4: {text: 2.33 Mbit/s, tone: info}, wv.s6: {text: 2.33 Mbit/s, tone: info}, wv.s8: {text: 2.33 Mbit/s, tone: info}, wv.s10: {text: 2.33 Mbit/s, tone: info}}
  - caption: The upload keeps moving most of the time. One interval still reads 0, but it recovers within 2 s instead of starving.
    pins: {now: s14}
    mark: {wu.s4: {text: 4.19 Mbit/s, tone: ok}, wu.s6: {text: 2.62 Mbit/s, tone: ok}, wu.s8: {text: "0.00", tone: warn}, wu.s10: {text: 2.62 Mbit/s, tone: ok}, wu.s12: {text: 1.05 Mbit/s, tone: ok}, wu.s14: {text: 1.57 Mbit/s, tone: ok}}
```

```quiz
question: "Why is a strict priority queue always paired with a policer?"
choices:
  - text: "Without a limit, a busy priority class would send all the time and starve every other queue"
    correct: true
    why: "Policing keeps priority traffic to a small share, so everyone else still gets the rest."
  - text: "The policer marks packets so the scheduler can find them"
    why: "The scheduler finds them by queue; the policer limits their rate."
  - text: "Priority queues have no buffer"
    why: "They do; the risk is the rate, not the buffer."
```

## Bufferbloat and dropping early

You might think the fix for drops is a bigger buffer. It isn't. A queue that's always full still drops
packets, and also makes every packet wait for the whole queue. A big enough buffer in front of a
slow connection can add a second or more of delay for everything, calls and games included. That's
**bufferbloat**: excessively large and frequently full buffers ([Bufferbloat: Dark Buffers in the
Internet](https://web.mit.edu/6.033/2015/wwwdocs/papers/gettys.pdf)).

The deeper cause is that TCP keeps sending faster until a packet is lost, and a big buffer delays
that loss, so the queue grows to fill whatever room it has. A full queue dropping whatever arrives
last, **tail drop**, also tends to hit many connections at once, so they all slow down together and
then speed up together ([RFC 7567 §2](https://www.rfc-editor.org/rfc/rfc7567.html#section-2)).

**Active Queue Management (AQM)** drops a few packets **before** the queue is full, telling senders
to slow down while the queue is still short:

- **Random Early Detection (RED)** starts dropping a small, random share of packets once the average
  queue passes a threshold, more as it grows. It works, but its thresholds are hard to set well.
- **Controlled Delay (CoDel)** watches how long packets wait, not how many there are. If the
  shortest wait stays above about 5 milliseconds for 100 milliseconds, it drops one, then drops a
  little faster until the delay comes back down.
- **Flow Queue CoDel (fq_codel)** sorts flows into many small queues, serves them in turn, and runs CoDel on each. A ping
  or a call almost never waits behind a bulk upload.

CoDel was designed to need no tuning, because it measures the thing people feel, the wait. The
fold below tells how the three came about.

<details class="deeper"><summary>Going deeper: where bufferbloat, RED and CoDel came from</summary>

**The name bufferbloat.** Jim Gettys and Kathleen Nichols described the problem under this name in
2011 ([Bufferbloat: Dark Buffers in the
Internet](https://web.mit.edu/6.033/2015/wwwdocs/papers/gettys.pdf)).

**From RED to CoDel.** Sally Floyd and Van Jacobson published RED in 1993. It worked when tuned well,
but the right settings were hard to predict, so few networks switched it on ([RFC 7567
§1.2](https://www.rfc-editor.org/rfc/rfc7567.html#section-1.2)). Jacobson later returned to the
problem with Kathleen Nichols, and they designed CoDel to need no tuning, by measuring the wait ([RFC
8289 §1](https://www.rfc-editor.org/rfc/rfc8289.html#section-1)).

</details>

Better than dropping is **marking**. With ECN, a router that would drop a packet sets a mark in
the two ECN bits instead. The receiver reports the mark to the sender. The sender slows down as if
a packet had been lost, but nothing was lost. This module's labs give a first look at it; the module
on artificial intelligence (AI) cluster networks uses it in earnest.

```show
title: A big buffer, a short buffer, and a mark instead of a drop
text: Step through the queue at r1 under three treatments.
simplifies: Delays are rounded; CoDel's control law is reduced to one drop.
stage:
  nodes:
    phone: {at: [40, 30], kind: host, label: desk phone}
    laptop: {at: [40, 230], kind: host}
    r1: {at: [280, 130], label: edge router}
    net: {at: [540, 130], label: the Internet}
  links: [{phone-r1: 1 Gbit/s}, {laptop-r1: 1 Gbit/s}, {r1-net: 100 Mbit/s}]
tables:
  "r1: queue toward the Internet":
    columns: [treatment, queue delay]
    rows:
      - ["big buffer, tail drop", 1 s]
simulate:
  - caption: A bulk upload fills a deep buffer. The queue only drops when it's full, so every packet, the call's included, waits about a second.
    send:
      - {path: [laptop, r1, net], label: upload, color: "#868e96"}
      - {path: [phone, r1, net], label: voice (1 s late), color: "#e8590c", at: 0.3}
    ports: {r1:net: {text: bufferbloat, tone: bad}}
  - caption: CoDel watches how long packets wait. The shortest wait has stayed above 5 ms for 100 ms, so it drops one upload packet, and the upload slows down while the queue is still short.
    send:
      - {path: [laptop, r1], label: upload, color: "#c92a2a", drop: CoDel early drop}
    tables: {"r1: queue toward the Internet": {set: [["big buffer, tail drop", 1 s], [CoDel, about 5 ms]]}}
  - caption: fq_codel gives the call its own small queue, served in turn, so it no longer waits behind the upload at all.
    send:
      - {path: [phone, r1, net], label: voice, color: "#2b8a3e"}
    tables: {"r1: queue toward the Internet": {set: [[fq_codel, "call: ~0 ms"]]}}
  - caption: With ECN, instead of dropping, r1 sets the Congestion Experienced mark in the two ECN bits. The upload slows down and nothing is lost.
    send:
      - {path: [laptop, r1, net], label: "upload, marked", color: "#f08c00", pdu: {proto: IPv4, DSCP: 0 (default), ECN: 11 (CE)}, new: [ECN]}
```

```quiz
question: "Why doesn't a bigger buffer cure drops at a busy link?"
choices:
  - text: "TCP keeps speeding up until it sees loss, so the queue grows to fill the buffer and every packet waits behind it"
    correct: true
    why: "That's bufferbloat: as much loss as before, plus a long delay for everything."
  - text: "Routers can't hold more than a few packets"
    why: "They can hold megabytes; that is the problem."
  - text: "Bigger buffers are always fine"
    why: "They trade drops for a second or more of delay, which ruins calls and games."
```

```quiz
question: "What does CoDel measure to decide when to drop?"
choices:
  - text: "How long packets wait: if the shortest wait stays above about 5 ms for 100 ms, it drops one"
    correct: true
    why: "Measuring delay instead of queue length works at any link speed."
  - text: "How many packets are in the queue, against a threshold"
    why: "That's RED's approach, whose thresholds are hard to set."
  - text: "Which flow sends the most"
    why: "fq_codel separates flows; CoDel itself looks at waiting time."
```

<details class="deeper"><summary>Going deeper: the two ECN bits and how a sender reacts</summary>

The two bits under the DSCP have four values (RFC 3168 §5). ECT is short for ECN-Capable Transport:

| Bits | Name | Meaning |
|---|---|---|
| `00` | Not-ECT | this sender doesn't understand ECN: drop it, don't mark it |
| `10` | ECT(0) | ECN-capable transport |
| `01` | ECT(1) | ECN-capable transport (RFC 3168 treats it like ECT(0); RFC 9331's Low Latency, Low Loss and Scalable throughput (L4S) scheme now uses it) |
| `11` | Congestion Experienced | a router marked it instead of dropping it |

A router running AQM with ECN on sees a packet it would drop. If the packet is ECT, it sets the bits
to Congestion Experienced and forwards it. The TCP receiver sees the mark and sets the **ECE**
(ECN-Echo) flag in its acknowledgments. The sender reduces its congestion window as if one packet
had been lost. It then sets **CWR** (Congestion Window Reduced) to say it has done so. One round trip later the sender has
slowed, and nothing was retransmitted.

</details>

## Seen in a running lab

`qos-diffserv` builds the busy link from this primer: `r1`'s link to `r2` is held to 4 Mbit/s, and
`r2` adds 10 ms of delay each way. `phone` pings `server` ten times, first on an idle line, then while
`pc` uploads at 10 Mbit/s, more than the line can carry:

```text
phone# ping -c 10 -i 0.3 192.168.2.10 | tail -2
10 packets transmitted, 10 received, 0% packet loss, time 2742ms
rtt min/avg/max/mdev = 21.139/25.197/30.030/3.055 ms

phone# ping -c 10 -i 0.3 192.168.2.10 | tail -2
10 packets transmitted, 10 received, 0% packet loss, time 2717ms
rtt min/avg/max/mdev = 176.087/240.778/308.469/42.798 ms
```

No ping was lost, but each one waited behind the upload's packets in `r1`'s queue. The average went
from 25 ms to 241 ms. It also varied by tens of milliseconds (`mdev`), and that variation is what
breaks a call. The lab then marks the phone's packets EF and gives that class its own queue at
`r1`, which is always served first. Here is the same upload again, with the pings in that queue:

```text
phone# ping -c 10 -i 0.3 192.168.2.10 | tail -2
10 packets transmitted, 10 received, 0% packet loss, time 2731ms
rtt min/avg/max/mdev = 20.666/22.069/23.521/1.026 ms

r1# tc -s class show dev eth2
...
class prio 10:1 parent 10: leaf 101:
 Sent 980 bytes 10 pkt (dropped 0, overlimits 0 requeues 0)
...
class prio 10:2 parent 10: leaf 102:
 Sent 10532605 bytes 7039 pkt (dropped 16, overlimits 0 requeues 0)
...
```

The pings are back to the idle-line delay, and the upload kept going.
The queue counters show why. The ten pings went through band `10:1` and found it empty. The upload's
thousands of packets shared band `10:2` (counted over both runs) and lost 16 when that queue was
full. Nothing made the line faster; only the order in which packets leave changed.

## Summary

- A queue forms only where more traffic arrives than a link can carry, so QoS only matters at a busy
  link. It decides who goes first; it doesn't make the link faster.
- The Internet promises best effort: every packet alike, first come, first served, and dropped when
  the queue is full.
- Traffic is classified once, at the edge, and the class is written into the packet as a DSCP, a number
  from 0 to 63. A mark means something only in networks that have agreed on it.
- A network believes marks only inside its trust boundary. At the boundary, other marks are ignored or
  rewritten.
- A policer and a shaper both measure traffic with a token bucket. The policer drops or remarks the
  excess; the shaper makes it wait.
- Strict priority suits small, steady voice traffic, and it needs a policer so that the other queues
  aren't starved. Weighted queues share what is left.
- A bigger buffer doesn't cure drops. TCP fills it, and then every packet waits: bufferbloat.
- Active queue management drops or marks a few packets early, so senders slow down while the queue is
  still short.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Queue | A buffer in front of the outgoing link where packets wait | Where the trouble starts: a queue at a busy link |
| Best effort | Every packet treated alike, with no promise of delivery, order or delay | Where the trouble starts: a queue at a busy link |
| Quality of Service (QoS) | The tools that treat some traffic better than other traffic at a busy link | Where the trouble starts: a queue at a busy link |
| DSCP | The six-bit class mark in the IP header, 0 to 63 | Marking: DiffServ and DSCP |
| Per-hop behavior (PHB) | How each router should treat a packet with a given mark | Marking: DiffServ and DSCP |
| Trust boundary | The place where a network decides whether to believe marks | Trust boundaries: who gets to mark? |
| Token bucket | A meter that fills at the agreed rate and holds at most the burst | Policing and shaping: holding traffic to a rate |
| Policer | Drops or remarks packets over the rate, and never delays them | Policing and shaping: holding traffic to a rate |
| Shaper | Holds packets over the rate in a queue until tokens arrive | Policing and shaping: holding traffic to a rate |
| Starvation | Other queues never send because the priority queue never empties | Queues and the scheduler |
| Bufferbloat | Long delay caused by large buffers that stay full | Bufferbloat and dropping early |
| Active queue management (AQM) | Dropping or marking a few packets before the queue is full | Bufferbloat and dropping early |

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

- `qos-diffserv`: classifying, DSCP marks and per-hop behaviors, the trust boundary and remarking.
- `qos-policing-shaping`: the token bucket, policer versus shaper, burst sizes and what each does to TCP.
- `qos-queuing-aqm`: strict priority and weighted scheduling, bufferbloat, RED, CoDel and fq_codel,
  and a first look at ECN.
- `qos-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.
- `ai-congestion-ecn`: ECN marking in an AI cluster fabric.

## Reference

- David D. Clark, ["The Design Philosophy of the DARPA Internet Protocols"](https://www.cs.princeton.edu/courses/archive/spring23/cos461/papers/Clark88.pdf), SIGCOMM 1988: TCP and IP were first one protocol; XNET and digitized speech did not fit TCP; reliable delivery as the main source of delay for speech; UDP and the best-effort datagram; delay-sensitive datagrams at the head of the queue (Introduction, Why the Internet only promises best effort)
- [RFC 2474 §4.2.2](https://www.rfc-editor.org/rfc/rfc2474.html#section-4.2.2): class selector codepoints and IP precedence (Going deeper: DSCP in binary)
- [RFC 2597 §6](https://www.rfc-editor.org/rfc/rfc2597.html#section-6): the AF codepoints (Going deeper: DSCP in binary)
- [RFC 3246 §2.7](https://www.rfc-editor.org/rfc/rfc3246.html): EF codepoint `101110` (Going deeper: DSCP in binary)
- [RFC 8622 §6, §10](https://www.rfc-editor.org/rfc/rfc8622.html): LE is DSCP 1; CS1 replaced because RFC 2474 gives CS1 higher priority than default (Going deeper: DSCP in binary)
- [RFC 4594](https://www.rfc-editor.org/rfc/rfc4594.html): the service class guidelines the class table follows (Going deeper: DSCP in binary)
- [RFC 8289](https://www.rfc-editor.org/rfc/rfc8289.html): CoDel, its 5 ms target and 100 ms interval; [RFC 8290](https://www.rfc-editor.org/rfc/rfc8290.html): fq_codel (Bufferbloat and dropping early, Going deeper: where bufferbloat, RED and CoDel came from)
- [RFC 3168 §5, §6.1](https://www.rfc-editor.org/rfc/rfc3168.html): the four ECN codepoints; ECE, CWR and the sender's reaction to CE (Going deeper: ECN)
- [RFC 9331](https://www.rfc-editor.org/rfc/rfc9331.html): L4S's use of ECT(1) (Going deeper: ECN)
- [RFC 970](https://www.rfc-editor.org/rfc/rfc970.html): John Nagle, December 1985: a router with infinite storage still fails under overload (Introduction, Where the trouble starts)
- [RFC 2474 §1](https://www.rfc-editor.org/rfc/rfc2474.html#section-1), [§3](https://www.rfc-editor.org/rfc/rfc2474.html#section-3), [§7.1](https://www.rfc-editor.org/rfc/rfc2474.html#section-7.1): why behaviors and not services; unknown values; the duty of boundary routers (Introduction, The toolbox, Marking, Trust boundaries)
- [RFC 2208 §2.1](https://www.rfc-editor.org/rfc/rfc2208.html#section-2.1) and [RFC 2475 §1.1](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.1): the scaling limit of per-flow reservations, and complexity moved to the edge (Marking); RFC 2475 §1.1 also in the Introduction
- [RFC 3246 §2.10](https://www.rfc-editor.org/rfc/rfc3246.html#section-2.10): a priority queue needs a limit (Queues and the scheduler)
- Wikipedia, ["Leaky bucket"](https://en.wikipedia.org/wiki/Leaky_bucket), citing Jonathan S. Turner, "New directions in communications (or which way to the information age?)", IEEE Communications Magazine 24(10), pp. 8-15, October 1986; the paper itself was not opened, the Wikipedia article and papers citing it give these details (Going deeper: the leaky bucket)
- Tobias Flach and others, ["An Internet-Wide Analysis of Traffic Policing"](https://research.google/pubs/an-internet-wide-analysis-of-traffic-policing/), SIGCOMM 2016: 270 billion packets; loss rates on average 6x higher when a trace is policed; impact on video playback quality (Policing and shaping)
- Jim Gettys and Kathleen Nichols, ["Bufferbloat: Dark Buffers in the Internet"](https://web.mit.edu/6.033/2015/wwwdocs/papers/gettys.pdf), ACM Queue, 2011 (Bufferbloat, Going deeper: where bufferbloat, RED and CoDel came from)
- [RFC 7567 §1.2](https://www.rfc-editor.org/rfc/rfc7567.html#section-1.2): why RED saw limited use; [§2](https://www.rfc-editor.org/rfc/rfc7567.html#section-2): tail drop's global synchronization (Bufferbloat, Going deeper: where bufferbloat, RED and CoDel came from)
- [RFC 8837 §1](https://www.rfc-editor.org/rfc/rfc8837.html#section-1): default DSCP marks for web browsers that support WebRTC (Introduction)
- [RFC 8325](https://www.rfc-editor.org/rfc/rfc8325.html): mapping DSCP to Wi-Fi (IEEE 802.11) priorities (Introduction)
- [RFC 8290 §1](https://www.rfc-editor.org/rfc/rfc8290.html#section-1): fq_codel in the mainline Linux kernel, on by default in a number of Linux distributions (Introduction)
- [RFC 8034 §2](https://www.rfc-editor.org/rfc/rfc8034.html#section-2): DOCSIS 3.1 mandates a PIE variant of AQM in cable modems, for upstream traffic (Introduction)
