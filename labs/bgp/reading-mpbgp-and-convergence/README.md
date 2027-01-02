# Multiprotocol BGP, Extended Next Hop, and convergence

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the protocol separately run networks use to
tell each other which addresses they can reach. Each route travels in an UPDATE message over a
long-lived session, and each network applies its own policy to it. The BGP basics lesson,
`bgp-primer`, and the first lab, `bgp-ebgp-fundamentals-fsm-session`, tell its story.

**What this lesson is about.** The original BGP carried only Internet Protocol version 4 (IPv4)
routes, and it noticed a silent failure only when its Hold Timer ran out (Request for Comments (RFC) 4271
suggests 90 seconds). Modern BGP does far more.

- **More kinds of route.** One BGP session can carry IPv6, Virtual Private Network (VPN) routes,
  and even IPv4 routes over an IPv6-only core.
- **Faster failover.** Bidirectional Forwarding Detection (BFD), Advertisement of Multiple Paths
  (`ADD-PATH`), Graceful Restart and timer tuning shorten failover. It drops from the minutes a
  Hold Timer allows to whatever your detection timers and platform can deliver. With the labs' BFD
  settings, detection takes under a second.

This lesson covers both halves: **Multiprotocol BGP (MP-BGP)** and **BGP convergence**.

**Where Multiprotocol BGP came from.** By the late 1990s, carrying only IPv4 was a real limit. In
February 1998 Tony Bates, Ravi Chandra, Dave Katz and Yakov Rekhter opened RFC 2283 by saying that
BGP-4 could carry routing information only for IPv4, and that other network protocols, IPv6 among
them, needed it too.

Today the same extensions carry the routes of the provider VPNs in the Multiprotocol Label
Switching (MPLS) modules, as the VPN-IPv4 address family
([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)), and Ethernet VPN (EVPN)
routes, as their own address family
([RFC 7432 §7](https://www.rfc-editor.org/rfc/rfc7432.html#section-7)).

**Where BFD came from.** The authors of BFD, Dave Katz and Dave Ward, started from a gap in the
hardware. Synchronous Optical Network (SONET) links raise an alarm quickly when they break; Ethernet
has no such signal. Routing protocols were left with their own hellos, which took a second at best,
a long time at gigabit rates. Each protocol could have grown a faster hello of its own. They chose
one small protocol for any medium and any client instead, and meant it to run in the forwarding
hardware where possible, so that it tests the path packets really take ([RFC 5880
§1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1),
[§2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2)).

**How slow convergence was.** Craig Labovitz and colleagues injected route faults for
two years and reported in 2000 that failover between networks averaged three minutes, with much of
the delay traced to vendors' choices and unclear wording in the specification ([Labovitz et al.,
2000](http://conferences.sigcomm.org/sigcomm/2000/conf/paper/sigcomm2000-5-2.pdf)).

**Where this lesson fits.** It follows `bgp-reading-policy-and-communities` and the policy labs, and
it is the reading behind the last two series: the IPv6 and MP-BGP labs
(`bgp-ipv6-mpbgp-mpbgp-ipv6`, `bgp-ipv6-mpbgp-extended-nexthop`,
`bgp-ipv6-mpbgp-ipv4-over-ipv6-core`) and the convergence labs (`bgp-convergence-bfd`,
`bgp-convergence-add-path`, `bgp-convergence-graceful-restart-mrai`,
`bgp-convergence-route-flap-damping`). The module ends with `bgp-troubleshooting`.

## Before you start

This reading assumes the two earlier readings on BGP sessions and on internal BGP with best-path
selection. You should know:

- how a session comes up with opening messages, stays up with KEEPALIVE messages, and carries routes in
  UPDATE messages;
- what a route reflector does, and how a router chooses one best path;
- which tables a router keeps: the routes received from each peer (Adj-RIB-In), the routes it chose
  (Loc-RIB), and the routes it forwards with, the Forwarding Information Base (FIB).

## Multiprotocol BGP (RFC 4760): carrying any address family

Original BGP-4 (RFC 4271) hard-coded IPv4 into the `UPDATE` packet: the
`NEXT_HOP` attribute is fixed at 4 bytes, and the Network Layer Reachability Information (NLRI)
and Withdrawn Routes fields hold only IPv4 prefixes.

RFC 2283 was written in 1998 to lift that limit (the Introduction has the story). Only two things needed to
change: a route's prefixes and its next hop had to say which protocol they belonged to.

The harder question was how to add this to a protocol already running across the Internet
without breaking it. The authors' answer was two new attributes, `MP_REACH_NLRI` and `MP_UNREACH_NLRI`, both optional
and non-transitive. A router that doesn't understand them ignores them and doesn't pass them on,
so nothing breaks while the rest of the network catches up. **Carry other protocols' routes in
new optional attributes that older routers simply skip, instead of changing BGP's message
format.** RFC 4760 is today's version of that design, described next.

Why two attributes and not one? A next hop only means something next to
destinations you can reach. For a withdrawn route it is meaningless. So the next hop moved in with
the reachable prefixes, and withdrawals got an attribute of their own ([RFC 4760
§1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1)).

```show
title: New attributes that old routers skip
text: Step through one UPDATE carrying an IPv4 route and an IPv6 route, crossing a router that only speaks BGP-4.
simplifies: Three routers with every session up. Today routers first agree on families with the Multiprotocol Capability, so r1 would not send IPv6 to r2 at all; RFC 2283 relied on r2 ignoring it.
stage:
  nodes:
    r1: {at: [60, 150], label: multiprotocol}
    r2: {at: [320, 40], label: IPv4-only BGP-4}
    r3: {at: [580, 150], label: multiprotocol}
  links: [r1-r2, r2-r3, r1-r3]
tables:
  "what each router learns":
    columns: [router, IPv4 route, IPv6 route]
    rows: []
simulate:
  - caption: r1 sends one UPDATE. Its IPv4 route sits in the usual fields; its IPv6 route is in the new MP_REACH_NLRI attribute.
    send: [{from: r1, to: r2, label: "UPDATE: IPv4 + MP_REACH_NLRI", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, MP_REACH_NLRI: "AFI 2: 2001:db8:1::/48"}, tag: [MP_REACH_NLRI]}]
  - caption: r2 only knows BGP-4. MP_REACH_NLRI is optional, so r2 ignores it and keeps the IPv4 route. The session stays up.
    tables: {"what each router learns": {set: [[r2, used, ignored]]}}
    ports: {r2:r1: {text: skips attribute, tone: warn}}
  - caption: The attribute is also non-transitive, so r2 passes on only the IPv4 route. Nothing unknown leaks further.
    send: [{from: r2, to: r3, label: "UPDATE: IPv4 only", color: "#868e96"}]
  - caption: r3 understands MP_REACH_NLRI and learns the IPv6 route over its own session with r1. RFC 2283 (February 1998) let networks add IPv6 one router at a time; RFC 4760 carries it today.
    send: [{from: r1, to: r3, label: "UPDATE: IPv4 + MP_REACH_NLRI", color: "#2b8a3e"}]
    tables: {"what each router learns": {set: [[r3, used, used]]}}
```

**MP-BGP (RFC 4760)** extends BGP without changing its state machine or decision process, using
three wire elements:

1. **Multiprotocol Capability (Code `1`, RFC 5492):** Carried in `OPEN`, listing each supported
   **(Address Family Identifier (AFI), Subsequent Address Family Identifier (SAFI))** pair. Common
   pairs are `(1, 1)` for IPv4 unicast, `(2, 1)` for IPv6 unicast, `(1, 128)` for Multiprotocol
   Label Switching (MPLS) Virtual Private Network (VPN) routes over IPv4, which RFC 4364 calls
   VPN-IPv4 (often shortened to VPNv4), and `(25, 70)` for Ethernet Virtual Private Network (EVPN).
2. **`MP_REACH_NLRI` (Attribute Type `14`, optional non-transitive):** Replaces both `NEXT_HOP` and
   the IPv4 NLRI section. It carries `AFI`, `SAFI`, variable-length `Next Hop`, and the list of
   reachable prefixes for that family.
3. **`MP_UNREACH_NLRI` (Attribute Type `15`, optional non-transitive):** Replaces Withdrawn Routes
   for that `(AFI, SAFI)`.

```figure
type: header
title: MP_REACH_NLRI attribute value
note: "Layout from RFC 4760 §3."
fields:
  - {name: Address Family Identifier, short: AFI, bits: 16, about: "Which network protocol the prefixes belong to (1 IPv4, 2 IPv6)"}
  - {name: Subsequent Address Family Identifier, short: SAFI, bits: 8, about: "Which kind of routes within that family (1 unicast)"}
  - {name: Next Hop Length, bits: 8, about: "Length in bytes of the next hop address"}
  - {name: Next Hop, bits: var, highlight: true, about: "Address of the router to forward to"}
  - {name: Reserved, bits: 8, value: 0, about: "Was the SNPA count; sent as zero and ignored"}
  - {name: Network Layer Reachability Information, short: NLRI, bits: var, about: "The prefixes announced for this family"}
```

Even on an IPv6-only router with zero IPv4 interfaces, `OPEN` still requires a 32-bit **BGP
Identifier** (router ID, RFC 6286), formatted as an unsigned 32-bit integer (typically written
like `10.255.0.1`).

```show
title: Negotiating families, then using MP_REACH_NLRI
text: Step through r1 and r2 agreeing which address families their one IPv6 session carries, from a capture of the extended-nexthop lab.
simplifies: The session resets that start each OPEN, TCP segments and KEEPALIVEs are left out. r1 is SR Linux, r2 FRR; only IPv4 and IPv6 unicast are shown.
scene:
  type: ladder
  from: "bgp-ipv6-mpbgp-extended-nexthop, VM run of Task 1, capture on r1 e1-1"
  parties: [{r1: "r1 (AS 65001)"}, {r2: "r2 (AS 65002)"}]
tables:
  "Session r1–r2":
    columns: ["(AFI, SAFI)", r1 offers, r2 offers, in use]
    rows:
      - ["(1, 1) IPv4 unicast", "-", "-", "-"]
      - ["(2, 1) IPv6 unicast", "-", "-", "-"]
simulate:
  - caption: "Each OPEN lists a Multiprotocol capability for every (AFI, SAFI) pair the router wants. r1, already reconfigured, offers IPv4 and IPv6 unicast. r2 still offers only IPv6, so only IPv6 is in use."
    send:
      - {from: r1, to: r2, label: "OPEN: MP (1,1) (2,1)", time: "+46.0 ms", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "OPEN: MP (2,1)", time: "+46.9 ms", color: "#1c7ed6"}
    tables: {"Session r1–r2": {set: [["(1, 1) IPv4 unicast", "yes", "no", "no"], ["(2, 1) IPv6 unicast", "yes", "yes", "yes"]]}}
  - caption: "A family can only be added by a new OPEN. When r2's configuration lands it resets the session, and its new OPEN lists both families. Now both are in use on the one session."
    send:
      - {from: r1, to: r2, label: "OPEN: MP (1,1) (2,1)", time: "+182.6 ms", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "OPEN: MP (1,1) (2,1)", time: "+182.8 ms", color: "#1c7ed6"}
    tables: {"Session r1–r2": {set: [["(1, 1) IPv4 unicast", "yes", "yes", "yes"]]}}
  - caption: "IPv6 routes don't fit the old IPv4-only fields, so they travel in an MP_REACH_NLRI attribute that names AFI 2, SAFI 1 and carries a 16-byte IPv6 next hop."
    send: [{from: r2, to: r1, label: "MP_REACH (2,1), NH 2001:db8:0:1::1", time: "+1.34 s", color: "#2b8a3e"}]
  - caption: "MP_REACH_NLRI can even carry IPv4 routes with an IPv6 next hop (RFC 8950): r1 sends 192.168.1.0/24 under (1,1) with next hop 2001:db8:0:1::. Withdrawals use MP_UNREACH_NLRI the same way. The state machine and best-path rules are unchanged; only the packaging is new."
    send: [{from: r1, to: r2, label: "MP_REACH (1,1) 192.168.1.0/24, NH v6", time: "+3.94 s", color: "#2b8a3e"}]
```

```quiz
question: "r1 offers IPv4 unicast and IPv6 unicast in its OPEN; r2 offers only IPv4 unicast. What happens?"
choices:
  - text: "The session fails with a NOTIFICATION"
    why: "Families are negotiated: only the ones both offer are used. A missing optional family doesn't stop the session."
  - text: "The session comes up and carries IPv4 unicast only"
    correct: true
    why: "The usable families are those both sides list, here only (1, 1). r1 must not send IPv6 routes on this session."
  - text: "The session comes up and r2 learns IPv6 from r1 anyway"
    why: "r2 never agreed to IPv6, so it has no way to accept those routes on this session."
```

<details class="deeper"><summary>Going deeper: what RFC 2283 changed, and what came after</summary>

They found only
three IPv4-specific pieces in BGP-4: the `NEXT_HOP` attribute, the `AGGREGATOR` attribute and the
NLRI. Only two needed to change: a route's prefixes and its next hop had to say which protocol
they belonged to. The same document let a route be marked for unicast, for multicast or for both
(the Subsequent Address Family Identifier, SAFI), so a network could keep separate routes for multicast traffic.

Later editions tidied the design. RFC
2283 could pack several families into one attribute; RFC 4760 allows one family per attribute, and
has peers announce in advance which families they speak ([RFC 4760
§11](https://www.rfc-editor.org/rfc/rfc4760.html#section-11)).

</details>

<details class="deeper"><summary>Going deeper: MP_REACH_NLRI byte by byte</summary>

`MP_REACH_NLRI` is an ordinary path attribute whose value has its own small structure (RFC 4760 §3):

| Field | Size | Example: IPv6 unicast, `2001:db8:2::/48` |
| --- | --- | --- |
| AFI | 2 bytes | `00 02` (IPv6) |
| SAFI | 1 byte | `01` (unicast) |
| Length of Next Hop | 1 byte | `10` (16) or `20` (32, global + link-local) |
| Next Hop | 16 or 32 bytes | the global address, then, on a shared link, the `fe80::` address |
| Reserved | 1 byte | `00`: must be zero, ignored on receipt (RFC 4760 §3) |
| NLRI | variable | `30 20 01 0d b8 00 02`: length 48 bits, then 6 prefix bytes |

With a 32-byte next hop, the value is 2 + 1 + 1 + 32 + 1 + 7 = 44 bytes. The attribute header in
front is flags `0x80` (optional, non-transitive; `0x90` if the extended-length bit is set), type
`14`, then the length.

Three rules that explain real behavior:

- **A family is exchanged only if both sides listed it in `OPEN` (RFC 4760 §8).** If one side
  offers IPv6 unicast and the other doesn't, the session can still come up. It carries only the
  families both offered, so an IPv6 BGP session can be `Established` with nothing in it.
- **The `NEXT_HOP` attribute is not used for multiprotocol routes.** An `UPDATE` whose only routes
  are in `MP_REACH_NLRI` should not carry `NEXT_HOP`, and a receiver ignores it if present
  (RFC 4760 §3). The next hop is the one inside `MP_REACH_NLRI`.
- **A broken `MP_REACH_NLRI` is serious.** When its next-hop length doesn't fit the address family,
  the receiver can't safely find where the prefixes start. So RFC 7606 §7.11 says to reset the
  session or disable that address family. The gentler treat-as-withdraw used for most attribute
  errors isn't enough here.

</details>

### RFC 2545 IPv6 next hops and RFC 8950 Extended Next Hop

On a shared IPv6 subnet, **RFC 2545 §3** has a BGP speaker, such as an external BGP (eBGP) one
peering with another network, encode a **32-byte** Next Hop inside `MP_REACH_NLRI`. That is the 16-byte global
unicast address **plus** the 16-byte link-local address (`fe80::...`). FRRouting (FRR) sends both
and installs the link-local address in its FIB. In the
`bgp-ipv6-mpbgp-extended-nexthop` lab, Nokia SR Linux sent only the 16-byte global address to its
globally addressed peer.

Why would a route need two next hops? An IPv6 router must have a link-local next hop for every
directly connected route. But link-local addresses don't suit BGP's own next-hop rules. So BGP always
sends the global address, and adds the link-local one if, and only if, the sender shares a common
subnet with both the next hop and the peer ([RFC 2545
§2](https://www.rfc-editor.org/rfc/rfc2545.html#section-2),
[§3](https://www.rfc-editor.org/rfc/rfc2545.html#section-3)).

Now ask: what if your backbone is **IPv6-only**, yet edge customers still speak IPv4? You could
give every core link an IPv4 `/31` subnet, or wrap packets in tunnels. **RFC 8950** (obsoleting
RFC 5549) avoids both. It adds **Extended Next Hop Encoding (Capability Code `5`)** in `OPEN`. With
it, peers say that `(NLRI AFI=1, SAFI=1)` may carry a `(Next Hop AFI=2)` IPv6 address inside
`MP_REACH_NLRI`. The capability is there so that peers find out before they send, and a network can
change over gradually, with no single switch-over day for everyone ([RFC 8950
§1](https://www.rfc-editor.org/rfc/rfc8950.html#section-1)).

```mermaid
flowchart TD
  PKT["IPv4 packet to 192.168.2.10"] --> FIB["IPv4 FIB entry:<br/>via IPv6 next hop"]
  FIB --> ND["IPv6 Neighbor Discovery<br/>resolves next hop to MAC"]
  ND --> WIRE["Plain Ethernet (0x0800) + IPv4<br/>(no tunnel header)"]
```

There is **zero encapsulation** on the wire. Here is what the router does:

1. It looks up the IPv4 destination in its IPv4 FIB and gets an IPv6 next hop.
2. It uses IPv6 Neighbor Discovery (ND) instead of Address Resolution Protocol (ARP) to learn the
   neighbor's Media Access Control (MAC) address, because the next hop is an IPv6 address
   ([RFC 4861 §1](https://www.rfc-editor.org/rfc/rfc4861.html#section-1)).
3. It sends an ordinary Ethernet (`0x0800`) + IPv4 frame.

A transit router with no IPv4 interface address may still have to send an Internet Control Message
Protocol (ICMP) Time Exceeded or Fragmentation Needed error, and that error needs an IPv4 source
address. On the Linux routers in the labs, the traceroute shows each one answering from its IPv4
loopback address (Linux's choice of ICMP error source is described in the [kernel ip-sysctl
documentation](https://docs.kernel.org/networking/ip-sysctl.html)).

```show
title: An IPv4 route with an IPv6 next hop
text: Step through an IPv4 customer route crossing an IPv6-only link between r1 and r2.
simplifies: The r1–r2 link has only IPv6 addresses; ce1 and ce2 are IPv4 customers, and only one direction is shown.
stage:
  nodes:
    ce1: {at: [40, 130], label: "192.168.1.10"}
    r1: {at: [200, 130], label: "2001:db8::1"}
    r2: {at: [360, 130], label: "2001:db8::2"}
    ce2: {at: [520, 130], label: "192.168.2.10"}
  links: [ce1-r1, {r1-r2: IPv6 only}, r2-ce2]
tables:
  "r1: IPv4 FIB":
    columns: [prefix, next hop]
    rows: []
simulate:
  - caption: In their OPEN messages, r1 and r2 both send the Extended Next Hop capability, saying IPv4 unicast routes may carry an IPv6 next hop.
    send:
      - {from: r1, to: r2, label: "OPEN ext-nexthop", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "OPEN ext-nexthop", color: "#1c7ed6"}
  - caption: r2 announces 192.168.2.0/24, an IPv4 prefix, with next hop 2001:db8::2 inside MP_REACH_NLRI.
    send: [{from: r2, to: r1, label: "IPv4 192.168.2.0/24 NH v6", color: "#2b8a3e"}]
    tables: {"r1: IPv4 FIB": {set: [["192.168.2.0/24", "2001:db8::2"]]}}
  - caption: To forward, r1 needs r2's MAC address. It asks with IPv6 Neighbor Discovery, not ARP, because the next hop is IPv6.
    send:
      - {from: r1, to: r2, label: "Neighbor Solicitation", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "Neighbor Advertisement", color: "#1c7ed6", at: 0.6}
  - caption: ce1's IPv4 packet crosses as plain Ethernet plus IPv4, EtherType 0x0800. There is no tunnel header; IPv6 only supplied the neighbor's MAC address.
    send: [{path: [ce1, r1, r2, ce2], label: "IPv4 dst 192.168.2.10", color: "#e8590c"}]
```

```quiz
question: "With RFC 8950, an IPv4 packet crosses an IPv6-only link. What is actually on the wire?"
choices:
  - text: "The IPv4 packet wrapped inside an IPv6 header"
    why: "That would be a tunnel. Extended Next Hop needs no encapsulation at all."
  - text: "An ordinary Ethernet frame carrying the IPv4 packet, sent to a MAC address learned with IPv6 Neighbor Discovery"
    correct: true
    why: "The IPv6 next hop is only used to find the neighbor's MAC address. The packet itself stays plain IPv4."
  - text: "An IPv6 packet whose addresses were translated from IPv4"
    why: "No translation happens. The source and destination addresses are still the original IPv4 ones."
```

<details class="deeper"><summary>Going deeper: where the two next hops and Extended Next Hop came from</summary>

In 1999 Pedro Marques and Francis Dupont, the authors of RFC
2545, started from IPv6 address scope. Companion IPv6 specifications say that only a link-local
address can be used in Internet Control Message Protocol (ICMP) Redirect messages, and in some routing protocols as a next hop
([RFC 2545 §2](https://www.rfc-editor.org/rfc/rfc2545.html#section-2)).

Network operators had islands of one protocol separated by a core that
ran only the other ([RFC 4925](https://www.rfc-editor.org/rfc/rfc4925.html#section-1), July 2007).
One direction was easy: an IPv4 next hop fits inside an IPv6 address field. The other wasn't,
because 16 bytes don't fit into 4. RFC 5549 (May 2009), by Francois Le Faucheur and Eric Rosen, let
the next hop's length say which kind it is.

RFC 8950 (November 2020) made two changes. RFC 5549 described the next hop of a VPN route as a bare
IPv6 address, while the implementations in use wrote it as a VPN address, 24 or 48 bytes long. The
new RFC follows the implementations, and adds multicast VPN routes. Plain IPv4 routes, as in the
labs, didn't change ([RFC 8950 §2](https://www.rfc-editor.org/rfc/rfc8950.html#section-2)).

</details>

## Fast failure detection: BFD for BGP

Picture a fiber that goes dark behind an optical switch, while the router's own port stays lit.
Left to itself, BGP detects a silent failure like that only when its Hold Timer expires: 90 seconds
on SR Linux, 180 seconds on FRR `traditional`. You could tighten BGP's own KEEPALIVE and Hold
timers, which travel over the Transmission Control Protocol (TCP) session.

But RFC 4271 sets a floor:
a Hold Time of at least three seconds (zero is also allowed, and turns the check off), and no more than one KEEPALIVE per second ([RFC 4271
§4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2),
[§4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4)). RFC 5880 says the hellos of
routing protocols detect failure no better than about a second.

**BFD** separates liveness from routing (RFC 5880, with RFC 5881 for single-hop IP and RFC 5882 for
clients such as BGP). A lightweight daemon sends tiny heartbeats on User Datagram Protocol (UDP)
port **3784**. On a single hop they carry a Time to Live (TTL) of `255`, which blocks off-link
spoofing.

Detection time equals `receive-interval × detect-multiplier`. With FRR's default
`300 ms × 3`, BFD notices a dead peer in **`900 ms`**. It then tells BGP at once to tear down the
session and withdraw routes.

BFD was designed as one small protocol for any medium and any client. It is meant to run in the
forwarding hardware where possible, so that it tests the path packets really take ([RFC 5880
§2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2)).

BFD only reports; the protocol that asked decides what to do. That matters for BGP. An eBGP session
on a direct link should react at once. An internal BGP (iBGP) session usually shouldn't use BFD at
all if the Interior Gateway Protocol (IGP) underneath already does: the IGP will route around the
failure by itself, and restarting a BGP session is expensive. RFC 5882's general rule is to let the
lowest protocol in the stack listen to BFD ([RFC 5882
§4.4](https://www.rfc-editor.org/rfc/rfc5882.html#section-4.4),
[§10.2](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.2)).

```show
title: BFD notices a silent failure in under a second
text: Step through a fiber failure behind an optical switch, with and without BFD.
simplifies: The switch keeps r1's port lit after the far side fails; BFD timers are FRR's defaults, 300 ms × 3.
stage:
  nodes:
    r1: {at: [60, 130]}
    sw: {at: [260, 130], kind: switch, label: optical switch}
    r2: {at: [460, 130]}
  links: [r1-sw, sw-r2]
start:
  ports: {r1:sw: {text: "BGP + BFD up", tone: ok}}
simulate:
  - caption: r1 and r2 exchange BFD packets every 300 ms on UDP port 3784, independent of BGP's own KEEPALIVEs.
    send:
      - {path: [r1, sw, r2], label: BFD, color: "#1c7ed6"}
      - {path: [r2, sw, r1], label: BFD, color: "#1c7ed6", at: 0.3}
  - caption: The fiber between the switch and r2 breaks. r1's own port stays lit, so r1 sees no link-down event.
    links: {sw:r2: down}
    ports: {r1:sw: {text: "carrier still up", tone: warn}}
  - caption: Three BFD intervals pass with nothing received, 900 ms in all. BFD declares r2 Down and tells BGP at once.
    send: [{path: [r1, sw, r2], label: BFD, color: "#1c7ed6", drop: "fiber cut"}]
    ports: {r1:sw: {text: "BFD down 0.9 s", tone: bad}}
  - caption: BGP tears the session down and withdraws r2's routes. Without BFD, r1 would have kept forwarding into the dead link until the 90-second hold time ran out.
    ports: {r1:sw: {text: "BGP down", tone: bad}}
```

The same comparison, timed in a throwaway run of the BFD lab (FRR 10.4.1 on `pe2`, BFD at 300 ms × 3, hold time 180 s):

```show
title: BFD against the hold timer, measured
text: A silent failure on the bgp-convergence-bfd lab's pe2–ce link, made with tc netem, once without BFD and once with it.
simplifies: Times count from the start of the loss and are rounded. The lab's sessions carry timers 60 180 on each BFD neighbor, which FRR 10.4.1 needs for BFD to close the session at once.
scene:
  type: lanes
  from: "throwaway run of bgp-convergence-bfd, netem loss on pe2 eth3 and ce eth1"
  lanes: [{hold: Hold timer only}, {bfd: BFD 300 ms x 3}]
  slots: [{t0: "0 s"}, {t1: "about 1 s"}, {t2: "+158 s"}]
simulate:
  - caption: "The link goes silent; both ports stay up. Both detectors start counting."
    pins: {now: t0}
    mark: {hold.t0: {text: counting, tone: muted}, bfd.t0: {text: counting, tone: muted}}
  - caption: "BFD declares the peer down within 0.74 s, BGP closes the session, and the withdrawal reaches the route reflector at +1.02 s."
    pins: {now: t1}
    mark: {bfd.t1: {text: "session closed", tone: ok}, hold.t1: {text: "still Established", tone: warn}}
  - caption: "Without BFD, the hold timer expires at +158 s: 180 s after the last KEEPALIVE, which arrived about 22 s before the failure. More than two and a half minutes of black-holed traffic."
    pins: {now: t2}
    mark: {hold.t2: {text: Hold Timer Expired, tone: bad}}
```

```quiz
question: "BFD runs with a 300 ms receive interval and a detect multiplier of 3. How long until r1 declares a silent peer down?"
choices:
  - text: "300 ms"
    why: "One missed packet isn't enough; BFD waits for the multiplier's worth of intervals."
  - text: "900 ms"
    correct: true
    why: "Detection time is receive interval × multiplier, 300 ms × 3."
  - text: "90 seconds"
    why: "That's BGP's hold time on SR Linux, which BFD is there to beat."
```

```quiz
question: "Why use BFD rather than setting BGP KEEPALIVEs to 100 ms?"
choices:
  - text: "BGP doesn't allow it: no more than one KEEPALIVE per second, and a hold time of at least 3 seconds (or zero, which turns the check off). BFD is a separate check without that floor"
    correct: true
    why: "RFC 4271 §4.2 and §4.4 set both limits. BFD negotiates its own intervals, 300 ms in these labs."
  - text: "KEEPALIVEs travel over TCP, so they can't be lost"
    why: "TCP resends lost data, but on a dead path nothing arrives at all. That is why the hold timer exists."
  - text: "KEEPALIVEs can't detect a failed fiber"
    why: "They can, but only after the hold time, which is far too slow."
```

<details class="deeper"><summary>Going deeper: the BFD control packet and its three-way handshake</summary>

A BFD control packet is a UDP datagram with a 24-byte body (RFC 5880 §4.1):

| Field | Size | Meaning |
| --- | --- | --- |
| Version, Diagnostic | 3 + 5 bits | Version `1`; why the last session went down (`1` detection time expired, `3` neighbor signaled down, `7` administratively down) |
| State, flags | 2 + 6 bits | `AdminDown`, `Down`, `Init`, `Up`; Poll, Final, Control Plane Independent (C), Authentication, Demand, Multipoint |
| Detect Mult | 1 byte | How many missed packets mean "dead" |
| Length | 1 byte | `24` without authentication |
| My Discriminator, Your Discriminator | 4 + 4 bytes | Session IDs, so many sessions can share one address pair |
| Desired Min TX, Required Min RX, Required Min Echo RX | 4 + 4 + 4 bytes | Intervals in microseconds |

The session comes up with a three-way handshake (RFC 5880 §6.2). Both ends start in `Down`. A
router in `Down` that hears `Down` moves to `Init`; a router that hears `Init` moves to `Up`, and a
router already in Init also moves to Up when it hears `Up`. So each side knows the other can hear it before it declares the session up, which catches
one-way links.

Timers are negotiated, not copied. Each side sends at the slower of its own Desired Min TX and the
other side's Required Min RX. The detection time on one side is the **other** side's Detect Mult ×
that agreed interval (§6.8.4).

If one router asks for 300 ms and the other insists on 1 s, both use
1 s. While the session isn't `Up`, packets go out no faster than once a second (§6.8.3).

Ports (RFC 5881, RFC 5883): `3784` single-hop control, `3785` echo, `4784` multi-hop. Single-hop
packets are sent with TTL 255 and dropped if they arrive with less, so they can't come from off the
link.

How low you can set the timers safely depends on where BFD runs. RFC 5880 §2 says BFD may run in
the control engine, but that can miss some failures; it is meant to run in the forwarding engine
where the system separates the two. BFD in the forwarding plane can keep running through
control-plane disruptions (RFC 5880 §4.1, C bit).

The RFCs give no safe minimum, so check the
vendor's documented minimum for your platform. One further point is this lesson's own reasoning, not
the RFC's: a software daemon shares the Central Processing Unit (CPU) with everything else on the
box. The labs use FRR's software defaults (300 ms, multiplier 3, per the FRR BFD
documentation).

</details>

## Route-Reflector path hiding and ADD-PATH (RFC 7911)

Standard BGP (RFC 4271) identifies every route in an `UPDATE` solely by its prefix. If a Route
Reflector (RR) sends a second `UPDATE` for `192.168.2.0/24` to a client, the client overwrites the
first path.

Therefore an RR can advertise **only its single best path** to each client, hiding
every backup exit. If that exit fails, clients must wait for the RR to learn of the failure,
recompute best path, and flood a new `UPDATE`. And clients can never run Equal-Cost Multi-Path
(ECMP) across hidden exits.

**`ADD-PATH` (RFC 7911)** fixes path hiding by negotiating **Capability Code `69`** in `OPEN`
(advertising send, receive, or both per AFI/SAFI) and prepending a 4-byte **Path Identifier
(`Path-ID`)** to every NLRI on the wire:

```figure
type: header
title: One ADD-PATH NLRI entry
note: "Layout from RFC 7911 §3."
fields:
  - {name: Path Identifier, bits: 32, highlight: true, about: "Number that tells apart several paths to the same prefix"}
  - {name: Length, bits: 8, about: "Prefix length in bits"}
  - {name: Prefix, bits: var, about: "The prefix itself, padded to a whole number of bytes"}
```

```mermaid
flowchart LR
  PE2["pe2 (.2)"] -->|"192.168.2.0/24"| RR["rr1 (ADD-PATH tx)"]
  PE3["pe3 (.3)"] -->|"192.168.2.0/24"| RR
  RR -->|"Path-ID 1: NH=.2<br/>Path-ID 2: NH=.3"| PE1["pe1 (ADD-PATH rx)<br/>2-way ECMP"]
```

`(Path-ID 1, 192.168.2.0/24)` and `(Path-ID 2, 192.168.2.0/24)` have distinct keys. So `pe1` keeps
both paths in `Adj-RIB-In`. It installs both in its FIB for ECMP, or pre-programs a backup next hop
for Prefix Independent Convergence (PIC) Edge. When it learns one exit is gone, it fails over
locally, without waiting for `rr1`.

Faster failover wasn't the only motive. A reflector that hides paths leaves routers in one network
choosing from different sets, and in some designs their choices upset each other forever: the route
never stops oscillating. The Multi-Exit Discriminator (MED), a neighbor's hint about which entry it prefers, played a part in virtually all known
cases. A reflector that sends every path gives its clients the same view as a full mesh, which cures
it ([RFC 7964 §1](https://www.rfc-editor.org/rfc/rfc7964.html#section-1)).

The price is memory and
updates, so RFC 7964 also describes a smaller set: the best path from each neighboring network.

```show
title: The reflector hides a path, and ADD-PATH shows both
text: Step through rr1 telling pe1 about two exits for 192.168.2.0/24.
simplifies: Three PEs and one reflector; IGP and next-hop resolution are assumed to work.
stage:
  nodes:
    pe1: {at: [40, 130], label: "client"}
    rr1: {at: [250, 130], label: "route reflector"}
    pe2: {at: [460, 40], label: "exit .2"}
    pe3: {at: [460, 220], label: "exit .3"}
  links: [pe1-rr1, rr1-pe2, rr1-pe3]
tables:
  "pe1: paths to 192.168.2.0/24":
    columns: [Path-ID, NEXT_HOP]
    rows: []
simulate:
  - caption: pe2 and pe3 both announce 192.168.2.0/24 to rr1.
    send:
      - {from: pe2, to: rr1, label: "NH .2", color: "#2b8a3e"}
      - {from: pe3, to: rr1, label: "NH .3", color: "#2b8a3e"}
  - caption: Without ADD-PATH, a second UPDATE for the same prefix would overwrite the first, so rr1 sends pe1 only its best path. The exit via pe3 is hidden.
    send: [{from: rr1, to: pe1, label: "NH .2 (best only)", color: "#2b8a3e"}]
    tables: {"pe1: paths to 192.168.2.0/24": {set: [[only, "10.255.0.2"]]}}
  - caption: With ADD-PATH negotiated, each path gets its own Path Identifier, so both can be sent and both kept.
    send:
      - {from: rr1, to: pe1, label: "Path-ID 1 NH .2", color: "#2b8a3e"}
      - {from: rr1, to: pe1, label: "Path-ID 2 NH .3", color: "#2b8a3e", at: 0.4}
    tables: {"pe1: paths to 192.168.2.0/24": {set: [["1", "10.255.0.2"], ["2", "10.255.0.3"]], del: [only]}}
  - caption: pe2 fails. pe1 already holds the path via pe3, so it switches locally without waiting for rr1 to recompute and send a new UPDATE.
    links: {rr1:pe2: down}
    tables: {"pe1: paths to 192.168.2.0/24": {del: ["1"]}}
```

```quiz
question: "Two PEs announce 192.168.2.0/24 to a route reflector without ADD-PATH. How many paths does a client receive?"
choices:
  - text: "Two, one from each PE"
    why: "Without Path Identifiers, a second UPDATE for the same prefix replaces the first, so the reflector sends just one."
  - text: "One, the reflector's best path"
    correct: true
    why: "That's path hiding: the backup exit is invisible to clients until the best one fails and the reflector reconverges."
  - text: "None, because reflectors don't pass on routes with two exits"
    why: "The reflector passes on its best path as usual."
```

<details class="deeper"><summary>Going deeper: ADD-PATH negotiation and what to send</summary>

The ADD-PATH capability (code `69`, RFC 7911 §4) is a list of 4-byte entries: AFI (2 bytes), SAFI (1 byte) and Send/Receive (1 byte: `1` receive, `2` send, `3` both). Path IDs flow in one direction only when that side said "send" and the other side said "receive" for the same AFI/SAFI. So `rr1` (send) and `pe1` (receive) is enough for this lab; the reverse direction keeps plain NLRI.

Once negotiated, **every** NLRI in that family carries the 4-byte Path ID, withdrawals included: to withdraw one path the sender names its Path ID. The ID means something only on that session. `pe1` must not compare `rr1`'s Path ID 1 with anyone else's.

ADD-PATH says how to carry several paths but not which ones. RFC 7964 discusses sending all paths (§3) or the best path per neighboring Autonomous System (AS) (§4), and FRR also offers the best N (`addpath-tx-best-selected`). FRR's `addpath-tx-all-paths` (used in the labs) sends every path. Each extra path costs memory and `UPDATE` traffic on the reflector and every client.

</details>

## Graceful Restart (RFC 4724) and Minimum Route Advertisement Interval (MRAI)

**Graceful Restart (GR, RFC 4724)** helps a router restart its BGP control plane (for example for a
software upgrade, on a router whose hardware forwarding plane keeps forwarding packets) without
its peers treating the restart as a failure. In `OPEN`, peers
negotiate **Capability Code `64`** carrying a 12-bit **`Restart Time`** and a per-AFI/SAFI
**Forwarding State (`F`) bit** indicating whether the forwarding table survived the restart.

When the restarting router's TCP session drops, a **helper** neighbor does **not** flush its
routes immediately. Instead, it marks them **`stale`** and keeps forwarding for up to `Restart
Time` seconds. Once BGP reconnects, the restarting router re-sends its table and finishes with an
empty `UPDATE` — the **End-of-RIB (EoR)** marker — signaling the helper to delete any stale route
that was not refreshed.

Why go to this trouble? Without it, a restart looks like a failure and then a recovery. Peers
recompute their routes and send updates, and the churn can spread across multiple routing domains ([RFC 4724
§1](https://www.rfc-editor.org/rfc/rfc4724.html#section-1)). GR trades that churn for a risk. It
assumes the restarting router's forwarding plane survives, and that little else changes meanwhile.
If routes do change, the restarting router keeps forwarding on old information, which can cause
loops or black holes until BGP catches up ([RFC 4724
§6](https://www.rfc-editor.org/rfc/rfc4724.html#section-6)).

Notice the tension with BFD: BFD tears down sessions in under a second, while GR wants to keep
forwarding across a control-plane restart. **RFC 5882 §4.3** resolves this with BFD's **Control
Plane Independent (`C`) bit**:

- If BFD runs in hardware (`C = 1`) and stays `Up` while BGP's TCP session drops, the neighbor
  knows the data plane is alive and keeps honoring Graceful Restart.
- If BFD goes `Down`, the fiber is actually broken, and RFC 5882 §4.3.1 says the Graceful Restart
  in progress should be aborted, so the neighbor stops using the stale routes. (That rule assumes
  BFD's C bit is set in both directions.)

**Minimum Route Advertisement Interval (MRAI, RFC 4271 §9.2.1.1)** paces how often a router sends
updates for the same prefix to a peer. RFC 4271 §10 suggested `30` seconds for eBGP (the RFC gives no reason for
the figure). In the worst case that could add up to 30 seconds per hop to a change: this is the
lesson's own arithmetic.

The two platforms in these labs default
much lower. FRR uses `0` s (FRR BGP documentation). SR Linux uses `5` s (its BGP Yet Another Next
Generation (YANG) data model). A small non-zero value batches several changes into one update; a
larger one delays every change.

Is a shorter MRAI always faster? No. Waiting lets a router try several paths privately and announce
only the last. In simulations of simple networks, each one had a best value: above it, time was wasted,
and in many cases just below it convergence got much slower ([Griffin and Premore,
2001](https://www.ieee-icnp.org/2001/papers/2001-6.pdf)).

RFC 4271 itself treats the two kinds of peer differently. Toward iBGP peers the timer should be
shorter, or not used at all, because routers inside one network need to agree quickly. The router
also keeps choosing best paths while it waits: MRAI limits what it says, not what it decides ([RFC
4271 §9.2.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2.1.1)).

```show
title: Graceful Restart keeps forwarding through a restart
text: Step through a real restart, from the graceful-restart-mrai lab. rr1's BGP process is killed; pe1 helps.
simplifies: The re-sent routes are one message each way and TCP segments are left out. Times are from one run, counted from the kill.
scene:
  type: ladder
  from: "bgp-convergence-graceful-restart-mrai, kill -9 of rr1's bgpd (captured run printed in that lab)"
  parties: [{rr1: "rr1 (restarting)"}, {pe1: "pe1 (helper)"}]
start: {mark: {rr1: {text: "up, Restart Time 120 s", tone: ok}, pe1: {text: "up, GR helper", tone: ok}}}
simulate:
  - caption: "Both OPENs carried the Graceful Restart capability. rr1 estimated that it would be back within 120 s, and said it would keep forwarding while its BGP process is down."
  - caption: "rr1's BGP process dies. Its kernel closes the TCP connection with a FIN; no BGP message says why, because the process is gone."
    send: [{from: rr1, to: pe1, label: "TCP FIN (no NOTIFICATION)", time: "0 s", color: "#868e96"}]
    mark: {rr1: {text: "BGP restarting", tone: bad}}
  - caption: "As a helper, pe1 doesn't delete rr1's routes. 0.6 s after the kill it holds 5 of them, marked stale (x) and still used, so traffic keeps flowing."
    mark: {pe1: {text: "5 stale, in use", tone: warn}}
  - caption: "rr1's new BGP process opens a new session. Its OPEN says \"I have restarted\" (R bit) and \"I kept forwarding for IPv4\" (F bit), so pe1 keeps the stale routes for now."
    send: [{from: rr1, to: pe1, label: "OPEN: restarted, kept forwarding", time: "6.0 s", color: "#1c7ed6", pdu: {proto: BGP OPEN, Capability: 64 (Graceful Restart), R bit: "1", Restart time: 120 s, IPv4 unicast F: "1"}, tag: [R bit, IPv4 unicast F]}]
    mark: {rr1: {text: "session back", tone: ok}}
  - caption: "rr1 re-sends its routes and ends with End-of-RIB, an empty UPDATE: \"that's everything\". Each refreshed route replaces its stale copy: 3 stale at 7.4 s."
    send:
      - {from: rr1, to: pe1, label: "routes, then End-of-RIB", time: "7.2 s", color: "#2b8a3e"}
    mark: {pe1: {text: "3 stale (7.4 s)", tone: warn}}
  - caption: "At 9.2 s pe1 has 0 stale routes. Forwarding never stopped. Had a route not been re-sent, pe1 would have deleted it after End-of-RIB."
    mark: {pe1: {text: "0 stale (9.2 s)", tone: ok}}
```

```quiz
question: "r1 restarts BGP with Graceful Restart negotiated. What does helper r2 do with r1's routes when the session drops?"
choices:
  - text: "Deletes them at once, as with any session failure"
    why: "That's the normal behavior Graceful Restart exists to avoid during a planned restart."
  - text: "Marks them stale and keeps forwarding until r1 re-sends them or the Restart Time runs out"
    correct: true
    why: "r1's forwarding hardware is still working, so keeping the routes avoids a needless outage. End-of-RIB then clears anything not refreshed."
  - text: "Asks a route reflector for a copy of r1's routes"
    why: "There's no such mechanism; r2 keeps its own copy marked stale."
```

```quiz
question: "BFD goes Down while BGP's TCP session drops. Should r2 still act as a Graceful Restart helper?"
choices:
  - text: "Yes, Graceful Restart always overrides BFD"
    why: "If forwarding is really broken, keeping stale routes sends traffic into a dead link."
  - text: "No: if BFD (running independently of the control plane) is Down, the data path is broken, so r2 should flush the routes"
    correct: true
    why: "RFC 5882's C bit lets the helper tell a control-plane restart (BFD stays up) from a real failure (BFD goes down)."
  - text: "It depends on MRAI"
    why: "MRAI paces UPDATEs; it has nothing to do with whether the peer's forwarding still works."
```

<details class="deeper"><summary>Going deeper: how the best MRAI value was measured</summary>

In 2001 Tim
Griffin and Brian Premore simulated the timer. Waiting lets a router try several paths privately and
announce only the last. Each simple network they simulated had a best value: above it, time was
wasted, and in many cases just below it convergence got much slower ([Griffin and Premore,
2001](https://www.ieee-icnp.org/2001/papers/2001-6.pdf)).

</details>

<details class="deeper"><summary>Going deeper: Graceful Restart step by step</summary>

The Graceful Restart capability (code `64`, RFC 4724 §3) carries 4 flag bits, a 12-bit Restart Time (so at most 4095 seconds), then one 4-byte entry per address family: AFI (2 bytes), SAFI (1 byte) and a flags byte whose top bit is F, "I kept forwarding state for this family".

What the helper does when the restarting router's session drops:

1. Keep the routes, mark them `stale`, and start a timer of the peer's Restart Time. If the session isn't back before it runs out, delete the stale routes.
2. When the new `OPEN` arrives, check F per family. F = 0 means the peer lost its forwarding table for that family, so delete those stale routes now.
3. Accept the re-sent routes. Each one replaces its stale copy.
4. Wait for End-of-RIB per family, bounded by a local stale-path timer, then delete whatever is still stale.

End-of-RIB is an `UPDATE` with nothing in it. For IPv4 unicast that is 23 bytes: the 19-byte header plus two zero length fields. For other families it is an `UPDATE` whose only attribute is an empty `MP_UNREACH_NLRI` naming the AFI/SAFI.

The restarting router defers its own best-path decision until it has End-of-RIB from its peers (or a deferral timer runs out), so it doesn't choose a path from half a table.

The risk is the real failure that looks like a restart. If the router actually died, the helper keeps forwarding into it until Restart Time runs out. That's the reason for the BFD C-bit rule above, and why RFC 8538 later extended GR to cover a session reset by a NOTIFICATION while keeping a "Hard Reset" that means "flush now".

**What RFC 8538 fixed.** RFC 4724 told routers to follow the normal rules after a NOTIFICATION, so
an error BGP itself detected still flushed every route. RFC 8538 (March 2019) lets both sides keep
routes after a NOTIFICATION or an expired hold time ([RFC 8538
§1](https://www.rfc-editor.org/rfc/rfc8538.html#section-1)).

**When 4095 seconds isn't enough.** RFC 9494 (November 2023) adds Long-Lived Graceful Restart. Its
authors saw two changes since GR: many cores now tunnel packets, which removes some of the loop
risk, and BGP also carries data that is more like configuration than routing, such as traffic
filters. For such data an operator may want the old copy kept longer. Routes kept this long become the
least preferred, a last resort, since they may be very old ([RFC 9494
§1](https://www.rfc-editor.org/rfc/rfc9494.html#section-1)). The feature must be off until an
operator turns it on, because an old route in a network without tunnels can still send packets
astray ([RFC 9494 §5](https://www.rfc-editor.org/rfc/rfc9494.html#section-5)).

</details>

## Route Flap Damping (RFC 2439 and RFC 7196)

A flapping route is one that is withdrawn and announced again, over and over. A flapping optic at one edge can trigger waves of BGP updates worldwide. **Route Flap Damping
(RFD, RFC 2439)** tracks an exponentially decaying penalty per `(prefix, peer)`:

- Each withdrawal adds a fixed penalty (**`+1000`** in FRR, `DEFAULT_PENALTY` in its source).
- While the route is stable, the penalty halves every **`half-life`** minutes (default `15` min).
- Crossing the **`suppress`** threshold (classic default `2000`) marks the route suppressed (`d`)
  and withdraws it from `Loc-RIB`.
- Once the penalty decays below the **`reuse`** threshold (default `750`), the route is restored.
- A **`max-suppress-time`** (default `60` min) caps the penalty at
  `reuse × 2^(max_suppress / half_life)` — for `750`, `15`, and `60`, that cap is
  `750 × 2^4 = 12,000`.

**Why legacy defaults backfired (RFC 7196):** A single real failure triggers normal BGP **path
exploration** (trying backup paths before converging). In an example from a 2002 study by Mao et al., the
penalty reaches about 2,500 after four counted flaps, past the classic `2000` threshold, and a
healthy prefix can stay suppressed for up to an hour.

The advice of
the Réseaux IP Européens (RIPE) community changed with the evidence. `ripe-378` (2006) told
operators to turn RFD off, and `ripe-580` (2013) brought it back with gentler settings.
**RFC 7196** (2014) agrees, for networks that use RFC 2439 damping. Operators who want it less
destructive should raise the suppress threshold to at least **`6000`**, and conservative operators
to at least `12000` (RFC 7196 §6).

Why a fading penalty and not a plain fixed timer? A timer long enough to calm a flapping route would
delay every healthy route too. A fading penalty delays only routes with a bad recent history ([RFC
2439 §2](https://www.rfc-editor.org/rfc/rfc2439.html#section-2)). The fold below tells how the
advice turned around.

<details class="deeper"><summary>Going deeper: how the advice on damping turned around</summary>

RIPE says RFD was developed in 1993, when routing
churn sometimes crashed routers ([RIPE-378](https://www.ripe.net/publications/docs/ripe-378/);
[RFC 2439 §1](https://www.rfc-editor.org/rfc/rfc2439.html#section-1)).

The trouble is that one distant
failure can look like bad history. In 2002 Mao and colleagues showed how: each backup path tried and
dropped counts as another flap, so a prefix withdrawn once and announced again could stay suppressed
for up to an hour ([Mao et al.,
2002](http://conferences.sigcomm.org/sigcomm/2002/papers/routedampening.pdf)).

By 2006 routers had become much more powerful, and RIPE judged the cure worse than the disease
([RIPE-378](https://www.ripe.net/publications/docs/ripe-378/)). The later comeback rests on a
measurement: in a one-week experiment at one router, 3% of the prefixes caused 36% of the BGP
messages. A high threshold catches that small noisy group and leaves normal convergence alone ([RFC
7196 §1](https://www.rfc-editor.org/rfc/rfc7196.html#section-1)).

</details>

```show
title: Flap damping penalty, rising and decaying
text: Step through FRR's classic defaults on one prefix from one peer, from a run of the route-flap-damping lab.
simplifies: pe2 damps ce's 198.51.100.0/24; three flaps 3.5 s apart, so almost no decay happens between them. The 15 and 30 minute values are computed, not read.
scene:
  type: table
  from: "bgp-convergence-route-flap-damping, VM run: 3 flaps on ce, pe2 read for 6 min; 15/30 min by python3"
tables:
  "pe2: 198.51.100.0/24 from ce":
    columns: [when, penalty, state]
    rows:
      - [start, "0", usable]
simulate:
  - caption: "ce withdraws the prefix once. The penalty rises by 1000, still below the suppress limit of 2000, so the route is used again as soon as ce announces it."
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["flap 1", "1000", usable]]}}
  - caption: "A second withdrawal 3 s later brings it to 2000. When ce announces the prefix again, pe2 suppresses the route, marking it d, and stops using it."
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["flap 2", "2000", "suppressed (d)"]]}}
    mark: {"pe2: 198.51.100.0/24 from ce": {"flap 2": {state: bad}}}
  - caption: "A third flap pushes it to 3000. pe2 prints reuse in 00:29:59: two 15-minute half-lives to get down to 750."
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["flap 3", "3000", "suppressed (d)"]]}}
    mark: {"pe2: 198.51.100.0/24 from ce": {"flap 3": {state: bad}}}
  - caption: "The route stays stable and the penalty decays continuously: 2326 after 5 min 41 s, 1500 after one half-life, 750 after two."
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["+5 min 41 s", "2326", suppressed], ["+15 min", "1500", suppressed], ["+30 min", "750", reused]]}}
    mark: {"pe2: 198.51.100.0/24 from ce": {"+30 min": {state: ok}}}
  - caption: "At the reuse limit of 750, pe2 uses the route again. Several path-exploration updates during one outage can push a healthy prefix past 2000 too, which is why RFC 7196 asks for a suppress limit of at least 6000."
```

```quiz
question: "Why does RFC 7196 recommend a suppress threshold of at least 6000?"
choices:
  - text: "A single real failure causes a few path-exploration updates, enough to cross 2000 and suppress a healthy prefix"
    correct: true
    why: "Several updates during one outage are normal BGP behavior. 6000 penalizes only routes that keep flapping."
  - text: "The penalty decays too fast at 2000"
    why: "Decay speed is set by the half-life, not the threshold. The problem was punishing normal convergence."
  - text: "Modern routers can't count penalties above 2000"
    why: "Penalties go much higher; the classic cap is 12,000."
```

<details class="deeper"><summary>Going deeper: route flap damping arithmetic</summary>

The penalty decays exponentially: after `t` quiet minutes, `P(t) = P₀ × 2^(−t / half-life)`. Turn
it around to get the time until a suppressed route is reused:

`t = half-life × log₂(P₀ / reuse)`

With `half-life 15` and `reuse 750`:

| Penalty when the flapping stops | Minutes until reuse |
| --- | --- |
| 3000 (three withdrawals) | 15 × log₂(4) = 30 |
| 6000 (RFC 7196 §6 minimum suggested suppress threshold) | 15 × log₂(8) = 45 |
| 12,000 (the ceiling) | 15 × log₂(16) = 60, which is `max-suppress-time` |

That's why the ceiling formula exists. Capping the penalty at
`reuse × 2^(max-suppress / half-life)` guarantees no route stays suppressed longer than
`max-suppress-time` after it stops flapping.

Two details come from RFC 2439 §4. The figure of merit is kept per route as received from a peer.
And damping is applied only to routes received from eBGP peers, because applying it to routes
learned over internal BGP (iBGP) can cause routing loops. Note too that the effect of a damped
prefix is invisible at the origin: the network that flapped sees nothing, while a remote AS quietly
stops using its route.

</details>

## What goes wrong and how you see it

- **IPv4 packets dropped on an IPv6-only SR Linux link:** RFC 8950 advertised the IPv4 route, but
  SR Linux requires `ipv4 unnumbered` on the IPv6-only subinterface to accept incoming IPv4 packets.
- **GR stuck in `HELPER_ONLY`:** One side enabled Graceful Restart while the other left it off,
  so only one direction is protected.
- **Hidden backup paths on an RR client:** `Received Paths: 1` on a client even though two exit
  Provider Edge (PE) routers advertise the prefix to the RR — `ADD-PATH` is not negotiated.
- **Healthy prefix blackholed after a single outage:** Legacy RFD (`suppress 2000`) damped path
  exploration; check `dampened-paths`.

## Seen in a running lab

In `bgp-ipv6-mpbgp-mpbgp-ipv6-frr` (the FRR version of `bgp-ipv6-mpbgp-mpbgp-ipv6`), `r1` and `r2`
peer over an IPv6-only link with only the IPv6 unicast family active. After the lab's Task 1, on `r1`:

```text
r1# show bgp ipv6 unicast summary
BGP router identifier 10.255.0.1, local AS number 65001 VRF default vrf-id 0
...
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
2001:db8:0:1::1 4      65002        12        10        5    0    0 00:00:30            3        2 r2
```

The session runs over IPv6 TCP, but the Router ID is still a 32-bit number written like an IPv4
address, `10.255.0.1`. The neighbor's capability list includes `Address Family IPv6 Unicast:
advertised and received`. That means both routers' `OPEN` messages carried the Multiprotocol
capability for AFI 2 / SAFI 1. Here is one of the three prefixes received, `h2`'s subnet:

```text
r1# show bgp ipv6 unicast 2001:db8:2::/64
BGP routing table entry for 2001:db8:2::/64, version 4
Paths: (1 available, best #1, table default)
  Not advertised to any peer
  65002 65003
    2001:db8:0:1::1 from 2001:db8:0:1::1 (10.255.0.2)
    (fe80::a8c1:abff:fe74:237d) (used)
      Origin IGP, valid, external, best (First path received)
      Last update: Wed Dec  9 04:48:12 2026

r1# show ipv6 route 2001:db8:2::/64
Routing entry for 2001:db8:2::/64
  Known via "bgp", distance 20, metric 0, best
  Last update 00:00:30 ago
  * fe80::a8c1:abff:fe74:237d, via eth1, weight 1
```

The path carries the 32-byte next hop from RFC 2545: r2's global address `2001:db8:0:1::1` on the
first line, its link-local `fe80::` address in brackets on the second. `(used)` marks the one FRR
installs, and the kernel route confirms it: next hop the link-local address, out `eth1`.

## Summary

- Multiprotocol BGP carries any kind of route in two optional attributes, one for reachable prefixes and one for withdrawals. Routers that don't know the attributes ignore them.
- A session carries only the address families that both sides listed in their opening messages.
- With Extended Next Hop, an IPv4 route can have an IPv6 next hop. The packets still cross the link as plain IPv4 in Ethernet, with no tunnel.
- BGP's own hold time can't go below three seconds, except to zero, which turns the check off. BFD detects a silent failure in under a second with the labs' settings, and tells BGP.
- A route reflector normally sends one best path per prefix. ADD-PATH adds a Path Identifier, so that clients can hold several.
- Graceful Restart keeps a restarting router's routes, marked stale, until End-of-RIB. If BFD goes down as well, the helper should stop using them.
- MRAI trades delay for fewer updates, and the shortest value isn't always the fastest to converge.
- Route flap damping with the old threshold of 2000 can suppress healthy prefixes. RFC 7196 asks for at least 6000.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| AFI and SAFI | Address Family Identifier and Subsequent Address Family Identifier: the two numbers that name a kind of route, such as IPv6 unicast | Multiprotocol BGP (RFC 4760) |
| MP_REACH_NLRI | The attribute that carries reachable prefixes (the Network Layer Reachability Information, NLRI) of one family together with their next hop | Multiprotocol BGP (RFC 4760) |
| MP_UNREACH_NLRI | The attribute that carries withdrawn prefixes of one family | Multiprotocol BGP (RFC 4760) |
| Extended Next Hop | The capability that lets IPv4 routes carry an IPv6 next hop | RFC 2545 IPv6 next hops and RFC 8950 Extended Next Hop |
| BFD | Bidirectional Forwarding Detection: a separate, lightweight heartbeat that detects a dead path and tells BGP | Fast failure detection: BFD for BGP |
| Path hiding | A reflector sending only its best path, so clients never see the backup exits | Route-Reflector path hiding and ADD-PATH |
| ADD-PATH | Advertisement of Multiple Paths: the extension that sends several paths for one prefix, each with a Path Identifier | Route-Reflector path hiding and ADD-PATH |
| Helper | The neighbor that keeps a restarting router's routes and marks them stale | Graceful Restart and Minimum Route Advertisement Interval |
| End-of-RIB | The empty UPDATE that says the restarting router has re-sent everything | Graceful Restart and Minimum Route Advertisement Interval |
| MRAI | Minimum Route Advertisement Interval: how long a router waits between updates for the same prefix to one peer | Graceful Restart and Minimum Route Advertisement Interval |
| Path exploration | BGP trying backup paths one after another before it converges | Route Flap Damping |
| Suppress and reuse thresholds | The penalties at which a flapping route is taken out of use and restored | Route Flap Damping |

## Check your understanding

1. Under RFC 8950, when `r1` forwards an IPv4 packet to `r2` across an IPv6-only transit link,
   what headers appear on the Ethernet wire?

   <details class="deeper"><summary>Answer</summary>

   A plain Ethernet header (`EtherType 0x0800`) followed by the original IPv4 header and payload —
   no IPv6 header and no tunnel encapsulation. IPv6 is used only in the control plane (BGP) and
   Neighbor Discovery (to resolve `r2`'s MAC address).

   </details>

2. Why can't a standard Route Reflector without `ADD-PATH` send two paths for `192.168.2.0/24` to
   a client?

   <details class="deeper"><summary>Answer</summary>

   Standard RFC 4271 BGP keys routes solely by prefix, so a second `UPDATE` for the same prefix
   overwrites the first. `ADD-PATH` (RFC 7911) adds a 4-byte `Path-ID` so multiple paths coexist.

   </details>

3. A prefix with RFD parameters `(half-life 15 min, reuse 750, suppress 2000, max-suppress 60 min)`
   flaps three times in ten seconds, reaching penalty `3000`. Roughly how many quiet minutes pass
   before it is restored?

   <details class="deeper"><summary>Answer</summary>

   About 30 minutes: after 15 quiet minutes the penalty halves from `3000` to `1500` (still above
   `750`); after another 15 minutes it reaches `750` and is reused.

   </details>

4. During a router's BGP software restart, what tells its Graceful Restart helper that all live
   routes have been re-sent and any remaining `stale` routes may now be purged?

   <details class="deeper"><summary>Answer</summary>

   The **End-of-RIB** marker: an empty BGP `UPDATE` sent once the restarting router finishes
   advertising its table for that address family.

   </details>

## Where you'll see this

- `bgp-ipv6-mpbgp-mpbgp-ipv6`: bringing up native IPv6 unicast MP-BGP (`AFI=2, SAFI=1`).
- `bgp-ipv6-mpbgp-extended-nexthop`: comparing RFC 2545 next hops and enabling RFC 8950 Capability 5.
- `bgp-ipv6-mpbgp-ipv4-over-ipv6-core`: unencapsulated IPv4 forwarding and loopback-sourced ICMP across an IPv6-only core.
- `bgp-convergence-bfd`: cutting failure detection from 180 s to 900 ms with BFD.
- `bgp-convergence-add-path`: eliminating RR path hiding with RFC 7911 `ADD-PATH` and 2-way iBGP ECMP.
- `bgp-convergence-graceful-restart-mrai`: bilateral Graceful Restart (`Capability 64`) and 1-second MRAI.
- `bgp-convergence-route-flap-damping`: configuring RFC 2439 RFD and evaluating RFC 7196 thresholds.

## Reference

- T. Bates, R. Chandra, D. Katz and Y. Rekhter, ["Multiprotocol Extensions for BGP-4"](https://www.rfc-editor.org/rfc/rfc2283.html), RFC 2283, February 1998: BGP-4 carried only IPv4; IPv6 among the examples; NEXT_HOP, AGGREGATOR and NLRI as the IPv4-specific parts; MP_REACH_NLRI and MP_UNREACH_NLRI optional non-transitive so non-supporting speakers ignore them and don't pass them on; SAFI unicast, multicast, both (Introduction and the Multiprotocol BGP fold)
- [RFC 4760](https://www.rfc-editor.org/rfc/rfc4760.html): Multiprotocol Extensions for BGP-4; [§1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1): why the next hop is grouped with reachable prefixes; [§11](https://www.rfc-editor.org/rfc/rfc4760.html#section-11): changes since RFC 2283
- [RFC 4364 §4.1 and §4.3.4](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1): the VPN-IPv4 address family, carried with AFI 1 and SAFI 128 (also Introduction)
- [RFC 5492](https://www.rfc-editor.org/rfc/rfc5492.html): Capabilities Advertisement with BGP-4; [RFC 7432 §7](https://www.rfc-editor.org/rfc/rfc7432.html): EVPN is AFI 25, SAFI 70 (also Introduction)
- [RFC 4861 §1](https://www.rfc-editor.org/rfc/rfc4861.html#section-1): IPv6 Neighbor Discovery resolves IPv6 next hops to link-layer addresses
- [Linux ip-sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): ICMP error source selection
- [RFC 2545](https://www.rfc-editor.org/rfc/rfc2545.html) and [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950.html): IPv6 next hops and Extended Next Hop Encoding; RFC 2545 [§2](https://www.rfc-editor.org/rfc/rfc2545.html#section-2) and [§3](https://www.rfc-editor.org/rfc/rfc2545.html#section-3): address scope and when to add the link-local next hop; RFC 8950 [§1](https://www.rfc-editor.org/rfc/rfc8950.html#section-1) and [§2](https://www.rfc-editor.org/rfc/rfc8950.html#section-2): why a capability, and changes from RFC 5549
- [RFC 4925](https://www.rfc-editor.org/rfc/rfc4925.html): Softwire Problem Statement, July 2007
- [RFC 5549](https://www.rfc-editor.org/rfc/rfc5549.html): the May 2009 original of RFC 8950
- [RFC 7606 §7.11](https://www.rfc-editor.org/rfc/rfc7606.html#section-7.11): error handling for MP_REACH_NLRI
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html), [RFC 5881](https://www.rfc-editor.org/rfc/rfc5881.html), [RFC 5882](https://www.rfc-editor.org/rfc/rfc5882.html), [RFC 5883](https://www.rfc-editor.org/rfc/rfc5883.html): BFD, single-hop, client use, multi-hop; RFC 5880 [§1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1) and [§2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2): why BFD was needed and where it should run; RFC 5882 [§4.3.1](https://www.rfc-editor.org/rfc/rfc5882.html#section-4.3.1), [§4.4](https://www.rfc-editor.org/rfc/rfc5882.html#section-4.4) and [§10.2](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.2): BFD with Graceful Restart, and which protocol should listen to BFD
- [RFC 7911](https://www.rfc-editor.org/rfc/rfc7911.html): Advertisement of Multiple Paths in BGP
- [RFC 4724](https://www.rfc-editor.org/rfc/rfc4724.html) and [RFC 8538](https://www.rfc-editor.org/rfc/rfc8538.html): Graceful Restart and its NOTIFICATION extension; RFC 4724 [§1](https://www.rfc-editor.org/rfc/rfc4724.html#section-1) and [§6](https://www.rfc-editor.org/rfc/rfc4724.html#section-6): what a restart costs, and the loop risk; RFC 8538 [§1](https://www.rfc-editor.org/rfc/rfc8538.html#section-1): why it was written
- [RFC 9494](https://www.rfc-editor.org/rfc/rfc9494.html): Long-Lived Graceful Restart, November 2023
- [RFC 2439](https://www.rfc-editor.org/rfc/rfc2439.html) and [RFC 7196](https://www.rfc-editor.org/rfc/rfc7196.html): Route Flap Damping and its revised thresholds; RFC 2439 [§1](https://www.rfc-editor.org/rfc/rfc2439.html#section-1): the load that update storms put on routers; [§2](https://www.rfc-editor.org/rfc/rfc2439.html#section-2): fixed timers against a stability score; RFC 7196 [§1](https://www.rfc-editor.org/rfc/rfc7196.html#section-1): the 3% and 36% measurement
- Z. M. Mao, R. Govindan, G. Varghese and R. H. Katz, ["Route Flap Damping Exacerbates Internet Routing Convergence"](http://conferences.sigcomm.org/sigcomm/2002/papers/routedampening.pdf), ACM SIGCOMM 2002: a prefix withdrawn once can stay suppressed for up to an hour; the penalty of about 2,500 after four flaps
- [RIPE-580](https://www.ripe.net/publications/docs/ripe-580/): RIPE Routing Working Group recommendations on route flap damping
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `advertisement-interval` default 0, `addpath-tx-*`, route-flap dampening defaults; the 180-second hold time and 60-second keepalive defaults are BGP_DEFAULT_HOLDTIME and BGP_DEFAULT_KEEPALIVE in [FRR 10.4 bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h)
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): default intervals and multiplier
- [FRR source, bgpd/bgp_damp.h](https://github.com/FRRouting/frr/blob/master/bgpd/bgp_damp.h): `DEFAULT_PENALTY 1000`
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `minimum-advertisement-interval` default 5 and hold-time default 90
- [RFC 7964 §3–4](https://www.rfc-editor.org/rfc/rfc7964.html): sending all paths or group-best paths; [§1](https://www.rfc-editor.org/rfc/rfc7964.html#section-1): how hidden paths and MED cause lasting oscillation
- [RFC 4271 §4.2, §4.4, §9.2.1.1, §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10): the three-second Hold Time floor, KEEPALIVE no more than once a second, MRAI and its suggested values, the suggested 90-second Hold Time
- C. Labovitz, A. Ahuja, A. Bose and F. Jahanian, ["Delayed Internet Routing Convergence"](http://conferences.sigcomm.org/sigcomm/2000/conf/paper/sigcomm2000-5-2.pdf), ACM SIGCOMM 2000: measured failover times
- T. G. Griffin and B. J. Premore, ["An Experimental Analysis of BGP Convergence Time"](https://www.ieee-icnp.org/2001/papers/2001-6.pdf), IEEE ICNP 2001: simulated best MRAI values
- [RFC 6286](https://www.rfc-editor.org/rfc/rfc6286.html): the 32-bit BGP Identifier
- [RIPE-378](https://www.ripe.net/publications/docs/ripe-378/): the 2006 recommendation to switch route flap damping off; damping developed in 1993, and why the advice changed

- [draft-ietf-rtgwg-bgp-pic](https://datatracker.ietf.org/doc/draft-ietf-rtgwg-bgp-pic/): BGP Prefix Independent Convergence, an Internet-Draft still in progress (revision 24, November 2026), not a standard
