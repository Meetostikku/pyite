# Fast failure detection and failover

## Introduction

**The underlay in brief.** In a Clos fabric every leaf connects to every spine, and External Border
Gateway Protocol (eBGP) runs on each of those links. `dc-leaf-spine-underlay-ebgp-underlay`, the
first lab of this series, tells where the design came from. The next two labs spread traffic over
both spines and keep the leaves out of the transit path.

**The problem: a dead spine that looks alive.** A pulled cable is noticed at once, because the
interface goes down. Some failures leave the interface up: a dead optic in the middle of the link,
a hung line card, a wedged routing process. Then BGP only notices when its **hold timer** runs out,
and until then the leaf keeps hashing a share of its flows into a next hop that drops them.

**Where it came from.** K. Lougheed of cisco Systems and Y. Rekhter of International Business Machines (IBM) wrote the first BGP specification, Request for Comments (RFC) 1105, in June 1989 ([RFC 1105 §3.1](https://www.rfc-editor.org/rfc/rfc1105.html)).

Bidirectional Forwarding Detection (BFD) came much later, as one fast check that every routing protocol can share. D. Katz and D. Ward of Juniper Networks published it in June 2010 ([RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html)).

**Where this lab fits.** This is the last of four labs in the leaf-spine underlay series of the
data center module. You lower the eBGP timers, add BFD, and fail a spine link to see how long
traffic is lost. After it, the module builds the overlay on this underlay, starting with
`dc-reading-vxlan-evpn-l2`.

## Before you start

<!-- only: srl -->
- `dc-leaf-spine-underlay-valley-routes`: valley-free leaf export policies.
- `bgp-ebgp-fundamentals-timers-liveness`: keepalives and hold-time negotiation between two routers.
<!-- /only -->
<!-- only: frr -->
- `dc-leaf-spine-underlay-valley-routes-frr`: valley-free leaf export route-maps.
- `bgp-ebgp-fundamentals-timers-liveness-frr`: keepalives and hold-time negotiation between two routers.
<!-- /only -->
- Two ideas from the earlier labs: a leaf hashes each flow onto one of its two uplinks, and a spine withdraws a route when it loses the session behind it.
- What a blackhole is: a path that still looks usable while the packets sent along it are lost.

## Scenario

<!-- only: srl -->
Your leaf-spine fabric now runs active-active Equal-Cost Multi-Path (ECMP) with valley-free routing. But every External Border Gateway Protocol (eBGP) session still uses the default 30-second keepalive and 90-second hold time. A silent control-plane failure could blackhole half of your east-west flows for a minute and a half. In this lab you tighten eBGP timers and test a spine link failure.
<!-- /only -->
<!-- only: frr -->
Your leaf-spine fabric now runs active-active Equal-Cost Multi-Path (ECMP) with valley-free routing. But every External Border Gateway Protocol (eBGP) session still uses the FRRouting (FRR) default: a 60-second keepalive and a 180-second hold time. A silent control-plane failure could blackhole half of your east-west flows for three minutes. In this lab you tighten eBGP timers and test a spine link failure.
<!-- /only -->

| Node | Role | Peer group | Underlay peers |
|------|------|------------|----------------|
| `leaf1` | Leaf (Autonomous System (AS) `65101`) | `spines` | `10.0.1.1` (`spine1`), `10.0.2.1` (`spine2`) |
| `leaf2` | Leaf (AS `65102`) | `spines` | `10.0.3.1` (`spine1`), `10.0.4.1` (`spine2`) |
| `h1`, `h2` | Servers | — | `192.168.1.10` ↔ `192.168.2.10` |

## Concepts for this lab

With ECMP and valley-free routing in place (`dc-reading-clos-underlay`), the remaining underlay question is how quickly a leaf detects a failed spine and withdraws it from the Forwarding Information Base (FIB).

### Hard failures vs soft failures

<!-- only: srl -->
When a direct copper or fiber cable is unplugged, the Ethernet physical layer detects loss of carrier immediately and sets the interface's operational state to `down`. **Fast external fallover** then tears down the eBGP session at once. It withdraws all routes learned over that peering from the Routing Information Base (RIB), and rewrites the FIB's ECMP next-hop group to point only at the surviving spine. How much traffic is lost depends on how quickly the platform reports the link down and reprograms its forwarding table (hardware or software forwarding, table size). Measure it rather than assume a figure.
<!-- /only -->
<!-- only: frr -->
When a direct copper or fiber cable is unplugged, the Ethernet physical layer detects loss of carrier immediately and sets the interface's operational state to `down`. FRR's **fast external failover** (on by default) then tears down every eBGP session on that interface at once. It withdraws all routes learned over that peering from the Routing Information Base (RIB), and rewrites the FIB's ECMP next-hop group to point only at the surviving spine. How much traffic is lost depends on how quickly the platform reports the link down and reprograms its forwarding table (hardware or software forwarding, table size). Measure it rather than assume a figure.
<!-- /only -->

<!-- only: srl -->
On SR Linux the setting is called fast-failover. It is on by default, and it covers internal sessions as well as external ones ([SR Linux 25.10.1 BGP data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang)).
<!-- /only -->
<!-- only: frr -->
The setting is worth knowing by name because FRR doesn't print it in the running configuration while it is on ([FRR BGP documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html)). If someone has turned it off, a pulled cable is noticed only by the hold timer, like the soft failures below.
<!-- /only -->

Why lean on the link so heavily? The fabric design in Request for Comments (RFC) 7938 runs no interior gateway protocol underneath, so only two things can report a dead neighbor: missing keepalives and a link going down. Keepalives alone can take several seconds. The links are mostly point-to-point fiber, where a physical failure is "often detected in milliseconds" ([RFC 7938 §7.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.1)). The cost is a blind spot. The trigger sees only what the interface sees, and some failures never reach the interface.

<!-- only: srl -->
**Soft failures** behave very differently. Think of a silent failure inside an optical device or media converter in the middle of the link, a line card whose forwarding chip has hung, or a wedged routing process. Each leaves the physical Ethernet interface `up`. Without a protocol heartbeat, Border Gateway Protocol (BGP) has no signal that the peer is unreachable. It keeps forwarding half of the fabric's 5-tuple flows into a dead next hop until its **Hold Timer** expires: a 90-second blackhole under default timers.
<!-- /only -->
<!-- only: frr -->
**Soft failures** behave very differently. Think of a silent failure inside an optical device or media converter in the middle of the link, a line card whose forwarding chip has hung, or a wedged routing process. Each leaves the physical Ethernet interface `up`. Without a protocol heartbeat, Border Gateway Protocol (BGP) has no signal that the peer is unreachable. It keeps forwarding half of the fabric's 5-tuple flows into a dead next hop until its **Hold Timer** expires: a 180-second blackhole under FRR's default timers.
<!-- /only -->

A heartbeat has a limit of its own: it proves only one direction. leaf1's hold timer says that leaf1 can still hear spine1, and nothing about whether spine1 hears leaf1. In the simulation below, spine1 is the side that goes deaf, so spine1 is the side that times out. It then sends a NOTIFICATION message and closes the session ([RFC 4271 §6.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.5)). That message travels in the direction that still works, and it is how leaf1 finds out.

<!-- only: srl -->
```show
title: A soft failure keeps carrier up and traffic disappears
text: Simulated. An optical transport box between leaf1 and spine1 stops passing leaf1's frames but keeps its lasers on toward both switches, with default 30 s / 90 s timers.
simulate:
  - caption: Frames from leaf1 stop reaching spine1, but each switch still receives light from the box in the middle, so leaf1's e1-1 and spine1's e1-1 both stay up, and nothing tells BGP.
    ports: {leaf1:e1-1: {text: oper up, tone: warn}}
  - caption: Flows that hash to spine1 leave leaf1's e1-1 and vanish. leaf1 has no idea.
    send: [{path: [h1, leaf1, spine1], label: "flow to h2", color: "#e8590c", drop: "one-way break"}]
  - caption: spine1 stops hearing KEEPALIVEs from leaf1. Only when 90 s pass with nothing does spine1's hold timer expire and the session drop. Until then about half of h1's flows are blackholed.
    send: [{from: leaf1, to: spine1, label: KEEPALIVE, color: "#1c7ed6", drop: "lost"}]
    ports: {spine1:e1-1: {text: "hold 90 s…", tone: bad}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A soft failure keeps carrier up and traffic disappears
text: Simulated. An optical transport box between leaf1 and spine1 stops passing leaf1's frames but keeps its lasers on toward both switches, with FRR's default 60 s / 180 s timers.
simulate:
  - caption: Frames from leaf1 stop reaching spine1, but each switch still receives light from the box in the middle, so both interfaces stay up and nothing tells BGP.
    ports: {leaf1:eth1: {text: oper up, tone: warn}}
  - caption: Flows that hash to spine1 leave leaf1's eth1 and vanish. leaf1 has no idea.
    send: [{path: [h1, leaf1, spine1], label: "flow to h2", color: "#e8590c", drop: "one-way break"}]
  - caption: spine1 stops hearing KEEPALIVEs from leaf1. Only when 180 s pass with nothing does spine1's hold timer expire and the session drop. Until then about half of h1's flows are blackholed.
    send: [{from: leaf1, to: spine1, label: KEEPALIVE, color: "#1c7ed6", drop: "lost"}]
    ports: {spine1:eth1: {text: "hold 180 s…", tone: bad}}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: what the physical layer catches on its own</summary>

<!-- only: srl -->
A plain one-way fiber cut is usually *not* a soft failure on modern links. The switch whose receive strand went dark loses signal and takes its port down at once. From 10 Gb/s up, Ethernet also has **link fault signaling** (Institute of Electrical and Electronics Engineers (IEEE) 802.3 clause 46). The side that lost signal sends a "Remote Fault" sequence on its transmit strand, and the far side stops sending data in reply. Most switches then report that link as down as well. So both ends usually notice quickly, and fast fallover does the rest.
<!-- /only -->
<!-- only: frr -->
A plain one-way fiber cut is usually *not* a soft failure on modern links. The switch whose receive strand went dark loses signal and takes its port down at once. From 10 Gb/s up, Ethernet also has **link fault signaling** (Institute of Electrical and Electronics Engineers (IEEE) 802.3 clause 46). The side that lost signal sends a "Remote Fault" sequence on its transmit strand, and the far side stops sending data in reply. Most switches then report that link as down as well. So both ends usually notice quickly, and fast failover does the rest.
<!-- /only -->

What the physical layer can't see is a fault *between* two healthy lasers. Examples are a wavelength-multiplexing or media-converter shelf that keeps light on both sides while dropping frames, a switch chip that has stopped forwarding while its ports stay up, or a control plane too busy to answer. Those are the cases BGP timers and Bidirectional Forwarding Detection (BFD) exist for.

Two knobs work the other way, delaying reaction on purpose. A **carrier delay** or **link debounce** timer ignores flaps shorter than its value, so a marginal optic doesn't flap every BGP session. And **dampening** suppresses an interface or route that flaps repeatedly. Both trade a little extra outage on a real failure for stability on a noisy link.

</details>

### BGP hold-time negotiation and BFD

<!-- only: srl -->
Under RFC 4271 §4.2, each BGP peer advertises its proposed **Hold Time** inside its `OPEN` message (SR Linux proposes `90 s` by default, with `KEEPALIVE` sent every `30 s`). Both peers adopt the **smaller** of the two proposed hold times. Each then sends keepalives at one-third of that negotiated value, or at its own configured interval if that is shorter. The smallest legal non-zero Hold Time is `3 s` (`0` disables keepalives altogether). So setting `keepalive-interval 3` and `hold-time 9` on the leaves lowers both the leaves *and* the spines to `3 s / 9 s`, without editing spine configs.
<!-- /only -->
<!-- only: frr -->
Under RFC 4271 §4.2, each BGP peer advertises its proposed **Hold Time** inside its `OPEN` message. RFC 4271 suggests `90 s`; FRR's `frr defaults traditional` proposes `180 s` and sends a `KEEPALIVE` every `60 s`. Both peers adopt the **smaller** of the two proposed hold times. Each sends keepalives at one-third of that negotiated value, or at its own configured keepalive if that is smaller. The smallest legal non-zero Hold Time is `3 s` (`0` disables keepalives altogether). So setting `timers 3 9` on the leaves lowers both the leaves *and* the spines to `3 s / 9 s`, without editing spine configs.
<!-- /only -->

**Why negotiate at all?** Two routers that disagree about when to give up are a problem: one tears the session down while the other still trusts it. In the first BGP specification, every message header carried its sender's hold time ([RFC 1105 §3.1](https://www.rfc-editor.org/rfc/rfc1105.html)). BGP version 4 settles one value per connection instead, "to ensure that Hold Timers are symmetric" ([RFC 4271 Appendix B](https://www.rfc-editor.org/rfc/rfc4271.html#appendix-B)).

What this buys you is tuning from one end: the more impatient side wins, so two leaves can speed up a whole fabric. The cost is the same fact seen from the other side. Any neighbor can impose a short hold time on you, unless you refuse the session.

**Why one-third?** RFC 4271 calls it "a reasonable maximum" and gives no further reasoning, but the arithmetic shows what it does: a keepalive or two can be delayed without ending the session. The heartbeat is cheap, since a keepalive is only the 19-byte message header. Any UPDATE restarts the timer as well. BGP forbids sending more than one per second ([RFC 4271 §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4)). Together with the 3-second floor, that puts a limit on how fast BGP can detect anything by itself.

<!-- only: frr -->
The Hold Time travels only in the `OPEN` message, so a new value can't reach a session that is already up. On FRR, changing `timers` stores the new value and waits: the running session keeps its old timers until it restarts. You restart it with `clear bgp *` (all sessions) or `clear bgp 10.0.1.1` (one peer). A hard clear drops the Transmission Control Protocol (TCP) session, and the routes learned over it, for a moment. On a live fabric you clear one spine at a time, so ECMP carries traffic on the other.

FRR also ships a second set of defaults, the datacenter profile, for networks under one administration that want aggressive timers ([FRR basic setup](https://docs.frrouting.org/en/stable-10.4/basic.html)). In the 10.4 source its BGP values are a 3-second keepalive and a 9-second hold time ([bgp_vty.h](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_vty.h)), the same numbers you set by hand here. This lab's routers use the traditional profile.

<!-- /only -->
```figure
type: header
title: BGP OPEN message, showing the Hold Time
note: "Layout from RFC 4271 §4.1, §4.2."
fields:
  - {name: Marker, bits: 128, about: "All ones; a fixed pattern that marks the start of every BGP message"}
  - {name: Length, bits: 16, about: "Total size of the message in bytes, header included"}
  - {name: Type, bits: 8, value: 1, about: "Message type: 1 means OPEN"}
  - {name: Version, bits: 8, value: 4, about: "BGP version number"}
  - {name: My Autonomous System, short: My AS, bits: 16, about: "The sender's Autonomous System Number (ASN)"}
  - {name: Hold Time, bits: 16, highlight: true, about: "Seconds the sender will wait without hearing from its peer before declaring the session dead"}
  - {name: BGP Identifier, bits: 32, about: "The sender's Router ID"}
  - {name: Optional Parameters Length, short: Opt Param Len, bits: 8, about: "Size in bytes of the optional parameters (such as capabilities) that follow"}
  - {name: Optional Parameters, bytes: var, about: "Optional parameters, such as capabilities"}
```

<!-- only: srl -->
Setting BGP timers much lower than `3 s / 9 s` risks false session flaps during brief control-plane processor spikes, because BGP runs in software over Transmission Control Protocol (TCP). The way out is to keep moderate BGP timers (`3 s / 9 s`) and add **Bidirectional Forwarding Detection (BFD)** (RFC 5880, `routing-bfd`). BFD exchanges tiny User Datagram Protocol (UDP) port `3784` control packets, at millisecond intervals: for example `50 ms` × detection multiplier `3` = `150 ms`.
<!-- /only -->
<!-- only: frr -->
Setting BGP timers much lower than `3 s / 9 s` risks false session flaps during brief control-plane processor spikes, because BGP runs in software over TCP. The way out is to keep moderate BGP timers (`3 s / 9 s`) and add **Bidirectional Forwarding Detection (BFD)** (RFC 5880, `routing-bfd-frr`). BFD exchanges tiny User Datagram Protocol (UDP) port `3784` control packets, at millisecond intervals: for example `50 ms` × detection multiplier `3` = `150 ms`.
<!-- /only -->

<!-- only: srl -->
When three consecutive BFD packets vanish, BFD tells BGP to tear down the session immediately. You get sub-second detection and a stable control plane.
<!-- /only -->
<!-- only: frr -->
When three consecutive BFD packets vanish, BFD tells BGP to tear down the session immediately. You get sub-second detection and a stable control plane. On FRR that is `neighbor spines bfd`, served by the `bfdd` daemon.
<!-- /only -->

BFD answers two problems. Routing protocols' own hellos were too slow for some uses, and some links had no failure signal at all. Its authors wanted one detector that works over any medium and for any protocol, "to avoid a proliferation of different methods" ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)). They meant it to live in the forwarding engine where a system has a separate one. There it tests the path packets really take, and it doesn't depend on the routing process staying healthy ([RFC 5880 §2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2)).

The price is one more protocol to run, configure and size. Many sessions with very short intervals can overload a processor ([RFC 5880 §7](https://www.rfc-editor.org/rfc/rfc5880.html#section-7)), and RFC 7938 §7.1 points out that BFD asks more of vendor software and possibly hardware.

<!-- only: srl -->
Turning it on isn't enough to get 150 ms either. SR Linux defaults to 1-second intervals and a multiplier of 3, so an untuned session takes 3 seconds, and virtual SR Linux instances accept nothing shorter than 1 second ([SR Linux 25.10.1 BFD data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/bfd/srl_nokia-bfd.yang)).
<!-- /only -->
<!-- only: frr -->
Turning it on isn't enough to get 150 ms either. FRR defaults to 300 ms intervals and a multiplier of 3, so an untuned session takes 900 ms ([FRR BFD documentation](https://docs.frrouting.org/en/stable-10.4/bfd.html)).
<!-- /only -->

<!-- only: srl -->
```show
title: OPEN negotiates 9 s; BFD would catch it in 150 ms
text: Simulated. leaf1 proposes 9 s, spine1 still proposes the default 90 s.
tables:
  "leaf1 ↔ spine1 timers":
    columns: [timer, value]
    rows: []
simulate:
  - caption: Task 1 changes leaf1's timers, so SR Linux resets the session and each side sends a fresh OPEN with its Hold Time.
    send:
      - {from: leaf1, to: spine1, label: "OPEN · hold 9", color: "#1c7ed6"}
      - {from: spine1, to: leaf1, label: "OPEN · hold 90", color: "#1c7ed6"}
  - caption: Both adopt the smaller, 9 s, and send a KEEPALIVE every 3 s. spine1's config was never touched.
    tables: {"leaf1 ↔ spine1 timers": {set: [[negotiated hold, 9 s], [keepalive, 3 s]]}}
    send: [{from: spine1, to: leaf1, label: "KEEPALIVE · 3 s", color: "#2b8a3e"}]
  - caption: With BFD added (not in this lab), UDP 3784 hellos every 50 ms would flag a one-way break after 3 missed, 150 ms, and tell BGP to drop the session straight away.
    send: [{from: leaf1, to: spine1, label: "BFD · 50 ms", color: "#1c7ed6", drop: "3 missed"}]
    ports: {leaf1:e1-1: {text: BFD down, tone: bad}}
```

Here is the exchange of BGP OPEN messages as it really happened on leaf1's link to spine1 when Task 1 was committed:

```show
title: Two OPEN messages, two hold times, the smaller one wins
text: Every BGP message on leaf1 e1-1 in the first few seconds after Task 1's commit, from a capture of this lab.
simplifies: Both sides opened a TCP connection at once, and one of the two was closed again with a NOTIFICATION (a connection collision); only the connection that stayed up is drawn. Times are counted from leaf1's first NOTIFICATION.
scene:
  type: ladder
  from: "dc-leaf-spine-underlay-fast-failover, capture on leaf1 e1-1, tcp port 179, SR Linux 25.10"
  parties: [{leaf1: "leaf1 (AS 65101)"}, {spine1: "spine1 (AS 65001)"}]
start: {mark: {leaf1: {text: "hold 90, keepalive 30", tone: muted}, spine1: {text: "hold 90, keepalive 30", tone: muted}}}
simulate:
  - caption: "New timers need a new OPEN, so leaf1 closes the session first: a NOTIFICATION with error Cease. spine1 later reports it as Other Configuration Change."
    send:
      - {from: leaf1, to: spine1, label: "NOTIFICATION: Cease", time: "0 s", pdu: {proto: BGP NOTIFICATION, Error: 6 Cease}, tag: [Error]}
    mark: {leaf1: {text: "now hold 9, keepalive 3", tone: info}}
  - caption: "The session restarts with fresh OPEN messages. spine1 still proposes its own configured hold time, 90 s."
    send:
      - {from: spine1, to: leaf1, label: "OPEN: hold time 90 s", time: "+13 ms", pdu: {proto: BGP OPEN, My AS: "65001", Hold Time: 90 s, BGP ID: 10.255.0.1}, tag: [Hold Time]}
  - caption: "leaf1 proposes 9 s, the value Task 1 set."
    send:
      - {from: leaf1, to: spine1, label: "OPEN: hold time 9 s", time: "+24 ms", pdu: {proto: BGP OPEN, My AS: "65101", Hold Time: 9 s, BGP ID: 10.255.0.11}, new: [Hold Time], tag: [Hold Time]}
  - caption: "Each side accepts the other's OPEN with a KEEPALIVE. The rule is the same at both ends: use the smaller of the two hold times, 9 s, and send a KEEPALIVE every third of it."
    send:
      - {from: leaf1, to: spine1, label: KEEPALIVE, time: "+25 ms"}
      - {from: spine1, to: leaf1, label: KEEPALIVE, time: "+37 ms"}
    mark: {leaf1: {text: "agreed: hold 9 s", tone: ok}, spine1: {text: "agreed: hold 9 s", tone: ok}}
  - caption: "From now on both send a KEEPALIVE every 3 s, though spine1's own settings still say 90 and 30. Its state shows hold-time 90 configured, negotiated-hold-time 9, negotiated-keepalive-interval 3."
    send:
      - {from: leaf1, to: spine1, label: KEEPALIVE, time: "+3.01 s"}
      - {from: spine1, to: leaf1, label: KEEPALIVE, time: "+3.03 s"}
      - {from: leaf1, to: spine1, label: KEEPALIVE, time: "+6.01 s"}
      - {from: spine1, to: leaf1, label: KEEPALIVE, time: "+6.04 s"}
    mark: {spine1: {text: "configured 90, uses 9", tone: info}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: OPEN negotiates 9 s; BFD would catch it in 150 ms
text: Simulated. leaf1 proposes 9 s, spine1 still proposes FRR's default 180 s.
tables:
  "leaf1 ↔ spine1 timers":
    columns: [timer, value]
    rows: []
simulate:
  - caption: Task 1 sets timers 3 9 and then clear bgp * restarts the session, so each side sends a fresh OPEN with its Hold Time.
    send:
      - {from: leaf1, to: spine1, label: "OPEN · hold 9", color: "#1c7ed6"}
      - {from: spine1, to: leaf1, label: "OPEN · hold 180", color: "#1c7ed6"}
  - caption: Both adopt the smaller, 9 s, and send a KEEPALIVE every 3 s. spine1's config was never touched.
    tables: {"leaf1 ↔ spine1 timers": {set: [[negotiated hold, 9 s], [keepalive, 3 s]]}}
    send: [{from: spine1, to: leaf1, label: "KEEPALIVE · 3 s", color: "#2b8a3e"}]
  - caption: With BFD added (not in this lab), UDP 3784 hellos every 50 ms would flag a one-way break after 3 missed, 150 ms, and tell BGP to drop the session straight away.
    send: [{from: leaf1, to: spine1, label: "BFD · 50 ms", color: "#1c7ed6", drop: "3 missed"}]
    ports: {leaf1:eth1: {text: BFD down, tone: bad}}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: how BFD works, packet by packet</summary>

BFD is a hello protocol with one job. It tells a client (BGP, Open Shortest Path First (OSPF), a static route) that the forwarding path to a neighbor has stopped working, faster than the client could notice by itself (RFC 5880).

**The packet.** A single-hop BFD control packet is a 24-byte UDP datagram to destination port 3784. It is sent with Internet Protocol (IP) Time to Live 255, so the receiver can reject anything that crossed a router (RFC 5881 §4, §5). Multihop sessions, between loopbacks, use port 4784 (RFC 5883).

| Field | Size | What it says |
|---|---|---|
| Version | 3 bits | 1 |
| Diagnostic | 5 bits | why the session last went down: 1 detection time expired, 3 neighbor signaled down, 7 administratively down |
| State | 2 bits | the sender's view: 0 AdminDown, 1 Down, 2 Init, 3 Up |
| Flags | 6 bits | Poll and Final (for changing timers without a reset), Control Plane Independent, Demand mode and others |
| Detect Mult | 8 bits | how many intervals may pass with nothing heard |
| My Discriminator, Your Discriminator | 32 bits each | session identifiers, so one address pair can carry several sessions |
| Desired Min TX Interval | 32 bits | how often the sender would like to send, in microseconds |
| Required Min RX Interval | 32 bits | the fastest the sender can receive |

**The handshake.** Both sides start in Down and send packets saying so. A side in Down that hears Down moves to Init, and one that hears Init moves to Up. A side in Init moves to Up when it hears Init or Up. If a side in Down hears Up, it stays Down: the peer hasn't noticed the failure yet, and must first agree that the session is down ([RFC 5880 §6.2](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.2)). So a session comes Up only when each side has proof the other hears it, which is exactly what catches a one-way failure.

**The timers.** Each direction uses the slower of "how fast I want to send" and "how fast you can receive". The detection time is the *remote* Detect Mult times that agreed interval. With 50 ms both ways and a multiplier of 3, a dead path is declared after 150 ms. Sessions start slow (at least 1 second between packets until Up, RFC 5880 §6.8.3) and speed up once established. The slow start keeps BFD's traffic negligible while a session is not Up, for example when the neighbor doesn't run BFD at all.

**Where it runs.** On a hardware switch, BFD can be generated and checked close to the forwarding chip, where a busy control plane doesn't cause false alarms. On FRR, the `bfdd` daemon sends the BFD packets itself as an ordinary process unless you attach a separate BFD data plane ([FRR BFD documentation](https://docs.frrouting.org/en/stable-10.4/bfd.html)), so very aggressive timers on a loaded host can flap. A good rule is to pick the most aggressive timer that the *slowest* device in the fabric sustains under load.

**BFD and graceful restart.** A router can restart its control plane while its forwarding plane carries on (graceful restart). If BFD goes quiet meanwhile, has forwarding died, or only the software that sends BFD? The `C` (Control Plane Independent) bit answers that. If both sides set it, a BFD failure means packets really aren't getting through, and the restart should be aborted. If either side clears it, the silence may only be a side effect of the restart, and aborting is best avoided ([RFC 5882 §4.3](https://www.rfc-editor.org/rfc/rfc5882.html#section-4.3)).

</details>

<details class="deeper"><summary>Going deeper: the peer that talks but doesn't listen</summary>

The hold timer watches what arrives. For a long time nothing in BGP watched what leaves. Picture an overloaded router that keeps sending keepalives but has stopped reading its own input. Its advertised TCP receive window shrinks to zero, so nothing you send gets through. Your hold timer stays happy, your withdrawals wait in a queue, and the peer keeps forwarding on old routes.

<!-- only: srl -->
A second timer, the **Send Hold Timer**, closes the gap. It ends a session when nothing could be sent for too long ([RFC 9687 §3](https://www.rfc-editor.org/rfc/rfc9687.html#section-3)). The suggested value is the greater of 8 minutes and twice the hold time ([RFC 9687 §6](https://www.rfc-editor.org/rfc/rfc9687.html#section-6)), so it is a safety net and not a fast failover tool.
<!-- /only -->
<!-- only: frr -->
A second timer, the **Send Hold Timer**, closes the gap. It ends a session when nothing could be sent for too long ([RFC 9687 §3](https://www.rfc-editor.org/rfc/rfc9687.html#section-3)). The suggested value is the greater of 8 minutes and twice the hold time ([RFC 9687 §6](https://www.rfc-editor.org/rfc/rfc9687.html#section-6)), so it is a safety net and not a fast failover tool. FRR 10.4 has a check of this kind: reading its source, it ends the session once its output queue has made no progress for two hold times ([bgp_packet.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_packet.c)).
<!-- /only -->

The Send Hold Timer is recent. J. Snijders, B. Cartwright-Cox and Y. Qu published it in November 2024 ([RFC 9687](https://www.rfc-editor.org/rfc/rfc9687.html)).

</details>

### Reading the `show` output in this lab

<!-- only: srl -->
In `info from state network-instance default protocols bgp neighbor 10.0.1.1 timers`:
<!-- /only -->
<!-- only: frr -->
`show bgp neighbors 10.0.1.1` prints two timer lines near the top:
<!-- /only -->

| Field | Meaning |
|---|---|
<!-- only: srl -->
| `hold-time` / `keepalive-interval` | Locally configured values proposed in `leaf1`'s `OPEN` message (`9` / `3`) |
| `negotiated-hold-time` | The active hold time agreed by both peers (`min(local, remote) = 9 s`) |
| `negotiated-keepalive-interval` | Active heartbeat interval (`negotiated-hold-time / 3 = 3 s`) |
<!-- /only -->
<!-- only: frr -->
| `Hold time is 9 seconds, keepalive interval is 3 seconds` | The **negotiated** values the running session uses (`min(local, remote)` hold time, and the keepalive derived from it) |
| `Configured hold time is 9 seconds, keepalive interval is 3 seconds` | What this router proposes in its next `OPEN`; it differs from the line above until the session restarts |
| `Connections established 2; dropped 1` | How many times this session came up and went down since FRR started |
| `Last reset 00:00:10, Notification sent (Hold Timer Expired)` | When and why the session last went down |
<!-- /only -->

## Part 1 — Why default BGP timers are too slow for a fabric

<!-- only: srl -->
Tightening BGP timers from `30 s / 90 s` to `3 s / 9 s` cuts soft-failure blackhole time tenfold while staying safe against brief control-plane bursts.
<!-- /only -->
<!-- only: frr -->
Tightening BGP timers from `60 s / 180 s` to `3 s / 9 s` cuts soft-failure blackhole time twentyfold while staying safe against brief control-plane bursts.
<!-- /only -->

Step through the heartbeat the new timers give, and what it means when it stops.

<!-- only: srl -->
```show
title: 3 s KEEPALIVE heartbeat on leaf1–spine1
text: Step through KEEPALIVEs every 3 seconds and the 9-second hold timer they reset. After Task 1, Live shows real BGP KEEPALIVE packets crossing leaf1–spine1 every 3 seconds.
live: {link: "leaf1:e1-1", filter: "tcp port 179", match: "KEEPALIVE", label: "KEEPALIVE", color: "#2b8a3e"}
simulate:
  - caption: Both OPENs offered timers and the session uses the lower hold time, 9 s, with a KEEPALIVE every 9 / 3 = 3 s. Each side sends one, and each one received restarts the other side's 9-second hold timer.
    send:
      - {from: leaf1, to: spine1, label: "KEEPALIVE (3 s)", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Hold Time: 9 s (negotiated), Interval: 3 s}}
      - {from: spine1, to: leaf1, label: "KEEPALIVE (3 s)", color: "#1c7ed6", at: 0.5, pdu: {proto: BGP KEEPALIVE, Hold Time: 9 s (negotiated), Interval: 3 s}}
  - caption: Three seconds later the next pair crosses the link, and the hold timers start again from 9 s.
    send:
      - {from: leaf1, to: spine1, label: "KEEPALIVE (3 s)", color: "#2b8a3e"}
      - {from: spine1, to: leaf1, label: "KEEPALIVE (3 s)", color: "#1c7ed6", at: 0.5}
  - caption: If KEEPALIVEs stop arriving while the link stays up, leaf1 declares spine1 dead after three missed intervals, 9 s, instead of 90 s with the defaults, and drops the routes it learned from spine1.
    send:
      - {from: spine1, to: leaf1, label: "KEEPALIVE (3 s)", color: "#1c7ed6", drop: "3 missed, 9 s"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: 3 s KEEPALIVE heartbeat on leaf1–spine1
text: Step through KEEPALIVEs every 3 seconds and the 9-second hold timer they reset. After Task 1, Live shows real BGP KEEPALIVE packets crossing leaf1–spine1 every 3 seconds.
live: {link: "leaf1:eth1", filter: "tcp port 179", match: "KEEPALIVE", label: "KEEPALIVE", color: "#2b8a3e"}
simulate:
  - caption: Both OPENs offered timers and the session uses the lower hold time, 9 s, with a KEEPALIVE every 3 s. Each side sends one, and each one received restarts the other side's 9-second hold timer.
    send:
      - {from: leaf1, to: spine1, label: "KEEPALIVE (3 s)", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Hold Time: 9 s (negotiated), Interval: 3 s}}
      - {from: spine1, to: leaf1, label: "KEEPALIVE (3 s)", color: "#1c7ed6", at: 0.5, pdu: {proto: BGP KEEPALIVE, Hold Time: 9 s (negotiated), Interval: 3 s}}
  - caption: Three seconds later the next pair crosses the link, and the hold timers start again from 9 s.
    send:
      - {from: leaf1, to: spine1, label: "KEEPALIVE (3 s)", color: "#2b8a3e"}
      - {from: spine1, to: leaf1, label: "KEEPALIVE (3 s)", color: "#1c7ed6", at: 0.5}
  - caption: If KEEPALIVEs stop arriving while the link stays up, leaf1 declares spine1 dead after three missed intervals, 9 s, instead of 180 s with the defaults, and drops the routes it learned from spine1.
    send:
      - {from: spine1, to: leaf1, label: "KEEPALIVE (3 s)", color: "#1c7ed6", drop: "3 missed, 9 s"}
```
<!-- /only -->

<!-- only: srl -->
**Task 1.** Lower the eBGP timers on the `spines` peer group to `keepalive-interval 3` and `hold-time 9` on both `leaf1` and `leaf2`.
<!-- /only -->
<!-- only: frr -->
**Task 1.** Lower the eBGP timers on the `spines` peer group to keepalive `3` and hold time `9` on both `leaf1` and `leaf2`. Then reset the sessions, so the new hold time is offered in a fresh `OPEN`.
<!-- /only -->

<!-- only: srl -->
```on:leaf1
enter candidate
set / network-instance default protocols bgp group spines timers keepalive-interval 3 hold-time 9
commit now
```
<!-- /only -->
<!-- only: frr -->
Set the timers on `leaf1` first and look before you clear:

```on:leaf1
configure terminal
router bgp 65101
 neighbor spines timers 3 9
end
show bgp neighbors 10.0.1.1
```
<!-- /only -->

```vendors
eos:
  cmd: |
    router bgp 65101
     neighbor spines timers 3 9
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

<!-- only: srl -->
```on:leaf2
enter candidate
set / network-instance default protocols bgp group spines timers keepalive-interval 3 hold-time 9
commit now
```
<!-- /only -->
<!-- only: frr -->
The configured values changed, but the session still runs on the old ones:
<!-- /only -->

<!-- only: srl -->
Verify the negotiated timers on `leaf1`:
<!-- /only -->
<!-- only: frr -->
```text
  BGP state = Established, up for 00:00:49
  Hold time is 180 seconds, keepalive interval is 60 seconds
  Configured hold time is 9 seconds, keepalive interval is 3 seconds
```
<!-- /only -->

<!-- only: srl -->
```on:leaf1
info from state network-instance default protocols bgp neighbor 10.0.1.1 timers
```
<!-- /only -->
<!-- only: frr -->
Reset both sessions on `leaf1`, then do the same on `leaf2`:
<!-- /only -->

<!-- only: srl -->
```text
    hold-time 9
    keepalive-interval 3
    negotiated-hold-time 9
    negotiated-keepalive-interval 3
```
<!-- /only -->
<!-- only: frr -->
```on:leaf1
clear bgp *
```

```on:leaf2
configure terminal
router bgp 65102
 neighbor spines timers 3 9
end
clear bgp *
```

Wait a few seconds for the sessions to come back, then verify the negotiated timers on `leaf1` and on `spine1` (the side you did **not** change):

```on:leaf1
show bgp neighbors 10.0.1.1
```

```text
  BGP state = Established, up for 00:00:15
  Hold time is 9 seconds, keepalive interval is 3 seconds
  Configured hold time is 9 seconds, keepalive interval is 3 seconds
```

```on:spine1
show bgp neighbors 10.0.1.0
```

```text
  Hold time is 9 seconds, keepalive interval is 3 seconds
  Configured hold time is 180 seconds, keepalive interval is 60 seconds
```

`spine1` still proposes `180 s`, but it accepted `leaf1`'s smaller `9 s`.
<!-- /only -->

### What happened

<!-- only: srl -->
Committing the tighter timers made SR Linux renegotiate both sessions with `Hold Time = 9` in the `OPEN` message. So both spines adopted `negotiated-hold-time 9` and `negotiated-keepalive-interval 3` (RFC 4271 §4.2).
<!-- /only -->
<!-- only: frr -->
Setting `timers 3 9` changed only what `leaf1` and `leaf2` would propose. After `clear bgp *`, both sessions restarted with `Hold Time = 9` in the `OPEN` message. So both spines adopted a `9 s` hold time and `3 s` keepalives (RFC 4271 §4.2).
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: timer changes on live sessions</summary>
<!-- /only -->
<!-- only: frr -->
```quiz
question: "You set 3 s / 9 s on the leaves only. What hold time does spine1 use on its session with leaf1?"
choices:
  - text: "9 s, because both peers adopt the smaller of the two proposed hold times"
    correct: true
    why: "Hold time is negotiated in OPEN; the lower proposal wins on both ends, so the leaf's setting tightens the spine too."
  - text: "180 s, because spine1's own config still says 180"
    why: "spine1 proposes 180 but must accept the smaller value its peer offers."
  - text: "It refuses the session until both sides match"
    why: "A hold-time difference is never an error; it's simply negotiated down."
```
<!-- /only -->

<!-- only: srl -->
RFC 4271 §4.2 negotiates hold time only inside `OPEN` messages. On SR Linux, editing `timers` on an active peer group automatically resets and renegotiates the session. The new hold time takes effect without a manual clear. On some other platforms, timer changes only take effect after the next session reset.

The convenience has a cost. Task 1 changes the peer group, so one commit resets the sessions to both spines together, and the leaf loses its routes until they return. On a live fabric you would set the timers per neighbor instead ([SR Linux 25.10.1 BGP data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang)), one spine at a time, so ECMP carries traffic on the other.

</details>

```quiz
question: "You set 3 s / 9 s on the leaves only. What hold time does spine1 use on its session with leaf1?"
choices:
  - text: "9 s, because both peers adopt the smaller of the two proposed hold times"
    correct: true
    why: "Hold time is negotiated in OPEN; the lower proposal wins on both ends, so the leaf's setting tightens the spine too."
  - text: "90 s, because spine1's own config still says 90"
    why: "spine1 proposes 90 but must accept the smaller value its peer offers."
  - text: "It refuses the session until both sides match"
    why: "A hold-time difference is never an error; it's simply negotiated down."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "You enter `timers 3 9` on leaf1's spines peer group but don't clear the sessions. What hold time do the running sessions use?"
choices:
  - text: "Still the old 180 s; the new value is only offered in the next OPEN"
    correct: true
    why: "Hold time is negotiated only in OPEN, and FRR leaves an established session alone until it restarts."
  - text: "9 s at once; FRR renegotiates live"
    why: "There's no in-session renegotiation in BGP; FRR waits for a reset (SR Linux resets for you)."
  - text: "The session drops immediately"
    why: "FRR doesn't reset it on its own; you choose when with `clear bgp`."
```
<!-- /only -->

## Part 2 — When a spine fails

<!-- only: srl -->
**Predict.** You pull the `leaf1–spine1` cable while **Steady ping h1 → h2 (20 s)** runs. How many pings do you expect to lose? And `leaf1` knows at once, but how does `leaf2` learn to stop sending `h1`'s replies through `spine1`?
<!-- /only -->
<!-- only: frr -->
**Predict.** You pull the `leaf1–spine1` cable while **Steady ping h1 → h2 (20 s)** runs. How many pings do you expect to lose? Then `spine1` goes silent while its link stays up. How long until `leaf1` gives up on it, and what will `leaf1` send `spine1` when it does?
<!-- /only -->

<!-- only: srl -->
**Failover drill (optional).** Start **Steady ping h1 → h2 (20 s)** in **Tests**. Right-click `leaf1–spine1` and choose **Take link down (pull the cable)**, or run `labctl link dc-leaf-spine-underlay leaf1:e1-1 down`. Watch traffic shift to `spine2` in **Flows**. Then **Bring link up** before checking your work.
<!-- /only -->
<!-- only: frr -->
**Failover drill: a hard failure.** Start **Steady ping h1 → h2 (20 s)** in **Tests**. Right-click `leaf1–spine1` and choose **Take link down (pull the cable)**, or run `labctl link dc-leaf-spine-underlay-fast-failover-frr leaf1:eth1 down`. Watch traffic shift to `spine2` in **Flows**, and look at `leaf1`:
<!-- /only -->

<!-- only: srl -->
The `spine1` session takes a little while to return after the link comes back (about 30 seconds in our run). The checks pass once `show network-instance default protocols bgp neighbor` shows it `established` again.
<!-- /only -->
<!-- only: frr -->
```on:leaf1
show ip route 192.168.2.0/24
show bgp summary
```

```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  Last update 00:00:02 ago
    10.0.1.1, via eth1 inactive, weight 1
  * 10.0.2.1, via eth2, weight 1

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65001        26        19        0    0    0 00:00:02       Active        0 N/A
10.0.2.1        4      65002        27        20       23    0    0 00:00:25            3        2 N/A
```

Two seconds after the cable went, the `eth1` next hop is `inactive` and the session is already `Active` (trying to reconnect). Fast external failover reacted to the interface going down, without waiting for any timer. The ping finishes with `0% packet loss`. **Bring link up** again before you go on.

**Failover drill: a soft failure.** Now make `spine1` go silent while the link stays up. In `spine1`'s Linux shell, drop every packet it sends out of `eth1` (toward `leaf1`):

```bash on:spine1
tc qdisc add dev eth1 clsact
tc filter add dev eth1 egress protocol ip flower action drop
```

Wait about ten seconds, then look at the session on `leaf1`:

```on:leaf1
show bgp neighbors 10.0.1.1
```

```text
  BGP state = Connect
  Last reset 00:00:10,  Notification sent (Hold Timer Expired)
```

`leaf1` heard no `KEEPALIVE` for 9 seconds, declared `spine1` dead, and sent it a `NOTIFICATION`. The filter drops only what `spine1` sends, so `spine1` gets it and closes its side too. With the default timers this would have taken three minutes. Remove the filter, and the session comes back within seconds:

```bash on:spine1
tc qdisc del dev eth1 clsact
```
<!-- /only -->

### What happened

<!-- only: srl -->
When `leaf1–spine1` drops, `leaf1` removes `10.0.1.1` from its ECMP next-hop group immediately and keeps forwarding over `10.0.2.1` (`spine2`). You can replay the withdrawal in **Flows → History**.
<!-- /only -->
<!-- only: frr -->
When `leaf1–spine1` drops, `leaf1` removes `10.0.1.1` from its ECMP next-hop group immediately and keeps forwarding over `10.0.2.1` (`spine2`). When `spine1` silently stops sending, the hold timer is what notices, now within 9 seconds. You can replay the withdrawal in **Flows → History**.
<!-- /only -->

Failover is also a two-sided event across the fabric. When `leaf1–spine1` fails, `leaf1` immediately removes `10.0.1.1` from its own ECMP group. Meanwhile `spine1` detects the dead peering and sends BGP `UPDATE` withdrawals for `192.168.1.0/24` and `10.255.0.11/32` down to `leaf2`. So `leaf2` stops hashing return traffic toward `spine1` and shifts all return flows onto `spine2`.

The two halves don't run at the same speed. leaf1 acts on a local event, its own port going down. leaf2's ports are all fine, so it must wait for spine1 to notice, decide and send a message.

leaf1 also has less to do than you might think. All the routes that used spine1 share one ECMP group. Where the forwarding table stores next hops apart from the prefixes, a single change to that group repairs every prefix at once ([RFC 7938 §7.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.4)). What failover can't restore is bandwidth: with two spines, half of leaf1's uplink capacity is gone until the link returns.

<!-- only: srl -->
```show
title: A cable pull is fixed on both sides of the fabric
text: Simulated. The leaf1–spine1 cable is pulled while h1 and h2 exchange traffic.
tables:
  "leaf1: ECMP next hops, 192.168.2.0/24":
    columns: [next hop, via]
    rows:
      - [10.0.1.1, spine1]
      - [10.0.2.1, spine2]
  "leaf2: ECMP next hops, 192.168.1.0/24":
    columns: [next hop, via]
    rows:
      - [10.0.3.1, spine1]
      - [10.0.4.1, spine2]
simulate:
  - caption: The cable is pulled. leaf1's e1-1 loses carrier at once, so fast external fallover drops the session to spine1 and leaf1 removes 10.0.1.1 from its ECMP group.
    links: {leaf1:e1-1: down}
    tables: {"leaf1: ECMP next hops, 192.168.2.0/24": {del: [10.0.1.1]}}
  - caption: spine1 also lost the session, so it withdraws leaf1's prefixes from leaf2.
    send: [{from: spine1, to: leaf2, label: "WITHDRAW 192.168.1.0/24", color: "#c92a2a"}]
    tables: {"leaf2: ECMP next hops, 192.168.1.0/24": {del: [10.0.3.1]}}
  - caption: Both directions now use spine2. Requests and replies flow again after a brief loss.
    send:
      - {path: [h1, leaf1, spine2, leaf2, h2], label: "echo request", color: "#e8590c"}
      - {path: [h2, leaf2, spine2, leaf1, h1], label: "echo reply", color: "#c2255c", at: 1.2}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A cable pull is fixed on both sides of the fabric
text: Simulated. The leaf1–spine1 cable is pulled while h1 and h2 exchange traffic.
tables:
  "leaf1: ECMP next hops, 192.168.2.0/24":
    columns: [next hop, via]
    rows:
      - [10.0.1.1, spine1]
      - [10.0.2.1, spine2]
  "leaf2: ECMP next hops, 192.168.1.0/24":
    columns: [next hop, via]
    rows:
      - [10.0.3.1, spine1]
      - [10.0.4.1, spine2]
simulate:
  - caption: The cable is pulled. leaf1's eth1 loses carrier at once, so fast external failover drops the session to spine1 and leaf1 removes 10.0.1.1 from its ECMP group.
    links: {leaf1:eth1: down}
    tables: {"leaf1: ECMP next hops, 192.168.2.0/24": {del: [10.0.1.1]}}
  - caption: spine1 also lost the session, so it withdraws leaf1's prefixes from leaf2.
    send: [{from: spine1, to: leaf2, label: "WITHDRAW 192.168.1.0/24", color: "#c92a2a"}]
    tables: {"leaf2: ECMP next hops, 192.168.1.0/24": {del: [10.0.3.1]}}
  - caption: Both directions now use spine2. Requests and replies flow again after a brief loss.
    send:
      - {path: [h1, leaf1, spine2, leaf2, h2], label: "echo request", color: "#e8590c"}
      - {path: [h2, leaf2, spine2, leaf1, h1], label: "echo reply", color: "#c2255c", at: 1.2}
```

<details class="deeper"><summary>Going deeper: timer changes on live sessions</summary>

RFC 4271 §4.2 negotiates hold time only inside `OPEN` messages. Platforms differ in what they do when you edit the timers of an established session. FRR stores the new values and leaves the session alone until the next reset, so you choose when to take the brief hit (a hard `clear bgp`). Nokia SR Linux resets and renegotiates the session for you as soon as you commit. Either way the session restarts, so plan timer changes one spine at a time.

FRR also lets a router refuse peers that offer too small a hold time (`bgp minimum-holdtime`). It can set the timers for every neighbor at once (`timers bgp 3 9` under `router bgp`). A per-neighbor or per-peer-group `timers` line overrides the router-wide one.

</details>
<!-- /only -->

```quiz
question: "During the drill, Steady ping h1 → h2 runs and you pull the leaf1–spine1 cable. What happens to the ping?"
choices:
  - text: "At most a packet or two is lost, then it carries on via spine2"
    correct: true
    why: "Loss of carrier drops the session at once; leaf1 and (via spine1's withdrawal) leaf2 both move to spine2."
  - text: "It stops for 9 s until the new hold timer expires"
    why: "The hold timer matters for soft failures; a pulled cable is noticed immediately by the interface."
  - text: "It stops permanently until the cable is replugged"
    why: "spine2 is a complete second path, and both leaves fail over to it."
```

## Summary

<!-- only: srl -->
- A pulled cable takes the interface down. Fast external fallover then ends the eBGP session at once, and the leaf sends everything through the other spine.
- A silent failure leaves the interface up. Only the hold timer notices it, after 90 seconds with SR Linux's defaults.
- Both peers use the smaller of the two proposed hold times, so timers set on the leaves tighten the spines too.
<!-- /only -->
<!-- only: frr -->
- A pulled cable takes the interface down. Fast external failover then ends the eBGP session at once, and the leaf sends everything through the other spine.
- A silent failure leaves the interface up. Only the hold timer notices it, after 180 seconds with FRR's traditional defaults.
- Both peers use the smaller of the two proposed hold times, so timers set on the leaves tighten the spines too. On FRR a new value waits until the session restarts.
<!-- /only -->
- Setting BGP's timers much lower than 3 and 9 seconds risks false session flaps when the processor is briefly busy. BFD detects a dead path in milliseconds instead, at the price of one more protocol to run and size.
- Failover has two halves. The leaf on the broken link acts on its own port going down, while the far leaf must wait for the spine's withdrawal.
- One change to the shared ECMP group can repair every prefix at once. The lost uplink bandwidth stays lost until the link returns.
<!-- only: srl -->
- You lowered the timers on both leaves to 3 and 9 seconds. SR Linux reset and renegotiated the sessions by itself, and a silent failure now costs at most about 9 seconds instead of 90.
<!-- /only -->
<!-- only: frr -->
- You lowered the timers on both leaves to 3 and 9 seconds and cleared the sessions. When spine1 then went silent with its link up, leaf1 gave up on it after 9 seconds instead of three minutes.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hard failure | A failure that takes the interface down, so the switch notices at once | Hard failures vs soft failures |
| Soft failure | A failure that leaves the interface up, so only a missing heartbeat reveals it | Hard failures vs soft failures |
<!-- only: srl -->
| Fast external fallover | Ending an eBGP session as soon as its interface goes down | Hard failures vs soft failures |
<!-- /only -->
<!-- only: frr -->
| Fast external failover | Ending an eBGP session as soon as its interface goes down; on by default in FRR | Hard failures vs soft failures |
<!-- /only -->
| Hold time | How long a router waits without hearing from its peer; both sides use the smaller proposal | BGP hold-time negotiation and BFD |
| Keepalive | The 19-byte heartbeat, sent at one-third of the negotiated hold time or more often | BGP hold-time negotiation and BFD |
| Bidirectional Forwarding Detection (BFD) | Tiny hellos at millisecond intervals that tell BGP when the path to a neighbor fails | BGP hold-time negotiation and BFD |
| Detection multiplier | How many BFD packets in a row may go missing before the path is declared dead | BGP hold-time negotiation and BFD |
| Send Hold Timer | A timer that ends a session when nothing could be sent for too long | BGP hold-time negotiation and BFD |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check dc-leaf-spine-underlay-fast-failover
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check dc-leaf-spine-underlay-fast-failover-frr
```
<!-- /only -->

## Security lens

- Aggressive BGP hold timers make control-plane processor exhaustion attacks easier. If an attacker floods the control plane with packets and delays `KEEPALIVE` processing for 9 seconds, every fabric session flaps at once.
<!-- only: srl -->
- A rogue peer offering `Hold Time = 0` disables keepalives altogether, because the smaller value wins. BGP lets a router refuse such an offer ([RFC 4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2)). If it is accepted, BGP has no keepalive timeout left to notice a silent peer on that session.
- Notice it: `show network-instance default protocols bgp neighbor` shows rising session flap counts or a `negotiated-hold-time` of `0`.
- Stop it: protect the control plane with Control Plane Policing (CoPP) so BGP `KEEPALIVE` packets are prioritized. SR Linux 25.10 has no `minimum-hold-time` setting to enforce a floor ([BGP data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang)), so alert on the negotiated value instead, and leave sub-second detection to hardware-accelerated BFD.
<!-- /only -->
<!-- only: frr -->
- A rogue peer offering `Hold Time = 0` disables keepalives altogether, unless a minimum-hold-time setting rejects it. BGP then has no keepalive timeout left to notice a silent peer on that session.
- Notice it: `show bgp neighbors` shows a rising `Connections established ...; dropped ...` count, `Hold Timer Expired` resets, or a hold time of `0`.
- Stop it: protect the control plane with Control Plane Policing (CoPP) so BGP `KEEPALIVE` packets are prioritized. Enforce a minimum hold time (`bgp minimum-holdtime`), and offload sub-second liveness detection to hardware-accelerated BFD.
<!-- /only -->

## Further consideration

1. Suppose `spine1–leaf2` fails while `leaf1–spine1` stays up. Trace what happens to packets `leaf1` hashes onto `spine1` during the milliseconds before `spine1`'s BGP withdrawal reaches `leaf1`. How does a leaf-spine fabric minimize that blackhole window?
2. Why do large data centers prefer pairing standard BGP timers (such as 3 s / 9 s) with BFD rather than setting BGP's own hold time to 1 second?
<!-- only: srl -->
3. The drill pulls a cable, a hard failure. Suppose instead `spine1`'s forwarding chip hung while its ports stayed up. With `3 s / 9 s` timers, how long could flows hashed to `spine1` be lost, and what would BFD change?
<!-- /only -->
<!-- only: frr -->
3. In the soft-failure drill, `spine1` learned of the failure only because `leaf1`'s `NOTIFICATION` still reached it. What would `spine1` have done if the filter had dropped traffic in both directions, and how long would that have taken?
<!-- /only -->

## Reference

- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html), A Border Gateway Protocol 4 (BGP-4): [§4.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.1) message header format; [§4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2) OPEN hold-time negotiation and KEEPALIVE interval
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html), Bidirectional Forwarding Detection (BFD): [§4, §6](https://www.rfc-editor.org/rfc/rfc5880.html#section-4) packet format, state machine and timers; [§6.8.3](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.8.3) the slow start before a session is Up
- [RFC 5881](https://www.rfc-editor.org/rfc/rfc5881.html), BFD for single-hop IPv4 and IPv6: [§4](https://www.rfc-editor.org/rfc/rfc5881.html#section-4) UDP port 3784, [§5](https://www.rfc-editor.org/rfc/rfc5881.html#section-5) TTL 255
- [RFC 5882](https://www.rfc-editor.org/rfc/rfc5882.html): generic application of BFD, including interaction with graceful restart
- [RFC 5883](https://www.rfc-editor.org/rfc/rfc5883.html): BFD for Multihop Paths
- [IEEE 802.3-2022, clause 46](https://standards.ieee.org/ieee/802.3/10422/): 10 Gb/s Reconciliation Sublayer, link fault signaling (Local and Remote Fault); the standard is behind a paywall
<!-- only: srl -->
- [Nokia SR Linux 25.10, Routing Protocols Guide, "BGP"](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html): where the `timers` of a neighbor are configured
<!-- /only -->
<!-- only: frr -->
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): neighbor `timers`, `clear bgp`, and fast external failover
<!-- /only -->
- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.1), Use of BGP for Routing in Large-Scale Data Centers: §7.1 link-down triggers, keepalives and BFD for fault detection; [§7.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.4) one ECMP group change repairs many prefixes
- [RFC 4271 §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4): keepalive size and rate; [§6.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.5): NOTIFICATION when the hold timer expires; [Appendix B](https://www.rfc-editor.org/rfc/rfc4271.html#appendix-B): why the hold time became a per-connection value
- [RFC 1105](https://www.rfc-editor.org/rfc/rfc1105.html), A Border Gateway Protocol (June 1989): §3.1 the hold time in every message header (historic)
- [RFC 9687](https://www.rfc-editor.org/rfc/rfc9687.html#section-3), Border Gateway Protocol 4 (BGP-4) Send Hold Timer: §3 the blocked session it solves; [§6](https://www.rfc-editor.org/rfc/rfc9687.html#section-6) suggested value
- [RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1), [§2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2): BFD's goals and where it runs; [§6.2](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.2) the state machine; [§7](https://www.rfc-editor.org/rfc/rfc5880.html#section-7) processor load; [RFC 5882 §4.3](https://www.rfc-editor.org/rfc/rfc5882.html#section-4.3) graceful restart
<!-- only: srl -->
- [SR Linux 25.10.1 BGP data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang), Nokia on GitHub: fast-failover default, per-neighbor timers, and no minimum hold time setting
- [SR Linux 25.10.1 BFD data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/bfd/srl_nokia-bfd.yang), Nokia on GitHub: default intervals and multiplier, and the minimum on virtual instances
- [FRR 10.4 BFD documentation](https://docs.frrouting.org/en/stable-10.4/bfd.html): the bfdd daemon and its optional separate BFD data plane
<!-- /only -->
<!-- only: frr -->
- [FRR 10.4 BGP documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html): fast external failover is the default and isn't shown in the running configuration
- [FRR 10.4 BFD documentation](https://docs.frrouting.org/en/stable-10.4/bfd.html): default intervals and detection multiplier
- [FRR 10.4 basic setup](https://docs.frrouting.org/en/stable-10.4/basic.html): the traditional and datacenter profiles
- FRR 10.4.1 source, read and not run: [bgp_vty.h](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_vty.h), timer defaults per profile; [bgp_packet.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_packet.c), the output queue check
<!-- /only -->
