# PE–CE OSPF in a VRF

## Scenario

Not every enterprise site runs Border Gateway Protocol (BGP) on its Customer Edge (CE) router; many branch offices run **Open Shortest Path First version 2 (OSPFv2)** toward the Provider Edge (PE). In this lab you add an OSPF-only loopback (`10.255.102.2/32`) on `ce2`, bring up `router ospf vrf cust-a` inside Virtual Routing and Forwarding (VRF) `cust-a` between `pe2` and `ce2`, and mutually redistribute between OSPF and Multiprotocol BGP (MP-BGP) Virtual Private Network version 4 (VPNv4) so `pe1` and `ce1` learn `10.255.102.2/32` across the Multiprotocol Label Switching (MPLS) core.

| Node | Role | Loopback (`lo`) | PE–CE Interface (VRF `cust-a`) |
|------|------|-----------------|-------------------------------|
| `pe1` | PE 1 (Autonomous System (AS) 65000) | `10.255.0.1/32` | `eth2` `10.0.11.0/31` → `ce1` (eBGP) |
| `pe2` | PE 2 (AS 65000) | `10.255.0.3/32` | `eth2` `10.0.12.0/31` → `ce2` (OSPF Area 0) |
| `ce2` | Site 2 CE | `10.255.0.5/32`, `10.255.102.2/32` | `eth1` `10.0.12.1/31` → `pe2` (OSPF Area 0) |

## Concepts for this lab

For the full background on Provider Edge–Customer Edge (PE–CE) routing protocols in Layer 3 Virtual Private Networks (L3VPNs), read `mpls-reading-l3vpn-architecture`. Everything you need for this lab is taught here.

### How PE–CE OSPF crosses an MP-BGP superbackbone

Request for Comments (RFC) 4577 treats the MPLS L3VPN core as an **OSPF superbackbone** sitting above Area 0. Each PE runs a VRF-scoped OSPF process (`router ospf vrf cust-a`) that learns CE prefixes, redistributes them into MP-BGP VPNv4 (`redistribute ospf`), and redistributes remote VPNv4 prefixes back into OSPF (`redistribute bgp`):

```mermaid
flowchart LR
  ce1["ce1 (eBGP)"] <--> pe1["pe1 (VRF cust-a)<br/>MP-BGP VPNv4"]
  pe1 <-->|"MPLS Core (Superbackbone)"| pe2["pe2 (VRF cust-a)<br/>BGP ↔ OSPF redist"]
  pe2 <-->|"OSPF Area 0<br/>10.0.12.0/31"| ce2["ce2 (OSPF)<br/>10.255.102.2/32"]
```

```show
title: "An OSPF route becomes a VPNv4 route and an eBGP route"
text: Simulated with this lab's values, Task 1.
simulate:
  - caption: ce2 advertises its loopback 10.255.102.2/32 in a Router LSA over the OSPF Area 0 adjacency with pe2, inside VRF cust-a.
    send:
      - {from: ce2, to: pe2, label: "OSPF LS Update", color: "#1c7ed6", pdu: {proto: OSPF LS Update (Router LSA), Advertising Rtr: ce2, prefix: 10.255.102.2/32, area: "0", VRF on pe2: cust-a}, tag: [prefix]}
  - caption: pe2 redistributes OSPF into BGP in VRF cust-a, and the VRF exports it into VPNv4 with RD 10.255.0.3:100 and RT 65000:100.
    send:
      - {path: [pe2, p1, pe1], label: "VPNv4 UPDATE", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.3:100", NLRI: 10.255.102.2/32, RT: "65000:100", origin: "incomplete (redistributed)"}, tag: [RD, NLRI]}
  - caption: pe1 imports it into VRF cust-a and advertises it to ce1 over eBGP. Site 1 speaks BGP, site 2 OSPF; the VPN doesn't mind.
    send:
      - {from: pe1, to: ce1, label: "eBGP UPDATE", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 10.255.102.2/32, AS path: "65000"}}
```

### Following one route each way

**OSPF into BGP (`ce2`'s loopback).** `ce2` describes its interfaces in its **router LSA** (a Type 1 Link-State Advertisement (LSA)), including the stub `10.255.102.2/32`. `pe2` receives the LSA over their adjacency, runs SPF inside the `cust-a` OSPF process and installs `10.255.102.2/32` as an intra-area route (`O`). `redistribute ospf` copies it into BGP in `cust-a`. From there it is an ordinary VRF route: exported to VPNv4 with a Route Distinguisher (RD), a Route Target (RT) and a VPN label, and imported on `pe1`.

**BGP into OSPF (`ce1`'s Local Area Network (LAN)).** `192.168.1.0/24` arrives on `pe2` as a VPNv4 route and is imported into `cust-a`. `redistribute bgp` makes `pe2` an **Autonomous System Boundary Router (ASBR)** for the customer's OSPF: it originates a **Type 5 AS-External LSA** for the prefix (the FRR OSPF documentation: redistributed routes become Type 5 LSAs in areas that accept external routes). `ce2`'s `show ip ospf route` lists it as `N E2 192.168.1.0/24` (Cisco writes `O E2`): external, metric type 2, whose cost doesn't grow inside OSPF (RFC 2328 §16.4).

The adjacency itself is ordinary OSPF. With `ip ospf network point-to-point` on both ends there is no Designated Router election, so the two routers go straight from `Init` through `ExStart`/`Exchange` (database description) and `Loading` (link-state requests) to `Full`.

### Loop prevention for dual-homed sites

To prevent a dual-homed OSPF site from looping routes back into MP-BGP, RFC 4577 §4.2.5 (with RFC 4576) defines two loop-prevention checks:
- **Down (`DN`) bit** in the OSPF Link-State Advertisement (LSA) Options field: set by a PE when injecting a VPNv4 route into OSPF as a Type 3 or Type 5 LSA; any other PE ignores LSAs with `DN=1`.
- **VPN Route Tag:** carried in Type 5 External LSAs so PEs recognize and ignore routes they originated.

FRR in this lab sets neither: `show ip ospf database external 192.168.1.0` on `ce2` shows `Options: 0x2` (only the E bit, so `DN=0`) and `tag: 0` in `show ip ospf route`.

```show
title: "The DN bit stops a route coming back into the VPN"
text: Simulated. A site dual-homed to pe2 and another PE, pe3 (not in this lab), both running OSPF with it.
simplifies: One OSPF site, two PEs; pe3 is imaginary and LSA details are shortened.
stage:
  nodes:
    pe1: {at: [60, 130], kind: router, label: "pe1"}
    pe2: {at: [320, 40], kind: router, label: "pe2"}
    pe3: {at: [320, 230], kind: router, label: "pe3 (imaginary)"}
    site: {at: [580, 130], kind: router, label: "OSPF site"}
  links: [pe1-pe2, pe1-pe3, pe2-site, pe3-site]
simulate:
  - caption: pe2 injects a VPN route from the core into the site's OSPF as a Type 5 LSA, with the Down (DN) bit set.
    send:
      - {from: pe2, to: site, label: "Type 5 LSA, DN=1", color: "#1c7ed6", pdu: {proto: OSPF LSA Type 5, DN bit: "1", route tag: VPN tag, origin: pe2}, tag: [DN bit]}
  - caption: The site floods it on to pe3. pe3 sees DN=1, knows the route already came from the VPN backbone, and ignores it instead of redistributing it back into BGP.
    send:
      - {from: site, to: pe3, label: "Type 5 LSA, DN=1", color: "#c92a2a", drop: "DN bit set", pdu: {proto: OSPF LSA Type 5, DN bit: "1", origin: pe2}}
```

<details class="deeper"><summary>Going deeper: FRR implementation notes — no sham-link, no domain-id</summary>

FRRouting (FRR) 10.4 supports `router ospf vrf <name>` and mutual redistribution with BGP, but does **not** implement RFC 4577 **OSPF Domain IDs** or **OSPF Sham-Links** (verified on FRR 10.4.1):

- **What the Domain ID does:** RFC 4577 carries a route's OSPF origin across the core in BGP extended communities: the **OSPF Domain Identifier** (which OSPF "domain", normally one per VRF), the **OSPF Route Type** (area and LSA type it came from) and the **OSPF Router ID**. When the receiving PE sees the same Domain ID as its own, it knows both sites are one OSPF network and can rebuild the route as inter-area instead of external.
- **No Domain ID:** RFC 4577 (§4.1, §4.2.4) says that when the Domain IDs match, the egress PE should generally advertise the route to its CE as an inter-area route in a **Type 3 Summary LSA** (`O IA`). Implementations that support Domain IDs do this; the FRR 10.4 OSPF documentation has no Domain ID setting. Without Domain ID support in FRR, redistributed BGP routes always enter OSPF as **Type 5 External LSAs** (`O E2`).
- **No Sham-Link:** If a customer has a slow **backdoor link** directly connecting Site 1 and Site 2 in Area 0, OSPF's route-preference rule (`Intra-Area > Inter-Area > External`) always prefers the intra-area backdoor link over the MPLS VPN's Type 3/5 routes — even if the backdoor has a terrible metric! An **OSPF Sham-Link** (RFC 4577 §4.2.7), where an implementation supports it, builds an unnumbered point-to-point OSPF adjacency across the MPLS core between PE loopbacks so the MPLS path becomes Intra-Area and wins by metric. On FRR, you cannot build a sham-link and must avoid OSPF Area 0 backdoor links or run eBGP PE–CE instead.

</details>

## Before you start

- `mpls-l3vpn-label-allocation`: Customer A L3VPN working across `pe1`–`p1`–`pe2` with per-nexthop VPN label allocation on `pe2`.

## PE–CE OSPF in a VRF

You will advertise a new loopback `10.255.102.2/32` on `ce2` strictly into OSPF Area 0 (not BGP), bring up `router ospf vrf cust-a` on `pe2`, and redistribute OSPF ↔ BGP on `pe2` so `pe1` and `ce1` learn `10.255.102.2/32` across the core.

```show
title: PE–CE OSPF in VRF cust-a redistributed into MP-BGP VPNv4
text: Step through ce2's new loopback 10.255.102.2/32 travelling from OSPF on site 2 to BGP on site 1, after Task 1.
simulate:
  - caption: ce2 advertises its loopback 10.255.102.2/32 in OSPF area 0 only. pe2's OSPF process for VRF cust-a learns it over eth2.
    send:
      - {from: ce2, to: pe2, label: "OSPF LSA 10.255.102.2/32 (Area 0)", color: "#1c7ed6", pdu: {proto: OSPF LS Update, prefix: 10.255.102.2/32, area: "0"}, tag: [prefix]}
  - caption: pe2 redistributes OSPF into cust-a's BGP, and exports the route as VPNv4 with its RD 10.255.0.3:100. pe1 imports it into cust-a as a BGP route.
    send:
      - {path: [pe2, p1, pe1], label: "VPNv4 10.255.0.3:100:10.255.102.2/32", color: "#2b8a3e", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.3:100", NLRI: 10.255.102.2/32, RT: "65000:100"}, tag: [RD, NLRI]}
  - caption: pe1 advertises it to ce1 over their eBGP session, like any other route of the VPN. Site 1 never knows it began as OSPF.
    send:
      - {from: pe1, to: ce1, label: "eBGP 10.255.102.2/32", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 10.255.102.2/32, AS path: "65000"}, tag: [NLRI]}
```

**Predict:** Once `pe2` redistributes OSPF into BGP and BGP into OSPF, how will `10.255.102.2/32` appear in `pe1`'s `show ip route vrf cust-a` (as an OSPF route or a BGP VPNv4 route), and what LSA type will `ce2` see for `192.168.1.0/24` redistributed from BGP into OSPF on FRR?

**Task 1.** On `ce2`, add loopback `10.255.102.2/32` and enable OSPFv2 Area 0 on `10.0.12.0/31` and `10.255.102.2/32`. On `pe2`, configure `router ospf vrf cust-a` with `redistribute bgp` and add `redistribute ospf` inside `router bgp 65000 vrf cust-a`:

```on:ce2
configure terminal
interface lo
 ip address 10.255.102.2/32
exit
interface eth1
 ip ospf network point-to-point
exit
router ospf
 ospf router-id 10.255.0.5
 network 10.0.12.0/31 area 0
 network 10.255.102.2/32 area 0
exit
end
```

```on:pe2
configure terminal
interface eth2 vrf cust-a
 ip ospf network point-to-point
exit
router ospf vrf cust-a
 ospf router-id 10.255.0.3
 network 10.0.12.0/31 area 0
 redistribute bgp
exit
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  redistribute ospf
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    router ospf 100 vrf cust-a
     router-id 10.255.0.3
     network 10.0.12.0 0.0.0.1 area 0
     redistribute bgp 65000 subnets
    router bgp 65000
     address-family ipv4 vrf cust-a
      redistribute ospf 100
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
```

Verify the VRF OSPF adjacency on `pe2`, the learned VPNv4 route on `pe1`, and the eBGP route on `ce1`:

```on:pe2
show ip ospf vrf cust-a neighbor
show ip route vrf cust-a 10.255.102.2/32
```

```on:pe1
show ip route vrf cust-a 10.255.102.2/32
```

```on:ce1
show ip route 10.255.102.2/32
```

### What happened

`pe2` formed a `Full` OSPFv2 adjacency with `ce2` inside VRF `cust-a` (completely isolated from the global table and Intermediate System to Intermediate System (IS-IS) core), learned `10.255.102.2/32` as an intra-area OSPF route, and redistributed it into `router bgp 65000 vrf cust-a`. Because VRF `cust-a` already exports into MP-BGP VPNv4 with Route Target (RT) `65000:100`, `pe1` automatically imported `10.255.102.2/32` as a BGP VPNv4 route (`B>`) and advertised it to `ce1` over eBGP — proving that different sites of the same L3VPN can run completely different PE–CE protocols (eBGP at Site 1, OSPF at Site 2).

> **Think about it:** Suppose Customer A added a slow 10 Mbps private backdoor link directly between `ce1` and `ce2` in OSPF Area 0. Without an OSPF sham-link on the PEs, why would OSPF send all traffic over the slow backdoor link even if you raised the backdoor's OSPF cost to `65535`?

```quiz
question: "How does pe1 learn ce2's loopback 10.255.102.2/32?"
choices:
  - text: "Through OSPF across the core"
    why: "OSPF runs only between pe2 and ce2, inside the VRF; the core never carries it."
  - text: "As a VPNv4 route, after pe2 redistributes OSPF into BGP in VRF cust-a"
    correct: true
    why: "RFC 4577 treats the VPN backbone as a superbackbone; BGP VPNv4 carries the route between PEs."
  - text: "Through IS-IS, since the core runs IS-IS"
    why: "IS-IS carries only the provider's own routes in the global table."
```

```quiz
question: "On FRR, why do remote VPN routes appear in ce2's OSPF table as external routes (N E2 in `show ip ospf route`)?"
choices:
  - text: "Because ce2 is in Area 0"
    why: "Area 0 is fine; the route type depends on how the PE injects it."
  - text: "FRR doesn't implement OSPF Domain IDs, so redistributed BGP routes always become Type 5 External LSAs"
    correct: true
    why: "With matching Domain IDs, commercial PEs would regenerate them as Type 3 summary routes (O IA)."
  - text: "Because the routes came from eBGP at site 1"
    why: "They would be external on FRR whatever protocol site 1 used."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-pe-ce-ospf
```

## Security lens

- Running OSPF directly with a customer CE exposes the PE's `ospfd` control plane to Link-State Database (LSDB) flooding attacks: a misconfigured or malicious CE can originate thousands of Type 1/5 LSAs and trigger continuous Shortest Path First (SPF) recalculations inside VRF `cust-a`.
- Mutual redistribution without route-maps can leak unintended prefixes or cause routing feedback loops on dual-homed sites if `DN`-bit checks are bypassed or misconfigured.
- Notice it: `show ip ospf vrf cust-a database` shows LSA counts and originators, and `show ip ospf vrf cust-a neighbor` tracks adjacency state and flaps.
- Stop it: authenticate PE–CE OSPF links (RFC 5709 HMAC-SHA), apply `max-lsa` / prefix limits on the VRF OSPF process, and filter redistribution with explicit prefix-lists and route-maps.

## Further consideration

1. **DN-bit vs VPN Route Tag:** Why does RFC 4577 need *both* the `DN` bit (in LSA Options) and a VPN Route Tag (in Type 5 LSAs) to stop redistribution loops on dual-homed OSPF customer sites?
2. **PE–CE eBGP vs PE–CE OSPF:** Why do large carriers strongly prefer eBGP over OSPF for PE–CE peering whenever the customer's CE supports it?

## Reference

- [RFC 4577 §4.2](https://www.rfc-editor.org/rfc/rfc4577#section-4.2): OSPF as the Provider/Customer Edge Protocol for BGP/MPLS IP VPNs (superbackbone, Domain ID, DN bit, Sham-Links)
- [RFC 4576](https://www.rfc-editor.org/rfc/rfc4576): the DN bit in the LSA Options field
- [RFC 2328 §12.4](https://www.rfc-editor.org/rfc/rfc2328#section-12.4): router LSAs and AS-external LSAs
- [FRR 10.4 OSPF VRF documentation](https://docs.frrouting.org/en/latest/ospfd.html): `router ospf vrf <name>` and `redistribute bgp`
- [RFC 4577 §4.1, §4.2.4, §4.2.5, §4.2.7](https://www.rfc-editor.org/rfc/rfc4577#section-4.2.4): Domain IDs, Type 3 versus Type 5, the DN bit and route tags, sham links (Concepts, Going deeper)
- [RFC 2328 §16.4](https://www.rfc-editor.org/rfc/rfc2328#section-16.4): type 1 and type 2 external metrics (Following one route)
- [FRR OSPF documentation, `redistribute`](https://docs.frrouting.org/en/latest/ospfd.html): redistributed routes become Type 5 External LSAs (Following one route)
