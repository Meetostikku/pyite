# Stub and Totally Stubby areas

## Scenario

In the last lab `r3` redistributed two external routes as Type 5 Link-State Advertisements (LSAs), which flooded all the way into Area 1 alongside Type 3 and Type 4 summaries. `r1` now holds **12 LSAs** even though it has only **one** exit (`r2`) to the rest of the network. In this lab you convert Area 1 on Nokia SR Linux into a **Totally Stubby area**, shrinking `r1`'s Link-State Database (LSDB) down to 3 LSAs and a single `0.0.0.0/0` default route.

| Node | Platform | Role | Area 1 Config |
|------|----------|------|---------------|
| `r1` | SR Linux | Area 1 internal router | `area 0.0.0.1 stub` |
| `r2` | SR Linux | Area Border Router (ABR) (Area 1 ↔ Area 0) | `area 0.0.0.1 stub summaries false` |

## Concepts for this lab

In `ospf-external-stub-nssa-asbr-external` you saw Type 4 and Type 5 Link-State Advertisements (LSAs) flood into every normal area; for the full comparison of area types, read `ospf-reading-areas-external-and-stubs`. This lab adds **Stub** and **Totally Stubby** areas, the Hello Options **`E`-bit**, and ABR default-route injection.

### Stub vs Totally Stubby areas (RFC 2328 §3.6)

Think of a cul-de-sac with one exit road: you do not need a map of every city in the country — one sign saying *"All other destinations → Main Highway"* is enough. Request for Comments (RFC) 2328 §3.6 offers two levels of filtering on single-exit Open Shortest Path First (OSPF) areas:

- **Stub area:** The Area Border Router (ABR) blocks **Type 4** and **Type 5** external LSAs from entering the area and automatically injects a **`0.0.0.0/0` Type 3 Summary-LSA default**. No Autonomous System Boundary Router (ASBR) is allowed inside a Stub area, and Area `0.0.0.0` itself can never be configured as a stub.
- **Totally Stubby area** (`summaries false` on SR Linux ABR, `area <id> stub no-summary` on FRRouting (FRR) ABR): blocks **Type 3** inter-area summaries as well, leaving only intra-area Type 1/2 LSAs plus the single `0.0.0.0/0` Type 3 default.

For example, imagine an enterprise with 500 redistributed external routes and 80 inter-area prefixes feeding a single-exit branch area containing 2 routers. As a **normal** area, the branch holds `582+` LSAs and recalculates external routes on every Internet or partner flap. As a **Stub** area, it drops to `83` LSAs (Type 1/2 + 80 Type 3 + 1 default). As a **Totally Stubby** area, it shrinks to just **`3` LSAs** (2 Router-LSAs + `0.0.0.0/0`).

```mermaid
flowchart LR
  A0["Area 0<br/>(Types 3, 4, 5)"] --> ABR["r2 ABR<br/>(stub, summaries false)"]
  ABR -- "Blocks Types 3, 4, 5<br/>Injects 0.0.0.0/0 only" --> R1["r1 (Area 1)<br/>3 LSAs total"]
```

### Why the `E`-bit must match on every router, while `summaries false` is ABR-only

Every OSPF Hello packet carries an 8-bit **Options** field (RFC 2328 Appendix A.2) containing the **`E`-bit** (External Routing Capability, bit `0x02`). Normal areas advertise `E=1`; Stub areas advertise `E=0`. Under RFC 2328 §10.5, a router silently drops any Hello whose `E`-bit disagrees with its own area type before the neighbor even reaches `Init` — preventing a half-stub area where some routers accept Type 5 LSAs and others reject them.

Because both Stub and Totally Stubby areas advertise the exact same `E=0` in Hellos, internal routers (`r1`) only need `stub`. Only the ABR (`r2`) needs `summaries false` (`no-summary`) because only the ABR decides which Type 3 Summary-LSAs to originate into the area.

### Reading `show ... ospf database` after stub conversion

In `show network-instance default protocols ospf database` on `r1`, `summary-ip-network-lsa` with `Link State Id 0.0.0.0` and `Adv Rtr Id 10.255.0.2` is the ABR's automatic default route (`Age` starts near `0` right after conversion). Seeing only two `router-lsa` entries plus that single `0.0.0.0` summary — and zero `as-external-lsa` or `summary-asbr-lsa` entries — confirms Area 1 is Totally Stubby.

## Before you start

- `ospf-external-stub-nssa-asbr-external`: Type 4 ASBR-Summary and Type 5 AS-External LSAs.

## Stub and Totally Stubby areas

Count the entries in `r1`'s LSDB right now: **12 LSAs** (2 Type 1, 1 Type 4, 7 Type 3, 2 Type 5), even though `r1` has only **one** exit (`r2`). In a real company with thousands of external routes, flooding all of them into single-homed branch areas wastes memory and Central Processing Unit (CPU) cycles for zero benefit.

```show
title: "Converting Area 1 into a Totally Stubby area (E-bit = 0)"
text: "After Task 1, r1–r2 Hellos clear the E-bit (External Routing: Not capable), and r2 replaces all Type 3, 4, and 5 LSAs in Area 1 with one Type 3 0.0.0.0/0 default LSA."
live: {link: "r1:e1-2", filter: "proto 89", match: "Hello", label: "Stub Hello (E=0)", color: "#1c7ed6"}
simulate:
  - {from: r1, to: r2, label: "Hello (Options E=0, Stub)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "Hello (Options E=0, Stub)", at: 0.7, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "Type 3 Default 0.0.0.0/0 only", at: 1.6, color: "#2b8a3e"}
```

**Predict.** Once Area 1 becomes Totally Stubby, how many total LSAs will remain in `r1`'s LSDB, and what happens to the `r1–r2` adjacency if you configure `stub` on `r1` before `r2`?

**Task 1.** Convert Area `0.0.0.1` into a **Totally Stubby area** by setting `stub` on `r1` and `stub summaries false` on ABR `r2`:

```on:r1
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.1 stub
commit now
```

```on:r2
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.1 stub summaries false
commit now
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

Inspect `r1`'s shrunken LSDB and route table, and open **Capture** on `r1:e1-2` (**OSPF** preset) to confirm `External Routing: Not capable (0)` in the Hello Options:

```on:r1
show network-instance default protocols ospf database
show network-instance default route-table ipv4-unicast summary
```

`r1`'s LSDB dropped from **12 LSAs down to 3**:

```text
|    Type      Area Id   Link State Id   Adv Rtr Id    Sequence    Age   Cksum  |
+===============================================================================+
| router-lsa   0.0.0.1   10.255.0.1      10.255.0.1   0x8000000f   12    0x3513 |
| router-lsa   0.0.0.1   10.255.0.2      10.255.0.2   0x80000007   13    0xa949 |
| summary-     0.0.0.1   0.0.0.0         10.255.0.2   0x80000003   7     0x2927 |
| ip-network-lsa                                                                |
```

### What happened

Clearing the `E`-bit on both `r1` and `r2` rebuilt their adjacency in stub mode. Because `r2` had `summaries false`, it suppressed every Type 3, 4, and 5 LSA and injected only `0.0.0.0/0` (`metric 11` on `r1`), keeping `r1`'s LSDB tiny and immune to external churn.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-external-stub-nssa-totally-stubby
```

## Security lens

- Converting branch areas to Stub or Totally Stubby limits blast radius: an external route-flooding attack in Area 0 cannot exhaust branch router memory or trigger Shortest Path First (SPF) storms on `r1`, and a compromised router inside Area 1 cannot inject Type 5 external routes into Area 0.
- Notice it: `show network-instance default protocols ospf database` on `r1` should show zero Type 4/5 LSAs and only a single `0.0.0.0` summary.
- Stop it: combine Totally Stubby areas at single-exit edges with OSPF authentication and passive host-facing interfaces.

## Further consideration

1. Why must *every* router in a Stub area agree on the `E`-bit in Hellos, whereas only the ABR needs `summaries false` (`no-summary`) to make the area Totally Stubby?
2. If a branch area has **two** ABRs to Area 0, when does a Totally Stubby area cause suboptimal exit selection compared to a normal Stub area?

## Reference

- [RFC 2328 §3.6](https://www.rfc-editor.org/rfc/rfc2328#section-3.6): Stub areas (`E`-bit clearing and default summary injection)
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `area stub` and `summaries false`
