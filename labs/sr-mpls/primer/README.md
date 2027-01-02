# Segment routing basics

## Introduction

**What segment routing is.** The Multiprotocol Label Switching (MPLS) module built label paths with a separate protocol, the
Label Distribution Protocol (LDP). Segment routing (SR) keeps the labels and the fast core but
drops LDP: the routing protocol the core already runs hands out the labels itself. And because
the ingress router can write a whole route into the packet, the same idea gives fast reroute and
traffic engineering.

**The problem it solves.** Before segment routing, a provider that wanted labels everywhere and
engineered paths ran three control protocols in its core: the Interior Gateway Protocol (IGP), such
as Intermediate System to Intermediate System (IS-IS), for the routes; LDP for the labels; and
Resource Reservation Protocol - Traffic Engineering (RSVP-TE) for paths that leave the shortest one.
Each has its own neighbors and sessions, and LDP has to stay in step with the IGP. The first Part,
"The problem with LDP", steps through what happens when it doesn't, and what the extra protocols cost.

**Where it came from.** The earliest public description we found is an Internet Engineering Task Force (IETF) draft of March 12, 2013, "Segment Routing with IS-IS Routing Protocol". Three of its nine authors were at Cisco. The other six worked for network operators: Deutsche Telekom, Orange, Telekom Srbija, British Telecom and TDC Oy ([the draft](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt)). It doesn't say who had the idea first. (TDC is short for Tele Danmark Communications, according to [Wikipedia](https://en.wikipedia.org/wiki/TDC_A/S); the draft names the company only as TDC Oy.)

It argued for simplicity: fewer protocols to run, and no more patching the gap between LDP and the IGP. Others were thinking along the same lines. About three weeks later (April 5) a separate draft, with authors from Juniper, Level 3, Amazon and Verizon, also proposed putting MPLS labels into IS-IS ([draft-gredler-isis-label-advertisement-00](https://www.ietf.org/archive/id/draft-gredler-isis-label-advertisement-00.txt)).

On October 25, 2013 the IETF approved a working group for segment routing, Source Packet Routing in Networking (SPRING) ([group history](https://datatracker.ietf.org/wg/spring/history/)). The editors of its requirements document, Request for Comments (RFC) 7855, were Stefano Previdi and Clarence Filsfils of Cisco; its other authors came from Orange, Deutsche Telekom and Jive Communications. The architecture itself followed as RFC 8402 in July 2018, and "Who asked for segment routing" in the first Part tells what the requirements asked for.

**Where it's used today.** Segment routing over MPLS is a finished set of standards: the
architecture (RFC 8402, July 2018), its MPLS data plane (RFC 8660) and its extensions to IS-IS
(RFC 8667) and to Open Shortest Path First (OSPF) (RFC 8665), all three from December 2019. Cisco,
Juniper and Nokia document how to turn it on in IS-IS, as the vendor notes in
`srmpls-segment-routing-srgb-adj-sids` show. FRRouting (FRR), the open-source router in these labs,
implements it in IS-IS and OSPF, and its documentation still calls that support experimental. Two
IETF documents describe where it goes in: next to LDP in a running network, one region at a time
(RFC 8661), and in large data centers that route with the Border Gateway Protocol (BGP) (RFC 8670,
written with authors from LinkedIn and Facebook).

**Where this lesson fits.** This lesson comes first in the segment routing module: the ideas and the
words, with no commands. It follows the MPLS module. Next, `srmpls-reading-sids-and-igp` takes the
label header and the IS-IS encodings apart, and the `srmpls-segment-routing-*` labs build it. Fast
reroute (`srmpls-reading-fast-reroute`, `srmpls-ti-lfa-*`) and traffic engineering
(`srmpls-reading-policies-and-flex-algo`, `srmpls-traffic-engineering-*`, `srmpls-flex-algo-*`)
follow, and `srmpls-troubleshooting` closes the module.

## Before you start

This lesson assumes:

- **MPLS labels and LDP:** how a label is pushed, swapped and popped, and how LDP gives a label to each route. The MPLS module teaches both.
- **Intermediate System to Intermediate System (IS-IS):** routers flood link-state information, and each one computes shortest paths from it with the link metrics.
- **Border Gateway Protocol (BGP):** what a route's next hop is, and that a provider's edge routers exchange customer routes over BGP.

## The problem with LDP

LDP works, but it's one more protocol on every router, with its own neighbors, sessions and
failures. Worse, it must stay in step with the Interior Gateway Protocol (IGP): when the IGP moves
traffic onto a link where LDP isn't ready, packets are dropped.

<details class="deeper"><summary>Going deeper: when exactly LDP and the IGP fall out of step</summary>

The gap is narrower than "every failure", and knowing where it really is matters when you debug an
LDP network.

When LDP runs with **downstream unsolicited** label advertisement and **liberal label
retention** (Request for Comments (RFC) 5036 §2.6.2–§2.6.3), every LDP neighbor sends its label for every prefix, and the router
keeps all of them, not only the one from its current next hop. So when r1–r2 fails (in the five-router network drawn below) and Intermediate System to Intermediate System (IS-IS) picks
r4, r1 normally *already holds* r4's label for r5 and switches at once.

The real gap opens when the IGP adjacency on a link is up but the LDP session over it is not:

- a link comes back after maintenance. IS-IS forms its adjacency and starts using
  the link, while LDP still has to open its Transmission Control Protocol (TCP) session (port 646),
  exchange Initialization messages and stream every label mapping;
- the LDP session on a link drops (a filter, a crashed process, a mistyped password) while IS-IS
  stays up.

In both cases the IGP sends traffic into a link with no label, and a Border Gateway Protocol
(BGP)-free core, whose routers carry no customer routes, drops it. **LDP-IGP synchronization** (RFC 5443) is the patch: until LDP is
operational on a link, the IGP advertises that link at maximum metric so nothing prefers it.
Segment routing removes the problem rather than patching it, because the label arrives in the same
IS-IS packet as the route.

</details>

LDP also costs memory and messages. In the mode described above, each router receives a label from
every LDP neighbor for every destination, and keeps them all. The LDP standard is open about the
trade: the spare labels let a router react quickly when routing changes, and the price is that
labels nobody needs are handed out and stored
([RFC 5036 §2.6.2.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.2.2)).

A March 2013 draft, the one that proposed segment routing for IS-IS, turned that into a sum. Its example
router has 260 adjacent routers and 40 remote ones reached over traffic engineering tunnels, so 300
neighbors in all, and 5,000 destinations. Every neighbor sends a label for every
destination, so the router stores 1,500,000 of them. With segment routing it needs 5,000, one per
destination ([draft-previdi-filsfils-isis-segment-routing-00 §2.1](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt)).
That's the authors' own example, chosen to make their case, but the shape is right: LDP's
stock of labels grows with neighbors times destinations.

Step through the gap that LDP leaves when a link fails. r1 and r5 are the provider edge (PE) routers, where customers connect. The core routers r2, r3 and r4 carry no customer routes, a design called a BGP-free core. So a packet that loses its label in the core has nowhere to go.

```show
title: The IGP moves first, LDP catches up later
text: Step through a link failure in an LDP network, where IS-IS has a new path before LDP has a label for it.
simplifies: Five routers, one customer packet. The LDP session on r1–r4 is still coming back up after maintenance while IS-IS on that link is already up, the case RFC 5443 describes. Timers are slowed down. LDP Hellos, the TCP session setup and the Shortest Path First (SPF) run are not shown.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [180, 140], label: PE}
    r2: [360, 40]
    r3: [560, 40]
    r4: [460, 240]
    r5: {at: [720, 140], label: PE}
  links: [h1-r1, r1-r2, r1-r4, r2-r3, r3-r5, r4-r5]
start:
  ports:
    r1:r2: {text: "LDP up", tone: ok}
    r1:r4: {text: "IS-IS up, LDP not yet", tone: warn}
tables:
  "r1: how it reaches r5":
    columns: [field, value]
    rows:
      - [IGP next hop, r2]
      - [LDP label from that neighbor, "24005"]
simulate:
  - caption: Everything works. h1's packet arrives at r1, which pushes the label r2 gave it for r5 (24005), and the core switches it on labels alone.
    send: [{path: [h1, r1, r2, r3, r5], label: "MPLS 24005 + IP", color: "#e8590c"}]
  - caption: The r1–r2 link fails. IS-IS on r1 notices, recomputes and picks r4 as the new next hop for r5.
    links: {r1:r2: down}
    ports: {r1:r2: {text: down, tone: muted}}
    tables: {"r1: how it reaches r5": {set: [[IGP next hop, r4]]}}
  - caption: r1's LDP session with r4 is still not up, so r1 holds no label from r4 for r5. r1 sends the packet unlabeled, as a plain Internet Protocol (IP) packet.
    tables: {"r1: how it reaches r5": {set: [[LDP label from that neighbor, "none yet"]]}}
    send: [{from: h1, to: r1, label: IP packet, color: "#e8590c"}]
  - caption: r4 is in the BGP-free core, so it has no route for h2's network. It drops the plain IP packet. Traffic is lost until LDP catches up.
    send: [{path: [r1, r4, r5], label: IP 192.168.2.10, color: "#e8590c", drop: "no route at r4"}]
  - caption: Later the LDP session with r4 comes up and r4 sends its label mapping for r5. Traffic flows again. Segment routing removes this gap, because IS-IS itself carries the labels.
    ports: {r1:r4: {text: "label 24105", tone: ok}}
    tables: {"r1: how it reaches r5": {set: [[LDP label from that neighbor, "24105"]]}}
    send: [{path: [r1, r4, r5], label: "MPLS 24105 + IP", color: "#e8590c"}]
```

```quiz
question: "In an LDP network the r1–r2 link fails and IS-IS moves r1's path for r5 onto r4 before LDP has a label from r4. Why are packets lost, rather than just routed as plain IP?"
choices:
  - text: "The core routers r2, r3 and r4 carry no customer routes, so an unlabeled packet for a customer address has no route there"
    correct: true
    why: "That is the BGP-free core: only the label gets a packet across it. Without a label, r4 finds no route for the customer's destination address and drops it."
  - text: "IS-IS drops packets on purpose until LDP is ready"
    why: "IS-IS knows nothing about LDP's state unless a feature such as LDP-IGP synchronization is configured, and even then it steers away from the link rather than dropping."
  - text: "r4 drops every packet with no label on principle"
    why: "r4 forwards plain IP packets if it has a route for the destination address, for example a loopback; it just has no route for customer networks."
```

### Traffic engineering cost even more

And LDP can only follow the IGP's shortest path. To send some traffic another way, say video over
the long, empty path, providers added a second protocol, Resource Reservation Protocol - Traffic
Engineering (RSVP-TE). It signals a tunnel hop by hop along a path the ingress chooses, and it can
reserve bandwidth on the way ([RFC 3209 §1](https://www.rfc-editor.org/rfc/rfc3209.html#section-1)). In return, every router along a tunnel
has to remember it.

The cost shows up in three ways:

- **Tunnels multiply.** Traffic engineering of this kind builds a logical full mesh, a tunnel from every edge router to every other, and the tunnels bunch together in the core ([RFC 5439 §1.1](https://www.rfc-editor.org/rfc/rfc5439.html#section-1.1)).
- **State must be refreshed.** RSVP-TE is a *soft state* protocol: a tunnel that isn't refreshed goes away. So neighbors keep repeating messages for each tunnel, commonly every 30 seconds ([RFC 5439 §2.3](https://www.rfc-editor.org/rfc/rfc5439.html#section-2.3)). RFC 2961 later cut that message load a great deal, but the state itself stays.
- **One tunnel is one path.** Where several paths cost the same, Internet Protocol (IP) routing spreads traffic over all of them. An RSVP-TE tunnel follows a single one, so operators had to build several tunnels side by side to get the spreading back ([Filsfils and others, 2015](https://dspace.networks.imdea.org/bitstream/20.500.12761/205/1/the_segment-routing_architecture_2015.pdf)).

None of this made RSVP-TE a bad protocol. It did something LDP couldn't. But an operator who wanted
labels everywhere *and* engineered paths ended up running three control protocols in the core: the
IGP, LDP and RSVP-TE.

```quiz
question: "Why did providers add RSVP-TE alongside LDP?"
choices:
  - text: "LDP labels only follow the IGP's shortest path, so steering some traffic another way needed a second protocol"
    correct: true
    why: "LDP binds labels along the shortest path; RSVP-TE signals explicit tunnels, at the cost of state on every router along each tunnel."
  - text: "LDP cannot carry IPv4 traffic"
    why: "LDP carries IPv4 perfectly well; the limit is that its paths are always the IGP's shortest ones."
  - text: "RSVP-TE replaced the IGP"
    why: "RSVP-TE runs alongside the IGP and uses its topology; it never replaces it."
```

### Who asked for segment routing

The push came from operators as well as vendors (the Introduction says who and when). The work went to a group of the Internet Engineering Task Force (IETF) called Source Packet Routing in Networking (SPRING). Its charter set two limits that shaped everything after: no per-path state on the routers in transit, and no change to existing data planes that would make them incompatible with what was already deployed ([charter](https://datatracker.ietf.org/doc/charter-ietf-spring/01/)).

In May 2016 the IETF published RFC 7855, the working group's problem statement and requirements. The document notes that source-based routing mechanisms had been specified for network protocols before without seeing wide adoption, other than in MPLS traffic engineering. By "source" it means the point where the explicit route is imposed, which may be an operator's ingress router rather than the sender.

Its requirements read like a list of the costs above. Traffic engineering should work without a signaling component. The routers in the middle should hold no forwarding or control-plane state for a path. Provider edges should reach each other without adding any other signaling protocol. And no flag day: operators had to be able to introduce it step by step in a running network ([RFC 7855 §1](https://www.rfc-editor.org/rfc/rfc7855.html#section-1)).

The same document is careful about its aim. Segment routing was meant to complement the existing traffic engineering tools, for the cases where taking signaling and path state out of the core is a requirement. It wasn't written as an order to switch RSVP-TE off.

The segment routing architecture, RFC 8402 (July 2018), is the answer, and the rest of this lesson unpacks it: **the ingress writes the path into the packet as a list of segments, per-flow state lives only at the ingress, and the IGP that already runs hands out the labels.**

```show
title: "Three protocols and state in the middle, or one protocol and a list in the packet"
text: Step through a traffic-engineered path built the LDP and RSVP-TE way, then the way RFC 8402 settled on.
simplifies: "One engineered path; the segment list [16004, 16005] is an example: r4 and r5's labels from a block starting at 16000. Hellos, refreshes and the IS-IS flooding are not shown."
stage:
  nodes:
    r1: {at: [60, 130], label: "r1 (ingress)"}
    r2: {at: [300, 40], label: "r2"}
    r3: {at: [540, 40], label: "r3"}
    r4: {at: [300, 230], label: "r4"}
    r5: {at: [620, 160], label: "r5 (egress)"}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r5]
tables:
  "state for this one path":
    columns: [router, holds]
    rows: []
simulate:
  - caption: "Before: every core router runs the IGP, LDP for ordinary labels, and RSVP-TE for engineered tunnels. Three protocols, each with its own sessions."
    ports: {r4:r5: {text: "IGP + LDP + RSVP-TE", tone: warn}, r2:r3: {text: "IGP + LDP + RSVP-TE", tone: warn}}
  - caption: "r1 signals a tunnel through r4. r4 and r5 must store and keep refreshing state for it, and for every other tunnel that crosses them."
    send: [{path: [r1, r4, r5], label: "RSVP-TE Path", color: "#e8590c"}]
    tables: {"state for this one path": {set: [[r1, "tunnel"], [r4, "tunnel state"], [r5, "tunnel state"]]}}
  - caption: "RFC 7855's requirement, 2016: no signaling and no path state in the middle of the network."
    tables: {"state for this one path": {set: [[r1, "the segment list"], [r4, "nothing"], [r5, "nothing"]]}}
  - caption: "RFC 8402, 2018: the IGP floods the labels, and r1 pushes the path as a list of segments. r4 just acts on the top label. In the end only the ingress knows the path."
    send: [{path: [r1, r4, r5], label: "[16004][16005]", color: "#2b8a3e"}]
    ports: {r4:r5: {text: "IGP only", tone: ok}, r2:r3: {text: "IGP only", tone: ok}}
```

### What you pay instead

Segment routing doesn't make the cost vanish. It moves it, from the routers in the middle to the packet and to the ingress:

- **The packet grows.** A path with many forced turns needs many labels. The requirements document warned that a long, strict path works only if the ingress router can push that many ([RFC 7855 §3.3](https://www.rfc-editor.org/rfc/rfc7855.html#section-3.3)). It expected most engineered paths to need only a few hops spelled out.
- **Someone else must count bandwidth.** With no state in the middle, no core router knows how much traffic was promised to a path. When promises matter, the requirements document hands the job to capacity planning, which adds up the expected traffic on every link in advance ([RFC 7855 §3.3.1.2](https://www.rfc-editor.org/rfc/rfc7855.html#section-3.3.1.2)).
- **The edge must be guarded.** Whoever writes the labels chooses the route. So the architecture requires routers at the border to filter labeled packets from outside ([RFC 8402 §8.1](https://www.rfc-editor.org/rfc/rfc8402.html#section-8.1)).

## A segment: one instruction

Segment routing's answer is to let the source router write the route into the packet as a short
list of instructions. Each instruction is a **segment**, and each segment has a number, its
**Segment Identifier (SID)**. Typical instructions:

- "go to r5, by the shortest path";
- "go out of this particular link to r4".

The packet carries the list. Each router does what the top instruction says, removes it when it's
done, and moves on to the next. Routers in the middle keep no state about the path: it's all in the
packet.

It's like handing a taxi driver a list: "first the station, then the bridge, then the hotel". The
driver needs no plan of the whole route, only the next stop.

This module uses segment routing over MPLS (SR-MPLS). Here a SID is a 20-bit MPLS label, and the
list is a **label stack**. Each label sits in a 4-byte shim header with four fields:

| Field | Size | What it does |
|---|---|---|
| Label | 20 bits | the SID itself |
| Traffic Class | 3 bits | priority, for queueing |
| Bottom of Stack (`S`) | 1 bit | set on the last label in the stack |
| Time to Live (TTL) | 8 bits | hop counter, as in IP |

Core routers switch packets on the top label alone. So they need no Border Gateway Protocol (BGP)
customer routes. That design is called a **BGP-free core**. The next module carries the same idea
in IPv6 addresses instead.

Here is the taxi list in action: r1 writes two instructions into the packet, and each router acts only on the top one.

```show
title: A packet carries its own route
text: Step through a two-segment list, "go to r3, then go to r5", being read one instruction at a time.
simplifies: The segments are written as words, not labels, and each one is removed by the router it names. The labs show the real labels and penultimate hop popping.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [180, 140], label: source router}
    r2: [360, 40]
    r3: [560, 40]
    r4: [460, 240]
    r5: [720, 140]
  links: [h1-r1, r1-r2, r1-r4, r2-r3, r3-r5, r4-r5]
tables:
  "Segment list in the packet":
    columns: [position, instruction]
    rows: []
simulate:
  - caption: h1's packet arrives at r1. r1 decides the route and writes it into the packet as a list of two segments.
    send: [{from: h1, to: r1, label: IP packet, color: "#e8590c"}]
    tables: {"Segment list in the packet": {set: [[top, "go to r3, shortest path"], [next, "go to r5, shortest path"]]}}
  - caption: r2 reads only the top instruction, "go to r3", and forwards the packet toward r3. r2 keeps no state about this path.
    send: [{path: [r1, r2, r3], label: "[r3, r5] + IP", color: "#e8590c"}]
  - caption: At r3 the top instruction is done, so it is removed and the next one, "go to r5", becomes the top.
    tables: {"Segment list in the packet": {del: [top], set: [[next, "go to r5 (now the top)"]]}}
  - caption: r3 forwards toward r5. At r5 the list is empty, and r5 delivers the plain IP packet.
    send: [{path: [r3, r5], label: "[r5] + IP", color: "#e8590c"}]
    tables: {"Segment list in the packet": {del: [next]}}
```

```quiz
question: "r1 sends a packet carrying the list \"go to r3, then go to r5\". What does r2, in the middle, need to know about this path?"
choices:
  - text: "Only the top instruction, go to r3; it keeps no state about the path"
    correct: true
    why: "All the path state is in the packet. r2 acts on the top segment and forgets the packet; that is why segment routing scales."
  - text: "The whole list, so it can check the route is valid"
    why: "A router forwards on the top segment alone; checking the list is the source router's job."
  - text: "A tunnel entry for r1's path, set up in advance"
    why: "That is how RSVP-TE works, with state on every router of every tunnel. Segment routing keeps no per-path state in the middle."
```

## Who hands out the SIDs?

The IGP does. In this module the IGP is Intermediate System to Intermediate System (IS-IS).
Segment routing adds a few fields to the link-state information IS-IS already floods. Every router learns every other router's
SIDs from the same database it uses to compute routes, so labels and routes can't get out of step.
There's no LDP, and no separate label session to break.

Why not give the job to a better label protocol? Because flooding fits the problem. LDP, RSVP-TE and
BGP all talk over sessions between two routers. To learn a label from a router that isn't your
neighbor, you'd need one more session. But a source router that writes a whole path into a packet
needs labels from routers all over the network. An IGP already delivers every router's
information to every other router, which was the argument of an April 2013 draft from Juniper and
its co-authors
([draft-gredler-isis-label-advertisement-00](https://www.ietf.org/archive/id/draft-gredler-isis-label-advertisement-00.txt)).

The idea wasn't foreign to MPLS either. The MPLS architecture of 2001 had already said that where a
widely deployed routing protocol distributes the routes, it can be argued that labels are best
carried along with them
([RFC 3031 §3.29.1](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.29.1)). It named BGP as the example. Segment routing applies
the same thought to the IGP.

The cost is that the IGP now matters even more. A mistake in what one router floods, or a forged
update, now reaches the label tables of the whole network as well as the routes. That's one more reason to
authenticate IS-IS, which its segment routing extension points to
([RFC 8667 §5](https://www.rfc-editor.org/rfc/rfc8667.html#section-5)).

```mermaid
flowchart TD
  ISIS["IS-IS link-state database:<br/>routes and SIDs together"] --> R1["r1: same SIDs"]
  ISIS --> R2["r2: same SIDs"]
  ISIS --> R3["r3: same SIDs"]
```

Watch the SIDs travel. When r5 turns segment routing on, its SID rides in the IS-IS packet it already floods, and every router learns it from its own copy of the database.

```show
title: r5's SID floods with its IS-IS LSP
text: Step through r5's Link State Protocol Data Unit (PDU), the LSP, now carrying its prefix SID, reaching every router.
simplifies: One LSP, slowed down. Acknowledgments (Partial Sequence Number PDUs, PSNPs) and the SPF run are not shown.
stage:
  nodes:
    r1: [60, 140]
    r2: [260, 40]
    r3: [460, 40]
    r4: [360, 240]
    r5: [660, 140]
  links: [r1-r2, r1-r4, r2-r3, r3-r5, r4-r5]
tables:
  "Who knows r5's SID":
    columns: [router, "r5 loopback 10.255.0.5", "SID index"]
    rows:
      - [r1, route, "-"]
      - [r2, route, "-"]
      - [r3, route, "-"]
      - [r4, route, "-"]
      - [r5, own loopback, "5 (configured)"]
simulate:
  - caption: r5 is given prefix SID index 5 for its loopback. It builds a new LSP with a higher sequence number, carrying the SID next to the prefix, and floods it on both links.
    send:
      - {from: r5, to: r3, label: "LSP r5: 10.255.0.5 idx 5", color: "#1c7ed6"}
      - {from: r5, to: r4, label: "LSP r5: 10.255.0.5 idx 5", color: "#1c7ed6"}
    tables: {"Who knows r5's SID": {set: [[r3, route, "5"], [r4, route, "5"]]}}
  - caption: r3 and r4 install the newer LSP and flood it on every other link. Each router now has the route and the SID in the same database entry.
    send:
      - {from: r3, to: r2, label: "LSP r5", color: "#1c7ed6"}
      - {from: r4, to: r1, label: "LSP r5", color: "#1c7ed6"}
    tables: {"Who knows r5's SID": {set: [[r2, route, "5"], [r1, route, "5"]]}}
  - caption: Every router learned r5's route and r5's SID in the same update. There is no second protocol that can lag behind.
```

```quiz
question: "Why can't routes and labels get out of step in segment routing, as they could with LDP?"
choices:
  - text: "The SID travels inside the same IS-IS LSP as the prefix, so a router learns both in one update"
    correct: true
    why: "One database holds both. When a router computes a path from its link-state database, the SID for it is already there."
  - text: "Segment routing runs LDP faster"
    why: "Segment routing removes LDP altogether; nothing runs faster, there is simply no second protocol."
  - text: "Labels never change in segment routing"
    why: "SIDs can change, for example if an operator re-indexes a prefix; they still arrive in the same update as the route."
```

## Prefix SIDs and the SRGB

A **prefix SID** means "go to this prefix by the shortest path". The one for a router's own
loopback is its **node SID**. It's **global**: every router in the domain understands it and
forwards towards that router.

A global instruction needs a label that means the same thing everywhere. So each router sets aside
a block of labels, the **Segment Routing Global Block (SRGB)**, for example `16000–23999`. A prefix
SID is advertised as an **index** into that block, and the label is simply base plus index.

| Router | Loopback | Index | Label (SRGB 16000–23999) |
|---|---|---|---|
| r1 | 10.255.0.1/32 | 1 | 16001 |
| r5 | 10.255.0.5/32 | 5 | 16005 |

Why an index and not simply the label? The first draft did use the label itself, and asked every
router to set aside the very same block, such as 64 to 5000
([March 2013 draft §1](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt)).
By October 2013 a follow-up draft from the same lead authors had moved to an index. It says an
indexed global segment fits the MPLS architecture, because the real label can then come from each
router's own local allocation, as with other MPLS signaling protocols
([draft-filsfils-spring-segment-routing-mpls-00 §2](https://www.ietf.org/archive/id/draft-filsfils-spring-segment-routing-mpls-00.txt)).

So think of the index as a seat number and the SRGB as the row where a router's seats begin. The
seat number is the same for everyone; where the row starts is each router's own business.

LDP's labels change at every hop. Label 16005 stays 16005 all the way to r5, as long as every
router uses the same SRGB. The standard, Request for Comments (RFC) 8402, strongly recommends that.
A router with a different SRGB still works, because its neighbors compute its label from its own
base.

Two routers claiming the same index are a real problem: the label becomes ambiguous. RFC 8660
§2.5.1 has every router install the label for only one of them, and §2.6 says the loser gets no
outgoing SR label. Routers running different tie-break rules can disagree on which one wins.

<details class="deeper"><summary>Going deeper: what happens when one router's SRGB differs</summary>

The plain rule: a router always programs the **outgoing** label from its *next hop's* SRGB, and
the **incoming** label from its *own* SRGB (RFC 8660 §2.4 and §2.10). Each router advertises its own base
and range in IS-IS, so every neighbor can do that sum.

Worked example. r1, r2 and r5 use 16000–23999, but r3 was configured with 20000–27999. r5's index
is 5:

| Router | Incoming label for r5 | Next hop | Outgoing label |
|---|---|---|---|
| r1 | (pushes) | r2 | 16000 + 5 = 16005 |
| r2 | 16005 (own base) | r3 | 20000 + 5 = **20005** |
| r3 | 20005 (own base) | r5 | popped (penultimate hop popping) |

Forwarding still works; only the number on the r2–r3 hop changes. The cost is operational: a
capture on one link no longer tells you the destination at a glance, and every tool that maps
labels back to routers has to know each router's base. That is why operators use one SRGB
everywhere, and why RFC 8402 (§2, under SRGB) "strongly recommends" identical SRGBs.

</details>

Follow label 16005 across the network. With the same SRGB everywhere, the label does not change from hop to hop.

```show
title: Label 16005 means "go to r5" on every router
text: Step through a packet for r5 crossing the core with one global label.
simplifies: Every router uses SRGB 16000–23999. Only the top label and the routers' choices are shown.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: [180, 140]
    r2: [360, 40]
    r3: [560, 40]
    r4: [460, 240]
    r5: [720, 140]
    h2: {at: [880, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r4, r2-r3, r3-r5, r4-r5, r5-h2]
tables:
  "Top label at each hop":
    columns: [router, ingress label, action]
    rows: []
simulate:
  - caption: r1 wants r5. r5's index is 5 and the SRGB base is 16000, so r1 pushes 16000 + 5 = 16005 and sends it on its shortest path, via r2.
    send: [{path: [h1, r1, r2], label: "16005 + IP", color: "#e8590c"}]
    tables: {"Top label at each hop": {set: [[r1, "(IP)", "push 16005"]]}}
  - caption: r2 computes the same index into the same SRGB, so 16005 means r5 there too. It swaps 16005 for 16005 and forwards toward r3.
    send: [{path: [r2, r3], label: "16005 + IP", color: "#e8590c"}]
    tables: {"Top label at each hop": {set: [[r2, "16005", "swap 16005"]]}}
  - caption: r3 is the hop before r5, so it pops the label (penultimate hop popping) and forwards a plain IP packet.
    send: [{path: [r3, r5], label: IP, color: "#e8590c"}]
    tables: {"Top label at each hop": {set: [[r3, "16005", pop]]}}
  - caption: r5 does one IP lookup and delivers the packet to h2.
    send: [{path: [r5, h2], label: IP, color: "#e8590c"}]
    tables: {"Top label at each hop": {set: [[r5, "(IP)", deliver]]}}
```

```quiz
question: "Every router uses SRGB 16000–23999. r4's loopback has index 4. Which label does r5 push to reach r4, and which label arrives at r4's neighbor on the way?"
choices:
  - text: "16004 both times"
    correct: true
    why: "Base 16000 plus index 4 is 16004 on every router with the same SRGB, so the label stays 16004 hop by hop (until the penultimate hop pops it)."
  - text: "16004 at r5, then a different label chosen by each neighbor"
    why: "That is how LDP works, with a label picked per hop. A prefix SID's label only changes if the routers' SRGBs differ."
  - text: "4, because the index is the label"
    why: "The index is an offset into the SRGB, not a label; labels 0 to 15 are reserved anyway."
```

```quiz
question: "Two routers are both configured with prefix SID index 5. What goes wrong?"
choices:
  - text: "The label becomes ambiguous: at most one router keeps it, so traffic meant for the other is lost or misdelivered"
    correct: true
    why: "A global SID must mean one thing everywhere. A conflict makes the label ambiguous: by RFC 8660 §2.5.1 at most one of the two keeps its label, and routers with different tie-break rules can disagree."
  - text: "Nothing: the closer router wins and the other is reached by IP"
    why: "No tie-break keeps both working: RFC 8660 §2.5.1 gives the label to one claimant only, and the loser's SID-labeled traffic has no label to ride."
  - text: "IS-IS refuses to form adjacencies"
    why: "Adjacencies form normally; SID conflicts are a label problem, not a neighbor problem."
```

## Adjacency SIDs: this exact link

An **adjacency SID** means "send it out of this particular link". It's **local**: only the router
that owns the link understands it. Routers pick these labels themselves, outside the SRGB, from a
local block, the **Segment Routing Local Block (SRLB)**, or from their dynamic labels.

| | Prefix (node) SID | Adjacency SID |
|---|---|---|
| Means | "go to r5, shortest path" | "out of r5's link to r4" |
| Scope | global, every router | local, one router |
| Label | SRGB base + index, e.g. 16005 | the router's own pick, e.g. 15001 |

A prefix SID leaves the choice of links to the shortest path, and shares traffic over equal paths. An
adjacency SID overrides it. That's why both exist: with node SIDs alone, a link that no shortest path
uses could never be chosen. The architecture calls the adjacency SID the key to showing that *any*
path can be written as a list of segments ([RFC 8402 §3.4](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.4)).

Why keep it local? A global adjacency SID is allowed, and it makes the list shorter, because the
packet needn't be brought to the link's owner first. But then every router in the area needs a table
entry for that link. Local is the recommended default, so each router carries entries only for its
own links.

Put them together and you can say anything. The stack `16005, 15001, 16003` reads: shortest path to
r5, then over r5's link to r4, then shortest path to r3.

```mermaid
flowchart TD
  A["r1 pushes 16005 · 15001 · 16003"] --> B["to r5 by the shortest path<br/>(16005 popped)"]
  B --> C["r5 sends it over its link to r4<br/>(15001 popped)"]
  C --> D["shortest path to r3<br/>(16003, popped before r3)"]
```

Here is the stack `16005, 15001, 16003` played out. Watch each router read only the top label, and the local label 15001 being used only at r5.

```show
title: Mixing node and adjacency SIDs
text: Step through the stack 16005 · 15001 · 16003 from r1.
simplifies: Every link has the same metric, so r4's shortest path to r3 runs through r5. Adjacency SID 15001 is r5's own pick for its link facing r4.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: [180, 140]
    r2: [360, 40]
    r3: [560, 40]
    r4: [460, 240]
    r5: [720, 140]
  links: [h1-r1, r1-r2, r1-r4, r2-r3, r3-r5, r4-r5]
tables:
  "Label stack (top first)":
    columns: [position, label, meaning]
    rows: []
simulate:
  - caption: r1 pushes three labels. The top one, 16005, is global; 15001 below it only makes sense to r5.
    send: [{from: h1, to: r1, label: IP, color: "#e8590c"}]
    tables: {"Label stack (top first)": {set: [[1, "16005", "go to r5"], [2, "15001", "r5: out the r4 link"], [3, "16003", "go to r3"]]}}
  - caption: r2 and r3 act on 16005 only. r3 is the hop before r5, so it pops 16005 and 15001 becomes the top.
    send: [{path: [r1, r2, r3, r5], label: "16005·15001·16003", color: "#e8590c"}]
    tables: {"Label stack (top first)": {del: [1]}}
  - caption: r5 owns 15001, its adjacency SID for the link facing r4. It pops it and sends the packet out that exact link, whatever the shortest path says.
    send: [{path: [r5, r4], label: "15001·16003", color: "#e8590c"}]
    tables: {"Label stack (top first)": {del: [2]}}
  - caption: r4 sees 16003, shortest path to r3. With equal metrics that runs back through r5, which is the hop before r3 and pops the last label.
    send: [{path: [r4, r5, r3], label: "16003 + IP", color: "#e8590c"}]
    tables: {"Label stack (top first)": {del: [3]}}
```

```quiz
question: "In the stack 16005 · 15001 · 16003, why must 16005 sit above 15001?"
choices:
  - text: "15001 is r5's local adjacency SID; only r5 can read it, so the packet must reach r5 first"
    correct: true
    why: "Adjacency SIDs are local. Any other router would either not know 15001 or have its own, different meaning for it."
  - text: "Labels must be in ascending order"
    why: "The order of a stack is the order of the instructions, not of the numbers."
  - text: "15001 is outside the SRGB, so it must be at the bottom"
    why: "15001 is not at the bottom (16003 is). Its position depends on which router must read it, not on which block it comes from."
```

```quiz
question: "Both r1 and r2 pick 15000 as an adjacency SID. Is that a conflict?"
choices:
  - text: "No: an adjacency SID only means something on the router that allocated it"
    correct: true
    why: "On r1, 15000 names one of r1's links; on r2 it names one of r2's. No other router ever acts on them."
  - text: "Yes, like a duplicate prefix SID index"
    why: "Prefix SIDs are global and must be unique; adjacency SIDs are local, so the same number on two routers is normal."
  - text: "Yes, unless the two routers are not neighbors"
    why: "Even neighbors can reuse the same local label; each router only reads its own adjacency SIDs."
```

## Popping at the end

As with LDP, the router before the destination normally pops the last label. This is Penultimate
Hop Popping (PHP). The destination then does a single IP lookup.

The trick is as old as MPLS. By the time a packet reaches the router before the last, the label has
done its work: the next hop is known. If it stayed on, the last router would have to look up the
label, find out that it is the end, and then look up what's underneath. Two lookups instead of one
made fast forwarding harder to build, which is the reason the 2001 architecture gives
([RFC 3031 §3.16](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.16)). The lesson's own addition: the price is that everything written in
the label goes with it, including the priority bits (RFC 8667 §2.1.1.3 says the Traffic Class bits aren't preserved to the last hop).

That's the default, and two flags on the prefix SID change it:

- **no-PHP** turns popping off, so the destination pops the label itself;
- **explicit null** keeps a label on the last hop, only for its priority bits.

The labs show the flags in IS-IS and their effect on the wire.

Compare the three endings for a packet whose last label is r5's 16005, arriving at r3, the hop before r5.

```show
title: Who removes the last label?
text: Step through penultimate hop popping, then the two flags that change it.
simplifies: The same packet is sent three times with different flags on r5's prefix SID. Only the last hop is shown.
stage:
  nodes:
    r2: [60, 120]
    r3: [300, 120]
    r5: [540, 120]
    h2: {at: [760, 120], kind: host}
  links: [r2-r3, r3-r5, r5-h2]
tables:
  "r5's prefix SID flags":
    columns: [flag, "set?"]
    rows:
      - [no-PHP, "no"]
      - [explicit null, "no"]
simulate:
  - caption: Default. r3 is the penultimate hop, so it pops 16005. r5 receives plain IP and does one lookup.
    send: [{path: [r2, r3, r5, h2], label: "16005 → IP", color: "#e8590c"}]
  - caption: With no-PHP set, r3 keeps the label, swapping 16005 for 16005. r5 pops it itself, then looks up the IP header.
    tables: {"r5's prefix SID flags": {set: [[no-PHP, "yes"]]}}
    send: [{path: [r2, r3, r5], label: "16005", color: "#e8590c"}]
  - caption: With explicit null as well, r3 swaps 16005 for label 0, the IPv4 explicit null. r5 still gets a label carrying the Traffic Class bits for its queueing decision, then pops it.
    tables: {"r5's prefix SID flags": {set: [[explicit null, "yes"]]}}
    send: [{path: [r2, r3, r5], label: "label 0 + IP", color: "#e8590c"}]
```

```quiz
question: "Why might an operator ask for explicit null instead of the default penultimate hop popping?"
choices:
  - text: "To keep the Traffic Class bits in a label on the last hop, so r5 can queue the packet by its MPLS priority"
    correct: true
    why: "With PHP the label, and its Traffic Class bits, are gone before r5. Explicit null keeps a label that means only 'pop me' but still carries the priority."
  - text: "To make r3 do less work"
    why: "r3 does the same work either way, a swap or a pop. The point is what r5 receives."
  - text: "Because PHP breaks forwarding when SRGBs differ"
    why: "PHP works with any SRGB; the penultimate router knows the last hop from its own label forwarding table (Label Forwarding Information Base, LFIB)."
```

## Fast reroute: the problem

When a link fails, the routers at both ends notice, flood the news, and every router recomputes.
Traffic that would have crossed the failed link is lost until that is done. In 2010 the IETF put the
traditional gap at several seconds or more, and under a second in carefully tuned networks
([RFC 5714 §1](https://www.rfc-editor.org/rfc/rfc5714.html#section-1)). The same RFC says newer services can be sensitive to losses orders of magnitude shorter than that.

The fix is to have a backup ready before anything fails. The router next to the link, the **Point
of Local Repair (PLR)**, precomputes where to send traffic if its link goes. It switches as soon as it sees the failure,
while the rest of the network catches up.

Fast detection matters too. A backup is no use until the PLR knows the link is dead.
**Bidirectional Forwarding Detection (BFD)** is a tiny "are you there?" exchange between neighbors
(RFC 5880). Here is how it works:

- Each end sends a small control packet, whose mandatory section is 24 bytes (RFC 5880 §4.1), in User Datagram Protocol (UDP)
  to port 3784 (RFC 5881 §4).
- Both ends configure an interval and agree on it. FRRouting (FRR), the routing software in these
  labs, defaults to 300 ms.
- If a set number of packets in a row go missing, the neighbor is declared down. That number is
  the **detect multiplier**; FRR's default is 3.

With a 50 ms interval and a multiplier of 3, a dead link is noticed in about 150 ms. Without BFD, for a failure the interface doesn't report,
IS-IS in FRR waits for its hold time: 3-second Hellos × 10, so 30 seconds by default (FRR's
`isisd/isis_constants.h`).

Watch the difference a ready-made backup makes. r1 is the Point of Local Repair for its link to r2.

```show
title: The PLR switches before the network reconverges
text: Step through a failure on r1–r2 with a backup already installed on r1.
simplifies: Timings are slowed down. BFD Hellos are shown once; the flood and SPF run across the whole network are summed up in one step.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [180, 140], label: PLR}
    r2: [360, 40]
    r3: [560, 40]
    r4: [460, 240]
    r5: [720, 140]
  links: [h1-r1, r1-r2, r1-r4, r2-r3, r3-r5, r4-r5]
start:
  ports:
    r1:r2: {text: primary, tone: ok}
    r1:r4: {text: backup ready, tone: info}
tables:
  "r1: path to r5":
    columns: [entry, next hop]
    rows:
      - [primary, r2]
      - [backup (precomputed), r4]
simulate:
  - caption: Traffic for r5 leaves r1 on its primary link. BFD runs on the link, exchanging small control packets every 50 ms in this example.
    send:
      - {path: [r1, r2, r3, r5], label: "16005 + IP", color: "#e8590c"}
      - {from: r1, to: r2, label: BFD, color: "#1c7ed6"}
  - caption: The r1–r2 link fails. BFD on r1 misses three control packets in a row (the detect multiplier) and declares the neighbor down, in about 150 ms at 50 ms intervals.
    links: {r1:r2: down}
    ports: {r1:r2: {text: BFD down, tone: bad}}
  - caption: r1 does not wait for anyone. It switches traffic onto the backup it installed earlier, out its link facing r4.
    ports: {r1:r4: {text: "backup · in use", tone: ok}}
    send: [{path: [h1, r1, r4, r5], label: "16005 + IP", color: "#e8590c"}]
  - caption: Meanwhile IS-IS floods the failure and every router recomputes. When that finishes, the new best path is in place and the backup is no longer needed.
    tables: {"r1: path to r5": {set: [[primary, r4], [backup (precomputed), "recomputed"]]}}
```

```quiz
question: "Why does fast reroute recover traffic before the network has reconverged?"
choices:
  - text: "The PLR installed the backup path before the failure, so it only has to switch, not compute or wait for floods"
    correct: true
    why: "Precomputation is the trick: the only wait is for detecting the failure and switching to the backup. Reconvergence also needs flooding and SPF on every router."
  - text: "Every router recomputes faster when fast reroute is on"
    why: "Reconvergence takes as long as before; fast reroute protects traffic while it happens."
  - text: "BFD reroutes the traffic"
    why: "BFD only detects the failure quickly. Moving the traffic is the PLR's precomputed backup."
```

## LFA, P-space and Q-space

The simplest backup is a **Loop-Free Alternate (LFA)**: a neighbor whose own shortest path to the
destination doesn't come back through the failed link. Hand it the packet and it gets there.

In many topologies, rings in particular, no neighbor qualifies: each would send the packet back to
the PLR, a loop. Two sets of routers help reason about this:

- **P-space**: routers the PLR can reach by its normal shortest paths without using the failed link;
- **Q-space**: routers that reach the destination without using it.

A router in both, the **P-space and Q-space intersection (PQ)** node, is a perfect tunnel end: get the
packet there and it carries on safely. But sometimes P-space and Q-space don't meet at all.

This ring is the classic case with no LFA. r1 protects its link to r2 for traffic toward r3. The r4–r5 link is expensive (metric 100); the fast reroute lesson uses the same ring.

```show
title: No loop-free neighbor in a ring
text: Step through r1's check of its only other neighbor, then P-space and Q-space.
simplifies: A six-router ring with metric 10 on every link except r4–r5 (100). The computation is shown as steps; a real router does it in its SPF.
stage:
  nodes:
    r1: {at: [60, 130], label: PLR}
    r2: [230, 30]
    r3: {at: [450, 30], label: destination}
    r4: [620, 130]
    r5: [450, 230]
    r6: [230, 230]
  links:
    - {r1-r2: "10"}
    - {r2-r3: "10"}
    - {r3-r4: "10"}
    - {r4-r5: "100"}
    - {r5-r6: "10"}
    - {r6-r1: "10"}
tables:
  "Sets for link r1–r2, destination r3":
    columns: [set, routers]
    rows: []
simulate:
  - caption: r1 reaches r3 via r2 at cost 20. If r1–r2 fails, could r1 just hand packets to r6? r6's own shortest path to r3 costs 30 via r1, against 120 the other way round.
    ports: {r1:r2: {text: protected link, tone: warn}}
  - caption: So r6 would send the packet straight back to r1, a loop. r6 is not a Loop-Free Alternate, and r1 has no other neighbor.
    send: [{from: r1, to: r6, label: "for r3", color: "#e8590c", drop: "r6 sends it back"}]
  - caption: P-space is where r1 reaches without the r1–r2 link on its shortest paths. r6 costs 10 and r5 costs 20 that way. r4 does not count; r1 reaches it via r2, r3 at cost 30.
    tables: {"Sets for link r1–r2, destination r3": {set: [[P-space, "r6, r5"]]}}
  - caption: Q-space is where traffic reaches r3 without the r1–r2 link. r3 itself and r2 do, and so does r4, at cost 10. r5 does not; its shortest path to r3 (cost 40) runs back across r1–r2, against 110 via r4.
    tables: {"Sets for link r1–r2, destination r3": {set: [[Q-space, "r2, r3, r4"], [PQ nodes, none]]}}
```

```quiz
question: "In the ring, why is r6 not a Loop-Free Alternate for r1's traffic toward r3?"
choices:
  - text: "r6's shortest path to r3 runs back through r1, so the packet would loop"
    correct: true
    why: "An LFA neighbor must reach the destination without coming back through the PLR. r6's cost via r1 (30) beats the long way (120)."
  - text: "r6 is not directly connected to r3"
    why: "An LFA does not need to be next to the destination; it only needs a shortest path that avoids the failed link."
  - text: "r6 is in Q-space"
    why: "r6 is in P-space, not Q-space, and being in Q-space would make it a good repair point, not a bad one."
```

```quiz
question: "P-space is {r6, r5} and Q-space is {r2, r3, r4}. What does that tell you?"
choices:
  - text: "No single router is in both, so a plain tunnel to one PQ node cannot repair this failure"
    correct: true
    why: "With no PQ node, the repair needs an extra hop: reach the edge of P-space, then cross into Q-space. TI-LFA does that with segments."
  - text: "The failure cannot be repaired at all"
    why: "TI-LFA repairs it, by writing the crossing from r5 into r4 into the packet."
  - text: "r4 is the LFA"
    why: "r4 is not r1's neighbor, so it can't be an LFA; it is the first router in Q-space."
```

## TI-LFA: write the detour into the packet

**Topology-Independent Loop-Free Alternate (TI-LFA)** closes the gap with segments. The PLR
computes the path traffic will take *after* the network reconverges, and pushes the SIDs that force
packets onto it now: a node SID to the last router in P-space, then an adjacency SID across to the
first router in Q-space if they aren't the same. That works in any topology that still has another path, hence the name.

Why that particular path? Operators who plan capacity for a failure often assume that traffic moves
to the paths the IGP will choose. A repair along the same path uses links that were sized for it,
and needs fewer local policies to steer the backup
([RFC 9855 Appendix A](https://www.rfc-editor.org/rfc/rfc9855.html#appendix-A)).

```mermaid
flowchart TD
  R1["r1 (PLR): link r1–r2 fails"] --> R6["r6"]
  R6 --> R5["r5: last router in P-space"]
  R5 -->|"adjacency SID"| R4["r4: first router in Q-space"]
  R4 --> R3["r3: destination"]
```

The labs also compare **link protection**, which avoids the failed link, with **node protection**,
which avoids the whole router at its far end in case that router is what died.

Now the repair itself, on the same ring: r1 writes the post-convergence path into the packet.

```show
title: TI-LFA repairs the ring with two segments
text: Step through r1's repair list after the r1–r2 link fails.
simplifies: Same ring and metrics as before. Penultimate hop popping is shown only where the packet changes; labels are written as names.
stage:
  nodes:
    r1: {at: [60, 130], label: PLR}
    r2: [230, 30]
    r3: {at: [450, 30], label: destination}
    r4: [620, 130]
    r5: [450, 230]
    r6: [230, 230]
  links:
    - {r1-r2: "10"}
    - {r2-r3: "10"}
    - {r3-r4: "10"}
    - {r4-r5: "100"}
    - {r5-r6: "10"}
    - {r6-r1: "10"}
start:
  ports:
    r1:r6: {text: repair ready, tone: info}
tables:
  "r1's repair stack (top first)":
    columns: [label, meaning]
    rows:
      - ["node SID r5", "last router in P-space"]
      - ["adj SID r5→r4", "cross into Q-space"]
      - ["node SID r3", "the destination"]
simulate:
  - caption: The r1–r2 link fails. r1 at once pushes its precomputed repair stack and sends the packet out its link facing r6.
    links: {r1:r2: down}
    ports: {r1:r2: {text: down, tone: muted}, r1:r6: {text: repair in use, tone: ok}}
    send: [{path: [r1, r6, r5], label: "r5 · adj r4 · r3", color: "#e8590c"}]
  - caption: r6 forwards on r5's node SID like any packet; it knows nothing about the failure. At r5 the node SID is done.
    tables: {"r1's repair stack (top first)": {del: ["node SID r5"]}}
  - caption: r5 pops its adjacency SID and sends the packet across the expensive r4 link, which its own shortest path would never use.
    send: [{path: [r5, r4], label: "adj r4 · r3", color: "#e8590c"}]
    tables: {"r1's repair stack (top first)": {del: ["adj SID r5→r4"]}}
  - caption: r4 is in Q-space, so its shortest path to r3 avoids the failed link. The packet arrives at r3. This is the same path the network will use once it reconverges.
    send: [{path: [r4, r3], label: "r3 + IP", color: "#e8590c"}]
    tables: {"r1's repair stack (top first)": {del: ["node SID r3"]}}
```

```quiz
question: "Why does TI-LFA push an adjacency SID for r5's link facing r4, not just r4's node SID?"
choices:
  - text: "r5's shortest path to r4 isn't that link, so a node SID could send the packet back toward r1 and the failed link"
    correct: true
    why: "The r4–r5 link costs 100, so r5's shortest path to r4 runs back around the ring through r1. The adjacency SID forces the exact crossing."
  - text: "Node SIDs can't be stacked"
    why: "Node SIDs stack fine; the repair list already has two of them."
  - text: "r4 has no node SID"
    why: "Every router here has a node SID; the problem is the path that a node SID would follow from r5."
```

```quiz
question: "Why is TI-LFA's repair path the post-convergence path?"
choices:
  - text: "So the repair uses the path the network is expected to settle on, which capacity planning often assumes already"
    correct: true
    why: "Links sized for this failure were sized for that path, so the repair fits the plan, and fewer local policies are needed to choose a backup (RFC 9855 Appendix A)."
  - text: "Because the PLR can't compute any other path"
    why: "The PLR could pick other repairs; using the post-convergence path is a deliberate design choice."
  - text: "Because the routers in the middle store the repair path"
    why: "Routers in the middle store nothing; the whole repair is in the packet's labels."
```

> **Link or node protection?** If r2 itself died, not only the link, a link-protecting repair that still passed through r2 would fail. Node protection computes the repair as if the whole router at the far end were gone.

```quiz
question: "A repair path avoids the r1–r2 link but still passes through r2. When does it fail?"
choices:
  - text: "When r2 itself fails, not just the link; only node protection avoids that"
    correct: true
    why: "Link protection only assumes the link died. If the router died, a repair through it goes nowhere; node protection plans around the whole router."
  - text: "Never, a repair always works"
    why: "A repair is only as good as its assumption; a link-protecting repair through a dead router drops traffic."
  - text: "Only if BFD is off"
    why: "BFD speeds up detection, but cannot make a path through a dead router work."
```

## Traffic engineering with SR policies

Sometimes the shortest path isn't the one you want: gold customers on the low-latency path, bulk
backups on the long, empty one. With segment routing, the ingress router, the **headend**, just
pushes a different segment list. Nothing is kept on the routers in the middle.

A path like this is an **SR policy**, named by three things:

- the **headend**: the router that pushes the list (r1);
- the **endpoint**: where the policy ends (r5's loopback, `10.255.0.5`);
- the **color**: a number that stands for an intent, such as 100 for "low latency".

A policy can have several **candidate paths**, each a segment list with a preference; the highest
valid one wins, and the next takes over if it breaks. A policy also gets a label of its own, a
**Binding Segment Identifier (BSID)**: another router can push that one label to say "use this
policy", without knowing its segments.

Here is a policy on the five-router network: the headend r1 sends some traffic the long way through r4, and nothing in the middle knows.

```show
title: An SR policy is just a different stack at the headend
text: Step through the shortest path, then a policy to r5 with color 100 that goes via r4.
simplifies: Labels are SRGB 16000 + index. The policy's segment list is configured by hand; candidate paths and the BSID are not shown.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [180, 140], label: headend}
    r2: [360, 40]
    r3: [560, 40]
    r4: [460, 240]
    r5: {at: [720, 140], label: endpoint}
  links: [h1-r1, r1-r2, r1-r4, r2-r3, r3-r5, r4-r5]
tables:
  "r1: policy (r5, color 100)":
    columns: [candidate path, preference, segment list, state]
    rows:
      - [via-r4, 100, "16004, 16005", "valid, active"]
simulate:
  - caption: Without the policy, r1 pushes r5's node SID 16005 and traffic follows the IGP shortest path, the north side through r2 and r3.
    send: [{path: [h1, r1, r2, r3, r5], label: "16005", color: "#e8590c"}]
  - caption: With the policy, r1 pushes two segments, 16004 then 16005. The packet heads to r4 first.
    send: [{path: [h1, r1, r4], label: "16004 · 16005", color: "#2b8a3e"}]
  - caption: At r4 the top segment is done; 16005 takes it on to r5. r4 has no policy configured and keeps no state about it.
    send: [{path: [r4, r5], label: "16005", color: "#2b8a3e"}]
```

```quiz
question: "An SR policy at r1 sends traffic via r4. What must be configured on r4?"
choices:
  - text: "Nothing beyond ordinary segment routing; the path is in the packet's segment list"
    correct: true
    why: "Only the headend knows about the policy. r4 just acts on the top label, as for any packet."
  - text: "A matching policy for r1's traffic"
    why: "That would be RSVP-TE's per-tunnel state; SR policies are only on the headend."
  - text: "A binding SID for the policy"
    why: "The BSID belongs to the headend's policy; r4 needs nothing."
```

```quiz
question: "A policy has two candidate paths, preference 200 (invalid: a SID in it can't be resolved) and preference 100 (valid). What does the headend use?"
choices:
  - text: "The preference-100 path: the highest valid candidate wins"
    correct: true
    why: "Preference only ranks valid paths. If the preferred path breaks, the next valid one takes over."
  - text: "The preference-200 path, because higher always wins"
    why: "An invalid candidate path can't be used whatever its preference."
  - text: "The plain shortest path, because one candidate failed"
    why: "The policy stays up while any candidate path is valid."
```

## Steering BGP routes with color

How does traffic get into a policy? Through BGP. The router that advertises a customer route can
tag it with a **color extended community**, say color 100. The
headend sees a route with next hop r5 and color 100, finds its policy to r5 with color 100, and
sends that route's traffic down the policy. Routes without a color take the normal shortest path.

```mermaid
flowchart TD
  B["BGP route 192.168.3.0/24<br/>next hop r5 · color 100"] --> Q{"policy for<br/>(r5, color 100)?"}
  Q -->|yes| P["push the policy's segment list"]
  Q -->|no| S["push r5's node SID:<br/>shortest path"]
```

So color is the contract between the two: the route says what it needs, the policy says how to get
there.

Watch color glue a route to a policy: r5 tags one route with color 100 and leaves the other plain.

```show
title: Color picks which routes use the policy
text: Step through two BGP routes with next hop r5, one colored, one not.
simplifies: The BGP session runs between r1 and r5 over the core; the UPDATE is drawn along its path. One policy (r5, color 100) is configured on r1.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: [260, 40]
    r3: [460, 40]
    r4: [360, 240]
    r5: [660, 140]
  links: [r1-r2, r1-r4, r2-r3, r3-r5, r4-r5]
tables:
  "r1: BGP routes":
    columns: [prefix, next hop, color, sent into]
    rows: []
simulate:
  - caption: r5 advertises 192.168.3.0/24 with color extended community 100, and 192.168.2.0/24 with no color.
    send: [{path: [r5, r3, r2, r1], label: "BGP UPDATE", color: "#1c7ed6"}]
    tables: {"r1: BGP routes": {set: [["192.168.3.0/24", r5, "100", "?"], ["192.168.2.0/24", r5, none, "?"]]}}
  - caption: r1 looks for a policy matching each route's next hop and color. (r5, 100) matches, so 192.168.3.0/24 goes into the policy via r4.
    tables: {"r1: BGP routes": {set: [["192.168.3.0/24", r5, "100", "policy via r4"]]}}
    send: [{path: [r1, r4, r5], label: "to 192.168.3.0/24", color: "#2b8a3e"}]
  - caption: 192.168.2.0/24 has no color, so r1 pushes r5's node SID and that traffic takes the shortest path.
    tables: {"r1: BGP routes": {set: [["192.168.2.0/24", r5, none, "16005, shortest"]]}}
    send: [{path: [r1, r2, r3, r5], label: "to 192.168.2.0/24", color: "#e8590c"}]
```

```quiz
question: "r1 has a policy for (r5, color 100). A route arrives with next hop r5 and color 200. Where does its traffic go?"
choices:
  - text: "On the ordinary shortest path, because no policy matches (r5, 200)"
    correct: true
    why: "Steering needs both the endpoint and the color to match. With no (r5, 200) policy, the route resolves normally."
  - text: "Into the color-100 policy, since the endpoint matches"
    why: "The color is part of the match; a different color is a different intent."
  - text: "Nowhere: the route is rejected"
    why: "The route is still valid and used; it just isn't steered into a policy."
```

## One shortest path isn't always enough

Every router computes the same shortest path for a prefix SID, by the IGP metric. The flex-algo labs add
**flexible algorithms**: extra sets of prefix SIDs, each computed with its own rule, such as
"minimize delay" or "avoid these links". It's a lighter way to get a second path for every
destination at once, without a policy for each.

Watch two algorithms side by side on the five-router network: algorithm 0 by the IGP metric, and algorithm 128 by delay, where the south side through r4 is faster.

```show
title: Two prefix SIDs, two trees, one destination
text: Step through traffic for r5 using its algorithm 0 SID and its algorithm 128 SID.
simplifies: The north path has the lower IGP metric, the south path the lower delay. Labels follow the flex-algo labs, index 5 and index 105.
stage:
  nodes:
    r1: [60, 140]
    r2: [260, 40]
    r3: [460, 40]
    r4: [360, 240]
    r5: [660, 140]
  links:
    - {r1-r2: low metric}
    - {r1-r4: low delay}
    - r2-r3
    - r3-r5
    - {r4-r5: low delay}
tables:
  "r5's prefix SIDs":
    columns: [algorithm, rule, label]
    rows:
      - ["0", "IGP metric", "16005"]
      - ["128", "minimize delay", "16105"]
simulate:
  - caption: A packet with label 16005 follows algorithm 0, the lowest IGP metric, along the north side.
    send: [{path: [r1, r2, r3, r5], label: "16005", color: "#e8590c"}]
  - caption: A packet with label 16105 follows algorithm 128. Every router computed that tree with the delay rule, so it takes the south side.
    send: [{path: [r1, r4, r5], label: "16105", color: "#2b8a3e"}]
  - caption: No policy is needed. The label alone says both where to go and which rule to use, for every destination at once.
```

```quiz
question: "How does r4 know that a packet with label 16105 must follow the low-delay tree?"
choices:
  - text: "16105 is r5's algorithm-128 prefix SID, and r4 computed the algorithm-128 tree itself"
    correct: true
    why: "Each algorithm has its own prefix SIDs. Every participating router computes each algorithm's tree, so the label tells it which tree to use."
  - text: "r1 sent r4 a policy for this traffic"
    why: "Flex-algo needs no per-path policy; it's all in the IGP and the label."
  - text: "The packet carries a delay field"
    why: "The packet carries only the label; the rule comes from the flexible algorithm definition flooded in IS-IS."
```

## Seen in a running lab

In `srmpls-segment-routing-prefix-node-sids`, all five routers run IS-IS with segment routing.
Each one advertises the same label blocks, and `r1` lists what it learned:

```text
r1# show isis segment-routing node
Area core:
 IS-IS L2 SR-Nodes:

 System ID       SRGB           SRLB           Algorithm  MSD
 --------------------------------------------------------------
 0000.0000.0001  16000 - 23999  15000 - 15999  SPF        0
 0000.0000.0002  16000 - 23999  15000 - 15999  SPF        0
 0000.0000.0003  16000 - 23999  15000 - 15999  SPF        0
 0000.0000.0004  16000 - 23999  15000 - 15999  SPF        0
 0000.0000.0005  16000 - 23999  15000 - 15999  SPF        0
```

One row per router (by IS-IS system ID): the same SRGB everywhere, so label `16000 + index` means the
same router on every hop. The SRLB column is the block for local labels such as adjacency SIDs.

The customer route `192.168.2.0/24` is learned by BGP with next hop `r5` (`10.255.0.5`). `r1`
resolves that next hop through IS-IS and picks up `r5`'s node SID on the way:

```text
r1# show ip route 192.168.2.0/24
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 200, metric 0, best
...
    10.255.0.5 (recursive), weight 1
  *   10.0.1.1, via eth1, label 16005, weight 1
```

`label 16005` is index 5 plus base 16000: `r1` pushes it on every packet for `h2`'s subnet, and
the core routers forward on that label alone, without a BGP route for `192.168.2.0/24`.

## Summary

- Segment routing removes LDP. The IGP floods the labels together with the routes, so the two can't get out of step.
- The ingress router writes the path into the packet as a list of segments. In SR-MPLS each segment is a 20-bit label, and the list is a label stack.
- Routers in the middle act on the top label and keep no state for the path. In return, packets grow, nobody in the core counts bandwidth, and the edge must filter labeled packets from outside.
- A prefix SID is global. Its label is the SRGB base plus an index, so index 5 on base 16000 gives 16005 on every router with that SRGB.
- An adjacency SID is local. It names one link of one router, so the packet must reach that router before the label can be used.
- By default the router before the destination pops the last label. The no-PHP and explicit-null flags change that.
- Fast reroute prepares a backup before a failure. TI-LFA writes the post-convergence path into the packet: a node SID to the last router in P-space, then an adjacency SID into Q-space if one is needed.
- An SR policy is named by headend, color and endpoint. A BGP route goes into it when the route's next hop and color match. A flexible algorithm gives every destination a second path without a policy for each.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Segment Identifier (SID) | The number of one instruction in the packet's list; in SR-MPLS, a label | A segment: one instruction |
| BGP-free core | Core routers that switch on labels and carry no customer routes | A segment: one instruction |
| Prefix SID | "Go to this prefix by the shortest path"; global | Prefix SIDs and the SRGB |
| Node SID | The prefix SID of a router's own loopback | Prefix SIDs and the SRGB |
| Segment Routing Global Block (SRGB) | The block of labels a router sets aside for global SIDs | Prefix SIDs and the SRGB |
| Adjacency SID | "Send it out of this particular link"; local to one router | Adjacency SIDs: this exact link |
| Penultimate Hop Popping (PHP) | The router before the destination pops the last label | Popping at the end |
| Point of Local Repair (PLR) | The router next to the failure, which switches to a prepared backup | Fast reroute: the problem |
| P-space and Q-space | The routers the PLR can reach without the failed link, and those that reach the destination without it | LFA, P-space and Q-space |
| Topology-Independent Loop-Free Alternate (TI-LFA) | A repair that writes the post-convergence path into the packet as SIDs | TI-LFA: write the detour into the packet |
| SR policy | A path pushed by a headend, named by headend, color and endpoint | Traffic engineering with SR policies |
| Flexible algorithm | An extra set of prefix SIDs, computed with a rule of its own | One shortest path isn't always enough |

## Check your understanding

1. The SRGB is `16000–23999` on every router, and r3's loopback has index 3. Which label does r1
   push to reach r3, and which label does r2 see?

   <details class="deeper"><summary>Answer</summary>

   16003, and r2 sees 16003 too: with the same SRGB everywhere, a prefix SID's label doesn't change
   from hop to hop.

   </details>

2. Why can't r1 put r5's adjacency SID for the link to r4 at the top of its stack?

   <details class="deeper"><summary>Answer</summary>

   An adjacency SID is local: only r5 knows what it means. r1 must first get the packet to r5, with
   r5's node SID, and then the adjacency SID is on top when r5 reads it.

   </details>

3. In a ring, link r1–r2 fails and no neighbor of r1 is a loop-free alternate. What does TI-LFA
   push, in general terms?

   <details class="deeper"><summary>Answer</summary>

   The SIDs of the post-convergence path: a node SID to the last router in P-space, an adjacency SID
   to the first router in Q-space if they differ, then the destination.

   </details>

4. A BGP route has next hop r5 and no color. Which path does its traffic take?

   <details class="deeper"><summary>Answer</summary>

   The ordinary shortest path, using r5's node SID. Only colored routes are steered into a policy.

   </details>

## Where you'll see this

- `srmpls-reading-sids-and-igp`: MPLS shim header, SRGB/SRLB arithmetic, IS-IS Type-Length-Value (TLV) encodings, PHP flags, and failure modes.
- `srmpls-segment-routing-srgb-adj-sids`: the SRGB in IS-IS and automatic adjacency SIDs.
- `srmpls-segment-routing-prefix-node-sids`: prefix and node SIDs, and the same label on every hop.
- `srmpls-segment-routing-php-flags`: PHP and explicit null, by flags on the SID.
- `srmpls-reading-fast-reroute`: LFA inequality, P-space and Q-space, TI-LFA repair stacks, node protection, and BFD.
- `srmpls-ti-lfa-ti-lfa-basics`: P-space, Q-space and the TI-LFA repair list.
- `srmpls-ti-lfa-node-protection`: link protection against node protection.
- `srmpls-ti-lfa-bfd-failover`: BFD and a live failover.
- `srmpls-reading-policies-and-flex-algo`: SR Policy architecture, candidate paths, BSIDs, BGP color steering, and Flex-Algo.
- `srmpls-traffic-engineering-sr-policies`: SR policies, segment lists and binding SIDs.
- `srmpls-traffic-engineering-candidate-paths`: candidate paths and preference.
- `srmpls-traffic-engineering-color-steering`: steering BGP routes by color.
- `srmpls-flex-algo-definitions`: Flex-Algo definitions, participation and per-algorithm prefix SIDs.
- `srmpls-flex-algo-constraints`: excluding a link from an algorithm with an affinity.
- `srmpls-flex-algo-low-latency`: steering one service onto the low-latency algorithm.
- `srmpls-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 5036 §2.6.2–§2.6.3, §3.10.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.2): LDP label retention and advertisement modes; UDP and TCP port 646
- [RFC 5036 §2.6.2.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.2.2): what liberal label retention buys and costs
- [RFC 3031 §3.16, §3.29.1](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.16): MPLS architecture, January 2001: why penultimate hop popping exists; the argument for carrying labels with the routes
- [RFC 3209 §1](https://www.rfc-editor.org/rfc/rfc3209.html#section-1): RSVP-TE: explicitly routed tunnels, with or without resource reservations
- [RFC 5439 §1.1, §2.3](https://www.rfc-editor.org/rfc/rfc5439.html#section-1.1): scaling of MPLS traffic engineering, February 2009: logical full mesh, soft state and refresh messages; [RFC 2961 §1](https://www.rfc-editor.org/rfc/rfc2961.html#section-1): reducing RSVP refresh overhead
- [draft-previdi-filsfils-isis-segment-routing-00](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt): "Segment Routing with IS-IS Routing Protocol", March 12, 2013: the authors (Introduction), the same label block on every router (§1), the LDP label count example (§2.1)
- [draft-gredler-isis-label-advertisement-00](https://www.ietf.org/archive/id/draft-gredler-isis-label-advertisement-00.txt): "Advertising MPLS labels in IS-IS", April 5, 2013: session-oriented label protocols against flooding (Introduction)
- [draft-filsfils-spring-segment-routing-mpls-00 §2](https://www.ietf.org/archive/id/draft-filsfils-spring-segment-routing-mpls-00.txt): October 2013: why an indexed global segment fits MPLS
- [SPRING working group history](https://datatracker.ietf.org/wg/spring/history/) and [charter 01](https://datatracker.ietf.org/doc/charter-ietf-spring/01/): approved October 25, 2013 (Introduction); no per-path state in transit, no incompatible data plane change
- [Filsfils, Nainar, Pignataro, Cardona and Francois, "The Segment Routing Architecture"](https://dspace.networks.imdea.org/bitstream/20.500.12761/205/1/the_segment-routing_architecture_2015.pdf), IEEE Global Communications Conference (GLOBECOM) 2015, open-access copy: RSVP-TE's trouble with equal-cost paths, state and placement
- [RFC 7855 §1, §3.3, §3.3.1.2](https://www.rfc-editor.org/rfc/rfc7855.html#section-3.3): incremental deployment, complementing existing traffic engineering, long explicit paths, bandwidth admission control
- [RFC 8402 §3.4, §8.1](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.4): what adjacency SIDs are for, local and global scope; filtering at the border of the segment routing domain
- [RFC 8667 §5](https://www.rfc-editor.org/rfc/rfc8667.html#section-5): security considerations of the IS-IS extensions; §2.1.1.3: with penultimate hop popping the Traffic Class bits don't reach the last hop
- [TDC A/S on Wikipedia](https://en.wikipedia.org/wiki/TDC_A/S): the TDC group, formerly Tele Danmark Communications (name only) (Introduction)
- [RFC 5714 §1](https://www.rfc-editor.org/rfc/rfc5714.html#section-1): IP fast reroute framework, January 2010: how long reconvergence disrupts traffic
- [RFC 9855 Appendix A](https://www.rfc-editor.org/rfc/rfc9855.html#appendix-A): TI-LFA, October 2025: why the repair follows the expected post-convergence path
- [RFC 5443 §2](https://www.rfc-editor.org/rfc/rfc5443.html#section-2): LDP-IGP synchronization, maximum metric while LDP isn't operational on a link
- [RFC 7855](https://www.rfc-editor.org/rfc/rfc7855.html): SPRING problem statement and requirements, May 2016, editors Previdi and Filsfils (Cisco) with authors from Orange, Deutsche Telekom and Jive Communications: source routing specified before but not widely adopted (abstract); TE without a signaling component; meant for use cases where removing signaling and path state from the core is a requirement; no forwarding-plane or control-plane state in intermediate nodes; no additional signaling protocol between PEs
- [RFC 8402 §1](https://www.rfc-editor.org/rfc/rfc8402.html#section-1): Segment Routing Architecture, July 2018: source routing, per-flow state only at the ingress nodes of the SR domain
- [RFC 8402 §2, §3.1.2](https://www.rfc-editor.org/rfc/rfc8402.html#section-2): identical SRGBs strongly recommended
- [RFC 8660 §2.4, §2.5.1, §2.6, §2.10.1](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.4): mapping an index to a label, outgoing label from the neighbor's SRGB; incoming label collisions, the tie-break, and no outgoing label for the loser
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): MPLS label stack entry: 20-bit label, 3 bits, 1 bottom-of-stack bit, 8-bit TTL; values 0-15 reserved; [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462.html): the 3-bit field renamed Traffic Class
- [RFC 5880 §4.1](https://www.rfc-editor.org/rfc/rfc5880.html#section-4.1): BFD Control packet, 24-byte mandatory section; [RFC 5881 §4](https://www.rfc-editor.org/rfc/rfc5881.html#section-4): UDP port 3784
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `bfdd` defaults, 300 ms intervals and detect multiplier 3
- [FRR isisd/isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): `DEFAULT_HELLO_INTERVAL` 3, `DEFAULT_HELLO_MULTIPLIER` 10
- [RFC 8665](https://www.rfc-editor.org/rfc/rfc8665.html) and [RFC 8667](https://www.rfc-editor.org/rfc/rfc8667.html): OSPF and IS-IS extensions for segment routing, December 2019; [RFC 8660](https://www.rfc-editor.org/rfc/rfc8660.html): segment routing with the MPLS data plane, December 2019 (Introduction)
- [RFC 8661 §2, §4](https://www.rfc-editor.org/rfc/rfc8661.html#section-4): segment routing in a network where LDP is deployed, limited to the region where its benefits are wanted (Introduction)
- [RFC 8670](https://www.rfc-editor.org/rfc/rfc8670.html): BGP Prefix Segment in Large-Scale Data Centers, December 2019, authors from Cisco, LinkedIn, Arrcus and Facebook (Introduction)
- [FRR IS-IS](https://docs.frrouting.org/en/latest/isisd.html#segment-routing) and [OSPF](https://docs.frrouting.org/en/latest/ospfd.html#segment-routing) documentation: segment routing support, marked experimental (Introduction)
- Vendor configuration guides for segment routing in IS-IS: [Cisco IOS XR](https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html), [Juniper Junos](https://apps.juniper.net/cli-explorer/info/source-packet-routing-edit-protocols-isis), [Nokia](https://documentation.nokia.com/acg/26-3-3/books/segment-routing-and-pce-classic/c086-acg-mpls-segment-routing-isis-control-plane.html) (Introduction)
