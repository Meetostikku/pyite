# Rates and queues: buckets, schedulers and AQM

`qos-reading-diffserv-classes` explained the class mark a packet carries. This lesson is about
what a router does with it. It covers how a router **measures** a rate, how it **limits** traffic
to one, how it **shares** a busy link between queues and how it keeps those queues **short**. There
are no commands here; the labs `qos-policing-shaping` and `qos-queuing-aqm` put each piece on a
real link.

## Rates: bits, bytes and bursts

Two small traps first:

- Link rates are in **bits** per second, and buffers and bursts are usually in **bytes**. 1 Mbit/s
  is 125,000 bytes per second.
- A link never sends "at 3 Mbit/s". It sends each packet at its full line rate, then is idle. A
  rate is only ever an **average over some time**, and the question is always: over how long?

That's why every rate limit has two numbers: a rate, and a **burst** saying how far ahead of the
average traffic may get.

```show
title: A link never sends at 3 Mbit/s
text: Step through a host on a 1 Gbit/s port averaging 3 Mbit/s.
simplifies: The host's port is assumed to be 1 Gbit/s; three packets stand for a burst.
stage:
  nodes:
    voice: {at: [40, 30], kind: host}
    bulk: {at: [40, 230], kind: host}
    r1: {at: [260, 130], label: customer router}
    isp: {at: [500, 130], label: provider router}
    srv: {at: [720, 130], kind: host, label: server}
  links: [voice-r1, bulk-r1, {r1-isp: 10 Mbit/s}, isp-srv]
tables:
  "bulk's sending, over time":
    columns: [window, sent, average]
    rows: []
simulate:
  - caption: bulk sends a burst of three 1,500-byte packets back to back at its full line rate, 1 Gbit/s. Each takes 12 µs.
    send:
      - {path: [bulk, r1], label: "3 × 1,500 B", color: "#1c7ed6"}
    tables: {"bulk's sending, over time": {set: [[first 36 µs, "4,500 B", 1 Gbit/s]]}}
  - caption: Then it's idle until its next burst. Measured over 12 ms, those 4,500 bytes average 3 Mbit/s.
    tables: {"bulk's sending, over time": {set: [[over 12 ms, "4,500 B", 3 Mbit/s]]}}
  - caption: So a rate is only an average over some time, and every rate limit also needs a burst size, how far ahead of the average traffic may get.
    ports: {r1:bulk: {text: rate + burst, tone: info}}
```

```quiz
question: "How many bytes per second is 1 Mbit/s?"
choices:
  - text: "125,000"
    correct: true
    why: "Rates are in bits, buffers and bursts in bytes; divide by eight."
  - text: "1,000,000"
    why: "That's the bit count; a byte is eight bits."
  - text: "1,048,576"
    why: "Network rates use decimal mega, not binary."
```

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

```show
title: A 1 Mbit/s bucket with a 25,000-byte burst
text: Step through a burst arriving at a full bucket.
simplifies: Packets are all 1,500 bytes; refill is shown at the moments packets arrive.
stage:
  nodes:
    voice: {at: [40, 30], kind: host}
    bulk: {at: [40, 230], kind: host}
    r1: {at: [260, 130], label: customer router}
    isp: {at: [500, 130], label: provider router}
    srv: {at: [720, 130], kind: host, label: server}
  links: [voice-r1, bulk-r1, {r1-isp: 10 Mbit/s}, isp-srv]
tables:
  "bucket (r = 1 Mbit/s = 125 B/ms)":
    columns: [field, value]
    rows:
      - [tokens, "25,000 B (full)"]
simulate:
  - caption: The line was idle, so the bucket is full. A burst of 16 full-size packets arrives at once; each takes 1,500 tokens and conforms.
    send:
      - {path: [bulk, r1, isp], label: "16 × 1,500 B", color: "#2b8a3e"}
    tables: {"bucket (r = 1 Mbit/s = 125 B/ms)": {set: [[tokens, "1,000 B"]]}}
  - caption: The 17th packet arrives at the same instant. 1,000 tokens is fewer than 1,500, so it exceeds and nothing is taken.
    send:
      - {path: [bulk, r1], label: "packet 17", color: "#c92a2a", drop: exceeds}
  - caption: 10 ms later, 1,250 more tokens have dripped in, 2,250 in all. The next packet conforms. From here the long-run rate, not the burst, is the limit.
    tables: {"bucket (r = 1 Mbit/s = 125 B/ms)": {set: [[tokens, "750 B (after taking 1,500)"]]}}
    send:
      - {path: [bulk, r1, isp], label: "packet 18", color: "#2b8a3e"}
```

```quiz
question: "A bucket has rate 2 Mbit/s and burst 50,000 bytes. What's the most that can conform in 200 ms?"
choices:
  - text: "100,000 bytes: 50,000 from the rate (250,000 B/s × 0.2 s) plus the 50,000-byte burst"
    correct: true
    why: "Over any period T, conforming traffic is at most r × T + b."
  - text: "50,000 bytes, the rate's share only"
    why: "A full bucket adds its burst on top of what the rate delivers."
  - text: "400,000 bytes"
    why: "That uses bits for the rate; 2 Mbit/s is 250,000 bytes per second."
```

```quiz
question: "Why must the burst be at least one full-size packet?"
choices:
  - text: "A packet needs as many tokens as it has bytes; a smaller bucket can never hold enough, so large packets never conform"
    correct: true
    why: "The bucket caps tokens at b, so a 1,500-byte packet needs b ≥ 1,500."
  - text: "So the rate averages correctly over one second"
    why: "The long-run rate is set by r; the burst floor is about single packets."
  - text: "Standards require exactly one packet"
    why: "One packet is the minimum; real bursts are usually much larger."
```

### Meters and colors

A **meter** uses buckets to give each packet a color:

| Meter | Buckets | Colors |
|---|---|---|
| single rate, two color | one: Committed Information Rate (CIR) and Committed Burst Size (CBS) | green, red |
| single rate, three color (srTCM, Request for Comments (RFC) 2697) | CIR with CBS, plus an Excess Burst Size (EBS) bucket that catches unused tokens | green, yellow, red |
| two rate, three color (trTCM, RFC 2698) | CIR with CBS, and a Peak Information Rate (PIR) with its own peak burst | green up to CIR, yellow up to PIR, red above |

What happens to each color is policy. Usually green is sent, and red is dropped. Yellow is sent,
but remarked to a higher drop precedence: Assured Forwarding `AF41` becomes `AF42`, which is
dropped first if a queue fills later.

<details class="deeper"><summary>Going deeper: the two three-color meters, rule by rule</summary>

Both RFCs describe the meter as buckets of byte tokens that start full, plus a few lines of rules.
The rules decide the color from whole packets: a packet takes tokens only if the bucket holds enough
for all of it.

**Single rate (RFC 2697 §3).** Two buckets, C (size CBS) and E (size EBS), share one rate, the CIR.
Each new token goes into C; only when C is full does it go into E. A packet of B bytes is green if
C holds B tokens (take them from C). Otherwise it is yellow if E holds B (take them from E).
Otherwise it is red (take nothing). E therefore fills only from tokens the traffic *didn't* use. A
quiet spell earns the right to a larger burst later, but only at the same long-term rate.

**Two rate (RFC 2698 §3).** Two buckets with their own rates. P fills at the PIR up to the Peak
Burst Size (PBS); C fills at the CIR up to CBS. The packet is checked against P first. It is red if
P lacks B tokens. Otherwise it is yellow if C lacks B (take B from P only). Otherwise it is green
(take B from both).

A worked trTCM example: CIR 2 Mbit/s (250 bytes per millisecond), PIR 4 Mbit/s (500 bytes per
millisecond), CBS = PBS = 3,000 bytes, packets of 1,500 bytes:

| Time | Packet | P before | C before | Color | P after | C after |
|---|---|---|---|---|---|---|
| 0 ms | 1 | 3,000 | 3,000 | green | 1,500 | 1,500 |
| 0 ms | 2 | 1,500 | 1,500 | green | 0 | 0 |
| 0 ms | 3 | 0 | 0 | red | 0 | 0 |
| 3 ms | 4 | 1,500 | 750 | yellow | 0 | 750 |
| 6 ms | 5 | 1,500 | 1,500 | green | 0 | 0 |

Both RFCs also define a **color-aware** mode, where a packet that arrives already marked yellow
can't be promoted to green, so a second meter downstream respects the first. And both say an
implementation only has to behave like these rules, not be built from them.

</details>

```show
title: A two-rate three-color meter
text: Step through three packets against a CIR of 2 Mbit/s and a PIR of 4 Mbit/s.
simplifies: The meter's two buckets are summarized as the rate the flow is running at.
stage:
  nodes:
    voice: {at: [40, 30], kind: host}
    bulk: {at: [40, 230], kind: host}
    r1: {at: [260, 130], label: customer router}
    isp: {at: [500, 130], label: provider router}
    srv: {at: [720, 130], kind: host, label: server}
  links: [voice-r1, bulk-r1, {r1-isp: 10 Mbit/s}, isp-srv]
simulate:
  - caption: Running below the CIR, a video packet finds tokens in both buckets. Green, sent as AF41.
    send:
      - {path: [bulk, r1, isp], label: green, color: "#2b8a3e", pdu: {proto: IPv4, DSCP: 34 (AF41), Color: green}}
  - caption: Above the CIR but below the PIR, the committed bucket is empty, the peak bucket isn't. Yellow, sent but remarked AF42.
    send:
      - {path: [bulk, r1, isp], label: yellow, color: "#f08c00", pdu: {proto: IPv4, DSCP: 36 (AF42), Color: yellow}, new: [DSCP]}
  - caption: Above the PIR, both buckets are empty. Red, dropped.
    send:
      - {path: [bulk, r1], label: red, color: "#c92a2a", drop: above PIR}
```

```quiz
question: "In a two-rate three-color meter, what usually happens to a yellow packet?"
choices:
  - text: "It's sent, remarked to a higher drop precedence such as AF42"
    correct: true
    why: "Yellow traffic gets through when there's room and is the first to go if a queue fills later."
  - text: "It's dropped"
    why: "That's the usual treatment for red."
  - text: "It's delayed until tokens arrive"
    why: "A meter colors packets; delaying is what a shaper does."
```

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

**Transmission Control Protocol (TCP) and policers.** A policer drops bursts of packets at once,
with no warning. TCP reads loss as congestion and cuts its window; CUBIC cuts it to 0.7 of what it
was (RFC 9438 §4.6). Then it grows back, overshoots the bucket, loses a burst, and cuts again. That
is the familiar saw-tooth, and throughput falls well below the policed rate if the burst is too
small. A shaper delays instead of dropping, so TCP sees a rising round-trip time and settles
smoothly near the rate.

So a policer's burst must not be too small. There is no standard size, and vendors give their own
guidance. Juniper's Junos documentation, for example, says the burst should allow at least 5 ms of
traffic at the policed interface's full line rate. It should also never be less than 10 times the
Maximum Transmission Unit (MTU) of the policed traffic.

```show
title: The same bucket, two tools, two TCP stories
text: Step through a TCP upload at a provider policing to 10 Mbit/s, then with the customer shaping first.
simplifies: TCP's behavior is reduced to cut-and-grow; the burst is assumed too small for one round trip.
stage:
  nodes:
    voice: {at: [40, 30], kind: host}
    bulk: {at: [40, 230], kind: host}
    r1: {at: [260, 130], label: customer router}
    isp: {at: [500, 130], label: provider router}
    srv: {at: [720, 130], kind: host, label: server}
  links: [voice-r1, bulk-r1, {r1-isp: 10 Mbit/s}, isp-srv]
tables:
  "TCP upload":
    columns: [setup, behavior, throughput]
    rows: []
simulate:
  - caption: The provider polices at its ingress. TCP grows past 10 Mbit/s, the bucket empties and a burst of packets is dropped at once.
    send:
      - {path: [bulk, r1, isp], label: TCP data, color: "#1c7ed6"}
      - {path: [r1, isp], label: burst, color: "#c92a2a", at: 0.6, drop: policed}
    ports: {isp:r1: {text: policer, tone: bad}}
  - caption: CUBIC reads the loss as congestion and cuts its window to 0.7, then grows back and loses again. A saw-tooth, well under the rate.
    tables: {"TCP upload": {set: [[policer only, saw-tooth, about 6 Mbit/s]]}}
  - caption: The customer shapes at r1's egress to just under 10 Mbit/s. Excess waits in r1's queue instead of being dropped.
    ports: {r1:isp: {text: "shaper 9.5 Mbit/s", tone: ok}, isp:r1: {text: policer idle, tone: muted}}
    send:
      - {path: [bulk, r1, isp, srv], label: smooth, color: "#2b8a3e"}
  - caption: TCP sees the round-trip time rise instead of loss and settles near the rate. The provider's policer never fires.
    tables: {"TCP upload": {set: [[shaped first, smooth, about 9.5 Mbit/s]]}}
```

```quiz
question: "A provider polices a customer to 10 Mbit/s and uploads only reach 6. What can the customer change on their own side?"
choices:
  - text: "Shape their outgoing traffic to just under 10 Mbit/s, so it arrives smooth and TCP sees delay instead of bursts of loss"
    correct: true
    why: "Only the provider can change the policer's burst; shaping first means it never fires."
  - text: "Add a policer of their own at 10 Mbit/s"
    why: "Another policer drops bursts the same way."
  - text: "Disable TCP congestion control"
    why: "That would just lose more packets at the policer."
```

```quiz
question: "Where does each tool usually sit?"
choices:
  - text: "Policers where traffic enters (the provider's edge); shapers where it leaves (the customer's uplink)"
    correct: true
    why: "A policer needs no buffer and enforces a contract; a shaper needs a queue and smooths traffic to it."
  - text: "Both at the receiver"
    why: "By the receiver the packets have already crossed the limited link."
  - text: "Shapers at ingress, policers at egress"
    why: "A shaper needs an outgoing queue to hold packets back."
```

## Schedulers: who goes next

When a port has several queues and the link is busy, a **scheduler** chooses which queue sends the
next packet. When the link isn't busy, nothing waits and the scheduler doesn't matter.

Why have more than one queue at all? In December 1985 John Nagle asked a sharper question in
RFC 970: what if a packet switch had **infinite storage** and never had to drop for lack of buffer?
Picture a gateway between a fast local network and a slow long-haul line. One host sends faster than
the line can carry, and everything waits in a single first-in, first-out (FIFO) queue. With endless
memory the queue just grows. Every packet carries a lifetime, the time to live (TTL), and in a long
enough queue packets wait until it has nearly run out.

Nagle showed that under overload such a network with at least two switches **drops every packet**:
whatever leaves the first switch arrives at the next with no lifetime left and is thrown away. It
wasn't only theory. In his own test, an Ethernet feeding a 9600 baud line, 916 IP datagrams piled
up in the switch at peak. More memory is not a cure, which is the point the buffer-sizing section
below comes back to. And in one FIFO, a host that floods hurts every well-behaved host behind it.

His proposal: **replace the one FIFO per outgoing link with one queue per source host, served
round robin**, one packet from each non-empty queue in turn. A host that floods only lengthens its
own queue; everyone else still gets an equal share of the line. The schedulers below refine that
idea: they share a busy link between queues by turns, weighted by packets or bytes.

```show
title: One FIFO against one queue per host
text: Step through a flooding host and a well-behaved host sharing a slow line, first with one FIFO, then with Nagle's round robin.
simplifies: Two hosts and one gateway; RFC 970's proof needs at least two switches in a row, drawn here as the gateway and the far side. The 916 is from Nagle's experiment.
stage:
  nodes:
    flood: {at: [40, 40], kind: host, label: flooding host}
    calm: {at: [40, 220], kind: host, label: well-behaved host}
    gw: {at: [280, 130], label: gateway}
    far: {at: [540, 130], label: next switch}
  links: [flood-gw, calm-gw, {gw-far: 9600 baud}]
simulate:
  - caption: One FIFO. The flooding host sends faster than the 9600 baud line can carry, and the queue grows. In Nagle's test, 916 datagrams queued at peak.
    send:
      - {path: [flood, gw], label: flood ×many, color: "#868e96"}
      - {path: [calm, gw], label: data, color: "#2b8a3e", at: 0.4}
    ports: {gw:far: {text: "FIFO: 916 queued", tone: warn}}
  - caption: Memory never runs out, but time does. Packets leave with almost no TTL left, and the next switch discards them. In Nagle's analysis, once the queue is long enough, every packet is lost, the well-behaved host's too.
    send:
      - {path: [gw, far], label: "TTL 1", color: "#c92a2a", drop: TTL expired}
    ports: {gw:far: {text: "all lost", tone: bad}}
  - caption: Nagle's fix. One queue per source host, served round robin. The flood fills only its own queue; the well-behaved host's packet goes on the next turn.
    send:
      - {path: [calm, gw, far], label: data (its turn), color: "#2b8a3e"}
      - {path: [flood, gw, far], label: flood (its turn), color: "#868e96", at: 0.4}
    ports: {gw:far: {text: "queue per host, round robin", tone: ok}}
  - caption: In the end the line is shared equally between the hosts with packets waiting. Sharing a link by turns is the idea behind every round-robin scheduler that follows.
    ports: {gw:far: {text: "equal shares", tone: ok}}
```

| Scheduler | How it chooses | Good at | Risk |
|---|---|---|---|
| First-In, First-Out (FIFO) | one queue, in order | simple | a bulk flow delays everyone |
| Strict Priority (SP) | always the highest non-empty queue | lowest possible delay for that queue | starves the others if it never empties |
| Weighted Round Robin (WRR) | *w* packets from each queue in turn | simple shares | counts packets, so big packets get more |
| Deficit Round Robin (DRR) | each queue earns a **quantum** of bytes per round | byte-accurate shares, cheaply | a little burstier than Weighted Fair Queuing (WFQ) |
| WFQ | sends the packet that would finish first in an ideal fluid share | the fairest | costly to compute |

**Deficit round robin step by step.** Two queues, quanta 1,500 and 500 bytes, both full of 1,000-byte
packets:

1. Round 1: queue A's deficit becomes 1,500; it sends one packet (500 left). Queue B's becomes 500:
   too little for 1,000, so it sends nothing and keeps the 500.
2. Round 2: A has 2,000, sends two packets (0 left). B has 1,000, sends one (0 left).
3. Over the two rounds A sent 3,000 bytes and B 1,000: the 3 : 1 ratio of the quanta.

Real designs combine them. Voice, marked Expedited Forwarding (`EF`), gets one **strict-priority**
queue, **policed** so it can't starve the rest (RFC 3246 §2.10 asks for exactly that). The other
classes get DRR or WFQ shares. The Ethernet standard for the same idea is **Enhanced Transmission
Selection (ETS)**, defined by the Institute of Electrical and Electronics Engineers (IEEE) in
802.1Qaz. It mixes strict bands and bandwidth-share bands.

**Hierarchies.** Linux's Hierarchy Token Bucket (HTB) gives each class a guaranteed **rate** and a
**ceiling**. A class may borrow unused bandwidth from its parent up to its ceiling, and lends what
it doesn't use. That's how a 100 Mbit/s port is shaped to a 20 Mbit/s contract and then shared
inside it.

```show
title: Deficit round robin, counted by tc
text: Step through a drr scheduler on r1 with quanta of 3,000 and 1,500 bytes, both queues kept full, as tc -s printed it three times, 2.9 s apart.
simplifies: "A throwaway run on qos-queuing-aqm's r1: its bands replaced by two drr classes (video, marked AF41, and everything else). tc prints counters, not single rounds, so the lanes show what each queue sent between samples."
scene:
  - {type: terminal, host: r1, prompt: "#", from: "qos-queuing-aqm, a drr qdisc on r1 eth2, tc -s class show"}
  - type: lanes
    lanes: [{v: "video, 3000 B"}, {u: "upload, 1500 B"}]
    slots: [{t1: first sample}, {t2: "+2.9 s"}, {t3: "+5.8 s"}]
simulate:
  - caption: Each turn, a queue adds its quantum to its deficit counter and sends packets while the counter still covers the next one. The video queue's quantum is twice the upload's.
    run:
      cmd: "tc class show dev eth2 parent 10:"
      out: |
        class drr 10:1 root leaf 101: quantum 3000b
        class drr 10:2 root leaf 102: quantum 1500b
      hl: {quantum 3000b: info, quantum 1500b: info}
  - caption: "Both queues are full (backlog 100p), so both always want to send. deficit is the allowance each queue has left at the moment tc looks."
    run:
      cmd: "tc -s class show dev eth2 parent 10:"
      out: |
        class drr 10:1 root leaf 101: quantum 3000b
         Sent 1442366 bytes 969 pkt (dropped 799, overlimits 0 requeues 0)
         backlog 149000b 100p requeues 0
         deficit 2170b
        class drr 10:2 root leaf 102: quantum 1500b
         Sent 1897304 bytes 1272 pkt (dropped 12, overlimits 0 requeues 0)
         backlog 151400b 100p requeues 0
         deficit 2757b
      hl: {deficit 2170b: info, deficit 2757b: info, 100p: warn}
    pins: {now: t1}
    mark: {v.t1: {text: "deficit 2170 B", tone: info}, u.t1: {text: "deficit 2757 B", tone: info}}
  - caption: "2.9 s later the video queue has sent 978,930 more bytes and the upload 489,022: 2.00 to 1, the ratio of the quanta."
    run:
      cmd: "tc -s class show dev eth2 parent 10:"
      out: |
        class drr 10:1 root leaf 101: quantum 3000b
         Sent 2421296 bytes 1626 pkt (dropped 1410, overlimits 0 requeues 0)
        class drr 10:2 root leaf 102: quantum 1500b
         Sent 2386326 bytes 1595 pkt (dropped 33, overlimits 0 requeues 0)
      hl: {Sent 2421296 bytes: ok, Sent 2386326 bytes: ok}
    pins: {now: t2}
    mark: {v.t2: {text: "+978,930 B", tone: ok}, u.t2: {text: "+489,022 B", tone: ok}}
  - caption: The next 2.9 s give the same split, 964,030 bytes against 482,966. The share is counted in bytes, whatever size the packets are.
    run:
      cmd: "tc -s class show dev eth2 parent 10:"
      out: |
        class drr 10:1 root leaf 101: quantum 3000b
         Sent 3385326 bytes 2273 pkt (dropped 2011, overlimits 0 requeues 0)
        class drr 10:2 root leaf 102: quantum 1500b
         Sent 2869292 bytes 1914 pkt (dropped 46, overlimits 0 requeues 0)
      hl: {Sent 3385326 bytes: ok, Sent 2869292 bytes: ok}
    pins: {now: t3}
    mark: {v.t3: {text: "+964,030 B", tone: ok}, u.t3: {text: "+482,966 B", tone: ok}}
  - caption: "A share is not a cap on what arrives. cam offered 5 Mbit/s of video into its two thirds of a 4 Mbit/s line, and its own queue dropped the excess: 2395 of 5180 packets lost at the receiver."
    run:
      cmd: "iperf3 -u -c 192.168.2.10 -p 5202 -b 5M -t 12 --dscp AF41 | grep receiver"
      out: "[  5]   0.00-12.59  sec  3.85 MBytes  2.56 Mbits/sec  3.041 ms  2395/5180 (46%)  receiver"
      hl: {2395/5180 (46%): warn}
      from: "qos-queuing-aqm, drr run, iperf3 3.17.1 on cam"
```

```quiz
question: "Three DRR queues have quanta 3,000, 1,500 and 1,500 bytes, all always full. What share does each get?"
choices:
  - text: "50 %, 25 % and 25 %"
    correct: true
    why: "DRR shares follow the quanta: 3,000 : 1,500 : 1,500."
  - text: "A third each"
    why: "That's plain round robin with equal packet sizes; DRR weights by quantum."
  - text: "Depends on packet sizes"
    why: "That's WRR's weakness; DRR counts bytes, so sizes don't skew it."
```

```quiz
question: "Why is strict priority for voice always paired with a policer?"
choices:
  - text: "A strict-priority queue that never empties starves every other queue"
    correct: true
    why: "RFC 3246 asks that EF be policed so the rest still get their shares."
  - text: "Voice packets are too large for the queue otherwise"
    why: "Voice packets are small; the risk is their rate, not their size."
  - text: "The scheduler can't find the queue without a policer"
    why: "The scheduler always checks the priority queue first; the policer limits what's in it."
```

<details class="deeper"><summary>Going deeper: how HTB borrows, and its two bursts</summary>

HTB is a tree of token buckets. Every class has two: one at its guaranteed **rate**, one at its
**ceil** (ceiling). When the parent asks for a packet, each class is in one of three states:

| State | Meaning | Can send? |
|---|---|---|
| green | under its own rate | yes, on its own tokens |
| yellow | over its rate, under its ceiling | only by **borrowing** spare tokens from its parent |
| red | over its ceiling | no |

Borrowing goes up the tree. A yellow class asks its parent, which lends only if *it* is under its
own rate or can borrow from its parent in turn. Among classes borrowing at the same time, spare
bandwidth is shared in proportion to their rates. That works because each class's DRR **quantum**
is derived from its rate, which is what HTB's `r2q` setting controls. A class with a lower `prio`
value gets spare bandwidth first.

Each bucket also has a size: `burst` for the rate bucket, `cburst` for the ceiling bucket. A
`cburst` of only one packet keeps the class smooth at the ceiling; a large one lets it send at line
rate for a moment after a quiet spell. Linux picks small defaults from the rate, which is usually
right for shaping.

</details>

## How big should a buffer be?

A queue absorbs bursts, so the link stays busy while senders react. How big should it be? The
classic rule (Villamizar and Song, 1994) is one **bandwidth-delay product**: rate × round-trip time
(RTT). At 1 Gbit/s and 100 ms that's 12.5 megabytes (MB). With many flows sharing a link, their
bursts average out. Appenzeller, Keslassy and McKeown (2004) showed that rate × RTT ÷ √*n* is
enough for *n* flows.

Too much buffer is its own failure: **bufferbloat**. A big queue doesn't drop until it's full; it
just delays. A 1 MB buffer on a 10 Mbit/s uplink holds 800 ms of traffic. One upload fills it,
because TCP sees no loss until it's full. Every other packet, including every voice packet, waits
behind it.

```show
title: A 1 MB FIFO on a 10 Mbit/s uplink
text: Step through one upload filling r1's buffer and a voice packet behind it.
simplifies: The buffer fills in one step; the voice flow is one packet.
stage:
  nodes:
    voice: {at: [40, 30], kind: host}
    bulk: {at: [40, 230], kind: host}
    r1: {at: [260, 130], label: customer router}
    isp: {at: [500, 130], label: provider router}
    srv: {at: [720, 130], kind: host, label: server}
  links: [voice-r1, bulk-r1, {r1-isp: 10 Mbit/s}, isp-srv]
tables:
  "r1: egress queue":
    columns: [field, value]
    rows:
      - [queued, 0 B]
      - [delay it adds, 0 ms]
simulate:
  - caption: An upload starts. TCP keeps growing because nothing is dropped, so the queue grows with it.
    send:
      - {path: [bulk, r1], label: upload, color: "#868e96"}
    tables: {"r1: egress queue": {set: [[queued, 1 MB (full)], [delay it adds, 800 ms]]}}
    ports: {r1:isp: {text: bufferbloat, tone: bad}}
  - caption: 1 MB is 8 Mbit, which takes 0.8 s to send at 10 Mbit/s. A voice packet arriving now waits all of it.
    send:
      - {path: [voice, r1, isp, srv], label: "voice (+800 ms)", color: "#e8590c"}
```

```quiz
question: "A 20 Mbit/s uplink has a 2 MB FIFO. How much delay can the queue add?"
choices:
  - text: "0.8 s: 2 MB is 16 Mbit, which takes 0.8 s at 20 Mbit/s"
    correct: true
    why: "Queue delay is queue size divided by the rate it drains at."
  - text: "0.1 s"
    why: "That forgets to convert bytes to bits."
  - text: "None, as long as nothing is dropped"
    why: "A full queue that never drops is exactly bufferbloat."
```

## Active queue management

Tail drop (drop only when full) keeps queues full. **Active Queue Management** (AQM) drops or marks
early, so TCP slows down while the queue is still short:

| AQM | Watches | Idea |
|---|---|---|
| Random Early Detection (RED, Floyd and Jacobson 1993) | average queue length | between a minimum and a maximum threshold, drop with a rising probability |
| Controlled Delay (CoDel, RFC 8289) | how long each packet waited | if the shortest wait stayed above a **target** (5 ms) for a whole **interval** (100 ms), drop, and drop faster until it falls |
| Flow Queue CoDel (fq_codel, RFC 8290) | per-flow queues | hashes flows into queues (1,024 by default), serves them DRR-style, runs CoDel in each |
| Proportional Integral controller Enhanced (PIE, RFC 8033) | estimated queue delay | adjusts a drop probability towards a target delay (15 ms in RFC 8033's defaults) |

RED needs tuning to each link, and most links never got it. CoDel's insight is that delay, not
length, is what hurts, and that a good queue drains within a round trip: a queue that never drops
below the target is a standing queue, not a burst.

```show
title: CoDel drops on delay, not length
text: Step through CoDel at r1 with its defaults, target 5 ms and interval 100 ms.
simplifies: CoDel's control law, dropping faster each time, is shown as one extra drop.
stage:
  nodes:
    voice: {at: [40, 30], kind: host}
    bulk: {at: [40, 230], kind: host}
    r1: {at: [260, 130], label: customer router}
    isp: {at: [500, 130], label: provider router}
    srv: {at: [720, 130], kind: host, label: server}
  links: [voice-r1, bulk-r1, {r1-isp: 10 Mbit/s}, isp-srv]
tables:
  "r1: CoDel":
    columns: [field, value]
    rows:
      - [shortest wait, 2 ms]
      - [state, not dropping]
simulate:
  - caption: A burst arrives and drains within a round trip. The shortest wait dips below 5 ms, so CoDel does nothing. That's a good queue.
    send:
      - {path: [bulk, r1, isp], label: burst, color: "#1c7ed6"}
  - caption: A bulk upload builds a standing queue. The shortest wait has stayed above 5 ms for a whole 100 ms.
    tables: {"r1: CoDel": {set: [[shortest wait, 40 ms (for 100 ms)]]}}
    ports: {r1:isp: {text: standing queue, tone: warn}}
  - caption: CoDel drops one packet, and if the wait stays high, drops the next one sooner. TCP slows down while the queue is still short.
    send:
      - {path: [bulk, r1], label: upload, color: "#c92a2a", drop: CoDel}
    tables: {"r1: CoDel": {set: [[shortest wait, 5 ms], [state, dropping · then stops]]}}
  - caption: With fq_codel each flow has its own queue, served DRR-style, so voice waits for its own packets, not the upload's.
    send:
      - {path: [voice, r1, isp, srv], label: voice, color: "#2b8a3e"}
```

```show
title: CoDel on r1, as tc -s printed it
text: Step through codel on qos-queuing-aqm's best-effort band while pc uploads, sampled every 3 s.
simplifies: "A throwaway run: band 10:3's queue replaced by codel with its defaults. The marks and the qdisc's settings line are trimmed after the first step."
scene: {type: terminal, host: r1, prompt: "#", from: "qos-queuing-aqm, codel on r1 eth2 parent 10:3, tc -s qdisc"}
simulate:
  - caption: "codel's defaults: it aims to keep each packet's wait under 5 ms (target), judged over 100 ms (interval). The limit of 1000 packets is only a backstop."
    run:
      cmd: tc qdisc show dev eth2 parent 10:3
      out: "qdisc codel 13: parent 10:3 limit 1000p target 5ms interval 100ms"
      hl: {target 5ms: info, interval 100ms: info}
  - caption: "Upload running. The last packet waited 9.88 ms (ldelay), over the target, and codel is in its dropping state: it has dropped 17 packets, and the next drop is due in 80.9 ms unless the wait falls first."
    run:
      cmd: tc -s qdisc show dev eth2 parent 10:3
      out: |
         Sent 1882977 bytes 1256 pkt (dropped 17, overlimits 0 requeues 0)
         backlog 4542b 3p requeues 0
          count 1 lastcount 1 ldelay 9.88ms dropping drop_next 80.9ms
          maxpacket 1514 ecn_mark 0 drop_overlimit 0
      hl: {ldelay 9.88ms: warn, dropping: warn, backlog 4542b 3p: info}
  - caption: "The queue never grows long: 3 packets waiting, not hundreds. codel judges the wait, not the length, so its drops come long before the 1000-packet limit (drop_overlimit 0)."
    run: {hl: {"drop_overlimit 0": ok}}
  - caption: "3 s later: 26 dropped, the wait near the target at 6.52 ms, and not dropping for now."
    run:
      cmd: tc -s qdisc show dev eth2 parent 10:3
      out: |
         Sent 3358341 bytes 2238 pkt (dropped 26, overlimits 0 requeues 0)
          count 1 lastcount 1 ldelay 6.52ms drop_next 0us
      hl: {dropped 26: warn, ldelay 6.52ms: info}
  - caption: "When the upload ends, 44 drops in all, and TCP resent 44 segments: each drop was a signal to slow down. A ping during the upload averaged 29.8 ms, about 10 ms more than the idle line's 20 ms."
    run:
      cmd: "iperf3 -c 192.168.2.10 -t 12 -b 10M -i 2 & sleep 3; ping -c 20 -i 0.3 192.168.2.10 | tail -1"
      out: |
        [  5]   0.00-12.00  sec  5.50 MBytes  3.84 Mbits/sec   44             sender
        rtt min/avg/max/mdev = 25.963/29.760/33.964/2.441 ms
      hl: {"   44 ": warn, 25.963/29.760/33.964: ok}
      from: "qos-queuing-aqm, codel run, iperf3 3.17.1 and ping on pc"
```

```quiz
question: "Why does CoDel watch how long packets waited rather than how many are queued?"
choices:
  - text: "Delay is what applications feel, and a target in milliseconds works on any link without tuning"
    correct: true
    why: "The same packet count means very different delays at different rates and packet sizes."
  - text: "Counting packets is too expensive"
    why: "Counting is cheap; RED does it. The problem is choosing thresholds."
  - text: "Packets in the queue can't be counted"
    why: "They can; length just doesn't say how long anyone waits."
```

<details class="deeper"><summary>Going deeper: fq_codel as Linux ships it</summary>

On Linux, fq_codel is a queuing discipline set with `tc`, and its manual page lists the defaults a
lab starts from:

| Parameter | Default | What it does |
|---|---|---|
| `flows` | 1,024 | hash buckets that flows are sorted into; two flows can share one |
| `quantum` | 1,514 bytes | each flow queue's DRR quantum: an Ethernet MTU plus the 14-byte header |
| `target` | 5 ms | CoDel's target, per flow queue |
| `interval` | 100 ms | CoDel's interval; should be about the worst round trip through the bottleneck |
| `limit` | 10,240 packets | hard limit for the whole qdisc; beyond it, arrivals are dropped |
| `memory_limit` | 32 MB | byte limit; whichever of the two limits is lower applies |
| `ecn` | on | mark packets that are capable of Explicit Congestion Notification (ECN) instead of dropping them (plain `codel` defaults to off) |

Two details follow from the table. Because each flow has its own queue served in turn, a sparse
flow like a voice call or a ping doesn't wait behind a bulk upload's queue, only for its own turn
in the round.
And newer flows are served before older ones, so a flow that has just started sending gets its
first packets out quickly.

</details>

<details class="deeper"><summary>Going deeper: CoDel's control law and RED's knobs, step by step</summary>

**CoDel (RFC 8289).** For every packet, CoDel measures the **sojourn time**: how long it sat in the
queue. As long as the smallest sojourn time seen in the last **interval** (100 ms) is below the
**target** (5 ms), nothing happens; a burst that drains quickly is left alone. Once the minimum has
stayed above target for a whole interval, CoDel enters its dropping state:

| Drop number | Next drop after | Worked out |
|---|---|---|
| 1 | 100 ms | interval ÷ √1 |
| 2 | 70.7 ms | interval ÷ √2 |
| 3 | 57.7 ms | interval ÷ √3 |
| 4 | 50 ms | interval ÷ √4 |
| 10 | 31.6 ms | interval ÷ √10 |

Dropping speeds up gently (the **control law**, interval ÷ √count) because one drop halves only one
TCP flow; with many flows, more drops are needed before the queue shrinks. As soon as a packet's
sojourn time falls below target, CoDel leaves the dropping state. With ECN (next section), every
"drop" is a mark instead.

**RED (Floyd and Jacobson).** RED keeps an exponentially weighted moving average of the queue
length. It uses a small weight such as 0.002, so a short burst barely moves the average. RED has
three knobs: a minimum threshold, a maximum threshold, and a maximum probability `max_p`:

- Below the minimum, nothing is dropped.
- Between the two, the drop probability rises linearly from 0 to `max_p`.
- Above the maximum, everything is dropped. In "gentle" RED, the probability instead rises from
  `max_p` to 1 between the maximum and twice the maximum.
 The right thresholds depend on the link rate, the round-trip time and the number of flows,
which is why RED is hard to tune well.

</details>

## Explicit Congestion Notification

Dropping is a crude signal: the packet is lost and must be sent again. **Explicit Congestion
Notification** (ECN, RFC 3168) lets an AQM **mark** a packet instead. The mark goes in the two low
bits of the Differentiated Services (DS) byte:

| Bits | Meaning |
|---|---|
| `00` | Not ECN-Capable Transport: the sender doesn't understand marks, so drop it |
| `10` | ECT(0): ECN-capable |
| `01` | ECT(1): ECN-capable; now used by Low Latency, Low Loss and Scalable throughput (L4S) |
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

The receiver echoes the mark back with the ECN-Echo (ECE) flag in its acknowledgments (ACKs). The
sender sets Congestion Window Reduced (CWR) once it has slowed down (RFC 3168 §6.1).

Both ends agree to use ECN in the TCP handshake. Linux by default accepts ECN when the other side
asks, but doesn't ask itself. **L4S** (RFC 9330) builds on ECT(1): senders that react to every mark
in proportion get a separate, very shallow queue.

```show
title: A mark instead of a drop
text: Step through ECN on a TCP connection from bulk to server.
simplifies: Both ends negotiated ECN in the handshake; r1 runs an AQM that marks.
stage:
  nodes:
    voice: {at: [40, 30], kind: host}
    bulk: {at: [40, 230], kind: host}
    r1: {at: [260, 130], label: customer router}
    isp: {at: [500, 130], label: provider router}
    srv: {at: [720, 130], kind: host, label: server}
  links: [voice-r1, bulk-r1, {r1-isp: 10 Mbit/s}, isp-srv]
simulate:
  - caption: bulk sends data with ECT(0), meaning it understands ECN.
    send:
      - {path: [bulk, r1], label: "data ECT(0)", color: "#1c7ed6", pdu: {proto: IPv4 TCP, ECN: 10 (ECT 0)}}
  - caption: r1's queue is above target. Instead of dropping, its AQM sets Congestion Experienced.
    send:
      - {path: [r1, isp, srv], label: "data CE", color: "#f08c00", pdu: {proto: IPv4 TCP, ECN: 11 (CE)}, new: [ECN]}
    ports: {r1:isp: {text: mark not drop, tone: info}}
  - caption: The server echoes it with the ECE flag on its acknowledgment.
    send:
      - {path: [srv, isp, r1, bulk], label: ACK ECE, color: "#2b8a3e", pdu: {proto: TCP, Flags: ACK ECE}}
  - caption: bulk cuts its window as if a packet were lost, but nothing was lost, and says so with CWR on its next data.
    send:
      - {path: [bulk, r1, isp, srv], label: "data CWR", color: "#1c7ed6", pdu: {proto: TCP, Flags: CWR, ECN: 10 (ECT 0)}}
```

```quiz
question: "What does an ECN mark tell the sender, and what does it save?"
choices:
  - text: "Slow down as if a packet were lost, without the packet being lost and resent"
    correct: true
    why: "The router sets CE in the two low DS bits; the receiver echoes ECE and the sender reacts."
  - text: "Resend the marked packet"
    why: "Nothing was lost, so nothing is resent."
  - text: "Raise the packet's priority"
    why: "ECN bits are about congestion, separate from the DSCP class."
```

## What goes wrong, and how you'd see it

| Symptom | Likely cause | Seen as |
|---|---|---|
| throughput well under the contracted rate, with a saw-tooth | a policer with too little burst | drops counted on the policer |
| hundreds of milliseconds of delay under load | bufferbloat: a big FIFO | a ping rising during an upload |
| one class gets nothing | a strict-priority queue with no limit | its queue's drop counter climbing |
| shares don't match the design | weights in packets with mixed sizes, or the wrong queue | per-queue byte counters |

```show
title: One class gets nothing
text: Step through a strict-priority queue with no limit.
simplifies: The voice host is drawn sending a misconfigured flood marked EF.
stage:
  nodes:
    voice: {at: [40, 30], kind: host}
    bulk: {at: [40, 230], kind: host}
    r1: {at: [260, 130], label: customer router}
    isp: {at: [500, 130], label: provider router}
    srv: {at: [720, 130], kind: host, label: server}
  links: [voice-r1, bulk-r1, {r1-isp: 10 Mbit/s}, isp-srv]
tables:
  "r1 queue counters":
    columns: [queue, sent, dropped]
    rows:
      - [priority, "0", "0"]
      - [best effort, "0", "0"]
simulate:
  - caption: Something in the priority queue sends at full speed, and no policer limits it.
    send:
      - {path: [voice, r1, isp], label: EF flood, color: "#c92a2a"}
    tables: {"r1 queue counters": {set: [[priority, climbing, "0"]]}}
  - caption: The scheduler always serves the non-empty priority queue first, so best effort is never served. Its drop counter climbs.
    send:
      - {path: [bulk, r1], label: web, color: "#868e96", drop: starved}
    tables: {"r1 queue counters": {set: [[best effort, "0", climbing]]}}
```

```quiz
question: "Throughput sits well under the contracted rate with a saw-tooth, and a policer shows drops. What's the likely fix?"
choices:
  - text: "A larger policer burst, about a round trip's worth at the rate, or shaping before the policer"
    correct: true
    why: "Too small a burst drops whole bursts and sends TCP into repeated cuts."
  - text: "A bigger FIFO buffer at the receiver"
    why: "The drops happen at the policer, which has no buffer."
  - text: "Turning off ECN"
    why: "Policers drop rather than mark; ECN isn't involved."
```

## Seen in a running lab

The two labs that follow this lesson run every mechanism with Linux traffic control (`tc`), whose
counters show the ideas above as numbers.

**A policer's verdicts.** In `qos-policing-shaping`, `r2` polices an upload to 4 Mbit/s with a
4-kilobyte burst; its counters show how much conformed and how much was dropped:

```text
pc# iperf3 -c 192.168.2.10 -t 8 -b 10M | grep -E 'sender|receiver'
[  5]   0.00-8.00   sec   896 KBytes   917 Kbits/sec  127             sender
[  5]   0.00-8.02   sec   768 KBytes   784 Kbits/sec                  receiver

r2# tc -s filter show dev eth1 ingress
filter protocol all pref 10 matchall chain 0
filter protocol all pref 10 matchall chain 0 handle 0x1
  not_in_hw (rule hit 778)
	action order 1:  police 0x1 rate 4Mbit burst 4Kb mtu 2Kb action drop overhead 0b
	ref 1 bind 1  installed 9 sec used 0 sec firstused 8 sec
	Action statistics:
	Sent 1135667 bytes 778 pkt (dropped 128, overlimits 128 requeues 0)
	backlog 0b 0p requeues 0
```

The `police` line is the token bucket: refill rate 4 Mbit/s, bucket size 4 KB, and `action drop` for
packets that find it empty. `Sent` counts every packet the policer saw; 128 of the 778 were over the
limit (`overlimits`) and dropped. The upload reached 0.78 Mbit/s at the receiver, far below the
4 Mbit/s contract. TCP had to retransmit 127 segments (`Retr`). Part 2 makes the bucket 16 KB:

```text
pc# iperf3 -c 192.168.2.10 -t 8 -b 10M | grep -E 'sender|receiver'
[  5]   0.00-8.00   sec  3.62 MBytes  3.80 Mbits/sec  121             sender
[  5]   0.00-8.02   sec  3.50 MBytes  3.66 Mbits/sec                  receiver

r2# tc -s filter show dev eth1 ingress
...
	action order 1:  police 0x2 rate 4Mbit burst 16Kb mtu 2Kb action drop overhead 0b
...
	Sent 4065477 bytes 2730 pkt (dropped 122, overlimits 122 requeues 0)
...
```

Same rate, four times the burst, and the upload jumps to 3.66 Mbit/s. The drop count hardly changed
(122 against 128): TCP still probes until it loses a packet, and the policer is what tells it where
the limit is. What changed is that most of TCP's bursts now fit in the bucket.

**fq_codel at work.** In `qos-queuing-aqm`, Part 4 suggests replacing the best-effort class's RED
with `fq_codel` (`tc qdisc replace dev eth2 parent 10:3 handle 15: fq_codel`). Then `pc` pings
`server` during its own upload:

```text
pc# iperf3 -c 192.168.2.10 -t 8 -b 10M | grep -E "sender|receiver" & sleep 3; ping -c 10 -i 0.3 192.168.2.10 | tail -1; wait
rtt min/avg/max/mdev = 20.890/22.470/27.021/1.655 ms
[  5]   0.00-8.00   sec  3.88 MBytes  4.06 Mbits/sec   29             sender
[  5]   0.00-8.02   sec  3.50 MBytes  3.66 Mbits/sec                  receiver

r1# tc -s qdisc show dev eth2 parent 10:3
qdisc fq_codel 15: parent 10:3 limit 10240p flows 1024 quantum 1514 target 5ms interval 100ms memory_limit 32Mb ecn drop_batch 64
 Sent 3984770 bytes 2662 pkt (dropped 30, overlimits 0 requeues 0)
 backlog 0b 0p requeues 0
  maxpacket 1514 drop_overlimit 0 new_flow_count 19 ecn_mark 0
  new_flows_len 1 old_flows_len 1
```

The first line shows the defaults: 1,024 flow queues, a 1,514-byte quantum, CoDel's 5 ms target and
100 ms interval, and `ecn` (mark rather than drop when the flow supports it). Reading the counters:

- `pc` doesn't ask for ECN here (`net.ipv4.tcp_ecn = 2`, Linux's default: accept ECN when the other
  end asks, never ask). So CoDel dropped 30 packets, and TCP retransmitted 29.
- `drop_overlimit 0` means none of those were overflow drops; all were CoDel's.
- The ping kept close to the idle 20 ms because it hashed to its own flow queue.
- `new_flow_count` counts how often a queue entered the new-flows list. The ping's sparse packets
  do that again and again.

Now the same run with `net.ipv4.tcp_ecn=1` on `pc` (and a fresh `fq_codel`, so the counters start at
zero):

```text
pc# iperf3 -c 192.168.2.10 -t 8 -b 10M | grep -E "sender|receiver" & sleep 3; ping -c 10 -i 0.3 192.168.2.10 | tail -1; wait
rtt min/avg/max/mdev = 21.810/22.844/24.103/0.778 ms
[  5]   0.00-8.00   sec  3.62 MBytes  3.80 Mbits/sec    0             sender
[  5]   0.00-8.02   sec  3.62 MBytes  3.79 Mbits/sec                  receiver

r1# tc -s qdisc show dev eth2 parent 10:3
...
 Sent 4013836 bytes 2680 pkt (dropped 0, overlimits 0 requeues 0)
...
  maxpacket 1514 drop_overlimit 0 new_flow_count 18 ecn_mark 30
...
```

The same 30 congestion signals now arrive as `ecn_mark 30` instead of drops: nothing was dropped,
TCP retransmitted nothing, and the upload delivered slightly more.

```show
title: The lab runs, counter by counter
text: Step through the outputs above, from the policer's verdicts to fq_codel's marks.
simplifies: Outputs cut to the lines the text reads; the fq_codel run's grep is shortened to the sender line it prints.
scene: {type: terminal, host: "pc, r1 and r2", prompt: "#", from: "qos-policing-shaping and qos-queuing-aqm, iperf3 and tc -s (outputs above)"}
simulate:
  - caption: A 4 Mbit/s policer with a 4 KB bucket. The receiver gets 784 kbit/s, and TCP resent 127 segments.
    run:
      cmd: "iperf3 -c 192.168.2.10 -t 8 -b 10M | grep -E 'sender|receiver'"
      out: |
        [  5]   0.00-8.00   sec   896 KBytes   917 Kbits/sec  127             sender
        [  5]   0.00-8.02   sec   768 KBytes   784 Kbits/sec                  receiver
      hl: {784 Kbits/sec: bad, "127": warn}
  - caption: The policer's own counters. 128 of the 778 packets it saw found the bucket empty and were dropped.
    run:
      cmd: tc -s filter show dev eth1 ingress
      out: |
        	action order 1:  police 0x1 rate 4Mbit burst 4Kb mtu 2Kb action drop overhead 0b
        	Sent 1135667 bytes 778 pkt (dropped 128, overlimits 128 requeues 0)
      hl: {burst 4Kb: info, dropped 128: bad}
  - caption: Four times the burst. The upload jumps to 3.66 Mbit/s, and the drops hardly change (122). Most bursts now fit.
    run:
      cmd: "iperf3 -c 192.168.2.10 -t 8 -b 10M | grep -E 'sender|receiver'"
      out: |
        [  5]   0.00-8.00   sec  3.62 MBytes  3.80 Mbits/sec  121             sender
        [  5]   0.00-8.02   sec  3.50 MBytes  3.66 Mbits/sec                  receiver
      hl: {3.66 Mbits/sec: ok}
  - caption: A queue that drops by delay, not length (fq_codel), on the best-effort band. The ping during the upload stays near the idle 20 ms; its drops made TCP resend 29.
    run:
      cmd: "iperf3 -c 192.168.2.10 -t 8 -b 10M | grep sender & sleep 3; ping -c 10 -i 0.3 192.168.2.10 | tail -1"
      out: |
        rtt min/avg/max/mdev = 20.890/22.470/27.021/1.655 ms
        [  5]   0.00-8.00   sec  3.88 MBytes  4.06 Mbits/sec   29             sender
      hl: {20.890/22.470/27.021: ok, "   29 ": warn}
  - caption: "On r1: 30 packets dropped, none of them because the queue was full (drop_overlimit 0), and no congestion marks (ecn_mark 0), since pc didn't ask for them."
    run:
      cmd: tc -s qdisc show dev eth2 parent 10:3
      out: |
         Sent 3984770 bytes 2662 pkt (dropped 30, overlimits 0 requeues 0)
          maxpacket 1514 drop_overlimit 0 new_flow_count 19 ecn_mark 0
      hl: {dropped 30: warn, drop_overlimit 0: ok, ecn_mark 0: muted}
  - caption: With congestion marks turned on in pc (tcp_ecn = 1) and a fresh fq_codel, the same 30 signals arrive as marks. Nothing dropped, nothing resent.
    run:
      cmd: tc -s qdisc show dev eth2 parent 10:3
      out: |
         Sent 4013836 bytes 2680 pkt (dropped 0, overlimits 0 requeues 0)
          maxpacket 1514 drop_overlimit 0 new_flow_count 18 ecn_mark 30
      hl: {ecn_mark 30: ok, dropped 0: ok}
```

## Check your understanding

1. A token bucket has a rate of 2 Mbit/s and a burst of 50,000 bytes. What's the most that can
   conform in 200 ms?

   <details class="deeper"><summary>Answer</summary>

   2 Mbit/s is 250,000 bytes per second, so 50,000 bytes in 200 ms; plus the 50,000-byte burst gives
   100,000 bytes, an average of 4 Mbit/s over that 200 ms.

   </details>

2. A provider polices a customer to 10 Mbit/s and the customer's uploads only reach 6. What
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

- John Nagle, ["On Packet Switches With Infinite Storage"](https://www.rfc-editor.org/rfc/rfc970), RFC 970, December 1985: infinite storage still congests; FIFO with finite lifetime drops all packets under overload; 916 datagrams queued in the Ethernet-to-9600-baud test; one queue per source host served round robin (Schedulers: who goes next)
- [RFC 2697](https://www.rfc-editor.org/rfc/rfc2697) and [RFC 2698](https://www.rfc-editor.org/rfc/rfc2698): single-rate and two-rate three-color markers; the metering rules, color-blind and color-aware, buckets starting full (§3 of each, Going deeper: the two three-color meters)
- [tc-fq_codel(8)](https://man7.org/linux/man-pages/man8/tc-fq_codel.8.html): defaults for limit, memory_limit, flows, target, interval, quantum; ECN on by default; newer flows served first (Going deeper: fq_codel as Linux ships it)
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246): Expedited Forwarding, and policing it (§2.10)
- [Juniper Junos, "Determining Proper Burst Size for Traffic Policers"](https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/policer-mx-m120-m320-burstsize-determining.html): at least 5 ms at line rate, at least 10 × MTU (TCP and policers)
- [RFC 9438](https://www.rfc-editor.org/rfc/rfc9438): CUBIC, the multiplicative decrease (§4.6)
- [RFC 7567](https://www.rfc-editor.org/rfc/rfc7567): the IETF's AQM recommendations
- [RFC 8289](https://www.rfc-editor.org/rfc/rfc8289): CoDel; its target, interval and control law `interval / sqrt(count)` (§3.3, §4, §5.6, Going deeper: CoDel and RED)
- [RFC 8290](https://www.rfc-editor.org/rfc/rfc8290): fq_codel
- [RFC 8033](https://www.rfc-editor.org/rfc/rfc8033): PIE
- [RFC 3168](https://www.rfc-editor.org/rfc/rfc3168): ECN; ECE and CWR (§6.1)
- [RFC 9330](https://www.rfc-editor.org/rfc/rfc9330): the L4S architecture
- M. Shreedhar and G. Varghese, "Efficient Fair Queuing using Deficit Round Robin", SIGCOMM 1995
- S. Floyd and V. Jacobson, "Random Early Detection Gateways for Congestion Avoidance", IEEE/ACM Transactions on Networking, 1993
- C. Villamizar and C. Song, "High Performance TCP in ANSNET", ACM SIGCOMM Computer Communication Review, 1994: the one-bandwidth-delay-product buffer rule
- G. Appenzeller, I. Keslassy and N. McKeown, "Sizing Router Buffers", SIGCOMM 2004
- IEEE 802.1Q, the Enhanced Transmission Selection clause (formerly 802.1Qaz)
- [tc-htb(8)](https://man7.org/linux/man-pages/man8/tc-htb.8.html) and [Linux kernel `net/sched/sch_htb.c`](https://github.com/torvalds/linux/blob/master/net/sched/sch_htb.c): can-send / may-borrow / can't-send modes, quantum = rate ÷ `r2q`, lower `prio` first (Going deeper: HTB borrowing)
- [Sally Floyd: RED parameters](https://www.icir.org/floyd/REDparameters.txt) and [the gentle variant of RED](https://www.icir.org/floyd/red/gentle.html): `w_q` around 0.002; gentle RED from `max_p` to 1 between `maxthresh` and twice it (Going deeper: CoDel and RED)
