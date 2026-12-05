# Not-So-Stubby Area (NSSA) and Type 7 translation (RFC 3101)

## Scenario

Area 1 is now a Totally Stubby area, shielding `r1` from external routes. On the east side, Area 2 (`r4–r5`, FRRouting (FRR)) wants to block Area 0's Type 5 external routes **while still letting `r5` redistribute `h2`'s external subnet (`192.168.2.0/24`) into Open Shortest Path First (OSPF)**. In this lab you convert Area 2 into a **Not-So-Stubby Area (NSSA)**, trace Type 7-to-Type 5 translation at `r4`, and ping all the way from `h1` to `h2`.

| Node | Platform | Role | Loopback (Router ID) | Interfaces |
|------|----------|------|----------------------|------------|
| `h1` | Host | Area 1 client | — | `eth1` `192.168.1.10/24` (gw `192.168.1.1`) |
| `r4` | FRR | Area Border Router (ABR) (Area 0 ↔ Area 2 NSSA) | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → r3, `eth2` `10.0.4.0/31` → r5 |
| `r5` | FRR | Area 2 NSSA Autonomous System Boundary Router (ASBR) | `10.255.0.5/32` | `eth1` `10.0.4.1/31` → r4, `eth2` `192.168.2.1/24` → h2 |
| `h2` | Host | External server | — | `eth1` `192.168.2.10/24` (gw `192.168.2.1`) |

## Concepts for this lab

In `ospf-external-stub-nssa-totally-stubby-frr` you blocked external routes with a Totally Stubby area, which forbids local Autonomous System Boundary Routers (ASBRs) completely; for the full comparison of all four area types, read `ospf-reading-areas-external-and-stubs`. This lab adds **Not-So-Stubby Areas (NSSAs)**, **Type 7 Link-State Advertisements (LSAs)**, **Type 7-to-Type 5 translation**, and **non-zero Forwarding Addresses (FAs)**.

### How NSSA and Type 7 translation work (RFC 3101)

Sometimes a branch area needs Stub-like protection from Area 0's hundreds of Type 5 external routes **while still redistributing one local partner or static subnet into OSPF**. Because a regular Stub area forbids Type 5 LSAs completely, **Request for Comments (RFC) 3101** (obsoleting RFC 1587) introduces a fourth area type built on four rules:

1. **Hello Options (`N=1, E=0`):** Every router in an NSSA sets the **`N`-bit (`0x08`)** and clears the **`E`-bit (`0x02`)** in its Hello Options byte (both ends must match, or Hellos drop before `Init`). Clearing `E` blocks Area 0's Type 4 and Type 5 LSAs from entering the area.
2. **Type 7 origination (RFC 3101 §2.3):** Inside the NSSA, ASBR `r5` advertises its redistributed prefix as an area-scoped **Type 7 NSSA-External LSA** (same body layout as Type 5, never flooded out of the area). In a Type 7 LSA header, bit `0x08` is overloaded as the **`P`-bit (Propagate = 1)** telling the Area Border Router (ABR) to translate it into Area 0, and `r5` fills in a **non-zero Forwarding Address (FA)** chosen from its active Area 2 OSPF interfaces (typically its loopback `10.255.0.5` or transit interface `10.0.4.1`).
3. **Type 7 → Type 5 translation (RFC 3101 §3.1–§3.2):** Among all ABRs attached to the NSSA, only the elected **Translator** (highest Router ID; `r4` here) converts each `P=1` Type 7 LSA into a normal **Type 5 AS-External LSA** flooded across Area 0 (`Advertising Router = 10.255.0.4`), **copying the non-zero FA verbatim**.
4. **Explicit default route:** Unlike Stub areas, an NSSA ABR injects a default route only when explicitly configured (`default-information-originate` on FRR), with **`P=0`** on its Type 7 default so it is never translated back into Area 0.

```figure
type: header
title: OSPFv2 Options byte (RFC 2328 A.2, with RFC 3101 §2.5 and later extensions), as in an NSSA Hello
width: 8
fields:
  - {name: DN, bits: 1, about: "Down bit, loop prevention for VPN routes (RFC 4576)"}
  - {name: O, bits: 1, about: "Opaque LSAs supported (RFC 5250)"}
  - {name: DC, bits: 1, about: "Demand circuits supported"}
  - {name: L, bits: 1, about: "Link-local signalling data follows (RFC 5613)"}
  - {name: N/P, short: N, bits: 1, value: 1, highlight: true, about: "N in a Hello: router handles Type 7 (NSSA); P in a Type 7 LSA header: translate to Type 5"}
  - {name: MC, bits: 1, about: "Multicast extensions supported"}
  - {name: E, bits: 1, value: 0, highlight: true, about: "External routing capable; 0 in a stub or NSSA"}
  - {name: MT, bits: 1, about: "Multi-topology routing supported (RFC 4915)"}
```

### Why Type 7 translation needs a non-zero Forwarding Address

Suppose an NSSA has **two** ABRs (`ABR-1` and `ABR-2`) and only `ABR-1` (higher Router ID) translates Type 7 into Type 5. Because `ABR-1` sets `Advertising Router = ABR-1` on the translated Type 5 LSA, a `0.0.0.0` Forwarding Address would force every Area 0 router to detour through `ABR-1` even when `ABR-2` is much closer to the NSSA ASBR! Carrying the ASBR's own OSPF address in the FA lets every Area 0 router resolve the shortest path directly to the ASBR.

Watch out for the classic FA trap: RFC 2328 §16.4 requires every non-zero FA to be reachable via an **OSPF intra-area or inter-area** route. If an ABR filters `r5`'s loopback and transit subnet out of Area 0, upstream routers still hold the translated Type 5 LSA in their Link-State Database (LSDB) yet silently refuse to install the route!

### Reading `nssa-external` vs `external` LSA output

In `show ip ospf database nssa-external` on `r5`, `Options: 0xa : *|-|-|-|N/P|-|E|-` shows the Propagate bit (`N/P`), `Advertising Router: 10.255.0.5` is the NSSA ASBR, and `NSSA: Forward Address` is the non-zero FA. In `show ip ospf database external 192.168.2.0` on `r3`, notice `Advertising Router` changed to Translator `10.255.0.4` while `Forward Address` stayed `10.255.0.5` (or `10.0.4.1`) verbatim.

## Before you start

- `ospf-external-stub-nssa-totally-stubby-frr`: Stub areas and Hello Options `E`-bit clearing.

## Not-So-Stubby Area (NSSA) and Type 7 translation

```mermaid
flowchart LR
  R5["r5 (NSSA ASBR)"] -- "Type 7 (P=1, non-zero FA)" --> R4["r4 (NSSA ABR Translator)"]
  R4 -- "Translated Type 5<br/>(Adv=r4, same FA)" --> R3["r3 (Area 0)"]
```

```show
title: "Type 7 origination in Area 2 NSSA and Type 7 → Type 5 translation at r4"
text: "Simulate shows r5 originating a Type 7 LSA (P=1, non-zero FA) for 192.168.2.0/24 and r4 translating it into a Type 5 LSA in Area 0. Live mode captures LS Updates on r4:eth2 during Task 1."
live: {link: "r4:eth2", filter: "proto 89", match: "LS Update", label: "Type 7 LSU", color: "#2b8a3e"}
simulate:
  - {from: r5, to: r4, label: "Type 7 (192.168.2.0/24, P=1, FA≠0)", at: 0, color: "#2b8a3e"}
  - {from: r4, to: r5, label: "Default 0.0.0.0/0 (P=0)", at: 0.9, color: "#1c7ed6"}
  - {from: r4, to: r3, label: "Translated Type 5 (Adv=r4, FA≠0)", at: 1.8, color: "#e8590c"}
  - {from: r3, to: r2, label: "Type 5 flood (192.168.2.0/24)", at: 2.6, color: "#e8590c"}
  - {path: [h1, r1, r2, r3, r4, r5, h2], label: "ICMP echo h1 → h2", at: 3.6, color: "#e8590c"}
```

**Predict.** When `r4` translates `r5`'s Type 7 LSA for `192.168.2.0/24` into a Type 5 LSA in Area 0, whose Router ID appears as `Advertising Router` on `r3`, and what happens to the `Forward Address`?

**Task 1.** Convert Area `0.0.0.2` to an **NSSA** on `r4` (with `default-information-originate`) and `r5`, and redistribute `h2`'s connected subnet `192.168.2.0/24` on `r5` as External Type 1 (E1) metric `20`:

```on:r4
configure terminal
router ospf
 area 0.0.0.2 nssa default-information-originate
exit
end
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     area 2 nssa default-information-originate
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: |
    /configure router "Base" ospf 0 area 0.0.0.2 nssa originate-default-route type-nssa
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r5
configure terminal
ip prefix-list EXT_H2 seq 10 permit 192.168.2.0/24
!
route-map REDIST_H2 permit 10
 match ip address prefix-list EXT_H2
 set metric-type type-1
 set metric 20
exit
router ospf
 area 0.0.0.2 nssa
 redistribute connected route-map REDIST_H2
exit
end
```

Compare `r5`'s Type 7 LSA with `r3`'s translated Type 5 LSA, and test end-to-end reachability from `h1` to `h2`:

```on:r5
show ip ospf database nssa-external
show ip ospf route
```

```on:r3
show ip ospf database external 192.168.2.0
```

```bash on:h1
ping -c 3 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
```

Notice the `N/P`-bit on `r5` and the preserved non-zero `Forward Address` (either `10.255.0.5` or `10.0.4.1`) on `r3`:

On `r5` (`show ip ospf database nssa-external`, the Type 7 LSA for `h2`'s subnet):

```text
  Options: 0xa  : *|-|-|-|N/P|-|E|-
  LS Type: NSSA-LSA
  Link State ID: 192.168.2.0 (External Network Number for NSSA)
  Advertising Router: 10.255.0.5

  Network Mask: /24
        Metric Type: 1
        Metric: 20
        NSSA: Forward Address: 10.255.0.5
```

On `r3` (`show ip ospf database external 192.168.2.0`, the translated Type 5 LSA):

```text
  Options: 0x2  : *|-|-|-|-|-|E|-
  LS Type: AS-external-LSA
  Link State ID: 192.168.2.0 (External Network Number)
  Advertising Router: 10.255.0.4

  Network Mask: /24
        Metric Type: 1
        Metric: 20
        Forward Address: 10.255.0.5
```

Open **Capture** on `r4:eth2` (**OSPF** preset) to confirm `Options: 0x08 (N)` in Area 2 Hellos, and run **Ping h1 → h2** and **Traceroute h1 → h2** in **Tests**.

### What happened

`r5` originated `192.168.2.0/24` as a Type 7 LSA (`P=1`, non-zero Forwarding Address) inside Area 2. ABR `r4` translated it into a Type 5 LSA (`Advertising Router: 10.255.0.4`) keeping that exact Forwarding Address, and flooded it across Area 0.

`r2` installed `192.168.2.0/24` by recursively resolving `r5`'s Forwarding Address through Area 0's Type 3 summaries. Traffic from `h1` rode `r1`'s `0.0.0.0/0` Totally Stubby default to `r2`, crossed Area 0 and Area 2 NSSA to `h2`, and `h2`'s replies came back on `r5`'s specific `O IA` route for `192.168.1.0/24` (metric 50). The NSSA default is only a fallback: the longest match wins.

<details class="deeper"><summary>Going deeper: FRR live NSSA conversion and default-route behavior</summary>

- **Live conversion to NSSA on FRR 10.4:** Converting Area 2 live from normal → NSSA on `r5` can leave previously received Type 5 LSAs visible in `AS External Link States` until they age out, even though `show ip ospf route` immediately drops every Type 5 route because `r4` flushes the Type 4 ASBR-Summary LSA.
- **FRR NSSA `default-information-originate`:** On FRR 10.4, `area 0.0.0.2 nssa default-information-originate` injects both a Type 3 `0.0.0.0/0` and a Type 7 `0.0.0.0/0` (`P=0`), and `r5` prefers the Type 3 `O IA` default per RFC 3101 §2.5.

</details>

> **Think about it:** If `r4` suppressed `r5`'s loopback and `10.0.4.0/31` from Area 0 with `not-advertise`, `r3` and `r2` would still receive the translated Type 5 LSA for `192.168.2.0/24` — yet why would both routers immediately **drop** `192.168.2.0/24` from their routing tables?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-external-stub-nssa-nssa
```

## Security lens

- Because an NSSA ABR automatically translates any `P=1` Type 7 LSA into a domain-wide Type 5 LSA, a compromised router inside an NSSA can still inject external routes into Area 0 unless the ABR filters them at translation time.
- Notice it: `show ip ospf database nssa-external` on `r4` and `show ip ospf database external` on `r3` show which Type 7 prefixes are being translated into Area 0.
- Stop it: use `area 0.0.0.2 nssa range ... not-advertise` or `nssa-only` / route filtering on the NSSA ABR to restrict which external prefixes may cross into Area 0, and authenticate Area 2 links.

## Further consideration

1. Why does RFC 2328 §16.4 require a non-zero Forwarding Address to be reachable via an **OSPF intra-area or inter-area** route (a static or Border Gateway Protocol (BGP) route is not enough!), and how does `translate type7 suppress-fa` change forwarding when transit links are hidden?
2. With two NSSA ABRs, only the highest Router ID translates Type 7 → Type 5 (RFC 3101 §3.1). What happens if that ABR fails, and why does RFC 3101 define a 40-second `NSSATranslatorStabilityInterval`?

## Reference

- [RFC 3101 §2–§3](https://www.rfc-editor.org/rfc/rfc3101#section-2): OSPF NSSA Option — Type 7 LSAs, `N/P`-bit, translator election (§3.1), and Type 7 → Type 5 translation (§3.2)
- [RFC 2328 §16.4](https://www.rfc-editor.org/rfc/rfc2328#section-16.4): Recursive Forwarding Address lookup
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `area nssa` and `show ip ospf database nssa-external`
