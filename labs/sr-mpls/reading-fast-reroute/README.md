# Fast reroute: LFA, P-space, Q-space and TI-LFA

## Introduction

**The problem.** When a backbone fiber is cut, the routing protocol has a lot to do before traffic flows again.
Take a link-state Interior Gateway Protocol (IGP) such as Intermediate System to Intermediate
System (IS-IS). It must:

1. detect the outage;
2. originate a new Link State Protocol Data Unit (LSP) and flood it to every router in the area;
3. run Shortest Path First (SPF) on every router;
4. reprogram every router's Forwarding Information Base (FIB).

Even so, a router's convergence time is generally on the order of hundreds of milliseconds ([Request for Comments (RFC) 5286 §1](https://www.rfc-editor.org/rfc/rfc5286.html#section-1)). Worse, the link may
cross an optical transponder that keeps the physical carrier up. Then nothing notices the cut until
the IS-IS hold time runs out, which can take 30 seconds.

**The story so far.** `srmpls-primer` tells how segment routing came about: the ingress router
writes a path into the packet as a list of labels, and the routers in the middle keep no state for
it. This lesson shows what that buys when a link breaks.

**Where it came from.** The answer was to repair locally, and it came in steps, each one covering
more topologies: the Loop-Free Alternate (LFA) in RFC 5286 (September 2008), the fast reroute
framework in RFC 5714 (January 2010), Remote LFA in RFC 7490 (April 2015), and Topology-Independent
LFA (TI-LFA) in RFC 9855 (October 2025).

RFC 5714, the fast reroute framework, is by Mike Shand and Stewart Bryant of Cisco Systems. RFC 5286, which defines the LFA, was edited by A. Atlas of BT and A. Zinin of Alcatel-Lucent. RFC 6571, which measured its coverage, was edited by Clarence Filsfils and Pierre Francois. D. Katz and D. Ward of Juniper Networks wrote RFC 5880, the Bidirectional Forwarding Detection (BFD) standard.

The first TI-LFA draft is dated November 18, 2013. Its authors were Pierre Francois of a research institute, Clarence Filsfils and Ahmed Bashandy of Cisco, and Bruno Decraene and Stephane Litkowski of Orange ([TI-LFA draft 00, 2013](https://www.ietf.org/archive/id/draft-francois-segment-routing-ti-lfa-00.txt)). All five are also authors of RFC 9855, published almost twelve years later. The fold "Going deeper: why full coverage took so long", in the section on rings, tells why the earlier repairs stopped short of every topology.

**Where this lesson fits.** This is the third reading of the segment routing module, after
`srmpls-primer` and `srmpls-reading-sids-and-igp`. It builds fast reroute up from classic LFA to
TI-LFA, then adds node protection and fast failure detection. The labs that follow are
`srmpls-ti-lfa-ti-lfa-basics`, `srmpls-ti-lfa-node-protection` and `srmpls-ti-lfa-bfd-failover`.

## Before you start

This lesson assumes:

- **IS-IS:** link metrics, flooding, and the shortest path run on every router.
- **Segment routing, from this module's lessons "Segment routing basics" and "SIDs, label blocks and IS-IS extensions":** Node and Adjacency Segment Identifiers (Node-SIDs and Adjacency-SIDs), label stacks, and popping the last label one hop early.
- **The Label Distribution Protocol (LDP), from the Multiprotocol Label Switching (MPLS) module:** neighbors exchange labels over sessions. Remote LFA is explained with it.

## Why the router next to the break repairs it

RFC 5714, the framework for this whole field, splits the outage into five waits: noticing the failure,
reacting to it locally, telling the other routers, recomputing routes, and loading the new routes into
the forwarding hardware. In many routers the last one is the longest, and it varies the most from router to router
([RFC 5714 §4](https://www.rfc-editor.org/rfc/rfc5714.html#section-4)). Recomputing is
typically a matter of milliseconds, so a faster SPF barely shortens the outage.

There is also a floor that no tuning removes. Routing is distributed, and a network of routers can't
agree on a new map in zero time. RFC 5714 (January 2010)
takes another way out: let the router that sees the break repair it alone, before anyone else
knows ([RFC 5714 §1](https://www.rfc-editor.org/rfc/rfc5714.html#section-1)).

**Internet Protocol (IP) Fast Reroute (IP-FRR)** solves this locally. The router directly next to
the failed link is the **Point of Local Repair (PLR)**. It computes a loop-free backup path
*before* anything breaks, and switches to it the instant it detects the failure.

Think of a road closure. Convergence is every driver in the country getting a new map. Fast reroute is
one police officer at the barrier who already knows the detour.

Multiprotocol Label Switching (MPLS) had something like this already. RFC 4090 (May 2005) moves traffic-engineered
tunnels onto backup tunnels that were signaled in advance. But it works only for explicitly routed
tunnels, not for paths that simply follow the IGP ([RFC 4090 §1](https://www.rfc-editor.org/rfc/rfc4090.html#section-1)). IP fast reroute
brings the same local repair to ordinary routed traffic.

It has a price:

- Every router computes and stores a backup for each protected destination, and does it again after
  each topology change.
- The detour's links must carry the extra traffic. If they can't, the repair itself causes congestion
  and loss ([RFC 5714 §5.2.1](https://www.rfc-editor.org/rfc/rfc5714.html#section-5.2.1)).
- It only buys time. The IGP still has to converge, and the repair stays in place until it has.

## Why classic LFA fails on rings

The simplest backup is a **Loop-Free Alternate (LFA)**, defined in RFC 5286.
It is a directly connected neighbor `N` of the PLR `S` that can reach destination `D`
without sending the packet back through `S`. RFC 5286 §3.1 writes that as one distance check, using
the current IGP metrics:

```text
Distance(N, D)  <  Distance(N, S) + Distance(S, D)
```

In plain English: neighbor `N`'s own shortest path to `D` must be strictly shorter than going
from `N` back to `S`, then from `S` to `D`. If that holds, `N` never bounces the packet back to `S`.
So `S` can safely forward to `N` while the network recovers.

### Worked example on an asymmetric ring

Consider a six-router ring (`r1–r2–r3–r4–r5–r6–r1`) where every link has metric `10` except `r4–r5`, which has metric `100` to keep normal traffic on the north side (`r1–r2–r3`).

Suppose link `r1–r2` fails and PLR `r1` wants a backup path to `r3`. Its only alternate neighbor is `r6`:

- `Distance(r6, r1)` = `10` (direct link `r6–r1`)
- `Distance(r1, r3)` = `20` (north path `r1–r2–r3`)
- `Distance(r6, r3)` = `min(30 via r1–r2–r3, 120 via r5–r4–r3)` = `30`

Plug those numbers into the LFA inequality: `30 < 10 + 20`, so `30 < 30`, which is **false**.
`r6` has not yet heard that `r1–r2` failed, so its shortest path to `r3` still goes through `r1`.
If `r1` hands packets for `r3` to `r6`, `r6` hands them right back to `r1`. That is a forwarding
**micro-loop**. Coverage is the share of destinations that have a backup. On this ring, classic LFA gives **0% loopback coverage**.

### Why a loop that lasts milliseconds matters

A micro-loop is a short-lived forwarding loop. Two or more routers disagree about the topology for a
moment, and each thinks the other is the way out. It ends when their tables agree again. That sounds
harmless, but RFC 5715 names two kinds of damage ([RFC 5715 §2](https://www.rfc-editor.org/rfc/rfc5715.html#section-2)):

- **Congestion.** A looping packet crosses the same link again and again until its hop limit, the Time to Live (TTL), runs out.
  That can multiply the traffic on a link by as much as 128. Other traffic on that link, which
  had nothing to do with the failure, is then delayed or dropped.
- **Repair starvation.** If the loop forms upstream of the PLR, packets never reach the router that
  holds the backup. The repair is ready and nobody uses it.

That is why every method in this lesson starts with the same question: can this backup send the packet
back to me? Fast reroute and loop prevention are two separate jobs, and a network may need both
([RFC 5714 §4](https://www.rfc-editor.org/rfc/rfc5714.html#section-4)).

<details class="deeper"><summary>Going deeper: the other two LFA inequalities, and why LFA coverage depends on shape</summary>

RFC 5286 defines three checks. The first is the minimum. The other two add a condition to it ([RFC 5286 §1, §3.2](https://www.rfc-editor.org/rfc/rfc5286.html#section-3.2)). The RFC does not say so, but a short example shows that neither of
them implies the other: a neighbor can pass both, one or none.
`S` is the PLR, `N` the candidate neighbor, `E` the primary next hop, `D` the destination.

| Check | Inequality | What it guarantees |
|---|---|---|
| Loop-free (§1, §3.1) | `D(N,D) < D(N,S) + D(S,D)` | `N` won't send the packet straight back to `S` |
| Downstream path (§1) | `D(N,D) < D(S,D)` | `N` is strictly closer to `D`, so no chain of repairs can loop |
| Node-protecting (§3.2) | `D(N,D) < D(N,E) + D(E,D)` | `N`'s path avoids the whole router `E`, not only the link |

Worked example on a square `S–N–D–E–S`, metric 10 everywhere: `D(N,D)=10`, `D(N,S)=10`,
`D(S,D)=20`. Loop-free: `10 < 30`, true. Node-protecting: `10 < D(N,E) + D(E,D) = 20 + 10`, true.
On the asymmetric ring every inequality fails, because the only alternate neighbor's best path
runs back through the PLR. RFC 6571 analyses where plain LFA is enough: common access and aggregation designs (triangle, full
mesh, square) get excellent coverage, while coverage in the eleven real backbones it studied
ranged from 67% to 99% of prefixes. Rings like this one are where plain LFA most visibly fails.

**Why the extra checks exist.** The loop-free check assumes that only one link failed. Suppose the whole
router E dies instead. S repairs towards N. But N has lost E too, and its own backup may point
at S. The two then pass the packet to and fro, each following a backup that was correct for a
single link failure ([RFC 5286 §1.1](https://www.rfc-editor.org/rfc/rfc5286.html#section-1.1)).

A downstream neighbor can't cause that, because every step gets strictly closer to the destination. The
price is coverage: RFC 5286 says the restriction can limit it severely. A tie in the node-protecting
check counts as a failure. The PLR can't influence which of its equal paths N picks, so the RFC tells
it to assume the worst ([RFC 5286 §3.2](https://www.rfc-editor.org/rfc/rfc5286.html#section-3.2)).

</details>

Step through the worked example: what happens if r1 hands its packets for r3 to r6 the moment r1–r2 fails.

```show
title: r6 fails the LFA test and bounces the packet back
text: Step through the LFA inequality on the asymmetric ring, then the micro-loop it predicts.
simplifies: Metric 10 everywhere except r4–r5 (100). Only r1 knows about the failure; the flood to the other routers has not happened yet.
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
  "LFA check for r6 (destination r3)":
    columns: [term, cost]
    rows: []
simulate:
  - caption: Before the failure r1 reaches r3 via r2 at cost 20. r1 precomputes whether its only other neighbor, r6, is a Loop-Free Alternate.
    tables: {"LFA check for r6 (destination r3)": {set: [["Distance(r6, r3)", "30 (via r1)"], ["Distance(r6, r1) + Distance(r1, r3)", "10 + 20 = 30"], ["30 < 30?", "false: not an LFA"]]}}
  - caption: The r1–r2 link fails. If r1 forwarded packets for r3 to r6 anyway, r6, which has not yet heard of the failure, would follow its own shortest path, back through r1.
    links: {r1:r2: down}
    ports: {r1:r2: {text: down, tone: muted}}
    send: [{path: [r1, r6], label: "for r3", color: "#e8590c"}]
  - caption: r6 sends it straight back out its link facing r1. The packet loops between r1 and r6 until its TTL runs out. Classic LFA gives 0% coverage here.
    send: [{path: [r6, r1], label: "for r3", color: "#e8590c", drop: "micro-loop"}]
```

```quiz
question: "With metric 10 on every link except r4–r5 (100), why does r6 fail the LFA inequality for destination r3?"
choices:
  - text: "r6's shortest path to r3 (30) is not strictly shorter than going via r1 (10 + 20 = 30); in fact it goes via r1"
    correct: true
    why: "The inequality is strict. A tie means r6 may route through r1, so r1 can't trust it not to send the packet back."
  - text: "r6 is two hops from r3"
    why: "Hop count doesn't matter; an LFA can be any number of hops from the destination, as long as its shortest path avoids the PLR."
  - text: "r6 is not in Q-space because it is too far from r3"
    why: "Being outside Q-space is the same finding, but the reason is the direction of r6's shortest path, not distance."
```

```quiz
question: "If the r4–r5 metric were 10 instead of 100, would r6 become an LFA for r3?"
choices:
  - text: "Yes: the path via r5 and r4 becomes as cheap as going back through r1"
    why: "As cheap is not enough. r6–r5–r4–r3 costs 30, equal to 10 + 20 via r1, and the inequality needs strictly shorter."
  - text: "No: r6–r5–r4–r3 costs 30, which ties with going back through r1 (30), and an LFA needs a strictly shorter path"
    correct: true
    why: "A tie is not enough: with equal-cost paths r6 may still use r1. The ring would need fewer hops on the far side for r6 to qualify."
  - text: "Yes: lowering any metric always creates an LFA"
    why: "Coverage depends on the whole topology; in rings LFAs are often missing whatever the metrics."
```

### How far plain LFA really reached

RFC 5286 (September 2008) noted that convergence takes hundreds of milliseconds while some applications are sensitive to losses longer than tens of milliseconds, and so specified an alternate next hop computed in advance and used until the new SPF results are installed ([RFC 5286 §1](https://www.rfc-editor.org/rfc/rfc5286.html#section-1)). It also admitted that whether a loop-free alternate exists depends on the topology and on the failure.

Its great strength is that nobody else has to take part. LFA needs no protocol change and no support
from other routers, so it can be switched on one router at a time ([RFC 6571 §9](https://www.rfc-editor.org/rfc/rfc6571.html#section-9)).
Its weakness is that it can only use what the topology offers.

In June 2012 that limit was measured. RFC 6571 studied 11 real provider core networks, from 600 routers down to 16. Per-link coverage averaged 67 percent and ranged from 16 to 98 percent, depending on the network. Its advice: where LFA coverage is judged too small and the designer can't reshape the topology to improve it, MPLS traffic-engineering fast reroute may be the better fit ([RFC 6571 §5](https://www.rfc-editor.org/rfc/rfc6571.html#section-5)).

Reshaping a backbone is hard. Cost, delay and bandwidth come first, and the fiber lies where it lies.
RFC 6571 says that is how some backbones end up as rings, a shape that LFA protects badly
([RFC 6571 §4](https://www.rfc-editor.org/rfc/rfc6571.html#section-4)).

Remote LFA, RFC 7490 (April 2015), names ring topologies as the case plain LFA protects badly, and tunnels to a remote node to fix it. In the 14 topologies it studied, protected destinations rose from between 78.5 and 99.6 percent with LFA alone to between 97.5 and 100 percent. Close, but not everything, and the tunnels need targeted Label Distribution Protocol (LDP) sessions.

TI-LFA, RFC 9855 (October 2025), took the last step: **write any detour into the packet as segments, so that a single link, node or shared-risk failure is covered in every topology that has a second path.** Segment routing made this possible, because it
puts explicit routes in the packet instead of in the routers. The next sections build up to it, and
the fold below tells why full coverage took so long.

<details class="deeper"><summary>Going deeper: why full coverage took so long</summary>

Full coverage was the aim from early on. The ideas behind Remote LFA date from 2002 and went into a proposal submitted in 2004. That proposal wanted 100% coverage, and the machinery it added made it "very complex and computationally intensive", so the working group did not take it up. LFA was then given a deliberately smaller goal: a simple repair where a simple one exists. Networks that needed more already had MPLS traffic engineering, whose explicit routes work in any topology ([RFC 7490 §11](https://www.rfc-editor.org/rfc/rfc7490.html#section-11)).

</details>

```show
title: "Fast reroute coverage, as the RFCs measured it"
text: Step through three generations of IP fast reroute protecting the same ring link, with the coverage each RFC measured.
simplifies: "An illustrative five-router ring, metric 10 on every link, protecting only r1–r2 for destination r2. The coverage figures come from each RFC's own set of networks, not this ring, so they can't be compared exactly; RFC 6571 also reports per-prefix coverage, 67 to 99 percent."
stage:
  nodes:
    r1: {at: [40, 130], label: PLR}
    r2: {at: [240, 30], label: destination}
    r3: [460, 110]
    r4: [360, 250]
    r5: [130, 250]
  links:
    - {r1-r2: "10"}
    - {r2-r3: "10"}
    - {r3-r4: "10"}
    - {r4-r5: "10"}
    - {r5-r1: "10"}
start:
  ports: {r1:r2: {text: protected, tone: warn}}
tables:
  "IP fast reroute coverage":
    columns: [method, backup on this ring, coverage measured]
    rows: []
simulate:
  - caption: "The r1–r2 link fails. IP fast reroute, RFC 5286 (2008), wants r1 to switch to a backup it computed in advance, within tens of milliseconds, until the new routes are installed."
    links: {r1:r2: down}
    ports: {r1:r2: {text: down, tone: muted}}
  - caption: "Plain LFA looks for a neighbor that reaches r2 without coming back through r1. r5's shortest path to r2 runs through r1, so there is none on this ring. RFC 6571 found per-link coverage of 16 to 98 percent, average 67, in 11 real cores."
    send: [{path: [r1, r5], label: "for r2", color: "#e8590c", drop: "loops back"}]
    ports: {r5:r1: {text: not an LFA, tone: bad}}
    tables: {"IP fast reroute coverage": {set: [["LFA (RFC 5286)", "none", "16–98% of links, average 67% (RFC 6571)"]]}}
  - caption: "Remote LFA, RFC 7490 (2015), names rings as LFA's weak case. r1 tunnels to r4, a remote node whose own path to r2 avoids the failed link, over a targeted LDP session. In its 14 topologies, 97.5 to 100 percent of destinations were protected: close, but not all."
    send: [{path: [r1, r5, r4, r3, r2], label: "tunnel to r4", color: "#1c7ed6"}]
    ports: {r5:r1: null, r4:r5: {text: PQ node, tone: info}}
    tables: {"IP fast reroute coverage": {set: [["Remote LFA (RFC 7490)", "tunnel to r4", "97.5–100% of destinations (RFC 7490)"]]}}
  - caption: "TI-LFA, RFC 9855 (2025), writes the detour into the packet as a segment list, with no targeted LDP sessions. In the end, any single link, node or shared-risk failure is covered in every topology where a second path remains."
    send: [{path: [r1, r5, r4, r3, r2], label: "segment list", color: "#2b8a3e"}]
    ports: {r4:r5: null, r1:r5: {text: repair path, tone: ok}}
    tables: {"IP fast reroute coverage": {set: [["TI-LFA (RFC 9855)", "segment list", "any single failure, if a second path remains (RFC 9855)"]]}}
```

## P-space, Extended P-space, Q-space and Remote LFA

When no neighbor is loop-free, the PLR can tunnel packets deeper into the network, to a router
that *is* loop-free. Two sets of routers define where it is safe to tunnel (RFC 7490). They answer the
two halves of one question. *Can I get the packet to that router without touching the broken link?* And *once it is there, will it carry on to the destination without coming back?* P-space
is the yes list for the first half, Q-space for the second:

- **P-space `P(S, link S–E)`:** Every router that PLR `S` can reach via its normal shortest paths *without* crossing the failed link `S–E`.
- **Extended P-space `P'(S, link S–E)`:** P-space, plus every router that any other neighbor `N` of `S` reaches without crossing `S–E`. `S` can simply hand a packet to `N` on the direct link `S–N`. So any router in `N`'s P-space is reachable from `S`: one hop, then normal shortest paths.
- **Q-space `Q(D, link S–E)`:** Every router whose own normal shortest path to destination `D` does *not* cross the failed link `S–E`. A router computes it with a **reverse SPF** rooted at `D`: it walks links backwards from `D` and stops at `S–E`.

A router in **both** Extended P-space and Q-space is a **P-space and Q-space intersection (PQ)
node** (`P' ∩ Q`). **Remote LFA (rLFA, RFC 7490)** builds one tunnel from `S` to a PQ node, which
may be many hops away. The tunnel is a Label Distribution Protocol (LDP) path, or a single segment
routing Node Segment Identifier (Node-SID). The packet travels safely through P-space to the PQ
node. From there it is in Q-space, and normal shortest-path forwarding takes it to `D`.

Three design choices are worth knowing, because each explains something you will see:

- **Extended P-space exists because the first hop is free.** Normal forwarding would send the packet over the
  dead link. But the PLR knows the link is dead, so it can hand the packet to any neighbor it likes.
  Counting what those neighbors can reach gives more coverage
  ([RFC 7490 §5.2.1.2](https://www.rfc-editor.org/rfc/rfc7490.html#section-5.2.1.2)).

- **Equal-cost paths count as unsafe.** A router that could use the failed link on even one of its
  equal paths is left out, because nobody can say which path a given packet will take.

- **Remote LFA computes Q-space for the neighbor, not for each destination.** The definition above is per
  destination, but a reverse SPF for every destination was judged not scalable. RFC 7490 uses the router at the far end of the failed link
  as a stand-in for everything behind it ([RFC 7490 §5.2.1.3](https://www.rfc-editor.org/rfc/rfc7490.html#section-5.2.1.3)). That is
  safe, but it can miss a valid tunnel endpoint. On the ring below, both ways give the same set.

In a network that runs LDP the data plane needs nothing new, since the label path to the PQ node
already exists. The control plane does. The packet needs an inner label that only the PQ node can
hand out, so the PLR must hold a targeted LDP session to it, set up before the failure
([RFC 7490 §4.2](https://www.rfc-editor.org/rfc/rfc7490.html#section-4.2)).

On our asymmetric ring for `r1 → r3` with `r1–r2` failed:

- `Extended-P(r1, r1–r2)` = `{r6, r5}`. `r1` reaches `r6` at cost `10` and `r5` at `20`. `r4` is out: `r1` reaches it via `r2` and `r3` (cost `30`), and `r6` via `r1`, `r2` and `r3` (cost `40`, against `110` over the metric-100 link). Both cross `r1–r2`.
- `Q(r3, r1–r2)` = `{r2, r3, r4}`. `r4` reaches `r3` at cost `10`. `r5` does not: its pre-convergence path to `r3` goes north via `r6–r1–r2`, at cost `40` against `110`.
- Intersection `P' ∩ Q` = `{r6, r5} ∩ {r2, r3, r4}` = **empty (`∅`)**.

Because P-space and Q-space do not overlap, no PQ node exists, and Remote LFA also gives **0% loopback coverage**.

RFC 7490 saw this coming. It describes a ring with one costly link as a place where no tunnel endpoint
exists, "without resorting to some form of source routing" ([RFC 7490 §5.2](https://www.rfc-editor.org/rfc/rfc7490.html#section-5.2)).
Source routing means that the sender, not each router along the way, writes down the path. That is
exactly what segment routing adds.

Step through the two computations on the same ring and see why they never meet.

```show
title: Extended P-space and Q-space don't meet
text: Step through r1 building its Extended P-space, then the reverse SPF from r3.
simplifies: Same ring and metrics. The sets are built in steps here; a router computes them inside its SPF runs.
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
  ports: {r1:r2: {text: protected, tone: warn}}
tables:
  "Sets for link r1–r2, destination r3":
    columns: [set, members]
    rows: []
simulate:
  - caption: P-space holds the routers r1 reaches on shortest paths that avoid r1–r2. r6 costs 10, r5 costs 20. r4 is cheaper via r2 and r3 (30) than via r5 (120), so it is out.
    tables: {"Sets for link r1–r2, destination r3": {set: [["P(r1)", "r6, r5"]]}}
  - caption: Extended P-space adds what r1's other neighbor, r6, reaches without the link. r6's own path to r4 also runs through r1 and r2, so nothing new is added.
    tables: {"Sets for link r1–r2, destination r3": {set: [["P'(r1)", "r6, r5"]]}}
  - caption: Q-space comes from a reverse SPF rooted at r3. r2 and r4 reach r3 directly. r5's shortest path (40) runs via r6, r1 and r2, across the protected link, so it is out.
    tables: {"Sets for link r1–r2, destination r3": {set: [["Q(r3)", "r2, r3, r4"]]}}
  - caption: The intersection is empty, so there is no PQ node to tunnel to. Remote LFA has nothing to target, and coverage stays at 0%.
    tables: {"Sets for link r1–r2, destination r3": {set: [["P' ∩ Q", "empty"]]}}
```

```quiz
question: "Remote LFA tunnels packets to one PQ node. Why can't it protect r1–r2 for r3 on this ring?"
choices:
  - text: "No router is in both Extended P-space {r6, r5} and Q-space {r2, r3, r4}"
    correct: true
    why: "A PQ node must be reachable from r1 without the link and must reach r3 without it. Here the two sets don't overlap."
  - text: "Remote LFA needs LDP, which isn't running"
    why: "Remote LFA can use a Segment Routing Node-SID as its tunnel; the problem is the empty intersection."
  - text: "r5 is a PQ node but too far away"
    why: "r5 is in P-space but not Q-space: its shortest path to r3 crosses r1–r2."
```

```quiz
question: "Q-space is computed with a reverse SPF rooted at the destination. Why reverse?"
choices:
  - text: "Q-space asks how each router reaches r3, so the tree must be built from r3 backwards along links into r3"
    correct: true
    why: "P-space is about paths out of the PLR; Q-space is about paths into the destination, so it uses the reverse direction of each link."
  - text: "Because SPF can only run from the destination"
    why: "SPF can run from any root; the PLR runs a forward one for P-space."
  - text: "To save CPU"
    why: "It's about which paths are being asked about, not cost."
```

## TI-LFA: bridging P-space to Q-space on the post-convergence path

**Topology-Independent Loop-Free Alternate (TI-LFA, RFC 9855)** removes the topology limit, using
Segment Routing over Multiprotocol Label Switching (SR-MPLS). The PLR does not search for any
loop-free detour. It decides which path it wants, then writes that path into the packet.

What makes this cheap is that the pieces are already there. Every Segment Identifier (SID) the PLR needs is in the
IGP's own database. So there are no targeted sessions to set up, no tunnels to signal and no state to
keep in the routers along the detour ([RFC 9855 §1](https://www.rfc-editor.org/rfc/rfc9855.html#section-1)).

The calculation follows three steps (RFC 9855 §4–§6):

1. **Compute the post-convergence shortest path:** Remove the failed link `r1–r2` from the Link-State Database (LSDB) and run SPF from `r1`. On our ring, the post-convergence path to `r3` is `r1 → r6 → r5 → r4 → r3`.
2. **Locate the boundary between P-space and Q-space along that path:** Walk the post-convergence path forward from `r1`. The farthest router still in Extended P-space is `r5` (the **P-node**). The first router in Q-space is `r4` (the **Q-node**).
3. **Encode a minimal repair list (RFC 9855 §5):**
   - If a direct neighbor is already in Q-space: **0 extra SIDs** (classic LFA case, §5.1).
   - If a single router is in both P-space and Q-space (a PQ node): **1 SID**, that PQ node's Node-SID (§5.2).
   - If the P-node and Q-node are adjacent (`r5` and `r4`): **2 repair SIDs** — the P-node's Node-SID (`16005`) plus the P-node's local Adjacency-SID (`Adj-SID(r5→r4)`) across the bridge link (§5.3).
   - Prepend that repair list ahead of the destination's active Node-SID (`16003`, §6.1). As the packet crosses `r6`, Penultimate Hop Popping (PHP) strips `16005` so `r5` immediately executes `Adj-SID(r5→r4)`.

```mermaid
flowchart LR
  R1["r1 (PLR)<br/>PUSH 16005 · Adj · 16003"] --> R6["r6 (P-space)<br/>PHP 16005"]
  R6 --> R5["r5 (P-node)<br/>POP Adj → eth1"]
  R5 -->|"metric 100"| R4["r4 (Q-node)<br/>PHP 16003"]
  R4 --> R3["r3 (Dest)<br/>IPv4 lookup"]
```

Why go to the trouble of finding P and Q at all? The easiest safe encoding would be one Adjacency-SID for every
link of the path. No router could misread it, but the stack grows with the path, and hardware can only
push so many labels. A Node-SID covers many hops with one label, and lets traffic spread over equal-cost paths on the
way ([RFC 9855 §3](https://www.rfc-editor.org/rfc/rfc9855.html#section-3)). P-space and Q-space tell the PLR where a Node-SID is
safe. Only the gap between them needs the expensive, hop-by-hop kind.

Step through the three-label repair stack on the ring, label by label.

```show
title: TI-LFA repairs r1–r2 with 16005 · Adj(r5→r4) · 16003
text: Step through the repair path from the moment r1–r2 fails until IS-IS has converged.
simplifies: Same ring and metrics, with SRGB base 16000. The Adj-SID is shown by name, since r5 picks its own value.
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
    r1:r2: {text: primary, tone: ok}
    r1:r6: {text: repair ready, tone: info}
tables:
  "Label stack (top first)":
    columns: [label, meaning]
    rows: []
simulate:
  - caption: The r1–r2 link fails. r1 computes nothing new; it pushes its precomputed repair stack ahead of 16003 and sends the packet out its link facing r6.
    links: {r1:r2: down}
    ports: {r1:r2: {text: down, tone: muted}, r1:r6: {text: repair in use, tone: ok}}
    tables: {"Label stack (top first)": {set: [["16005", "P-node r5"], ["Adj(r5→r4)", "bridge to Q-node"], ["16003", "destination r3"]]}}
    send: [{path: [r1, r6], label: "16005·Adj·16003", color: "#e8590c"}]
  - caption: r6 is the penultimate hop for r5, so it pops 16005. r5 receives the packet with its own Adj-SID on top.
    send: [{path: [r6, r5], label: "Adj·16003", color: "#e8590c"}]
    tables: {"Label stack (top first)": {del: ["16005"]}}
  - caption: r5 pops its Adj-SID and transmits out the metric-100 link facing r4, a link its own SPF would never choose.
    send: [{path: [r5, r4], label: "16003", color: "#e8590c"}]
    tables: {"Label stack (top first)": {del: ["Adj(r5→r4)"]}}
  - caption: r4 is in Q-space and penultimate for r3, so it pops 16003. r3 receives plain IPv4.
    send: [{path: [r4, r3], label: "IP", color: "#e8590c"}]
    tables: {"Label stack (top first)": {del: ["16003"]}}
  - caption: Once IS-IS converges, r1's normal path to r3 is this same path, so r1 just swaps the repair stack for plain 16003 on the same interface. Traffic doesn't move a second time if the failure is the expected one.
    ports: {r1:r6: {text: "primary · 16003", tone: ok}}
```

```quiz
question: "Why does the repair stack for r3 have 16005 on top rather than r4's Node-SID 16004?"
choices:
  - text: "A packet carrying 16004 would, at r6 and r5, still follow pre-failure paths to r4 that run through r1–r2"
    correct: true
    why: "Before they hear of the failure, r6 and r5 reach r4 the cheap way round, across the dead link. 16005 is safe because r5 is in P-space; the Adj-SID then forces the crossing."
  - text: "16004 is outside the SRGB"
    why: "16004 is r4's ordinary Node-SID inside the SRGB; the issue is the path it would follow."
  - text: "r4 has no Adj-SID"
    why: "The repair needs r5's Adj-SID, not r4's; and every router allocates Adj-SIDs."
```

```quiz
question: "Which router removes 16005 from the repair stack?"
choices:
  - text: "r6, the penultimate hop for r5"
    correct: true
    why: "With default flags, PHP happens one hop before r5, so r5 receives the packet with its Adj-SID already on top."
  - text: "r5, because it is r5's SID"
    why: "That would be Ultimate-Hop Popping, which needs the no-PHP flag; by default r6 pops it."
  - text: "r1, once the packet is sent"
    why: "r1 pushes 16005; removing it there would make the repair pointless."
```

<details class="deeper"><summary>Going deeper: when P and Q are far apart, and how short the stack really stays</summary>

The ring needs only one Adj-SID because the P-node `r5` and Q-node `r4` are neighbors. When they
are not, RFC 9855 §5.4 tells the PLR to encode the explicit path between them, hop by hop, with
Adj-SIDs or Node-SIDs that are safe on the post-convergence path.

RFC 9855 §5 gives an example: a PLR `S` protects destination `D` against the failure of node `N1`.
P-space meets the post-convergence path at `R1`, Q-space meets it at `R3`, and the path between
them runs over two expensive links `R1–R2–R3`. The repair list is `<Node-SID(R1), Adj-SID(R1→R2),
Adj-SID(R2→R3)>` plus the destination's SID.

The RFC's Appendix B reports how long repair lists get across real networks: in most topologies
the great majority of repairs need zero, one or two SIDs. Long stacks are rare, but a single long
one is enough to break a hardware platform with a small Maximum SID Depth (MSD, the most labels it
can push at once), so check the worst case, not the average.

The tables give a feel for it. The nine networks measured range from 34 to 587 routers. For link protection, one
SID or none was enough for at least 98.2% of the repairs in each of them. For node
protection two SIDs or fewer covered at least 99.7%, and a few repairs needed three or four
([RFC 9855 Appendix B](https://www.rfc-editor.org/rfc/rfc9855.html#appendix-B)). These counts
leave out the destination's own label, and any service label under it.

**Protecting an Adj-SID.** If the packet's active segment is itself an Adj-SID over the failed link
(for example an SR Policy that pins `r1→r2`), RFC 9855 §6.2 says the PLR repairs it toward the
neighbor at the far end of that link, then lets the rest of the stack carry on.

</details>

TI-LFA has two main advantages:

- **100% coverage in any topology that stays connected after the failure.** Any post-convergence
  path can be written as a stack of Node-SIDs and Adj-SIDs. The stack is usually short (RFC 9855
  Appendix B; see the fold above for when it isn't).
- **Traffic moves only once, if the failure is the one the router prepared for.** It goes straight onto the path it will use *after* IS-IS finishes
  converging. When the rest of the network updates its FIBs, `r1` simply replaces the 3-label
  repair stack with the single normal label `16003`, on the same interface (`eth2`).

### Why the post-convergence path?

Any loop-free path would keep packets alive. The reason to insist on this particular one is where
traffic ends up. An LFA is chosen because it is loop-free, not because it is wide. RFC 7916
describes a fast core link whose only LFA is a small edge router. When the core link fails, core
traffic pours through the edge router's thin links and hurts customers the failure never touched
([RFC 7916 §3.1](https://www.rfc-editor.org/rfc/rfc7916.html#section-3.1)). Operators then need policies to steer the choice.

The post-convergence path avoids that argument. A planner who sizes links for "what if this one fails"
already works from the paths the IGP would choose. If the repair uses those same paths, it lands on
links that were sized for it, and needs less local policy ([RFC 9855 Appendix
A](https://www.rfc-editor.org/rfc/rfc9855.html#appendix-A)).

The same appendix is honest about the limits:

- **It is the *expected* path.** The PLR prepares for one kind of failure. If something else breaks, the
  repair and the final path can differ, and traffic moves twice after all.
- **It can't know your policies.** Traffic steered by a Segment Routing policy has constraints that the
  PLR never sees. Such a policy should bring its own backup.
- **It doesn't create bandwidth.** If the network was never sized for this failure, the repair congests, as
  convergence would.

## Link protection vs node protection

Link-protecting TI-LFA assumes only the cable `r1–r2` broke, and router `r2` itself is still alive.
If `r2` crashes or reboots, any repair path that still relies on `r2` fails. **Node protection**
(RFC 9855 §4; RFC 5286 §3.2) removes router `r2` and *all* of its links, from both the
post-convergence SPF and the Q-space computation.

To the PLR the two failures look alike at first: silence on one link. It could investigate before it
repairs, but packets would be lost while it did ([RFC 5714 §5.2.3](https://www.rfc-editor.org/rfc/rfc5714.html#section-5.2.3)).
So the choice is made in advance, by configuration.

Why not always choose the stronger one? Because it costs something even when no router dies:

- **A longer way round.** The node-protecting path is used for a simple cable cut too, although the
  neighbor is fine and a shorter detour through it might exist ([RFC 9855 Appendix
  A](https://www.rfc-editor.org/rfc/rfc9855.html#appendix-A)).
- **More labels.** In one of the networks RFC 9855 measured, 1.8% of the link repairs needed two SIDs or
  more. For node repairs it was about 6.5% ([RFC 9855 Appendix B](https://www.rfc-editor.org/rfc/rfc9855.html#appendix-B)).

A third kind of failure sits between the two: several links that share a risk, such as one line card
or one cable duct. TI-LFA can protect against such a group as well, once somebody has told the router which
links belong together ([RFC 9855 §1](https://www.rfc-editor.org/rfc/rfc9855.html#section-1)).

There is one exception nothing can avoid: `r2`'s own loopback (`10.255.0.2/32`) can never be
protected against `r2` dying. With strict node protection alone, `r2`'s loopback is left
**unprotected**, even against a simple `r1–r2` cable cut. Adding **`link-fallback`** fixes that:

- every prefix *beyond* `r2` gets a node-protecting repair stack;
- `r2`'s own prefixes fall back to link protection.

Coverage stays at 100%.

The 100% needs reading with care. The fallback for the neighbor's own prefixes is a bet that only the cable broke. If
the router really is dead, that repair leads nowhere. It can even loop, because the dead router's other neighbors may be repairing
the same packet back the other way ([RFC 7490 §7](https://www.rfc-editor.org/rfc/rfc7490.html#section-7)). Nothing is lost that could have been
saved, since a dead router's own address is unreachable anyway. But the looping packets use up capacity until
the IGP converges.

Step through node protection with link-fallback when r1 must protect traffic for r3 and for r2's own loopback.

```show
title: Node protection, and the one prefix it can't cover
text: Step through r2 crashing, then the fallback that still protects r2's loopback against a cable cut.
simplifies: Same ring. Repair stacks are summarized by their path; the labels follow the TI-LFA card above.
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
  "r1 repairs (node-protection link-fallback)":
    columns: [destination, repair avoids, path]
    rows:
      - ["r3 10.255.0.3", "all of r2", "r6, r5, r4, r3"]
      - ["r2 10.255.0.2", "only the link", "r6, r5, r4, r3, r2"]
simulate:
  - caption: Router r2 itself crashes, taking both of its links down. A repair that assumed only the cable broke and still passed through r2 would fail.
    links: {r1:r2: down, r2:r3: down}
    ports: {r1:r2: {text: r2 dead, tone: bad}}
  - caption: The node-protecting repair for r3 was computed with r2 and all its links removed, so it still works.
    send: [{path: [r1, r6, r5, r4, r3], label: "repair to r3", color: "#2b8a3e"}]
  - caption: Nothing can reach r2's own loopback if r2 is dead. Without link-fallback that prefix would be left unprotected even for a cable cut. With it, r1 keeps a link-protecting repair for 10.255.0.2, useful when only the cable fails.
    links: {r2:r3: up}
    ports: {r1:r2: {text: cable cut, tone: warn}}
    send: [{path: [r1, r6, r5, r4, r3, r2], label: "repair to r2", color: "#2b8a3e"}]
```

```quiz
question: "Why can node protection never protect r2's own loopback 10.255.0.2?"
choices:
  - text: "If r2 is dead, there is no path to its loopback at all"
    correct: true
    why: "Node protection assumes the whole router is gone, and a dead router's own address can't be reached. link-fallback covers the cable-cut case."
  - text: "Loopbacks are never protected by TI-LFA"
    why: "Loopbacks of non-adjacent routers, like r3's, are protected normally."
  - text: "Because the repair stack would be too deep"
    why: "Depth is not the problem; no path exists if r2 itself is dead."
```

## Triggering failover: BFD state machine and timers

A precomputed repair stack only helps if the PLR detects the failure quickly. Some links pass
through switches, optical transponders or virtual bridges. There, a failure at the far end does not
drop the local physical carrier. So IS-IS waits for its hold time: Hello interval × Hello
multiplier. In FRRouting, the routing software in these labs, that is 3 seconds × 10, so 30
seconds by default. (This lesson shortens FRRouting to FRR. In the RFCs, FRR means fast reroute.)

Why not just send Hellos faster? You can, but IS-IS can't detect a failure in less than one second
([RFC 5882 §10.1](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.1)). And every routing protocol would need its
own fast Hellos, each a load on the same processor.

**Bidirectional Forwarding Detection (BFD)**, RFC 5880 (June 2010), was written to end that. Its authors, D. Katz and D. Ward of Juniper Networks, noted that some media,
Ethernet among them, give no hardware alarm when the far end fails. They wanted one small, cheap
mechanism for any medium and any protocol, "to avoid a proliferation of different methods". And they wanted it to
test the right thing: a Hello proves that two routing processes can talk, while BFD is meant to prove that
two forwarding engines can ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)).

BFD does this with a tiny, fast "are you there?" exchange:

- Each end sends small (24-byte) control packets in User Datagram Protocol (UDP) to port `3784`.
- Both ends configure an interval and negotiate it. FRR's default is 300 ms.
- Single-hop BFD uses the **Generalized TTL Security Mechanism (GTSM, RFC 5881 §5)**. Packets are
  sent with IP Time to Live (TTL) `255`, and any packet arriving with `TTL < 255` is dropped. That
  stops spoofed packets from routers further away.

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: Receive Down from peer
  Init --> Up: Receive Init or Up from peer
  Down --> Up: Receive Init from peer
  Up --> Down: Detection timer expires<br/>or receive Down
```

Every BFD control packet carries the same 24-byte mandatory section (RFC 5880 §4.1). Both ends
pick a **discriminator**, a unique, nonzero 32-bit session number, and echo the peer's back in **Your
Discriminator**: that is how a router matches an incoming packet to a session.

Read the rest of the header as answers to three questions. *Are we both here?* That is the state and the two
discriminators: a session is Up only when each side has proof that the other hears it. *How soon should you worry?*
That is the multiplier and the three intervals. *Has anything changed?* That is the Poll and Final bits, and
the diagnostic code that says why a session died.

```figure
type: header
title: BFD Control packet, mandatory section
note: "Layout from RFC 5880 §4.1."
fields:
  - {name: Version, short: Vers, bits: 3, value: 1, about: "BFD version 1"}
  - {name: Diagnostic, short: Diag, bits: 5, about: "Why the session last went down, e.g. 1 = detection time expired"}
  - {name: State, short: Sta, bits: 2, highlight: true, about: "0 AdminDown, 1 Down, 2 Init, 3 Up"}
  - {name: Poll, short: P, bits: 1, about: "Asks the peer to confirm a parameter change"}
  - {name: Final, short: F, bits: 1, about: "Answers a Poll"}
  - {name: Control Plane Independent, short: C, bits: 1, about: "BFD doesn't share fate with the control plane, for example because it runs on line-card hardware"}
  - {name: Authentication Present, short: A, bits: 1, about: "An authentication section follows"}
  - {name: Demand, short: D, bits: 1, about: "Demand mode: stop periodic packets"}
  - {name: Multipoint, short: M, bits: 1, about: "Reserved, sent as zero"}
  - {name: Detect Mult, bits: 8, value: 3, highlight: true, about: "Missed packets before the peer declares the session down"}
  - {name: Length, bits: 8, value: 24, about: "Packet length in bytes"}
  - {name: My Discriminator, bits: 32, about: "This end's session ID"}
  - {name: Your Discriminator, bits: 32, about: "The peer's session ID, 0 until learned"}
  - {name: Desired Min TX Interval, bits: 32, highlight: true, about: "Microseconds"}
  - {name: Required Min RX Interval, bits: 32, highlight: true, about: "Microseconds"}
  - {name: Required Min Echo RX Interval, bits: 32, about: "0 if echo mode is not supported"}
```

The timers have to respect two routers that may differ a lot in speed. So neither side dictates. Each says
what it would like to send and what it can bear to receive, in three timer parameters (RFC 5880 §6.8):

- **`Desired Min TX Interval`:** fastest transmit (TX) rate this router wants to send BFD packets (e.g., `100 ms`).
- **`Required Min RX Interval`:** fastest receive (RX) rate this router is willing to receive BFD packets (e.g., `100 ms`).
- **`Detect Mult`:** number of consecutive missed packets before declaring the peer dead (e.g., `3`).

The two ends combine these values (RFC 5880 §6.8.4):

- `r1` sends to `r2` every `max(r1.Desired_Min_TX, r2.Required_Min_RX)`: the slower of the two wins.
- `r2`'s **Detection Time** is `r1.Detect_Mult × max(r2.Required_Min_RX, r1.Desired_Min_TX)`.

With `100 ms` TX/RX and multiplier `3` on both ends, either router detects a silent link cut in
**300 ms**. BFD then tells IS-IS, and the TI-LFA backup stack takes
over.

A detail that catches people out: a router doesn't use its *own* multiplier to judge its neighbor. It uses the one
the neighbor sent ([RFC 5880 §6.8.4](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.8.4)). Raising the multiplier on one side makes the
other side more patient.

### How fast is too fast?

Detection time is a trade. BFD sends packets all the time to learn about something that rarely
happens. Shorter intervals cost bandwidth, which is small, and processor time, which may not be. RFC 5880 works out
an example: 50 ms detection takes 60 packets a second per session, about 48 kbit/s each way. The
real warning is about routers with many sessions or very short intervals, which can run out of processor
([RFC 5880 §7](https://www.rfc-editor.org/rfc/rfc5880.html#section-7)).

A starved router sends its packets late, and its neighbor declares a failure that never happened. A false
alarm isn't free. The adjacency drops, traffic moves to the detour, and every router recomputes, then does it
all again when the session returns. That is why RFC 5714 asks designers to weigh how likely false alarms are
and what they would cost, and to give the detection packets priority ([RFC 5714 §5.1](https://www.rfc-editor.org/rfc/rfc5714.html#section-5.1)). The multiplier
is the cushion: at 3, one or two lost packets change nothing.

<details class="deeper"><summary>Going deeper: slow start, Poll/Final, diagnostics and echo mode</summary>

**Slow until Up.** While a session is not Up, a router must send no faster than once per second
(RFC 5880 §6.8.3). Only once both ends reach Up do the fast timers apply. That is why a new session
takes at least a second to come up, and why "BFD up" in `show` output is the moment fast detection starts.

The slow start is there to save bandwidth, above all when the neighbor may not run BFD at all (§6.8.3).

**Changing timers safely.** A router that changes its intervals sets the **Poll** bit, and the peer
answers with **Final**. Two changes must wait for that answer: sending less often, and expecting packets
sooner. In both cases the other side has to adjust first, or it would look like a failure. Every other change
takes effect at once (RFC 5880 §6.5, §6.8.3).

**Jitter.** Each interval is shortened by a random amount of up to 25%, so that routers on one network
don't drift into sending all at the same moment (§6.8.7). It also means that packets come a little more
often than the configured interval.

**Diagnostic codes** tell you why a session died, in the packet and in `show bfd peers`:

| Code | Meaning | Typical cause |
|---|---|---|
| 0 | No Diagnostic | session is healthy |
| 1 | Control Detection Time Expired | the peer went silent: link cut, peer's processor stalled |
| 3 | Neighbor Signaled Session Down | the peer saw a problem and told us |
| 7 | Administratively Down | someone shut the session |

**Echo mode** (RFC 5880 §6.4; port 3785 in RFC 5881 §4): a router sends packets addressed to itself, and
the neighbor simply forwards them back in its data plane, so the test doesn't depend on the
neighbor's control-plane processor. Its strength is that it exercises only the neighbor's forwarding path,
which can also mean less delay variation. Its price is twice as many packets for the same detection time
([RFC 5880 §3.2](https://www.rfc-editor.org/rfc/rfc5880.html#section-3.2)). FRR supports it on single-hop sessions. It is off by default, and
FRR's software version works only when the peer is FRR too ([FRR BFD
documentation](https://docs.frrouting.org/en/latest/bfd.html)).

**Implementations.** FRR's `bfdd` (FRR BFD documentation) defaults to 300 ms transmit, 300 ms
receive and a multiplier of 3, so 900 ms detection. IS-IS registers with `bfdd` and tears the
adjacency down when the session goes Down.

That is what RFC 5882 asks for. BFD only advises: it reports that a path failed, and each protocol reacts
with its own machinery. A protocol with no better way to announce it should act as if
its own timer had run out ([RFC 5882 §4.2.1](https://www.rfc-editor.org/rfc/rfc5882.html#section-4.2.1)). One exception matters in
maintenance: if somebody shuts the BFD session administratively, the routing protocol should not treat it as a failure when it has its own way to detect liveness, because that says nothing about the
path ([RFC 5882 §3.2](https://www.rfc-editor.org/rfc/rfc5882.html#section-3.2)).

Software BFD on a busy processor can miss its own deadlines and declare a healthy neighbor down.
How short an interval is safe depends on the platform:

- whether BFD runs in software on the main processor, or on line-card hardware;
- how loaded that processor is;
- for virtual routers, the hypervisor's scheduling.

Vendors publish supported minimums per platform and software release. Test before you shorten
timers.

Hardware removes the processor problem and brings its own. RFC 7419 (December 2014) records that vendors moved the packet
timers into network processors and other chips. Some of those support only a few fixed intervals, so
two routers may fail to agree on one ([RFC 7419 §1](https://www.rfc-editor.org/rfc/rfc7419.html#section-1)). FRR has a hook for such
hardware as well: its "distributed BFD" hands the sending and timing to a separate data plane, and the
daemon keeps only the control ([FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html)).

</details>

Step through a BFD session between r1 and r2 coming up, then detecting a silent failure.

```show
title: BFD three-way handshake and a 300 ms detection
text: "Left: a throwaway run of srmpls-ti-lfa-bfd-failover, captured on r1's eth1 as BFD came up. Right: what the same timers mean when packets stop."
scene:
  - type: ladder
    parties: [{r1: "r1"}, {r2: "r2"}]
    from: "throwaway run of srmpls-ti-lfa-bfd-failover, tshark on r1:eth1 udp 3784"
  - type: lanes
    from: "RFC 5880 §6.8.4 with that run's timers (100 ms, multiplier 3, show bfd peers)"
    lanes: [{rx: "r1 hears r2"}, {state: "r1's session"}]
    slots: [{t0: "0 ms: last packet"}, {t1: "100 ms"}, {t2: "200 ms"}, {t3: "300 ms"}]
simplifies: "Only the first packets of the handshake are drawn; the detection steps ignore the up-to-25% jitter on transmit times (RFC 5880 §6.8.7)."
simulate:
  - caption: "r1 starts: state Down, TTL 255, Your Discriminator 0 because it has not heard r2 yet."
    send:
      - {from: r1, to: r2, label: "Down, your disc 0", color: "#1c7ed6", pdu: {proto: BFD Control, state: Down, Your Discrim.: 0, TTL: 255}, tag: [state]}
  - caption: "r2 answers Init and echoes r1's discriminator. Hearing Init, r1 goes Up."
    send:
      - {from: r2, to: r1, label: "Init", color: "#1c7ed6"}
      - {from: r1, to: r2, label: "Up (+ Poll for 100 ms)", at: 0.4, color: "#2b8a3e"}
  - caption: "r2 goes Up too. In the capture the whole exchange, including the switch from 1 s to 100 ms timers, took 80 ms."
    send:
      - {from: r2, to: r1, label: "Up", color: "#2b8a3e"}
    pins: {now: t0}
    mark: {rx.t0: {text: "packet", tone: ok}, state.t0: {text: "Up", tone: ok}}
  - caption: "Now something between them fails silently, and carrier stays up. 100 ms without a packet."
    pins: {now: t1}
    mark: {rx.t1: {text: "nothing", tone: muted}, state.t1: {text: "Up, 1 missed", tone: warn}}
  - caption: "200 ms, still nothing."
    pins: {now: t2}
    mark: {rx.t2: {text: "nothing", tone: muted}, state.t2: {text: "Up, 2 missed", tone: warn}}
  - caption: "At 3 × 100 ms = 300 ms the detection time runs out: r1 declares the session Down and tells IS-IS, long before the 30-second IS-IS hold time would have."
    pins: {now: t3}
    mark: {rx.t3: {text: "nothing", tone: muted}, state.t3: {text: "Down", tone: bad}}
```

```quiz
question: "r1 asks for 100 ms receive intervals; r2 wants to transmit every 200 ms, multiplier 3. How long until r1 notices r2 went silent?"
choices:
  - text: "600 ms: r2 sends every max(200, 100) = 200 ms, and r1 waits 3 intervals"
    correct: true
    why: "The sending interval is the slower of the sender's desired TX and the receiver's required RX. Detection time is the multiplier times that interval."
  - text: "300 ms, because r1 configured 100 ms"
    why: "r1 can't force r2 to send faster than r2 wants; the slower of the two values wins."
  - text: "30 seconds, the IS-IS holdtime"
    why: "That's what happens without BFD; BFD detects in hundreds of milliseconds."
```

```quiz
question: "Why do single-hop BFD packets carry TTL 255, with anything lower dropped?"
choices:
  - text: "A packet with TTL 255 can only have come from a directly connected sender, so off-link spoofers can't fake BFD"
    correct: true
    why: "Every router hop decrements TTL. An attacker further away can't make a packet arrive with 255 (GTSM)."
  - text: "To make sure BFD packets reach distant routers"
    why: "Single-hop BFD is meant to go exactly one hop; the TTL check is a security measure."
  - text: "Because BFD runs over MPLS"
    why: "Single-hop BFD runs over UDP and IP directly on the link."
```

## Seen in a running lab

In `srmpls-ti-lfa-ti-lfa-basics`, after TI-LFA (link protection) is enabled on `r1`'s two ring
interfaces, `r1` lists the repair stack it has ready for each loopback (link prefixes trimmed):

```text
r1# show isis route backup
...
 Prefix         Metric  Interface  Nexthop   Label(s)
 ---------------------------------------------------------------
...
 10.255.0.2/32  150     eth2       10.0.6.0  16005/15001/16002
 10.255.0.3/32  140     eth2       10.0.6.0  16005/15001/16003
 10.255.0.4/32  130     eth2       10.0.6.0  16005/15001
 10.255.0.5/32  140     eth1       10.0.1.1  16004/15001
 10.255.0.6/32  150     eth1       10.0.1.1  16004/15001/16006
```

Each row is the backup, not the normal route:

- `Metric` is the post-convergence cost.
- `Interface` and `Nexthop` are where the repaired packet leaves: `eth2` towards `r6` when `eth1` fails.
- `Label(s)` is the stack, top first.

The `r3` row is this lesson's repair list. `16005` is P-node `r5`. `15001` is the Adj-SID towards
`r4` that `r5`'s own LSP lists. `16003` is the destination. The `r4` row needs no third label,
because `r4` is the Q-node itself. Adj-SIDs are allocated dynamically, so the number for `r5→r4`
can be `15000` in another run. `show isis fast-reroute summary` counts the result: all 5 loopbacks
(`Medium`) and 6 links (`Low`) under `Topology Independent LFA`, 100.00%.

In `srmpls-ti-lfa-bfd-failover`, `r1` uses `node-protection link-fallback` and a BFD profile on
`eth1`. Two rows change, and the BFD session shows the negotiated timers:

```text
r1# show isis route backup
...
 10.255.0.2/32  150     eth2       10.0.6.0  16005/15000/16002
 10.255.0.3/32  140     eth2       10.0.6.0  16005/15000/15000
...
r1# show bfd peers
BFD Peers:
	peer 10.0.1.1 local-address 10.0.1.0 vrf default interface eth1
		ID: 1347584976
		Remote ID: 2211485966
...
		Status: up
...
		Local timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
...
		Remote timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
```

In this run `r5`'s Adj-SID towards `r4` is `15000`, and so is `r4`'s towards `r3` (each router
numbers its own). The `r3` stack now ends in `r4`'s Adj-SID instead of `16003`: with `r2` removed
from the graph, `r1` steers the last hop explicitly. `r2`'s own loopback keeps the link-protection
stack ending in `16002`, which is the link fallback. In the BFD output, `ID` and `Remote ID` are the
My and Your Discriminators, and both ends ask for 100 ms with multiplier 3, so either side declares
the session down after 3 × 100 ms = 300 ms of silence.

## What goes wrong and how you see it

- **Maximum SID Depth (MSD) limits (RFC 8491).** Every platform can push only a limited number of
  MPLS labels, and advertises that number as its Base MPLS Imposition MSD.
  - The value depends on the hardware and software release, so read it from the advertisement
    rather than assuming one.
  - If a TI-LFA repair stack plus service labels exceeds the MSD, the router cannot install the
    backup. It marks the prefix `Unprotected` in its fast-reroute summary.
  - FRR 10.4 compares only the TI-LFA stack, without service labels, and only with an MSD you configured yourself.
    With none configured, it doesn't check (from reading [isis_lfa.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lfa.c)).
- **Missing `link-fallback`.** Node protection without `link-fallback` leaves every adjacent
  neighbor's loopback unprotected. The fast-reroute summary drops below `100%` at once.
- **Micro-loops around the repair.** While the repair stack is in use, its packets can't loop, whatever the
  other routers think. The danger comes when it ends. If the PLR converges first and drops the repair
  early, the next router may still send the packet straight back ([RFC 9855 §1](https://www.rfc-editor.org/rfc/rfc9855.html#section-1)). And
  when the link *comes back up*, no repair is involved at all.

  Then the order of updates decides. `r1`, right next to `r1–r2`, should switch back first, then `r6`, then `r5`:
  each router before the ones that will send through it ([RFC 6976 §2.1.2](https://www.rfc-editor.org/rfc/rfc6976.html#section-2.1.2)). If a
  router further away is quicker, it sends packets to a neighbor that still sends them back. That causes a brief loop,
  unless **Segment Routing micro-loop avoidance** (a short-lived explicit detour during convergence) is
  also enabled.

Step through a restoration micro-loop: the failed link comes back, and two routers update their FIBs at different moments.

```show
title: A micro-loop when r1–r2 comes back up
text: Step through r5 updating before r6 after the link is restored.
simplifies: Same ring. FIB update order is chosen to show the loop; how far apart real routers finish varies.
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
  links: {r1:r2: down}
  ports: {r1:r2: {text: down, tone: muted}}
tables:
  "Next hop for r3":
    columns: [router, next hop]
    rows:
      - [r5, "r4 (cost 110)"]
      - [r6, "r5 (cost 120)"]
simulate:
  - caption: The r1–r2 link is repaired and IS-IS floods the news. The best path for r5 and r6 is back around through r1 and r2.
    links: {r1:r2: up}
    ports: {r1:r2: {text: up, tone: ok}}
  - caption: r5 finishes its SPF first and now sends packets for r3 out its link facing r6. r6 has not updated yet and still sends them out its link facing r5.
    tables: {"Next hop for r3": {set: [[r5, "r6 (cost 40)"]]}}
    send: [{path: [r5, r6, r5], label: "for r3", color: "#e8590c", drop: "loops until r6 updates"}]
  - caption: When r6 updates too, the loop ends. SR micro-loop avoidance would have kept r5 on an explicit detour for a moment to stop this.
    tables: {"Next hop for r3": {set: [[r6, "r1 (cost 30)"]]}}
    send: [{path: [r5, r6, r1, r2, r3], label: "for r3", color: "#e8590c"}]
```

### Three ways to tame micro-loops

A failure and a repair are mirror images. On a failure, the routers furthest away should change first. On a
restoration, the nearest should. Real networks update in whatever order their processors and flooding
allow. There are several ways to live with that:

- **Everyone waits the same time.** RFC 8405 (June 2018) gives all vendors one algorithm for how long to wait before
  running SPF. Before that each had its own, so routers from different vendors ran SPF at different moments. It makes loops rarer
  and shorter, and doesn't claim to prevent them ([RFC 8405 §8](https://www.rfc-editor.org/rfc/rfc8405.html#section-8)).

- **The PLR goes last.** RFC 8333 (March 2018) has the router at the failure hold back its own update while
  its repair carries the traffic. It needs no cooperation, but covers only loops that involve the PLR
  itself, and only when a link goes down ([RFC 8333 §4](https://www.rfc-editor.org/rfc/rfc8333.html#section-4)).

- **Write the path down again.** With segment routing, any converging router can push an explicit stack along its new path for a short
  time, until everyone has caught up. The PLR's order no longer matters, and it isn't limited to failures of a
  local link. It is still an individual Internet-Draft, not an RFC, as of version 19 (October 2026) ([Bashandy et al.,
  2026](https://www.ietf.org/archive/id/draft-bashandy-rtgwg-segment-routing-uloop-19.txt)).

The last one looks like TI-LFA, but it does a different job. TI-LFA's stacks are computed in advance, for the first moments
after a local failure. The stacks used to avoid loops typically can't be computed in advance ([RFC 9855 §1](https://www.rfc-editor.org/rfc/rfc9855.html#section-1)).

```quiz
question: "A TI-LFA repair stack plus two service labels needs five labels, but r1's line card can push only three (its MSD). What happens?"
choices:
  - text: "r1 can't install the backup, and the prefix shows as Unprotected"
    correct: true
    why: "The Maximum SID Depth is a hardware limit. A repair that needs more labels than the card can push isn't installed."
  - text: "r1 pushes the first three labels and drops the rest"
    why: "A truncated stack would misroute traffic; routers refuse to install it instead."
  - text: "r1 asks r6 to push the remaining labels"
    why: "There is no such signaling; the headend must push the whole stack."
```

## Summary

- Fast reroute lets the router next to a failure switch to a backup it computed in advance, while the rest of the network converges.
- A neighbor is a loop-free alternate only if its own shortest path to the destination is strictly shorter than going back through the repairing router. On the asymmetric ring no neighbor passes.
- P-space is what the repairing router can reach without the failed link. Q-space is every router that reaches the destination without it.
- Remote LFA tunnels to a router in both sets. On this ring the sets don't meet, so it can't help.
- TI-LFA encodes the post-convergence path: the P-node's Node-SID, an Adj-SID across to the Q-node, then the destination's Node-SID. It covers a failure wherever a second path remains.
- Node protection avoids the whole next router. Link fallback keeps a repair for that router's own loopback, in case only the cable broke.
- BFD supplies the trigger. With 100 ms intervals and a multiplier of 3, silence is detected in 300 ms, against a 30-second hold time.
- A repair stack can still be too deep for the hardware, and micro-loops can still form when the network converges or the link returns.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Point of Local Repair (PLR) | The router directly next to the failure, which applies the backup | Why the router next to the break repairs it |
| Loop-Free Alternate (LFA) | A neighbor that reaches the destination without sending the packet back | Why classic LFA fails on rings |
| Micro-loop | A short-lived loop between routers whose tables disagree for a moment | Why a loop that lasts milliseconds matters |
| Extended P-space | P-space plus what the PLR's other neighbors reach without the failed link | P-space, Extended P-space, Q-space and Remote LFA |
| Q-space | Routers whose shortest path to the destination avoids the failed link | P-space, Extended P-space, Q-space and Remote LFA |
| PQ node | A router in both Extended P-space and Q-space | P-space, Extended P-space, Q-space and Remote LFA |
| Post-convergence path | The shortest path after the failed link or router is removed from the map | TI-LFA: bridging P-space to Q-space on the post-convergence path |
| Repair list | The SIDs the PLR pushes to force a packet onto the backup path | TI-LFA: bridging P-space to Q-space on the post-convergence path |
| Node protection | A repair computed with the whole next router removed | Link protection vs node protection |
| Link fallback | Link protection for the prefixes that node protection can't cover | Link protection vs node protection |
| Detection Time | How long BFD waits in silence before it declares the session down | Triggering failover: BFD state machine and timers |
| Maximum SID Depth (MSD) | The most labels a router can push at once | What goes wrong and how you see it |

## Check your understanding

1. On the six-router asymmetric ring, link `r1–r2` fails. Why is neighbor `r6` *not* a valid classic LFA for destination `r3`?

   <details class="deeper"><summary>Answer</summary>

   `Distance(r6, r3) = 30`, `Distance(r6, r1) = 10`, and `Distance(r1, r3) = 20`. Because `30 < 10 + 20` is false, `r6`'s pre-convergence shortest path to `r3` goes back through `r1`, which would create an `r1 ↔ r6` micro-loop.

   </details>

2. Why does `r1`'s TI-LFA repair stack for `r4` need only two labels (`[16005, Adj(r5→r4)]`) while `r3` needs three (`[16005, Adj(r5→r4), 16003]`)?

   <details class="deeper"><summary>Answer</summary>

   `Adj(r5→r4)` pops at `r5` and transmits the packet directly onto `r4`. For destination `r4`, the packet has already arrived; for destination `r3`, it still needs `16003` underneath so `r4` knows to forward it on to `r3`.

   </details>

3. Router `r1` sets `transmit-interval 100`, `receive-interval 100`, `detect-multiplier 3`; neighbor `r2` sets `transmit-interval 200`, `receive-interval 200`, `detect-multiplier 3`. How long does it take `r1` to detect that `r2` stopped sending?

   <details class="deeper"><summary>Answer</summary>

   600 ms. `r2` sends at `max(200 ms, 100 ms) = 200 ms`, and `r1` declares the session down after `3 × 200 ms = 600 ms`.

   </details>

4. Why does `node-protection` without `link-fallback` drop coverage below `100%`?

   <details class="deeper"><summary>Answer</summary>

   An adjacent neighbor's own loopback cannot be reached if that neighbor dies, so no node-protecting path exists for it. Without `link-fallback`, that loopback is left unprotected even against a simple link failure.

   </details>

## Where you'll see this

- `srmpls-ti-lfa-ti-lfa-basics`: comparing classic LFA, Remote LFA, and TI-LFA on the asymmetric ring and reading 3-label repair stacks.
- `srmpls-ti-lfa-node-protection`: upgrading to `node-protection link-fallback` and inspecting Zebra `backupNexthops`.
- `srmpls-ti-lfa-bfd-failover`: pairing BFD (`100 ms × 3 = 300 ms`) with IS-IS TI-LFA and watching live failover during a link cut.

## Reference

- [RFC 5286 §1, §3.1–§3.2](https://www.rfc-editor.org/rfc/rfc5286.html#section-3.2): September 2008: the IPFRR goal of tens of milliseconds with a precomputed alternate, existence of an LFA depends on topology and failure (§1); LFA inequalities 1–3 (loop-free, downstream path, node-protecting)
- [RFC 6571](https://www.rfc-editor.org/rfc/rfc6571.html): LFA applicability and measured coverage in access and backbone topologies, June 2012, edited by Filsfils and Francois: 11 core topologies of 16 to 600 nodes, per-link coverage 16–98% (average 67%), per-prefix 67–99%; MPLS traffic-engineering fast reroute may suit the core where LFA coverage is too small and the topology can't be engineered (§5)
- [RFC 7490 §1, §9](https://www.rfc-editor.org/rfc/rfc7490.html#section-1): Remote LFA, April 2015: ring-based topologies not well protected by LFAs alone (§1); protection across 14 topologies, about 78.5–99.6% with LFA and 97.5–100% with Remote LFA (§9)
- [RFC 9855 §1, §3–§6, Appendix B](https://www.rfc-editor.org/rfc/rfc9855.html#section-5.4): TI-LFA, October 2025; effective across all topologies against a single link, node or Shared Risk Link Group (SRLG) failure, no targeted LDP sessions needed (§1); Q-space cost (§4.3), distant P and Q nodes (§5.4), Adj-SID protection (§6.2), repair-list lengths (Appendix B)
- [RFC 9855 Appendix A](https://www.rfc-editor.org/rfc/rfc9855.html#appendix-A): why the expected post-convergence path (capacity planning, less local policy), and its limits
- [RFC 5714 §1, §4, §5.1, §5.2](https://www.rfc-editor.org/rfc/rfc5714.html#section-4): IP Fast Reroute Framework, M. Shand and S. Bryant, January 2010: the parts of an outage, local repair, false alarms, congestion on repair paths, link or node repair
- [RFC 4090 §1](https://www.rfc-editor.org/rfc/rfc4090.html#section-1): fast reroute for explicitly routed MPLS tunnels, May 2005
- [RFC 5286 §1.1, §3.2](https://www.rfc-editor.org/rfc/rfc5286.html#section-1.1): link-protecting alternates that loop when a node fails; downstream paths and their coverage; ties in the node-protecting check
- [RFC 6571 §4, §5, §9](https://www.rfc-editor.org/rfc/rfc6571.html#section-4): backbone design constraints and rings; when MPLS TE fast reroute may suit the core; no protocol change, router-by-router deployment
- [RFC 7490 §4.2, §5.2, §7, §11](https://www.rfc-editor.org/rfc/rfc7490.html#section-5.2): targeted LDP sessions, why extended P-space and a stand-in Q-space, rings with no tunnel endpoint, loops on node failure, and the historical note (2002, 2004)
- [RFC 7916 §3.1](https://www.rfc-editor.org/rfc/rfc7916.html#section-3.1): an edge router chosen as LFA for a core link, and the congestion that follows
- [draft-francois-segment-routing-ti-lfa-00](https://www.ietf.org/archive/id/draft-francois-segment-routing-ti-lfa-00.txt): the first TI-LFA draft, November 18, 2013, and its authors
- [RFC 5715 §2](https://www.rfc-editor.org/rfc/rfc5715.html#section-2): A Framework for Loop-Free Convergence, January 2010: what micro-loops are, congestion and repair starvation
- [RFC 6976 §2.1.2](https://www.rfc-editor.org/rfc/rfc6976.html#section-2.1.2): ordered FIB updates; on link up a router updates before those that will use it
- [RFC 8333 §4](https://www.rfc-editor.org/rfc/rfc8333.html#section-4): local convergence delay at the failure, link-down only
- [RFC 8405 §1, §8](https://www.rfc-editor.org/rfc/rfc8405.html#section-8): one SPF back-off algorithm for all vendors, and its limited effect on micro-loops
- [draft-bashandy-rtgwg-segment-routing-uloop-19](https://www.ietf.org/archive/id/draft-bashandy-rtgwg-segment-routing-uloop-19.txt): Loop avoidance using Segment Routing, individual Internet-Draft, October 2026
- [RFC 5880 §1, §3.2, §6.8.3, §6.8.4, §6.8.7, §7](https://www.rfc-editor.org/rfc/rfc5880.html#section-1): why BFD was written, June 2010, and its authors; echo trade-offs, which timer changes wait for Final, the sender's multiplier, jitter, load
- [RFC 5882 §3.2, §4.2.1, §10.1](https://www.rfc-editor.org/rfc/rfc5882.html#section-4.2.1): how routing protocols should react to BFD, administrative shutdown, and the one-second limit of IS-IS Hellos
- [RFC 7419 §1](https://www.rfc-editor.org/rfc/rfc7419.html#section-1): BFD timers in hardware and the few intervals some support, December 2014
- [FRR isisd/isis_lfa.c (10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lfa.c): the repair list compared with a locally configured MSD
- [RFC 5880 §4.1, §6.4, §6.5, §6.8.2–§6.8.4](https://www.rfc-editor.org/rfc/rfc5880.html#section-4.1): BFD packet, diagnostic codes, echo, Poll/Final, slow start, timer negotiation and detection time
- [RFC 5881 §4–§5](https://www.rfc-editor.org/rfc/rfc5881.html#section-4): UDP ports 3784 (control) and 3785 (echo), TTL 255 check
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `bfdd` defaults (300 ms, multiplier 3) and echo mode on single-hop sessions only
- [FRR isisd/isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): `DEFAULT_HELLO_INTERVAL` 3, `DEFAULT_HELLO_MULTIPLIER` 10 (the 30-second hold time)
- [RFC 8491 §2, §5](https://www.rfc-editor.org/rfc/rfc8491.html#section-2): Base MPLS Imposition MSD
