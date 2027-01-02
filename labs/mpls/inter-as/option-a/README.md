# Option A: back-to-back VRFs

## Introduction

**The problem.** A Multiprotocol Label Switching (MPLS) Layer 3 Virtual Private Network (L3VPN) lives inside one Autonomous System (AS): one Border Gateway Protocol (BGP) AS number, one Interior Gateway Protocol (IGP), one set of route reflectors. Customers don't care. A bank with branches in two countries buys from a provider in each. Or one provider buys another and runs two ASes for years. Either way, routes for one customer's Virtual Routing and Forwarding (VRF) table must leave one AS and enter another, and packets must follow.

**Where it came from.** The L3VPN design itself is the story of `mpls-reading-l3vpn-architecture`. Crossing a border was in it from the start, but there wasn't always a choice of three options. The first specification, Request for Comments (RFC) 2547 of March 1999, was written by Eric Rosen and Yakov Rekhter, both then at Cisco. It described one way across a border, the one now called option B ([RFC 2547 §4.2.2](https://www.rfc-editor.org/rfc/rfc2547.html#section-4.2.2)). Its successor, RFC 4364 of February 2006, describes all three ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)).

**Where this lab fits.** This is the first of three labs in the `mpls-inter-as` series of the MPLS module: option A here, then `mpls-inter-as-option-b` and `mpls-inter-as-option-c`, on the same two providers. It comes after the module's single-provider L3VPN labs and `mpls-troubleshooting`. The reading `mpls-reading-carrier-supporting-carrier` follows the series, with a related case: a provider that is itself another provider's customer.

## Before you start

- The Layer 3 Virtual Private Network (VPN) series on Multiprotocol Label Switching (MPLS): a routing table per customer, Route Distinguishers, Route Targets, and the label that tells an edge router which customer a packet belongs to. This lesson repeats them briefly.
- The label distribution labs: labeled paths between router loopbacks, and penultimate hop popping, where the last router before the destination removes the top label.
- From the Border Gateway Protocol (BGP) lessons: internal and external sessions, the next hop, and route reflectors.

## Scenario

Customer `cust-a` has two sites on two different providers. Site 1 (`h1`) is connected to provider Autonomous System (AS) 65001, and site 2 (`h2`) to provider AS 65002. The customer wants one Virtual Private Network (VPN) joining them.

Each provider already runs a working Multiprotocol Label Switching (MPLS) Layer 3 VPN (L3VPN) inside its own network. Each keeps the customer in a Virtual Routing and Forwarding (VRF) instance called `cust-a`, and carries the customer's Internet Protocol (IP) packets inside labels. But nothing crosses between the two networks: `h1` cannot reach `h2`.

The two providers have agreed to join the VPN at their Autonomous System Boundary Routers (ASBRs), `asbr1` and `asbr2`. Request for Comments (RFC) 4364, the L3VPN standard, defines three ways to do that. In this series you build all three and compare them. This lab is the first and simplest, option A, and its hand-off uses a virtual LAN (VLAN) on the border link: a tag in each frame marks it as this customer's traffic.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `h1` | customer site 1 | — | `eth1` 192.168.1.10/24 |
| `pe1` | Provider Edge (PE), AS 65001 | 10.255.0.1 | `eth1` 10.0.1.0/31, `eth2` 192.168.1.1/24 (VRF `cust-a`) |
| `rr1` | route reflector, AS 65001 | 10.255.0.2 | `eth1` 10.0.2.1/31 |
| `asbr1` | ASBR, AS 65001 | 10.255.0.3 | `eth1` 10.0.1.1/31, `eth3` 10.0.2.0/31, `eth2` 10.0.3.0/31, `eth2.100` 10.0.4.0/31 (VRF `cust-a`) |
| `asbr2` | ASBR, AS 65002 | 10.255.0.4 | `eth1` 10.0.5.0/31, `eth3` 10.0.6.0/31, `eth2` 10.0.3.1/31, `eth2.100` 10.0.4.1/31 (VRF `cust-a`) |
| `rr2` | route reflector, AS 65002 | 10.255.0.5 | `eth1` 10.0.6.1/31 |
| `pe2` | PE, AS 65002 | 10.255.0.6 | `eth1` 10.0.5.1/31, `eth2` 192.168.2.1/24 (VRF `cust-a`) |
| `h2` | customer site 2 | — | `eth1` 192.168.2.10/24 |

Each AS runs Intermediate System to Intermediate System (IS-IS) and the Label Distribution Protocol (LDP) inside. VPN routes travel by Multiprotocol Border Gateway Protocol (MP-BGP), through each AS's route reflector. AS 65001 tags the customer's routes with Route Target (RT) `65001:100`, AS 65002 with `65002:100`. Each PE sits one hop away from its ASBR, which matters in the next labs.

## Concepts for this lab

### Why a VPN would cross two providers

The obvious tool doesn't reach that far. Inside one AS, the PEs of a VPN learn each other's routes over internal BGP sessions, usually through a shared route reflector. Two PEs in different ASes can't have such a session or share a reflector, so VPN routes need some other way across the border ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)). Whatever that way is, two companies that don't manage each other's routers have to agree on it. That is why the options below differ as much in trust as in technology.

RFC 4364 §10 lists three ways, named (a), (b) and (c), and everyone calls them options A, B and C. They differ in one thing: **what the two ASBRs exchange**. Two terms first. An *external BGP* (eBGP) session runs between routers in different ASes. A *VPN-IPv4* (VPNv4) route is a customer's IP version 4 (IPv4) prefix with a Route Distinguisher (RD) in front of it, to keep it unique; the reminder list below has the details.

RFC 4364 orders the three by how well they scale. Option A comes first because it scales least.

| Option | ASBRs exchange | Labels across the border |
|---|---|---|
| A | plain IPv4 routes, one eBGP session per VRF | none |
| B | VPNv4 routes (RD + prefix + label), one session for all VPNs | one VPN label |
| C | nothing about VPNs; only PE loopbacks with labels | transport label + VPN label |

```show
title: "Three options, three things crossing the border"
text: Simulated. What travels between asbr1 and asbr2 for one customer route in each option; this series builds them in order.
simulate:
  - caption: "Option A (this lab): the ASBRs act as each other's customer. A plain IPv4 route crosses on a VLAN subinterface, one eBGP session per VRF, and packets cross as plain IP."
    send:
      - {from: asbr2, to: asbr1, label: "IPv4 192.168.2.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE (IPv4), NLRI: 192.168.2.0/24, AS path: "65002", next hop: 10.0.4.1}}
  - caption: "Option B (next lab): one eBGP session carries every customer's VPNv4 routes, with RD, RT and a label. Packets cross with one VPN label."
    send:
      - {from: asbr2, to: asbr1, label: "VPNv4 + label", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "65002:1", NLRI: 192.168.2.0/24, RT: "65002:100", label: 144}}
  - caption: "Option C (last lab): the ASBRs carry only PE and route reflector loopbacks, with labels. The VPN routes go directly between the route reflectors, over the ASBR link."
    send:
      - {from: asbr2, to: asbr1, label: "loopbacks + labels", color: "#1c7ed6", pdu: {proto: BGP UPDATE (labeled unicast), NLRI: 10.255.0.6/32, label: 145}}
      - {path: [rr2, asbr2, asbr1, rr1], label: "VPNv4, multihop", color: "#1c7ed6"}
```

### A quick reminder of the VPN pieces

- A **VRF** is a separate routing table on a PE for one customer, so two customers can both use 192.168.1.0/24.
- An **RD** is 8 bytes put in front of a customer prefix to make it unique in BGP: `65001:1:192.168.1.0/24`. A prefix with an RD is a **VPNv4** route.
- An **RT** is an extended community on the route that says which VRFs may import it.
- Each VPNv4 route carries a **VPN label**: the number the advertising PE wants to see on arriving packets, so it knows which VRF to look in.

An MPLS label is a 4-byte shim header placed between the Ethernet header and the IP packet:

```figure
type: header
title: One MPLS label stack entry
note: "Layout from RFC 3032 §2.1."
fields:
  - {name: Label, bits: 20, highlight: true, about: "The number the next router looks up"}
  - {name: Traffic Class, short: TC, bits: 3, about: "Quality of service marking"}
  - {name: Bottom of Stack, short: S, bits: 1, about: "1 on the last label before the IP header"}
  - {name: Time to Live, short: TTL, bits: 8, about: "Decremented at every label-switching hop"}
```

### Option A in one sentence

Each ASBR pretends the other is a Customer Edge (CE) router. `asbr1` has a VRF `cust-a`, exactly like a PE does, and an ordinary eBGP session for IPv4 runs inside that VRF to `asbr2`. Routes cross as plain IPv4 prefixes, and packets cross as plain IP. With many customers you need one VRF, one subinterface (here VLAN 100 on `eth2`) and one eBGP session **per customer** on each ASBR.

**What it buys.** Nothing new has to work. RFC 4364 presents option A as a procedure that needs no MPLS at the border ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)). It also keeps the damage from a mistake small. Neither ASBR accepts labeled packets from the other, and all signaling stays inside one customer's VRF, so the VPNs stay apart (as long as you deal with the RTs that can ride along, which Part 1 shows).

One mistake that remains is a human one: put a subinterface in the wrong VRF, and two customers are joined ([RFC 4381 §4.2](https://www.rfc-editor.org/rfc/rfc4381.html#section-4.2)).

**What it costs.** Everything is per customer, as the next card shows, and both providers must do the work in step.

```mermaid
flowchart LR
  pe1 -- "VPNv4 via rr1" --> V1["asbr1 VRF cust-a"]
  V1 -- "IPv4 eBGP, VLAN 100" --> V2["asbr2 VRF cust-a"]
  V2 -- "VPNv4 via rr2" --> pe2
```

```show
title: "What every new customer costs on the ASBRs in option A"
text: Simulated. cust-b and cust-c are imaginary customers, added to show how option A grows.
tables:
  "asbr1: per-customer state":
    columns: [customer, VRF, subinterface, eBGP session]
    rows:
      - [cust-a, cust-a, eth2.100, "10.0.4.1"]
simulate:
  - caption: Today asbr1 has one VRF, one VLAN subinterface and one eBGP session for its one inter-AS customer.
    send:
      - {from: asbr1, to: asbr2, label: "eBGP in VRF cust-a", color: "#1c7ed6", pdu: {proto: BGP OPEN, VRF: cust-a, source address: 10.0.4.0, destination: 10.0.4.1, AS: 65001}}
  - caption: A second customer needs the same again on both ASBRs, configured by both providers in step.
    send:
      - {from: asbr1, to: asbr2, label: "eBGP in VRF cust-b", color: "#1c7ed6"}
    tables: {"asbr1: per-customer state": {set: [[cust-b, cust-b, eth2.101, "new session"]]}}
  - caption: And a third. The work, the sessions and the VLAN IDs grow with the number of customers, which is why large providers move to option B or C.
    send:
      - {from: asbr1, to: asbr2, label: "eBGP in VRF cust-c", color: "#1c7ed6"}
    tables: {"asbr1: per-customer state": {set: [[cust-c, cust-c, eth2.102, "new session"]]}}
```

### A route's journey in option A, step by step

Follow `192.168.2.0/24` from site 2 to `pe1`. Each AS handles it exactly as it would any customer route, which is why option A needs no new protocol:

1. `pe2` learns `192.168.2.0/24` (connected), exports it to VPNv4 with its RD, RT `65002:100` and a VPN label, and sends it to `rr2`.
2. `rr2` reflects it to `asbr2`. `asbr2`'s VRF `cust-a` imports `65002:100`, so the route enters the VRF as plain IPv4, with "push `pe2`'s label" as its forwarding instruction.
3. `asbr2` advertises it to `asbr1` over the **IPv4 eBGP session inside the VRF**, as it would to any customer: next hop `10.0.4.1` (its VLAN 100 address), `AS_PATH 65002`.
4. `asbr1` installs it in *its* VRF `cust-a` and exports it to VPNv4 like any route learned from a CE: **its own** RD, its RT `65001:100`, a **new VPN label allocated by `asbr1`**, and next hop `asbr1`'s loopback.
5. `rr1` reflects it to `pe1`, which imports it. To `pe1`, site 2 seems to be attached to `asbr1`.

Labels follow the same split: AS 65001's label stack ends at `asbr1`, AS 65002's starts at `asbr2`, and the border link carries plain IP.

<details class="deeper"><summary>Going deeper: what option A costs at scale, and how it fails</summary>

Count the state on one ASBR for *N* shared VPNs: *N* VRFs, *N* subinterfaces (each with its own VLAN ID), *N* eBGP sessions, and a full copy of every shared customer's routes in both the VRF and the VPNv4 table, plus one VPN label per VRF. Every session has its own timers, keepalives and update processing, so the control-plane work grows with *N*; how large *N* can get depends on the router. (This count is the lesson's own arithmetic from the design, not a figure from RFC 4364.)

Failure behavior is per VRF. If the border link goes down, FRRouting (FRR) closes the eBGP sessions on it immediately, a default it calls fast external failover ([FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html)). The harder case is a link that stays up but stops passing packets. Then each of the *N* sessions waits for its own hold timer, unless Bidirectional Forwarding Detection watches the path. Either way, each VRF withdraws its routes into its own AS. Redundancy means a second ASBR pair with another *N* sessions.

In exchange the border carries only plain IP packets (RFC 4364 §10 notes that no MPLS is needed on the link), and each customer has an ordinary IP interface on the ASBR where you can police, mark, filter and account traffic.

</details>

## Part 1 — The ASBRs as each other's customer

Right now `asbr1` is already a PE for `cust-a`: its VRF imports `pe1`'s route for 192.168.1.0/24, because the VRF imports RT `65001:100`. It has nowhere to send it.

```on:asbr1
show bgp vrf cust-a ipv4 unicast
show bgp vrf cust-a ipv4 unicast summary
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   10.255.0.1@0<            0    100      0 ?
% No BGP neighbors found in VRF cust-a
```

`10.255.0.1@0` means the next hop is `pe1`'s loopback in VRF 0, the global table: the route was imported out of VPNv4. The session you add now turns that VRF into a hand-off point.

```show
title: "Option A: how 192.168.1.0/24 reaches pe2"
text: Step through the control plane once Task 1 is done. Each AS keeps its own RD and RT; between the ASBRs the route is plain IPv4. Label numbers are from one run of the lab; yours may differ.
simulate:
  - caption: pe1 exports 192.168.1.0/24 from VRF cust-a as a VPNv4 route, RD 65001:1, RT 65001:100, VPN label 80. rr1 reflects it to asbr1.
    send:
      - {path: [pe1, asbr1, rr1], label: "VPNv4 65001:1:192.168.1.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "65001:1", NLRI: 192.168.1.0/24, RT: "65001:100", label: 80, next hop: 10.255.0.1}, tag: [RD, RT, label]}
      - {path: [rr1, asbr1], label: "reflected", color: "#1c7ed6"}
  - caption: asbr1's VRF cust-a imports it (RT 65001:100 matches). Inside the VRF it is now just 192.168.1.0/24, and asbr1 advertises it over the eBGP session on eth2.100, VLAN 100, as a plain IPv4 route with AS path 65001.
    send:
      - {from: asbr1, to: asbr2, label: "IPv4 192.168.1.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE (IPv4), NLRI: 192.168.1.0/24, AS path: "65001", next hop: 10.0.4.0}}
  - caption: asbr2 treats asbr1 like any customer router. Its VRF exports the route into VPNv4 with its own RD 65002:2, its own RT 65002:100 and its own new VPN label, and rr2 reflects it to pe2.
    send:
      - {path: [asbr2, rr2], label: "VPNv4 65002:2:192.168.1.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "65002:2", NLRI: 192.168.1.0/24, RT: "65002:100", AS path: "65001", next hop: 10.255.0.4}, new: [RD, RT, next hop]}
      - {path: [rr2, asbr2, pe2], label: "reflected", color: "#1c7ed6"}
  - caption: pe2 imports RT 65002:100 into its VRF. It never sees AS 65001's RD, RT or label. The same happens in reverse for 192.168.2.0/24.
```

**Predict.** After the session comes up, `pe1` will learn 192.168.2.0/24. Which RD will that route carry in `pe1`'s VPNv4 table, and which router will be its BGP next hop: `pe2`, `asbr2` or `asbr1`?

**Task 1.** On `asbr1`, add an eBGP neighbor inside VRF `cust-a`: `asbr2` at 10.0.4.1, AS 65002. Then do the mirror image on `asbr2` (neighbor 10.0.4.0, AS 65001).

```on:asbr1
configure terminal
router bgp 65001 vrf cust-a
 neighbor 10.0.4.1 remote-as 65002
 neighbor 10.0.4.1 description asbr2 (VRF cust-a, VLAN 100)
 address-family ipv4 unicast
  neighbor 10.0.4.1 activate
 exit-address-family
end
```

```on:asbr2
configure terminal
router bgp 65002 vrf cust-a
 neighbor 10.0.4.0 remote-as 65001
 neighbor 10.0.4.0 description asbr1 (VRF cust-a, VLAN 100)
 address-family ipv4 unicast
  neighbor 10.0.4.0 activate
 exit-address-family
end
```

`no bgp ebgp-requires-policy` is already set in the VRF: FRRouting (FRR) otherwise refuses to send or accept eBGP routes without a route-map (RFC 8212).

That refusal is deliberate. Many deployed BGP routers sent and accepted everything by default, a practice that dates back to the early days of the Internet. RFC 8212 (July 2017) reversed it, so that a forgotten policy or a software defect does less harm ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)). The lab switches the safety net off to show the bare mechanism. On a real provider border you would write the route-map instead.

Now look at the result:

```on:pe1
show bgp ipv4 vpn
```

```vendors
ios-xe:
  cmd: show bgp vpnv4 unicast all summary
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
sros:
  cmd: show router bgp summary family vpn-ipv4
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

```text
Route Distinguisher: 65001:1
 *>  192.168.1.0/24   0.0.0.0@6<               0         32768 ?
    UN=0.0.0.0 EC{65001:100} label=80 type=bgp, subtype=5
Route Distinguisher: 65001:2
 *>i 192.168.2.0/24   10.255.0.3               0    100      0 65002 ?
    UN=10.255.0.3 EC{65001:100 65002:100} label=144 type=bgp, subtype=0
```

**Your label numbers.** These come from a run in series order, and the two labels were chosen at
different moments. Each router's `zebra` hands out label blocks in the order its daemons ask:

- **The PEs' label, `80`.** `pe1` and `pe2` start with `label vpn export auto` left out of VRF
  `cust-a`. The lab adds it once `ldpd` holds its first block, `16`–`79`. So `bgpd`'s first block
  starts at `80`, and so does the VPN label, in every start. (With the line there from boot,
  `bgpd` won the race in one of six of our starts and got label `16`.)
- **The ASBR's label, `144`.** The ASBRs' `bgpd` needs its first label only at Task 1. By then,
  about a minute after the lab started, LDP has taken a second block, `80`–`143`, so the ASBR's
  label is `144`. Do Task 1 sooner and it is `80`.

`show debugging label-table` lists a router's blocks, and `mpls-l3vpn-rd-rt-labels` explains them
("Why 144?").

### What happened

The remote prefix arrives at `pe1` with RD `65001:2`, which is `asbr1`'s RD, and next hop `10.255.0.3`, which is `asbr1`. Inside AS 65001 the route looks as if `asbr1` were the PE where site 2 is attached. That is the whole idea of option A: each AS sees the other as a customer, so neither needs to know the other's RDs, labels or loopbacks. The AS path `65002` is the only trace of the other provider.

There is a surprise in the communities: `EC{65001:100 65002:100}`. FRR sends extended communities on eBGP sessions by default. So AS 65002's RT rode along on the plain IPv4 route, and `asbr1`'s VRF added its own RT on export. It does no harm here, since `pe1` imports `65001:100` anyway. But a careful provider strips the other AS's communities at the border with a route-map. Otherwise the other provider can steer imports into VRFs it was never meant to reach.

The standard asks for the same thing. A provider may let a customer attach RTs from an agreed set. If a CE that isn't allowed to does so anyway, the PE must remove the RT before it turns the route into a VPNv4 route ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)). In option A the "customer" is another provider, but the rule fits just as well.

```quiz
question: "In option A, which router does pe1 see as the next hop for site 2's prefix?"
choices:
  - text: "pe2, because the route started there"
    why: "pe2's VPNv4 route never leaves AS 65002. asbr2 re-originates the prefix, and asbr1 re-exports it with itself as the next hop."
  - text: "asbr1"
    correct: true
    why: "asbr1's VRF learned the prefix from a CE (asbr2) and exported it into VPNv4 with its own loopback as next hop and its own RD."
  - text: "asbr2, the eBGP neighbor"
    why: "asbr2's address 10.0.4.1 is the next hop only inside asbr1's VRF; when asbr1 exports into VPNv4 it sets itself as next hop."
```

## Part 2 — What crosses the border

Each AS forwards with labels inside, but option A's border is a plain IP hand-off. Follow one echo request sent by `h1` with destination `h2`:

```show
title: "One echo request, hop by hop, in option A"
text: Simulated first; then use Live on asbr2:eth1 while the Steady ping test runs to see the real MPLS packets entering pe2. Label numbers are from one run of the lab; yours may differ.
live: {link: "asbr2:eth1", filter: "mpls", label: "VPN label", color: "#e8590c"}
simulate:
  - caption: h1 sends a plain IPv4 packet, source 192.168.1.10, destination 192.168.2.10. pe1 receives it on eth2, in VRF cust-a.
    send:
      - {from: h1, to: pe1, label: "IP", color: "#e8590c", pdu: {proto: ICMP echo request, source address: 192.168.1.10, destination: 192.168.2.10, TTL: 64}}
  - caption: pe1's VRF route for 192.168.2.0/24 points at asbr1 with VPN label 144. asbr1 is one hop away, so LDP gives implicit null (Penultimate Hop Popping, PHP) and pe1 pushes just one label.
    send:
      - {from: pe1, to: asbr1, label: "[144] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "144, S=1", destination: 192.168.2.10}}
  - caption: asbr1 looks up label 144 in its Label Forwarding Information Base (LFIB). Its action is "pop and look up in VRF cust-a". The VRF route for 192.168.2.0/24 points out eth2.100, so the packet leaves with an 802.1Q tag, VLAN 100, and no label.
    send:
      - {from: asbr1, to: asbr2, label: "VLAN 100 · IP", color: "#e8590c", pdu: {proto: 802.1Q + IPv4, VLAN ID: 100, label: none, destination: 192.168.2.10}, new: [VLAN ID, label]}
  - caption: asbr2 receives it in its VRF cust-a, like a PE receiving a customer packet. Its VRF route points at pe2 with pe2's VPN label 80; PHP again leaves only that one label.
    send:
      - {from: asbr2, to: pe2, label: "[80] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "80, S=1", destination: 192.168.2.10}, new: [label]}
  - caption: pe2 pops 80, looks up 192.168.2.10 in VRF cust-a and delivers the packet on eth2.
    send:
      - {from: pe2, to: h2, label: "IP", color: "#e8590c"}
```

**Predict.** On the `asbr1–asbr2` link, will a capture show an MPLS header, an 802.1Q tag, both, or neither?

Run **Steady ping h1 → h2 (30 s)** in the **Tests** panel and open **Capture** on `asbr1:eth2` (no filter), then on `asbr2:eth1` with the **MPLS** preset. Or capture in a terminal:

```bash on:asbr1
timeout 5 tcpdump -enni eth2 -c2 vlan
```

```text
ethertype 802.1Q (0x8100), length 102: vlan 100, p 0, ethertype IPv4 (0x0800), 192.168.1.10 > 192.168.2.10: ICMP echo request, id 338, seq 4, length 64
```

```bash on:asbr2
timeout 5 tcpdump -enni eth1 -c2 mpls
```

```text
ethertype MPLS unicast (0x8847), length 102: MPLS (label 80, tc 0, [S], ttl 61) 192.168.1.10 > 192.168.2.10: ICMP echo request, id 338, seq 7, length 64
```

```figure
type: stack
title: The echo request sent by h1, hop by hop, in option A
layers:
  - {name: Ethernet, bytes: 14}
  - {name: 802.1Q tag, bytes: 4}
  - {name: VPN label, bytes: 4}
  - {name: IPv4, bytes: 20}
hops:
  - {at: "h1 → pe1", values: {IPv4: "TTL 64"}, drop: [802.1Q tag, VPN label]}
  - {at: "pe1 → asbr1", values: {VPN label: "label 144", IPv4: "TTL 63"}, drop: [802.1Q tag]}
  - {at: "asbr1 → asbr2", values: {802.1Q tag: "VID 100", IPv4: "TTL 62"}, drop: [VPN label]}
  - {at: "asbr2 → pe2", values: {VPN label: "label 80", IPv4: "TTL 61"}, drop: [802.1Q tag]}
  - {at: "pe2 → h2", values: {IPv4: "TTL 60"}, drop: [802.1Q tag, VPN label]}
```

### What happened

The border link carries an ordinary tagged IP packet. Labels are local to each AS: `asbr1` ended AS 65001's Label Switched Path (LSP) by popping label 144 and doing an IP lookup in its VRF, and `asbr2` started a new one. Your label numbers may differ; the shape won't.

That plain hand-off is option A's strength and its cost. Strength: nothing about one provider's MPLS is trusted by the other; each can filter, police and account for the customer's traffic per VLAN, as at any customer port. Cost: the ASBR is a full PE for **every** shared customer. Look at what `asbr1` holds for this one customer:

```on:asbr1
show bgp vrf cust-a ipv4 unicast summary
show ip route vrf cust-a
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.4.1        4      65002         6         7        2    0    0 00:01:12            1        2 asbr2 (VRF cust-a,
B>  192.168.1.0/24 [200/0] via 10.255.0.1 (vrf default) (recursive), label 80, weight 1
B>* 192.168.2.0/24 [20/0] via 10.0.4.1, eth2.100, weight 1
```

One VRF, one VLAN, one BGP session and a full copy of the customer's routes, for one customer. A thousand shared customers means a thousand of each on both ASBRs. That is a manageable price for a handful of VPNs and a heavy one for thousands.

Putting all those VRFs on one router also ties the customers' fates together. If one VRF fills up with too many routes, the ASBR can run short of memory, and then every VPN on it suffers. RFC 4381, a security analysis of these VPNs, therefore tells providers to size the ASBRs properly and to limit the number of prefixes per VRF ([RFC 4381 §4.2](https://www.rfc-editor.org/rfc/rfc4381.html#section-4.2)). The Security lens below shows that limit.

```quiz
question: "A provider pair shares 2,000 VPNs over option A. What grows on each ASBR with every new VPN?"
choices:
  - text: "Only the number of VPNv4 routes"
    why: "Option A carries no VPNv4 between the ASBRs; each VPN needs its own VRF, subinterface and eBGP session as well as the routes."
  - text: "A VRF, a subinterface and an eBGP session, plus that VPN's routes"
    correct: true
    why: "Each ASBR acts as a PE with the other as a CE, so all per-customer PE state lives on it."
  - text: "Nothing: the ASBRs just switch labels"
    why: "That describes option B or C. In option A the ASBR pops the label and routes in the customer's VRF."
```

## Summary

- Two edge routers in different autonomous systems (ASes) can't share an internal BGP session or a route reflector, so VPN routes need an agreed way across the border.
- RFC 4364 gives three options. They differ in what the two border routers exchange.
- In option A each border router treats the other as a customer: an ordinary external BGP session runs inside the customer's VRF, over a subinterface of its own.
- Routes cross as plain IPv4 prefixes and packets cross as plain IP. Each provider's labels, Route Distinguishers and loopbacks stay at home.
- The far border router re-exports the route under its own Route Distinguisher and label, so the edge router sees it as if the site were attached there.
- The cost is one VRF, one subinterface and one BGP session per customer on both border routers.
- You joined the two sites this way and captured a tagged IP packet without any label on the border. You also saw the other provider's Route Target ride along, which a careful provider strips.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| ASBR | Autonomous System Boundary Router, the router at the edge of one provider that connects to the other | Scenario |
| External BGP (eBGP) | BGP between routers in different ASes | Why a VPN would cross two providers |
| Option A | Back-to-back VRFs: plain IPv4 routes over one session per customer | Option A in one sentence |
| Option B | The border routers exchange VPNv4 routes over one session for all VPNs | Why a VPN would cross two providers |
| Option C | The border routers exchange only labeled loopbacks and nothing about VPNs | Why a VPN would cross two providers |
| VPN label | The number the advertising PE wants on arriving packets, so it knows which VRF to use | A quick reminder of the VPN pieces |
| Re-export | The border router sends the route into its own AS with its own RD, RT, label and next hop | A route's journey in option A, step by step |
| VLAN subinterface | The tagged interface that marks border traffic as one customer's | Option A in one sentence |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-inter-as-option-a
```

## Security lens

- Option A is the most isolating option: the other provider can only send IP packets into a VRF on a VLAN, exactly like a customer.
- What leaks: extended communities, as you saw. An RT riding in on an eBGP route could make your own VRF export it with RTs you didn't choose.
- Notice it: `show bgp vrf cust-a ipv4 unicast 192.168.2.0/24` on `asbr1` lists every Extended Community that arrived.
- Stop it: an inbound route-map on the VRF session with `set extcommunity none`, plus a prefix limit (`neighbor 10.0.4.1 maximum-prefix 100`) so a mistake in the other AS can't flood your VRF.

## Further consideration

1. Option A needs a separate VLAN per VPN on the border. What happens when two ASBRs share 5,000 VPNs and the 802.1Q VLAN ID space is 4,094?
2. Quality of service is easy to apply per customer on the option A border, and hard in options B and C. Why?

## Reference

- [RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10): the three inter-AS options, (a) back-to-back VRFs (whole lab)
- [RFC 2547 §4.2.2](https://www.rfc-editor.org/rfc/rfc2547.html#section-4.2.2): E. Rosen and Y. Rekhter, BGP/MPLS VPNs, March 1999: the single inter-AS method of the first specification (Introduction)
- [RFC 4381 §4.2](https://www.rfc-editor.org/rfc/rfc4381.html#section-4.2): M. Behringer, Analysis of the Security of BGP/MPLS IP VPNs, February 2006: separation, memory and trust in option A (Concepts, Part 2)
- [RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1): removing RTs a CE isn't allowed to attach (Part 1)
- [RFC 4364 §4.2–4.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.2): RDs, VPN-IPv4 routes and Route Targets (Concepts)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): the label stack entry (Concepts figure)
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): default eBGP route propagation behavior without policies, and the reason for it in [§1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1) (Task 1)
- [FRR BGP documentation, L3VPN VRFs](https://docs.frrouting.org/en/latest/bgp.html#l3vpn-vrfs): `rd vpn export`, `rt vpn both`, `import vpn`/`export vpn` (Part 1); fast external failover, on by default (Going deeper)
