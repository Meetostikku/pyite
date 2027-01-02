# Classes of service: the DiffServ model

## Introduction

**What it is.** A router with one queue treats every packet the same, which sounds fair until a phone call waits
behind a backup. Quality of Service (QoS) is about treating traffic *differently on purpose*, and
Differentiated Services (DiffServ) is the model this module builds on. This lesson explains
it: the label in the packet, what it means, who writes it and how it survives the journey.
There are no commands here; `qos-diffserv` puts it to work.

**The story so far.** `qos-primer` tells the module's story: why a queue forms at a busy link, why
the Internet promises only best effort, and the toolbox that decides who goes first. This lesson
takes one part of that story, the marks, and tells where they came from.

**Where it came from.** DiffServ replaced an earlier plan. In June 1994 Bob Braden, David
Clark and Scott Shenker laid out the case for Integrated Services, which reserves capacity for each
flow at every router ([RFC 1633 §2](https://www.rfc-editor.org/rfc/rfc1633.html#section-2)). The
section "Two ways to do it" tells why that design didn't scale to the backbone, and why DiffServ
turned the problem round. DiffServ's own standards came later. Kathleen Nichols, Steven Blake, Fred
Baker and David Black wrote the DS field standard, [RFC
2474](https://www.rfc-editor.org/rfc/rfc2474.html). Jozef Babiarz, Kwok Ho Chan and Fred Baker wrote
the service class list in August 2006 ([RFC 4594](https://www.rfc-editor.org/rfc/rfc4594.html)). The
three color marker came from Juha Heinanen of Telia Finland and Roch Guerin of the University of
Pennsylvania ([RFC 2697](https://www.rfc-editor.org/rfc/rfc2697.html)).

**Where this lesson fits.** This is the second lesson of the QoS module, the reading behind
`qos-diffserv`. After it, `qos-reading-rates-and-queues` turns from marks to what routers do with
them: buckets, schedulers and queue management.

## Before you start

This lesson builds on QoS basics, the first lesson of this module: why a queue forms at a busy link,
what strict priority and a policer do, and the idea of a trust boundary. It also assumes you can read
a number in binary and hexadecimal, and that you know what an Internet Protocol (IP) header is.

The sections on Ethernet tags, Multiprotocol Label Switching (MPLS) and tunnels say what each header
is for, but not how those technologies work. You can read them for the class fields alone.

## Why some traffic needs more

Applications want very different things from a network. **Jitter** is the variation in delay from
packet to packet:

| Application | Bandwidth | Delay | Jitter | Loss |
|---|---|---|---|---|
| voice call | small, about 100 kbit/s | under about 150 ms one way | low | very low |
| video call | medium, a few Mbit/s | low | low | low, it adapts its rate |
| web page | bursts | moderate | doesn't matter | recovered by the Transmission Control Protocol (TCP) |
| backup | as much as it can get | doesn't matter | doesn't matter | recovered by TCP |

The 150 ms figure comes from ITU-T G.114, which recalls that earlier editions held that below about
150 ms one way most applications are not significantly affected. It sets 400 ms as the one-way limit
not to exceed in general network planning, and warns that highly interactive tasks can be hurt by
much lower delays ([ITU-T G.114](https://www.itu.int/rec/T-REC-G.114-200305-I/en)).

A congested link can't give everyone everything. It can decide **who waits** and **who is dropped**,
and that's all QoS ever does. It never creates capacity; it only spends it according to a policy.

```show
title: One congested link, four applications
text: Step through what each application feels when the interior router's egress link is full.
simplifies: All four share one first-come queue; numbers are typical, not measured.
stage:
  nodes:
    phone: {at: [40, 30], kind: host}
    laptop: {at: [40, 230], kind: host}
    edge: {at: [240, 130], label: edge router}
    core: {at: [460, 130], label: interior router}
    peer: {at: [680, 130], label: next domain}
  links: [phone-edge, laptop-edge, edge-core, {core-peer: 10 Mbit/s}]
tables:
  "core: egress toward the next domain":
    columns: [traffic, what a full queue does to it]
    rows: []
simulate:
  - caption: A backup and a web page fill the 10 Mbit/s link. TCP retransmits whatever is dropped, so they only slow down.
    send:
      - {path: [laptop, edge, core, peer], label: backup, color: "#868e96"}
      - {path: [laptop, edge, core, peer], label: web page, color: "#1c7ed6", at: 0.3}
    tables: {"core: egress toward the next domain": {set: [[backup, slower], [web page, slower]]}}
  - caption: A voice packet waits behind them. Past about 150 ms one way the delay starts to matter, and a dropped packet is never resent.
    send:
      - {path: [phone, edge, core], label: voice, color: "#e8590c"}
      - {path: [core, peer], label: voice, color: "#c92a2a", at: 1.4, drop: queue full}
    tables: {"core: egress toward the next domain": {set: [[voice, "late or lost: audible"]]}}
  - caption: QoS can't make the link bigger. It can only decide that voice waits less and the backup waits more.
    ports: {core:peer: {text: "who waits?", tone: info}}
```

```quiz
question: "What can QoS do on a congested link?"
choices:
  - text: "Decide who waits and who is dropped; it never creates capacity"
    correct: true
    why: "QoS spends the existing capacity according to a policy."
  - text: "Raise the link's speed for priority traffic"
    why: "The line rate is fixed; priority traffic only gets to go sooner."
  - text: "Prevent all loss"
    why: "If more arrives than can leave, something waits or is dropped; QoS just chooses what."
```

## Two ways to do it

The earlier design was **Integrated Services (IntServ)**, defined in Request for Comments (RFC)
1633. It reserved resources per **flow** (one conversation between two programs, such as one call),
using the Resource Reservation Protocol (RSVP, RFC 2205).

Before a call, the sending side announces its stream along the path. The receiver answers with a
reservation request, which travels back toward the sender router by router, and each router on the
way sets bandwidth aside ([RFC 2205 §1](https://www.rfc-editor.org/rfc/rfc2205.html#section-1)). The
receivers do the asking so that one stream can serve a large and changing audience, each listener
with its own needs.

Its authors argued that a real-time application needs a guarantee, and that a network can't
guarantee what it hasn't reserved. They also took on the easy answers. They doubted that bandwidth
would ever be cheap enough to waste. Simple priority helps only until too many streams carry the top
priority, and then every one of them suffers. A network that reserves can let some streams succeed
while new requests get a "busy signal" ([RFC 1633
§2](https://www.rfc-editor.org/rfc/rfc1633.html#section-2)). The comparison to the telephone network
is this lesson's, not the RFC's.

The price was memory. Until then a router could forget a packet the moment it had sent it. Now it
had to remember every flow, and the authors knew they were changing one of the Internet's basic
rules. They made the memory **soft**: a reservation fades away unless it is refreshed, so a crashed
host or a changed route cleans up after itself ([RFC 2205
§2.3](https://www.rfc-editor.org/rfc/rfc2205.html#section-2.3)).

Soft or not, the memory grows with the number of flows, and a busy core router carries a great many.
The Internet Engineering Task Force's (IETF's) own advice on using RSVP said it wasn't yet suitable
for high-bandwidth backbones, and recommended starting in intranets and limited provider networks
instead ([RFC 2208 §2.1](https://www.rfc-editor.org/rfc/rfc2208.html#section-2.1) and
[§3](https://www.rfc-editor.org/rfc/rfc2208.html#section-3)).

**Differentiated Services** (RFC 2474, RFC 2475) turned it round:

- traffic is sorted into a **handful of classes**, not millions of flows;
- the class is **written into each packet** at the edge of the network, once;
- each router treats a packet according to the class in its header, with no per-flow memory.

The idea is a division of labor. The architecture's authors named scaling as the goal. They got there
by doing the complicated classification and conditioning only at the network boundary, and by
applying behaviors to aggregates (all the packets of a class together), so the core keeps no per-flow
state ([RFC 2475 §1.1](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.1)).

The lesson's own gloss is that the
edge is where there is time for the effort, with slower links and fewer flows, and that the core is
left with one cheap question: which class is this?

They had other wishes too, and each explains something about the result ([RFC 2475
§1.3](https://www.rfc-editor.org/rfc/rfc2475.html#section-1.3)). Existing applications should work
without changes, so the network can do the marking. No application should have to signal every
router, so the mark travels inside the packet. And a network should be able to start small, so a
router that knows nothing of DiffServ still forwards the packet as best effort.

The cost: DiffServ promises a **class** a treatment, not a flow a guarantee. If ten calls are
admitted to a voice class sized for five, all ten suffer. Sizing classes, and admitting only what
fits, is the network designer's job.

That's the busy signal, given away. IntServ could refuse the sixth call; DiffServ on its own can't,
because no router knows how many calls there are. In practice the refusing moves to something that
does know, such as the call server, and the telephony class is meant to be used together with that
kind of admission control ([RFC 4594
§4.1](https://www.rfc-editor.org/rfc/rfc4594.html#section-4.1)).

```show
title: Per-flow reservations against per-class marks
text: Step through IntServ and then DiffServ setting up one call.
simplifies: One call is drawn; the point is how much state each router keeps.
stage:
  nodes:
    phone: {at: [40, 30], kind: host}
    laptop: {at: [40, 230], kind: host}
    edge: {at: [240, 130], label: edge router}
    core: {at: [460, 130], label: interior router}
    peer: {at: [680, 130], label: next domain}
  links: [phone-edge, laptop-edge, edge-core, {core-peer: 10 Mbit/s}]
tables:
  "core: state it keeps":
    columns: [model, state]
    rows: []
simulate:
  - caption: IntServ. Before the call, the phone announces its stream with an RSVP Path message, which travels toward the receiver. Each router notes which way it came.
    send:
      - {path: [phone, edge, core, peer], label: RSVP Path, color: "#7048e8", pdu: {proto: RSVP Path, Flow: phone call, Rate: 100 kbit/s}}
  - caption: The receiver asks for the reservation. Its Resv message travels back hop by hop, and every router on the way sets aside bandwidth for this one flow.
    send:
      - {path: [peer, core, edge, phone], label: RSVP Resv, color: "#7048e8", pdu: {proto: RSVP Resv, Flow: phone call, Rate: 100 kbit/s}}
    tables: {"core: state it keeps": {set: [[IntServ, "1 entry per flow (millions in a core)"]]}}
  - caption: DiffServ. No request. The edge router writes the voice mark, EF (Expedited Forwarding), into the packet once, and the interior router treats it by that mark alone.
    send:
      - {path: [phone, edge, core, peer], label: voice EF, color: "#2b8a3e", pdu: {proto: IPv4, DSCP: 46 (EF)}}
    tables: {"core: state it keeps": {set: [[DiffServ, "a handful of classes, no flows"]]}}
  - caption: The cost. If ten calls are admitted to a voice class sized for five, all ten share the shortfall. DiffServ promises a class a treatment, not a flow a guarantee.
    ports: {core:peer: {text: voice class full, tone: warn}}
```

```quiz
question: "Why did DiffServ replace IntServ in large networks?"
choices:
  - text: "IntServ needs per-flow state in every router, which doesn't scale; DiffServ keeps only a few classes"
    correct: true
    why: "A core router carries millions of flows; reading six bits per packet scales, remembering every flow doesn't."
  - text: "DiffServ guarantees each call its bandwidth"
    why: "It doesn't: it promises a class a treatment, and sizing the class is the designer's job."
  - text: "RSVP was never standardized"
    why: "RSVP is RFC 2205; the problem was scale."
```

## The label: the DS field

The second byte of the IPv4 header, and the Traffic Class byte of IPv6, carries the class. It has
had three lives:

| Era | Definition | Layout |
|---|---|---|
| 1981 | Internet Protocol (IP) Precedence (RFC 791) | 3 bits of priority, 0 to 7, plus delay, throughput and reliability flags |
| 1992 | Type of Service (RFC 1349) | precedence plus a 4-bit type of service |
| 1998 onwards | **DS field** (RFC 2474, RFC 3168) | 6 bits of **Differentiated Services Code Point** (DSCP), 2 bits of **Explicit Congestion Notification** (ECN) |

```figure
type: header
title: The DS field, one byte
note: "Layout from RFC 2474 §3 and RFC 3168 §5."
width: 8
fields:
  - {name: DSCP, bits: 6, highlight: true, about: "Differentiated Services Code Point: the traffic class. Its top three bits line up with the old IP Precedence field (RFC 2474 §4.2.2.2)"}
  - {name: ECN, bits: 2, about: "Explicit Congestion Notification"}
```

Where does that byte sit? In IPv4 it is the second byte of the header, right after the version and
header length. In IPv6 it is the Traffic Class, split across the first two bytes. Either way it is
in the first 32 bits, so a router finds it without parsing anything else:

```figure
type: header
title: "First 32 bits of the IPv4 header of a voice packet marked EF"
note: "Layout from RFC 791, RFC 2474 and RFC 3168."
fields:
  - {name: Version, bits: 4, value: 4}
  - {name: IHL, bits: 4, value: 5, about: "Internet Header Length in 32-bit words: 5 means 20 bytes, no options"}
  - {name: DSCP, bits: 6, value: 46, highlight: true, about: "Expedited Forwarding, binary 101110"}
  - {name: ECN, bits: 2, value: "00", about: "Not ECN-capable"}
  - {name: Total Length, bits: 16, about: "Header plus payload, in bytes"}
```

```figure
type: header
title: "First 32 bits of the IPv6 header: the Traffic Class carries the same DS field"
note: "Layout from RFC 8200 §3 and RFC 2474 §3."
fields:
  - {name: Version, bits: 4, value: 6}
  - {name: Traffic Class, short: "DSCP + ECN", bits: 8, value: "0xb8", highlight: true, about: "Same layout as IPv4: six DSCP bits, then two ECN bits"}
  - {name: Flow Label, bits: 20}
```

The top three bits of the DSCP are the old Precedence field, which is why the class selectors
`CS0` to `CS7` still sort the same way.

The byte has had this many lives because each generation guessed differently about what people would
want from it (the fold "Going deeper: the byte's first lives" below has the details). DiffServ's designers looked at that history
and drew a lesson. A field that names a *service*, such as low delay, freezes today's idea of what
services exist, and it offers few of them. So the new field names nothing. A DSCP is an index into a
table that each network fills in for itself, and a router must look at all six bits together rather
than reading meaning into any one of them ([RFC 2474
§3](https://www.rfc-editor.org/rfc/rfc2474.html#section-3)).

They kept one bridge to the past. Routers that understood precedence were already in service, and
reserving the class selectors let the new scheme run on them from the first day ([RFC 2474
§4.2](https://www.rfc-editor.org/rfc/rfc2474.html#section-4.2)). That is why the top three bits
still carry so much meaning in a field that officially has no internal structure.

<details class="deeper"><summary>Going deeper: the byte's first lives</summary>

**The byte's first lives.** In 1981 the guess was urgency: the eight precedence levels carry names such
as Routine, Priority and Flash, with Network Control at the top ([RFC 791
§3.1](https://www.rfc-editor.org/rfc/rfc791.html#section-3.1)). Next to them sat three requests, for
low delay, high throughput or high reliability. Precedence found some use: vendors later added
queueing services, and Precedence was one of the fields their filters could examine. But early
commercial routers and UNIX forwarding code generally did not act on it ([RFC 2474
§4.2.1](https://www.rfc-editor.org/rfc/rfc2474.html#section-4.2.1)).

</details>

A DSCP is easiest to read in binary, split into three bits and three bits:

- `EF`, Expedited Forwarding (the voice mark), is `101 110`. The first three bits, `101`, are the
  class-selector part (5); the last three refine it.
- `AF41` (Assured Forwarding class 4, low drop precedence, explained below) is `100 010`. `AF42` is
  `100 100` and `AF43` is `100 110`. The class number sits in the first three bits, and the drop
  precedence in the next two.
- A class selector always ends in `000`: `CS6` is `110 000`.

<details class="deeper"><summary>Going deeper: the 64 codepoints, unknown marks and the two ECN bits</summary>

The 64 values are split into three pools by their last bits (RFC 2474 §6):

- **Pool 1**, the 32 values ending in `0`, is for standard assignments: all the class selectors, `AF`
  and `EF` live there.
- **Pool 2**, the 16 ending in `11`, is for experiments and local use, so a network may give them any
  meaning it likes.
- **Pool 3**, the 16 ending in `01`, started as local use too but may be taken for standards; Lower
  Effort (`LE`, `000001`) was the first.

RFC 8622 §12 explains the choice. Some networks clear only the top three bits of a mark (RFC 8622 §6).
Every Pool 1 value ends in `0`, and so does what is left of it after that clearing, so a Pool 3 value
can't be produced by accident.

A router that receives a DSCP it has no rule for **should forward the packet as Default** and leave
the mark unchanged (RFC 2474 §3), so the next domain can still act on it. RFC 8622 §8 asks the same for
`LE`: a domain that doesn't support it should treat it as best effort without rewriting it to 0.

The last two bits belong to ECN (RFC 3168 §5). `00` means the sender doesn't use ECN. `10` and
`01` (ECN-Capable Transport, ECT(0) and ECT(1)) mean it does. A router that is congested may set
`11`, Congestion Experienced, instead of dropping the packet. That's why the `tos` byte has to be
divided by four. The ECN bits can change on the way for reasons that have nothing to do with the
class, and treating the whole byte as the class would split one flow across classes.

</details>

| AF class | Low drop (`AFx1`) | Medium drop (`AFx2`) | High drop (`AFx3`) |
|---|---|---|---|
| 1 | `001 010` = 10 | `001 100` = 12 | `001 110` = 14 |
| 2 | `010 010` = 18 | `010 100` = 20 | `010 110` = 22 |
| 3 | `011 010` = 26 | `011 100` = 28 | `011 110` = 30 |
| 4 | `100 010` = 34 | `100 100` = 36 | `100 110` = 38 |

Tools still often print the whole byte as `tos`. To read the DSCP, divide by four: `tos 0xb8` is 184,
DSCP 46. To go the other way, multiply by four.

```show
title: Reading the DS byte in a capture
text: Step through two captures from qos-diffserv, before and after the edge marks the phone's packets.
simplifies: The command is cut after tcpdump (pings run beside it); only the first hex line of the dump is kept.
scene: {type: terminal, host: server, prompt: "#", from: "qos-diffserv, tcpdump 4.99 on server (the captures below)"}
simulate:
  - caption: Before marking, phone's reply arrives as tos 0x0. The whole byte is 0, so class 0 (DSCP 0), best effort, and the congestion bits (ECN) are 00.
    run:
      cmd: timeout 4 tcpdump -lni eth1 -c1 -v "icmp and src host 192.168.1.10"
      out: |
        IP (tos 0x0, ttl 62, id 52188, offset 0, flags [none], proto ICMP (1), length 84)
            192.168.1.10 > 192.168.2.10: ICMP echo reply, id 5330, seq 1, length 64
      hl: {tos 0x0: muted}
  - caption: After the edge marks it, the same capture prints tos 0xb8, 184. Divide by four, dropping the two congestion bits, for class 46 (DSCP 46), the voice class EF. ttl is still 62, so the edge rewrote one byte and added no hop.
    run:
      cmd: timeout 4 tcpdump -lni eth1 -c1 -v -X "icmp and src host 192.168.1.10"
      out: |
        IP (tos 0xb8, ttl 62, id 56628, offset 0, flags [none], proto ICMP (1), length 84)
            192.168.1.10 > 192.168.2.10: ICMP echo reply, id 5332, seq 1, length 64
      hl: {tos 0xb8: ok}
  - caption: The hex dump shows the byte itself. 45 is version 4 and a 5-word header; b8 is the class byte (the DS field), 1011 1000. The top six bits, 101110, are 46.
    run:
      out: "\t0x0000:  45b8 0054 dd34 0000 3e01 1a58 c0a8 010a  E..T.4..>..X...."
      hl: {45b8: ok}
```

```quiz
question: "`tcpdump` shows `tos 0x88`. What is the DSCP?"
choices:
  - text: "34, AF41: 0x88 is 136, divided by four"
    correct: true
    why: "The DSCP is the top six bits, so dividing the whole byte by four drops the two ECN bits."
  - text: "136"
    why: "That's the whole byte; DSCP values only go up to 63."
  - text: "8"
    why: "That reads the hex digits as decimal; convert 0x88 to 136 first."
```

## Behaviors, not priorities

A DSCP doesn't say "priority 5". It selects a **per-hop behavior** (PHB): the externally visible
treatment a packet gets at each router. How a router builds that behavior, with which queue and
scheduler, is left to the router. The standard behaviors:

| PHB | DSCPs | Promise |
|---|---|---|
| **Default**, also Default Forwarding (DF) | 0 | best effort: whatever is left |
| **Class Selector** (`CS`) | `CS1` to `CS7`: 8, 16 … 56 | compatible with old IP Precedence: a higher class is at least as good |
| **Assured Forwarding** (`AF`, RFC 2597) | four classes × three drop precedences | each class gets a share; within a class, higher drop precedence is dropped first |
| **Expedited Forwarding** (`EF`, RFC 3246) | 46 | low delay, low jitter, low loss, at an agreed rate |
| **Lower Effort** (`LE`, RFC 8622) | 1 | only bandwidth nobody else wants; may starve |

`AF`*xy* has class *x* (1 to 4) and drop precedence *y* (1 to 3), and its DSCP is 8*x* + 2*y*:
`AF11` is 10, `AF41` is 34, `AF43` is 38. Drop precedence matters when a policer **remarks** rather
than drops. (A policer holds traffic to an agreed rate; "Inside the edge" below takes it apart.
Remarking is rewriting the mark.) Traffic within its contract stays `AF41`, and the excess becomes
`AF42` or `AF43`. If the class's queue fills later, the excess is dropped first.

Why define behaviors at all, rather than queues or services? The standard's authors put the line
where they expected things to hold still. They said they focused on the general semantics of the
behaviors, not on the mechanisms that implement them, because behaviors will evolve less rapidly
than mechanisms, and they left building services from them unstandardized as premature. They were
guided by the early Internet's split between forwarding, a simple per-packet task, and routing,
which is more complex and keeps evolving ([RFC 2474
§1](https://www.rfc-editor.org/rfc/rfc2474.html#section-1)).

The consequence is that a DSCP promises less than it seems to. It says how one router treats the
packet. What a call gets from end to end depends on every hop doing its part, and on somebody having
sized the class.

```show
title: A policer remarks, and the queue drops by precedence
text: Step through a video class metered at 2 Mbit/s at the edge.
simplifies: The interior router's AF4 queue is drawn filling in one step.
stage:
  nodes:
    phone: {at: [40, 30], kind: host}
    laptop: {at: [40, 230], kind: host}
    edge: {at: [240, 130], label: edge router}
    core: {at: [460, 130], label: interior router}
    peer: {at: [680, 130], label: next domain}
  links: [phone-edge, laptop-edge, edge-core, {core-peer: 10 Mbit/s}]
simulate:
  - caption: Video within its 2 Mbit/s contract keeps AF41, DSCP 34.
    send:
      - {path: [laptop, edge, core], label: video AF41, color: "#1c7ed6", pdu: {proto: IPv4, DSCP: 34 (AF41)}}
  - caption: The excess above 2 Mbit/s isn't dropped. The edge remarks it AF42, DSCP 36, same class, higher drop precedence.
    send:
      - {path: [laptop, edge, core], label: excess AF42, color: "#f08c00", pdu: {proto: IPv4, DSCP: 36 (AF42)}, new: [DSCP]}
    ports: {edge:core: {text: remark excess, tone: info}}
  - caption: While the link has room, both go through. When the AF4 queue at the interior router fills, AF42 is dropped first and AF41 survives.
    send:
      - {path: [core, peer], label: AF41, color: "#1c7ed6"}
      - {path: [core, peer], label: AF42, color: "#c92a2a", at: 0.3, drop: drop precedence 2}
```

```quiz
question: "Why remark the excess to AF42 instead of dropping it at the policer?"
choices:
  - text: "It still gets through when there's room, and is sacrificed first only when the class's queue fills"
    correct: true
    why: "Dropping at the policer would lose it even on an idle link."
  - text: "AF42 is a higher priority, so the excess catches up"
    why: "It's the same class with a higher drop precedence, so it goes first when dropping starts."
  - text: "Remarking makes the policer faster"
    why: "Both are cheap; the gain is in what the network delivers."
```

```quiz
question: "What is the DSCP of `AF43`?"
choices:
  - text: "38: 8 × 4 + 2 × 3"
    correct: true
    why: "AFxy has DSCP 8x + 2y."
  - text: "43"
    why: "The name is class and drop precedence, not the number."
  - text: "34"
    why: "34 is AF41, the lowest drop precedence of class 4."
```

EF and AF answer two different customers. EF is for the one who wants a private wire: a small,
steady stream that should cross the network as if nobody else were there. AF is for the company that
links its sites through a provider and wants a certain rate assured. It would also like to send more
when there's room, on the understanding that the extra goes first when there isn't ([RFC 2597
§1](https://www.rfc-editor.org/rfc/rfc2597.html#section-1)).

That second wish explains AF's odd shape. The excess is carried, but labeled, so any router further
on can tell a promise from a favor. And it travels in the same queue as the rest of its class,
because two queues could deliver one connection's packets out of order, which the authors set out to
avoid.

<details class="deeper"><summary>Going deeper: what EF and AF actually promise</summary>

The behavior RFCs are more precise than "fast" and "shared", and the details decide how you build
them.

**EF (RFC 3246).** The promise is about *rate*. An EF queue must be served at least as fast as a
configured rate, give or take an error term the router states, so EF packets never wait behind more
than a bounded amount of other traffic. The appendix of RFC 3246 calls a priority queue the
canonical example of an implementation of EF.

The RFC says the edge SHOULD strictly police EF to a negotiated rate, as a defense against denial of
service (RFC 3246 §3). The lesson adds its own reading: the promise holds only while EF arrives
slower than the rate configured for it, and past that the EF queue grows, so every EF packet in it
waits longer, not just the extra ones.

That error term has a story. The first EF specification came from Van Jacobson, Kathleen Nichols and
Kedarnath Poduri in June 1999. It described the service as a "virtual leased line" and asked for the
rate over any interval at least as long as one packet time ([RFC 2598
§1](https://www.rfc-editor.org/rfc/rfc2598.html#section-1) and
[§2](https://www.rfc-editor.org/rfc/rfc2598.html#section-2)). The intent was clear, but read
literally, even an ideal router failed the test: no queue can send packets that haven't arrived yet.
So in March 2002 it was replaced by a definition that says, in equations, how late each packet may
be ([RFC 3246 §2.2](https://www.rfc-editor.org/rfc/rfc3246.html#section-2.2); the problem is
set out in [RFC 3247 Appendix A](https://www.rfc-editor.org/rfc/rfc3247.html#appendix-A)).

**AF (RFC 2597).** Each of the four classes gets its own forwarding resources (in practice a queue
with a share of the link). Two rules inside a class matter:

- Packets of one flow must **not be reordered** because of their drop precedence. So `AF41`, `AF42`
  and `AF43` share *one* queue; drop precedence decides only which packets are dropped first when
  that queue fills, usually by giving each precedence its own drop threshold.
- The classes are forwarded independently, each with the resources the network gives it: the
  RFC doesn't make `AF4x` "better" than `AF1x`. Which class gets the bigger share is the network's
  choice.

**Class Selector.** RFC 2474 asks for an ordering rather than a specific behavior: a higher `CSn`
should get treatment at least as good as a lower one. Two parts are firm. The eight values must map
to at least two separately forwarded classes, and the top two must be treated better than DSCP 0,
because routing traffic had long been marked that way ([RFC 2474
§4.2.2.2](https://www.rfc-editor.org/rfc/rfc2474.html#section-4.2.2.2)).

</details>

## The standard classes

RFC 4594 turns the behaviors into a recommended set of service classes. Most enterprise and
provider designs start from it and merge classes they don't need. In the last column, **strict
priority** means the class is always served first, and **policed** means it is held to an agreed rate:

| Service class | DSCP | Examples | Usual treatment |
|---|---|---|---|
| Network Control | `CS6` | routing protocols | its own small, protected share |
| Telephony | `EF` | voice | strict priority, policed |
| Signaling | `CS5` | call setup | a small share |
| Multimedia Conferencing | `AF41`, `AF42`, `AF43` | video calls | a share, with drop precedence |
| Real-Time Interactive | `CS4` | interactive video, gaming | a share |
| Multimedia Streaming | `AF31`, `AF32`, `AF33` | video on demand | a share |
| Broadcast Video | `CS3` | live television | a share |
| Low-Latency Data | `AF21`, `AF22`, `AF23` | transactions, web applications | a share |
| Operations and management | `CS2` | management traffic | a share |
| High-Throughput Data | `AF11`, `AF12`, `AF13` | transfers, backups | a share |
| Standard | `DF` | everything else | best effort |
| Low-Priority Data | `CS1`, now `LE` | bulk that may wait | leftovers |

A small office might use four: voice (`EF`), video (`AF41`), business data (`AF21`) and the rest
(`DF`).

Nobody is expected to run all twelve. The list is closer to a shelf of plans than a blueprint: take
the ones that fit the building you want. Its authors expect administrators to start with three or
four classes for user traffic and add others as the need arises. Only the Standard class is required
of everyone ([RFC 4594 §1.3](https://www.rfc-editor.org/rfc/rfc4594.html#section-1.3)).

The lesson's own reasoning: each
extra class is another queue to size, another rule to keep the same on every router, and another
place for a mistake to hide.

The bottom row has two marks for a reason. The guidelines suggested marking leftover traffic CS1.
But the class selector rules say a higher number is served no worse than a lower one, so a router
following them could treat CS1 as *better* than ordinary traffic, the very opposite of the plan.
Lower Effort got its own codepoint in 2019 to end that confusion ([RFC 8622
§6](https://www.rfc-editor.org/rfc/rfc8622.html#section-6)).

<details class="deeper"><summary>Going deeper: the scavenger service</summary>

**The scavenger service.** In March 2001 the Internet2 QoS working group proposed a **scavenger**
service (the QBone Scavenger Service) for traffic that should use only what nobody else wants. RFC
8622 lists it among the other names for this kind of service ([RFC 8622 Appendix
A](https://www.rfc-editor.org/rfc/rfc8622.html#appendix-A)).

</details>

```show
title: A small office's four classes
text: Step through four kinds of traffic reaching the interior router.
simplifies: The RFC 4594 classes are merged into four, as in the text.
stage:
  nodes:
    phone: {at: [40, 30], kind: host}
    laptop: {at: [40, 230], kind: host}
    edge: {at: [240, 130], label: edge router}
    core: {at: [460, 130], label: interior router}
    peer: {at: [680, 130], label: next domain}
  links: [phone-edge, laptop-edge, edge-core, {core-peer: 10 Mbit/s}]
tables:
  "core: class by DSCP":
    columns: [DSCP, class, treatment]
    rows: []
simulate:
  - caption: Voice, EF, goes into strict priority, policed to its share.
    send:
      - {path: [phone, edge, core], label: voice EF, color: "#2b8a3e", pdu: {proto: IPv4, DSCP: 46 (EF)}}
    tables: {"core: class by DSCP": {set: [[EF 46, voice, "priority, policed"]]}}
  - caption: Video calls, AF41, get a minimum share with drop precedence.
    send:
      - {path: [laptop, edge, core], label: video AF41, color: "#1c7ed6"}
    tables: {"core: class by DSCP": {set: [[AF41 34, video, a share]]}}
  - caption: Business applications, AF21, get a smaller share.
    send:
      - {path: [laptop, edge, core], label: app AF21, color: "#7048e8"}
    tables: {"core: class by DSCP": {set: [[AF21 18, business data, a share]]}}
  - caption: Everything else is DF, best effort, with whatever is left.
    send:
      - {path: [laptop, edge, core], label: web DF, color: "#868e96"}
    tables: {"core: class by DSCP": {set: [[DF 0, the rest, best effort]]}}
```

```quiz
question: "RFC 4594 lists twelve service classes. Does every network use all of them?"
choices:
  - text: "No; designs start from it and merge the classes they don't need, often down to four or so"
    correct: true
    why: "Each class costs a queue and a policy; a small office rarely needs more than voice, video, business data and the rest."
  - text: "Yes, or interior routers won't recognize the marks"
    why: "Interior routers act on whatever DSCPs the domain has agreed on."
  - text: "No, because only EF is standard"
    why: "All the PHBs in the table are standard; merging is a design choice."
```

## Edge, interior and trust

A **DiffServ domain** is a network that agrees on what each DSCP means. Its routers have two roles:

```mermaid
flowchart LR
  H["hosts"] --> E["edge:<br/>classify, mark,<br/>police, remark"]
  E --> C1["interior:<br/>queue by DSCP"]
  C1 --> C2["interior:<br/>queue by DSCP"]
  C2 --> E2["edge of the next domain:<br/>re-classify by agreement"]
```

- An **edge** router **classifies** traffic: by the port or virtual network it arrived on, by
  addresses and ports, or by a mark it trusts. It **marks** the DSCP. And it **conditions** the
  traffic: it polices to a rate and remarks what exceeds it. This is the careful, slow work, done
  once.
- An **interior** router reads the six bits and applies the behavior. It doesn't check whether the
  mark is deserved (RFC 2474 §7.1).

Because the interior trusts every mark, the edge must not trust marks blindly. The **trust
boundary** is where the network stops believing what hosts wrote and decides for itself. Phones the
network manages may be trusted; laptops usually aren't, because any program can set its own DSCP to
`EF`. Between two organizations, the boundary is a contract: a provider honors a customer's `EF`
only up to the rate both agreed, and resets anything else.

It may look careless that the interior doesn't check. It's the price of the design, and its authors
say so. A forged mark is theft: whoever writes it takes capacity that was set aside for somebody
else, and enough of it denies them service altogether.

The RFC doesn't say why interior routers are exempt. The lesson's own reading is that checking at
every router would bring back per-packet work DiffServ was built to avoid. The boundary routers must
make sure that what enters carries appropriate marks, and one careless port weakens every router
behind it ([RFC 2474 §7.1](https://www.rfc-editor.org/rfc/rfc2474.html#section-7.1)).

```show
title: Edge conditions, interior trusts
text: Step through the domain's two roles and its trust boundary.
stage:
  nodes:
    phone: {at: [40, 30], kind: host}
    laptop: {at: [40, 230], kind: host}
    edge: {at: [240, 130], label: edge router}
    core: {at: [460, 130], label: interior router}
    peer: {at: [680, 130], label: next domain}
  links: [phone-edge, laptop-edge, edge-core, {core-peer: 10 Mbit/s}]
simplifies: The phone is managed by the network; the laptop isn't. The next domain has agreed to honor EF up to 1 Mbit/s.
start:
  ports: {edge:phone: {text: trusted, tone: ok}, edge:laptop: {text: untrusted, tone: warn}}
simulate:
  - caption: The edge trusts the managed phone's EF and polices it to the voice rate.
    send:
      - {path: [phone, edge, core], label: voice EF, color: "#2b8a3e", pdu: {proto: IPv4, DSCP: 46 (EF)}}
  - caption: A laptop program sets EF on its own. The edge classifies the laptop for itself and remarks the packet to DF.
    send:
      - {path: [laptop, edge], label: "self-marked EF", color: "#e8590c", pdu: {proto: IPv4, DSCP: 46 (EF)}}
      - {path: [edge, core], label: DF, color: "#868e96", at: 1, pdu: {proto: IPv4, DSCP: 0 (DF)}, new: [DSCP]}
  - caption: The interior router reads the six bits and queues by them, without checking whether a mark is deserved.
    ports: {core:edge: {text: queue by DSCP, tone: info}}
  - caption: At the next domain, the contract decides. EF is honored up to the agreed 1 Mbit/s; anything else arrives as DF.
    send:
      - {path: [core, peer], label: voice EF, color: "#2b8a3e"}
    ports: {peer:core: {text: "EF ≤ 1 Mbit/s", tone: info}}
```

```quiz
question: "Why must the edge not trust marks blindly?"
choices:
  - text: "Interior routers act on every mark without checking, so a wrong mark at the edge is believed everywhere"
    correct: true
    why: "The edge is the only place that does the careful classification; past it, six bits decide everything."
  - text: "Interior routers rewrite every mark anyway"
    why: "Interior routers don't check or rewrite; that's why the edge must."
  - text: "Hosts can't set a DSCP"
    why: "Any program can set its own DSCP, which is the problem."
```

## Inside the edge: classify, meter, mark

"The edge conditions traffic" hides a small pipeline. RFC 2475 §2.3 names its parts, and every
vendor's QoS configuration, and Linux `tc`, is built from the same blocks:

```mermaid
flowchart LR
  P["packets"] --> CL["classifier:<br/>which stream?"]
  CL --> M["meter:<br/>in or out of profile?"]
  CL --> MK["marker:<br/>write the DSCP"]
  M -.->|result| MK
  M -.->|result| SD["shaper / dropper:<br/>delay or discard"]
  MK --> SD
  SD --> OUT["leaves marked"]
```

A **classifier** picks out a stream of packets. There are two kinds (RFC 2475 §2.3.1):

- A **behavior aggregate classifier** looks only at the DSCP already in the packet. That's all an
  interior router does, and all an edge does when it trusts a mark.
- A **multi-field classifier** looks at several header fields: source and destination address,
  protocol, source and destination port, and the ingress interface. Here is a multi-field rule:
  "User Datagram Protocol (UDP) from the voice virtual local area network's subnet to ports 16384 to
  32767". Multi-field classification is the careful work the edge exists for.

The other blocks act on the stream the classifier picked:

- A **meter** measures the stream against a **traffic profile**: a rate and a burst size agreed in a
  Traffic Conditioning Agreement. It doesn't touch the packet. It hands a result, such as "in
  profile" or "out of profile", to the next block.
- A **marker** writes the DSCP: one fixed value for everything steered to it, or a value chosen by
  the meter's result. Changing a mark that was already there is called **remarking** (RFC 2475
  §2.3.3.2 spells it with a hyphen).
- A **shaper** delays packets until the stream fits the profile, which needs a buffer.
- A **dropper** discards them instead, which is what "policing" means. It is just a shaper with a
  buffer of zero, or very few, packets (RFC 2475 §2.3.3.4).

Not every conditioner has every block. A trusted phone port may need only a classifier and a
marker; a provider's customer-facing port usually has all four.

### A meter with three answers

The AF drop precedences need a meter that answers with three levels, not two. RFC 2697 defines the
**single rate Three Color Marker** (srTCM), which colors each packet **green**, **yellow** or
**red**; a marker then writes `AFx1`, `AFx2` or `AFx3` (RFC 2697 §4). It has three settings:

- **Committed Information Rate (CIR)**, in bytes of IP packets per second. The IP header counts;
  the link-layer header doesn't (RFC 2697 §2);
- **Committed Burst Size (CBS)**, in bytes: how much may arrive at once and still be green;
- **Excess Burst Size (EBS)**, in bytes: how much more may arrive and still be yellow.

It keeps two **token buckets**, C (up to CBS) and E (up to EBS), both full at the start. A token
bucket is a counter that fills at a set rate up to a limit; a packet spends one token per byte. (The
next reading works through one.) Both buckets are fed by the one rate, CIR, but in order. A token
goes into C if C isn't full, otherwise into E, otherwise it is thrown away (RFC 2697 §3). When a
packet of B bytes arrives:

- it is **green** if C holds at least B tokens, and C loses B;
- otherwise it is **yellow** if E holds at least B, and E loses B;
- otherwise it is **red**, and neither bucket changes.

A packet is only green or yellow if there are tokens for the *whole* packet. The authors could have
let a packet pass on a partly full bucket. They chose the strict rule to guarantee a deterministic
behavior, in which the volume of green packets is never smaller than the CIR and CBS determine,
because tokens of one color are always spent on packets of that color ([RFC 2697
§3](https://www.rfc-editor.org/rfc/rfc2697.html#section-3)).

The rule has one side effect: a bucket smaller than a packet can never color that packet with its
tokens. So the RFC recommends that any burst size above zero be at least the size of the largest
possible IP packet ([RFC 2697 §2](https://www.rfc-editor.org/rfc/rfc2697.html#section-2)).

A worked example. Video is metered with CIR 2 Mbit/s, which is 250,000 bytes per second. CBS and
EBS are both 15,000 bytes, ten 1,500-byte packets each. A camera sends a burst of 25 packets at once:

- the first ten empty C and leave green, `AF41`;
- the next ten empty E and leave yellow, `AF42`;
- the last five find both buckets empty and leave red, `AF43`, or are dropped if the policy says so.

Then the burst stops. Tokens arrive at 250,000 bytes per second and fill C first. C is full again
after 15,000 ÷ 250,000 = 60 ms, and only then does E start to refill.

```show
title: A single rate three color marker colors a burst
text: Step through a 25-packet burst of video metered at the edge, CIR 2 Mbit/s, CBS and EBS 15,000 bytes, packets of 1,500 bytes.
simplifies: The burst arrives faster than the buckets refill, so refill during the burst is left out; the numbers are the worked example in the text, not a measurement.
stage:
  nodes:
    camera: {at: [40, 130], kind: host}
    edge: {at: [260, 130], label: edge router}
    core: {at: [480, 130], label: interior router}
    peer: {at: [700, 130], label: next domain}
  links: [camera-edge, edge-core, core-peer]
tables:
  "edge: srTCM buckets":
    columns: [bucket, holds, tokens]
    rows: [[C, "up to CBS 15,000", "15,000"], [E, "up to EBS 15,000", "15,000"]]
simulate:
  - caption: Both buckets start full. The first ten packets each find 1,500 tokens in C, so they are green and marked AF41. C is now empty.
    send:
      - {path: [camera, edge, core], label: "1-10 green AF41", color: "#2b8a3e", pdu: {proto: IPv4, DSCP: 34 (AF41), color: green}}
    tables: {"edge: srTCM buckets": {set: [[C, "up to CBS 15,000", "0"], [E, "up to EBS 15,000", "15,000"]]}}
  - caption: Packets 11 to 20 find C empty but E full, so they are yellow and remarked AF42. E is now empty too.
    send:
      - {path: [camera, edge, core], label: "11-20 yellow AF42", color: "#f08c00", pdu: {proto: IPv4, DSCP: 36 (AF42), color: yellow}, new: [DSCP]}
    tables: {"edge: srTCM buckets": {set: [[C, "up to CBS 15,000", "0"], [E, "up to EBS 15,000", "0"]]}}
  - caption: Packets 21 to 25 find no tokens in either bucket. They are red; this policy marks them AF43, and another might drop them. Red packets take no tokens.
    send:
      - {path: [camera, edge, core], label: "21-25 red AF43", color: "#c92a2a", pdu: {proto: IPv4, DSCP: 38 (AF43), color: red}, new: [DSCP]}
    ports: {edge:core: {text: "10 green, 10 yellow, 5 red", tone: info}}
  - caption: The burst stops. Tokens arrive at the CIR, 250,000 bytes per second, and fill C first; after 60 ms C is full and only then does E start filling.
    tables: {"edge: srTCM buckets": {set: [[C, "up to CBS 15,000", "15,000 after 60 ms"], [E, "up to EBS 15,000", "refills after C"]]}}
  - caption: When the AF4 queue at the interior router fills, AF43 is dropped first, then AF42; the green packets are the last to go.
    send:
      - {path: [core, peer], label: AF41, color: "#2b8a3e"}
      - {path: [core, peer], label: AF43, color: "#c92a2a", at: 0.3, drop: drop precedence 3}
```

```quiz
question: "An srTCM has CBS 15,000 and EBS 15,000 bytes, both buckets full. A burst of 25 packets of 1,500 bytes arrives at once. How are they colored?"
choices:
  - text: "10 green, 10 yellow, 5 red"
    correct: true
    why: "C covers ten packets, E ten more; the last five find both buckets empty."
  - text: "20 green, 5 red"
    why: "Green packets only take tokens from C, which holds 15,000 bytes: ten packets."
  - text: "All 25 yellow, because the burst is above the CIR"
    why: "The meter colors each packet by the tokens it finds; the first ten find C full."
```

<details class="deeper"><summary>Going deeper: the two-rate marker, color-aware meters and Linux <code>tc police</code></summary>

The srTCM limits only the *length* of a burst: its one rate decides what's committed, and EBS only
lets a longer burst through as yellow. RFC 2698's **two rate Three Color Marker** (trTCM) adds a
second rate, so it can also cap the *peak*. It has a Peak Information Rate (PIR) with a Peak Burst
Size (PBS), and a CIR with a CBS; PIR must be at least CIR (RFC 2698 §2). Its two buckets, P and C,
fill independently, each at its own rate. A packet of B bytes is red if P hasn't enough tokens;
otherwise yellow if C hasn't enough (and P loses B); otherwise green, and both lose B (RFC 2698 §3).

A provider sells "2 Mbit/s committed, bursting to 5 Mbit/s" with a trTCM: up to 2 is green, 2 to 5 is
yellow, above 5 is red.

Both markers have a **color-aware** mode. In it the meter assumes an earlier box has already
colored the packets, and it never improves a color. A packet that arrives yellow can leave yellow
or red, never green (RFC 2697 §3, RFC 2698 §3). That matters when a customer's own edge has
already marked `AF42` and the provider's edge meters again: in color-blind mode the provider would
promote the customer's excess back to green whenever its buckets had room.

Both RFCs also say an implementation needn't be built like their description, only behave like it.
Linux shows the idea in its own form. `tc`'s `police` action has a dual token bucket, set with
`rate`, `burst` and optionally `peakrate` and `mtu`. Its `conform-exceed` control gives the action
for packets over the limit and, after a slash, for those within it: `drop`, `pipe` (go on to
the next action), `continue`, `reclassify` or `ok` (tc-police(8)). A `pipe` for the exceeding
packets, followed by a `pedit` that rewrites the DS field, remarks instead of dropping. Each
`police` action gives two answers, so three colors take two policers in a row.

</details>

### Where marks come from

Hosts can write a DSCP themselves. On Linux an application sets the whole DS byte with the
`IP_TOS` socket option for IPv4 (ip(7), `IP_TOS(2const)`), and `IPV6_TCLASS` for IPv6. `ping -Q`
does the same for a test. It takes the whole byte, so `ping -Q 0xb8` sends `EF` (ping(8)).

Nothing on the host checks that the mark is deserved, which is the reason for the trust boundary. An
edge facing hosts it doesn't manage runs a multi-field classifier and overwrites the mark rather
than reading it.

A multi-field classifier has one blind spot. Ports are in the transport header, which only the first
fragment of a fragmented packet carries. Later fragments can't be matched by port and may land in a
different class (RFC 2475 §2.3.1). Classifying on addresses and protocol, which every fragment
carries, avoids it.

## Carrying the class below IP

Switches and label-switching routers don't read the IP header, so the class is copied into the
headers they do read:

| Header | Field | Bits | Values |
|---|---|---|---|
| Ethernet with an 802.1Q tag | Priority Code Point (PCP) | 3 | 0 to 7; copying the DSCP's top three bits gives voice 5 |
| Multiprotocol Label Switching (MPLS) | Traffic Class (TC, RFC 5462) | 3 | 0 to 7, copied from the DSCP as the label is pushed |
| a tunnel's outer IP header | DSCP | 6 | copied from the inner header, or set by the tunnel's own policy (RFC 2983) |

Three bits hold only eight values, so the mapping from 64 DSCPs to 8 PCP or TC values is part of
the design. And when a packet is encrypted in a tunnel, routers on the way see only the outer
header: if the tunnel doesn't copy the class out, every packet inside it is best effort.

Old documents call MPLS's three bits **EXP**, for experimental use. The field was renamed Traffic Class
in 2009 ([RFC 5462 §1](https://www.rfc-editor.org/rfc/rfc5462.html#section-1)).

<details class="deeper"><summary>Going deeper: how EXP became Traffic Class</summary>

**How EXP became Traffic Class.** Early drafts called the MPLS field Class of Service. By the time the
label format was published, people hadn't agreed on how the bits would be used, so it went out as EXP.
Networks put the class in it anyway. The name then became a trap: some readers took it at its word and
proposed other uses for bits that were already busy. The new name came in February 2009 ([RFC 5462
§1](https://www.rfc-editor.org/rfc/rfc5462.html#section-1)).

</details>

<details class="deeper"><summary>Going deeper: mapping 64 values onto 8</summary>

Eight 3-bit values can't hold sixty-four DSCPs, so every design picks a mapping. The common
starting point copies the DSCP's top three bits, its class selector, into the 3-bit field: `EF`
(`101 110`) becomes 5, `AF41` (`100 010`) becomes 4, `CS6` becomes 6. That keeps voice at PCP 5
(RFC 8325 §2.3 calls this the "default DSCP-to-UP mapping", a common industry practice).

Two things go wrong with copying blindly. First, distinctions are lost: `AF41`, `AF42` and `AF43`
all become 4, so a switch can't drop the excess first. Second, the mapping back is ambiguous: a
router receiving PCP 5 from a switch can't tell whether the packet was `EF` or `CS5` (signaling).
Networks that care keep the DSCP authoritative and treat the 3-bit copies only as hints for the
devices that can't read IP. Wi-Fi has the same problem with its four access categories; RFC 8325
gives a standard DSCP-to-Wi-Fi mapping for that reason.

</details>

### Two marks in one packet: uniform and pipe

Once a packet is inside a tunnel or carries an MPLS label, it has *two* places for a class: the
outer header that routers on the way read, and the inner one they can't. RFC 2983 §3.1 describes two
ways to treat them, and RFC 3270 §2.6 applies the same two to MPLS:

- **Uniform model.** The tunnel is just part of the path. The class is copied into the outer header
  at the entry and copied back into the inner header at the exit. So if a router in the middle
  remarks the outer header, the packet leaves the tunnel with the new mark.
- **Pipe model.** The tunnel hides the routers inside it. The entry sets an outer mark by its own
  policy; routers inside queue by that outer mark; the exit throws it away and the packet continues
  with the inner mark it carried in. Remarking inside the tunnel never reaches the customer's
  packet.

MPLS adds a third, the **short pipe** model (RFC 3270 §2.6.2.1). It is a pipe, but the exit router
queues the packet on its way out by the *inner* mark, the customer's DSCP, instead of the label's
Traffic Class. That suits a provider's Layer 3 Virtual Private Network (L3VPN) whose customers each
have their own marking plan. It also works with **penultimate hop popping** (PHP), where the router
before the exit removes the outer label, so the exit never sees it.

Why more than one model? When a customer's sites and the provider don't share one policy, the pipe
lets the customer's policy operate consistently across the provider's domain ([RFC 3270
§2.6.2](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6.2)). The uniform model fits the
opposite case, where the tunnel is only an artifact of the path
([§2.6.3](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6.3)).

The lesson's gloss is that two owners may be involved. If one organization runs both the network and
the tunnel, a mark changed on the way is its own decision and should survive. A customer wants its
packets back as it sent them. The pipe can't hide everything, though. A packet dropped or delayed
inside the tunnel is still dropped or delayed at the far end ([RFC 2983
§3.1](https://www.rfc-editor.org/rfc/rfc2983.html#section-3.1)).

Which model a tunnel uses decides whose mark wins. Two common tunnels:

- An IPsec tunnel in tunnel mode copies the inner DS field to the outer header when it
  encapsulates. It leaves the inner header unchanged when it decapsulates (RFC 4301 §5.1.2.1). That
  is a pipe, whose outer copy helps routers on the way.
- A Linux Generic Routing Encapsulation (GRE) or IP-in-IP tunnel made with `ip tunnel` writes the
  outer DS byte from its `tos` setting. That is either a fixed value, or `inherit`, which copies the
  inner byte out (ip-tunnel(8)). Without `inherit`, the class doesn't follow the packet into the
  tunnel.

```show
title: Uniform, pipe and short pipe across an MPLS core
text: "Step through one EF packet crossing a provider whose core remarks it, under each model. PE1 and PE2 are the provider edge routers; the P (provider) router sits in the core."
simplifies: The P router's remark stands for any conditioning inside the provider; PHP is left out except where the text says.
stage:
  nodes:
    phone: {at: [40, 130], kind: host}
    pe1: {at: [220, 130], label: "PE1 (entry)"}
    p: {at: [400, 130], label: P router}
    pe2: {at: [580, 130], label: "PE2 (exit)"}
    site: {at: [760, 130], label: far site}
  links: [phone-pe1, pe1-p, p-pe2, pe2-site]
tables:
  "the packet leaving PE2":
    columns: [model, PE2 queues by, DSCP leaving]
    rows: []
simulate:
  - caption: PE1 pushes a label and copies the class, EF, into its 3-bit Traffic Class, TC 5.
    send:
      - {path: [phone, pe1, p], label: "TC 5 / EF", color: "#2b8a3e", pdu: {proto: MPLS, TC: "5", Inner DSCP: 46 (EF)}}
  - caption: The P router polices the provider's TC 5 traffic and remarks this packet to TC 0. Only the outer field changes; P never reads the IP header.
    send:
      - {path: [p, pe2], label: "TC 0 / EF", color: "#f08c00", pdu: {proto: MPLS, TC: "0", Inner DSCP: 46 (EF)}, new: [TC]}
    ports: {p:pe2: {text: remarked, tone: warn}}
  - caption: Uniform. There is one meaningful mark, the outermost. PE2 copies TC 0 into the IP header as it pops the label, so the packet leaves best effort.
    send:
      - {path: [pe2, site], label: DF, color: "#868e96", pdu: {proto: IPv4, DSCP: 0 (DF)}, new: [DSCP]}
    tables: {"the packet leaving PE2": {set: [[uniform, "TC 0", "0, DF"]]}}
  - caption: Pipe. PE2 queues by the provider's mark, TC 0, then discards it. The customer's EF leaves untouched.
    send:
      - {path: [pe2, site], label: EF, color: "#2b8a3e", pdu: {proto: IPv4, DSCP: 46 (EF)}}
    tables: {"the packet leaving PE2": {set: [[pipe, "TC 0", "46, EF"]]}}
  - caption: Short pipe. Same as pipe, but PE2 queues by the customer's DSCP, EF, so this works even when the P router popped the label (PHP).
    send:
      - {path: [pe2, site], label: EF, color: "#2b8a3e", pdu: {proto: IPv4, DSCP: 46 (EF)}}
    tables: {"the packet leaving PE2": {set: [[short pipe, "DSCP 46", "46, EF"]]}}
```

```quiz
question: "A provider's core remarks a customer's packet from TC 5 to TC 0. Under which model does the customer's packet leave the provider as best effort?"
choices:
  - text: "Uniform: the outer mark is the only one that counts, and the exit copies it into the IP header"
    correct: true
    why: "RFC 3270 §2.6.3: remarking inside the LSP is the mark considered meaningful at its exit."
  - text: "Pipe: the exit queues by TC 0"
    why: "It queues by TC 0, but it discards that mark; the inner EF leaves unchanged."
  - text: "Short pipe: the exit queues by the inner DSCP"
    why: "Short pipe also leaves the inner mark unchanged."
```

<details class="deeper"><summary>Going deeper: E-LSPs, L-LSPs and ECN through tunnels</summary>

RFC 3270 gives two ways to carry the class on a Label Switched Path (LSP):

- An **E-LSP** (EXP-inferred-PSC LSP) carries up to eight behavior aggregates on one label. "EXP" is
  short for Experimental, the old name of the Traffic Class field. The 3-bit Traffic Class tells
  each router both the queue and the drop precedence (RFC 3270 §1.2). The mapping from TC to
  behavior is either signaled when the label is set up or configured. It must agree on every hop
  or be translated. A router with no mapping configured treats every TC value as Default (RFC 3270
  §3.2).
- An **L-LSP** (Label-Only-Inferred-PSC LSP) is set up for one class only. The label alone says which
  queue, and the TC carries just the drop precedence (RFC 3270 §1.3). It costs one LSP per class per
  destination.

Routers in the middle of an LSP behave the same under every model: they only swap labels, and the
models differ only where a label is pushed or popped (RFC 3270 §2.6.3). So only the entry, the
penultimate router and the exit need to agree on the model. With nested LSPs each level picks its
own (RFC 3270 §2.6.4).

The two ECN bits need care too, because a router inside a tunnel can only mark the outer header.
RFC 6040 §4 makes the entry copy the inner ECN bits out ("normal mode") and the exit combine both.
Say the outer header arrives marked Congestion Experienced (CE). If the inner is ECN-capable, the
packet leaves marked CE. If the inner header says the sender doesn't use ECN, the exit must drop it
instead, since that sender would ignore a mark (RFC 6040 §4.2, Figure 4).

</details>

Across the public Internet there is no agreed meaning. Some networks clear the DSCP at their
borders, or zero only its top three bits ([RFC 8622
§6](https://www.rfc-editor.org/rfc/rfc8622.html#section-6) and
[§8](https://www.rfc-editor.org/rfc/rfc8622.html#section-8)), and one that leaves it alone isn't
promising to act on it. This was a choice as well: the IETF standardized the building blocks and
judged it too early to standardize the services made from them ([RFC 2474
§1](https://www.rfc-editor.org/rfc/rfc2474.html#section-1)). DiffServ works inside networks, and
between networks that have agreed.

```show
title: The class below IP, and through a tunnel
text: Step through a voice packet crossing a switch, an MPLS core and an encrypted tunnel.
simplifies: The interior router plays the MPLS core and the tunnel endpoint in turn; only the class fields are shown.
stage:
  nodes:
    phone: {at: [40, 30], kind: host}
    laptop: {at: [40, 230], kind: host}
    edge: {at: [240, 130], label: edge router}
    core: {at: [460, 130], label: interior router}
    peer: {at: [680, 130], label: next domain}
  links: [phone-edge, laptop-edge, edge-core, {core-peer: 10 Mbit/s}]
simulate:
  - caption: On a tagged Ethernet link, the switch reads only the 802.1Q tag. EF is mapped to PCP 5.
    send:
      - {path: [phone, edge], label: voice, color: "#2b8a3e", pdu: {proto: 802.1Q frame, PCP: "5", DSCP: 46 (EF)}}
  - caption: Entering the MPLS core, the label is pushed and the class is copied into its three-bit Traffic Class.
    send:
      - {path: [edge, core], label: labeled, color: "#2b8a3e", pdu: {proto: MPLS, Label: "16004", TC: "5", Inner DSCP: 46 (EF)}}
  - caption: Into an encrypted tunnel. If the tunnel copies EF to the outer header, routers on the way can still see it.
    send:
      - {path: [core, peer], label: "outer EF", color: "#2b8a3e", pdu: {proto: IPsec ESP, Outer DSCP: 46 (EF), Inner: encrypted}}
  - caption: If it doesn't, every packet inside is best effort to every router it crosses.
    send:
      - {path: [core, peer], label: "outer DF", color: "#868e96", pdu: {proto: IPsec ESP, Outer DSCP: 0 (DF), Inner: encrypted}}
    ports: {core:peer: {text: class lost, tone: warn}}
```

```quiz
question: "Why does mapping DSCP to 802.1Q PCP or MPLS TC need a design decision?"
choices:
  - text: "PCP and TC have 3 bits, 8 values, while DSCP has 64; several DSCPs must share each value"
    correct: true
    why: "The mapping decides which classes stay distinct below IP."
  - text: "Switches can't read 802.1Q tags"
    why: "That is exactly the field they do read."
  - text: "MPLS has no class field"
    why: "It has the 3-bit Traffic Class beside the label (RFC 5462)."
```

```quiz
question: "Calls are marked EF at a branch and cross the public Internet to head office inside an encrypted tunnel. Where can the mark help?"
choices:
  - text: "At the branch's own egress queue, and inside the tunnel only if the outer header carries a copy; not across the Internet"
    correct: true
    why: "Across the Internet, some networks rewrite the DSCP, and none has to act on it."
  - text: "Everywhere along the path"
    why: "The Internet has no agreed meaning for DSCPs."
  - text: "Nowhere, since the packet is encrypted"
    why: "Only the inner header is hidden; the branch's queue and a copied outer mark still work."
```

## Seen in a running lab

`qos-diffserv` puts the marks on real packets: `server` (192.168.2.10) pings `phone`
(192.168.1.10), and the phone's replies cross `r1`, the edge, then `r2`. Two captures show the field
from this lesson.

**Before marking.** At `server`, the replies arrive as best effort, `tos 0x0`:

```text
server# timeout 4 tcpdump -lni eth1 -c1 -v "icmp and src host 192.168.1.10" & sleep 0.5; ping -c2 -W1 192.168.1.10 >/dev/null; wait
IP (tos 0x0, ttl 62, id 52188, offset 0, flags [none], proto ICMP (1), length 84)
    192.168.1.10 > 192.168.2.10: ICMP echo reply, id 5330, seq 1, length 64
```

`tos 0x0` is the whole second byte of the IPv4 header: DSCP 0 (default, best effort) in the top six
bits and ECN 0 in the bottom two. The Time to Live (TTL), `ttl 62`, shows two routers on the way (`phone` sent it with 64).

**After marking.** The same capture after Part 1 shows `tos 0xb8`: DSCP 46, `EF`, written once by
the edge router and carried unchanged by `r2`:

```text
server# timeout 4 tcpdump -lni eth1 -c1 -v -X "icmp and src host 192.168.1.10" & sleep 0.5; ping -c2 -W1 192.168.1.10 >/dev/null; wait
IP (tos 0xb8, ttl 62, id 56628, offset 0, flags [none], proto ICMP (1), length 84)
    192.168.1.10 > 192.168.2.10: ICMP echo reply, id 5332, seq 1, length 64
	0x0000:  45b8 0054 dd34 0000 3e01 1a58 c0a8 010a  E..T.4..>..X....
...
```

The first two header bytes are `45 b8`: `4` is the version, `5` the header length in 32-bit words,
and `b8` the DS field. `0xb8` is `1011 1000` in binary. The top six bits, `101110`, are 46 (EF), and
the last two, ECN, are 0. The rest of the packet is unchanged. The TTL is still 62, so the mark added
no hop; it only rewrote one byte (and the header checksum) on `r1`.

## Summary

- QoS never creates capacity. It decides who waits and who is dropped when a link is congested.
- Integrated Services reserves capacity per flow, so every router must remember every flow. DiffServ
  sorts traffic into a few classes and writes the class into each packet, so the core keeps no
  per-flow state.
- The price: DiffServ promises a class a treatment, not a flow a guarantee. Sizing the classes is the
  designer's job.
- The DS field holds a six-bit DSCP and two ECN bits. Tools often print the whole byte, so divide it by
  four to get the DSCP.
- A DSCP selects a per-hop behavior. Expedited Forwarding is for a small, steady stream that needs low
  delay. Assured Forwarding gives a class a share and says which of its packets to drop first.
- The edge classifies, meters, marks and polices. Interior routers act on the mark without checking it,
  so the edge must not trust marks blindly.
- A three color marker sorts traffic into green, yellow and red, and the color becomes the drop
  precedence.
- Ethernet tags and MPLS labels have only three class bits, and a tunnel hides the inner mark. How the
  class is mapped or copied is part of the design.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Integrated Services (IntServ) | The earlier design, which reserves resources for each flow at every router | Two ways to do it |
| Differentiated Services (DiffServ) | A few classes, marked once at the edge and treated by class at each router | Two ways to do it |
| DS field | The byte that holds the DSCP and the two ECN bits | The label: the DS field |
| DSCP | The six bits that select a packet's treatment | The label: the DS field |
| Per-hop behavior (PHB) | The externally visible treatment a packet gets at one router | Behaviors, not priorities |
| Drop precedence | Which packets of an Assured Forwarding class are dropped first | Behaviors, not priorities |
| DiffServ domain | A network that agrees on what each DSCP means | Edge, interior and trust |
| Trust boundary | Where the network stops believing hosts' marks and decides for itself | Edge, interior and trust |
| Meter | The block that compares a stream with an agreed rate and burst size | Inside the edge: classify, meter, mark |
| Remarking | Changing a mark that was already in the packet | Inside the edge: classify, meter, mark |
| Uniform model | The outer mark is copied back into the packet at the tunnel's exit | Carrying the class below IP |
| Pipe model | The outer mark is thrown away at the exit, and the inner mark is kept | Carrying the class below IP |

## Check your understanding

1. `tcpdump` shows `tos 0x88`. What's the DSCP, and which service class does RFC 4594 give it?

   <details class="deeper"><summary>Answer</summary>

   0x88 is 136; 136 ÷ 4 = 34, which is `AF41`: Multimedia Conferencing, video calls.

   </details>

2. Why could IntServ guarantee a single call's bandwidth while DiffServ can't, and why did DiffServ
   win anyway?

   <details class="deeper"><summary>Answer</summary>

   IntServ reserved resources per flow at every router on the path, so it knew each call. That needs
   per-flow state in every router, which doesn't scale to core networks with millions of flows.
   DiffServ keeps no per-flow state, so it scales, at the cost of promising treatment per class.

   </details>

3. A policer meters a video class at 2 Mbit/s and remarks the excess from `AF41` to `AF42`. Later
   the video class's queue fills. Which packets are dropped first, and why is that better than
   dropping the excess at the policer?

   <details class="deeper"><summary>Answer</summary>

   The `AF42` ones. Remarking lets the excess through when there's room, and sacrifices it first only
   when there isn't; dropping at the policer would lose it even on an idle link.

   </details>

4. A branch connects to head office through an encrypted tunnel over the Internet. Calls are marked
   `EF` at the branch. Where can that mark help, and where can't it?

   <details class="deeper"><summary>Answer</summary>

   It helps at the branch's own outgoing queue, before the tunnel, and inside the tunnel only if the
   outer header carries a copy of it. Across the Internet, some networks ignore or reset it and none is
   obliged to act on it (RFC 8622 §6), so it can't be counted on to buy priority there.

   </details>

## Where you'll see this

- `qos-diffserv`: marking at the edge, a per-hop behavior for `EF`, and a trust boundary.
- `qos-queuing-aqm`: `AF41` for video, and a share for each class.
- The MPLS labs, starting with `mpls-l3vpn`: the label stack entry, whose Traffic Class field sits
  beside the label.
- `mpls-l3vpn-tc-bits`: the MPLS Traffic Class bits on real labeled packets.

## Reference

- [RFC 2474](https://www.rfc-editor.org/rfc/rfc2474.html): the DS field, DSCP, Default and Class Selector PHBs; unrecognized codepoints forwarded as Default and not changed (§3); a higher class selector gets treatment no worse than a lower one (§4.2.2.2, Going deeper: EF and AF); the three codepoint pools (§6, Going deeper: the 64 codepoints); boundary nodes (§7.1); its authors (Introduction)
- [RFC 2475](https://www.rfc-editor.org/rfc/rfc2475.html): the DiffServ architecture: domains, edge and interior, traffic conditioning; behavior aggregate and multi-field classifiers, meters, markers, shapers and droppers (§2.3); multi-field classification and fragments (§2.3.1); a dropper as a shaper with no buffer (§2.3.3.4)
- [RFC 1633](https://www.rfc-editor.org/rfc/rfc1633.html) and [RFC 2205](https://www.rfc-editor.org/rfc/rfc2205.html): Integrated Services and RSVP (Two ways to do it)
- [RFC 2597](https://www.rfc-editor.org/rfc/rfc2597.html): Assured Forwarding; AF classes forwarded independently, no reordering within a class whatever the drop precedence (§2, Going deeper: EF and AF); the twelve AF codepoints in binary (§6)
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246.html): Expedited Forwarding; EF served at a configured rate with a bounded error term (§2.1, §2.2), policing EF at the domain edge (§3), a priority queue as the canonical implementation (appendix) (Going deeper: EF and AF)
- [ITU-T G.114](https://www.itu.int/rec/T-REC-G.114-200305-I/en): one-way transmission time; earlier editions held that below about 150 ms most applications are not significantly affected; 400 ms as the planning limit (Why some traffic needs more)
- [RFC 4594](https://www.rfc-editor.org/rfc/rfc4594.html): service class guidelines (Figure 3); its authors, August 2006 (Introduction)
- [RFC 8622](https://www.rfc-editor.org/rfc/rfc8622.html): Lower Effort; LE from Pool 3 to avoid accidental remarking by partial bleaching, and don't bleach LE to 0 (§8, §12)
- [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5): ECN's two bits, the codepoints Not-ECT, ECT(1), ECT(0) and CE
- [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462.html): the MPLS Traffic Class field and its earlier names (Carrying the class below IP, Going deeper: how EXP became Traffic Class)
- [RFC 2983](https://www.rfc-editor.org/rfc/rfc2983.html): DiffServ and tunnels; the uniform and pipe models for IP tunnels (§3.1); IPsec tunnels select the inner DSCP at the exit (§5)
- [RFC 8325](https://www.rfc-editor.org/rfc/rfc8325.html): mapping DSCP to Wi-Fi access categories; the three most significant DSCP bits as the default Layer 2 mapping (§2.3, Going deeper: 64 values onto 8)
- [RFC 791](https://www.rfc-editor.org/rfc/rfc791.html) and [RFC 1349](https://www.rfc-editor.org/rfc/rfc1349.html): IP Precedence and Type of Service (The label, Going deeper: the byte's first lives)
- [RFC 8200 §3](https://www.rfc-editor.org/rfc/rfc8200.html#section-3): the IPv6 header: Version, Traffic Class, Flow Label
- [RFC 2697](https://www.rfc-editor.org/rfc/rfc2697.html): the single rate Three Color Marker: CIR, CBS, EBS (§2), the two buckets and color-blind and color-aware metering (§3), color as AF drop precedence (§4); its authors (Introduction)
- [RFC 2698](https://www.rfc-editor.org/rfc/rfc2698.html): the two rate Three Color Marker: PIR, PBS, CIR, CBS (§2) and metering (§3)
- [tc-police(8)](https://man7.org/linux/man-pages/man8/tc-police.8.html): Linux's policer: rate, burst, peakrate, and conform-exceed actions
- [IP_TOS(2const)](https://man7.org/linux/man-pages/man2/IP_TOS.2const.html) and [RFC 3542 §6.5](https://www.rfc-editor.org/rfc/rfc3542.html#section-6.5): setting the DS byte from an application, IPv4 and IPv6
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-Q tos` sets the whole DS byte of the echo requests
- [RFC 3270](https://www.rfc-editor.org/rfc/rfc3270.html): E-LSP and L-LSP (§1.2, §1.3), default EXP mapping (§3.2), the pipe, short pipe and uniform models (§2.6), nested LSPs (§2.6.4)
- [RFC 4301 §5.1.2.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-5.1.2.1): IPsec tunnel mode copies the inner DS field to the outer header and leaves the inner unchanged at the exit
- [ip-tunnel(8)](https://man7.org/linux/man-pages/man8/ip-tunnel.8.html): `tos` / `dsfield`: a fixed outer value or `inherit`
- [RFC 6040 §4](https://www.rfc-editor.org/rfc/rfc6040.html#section-4): ECN at tunnel entry (normal mode) and the exit's combination table (Figure 4)
- [RFC 2208](https://www.rfc-editor.org/rfc/rfc2208.html): applicability of RSVP: resources grow with the number of sessions, not yet for high-bandwidth backbones (§2.1), intranets and limited provider networks first (§3)
- [RFC 1633 §2](https://www.rfc-editor.org/rfc/rfc1633.html#section-2): the case for reservations, by Braden, Clark and Shenker, June 1994 (Introduction, Two ways to do it)
- [RFC 2205 §1](https://www.rfc-editor.org/rfc/rfc2205.html#section-1): RSVP is receiver-oriented; soft state (§2.3)
- [RFC 2598](https://www.rfc-editor.org/rfc/rfc2598.html): the first EF specification, June 1999; the virtual leased line (§1) and the rate over any interval at least one packet time (§2); and [RFC 3247](https://www.rfc-editor.org/rfc/rfc3247.html): why it was replaced (§1, Appendix A)
- [RFC 8622 §6](https://www.rfc-editor.org/rfc/rfc8622.html#section-6): why CS1 was a problem and how DSCP 1 was picked; Appendix A: the history of scavenger service (The standard classes, Going deeper: the scavenger service)
