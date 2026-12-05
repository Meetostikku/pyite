# Reference bandwidth and Dijkstra's SPF by hand

## Scenario

All four routers in the Area 0 diamond share the same synchronized Link-State Database (LSDB), including `r4`'s new `10.255.104.4/32` prefix from the last lab. Right now every link costs `10`, the value FRRouting (FRR) derives from its default reference bandwidth, so the costs say nothing about which links you prefer. In this lab you set one reference bandwidth on all four routers, apply an explicit cost plan, and check Dijkstra's Shortest Path First (SPF) math by hand.

| Node | Platform | Target Reference Bandwidth | Target Interface Costs |
|------|----------|---------------------|------------------------|
| `r1` | FRR | `200000` Mbps (200 Gbps) | `eth1` (`r2`): `10`, `eth2` (`r3`): `15` |
| `r2` | FRR | `200000` Mbps (200 Gbps) | `eth1` (`r1`): `10`, `eth2` (`r4`): `20` |
| `r3` | FRR | `200000` Mbps (200 Gbps) | `eth1` (`r1`): `15`, `eth2` (`r4`): `15` |
| `r4` | FRR | `200000` Mbps (200 Gbps) | `eth1` (`r2`): `20`, `eth2` (`r3`): `15` |

## Concepts for this lab

In `ospf-lsdb-spf-lsa-flooding-frr` you inspected Type 1 Router and Type 2 Network Link-State Advertisements (LSAs) and traced reliable flooding; for the full theory, read `ospf-reading-lsas-lsdb-and-spf`. This lab adds **reference bandwidth**, **outgoing link costs**, and **Dijkstra's two-phase Shortest Path First (SPF) algorithm**.

### How OSPF computes link costs

Open Shortest Path First (OSPF) computes each interface's default cost from its link speed using integer division:

`Cost = floor(Reference Bandwidth / Interface Bandwidth)` (minimum `1`, maximum `65535` because the LSA metric field is 16 bits).

Legacy routers defaulted to `100 Mbps`, which clamped every 1 Gbps (`floor(100 / 1000) = 0 → 1`), 10 Gbps, and 100 Gbps link to cost `1` — making OSPF blind to speed differences. Raising the reference bandwidth to **`200 Gbps`** restores granularity: a 100G link costs `2`, a 25G link costs `8`, a 10G link costs `20`, and a 1G link costs `200`.

Modern implementations raised that default, but **not to the same number, nor in the same unit**. Cisco still uses 100 Mbit/s unless you change it, while FRR 10.4 uses **`100000` Mbit/s (100 Gbps)**: each veth here reports `BW 10000 Mbit`, so `100000 / 10000` gives the `Cost: 10` you saw on every link. Mix routers with different references and the same link gets different costs at each end.

That is why `r1` currently reaches `10.255.0.4/32` at cost **`20`** over a path that nobody chose: every link is just `10`. Watch the unit: FRR's `auto-cost reference-bandwidth` is in Mbit/s, while some vendors' equivalent (the `reference-bandwidth` of Nokia's Service Router Operating System (SR OS), in the vendor tabs) is in kbit/s.

### Outgoing cost and asymmetric paths

OSPF always charges a link's cost in the **outgoing** direction — the metric advertised by the router sending traffic onto that link (Request for Comments (RFC) 2328 §16.1). If Router A sets cost `10` on its end of a cable while Router B sets cost `50` on the other end, forward traffic from A to B pays `10` while return traffic from B to A pays `50`, which can push forward and return traffic onto completely different paths across a mesh. Always configure matching reference bandwidth and explicit interface costs on **both** ends of every transit link.

```mermaid
flowchart LR
  A["Router A"] -- "A to B: cost 10" --> B["Router B"]
  B -- "B to A: cost 50" --> A
```

### Dijkstra's two-phase SPF (RFC 2328 §16.1)

Every router runs Dijkstra's algorithm independently with itself as the root of the Shortest Path Tree (SPT) at cost `0`, maintaining a candidate list of unvisited vertices:

1. **Phase 1 (Transit graph):** Pop the lowest-cost candidate vertex and add it to the SPT. For every link in that vertex's LSA, verify **two-way connectivity** (the remote vertex's LSA must point back), compute `total_cost = vertex_cost + link_metric`, and update the candidate list — keeping **both** next hops whenever two paths tie on cost. Edges leaving a Type 2 Network-LSA back to an attached router always cost **`0`** so a broadcast Local Area Network (LAN) is charged once, not twice.
2. **Phase 2 (Stub networks):** Walk every router in the finished SPT and attach each of its Type 3 Stub prefixes (such as `/32` loopbacks at cost `0` or `/31` transit subnets) using that router's total cost and next hop(s).

### Reading `show ip ospf route` on FRR

In `show ip ospf route`, `N` marks a Network route (`R` marks a router entry for an Area Border Router (ABR) or Autonomous System Boundary Router (ASBR)), `[30]` is the total computed SPF cost, `area: 0.0.0.0` is the source area, and each `via <next-hop>, <interface>` line is an installed equal-cost path. That is OSPF's own result. `show ip route <prefix>` shows what zebra actually installed in the routing table: `Known via "ospf", distance 110, metric 30` and one `* <next-hop>, via <interface>` line per installed path.

## Before you start

- `ospf-lsdb-spf-lsa-flooding-frr`: Type 1 Router LSAs, Type 2 Network-LSAs, and reliable flooding.

## Reference bandwidth and Dijkstra's SPF

When you standardize every router to **200 Gbps** and apply the explicit symmetric costs in the diagram, you can trace Dijkstra's two-phase SPF (Request for Comments (RFC) 2328 §16.1) from `r1` by hand:

```mermaid
flowchart LR
  R1["r1"] -- "10" --- R2["r2"]
  R2 -- "20" --- R4["r4"]
  R1 -- "15" --- R3["r3"]
  R3 -- "15 (LAN DR)" --- N["Net 10.0.4.1<br/>Type 2"]
  N -- "0" --- R4
```

| Step | Popped vertex | Total cost | Next hop(s) from `r1` | Newly relaxed candidates |
|------|---------------|------------|-----------------------|--------------------------|
| 1 | `r1` (root) | `0` | — (self) | `(r2, 10, via 10.0.1.1)`, `(r3, 15, via 10.0.2.1)` |
| 2 | `r2` | `10` | `10.0.1.1` (`eth1`) | `(r4, 10+20=30, via 10.0.1.1)` |
| 3 | `r3` | `15` | `10.0.2.1` (`eth2`) | `(Net 10.0.4.1, 15+15=30, via 10.0.2.1)` |
| 4 | `Net 10.0.4.1` (Type 2) | `30` | `10.0.2.1` (`eth2`) | `(r4, 30+0=30, via 10.0.2.1)` — **ties `r4` (30)!** |
| 5 | `r4` | **`30`** | **`10.0.1.1` and `10.0.2.1`** | — |

Notice how the Type 2 Network-LSA's zero-cost edge keeps the `r3–r4` broadcast Local Area Network (LAN) at cost `15` (not `30`), creating an exact **30 vs 30** tie between north and south.

**Predict.** After you configure those symmetric costs on all four routers, both north (`r1–r2–r4`) and south (`r1–r3–r4`) cost `30`. Will `r4` and `r1` both install two next hops to each other's loopbacks, or will they behave differently?

**Task 1.** Set a unified **200 Gbps** reference bandwidth (`200000` Mbit/s) on all four routers and configure the explicit symmetric link costs (`r1–r2`: `10`, `r2–r4`: `20`, `r1–r3`: `15`, `r3–r4`: `15`):

```on:r1
configure terminal
interface eth1
 ip ospf cost 10
exit
interface eth2
 ip ospf cost 15
exit
router ospf
 auto-cost reference-bandwidth 200000
exit
end
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     auto-cost reference-bandwidth 200000
    interface GigabitEthernet1
     ip ospf cost 10
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: |
    # SR OS reference-bandwidth is in kbps (200000000 = 200 Gbps)
    /configure router "Base" ospf 0 reference-bandwidth 200000000
    /configure router "Base" ospf 0 area 0.0.0.0 interface "to-r2" metric 10
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r2
configure terminal
interface eth1
 ip ospf cost 10
exit
interface eth2
 ip ospf cost 20
exit
router ospf
 auto-cost reference-bandwidth 200000
exit
end
```

```on:r3
configure terminal
interface eth1
 ip ospf cost 15
exit
interface eth2
 ip ospf cost 15
exit
router ospf
 auto-cost reference-bandwidth 200000
exit
end
```

```on:r4
configure terminal
interface eth1
 ip ospf cost 20
exit
interface eth2
 ip ospf cost 15
exit
router ospf
 auto-cost reference-bandwidth 200000
exit
end
```

Compare your hand table against `r4`'s SPF table and `r1`'s routing table:

```on:r4
show ip ospf route
```

```on:r1
show ip route 10.255.0.4/32
```

Every cost on `r4` matches our hand calculation (`r3`: `15`, `r2`: `20`, `r1`: `30` via **both** `10.0.3.0` and `10.0.4.1`):

```text
============ OSPF network routing table ============
N    10.255.0.1/32         [30] area: 0.0.0.0
                           via 10.0.3.0, eth1
                           via 10.0.4.1, eth2
N    10.255.0.2/32         [20] area: 0.0.0.0
                           via 10.0.3.0, eth1
N    10.255.0.3/32         [15] area: 0.0.0.0
                           via 10.0.4.1, eth2
```

`r1`, by contrast, still lists a single next hop at the same cost:

```text
Routing entry for 10.255.0.4/32
  Known via "ospf", distance 110, metric 30, best
  Last update 00:00:03 ago
  * 10.0.1.1, via eth1, weight 1
```

### What happened

Updating costs made every router re-originate its Type 1 Router-LSA and re-run RFC 2328 §16.1 SPF. Both `r1` and `r4` computed exact total cost **`30`**. Yet look at `r1`: `r4` installed **two** next hops while `r1` installed **only one**! Both run the same software, so the difference is configuration; finding and fixing it is the next lab.

<details class="deeper"><summary>Going deeper: route preference and administrative distance</summary>

FRR gives OSPF routes administrative distance `110` (the `[110/30]` in `show ip route`): when two protocols offer the same prefix, the lower distance wins. Other vendors pick other numbers (Nokia gives internal Open Shortest Path First version 2 (OSPFv2) routes preference `10` and externals `150`), so the same two protocols can win in a different order on another box. FRR 10.4 defaults to `auto-cost reference-bandwidth 100000` (Mbit/s) and omits that default from `show running-config`. A reference of 200 Gbit/s alone would make every 10 Gbit/s veth cost `20`; the explicit `ip ospf cost` overrides that per interface.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-lsdb-spf-spf-costs-frr
```

## Security lens

- An attacker who compromises one router or injects a forged Type 1 Router-LSA with link metric `1` can pull traffic across a path they control (metric manipulation / traffic attraction) for eavesdropping or man-in-the-middle inspection.
- Notice it: `show ip ospf route` or `show ip route ospf` shows an unexpected lower metric or changed next hop.
- Stop it: authenticate OSPF adjacencies, audit OSPF interface metrics in configuration management, and monitor unexpected next-hop shifts via telemetry.

## Further consideration

1. What happens if `r3` sets cost `15` and `r4` sets cost `50` on the same broadcast LAN `10.0.4.0/30`? Because edges out of the Type 2 Network-LSA cost `0`, trace how forward and return paths diverge.
2. Why is it dangerous to change `auto-cost reference-bandwidth` on only half of a network during a migration?

## Reference

- [RFC 2328 §16.1](https://www.rfc-editor.org/rfc/rfc2328#section-16.1): Dijkstra's SPF calculation, Type 2 zero-cost edges, and stub phase
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `auto-cost reference-bandwidth` (Mbps), `ip ospf cost`, and `show ip ospf route`
