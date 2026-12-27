# Classes of service: the DiffServ model

A router with one queue treats every packet the same, which sounds fair until a phone call waits
behind a backup. Quality of Service (QoS) is about treating traffic *differently on purpose*, and
Differentiated Services (DiffServ) is how almost every network does it today. This lesson explains
the model: the label in the packet, what it means, who writes it and how it survives the journey.
There are no commands here; `qos-diffserv` puts it to work.

## Why some traffic needs more

Applications want very different things from a network:

| Application | Bandwidth | Delay | Jitter | Loss |
|---|---|---|---|---|
| voice call | small, about 100 kbit/s | under about 150 ms one way | low | very low |
| video call | medium, a few Mbit/s | low | low | low, it adapts its rate |
| web page | bursts | moderate | doesn't matter | recovered by the Transmission Control Protocol (TCP) |
| backup | as much as it can get | doesn't matter | doesn't matter | recovered by TCP |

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
  - caption: A voice packet waits behind them. Past about 150 ms one way the conversation stumbles, and a dropped packet is never resent.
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

The first design was **Integrated Services (IntServ)**, defined in Request for Comments (RFC) 1633.
It reserved resources per flow. Before a call, the phone asked every router on the path to set aside
its bandwidth, using the Resource Reservation Protocol (RSVP, RFC 2205). It worked, but every router
had to remember every flow, and a core router carries millions. IntServ never scaled beyond small
networks.

**Differentiated Services** (RFC 2474, RFC 2475) turned it round:

- traffic is sorted into a **handful of classes**, not millions of flows;
- the class is **written into each packet** at the edge of the network, once;
- each router treats a packet according to the class in its header, with no per-flow memory.

The cost: DiffServ promises a **class** a treatment, not a flow a guarantee. If ten calls are
admitted to a voice class sized for five, all ten suffer. Sizing classes, and admitting only what
fits, is the network designer's job.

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
  - caption: IntServ. Before the call, the phone sends an RSVP request hop by hop, and every router sets aside bandwidth for this one flow.
    send:
      - {path: [phone, edge, core, peer], label: RSVP reserve, color: "#7048e8", pdu: {proto: RSVP Resv, Flow: phone call, Rate: 100 kbit/s}}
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

A DSCP is easiest to read in binary, split into three bits and three bits:

- `EF`, Expedited Forwarding (the voice mark), is `101 110`. The first three bits, `101`, are the
  class-selector part (5); the last three refine it.
- `AF41` (Assured Forwarding class 4, low drop precedence, explained below) is `100 010`. `AF42` is
  `100 100` and `AF43` is `100 110`. The class number sits in the first three bits, and the drop
  precedence in the next two.
- A class selector always ends in `000`: `CS6` is `110 000`.

<details class="deeper"><summary>Going deeper: the 64 codepoints, unknown marks and the two ECN bits</summary>

RFC 2474 §6 splits the 64 values into three pools by their last bits. **Pool 1**, the 32 values
ending in `0`, is for standard assignments: all the class selectors, `AF` and `EF` live there.
**Pool 2**, the 16 ending in `11`, is for experiments and local use, so a network may give them any
meaning it likes. **Pool 3**, the 16 ending in `01`, started as local use too but may be taken for
standards; Lower Effort (`LE`, `000001`) was the first. RFC 8622 §12 explains the choice. Some old devices clear only
the top three bits of a mark. Every Pool 1 value ends in `0`, and so does what is left of it after
that clearing, so a Pool 3 value can't be produced by accident.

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
than drops. Traffic within its contract stays `AF41`, and the excess becomes `AF42` or `AF43`. If
the class's queue fills later, the excess is dropped first.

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

<details class="deeper"><summary>Going deeper: what EF and AF actually promise</summary>

The behavior RFCs are more precise than "fast" and "shared", and the details decide how you build
them.

**EF (RFC 3246).** The promise is about *rate*. Over any interval, an EF queue must be served at
least as fast as a configured rate, so EF packets never wait behind more than a bounded amount of
other traffic. That's why EF is built as a strict-priority queue. It's also why EF must be policed
at the edge (RFC 3246 §3): the promise holds only while EF arrives slower than the rate configured
for it.
Send more EF than that and the EF queue grows, so every EF packet in it waits longer, not just the
extra ones.

**AF (RFC 2597).** Each of the four classes gets its own forwarding resources (in practice a queue
with a share of the link). Two rules inside a class matter:

- Packets of one flow must **not be reordered** because of their drop precedence. So `AF41`, `AF42`
  and `AF43` share *one* queue; drop precedence decides only which packets are dropped first when
  that queue fills, usually by giving each precedence its own drop threshold.
- The classes are forwarded independently, each with the resources the network gives it: the
  RFC doesn't make `AF4x` "better" than `AF1x`. Which class gets the bigger share is the network's
  choice.

**Class Selector.** RFC 2474 only requires that a higher `CSn` gets treatment at least as good as a
lower one: an ordering, not a specific behavior.

</details>

## The standard classes

RFC 4594 turns the behaviors into a recommended set of service classes. Most enterprise and
provider designs start from it and merge classes they don't need:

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
  - caption: Video calls, AF41, get a guaranteed share with drop precedence.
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

A **classifier** picks out a stream of packets. RFC 2475 §2.3.1 defines two kinds:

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
  the meter's result. Changing a mark that was already there is called **re-marking** (RFC 2475
  §2.3.3.2).
- A **shaper** delays packets until the stream fits the profile, which needs a buffer.
- A **dropper** discards them instead, which is what "policing" means. RFC 2475 §2.3.3.4 notes that
  a dropper is just a shaper with a buffer of zero, or very few, packets.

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

It keeps two token buckets, C (up to CBS) and E (up to EBS), both full at the start. Both are fed by
the one rate, CIR, but in order. A token goes into C if C isn't full, otherwise into E, otherwise it
is thrown away (RFC 2697 §3). When a packet of B bytes arrives:

- it is **green** if C holds at least B tokens, and C loses B;
- otherwise it is **yellow** if E holds at least B, and E loses B;
- otherwise it is **red**, and neither bucket changes.

A packet only gets a color if there are tokens for the *whole* packet.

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
  - caption: Packets 11 to 20 find C empty but E full, so they are yellow and re-marked AF42. E is now empty too.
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
fill independently, each at its own rate. A packet is red if P hasn't enough tokens; otherwise
yellow if C hasn't enough (and P loses B); otherwise green, and both lose B (RFC 2698 §3). A
provider sells "2 Mbit/s committed, bursting to 5 Mbit/s" with a trTCM: up to 2 is green, 2 to 5 is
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
packets, followed by a `pedit` that rewrites the DS field, re-marks instead of dropping. Each
`police` action gives two answers, so three colors take two policers in a row.

</details>

### Where marks come from

Hosts can write a DSCP themselves. On Linux an application sets the whole DS byte with the
`IP_TOS` socket option for IPv4 (ip(7), `IP_TOS(2const)`), and `IPV6_TCLASS` for IPv6. `ping -Q`
does the same for a test. It takes the whole byte, so `ping -Q 0xb8` sends `EF` (ping(8)). Nothing
on the host checks that the mark is deserved, which is the reason for the trust boundary. An edge
facing hosts it doesn't manage runs a multi-field classifier and overwrites the mark rather than
reading it.

A multi-field classifier has one blind spot. Ports are in the transport header, which only the first
fragment of a fragmented packet carries. Later fragments can't be matched by port and may land in a
different class (RFC 2475 §2.3.1). Classifying on addresses and protocol, which every fragment
carries, avoids it.

## Carrying the class below IP

Switches and label-switching routers don't read the IP header, so the class is copied into the
headers they do read:

| Header | Field | Bits | Values |
|---|---|---|---|
| Ethernet with an 802.1Q tag | Priority Code Point (PCP) | 3 | 0 to 7; voice is usually 5 |
| Multiprotocol Label Switching (MPLS) | Traffic Class (TC, RFC 5462) | 3 | 0 to 7, copied from the DSCP as the label is pushed |
| a tunnel's outer IP header | DSCP | 6 | copied from the inner header, or set by the tunnel's own policy (RFC 2983) |

Three bits hold only eight values, so the mapping from 64 DSCPs to 8 PCP or TC values is part of
the design. And when a packet is encrypted in a tunnel, routers on the way see only the outer
header: if the tunnel doesn't copy the class out, every packet inside it is best effort.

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
  re-marks the outer header, the packet leaves the tunnel with the new mark.
- **Pipe model.** The tunnel hides the routers inside it. The entry sets an outer mark by its own
  policy; routers inside queue by that outer mark; the exit throws it away and the packet continues
  with the inner mark it carried in. Re-marking inside the tunnel never reaches the customer's
  packet.

MPLS adds a third, the **short pipe** model (RFC 3270 §2.6.2.1). It is a pipe, but the exit router
queues the packet on its way out by the *inner* mark, the customer's DSCP, instead of the label's
Traffic Class. That suits a provider's Layer 3 Virtual Private Network (L3VPN) whose customers each
have their own marking plan. It also works with **penultimate hop popping** (PHP), where the router
before the exit removes the outer label, so the exit never sees it.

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
text: "Step through one EF packet crossing a provider whose core re-marks it, under each model. PE1 and PE2 are the provider edge routers; the P (provider) router sits in the core."
simplifies: The P router's re-mark stands for any conditioning inside the provider; PHP is left out except where the text says.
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
  - caption: The P router polices the provider's TC 5 traffic and re-marks this packet to TC 0. Only the outer field changes; P never reads the IP header.
    send:
      - {path: [p, pe2], label: "TC 0 / EF", color: "#f08c00", pdu: {proto: MPLS, TC: "0", Inner DSCP: 46 (EF)}, new: [TC]}
    ports: {p:pe2: {text: re-marked, tone: warn}}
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
question: "A provider's core re-marks a customer's packet from TC 5 to TC 0. Under which model does the customer's packet leave the provider as best effort?"
choices:
  - text: "Uniform: the outer mark is the only one that counts, and the exit copies it into the IP header"
    correct: true
    why: "RFC 3270 §2.6.3: re-marking inside the LSP is the mark considered meaningful at its exit."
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

Across the public Internet there is no agreed meaning. Many networks reset the DSCP to 0 at their
borders, and the ones that don't make no promises about it. DiffServ works inside networks, and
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
    why: "Internet providers generally ignore or reset the DSCP at their borders."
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
   outer header carries a copy of it. Across the Internet, providers generally ignore or reset it, so
   it can't buy priority there.

   </details>

## Where you'll see this

- `qos-diffserv`: marking at the edge, a per-hop behavior for `EF`, and a trust boundary.
- `qos-queuing-aqm`: `AF41` for video, and a share for each class.
- The MPLS labs, starting with `mpls-l3vpn`: the label stack entry, whose Traffic Class field sits
  beside the label.
- `mpls-l3vpn-tc-bits`: the MPLS Traffic Class bits on real labeled packets.

## Reference

- [RFC 2474](https://www.rfc-editor.org/rfc/rfc2474): the DS field, DSCP, Default and Class Selector PHBs; unrecognized codepoints forwarded as Default and not changed (§3); a higher class selector gets treatment no worse than a lower one (§4.2.2.2, Going deeper: EF and AF); the three codepoint pools (§6, Going deeper: the 64 codepoints); boundary nodes (§7.1)
- [RFC 2475](https://www.rfc-editor.org/rfc/rfc2475): the DiffServ architecture: domains, edge and interior, traffic conditioning; behavior aggregate and multi-field classifiers, meters, markers, shapers and droppers (§2.3); multi-field classification and fragments (§2.3.1); a dropper as a shaper with no buffer (§2.3.3.4)
- [RFC 1633](https://www.rfc-editor.org/rfc/rfc1633) and [RFC 2205](https://www.rfc-editor.org/rfc/rfc2205): Integrated Services and RSVP
- [RFC 2597](https://www.rfc-editor.org/rfc/rfc2597): Assured Forwarding; AF classes forwarded independently, no reordering within a class whatever the drop precedence (§2, Going deeper: EF and AF); the twelve AF codepoints in binary (§6)
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246): Expedited Forwarding; EF served at a configured rate over any interval, and policing EF at the domain edge (§2, §3, Going deeper: EF and AF)
- [RFC 4594](https://www.rfc-editor.org/rfc/rfc4594): service class guidelines (Figure 3)
- [RFC 8622](https://www.rfc-editor.org/rfc/rfc8622): Lower Effort; LE from Pool 3 to avoid accidental re-marking by partial bleaching, and don't bleach LE to 0 (§8, §12)
- [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168#section-5): ECN's two bits, the codepoints Not-ECT, ECT(1), ECT(0) and CE
- [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462): the MPLS Traffic Class field
- [RFC 2983](https://www.rfc-editor.org/rfc/rfc2983): DiffServ and tunnels; the uniform and pipe models for IP tunnels (§3.1); IPsec tunnels select the inner DSCP at the exit (§5)
- [RFC 8325](https://www.rfc-editor.org/rfc/rfc8325): mapping DSCP to Wi-Fi access categories; the three most significant DSCP bits as the default Layer 2 mapping (§2.3, Going deeper: 64 values onto 8)
- [RFC 791](https://www.rfc-editor.org/rfc/rfc791) and [RFC 1349](https://www.rfc-editor.org/rfc/rfc1349): IP Precedence and Type of Service
- [RFC 8200 §3](https://www.rfc-editor.org/rfc/rfc8200#section-3): the IPv6 header: Version, Traffic Class, Flow Label
- [RFC 2697](https://www.rfc-editor.org/rfc/rfc2697): the single rate Three Color Marker: CIR, CBS, EBS (§2), the two buckets and color-blind and color-aware metering (§3), color as AF drop precedence (§4)
- [RFC 2698](https://www.rfc-editor.org/rfc/rfc2698): the two rate Three Color Marker: PIR, PBS, CIR, CBS (§2) and metering (§3)
- [tc-police(8)](https://man7.org/linux/man-pages/man8/tc-police.8.html): Linux's policer: rate, burst, peakrate, and conform-exceed actions
- [IP_TOS(2const)](https://man7.org/linux/man-pages/man2/IP_TOS.2const.html) and [RFC 3542 §6.5](https://www.rfc-editor.org/rfc/rfc3542#section-6.5): setting the DS byte from an application, IPv4 and IPv6
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-Q tos` sets the whole DS byte of the echo requests
- [RFC 3270](https://www.rfc-editor.org/rfc/rfc3270): E-LSP and L-LSP (§1.2, §1.3), default EXP mapping (§3.2), the pipe, short pipe and uniform models (§2.6), nested LSPs (§2.6.4)
- [RFC 4301 §5.1.2.1](https://www.rfc-editor.org/rfc/rfc4301#section-5.1.2.1): IPsec tunnel mode copies the inner DS field to the outer header and leaves the inner unchanged at the exit
- [ip-tunnel(8)](https://man7.org/linux/man-pages/man8/ip-tunnel.8.html): `tos` / `dsfield`: a fixed outer value or `inherit`
- [RFC 6040 §4](https://www.rfc-editor.org/rfc/rfc6040#section-4): ECN at tunnel entry (normal mode) and the exit's combination table (Figure 4)
