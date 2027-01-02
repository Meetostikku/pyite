# PE–CE OSPF in a VRF

## Introduction

**The problem.** Picture a company whose offices have run Open Shortest Path First (OSPF) over leased lines for years. It now buys a Virtual Private Network (VPN) service instead. If the provider accepted only the Border Gateway Protocol (BGP), someone at every branch would have to learn a second routing protocol, and every branch router would have to support it. Request for Comments (RFC) 4577 gives those as the reasons for allowing OSPF on the link between the Provider Edge (PE) and Customer Edge (CE) routers, the PE–CE link, together with an easier move away from an old OSPF backbone ([RFC 4577 §1](https://www.rfc-editor.org/rfc/rfc4577.html#section-1)).

**Where it came from.** `mpls-reading-l3vpn-architecture` tells where the Layer 3 Virtual Private
Network (L3VPN) design came from. The OSPF variant has its own standard:
Eric Rosen, Peter Psenak and Padma Pillay-Esnault, all at Cisco, published RFC 4577 in June 2006 ([RFC 4577](https://www.rfc-editor.org/rfc/rfc4577.html)).

**Where this lab fits.** This is the sixth lab of the `mpls-l3vpn` series, after
`mpls-l3vpn-label-allocation`. One customer site switches from BGP to
OSPF toward its PE, and the provider carries its routes across the same core. The last lab of the
series, `mpls-l3vpn-pe-ce-isis-static`, does the same with Intermediate System to Intermediate
System (IS-IS) and static routes; the next one, `mpls-l3vpn-vrf-leaking`, shares routes between two
customer tables on one PE.

## Before you start

- `mpls-l3vpn-label-allocation`: Customer A's sites reach each other across `pe1`–`p1`–`pe2`, with per-nexthop labels on `pe2`.
- From the Open Shortest Path First (OSPF) lessons: areas, adjacencies, link-state advertisements and the shortest path calculation.

## Scenario

Not every enterprise site runs Border Gateway Protocol (BGP) on its Customer Edge (CE) router. Some sites run **Open Shortest Path First version 2 (OSPFv2)** toward the Provider Edge (PE) instead, and the standard for this case, Request for Comments (RFC) 4577, expects many Virtual Private Networks (VPNs) to use OSPF inside their sites ([RFC 4577 §1](https://www.rfc-editor.org/rfc/rfc4577.html#section-1)).

In this lab you give `ce2` a new loopback, `10.255.102.2/32`, that only OSPF advertises. You bring up OSPF between `pe2` and `ce2`, inside the Virtual Routing and Forwarding (VRF) instance `cust-a` (`router ospf vrf cust-a`). Then you redistribute between OSPF and BGP in both directions on `pe2`. Multiprotocol BGP (MP-BGP) carries the route as a VPN-IPv4 (VPNv4) route across the Multiprotocol Label Switching (MPLS) core, so `pe1` and `ce1` learn `10.255.102.2/32`.

| Node | Role | Loopback (`lo`) | PE–CE Interface (VRF `cust-a`) |
|------|------|-----------------|-------------------------------|
| `pe1` | PE 1 (Autonomous System (AS) 65000) | `10.255.0.1/32` | `eth2` `10.0.11.0/31` → `ce1` (eBGP) |
| `pe2` | PE 2 (AS 65000) | `10.255.0.3/32` | `eth2` `10.0.12.0/31` → `ce2` (OSPF Area 0) |
| `ce2` | Site 2 CE | `10.255.0.5/32`, `10.255.102.2/32` | `eth1` `10.0.12.1/31` → `pe2` (OSPF Area 0) |

## Concepts for this lab

For the full background on PE–CE routing protocols in Layer 3 Virtual Private Networks (L3VPNs), read `mpls-reading-l3vpn-architecture`. Everything you need for this lab is taught here.

### How PE–CE OSPF crosses an MP-BGP superbackbone

**What it costs.** The same section names the price: the provider's PE is now involved, "however peripherally", in the customer's own routing. In the lesson's own reading: with eBGP there is a clear border between two organizations. With OSPF the PE is a member of the customer's area, so it takes part in the customer's flooding and recalculates when the customer's network changes.

**The idea.** To the customer, the provider's network looks like one more piece of their OSPF network. This workbook calls the MPLS L3VPN core an **OSPF superbackbone**.

RFC 4577 describes the same thing without the name: the VPN backbone acts as "a sort of higher-level backbone" above Area 0 when the customer has Area 0 routers of its own ([RFC 4577 §4.1.4](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.1.4)). That extra level lets a customer's Area 0 be split into pieces during a migration, as long as each piece attaches to the VPN. Each PE runs an OSPF process for the VRF (`router ospf vrf cust-a`) that does three things:

1. It learns the CE's prefixes over OSPF.
2. It redistributes them into MP-BGP as VPNv4 routes (`redistribute ospf`).
3. It redistributes remote VPNv4 prefixes back into OSPF (`redistribute bgp`).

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

**What the RFC set out to fix.** Ordinary redistribution between BGP and OSPF already existed, so why a whole RFC? Because it turns every route from another site into an external one. The authors call that "undesirable": the customer's own offices would look the same as routes that really come from outside the company.

They wanted a customer to be able to swap an old private OSPF backbone for the VPN easily, one site at a time ([RFC 4577 §3](https://www.rfc-editor.org/rfc/rfc4577.html#section-3)). Keep that goal in mind when you read the output below. FRR does the ordinary redistribution, so in this lab you see the result the authors were trying to avoid.

### Following one route each way

**OSPF into BGP (`ce2`'s loopback).** `ce2` describes its interfaces in its **router LSA**, a Type 1 Link-State Advertisement (LSA). That includes the stub network `10.255.102.2/32`. `pe2` receives the LSA over their adjacency. It runs the Shortest Path First (SPF) calculation inside the `cust-a` OSPF process and installs `10.255.102.2/32` as an intra-area route (`O`). `redistribute ospf` copies it into BGP in `cust-a`. From there it is an ordinary VRF route. It is exported to VPNv4 with a Route Distinguisher (RD), a Route Target (RT) and a VPN label, and imported on `pe1`.

**BGP into OSPF (`ce1`'s Local Area Network (LAN)).** `192.168.1.0/24` arrives on `pe2` as a VPNv4 route and is imported into `cust-a`. `redistribute bgp` makes `pe2` an **Autonomous System Boundary Router (ASBR)** for the customer's OSPF. It originates a **Type 5 AS-External LSA** for the prefix. (The FRRouting (FRR) OSPF documentation: redistributed routes become Type 5 LSAs in areas that accept external routes.) `ce2`'s `show ip ospf route` lists it as `N E2 192.168.1.0/24`; Cisco writes `O E2`. That means external, metric type 2: a cost that doesn't grow inside OSPF (RFC 2328 §16.4).

**Why have a metric that doesn't grow?** OSPF assumes that getting between two autonomous systems costs far more than anything inside your own, so the internal part can be ignored. It also saves converting a foreign metric into OSPF's units ([RFC 2328 §2.3](https://www.rfc-editor.org/rfc/rfc2328.html)). The catch shows up at a site with two PEs. A lower type 2 cost wins however far away that PE is; the distance to each PE counts only when the two costs are equal.

RFC 4577 also makes type 2 the default for external VPN routes, but takes the value from the BGP route's metric attribute if there is one ([RFC 4577 §4.2.8.1](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.2.8.1)).

The adjacency itself is ordinary OSPF. With `ip ospf network point-to-point` on both ends there is no Designated Router election. The two routers go straight from `Init` through `ExStart`/`Exchange` (database description) and `Loading` (link-state requests) to `Full`.

<details class="deeper"><summary>Going deeper: the adjacency on the wire, and LSAs ce2 ignores</summary>

We captured `pe2`'s `eth2` (`tcpdump -nni eth2 -vvv proto 89`) while applying the solution. Once both sides had seen each other's Hello, the whole bring-up took about 3 milliseconds:

| Time | Source | Packet | What it carries |
|---|---|---|---|
| 0 s | `10.0.12.1` (`ce2`) | Hello | Router-ID 10.255.0.5, Hello 10 s, Dead 40 s, Mask /31, no neighbor yet |
| 10.008 s | `10.0.12.1` | Hello | Neighbor List: 10.255.0.3 (`ce2` has heard `pe2`) |
| +0.001 s | `10.0.12.0` (`pe2`) | Database Description | `DD Flags [Init, More, Master]`, `MTU: 9500`, empty: the ExStart bid |
| +0.001 s | `10.0.12.1` | Database Description | the same bid from `ce2`; the higher Router ID (10.255.0.5) wins Master |
| +0.001 s | both | Database Description | LSA headers: `pe2`'s router LSA and two Type 5s; `ce2`'s router LSA |
| +0.002 s | both | LS-Request, LS-Update | each asks for the LSAs it lacks and gets them |
| +1 s | both | LS-Ack | acknowledgments |

All packets go to `224.0.0.5` (AllSPFRouters) with Time to Live (TTL) 1 and Internet Protocol (IP) precedence `0xc0` (`tos 0xc0`). The Maximum Transmission Unit (MTU) field is checked on receipt: a mismatch would stop the pair in ExStart (RFC 2328 §10.6).

The capture also shows something easy to miss. `pe2`'s first LS-Update carried Type 5 LSAs for `10.255.0.5/32` and `192.168.2.0/24`: **`ce2`'s own prefixes**. `pe2` learned them from `ce2` over eBGP, and `redistribute bgp` turns every BGP route in the VRF into a Type 5.

Their Forward Address is `10.0.12.1`, `ce2`'s own interface. FRR fills in the BGP next hop whenever it lies on an OSPF-enabled network (`ospf_external_lsa_nexthop_get()` in `ospf_lsa.c`). OSPF has this field to save a detour: if the real exit is another router on the same network, traffic can go straight there instead of through the advertising router ([RFC 2328 §2.3](https://www.rfc-editor.org/rfc/rfc2328.html)). RFC 4577 says a PE sets it to 0 ([RFC 4577 §4.2.8](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.2.8)), so this is one more place where FRR behaves as a plain OSPF router and not as an RFC 4577 PE.

`ce2` then drops them from its calculation. FRR's `ospf_ase.c` skips any external LSA whose forwarding address is one of the router's own addresses ("Forwarding address is our router address"). That is why `ce2`'s external table lists only `10.255.0.4/32` and `192.168.1.0/24`, the routes from site 1. A real site with redistribution in both directions needs a route map on `redistribute bgp`, so a PE does not hand a site its own routes back.

</details>

```show
title: OSPF between pe2 and ce2
text: Live. Hellos every 10 seconds on eth2 once Task 1 is in; LS Updates and acknowledgments cross when an LSA changes, such as when you add the loopback or the redistribution.
live:
  link: pe2:eth2
  filter: proto 89
  match: "Hello|LS Update|LS Acknowledge"
  label: OSPF
  color: "#1c7ed6"
```

### Loop prevention for dual-homed sites

**The problem.** A site connected to two PEs ("dual-homed") could loop routes. One PE puts a VPN route into the site's OSPF; the site floods it to the second PE; the second PE redistributes it back into MP-BGP.

**Why the protocols don't catch it themselves.** BGP spots its own loops from the AS path, but that path is gone once the route has been turned into an OSPF LSA. Nothing in the LSA tells the second PE that the prefix came from another PE and not from a router at the site. RFC 4576 describes exactly this loss of information as the cause ([RFC 4576 §3](https://www.rfc-editor.org/rfc/rfc4576.html#section-3)). The cure is to put one small fact back into the LSA: "a PE has already handled this".

RFC 4577 §4.2.5 (with RFC 4576) defines two checks against this:

- **Down (`DN`) bit** in the OSPF LSA Options field. A PE sets it when it injects a VPNv4 route into OSPF as a Type 3 or Type 5 LSA. Any other PE ignores LSAs with `DN=1` (§4.2.5.1, §4.2.6).
- **VPN Route Tag.** A route tag value the PEs of one VPN agree on, written into every Type 5 LSA a PE originates. A PE that receives a Type 5 carrying that tag from a CE must not use it. So a route one PE put into the site can't be carried back into BGP by another PE (§4.2.5.2). The tag exists for older PEs that set no `DN` bit, and the RFC makes it on by default.

**Why wasn't the tag enough?** Only external LSAs have a tag field. RFC 4577 also wants a PE to send Type 3 summary LSAs, and those have nowhere to put one. So the designers took the high-order bit of the LSA Options field, which had been unused, and gave it this one meaning ([RFC 4576 §3–§4](https://www.rfc-editor.org/rfc/rfc4576.html#section-3)). RFC 4577 requires the tag value to be configurable and distinct from the customer's own tags ([RFC 4577 §4.2.5.2](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.2.5.2)). The lesson's own comparison is that the bit needs no such agreement.

**What neither check covers.** Both marks live only as long as the route stays in OSPF. If the site passes it through another protocol, such as the Routing Information Protocol (RIP), and back again, the marks are lost and the loop is possible once more. The RFC asks for "extreme care" with that kind of mutual redistribution ([RFC 4577 §4.2.5.3](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.2.5.3)).

The tag has a computed default when the backbone's AS number fits in two bytes: the top four bits `1101` (Automatic, Complete, path length 1), twelve zero bits, then the AS number. For this lab's AS 65000 (`0xFDE8`) that is `0xD000FDE8`, or 3489725928. A four-byte AS number has no default: the tag must be configured (§4.2.5.2).

FRR in this lab sets neither. After Task 1, `show ip ospf database external 192.168.1.0` on `ce2` shows `Options: 0x2` (only the E bit, so `DN=0`), and `show ip ospf route` shows `tag: 0`.

FRR 10.4's source agrees: `ospfd.h` defines `OSPF_OPTION_DN 0x80`, but no other file in `ospfd/` uses it. So FRR neither sets the bit on the LSAs it sends nor checks it on LSAs it receives. In this lab that does no harm, because site 2 has only one PE. At a dual-homed site on FRR, neither check would be there, and route maps on the redistribution would have to do the job.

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

FRR 10.4 supports `router ospf vrf <name>` and redistribution with BGP in both directions. It does **not** implement RFC 4577 **OSPF Domain IDs** or **OSPF Sham-Links** (verified on FRR 10.4.1):

- **What the Domain ID does:** RFC 4577 carries a route's OSPF origin across the core in BGP extended communities: the **OSPF Domain Identifier** (which OSPF "domain" an OSPF instance belongs to), the **OSPF Route Type** (area and LSA type it came from) and the **OSPF Router ID**. When the receiving PE sees the same Domain ID as its own, it knows both sites are one OSPF network and can rebuild the route as inter-area instead of external.
- **What those communities look like (RFC 4577 §4.2.6):** each is an 8-byte BGP extended community, a 2-byte type then 6 bytes of value.
  - The Domain Identifier uses type `0x0005`, `0x0105` or `0x0205` (older `0x8005` is accepted as `0x0005`); all-zero value bytes mean the null domain, which is the default when none is configured (§4.2.4).
  - The Route Type uses `0x0306` (older `0x8000`): 4 bytes of area number (0 for externals), 1 byte of route type (1 or 2 intra-area, 3 inter-area, 5 external, 7 Not-So-Stubby Area (NSSA)) and 1 byte of options (lowest bit set = type 2 external metric).
  - The Router ID uses `0x0107` and carries the PE's OSPF Router ID in its first 4 bytes.
- **The metric, and what FRR sends:** The RFC also says the Multi-Exit Discriminator (MED) SHOULD be the OSPF distance plus 1. FRR 10.4 sends none of the three communities and copies the cost unchanged: `pe1` sees only `RT:65000:100` and `metric 10` for a route whose OSPF cost on `pe2` is 10.
- **No Domain ID:** RFC 4577 (§4.1, §4.2.4) says that when the Domain IDs match, the egress PE should generally advertise the route to its CE as an inter-area route in a **Type 3 Summary LSA** (`O IA`). Implementations that support Domain IDs do this; the FRR 10.4 OSPF documentation has no Domain ID setting. Without Domain ID support in FRR, redistributed BGP routes always enter OSPF as **Type 5 External LSAs** (`O E2`).
- **No Sham-Link:** Suppose a customer has a slow **backdoor link** directly connecting Site 1 and Site 2 in Area 0. OSPF's route-preference rule (`Intra-Area > Inter-Area > External`) always prefers the intra-area backdoor link over the MPLS VPN's Type 3/5 routes, even if the backdoor has a terrible metric.

  An **OSPF Sham-Link** (RFC 4577 §4.2.7), where an implementation supports it, fixes this. It builds an unnumbered point-to-point OSPF adjacency across the MPLS core between two endpoint addresses, one in each PE's VRF. They are 32-bit addresses from the customer's address space, not the provider's own loopbacks. So the MPLS path becomes Intra-Area and wins by metric.

  On FRR you cannot build a sham-link. You must avoid OSPF Area 0 backdoor links, or run eBGP PE–CE instead.

</details>

## Part 1 — PE–CE OSPF in a VRF

You will advertise a new loopback, `10.255.102.2/32`, on `ce2`, into OSPF Area 0 only (not BGP). You bring up `router ospf vrf cust-a` on `pe2`, and redistribute OSPF ↔ BGP on `pe2`. Then `pe1` and `ce1` learn `10.255.102.2/32` across the core.

```show
title: PE–CE OSPF in VRF cust-a redistributed into MP-BGP VPNv4
text: Step through ce2's new loopback 10.255.102.2/32 traveling from OSPF on site 2 to BGP on site 1, after Task 1.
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

**Predict:** The card shows the route's path. Now think about its cost. `ce2`'s loopback costs 0 in OSPF, and the `pe2–ce2` link costs 10. What metric do you expect on the BGP route for `10.255.102.2/32` that `pe1` receives? And in the other direction: what cost will `ce2` give `192.168.1.0/24`, a route `pe2` puts into OSPF from BGP?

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-ospf-pe-and-ce-support.html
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

### Reading the results, one route each way

Here is the OSPF-into-BGP chain in this lab after Task 1. First, `ce2`'s router LSA, as `show ip ospf database router 10.255.0.5` prints it (trimmed to the links):

```text
    Link connected to: another Router (point-to-point)
     (Link ID) Neighboring Router ID: 10.255.0.3
     (Link Data) Router Interface address: 10.0.12.1
       TOS 0 Metric: 10
    Link connected to: Stub Network
     (Link ID) Net: 10.0.12.0
     (Link Data) Network Mask: 255.255.255.254
       TOS 0 Metric: 10
    Link connected to: Stub Network
     (Link ID) Net: 10.255.102.2
     (Link Data) Network Mask: 255.255.255.255
       TOS 0 Metric: 0
```

`pe2` adds its own link cost (10) to the loopback's stub cost (0) and installs `O>* 10.255.102.2/32 [110/10] via 10.0.12.1, eth2`. The BGP copy keeps that cost as its Multi-Exit Discriminator (MED), and it is what `pe1` receives (`show bgp ipv4 vpn 10.255.102.2/32` on `pe1`):

```text
BGP routing table entry for 10.255.0.3:100:10.255.102.2/32, version 3
  Local
    10.255.0.3 (metric 30) from 10.255.0.3 (10.255.0.3)
      Origin incomplete, metric 10, localpref 100, valid, internal, best (First path received)
      Extended Community: RT:65000:100
      Remote label: 145
```

Read it field by field:

| Field | Meaning |
|---|---|
| `10.255.0.3:100:` | the RD in front of the prefix |
| `Origin incomplete` | a redistributed route (BGP's `?` origin) |
| `metric 10` | the MED, copied from the OSPF cost |
| `RT:65000:100` | the only extended community: nothing in the route says it came from OSPF |
| `Remote label: 145` | the VPN label `pe2` allocated |

The fold "FRR implementation notes" under Concepts shows what RFC 4577 would add to this route. Because of the label, `pe1`'s Forwarding Information Base (FIB) entry pushes two labels, `label 17/145`. 17 is the Label Distribution Protocol (LDP) label that carries the packet across `p1` to `pe2`; 145 tells `pe2` what to do with it.

It is 145, not the per-VRF 144, because `pe2` is still in the per-nexthop mode from `mpls-l3vpn-label-allocation`. This route's next hop is `ce2` (`10.0.12.1`): `show mpls table` on `pe2` lists `145  BGP  10.0.12.1`. `mpls-l3vpn-rd-rt-labels` explains why the numbers start at 144. Label numbers are from our runs in series order; yours may differ.

In the other direction, `ce1`'s LAN went into OSPF as a Type 5 LSA. Here it is, from `show ip ospf database external 192.168.1.0` on `ce2`:

```text
  Options: 0x2  : *|-|-|-|-|-|E|-
  LS Type: AS-external-LSA
  Link State ID: 192.168.1.0 (External Network Number)
  Advertising Router: 10.255.0.3
  Network Mask: /24
        Metric Type: 2 (Larger than any link state path)
        Metric: 20
        Forward Address: 0.0.0.0
        External Route Tag: 0
```

Three things to notice:

- **Metric 20, type 2** is FRR's default for redistributed routes (`DEFAULT_DEFAULT_METRIC 20` and `EXTERNAL_METRIC_TYPE_2` in FRR's `ospf_lsa.h`). `ce2` lists the route as `[10/20]`: the cost to reach the ASBR `pe2`, then the external metric. It compares type 2 routes on the second number only.
- **Forward Address 0.0.0.0** means "send the traffic to the advertising router itself".
- **Options `0x2`** is only the E bit. The `DN` bit (`0x80`) is clear, and the route tag is 0.

**`ce2` ends up with two routes for `192.168.1.0/24`.** In this lab `pe2` and `ce2` also keep the eBGP session from the earlier steps. So `ce2` hears `ce1`'s LAN twice: once over eBGP from `pe2`, once as the OSPF external. `show ip route 192.168.1.0/24` on `ce2` lists both. The eBGP one wins on administrative distance, 20 against OSPF's 110:

```text
Routing entry for 192.168.1.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.0.12.0, via eth1, weight 1

Routing entry for 192.168.1.0/24
  Known via "ospf", distance 110, metric 20
    10.0.12.0, via eth1, weight 1
```

Both point at the same next hop, so the traffic goes the same way. A real OSPF-only site has no eBGP session and uses the OSPF route; here the OSPF copy waits as a backup.

### What happened

`pe2` formed a `Full` OSPFv2 adjacency with `ce2` inside VRF `cust-a`. It is completely isolated from the global table and the Intermediate System to Intermediate System (IS-IS) core. `pe2` learned `10.255.102.2/32` as an intra-area OSPF route and redistributed it into `router bgp 65000 vrf cust-a`.

VRF `cust-a` already exports into VPNv4 with RT `65000:100`. So `pe1` imported `10.255.102.2/32` as a BGP VPNv4 route (`B>`) and advertised it to `ce1` over eBGP. Different sites of the same L3VPN can run completely different PE–CE protocols: eBGP at Site 1, OSPF at Site 2.

> **Think about it:** Suppose Customer A added a slow 10 Mbps private backdoor link directly between `ce1` and `ce2` in OSPF Area 0. Without an OSPF sham-link on the PEs, why would OSPF send all traffic over the slow backdoor link even if you raised the backdoor's OSPF cost to `65535`?

```quiz
question: "How does pe1 learn ce2's loopback 10.255.102.2/32?"
choices:
  - text: "Through OSPF across the core"
    why: "OSPF runs only between pe2 and ce2, inside the VRF; the core never carries it."
  - text: "As a VPNv4 route, after pe2 redistributes OSPF into BGP in VRF cust-a"
    correct: true
    why: "The VPN backbone acts as a higher-level backbone above Area 0 (RFC 4577 §4.1.4), and BGP VPNv4 carries the route between PEs."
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
    why: "A PE that supports Domain IDs sends a route from the same domain as a Type 3 summary (O IA), unless the route was already external at the other site."
  - text: "Because the routes came from eBGP at site 1"
    why: "They would be external on FRR whatever protocol site 1 used."
```

## Summary

- A PE can run OSPF with a customer site inside the customer's VRF, so the site's staff and routers need no BGP. In exchange, the PE takes part in the customer's internal routing.
- Routes cross by redistribution in both directions: OSPF routes go into the VRF's BGP table and out as VPNv4, and remote VPN routes go back into OSPF.
- Redistribution into OSPF makes the PE an Autonomous System Boundary Router (ASBR), which announces remote routes in Type 5 LSAs with a type 2 metric by default.
- RFC 4577 carries OSPF details across the core so that a route from another site can stay an inter-area route. FRR 10.4 doesn't implement this, so remote routes are always external.
- At a site with two PEs, a route could loop back into the VPN. The Down bit and the VPN Route Tag mark routes that a PE has already handled.
- FRR 10.4 neither sets nor checks the Down bit, so a site with two PEs needs route maps on the redistribution.
- You brought up OSPF between one PE and its customer router, and a loopback that only OSPF advertised reached the other site over external BGP.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Superbackbone | This workbook's name for the VPN core seen from OSPF, a level above Area 0 | How PE–CE OSPF crosses an MP-BGP superbackbone |
| Router Link-State Advertisement (LSA, Type 1) | A router's description of its own interfaces, including stub networks | Following one route each way |
| Autonomous System Boundary Router (ASBR) | The router that brings outside routes into OSPF; here the PE | Following one route each way |
| Type 5 LSA | The Link-State Advertisement that carries an external route in OSPF | Following one route each way |
| Type 2 metric | An external cost that doesn't grow inside OSPF | Following one route each way |
| Down (DN) bit | A mark in the LSA that says a PE has already put this route into OSPF | Loop prevention for dual-homed sites |
| VPN Route Tag | A tag in Type 5 LSAs with the same purpose, for PEs that set no Down bit | Loop prevention for dual-homed sites |
| Dual-homed site | A site connected to two PEs | Loop prevention for dual-homed sites |
| Domain Identifier | A community that says which OSPF domain a route came from | Loop prevention for dual-homed sites |
| Sham link | An OSPF adjacency across the core that makes the VPN path an intra-area one | Loop prevention for dual-homed sites |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-pe-ce-ospf
```

## Security lens

- Running OSPF directly with a customer CE exposes the PE's `ospfd` to flooding of its Link-State Database (LSDB). A misconfigured or malicious CE can originate thousands of Type 1/5 LSAs and trigger continuous SPF recalculations inside VRF `cust-a`.
- Mutual redistribution without route-maps can leak unintended prefixes or cause routing feedback loops on dual-homed sites if `DN`-bit checks are bypassed or misconfigured.
- Notice it: `show ip ospf vrf cust-a database` shows LSA counts and originators, and `show ip ospf vrf cust-a neighbor` tracks adjacency state and flaps.
- Stop it: authenticate PE–CE OSPF links. RFC 4577 §6 says cryptographic authentication SHOULD be used between PE and CE, and MUST be implemented on each PE; RFC 5709 adds HMAC-SHA. Filter redistribution in both directions with explicit prefix-lists and route-maps. Some vendors also offer an LSA-count limit per OSPF process, such as Cisco's max-lsa command ([Cisco OSPF link-state database overload protection](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/configuration/xe-2/iro-xe-2-book/iro-lk-state-db.html)). FRR 10.4's `ospfd` has none (there is no `max-lsa` command in its source), so on FRR the filters are the guard.

## Further consideration

1. **DN-bit vs VPN Route Tag:** Why does RFC 4577 need *both* the `DN` bit (in LSA Options) and a VPN Route Tag (in Type 5 LSAs) to stop redistribution loops on dual-homed OSPF customer sites?
2. **PE–CE eBGP vs PE–CE OSPF:** What are the trade-offs of eBGP and OSPF for PE–CE peering? RFC 4577 §1 lists the advantages and the one disadvantage of OSPF.

## Reference

- [RFC 4577](https://www.rfc-editor.org/rfc/rfc4577.html), OSPF as the Provider/Customer Edge Protocol for BGP/MPLS IP VPNs: [§4.2](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.2) the PE procedures in detail; [§1](https://www.rfc-editor.org/rfc/rfc4577.html#section-1) and [§3](https://www.rfc-editor.org/rfc/rfc4577.html#section-3) why OSPF on the PE–CE link, its cost and the requirements; [§4.1.4](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.1.4) the VPN as a higher-level backbone; §4.1, [§4.2.4](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.2.4) and §4.2.7 Domain IDs, Type 3 versus Type 5, sham links (Concepts, Going deeper); §4.2.5, §4.2.5.2, [§4.2.6](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.2.6) and §4.2.8.1 the DN bit, the VPN Route Tag format and default, the extended community encodings and MED, Type 5 rules; [§4.2.5.3](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.2.5.3) loops through a third protocol; [§4.2.8](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.2.8) the forwarding address and the default external metric; §6 PE–CE authentication
- [Cisco IOS XE, OSPF Link-State Database Overload Protection](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/configuration/xe-2/iro-xe-2-book/iro-lk-state-db.html): the max-lsa command
- [RFC 5709](https://www.rfc-editor.org/rfc/rfc5709.html): OSPFv2 HMAC-SHA Cryptographic Authentication
- [RFC 4576](https://www.rfc-editor.org/rfc/rfc4576.html): the DN bit in the LSA Options field; [§3–§4](https://www.rfc-editor.org/rfc/rfc4576.html#section-3) the information lost between BGP and OSPF, and why a tag was not enough
- [RFC 2328](https://www.rfc-editor.org/rfc/rfc2328.html), OSPF version 2: [§2.3](https://www.rfc-editor.org/rfc/rfc2328.html) the reasoning behind type 2 metrics and the forwarding address; [§12.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-12.4) router LSAs and AS-external LSAs; [§16.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-16.4) type 1 and type 2 external metrics (Following one route); [§10.6, §10.8](https://www.rfc-editor.org/rfc/rfc2328.html#section-10.6) Database Description exchange, Master/Slave by Router ID, the Interface MTU check
- [FRR 10.4 OSPF documentation](https://docs.frrouting.org/en/latest/ospfd.html): `router ospf vrf <name>`, and `redistribute bgp` (redistributed routes become Type 5 External LSAs; Following one route)
- [FRR stable/10.4 source, `ospfd/`](https://github.com/FRRouting/frr/tree/stable/10.4/ospfd): `ospf_lsa.h` (default external metric 20, type 2), `ospf_lsa.c` `ospf_external_lsa_nexthop_get()` (forward address), `ospf_ase.c` `ospf_ase_forward_address_check()` (own-address forward ignored), `ospfd.h` `OSPF_OPTION_DN` (defined, unused)
- Live output from this lab (FRR 10.4.1): `show ip ospf database router` and `external` on `ce2`, `show bgp ipv4 vpn` on `pe1`, `show ip route` on `ce2`, and a `tcpdump` of `pe2:eth2` during Task 1
