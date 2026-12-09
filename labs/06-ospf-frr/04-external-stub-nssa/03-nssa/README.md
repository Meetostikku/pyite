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
3. **Type 7 → Type 5 translation (RFC 3101 §3.1–§3.2):** Among all ABRs attached to the NSSA, only the elected **Translator** (highest Router ID unless one is configured to always translate; `r4` here, the only ABR) converts each `P=1` Type 7 LSA into a normal **Type 5 AS-External LSA** flooded across Area 0 (`Advertising Router = 10.255.0.4`), **copying the non-zero FA verbatim**.
4. **Default route:** RFC 3101 §2.4 says an NSSA ABR must send a default into the NSSA; while summaries are imported it is a Type 7 with **`P=0`**, so it is never translated back into Area 0 (§2.7). Many implementations, FRR among them, send that Type 7 only when configured (`default-information-originate`). FRR 10.4 also sends a Type 3 `0.0.0.0/0` into every NSSA, configured or not (see the fold after the walk-through).

Step through which LSAs cross the `r4`–`r5` border once Area 2 is an NSSA:

```show
title: What an NSSA lets in, and what it keeps inside
text: Area 2 (r4 eth2 – r5 eth1) as an NSSA. r3 in Area 0 is an ASBR with Type 5 routes of its own.
simplifies: Hellos are compressed into one step; the translation into Area 0 is left for the Task.
simulate:
  - caption: r4 and r5 both send Hellos with N=1 and E=0. The bits match, so they stay neighbors. A router left as normal or plain stub would drop these Hellos.
    send:
      - {from: r4, to: r5, label: "Hello · N=1 E=0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Area: 0.0.0.2, Options N-bit: 1 (NSSA), Options E-bit: 0}, tag: [Options N-bit, Options E-bit], color: "#1c7ed6"}
      - {from: r5, to: r4, label: "Hello · N=1 E=0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.5, Area: 0.0.0.2, Options N-bit: 1 (NSSA), Options E-bit: 0}, tag: [Options N-bit, Options E-bit], color: "#1c7ed6", at: 0.4}
    ports: {r4:eth2: {text: NSSA, tone: info}, r5:eth1: {text: NSSA, tone: info}}
  - caption: r3's Type 5 externals reach r4 across Area 0, and r4 does not flood them into Area 2, just as in a stub area. No Type 4 is needed there either.
    send: [{path: [r3, r4], label: "Type 5 · Adv r3", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSA: AS-External, Adv Router: 10.255.0.3, Scope: AS (not into NSSA)}, tag: [LSA, Scope], color: "#1c7ed6"}]
    ports: {r4:eth2: {text: no type 5, tone: warn}}
  - caption: r5 may still redistribute. Its route goes out as a Type 7 NSSA-External LSA with the P-bit set (please translate) and a non-zero Forwarding Address. Type 7 is area-scoped and never leaves Area 2 as it is.
    send: [{from: r5, to: r4, label: "Type 7 · P=1 · FA≠0", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.5, Area: 0.0.0.2, LSA: NSSA-External 192.168.2.0, Adv Router: 10.255.0.5, P-bit: 1 (translate), Fwd Address: 10.255.0.5}, tag: [P-bit, Fwd Address], color: "#2b8a3e"}]
  - caption: Because r4 is configured to, it sends a default into the NSSA. Its Type 7 default has P=0, so it is never translated back into Area 0.
    send: [{from: r4, to: r5, label: "default · P=0", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, Area: 0.0.0.2, LSA: NSSA-External 0.0.0.0, Mask: 0.0.0.0, P-bit: 0 (do not translate)}, tag: [LSA, P-bit], color: "#2b8a3e"}]
```

```figure
type: header
title: OSPFv2 Options byte, as in an NSSA Hello
note: "Layout from RFC 2328 A.2, with RFC 3101 §2.5 and later extensions."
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

Step through that two-ABR example with and without a Forwarding Address:

```show
title: The Forwarding Address lets Area 0 skip the translator
text: abr1 (higher Router ID) translates; abr2 is much closer to the NSSA ASBR. core sits in Area 0.
simplifies: The example from the text, not this lab's topology; the costs are illustrative.
stage:
  nodes:
    core: {at: [40, 130], label: Area 0 router}
    abr1: {at: [300, 30], label: "ABR-1 · translator"}
    abr2: {at: [300, 230], label: ABR-2}
    asbr: {at: [560, 130], label: "NSSA ASBR · 10.255.0.5"}
  links: [{core-abr1: "10"}, {core-abr2: "10"}, {abr1-asbr: "50"}, {abr2-asbr: "10"}]
simulate:
  - caption: abr1 has the higher Router ID, so it translates the Type 7 into a Type 5 with Advertising Router abr1 and floods it into Area 0.
    send: [{from: abr1, to: core, label: "Type 5 · Adv ABR-1", pdu: {proto: OSPF LS Update, LSA: AS-External (translated), Adv Router: ABR-1, Fwd Address: 10.255.0.5}, tag: [Adv Router, Fwd Address], color: "#1c7ed6"}]
  - caption: With Forwarding Address 0.0.0.0, core would send the traffic via the advertising router, abr1, and abr1 would take its cost-50 link. Total 60.
    send: [{path: [core, abr1, asbr], label: "FA 0 · cost 60", color: "#c92a2a"}]
  - caption: The translated Type 5 keeps the ASBR's own Forwarding Address, 10.255.0.5. core looks that address up through OSPF and finds the best path via abr2, cost 20.
    send: [{path: [core, abr2, asbr], label: "FA .5 · cost 20", color: "#e8590c"}]
    ports: {core:abr2: {text: best · 20, tone: ok}}
```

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

Step through the LSAs behind that ping, from `r5` to `r2`:

```show
title: "Type 7 origination in Area 2 NSSA and Type 7 → Type 5 translation at r4"
text: "Live mode captures LS Updates on r4:eth2 during Task 1. Simulate steps through r5's Type 7, r4's default and translation, and the ping that uses them."
live: {link: "r4:eth2", filter: "proto 89", match: "LS Update", label: "Type 7 LSU", color: "#2b8a3e"}
simulate:
  - caption: "r5 redistributes h2's subnet 192.168.2.0/24. Type 5 LSAs aren't allowed in an NSSA, so r5 originates a Type 7 NSSA-External LSA (E1, metric 20) with the P-bit set, 'please translate', and a non-zero Forwarding Address, 10.255.0.5. It floods only within Area 2."
    send:
      - {from: r5, to: r4, label: "Type 7 (192.168.2.0/24, P=1, FA≠0)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.5, Area: 0.0.0.2, LSA: NSSA-External 192.168.2.0, Adv Router: 10.255.0.5, P-bit: 1 (translate), Fwd Address: 10.255.0.5}, tag: [P-bit, Fwd Address]}
  - caption: "r4 was configured with default-information-originate, so it sends a Type 7 default route, 0.0.0.0/0, into Area 2 with P=0 so it never leaves the area. It gives r5 a way out for anything it has no more specific route for."
    send:
      - {from: r4, to: r5, label: "Default 0.0.0.0/0 (P=0)", color: "#1c7ed6", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, Area: 0.0.0.2, LSA: NSSA-External 0.0.0.0, Mask: 0.0.0.0, P-bit: 0 (do not translate)}, tag: [LSA, P-bit]}
  - caption: "r4, the NSSA ABR, translates the Type 7 into a Type 5 for Area 0. The Advertising Router becomes r4 (10.255.0.4), but the Forwarding Address stays 10.255.0.5. r3 floods it on to r2 unchanged."
    send:
      - {from: r4, to: r3, label: "Translated Type 5 (Adv=r4, FA≠0)", color: "#e8590c", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, Area: 0.0.0.0, LSA: AS-External 192.168.2.0, Adv Router: 10.255.0.4, Fwd Address: 10.255.0.5}, new: [Adv Router], tag: [Adv Router, Fwd Address]}
      - {from: r3, to: r2, label: "Type 5 flood (192.168.2.0/24)", color: "#e8590c", at: 0.9, pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSA: AS-External 192.168.2.0, Adv Router: 10.255.0.4, Fwd Address: 10.255.0.5}, tag: [Adv Router, Fwd Address]}
  - caption: "r2 installs 192.168.2.0/24 by finding an OSPF route to the Forwarding Address 10.255.0.5, through Area 0's Type 3 summaries. h1's ping follows r1's default to r2, then the external route to h2. h2's replies use r5's inter-area route for 192.168.1.0/24; the NSSA default is only a fallback, since the longest match wins."
    send:
      - {path: [h1, r1, r2, r3, r4, r5, h2], label: "ICMP echo h1 → h2", color: "#e8590c", pdu: {proto: ICMP Echo request, Dst address: 192.168.2.10}}
```

<details class="deeper"><summary>Going deeper: FRR live NSSA conversion and default-route behavior</summary>

- **Live conversion to NSSA on FRR 10.4:** Converting Area 2 live from normal → NSSA on `r5` can leave previously received Type 5 LSAs visible in `AS External Link States` until they age out, even though `show ip ospf route` immediately drops every Type 5 route because `r4` flushes the Type 4 ASBR-Summary LSA.
- **FRR NSSA `default-information-originate`:** On FRR 10.4, `area 0.0.0.2 nssa default-information-originate` adds a Type 7 `0.0.0.0/0` (`P=0`), but `r4` sends a Type 3 `0.0.0.0/0` into the NSSA anyway: FRR's ABR announces the stub default into every stub and NSSA area (`ospf_abr_announce_stub_defaults()` in `ospfd/ospf_abr.c`). `r5` prefers the Type 3 `O IA` default, because inter-area routes always beat external ones (RFC 2328 §16.4, kept by RFC 3101 §2.5). RFC 3101 §2.7 asks for a Type 3 default only when the NSSA is configured with `no-summary`, and rules it out while summaries are imported, so this is FRR's own behavior.

</details>

<details class="deeper"><summary>Going deeper: translator election, the translation itself, and route preference (RFC 3101 §2.3–§3.2)</summary>

**The Type 7 LSA.** Same body as a Type 5 (36 bytes in all: header, mask, E-bit and metric, Forwarding Address, route tag), with LS type 7 and area flooding scope. RFC 3101 §2.3 says a Type 7 with `P=1` must carry a non-zero Forwarding Address. If the external next hop sits on one of the ASBR's NSSA networks, that next hop goes in, as with Type 5. Otherwise the ASBR picks one of its own addresses, preferring an internal one such as a loopback over an interface address. That is why `r5` puts `10.255.0.5` (or `10.0.4.1`) there. With no usable address, the Type 7 isn't originated at all.

**Who translates (§3.1).** An ABR configured to always translate (FRR: `area 0.0.0.2 nssa translate-always`) translates and sets the **Nt** bit in its Router-LSA; the other ABRs see that bit and stand down. Otherwise, among the NSSA's ABRs that are reachable both inside the NSSA and, as ASBRs, across the backbone, the one with the highest Router ID wins. A router that loses the election keeps translating for **TranslatorStabilityInterval** (40 seconds) so that a short flap doesn't flush and re-flood every translated route. FRR's `nssa translate-never` takes an ABR out of the election.

**What translation copies (§3.2).** The translator originates a new Type 5 under its own Router ID. The prefix, mask, metric, metric type, Forwarding Address and route tag are copied unchanged; the P-bit has no meaning in a Type 5. If several Type 7s fall inside an `area 0.0.0.2 nssa range`, the translator sends one aggregated Type 5 instead, with a Forwarding Address of `0.0.0.0`. FRR's `nssa suppress-fa` also sets the Forwarding Address to `0.0.0.0` on translation, so Area 0 routes via the translator.

**Equal routes (§2.5).** Type 7 routes compete in the same tiers as Type 5 routes: type 1 externals before type 2, then the lower cost. If a Type 7 and a Type 5 for the same prefix tie exactly, RFC 3101 prefers a Type 7 with `P=1`, then the Type 5, then the LSA from the higher Router ID.

**What goes wrong.** Most NSSA faults show up in Area 0, not in the NSSA: the Type 7 is present on the translator, but `r3` has no Type 5 (no translator elected, or the P-bit is clear), or `r3` has the Type 5 and no route (Forwarding Address unreachable, as the next question shows).

</details>

> **Think about it:** If `r4` suppressed `r5`'s loopback and `10.0.4.0/31` from Area 0 with `not-advertise`, `r3` and `r2` would still receive the translated Type 5 LSA for `192.168.2.0/24` — yet why would both routers immediately **drop** `192.168.2.0/24` from their routing tables?

```quiz
question: "On `r3`, the translated Type 5 for `192.168.2.0/24` names Advertising Router `10.255.0.4`. Where does Area 0 send the traffic?"
choices:
  - text: "Via r4, because it is the Advertising Router"
    why: "That would be true with Forwarding Address 0.0.0.0. Here the Forwarding Address is r5's address, and that is what routers resolve."
  - text: "Towards the Forwarding Address, r5's 10.255.0.5 (or 10.0.4.1), resolved through OSPF"
    correct: true
    why: "A non-zero Forwarding Address overrides the Advertising Router as the target. In this lab the path happens to cross r4 anyway."
  - text: "Nowhere further: r3 holds the Type 5, so r3 is the exit"
    why: "Holding an LSA doesn't make a router the exit; r3 forwards the traffic on, towards the Forwarding Address."
```

```quiz
question: "Why doesn't `r4`'s Type 7 default route (`P=0`) appear as a Type 5 in Area 0?"
choices:
  - text: "The translator only translates Type 7 LSAs with P=1"
    correct: true
    why: "P=0 means 'keep this inside the NSSA'. Translating a default back into Area 0 would draw backbone traffic into a branch."
  - text: "Default routes can't be carried in Type 5 LSAs"
    why: "They can: an ASBR can originate a Type 5 default. The P-bit is what stops this one."
  - text: "r4 has a lower Router ID than r3"
    why: "Router ID only picks the translator among several NSSA ABRs. r4 is the only one here."
```

```quiz
question: "Area 2 is now an NSSA. What happens to `r3`'s Type 5 externals at `r4`?"
choices:
  - text: "r4 converts them into Type 7 LSAs for Area 2"
    why: "Translation only runs the other way, Type 7 to Type 5. Area 0's externals are simply blocked."
  - text: "r4 blocks them, as in a stub area"
    correct: true
    why: "An NSSA clears the E-bit like a stub area, so Type 4 and Type 5 LSAs stay out. Only its own Type 7s are allowed."
  - text: "r4 floods them unchanged; NSSAs only add Type 7"
    why: "Blocking Area 0's externals is the 'stubby' half of NSSA; the 'not-so' half is allowing a local ASBR."
```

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
- [RFC 3101 §2.4, §2.7, §3.1](https://www.rfc-editor.org/rfc/rfc3101#section-2.7): the ABR's default into an NSSA (Type 7 with P=0, or Type 3 with no-summary), the Nt bit and TranslatorStabilityInterval (40 s)
- [FRR `ospfd/ospf_abr.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_abr.c): `ospf_abr_announce_stub_defaults()`, the Type 3 default sent into stub and NSSA areas
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `area nssa` and `show ip ospf database nssa-external`
- [FRR `ospfd/ospf_vty.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_vty.c): `area nssa` options `translate-always`, `translate-never`, `suppress-fa`, `nssa range`
