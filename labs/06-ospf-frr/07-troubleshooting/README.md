# OSPF troubleshooting

## Scenario

An overnight maintenance window left a multi-area Open Shortest Path First (OSPF) network broken in six places. Six routers connect three host Local Area Networks (LANs) — `h1` in Area 1, `h2` in Area 2, and `h3` in Area 0 — plus three internal service prefixes (`172.16.2.0/24` and `172.16.3.0/24` on `r1`, and `172.16.1.0/24` on `r5`).

All Layer 1 and Layer 2 links are up and every directly connected pair of routers can ping each other. Your job is to work through six open incident tickets, diagnose each root cause from live router state and packet captures, and restore full reachability across all hosts and service prefixes without breaking working parts of the network.

| Node | Platform | Role | Loopback | Interfaces |
|------|----------|------|----------|------------|
| `h1` | Host | Area 1 client | — | `eth1` `192.168.1.10/24` (gw `192.168.1.1`) |
| `r1` | FRR | Area 1 router | `10.255.0.1/32` (`lo`), `lo0` `172.16.2–3.1/24` | `eth1` `192.168.1.1/24` → h1, `eth2` `10.0.1.0/31` → r2 |
| `r2` | FRR | Area Border Router (ABR 1–0) | `10.255.0.2/32` (`lo`) | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.2.0/31` → r3 |
| `r3` | FRRouting (FRR) | Area 0 core router | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r2, `eth2` `10.0.3.0/31` → r4, `eth3` `10.0.5.0/31` → r6 |
| `r4` | FRR | Area Border Router (ABR 0–2) | `10.255.0.4/32` (`lo`) | `eth1` `10.0.3.1/31` → r3, `eth2` `10.0.4.0/31` → r5 |
| `r5` | FRR | Area 2 router | `10.255.0.5/32`, `172.16.1.1/24` (`lo`) | `eth1` `10.0.4.1/31` → r4, `eth2` `192.168.2.1/24` → h2 |
| `h2` | Host | Area 2 server | — | `eth1` `192.168.2.10/24` (gw `192.168.2.1`) |
| `r6` | FRR | Area 0 branch router | `10.255.0.6/32` (`lo`) | `eth1` `10.0.5.1/31` → r3, `eth2` `192.168.3.1/24` → h3 |
| `h3` | Host | Area 0 client | — | `eth1` `192.168.3.10/24` (gw `192.168.3.1`) |

## Concepts for this lab

This final lab draws on every OSPF mechanism taught in `ospf-reading-adjacencies-and-network-types`, `ospf-reading-lsas-lsdb-and-spf`, and `ospf-reading-areas-external-and-stubs`. Rather than guessing at configuration lines, isolate every incident using OSPF's **four-stage pipeline** — checking each stage in order from the wire up to the Forwarding Information Base (FIB).

### Why OSPF troubleshooting is a four-stage funnel

Think of OSPF like a water pipe running from a pump to a tap: if no water leaves the pump (Stage 1), inspecting the tap filter (Stage 4) only wastes time. Every OSPF stage depends strictly on the stage before it, so identifying *which* stage stopped immediately narrows a fault down to a small set of protocol checks:

- **Stage 1 — Link & Hello validation (Request for Comments (RFC) 2328 §10.5):** Every OSPF packet rides directly inside Internet Protocol (IP) protocol 89 (`224.0.0.5` AllSPFRouters on standard links). Before a router even creates a neighbor entry (`Down → Init`), every incoming Hello must pass a strict validation gate across the common header and Hello body. A failure here produces a silent drop: Layer 3 ping works fine across the cable, yet `show ip ospf neighbor` remains completely empty.
- **Stage 2 — Neighbor Finite State Machine (FSM) & database exchange (RFC 2328 §10.6):** Once both routers see each other in Hellos (`2-Way`), they walk through the database-sync states to negotiate sequence ownership, exchange Link-State Advertisement (LSA) header summaries in Database Description (DD) packets, and fetch missing LSAs with Link State Request and Link State Update (LSU) packets. A failure in this stage leaves the neighbor visible in the neighbor table yet permanently stuck before `Full`, with repeating DD packets on the wire and the same state in every `neighbor detail` you take.
- **Stage 3 — Link-State Database (LSDB) & Shortest Path First (SPF) consistency (RFC 2328 §12.4, §16.1):** Reaching `Full` only proves that two neighbors hold identical LSAs — it never guarantees they installed routes across the link. Phase 1 of Dijkstra's SPF algorithm walks the transit graph and enforces a mandatory **two-way connectivity check** between adjacent vertices before Phase 2 attaches host and loopback prefixes. If two routers describe their shared link inconsistently in their LSAs, the adjacency stays `Full` while SPF silently skips the link.
- **Stage 4 — Inter-area boundaries & FIB forwarding (RFC 2328 §16.2):** Even with `Full` adjacencies and healthy intra-area LSDBs, Area Border Routers (ABRs) translate prefixes across Area `0.0.0.0` using Type 3 Summary-LSAs, and every router's data plane forwards strictly by **longest-prefix match** in its FIB. Comparing ABR Type 3 LSAs against each router's routing table and running hop-by-hop `traceroute` pinpoints the exact router where packets divert or drop.

### Correlating three independent views

Configuration tells you what someone meant to set up; the network only acts on what each router actually sends and installs. Every router here speaks the same RFC 2328 wire format, so always correlate three independent views before changing configuration:

1. **Live packet captures (`proto 89`):** Capturing five seconds of OSPF traffic on a failing link shows the exact header and body fields each router actually transmits on the wire — often faster than reading running configurations line by line.
2. **Interface and neighbor detail:** `show ip ospf interface` and `show ip ospf neighbor detail` report live timers, interface roles and network types, the values each side uses, retransmission queues, and adjacency state. FRR keeps no per-reason discard counters, so when a neighbor never appears, compare the two ends' interface output field by field and confirm with the capture.
3. **LSDB, OSPF routing table, and `traceroute`:** Comparing `show ip ospf database` (add `router`, `summary` or `external` to decode the LSA bodies) against `show ip ospf route`, `show ip route`, and `traceroute` cleanly separates control-plane advertisement faults from data-plane forwarding faults.

### Why triage order matters during a multi-fault outage

In a multi-area OSPF domain, Area `0.0.0.0` (the backbone) is the central hub connecting every non-backbone area. When multiple incidents occur at once, restoring backbone and ABR adjacencies first stabilizes inter-area LSA origination so that downstream area, topology, and forwarding symptoms become cleanly observable one at a time.

## Before you start

Finish the `ospf-adjacencies-frr` through `ospf-convergence-frr` series (`ospf-adjacencies-hellos-frr` through `ospf-convergence-graceful-restart-frr`); this final lab pulls together OSPF neighbor formation, LSDB inspection, multi-area summaries, and area design on FRR.

## Diagnostic method

Treat OSPF as a four-stage pipeline: **Control-plane reachability → Neighbor state (`Down → Full`) → LSDB consistency → Routing table & FIB**. Never jump straight to editing configuration; prove which stage stopped first.

```mermaid
flowchart TD
  S1["1. Ping direct link"] --> S2["2. Neighbor state?"]
  S2 -->|Empty| C1["Inspect Hello fields & captures"]
  S2 -->|Stuck before Full| C2["Inspect neighbor detail & DD packets"]
  S2 -->|Full, no routes| C3["Inspect Router/Network LSAs & interface config"]
  S2 -->|Routes present, packets drop| C4["Traceroute & inspect ABR summaries / FIB"]
```

Keep these diagnostic commands handy on every router:

```on:r2
show ip ospf interface
show ip ospf neighbor detail
show ip ospf database
```

```on:r3
show ip ospf interface
show ip ospf neighbor detail
show ip ospf database
show ip ospf route
```

```vendors
ios-xe:
  cmd: show ip ospf neighbor detail
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
junos:
  cmd: show ospf neighbor detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: show router ospf neighbor detail
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

You can also open **Capture** on any link with the **OSPF** preset (`proto 89`), or replay past control-plane exchanges in **Flows → History**.

## Part 1 — Adjacency tickets (Tasks 1–3)

Three transit links fail to reach `Full` state. Work from west to east so the backbone comes up cleanly.

**Predict.** Before opening a single configuration file, compare the three symptoms below: which two tickets will show an **empty** neighbor table (Stage 1 Hello drops), and which ticket will show a neighbor **stuck before `Full`** (Stage 2 DD exchange)?

**Task 1.** Ticket 1 (`r1–r2`, Area 1): `h1` cannot reach any destination beyond `r1`, and `r1` and `r2` have no OSPF adjacency across `10.0.1.0/31`. Inspect OSPF interface and area state on `r1` and `r2`, capture packets on `r1–r2`, find the cause, and bring `r1–r2` to `Full`.

**Task 2.** Ticket 2 (`r2–r3`, Area 0): `r2` and `r3` discover each other across `10.0.2.0/31`, yet the adjacency stalls before reaching `Full` and no routes cross between `r2` and `r3`. Inspect neighbor detail on `r2` and packet captures on `r2–r3`, fix the underlying cause without masking it, and verify `r2–r3` reaches `Full`.

**Task 3.** Ticket 3 (`r3–r4`, Area 0): `r3` and `r4` can ping across `10.0.3.0/31`, yet neither router lists the other as an OSPF neighbor. Compare OSPF interface parameters and captured packets on both ends of `r3–r4`, find the cause, and verify `r3–r4` reaches `Full`.

Once Tasks 1–3 are resolved, verify that `r1`, `r2`, `r3`, and `r4` form a continuous `Full` chain across Area 1 and Area 0. Explain to yourself *which* RFC 2328 packet check rejected each of the three links (`Hello` validation in §10.5 vs `Database Description` validation in §10.6) and why each produced a different symptom in `show ip ospf neighbor`.

## Part 2 — Topology, identity, and forwarding tickets (Tasks 4–6)

With the main backbone adjacencies up, three subtler failures remain — including one where the neighbor table already says `Full`, and one where packets leave `h3` cleanly only to vanish mid-network.

```mermaid
flowchart LR
  S3["Stage 3: LSDB & SPF<br/>Check Router/Network LSAs"] --> S4["Stage 4: ABR & FIB<br/>Check Type 3 summaries + traceroute"]
```

**Predict.** For a link whose neighbor state is already `Full` yet installs zero OSPF routes (Ticket 4), will the fault appear in packet captures of Hellos, or inside the decoded Link-State Database? And for a prefix that leaves `h3` yet vanishes mid-network (Ticket 6), which diagnostic tool pinpoints the exact router dropping packets?

**Task 4.** Ticket 4 (`r4–r5`, Area 2): Check `show ip ospf neighbor` on `r4` and `r5` — the adjacency already shows `Full`, yet `r4` has **no OSPF route** to `h2` (`192.168.2.0/24`) or `r5`'s loopback (`10.255.0.5/32`)! Inspect the Area 2 LSDB (`show ip ospf database router`) and OSPF interface state on both routers, find why SPF rejects the link, and fix it so `r4` installs Area 2's routes.

**Task 5.** Ticket 5 (`r3–r6`, Area 0 branch): `h3` (`192.168.3.10`) is isolated from the rest of the network and `r3` shows no adjacency on `eth3` (`10.0.5.0/31`). Inspect the OSPF process state and captured Hello headers on `r3` and `r6`, find the cause, and confirm `r3` learns `192.168.3.0/24`.

**Task 6.** Ticket 6 (Service prefixes `172.16.1.1` and `172.16.2.1`): Once Tickets 1–5 are fixed, run **Traceroute h3 → 172.16.2.1 (Area 1 service)** and **Traceroute h3 → 172.16.1.1 (Area 2 service)** from the **Tests** panel. Notice that `172.16.2.1` lives on `r1` in Area 1, yet packets from `h3` never reach `r1`! Inspect the Area 0 Type 3 Summary-LSAs (Link-State Advertisements) and the routing tables on ABRs `r2` and `r4`, find where the packets stop and why, fix the cause without breaking reachability elsewhere, and confirm both service prefixes and all three hosts (`h1`, `h2`, `h3`) reach one another.

### What happened

After all six tickets pass, step back and map each failure back to the four-stage pipeline:

- **Hello-stage drops** never create a neighbor entry — look at interface parameters, area configuration, and packet captures.
- **Database-exchange stalls** leave a neighbor stuck before `Full` — inspect neighbor detail and repeating Database Description (DD) packets.
- **Post-Full SPF failures** hide inside the LSDB even when `show ip ospf neighbor` looks healthy.
- **Forwarding-stage failures** appear when you trace packets against longest-prefix match and ABR routing tables.

## Implementation notes

- **What FRR shows, and what it doesn't:** FRR `ospfd` decodes full LSAs (`show ip ospf database router`, `summary`) and shows every interface parameter (`show ip ospf interface`) and neighbor state (`show ip ospf neighbor detail`), but it keeps no per-reason counter of the packets it drops. Some vendors do (Nokia's `neighbor detail` keeps per-reason discard counters, for example). On FRR the packet capture is the drop counter: if one side sends and the other never answers, compare the fields in the captured packets.
- **When a change doesn't seem to apply on FRR:** most `ospfd` changes take effect at once, but a few only apply when the OSPF process restarts. If a fix you're sure of changes nothing, run `clear ip ospf process` on that router and check again.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-troubleshooting-frr
```

## Further consideration

1. **Why "neighbor is Full" is never proof of reachability:** Ticket 4 and Ticket 6 both leave healthy `Full` adjacencies while dropping production traffic. What checks belong in an automated post-change verification suite beyond checking neighbor state?
2. **Reading captures vs reading show commands:** When two routers disagree on an OSPF link (and in real networks they are often from different vendors), why is capturing five seconds of `proto 89` packets often faster than comparing running configs line by line?
3. **Clean address planning across areas:** How should an enterprise allocate address space per OSPF area so inter-area routing stays simple and predictable as the network grows?
4. **Incident triage order under pressure:** During a live outage with six simultaneous tickets like this lab, why did fixing Area 0 and ABR adjacencies first make Tickets 4–6 dramatically easier to isolate?

## Reference

- [RFC 2328 §10.5–§10.6](https://www.rfc-editor.org/rfc/rfc2328#section-10.5): Receiving Hello packets and Database Description packets (Part 1)
- [RFC 2328 §12.4.1–§12.4.3](https://www.rfc-editor.org/rfc/rfc2328#section-12.4.1): Router-LSA link types, Network-LSAs, and ABR Summary-LSA origination (Part 2)
- [RFC 2328 §16.1–§16.2](https://www.rfc-editor.org/rfc/rfc2328#section-16.1): Intra-area SPF graph matching and inter-area route calculation (Part 2)
- [FRRouting 10.4 OSPFv2 Show Commands](https://docs.frrouting.org/en/latest/ospfd.html): `show ip ospf interface`, `neighbor`, `database`, and `route` (Parts 1–2)
