# SD-WAN: many links, one policy

## Introduction

**The problem.** Most branches today have more than one way out. There is a private Wide Area Network (WAN) line
from a carrier, a broadband line, and often a 4G or 5G mobile router as well. The classic design
used them badly. The private WAN carried everything. The broadband sat idle as a backup. It took
over only when the private line went completely dead, usually after a routing protocol timed out.
Meanwhile the private line could be congested and lose 3% of its packets. Every phone call on it
suffered, because "slow and lossy" is not "down".

**What SD-WAN is.** The name **Software-Defined Wide Area Network (SD-WAN)** covers the products that fix this. The ideas
are not new or secret. The lab `wan-sd-wan-by-hand` builds each one from parts you have already
used. This lesson explains what the products do, in their own words, so that both the lab and the
product data sheets make sense.

An informational Request for Comments (RFC) from the Internet Engineering Task Force (IETF), RFC
10090, lists four key characteristics of an SD-WAN: it can use several kinds of underlay network,
private and public (*transport augmentation*); branch traffic can go straight to the Internet
instead of through head office (*direct Internet breakout*); traffic can be steered by fields other
than the destination address (*policy-based steering*); and it can be steered by measured delay,
loss and jitter (*performance-based forwarding*) (RFC 10090 §1).

**Where it came from.** A well-documented case of central software deciding what every WAN link
carries, at very large scale, is Google's B4: in 2013 Google engineers described this private WAN
between their data centers. The part "The parts of an SD-WAN" tells that story, under "A
software-defined WAN at scale: Google's B4". A branch SD-WAN is a different problem, but it has the
same two parts: a controller holding the policy, and edges that measure and steer. The pieces it is
built from are older: an early Internet Protocol Security (IPsec) architecture dates from 1995, the
Border Gateway Protocol (BGP) from 1989, and Bidirectional Forwarding Detection (BFD) from 2010.
Each one's story is in a "Going deeper" fold in the part that teaches it.

**Where it's used today.** SD-WAN is bought in two ways. A company can run a vendor's product
itself, such as Cisco Catalyst SD-WAN, whose application-aware routing this lesson looks at in "How
an edge decides". Or it can buy SD-WAN as a service: the MEF Forum's standard MEF 70.2 (October
2023) describes a service deployment as an agreement between an SD-WAN Subscriber, the buyer, and an
SD-WAN Service Provider, the seller. Between edges and their controller, the control plane is often
each vendor's own: RFC 10090's abstract offers BGP as "a standards-based mechanism" for information
that may otherwise travel in "proprietary SD-WAN control plane mechanisms". The MEF Forum, now the
Mplify Alliance, followed in June 2025 with Mplify 119, a Universal SD-WAN Edge meant to join a
service alongside other vendors' edges and controllers. The lesson `wan-reading-overlay-scale` tells
the MEF standard's story.

**Where this lesson fits.** This is the first lesson of the SD-WAN and Secure Access Service Edge (SASE) area, and of its first
module, SD-WAN overlays. It names the parts and the words. The lab `wan-sd-wan-by-hand` then builds
them between two sites, `wan-reading-overlay-scale` and `wan-reading-overlay-control` grow them to
many sites with a controller, the `wan-overlay-mesh` series builds that, and
`wan-overlay-troubleshooting` has you find faults in it. The area's later modules go on to measuring
and choosing paths, recognizing applications, the Security Service Edge (SSE), and designing and
running an SD-WAN.

## Before you start

- WAN tunnels, from the module on virtual private networks (VPNs): what a tunnel is, and how a WireGuard tunnel knows its peer by a public key.
- Border Gateway Protocol (BGP): two routers open a session and exchange routes over it. Its timers are explained here.
- Network Address Translation (NAT): many hosts share one public address. The comparison of tunnel protocols uses it.
- The User Datagram Protocol (UDP) sends single packets with no resend, and the Transmission Control Protocol (TCP) resends what is lost.

## Words first: delay, jitter and loss

When users complain that "the network is slow," three completely different physical failures can
produce that symptom: a long path, a fluctuating queue, or dropped packets. Treating them as one
problem leads to the wrong fix, so every steering policy starts by separating three numbers that
describe how good a path is right now:

- **Delay** (latency): how long a packet takes from one end to the other. Usually measured as the
  round-trip time (RTT), what `ping` prints.
- **Jitter**: how much the delay varies from packet to packet. A voice call can live with a steady
  80 ms. It suffers when packets arrive 20 ms, then 120 ms, then 40 ms apart, because the phone's
  playout buffer runs dry or overflows.
- **Loss**: the share of packets that never arrive.

Think of a bus route. Delay is how long the trip takes. Jitter is how much that time changes from
one bus to the next: a timetable can cope with a slow route, not with one that is sometimes
5 minutes and sometimes 25. Loss is the bus that never comes.

**One way or round trip.** Voice quality depends on the *one-way* delay, from mouth to ear.
Cisco's guide says that as delay rises, talkers and listeners become unsynchronized. The
International Telecommunication Union's standards arm (ITU-T) has a planning guide for it, G.114.
Cisco's voice-delay guide tabulates G.114's bands: 0 to 150 ms one way is acceptable for most
user applications, and above 400 ms is unacceptable for general network planning. ITU-T's own
summary says 400 ms should not be exceeded and that highly interactive uses can be affected by much
lower delays ([Cisco](https://www.cisco.com/c/en/us/support/docs/voice/voice-quality/5125-delay-details.html);
[ITU-T G.114 summary](https://www.itu.int/dms_pubrec/itu-t/rec/g/T-REC-G.114-200305-I!!SUM-HTM-E.htm)).

Measuring true one-way delay requires synchronized clocks at both ends: Request for Comments (RFC) 7679 says the two ends must synchronize very closely ([RFC 7679 §3.5](https://www.rfc-editor.org/rfc/rfc7679.html#section-3.5)). So most SD-WAN products, and the lab, work with RTT and treat half of it as
a rough one-way figure.

A path with 150 ms RTT is about 75 ms each way: well inside the 150 ms
band. That halving is a simplification, and it is wrong on asymmetric paths. In the lab
the delay is added in one direction only, so the 150 ms is really all on the way out.

**A worked example.** An edge sends one probe a second down a tunnel. It gets these five RTTs
back, in milliseconds: 22, 24, 21, 60, 23.

- **Delay:** the average is (22 + 24 + 21 + 60 + 23) ÷ 5 = 30 ms.
- **Jitter:** the changes between neighbors are 2, 3, 39 and 37 ms. Their average, one simple
  measure of jitter, is 81 ÷ 4 ≈ 20 ms.
- **Loss:** no probe was lost, so loss is 0%.

One slow probe (60 ms) barely moved the average delay, but it made the jitter large. Jitter is the
number that notices a queue filling and emptying.

Here are the three numbers from a real run of the lab `wan-sd-wan-by-hand`. Two outputs: a `ping`
from the branch PC `pc1` while the private WAN was delayed, and the edge's own probe summary while
the broadband line at head office was unplugged. The lab's two tunnels are called wgm (over the
private WAN) and wgi (over broadband), and sla-steer is its probe script. Later sections explain both.

```show
title: Delay, jitter and loss, read from real outputs
text: "Two outputs from wan-sd-wan-by-hand: pc1's ping across the delayed private WAN (Part 2), and edge1's probe summary with head office's broadband cable pulled (Part 3)."
simplifies: "ping's per-packet lines are cut; mdev is ping's own spread figure, not RFC 3550 jitter. The two outputs come from different moments of the same run."
scene:
  - {type: terminal, id: pc1, host: "root@pc1", prompt: "#", from: "wan-sd-wan-by-hand README run, Part 2 (netem delay 150ms on mpls)"}
  - {type: terminal, id: edge1, host: "root@edge1", prompt: "#", from: "wan-sd-wan-by-hand README run, Part 3 (inet:eth2 down)"}
simulate:
  - caption: "Delay. pc1 pings srv three times across the private WAN, which now adds 150 ms. The average round trip, avg, is 151 ms."
    run:
      pc1:
        cmd: ping -c3 -W1 10.9.0.10
        out: |
          …
          rtt min/avg/max/mdev = 150.320/151.050/152.458/0.995 ms
        hl: {"151.050": warn}
  - caption: "The lab adds those 150 ms only to packets going toward head office. Halving the round trip would guess 75 ms each way; the truth is about 150 ms out and almost nothing back."
    run:
      pc1:
        hl: {"151.050": info}
  - caption: "Jitter. The fastest and slowest replies, min and max, are only 2.1 ms apart, and mdev, ping's measure of spread, is about 1 ms. Slow, but steady."
    run:
      pc1:
        hl: {"150.320": ok, "152.458": ok, "0.995": ok}
  - caption: "Loss. On edge1, sla-steer's last five probes on wgi all went unanswered: loss 100%. Its rtt of 0.0 ms means no reply came back at all, not a fast path."
    run:
      edge1:
        cmd: cat /run/sla-steer/status
        out: |
          05:22:23
          path wgm: rtt 155.6 ms, loss 0%
          path wgi: rtt 0.0 ms, loss 100%
        hl: {"loss 100%": bad, "rtt 0.0 ms": muted}
  - caption: "In the end, three numbers named three different problems: wgm was slow but steady and lost nothing, and wgi was not slow at all, it was dead."
    run:
      edge1:
        hl: {"rtt 155.6 ms": warn, "loss 0%": ok, "loss 100%": bad}
```

<details class="deeper"><summary>Going deeper: how RTP measures jitter</summary>


Voice and video travel in the Real-time Transport Protocol (RTP), and its receivers report jitter
in the RTP Control Protocol. RFC 3550, one of the Internet's standards
documents, fixes the formula in §6.4.1, so that every implementation's number means the same thing.

For packets *i* and *j*, with *S* the sender's RTP
timestamp and *R* the arrival time in the same units, the change in transit time is
D(i,j) = (R<sub>j</sub> − R<sub>i</sub>) − (S<sub>j</sub> − S<sub>i</sub>). Each new packet
updates a running estimate:

J(i) = J(i−1) + (|D(i−1,i)| − J(i−1)) ÷ 16

The RFC calls this the optimal first-order estimator and says the gain of 1/16 gives good noise
reduction with a reasonable rate of convergence.

In practice one spike moves J only by a
sixteenth of its size. Fed the example's four changes (2, 3, 39, 37 ms) starting at 0, J becomes
0.13, 0.30, 2.72 and 4.87 ms: much calmer than the plain average of 20 ms. Two jitter figures for
the same path can therefore differ by a factor of four just because they are computed
differently; when you compare a product's jitter with a service level, check which formula it
uses.

RFC 3393 defines the related Internet Protocol (IP) Performance Metrics term, *IP packet delay
variation* (ipdv), for one-way delay differences between packets.

Note that RFC 3550 jitter uses *one-way* transit differences: the clock offset between the two
ends cancels out because only differences are used. A probe that only sees round trips measures
the variation of the sum of both directions.

**RTP's jitter formula.** Schulzrinne of Columbia University, Casner, Frederick and Jacobson published RFC 3550 in July 2003. It
replaced RFC 1889, and it says most of its text is identical to that earlier RFC and nothing changed
on the wire ([RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html)).

</details>

Different applications care about different numbers:

| Traffic | Bandwidth | Delay | Jitter | Loss | Good path |
|---|---|---|---|---|---|
| Voice and video calls | small | low matters | low matters | very low matters | whichever is cleanest now |
| Interactive apps (point of sale, remote desktop) | small | low matters | some | low | low-delay path |
| Backups, software updates | large | does not matter | does not matter | TCP resends lost packets | the cheap, big one |

A **service level** for a class of traffic is a set of limits, for example "voice: RTT under 150
ms, jitter under 30 ms, loss under 1%". (Vendors call it an SLA class, after the carrier's Service
Level Agreement.) Separate classes let each kind of traffic use whichever path currently
meets its limits. The price is continuous probe traffic and a policy to keep in sync across sites.
The numbers are the operator's choice, not a standard. The lab's voice class is "RTT at most 100 ms,
loss at most 5%", and it ignores jitter.

```quiz
question: "Five probes on each tunnel came back in these times (ms). wgm: 40, 41, 40, 42, 41. wgi: 20, 60, 15, 70, 25. Which tunnel suits voice better right now?"
choices:
  - text: "wgm: its average is a little higher, but its jitter is tiny"
    correct: true
    why: "Averages are 40.8 ms on wgm and 38 ms on wgi, almost equal. The changes between neighbors average 1.25 ms on wgm and about 46 ms on wgi, which would starve or overflow a phone's playout buffer."
  - text: "wgi: its average delay is lower"
    why: "Lower by under 3 ms, which no caller hears. Its delay swings by 40 to 55 ms from one packet to the next, and that is what breaks a call."
  - text: "Either: both are far under 150 ms one way"
    why: "That checks delay only. Voice also needs steady delay, and wgi's is anything but."
```

## The parts of an SD-WAN

```mermaid
flowchart TB
  ctl["controller / orchestrator<br/>policy, keys, configuration"]
  subgraph branch["branch site"]
    e1["edge1"]
  end
  subgraph hq["head office"]
    e2["edge2"]
  end
  ctl -. "policy and keys" .-> e1
  ctl -. "policy and keys" .-> e2
  e1 == "tunnel over private WAN" ==> e2
  e1 == "tunnel over broadband" ==> e2
  e1 -- "local breakout<br/>(straight to the Internet)" --> net(("Internet / SaaS"))
```

An SD-WAN is not one protocol; it is a stack of seven mechanisms, each solving a piece of the
problem that classic routing left behind. Knowing which part owns which job is how you diagnose a
broken path without guessing:

1. **Edges.** A router at each site, the SD-WAN *edge* (or appliance). It does the work for that
   site: tunnels, measurement, steering.
2. **Transports.** Each WAN link is a *transport*: "Multiprotocol Label Switching (MPLS)", "broadband", "Long-Term Evolution (LTE)". The edge treats them
   as interchangeable *underlays*: the networks the tunnels run on.
3. **Overlay tunnels.** The edge builds an encrypted tunnel to each other site *over each transport*,
   usually Internet Protocol Security (IPsec). With two transports, two sites get two tunnels: one per path. A routing protocol
   or the controller tells each edge which Local Area Networks (LANs) are behind which tunnel.
4. **Probes.** At an interval the vendor and operator set, the edge sends small probe packets down every tunnel
   and measures delay, jitter and loss from the replies.
   - Probes sent through the tunnel travel the same path as user data.
   - Some products use Bidirectional Forwarding Detection (BFD) inside each tunnel for this. BFD is the
     protocol routers use to notice a dead link fast. Others use their own probes.
   - Either way each tunnel always has fresh numbers.
5. **Application identification.** The edge works out what each flow is. Simple rules use
   addresses and ports: in the lab, UDP port 5004 is voice. Products add
   *deep packet inspection*: they read the server name in a Transport Layer Security (TLS)
   handshake, match the pattern of the first packets, or keep lists of the addresses big cloud
   services use.
6. **Application-aware routing.** The policy maps each application to a service level and a list of
   preferred transports. For every new flow, the edge picks a tunnel that currently meets the
   service level, preferring the first in the list. If the tunnel stops meeting it, flows move.
7. **Controller and orchestrator.** Central software that pushes policy, keys and configuration
   to every edge, so a policy change is made once rather than on 300 routers. New edges can be
   shipped to a site unconfigured, plugged in, and pull their configuration
   (**zero-touch provisioning**, or ZTP).

Products add more on top:

- forward error correction, or sending voice down two tunnels at once, so a lost packet has a copy;
- shaping per application;
- **local breakout**: Internet-bound traffic goes straight out of the branch's broadband rather
  than through head office. This suits Software as a Service (SaaS), such as office or video apps.

Follow one voice packet and one bulk transfer through those parts, as the lab builds them:

```show
title: The parts of an SD-WAN, one packet at a time
text: Step through how edge1 in wan-sd-wan-by-hand handles a voice packet and a bulk transfer from pc1 to srv at head office.
simplifies: "The lab has no controller: you type the same policy on both edges. Replies, BGP and the probes' replies are left out."
stage:
  nodes:
    pc1: {at: [60, 150], kind: host, label: pc1 (branch)}
    edge1: {at: [260, 150], label: edge1}
    mpls: {at: [500, 40], label: private WAN}
    inet: {at: [500, 260], label: broadband}
    edge2: {at: [740, 150], label: edge2}
    srv: {at: [940, 150], kind: server, label: srv (head office)}
  links: [pc1-edge1, {edge1-mpls: wgm}, {mpls-edge2: wgm}, {edge1-inet: wgi}, {inet-edge2: wgi}, edge2-srv]
tables:
  "edge1: what each part did":
    columns: [part, decision]
    rows: []
simulate:
  - caption: "Application identification. pc1 sends UDP to srv's port 5004. edge1's policy rule 100 matches that port: this is voice."
    send:
      - {path: [pc1, edge1], label: "UDP :5004", color: "#e8590c", pdu: {proto: UDP, Src address: 10.1.0.10, Dst address: 10.9.0.10, Dst port: "5004"}, tag: [Dst port]}
    tables: {"edge1: what each part did": {set: [[identify, "UDP dport 5004 = voice"]]}}
  - caption: "Application-aware routing. Rule 100 sends voice to table 100, which points at wgm, the tunnel over the private WAN, voice's preferred transport."
    send:
      - {path: [edge1, mpls, edge2, srv], label: voice, color: "#e8590c"}
    ports: {edge1:mpls: {text: "table 100 → wgm", tone: ok}}
    tables: {"edge1: what each part did": {set: [[policy, "voice → table 100 → wgm"]]}}
  - caption: "A bulk transfer to TCP port 5201 matches rule 200 instead. Table 200 points at wgi, the cheap broadband tunnel."
    send:
      - {path: [pc1, edge1, inet, edge2, srv], label: "TCP :5201 bulk", color: "#868e96"}
    ports: {edge1:inet: {text: "table 200 → wgi", tone: ok}}
    tables: {"edge1: what each part did": {set: [[policy (bulk), "bulk → table 200 → wgi"]]}}
  - caption: "Probes. Once a second, sla-steer pings edge2's address inside each tunnel, 10.200.1.2 on wgm and 10.200.2.2 on wgi, and keeps the last five answers."
    send:
      - {path: [edge1, mpls, edge2], label: "probe 10.200.1.2", color: "#1c7ed6"}
      - {path: [edge1, inet, edge2], label: "probe 10.200.2.2", color: "#1c7ed6", at: 0.3}
    tables: {"edge1: what each part did": {set: [[probes, "1 per tunnel per second"]]}}
  - caption: "In the end each class rides its own transport, and both tunnels are measured all the time, so voice can move the moment wgm stops meeting its limits."
    tables: {"edge1: what each part did": {set: [[result, "voice on wgm, bulk on wgi"]]}}
```

```quiz
question: "edge1's probe summary shows wgm breaking voice's limits, and voice's table points at wgi. Yet a capture shows the office's softphone calls still crossing wgm. Which part do you suspect first?"
choices:
  - text: "Application identification: the calls don't match the voice rule, perhaps because the softphone uses another port"
    correct: true
    why: "Only packets that match the class's rule use its table. Unmatched calls follow the main table and its hash, which never looks at the measurements."
  - text: "The probes: they must be measuring the wrong tunnel"
    why: "The probes did their job: they saw wgm go bad, and the policy moved the voice table."
  - text: "BGP: it should have withdrawn the routes via wgm"
    why: "wgm is slow, not down, so BGP correctly keeps its routes. Steering by quality is the policy's job."
```

### A software-defined WAN at scale: Google's B4

Central software deciding what every WAN link carries has already run at very large scale. In 2013
Google engineers described B4, the private WAN between Google's data centers (Jain et al. 2013, see
Reference). Most WANs, they wrote, are provisioned to 30–40% average
utilization so that almost any link or router failure can be hidden from users. That reliability
costs two to three times the bandwidth, plus high-end routers, and for B4's growth it projected an
unsustainable bill.

Google could do otherwise because it controlled both ends. Its biggest users were bulk copies
between sites that can slow down when told and give way to interactive traffic. **Its decision was
a central traffic-engineering service that knows the demand at the edges, splits flows over several
paths by priority, and hands bandwidth out again when a link fails.** Many B4 links ran near 100%,
and all averaged 70% over long periods, two to three times standard practice. The authors say their
approach does not fit every WAN. A branch SD-WAN is a different problem, a few links per site and no
control over the applications, but it has the same two parts: a controller holding the policy, and
edges that measure and steer.

```show
title: Spare capacity held back, or handed out by software
text: Three data centers and their WAN links, run the traditional way, then the B4 way.
simplifies: Three sites stand for B4's dozens; the percentages are the paper's averages, not a calculation for these links.
stage:
  nodes:
    te: {at: [500, 40], kind: server, label: traffic engineering}
    dc1: {at: [150, 230], label: data center 1}
    dc2: {at: [850, 230], label: data center 2}
    dc3: {at: [500, 390], label: data center 3}
  links: [te-dc1, te-dc2, {dc1-dc2: WAN}, {dc1-dc3: WAN}, {dc3-dc2: WAN}]
simulate:
  - caption: The traditional way. Each WAN link runs at 30–40% on average, the rest held back so a failure can be hidden.
    ports: {dc1:dc2: {text: 30–40% used, tone: warn}, dc1:dc3: {text: 30–40% used, tone: warn}, dc3:dc2: {text: 30–40% used, tone: warn}}
    send:
      - {path: [dc1, dc2], label: all traffic alike, color: "#868e96"}
  - caption: That spare capacity costs two to three times the bandwidth. For B4's growth, Google projected it would be too expensive.
  - caption: B4. A central service learns each application's demand and priority at the edges, and splits bulk copies over two paths.
    send:
      - {path: [te, dc1], label: paths + rates, color: "#1c7ed6"}
      - {path: [dc1, dc2], label: interactive, color: "#2b8a3e", at: 0.6}
      - {path: [dc1, dc3, dc2], label: bulk copy, color: "#e8590c", at: 0.8}
  - caption: "In the end, many B4 links ran near 100% and all averaged 70%. When a link fails, the service cuts the bulk copies first and interactive traffic keeps its share."
    ports: {dc1:dc2: {text: near 100%, tone: ok}, dc1:dc3: {text: near 100%, tone: ok}, dc3:dc2: {text: near 100%, tone: ok}}
```

## What a tunnel packet looks like

An overlay tunnel wraps the branch's packet, unchanged, inside a new one whose addresses are the
two edges' WAN addresses. The carrier or the Internet only ever sees the outer packet, so it
routes edge to edge; the inner addresses (the LANs) stay private and, because the tunnel is
encrypted, unreadable.

In the lab the tunnels are WireGuard, a small, modern VPN protocol that
runs over UDP. Follow one voice packet from `pc1` (10.1.0.10) to `srv` (10.9.0.10)
on UDP destination port 5004 while `edge1` sends voice into `wgm`, the tunnel over the private
WAN:

```figure
type: stack
title: A voice packet in the wgm tunnel, hop by hop (lab wan-sd-wan-by-hand)
layers:
  - {name: Outer IPv4, bytes: 20, about: "Source and destination are the two edges' WAN addresses"}
  - {name: Outer UDP, bytes: 8, about: "WireGuard's listen port, 51821 for wgm in the lab"}
  - {name: WireGuard header, bytes: 16, about: "Type 4 (data), 3 reserved bytes, receiver index, 64-bit counter"}
  - {name: Inner IPv4, bytes: 20, group: encrypted, about: "pc1's packet as it left the branch LAN"}
  - {name: Inner UDP, bytes: 8, group: encrypted}
  - {name: Voice payload, bytes: var, group: encrypted}
  - {name: Padding, bytes: "0-15", group: encrypted, about: "Zeros up to a multiple of 16 bytes, encrypted with the packet"}
  - {name: Poly1305 tag, bytes: 16, about: "Authentication tag: proves nobody changed the packet"}
hops:
  - {at: "pc1 → edge1", values: {Inner IPv4: "10.1.0.10 → 10.9.0.10", Inner UDP: "dport 5004"}, drop: [Outer IPv4, Outer UDP, WireGuard header, Padding, Poly1305 tag]}
  - {at: "edge1 → mpls", values: {Outer IPv4: "172.16.1.2 → 172.16.2.2", Outer UDP: "51821 → 51821", WireGuard header: "type 4", Inner IPv4: "(encrypted)", Inner UDP: "(encrypted)"}}
  - {at: "mpls → edge2", values: {Outer IPv4: "172.16.1.2 → 172.16.2.2", Outer UDP: "51821 → 51821", WireGuard header: "type 4", Inner IPv4: "(encrypted)", Inner UDP: "(encrypted)"}}
  - {at: "edge2 → srv", values: {Inner IPv4: "10.1.0.10 → 10.9.0.10", Inner UDP: "dport 5004"}, drop: [Outer IPv4, Outer UDP, WireGuard header, Padding, Poly1305 tag]}
```

The receiving edge needs to know three things before it can decrypt an arriving packet: whether
this is a handshake or user data, which session's keys to use, and whether an attacker is replaying
an old packet. The WireGuard protocol page gives the data message's layout that answers those three
questions:

- a 1-byte message type (4 for data), so the receiver separates data packets from handshake messages;
- 3 reserved bytes, set to zero by the sender;
- a 4-byte receiver index, which tells the far edge which session's keys decrypt the packet;
- an 8-byte counter, which forms the encryption nonce (a number used only once with each key); the receiver tracks the greatest counter seen and a window of prior values to reject replays.

That header is 16 bytes in all. Then comes the encrypted packet, padded with zeros to a multiple of
16 bytes, and a 16-byte authentication tag. With an IPv4 outer header that is
20 + 8 + 16 + 16 = **60 bytes of overhead plus up to 15 bytes of padding** on every packet. With an
IPv6 outer header (40 bytes) it is 80. This has two consequences:

- **The tunnel's MTU is smaller than the link's.** The Maximum Transmission Unit (MTU) is the
  largest packet a link carries. On a 1500-byte WAN link, a 1500-byte inner packet would become a
  1560-byte outer one. So the tunnel interface must be set smaller, and hosts must learn it.
  Otherwise big packets get fragmented or dropped. Small voice packets don't notice; file transfers do.
- **Every tunnel looks alike from outside.** The carrier sees UDP between two edge addresses and
  nothing else. It can't prioritize the voice inside, unless the edge copies a priority marking to
  the outer header.

<details class="deeper"><summary>Going deeper: padding never pushes a packet past the tunnel's MTU</summary>

The 16-byte padding would be a problem for a packet that exactly fills the tunnel: padding it
would make the outer packet bigger than planned. The Linux WireGuard driver avoids that. Its
`calculate_skb_padding()` (`drivers/net/wireguard/send.c`) pads up to the next multiple of 16 but
caps the padded size at the tunnel interface's MTU. So the rule for planning is simple: tunnel MTU
plus the fixed overhead (60 bytes over IPv4, 80 over IPv6) must fit the link's MTU.

</details>

Step through the same voice packet as it is wrapped and unwrapped:

```show
title: One voice packet, wrapped at edge1 and unwrapped at edge2
text: "Step through pc1's voice packet crossing the wgm tunnel in wan-sd-wan-by-hand. Addresses and ports are the lab's own (configs/sdwan-init.sh)."
simplifies: "The broadband tunnel wgi and the reply are left out; the carrier is drawn as one router, mpls."
stage:
  nodes:
    pc1: {at: [60, 150], kind: host, label: pc1}
    edge1: {at: [280, 150], label: edge1}
    mpls: {at: [500, 150], label: private WAN}
    edge2: {at: [720, 150], label: edge2}
    srv: {at: [940, 150], kind: server, label: srv}
  links: [pc1-edge1, {edge1-mpls: "172.16.1.2"}, {mpls-edge2: "172.16.2.2"}, edge2-srv]
simulate:
  - caption: pc1 sends a plain UDP packet to srv's port 5004. Its addresses are the two LAN addresses, which the carrier has no route for.
    send:
      - {path: [pc1, edge1], label: "UDP :5004", color: "#e8590c", pdu: {proto: UDP, Src address: 10.1.0.10, Dst address: 10.9.0.10, Dst port: "5004"}}
  - caption: "edge1 encrypts the whole packet and puts three headers in front: a WireGuard header, UDP from port 51821 to port 51821, and an IPv4 header between the two edges' private-WAN addresses."
    send:
      - {path: [edge1, mpls, edge2], label: "WireGuard type 4", color: "#1c7ed6", pdu: {proto: "IPv4 + UDP + WireGuard", Src address: 172.16.1.2, Dst address: 172.16.2.2, Ports: "51821 → 51821", Inner packet: "(encrypted)"}, tag: [Inner packet]}
    ports: {edge1:mpls: {text: "+60 bytes", tone: info}}
  - caption: The carrier routes edge to edge on the outer addresses. It cannot read the inner packet, or see that it is voice.
    ports: {mpls:edge2: {text: "sees UDP only", tone: muted}}
  - caption: "In the end edge2 checks the authentication tag, decrypts, strips the outer headers and forwards pc1's packet, unchanged, to srv."
    send:
      - {path: [edge2, srv], label: "UDP :5004", color: "#e8590c", pdu: {proto: UDP, Src address: 10.1.0.10, Dst address: 10.9.0.10, Dst port: "5004"}}
    ports: {edge2:srv: {text: "decrypted", tone: ok}}
```

```quiz
question: "A WireGuard tunnel runs over a broadband line with a 1500-byte MTU, and its outer header is IPv6 (40 bytes). What tunnel MTU keeps every outer packet within 1500 bytes?"
choices:
  - text: "1420 bytes"
    correct: true
    why: "Outer IPv6 (40) + UDP (8) + WireGuard header (16) + tag (16) = 80 bytes. Linux never pads past the tunnel MTU, so 1420 + 80 = 1500."
  - text: "1440 bytes"
    why: "That is the IPv4 answer (60 bytes of overhead). An IPv6 outer header is 20 bytes longer."
  - text: "1500 bytes: the edge fragments big packets anyway"
    why: "Fragments cost the edge and the far end work, and many paths drop them. The tunnel should be set small enough not to need them."
```

## IPsec or WireGuard for the tunnels

The labs use WireGuard. SD-WAN overlays are usually built on Internet Protocol Security (IPsec)
instead. RFC 10090, an informational RFC on how BGP is used in SD-WAN overlays, says encrypting a branch's traffic
"is usually achieved by IPsec tunnels" (§3.2), and its definitions take IPsec for granted (§2).

Both do the same job, an encrypted tunnel between two edges, but their designers made opposite bets on complexity versus flexibility.

WireGuard is one engineer's answer to IPsec's weight. Its paper calls IPsec's layering correct and
sound, but argues that it makes correct implementation and deployment prohibitive
([Donenfeld, 2017, §1](https://www.wireguard.com/papers/wireguard.pdf)). The two differ in three ways:

- **Negotiation versus versioning.** IPsec's key exchange, Internet Key Exchange version 2 (IKEv2, RFC 7296), starts by offering
  lists of algorithms, the *proposals*, and the far end picks one. That cipher agility
  lets two sites agree on algorithms that both support. WireGuard's paper says it "intentionally
  lacks cipher and protocol agility" and argues that agility "increases complexity monumentally"
  (Donenfeld's WireGuard paper, §1). Its protocol page names one fixed set of primitives, among
  them Curve25519 for the key exchange and ChaCha20-Poly1305 for encryption. If holes are found in
  them, the paper says all endpoints must update.
- **Identity and cryptokey routing.** An IPsec peer proves who it is with a pre-shared key or a
  certificate, and routing stays a separate layer. WireGuard binds authentication and routing
  together in a cryptokey routing table: a peer *is* its static public key, mapped directly to its
  allowed IP prefixes. The paper's goal ("Silence is a Virtue", §5.1) is to store no state for
  unauthenticated packets and send them no response, which makes WireGuard invisible to network scanners.
- **The wire and NAT.** IPsec data travels as Encapsulating Security Payload (ESP), IP protocol 50,
  with no transport-layer ports. WireGuard sends all packets over UDP from the start, one port per
  tunnel. To cross a NAT, ESP needs extra help:
  - RFC 3948 wraps ESP in UDP, using the same ports as IKE (UDP 4500 once NAT is detected, per RFC 3947).
  - The RFC gives its reasons for sharing the ports: one NAT mapping, one port to open in firewalls, and
    easier implementation.
  - IKE packets on that port start with 4 zero bytes (the non-ESP marker). ESP starts with its Security
    Parameters Index (SPI), the number that names the tunnel's keys, and it is never zero. So the receiver
    can tell the two apart.

So IPsec fits a company that wants certificates, compliance-mandated ciphers, and interoperability
with existing WAN hardware. WireGuard fits a lab, or any design that trades cipher negotiation for
a simpler protocol and a few lines of configuration per tunnel.

<details class="deeper"><summary>Going deeper: where the two tunnel protocols came from</summary>

**The two tunnel protocols.** IPsec and WireGuard come from different decades. An early IPsec architecture, RFC 1825, was written by Randall
Atkinson of the Naval Research Laboratory and published in August 1995 ([RFC 1825](https://www.rfc-editor.org/rfc/rfc1825.html)).
Its key exchange was later rebuilt: IKEv2, first published as RFC
4306 in December 2005 ([RFC 4306](https://www.rfc-editor.org/rfc/rfc4306.html)), replaced the three RFCs that defined version 1 ([RFC 7296 §1](https://www.rfc-editor.org/rfc/rfc7296.html#section-1)).

WireGuard is the work of Jason A. Donenfeld. His paper recalls that cryptographers Niels Ferguson and
Bruce Schneier named complexity as their main criticism of IPsec
([Donenfeld, 2017, §1 and §9](https://www.wireguard.com/papers/wireguard.pdf)). The paper
appeared at the Network and Distributed System Security Symposium in 2017, and WireGuard
entered the mainline kernel in Linux 5.6, released on 29 March 2020 ([Kernel Newbies: Linux 5.6](https://kernelnewbies.org/Linux_5.6)).

</details>

```show
title: Two ways to build the same tunnel
text: "One 84-byte ping inside each kind of tunnel, from two labs' captures, and how the two protocols differ."
simplifies: "ESP is shown with AES-GCM, as in the IPsec labs; other ciphers change its size. Outer headers are IPv4."
scene:
  type: table
  from: "captures in wan-reading-ipsec-ike (ESP) and wan-wireguard-roaming (tcpdump on hq)"
tables:
  "IPsec against WireGuard":
    columns: [question, IPsec (IKEv2 + ESP), WireGuard]
    rows: []
simulate:
  - caption: "Size. In wan-ipsec-site-to-site the 84-byte ping became a 140-byte ESP packet. In wan-wireguard-roaming tcpdump showed UDP length 128 for a ping, so 156 bytes with the outer IPv4 and UDP headers."
    tables: {"IPsec against WireGuard": {set: [[84-byte ping on the wire, 140 bytes, 156 bytes]]}}
  - caption: "Ciphers. IKEv2 offers proposals and the far end picks one. WireGuard has one fixed set: to change it, every edge needs new software."
    tables: {"IPsec against WireGuard": {set: [[ciphers, negotiated (proposals), one fixed set]]}}
  - caption: Identity. IPsec peers prove themselves with a pre-shared key or a certificate; a WireGuard peer is known by its public key alone.
    tables: {"IPsec against WireGuard": {set: [[who the peer is, pre-shared key or certificate, its static public key]]}}
  - caption: "The wire. ESP has no ports, so behind NAT it moves into UDP port 4500. WireGuard is UDP from the start, 51821 for the lab's wgm."
    tables: {"IPsec against WireGuard": {set: [[on the wire, "ESP (IP 50); UDP 4500 at NAT", "UDP, one port per tunnel"]]}}
  - caption: "In the end the difference that matters for an SD-WAN is keys. Both can take them from a controller: RFC 10090 §4.3 describes IPsec tunnels set up without per-peer IKEv2."
    tables: {"IPsec against WireGuard": {set: [[keys from a controller, "possible (RFC 10090 §4.3)", "public keys pushed by it"]]}}
    mark: {"IPsec against WireGuard": {keys from a controller: ok}}
```

<details class="deeper"><summary>Going deeper: why a controller changes the IPsec picture</summary>

With two sites, IKEv2 between them is cheap. With 300 sites in a full mesh, every edge runs an
IKEv2 exchange with every other edge and keeps each one's credentials. RFC 10090 §4.3 describes
the alternative. Edges "can retrieve those parameters directly from the SD-WAN controller", or BGP
UPDATE messages can carry IPsec-related attributes per edge. That can "reduce or eliminate the need
for separate per-peer" IKEv2, "enabling IPsec tunnels to be provisioned without IKEv2 negotiation".
The RFC describes options; it does not say which product does what.

The course's zero-touch lab, `wan-overlay-mesh-ztp`, does the same with WireGuard. A new edge makes
its own key pair, reports the public half to the controller, and fetches its peers' public keys
with its configuration (`wan-reading-overlay-control` explains why). Either way the controller has become the thing every tunnel's trust
depends on.

The reading lesson `wan-reading-ipsec-ike` walks through IKEv2 and ESP field by field, and the
`wan-ipsec` series builds IPsec tunnels, BGP over them and NAT traversal.

</details>

```quiz
question: "A company's security policy says every site authenticates with a certificate from the company's own certificate authority, and the cipher must be changeable by configuration. Which tunnel protocol fits its SD-WAN?"
choices:
  - text: "IPsec with IKEv2"
    correct: true
    why: "IKEv2 authenticates with certificates and negotiates its algorithms from configured proposals, so both rules are met."
  - text: "WireGuard"
    why: "A WireGuard peer is identified by its public key, not a certificate, and its algorithms are fixed: changing them means new software, not new configuration."
  - text: "Either: both negotiate their ciphers at the start"
    why: "Only IKEv2 negotiates. WireGuard's handshake always uses the same construction."
```

## How an edge decides: probes, windows and thresholds

Static policy rules solve half the problem: voice goes to the private WAN and backups go to
broadband. They fail the moment the private WAN degrades, because a static rule cannot tell a
healthy tunnel from a congested one. Application-aware routing turns that static choice into a
continuous feedback loop that never stops. Here it is as the lab's script `sla-steer` runs it,
once a second, on each edge:

1. **Probe every path.** Send one ping down each tunnel to the far edge's tunnel address
   (10.200.1.2 for `wgm`, 10.200.2.2 for `wgi`) and wait up to a second for the reply.
2. **Keep a window.** Store the result, an RTT or "lost", and keep only the last five per path.
   Older results fall out.
3. **Score each path.** Average RTT of the probes that came back; loss as the share of the five
   that didn't.
4. **Check each class.** A class names a route table, a preferred tunnel, a fallback tunnel and
   its limits. If the preferred tunnel meets the limits, use it; else if the fallback does, use
   that; if neither does, stay on the preferred one.
5. **Act.** Point the class's table at the chosen tunnel (`ip route replace default dev wgi table
   100`). Policy rules already send the class's packets to that table, so the very next packet
   takes the new path.

**Worked example, with the lab's numbers.** The voice class is "RTT at most 100 ms, loss at most
5%", preferring `wgm`. The private WAN suddenly adds 150 ms of delay. The window fills with slow
probes one at a time:

| Slow probes in the window | Average RTT | Voice |
|---|---|---|
| 1 of 5 | (4 × 0.3 + 150) ÷ 5 ≈ 30 ms | stays on `wgm` |
| 2 of 5 | about 60 ms | stays |
| 3 of 5 | about 90 ms | stays, still inside 100 ms |
| 4 of 5 | about 120 ms | moves to `wgi` |

In the lab, the status file showed 30.9 ms, then 92.1 ms, then 152.6 ms; by then voice was
already on `wgi`. The window is what makes the edge wait a few seconds, rather than jump on one
slow probe.

```show
title: The probe window fills, and voice moves
text: edge1's sla-steer status, read once a second as the private WAN gains 150 ms of delay, from a throwaway run of wan-sd-wan-by-hand. sla-steer keeps the last five probes per tunnel (WINDOW=5) and averages them.
simplifies: Only wgm's line and the voice class are shown; wgi stayed under 1 ms. There is no 09:57:03, because the loop takes longer than a second once probes are slow.
scene:
  type: table
  from: "throwaway run of wan-sd-wan-by-hand, /run/sla-steer/status and ip route on edge1 (Part 2)"
tables:
  "edge1: sla-steer status":
    columns: [time, wgm average of 5, voice via]
    rows:
      - ["09:57:00", 0.9 ms, wgm]
  "edge1: table 100":
    columns: [route]
    rows:
      - [default dev wgm]
simulate:
  - caption: Before the brownout every probe on wgm comes back in under a millisecond. Voice uses its preferred tunnel, wgm, and table 100 points there.
    mark: {"edge1: sla-steer status": {"09:57:00": ok}}
  - caption: At 09:57:01 mpls starts delaying everything toward head office by 150 ms. One slow probe in the window of five lifts wgm's average to 33.1 ms.
    tables: {"edge1: sla-steer status": {set: [["09:57:01", 33.1 ms, wgm]]}}
    mark: {"edge1: sla-steer status": {"09:57:00": null, "09:57:01": {wgm average of 5: warn}}}
  - caption: A second slow probe, 65.2 ms. Still inside voice's 100 ms limit, so nothing moves; one or two slow probes might be a blip.
    tables: {"edge1: sla-steer status": {set: [["09:57:02", 65.2 ms, wgm]]}}
    mark: {"edge1: sla-steer status": {"09:57:01": null, "09:57:02": {wgm average of 5: warn}}}
  - caption: Three slow probes, 96.8 ms. Just inside the limit.
    tables: {"edge1: sla-steer status": {set: [["09:57:04", 96.8 ms, wgm]]}}
    mark: {"edge1: sla-steer status": {"09:57:02": null, "09:57:04": {wgm average of 5: warn}}}
  - caption: Four slow probes, 127.9 ms. wgm breaks the limit and wgi meets it, so sla-steer points table 100 at wgi. The next voice packet takes the broadband tunnel.
    tables:
      "edge1: sla-steer status": {set: [["09:57:05", 127.9 ms, wgi]]}
      "edge1: table 100": {set: [[default dev wgi]], del: [default dev wgm]}
    mark: {"edge1: sla-steer status": {"09:57:04": null, "09:57:05": {wgm average of 5: bad, voice via: ok}}, "edge1: table 100": {default dev wgi: ok}}
  - caption: With all five probes slow the average settles near 157 ms. Voice stays on wgi; nothing in routing or BGP changed, only one route in table 100.
    tables: {"edge1: sla-steer status": {set: [["09:57:06", 157.8 ms, wgi]]}}
    mark: {"edge1: sla-steer status": {"09:57:05": null, "09:57:06": {wgm average of 5: bad}}}
```

Now loss. With five probes, one lost probe is 20% loss, far over 5%. Take a path that loses 40% of
its packets. It drops in and out of the voice class as probes happen to get through or not, and
voice flips with it. That is **flapping**, and the lab's script has no defense against it on
purpose. Moving a live flow between paths can also reorder its packets: RFC 2991 §3 says multipath raises the potential for reordering when next-hops are added or deleted ([RFC 2991 §3](https://www.rfc-editor.org/rfc/rfc2991.html#section-3)).

**Hysteresis** is the defense. The condition for moving back is stricter than the one for moving
away, for example "bad for 3 s to leave, clean for 60 s to return". Products also make the window
longer. Cisco's Catalyst SD-WAN, for example, averages loss, latency and jitter over a 10-minute
poll interval. By default it decides on the last six intervals, which is the last hour. Its guide
says these defaults provide "damping of sorts". This is the general trade-off of any control loop (the author's reasoning, not Cisco's):
a long window is calm but slow to react, while a short one is fast but nervous.

**When no path meets the service level**, someone has to choose. The lab keeps the class on its
preferred tunnel. Cisco's application-aware routing offers several answers:

- use any available tunnel;
- drop the traffic (`strict`);
- send it to named backup transports;
- pick the least bad tunnel ("fallback to best path").

Which one fits depends on the traffic, and that is a judgment call the guide leaves to the operator.
For example, dropping may suit traffic that must not travel over an unencrypted path.

<details class="deeper"><summary>Going deeper: application-aware routing in Cisco Catalyst SD-WAN</summary>

Cisco's Catalyst SD-WAN policy guide describes one product's version of the loop above, and it shows
the same pieces with different defaults:

- **Probes are BFD.** Every data-plane tunnel runs a BFD
  session, and the guide says application-aware routing "uses the BFD Hello packets to measure the
  loss, latency, and jitter on the links". The hello interval is set per transport color
  (the label that names its kind of transport; `bfd color … hello-interval`), default 1 second. The guide recommends "the BFD hello interval
  timer as 1 second or higher and BFD multiplier as 7".
- **Buckets, not single probes.** At each poll interval (`bfd app-route poll-interval`, default
  600,000 ms, 10 minutes) the device averages loss, latency and jitter per tunnel. It keeps six
  intervals as a sliding window, and the app-route multiplier (`bfd app-route multiplier`, default
  6, range 1 to 6) sets how many of the newest it uses to classify the tunnel.
- **No compliant tunnel.** Without `strict` the traffic still goes on one of the tunnels;
  with `strict` it is dropped; `backup-sla-preferred-color` sends it to named colors; and
  `fallback-to-best-path` picks the best of the bad tunnels, with an optional variance so that
  small differences don't keep changing the choice.
- **A default class that is very forgiving.** The guide lists a default SLA class of 5% loss,
  500 ms latency and 500 ms jitter, and says it cannot be configured. Traffic you never gave a
  class is held only to that.

So a Cisco edge with defaults reacts to a brownout over minutes, by design, while BFD itself
still detects a dead tunnel within a few seconds. Other vendors make other choices; read the
defaults before you promise anyone a failover time.

</details>

```quiz
question: "The private WAN gains 80 ms of extra delay, toward head office only. Its probes were 0.3 ms before. With the lab's voice class (RTT at most 100 ms, loss at most 5%, five-probe window), when does voice move to wgi?"
choices:
  - text: "Never: a full window averages about 80 ms, still inside the limit"
    correct: true
    why: "Five slow probes average about 80.3 ms, under 100 ms, and none is lost. sla-steer only compares averages with the limits, so wgm keeps voice."
  - text: "After four slow probes, as with the 150 ms delay"
    why: "With 150 ms the fourth slow probe pushed the average to about 120 ms. With 80 ms, even five slow probes stay near 80 ms."
  - text: "At the first slow probe: one probe over 50 ms is a brownout"
    why: "sla-steer never acts on a single probe; it acts on the window's average, and only when that breaks the class's limit."
```

## Blackout and brownout

A **blackout** is a link that is down. Classic routing handles that, slowly or quickly depending on
its timers. BGP peers send each other a KEEPALIVE message at an interval
and drop the session when nothing arrives within the *hold time* (RFC 4271 §4.2, §4.4).

RFC 4271 §4.4 says BGP does not use TCP's keepalive; the RFC doesn't say why. It calls one third
of the hold time a reasonable maximum gap between KEEPALIVEs, and forbids sending them more often
than once per second. The lab's edges run FRRouting (FRR) with its traditional
profile, where those are 60 and 180 seconds (`bgpd/bgpd.h`). So for up to three minutes, traffic
hashed into a dead tunnel is lost.

BFD ([RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html)) exists because the "Hello" mechanisms of routing protocols detect failure
no faster than about a second, and do not help where no routing protocol runs. BFD aims to be one
low-overhead mechanism for liveness detection over any media at any protocol layer.

Each end sends small hellos at an
agreed interval, and the receiver declares the session down when *Detect Mult* intervals pass with
nothing (RFC 5880 §6.8.4). FRR's default receive interval is 300 ms and its default multiplier is
3, so: 3 × 300 ms = 900 ms. BFD then tells BGP, which drops the session and its routes.

One more timer hides there. In the lab, FRR 10.4 waited 30 seconds after BFD went down before it
reset BGP, until the lab set `bfd strict hold-time 1`. Then the route over the dead tunnel went
1.9 seconds after the cable was pulled: 0.9 s for BFD plus the 1 s hold. FRR's docs say the hold time
delays BGP's reaction to a BFD failure, which avoids BGP flapping on short BFD outages, and the
price is that the hold is added to failover time.

<details class="deeper"><summary>Going deeper: where BGP's timers and BFD came from</summary>

**BGP's timers.** The hold time and keepalive go back to BGP's start. In 1989 Kirk Lougheed of Cisco and Yakov Rekhter of
International Business Machines (IBM) designed it over lunch at an Internet Engineering Task Force
(IETF) conference, on two napkins ([Computer History Museum](https://computerhistory.org/blog/the-two-napkin-protocol/)).
Their first specification, RFC 1105 of June 1989, already had a hold time and a KEEPALIVE message
([RFC 1105 §3.1 and §3.6](https://www.rfc-editor.org/rfc/rfc1105.html)).

**BFD.** Katz and Ward of Juniper Networks wrote it, and it was published in June 2010 ([RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html)).

</details>

A **brownout** is a link that is up but bad: congested, lossy, with jitter. Routing protocols do
not see it at all. Their hellos get through, so the route stays. This is the case SD-WAN was built
for. The probes see loss rise, and the voice class's service level is broken. The edge moves voice
to the other tunnel. The bulk transfer does not care, so it stays where it is.

```show
title: A brownout, then a blackout, as edge1 saw them
text: "edge1's sla-steer status in one run of wan-sd-wan-by-hand: the private WAN gets 150 ms slower (Part 2), then head office's broadband cable is pulled (Part 3)."
simplifies: "Probes are drawn as single packets; each RTT is the average of the last five. Bulk got its own sla-steer class in Part 3; before that it was pinned to wgi by hand."
stage:
  nodes:
    edge1: {at: [60, 150], label: edge1 (branch)}
    mpls: {at: [500, 40], label: private WAN}
    inet: {at: [500, 260], label: broadband}
    edge2: {at: [940, 150], label: edge2 (head office)}
  links:
    - {edge1-mpls: wgm}
    - {mpls-edge2: wgm}
    - {edge1-inet: wgi}
    - {inet-edge2: wgi}
tables:
  "edge1: sla-steer status":
    columns: [tunnel, average RTT, loss, carries]
    rows:
      - [wgm, 0.3 ms, 0%, voice]
      - [wgi, 0.7 ms, 0%, bulk]
simulate:
  - caption: "05:16:24, healthy. Voice uses wgm, its preferred tunnel; bulk uses wgi. Both tunnels are probed once a second."
    send:
      - {path: [edge1, mpls, edge2], label: voice, color: "#e8590c"}
      - {path: [edge1, inet, edge2], label: bulk, color: "#868e96"}
  - caption: "Brownout. mpls now delays everything toward head office by 150 ms. Slow probes fill the window: 30.9 ms at 05:16:26. Both BGP sessions stay Established."
    send:
      - {path: [edge1, mpls, edge2], label: probe, color: "#1c7ed6"}
    ports: {mpls:edge2: {text: "+150 ms", tone: warn}}
    tables: {"edge1: sla-steer status": {set: [[wgm, 30.9 ms, 0%, voice]]}}
  - caption: "05:16:31. wgm's average, 152.6 ms, breaks voice's 100 ms limit and wgi meets it, so voice moves to wgi. Routing never noticed."
    send:
      - {path: [edge1, inet, edge2], label: voice, color: "#e8590c"}
    tables: {"edge1: sla-steer status": {set: [[wgm, 152.6 ms, 0%, "-"], [wgi, 0.3 ms, 0%, "voice, bulk"]]}}
  - caption: "Blackout. With the delay still on, the cable between broadband and edge2 is pulled. BFD calls wgi's session down in 0.9 s, and the route via wgi goes 1 s later."
    links: {inet:edge2: down}
    send:
      - {path: [edge1, inet, edge2], label: BFD, color: "#1c7ed6", drop: "no answer"}
  - caption: "05:22:23. Every probe on wgi is lost. No tunnel meets voice's limits, so sla-steer keeps voice on its preferred wgm, the least bad. Bulk's loose class (1000 ms, 50%) takes wgm too."
    send:
      - {path: [edge1, mpls, edge2], label: "voice + bulk", color: "#e8590c"}
    tables: {"edge1: sla-steer status": {set: [[wgm, 155.6 ms, 0%, "voice, bulk"], [wgi, 0.0 ms (no reply), 100%, "-"]]}}
  - caption: "In the end the cable goes back. By 05:22:37 wgi answers in 0.2 ms with no loss, and both classes are back on it, while wgm still carries its 150 ms."
    links: {inet:edge2: up}
    send:
      - {path: [edge1, inet, edge2], label: "voice + bulk", color: "#e8590c"}
    tables: {"edge1: sla-steer status": {set: [[wgm, 153.2 ms, 0%, "-"], [wgi, 0.2 ms, 0%, "voice, bulk"]]}}
```

```quiz
question: "Which traffic should an SD-WAN policy move first when the private WAN starts losing 3% of packets?"
choices:
  - text: "Voice calls"
    correct: true
    why: "Voice cannot resend lost packets in time, so each lost one is missing from the call. A call is small, so moving it costs little."
  - text: "Nightly backups"
    why: "Backups run over TCP, which resends lost packets; they get slower but stay correct."
  - text: "Nothing: the link is still up, so nothing needs to move"
    why: "That is the classic routing view. A brownout is exactly the case SD-WAN steering is for."
```

```quiz
question: "BFD on edge1 runs at a 300 ms receive interval with a multiplier of 3, and BGP has `bfd strict hold-time 1`. About how long after the far end's cable is pulled does the route via that tunnel go?"
choices:
  - text: "About 1.9 seconds"
    correct: true
    why: "BFD needs three missed 300 ms hellos (0.9 s), then FRR waits the 1 s hold before it resets BGP. The lab measured 1.9 s."
  - text: "About 0.9 seconds"
    why: "That is BFD's detection time alone. FRR then waits its BFD hold time before it resets the BGP session."
  - text: "Up to 180 seconds"
    why: "That is BGP's hold time in FRR's traditional profile, the wait you get without BFD."
```

## Built by hand: the same parts in Linux and FRR

| SD-WAN part | What the lab `wan-sd-wan-by-hand` uses |
|---|---|
| Transports | Two links per site: `mpls` (standing in for a private WAN) and `inet` |
| Overlay tunnels | One WireGuard tunnel per transport: `wgm` and `wgi` |
| Route exchange | external BGP (eBGP) inside each tunnel, both paths installed (equal-cost multipath, ECMP) |
| Application identification | Linux policy routing: `ip rule` matching protocol and port |
| Application-aware routing | One routing table per class (table 100 for voice, 200 for bulk) |
| Probes and service levels | `sla-steer`, a short shell script: one ping per tunnel per second, a five-probe window |
| Fast blackout detection | BFD on the BGP sessions |
| Controller | None: you are the controller, typing the same policy on both edges |

### Seen in a running lab

The lab's edges write their decision to `/run/sla-steer/status` every loop. Healthy, with both
tunnels across the lab's virtual links, it reads:

```text
05:16:24
path wgm: rtt 0.3 ms, loss 0%
path wgi: rtt 0.7 ms, loss 0%
class voice (table 100, SLA 100 ms / 5%): via wgm
```

After the private WAN gets 150 ms of extra delay (`tc qdisc replace dev eth2 root netem delay
150ms` on the `mpls` router), the window fills and voice moves:

```text
05:16:31
path wgm: rtt 152.6 ms, loss 0%
path wgi: rtt 0.3 ms, loss 0%
class voice (table 100, SLA 100 ms / 5%): via wgi
```

Two details from the same run are worth keeping:

- **BGP never noticed.** Both sessions stayed Established, because the link was slow, not dead.
- **Traffic without a class gets no protection.** No policy rule matches a plain `ping` from
  `pc1`. It still hashed onto `wgm` and took about 150 ms.

The policy itself is visible in two commands on `edge1`. `ip rule show` lists the policy rules in
priority order. `ip route get` asks the kernel which way one packet would go: its destination,
`from` its source, as if it arrived on `iif eth1` (the LAN side), with `ipproto` and `dport` giving
its protocol and destination port.

```show
title: Reading edge1's policy
text: "edge1's rules and three test lookups after Task 1 of wan-sd-wan-by-hand, then the status file once voice had moved."
simplifies: "Tabs in ip rule's output are shown as spaces; the cache lines of ip route get are cut."
scene: {type: terminal, host: "root@edge1", prompt: "#", from: "wan-sd-wan-by-hand README run, edge1 (Part 1 Task 1, Part 2)"}
simulate:
  - caption: "The rules, by priority. 100 and 200 match LAN traffic for head office by protocol and destination port; everything else falls through to table main."
    run:
      cmd: ip rule show
      out: |
        0:  from all lookup local
        100:  from all to 10.9.0.0/24 iif eth1 ipproto udp dport 5004 lookup 100
        200:  from all to 10.9.0.0/24 iif eth1 ipproto tcp dport 5201 lookup 200
        32766:  from all lookup main
        32767:  from all lookup default
      hl: {"ipproto udp dport 5004 lookup 100": ok, "ipproto tcp dport 5201 lookup 200": ok}
  - caption: Voice matches rule 100, so the kernel answers from table 100, whose only route is the tunnel wgm.
    run:
      cmd: ip route get 10.9.0.10 from 10.1.0.10 iif eth1 ipproto udp dport 5004
      out: 10.9.0.10 from 10.1.0.10 dev wgm table 100
      hl: {"dev wgm table 100": ok}
  - caption: "Port 443 matches no rule. The answer names no table: it came from main, where BGP's two equal routes are and the hash picked wgm."
    run:
      cmd: ip route get 10.9.0.10 from 10.1.0.10 iif eth1 ipproto tcp dport 443
      out: 10.9.0.10 from 10.1.0.10 via 10.200.1.2 dev wgm
      hl: {"via 10.200.1.2 dev wgm": warn}
  - caption: "In the end only the classes move. After the brownout sla-steer had pointed voice at wgi, while port 443 traffic stayed wherever the hash put it."
    run:
      cmd: cat /run/sla-steer/status
      out: |
        05:16:31
        path wgm: rtt 152.6 ms, loss 0%
        path wgi: rtt 0.3 ms, loss 0%
        class voice (table 100, SLA 100 ms / 5%): via wgi
      hl: {"via wgi": ok}
```

```quiz
question: "After Task 1, `ip route get 10.9.0.10 from 10.1.0.10 iif eth1 ipproto tcp dport 443` on edge1 prints `via 10.200.1.2 dev wgm`, with no table named. What happens to that traffic when the private WAN later gets 150 ms slower?"
choices:
  - text: "It stays on wgm and gets slow: no class matched, so it uses table main, whose hash never looks at delay"
    correct: true
    why: "Only rules 100 and 200 lead to the steered tables. Main holds BGP's two equal routes, and BGP keeps both because the slow tunnel is still up."
  - text: "sla-steer moves it to wgi together with voice"
    why: "sla-steer only rewrites the tables of its classes. Port 443 has no class, so its path never changes."
  - text: "BGP prefers wgm because it is the private WAN"
    why: "Both BGP routes are equal and both are installed. The kernel's hash, not BGP, picked wgm for this address pair."
```

The lab does not build the parts that make products worth buying at scale: the controller,
zero-touch provisioning, application recognition beyond ports, and the reporting. Still, knowing
the parts helps you read any vendor's design and troubleshoot it. Underneath, they all have the
same pieces: an underlay that must work, tunnels that must come up, probes that must get through,
and a policy that picks.

## What goes wrong and how you'd see it

Every SD-WAN, bought or built, fails in a handful of ways. Work from the bottom up: underlay,
tunnel, probe, policy.

| Symptom | Likely cause | Where it shows |
|---|---|---|
| A tunnel never comes up | The underlay can't reach the far edge's WAN address (no route, a firewall dropping the tunnel's UDP port) | `ping` of the far WAN address fails; `wg show` has no recent handshake |
| Tunnel up, BGP over it down | Wrong tunnel addresses or Autonomous System (AS) numbers; the tunnel's allowed addresses don't include the BGP peer | `show bgp summary` stuck in Active or Connect |
| Voice still on the bad path | The class's rule doesn't match the traffic (wrong port, wrong ingress interface), or the probe script isn't running | `ip route get … ipproto udp dport 5004` shows the wrong table; the status file is old |
| Voice flips between paths every few seconds | Loss near the threshold and a short window with no hysteresis | Status file alternates; calls sound choppy |
| Requests fine, replies on the other path | Only one edge has the policy; the far edge steers replies by its own rules | `tcpdump` on each tunnel shows the request on one, the reply on the other |
| Small packets fine, big transfers hang | The tunnel's overhead pushes packets over the link MTU and the "too big" messages are filtered | Pings with large sizes and the Don't Fragment flag fail |

The asymmetric case catches people out. Each edge decides only for the packets it sends. In the
lab, `edge2` has its own rules matching the *source* ports 5004 and 5201, so replies follow the
same tunnel as the requests. Without them, voice could go out over the private WAN and come back
over broadband. A brownout in one direction would then be invisible to the other edge's policy.

```show
title: Both directions of a call, decided by two edges
text: "One voice packet and its echo, captured on edge1's wgm tunnel in wan-sd-wan-by-hand (Part 1)."
simplifies: "The capture's times are cut to milliseconds; the packets inside the tunnel are drawn without the carrier."
scene:
  type: ladder
  parties: [{pc1: pc1 (branch)}, {edge1: edge1}, {edge2: edge2}, {srv: srv (head office)}]
  from: "wan-sd-wan-by-hand README run, tcpdump -lni wgm udp port 5004 on edge1 (Part 1)"
simulate:
  - caption: pc1 sends one voice packet from UDP port 40000 to srv's port 5004.
    send: [{from: pc1, to: edge1, label: "UDP 40000 → 5004"}]
  - caption: "edge1's rule 100 matches destination port 5004, so the packet enters wgm. The capture on wgm saw it leave."
    send: [{from: edge1, to: edge2, label: "via wgm (edge1 rule 100)", time: "05:16:09.815"}]
    mark: {edge1: "dport 5004 → wgm"}
  - caption: edge2 decrypts it and delivers it to srv, which echoes it back from port 5004.
    send: [{from: edge2, to: srv, label: "UDP 40000 → 5004"}, {from: srv, to: edge2, label: "UDP 5004 → 40000"}]
  - caption: "edge2 decides the reply's path by its own rules. Its rule 100 matches source port 5004, so the echo enters wgm too. Without that rule it would follow edge2's main table, and the hash might pick wgi."
    send: [{from: edge2, to: edge1, label: "via wgm (edge2 rule 100)", time: "05:16:09.818"}]
    mark: {edge2: "sport 5004 → wgm"}
  - caption: "In the end both directions crossed the same tunnel, 2.2 ms apart in the capture, because both edges had a matching rule."
    send: [{from: edge1, to: pc1, label: "UDP 5004 → 40000"}]
```

```quiz
question: "During a brownout on the private WAN, edge1 moved voice to wgi, but callers still hear choppy audio. tcpdump on edge1 shows the calls' packets leaving on wgi and the replies arriving on wgm. Where do you look next?"
choices:
  - text: "At edge2: its rule or its sla-steer class for the replies is missing or not running"
    correct: true
    why: "Each edge steers only what it sends. edge1 did its part; the replies' path is edge2's decision, and they are still on the slow tunnel."
  - text: "At edge1's voice rule: it must match the wrong port"
    why: "The outgoing packets are on wgi, so edge1's rule and table already work."
  - text: "At the tunnel MTU: big packets are being dropped"
    why: "Voice packets are small, and they are arriving, only late. An MTU problem drops big packets instead."
```

## Security lens

- **Local breakout moves the edge of the network.** Sending Internet traffic straight out of
  every branch means every branch needs the protections the head office firewall used to give.
  Vendors sell this as Security Service Edge (SSE) or Secure Access Service Edge (SASE): security
  delivered from the cloud, near the branch.
- **The controller is a high-value target.** Whoever controls it controls every edge's policy and
  keys. Its access, its software updates and its administrator accounts deserve the same care as
  the core routers.
- **Broadband is the Internet.** Every edge has an address on the public Internet and listens for
  tunnels on it. The edge must be hardened like a firewall, because it is one.

## Summary

- A path's quality is three separate numbers: delay, jitter and loss. Voice needs all three low, while a bulk transfer mainly needs bandwidth.
- An SD-WAN edge treats each WAN link as a transport, builds an encrypted tunnel to the other sites over each one, and probes every tunnel all the time.
- The policy gives each class of traffic a service level and a preferred transport. The edge moves the class when its tunnel stops meeting the limits.
- A tunnel hides the inner packet from the carrier and adds overhead. WireGuard adds 60 bytes over IPv4 and 80 over IPv6, so the tunnel's MTU must be smaller than the link's.
- IPsec negotiates its ciphers and can use certificates. WireGuard has one fixed set of ciphers and knows a peer by its public key.
- An edge decides on a window of probes, not on one. A long window is calm but slow, a short one is fast but nervous, and hysteresis stops a class from flapping.
- A blackout is a dead link, which BGP notices after its hold time, or sooner with BFD. A brownout is a link that is up but bad, which routing does not see at all.
- Each edge steers only the packets it sends, so both ends need the policy.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Delay | How long a packet takes from one end to the other, usually measured as the round-trip time | Words first: delay, jitter and loss |
| Jitter | How much the delay varies from packet to packet | Words first: delay, jitter and loss |
| Loss | The share of packets that never arrive | Words first: delay, jitter and loss |
| Service level | A set of limits on delay, jitter and loss for a class of traffic; vendors call it an SLA class | Words first: delay, jitter and loss |
| Edge | The SD-WAN router at a site, which does the tunnels, the measuring and the steering | The parts of an SD-WAN |
| Transport, or underlay | One WAN link, a network the tunnels run on | The parts of an SD-WAN |
| Overlay tunnel | An encrypted tunnel from one edge to another over one transport | The parts of an SD-WAN |
| Application-aware routing | Choosing, per application, a tunnel that currently meets the service level | The parts of an SD-WAN |
| Local breakout | Sending Internet traffic straight out of the branch instead of through head office | The parts of an SD-WAN |
| Hysteresis | A stricter condition for moving back than for moving away, to stop flapping | How an edge decides: probes, windows and thresholds |
| Blackout | A link that is down | Blackout and brownout |
| Brownout | A link that is up but congested, lossy or full of jitter | Blackout and brownout |

## Check your understanding

1. The private WAN at a branch is losing 3% of packets, but BGP over it stays Established. Why
   does classic routing not move the traffic, and what does SD-WAN do differently?

   <details class="deeper"><summary>Answer</summary>

   BGP's keepalives still get through often enough, so the session and its routes stay up.
   Routing reacts to a dead link, not a bad one. An SD-WAN edge measures loss on every tunnel and
   moves the classes whose service level is broken, here voice, to a tunnel that meets it.

   </details>

2. Why would a product send each voice packet down two tunnels at once?

   <details class="deeper"><summary>Answer</summary>

   If either copy arrives, the call is fine, so loss on one path does not reach the listener. The
   price is that the stream's bandwidth is used twice, so this makes the most sense for a small
   stream such as voice (the author's reasoning, not a quote from a source).

   </details>

3. A probe window holds five results and the voice class allows at most 5% loss. What happens on a
   path that loses one packet in ten, and what would you change?

   <details class="deeper"><summary>Answer</summary>

   Any window with one lost probe shows 20% loss, so the path fails the class whenever a lost probe
   is in the window and passes when it has aged out: voice flaps. Either lengthen the window so
   one loss is a small share (100 probes: 1%), or add hysteresis so the path has to stay clean for
   longer before voice returns.

   </details>

4. A WireGuard tunnel runs over an IPv4 broadband line with a 1500-byte MTU. What is the largest
   inner packet that fits without fragmentation?

   <details class="deeper"><summary>Answer</summary>

   The outer IPv4 (20), UDP (8), WireGuard header (16) and tag (16) take 60 bytes, so at most
   1440 bytes if no padding is needed. The inner packet is padded to a multiple of 16 bytes
   before encryption, and 1440 already is one, so 1440 fits exactly.

   </details>

## Where you'll see this

- `wan-sd-wan-by-hand`: two transports, a tunnel over each, per-application policy routing, an SLA
  probe script moving voice during a brownout, and BFD for blackouts.
- `wan-ipsec-rekey-dpd`: why BGP over a tunnel needs its own fast failure detection.
- `wan-reading-overlay-scale` and the `wan-overlay-mesh` series: the same parts at more than two
  sites, with hubs, a full mesh, a controller, zero-touch provisioning and segments.
- `wan-overlay-troubleshooting`: this module's troubleshooting lab, where you find faults in an overlay yourself.
- `wan-overlay-mesh-mtu`: the tunnel overhead from this lesson, met as a path MTU problem over the overlay.
- `wan-reading-ipsec-ike` and the `wan-ipsec` series: IKEv2 and ESP in depth, as most products use them; the `wan-wireguard` series builds WireGuard tunnels on their own.
- `paths-reading-measurement` and the `paths-steer` series: one-way delay, jitter formulas, hysteresis and duplication, measured properly.
- `sdwan-reading-design`: two edges at one site, sizing transports and migrating to SD-WAN.

## Reference

- Jain et al., ["B4: Experience with a Globally-Deployed Software Defined WAN"](https://www.cs.princeton.edu/courses/archive/fall13/cos597E/papers/b4.pdf), ACM SIGCOMM 2013 (course copy): WAN links typically provisioned at 30–40% to mask failures, 2–3× cost, unsustainable cost projections, control of applications at the edge, centralized traffic engineering with multipath by priority and reallocation on failure, links near 100% and 70% average, "does not generalize to all WANs" (§1, §2) (A software-defined WAN at scale: Google's B4; Introduction)
- [ITU-T G.114 (05/2003)](https://www.itu.int/rec/T-REC-G.114-200305-I/en) and its [summary](https://www.itu.int/dms_pubrec/itu-t/rec/g/T-REC-G.114-200305-I!!SUM-HTM-E.htm): one-way transmission time, 400 ms not to be exceeded for general planning, interactive uses affected by lower delays; the 0 to 150 ms band as tabulated in Cisco, ["Understanding Delay in Packet Voice Networks"](https://www.cisco.com/c/en/us/support/docs/voice/voice-quality/5125-delay-details.html) (0–150 ms acceptable for most applications, 400 ms planning limit)
- [RFC 3550 §6.4.1](https://www.rfc-editor.org/rfc/rfc3550.html#section-6.4.1): RTP interarrival jitter, J(i) = J(i−1) + (|D(i−1,i)| − J(i−1))/16
- [RFC 3393](https://www.rfc-editor.org/rfc/rfc3393.html): IP packet delay variation (ipdv)
- [RFC 7679](https://www.rfc-editor.org/rfc/rfc7679.html) §3.5: one-way delay measurement needs closely synchronized clocks (One way or round trip); [RFC 2991](https://www.rfc-editor.org/rfc/rfc2991.html) §3: multipath raises the potential for packet reordering when next-hops change (Flapping)
- [RFC 5880 §1, §6.8.4](https://www.rfc-editor.org/rfc/rfc5880.html#section-1): BFD rationale (routing-protocol Hellos too slow; one mechanism for any media and protocol layer) and detection time
- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html) header and status: H. Schulzrinne (Columbia University), S. Casner, R. Frederick, V. Jacobson, July 2003; obsoletes RFC 1889, "Most of the text in this memorandum is identical to RFC 1889", no changes in the packet formats on the wire (Going deeper: how RTP measures jitter)
- [RFC 1825](https://www.rfc-editor.org/rfc/rfc1825.html): *Security Architecture for the Internet Protocol*, R. Atkinson, Naval Research Laboratory, August 1995 (Going deeper: where the two tunnel protocols came from)
- [RFC 7296 §1](https://www.rfc-editor.org/rfc/rfc7296.html#section-1): IKEv1 defined in RFCs 2407, 2408 and 2409, "IKEv2 replaced all of those RFCs"; [RFC 4306](https://www.rfc-editor.org/rfc/rfc4306.html): the first IKEv2, C. Kaufman, Ed. (Microsoft), December 2005 (Going deeper: where the two tunnel protocols came from)
- Kernel Newbies, [Linux 5.6](https://kernelnewbies.org/Linux_5.6): released 29 March 2020, with WireGuard (Going deeper: where the two tunnel protocols came from)
- Paula Jabloner, ["The Two-Napkin Protocol"](https://computerhistory.org/blog/the-two-napkin-protocol/), Computer History Museum blog, March 4, 2015: Kirk Lougheed of Cisco and Yakov Rekhter of IBM, 1989, an IETF conference, two napkins (Going deeper: where BGP's timers and BFD came from)
- [RFC 1105](https://www.rfc-editor.org/rfc/rfc1105.html): the first BGP, K. Lougheed (cisco Systems) and Y. Rekhter (IBM), June 1989; §3.1 Hold Timer, §3.6 KEEPALIVE message is a header without data (Going deeper: where BGP's timers and BFD came from)
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html) header: D. Katz and D. Ward (Juniper Networks), June 2010 (Going deeper: where BGP's timers and BFD came from)
- [RFC 4271 §4.2, §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2): BGP Hold Time; KEEPALIVE (no TCP keepalive, one third of Hold Time as a reasonable maximum gap, at most once per second)
- FRR source: [`bgpd/bgpd.h`](https://github.com/FRRouting/frr/blob/master/bgpd/bgpd.h) (default keepalive 60 s, hold 180 s) and [`bgpd/bgp_vty.h`](https://github.com/FRRouting/frr/blob/master/bgpd/bgp_vty.h) (datacenter profile 3 s and 9 s); [FRR BFD docs](https://docs.frrouting.org/en/latest/bfd.html) (receive interval default 300 ms; BGP strict mode and its hold time)
- [WireGuard protocol](https://www.wireguard.com/protocol/): transport data message layout, padding to 16 bytes, 16-byte tag; the fixed construction `Noise_IKpsk2_25519_ChaChaPoly_BLAKE2s`; "All packets are sent over UDP" (What a tunnel packet looks like; IPsec or WireGuard)
- J. A. Donenfeld, [*WireGuard: Next Generation Kernel Network Tunnel*](https://www.wireguard.com/papers/wireguard.pdf), NDSS 2017: no cipher agility (§1), IPsec's layering "correct and sound" but making correct implementation and deployment prohibitive (§1), cryptokey routing (§2), §5.1 "Silence is a Virtue", and §9 quoting Ferguson and Schneier's evaluation of IPsec, "Our main criticism of IPsec is its complexity" (IPsec or WireGuard; Going deeper: where the two tunnel protocols came from)
- Linux source, [`drivers/net/wireguard/send.c`](https://github.com/torvalds/linux/blob/master/drivers/net/wireguard/send.c): `calculate_skb_padding()` pads to a multiple of 16 bytes, capped at the tunnel MTU (Going deeper: padding)
- [RFC 10090](https://www.rfc-editor.org/rfc/rfc10090.html) (Informational, November 2026), BGP usage for SD-WAN overlay networks: encryption "usually achieved by IPsec tunnels" (§3.2), IPsec in its definitions (§2); IPsec parameters from the controller or in BGP UPDATEs, reducing or eliminating per-peer IKEv2 (§4.3) (IPsec or WireGuard)
- [RFC 10090](https://www.rfc-editor.org/rfc/rfc10090.html): abstract, BGP as "a standards-based mechanism" for information that may otherwise be exchanged using "proprietary SD-WAN control plane mechanisms"; §1, the key characteristics of SD-WAN networks (transport augmentation, direct Internet breakout, policy-based traffic steering, performance-based forwarding) (Introduction)
- MEF 70.2, [*SD-WAN Service Attributes and Service Framework*](https://www.mplify.net/resources/mef-70-2-sd-wan-service-attributes-and-service-framework/) (October 2023), summary page: a service deployment is an agreement between an SD-WAN Subscriber (the buyer) and an SD-WAN Service Provider (the seller) (Introduction)
- Mplify 119, [*Universal SD-WAN Edge Implementation Agreement*](https://www.mplify.net/resources/mplify-119-universal-sd-wan-edge-implementation-agreement/) (June 2025), summary page: a Universal SD-WAN Edge that participates in a service with edges and vendor managers from other vendors; Mplify Alliance "formerly MEF Forum" (Introduction)
- [RFC 7296](https://www.rfc-editor.org/rfc/rfc7296.html): IKEv2, SA proposals (§3.3) and authentication with a shared key or a certificate (§2.15); [RFC 4303](https://www.rfc-editor.org/rfc/rfc4303.html): ESP, IP protocol 50; [RFC 3948](https://www.rfc-editor.org/rfc/rfc3948.html): UDP encapsulation of ESP, port 4500 (IPsec or WireGuard)
- Lab captures: `wan-ipsec-site-to-site` (84-byte ping as a 140-byte ESP packet, quoted in `wan-reading-ipsec-ike`) and `wan-wireguard-roaming` (UDP length 128 for a ping) (IPsec or WireGuard)
- Cisco, [Catalyst SD-WAN Policies Configuration Guide, release 17: Application-Aware Routing](https://www.cisco.com/c/en/us/td/docs/routers/sdwan/configuration/policies/ios-xe-17/policies-book-xe/application-aware-routing.html): BFD probes, recommended hello interval of 1 s or more and BFD multiplier 7, poll interval 600,000 ms, app-route multiplier 6, default SLA class 5% loss / 500 ms latency / 500 ms jitter, strict / backup-preferred-color / fallback-to-best-path
- Lab `wan-sd-wan-by-hand`: the `sla-steer` script, tunnel addresses and ports (`configs/sdwan-init.sh`); the measured outputs quoted in the cards (ping, `ip rule`, `ip route get`, the status file, tcpdump on `wgm`, BFD's 1.9 s with `bfd strict hold-time 1`)
