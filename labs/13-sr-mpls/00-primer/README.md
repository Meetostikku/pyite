# Segment routing basics

The Multiprotocol Label Switching (MPLS) module built label paths with a separate protocol, the
Label Distribution Protocol (LDP). Segment routing (SR) keeps the labels and the fast core but
drops LDP: the routing protocol the core already runs hands out the labels itself. And because
the ingress router can write a whole route into the packet, the same idea gives fast reroute and
traffic engineering. This lesson comes first: the ideas and the words, with no commands.

## The problem with LDP

LDP works, but it's one more protocol on every router, with its own neighbours, sessions and
failures. Worse, it must stay in step with the Interior Gateway Protocol (IGP): when the IGP moves
traffic onto a link where LDP isn't ready, packets are dropped.

And LDP can only follow the IGP's shortest path. To send some traffic another way, say video over
the long, empty path, providers added a second protocol, Resource Reservation Protocol - Traffic
Engineering (RSVP-TE), which keeps state for every tunnel on every router along it. Big networks had
tens of thousands of tunnels to keep alive.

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

In SR-MPLS, the version in this module, a SID is a 20-bit MPLS label carried inside a 4-byte shim header (Label, 3-bit Traffic Class, 1-bit Bottom-of-Stack flag `S`, and 8-bit Time to Live), and the list is a **label stack**. Because core routers switch packets purely on the top MPLS label, they do not need Border Gateway Protocol (BGP) customer routes — a design called a **BGP-free core**. The next module carries the same idea in IPv6 addresses instead.

## Who hands out the SIDs?

The IGP does: here Intermediate System to Intermediate System (IS-IS). Segment routing adds a few
fields to the link-state information IS-IS already floods. Every router learns every other router's
SIDs from the same database it uses to compute routes, so labels and routes can't get out of step.
There's no LDP, and no separate label session to break.

```mermaid
flowchart TD
  ISIS["IS-IS link-state database:<br/>routes and SIDs together"] --> R1["r1: same SIDs"]
  ISIS --> R2["r2: same SIDs"]
  ISIS --> R3["r3: same SIDs"]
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

Unlike LDP's labels, which change at every hop, label 16005 stays 16005 all the way to r5 when every
router uses the same SRGB, which operators always arrange. A router with a different SRGB still
works, because its neighbours compute its label from its own base. Two routers claiming the same
index, though, break forwarding for both: a classic fault in the troubleshooting lab.

## Adjacency SIDs: this exact link

An **adjacency SID** means "send it out of this particular link". It's **local**: only the router
that owns the link understands it. Routers pick these labels themselves, outside the SRGB, from a
local block, the **Segment Routing Local Block (SRLB)**, or from their dynamic labels.

| | Prefix (node) SID | Adjacency SID |
|---|---|---|
| Means | "go to r5, shortest path" | "out of r5's link to r4" |
| Scope | global, every router | local, one router |
| Label | SRGB base + index, e.g. 16005 | the router's own pick, e.g. 15001 |

Put them together and you can say anything. The stack `16005, 15001, 16003` reads: shortest path to
r5, then over r5's link to r4, then shortest path to r3.

```mermaid
flowchart TD
  A["r1 pushes 16005 · 15001 · 16003"] --> B["to r5 by the shortest path<br/>(16005 popped)"]
  B --> C["r5 sends it over its link to r4<br/>(15001 popped)"]
  C --> D["shortest path to r3<br/>(16003, popped before r3)"]
```

## Popping at the end

As with LDP, the router before the destination normally pops the last label, Penultimate Hop
Popping (PHP), so the destination does one Internet Protocol (IP) lookup. That's the default. Flags on the
prefix SID change it: one turns PHP off, and another asks for an explicit null, a label kept on
for its priority bits. The labs show the flags in IS-IS and their effect on the wire.

## Fast reroute: the problem

When a link fails, the routers at both ends notice, flood the news, and every router recomputes.
That takes from a few hundred milliseconds to a few seconds, and traffic sent in the meantime is
lost. Voice calls drop; a stock exchange notices.

The fix is to have a backup ready before anything fails. The router next to the link, the **Point
of Local Repair (PLR)**, precomputes where to send traffic if its link goes, and switches to it in
milliseconds, while the rest of the network catches up.

Fast detection matters too: Bidirectional Forwarding Detection (BFD) sends tiny Hellos every few
milliseconds, so a dead link is noticed in tens of milliseconds rather than seconds.

## LFA, P-space and Q-space

The simplest backup is a **Loop-Free Alternate (LFA)**: a neighbour whose own shortest path to the
destination doesn't come back through the failed link. Hand it the packet and it gets there.

In many topologies, rings in particular, no neighbour qualifies: each would send the packet back to
the PLR, a loop. Two sets of routers help reason about this:

- **P-space**: routers the PLR can reach by its normal shortest paths without using the failed link;
- **Q-space**: routers that reach the destination without using it.

A router in both, the **P-space and Q-space intersection (PQ)** node, is a perfect tunnel end: get the
packet there and it carries on safely. But sometimes P-space and Q-space don't meet at all.

## TI-LFA: write the detour into the packet

**Topology-Independent Loop-Free Alternate (TI-LFA)** closes the gap with segments. The PLR
computes the path traffic will take *after* the network reconverges, and pushes the SIDs that force
packets onto it now: a node SID to the last router in P-space, then an adjacency SID across to the
first router in Q-space if they aren't the same. That works in any topology, hence the name.

```mermaid
flowchart TD
  R1["r1 (PLR): link r1–r2 fails"] --> R6["r6"]
  R6 --> R5["r5: last router in P-space"]
  R5 -->|"adjacency SID"| R4["r4: first router in Q-space"]
  R4 --> R3["r3: destination"]
```

The labs also compare **link protection**, which avoids the failed link, with **node protection**,
which avoids the whole router at its far end in case that router is what died.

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

## Steering BGP routes with color

How does traffic get into a policy? Through Border Gateway Protocol (BGP). The router that
advertises a customer route can tag it with a **color extended community**, say color 100. The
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

## One shortest path isn't always enough

Every router computes the same shortest path for a prefix SID, by the IGP metric. The flex-algo labs add
**flexible algorithms**: extra sets of prefix SIDs, each computed with its own rule, such as
"minimise delay" or "avoid these links". It's a lighter way to get a second path for every
destination at once, without a policy for each.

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

3. In a ring, link r1–r2 fails and no neighbour of r1 is a loop-free alternate. What does TI-LFA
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
- `srmpls-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
