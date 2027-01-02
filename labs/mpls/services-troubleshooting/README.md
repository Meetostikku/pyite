# MPLS services troubleshooting

## Introduction

**What this lab is.** A customer's Multiprotocol Label Switching (MPLS) Layer 3 Virtual Private Network (L3VPN) is not one protocol but a chain of them. Labels in the core, VPN routes between the providers, a routing protocol on the customer's link and the policy that shares routes between customer tables all have to work together before one packet gets through. Troubleshooting such a service means following that chain until you find the link that doesn't hold.

**Where the practice comes from.** The operators who ran the first large MPLS networks wrote down what they needed from their tools. Their requirements, Request for Comments (RFC) 4377 of February 2006, were gathered from network operators with extensive experience of deploying MPLS, and one of the goals is to detect defects before the customers do ([RFC 4377](https://www.rfc-editor.org/rfc/rfc4377.html#section-4.1)). The tools that grew out of it are in `mpls-reading-mpls-oam-and-bgp-pic`.

**Where this lab fits.** This is the last lab of the MPLS module. It brings four earlier labs together, `mpls-ldp-label-filtering`, `mpls-l3vpn-pe-ce-ospf`, `mpls-l3vpn-vrf-leaking` and `mpls-inter-as-option-b`, on one network that spans two providers. Like `mpls-troubleshooting`, it gives you tickets, not answers: the causes are yours to find.

## Before you start

This lab brings four earlier ones together: label policies in the core (`mpls-ldp-label-filtering`), a customer link that runs a link-state protocol (`mpls-l3vpn-pe-ce-ospf`), routes shared between two customer tables on one router (`mpls-l3vpn-vrf-leaking`), and customer routes passed between two providers (`mpls-inter-as-option-b`). Finish those first. You should be comfortable with these, all on FRRouting (FRR):

- Label Distribution Protocol (LDP) label policies;
- Inter-Autonomous System (Inter-AS) Option B forwarding of Multiprotocol Border Gateway Protocol (MP-BGP) VPN-IPv4 (VPNv4) routes;
- Open Shortest Path First version 2 (OSPFv2) inside a Linux Virtual Routing and Forwarding (VRF) instance;
- local VRF route leaking.

## Scenario

You are the on-call service-provider engineer for a Multiprotocol Label Switching (MPLS) Layer 3 Virtual Private Network (L3VPN) that spans two providers. **Autonomous System (AS) 65001** (`pe1` — `asbr1`) and **AS 65002** (`asbr2` — `p2` — `pe2`) interconnect using **Inter-AS Option B** (Request for Comments (RFC) 4364 §10(b)). That is a single external Border Gateway Protocol (eBGP) VPNv4 session between `asbr1` and `asbr2`, with no customer VRFs on either Autonomous System Boundary Router (ASBR).

Inside each provider, Intermediate System to Intermediate System (IS-IS) Level 2 and LDP build Label Switched Paths (LSPs) between `/32` loopbacks.

- **Customer A** (`vrf cust-a`) spans both providers. Site 1 (`h1`, `192.168.1.10/24`) connects directly to `pe1`. Site 2 (`h2`, `192.168.2.10/24`) sits behind the Customer Edge (CE) router `ce2`, which peers with `pe2` over OSPFv2 Area 0.
- **Customer B** (`vrf cust-b`, `h3`) is local to `pe1`. It reaches a **Shared Services** subnet (`vrf shared`, `h4`) on `pe1` itself, through local VRF route leaking.

A change window touched LDP filtering, the Option B border, Customer A's Site 2 handoff, and `pe1`'s shared-services policy. Afterwards, four trouble tickets landed in your queue:

1. **Ticket 1 (AS 65002 underlay LSP):** Telemetry on `asbr2` flags that its route to `pe2`'s loopback (`10.255.0.6/32`) has no MPLS transport label, even though IS-IS and LDP sessions across AS 65002 are up. Restore the transport LSP from `asbr2` through `p2` to `pe2`.
2. **Ticket 2 (Inter-AS Option B data plane):** Customer A VPNv4 routes appear on both `pe1` and `pe2` across the Option B border, yet `h1` (`192.168.1.10`) cannot ping `pe2`'s `cust-a` interface (`10.0.12.0`). Restore inter-AS Option B forwarding across `asbr1`–`asbr2`.
3. **Ticket 3 (Customer A Site 2 reachability):** Once the inter-AS path to `pe2` works, `h1` (`192.168.1.10`) still cannot reach `h2` (`192.168.2.10`) behind `ce2`, even though `pe2` and `ce2` report a `Full` OSPFv2 adjacency. Restore end-to-end Customer A reachability.
4. **Ticket 4 (Local shared-services outage):** On `pe1`, Customer B (`h3`, `172.16.10.10`) cannot reach Shared Services (`h4`, `172.16.100.10`), even though `h3`'s packets leave `pe1` toward VRF `shared`. Restore bidirectional local VRF reachability on `pe1`.

As in a real incident or an expert practical exam, **no root causes are given**. Work layer by layer: the underlay LSP first, then the inter-AS forwarding plane, then Provider Edge–Customer Edge (PE–CE) routing, then local VRF policy.

| Node | Role | Loopback (`lo`) | Interfaces |
|------|------|-----------------|------------|
| `h1` | Customer A Site 1 | — | `eth1` 192.168.1.10/24 → `pe1` (`cust-a`) |
| `h3` | Customer B | — | `eth1` 172.16.10.10/24 → `pe1` (`cust-b`) |
| `h4` | Shared Services | — | `eth1` 172.16.100.10/24 → `pe1` (`shared`) |
| `pe1` | PE 1 (AS 65001) | 10.255.0.1/32 | `eth1` 10.0.1.0/31 → `asbr1`, `eth2` 192.168.1.1/24 (`cust-a`), `eth3` 172.16.10.1/24 (`cust-b`), `eth4` 172.16.100.1/24 (`shared`) |
| `asbr1` | ASBR 1 (AS 65001) | 10.255.0.3/32 | `eth1` 10.0.1.1/31 → `pe1`, `eth2` 10.0.3.0/31 → `asbr2` |
| `asbr2` | ASBR 2 (AS 65002) | 10.255.0.4/32 | `eth1` 10.0.4.0/31 → `p2`, `eth2` 10.0.3.1/31 → `asbr1` |
| `p2` | Core Label Switching Router (LSR) (AS 65002) | 10.255.0.5/32 | `eth1` 10.0.4.1/31 → `asbr2`, `eth2` 10.0.5.0/31 → `pe2` |
| `pe2` | PE 2 (AS 65002) | 10.255.0.6/32 | `eth1` 10.0.5.1/31 → `p2`, `eth2` 10.0.12.0/31 → `ce2` (`cust-a`) |
| `ce2` | Customer A Site 2 CE | 10.255.102.2/32 | `eth1` 10.0.12.1/31 → `pe2`, `eth2` 192.168.2.1/24 → `h2` |
| `h2` | Customer A Site 2 | — | `eth1` 192.168.2.10/24 → `ce2` |

Connect with `labctl connect mpls-services-troubleshooting pe1`, or click any node in the topology.

## Concepts for this lab

Each ticket in this lab sits at a different boundary of an MPLS service. Before you touch any router, review the four mechanisms, and what each one needs in the control plane and the data plane.

The lesson's own way to tie the four together: each boundary is a place where one protocol hands its knowledge to another (a loopback route to LDP, a VPN route to the label table, OSPF to BGP, one VRF to another). Every protocol reports its own health honestly, but none reports on the handover. So at each boundary ask what should have been handed over, and look for it on the other side.

### 1. LDP Ordered Control and label filtering (RFC 5036)

An MPLS transport LSP works like a relay race in which each runner hands a ticket *upstream*, from the egress toward the ingress. Under **LDP Ordered Control** (RFC 5036 §2.6.1), a transit LSR such as `p2` advertises a label for `pe2`'s `/32` loopback only after it receives a label mapping for it from downstream, from `pe2`. That mapping is normally `imp-null`, label `3`, for Penultimate Hop Popping (PHP).

**Why wait?** The alternative, Independent Control, lets every LSR advertise a label as soon as it is ready to. RFC 5036 points out the consequence: a router can hand out a label before it has one from downstream ([RFC 5036 §2.6.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.1)). The lesson's own reasoning: a neighbor could then send labeled packets into an LSP that is not finished. With Ordered Control, holding a label for a loopback means that the routers downstream had theirs first. The cost is that nobody upstream has a label until the whole chain has answered.

Service providers routinely filter LDP, so that core Label Forwarding Information Bases (LFIBs) carry only the `/32` PE and ASBR loopbacks rather than every `/31` transit link. VPN traffic only ever heads for a PE or ASBR, so labels for the links between routers use up table space without carrying it. The LDP standard doesn't define such filters; they are a feature of the router's software. There are two separate ones:

- **Allocation filtering** decides which prefixes receive a local label in the Label Information Base (LIB) at all.
- **Advertisement filtering** keeps the local label in the LIB but restricts which prefixes are advertised to which LDP peers using an Access Control List (ACL).

Filters act per prefix, not per session. An LDP session can be `OPERATIONAL` while one Forwarding Equivalence Class (FEC) is missing from it. Under Ordered Control, a binding missing at any hop stalls the LSP for that FEC all the way back to the ingress router. The ingress keeps the Interior Gateway Protocol (IGP) route in its Routing Information Base (RIB), but with no MPLS label.

### 2. Inter-AS Option B label switching (RFC 4364 §10(b) & RFC 8277)

In Inter-AS Option B, `asbr1` and `asbr2` exchange VPNv4 routes directly, over a single eBGP session in the global table, with no customer VRFs on either border router. A VPN label means something only to the router that allocated it.

So when a router changes the Border Gateway Protocol (BGP) next hop on a labeled route, the label it advertises must be one that is bound to the prefix at the *new* next hop, which is itself ([RFC 8277 §3.2.2](https://www.rfc-editor.org/rfc/rfc8277.html#section-3.2.2)). In practice the ASBR allocates a local label. It then needs an LFIB swap entry from that label to the old next hop and old label.

**Why build it this way?** RFC 4364 lists three ways to join two providers, in order of increasing scalability, and Option B is the middle one. Option A gives each customer its own interface and VRF on the border, which "just works" but grows with every customer. Option B replaces all of that with one BGP session ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)).

The ASBR pays by holding the VPN routes and their labels, and the two providers pay in trust. The RFC allows this session only as part of a trusted arrangement, and says an ASBR should never accept a labeled packet from an eBGP peer unless it gave that peer the label.

```figure
type: labels
title: "Customer A packet crossing the Option B border, hop by hop"
note: "Label stack entries from RFC 3032 §2.1. Label numbers are from one run of this lab; yours may differ."
payload: IPv4
hops:
  - {at: "pe1 → asbr1", labels: [{label: 145, name: "asbr1 VPN"}], payload: "192.168.1.10 → 192.168.2.10"}
  - {at: "asbr1 → asbr2", labels: [{label: 145, name: "asbr2 VPN"}], payload: "192.168.1.10 → 192.168.2.10"}
  - {at: "asbr2 → p2", labels: [{label: 17, name: "LDP to pe2"}, {label: 80, name: "pe2 VPN"}], payload: "192.168.1.10 → 192.168.2.10"}
  - {at: "p2 → pe2", labels: [{label: 80, name: "pe2 VPN"}], payload: "192.168.1.10 → 192.168.2.10"}
  - {at: "pe2 → ce2", labels: [], payload: "192.168.1.10 → 192.168.2.10"}
```

This matters for troubleshooting: **BGP control-plane routes and the MPLS data-plane LFIB can diverge on an Option B ASBR**. `show bgp ipv4 vpn` can look completely healthy on every router while customer packets silently drop at an ASBR. So on an Option B border, check the data plane (`show mpls table`, the kernel's MPLS settings) as well as BGP.

### 3. PE–CE OSPFv2 redistribution inside a VRF (RFC 4577)

When a customer site connects to a PE with OSPFv2 instead of eBGP, the PE runs an OSPF instance for that VRF, next to its BGP instance for the VRF. The two routing protocols do not share prefixes on their own. Routes must cross the boundary in **both** directions:

- **Site-to-core (OSPF → BGP):** Customer prefixes learned from the CE enter MP-BGP VPNv4 and propagate across the provider backbone.
- **Core-to-site (BGP → OSPF):** Remote VPN prefixes imported into the PE's VRF are injected into OSPF, so the CE learns how to reach remote sites. They go in as Type 3 Summary or Type 5 External Link-State Advertisements (LSAs) ([RFC 4577 §4.2.8](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.2.8)).

Why accept that extra work? RFC 4577 lists the gains: the customer's staff need to know only OSPF, their routers need to support only OSPF, and moving from an older OSPF backbone is easier. The price is that the provider's PE becomes part of the customer's internal routing ([RFC 4577 §1](https://www.rfc-editor.org/rfc/rfc4577.html#section-1)). The lesson's own comparison: with eBGP on the handoff there is one protocol from end to end; with OSPF there are two, and a translation between them.

An adjacency is only the transport for routes: `Full` says the two routers agree on their databases, not that the database holds what each site needs.

### 4. Local VRF route leaking on a single PE

Sometimes two VRFs on the same PE need to talk without crossing an MPLS core, such as a customer VRF and a shared-services VRF. FRR can leak routes between their VRF BGP tables. You configure no MPLS labels, Route Distinguishers (RDs) or Route Targets (RTs). FRR still uses an RD and an RT inside the router: the leak passes through its VPN table, and it derives both values itself ([FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html)). The gain is a short configuration. The limit is that it works only between VRFs on one router.

Just like RT-based extranets, local VRF leaking is **one-way by default**. Importing VRF B into VRF A installs B's routes in A, but does not install A's routes in B. Traffic between two VRFs needs a route in each direction, so always look at both tables.

### Reading the diagnostic output in this lab

Each command below answers one question. The last column lists what a problem can look like there; a lab can break in any of these places, or in none.

| Command | What healthy output shows | What a problem can look like |
|---|---|---|
| `show mpls table` | On an Option B ASBR, both `LDP` entries (underlay transport) and `BGP` entries (inter-AS VPN label swaps, including two-label stacks `outer/inner` toward an interior P router) | Entries missing for some or all of the VPN labels the ASBR advertised |
| `show ip ospf vrf <name> neighbor` | The CE in state `Full` | A neighbor stuck before `Full`, for example in `ExStart`: one cause is an interface Maximum Transmission Unit (MTU) mismatch, because a router rejects Database Description packets that announce a larger MTU than it can receive (RFC 2328 §10.6) |
| `show mpls ldp ipv4 binding` | Each FEC, the advertising peer (`Nexthop`), `Local Label`, `Remote Label`, and whether the binding is `In Use` | A `Remote Label` of `-` on a transit LSR: the downstream peer never advertised a label for that FEC |
| `show bgp ipv4 vpn summary` | Each VPNv4 session `Established`, with a prefix count | `Active` or `Idle` in place of the count: the session is down, and no VPN routes cross it (RFC 4271 §8) |
| `show ip route vrf <name>` | Compare the PE's VRF RIB with the CE's RIB (`show ip route` on `ce2`), and compare both local VRFs on `pe1` | A prefix that one table has and the other lacks |
| `show bgp ipv4 vpn detail` | Each route's `Extended Community: RT:...` matches an import RT of the VRF that should receive it | A route in the VPNv4 table but not in the VRF: its RT matches none of that VRF's import RTs (RFC 4364 §4.3) |
| `show ip route <prefix>` | An IGP `/32` loopback route with `, label <N>` on its active Forwarding Information Base (FIB) next hop | No label: an unlabeled `/32` breaks MPLS transport for every VPNv4 route that recurses onto it |

## Part 1 — Ticket 1: Underlay LSP and LDP policy triage

### The triage method

Start at the bottom of the stack. Ticket 1 reports that `asbr2` has no MPLS transport label for `pe2`'s loopback (`10.255.0.6/32`) even though IS-IS and LDP neighbors are up across AS 65002.

Under LDP Ordered Control (RFC 5036 §2.6.1), a missing transport label at `asbr2` can start anywhere downstream along `asbr2`–`p2`–`pe2`. It could be an IGP mismatch, a missing LDP session, an allocation filter, or an advertisement filter. RFC 5036 defines no such filters (see Concepts), so how they are written depends on the router software. Trace the binding hop by hop, from `asbr2` toward the egress router `pe2`.

```mermaid
flowchart TD
  A["asbr2 route to 10.255.0.6/32<br/>has no MPLS label"] --> B{"LDP sessions Up on<br/>asbr2, p2, pe2?"}
  B -->|no| C["Check LDP discovery &<br/>interface config"]
  B -->|yes| D{"Does p2 have Remote Label<br/>from 10.255.0.6?"}
  D -->|yes| E["Check p2 → asbr2<br/>LDP policy & LIB"]
  D -->|no| F["Check pe2 LIB &<br/>LDP filter policy"]
```

```show
title: Tracing the missing transport label across AS 65002
text: "Expected LDP label mapping flows upstream from pe2 → p2 → asbr2 for 10.255.0.6/32. After Task 1, Live mode on asbr2–p2 shows MPLS-encapsulated packets."
live: {link: "asbr2:eth1", filter: "mpls", label: "AS 65002 MPLS", color: "#2b8a3e"}
simulate:
  - caption: "Check whether pe2 sends a Label Mapping for 10.255.0.6/32 to p2."
    send:
      - {from: pe2, to: p2, label: "Label Mapping 10.255.0.6/32?", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, FEC: 10.255.0.6/32, label: "imp-null (3)"}, tag: [FEC, label]}
  - caption: "Only after p2 receives pe2's binding does Ordered Control advertise a label upstream to asbr2."
    send:
      - {from: p2, to: asbr2, label: "Label Mapping 10.255.0.6/32", color: "#2b8a3e", pdu: {proto: LDP Label Mapping, FEC: 10.255.0.6/32, label: "local label"}, tag: [FEC, label]}
```

**Predict:** Run the diagnostic commands below on `asbr2`, `p2`, and `pe2`. On `p2`, compare the binding for `10.255.0.4/32` (`asbr2`'s loopback) with the one for `10.255.0.6/32` (`pe2`'s). Before you open any configuration, what does a difference between them tell you about where the LSP breaks?

```on:asbr2
show ip route 10.255.0.6/32
show mpls ldp neighbor
```

```on:p2
show mpls ldp neighbor
show mpls ldp ipv4 binding
```

```vendors
ios-xe:
  cmd: |
    show mpls ldp neighbor
    show mpls ldp bindings 10.255.0.6 32
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-3/command_reference/b_173_9500_cr/mpls_commands.html
sros:
  cmd: |
    show router ldp session
    show router ldp bindings active prefixes prefix 10.255.0.6/32
  doc: https://documentation.nokia.com/html/0_add-h-f/93-0075-HTML/7750_SR_OS_MPLS_Guide/LDP-CLI-Show-CLI.html
```

```on:pe2
show mpls ldp ipv4 binding
show running-config ldpd
```

**Task 1.** Diagnose and resolve Ticket 1. `p2` must receive a remote LDP binding for `10.255.0.6/32` from `pe2`, and `asbr2` must install an MPLS transport label for `10.255.0.6/32` in its FIB.

Verify on `p2` with `show mpls ldp ipv4 binding`: `10.255.0.6/32` should show `Nexthop 10.255.0.6`, `Remote Label imp-null`, and `In Use yes`. Verify on `asbr2` with `show ip route 10.255.0.6/32`: the active route via `10.0.4.1` should display `, label <N>`.

### What happened

Walking the LDP binding table hop by hop, from `asbr2` to `p2` to `pe2`, separates two things that are easy to confuse: a healthy LDP session, and a FEC that is missing from it. Under LDP Ordered Control, one FEC missing at one hop leaves every LSR upstream of it without a label for that FEC. Other loopbacks in the same core can keep forwarding normally.

> **Think about it:** If `p2` were running Independent Control instead of Ordered Control, what would `asbr2`'s routing table have shown for `10.255.0.6/32`, and what would have happened to a labeled VPN packet arriving at `p2`?

## Part 2 — Ticket 2: Inter-AS Option B forwarding-plane triage

### The triage method

With the AS 65002 underlay LSP restored, investigate **Ticket 2**: `h1` (`192.168.1.10`) still cannot ping `pe2`'s VRF `cust-a` interface (`10.0.12.0`), even though both `pe1` and `pe2` have received each other's VPNv4 routes across the Option B border (`asbr1`–`asbr2`).

In Inter-AS Option B (RFC 4364 §10(b)), a packet from `h1` to `pe2` crosses three MPLS domains: AS 65001 (`pe1` → `asbr1`), the single-hop border (`asbr1` → `asbr2`), and AS 65002 (`asbr2` → `p2` → `pe2`). In the data plane, each ASBR must:

1. **Reach the next hop inside its own AS over a labeled path.** For `asbr2`, that is the LSP to `pe2` from Part 1.
2. **Program BGP LFIB swaps** for every cross-AS VPNv4 next hop it rewrites (RFC 8277 §3.2.2).
3. **Accept MPLS-labeled packets** on both its interior link and the inter-AS border link, even though no LDP session runs across the border.

```mermaid
flowchart TD
  A["VPNv4 routes present on pe1 & pe2<br/>but h1 → 10.0.12.0 drops"] --> B{"Do both ASBRs have<br/>BGP entries in show mpls table?"}
  B -->|no| C["Compare the two ASBRs<br/>config side by side"]
  B -->|yes| D{"Does each ASBR accept MPLS<br/>on every link it switches on?"}
  D -->|no| C
  D -->|yes| E["Check outer LDP label stack &<br/>egress PE VRF LFIB"]
```

```show
title: Comparing Option B label switching across asbr1 and asbr2
text: "Each ASBR must allocate a local VPN label and install a BGP LFIB swap. After Task 2, Live mode on asbr1–asbr2 captures labeled VPN packets crossing the border."
live: {link: "asbr1:eth2", filter: "mpls", label: "Option B MPLS", color: "#e8590c"}
simulate:
  - caption: "Forward path: pe1 sends Cust-A traffic to asbr1, which swaps the VPN label toward asbr2."
    send:
      - {path: [h1, pe1, asbr1, asbr2], label: "VPN label swap", color: "#e8590c", pdu: {proto: MPLS + IPv4, src: 192.168.1.10, dst: 10.0.12.0, stack: "1 label on border"}, tag: [dst, stack]}
  - caption: "asbr2 must swap to pe2's VPN label and push AS 65002's outer LDP label toward p2 → pe2."
    send:
      - {path: [asbr2, p2, pe2], label: "LDP / VPN stack", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, src: 192.168.1.10, dst: 10.0.12.0, stack: "outer LDP / inner VPN"}, tag: [stack]}
```

**Predict:** Inspect `show bgp ipv4 vpn`, `show mpls table`, and the interface configuration on both `asbr1` and `asbr2` below. Use `asbr1` as the working reference, side by side with `asbr2`. How do the two LFIBs differ? And why could `pe2` still see `192.168.1.0/24` in its VRF routing table?

```on:asbr1
show bgp ipv4 vpn summary
show mpls table
show running-config
```

```on:asbr2
show bgp ipv4 vpn
show mpls table
show running-config
```

```vendors
ios-xe:
  cmd: |
    show bgp vpnv4 unicast all
    show mpls forwarding-table
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: |
    show router bgp routes vpn-ipv4
    show router mpls-labels label-range
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

**Task 2.** Diagnose and resolve Ticket 2. `asbr2` must install BGP MPLS swap entries in its LFIB for both inter-AS directions, and `h1` (`192.168.1.10`) must reach `pe2`'s VRF `cust-a` interface (`10.0.12.0`) across the Option B border.

> **Note:** FRR 10.4's `bgpd` programs a VPNv4 route's labels when it processes the route. If an ASBR's LFIB still looks stale after you have fixed something, `clear bgp ipv4 vpn * soft in` on that ASBR makes `bgpd` process its VPNv4 table again.

Verify on `asbr2` with `show mpls table`: `BGP` swap entries should appear for both `10.0.3.0` and `10.0.4.1`, with a two-label stack `<ldp>/<vpn>` toward `p2`. Then run **Ping h1 → pe2 cust-a (10.0.12.0)** in **Tests** (or `ping -c 3 10.0.12.0` on `h1`).

### What happened

A working ASBR is the best reference for a broken one. Here the eBGP VPNv4 control plane was `Established` and exchanging prefixes the whole time, so both PEs installed remote routes. That is the classic Option B trap: the control plane says nothing about the data plane. Once both were healthy, `asbr2` programmed the two-label push toward `p2` and the single-label swap toward `asbr1`, and end-to-end inter-AS forwarding came up.

> **Think about it:** Why does an Option B border link (`asbr1`–`asbr2`) carry a **one-label** MPLS stack while the interior link (`asbr2`–`p2`) carries a **two-label** stack?

## Part 3 — Ticket 3: PE–CE OSPF VRF boundary triage

### The triage method

Customer A Site 1 (`h1`) can now reach `pe2` (`10.0.12.0`), yet **Ticket 3** remains open: `h1` (`192.168.1.10`) still cannot reach `h2` (`192.168.2.10`) behind `ce2`.

At a PE–CE OSPFv2 handoff (RFC 4577), never stop after `show ip ospf vrf cust-a neighbor`. A `Full` OSPF adjacency only proves that `pe2` and `ce2` have synchronized their OSPF Link-State Databases (LSDBs). Check **both directions** of the routing boundary:

1. **CE → PE → Core:** Does `pe2`'s VRF `cust-a` RIB contain `192.168.2.0/24` via OSPF, and does `pe1`'s VRF `cust-a` RIB contain `192.168.2.0/24` via BGP?
2. **Core → PE → CE:** Does `pe2`'s VRF `cust-a` RIB contain `192.168.1.0/24` via BGP, and does `ce2`'s RIB contain `192.168.1.0/24` via OSPF?

```mermaid
flowchart LR
  s1["pe1 VRF cust-a<br/>192.168.1.0/24"] -->|"MP-BGP VPNv4"| pe2["pe2 VRF cust-a<br/>BGP ↔ OSPF boundary"]
  pe2 -->|"OSPFv2 Area 0?"| ce2["ce2 RIB<br/>192.168.2.0/24"]
```

```show
title: Auditing both directions of the PE–CE OSPF boundary
text: "Verify whether 192.168.2.0/24 reaches pe1 and whether 192.168.1.0/24 reaches ce2. After Task 3, Live mode on pe2–ce2 shows Customer A ICMP traffic completing both ways."
live: {link: "pe2:eth2", filter: "icmp", label: "PE2–CE2 ICMP", color: "#2b8a3e"}
simulate:
  - caption: "Forward check: h1 sends ICMP Echo Request toward h2 (192.168.2.10) across pe1, asbr1, asbr2, p2, pe2, and ce2."
    send:
      - {path: [h1, pe1, asbr1, asbr2, p2, pe2, ce2, h2], label: "Echo Request", color: "#1c7ed6", pdu: {proto: ICMP, src: 192.168.1.10, dst: 192.168.2.10}, tag: [src, dst]}
  - caption: "Return check: h2 replies to 192.168.1.10 — ce2 must have a route to 192.168.1.0/24 from pe2."
    send:
      - {path: [h2, ce2, pe2], label: "Echo Reply (needs route on ce2)", color: "#2b8a3e", pdu: {proto: ICMP, src: 192.168.2.10, dst: 192.168.1.10}, tag: [dst]}
```

**Predict:** Run the commands below on `pe2` and `ce2`. Compare `pe2`'s VRF `cust-a` RIB against `ce2`'s RIB and OSPF database. Which direction of the PE–CE boundary is working and which direction is missing?

```on:pe2
show ip ospf vrf cust-a neighbor
show ip route vrf cust-a
show running-config ospfd
```

```on:ce2
show ip route
show ip ospf database
```

```vendors
ios-xe:
  cmd: |
    show ip ospf neighbor
    show ip route vrf cust-a
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-ospf-pe-and-ce-support.html
sros:
  cmd: |
    show router 100 ospf neighbor
    show router 100 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

**Task 3.** Diagnose and resolve Ticket 3. `ce2` must learn `192.168.1.0/24` via OSPFv2, and `h1` (`192.168.1.10`) must reach `h2` (`192.168.2.10`) end to end across both provider ASes.

Verify on `ce2` with `show ip route 192.168.1.0/24`: it should say `Known via "ospf"`, via `10.0.12.0`. Then run **Ping h1 → h2 (Customer A end to end)** in **Tests** (or `ping -c 3 192.168.2.10` on `h1`).

### What happened

Comparing the RIBs on both sides of the PE–CE boundary, in both directions, turns "no reachability" into a precise question: which prefix is missing from which table? A healthy adjacency can hide a one-way gap, where packets in one direction cross the whole inter-AS network and the other direction has no route. The capture on `pe2–ce2` shows which side stays silent.

> **Think about it:** In a dual-homed customer site with two OSPF PEs, why does RFC 4577 set the OSPF Downward bit on LSAs injected from MP-BGP into OSPF?

## Part 4 — Ticket 4: Local VRF route-leaking triage

### The triage method

Finally, resolve **Ticket 4** on `pe1`. Customer B (`h3`, `172.16.10.10/24` in VRF `cust-b`) cannot reach Shared Services (`h4`, `172.16.100.10/24` in VRF `shared`), even though both subnets live on the same PE.

Local VRF route leaking needs no MPLS labels, no LDP and no inter-AS sessions: both forwarding tables live inside `pe1`'s Linux kernel. That also makes symmetry easy to miss. A ping from `h3` to `h4` needs **both** `172.16.100.0/24` in VRF `cust-b` (pointing into `vrf shared`) **and** `172.16.10.0/24` in VRF `shared` (pointing into `vrf cust-b`).

```mermaid
flowchart LR
  cb["pe1 VRF cust-b<br/>172.16.10.0/24"] <-->|"bidirectional local leak?"| sh["pe1 VRF shared<br/>172.16.100.0/24"]
```

```show
title: Symmetric local VRF audit on pe1 (cust-b ↔ shared)
text: "Compare both VRF routing tables on pe1. After Task 4, Live mode on pe1–h4 confirms ICMP echo requests and replies between Customer B and Shared Services."
live: {link: "pe1:eth4", filter: "icmp", label: "Shared VRF ICMP", color: "#2b8a3e"}
simulate:
  - caption: "Forward path: h3 sends ICMP Echo Request to h4 (172.16.100.10); pe1 looks up 172.16.100.0/24 in VRF cust-b."
    send:
      - {path: [h3, pe1, h4], label: "cust-b → shared", color: "#1c7ed6", pdu: {proto: ICMP, src: 172.16.10.10, dst: 172.16.100.10}, tag: [src, dst]}
  - caption: "Return path: h4 replies to 172.16.10.10; pe1 must find 172.16.10.0/24 in VRF shared."
    send:
      - {path: [h4, pe1, h3], label: "shared → cust-b", color: "#2b8a3e", pdu: {proto: ICMP, src: 172.16.100.10, dst: 172.16.10.10}, tag: [dst]}
```

**Predict:** Inspect `show ip route vrf cust-b`, `show ip route vrf shared`, and `show running-config bgpd` on `pe1`. Before editing anything, trace an Internet Control Message Protocol (ICMP) ping from `h3` to `h4`. Where is it dropped: on the way to `h4`, or on the way back?

```on:pe1
show ip route vrf cust-b
show ip route vrf shared
show running-config bgpd
```

```vendors
ios-xe:
  cmd: |
    show ip route vrf cust-b
    show ip route vrf shared
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_l3_vpns/configuration/xe-17/mp-l3-vpns-xe-17-book/mpls-vpn-bgp-local-convergence.html
sros:
  cmd: |
    show router 200 route-table
    show router 300 route-table
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

**Task 4.** Diagnose and resolve Ticket 4. VRF `cust-b` and VRF `shared` on `pe1` must each carry the other's connected subnet, and `h3` (`172.16.10.10`) must reach `h4` (`172.16.100.10`).

Verify on `pe1` with `show ip route vrf shared`: `172.16.10.0/24` should be installed via `cust-b (vrf cust-b)`. Then run **Ping h3 → h4 (Customer B → Shared Services)** in **Tests** (or `ping -c 3 172.16.100.10` on `h3`).

### What happened

Two VRFs on one PE are two separate routing tables, and a ping needs a route in each. Auditing both tables on `pe1` side by side, for the other side's subnet, finds a gap in either direction. The fix stays inside `pe1`: a cross-VRF FIB entry, with no MPLS or VPNv4 involved.

> **Think about it:** Suppose `h3` were on `pe1` (AS 65001) and `h4` moved to `pe2` (AS 65002). Why would local VRF leaking no longer work, and what mechanism would you use instead?

## Implementation notes

- **Stale VPN label entries in FRR 10.4:** `bgpd` binds an Option B ASBR's local swap label and the outer LDP transport label when it processes a VPNv4 route. A change underneath it after BGP has converged, such as an LDP label arriving later, is not always picked up; `clear bgp ipv4 vpn * soft in` on the ASBR makes it process the table again.
- **FRR PE–CE OSPF without Domain ID:** Unlike Cisco Internetwork Operating System (IOS) and Nokia Service Router Operating System (SR OS), FRR 10.4 does not implement RFC 4577 OSPF Domain IDs or sham links. So VPN routes that a PE hands a CE in OSPF arrive as Type 5 External LSAs (metric 20 by default), not Type 3 Summary LSAs.
- **Verifying kernel MPLS and VRF state directly:** When `vtysh` output looks ambiguous, pair it with the Linux shell (`labctl exec --shell mpls-services-troubleshooting <node> ...`). `ip -f mpls route` shows the exact kernel LFIB swap and pop rules. `sysctl net.mpls.conf` shows which interfaces accept MPLS frames. `ip route show vrf <name>` shows the kernel's VRF FIB entries.

## Summary

- Each boundary of an MPLS service is a place where one protocol hands its knowledge to another. Ask what should have been handed over, and look for it on the other side.
- Every protocol reports its own health, and none reports on the handover. A session or adjacency that is up is only the start of the check.
- Work from the bottom up: the transport path first, then forwarding between the providers, then routing at the customer edge, then policy between local VRFs.
- What a router has learned and what it forwards with are kept in different tables. At any boundary, compare the tables on both sides.
- You worked through four tickets, one at each boundary, and proved each repair with the table it should appear in and with a ping.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Boundary | A place where one protocol hands its knowledge to another | Concepts for this lab |
| Ordered Control | A router advertises a label only after its downstream neighbor has given it one | 1. LDP Ordered Control and label filtering (RFC 5036) |
| Forwarding Equivalence Class (FEC) | What an LDP label stands for; here one loopback prefix | 1. LDP Ordered Control and label filtering (RFC 5036) |
| Option B border | Two border routers that exchange VPN routes over one BGP session, with no customer VRFs | 2. Inter-AS Option B label switching (RFC 4364 §10(b) & RFC 8277) |
| Control plane and data plane | The routes a router has learned, and the entries it forwards packets with | 2. Inter-AS Option B label switching (RFC 4364 §10(b) & RFC 8277) |
| PE–CE routing | The routing protocol between the provider's edge router and the customer's | 3. PE–CE OSPFv2 redistribution inside a VRF (RFC 4577) |
| Full adjacency | The OSPF state in which two routers agree on their databases | 3. PE–CE OSPFv2 redistribution inside a VRF (RFC 4577) |
| Local route leaking | Copying routes between VRFs on one router, without labels, RDs or RTs to configure | 4. Local VRF route leaking on a single PE |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-services-troubleshooting
```

## Further consideration

1. **Blast radius of LDP advertisement filters:** In a 200-router core, one wrong line in a single PE's LDP advertisement ACL could blackhole every VPN service on that PE, while every IGP adjacency and LDP session stays `OPERATIONAL`. What automated pre-commit or telemetry check would catch a missing loopback label binding before customer tickets arrive?
2. **Option B border scaling and security:** Because an Option B ASBR carries VPNv4 routes for every shared customer without VRFs, it depends on mutual trust on the inter-AS link. What happens if a peer ASBR injects spoofed MPLS-labeled packets on the border link, and why do operators enforce strict eBGP prefix limits and RT filtering at Option B borders?
3. **PE–CE OSPF backdoor links:** Suppose Customer A adds a low-bandwidth backup link directly between Site 1 and Site 2, running OSPF Area 0. On FRR 10.4, BGP-redistributed routes appear as Type 5 External LSAs. Why will OSPF then prefer that slow backdoor link over the MPLS L3VPN backbone?
4. **Local VRF leaking vs RT-based extranets:** When a shared-services VRF serves 50 customer VRFs on the same PE, what operational and security advantages does a route-map-filtered extranet design have over unrestricted bidirectional local VRF leaking?

## Reference

- [RFC 4377](https://www.rfc-editor.org/rfc/rfc4377.html#section-4.1): Nadeau, Morrow, Swallow, Allan and Matsushima, OAM Requirements for MPLS Networks, February 2006: requirements gathered from operators with extensive MPLS experience (§1); detecting defects before customers do (Introduction)
- [RFC 5036 §2.6.1 & §3.5.7](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.1): LDP Independent and Ordered Control, and the Label Mapping message (Concepts, Part 1)
- [RFC 4364 §10(b)](https://www.rfc-editor.org/rfc/rfc4364.html#section-10): Inter-AS MPLS/BGP IP VPN Option B architecture, how it compares with Option A, and the trust it needs (Concepts, Part 2)
- [RFC 8277 §3.2.2](https://www.rfc-editor.org/rfc/rfc8277.html#section-3.2.2): the label a router advertises after changing the next hop of a labeled route (Concepts, Part 2)
- [RFC 2328 §10.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-10.6): OSPF Database Description packets and the Interface MTU check (Concepts table)
- [RFC 4271 §8](https://www.rfc-editor.org/rfc/rfc4271.html#section-8): the BGP finite state machine, `Idle` and `Active` before `Established` (Concepts table)
- [RFC 4364 §4.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3): Route Target import and export (Concepts table)
- [RFC 4577 §4.2.5](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.2.5): OSPF as the PE/CE protocol in BGP/MPLS IP VPNs, loop prevention (Part 3); [§1](https://www.rfc-editor.org/rfc/rfc4577.html#section-1) advantages and cost, [§4.2.8](https://www.rfc-editor.org/rfc/rfc4577.html#section-4.2.8) which LSA type the PE sends (Concepts)
- [FRR 10.4 LDP, BGP L3VPN, and OSPF documentation](https://docs.frrouting.org/en/latest/): `show mpls ldp ipv4 binding`, `show mpls table`, `show ip ospf vrf`, and local VRF route leaking (Parts 1–4)
- [FRR BGP documentation, L3VPN VRFs](https://docs.frrouting.org/en/latest/bgp.html): leaking between VRFs through the VPN table, with RD and RT derived automatically (Concepts)
