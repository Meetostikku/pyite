# OSPF basics

## Introduction

Open Shortest Path First (OSPF) is the routing protocol most companies run inside their own network.
This module takes it apart piece by piece, in reading lessons and short hands-on labs. This lesson
comes first. It gives you the handful of ideas and words the labs assume, with no commands.

**What OSPF is.** OSPF is an Interior Gateway Protocol (IGP): the routers inside one network use it
to work out their routes among themselves, and to work them out again when something breaks. It is a
**link-state** protocol. Each router describes only its own links, floods that description to every
other router, and computes its own shortest paths from the map all of them now share
(Request for Comments (RFC) 2328 §1; RFC 1245 §1.1). The Parts below build that idea one piece at a time.

**Where it came from: the ARPANET.** Link-state routing is older than OSPF. The first link-state
routing protocol was built for the ARPANET, the early packet-switching network, and it became the
starting point for every link-state protocol since. That network was homogeneous: switches from a
single vendor, joined by serial lines. OSPF had to carry the idea into networks of many vendors'
routers and shared Ethernet LANs (RFC 2328 §1.3).

**From RIP to OSPF.** By the late 1980s, the Routing Information Protocol (RIP) had become the de facto standard way for
IP routers to swap routes, as its own specification, RFC 1058 from June 1988, puts it. Its authors expected
counting to infinity to be rare, except on slow lines.

The Ohio Academic Resources Network (OARnet), the regional network for Ohio's universities, felt the
cost. Three of its ten main circuits ran over digital microwave and flapped now and then. Each time,
RIP took about 3 to 6 minutes to move routes onto a backup path, and sometimes never moved them back
to the preferred one.

In October 1990 it switched to OSPF, whose first version the Internet
Engineering Task Force (IETF) had published as RFC 1131 a year before. Adjacencies now came back in
about 2 seconds, and whole blocks of routes moved to the backup the moment they did. Faster recovery,
its engineers wrote, was their main reason to switch
([RFC 1246 §6.3](https://www.rfc-editor.org/rfc/rfc1246.html#section-6.3)).

**Why the internet wanted one shared protocol.** In a memo published in October 1992, the internet's standards leaders described a "pressing need" for a capable, non-proprietary routing protocol that every router vendor would offer, so that routers from different makers could work together inside one network.

They had two link-state candidates. OSPF carried only the Internet Protocol. Its rival, Integrated IS-IS (Intermediate System to Intermediate System), also carried a second protocol family, from the International Organization for Standardization. They recommended OSPF as the common protocol, and that the router requirements specification list it as "MUST IMPLEMENT" ([RFC 1371 §1 and §7.1](https://www.rfc-editor.org/rfc/rfc1371.html#section-1)). The same memo says the engineers behind the two worked together a good deal, and that the protocols share some features.

The version in use today for IPv4, OSPF version 2, is RFC 2328 from April 1998. OSPF for IPv6 is
version 3 (RFC 5340), which has its own reading later in this module.

**Where it's used today.** OSPF runs inside one network, under one administration (RFC 2328 §1).
Data centers built routed all the way down to the racks commonly use an IGP such as OSPF as their
main routing protocol (RFC 7938 §4.3). Many sites of a provider's Virtual Private Network (VPN) are
expected to run OSPF inside, and can run it on the link to the provider's edge router too (RFC 4577 §1); the
`mpls-l3vpn-pe-ce-ospf` lab builds that. In provider backbones OSPF carries extra information for
Multiprotocol Label Switching (MPLS): traffic engineering (RFC 3630) and the segments of Segment
Routing (RFC 8665).

**Where this lesson fits.** This is the first lesson of the OSPF module. Next,
`ospf-reading-adjacencies-and-network-types` looks closely at how neighbors meet, and the
`ospf-adjacencies-hellos` lab is the first hands-on one. The list under "Where you'll see this" at the
end maps every later lesson to the idea it builds on.

## Before you start

This lesson assumes the basics labs: Internet Protocol (IP) addresses and subnets, a router's job of forwarding
packets by its routing table, and what a static route is. Everything about OSPF itself is explained here.

## The problem: routes that keep themselves up to date

With static routes you type every path into every router by hand. That works for three routers. With
thirty, every new subnet means thirty edits, and when a cable breaks nothing moves traffic around
the break until someone notices.

A routing protocol lets the routers work this out among themselves. OSPF is an **Interior Gateway
Protocol (IGP)**: it runs inside one organization's network, where every router is trusted and the
goal is simply the fastest path. (Between organizations, the Border Gateway Protocol (BGP) does a
different job, in module 08.)

Step through a cable break with static routes and then with a routing protocol:

```play
show: next
say: >-
  With static routes, you type every path into every router by hand. That works for three routers. With
  thirty, every new subnet means thirty edits, and when a cable breaks, nothing moves traffic around the
  break until someone notices. A routing protocol lets the routers work this out among themselves. OSPF is
  an Interior Gateway Protocol, or IGP: it runs inside one organization's network, where every router is
  trusted, and the goal is simply the fastest path. Here are four routers, with two ways from r1, in the
  west, to r4's subnet, 10.4.0.0/24, in the east. Traffic for that subnet leaves r1 via r2, the next hop
  that a static route and OSPF both picked. Now the cable between r2 and r4 fails, so r2 loses its only path
  toward r4's subnet. With static routes, nothing changes on r1. It still sends via r2, and r2 has nowhere
  to send the packet, so it is dropped until someone edits the routes by hand. With OSPF, r2 sends a message
  that tells every router its link to r4 is gone, and that message reaches r1. r1 recomputes, and picks r3
  as its new next hop, with nobody typing anything. Traffic now flows via r3. The routers fixed the routing
  table themselves.
card: [0, ~, ~, ~, ~, ~, 1, 2, 3, ~, 4, ~, 5, ~]
mark: ["(none)", ~, ~, ~, [west, north, south, "east · 10.4.0.0/24"], [west, "east · 10.4.0.0/24"], [static, OSPF, r2],
  down, static, "no path past r2", north, [OSPF, r3], r3, [OSPF, r3]]
```

```show
title: A cable breaks; static routes stay put, OSPF moves
text: Four routers, two ways from r1 to r4's subnet. Watch what each approach does when the r2–r4 cable fails.
simplifies: Four routers and one destination subnet. Hellos, timers and the exact messages are left out; the next sections fill them in.
stage:
  nodes:
    r1: {at: [40, 130], label: west}
    r2: {at: [250, 30], label: north}
    r3: {at: [250, 230], label: south}
    r4: {at: [460, 130], label: "east · 10.4.0.0/24"}
  links: [r1-r2, r1-r3, r2-r4, r3-r4]
tables:
  "r1: route for 10.4.0.0/24":
    columns: [approach, next hop]
    rows:
      - [static, r2]
      - [OSPF, r2]
simulate:
  - caption: Traffic with destination address in 10.4.0.0/24 leaves r1 via r2, the next hop both a static route and OSPF picked.
    send: [{path: [r1, r2, r4], label: "dst 10.4.0.1", color: "#e8590c"}]
  - caption: The r2–r4 cable fails. r2 loses its only path towards r4's subnet.
    links: {r2:r4: down}
    ports: {r2:r4: {text: down, tone: bad}}
  - caption: With static routes, nothing changes on r1. It still sends via r2, and r2 has nowhere to send the packet, so it is dropped until someone edits the routes by hand.
    send: [{from: r1, to: r2, label: "dst 10.4.0.1", color: "#e8590c", drop: "no path past r2"}]
  - caption: With OSPF, r2 tells every router its link to r4 is gone. r1 recomputes and picks r3 as its new next hop, with nobody typing anything.
    send:
      - {from: r2, to: r1, label: "r2 lost r4", pdu: {proto: OSPF LS Update, Originator: r2, Says: link to r4 is gone}, tag: [Says], color: "#1c7ed6"}
    tables: {"r1: route for 10.4.0.0/24": {set: [[OSPF, r3]]}}
  - caption: Traffic now flows via r3. The routers fixed the routing table themselves.
    send: [{path: [r1, r3, r4], label: "dst 10.4.0.1", color: "#e8590c"}]
```

```quiz
question: "Thirty routers use static routes and one cable breaks. What happens to traffic that used that cable?"
choices:
  - text: "The routers notice and send it another way"
    why: "Static routes don't react to failures: a static route stays in the table, pointing at the broken path, until someone changes it."
  - text: "It is dropped until someone edits the static routes"
    correct: true
    why: "Nothing tells the routers about the break, so they keep forwarding into it. A routing protocol exists to fix exactly this."
  - text: "Every router floods a message about the break"
    why: "Flooding is what a routing protocol like OSPF does. Static routes have no messages at all."
```

## The idea: everyone draws the same map

An older protocol, the Routing Information Protocol (RIP), passes finished routes from neighbor to neighbor.
Its own specification lists its limits: no path may be longer than 15 hops, and some routing loops are only
cleared by "counting to infinity", a slow climb of the hop count (the box at the end of this Part explains it).

On one regional network, RIP took about 3 to 6 minutes to move routes onto a backup path after a circuit
flapped. After the network switched to OSPF, adjacencies (OSPF's working sessions between neighbors) came back
in about 2 seconds, and the routes moved at once. The Introduction tells that story:

```play
show: next
say: >-
  By the late 1980s, the Routing Information Protocol, RIP, had become the de facto standard way for IP
  routers to swap routes, as its own specification, RFC 1058, from June 1988, puts it. The same document
  lists its limits: no path may be longer than 15 hops, and some routing loops are only cleared by counting
  to infinity, a slow climb of the hop count. Ohio's regional network for its universities felt the cost.
  Three of its ten main circuits ran over digital microwave, and flapped now and then. Here a campus router
  reaches the hub over a microwave circuit, with a slower backup path through a relay. The microwave
  circuit flaps. With RIP, routes took about 3 to 6 minutes to move onto the backup path, and sometimes
  never moved back to the preferred one. In October 1990, the network switched to OSPF, whose first
  version, RFC 1131, the Internet Engineering Task Force had published a year before. Now the routers flood
  the news of the failure, and every router works out the new paths for itself. Adjacencies came back in
  about 2 seconds, and whole blocks of routes moved to the backup the moment they did. Faster recovery, its
  engineers wrote, was their main reason to switch. So instead of passing finished routes from neighbor to
  neighbor, every OSPF router floods a description of its own links, and computes the routes itself.
card: [{still: 0}, ~, ~, ~, 1, 2, 3, ~, 4, 5, ~, ~]
mark: [(none), ~, (none), microwave, [campus, hub, relay], [down, hub], ["RIP: 3–6 min", campus], (none), [floods the change, campus], ["OSPF: about 2 s", relay], "OSPF: about 2 s", [floods the change, campus]]
```

```show
title: A microwave circuit flaps; RIP versus OSPF
text: Step through one flap on a network like OARnet's, first under RIP, then under OSPF.
simplifies: Three routers stand for a regional network of about 14; the times are the ones OARnet reported, and the messages are left out.
stage:
  nodes:
    c: {at: [40, 130], label: campus}
    h: {at: [420, 130], label: hub}
    x: {at: [230, 250], label: relay}
  links: [{c-h: microwave}, c-x, x-h]
simulate:
  - caption: Traffic from the campus to the hub takes the microwave circuit, the preferred path.
    send: [{path: [c, h], label: traffic, color: "#e8590c"}]
  - caption: The microwave circuit flaps and goes down.
    links: {c:h: down}
    ports: {h:c: {text: down, tone: bad}}
  - caption: Under RIP, the campus router keeps sending into the dead circuit until the slow updates catch up, about 3 to 6 minutes, and sometimes never moves back afterwards.
    send: [{from: c, to: h, label: traffic, color: "#e8590c", drop: dead circuit}]
    ports: {c:h: {text: "RIP: 3–6 min", tone: bad}}
  - caption: Under OSPF, the routers flood the news that the link is gone, and each one recomputes its own paths from the same facts.
    send: [{from: c, to: x, label: LSA, color: "#1c7ed6"}]
    ports: {c:x: {text: floods the change, tone: info}}
  - caption: Adjacencies came back in about 2 seconds, and whole blocks of routes moved to the backup path at once. OARnet named this as its main reason to switch.
    send: [{path: [c, x, h], label: traffic, color: "#e8590c"}]
    ports: {x:h: {text: "OSPF: about 2 s", tone: ok}}
```

**So instead of passing finished routes from neighbor to neighbor, every OSPF router floods a
description of its own links, and computes the routes itself.** That is the idea the rest of this
Part unpacks.

OSPF is a **link-state** protocol. Each router describes only what it can see for itself: "I am r2,
I have a link to r1 with cost 10, a link to r3 with cost 10, and the subnet 10.2.0.0/24." It sends
that description to every other router. This is called **flooding**. Every router collects every description, so
each one ends up holding the **same map** of the whole network, its **Link-State Database (LSDB)**.

From that map, each router works out the shortest path from itself to every subnet. Because the
maps are identical, the answers agree, and packets don't loop.

Think of a group of hikers who each sketch the trails around their own campsite and pass the sketches
round. Soon everyone holds the same complete map, and each can plan their own best route home.

```play
zoom: next
say: >-
  OSPF is a link-state protocol. Each router describes only what it can see for itself: its own links, with
  their costs, and its own subnets. It sends that description to every other router, and this is called
  flooding. Every router collects every description, so each one ends up holding the same map of the whole
  network, the Link-State Database, or LSDB. From that map, each router runs SPF, working out the shortest
  path from itself to every subnet. The answers become the routes in its routing table. Because the maps are
  identical, the answers agree, and packets don't loop. Think of a group of hikers who each sketch the trails
  around their own campsite, and pass the sketches round. Soon everyone holds the same complete map, and each
  can plan their own best route home.
mark: ["(none)", "each router describes its own links", "flooding: every description reaches every router",
  "every router holds the same map (LSDB)", "each router runs SPF from itself", "routes in the routing table",
  ["every router holds the same map (LSDB)", "each router runs SPF from itself"], "(none)", ~]
```

```mermaid
flowchart LR
  A["each router describes its own links"] --> B["flooding: every description reaches every router"]
  B --> C["every router holds the same map (LSDB)"]
  C --> D["each router runs SPF from itself"]
  D --> E["routes in the routing table"]
```

Here the four routers swap their descriptions until every one holds the same map:

```play
show: next
say: >-
  Here the four routers swap their descriptions, with a cost of 10 on every link. r1 starts out holding only
  its own description: links to r2 and r3. r2 describes only what it sees for itself, its links to r1 and r4
  with their costs, and sends that description out of every interface. r1 files r2's description away. r4
  does the same, and r2 passes r4's description on, out of every interface except the one it arrived on.
  Now r1 holds r4's description too: links to r2 and r3, the same pair r1 has. r3's description arrives
  directly. r1 now holds one description from every router, and so does every other router. The maps are
  identical. Each router works out its own shortest paths from that shared map. Because the map is the same
  everywhere, r1's choice and r2's choice fit together, and packets don't loop.
card: [0, ~, 1, ~, 2, ~, 3, ~, ~, 4, ~]
mark: ["cost 10", [r1, "links r2, r3"], north, [r2, "links r1, r4"], [east, north],
  [r4, "links r2, r3"], south, [r1, r2, r3, r4, "links r2, r3", "links r1, r4"], ~, "(none)", [west, north]]
```

```show
title: Every router ends up with the same map
text: Each router describes only its own links, and flooding carries every description to every router.
simplifies: One description per router, sent once; acknowledgments and timing are left out. The real messages are called Link-State Advertisements (LSAs), covered below.
stage:
  nodes:
    r1: {at: [40, 130], label: west}
    r2: {at: [250, 30], label: north}
    r3: {at: [250, 230], label: south}
    r4: {at: [460, 130], label: east}
  links: [{r1-r2: cost 10}, {r1-r3: cost 10}, {r2-r4: cost 10}, {r3-r4: cost 10}]
tables:
  "Descriptions r1 holds":
    columns: [about, says]
    rows:
      - [r1, "links r2, r3"]
simulate:
  - caption: r2 describes only what it sees for itself, its links to r1 and r4 with their costs, and sends that out every interface.
    send:
      - {from: r2, to: r1, label: "r2: r1, r4", pdu: {proto: OSPF LS Update, Originator: r2, Says: "my links: r1, r4 + costs"}, tag: [Says], color: "#1c7ed6"}
      - {from: r2, to: r4, label: "r2: r1, r4", pdu: {proto: OSPF LS Update, Originator: r2, Says: "my links: r1, r4 + costs"}, tag: [Says], color: "#1c7ed6"}
    tables: {"Descriptions r1 holds": {set: [[r2, "links r1, r4"]]}}
  - caption: r4 does the same. r2 passes r4's description on out every interface except the one it arrived on.
    send:
      - {path: [r4, r2, r1], label: "r4: r2, r3", pdu: {proto: OSPF LS Update, Originator: r4, Says: "my links: r2, r3 + costs"}, tag: [Says], color: "#1c7ed6"}
    tables: {"Descriptions r1 holds": {set: [[r4, "links r2, r3"]]}}
  - caption: r3's description arrives directly. r1 now holds one description from every router, and so does every other router. The maps are identical.
    send:
      - {from: r3, to: r1, label: "r3: r1, r4", pdu: {proto: OSPF LS Update, Originator: r3, Says: "my links: r1, r4 + costs"}, tag: [Says], color: "#1c7ed6"}
    tables: {"Descriptions r1 holds": {set: [[r3, "links r1, r4"]]}}
  - caption: Each router works out its own shortest paths from that shared map. Because the map is the same everywhere, r1's choice and r2's choice fit together and packets don't loop.
```

```quiz
question: "Why do OSPF routers agree on paths, so that a packet doesn't bounce between two of them?"
choices:
  - text: "One central router computes the paths and sends them out"
    why: "OSPF has no central computer. Each router computes its own paths; they agree because they start from the same map."
  - text: "Every router holds the same map and computes from it"
    correct: true
    why: "Flooding gives every router an identical copy of every description, so each router's shortest-path answers are consistent with the others'."
  - text: "Each router copies its neighbor's routing table"
    why: "That's how distance-vector protocols work. OSPF routers share descriptions of links, not finished routes."
```

<details class="deeper"><summary>Going deeper: link state versus distance vector</summary>

Older routing protocols such as the Routing Information Protocol (RIP) are **distance-vector**: each
router tells its neighbors only finished answers ("I can reach 10.4.0.0/24 at 2 hops") and trusts
theirs. Nobody sees the topology, so after a failure two routers can keep pointing at each other,
each believing the other still has a path. The metric then climbs one step per update until it hits
"infinity" (16 hops in RIP): the **count-to-infinity** problem, which can take minutes.

A link-state router never trusts a neighbor's answer. It trusts only facts about links, each marked
with the Router ID of the router that owns the link, and computes the answer itself. A broken link
disappears from the map as soon as its owner floods the change, and every router recomputes from the
same facts. The price is memory (every router stores the whole map of its area) and processor time (every router
runs SPF), which is why OSPF has areas.

OSPF version 2 is defined in Request for Comments (RFC) 2328 (1998). It runs straight on the Internet
Protocol (IP) as protocol 89, with no Transmission Control Protocol (TCP) or User Datagram Protocol
(UDP) underneath, so it carries its own acknowledgments and retransmissions.

</details>

## Neighbors: the Hello

Before routers can swap descriptions, they have to find each other. Every few seconds (10 by
default on broadcast and point-to-point links), an OSPF router sends a **Hello** packet out of each interface it runs OSPF on. A Hello
carries the sender's **Router ID**, a 32-bit name written like an address (say 1.1.1.1), and some
settings.

```play
zoom: next
say: >-
  Before routers can swap descriptions, they have to find each other. Every few seconds, an OSPF router sends
  a Hello packet out of each interface it runs OSPF on. A Hello carries the sender's Router ID, a 32-bit name
  written like an address, say 1.1.1.1. It also carries some settings, such as the Hello interval: 10
  seconds by default, on broadcast and point-to-point links. And the dead interval, 40 seconds by default, is
  how long a router waits without a Hello before declaring the neighbor gone. The dead interval is a separate
  setting, not four missed Hellos. With the defaults it happens to be four Hello intervals, but you can set
  any pair, as long as both ends agree. Each Hello received resets the neighbor's inactivity timer to the
  full dead interval, so a single lost Hello never drops a neighbor.
mark: ["(none)", "(none)", ["Router ID: the sender's 32-bit name, written like an address", "1.1.1.1"],
  ["Hello interval: seconds between Hellos", "10 (the default on broadcast and point-to-point links)"],
  ["dead interval: how long a router waits without a Hello before declaring the neighbor gone", "40 (the default)"],
  ~, ["10 (the default on broadcast and point-to-point links)", "40 (the default)"], ["dead interval: how long a router waits without a Hello before declaring the neighbor gone", "40 (the default)"]]
```

| In every Hello | Example |
|---|---|
| Router ID: the sender's 32-bit name, written like an address | 1.1.1.1 |
| Hello interval: seconds between Hellos | 10 (the default on broadcast and point-to-point links) |
| dead interval: how long a router waits without a Hello before declaring the neighbor gone | 40 (the default) |

Some of those settings **must match** on both ends, or the two routers ignore each other:

```play
zoom: next
say: >-
  Some of those settings must match on both ends, or the two routers ignore each other. The area must
  match, because both ends of a link belong to the same area. The Hello and dead intervals must match, so
  each knows when the other has gone silent. On most link types, the subnet and mask must match, because
  they must share the link's subnet. Authentication must match, so a stranger can't join. And the area
  type, normal, stub or not-so-stubby, must match, so routers that block external routes never share a
  database with ones that carry them.
mark: ["(none)", [area, both ends of a link belong to the same area], [Hello and dead intervals, so each knows when the other has gone silent],
  [subnet and mask (on most link types), "they must share the link's subnet"], [authentication, "so a stranger can't join"],
  ["area type (normal, stub or not-so-stubby)", so routers that block external routes never share a database with ones that carry them]]
```

| Must match | Why |
|---|---|
| area | both ends of a link belong to the same area |
| Hello and dead intervals | so each knows when the other has gone silent |
| subnet and mask (on most link types) | they must share the link's subnet |
| authentication | so a stranger can't join |
| area type (normal, stub or not-so-stubby) | so routers that block external routes never share a database with ones that carry them |

A router that hears a Hello listing its own Router ID knows the other side has heard it too: that's
**2-Way**. The pair then compare what they already know, swap whatever is missing, and reach
**Full**. (On a shared network, not every pair goes that far; the section on the DR explains which ones do.) Only Full neighbors share routes. The dead interval (40 seconds by default) is how long a
router waits without a Hello before declaring the neighbor gone.

The dead interval is a separate setting, not "four missed Hellos": with the defaults it happens to be
four Hello intervals, but you can set any pair as long as both ends agree. Each Hello received resets
the neighbor's inactivity timer to the full dead interval, so a single lost Hello never drops a
neighbor.

```play
zoom: next
say: >-
  Once the Hellos are accepted, each neighbor moves through a set of states. Both routers start in Down,
  having heard nothing. When a Hello arrives, the router moves to Init. A router that hears a Hello listing
  its own Router ID knows the other side has heard it too: that's 2-Way. The pair then compare what they
  already know, and swap whatever is missing. In ExStart they agree who leads the swap, in Exchange they
  compare their lists, and in Loading they fetch the missing pieces. Then they reach Full. Only Full
  neighbors share routes. One classic trap lives at ExStart: if the two ends disagree on the Maximum
  Transmission Unit, or MTU, the largest packet a link carries, the database swap never finishes, and the
  pair stays stuck.
mark: ["(none)", Down, [a Hello arrives, Init], [my ID is in its Hello, 2-Way], we will swap databases, [ExStart, Exchange, Loading, agree who leads, lists compared,
  missing pieces fetched],
  Full, ~, ExStart]
```

```mermaid
stateDiagram-v2
  direction LR
  state "2-Way" as TwoWay
  Down --> Init: a Hello arrives
  Init --> TwoWay: my ID is in its Hello
  TwoWay --> ExStart: we will swap databases
  ExStart --> Exchange: agree who leads
  Exchange --> Loading: lists compared
  Loading --> Full: missing pieces fetched
```

Step through two routers meeting on a link, from silence to Full:

```play
show: next
say: >-
  Now watch two real routers meet on one point-to-point link, from silence to Full. r2 says Hello. It has
  heard nobody on this link yet, so its list of neighbors is empty. r1 now hears r2, but can't tell whether
  r2 hears it: one-way, or Init. Just 3 milliseconds later, r1's own Hello reaches r2, and this one lists
  r2's Router ID, 10.255.0.2. r2 sees its own ID in it, so each has now heard the other: two-way. On a
  point-to-point link they go straight on to swap databases. Who leads the swap? Each sends an empty
  Database Description, with a number of its own. The higher Router ID wins, so r2 leads, and both are in
  ExStart. r1 gives way: it sends r2's number back, with the headers of the five LSAs it holds. r2 holds the
  same five, so neither side finds anything it lacks. Nothing to fetch, so both are Full at once. Each now
  tells everyone about the new link, with a fresh Router-LSA, and an acknowledgment comes back.
card: [0, 1, ~, ~, 2, ~, ~, 3, ~, ~, 4, ~, 5, ~]
mark: ["nothing heard (Down)", "Hello, I hear nobody", ~, "one-way (Init)", "Hello, I hear 10.255.0.2", "two-way (2-Way)", ~,
  ["DD: I lead? number 1346358104", "DD: I lead? number 244"], ~, "who leads? (ExStart)", "DD: you lead; my 5 LSA headers",
  ~, "in sync (Full)", ["LS Update: my Router-LSA, new link", "LS Ack: got yours"]]
```

```show
title: r1 and r2 go from Down to Full
text: "A real bring-up on one point-to-point link. The link had been blocked long enough for both routers to forget each other, then it was opened again. The times count from the first Hello."
simplifies: "Real packets from one capture; the last LS Acknowledge (one second later) is left out. These two routers already knew each other's LSAs over another link, so they had nothing to ask for."
scene:
  type: ladder
  from: "ospf-adjacencies-mtu-exstart, r1–r2 reopened after Task 1, capture on r2 eth2 (run Dec 21)"
  parties: [{r1: "r1 (ID 10.255.0.1)"}, {r2: "r2 (ID 10.255.0.2)"}]
start: {mark: {r1: {text: "nothing heard (Down)", tone: muted}, r2: {text: "nothing heard (Down)", tone: muted}}}
simulate:
  - caption: "r2 says Hello. It has heard nobody on this link yet, so its list of neighbors is empty. r1 now hears r2, but can't tell whether r2 hears it: one-way."
    send:
      - {from: r2, to: r1, label: "Hello, I hear nobody", time: "0 s", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Hello/Dead: 10/40 s, Neighbors: none}, tag: [Neighbors]}
    mark: {r1: {text: "one-way (Init)", tone: info}}
  - caption: "3 ms later r1's Hello lists r2's Router ID. r2 sees its own ID in it: each has now heard the other, two-way. On a point-to-point link they go straight on to swap databases."
    send:
      - {from: r1, to: r2, label: "Hello, I hear 10.255.0.2", time: "+2.9 ms", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Hello/Dead: 10/40 s, Neighbors: 10.255.0.2}, new: [Neighbors], tag: [Neighbors]}
    mark: {r2: {text: "two-way (2-Way)", tone: info}}
  - caption: "Who leads the swap? Each sends an empty Database Description with a number of its own. The higher Router ID wins, so r2 leads."
    send:
      - {from: r2, to: r1, label: "DD: I lead? number 1346358104", time: "+3.3 ms", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: "I, M, MS", MTU: "1500", DD seq: "1346358104"}, tag: [DD seq]}
      - {from: r1, to: r2, label: "DD: I lead? number 244", time: "+4.5 ms", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: "I, M, MS", MTU: "1500", DD seq: "244"}, tag: [DD seq]}
    mark: {r1: {text: "who leads? (ExStart)", tone: warn}, r2: {text: "who leads? (ExStart)", tone: warn}}
  - caption: "r1 gives way: it sends r2's number back, with the headers of the five LSAs it holds. r2 holds the same five, so neither side finds anything it lacks."
    send:
      - {from: r1, to: r2, label: "DD: you lead; my 5 LSA headers", time: "+4.7 ms", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: none, DD seq: "1346358104", LSA headers: "4 Router-LSAs, 1 Network-LSA"}, new: [Flags], tag: [LSA headers]}
      - {from: r2, to: r1, label: "DD: number 1346358105, no more", time: "+4.8 ms", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: MS, DD seq: "1346358105", LSA headers: none}, tag: [DD seq]}
      - {from: r1, to: r2, label: "DD: 1346358105, no more", time: "+6.4 ms", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: none, DD seq: "1346358105", LSA headers: none}, tag: [DD seq]}
    mark: {r1: {text: "swap lists (Exchange)", tone: warn}, r2: {text: "swap lists (Exchange)", tone: warn}}
  - caption: "Nothing to fetch, so both are Full at once. Each now tells everyone about the new link: a fresh Router-LSA with a higher sequence number, and an acknowledgment back."
    send:
      - {from: r1, to: r2, label: "LS Update: my Router-LSA, new link", time: "+6.8 ms", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, LS seq: "0x80000009", New link: "point-to-point to 10.255.0.2"}, tag: [New link]}
      - {from: r2, to: r1, label: "LS Update: my Router-LSA, new link", time: "+6.8 ms", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, LS seq: "0x8000000d", New link: "point-to-point to 10.255.0.1"}, tag: [New link]}
      - {from: r1, to: r2, label: "LS Ack: got yours", time: "+8.5 ms", pdu: {proto: OSPF LS Acknowledge, Acks: Router-LSA 10.255.0.2 0x8000000d}, tag: [Acks]}
    mark: {r1: {text: "in sync (Full)", tone: ok}, r2: {text: "in sync (Full)", tone: ok}}
```

And when a setting that must match doesn't:

```play
show: next
say: >-
  And when a setting that must match doesn't? Here r2 and r4 share a LAN. r4 was set to send a Hello every 5
  seconds and give up after 20, while r2 uses 10 and 40. r4's Hello says: I send every 5 seconds, and I give
  up on a silent neighbor after 20. r2 checks those two numbers against its own 10 and 40, finds they differ,
  and throws the Hello away. 5 seconds later r4 sends its next Hello, and right after it, r2's own Hello says
  10 and 40. r4 throws that away, for the same reason. And so on, every 5 seconds from r4, and every 10 from
  r2. Neither ever reads its own Router ID in a Hello, so neither even lists the other as a neighbor.
card: [0, ~, ~, 1, ~, 2, ~, 3, ~]
mark: ["(none)", Down, ~, "(none)", ~, ~, ~, ~, "no neighbors"]
```

```show
title: Mismatched Hello intervals, no neighbors
text: r2 and r4 share a LAN. r4 was set to send a Hello every 5 seconds and give up after 20; r2 uses 10 and 40.
simplifies: Three Hellos from a capture of 35 s; in reality they keep coming and keep being thrown away. The switch between the two is left out.
scene:
  type: ladder
  from: "ospf-adjacencies-hellos before Task 1, capture on r2 eth1, FRR 10.4.1 (throwaway run, Dec 21)"
  parties: [{r2: "r2 (10 s / 40 s)"}, {r4: "r4 (5 s / 20 s)"}]
start: {mark: {r2: {text: "Down", tone: muted}, r4: {text: "Down", tone: muted}}}
simulate:
  - caption: "r4's Hello says: I send every 5 s, and I give up on a silent neighbor after 20 s. r2 checks those two numbers against its own 10 and 40, finds they differ, and throws the Hello away."
    send:
      - {from: r4, to: r2, label: "Hello: every 5 s, dead after 20 s", time: "0 s", drop: "timers differ", pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Hello/Dead: 5/20 s, Neighbors seen: none}, tag: [Hello/Dead]}
  - caption: "5 s later r4 sends its next Hello, and right after it r2's own Hello says 10 and 40. r4 throws that away for the same reason."
    send:
      - {from: r4, to: r2, label: "5/20 s", time: "+5.00 s", drop: "timers differ"}
      - {from: r2, to: r4, label: "10/40 s", time: "+5.26 s", drop: "timers differ", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Hello/Dead: 10/40 s, Neighbors seen: none}, tag: [Hello/Dead]}
  - caption: "And so on, every 5 s from r4 and every 10 s from r2. Neither ever reads its own Router ID in a Hello, so neither even lists the other: show ip ospf neighbor on both prints only its header line."
    send:
      - {from: r4, to: r2, label: "5/20 s", time: "+10.00 s", drop: "timers differ"}
    mark: {r2: {text: "no neighbors", tone: bad}, r4: {text: "no neighbors", tone: bad}}
```

One classic trap lives at ExStart: if the two ends disagree on the **Maximum Transmission Unit
(MTU)**, the largest packet a link carries, the database swap never finishes and the pair stays stuck.

```quiz
question: "r1 receives a Hello from r2 that lists r1's own Router ID. What does r1 now know?"
choices:
  - text: "That r2 has heard r1, so the two can talk both ways"
    correct: true
    why: "Seeing its own ID in r2's Hello proves r1's Hellos reach r2. That two-way check is the 2-Way state."
  - text: "That the two routers are Full and share routes"
    why: "2-Way only proves they hear each other. They still have to swap databases (ExStart, Exchange, Loading) before Full."
  - text: "That r2 is the Designated Router"
    why: "Listing a neighbor's ID says nothing about the DR; the DR is named in its own field of the Hello and only matters on shared LANs."
```

```quiz
question: "Two routers agree on everything except the Maximum Transmission Unit (MTU). Where do they get stuck?"
choices:
  - text: "Down, because they ignore each other's Hellos"
    why: "MTU is not checked in Hellos, so they do become neighbors and reach 2-Way."
  - text: "In ExStart or Exchange, the database swap"
    correct: true
    why: "The MTU is checked in the Database Description packets, so the swap never finishes and they never reach Full."
  - text: "Full, but traffic fails"
    why: "OSPF catches the mismatch during the database swap, before Full, precisely so this doesn't happen silently."
```

<details class="deeper"><summary>Going deeper: what a Hello looks like on the wire</summary>

Every OSPF packet, of any kind, is an IP packet with protocol number 89 that starts with the same
24-byte header (RFC 2328 Appendix A.3.1):

```figure
type: header
title: OSPFv2 packet header, on a Hello from Router ID 10.255.0.5
note: "Layout from RFC 2328 A.3.1."
fields:
  - {name: Version, bits: 8, value: 2}
  - {name: Type, bits: 8, value: 1, highlight: true, about: "1 Hello, 2 DB Description, 3 LS Request, 4 LS Update, 5 LS Ack"}
  - {name: Packet length, bits: 16, value: 44, about: "bytes, this header included"}
  - {name: Router ID, bits: 32, value: 10.255.0.5}
  - {name: Area ID, bits: 32, value: 0.0.0.0}
  - {name: Checksum, bits: 16, about: "standard IP checksum, authentication field excluded"}
  - {name: AuType, bits: 16, value: 0, about: "0 none, 1 simple password, 2 cryptographic"}
  - {name: Authentication, bits: 64, value: "0"}
```

The Type field names one of the five packets you met above: 1 Hello, 2 Database Description, 3 Link
State Request, 4 Link State Update (which carries the descriptions themselves, next section) and 5 Link State Acknowledgment. The
Router ID and Area ID in the header are how a receiver knows who sent it and checks that the area
matches.

A Hello adds 20 bytes of its own, then 4 bytes for each neighbor it has heard (Appendix A.3.2):

```figure
type: header
title: Hello body, after the 24-byte header
note: "Layout from RFC 2328 A.3.2."
fields:
  - {name: Network Mask, bits: 32, value: 255.255.255.254}
  - {name: HelloInterval, bits: 16, value: 10, about: seconds}
  - {name: Options, bits: 8, value: "0x02", about: "capability bits; 0x02 is E, external routes accepted"}
  - {name: Rtr Pri, bits: 8, value: 1, about: "Router Priority for the DR election"}
  - {name: RouterDeadInterval, bits: 32, value: 40, about: seconds}
  - {name: Designated Router, bits: 32, value: 0.0.0.0}
  - {name: Backup Designated Router, bits: 32, value: 0.0.0.0}
  - {name: Neighbor, bits: 32, value: 10.255.0.3, highlight: true, about: "one per neighbor heard; repeats"}
```

The fields from the "must match" table are all here: the mask, the two intervals and, in the
Options byte, the bits that say what kind of area the sender thinks it is in.

This is what two real Hellos look like, captured with `tcpdump -nni eth2 -vvv proto 89` on one end of
a point-to-point link in the `mpls-l3vpn-pe-ce-ospf` lab (FRR 10.4.1), ten seconds apart:

```text
IP (tos 0xc0, ttl 1, id 20010, offset 0, flags [none], proto OSPF (89), length 64)
    10.0.12.1 > 224.0.0.5: OSPFv2, Hello, length 44
	Router-ID 10.255.0.5, Backbone Area, Authentication Type: none (0)
	Options [External]
	  Hello Timer 10s, Dead Timer 40s, Mask 255.255.255.254, Priority 1
IP (tos 0xc0, ttl 1, id 20011, offset 0, flags [none], proto OSPF (89), length 68)
    10.0.12.1 > 224.0.0.5: OSPFv2, Hello, length 48
	Router-ID 10.255.0.5, Backbone Area, Authentication Type: none (0)
	Options [External]
	  Hello Timer 10s, Dead Timer 40s, Mask 255.255.255.254, Priority 1
	  Neighbor List:
	    10.255.0.3
```

Read it against the figures. The first Hello is 44 bytes, 24 of header and 20 of body, with no
neighbors heard yet: this router is in Init at best. The second is 48: the same plus one 4-byte
Neighbor entry, `10.255.0.3`. When `10.255.0.3` sees its own Router ID in that list, it moves to
2-Way. Around the OSPF packet, the IP header carries three things RFC 2328 asks for (Appendix A.1):
destination `224.0.0.5` (AllSPFRouters), **Time to Live (TTL) 1** so the packet never leaves the link,
and `tos 0xc0`, IP precedence 6, "Internetwork Control", so routers can favor it over data traffic.
The IP length is 20 more than the OSPF length (64 and 68): the IPv4 header.

The state diagram earlier leaves out one state. RFC 2328 §10.1 lists eight: Down, **Attempt**, Init,
2-Way, ExStart, Exchange, Loading and Full. Attempt exists only on Non-Broadcast Multi-Access (NBMA)
networks, where a router has to send Hellos to a configured neighbor that it has not heard from yet;
on Ethernet and point-to-point links you never see it.

</details>

## LSAs: the descriptions themselves

Each description is a **Link-State Advertisement (LSA)**. The ones you'll meet most:

```play
zoom: next
say: >-
  Each description is a Link-State Advertisement, or LSA, and there are several types. Type 1, the router
  LSA, is sent by every router: my links, their costs, my subnets. Type 2, the network LSA, comes from the
  Designated Router, the DR, of a shared Local Area Network, or LAN, and says which routers sit on that LAN.
  Type 3, the summary LSA, comes from an Area Border Router, and carries subnets in another area, with their
  cost. Types 4 and 5, external, are about and from an Autonomous System Boundary Router, and carry routes
  from outside OSPF. And type 7, the Not-So-Stubby Area, or NSSA, external LSA, comes from a boundary router
  in an NSSA, and carries external routes inside that special area.
mark: ["(none)", ["1, router", every router, "my links, their costs, my subnets"],
  ["2, network", "the Designated Router (DR) of a shared Local Area Network (LAN)", which routers sit on this LAN],
  ["3, summary", an Area Border Router, "subnets in another area, and their cost"],
  ["4 and 5, external", "about and from an Autonomous System (AS) Boundary Router", routes from outside OSPF],
  ["7, Not-So-Stubby Area (NSSA) external", a boundary router in an NSSA, external routes inside a special area]]
```

| LSA type | Who sends it | What it says |
|---|---|---|
| 1, router | every router | my links, their costs, my subnets |
| 2, network | the Designated Router (DR) of a shared Local Area Network (LAN) | which routers sit on this LAN |
| 3, summary | an Area Border Router | subnets in another area, and their cost |
| 4 and 5, external | about and from an Autonomous System (AS) Boundary Router | routes from outside OSPF |
| 7, Not-So-Stubby Area (NSSA) external | a boundary router in an NSSA | external routes inside a special area |

Every LSA has a header with its **age** (seconds since it was made), a **sequence number** (higher
means newer) and a **checksum**. When a link changes, the router sends a new copy with a higher
sequence number, and the old one is replaced everywhere.

Sequence numbers start at 0x80000001 and count up, so a router's first copy of an LSA shows as
`0x80000001` in `show` output. An LSA is also re-sent every 30 minutes even if nothing changed (a
refresh, with the next sequence number), and a copy whose age reaches 3,600 seconds (MaxAge) is
deleted. That is how a stale description of a router that vanished eventually disappears.

```play
zoom: next
say: >-
  Every LSA has a header, and three of its fields matter here. The age counts the seconds since the LSA was
  made. A copy whose age reaches 3,600 seconds, called MaxAge, is deleted, and that's how a stale description
  of a router that vanished eventually disappears. The sequence number says which copy is newer: higher
  means newer. Sequence numbers start at the value in this row, and count up. When a link changes, the
  router sends a new copy with a higher sequence number, and the old one is replaced everywhere. Even if
  nothing changes, an LSA is re-sent every 30 minutes, as a refresh with the next sequence number. And the
  checksum is checked again every 300 seconds, while the LSA sits in the database.
mark: ["(none)", [age, "seconds since it was made; a copy at 3,600 seconds (MaxAge) is deleted"], ~,
  [sequence number, "higher means newer; the first copy is 0x80000001; a refresh every 30 minutes takes the next one"],
  ~, ~, ~, [checksum, "re-verified every 300 seconds while the LSA sits in the LSDB"]]
```

| LSA header field | What it says |
|---|---|
| age | seconds since it was made; a copy at 3,600 seconds (MaxAge) is deleted |
| sequence number | higher means newer; the first copy is `0x80000001`; a refresh every 30 minutes takes the next one |
| checksum | re-verified every 300 seconds while the LSA sits in the LSDB |

Spreading LSAs is called **flooding**: a router that gets a new LSA passes it to every neighbor
except the one it came from, and each neighbor acknowledges it, so nothing is silently lost. All the
LSAs a router holds make up its LSDB: the shared map.

Here r3 changes a link and floods a new copy of its LSA, with a higher sequence number:

```play
show: next
say: >-
  Spreading LSAs is called flooding. A router that gets a new LSA passes it to every neighbor except the one
  it came from, and each neighbor acknowledges it, so nothing is silently lost. Here every router holds the
  same copy of r3's LSA, with a sequence number ending in 5. r3's link cost changes, so it builds a new
  Router LSA, one number higher, ending in 6, and keeps it in its own database. r3 floods the new copy to
  both its neighbors, r1 and r4. Each sees a higher sequence number than the one it holds, so the new copy is
  newer, and replaces the old one. r1 and r4 acknowledge it, and pass it on out of their other interfaces,
  but not back to the neighbor it came from. So r2 installs the new copy too. But r2 gets the same
  copy twice. The second has the same sequence number it already holds, so it's a duplicate: r2 doesn't
  install it or flood it again, and that's how flooding stops. Now every router holds the copy ending in 6,
  and each runs SPF again on the updated map. All the LSAs a router holds make up its Link-State Database,
  or LSDB: the shared map.
card: [0, ~, ~, 1, 2, ~, 3, ~, 4, ~, 5, ~]
mark: ["(none)", ~, "0x80000005", ["r3", "0x80000006"], [west, east], ["0x80000006", r1, r4], [west, east], [r2, "0x80000006"],
  north, ~, "0x80000006", "(none)"]
```

```show
title: A newer LSA replaces the old one everywhere
text: Watch the sequence number decide which copy each router keeps.
simplifies: One LSA, slowed down. Real flooding takes milliseconds, and acknowledgments are delayed about a second so one can cover several LSAs.
stage:
  nodes:
    r1: {at: [40, 130], label: west}
    r2: {at: [250, 30], label: north}
    r3: {at: [250, 230], label: south}
    r4: {at: [460, 130], label: east}
  links: [r1-r2, r1-r3, r2-r4, r3-r4]
tables:
  "Copy of r3's LSA":
    columns: [router, sequence]
    rows:
      - [r1, "0x80000005"]
      - [r2, "0x80000005"]
      - [r3, "0x80000005"]
      - [r4, "0x80000005"]
simulate:
  - caption: r3's link cost changes, so it builds a new Router LSA with sequence number 0x80000006 and keeps it in its own database.
    tables: {"Copy of r3's LSA": {set: [[r3, "0x80000006"]]}}
  - caption: r3 floods the new copy to both neighbors. Each sees a higher sequence number than the one it holds, so the new copy is newer and replaces the old one.
    send:
      - {from: r3, to: r1, label: "LSU r3 0x…06", pdu: {proto: OSPF LS Update, LSA: r3's Router LSA, Seq: "0x80000006"}, tag: [LSA, Seq], color: "#1c7ed6"}
      - {from: r3, to: r4, label: "LSU r3 0x…06", pdu: {proto: OSPF LS Update, LSA: r3's Router LSA, Seq: "0x80000006"}, tag: [LSA, Seq], color: "#1c7ed6"}
    tables: {"Copy of r3's LSA": {set: [[r1, "0x80000006"], [r4, "0x80000006"]]}}
  - caption: r1 and r4 acknowledge it and pass it on out their other interfaces, not back to the neighbor it came from.
    send:
      - {from: r1, to: r3, label: LSAck, pdu: {proto: OSPF LS Ack, Acks: r3's Router LSA, Seq: "0x80000006"}, tag: [Acks], color: "#2b8a3e"}
      - {from: r4, to: r3, label: LSAck, pdu: {proto: OSPF LS Ack, Acks: r3's Router LSA, Seq: "0x80000006"}, tag: [Acks], color: "#2b8a3e"}
      - {from: r1, to: r2, label: "LSU r3 0x…06", pdu: {proto: OSPF LS Update, LSA: r3's Router LSA, Seq: "0x80000006"}, tag: [LSA, Seq], color: "#1c7ed6", at: 0.4}
      - {from: r4, to: r2, label: "LSU r3 0x…06", pdu: {proto: OSPF LS Update, LSA: r3's Router LSA, Seq: "0x80000006"}, tag: [LSA, Seq], color: "#1c7ed6", at: 0.5}
    tables: {"Copy of r3's LSA": {set: [[r2, "0x80000006"]]}}
  - caption: r2 gets the same copy twice. The second has the same sequence number it already holds, so it is a duplicate; r2 doesn't install or flood it again, which is how flooding stops.
    send:
      - {from: r2, to: r1, label: LSAck, pdu: {proto: OSPF LS Ack, Acks: r3's Router LSA, Seq: "0x80000006"}, tag: [Acks], color: "#2b8a3e"}
      - {from: r2, to: r4, label: LSAck, pdu: {proto: OSPF LS Ack, Acks: r3's Router LSA, Seq: "0x80000006"}, tag: [Acks], color: "#2b8a3e"}
  - caption: Every router holds 0x80000006. Each runs SPF again on the updated map.
```

```quiz
question: "r1 holds r3's Router LSA with sequence number 0x80000006. A delayed copy arrives carrying 0x80000005. What does r1 do?"
choices:
  - text: "Installs it, because it is the copy that arrived last"
    why: "Arrival order doesn't matter. The sequence number decides, and 0x80000005 is lower, so this copy is older."
  - text: "Keeps 0x80000006 and doesn't install the older copy"
    correct: true
    why: "A higher sequence number means newer. r1 keeps its newer copy and does not flood the stale one."
  - text: "Runs SPF on both copies and keeps the cheaper result"
    why: "SPF runs over one copy of each LSA. Freshness is settled by the header before SPF ever sees it."
```

<details class="deeper"><summary>Going deeper: the constants that run OSPF (RFC 2328 Appendix B)</summary>

RFC 2328 fixes a handful of architectural constants. Every router uses the same values; you can't
configure most of them, and you will see them in `show` output and captures throughout the module.

| Constant | Value | What it does |
|---|---|---|
| LSRefreshTime | 1,800 s | the owner re-floods each of its LSAs this often, even if unchanged |
| MinLSInterval | 5 s | an LSA is not re-originated more often than this |
| MinLSArrival | 1 s | a router accepts a new copy of the same LSA at most this often from flooding |
| MaxAge | 3,600 s | an LSA this old is flushed from every LSDB |
| CheckAge | 300 s | how often an LSA's checksum is re-verified while it sits in the LSDB |
| MaxAgeDiff | 900 s | two copies whose ages differ by more than this are treated as different instances |
| LSInfinity | 0xFFFFFF | a metric meaning "unreachable" in summary and external LSAs |
| InitialSequenceNumber | 0x80000001 | the first sequence number an LSA gets |
| MaxSequenceNumber | 0x7FFFFFFF | the highest; reaching it forces the LSA to be flushed and restarted |

Sequence numbers are signed 32-bit values compared as signed integers, so 0x80000001 (the most
negative usable value) is "oldest" and 0x7FFFFFFF is "newest". 0x80000000 is reserved and never used.
At one change every 5 seconds, wrapping the space takes about 680 years.

When two copies carry the same sequence number, the router compares checksums (higher wins), then
ages: a copy at MaxAge wins (so a flush always gets through), otherwise the younger copy wins if the
ages differ by more than MaxAgeDiff (RFC 2328 §13.1).

FRR 10.4 uses these values unchanged (its `libospf.h` defines them), and adds a little random
jitter to the 30-minute refresh so a router doesn't re-flood its whole database in one burst.

</details>

## SPF: shortest path from here

Each router runs **Shortest Path First (SPF)**, an algorithm by Edsger Dijkstra, over its LSDB. It
starts at itself, adds the nearest router, then the next nearest, and so on, until every subnet has
a best path and a next hop.

"Shortest" means the lowest total **cost**. Each interface has a cost, usually worked out from its
speed: a reference bandwidth divided by the link's bandwidth. With a reference of 100 gigabits per
second, a 10-gigabit link costs 10 and a 1-gigabit link costs 100. The path's cost is the sum of
the costs on the way out.

```play
zoom: next
say: >-
  Each router runs Shortest Path First, or SPF, an algorithm by Edsger Dijkstra, over its LSDB, to find a
  best path and a next hop for every subnet. Shortest means the lowest total cost. Each interface has a cost,
  usually worked out from its speed: a reference bandwidth, divided by the link's bandwidth. With a
  reference of 100 gigabits per second, a 10-gigabit link costs 10, and a 1-gigabit link costs 100.
mark: ["(none)", "(none)", ~, [10 Gbit/s, "10", 1 Gbit/s, "100"]]
```

| Link bandwidth | Cost, with a reference bandwidth of 100 Gbit/s |
|---|---|
| 10 Gbit/s | 10 |
| 1 Gbit/s | 100 |

Watch out: the default reference bandwidth differs between implementations. FRR 10.4 uses
100 Gbit/s, so a 10 Gbit/s link costs 10. SR Linux uses 400 Gbit/s. Leave both at their defaults in a
mixed network, and the same link gets two different costs. The `ospf-lsdb-spf-spf-costs` lab shows
the mismatch and fixes it.

```play
zoom: next
say: >-
  Watch out: the default reference bandwidth differs between implementations. FRR 10.4 uses 100 gigabits per
  second, so a 10-gigabit link costs 10. SR Linux uses 400 gigabits per second. Leave both at their defaults
  in a mixed network, and the same link gets two different costs.
mark: ["(none)", [FRR 10.4, 100 Gbit/s], [SR Linux, 400 Gbit/s], [100 Gbit/s, 400 Gbit/s]]
```

| Implementation | Default reference bandwidth |
|---|---|
| FRR 10.4 | 100 Gbit/s |
| SR Linux | 400 Gbit/s |

A cost is a whole number from 1 to 65,535, because the link metric in a Router LSA is a 16-bit field.

<details class="deeper"><summary>Going deeper: where FRR's 100 Gbit/s comes from</summary>

FRR stores a default of 100,000 and divides it by the interface speed in Mbit/s, so a 10 Gbit/s
(10,000 Mbit/s) link costs 10. That makes the reference 100 Gbit/s. FRR's documentation still says
100 Mbit/s, and a comment in its source says kbit/s; the code is what counts.

</details>

```play
zoom: next
say: >-
  In this picture, r1 has three ways to r4, and a path's cost is the sum of the costs on the way out. Via r2,
  that's 10 plus 10, which is 20. Via r3, it's also 20. The direct link costs 100, so it loses. The two
  cost-20 paths tie, and OSPF uses both at once: Equal-Cost Multi-Path, or ECMP.
mark: [[r1, r4], [r1, r2, r4, "10"], [r1, r3, r4, "10"], "100", [r2, r3]]
```

```mermaid
flowchart LR
  r1 -- "10" --> r2
  r2 -- "10" --> r4
  r1 -- "10" --> r3
  r3 -- "10" --> r4
  r1 -- "100" --> r4
```

In this picture r1 has three ways to r4: via r2 (cost 20), via r3 (cost 20) or the direct link
(cost 100). The direct link loses. The two cost-20 paths tie, and OSPF uses both at once:
**Equal-Cost Multi-Path (ECMP)**.

Step through r1's SPF run on that picture:

```play
show: next
say: >-
  Now step through r1's SPF run on that picture. r1 is the root, at cost 0. It looks at its own links: r2
  and r3 are 10 away, and r4 is 100 away over the direct link. These are candidates, not answers yet. The
  cheapest candidates, r2 and r3 at 10, are settled, because nothing could reach them more cheaply. From
  r2, r4 is 10 plus 10, 20, cheaper than 100, so r4's candidate drops to 20, via r2. From r3 it's also 20, a
  tie, so r3 is kept as a second next hop. r4 is settled at cost 20, with two next hops, and the direct
  cost-100 link loses. Two equal paths means Equal-Cost Multi-Path, or ECMP. r1 spreads traffic for r4
  across both paths, one flow on each. Now suppose you lower the direct link's cost from 100 to 15. What
  does r1 use to reach r4?
card: [0, ~, 1, ~, 2, 3, ~, 4, ~, 5, ~, ~]
mark: ["(none)", [root, "0", "-", done], [r2, r3, r4, "10", "100", candidate], candidate, [r2, r3, "10", done],
  [r4, "20", "10"], [r4, "20", "r2 and r3", candidate], [r4, "20", "r2 and r3", done], ~, "(none)", "100", ~]
think: 4
wait: 1
```

```show
title: r1 runs SPF and finds two equal paths to r4
text: r1 starts at itself and adds the nearest router, then the next, keeping the lowest total cost.
simplifies: Only routers are shown, not subnets, and the order of ties is simplified. Real SPF also records which interface to use for each next hop.
stage:
  nodes:
    r1: {at: [40, 130], label: root}
    r2: {at: [250, 30]}
    r3: {at: [250, 230]}
    r4: {at: [460, 130]}
  links: [{r1-r2: "10"}, {r1-r3: "10"}, {r2-r4: "10"}, {r3-r4: "10"}, {r1-r4: "100"}]
tables:
  "r1's SPF":
    columns: [router, best cost, next hop, status]
    rows:
      - [r1, "0", "-", done]
simulate:
  - caption: r1 is the root at cost 0. It looks at its own links. r2 and r3 are 10 away, and r4 is 100 away over the direct link. These are candidates, not answers yet.
    tables: {"r1's SPF": {set: [[r2, "10", r2, candidate], [r3, "10", r3, candidate], [r4, "100", r4, candidate]]}}
  - caption: The cheapest candidates are r2 and r3 at 10, so both are settled. Nothing could reach them more cheaply.
    tables: {"r1's SPF": {set: [[r2, "10", r2, done], [r3, "10", r3, done]]}}
  - caption: From r2, r4 is 10 + 10 = 20, cheaper than 100, so r4's candidate drops to 20 via r2. From r3 it is also 20, a tie, so r3 is kept as a second next hop.
    tables: {"r1's SPF": {set: [[r4, "20", "r2 and r3", candidate]]}}
  - caption: r4 is settled at cost 20 with two next hops. The direct cost-100 link loses. Two equal paths means Equal-Cost Multi-Path (ECMP).
    tables: {"r1's SPF": {set: [[r4, "20", "r2 and r3", done]]}}
  - caption: r1 spreads traffic for r4 across both paths, one flow on each.
    send:
      - {path: [r1, r2, r4], label: flow A, color: "#e8590c"}
      - {path: [r1, r3, r4], label: flow B, color: "#e8590c", at: 0.3}
```

```play
show: r1 runs SPF and finds two equal paths to r4
say: >-
  Only the direct link. SPF keeps the lowest total cost, and 15 is less than 10 plus 10, so the direct link
  wins outright. ECMP only applies between paths with the same lowest cost, and OSPF never uses a more
  expensive path alongside a cheaper one.
card: [{still: 5}, ~, ~]
mark: ["100", ["20", "r2 and r3", "10"], "(none)"]
```

```quiz
question: "In the picture, the direct r1–r4 link costs 100. If you lower it to 15, what does r1 use to reach r4?"
choices:
  - text: "Still both cost-20 paths, because ECMP is preferred"
    why: "ECMP only applies between paths with the same lowest cost. 15 beats 20, so there is a single best path."
  - text: "Only the direct link, cost 15"
    correct: true
    why: "SPF keeps the lowest total cost. 15 is less than 10 + 10, so the direct link wins outright."
  - text: "All three paths, since they all lead to r4"
    why: "OSPF never uses a more expensive path alongside a cheaper one; that could loop traffic."
```

<details class="deeper"><summary>Going deeper: how SPF really runs (RFC 2328 §16.1)</summary>

The algorithm keeps two lists: the **shortest-path tree** (settled, with their final cost) and the
**candidate list** (reached, but maybe not by the cheapest path yet).

1. Put the calculating router on the tree at cost 0.
2. For the vertex just added, read its LSA. For each link it lists, compute *cost so far + link
   cost*. If the far end is not on the tree, add it to the candidates or lower its candidate cost.
   On a tie, keep both parents: that is where ECMP next hops come from.
3. Move the cheapest candidate onto the tree. Repeat from step 2 until no candidates remain.
4. Only now attach the subnets (stub networks) to the routers that list them; their cost is the
   router's cost plus the stub's cost.

Two details matter in the labs. A link is used only if **both** ends list each other (the two-way
check): a router whose LSA says "link to r2" is ignored if r2's LSA doesn't say "link to r1". And the
graph is directed: r1→r2 uses the cost r1 advertises, r2→r1 the cost r2 advertises, so the two
directions can take different paths.

How long one run takes depends on the area's size, the processor, and whether the implementation
recomputes everything or only what changed. Re-running SPF after every flap is what SPF throttling
(the convergence labs) controls.

</details>

<details class="deeper"><summary>Going deeper: an algorithm from a café</summary>

**An algorithm from a café.** Dijkstra designed his shortest-path algorithm to show off the power of a new computer at its official inauguration in 1956. By his own account he worked it out without pencil and paper, over a cup of coffee with his wife on a sunny café terrace ([Dijkstra, "From my Life", 1993](https://www.cs.utexas.edu/~EWD/transcriptions/EWD11xx/EWD1166.html)). An OSPF router asks the same question, the shortest way from here to there. Its places are routers, and its road lengths are link costs.

</details>

## Areas: keeping the map small

Every router runs SPF over the whole map, and every change floods to every router. In a network of a
thousand routers that's a lot of work, most of it about links far away.

So OSPF cuts the network into **areas**. Routers in one area hold the detailed map of their own
area only. **Area 0**, the **backbone**, sits in the middle, and every other area must touch it.

An **Area Border Router (ABR)** sits in two areas, area 0 and another one. It doesn't pass the
detailed map across. It sends a short summary instead (a type 3 LSA): "subnet 10.2.0.0/24 is in
there, cost 30." Between areas, routers trust the ABR's word, like a signpost, rather than seeing
every link. An ABR can also **summarize**: announce one 10.2.0.0/16 instead of 256 small subnets.

```play
zoom: next
say: >-
  Every router runs SPF over the whole map, and every change floods to every router. In a network of a
  thousand routers, that's a lot of work, most of it about links far away. So OSPF cuts the network into
  areas. Routers in one area hold the detailed map of their own area only. Area 0, the backbone, sits in the
  middle, and every other area must touch it. An Area Border Router, or ABR, sits in two areas: area 0 and
  another one.
mark: ["(none)", ~, ["area 1", "area 0: backbone", "area 2"], "area 1", "area 0: backbone", [ABR 1, ABR 2]]
```

```mermaid
flowchart LR
  subgraph A1["area 1"]
    r1
  end
  subgraph A0["area 0: backbone"]
    abr1["ABR 1"]
    abr2["ABR 2"]
  end
  subgraph A2["area 2"]
    r4
  end
  r1 --- abr1
  abr1 --- abr2
  abr2 --- r4
```

Step through a subnet in area 1 being announced across the backbone into area 2:

```play
show: next
say: >-
  An ABR doesn't pass the detailed map across. Here r1, in area 1, floods its Router LSA, type 1, which lists
  its subnet, 10.1.0.0/24. It stays inside area 1, so only ABR 1 receives it. ABR 1 doesn't pass r1's map on.
  Instead, it sends a short summary into area 0, a type 3 LSA, saying 10.1.0.0/24 is reachable at cost 10,
  its own cost to get there. ABR 2 adds its cost to reach ABR 1, 10, and sends its own type 3 into area 2,
  with cost 20. r4 has never seen r1's links. It trusts ABR 2's word, like a signpost, and installs an
  inter-area route at cost 20 plus 10, which is 30. Between areas, routers trust the ABR's word rather than
  seeing every link.
card: [0, 1, ~, 2, ~, 3, ~, 4, ~]
mark: [["ABR area 1/0", "ABR area 0/2"], "area 1 · 10.1.0.0/24", "ABR area 1/0", "ABR area 1/0", "ABR area 0/2", "ABR area 0/2", area 2,
  [inter-area, "30", abr2], ~]
```

```show
title: An ABR sends a summary, not the map
text: r1's detailed description stays in area 1; the other areas get a one-line summary with a cost.
simplifies: Link costs of 10, one subnet, and the area 0 map reduced to one link. Acknowledgments are not shown.
stage:
  nodes:
    r1: {at: [40, 130], label: "area 1 · 10.1.0.0/24"}
    abr1: {at: [300, 130], label: "ABR area 1/0"}
    abr2: {at: [560, 130], label: "ABR area 0/2"}
    r4: {at: [820, 130], label: area 2}
  links: [{r1-abr1: "10"}, {abr1-abr2: "10"}, {abr2-r4: "10"}]
tables:
  "r4: route for 10.1.0.0/24":
    columns: [learned as, cost, next hop]
    rows: []
simulate:
  - caption: r1 floods its Router LSA (type 1), which lists 10.1.0.0/24. It stays inside area 1, so only abr1 receives it.
    send: [{from: r1, to: abr1, label: "Type 1 · r1 links", pdu: {proto: OSPF LS Update, Area: 1, LSA: Router LSA (type 1), Originator: r1, Lists: 10.1.0.0/24 + links}, tag: [Area, LSA], color: "#1c7ed6"}]
  - caption: abr1 doesn't pass r1's map on. It sends a summary (type 3) into area 0 saying 10.1.0.0/24 is reachable at cost 10, its own cost to get there.
    send: [{from: abr1, to: abr2, label: "Type 3 · 10.1/24 cost 10", pdu: {proto: OSPF LS Update, Area: 0, LSA: Summary (type 3), Prefix: 10.1.0.0/24, Cost: 10, Advertised by: abr1}, tag: [Prefix, Cost], color: "#1c7ed6"}]
  - caption: abr2 adds its cost to reach abr1 (10) and sends its own type 3 into area 2, with cost 20.
    send: [{from: abr2, to: r4, label: "Type 3 · 10.1/24 cost 20", pdu: {proto: OSPF LS Update, Area: 2, LSA: Summary (type 3), Prefix: 10.1.0.0/24, Cost: 20, Advertised by: abr2}, tag: [Prefix, Cost], new: [Cost, Advertised by], color: "#1c7ed6"}]
  - caption: r4 has never seen r1's links. It trusts abr2's signpost and installs an inter-area route at cost 20 + 10 = 30.
    tables: {"r4: route for 10.1.0.0/24": {set: [[inter-area, "30", abr2]]}}
```

Routes from outside OSPF, say a static route or a route learned from BGP, come in at an
**Autonomous System Boundary Router (ASBR)** as **external** routes. An **E2** external route keeps
the cost the ASBR gave it; an **E1** route adds the cost of getting to the ASBR.

```play
zoom: next
say: >-
  Routes from outside OSPF, say a static route or a route learned from BGP, come in at an Autonomous System
  Boundary Router, or ASBR, as external routes. An E2 external route keeps the cost the ASBR gave it. An E1
  route adds the cost of getting to the ASBR.
mark: ["(none)", [E2, keeps the cost the ASBR gave it], [E1, adds the cost of getting to the ASBR]]
```

| External route | Its cost |
|---|---|
| E2 | keeps the cost the ASBR gave it |
| E1 | adds the cost of getting to the ASBR |

Some areas don't need all those external routes. A **stub area** blocks them and gets a default
route from the ABR instead; a **totally stubby** area blocks inter-area summaries too. A
**Not-So-Stubby Area (NSSA)** is a stub area that may still have its own small ASBR, which sends its
routes as type 7, and the ABR turns them into type 5 for everyone else.

```play
zoom: next
say: >-
  Some areas don't need all those external routes. A stub area blocks them, and gets a default route from
  the ABR instead. A totally stubby area blocks inter-area summaries too. A Not-So-Stubby Area, or NSSA, is
  a stub area that may still have its own small ASBR. That ASBR sends its routes as type 7, and the ABR
  turns them into type 5 for everyone else.
mark: ["(none)", [stub area, "blocks external routes; gets a default route from the ABR instead"],
  [totally stubby area, blocks inter-area summaries too],
  ["Not-So-Stubby Area (NSSA)", "a stub area that may still have its own small ASBR, which sends its routes as type 7; the ABR turns them into type 5 for everyone else"], ~]
```

| Area type | What changes |
|---|---|
| stub area | blocks external routes; gets a default route from the ABR instead |
| totally stubby area | blocks inter-area summaries too |
| Not-So-Stubby Area (NSSA) | a stub area that may still have its own small ASBR, which sends its routes as type 7; the ABR turns them into type 5 for everyone else |

And here a stub area blocks external routes and gets a default route instead:

```play
show: next
say: >-
  Here an ASBR in area 0 brings in an outside route. Area 1 is a normal area, and area 2 is a stub area. The
  ASBR redistributes a static route, 203.0.113.0/24, into OSPF as an external route, type 5. Type 5 LSAs
  flood into every normal area, so ABR 1 passes it into area 1, and r1 learns the external route. But area 2
  is a stub area, so ABR 2 does not flood the type 5 into it. Instead, ABR 2 sends a default route,
  0.0.0.0/0, as a type 3 summary. So where does a router inside area 2 send traffic for 203.0.113.5, an
  external destination?
card: [0, ~, 1, 2, 3, 4, ~]
mark: ["ASBR · area 0", [area 1, "area 2 · stub", stub area], "ASBR · area 0", [ABR area 1/0, area 1], no type 5, "ABR area 0/2", "area 2 · stub"]
think: 4
wait: 1
```

```show
title: A stub area swaps external routes for a default
text: An ASBR in area 0 brings in an outside route; area 1 takes it, stub area 2 gets a default instead.
simplifies: One external route; the LSA that tells routers how to reach the ASBR (type 4) is left out.
stage:
  nodes:
    r1: {at: [40, 220], label: area 1}
    abr1: {at: [280, 220], label: "ABR area 1/0"}
    asbr: {at: [400, 40], label: "ASBR · area 0"}
    abr2: {at: [520, 220], label: "ABR area 0/2"}
    r4: {at: [760, 220], label: "area 2 · stub"}
  links: [r1-abr1, abr1-asbr, asbr-abr2, abr1-abr2, abr2-r4]
start:
  ports: {abr2:r4: {text: stub area, tone: info}}
simulate:
  - caption: The ASBR redistributes a static route, 203.0.113.0/24, into OSPF as an external route (type 5).
    send:
      - {from: asbr, to: abr1, label: "Type 5 · 203.0.113/24", pdu: {proto: OSPF LS Update, LSA: External (type 5), Prefix: 203.0.113.0/24, Advertised by: the ASBR, Scope: every normal area}, tag: [LSA, Prefix], color: "#1c7ed6"}
      - {from: asbr, to: abr2, label: "Type 5 · 203.0.113/24", pdu: {proto: OSPF LS Update, LSA: External (type 5), Prefix: 203.0.113.0/24, Advertised by: the ASBR, Scope: every normal area}, tag: [LSA, Prefix], color: "#1c7ed6"}
  - caption: Type 5 LSAs flood into every normal area, so abr1 passes it into area 1 and r1 learns the external route.
    send: [{from: abr1, to: r1, label: "Type 5 · 203.0.113/24", pdu: {proto: OSPF LS Update, LSA: External (type 5), Prefix: 203.0.113.0/24, Advertised by: the ASBR, Scope: every normal area}, tag: [LSA, Prefix], color: "#1c7ed6"}]
  - caption: Area 2 is a stub area, so abr2 does not flood the type 5 into it.
    ports: {abr2:r4: {text: no type 5, tone: warn}}
  - caption: Instead abr2 sends a default route (0.0.0.0/0) as a type 3 summary. r4 sends everything it has no route for towards abr2, and abr2 knows the way.
    send: [{from: abr2, to: r4, label: "Type 3 · 0.0.0.0/0", pdu: {proto: OSPF LS Update, Area: 2 (stub), LSA: Summary (type 3), Prefix: 0.0.0.0/0, Advertised by: abr2}, tag: [Prefix], color: "#2b8a3e"}]
```

```play
show: A stub area swaps external routes for a default
say: >-
  Toward ABR 2, using the default route it sent. r4 sends everything it has no route for toward ABR 2, and
  ABR 2 knows the way, because it holds the external route.
card: [{still: 4}, ~]
mark: ["ABR area 0/2", [ABR area 0/2, "ASBR · area 0"]]
```

```quiz
question: "A router in area 2 needs to reach 10.1.0.0/24 in area 1. What does it base its path on?"
choices:
  - text: "The type 1 LSAs of every router in area 1"
    why: "Type 1 LSAs stay inside their own area. Routers in area 2 never see them."
  - text: "A type 3 summary from its ABR, with a cost"
    correct: true
    why: "The ABR summarizes other areas into one line per subnet with a cost. Routers trust that signpost and send traffic towards the ABR."
  - text: "A default route, always"
    why: "Only stub areas trade detailed routes for a default. A normal area gets a type 3 summary for each subnet."
```

```quiz
question: "Area 2 is a stub area. Where does a router inside it send traffic for 203.0.113.5, an external destination?"
choices:
  - text: "Nowhere: stub areas can't reach external destinations"
    why: "They can. They just don't carry the external routes themselves; the default route covers them."
  - text: "Towards the ABR, using the default route the ABR sends"
    correct: true
    why: "The ABR blocks type 5 LSAs and sends 0.0.0.0/0 instead, so anything unknown goes to the ABR, which holds the external route."
  - text: "Straight to the ASBR, from the type 5 LSA"
    why: "The type 5 LSA never enters a stub area, so routers inside it don't know the ASBR's route at all."
```

<details class="deeper"><summary>Going deeper: why every area must touch area 0</summary>

Between areas OSPF behaves like a distance-vector protocol: an ABR says "10.1.0.0/24, cost 10" and
other routers believe it without seeing the links behind it. Distance vector can loop, so OSPF
forbids the shape that would let it. Summaries only travel area → backbone → area: an ABR advertises
into area 0 what it learned inside its own areas, and into a non-backbone area what it learned from
area 0. Summaries from a non-backbone area are never passed into another non-backbone area directly,
and an ABR ignores summaries it hears in a non-backbone area when it computes inter-area routes
(RFC 2328 §16.2). The backbone is the hub of a star, so inter-area paths can't form a loop.

An area that can't touch area 0 physically is joined with a **virtual link**, a tunnel through a
transit area that makes the ABR on the far side part of area 0 (the `ospf-multi-area-virtual-links`
lab).

</details>

## The DR: one spokesperson for a shared LAN

Most links join exactly two routers. A **broadcast** link, an Ethernet switch with many routers on
it, joins several. If six routers on one switch all became Full with each other, that would be 15
adjacencies, each flooding the same LSAs.

So the routers on a LAN elect a **Designated Router (DR)** and a **Backup Designated Router (BDR)**.
Everyone becomes Full with the DR and BDR only, and the DR describes the LAN in a type 2 LSA. It's
like a meeting that picks a note-taker: everyone tells the note-taker, and the note-taker tells
everyone. The highest **priority** wins, then the highest Router ID; a new router with a higher
priority does not take over from a working DR. The routers that are neither DR nor BDR are called
**DROther** in `show` output.

The priority is a number from 0 to 255 on each router's interface, with a default of 1; priority 0
means "never elect me". The DR and BDR are per LAN, not per router: one router can be DR on one
switch and DROther on another.

On a link with just two routers the election is wasted effort, so labs often set the link type to
**point-to-point**: no DR, and the pair go straight to swapping databases.

Step through an election on a four-router LAN:

```play
show: next
say: >-
  Most links join exactly two routers. A broadcast link, an Ethernet switch with many routers on it, joins
  several. If every router on the switch became Full with every other, each pair would flood the same LSAs.
  So the routers on a LAN elect a Designated Router, or DR, and a Backup Designated Router, or BDR.
  Everyone becomes Full with the DR and BDR only, and the DR describes the LAN in a type 2 LSA. It's like a
  meeting that picks a note-taker: everyone tells the note-taker, and the note-taker tells everyone. Each
  router's interface has a priority, a number from 0 to 255, with a default of 1, and priority 0 means never
  elect me. The highest priority wins, then the highest Router ID. Here all four send Hellos to 224.0.0.5,
  each carrying its priority. They listen for 40 seconds before voting, so nobody crowns itself too early.
  r2 has the highest priority, 100, and becomes DR. r1 and r3 tie at priority 1, so the higher Router ID,
  r3, at 3.3.3.3, becomes BDR. r4 has priority 0, so it can never be either. The routers that are neither DR
  nor BDR are called DROther in show output. Now r1 has a new LSA. It sends it to 224.0.0.6, which only the
  DR and BDR listen on. The DR repeats it once to 224.0.0.5, which every OSPF router on the LAN listens on.
  One spokesperson, one announcement. A new router with a higher priority doesn't take over from a working
  DR: a fifth router with priority 200 plugging in later wouldn't, because that would reset every adjacency
  on the LAN. And the DR and BDR are per LAN, not per router: one router can be DR on one switch and DROther
  on another.
card: [0, ~, ~, ~, ~, ~, ~, ~, 1, ~, 2, ~, ~, ~, 3, ~, 4, ~, 5, ~]
mark: ["(none)", [r1, r2, r3, r4], "(none)", "(none)", ~, ~, ["1", "100", "0"], "(none)", "(none)", ~, [r2, "100", 2.2.2.2, DR],
  [r1, r3, "1", 1.1.1.1, 3.3.3.3, BDR], [r4, "0", 4.4.4.4], DROther, "(none)", [DR, BDR], [r1, r2, r3, r4], ~, ~, [DR, DROther]]
```

```show
title: Four routers on one switch elect a DR and BDR
text: Priority first, then the highest Router ID. Priority 0 can never win.
simplifies: The 40-second wait before the first election is compressed into one step; real Hellos repeat every 10 seconds.
stage:
  nodes:
    sw: {at: [250, 80], kind: switch}
    r1: {at: [40, 30], label: "pri 1 · 1.1.1.1"}
    r2: {at: [460, 30], label: "pri 100 · 2.2.2.2"}
    r3: {at: [40, 130], label: "pri 1 · 3.3.3.3"}
    r4: {at: [460, 130], label: "pri 0 · 4.4.4.4"}
  links: [r1-sw, r2-sw, r3-sw, r4-sw]
tables:
  "LAN roles":
    columns: [router, priority, Router ID, role]
    rows:
      - [r1, "1", 1.1.1.1, "-"]
      - [r2, "100", 2.2.2.2, "-"]
      - [r3, "1", 3.3.3.3, "-"]
      - [r4, "0", 4.4.4.4, "-"]
simulate:
  - caption: All four send Hellos with destination address 224.0.0.5, each carrying its priority. They listen for 40 seconds before voting, so nobody crowns itself too early.
    send:
      - {path: [r1, sw, r2], label: "Hello · pri 1", pdu: {proto: OSPF Hello, Router ID: 1.1.1.1, Dst: 224.0.0.5, Priority: 1, DR: 0.0.0.0 (none yet)}, tag: [Priority], color: "#1c7ed6"}
      - {path: [r4, sw, r1], label: "Hello · pri 0", pdu: {proto: OSPF Hello, Router ID: 4.4.4.4, Dst: 224.0.0.5, Priority: 0, DR: 0.0.0.0 (none yet)}, tag: [Priority], color: "#1c7ed6", at: 1.6}
      - {path: [r2, sw, r3], label: "Hello · pri 100", pdu: {proto: OSPF Hello, Router ID: 2.2.2.2, Dst: 224.0.0.5, Priority: 100, DR: 0.0.0.0 (none yet)}, tag: [Priority], color: "#1c7ed6", at: 3.2}
  - caption: r2 has the highest priority and becomes DR. r1 and r3 tie at priority 1, so the higher Router ID, r3 (3.3.3.3), becomes BDR. r4 has priority 0, so it can never be either.
    ports:
      r2:sw: {text: DR, tone: ok}
      r3:sw: {text: BDR, tone: info}
      r1:sw: {text: DROther, tone: muted}
      r4:sw: {text: DROther, tone: muted}
    tables: {"LAN roles": {set: [[r1, "1", 1.1.1.1, DROther], [r2, "100", 2.2.2.2, DR], [r3, "1", 3.3.3.3, BDR], [r4, "0", 4.4.4.4, DROther]]}}
  - caption: r1 has a new LSA. It sends it with destination address 224.0.0.6, which only the DR and BDR listen on.
    send:
      - {path: [r1, sw, r2], label: "LSU · dst 224.0.0.6", pdu: {proto: OSPF LS Update, Router ID: 1.1.1.1, Dst: 224.0.0.6 (DR and BDR), LSA: r1's new LSA}, tag: [Dst], color: "#e8590c"}
      - {path: [r1, sw, r3], color: "#e8590c"}
  - caption: The DR repeats it once with destination address 224.0.0.5, which every OSPF router on the LAN listens on. One spokesperson, one announcement.
    send:
      - {path: [r2, sw, r4], label: "LSU · dst 224.0.0.5", pdu: {proto: OSPF LS Update, Router ID: 2.2.2.2, Dst: 224.0.0.5 (all routers), LSA: r1's new LSA}, tag: [Dst], color: "#2b8a3e"}
      - {path: [r2, sw, r3], color: "#2b8a3e"}
      - {path: [r2, sw, r1], color: "#2b8a3e"}
  - caption: A fifth router with priority 200 plugging in later would not take over. A working DR is never replaced, because that would reset every adjacency on the LAN.
```

```quiz
question: "In the election above, why is r3 the BDR and not r1?"
choices:
  - text: "r3 booted first"
    why: "Boot order matters only for who already holds a role. Here all four voted together, so priority and Router ID decide."
  - text: "They tie on priority, and r3 has the higher Router ID"
    correct: true
    why: "Highest priority wins first; on a tie, the highest Router ID wins. 3.3.3.3 beats 1.1.1.1."
  - text: "r1 has priority 1, which means it can't be elected"
    why: "Only priority 0 makes a router ineligible. Priority 1 is the default and can win."
```

## OSPF for IPv6

OSPF version 2 carries IPv4. **OSPFv3** carries IPv6. The ideas are the same: Hellos, LSAs, areas,
SPF. The differences, covered in their own lab, are that neighbors talk using **link-local**
addresses, and addresses moved out of the router LSA into LSAs of their own.

Step through how OSPFv3 neighbors talk and where the addresses went:

```play
show: next
say: >-
  OSPF version 2 carries IPv4, and OSPFv3 carries IPv6. The ideas are the same: Hellos, LSAs, areas, SPF.
  Two things differ. First, neighbors talk using link-local addresses. r1's Hello is sent from its
  link-local address, as the source, to the address that all OSPF routers listen on, as the destination.
  Neighbors never need a global address on the link. r2 answers the same way, from its own link-local
  address. They reach Full. Second, addresses moved out of the router LSA, into LSAs of their own. r1's
  Router LSA now describes only its links and costs, with no addresses in it. Its subnet travels in a
  separate Intra-Area-Prefix LSA. If r1's address changes, only the prefix LSA changes. The map of links
  stays the same, so routers don't have to rebuild it.
card: [0, ~, ~, ~, 1, ~, 2, ~, 3, ~, ~, 4, ~]
mark: ["(none)", ~, ~, ["fe80::1", "fe80::2"], "fe80::1", ~, "fe80::2", Full, "(none)", ~, ~, "(none)", ~]
```

```show
title: OSPFv3 talks link-local and carries prefixes separately
text: The same Hello and flooding as OSPFv2, with IPv6 addresses.
simplifies: Two routers on one link; the database swap before Full is left out.
stage:
  nodes:
    r1: {at: [80, 120], label: fe80::1}
    r2: {at: [420, 120], label: fe80::2}
  links: [r1-r2]
simulate:
  - caption: r1's Hello uses its link-local address, fe80::1, as the source address and ff02::5 (all OSPF routers) as the destination address. Neighbors never need a global address on the link.
    send: [{from: r1, to: r2, label: "Hello · src fe80::1", pdu: {proto: OSPFv3 Hello, Src: fe80::1, Dst: ff02::5, Instance ID: 0}, tag: [Src, Dst], color: "#1c7ed6"}]
  - caption: r2 answers the same way, sourced from fe80::2. They reach Full.
    send: [{from: r2, to: r1, label: "Hello · src fe80::2", pdu: {proto: OSPFv3 Hello, Src: fe80::2, Dst: ff02::5, Instance ID: 0}, tag: [Src, Dst], color: "#1c7ed6"}]
    ports: {r1:r2: {text: Full, tone: ok}, r2:r1: {text: Full, tone: ok}}
  - caption: r1's Router LSA now describes only its links and costs, with no addresses in it. Its subnet 2001:db8:1::/64 travels in a separate Intra-Area-Prefix LSA.
    send:
      - {from: r1, to: r2, label: "Router LSA · links", pdu: {proto: OSPFv3 LS Update, LSA: Router LSA, Lists: links and costs, Prefixes: none}, tag: [Prefixes], color: "#1c7ed6"}
      - {from: r1, to: r2, label: "Prefix LSA · 2001:db8:1::/64", pdu: {proto: OSPFv3 LS Update, LSA: Intra-Area-Prefix LSA, Prefix: "2001:db8:1::/64", Belongs to: r1}, tag: [Prefix], color: "#2b8a3e", at: 1}
  - caption: If r1's address changes, only the prefix LSA changes. The map of links stays the same, so routers don't have to rebuild it.
```

```quiz
question: "An OSPFv3 router changes the global IPv6 prefix on one of its LANs. Which of its LSAs changes?"
choices:
  - text: "Its Router LSA, because the router's links changed"
    why: "In OSPFv3 the Router LSA holds no addresses, only links and costs, and those didn't change."
  - text: "Only the LSA that carries its prefixes"
    correct: true
    why: "OSPFv3 moved addresses into separate prefix LSAs, so a new prefix touches only those, not the map of links."
  - text: "None: OSPFv3 learns prefixes from neighbor Hellos"
    why: "Hellos only find neighbors, using link-local addresses. Prefixes are always carried in LSAs."
```

## Reacting fast

When a link fails, OSPF only reacts once it knows. Waiting out a 40-second dead interval is slow, so
labs add **Bidirectional Forwarding Detection (BFD)**, a tiny hello sent many times a second. It
declares a link dead after a set number of missed packets (the multiplier). So its detection time
is the packet interval times the multiplier ([RFC 5880 §6.8.4](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.8.4)): 300 milliseconds × 3 = 0.9 seconds with the values the
labs use.

Routers also wait a moment before running SPF, so a burst of changes is handled in one go.

Step through the same failure noticed by the dead interval and by Bidirectional Forwarding Detection:

```play
show: next
say: >-
  When a link fails, OSPF only reacts once it knows. Waiting out a 40-second dead interval is slow. So labs
  add Bidirectional Forwarding Detection, or BFD, a tiny hello sent many times a second. It declares a link
  dead after a set number of missed packets, called the multiplier. So its detection time is the packet
  interval times the multiplier: 300 milliseconds times 3, which is 0.9 seconds, with the values the labs
  use. Here BFD runs beside OSPF on the link between r1 and r2, a tiny packet every 300 milliseconds in each
  direction, and traffic for r4 goes via r2. Now the link stops passing packets, without losing light, so
  only missing packets give it away. r1's BFD packets vanish, and r1 hears nothing back. After three missed
  packets, 0.9 seconds, BFD tells OSPF that r2 is gone. Without BFD, OSPF would keep sending traffic into
  the dead link for up to 40 seconds. r1 floods a new Router LSA without the link to r2, waits a moment in
  case more changes follow, then runs SPF once, and reroutes via r3. Routers wait that moment before running
  SPF so that a burst of changes is handled in one go.
card: [0, ~, ~, ~, ~, 1, 2, ~, 3, ~, 4, ~]
mark: ["(none)", [OSPF dead interval, 40 s], "(none)", ~, ["BFD 300 ms × 3", "0.9 s"], [west, north], [west, north], ~, [BFD down, "0.9 s"],
  [OSPF dead interval, 40 s], [west, south, east], ~]
```

```show
title: BFD notices a dead link in under a second
text: The r1–r2 link fails silently (no light lost), so only missing packets give it away.
simplifies: BFD packets every 300 milliseconds with a multiplier of 3, the usual lab values; the SPF wait is shown as one step.
stage:
  nodes:
    r1: {at: [40, 130], label: west}
    r2: {at: [250, 30], label: north}
    r3: {at: [250, 230], label: south}
    r4: {at: [460, 130], label: east}
  links: [r1-r2, r1-r3, r2-r4, r3-r4]
tables:
  "r1: how long until r2 is declared down":
    columns: [detector, time]
    rows:
      - [OSPF dead interval, 40 s]
      - [BFD 300 ms × 3, 0.9 s]
simulate:
  - caption: BFD runs beside OSPF on the r1–r2 link, a tiny packet every 300 milliseconds in each direction. Traffic for r4 goes via r2.
    send:
      - {from: r1, to: r2, label: BFD, pdu: {proto: BFD Control, State: Up, Interval: 300 ms, Detect Mult: 3}, tag: [State, Interval], color: "#1c7ed6"}
      - {from: r2, to: r1, label: BFD, pdu: {proto: BFD Control, State: Up, Interval: 300 ms, Detect Mult: 3}, tag: [State, Interval], color: "#1c7ed6", at: 0.3}
      - {path: [r1, r2, r4], label: data, color: "#e8590c", at: 0.6}
  - caption: The link stops passing packets. r1's BFD packets vanish, and r1 hears nothing back.
    links: {r1:r2: down}
    send: [{from: r1, to: r2, label: BFD, pdu: {proto: BFD Control, State: Up, Interval: 300 ms, Detect Mult: 3}, tag: [State], color: "#1c7ed6", drop: lost}]
  - caption: After three missed packets, 0.9 seconds, BFD tells OSPF that r2 is gone. Without BFD, OSPF would keep sending traffic into the dead link for up to 40 seconds.
    ports: {r1:r2: {text: BFD down, tone: bad}}
  - caption: r1 floods a new Router LSA without the r1–r2 link, waits a moment in case more changes follow, then runs SPF once and reroutes via r3.
    send:
      - {from: r1, to: r3, label: "LSU r1 (no r2 link)", pdu: {proto: OSPF LS Update, LSA: r1's Router LSA, Removed: link to r2}, tag: [Removed], color: "#1c7ed6"}
      - {path: [r1, r3, r4], label: data, color: "#e8590c", at: 0.6}
```

```quiz
question: "Why do routers wait a moment before running SPF after an LSA changes?"
choices:
  - text: "So a burst of changes is handled in one SPF run"
    correct: true
    why: "One failure often triggers several LSAs. Waiting briefly lets one run cover them all, instead of recomputing again and again."
  - text: "So BFD has time to confirm the failure"
    why: "BFD has already done its job by then: it is what started the change. The SPF wait is about batching LSAs."
  - text: "Because SPF can only run once every 40 seconds"
    why: "40 seconds is the default dead interval, nothing to do with SPF. SPF waits are milliseconds to seconds."
```

## Summary

- OSPF is a link-state protocol. Every router floods a description of its own links, every router collects the same
  map, and each one computes its own routes from it.
- Routers find each other with Hellos. The area, the intervals, the area type, authentication and, on most links, the
  subnet must match, or no neighbor relationship forms.
- Neighbors move from Down through Init and 2-Way to Full. Only Full neighbors share routes.
- Descriptions travel as Link-State Advertisements (LSAs). A higher sequence number means a newer copy, and a copy
  that reaches 3,600 seconds of age is deleted.
- Shortest Path First (SPF) picks the path with the lowest total cost, and uses paths of equal cost together.
- Areas keep the map small. An Area Border Router passes only prefixes and costs between areas, always through
  Area 0.
- On a shared LAN the routers elect a Designated Router and a backup, so that not every pair has to become Full.
- Bidirectional Forwarding Detection finds a failure in under a second with the labs' values, where the dead interval takes
  40 seconds by default.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Link-state protocol | Routers share descriptions of their own links, not finished routes | The idea: everyone draws the same map |
| Link-State Database (LSDB) | All the LSAs a router holds: the shared map | LSAs: the descriptions themselves |
| Router ID | A router's 32-bit name, written like an address | Neighbors: the Hello |
| Hello | The packet that finds neighbors and carries the settings that must match | Neighbors: the Hello |
| Dead interval | How long a router waits without a Hello before it declares the neighbor gone | Neighbors: the Hello |
| 2-Way | Each router has seen its own Router ID in the other's Hello | Neighbors: the Hello |
| Full | The two routers' databases match, and they share routes | Neighbors: the Hello |
| Link-State Advertisement (LSA) | One description, with an age, a sequence number and a checksum | LSAs: the descriptions themselves |
| Flooding | Passing a new LSA to every neighbor except the one it came from | LSAs: the descriptions themselves |
| Cost | An interface's number, usually worked out from its speed; the lowest total wins | SPF: shortest path from here |
| Area Border Router (ABR) | A router in Area 0 and another area that passes summaries between them | Areas: keeping the map small |
| Designated Router (DR) | The router that speaks for a shared LAN and describes it in a type 2 LSA | The DR: one spokesperson for a shared LAN |

## Check your understanding

1. r1 and r2 share a link, but r1 uses a Hello interval of 10 seconds and r2 uses 5. Do they become
   neighbors?

   <details class="deeper"><summary>Answer</summary>

   No. Hello and dead intervals must match, so each router ignores the other's Hellos. They never
   reach 2-Way.

   </details>

2. A router's LSDB has a type 1 LSA from r3 with sequence number 0x80000005. A new one arrives with
   0x80000006. What happens?

   <details class="deeper"><summary>Answer</summary>

   The higher sequence number is newer, so the router replaces its copy, acknowledges it, floods it
   to its other neighbors, and runs SPF again.

   </details>

3. A router in area 1 needs to reach a subnet in area 2. Does it see the links inside area 2?

   <details class="deeper"><summary>Answer</summary>

   No. It sees a type 3 summary from its ABR, with a cost. It trusts that cost and sends the traffic
   towards the ABR, which knows the way across area 0.

   </details>

4. Four routers share one switch. How many Full adjacencies does each non-DR, non-BDR router have on
   that LAN?

   <details class="deeper"><summary>Answer</summary>

   Two: one with the DR and one with the BDR. With the other non-DR routers it stays at 2-Way.

   </details>

## Where you'll see this

- `ospf-reading-adjacencies-and-network-types`, `ospf-adjacencies-hellos`, `ospf-adjacencies-dr-bdr`, `ospf-adjacencies-p2p` and `ospf-adjacencies-mtu-exstart`: Hellos, the values that must match, neighbor states, DR election, point-to-point links, and MTU mismatch in ExStart.
- `ospf-reading-lsas-lsdb-and-spf`, `ospf-lsdb-spf-lsa-flooding`, `ospf-lsdb-spf-spf-costs` and `ospf-lsdb-spf-ecmp`: LSA headers, reliable flooding, cost, Dijkstra's SPF and equal-cost paths.
- `ospf-reading-areas-external-and-stubs`, `ospf-multi-area-abr-summary`, `ospf-multi-area-summarization`, `ospf-multi-area-virtual-links`, `ospf-external-stub-nssa-asbr-external`, `ospf-external-stub-nssa-totally-stubby` and `ospf-external-stub-nssa-nssa`: areas, ABRs, summarization, virtual links, external routes and special areas.
- `ospf-reading-ospfv3`, `ospf-ospfv3-link-local`, `ospf-ospfv3-prefix-decoupling` and `ospf-ospfv3-instance-id`: OSPF redesigned for IPv6.
- `ospf-reading-convergence-and-operations`, `ospf-convergence-bfd`, `ospf-convergence-throttling`, `ospf-convergence-max-metric` and `ospf-convergence-graceful-restart`: BFD, exponential throttling, stub-router max-metric and graceful restart.
- `ospf-troubleshooting`: the module's final lab, with six hidden faults to find and fix in a multi-area network.

## Reference

- C. Hedrick, ["Routing Information Protocol"](https://www.rfc-editor.org/rfc/rfc1058.html), RFC 1058, 1988: RIP as a de facto standard (§1), its 15-hop limit and reliance on counting to infinity, expected to matter mainly on slow lines (§1.1)
- J. Moy (editor), ["Experience with the OSPF Protocol"](https://www.rfc-editor.org/rfc/rfc1246.html), RFC 1246, 1991: OSPF version 1 in RFC 1131, October 1989 (§2.0, reference [1]); OARnet, Ohio's regional network, running OSPF since October 15, 1990 with 14 routers; 3 of its 10 DS1 circuits on flapping microwave, adjacencies up in about 2 seconds and routes cutting over at once, RIP taking about 3 to 6 minutes and sometimes not cutting back, faster cutover as its prime motivation (§6.3, §6.3.1, §6.3.2)
- J. Moy, ["OSPF Protocol Analysis"](https://www.rfc-editor.org/rfc/rfc1245.html), RFC 1245, 1991: OSPF as a link-state protocol developed by the IETF OSPF Working Group, against RIP's distance-vector design (§1.1, §2.0)
- [RFC 2328](https://www.rfc-editor.org/rfc/rfc2328.html) (April 1998): OSPF version 2; the packet header and Hello (Appendix A.3.1, A.3.2), AuType values (Appendix D), protocol 89, multicast, TTL 1 and Internetwork Control precedence (Appendix A.1), the eight neighbor states (§10.1), the inactivity timer (§10), LSA comparison (§13.1), SPF (§16.1), the backbone rule for summaries (§12.4.3, §16.2), architectural constants (Appendix B); OSPF as an IGP for one Autonomous System, based on link-state technology (§1), and the ARPANET protocol as the first link-state protocol and the starting point for all others, for single-vendor switches on serial lines (§1.3) (Introduction).
- [FRR 10.4 source, `lib/libospf.h`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/libospf.h), [`ospfd/ospfd.h`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospfd.h) and [`ospfd/ospf_interface.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_interface.c): RFC constants, `OSPF_LS_REFRESH_JITTER`, default reference bandwidth (100000, divided by the interface speed in Mbit/s by `ospf_if_get_output_cost()`).
- [Nokia SR Linux 25.10 YANG, `srl_nokia-ospf.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): `reference-bandwidth` default `400000000` kbps.
- Live capture from the `mpls-l3vpn-pe-ce-ospf` lab (FRR 10.4.1): two Hellos on a point-to-point link (Going deeper: what a Hello looks like on the wire)
- Internet Engineering Steering Group, ["Choosing a 'Common IGP' for the IP Internet"](https://www.rfc-editor.org/rfc/rfc1371.html), RFC 1371, October 1992: why one common, non-proprietary routing protocol was wanted, the two candidates, and the recommendation of OSPF as "MUST IMPLEMENT" (§1, §7.1)
- D. Katz and D. Ward, ["Bidirectional Forwarding Detection (BFD)"](https://www.rfc-editor.org/rfc/rfc5880.html), RFC 5880, June 2010: detection time is the transmit interval times the detect multiplier (§6.8.4)
- R. Coltun, D. Ferguson, J. Moy and A. Lindem, ["OSPF for IPv6"](https://www.rfc-editor.org/rfc/rfc5340.html), RFC 5340, July 2008: OSPF version 3 (Introduction)
- P. Lapukhov, A. Premji and J. Mitchell (editor), ["Use of BGP for Routing in Large-Scale Data Centers"](https://www.rfc-editor.org/rfc/rfc7938.html), RFC 7938, August 2016: in routed data-center designs an IGP such as OSPF is commonly the primary routing protocol (§4.3) (Introduction)
- E. Rosen, P. Psenak and P. Pillay-Esnault, ["OSPF as the Provider/Customer Edge Protocol for BGP/MPLS IP Virtual Private Networks (VPNs)"](https://www.rfc-editor.org/rfc/rfc4577.html), RFC 4577, June 2006: many VPNs expected to use OSPF as their IGP, and OSPF allowed on the PE-CE link (§1) (Introduction)
- D. Katz, K. Kompella and D. Yeung, ["Traffic Engineering (TE) Extensions to OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc3630.html), RFC 3630, September 2003, and P. Psenak and S. Previdi (editors), ["OSPF Extensions for Segment Routing"](https://www.rfc-editor.org/rfc/rfc8665.html), RFC 8665, December 2019 (Introduction)
- E. W. Dijkstra, ["From my Life"](https://www.cs.utexas.edu/~EWD/transcriptions/EWD11xx/EWD1166.html), 29 November 1993: the 1956 computer demonstration, the café terrace, and the paper offered to Numerische Mathematik in 1959
