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

## Concepts for this lab

**Underlay and overlay.** Each fabric does two jobs on two layers. The **underlay** is plain
Internet Protocol (IP): point-to-point /31 links, a /32 loopback on every switch, and eBGP that
carries only those loopbacks (`redistribute connected route-map LOOPBACK` in every leaf's config).
The **overlay** rides on top. Virtual eXtensible Local Area Network (VXLAN, Request for Comments
(RFC) 7348) wraps a whole Ethernet frame in User Datagram Protocol (UDP), destination port 4789,
inside an outer IP header that goes from one leaf's loopback (its VXLAN tunnel endpoint, VTEP) to
another's. A 24-bit VXLAN network identifier (VNI) in the VXLAN header says which segment or VRF the
frame belongs to: in DC1, VNI 10010 is the apps segment and 50001 is virtual routing and forwarding
table (VRF) `prod`. The spines have no VRFs at all: they route on the outer IP header and never look
inside.

**EVPN: BGP as the address book.** An ordinary switch learns where a Media Access Control (MAC)
address lives by watching frames and floods when it doesn't know. The VXLAN ports here have learning
turned off (`learning off` in each leaf's `-init.sh`). Instead, each leaf learns its own hosts from
their Address Resolution Protocol (ARP) entries and announces each MAC and IP address pair to the
others as an EVPN **Type-2** (MAC/IP advertisement) route (RFC 7432 §7.2), with its own loopback as
the next hop. The spines carry these routes on the same eBGP sessions (`address-family l2vpn evpn`).
Because every leaf now knows every host's MAC and IP address, it can answer an ARP request itself
instead of flooding it (`neigh_suppress on`, RFC 7432 §10), as the `east-west-dc1` flow shows. The
servers ping their gateway every 15 seconds so their ARP entry, and with it their Type-2 route,
never ages out.

**Two kinds of VNI.** A leaf uses an **L2 VNI** (10010) to bridge a frame to a host in the same
subnet on another leaf, and the VRF's **L3 VNI** (50001 for `prod`, 50002 for `staging`) to route
between subnets. In symmetric integrated routing and bridging (IRB, RFC 9135 §5), the ingress leaf
routes the packet in the VRF, sends it on the L3 VNI to the egress leaf's own router MAC, and the
egress leaf routes it again to the host. Each leaf advertises its router MAC with its routes, in the
EVPN Router's MAC extended community (RFC 9135 §8.1). Route targets decide which VRF a route belongs
in: every `prod` VRF exports and imports `64500:50001`, every `staging` VRF `64500:50002`.

**Equal-cost multipath (ECMP) and the VXLAN source port.** A leaf has two or more equal uplinks, and
every switch picks one per packet by hashing header fields, so all packets of one connection take one
path and arrive in order. Between two leaves the outer addresses are always the same two VTEPs. The
variety is in the outer UDP source port: RFC 7348 §5 recommends that the sending VTEP compute it from
a hash of the inner packet, so each inner flow gets its own. The switches here hash addresses,
protocol and ports (`fib_multipath_hash_policy` 3, with the fields in `fib_multipath_hash_fields`), so
the flows between two leaves spread over the paths. The shop and reporting apps open a new connection
for every query, so one app's traffic uses several paths: in one 20-second capture, DC1's shop app
opened 12 connections through `dc1-spine1` and 7 through `dc1-spine2`.

Two Linux details needed care. Linux's VXLAN caches one route per remote VTEP, so every flow to that
VTEP would leave on the same uplink (in two of our tests, 62 and then all 64 of 64 flows took one spine). A packet
with a firewall mark skips that cache, so every leaf and border marks what it forwards (an nftables
rule in its `-init.sh`). And every switch here shares one kernel and one hash key, so each tier hashes
a different set of fields, or a spine would repeat its leaf's choice: leaves and borders `0x0037`,
spines `0x0033` (no protocol), super-spines `0x0035` (no destination address), cores `0x0036` (no
source address). With all this, 64 test flows between two leaves used every spine uplink we watched,
between 9 and 20 flows on each spine-to-super-spine link of DC2, over two starts.

**ISP-A's MPLS L3VPN.** Inside ISP-A, the three provider edge routers (PEs) run Intermediate System
to Intermediate System (IS-IS) to reach each other's loopbacks and the Label Distribution Protocol
(LDP) to give each loopback a label. Each PE holds the shop's link in VRF `corp`. The PEs pass the
shop's routes to each other over iBGP as VPN-IPv4 routes: a route distinguisher (`100.64.0.1:1` on
`ispa-pe1`) keeps them unique, route target `64496:100` says "import into `corp`", and each route
carries a VPN label (RFC 4364 §4.2, §4.3.1). The ingress PE pushes that VPN label, and the packet is
then tunnelled to the egress PE, which uses the label to pick the VRF (RFC 4364 §5). The shop's
gateways send ISP-A nothing but their own loopbacks (`PE-OUT`); all tenant routes travel in the EVPN
sessions between the gateways, on top.

**One AS inside, another on the Internet.** Inside DC1 every switch has a private autonomous system
(AS) number (651xx, from the private-use range 64512–65534 of RFC 6996). The Internet border talks
to its ISP as AS64501 instead: `neighbor 100.65.2.1 local-as 64501 no-prepend replace-as` on
`dc1-border2`. With `replace-as`, only that AS goes into the AS path of the routes it sends (FRR BGP
documentation), so the Internet sees `198.51.100.0/24` from DC1 as AS64501, from DC2 as AS64502 and
from DC3 as AS64503.

**Streaming replication.** PostgreSQL writes every change to its write-ahead log (WAL) before
changing the data files. `dc1-db` runs with `wal_level = replica` and allows up to 5 WAL senders.
`dc2-db` and `dc3-db` each start with `pg_basebackup -R -X stream`: copy the primary's data
directory, then (`-R`) write a `standby.signal` file and the connection settings that make the copy
a standby. Once started, a standby connects to the primary, which streams WAL records to it as they
are generated (PostgreSQL 16 documentation §27.2.5). Replication is asynchronous by default: the
primary commits without waiting for the standby, so the standby is always slightly behind. The
"Replication seen from the primary" test shows that delay as `replay_lag`.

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
- RFC 7348 §5, VXLAN frame format: 24-bit VNI, UDP destination port 4789: https://www.rfc-editor.org/rfc/rfc7348#section-5
- RFC 7432 §7.2 (MAC/IP Advertisement route) and §10 (ARP and ND): https://www.rfc-editor.org/rfc/rfc7432#section-7.2
- RFC 9135 §5 (symmetric IRB procedures) and §8.1 (EVPN Router's MAC Extended Community): https://www.rfc-editor.org/rfc/rfc9135#section-5
- RFC 4364 §4.2, §4.3.1 and §5: route distinguishers, route targets, the VPN route label and tunnelling to the egress PE: https://www.rfc-editor.org/rfc/rfc4364#section-5
- RFC 6996, Autonomous System (AS) Reservation for Private Use (64512–65534): https://www.rfc-editor.org/rfc/rfc6996
- FRR 10.4 BGP documentation, `neighbor PEER local-as AS-NUMBER no-prepend replace-as`: https://docs.frrouting.org/en/stable-10.4/bgp.html
- Linux `bridge(8)`, `neigh_suppress` and `learning` port flags
- RFC 7348 §5, the outer UDP source port from a hash of the inner packet: https://www.rfc-editor.org/rfc/rfc7348#section-5
- Linux kernel ip-sysctl documentation, `fib_multipath_hash_policy` and `fib_multipath_hash_fields`: https://docs.kernel.org/networking/ip-sysctl.html
- Linux source, `drivers/net/vxlan/vxlan_core.c` (one `dst_cache` per remote) and `include/net/ip_tunnels.h`, `ip_tunnel_dst_cache_usable()` (no cache for a marked packet): https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/ip_tunnels.h?h=v6.8
- PostgreSQL 16 documentation §27.2.5, Streaming Replication (asynchronous by default): https://www.postgresql.org/docs/16/warm-standby.html#STREAMING-REPLICATION
- PostgreSQL 16 documentation, `pg_basebackup` (`-R` writes `standby.signal` and the connection settings): https://www.postgresql.org/docs/16/app-pgbasebackup.html
