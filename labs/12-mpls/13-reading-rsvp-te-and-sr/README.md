# RSVP-TE, and why segment routing replaced most of it

The Interior Gateway Protocol (IGP), Intermediate System to Intermediate System (IS-IS) or Open Shortest Path First (OSPF), sends every packet on the shortest path. That is simple, and on a busy network it is often wrong: the shortest path fills up while a slightly longer one sits idle. **Traffic engineering** (TE) is the art of putting some traffic on a path that is not the shortest, on purpose.

For about twenty years the Multiprotocol Label Switching (MPLS) tool for that was the Resource Reservation Protocol with Traffic Engineering extensions, **RSVP-TE** (Request for Comments (RFC) 3209). Today most new networks do it with **segment routing** (SR) instead. This reading explains how RSVP-TE works, what it is good at, what it costs, and why SR took over.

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

1. **The head-end computes the path.** The IGP's TE extensions (RFC 5305 for IS-IS) flood each link's capacity, its unreserved bandwidth and its administrative colours. The head-end runs **Constrained Shortest Path First (CSPF)**: SPF after removing every link that doesn't meet the tunnel's constraints, such as "needs 6 Gbit/s" or "avoid red links".
2. **Path messages go downstream.** The head-end sends an RSVP Path message towards the tail-end with an **Explicit Route Object (ERO)**, the list of hops to follow, and the bandwidth wanted. Each router checks it has the bandwidth, records the request and passes it on.
3. **Resv messages come back upstream.** The tail-end answers with a Resv message carrying a **Label object**: its label for this tunnel. Each router on the way back reserves the bandwidth, picks its own label for the tunnel, installs "swap my label for the downstream label" and sends its label upstream. When the Resv reaches the head-end, the tunnel is up.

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

<details class="deeper"><summary>Going deeper: what the IGP floods and what the RSVP messages carry</summary>

For CSPF to work, every head-end needs the same picture of every link. IS-IS carries it as sub-TLVs (Type-Length-Value fields) of the Extended IS Reachability TLV 22 (RFC 5305 §3):

| Sub-TLV | Name | Used for |
|---|---|---|
| 3 | Administrative group | the link's "colours", a 32-bit mask; constraints like "avoid red" |
| 9 | Maximum link bandwidth | the physical capacity |
| 10 | Maximum reservable bandwidth | how much RSVP may book, can be more than capacity (overbooking) |
| 11 | Unreserved bandwidth | eight values, one per priority 0–7: what is still free |
| 18 | TE default metric | a separate metric for TE paths, so TE can prefer, say, low latency while the IGP prefers capacity |

Each reservation changes sub-TLV 11 on every link it crosses, so in a busy RSVP-TE network bandwidth changes keep triggering new advertisements; how often a router re-floods them is up to the implementation.

The RSVP Path message (RFC 3209 §4) carries, among others: `SESSION` (tail-end address and tunnel ID), `SENDER_TEMPLATE` (head-end and LSP ID), the ERO, a `SENDER_TSPEC` with the bandwidth, a `LABEL_REQUEST`, and a `SESSION_ATTRIBUTE` with **setup and hold priorities** (0 is highest). A new tunnel with a better setup priority than an existing tunnel's hold priority may **preempt** it, taking its bandwidth. The Resv carries the `LABEL` and a `RECORD_ROUTE` object listing the hops actually used.

When a tunnel's path must change, RSVP-TE does **make-before-break**: it signals the new path with the same `SESSION` but a new LSP ID, in the Shared Explicit reservation style so both paths can share bandwidth on common links without counting it twice, moves traffic, then tears down the old one (RFC 3209 §2.5).

</details>

```show
title: "Signalling an RSVP-TE tunnel r1 → r3 → r4 → r5 for 6 Gbit/s"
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
  - caption: "r1 runs CSPF: r1–r2 hasn't 6 Gbit/s left, so the constrained shortest path is r1–r3–r4–r5. It sends a Path message with ERO {r3, r4, r5} and 6 Gbit/s."
    send:
      - {from: r1, to: r3, label: "Path ERO r3,r4,r5 6G", color: "#1c7ed6", pdu: {proto: RSVP Path, session: "tunnel r1 → r5", ERO: "r3, r4, r5", bandwidth: 6 Gbit/s, label request: "yes"}, tag: [ERO, bandwidth]}
  - caption: r3 and r4 each check they can give 6 Gbit/s, keep a record of the request (the path state) and pass Path on along the ERO.
    send:
      - {path: [r3, r4, r5], label: "Path 6G", color: "#1c7ed6", pdu: {proto: RSVP Path, ERO: "r4, r5 (then r5)", bandwidth: 6 Gbit/s}}
  - caption: r5, the tail-end, answers with Resv and label 3, implicit null, asking r4 to pop.
    send:
      - {from: r5, to: r4, label: "Resv label 3", color: "#2b8a3e", pdu: {proto: RSVP Resv, label: "3 (implicit null)", bandwidth: 6 Gbit/s}}
    tables: {"tunnel state per router": {set: [[r5, "—", "3 (implicit null)", "—"], [r4, "6G", "—", "pop"]]}}
  - caption: r4 reserves 6 Gbit/s towards r5, picks label 300 for the tunnel and sends it upstream. r3 does the same with label 200.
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

RSVP is a **soft-state** protocol: every router forgets a tunnel unless Path and Resv messages for it are refreshed; RFC 2205 §3 suggests a default refresh period of 30 seconds. That is how stale reservations disappear by themselves, and it is also a steady cost: a midpoint carrying 10,000 tunnels refreshes 10,000 Path and Resv states, which is why RFC 2961 added refresh reduction.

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

## Fast reroute with bypass tunnels

RSVP-TE brought fast reroute to MPLS long before loop-free alternates were widespread (RFC 4090). In **facility backup**, each router along a protected tunnel, a Point of Local Repair (PLR), pre-signals a **bypass tunnel** around its next link or next router. When the link fails, the PLR pushes the bypass tunnel's label **on top of** the label the next-next hop expects, and the packet rejoins the original tunnel downstream. The head-end is told afterwards and re-signals a new path at leisure.

Why "on top of"? The PLR doesn't know where the bypass will rejoin in label terms unless it knows the label the *merge point* expects for this tunnel, which it learns from the record route object, where each hop can record its label. One bypass tunnel can therefore protect every tunnel that crosses the same link: the PLR keeps each tunnel's own inner label and only adds the bypass label on top. RFC 4090 also defines **one-to-one backup**, a separate detour per protected tunnel, which needs state per protected tunnel.

```show
title: "Facility backup: r3 protects its link to r4 with a bypass through r6"
text: The bypass tunnel was signalled in advance. When r3–r4 fails, r3 repairs locally as soon as it detects the failure, without waiting for the head-end.
simplifies: One protected tunnel; the bypass's own signalling and the head-end's re-optimisation are not shown.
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
  - caption: r3 tells r1 with a PathErr. r1 computes and signals a new path, and moves traffic over to it without a loss (make-before-break).
    send:
      - {from: r3, to: r1, label: "PathErr: protected", color: "#1c7ed6", pdu: {proto: RSVP PathErr, error: "tunnel locally repaired", PLR: r3}}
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

## What RSVP-TE costs, and what segment routing changed

RSVP-TE works, and large networks ran it for two decades. Its cost is **state**:

- Every midpoint keeps Path and Resv state, a label and a reservation **per tunnel**. A full mesh of tunnels between 200 Provider Edge (PE) routers is 39,800 tunnels, and a core router in the middle may carry thousands of them.
- That state is refreshed continuously, and every failure sets off a burst of PathErr and re-signalling across the network.
- Operations are hard: bandwidth figures that drift from the real traffic, tunnels that won't come up because one midpoint is full, and a second protocol to troubleshoot next to the IGP.

**Segment routing** (RFC 8402) keeps the steering and drops the state. The IGP itself advertises a label for every router (a Node or Prefix Segment Identifier, SID) and every adjacency (an Adjacency SID). A head-end steers a packet by pushing a **list of segments**, "go to `r3`, then to `r5`", and every router forwards on the top one with entries it already has from the IGP. No signalling, no per-tunnel state in the middle.

```show
title: "The same path with segment routing: no signalling, no midpoint state"
text: r1 steers flow B through r3 by pushing two segments. Nothing is signalled to r3 or r4.
simplifies: Node SIDs from a global block 16000 + node number; Penultimate Hop Popping as default.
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
| Path set up by | Path/Resv signalling at every hop | the head-end pushing a segment list |
| State in midpoints | per tunnel | none per path, only per node and adjacency |
| Labels | per tunnel, per hop | one per node, global; one per adjacency, local |
| Bandwidth reservation | in the network, per hop | not in the network; a controller (Path Computation Element, PCE) keeps the books |
| Fast reroute | bypass tunnels, signalled | Topology Independent Loop-Free Alternate (TI-LFA), computed from the IGP |
| Extra protocol | RSVP | none (IS-IS or OSPF extensions) |

RSVP-TE still has a place where a hard per-hop bandwidth guarantee matters more than simplicity, for example some long-haul and mobile transport networks, and in networks that run it well already. For new designs, SR with TI-LFA and, where bandwidth must be planned, a PCE has become the default.

```quiz
question: "What does a midpoint router keep for a steered path in segment routing, compared with RSVP-TE?"
choices:
  - text: "The same per-tunnel state, but signalled by the IGP instead of RSVP"
    why: "The IGP only advertises per-node and per-adjacency segments; nothing is kept per path."
  - text: "Nothing per path; it forwards on segments it already knows from the IGP"
    correct: true
    why: "The path is encoded in the segment list on the packet, so only the head-end knows the path exists."
  - text: "A bandwidth reservation, but no label"
    why: "SR reserves no bandwidth in the network at all; that is why a controller is used where reservations matter."
```

## What FRR can do

FRRouting (FRR) 10.4, which PYITE labs run, has **no RSVP-TE**. There is no RSVP daemon, and Linux has no RSVP either. FRR does have the IGP pieces TE needs (IS-IS and OSPF TE extensions), segment routing for IS-IS and OSPF, TI-LFA, and SR policies with the Path Computation Element Communication Protocol (PCEP) in its `pathd` daemon. So RSVP-TE is a reading here, and its successor is in labs, in the SR-MPLS track.

## Reference

- [RFC 3209](https://www.rfc-editor.org/rfc/rfc3209): RSVP-TE, Path and Resv objects (§4), ERO, RRO, label binding
- [RFC 2205 §3](https://www.rfc-editor.org/rfc/rfc2205#section-3): RSVP soft state; suggested 30-second default refresh period
- [RFC 2961](https://www.rfc-editor.org/rfc/rfc2961): RSVP refresh reduction
- [RFC 4090](https://www.rfc-editor.org/rfc/rfc4090): fast reroute, facility and one-to-one backup
- [RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305#section-3): IS-IS TE sub-TLVs
- [RFC 8402](https://www.rfc-editor.org/rfc/rfc8402): segment routing architecture

## Check your understanding

1. A head-end needs a tunnel of 4 Gbit/s that avoids links coloured red. Which part of RSVP-TE uses the colour, and which part of the network has to know the link colours?
2. A midpoint reboots. With RSVP-TE, which tunnels are affected and who re-signals them? With segment routing, what happens to the steered paths that crossed it?
3. Why is the bypass tunnel in facility backup able to protect many RSVP-TE tunnels at once?
4. Segment routing doesn't reserve bandwidth. Name two ways a provider can still make sure a steered path isn't overloaded.

## Where you'll see this

- `srmpls-reading-policies-and-flex-algo` and the `srmpls-traffic-engineering` labs: SR policies, segment lists, binding SIDs and steering Border Gateway Protocol (BGP) routes with colours, the SR way of doing TE.
- `srmpls-reading-fast-reroute` and `srmpls-ti-lfa-ti-lfa-basics`: TI-LFA, the SR replacement for bypass tunnels.
- `mpls-isis-rlfa-lfa-gap`: what fast reroute is for, measured on a ring, and the PLR idea that RSVP-TE facility backup also uses.
