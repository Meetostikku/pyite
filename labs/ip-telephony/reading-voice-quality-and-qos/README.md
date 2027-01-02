# Voice quality and QoS: DSCP markings, priority queuing and RTCP metrics

## Introduction

**The problem.** A single G.711 Voice over IP (VoIP) phone call uses only 87.2 kbit/s at Layer 2—a tiny slice of a
100 Mbit/s or gigabit link. Yet one person uploading a large backup over a branch Wide Area Network
(WAN) can ruin every call in the building in seconds.

**What QoS is.** Why? Because small Real-time Transport Protocol (RTP) voice packets get trapped behind 1,500-byte
Transmission Control Protocol (TCP) packets in router queues. **Quality of Service (QoS)** fixes
that in three steps: tag voice packets with **Differentiated Services (DiffServ)** markings, give
them a capped express lane at every bottleneck, and stop untrusted devices from spoofing those
tags. Meanwhile, **RTP Control Protocol (RTCP)** reports measure call health in flight so you can
spot trouble before users complain.

**Where it came from.** The `voip-reading-voice-over-ip-basics` lesson told how packet voice began
and set out the 150 ms delay budget this lesson protects. The first section here tells why the
Internet chose marking at the edge over a reservation per call. The standards behind it were written
over about a decade:

- **RSVP.** The applicability statement of the Resource Reservation Protocol (RSVP), Request for
  Comments (RFC) 2208, dates from September 1997 ([RFC
  2208](https://www.rfc-editor.org/rfc/rfc2208.html)).
- **DiffServ.** The architecture (RFC 2475) and the DS field (RFC 2474) both came out in
  December 1998. RFC 2474 is by Kathleen Nichols, Steven Blake, Fred Baker and David Black ([RFC
  2474](https://www.rfc-editor.org/rfc/rfc2474.html)).
- **Expedited Forwarding.** Van Jacobson, Kathleen Nichols and Kedarnath Poduri defined it in June
  1999 as RFC 2598 ([RFC 2598](https://www.rfc-editor.org/rfc/rfc2598.html)). RFC 3246 (B. Davie and
  others, March 2002) replaced that first definition, mainly to add a more rigorous, mathematical
  definition of EF's behavior ([RFC 3246 §1.1](https://www.rfc-editor.org/rfc/rfc3246.html#section-1.1)).
- **The service classes.** RFC 4594 (August 2006) is by Jozef Babiarz and Kwok Ho Chan of Nortel
  Networks and Fred Baker of Cisco Systems ([RFC
  4594](https://www.rfc-editor.org/rfc/rfc4594.html)).

**Where this lesson fits.** This is the sixth reading of the IP telephony module, after
`voip-reading-nat-traversal`; the next is `voip-reading-pbx-trunks-and-numbering`. The
`voip-qos-marking` and `voip-qos-priority-queue` labs mark voice and give it a priority lane on a
real router, and `voip-rtp-quality-jitter-and-loss` measures what loss and jitter do to a call.

## Before you start

- The Voice over IP basics reading: how a call becomes 20 ms packets, the 150 ms one-way delay
  budget, jitter and the jitter buffer, packet loss concealment, and a first look at MOS and the
  E-model.
- From networking: a router holds packets in a queue when a link is busy, and a VLAN tag is an extra
  Ethernet header field that separates networks on one cable.
- The names SIP (the protocol that sets calls up) and RTCP (the reports that phones send about the
  audio they receive).

## DSCP markings for voice and signaling

**The problem.** A router forwarding 50,000 packets per second cannot open every User Datagram
Protocol (UDP) payload to guess which packets are phone calls and which are file backups. It needs
a simple label in the Internet Protocol (IP) header.

**The fix.** **Differentiated Services Code Point (DSCP)** is a 6-bit field in the IP header
(Request for Comments (RFC) 2474) that names each packet's forwarding class. At Layer 2, an
Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual LAN (VLAN) tag carries a
matching 3-bit **Priority Code Point (PCP)**.

**Why a label and not a reservation.** An earlier approach to guaranteed quality worked the other
way round. With the Resource Reservation Protocol (RSVP), each call would reserve its own bandwidth
in every router on its path. RSVP's applicability statement, RFC 2208, set out the cost: the work
and memory a router spends grow with the number of separate reservations, and many small
reservations on a fast link may easily overtax its routers. Their advice was not to deploy RSVP on
high-bandwidth backbones yet, and to aggregate flows at the edge instead.

The DiffServ architecture (RFC 2475) made that the rule: **classify and mark packets at the
network's edge, and let every router inside treat each class the same way, with no per-call state in
the core.** A router reads a few bits, not a list of calls.

Voice's class came next: Expedited Forwarding (first defined in RFC 2598), a class meant to feel to
the endpoints like a virtual leased line. Its authors' reasoning: queues arise only when traffic
arrives faster than it leaves, so **keep the class's arrival rate below its departure rate at every
hop**. RFC 3246, which replaced it, kept that intent, packets that usually meet short or empty
queues, and added that excess EF traffic must be rate limited and dropped. That is why the priority
queue later in this lesson comes with a **policer**, a rate limiter that drops whatever exceeds its
limit.

```show
title: "From one reservation per call to one mark per class"
text: Step through RSVP's per-call state piling up in a core router, then DiffServ marking at the edge and EF's rate rule.
simplifies: Three calls stand for thousands; one edge and one core router stand for a provider's network, and RSVP's messages are reduced to one reservation per call.
stage:
  nodes:
    phones: {at: [40, 120], kind: phone, label: many calls}
    edge: {at: [260, 120], kind: router, label: edge router}
    core: {at: [480, 120], kind: router, label: core router}
    far: {at: [700, 120], kind: router, label: far edge}
  links: [phones-edge, edge-core, {core-far: backbone}]
tables:
  "core router: state it keeps":
    columns: [scheme, entries, per new call]
    rows: []
simulate:
  - caption: "With RSVP, each call reserves bandwidth hop by hop, and the core router keeps a reservation for every call that crosses it."
    send:
      - {path: [phones, edge, core, far], label: "reserve: call 1", color: "#e8590c"}
      - {path: [phones, edge, core, far], label: "reserve: call 2", color: "#e8590c", at: 0.4}
      - {path: [phones, edge, core, far], label: "reserve: call 3", color: "#e8590c", at: 0.8}
    tables: {"core router: state it keeps": {set: [[RSVP, "one per call", "+1 entry"]]}}
  - caption: "On a fast backbone carrying thousands of calls, that state grows with every call. RFC 2208 (1997) advised against RSVP on high-bandwidth backbones."
    ports: {core:far: {text: state overload, tone: bad}}
  - caption: "DiffServ (1998): the edge router marks each voice packet EF, and the core keeps no per-call state, just one queue per class."
    ports: {core:far: {text: per class, tone: ok}}
    send:
      - {path: [phones, edge], label: voice, color: "#1c7ed6"}
      - {path: [edge, core, far], label: "voice · EF", color: "#2b8a3e", at: 0.5}
    tables: {"core router: state it keeps": {set: [[DiffServ, "a few classes", "nothing new"]]}}
  - caption: "Expedited Forwarding (1999, revised 2002): EF traffic must arrive slower than it can leave, so its queue stays short or empty; the edge polices EF and drops the excess."
    ports: {edge:core: {text: EF policed, tone: info}}
```

**Why the numbers look the way they do.** The 6 bits weren't new space. RFC 2474 took over the IPv4
header's Type of Service byte and the IPv6 Traffic Class byte, and made no attempt to stay
compatible with the old type-of-service bits. It did keep the top 3 bits' old job, IP Precedence,
because routers already queued on it. The eight **Class Selector (CS)** codepoints, with the low 3
bits zero, must map to behaviors compatible with those precedence treatments. That is why CS5 is 40
and CS3 is 24: they are old precedence values 5 and 3 shifted left 3 bits.

The same RFC presumes each network re-marks at its boundary, since an upstream node can set the
field to any value it likes ([RFC 2474 §3](https://www.rfc-editor.org/rfc/rfc2474.html#section-3),
§4.2.2).

RFC 4594 recommends markings for telephony, though vendor designs vary on Session Initiation
Protocol (SIP) signaling. Voice media uses **Expedited Forwarding (EF, DSCP 46)** (RFC 3246). For
SIP signaling, RFC 4594 §4.2 recommends **Class Selector 5 (CS5, DSCP 40)**, Cisco's widely copied
enterprise design uses **Class Selector 3 (CS3, DSCP 24)**, and older Cisco phones marked **Assured Forwarding 31
(AF31, DSCP 26)**. You will meet all three in real networks.

| VoIP traffic | DiffServ class | DSCP (decimal / binary) | 802.1Q PCP | Queuing treatment |
|---|---|---|---|---|
| **RTP voice media** | **EF** (RFC 3246) | **46** (`101110`) | **5** | Strict priority (Low-Latency Queuing, LLQ) with policer |
| **SIP signaling** | **CS5** (RFC 4594 §4.2), or **CS3** (Cisco designs), or legacy **AF31** | **40** (`101000`), **24** (`011000`) or **26** (`011010`) | **3** (common practice) | Guaranteed bandwidth queue (not strict priority) |
| **Video calls** (rate-adaptive conferencing) | **AF41** (RFC 4594 §4.3), with AF42 and AF43 | **34** (`100010`), 36 or 38 | (not set by RFC 4594) | Rate queue; under congestion AF43 drops first, AF41 last |
| **Bulk data / web** | **DF / BE** (Default Forwarding, Best Effort) | **0** (`000000`) | **0** | Best effort (absorbs congestion) |

Why does SIP signaling get a guaranteed-bandwidth class like **CS5 or CS3** instead of **EF**? A
late SIP `INVITE` or `BYE` is only slow, and over UDP a lost one is retransmitted by the sender
(first after T1, 500 ms by default, [RFC 3261 §17](https://www.rfc-editor.org/rfc/rfc3261.html#section-17)), whereas lost RTP audio is gone. RFC 4594 §4.1 and §4.2 give the two classes different queues: Telephony (EF) SHOULD use priority queuing, Signaling (CS5) a rate queue ([RFC 4594](https://www.rfc-editor.org/rfc/rfc4594.html)).

RFC 4594 describes the two classes by the traffic they carry. Its Telephony class is for
**inelastic** sources: steady-rate streams that don't react to loss or delay, so the class should
forward them as soon as possible. The catch is capacity. The RFC expects a call server's **admission
control** to check that each new call fits within what the class can carry, and the core to be
engineered so the class never congests.

Signaling is different: intermittent messages, sometimes in bursts, that need a fast answer. Its
class gets a minimum bandwidth assurance in a rate-based queue. Where VoIP meets a circuit-switched
exchange, it should also rarely drop or delay packets, to avoid **ring clipping**: the start of the
ringing tone is cut off because the voice path wasn't ready in time
([RFC 4594 §4.1](https://www.rfc-editor.org/rfc/rfc4594.html#section-4.1), §4.2).

**Video and the other marks.** A softphone call with a camera adds a video stream, and RFC 4594
gives it its own class. Its Multimedia Conferencing class, for video systems that can lower their
rate when the receiver reports loss, uses **Assured Forwarding 41, 42 and 43** (DSCP 34, 36 and 38).
The three share one queue; the second digit is the drop precedence (RFC 2597).

RFC 4594's example marks a call's video AF41 up to an agreed rate, AF42 above it and AF43 above a
second, higher rate, and asks that AF41 never be more likely to be lost than AF42, nor AF42 than
AF43. Under congestion the excess goes first. Fixed-rate video conferencing and interactive gaming
get **CS4** (32) in RFC 4594's Real-Time Interactive class.

Notice one clash. RFC 4594 assigns **CS3 (24)** to its Broadcast Video class (live television and
events), while Cisco's design uses the same CS3 for SIP signaling. Neither is wrong; they are two
plans. What matters is that every router in one network reads a mark the same way, which is why
DiffServ calls a set of routers under one plan a DiffServ domain, and why a mark is re-checked at
each domain's edge.

```figure
type: header
title: "The IPv4 DiffServ byte marked DSCP EF (46) for RTP voice"
width: 8
note: "Layout from RFC 2474 §3 and RFC 3246 (EF = 101110 = 46; hex byte 0xb8 when ECN = 00)."
fields:
  - {name: DSCP, bits: 6, value: "46 (101110)", highlight: true, about: "Expedited Forwarding (EF) for low-delay voice media"}
  - {name: ECN, bits: 2, value: "00", about: "Explicit Congestion Notification (Not-ECT for UDP voice)"}
```

```show
title: "Six bits pick the queue: voice, signaling and data at the branch router"
text: "A phone and a PC share one uplink. Step through how the router sorts their packets by DSCP alone, without opening a single payload."
simplifies: "One phone, one PC and one congested WAN port; the switch between them and the trust-boundary checks (next Part) are left out. Signaling is shown as CS5 per RFC 4594; Cisco-style designs use CS3 the same way."
stage:
  nodes:
    phone: {at: [40, 60], kind: phone, label: "IP phone"}
    pc: {at: [40, 220], kind: host, label: "PC"}
    r1: {at: [260, 140], kind: router, label: "branch router"}
    wan: {at: [480, 140], kind: cloud, label: "WAN"}
  links: [phone-r1, pc-r1, r1-wan]
tables:
  "r1 queues":
    columns: [DSCP, class, queue]
    rows: []
simulate:
  - caption: "The phone marks its RTP voice packets EF, DSCP 46 (RFC 3246): 101110 in the top six bits of the IP header's DS byte."
    send:
      - path: [phone, r1]
        label: "RTP, DSCP 46 (EF)"
        color: "#2b8a3e"
        pdu: {proto: IPv4 + UDP + RTP, DSCP: "46 (101110, EF)", ECN: "00", DS byte: "0xb8"}
  - caption: "The phone marks its SIP signaling CS5, DSCP 40, as RFC 4594 §4.2 recommends (CS3, 24, in many vendor designs)."
    send:
      - path: [phone, r1]
        label: "SIP, DSCP 40 (CS5)"
        pdu: {proto: IPv4 + UDP + SIP, DSCP: "40 (101000, CS5)"}
  - caption: "The PC's backup upload carries DSCP 0, default forwarding. Nothing in it says what it is, and nothing needs to."
    send:
      - path: [pc, r1]
        label: "backup, DSCP 0"
        color: "#868e96"
        pdu: {proto: IPv4 + TCP, DSCP: "0 (000000, DF)"}
  - caption: "r1 reads only the DSCP. EF goes to the strict-priority queue, with a policer so it can't take the whole link; CS5 gets a guaranteed-bandwidth queue; DSCP 0 gets best effort."
    tables: {"r1 queues": {set: [["46", "EF", "strict priority, policed"], ["40", "CS5", "guaranteed bandwidth"], ["0", "DF", "best effort"]]}}
    ports: {r1:wan: {text: "EF first", tone: ok}}
  - caption: "What you end with: on the congested uplink, voice leaves first, signaling gets its share, and the upload absorbs the waiting. The router decided all of it from six bits."
    send:
      - {path: [r1, wan], label: "RTP (EF)", color: "#2b8a3e"}
      - {path: [r1, wan], label: "SIP (CS5)", at: 0.3}
      - {path: [r1, wan], label: "backup (DF)", color: "#868e96", at: 0.6}
```

For a full treatment of DiffServ classes, per-hop behaviors, policing, shaping and Active Queue
Management (AQM), see the dedicated QoS module (`labs/qos`: `qos-reading-diffserv-classes`,
`qos-diffserv`, `qos-reading-rates-and-queues`, `qos-policing-shaping` and `qos-queuing-aqm`).

## Queuing for voice: why FIFO breaks calls and how LLQ fixes them

**The problem.** On a 10 Mbit/s WAN link, one 1,500-byte TCP packet takes 1.2 ms to put on the
wire. Picture a single checkout line where a shopper holding one item is stuck behind full carts.
If a First-In, First-Out (FIFO) egress queue holds 80 data packets from a file transfer, a tiny
200-byte RTP packet at the back waits **96 ms** just to leave that one router. Worse, as TCP fills
and empties the queue, every voice packet waits a different amount of time, causing heavy jitter
and tail-drop bursts.

**The fix.** Split egress traffic into classes and put **DSCP EF** in a **Low-Latency Queuing
(LLQ)** strict-priority lane:

1. Whenever the link is ready for the next frame, the scheduler checks the EF priority queue
   **first**—even if 80 Best Effort packets are waiting. Voice packets leave with near-zero queuing
   delay.
2. Cap that priority queue with a **policer** (commonly 20–33% of link speed). Without a cap, too
   many calls or misclassified traffic marked EF would starve routing protocols—Open Shortest Path
   First (OSPF) and Border Gateway Protocol (BGP)—along with SIP signaling and business data.

```mermaid
flowchart LR
  P["Incoming packets"] --> C{"Classify by DSCP"}
  C -- "EF (46)" --> Q1["Strict Priority Queue<br/>(LLQ + policer cap)"]
  C -- "CS5 (40) / CS3 (24)" --> Q2["Signaling Queue<br/>(guaranteed bandwidth)"]
  C -- "BE (0)" --> Q3["Best Effort Queue<br/>(FIFO / AQM)"]
  Q1 --> S["Egress Scheduler<br/>(EF served first)"]
  Q2 --> S
  Q3 --> S
  S --> L["WAN Link"]
```

```show
title: "Without QoS (FIFO): bulk transfer traps voice behind large packets"
text: "A backup upload fills the branch router's single FIFO queue. Watch RTP voice packets wait behind 1,500-byte TCP frames and suffer jitter and drops."
simplifies: "One 10 Mbit/s WAN link with a single FIFO egress queue and no DSCP classification."
stage:
  nodes:
    phone: {at: [40, 50], kind: phone, label: "phone (EF)"}
    pc: {at: [40, 180], kind: host, label: "backup PC (BE)"}
    r1: {at: [260, 115], label: "branch r1 (FIFO)"}
    r2: {at: [480, 115], label: "HQ r2"}
  links:
    - phone-r1
    - pc-r1
    - {r1-r2: "10 Mbit/s"}
tables:
  "r1 egress queue (FIFO)":
    columns: [queue, depth, voice delay]
    rows: [[FIFO, "empty", "0 ms"]]
simulate:
  - caption: "The backup PC starts uploading 1,500-byte TCP frames. r1 can only send one at a time (1.2 ms each at 10 Mbit/s), so the rest pile up in its single first-in, first-out (FIFO) queue: 80 packets is about 96 ms of backlog."
    send:
      - path: [pc, r1]
        label: "TCP 1500 B burst"
        color: "#e8590c"
        pdu: {proto: TCP Data, DSCP: "0 (BE)", Size: 1500 B}
    ports: {r1:r2: {text: "FIFO 80 pkts", tone: bad}}
    tables: {"r1 egress queue (FIFO)": {set: [[FIFO, "80 pkts", "96 ms wait"]]}}
  - caption: "A 200-byte RTP packet marked EF (46) arrives. A FIFO doesn't look at DSCP, so the voice packet joins the back of the line and leaves about 96 ms later. The next one may wait more or less, depending on how full the queue is: that difference is jitter."
    send:
      - path: [phone, r1, r2]
        label: "RTP EF (waited 96 ms)"
        color: "#e8590c"
        pdu: {proto: RTP G.711, DSCP: "46 (EF)", Size: 200 B, Queued: "~96 ms"}
    ports: {phone:r1: {text: "late, uneven", tone: warn}}
  - caption: "TCP keeps sending faster until the queue overflows. When it is full, an arriving voice packet is simply thrown away (tail drop), often several in a row."
    send:
      - path: [phone, r1]
        label: "RTP EF (200 B)"
        color: "#c92a2a"
        drop: "FIFO full: tail drop"
        pdu: {proto: RTP G.711, DSCP: "46 (EF)", Size: 200 B}
    ports: {phone:r1: {text: "choppy / drops", tone: bad}}
    tables: {"r1 egress queue (FIFO)": {set: [[FIFO, "full", "dropped"]]}}
  - caption: "What you end with: the link was never too small for the call; the voice simply waited in the same line as the bulk data. Delay, jitter and drops all came from that one shared queue, which is what the next card changes."
```

```show
title: "With LLQ: DSCP EF voice jumps ahead of bulk TCP"
text: "Now r1 classifies DSCP EF into a policed strict-priority queue. Voice packets bypass the Best Effort backlog immediately."
simplifies: "Same 10 Mbit/s WAN link, now with a policed EF strict-priority queue and a separate Best Effort queue; the policer is the next card."
stage:
  nodes:
    phone: {at: [40, 50], kind: phone, label: "phone (EF)"}
    pc: {at: [40, 180], kind: host, label: "backup PC (BE)"}
    r1: {at: [260, 115], label: "branch r1 (LLQ)"}
    r2: {at: [480, 115], label: "HQ r2"}
  links:
    - phone-r1
    - pc-r1
    - {r1-r2: "10 Mbit/s"}
tables:
  "r1 egress queues (LLQ)":
    columns: [queue, DSCP, depth, voice delay]
    rows:
      - ["Priority (LLQ)", "EF (46)", "0 pkts", "?"]
      - ["Best Effort", "BE (0)", "80 pkts", "(no voice here)"]
simulate:
  - caption: "The backup PC fills the Best Effort queue again, while the phone sends RTP marked DSCP EF (46). This time r1 sorts by DSCP: TCP goes to the Best Effort queue, voice to the priority queue."
    send:
      - path: [pc, r1]
        label: "TCP 1500 B (BE)"
        color: "#e8590c"
      - path: [phone, r1]
        label: "RTP (DSCP EF)"
        color: "#2b8a3e"
        pdu: {proto: RTP G.711, DSCP: "46 (EF)", Queue: "Priority LLQ"}
  - caption: "r1's scheduler always serves the priority queue first. The RTP packet waits at most for the one 1,500-byte frame already on the wire (1.2 ms), not for the 80 behind it. What you end with: the same upload, the same link, and voice no longer feels it; the bulk data takes the rest of the link."
    send:
      - path: [r1, r2]
        label: "RTP EF (first!)"
        color: "#2b8a3e"
        pdu: {proto: RTP G.711, DSCP: "46 (EF)", Delay: "≤ 1.2 ms"}
    ports: {r1:r2: {text: "EF ≤ 1.2 ms", tone: ok}}
    tables: {"r1 egress queues (LLQ)": {set: [["Priority (LLQ)", "EF (46)", "0 pkts", "≤ 1.2 ms"]]}}
```

```show
title: "The same upload in a real run: one FIFO, then a priority band"
text: "From the lab voip-qos-priority-queue: alice calls the echo test while the backup PC uploads over r1's 2 Mbit/s WAN line. Compare her call's statistics with one queue and with a priority band for EF, then r1's counters."
simplifies: "The lab's line is 2 Mbit/s, not the 10 Mbit/s of the drawings above, and its priority band has no policer yet. pjsua's statistics are trimmed to the lines that matter, and r1's output to the three prio bands."
scene:
  - {type: terminal, id: alice, host: "root@alice", prompt: "#", from: "voip-qos-priority-queue runs, pjsua 2.14.1, upload by iperf3 on pc"}
  - {type: terminal, id: r1, host: "root@r1", prompt: "#", from: "voip-qos-priority-queue Part 2 run, tc on r1's WAN port"}
simulate:
  - caption: "One FIFO on r1, upload running: alice's call loses 4.4% of what it receives, jitter averages 4.4 ms, and the round trip averages 398 ms. Even the answer to her INVITE took 2540 ms: SIP waited in the same queue."
    run:
      alice:
        cmd: phone quality 15 600
        out: |2
              Call time: 00h:00m:14s, 1st res in 2540 ms, conn in 2540ms
           RX pt=0 …
              pkt loss=31 (4.4%), discrd=0 (0.0%), dup=0 (0.0%), reord=0 (0.0%)
              jitter     :   0.375   4.422   6.375   5.750   1.009
           RTT msec      : 357.000 398.000 439.000 439.000  32.767
        hl: {"pkt loss=31 (4.4%)": bad, "357.000 398.000": bad}
  - caption: "A strict-priority band for EF, same upload: no loss, jitter 1.6 ms, round trip about 5 ms. That 5 ms is the one upload packet already on the wire ahead of each voice packet."
    run:
      alice:
        cmd: phone quality 15 600
        out: |2
              Call time: 00h:00m:16s, 1st res in 16 ms, conn in 17ms
           RX pt=0 …
              pkt loss=0 (0.0%), discrd=0 (0.0%), dup=0 (0.0%), reord=0 (0.0%)
              jitter     :   0.000   1.565   2.125   1.500   0.184
           RTT msec      :   4.211   5.361   6.729   6.729   1.039
        hl: {"pkt loss=0 (0.0%)": ok, "4.211   5.361": ok}
  - caption: "r1's counters show where everything went: 959 EF packets in band 10:1, 7 SIP messages in 10:2, the upload in 10:3. Only the bulk band dropped packets (48); the voice band dropped none."
    run:
      r1:
        cmd: tc -s class show dev eth2
        out: |
          class prio 10:1 parent 10: leaf 101:
           Sent 204354 bytes 959 pkt (dropped 0, overlimits 0 requeues 0)
          class prio 10:2 parent 10: leaf 102:
           Sent 3664 bytes 7 pkt (dropped 0, overlimits 0 requeues 0)
          class prio 10:3 parent 10: leaf 103:
           Sent 5773420 bytes 3844 pkt (dropped 48, overlimits 0 requeues 0)
        hl: {"959 pkt (dropped 0": ok, "dropped 48": warn}
```

```show
title: "Why the priority queue needs a policer"
text: "See what happens when EF traffic exceeds the LLQ policer cap: excess EF is dropped rather than starving SIP signaling and routing protocols."
simplifies: "10 Mbit/s WAN link with the EF priority queue policed to 2 Mbit/s (20% of the link: 22 G.711 calls at 87.2 kbit/s). Rates are averages; a real policer works packet by packet with a burst allowance."
stage:
  nodes:
    phones: {at: [40, 50], kind: phone, label: "30 calls (2.6M EF)"}
    sip: {at: [40, 180], kind: host, label: "SIP + OSPF (CS3)"}
    r1: {at: [260, 115], label: "r1 (LLQ 2M cap)"}
    r2: {at: [480, 115], label: "HQ r2"}
  links: [phones-r1, sip-r1, r1-r2]
tables:
  "r1 LLQ policer (2.0 Mbit/s cap)":
    columns: [class, offered, forwarded, status]
    rows: []
simulate:
  - caption: "30 concurrent G.711 calls send 2.6 Mbit/s of DSCP EF (30 × 87.2 kbit/s), more than r1's 2.0 Mbit/s priority cap. The policer drops whatever exceeds the cap, about 0.6 Mbit/s. It can't tell calls apart, so the drops hit all 30 calls, not just the last 8."
    send:
      - path: [phones, r1]
        label: "2.6 Mbit/s EF"
        color: "#c92a2a"
        drop: "exceeds 2M LLQ cap"
        pdu: {proto: LLQ Policer, Offered: 2.6 Mbit/s, Cap: 2.0 Mbit/s, Action: "Drop excess"}
    tables: {"r1 LLQ policer (2.0 Mbit/s cap)": {set: [["EF voice", 2.6 Mbit/s, 2.0 Mbit/s, "policed (drops)"]]}}
  - caption: "What you end with: the cap kept 8 Mbit/s free, so SIP signaling (CS3), OSPF routing and data keep flowing and no routing adjacency drops. But every call now loses packets. The real fix is Call Admission Control (CAC): refuse or reroute call #23 before the voice lane overflows."
    send:
      - path: [sip, r1, r2]
        label: "SIP CS3 + OSPF"
        color: "#2b8a3e"
        pdu: {proto: SIP/OSPF, SIP DSCP: "CS3 (24)", Status: "Protected"}
    ports: {r1:r2: {text: "control plane safe", tone: ok}, phones:r1: {text: "all 30 lose pkts", tone: bad}}
    tables: {"r1 LLQ policer (2.0 Mbit/s cap)": {set: [["SIP + OSPF + data", "the rest", "the rest (8 Mbit/s free)", "protected"]]}}
```

## Trust boundaries and DSCP across the public Internet

**The problem.** If any laptop on the Local Area Network (LAN) marks its video game or file upload
as DSCP EF (46), it hijacks the voice express lane. At the other end, when you send EF packets out
over the public Internet, do Internet Service Providers (ISPs) honor your markings?

**The fix.** Two rules govern every enterprise QoS deployment:

1. **Enforce a trust boundary at the access switch:** the **trust boundary** is the port where the
   network decides whether to keep a device's DSCP tags or reset them. Trust DSCP EF/CS3 **only**
   from authenticated IP phones—for example on the voice VLAN, discovered via Link Layer Discovery
   Protocol for Media Endpoint Devices (LLDP-MED, below). Remark ordinary PC ports to DSCP 0 (Best
   Effort) on ingress.
2. **Expect DSCP bleaching on the public Internet:** transit ISPs almost always reset (bleach) DSCP
   to `0` at their peering edge so one customer cannot steal priority from another. End-to-end
   DiffServ QoS works on **private WANs, Multiprotocol Label Switching (MPLS) Virtual Private
   Networks (VPNs) with a QoS Service Level Agreement (SLA), and enterprise campuses**—not the
   best-effort public Internet.

**One cable, two networks: the voice VLAN.** A desk often has one network jack for a phone and a
PC. Cisco's configuration example for its IP phones describes the answer: the phone contains a
three-port switch, one port of which connects to a PC, and the access switch port carries two VLANs,
one for data and one for voice. The phone tags its voice frames with the voice VLAN's number.

That tag, the IEEE 802.1Q header, has room for more than a VLAN ID: its 3-bit **Priority Code
Point**, the field older documents call 802.1p, lets the phone say "voice" at Layer 2 too. In the
same Cisco example the default class of service is 5 for voice and 3 for voice control. Switches
that never look at the IP header can queue on it.

How does a phone plugged into any desk know which VLAN number to tag, and which marks to use? A
Cisco switch configuration guide puts it plainly: LLDP-MED's Network Policy discovery gives the
switch a way to tell a phone the VLAN number it should use, so the phone can be plugged into any
switch, learn its VLAN and start talking to call control.

The network policy the switch advertises carries three things for an application such as voice: the
VLAN ID, the 802.1p priority and the DSCP value. The phone does not have to be configured by hand;
the switch port is.

This is also why the voice VLAN is the natural trust boundary. The switch knows which device on the
port is the phone, because the phone announced itself over LLDP-MED, and it can trust marks on the
voice VLAN while rewriting marks on the data VLAN.

```show
title: "Access trust boundary: phone trusted, laptop remarked to BE"
text: "Watch an access switch accept DSCP EF from a desk phone on the voice VLAN while remarking a PC's spoofed EF back to DSCP 0."
simplifies: "One switch port with a voice VLAN (trusted) and data VLAN (untrusted)."
stage:
  nodes:
    phone: {at: [40, 50], kind: phone, label: "desk phone"}
    pc: {at: [40, 180], kind: host, label: "laptop (spoofs EF)"}
    sw1: {at: [260, 115], kind: switch, label: "access sw1"}
    r1: {at: [480, 115], label: "core router"}
  links: [phone-sw1, pc-sw1, sw1-r1]
tables:
  "sw1 ingress policy":
    columns: [source, ingress DSCP, egress DSCP]
    rows: []
simulate:
  - caption: "The desk phone sends RTP marked EF (46) on the voice VLAN. sw1 trusts the phone and forwards it to r1 still marked EF (46)."
    send:
      - path: [phone, sw1, r1]
        label: "RTP · EF (46)"
        color: "#2b8a3e"
        pdu: {proto: RTP, Ingress: "EF (46)", Egress: "EF (46)"}
    tables: {"sw1 ingress policy": {set: [["desk phone", "EF (46)", "EF (46) trusted"]]}}
  - caption: "The laptop tries to mark a bulk upload as EF (46). sw1's untrusted data-VLAN policy remarks it to DSCP 0 (Best Effort) before it reaches r1. Only the phone's traffic reaches the voice lane: the trust boundary decided that at the first switch port, so no router further on has to guess."
    send:
      - path: [pc, sw1]
        label: "TCP · EF (46)"
        color: "#c92a2a"
        pdu: {proto: TCP, Ingress: "EF (46) spoofed"}
      - path: [sw1, r1]
        label: "TCP · BE (0)"
        color: "#e8590c"
        at: 0.6
        pdu: {proto: TCP, Ingress: "EF (46)", Egress: "BE (0) remarked"}
        new: [Egress]
    ports: {sw1:r1: {text: "EF protected", tone: ok}}
    tables: {"sw1 ingress policy": {set: [["laptop", "EF (46)", "BE (0) remarked"]]}}
```

```show
title: "DSCP bleaching at a public Internet handoff"
text: "Your router marks voice EF (46) leaving the office, but a best-effort ISP overwrites DSCP to 0 at its edge."
simplifies: "One ISP edge stands for the whole public Internet. ISPs vary; a contracted QoS SLA (as on an MPLS VPN) is the case where markings are kept."
stage:
  nodes:
    r1: {at: [40, 120], label: "office r1"}
    isp: {at: [260, 120], kind: cloud, label: "public ISP edge"}
    pbx: {at: [480, 120], kind: pbx, label: "cloud PBX"}
  links: [r1-isp, isp-pbx]
tables:
  "DSCP across Internet":
    columns: [hop, DSCP value, effect]
    rows: []
simulate:
  - caption: "r1 prioritizes RTP out the office uplink with DSCP EF (46) — protecting the local upload bottleneck."
    send:
      - path: [r1, isp]
        label: "RTP · DSCP 46 (EF)"
        color: "#2b8a3e"
        pdu: {proto: RTP, DSCP: "46 (EF)"}
    tables: {"DSCP across Internet": {set: [["r1 → ISP", "46 (EF)", "local uplink protected"]]}}
  - caption: "The ISP ingress policy bleaches DSCP to 0 (Best Effort) across the public Internet. What you end with: your marking protected voice on your own uplink, often the real bottleneck, but beyond the ISP edge the call is best effort; there, adaptive jitter buffers and loss concealment are what keep it usable."
    send:
      - path: [isp, pbx]
        label: "RTP · DSCP 0 (BE)"
        color: "#e8590c"
        pdu: {proto: RTP, DSCP: "0 (bleached)"}
        new: [DSCP]
    ports: {isp:pbx: {text: "DSCP bleached", tone: warn}}
    tables: {"DSCP across Internet": {set: [["ISP → cloud PBX", "0 (BE)", "bleached (no SLA)"]]}}
```

## Measuring jitter and loss with RTCP and RTCP-XR

**The problem.** Users only call the help desk *after* calls sound bad. How can your phones and
monitoring tools detect rising jitter or packet loss continuously while calls are running?

**The fix.** Every **RTCP Receiver Report (RR)** (RFC 3550 §6.4.1) computes two live metrics:

1. **Fraction Lost:** packets lost divided by packets expected since the last RTCP report,
   expressed as an integer out of 256 (for example, `13/256 ≈ 5.1%`).
2. **Interarrival Jitter (`J`):** a smoothed moving average of packet transit-time variation,
   updated on every arriving RTP packet using the RFC 3550 §6.4.1 filter:
   ```text
   J(i) = J(i-1) + ( |D(i-1, i)| - J(i-1) ) / 16
   ```
   where $D(i-1, i)$ is the difference in relative transit time between consecutive packets, in RTP
   timestamp units (divide by 8 for 8 kHz G.711/G.729 to get milliseconds; e.g., `J = 240` →
   **30 ms** jitter).

Standard RTCP has blind spots. Because it cannot tell 2% random loss apart from a 2-second burst
dropout—or report late jitter-buffer discards—**RTCP Extended Reports (RTCP-XR)** (RFC 3611 §4.7
VoIP Metrics Report Block) add four key details:
- **Loss rate** and **discard rate** (packets dropped by the jitter buffer for arriving too late);
- **Burst density / gap density** (separating isolated drops from burst loss);
- **Round-trip delay** and **end-system delay**;
- **R-factor** and estimated **Mean Opinion Score (MOS)**: **Mean Opinion Score, listening quality
  (MOS-LQ)** and **Mean Opinion Score, conversational quality (MOS-CQ)**.

```show
title: "RTCP Receiver Reports flagging WAN congestion in real time"
text: "Watch Bob's RTCP reports show rising loss and jitter while a WAN link congests, and fall back once voice gets its priority lane."
simplifies: "One report every 5 seconds on a G.711 (8 kHz) call, so jitter in ms is the RTCP value divided by 8. The congested values are the lesson's worked examples, not a measurement."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    wan: {at: [260, 120], label: "WAN router"}
    bob: {at: [480, 120], kind: phone, label: "bob"}
  links: [alice-wan, wan-bob]
tables:
  "Bob's RTCP reports about Alice's audio":
    columns: [report, fraction lost, jitter, health]
    rows: []
simulate:
  - caption: "The WAN is quiet. Bob's report says 0/256 of Alice's packets were lost and jitter is tiny (the lab voip-rtp-quality-jitter-and-loss measured well under 1 ms on a quiet call)."
    send:
      - path: [bob, wan, alice]
        label: "RR · 0% · < 1 ms"
        color: "#2b8a3e"
        pdu: {proto: RTCP RR, Frac lost: "0/256 (0%)", Jitter: "< 1 ms"}
    tables: {"Bob's RTCP reports about Alice's audio": {set: [["1: quiet", "0/256 (0%)", "< 1 ms", "healthy"]]}}
  - caption: "A bulk transfer congests the WAN. The next report shows 13/256 lost (about 5.1%) and J = 240 timestamp units, 240 ÷ 8 = 30 ms of jitter: enough for choppy audio, and the kind of jump a PBX or SBC dashboard alerts on."
    ports: {wan:bob: {text: "congested", tone: bad}}
    send:
      - path: [bob, wan, alice]
        label: "RR · 5.1% · 30 ms"
        color: "#c92a2a"
        pdu: {proto: RTCP RR, Frac lost: "13/256 (5.1%)", Jitter: "240 (30 ms)"}
        new: [Frac lost, Jitter]
    tables: {"Bob's RTCP reports about Alice's audio": {set: [["2: congested", "13/256 (5.1%)", "30 ms", "degraded"]]}}
  - caption: "The engineer gives EF voice a priority queue on the WAN router. Voice no longer waits behind the transfer, so later reports drop back toward the quiet values."
    ports: {wan:bob: {text: "EF priority", tone: ok}}
    send:
      - path: [bob, wan, alice]
        label: "RR · back to low"
        color: "#2b8a3e"
        pdu: {proto: RTCP RR, Frac lost: "low", Jitter: "low"}
        new: [Frac lost, Jitter]
    tables: {"Bob's RTCP reports about Alice's audio": {set: [["3: with LLQ", "near 0", "low", "healthy"]]}}
  - caption: "What you end with: the phones measured the problem and its fix themselves, every few seconds, without any extra tool. Fraction lost and jitter are the two numbers to watch; RTCP-XR adds discards and burst loss when you need more."
```

```show
title: "The same reports in a real run: loss and jitter come and go"
text: "A 40 s call between two phones. For 16 s in the middle, netem on Alice's sending side adds a delay that varies and drops 5% of her packets. Watch Bob's reports about her audio."
simplifies: "netem stands in for the congested WAN, and taking it away stands in for the fix; no priority queue is involved. Four of Bob's eight reports are shown. Times are seconds from the call's first packet in a capture on Bob; jitter is in timestamp units, 8 a millisecond."
scene:
  type: ladder
  parties: [alice, bob]
  from: "throwaway run: two pjsua 2.14.1 phones on pyite/voip, netem 40 ms ± 20 ms, loss 5%, tshark on bob"
tables:
  "bob's reports on alice's audio":
    columns: [at, fraction lost, lost so far, jitter]
    rows: []
simulate:
  - caption: "A quiet path. Bob's report at 10.7 s: 0/256 lost, jitter 4 units (0.5 ms)."
    send:
      - {from: alice, to: bob, label: "voice (RTP)", color: "#e8590c"}
      - {from: bob, to: alice, label: "report: all fine", time: "10.740 s", color: "#2b8a3e", at: 0.6, pdu: {proto: RTCP SR report block, fraction lost: 0/256, cumulative lost: 0, jitter: 4}}
    tables: {"bob's reports on alice's audio": {set: [["10.7 s", 0/256, "0", "4 (0.5 ms)"]]}}
  - caption: "At 13.4 s the path turns bad. The next report, at 16.1 s, shows it straight away: 4/256 lost and jitter 106 units, 13.25 ms."
    send:
      - {from: alice, to: bob, label: "voice (RTP), 5% lost on the way", color: "#e8590c"}
      - {from: bob, to: alice, label: "report: losing, jittery", time: "16.099 s", color: "#c92a2a", at: 0.6, pdu: {proto: RTCP SR report block, fraction lost: 4/256, cumulative lost: 6, jitter: 106}}
    tables: {"bob's reports on alice's audio": {set: [["16.1 s", 4/256, "6", "106 (13.25 ms)"]]}}
  - caption: "It goes on: at 21.5 s, 9/256 lost (about 3.5%), 15 lost so far, jitter 86 units (10.75 ms). This is what a PBX or monitoring dashboard alerts on."
    send:
      - {from: bob, to: alice, label: "report: still losing", time: "21.460 s", color: "#c92a2a", pdu: {proto: RTCP SR report block, fraction lost: 9/256, cumulative lost: 15, jitter: 86}}
    tables: {"bob's reports on alice's audio": {set: [["21.5 s", 9/256, "15", "86 (10.75 ms)"]]}}
  - caption: "netem is taken away at 29.5 s. The report at 37.5 s is quiet again: 0/256 and jitter 4. The lost-so-far count stays at 33, the total for the bad stretch. The phones measured the problem and its end themselves, with no extra tool."
    send:
      - {from: bob, to: alice, label: "report: all fine again", time: "37.540 s", color: "#2b8a3e", pdu: {proto: RTCP SR report block, fraction lost: 0/256, cumulative lost: 33, jitter: 4}}
    tables: {"bob's reports on alice's audio": {set: [["37.5 s", 0/256, "33", "4 (0.5 ms)"]]}}
```

## What each impairment actually sounds like

When a user describes a bad call, their symptoms narrow down the root cause immediately:

| What the caller hears | Most likely network cause | Where to look |
|---|---|---|
| **Talk-over / awkward pauses** ("they keep interrupting me") | High **one-way delay** (beyond the 150 ms that International Telecommunication Union, Telecommunication Standardization Sector (ITU-T) G.114 gives as acceptable for most users) | Propagation distance, bufferbloat, oversized jitter buffer |
| **Robotic, metallic or choppy speech** | High **jitter** (late discards) or sustained **packet loss** | RTCP jitter & discard rate, missing LLQ, Wi-Fi interference |
| **Whole words or half-seconds vanish** | **Burst packet loss** (tail drops, link flaps, Wi-Fi roaming) | Interface output drops, LLQ policer drops, wireless handoffs |
| **Hearing your own voice echoed back** | **Acoustic or hybrid echo** made audible by delay (earlier editions of ITU-T G.131 called for echo control above 25 ms one way; the 2003 edition keeps that threshold for networks with 600-ohm hybrids) | Speakerphone echo canceller, analog Public Switched Telephone Network (PSTN) gateway |
| **Brief clicks or muffled syllables** | Occasional **single lost packets**, partly masked by Packet Loss Concealment (PLC) | Minor link errors or occasional congestion |
| **Call connects cleanly, total silence one way** | **Network Address Translation (NAT) / firewall blocking RTP** (not a QoS issue) | Session Description Protocol (SDP) `c=`/`m=` IP & ports, symmetric RTP, firewall rules |

```show
title: "Four complaints, four network causes"
text: "The same call between alice and bob goes wrong in four different ways. Step through what happens to the packets, and what alice says on the phone."
simplifies: "One router stands for the whole path, and the jitter buffer's size is not given; each impairment is shown on its own, though real calls often have several at once."
stage:
  nodes:
    bob: {at: [40, 130], kind: phone, label: "bob (talking)"}
    r1: {at: [260, 130], kind: router, label: "path"}
    alice: {at: [480, 130], kind: phone, label: "alice (listening)"}
  links: [bob-r1, r1-alice]
tables:
  "Ticket notes":
    columns: [alice says, packets show, likely cause]
    rows: []
simulate:
  - caption: "Every packet arrives, in order, but late: well past the 150 ms one-way bound ITU-T G.114 gives for most users. alice says: we keep talking over each other."
    send:
      - {path: [bob, r1, alice], label: "RTP, all late", color: "#e8590c", speed: 0.4}
    tables: {"Ticket notes": {set: [["we keep talking over each other", "high one-way delay", "long path, bufferbloat, oversized jitter buffer"]]}}
  - caption: "Packets leave every 20 ms but arrive bunched and spread out. Those that come after their play-out time are discarded by alice's jitter buffer. alice says: bob sounds robotic, choppy."
    send:
      - {path: [bob, r1, alice], label: "RTP, uneven gaps", color: "#e8590c"}
      - {path: [bob, r1, alice], label: "late, discarded", color: "#c92a2a", drop: true, at: 0.5}
    tables: {"Ticket notes": {set: [["robotic, choppy", "jitter, late discards", "no priority queue, Wi-Fi"]]}}
  - caption: "A queue overflows and several packets in a row are dropped. Loss concealment can hide one missing packet, not a run of them. alice says: whole words disappear."
    send:
      - {path: [bob, r1], label: "RTP burst"}
      - {path: [r1, alice], label: "burst dropped", color: "#c92a2a", drop: true, at: 0.4}
    ports: {r1:alice: {text: "tail drops", tone: bad}}
    tables: {"Ticket notes": {set: [["words disappear", "burst loss", "tail drops, link flaps, roaming"]]}}
  - caption: "No packets from bob arrive at all, while alice's reach bob. alice says: I can't hear him, but he can hear me. That is not QoS: look at NAT, the firewall and the SDP addresses."
    send:
      - {path: [bob, r1], label: "RTP", color: "#c92a2a", drop: true}
    ports: {r1:alice: {text: "no RTP", tone: bad}}
    tables: {"Ticket notes": {set: [["silence one way", "no RTP in one direction", "NAT, firewall, SDP c="]]}}
  - caption: "What you end with: four complaints, four different packet pictures. Ask what the caller hears, then look for the matching picture in the capture or the RTCP reports."
```

**The jitter buffer: trading delay for smoothness.** Packets leave the far phone every 20 ms, but they
arrive with varying delay. So the receiving phone holds each one briefly in a **jitter buffer** (or
de-jitter buffer) and plays them out at a steady pace. RFC 3611's VoIP Metrics block describes the
buffer by three numbers. The **nominal delay** is how long a packet that arrives exactly on time
waits. The **maximum delay** belongs to the earliest-arriving packet that would still not be thrown
away. The **absolute maximum** is the most an adaptive buffer can ever grow to.

A packet that arrives after its play-out time is useless and is **discarded**. To the listener a
discard is just another lost packet, which is why ITU-T G.113 says that, for systems with a jitter
buffer, the packet loss that counts is the loss measured at the buffer's output. RTCP-XR reports
the two separately, as loss rate and discard rate, so you can tell the network's losses from the
buffer's.

There are two designs, and RFC 3611 names both. A **fixed** (non-adaptive) buffer stays the same
size: simple and predictable, but either too big on a quiet network, adding delay to every call, or
too small on a busy one, discarding packets. An **adaptive** buffer changes its size as the jitter
changes.

RFC 3611 even reports how quickly: a "jitter buffer rate" J, where the time to adjust fully to a
step change in jitter from 30 ms to 100 ms is about 2 × J × the frame size. With 20 ms frames and J
= 5, that is about 200 ms. Either way the buffer's delay is added to the one-way delay the caller
feels, so the cure for choppy audio can move a call toward the talk-over complaint at the top of the
table.

**Packet loss concealment: filling the gap.** When a packet is missing at play-out time, the decoder
still has to play *something* for those 20 ms. RFC 3611 lists what it can do. With **no
concealment**, silence is inserted. A **standard** method replays or interpolates from the previous
packet, which "is typically able to conceal isolated lost packets at low packet loss rates". An
**enhanced** method interpolates more cleverly and can conceal high loss rates effectively.

For G.711, ITU-T publishes a concealment algorithm of its own as Appendix I to G.711. Codecs such as
G.729 carry concealment inside the codec. How much concealment helps is not a matter of opinion: the
next Part puts a number on it.

## Scoring a call: the E-model, R and MOS (ITU-T G.107)

**The problem.** You can now measure delay, jitter, loss and discards. But "1.5% loss, 180 ms" is not
an answer to the question a manager asks: will people be happy with these calls? Tests with real
listeners answer it: people score calls, and the average on a scale from 1 to 5 is a **Mean Opinion
Score (MOS)**. Nobody can run such a test for every network design.

**The fix.** ITU-T Recommendation G.107 defines the **E-model**, a computation that turns the
properties of a connection into one number, the **transmission rating factor R**, from 0 (extremely
bad) to 100 (very high quality). G.107 is clear about its purpose: it is a transmission *planning*
tool, and its estimates of customer opinion are for planning only, not predictions of what real
customers will say. Monitoring tools that print an "R" or "MOS" for a live call are running the same
arithmetic on measured inputs, which is why RTCP-XR has fields for both.

**The formula.** G.107 §7.1 builds R by subtraction:

```text
R = Ro − Is − Id − Ie-eff + A
```

- **Ro** is the basic signal-to-noise ratio: circuit noise and room noise.
- **Is** collects impairments that happen at the same time as the voice, such as loudness and
  quantization.
- **Id** collects impairments caused by delay, including echo.
- **Ie-eff**, the effective equipment impairment factor, covers low bit-rate codecs and packet loss.
- **A**, the advantage factor, allows for a user's willingness to accept lower quality in return for
  convenience. For a conventional wired phone G.107's Table 2 gives A = 0.

With every input at G.107's default values (Table 3), the result is **R = 93.2**: very high quality.
On a packet network the term that moves most is usually Ie-eff, and G.107 gives its equation
(7-29):

```text
Ie-eff = Ie + (95 − Ie) × Ppl / (Ppl / BurstR + Bpl)
```

**Ie** is the codec's impairment with no loss. **Ppl** is the packet loss in percent. **BurstR** is
the burst ratio, 1 when losses are random and more than 1 when they come in bursts. **Bpl** is the
codec's packet-loss robustness factor, which depends on the codec, the packet size *and the
concealment used*.

ITU-T G.113 Appendix I lists the values. G.711 has Ie = 0. With 10 ms packets and no concealment its
Bpl is 4.3; with the G.711 Appendix I concealment it is 25.1. G.729 Annex A with Annex B, in 20 ms
packets, has Ie = 11 and Bpl = 19.0.

**From R to MOS.** G.107 Annex B converts R into an estimated conversational score, the Mean Opinion Score,
Conversational Quality, Estimated (MOS-CQE):

```text
R < 0:        MOS = 1
0 < R < 100:  MOS = 1 + 0.035 R + R (R − 60)(100 − R) × 7 × 10^-6
R > 100:      MOS = 4.5
```

So even a perfect connection never scores above 4.5. Annex B's Table B.1 also gives a provisional
guide to what R means for users: from 90 very satisfied, from 80 satisfied, from 70 some users
dissatisfied, from 60 many users dissatisfied, and from 50 nearly all users dissatisfied.

**A worked example.** Keep every other input at its default and change only the codec, the loss and
the concealment. For G.711 at 2% random loss *without* concealment, Ie-eff = 95 × 2 / (2 + 4.3) ≈
30.2, so R ≈ 93.2 − 30.2 = 63.0 and MOS ≈ 3.26: many users dissatisfied. Turn on concealment and
Bpl becomes 25.1: Ie-eff = 95 × 2 / (2 + 25.1) ≈ 7.0, R ≈ 86.2 and MOS ≈ 4.23: satisfied. The same
2% loss, the same network, and concealment alone is worth more than 20 points of R.

Two cautions from G.107 itself. Table 3 notes that predictions for burst ratios above 2 are valid
only when loss is below 2%. And G.113 warns that real networks often break the assumption that
losses are independent, and that jitter buffers vary a great deal between products and even between
software versions. Use the E-model to compare designs, not to promise a score.

```show
title: "The E-model at work: one loss figure, four scores"
text: "The same call path loses 2% of its packets. Step through how the codec and the concealment change Ie-eff, R and the estimated MOS, using G.107's own equations."
simplifies: "Every E-model input except the codec, loss, burst ratio and concealment stays at its G.107 Table 3 default, so R starts at 93.2 and delay adds nothing. Ie and Bpl are from G.113 Appendix I; the 10 ms G.711 packets are the ones its table lists."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice (talking)"}
    path: {at: [260, 120], kind: cloud, label: "path: 2% loss"}
    bob: {at: [480, 120], kind: phone, label: "bob (listening)"}
  links: [alice-path, path-bob]
tables:
  "E-model (G.107)":
    columns: [case, Ie-eff, R, MOS-CQE, users]
    rows: [["defaults, no loss", "0", "93.2", "4.41", "very satisfied"]]
simulate:
  - caption: "Start from G.107's defaults: no loss, G.711 (Ie = 0). R = 93.2, and Annex B turns that into an estimated MOS of 4.41, in Table B.1's very satisfied band."
    send:
      - {path: [alice, path, bob], label: "G.711, no loss", color: "#2b8a3e"}
  - caption: "Now 2% of the packets are lost at random, and bob's phone has no concealment (Bpl = 4.3). Ie-eff = 95 × 2 / (2 + 4.3) ≈ 30.2, so R ≈ 63.0 and MOS ≈ 3.26: many users dissatisfied."
    send:
      - {path: [alice, path, bob], label: "G.711, 2% lost", color: "#e8590c"}
      - {path: [alice, path], label: "lost, silence", color: "#c92a2a", drop: "no concealment", at: 0.5}
    ports: {path:bob: {text: "R 63.0", tone: bad}}
    tables: {"E-model (G.107)": {set: [["G.711, 2%, no PLC", "30.2", "63.0", "3.26", "many dissatisfied"]]}}
  - caption: "Same loss, but bob's phone uses the G.711 Appendix I concealment (Bpl = 25.1). Ie-eff ≈ 7.0, R ≈ 86.2, MOS ≈ 4.23: satisfied. Concealment alone is worth over 20 points of R."
    send:
      - {path: [alice, path, bob], label: "G.711, 2% lost, PLC", color: "#2b8a3e"}
    ports: {path:bob: {text: "R 86.2", tone: ok}}
    tables: {"E-model (G.107)": {set: [["G.711, 2%, PLC", "7.0", "86.2", "4.23", "satisfied"]]}}
  - caption: "The same 2% in bursts of about twice the random length (BurstR = 2) barely moves it here: Ie-eff ≈ 7.3, R ≈ 85.9. G.107 trusts BurstR above 2 only when loss is under 2%."
    tables: {"E-model (G.107)": {set: [["G.711, 2% bursty, PLC", "7.3", "85.9", "4.23", "satisfied"]]}}
  - caption: "Switch to G.729A with Annex B (Ie = 11, Bpl = 19.0) at the same 2%: Ie-eff = 11 + 84 × 2 / (2 + 19) = 19.0, R ≈ 74.2, MOS ≈ 3.79: some users dissatisfied. What you end with: the codec and the concealment move the score as much as the network does."
    send:
      - {path: [alice, path, bob], label: "G.729A, 2% lost", color: "#e8590c"}
    ports: {path:bob: {text: "R 74.2", tone: warn}}
    tables: {"E-model (G.107)": {set: [["G.729A, 2%", "19.0", "74.2", "3.79", "some dissatisfied"]]}}
```

```quiz
question: "An engineer configures a strict-priority queue (LLQ) for DSCP EF on a 10 Mbit/s WAN link, with NO bandwidth cap (policer). What is the risk?"
choices:
  - text: "RTP voice packets will get higher jitter"
    why: "Uncapped strict priority still serves EF first, so voice delay stays low until the link itself saturates."
  - text: "A surge of EF traffic (or misclassified flows) can consume 100% of the link and starve routing protocols, SIP signaling and all data traffic"
    correct: true
    why: "Because a strict-priority queue always empties before lower queues, it must be bounded by a policer so EF cannot starve control-plane protocols like OSPF, BGP or SIP CS3."
  - text: "The router will remark EF packets to CS3"
    why: "Omitting a policer does not remark DSCP values; it leaves the priority queue unbounded."
```

```quiz
question: "Why should SIP signaling (INVITE, REGISTER, BYE) get a signaling class such as CS5 (40) or CS3 (24) rather than EF (46)?"
choices:
  - text: "Because SIP is not as delay-sensitive as real-time RTP audio, and the two need different queues: priority queuing for the steady voice stream, a rate queue with a guaranteed minimum for short, bursty signaling"
    correct: true
    why: "RFC 4594 §4.1 puts Telephony in EF with priority queuing, and §4.2 puts Signaling in CS5 with a rate queue that assures it a minimum bandwidth (many enterprise designs use CS3 instead). A late SIP message is only slow, and a lost one is sent again; lost audio is gone."
  - text: "Because routers drop TCP packets marked EF"
    why: "Routers do not automatically drop TCP in EF; the separation is a QoS design choice that gives each kind of traffic the queue it needs."
  - text: "Because DSCP EF is only valid for IPv6"
    why: "DSCP EF (46) applies identically to IPv4 and IPv6."
```

```quiz
question: "A branch office sends VoIP calls over a best-effort public Internet connection. Should the engineer still configure DSCP EF and LLQ on the branch router's WAN egress interface?"
choices:
  - text: "No — because the ISP bleaches DSCP to 0, local QoS has zero effect"
    why: "Even if the ISP clears DSCP downstream, the office's own congested uplink is often the main bottleneck, and local LLQ protects outbound voice before it leaves the building."
  - text: "Yes — local LLQ still protects outbound voice across the branch's own congested uplink, even though the ISP will likely bleach DSCP beyond its edge"
    correct: true
    why: "Most branch voice problems come from local upload saturation (backups, cloud sync). Outbound LLQ on the branch router eliminates that queuing delay immediately."
  - text: "Yes — because the ISP is required by RFC 4594 to honor DSCP EF"
    why: "Public Internet ISPs are not required to honor customer DSCP markings and routinely reset them to 0 unless a QoS SLA is contracted."
```

```quiz
question: "Two G.711 phones see the same 2% random packet loss. One conceals lost packets with the G.711 Appendix I method, the other plays silence. By the E-model (ITU-T G.107), with all other inputs at their defaults, roughly how far apart are their R values?"
choices:
  - text: "About 23 points: R ≈ 86.2 with concealment and ≈ 63.0 without"
    correct: true
    why: "G.107 equation 7-29 with G.113 Appendix I values: Bpl = 25.1 gives Ie-eff ≈ 7.0 and Bpl = 4.3 gives Ie-eff ≈ 30.2, subtracted from the default R of 93.2."
  - text: "None: the E-model only looks at the codec, not at concealment"
    why: "G.107 Table 3 Note 5: the packet-loss robustness factor Bpl must match the codec, packet size and the packet loss concealment assumed."
  - text: "About 2 points, because 2% is a small loss"
    why: "Without concealment Bpl is only 4.3, so 2% loss alone takes about 30 points off R (G.107 equation 7-29)."
```

```quiz
question: "A phone's RTCP-XR report shows a loss rate near 0 but a discard rate of 4%. Where are the packets going?"
choices:
  - text: "The network is dropping them in a router queue"
    why: "Packets lost in the network count in the loss rate; RFC 3611 §4.7.1 counts discards separately."
  - text: "They arrive, but too late (or too early) for the jitter buffer, which throws them away"
    correct: true
    why: "RFC 3611 §4.7.1 defines the discard rate as packets discarded due to late or early arrival, under-run or overflow at the receiving jitter buffer; G.113 counts that loss at the buffer's output."
  - text: "The far phone is not sending them"
    why: "Packets never sent would be neither received nor discarded; a discard means the packet reached the receiver."
```

*In the labs:* `voip-qos-marking` marks the Private Branch Exchange's (PBX's) voice EF and its SIP
CS5, finds out what a phone marks by itself, and makes the branch router the trust boundary;
`voip-qos-priority-queue` shapes the WAN to 2 Mbit/s, fills it with an upload, and gives EF a
policed strict-priority lane in front of it; `voip-rtp-quality-jitter-and-loss` reads jitter and
loss from RTCP.

## Summary

- DiffServ marks each packet at the edge with a 6-bit DSCP, and every router inside treats each
  class the same way, with no state per call.
- Voice audio is marked EF (46). SIP signaling is CS5 (40) in RFC 4594 and CS3 (24) in Cisco's
  design, so check which plan your network follows.
- In a single FIFO queue, small voice packets wait behind bulk data. That wait is the delay, and its
  variation is the jitter.
- A low-latency queue sends EF first, so a voice packet waits at most for the frame already on the
  wire. The policer keeps EF from starving everything else, and admission control keeps the policer
  from cutting into calls.
- The access switch is the trust boundary: it keeps the phone's marks and rewrites the PC's.
- Internet providers usually reset DSCP to 0, so your marks protect your own uplink and private WAN,
  not the public Internet.
- RTCP reports loss and jitter during the call. RTCP-XR adds discards, bursts and quality scores.
- The E-model subtracts each impairment from R. At 2% random loss on G.711, concealment alone is
  worth more than 20 points.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| DSCP | the 6-bit field in the IP header that names a packet's forwarding class | DSCP markings for voice and signaling |
| Expedited Forwarding (EF) | the class for voice audio, DSCP 46, meant to meet short or empty queues | DSCP markings for voice and signaling |
| Class Selector (CS) | the eight codepoints kept compatible with the old IP Precedence values, such as CS5 and CS3 | DSCP markings for voice and signaling |
| Low-Latency Queuing (LLQ) | a strict-priority queue for EF, capped by a policer | Queuing for voice: why FIFO breaks calls and how LLQ fixes them |
| Policer | a rate limiter that drops what exceeds its limit | DSCP markings; Queuing for voice |
| Trust boundary | the port where the network decides whether to keep or reset a device's marks | Trust boundaries and DSCP across the public Internet |
| DSCP bleaching | resetting the DSCP to 0 at a provider's edge | Trust boundaries and DSCP across the public Internet |
| Voice VLAN | a separate VLAN for the phone on the same switch port as the PC | Trust boundaries and DSCP across the public Internet |
| Fraction lost | packets lost out of packets expected since the last RTCP report, as a number out of 256 | Measuring jitter and loss with RTCP and RTCP-XR |
| Discard rate | the share of packets that arrived but that the jitter buffer threw away | Measuring jitter and loss with RTCP and RTCP-XR |
| Ie-eff | the E-model's impairment for the codec and packet loss together | Scoring a call: the E-model, R and MOS |
| Bpl | how robust a codec and its concealment are to packet loss | Scoring a call: the E-model, R and MOS |

## Check your understanding

1. What DSCP values and 802.1Q PCP values are standard for VoIP media and SIP signaling?

   <details class="deeper"><summary>Answer</summary>

   Voice media (RTP) uses **DSCP EF (46)** and **802.1Q PCP 5**. SIP signaling uses **DSCP CS5
   (40)** per RFC 4594, or **CS3 (24)** in Cisco-style designs (legacy **AF31, 26**), usually with
   **802.1Q PCP 3**.

   </details>

2. Why does a single 1,500-byte TCP packet hurt voice on a slow link even when the link is not
   dropped?

   <details class="deeper"><summary>Answer</summary>

   A queue of 1,500-byte TCP frames creates large, variable queuing delay (jitter) for tiny 200-byte
   voice packets behind them; on very slow links, even serializing one 1,500-byte frame delays the
   voice packet behind it.

   </details>

3. What does RTCP-XR report that a standard RFC 3550 RTCP Receiver Report cannot?

   <details class="deeper"><summary>Answer</summary>

   RTCP-XR (RFC 3611) adds jitter-buffer **discard rate** (packets that arrived too late to play),
   **burst vs gap loss density**, end-system delay, and estimated **R-factor / MOS**.

   </details>

4. Why must an access switch enforce a QoS trust boundary on PC ports?

   <details class="deeper"><summary>Answer</summary>

   To prevent untrusted user devices or applications from marking bulk traffic as DSCP EF (46) and
   filling the voice priority queue.

   </details>

5. What do a jitter buffer's nominal delay and a packet's discard have to do with each other?

   <details class="deeper"><summary>Answer</summary>

   The nominal delay is how long an on-time packet waits before play-out (RFC 3611 §4.7.7). A packet
   delayed by more than the buffer allows arrives after its play-out time and is discarded. A bigger
   buffer discards less but adds its delay to every packet's one-way delay.

   </details>

6. Why does the E-model's R start at 93.2 and not 100, and what is the highest MOS it can give?

   <details class="deeper"><summary>Answer</summary>

   93.2 is what G.107's equations give with every input at its Table 3 default: ordinary handset
   loudness, noise and quantization still cost a few points. Annex B caps the estimated MOS at 4.5
   for R above 100.

   </details>

## Where you'll see this

- `labs/qos` (`qos-reading-diffserv-classes`, `qos-diffserv`, `qos-reading-rates-and-queues`,
  `qos-policing-shaping`, `qos-queuing-aqm`): hands-on DiffServ marking, policing, shaping and
  queuing labs.
- `voip-reading-troubleshooting-voip`: using Wireshark's RTP stream analysis and RTCP telemetry to
  isolate jitter, loss and QoS misconfigurations.

## Reference

- [RFC 4594](https://www.rfc-editor.org/rfc/rfc4594.html): Configuration Guidelines for DiffServ Service Classes (§4.1 Telephony / EF, §4.2 Signaling / CS5)
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246.html): An Expedited Forwarding PHB (Per-Hop Behavior) (DSCP 46); B. Davie and others, March 2002, §1.1 replacing RFC 2598 for a more rigorous definition
- [RFC 2474](https://www.rfc-editor.org/rfc/rfc2474.html): Definition of the Differentiated Services Field (DS Field) in the IPv4 and IPv6 Headers
- [RFC 3550 §6.4.1](https://www.rfc-editor.org/rfc/rfc3550.html#section-6.4.1): RTCP Sender/Receiver Report interarrival jitter formula and fraction lost
- [RFC 3611 §4.7](https://www.rfc-editor.org/rfc/rfc3611.html#section-4.7): RTP Control Protocol Extended Reports (RTCP XR) — VoIP Metrics Report Block
- [Cisco Enterprise QoS Solution Reference Network Design Guide](https://www.cisco.com/c/en/us/td/docs/solutions/Enterprise/WAN_and_MAN/QoS_SRND/QoS-SRND-Book.html): call signaling marked CS3 (formerly AF31), CoS 3
- [IEEE 802.1Q priority code points (PCP 5 = voice)](https://en.wikipedia.org/wiki/IEEE_P802.1p)
- [ITU-T G.114](https://www.itu.int/rec/T-REC-G.114): One-way transmission time (most users satisfied below 150 ms one way)
- [ITU-T G.131 (11/2003)](https://www.itu.int/rec/T-REC-G.131-200311-I/en): Talker echo and its control (§3: the 25 ms threshold of former editions, still valid with 600-ohm hybrids)
- A. Mankin (ed.) et al., ["Resource ReSerVation Protocol (RSVP) Version 1 Applicability Statement", RFC 2208](https://www.rfc-editor.org/rfc/rfc2208.html), September 1997: resource needs grow with the number of sessions, many small reservations on a fast link overtax routers, not yet appropriate on high-bandwidth backbones (DSCP markings for voice and signaling)
- S. Blake et al., ["An Architecture for Differentiated Services", RFC 2475](https://www.rfc-editor.org/rfc/rfc2475.html), December 1998: scalability by aggregating classification state, complex functions only at boundaries, no per-flow state in the core (DSCP markings for voice and signaling)
- V. Jacobson, K. Nichols and K. Poduri, ["An Expedited Forwarding PHB", RFC 2598](https://www.rfc-editor.org/rfc/rfc2598.html), June 1999: virtual leased line, queues arise when arrival rate exceeds departure rate (DSCP markings for voice and signaling)
- ITU-T, [Recommendation G.107 (06/2015), "The E-model: a computational model for use in transmission planning"](https://www.itu.int/rec/T-REC-G.107-201506-I/en): §1 planning only, §7.1 equation 7-1, §7.5 equation 7-29 for Ie-eff and BurstR, Table 2 (A = 0 wirebound), Table 3 defaults and R = 93.2, Annex B equation B-4 (R to MOS-CQE) and Table B.1 (Scoring a call)
- ITU-T, [Recommendation G.113 (09/2024), "Transmission impairments due to speech processing"](https://www.itu.int/rec/T-REC-G.113-202409-I/en): Appendix I, Table I.1 (G.711 Ie = 0), Table I.4 (Ie and Bpl: G.711 4.3 without and 25.1 with Appendix I concealment; G.729A with Annex B 11 and 19.0) and the note that loss counts at the jitter buffer's output (What each impairment actually sounds like; Scoring a call)
- [RFC 3611 §4.7.1, §4.7.6 and §4.7.7](https://www.rfc-editor.org/rfc/rfc3611.html#section-4.7.6): loss and discard rates, PLC types (standard, enhanced, disabled), jitter buffer adaptive or non-adaptive, jitter buffer rate, nominal, maximum and absolute maximum delay (What each impairment actually sounds like)
- K. Nichols, S. Blake, F. Baker and D. Black, ["Definition of the Differentiated Services Field (DS Field) in the IPv4 and IPv6 Headers", RFC 2474](https://www.rfc-editor.org/rfc/rfc2474.html), December 1998: §3 the DS field supersedes the IPv4 TOS octet and IPv6 Traffic Class, no compatibility with the TOS bits, boundary re-marking presumed; §4 and §4.2.2 Class Selector codepoints kept compatible with IP Precedence (Why the numbers look the way they do)
- J. Babiarz, K. Chan and F. Baker, ["Configuration Guidelines for DiffServ Service Classes", RFC 4594](https://www.rfc-editor.org/rfc/rfc4594.html), August 2006: §4.1 Telephony class for inelastic sources, forwarded as soon as possible, call admission control and engineered capacity; §4.2 Signaling class for short intermittent flows, minimum bandwidth assurance, ring clipping; authors' names from Authors' Addresses (DSCP markings for voice and signaling)
- J. Heinanen, F. Baker, W. Weiss and J. Wroclawski, ["Assured Forwarding PHB Group", RFC 2597](https://www.rfc-editor.org/rfc/rfc2597.html), June 1999: drop precedence within an AF class (DSCP markings for voice and signaling)
- [RFC 4594 Figure 3, §4.3 and §4.4](https://www.rfc-editor.org/rfc/rfc4594.html#section-4.3): AF41/AF42/AF43 for Multimedia Conferencing and its rates and loss order, CS4 Real-Time Interactive, CS3 Broadcast Video (DSCP markings for voice and signaling)
- Cisco, ["Configure IOS Catalyst Switches to Connect Cisco IP Phones Configuration Example"](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-4500-series-switches/69632-configuring-cat-ip-phone.html): the phone's three-port switch with a PC port, a data VLAN and a voice VLAN on one port, default CoS 5 for voice and 3 for voice control (Trust boundaries)
- Cisco, ["Configure Link Layer Discovery Protocol (LLDP) Media Endpoint Discovery (MED) Network Policy on a Switch"](https://www.cisco.com/c/en/us/support/docs/smb/switches/cisco-small-business-300-series-managed-switches/smb5819-configure-link-layer-discovery-protocol-lldp-media-endpoint.html): Network Policy discovery tells a phone its VLAN; the policy carries the voice VLAN, 802.1p priority and DSCP (Trust boundaries)
- [RFC 3261 §17](https://www.rfc-editor.org/rfc/rfc3261.html#section-17), J. Rosenberg et al., June 2002: UDP retransmission starts at T1 (500 ms default) (DSCP markings for voice and signaling)
