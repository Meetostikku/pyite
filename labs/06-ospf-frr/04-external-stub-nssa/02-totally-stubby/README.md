# Stub and Totally Stubby areas

## Scenario

In the last lab `r3` redistributed two external routes as Type 5 Link-State Advertisements (LSAs), which flooded all the way into Area 1 alongside Type 3 and Type 4 summaries. `r1` now holds a dozen LSAs even though it has only **one** exit (`r2`) to the rest of the network. In this lab you convert Area 1 into a **Totally Stubby area**, shrinking `r1`'s Link-State Database (LSDB) down to 3 LSAs and a single `0.0.0.0/0` default route.

| Node | Platform | Role | Area 1 Config |
|------|----------|------|---------------|
| `r1` | FRRouting (FRR) | Area 1 internal router | `area 0.0.0.1 stub` |
| `r2` | FRR | Area Border Router (ABR) (Area 1 ↔ Area 0) | `area 0.0.0.1 stub no-summary` |

## Concepts for this lab

In `ospf-external-stub-nssa-asbr-external-frr` you saw Type 4 and Type 5 Link-State Advertisements (LSAs) flood into every normal area; for the full comparison of area types, read `ospf-reading-areas-external-and-stubs`. This lab adds **Stub** and **Totally Stubby** areas, the Hello Options **`E`-bit**, and ABR default-route injection.

### Stub vs Totally Stubby areas (RFC 2328 §3.6)

Think of a cul-de-sac with one exit road: you do not need a map of every city in the country — one sign saying *"All other destinations → Main Highway"* is enough. Request for Comments (RFC) 2328 §3.6 offers two levels of filtering on single-exit Open Shortest Path First (OSPF) areas:

- **Stub area:** The Area Border Router (ABR) blocks **Type 4** and **Type 5** external LSAs from entering the area and automatically injects a **`0.0.0.0/0` Type 3 Summary-LSA default**. No Autonomous System Boundary Router (ASBR) is allowed inside a Stub area, and Area `0.0.0.0` itself can never be configured as a stub.
- **Totally Stubby area** (`area <id> stub no-summary` on the ABR only; Nokia calls it `summaries false`, in the vendor tabs): blocks **Type 3** inter-area summaries as well, leaving only intra-area Type 1/2 LSAs plus the single `0.0.0.0/0` Type 3 default.

For example, imagine an enterprise with 500 redistributed external routes and 80 inter-area prefixes feeding a single-exit branch area containing 2 routers. As a **normal** area, the branch holds `582+` LSAs and recalculates external routes on every Internet or partner flap. As a **Stub** area, it drops to `83` LSAs (Type 1/2 + 80 Type 3 + 1 default). As a **Totally Stubby** area, it shrinks to just **`3` LSAs** (2 Router-LSAs + `0.0.0.0/0`).

```mermaid
flowchart LR
  A0["Area 0<br/>(Types 3, 4, 5)"] --> ABR["r2 ABR<br/>(stub no-summary)"]
  ABR -- "Blocks Types 3, 4, 5<br/>Injects 0.0.0.0/0 only" --> R1["r1 (Area 1)<br/>3 LSAs total"]
```

### Why the `E`-bit must match on every router, while `no-summary` is ABR-only

Every OSPF Hello packet carries an 8-bit **Options** field (RFC 2328 Appendix A.2) containing the **`E`-bit** (External Routing Capability, bit `0x02`). Normal areas advertise `E=1`; Stub areas advertise `E=0`. Under RFC 2328 §10.5, a router silently drops any Hello whose `E`-bit disagrees with its own area type before the neighbor even reaches `Init` — preventing a half-stub area where some routers accept Type 5 LSAs and others reject them.

Because both Stub and Totally Stubby areas advertise the exact same `E=0` in Hellos, internal routers (`r1`) only need `stub`. Only the ABR (`r2`) needs `no-summary` because only the ABR decides which Type 3 Summary-LSAs to originate into the area.

### Reading `show ip ospf database` after stub conversion

In `show ip ospf database` on `r1`, every area heading gains a `[Stub]` tag (`Router Link States (Area 0.0.0.1 [Stub])`). Under `Summary Link States`, the line with `Link ID 0.0.0.0`, `ADV Router 10.255.0.2` and `Route 0.0.0.0/0` is the ABR's automatic default route (`Age` starts near `0` right after conversion). Lines with `Age 3600` are old LSAs being flushed (MaxAge); ignore them. Two Router-LSAs plus that single `0.0.0.0` summary, with no live `ASBR-Summary` entries, confirm Area 1 is Totally Stubby. The `AS External Link States` section is AS-wide rather than per area, so the two old Type 5 LSAs linger there until they age out; `show ip route ospf` proves `r1` no longer uses them.

## Before you start

- `ospf-external-stub-nssa-asbr-external-frr`: Type 4 ASBR-Summary and Type 5 AS-External LSAs.

## Stub and Totally Stubby areas

Count the entries in `r1`'s LSDB right now (`show ip ospf database`): 12 LSAs: 2 Router, 7 Summary (Type 3), 1 ASBR-Summary (Type 4) and 2 AS-External (Type 5), even though `r1` has only **one** exit (`r2`). In a real company with thousands of external routes, flooding all of them into single-homed branch areas wastes memory and Central Processing Unit (CPU) cycles for zero benefit.

```show
title: "Converting Area 1 into a Totally Stubby area (E-bit = 0)"
text: "After Task 1, r1–r2 Hellos clear the E-bit (External Routing: Not capable), and r2 replaces all Type 3, 4, and 5 LSAs in Area 1 with one Type 3 0.0.0.0/0 default LSA."
live: {link: "r1:eth2", filter: "proto 89", match: "Hello", label: "Stub Hello (E=0)", color: "#1c7ed6"}
simulate:
  - {from: r1, to: r2, label: "Hello (Options E=0, Stub)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "Hello (Options E=0, Stub)", at: 0.7, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "Type 3 Default 0.0.0.0/0 only", at: 1.6, color: "#2b8a3e"}
```

**Predict.** Once Area 1 becomes Totally Stubby, how many total LSAs will remain in `r1`'s LSDB, and what happens to the `r1–r2` adjacency if you configure `stub` on `r1` before `r2`?

**Task 1.** Convert Area `0.0.0.1` into a **Totally Stubby area** by setting `stub` on `r1` and `stub no-summary` on ABR `r2`:

```on:r1
configure terminal
router ospf
 area 0.0.0.1 stub
exit
end
```

```on:r2
configure terminal
router ospf
 area 0.0.0.1 stub no-summary
exit
end
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     area 1 stub no-summary
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: |
    /configure router "Base" ospf 0 area 0.0.0.1 stub summaries false
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

Inspect `r1`'s shrunken LSDB and route table, and open **Capture** on `r1:eth2` (**OSPF** preset) to confirm `External Routing: Not capable (0)` in the Hello Options:

```on:r1
show ip ospf database
show ip route ospf
```

Area 1 now counts **3 LSAs** in `r1`'s LSDB (2 Router + the `0.0.0.0` summary). The old Type 3 and Type 4 entries still show for a moment at Age `3600` (MaxAge) while they are flushed:

```text
       OSPF Router with ID (10.255.0.1)

                Router Link States (Area 0.0.0.1 [Stub])

Link ID         ADV Router      Age  Seq#       CkSum  Link count
10.255.0.1     10.255.0.1        15 0x80000006 0xda7c 4
10.255.0.2     10.255.0.2        16 0x80000004 0xaf46 2

                Summary Link States (Area 0.0.0.1 [Stub])

Link ID         ADV Router      Age  Seq#       CkSum  Route
0.0.0.0        10.255.0.2        16 0x80000001 0x2d25 0.0.0.0/0
10.0.2.0       10.255.0.2      3600 0x80000001 0xca71 10.0.2.0/31
10.0.3.0       10.255.0.2      3600 0x80000001 0x240d 10.0.3.0/31
10.0.4.0       10.255.0.2      3600 0x80000001 0x7da8 10.0.4.0/31
10.255.0.2     10.255.0.2      3600 0x80000001 0x6ed6 10.255.0.2/32
10.255.0.3     10.255.0.2      3600 0x80000001 0xc871 10.255.0.3/32
10.255.0.4     10.255.0.2      3600 0x80000001 0x230c 10.255.0.4/32
10.255.0.5     10.255.0.2      3600 0x80000001 0x7da6 10.255.0.5/32

                ASBR-Summary Link States (Area 0.0.0.1 [Stub])

Link ID         ADV Router      Age  Seq#       CkSum
10.255.0.3     10.255.0.2      3600 0x80000001 0xba7e

                AS External Link States

Link ID         ADV Router      Age  Seq#       CkSum  Route
198.51.100.0   10.255.0.3        31 0x80000001 0x1a9b E1 198.51.100.0/24 [0x0]
203.0.113.0    10.255.0.3        31 0x80000001 0x3323 E2 203.0.113.0/24 [0x0]
```

### What happened

Clearing the `E`-bit on both `r1` and `r2` rebuilt their adjacency in stub mode. Because `r2` had `no-summary`, it suppressed every Type 3, 4, and 5 LSA and injected only `0.0.0.0/0` (`metric 11` on `r1`), keeping `r1`'s LSDB tiny and immune to external churn. The two Type 5 LSAs that `r1` learned before the change stay in its AS-wide table until they age out, but `r2` no longer floods them and `r1` ignores them: its route table holds only the default.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-external-stub-nssa-totally-stubby-frr
```

## Security lens

- Converting branch areas to Stub or Totally Stubby limits blast radius: an external route-flooding attack in Area 0 cannot exhaust branch router memory or trigger Shortest Path First (SPF) storms on `r1`, and a compromised router inside Area 1 cannot inject Type 5 external routes into Area 0.
- Notice it: `show ip ospf database` on `r1` should show only Router LSAs and a single `0.0.0.0` summary in Area 1, and `show ip route ospf` should show no `E1`/`E2` routes.
- Stop it: combine Totally Stubby areas at single-exit edges with OSPF authentication and passive host-facing interfaces.

## Further consideration

1. Why must *every* router in a Stub area agree on the `E`-bit in Hellos, whereas only the ABR needs `no-summary` to make the area Totally Stubby?
2. If a branch area has **two** ABRs to Area 0, when does a Totally Stubby area cause suboptimal exit selection compared to a normal Stub area?

## Reference

- [RFC 2328 §3.6](https://www.rfc-editor.org/rfc/rfc2328#section-3.6): Stub areas (`E`-bit clearing and default summary injection)
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `area stub` and `area stub no-summary`
