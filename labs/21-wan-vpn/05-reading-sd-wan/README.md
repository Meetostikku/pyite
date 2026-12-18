# SD-WAN: many links, one policy

Most branches today have more than one way out. There is a private Wide Area Network (WAN) line
from a carrier, a broadband line, and often a 4G or 5G mobile router as well. The classic design
used them badly. The private WAN carried everything. The broadband sat idle as a backup. It took
over only when the private line went completely dead, usually after a routing protocol timed out.
Meanwhile the private line could be congested and lose 3% of its packets. Every phone call on it
suffered, because "slow and lossy" is not "down".

**Software-Defined Wide Area Network (SD-WAN)** is the name for products that fix this. The ideas
are not new or secret. The lab `wan-sd-wan-by-hand` builds each one from parts you have already
used. This lesson explains what the products do, in their own words, so that both the lab and the
product data sheets make sense.

## Words first: delay, jitter and loss

Three numbers describe how good a path is right now:

- **Delay** (latency): how long a packet takes from one end to the other. Usually measured as the
  round-trip time (RTT), what `ping` prints.
- **Jitter**: how much the delay varies from packet to packet. A voice call can live with a steady
  80 ms. It suffers when packets arrive 20 ms, then 120 ms, then 40 ms apart, because the phone's
  playout buffer runs dry or overflows.
- **Loss**: the share of packets that never arrive.

Think of a bus route. Delay is how long the trip takes. Jitter is how much that time changes from
one bus to the next: a timetable can cope with a slow route, not with one that is sometimes
5 minutes and sometimes 25. Loss is the bus that never comes.

**One way or round trip.** Voice quality depends on the *one-way* delay, from mouth to ear. The
International Telecommunication Union's standards arm (ITU-T) has a planning guide for it, G.114.
As Cisco's voice-delay guide summarises it, most applications are not significantly affected
below 150 ms one way, and 400 ms one way is the upper limit for network planning. A probe can only
measure the round trip, unless both ends have synchronised clocks. So most SD-WAN products, and
the lab, work with RTT and treat half of it as a rough one-way figure. A path with 150 ms RTT is
about 75 ms each way: well inside the 150 ms band.

**A worked example.** An edge sends one probe a second down a tunnel. It gets these five RTTs
back, in milliseconds: 22, 24, 21, 60, 23.

- **Delay:** the average is (22 + 24 + 21 + 60 + 23) ÷ 5 = 30 ms.
- **Jitter:** the changes between neighbours are 2, 3, 39 and 37 ms. Their average, one simple
  measure of jitter, is 81 ÷ 4 ≈ 20 ms.
- **Loss:** no probe was lost, so loss is 0%.

One slow probe (60 ms) barely moved the average delay, but it made the jitter large. Jitter is the
number that notices a queue filling and emptying.

<details class="deeper"><summary>Going deeper: how RTP measures jitter</summary>


Voice and video travel in the Real-time Transport Protocol (RTP), and its receivers report jitter
in the RTP Control Protocol. Request for Comments (RFC) 3550, one of the Internet's standards
documents, fixes the formula in §6.4.1, so that every implementation's number means the same thing. For packets *i* and *j*, with *S* the sender's RTP
timestamp and *R* the arrival time in the same units, the change in transit time is
D(i,j) = (R<sub>j</sub> − R<sub>i</sub>) − (S<sub>j</sub> − S<sub>i</sub>). Each new packet
updates a running estimate:

J(i) = J(i−1) + (|D(i−1,i)| − J(i−1)) ÷ 16

The RFC calls this the optimal first-order estimator and says the gain of 1/16 gives good noise
reduction with a reasonable rate of convergence. In practice one spike moves J only by a
sixteenth of its size. Fed the example's four changes (2, 3, 39, 37 ms) starting at 0, J becomes
0.13, 0.30, 2.72 and 4.87 ms: much calmer than the plain average of 20 ms. Two jitter figures for
the same path can therefore differ by a factor of four just because they are computed
differently; when you compare a product's jitter with a service level, check which formula it
uses. RFC 3393 defines the related Internet Protocol (IP) Performance Metrics term, *IP packet delay
variation* (ipdv), for one-way delay differences between packets.

Note that RFC 3550 jitter uses *one-way* transit differences: the clock offset between the two
ends cancels out because only differences are used. A probe that only sees round trips measures
the variation of the sum of both directions.

</details>

Different applications care about different numbers:

| Traffic | Bandwidth | Delay | Jitter | Loss | Good path |
|---|---|---|---|---|---|
| Voice and video calls | small | low matters | low matters | very low matters | whichever is cleanest now |
| Interactive apps (point of sale, remote desktop) | small | low matters | some | low | low-delay path |
| Backups, software updates | large | does not matter | does not matter | Transmission Control Protocol (TCP) resends lost packets | the cheap, big one |

A **service level** for a class of traffic is a set of limits, for example "voice: RTT under 150
ms, jitter under 30 ms, loss under 1%". (Vendors call it an SLA class, after the carrier's Service
Level Agreement.) The numbers are the operator's choice, not a standard. The lab's voice class is
"RTT at most 100 ms, loss at most 5%", and it ignores jitter.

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

1. **Edges.** A router at each site, the SD-WAN *edge* (or appliance). It does the work for that
   site: tunnels, measurement, steering.
2. **Transports.** Each WAN link is a *transport*: "Multiprotocol Label Switching (MPLS)", "broadband", "Long-Term Evolution (LTE)". The edge treats them
   as interchangeable *underlays*: the networks the tunnels run on.
3. **Overlay tunnels.** The edge builds an encrypted tunnel to each other site *over each transport*,
   usually Internet Protocol Security (IPsec). With two transports, two sites get two tunnels: one per path. A routing protocol
   or the controller tells each edge which Local Area Networks (LANs) are behind which tunnel.
4. **Probes.** At an interval the vendor and operator set, the edge sends small probe packets down every tunnel
   and measures delay, jitter and loss from the replies. Some products use Bidirectional
   Forwarding Detection (BFD) inside each tunnel for this. BFD is the protocol routers use to
   notice a dead link fast. Others use their own probes. Either way each tunnel always has fresh numbers.
5. **Application identification.** The edge works out what each flow is. Simple rules use
   addresses and ports: in the lab, User Datagram Protocol (UDP) port 5004 is voice. Products add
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

## What a tunnel packet looks like

An overlay tunnel wraps the branch's packet, unchanged, inside a new one whose addresses are the
two edges' WAN addresses. The carrier or the Internet only ever sees the outer packet, so it
routes edge to edge; the inner addresses (the LANs) stay private and, because the tunnel is
encrypted, unreadable.

In the lab the tunnels are WireGuard, a small, modern virtual private network (VPN) protocol that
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

The WireGuard protocol page gives the data message's layout:

- a 1-byte message type (4 for data);
- 3 reserved bytes;
- a 4-byte receiver index, which tells the far edge which session the packet belongs to;
- an 8-byte counter.

That header is 16 bytes in all. Then comes the encrypted packet, padded with zeros to a multiple of
16 bytes, and a 16-byte authentication tag. With an IPv4 outer header that is
20 + 8 + 16 + 16 = **60 bytes of overhead plus up to 15 bytes of padding** on every packet. With an
IPv6 outer header (40 bytes) it is 80. This has two consequences:

- **The tunnel's MTU is smaller than the link's.** The Maximum Transmission Unit (MTU) is the
  largest packet a link carries. On a 1500-byte WAN link, a 1500-byte inner packet would become a
  1560-byte outer one. So the tunnel interface must be set smaller, and hosts must learn it.
  Otherwise big packets get fragmented or dropped. Small voice packets don't notice; file transfers do.
- **Every tunnel looks alike from outside.** The carrier sees UDP between two edge addresses and
  nothing else. It can't prioritise the voice inside, unless the edge copies a priority marking to
  the outer header.

IPsec tunnels, which most products use, follow the same pattern with different headers. The
module's reading lesson `wan-reading-ipsec-ike` draws the Encapsulating Security Payload (ESP)
packet.

## How an edge decides: probes, windows and thresholds

Application-aware routing is a loop that never stops. Here it is as the lab's script `sla-steer`
runs it, once a second, on each edge:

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
text: Step through edge1's five-probe window on wgm as the private WAN gains 150 ms of delay.
simplifies: The lab's numbers, rounded; one probe per step instead of one a second, and wgi's probes (always about 0.3 ms) are not drawn.
stage:
  nodes:
    edge1: {at: [60, 150], label: branch edge}
    mpls: {at: [500, 40], label: private WAN}
    inet: {at: [500, 260], label: broadband}
    edge2: {at: [940, 150], label: head office edge}
  links:
    - {edge1-mpls: wgm}
    - {mpls-edge2: wgm}
    - {edge1-inet: wgi}
    - {inet-edge2: wgi}
start:
  ports: {edge1:mpls: {text: voice here, tone: ok}}
tables:
  "edge1: wgm window":
    columns: [probe, RTT]
    rows:
      - [p1, 0.3 ms]
      - [p2, 0.3 ms]
      - [p3, 0.3 ms]
      - [p4, 0.3 ms]
      - [p5, 0.3 ms]
  "edge1: voice class (100 ms, 5%)":
    columns: [tunnel, avg RTT, loss, meets]
    rows:
      - [wgm, 0.3 ms, 0%, "yes, in use"]
      - [wgi, 0.3 ms, 0%, "yes"]
simulate:
  - caption: The private WAN starts adding 150 ms. The next probe comes back slow and pushes the oldest result out of the window. The average is now about 30 ms, still inside the limit.
    send:
      - {path: [edge1, mpls, edge2], label: probe, color: "#1c7ed6"}
    links: {mpls:edge1: blocked}
    tables: {"edge1: wgm window": {del: [p1], set: [[p6, 150 ms]]}, "edge1: voice class (100 ms, 5%)": {set: [[wgm, 30 ms, 0%, "yes, in use"]]}}
  - caption: Two slow probes in five, about 60 ms. Voice stays; one or two slow probes might be a blip.
    send:
      - {path: [edge1, mpls, edge2], label: probe, color: "#1c7ed6"}
    tables: {"edge1: wgm window": {del: [p2], set: [[p7, 150 ms]]}, "edge1: voice class (100 ms, 5%)": {set: [[wgm, 60 ms, 0%, "yes, in use"]]}}
  - caption: Three slow probes, about 90 ms. Still inside 100 ms.
    send:
      - {path: [edge1, mpls, edge2], label: probe, color: "#1c7ed6"}
    tables: {"edge1: wgm window": {del: [p3], set: [[p8, 150 ms]]}, "edge1: voice class (100 ms, 5%)": {set: [[wgm, 90 ms, 0%, "yes, in use"]]}}
  - caption: Four slow probes, about 120 ms. wgm breaks the voice limit and wgi meets it, so edge1 points table 100 at wgi. The next voice packet takes the broadband tunnel.
    send:
      - {path: [edge1, mpls, edge2], label: probe, color: "#1c7ed6"}
      - {path: [edge1, inet, edge2], label: voice, color: "#e8590c"}
    ports: {edge1:mpls: null, edge1:inet: {text: voice here, tone: ok}}
    tables: {"edge1: wgm window": {del: [p4], set: [[p9, 150 ms]]}, "edge1: voice class (100 ms, 5%)": {set: [[wgm, 120 ms, 0%, "no"], [wgi, 0.3 ms, 0%, "yes, in use"]]}}
```

Now loss. With five probes, one lost probe is 20% loss, far over 5%. Take a path that loses 40% of
its packets. It drops in and out of the voice class as probes happen to get through or not, and
voice flips with it. That is **flapping**, and the lab's script has no defence against it on purpose.

**Hysteresis** is the defence. The condition for moving back is stricter than the one for moving
away, for example "bad for 3 s to leave, clean for 60 s to return". Products also make the window
longer. Cisco's Catalyst SD-WAN, for example, averages loss, latency and jitter over a 10-minute
poll interval. By default it decides on the last six intervals, which is the last hour. Its guide
says these defaults provide "damping of sorts". The trade-off is always the same: a long window is calm but
slow, a short one is fast but nervous.

**When no path meets the service level**, someone has to choose. The lab keeps the class on its
preferred tunnel. Cisco's application-aware routing offers several answers:

- use any available tunnel;
- drop the traffic (`strict`);
- send it to named backup transports;
- pick the least bad tunnel ("fallback to best path").

Which one is right depends on the traffic. A bad call beats no call. A payment that must not
travel over an unencrypted path is better dropped.

<details class="deeper"><summary>Going deeper: application-aware routing in Cisco Catalyst SD-WAN</summary>

Cisco's Catalyst SD-WAN policy guide describes one product's version of the loop above, and it shows
the same pieces with different defaults:

- **Probes are BFD.** Every data-plane tunnel runs a BFD
  session, and the guide says application-aware routing "uses the BFD Hello packets to measure the
  loss, latency, and jitter on the links". The hello interval is set per transport colour
  (`bfd color … hello-interval`), default 1 second, and the guide recommends a multiplier of 7
  for it.
- **Buckets, not single probes.** At each poll interval (`bfd app-route poll-interval`, default
  600,000 ms, 10 minutes) the device averages loss, latency and jitter per tunnel. It keeps six
  intervals as a sliding window, and the app-route multiplier (`bfd app-route multiplier`, default
  6, range 1 to 6) sets how many of the newest it uses to classify the tunnel.
- **No compliant tunnel.** Without `strict` the traffic still goes on one of the tunnels;
  with `strict` it is dropped; `backup-sla-preferred-color` sends it to named colours; and
  `fallback-to-best-path` picks the best of the bad tunnels, with an optional variance so that
  small differences don't keep changing the choice.

So a Cisco edge with defaults reacts to a brownout over minutes, by design, while BFD itself
still detects a dead tunnel within a few seconds. Other vendors make other choices; read the
defaults before you promise anyone a failover time.

</details>

## Blackout and brownout

A **blackout** is a link that is down. Classic routing handles that, slowly or quickly depending on
its timers. Border Gateway Protocol (BGP) peers send each other a KEEPALIVE message at an interval.
A peer drops the session when nothing arrives within the *hold time* (Request for Comments (RFC)
4271 §4.2, §4.4). The lab's edges run FRRouting (FRR) with its traditional profile, where those are
60 and 180 seconds (`bgpd/bgpd.h`). So for up to three minutes, traffic hashed into a dead tunnel
is lost.

BFD cuts that below a second. Each end sends small hellos at an agreed interval. The receiver
declares the session down when *Detect Mult* intervals pass with nothing (RFC 5880 §6.8.4). FRR's
default receive interval is 300 ms and the lab uses a multiplier of 3, so: 3 × 300 ms = 900 ms. BFD
then tells BGP, which drops the session and its routes.

A **brownout** is a link that is up but bad: congested, lossy, with jitter. Routing protocols do
not see it at all. Their hellos get through, so the route stays. This is the case SD-WAN was built
for. The probes see loss rise, and the voice class's service level is broken. The edge moves voice
to the other tunnel. The bulk transfer does not care, so it stays where it is.

```show
title: A brownout on the private WAN
text: Step through an edge moving voice when its preferred path gets slow.
simplifies: One branch and one head office, probes shown as single packets; real edges probe at a configured interval and average over a window.
stage:
  nodes:
    edge1: {at: [60, 150], label: branch edge}
    mpls: {at: [500, 40], label: private WAN}
    inet: {at: [500, 260], label: broadband}
    edge2: {at: [940, 150], label: head office edge}
  links:
    - {edge1-mpls: wgm}
    - {mpls-edge2: wgm}
    - {edge1-inet: wgi}
    - {inet-edge2: wgi}
tables:
  "edge1: voice path":
    columns: [tunnel, RTT, loss, meets SLA]
    rows:
      - [wgm, 22 ms, 0%, "yes, in use"]
      - [wgi, 41 ms, 0%, "yes"]
simulate:
  - caption: Voice uses wgm, the tunnel over the private WAN. Bulk uses wgi. Probes run down both tunnels all the time.
    send:
      - {path: [edge1, mpls, edge2], label: voice, color: "#e8590c"}
      - {path: [edge1, inet, edge2], label: bulk, color: "#868e96"}
  - caption: The private WAN gets congested. Probes on wgm come back slowly and some are lost. Routing still sees the link as up.
    send:
      - {path: [edge1, mpls, edge2], label: probe, color: "#1c7ed6", drop: "congested"}
    links: {mpls:edge1: blocked}
    tables: {"edge1: voice path": {set: [[wgm, 190 ms, 4%, "no"]]}}
  - caption: The voice service level (under 150 ms, under 1% loss) is broken on wgm and met on wgi, so edge1 moves voice. Bulk does not care and stays.
    send:
      - {path: [edge1, inet, edge2], label: voice, color: "#e8590c"}
    tables: {"edge1: voice path": {set: [[wgi, 41 ms, 0%, "yes, in use"]]}}
  - caption: The congestion clears and wgm's probes are clean again. Once the window's average meets the service level, voice moves back. A product with hysteresis waits longer before moving back than it did before moving away, so voice doesn't flap.
    links: {mpls:edge1: up}
    send:
      - {path: [edge1, mpls, edge2], label: voice, color: "#e8590c"}
    tables: {"edge1: voice path": {set: [[wgm, 22 ms, 0%, "yes, in use"], [wgi, 41 ms, 0%, "yes"]]}}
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

   If either copy arrives, the call is fine, so loss on one path does not reach the listener. Voice
   needs little bandwidth, so doubling it is cheap; doing the same for a backup would not be.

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

```quiz
question: "Which traffic should an SD-WAN policy move first when the private WAN starts losing 3% of packets?"
choices:
  - text: "Voice calls"
    correct: true
    why: "Voice cannot resend lost packets in time; 3% loss is clearly audible. It is small, so moving it costs little."
  - text: "Nightly backups"
    why: "Backups run over TCP, which resends lost packets; they get slower but stay correct."
  - text: "Nothing: the link is still up, so nothing needs to move"
    why: "That is the classic routing view. A brownout is exactly the case SD-WAN steering is for."
```

```quiz
question: "What does jitter measure?"
choices:
  - text: "How much the delay varies from one packet to the next"
    correct: true
    why: "Steady delay is easier for a voice call than delay that keeps changing."
  - text: "The share of packets that are lost"
    why: "That is loss, the third measurement."
  - text: "The round-trip time of a probe"
    why: "That is delay (latency); jitter is about how much it changes."
```

## Where you'll see this

- `wan-sd-wan-by-hand`: two transports, a tunnel over each, per-application policy routing, an SLA
  probe script moving voice during a brownout, and BFD for blackouts.
- `wan-ipsec-rekey-dpd`: why BGP over a tunnel needs its own fast failure detection.
- `wan-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [ITU-T G.114 (05/2003)](https://www.itu.int/rec/T-REC-G.114-200305-I/en): one-way transmission time; bands as summarised in Cisco, ["Understanding Delay in Packet Voice Networks"](https://www.cisco.com/c/en/us/support/docs/voice/voice-quality/5125-delay-details.html) (0–150 ms acceptable for most applications, 400 ms planning limit)
- [RFC 3550 §6.4.1](https://www.rfc-editor.org/rfc/rfc3550#section-6.4.1): RTP interarrival jitter, J(i) = J(i−1) + (|D(i−1,i)| − J(i−1))/16
- [RFC 3393](https://www.rfc-editor.org/rfc/rfc3393): IP packet delay variation (ipdv)
- [RFC 5880 §6.8.4](https://www.rfc-editor.org/rfc/rfc5880#section-6.8.4): BFD detection time
- [RFC 4271 §4.2, §4.4](https://www.rfc-editor.org/rfc/rfc4271#section-4.2): BGP Hold Time and KEEPALIVE
- FRR source: [`bgpd/bgpd.h`](https://github.com/FRRouting/frr/blob/master/bgpd/bgpd.h) (default keepalive 60 s, hold 180 s) and [`bgpd/bgp_vty.h`](https://github.com/FRRouting/frr/blob/master/bgpd/bgp_vty.h) (datacenter profile 3 s and 9 s); [FRR BFD docs](https://docs.frrouting.org/en/latest/bfd.html) (receive interval default 300 ms)
- [WireGuard protocol](https://www.wireguard.com/protocol/): transport data message layout, padding to 16 bytes, 16-byte tag
- Cisco, [Catalyst SD-WAN Policies Configuration Guide, release 17: Application-Aware Routing](https://www.cisco.com/c/en/us/td/docs/routers/sdwan/configuration/policies/ios-xe-17/policies-book-xe/application-aware-routing.html): BFD probes, poll interval 600,000 ms, app-route multiplier 6, strict / backup-preferred-color / fallback-to-best-path
- Lab `wan-sd-wan-by-hand`: the `sla-steer` script (`configs/sdwan-init.sh`) and the measured status output quoted above
