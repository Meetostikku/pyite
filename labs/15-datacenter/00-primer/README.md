# Data center fabric basics

A data center holds thousands of servers, and most of their traffic goes from one server to another
inside the building: a web server asking a database, a backup copying to storage. This module
builds the network that carries that traffic, a **fabric**, in two layers: a routed core of
switches, and on top of it the virtual networks the servers actually see. This lesson comes first:
the ideas and the words, with no commands.

## The problem with a tree of switches

The classic campus network is a tree: access switches, joined by bigger switches, joined by bigger
ones still, with Spanning Tree Protocol (STP) blocking every extra link so frames can't loop. That
suits traffic going up and out to the Internet.

It fits a data center badly. Half the links sit idle, blocked by STP. Traffic between two racks
climbs to the top of the tree and back down, through whichever switch happens to be the root. And
one misbehaving switch can flood a whole layer 2 domain.

## Leaf and spine

The answer is a **leaf-spine** fabric, also called a Clos network after the engineer who described
it for telephone exchanges. It has two rows:

- **leaves**: one or two switches at the top of each rack, connecting its servers;
- **spines**: a few switches that connect every leaf.

Every leaf connects to every spine, and leaves never connect to each other, nor spines to spines.
So any two servers in different racks are exactly three switches apart: leaf, spine, leaf. Need more
bandwidth? Add a spine. More racks? Add leaves.

```mermaid
flowchart TD
  S1["spine1"] --- L1["leaf1"]
  S1 --- L2["leaf2"]
  S1 --- L3["leaf3"]
  S2["spine2"] --- L1
  S2 --- L2
  S2 --- L3
```

## A routed underlay with ECMP

The links between leaves and spines are routed, not bridged: each one is a tiny subnet, such as a
`/31`, so there's no STP and nothing to block. Each switch has a loopback address, such as
`10.255.0.11` on leaf1.

leaf1 then has one path to leaf2 through each spine, all the same length. It uses them all at once:
**Equal-Cost Multi-Path (ECMP)**. Each flow is hashed onto one path, so a flow's packets stay in
order, while different flows spread across every spine. Lose a spine and the flows on it move to
the others.

This routed layer is the **underlay**. Its only job is to move packets between switch loopbacks.

## Why BGP in the underlay

You might expect an Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) here.
Many large fabrics run Border Gateway Protocol (BGP) instead, as External BGP (eBGP) between every
leaf and spine: it scales to huge fabrics, its policy controls are fine-grained, and it's one
protocol for underlay and overlay alike.

Each leaf gets its own Autonomous System Number (ASN), say 65101 for leaf1 and 65102 for leaf2.
The spines share one, 65000, or get one each. Then BGP's own loop check helps: a route that has
passed through the spines' ASN is never accepted back by a spine.

## Multipath relax and valley routes

Two catches come with eBGP.

**Multipath relax.** BGP only shares traffic over paths it considers equal, and by default that
includes an identical list of ASNs. If the spines have different ASNs, leaf1's two paths to leaf2
read `65001 65102` and `65002 65102`: the same length, but not identical. Relaxing that rule to
"same length is enough" turns ECMP back on.

**Valley routes.** If a leaf re-advertises what it learned from one spine to the other, a spine can
learn a path that dips down through a leaf and climbs back up: spine, leaf, spine. That's a
**valley**, and a leaf should never carry other racks' traffic. A shared spine ASN blocks it by the
loop check; otherwise each leaf exports only its own routes.

Underlay failures are found by Bidirectional Forwarding Detection (BFD), which notices a dead link
in milliseconds so BGP can drop that path at once.

## The overlay: layer 2 over layer 3

Routing solved the fabric's problems, but servers still need layer 2 neighbours: a virtual machine
that moves from rack 1 to rack 7 must keep its address, and some clusters expect to share one
subnet. So the fabric carries virtual layer 2 networks on top of the routed one: the **overlay**.

The leaf takes the server's Ethernet frame and wraps it in a User Datagram Protocol (UDP) packet
addressed from its own loopback to the far leaf's loopback. The spines see an ordinary Internet Protocol (IP)
packet and route it. The far leaf unwraps it and delivers the original frame. It's like sending a letter
inside a courier's envelope: the courier reads only the outer address.

## VXLAN: the envelope

The wrapping is **Virtual Extensible LAN (VXLAN)**. A switch that wraps and unwraps is a **VXLAN
Tunnel Endpoint (VTEP)**, here each leaf, named by its loopback address. Each virtual network has a
24-bit number, the **VXLAN Network Identifier (VNI)**, such as 10010 for one tenant's subnet:
room for 16 million networks, compared with 4,094 Virtual LANs (VLANs).

```mermaid
block-beta
  columns 1
  a["outer Ethernet · to spine"]
  b["outer IP · 10.255.0.11 → 10.255.0.12"]
  c["UDP · port 4789"]
  d["VXLAN · VNI 10010"]
  e["original frame · h1 → h2"]
```

The envelope adds 50 bytes, so the fabric's links need a Maximum Transmission Unit (MTU) a little
larger than the servers', usually 9,000-byte jumbo frames.

## EVPN: telling VTEPs who is where

VXLAN is only the envelope. A leaf still has to know which VTEP a Media Access Control (MAC)
address lives behind. Early VXLAN learned it the way a switch does, by flooding unknown frames to
every VTEP and watching the replies. That floods the whole fabric.

**Ethernet Virtual Private Network (EVPN)** replaces flood-and-learn with a control plane. When
leaf1 learns h1's MAC on a port, it advertises it in BGP: "MAC `aa:c1:ab:00:00:01`, IP
`192.168.10.10`, VNI 10010, behind VTEP `10.255.0.11`". Every other leaf installs it before any
traffic arrives. The overlay sessions usually run as Internal BGP (iBGP), with the spines as
**Route Reflectors (RRs)**, so each leaf peers with two spines rather than every other leaf.

## EVPN route types

EVPN routes come in numbered types. The module uses five:

| Type | Name | What it says |
|---|---|---|
| 1 | Ethernet auto-discovery | "I'm attached to this Ethernet Segment" (multihoming) |
| 2 | MAC/IP advertisement | "this MAC, and maybe its IP, is behind me" |
| 3 | Inclusive Multicast Ethernet Tag (IMET) | "send me this VNI's flooded traffic" |
| 4 | Ethernet Segment | "I'm a candidate forwarder for this segment" (multihoming) |
| 5 | IP prefix | "this subnet is reachable through me" |

Some traffic still has to be flooded: Broadcast, Unknown Unicast, and Multicast (BUM) traffic, such
as an Address Resolution Protocol (ARP) request. Type 3 routes tell each leaf which VTEPs belong to a
VNI, and the sending leaf sends one copy to each: **ingress replication**, with no multicast needed
in the underlay.

EVPN borrows the tools of a Layer 3 Virtual Private Network (L3VPN). Each virtual network is a
**MAC-VRF**, a per-tenant MAC table named after Virtual Routing and Forwarding (VRF) tables, with a
Route Distinguisher (RD) to keep its routes unique and a Route Target (RT) to decide which leaves
import them.

## Routing between subnets: the anycast gateway

Servers in different subnets need a router. In a fabric, every leaf is that router. Each leaf that
serves subnet `192.168.10.0/24` gets the same gateway address, `192.168.10.1`, and the same gateway
MAC: an **anycast gateway**. A server's first hop is always its own leaf, and a virtual machine that
moves racks finds the same gateway already waiting.

The interface that joins a bridged network to a routing table is the **Integrated Routing and
Bridging (IRB)** interface. Each tenant's routing table is an **IP-VRF**, a VRF table for that tenant
alone.

## Symmetric IRB

When h1 on leaf1 sends to a server in another subnet behind leaf2, both leaves route:

1. leaf1 routes h1's packet in the tenant's IP-VRF, finds the destination behind leaf2, and sends it
   in VXLAN with a **layer 3 VNI**, one VNI per tenant, such as 50000, rather than the subnet's VNI.
2. leaf2 sees VNI 50000, routes in the same IP-VRF, and bridges the packet to the server.

The inner frame is addressed to leaf2's own MAC, the **Router's MAC (RMAC)**, which leaf2
advertises with its routes. Because both ends route, it's called **symmetric**. Neither leaf needs
every subnet of the tenant, only the ones it serves, and type 5 routes carry whole subnets, not
just single hosts.

```mermaid
flowchart TD
  H1["h1 · 192.168.10.10"] --> L1["leaf1 routes in IP-VRF<br/>VNI 50000 · RMAC of leaf2"]
  L1 --> SP["spine routes the outer packet"]
  SP --> L2["leaf2 routes in IP-VRF<br/>bridges to the server"]
  L2 --> H2["server · 192.168.20.20"]
```

## Multihoming: one server, two leaves

A server usually plugs into two leaves, so a leaf failure doesn't cut it off. The server bonds its
two links into one Link Aggregation Group (LAG). The two leaves must look like one switch to it, a
**Multi-Chassis Link Aggregation Group (MC-LAG)**, and EVPN does that without the cable between the
leaves that older designs needed.

The links to one server are an **Ethernet Segment (ES)**, named by a 10-byte **Ethernet Segment
Identifier (ESI)**, such as `00:11:11:11:11:11:11:11:11:01`, configured the same on both leaves. In
**all-active** mode both leaves forward the server's traffic.

- **Designated Forwarder (DF):** only one leaf may send flooded traffic down to the server, or it
  would get every broadcast twice. The leaves elect it, using type 4 routes.
- **Aliasing:** a remote leaf learns h1's MAC from leaf1 only, but the type 1 routes say leaf2 is on
  the same segment, so it shares traffic across both.
- **Mass withdraw:** when leaf1 loses the segment, one type 1 withdrawal moves every MAC behind it
  to leaf2 at once, rather than one route per MAC.

## The border leaf

Traffic for the outside world leaves through a **border leaf**: a leaf whose neighbours are routers,
not servers. It hands each tenant's IP-VRF to an external router over its own link and BGP session,
called **VRF-lite**. It re-advertises the routes it learns from outside into the fabric as type 5
routes, and often gives the tenant just a default route, `0.0.0.0/0`, so the leaves need no Internet
table.

## Check your understanding

1. A fabric has 4 spines and 20 leaves. How many paths does leaf1 have to leaf9, and how many switches
   does a packet cross?

   <details class="deeper"><summary>Answer</summary>

   Four equal-cost paths, one through each spine, and three switches on each: leaf1, a spine,
   leaf9.

   </details>

2. The spines are AS 65001 and AS 65002. Why doesn't leaf1 use both paths to leaf2 until multipath
   relax is on?

   <details class="deeper"><summary>Answer</summary>

   By default BGP only load-shares across paths with an identical AS path, and these differ in the
   spine's ASN. Relaxing the rule accepts any paths of the same length.

   </details>

3. What does a spine see when it forwards a VXLAN packet from leaf1 to leaf2?

   <details class="deeper"><summary>Answer</summary>

   An ordinary IP packet from `10.255.0.11` to `10.255.0.12`, UDP port 4789. It routes on the outer
   addresses and never looks at the frame inside.

   </details>

4. h1 sends an ARP broadcast. Which EVPN route type told leaf1 where to send copies?

   <details class="deeper"><summary>Answer</summary>

   Type 3, IMET: each leaf in that VNI advertised one, so leaf1 knows the VTEPs to replicate to.

   </details>

5. A server is dual-homed to leaf1 and leaf2. Which leaf sends it a broadcast from elsewhere in the
   fabric?

   <details class="deeper"><summary>Answer</summary>

   Only the Designated Forwarder for that Ethernet Segment, elected with type 4 routes.

   </details>

## Where you'll see this

- `dc-leaf-spine-underlay-ebgp-underlay`: the Clos fabric and its eBGP underlay.
- `dc-leaf-spine-underlay-ecmp-multipath-relax`: ECMP and multipath relax.
- `dc-leaf-spine-underlay-valley-routes`: valley routes and ASN design.
- `dc-leaf-spine-underlay-fast-failover`: BFD and failover.
- `dc-evpn-vxlan-l2-evpn-overlay`, `dc-evpn-vxlan-l2-vxlan-mac-vrf`: the overlay, VTEPs, VNIs and the MAC-VRF.
- `dc-evpn-vxlan-l2-route-type-3-imet`, `dc-evpn-vxlan-l2-route-type-2-forwarding`: types 3 and 2.
- `dc-evpn-irb-anycast-gateways`, `dc-evpn-irb-tenant-ip-vrf`: anycast gateways and the IP-VRF.
- `dc-evpn-irb-symmetric-irb-l3vni`, `dc-evpn-irb-route-type-5-forwarding`: symmetric IRB and type 5.
- `dc-evpn-multihoming-mc-lag-no-peer-link`, `dc-evpn-multihoming-esi-type-4-type-1`: Ethernet Segments.
- `dc-evpn-multihoming-df-election`, `dc-evpn-multihoming-aliasing-mass-withdraw`: DF, aliasing, mass withdraw.
- `dc-border-leaf-vrf-lite-handoff`, `dc-border-leaf-external-ebgp-type-5`, `dc-border-leaf-default-route-injection`: the border leaf.
- `dc-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
