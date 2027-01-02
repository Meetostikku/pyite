# BGP basics

## Introduction

**What BGP is.** The Border Gateway Protocol (BGP) is how the Internet's tens of thousands of
separate networks tell each other which addresses they can reach. Every time you load a page from the other side of the
world, BGP decided which networks your packets crossed.

**Where it came from: a tree that stopped being a tree.** BGP had a predecessor with a confusing
name: the Exterior Gateway Protocol (EGP), the same words that name the whole class of protocols
that run between networks (the first Part below). EGP was built for networks joined like the
branches of a tree, one path from any network to any other. Its 1982 description says so plainly:
it was meant for networks connected in a tree with no cycles, and it couldn't carry enough
information to prevent routing loops if cycles existed (Request for Comments (RFC) 827). It was
formally specified in RFC 904 in 1984.

By 1989 the US research backbone, the National Science Foundation Network (NSFNET), had regional
networks hanging off it, and some regionals had built "backdoor" links straight to each other. The
tree now had cycles. In February 1989 Yakov Rekhter of International Business Machines (IBM)
listed three things that went wrong, and called EGP an interim measure (RFC 1092):

- EGP couldn't mark one path as primary and another as backup.
- A regional could announce another regional's networks as zero distance away, and the backbone would
  believe it, creating a black hole.
- Nothing in EGP let a network refuse to be spoken for.

BGP was designed in 1989 to replace it, and its answer is one idea. **Each route carries the list of
networks it has crossed, so a router can spot a loop in any topology and apply its own policy to what
it hears.** That list is the AS_PATH, and the policy is the rest of this lesson. The first Part ends with a card
that steps through EGP's failure and BGP's fix.

**The two napkins.** BGP was sketched over lunch at an Internet Engineering Task Force (IETF) meeting
in 1989, by Kirk Lougheed of Cisco and Rekhter of IBM. (Cisco's own retelling adds Len Bosack to the
table; the Computer History Museum's account names only the two.) They wrote it on napkins, which is
why BGP is still called the "two-napkin protocol". It became RFC 1105, by Lougheed and Rekhter, in
June 1989.

**Later: no routes without a policy.** RFC 8212 was written in 2017 by Jared Mauch of Akamai, Job
Snijders of NTT Communications and Greg Hankins of Nokia. It made "nothing without a policy" the
default for sessions between networks; the Part "Why BGP is policy, not shortest path" explains why.

**Where it's used today.** BGP is how separate networks exchange routes on the Internet. Internet
Service Providers (ISPs) run it at their borders, and so does any network with its own routing policy
and more than one provider: that is when a network needs its own Autonomous System (AS) (RFC 1930
§4, §5). It also carries Virtual Private Networks (VPNs). In a BGP/Multiprotocol Label Switching
(MPLS) Internet Protocol (IP) VPN, a provider's edge routers send each customer's routes to each
other with BGP, and MPLS tunnels the
packets across the backbone (RFC 4364); the `mpls-reading-l3vpn-architecture` lesson and the
`mpls-l3vpn-*` labs build one.

Ethernet VPN (EVPN) uses BGP for layer-2 and layer-3 VPNs (RFC 7432),
and data centers use it as the overlay across their fabrics (RFC 8365; `dc-reading-vxlan-evpn-l2`).
Operators of data centers with over one hundred thousand servers run BGP as their only routing
protocol (RFC 7938; `dc-reading-clos-underlay`), and `platform-kubernetes-bgp-fabric` has a
Kubernetes cluster announce its services into such a fabric.

**Where this lesson fits.** This module takes BGP apart in seven labs. This lesson comes first: the
ideas and words the labs assume, with no commands. The next reading, `bgp-reading-sessions-and-ribs`,
looks closely at the session and its messages, and the first hands-on lab,
`bgp-ebgp-fundamentals-fsm-session`, brings one session up.

## Before you start

This lesson assumes a little from the earlier modules:

- **IP forwarding:** a router sends each packet to a next hop, and the longest
  matching prefix wins.
- **Routing inside one network:** a protocol such as Open Shortest Path First (OSPF) shares a map of
  links between routers that trust each other.
- **The Transmission Control Protocol (TCP):** a connection opens with SYN and SYN-ACK packets, and it
  delivers bytes in order.

Everything about BGP itself is explained here.

## The problem: networks that don't trust each other

Inside one company, routers run an Interior Gateway Protocol (IGP) such as Open Shortest Path First
(OSPF): every router is trusted, sees the whole map, and picks the fastest path.

Between companies that can't work. Your Internet Service Provider won't show its competitors
its internal map, and wouldn't let them steer its traffic. Each network wants to decide for itself
which routes to accept, which to prefer, and which to pass on, usually for business reasons: who
pays whom. BGP is built for exactly that. It's the one **Exterior Gateway Protocol
(EGP)** the Internet still uses.

The card below acts this out on a tiny example: two companies, each with its own routers, and the
one thing they agree to share. Each company's network is an Autonomous System (AS), here numbered
AS 65001 and AS 65002. The next section explains those numbers.

```show
title: Share what you can reach, not how you reach it
text: Step through what stays inside AS 65001 and what crosses the border to AS 65002.
simplifies: One prefix and one router per side of the border; real IGP floods carry many links and repeat every 30 minutes.
stage:
  nodes:
    a1: {at: [60, 130], label: "AS 65001 inside"}
    a2: {at: [260, 130], label: "AS 65001 border"}
    b1: {at: [470, 130], label: "AS 65002 border"}
  links: [{a1-a2: OSPF}, {a2-b1: BGP}]
tables:
  "What b1 knows about AS 65001":
    columns: [learned, value]
    rows:
      - [prefix, "-"]
      - [internal links, "-"]
simulate:
  - caption: Inside AS 65001, a1 and a2 trust each other. OSPF floods every link and its cost in Link State Updates (LSUs), so both routers hold the whole internal map.
    send:
      - {from: a1, to: a2, label: "LSU: all my links", color: "#1c7ed6"}
      - {from: a2, to: a1, label: "LSU: all my links", color: "#1c7ed6"}
  - caption: At the border, a2 tells b1 only that AS 65001 can reach 203.0.113.0/24, and which ASes the route crossed. No link, no cost, no internal router is named.
    send:
      - {from: a2, to: b1, label: "UPDATE 203.0.113.0/24", color: "#2b8a3e"}
    tables: {"What b1 knows about AS 65001": {set: [[prefix, "203.0.113.0/24 via AS 65001"]]}}
  - caption: b1 decides by its own policy whether to accept the route and how much to like it. The map of AS 65001 stays private.
    ports: {b1:a2: {text: "policy: accept", tone: ok}}
    tables: {"What b1 knows about AS 65001": {set: [[internal links, "never shared"]]}}
```

The Introduction told how EGP failed once the tree had cycles. Step through it:

```show
title: Why EGP failed once the tree had cycles
text: Step through a backbone, two regionals and a backdoor link, first with EGP and then with BGP.
simplifies: One router per network and one destination network; real EGP also had Hello and Poll exchanges, and the 1989 NSFNET had many regionals.
stage:
  nodes:
    bb: {at: [300, 30], label: backbone}
    ra: {at: [120, 170], label: regional A}
    rb: {at: [480, 170], label: regional B}
    net: {at: [120, 300], label: "A's network", kind: host}
  links: [bb-ra, bb-rb, {ra-rb: backdoor}, ra-net]
tables:
  "backbone: route to A's network":
    columns: [via, what it is told, result]
    rows: []
simulate:
  - caption: EGP assumes a tree. Regional A tells the backbone it can reach its own network, and the backbone sends traffic for it down to A.
    send: [{from: ra, to: bb, label: "EGP: A's network", color: "#1c7ed6"}]
    tables: {"backbone: route to A's network": {set: [[regional A, "a distance", used]]}}
  - caption: The backdoor link adds a cycle. Regional B now hears A's network too, and announces it to the backbone as zero distance away.
    send: [{from: rb, to: bb, label: "EGP: A's network, distance 0", color: "#e8590c"}]
    tables: {"backbone: route to A's network": {set: [[regional A, "a distance", ""], [regional B, "distance 0", "believed"]]}}
  - caption: EGP carries only a distance, not a path, so the backbone can't tell which is real or which should be the backup. Traffic heads for B, a poor path or a black hole.
    send: [{from: bb, to: rb, label: "traffic for A", color: "#c92a2a", drop: black hole}]
  - caption: BGP (RFC 1105, June 1989) makes every route carry the networks it crossed. The backbone sees the path through B and chooses by its own policy. BGP-4, its descendant, runs the Internet today.
    send: [{from: rb, to: bb, label: "BGP: path B, A", color: "#2b8a3e"}]
    tables: {"backbone: route to A's network": {set: [[regional A, "path: A", "best by policy"], [regional B, "path: B, A", backup]]}}
```

## Autonomous systems and their numbers

Each independently run network is an **autonomous system**: a set of routers under one
administration with one routing policy. An ISP is an AS; so is a large university, a cloud
provider or a bank. Each has an **Autonomous System Number (ASN)**, handed out by the same
registries that hand out IP addresses.

| Kind | Range | Used for |
|---|---|---|
| public, 2-byte | 1 to 64495 | the original numbers, such as 3356 or 15169 (`23456` is reserved as `AS_TRANS` for 2-byte/4-byte interop) |
| documentation | 64496 to 64511, 65536 to 65551 | examples in books and standards, like 192.0.2.0/24 |
| private, 2-byte | 64512 to 65534 | inside your own network, never on the Internet |
| public, 4-byte | 131072 to 4199999999 | new networks, since 2-byte numbers ran out (RFC 6793) |
| private, 4-byte | 4200000000 to 4294967294 | private 4-byte space, with room to spare (RFC 6996) |

Private ASNs are like private IP addresses: free to use, but you strip them before announcing
anything to the Internet. Numbers `0`, `65535`, `65552–131071`, and `4294967295` are reserved by
the Internet Assigned Numbers Authority (IANA). The labs use private ASNs such as AS 65001 and
AS 65002.

<details class="deeper"><summary>Going deeper: how 4-byte ASNs got along with old 2-byte routers</summary>

The original BGP message had room for a 2-byte AS number only: the `My AS` field of the `OPEN` is
16 bits, and every hop in the original `AS_PATH` was 16 bits. When the 2-byte pool ran low in the
late 2000s, RFC 4893 (now RFC 6793) widened ASNs to 32 bits without making every
network change over on the same day.

1. **Saying "I understand 4-byte ASNs".** A new router (a "new speaker") adds a *4-octet AS
   capability* (code 65) to its `OPEN`, carrying its real 32-bit ASN. If both ends send it, they
   use 4-byte ASNs for everything on that session.
2. **Talking to an old router.** An old router (an "old speaker") ignores the capability. The new
   speaker then puts the placeholder **`AS_TRANS` (23456)** in the 16-bit `My AS` field and in
   `AS_PATH` wherever a real ASN won't fit, and carries the true path in a second, optional
   attribute, **`AS4_PATH`**. The old speaker doesn't understand `AS4_PATH` but passes it along
   because it is marked *transitive* (more on that flag under path attributes).
3. **Putting it back together.** The next new speaker merges `AS_PATH` and `AS4_PATH` and recovers
   the real 32-bit path.

**What the change asks of each network.** A network that keeps its 2-byte number can upgrade its
routers one at a time. A network that wants a 4-byte number has to upgrade all of its BGP routers
first ([RFC 6793 §7](https://www.rfc-editor.org/rfc/rfc6793.html#section-7)). Until the old routers
are gone, they see less than the new ones: every network without a 2-byte number looks like AS 23456
to them, so two different networks can look the same.

That is why `23456` sometimes appears in the output of a looking glass, a public server that shows a
network's BGP routes: somewhere along the path an old
router carried the route. 4-byte numbers are written as one plain decimal number (**asplain**,
RFC 5396), such as `4200000001`; an older **asdot** style writes the same number as `64086.59905`
(high 16 bits, a dot, low 16 bits).

</details>

A private ASN is fine inside, but it must not leak out. Here a customer uses private AS 64512 and its
provider uses AS 64500, a documentation number standing in for a public one.

```show
title: A private ASN is stripped at the edge
text: Step through a customer route crossing its provider and heading out to the Internet.
simplifies: One route, and the provider's "remove private AS" setting shown as a single step; the sessions inside the provider's network are left out.
stage:
  nodes:
    cust: {at: [60, 130], label: "AS 64512 (private)"}
    isp: {at: [270, 130], label: "AS 64500"}
    net: {at: [480, 130], label: "the Internet"}
  links: [{cust-isp: eBGP}, {isp-net: eBGP}]
tables:
  "AS_PATH of 198.51.100.0/24":
    columns: [where, AS_PATH]
    rows:
      - [cust, "(empty: its own route)"]
simulate:
  - caption: The customer announces its own prefix 198.51.100.0/24. Leaving its AS, the route gets the customer's ASN, 64512, added to its AS_PATH.
    send: [{from: cust, to: isp, label: "UPDATE path 64512", color: "#2b8a3e"}]
    tables: {"AS_PATH of 198.51.100.0/24": {set: [[isp, "64512"]]}}
  - caption: Before passing the route on, the provider removes the private number and adds its own public one. Other networks see the prefix as belonging to AS 64500.
    send: [{from: isp, to: net, label: "UPDATE path 64500", color: "#2b8a3e"}]
    ports: {isp:net: {text: "private AS removed", tone: ok}}
    tables: {"AS_PATH of 198.51.100.0/24": {set: [[net, "64500"]]}}
```

```quiz
question: "A customer running private AS 64512 announces its prefix to its provider. What should the rest of the Internet see in the AS_PATH?"
choices:
  - text: "64512 followed by the provider's ASN"
    why: "Private ASNs are like private IP addresses: many networks can use 64512 at once, so it doesn't identify one network. RFC 6996 §4 requires them to be removed from the AS_PATH before a route goes to the global Internet."
  - text: "Only the provider's public ASN"
    correct: true
    why: "The provider strips private ASNs before announcing outward, so the prefix appears to belong to the provider's public AS."
  - text: "An empty AS_PATH, because private routes carry none"
    why: "Every announcement to another AS adds the sender's ASN, so a route leaving the provider always carries at least the provider's number."
```

## A session: two routers, one TCP connection

Two BGP routers that exchange routes are **peers** (or neighbors). Unlike OSPF, BGP doesn't discover
anyone: you configure each peer's address and AS by hand. The two routers then open an ordinary
**Transmission Control Protocol (TCP)** connection to port 179, and TCP takes care of delivery,
order and resending. The base standard, RFC 4271, defines four messages, and nearly every router
adds a fifth:

| Message | What it says |
|---|---|
| `OPEN` | here's my AS, my router ID (the 4-byte number that names me), my hold time (how long I'll wait in silence) and what I can do |
| `UPDATE` | here are new routes, and here are routes I withdraw |
| `KEEPALIVE` | I'm still here |
| `NOTIFICATION` | something is wrong; I'm closing the session |
| `ROUTE-REFRESH` | please send me all your routes again (RFC 2918), used after you change an import policy |

```mermaid
sequenceDiagram
  participant A as r1 (AS 65001)
  participant B as r2 (AS 65002)
  A->>B: TCP connect to port 179
  A->>B: OPEN (AS 65001, hold 90s)
  B->>A: OPEN (AS 65002, hold 90s)
  B->>A: KEEPALIVE
  A->>B: KEEPALIVE
  Note over A,B: Established
  A->>B: UPDATE (my routes)
  B->>A: UPDATE (my routes)
```

If no message arrives within the **hold time**, the router gives up on the session and forgets
every route that peer sent. The steps a session goes through (Idle, Connect, Active, OpenSent,
OpenConfirm, Established) are BGP's **Finite State Machine (FSM)**; a session stuck before
Established usually means a wrong address, a wrong AS number, or a blocked TCP port.

After the first exchange, BGP is quiet. It only sends an `UPDATE` when something changes. It doesn't
refresh routes on a timer the way link-state protocols refresh their maps.

That quiet was a design goal. BGP's predecessor EGP sent each neighbor its complete list over and
over, usually every 3 minutes. A 1991 analysis of BGP gives the reason for the change: sending
everything once, and then only what changed, saves bandwidth and processing power. Even a wildly
unstable BGP, it says, would do no worse than EGP did in its steady state
([RFC 1265 §5.1](https://www.rfc-editor.org/rfc/rfc1265.html#section-5.1)).

The price is that
nothing is repeated. A lost change would not be put right by the next round, because there is no
next round. So BGP needs a transport that delivers every message, and that is TCP's job.

<details class="deeper"><summary>Going deeper: what a BGP message looks like on the wire</summary>

Every BGP message starts with the same 19-byte header (RFC 4271 §4.1), so a capture tool can always
find where one message ends and the next begins in the TCP byte stream:

| Field | Size | What it holds |
|---|---|---|
| Marker | 16 bytes | all ones; kept for compatibility (it once carried authentication) |
| Length | 2 bytes | the whole message, header included: 19 to 4,096 bytes (65,535 with the Extended Message capability of RFC 8654) |
| Type | 1 byte | 1 `OPEN`, 2 `UPDATE`, 3 `NOTIFICATION`, 4 `KEEPALIVE`, 5 `ROUTE-REFRESH` |

A `KEEPALIVE` is the header and nothing else: 19 bytes. An `OPEN` adds the BGP version (4), the
sender's AS, its proposed hold time, its 4-byte **router ID** (the `BGP Identifier`, usually a
loopback address) and a list of **capabilities** (RFC 5492): the optional features it supports,
such as IPv6 routes or 4-byte ASNs.

A `NOTIFICATION` carries an error code and subcode, so the
router that closes a session always says why: code 2 (`OPEN` message error) subcode 2 means "bad
peer AS", code 4 means the hold timer expired, and code 6 (Cease) covers an administrator shutting
the session down. Reading those two numbers in a log is the fastest way to find out why a session
dropped. `bgp-reading-sessions-and-ribs` draws each message field by field.

</details>

Step through one session from the first TCP packet to the hold time running out.

```show
title: A BGP session comes up, goes quiet, and times out
text: Step through r1 (AS 65001) and r2 (AS 65002) peering over TCP port 179, from one captured run.
simplifies: TCP acknowledgments and a second connection r1 closed are left out; most KEEPALIVEs are cut. r1 uses a 9 s hold time here, set in the timers lab.
scene:
  type: ladder
  from: "bgp-ebgp-fundamentals-timers-liveness, VM run after Task 1, capture on r1's link to r2"
  parties: [{r1: "r1 (AS 65001)"}, {r2: "r2 (AS 65002)"}]
start: {mark: {r1: {text: "down (Idle)", tone: muted}, r2: {text: "down (Idle)", tone: muted}}}
simulate:
  - caption: "r2 opens a TCP connection to destination port 179 on r1, and r1 accepts. BGP has no discovery: each router only does this because its configuration names the other's address and AS."
    send:
      - {from: r2, to: r1, label: "TCP SYN to port 179", time: "0 ms", color: "#1c7ed6"}
      - {from: r1, to: r2, label: SYN-ACK, time: "+1.6 ms", color: "#1c7ed6"}
    mark: {r1: {text: connecting, tone: info}, r2: {text: connecting, tone: info}}
  - caption: "Each side sends an OPEN with its AS, its router ID and the hold time it wants: 90 s from r2, 9 s from r1. Each checks the other's AS against what it was told to expect."
    send:
      - {from: r2, to: r1, label: "OPEN: AS 65002, hold 90 s", time: "+4.3 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65002", Hold time: 90 s, BGP ID: 10.255.0.2}}
      - {from: r1, to: r2, label: "OPEN: AS 65001, hold 9 s", time: "+8.0 ms", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", Hold time: 9 s, BGP ID: 10.255.0.1}}
    mark: {r1: {text: "OPENs sent", tone: info}, r2: {text: "OPENs sent", tone: info}}
  - caption: "A KEEPALIVE each way says \"your OPEN is accepted\". The session is Established, with the smaller hold time, 9 s, on both sides."
    send:
      - {from: r2, to: r1, label: "KEEPALIVE: agreed", time: "+10.3 ms", color: "#2b8a3e"}
      - {from: r1, to: r2, label: "KEEPALIVE: agreed", time: "+18.8 ms", color: "#2b8a3e"}
    mark: {r1: {text: "up (Established)", tone: ok}, r2: {text: "up (Established)", tone: ok}}
  - caption: "Each side would now send its routes in UPDATEs. In this lab neither has a policy to advertise anything yet, so each sends only an empty UPDATE, End-of-RIB: \"that's all I have\"."
    send:
      - {from: r1, to: r2, label: "End-of-RIB (empty UPDATE)", time: "+3.9 s", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "End-of-RIB (empty UPDATE)", time: "+4.8 s", color: "#2b8a3e"}
  - caption: "After that BGP goes quiet. Only a small KEEPALIVE crosses each way every 3 s, a third of the 9 s hold time, to prove each side is still there."
    send:
      - {from: r2, to: r1, label: "KEEPALIVE: still here", time: "+39.0 s", color: "#2b8a3e"}
      - {from: r1, to: r2, label: "KEEPALIVE: still here", time: "+42.0 s", color: "#2b8a3e"}
  - caption: "We made r2 go silent with the link still up. Nothing arrives from r2 for the whole 9 s hold time, so r1 closes the session with NOTIFICATION code 4, Hold Timer Expired, and would forget every route r2 had sent."
    send: [{from: r1, to: r2, label: "give up: hold timer (NOTIF 4)", time: "+47.9 s", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 4 (Hold Timer Expired)}}]
    mark: {r1: {text: "down (Idle)", tone: bad}, r2: {text: silent, tone: bad}}
```

```quiz
question: "r1 and r2 have been Established for an hour and nothing has changed. What crosses the link between them?"
choices:
  - text: "A full copy of each routing table every 30 minutes"
    why: "That's how link-state protocols refresh their maps. BGP sends each route once and only sends an UPDATE again when something changes."
  - text: "Only KEEPALIVE messages"
    correct: true
    why: "Once routes are exchanged, BGP goes quiet. KEEPALIVEs prove each side is still there so the hold time never runs out."
  - text: "Nothing at all"
    why: "Without KEEPALIVEs the hold time would expire and the session would drop, taking every route with it."
```

```quiz
question: "r1's session to r2 sits in Active and never reaches Established. Which is the most likely cause?"
choices:
  - text: "r2 has no routes to send yet"
    why: "Having no routes doesn't stop a session forming. It reaches Established and simply carries no UPDATEs."
  - text: "The TCP connection to port 179 can't be made: a wrong address, missing configuration on r2, or a blocked port"
    correct: true
    why: "In Active, BGP's attempt to connect has failed and it is listening for the peer to connect instead, until its retry timer fires (RFC 4271 §8.2.2). Every OPEN rides on TCP, so if TCP never connects the session never gets past this point."
  - text: "The two routers have different hold times"
    why: "Hold times are negotiated in the OPEN: each side uses the lower of the two, so a difference alone never blocks the session."
```

### A real session, captured

The card above is tidy. Here is what two Nokia SR Linux routers really sent. The capture was taken with
tcpdump on r1's link to r2 in the first BGP lab series (`bgp-ebgp-fundamentals`). Its timers lab
was solved, so r1 asks for a 9-second hold time. Then r1's session to r2 was switched off and on
again. The times are from one run and differ from run to run.

```show
title: A captured session restart between r1 and r2
text: Step through what tcpdump saw on r1's link to r2 when r1's session was switched off and on again.
simplifies: TCP acknowledgments, r2's first refused reconnection attempt and all but a few KEEPALIVEs are left out; the times are from one run.
scene:
  type: ladder
  from: "bgp-ebgp-fundamentals, timers lab solved, tcpdump on r1's link to r2 (the run this card cites)"
  parties: [{r1: "r1 (AS 65001)"}, {r2: "r2 (AS 65002)"}]
start: {mark: {r1: {text: "up (Established)", tone: ok}, r2: {text: "up (Established)", tone: ok}}}
tables:
  "r1: routes from r2":
    columns: [prefix, state]
    rows:
      - ["10.255.0.2/32", usable]
      - ["192.168.2.0/24", usable]
simulate:
  - caption: "r1's neighbor is disabled. r1 sends a 21-byte NOTIFICATION that says why, then closes the TCP connection, and each side forgets the other's routes."
    send:
      - {from: r1, to: r2, label: "goodbye: admin shutdown (6/2)", time: "0.0 s", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Length: 21 bytes, Error code: 6 (Cease), Subcode: 2 (Admin Shutdown)}}
    mark: {r1: {text: "down (Idle)", tone: bad}, r2: {text: "down (Idle)", tone: bad}}
    tables: {"r1: routes from r2": {del: ["10.255.0.2/32", "192.168.2.0/24"]}}
  - caption: "The neighbor is enabled again and r2's next try gets through. r2 opens a TCP connection to destination port 179 on r1. Like every BGP packet in this capture, it leaves with a Time to Live (TTL) of 1."
    send:
      - {from: r2, to: r1, label: "TCP SYN to port 179", time: "29.6 s", color: "#1c7ed6", pdu: {proto: TCP SYN, Source: "10.0.12.1:41067", Destination: "10.0.12.0:179", TTL: 1}}
      - {from: r1, to: r2, label: SYN-ACK, time: "29.6 s", color: "#1c7ed6"}
    mark: {r1: {text: "connecting", tone: info}, r2: {text: "connecting", tone: info}}
  - caption: "Each side sends a 49-byte OPEN. r2 offers a 90-second hold time and r1 offers 9. That isn't an error: both use the smaller one, 9 seconds."
    send:
      - {from: r2, to: r1, label: "OPEN: hold 90 s", time: "29.6 s", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65002, Hold time: 90 s, BGP ID: 10.255.0.2, Capabilities: "GR, MP IPv4, Refresh, 4-byte AS"}}
      - {from: r1, to: r2, label: "OPEN: hold 9 s", time: "29.6 s", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65001, Hold time: 9 s, BGP ID: 10.255.0.1, Capabilities: "GR, MP IPv4, Refresh, 4-byte AS"}, new: [Hold time]}
    mark: {r1: {text: "OPENs sent", tone: info}, r2: {text: "OPENs sent", tone: info}}
  - caption: "A 19-byte KEEPALIVE each way accepts the other side's OPEN. The session is Established again."
    send:
      - {from: r2, to: r1, label: "KEEPALIVE: agreed", time: "29.6 s", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
      - {from: r1, to: r2, label: "KEEPALIVE: agreed", time: "29.6 s", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
    mark: {r1: {text: "up (Established)", tone: ok}, r2: {text: "up (Established)", tone: ok}}
  - caption: "r1 sends one 52-byte UPDATE with both of its prefixes, then an empty 23-byte UPDATE, the End-of-RIB marker. r2 does the same 0.6 s later."
    send:
      - {from: r1, to: r2, label: "UPDATE: 2 prefixes", time: "34.0 s", color: "#2b8a3e", pdu: {proto: BGP UPDATE, ORIGIN: IGP, AS_PATH: 65001, NEXT_HOP: 10.0.12.0, NLRI: [10.255.0.1/32, 192.168.1.0/24]}}
      - {from: r2, to: r1, label: "UPDATE: 2 prefixes", time: "34.6 s", color: "#2b8a3e", pdu: {proto: BGP UPDATE, ORIGIN: IGP, AS_PATH: 65002, NEXT_HOP: 10.0.12.1, NLRI: [10.255.0.2/32, 192.168.2.0/24]}}
    tables: {"r1: routes from r2": {set: [["10.255.0.2/32", usable], ["192.168.2.0/24", usable]]}}
  - caption: "From then on the link carries only KEEPALIVEs, about 3 seconds apart in each direction: one third of the 9-second hold time."
    send:
      - {from: r1, to: r2, label: "KEEPALIVE: still here", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "KEEPALIVE: still here", color: "#2b8a3e"}
```

Four things in that capture are worth remembering:

1. **The session closed politely.** r1's 21-byte `NOTIFICATION` is the 19-byte header plus one byte
   of code and one of subcode. It carried code 6, Cease, subcode 2, Administrative Shutdown, so r2
   could log exactly why.
2. **The hold times disagreed, and nothing failed.** Each side uses the smaller value, 9 seconds. It
   then sends a `KEEPALIVE` about every 3 seconds, the one third that RFC 4271 §10 suggests.
3. **Each `OPEN` listed four capabilities.** They were Graceful Restart (keep using routes
   while a session restarts), Multiprotocol Extensions for IPv4 unicast (the address families at the
   end of this lesson), Route Refresh and 4-octet AS numbers. So even this plain IPv4 session announces the
   4-byte support from the box above.
4. **The BGP packets left with an IP Time to Live (TTL) of 1.** That is the usual habit for sessions
   between two ASes, described under eBGP and iBGP below.

After the `KEEPALIVE`s each side sent a 52-byte `UPDATE` with its two prefixes and then a 23-byte
`UPDATE` with nothing in it. The empty one is the **End-of-RIB** marker of RFC 4724 §2. A Routing
Information Base (RIB) is a table of routes; the three tables section below has more. The marker is
an `UPDATE` of the minimum length that means "that is everything I have for now". Here is r1's
`UPDATE`, field by field, with the values from the capture:

```figure
type: header
title: r1's UPDATE to r2 from the capture, 52 bytes
note: "Layout from RFC 4271 §4.3."
fields:
  - {name: Marker, bytes: 16, value: "all ones", about: "16 bytes of 0xFF, kept for compatibility"}
  - {name: Length, bits: 16, value: 52, about: "The whole message in bytes, header included"}
  - {name: Type, bits: 8, value: 2, about: "2 is UPDATE"}
  - {name: Withdrawn Routes Length, bits: 16, value: 0, short: "Wdr len", about: "Bytes of withdrawn prefixes that follow: none in this UPDATE"}
  - {name: Total Path Attribute Length, bits: 16, value: 20, short: "Attr len", about: "Bytes of path attributes that follow"}
  - {name: ORIGIN, bytes: 4, value: IGP, about: "Flags 0x40, type 1, length 1, value 0 (IGP)"}
  - {name: AS_PATH, bytes: 9, value: "65001", about: "Flags 0x40, type 2, length 6: one AS_SEQUENCE segment holding one 4-byte ASN"}
  - {name: NEXT_HOP, bytes: 7, value: "10.0.12.0", highlight: true, about: "Flags 0x40, type 3, length 4: r1's own address on the link"}
  - {name: NLRI, bytes: 9, value: "10.255.0.1/32, 192.168.1.0/24", highlight: true, about: "Each prefix is its length in bits, then only the bytes that length needs: 5 bytes for the /32, 4 for the /24"}
```

The bytes add up: 19 of header, 2 and 2 of length fields, 20 of attributes and 9 of prefixes make
52. Notice that the prefixes come last and share one set of attributes. Every prefix in one
`UPDATE` has the same path; a prefix with a different `AS_PATH` or next hop needs an `UPDATE` of its
own. Withdrawing a route is the same message used the other way round: the prefix goes in the
Withdrawn Routes field and no attributes are needed, because a route that's gone has no path.

## eBGP and iBGP

A session between routers in **different** ASes is **external BGP (eBGP)**. A session between two
routers in the **same** AS is **internal BGP (iBGP)**. Same protocol, different rules.

An AS with several border routers needs them all to know what the others learned: r1 hears a route
from one provider, and r4 on the far side of the network has to know about it too. iBGP carries it
across. The IGP still runs underneath, and its job changes: it no longer carries the Internet's
routes, only the way to reach the other routers inside the AS.

```mermaid
flowchart LR
  subgraph X["AS 65001"]
    r1 ---|iBGP| r2
  end
  subgraph Y["AS 65002"]
    r3
  end
  r2 ---|eBGP| r3
```

One iBGP rule matters a lot: a router **doesn't pass a route learned over iBGP to another iBGP
peer**. That prevents loops inside the AS, but it means every iBGP router needs a session with every
other: a **full mesh**. Ten routers need 45 sessions; a hundred need 4950. A **Route Reflector
(RR)** fixes that: it's allowed to pass iBGP routes on, so every router just peers with the RR, like
a newsroom where reporters file with the editor instead of phoning each other.

<details class="deeper"><summary>Going deeper: why iBGP needs that rule, and the session arithmetic</summary>

Between ASes, the `AS_PATH` catches loops: each AS adds its number, and a router that sees its own
number drops the route. Inside one AS nobody adds anything to `AS_PATH`, so a route passed from
iBGP peer to iBGP peer could circle forever without any field changing. RFC 4271 §9.2 therefore
forbids passing an iBGP-learned route to another iBGP peer, which is often called **iBGP split
horizon**.

The price is the full mesh: *n* routers need *n*(*n*−1)/2 sessions, and every new router means
touching every existing one. Two fixes exist:

- **Route reflection** (RFC 4456): a reflector may pass iBGP routes on, and stamps them with two
  new attributes, `ORIGINATOR_ID` and `CLUSTER_LIST`, that do the loop-catching job `AS_PATH` can't.
  This is the fix that `bgp-ibgp-route-reflection-route-reflection` builds.
- **Confederations** (RFC 5065): split the AS into sub-ASes that talk a form of eBGP to each
  other, so `AS_PATH` catches loops again. The outside world still sees one AS.

eBGP and iBGP also differ on the wire. Implementations commonly send eBGP packets with a TTL of 1,
because the peer is expected to be directly connected. They send iBGP packets with a normal TTL,
because iBGP peers are usually several hops apart, loopback to loopback. FRRouting (FRR), for
example, uses TTL 1 for eBGP and 255 for iBGP unless you configure otherwise (FRR source), and
the SR Linux capture above shows TTL 1 on an eBGP session.

</details>

The rule and the fix, acted out on three routers in one AS:

```show
title: iBGP doesn't pass routes on, unless a route reflector does
text: Step through a route learned at r1 trying to reach r3 across AS 65001.
simplifies: The IGP that carries the routers' own addresses is not shown, and every session is already Established.
stage:
  nodes:
    x1: {at: [40, 40], label: "AS 65002"}
    r1: {at: [40, 220], label: "AS 65001"}
    r2: {at: [260, 220], label: "AS 65001"}
    r3: {at: [480, 220], label: "AS 65001"}
  links: [{x1-r1: eBGP}, {r1-r2: iBGP}, {r2-r3: iBGP}]
tables:
  "Who knows 198.51.100.0/24":
    columns: [router, has it]
    rows:
      - [r1, "no"]
      - [r2, "no"]
      - [r3, "no"]
simulate:
  - caption: x1 in AS 65002 announces 198.51.100.0/24 to r1 over eBGP.
    send: [{from: x1, to: r1, label: "UPDATE 198.51.100.0/24", color: "#2b8a3e"}]
    tables: {"Who knows 198.51.100.0/24": {set: [[r1, "yes, from eBGP"]]}}
  - caption: r1 passes it to its iBGP peer r2. A route learned over eBGP may go to every iBGP peer.
    send: [{from: r1, to: r2, label: UPDATE, color: "#2b8a3e"}]
    tables: {"Who knows 198.51.100.0/24": {set: [[r2, "yes, from iBGP"]]}}
  - caption: r2 learned the route over iBGP, so the iBGP rule stops it passing the route to r3. Without an r1–r3 session (a full mesh), r3 never hears of the prefix.
    send: [{from: r2, to: r3, label: UPDATE, color: "#c92a2a", drop: "learned via iBGP"}]
  - caption: Make r2 a route reflector with r1 and r3 as its clients. A reflector is allowed to pass iBGP routes on, so now r3 learns the prefix too.
    ports: {r2:r3: {text: "RR client", tone: ok}, r2:r1: {text: "RR client", tone: ok}}
    send: [{from: r2, to: r3, label: "UPDATE (reflected)", color: "#2b8a3e"}]
    tables: {"Who knows 198.51.100.0/24": {set: [[r3, "yes, reflected"]]}}
```

```quiz
question: "AS 65001 has r1, r2 and r3, with iBGP sessions r1–r2 and r2–r3 only, and no route reflector. r1 learns a prefix over eBGP. Which routers end up with it?"
choices:
  - text: "r1, r2 and r3"
    why: "r2 learned the prefix over iBGP, and a router doesn't pass iBGP-learned routes to another iBGP peer, so r3 never gets it."
  - text: "r1 and r2 only"
    correct: true
    why: "r1 passes its eBGP route to its iBGP peer r2, but r2 may not pass it on to r3. Fixing that needs an r1–r3 session or r2 as a route reflector."
  - text: "Only r1"
    why: "An eBGP-learned route is passed to every iBGP peer, so r2 does get it."
```

## Routes and path attributes

A BGP route is a **prefix**, such as 203.0.113.0/24, plus a bundle of **path attributes**: facts
about how to get there and how much to like it. The standards call the prefix part **Network Layer
Reachability Information (NLRI)**. The attributes you'll meet first:

| Attribute | Example | What it's for |
|---|---|---|
| AS_PATH | 65002 65003 | the ASes the route has crossed, newest first |
| NEXT_HOP | 10.0.1.1 | where to send packets for this prefix |
| LOCAL_PREF | 200 | how much *my* AS likes this route; higher wins; iBGP only |
| Multi-Exit Discriminator (MED) | 50 | a hint to a neighbor AS about which entry to use; lower wins |
| origin | IGP | how the route first entered BGP |
| communities | 65001:100 | tags that carry meaning between networks |

<details class="deeper"><summary>Going deeper: the four kinds of path attribute</summary>

Every path attribute travels in the `UPDATE` as a small type–length–value record. Its first byte is
a set of flags that tells a router what to do with an attribute it has never heard of (RFC 4271
§5):

| Category | Must every router understand it? | Example | What an unknown one does |
|---|---|---|---|
| well-known mandatory | yes, and every route must carry it | `ORIGIN`, `AS_PATH`, `NEXT_HOP` | can't happen; a missing one was a session-ending error in RFC 4271 (`NOTIFICATION` code 3), and RFC 7606 §3 now treats the routes as withdrawn instead |
| well-known discretionary | yes, but it may be absent | `LOCAL_PREF`, `ATOMIC_AGGREGATE` | can't happen |
| optional transitive | no | communities, `AS4_PATH`, large communities | passed on unchanged, with the *partial* bit set |
| optional non-transitive | no | `MULTI_EXIT_DISC` (MED), `ORIGINATOR_ID` | quietly dropped, not passed on |

The category is written into the first byte of every attribute, its flags:

```figure
type: header
width: 8
title: The Attribute Flags byte, as sent in r1's captured ORIGIN, 0x40
note: "Layout from RFC 4271 §4.3."
fields:
  - {name: Optional, bits: 1, value: 0, short: O, about: "1 = optional, 0 = well-known"}
  - {name: Transitive, bits: 1, value: 1, short: T, highlight: true, about: "1 = pass it on even if not understood; always 1 for well-known attributes"}
  - {name: Partial, bits: 1, value: 0, short: P, about: "Set when some router on the way passed on an optional transitive attribute it didn't understand"}
  - {name: Extended Length, bits: 1, value: 0, short: E, about: "1 = the attribute's length field is 2 bytes instead of 1"}
  - {name: Unused, bits: 4, value: 0, about: "Sent as zero"}
```

All three attributes in r1's captured `UPDATE` had flags 0x40: well-known, so the transitive bit is
set and the optional bit is clear. By the same rules a community is sent with 0xC0 (optional and
transitive) and a MED with 0x80 (optional, not transitive).

The transitive flag is what let
communities and 4-byte paths spread across the Internet while old routers that knew nothing about
them were still in service: an old router simply carries them through.

`LOCAL_PREF` is listed as "well-known" but is only ever sent to iBGP peers; it is stripped
on eBGP sessions, because one AS's preferences mean nothing to another.

</details>

The **AS_PATH** does two jobs. First, it's BGP's loop detector: a router that sees its own ASN in an
incoming path rejects the route, because accepting it would mean a loop. Second, its length is a
rough measure of distance: fewer ASes usually means nearer.

The **NEXT_HOP** catches people out. eBGP sets it to the sending router's address. iBGP passes it on
unchanged, so r4 deep inside the AS may get a next hop on another network's link that it has no
route to. Then the route is useless. The fix is to have the border router put its own address in
(**next-hop-self**), or to make sure the IGP carries the link.

Here are both jobs of the two attributes, loop detection and the next hop, on small examples.

```show
title: AS_PATH stops a loop
text: Step through 203.0.113.0/24 going round three ASes.
simplifies: One router per AS, and each AS accepts and passes on everything; real policy would filter much of this.
stage:
  nodes:
    r1: {at: [60, 200], label: "AS 65001"}
    r2: {at: [260, 40], label: "AS 65002"}
    r3: {at: [460, 200], label: "AS 65003"}
  links: [r1-r2, r2-r3, r1-r3]
simulate:
  - caption: r1 owns 203.0.113.0/24 and announces it to r2. Leaving AS 65001, the route's AS_PATH is 65001.
    send: [{from: r1, to: r2, label: "path 65001", color: "#2b8a3e"}]
  - caption: r2 passes it on to r3, adding its own ASN to the front. The path is now 65002 65001, newest first.
    send: [{from: r2, to: r3, label: "path 65002 65001", color: "#2b8a3e"}]
  - caption: r3 passes it on round the triangle, back to r1. r1 sees its own ASN, 65001, in the path and rejects the route, because accepting it would make a loop.
    send: [{from: r3, to: r1, label: "path 65003 65002 65001", color: "#c92a2a", drop: "own AS in path"}]
```

```show
title: iBGP keeps the next hop, so r4 can't reach it
text: Step through a route from AS 65002 crossing AS 65001 from r1 to r4.
simplifies: The IGP inside AS 65001 is assumed to carry the loopbacks but not the eBGP link 10.0.1.0/30.
stage:
  nodes:
    x1: {at: [40, 130], label: "AS 65002, 10.0.1.1"}
    r1: {at: [250, 130], label: "border, 10.255.0.1"}
    r4: {at: [460, 130], label: "inside AS 65001"}
  links: [{x1-r1: eBGP}, {r1-r4: iBGP}]
tables:
  "r4: 198.51.100.0/24":
    columns: [field, value]
    rows:
      - [next hop, "-"]
      - [usable, "-"]
simulate:
  - caption: x1 announces 198.51.100.0/24 over eBGP. eBGP sets NEXT_HOP to the sender's own address, 10.0.1.1.
    send: [{from: x1, to: r1, label: "NEXT_HOP 10.0.1.1", color: "#2b8a3e"}]
  - caption: r1 passes the route to r4 over iBGP and leaves NEXT_HOP as it was. r4 has no route to 10.0.1.1, which sits on another network's link, so the route is useless.
    send: [{from: r1, to: r4, label: "NEXT_HOP 10.0.1.1", color: "#2b8a3e"}]
    tables: {"r4: 198.51.100.0/24": {set: [[next hop, "10.0.1.1"], [usable, "no: next hop unreachable"]]}}
  - caption: With next-hop-self, r1 writes its own loopback 10.255.0.1 as the next hop. The IGP carries that address, so r4 can use the route.
    ports: {r1:r4: {text: next-hop-self, tone: ok}}
    send: [{from: r1, to: r4, label: "NEXT_HOP 10.255.0.1", color: "#2b8a3e"}]
    tables: {"r4: 198.51.100.0/24": {set: [[next hop, "10.255.0.1"], [usable, "yes"]]}}
```

```quiz
question: "A router in AS 65003 receives 203.0.113.0/24 with AS_PATH 65002 65001. Which AS first announced the prefix?"
choices:
  - text: "AS 65002"
    why: "AS 65002 is the newest entry: the AS that sent the route to AS 65003. Each AS adds its number to the front."
  - text: "AS 65001"
    correct: true
    why: "The AS_PATH reads newest first, so the last number is where the route started: the origin AS."
  - text: "AS 65003"
    why: "The receiving AS isn't in the path yet; it adds 65003 only when it announces the route to someone else."
```

```quiz
question: "r4 learns a route over iBGP from border router r1, with NEXT_HOP set to the provider's address on the r1–provider link. The IGP doesn't carry that link. What happens on r4?"
choices:
  - text: "r4 forwards to r1 anyway, because r1 sent the route"
    why: "BGP forwards toward NEXT_HOP, not toward whoever sent the update. With no route to NEXT_HOP, r4 has nowhere to send the packets."
  - text: "The route is held but not used, because its next hop is unreachable"
    correct: true
    why: "A BGP route is only usable if the router can reach its next hop. next-hop-self on r1, or carrying the link in the IGP, fixes it."
  - text: "r4 rewrites NEXT_HOP to r1's loopback itself"
    why: "Next-hop-self is set on the router that sends the route, r1, not on the receiver."
```

## Why BGP is policy, not shortest path

OSPF picks the path with the lowest cost. BGP picks the route that **your policy** likes best. Policy
often follows the money. Every link between two ASes is one of three business relationships:

| Relationship | Who pays | What you send them |
|---|---|---|
| **customer** | they pay you | everything: all your routes |
| **peer** | nobody; you swap traffic free | only your own and your customers' routes |
| **transit** (provider) | you pay them | only your own and your customers' routes |

So you prefer a route from a customer (they pay you to carry it) over a peer (free), over a transit
provider (costs you money), even if the transit path is shorter. And you never pass a route from one
provider or peer on to another; doing so would make you carry, unpaid, traffic between two networks
that should sort it out themselves. That's **valley-free** routing, and breaking it is a **route
leak**, a topic of module 09.

<details class="deeper"><summary>Going deeper: a real route leak</summary>

On 24 June 2019 a small Pennsylvania ISP (AS 33154) ran a "BGP optimizer", a tool
that split real Internet prefixes into more-specific routes for its own use. It announced them to
its customer, Allegheny Technologies (AS 396531). That customer also bought transit from Verizon
(AS 701), and passed the routes up to Verizon: a customer re-announcing one provider's routes to
another, exactly the valley this section forbids.

Verizon accepted them and
passed them on. Because more-specific prefixes always win in forwarding, traffic for parts of
Cloudflare and many other networks was pulled through the small network (Cloudflare's write-up is under Reference).
Module 09 (`inet-route-leaks`) recreates a leak and the filters that stop it.

</details>

Valley-free routing comes down to one rule about which routes go where. Step through it from your
own AS's point of view.

```show
title: "Who gets which routes: customers, peers and transit"
text: Step through r1 (your AS) deciding where to announce routes from each kind of neighbor.
simplifies: One router stands for each AS, and every announcement that policy allows is drawn; LOCAL_PREF and filters are not shown.
stage:
  nodes:
    prov: {at: [250, 30], label: "transit provider"}
    r1: {at: [250, 150], label: "your AS 65001"}
    peer: {at: [460, 150], label: "peer"}
    cust: {at: [250, 270], label: "customer"}
  links: [{prov-r1: you pay}, {r1-peer: free}, {r1-cust: they pay}]
simulate:
  - caption: Your customer announces its prefix. A customer pays you, so you announce its routes to everyone, your provider and your peer included.
    send:
      - {from: cust, to: r1, label: customer route, color: "#2b8a3e"}
      - {from: r1, to: prov, label: customer route, color: "#2b8a3e", at: 0.7}
      - {from: r1, to: peer, label: customer route, color: "#2b8a3e", at: 0.7}
  - caption: Your peer announces its prefix. You give it to your customer, who pays you for a full view.
    send:
      - {from: peer, to: r1, label: peer route, color: "#1c7ed6"}
      - {from: r1, to: cust, label: peer route, color: "#1c7ed6", at: 0.7}
  - caption: You do not pass the peer's route to your provider. That would make you carry, unpaid, traffic between your provider and your peer. Doing it anyway is a route leak.
    send: [{from: r1, to: prov, label: peer route, color: "#c92a2a", drop: "not valley-free"}]
  - caption: The same goes for your provider's routes. Your customer gets them; your peer doesn't.
    send:
      - {from: prov, to: r1, label: transit route, color: "#1c7ed6"}
      - {from: r1, to: cust, label: transit route, color: "#1c7ed6", at: 0.7}
      - {from: r1, to: peer, label: transit route, color: "#c92a2a", at: 0.7, drop: "not valley-free"}
```

Here's the subtle bit: a router *accepts*, *prefers* and *announces* routes only according to
policy, the filters you write. RFC 8212 made "nothing without a policy" the default for eBGP.
Routers that follow it won't accept or announce anything over eBGP until a policy says so. So a new
eBGP session that comes up with zero routes usually means "no policy yet".

Why such a strict default? The old habit of sending and accepting everything came from the early
Internet, when operators wanted every network to reach every other. As the Internet became more
densely connected, one misbehaving router became a much bigger risk
([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)). So RFC 8212 makes silence the
default.

It costs some work on every new session. And it only catches a *missing* policy: the
authors say themselves that it can't protect you from a wrong one.

```quiz
question: "Your AS learns a route from a peer. Which neighbors should you announce it to?"
choices:
  - text: "Everyone: your customers, other peers and your transit providers"
    why: "Announcing it to a provider or another peer would make you carry their traffic for free. That's a route leak."
  - text: "Only your customers"
    correct: true
    why: "Customers pay you for reachability, so they get everything. Routes from peers and providers go to customers only."
  - text: "Nobody: peer routes are for your own use only"
    why: "Your customers expect to reach your peers' networks through you, so withholding them would break the service they pay for."
```

```quiz
question: "A new eBGP session on a router that follows RFC 8212 reaches Established, but no routes are exchanged. Why?"
choices:
  - text: "The session is still finishing the TCP handshake"
    why: "Established means TCP and the OPEN exchange are already done; the session is fully up."
  - text: "No import or export policy has been written yet"
    correct: true
    why: "RFC 8212 makes eBGP accept and announce nothing until a policy allows it, so a fresh session carries no routes."
  - text: "eBGP waits for the hold time to pass before sending UPDATEs"
    why: "The hold time is how long to wait for a message before giving up; it never delays UPDATEs."
```

## Choosing one route: best path

When several peers offer the same prefix, a router compares them step by step and stops at the
first difference. The order, roughly:

```mermaid
flowchart TD
  A["highest LOCAL_PREF<br/>(what my AS prefers)"] --> B["shortest AS_PATH"]
  B --> C["lowest origin<br/>(IGP before incomplete)"]
  C --> D["lowest MED<br/>(from the same neighbor AS)"]
  D --> E["eBGP before iBGP"]
  E --> F["nearest next hop<br/>(lowest IGP cost)"]
  F --> G["lowest router ID:<br/>the tie-breaker"]
```

LOCAL_PREF comes first because it's *your* decision about *your* exits. Prepending your own ASN
several times to the AS_PATH makes a route look longer, so others prefer a different way in: a
polite request, not a command.

<details class="deeper"><summary>Going deeper: the full decision list a real router runs</summary>

The diagram above is the core of RFC 4271 §9.1.2.2. Real implementations add steps before and
between. FRR, which the `-frr` labs run, compares two paths in this order and stops at the first
difference:

1. A route whose next hop it can't reach is not a candidate at all.
2. Highest **weight**: a Cisco-style, purely local number that is never sent to any peer.
3. Highest `LOCAL_PREF` (100 if absent).
4. A route this router originated itself (a `network` statement, redistribution or aggregate).
5. Shortest `AS_PATH` (an `AS_SET` counts as one hop; confederation segments don't count).
6. Lowest `ORIGIN`: IGP (`i`) before EGP (`e`) before incomplete (`?`).
7. Lowest MED, compared only between routes from the same neighboring AS unless you say otherwise.
8. eBGP before iBGP.
9. Lowest IGP cost to the next hop.
10. If multipath is on and everything so far ties, the routes are shared over Equal-Cost Multi-Path (ECMP); the steps below
    then only pick which one is shown as "best".
11. Older eBGP route (prefer the stable one), then lowest router ID, then shortest
    `CLUSTER_LIST`, then lowest peer address. FRR's own documentation says "higher" for that last
    step, but the 10.4 source (`bgp_route.c`, which compares the two addresses and keeps the
    smaller) picks the lower, as RFC 4271 §9.1.2.2 says.

SR Linux documents its own order: after validity it compares its route-table preference, then
`LOCAL_PREF`, `AS_PATH` length, `ORIGIN`, MED, eBGP over iBGP, next-hop cost and a few
platform-specific checks, then router ID and peer address. It has no weight. The full list, with
what each step is for, is in `bgp-reading-ibgp-and-best-path`.

</details>

Watch the comparison stop at the first difference:

```show
title: Best path stops at the first difference
text: Step through edge1 choosing between two routes to 198.51.100.0/24, from a run of the decision-localpref lab after its task.
simplifies: Only the first steps of the decision are shown. edge1 is SR Linux; an eBGP path with no LOCAL_PREF set counts as the default, 100.
scene:
  type: table
  from: "bgp-best-path-decision-localpref, VM run after Task 1, edge1 route detail"
tables:
  "edge1: routes to 198.51.100.0/24":
    columns: [via, LOCAL_PREF, AS path, ORIGIN, result]
    rows:
      - ["isp1 (10.0.1.1)", "200", "65100 65300", "i", "?"]
      - ["isp2 (10.0.2.1)", "not set (100)", "65200 65300", "i", "?"]
simulate:
  - caption: "Two providers offer the same prefix. Task 1's import policy gave routes from isp1 LOCAL_PREF 200; isp2's route has none, so it counts as 100."
    mark: {"edge1: routes to 198.51.100.0/24": {"isp1 (10.0.1.1)": {LOCAL_PREF: info}, "isp2 (10.0.2.1)": {LOCAL_PREF: info}}}
  - caption: "Step 1 compares LOCAL_PREF. 200 beats 100, so the route via isp1 wins right there. edge1 prints the reason on the loser: Tie Break Reason: local-pref."
    tables: {"edge1: routes to 198.51.100.0/24": {set: [["isp1 (10.0.1.1)", "200", "65100 65300", "i", "Best,Valid,Used"], ["isp2 (10.0.2.1)", "not set (100)", "65200 65300", "i", "lost: local-pref"]]}}
    mark: {"edge1: routes to 198.51.100.0/24": {"isp1 (10.0.1.1)": {LOCAL_PREF: ok, result: ok}, "isp2 (10.0.2.1)": {LOCAL_PREF: bad, result: bad}}}
  - caption: "The AS paths are the same length and the ORIGINs match, but that no longer matters: the decision stopped at the first difference, and the later steps are never looked at."
    mark: {"edge1: routes to 198.51.100.0/24": {"isp1 (10.0.1.1)": {AS path: muted, ORIGIN: muted}, "isp2 (10.0.2.1)": {AS path: muted, ORIGIN: muted}}}
```

```quiz
question: "r1 has two routes to a prefix: LOCAL_PREF 100 with AS_PATH length 1, and LOCAL_PREF 150 with AS_PATH length 4. Which does it choose?"
choices:
  - text: "The one with AS_PATH length 1, because shorter is nearer"
    why: "AS_PATH length is only compared if LOCAL_PREF ties. Here it doesn't, so the path length never gets checked."
  - text: "The one with LOCAL_PREF 150"
    correct: true
    why: "LOCAL_PREF is the first step and higher wins. The decision stops at the first difference."
  - text: "Both, sharing the traffic"
    why: "Sharing needs the routes to tie on every step up to the multipath point; these differ at the very first step."
```

```quiz
question: "AS 65001 prepends its own ASN three times on routes it sends to one provider. What does that do?"
choices:
  - text: "Forces every other network to avoid that provider"
    why: "Other networks compare LOCAL_PREF first. If one prefers that provider by policy, the longer path won't change its mind."
  - text: "Makes the path look longer, so networks that tie on LOCAL_PREF tend to come in another way"
    correct: true
    why: "Prepending only lengthens AS_PATH, which counts for networks whose earlier steps tie. That's why it's called a polite request."
  - text: "Makes AS 65001 reject its own routes as loops"
    why: "Loop detection is done by the receiver, which looks for its own ASN. Seeing 65001 several times doesn't bother any other AS."
```

## Three tables: what a BGP router keeps

RFC 4271 §3.2 splits what a BGP router knows into three parts, each a
**RIB**. Most "where did my route go?" questions come down to which of the three a route reached.

| Table | How many | What's in it |
|---|---|---|
| **Adj-RIB-In** | one per peer | every route that peer sent, before any of your policy |
| **Loc-RIB** | one | the routes you picked, after import policy and best path; their next hop must be reachable |
| **Adj-RIB-Out** | one per peer | what your export policy lets you send to that peer |

A route can stop at each step. Import policy can reject it, so it never reaches the Loc-RIB. It can
be accepted but lose the best-path comparison. It can be best and still be held back from one peer by
export policy.

And only the winner moves on: by default a BGP router tells each peer one route per
prefix, its own best, not every option it heard. That is why a router far away never sees the backup
paths your router holds: they stay in your Adj-RIB-In. An extension, Additional Paths (ADD-PATH) in
RFC 7911, lets two routers agree to send more than one. These basics don't need it;
`bgp-convergence-add-path` puts it to work.

```show
title: One prefix through r1's three tables
text: Step through 192.168.2.0/24 arriving at r1 from r2, from a run of the import-rfc8212 lab, before and after its import policy.
simplifies: One prefix and one peer; r1's own routes and the routes it sends are left out.
scene:
  type: table
  from: "bgp-ebgp-fundamentals-import-rfc8212, VM run before and after Task 1, r1 state"
tables:
  "r1: 192.168.2.0/24":
    columns: [table, holds, what r1 printed]
    rows:
      - [Adj-RIB-In from r2, "-", "-"]
      - [Loc-RIB, "-", "-"]
      - [route table (FIB), "-", "-"]
simulate:
  - caption: "r2 sends the prefix. It lands in r1's Adj-RIB-In for r2, exactly as sent: next hop 10.0.12.1, AS path 65002."
    tables: {"r1: 192.168.2.0/24": {set: [[Adj-RIB-In from r2, "yes", "received-routes 2"]]}}
    mark: {"r1: 192.168.2.0/24": {Adj-RIB-In from r2: ok}}
  - caption: "r1 has no import policy yet, so the route is rejected on its way to the Loc-RIB. r1 keeps the copy, but with no flags: it doesn't use it."
    tables: {"r1: 192.168.2.0/24": {set: [[Loc-RIB, "no", "Path 1: <> Rejected_Route"], [route table (FIB), "no", "absent"]]}}
    mark: {"r1: 192.168.2.0/24": {Loc-RIB: bad, route table (FIB): muted}}
  - caption: "With an import policy that accepts it, the route enters the Loc-RIB. It's the only path, so it is best."
    tables: {"r1: 192.168.2.0/24": {set: [[Loc-RIB, "yes, best", "<Best,Valid,Used,>"]]}}
    mark: {"r1: 192.168.2.0/24": {Loc-RIB: ok}}
  - caption: "The best path goes into the route table, the one packets actually use: a bgp route out ethernet-1/1.0. A ping from h1 to h2 now gets 3 replies out of 3."
    tables: {"r1: 192.168.2.0/24": {set: [[route table (FIB), "yes", "bgp, ethernet-1/1.0"]]}}
    mark: {"r1: 192.168.2.0/24": {route table (FIB): ok}}
```

```quiz
question: "203.0.113.0/24 is in r1's Adj-RIB-In from x but not in its Loc-RIB. Which could explain it?"
choices:
  - text: "r1's export policy toward y blocks the prefix"
    why: "Export policy decides what goes from the Loc-RIB into an Adj-RIB-Out. It can't keep a route out of the Loc-RIB."
  - text: "r1's import policy from x rejects it, or its next hop is unreachable"
    correct: true
    why: "Between the Adj-RIB-In and the Loc-RIB sit import policy and the best-path decision, and a route whose next hop can't be reached can't be used."
  - text: "The session to x isn't Established"
    why: "Without an Established session x couldn't have sent the route, so it wouldn't be in the Adj-RIB-In at all."
```

## Communities: tags on routes

A **community** is a label stuck on a route, written as two numbers such as 65001:100. It means
whatever the two networks agree it means: "learned from a customer", "don't announce this in
Europe", "set LOCAL_PREF to 80 at your end". Large communities (three numbers, such as
65001:1:100) make room for 4-byte ASNs. Policies match on communities, so one tag set at the
border steers decisions everywhere.

<details class="deeper"><summary>Going deeper: community formats and the well-known ones</summary>

A standard community (RFC 1997) is 4 bytes: by convention the first 2 hold the ASN that defines
the meaning and the last 2 a value, so `65001:100` means "value 100 as AS 65001 defines it". That
convention has no room for a 4-byte ASN, which is why **large communities** (RFC 8092) use 12
bytes: three 4-byte numbers, `ASN:function:value`. **Extended communities** (RFC 4360) are 8 bytes
with a type field; the MPLS VPN
modules use them as route targets.

A few standard values mean the same thing on every router, with no agreement needed:

| Name | Value | What a receiver does |
|---|---|---|
| `NO_EXPORT` | 65535:65281 | keep the route inside this AS (or confederation); never announce it over eBGP |
| `NO_ADVERTISE` | 65535:65282 | don't announce it to any peer at all |
| `NO_EXPORT_SUBCONFED` | 65535:65283 | don't announce it outside this sub-AS of a confederation |
| `BLACKHOLE` | 65535:666 | drop traffic to this prefix (RFC 7999), used against denial-of-service attacks |

Providers publish their own community lists (for example "tag `64500:70` to set local preference 70
inside our network", using a documentation ASN), which is how a customer steers traffic inside a
network it doesn't run.

</details>

A community is set in one place and acted on in another:

```show
title: A community set at the edge steers a choice inside
text: Step through a customer route tagged 65001:100 at r1 and matched at r2.
simplifies: Two routers of AS 65001 and one customer; the meaning of 65001:100 is whatever AS 65001 decides, here "learned from a customer".
stage:
  nodes:
    cust: {at: [40, 130], label: "customer AS 65010"}
    r1: {at: [250, 130], label: "AS 65001 edge"}
    r2: {at: [460, 130], label: "AS 65001 core"}
  links: [{cust-r1: eBGP}, {r1-r2: iBGP}]
tables:
  "r2: 198.51.100.0/24":
    columns: [field, value]
    rows:
      - [community, "-"]
      - [LOCAL_PREF, "-"]
simulate:
  - caption: The customer announces 198.51.100.0/24. r1's import policy knows this session is a customer, so it tags the route with 65001:100.
    send: [{from: cust, to: r1, label: "UPDATE 198.51.100.0/24", color: "#2b8a3e"}]
    ports: {r1:cust: {text: "tag 65001:100", tone: info}}
  - caption: The tag travels with the route over iBGP. r2 never sees the customer session, but its policy matches 65001:100 and sets LOCAL_PREF 200.
    send: [{from: r1, to: r2, label: "community 65001:100", color: "#2b8a3e"}]
    tables: {"r2: 198.51.100.0/24": {set: [[community, "65001:100"], [LOCAL_PREF, "200"]]}}
```

```quiz
question: "r1 tags customer routes with community 65001:100, and r2 sets LOCAL_PREF 200 on routes carrying it. Why not just set LOCAL_PREF on r1?"
choices:
  - text: "LOCAL_PREF can't be set on an eBGP import"
    why: "It can: an eBGP import policy is allowed to set LOCAL_PREF. The point of the community is somewhere else."
  - text: "The community records where the route came from, so any router can act on it, now or later, with its own policy"
    correct: true
    why: "One tag at the border lets r2, other routers, or export filters decide by origin without knowing which session the route came in on."
  - text: "Communities are compared before LOCAL_PREF in best path"
    why: "Communities aren't a best-path step at all; they only matter when a policy matches them."
```

## One protocol, many address families

BGP first carried only IPv4. **Multiprotocol BGP (MP-BGP)** lets one session carry other kinds of
route as well, each named by an **Address Family Identifier (AFI)** and a **Subsequent Address
Family Identifier (SAFI)**: IPv4 unicast, IPv6 unicast, and later the VPN
routes of the MPLS modules. The routes travel side by side, each with its own next hop.

```show
title: One session, two address families
text: Step through r1 sending IPv4 and IPv6 routes over one BGP session.
simplifies: One UPDATE per family; real IPv6 routes travel inside an MP_REACH_NLRI attribute of the UPDATE, which carries the family and the next hop.
stage:
  nodes:
    r1: {at: [80, 120], label: "AS 65001"}
    r2: {at: [440, 120], label: "AS 65002"}
  links: [{r1-r2: one session}]
tables:
  "r2: routes from r1":
    columns: [family, prefix, next hop]
    rows: []
simulate:
  - caption: In their OPEN messages, r1 and r2 both offer IPv4 unicast and IPv6 unicast. Both families are agreed for this one session.
    send:
      - {from: r1, to: r2, label: "OPEN: IPv4, IPv6", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "OPEN: IPv4, IPv6", color: "#1c7ed6"}
  - caption: r1 sends an IPv4 route with an IPv4 next hop.
    send: [{from: r1, to: r2, label: "IPv4 192.168.1.0/24", color: "#2b8a3e"}]
    tables: {"r2: routes from r1": {set: [[IPv4 unicast, "192.168.1.0/24", "10.0.12.0"]]}}
  - caption: Over the same session r1 sends an IPv6 route, labeled with its family and carrying its own IPv6 next hop.
    send: [{from: r1, to: r2, label: "IPv6 2001:db8:1::/48", color: "#2b8a3e"}]
    tables: {"r2: routes from r1": {set: [[IPv6 unicast, "2001:db8:1::/48", "2001:db8:12::1"]]}}
```

## Summary

- BGP carries routes between autonomous systems: independently run networks, each with its own number
  and its own routing policy. It shares what a network can reach, not how it is built inside.
- A session is configured by hand and runs over TCP port 179. The routers exchange OPEN and
  KEEPALIVE messages, send their routes once, and after that send only changes.
- If nothing arrives within the hold time, the router closes the session and forgets every route that
  peer sent.
- eBGP runs between ASes and iBGP inside one. A route learned over iBGP isn't passed to another iBGP
  peer, so an AS needs a full mesh or a route reflector.
- A route is a prefix plus path attributes. The AS_PATH stops loops and gives a rough distance, and the
  NEXT_HOP must be reachable or the route can't be used.
- BGP follows policy, and policy often follows money: prefer customers, then peers, then transit, and
  never pass one provider's or peer's routes to another.
- Best path compares routes step by step, with LOCAL_PREF before AS_PATH length, and stops at the first
  difference.
- A route passes from the Adj-RIB-In through import policy and best path to the Loc-RIB, and through
  export policy to the Adj-RIB-Out. Where it stopped tells you what to check.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Autonomous System (AS) | A set of routers under one administration with one routing policy | Autonomous systems and their numbers |
| Autonomous System Number (ASN) | The number that identifies an AS, 2 or 4 bytes long, public or private | Autonomous systems and their numbers |
| Peer (neighbor) | One of two routers that exchange routes over a BGP session | A session: two routers, one TCP connection |
| Hold time | How long a router waits without a message before it gives up on the session | A session: two routers, one TCP connection |
| eBGP and iBGP | BGP between routers in different ASes, and between routers in the same AS | eBGP and iBGP |
| Route Reflector (RR) | An iBGP router that is allowed to pass iBGP routes on, which replaces the full mesh | eBGP and iBGP |
| Path attribute | A fact attached to a route, such as AS_PATH, NEXT_HOP or LOCAL_PREF | Routes and path attributes |
| AS_PATH | The list of ASes a route has crossed, newest first | Routes and path attributes |
| Valley-free routing | Never passing a route from one provider or peer on to another | Why BGP is policy, not shortest path |
| LOCAL_PREF | How much your own AS likes a route; higher wins, and it is sent over iBGP only | Choosing one route: best path |
| Routing Information Base (RIB) | A table of routes; BGP has the Adj-RIB-In, the Loc-RIB and the Adj-RIB-Out | Three tables: what a BGP router keeps |
| Community | A label on a route that policies match on | Communities: tags on routes |

## Check your understanding

1. A router in AS 65001 gets an `UPDATE` for 198.51.100.0/24 with AS_PATH 65002 65001 65003. What
   does it do?

   <details class="deeper"><summary>Answer</summary>

   It rejects the route: its own ASN is in the path, so accepting it would make a loop.

   </details>

2. Your AS has two routes to the same prefix: from a peer with AS_PATH length 1, and from a transit
   provider with length 3. Your policy sets LOCAL_PREF 200 for peers and 100 for transit. Which wins,
   and would it change if the transit path were shorter?

   <details class="deeper"><summary>Answer</summary>

   The peer route wins on LOCAL_PREF, the first step. It would still win with a shorter transit
   path, because LOCAL_PREF is compared before AS_PATH.

   </details>

3. Why does a network with 20 iBGP routers usually run a route reflector?

   <details class="deeper"><summary>Answer</summary>

   Routes learned over iBGP aren't passed to other iBGP peers, so without one every router would
   need a session with every other: 190 sessions. With an RR, each router needs one or two.

   </details>

4. A new eBGP session reaches Established, but no routes arrive. Name one likely reason.

   <details class="deeper"><summary>Answer</summary>

   No import or export policy: under RFC 8212, an eBGP session exchanges nothing until a policy
   allows it. Another possibility is a filter that matches nothing.

   </details>

5. A router learns a route over iBGP with a next hop it has no route to. What happens?

   <details class="deeper"><summary>Answer</summary>

   The route can't be used and isn't installed. The border router should set next-hop-self, or the
   IGP should carry the link the next hop sits on.

   </details>

## Where you'll see this

- `bgp-ebgp-fundamentals-fsm-session` and `bgp-ebgp-fundamentals-timers-liveness`: the TCP session, the four messages, the FSM and the hold time.
- `bgp-ebgp-fundamentals-import-rfc8212` and `bgp-ebgp-fundamentals-export-rib`: no routes without policy, and the three RIBs.
- `bgp-ibgp-route-reflection-next-hop-self` and `bgp-ibgp-route-reflection-route-reflection`: iBGP, the next hop, and route reflectors.
- `bgp-best-path-decision-localpref`, `bgp-best-path-as-path-prepending` and `bgp-best-path-med-comparison`: the best-path steps.
- `bgp-policy-communities-communities-localpref` and `bgp-policy-communities-valley-free`: communities, customers, peers and transit.
- `bgp-ipv6-mpbgp-mpbgp-ipv6`: address families.

## Reference

- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html): BGP-4: message formats (§4), the three RIBs (§3.2), Active state (§8.2.2), keepalive at one third of the hold time (§10)
- [RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724.html#section-2): the End-of-RIB marker
- [RFC 7911](https://www.rfc-editor.org/rfc/rfc7911.html): ADD-PATH
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): default eBGP route propagation behavior without policies; the permissive early Internet (§1), no protection against an incorrect policy (§4), and its authors (Introduction)
- [RFC 1930 §4, §5](https://www.rfc-editor.org/rfc/rfc1930.html#section-4): a network needs its own AS when it has a unique routing policy, usually when multihomed (Introduction)
- [RFC 4364](https://www.rfc-editor.org/rfc/rfc4364.html): BGP/MPLS IP VPNs, VPN routes distributed by BGP between provider edge routers and tunneled across the backbone (Introduction)
- [RFC 7432](https://www.rfc-editor.org/rfc/rfc7432.html): BGP MPLS-based Ethernet VPN (Introduction)
- [RFC 8365](https://www.rfc-editor.org/rfc/rfc8365.html): EVPN as a network virtualization overlay over VXLAN, with BGP as its control plane (Introduction)
- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938.html): BGP as the only routing protocol in data centers of over one hundred thousand servers (Introduction)
- [RFC 6996 §4](https://www.rfc-editor.org/rfc/rfc6996.html#section-4): private ASNs must be removed from the AS_PATH before a route is advertised to the global Internet
- [RFC 4456](https://www.rfc-editor.org/rfc/rfc4456.html) and [RFC 5065](https://www.rfc-editor.org/rfc/rfc5065.html): route reflection and confederations
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html), [RFC 8092](https://www.rfc-editor.org/rfc/rfc8092.html), [RFC 4360](https://www.rfc-editor.org/rfc/rfc4360.html) and [RFC 7999](https://www.rfc-editor.org/rfc/rfc7999.html): standard, large and extended communities, and BLACKHOLE
- [RFC 2918](https://www.rfc-editor.org/rfc/rfc2918.html) and [RFC 5492](https://www.rfc-editor.org/rfc/rfc5492.html): ROUTE-REFRESH and capabilities in the OPEN
- [RFC 7606 §3](https://www.rfc-editor.org/rfc/rfc7606.html#section-3): treat-as-withdraw for a missing well-known mandatory attribute
- [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793.html) and [RFC 5396](https://www.rfc-editor.org/rfc/rfc5396.html): 4-octet ASNs, `AS_TRANS`, `AS4_PATH`, asplain and asdot; who must upgrade before using a 4-octet ASN (RFC 6793 §7)
- [FRR source, bgpd/bgpd.c and bgpd/bgp_route.c](https://github.com/FRRouting/frr/tree/stable/10.4/bgpd): TTL 1 for eBGP and 255 (`MAXTTL`) for iBGP (bgpd.c); `bgp_path_info_cmp` keeps the lower peer address in the last tie-break (bgp_route.c, `sockunion_cmp`)
- [FRR BGP documentation, Route Selection](https://docs.frrouting.org/en/latest/bgp.html): FRR's decision steps
- [Nokia SR Linux 25.10 Routing Protocols Guide, BGP](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html): SR Linux best-path order
- [Cisco, Examine Border Gateway Protocol Case Studies, Weight Attribute](https://www.cisco.com/en/US/tech/tk365/technologies_tech_note09186a00800c95bb.shtml): weight is Cisco-originated and local
- E. Rosen, ["Exterior Gateway Protocol (EGP)"](https://www.rfc-editor.org/rfc/rfc827.html), RFC 827, 1982: EGP meant for ASes connected in a tree with no cycles, and unable to prevent loops if cycles exist (Introduction)
- D. Mills, ["Exterior Gateway Protocol Formal Specification"](https://www.rfc-editor.org/rfc/rfc904.html), RFC 904, April 1984: the EGP specification (Introduction)
- J. Rekhter, ["EGP and Policy Based Routing in the New NSFNET Backbone"](https://www.rfc-editor.org/rfc/rfc1092.html), RFC 1092, February 1989: EGP's spanning-tree assumption, backdoor routes, zero-distance black holes, no primary/backup, EGP as an interim measure (Introduction)
- K. Lougheed and Y. Rekhter, ["A Border Gateway Protocol (BGP)"](https://www.rfc-editor.org/rfc/rfc1105.html), RFC 1105, June 1989: built on EGP and NSFNET experience; AS list for loop pruning and AS-level policy (Introduction)
- Y. Rekhter (editor), ["BGP Protocol Analysis"](https://www.rfc-editor.org/rfc/rfc1265.html), RFC 1265, October 1991: incremental updates save bandwidth and processing power and need a reliable transport (§4); EGP's complete exchange usually every 3 minutes, and the comparison with BGP's worst case (§5.1)
- Computer History Museum, P. Jabloner, ["The Two-Napkin Protocol"](https://computerhistory.org/blog/the-two-napkin-protocol/), 2015: Lougheed and Rekhter sketched BGP over lunch at a 1989 IETF meeting; the "two-napkin protocol" name (Introduction)
- Cisco, ["The Two-Napkin Protocol"](https://weare.cisco.com/c/r/weare/amazing-stories/amazing-things/two-napkin.html): Lougheed and Len Bosack of Cisco with Rekhter of IBM, IETF meeting cafeteria, 1989; the Computer History Museum's version of the story names only Lougheed and Rekhter (Introduction)
- [Cloudflare blog, 24 June 2019: How Verizon and a BGP Optimizer Knocked Large Parts of the Internet Offline Today](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/): the AS 33154 / AS 396531 / AS 701 leak
