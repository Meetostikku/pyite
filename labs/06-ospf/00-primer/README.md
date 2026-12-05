# OSPF basics

Open Shortest Path First (OSPF) is the routing protocol most companies run inside their own network.
This module takes it apart in seven labs. This lesson comes first: the handful of ideas and words the
labs assume, with no commands.

## The problem: routes that keep themselves up to date

With static routes you type every path into every router by hand. That works for three routers. With
thirty, every new subnet means thirty edits, and when a cable breaks nothing moves traffic around
the break until someone notices.

A routing protocol lets the routers work this out among themselves. OSPF is an **Interior Gateway
Protocol (IGP)**: it runs inside one organisation's network, where every router is trusted and the
goal is simply the fastest path. (Between organisations, the Border Gateway Protocol (BGP) does a
different job, in module 08.)

## The idea: everyone draws the same map

OSPF is a **link-state** protocol. Each router describes only what it can see for itself: "I am r2,
I have a link to r1 with cost 10, a link to r3 with cost 10, and the subnet 10.2.0.0/24." It sends
that description to every other router. Every router collects every description, so each one ends
up holding the **same map** of the whole network.

From that map, each router works out the shortest path from itself to every subnet. Because the
maps are identical, the answers agree, and packets don't loop.

Think of a group of hikers who each sketch the trails around their own campsite and pass the sketches
round. Soon everyone holds the same complete map, and each can plan their own best route home.

```mermaid
flowchart TD
  A["each router describes<br/>its own links"] --> B["flooding: every description<br/>reaches every router"]
  B --> C["every router holds<br/>the same map (LSDB)"]
  C --> D["each router runs SPF<br/>from itself"]
  D --> E["routes in the<br/>routing table"]
```

## Neighbors: the Hello

Before routers can swap descriptions, they have to find each other. Every few seconds (10 by
default on broadcast and point-to-point links), an OSPF router sends a **Hello** packet out of each interface it runs OSPF on. A Hello
carries the sender's **Router ID**, a 32-bit name written like an address (say 1.1.1.1), and some
settings.

Some of those settings **must match** on both ends, or the two routers ignore each other:

| Must match | Why |
|---|---|
| area | both ends of a link belong to the same area |
| Hello and dead intervals | so each knows when the other has gone silent |
| subnet and mask (on most link types) | they must share the link's subnet |
| authentication | so a stranger can't join |

A router that hears a Hello listing its own Router ID knows the other side has heard it too: that's
**2-Way**. The pair then compare what they already know, swap whatever is missing, and reach
**Full**. Only Full neighbors share routes. The dead interval (40 seconds by default) is how long a
router waits without a Hello before declaring the neighbor gone.

```mermaid
stateDiagram-v2
  Down --> Init: a Hello arrives
  Init --> TwoWay: my ID is in its Hello
  TwoWay --> ExStart: we will swap databases
  ExStart --> Exchange: agree who leads
  Exchange --> Loading: lists compared
  Loading --> Full: missing pieces fetched
```

One classic trap lives at ExStart: if the two ends disagree on the **Maximum Transmission Unit
(MTU)**, the largest packet a link carries, the database swap never finishes and the pair stays stuck.

## LSAs: the descriptions themselves

Each description is a **Link-State Advertisement (LSA)**. The ones you'll meet most:

| LSA type | Who sends it | What it says |
|---|---|---|
| 1, router | every router | my links, their costs, my subnets |
| 2, network | the Designated Router (DR) of a shared Local Area Network (LAN) | which routers sit on this LAN |
| 3, summary | an Area Border Router | subnets in another area, and their cost |
| 4 and 5, external | about and from an Autonomous System (AS) Boundary Router | routes from outside OSPF |
| 7, NSSA external | a boundary router in a Not-So-Stubby Area (NSSA) | external routes inside a special area |

Every LSA has a header with its **age** (seconds since it was made), a **sequence number** (higher
means newer) and a **checksum**. When a link changes, the router sends a new copy with a higher
sequence number, and the old one is replaced everywhere.

Spreading LSAs is called **flooding**: a router that gets a new LSA passes it to every neighbor
except the one it came from, and each neighbor acknowledges it, so nothing is silently lost. All the
LSAs a router holds make up its **Link-State Database (LSDB)**: the shared map.

## SPF: shortest path from here

Each router runs **Shortest Path First (SPF)**, an algorithm by Edsger Dijkstra, over its LSDB. It
starts at itself, adds the nearest router, then the next nearest, and so on, until every subnet has
a best path and a next hop.

"Shortest" means the lowest total **cost**. Each interface has a cost, usually worked out from its
speed: a reference bandwidth divided by the link's bandwidth. With a reference of 100 gigabits per
second, a 10-gigabit link costs 10 and a 1-gigabit link costs 100. The path's cost is the sum of
the costs on the way out.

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

## Areas: keeping the map small

Every router runs SPF over the whole map, and every change floods to every router. In a network of a
thousand routers that's a lot of work, most of it about links far away.

So OSPF cuts the network into **areas**. Routers in one area hold the detailed map of their own
area only. **Area 0**, the **backbone**, sits in the middle, and every other area must touch it.

An **Area Border Router (ABR)** sits in two areas, area 0 and another one. It doesn't pass the
detailed map across. It sends a short summary instead (a type 3 LSA): "subnet 10.2.0.0/24 is in
there, cost 30." Between areas, routers trust the ABR's word, like a signpost, rather than seeing
every link. An ABR can also **summarise**: announce one 10.2.0.0/16 instead of 256 small subnets.

```mermaid
flowchart TD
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

Routes from outside OSPF, say a static route or a route learned from BGP, come in at an
**Autonomous System Boundary Router (ASBR)** as **external** routes. An **E2** external route keeps
the cost the ASBR gave it; an **E1** route adds the cost of getting to the ASBR.

Some areas don't need all those external routes. A **stub area** blocks them and gets a default
route from the ABR instead; a **totally stubby** area blocks inter-area summaries too. A
**Not-So-Stubby Area (NSSA)** is a stub area that may still have its own small ASBR, which sends its
routes as type 7, and the ABR turns them into type 5 for everyone else.

## The DR: one spokesperson for a shared LAN

Most links join exactly two routers. A **broadcast** link, an Ethernet switch with many routers on
it, joins several. If six routers on one switch all became Full with each other, that would be 15
adjacencies, each flooding the same LSAs.

So the routers on a LAN elect a **Designated Router (DR)** and a **Backup Designated Router (BDR)**.
Everyone becomes Full with the DR and BDR only, and the DR describes the LAN in a type 2 LSA. It's
like a meeting that picks a note-taker: everyone tells the note-taker, and the note-taker tells
everyone. The highest **priority** wins, then the highest Router ID; a new router with a higher
priority does not take over from a working DR.

On a link with just two routers the election is wasted effort, so labs often set the link type to
**point-to-point**: no DR, and the pair go straight to swapping databases.

## OSPF for IPv6

OSPF version 2 carries IPv4. **OSPFv3** carries IPv6. The ideas are the same: Hellos, LSAs, areas,
SPF. The differences, covered in their own lab, are that neighbors talk using **link-local**
addresses, and addresses moved out of the router LSA into LSAs of their own.

## Reacting fast

When a link fails, OSPF only reacts once it knows. Waiting out a 40-second dead interval is slow, so
labs add **Bidirectional Forwarding Detection (BFD)**, a tiny hello that notices a dead link in under
a second. Routers also wait a moment before running SPF, so a burst of changes is handled in one go.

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
