# Voice quality and QoS: DSCP markings, priority queuing and RTCP metrics

A single G.711 Voice over IP (VoIP) phone call uses only 87.2 kbit/s at Layer 2—a tiny slice of a
100 Mbit/s or gigabit link. Yet one person uploading a large backup over a branch Wide Area Network
(WAN) can ruin every call in the building in seconds.

Why? Because small Real-time Transport Protocol (RTP) voice packets get trapped behind 1,500-byte
Transmission Control Protocol (TCP) packets in router queues. **Quality of Service (QoS)** fixes
that in three steps: tag voice packets with **Differentiated Services (DiffServ)** markings, give
them a capped express lane at every bottleneck, and stop untrusted devices from spoofing those
tags. Meanwhile, **RTP Control Protocol (RTCP)** reports measure call health in flight so you can
spot trouble before users complain.

## DSCP markings for voice and signalling

**The problem.** A router forwarding 50,000 packets per second cannot open every User Datagram
Protocol (UDP) payload to guess which packets are phone calls and which are file backups. It needs
a simple label in the Internet Protocol (IP) header.

**The fix.** **Differentiated Services Code Point (DSCP)** is a 6-bit field in the IP header
(Request for Comments (RFC) 2474) that names each packet's forwarding class. At Layer 2, an
Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual LAN (VLAN) tag carries a
matching 3-bit **Priority Code Point (PCP)**.

RFC 4594 recommends markings for telephony, though vendor designs vary on Session Initiation
Protocol (SIP) signalling. Voice media uses **Expedited Forwarding (EF, DSCP 46)** (RFC 3246). For
SIP signalling, RFC 4594 §4.2 recommends **Class Selector 5 (CS5, DSCP 40)**, Cisco's widely copied
enterprise design uses **CS3 (DSCP 24)**, and older Cisco phones marked **Assured Forwarding 31
(AF31, DSCP 26)**. You will meet all three in real networks.

| VoIP traffic | DiffServ class | DSCP (decimal / binary) | 802.1Q PCP | Queuing treatment |
|---|---|---|---|---|
| **RTP voice media** | **EF** (RFC 3246) | **46** (`101110`) | **5** | Strict priority (Low-Latency Queuing, LLQ) with policer |
| **SIP signalling** | **CS5** (RFC 4594 §4.2), or **CS3** (Cisco designs), or legacy **AF31** | **40** (`101000`), **24** (`011000`) or **26** (`011010`) | **3** (common practice) | Guaranteed bandwidth queue (not strict priority) |
| **Bulk data / web** | **DF / BE** (Default Forwarding, Best Effort) | **0** (`000000`) | **0** | Best effort (absorbs congestion) |

Why does SIP signalling get a guaranteed-bandwidth class like **CS5 or CS3** instead of **EF**? A
lost SIP `INVITE` or `BYE` can tolerate 30 ms of delay and retransmits cleanly, whereas RTP audio
cannot. Reserving EF strictly for real-time media keeps the priority queue tiny and predictable.

```figure
type: header
title: "The IPv4 DiffServ byte marked DSCP EF (46) for RTP voice"
width: 8
note: "Layout from RFC 2474 §3 and RFC 3246 (EF = 101110 = 46; hex byte 0xb8 when ECN = 00)."
fields:
  - {name: DSCP, bits: 6, value: "46 (101110)", highlight: true, about: "Expedited Forwarding (EF) for low-delay voice media"}
  - {name: ECN, bits: 2, value: "00", about: "Explicit Congestion Notification (Not-ECT for UDP voice)"}
```

For a full treatment of DiffServ classes, per-hop behaviours, policing, shaping and Active Queue
Management (AQM), see the dedicated QoS module (`labs/11-qos`: `qos-reading-diffserv-classes`,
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
   First (OSPF) and Border Gateway Protocol (BGP)—along with SIP signalling and business data.

```mermaid
flowchart LR
  P["Incoming packets"] --> C{"Classify by DSCP"}
  C -- "EF (46)" --> Q1["Strict Priority Queue<br/>(LLQ + policer cap)"]
  C -- "CS5 (40) / CS3 (24)" --> Q2["Signalling Queue<br/>(guaranteed bandwidth)"]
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
title: "Why the priority queue needs a policer"
text: "See what happens when EF traffic exceeds the LLQ policer cap: excess EF is dropped rather than starving SIP signalling and routing protocols."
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
  - caption: "What you end with: the cap kept 8 Mbit/s free, so SIP signalling (CS3), OSPF routing and data keep flowing and no routing adjacency drops. But every call now loses packets. The real fix is Call Admission Control (CAC): refuse or reroute call #23 before the voice lane overflows."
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
over the public Internet, do Internet Service Providers (ISPs) honour your markings?

**The fix.** Two rules govern every enterprise QoS deployment:

1. **Enforce a trust boundary at the access switch:** the **trust boundary** is the port where the
   network decides whether to keep a device's DSCP tags or reset them. Trust DSCP EF/CS3 **only**
   from authenticated IP phones—for example on the voice VLAN, discovered via Link Layer Discovery
   Protocol for Media Endpoint Devices (LLDP-MED). Remark ordinary PC ports to DSCP 0 (Best Effort)
   on ingress.
2. **Expect DSCP bleaching on the public Internet:** transit ISPs almost always reset (bleach) DSCP
   to `0` at their peering edge so one customer cannot steal priority from another. End-to-end
   DiffServ QoS works on **private WANs, Multiprotocol Label Switching (MPLS) Virtual Private
   Networks (VPNs) with a QoS Service Level Agreement (SLA), and enterprise campuses**—not the
   best-effort public Internet.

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
  - caption: "r1 prioritises RTP out the office uplink with DSCP EF (46) — protecting the local upload bottleneck."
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

Because standard RTCP cannot tell 2% random loss apart from a 2-second burst dropout—or report
late jitter-buffer discards—**RTCP Extended Reports (RTCP-XR)** (RFC 3611 §4.7 VoIP Metrics Report
Block) add four key details:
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

## What each impairment actually sounds like

When a user describes a bad call, their symptoms narrow down the root cause immediately:

| What the caller hears | Most likely network cause | Where to look |
|---|---|---|
| **Talk-over / awkward pauses** ("they keep interrupting me") | High **one-way delay** (> 150 ms) | Propagation distance, bufferbloat, oversized jitter buffer |
| **Robotic, metallic or choppy speech** | High **jitter** (late discards) or **2–5% packet loss** | RTCP jitter & discard rate, missing LLQ, Wi-Fi interference |
| **Whole words or half-seconds vanish** | **Burst packet loss** (tail drops, link flaps, Wi-Fi roaming) | Interface output drops, LLQ policer drops, wireless handoffs |
| **Hearing your own voice echoed back** | **Acoustic or hybrid echo** made audible by delay (from about 25 ms one way, International Telecommunication Union, Telecommunication Standardization Sector (ITU-T) G.131) | Speakerphone echo canceller, analogue Public Switched Telephone Network (PSTN) gateway |
| **Brief clicks or muffled syllables** | **Isolated 1% loss** partially masked by Packet Loss Concealment (PLC) | Minor link errors or occasional congestion |
| **Call connects cleanly, total silence one way** | **Network Address Translation (NAT) / firewall blocking RTP** (not a QoS issue) | Session Description Protocol (SDP) `c=`/`m=` IP & ports, symmetric RTP, firewall rules |

```quiz
question: "An engineer configures a strict-priority queue (LLQ) for DSCP EF on a 10 Mbit/s WAN link, with NO bandwidth cap (policer). What is the risk?"
choices:
  - text: "RTP voice packets will get higher jitter"
    why: "Uncapped strict priority still serves EF first, so voice delay stays low until the link itself saturates."
  - text: "A surge of EF traffic (or misclassified flows) can consume 100% of the link and starve routing protocols, SIP signalling and all data traffic"
    correct: true
    why: "Because a strict-priority queue always empties before lower queues, it must be bounded by a policer so EF cannot starve control-plane protocols like OSPF, BGP or SIP CS3."
  - text: "The router will remark EF packets to CS3"
    why: "Omitting a policer does not remark DSCP values; it leaves the priority queue unbounded."
```

```quiz
question: "Why should SIP signalling (INVITE, REGISTER, BYE) get a signalling class such as CS5 (40) or CS3 (24) rather than EF (46)?"
choices:
  - text: "Because SIP is not as delay-sensitive as real-time RTP audio, and keeping EF exclusively for voice keeps the strict-priority queue tiny and predictable"
    correct: true
    why: "RFC 4594 §4.2 puts Signaling in CS5 with a rate (guaranteed bandwidth) queue (many enterprise designs use CS3 instead), reserving EF strictly for real-time media so large SIP messages (e.g. 1,200-byte INVITEs) never add jitter to RTP."
  - text: "Because routers drop TCP packets marked EF"
    why: "Routers do not automatically drop TCP in EF; the separation is a QoS design choice to keep the priority queue small."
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
  - text: "Yes — because the ISP is required by RFC 4594 to honour DSCP EF"
    why: "Public Internet ISPs are not required to honour customer DSCP markings and routinely reset them to 0 unless a QoS SLA is contracted."
```

*In the labs:* `voip-qos-marking` marks the Private Branch Exchange's (PBX's) voice EF and its SIP
CS5, finds out what a phone marks by itself, and makes the branch router the trust boundary;
`voip-qos-priority-queue` shapes the WAN to 2 Mbit/s, fills it with an upload, and gives EF a
policed strict-priority lane in front of it; `voip-rtp-quality-jitter-and-loss` reads jitter and
loss from RTCP.

## Check your understanding

1. What DSCP values and 802.1Q PCP values are standard for VoIP media and SIP signalling?

   <details class="deeper"><summary>Answer</summary>

   Voice media (RTP) uses **DSCP EF (46)** and **802.1Q PCP 5**. SIP signalling uses **DSCP CS5
   (40)** per RFC 4594, or **CS3 (24)** in Cisco-style designs (legacy **AF31, 26**), usually with
   **802.1Q PCP 3**.

   </details>

2. Why does a single 1,500-byte TCP packet hurt voice on a slow link even when the link is not
   dropped?

   <details class="deeper"><summary>Answer</summary>

   A queue of 1,500-byte TCP frames creates large, variable queuing delay (jitter) for tiny 200-byte
   voice packets behind them; on very slow links, even serialising one 1,500-byte frame delays the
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

## Where you'll see this

- `labs/11-qos` (`qos-reading-diffserv-classes`, `qos-diffserv`, `qos-reading-rates-and-queues`,
  `qos-policing-shaping`, `qos-queuing-aqm`): hands-on DiffServ marking, policing, shaping and
  queuing labs.
- `voip-reading-troubleshooting-voip`: using Wireshark's RTP stream analysis and RTCP telemetry to
  isolate jitter, loss and QoS misconfigurations.

## Reference

- [RFC 4594](https://www.rfc-editor.org/rfc/rfc4594): Configuration Guidelines for DiffServ Service Classes (§4.1 Telephony / EF, §4.2 Signaling / CS5)
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246): An Expedited Forwarding PHB (Per-Hop Behavior) (DSCP 46)
- [RFC 2474](https://www.rfc-editor.org/rfc/rfc2474): Definition of the Differentiated Services Field (DS Field) in the IPv4 and IPv6 Headers
- [RFC 3550 §6.4.1](https://www.rfc-editor.org/rfc/rfc3550#section-6.4.1): RTCP Sender/Receiver Report interarrival jitter formula and fraction lost
- [RFC 3611 §4.7](https://www.rfc-editor.org/rfc/rfc3611#section-4.7): RTP Control Protocol Extended Reports (RTCP XR) — VoIP Metrics Report Block
- [Cisco Enterprise QoS Solution Reference Network Design Guide](https://www.cisco.com/c/en/us/td/docs/solutions/Enterprise/WAN_and_MAN/QoS_SRND/QoS-SRND-Book.html): call signalling marked CS3 (formerly AF31), CoS 3
- [IEEE 802.1Q priority code points (PCP 5 = voice)](https://en.wikipedia.org/wiki/IEEE_P802.1p)
