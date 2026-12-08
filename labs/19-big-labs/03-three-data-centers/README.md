# Three data centers across the Internet

## Scenario

You've just joined the network team of a small online shop. The shop runs in three data centers
(DCs) that were built years apart, so each one is a different size: DC1 is a small 2-tier fabric, DC2
grew a third tier, and DC3, the newest, has four tiers and
two independent planes. Customers reach the shop's website on one address that all three DCs
announce, and every order written in DC1 is copied, as it happens, to a database in DC2. Three
Internet service providers (ISPs) join the sites: ISP-A sells a Layer 3 virtual private network (L3VPN)
built on Multiprotocol Label Switching (MPLS), and ISP-B and ISP-C sell Internet transit.

This is a big lab: about 80 routers and 14 servers running real software (FRRouting, PostgreSQL, a
web server), deployed on your laptop. There's no step-by-step here. First you **watch** it work, then
you **investigate** why it works the way it does. For now the lab is informational: it starts healthy,
and hands-on challenges come in a later release.

> Start it with `labctl start big-three-data-centers`. It deploys in about 15 seconds and needs about
> a minute more to converge: Border Gateway Protocol (BGP) sessions come up tier by tier, then Ethernet VPN (EVPN), then the database replica
> copies the primary and starts streaming. `labctl check big-three-data-centers --wait 120` waits for
> the baseline checks.

## The network

```mermaid
flowchart TB
  users["Users · AS64499<br/>access router + 2 hosts"]
  subgraph internet["The Internet"]
    B["ISP-B · AS64497<br/>transit"]
    C["ISP-C · AS64498<br/>transit"]
  end
  A["ISP-A · AS64496<br/>MPLS L3VPN"]
  DC1["DC1 · 2-tier<br/>2 spines, 8 leaves"]
  DC2["DC2 · 3-tier<br/>2 super-spines, 4 pods"]
  DC3["DC3 · 4-tier<br/>2 cores, 2 planes, 4 pods"]
  users --- B
  B ---|peering| C
  B --- DC1
  C --- DC2
  C --- DC3
  A --- DC1
  A --- DC2
  A --- DC3
```

Every DC has two **border leaves** with different jobs:

| Border | Connects to | Carries |
|---|---|---|
| `border1`, the **wide area network (WAN) gateway** | ISP-A's VPN | traffic between the shop's own DCs |
| `border2`, the **Internet edge** | ISP-B or ISP-C | users coming to the website, and anything going out to the Internet |

**Inside each DC** the fabric is a Clos network running external Border Gateway Protocol (eBGP): each
leaf has its own autonomous system (AS) number and each set of spines shares one, the way Request for Comments (RFC) 7938 describes, so BGP's AS path doubles as a loop detector and every link is used at once
(equal-cost multipath, ECMP). On top of that underlay, **EVPN-VXLAN** (Ethernet VPN over Virtual eXtensible Local Area Network) carries the servers' traffic:
each leaf is a VXLAN tunnel endpoint (VTEP), and BGP's EVPN address family tells every VTEP which Media
Access Control (MAC) and Internet Protocol (IP) addresses live behind which other VTEP. The 15-datacenter labs built each of these pieces one
at a time; here they all run at once, at three sizes.

| | DC1 | DC2 | DC3 |
|---|---|---|---|
| Tiers | leaf, spine | leaf, spine, super-spine | leaf, spine, super-spine, core |
| Pods | one | four, 4 leaves each | four, 3 leaves each |
| Pod to pod | (one pod) | through a super-spine | through a super-spine in the leaf's plane |
| Leaf to border | spine | spine, super-spine | spine, super-spine, core |
| AS numbers | 651xx | 652xx | 653xx |

DC3's **planes** are worth a closer look: each pod has two spines, and spine 1 of every pod connects
only to plane 1's super-spines, spine 2 only to plane 2's. The planes never meet except at the core.
Losing a whole plane halves the capacity but never cuts a pod off.

**Two tenants** run on every fabric, each in its own virtual routing and forwarding table (VRF):

| VRF | L3 VNI (VXLAN network identifier) | Route target | Subnets |
|---|---|---|---|
| `prod` | 50001 | 64500:50001 | apps `10.N.10.0/24`, the web service `198.51.100.0/24` |
| `staging` | 50002 | 64500:50002 | `172.(16+N).30.0/24` |

Routing between subnets is **symmetric IRB** (integrated routing and bridging): every leaf is the
gateway for its subnets, with the same gateway address and MAC on every leaf (the anycast gateway), and
traffic between subnets crosses the fabric on the VRF's L3 VNI.

### Between the DCs: gateways, not stretched tunnels

A leaf in DC1 never builds a tunnel to a leaf in DC2. Instead each WAN gateway (`border1`) does three
things:

1. Into its own fabric it announces one route per VRF for the whole company (prod `10.0.0.0/8`, staging
   `172.16.0.0/12`) as an **EVPN Type-5** (IP prefix) route. Leaves send everything for another site to
   their own gateway.
2. To the other DCs' gateways it announces only its own DC's summary (`10.N.0.0/16`, `172.(16+N).0.0/16`),
   again as Type-5 routes, over multihop eBGP sessions between the gateways' loopbacks.
3. Those loopbacks are reachable through **ISP-A's MPLS L3VPN**: each gateway is a customer edge
   router (CE) of ISP-A, which carries the shop's routes in VRF `corp` across its MPLS core.

So a packet from DC1 to DC2 is in three VXLAN tunnels in turn (leaf to gateway, gateway to gateway,
gateway to leaf), and in the middle one it also rides an MPLS label across ISP-A. Each gateway
decapsulates, routes in the tenant's VRF and encapsulates again. RFC 9014 describes such gateways for interconnecting EVPN networks, there for Layer 2
services; this lab uses the same idea for Layer 3 only, with Type-5 prefix routes (RFC 9136). Each
DC's internals stay its own business: route changes inside one DC stay behind its summary.

<details class="deeper"><summary>Going deeper: the gateway's route policy</summary>

Read `show running-config` on `dc1-border1`. Routes learned from other DCs are tagged with community
64500:999 on the way in (`DCI-IN`) and never passed into the fabric (`FABRIC-EVPN-OUT`). Only this
DC's own summaries go out to the other DCs (`DCI-OUT`). The summaries themselves are static
`blackhole` routes plus a `network` statement: a packet for an address in DC1 that no server has
is dropped at the gateway instead of bouncing between sites.

</details>

### Users and the anycast service

All three Internet borders announce `198.51.100.0/24`, and each DC has a web server on the same
address, `198.51.100.80` (anycast). Which DC a user reaches is decided entirely by BGP in the ISPs: the
users' ISP, ISP-B, picks the path with the shortest AS path, which is its own customer DC1. The page
says who answered: `hello from dc1-web`.

### The applications

| Server | Runs |
|---|---|
| `dc1-db` | PostgreSQL primary, the shop's orders |
| `dc1-app` | the shop: writes one order a second to `dc1-db` |
| `dc2-db` | PostgreSQL standby: streams the primary's write-ahead log (WAL) over the VPN |
| `dc2-app` | reads order counts from the standby in its own DC |
| `dc3-db`, `dc3-app` | a reporting replica and the job that reads it |
| `dc1-web`, `dc2-web`, `dc3-web` | the anycast web service |
| `user1`, `user2` | browse the website every few seconds |

## Watch

The lab carries six flows, each the life of one packet. Watch them in the viewer (**Open the viewer**
on the lab page): at every hop it shows the packet's headers, the lookups that chose the path in tabs by
layer, and what happened there, step by step. Or follow them yourself with the commands at each hop
(`lab.yaml`, `flows:`):

| Flow | What it shows |
|---|---|
| `east-west-dc1`, `-dc2`, `-dc3` | the same app-to-database flow in each fabric, side by side: one spine, then a super-spine, then a plane |
| `routed-irb` | app subnet to web subnet in DC1: symmetric IRB on the L3 VNI |
| `replication` | DC1 to DC2: three VXLAN tunnels and an MPLS VPN label |
| `user-anycast` | a user reaching the nearest DC |

A good first look is the replication path from the primary's side:

```bash node=dc1-db
traceroute -n -q 1 -w 1 10.2.10.12
```

Every VXLAN tunnel is invisible to traceroute (it only sees routed hops), so you'll see five hops:
the leaf's gateway, DC1's WAN gateway, DC2's WAN gateway, DC2's leaf and the standby. Hops 2 and 3,
the two WAN gateways, both show `192.0.0.8`: a gateway has no address of its own in VRF `prod`, so
Linux sources the reply from the IPv4 dummy address (RFC 7600) it uses when no real address is set.

## Investigate

Answer each from the live network. The command is a starting point, not the whole answer.

1. **Why does `dc1-leaf2` have no route to `10.2.10.12`, and how does the packet get there anyway?**
   `show ip route vrf prod 10.2.10.12` on `dc1-leaf2`, then the same on `dc1-border1`.
2. **How many paths does DC3's `p2-leaf1` have to `p1-leaf2`'s loopback, and through which planes?**
   `show ip route 10.103.255.18` on `dc3-p2-leaf1`, then on `dc3-p2-spine1`.
3. **Which MPLS labels does ISP-A push for DC1-to-DC2 traffic, and why only one?**
   `show bgp vrf corp ipv4 unicast 10.102.255.1/32` and `show mpls table` on `ispa-pe1`.
4. **Why do users land in DC1 and not DC2?** `show bgp ipv4 unicast 198.51.100.0/24` on `ispb-r2`
   and on `ispb-r3`. Why does `ispb-r2` see only one path?
5. **Where is the users' traffic in VRF `prod`, and where is it in the global table?**
   `show ip route vrf prod 0.0.0.0/0` on a DC1 leaf, then `show running-config` on `dc1-border2`.
6. **How far behind the primary is the standby?** The "Replication seen from the primary" test.

## Verify

```bash
labctl check big-three-data-centers
```

This lab is informational for now: the network starts healthy and stays that way until you change
it. The checks are baselines that pass once it has converged. Hands-on challenges come in a later
release.

## Further consideration

- **When ISP-A goes down.** Shut `ispa-pe3`'s `eth3` (VRF `corp`, its link to DC3): which prefixes does
  DC3 lose, and which border would carry them over the Internet if you let it? How would you build that
  backup path without sending the database in the clear (Generic Routing Encapsulation (GRE) protected by IPsec, for example), and use
  it only while the VPN is down?
- **Keying.** Manually configured IPsec keys change only when someone changes them, and RFC 4303
  §3.3.3 says an implementation SHOULD NOT provide anti-replay service with manually distributed
  keys. Internet Key Exchange (IKEv2, in strongSwan or libreswan) negotiates and rotates them.
- **Real data center interconnect (DCI) designs.** This lab's gateways re-originate summaries. Other designs use EVPN
  multi-site border gateways that re-originate every route with their own next hop, or stretch Layer 2
  between sites (with care: a broadcast storm then spans sites).
- **Anycast at scale.** Services can also steer users with the Domain Name System (DNS) and with BGP communities their ISPs
  offer (prepend to one peer only, lower local preference). Look at what ISP-B would need to offer.

## Reference

- RFC 7938, Use of BGP for Routing in Large-Scale Data Centers
- RFC 7432, BGP MPLS-Based Ethernet VPN; RFC 8365, A Network Virtualization Overlay Solution Using EVPN
- RFC 9135, Integrated Routing and Bridging in EVPN; RFC 9136, IP Prefix Advertisement in EVPN
- RFC 9014, Interconnect Solution for EVPN Overlay Networks
- RFC 7600, IPv4 Residual Deployment via IPv6 (4rd), which reserves 192.0.0.8 as the IPv4 dummy address; Linux `include/uapi/linux/in.h`, `INADDR_DUMMY`
- RFC 4364, BGP/MPLS IP Virtual Private Networks
- RFC 4303, IP Encapsulating Security Payload (ESP)
- PostgreSQL 16 documentation, chapter 27, High Availability, Load Balancing, and Replication
- FRRouting documentation: BGP (EVPN, conditional advertisement, aggregate-address), LDP
- RFC 9014 Abstract and §3: Gateways interconnecting EVPN-Overlay and WAN networks: https://www.rfc-editor.org/rfc/rfc9014
- RFC 4303 §3.3.3, anti-replay with manually distributed keys: https://www.rfc-editor.org/rfc/rfc4303#section-3.3.3
- RFC 7938 §5.2.1, ASN allocation per tier: https://www.rfc-editor.org/rfc/rfc7938#section-5.2.1
