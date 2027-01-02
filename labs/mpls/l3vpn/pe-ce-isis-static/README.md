# PE–CE routing with IS-IS and static routes

## Introduction

**The problem.** Not every customer wants to speak the Border Gateway Protocol (BGP) to its provider. Some run their
own routing protocol, and some small sites run none at all. The Provider Edge (PE) router has to
learn their routes anyway, and keep them in the customer's own table.

A PE has two jobs here. It must learn which addresses live behind each customer site, and it must tell each site how to reach the others.

**Where it came from.** `mpls-reading-l3vpn-architecture` tells where the Layer 3 Virtual Private
Network (L3VPN) design came from. The first Request for Comments (RFC) on it, written by Eric Rosen and Yakov Rekhter at
Cisco in 1999, rated BGP highest as the customer protocol
([RFC 2547 §6](https://www.rfc-editor.org/rfc/rfc2547.html#section-6)). Intermediate System to
Intermediate System (IS-IS) is older than the VPN design. In December 1990 Ross Callon of Digital Equipment Corporation published RFC 1195, which added the Internet Protocol (IP) to IS-IS. People then expected IP and Open Systems Interconnection (OSI) protocols to run side by side for a long time, and he argued that one protocol for both needs fewer resources than running two ([RFC 1195 §1.5](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.5)).

**Where this lab fits.** This is the last lab of the `mpls-l3vpn` series, after
`mpls-l3vpn-tc-bits`. `mpls-l3vpn-pe-ce-ospf` already replaced BGP with Open Shortest Path First
(OSPF) at one site; here one site speaks IS-IS and another uses static routes, and the last section
compares all four choices. The `mpls-l3vpn-topologies` series comes next in the module.

## Before you start

- `mpls-l3vpn-tc-bits`: the last step before this one. Customer A's sites reach each other end to end; `pe2` and `ce2` run two customer routing protocols in `cust-a`.
- From the earlier labs in this series: a separate routing table per customer, exported customer routes, and redistribution between a customer's routing protocol and the Border Gateway Protocol (BGP).

## Scenario

Customer A's two sites already reach each other over external Border Gateway Protocol (BGP) sessions, eBGP for short. Since `mpls-l3vpn-pe-ce-ospf`, site 2 also runs Open Shortest Path First (OSPF) with `pe2`.

Now the customer asks for two more styles of Provider Edge–Customer Edge (PE–CE) routing:

- Site 1's network team runs Intermediate System to Intermediate System (IS-IS), and wants to speak it to `pe1`.
- Site 2 has a small stub Local Area Network (LAN) behind `ce2`, `192.168.22.0/24`. It should be reached with plain static routes and no protocol at all.

Both PEs keep the customer in the Virtual Routing and Forwarding (VRF) table `cust-a`. Every address is Internet Protocol (IP) version 4.

| Node | Role | Loopback (`lo`) | PE–CE link (VRF `cust-a` on the PE) | New in this lab |
|------|------|-----------------|------------------------------------|-----------------|
| `pe1` | PE 1, Autonomous System (AS) 65000 | `10.255.0.1/32` | `eth2` `10.0.11.0/31` → `ce1` | IS-IS instance `cust-a` in VRF `cust-a`, Network Entity Title (NET) `49.0101.0000.0000.0001.00` |
| `ce1` | Site 1 CE, AS 65100 | `10.255.0.4/32`, `10.255.101.1/32` | `eth1` `10.0.11.1/31` → `pe1` | IS-IS instance `site1`, NET `49.0101.0000.0000.0004.00`; `10.255.101.1/32` only in IS-IS |
| `pe2` | PE 2, AS 65000 | `10.255.0.3/32` | `eth2` `10.0.12.0/31` → `ce2` | static `192.168.22.0/24` via `10.0.12.1` in VRF `cust-a` |
| `ce2` | Site 2 CE, AS 65100 | `10.255.0.5/32`, `10.255.102.2/32`, `192.168.22.1/24` | `eth1` `10.0.12.1/31` → `pe2` | stub LAN `192.168.22.1/24` on `lo`, static default via `10.0.12.0` |

## Concepts for this lab

For the wider picture of Layer 3 Virtual Private Networks (L3VPNs), read `mpls-reading-l3vpn-architecture`. Everything this lab needs is taught here.

### What a PE–CE protocol has to do

Request for Comments (RFC) 4364 §7 lists the ways a PE can learn a site's routes: static configuration, the Routing Information Protocol (RIP), OSPF or eBGP. Whatever the method, the PE puts the routes into the site's VRF table. From there they go into Multiprotocol BGP (MP-BGP) as VPN-IPv4 (VPNv4) routes, with a Route Distinguisher (RD) and a Route Target (RT). §7 is blunt about one thing: routes from a VPN site are never leaked into the provider's own Interior Gateway Protocol (IGP).

**Why offer a choice at all?** Because the two sides may want different things. RFC 4364 §7 lists the advantages of eBGP: unlike the other methods it needs no extra routing instances on the PE, and BGP was designed for passing routes between systems run by different administrations. But it also admits that BGP "may be something new" for the customer's staff ([RFC 4364 §7](https://www.rfc-editor.org/rfc/rfc4364.html#section-7)). The first RFC on the design was blunter and called BGP "by far the best technique" from a purely technical point of view ([RFC 2547 §6](https://www.rfc-editor.org/rfc/rfc2547.html#section-6)).

In the lesson's own reading, every other method on the list trades some of that for a site that is simpler to run.

The other direction is RFC 4364 §8: the PE tells the CE about the other sites. The RFC adds that in most cases it is enough for the PE to give the CE a default route. That sentence is the whole design of Part 2.

IS-IS is not in §7's list, but nothing in the architecture depends on which protocol it is. The PE only needs a routing process in the VRF whose routes it can redistribute into BGP and back. That is exactly what you did with OSPF in `mpls-l3vpn-pe-ce-ospf`.

<details class="deeper"><summary>Going deeper: the IS-IS standard that never came</summary>

Someone did try to write the missing specification. In April 2003 Sheng Cheng, Liu Yu and Li Defeng of Huawei, with Chen Yunqing of China Telecommunication, submitted an Internet-Draft on using IS-IS between PE and CE in Multiprotocol Label Switching (MPLS) VPNs. It was an individual draft and it expired without becoming an RFC ([IETF Datatracker](https://datatracker.ietf.org/doc/draft-sheng-isis-bgp-mpls-vpn/)).

Its basic solution is the one in this lab: one IS-IS instance per VRF, with redistribution to and from BGP. Its authors then list what that leaves unsolved ([draft §3–§4](https://datatracker.ietf.org/doc/html/draft-sheng-isis-bgp-mpls-vpn-00)):

- Routes from other sites can't be told apart from routes that are really external.
- If two sites also have a direct "backdoor" link, IS-IS prefers it to the VPN.
- With a backdoor link, routes can loop, because both PEs put BGP routes into IS-IS.

These are the same problems RFC 4577 solves for OSPF. The draft proposed similar cures: BGP extended communities for the IS-IS details, a sham link, and the up/down bit against loops. The lesson's own advice: without an agreed standard, plan on filters at any IS-IS site that has a second way out.

</details>

### IS-IS in brief

IS-IS is a link-state protocol like OSPF. Each router describes itself in one advertisement and floods it. Every router then runs Shortest Path First (SPF) on the collected map.

The names look unlike anything else in an IP network, and there is a reason. IS-IS was developed in the International Organization for Standardization (ISO) for a different protocol family, Open Systems Interconnection (OSI). RFC 1195 added IP to it later. The packets kept their OSI form, so even an IP-only router needs an OSI-style address, which IS-IS uses and nothing else does ([RFC 1195 §3.3](https://www.rfc-editor.org/rfc/rfc1195.html#section-3.3)).

Three pieces matter in this lab:

- **The NET** names the router. `49.0101.0000.0000.0004.00` is area `49.0101`, system ID `0000.0000.0004` and the trailing `00`. The system ID is the router's identity in every IS-IS packet.
- **Hellos (IIHs).** On a point-to-point link the two routers exchange IS-IS Hellos (IIHs) until each lists the other. Then the adjacency is `Up`.
- **The Link State PDU (LSP).** An IS-IS packet is called a Protocol Data Unit (PDU). Each router floods one LSP listing its neighbors and its prefixes. Prefixes travel in Type-Length-Value (TLV) 135, the Extended IP Reachability TLV (RFC 5305 §4).

**Why a new TLV?** RFC 1195's original entries had a metric that only went from 0 to 63, a limit the authors wanted to remove. They also had no way to mark a prefix that was being passed down from level 2 to level 1, and without a mark such a prefix could be advertised back up, which risks forwarding loops ([RFC 5302 §2](https://www.rfc-editor.org/rfc/rfc5302.html#section-2)). TLV 135 fixes both, with a 32-bit metric and one up/down bit ([RFC 5305 §4](https://www.rfc-editor.org/rfc/rfc5305.html#section-4)). In the entry below, the first two fields are those two fixes:

```figure
type: header
title: One TLV 135 entry in ce1's LSP, for 10.255.101.1/32
note: "Layout from RFC 5305 §4."
fields:
  - {name: Metric, bits: 32, value: 10, about: "Cost to reach the prefix from the advertising router"}
  - {name: U/D, bits: 1, value: 0, about: "Up/down bit: set when a prefix is leaked down from level 2 to level 1, to stop loops between levels"}
  - {name: S, bits: 1, value: 0, short: S, about: "Sub-TLVs follow"}
  - {name: Prefix length, bits: 6, value: 32, highlight: true}
  - {name: Prefix, bytes: "0-4", value: "10.255.101.1", highlight: true, about: "Only as many bytes as the prefix length needs"}
```

`show isis database detail` prints each entry as one line, `Extended IP Reachability: 10.255.101.1/32 (Metric: 10)`. Both routers here are `level-2-only`, so there is one level and the U/D bit stays 0.

### Why the PE needs one IS-IS instance per VRF

`pe1` already runs IS-IS: instance `core`, in the default VRF. It carries the provider's loopbacks for the Label Distribution Protocol (LDP) and BGP. Could `ce1` just join it? No:

- `ce1`'s LSPs would flood through `p1` and `pe2`.
- Customer prefixes would land in the provider's global table.
- Two customers using the same `10.0.0.0/8` would collide.

An LSP has no field that says "this belongs to VRF `cust-a`".

So the PE runs a second, separate instance bound to the VRF (`router isis cust-a vrf cust-a`). It has its own adjacencies, its own Link-State Database (LSDB) and its own SPF. It installs routes into the VRF's table only. RFC 4364 §7 says the same of OSPF: a PE with OSPF CEs in several VPNs must run several instances.

RFC 4577 gives the reason as security: separate instances keep routes from leaking by accident between the backbone and a VPN, or between two VPNs ([RFC 4577 §6](https://www.rfc-editor.org/rfc/rfc4577.html#section-6)). FRRouting (FRR), the routing software here, lets the second instance reuse the system ID `0000.0000.0001`, since the two never meet.

eBGP avoids all this: one BGP process holds every VRF. §7 lists exactly that among eBGP's advantages: unlike the IGPs, it needs no extra routing instances to talk to many CEs. That is the running cost of an IGP on the PE–CE link. As the lesson's own example, a PE with fifty IS-IS customers keeps fifty sets of adjacencies and databases, and runs SPF for each one when that customer's network changes.

### Static routes, and what they can't see

A static route is a line of configuration: "`192.168.22.0/24` is behind `10.0.12.1`." It sends no packets, so it costs nothing, and it never learns anything. Suppose the network behind `10.0.12.1` disappears, but `10.0.12.1` itself still answers. The route stays, and traffic is thrown at a dead end.

That silence is also its strength. A CE that sends no routing messages can't flood the PE with them, whether by mistake or on purpose. An analysis of BGP/MPLS VPN security, written by Michael Behringer of Cisco, compares the options. It calls a static route that points at an interface "the most secure option", at the price of more configuration, since the CE then doesn't need to know any address in the provider's network ([RFC 4381 §3.3](https://www.rfc-editor.org/rfc/rfc4381.html#section-3.3)).

So the choice is not simply old against modern: you give up news of failures and get a smaller attack surface.

FRR's `staticd` installs the route only while it can resolve the next hop. Written as `ip route 192.168.22.0/24 10.0.12.1 eth2`, the route is bound to `eth2` (FRR static routing documentation). So it goes away when `eth2` goes down. What a static route never notices is a failure past the next hop.

## Part 1 — IS-IS between pe1 and ce1

**Why.** Site 1 runs IS-IS inside its own network. If `ce1` can speak IS-IS to `pe1`, the site's routers need no BGP and no redistribution of their own: the PE does the translation.

**How.** `pe1` learns `ce1`'s LSP, runs SPF in the `cust-a` instance, and installs `10.255.101.1/32` as an IS-IS route (`I`) in VRF `cust-a`. `redistribute isis` under `router bgp 65000 vrf cust-a` copies it into the VRF's BGP table. That table exports it as VPNv4, as in `mpls-l3vpn-rd-rt-labels`. In the other direction, `redistribute ipv4 bgp level-2` under the IS-IS instance puts every BGP route of the VRF into `pe1`'s own LSP, as TLV 135 entries.

```mermaid
flowchart LR
  ce1["ce1<br/>IS-IS site1"] -->|"LSP: 10.255.101.1/32"| isis["pe1 IS-IS<br/>cust-a"]
  isis -->|"redistribute isis"| bgp["pe1 BGP<br/>vrf cust-a"]
  bgp -->|"VPNv4"| pe2["pe2 → ce2<br/>eBGP, OSPF"]
  bgp -->|"redistribute bgp"| isis
```

```show
title: "ce1's IS-IS prefix becomes a VPN route"
text: Simulated with this lab's values, Task 1. Label numbers are from our run; yours may differ.
simulate:
  - caption: ce1 floods its LSP to pe1. Among its TLV 135 entries is 10.255.101.1/32, a loopback that ce1 does not put into BGP.
    send:
      - {from: ce1, to: pe1, label: "LSP ce1.00-00", color: "#1c7ed6", pdu: {proto: IS-IS L2 LSP, LSP ID: ce1.00-00, Area: "49.0101", TLV 135: "10.255.101.1/32 metric 10"}, tag: [TLV 135]}
  - caption: pe1's cust-a instance runs SPF and installs the route at metric 20 (its link cost 10 plus 10). redistribute isis copies it into BGP in VRF cust-a, which exports it as VPNv4.
    send:
      - {path: [pe1, p1, pe2], label: "VPNv4 UPDATE", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), RD: "10.255.0.1:100", NLRI: 10.255.101.1/32, RT: "65000:100", MED: 20, origin: "incomplete", label: 144}, tag: [RD, NLRI, MED]}
  - caption: pe2 imports it into cust-a and hands it to ce2 over eBGP (and, since the OSPF lab, as an OSPF external). Site 2 never sees IS-IS.
    send:
      - {from: pe2, to: ce2, label: "eBGP UPDATE", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 10.255.101.1/32, AS path: "65000", MED: 20}}
```

**Predict:** `ce1` already has eBGP with `pe1`. After Task 1 it will also hear site 2's LAN `192.168.2.0/24` in IS-IS from `pe1`. Which of the two routes will `ce1` use, and why?

**Task 1.** On `ce1`, add the loopback `10.255.101.1/32` and run IS-IS instance `site1` on `lo` and `eth1`. On `pe1`, run a second IS-IS instance `cust-a` in VRF `cust-a` on `eth2`, and redistribute in both directions.

```on:ce1
configure terminal
interface lo
 ip address 10.255.101.1/32
 ip router isis site1
 isis passive
exit
interface eth1
 ip router isis site1
 isis network point-to-point
 no isis hello padding
exit
router isis site1
 net 49.0101.0000.0000.0004.00
 is-type level-2-only
 metric-style wide
exit
end
```

```on:pe1
configure terminal
interface eth2 vrf cust-a
 ip router isis cust-a
 isis network point-to-point
 no isis hello padding
exit
router isis cust-a vrf cust-a
 net 49.0101.0000.0000.0001.00
 is-type level-2-only
 metric-style wide
 redistribute ipv4 bgp level-2
exit
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  redistribute isis
 exit-address-family
exit
end
```

`isis passive` advertises `lo`'s prefixes without sending Hellos on it. `no isis hello padding` matches the core links: FRR otherwise pads every Hello to the interface's Maximum Transmission Unit (MTU). `metric-style wide` is FRR's default (so `show running-config` omits it) and selects TLV 135.

```show
title: IS-IS Hellos between pe1 and ce1
text: Live, once Task 1 is in. A point-to-point Hello each way about every 3 seconds; LSPs cross when a prefix changes.
live:
  link: pe1:eth2
  filter: isis
  match: "Hello|IIH|LSP|CSNP|PSNP"
  label: IS-IS
  color: "#1c7ed6"
```

Check the adjacency and the two instances on `pe1`:

```on:pe1
show isis vrf cust-a neighbor
show isis summary
show isis vrf cust-a summary
```

```text
Area cust-a:
 System Id           Interface   L  State         Holdtime SNPA
 ce1                 eth2        2  Up            29       2020.2020.2020
```

How to read it:

- `System Id` shows `ce1`, not `0000.0000.0004`. FRR maps system IDs to the names routers advertise in their LSPs (the dynamic hostname TLV, RFC 5301). Before it, operators kept a table of IDs and names by hand on every router, and the RFC notes how easily those went out of date ([RFC 5301 §2](https://www.rfc-editor.org/rfc/rfc5301.html#section-2)).
- `L 2` is the level.
- `Holdtime` counts down from 30 seconds, and every Hello refreshes it.
- The Subnetwork Point of Attachment (SNPA) is a placeholder on a point-to-point link, which has no Media Access Control (MAC) address to name.

`show isis summary` prints `vrf : default`, `Area core`. The `vrf cust-a` form prints `vrf : cust-a`, `Area cust-a`. Both show `System Id : 0000.0000.0001`: two instances, one identity.

Now follow the prefix. `ce1`'s LSP as `pe1` holds it, then the route, then BGP:

```on:pe1
show isis vrf cust-a database detail
show ip route vrf cust-a 10.255.101.1/32
show bgp vrf cust-a ipv4 unicast
```

```text
ce1.00-00                 102   0x00000002  0x1d74    1078    0/0/0
  Area Address: 49.0101
  Hostname: ce1
  Extended Reachability: 0000.0000.0001.00 (Metric: 10)
  Extended IP Reachability: 10.255.0.4/32 (Metric: 10)
  Extended IP Reachability: 10.255.101.1/32 (Metric: 10)
  Extended IP Reachability: 10.0.11.0/31 (Metric: 10)
```

The header line is the LSP ID, its length, sequence number, checksum and remaining lifetime in seconds. `Extended Reachability` (TLV 22) is the link to `pe1`. The three `Extended IP Reachability` lines are TLV 135 entries, one per address on IS-IS interfaces. In the VRF table `pe1` installs `I>* 10.255.101.1/32 [115/20] via 10.0.11.1, eth2`: distance 115, metric 10 + 10. In BGP:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.255.0.4/32    10.0.11.1                0             0 65100 i
 *>  10.255.101.1/32  10.0.11.1               20         32768 ?
```

`?` is origin incomplete (redistributed). `Metric 20` is the IS-IS metric, copied into the Multi-Exit Discriminator (MED). Weight 32768 marks a locally sourced route. `10.255.0.4/32` is also in IS-IS, but `pe1` selects the eBGP copy (distance 20 against 115), and only selected routes are redistributed. At the remote site:

```on:ce2
show ip route 10.255.101.1/32
```

```text
Routing entry for 10.255.101.1/32
  Known via "bgp", distance 20, metric 20, best
  * 10.0.12.0, via eth1, weight 1

Routing entry for 10.255.101.1/32
  Known via "ospf", distance 110, metric 20
    10.0.12.0, via eth1, weight 1
```

Now look from `ce1`, and check your Predict:

```on:ce1
show ip route 192.168.2.0/24
```

```text
Routing entry for 192.168.2.0/24
  Known via "isis", distance 115, metric 10

Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.0.11.0, via eth1, weight 1
```

### What happened

Two IS-IS instances run on `pe1`, never sharing an adjacency or an LSP. `core` carries the provider's loopbacks; `cust-a` carries Customer A.

`ce1`'s TLV 135 entry became an IS-IS route in VRF `cust-a`, then a BGP route with origin `?` and MED 20, then a VPNv4 route. It reached `ce2` twice: as eBGP (from `mpls-l3vpn-vrf-pe-ce`) and as OSPF (from `mpls-l3vpn-pe-ce-ospf`). Three protocols, one prefix.

Back towards site 1, `pe1`'s LSP lists every BGP route of the VRF at metric 0. That includes `ce1`'s own `192.168.1.0/24` and `10.255.0.4/32`; `ce1` keeps those as connected routes. For site 2's prefixes, `ce1` prefers eBGP on administrative distance (20 against 115). A real IS-IS-only site has no eBGP and would use the IS-IS routes.

### What if the prefix disappears?

Take `10.255.101.1/32` off `ce1` and watch `ce2`:

```on:ce1
configure terminal
interface lo
 no ip address 10.255.101.1/32
exit
end
```

```on:ce2
show ip route 10.255.101.1/32
```

In our run `ce2` printed `% Network not in table` within about a second. `ce1` flooded a new LSP without the entry. `pe1`'s SPF removed the route, BGP withdrew it, and the withdrawal crossed the VPN. A routing protocol carries bad news as fast as good news. Put the address back before you go on:

```on:ce1
configure terminal
interface lo
 ip address 10.255.101.1/32
exit
end
```

```quiz
question: "Why does pe1 run IS-IS for ce1 in a separate instance instead of adding eth2 to its core instance?"
choices:
  - text: "Because FRR allows only one interface per IS-IS instance"
    why: "The core instance already has two interfaces, lo and eth1. The limit is about routing tables, not interfaces."
  - text: "Because an LSP has no VRF field: in the core instance, customer prefixes would flood to p1 and pe2 and land in the global table"
    correct: true
    why: "The VRF-bound instance keeps its own LSDB and installs routes only in VRF cust-a, as RFC 4364 §7 requires for OSPF."
  - text: "Because ce1's area 49.0101 differs from the core's 49.0001"
    why: "Level 2 adjacencies form across areas; the area is not what keeps customers apart."
```

```quiz
question: "ce1 has two routes for 192.168.2.0/24, one from IS-IS and one from eBGP. Which does it install, and why?"
choices:
  - text: "IS-IS, because link-state protocols are always preferred"
    why: "Between protocols the router compares administrative distance, not protocol type."
  - text: "eBGP, because its administrative distance (20) is lower than IS-IS's (115)"
    correct: true
    why: "Both point at pe1, so traffic goes the same way; the IS-IS copy waits as a backup."
  - text: "Both, as equal-cost paths"
    why: "Equal-cost paths come from one protocol; routes from different protocols are ranked by distance."
```

## Part 2 — Static routes between pe2 and ce2

**Why.** Many customer sites are stubs: one CE, one link, a LAN or two. Running a protocol there buys little, since there is only one way in and out. RFC 4364 §7 says static routing is likely to be useful only in such stub VPNs, and §8 that a default route is often all the CE needs.

**How.** Each side gets one line. On `pe2`, inside VRF `cust-a`, a static route sends the stub LAN to `ce2`. `redistribute static` gives it to BGP, and from there to every other site. On `ce2`, a static default route sends everything else to `pe2`. Nothing is exchanged between them, so nothing can tell `pe2` when the LAN behind `ce2` fails.

```show
title: "A packet for ce2's stub LAN, after Task 2"
text: Simulated with this lab's values. Label numbers are from our run; yours may differ.
simulate:
  - caption: h1 pings 192.168.22.1. ce1 and pe1 know it only as a VPN route that pe2 redistributed from static.
    send:
      - {path: [h1, ce1, pe1], label: "ICMP echo", color: "#e8590c", pdu: {proto: ICMP echo request, source address: 192.168.1.10, destination: 192.168.22.1}}
  - caption: pe1 pushes the LDP label for pe2 and the VPN label 144; p1 pops the outer label.
    send:
      - {path: [pe1, p1, pe2], label: "[16|144]", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: 16, VPN label: 144, destination: 192.168.22.1}}
  - caption: pe2's static route in VRF cust-a sends it out eth2 to 10.0.12.1. ce2 owns 192.168.22.1 and answers.
    send:
      - {from: pe2, to: ce2, label: "ICMP echo", color: "#e8590c"}
      - {from: ce2, to: pe2, label: "ICMP reply", color: "#c2255c", at: 0.8}
```

**Predict:** After Task 2 you will remove `192.168.22.1` from `ce2`, as if its LAN switch died. Will `pe1` still have a route to `192.168.22.0/24`? What will a traceroute from `h1` show?

**Task 2.** On `ce2`, put the stub LAN address on `lo` and add a default route to `pe2`. On `pe2`, add the static route in VRF `cust-a`, bound to `eth2`, and redistribute static routes into the VRF's BGP.

```on:ce2
configure terminal
interface lo
 ip address 192.168.22.1/24
exit
ip route 0.0.0.0/0 10.0.12.0
end
```

```on:pe2
configure terminal
vrf cust-a
 ip route 192.168.22.0/24 10.0.12.1 eth2
exit-vrf
router bgp 65000 vrf cust-a
 address-family ipv4 unicast
  redistribute static
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: ip route vrf cust-a 192.168.22.0 255.255.255.0 GigabitEthernet2 10.0.12.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_pi/command/iri-cr-book/iri-cr-a1.html
```

The `vrf cust-a` block is FRR's way to scope the route to the VRF. `ip route 192.168.22.0/24 10.0.12.1 eth2 vrf cust-a` at the top level means the same, and is saved in the block form. Check the route on `pe2` and its copy on `pe1`:

```on:pe2
show ip route vrf cust-a static
```

```on:pe1
show bgp ipv4 vpn 192.168.22.0/24
```

```text
S>* 192.168.22.0/24 [1/0] via 10.0.12.1, eth2, weight 1, 00:00:04
```

```text
BGP routing table entry for 10.255.0.3:100:192.168.22.0/24, version 4
  Local
    10.255.0.3 (metric 30) from 10.255.0.3 (10.255.0.3)
      Origin incomplete, metric 0, localpref 100, valid, internal, best (First path received)
      Extended Community: RT:65000:100
      Remote label: 144
```

`[1/0]` is distance 1 (static routes beat every protocol) and metric 0. On `pe1` the route looks like any other: RD `10.255.0.3:100`, origin `?`, no trace of "static". Run the **Ping h1 → ce2's stub LAN (static)** test, or ping from `h1`.

```show
title: ICMP between pe2 and ce2
text: Live. Echo requests and replies on pe2's eth2 while you ping 192.168.22.1 from h1; in the what-if below, the same request crosses again and again.
live:
  link: pe2:eth2
  filter: icmp or icmp6
  match: "request|reply|exceeded"
  label: ICMP
  color: "#e8590c"
```

### What happened

`pe2`'s static route became a BGP route in VRF `cust-a`, then VPNv4, and `pe1` and `ce1` learned it like any other customer prefix. `ce2` needed no specific routes: its default sends replies to `pe2`. (`ce2` also keeps eBGP and OSPF from the earlier steps; a real stub CE would have only the default.)

### What if the stub LAN dies?

Remove the address on `ce2`, then look at `pe1` and trace from `h1`:

```on:ce2
configure terminal
interface lo
 no ip address 192.168.22.1/24
exit
end
```

```on:pe1
show ip route vrf cust-a 192.168.22.0/24
```

```bash on:h1
traceroute -n -q1 -w1 -m10 192.168.22.1
```

```text
 1  192.168.1.1  0.099 ms
 2  10.0.11.0  0.073 ms
 3  *
 4  10.0.12.1  0.275 ms
 5  10.0.12.0  0.117 ms
 6  10.0.12.1  0.149 ms
 7  10.0.12.0  0.091 ms
```

`pe1` still has the route. `pe2`'s next hop `10.0.12.1` is alive, so the static route stays and is still advertised. The packet reaches `ce2`, which has no route for `192.168.22.1` any more and follows its default back to `pe2`. `pe2` sends it to `ce2` again. They bounce it until the Time to Live (TTL) runs out (`ping` reports `Time to live exceeded`). Hop 3 is `p1`, which stays silent: it is BGP-free, so it has no route to `h1` for its error message. Restore the address:

```on:ce2
configure terminal
interface lo
 ip address 192.168.22.1/24
exit
end
```

```show
title: "The stub LAN fails: pe2 and ce2 bounce the packet"
text: Simulated. ce2 has lost 192.168.22.1; pe2's static route still points at ce2, and ce2's default points at pe2. n is whatever TTL the packet has left on arrival.
simulate:
  - caption: pe2's static route still says 192.168.22.0/24 is behind 10.0.12.1, so it forwards the packet to ce2.
    send:
      - {from: pe2, to: ce2, label: "TTL n", color: "#e8590c", pdu: {proto: IPv4, destination: 192.168.22.1, TTL: "n"}}
  - caption: ce2 has no route for 192.168.22.1 any more. Its default route sends the packet back to pe2.
    send:
      - {from: ce2, to: pe2, label: "TTL n-1", color: "#e8590c", pdu: {proto: IPv4, destination: 192.168.22.1, TTL: "n-1"}, new: [TTL]}
  - caption: pe2 sends it to ce2 again; each router takes one off the TTL.
    send:
      - {from: pe2, to: ce2, label: "TTL n-2", color: "#e8590c"}
      - {from: ce2, to: pe2, label: "TTL n-3", color: "#e8590c", at: 0.8}
  - caption: The TTL runs out and the router drops the packet, sending ICMP Time Exceeded towards h1. Nothing ever tells pe2 the LAN is gone.
    send:
      - {from: pe2, to: ce2, label: "TTL 1", color: "#c92a2a", drop: "TTL exceeded"}
```

### What if the link fails?

Take `pe2–ce2` down (right-click the link, or `labctl link mpls-l3vpn-pe-ce-isis-static pe2:eth2 down`). Run `show ip route vrf cust-a 192.168.22.0/24` on `pe1` again, then bring the link up. This time `pe1` prints `% Network not in table`. With `eth2` down, `pe2` removed the bound static route, and BGP withdrew it. The static route sees its own link and nothing beyond it.

<details class="deeper"><summary>Going deeper: the same route without eth2</summary>

We first wrote the route as `ip route 192.168.22.0/24 10.0.12.1`, without the interface, and pulled the link. The route stayed, now `S> ... via 10.0.12.1 (recursive)` and `unreachable (ICMP unreachable)`. `pe1` kept it too, with a new VPN label, because `pe2` has allocated labels per next hop since `mpls-l3vpn-label-allocation`.

Why did it stay? The VRF has a catch-all `unreachable` default route (from `mpls-l3vpn-vrf-pe-ce`). And FRR resolves next hops through a default route in the `traditional` profile this lab uses: `show ip nht vrf cust-a` prints `Resolve via default: on` (FRR zebra documentation, `ip nht resolve-via-default`). So `10.0.12.1` "resolved" through the unreachable default, and the route never went away. Binding the route to `eth2` stops that.

FRR can also watch the next hop with Bidirectional Forwarding Detection (BFD): `ip route ... bfd` removes the route from the Routing Information Base (RIB) when the session goes down (FRR BFD documentation). That catches a dead CE, but still not a dead LAN behind a live CE. This lab's nodes don't run `bfdd`.

</details>

### Four PE–CE choices side by side

Built from what you saw in this series:

| | eBGP (`mpls-l3vpn-vrf-pe-ce`) | OSPF (`mpls-l3vpn-pe-ce-ospf`) | IS-IS (Part 1) | Static (Part 2) |
|---|---|---|---|---|
| What runs on the PE | one BGP process, a neighbor per VRF | an `ospfd` instance per VRF | an `isisd` instance per VRF | one line per prefix |
| Into VPNv4 | directly | `redistribute ospf` | `redistribute isis` | `redistribute static` |
| What `ce1`/`ce2` sees | BGP routes, AS path `65000` | Type 5 externals (`N E2`) | TLV 135 entries in `pe1`'s LSP | only its default |
| Notices a dead prefix | yes, withdrawal | yes, new advertisement | yes, about a second here | no: traffic loops |
| Best for | most sites, multihoming | OSPF shops, few routes | IS-IS shops | single-homed stubs |

```quiz
question: "ce2's stub LAN fails but ce2 and the pe2–ce2 link stay up. What does pe1 do?"
choices:
  - text: "It removes 192.168.22.0/24 when pe2's static route goes inactive"
    why: "The static route's next hop 10.0.12.1 still answers, so the route stays active and advertised."
  - text: "It keeps the route, and traffic loops between pe2 and ce2 until the TTL expires"
    correct: true
    why: "pe2 sends the packet to ce2, ce2's default sends it back; no protocol tells pe2 the LAN is gone."
  - text: "It removes the route after the BGP hold timer expires"
    why: "The iBGP session between pe1 and pe2 stays up; nothing about it changed."
```

```quiz
question: "Why does the solution bind pe2's static route to eth2?"
choices:
  - text: "Without it, FRR can't route a VRF static to a connected next hop"
    why: "The route without the interface worked too; it only behaved differently when the link failed."
  - text: "So that the route goes away when eth2 goes down, instead of resolving through the VRF's unreachable default"
    correct: true
    why: "With resolve-via-default on, an unbound next hop resolved through the catch-all default, and pe2 kept advertising the prefix."
  - text: "So that ce2 learns the route back over eBGP"
    why: "The interface only affects pe2's own route; ce2 needs only its default."
```

## Implementation notes

- **FRR 10.4.1 accepts `router isis NAME vrf VRF`** with an interface in that VRF, and keeps it apart from the default-VRF instance: `show isis summary` and `show isis vrf cust-a summary` show one each. The isisd documentation warns that FRR does not yet support several IS-IS processes; that limit is within one VRF, since one instance per VRF worked here.
- **Redistributed BGP routes enter IS-IS at metric 0** (`Extended IP Reachability: 192.168.2.0/24 (Metric: 0)` in `pe1`'s LSP); `redistribute ... metric` sets another value. The other way, the IS-IS metric becomes the BGP MED.
- **Nothing in the VPNv4 route says which PE–CE protocol** produced it: unlike OSPF's RFC 4577 communities, there is no standard for IS-IS. `10.255.101.1/32` carries only `RT:65000:100`.

## Summary

- A PE must learn which addresses live at each site and tell each site how to reach the others. The method can differ from site to site.
- RFC 4364 doesn't list IS-IS as a customer protocol, but the architecture only needs a routing process in the VRF whose routes can be redistributed into BGP and back.
- The PE runs a separate IS-IS instance per VRF, because an IS-IS packet has no field that names a VRF. The running cost is a set of adjacencies and a database for each customer.
- External BGP needs no extra instances: one BGP process holds every VRF.
- A static route sends nothing and learns nothing. It can go away when its own link fails, but it never notices a failure past the next hop.
- Static routing suits a stub site with one link, where a default route is often all the customer router needs.
- You carried one IS-IS prefix and one static prefix across the VPN. When the IS-IS prefix disappeared, the remote site lost it within about a second. When the static one's network died, packets looped until their Time to Live ran out.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| IS-IS instance per VRF | A separate IS-IS process with its own adjacencies and database, bound to one VRF | Why the PE needs one IS-IS instance per VRF |
| Network Entity Title (NET) | The OSI-style address that names an IS-IS router: area, system ID and a trailing 00 | IS-IS in brief |
| Link State PDU (LSP) | The advertisement in which an IS-IS router lists its neighbors and prefixes | IS-IS in brief |
| TLV 135 | The entry that carries one IP prefix with a 32-bit metric and an up/down bit | IS-IS in brief |
| Redistribution | Copying routes from one routing protocol into another | What a PE–CE protocol has to do |
| Static route | A configured line that says where a prefix is; it never learns anything | Static routes, and what they can't see |
| Bound static route | A static route tied to an interface, so it goes away when that interface goes down | Static routes, and what they can't see |
| Stub site | A site with one customer router and one link, so one way in and out | Part 2 — Static routes between pe2 and ce2 |
| Administrative distance | The number that ranks routes from different protocols; the lowest wins | Part 1 — IS-IS between pe1 and ce1 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-pe-ce-isis-static
```

## Security lens

- **IS-IS gives the CE a vote.** `ce1` can put any prefix into its LSP, say another site's `192.168.2.0/24` as a /32 more-specific, and `pe1` turns it into a VPN route for every site. Static PE–CE gives the customer no vote at all.
- **Notice it:** `show isis vrf cust-a database detail` on `pe1` lists every prefix the CE advertises; `show bgp vrf cust-a ipv4 unicast` shows which of them reached BGP (origin `?`, weight 32768).
- **Stop it:** filter `redistribute isis` with a route map that permits only the site's prefixes, and authenticate the adjacency (`isis password md5 …` on the interface, or `area-password md5 …`; FRR isisd documentation).
- **Static's own risk** is staleness: a forgotten route keeps attracting traffic into a loop like the one you made, so pair it with monitoring of the site.

## Further consideration

1. Site 1 adds a second router behind `ce1`, also in IS-IS area `49.0101`. What does it see of site 2's routes, and would you still redistribute every BGP route into IS-IS?
2. A stub site gets a second link to a different PE. Why does static routing stop being a good fit, and which of the other three choices would you move to?

## Reference

- [RFC 4364 §7](https://www.rfc-editor.org/rfc/rfc4364.html#section-7): how PEs learn routes from CEs (static, RIP, OSPF, eBGP), several OSPF instances for CEs in different VPNs, eBGP needing no extra instances, no leaking into the backbone IGP (Concepts, Parts 1–2)
- [RFC 2547 §6](https://www.rfc-editor.org/rfc/rfc2547.html#section-6), E. Rosen and Y. Rekhter, BGP/MPLS VPNs, March 1999: the first RFC's view of BGP as the PE–CE protocol (Introduction, Concepts)
- [RFC 4577 §6](https://www.rfc-editor.org/rfc/rfc4577.html#section-6): why OSPF instances on a PE must be independent (Concepts)
- [RFC 4381 §3.3](https://www.rfc-editor.org/rfc/rfc4381.html#section-3.3), M. Behringer, Analysis of the Security of BGP/MPLS IP VPNs, February 2006: static and dynamic PE–CE routing compared (Concepts)
- [RFC 1195 §1, §1.5, §3.3](https://www.rfc-editor.org/rfc/rfc1195.html#section-1), R. Callon, Use of OSI IS-IS for Routing in TCP/IP and Dual Environments, December 1990: where IS-IS came from, why one protocol for both families, OSI-style addresses on IP-only routers (Concepts)
- [ISIS as the PE/CE Protocol in BGP/MPLS VPNs](https://datatracker.ietf.org/doc/html/draft-sheng-isis-bgp-mpls-vpn-00), expired individual Internet-Draft, April 2003, and its [Datatracker page](https://datatracker.ietf.org/doc/draft-sheng-isis-bgp-mpls-vpn/) (Going deeper)
- [RFC 4364 §8](https://www.rfc-editor.org/rfc/rfc4364.html#section-8): how CEs learn routes from PEs; a default route is often enough (Part 2)
- [RFC 5305 §3, §4](https://www.rfc-editor.org/rfc/rfc5305.html#section-4): Extended IS Reachability (TLV 22) and Extended IP Reachability (TLV 135), the up/down bit and why the older TLVs were replaced (Concepts, Part 1)
- [RFC 5302 §2](https://www.rfc-editor.org/rfc/rfc5302.html#section-2): prefixes leaked from level 2 to level 1 must not be advertised back into level 2, which is what the up/down bit marks (Concepts)
- [RFC 5301](https://www.rfc-editor.org/rfc/rfc5301.html): the dynamic hostname TLV behind `ce1` in `show isis neighbor`; §2 the drawbacks of static name tables (Part 1)
- [FRR IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `router isis WORD [vrf NAME]`, `redistribute`, `metric-style` (wide is the default), `isis passive`, `isis network point-to-point`, `show isis [vrf] neighbor|database|route`, `isis password`, `area-password` (Part 1, Security lens)
- [FRR static routing documentation](https://docs.frrouting.org/en/latest/static.html): `ip route NETWORK GATEWAY IFNAME` binds the route to the interface, the `vrf` block form, distance 1 (Part 2)
- [FRR zebra documentation, nexthop tracking](https://docs.frrouting.org/en/latest/zebra.html): `ip nht resolve-via-default`, per VRF, on by default in the traditional profile (Part 2, Going deeper)
- [FRR BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `ip route ... bfd` removes a static route from the RIB when the session goes down (Going deeper)
- [Cisco IOS XE IP Routing command reference, A–R](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_pi/command/iri-cr-book/iri-cr-a1.html): `ip route vrf` (vendor tab)
- Live output from this lab (FRR 10.4.1): `show isis vrf cust-a neighbor|database detail|summary`, `show ip route vrf cust-a`, `show bgp vrf cust-a ipv4 unicast` and `show bgp ipv4 vpn` on `pe1`, `show ip route` on `ce1` and `ce2`, `show ip nht vrf cust-a` on `pe2`, `traceroute` from `h1`, `labctl link` on `pe2:eth2`, and `tcpdump -nni eth2 isis` on `pe1`
