# Areas, external routes, stub areas and NSSA

In a single Open Shortest Path First (OSPF) area, every link flap floods to every router and forces every router to re-run Dijkstra's Shortest Path First (SPF) algorithm over the whole network. Once a network grows past a few dozen routers, that blast radius becomes expensive. This lesson explains how OSPF divides a network into **areas**, brings outside routes in through **Autonomous System Boundary Routers (ASBRs)**, and shields small branch areas with **Stub**, **Totally Stubby**, and **Not-So-Stubby Areas (NSSAs)**.

## Why areas exist and the Backbone Rule

An **area** is a flooding boundary (Request for Comments (RFC) 2328 §3.1). Every router inside Area 1 holds the complete, detailed Link-State Database (LSDB) of Type 1 Router Link-State Advertisements (Router-LSAs) and Type 2 Network-LSAs for Area 1 — and **none** of the link graph of Area 0 or Area 2. When a link flaps inside Area 1, Area 0 and Area 2 never see a Router-LSA change.

An **Area Border Router (ABR)** sits at the boundary between areas, holds a separate LSDB for each attached area, and sets the `B`-bit in its Router-LSA. Under **RFC 3509** (the modern ABR model used by FRRouting (FRR) and Nokia SR Linux), a router acts as an active ABR only if it has an **active attachment to Area `0.0.0.0`** (the **Backbone**).

Instead of flooding Type 1 Router-LSAs across an area border, an ABR translates each reachable prefix into a **Type 3 Summary-LSA** (RFC 2328 §12.4.3): *"I (`Advertising Router`) can reach prefix `172.16.1.0/24` at cost `10`."* Notice what is missing: **there is no topology graph**. Think of international mail — inside a country (one area) the postal service knows every street, while at the border (an ABR) it hands over a pouch labelled only *"for Country B — cost 20"*.

Because ABRs pass cumulative-cost rumors without link maps, **OSPF behaves like a distance-vector protocol between areas**. To stop inter-area routing loops without running a full-network SPF, **RFC 2328 §3.2** enforces three **Backbone Rules**:

1. Every non-backbone area must connect to **Area 0** (a hub-and-spoke topology of areas).
2. All inter-area traffic must cross **Area 0**.
3. An ABR never advertises a Type 3 Summary-LSA learned from a non-backbone area back into Area 0, and every router strictly prefers an intra-area route (`O`) over an inter-area route (`O IA`) regardless of metric (RFC 2328 §16.2).

```mermaid
flowchart LR
  A1["Area 1<br/>(Type 1/2 LSDB)"] --- R2["ABR r2"]
  R2 -- "Type 3 (Adv=r2, cost 10)" --> A0["Area 0 Backbone<br/>(hub)"]
  A0 --- R3["ABR r3"]
  R3 -- "Type 3 (Adv=r3, cost 20)" --> A2["Area 2<br/>(Type 1/2 LSDB)"]
```

When a prefix crosses two ABRs (`r2` then `r3`), `r2` originates a Type 3 Summary-LSA into Area 0 with `Advertising Router = r2` and `Metric = 10`. `r3` then **re-originates** a brand-new Type 3 Summary-LSA into Area 2 with `Advertising Router = r3` and `Metric = 20` (its own cost to `r2` plus `r2`'s advertised metric).

## Inter-area summarization and blackhole routes

Even with areas, an ABR by default injects one Type 3 Summary-LSA per internal subnet. If Area 1 has `172.16.1.0/24`, `172.16.2.0/24`, and `172.16.3.0/24`, any flap on one `/24` still triggers a Type 3 withdrawal across Area 0 and Area 2.

Configuring an **area range** on the ABR collapses contiguous intra-area subnets into a single **summary** (for example `172.16.0.0/22`, RFC 2328 §3.5):

- As long as at least one component `/24` is up in Area 1, the ABR advertises only `172.16.0.0/22` into Area 0. Individual flaps inside Area 1 stay completely invisible to Area 0.
- Per **RFC 2328 §12.4.3**, the summary's advertised metric equals the **maximum** cost among its active component subnets (preventing suboptimal routing when components have different distances).

Summarization has one classic trap: if `172.16.0.0/24` inside `172.16.0.0/22` is unassigned, Area 0 still sends traffic for `172.16.0.99` to the ABR. If the ABR has a default route pointing back into Area 0, that packet loops back and forth until its Time to Live (TTL) hits zero! The fix is a local **blackhole (discard) aggregate route** on the ABR for `172.16.0.0/22`: real `/24` subnets win by longest-prefix match, while unassigned addresses hit the `/22` discard route and drop cleanly at the ABR.

## Virtual Links: repairing a disconnected area

What if a merger or link cut leaves Area 3 attached only to Area 2, with no physical connection to Area 0? Under RFC 3509, the border router between Area 2 and Area 3 has no active Area 0 link, so it is **not** an ABR and refuses to relay Area 3's routes.

**RFC 2328 §15** provides an emergency repair: an **OSPF Virtual Link** configured between two Router IDs across a normal (non-stub) **transit area** (Area 2). A virtual link acts as an unnumbered Area `0.0.0.0` point-to-point link:

- Its OSPF packets travel **unicast** (not multicast `224.0.0.5`) across the transit area, carrying **`Area ID = 0.0.0.0`** in the common OSPF header.
- Both endpoints add a **Link Type 4 (Virtual Link)** inside their Area 0 Router-LSAs and set the **`V`-bit** (`VL-endpoint`) in their transit-area Router-LSAs.
- Because the remote border router now has an active Area 0 adjacency, it promotes into a real ABR and floods Area 3's Type 3 Summary-LSAs into Area 0.

Virtual links are always treated as temporary band-aids: they cannot cross Stub or NSSA areas, they rely on transit-area reachability, and modern routers such as SR Linux do not terminate them (though SR Linux's Area 0 SPF traverses them transparently).

## External routes: ASBRs, Type 4/5 LSAs, E1 vs E2, and Forwarding Address

Routes learned outside OSPF — static routes, connected customer subnets, or Border Gateway Protocol (BGP) prefixes — enter OSPF via **redistribution** on an **Autonomous System Boundary Router (ASBR)**, which sets the `E`-bit in its Router-LSA.

Unlike Type 3 summaries, **Type 5 AS-External LSAs** (RFC 2328 §12.4.4) have **AS-wide flooding scope**: they cross every normal area **unchanged**, keeping the original ASBR's Router ID as `Advertising Router`. That creates a lookup problem for routers in other areas: `r1` in Area 1 receives a Type 5 LSA saying *"ASBR `10.255.0.3` knows `203.0.113.0/24`"*, yet `r3`'s Type 1 Router-LSA never left Area 0!

To bridge that gap, every ABR originates a **Type 4 ASBR-Summary LSA** (RFC 2328 §12.4.3) into its non-backbone areas: *"I can reach ASBR `10.255.0.3` at cost `10`."*

```figure
type: header
title: Type 5 AS-External LSA body (RFC 2328 Appendix A.4.5), after the 20-byte LSA header
fields:
  - {name: Network Mask, bits: 32, about: "Mask of the external destination"}
  - {name: E, bits: 1, highlight: true, about: "External metric type: 1 means E2 (cost outside OSPF only), 0 means E1"}
  - {name: TOS, bits: 7, value: 0, about: "Type of Service the following metric applies to; 0 in practice"}
  - {name: Metric, bits: 24, value: 50, about: "Cost of the route as seen from the ASBR"}
  - {name: Forwarding Address, short: Forward Addr, bits: 32, highlight: true, about: "Where to send traffic; 0.0.0.0 means via the ASBR itself"}
  - {name: External Route Tag, short: Route Tag, bits: 32, about: "Free tag for policy; OSPF ignores it"}
```

Every Type 5 LSA carries three key decision fields (RFC 2328 §16.4):

| Field | Worked example | How OSPF uses it |
|---|---|---|
| **Metric Type (`E`-bit)** | `Type 2` (`E=1`) or `Type 1` (`E=0`) | **E2** (default) compares *only* the external metric (using internal cost to the ASBR only as a tie-breaker). **E1** adds `internal_cost_to_ASBR + external_metric`. **E1 always beats E2.** |
| **Metric (24 bits)** | `50` | External seed cost assigned at redistribution |
| **Forwarding Address (FA)** | `0.0.0.0` or `10.255.0.5` | If `0.0.0.0`, forward toward the ASBR (`Advertising Router`). If non-zero, look up the FA recursively via an **OSPF intra-area or inter-area** route and forward straight there — if FA is unreachable via OSPF, the external route is **dropped**! |

For example, if `r1` is at internal OSPF cost `20` from ASBR `r3`, and `r3` redistributes two prefixes at external metric `50`:
- The **E2** prefix shows cost `50` on `r1` (internal cost `20` is tracked separately only for tie-breaking).
- The **E1** prefix shows total cost `20 + 50 = 70` on `r1`.

Across all LSA types, OSPF strictly enforces this route preference hierarchy (RFC 2328 §16.4, RFC 3101 §2.5), regardless of numeric metric:

**Intra-area (`O`) > Inter-area (`O IA`) > External Type 1 (`E1`) > NSSA Type 1 (`N1`) > External Type 2 (`E2`) > NSSA Type 2 (`N2`)**

## Stub, Totally Stubby and NSSA areas

A single-homed branch area with only one ABR exit does not need thousands of Type 5 external LSAs — or even Type 3 inter-area summaries. Think of a cul-de-sac with one exit road: one sign reading *"All other destinations → Main Highway"* replaces an entire national atlas.

OSPF defines four area types that control which LSAs enter an area:

| Area type | Hello Options | Blocked LSAs | Default route injected by ABR? | Local ASBR allowed? |
|---|---|---|---|---|
| **Normal** | `E=1, N=0` | None | No (unless configured) | Yes (Type 5) |
| **Stub** (RFC 2328 §3.6) | `E=0, N=0` | Type 4, Type 5 | Yes (automatic Type 3 `0.0.0.0/0`) | No |
| **Totally Stubby** | `E=0, N=0` | Type 3, Type 4, Type 5 | Yes (automatic Type 3 `0.0.0.0/0`) | No |
| **NSSA** (RFC 3101) | `E=0, N=1` | Type 4, Type 5 | Only if explicitly configured | Yes (Type 7) |

Notice that **Stub** and **Totally Stubby** use the exact same Hello Options (`E=0, N=0`): every router in the area must agree on Stub, whereas only the ABR enables `no-summary` / `summaries false` to block Type 3 LSAs too.

A **Not-So-Stubby Area (NSSA)** (RFC 3101, obsoleting RFC 1587) solves a common enterprise problem: a branch area wants to block Area 0's thousands of Type 5 routes, yet still has one local router that must redistribute a partner or static subnet into OSPF.

```mermaid
flowchart LR
  ASBR["NSSA ASBR r5"] -- "Type 7 (P=1, non-zero FA)" --> ABR["NSSA ABR Translator r4"]
  ABR -- "Translated Type 5<br/>(Adv=r4, same FA)" --> A0["Area 0 Backbone"]
```

1. **Type 7 origination (RFC 3101 §2.3):** The NSSA ASBR advertises its redistributed prefix inside the NSSA as a **Type 7 NSSA-External LSA** (area-scoped, never leaving the NSSA). It sets the **`P`-bit (Propagate = 1)** and fills in a **non-zero Forwarding Address** chosen from its active NSSA OSPF interfaces.
2. **Translator election (RFC 3101 §3.1):** If an NSSA has multiple ABRs, only the ABR with the **highest Router ID** becomes the **Translator** (preventing duplicate Type 5 LSAs).
3. **Type 7 → Type 5 translation (RFC 3101 §3.2):** The Translator converts every `P=1` Type 7 LSA into a normal **Type 5 AS-External LSA** flooded into Area 0, setting `Advertising Router` to its own Router ID and **copying the non-zero Forwarding Address verbatim** so Area 0 routers know the real target is the NSSA ASBR.
4. **Explicit default route:** Unlike a Stub area, an NSSA ABR does not inject a default route automatically unless configured; any Type 7 default carries **`P=0`** so it is never translated back into Area 0.

## What goes wrong and how you see it

- **Disconnected area (Backbone Rule broken):** A router touches Area 2 and Area 3 with no Area 0 link. Both areas' adjacencies are `Full`, yet zero Type 3 summaries cross between them.
- **Overlapping or missing summary discard route:** Two ABRs summarize overlapping blocks (or an ABR summarizes a range containing unassigned space without a local discard route). Traffic to unassigned addresses loops or gets pulled to the wrong ABR and dropped by its blackhole aggregate!
- **Area type mismatch (`E`-bit / `N`-bit):** One side of a link is Normal (`E=1`) and the other is Stub (`E=0`) or NSSA (`N=1`). Both drop each other's Hellos before `Init`, leaving an empty neighbor table.
- **Unreachable Forwarding Address:** A translated Type 5 LSA arrives in Area 0 with a non-zero FA (say `10.255.0.5`), and the LSA sits visibly in the LSDB — yet the route is completely absent from the routing table because the FA's subnet was filtered out of Area 0.

## Check your understanding

1. ABR `r2` summarizes `172.16.1.0/24` (cost 10), `172.16.2.0/24` (cost 20), and `172.16.3.0/24` (cost 30) into `172.16.0.0/22`. What metric does `r2` advertise in the Type 3 Summary-LSA per RFC 2328 §12.4.3, and why does `r2` need a local discard route for `172.16.0.0/22`?

   <details class="deeper"><summary>Answer</summary>

   `r2` advertises metric `30` (the maximum cost among active component subnets). It needs a local discard route for `172.16.0.0/22` so traffic to the unassigned `172.16.0.0/24` slice drops cleanly at `r2` instead of following a default route back to Area 0 in a forwarding loop.

   </details>

2. Why does a router in Area 1 need a **Type 4 ASBR-Summary LSA** to install a **Type 5 AS-External LSA** originated by an ASBR in Area 0 (when `FA = 0.0.0.0`)?

   <details class="deeper"><summary>Answer</summary>

   Type 5 LSAs flood unchanged with `Advertising Router` set to the ASBR's Router ID, but the ASBR's Type 1 Router-LSA never leaves Area 0. Without a Type 4 ASBR-Summary LSA from its ABR, a router in Area 1 has no path or cost to reach that ASBR.

   </details>

3. Router `r1` is at internal cost `20` from ASBR `r3`. `r3` redistributes prefix A as E2 metric `50` and prefix B as E1 metric `50`. What total cost does `r1` compute for each?

   <details class="deeper"><summary>Answer</summary>

   Prefix A (E2) has external metric `50` (ignoring the internal cost `20` unless tying another E2 route). Prefix B (E1) adds internal + external cost for a total of `20 + 50 = 70`.

   </details>

4. In an NSSA, why does the Translator ABR copy the Type 7 LSA's non-zero Forwarding Address into the translated Type 5 LSA?

   <details class="deeper"><summary>Answer</summary>

   Because the Translator ABR puts its own Router ID in `Advertising Router` of the Type 5 LSA. Preserving the NSSA ASBR's non-zero Forwarding Address lets routers compute the optimal path straight toward the actual ASBR (important when an NSSA has multiple ABRs).

   </details>

## Where you'll see this

- `ospf-multi-area-abr-summary`: ABR promotion, Type 3 Summary-LSA origination and re-origination, and cumulative inter-area cost.
- `ospf-multi-area-summarization`: collapsing `/24`s into a `/22` area range and testing the local blackhole aggregate route.
- `ospf-multi-area-virtual-links`: connecting a stranded Area 3 across transit Area 2 with a unicast Area 0 Virtual Link.
- `ospf-external-stub-nssa-asbr-external`: ASBR redistribution, Type 4/5 LSAs, and comparing E1 vs E2 metrics.
- `ospf-external-stub-nssa-totally-stubby`: shrinking an area's LSDB down to 3 LSAs with a Totally Stubby area.
- `ospf-external-stub-nssa-nssa`: NSSA Type 7 origination, Type 7 → Type 5 translation, and recursive Forwarding Address resolution.
- `ospf-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
