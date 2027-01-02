# iBGP, route reflection, and best-path selection

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the protocol separately run networks use to
tell each other which addresses they can reach. Every route carries the list of networks it has
crossed, and each network applies its own policy to what it hears. The BGP basics lesson,
`bgp-primer`, and the first lab, `bgp-ebgp-fundamentals-fsm-session`, tell its story.

**The problem inside one network.** Between networks, BGP runs as external BGP (eBGP), and that
brings routes to the edge of your network. Each network is an Autonomous System (AS). Once a route
arrives at one border router, every other router inside your AS needs three things. It must learn
the route, check that it can actually reach the exit, and pick the same winner when there are
several exits. This lesson explains the two mechanisms that make an AS behave as one coherent
network: **internal BGP (iBGP)** with **route reflection**, and the **BGP best-path decision
process**.

**Why route reflection exists.** The full mesh is as old as BGP. The first specification, Request
for Comments (RFC) 1105 (1989), already said that a network's BGP routers must all have direct
sessions with each other, forming a complete graph. That was fine with a handful of border routers.
By June 1996, when Bates and Chandra of Cisco published route reflection as RFC 1966, many networks
ran a large number of internal BGP speakers. Their introduction counts the sessions and gives the
verdict: with limited bandwidth and router processing power, n × (n − 1) / 2 sessions does not
scale.

Other fixes already existed. A route server had been proposed in 1995 (RFC 1863), and
confederations, which split one AS into sub-ASes, came out the same month as RFC 1965. Bates and
Chandra set three rules for theirs, drawn from running a very large network with many external
connections. The second one, no change of topology or AS, was aimed at the management cost of
confederations. Today's version is RFC 4456 (2006).

**Where this lesson fits.** It follows the eBGP fundamentals labs and the reading
`bgp-reading-sessions-and-ribs`. It is the reading behind two series: the iBGP and route
reflection labs (`bgp-ibgp-route-reflection-next-hop-self`,
`bgp-ibgp-route-reflection-route-reflection`) and the best-path labs
(`bgp-best-path-decision-localpref`, `bgp-best-path-as-path-prepending`,
`bgp-best-path-med-comparison`). Routing policy and communities come next, in
`bgp-reading-policy-and-communities`.

## Before you start

This reading assumes the reading on BGP sessions and Routing Information Bases (RIBs) (bgp-reading-sessions-and-ribs). You should know that BGP routers exchange routes in UPDATE messages over a session, that a route carries path attributes such as AS_PATH and NEXT_HOP, and that import and export policy decide which routes a router accepts and sends. You also need the basic idea of an interior routing protocol: every router learns the internal links and computes a lowest-cost path.

## Why iBGP rides on top of an IGP

An Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) or Intermediate System
to Intermediate System (IS-IS) is built to react fast when any of hundreds of internal links
changes. It is not built to carry a million Internet prefixes. BGP is built for policy and scale,
not for tracking the internal topology link by link.

Production networks therefore split the job in two:

- **IGP (underlay):** carries only internal router loopbacks and internal infrastructure links,
  calculating the shortest path between any two routers inside the AS.
- **iBGP (overlay):** peers between those `/32` (or `/128`) **loopback addresses** to carry
  external customer and Internet prefixes across the AS.

A loopback address doesn't belong to any one physical link. So when iBGP peers between loopbacks,
a single link failure doesn't tear down its Transmission Control Protocol (TCP) session, as long as
the IGP finds another path to the loopback. You must still configure the loopback as the TCP
source address (`update-source`). Otherwise the router puts its outgoing interface's Internet
Protocol (IP) address on the TCP Synchronize (SYN), and the peer rejects the session.

Step through why the loopback matters when a link fails:

```show
title: An iBGP session between loopbacks survives a link failure
text: Step through pe1 and pe3 peering between their loopbacks across two possible paths.
simplifies: Four routers in one AS; the IGP's own Hellos and the TCP details are left out, and reconvergence is drawn as a single step.
stage:
  nodes:
    pe1: {at: [40, 130], label: "lo 10.255.0.1"}
    p1: {at: [250, 30]}
    p2: {at: [250, 230]}
    pe3: {at: [460, 130], label: "lo 10.255.0.3"}
  links: [{pe1-p1: cost 10}, {p1-pe3: cost 10}, {pe1-p2: cost 20}, {p2-pe3: cost 20}]
tables:
  "pe1: IGP route to 10.255.0.3":
    columns: [via, cost]
    rows:
      - [p1, "20"]
simulate:
  - caption: The IGP gives pe1 a route to pe3's loopback through p1, the cheaper side. The iBGP session's packets, source 10.255.0.1 and destination 10.255.0.3, follow it.
    send: [{path: [pe1, p1, pe3], label: "iBGP KEEPALIVE", color: "#1c7ed6"}]
    ports: {pe1:p1: {text: "iBGP up", tone: ok}}
  - caption: The pe1–p1 link fails. The loopback addresses don't live on that link, so they don't go away.
    links: {pe1:p1: down}
    ports: {pe1:p1: null}
  - caption: The IGP reconverges through p2 before BGP's hold time runs out. The session's next KEEPALIVE simply takes the new path, and the session never drops.
    send: [{path: [pe1, p2, pe3], label: "iBGP KEEPALIVE", color: "#1c7ed6"}]
    ports: {pe1:p2: {text: "iBGP still up", tone: ok}}
    tables: {"pe1: IGP route to 10.255.0.3": {set: [[p2, "40"]], del: [p1]}}
```

```quiz
question: "pe1 and pe3 peer over iBGP between their loopbacks. The pe1–p1 link fails, but pe1 also reaches pe3 through p2. What happens to the session?"
choices:
  - text: "It drops, because its packets were using the pe1–p1 link"
    why: "The packets were, but the session is between loopbacks. As soon as the IGP moves the route to p2, the same TCP connection carries on."
  - text: "It stays up, because the IGP finds the other path to the loopback before the hold time runs out"
    correct: true
    why: "That's the reason iBGP peers between loopbacks: the addresses don't depend on any one link."
  - text: "It stays up only if `next-hop-self` is configured"
    why: "next-hop-self changes the NEXT_HOP of routes. It has nothing to do with keeping the session itself alive."
```

## The NEXT_HOP preservation rule and next-hop-self

Take border router `pe1`. It learns the prefix `172.16.1.1/32` over eBGP from a customer, `ce1` at
`172.31.1.1`. Then it advertises the prefix to an internal peer (`rr1` or `pe3`). RFC 4271
§5.1.3 says `pe1` **does not change `NEXT_HOP`** when it does. The update
crosses the AS still carrying `NEXT_HOP = 172.31.1.1`.

Before any BGP route can enter best-path selection, RFC 4271 §9.1.2.1 (Phase 2) requires that the
router's routing table have a valid route to `NEXT_HOP`. Because external customer `/31` links are
usually **not** advertised into the IGP, `rr1` and `pe3` have no route to `172.31.1.1`. They mark
the BGP path **`inaccessible`** (invalid) and refuse to install or advertise it.

```mermaid
flowchart LR
  CE1["ce1<br/>172.31.1.1"] -->|"eBGP: NH=172.31.1.1"| PE1["pe1<br/>lo 10.255.0.1"]
  PE1 -->|"without next-hop-self:<br/>NH=172.31.1.1 (unreachable)"| PE3["pe3"]
  PE1 -->|"with next-hop-self:<br/>NH=10.255.0.1 (in IGP)"| PE3
```

Operators fix this with **`next-hop-self`** on edge routers facing iBGP. `pe1` rewrites `NEXT_HOP`
to its own iBGP loopback (`10.255.0.1`), which is already in the IGP on every router. When `pe3`
installs `172.16.1.1/32` via `10.255.0.1`, it performs a **recursive lookup** in the IGP to find
the physical next hop (`pe2`) and forwards packets across the shortest internal path.

Why keep an address that so often has to be rewritten? Because it names the *exit*. When routes tie on policy, every router in the AS compares its own IGP cost to the next-hop address,
which is step 7 of the decision process below. That works only if the address still identifies the
border router or the customer behind it.

A border router writing its own loopback keeps that
property, because it *is* the exit. A router in the middle doing the same would
erase the difference between two exits. (The RFCs don't give this as the reason the next hop is
kept; the link between the two is this lesson's own reasoning.)

<details class="deeper"><summary>Going deeper: how the next hop got a use inside an AS</summary>

In BGP version 3
(1991), the next hop had meaning only on external links
([RFC 1267 §5](https://www.rfc-editor.org/rfc/rfc1267.html#section-5)), though it was already passed on unmodified between internal
speakers. BGP version 4 (1995) gave the internal copy a use: a router that receives it over an internal link may forward packets to that
address ([RFC 1771 §5.1.3](https://www.rfc-editor.org/rfc/rfc1771.html#section-5.1.3)).

</details>

<details class="deeper"><summary>Going deeper: recursive resolution, and why the IGP must not carry Internet routes</summary>

**Recursion step by step.** pe3's route for `172.16.1.1/32` says "next hop 10.255.0.1". That address
isn't on any of pe3's interfaces, so pe3 looks it up again in its routing table. It finds the IGP
route `10.255.0.1/32 via pe2`, and uses pe2's address and interface to forward. The forwarding
table ends up with `172.16.1.1/32 → pe2`, but the router remembers the dependency. If the IGP path
to 10.255.0.1 changes, every BGP route resolved through it is re-pointed in one step, with no BGP
message needed.

FRR tracks this per next hop, not per prefix (zebra next-hop tracking). So the work after an IGP
change grows with the number of next hops, not the number of BGP prefixes. How long the forwarding
table takes to follow depends on the platform. A hierarchical Forwarding Information Base (FIB),
the mechanism the BGP Prefix Independent Convergence draft describes, updates one shared next-hop
entry. A flat FIB rewrites every prefix that used it.

**Why not just redistribute BGP into the IGP?** The IGP floods every route to every router and runs
the shortest-path calculation over the whole topology on every change. A million external prefixes
in OSPF or IS-IS would make every link flap a network-wide recomputation and would carry none of
BGP's attributes or policy.

Keeping the IGP small (loopbacks and internal links only) keeps it
fast, and that speed is what makes iBGP over loopbacks safe. Using the IGP to carry
BGP's routes has been tried: a 2006 report on running BGP-4 lists it as an attempted way around the
full mesh, and calls it non-practical ([RFC 4277 §9](https://www.rfc-editor.org/rfc/rfc4277.html#section-9)).

**A rule from an older design.** RFC 1771 §3 warned that the interior routers of a transit AS must
have the transit information before the BGP speakers announce transit to other ASes, back when
the IGP was expected to carry external routes to routers that didn't run BGP. Some implementations
enforced this as a **synchronization** rule: don't use or advertise an iBGP route until the IGP also
carries it.

RFC 4271 no longer contains that warning. Where every router on the forwarding path
either runs BGP or forwards by labels (a **BGP-free core**, as in the Multiprotocol Label Switching
(MPLS) modules), the rule has no job to do.

**What "inaccessible" looks like.** FRR prints `inaccessible` next to the next hop in the path
detail and leaves out the `*` valid flag; SR Linux shows the route without its valid (`*`) and used
(`u`) flags. Either way the route stays in the table, so the moment the next hop becomes reachable
it becomes a candidate again with no new `UPDATE`.

</details>

```show
title: next-hop-self turns an unreachable next hop into a loopback
text: Step through 172.16.1.1/32 crossing the AS, first without and then with next-hop-self.
simplifies: rr1 is left out so the route goes straight from pe1 to pe3; the IGP is assumed to carry the loopbacks but not the ce1–pe1 link.
stage:
  nodes:
    ce1: {at: [40, 130], label: "172.31.1.1"}
    pe1: {at: [200, 130], label: "lo 10.255.0.1"}
    pe2: {at: [360, 130]}
    pe3: {at: [520, 130]}
  links: [{ce1-pe1: eBGP}, pe1-pe2, pe2-pe3]
tables:
  "pe3: 172.16.1.1/32":
    columns: [NEXT_HOP, status]
    rows: []
simulate:
  - caption: ce1 announces 172.16.1.1/32 over eBGP with NEXT_HOP 172.31.1.1, its own address.
    send: [{from: ce1, to: pe1, label: "NH 172.31.1.1", color: "#2b8a3e"}]
  - caption: pe1 sends it over iBGP and leaves NEXT_HOP unchanged. pe3 has no route to 172.31.1.1, so the path fails the next-hop check before best-path even starts.
    send: [{path: [pe1, pe2, pe3], label: "iBGP NH 172.31.1.1", color: "#2b8a3e"}]
    tables: {"pe3: 172.16.1.1/32": {set: [["172.31.1.1", inaccessible]]}}
  - caption: With next-hop-self, pe1 writes its loopback 10.255.0.1 instead. The IGP carries that, so the path is valid.
    ports: {pe1:pe2: {text: next-hop-self, tone: ok}}
    send: [{path: [pe1, pe2, pe3], label: "iBGP NH 10.255.0.1", color: "#2b8a3e"}]
    tables: {"pe3: 172.16.1.1/32": {set: [["10.255.0.1", "valid, best"]]}}
  - caption: A packet for 172.16.1.1 arrives at pe3. A recursive lookup turns 10.255.0.1 into the IGP next hop pe2, and the packet crosses the AS to pe1 and on to ce1.
    send: [{path: [pe3, pe2, pe1, ce1], label: "dst 172.16.1.1", color: "#e8590c"}]
```

```quiz
question: "Without next-hop-self, pe3 receives 172.16.1.1/32 with NEXT_HOP 172.31.1.1, an address only pe1 knows. What does pe3 do with the route?"
choices:
  - text: "Installs it and forwards packets to pe1, the router that sent it"
    why: "BGP forwards toward NEXT_HOP, not toward the iBGP peer that sent the update. pe3 has no route to 172.31.1.1, so it can't forward."
  - text: "Keeps it but marks it inaccessible, so it never enters best-path"
    correct: true
    why: "RFC 4271 requires a reachable NEXT_HOP before a path can be chosen. The path stays in the table, unused and not advertised."
  - text: "Drops the session with pe1 because the update is invalid"
    why: "An unresolvable NEXT_HOP is normal and harmless to the session; only that path is unusable."
```

## iBGP split horizon and Route Reflection

Outside your AS, `AS_PATH` stops routing loops: if your Autonomous System Number (ASN) comes back
to you, you drop the route. Inside your AS, every router has the **same** ASN, so `AS_PATH` never
grows across iBGP hops. To
prevent internal loops, RFC 4271 §9.2 imposes the **iBGP split-horizon rule**:

> A router **never** re-advertises a route learned from one iBGP peer to another iBGP peer.

That rule guarantees loop freedom, but it forces every iBGP router to peer directly with every
other iBGP router: a **full mesh** of `n × (n - 1) / 2` sessions. Four routers need 6 sessions;
20 routers need 190; 100 routers need 4,950. Adding the 100th router means editing the 99 that are
already there.

The rule and the mesh are two halves of one design. The 1990 specification, BGP version 2, gives the
reason in one sentence: a route heard over an internal link isn't passed over another internal link
because all the BGP speakers in an AS form a completely connected graph
([RFC 1163 §9](https://www.rfc-editor.org/rfc/rfc1163.html#section-9)). Everyone has already heard the route from the
router that learned it, so a relay would only repeat it.

Take away the mesh and keep the rule, and
some routers never hear the route at all. Take away the rule as well, and something else has to stop
the loops. Everything in the rest of this section follows from that second choice.

Route reflection (1996) was designed to replace the mesh under three rules. It had to be simple to
configure and understand. A network had to be able to move off its full mesh without changing its
topology or its AS. And routers that didn't support it had to stay in the AS without losing any
routes. **A few routers relay internal routes to the rest, and the others keep running plain
iBGP.** That is why, below, only the reflector knows who its clients are. The Introduction tells
how it came about.

```show
title: Adding a fifth router, with and without a reflector
text: Step through one AS growing from four routers to five, first as a full mesh and then with r1 as a route reflector.
simplifies: Each line is one iBGP session; the physical links, the IGP and the routes themselves are not shown.
stage:
  nodes:
    r1: {at: [300, 30], label: "r1 (reflector later)"}
    r2: {at: [540, 150]}
    r3: {at: [440, 300]}
    r4: {at: [160, 300]}
    r5: {at: [60, 150], label: new router}
  links: [r1-r2, r1-r3, r1-r4, r2-r3, r2-r4, r3-r4, r5-r1, r5-r2, r5-r3, r5-r4]
start:
  links: {r5:r1: none, r5:r2: none, r5:r3: none, r5:r4: none}
tables:
  "iBGP sessions":
    columns: [design, routers, sessions, to add one router]
    rows:
      - [full mesh, "4", "6", "-"]
simulate:
  - caption: Four routers in a full mesh need 4 × 3 / 2 = 6 sessions, each configured at both ends.
  - caption: r5 joins. It needs a session to each of the four, so every existing router is reconfigured. Five routers need 10 sessions; 100 would need 4,950.
    links: {r5:r1: up, r5:r2: up, r5:r3: up, r5:r4: up}
    tables: {"iBGP sessions": {set: [[full mesh, "5", "10", "edit all 4 others"]]}}
  - caption: With route reflection, r1 relays routes between the others, and each router keeps only its session to r1. Five routers need 4 sessions.
    links: {r2:r3: none, r2:r4: none, r3:r4: none, r5:r2: none, r5:r3: none, r5:r4: none}
    tables: {"iBGP sessions": {set: [[route reflector, "5", "4", "edit r1 only"]]}}
  - caption: Adding a router now means one session, configured on the new router and on r1. RFC 1966 published this in June 1996; RFC 4456 is today's version.
    send: [{from: r5, to: r1, label: "UPDATE", color: "#2b8a3e"}, {from: r1, to: r3, label: reflected, color: "#2b8a3e", at: 0.6}]
```

**Route Reflection (RFC 4456)** breaks the quadratic mesh by designating one or more routers as
**Route Reflectors (RRs)** and grouping other routers as **clients**. Only the RR knows who is a
client; clients run plain iBGP with zero special configuration.

| Route learned from | RR advertises / reflects to (RFC 4456 §6; the eBGP cases follow normal BGP rules) |
|---|---|
| **eBGP peer** | All clients, all non-clients, all eBGP peers |
| **RR client** | All **other** clients, all non-clients, all eBGP peers |
| **Non-client iBGP peer** | All **clients** and all eBGP peers (**never** another non-client) |

Because non-clients still cannot relay to other non-clients, multiple RRs in the backbone form a
small full mesh (or hierarchy) among themselves while each edge router peers only with its RRs.

<details class="deeper"><summary>Going deeper: designing with route reflectors, and their side effects</summary>

**Redundancy.** A client can peer with two reflectors, so losing one costs nothing. The two
can share one **cluster ID**: a reflector then discards routes from other reflectors in the same
cluster (RFC 4456 §7), so each holds fewer copies. Or they can use different ones, and each keeps
the other's copy.

**Path hiding.** A reflector advertises only its *own* best path for each prefix (RFC 4456 §11). If a prefix is
reachable through pe1 and pe2, clients hear only the one the reflector picked. Two consequences
follow:

- **Hot-potato routing is decided at the reflector.** The reflector chooses the exit nearest to
  *itself* in IGP cost, not nearest to each client, so a client may be sent across the country to
  an exit when another one was next door. RFC 9107 (BGP Optimal Route Reflection) lets a reflector
  run best path from each client's point of view.
- **Slower failover.** When the chosen exit fails, clients have no backup path until the reflector
  withdraws and re-advertises. Advertisement of Multiple Paths (ADD-PATH, RFC 7911) fixes that by letting the reflector send several
  paths per prefix; `bgp-convergence-add-path` builds it.

**Out-of-band reflectors.** A reflector is not supposed to change `NEXT_HOP` (RFC 4456 §10), so
packets never need to pass through it. This lesson's own reading of that rule: a reflector can run
as a virtual machine or server that isn't on the forwarding path at all.

**The alternative: confederations.** RFC 5065 splits one AS into member sub-ASes that run eBGP-like
sessions between them. A route crossing a sub-AS border gets the sub-AS number added in a special
`AS_CONFED_SEQUENCE` segment, so normal `AS_PATH` loop detection works inside the AS again; the
segment is stripped before the route leaves for the outside world. Confederations need no new
attributes, but every router must be configured with the sub-AS layout.

**What separates the two.** Paul Traina based confederations on an idea from the Inter-Domain Routing
Protocol (IDRP), an International Organization for Standardization (ISO) standard (RFC 1965). The aim was more
than fewer sessions: if each region is its own sub-AS, say, policy can match on the regions a route
crossed.

The price is compatibility. Every BGP speaker in the confederation must understand the new
path segments, and one that doesn't answers with a Malformed AS_PATH error
([RFC 5065 §2 and §6](https://www.rfc-editor.org/rfc/rfc5065.html#section-6)). A reflector's clients need nothing new. Both
designs hide some paths from some routers, so both can cause the route oscillation described under
MED below. The third idea, the 1995 route server, was declared historic in 2005, because no
implementations of it existed (RFC 4223).

</details>

```show
title: What a route reflector passes on, and to whom
text: Step through rr1 handling a route from a client and a route from a non-client.
simplifies: Every session is already up and every route passes policy; the IGP and NEXT_HOP are not shown.
stage:
  nodes:
    pe1: {at: [40, 60], label: client}
    pe3: {at: [40, 240], label: client}
    rr1: {at: [250, 150], label: "route reflector"}
    rr2: {at: [460, 60], label: non-client}
    pe9: {at: [460, 240], label: non-client}
  links: [pe1-rr1, pe3-rr1, rr1-rr2, rr1-pe9]
simulate:
  - caption: Client pe1 sends rr1 a route it learned over eBGP.
    send: [{from: pe1, to: rr1, label: "UPDATE from client", color: "#2b8a3e"}]
  - caption: A route from a client goes to every other client and every non-client. pe3, rr2 and pe9 all get it, with no full mesh needed.
    send:
      - {from: rr1, to: pe3, label: reflected, color: "#2b8a3e"}
      - {from: rr1, to: rr2, label: reflected, color: "#2b8a3e"}
      - {from: rr1, to: pe9, label: reflected, color: "#2b8a3e"}
  - caption: Now non-client rr2 sends rr1 a route. rr1 reflects it to its clients, pe1 and pe3.
    send:
      - {from: rr2, to: rr1, label: "UPDATE from non-client", color: "#1c7ed6"}
      - {from: rr1, to: pe1, label: reflected, color: "#1c7ed6", at: 0.7}
      - {from: rr1, to: pe3, label: reflected, color: "#1c7ed6", at: 0.7}
  - caption: But not to pe9, another non-client. Between non-clients the normal iBGP rule still applies, so rr2 and pe9 need their own session.
    send: [{from: rr1, to: pe9, label: "route from rr2", color: "#c92a2a", drop: "non-client to non-client"}]
```

```quiz
question: "rr1 is a route reflector. A route arrives from rr2, a non-client. Which of rr1's peers get it?"
choices:
  - text: "Every iBGP peer, clients and non-clients"
    why: "Only routes from clients (or eBGP) go to non-clients. Non-client to non-client is still blocked by the normal iBGP rule."
  - text: "Only rr1's clients (and any eBGP peers)"
    correct: true
    why: "RFC 4456 §6: routes from non-clients are reflected to clients only. That's why the reflectors themselves form a full mesh."
  - text: "Nobody, because rr2 is not a client"
    why: "Clients would then miss every route that enters through another reflector. rr1 does reflect it, but only to its clients."
```

### Stopping loops in a reflected topology

Relaxing split horizon creates a loop risk whenever multiple RRs peer with each other. RFC 4456 §8
adds two **optional, non-transitive** path attributes during reflection (and strips both at eBGP
borders):

- **`ORIGINATOR_ID` (Attribute Type `9`):** A 4-byte field set by the *first* RR to the 32-bit
  BGP Identifier (router ID) of the internal router that originated or injected the route into the
  AS. It is never overwritten by subsequent RRs. If a router receives a route whose `ORIGINATOR_ID`
  matches its own router ID, it discards it.
- **`CLUSTER_LIST` (Attribute Type `10`):** A list of 4-byte `CLUSTER_ID`s (by default, each RR's
  router ID). Every RR prepends its own `CLUSTER_ID` when reflecting a route. If an RR sees its
  own `CLUSTER_ID` already in the list, it discards the route.

On the wire, each path attribute starts with the same three-byte header (RFC 4271 §4.3): a flags
byte, a type code and a length. The flags' top four bits are **O**ptional, **T**ransitive,
**P**artial and **E**xtended length. Both reflection attributes are optional and non-transitive,
so their flags byte is `0x80`. Here is a capture from `bgp-ibgp-route-reflection-route-reflection`.
It caught `rr1` (cluster ID `10.255.0.10`) reflecting `pe3`'s route back to `pe3` itself, with these
two attributes:

```figure
type: header
title: "ORIGINATOR_ID and CLUSTER_LIST as rr1 reflected pe3's route"
note: "Layout from RFC 4271 §4.3 and RFC 4456 §8."
fields:
  - {name: Flags, bits: 8, value: "0x80", about: "Optional, not transitive, not partial, 1-byte length"}
  - {name: Type, bits: 8, value: 9, about: "ORIGINATOR_ID"}
  - {name: Length, bits: 8, value: 4}
  - {name: Originator ID, bits: 32, value: "10.255.0.3", highlight: true, about: "pe3's router ID: pe3 sees itself and ignores the route"}
  - {name: Flags, bits: 8, value: "0x80"}
  - {name: Type, bits: 8, value: 10, about: "CLUSTER_LIST"}
  - {name: Length, bits: 8, value: 4, about: "4 bytes per cluster ID: one reflection so far"}
  - {name: Cluster ID, bits: 32, value: "10.255.0.10", about: "rr1's cluster ID, prepended as it reflected the route"}
```

That route goes nowhere: `pe3` finds its own router ID in `ORIGINATOR_ID` and ignores it, and
`show bgp` on `pe3` still lists one path, from its customer.

```show
title: ORIGINATOR_ID and CLUSTER_LIST stop a reflection loop
text: Step through pe1's route bouncing between two route reflectors.
simplifies: Both reflectors use their router ID as the CLUSTER_ID; normal best-path would also stop some of these copies earlier.
stage:
  nodes:
    pe1: {at: [250, 240], label: "id 10.255.0.1"}
    rr1: {at: [60, 60], label: "cluster 10.255.0.11"}
    rr2: {at: [440, 60], label: "cluster 10.255.0.12"}
  links: [pe1-rr1, pe1-rr2, rr1-rr2]
simulate:
  - caption: Client pe1 sends its route to rr1.
    send: [{from: pe1, to: rr1, label: UPDATE, color: "#2b8a3e"}]
  - caption: rr1 reflects it to rr2, adding ORIGINATOR_ID 10.255.0.1 (pe1) and its own CLUSTER_ID to the CLUSTER_LIST.
    send: [{from: rr1, to: rr2, label: "ORIG .1, CL [.11]", color: "#2b8a3e"}]
  - caption: rr2 reflects it on to its client pe1, prepending its own CLUSTER_ID. pe1 sees its own router ID in ORIGINATOR_ID and drops it.
    send: [{from: rr2, to: pe1, label: "ORIG .1, CL [.12 .11]", color: "#c92a2a", drop: "my ORIGINATOR_ID"}]
  - caption: Had rr2 sent it back toward rr1, rr1 would find its own CLUSTER_ID in the list and drop it too.
    send: [{from: rr2, to: rr1, label: "CL [.12 .11]", color: "#c92a2a", drop: "my CLUSTER_ID"}]
```

### Keeping the RR out of the data plane

RFC 4456 §10 tells an RR not to modify `NEXT_HOP` when it reflects a route, nor `AS_PATH`,
`LOCAL_PREF` or the Multi-Exit Discriminator (MED, explained with the decision process below), because changing them could create loops. So
when `rr1` reflects `pe1`'s route (`NEXT_HOP = 10.255.0.1`) to `pe3`, `pe3` still forwards data
packets toward `10.255.0.1` along the shortest IGP path, never through `rr1`. One way to
reinforce this is to give `rr1`'s links high IGP metrics, or to place `rr1` completely out of band.
Then a control-plane server never carries transit traffic.

```show
title: The reflector carries routes, not packets
text: Step through a route reflected by rr1 and the packets that then follow the IGP.
simplifies: The IGP costs make p the shortest path between pe1 and pe3; rr1 hangs off p with a high cost.
stage:
  nodes:
    pe1: {at: [40, 60], label: "lo 10.255.0.1"}
    p: {at: [250, 60]}
    pe3: {at: [460, 60]}
    rr1: {at: [250, 240], label: "route reflector"}
  links: [{pe1-p: cost 10}, {p-pe3: cost 10}, {p-rr1: cost 1000}]
simulate:
  - caption: pe1's update reaches rr1 across p. Control-plane traffic does go to the reflector.
    send: [{path: [pe1, p, rr1], label: "UPDATE NH 10.255.0.1", color: "#2b8a3e"}]
  - caption: rr1 reflects it to pe3 and, by RFC 4456, leaves NEXT_HOP at 10.255.0.1.
    send: [{path: [rr1, p, pe3], label: "UPDATE NH 10.255.0.1", color: "#2b8a3e"}]
  - caption: pe3's packets for that prefix go toward 10.255.0.1 along the shortest IGP path, through p to pe1. rr1 never sees them.
    send: [{path: [pe3, p, pe1], label: "data packet", color: "#e8590c"}]
```

```quiz
question: "rr1 reflects pe1's route to pe3. Through which router do pe3's data packets for that prefix travel?"
choices:
  - text: "rr1, because that's where pe3 learned the route"
    why: "A reflector doesn't change NEXT_HOP, so pe3 forwards toward pe1's loopback and the IGP picks the path, not the BGP session."
  - text: "Along the shortest IGP path to pe1's loopback, which needn't touch rr1"
    correct: true
    why: "NEXT_HOP stays 10.255.0.1, so the IGP decides. High metrics on rr1's links keep it off that path."
  - text: "It depends on which reflector has the lower router ID"
    why: "Router IDs only break ties between BGP paths; they don't decide how packets cross the AS."
```

```quiz
question: "rr2 receives a reflected route whose CLUSTER_LIST already contains rr2's own CLUSTER_ID. What does rr2 do?"
choices:
  - text: "Discards it, because the route has already passed through its cluster"
    correct: true
    why: "Seeing its own CLUSTER_ID means the route has looped back. RFC 4456 §8 says drop it."
  - text: "Accepts it and resets the CLUSTER_LIST"
    why: "That would let the route keep circling. The list exists so a reflector can recognize its own earlier work."
  - text: "Accepts it, because AS_PATH shows no loop"
    why: "Inside one AS the AS_PATH never grows, so it can't catch iBGP loops. That's why reflection adds its own two attributes."
```

## The BGP best-path decision process

When a router receives multiple valid paths for the same prefix (reachable `NEXT_HOP`, loop-free
`AS_PATH`, passed import policy), it runs a deterministic tie-breaking waterfall (RFC 4271 §9.1
plus standard extensions) and stops at the **first** step where one path wins.

Two attributes in the list need a word first. ORIGIN records how a route first entered BGP. The
Multi-Exit Discriminator (MED) is a number a neighbor AS puts on its routes to say which of several
links between you it prefers. The labs in this module use the step numbers below; other sources may
count from 1 or use letters, so compare rules by name.

```mermaid
flowchart TD
  S0["0. Highest Weight (local, FRR/Cisco)"] --> S1["1. Highest LOCAL_PREF (AS-wide)"]
  S1 --> S2["2. Locally originated"]
  S2 --> S3["3. Shortest AS_PATH"]
  S3 --> S4["4. Lowest ORIGIN (i &lt; e &lt; ?)"]
  S4 --> S5["5. Lowest MED (same neighbor AS)"]
  S5 --> S6["6. eBGP over iBGP"]
  S6 --> S7["7. Lowest IGP cost to NEXT_HOP"]
  S7 --> S8["8. Multipath (ECMP) if tied"]
  S8 --> S9["9. Last resorts: 9a oldest eBGP path, 9b Router ID, 9c CLUSTER_LIST, 9d peer IP"]
```

| Step | Criterion | Winner | Scope & RFC |
|---|---|---|---|
| `0` | **Weight** | Highest (default `0` received, `32768` local) | Single router only (Cisco/FRR; not in RFC 4271 or SR Linux) |
| `1` | **`LOCAL_PREF`** | Highest (default `100`) | Entire local AS via iBGP; stripped on eBGP (RFC 4271 §5.1.5, §9.1.1) |
| `2` | **Locally originated** | Local (`network` / aggregate) over received | Local router |
| `3` | **`AS_PATH` length** | Shortest hop count (`AS_SET`, an unordered group left by summarizing routes, counts as `1`) | Global (RFC 4271 §9.1.2.2(a)) |
| `4` | **BGP ORIGIN Path Attribute (`ORIGIN`)** | `IGP (i)` < `EGP (e)` < `Incomplete (?)` | Global (RFC 4271 §9.1.2.2(b)) |
| `5` | **`MED`** | Lowest (default compared only within **same** neighbor AS) | Between two adjacent ASes (RFC 4271 §5.1.4, §9.1.2.2(c)) |
| `6` | **Peer type** | eBGP over iBGP | Local router (RFC 4271 §9.1.2.2(d)) |
| `7` | **IGP cost to `NEXT_HOP`** | Lowest (hot-potato routing) | Local AS (RFC 4271 §9.1.2.2(e)) |
| `8` | **Multipath** | Install up to `N` tied paths in the Forwarding Information Base (FIB) | Local router (optional Equal-Cost Multi-Path (ECMP)) |
| `9` | **Tie-breakers** | 9a: oldest eBGP path (RFC 5004). 9b: lowest Router ID (or `ORIGINATOR_ID`, RFC 4456 §9). 9c: shortest `CLUSTER_LIST`. 9d: lowest peer IP | Local router (RFC 4271 §9.1.2.2(f–g)) |

<details class="deeper"><summary>Going deeper: why each step sits where it does, and the platform differences</summary>

The order isn't arbitrary. It runs from "what *I* decided" to "what the *network* says" to
"anything at all, so the answer is deterministic":

- **Weight and `LOCAL_PREF` first** because they are your own policy. Weight is one router's private
  opinion (FRR and Cisco only: SR Linux and the RFC have no weight); `LOCAL_PREF` is the whole AS's
  opinion, carried in iBGP.
- **Locally originated** next, so a router never prefers someone else's copy of its own prefix.
- **`AS_PATH` length** is the only step that reflects distance across the Internet, and a crude one:
  one AS may be a single router or a continent.
- **`ORIGIN`** survives from BGP's history; it only decides between paths whose `AS_PATH` lengths tie.
- **MED** is the neighbor's request, so it only outranks your internal considerations when
  everything you care about ties.
- **eBGP before iBGP, then IGP cost** both say "get the packet out of my network as soon as
  possible" (**hot potato**), saving your own backbone capacity.
- **Oldest eBGP path** (RFC 5004) avoids flapping between two equal external paths whenever one
  re-advertises; FRR applies it unless you configure `bgp bestpath compare-routerid`.
- **Router ID, `CLUSTER_LIST` length, peer address**: arbitrary but unique, so every router reaches
  *an* answer.

**Missing MED.** RFC 4271 treats a route with no MED as MED 0, the best possible. Some operators
prefer the opposite (FRR: `bgp bestpath med missing-as-worst`), so a neighbor that forgets to set MED
on one link doesn't accidentally win.

**Deterministic MED.** Because MED is compared only within one neighbor AS, the *order* in which paths
arrived can change the winner: compare A with B (different ASes, MED skipped), the winner with C
(same AS as A, MED compared), and you may get a different answer than comparing in another order.
FRR's `bgp deterministic-med` fixes this. It first picks the best path within each neighbor AS,
then compares the group winners, so the result never depends on arrival order. It is on by default
only in FRR's `datacenter` profile and off in `traditional` (FRR source).

</details>

### Why a list of rules, and how it grew

A distance-vector protocol such as the Routing Information Protocol (RIP) compares paths by one
number, a hop count. The 1995 guide to using BGP explains why that can't work here: there is no metric
that all ASes agree on, and each may have its own way of judging paths
([RFC 1772 §6](https://www.rfc-editor.org/rfc/rfc1772.html#section-6)). So BGP lets each AS turn its own policy
into a *degree of preference*, the value LOCAL_PREF carries, and falls back on a fixed list only
for paths that policy rates the same.

The list grew over time. Path length and ORIGIN became tie-break rules only in 2006.

<details class="deeper"><summary>Going deeper: how the best-path list grew</summary>

The decision list was once much shorter. In 1995 the specification broke ties by MED, then IGP cost, then
eBGP over iBGP and router ID ([RFC 1771 §9.1.2.1](https://www.rfc-editor.org/rfc/rfc1771.html#section-9.1.2.1)). Path
length was only one of several suggestions for computing the preference. A year later Paul Traina
called counting AS hops "not an optimal method", but a reasonable default that was already widely
used, given that BGP carries little else to go on (RFC 1965). RFC 4271 made path length and ORIGIN
the first two tie-breaks in 2006.

</details>

The last steps do a different job. RFC 4271 calls it critical that the routers of one AS don't make
conflicting choices that loop packets
([§9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2)), and its procedure assumes that all of them follow the
same algorithm. So the list has to end with exactly one path, whatever the paths look like.

Router ID
and peer address guarantee that. They don't find a *better* path: RFC 5004 points out that a
neighbor's router ID was assigned by the neighbor's AS, so to you it is just a random number. If your
output names router ID as the reason, no policy of yours chose that exit.

### Worked example: two paths to 198.51.100.0/24

Suppose `edge2` in AS `65001` has two valid paths for `198.51.100.0/24`:

- **Path A (direct eBGP from `isp2`):** `LOCAL_PREF = 100`, `AS_PATH = 65200 65300` (len 2),
  `ORIGIN = i`, `MED = 0`, peer type `eBGP`.
- **Path B (iBGP from `edge1`):** `LOCAL_PREF = 200`, `AS_PATH = 65100 65300` (len 2),
  `ORIGIN = i`, `MED = 0`, peer type `iBGP`.

Walking the waterfall: Weight ties at `0` (Step 0). At Step 1 (`LOCAL_PREF`), `200 > 100`, so
**Path B wins immediately** — even though Path A is a direct eBGP exit (Step 6). If both had
`LOCAL_PREF = 100`, Steps 1–5 would tie and **Path A would win at Step 6** (`eBGP > iBGP`).

```show
title: The worked example, one step at a time
text: Step through edge2 choosing between its two paths to 198.51.100.0/24, rule by rule from the top.
simplifies: Four of the rules; weight and the locally originated rule tie and are left out, and MED is not compared between two neighbor ASes.
scene:
  type: table
  from: "bgp-best-path-decision-localpref after Task 1, edge2 (FRR 10.4), output printed below"
tables:
  "edge2: two paths to 198.51.100.0/24":
    columns: [rule, "A: from isp2", "B: from edge1"]
    rows:
      - ["how it came", "eBGP, next hop 10.0.4.1", "iBGP, next hop 10.255.0.1"]
      - ["1 higher LOCAL_PREF", "-", "-"]
      - ["3 shorter AS_PATH", "-", "-"]
      - ["4 ORIGIN", "-", "-"]
      - ["6 eBGP over iBGP", "-", "-"]
      - ["result", "-", "-"]
simulate:
  - caption: "edge2 holds two paths. Path A came straight from isp2 over eBGP (external). Path B came from edge1 over iBGP (internal), with edge1's loopback as the next hop."
    mark: {"edge2: two paths to 198.51.100.0/24": {"how it came": info}}
  - caption: "Rule 1 compares LOCAL_PREF. edge1 set 200 on Path B; Path A shows none, because LOCAL_PREF never crosses an AS border, so FRR uses the default 100. 200 beats 100: the decision is made here."
    tables: {"edge2: two paths to 198.51.100.0/24": {set: [["1 higher LOCAL_PREF", "100 (default)", "200"]]}}
    mark: {"edge2: two paths to 198.51.100.0/24": {"1 higher LOCAL_PREF": {"A: from isp2": bad, "B: from edge1": ok}}}
  - caption: "The rules below would have tied or gone the other way: both paths have two ASes and ORIGIN IGP, and rule 6 would pick Path A, the direct eBGP exit. They are never checked."
    tables: {"edge2: two paths to 198.51.100.0/24": {set: [["3 shorter AS_PATH", "2: 65200 65300", "2: 65100 65300"], ["4 ORIGIN", IGP, IGP], ["6 eBGP over iBGP", external, internal]]}}
    mark: {"edge2: two paths to 198.51.100.0/24": {"3 shorter AS_PATH": muted, "4 ORIGIN": muted, "6 eBGP over iBGP": muted}}
  - caption: "FRR names the rule next to the winner: best (Local Pref). edge2's traffic for the prefix now crosses to edge1 and leaves through isp1, though edge2 has its own exit."
    tables: {"edge2: two paths to 198.51.100.0/24": {set: [["result", "valid", "valid, best (Local Pref)"]]}}
    mark: {"edge2: two paths to 198.51.100.0/24": {"result": {"B: from edge1": ok}}}
```

```quiz
question: "In the worked example, both paths had LOCAL_PREF 100 instead. Which path would edge2 choose, and at which step?"
choices:
  - text: "Path B, because it came from edge1 with the lower router ID"
    why: "Router ID is a last-resort tie-breaker. The paths differ earlier, at eBGP versus iBGP."
  - text: "Path A, at step 6: eBGP is preferred over iBGP"
    correct: true
    why: "Steps 1 to 5 tie (equal LOCAL_PREF, both AS_PATHs length 2, same ORIGIN and MED), so step 6 decides in favor of the direct eBGP path."
  - text: "Path A, at step 3, because its AS_PATH is shorter"
    why: "Both AS_PATHs have length 2, so step 3 ties. The numbers differ but only the length counts."
```

Now check your answer in the waterfall itself. The card below runs the decision process on
`edge2`'s two paths in FRR's order, one rule per row. A path that a rule finds worse is crossed out,
and the row where only one path is left decides. Then try two changes with **What if**:

1. Give Path B a `LOCAL_PREF` of `100`, and see rule 6 decide instead.
2. Then make Path A's `AS_PATH` longer (`65200 65200 65300`, a prepend). Now rule 3 decides, before
   eBGP over iBGP is ever reached.

The MED row stays "not compared". Path A's `AS_PATH` starts with AS `65200` and Path B's with
AS `65100`, so their MEDs come from two different neighbors.

```show
title: "Try it: edge2's best path, rule by rule"
text: Step through the rules, then change one attribute and see which rule decides.
engine: bestpath
simplifies: Only the attributes the worked example gives; multipath (step 8) is not shown, and rules are applied to both paths at once, which matches FRR's pairwise comparison for two paths.
bestpath:
  router: edge2
  prefix: 198.51.100.0/24
  what_if: [local_pref, as_path, med, weight, origin]
  paths:
    - {name: A, via: isp2, peer: ebgp, local_pref: 100, as_path: "65200 65300", origin: igp, med: 0}
    - {name: B, via: edge1, peer: ibgp, local_pref: 200, as_path: "65100 65300", origin: igp, med: 0}
```

## Outbound vs inbound steering, MED, and multipath

- **Outbound steering (`LOCAL_PREF`):** Because `LOCAL_PREF` is Step 1 and travels to every router
  in your AS over iBGP, it is the primary tool for choosing which exit your network uses.
- **Inbound steering (`AS_PATH` prepending):** Because `LOCAL_PREF` is stripped on eBGP, you
  cannot set it on a remote network. To discourage inbound traffic on a backup link, you repeat
  your own ASN extra times in `AS_PATH` (prepending). It is a polite hint, not a command: any
  remote AS that prefers the backup path via `LOCAL_PREF` ignores the extra hops.
- **Hot potato vs cold potato (`MED`):** By default, Step 7 (lowest IGP cost to `NEXT_HOP`)
  gives **hot-potato routing**: hand traffic to the neighbor AS at your nearest exit. **MED** at
  Step 5 gives **cold-potato routing**: carry traffic across your own backbone and enter the
  neighbor AS at the link *they* prefer.
- **MED compares like with like:** By RFC 4271 §9.1.2.2(c), MED is compared **only between paths
  from the same neighboring AS**, because two different ASes may use unrelated scales.
  `always-compare-med` overrides that guard. If you use it, set it the same way on every router in
  your AS, or routers can choose different exits for the same prefix. RFC 4451 §3.3 and §4.1 warn
  about comparing MEDs across ASes at all.
- **The cost of the per-AS rule:** it makes preference **non-transitive**: A beats B, B beats C, and
  C beats A, depending on which paths a router can see.
  - With route reflectors that can make routers oscillate forever between paths (RFC 3345).
  - Deterministic MED removes the dependence on arrival order inside one router.
  - For the reflector oscillation, RFC 3345 §2.3 prefers IGP metrics that make links inside a
    cluster cheaper than links between clusters. It calls always comparing MEDs "probably a bad
    idea". RFC 7964 adds advertising more paths with ADD-PATH.
- **BGP Multipath (ECMP):** Normally BGP installs only one winner. Multipath (Step 8) installs up
  to `maximum-paths` routes that tie all the way through Step 7.
  - By default, FRR and SR Linux share eBGP traffic only between paths from the **same neighboring
    AS**, not merely paths of equal length. Load-sharing across two different Internet Service
    Providers (ISPs) needs that rule relaxed (`multipath-relax` / `allow-multiple-as`).
  - Even with multipath active in the FIB, a router still advertises only its **single** overall
    best path to BGP peers unless `ADD-PATH` is enabled.

```show
title: MED is only compared between routes from the same neighbor AS
text: Step through edge1 comparing MED, first across two ASes and then within one.
simplifies: All other steps before MED tie; always-compare-med is off.
stage:
  nodes:
    a1: {at: [40, 40], label: "AS 65100 MED 200"}
    a2: {at: [250, 20], label: "AS 65200 MED 50"}
    a3: {at: [460, 40], label: "AS 65100 MED 10"}
    edge1: {at: [250, 230], label: "AS 65001"}
  links: [a1-edge1, a2-edge1, a3-edge1]
tables:
  "edge1: paths to the prefix":
    columns: [via, neighbor AS, MED, result]
    rows:
      - [a1, "65100", "200", candidate]
      - [a2, "65200", "50", candidate]
simulate:
  - caption: a1 (AS 65100) and a2 (AS 65200) both offer the prefix. Their MEDs come from different organizations, so edge1 does not compare them; the decision falls through to later steps.
    send:
      - {from: a1, to: edge1, label: "MED 200", color: "#2b8a3e"}
      - {from: a2, to: edge1, label: "MED 50", color: "#2b8a3e"}
    tables: {"edge1: paths to the prefix": {set: [[a1, "65100", "200", "MED not compared"], [a2, "65200", "50", "MED not compared"]]}}
  - caption: a3, a second link into AS 65100, offers MED 10. a1 and a3 come from the same AS, so their MEDs are comparable, and 10 beats 200.
    send: [{from: a3, to: edge1, label: "MED 10", color: "#2b8a3e"}]
    tables: {"edge1: paths to the prefix": {set: [[a3, "65100", "10", "beats a1 on MED"], [a1, "65100", "200", "lost: MED"]]}}
```

```quiz
question: "Why does LOCAL_PREF steer your outbound traffic, but you prepend AS_PATH to steer inbound traffic?"
choices:
  - text: "LOCAL_PREF is stripped at eBGP borders, so it only works inside your AS; AS_PATH reaches other networks"
    correct: true
    why: "You can only set preferences on your own routers. To influence others, you change something they see, the AS_PATH, and hope their earlier steps tie."
  - text: "AS_PATH is compared before LOCAL_PREF on other networks"
    why: "Every network compares LOCAL_PREF before AS_PATH. That's why prepending is only a polite hint."
  - text: "LOCAL_PREF only works on iBGP sessions, and inbound traffic arrives over eBGP"
    why: "Traffic doesn't follow sessions. The point is who sets the attribute: you can't set LOCAL_PREF on a remote network's routers."
```

## What goes wrong and how you see it

- **Routes stuck `inaccessible` / `invalid` on iBGP peers:** Missing `next-hop-self` on the border
  router (or external `/31` links absent from the IGP).
- **Route valid on `rr1`, missing on other Provider Edge (PE) routers:** The neighbors are plain iBGP peers instead of
  `route-reflector-client`, so split horizon blocks re-advertisement.
- **Unexpected transit traffic hitting the RR:** Either `next-hop-self` was forced on the RR, or
  the RR's IGP link metrics are too low.
- **Cross-AS MED ignored:** Two paths come from different neighbor ASNs and `always-compare-med`
  is off, so the router skips Step 5 and decides at a later step (eBGP over iBGP, IGP cost, or
  a tie-breaker).

## Seen in a running lab

The route-reflection labs show both mechanisms of this lesson in FRR's `show bgp` output.

**A reflected path.** On `pe3`, the route `172.16.1.1/32` that `pe1` learned from its customer
arrives from the reflector `rr1`
(`10.255.0.10`) with its next hop untouched and the two reflection attributes added:

```text
pe3# show bgp ipv4 unicast 172.16.1.1/32
BGP routing table entry for 172.16.1.1/32, version 3
Paths: (1 available, best #1, table default)
  Advertised to peers:
  172.31.3.1
  65101
    10.255.0.1 (metric 30) from 10.255.0.10 (10.255.0.1)
      Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
      Originator: 10.255.0.1, Cluster list: 10.255.0.10
      Last update: Wed Dec  9 04:44:09 2026
```

Read the path line left to right:

- `10.255.0.1` is the next hop: pe1's loopback, kept by the reflector.
- `(metric 30)` is pe3's IGP cost to that next hop.
- `from 10.255.0.10` is the peer that sent the update (rr1).
- The bracket is the Router ID of the router that originated the route into iBGP.

The AS path `65101` is ce1's AS alone, since iBGP adds nothing. `Originator` and `Cluster list` are
the two attributes rr1 added; pe3 would drop the update if either named itself. With one path, it
wins by default (`First path received`), and pe3 advertises it on to its customer ce3
(`172.31.3.1`).

**A next hop nobody can reach.** Before `next-hop-self`, `rr1` keeps a path it can't use:

```text
rr1# show bgp ipv4 unicast 172.16.1.1/32
BGP routing table entry for 172.16.1.1/32, version 0
Paths: (1 available, no best path)
  Not advertised to any peer
  65101
    172.31.1.1 (inaccessible, import-check enabled) from 10.255.0.1 (10.255.0.1)
      Origin IGP, metric 0, localpref 100, invalid, internal
      Last update: Wed Dec  9 04:42:46 2026
```

pe1 passed the route on with the next hop it got from ce1, `172.31.1.1`, an address on the pe1–ce1
link that the IGP does not carry. rr1 has no route to it, so FRR marks it `inaccessible` and the path
`invalid`: it stays in the table (`1 available`) but can't be best, isn't installed and isn't
advertised to anyone.

**The decision, named.** In the best-path labs, FRR prints the rule that decided next to the
winning path. In `bgp-best-path-decision-localpref`, `edge1` sets `LOCAL_PREF 200` on
`198.51.100.0/24` learned from `isp1`; FRR router `edge2` now has two paths to compare:

```text
edge2# show bgp ipv4 unicast 198.51.100.0/24
BGP routing table entry for 198.51.100.0/24, version 6
Paths: (2 available, best #1, table default)
  Not advertised to any peer
  65100 65300
    10.255.0.1 (metric 10) from 10.255.0.1 (10.255.0.1)
      Origin IGP, localpref 200, valid, internal, best (Local Pref)
      Last update: Wed Dec  9 04:45:43 2026
  65200 65300
    10.0.4.1 from 10.0.4.1 (10.255.0.4)
      Origin IGP, valid, external
      Last update: Wed Dec  9 04:45:48 2026
```

The first path came over iBGP from edge1 (`internal`, next hop edge1's loopback at IGP cost 10)
with `localpref 200`. The second came straight from isp2 over eBGP (`external`). It shows no
localpref because LOCAL_PREF never crosses an AS border; FRR uses the default 100 for it. Step 1
already separates them, so FRR names the reason `best (Local Pref)` and never reaches the
eBGP-over-iBGP step that picked isp2 before.

Why `Not advertised to any peer`? An iBGP-learned path
is never sent back to iBGP peer edge1. And edge2's export policy towards isp2 lets out only
`192.168.1.0/24`.

## Summary

- The IGP carries loopbacks and internal links. iBGP runs between the loopbacks and carries customer and Internet prefixes, so a single link failure doesn't tear a session down.
- A border router keeps the external next hop when it passes a route into iBGP. If the IGP doesn't carry that address, other routers mark the route inaccessible. next-hop-self fixes it by writing the border router's loopback.
- iBGP never passes a route from one iBGP peer to another. That prevents loops, but it requires a full mesh of n × (n − 1) / 2 sessions.
- A route reflector relaxes the rule for its clients. ORIGINATOR_ID and CLUSTER_LIST catch the loops that relaxing it could allow.
- A reflector doesn't change the next hop, so packets follow the IGP and need not cross the reflector.
- Best path is a fixed list of rules. The first rule where one path is better decides, and the rules below it are never checked.
- LOCAL_PREF steers outbound traffic for the whole AS. AS_PATH prepending is only a hint for inbound traffic. MED is compared only between paths from the same neighbor AS.
- Multipath shares traffic over paths that tie through step 7, but the router still advertises only one best path.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| IGP | The interior routing protocol, such as OSPF or IS-IS, that finds paths inside one AS | Why iBGP rides on top of an IGP |
| iBGP | BGP between routers of the same AS, carrying external prefixes | Why iBGP rides on top of an IGP |
| next-hop-self | A border router writes its own loopback as NEXT_HOP into iBGP | The NEXT_HOP preservation rule and next-hop-self |
| Recursive lookup | Looking the BGP next hop up again in the IGP to find the physical next hop | The NEXT_HOP preservation rule and next-hop-self |
| iBGP split horizon | The rule against passing an iBGP-learned route to another iBGP peer | iBGP split horizon and Route Reflection |
| Full mesh | An iBGP session between every pair of routers in the AS | iBGP split horizon and Route Reflection |
| Route reflector | A router allowed to relay iBGP routes for its clients | iBGP split horizon and Route Reflection |
| ORIGINATOR_ID | The router ID of the router that brought the route into the AS | Stopping loops in a reflected topology |
| CLUSTER_LIST | The cluster IDs of the reflectors a route has passed | Stopping loops in a reflected topology |
| LOCAL_PREF | The AS-wide preference, step 1; the highest wins | The BGP best-path decision process |
| Hot-potato routing | Handing traffic to the neighbor AS at your nearest exit | Outbound vs inbound steering, MED, and multipath |
| Cold-potato routing | Carrying traffic across your own backbone to the link the neighbor prefers | Outbound vs inbound steering, MED, and multipath |

## Check your understanding

1. `pe1` learns `172.16.1.1/32` from `ce1` (`172.31.1.1`) over eBGP and sends it to `rr1` over iBGP
   without `next-hop-self`. Why does `rr1` refuse to select it as best?

   <details class="deeper"><summary>Answer</summary>

   `pe1` preserves `NEXT_HOP = 172.31.1.1` across iBGP (RFC 4271 §5.1.3). Because `172.31.1.0/31`
   is not in the IGP, `rr1` fails RFC 4271 §9.1.2.1 next-hop resolvability and marks the path
   inaccessible.

   </details>

2. A Route Reflector receives an iBGP route from a **non-client** peer. May it advertise that
   route to another non-client peer? What about to a client?

   <details class="deeper"><summary>Answer</summary>

   No to another non-client (that obeys normal iBGP split horizon); yes to all clients and eBGP
   peers (RFC 4456 §6).

   </details>

3. Why does `edge1` ignore `MED 50` from AS `65200` versus `MED 200` from AS `65100` by default?

   <details class="deeper"><summary>Answer</summary>

   RFC 4271 §9.1.2.2(c) restricts MED comparison to paths from the same neighboring AS, because
   different organizations can assign MED on incompatible scales.

   </details>

4. Two eBGP paths tie on `LOCAL_PREF`, `AS_PATH` length (`2`), `ORIGIN`, and `MED`, with paths
   `[65100, 65300]` and `[65200, 65300]`. Why does turning on `maximum-paths 2` alone fail to
   install both on FRR?

   <details class="deeper"><summary>Answer</summary>

   Equal length isn't enough: by default FRR shares eBGP traffic only between paths from the same
   neighboring AS, and an `AS_PATH` starting with 65100 comes from a different one than 65200. Sharing
   across two different upstream ASes also requires `multipath-relax` (on SR Linux,
   `allow-multiple-as true`).

   </details>

## Where you'll see this

- `bgp-ibgp-route-reflection-loopback-nexthop`: loopback iBGP sessions and seeing `inaccessible` next hops.
- `bgp-ibgp-route-reflection-next-hop-self`: fixing reachability with `next-hop-self` and hitting iBGP split horizon.
- `bgp-ibgp-route-reflection-route-reflection`: turning on route reflection, inspecting `ORIGINATOR_ID` and `CLUSTER_LIST`, and verifying out-of-band forwarding.
- `bgp-best-path-decision-localpref`: `LOCAL_PREF` overriding `eBGP > iBGP` across an AS.
- `bgp-best-path-as-path-prepending`: outbound prepending and the `ORIGIN` tie-breaker.
- `bgp-best-path-med-comparison`: cross-AS `MED` and `always-compare-med`.
- `bgp-best-path-multipath-ecmp`: 2-way cross-AS ECMP.

## Reference

- [RFC 1267 §5](https://www.rfc-editor.org/rfc/rfc1267.html#section-5): BGP-3, October 1991, NEXT_HOP meaningful only on external links
- [RFC 1163 §9](https://www.rfc-editor.org/rfc/rfc1163.html#section-9): BGP-2, June 1990, no relaying between internal links because the BGP speakers of an AS form a completely connected graph
- [RFC 1771 §5.1.3 and §9.1.2.1](https://www.rfc-editor.org/rfc/rfc1771.html#section-9.1.2.1): BGP-4 in March 1995 (obsoleted by RFC 4271): NEXT_HOP not modified towards internal peers, and usable for forwarding when received over an internal link; tie-breaking by MED, interior cost, external over internal and BGP Identifier
- [RFC 1772 §6](https://www.rfc-editor.org/rfc/rfc1772.html#section-6): no universally agreed metric among ASes; degree of preference; a smaller AS count as one possible criterion
- [RFC 4277 §9](https://www.rfc-editor.org/rfc/rfc4277.html#section-9): experience with BGP-4: injecting BGP into the IGP attempted and found non-practical
- [RFC 4223 §1](https://www.rfc-editor.org/rfc/rfc4223.html#section-1): RFC 1863 route servers reclassified to Historic, October 2005
- [RFC 4271 §4.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3): path attribute header: flags (Optional, Transitive, Partial, Extended Length), type code, length.
- [RFC 1771 §3](https://www.rfc-editor.org/rfc/rfc1771.html#section-3): transit information must reach interior routers before transit is announced; the Cisco best-path page below notes that BGP synchronization was originally on by default in IOS
- [RFC 3345 §2.3](https://www.rfc-editor.org/rfc/rfc3345.html): workarounds for MED-induced route oscillation
- [RFC 4451 §3.3, §4.1](https://www.rfc-editor.org/rfc/rfc4451.html): comparing MEDs between ASes
- [RFC 7964 §3–4](https://www.rfc-editor.org/rfc/rfc7964.html): ADD-PATH as a fix for persistent oscillation
- K. Lougheed and Y. Rekhter, ["A Border Gateway Protocol (BGP)"](https://www.rfc-editor.org/rfc/rfc1105.html), RFC 1105, June 1989: BGP gateways in one AS must have direct sessions forming a complete graph (Introduction)
- T. Bates and R. Chandra (Ravishanker Chandrasekeran in the address block), ["BGP Route Reflection: An alternative to full mesh IBGP"](https://www.rfc-editor.org/rfc/rfc1966.html), RFC 1966, June 1996: n*(n-1)/2 sessions does not scale; the three design criteria; motivated by a very large network; RFC 1863 and RFC 1965 as earlier proposals (§1, §2) (route reflection section, Introduction)
- P. Traina, ["Autonomous System Confederations for BGP"](https://www.rfc-editor.org/rfc/rfc1965.html), RFC 1965, June 1996: confederations: based on IDRP's routing domain confederations; counting AS hops as a reasonable default (Introduction, the best-path list fold, and the design fold)
- [RFC 4456](https://www.rfc-editor.org/rfc/rfc4456.html): BGP route reflection, April 2006, obsoletes RFC 1966 and RFC 2796; §6 who gets reflected routes, §7 cluster IDs for redundant reflectors (a shared cluster ID lets a reflector discard routes from the others), §8 `ORIGINATOR_ID` and `CLUSTER_LIST`, §9 tie-breaks using the originator and the cluster list, §10 attributes a reflector should not modify, §11 a reflector reflects only its best path
- [RFC 5004](https://www.rfc-editor.org/rfc/rfc5004.html): prefer the oldest eBGP path; §1, an external peer's BGP identifier as a random number
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): Route Selection, oldest eBGP path unless `compare-routerid`; sample output with `weight 32768` on locally sourced routes
- [FRR documentation: Next-Hop Tracking](https://docs.frrouting.org/en/latest/zebra.html): per-next-hop tracking
- [RFC 9107](https://www.rfc-editor.org/rfc/rfc9107.html): BGP Optimal Route Reflection
- [RFC 7911](https://www.rfc-editor.org/rfc/rfc7911.html): Advertisement of Multiple Paths (ADD-PATH)
- [RFC 5065](https://www.rfc-editor.org/rfc/rfc5065.html): AS confederations (August 2007, obsoletes RFC 3065 and RFC 1965); §2 policy control by sub-AS, §6 compatibility, §7 oscillation
- [IETF draft, BGP Prefix Independent Convergence](https://datatracker.ietf.org/doc/draft-ietf-rtgwg-bgp-pic/): hierarchical FIB with shared next-hop entries
- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): decision process; §9.1.2, no conflicting decisions inside an AS; §9.1.2.2, the ordered tie-breaks
- [Cisco, Select BGP Best-path Algorithm](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/13753-25.html): BGP synchronization, originally enabled by default in IOS; step 1, WEIGHT is Cisco-specific and local to the router; step 6, missing MED treated as 0 unless `bgp bestpath med missing-as-worst`
- [FRR source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/master/bgpd/bgp_vty.c): profile defaults for `deterministic-med` and `ebgp-requires-policy`
- [Cisco, Examine Border Gateway Protocol Case Studies, Weight Attribute](https://www.cisco.com/en/US/tech/tk365/technologies_tech_note09186a00800c95bb.shtml): 32768 for locally originated paths, 0 for others
