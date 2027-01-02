# Not-So-Stubby Area (NSSA) and Type 7 translation (RFC 3101)

## Introduction

**Stub areas in brief.** Open Shortest Path First (OSPF) can keep routes from outside the network,
external routes, out of a small area: a stub area gets a default route instead. The previous lab,
`ospf-external-stub-nssa-totally-stubby`, builds one, and `ospf-adjacencies-hellos` tells OSPF's
story.

**The problem: a stub area that has outside routes of its own.** A stub area may not contain an
Autonomous System Boundary Router (ASBR), the router that brings outside routes in. So a branch that
wants to stay small but also has a connection of its own to the outside can't be a stub. A
**Not-So-Stubby Area (NSSA)** keeps the rest of the network's external routes out, but lets its own
ASBR bring routes in, in a new kind of Link-State Advertisement (LSA), Type 7, that a border router
turns into a normal external route for
everyone else.

**Where it came from: the network that asked for it.** Request for Comments (RFC) 1587, in 1994, gives a real example from BARRNet, a regional network in Northern California ([RFC 1246 §6.2](https://www.rfc-editor.org/rfc/rfc1246.html#section-6.2)). One customer site learned its own networks by the Routing Information Protocol (RIP) and had to pass them on. But its router couldn't reasonably hold all of BARRNet's external routes. A stub area forbade the first, and a normal area forced the second. So BARRNet stopped OSPF one router short of the site and ran RIP over the last link ([RFC 1587 §2.1](https://www.rfc-editor.org/rfc/rfc1587.html#section-2.1)). The authors, Rob Coltun and Vince Fuller, admit the name "not-so-stubby" is meant somewhat humorously.

**Where this lab fits.** This is the last of three labs in the external routes, stub and NSSA series,
after `asbr-external` and `totally-stubby`. After it, the reading `ospf-reading-ospfv3` brings OSPF to
IPv6.

## Before you start

<!-- only: srl -->
- `ospf-external-stub-nssa-totally-stubby`: what stub and totally stubby areas block, the default route that replaces it, and why every router in the area must clear the `E`-bit in its Hello Options.
<!-- /only -->
<!-- only: frr -->
- `ospf-external-stub-nssa-totally-stubby-frr`: what stub and totally stubby areas block, the default route that replaces it, and why every router in the area must clear the `E`-bit in its Hello Options.
<!-- /only -->
- The lab before that one: the Type 5 AS-External Link-State Advertisement (LSA), the Autonomous System Boundary Router (ASBR) that originates it, and its Forwarding Address field.

## Scenario

Area 1 is now a Totally Stubby area, shielding `r1` from external routes. On the east side, Area 2 (`r4–r5`, FRRouting (FRR)) has a different need. It should block Area 0's Type 5 external routes, **yet still let `r5` redistribute `h2`'s external subnet (`192.168.2.0/24`) into Open Shortest Path First (OSPF)**. In this lab you convert Area 2 into a **Not-So-Stubby Area (NSSA)**. You trace the Type 7-to-Type 5 translation at `r4`, and ping all the way from `h1` to `h2`.

| Node | Platform | Role | Loopback (Router ID) | Interfaces |
|------|----------|------|----------------------|------------|
| `h1` | Host | Area 1 client | — | `eth1` `192.168.1.10/24` (gw `192.168.1.1`) |
| `r4` | FRR | Area Border Router (ABR) (Area 0 ↔ Area 2 NSSA) | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → r3, `eth2` `10.0.4.0/31` → r5 |
| `r5` | FRR | Area 2 NSSA Autonomous System Boundary Router (ASBR) | `10.255.0.5/32` | `eth1` `10.0.4.1/31` → r4, `eth2` `192.168.2.1/24` → h2 |
| `h2` | Host | External server | — | `eth1` `192.168.2.10/24` (gw `192.168.2.1`) |

## Concepts for this lab

<!-- only: srl -->
In `ospf-external-stub-nssa-totally-stubby` you blocked external routes with a Totally Stubby area. Such an area forbids a local ASBR completely. For the full comparison of all four area types, read `ospf-reading-areas-external-and-stubs`. This lab adds four things: **NSSAs**, **Type 7 Link-State Advertisements (LSAs)**, **Type 7-to-Type 5 translation**, and **non-zero Forwarding Addresses (FAs)**.
<!-- /only -->
<!-- only: frr -->
In `ospf-external-stub-nssa-totally-stubby-frr` you blocked external routes with a Totally Stubby area. Such an area forbids a local ASBR completely. For the full comparison of all four area types, read `ospf-reading-areas-external-and-stubs`. This lab adds four things: **NSSAs**, **Type 7 Link-State Advertisements (LSAs)**, **Type 7-to-Type 5 translation**, and **non-zero Forwarding Addresses (FAs)**.
<!-- /only -->

### How NSSA and Type 7 translation work (RFC 3101)

**The problem.** A branch area may want stub-like protection from Area 0's hundreds of Type 5 external routes. Yet it may also need to **redistribute one local partner or static subnet into OSPF**. A stub area can't do both: it forbids Type 5 LSAs completely, so a local ASBR has no way to advertise.

**The answer.** **Request for Comments (RFC) 3101** (which obsoletes RFC 1587) adds a fourth area type, the NSSA. It works by four rules:

1. **Hello options: `N=1`, `E=0`.** Every router in an NSSA sets the **`N`-bit (`0x08`)** and clears the **`E`-bit (`0x02`)** in its Hello Options byte. Both ends must match, or the Hellos are dropped before `Init`. Clearing `E` keeps Area 0's Type 4 and Type 5 LSAs out of the area.
2. **Type 7 origination (RFC 3101 §2.3).** Inside the NSSA, ASBR `r5` advertises its redistributed prefix as a **Type 7 NSSA-External LSA**. It has the same body layout as a Type 5, but area scope: it is never flooded out of the area. In a Type 7's header, bit `0x08` means something else: the **`P`-bit** (Propagate). `P=1` asks the ABR to translate the LSA into Area 0. `r5` also fills in a **non-zero Forwarding Address**, chosen from its active Area 2 OSPF interfaces (in this lab, its loopback `10.255.0.5`, not its transit interface `10.0.4.1`).
3. **Type 7 → Type 5 translation (RFC 3101 §3.1–§3.2).** Of all the ABRs attached to the NSSA, one is elected **Translator**. It is the one with the highest Router ID, unless an ABR is configured to always translate. Here it is `r4`, the only ABR. The translator turns each `P=1` Type 7 into a normal **Type 5 AS-External LSA** and floods it across Area 0 (`Advertising Router = 10.255.0.4`). It **copies the non-zero FA verbatim**.
4. **Default route.** RFC 3101 §2.4 says an NSSA ABR must send a default into the NSSA. While summaries are imported, that default is a Type 7 with **`P=0`**, so it is never translated back into Area 0 (§2.4, §2.7). FRR sends that Type 7 only when configured (`default-information-originate`). FRR 10.4 also sends a Type 3 `0.0.0.0/0` into every NSSA, configured or not (see the fold after the walk-through).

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
note: "Layout from RFC 2328 A.2, with RFC 3101 Appendix A and later extensions."
width: 8
fields:
  - {name: DN, bits: 1, about: "Used in LSAs only (RFC 4576); no meaning in a Hello"}
  - {name: O, bits: 1, about: "Opaque LSAs supported (RFC 5250)"}
  - {name: DC, bits: 1, about: "Demand circuits supported"}
  - {name: L, bits: 1, about: "Link-local signaling data follows (RFC 5613)"}
  - {name: N/P, short: N, bits: 1, value: 1, highlight: true, about: "N in a Hello: router handles Type 7 (NSSA); P in a Type 7 LSA header: translate to Type 5"}
  - {name: MC, bits: 1, about: "Multicast extensions supported"}
  - {name: E, bits: 1, value: 0, highlight: true, about: "External routing capable; 0 in a stub or NSSA"}
  - {name: MT, bits: 1, about: "Multi-topology routing supported (RFC 4915)"}
```

**A real network asked for this.** One customer site had to pass on routes it learned from another protocol, but its router couldn't hold every external route. A stub area forbade the first, and a normal area forced the second ([RFC 1587 §2.1](https://www.rfc-editor.org/rfc/rfc1587.html#section-2.1)).

### Why Type 7 translation needs a non-zero Forwarding Address

**The problem.** Suppose an NSSA has **two** ABRs, `ABR-1` and `ABR-2`. Only `ABR-1` (higher Router ID) translates Type 7 into Type 5, so the translated Type 5 says `Advertising Router = ABR-1`. With a `0.0.0.0` Forwarding Address, every Area 0 router would send the traffic via `ABR-1`. It would do so even when `ABR-2` is much closer to the NSSA ASBR.

**The fix.** The FA carries the ASBR's own OSPF address. Every Area 0 router then takes its own shortest path straight to the ASBR. RFC 3101 says non-zero Forwarding Addresses produce efficient inter-area routing to an NSSA's external destinations when it has multiple border routers ([RFC 3101 §2.3](https://www.rfc-editor.org/rfc/rfc3101.html#section-2.0)).

<!-- only: srl -->
In this lab Area 2 has one ABR, `r4`, so the shortest path to the Forwarding Address also runs through `r4`. Even so, a real run shows that `r3` routes by the Forwarding Address, not by the translator: the cost it installs proves it.
<!-- /only -->
<!-- only: frr -->
Step through that two-ABR example with and without a Forwarding Address:
<!-- /only -->

<!-- only: srl -->
```show
title: r3 adds its cost to the Forwarding Address, not to the translator
text: "A real run after Task 1. r4 translates r5's Type 7 for 192.168.2.0/24. Read on r3 (FRR), in Area 0."
scene: {type: terminal, host: "r3 (FRR 10.4.1)", prompt: "r3#", from: "ospf-external-stub-nssa-nssa, r3 45 s after Task 1 (throwaway run, Dec 21)"}
simplifies: "Each output is cut to the lines the captions read."
simulate:
  - caption: "The translated Type 5. r4 is the Advertising Router; the Forwarding Address is r5's loopback, 10.255.0.5. E1, metric 20: r5's redistribution cost."
    run:
      cmd: show ip ospf database external 192.168.2.0
      out: |2
          Link State ID: 192.168.2.0 (External Network Number)
          Advertising Router: 10.255.0.4
                Metric Type: 1
                Metric: 20
                Forward Address: 10.255.0.5
      hl: {"Advertising Router: 10.255.0.4": info, "Forward Address: 10.255.0.5": warn}
  - caption: "r3 reaches the translator, r4, at cost 10. If it routed by the Advertising Router, the E1 cost would be 10 + 20 = 30."
    run:
      cmd: show ip ospf route
      out: |
        R    10.255.0.4            [10] area: 0.0.0.0, ABR, ASBR
                                   via 10.0.3.1, eth2
      hl: {"[10] area: 0.0.0.0, ABR, ASBR": info}
  - caption: "But r3 looks up the Forwarding Address instead. It reaches 10.255.0.5 at cost 20, through r4's Type 3 summary (r4's 10 plus r3's 10 to r4)."
    run:
      cmd: show ip route 10.255.0.5
      out: |
        Routing entry for 10.255.0.5/32
          Known via "ospf", distance 110, metric 20, best
          * 10.0.3.1, via eth2, weight 1
      hl: {"metric 20": ok}
  - caption: "So the E1 route costs 20 to the Forwarding Address plus 20 outside: 40, not 30. With two ABRs, the same lookup could pick the closer one, as the text above explains."
    run:
      cmd: show ip route 192.168.2.0/24
      out: |
        Routing entry for 192.168.2.0/24
          Known via "ospf", distance 110, metric 40, best
          * 10.0.3.1, via eth2, weight 1
      hl: {"metric 40": ok}
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

**The classic FA trap.** RFC 2328 §16.4 requires every non-zero FA to be reachable through an **OSPF intra-area or inter-area** route. Say an ABR filters `r5`'s loopback and transit subnet out of Area 0. Upstream routers still hold the translated Type 5 LSA in their Link-State Database (LSDB). Yet they silently refuse to install the route.

## Make Area 2 an NSSA and follow the translation

**Predict.** The translated Type 5 on `r3` will name `r4` as its `Advertising Router`. Will `r3` send traffic for `192.168.2.0/24` towards `r4` because of that, or towards somewhere else? Which field decides, and what value do you expect in it?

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

Notice the `N/P`-bit on `r5` and the preserved non-zero `Forward Address`, `10.255.0.5`, on `r3`:

<!-- only: srl -->
```text
# On r5 (Type 7 inside Area 2 NSSA):
  Options: 0xa  : *|-|-|-|N/P|-|E|-
  LS Type: NSSA-LSA | Link State ID: 192.168.2.0 | Advertising Router: 10.255.0.5
  Metric Type: 1 | Metric: 20 | NSSA: Forward Address: 10.255.0.5

# On r3 (Translated Type 5 inside Area 0):
  Options: 0x2  : *|-|-|-|-|-|E|-
  LS Type: AS-external-LSA | Link State ID: 192.168.2.0 | Advertising Router: 10.255.0.4
  Metric Type: 1 | Metric: 20 | Forward Address: 10.255.0.5
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

**How to read it.** In `show ip ospf database nssa-external` on `r5`, `Options: 0xa : *|-|-|-|N/P|-|E|-` shows the Propagate bit (`N/P`). `Advertising Router: 10.255.0.5` is the NSSA ASBR, and `NSSA: Forward Address` is the non-zero FA. In `show ip ospf database external 192.168.2.0` on `r3`, `Advertising Router` has changed to the translator, `10.255.0.4`. `Forward Address` stayed `10.255.0.5`, copied verbatim.

Open **Capture** on `r4:eth2` (**OSPF** preset) to confirm `Options: 0x08 (N)` in Area 2 Hellos, and run **Ping h1 → h2** and **Traceroute h1 → h2** in **Tests**.

### What happened

`r5` originated `192.168.2.0/24` as a Type 7 LSA (`P=1`, non-zero Forwarding Address) inside Area 2. ABR `r4` translated it into a Type 5 LSA (`Advertising Router: 10.255.0.4`). It kept that exact Forwarding Address and flooded the Type 5 across Area 0.

```mermaid
flowchart LR
  R5["r5 (NSSA ASBR)"] -- "Type 7 (P=1, non-zero FA)" --> R4["r4 (NSSA ABR Translator)"]
  R4 -- "Translated Type 5<br/>(Adv=r4, same FA)" --> R3["r3 (Area 0)"]
```

<!-- only: srl -->
`r2` installed `192.168.2.0/24` by resolving `r5`'s Forwarding Address recursively, through Area 0's Type 3 summaries. Traffic from `h1` followed `r1`'s Totally Stubby default, `0.0.0.0/0`, to `r2`. It then crossed Area 0 and the Area 2 NSSA to `h2`. `h2`'s replies came back on `r5`'s more specific `O IA` route for `192.168.1.0/24`. The NSSA default is only a fallback: the longest match wins.
<!-- /only -->
<!-- only: frr -->
`r2` installed `192.168.2.0/24` by resolving `r5`'s Forwarding Address recursively, through Area 0's Type 3 summaries. Traffic from `h1` followed `r1`'s Totally Stubby default, `0.0.0.0/0`, to `r2`. It then crossed Area 0 and the Area 2 NSSA to `h2`. `h2`'s replies came back on `r5`'s specific `O IA` route for `192.168.1.0/24` (metric 50). The NSSA default is only a fallback: the longest match wins.
<!-- /only -->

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
- **FRR NSSA `default-information-originate`:** On FRR 10.4, `area 0.0.0.2 nssa default-information-originate` adds a Type 7 `0.0.0.0/0` (`P=0`), but `r4` sends a Type 3 `0.0.0.0/0` into the NSSA anyway: FRR's ABR announces the stub default into every stub and NSSA area (`ospf_abr_announce_stub_defaults()` in `ospfd/ospf_abr.c`).

  `r5` prefers the Type 3 `O IA` default, because inter-area routes always beat external ones (RFC 2328 §16.4, kept by RFC 3101 §2.5). RFC 3101 §2.7 asks for a Type 3 default only when the NSSA is configured with `no-summary`, and rules it out while summaries are imported, so this is FRR's own behavior.

</details>

<details class="deeper"><summary>Going deeper: translator election, the translation itself, and route preference (RFC 3101 §2.3–§3.2)</summary>

**The Type 7 LSA.** Same body as a Type 5 (36 bytes in all: header, mask, E-bit and metric, Forwarding Address, route tag), with LS type 7 and area flooding scope. RFC 3101 §2.3 says a Type 7 with `P=1` must carry a non-zero Forwarding Address.

If the external next hop sits on one of the ASBR's NSSA networks, that next hop goes in, as with Type 5. Otherwise the ASBR picks one of its own addresses, preferring an internal one such as a loopback over an interface address. That is why `r5` puts its loopback, `10.255.0.5`, there (measured on FRR 10.4). With no usable address, the Type 7 isn't originated at all.

**Who translates (§3.1).** An ABR configured to always translate (FRR: `area 0.0.0.2 nssa translate-always`) translates and sets the **Nt** bit in its Router-LSA; the other ABRs see that bit and stand down. Otherwise, among the NSSA's ABRs that are reachable both inside the NSSA and, as ASBRs, across the backbone, the one with the highest Router ID wins. A router that loses the election keeps translating for **TranslatorStabilityInterval** (40 seconds) so that a short flap doesn't flush and re-flood every translated route. FRR's `nssa translate-never` takes an ABR out of the election.

**What translation copies (§3.2).** The translator originates a new Type 5 under its own Router ID. The prefix, mask, metric, metric type, Forwarding Address and route tag are copied unchanged; the P-bit has no meaning in a Type 5. If several Type 7s fall inside an `area 0.0.0.2 nssa range`, the translator sends one aggregated Type 5 instead, with a Forwarding Address of `0.0.0.0`. FRR's `nssa suppress-fa` also sets the Forwarding Address to `0.0.0.0` on translation, so Area 0 routes via the translator.

**Equal routes (§2.5).** Type 7 routes compete in the same tiers as Type 5 routes: type 1 externals before type 2, then the lower cost. If a Type 7 and a Type 5 for the same prefix tie exactly, RFC 3101 prefers a Type 7 with `P=1`, then the Type 5, then the LSA from the higher Router ID.

**What goes wrong.** Most NSSA faults show up in Area 0, not in the NSSA: the Type 7 is present on the translator, but `r3` has no Type 5 (no translator elected, or the P-bit is clear), or `r3` has the Type 5 and no route (Forwarding Address unreachable: the FA trap from the Concepts).

</details>

> **Think about it:** Say `r4` hid `r5`'s loopback and `10.0.4.0/31` from Area 0 with `not-advertise`. The FA trap would make `r3` and `r2` **drop** `192.168.2.0/24`, though they still hold its Type 5. What could you change on `r4` so that Area 0 still reaches `h2`, and what would that change cost?

```quiz
question: "On `r3`, the translated Type 5 for `192.168.2.0/24` names Advertising Router `10.255.0.4`. Where does Area 0 send the traffic?"
choices:
  - text: "Via r4, because it is the Advertising Router"
    why: "That would be true with Forwarding Address 0.0.0.0. Here the Forwarding Address is r5's address, and that is what routers resolve."
  - text: "Towards the Forwarding Address, r5's loopback 10.255.0.5, resolved through OSPF"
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

## Summary

- A Not-So-Stubby Area (NSSA) blocks Type 4 and Type 5 LSAs like a stub area, but it may hold its own ASBR.
- Every router in an NSSA sets the N-bit and clears the E-bit in its Hellos. Both ends must match, or the Hellos are
  dropped.
- The ASBR inside advertises its routes in Type 7 LSAs, which never leave the area. The P-bit asks for a translation.
- One border router, the translator, turns each Type 7 with the P-bit set into a Type 5 for the rest of the network. It
  copies the Forwarding Address unchanged.
- Other routers send traffic toward the Forwarding Address, not toward the translator. If no OSPF internal route leads to
  that address, they don't install the route.
- A Type 7 default route from the border router has the P-bit clear, so it stays inside the NSSA.
- You made Area 2 an NSSA, followed 192.168.2.0/24 from r5's Type 7 to the Type 5 on r3, and pinged h2 from h1.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Not-So-Stubby Area (NSSA) | An area that blocks outside Type 5 LSAs but allows a local ASBR | How NSSA and Type 7 translation work (RFC 3101) |
| NSSA-External LSA (Type 7) | An outside route advertised inside the NSSA only; same body as a Type 5 | How NSSA and Type 7 translation work (RFC 3101) |
| N-bit | The Hello Options bit that every router in an NSSA sets | How NSSA and Type 7 translation work (RFC 3101) |
| P-bit | The Type 7 header bit that asks the ABR to translate the LSA | How NSSA and Type 7 translation work (RFC 3101) |
| Translator | The ABR that turns Type 7 into Type 5; by default the one with the highest Router ID | How NSSA and Type 7 translation work (RFC 3101) |
| Forwarding Address | The ASBR's own OSPF address, which other routers send the traffic toward | Why Type 7 translation needs a non-zero Forwarding Address |
| Forwarding Address trap | The LSA is present but no route is installed, because the address can't be reached | Why Type 7 translation needs a non-zero Forwarding Address |
| Nt bit | The Router-LSA flag of an ABR that is configured to always translate | What happened |
| TranslatorStabilityInterval | The 40 seconds a router that loses the election keeps translating | What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-external-stub-nssa-nssa
```

## Security lens

- An NSSA ABR automatically translates any `P=1` Type 7 LSA into a domain-wide Type 5 LSA. So a compromised router inside an NSSA can still inject external routes into Area 0, unless the ABR filters them at translation time.
- Notice it: `show ip ospf database nssa-external` on `r4` and `show ip ospf database external` on `r3` show which Type 7 prefixes are being translated into Area 0.
- Stop it: on the NSSA ABR, use `area 0.0.0.2 nssa range ... not-advertise` or `nssa-only` / route filtering to restrict which external prefixes may cross into Area 0. And authenticate the Area 2 links.

## Further consideration

1. Why does RFC 2328 §16.4 require a non-zero Forwarding Address to be reachable via an **OSPF intra-area or inter-area** route? A static or Border Gateway Protocol (BGP) route is not enough. And how does `translate type7 suppress-fa` change forwarding when transit links are hidden?
2. With two NSSA ABRs, only the highest Router ID translates Type 7 → Type 5 (RFC 3101 §3.1). What happens if that ABR fails, and why does RFC 3101 define a 40-second `TranslatorStabilityInterval`?

## Reference

- [RFC 3101 §2–§3](https://www.rfc-editor.org/rfc/rfc3101.html#section-2.0): OSPF NSSA Option — Type 7 LSAs, `N/P`-bit, translator election (§3.1), and Type 7 → Type 5 translation (§3.2)
- [RFC 2328 §16.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): Recursive Forwarding Address lookup
- [RFC 3101 §2.3 and §2.5](https://www.rfc-editor.org/rfc/rfc3101.html#section-2.0): Forwarding Address choice, and the tie-break order for equal Type 7 and Type 5 routes
- [RFC 3101 §2.4, §2.7, §3.1](https://www.rfc-editor.org/rfc/rfc3101.html#section-2.7): the ABR's default into an NSSA (Type 7 with P=0, or Type 3 with no-summary), the Nt bit and TranslatorStabilityInterval (40 s)
- [FRR `ospfd/ospf_abr.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_abr.c): `ospf_abr_announce_stub_defaults()`, the Type 3 default sent into stub and NSSA areas
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html): `area nssa` options including `suppress-fa`, and `show ip ospf database nssa-external`
- [FRR `ospfd/ospf_vty.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_vty.c): `area nssa` options `translate-always`, `translate-never`, suppress-fa, `nssa range`
- J. Moy (editor), ["Experience with the OSPF Protocol"](https://www.rfc-editor.org/rfc/rfc1246.html), RFC 1246, July 1991: BARRNet as the NSFNET regional network in Northern California (§6.2) (Introduction)
- R. Coltun and V. Fuller, ["The OSPF NSSA Option"](https://www.rfc-editor.org/rfc/rfc1587.html), RFC 1587, March 1994: the not-so-stubby name (§1.0) and the BARRNet site behind it (§2.1) (Introduction)
