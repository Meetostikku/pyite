# RSVP-TE, and why segment routing replaced most of it

## Introduction

**The problem.** Inside a provider's network, the routing protocol sends every packet on the shortest path. That protocol is the Interior Gateway Protocol (IGP), usually Intermediate System to Intermediate System (IS-IS) or Open Shortest Path First (OSPF). Shortest-path routing is simple, and on a busy network it is often wrong: the shortest path fills up while a slightly longer one sits idle. **Traffic engineering** (TE) is the art of putting some traffic on a path that is not the shortest, on purpose.

From the early 2000s, the Multiprotocol Label Switching (MPLS) tool for that was the Resource Reservation Protocol with Traffic Engineering extensions, **RSVP-TE**. Its specification is Request for Comments (RFC) 3209. **Segment routing** (SR), standardized in 2018, does the same steering without the signaling. This reading explains how RSVP-TE works, what it is good at, what it costs, and what SR does differently.

**Where it came from.** In September 1999, Daniel Awduche and four colleagues from the same provider described the overlay model in RFC 2702 ([RFC 2702](https://www.rfc-editor.org/rfc/rfc2702.html)). RFC 3209, RSVP-TE, followed in December 2001. The first Part tells what the overlay model was and why MPLS could replace it, and its fold tells how RSVP-TE won over constraint-based LDP.

RSVP itself is older. Lixia Zhang, Steve Deering, Deborah Estrin, Scott Shenker and Daniel Zappala presented RSVP in IEEE Network in September 1993 ([the 1993 paper](https://zappala.byu.edu/pubs/rsvp.pdf)). It became a standard in September 1997.

**Segment routing.** The idea of listing the way in the packet is old. Internet Protocol version 4 (IPv4) had source-route options in 1981, and routers on the Internet mostly drop packets that use them, for security reasons ([RFC 791](https://www.rfc-editor.org/rfc/rfc791.html), [RFC 7126 §4.3](https://www.rfc-editor.org/rfc/rfc7126.html#section-4.3)). A survey co-written by Clarence Filsfils dates the work on segment routing to the late 2000s ([Ventre and others, 2020, section I-A](https://arxiv.org/abs/1904.03471)). The architecture became RFC 8402 in July 2018, edited by Filsfils and Stefano Previdi.

**Where this lesson fits.** This reading follows `mpls-reading-l2vpn` in the MPLS module, and comes before `mpls-reading-mpls-oam-and-bgp-pic`. FRRouting (FRR), which the labs run, has no RSVP-TE, so there is no RSVP-TE lab. The segment routing side is built hands-on in the SR-MPLS module: `srmpls-reading-policies-and-flex-algo`, the `srmpls-traffic-engineering` labs, and `srmpls-ti-lfa-ti-lfa-basics` for fast reroute.

## Before you start

This lesson assumes you know how an ordinary label path is built and followed:

- **MPLS basics, and the lesson on MPLS forwarding and LDP:** labels, push, swap and pop, implicit null,
  and labels chosen by the downstream router.
- **IS-IS or OSPF basics:** flooding, link metrics, and the shortest-path calculation.

No knowledge of RSVP or segment routing is needed. The lesson introduces both.

## Why steer traffic off the shortest path

Picture a provider with two routes between two cities: a short one through `r2` and a longer one through `r3` and `r4`. The IGP puts every flow on the short one. When it runs full, packets queue and drop there, while the long one carries nothing.

```show
title: "The shortest path fills up while the other one idles"
text: Two large flows from r1 to r5. Both links of the short path are 10 Gbit/s.
simplifies: Two flows, all metrics 10; capacities rounded.
stage:
  nodes:
    r1: {at: [60, 150], kind: router, label: "head-end"}
    r2: {at: [330, 40], kind: router, label: "short path"}
    r3: {at: [250, 260], kind: router}
    r4: {at: [430, 260], kind: router}
    r5: {at: [620, 150], kind: router, label: "tail-end"}
  links:
    - {r1-r2: 10G}
    - {r2-r5: 10G}
    - {r1-r3: 10G}
    - {r3-r4: 10G}
    - {r4-r5: 10G}
tables:
  "load on the short path":
    columns: [link, used]
    rows:
      - [r1–r2, "0 Gbit/s"]
simulate:
  - caption: Flow A, 6 Gbit/s, follows the IGP's shortest path, r1–r2–r5, cost 20.
    send:
      - {path: [r1, r2, r5], label: "flow A 6G", color: "#e8590c"}
    tables: {"load on the short path": {set: [[r1–r2, "6 Gbit/s"]]}}
  - caption: Flow B, another 6 Gbit/s, takes the same shortest path. 12 Gbit/s doesn't fit in 10, so packets queue and drop on r1–r2.
    send:
      - {path: [r1, r2], label: "flow B 6G", color: "#c92a2a", drop: "link full"}
    ports: {r1:r2: {text: "120% load", tone: bad}}
    tables: {"load on the short path": {set: [[r1–r2, "12 Gbit/s (over)"]]}}
  - caption: The path through r3 and r4, cost 30, carries nothing. Traffic engineering puts flow B there on purpose.
    send:
      - {path: [r1, r3, r4, r5], label: "flow B 6G", color: "#2b8a3e"}
    ports: {r1:r2: {text: "60% load", tone: ok}, r1:r3: {text: "60% load", tone: ok}}
```

Label-switched paths built by the Label Distribution Protocol (LDP) follow the same shortest path, so MPLS alone changes nothing. Raising the IGP metric of `r1–r2` would only move the whole problem to the other path. What is needed is a way to send *some* traffic on a chosen path, while the rest stays on the shortest.

### Where RSVP-TE came from

Large providers of the late 1990s already had a way to do this, called the overlay model. They ran their IP routers over an Asynchronous Transfer Mode (ATM) or Frame Relay network, and joined the routers with virtual circuits. RFC 2702, the requirements for traffic engineering over MPLS, calls the overlay model a popular way around the shortcomings of the IGPs. A virtual circuit could be routed on any path, and easily rerouted to move traffic from over-used links onto under-used ones. The virtual circuits appeared to the IGP as ordinary links (RFC 2702 §2.3). The lesson adds that the switched network underneath was a second layer to run.

RFC 2702 argued that MPLS could give most of the same control, integrated into the routers and at lower cost, and the first attraction it lists is explicit label-switched paths that don't have to follow destination-based forwarding (RFC 2702 §3). The signaling protocol that came out on top was RFC 3209: **signal an explicit path hop by hop with extensions to the existing Resource Reservation Protocol (RSVP), and reserve bandwidth along the way.** The rest of this lesson is that protocol.

RSVP itself was not made for this. It was designed for a different problem: video conferences and other multicast applications whose hosts would ask the network for a certain quality ([the 1993 paper](https://zappala.byu.edu/pubs/rsvp.pdf)). Every application flow would make its own reservation. When RSVP became a standard, a companion document already warned against that on large networks. The work grows with the number of reservations, so it "will generally not be appropriate to deploy RSVP on high-bandwidth backbones at the present time" ([RFC 2208 §2.1](https://www.rfc-editor.org/rfc/rfc2208.html#section-2.1)).

RSVP-TE turned the idea around. Routers, not hosts, make the reservations, and one tunnel carries a whole bundle of traffic. A backbone then has to remember its tunnels, not every phone call inside them. In the lesson's own summary, that made RSVP usable in the very place RFC 2208 had advised against, though the warning about state never quite went away, as you will see.

<details class="deeper"><summary>Going deeper: the protocol RSVP-TE competed with</summary>

RSVP was not the only candidate. The MPLS working group followed two tracks from 1997 on: extend RSVP, or extend LDP with explicit routes and constraints. The second became known as constraint-based LDP. The Internet Engineering Task Force (IETF) record shows implementers asking whether it was reasonable to have two protocols for the same thing ([RFC 3468 §4.1](https://www.rfc-editor.org/rfc/rfc3468.html#section-4.1)).

In July 2002 the group took up the question of whether it needed both. RFC 3468, published in February 2003 by Loa Andersson and George Swallow, records the outcome and points at what vendors had built. In a survey of implementations of Generalized MPLS, the extension of MPLS to optical and other networks, 21 of 22 used RSVP-TE and only 3 used constraint-based LDP. The group decided to put its effort into RSVP-TE and to start no new work on constraint-based LDP ([RFC 3468 §3](https://www.rfc-editor.org/rfc/rfc3468.html#section-3)).

</details>

```show
title: "Steering traffic in a second network, or in the routers"
text: Step through the overlay model RFC 2702 described, then the same steering done with an MPLS label-switched path.
simplifies: "The lesson's five-router picture reused: in the overlay steps r2, r3 and r4 stand for ATM switches; in the last step they are MPLS routers. Circuit signaling and RSVP messages are not shown."
stage:
  nodes:
    r1: {at: [60, 150], kind: router, label: "r1 (router)"}
    r2: {at: [330, 40], kind: router, label: "r2"}
    r3: {at: [250, 260], kind: router, label: "r3"}
    r4: {at: [430, 260], kind: router, label: "r4"}
    r5: {at: [620, 150], kind: router, label: "r5 (router)"}
  links: [r1-r2, r2-r5, r1-r3, r3-r4, r4-r5]
start:
  ports:
    r2:r5: {text: "ATM switch", tone: muted}
    r3:r4: {text: "ATM switches", tone: muted}
simulate:
  - caption: "The overlay model. r1 and r5 are IP routers joined by a virtual circuit through the ATM switches. To the routing protocol the circuit is one direct link."
    send: [{path: [r1, r2, r5], label: "virtual circuit", color: "#e8590c"}]
  - caption: "When the circuit's path runs hot, the operator reroutes the circuit in the ATM layer onto the idle switches, moving traffic off the busy link."
    send: [{path: [r1, r3, r4, r5], label: "circuit rerouted", color: "#2b8a3e"}]
  - caption: "It works, but the provider runs two networks: the routers, and the switched layer underneath that they can't see into."
    ports: {r1:r2: {text: "layer 1 of 2", tone: warn}, r1:r3: {text: "layer 2 of 2", tone: warn}}
  - caption: "With MPLS the middle boxes are label switching routers. r1 signals an explicit path through r3 and r4 itself: RSVP-TE, RFC 3209, December 2001."
    send: [{path: [r1, r3, r4, r5], label: "explicit LSP", color: "#1c7ed6"}]
    ports: {r1:r2: {text: "one network", tone: ok}, r1:r3: {text: "one network", tone: ok}, r2:r5: {text: "LSR", tone: ok}, r3:r4: {text: "LSRs", tone: ok}}
```

```quiz
question: "Why doesn't changing the IGP metric solve the congestion in the example?"
choices:
  - text: "The IGP ignores metrics for MPLS traffic"
    why: "Label-switched paths built by LDP follow the IGP's shortest path, metrics included."
  - text: "The IGP moves all traffic to the new shortest path at once, so the congestion just moves"
    correct: true
    why: "The IGP picks one best path per destination. To split traffic you need to steer some of it explicitly."
  - text: "Metrics can't be changed on a running network"
    why: "They can be, and often are; the problem is what changing them does, not whether you can."
```

## RSVP-TE: signal a path and reserve it

An RSVP-TE tunnel is a label-switched path from a **head-end** router to a **tail-end**, along a path the head-end chooses, with bandwidth reserved at every hop.

1. **The head-end computes the path.** The IGP's TE extensions (RFC 5305 for IS-IS) flood each link's capacity, its unreserved bandwidth and its administrative group, a set of tags nicknamed colors. The head-end runs **Constrained Shortest Path First (CSPF)**: the usual shortest-path calculation (SPF), run after removing every link that doesn't meet the tunnel's constraints, such as "needs 6 Gbit/s" or "avoid red links".
2. **Path messages go downstream.** The head-end sends an RSVP Path message towards the tail-end with an **Explicit Route Object (ERO)**, the list of hops to follow, and the bandwidth wanted. Each router records the request, its *path state*, and passes it on. Nothing is booked yet.
3. **Resv messages come back upstream.** The tail-end answers with a Resv message carrying a **Label object**: its label for this tunnel. Each router on the way back then does two things:
   - It hands the request to admission control, which books the bandwidth on the link or refuses it with an error (RFC 2205 §1).
   - It picks its own label for the tunnel, installs "swap my label for the downstream label" and sends its label upstream.

   When the Resv reaches the head-end, the tunnel is up.

```mermaid
sequenceDiagram
  participant r1 as r1 (head-end)
  participant r3
  participant r4
  participant r5 as r5 (tail-end)
  r1->>r3: Path (ERO r3, r4, r5, 6 Gbit/s)
  r3->>r4: Path
  r4->>r5: Path
  r5-->>r4: Resv (label 3)
  r4-->>r3: Resv (label 300)
  r3-->>r1: Resv (label 200)
  Note over r1,r5: tunnel up, refreshed every 30 s
```

Labels are therefore allocated **per tunnel**, downstream-assigned like LDP's, but only along the tunnel's own path.

Why let the head-end choose, and then ask every hop anyway? The lesson's own reasoning: the head-end's picture may be out of date. For example, two head-ends can pick the last free 6 Gbit/s on the same link at the same moment. Only the router that owns the link can settle that, so each hop checks again when the Resv arrives. The loser gets an error and computes another path. RFC 3209 standardizes only the signaling. How the head-end finds a path is outside its scope, so CSPF can differ from vendor to vendor.

### CSPF sees bookings, not traffic

The bandwidth CSPF prunes on is the *unreserved* bandwidth the IGP floods: what RSVP-TE has booked
on each link, not what is actually flowing (RFC 5305 §3.6). That has two consequences that surprise
people. A link full of plain IGP traffic that isn't in any tunnel still looks empty to CSPF, so a new
tunnel may be placed right on top of it. And a tunnel that booked 6 Gbit/s but carries 1 still holds
all 6 on every link of its path, so other tunnels are kept off. RSVP-TE only steers well when the
traffic that matters is inside tunnels and the bookings are kept close to the real rates. In the
example, flow A therefore gets a tunnel of its own too:

```show
title: "CSPF at r1: prune what doesn't fit, then run SPF on the rest"
text: r1 computes a path for flow B's tunnel, 6 Gbit/s, after flow A's 6 Gbit/s tunnel was placed on r1–r2–r5.
simplifies: One priority level and no colors; all links 10 Gbit/s with metric 10.
stage:
  nodes:
    r1: {at: [60, 150], kind: router, label: "head-end"}
    r2: {at: [330, 40], kind: router}
    r3: {at: [250, 260], kind: router}
    r4: {at: [430, 260], kind: router}
    r5: {at: [620, 150], kind: router, label: "tail-end"}
  links: [r1-r2, r2-r5, r1-r3, r3-r4, r4-r5]
tables:
  "r1's TE database":
    columns: [link, unreserved, for 6G]
    rows:
      - [r1–r2, "10G", "-"]
      - [r2–r5, "10G", "-"]
      - [r1–r3, "10G", "-"]
      - [r3–r4, "10G", "-"]
      - [r4–r5, "10G", "-"]
simulate:
  - caption: Flow A's tunnel books 6 Gbit/s on r1–r2 and r2–r5. r1 and r2 flood the new unreserved bandwidth, 4 Gbit/s, in their IGP link-state packets, so every head-end sees it.
    ports: {r1:r2: {text: "4G free", tone: info}, r2:r5: {text: "4G free", tone: info}}
    tables: {"r1's TE database": {set: [[r1–r2, "4G", "-"], [r2–r5, "4G", "-"]]}}
  - caption: For flow B's 6 Gbit/s tunnel, CSPF first removes every link with less than 6 Gbit/s unreserved. r1–r2 and r2–r5 drop out of the graph.
    links: {r1:r2: down, r2:r5: down}
    tables: {"r1's TE database": {set: [[r1–r2, "4G", "pruned"], [r2–r5, "4G", "pruned"], [r1–r3, "10G", "kept"], [r3–r4, "10G", "kept"], [r4–r5, "10G", "kept"]]}}
  - caption: Ordinary SPF on what is left finds r1–r3–r4–r5, cost 30. That becomes the explicit route in the Path message. The pruned links are only gone from this calculation; they still carry traffic.
    send:
      - {path: [r1, r3, r4, r5], label: "ERO r3, r4, r5", color: "#1c7ed6"}
```

<details class="deeper"><summary>Going deeper: what the IGP floods and what the RSVP messages carry</summary>

For CSPF to work, every head-end needs the same picture of every link. IS-IS carries it as sub-TLVs (Type-Length-Value fields) of the Extended IS Reachability TLV 22 (RFC 5305 §3):

| Sub-TLV | Name | Used for |
|---|---|---|
| 3 | Administrative group | the link's "colors", a 32-bit mask; constraints like "avoid red" |
| 9 | Maximum link bandwidth | the physical capacity |
| 10 | Maximum reservable bandwidth | how much RSVP may book, can be more than capacity (overbooking) |
| 11 | Unreserved bandwidth | eight values, one per priority 0–7: what is still free |
| 18 | TE default metric | a separate metric for TE paths, so TE can prefer, say, low latency while the IGP prefers capacity |

Each reservation changes sub-TLV 11 on every link it crosses, so in a busy RSVP-TE network bandwidth changes keep triggering new advertisements. RFC 5305 §3.6 says rapid changes SHOULD NOT cause rapid flooding, and leaves how to damp them to the implementation. The eight values are 32-bit floating-point numbers in bytes per second, not bits.

The ERO is a list of subobjects, one per hop. The common one names a hop by its IPv4 address:

```figure
type: header
title: One ERO subobject, type 1 IPv4 prefix, for the strict hop r3
note: "Layout from RFC 3209 §4.3.3.2."
fields:
  - {name: L, bits: 1, value: 0, about: "1 = loose hop; 0 = strict: only the previous hop and r3 may be on the path between them"}
  - {name: Type, bits: 7, value: 1, about: "1 = IPv4 prefix"}
  - {name: Length, bits: 8, value: 8, about: "The subobject's length in bytes"}
  - {name: IPv4 address, bits: 32, value: "r3's address", highlight: true}
  - {name: Prefix Length, bits: 8, value: 32, short: "Pfx len"}
  - {name: Resvd, bits: 8, value: 0, about: "Reserved, sent as zero"}
```

A **strict** hop must follow the previous one directly; a **loose** hop (L = 1) may be reached by
any path, which the router before it fills in from its own routing (RFC 3209 §4.3.3.1). Each router
takes itself off the front of the list before passing Path on.

The RSVP Path message (RFC 3209 §4) carries, among others: `SESSION` (tail-end address and tunnel ID), `SENDER_TEMPLATE` (head-end and LSP ID), the ERO, a `SENDER_TSPEC` with the bandwidth, a `LABEL_REQUEST`, and a `SESSION_ATTRIBUTE` with **setup and hold priorities** (0 is highest). A new tunnel with a better setup priority than an existing tunnel's hold priority may **preempt** it, taking its bandwidth. The Resv carries the `LABEL` and a `RECORD_ROUTE` object listing the hops actually used.

When a tunnel's path must change, RSVP-TE does **make-before-break**: it signals the new path with the same `SESSION` but a new LSP ID (label-switched path ID), in the Shared Explicit reservation style so both paths can share bandwidth on common links without counting it twice. Then it moves traffic, and only then tears down the old one (RFC 3209 §2.5).

</details>

```show
title: "Signaling an RSVP-TE tunnel r1 → r3 → r4 → r5 for 6 Gbit/s"
text: Path goes down the explicit route; Resv comes back with a label from each hop.
simplifies: Refresh messages and error handling are left out; labels chosen for the example.
stage:
  nodes:
    r1: {at: [60, 150], kind: router, label: "head-end"}
    r2: {at: [330, 40], kind: router}
    r3: {at: [250, 260], kind: router}
    r4: {at: [430, 260], kind: router}
    r5: {at: [620, 150], kind: router, label: "tail-end"}
  links: [r1-r2, r2-r5, r1-r3, r3-r4, r4-r5]
tables:
  "tunnel state per router":
    columns: [router, reserved, in label, out label]
    rows:
      - [r1, "—", "—", "—"]
      - [r3, "—", "—", "—"]
      - [r4, "—", "—", "—"]
      - [r5, "—", "—", "—"]
simulate:
  - caption: "r1 has run CSPF: flow A's tunnel leaves only 4 Gbit/s unreserved on r1–r2, so the constrained shortest path is r1–r3–r4–r5. r1 sends a Path message with ERO {r3, r4, r5} and 6 Gbit/s."
    send:
      - {from: r1, to: r3, label: "Path ERO r3,r4,r5 6G", color: "#1c7ed6", pdu: {proto: RSVP Path, session: "tunnel r1 → r5", ERO: "r3, r4, r5", bandwidth: 6 Gbit/s, label request: "yes"}, tag: [ERO, bandwidth]}
  - caption: r3 and r4 each keep a record of the request (the path state), take themselves off the front of the ERO and pass Path on. Nothing is booked yet.
    send:
      - {path: [r3, r4, r5], label: "Path 6G", color: "#1c7ed6", pdu: {proto: RSVP Path, ERO: "r4, r5", bandwidth: 6 Gbit/s}}
  - caption: r5, the tail-end, answers with Resv and label 3, implicit null, asking r4 to pop.
    send:
      - {from: r5, to: r4, label: "Resv label 3", color: "#2b8a3e", pdu: {proto: RSVP Resv, label: "3 (implicit null)", bandwidth: 6 Gbit/s}}
    tables: {"tunnel state per router": {set: [[r5, "—", "3 (implicit null)", "—"], [r4, "6G", "—", "pop"]]}}
  - caption: r4 books 6 Gbit/s towards r5 (admission control said yes), picks label 300 for the tunnel and sends it upstream. r3 does the same with label 200.
    send:
      - {from: r4, to: r3, label: "Resv label 300", color: "#2b8a3e", pdu: {proto: RSVP Resv, label: 300, bandwidth: 6 Gbit/s}, new: [label]}
      - {from: r3, to: r1, label: "Resv label 200", color: "#2b8a3e", pdu: {proto: RSVP Resv, label: 200, bandwidth: 6 Gbit/s}, new: [label]}
    tables: {"tunnel state per router": {set: [[r4, "6G", "300", "pop"], [r3, "6G", "200", "300"], [r1, "6G", "—", "200"]]}}
  - caption: The tunnel is up. r1 steers flow B into it by pushing label 200; r3 swaps to 300; r4 pops. Flow A stays on the IGP's shortest path.
    send:
      - {from: r1, to: r3, label: "[200] flow B", color: "#e8590c", pdu: {proto: MPLS, label: "200, S=1", payload: flow B}}
      - {from: r3, to: r4, label: "[300] flow B", color: "#e8590c"}
      - {from: r4, to: r5, label: "flow B", color: "#e8590c"}
```

RSVP is a **soft-state** protocol: every router forgets a tunnel unless Path and Resv messages for it are refreshed. RFC 2205 §3 suggests a default refresh period of 30 seconds. That is how stale reservations disappear by themselves. It is also a steady cost. A **midpoint**, a router between the head-end and the tail-end, that carries 10,000 tunnels refreshes 10,000 Path and Resv states. That is why RFC 2961 added refresh reduction.

Why not simply set up the state once and keep it, as a telephone switch does? The 1993 design had multicast groups in mind, where members join and leave and routes change in the middle of a conversation. State that repairs itself suited that better than state somebody must remember to delete. RSVP also sends its messages as plain IP datagrams, with no guarantee of delivery, and the next refresh makes up for a lost one ([RFC 2205 §2.3](https://www.rfc-editor.org/rfc/rfc2205.html)). RSVP-TE inherited all of this, although a backbone tunnel changes far less often than a video conference.

```quiz
question: "In RSVP-TE, which router picks the label that r1 pushes on the tunnel's packets?"
choices:
  - text: "r1, the head-end"
    why: "The head-end chooses the path, not the labels. Labels are downstream-assigned."
  - text: "r3, the next hop on the tunnel, which sends it upstream in its Resv"
    correct: true
    why: "Each router allocates the label it wants to receive and sends it upstream in Resv; r1 pushes r3's label."
  - text: "r5, the tail-end, for every hop"
    why: "The tail-end only gives the label for the last hop (often implicit null); each midpoint gives its own."
```

### Soft state: refresh, time out, tear down

RSVP has seven message types (RFC 2205 §3.1): **Path** (1) and **Resv** (2) build state;
**PathErr** (3) and **ResvErr** (4) report problems; **PathTear** (5) and **ResvTear** (6) remove
state; **ResvConf** (7) confirms a reservation. Path, PathTear and ResvErr travel downstream, from
head-end towards tail-end; Resv, ResvTear and PathErr travel upstream, each hop sending them to the
previous hop it remembered from the Path state.

The errors are not symmetrical. A **PathErr** goes back to the head-end and changes nothing in the
routers it passes: it is only a report. An example is "Bad strict node", sent when a router can't reach the next strict hop of
the ERO directly (RFC 2205 §2.5, §3.1.7; RFC 3209 §4.3.4.1). A **ResvErr** reports a reservation that failed admission control and
travels down towards the tail-end.

What keeps a reservation alive is the refresh. Every router re-sends Path and Resv for every tunnel
it carries, at a random moment between 0.5 and 1.5 times the refresh period R, so that refreshes from
different routers don't fall into step. Periodic messages from independent nodes can do that by
themselves, and then contend with other traffic ([RFC 2205 §3.7](https://www.rfc-editor.org/rfc/rfc2205.html)).

<details class="deeper"><summary>Going deeper: where the random refresh comes from</summary>

The random refresh timing rests on work by S. Floyd and V. Jacobson, who had shown that periodic messages from independent nodes can fall into step ([RFC 2205 §3.7](https://www.rfc-editor.org/rfc/rfc2205.html)).

</details>

A router that stops hearing them deletes the state after its
lifetime L, which RFC 2205 §3.7 asks to be at least (K + 0.5) × 1.5 × R, with K = 3 suggested. With
R = 30 seconds that is 3.5 × 1.5 × 30 = **157.5 seconds**, enough that two refreshes in a row can be
lost without the tunnel dying.

A teardown removes state at once. When the head-end deletes a tunnel it sends a PathTear, and every
router on the path deletes the Path state and the reservation that depends on it. It frees the bandwidth and passes the PathTear on.
Teardowns are not retransmitted. If one is lost, the router after the loss keeps its booking until
its own lifetime runs out, then sends a teardown of its own onwards (RFC 2205 §2.4). Soft state is
the safety net: state nobody refreshes always disappears in the end.

```show
title: A tunnel's state at r4, from setup to timeout
text: Step through what r4, a midpoint of the tunnel r1 → r3 → r4 → r5, keeps and when it lets go.
simplifies: R = 30 s and K = 3, the RFC 2205 suggestions; refresh jitter is left out, and the lost PathTear is lost between r3 and r4.
stage:
  nodes:
    r1: {at: [40, 140], kind: router, label: "r1 (head-end)"}
    r3: {at: [270, 140], kind: router, label: r3}
    r4: {at: [500, 140], kind: router, label: r4}
    r5: {at: [730, 140], kind: router, label: "r5 (tail-end)"}
  links: [r1-r3, r3-r4, r4-r5]
tables:
  "r4: state for the tunnel":
    columns: [state, booked, deleted when]
    rows: []
simulate:
  - caption: Path and Resv pass through r4. It now holds Path state, Resv state, a label swap and 6 Gbit/s booked on r4-r5.
    send:
      - {path: [r1, r3, r4, r5], label: Path, color: "#1c7ed6"}
      - {path: [r5, r4, r3, r1], label: "Resv", color: "#2b8a3e", at: 1}
    tables: {"r4: state for the tunnel": {set: [[Path + Resv, "6 Gbit/s on r4-r5", "no refresh for 157.5 s"]]}}
  - caption: Every 30 seconds or so the neighbors re-send identical Path and Resv messages. Each one restarts r4's 157.5-second lifetime.
    send:
      - {path: [r3, r4], label: Path refresh, color: "#868e96"}
      - {path: [r5, r4], label: Resv refresh, color: "#868e96", at: 0.3}
  - caption: The operator deletes the tunnel. r1 sends PathTear; r3 deletes its state and passes it on, but the PathTear is lost before r4.
    send:
      - {path: [r1, r3], label: PathTear, color: "#c92a2a"}
      - {path: [r3, r4], label: PathTear, color: "#c92a2a", at: 1, drop: lost}
  - caption: "r4 still holds the booking: nobody refreshes it, but nobody told it either. Other tunnels can't use those 6 Gbit/s on r4-r5."
    ports: {r4:r5: {text: "6 Gbit/s still booked", tone: warn}}
  - caption: 157.5 seconds after the last refresh, r4's state times out. It frees the bandwidth and sends its own PathTear on to r5.
    send:
      - {path: [r4, r5], label: PathTear, color: "#c92a2a"}
    tables: {"r4: state for the tunnel": {set: [[none, "0", "timed out"]]}}
```

```quiz
question: "With a refresh period of 30 seconds and K = 3, how long does a router keep RSVP state that is no longer refreshed?"
choices:
  - text: "At least 157.5 seconds: (K + 0.5) × 1.5 × R"
    correct: true
    why: "RFC 2205 §3.7 sizes the lifetime so that K − 1 refreshes in a row can be lost without deleting state."
  - text: "30 seconds, one refresh period"
    why: "One lost refresh would then tear down a working tunnel."
  - text: "Until a PathTear arrives"
    why: "Teardowns aren't retransmitted and can be lost; the lifetime is the safety net."
```

<details class="deeper"><summary>Going deeper: refresh reduction and Hello</summary>

Refreshing every tunnel's state every 30 seconds costs processing in proportion to the number of
tunnels. And a lost message that *wasn't* a refresh, such as a new Path, is only repaired by the
next refresh, up to a period later. RFC 2961 fixes both without changing R (RFC 2961 §1):

- a **Bundle** message carries several RSVP messages in one packet;
- a **MESSAGE_ID** object numbers each message, so a receiver sees at once that a refresh is
  unchanged, and a **MESSAGE_ID_ACK** lets the sender learn that a message arrived and retransmit
  it if not: reliable delivery, hop by hop;
- a **summary refresh** (Srefresh) message refreshes many states by listing their message IDs
  instead of re-sending every whole Path and Resv.

Soft state alone also detects a dead neighbor slowly: up to the 157.5-second lifetime. RFC 3209 §5
adds a **Hello** exchange between neighboring RSVP routers for node failure detection, for links
where the link layer can't report a failure quickly. Its default `hello_interval` is 5 ms, and a
router presumes the neighbor lost after 3.5 intervals without a valid Hello (RFC 3209 §5.3). A lost
neighbor is handled like a failed link: the Point of Local Repair (PLR) switches protected tunnels to their bypass, as the next Part explains.

</details>

## Fast reroute with bypass tunnels

Signaling a new path from the head-end takes time: the news of the failure has to travel back, a path has to be computed, and Path and Resv have to make their round trip. Interactive traffic such as voice can be sensitive to losses of more than tens of milliseconds ([RFC 5286 §1](https://www.rfc-editor.org/rfc/rfc5286.html#section-1)). So the routers next to a failure had to act on their own, with a path prepared in advance.

The standard for this is RFC 4090. It defines two methods.

In **facility backup**, each router along a protected tunnel acts as a Point of Local Repair (PLR). It pre-signals a **bypass tunnel** around its next link or next router. When the link fails, the PLR pushes the bypass tunnel's label **on top of** the label the next-next hop expects, and the packet rejoins the original tunnel downstream. The head-end is told afterwards and re-signals a new path at leisure.

Why "on top of"? The **merge point**, where the bypass rejoins the tunnel, must still tell which tunnel each packet belongs to. So the PLR first swaps to the label the merge point expects for that tunnel, then pushes the bypass label (RFC 4090 §3.2). With link protection the merge point is the next hop, `r4` below, and that is the label `r3` uses anyway. With node protection the bypass skips the next router and rejoins one further on. `r3` would not otherwise know that router's label, so it reads it from the Record Route object. The head-end of a protected tunnel must ask every hop to record its label there (RFC 4090 §5).

One bypass tunnel can therefore protect every tunnel that crosses the same link: the PLR keeps each tunnel's own inner label and only adds the bypass label on top. RFC 4090 also defines **one-to-one backup**, a separate detour per protected tunnel, which needs state per protected tunnel. In exchange, its packets carry no extra label during the repair. The RFC calls this a scalability improvement: for example, a thousand tunnels crossing one link can share one bypass instead of needing a thousand detours ([RFC 4090 §3.2](https://www.rfc-editor.org/rfc/rfc4090.html#section-3.2)).

```show
title: "Facility backup: r3 protects its link to r4 with a bypass through r6"
text: The bypass tunnel was signaled in advance. When r3–r4 fails, r3 repairs locally as soon as it detects the failure, without waiting for the head-end.
simplifies: One protected tunnel; the bypass's own signaling and the head-end's re-optimization are not shown.
stage:
  nodes:
    r1: {at: [60, 120], kind: router, label: "head-end"}
    r3: {at: [250, 120], kind: router, label: "PLR"}
    r4: {at: [450, 120], kind: router, label: "merge point"}
    r5: {at: [640, 120], kind: router, label: "tail-end"}
    r6: {at: [350, 260], kind: router, label: "bypass"}
  links: [r1-r3, r3-r4, r4-r5, r3-r6, r6-r4]
start:
  ports:
    r3:r6: {text: "bypass 900", tone: info}
simulate:
  - caption: Normally r3 swaps the tunnel's label 200 for r4's label 300 and sends it on r3–r4.
    send:
      - {from: r1, to: r3, label: "[200]", color: "#e8590c"}
      - {from: r3, to: r4, label: "[300]", color: "#e8590c"}
  - caption: The r3–r4 link fails. r3 still swaps 200 for 300, the label r4 expects, then pushes the bypass label 900 on top and sends it towards r6.
    links: {r3:r4: down}
    send:
      - {from: r1, to: r3, label: "[200]", color: "#e8590c"}
      - {from: r3, to: r6, label: "[900|300]", color: "#e8590c", pdu: {proto: MPLS, bypass label: 900, tunnel label: "300, S=1"}, tag: [bypass label, tunnel label]}
  - caption: r6 is the penultimate hop of the bypass and pops 900. r4 receives the packet with label 300, just as if it had come over the failed link, and carries on.
    send:
      - {from: r6, to: r4, label: "[300]", color: "#e8590c"}
      - {from: r4, to: r5, label: "IP", color: "#e8590c"}
  - caption: "r3 tells r1 with a PathErr. r1 computes and signals a new path, and moves traffic over to it without a loss (make-before-break: the new path is up before the old one is torn down)."
    send:
      - {from: r3, to: r1, label: "PathErr: protected", color: "#1c7ed6", pdu: {proto: RSVP PathErr, error: "Notify (25), sub-code 3", meaning: tunnel locally repaired, PLR: r3}}
```

The same repair as a label stack, hop by hop. Only `r3` does anything new; `r6` treats the packet
like any other on the bypass, and `r4` sees the label it always expects:

```figure
type: stack
title: A packet of the protected tunnel while r3–r4 is down, hop by hop
layers:
  - {name: Bypass label, bytes: 4}
  - {name: Tunnel label, bytes: 4}
  - {name: IP packet, bytes: var}
hops:
  - {at: "r1 → r3", values: {Tunnel label: "200", IP packet: "flow B"}, drop: [Bypass label]}
  - {at: "r3 → r6", values: {Bypass label: "900", Tunnel label: "300", IP packet: "flow B"}}
  - {at: "r6 → r4", values: {Tunnel label: "300", IP packet: "flow B"}, drop: [Bypass label]}
  - {at: "r4 → r5", values: {IP packet: "flow B"}, drop: [Bypass label, Tunnel label]}
```

```quiz
question: "When r3 repairs onto the bypass tunnel, why does it keep label 300 under the bypass label?"
choices:
  - text: "So that r6 knows the packet belongs to a protected tunnel"
    why: "r6 just switches the bypass label like any other; it never looks underneath."
  - text: "Because r4, the merge point, expects label 300 for this tunnel, and receives the packet as if it came over the failed link"
    correct: true
    why: "One bypass protects many tunnels. The inner label tells the merge point which tunnel the packet belongs to."
  - text: "Because MPLS packets must always carry two labels"
    why: "Many MPLS packets carry one label; the two-label stack here is specific to the repair."
```

<details class="deeper"><summary>Going deeper: fast reroute came before its standard</summary>

Operators didn't wait for a standard. RFC 4090, published in May 2005, says that two methods had been running in networks for several years before the work on it began. Vendors that tried to support both ran into compatibility problems, and the tradeoffs depend so much on topology that the community had not converged on one. The RFC therefore standardizes the signaling for both ([RFC 4090 §1.1](https://www.rfc-editor.org/rfc/rfc4090.html#section-1.1)). The specification for loop-free alternates, the repair that needs no signaling, followed three years later.

</details>

## What RSVP-TE costs, and what segment routing changed

RSVP-TE works. Its cost is **state**:

- Every midpoint keeps Path and Resv state, a label and a reservation **per tunnel**. A full mesh of tunnels between 200 Provider Edge (PE) routers is 39,800 tunnels, and a core router in the middle may carry thousands of them.
- That state is refreshed continuously, and every failure sets off a burst of PathErr and re-signaling across the network.
- Operations are hard: bandwidth figures that drift from the real traffic, tunnels that won't come up because one midpoint is full, and a second protocol to troubleshoot next to the IGP.

How bad is it? RFC 5439, an analysis from February 2009, looked at the numbers. Observations of the implementations of that time suggested a threshold of around 50,000 label-switched paths, above which a router struggles to keep up. The same section is fair to RSVP-TE: refresh reduction can remove nearly all concerns about soft-state scaling in a stable network, though near the limit a very large summary refresh can still disrupt a router ([RFC 5439 §2.3](https://www.rfc-editor.org/rfc/rfc5439.html#section-2.3)).

<details class="deeper"><summary>Going deeper: who measured the limits</summary>

The authors of RFC 5439 were from NTT, Old Dog Consulting and Cisco ([RFC 5439](https://www.rfc-editor.org/rfc/rfc5439.html)).

</details>

What remains is the state itself, and the work when something breaks and thousands of tunnels want a new path together. A full mesh makes this worse because the number of tunnels grows with the square of the number of edge routers, and they all meet in the core.

**Segment routing** (RFC 8402) keeps the steering and drops the state. The IGP itself advertises a label for every router (a Node or Prefix Segment Identifier, SID) and every adjacency (an Adjacency SID). A head-end steers a packet by pushing a **list of segments**, "go to `r3`, then to `r5`", and every router forwards on the top one with entries it already has from the IGP. No signaling, no per-tunnel state in the middle.

Segment routing was meant to get past the scaling limits of MPLS traffic engineering, which needs explicit state at every hop and makes poor use of equal-cost paths ([Ventre and others, 2020, section I-A](https://arxiv.org/abs/1904.03471)).

The lesson's own reading of why it was easy to adopt: it changes little. On an MPLS network a segment is just a label and the list is a label stack, so the forwarding hardware does what it always did. The IGP already floods everything about each router, and only has to add a number. In the same reading, the price is moved rather than removed: the path now takes up room in every packet, and since no router in the middle books anything, somebody else has to watch the bandwidth.

```show
title: "The same path with segment routing: no signaling, no midpoint state"
text: r1 steers flow B through r3 by pushing two segments. Nothing is signaled to r3 or r4.
simplifies: Node SIDs from a global block 16000 + node number; Penultimate Hop Popping (PHP) as default.
stage:
  nodes:
    r1: {at: [60, 150], kind: router, label: "head-end"}
    r2: {at: [330, 40], kind: router}
    r3: {at: [250, 260], kind: router, label: "SID 16003"}
    r4: {at: [430, 260], kind: router}
    r5: {at: [620, 150], kind: router, label: "SID 16005"}
  links: [r1-r2, r2-r5, r1-r3, r3-r4, r4-r5]
tables:
  "per-tunnel state":
    columns: [router, state for flow B]
    rows:
      - [r1, "segment list 16003, 16005"]
      - [r3, none]
      - [r4, none]
simulate:
  - caption: r1 pushes 16005 (go to r5) and on top 16003 (go to r3). r1 is r3's neighbor, the penultimate hop, so the outer segment is popped at once and r1 sends just 16005 to r3.
    send:
      - {from: r1, to: r3, label: "[16005] flow B", color: "#e8590c", pdu: {proto: MPLS (SR), segment list: "16003, 16005", on the wire: "16005 (16003 popped by PHP)"}, tag: [on the wire]}
  - caption: r3 forwards 16005 on its own shortest path to r5, through r4, using the label it has from the IGP for every node.
    send:
      - {from: r3, to: r4, label: "[16005] flow B", color: "#e8590c"}
  - caption: r4, the penultimate hop to r5, pops the last segment. Flow B took the long path, and no router but r1 knows it was steered.
    send:
      - {from: r4, to: r5, label: "flow B", color: "#e8590c"}
```

| | RSVP-TE | Segment routing |
|---|---|---|
| Path set up by | Path/Resv signaling at every hop | the head-end pushing a segment list |
| State in midpoints | per tunnel | none per path, only per node and adjacency |
| Labels | per tunnel, per hop | one per node, global; one per adjacency, local |
| Bandwidth reservation | in the network, per hop | not in the network; a controller (Path Computation Element, PCE) keeps the books |
| Fast reroute | bypass tunnels, signaled | Topology Independent Loop-Free Alternate (TI-LFA), computed from the IGP |
| Extra protocol | RSVP | none (IS-IS or OSPF extensions) |

So is RSVP-TE obsolete? The people who wrote down the goals of segment routing didn't say so. Their objective was "not to replace existing source-routing and traffic-engineering mechanisms, but rather to complement them", for cases where signaling and path state in the core have to go ([RFC 7855 §1](https://www.rfc-editor.org/rfc/rfc7855.html#section-1)). The lesson's own view: RSVP-TE still fits where every hop must agree to a bandwidth booking before traffic flows. Where that isn't needed, SR with TI-LFA gives steering and fast repair with one protocol less, and a PCE can plan the bandwidth.

Running both at once, for example during a migration, has a trap of its own. RSVP-TE only knows its own bookings, so it sees the bandwidth that SR traffic uses as free and may place tunnels on top of it. RFC 8426 calls this the "dark bandwidth" problem ([RFC 8426 §1](https://www.rfc-editor.org/rfc/rfc8426.html#section-1)). It is the same blind spot as with plain IGP traffic earlier in this lesson.

```quiz
question: "What does a midpoint router keep for a steered path in segment routing, compared with RSVP-TE?"
choices:
  - text: "The same per-tunnel state, but signaled by the IGP instead of RSVP"
    why: "The IGP only advertises per-node and per-adjacency segments; nothing is kept per path."
  - text: "Nothing per path; it forwards on segments it already knows from the IGP"
    correct: true
    why: "The path is encoded in the segment list on the packet, so only the head-end knows the path exists."
  - text: "A bandwidth reservation, but no label"
    why: "SR reserves no bandwidth in the network at all; that is why a controller is used where reservations matter."
```

## What FRR can do

FRRouting (FRR) 10.4, which PYITE labs run, has **no RSVP-TE**. There is no RSVP daemon, and the Linux kernel has no RSVP signaling. FRR does have the IGP pieces TE needs (IS-IS and OSPF TE extensions), segment routing for IS-IS and OSPF, TI-LFA, and SR policies with the Path Computation Element Communication Protocol (PCEP) in its `pathd` daemon. So RSVP-TE is a reading here, and its successor is in labs, in the SR-MPLS track.

## Seen in a running lab

With no RSVP-TE in FRR, the closest lab is `mpls-isis-rlfa-failover`. It runs Remote Loop-Free Alternate (LFA) on an LDP ring:
another way for a Point of Local Repair to keep a pre-computed detour. Before any failure, `r1` holds a
backup for `h2`'s subnet next to the primary path:

```text
r1# show ip route 192.168.2.0/24
Routing entry for 192.168.2.0/24
  Known via "isis", distance 115, metric 20, best
...
  * 10.0.1.1, via eth1, label implicit-null, weight 1, backup 0
      b 10.0.6.0, via eth2, label 23/25, weight 1

r1# show mpls ldp binding 192.168.2.0/24
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 192.168.2.0/24       10.255.0.2      25          imp-null         yes
ipv4 192.168.2.0/24       10.255.0.4      25          25                no
ipv4 192.168.2.0/24       10.255.0.6      25          25                no
```

The backup (`b`) leaves the other way round the ring with two labels. `23` on top is `r6`'s label
for the loopback of `r4`, the router where the detour rejoins the normal path. `25` underneath is
`r4`'s own label for the prefix, learned over a targeted LDP session (the `10.255.0.4` row). That is
the facility-backup shape from this lesson: a tunnel label pushed on top of the label the merge
point expects. `r2` has the same kind of backup for the return path. A probe then sent 20 pings a
second from `h1` to `h2` while `labctl link mpls-isis-rlfa-failover r1:eth1 down` cut the `r1–r2`
link:

```text
h1$ ping -D -O -i 0.05 -c 400 192.168.2.10
...
[1796792081.103944] no answer yet for icmp_seq=153
...
400 packets transmitted, 399 received, 0.25% packet loss, time 21060ms
```

One reply lost, a gap of about 50 ms, because both routers next to the cut switched to a detour
they had already computed, without waiting for SPF.

In FRR 10.4 the backup is held by IS-IS and zebra, and the netlink code that programs the Linux kernel (zebra/rt_netlink.c) has no handling for backup next hops. IS-IS swaps the route onto its backup when the interface goes down (the function isis_route_switchover_nexthop in [isisd/isis_route.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_route.c)), and only then does the kernel change. This is read from the source, not measured.

IS-IS still reconverged on its own timers afterwards, but no traffic waited for it. An RSVP-TE
bypass tunnel buys the same thing, at the cost of signaling and state per tunnel.

## Reference

- [RFC 791](https://www.rfc-editor.org/rfc/rfc791.html): Internet Protocol, September 1981: the loose and strict source route options (Introduction)
- [RFC 7126 §4.3](https://www.rfc-editor.org/rfc/rfc7126.html#section-4.3): Filtering of IP-Optioned Packets, February 2014: the source route option's security implications, its widespread dropping (§4.3.4) and a default of drop (§4.3.5) (Introduction)
- [RFC 2702 §1–§2](https://www.rfc-editor.org/rfc/rfc2702.html): Requirements for Traffic Engineering over MPLS, Awduche, Malcolm, Agogbua, O'Dell and McManus of UUNET (MCI Worldcom), September 1999: shortest paths converging on links, the overlay model as a popular approach with virtual circuits rerouted off over-utilized resources, MPLS explicit LSPs giving most of the overlay's functions integrated and at lower cost (§3)
- [RFC 3209](https://www.rfc-editor.org/rfc/rfc3209.html): RSVP-TE, December 2001, extensions to RSVP for establishing LSPs that enable resource allocation along the path (§1, §1.2); Path and Resv objects (§4), ERO, RRO, label binding; path computation left out of scope (§1.1); the "Bad strict node" error (§4.3.4.1); the Hello extension, default hello_interval 5 ms, neighbor lost after 3.5 intervals (§5)
- [RFC 2205](https://www.rfc-editor.org/rfc/rfc2205.html): RSVP; admission control on the reservation (§1); soft state over unreliable datagrams (§2.3) and the suggested 30-second default refresh period (§3); the seven message types and their directions, teardown and errors (§2.4, §2.5, §3.1); refresh jitter between 0.5R and 1.5R, lifetime L ≥ (K + 0.5) × 1.5 × R with K = 3 (§3.7)
- [RFC 2961](https://www.rfc-editor.org/rfc/rfc2961.html): RSVP refresh reduction: Bundle, MESSAGE_ID and acknowledgments, summary refresh; teardowns are not retransmitted (§1)
- [RFC 4090](https://www.rfc-editor.org/rfc/rfc4090.html): fast reroute, May 2005; two methods already deployed (§1.1), facility and one-to-one backup (§3), label recording by the head-end (§5), PathErr "Tunnel locally repaired" (§6.5.1)
- [RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305.html#section-3): IS-IS TE sub-TLVs; unreserved bandwidth in bytes per second, eight priorities (§3.6)
- [RFC 8402](https://www.rfc-editor.org/rfc/rfc8402.html): segment routing architecture, July 2018
- [RFC 5286 §1](https://www.rfc-editor.org/rfc/rfc5286.html#section-1): loop-free alternates, why losses beyond tens of milliseconds matter to interactive traffic
- [FRR source isisd/isis_route.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_route.c): isis_route_switchover_nexthop, the IS-IS step that moves a route onto its backup
- L. Zhang, S. Deering, D. Estrin, S. Shenker and D. Zappala, [RSVP: A New Resource ReSerVation Protocol](https://zappala.byu.edu/pubs/rsvp.pdf), IEEE Network, September 1993: the original design, for multicast applications, and why it uses soft state
- [RFC 2208 §2.1](https://www.rfc-editor.org/rfc/rfc2208.html#section-2.1): RSVP applicability statement, September 1997, not for high-bandwidth backbones at the time
- [RFC 3468 §2–§5](https://www.rfc-editor.org/rfc/rfc3468.html#section-3): the MPLS working group's decision for RSVP-TE over constraint-based LDP, February 2003
- [RFC 5439 §2.3](https://www.rfc-editor.org/rfc/rfc5439.html#section-2.3): scaling of MPLS-TE core networks, February 2009, observed limits and the effect of refresh reduction
- P. L. Ventre and others, [Segment Routing: a Comprehensive Survey](https://arxiv.org/abs/1904.03471), 2020, section I-A: the origins of segment routing
- [RFC 7855 §1](https://www.rfc-editor.org/rfc/rfc7855.html#section-1): segment routing problem statement, May 2016, meant to complement existing traffic engineering
- [RFC 8426 §1](https://www.rfc-editor.org/rfc/rfc8426.html#section-1): RSVP-TE and SR on the same links, July 2018, the dark bandwidth problem

## Summary

- The interior routing protocol puts all traffic on the shortest path, even when it is full and a longer
  path is idle. Traffic engineering moves some of it on purpose.
- With RSVP-TE the head-end computes a path that meets the tunnel's constraints. Path messages carry the
  request downstream, and Resv messages bring labels and bandwidth bookings back upstream.
- The path calculation sees bookings, not real traffic. RSVP-TE steers well only when the traffic that
  matters is in tunnels and the bookings match the real rates.
- RSVP state is soft. It is refreshed about every 30 seconds and disappears by itself if refreshes stop,
  after 157.5 seconds with the suggested values.
- In facility backup, the router next to a failure pushes a bypass label on top of the label the merge
  point expects. One bypass can protect many tunnels.
- RSVP-TE's cost is state for every tunnel in every midpoint, and a burst of signaling after a failure.
- Segment routing puts the path in the packet as a list of segments, so midpoints keep nothing per path.
  It reserves no bandwidth in the network, so something else has to watch it.
- RSVP-TE still fits where every hop must agree to a booking. FRRouting (FRR) 10.4 has no RSVP-TE, but it runs
  segment routing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Traffic engineering (TE) | Putting some traffic, on purpose, on a path that isn't the shortest | Why steer traffic off the shortest path |
| Head-end and tail-end | The routers where a tunnel starts and ends; the head-end chooses the path | RSVP-TE: signal a path and reserve it |
| CSPF | Constrained Shortest Path First: SPF run after removing the links that don't meet the constraints | RSVP-TE: signal a path and reserve it |
| Explicit Route Object (ERO) | The list of hops a Path message must follow | RSVP-TE: signal a path and reserve it |
| Path and Resv | The message that asks for the tunnel downstream, and the one that answers upstream with labels | RSVP-TE: signal a path and reserve it |
| Unreserved bandwidth | What RSVP-TE hasn't booked on a link, whatever traffic is really flowing | CSPF sees bookings, not traffic |
| Soft state | State that disappears unless it is refreshed | Soft state: refresh, time out, tear down |
| Point of Local Repair (PLR) | The router next to a failure, which moves traffic to a path prepared in advance | Fast reroute with bypass tunnels |
| Bypass tunnel | A tunnel signaled in advance around a link or a router | Fast reroute with bypass tunnels |
| Merge point | The router where the bypass rejoins the protected tunnel | Fast reroute with bypass tunnels |
| Segment routing (SR) | Steering by a list of segments that the head-end pushes on the packet | What RSVP-TE costs, and what segment routing changed |
| Dark bandwidth | Bandwidth that SR traffic uses but RSVP-TE sees as free | What RSVP-TE costs, and what segment routing changed |

## Check your understanding

1. A head-end needs a tunnel of 4 Gbit/s that avoids links colored red. Which part of RSVP-TE uses the color, and which part of the network has to know the link colors?

   <details class="deeper"><summary>Answer</summary>

   CSPF on the head-end uses it: it prunes every red link and every link with less than 4 Gbit/s
   unreserved before running SPF. So every head-end must know every link's colors, which is why
   the IGP floods them (administrative group, sub-TLV 3). The midpoints only follow the ERO.

   </details>

2. A midpoint reboots. With RSVP-TE, which tunnels are affected and who re-signals them? With segment routing, what happens to the steered paths that crossed it?

   <details class="deeper"><summary>Answer</summary>

   With RSVP-TE every tunnel through it loses its state there. The router before it repairs onto a
   bypass if the tunnel is protected and tells the head-end, and each head-end signals a new path
   (make-before-break). With SR nothing was stored in the midpoint: once the IGP converges the
   other routers forward the same segments around it, unless the rebooted router was itself one of
   the segments in the list, in which case the head-end must change the list.

   </details>

3. Why is the bypass tunnel in facility backup able to protect many RSVP-TE tunnels at once?

   <details class="deeper"><summary>Answer</summary>

   The PLR keeps each tunnel's own label, the one the merge point expects, underneath and pushes
   the same bypass label on top for all of them. The bypass carries the packets without knowing
   which tunnel they belong to, so it needs no state per protected tunnel.

   </details>

4. Segment routing doesn't reserve bandwidth. Name two ways a provider can still make sure a steered path isn't overloaded.

   <details class="deeper"><summary>Answer</summary>

   A controller, the PCE, can keep the books: it knows what it has placed on each link and computes
   segment lists that fit. And the provider can watch the real link load and move or re-weight
   steered paths before a link fills, which uses what is actually flowing rather than bookings.

   </details>

## Where you'll see this

- `srmpls-reading-policies-and-flex-algo` and the `srmpls-traffic-engineering` labs: SR policies, segment lists, binding SIDs and steering Border Gateway Protocol (BGP) routes with colors, the SR way of doing TE.
- `srmpls-reading-fast-reroute` and `srmpls-ti-lfa-ti-lfa-basics`: TI-LFA, the SR replacement for bypass tunnels.
- `mpls-isis-rlfa-lfa-gap`: what fast reroute is for, measured on a ring, and the PLR idea that RSVP-TE facility backup also uses.
