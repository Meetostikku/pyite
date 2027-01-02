# PIM sparse mode, RPF and source-specific multicast

## Introduction

**What this lesson covers.** The Internet Group Management Protocol (IGMP) and Multicast Listener Discovery (MLD) only tell a
router that a host on its directly attached Local Area Network (LAN) wants a group. Moving packets
across a multi-hop network of routers is the job of **Protocol Independent Multicast — Sparse Mode
(PIM-SM)** (Request for Comments (RFC) 7761).

This lesson explains four things:

- why multicast routing cannot use ordinary destination lookups;
- how Reverse Path Forwarding (RPF) breaks loops;
- how PIM-SM builds shared and shortest-path trees through a Rendezvous Point (RP), the router where
  receivers and sources are introduced to each other;
- how Source-Specific Multicast (SSM) strips away the RP when receivers already know their source.

**The story so far.** The module's first lesson, `mcast-primer`, tells multicast's own story, from
the host group of 1985 to the MBone of 1992, and `mcast-reading-group-membership` covers how hosts
join. This lesson tells the story of multicast routing: the protocols that came before PIM, how
sparse mode became a standard, and where source-specific multicast came from.

**The first multicast routing protocols.** Ten years after Dalal and Metcalfe's 1978 paper on reverse path forwarding (see the fold under "Why multicast needs reverse path forwarding") the Internet had a draft standard for multicast on hosts, but no way to route it
between networks. The Distance Vector Multicast Routing Protocol (DVMRP), the first protocol
designed for the job ([RFC 5110 §2.1.4](https://www.rfc-editor.org/rfc/rfc5110.html#section-2.1.4)),
filled the gap in November 1988. D. Waitzman and C. Partridge of BBN and S. Deering of Stanford
University wrote it. They built it from the Routing Information Protocol (RIP), because an
implementation was at hand and distance-vector algorithms are simple. It sent each source's packets
down its reverse-path tree towards every network, trimming off only leaf networks with no members
([RFC 1075 §2 and §5](https://www.rfc-editor.org/rfc/rfc1075.html#section-2)).

DVMRP carried its own routing protocol. A router that handled unicast too had to run two separate
routing processes. Multicast Open Shortest Path First made the opposite choice and lived inside one
unicast protocol, OSPF, so it could not stretch between domains ([RFC 5110
§2.1.5](https://www.rfc-editor.org/rfc/rfc5110.html#section-2.1.5)). PIM's independence avoids both:
use whatever unicast routing is there, and tie yourself to none of it.

**Sparse mode and its specification.** In 1994, Deering, Deborah Estrin, Dino Farinacci, Van Jacobson, Ching-Gung Liu and Liming Wei named
the mismatch: the existing schemes were meant for regions where a group is widely represented or
bandwidth is plentiful. They proposed Protocol Independent Multicast for groups spread thinly across
a wide area ([Deering et al., 1994](https://doi.org/10.1145/190809.190326)). The shared tree came from
CBT, which A. Ballardie described in RFC 2201.

The specification took a while to settle. RFC 2117 (June 1997), "designed to support sparse groups",
and its revision RFC 2362 (June 1998) were both Experimental. RFC 4601 (August 2006) corrected their
deficiencies and put PIM sparse mode on the standards track ([RFC 4601
§1](https://www.rfc-editor.org/rfc/rfc4601.html#section-1)). RFC 7761 (March 2016) made it an
Internet Standard. It keeps the same protocol, and drops optional features that had too little
deployment experience ([RFC 7761 §1](https://www.rfc-editor.org/rfc/rfc7761.html#section-1)).

**Source-specific multicast.** By the late 1990s the open model was showing strain. In 1999 Hugh Holbrook and David Cheriton of
Stanford University wrote that the existing model lacked a basis for charging, lacked access control and was hard to scale. They named Internet television, distance
learning and file distribution as applications it strains. Their answer, EXPlicitly REquested Single-Source (EXPRESS) multicast, replaced
the open group with a *channel*: exactly one named source, and any number of subscribers ([Holbrook
and Cheriton, 1999](https://doi.org/10.1145/316194.316207)). SSM is derived from that work ([RFC
3569 §2](https://www.rfc-editor.org/rfc/rfc3569.html#section-2)), and Holbrook went on to write its
standard, RFC 4607, with Brad Cain (August 2006).

**Where this lesson fits.** This is the fourth lesson of the IP multicast module, after the lab
`mcast-igmp-mld`. The labs `mcast-pim-sm` and `mcast-pim-ssm` show its two modes live, and
`mcast-reading-rp-redundancy` makes the rendezvous point redundant.

## Before you start

This lesson assumes:

- Group addresses, and how hosts join a group with IGMP or MLD (the group membership reading). IGMP
  version 3 and MLD version 2 are the versions in which a host can name the source it wants.
- How a router uses its unicast routing table to find the interface and next hop for an address, and
  that a routing protocol such as Open Shortest Path First (OSPF) fills that table.

Two notations appear throughout. (S,G) is one source S sending to one group G, and (\*,G) is any
source sending to G.

## Why multicast needs reverse path forwarding

A unicast router looks up a packet's *destination* address and forwards one copy out of one interface.
A multicast router cannot do that. The destination is a group address, shared by receivers scattered
across the topology. And a single incoming packet may be replicated out of several outgoing interfaces
at once.

In any network with redundant links (a ring or triangle), replication without a loop check gets out
of hand. In a triangle, two copies of each packet set off in opposite directions, and every router
they pass hands its receivers another duplicate. In a mesh with more links, each pass makes still
more copies. The hop limit in the packet header ends each copy sooner or later ([RFC 1812
§5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1)), but until then the duplicates
compete with real traffic for every link.

Unicast routing avoids loops because every router agrees on the shortest path *toward the
destination*. Multicast avoids loops by agreeing on the shortest path **back toward the source**.

That rule is the **RPF check** (RFC 7761 §4.2):

1. Look up the packet's **source Internet Protocol (IP) address** (or the RP's address, on a shared
   tree) in the unicast Routing Information Base (RIB). If a dedicated Multicast Routing Information
   Base (MRIB) is configured, use that instead.
2. Identify the outgoing interface that unicast routing would use to reach that address. This is the
   **RPF interface**, and the next-hop router on it is the **RPF neighbor**.
3. **Data plane:** Accept a multicast packet *only* if it arrived on the RPF interface. If it arrived on
   any other interface, silently drop it.
4. **Control plane:** Send PIM Join and Prune messages (they add and remove branches of the tree)
   *only* out of the RPF interface, toward the RPF neighbor.

What this buys is loop freedom without any negotiation. Each router decides alone, from a table it
already has, and a packet can enter it from only one direction. What it costs is a dependency: the
tree follows the receiver's route *to* the source, not the source's route to the receiver. Where
unicast routing uses different paths each way, multicast and unicast between the same two hosts take
different links, which surprises people who troubleshoot one by testing the other.

The separate MRIB exists for networks that want the two to differ on purpose. Multiprotocol BGP
(Border Gateway Protocol), for example, can carry a multicast topology that isn't the same as the
unicast one, with its own routing policy ([RFC 3569
§3](https://www.rfc-editor.org/rfc/rfc3569.html#section-3)).

"Silently" has one exception. Suppose the packet that fails the check came in on an interface this
router itself sends the stream *out* of. Then some other router is forwarding the same stream onto
that network. The router answers with an Assert message, covered below ([RFC 7761
§4.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.2)).

```mermaid
flowchart TD
  P["Multicast packet from source S arrives on interface X"] --> L["Look up S in unicast RIB:<br/>best path uses interface Y"]
  L --> C{"Does X == Y?"}
  C -->|Yes| F["RPF pass:<br/>replicate to every outgoing interface"]
  C -->|No| D["RPF fail:<br/>drop packet silently"]
```

This is why PIM is called **protocol independent**: it runs no link-state database and no shortest-path
algorithm of its own. Whether your unicast routes come from Open Shortest Path First (OSPF),
Intermediate System to Intermediate System (IS-IS), Border Gateway Protocol (BGP), or static routes,
PIM borrows them. The catch is equally sharp. Say the unicast best path to a source points out of an
interface that does **not** run PIM. Then the RPF neighbor lookup fails, and PIM cannot build a tree
along that path, even though unicast pings work fine.

```show
title: The RPF check breaks a loop
text: Step through one packet from S on a triangle of routers.
simplifies: r3's unicast best path to 192.168.1.0/24 is the direct link to r1; every router forwards out of all PIM interfaces.
stage:
  nodes:
    src: {at: [40, 130], label: S 192.168.1.10, kind: host}
    r1: {at: [240, 130]}
    r2: {at: [440, 30]}
    r3: {at: [440, 230]}
    rcv: {at: [640, 230], kind: host}
  links: [src-r1, r1-r2, r1-r3, r2-r3, r3-rcv]
tables:
  "r3: RPF for 192.168.1.10":
    columns: [field, value]
    rows:
      - [unicast best path, via r1]
      - [RPF interface, "r3:r1"]
simulate:
  - caption: S sends one packet to 239.1.1.1. r1's RPF interface toward S is the link to S, so the check passes and r1 replicates to r2 and r3.
    send:
      - {path: [src, r1], label: "S → 239.1.1.1", color: "#e8590c", pdu: {proto: IPv4 UDP, Source: 192.168.1.10, Destination: 239.1.1.1}}
      - {path: [r1, r2], label: copy, color: "#e8590c", at: 1}
      - {path: [r1, r3], label: copy, color: "#e8590c", at: 1}
  - caption: The copy reaching r3 on ingress interface r3:r1 matches its RPF interface. r3 accepts it and sends it on to the receiver.
    send:
      - {path: [r3, rcv], label: accepted, color: "#2b8a3e"}
    ports: {r3:r1: {text: RPF pass, tone: ok}}
  - caption: r2 also replicates its copy toward r3. It arrives on ingress interface r3:r2, which is not the RPF interface, so r3 drops it. Without this check the copy would keep circling the triangle until its hop limit ran out.
    send:
      - {path: [r2, r3], label: copy, color: "#c92a2a", drop: RPF fail}
    ports: {r3:r2: {text: RPF fail, tone: bad}}
```

```quiz
question: "Which address does a router look up for the RPF check on a source-tree packet?"
choices:
  - text: "The packet's source address, to find the interface that leads back toward the source"
    correct: true
    why: "Multicast avoids loops by agreeing on the shortest path back toward the source, borrowed from the unicast RIB."
  - text: "The group address, in the multicast routing table"
    why: "The group says who wants it, not which way is back; RPF uses the unicast route to the source (or the RP on a shared tree)."
  - text: "The destination MAC address"
    why: "RPF is an IP-layer check on the source address."
```

```quiz
question: "Why is PIM called protocol independent?"
choices:
  - text: "It runs no routing protocol of its own and borrows the unicast routes, from OSPF, IS-IS, BGP or static"
    correct: true
    why: "That is also its catch: if the best unicast path uses an interface without PIM, the RPF neighbor lookup fails."
  - text: "It works over IPv4 and IPv6 alike"
    why: "True, but the name refers to its independence from any one unicast routing protocol."
  - text: "It can carry any transport protocol"
    why: "The name is about routing, not the payload."
```

<details class="deeper"><summary>Going deeper: reverse path forwarding, 1978</summary>

The RPF rule is older than IP multicast. In December 1978, Yogen Dalal and Robert Metcalfe described
**reverse path forwarding** as a way to deliver a broadcast to every node of a packet-switched
network. They compared it with five other methods, among them sending a separately addressed packet
to each node and forwarding along a single spanning tree. They called theirs *practical* because it
was not *optimal*: it was not optimal by the paper's own metrics, but it reused the routing
procedures and data structures a network already had, so it could be added with less complexity than the known alternatives
([Dalal and Metcalfe, 1978](https://doi.org/10.1145/359657.359665)).

</details>

### From flooding to asking first

RPF tells a router which packets to accept. It doesn't say which branches should get a copy. There
are two answers, and PIM has a mode for each. (The Introduction tells where the protocols
came from.)

#### Flood and prune, and why it was abandoned

The first answer is to send first and trim afterwards. RFC 2117 calls protocols of this kind
"broadcast and prune" ([RFC 2117
§2.7](https://www.rfc-editor.org/rfc/rfc2117.html#section-2.7)). PIM's own is
**dense mode** (RFC 3973). It assumes that when a source starts sending, everyone downstream
wants the packets. So it floods them everywhere, using RPF to stop loops, and routers with no
members send a prune back. A prune has a limited lifetime. When it expires, the flood comes down
that branch again, unless a refresh message sent out from the source's router keeps the prune alive
([RFC 3973 §3](https://www.rfc-editor.org/rfc/rfc3973.html#section-3)).

That is a reasonable bet on a small network where nearly every LAN has a listener. There is no
meeting point to set up, and the first packet reaches everybody. Across a wide area with a few
receivers scattered among thousands of sites, it is a bad one. Most of the traffic goes into links
that lead nowhere, and even a router with no receivers must remember what it pruned. It became apparent
that most networks have no receivers for most groups, and flooding was gradually given up to save
the bandwidth and the state ([RFC 5110
§2.1.2](https://www.rfc-editor.org/rfc/rfc5110.html#section-2.1.2)).

#### Sparse mode: ask first

PIM was proposed in 1994 for groups spread thinly across a wide area. **Sparse mode turns
delivery round: nothing flows down a branch until a router with receivers sends an explicit Join,
towards a Rendezvous Point.** RPF survived the change: it now decides which way a Join goes.

The shared tree in the middle came from another design, Core Based Trees (CBT) ([RFC 5110
§2.1.7](https://www.rfc-editor.org/rfc/rfc5110.html#section-2.1.7)). Its argument was state: the
entries each router has to keep. With one tree per source, routers hold an entry for every source of every group. With one tree per group,
the number of sources drops out ([RFC 2201
§3.3](https://www.rfc-editor.org/rfc/rfc2201.html#section-3.3)). CBT stayed with shared trees and
accepted the longer paths. PIM starts on a shared tree and may then move to a tree per source, so it
can choose between little state and short paths, at the price of a more complicated protocol.

The explicit join has a price too. Somebody must run the Rendezvous Point, every router must agree
on where it is, and the first packets of a new source take a detour through it. Most of the rest of
this lesson is about paying that price: registers, the switch to the shortest path, and finally a
version of multicast that needs no Rendezvous Point at all.

```show
title: Flood and prune against explicit join
text: Step through one source and one receiver, first with a dense-mode protocol, then with PIM sparse mode.
simplifies: Four branches stand for thousands of wide-area sites; prune timers and the RP's register step are left out.
stage:
  nodes:
    src: {at: [40, 130], label: source, kind: host}
    r1: {at: [220, 130]}
    rp: {at: [400, 130], label: "r2 (RP)"}
    b1: {at: [600, 20]}
    b2: {at: [600, 100]}
    b3: {at: [600, 180]}
    b4: {at: [600, 260]}
    rcv: {at: [780, 260], label: receiver, kind: host}
  links: [src-r1, r1-rp, rp-b1, rp-b2, rp-b3, rp-b4, b4-rcv]
simulate:
  - caption: RPF (Dalal and Metcalfe, 1978). Each router accepts the source's packets only from the direction of the source, using its ordinary routing table, so a flood can't loop.
    send:
      - {path: [src, r1, rp], label: data, color: "#e8590c"}
  - caption: Dense mode (RFC 1075, 1988). The packets go down every branch first, whether anyone listens there or not.
    send:
      - {path: [rp, b1], label: data, color: "#e8590c"}
      - {path: [rp, b2], label: data, color: "#e8590c"}
      - {path: [rp, b3], label: data, color: "#e8590c"}
      - {path: [rp, b4, rcv], label: data, color: "#2b8a3e"}
  - caption: Three of the four branches have no members and are trimmed off. With few receivers spread over a wide area, most of the effort goes into links that lead nowhere.
    ports: {rp:b1: {text: no members, tone: bad}, rp:b2: {text: no members, tone: bad}, rp:b3: {text: no members, tone: bad}}
  - caption: PIM sparse mode (1994 paper, RFC 2117 in 1997). b4, which has a receiver, sends a Join towards the RP, out of its RPF interface. Only that branch is grafted on.
    send:
      - {path: [b4, rp], label: "Join", color: "#7048e8"}
  - caption: Data now flows only down the branch that asked for it. The other branches never see a packet, and that explicit-join tree is what the rest of this lesson builds.
    send:
      - {path: [src, r1, rp, b4, rcv], label: data, color: "#2b8a3e"}
    ports: {rp:b1: {text: nothing sent, tone: muted}, rp:b2: {text: nothing sent, tone: muted}, rp:b3: {text: nothing sent, tone: muted}}
```

## PIMv2 on the wire: header, messages and roles

PIM version 2 runs directly over IP using **protocol number 103** (no Transmission
Control Protocol (TCP) or User Datagram Protocol (UDP) header). Link-local control messages are sent to
the `ALL-PIM-ROUTERS` multicast address: `224.0.0.13` in IPv4 and `ff02::d` in IPv6, with Time to Live
(TTL) / Hop Limit `1`.

The hop limit of 1 is also a small protection. A compliant router never forwards these messages, so
to forge a Hello or a Join an attacker needs a foothold on the same LAN. Registers and
Register-Stops are ordinary unicast packets that cross the network, so a forged one can come from
anywhere, unless the routers restrict who they accept them from ([RFC 7761
§6.1](https://www.rfc-editor.org/rfc/rfc7761.html#section-6.1)).

```figure
type: header
title: "PIMv2 common header"
note: "Layout from RFC 7761 §4.9."
fields:
  - {name: "PIM Version", short: "Ver", bits: 4, value: 2, about: "Always 2 for PIMv2"}
  - {name: "Type", bits: 4, highlight: true, about: "Message type: 0 Hello, 1 Register, 2 Register-Stop, 3 Join/Prune, 4 Bootstrap, 5 Assert, 8 C-RP-Adv"}
  - {name: "Reserved", bits: 8, value: 0, about: "Set to 0 on transmission, ignored on receipt"}
  - {name: "Checksum", bits: 16, about: "16-bit one's complement checksum over the PIM message (first 8 bytes only for Register)"}
```

Every PIMv2 packet starts with a 4-byte common header (4-bit version `2`, 4-bit message type, 8-bit
reserved, 16-bit checksum). The types are easier to remember by the job they do. Hello and Assert
settle who is on a LAN and who speaks for it. Join/Prune builds the trees. Register and
Register-Stop introduce a new source to the Rendezvous Point. The last two spread the news of where
that point is. Types 6 and 7 are missing from the table because only dense mode uses them ([RFC 7761
§4.9](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.9)):

| Type | Message | Destination | Purpose |
|---|---|---|---|
| `0` | **Hello** | `224.0.0.13` / `ff02::d` | Discover PIM neighbors every `30 s` (Holdtime `105 s`), elect Designated Router (DR) |
| `1` | **Register** | Unicast to RP | The source's first router encapsulates native multicast packets from a local source to the RP |
| `2` | **Register-Stop** | Unicast to the source's first router | RP tells that router to stop encapsulating packets for `(S,G)` |
| `3` | **Join/Prune** | `224.0.0.13` / `ff02::d` | Build, refresh (every `60 s`, Holdtime `210 s`), or tear down `(*,G)` and `(S,G)` branches |
| `4` | **Bootstrap** | `224.0.0.13` / `ff02::d` | Flood the dynamic RP-set from the Bootstrap Router (BSR) (RFC 5059) |
| `5` | **Assert** | `224.0.0.13` / `ff02::d` | Elect one forwarder when two routers on a multi-access LAN both transmit the same stream |
| `8` | **Candidate-RP-Adv** | Unicast to BSR | Candidate RP advertises its group ranges to the BSR (RFC 5059) |

The Hello comes first for a reason. A router ignores Join/Prune and Assert messages from a neighbor
it hasn't heard a Hello from. That holds on point-to-point links too, where some older
implementations wrongly skipped Hellos ([RFC 7761
§4.3.1](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.3.1)). So an interface with no PIM
neighbor is an interface no tree can cross, whatever unicast routing says about it. The Holdtime is
3.5 times the Hello interval, so three Hellos in a row can be lost before a neighbor is dropped
([RFC 7761 §4.11](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.11)).

```show
title: PIM Hellos find neighbors
text: Step through two routers on a receiver LAN bringing PIM up.
simplifies: The Hello carries more options; the main ones are shown.
stage:
  nodes:
    core: {at: [40, 130], label: toward the RP}
    rA: {at: [240, 40], label: 10.0.5.1}
    rB: {at: [240, 220], label: 10.0.5.2}
    sw: {at: [440, 130], kind: switch}
    rcv: {at: [640, 130], kind: host}
  links: [core-rA, core-rB, rA-sw, rB-sw, sw-rcv]
simulate:
  - caption: rA sends a PIM Hello to 224.0.0.13, ALL-PIM-ROUTERS, with TTL 1. It repeats every 30 s and says how long to keep it, 105 s.
    send:
      - {path: [rA, sw, rB], label: Hello, color: "#1c7ed6", pdu: {proto: PIM Hello, Type: "0", Source: 10.0.5.1, Destination: 224.0.0.13, TTL: "1", Holdtime: 105 s, DR Priority: "1"}}
  - caption: rB sends its own. Each now lists the other as a PIM neighbor on the LAN.
    send:
      - {path: [rB, sw, rA], label: Hello, color: "#1c7ed6", pdu: {proto: PIM Hello, Type: "0", Source: 10.0.5.2, Destination: 224.0.0.13, TTL: "1", Holdtime: 105 s, DR Priority: "1"}}
    ports: {rA:sw: {text: "nbr 10.0.5.2", tone: ok}, rB:sw: {text: "nbr 10.0.5.1", tone: ok}}
```

### Router roles on a LAN: DR and Assert

Two routers on one LAN are there for redundancy, but multicast makes the spare one a problem. Hosts
don't pick a router for multicast as they pick a default gateway: every router on the LAN hears
every membership report and every packet a local source sends. If both acted on them, each source
would be registered twice and each receiver would get everything twice. Two mechanisms prevent that,
one before the fact and one after it:

- **Designated Router (DR):** Elected via PIM Hellos (highest **DR Priority**, default `1`; highest IP
  address breaks ties, RFC 7761 §4.3.2). On a source LAN, only the DR sends Register messages to the RP.
  On a receiver LAN, only the DR sends PIM Joins upstream on behalf of local IGMP/MLD receivers.
- **Assert:** Say two routers somehow forward the same `(S,G)` stream onto a shared LAN. Both see the
  duplicate. Each sends a **PIM Assert** (type `5`) carrying its unicast administrative distance and
  metric back to the source. The better administrative distance wins, then the lower metric, then
  the highest IP address. The loser stops forwarding onto that interface (RFC 7761 §4.6).

Why isn't the DR enough? It speaks for *hosts*. On a LAN that also connects routers, each downstream
router picks its own upstream neighbor from its own unicast table, and two of them can pick
differently. One may also join the shared tree through one neighbor while another joins the source's
tree through a second. Both upstream routers then forward onto the same LAN, and both are right to
([RFC 7761 §3.6](https://www.rfc-editor.org/rfc/rfc7761.html#section-3.6)).

PIM makes no attempt to prevent this. It waits until a duplicate shows up and then elects one
forwarder ([RFC 7761 §4.6](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.6)). The gain is
that routers need no coordination in the normal case. The cost is that a few duplicates reach the
LAN before the Assert settles it. If you see a brief burst of doubled packets after a routing
change, that is the mechanism at work. If it lasts, check that the two routers see each other as PIM
neighbors, because Asserts from strangers are discarded.

The DR election has a trap of its own. Priority counts only if *every* neighbor on the LAN sends the
DR Priority option. One router that leaves it out, and everybody falls back to comparing addresses
([RFC 7761 §4.3.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.3.2)). The election also
has no memory: a better candidate takes over as soon as its Hello arrives.

<details class="deeper"><summary>Going deeper: hello options, and joins and prunes on a shared LAN</summary>

A hello has to tell a neighbor more than "I'm here", so it is a list of options (RFC 7761 §4.9.2):

- **Holdtime**: how long to keep this neighbor, 105 s by default.
- **DR Priority**: for the election above.
- **Generation ID**: a random number chosen at start-up. A new value tells neighbors the router
  restarted and lost its state, so they resend their joins at once.
- **LAN Prune Delay**: link delay and override interval, below.
- **Address List**: the router's other addresses on the link.

Joins and prunes on a multi-access LAN are sent to `224.0.0.13`, so every router on it hears them,
and the message names the upstream router it is meant for. That enables two shortcuts:

- **Join suppression**: a router that hears another router's join for the same entry to the same
  upstream neighbor can skip its own.
- **Prune override**: when one downstream router prunes, the upstream router doesn't stop at once;
  it waits the override interval (2.5 s) plus the link delay (0.5 s). Any other downstream router
  that still needs the traffic sends a join within that time, and forwarding continues. Without the
  wait, one router leaving would cut off every other receiver on the LAN.

The timers here are random on purpose. Each router picks its override moment at random within those
2.5 s, so that a prune doesn't set off a burst of identical joins from everyone at once. A router
that hears someone else's join postpones its own to between 1.1 and 1.4 times the normal 60 s. The
0.5 s link delay is generous for a modern LAN, and was chosen "to provide compatibility with older
PIM implementations" ([RFC 7761 §4.11](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.11)).

With only one neighbor on the interface there is nobody to override a prune, so the router skips the
wait and stops at once ([RFC 7761
§4.5.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.5.2)).

An assert winner keeps its role for 180 s (Assert_Time) and must re-assert before then; losers stop
forwarding onto that LAN, and downstream routers send their joins to the winner rather than to their
own RPF neighbor. The comparison runs in order: shortest-path-tree state beats shared-tree state,
then lower administrative distance (metric preference), then lower route metric, then higher
address.

Two details have reasons on record:

- Joins go to the winner because the RFC defines the neighbor to join through as the Assert winner
  ([RFC 7761 §4.1.5](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.1.5)). A router whose
  upstream neighbor changes this way should send a join at once so that the winner learns of it
  ([§4.5.4](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.5.4)). The RFC gives no further
  reason.
- The 180 s should be left alone: "for historical reasons" the Assert message has no holdtime field,
  so a router with a different value can't tell its neighbors ([RFC 7761
  §4.11](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.11)).

One way to end up with an unexpected winner is running two unicast protocols on the two routers.
Administrative distance is compared before the metric, so the router whose protocol has the lower
distance wins even with the longer path.

</details>

```show
title: DR election, then an Assert
text: Step through rA and rB choosing who joins for the LAN, and settling a duplicate stream.
simplifies: Both routers have equal DR priority (1); the Assert winner is decided on metric.
stage:
  nodes:
    core: {at: [40, 130], label: toward the RP}
    rA: {at: [240, 40], label: 10.0.5.1}
    rB: {at: [240, 220], label: 10.0.5.2}
    sw: {at: [440, 130], kind: switch}
    rcv: {at: [640, 130], kind: host}
  links: [core-rA, core-rB, rA-sw, rB-sw, sw-rcv]
simulate:
  - caption: Equal DR priority, so the higher address wins. rB, 10.0.5.2, becomes DR.
    ports: {rB:sw: {text: DR, tone: ok}, rA:sw: {text: not DR, tone: muted}}
  - caption: rcv reports 239.1.1.1. Both routers hear it, but only the DR, rB, sends a PIM Join upstream for the LAN.
    send:
      - {path: [rcv, sw, rB], label: "IGMP report", color: "#2b8a3e"}
      - {path: [rB, core], label: "Join (*,G)", color: "#7048e8", at: 1.2, pdu: {proto: PIM Join/Prune, Type: "3", Group: 239.1.1.1, Joins: "(*,G) [SWR]", Holdtime: 210 s}}
  - caption: Suppose both rA and rB end up forwarding the same stream onto the LAN. Each sees the other's copy arrive on its egress interface.
    send:
      - {path: [core, rA, sw, rcv], label: "S,G copy", color: "#e8590c"}
      - {path: [core, rB, sw, rcv], label: "S,G copy", color: "#e8590c", at: 0.2}
    ports: {sw:rcv: {text: duplicates, tone: warn}}
  - caption: Both send an Assert carrying their distance and metric back toward the source. rA's route is better, so rB prunes its LAN interface for that stream.
    send:
      - {path: [rA, sw], label: Assert, color: "#f08c00", pdu: {proto: PIM Assert, Type: "5", Group: 239.1.1.1, Source: S, Pref: "110", Metric: "10"}}
      - {path: [rB, sw], label: Assert, color: "#f08c00", pdu: {proto: PIM Assert, Type: "5", Group: 239.1.1.1, Source: S, Pref: "110", Metric: "30"}}
    ports: {rA:sw: {text: Assert winner, tone: ok}, rB:sw: {text: pruned, tone: muted}}
```

```quiz
question: "Two PIM routers share a receiver LAN with DR priority 1 each, at 10.0.5.1 and 10.0.5.2. Which one sends PIM Joins for the LAN's receivers?"
choices:
  - text: "10.0.5.2, the DR, elected by highest priority and then highest IP address"
    correct: true
    why: "Only the DR joins upstream for local IGMP or MLD receivers, so the LAN doesn't get two trees."
  - text: "10.0.5.1, the lower address, like the IGMP querier"
    why: "The IGMP querier is the lowest address; the PIM DR is the highest. The two roles can land on different routers."
  - text: "Both, and Assert sorts out the duplicates"
    why: "Assert is a repair for duplicates that slip through; the DR stops them in the first place."
```

```quiz
question: "What decides the winner of a PIM Assert?"
choices:
  - text: "The better unicast route back to the source: lower administrative distance, then lower metric, then higher IP"
    correct: true
    why: "The router closest to the source keeps forwarding onto the LAN; the loser prunes its interface."
  - text: "Whichever router is DR"
    why: "DR and Assert winner are separate; the Assert compares routes to the source."
  - text: "Whichever router sent first"
    why: "Timing plays no part; both send Asserts and compare."
```

## Any-Source Multicast (ASM): the shared tree and registration

In **Any-Source Multicast (ASM)**, a receiver asks only for a group `G`. It does not know which
sources exist or where they are. PIM-SM solves discovery with a **Rendezvous Point (RP)**: a router
address that every router in the domain agrees serves group `G`.

This is the original model of IP multicast. Any host may send to any group, without joining it and
without telling anyone ([RFC 3569 §2](https://www.rfc-editor.org/rfc/rfc3569.html#section-2)). It is
pleasant for applications and awkward for the network: a source announces itself only by sending,
and a receiver can't say whom it wants to hear. If the network won't flood, it needs a place where
the two are introduced.

The tree forms in two independent halves that meet at the RP:

1. **Receiver side, building the shared tree `(*,G)`:** The **Last-Hop Router (LHR)** hears an
   IGMP/MLD report for group `G`. It looks up the RP for `G`, finds its RPF interface toward the RP,
   and sends a PIM **Join `(*,G)`** upstream. In the Join/Prune packet, a `(*,G)` entry encodes the
   RP's IP address with three flags set: **S** (Sparse), **W** (Wildcard), and **R** (the shared-tree
   bit), written `(SWR)` in packet captures. Each router along the path adds the downstream interface
   to its **Outgoing Interface List (OIL)** for `(*,G)`, and forwards the Join toward the RP. The
   resulting tree, rooted at the RP, is the **Rendezvous Point Tree (RPT)**, or **shared tree**.
2. **Source side, Register and Register-Stop:** A source `S` begins transmitting to `G`. The
   **First-Hop Router (FHR)** encapsulates each native multicast packet inside a unicast **PIM Register**
   (type `1`) addressed to the RP (RFC 7761 §4.4).
   - If the RP has **no** receivers for `G`, it immediately replies with a **Register-Stop** (type `2`).
     The FHR starts its **Register-Suppression Timer** (`60 s` default) and stops encapsulating. Five
     seconds before that timer expires (`Register_Probe_Time = 5 s`), the FHR sends a **Null-Register**
     (a Register packet with no inner data payload) to ask if receivers have appeared.
   - If the RP **does** have `(*,G)` receivers, it decapsulates the Register packets and forwards them
     down the shared tree. At the same time, the RP sends a native **PIM Join `(S,G)`** toward `S`. That
     lets it pull native multicast without the overhead of unicast encapsulation. Once native packets
     arrive at the RP on `(S,G)`, the RP sends a **Register-Stop** to the FHR.

The Register is a stopgap, and RFC 7761 gives two reasons for ending it ([RFC 7761
§3.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-3.2)). Wrapping and unwrapping every
packet can be expensive for a router, depending on whether its hardware helps. And a packet that
travels all the way to the RP and back takes a long way round to a receiver that may sit next to the
source. What the Register buys is that the very first packet of an unknown source can already be
delivered, with no tree in place.

The probe explains why the source's router and the RP still exchange a message about once a
minute after registering has stopped. Without it, the suppression timer would run out and the first-hop router would start wrapping full data
packets again, just to be told to stop. The Null-Register asks the same question with an empty
packet. The timer isn't exactly 60 s either: each time, the router picks a random value between half
and one and a half times that, less the 5 s for the probe ([RFC 7761
§4.4.1](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.4.1)). That is why the RSTimer you see
in a lab rarely starts at the same number twice.

The RP is also a point of trust. Anyone who can forge a Register can put traffic onto the shared
tree, and a forged Register-Stop can silence a real source. So the RFC wants a way to limit which
sources an RP accepts registers for ([RFC 7761
§6.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-6.2)). A flood of packets to many
different groups is an attack in itself, because each one starts as a Register that loads the
first-hop router, the RP and the path between them ([RFC 7761
§6.4](https://www.rfc-editor.org/rfc/rfc7761.html#section-6.4)).

<details class="deeper"><summary>Going deeper: what is inside a Join/Prune and a Register</summary>

One **Join/Prune** message (RFC 7761 §4.9.5) carries the upstream neighbor's address, a holdtime
(210 s by default), and a list of groups; each group has a list of joined sources and a list of
pruned sources. The same message has to express "any source", "this source" and "this source, but
not on the shared tree", so each source is encoded with three flags: **S** (always set in PIM-SM), **W**
(wildcard: the address is an RP and the entry means "any source") and **R** (the entry is about the
shared tree). So `(*,G)` is the RP's address with `SWR`, `(S,G)` is the source with `S`, and
`(S,G,rpt)` is the source with `SR`. A router refreshing hundreds of groups sends them together in a
few messages every 60 s.

The S flag carries no information today: it is kept for compatibility with PIM version 1 ([RFC 7761
§4.9.1](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.9.1)). One rule keeps large messages
safe. The shared-tree join for a group and all its source prunes must travel in the same message,
never split across two ([RFC 7761
§4.9.5.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.9.5.2)). The join alone would say
"send me everything", including the sources the router has already moved off the shared tree.

Each source in those lists is written in the **Encoded-Source** format (RFC 7761 §4.9.1), eight
bytes for IPv4. Here is the `(*,G)` entry the last-hop router sends for `239.1.1.1`: the address is
the RP's, and the flags say "any source, on the shared tree":

```figure
type: header
title: "Encoded-Source address of a (*,G) join: the RP 10.255.0.2 with S, W and R set"
note: "Layout from RFC 7761 §4.9.1."
fields:
  - {name: Addr Family, short: "AF", bits: 8, value: 1, about: "1 = IPv4 (2 for IPv6)"}
  - {name: Encoding Type, short: "Enc", bits: 8, value: 0, about: "0 = native encoding"}
  - {name: Reserved, short: "Rsv", bits: 5, value: 0}
  - {name: S, bits: 1, value: 1, about: "Sparse: always 1 in PIM-SM"}
  - {name: W, bits: 1, value: 1, highlight: true, about: "Wildcard: the address is an RP and the entry means any source"}
  - {name: R, bits: 1, value: 1, highlight: true, about: "RPT: the entry is about the shared tree; W set requires R set"}
  - {name: Mask Len, bits: 8, value: 32, about: "Must be 32 for IPv4 (128 for IPv6); other lengths should be ignored"}
  - {name: Source Address, bits: 32, value: "10.255.0.2"}
```

For an `(S,G)` join the same eight bytes carry `192.168.1.10` with only S set; for an
`(S,G,rpt)` prune, `192.168.1.10` with S and R.

A **Register** (RFC 7761 §4.9.3) is an 8-byte PIM header and flags followed by the source's whole
original IP packet. The **N** flag marks a Null-Register, which carries only the inner IP header and
no data. The checksum covers only the first 8 bytes (the PIM header and flags), not the data, which the RFC does "to reduce
encapsulation overhead". Wrapping adds an outer 20-byte IP header and the 8-byte PIM header: a full-size
1,500-byte packet becomes 1,528 bytes, so the first-hop router must fragment it, or the path must
carry the extra 28 bytes.

While packets flow, the first-hop router and the RP each keep the `(S,G)` entry alive with a
**keepalive timer** of 210 s, restarted by every data packet. A source that falls silent for longer
loses its state, and the next packet starts with registers again.

</details>

```mermaid
sequenceDiagram
  participant LHR as Last-Hop Router
  participant RP as Rendezvous Point
  participant FHR as First-Hop Router
  LHR->>RP: Join (*,G) [SWR]
  FHR->>RP: Register (unicast-wrapped data)
  RP->>LHR: native multicast down (*,G)
  RP->>FHR: Join (S,G) [S]
  FHR->>RP: native multicast on (S,G)
  RP->>FHR: Register-Stop
```

```show
title: The two halves of the tree meet at the RP
text: Step through a receiver joining and the source starting.
simplifies: The receiver's router and the RP are one hop apart; real trees can be many hops.
stage:
  nodes:
    src: {at: [40, 200], label: 10.0.1.10, kind: host}
    fh: {at: [240, 200], label: source's router}
    rp: {at: [440, 50], label: RP}
    lh: {at: [640, 200], label: receiver's router}
    rcv: {at: [840, 200], kind: host}
  links: [src-fh, fh-rp, rp-lh, {fh-lh: shortest}, lh-rcv]
tables:
  "RP: mroute":
    columns: [entry, IIF, OIL]
    rows: []
simulate:
  - caption: rcv reports 239.1.1.1. Its router looks up the RP for the group and sends a Join (*,G) toward the RP, flags S, W and R.
    send:
      - {path: [rcv, lh], label: "IGMP report", color: "#2b8a3e"}
      - {path: [lh, rp], label: "Join (*,G)", color: "#7048e8", at: 1, pdu: {proto: PIM Join/Prune, Type: "3", Group: 239.1.1.1, Joins: "(*,G) RP 10.255.0.2", Flags: SWR, Holdtime: 210 s}}
    tables: {"RP: mroute": {set: [["(*,239.1.1.1)", "-", toward receiver]]}}
  - caption: src starts sending. The source's router wraps each packet in a unicast PIM Register addressed to the RP.
    send:
      - {path: [src, fh], label: "S → G", color: "#e8590c"}
      - {path: [fh, rp], label: Register, color: "#e8590c", at: 1, pdu: {proto: PIM Register, Type: "1", Source: source's router, Destination: 10.255.0.2, Inner: "10.0.1.10 → 239.1.1.1"}}
  - caption: The RP has a receiver, so it unwraps the packet and sends it down the shared tree. It also sends a native Join (S,G) toward the source.
    send:
      - {path: [rp, lh, rcv], label: "S → G", color: "#e8590c"}
      - {path: [rp, fh], label: "Join (S,G)", color: "#7048e8", at: 0.3, pdu: {proto: PIM Join/Prune, Type: "3", Group: 239.1.1.1, Joins: "(10.0.1.10,G)", Flags: S}}
    tables: {"RP: mroute": {set: [["(10.0.1.10,239.1.1.1)", toward source, toward receiver]]}}
  - caption: Native packets now arrive on the RP's (S,G) tree, so the RP sends a Register-Stop and the source's router stops wrapping.
    send:
      - {path: [src, fh, rp, lh, rcv], label: native, color: "#e8590c"}
      - {path: [rp, fh], label: Register-Stop, color: "#c92a2a", at: 1.2, pdu: {proto: PIM Register-Stop, Type: "2", Source: 10.255.0.2, Destination: source's router, Group: 239.1.1.1}}
```

```show
title: A source with nobody listening
text: Step through Register, Register-Stop and the probe that follows.
simplifies: The receiver side is idle throughout; only the source's router and the RP talk.
stage:
  nodes:
    src: {at: [40, 200], label: 10.0.1.10, kind: host}
    fh: {at: [240, 200], label: source's router}
    rp: {at: [440, 50], label: RP}
    lh: {at: [640, 200], label: receiver's router}
    rcv: {at: [840, 200], kind: host}
  links: [src-fh, fh-rp, rp-lh, {fh-lh: shortest}, lh-rcv]
simulate:
  - caption: src starts sending, but no router has joined (*,G). The source's router still registers the first packet.
    send:
      - {path: [src, fh, rp], label: Register, color: "#e8590c", pdu: {proto: PIM Register, Type: "1", Destination: 10.255.0.2, Inner: "10.0.1.10 → 239.1.1.1"}}
  - caption: The RP has no receivers, so it replies with a Register-Stop at once and drops the data.
    send:
      - {path: [rp, fh], label: Register-Stop, color: "#c92a2a"}
    ports: {fh:rp: {text: suppressed 60 s, tone: muted}}
  - caption: 55 s later, 5 s before the suppression timer ends, the source's router sends a Null-Register with no data inside, asking whether anything changed.
    send:
      - {path: [fh, rp], label: Null-Register, color: "#868e96", pdu: {proto: PIM Register, Type: "1", Null-Register: "1", Inner: header only}}
  - caption: Still nobody. Another Register-Stop restarts the 60 s timer.
    send:
      - {path: [rp, fh], label: Register-Stop, color: "#c92a2a"}
```

```quiz
question: "Why does the source's router wrap the first packets in PIM Register messages?"
choices:
  - text: "No native tree to the RP exists yet, so it unicasts them to the RP until the RP joins (S,G) toward the source"
    correct: true
    why: "Register is a stopgap. Once native packets arrive on the RP's (S,G) tree, the RP sends Register-Stop."
  - text: "Multicast can't cross more than one router"
    why: "Native multicast crosses many routers once a tree is built; Register only bridges the gap before that."
  - text: "To encrypt the stream on its way to the RP"
    why: "Register is plain encapsulation, with no encryption."
```

```quiz
question: "On which interfaces does a router put a `(*,G)` Join, and why?"
choices:
  - text: "Out of its RPF interface toward the RP, to its RPF neighbor"
    correct: true
    why: "Joins travel the reverse path, so the tree they build is the one data will pass the RPF check on."
  - text: "Out of every PIM interface"
    why: "Flooding Joins would build trees everywhere; PIM-SM sends them only toward the RP or source."
  - text: "Toward the source, which it learns from the IGMP report"
    why: "An any-source IGMP report names only the group; the router has to go via the RP to find sources."
```

## Shortest-Path Tree (SPT) switchover and `(S,G,rpt)` prunes

Routing every stream through the RP is often a detour, and it concentrates traffic at one router.
When the LHR receives the first multicast packet down the shared tree, it learns the source's IP
address `S` from the packet header. Its local policy decides whether to switch (`SwitchToSptDesired`,
RFC 7761 §4.2.1). By default, FRRouting (FRR) and Cisco's Catalyst 9300 switches move on the first
packet ([Cisco, "Configuring PIM"](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_pim.html)).

The router then moves to a **Shortest-Path Tree (SPT)** directly to `S`:

1. **Join `(S,G)` toward `S`:** The LHR looks up its RPF interface toward `S` and sends a PIM Join
   `(S,G)` (flag `S` only) hop by hop to the FHR.
2. **Brief overlap:** For a moment, packets arrive on both the shared tree (from the RP) and the new
   SPT (directly from the source). Once packets arrive on the SPT's incoming interface, the LHR sets
   the **SPT-bit (`T` flag)** on its `(S,G)` entry. In the usual case that interface differs from the
   one toward the RP; RFC 7761 §4.2.2 lists the exact conditions.
3. **Prune `(S,G,rpt)` toward the RP:** To stop duplicate traffic flowing down the shared tree, the LHR
   sends a special **Prune `(S,G,rpt)`** (flags `SR`) toward the RP, inside its Join/Prune message. It
   *keeps* `(*,G)` joined. That tells the RP: "keep sending me any *other* sources for group `G`, but
   stop sending me `S`." If no other receivers remain on the shared tree for `S`, the RP prunes its own
   `(S,G)` branch back toward the FHR.

The order of the steps is the point. The SPT-bit answers one question, "is the new path really
delivering yet?", and until it is set the router goes on forwarding from the shared tree. Pruning
first would open what the RFC calls a temporary black hole: the old copies would stop before the new
branch was finished ([RFC 7761 §4.2.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.2.2)).
The price of the safe order is a moment of duplicates, and those die at this router instead of
reaching the receiver.

When to switch is a matter of policy, and the advice has changed. RFC 2117 recommended waiting until
a source had sent a significant amount of data in a given time, so that small sources stayed on the
shared tree ([RFC 2117 §2.4](https://www.rfc-editor.org/rfc/rfc2117.html#section-2.4)). RFC 7761
leaves the choice to each implementation and names the two extremes, never and on the first packet.
Switching at once gives the lowest delay and takes load off the RP, and it costs an entry per source
in every router along the new path. The RP makes the same kind of decision for itself when it joins
towards a source it has learned from a register ([RFC 7761
§4.4.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.4.2)).

```mermaid
stateDiagram-v2
  [*] --> SharedTree: LHR joins (*,G)
  SharedTree --> Switching: first packet from S arrives;<br/>LHR joins (S,G) toward S
  Switching --> ShortestPath: native (S,G) arrives (SPT-bit set);<br/>LHR sends Prune (S,G,rpt) to RP
  ShortestPath --> SharedTree: (S,G) expires or policy blocks switch
```

Sometimes operators deliberately **disable SPT switchover**, by setting the switchover threshold to
infinity. They do it for groups with thousands of low-rate sources. The trade: a slightly longer path
through the RP, instead of every router's forwarding table filling with thousands of `(S,G)` entries.

```show
title: The receiver's router moves to the shortest path
text: Step through SPT switchover after the first packet.
simplifies: The direct link is the shortest unicast path to the source; switchover happens on the first packet, as in FRR.
stage:
  nodes:
    src: {at: [40, 200], label: 10.0.1.10, kind: host}
    fh: {at: [240, 200], label: source's router}
    rp: {at: [440, 50], label: RP}
    lh: {at: [640, 200], label: receiver's router}
    rcv: {at: [840, 200], kind: host}
  links: [src-fh, fh-rp, rp-lh, {fh-lh: shortest}, lh-rcv]
simulate:
  - caption: The first packet arrives down the shared tree, via the RP. Its header tells the receiver's router the source, 10.0.1.10.
    send:
      - {path: [src, fh, rp, lh, rcv], label: "via RP", color: "#e8590c"}
  - caption: It joins (S,G) toward the source along its own RPF path, the shorter direct link.
    send:
      - {path: [lh, fh], label: "Join (S,G)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Type: "3", Group: 239.1.1.1, Joins: "(10.0.1.10,G)", Flags: S}}
  - caption: For a moment packets arrive both ways. Once one comes in on the shortest path, the router sets the SPT bit (T) on (S,G).
    send:
      - {path: [src, fh, lh, rcv], label: shortest path, color: "#2b8a3e"}
      - {path: [src, fh, rp, lh], label: "via RP", color: "#868e96", at: 0.2}
    ports: {lh:fh: {text: "(S,G) T", tone: ok}}
  - caption: It sends Prune (S,G,rpt) toward the RP, so this source no longer comes down the shared tree, while (*,G) stays joined for any other source.
    send:
      - {path: [lh, rp], label: "Prune (S,G,rpt)", color: "#c92a2a", pdu: {proto: PIM Join/Prune, Type: "3", Group: 239.1.1.1, Joins: "(*,G) kept", Prunes: "(10.0.1.10,G,rpt)", Flags: SR}}
```

```quiz
question: "After switching to the shortest path, why does the receiver's router prune (S,G,rpt) rather than (*,G)?"
choices:
  - text: "Pruning (*,G) would cut it off from every other source in the group; (S,G,rpt) stops only this one on the shared tree"
    correct: true
    why: "It still needs the shared tree to discover new sources."
  - text: "(*,G) can't be pruned once joined"
    why: "It can, when the last receiver leaves."
  - text: "(S,G,rpt) is how it joins the shortest-path tree"
    why: "The join is a plain (S,G) Join toward the source; (S,G,rpt) is a prune toward the RP."
```

## Reading multicast state: `(*,G)` and `(S,G)`

Every multicast router stores forwarding state in its multicast routing table (`mroute`). Each entry
names two things:

- an **Incoming Interface (IIF)**, chosen by the RPF check;
- an **OIL**, filled by downstream PIM Joins or local IGMP/MLD reports.

| Entry | IIF points toward | OIL populated by | Role |
|---|---|---|---|
| `(*, 239.1.1.1)` | RP (`10.255.0.2`) | Downstream `(*,G)` Joins or local IGMP/MLD | Shared tree for any source in `239.1.1.1` |
| `(192.168.1.10, 239.1.1.1)` | Source (`192.168.1.10`) | Downstream `(S,G)` Joins or inherited from `(*,G)` | Shortest-path tree for one specific source |

Joins are soft-state: every router refreshes its upstream Joins every **60 seconds** (`t_periodic`),
carrying a **210-second** (`3.5 × 60 s`) Holdtime (RFC 7761 §4.11). If a downstream router crashes,
its upstream neighbor stops forwarding within 3.5 minutes, or sooner if an explicit Prune arrives.

Soft state trades a little constant traffic for not having to be right about failures. Nobody
confirms a join, and nobody has to notice a crash and clean up after it. A lost join is repaired by
the next one, and a lost prune costs some unwanted traffic until the timer runs out. The 1994
designers counted this among PIM's four main properties: it lets the trees adapt as the network and
the group change ([Deering et al., 1994](https://doi.org/10.1145/190809.190326)). The cost grows
with the number of entries, so the RFC suggests a longer interval on slow links and on routers in
the middle of the network with a lot of state ([RFC 7761
§4.11](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.11)).

The timers also set how long a mistake lasts. A dead branch keeps receiving traffic until the join
itself expires, even if the PIM neighbor was declared gone long before, because the join has its own
timer, and that state machine ends a join only by a prune or by that timer ([RFC 7761 §4.5.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.5.2)). The next card
shows exactly that.

A last distinction helps when two show commands disagree. PIM keeps its full record of joins, prunes
and memberships in one table (the Tree Information Base), and builds from it a smaller one that is
fast to look up for every packet (the Multicast Forwarding Information Base) ([RFC 7761
§2.1](https://www.rfc-editor.org/rfc/rfc7761.html#section-2.1)). A join can therefore be present in
PIM's own tables while the forwarding entry is missing or has no way in.

```show
title: Soft state, refreshed every 60 s
text: Step through r3's joins and the RP's timer in a run of mcast-pim-sm, and then r3 going silent.
simplifies: "Channel 2 and the source entries are left out. r3's PIM messages are cut with a packet filter (iptables), standing in for a crash."
scene:
  type: lanes
  lanes: [{r3: "r3, receiver's"}, {r2: "r2, the RP"}]
  slots: [{a: "0 s"}, {b: "+29 s"}, {c: "+59 s"}, {cut: "+140 s"}, {nb: "+226 s"}, {lo: "+313 s"}, {gone: "+334 s"}]
  from: "mcast-pim-sm Task 2, show ip pim upstream on r3, show ip pim join on r2, FRR 10.4.1"
simulate:
  - caption: r3 sends its join (*,G) every 60 s. Its JoinTimer, the time to the next one, reads 53 s. The RP holds each join for 3 min 30 s (210 s), and 3:25 of it is left.
    pins: {now: a}
    mark: {r3.a: {text: "next join in 0:53", tone: info}, r2.a: {text: "expires in 3:25", tone: ok}}
  - caption: Both clocks run down together.
    pins: {now: b}
    mark: {r3.b: {text: "next join in 0:23", tone: info}, r2.b: {text: "expires in 2:55", tone: ok}}
  - caption: The refresh arrives and the RP's timer starts again from 3:30. Nothing is ever acknowledged. The state lives only as long as refreshes keep coming, which is why it is called soft state.
    pins: {now: c}
    mark: {r3.c: {text: "joined again, 0:53", tone: ok}, r2.c: {text: "back to 3:26", tone: ok}}
  - caption: At +122 s every PIM message from r3 is cut, so no more refreshes or hellos leave it. 18 s later the RP still shows the join, with 3:04 left.
    pins: {now: cut}
    mark: {r3.cut: {text: "PIM cut", tone: bad}, r2.cut: {text: "expires in 3:04", tone: warn}}
  - caption: "r3's hello holdtime is 1 min 45 s, so by +226 s r2 has dropped it as a PIM neighbor. The join has its own timer and stays: 1:39 left."
    pins: {now: nb}
    mark: {r2.nb: {text: "no neighbor, 1:39 left", tone: warn}}
  - caption: Twelve seconds to go.
    pins: {now: lo}
    mark: {r2.lo: {text: "expires in 0:12", tone: warn}}
  - caption: About 210 s after the last refresh the join is gone. show ip pim join is empty, the (*,G) entry has left show ip mroute, and the RP stops sending the group towards r3.
    pins: {now: gone}
    mark: {r2.gone: {text: "join gone", tone: bad}}
```

```quiz
question: "In `(*, 239.1.1.1)` on a router, what does the IIF point toward, and what fills the OIL?"
choices:
  - text: "The IIF points toward the RP; the OIL is filled by downstream Joins and local IGMP or MLD reports"
    correct: true
    why: "The IIF comes from the RPF check (toward the RP for a shared tree); the OIL lists where the group is wanted."
  - text: "The IIF points toward the source; the OIL lists every PIM neighbor"
    why: "A (*,G) entry has no particular source; its IIF faces the RP, and only interested interfaces join the OIL."
  - text: "The IIF is any interface packets arrive on"
    why: "Only packets on the RPF interface are accepted; the IIF is exactly that interface."
```

## Source-Specific Multicast (SSM): skipping the RP

Every complex piece of ASM exists for one reason: the receiver did not know the source address in
advance. That covers the RP, `(*,G)` state, Register encapsulation, Register-Stop, SPT switchover,
`(S,G,rpt)` prunes, and inter-RP discovery.

The answer, first proposed in 1999, replaces the open group with a *channel*: exactly one named
source, and any number of subscribers. RFC 3569, an overview of SSM, lists three problems that
channels solve at once ([RFC 3569
§4](https://www.rfc-editor.org/rfc/rfc3569.html#section-4)). Group addresses no longer have to be
unique across the Internet, because two sources using the same group are two different channels. A
receiver can no longer be sent traffic from a stranger, short of a forged address. And where the
source is known anyway, the shared tree was never needed.

In **SSM** (RFC 4607), the receiver application already knows the source, from a channel guide, web
page, or configuration. It uses **IGMPv3** or **MLDv2** `INCLUDE (S,G)` to name both the source and
the group. The LHR skips `(*,G)` completely. It immediately sends a PIM **Join `(S,G)`** directly
along the RPF path to `S` (RFC 7761 §4.8):

- **No RP** is configured or consulted.
- **No `(*,G)` state** is created anywhere in the network.
- **No Register or Register-Stop** messages are ever sent.
- **Built-in source security:** A channel is the pair `(S,G)`, not `G` alone. A rogue sender
  transmitting to the same group `G` cannot inject traffic into receivers watching `(S,G)`, because
  no router has joined `(rogue, G)`.

None of this is a new protocol. SSM uses a strict subset of PIM-SM, and both models can run on one
router at the same time ([RFC 7761 §4.8](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.8)).
The price is paid elsewhere. Finding the source becomes the application's job, hosts and receivers'
routers need the newer membership protocols, and a client can no longer ask "is anyone out there?"
by sending to a group that servers listen on ([RFC 4607
§1](https://www.rfc-editor.org/rfc/rfc4607.html#section-1)). If the source's address changes, every
receiver has to learn the new one.

Routers must be able to tell from the group address alone which of the two models applies. So the
standards reserve dedicated ranges: **`232.0.0.0/8`** in IPv4, and **`ff3x::/32`** in IPv6. In IPv6, current
group IDs are assigned from `ff3x::/96`, where bits 32–95 are zero (RFC 4607 §1, RFC 3306 §6).
The two IPv6 sizes are deliberate. Addresses should be handed out only from the smaller range, but a
router should treat the whole larger one as SSM, so that the zero bits in between can get a use
later ([RFC 4607 §1](https://www.rfc-editor.org/rfc/rfc4607.html#section-1)). Inside the smaller
range, the lowest quarter of the group IDs is invalid for SSM. A host that picks its own address
uses IDs with the top bit set.

Organizations may also map private ranges (such as a slice of `239.0.0.0/8`) to SSM. For the full
benefit, **every router in the domain must agree** on the same prefix list ([RFC 4607
§5.2](https://www.rfc-editor.org/rfc/rfc4607.html#section-5.2)). A router that
disagrees treats the group as any-source, so it would accept any-source joins and registers for it
if an RP covered the group, which is what SSM was meant to rule out.

| Dimension | ASM | SSM |
|---|---|---|
| Receiver signals | Group `G` only (IGMPv2/v3, MLDv1/v2) | Pair `(S,G)` (requires IGMPv3 / MLDv2) |
| Rendezvous Point | Required | None |
| Trees built | `(*,G)` shared tree, then `(S,G)` SPT | `(S,G)` SPT only, from packet one |
| Unauthorized sender to `G` | Delivered to all group members via RP | Dropped at first hop unless explicitly joined |
| Best fit | Many-to-many discovery (conferencing, dynamic feeds) | One-to-many known sources (Internet Protocol Television (IPTV), market data, software distribution) |

Which one to choose is partly settled. Between separate organizations, the Internet Engineering Task
Force recommended in August 2020 that any-source multicast no longer be used at all, and SSM
instead. Its main reason was simplicity: without source discovery in the network, most of what makes
multicast hard to run goes away ([RFC 8815
§3.2.1](https://www.rfc-editor.org/rfc/rfc8815.html#section-3.2.1)). Inside one organization the
choice stays open. Any-source multicast remains common on enterprise and campus networks, and it
fits applications such as video conferencing, where sources come and go ([RFC 8815
§3.1](https://www.rfc-editor.org/rfc/rfc8815.html#section-3.1)).

<details class="deeper"><summary>Going deeper: the rules a router follows in the SSM range</summary>

RFC 4604 tells the receiver's router what to do with membership reports for an SSM group. It
honors only "include these sources" records; an "exclude" report (which means "any source") is
ignored for that group, as are IGMP version 2 and MLD version 1 reports, which can't name a source.
The router also never sends a `(*,G)` join or a register for an SSM group, and a core router that
receives a `(*,G)` join for one ignores it.

The strictness protects a promise made to the sender: its packets go only to hosts that asked for
that source ([RFC 4607 §8](https://www.rfc-editor.org/rfc/rfc4607.html#section-8)). It also explains
a common silent failure. An application that joins an SSM group the old way, without a source, gets
no error from the network, only the absence of traffic ([RFC 4604
§2.1](https://www.rfc-editor.org/rfc/rfc4604.html#section-2.1)).

Older receivers that only speak IGMP version 2 can still use SSM through **SSM mapping**. It is a
vendor feature outside the standards, found for example in Cisco IOS (Internetwork Operating System).
The receiver's router holds a table, configured by hand or looked up in the Domain Name System (DNS).
The table turns a version 2 report for a group into `(S,G)` joins for the listed sources.

</details>

```show
title: SSM, and a rogue sender who gets nowhere
text: Step through a receiver naming its source, with no RP involved.
simplifies: The RP is drawn but plays no part; SSM groups never use it.
stage:
  nodes:
    src: {at: [40, 200], label: 10.0.1.10, kind: host}
    fh: {at: [240, 200], label: source's router}
    rp: {at: [440, 50], label: RP}
    lh: {at: [640, 200], label: receiver's router}
    rcv: {at: [840, 200], kind: host}
  links: [src-fh, fh-rp, rp-lh, {fh-lh: shortest}, lh-rcv]
simulate:
  - caption: rcv sends an IGMPv3 report with an INCLUDE record naming the source 10.0.1.10 and the group 232.1.1.1.
    send:
      - {path: [rcv, lh], label: "INCLUDE {10.0.1.10}", color: "#2b8a3e", pdu: {proto: IGMPv3 Report, Record: ALLOW (5), Group: 232.1.1.1, Sources: 10.0.1.10}}
  - caption: 232.1.1.1 is in the SSM range, so its router skips (*,G) and sends Join (S,G) straight along its RPF path to the source. No Register, no RP.
    send:
      - {path: [lh, fh], label: "Join (S,G)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Type: "3", Group: 232.1.1.1, Joins: "(10.0.1.10,G)", Flags: S}}
    ports: {rp:fh: {text: not used, tone: muted}}
  - caption: Data flows on the (S,G) tree from the first packet.
    send:
      - {path: [src, fh, lh, rcv], label: "S → 232.1.1.1", color: "#e8590c"}
  - caption: A rogue host on another LAN (drawn at the source's router) sends to the same group. Nobody joined (rogue, 232.1.1.1), so no router sends its packets toward the receiver.
    send:
      - {path: [fh, lh], label: "rogue → 232.1.1.1", color: "#c92a2a", drop: "no (S,G) state"}
```

```quiz
question: "Why can't a rogue sender on 232.1.1.1 reach SSM receivers?"
choices:
  - text: "Routers only build (S,G) trees for the sources receivers named; nobody joined (rogue, G)"
    correct: true
    why: "In SSM the channel is the pair (S,G), so the group address alone opens nothing."
  - text: "232.0.0.0/8 needs a password"
    why: "There's no authentication; the protection comes from per-source state."
  - text: "The RP filters unknown sources"
    why: "SSM has no RP at all."
```

```quiz
question: "An IGMPv2 host reports 232.1.1.1 to an SSM router. What happens?"
choices:
  - text: "The report is ignored, because IGMPv2 can't name a source and SSM needs one"
    correct: true
    why: "SSM requires IGMPv3 or MLDv2 INCLUDE records; no (S,G) Join is generated."
  - text: "The router joins (*,232.1.1.1) at the RP"
    why: "SSM ranges never use an RP, so there's nowhere to send a (*,G) Join."
  - text: "The router joins every source that sends to 232.1.1.1"
    why: "It has no way to know the sources; that's exactly what ASM's RP is for."
```

## What goes wrong and how you'd see it

- **Missing PIM on the RPF interface:** Unicast routing prefers a new direct link, but PIM is not
  enabled on it. The router's RPF lookup returns no PIM neighbor (`Iif Unknown`), so `(S,G)` stays
  unjoined. In ASM, traffic stays stuck on the longer shared tree. In SSM there is no shared tree,
  so it stops completely.
- **Missing or mismatched RP mapping:** A router has an IGMP report for an ASM group, but no RP entry
  covers that prefix. No `(*,G)` Join is sent and `mroute` remains empty.
- **Mismatched SSM range:** What you see depends on which router has the old range.
  - The receiver's router matters most. If it treats `239.232.1.1` as ASM, FRR accepts the IGMPv3
    report but builds no PIM state for the named source ([FRR 10.4.1,
    pim_igmp.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_igmp.c)), so no `(S,G)`
    Join is ever sent.
  - In FRR, a core router with the old range still passes the Join on. The (S,G) join state machine
    tests neither the range nor an RP ([RFC 7761
    §4.5.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.5.2)), and FRR checks for an RP
    only on any-source joins (pim_join.c; read in the source, not run in a lab). With an RP covering
    the group, it would go on accepting any-source joins too.
- **IGMPv2 host trying to join SSM:** Because IGMPv2 cannot carry a source address, an IGMPv2 report for
  `232.1.1.1` is ignored by an SSM router (RFC 4604 §3.5) and no `(S,G)` Join is generated.

```show
title: The new direct link without PIM
text: Step through a unicast change that breaks the multicast tree.
simplifies: Unicast now prefers the direct link; PIM was never enabled on it.
stage:
  nodes:
    src: {at: [40, 200], label: 10.0.1.10, kind: host}
    fh: {at: [240, 200], label: source's router}
    rp: {at: [440, 50], label: RP}
    lh: {at: [640, 200], label: receiver's router}
    rcv: {at: [840, 200], kind: host}
  links: [src-fh, fh-rp, rp-lh, {fh-lh: shortest}, lh-rcv]
start:
  ports: {lh:fh: {text: no PIM, tone: warn}, fh:lh: {text: no PIM, tone: warn}}
simulate:
  - caption: Ping from rcv to src works across the direct link, so unicast looks healthy.
    send:
      - {path: [rcv, lh, fh, src], label: ping, color: "#1c7ed6"}
  - caption: The receiver's router looks up its RPF interface toward 10.0.1.10 and gets lh:fh. No PIM neighbor lives there, so the Join (S,G) has nowhere to go.
    send:
      - {path: [lh, fh], label: "Join (S,G)", color: "#7048e8", drop: no PIM neighbor}
    ports: {lh:fh: {text: Iif Unknown, tone: bad}}
  - caption: In ASM the shared tree is untouched. Packets via the RP arrive on lh:rp, the RPF interface for (*,G), so the stream still reaches rcv, the long way round. An SSM channel has no shared tree, so it would get nothing.
    send:
      - {path: [src, fh, rp, lh], label: "S → G", color: "#e8590c"}
      - {path: [lh, rcv], label: "S → G (via RP)", color: "#e8590c", at: 1.6}
```

```quiz
question: "Unicast pings between source and receiver work, but an SSM receiver gets no multicast. Unicast just moved to a new link. What is the likely cause?"
choices:
  - text: "PIM isn't enabled on the new link, so the RPF neighbor lookup fails"
    correct: true
    why: "RPF follows the unicast best path; PIM must run on every interface that path uses."
  - text: "The RP is down"
    why: "SSM uses no RP, and the trigger here is the unicast change."
  - text: "IGMP is off on the receiver's LAN"
    why: "Nothing about the receiver LAN changed; the break is on the path toward the source."
```

## Seen in a running lab

`mcast-pim-sm` builds this lesson's trees on FRR routers: `r1` is the source's router, `r2`
the RP, `r3` the receiver's router.

**The shared tree, then the shortest path.** On `r3`, the multicast routing table first holds
`(*,G)` with the incoming interface towards the RP. This is Part 1, once every router knows the RP
(Task 1) and `src` is sending:

```text
r3# show ip mroute
IP Multicast Routing Table
Flags: S - Sparse, D - Dense, C - Connected, P - Pruned
       R - SGRpt Pruned, F - Register flag, T - SPT-bit set
 Source  Group      Flags  Proto  Input  Output  TTL  Uptime
 *       239.1.1.1  SC     IGMP   eth1   pimreg  1    00:02:06
                           IGMP          eth3    1
 *       239.2.2.2  SC     IGMP   eth1   pimreg  1    00:02:06
                           IGMP          eth3    1

r3# show ip pim upstream
 Iif      Source        Group      State  Uptime    JoinTimer  RSTimer   KATimer   RefCnt
 eth1     *             239.1.1.1  J      00:02:06  00:00:22   --:--:--  --:--:--  1
 Unknown  192.168.1.10  239.1.1.1  NotJ   00:01:02  --:--:--   --:--:--  00:02:27  1
 eth1     *             239.2.2.2  J      00:02:06  00:00:22   --:--:--  --:--:--  1
 Unknown  192.168.1.10  239.2.2.2  NotJ   00:01:01  --:--:--   --:--:--  00:02:28  1
```

Each `(*,G)` comes in on `eth1`, the link to the RP `r2`. `SC` is sparse mode with a connected
receiver (IGMP on `eth3`, `h1`'s LAN); `pimreg` is FRR's register interface. The upstream table shows
the shared-tree joins as `J` (joined), with the join timer counting down to the next periodic join.
`r3` already wants to switch to the source (the `(S,G)` rows), but its RPF interface towards
`192.168.1.10` is the direct link to `r1`, where PIM is off. With no PIM neighbor there, the incoming
interface is `Unknown` and the entry stays `NotJ`. After Task 2 enables PIM on that link:

```text
r3# show ip mroute
...
 Source        Group      Flags  Proto  Input  Output  TTL  Uptime
 *             239.1.1.1  SC     IGMP   eth1   pimreg  1    00:02:53
                                 IGMP          eth3    1
 192.168.1.10  239.1.1.1  ST     STAR   eth2   eth3    1    00:00:41
...

r3# show ip pim upstream
 Iif   Source        Group      State  Uptime    JoinTimer  RSTimer   KATimer   RefCnt
 eth1  *             239.1.1.1  J      00:02:53  00:00:35   --:--:--  --:--:--  1
 eth2  192.168.1.10  239.1.1.1  J      00:00:41  00:00:19   --:--:--  00:03:15  2
...
```

The `(S,G)` entry now enters on `eth2`, towards the source, and is joined. `T` means the SPT bit is
set: packets are arriving on the shortest-path tree. `STAR` in the Proto column means its outgoing
interface (`eth3`) was inherited from the `(*,G)` entry. `KATimer` is the keepalive timer that keeps
`(S,G)` alive while the source sends.

**The RPF check.** The interface `r3` accepts the source's packets on, after Task 2:

```text
r3# show ip rpf 192.168.1.10
(192.168.1.10, *) --- Nexthop 10.0.3.0 Interface eth2
```

It is the unicast route's next hop (`r1`, `10.0.3.0` on `eth2`, learned by OSPF). Before Task 2 the
same command answered `Nexthop Lookup failed, no usable routes returned`: FRR's lookup found no
next hop it could use for PIM.

**Registers stop.** On the RP, the `(S,G)` state learned by register, during Part 1:

```text
r2# show ip mroute 239.1.1.1
...
 Source        Group      Flags  Proto  Input  Output  TTL  Uptime
 *             239.1.1.1  S      PIM    lo     eth2    1    00:02:05
 192.168.1.10  239.1.1.1  ST     STAR   eth1   eth2    1    00:01:02

r2# show ip pim join
 Interface  Address   Source  Group      State  Uptime    Expire  Prune
 eth2       10.0.2.0  *       239.1.1.1  JOIN   00:02:05  02:53   --:--
 eth2       10.0.2.0  *       239.2.2.2  JOIN   00:02:05  02:53   --:--
```

`(*,G)` enters on `lo`: the RP is the root of the shared tree. The `(S,G)` enters on `eth1` from
`r1` with the `T` bit set, so native packets are arriving, not only registers. `show ip pim join`
lists the joins `r2` received: the `(*,G)` joins from `r3` on `eth2`, each held for the 210 s
holdtime (`Expire`). `r2`'s own `(S,G)` join goes upstream, so it shows on `r1`, the source's router,
where the register state has changed:

```text
r1# show ip pim upstream
 Iif   Source        Group      State   Uptime    JoinTimer  RSTimer   KATimer   RefCnt
 eth1  192.168.1.10  239.1.1.1  J,RegP  00:00:58  --:--:--   00:00:56  00:03:05  2
 eth1  192.168.1.10  239.2.2.2  J,RegP  00:00:57  --:--:--   00:00:43  00:02:59  2
```

`RegP` is register-prune: `r2` sent a Register-Stop, so `r1` sends packets natively and no longer
wraps them. `RSTimer` is the Register-Suppression Timer: five seconds before it expires, `r1` sends
a Null-Register to ask whether the RP still wants them stopped. (In our run the first registers took
about a minute to get through: `r1` had built its `(S,G)` state before Task 1 gave it an RP.)

```show
title: The lab's tables, flag by flag
text: Step through the outputs above, from r3's shared tree to r1's register state.
simplifies: Channel 2's rows and the flag legend are left out; one column header per command.
scene: {type: terminal, host: "r3, r2 and r1", prompt: "#", from: "mcast-pim-sm, vtysh on r1, r2 and r3 (outputs above)"}
simulate:
  - caption: "Before Task 2, r3 has the any-source entry, (*,G), in on eth1, the link to the meeting point (RP). SC: sparse mode with a receiver on a connected LAN. pimreg is FRR's register interface."
    run:
      cmd: show ip mroute
      out: |
         Source  Group      Flags  Proto  Input  Output  TTL  Uptime
         *       239.1.1.1  SC     IGMP   eth1   pimreg  1    00:02:06
                            IGMP          eth3    1
      hl: {SC     IGMP   eth1: info}
  - caption: r3 already wants the source entry, (S,G), but the link back towards the source (its RPF interface) has no PIM neighbor, so the way in is Unknown and the entry not joined (NotJ).
    run:
      cmd: show ip pim upstream
      out: |
         Iif      Source        Group      State  Uptime    JoinTimer  RSTimer   KATimer   RefCnt
         eth1     *             239.1.1.1  J      00:02:06  00:00:22   --:--:--  --:--:--  1
         Unknown  192.168.1.10  239.1.1.1  NotJ   00:01:02  --:--:--   --:--:--  00:02:27  1
      hl: {NotJ: warn, "00:00:22": info}
  - caption: "After Task 2 the source entry enters on eth2, towards the source. T: on the shortest path (the SPT bit). STAR: eth3 was copied from (*,G)."
    run:
      cmd: show ip mroute
      out: " 192.168.1.10  239.1.1.1  ST     STAR   eth2   eth3    1    00:00:41"
      hl: {ST     STAR   eth2: ok}
  - caption: The check for the way back to the source (RPF) now points at r1, 10.0.3.0, on eth2, the unicast route's next hop.
    run:
      cmd: show ip rpf 192.168.1.10
      out: "(192.168.1.10, *) --- Nexthop 10.0.3.0 Interface eth2"
      hl: {Nexthop 10.0.3.0 Interface eth2: ok}
  - caption: On the RP, the (*,G) joins from r3 arrived on eth2. Each is held for the 210 s holdtime and refreshed before it runs out.
    run:
      cmd: show ip pim join
      out: |
         Interface  Address   Source  Group      State  Uptime    Expire  Prune
         eth2       10.0.2.0  *       239.1.1.1  JOIN   00:02:05  02:53   --:--
      hl: {"02:53": info}
  - caption: "On r1, RegP: r2 told it to stop tunneling packets to the RP (a Register-Stop, so register-prune), and r1 now sends them plainly. RSTimer counts down to the empty register (Null-Register) that asks again."
    run:
      cmd: show ip pim upstream
      out: |
         Iif   Source        Group      State   Uptime    JoinTimer  RSTimer   KATimer   RefCnt
         eth1  192.168.1.10  239.1.1.1  J,RegP  00:00:58  --:--:--   00:00:56  00:03:05  2
      hl: {"J,RegP": ok, "00:00:56": info}
```

## Summary

- A multicast router can't forward by destination, because a group address says nothing about where
  the receivers are. It looks back toward the source instead.
- The RPF check accepts a packet only on the interface the unicast route to the source (or the RP)
  uses. Joins leave on that same interface, toward a PIM neighbor.
- PIM is protocol independent: it borrows the unicast routes. If the best route uses an interface
  without PIM, no tree can be built there, even though pings work.
- On a shared LAN the Designated Router speaks for the hosts, and an Assert settles duplicates after
  they appear.
- In any-source multicast, receivers join the shared tree at the RP, and the source's router
  registers its first packets there until native packets arrive.
- The receiver's router may then move to the shortest-path tree. It prunes that one source off the
  shared tree only after the new path delivers.
- Joins are soft state: refreshed every 60 seconds, held for 210. A dead branch can keep receiving
  traffic until its join expires.
- When receivers name their source, SSM builds (S,G) trees only, and needs no RP, no registers and
  no shared tree.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| RPF check | Accept a packet only if it arrived on the interface that leads back to its source (or the RP) | Why multicast needs reverse path forwarding |
| RPF neighbor | The next-hop router on the RPF interface | Why multicast needs reverse path forwarding |
| Dense mode | Flood everywhere first, then prune the branches with no members | From flooding to asking first |
| Sparse mode | Nothing flows down a branch until a router with receivers sends a Join | From flooding to asking first |
| Designated Router (DR) | The router elected by Hellos to register and join on behalf of a LAN's hosts | Router roles on a LAN: DR and Assert |
| Assert | The message by which two routers forwarding the same stream onto a LAN elect one forwarder | Router roles on a LAN: DR and Assert |
| Rendezvous Point (RP) | The router address that every router in the domain agrees serves a group | Any-Source Multicast (ASM): the shared tree and registration |
| Shared tree (RPT) | The (\*,G) tree rooted at the RP | Any-Source Multicast (ASM): the shared tree and registration |
| Register | A source's packet wrapped in unicast by the first-hop router and sent to the RP | Any-Source Multicast (ASM): the shared tree and registration |
| Outgoing Interface List (OIL) | The interfaces an entry copies packets to, filled by joins and membership reports | Any-Source Multicast (ASM): the shared tree and registration |
| Soft state | State that lasts only while it is refreshed | Reading multicast state: (\*,G) and (S,G) |
| Channel | One named source and its group, with any number of subscribers | Source-Specific Multicast (SSM): skipping the RP |

## Check your understanding

1. A router receives a multicast packet from `192.168.1.10` on `eth1`, while its unicast routing table
   points to `192.168.1.0/24` out of `eth2`. What does the router do with the packet, and why?

   <details class="deeper"><summary>Answer</summary>

   It silently drops the packet, because it failed the RPF check (`eth1 != eth2`). Accepting a
   source's packets on only one interface, the one leading back to the source, guarantees that
   replicated multicast packets can never loop around redundant links.

   </details>

2. After an LHR switches from the shared tree to the shortest-path tree for `(S,G)`, why does it send a
   `Prune (S,G,rpt)` toward the RP instead of pruning `(*,G)`?

   <details class="deeper"><summary>Answer</summary>

   Pruning `(*,G)` would cut the LHR off from any *other* sources that might start sending to group `G`
   in the future. `Prune (S,G,rpt)` stops only source `S` from arriving down the shared tree while
   keeping `(*,G)` alive.

   </details>

3. What happens on an FHR after the RP replies with a `Register-Stop`? Does the FHR forget about the RP
   forever?

   <details class="deeper"><summary>Answer</summary>

   No. The FHR starts its Register-Suppression Timer (default `60 s`) and stops encapsulating data
   packets. Five seconds before the timer expires, it sends a Null-Register probe to check whether the
   RP still wants it suppressed (for example, if the RP still has no receivers or is still receiving
   native multicast).

   </details>

4. Why can a rogue sender on `232.1.1.1` not reach receivers in SSM, whereas a rogue sender on
   `239.1.1.1` can reach receivers in ASM?

   <details class="deeper"><summary>Answer</summary>

   In SSM, routers only build `(S,G)` trees for the exact source each receiver named in its IGMPv3/MLDv2
   `INCLUDE` report; nobody joined `(rogue, 232.1.1.1)`. In ASM, receivers join `(*, 239.1.1.1)` at the
   RP, which forwards packets from *any* source that registers to that group.

   </details>

## Where you'll see this

- `mcast-pim-sm`: configuring the RP, tracing Register/Join/Register-Stop, observing an RPF failure on a
  link without PIM, watching SPT switchover, and pinning a group to the shared tree.
- `mcast-pim-ssm`: building RP-free `(S,G)` trees in IPv4 and IPv6, customizing the SSM prefix list, and
  verifying that a rogue sender is dropped.
- `mcast-anycast-rp-msdp`: making the ASM rendezvous point redundant across multiple routers.
- `mcast-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Y. Dalal and R. Metcalfe, ["Reverse path forwarding of broadcast packets"](https://doi.org/10.1145/359657.359665), Communications of the ACM 21(12), December 1978: RPF as a broadcast method that reuses existing routing procedures and tables (abstract only; the claims here are limited to it) (Going deeper: reverse path forwarding, 1978)
- D. Waitzman, C. Partridge and S. Deering, ["Distance Vector Multicast Routing Protocol"](https://www.rfc-editor.org/rfc/rfc1075.html), RFC 1075, November 1988: Truncated Reverse Path Broadcasting from the source's network (Introduction)
- S. Deering, D. Estrin, D. Farinacci, V. Jacobson, C.-G. Liu and L. Wei, ["An Architecture for Wide-Area Multicast Routing"](https://doi.org/10.1145/190809.190326), ACM SIGCOMM 1994: existing schemes meant for regions where a group is widely represented; PIM proposed, soft state (abstract only; the claims here are limited to it) (Reading multicast state, Introduction)
- D. Estrin et al., ["Protocol Independent Multicast-Sparse Mode (PIM-SM): Protocol Specification"](https://www.rfc-editor.org/rfc/rfc2117.html), RFC 2117, June 1997: designed for sparse groups, independent of the unicast protocol, explicit Joins toward the RP, dense modes as "broadcast and prune" (§1, §2, §2.7) (From flooding to asking first, Introduction)
- [RFC 7761](https://www.rfc-editor.org/rfc/rfc7761.html): PIM sparse mode. §4.2 and §4.2.1: the RPF check and `SwitchToSptDesired`; §4.3.1, §4.3.2: Generation ID changes and DR election; §4.4: Register and Register-Stop; §4.5, §4.6: join suppression and prune override, and the assert comparison; §4.8: SSM joins; §4.9.1 to §4.9.5: message types, Encoded-Source format, Hello options (Holdtime, DR Priority, Generation ID, LAN Prune Delay, Address List), Register (8-byte header, N flag, checksum over the header only) and Join/Prune (S, W and R flags); §4.11: override interval 2.5 s, propagation delay 0.5 s, Assert_Time 180 s, J/P holdtime 210 s, Keepalive_Period 210 s
- [RFC 7761 §1, §2.1, §3.2, §3.6, §4.2.2, §4.3.1, §4.5.2, §4.6.5, §4.8, §4.9.5.2, §6](https://www.rfc-editor.org/rfc/rfc7761.html#section-3): status and changes since RFC 4601; the tables a router keeps; why registering stops; duplicates on shared LANs; the SPT-bit; Hellos before other messages; join expiry; the reasons behind Assert; the SSM subset; the group-set rule; forged messages
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): every forwarding router reduces the hop limit
- [RFC 5110 §2.1](https://www.rfc-editor.org/rfc/rfc5110.html#section-2.1): overview of the multicast routing protocols and their fate (DVMRP first, dense mode abandoned, CBT the basis for shared trees)
- [RFC 3973 §3](https://www.rfc-editor.org/rfc/rfc3973.html#section-3): PIM dense mode: the assumption, the flood-and-prune cycle, state refresh
- A. Ballardie, ["Core Based Trees (CBT) Multicast Routing Architecture"](https://www.rfc-editor.org/rfc/rfc2201.html#section-3.3), RFC 2201, September 1997: the state argument for shared trees (§3.3) and the decision against shortest-path trees (§4.1)
- [RFC 2362](https://www.rfc-editor.org/rfc/rfc2362.html#section-1) (June 1998) and [RFC 4601 §1](https://www.rfc-editor.org/rfc/rfc4601.html#section-1) (August 2006): the revisions of the specification
- H. Holbrook and D. Cheriton, ["IP Multicast Channels: EXPRESS Support for Large-scale Single-source Applications"](https://doi.org/10.1145/316194.316207), ACM SIGCOMM 1999: the channel model and the problems it answers (full text read)
- [RFC 3569 §2 to §5](https://www.rfc-editor.org/rfc/rfc3569.html#section-4): overview of SSM: the any-source model, its problems, what channels change; multicast topology in Multiprotocol BGP
- [RFC 8815 §3](https://www.rfc-editor.org/rfc/rfc8815.html#section-3): any-source multicast deprecated between domains, and why
- [FRR 10.4.1 source, pim_igmp.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_igmp.c) and [pim_join.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_join.c): a source named for a group outside the SSM range creates no PIM state; the RP is looked up only for any-source joins
- [Cisco Catalyst 9300, "Configuring PIM"](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_pim.html): the last-hop router joins the source's tree on the first packet by default
- [RFC 5059](https://www.rfc-editor.org/rfc/rfc5059.html): Bootstrap Router mechanism (Bootstrap and Candidate-RP-Adv messages)
- [RFC 4607](https://www.rfc-editor.org/rfc/rfc4607.html): source-specific multicast; §1: the SSM ranges and what SSM gives up; §5.2: no shared-tree state or joins in the SSM range, and agreement on the range; §8: the promise to the sender
- [RFC 3306 §6](https://www.rfc-editor.org/rfc/rfc3306.html#section-6): IPv6 SSM addresses (`ff3x::/32`)
- [RFC 4604 §2.1, §3.1, §3.5](https://www.rfc-editor.org/rfc/rfc4604.html#section-3.1): the application gets no error; routers ignore exclude-mode and older-version reports for SSM groups
- [Cisco IOS, "Source Specific Multicast (SSM) Mapping"](https://www.cisco.com/en/US/docs/ios/ipmulti/configuration/guide/imc_ssm_mapping.html): static and DNS-based mapping of IGMP version 2 reports to sources
