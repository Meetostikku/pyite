# ASBR redistribution, Type 4/5 LSAs, and E1 vs E2 metrics

## Scenario

Five routers span three normal Open Shortest Path First (OSPF) areas: Area 1 (`r1–r2`, Nokia SR Linux), Area 0 (`r2–r3–r4`, backbone), and Area 2 (`r4–r5`, FRRouting (FRR)), with all adjacencies `Full`. In Area 0, `r3` holds two static external routes (`203.0.113.0/24` and `198.51.100.0/24`) not yet redistributed into OSPF. In this lab you redistribute them on `r3`, inspect Type 4 and Type 5 Link-State Advertisements (LSAs), and compare External Type 1 (E1) and External Type 2 (E2) metric calculations.

| Node | Platform | Role | Loopback (Router ID) | Area(s) |
|------|----------|------|----------------------|---------|
| `r1` | SR Linux | Area 1 internal | `10.255.0.1/32` | Area 1 |
| `r2` | SR Linux | Area Border Router (ABR) | `10.255.0.2/32` | Area 1 ↔ Area 0 |
| `r3` | FRR | Area 0 ASBR (Autonomous System Boundary Router) | `10.255.0.3/32` | Area 0 (`203.0.113.0/24`, `198.51.100.0/24`) |
| `r4` | FRR | ABR | `10.255.0.4/32` | Area 0 ↔ Area 2 |
| `r5` | FRR | Area 2 internal | `10.255.0.5/32` | Area 2 |

## Concepts for this lab

For the full background on external routes, Type 4/5/7 Link-State Advertisements (LSAs), and Stub/Not-So-Stubby Area (NSSA) areas, read `ospf-reading-areas-external-and-stubs`. Everything you need for this lab is taught here.

### ASBRs, Type 5 AS-External and Type 4 ASBR-Summary LSAs

Networks constantly import routes learned *outside* OSPF — static routes, Border Gateway Protocol (BGP) prefixes, or partner subnets. Any router that redistributes external routes into OSPF becomes an **Autonomous System Boundary Router (ASBR)** and sets the **`E`-bit** (`0x2`) in its Type 1 Router-LSA.

Unlike Type 3 Summary-LSAs, **Type 5 AS-External LSAs** (Request for Comments (RFC) 2328 §12.4.4) have **AS-wide flooding scope**: they flood **unchanged** across every normal area, keeping `Advertising Router = 10.255.0.3` (`r3`). That creates one immediate puzzle for `r1` (Area 1) and `r5` (Area 2): they hear *"10.255.0.3 knows `203.0.113.0/24`"*, yet `r3`'s Type 1 Router-LSA never left Area 0!

To solve that, every Area Border Router (ABR) (`r2` and `r4`) originates a **Type 4 ASBR-Summary LSA** (RFC 2328 §12.4.3) into its non-backbone area — a signpost saying *"I can reach ASBR `10.255.0.3` at cost `10`."* When `r5` resolves a Type 5 LSA, it adds its own intra-area cost to ABR `r4` (`10`) plus `r4`'s Type 4 metric to `r3` (`10`) to find the total internal cost (`20`) to reach the ASBR.

```mermaid
flowchart LR
  R3["r3 (ASBR, Area 0)"] -- "Type 5 (unchanged, Adv=r3)" --> R4["r4 (ABR)"]
  R4 -- "Type 5 (Adv=r3) + Type 4 (r3, cost 10)" --> R5["r5 (Area 2)"]
```

```figure
type: header
title: Type 5 AS-External LSA body (RFC 2328 Appendix A.4.5), after the 20-byte LSA header
fields:
  - {name: Network Mask, bits: 32, about: "Mask of the external destination"}
  - {name: E, bits: 1, highlight: true, about: "External metric type: 1 means E2 (cost outside OSPF only), 0 means E1"}
  - {name: TOS, bits: 7, value: 0, about: "Type of Service the following metric applies to; 0 in practice"}
  - {name: Metric, bits: 24, about: "Cost of the route as seen from the ASBR"}
  - {name: Forwarding Address, short: Forward Addr, bits: 32, highlight: true, about: "Where to send traffic; 0.0.0.0 means via the ASBR itself"}
  - {name: External Route Tag, short: Route Tag, bits: 32, about: "Free tag for policy; OSPF ignores it"}
```

### E1 vs E2 metrics, Forwarding Address, and Route Tags (RFC 2328 §16.4)

Every Type 5 LSA carries four key fields that control external route selection:

- **External Type 2 (`E2`, `E-bit = 1`, default):** compares **only the external metric** (ignoring internal OSPF cost unless two E2 routes tie on external metric). Good when external distance dominates or there is a single exit.
- **External Type 1 (`E1`, `E-bit = 0`):** adds **internal OSPF cost + external metric** (`total = cost_to_ASBR + ext_metric`), and **E1 always beats E2** regardless of numeric cost (full OSPF route preference order: `O > O IA > E1 > E2`).
- **Forwarding Address (FA):** when `0.0.0.0`, packets head for the ASBR (`Advertising Router`). When non-zero (seen in lab 3), routers look up the FA recursively via an OSPF intra-area or inter-area route and forward straight there — silently dropping the external route if FA is unreachable via OSPF.
- **External Route Tag:** a 32-bit opaque label carried unchanged in the Type 5 LSA so other ASBRs can recognize and filter redistributed prefixes (for example, preventing BGP-to-OSPF-to-BGP routing loops).

For example, suppose `ASBR-A` is at internal cost `10` and advertises a prefix with external metric `50`, while `ASBR-B` is at internal cost `40` and advertises the same prefix with external metric `49`. Under **E2**, `ASBR-B` wins (`49 < 50`) even though it is four times farther away internally! Under **E1**, `ASBR-A` totals `10 + 50 = 60` while `ASBR-B` totals `40 + 49 = 89`, so routers pick the closer exit `ASBR-A`.

A non-zero Forwarding Address also eliminates extra hops on shared Ethernet segments: if `ASBR-A` learns an external route from a next-hop router sitting on the same OSPF-enabled broadcast Local Area Network (LAN), `ASBR-A` sets `FA` to that next-hop router's Internet Protocol (IP) address so other OSPF routers on the LAN forward straight to it without hair-pinning through `ASBR-A` (RFC 2328 §12.4.4).

### Reading `show ip ospf route` for external routes

In FRR's `show ip ospf route`, the `OSPF router routing table` section lists `R 10.255.0.3 IA [20] ... ASBR` (inter-area internal cost `20` to reach ASBR `r3` via the Type 4 LSA). Under `OSPF external routing table`, `N E1` shows a single combined total `[70]` (`20 + 50`), while `N E2` shows `[internal/external]` = `[20/50]` so you can inspect both the tie-breaking internal cost and the external metric, alongside `tag: 0`. On SR Linux, `show network-instance default route-table ipv4-unicast prefix <prefix>` displays `Pref 150` (`external-preference`) and the winning metric.

## Before you start

- `ospf-multi-area-virtual-links`: ABRs, multi-area Link-State Databases (LSDBs), and Type 3 Summary-LSAs on SR Linux and FRR.

## ASBR redistribution, Type 4/5 LSAs, and E1 vs E2 metrics

Here is a real Type 4 and Type 5 pair from `r5`'s database once `r3` redistributes its static routes:

```text
# Type 4 ASBR-Summary (originated by ABR r4 into Area 2):
  Link State ID: 10.255.0.3 | Advertising Router: 10.255.0.4 | Metric: 10

# Type 5 AS-External (originated by ASBR r3, flooded unchanged):
  Link State ID: 198.51.100.0 | Advertising Router: 10.255.0.3 | Metric Type: 1 | Metric: 50 | FA: 0.0.0.0
```

```show
title: "AS-wide Type 5 flooding and per-area Type 4 ASBR-Summary origination"
text: "Simulate shows r3 originating Type 5 LSAs unchanged across Area 0, 1, and 2 while ABRs r2 and r4 originate Type 4 ASBR-Summary LSAs. Live mode captures LS Updates on r2:e1-2 during Task 1."
live: {link: "r2:e1-2", filter: "proto 89", match: "LS Update", label: "Type 5 LSU", color: "#2b8a3e"}
simulate:
  - {from: r3, to: r2, label: "Type 5 (E1/E2, Adv=r3, FA=0.0.0.0)", at: 0, color: "#2b8a3e"}
  - {from: r3, to: r4, label: "Type 5 (E1/E2, Adv=r3, FA=0.0.0.0)", at: 0.05, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "Type 5 (unchanged) + Type 4 (r3)", at: 1.1, color: "#e8590c"}
  - {from: r4, to: r5, label: "Type 5 (unchanged) + Type 4 (r3)", at: 1.15, color: "#e8590c"}
```

**Predict.** `r1` and `r5` are each at internal OSPF cost `20` from `r3`. When `r3` redistributes `203.0.113.0/24` as **E2 metric 50** and `198.51.100.0/24` as **E1 metric 50**, what total metrics will `r1` and `r5` compute for each prefix?

**Task 1.** On `r3`, redistribute `203.0.113.0/24` as **E2** (`metric 50`) and `198.51.100.0/24` as **E1** (`metric 50`) using a route-map:

```on:r3
configure terminal
ip prefix-list EXT_E2 seq 10 permit 203.0.113.0/24
ip prefix-list EXT_E1 seq 10 permit 198.51.100.0/24
!
route-map REDIST_STATIC permit 10
 match ip address prefix-list EXT_E2
 set metric-type type-2
 set metric 50
exit
route-map REDIST_STATIC permit 20
 match ip address prefix-list EXT_E1
 set metric-type type-1
 set metric 50
exit
router ospf
 redistribute static route-map REDIST_STATIC
exit
end
```

Inspect the Type 4 and Type 5 LSAs and computed metrics on `r1` (SR Linux) and `r5` (FRR):

```on:r1
show network-instance default protocols ospf database
show network-instance default route-table ipv4-unicast prefix 203.0.113.0/24
show network-instance default route-table ipv4-unicast prefix 198.51.100.0/24
```

```on:r5
show ip ospf database asbr-summary
show ip ospf database external
show ip ospf route
```

```vendors
ios-xe:
  cmd: show ip ospf database external
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
sros:
  cmd: show router ospf database type external
  doc: https://infocenter.nokia.com/public/7750SR160R4A/topic/com.sr.unicast/html/ospf_show_cli.html
```

Look at `r5`'s OSPF routing table — FRR even displays `[internal/external]` = `[20/50]` for E2 versus `[70]` for E1:

```text
============ OSPF router routing table =============
R    10.255.0.3         IA [20] area: 0.0.0.2, ASBR
                           via 10.0.4.0, eth1

============ OSPF external routing table ===========
N E1 198.51.100.0/24       [70] tag: 0
                           via 10.0.4.0, eth1
N E2 203.0.113.0/24        [20/50] tag: 0
                           via 10.0.4.0, eth1
```

### What happened

`r3` flooded both Type 5 LSAs (`FA: 0.0.0.0`) unchanged across all three areas while ABRs `r2` and `r4` originated Type 4 ASBR-Summary LSAs pointing to `10.255.0.3`. `r1` and `r5` resolved `10.255.0.3` at internal cost `20`, yielding total metric **`70`** (`50 + 20`) for E1 `198.51.100.0/24` and **`50`** for E2 `203.0.113.0/24` (with `r2`, one hop closer, computing `60` for E1 and `50` for E2).

<details class="deeper"><summary>Going deeper: SR Linux vs FRR external route preference</summary>

SR Linux 25.10 installs OSPF Type 5/7 external routes at `external-preference` **`150`** (versus `10` for internal OSPF). FRR 10.4 assigns administrative distance **`110`** to all OSPF routes and orders them internally (`O > O IA > O E1 > O N1 > O E2 > O N2`).

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-external-stub-nssa-asbr-external
```

## Security lens

- Unfiltered redistribution (`redistribute bgp` or `redistribute static` without a route-map) can inject thousands of external routes as Type 5 LSAs across the entire OSPF domain, exhausting router memory and causing global flapping.
- Because Type 5 LSAs flood unchanged across every normal area, a rogue ASBR in one corner can inject more-specific prefixes to hijack traffic domain-wide.
- Notice it: `show ip ospf database external` (FRR) or `show network-instance default protocols ospf database` (SR Linux) shows every external prefix and its `Advertising Router`.
- Stop it: always attach a strict prefix-list/route-map to `redistribute`, set `max-lsa` overflow limits, and shield edge areas with Stub or Not-So-Stubby Area (NSSA) types (the next two labs).

## Further consideration

1. Even if an E1 route has total metric `500` and an E2 route has metric `10`, RFC 2328 §16.4 picks E1 unconditionally. What routing inconsistency would arise if routers compared E1 and E2 metrics directly?
2. Why do many modern service-provider networks avoid OSPF redistribution altogether, keeping OSPF strictly for router loopbacks and carrying every external prefix in BGP?

## Reference

- [RFC 2328 §12.4.3–§12.4.4](https://www.rfc-editor.org/rfc/rfc2328#section-12.4.4): Type 4 ASBR-Summary LSAs, Type 5 AS-External LSAs, and Forwarding Address
- [RFC 2328 §16.4](https://www.rfc-editor.org/rfc/rfc2328#section-16.4): External route calculation and E1 vs E2 precedence
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `external-preference` and OSPF database inspection
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `redistribute` and `route-map`
