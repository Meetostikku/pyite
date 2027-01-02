# Three data centers across the Internet

## Introduction

**What it is, and the problem it solves.** A data center network is a fabric: small switches joined in
layers, with an overlay on top that keeps each tenant's traffic apart. One fabric is a closed world. A
company that runs its service in several data centers has to join them across networks it doesn't own,
and that raises questions a single fabric never has: how users reach a nearby site on one address, how
private routes cross a provider's network, and how data written in one site reaches another. This lab
puts one answer to each question together, at three sizes of fabric.

**Where it came from: the overlay.** The authors of Request for Comments (RFC) 7348, which defines
Virtual eXtensible Local Area Network (VXLAN), came from Cisco, VMware, Arista, Broadcom and others.
When the RFC appeared in August 2014 it documented a protocol that was already deployed. RFC 7432,
which defines Ethernet Virtual Private Network (EVPN), is from February 2015.

**Where it came from: replication.** Built-in streaming replication arrived in PostgreSQL 9.0,
released on September 20, 2010
([PostgreSQL 9.0 release notes](https://www.postgresql.org/docs/release/9.0.0/)).

**Where it came from: anycast and the provider's VPN.** Both are older than any fabric here. Their
story, and the start of the Border Gateway Protocol (BGP) that carries them, is told in the
Introduction of `big-the-internet`: anycast from 1993, and the Multiprotocol Label Switching (MPLS)
layer 3 virtual private network (L3VPN) design from 1999. RFC 4364 is the updated specification of
that design.

**Where this lab fits.** This is one of three big labs in the module "Big labs: the life of a packet",
and each one stands on its own. `big-the-internet` follows a web page across many networks, and
`big-ai-data-center` builds the network inside one graphics processing unit (GPU) cluster. This lab
sits between them: one company, three sites, and the providers that join them.

## Before you start

This lab puts three data centers and a provider network together, and teaches none of the pieces
from the start. If one is new to you, work through its module first:

- `datacenter`: Clos fabrics, the routed underlay, the overlay and its control plane, routing
  between subnets, and border leaves. Here they all run at once, at three sizes.
- `mpls`: label switching, how routers learn labels, and the provider's private networks that carry
  traffic between the sites.
- `bgp`: sessions, autonomous system numbers, best-path selection and policy.

No database knowledge is assumed: the lab explains the replication it uses.

## Scenario

You've just joined the network team of a small online shop. The shop runs in three data centers
(DCs) that were built years apart, so each one is a different size:

- DC1 is a small 2-tier fabric.
- DC2 grew a third tier.
- DC3, the newest, has four tiers and two independent planes.

Customers reach the shop's website on one address that all three DCs announce. Every order written
in DC1 is copied, as it happens, to a database in DC2. Three Internet service providers (ISPs) join
the sites. ISP-A sells a Layer 3 virtual private network (L3VPN) built on Multiprotocol Label
Switching (MPLS). ISP-B and ISP-C sell Internet **transit**: they carry the shop's traffic to and from
the rest of the Internet.

This is a big lab: about 80 routers and 14 servers running real software (FRRouting (FRR),
PostgreSQL, a web server), deployed on your laptop. There's no step-by-step here. First you **watch**
it work, then you **investigate** why it works the way it does. For now the lab is informational: it
starts healthy, and hands-on challenges come in a later release.

> Start it with `labctl start big-three-data-centers`. It deploys in about 15 seconds and needs about
> a minute more to converge. Border Gateway Protocol (BGP) sessions come up tier by tier, then
> Ethernet VPN (EVPN). Then the database replica copies the primary and starts streaming.
> `labctl check big-three-data-centers --wait 120` waits for the baseline checks.

## Concepts for this lab

**The parts of a fabric.** A **leaf** is a switch that servers plug into, and a **spine** is a switch
that joins leaves. DC2 and DC3 group their leaves and spines into **pods** and join the pods with
**super-spines**. DC3 adds **cores** above those. A **border** leaf connects the fabric to the outside.
The table in "The network", below, compares the three DCs.

**Underlay and overlay.** Each fabric does two jobs on two layers.

The **underlay** is plain Internet Protocol (IP): point-to-point /31 links, a /32 loopback on every
switch, and external BGP (eBGP) that carries only those loopbacks (`redistribute connected route-map
LOOPBACK` in every leaf's config).

Why two layers? A server's address says who it is, and its **tenant** (a user of the fabric whose
traffic is kept apart from the others') wants it to stay the same wherever the server sits. A fabric
wants addresses that say where things are, so that routing stays simple. Two layers let each side have
its way. The spines learn a few dozen loopbacks and nothing about tenants, and a new tenant changes
nothing on them. (This is the lesson's own reasoning.)

The **overlay** rides on top. Virtual eXtensible Local Area Network (VXLAN) is defined in Request for
Comments (RFC) 7348. It wraps a whole Ethernet frame in User Datagram Protocol (UDP), destination port
4789, inside an outer IP header. That outer header goes from one leaf's loopback to another's. A leaf
that does this is a VXLAN tunnel endpoint (VTEP).

RFC 7348 names three pressures behind VXLAN
([RFC 7348 §3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3)):

- The Spanning Tree Protocol avoids loops by blocking links, so operators pay for ports they can't use.
- A Virtual LAN (VLAN) tag allows only 4094 networks, too few for a cloud with many tenants.
- Virtual machines fill the switches' tables of Media Access Control (MAC) addresses.

The price is size. In this fabric the inner Ethernet header plus the VXLAN, UDP and outer IPv4
headers add 50 bytes to every packet. A VTEP must not fragment what it sends, so the RFC recommends
that every link in the underlay accept the larger packets
([RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3)). The lesson's own
reasoning: if one link doesn't, small pings still work and large transfers hang.

A 24-bit VXLAN network identifier (VNI) in the VXLAN header says which segment or which virtual
routing and forwarding table (VRF) the frame belongs to. In DC1, VNI 10010 is the apps segment, and
50001 is VRF `prod`. The spines have no VRFs at all: they route on the outer IP header and never look
inside.

**EVPN: BGP as the address book.** An ordinary switch learns where a Media Access Control (MAC)
address lives by watching frames, and it floods when it doesn't know. The VXLAN ports here have
learning turned off (`learning off` in each leaf's `-init.sh`). Instead, each leaf learns its own
hosts from their Address Resolution Protocol (ARP) entries. It announces each MAC and IP address pair
to the others as an EVPN **Type-2** (MAC/IP advertisement) route (RFC 7432 §7.2), with its own
loopback as the next hop. The spines carry these routes on the same eBGP sessions
(`address-family l2vpn evpn`).

VXLAN didn't start out this way. RFC 7348 sends broadcasts to an IP multicast group, and each VTEP
learns addresses from the packets that arrive, much as a switch does. That needs multicast in the
underlay ([RFC 7348 §4.2](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.2)), and, by the
lesson's own reasoning, every unknown address costs a flood.

EVPN came from another direction. RFC 7432 was written for MPLS networks, to replace an older Ethernet
service that was weak at connecting one site to two routers and at spreading load. Its authors already
had data centers in mind ([RFC 7432 §1](https://www.rfc-editor.org/rfc/rfc7432.html#section-1)). RFC
8365 then showed how to use the same routes with VXLAN.

In the lesson's own summary, the gain is that addresses are announced, not discovered, so a leaf can
apply policy to them and withdraw them. The cost is that BGP now carries a route for every host.

Now every leaf knows every host's MAC and IP address. So it can answer an ARP request itself instead
of flooding it (`neigh_suppress on`, RFC 7432 §10), as the `east-west-dc1` flow shows. The servers
ping their gateway every 15 seconds. That keeps their ARP entry, and with it their Type-2 route, from
aging out.

**Two kinds of VNI.** A leaf uses an **L2 VNI** (10010) to bridge a frame to a host in the same
subnet on another leaf, and the VRF's **L3 VNI** (50001 for `prod`, 50002 for `staging`) to route
between subnets. Symmetric integrated routing and bridging (IRB) works in three steps (RFC 9135 §5):

1. The ingress leaf routes the packet in the VRF.
2. It sends it on the L3 VNI to the egress leaf's **router MAC**, the MAC address that leaf uses as a
   router.
3. The egress leaf routes it again, to the host.

Routing twice looks wasteful. The alternative, asymmetric IRB, routes only once, at the ingress
leaf, and bridges from there. But then every leaf needs every subnet of the VRF and an ARP entry for
every remote host, even when no local server uses them. With symmetric IRB a leaf keeps ARP entries
only for its own hosts, and only the subnets it serves
([RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4)). By the lesson's own count, the
price is one extra VNI per VRF.

Each leaf advertises its router MAC with its routes, in the EVPN Router's MAC extended community
(RFC 9135 §8.1). A **route target**, another community on the route, decides which VRF the route belongs
in: every `prod` VRF exports and imports `64500:50001`, every `staging` VRF `64500:50002`.

**Equal-cost multipath (ECMP) and the VXLAN source port.** A leaf has two or more equal uplinks.
Every switch picks one per packet by hashing header fields, so all packets of one connection take one
path and arrive in order.

Between two leaves, the outer addresses are always the same two VTEPs. The variety is in the outer
UDP source port. RFC 7348 §5 recommends that the sending VTEP compute it from a hash of the inner
packet, so each inner flow gets its own. The switches here hash addresses, protocol and ports
(`fib_multipath_hash_policy` 3, with the fields in `fib_multipath_hash_fields`). So the flows between
two leaves spread over the paths. The shop and reporting apps open a new connection for every query,
so one app's traffic uses several paths. In one 20-second capture, DC1's shop app opened 12
connections through `dc1-spine1` and 7 through `dc1-spine2`.

Two Linux details needed care:

- **The VXLAN route cache.** Linux's VXLAN caches one route per remote VTEP, so every flow to that
  VTEP would leave on the same uplink. In two of our tests, 62 and then all 64 of 64 flows took one
  spine. A packet with a firewall mark skips that cache. So every leaf and border marks what it
  forwards (an nftables rule in its `-init.sh`).
- **One hash key for all.** Every switch here shares one kernel and one hash key. If every tier
  hashed the same fields, a spine would repeat its leaf's choice. So each tier hashes a different set
  of fields: leaves and borders `0x0037`, spines `0x0033` (no protocol), super-spines `0x0035` (no
  destination address), cores `0x0036` (no source address).

With all this, 64 test flows between two leaves used every spine uplink we watched. Over two starts,
each spine-to-super-spine link of DC2 carried between 9 and 20 of them.

**ISP-A's MPLS L3VPN.** Inside ISP-A, the three provider edge routers (PEs) run two protocols.
Intermediate System to Intermediate System (IS-IS) lets them reach each other's loopbacks. The Label
Distribution Protocol (LDP) gives each loopback a label. Each PE holds the shop's link in VRF `corp`.

The PEs pass the shop's routes to each other over internal BGP (iBGP) as VPN-IPv4 routes. Three
things travel with each route (RFC 4364 §4.2, §4.3.1):

- a route distinguisher (`100.64.0.1:1` on `ispa-pe1`), which keeps the routes unique;
- route target `64496:100`, which says "import into `corp`";
- a VPN label.

The ingress PE pushes that VPN label. The packet is then tunneled to the egress PE, which uses the
label to pick the VRF (RFC 4364 §5). The shop's gateways send ISP-A nothing but their own loopbacks
(`PE-OUT`). All tenant routes travel in the EVPN sessions between the gateways, on top.

The L3VPN design solves two problems
([RFC 4364 §1.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.5)):

- Customers use the same private addresses, so one routing table can't hold them all. The route
  distinguisher keeps two customers' 10.0.0.0/8 apart.
- If every router in the provider's core had to know every customer's routes, the network couldn't grow.
  With the VPN label inside a tunnel, only the PEs know them.

What the customer gets is separation, not secrecy. The architecture provides no encryption, and the
RFC leaves that to the customer's own routers
([RFC 4364 §13](https://www.rfc-editor.org/rfc/rfc4364.html#section-13)). So the database copy is not
encrypted by the VPN while it crosses ISP-A. "Private" in the product's name means, in the
lesson's own words, that other customers can't reach it.

**One AS inside, another on the Internet.** Inside DC1 every switch has a private autonomous system
(AS) number: 651xx, from the private-use range 64512–65534 of RFC 6996. The Internet border talks to
its ISP as AS64501 instead: `neighbor 100.65.2.1 local-as 64501 no-prepend replace-as` on
`dc1-border2`. With `replace-as`, only that AS goes into the AS path of the routes it sends (FRR BGP
documentation). So the Internet sees `198.51.100.0/24` from DC1 as AS64501, from DC2 as AS64502 and
from DC3 as AS64503.

Why hide the inside numbers? RFC 6996 requires that private AS numbers be removed from the AS path
before a route reaches the global Internet
([RFC 6996 §4](https://www.rfc-editor.org/rfc/rfc6996.html#section-4)); it gives no reason. The
lesson's own reasoning: private AS numbers are like private IP addresses, so many networks use the
same ones and on the Internet they identify no one.

**Streaming replication.** PostgreSQL writes every change to its write-ahead log (WAL) before
changing the data files. `dc1-db` runs with `wal_level = replica` and allows up to 5 WAL senders.
`dc2-db` and `dc3-db` each start with `pg_basebackup -R -X stream`. That copies the primary's data
directory. Then `-R` writes a `standby.signal` file and the connection settings that make the copy a
standby.

Once started, a standby connects to the primary. The primary streams WAL records to it as they are
generated (PostgreSQL 16 documentation §27.2.5). Replication is asynchronous by default: the primary
commits without waiting for the standby, so the standby is always slightly behind. The
"Replication seen from the primary" test shows that delay as `replay_lag`.

Why stream records one by one? Without streaming, a standby receives the log only in whole files,
normally 16 megabytes each, so the last orders could sit and wait for a file to fill
([PostgreSQL 9.0 release notes](https://www.postgresql.org/docs/release/9.0.0/)).

Asynchronous is a choice with a price. If DC1 burned down now, orders that were committed but not
yet streamed would be lost. Synchronous replication closes that gap, but every commit then waits at
least one round trip to the other site, and it may never complete if a synchronous standby crashes
([PostgreSQL 16 §27.2.8](https://www.postgresql.org/docs/16/warm-standby.html#SYNCHRONOUS-REPLICATION)).
The shop has chosen speed.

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

**Inside each DC** the fabric is a **Clos network**, many switches joined in layers, running eBGP.
Each leaf has its own AS number, and each set of spines shares one, the way RFC 7938 describes. So
BGP's AS path doubles as a loop detector, and every link is used at once (ECMP).

On top of that underlay, **EVPN-VXLAN** carries the servers' traffic. Each leaf is a VTEP, and BGP's
EVPN address family tells every VTEP which MAC and IP addresses live behind which other VTEP. The
labs in `datacenter` built each of these pieces one at a time; here they all run at once, at three
sizes.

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

**Two tenants** run on every fabric, each in its own VRF:

| VRF | L3 VNI | Route target | Subnets |
|---|---|---|---|
| `prod` | 50001 | 64500:50001 | apps `10.N.10.0/24`, the web service `198.51.100.0/24` |
| `staging` | 50002 | 64500:50002 | `172.(16+N).30.0/24` |

Routing between subnets is **symmetric IRB**. Every leaf is the gateway for its subnets, with the
same gateway address and MAC on every leaf: the anycast gateway. Traffic between subnets crosses the
fabric on the VRF's L3 VNI.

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
decapsulates, routes in the tenant's VRF and encapsulates again.

RFC 9014 describes such gateways
for interconnecting EVPN networks, there for Layer 2 services. This lab uses the same idea for Layer 3
only, with Type-5 prefix routes (RFC 9136). Each DC's internals stay its own business: route changes
inside one DC stay behind its summary.

Stretching the tunnels from leaf to leaf across all three sites would need fewer hops and less
encapsulating. But then every leaf in DC1 would have to know the hosts of DC2 and DC3. RFC 8365
names exactly this as the main advantage of gateways: with a default route towards its own gateway,
a leaf keeps only the routes of its own data center
([RFC 8365 §10.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-10.1)). Here a company-wide
summary plays the part of that default route.

The lesson's own reasoning: the price is work and responsibility at one point. Every packet between
sites is unwrapped and wrapped again at two gateways, and here each DC has a single WAN gateway, so
losing it cuts that DC off from the others.

Why a separate route type for prefixes? RFC 9136 says that carrying prefixes in a Type-2 route is not
suitable in several use cases. Its example is a floating IP address: with a separate route type,
1,000 prefixes stay tied to the address, and when its owner changes only one Type-2 route needs
updating, not 1,000 withdrawals and readvertisements
([RFC 9136 §2.2](https://www.rfc-editor.org/rfc/rfc9136.html#section-2.2)).

<details class="deeper"><summary>Going deeper: the gateway's route policy</summary>

Read `show running-config` on `dc1-border1`. Routes learned from other DCs are tagged with community
64500:999 on the way in (`DCI-IN`; DCI is data center interconnect) and never passed into the fabric
(`FABRIC-EVPN-OUT`). Only this DC's own summaries go out to the other DCs (`DCI-OUT`). The summaries
themselves are static `blackhole` routes plus a `network` statement: a packet for an address in DC1
that no server has is dropped at the gateway instead of bouncing between sites.

</details>

### Users and the anycast service

All three Internet borders announce `198.51.100.0/24`, and each DC has a web server on the same
address, `198.51.100.80`. One address served from several places is called **anycast**. Which DC a
user reaches is decided entirely by BGP in the ISPs. The users' ISP, ISP-B, picks the path with the
shortest AS path, which is its own customer DC1. The page says who answered: `hello from dc1-web`.

The motivation for anycast is simple: a user wants the service and doesn't care which server gives it,
so let the network find one ([RFC 1546](https://www.rfc-editor.org/rfc/rfc1546.html)). The users need
no list of sites, and if DC1 withdraws the prefix, the same address leads to another DC.

The cost is control. The network picks the server for every packet, not for every customer. If
routing changes in the middle of a download, the packets arrive at a server that has never heard of
that connection. So anycast suits services whose exchanges are much shorter than the time between
routing changes ([RFC 4786 §4.1](https://www.rfc-editor.org/rfc/rfc4786.html#section-4.1)), and a
short web page like this one is a good fit.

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

The lab carries seven flows, each the life of one packet. Watch them in the viewer (**Open the
viewer** on the lab page). At every hop it shows three things, step by step: the packet's headers,
the lookups that chose the path (in tabs by layer), and what happened there. Or follow them yourself
with the commands at each hop (`lab.yaml`, `flows:`):

| Flow | What it shows |
|---|---|
| `east-west-dc1`, `-dc2`, `-dc3` | the same app-to-database flow in each fabric, side by side: one spine, then a super-spine, then a plane |
| `routed-irb` | app subnet to web subnet in DC1: symmetric IRB on the L3 VNI |
| `replication` | DC1 to DC2: three VXLAN tunnels and an MPLS VPN label |
| `replication-probe` | the same path with PYITE's own numbered UDP packets, five a second, so you can follow one packet and count loss on every link |
| `user-anycast` | a user reaching the nearest DC |

A good first look is the replication path from the primary's side:

```bash node=dc1-db
traceroute -n -q 1 -w 1 10.2.10.12
```

Every VXLAN tunnel is invisible to traceroute, which only sees routed hops. So you'll see five
hops: the leaf's gateway, DC1's WAN gateway, DC2's WAN gateway, DC2's leaf and the standby. Hops 2
and 3, the two WAN gateways, both show `192.0.0.8`. A gateway has no address of its own in VRF
`prod`. So Linux sources the reply from the IPv4 dummy address (RFC 7600), which it uses when no real
address is set.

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

## Summary

- The underlay routes between switch loopbacks and knows nothing about tenants. The overlay wraps the
  servers' frames in VXLAN, from one leaf's loopback to another's.
- EVPN lets BGP announce where every MAC and IP address lives, so a leaf can answer an ARP request
  itself instead of flooding it. The cost is a route for every host.
- With symmetric IRB both the ingress and the egress leaf route the packet, over the VRF's L3 VNI. A leaf
  then needs only the subnets it serves.
- The outer addresses between two leaves never change, so the VXLAN source port, a hash of the inner
  packet, is what spreads flows over the equal paths.
- Between sites a packet passes three VXLAN tunnels in turn. In the middle one it also crosses ISP-A's
  MPLS VPN, which keeps customers apart but encrypts nothing.
- Each WAN gateway announces summaries as Type-5 routes, so a leaf doesn't learn the hosts of other DCs.
  The price is that losing a DC's only WAN gateway cuts it off from the others.
- All three DCs announce one anycast prefix, and BGP in the ISPs decides which DC a user reaches.
- You traced the replication path and saw five routed hops, with every VXLAN tunnel invisible to
  traceroute. The standby follows the primary asynchronously, so it is always slightly behind.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay | The routed IP network between the switches' loopbacks | Concepts: Underlay and overlay |
| Overlay | The tenants' networks, carried in VXLAN on top of the underlay | Concepts: Underlay and overlay |
| VXLAN tunnel endpoint (VTEP) | A leaf that wraps frames in VXLAN and unwraps them | Concepts: Underlay and overlay |
| VXLAN network identifier (VNI) | The 24-bit number that says which segment (L2 VNI) or VRF (L3 VNI) a frame belongs to | Concepts: Underlay and overlay; Two kinds of VNI |
| Ethernet VPN (EVPN) Type-2 route | A BGP route that announces a host's MAC and IP address pair | Concepts: EVPN: BGP as the address book |
| EVPN Type-5 route | A BGP route that announces an IP prefix; the gateways use it for summaries | Between the DCs: gateways, not stretched tunnels |
| Symmetric integrated routing and bridging (IRB) | Routing at both the ingress and the egress leaf, over the virtual routing and forwarding table's (VRF) L3 VNI | Concepts: Two kinds of VNI |
| Route target | A community that says which VRFs import a route | Concepts: Two kinds of VNI; ISP-A's MPLS L3VPN |
| Route distinguisher | A value that keeps two customers' identical prefixes apart in BGP | Concepts: ISP-A's MPLS L3VPN |
| Wide area network (WAN) gateway | The border leaf that connects a DC to the shop's other DCs through ISP-A's VPN | The network |
| Anycast | One address announced from several places, with BGP choosing which one a user reaches | Users and the anycast service |
| Asynchronous replication | The primary commits without waiting for the standby | Concepts: Streaming replication |

## Verify

```bash
labctl check big-three-data-centers
```

This lab is informational for now: the network starts healthy and stays that way until you change
it. The checks are baselines that pass once it has converged. Hands-on challenges come in a later
release.

## Further consideration

- **When ISP-A goes down.** Shut `ispa-pe3`'s `eth3` (VRF `corp`, its link to DC3): which prefixes does
  DC3 lose, and which border would carry them over the Internet if you let it? How would you build
  that backup path without sending the database in the clear, and use it only while the VPN is down?
  Generic Routing Encapsulation (GRE) protected by IPsec is one example.
- **Keying.** Manually configured IPsec keys change only when someone changes them, and RFC 4303
  §3.3.3 says an implementation SHOULD NOT provide anti-replay service with manually distributed
  keys. Internet Key Exchange (IKEv2, in strongSwan or libreswan) negotiates and rotates them.
- **Real data center interconnect (DCI) designs.** This lab's gateways re-originate summaries. Other
  designs use EVPN multi-site border gateways that re-originate every route with their own next hop, or
  stretch Layer 2 between sites (with care: a broadcast storm then spans sites).
- **Anycast at scale.** Services can also steer users with the Domain Name System (DNS), and with
  BGP communities their ISPs offer (prepend to one peer only, lower local preference). Look at what
  ISP-B would need to offer.

## Reference

- RFC 7938, Use of BGP for Routing in Large-Scale Data Centers, §5.2.1 (ASN allocation per tier): https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1
- RFC 7348, VXLAN, §5: the frame format (24-bit VNI, UDP destination port 4789) and the outer UDP source port from a hash of the inner packet: https://www.rfc-editor.org/rfc/rfc7348.html#section-5
- RFC 7432, BGP MPLS-Based Ethernet VPN, §7.2 (MAC/IP Advertisement route) and §10 (ARP and Neighbor Discovery): https://www.rfc-editor.org/rfc/rfc7432.html#section-7.2
- RFC 8365, A Network Virtualization Overlay Solution Using EVPN
- RFC 9135, Integrated Routing and Bridging in EVPN, §5 (symmetric IRB procedures) and §8.1 (EVPN Router's MAC Extended Community): https://www.rfc-editor.org/rfc/rfc9135.html#section-5
- RFC 9136, IP Prefix Advertisement in EVPN
- RFC 9014, Interconnect Solution for EVPN Overlay Networks, Abstract and §3 (gateways interconnecting EVPN-Overlay and WAN networks): https://www.rfc-editor.org/rfc/rfc9014.html
- RFC 4364, BGP/MPLS IP Virtual Private Networks, §4.2, §4.3.1 and §5: route distinguishers, route targets, the VPN route label and tunneling to the egress PE: https://www.rfc-editor.org/rfc/rfc4364.html#section-5
- RFC 6996, Autonomous System (AS) Reservation for Private Use (64512–65534): https://www.rfc-editor.org/rfc/rfc6996.html
- RFC 7600, IPv4 Residual Deployment via IPv6 (4rd), which reserves 192.0.0.8 as the IPv4 dummy address; Linux `include/uapi/linux/in.h`, `INADDR_DUMMY`
- RFC 4303, IP Encapsulating Security Payload (ESP), §3.3.3 (anti-replay with manually distributed keys): https://www.rfc-editor.org/rfc/rfc4303.html#section-3.3.3
- PostgreSQL 16 documentation, chapter 27, High Availability, Load Balancing, and Replication; §27.2.5, Streaming Replication (asynchronous by default): https://www.postgresql.org/docs/16/warm-standby.html#STREAMING-REPLICATION
- PostgreSQL 16 documentation, `pg_basebackup` (`-R` writes `standby.signal` and the connection settings): https://www.postgresql.org/docs/16/app-pgbasebackup.html
- FRR 10.4 BGP documentation: EVPN, conditional advertisement, `aggregate-address`, and `neighbor PEER local-as AS-NUMBER no-prepend replace-as`: https://docs.frrouting.org/en/stable-10.4/bgp.html
- FRR LDP documentation
- Linux `bridge(8)`, `neigh_suppress` and `learning` port flags
- Linux kernel ip-sysctl documentation, `fib_multipath_hash_policy` and `fib_multipath_hash_fields`: https://docs.kernel.org/networking/ip-sysctl.html
- Linux source, `drivers/net/vxlan/vxlan_core.c` (one `dst_cache` per remote) and `include/net/ip_tunnels.h`, `ip_tunnel_dst_cache_usable()` (no cache for a marked packet): https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/ip_tunnels.h?h=v6.8
- RFC 7348, status (documents the deployed protocol), §3 (the problems VXLAN addresses), §4.2 (broadcasts sent to a multicast group) and §4.3 (no fragmentation by a VTEP; packet size in the underlay): https://www.rfc-editor.org/rfc/rfc7348.html#section-3
- RFC 7432 §1 (what EVPN improves on): https://www.rfc-editor.org/rfc/rfc7432.html#section-1
- RFC 8365 §10.1 (data center interconnect using gateways): https://www.rfc-editor.org/rfc/rfc8365.html#section-10.1
- RFC 9135 §4 (symmetric and asymmetric IRB compared): https://www.rfc-editor.org/rfc/rfc9135.html#section-4
- RFC 9136 §2.2 (the need for the EVPN IP prefix route: floating IP example): https://www.rfc-editor.org/rfc/rfc9136.html#section-2.2
- RFC 2547, BGP/MPLS VPNs, March 1999 (Rosen and Rekhter, Cisco Systems): https://www.rfc-editor.org/rfc/rfc2547.html
- RFC 4364 §1.3, §1.5, §1.6 and §13 (overlapping addresses, core scaling, no encryption): https://www.rfc-editor.org/rfc/rfc4364.html#section-1.5
- RFC 6996 §4 (private AS numbers removed before the global Internet): https://www.rfc-editor.org/rfc/rfc6996.html#section-4
- RFC 1546, Host Anycasting Service, November 1993: https://www.rfc-editor.org/rfc/rfc1546.html
- RFC 4786, Operation of Anycast Services, §4.1 (which services suit anycast): https://www.rfc-editor.org/rfc/rfc4786.html#section-4.1
- PostgreSQL 9.0 release notes, September 20, 2010 (Streaming Replication): https://www.postgresql.org/docs/release/9.0.0/
- PostgreSQL 16 documentation, §27.2.8, Synchronous Replication, incl. §27.2.8.4 (commits "may never be completed" if a synchronous standby crashes): https://www.postgresql.org/docs/16/warm-standby.html#SYNCHRONOUS-REPLICATION
