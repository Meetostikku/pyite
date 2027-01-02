# Peering at an IXP: route servers

## Introduction

**What it is.** An Internet Exchange Point (IXP) is a shared switch where many networks meet to
exchange traffic directly, without paying a transit provider to carry it. A **route server** at the
exchange lets each member open one Border Gateway Protocol (BGP) session and hear the routes of
every other member on it, instead of arranging one session per pair.

**The problem it solves.** With one session per pair, every newcomer has to contact and configure
each peer before its port is worth much, and the number of sessions grows with the square of the
members. A route server replaces that with one session per member, but then it holds a table that
everyone shares, so it has to keep that table clean and let members choose who hears their routes.

**Where it came from.** `inet-reading-multihoming-and-peering` told how route servers began. The
idea goes back to the mid-1990s. The Routing Arbiter project, funded by the National Science
Foundation, installed route servers in pairs at the Network Access Points, and their policy came
from the Internet Routing Registry ([Merit](https://www.merit.edu/research/projects/route-coordination-at-network-access-points/)).

**Where this lab fits.** This is the second hands-on lab of the second half of the Internet edge
module, after `inet-multihoming-te`. You peer bilaterally, then through the route server, filter
what it accepts, and steer your routes with large communities. `inet-reading-spoofing-and-ddos` comes
next and turns from routes to packets.

## Before you start

- `inet-multihoming-te`: attaching a route-map to a Border Gateway Protocol (BGP) neighbor, how AS-path length steers traffic, and how a community asks another network to act.
- `inet-route-leaks`: what a route leak is and why it pulls traffic the wrong way.
- General networking: how an Ethernet switch differs from a router, and why the longest matching prefix wins.

## Scenario

You run `edge` (Autonomous System (AS) 65001), a small network with the prefix `203.0.113.0/24`.
Today you pay a transit provider for every byte. Most of those bytes go to two networks: `cdn`, a
video service, and `isp`, a broadband provider whose customers are your users' friends and family.

Both are members of the local **Internet Exchange Point (IXP)**: a big Ethernet switch in a data
center that networks plug into so they can exchange traffic directly, for free. You've just bought a
port. Your cable is in and your address on the peering Local Area Network (LAN) is configured.
Nothing else is.

Your job has three steps. Start exchanging routes with both networks. Find out why one of them is
sending you somewhere odd. And keep your prefix away from a member you haven't agreed to peer with.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | your border router (FRR) | 65001 | lo `10.255.0.1`, eth1 `192.168.1.1/24` (IXP), eth2 `203.0.113.1/24` → client |
| `ixp` | the exchange's switch (Linux bridge) | | eth1 edge, eth2 cdn, eth3 isp, eth4 rs |
| `rs` | the exchange's route server (FRR) | 65100 | lo `10.255.0.100`, eth1 `192.168.1.100/24` |
| `cdn` | content network (FRR) | 65004 | lo `10.255.0.4`, eth1 `192.168.1.4/24`, eth2 `198.51.100.1/24` → video |
| `isp` | broadband provider (FRR) | 4200000005 | lo `10.255.0.5`, eth1 `192.168.1.5/24`, eth2 `192.0.2.1/24` → home |
| `client` | a host in your network | | `203.0.113.10` |
| `video` | cdn's server | | `198.51.100.10` |
| `home` | one of isp's customers | | `192.0.2.10` |

`isp` uses a 4-byte AS number. That detail matters in Part 4. Real exchanges number their peering
LAN from public address space; this lab uses `192.168.1.0/24`.

## Concepts for this lab

For the full background on multihoming, communities and Internet Exchange Points, read
`inet-reading-multihoming-and-peering`. Everything you need for this lab is taught here.

### Why peer, and what an exchange is

Transit is a paid connection to the whole Internet, usually billed per megabit.
**Settlement-free peering** is different. Two networks swap routes for free, usually only for their own
customers and those customers' own customers (their "customer cones"). Traffic between them then stays off the links they pay for.

An IXP is where many networks do this at once. It is a shared Layer 2 Ethernet switch fabric in a
data center. Dozens or hundreds of networks plug their border routers into it, all on one shared
peering LAN. Here that LAN is `192.168.1.0/24`.

The exchange is a switch, not a router. So members find each other's Media Access Control (MAC)
addresses directly, with the Address Resolution Protocol (ARP). A user's packet crosses the switch
as a single Internet Protocol (IP) hop. Only the peer's border router lowers its Time to Live
(TTL). That is why the IXP switch never appears in `traceroute`.

### One session per pair, or one session for all

In **bilateral peering**, each pair of networks makes its own agreement. Each pair then runs its own
external Border Gateway Protocol (eBGP) session. With $N$ members that is $N(N-1)/2$ sessions in
total. At 500 members, that is 124,750 sessions across the exchange. Part 1 shows the table.

In **multilateral peering** (Request for Comments (RFC) 7948 §3), every member opens one eBGP
session to the exchange's **route server** (RFC 7947). Each member goes from $N-1$ sessions down to
one.

The gain is mostly human effort. A newcomer to a bilateral exchange has to contact and configure every peer before its
port is worth much, and every existing member has work to do for each newcomer ([RFC 7948 §2](https://www.rfc-editor.org/rfc/rfc7948.html#section-2)). With a route server, a new
member reaches the others at once, and they may not have to touch their routers ([§3](https://www.rfc-editor.org/rfc/rfc7948.html#section-3)).

The first route servers, in the mid-1990s, took their policy from the Internet Routing Registry (the Introduction has the story). Part 3 uses the same source of truth.

A route server only handles routes (the control plane). It never forwards user packets (the data
plane):

```mermaid
flowchart LR
  edge["edge (.1)"] ---|"Data plane: direct via IXP switch"| isp["isp (.5)"]
  edge -.->|"Control plane: BGP"| rs["rs (.100)"]
  isp -.->|"Control plane: BGP"| rs
```

To stay out of the way, a route server is **transparent** (RFC 7947 §2.2). It passes each route on
with the original next hop, so packets go straight to the member that sent it. And it leaves its
own Autonomous System Number (ASN) out of the AS path, so the path looks just as long as on a
bilateral session. Part 2 walks through both rules, and one surprise they cause on your own router.

Why be so careful? The route server is a broker. If it changed what a route says, members might choose different paths
from it, and the exchange would have overruled their policies ([RFC 7947 §2.2](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2)).

### Keeping a shared table clean

Putting every member's routes in one place also spreads every mistake to everyone. Say one member
leaks a more-specific prefix, such as a `/25` inside another member's `/24`. Longest-Prefix Match
(LPM) then pulls traffic from across the exchange toward the leaker.

Exchanges guard against this with a strict inbound filter per member. They build it from the
member's route objects (records of which AS originates which prefix) in an **Internet Routing Registry (IRR)** (RFC 7948 §4.3, §4.6.2). Many also
drop routes that Resource Public Key Infrastructure (RPKI) marks invalid. The Mutually Agreed Norms
for Routing Security (MANRS) program for IXPs asks for filtering "based on routing information
data (IRR and/or RPKI)". Part 3 builds such a filter.

A route server must also avoid **path hiding** (RFC 7947 §2.3). If it keeps one shared table, it
sends each member only its single best path. When policy blocks that path toward one member, the
member gets nothing, even if a second, allowed path exists. The Implementation notes cover the
fixes.

This doesn't happen between bilateral peers, because each of them chooses for itself. Here, one choice is made for many
members with different policies ([RFC 7947 §2.3.1](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.3.1)). You'd see it as a prefix missing from your table, although
you know that a member you do peer with announces it.

### Choosing who hears your routes

A route server sends your routes to every member. To leave some members out, exchanges publish
**action communities**: tags you put on a route to tell the route server what to do with it. A
standard community (RFC 1997) has two 16-bit halves, so it can't hold an AS number above `65535`.
**Large BGP Communities** (RFC 8092, path attribute code `32`) hold three 32-bit numbers, 96 bits in
all. They are written `GlobalAdmin:Function:Parameter` (RFC 8195 §2). Part 4 shows the layout and
uses one.

You need the tag because the filter isn't yours any more. On a bilateral session, you simply don't announce to a network
you haven't agreed to peer with. On a route server, only the server can filter toward that
member ([RFC 7947 §2.3.1](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.3.1)).

### Reading the `show` output in this lab

- In `show bgp summary`, `State/PfxRcd` can show `0` while the session is `Established`. That means
  routes arrived but were dropped. `show bgp neighbors <ip>` tells you more: look at `Withdrawn` and
  `Inbound filtered`.
- In `show bgp ipv4 unicast <prefix>`, read two addresses separately. `from <peer>` is who told you
  (here often the route server, `192.168.1.100`). `NEXT_HOP` is where packets go (for example
  `192.168.1.5`, the member itself).
- On `rs`, `Large Community:` and `Advertised to peers` show which members a route was sent to.

## Part 1 — Bilateral peering: one session per pair

### The idea

**Peering** means two networks exchange routes to their *own* customers, for free, so traffic
between them skips the transit provider both pay. The simplest form is **bilateral**: the two
networks agree (often by email), then each configures a BGP session to the
other's address on the peering LAN.

`cdn`'s peering team has already configured its side: neighbor `192.168.1.1`, AS 65001. Until you
configure yours, the session can't come up.

```on:edge
show bgp summary
```

**Predict:** `video` is one switch away from `edge`. Once the session is up, how many hops will
`client`'s traceroute to `video` show, and will `ixp` be one of them?

**Task 1.** Bring up the bilateral session with `cdn`. Use the route-maps already in your config:
`FROM-IXP` accepts what peers send, `TO-IXP` announces only your own prefix.

```on:edge
configure terminal
router bgp 65001
 neighbor 192.168.1.4 remote-as 65004
 neighbor 192.168.1.4 description cdn (bilateral)
 address-family ipv4 unicast
  neighbor 192.168.1.4 route-map FROM-IXP in
  neighbor 192.168.1.4 route-map TO-IXP out
 exit-address-family
end
```

The session takes a few seconds to come up. Then:

```on:edge
show bgp summary
show bgp ipv4 unicast 198.51.100.0/24
```

```vendors
ios-xe:
  cmd: |
    show ip bgp summary
    show ip bgp 198.51.100.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: |
    show bgp summary
    show route protocol bgp 198.51.100.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```bash on:client
traceroute -n -q1 -w1 198.51.100.10
```

The traceroute is also a one-click button: **client → video (cdn)** in **Tests**.

### What happened

The session to `192.168.1.4` reaches `Established` and `PfxRcd` shows 1: cdn's `198.51.100.0/24`,
with the AS path `65004` and next hop `192.168.1.4`. `client`'s traceroute goes `edge` →
`192.168.1.4` → `video`. The switch in the middle forwards Ethernet frames and doesn't appear as a
hop, because it isn't a router.

This works well for one peer. The trouble is the count. If every member of an exchange peers with
every other one, the number of sessions grows with the square of the members:

| Members | Sessions, every pair | Your sessions |
|---|---|---|
| 3 | 3 | 2 |
| 100 | 4,950 | 99 |
| 1,000 | 499,500 | 999 |

Many exchanges have large numbers of members (RFC 7948 §2). Each of your sessions needs an email
thread, a config change on both sides, and monitoring forever. In this lab's story, `isp` hasn't
replied to yours.

What do you get for the trouble? Control, and an honest alarm. You alone decide what each peer hears. And because the BGP
session usually crosses the same switches as the packets, a fault between the two of you normally takes the session
down with it ([RFC 7948 §4.7](https://www.rfc-editor.org/rfc/rfc7948.html#section-4.7)). Part 2 gives up some of both.

<details class="deeper"><summary>Going deeper: how peering actually gets arranged</summary>

Before any session exists, two peering coordinators have to find each other and agree.

- **PeeringDB** is the shared directory. A network's record holds its AS number, the exchanges it
  is on with its peering LAN addresses, contacts, its peering policy, and a "recommended maximum
  number" of IPv4 and IPv6 prefixes "to be configured on peering sessions for this ASN". Tools can
  read that value to set maximum-prefix limits; ARouteServer, for example, can take a member's limit
  from PeeringDB.
- **Peering policies.** PeeringDB's general policy field offers *Open*, *Selective*, *Restrictive*
  and *No*, with separate fields for whether peering at several locations or a signed contract is
  required. What "selective" means is up to each network's published policy.
- **What the two sides agree**: addresses on each exchange, AS numbers, expected prefix counts, and
  whether TCP Message Digest 5 (MD5) signing is used. Then both sides configure, and the session
  comes up.

A route server removes most of that per-peer work: one session reaches every member that uses the
route server, and bilateral sessions remain for peers where a network wants more control.

</details>

```show
title: Task 1, a bilateral session across the switch
text: Step through edge and cdn bringing up their own session on the peering LAN.
tables:
  "edge: 198.51.100.0/24":
    columns: [next hop, AS path, result]
    rows: []
simulate:
  - caption: edge and cdn exchange OPEN messages across the ixp switch. Each names the AS the other expects.
    send:
      - {path: [edge, ixp, cdn], label: OPEN, color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65001, BGP ID: 10.255.0.1, Hold time: 180 s}, tag: [My AS]}
      - {path: [cdn, ixp, edge], label: OPEN, color: "#1c7ed6", at: 0.4, pdu: {proto: BGP OPEN, My AS: 65004, BGP ID: 10.255.0.4, Hold time: 180 s}, tag: [My AS]}
  - caption: cdn sends its prefix with its own LAN address as next hop. edge's FROM-IXP accepts it.
    send: [{path: [cdn, ixp, edge], label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65004, NEXT_HOP: 192.168.1.4}, tag: [AS_PATH, NEXT_HOP]}]
    tables: {"edge: 198.51.100.0/24": {set: [["192.168.1.4", "65004", best]]}}
    ports: {edge:eth1: {text: "PfxRcd 1", tone: ok}}
  - caption: client's packets for video go edge, then cdn. The switch forwards Ethernet frames and is not a hop in traceroute.
    send: [{path: [client, edge, ixp, cdn, video], label: "dst 198.51.100.10", color: "#e8590c"}]
```

```quiz
question: "client's traceroute to video shows edge, then 192.168.1.4, then video. Why doesn't ixp appear?"
choices:
  - text: "ixp is a Layer 2 switch; it forwards Ethernet frames without decrementing TTL, so it never answers traceroute"
    correct: true
    why: "Only routers decrement TTL and send time-exceeded messages. The peering LAN looks like one hop."
  - text: "ixp filters ICMP"
    why: "No filter is involved; a switch simply isn't an IP hop."
  - text: "The traceroute goes through rs instead"
    why: "There's no route server session yet in Part 1, and rs never carries data anyway."
```

```quiz
question: "An exchange has 100 members, all peering bilaterally. How many sessions does each member run?"
choices:
  - text: "99, one to every other member"
    correct: true
    why: "The exchange as a whole needs 4,950. That growth is why route servers exist."
  - text: "4,950"
    why: "That's the total for every pair at the exchange, not per member."
  - text: "1"
    why: "One session is what a route server gives you, in Part 2."
```

## Part 2 — Multilateral peering: the route server

### The idea

A **route server** is a BGP speaker run by the exchange. Every member peers with it once, sends it
their routes, and receives everyone else's. One session gets you routes from every member who uses
it. This is **multilateral** peering (RFC 7947, RFC 7948 §3).

The key word is *transparent*. The route server only passes routes around; it never carries
traffic. Two rules make that work (RFC 7947 §2.2):

- **Next hop unchanged.** A route from `isp` keeps `isp`'s own address, `192.168.1.5`, as next hop,
  so your packets go straight to `isp` across the switch (§2.2.1).
- **AS path unchanged.** The route server doesn't add its AS, 65100, so the path you see is just
  `4200000005`, the same length as if you peered with `isp` directly (§2.2.2).

```mermaid
sequenceDiagram
    participant isp
    participant rs
    participant edge
    isp->>rs: 192.0.2.0/24, path 4200000005, next hop .5
    rs->>edge: 192.0.2.0/24, path 4200000005, next hop .5
    Note over edge,isp: packets go edge to isp, never through rs
```

```show
title: Routes via the route server, packets direct
text: Step through isp's route reaching edge through rs, and the packets that then use it. Routes go through rs; the data plane skips it.
simulate:
  - caption: isp sends its prefix 192.0.2.0/24 to the route server across the ixp switch, with its own LAN address 192.168.1.5 as next hop.
    send:
      - {path: [isp, ixp, rs], label: "UPDATE 192.0.2.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: "4200000005", NEXT_HOP: 192.168.1.5}, tag: [AS_PATH, NEXT_HOP]}
  - caption: rs passes the route on to edge unchanged. It doesn't add its own AS 65100 to the path, and it leaves the next hop as isp's address.
    send:
      - {path: [rs, ixp, edge], label: "UPDATE, next hop .5", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: "4200000005", NEXT_HOP: 192.168.1.5}, tag: [AS_PATH, NEXT_HOP]}
  - caption: client pings home. edge sends the packet to the next hop 192.168.1.5, straight to isp across the switch. rs never sees it.
    send:
      - {path: [client, edge, ixp, isp, home], label: "ICMP to home", color: "#e8590c", pdu: {proto: ICMP echo request, Source IP: 203.0.113.10, Destination IP: 192.0.2.10}, tag: [Destination IP]}
```

**Predict:** you configure a session to `rs` in AS 65100. The first route it sends you has the AS
path `4200000005`. Does anything about that path look wrong to a router that checks it carefully?

**Task 2.** Peer with the route server:

```on:edge
configure terminal
router bgp 65001
 neighbor 192.168.1.100 remote-as 65100
 neighbor 192.168.1.100 description IXP route server
 address-family ipv4 unicast
  neighbor 192.168.1.100 route-map FROM-IXP in
  neighbor 192.168.1.100 route-map TO-RS out
 exit-address-family
end
```

Wait a few seconds, then:

```on:edge
show bgp summary
show bgp neighbors 192.168.1.100
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 192.168.1.100
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 192.168.1.100
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

The session is `Established`, but `PfxRcd` is 0. In the neighbor details, `Withdrawn` has gone up:
`edge` received routes and threw them away.

That's the **first-AS check**. A router may check that the leftmost AS in a path is the AS of the
peer that sent it (RFC 4271 §6.3). It catches a peer passing on a route while pretending it's
someone else's. FRR does this by default. A route server breaks the rule on purpose: it's AS 65100,
but every path it sends starts with somebody else. So you turn the check off for this one neighbor
(RFC 7948 §4.5), and ask the route server to send its routes again:

```on:edge
configure terminal
router bgp 65001
 no neighbor 192.168.1.100 enforce-first-as
end
clear bgp ipv4 unicast 192.168.1.100 soft in
```

Step through the check, and the fix you just made:

```show
title: The first-AS check meets a transparent route server
text: Step through rs passing on isp's route, and edge's check of the first AS in the path.
simulate:
  - caption: isp sends its prefix to rs. rs runs in AS 65100 but won't add its AS or change the next hop.
    send: [{path: [isp, ixp, rs], label: UPDATE, color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 4200000005, NEXT_HOP: 192.168.1.5}, tag: [AS_PATH, NEXT_HOP]}]
  - caption: edge's session is with AS 65100, but the path starts with 4200000005. FRR's first-AS check discards it and counts a withdrawal. PfxRcd stays 0.
    send: [{path: [rs, ixp, edge], label: UPDATE, color: "#c92a2a", drop: "first AS ≠ 65100", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 4200000005, NEXT_HOP: 192.168.1.5}, tag: [AS_PATH]}]
    ports: {edge:eth1: {text: "rs: PfxRcd 0", tone: bad}}
  - caption: With no enforce-first-as on this neighbor and a soft clear, rs's routes are accepted.
    send: [{path: [rs, ixp, edge], label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 4200000005, NEXT_HOP: 192.168.1.5}, tag: [AS_PATH, NEXT_HOP]}]
    ports: {edge:eth1: {text: "rs: PfxRcd > 0", tone: ok}}
```

```on:edge
show bgp ipv4 unicast
show bgp ipv4 unicast 192.0.2.0/24
```

```bash on:client
traceroute -n -q1 -w1 192.0.2.10
```

This traceroute is the **client → home (isp)** button in **Tests**.

### What happened

`edge` now has `192.0.2.0/24`, shown as `4200000005` from `192.168.1.100` with next hop
`192.168.1.5`. Read that line closely: learned *from* the route server, but *via* `isp`. The
traceroute agrees: `edge` → `192.168.1.5` → `home`. The route server is nowhere in the data path.
If it crashed now, the routes would age out, but no packet would notice it was gone.

```show
title: Learned from rs, forwarded via isp
text: Step through edge's route to 192.0.2.0/24 and the packets that use it.
tables:
  "edge: 192.0.2.0/24":
    columns: [learned from, next hop, AS path]
    rows: [["192.168.1.100 (rs)", "192.168.1.5 (isp)", "4200000005"]]
simulate:
  - caption: The route came from the route server, but its next hop is isp's own LAN address.
    ports: {edge:eth1: {text: "nh 192.168.1.5", tone: info}}
  - caption: client's packets for home go edge, then straight to isp across the switch. rs isn't on the path.
    send: [{path: [client, edge, ixp, isp, home], label: "dst 192.0.2.10", color: "#e8590c"}]
  - caption: If rs stopped, these packets would keep flowing until the BGP hold timer expired and the routes were withdrawn.
    links: {rs:eth1: down}
    send: [{path: [client, edge, ixp, isp, home], label: "dst 192.0.2.10", color: "#e8590c"}]
```

```quiz
question: "Your session to rs is Established, but PfxRcd is 0 and Withdrawn keeps rising. Why?"
choices:
  - text: "FRR's first-AS check drops routes whose path doesn't start with 65100, and a transparent route server never adds 65100"
    correct: true
    why: "The check normally catches a peer pretending a route came from elsewhere. For a route server you turn it off on that one neighbor."
  - text: "TO-RS is blocking incoming routes"
    why: "TO-RS is your outbound policy; it doesn't affect what you receive."
  - text: "rs has no routes yet"
    why: "Withdrawn going up shows routes did arrive and were thrown away."
```

```quiz
question: "edge shows 192.0.2.0/24 learned from 192.168.1.100 with next hop 192.168.1.5. Where do client's packets for home go?"
choices:
  - text: "Directly to isp at 192.168.1.5 across the switch"
    correct: true
    why: "The next hop decides where packets go. The route server only passed the route along."
  - text: "To rs, which forwards them to isp"
    why: "rs keeps the original next hop precisely so that it never carries traffic."
  - text: "To cdn, the only bilateral peer"
    why: "cdn isn't on the path to 192.0.2.0/24."
```

Your existing routes stayed: cdn's `198.51.100.0/24` now arrives twice, once on the bilateral session
and once through `rs`. Running bilateral and route server sessions side by side is not unusual, and the
BGP decision process just sees extra paths ([RFC 7948 §3](https://www.rfc-editor.org/rfc/rfc7948.html#section-3)).

Notice that you turned the check off for one neighbor, not for the whole router. It still has a job on your other
sessions, where it catches malformed paths. RFC 7947 warns that without it, corrupted updates can spread and loops could
form, so it should be off only toward route servers ([§3](https://www.rfc-editor.org/rfc/rfc7947.html#section-3)).

The authors knew that clients might stumble here. Leaving the next hop alone is a MUST, but leaving out the AS number is
only a SHOULD, solely because some older client routers can't turn the check
off ([§2.2.2.1](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2.2.1)).

Now look at the whole table. There's a `198.51.100.0/25` from `isp`. That's half of *cdn's* space.

```bash on:client
traceroute -n -q1 -w1 198.51.100.10
```

Traffic to `video` now goes `edge` → `isp` → `cdn` → `video`. The longest matching prefix wins, so
`isp`'s `/25` beats cdn's own `/24`, even on your bilateral session. Fixing that is Part 3.

```show
title: isp's forgotten /25 wins on longest match
text: Step through the /25 spreading through rs and pulling edge's traffic for video.
tables:
  "edge: routes for 198.51.100.10":
    columns: [prefix, next hop, AS path, used]
    rows: [["198.51.100.0/24", "192.168.1.4", "65004", yes]]
simulate:
  - caption: isp announces 198.51.100.0/25, half of cdn's space, left over from a test. rs passes it to every member.
    send:
      - {path: [isp, ixp, rs], label: "UPDATE /25", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/25, AS_PATH: 4200000005, NEXT_HOP: 192.168.1.5}, tag: [NLRI]}
      - {path: [rs, ixp, edge], label: "UPDATE /25", color: "#c92a2a", at: 0.6, pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/25, AS_PATH: 4200000005, NEXT_HOP: 192.168.1.5}, tag: [NLRI]}
  - caption: edge now has a /24 and a /25 covering 198.51.100.10. The longer prefix wins, whatever session the /24 came from.
    tables: {"edge: routes for 198.51.100.10": {set: [["198.51.100.0/24", "192.168.1.4", "65004", no], ["198.51.100.0/25", "192.168.1.5", "4200000005", "yes: longer"]]}}
  - caption: client's traffic for video detours through isp, which hands it on to cdn.
    send: [{path: [client, edge, ixp, isp], label: "dst 198.51.100.10", color: "#e8590c"}]
```

## Part 3 — Filtering at the route server

### The idea

Peering with one route server means trusting what every member tells it. One member's typo now
reaches every member at once. That's a **route leak**: someone announcing routes they have no right
to announce (`inet-route-leaks`).

Here, `isp`'s engineer added a static route to `198.51.100.0/25` for a test last week, and isp's
`network` statement announces it. Nothing malicious, just a forgotten line, but `edge`'s traffic for
half of cdn now takes a detour through `isp`.

You could filter it on `edge`. But then every member has to spot it and filter it themselves. The
exchange can do it once, for everyone, because it knows which prefixes each member is allowed to
announce. Members register their prefixes in an **Internet Routing Registry (IRR)** or sign them
with Resource Public Key Infrastructure (RPKI). The exchange builds an inbound filter per member from
such records (IRR filters: RFC 7948 §4.3, §4.6.2; RPKI: the MANRS program for IXPs). Say `isp` registered `192.0.2.0/24` only.

A simpler guard is to cap how many prefixes a member may send. It limits a big leak and needs little care, but it would
let a single forgotten /25 through. A filter per prefix is more reliable and takes more work to maintain, not least
because many networks let their registered records drift away from what they announce ([RFC 7948 §4.3](https://www.rfc-editor.org/rfc/rfc7948.html#section-4.3)).

```on:rs
show bgp ipv4 unicast neighbors 192.168.1.5 routes
```

`isp` sends four routes, and only one is its own. Besides the `/25`, it passes back cdn's and your
routes, which it learned from `rs`, with its own AS in front. `rs` didn't pick those because their
paths are longer, but they're leaks too.

```mermaid
flowchart TD
    A["route from isp"] --> B{"in isp's registered prefixes?"}
    B -->|"yes: 192.0.2.0/24"| C["accept, pass to members"]
    B -->|"no"| D["drop at the route server"]
```

**Predict:** you'll change a filter on `rs`, not on `edge`. Will `edge` need any change of its own
to lose the `/25`?

**Task 3.** You're now the exchange's operator. On `rs`, accept only `isp`'s registered prefix:

```on:rs
configure terminal
ip prefix-list ISP-ALLOWED seq 10 permit 192.0.2.0/24
route-map FROM-ISP permit 10
 match ip address prefix-list ISP-ALLOWED
exit
end
```

FRR re-runs the inbound policy on its own a few seconds after the change. Then:

```on:rs
show bgp ipv4 unicast neighbors 192.168.1.5 routes
show bgp neighbors 192.168.1.5
```

```on:edge
show ip route 198.51.100.10
```

```bash on:client
traceroute -n -q1 -w1 198.51.100.10
```

### What happened

`rs` now holds only `192.0.2.0/24` from `isp`, and its neighbor details show `Inbound filtered: 3`.
A route-map denies anything it doesn't permit, so the three leaked routes fall through and are
dropped. `rs` withdraws the `/25` from every member. On `edge`, the best match for `198.51.100.10`
is the `/24` via `192.168.1.4` again, and the traceroute goes straight to `cdn`. `edge` changed
nothing: `rs` sent a withdrawal, and every member's table followed.

`isp` still announces the `/25`; you can see it on `isp` with `show bgp ipv4 unicast`. The exchange
can't fix a member's config, only refuse to spread its mistakes. Note that cdn's own inbound filter
already rejected the `/25`: cdn never accepts its own space from a peer. Without that, cdn would have
sent its own traffic to `isp`, which sends it back, a forwarding loop.

<details class="deeper"><summary>Going deeper: a production route server's import filter, step by step</summary>

Production route servers run every route from a member through a list of checks generated from
the exchange's member data. ARouteServer, an open-source tool that builds route server
configurations for the BIRD Internet Routing Daemon and OpenBGPD, is a public example; its default
checks include:

1. **Well-formed**: prefix length within limits (its defaults are IPv4 /8 to /24 and IPv6 /12 to
   /48), AS path no longer than 32, not a bogon, and no private or invalid AS numbers in the path.
2. **The path starts with the member**: RFC 7948 §4.5 notes that the leftmost AS should be that of
   the speaker that sent the route, so a member can't pretend a route came straight from someone
   else.
3. **The next hop is the member** (RFC 7948 §4.8): the next hop must be the member's own peering LAN
   address, or a member could hijack traffic towards another member's router.
4. **RPKI**: routes that Route Origin Validation marks Invalid are rejected.
5. **IRR**: the prefix must appear in the route objects of the member's registered AS-set (RFC
   7948 §4.6.2); this is the check that stopped `isp`'s `/25` in Task 3.
6. **Maximum prefixes**: a limit per member, global, configured, or taken from PeeringDB.
7. **Communities**: the exchange's action communities steer where the route is announced.

ARouteServer can also keep rejected routes and tag them with a community giving the reject cause
(its `reject_policy` and `reject_cause` options; `reject_cause_map` can add further communities of
the exchange's choosing), so members can see why a route was filtered. The exact order and options
differ between exchanges.

</details>

```show
title: Task 3, rs filters isp once for everyone
text: Step through rs applying FROM-ISP, built from isp's registered prefix 192.0.2.0/24.
tables:
  "rs: routes from isp":
    columns: [prefix, result]
    rows: [["192.0.2.0/24", ""], ["198.51.100.0/25", ""], ["198.51.100.0/24", ""], ["203.0.113.0/24", ""]]
simulate:
  - caption: isp still sends four routes. Only 192.0.2.0/24 matches ISP-ALLOWED; the route-map's implicit deny drops the other three.
    send: [{path: [isp, ixp, rs], label: "4 routes", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: "192.0.2.0/24 + 3 others", AS_PATH: 4200000005}, tag: [NLRI]}]
    tables: {"rs: routes from isp": {set: [["192.0.2.0/24", accepted], ["198.51.100.0/25", "denied"], ["198.51.100.0/24", "denied"], ["203.0.113.0/24", "denied"]]}}
    ports: {rs:eth1: {text: "Inbound filtered 3", tone: ok}}
  - caption: rs withdraws the /25 from every member. edge changed nothing; its table just follows.
    send: [{path: [rs, ixp, edge], label: "WITHDRAW /25", color: "#1c7ed6", pdu: {proto: BGP UPDATE, Withdrawn: 198.51.100.0/25}, tag: [Withdrawn]}]
  - caption: The /24 via 192.168.1.4 is the best match again, and client's traffic goes straight to cdn.
    send: [{path: [client, edge, ixp, cdn, video], label: "dst 198.51.100.10", color: "#2b8a3e"}]
```

```quiz
question: "Why filter isp's leak on rs instead of on edge?"
choices:
  - text: "One filter at the route server protects every member at once, using the prefixes isp registered"
    correct: true
    why: "Otherwise every member would have to notice and filter the leak separately."
  - text: "edge can't filter routes learned from a route server"
    why: "edge could filter them; it just wouldn't help the other members."
  - text: "Filtering on rs also fixes isp's config"
    why: "isp still announces the /25. The exchange can only refuse to spread it."
```

```quiz
question: "Why did edge send traffic for 198.51.100.10 to isp even though cdn's /24 arrived on a direct bilateral session?"
choices:
  - text: "Forwarding uses the longest matching prefix, and isp's /25 was longer than cdn's /24"
    correct: true
    why: "Longest match is applied before any BGP preference between sessions."
  - text: "Routes from the route server are preferred over bilateral ones"
    why: "There's no such rule; the /25 won because it was more specific."
  - text: "The bilateral session was down"
    why: "The /24 was still in the table, just not the best match."
```

## Part 4 — Steering with large communities

### The idea

A route server gives everyone's routes to everyone. But peering is a business choice. Your peering
policy says you only peer with networks that have signed your peering agreement, and `isp` hasn't.
With a bilateral session you'd simply not configure it. With the route server, you need a way to say
"send my prefix to everyone except `isp`".

Exchanges publish **action communities** for this, like the upstream communities in
`inet-multihoming-te`. You tag your route; the route server reads the tag. The classic
**community** (RFC 1997) is 32 bits, written `AS:value`, 16 bits each. `isp`'s AS, 4200000005,
doesn't fit in 16 bits (the maximum is 65535). So exchanges use **large communities** (RFC 8092):
three 32-bit numbers, written `a:b:c`.

The size was chosen with this kind of request in mind. The first number says
whose rule it is. That leaves 64 bits, enough for an action *and* a 4-byte AS number to apply it to
([Snijders, 2016](https://blog.apnic.net/2016/11/08/large-bgp-communities-start/)).

The extended community's six-octet value was also too short to hold a 4-byte AS number in both of its fields ([RFC 8092 §1](https://www.rfc-editor.org/rfc/rfc8092.html#section-1)).

<details class="deeper"><summary>Going deeper: when large communities arrived</summary>

**When large communities arrived.** RFC 8092 was published in February 2017.

</details>

```figure
type: header
title: BGP Large Community, 65100:0:4200000005
note: "Layout from RFC 8092 §3."
fields:
  - {name: Global Administrator, bits: 32, value: 65100, about: "The AS that defines the meaning: the route server's AS"}
  - {name: Local Data Part 1, bits: 32, value: 0, highlight: true, about: "The function, here 0: do not announce to"}
  - {name: Local Data Part 2, bits: 32, value: 4200000005, highlight: true, about: "The parameter, here the peer to skip: isp"}
```

Your exchange's scheme, which follows RFC 8195 §4.4:

| Large community | `rs` does |
|---|---|
| `65100:0:<peer-AS>` | does not announce this route to `<peer-AS>` |

<details class="deeper"><summary>Going deeper: what a full community menu usually offers</summary>

This lab uses one function. Exchanges publish their own menus, and the exact numbers differ. RFC
8195 §4.4 shows a route server example (`RS:0:peer-as` "explicitly prevent announcement" to a
peer, `RS:1:peer-as` announce to it, `RS:0:0` announce to no one by default), and ARouteServer's
feature list covers the following kinds:

- **Do not announce to anyone**, then **announce only to** a list of peers. Together they turn the
  route server's default "everyone" into an allow list.
- **Prepend towards** a given peer, to make that peer prefer another path.
- **BLACKHOLE** (65535:666, RFC 7999) for a /32 or /128 of your own under attack, so every member
  drops the traffic before it crosses the exchange.
- **Informational** communities the route server adds itself, such as where the route entered or
  why it was filtered.

A standard community has only 16 bits for the peer's AS, so a 4-byte AS like `isp` fits only in
the large form; ARouteServer can also map 4-byte AS numbers to 16-bit stand-ins for the standard
form.

</details>

```on:rs
show bgp ipv4 unicast 203.0.113.0/24
```

```vendors
ios-xe:
  cmd: show ip bgp 203.0.113.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 203.0.113.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

Under `Advertised to peers` you'll see all three members, including `isp`.

**Predict:** once you tag your prefix, `isp` loses its route to `203.0.113.0/24`. Can `client` still
reach `home`? Think about both directions.

**Task 4.** Tag your announcement to the route server:

```on:edge
configure terminal
route-map TO-RS permit 10
 set large-community 65100:0:4200000005 additive
exit
end
```

```on:rs
show bgp ipv4 unicast 203.0.113.0/24
```

```vendors
ios-xe:
  cmd: show ip bgp 203.0.113.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 203.0.113.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:isp
show bgp ipv4 unicast 203.0.113.0/24
```

```on:cdn
show bgp ipv4 unicast 203.0.113.0/24
```

```bash on:client
traceroute -n -q1 -w1 -m5 192.0.2.10
```

### What happened

On `rs` your route now carries `Large Community: 65100:0:4200000005`, and `Advertised to peers`
lists `192.168.1.1` and `192.168.1.4` only. `rs`'s outbound route-map toward `isp` matches the tag
and denies the route, so `isp` reports `Network not in table`. `cdn` still has two paths to you.

The traceroute to `home` shows `edge` and then only `*`. Your packets still reach `isp`: you didn't
stop *accepting* isp's routes, only stopped *announcing* yours. But `isp` has no route back, so every
reply is lost, even isp's own "time exceeded" for hop 2. In a real network, `isp` would reach you
through transit. That's the point: traffic from `isp` now arrives over the link you pay for, under
your policy. To stop sending to `isp` across
the exchange as well, you'd filter `192.0.2.0/24` on your inbound route-map.

```show
title: Task 4, don't announce to isp
text: Step through edge tagging its prefix with 65100:0:4200000005.
simulate:
  - caption: edge sends its prefix to rs with the large community. The global administrator 65100 is rs; function 0 is do not announce; the parameter is isp's AS.
    send: [{path: [edge, ixp, rs], label: "UPDATE + large comm", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001, LARGE_COMMUNITY: "65100:0:4200000005"}, new: [LARGE_COMMUNITY], tag: [LARGE_COMMUNITY]}]
  - caption: rs passes it to cdn as usual. Its outbound route-map toward isp matches the tag and denies the route.
    send:
      - {path: [rs, ixp, cdn], label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001, NEXT_HOP: 192.168.1.1}, tag: [NEXT_HOP]}
      - {path: [rs, ixp, isp], label: UPDATE, color: "#c92a2a", drop: "65100:0:4200000005", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24}}
    ports: {isp:eth1: {text: "no route to you", tone: warn}}
  - caption: You still accept isp's routes, so client's packets reach home. But isp has no route back across the exchange, and the replies are lost.
    send:
      - {path: [client, edge, ixp, isp, home], label: "dst 192.0.2.10", color: "#e8590c"}
      - {path: [home, isp], label: "reply dst 203.0.113.10", color: "#c2255c", drop: "no route", at: 1.0}
```

```quiz
question: "Why does the exchange use a large community for 'don't announce to 4200000005' instead of a standard one?"
choices:
  - text: "A standard community's halves are 16 bits, and 4200000005 doesn't fit in 16 bits"
    correct: true
    why: "Large communities have three 32-bit fields, so 4-byte AS numbers fit anywhere."
  - text: "Standard communities aren't passed to route servers"
    why: "Route servers read standard communities too; the AS number is what doesn't fit."
  - text: "Large communities are encrypted"
    why: "Neither kind is encrypted; they're plain path attributes."
```

```quiz
question: "After Task 4, client's traceroute to home shows edge, then only stars. Why?"
choices:
  - text: "Your packets still reach isp, but isp no longer has a route back to 203.0.113.0/24 across the exchange, so every reply is lost"
    correct: true
    why: "You stopped announcing, not accepting. One direction works and the other doesn't, until isp reaches you through transit."
  - text: "rs now drops your packets to isp"
    why: "rs isn't in the data path; it only stopped passing on your route."
  - text: "isp's route to home was withdrawn"
    why: "edge still has isp's route; that's why packets leave toward isp."
```

## Implementation notes

- **First-AS check.** FRR enforces it by default (`no neighbor X enforce-first-as` disables it per
  neighbor). Other implementations call it something else, and some turn it off automatically when
  they detect a route server. RFC 7947 §2.2.2.2 only requires that it *can* be disabled.
- **`route-server-client`.** On `rs`, each neighbor has this setting under the address family. It
  is what keeps the next hop and AS path unchanged; `show bgp neighbors 192.168.1.5` on `rs` says
  `NEXT_HOP is propagated unchanged to this neighbor`. Without it, FRR would behave as a normal eBGP
  router: prepend 65100 and, in many cases, set itself as next hop.
- **Stripping action communities.** Production route servers remove their own action communities
  before passing a route on. This lab's `rs` doesn't, which is why `cdn` sees your tag. RFC 7947 allows either: tags
  meant for the route server itself may be changed or removed, and all others should be left alone
  ([§2.2.4](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2.4)).
- **Path hiding.** A plain route server picks one best path per prefix and sends only that. If its
  best path is filtered toward a member, that member gets nothing, even if a second path would have
  been allowed. RFC 7947 §2.3 describes the problem and its fixes. One is a separate Routing
  Information Base (RIB) per member. The other is sending several paths per prefix with
  Advertisement of Multiple Paths (ADD-PATH, RFC 7911).

  The first needs no support from the members, but the server's processor and memory load grows roughly with paths
  times members ([RFC 7948 §4.2](https://www.rfc-editor.org/rfc/rfc7948.html#section-4.2)). The second leaves the choice to each member, and both ends must support
  it.
- **A fault the route server hides.** Two members may both reach the route server but not each other, because of a fault in the
  switches. Their sessions to the route server stay up and the routes stay in place, while the packets between them are
  lost ([RFC 7948 §4.7](https://www.rfc-editor.org/rfc/rfc7948.html#section-4.7)). If a route learned from the route server looks right and nothing answers, test whether you can
  reach the next hop itself.

## Summary

- An exchange is a shared Ethernet switch where networks swap routes and traffic directly. The switch is not a hop in a traceroute.
- Bilateral peering gives you control and an honest alarm, but the number of sessions grows with the square of the members.
- A route server replaces those sessions with one. It keeps each route's next hop and leaves its own AS out of the path, so packets go straight between members.
- You peered with cdn directly and then with the route server. Its routes were discarded until you turned off the first-AS check for that one neighbor.
- A more-specific prefix leaked by one member pulls traffic from every member, even from a bilateral session, because the longest match wins.
- You stopped isp's leaked /25 with one filter on the route server, built from the prefix isp had registered. No other member had to change anything.
- You tagged your prefix with a large community so that the route server kept it from isp. That stops only traffic toward you: your own packets still left for isp.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Internet Exchange Point (IXP) | A shared Layer 2 switch fabric where many networks exchange traffic directly | Why peer, and what an exchange is |
| Settlement-free peering | Two networks swap routes for free, usually only for their own customers | Why peer, and what an exchange is |
| Bilateral peering | One agreement and one BGP session per pair of networks | Part 1 — Bilateral peering: one session per pair |
| Multilateral peering | One BGP session to the route server gives you the routes of every member that uses it | Part 2 — Multilateral peering: the route server |
| Transparent | The route server changes neither the next hop nor the AS path | Part 2 — Multilateral peering: the route server |
| First-AS check | A test that the leftmost AS in a path is the AS of the peer that sent it | Part 2 — Multilateral peering: the route server |
| Internet Routing Registry (IRR) | Where members register their prefixes; the exchange builds its filters from it | Part 3 — Filtering at the route server |
| Path hiding | A member gets no route because the server's single best path is blocked toward it | Keeping a shared table clean |
| Action community | A tag on a route that tells the route server what to do with it | Choosing who hears your routes |
| Large community | Three 32-bit numbers, so a 4-byte AS number fits | Part 4 — Steering with large communities |

## Verify

```console
labctl check inet-ixp-route-servers
```

## Further consideration

1. RFC 7948 §4.4 recommends more than one route server on each shared Layer 2 domain. Since none carries traffic, what
   actually breaks if all of them fail at once, and how quickly?
2. The route server's prefix filters are built from IRR records, which anyone can create. How would
   an attacker exploit that, and how does RPKI Route Origin Validation change it?
3. A large content network keeps bilateral sessions with its top 50 peers and refuses route servers
   entirely. What does it gain, and what does it give up?
4. An exchange's peering LAN is one big broadcast domain shared by hundreds of networks. What could
   one misbehaving member do at layer 2, and what should the exchange filter on the switch ports?

## Reference

- [RFC 7947 §2.2](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2): route server attribute transparency, next hop and AS path (Part 2)
- [RFC 7947 §2.3](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.3): per-client policy and path hiding (Concepts, Implementation notes)
- [RFC 7948 §3](https://www.rfc-editor.org/rfc/rfc7948.html#section-3): multilateral interconnection (Part 2)
- [RFC 7948 §4.3](https://www.rfc-editor.org/rfc/rfc7948.html#section-4.3) and [§4.6.2](https://www.rfc-editor.org/rfc/rfc7948.html#section-4.6.2): prefix leak mitigation and IRR-based filters (Part 3)
- [RFC 7948 §4.5](https://www.rfc-editor.org/rfc/rfc7948.html#section-4.5): clients disabling the AS-path consistency check (Part 2); the route server's own AS_PATH consistency check (Going deeper: import filter)
- [RFC 4271 §6.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.3): the optional first-AS check (Part 2)
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html): standard 32-bit communities (Part 4)
- [RFC 8092 §3](https://www.rfc-editor.org/rfc/rfc8092.html#section-3): the large community encoding (Part 4)
- [RFC 8195 §4.4](https://www.rfc-editor.org/rfc/rfc8195.html#section-4.4): route server prefix distribution control with large communities, and the example function menu (Part 4 and its Going deeper fold)
- [RFC 6996](https://www.rfc-editor.org/rfc/rfc6996.html): private AS numbers, including the 4-byte range used for `isp` (Scenario)
- [FRR: BGP](https://docs.frrouting.org/en/latest/bgp.html): `neighbor X route-server-client` (Parts 2–3)
- [FRR: `enforce-first-as`](https://docs.frrouting.org/en/latest/bgp.html#clicmd-bgp-enforce-first-as): enabled by default, and the advice to disable it toward a route server (Part 2)
- [FRR: `set large-community`](https://docs.frrouting.org/en/latest/bgp.html#clicmd-set-large-community-LARGE-COMMUNITY-additive) and [`match large-community`](https://docs.frrouting.org/en/latest/bgp.html#clicmd-match-large-community-LINE-exact-match) (Part 4)
- [PeeringDB data model (django-peeringdb)](https://github.com/peeringdb/django-peeringdb/blob/main/src/django_peeringdb/models/abstract.py): `info_prefixes4/6` help text and the Open/Selective/Restrictive/No policy values in `const.py` (Going deeper: how peering gets arranged)
- [ARouteServer README, Features](https://github.com/pierky/arouteserver#features) and [default general.yml](https://github.com/pierky/arouteserver/blob/master/config.d/general.yml): route server filters, prefix length defaults, max AS path 32, reject-cause tagging, community functions (Going deeper folds)
- [RFC 7948 §4.8](https://www.rfc-editor.org/rfc/rfc7948.html#section-4.8): NEXT_HOP hijacking (Going deeper: import filter); §4.6.2 IRR filtering is listed with §4.3 above
- [MANRS for IXPs, Action 1](https://manrs.org/ixps/): route server filtering with IRR and/or RPKI data (Concepts)
- [RFC 7947 §2.2.2.1](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2.2.1), [§2.2.4](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2.4), [§2.3.1](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.3.1) and [§3](https://www.rfc-editor.org/rfc/rfc7947.html#section-3): why leaving out the AS is only a SHOULD; handling communities; why paths get hidden; the risk of disabling the AS path check
- [RFC 7948 §2](https://www.rfc-editor.org/rfc/rfc7948.html#section-2), [§4.2](https://www.rfc-editor.org/rfc/rfc7948.html#section-4.2) and [§4.7](https://www.rfc-editor.org/rfc/rfc7948.html#section-4.7): the work of bilateral peering, the cost of per-client tables, layer 2 faults that a route server hides. §4.3, listed above, also compares prefix limits with prefix filters
- [RFC 8092 §1](https://www.rfc-editor.org/rfc/rfc8092.html#section-1): why standard and extended communities were too short (Part 4)
- [RFC 7911](https://www.rfc-editor.org/rfc/rfc7911.html): ADD-PATH (Implementation notes); [RFC 7999](https://www.rfc-editor.org/rfc/rfc7999.html): the BLACKHOLE community (Going deeper: community menu); [RFC 7948 §4.4](https://www.rfc-editor.org/rfc/rfc7948.html#section-4.4): route server redundancy (Further consideration)
- Job Snijders, ["Where did Large BGP Communities start?"](https://blog.apnic.net/2016/11/08/large-bgp-communities-start/), APNIC Blog, 8 November 2016: why each operator gets 64 bits (Part 4)
- Merit Network, [Route Coordination at Network Access Points](https://www.merit.edu/research/projects/route-coordination-at-network-access-points/): the Routing Arbiter's route servers (Introduction)
