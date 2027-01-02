# SR policies, BGP color steering and Flexible Algorithm

## Introduction

**The problem.** Plain Segment Routing over Multiprotocol Label Switching (SR-MPLS) follows one Shortest Path First
(SPF) tree. Every router adds up the same Interior Gateway Protocol (IGP) link metrics and picks the
same "best" path. But real backbones carry Border Gateway Protocol (BGP) traffic with conflicting
goals:

- low-latency trading flows;
- bulk backups that should avoid expensive links;
- encrypted services that must stay off third-party circuits.

SR-MPLS offers two ways to steer traffic off the default shortest path, without keeping per-tunnel
state in the core. They work well together:

- **Segment Routing Traffic Engineering (SR-TE) Policies**, defined in Request for Comments (RFC) 9256;
- **IGP Flexible Algorithm (Flex-Algo)**, defined in RFC 9350.

**The story so far.** `srmpls-primer` tells how segment routing came about, and why its
requirements asked for traffic engineering with no signaling and no path state in the core. The
labels and their encodings are in `srmpls-reading-sids-and-igp`.

**Where it came from.** The problem is older than segment routing. RFC 2702 (September 1999), which described how shortest paths congest a backbone, was written by five engineers at the Internet service provider UUNET, which the RFC's author list shows as "UUNET (MCI Worldcom)" ([RFC 2702](https://www.rfc-editor.org/rfc/rfc2702.html)). The first part of this lesson tells how Resource Reservation Protocol - Traffic Engineering (RSVP-TE) answered it, and what that cost.

The segment routing answers came later. RFC 9256, the policy architecture, followed segment routing's problem statement (RFC 7855, May 2016) in July 2022, by authors from Cisco, Bell Canada, British Telecom and Microsoft ([RFC 9256](https://www.rfc-editor.org/rfc/rfc9256.html)). The Color community it steers with is older: RFC 5512 (April 2009) was written by P. Mohapatra and E. Rosen of Cisco ([RFC 5512](https://www.rfc-editor.org/rfc/rfc5512.html)). The five authors of RFC 9350, Flexible Algorithm (February 2023), came from Cisco, Juniper and one enterprise, Edward Jones ([RFC 9350](https://www.rfc-editor.org/rfc/rfc9350.html)).

**Where this lesson fits.** This is the last reading of the segment routing module, after
`srmpls-reading-fast-reroute`. The labs that follow build what it describes:
`srmpls-traffic-engineering-sr-policies`, `srmpls-traffic-engineering-candidate-paths` and
`srmpls-traffic-engineering-color-steering` for SR-TE policies and color, then
`srmpls-flex-algo-definitions`, `srmpls-flex-algo-constraints` and `srmpls-flex-algo-low-latency`
for Flex-Algo.

## Before you start

This lesson assumes:

- **Segment Identifiers (SIDs) and label blocks, from this module's lesson "SIDs, label blocks and IS-IS extensions":** Node-SIDs, Adjacency-SIDs, the label arithmetic, and popping the last label one hop early.
- **BGP:** what a next hop is, how internal and external sessions differ, and that a route can carry communities as tags.
- **IS-IS:** link metrics, the link-state database, and a shortest path run on every router.

## Why stateless core traffic engineering matters

### The problem: the shortest path fills up

An IGP works like a navigation app that knows every road's length and nothing about the traffic. It
sends everybody down the same short road while the longer one beside it stays empty. RFC 2702
(September 1999) described what this does to a large backbone. The
shortest paths of several traffic streams converge on the same links and congest them, although other
usable paths have capacity to spare. The reason they gave is that shortest path routing follows the
topology, and doesn't consider how much bandwidth is available or what the traffic looks like
([RFC 2702 §2.3](https://www.rfc-editor.org/rfc/rfc2702.html#section-2.3)). Changing a link's metric
moves traffic, but for every flow whose shortest path it affects, not only the one you had in mind.

### RSVP-TE: ask every router on the path

The answer was a tunnel along a path the operator chooses. Resource Reservation Protocol - Traffic
Engineering (RSVP-TE, RFC 3209, December 2001) sets one up hop by hop with `Path` and `Resv`
messages. Because every router on the way takes part, the tunnel can also ask for bandwidth. Each
router compares the request with what is available at the tunnel's priority, and refuses the tunnel if
there isn't enough ([RFC 3209 §4.7.3](https://www.rfc-editor.org/rfc/rfc3209.html#section-4.7.3)).

The price is memory and work in the core. Every router along a tunnel stores state for it. That state
is "soft": it lapses unless neighbors keep refreshing it, commonly every 30 seconds
([RFC 5439 §2.3](https://www.rfc-editor.org/rfc/rfc5439.html#section-2.3)). Now take a full mesh of
`N` Provider Edge (PE) routers. The number of tunnels grows as `O(N²)`, and the shape of a network
funnels them through a few routers in the middle. One published analysis worked through an example
with 1,000 PEs: each PE handles 1,998 tunnels, and each router at the very core 356,000. The authors
called that "probably unacceptably large"
([RFC 5439 §5.1](https://www.rfc-editor.org/rfc/rfc5439.html#section-5.1)). They also note that
refresh reduction can cut the refresh processing significantly
([RFC 5439 §2.3](https://www.rfc-editor.org/rfc/rfc5439.html#section-2.3)). It does not change the number of tunnels.

### SR-TE: write the path on the packet

SR-TE moves **all tunnel state to the ingress router, the headend**. Core routers run only plain
SR-MPLS over Intermediate System to Intermediate System (IS-IS). The headend writes the desired
path as a stack of Segment Identifiers (SIDs): Node-SIDs, Adjacency-SIDs, or both. It pushes that
stack onto matching packets.

This was a requirement from the start, not a side effect. The problem statement for segment routing
(RFC 7855, May 2016) says the
architecture must let the policy sit in the packet header and not in the routers along the path. It
also says the aim is to complement existing traffic engineering, not to replace it, where removing
signaling and path state from the core is what an operator needs
([RFC 7855 §1](https://www.rfc-editor.org/rfc/rfc7855.html#section-1)). The policy architecture
followed as RFC 9256.

Step through the same south-side path built twice: once with RSVP-TE, once as an SR-TE policy. Watch where the state ends up.

```show
title: Tunnel state in the core, or only at the headend
text: Step through RSVP-TE signaling a tunnel, then SR-TE pushing a segment list.
simplifies: One tunnel; real RSVP-TE refreshes its Path and Resv state every 30 seconds or so on every router. Labels follow the Segment Routing Global Block (SRGB), 16000 + router number.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
simulate:
  - caption: RSVP-TE. r1 sends a Path message hop by hop along the south side, and every router on the way stores state for this one tunnel.
    send: [{path: [r1, r4, r6, r5], label: "RSVP Path", color: "#1c7ed6"}]
    ports: {r4:r1: {text: tunnel state, tone: warn}, r6:r4: {text: tunnel state, tone: warn}, r5:r6: {text: tunnel state, tone: warn}}
  - caption: r5 answers with a Resv message back along the same routers, each handing out a label for the tunnel. Multiply this by every PE pair. In RFC 5439's example with 1,000 PEs, each router at the very core holds 356,000 tunnels.
    send: [{path: [r5, r6, r4, r1], label: "RSVP Resv", color: "#1c7ed6"}]
  - caption: SR-TE. Tear all that down. The core runs only IS-IS SR-MPLS and stores nothing about tunnels.
    ports: {r4:r1: null, r6:r4: null, r5:r6: null}
  - caption: r1 alone holds the policy and pushes its segment list. r4 and r6 just act on the top label, as for any packet.
    ports: {r1:r4: {text: policy here only, tone: ok}}
    send: [{path: [r1, r4, r6, r5], label: "16006 · 16005", color: "#2b8a3e"}]
```

```quiz
question: "A provider has 200 PEs and wants an engineered path between every pair. With SR-TE, where is the state for those paths?"
choices:
  - text: "Only on each headend: every policy lives on the router that pushes its segment list"
    correct: true
    why: "The path is encoded in the packet. Core routers only need ordinary Node-SIDs and Adj-SIDs."
  - text: "On every router along each path, as with RSVP-TE"
    why: "That's RSVP-TE's model, with O(N²) midpoint state. SR-TE removes midpoint state entirely."
  - text: "In a central controller only; routers keep nothing"
    why: "A controller may compute paths, but the headend still installs the policy and pushes the labels."
```

### What the move gives up

Nothing here is free. Taking the core routers out of the setup also takes away what they did there:

- **Nobody on the path can say no.** The core never hears about the policy, so it can't reserve
  bandwidth for it. Ten headends can each choose the same link and fill it. If RSVP-TE runs beside SR,
  its routers don't see the bandwidth SR uses and place tunnels wrongly, which RFC 8426 calls a "dark
  bandwidth" problem ([RFC 8426 §1](https://www.rfc-editor.org/rfc/rfc8426.html#section-1)). Someone
  else has to do the counting: a planning process, or a controller that accepts or refuses traffic
  ([RFC 7855 §3.3.1.2](https://www.rfc-editor.org/rfc/rfc7855.html#section-3.3.1.2)).
- **The policies still exist.** With 200 PEs in a full mesh, each headend holds 199 policies. The total
  is as large as before; it's just spread over the edge.
- **The path costs bytes.** Each label adds 4 bytes to every packet, and the headend must be able to
  push the whole stack. A long, strict path is possible only if the headend supports it
  ([RFC 7855 §3.3](https://www.rfc-editor.org/rfc/rfc7855.html#section-3.3)).
- **No signaling also means no news.** An RSVP-TE tunnel has protocol state at each hop. A headend that
  only pushed labels has to find out some other way that a hop further down is gone. "What goes wrong"
  below shows the result.

## SR Policy architecture (RFC 9256)

An **SR Policy** is uniquely identified at its headend by the 3-tuple **`<Headend, Color, Endpoint>`** (RFC 9256 §2.1):

- **Headend:** the router that instantiates the policy and pushes the label stack (e.g., `r1`).
- **Color:** a 32-bit unsigned integer, never zero, encoding transport intent (e.g., `100` for "low latency" or "south plane").
- **Endpoint:** the tailend Internet Protocol (IP) address where the policy terminates (e.g., `r5`, `10.255.0.5`), or `0.0.0.0` / `::` for a null-endpoint color-only policy.

Why these three, and not a tunnel number? An RSVP-TE tunnel is identified by its egress address, its
ingress address and a Tunnel ID ([RFC 3209
§2.5](https://www.rfc-editor.org/rfc/rfc3209.html#section-2.5)). The two addresses are the same idea.
The difference is in the third part. A Tunnel ID means nothing outside its tunnel, so an operator has
to say which traffic goes into tunnel 17. A color is a number with an agreed meaning, and a BGP route
can carry the same number. RFC 9256 says that is what endpoint and color are for: to automate the
steering of routes into policies ([RFC 9256
§2.1](https://www.rfc-editor.org/rfc/rfc9256.html#section-2.1)).

The cost is that the meaning lives only in the operator's head and documents. No protocol field says
that a color stands for low delay. If two teams use one number for two intents, every router does
exactly as told and the traffic takes the wrong path.

SR Policies are **unidirectional**, because a segment list carries traffic from the headend to the endpoint ([RFC 9256 §2.2](https://www.rfc-editor.org/rfc/rfc9256.html#section-2.2)): a policy from `r1` to `r5` steers `r1 → r5` traffic only. Return traffic from `r5` to `r1` follows `r5`'s own routing table unless `r5` has its own SR Policy back to `r1`.

### Candidate paths and preference selection

Think of a commute with a plan B. The destination and the reason for going don't change when a bridge
closes; only the route does. A policy works the same way. What traffic goes in, and where it must come
out, stays fixed, while the routes it may use are listed separately and ranked. So a failure never
touches the steering rules.

One SR Policy holds one or more **candidate paths** (RFC 9256 §2.2, §2.7). Each is either:

- an explicit segment list the operator configured, or
- a path computed by a Path Computation Element (PCE) or a BGP SR Policy controller.

Every candidate path has a 32-bit **preference**. Higher is better, and the default is 100.

The headend first checks that each candidate path is valid. For a list of plain MPLS labels, that
comes down to whether its first segment resolves in the label table, the Label Forwarding Information
Base (LFIB); the full list of checks is in the fold below. Then it picks the single
**valid** candidate path with the **highest preference** (RFC 9256 §2.9). If two valid candidate
paths tie on preference, RFC 9256 §2.9 breaks the tie in a fixed order:

1. **Highest Protocol-Origin** (RFC 9256 §2.3 recommended defaults: `30` = Local Configuration, `20` = BGP SR Policy, `10` = Path Computation Element Communication Protocol, PCEP).
2. **The path already installed**, if the operator configured the headend to prefer it (the RFC gives no reason for this rule; see below).
3. **Lowest Originator** (Autonomous System Number (ASN) + IP address of the controller or router).
4. **Highest Discriminator** (32-bit tie-breaker distinguishing multiple paths from the same originator).

These rules look odd next to BGP's best-path selection, and RFC 9256 says why: they were framed with
several protocols and sources in mind. It gives a motive for each of the main steps ([RFC 9256
§2.9](https://www.rfc-editor.org/rfc/rfc9256.html#section-2.9)):

- **Preference first**, so the operator can rank paths across all sources, and even prefer one learned
  from BGP over a configured one.
- **Protocol-Origin next**, as a default ranking between sources, for example configuration over a
  controller. The RFC compares it to a routing administrative distance (§2.3).
- **Originator**, so that two redundant controllers sending the same path give a predictable winner.
- **Discriminator** last, so the result doesn't depend on the order in which paths arrived.

It gives no motive for the "already installed" rule. Note how little that rule covers: only valid
paths with the same preference. It can't hold traffic on a preference-100 path once a preference-200
path is valid again. The RFC recommends giving every candidate path of a policy a different
preference (§2.7), and then no tie-break is ever needed.

```mermaid
flowchart TD
  P["SR Policy<br/>(headend r1, color 100, endpoint r5)"] --> C1["Candidate path BACKUP<br/>pref 100 · VIA-NORTH"]
  P --> C2["Candidate path PRIMARY<br/>pref 200 · VIA-SOUTH"]
  C2 -->|"valid & 200 > 100"| A["Active path installed<br/>under BSID 24001"]
```

<details class="deeper"><summary>Going deeper: what makes a candidate path "valid", and where candidate paths come from</summary>

The plain idea: the headend never recomputes an explicit path, it only checks that it can still
send packets down it. RFC 9256 §5.1 lists when a segment list is invalid:

- it is empty, or its weight is 0;
- it mixes SR-MPLS and SRv6 (segment routing over IPv6) segments;
- the headend can't resolve the **first** SID into an outgoing interface and next hop;
- the headend can't turn a later SID given in symbolic form (for example "Node-SID of 10.255.0.6")
  into a label;
- a SID the controller asked the headend to verify fails verification.

A candidate path is invalid once none of its segment lists is valid, and a policy is valid while
any candidate path is (§2.8, §2.10). Notice what is *not* checked: whether the third hop is reachable.
That is the blind spot the "What goes wrong" section returns to.

**Sources of candidate paths.** The same policy can collect paths from three places, which is why
Protocol-Origin exists:

| Source | How it arrives | Protocol-Origin default |
|---|---|---|
| Local configuration | typed on the headend, as in the labs | 30 |
| BGP SR Policy | a controller advertises it in the BGP SR Policy address family (Subsequent Address Family Identifier, SAFI, 73, RFC 9830), with color and endpoint in the route | 20 |
| PCEP | a PCE computes it and sends it in an Explicit Route Object (ERO) with SR subobjects (RFC 8664) | 10 |

An **explicit** path carries its segment list. A **dynamic** path carries an objective and
constraints ("minimize delay, avoid affinity X") that the headend or a PCE turns into a segment
list, and recomputes after topology changes (RFC 9256 §5.2). A **composite** path is a container for
other policies, so traffic can be shared between them by weight (§2.2).

**What RFC 9830 adds.** RFC 9256 defines what a policy is. RFC 9830 (September 2025) defines how BGP
carries one to a headend, and it's easy to blur the two. In BGP, one route describes one candidate
path, not a whole policy. A number called the distinguisher keeps several candidate paths for the same
color and endpoint apart. BGP then runs its usual best-path selection among copies of the same route,
hands the winner to the policy code, and installs nothing itself. Choosing the *active* path is still
RFC 9256's job ([RFC 9830 §1–§2.1](https://www.rfc-editor.org/rfc/rfc9830.html#section-1)). RFC 9830
leaves dynamic and composite candidate paths out of scope.

When a policy is meant for one headend, the route can carry a Route Target that names the
intended router. Then a router whose own BGP identifier doesn't match won't use it ([RFC 9830
§4.2.2](https://www.rfc-editor.org/rfc/rfc9830.html#section-4.2.2)).

</details>

Step through candidate path selection when the preferred path breaks.

```show
title: The highest valid candidate path wins
text: Step through policy (r1, color 100, r5) with PRIMARY via the south side and BACKUP via the north side.
simplifies: Explicit segment lists configured on r1; validation is shown as a check of the first segment only, as in this lesson.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
tables:
  "r1: policy (color 100, endpoint 10.255.0.5)":
    columns: [candidate path, preference, segment list, state]
    rows:
      - [PRIMARY, "200", "16004, 16006, 16005", "valid · active"]
      - [BACKUP, "100", "16002, 16003, 16005", "valid"]
simulate:
  - caption: Both candidate paths are valid. PRIMARY has the higher preference, 200, so its segment list carries the traffic.
    send: [{path: [r1, r4, r6, r5], label: "PRIMARY", color: "#2b8a3e"}]
  - caption: The r1–r4 link fails. PRIMARY's first segment, 16004, no longer resolves on r1, so PRIMARY becomes invalid.
    links: {r1:r4: down}
    ports: {r1:r4: {text: down, tone: muted}}
    tables: {"r1: policy (color 100, endpoint 10.255.0.5)": {set: [[PRIMARY, "200", "16004, 16006, 16005", invalid], [BACKUP, "100", "16002, 16003, 16005", "valid · active"]]}}
  - caption: BACKUP is now the highest valid candidate, so it takes over. The policy stays up; only its path changed.
    send: [{path: [r1, r2, r3, r5], label: "BACKUP", color: "#2b8a3e"}]
  - caption: When r1–r4 comes back, PRIMARY is valid again and, with the higher preference, preempts BACKUP.
    links: {r1:r4: up}
    ports: {r1:r4: null}
    tables: {"r1: policy (color 100, endpoint 10.255.0.5)": {set: [[PRIMARY, "200", "16004, 16006, 16005", "valid · active"], [BACKUP, "100", "16002, 16003, 16005", "valid"]]}}
```

That is the rule as RFC 9256 §2.9 writes it. FRRouting (FRR), the routing software in these labs, can fall short of it in version 10.4. In a throwaway run of `srmpls-traffic-engineering-sr-policies`, a preference-200 path whose first label no router advertised was still marked selected, and the whole policy went `Inactive` although the preference-100 path was valid. The card "A higher-preference path that doesn't resolve, tried on FRR" in that lab shows the run. Check the selected path on your own routers, not only its preference.

The source of version 10.4.1 explains the result. Two programs share the job. The policy daemon, pathd, ranks the paths. It takes the highest preference whose segment list exists, and never asks whether the labels resolve ([pathd.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pathd/pathd.c)). It hands that one list to zebra, the daemon that owns the label table. Zebra looks up the first label and answers up or down ([zebra_srte.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_srte.c)). A "down" changes the status that pathd shows, but doesn't make it rank the paths again.

The same rule in a real run of the `srmpls-traffic-engineering-candidate-paths` lab, where `r1` holds both paths:

```show
title: "r1's two candidate paths: the rule, and what FRR did"
text: Step through RFC 9256's check and pick for r1's two candidate paths, then what FRR did when the first segment of one stopped resolving.
simplifies: "Fields from show sr-te policy detail and show mpls table on r1; the failure step is the lab's own test of cutting r4 off with labctl link."
scene:
  type: table
  from: "srmpls-traffic-engineering-candidate-paths, FRR 10.4.1 show sr-te policy detail on r1"
tables:
  "r1: policy color 100, endpoint 10.255.0.5, BSID 24001":
    columns: [candidate path, preference, first segment, valid, active]
    rows:
      - [BACKUP, "100", "16002 (r2)", "?", ""]
      - [PRIMARY, "200", "16004 (r4)", "?", ""]
simulate:
  - caption: "Step one of the rule: keep only the valid paths. Both first segments are in r1's label table (LFIB): 16002 via eth1 and 16004 via eth2."
    tables: {"r1: policy color 100, endpoint 10.255.0.5, BSID 24001": {set: [[BACKUP, "100", "16002 (r2)", "yes", ""], [PRIMARY, "200", "16004 (r4)", "yes", ""]]}}
  - caption: "Step two of the rule: the highest preference wins. show sr-te policy detail puts the * on PRIMARY, and 24001 goes out 10.0.2.1 with 16006/16005."
    tables: {"r1: policy color 100, endpoint 10.255.0.5, BSID 24001": {set: [[PRIMARY, "200", "16004 (r4)", "yes", "* (installed)"]]}}
    mark: {"r1: policy color 100, endpoint 10.255.0.5, BSID 24001": {PRIMARY: ok}}
  - caption: "In the lab, cutting r4 off completely makes PRIMARY invalid. RFC 9256 says BACKUP takes over. In FRR 10.4.1 pathd keeps PRIMARY, zebra reports that its first label doesn't resolve, the policy shows Inactive, and 24001 leaves the MPLS table until r4 returns."
    tables: {"r1: policy color 100, endpoint 10.255.0.5, BSID 24001": {set: [[PRIMARY, "200", "16004 (r4)", "no", "* (Inactive)"]]}}
    mark: {"r1: policy color 100, endpoint 10.255.0.5, BSID 24001": {PRIMARY: bad, BACKUP: warn}}
```

```quiz
question: "Two valid candidate paths both have preference 200. One is configured locally (Protocol-Origin 30), one came from a PCE over PCEP (10). Which is active?"
choices:
  - text: "The locally configured one: on a preference tie, the higher Protocol-Origin wins"
    correct: true
    why: "RFC 9256 breaks ties by Protocol-Origin first (local 30, BGP 20, PCEP 10), then lowest Originator, then highest Discriminator."
  - text: "The PCE's, because controllers override routers"
    why: "Origin only matters on a tie, and then local configuration ranks highest."
  - text: "Both, load-sharing traffic"
    why: "A policy has exactly one active candidate path; weighted Equal-Cost Multi-Path (ECMP) load sharing is between segment lists inside it."
```

### The Binding SID and first-segment PHP reduction

Suppose a router in one data center wants to send traffic across a core run by another team. It could
push the core's whole segment list itself. But then it must know the core's inner topology, push a deep
stack, and change its configuration each time the core moves the path. It would be much simpler to have
one number that means "take this traffic across, your way".

That number is the **Binding Segment Identifier (BSID)**, a local label bound to every active SR Policy
(RFC 9256 §6). RFC 8402 names three gains: scalability, network opacity and service independence. Only
the routers that apply the policy need updating when it changes; whoever uses it isn't affected
([RFC 8402 §5](https://www.rfc-editor.org/rfc/rfc8402.html#section-5)).

It costs a label on the headend, and some visibility: the sender can't see which path it gets, or that
the path changed. It can also fail hard. When a policy becomes invalid, its BSID normally leaves the
forwarding table, and a packet that arrives with that label is dropped ([RFC 9256
§8.3](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.3)). Traffic steered in by a BGP route
fares better, because the route can be resolved again over the IGP.

Where does the number come from?

- An operator may specify one. RFC 9256 §6.2 lets the headend check that it lies in its Segment
  Routing Local Block (SRLB).
- Otherwise the headend picks one dynamically. §6.2 says that one should come from outside the SRLB.
  The SRLB is the block set aside for labels somebody assigns on purpose, so, in this lesson's reasoning, an automatic choice there
  could take a number a controller was about to use. The RFC states no reason.

Either way it must not be a label inside the Segment Routing Global Block (SRGB), where it would
clash with a router's global Prefix-SID. In the labs you assign `24001` yourself. The BSID is a
stable handle in the headend's LFIB:

- Any steering rule (or another router's hierarchical segment list) can point at `24001` without knowing the policy's internal segment list.
- `PRIMARY` (`preference 200`) may take over from `BACKUP` (`preference 100`), or fail back to it. Either way the headend swaps the Next Hop Label Forwarding Entry (NHLFE) behind `24001`, and the BSID value stays the same. RFC 9256 §6.2.1 describes this case: a dynamically bound BSID "is kept through the life of the SR Policy and across changes of the active candidate path".
- One caveat: if candidate paths specify *different* BSIDs, the BSID may change with the active path. That is why §6.2 says a BSID should not be used to identify a policy.

Stable is not the same as hitless. RFC 9256 keeps the number, but promises no switching time. A
headend may prepare a backup path in the forwarding plane beforehand and use fast failure detection to
switch in under 50 milliseconds, and that part is optional ([RFC 9256
§9.3](https://www.rfc-editor.org/rfc/rfc9256.html#section-9.3)).

The headend also saves a label: **first-segment Penultimate Hop Popping (PHP) reduction** ([RFC 9256 §8.3](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.3)). Take
the segment list `[16004, 16006, 16005]`. `r4` (`16004`) is directly connected to headend `r1`, with
default PHP (`implicit-null`). So `r1` would be the hop that pops `16004`. Pushing it only for it
to vanish at once makes no sense. Instead `r1` resolves `16004` locally to `eth2 → r4`. It pushes
only the other two labels, `[16006 (S=0), 16005 (S=1)]`, saving 4 bytes per packet.

Step through the BSID and the first-segment shortcut on the headend.

```show
title: BSID 24001 and first-segment PHP reduction
text: Step through what r1 actually pushes for PRIMARY, and what happens behind its BSID when the path changes.
simplifies: The BSID value is the lesson's example; FRRouting (FRR) allocates its own. r4 advertises its Node-SID with default PHP.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
tables:
  "r1 LFIB: BSID 24001":
    columns: [field, value]
    rows:
      - [behind it, "PRIMARY: eth to r4, push 16006 · 16005"]
simulate:
  - caption: PRIMARY's list starts with 16004. r4 is r1's direct neighbor and would pop 16004 on arrival anyway, so r1 doesn't push it. It sends out its link facing r4 with just 16006 (S=0) and 16005 (S=1), saving 4 bytes.
    send: [{path: [r1, r4], label: "16006 · 16005", color: "#2b8a3e"}]
  - caption: r4 is the hop before r6, so it pops 16006; r6 then pops 16005 as the hop before r5, which receives plain IP.
    send: [{path: [r4, r6, r5], label: "16005 → IP", color: "#2b8a3e"}]
  - caption: If PRIMARY fails over to BACKUP, r1 swaps the forwarding entry behind 24001. Anything that points at 24001 keeps working without knowing the path changed.
    tables: {"r1 LFIB: BSID 24001": {set: [[behind it, "BACKUP: eth to r2, push 16003 · 16005"]]}}
```

```quiz
question: "Why does r1 push only 16006 · 16005 for the list 16004, 16006, 16005?"
choices:
  - text: "r4 is directly connected with default PHP, so a 16004 label would be popped before r4 even saw it; r1 just sends the packet out its link facing r4"
    correct: true
    why: "Pushing a label that is immediately popped by PHP is pointless; r1 resolves the first segment to its outgoing interface."
  - text: "Because the headend may only push two labels"
    why: "Stack depth limits vary by hardware; the saving here comes from PHP, not a fixed limit."
  - text: "Because 16004 is invalid"
    why: "If 16004 were invalid, the whole candidate path would be invalid. It's valid and resolved locally."
```

## BGP Color-based Automated Steering (RFC 9256 §8.4)

An SR Policy by itself carries no traffic; something must steer customer routes into it. The obvious
way is a list on every headend: this prefix into that policy. It works for ten prefixes. With
thousands, every new customer means a change on every ingress router, and the two sides drift apart.
The router that knows what a customer bought is the egress PE, where the customer connects. So let it
write the intent on the route, once, and let every headend read it.

**Color-based Automated Steering** connects BGP service prefixes to SR Policies through the
**Color Extended Community** (RFC 9012 §4.3):

```figure
type: header
title: Color Extended Community, color 100
note: "Layout from RFC 9012 §4.3. CO bits from RFC 9830 §3; what a headend does with them, RFC 9256 §8.8.1."
fields:
  - {name: Type, bits: 8, value: "0x03", about: "Transitive opaque extended community"}
  - {name: Sub-Type, bits: 8, value: "0x0b", about: "0x0b means Color"}
  - {name: Color-Only bits, short: CO, bits: 2, highlight: true, about: "What to do when no SR Policy matches: 00 falls back to the IGP path"}
  - {name: Reserved flags, short: Reserved, bits: 14, about: "Sent as zero"}
  - {name: Color Value, short: Color, bits: 32, value: 100, highlight: true, about: "The intent the route asks for; matches the SR Policy's color"}
```

- **Type / Sub-Type (2 bytes):** `0x030b` (Transitive Opaque Extended Community, Color).
- **Flags (2 bytes):** The top 2 bits are the **Color-Only (CO) bits** (RFC 9830 §3); the remaining 14 bits are reserved (`0`).
- **Color Value (4 bytes):** The 32-bit color integer (e.g., `100`).

### Where the color came from, and which document says what

Color is older than SR policies. RFC 5512 (April 2009) defined it
so that a router could say which kind of *tunnel encapsulation* it expected for a prefix, for example
one color for Generic Routing Encapsulation and another for the Layer 2 Tunneling Protocol ([RFC 5512
§4.3.1–§4.4](https://www.rfc-editor.org/rfc/rfc5512.html#section-4.3.1)). SR policies reused the same
eight bytes for a new job. Four documents now each hold a piece, which explains why their section
numbers are mixed on this page:

| Document | What it settles |
|---|---|
| RFC 9012 (April 2021) | The community's format. It replaced RFC 5512, which it says was never deployed in production. It defines no flags: send zero, ignore on receipt |
| RFC 9256 (July 2022) | What a headend does with a color: matching, several colors, the three color-only modes |
| RFC 9830 (September 2025) | Updates RFC 9012: the first two flag bits carry the color-only mode. Also carries policies in BGP |
| Your own BGP policy | Whether a received color may steer anything at all |

### Three conditions, and one of them is yours

RFC 9256 steers a route only if three things are true: the route has next hop N and color C, the
headend has a valid policy for color C and endpoint N, and **a local BGP policy allows that color to be
used for steering** ([RFC 9256
§8.4](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.4)). The third one matters. The community
is transitive, so a color can arrive from anyone who can send you a route. The tag is a request; the
headend decides whether to honor it.

The policy doesn't have to exist beforehand. A headend may build one on demand, when the first route
with a given color and next hop arrives and a local template maps that color to an objective ([RFC 9256
§8.5](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.5)). And a route may carry several colors.
Then the highest one with a valid policy wins, and the next highest is the fallback (§8.4.1).

Here is how it plays out. Egress PE `r5` advertises the Gold prefix `192.168.3.0/24` with next hop
`10.255.0.5` and `Color:00:100`. Headend `r1` looks up the policy `<endpoint 10.255.0.5, color
100>`. If that policy is active, `r1` steers Gold into its segment list (`[16006, 16005]`). The
uncolored Bulk prefix `192.168.2.0/24` has the same next hop. It resolves over the plain IS-IS
Node-SID (`[16005]`).

Step through automated steering of the Gold and Bulk prefixes from r5.

```show
title: Color 100 puts Gold into the policy; Bulk stays on the IGP
text: Step through r5's two BGP routes and r1's steering decision for each.
simplifies: The internal BGP (iBGP) UPDATE is drawn along one path. The policy (r1, 100, r5) is up with segment list 16006 · 16005 after PHP reduction, and the IGP shortest path runs north.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
tables:
  "r1: BGP routes via 10.255.0.5":
    columns: [prefix, color, resolved over]
    rows: []
simulate:
  - caption: r5 advertises Gold 192.168.3.0/24 with Color:00:100 and Bulk 192.168.2.0/24 with no color, both with next hop 10.255.0.5.
    send: [{path: [r5, r3, r2, r1], label: "BGP UPDATE", color: "#1c7ed6"}]
    tables: {"r1: BGP routes via 10.255.0.5": {set: [["192.168.3.0/24", "100", "?"], ["192.168.2.0/24", none, "?"]]}}
  - caption: For Gold, r1 looks up the policy (endpoint 10.255.0.5, color 100). It is up, so Gold traffic rides the policy's segment list.
    tables: {"r1: BGP routes via 10.255.0.5": {set: [["192.168.3.0/24", "100", "policy, 16006 · 16005"]]}}
    send: [{path: [r1, r4, r6, r5], label: "Gold", color: "#2b8a3e"}]
  - caption: Bulk has no color, so it resolves over r5's plain Node-SID and follows the IGP shortest path.
    tables: {"r1: BGP routes via 10.255.0.5": {set: [["192.168.2.0/24", none, "IS-IS, 16005"]]}}
    send: [{path: [r1, r2, r3, r5], label: "Bulk", color: "#e8590c"}]
```

What should happen when the policy is gone? Some traffic should get there anyway, on any path. For
other traffic, a different path with the same intent is better than none. The egress PE can state that
preference in the same community. If the matching `<next-hop, color>` policy goes down, the 2-bit **CO field** governs fallback (behavior in RFC 9256 §8.8.1; bit encoding in RFC 9830 §3):

| CO bits | Fallback order when `<N, C>` is unavailable | Typical use |
|---|---|---|
| `00` | Fall back directly to plain IGP shortest path to `N` | Soft intent (best-effort optimization) |
| `01` | Null-endpoint policy of the same address family (`<0.0.0.0, C>` for IPv4), then a null-endpoint policy of any family, else IGP | A catch-all policy per intent, such as one towards a default gateway (RFC 9830 §3) |
| `10` | As `01`, then *any* policy with color `C` (any endpoint) of the same family, then of any family, else IGP | "Any path with this intent beats the plain IGP" |
| `11` | Reserved; a receiver treats it as `00` (RFC 9830 §3) | Not used |

RFC 9256 recommends the plain next-hop-and-color match for most cases (§8.8.1). Notice also that every
row ends in "else IGP". The bits choose what to try *before* the shortest path, never to refuse it.

For traffic that must not take the shortest path at all, the tool is a property of the policy itself:
**drop-upon-invalid**. The policy and its BSID stay installed with an action to drop. RFC 9256 says
operators deployed it for pseudowires (emulated point-to-point circuits) that may only travel on a path
meeting certain constraints, and would rather lose the traffic than send it along the IGP path
([RFC 9256 §8.2](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.2)). A BGP policy can ask for the
same for colored routes (§8.8.3). In Service Level Agreement (SLA) terms, you choose between a broken
promise and an outage, and you should choose before the failure.

Step through what the CO bits decide when Gold's policy goes down.

```show
title: When the colored policy is gone
text: Step through Gold's fallback with CO bits 00, then 01.
simplifies: A null-endpoint policy (0.0.0.0, color 100) is assumed configured on r1 for the CO=01 case.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
tables:
  "r1: Gold 192.168.3.0/24":
    columns: [CO bits, "policy (r5, 100)", resolves over]
    rows:
      - ["00", up, "policy"]
simulate:
  - caption: The policy (r5, 100) goes down. With CO=00, r1 falls straight back to the plain IGP path to r5.
    tables: {"r1: Gold 192.168.3.0/24": {set: [["00", down, "IS-IS 16005"]]}}
    send: [{path: [r1, r2, r3, r5], label: "Gold (best effort)", color: "#e8590c"}]
  - caption: Had r5 sent CO=01, r1 would first try a null-endpoint policy (0.0.0.0, 100), and only then the IGP. No CO value drops the traffic; that takes drop-upon-invalid on the policy itself.
    tables: {"r1: Gold 192.168.3.0/24": {set: [["01", down, "policy (0.0.0.0, 100)"]]}}
    send: [{path: [r1, r4, r6, r5], label: "Gold (null endpoint)", color: "#2b8a3e"}]
```

```quiz
question: "r1 has an active policy (10.255.0.5, color 100). r5 advertises a route with color 200 and next hop 10.255.0.5. How is it forwarded?"
choices:
  - text: "Over the IGP shortest path, using r5's Node-SID: no policy matches (10.255.0.5, 200)"
    correct: true
    why: "Steering matches next hop and color together. With no matching policy and CO=00, the route resolves normally."
  - text: "Into the color-100 policy, because the endpoint matches"
    why: "The color is half of the key; color 200 is a different intent."
  - text: "It is dropped until a color-200 policy exists"
    why: "With no matching policy the route falls back to the IGP path. Only a policy that exists, is invalid and was configured for drop-upon-invalid drops traffic."
```

```quiz
question: "Why must an operator strip Color communities on routes received from an external BGP (eBGP) peer?"
choices:
  - text: "Color is transitive, so an outsider could tag its routes to ride your premium policies"
    correct: true
    why: "The headend steers on whatever color the route carries; letting customers set it hands them your traffic engineering."
  - text: "Because eBGP can't carry extended communities"
    why: "It can: transitive extended communities cross AS boundaries, which is exactly the risk."
  - text: "Because colors from outside break the BSID"
    why: "BSIDs are local labels; the risk is unauthorized steering, not label conflicts."
```

## Flexible Algorithm (RFC 9350)

Explicit SR-TE policies work well for a few high-value flows. But a full mesh of per-pair policies
across 500 PE routers needs up to `250,000` policies. Each one has to be computed somewhere, and
computed again when a link fails. **Flex-Algo** handles one kind of intent, "the best path under this
rule", inside the IGP itself. Every router computes one or more extra SPF trees, each with its own
metric type and link constraints. It advertises a separate Prefix-SID per algorithm.

A road atlas is a fair picture. Algorithm 0 is the ordinary map. Algorithm 128 is the same map with
every toll road painted out. Everyone who uses edition 128 finds the same best route without asking a
dispatcher, as long as all copies had the same roads painted out. Most of the protocol exists to
guarantee that last part.

Algorithm numbers `0–127` are registered by the Internet Engineering Task Force (IETF)
only through standards action; `0` is standard IGP SPF. **Flexible Algorithms use `128–255`** ([RFC 9350 §4](https://www.rfc-editor.org/rfc/rfc9350.html#section-4); [IANA registry](https://www.iana.org/assignments/igp-parameters/igp-parameters.xhtml#igp-algorithm-types)).

### Where Flex-Algo came from

RFC 9350 (February 2023) starts from a common mismatch. An operator sets its IGP metrics to reflect link bandwidth, but some user traffic is sensitive to delay, so the best IGP path is not the best path for that traffic. Other traffic must keep to links with particular attributes, which one metric can't express either. Until then such paths were built as traffic-engineered paths, installed in the forwarding tables beside or instead of the IGP's own ([RFC 9350 §1](https://www.rfc-editor.org/rfc/rfc9350.html#section-1)).

The RFC's decision: **let the IGP compute the constrained paths itself, on every router, and give a prefix one SID per algorithm, so that a single SID stands for the whole constrained path.** A headend that wants the low-delay path pushes one label instead of building a policy with its own segment list.

**What it buys:** no controller has to compute these paths and no headend has to hold them. When a link fails, the routers recompute the constrained tree just as they recompute the normal one. The backup paths of an algorithm must respect the same constraints as its primary paths ([RFC 9350 §14.1](https://www.rfc-editor.org/rfc/rfc9350.html#section-14.1)).

**What it costs:**

- **Each algorithm is one more of everything:** another SPF run, another SID on each participating router, another label entry per destination. The range allows 128 of them, but the RFC expects only a limited subset to be used ([RFC 9350 §15.5](https://www.rfc-editor.org/rfc/rfc9350.html#section-15.5)).
- **The rule is the same for everyone.** An algorithm can't treat one customer or one pair of PEs differently.
- **It still doesn't count traffic.** It picks a best path from link properties, not from load, so a popular algorithm can fill its own shortest path.

```show
title: "The best path by bandwidth is not the best by delay"
text: Step through a delay-sensitive flow on a bandwidth-based metric, a per-headend policy, then Flex-Algo.
simplifies: "The lesson's six routers. Which side has the high delay, and labels 16105 (index 105 for algorithm 128) and the policy's list, are examples in the style of the srmpls-flex-algo labs; IS-IS flooding and the FAD are not shown."
stage:
  nodes:
    r1: {at: [60, 140], label: "r1 (headend)"}
    r2: {at: [260, 40]}
    r3: {at: [460, 40]}
    r4: {at: [260, 240]}
    r6: {at: [460, 240]}
    r5: {at: [660, 140], label: "r5"}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
start:
  ports:
    r2:r3: {text: "high bandwidth, high delay", tone: muted}
simulate:
  - caption: "The IGP metric reflects bandwidth, so the shortest path runs north. The delay-sensitive flow follows it over the high-delay link."
    send: [{path: [r1, r2, r3, r5], label: "voice", color: "#e8590c"}]
    ports: {r2:r3: {text: "high delay", tone: bad}}
  - caption: "Before Flex-Algo: r1 holds a traffic-engineered policy with an explicit segment list south. Every headend that wants low delay needs its own."
    send: [{path: [r1, r4, r6, r5], label: "[16004][16006][16005]", color: "#7048e8"}]
  - caption: "With Flex-Algo, every router also computes algorithm 128, which leaves out the high-delay link. r5 advertises a second SID for it, index 105."
    ports: {r1:r4: {text: "algorithm 128 tree", tone: info}, r4:r6: {text: "algorithm 128 tree", tone: info}}
  - caption: "In the end r1 pushes one label, 16105, and every router along algorithm 128's tree forwards it south. RFC 9350 made that standard in 2023."
    send: [{path: [r1, r4, r6, r5], label: "[16105]", color: "#2b8a3e"}]
```

### Defining, electing and participating in a Flex-Algo

A normal IGP needs no agreement about *how* to compute: everyone adds up metrics. As soon as the rule
is configurable, the routers have to agree on it, or a packet can go in circles between two routers
that each think the other is closer. RFC 9350 leaves the rules themselves to you, for flexibility: you
define what a number means, and the routers tell each other
([RFC 9350 §4](https://www.rfc-editor.org/rfc/rfc9350.html#section-4)). That takes four building
blocks: what the rule is, whose version counts, who takes part, and how a packet says which rule it
wants.

1. **Flexible Algorithm Definition (FAD, RFC 9350 §5.1):** Advertised inside IS-IS Router Capability Type-Length-Value (TLV) 242, carrying four core fields plus optional constraint sub-TLVs:
   - **Flex-Algorithm (1 byte):** `128–255`.
   - **Metric-Type (1 byte):** answers "shortest by what measure?": `0` = IGP metric, `1` = Minimum Unidirectional Link Delay (RFC 8570), `2` = TE Default Metric.
   - **Calc-Type (1 byte):** `0` = standard SPF.
   - **Priority (1 byte):** `0–255` election priority.
   - **Sub-TLVs:** Exclude-Any, Include-Any, or Include-All Administrative Groups (RFC 9350 §6), or Exclude Shared Risk Link Groups (SRLGs). An administrative group is a tag on a link, also called an **affinity**; "Link attributes" below explains how it is set.
2. **Consistent FAD election (RFC 9350 §5.3):** Every router in the area must compute with the
   *exact same* FAD, or packets can loop. So routers elect one winning FAD per algorithm.
   - **The order:** **highest Priority** first, then **highest IS-IS System ID** on a tie.
   - **Who advertises:** only some of the participating routers need to, and the rest of the area
     follows. In this lesson's reasoning, a second advertiser keeps the algorithm defined if the first one fails.
   - **Who must leave:** a router that can't support the winning FAD (an unknown metric type, say)
     must stop participating in that algorithm.
3. **Participation (RFC 9350 §11):** A router signals that it participates in algorithm `128` by listing `128` in its IS-IS SR-Algorithm sub-TLV (RFC 8667 §3.2). Any router that does not advertise `128` is excluded from the algorithm 128 topology. Defining and taking part are separate settings: a router may advertise the FAD without participating, and its FAD still counts (§5.3).
4. **Per-algorithm Prefix-SIDs (RFC 9350 §14.1):** Each loopback advertises one Prefix-SID per algorithm (e.g., index `5` / label `16005` for Algorithm `0`, and index `105` / label `16105` for Algorithm `128`). The label itself encodes both *where* to go and *which constrained tree* to follow.

Two details deserve attention, because they cause surprises.

**Why priority exists.** Two routers may advertise different definitions for 128, for example halfway
through a change. The ordered rules give every router the same answer from the same database, with no
negotiation. The cost is that the election has no notion of *right*. A typing error with priority 255
beats a careful definition with priority 200. RFC 9350 lists the deliberate version, a definition
advertised at priority 255, as an attack, and points to
IS-IS authentication as the defense against outsiders. It adds that a router that has been taken over
passes authentication ([RFC 9350 §17](https://www.rfc-editor.org/rfc/rfc9350.html#section-17)).

**Changing a definition is a network-wide event.** It may make every router recompute and interrupt
the algorithm's traffic for a while, so the RFC asks you to plan for it. It also warns that being
*configured* to participate isn't the same as participating: a router that can't support the winning
definition drops out ([RFC 9350 §15.4](https://www.rfc-editor.org/rfc/rfc9350.html#section-15.4)). A
new constraint that one old router doesn't know can quietly remove that router from the algorithm.

Step through a FAD election and what participation means, on the same six routers.

```show
title: Electing the FAD for algorithm 128
text: Step through two routers advertising different definitions and every router choosing the same winner.
simplifies: "A throwaway run of srmpls-flex-algo-constraints: r1's FAD from Task 2, then r4 set to priority 250. Only the fields that decide the election are shown."
scene:
  type: table
  from: "srmpls-flex-algo-constraints (throwaway run), FRR 10.4.1 show isis flex-algo 128 on r1 and r4"
tables:
  "definitions (FADs) for 128":
    columns: [source, priority, metric type, exclude-any]
    rows:
      - ["0000.0000.0001 (r1)", "200", igp, "bit 0"]
  "Who runs which definition":
    columns: [router, source, equal to local]
    rows:
      - [r1, "0000.0000.0001", "yes"]
      - [r4, "0000.0000.0001", "no"]
simulate:
  - caption: "r1 advertises a definition for 128 (a Flex-Algo Definition, FAD, in TLV 242): priority 200, IGP metric, leave out links with admin-group bit 0. It is the only candidate, so r1 and r4 both run it. Equal to local compares the winner with a router's own settings for 128, advertised or not. r4's settings lack the bit-0 exclusion, so it reads no."
    mark: {"definitions (FADs) for 128": {"0000.0000.0001 (r1)": ok}}
  - caption: "r4 now advertises its own definition for 128, priority 250, which leaves nothing out."
    tables: {"definitions (FADs) for 128": {set: [["0000.0000.0004 (r4)", "250", igp, "not-set"]]}}
  - caption: "Every router compares the candidates by priority, then by highest System ID. 250 beats 200, so both r1 and r4 now run r4's definition, and the constraint is gone area-wide."
    tables: {"Who runs which definition": {set: [[r1, "0000.0000.0004", "no"], [r4, "0000.0000.0004", "yes"]]}}
    mark: {"definitions (FADs) for 128": {"0000.0000.0004 (r4)": ok, "0000.0000.0001 (r1)": muted}}
  - caption: "Taking part is a separate signal: every router lists 128 in its SR-Algorithm sub-TLV and advertises a second Prefix-SID, such as r4's index 104 next to index 4."
    tables: {"Who runs which definition": {set: [[r4, "0000.0000.0004", "yes · index 104"]]}}
```

```quiz
question: "r1 and r2 both advertise a FAD for 128 with priority 200. Which one does every router use?"
choices:
  - text: "r2's: on a priority tie, the highest System ID wins, and 0000.0000.0002 > 0000.0000.0001"
    correct: true
    why: "Every router applies the same rule, so they all compute the same tree and avoid loops."
  - text: "r1's, because it was advertised first"
    why: "Timing would make routers disagree; RFC 9350 uses priority, then System ID."
  - text: "Each router uses the one from its nearest neighbor"
    why: "That could give different trees on neighboring routers and loop packets. The election is area-wide and deterministic."
```

<details class="deeper"><summary>Going deeper: the FAD on the wire, and where a delay metric comes from</summary>

The FAD is IS-IS sub-TLV 26 inside Router Capability TLV 242 (RFC 9350 §5.1). For "algorithm 128,
minimize delay, priority 200" the fixed part is four bytes after type and length:

| Byte | Field | Value |
|---|---|---|
| 1 | Flex-Algorithm | `128` (`0x80`) |
| 2 | Metric-Type | `1` (min unidirectional link delay) |
| 3 | Calc-Type | `0` (SPF) |
| 4 | Priority | `200` (`0xC8`) |

Constraints follow as sub-sub-TLVs: Exclude Admin Group (type 1), Include-Any (2), Include-All (3),
Definition Flags (4, whose M-flag says to use per-algorithm prefix metrics between areas) and
Exclude SRLG (5). A router that doesn't understand one of them must stop participating (§5.3),
because computing a different tree from its neighbors would create loops.

**Delay values.** Metric-Type 1 uses the Min Delay field of the Min/Max Unidirectional Link Delay
sub-TLV (type 34, RFC 8570 §4.2), a 24-bit value in microseconds. The field is a measured value, and implementations may also let you override it statically (RFC 8570 §9). One active measurement protocol is the Two-Way Active Measurement Protocol (RFC 5357). If a
link has no delay advertised, an algorithm using delay prunes it (§13, rule 5): a missing metric
is never treated as zero.

</details>

### Choosing a metric, or a constraint

A definition can shape paths in two ways, and they fail differently. A **metric** ranks links: a slow
link is unattractive, but is still used if nothing better is left. A **constraint** removes links: an
excluded link is never used, even if that leaves no path at all. RFC 9843 puts it as a rule of thumb:
strict constraints fit when there is an absolute requirement to avoid part of the network even during
failures, and a high metric fits when the requirement is softer ([RFC 9843
§1](https://www.rfc-editor.org/rfc/rfc9843.html#section-1)).

RFC 9350 started with three metrics. Each answers a different need:

| Metric type | Measures | Use it when |
|---|---|---|
| 0, IGP metric | Whatever the operator already configured | Only the constraint differs, such as "stay on plane A" |
| 1, minimum link delay | The link's delay in microseconds | Delay is what the user feels |
| 2, traffic engineering metric | A second, freely assigned number per link | You want your own ranking without touching the IGP metric |

RFC 9843 (September 2025) added a bandwidth metric, metric types that operators can define themselves,
and constraints that leave out links that are too slow or have too much delay. Its opening example is
large flows that should never land on small links, even during failures. RFC 9917 (January 2026) added
constraints on the affinities of a link's *reverse* direction.

Check what your routers support before you design with these. The FRR 10.4 guide says only the IGP
metric works. A definition with the traffic engineering or delay metric is advertised, but the
algorithm is disabled on the FRR router itself ([FRR IS-IS
documentation](https://github.com/FRRouting/frr/blob/frr-10.4.1/doc/user/isisd.rst)). The labs
therefore use the IGP metric plus an affinity.

### Link attributes (ASLA) and pruning order (RFC 9350 §12–§13)

To exclude or include links, operators tag interfaces with **Extended Administrative Groups** (RFC
7308). These are a bit mask of named affinities, such as bit `0` = `HIGH-DELAY`. The protocol gives a
bit no meaning; the name exists only in your configuration. "Extended" is there because the original
mask had 32 bits. One operator gave every metropolitan area its own bit, Seattle, Dallas, Chicago and
so on, and 32 bits run out quickly that way ([RFC 7308
§1](https://www.rfc-editor.org/rfc/rfc7308.html#section-1)).

RFC 9350 §12 says
where routers advertise the link attributes Flex-Algo uses: in an **Application-Specific Link
Attributes (ASLA)** sub-TLV (RFC 8919), with the **Flex-Algo application bit (`0x10`, bit 3)** set.
That keeps Flex-Algo's attributes apart from older RSVP-TE ones.

Why bother? Link attributes were first advertised for RSVP-TE alone. An RSVP-TE headend that saw them
on a link took that as proof that RSVP-TE ran there. Advertise the same attributes for another purpose
on a link without RSVP-TE, and the headend tries to build a tunnel across it and fails. Nor could one
link carry two different values for two applications ([RFC 9479
§1](https://www.rfc-editor.org/rfc/rfc9479.html#section-1)). RFC 9479 replaced RFC 8919 in October
2023; RFC 9350 is older, so it still names RFC 8919. The cost is one more way to go wrong: a tag that is
advertised without the Flex-Algo bit doesn't count as a Flex-Algo attribute.

Before running SPF for algorithm `128`, every participating router prunes the Link-State Database (LSDB) in a strict order (RFC 9350 §13):

```mermaid
flowchart LR
  LSDB[(IS-IS LSDB)] --> E1["1. Drop non-participating<br/>routers"]
  E1 --> E2["2. Drop links matching<br/>Exclude-Any or an excluded SRLG"]
  E2 --> E3["3. Keep only links matching<br/>Include-Any / Include-All"]
  E3 --> E4["4. Drop links with no value<br/>for the FAD's metric"]
  E4 --> SPF["5. Run SPF using<br/>FAD Metric-Type"]
```

Sometimes a destination has no surviving path in algorithm `128`. Then RFC 9350 §14.1 says traffic meant for
algorithm `128` paths **must be dropped** when no such path exists. Algorithm `0` does not take over.

That sounds harsh, but in this lesson's reading the label is a promise. If 128 means "never cross this link", quietly using
algorithm 0 would break the promise at the very moment nobody is looking. The price is that a strict
constraint can cut off a destination that is still perfectly reachable. So before you exclude a link,
ask which single failure would leave the algorithm with no path.

BGP can still move *new* traffic, though. Say a service route resolves through a policy that goes
inactive when the algorithm `128` label disappears. BGP fallback may then send new packets over
Algorithm `0`, unless a policy blocks that (the default for an invalid policy is in [RFC 9256 §8.1](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.1); drop-upon-invalid is §8.8.3).

Step through algorithm 128 with an Exclude-Any constraint on a link tagged `HIGH-DELAY`.

```show
title: Pruning, then SPF, for algorithm 128
text: Step through the pruning order and the one-label path for 16105, then a path that no longer exists.
simplifies: r2–r3 carries the high-delay affinity (bit 0) in an ASLA sub-TLV; the FAD excludes it. Metrics are not shown.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
tables:
  "Algorithm 128 SPF on r1":
    columns: [step, result]
    rows: []
simulate:
  - caption: Step 1, drop routers that don't list 128. All six participate, so nothing is dropped.
    tables: {"Algorithm 128 SPF on r1": {set: [["1. participants", all six]]}}
  - caption: Step 2, drop links matching Exclude-Any. r2–r3 carries the high-delay affinity, so it leaves the algorithm-128 graph (algorithm 0 still uses it).
    links: {r2:r3: blocked}
    ports: {r2:r3: {text: high delay, tone: bad}}
    tables: {"Algorithm 128 SPF on r1": {set: [["2. Exclude-Any", "r2–r3 removed"]]}}
  - caption: SPF on what is left gives the south path. A packet with the single label 16105 follows it, and every router agrees because they computed the same pruned tree.
    tables: {"Algorithm 128 SPF on r1": {set: [["3-4. SPF", "r1, r4, r6, r5"]]}}
    send: [{path: [r1, r4, r6, r5], label: "16105", color: "#2b8a3e"}]
  - caption: Now r4–r6 also fails. Algorithm 128 has no path left to r5, so packets carrying 16105 are dropped rather than leaking onto the north path of algorithm 0.
    links: {r4:r6: down}
    send: [{path: [r1, r4], label: "16105", color: "#2b8a3e", drop: "no algo-128 path"}]
```

```quiz
question: "A participating router does not support the winning FAD's metric type. What must it do?"
choices:
  - text: "Stop participating in that algorithm, so it is left out of the algorithm's tree"
    correct: true
    why: "Computing with a different definition could make it disagree with its neighbors and loop packets."
  - text: "Compute algorithm 128 with the IGP metric instead"
    why: "Using a different metric than everyone else is exactly what causes inconsistent trees."
  - text: "Advertise its own FAD with priority 255"
    why: "That would override the area's definition for everyone, the 'rogue FAD' problem."
```

```quiz
question: "Algorithm 128 loses its last path to r5. What happens to packets that arrive carrying 16105?"
choices:
  - text: "They are dropped"
    correct: true
    why: "RFC 9350 forbids silently forwarding them over algorithm 0, which may violate the constraint, such as avoiding a link."
  - text: "They fall back to the algorithm 0 path"
    why: "The label demands the constrained tree; leaking onto another tree would break the promise the constraint makes."
  - text: "They are sent to r1 for re-routing"
    why: "There's no such mechanism; BGP may later re-resolve new traffic, but labeled packets in flight are dropped."
```

## Choosing between SR-TE policies and Flex-Algo

| Criterion | Explicit SR-TE Policies (RFC 9256) | Flexible Algorithm (RFC 9350) |
|---|---|---|
| Label stack depth | Multiple labels (depends on hops pinned) | **1 label** per destination (`16105`) |
| State at scale (500 PEs) | Up to `N²` headend policies | 1 FAD + 1 extra Prefix-SID per PE |
| Path control | Exact hop-by-hop or link-by-link pinning, weighted ECMP | Topology-wide constraint (low delay, avoid affinity) |
| Reroute after topology change | Headend/PCE must recompute or switch candidate path | IGP recomputes the constrained tree automatically |
| Best fit | Bandwidth-engineered flows, strict hop pinning, controller-driven TE | Domain-wide latency planes, disjoint dual-plane slices |

The two also work together. Flex-Algo builds the domain-wide planes (low latency, or
disjoint paths) with single-label forwarding. SR-TE policies then steer specific BGP colors onto
them. Such a policy can carry a single Flex-Algo SID, or several. A design document by the SR Policy
authors gives the case where that matters: the path crosses two IGP domains, each with its own
Flex-Algo, and the policy lists one Flex-Algo SID per domain to stay inside the constraint end to end
([SR Policy considerations, draft 09
§7](https://www.ietf.org/archive/id/draft-filsfils-spring-sr-policy-considerations-09.txt)).

Neither one replaces bandwidth management. RFC 9843 says so even of its bandwidth metric: it reflects a
link's total capacity, not its current load, and doesn't replace a controller with a live view of the
network ([RFC 9843 §1](https://www.rfc-editor.org/rfc/rfc9843.html#section-1)).

```quiz
question: "A provider wants a low-latency plane to every one of 500 PEs. Why does Flex-Algo scale better than explicit policies?"
choices:
  - text: "One FAD and one extra Prefix-SID per PE gives every PE a low-latency path, with no per-pair policy"
    correct: true
    why: "Policies grow with PE pairs (up to N²). Flex-Algo is one more tree computed by the IGP itself."
  - text: "Flex-Algo needs no IGP"
    why: "Flex-Algo lives inside the IGP; it computes extra trees from the same link-state database."
  - text: "Flex-Algo pins every hop exactly"
    why: "Pinning exact hops is what explicit policies do; Flex-Algo applies a topology-wide rule."
```

## Seen in a running lab

In `srmpls-traffic-engineering-color-steering`, `r1` holds one policy towards `r5` with two
candidate paths, and `r5` tags the Gold prefix with color 100:

```text
r1# show sr-te policy detail

Endpoint: 10.255.0.5  Color: 100  Name:   BSID: 24001  Status: Active
    Preference: 100  Name: BACKUP  Type: explicit  Segment-List: VIA-NORTH  Protocol-Origin: Local
  * Preference: 200  Name: PRIMARY  Type: explicit  Segment-List: VIA-SOUTH  Protocol-Origin: Local

r1# show bgp ipv4 unicast 192.168.3.0/24
...
    10.255.0.5 (metric 40) from 10.255.0.5 (10.255.0.5)
      Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
      Extended Community: Color:00:100
...
r1# show ip route 192.168.3.0/24
...
  *   10.0.2.1, via eth2, label 16006/16005, weight 1

r1# show ip route 192.168.2.0/24
...
  *   10.0.1.1, via eth1, label 16005, weight 1

r1# show mpls table
...
 24001          SR-TE       10.0.2.1  16006/16005
```

What the output shows:

- The policy is keyed by `<color 100, endpoint 10.255.0.5>`. The `*` marks the active candidate
  path, `PRIMARY`, chosen for its higher preference.
- `Color:00:100` is the Color Extended Community: CO bits `00`, color `100`.
- The Gold route matches the policy and leaves on `eth2` (south, towards `r4`). Uncolored Bulk
  follows the IGP's best path north, with the single label `16005`.
- `VIA-SOUTH` is configured as `16004, 16006, 16005`, yet only `16006/16005` is pushed. `16004` is
  the neighbor `r4`'s Node-SID, which PHP would remove at once. So `r1` drops it and sends the
  packet to `r4` directly.
- The BSID `24001` sits in the label table with the same stack.

In `srmpls-flex-algo-low-latency`, algorithm 128 excludes links carrying the `HIGH-DELAY` affinity
(bit 0, set on the delayed `r2–r3` link), and `r5` advertises a second Prefix-SID for it:

```text
r1# show isis database detail r5.00-00
...
  Extended IP Reachability: 10.255.0.5/32 (Metric: 10)
    Subtlvs:
      SR Prefix-SID Index: 5, Algorithm: 0, Flags: NODE PHP
      SR Prefix-SID Index: 105, Algorithm: 128, Flags: NODE PHP
...
r1# show isis flex-algo
Area core: Algorithm 128
...
 Elected and running Flexible-Algorithm Definition:
  Source: 0000.0000.0001
  Priority: 200
...
  Metric type: igp
...
  Exclude-any admin-group: 0x00000001
            Bit positions: 0
...
r1# show mpls table
...
 16005          SR (IS-IS)  10.0.1.1  16005
...
 16105          SR (IS-IS)  10.0.2.1  16105
...
```

One loopback, two SIDs: index 5 for the default algorithm and index 105 for algorithm 128. `r1`
won the Flexible Algorithm Definition election (it is the `Source`, priority 200). Label `16005`
follows the IGP metric north, while `16105` leaves south via `10.0.2.1`, because algorithm 128's
tree is computed without the excluded `r2–r3` link. In this lab the Gold route resolves to
`label 16105` through an SR policy whose segment list is just that one SID.

## What goes wrong and how you see it

- **Headend-only validation blind spot.** An explicit SR-TE candidate path stays `Active` as long
  as its *first* segment resolves on the headend. A link further down can break while the first hop
  stays up. Then traffic is silently dropped, unless **Seamless Bidirectional Forwarding Detection
  (S-BFD, RFC 7880)** checks the whole policy path end to end.
- **One-way steering.** A policy only on `r1` puts `r1 → r5` traffic on the low-latency plane. Return
  traffic, `r5 → r1`, still takes the slow default path. Only one direction of the round trip gets
  faster.
- **Rogue high-priority FAD.** The highest-priority FAD wins area-wide. So one misconfigured router
  advertising a conflicting FAD at priority `255` rewrites every router's algorithm `128` paths at
  once.
- **Untrusted BGP Color communities.** Color (`0x030b`) is a transitive extended community. Accept
  it from an eBGP peer and outsiders can steer their bulk traffic onto your premium tunnels. Strip
  it at the edge.

Step through the headend-only validation blind spot.

```show
title: An explicit path breaks beyond its first segment
text: Step through a failure on r6–r5 while PRIMARY's first segment still resolves on r1.
simplifies: PRIMARY's list pins r6 and then r5's link from r6 with an Adj-SID, so IS-IS can't route around the failure. No S-BFD is running.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
tables:
  "r1: policy (r5, 100)":
    columns: [candidate path, state]
    rows:
      - [PRIMARY, "valid · active"]
simulate:
  - caption: PRIMARY's first segment resolves via r4, so r1 considers the path valid and sends Gold traffic along it.
    send: [{path: [r1, r4, r6, r5], label: "Gold", color: "#2b8a3e"}]
  - caption: The r6–r5 link fails. r1's first segment still resolves, so the policy stays active.
    links: {r6:r5: down}
    ports: {r6:r5: {text: down, tone: muted}}
  - caption: Traffic follows the pinned path and dies at r6. Seamless BFD probing along the whole policy would have caught this and switched to BACKUP.
    send: [{path: [r1, r4, r6, r5], label: "Gold", color: "#2b8a3e", drop: "link down at r6"}]
```

```quiz
question: "A policy is configured only on r1 toward r5, using the low-latency path. What happens to round-trip delay between the sites?"
choices:
  - text: "Only the r1-to-r5 direction improves; r5's replies still take r5's default path"
    correct: true
    why: "SR policies are unidirectional. For both directions, r5 needs its own policy toward r1."
  - text: "Both directions improve, because the reply follows the same path back"
    why: "Nothing makes return traffic follow the forward path; r5 routes by its own tables."
  - text: "Neither direction improves until both ends are configured"
    why: "The forward direction is steered as soon as r1's policy is active."
```

## Summary

- With SR-TE only the headend knows the path. The core keeps no tunnel state, but it can't reserve bandwidth for a policy or refuse it either.
- An SR Policy is identified by headend, color and endpoint. By RFC 9256, the valid candidate path with the highest preference carries the traffic.
- FRR 10.4.1 ranks paths by preference without asking whether the first label resolves, so check which path is really active.
- A Binding SID is one label that stands for the whole policy. It can stay the same while the path behind it changes.
- A headend steers a BGP route into a policy when the route's next hop and color match a valid policy and local BGP policy allows it.
- The Color-Only bits choose what to try before the IGP shortest path. To refuse the IGP path, use drop-upon-invalid.
- Flex-Algo makes every router compute an extra tree under one shared definition, and one Prefix-SID per algorithm selects that tree. The definition with the highest priority wins.
- If an algorithm has no path left, its packets are dropped. They don't move to algorithm 0.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Headend | The router that holds a policy and pushes its segment list | SR Policy architecture (RFC 9256) |
| Color | A 32-bit number that stands for an intent, carried by both a policy and a BGP route | SR Policy architecture (RFC 9256) |
| Candidate path | One of the ranked routes a policy may use | Candidate paths and preference selection |
| Preference | The rank of a candidate path; higher is better, 100 by default | Candidate paths and preference selection |
| Binding Segment Identifier (BSID) | A local label bound to a policy | The Binding SID and first-segment PHP reduction |
| Color Extended Community | The BGP tag that carries the color with a route | BGP Color-based Automated Steering (RFC 9256 §8.4) |
| Null endpoint | The all-zeros endpoint of a policy that matches on color alone | SR Policy architecture (RFC 9256) |
| Drop-upon-invalid | A policy option: drop the traffic when the policy is invalid | Three conditions, and one of them is yours |
| Flexible Algorithm Definition (FAD) | The metric, calculation type, priority and constraints of one algorithm | Defining, electing and participating in a Flex-Algo |
| Participation | A router lists the algorithm's number, so it belongs to that algorithm's topology | Defining, electing and participating in a Flex-Algo |
| Affinity (administrative group) | A bit that tags a link, so a definition can exclude or include it | Link attributes (ASLA) and pruning order (RFC 9350 §12–§13) |
| Application-Specific Link Attributes (ASLA) | The sub-TLV that says which application a link attribute is for | Link attributes (ASLA) and pruning order (RFC 9350 §12–§13) |

## Check your understanding

1. Headend `r1` has two valid candidate paths for `<color 100, endpoint 10.255.0.5>`: `BACKUP` (preference `100`, Local) and `PRIMARY` (preference `200`, PCEP). Which one becomes active, and what happens to BSID `24001`?

   <details class="deeper"><summary>Answer</summary>

   `PRIMARY` wins because preference (`200 > 100`) is evaluated before Protocol-Origin. BSID `24001` stays `24001`, while its underlying LFIB next hop and label stack switch to `PRIMARY`'s segment list.

   </details>

2. Why does a router strip the first label (`16004`) from `[16004, 16006, 16005]` when `r4` is directly connected with PHP enabled?

   <details class="deeper"><summary>Answer</summary>

   `r1` is already the penultimate hop for `16004` (`r4`), whose LFIB action is `implicit-null` (pop). Stripping `16004` at `r1` sends the packet directly out the link to `r4` with `[16006, 16005]`, saving 4 bytes of MPLS header overhead.

   </details>

3. Two routers advertise a FAD for algorithm `128`: `r1` at priority `200` (excluding bit 0) and `r4` at priority `250` (no constraints). Which definition does `r6` run?

   <details class="deeper"><summary>Answer</summary>

   `r4`'s definition. Every router elects the highest-priority FAD (`250 > 200`), so the whole area drops the bit-0 exclusion and algorithm `128` reverts to the unconstrained topology.

   </details>

4. Why is Flex-Algo preferred over explicit SR-TE policies when you want every PE in a 500-router backbone to have a low-latency path to every other PE?

   <details class="deeper"><summary>Answer</summary>

   Flex-Algo requires only one FAD and one extra Prefix-SID per PE (500 labels, single-label forwarding, automatic IGP rerouting), whereas explicit SR-TE would require up to 250,000 per-pair policies.

   </details>

## Where you'll see this

- `srmpls-traffic-engineering-sr-policies`: building `<headend, color, endpoint>` policies, explicit segment lists, and BSIDs with first-segment PHP reduction.
- `srmpls-traffic-engineering-candidate-paths`: preference-based candidate-path selection and BSID switchover.
- `srmpls-traffic-engineering-color-steering`: tagging prefixes with BGP Color Extended Communities (`0x030b`) and steering them on the headend.
- `srmpls-flex-algo-definitions`: FAD advertisement, election, participation, and per-algorithm Prefix-SIDs.
- `srmpls-flex-algo-constraints`: tagging links with Extended Admin Groups in ASLA and pruning links in algorithm `128`.
- `srmpls-flex-algo-low-latency`: steering Gold onto a single-label Flex-Algo SID and testing failure fallback.
- `srmpls-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 2702 §2.3](https://www.rfc-editor.org/rfc/rfc2702.html#section-2.3): Requirements for Traffic Engineering Over MPLS, D. Awduche and others, UUNET, September 1999; why shortest-path IGPs cause congestion
- [RFC 3209 §2.5, §4.7.3](https://www.rfc-editor.org/rfc/rfc3209.html#section-4.7.3): RSVP-TE, December 2001; what identifies a tunnel, and admission control at each hop
- [RFC 5439 §2.3, §5.1](https://www.rfc-editor.org/rfc/rfc5439.html#section-5.1): An Analysis of Scaling Issues in MPLS-TE Core Networks, February 2009; soft state, and tunnel counts for 1,000 PEs
- [RFC 7855 §1, §3.3](https://www.rfc-editor.org/rfc/rfc7855.html#section-3.3): the problem statement and requirements for segment routing, May 2016
- [RFC 8426 §1](https://www.rfc-editor.org/rfc/rfc8426.html#section-1): RSVP-TE and SR in one network, and the "dark bandwidth" problem
- [RFC 9256 §2.1, §8.2–§8.5, §8.8.3, §9.3](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.4): July 2022; the policy key, drop-upon-invalid, packets arriving on a BSID, the three steering conditions, on-demand policies, backup candidate paths
- [RFC 8402 §5](https://www.rfc-editor.org/rfc/rfc8402.html#section-5): what a Binding SID is for
- [RFC 5512 §4.3.1–§4.4](https://www.rfc-editor.org/rfc/rfc5512.html#section-4.3.1), [RFC 9012 §4.3](https://www.rfc-editor.org/rfc/rfc9012.html#section-4.3): the first and the current definition of the Color Extended Community
- [RFC 9830 §1–§2.1, §4.2.2](https://www.rfc-editor.org/rfc/rfc9830.html#section-1): Advertising Segment Routing Policies in BGP, September 2025; one route per candidate path, and which headend may use it
- [RFC 9350 §4, §14.1, §15.4, §15.5, §17](https://www.rfc-editor.org/rfc/rfc9350.html#section-15.4): why definitions must agree, no fallback to another algorithm, changing a definition, how many algorithms, hijacking with priority 255
- [RFC 9843 §1](https://www.rfc-editor.org/rfc/rfc9843.html#section-1): Flexible Algorithm bandwidth and delay metrics and constraints, September 2025; [RFC 9917](https://www.rfc-editor.org/rfc/rfc9917.html): reverse affinity constraint, January 2026
- [RFC 9479 §1](https://www.rfc-editor.org/rfc/rfc9479.html#section-1): IS-IS Application-Specific Link Attributes, October 2023, which obsoletes RFC 8919
- [RFC 7308 §1](https://www.rfc-editor.org/rfc/rfc7308.html#section-1): Extended Administrative Groups, and why 32 were too few
- [SR Policy Implementation and Deployment Considerations, draft 09, §7](https://www.ietf.org/archive/id/draft-filsfils-spring-sr-policy-considerations-09.txt): an expired Internet-Draft, April 2022; Flex-Algo SIDs inside SR Policies
- [RFC 7880](https://www.rfc-editor.org/rfc/rfc7880.html): Seamless Bidirectional Forwarding Detection, July 2016; [RFC 8667](https://www.rfc-editor.org/rfc/rfc8667.html): IS-IS extensions for segment routing
- FRR 10.4.1 source, read but not run for these points: [pathd/pathd.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pathd/pathd.c) (how the best candidate path is picked), [zebra/zebra_srte.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_srte.c) (first-label lookup and status)
- [FRR 10.4.1 IS-IS documentation](https://github.com/FRRouting/frr/blob/frr-10.4.1/doc/user/isisd.rst): Flex-Algo support, IGP metric only
- [RFC 9256 §2.3, §2.7, §2.9, §2.10](https://www.rfc-editor.org/rfc/rfc9256.html#section-2.9): Protocol-Origin defaults, default preference 100, candidate path tie-breaks and re-selection, policy validity
- [RFC 9256 §5.1–§5.2](https://www.rfc-editor.org/rfc/rfc9256.html#section-5.1): when an explicit segment list is invalid; dynamic candidate paths
- [RFC 9256 §6.2, §6.2.1](https://www.rfc-editor.org/rfc/rfc9256.html#section-6.2): where BSIDs come from and why a dynamic BSID survives candidate-path changes
- [RFC 9256 §8.8.1](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.8.1): color-only steering fallbacks; [RFC 9830 §2.1, §3](https://www.rfc-editor.org/rfc/rfc9830.html#section-3): SR Policy SAFI 73, the C and O bits, Type 3 treated as Type 0
- [RFC 8664](https://www.rfc-editor.org/rfc/rfc8664.html): PCEP extensions for Segment Routing, the SR Explicit Route Object
- [RFC 9350 §1, §5.1, §5.3, §6, §13](https://www.rfc-editor.org/rfc/rfc9350.html#section-13): February 2023, authors from Cisco, Juniper and Edward Jones; §1: IGP metric reflecting bandwidth while traffic is delay-sensitive, affinity constraints, such paths installed as traffic-engineered paths, a Prefix-SID that represents a path computed for one Flex-Algorithm; the FAD sub-TLV, stopping participation, constraint sub-sub-TLVs, pruning rules
- [RFC 8570 §4.2, §9](https://www.rfc-editor.org/rfc/rfc8570.html#section-4.2): Min/Max Unidirectional Link Delay sub-TLV, 24-bit microseconds, static override; [RFC 5357](https://www.rfc-editor.org/rfc/rfc5357.html): Two-Way Active Measurement Protocol
- [RFC 9256 §2.2, §8.1, §8.3](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.3): segment list from headend to endpoint, default on policy invalidation, first-segment handling for a BSID; [RFC 5439 §2.3](https://www.rfc-editor.org/rfc/rfc5439.html#section-2.3): refresh reduction
- [RFC 9350 §4](https://www.rfc-editor.org/rfc/rfc9350.html#section-4) and the [IANA IGP Algorithm Types registry](https://www.iana.org/assignments/igp-parameters/igp-parameters.xhtml#igp-algorithm-types): 0 and 1 assigned by standards action, 128–255 for Flex-Algorithms
