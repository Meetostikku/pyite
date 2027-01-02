# Transit at scale: hub-and-spoke on three clouds

## Introduction

**What a transit hub is.** On a public cloud, an organization can end up with many private networks:
Virtual Private Clouds (VPCs) on Amazon Web Services (AWS) and Google Cloud, virtual networks (VNets) on
Microsoft Azure. There is one per application or team, one per stage such as production and development,
and links to the organization's own data center. Many of them need to reach each other. A **transit hub** is
the one place they all connect to, and the router that carries traffic between them.

**The problem it solves.** The first tool for joining two VPCs is peering, and peering is not transitive: if
A peers with B and B with C, A still can't reach C through B. So every pair that needs to talk needs a
peering of its own, and the count grows much faster than the number of networks; Part 1 does the
arithmetic. A hub turns that mesh into a star: every network connects once, to the hub, and the hub routes
between them. The idea is older than the cloud. Part 3 meets it again in Border Gateway Protocol (BGP) route
reflection, which turns a full mesh of routing sessions into a star in the same way.

**Where it came from.** The do-it-yourself hub-and-spoke on AWS is a *transit
VPC*: a central VPC with Amazon Elastic Compute Cloud (EC2) instances running router software, and a Virtual Private Network (VPN) from every spoke to it,
typically BGP over IPsec. AWS's multi-VPC whitepaper lists what that design cost: the price of running third-party appliances on instances,
"up to 1.25 Gbps per VPN tunnel", and the work of keeping those instances highly available yourself
([AWS whitepaper, *Transit VPC solution*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-vpc-solution.html)).

AWS announced Transit Gateway on November 26, 2018, as a service to connect thousands of VPCs and on-premises
networks through one gateway
([AWS, *Introducing AWS Transit Gateway*](https://aws.amazon.com/about-aws/whats-new/2018/11/introducing-aws-transit-gateway/)).
With AWS Transit Gateway, the hub became something AWS runs: no third-party appliances, no VPN overlay, and AWS manages its high
availability and scaling ([AWS whitepaper, *AWS Transit Gateway*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-gateway.html)).

On Azure, the hub you build yourself is still a published design: a hub VNet holding an appliance, with every
spoke peered to it (Part 3). Azure Virtual WAN is the hub Microsoft runs for you (Part 4). Google Cloud
Network Connectivity Center (NCC) was announced in preview on March 23, 2021, by Rohith Ramkumar, a
product manager for Cloud Networking
([Google Cloud blog, *Introducing Network Connectivity Center*](https://cloud.google.com/blog/products/networking/announcing-network-connectivity-center)).

**Where it's used today.** All three clouds document the hub as the normal way to join many networks. AWS's
multi-VPC whitepaper says you can typically use one transit gateway to connect all your VPCs in a Region, and
its route tables to isolate them wherever needed
([AWS whitepaper, *AWS Transit Gateway*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-gateway.html)).
Microsoft's hub-spoke reference architecture makes the hub VNet the central point of connectivity for the
spokes and for on-premises networks, the place for shared services, and its primary point of egress
(Azure Architecture Center, *Hub-spoke network topology in Azure*). Google Cloud's NCC hub joins VPC networks
and hybrid links in a mesh or a star (Google Cloud, *Connectivity topologies*).

**Where this lesson fits.** This is the first lesson of the module *Transit at scale*, which comes after
`cloud-foundations`. It teaches the hub on all three clouds, and how this module's labs imitate one. Next,
`cloud-transit-reading-route-order` asks which route a hub picks when several offer the same prefix. Then
the series `cloud-transit-hub` builds a hub step by step, from `cloud-transit-hub-route-evaluation` and
`cloud-transit-hub-segmentation` to the Azure way in `cloud-transit-hub-hub-vnet-nva` and
`cloud-transit-hub-nva-ecmp`, then central egress and a second Region, and `cloud-transit-troubleshooting` ends the
module.

## Before you start

This module builds on `cloud-foundations`, and on one lab in it above all: `platform-cloud-connect-transit`,
where you built a transit gateway by hand, with two route tables as Linux Virtual Routing and Forwarding
(VRF) devices and FRR route leaking between them. This lesson recalls that lab in one picture and does not
teach it again. You also need:

- `platform-reading-cloud`: Virtual Private Clouds (VPCs), route tables, peering, and why peering is not
  transitive.
- `routing-vrf-lite`: several routing tables on one router.
- `bgp`: an external BGP (Border Gateway Protocol) session, the AS (autonomous system) path, and the
  Multi-Exit Discriminator (MED).
- `auto-opentofu`: plan, apply and state. This module's labs are written in OpenTofu.
- The cloud primer in the same foundations module: the control plane, which stores and programs routes, and the data
  plane, which forwards packets.
- A site-to-site Virtual Private Network (VPN): an encrypted tunnel that joins two networks over the Internet.

## Concepts for this lesson

- **Spoke.** One network that joins the hub: a VPC, an Azure virtual network (VNet), a Google Cloud VPC
  network, or a link to a data center.
- **Hub.** The one place every spoke connects to, and that routes between them. The Transit Gateway of
  Amazon Web Services (AWS), an Azure hub VNet, an Azure Virtual WAN (wide area network) hub and a Google Cloud Network Connectivity Center (NCC) hub are all
  hubs, built in different ways.
- **Transitive.** If A connects to B and B to C, can A reach C through B? Peering says no. A hub says yes:
  that is its job.
- **Attachment** (AWS's word; Azure says *connection*, Google Cloud says *spoke*). The link between one
  spoke and the hub. A packet enters the hub from an attachment and leaves by another.
- **Association.** Which hub route table looks up the packets that arrive *from* an attachment.
- **Propagation.** Which hub route tables learn the spoke's own address ranges, pointing back at its
  attachment.
- **Segmentation.** Keeping groups of spokes apart on one hub, such as production and development, with
  several route tables instead of several hubs.
- **Availability Zone (AZ).** One of the isolated locations an AWS Region is made of. A VPC attachment has a
  subnet in each zone it serves (Part 6).
- **Owner account.** On AWS, the account that owns the transit gateway and its route tables; other accounts
  can attach to a shared hub but not route it (Part 7).

**How the ten Parts fit together.** Read Parts 1 and 2 first: the later Parts build on them.

| Parts | What they cover |
|---|---|
| 1 | why many networks meet at a hub, on any cloud |
| 2, 6, 7, 9, 10 | AWS Transit Gateway: its route tables, then zones, accounts, flow logs and the bill |
| 3, 4, 8 | the other hubs: the Azure hub VNet (3), Azure Virtual WAN (4 and 8) and Google Cloud NCC (4) |
| 5 | how this module's labs imitate a hub in Linux |

Part 5 is about the labs, not about a cloud. If you are reading for the concepts, go from Part 4 to Part 6 and
come back to Part 5 before the first lab.

## Part 1 — Why a hub

Picture six VPCs that all need to reach each other. With peering, each pair needs its own peering
connection, and each VPC's route table needs a route for every other VPC. That is 6 × 5 ÷ 2 = 15 peerings,
and the seventh VPC adds six more. In general, *n* networks need *n*(*n* − 1)/2 peerings. And because peering
is not transitive, you can't save any by going through a neighbor.

A hub turns the mesh into a star: every spoke connects once, to the hub, and the hub routes between them. Six
VPCs need six attachments; the seventh needs one more. Each VPC's route table needs only a route that sends
"everything that isn't mine" to the hub. AWS's own example of a transit gateway as a central router shows
exactly that: each VPC table holds its local route and `0.0.0.0/0` to the transit gateway (AWS, *How
transit gateways work*).

**Where the mesh stops scaling.** AWS's multi-VPC whitepaper does the arithmetic for 100 VPCs: a full mesh
takes 4,950 peering connections, and one VPC can have at most 125 active peering connections. Peering also
doesn't share hybrid links: a VPC can't reach the data center over a peered VPC's VPN or Direct Connect
connection (Direct Connect is AWS's private circuit service), so each VPC needs its own.

Peering still has its place. The whitepaper recommends it when fewer than 10 VPCs need to be connected,
and says it "offers the lowest overall cost and highest aggregate performance" of the inter-VPC options
([AWS whitepaper, *VPC peering*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/vpc-peering.html)).
A hub buys manageability. Its price in latency, in the comparison table on the whitepaper's transit VPC page, is an
"Additional Transit Gateway hop", and it has a bill of its own (Part 10).

**Predict.** On a hub with one route table that every spoke both associates with and propagates into, can
production reach development? What would you need to change so that it can't, without removing either from
the hub?

```show
title: "Spoke to spoke through one hub"
text: "Simulated: four spoke VPCs on one hub, each with one attachment. prod sends to shared; the hub does the routing that peering would have needed a separate connection for."
simplifies: "One hub route table, as a new hub starts with; the next Part splits it in two. Each spoke stands for a whole VPC and its router."
stage:
  nodes:
    prod: {at: [100, 60], kind: host, label: "prod 10.1.0.0/16"}
    dev: {at: [100, 300], kind: host, label: "dev 10.2.0.0/16"}
    hub: {at: [450, 180], kind: router, label: "hub: one route table"}
    shared: {at: [800, 60], kind: host, label: "shared 10.3.0.0/16"}
    egress: {at: [800, 300], kind: host, label: "egress 10.4.0.0/16"}
  links: [prod-hub, dev-hub, hub-shared, hub-egress]
tables:
  "connections needed":
    columns: [design, "for 4 VPCs", "for 6 VPCs"]
    rows: []
simulate:
  - caption: "With peering, every pair of VPCs needs its own connection: 4 × 3 ÷ 2 = 6 for these four, 15 for six."
    tables: {"connections needed": {set: [["full mesh of peerings", "6", "15"]]}}
  - caption: "With a hub, every VPC attaches once. prod's own route table sends everything outside 10.1.0.0/16 to its attachment."
    tables: {"connections needed": {set: [["hub-and-spoke", "4", "6"]]}}
    send: [{from: prod, to: hub, label: "10.1.1.10 → 10.3.1.10", color: "#e8590c"}]
  - caption: "The hub looks up 10.3.1.10, finds shared's range, and sends the packet out of shared's attachment. Transitive: prod reached shared through the hub."
    send: [{from: hub, to: shared, label: "10.1.1.10 → 10.3.1.10", color: "#e8590c"}]
  - caption: "With one table, every spoke's range is in it, so dev and egress are just as reachable from prod. That is the problem the next Part solves."
    send: [{path: [shared, hub, prod], label: "reply", color: "#c2255c"}]
```

**What happened.** The hub replaced the mesh, but it also made everything reachable from everything, because
one table holds every spoke's range. With one table, the answer to the Predict is yes: production reaches
development. Keeping them apart takes more than one table, which is the next Part.

```quiz
question: "Eight VPCs all need to reach each other. How many peering connections does a full mesh need, and how many attachments does a hub need?"
choices:
  - text: "28 peerings; 8 attachments"
    correct: true
    why: "8 × 7 ÷ 2 = 28 pairs, each its own peering. A hub needs one attachment per VPC."
  - text: "8 peerings; 8 attachments"
    why: "Peering isn't transitive, so a ring of 8 peerings can't carry traffic between VPCs that aren't neighbors."
  - text: "56 peerings; 1 attachment"
    why: "A peering serves both directions, so each pair counts once; and every VPC needs its own attachment."
```

## Part 2 — AWS Transit Gateway: route tables, association, propagation

AWS calls a transit gateway "a Regional virtual router" between your VPCs and on-premises networks (AWS, *How
transit gateways work*). You built one by hand in `platform-cloud-connect-transit`; here is that lab in one
picture.

```mermaid
flowchart TD
  P["attachment prod"] -->|associated| SP["rt-spokes<br/>looks up prod and dev"]
  D["attachment dev"] -->|associated| SP
  S["attachment shared"] -->|associated| SH["tgw-rt<br/>looks up shared"]
  S -.->|propagates| SP
  P -.->|propagates| SH
  D -.->|propagates| SH
  S -.->|propagates| SH
```

Solid arrows are associations, dashed ones propagations. The rules behind the picture, from AWS's page:

- **A transit gateway comes with a default route table**, and by default it is both the default association
  table and the default propagation table. So every new attachment lands in it and propagates into it:
  Part 1's single table. In OpenTofu, the arguments `transit_gateway_default_route_table_association` and
  `transit_gateway_default_route_table_propagation` on `aws_ec2_transit_gateway_vpc_attachment` are both
  `true` unless you set them to `false` (Terraform AWS provider documentation).
- **Each attachment is associated with exactly one route table.** A table can have zero or many attachments
  associated with it.
- **An attachment can propagate to one or more route tables.** A VPC attachment propagates the VPC's address
  ranges (its CIDR blocks; CIDR is Classless Inter-Domain Routing, the `10.1.0.0/16` notation). You can't
  filter what an attachment propagates: all of its routes or none.
- **Static routes** are ones you add to a table yourself. When a static route and a propagated route have the
  same destination, the static one wins and the propagated one isn't in the table at all. The full order is
  the subject of the next lesson, `cloud-transit-reading-route-order`.
- **A blackhole route** is a static route that drops whatever matches it.
- **Peering two transit gateways** works with static routes only: no propagation across the peering.

AWS's scenario "isolated VPCs with shared services" is the picture above: each isolated VPC is associated
with the isolated table and propagates to the shared table; the shared services VPC is associated with the
shared table and propagates to both. The two directions of one conversation are looked up in two different
tables. A packet from prod to shared is looked up in `rt-spokes`; shared's reply is looked up in `tgw-rt`.
Both tables need a route, one for each direction.

**Why `tgw-rt`.** The second table has the name this module's labs give it. In the labs `tgw-rt` is the
hub's first table: every attachment starts there, and it stays the table that shared, egress and the VPN are
associated with after prod and dev move to `rt-spokes` in the segmentation lab.

**Why two knobs.** Association and propagation answer different questions, and keeping them apart is what
makes segmentation possible. Association decides where a spoke's own packets are looked up; propagation
decides which tables can find the spoke. A spoke can be findable from a table it never uses, which is
exactly shared's place in the picture above.

**Several tables, or several hubs?** AWS's multi-VPC whitepaper says that typically one transit gateway per
Region connects all of its VPCs, with transit gateway route tables isolating them where needed, and that a
second gateway isn't needed for high availability. It also names the case for more than one: limiting the
blast radius of a misconfiguration, keeping control-plane operations apart, and ease of administration
([AWS whitepaper, *AWS Transit Gateway*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-gateway.html)).
Route tables keep spokes apart on one hub; separate hubs also keep a mistake in one from reaching the
other.

**When propagation does nothing.** A transit gateway doesn't route between VPCs with identical or
overlapping CIDRs. If a newly attached VPC's range is identical to or overlaps the range of a VPC already
attached, the new VPC's routes aren't propagated into the hub's route table
([AWS, *Amazon VPC attachments*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html)). What you
see is a range missing from the table, so an address plan with no overlaps comes before the hub.

**Blackhole routes.** Add a central egress VPC, with a static `0.0.0.0/0` in `rt-spokes` pointing at its
attachment, and something changes for prod's packet to dev. `rt-spokes` has no route to `10.2.0.0/16`, but now
`0.0.0.0/0` matches it, so the packet goes to the egress VPC and perhaps on from there. A blackhole route for
`10.0.0.0/8` in `rt-spokes` stops that: it is more specific than the default route, so dev's addresses hit
it and are dropped. Shared's `10.3.0.0/16` is more specific still, so shared stays reachable. In OpenTofu it
is an `aws_ec2_transit_gateway_route` with `blackhole = true` and no attachment.

**Appliance mode** is a setting on one VPC attachment, for a stateful appliance in that VPC: one, such as a
firewall, that remembers the connections it has seen. With it on, the transit gateway keeps both directions of a flow in one Availability Zone of that attachment. Part 6
of this lesson shows why that matters; the module "Inspection and visibility" builds with it.

**Predict.** In the card below, prod sends to dev after the egress route is added. Which table does the hub
look the packet up in, which route matches first, and what happens to the packet?

```show
title: "Two tables, a default route and a blackhole"
text: "Simulated: prod and dev are associated with rt-spokes, shared and egress with tgw-rt. Follow which table each lookup happens in."
simplifies: "One hub, four VPC attachments, and only the routes this example needs. tgw-rt also holds every spoke's range, which the card doesn't list."
stage:
  nodes:
    prod: {at: [100, 60], kind: host, label: "prod 10.1.0.0/16"}
    dev: {at: [100, 300], kind: host, label: "dev 10.2.0.0/16"}
    hub: {at: [450, 180], kind: router, label: "transit gateway"}
    shared: {at: [800, 60], kind: host, label: "shared 10.3.0.0/16"}
    egress: {at: [800, 300], kind: host, label: "egress 10.4.0.0/16"}
  links: [prod-hub, dev-hub, hub-shared, hub-egress]
tables:
  "rt-spokes (prod, dev)":
    columns: [destination, target, type]
    rows:
      - ["10.3.0.0/16", "shared", "propagated"]
simulate:
  - caption: "prod sends to shared. The packet arrives from prod's attachment, so the hub looks it up in rt-spokes and finds shared's propagated range."
    send: [{path: [prod, hub, shared], label: "10.1.1.10 → 10.3.1.10", color: "#e8590c"}]
  - caption: "shared's reply arrives from shared's attachment, so it is looked up in tgw-rt, a different table, where prod's range was propagated."
    send: [{path: [shared, hub, prod], label: "reply", color: "#c2255c"}]
  - caption: "prod sends to dev. rt-spokes has no route for 10.2.0.0/16, so the hub drops it: isolation without a filter."
    send: [{from: prod, to: hub, label: "10.1.1.10 → 10.2.1.10", color: "#e8590c", drop: "no route in rt-spokes"}]
  - caption: "Someone adds a static default route to the egress VPC for Internet traffic."
    tables: {"rt-spokes (prod, dev)": {set: [["0.0.0.0/0", "egress", "static"]]}}
  - caption: "Now prod's packet to dev matches 0.0.0.0/0 and goes to the egress VPC. Isolation is gone, though no one touched dev."
    send: [{path: [prod, hub, egress], label: "10.1.1.10 → 10.2.1.10", color: "#c92a2a"}]
  - caption: "A blackhole for 10.0.0.0/8 is more specific than the default route, so dev's addresses hit it; 10.3.0.0/16 is more specific still, so shared is still reached."
    tables: {"rt-spokes (prod, dev)": {set: [["10.0.0.0/8", "(blackhole)", "static"]]}}
    send: [{from: prod, to: hub, label: "10.1.1.10 → 10.2.1.10", color: "#e8590c", drop: "blackhole 10.0.0.0/8"}]
```

**What happened.** Association picked the table; the longest matching prefix in that table picked the route.
Isolation came from a missing route, so any broader route that covered the gap, such as a default route,
undid it. The blackhole put the gap back on purpose, and longest prefix match kept shared reachable through
it.

```quiz
question: "prod (associated with rt-spokes) reaches shared, but shared's replies never arrive. rt-spokes has shared's range. Where do you look next?"
choices:
  - text: "In tgw-rt, the table shared's attachment is associated with: does it have prod's range?"
    correct: true
    why: "The reply enters the hub from shared's attachment, so it is looked up in shared's associated table, not in rt-spokes."
  - text: "In rt-spokes again, for a route back to prod"
    why: "rt-spokes only looks up packets that arrive from prod and dev, and the reply arrives from shared."
  - text: "In shared's propagation settings: shared must also propagate to tgw-rt for the reply"
    why: "That puts shared's own range in tgw-rt; the reply needs prod's range there, which prod's propagation supplies."
```

```quiz
question: "Why does a blackhole route for 10.0.0.0/8 in rt-spokes still let prod reach shared at 10.3.1.10?"
choices:
  - text: "Shared's propagated 10.3.0.0/16 is a longer prefix than 10.0.0.0/8, and the most specific route is chosen first"
    correct: true
    why: "The transit gateway evaluates the most specific route for the destination first; the /16 beats the /8."
  - text: "Propagated routes always beat static ones"
    why: "It is the other way round for the same prefix: a static route wins over a propagated one."
  - text: "A blackhole only drops traffic between spokes in the same table"
    why: "A blackhole drops every packet that matches it in that table and that no more specific route catches."
```

## Part 3 — Azure: a hub virtual network with an appliance

Azure's classic hub-and-spoke has no hub router you rent. The hub is an ordinary VNet that holds shared
services, often a firewall or another network virtual appliance (NVA): a virtual machine (VM) that forwards traffic. Each spoke
VNet peers with the hub. Microsoft's reference architecture calls these peerings "nontransitive", so spoke 1
can't reach spoke 2 through the hub on peering alone (Azure Architecture Center, *Hub-spoke network
topology*).

The same page explains why the hub is worth the detour. The number of peerings per VNet is limited, so many
spokes that all need each other may not have enough; and a hub gives one place for what every spoke shares: the egress point, the
cross-premises gateway, the Domain Name System (DNS). The cost is stated too: spoke-to-spoke traffic through an NVA "adds a hop",
while direct peering between two spokes doesn't, and Microsoft suggests direct peering where low latency matters,
and for high-throughput, low-risk flows to cut Azure Firewall's processing costs
([Azure Architecture Center, *Hub-spoke network topology in Azure*](https://learn.microsoft.com/en-us/azure/architecture/networking/architecture/hub-spoke)).

What makes the hub transitive is routing *to the appliance*:

- **User-defined routes (UDRs).** You create a route table, add routes, and associate the table with subnets.
  Each subnet has zero or one route table. A route can have the next hop type **Virtual appliance** and the
  appliance's private Internet Protocol (IP) address. For spoke-to-spoke traffic, the spokes' subnets get a UDR that sends the
  other spokes' ranges to the NVA in the hub, and the NVA routes on (Microsoft Learn, *Virtual network traffic
  routing*).
- **The appliance must forward.** Its network interface needs Azure's **Enable IP forwarding** setting, which
  turns off the source and destination check for that interface, and the VM's operating system may need IP
  forwarding turned on too. The peerings must allow forwarded traffic.
- **Gateway transit.** One VPN or ExpressRoute gateway in the hub can serve every spoke: the hub's peering
  allows gateway transit, and each spoke's peering uses the remote virtual network's gateway. ExpressRoute is
  Azure's private connection to an on-premises network
  ([Microsoft Learn, *What is Azure ExpressRoute?*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-introduction)).

Typing a UDR for every range doesn't scale, and a UDR doesn't move when an appliance fails. **Azure Route
Server** adds BGP. From Microsoft's frequently asked questions page:

- It is a managed service in its own dedicated subnet, `RouteServerSubnet`, one per VNet.
- Your NVA runs multi-hop external BGP with it and must peer with both of its instances, advertising the same
  routes to both.
- Route Server uses ASN 65515 by default (ASN is autonomous system number); your NVA must use a different
  one.
- It programs the routes it learns into the VMs of its VNet and of peered VNets that use the remote gateway
  or Route Server. When two NVAs advertise the same route with the same AS path length, the VMs get both next
  hops and use equal-cost multipath (ECMP); a shorter AS path from one NVA wins outright.
- **It is not in the data path.** Packets go straight from VM to NVA and NVA to VM; Route Server only
  exchanges routes.
- It doesn't pass routes between NVAs and the VPN or ExpressRoute gateways until you turn on
  **branch-to-branch**.

**What Route Server is, in BGP terms.** Microsoft's overview describes it as acting "as a BGP route
reflector within your virtual network", and lists the problem it removes: no more updating route tables by
hand when VNet addresses change or an NVA announces new routes
([Microsoft Learn, *What is Azure Route Server?*](https://learn.microsoft.com/en-us/azure/route-server/overview)).

Route reflection is an Internet Engineering Task Force (IETF) standard, Request for Comments (RFC) 4456. It starts from Part 1's arithmetic: n BGP
speakers in one AS need n(n−1)/2 internal BGP sessions, which "clearly does not scale". A reflector passes
routes on so its clients don't need a full mesh
([RFC 4456 §1](https://www.rfc-editor.org/rfc/rfc4456.html#section-1)). A hub applies the same mesh-to-star
idea to forwarding.

**65515 is a private AS number.** It sits inside the 16-bit range reserved for private use, 64512 to 65534,
set aside in RFC 6996
([RFC 6996 §5](https://www.rfc-editor.org/rfc/rfc6996.html#section-5)). Route Server's FAQ doesn't say why
Microsoft picked that number; it only requires your NVA to use another.

<details class="deeper"><summary>Going deeper: where route reflection and private AS numbers come from</summary>

**Route reflection.** Who first proposed it, and who wrote the current specification, RFC 4456, is told in a fold in
the Concepts of `cloud-design-zones-overlay-hosts`, in the Cloud design module.

**Private AS numbers.** In March 1996, RFC 1930 (J. Hawkinson and T. Bates) recorded that the Internet Assigned
Numbers Authority (IANA) had reserved 64512 through 65535 "for private use (not to be advertised on the global
Internet)" ([RFC 1930 §10](https://www.rfc-editor.org/rfc/rfc1930.html#section-10)).

By 2013 the block of 1023 was too small: BGP had spread to new uses "such as data center networks". Four-octet AS
numbers had made the whole space far larger, and the old block couldn't be renumbered, because nobody registers
private numbers. So RFC 6996, from July 2013 by Jon Mitchell of Microsoft, kept 64512–65534, the range that 65515
belongs to, and added 4200000000–4294967294 ([RFC 6996 §1, §5](https://www.rfc-editor.org/rfc/rfc6996.html#section-5)).

</details>

**Predict.** In the card below, the NVA advertises `10.2.0.0/16` (spoke 2) to Route Server. Which way does vm1's
packet to vm2 travel: through Route Server, or straight to the NVA?

```show
title: "An NVA, Route Server, and a packet that never touches Route Server"
text: "Simulated: spoke 1 and spoke 2 peer with the hub; the NVA in the hub speaks BGP with Route Server, and Route Server programs the route into vm1's host."
simplifies: "Route Server's two instances are one box, and one NVA stands for the pair Microsoft recommends. The peerings are drawn as links."
stage:
  nodes:
    vm1: {at: [100, 260], kind: host, label: "vm1 in spoke 1"}
    nva: {at: [450, 260], kind: router, label: "NVA in the hub"}
    rs: {at: [450, 50], kind: cloud, label: "Route Server 65515"}
    vm2: {at: [800, 260], kind: host, label: "vm2 in spoke 2"}
  links: [vm1-nva, nva-vm2, nva-rs, rs-vm1]
tables:
  "vm1's effective routes":
    columns: [prefix, "next hop", source]
    rows: []
simulate:
  - caption: "The NVA, AS 65001 in this example, opens BGP sessions with Route Server's instances and advertises spoke 2's range."
    send: [{from: nva, to: rs, label: "UPDATE 10.2.0.0/16", color: "#1c7ed6"}]
  - caption: "Route Server programs the route into the VMs of the hub and of the peered spokes. vm1 now has it, with the NVA as next hop."
    send: [{from: rs, to: vm1, label: "program route", color: "#2b8a3e"}]
    tables: {"vm1's effective routes": {set: [["10.2.0.0/16", "NVA's address", "BGP via Route Server"]]}}
  - caption: "vm1 sends to vm2. The packet goes from vm1 straight to the NVA, which routes it on to spoke 2. Route Server moves no packets."
    send: [{path: [vm1, nva, vm2], label: "to vm2", color: "#e8590c"}]
```

**What happened.** The control plane went one way (NVA to Route Server to the VMs' routes) and the data plane
another (VM to NVA to VM). That split is the one in `platform-cloud-primer`: an application programming interface (API), or here a BGP speaker,
stores and programs routes; something else forwards. It is also why Route Server needs a router behind it, the
NVA, to make a hub transitive.

```quiz
question: "A team removes the NVA but keeps Route Server, expecting Route Server to forward spoke-to-spoke traffic. What happens?"
choices:
  - text: "Spoke-to-spoke traffic stops: Route Server only exchanges routes and forwards no packets"
    correct: true
    why: "Microsoft's Route Server questions page is explicit: data goes directly between VMs and the NVA. Without the NVA nothing forwards between the peerings."
  - text: "Route Server takes over forwarding, at lower throughput"
    why: "Route Server is never in the data path, whatever is or isn't peered with it."
  - text: "The peerings become transitive once Route Server is in the hub"
    why: "Peering stays nontransitive; transit comes from routing through something that forwards."
```

## Part 4 — Managed hubs: Azure Virtual WAN and Google Cloud NCC

**Azure Virtual WAN** gives you a hub you don't build yourself. A virtual hub contains a router that manages
routing between its gateways with BGP and gives transit between the VNets connected to it. Its vocabulary is
close to AWS's (Microsoft Learn, *About virtual hub routing*):

- Every **connection** (a VNet, a VPN site, an ExpressRoute circuit, a point-to-site configuration) is
  associated with one hub route table, and propagates routes to one or more.
- By default every connection associates with and propagates to the hub's **Default** route table, as an AWS
  transit gateway's default table works.
- A **None** route table is the place to propagate to when a connection should propagate nowhere.
- **Labels** group route tables. Propagating to the label `Default` reaches the Default table of every hub in
  the Virtual WAN.
- Static routes in a hub table take precedence over learned routes for the same prefix.

**Managed or built.** Microsoft keeps both designs and lists what the customer-managed hub VNet of Part 3
still buys: cost savings, overcoming subscription limits, workload isolation, and flexibility, such as more
control over how NVAs are deployed and the use of NVAs that Virtual WAN doesn't support
([Azure Architecture Center, *Hub-spoke network topology in Azure*](https://learn.microsoft.com/en-us/azure/architecture/networking/architecture/hub-spoke)).
A managed hub trades that control for a router you don't build.

**Google Cloud Network Connectivity Center** (NCC) answers a problem Google named when it introduced the service:
network teams "have to configure and manage multiple networks" while keeping access and policy consistent across
regions
([Google Cloud blog, *Introducing Network Connectivity Center*](https://cloud.google.com/blog/products/networking/announcing-network-connectivity-center)).

It has a **hub**, which is a global resource, and **spokes**
attached to it (Google Cloud, *NCC overview*). A VPC spoke is a VPC network; hybrid spokes are HA VPN tunnels,
Cloud Interconnect virtual LAN (VLAN) attachments or router appliance VMs. Segmentation works by **topology**, chosen when
the hub is created and not changeable after (Google Cloud, *Connectivity topologies*):

- **Mesh**, the default: all spokes in one group, every spoke reaches every other.
- **Star**: two spoke groups, *center* and *edge*, each its own routing domain with its own route table.
  Center spokes reach everyone; edge spokes reach only center spokes, and NCC refuses routes that would join
  two edge spokes.

So prod and dev as edge spokes and shared as a center spoke is Part 2's design, with the hub doing the table
work for you.

**Predict.** On a star-topology NCC hub, prod and dev are edge spokes and shared is a center spoke. Can a
route from prod's group reach dev at all? What would you change, and why can't you change it on this hub?

```show
title: "NCC star topology: center and edge"
text: "Simulated: one NCC hub in star topology. shared is in the center group; prod and dev are in the edge group."
simplifies: "Each spoke is one VPC network; the hub's two group route tables are drawn as one table with a column for the group."
stage:
  nodes:
    prod: {at: [100, 60], kind: host, label: "prod (edge)"}
    dev: {at: [100, 300], kind: host, label: "dev (edge)"}
    hub: {at: [450, 180], kind: cloud, label: "NCC hub (star)"}
    shared: {at: [800, 180], kind: host, label: "shared (center)"}
  links: [prod-hub, dev-hub, hub-shared]
tables:
  "routes in each group":
    columns: [group, "holds routes to"]
    rows: []
simulate:
  - caption: "The center group's table can hold routes to every spoke, center and edge."
    tables: {"routes in each group": {set: [["center", "shared, prod, dev"]]}}
  - caption: "The edge group's table can hold only routes to center spokes. NCC refuses the rest."
    tables: {"routes in each group": {set: [["edge", "shared only"]]}}
  - caption: "prod reaches shared, and shared answers."
    send: [{path: [prod, hub, shared], label: "to shared", color: "#e8590c"}, {path: [shared, hub, prod], label: "reply", color: "#c2255c", at: 0.6}]
  - caption: "prod to dev: the edge table has no route to another edge spoke, so nothing carries it."
    send: [{from: prod, to: hub, label: "to dev", color: "#e8590c", drop: "no edge-to-edge route"}]
```

**What happened.** Star topology is Part 2's two tables, built in: the edge group's table is `rt-spokes`, the
center group's is `tgw-rt`. The difference is who maintains it. On AWS you choose every association and
propagation; on NCC you choose a group per spoke and a topology per hub, and the topology is fixed for the
hub's life.

```quiz
question: "On Azure Virtual WAN, a VNet connection should reach the hub but put its routes in no hub table. What do you set?"
choices:
  - text: "Propagate it to the None route table"
    correct: true
    why: "Microsoft describes propagating to None as meaning no routes are required to be propagated from the connection."
  - text: "Associate it with no route table"
    why: "Every connection is associated with exactly one route table; association decides where its own traffic is looked up."
  - text: "Propagate it to the Default label"
    why: "That is what a connection does when no label is given, and it puts its routes in every hub's Default table."
```

## Part 5 — How this module's labs build a hub

This Part leaves the clouds for a moment and shows what stands in for them in the labs. Part 6 returns to AWS and
doesn't depend on it.

`platform-cloud-connect-transit` had you type the VRFs. In this module you write what an engineer writes for
AWS: OpenTofu with the real `hashicorp/aws` provider, whose endpoints point at a mock of the AWS API, moto,
running on the lab's `api` node. moto stores your transit gateway, its attachments, route tables, associations,
propagations and routes, and answers like AWS; it moves no packets.

Then `cloudsync`, the lab's reconciler (it keeps the lab's nodes matching what the API holds),
reads moto with ordinary `Describe…`, `Get…` and `Search…` calls and builds the hub in Linux. Its transit gateway module, `tgw.py`,
is short enough to read in the lab (`/opt/pyite/cloudsync`). It builds:

| In moto (what your code asked for) | On the hub node (what `cloudsync` builds) |
|---|---|
| a transit gateway route table | a Linux VRF with its own kernel table number, named after the route table's `Name` tag |
| an association | the attachment's link on the hub enslaved to that table's VRF |
| an attachment with no association | its link in a VRF called `tgw-none` whose only route is a blackhole default: it reaches no one |
| a propagation from a VPC attachment | a route for each of the VPC's ranges in that VRF, via the attachment's link, even when the link belongs to another VRF (Linux route leaking) |
| a static route to an attachment | a route in that VRF via that attachment's link |
| a static blackhole route | `ip route replace blackhole <prefix> table <n>` |

A static route is applied after the propagated ones and replaces a propagated route for the same prefix, which
is AWS's "the static route wins" in kernel form. Every command lands in `/var/log/cloudsync.log` on the node it
ran on, with the AWS object it came from.

**Why a VRF fits a hub route table.** The Linux kernel's documentation gives one use case for a VRF:
"the multi-tenancy problem where each tenant has their own unique routing tables and in the very least
need different default gateways." A VRF device has its own route table and affects only layer 3 and above
([Linux kernel documentation, *Virtual Routing and Forwarding (VRF)*](https://docs.kernel.org/networking/vrf.html)).
Swap "tenant" for "group of attachments" and that is a transit gateway route table: one device, several
tables, each with its own idea of where the default route goes.

```show
title: "One aws_ec2_transit_gateway_route, from tofu apply to a VRF"
text: "Simulated: you add the blackhole route from Part 2 in OpenTofu and apply it in a lab of this module."
simplifies: "One route; cloudsync's loop runs about once a second and is one step here. The hub's agent fetches its desired state over the lab's management network."
stage:
  nodes:
    ctl: {at: [80, 80], icon: "⌨", label: "ctl: tofu apply"}
    api: {at: [400, 80], kind: cloud, label: "api: moto"}
    sync: {at: [720, 80], kind: router, label: "api: cloudsync"}
    hub: {at: [720, 280], kind: router, label: "hub: agent and VRFs"}
  links: [ctl-api, api-sync, sync-hub]
tables:
  "the route, at each step":
    columns: [where, form]
    rows: []
simulate:
  - caption: "The provider sends the call AWS would get: create a transit gateway route, 10.0.0.0/8, blackhole, in rt-spokes."
    send: [{from: ctl, to: api, label: "CreateTransitGatewayRoute", color: "#1c7ed6"}]
    tables: {"the route, at each step": {set: [["your code", "aws_ec2_transit_gateway_route, blackhole = true"], ["moto", "a blackhole route in rt-spokes, stored"]]}}
  - caption: "cloudsync asks moto for the route tables and their routes like any AWS client, and works out what the hub must hold."
    send: [{from: sync, to: api, label: "Describe / Get / Search", color: "#1c7ed6"}, {from: api, to: sync, label: "routes", color: "#1c7ed6", at: 0.6}]
    tables: {"the route, at each step": {set: [["cloudsync", "rt-spokes needs blackhole 10.0.0.0/8"]]}}
  - caption: "The hub's agent applies the one item that changed and logs it. Now prod's packets to dev are dropped in the rt-spokes VRF."
    send: [{from: sync, to: hub, label: "desired state", color: "#2b8a3e"}]
    tables: {"the route, at each step": {set: [["the hub", "ip route replace blackhole 10.0.0.0/8 table <rt-spokes>"]]}}
```

**The Azure side is built by hand.** moto mocks AWS only, so the module's Azure lab, the hub VNet with an NVA,
is built in FRR and Linux, as in `cloud-foundations`, and says so: UDRs are routes on the spokes' routers, the
NVA is an FRR router, and a Route Server stand-in is an FRR BGP speaker in AS 65515. No mock answers Azure's
API there, and the workbook says that is where the model stops.

**Predict.** You `tofu apply` an attachment with `transit_gateway_default_route_table_association = false`
and no `aws_ec2_transit_gateway_route_table_association`. What does `cloudsync` do with its link on the hub,
and can the spoke reach anyone?

The answer is in the table above: the link goes into `tgw-none`, whose only route is a blackhole, so the spoke
reaches no one until you associate it. On AWS, too, an attachment's packets are looked up in its associated
table; with none, there is nothing to look them up in.

```quiz
question: "Your tofu apply succeeds and moto lists the new propagation, but the route isn't in the hub's VRF. Which piece do you check next?"
choices:
  - text: "cloudsync and the hub's agent: /var/log/cloudsync.log on the hub shows whether the command ran"
    correct: true
    why: "moto only stores the propagation; cloudsync turns it into a route and the agent applies it, logging every command."
  - text: "moto's forwarding table"
    why: "moto moves no packets and has no forwarding table; it only answers the API."
  - text: "OpenTofu's state, because the apply must have failed"
    why: "The apply succeeded and moto has the object; the gap is between the API and the data plane."
```

## Part 6 — One attachment subnet per Availability Zone, and appliance mode

An AWS Region is made of several **Availability Zones** (AZs): "multiple, isolated locations within each
Region", in AWS's words. Each subnet lives in one zone, and AWS recommends spreading instances over several
zones so that the failure of one location doesn't take the application down (Amazon EC2 User Guide, *Regions
and Zones*). That habit meets the hub at the attachment.

When you attach a VPC to a transit gateway, you specify **one subnet from each Availability Zone** for the
transit gateway to use. Those subnets are the entry and exit points for the hub's traffic: the transit
gateway has a network interface in each one. AWS states the consequence plainly: resources in an
Availability Zone where there is no transit gateway attachment cannot reach the transit gateway, whatever
their own route table says (AWS, *Amazon VPC attachments in AWS Transit Gateway*).

<details class="deeper"><summary>Going deeper: how AWS recommends laying out attachment subnets</summary>

Inside a zone that has an attachment, traffic is forwarded to the hub only when the attachment's subnet in
that zone has routes to the traffic's destination in the VPC (same page). AWS's design best practices (AWS,
*Transit Gateway design best practices*):

- **A separate, small subnet for each attachment**, for example a `/28`, so the workload subnets keep their
  addresses.
- **One network access control list (ACL) for all of them, left open** in both directions; filter in the
  workload subnets instead.
- **The same VPC route table for all attachment subnets**, unless the design needs more, such as a middle-box
  VPC that sends traffic through several network address translation (NAT) gateways.

</details>

**Predict.** prod's VMs run in AZ a, b and c, but its attachment names subnets in AZ a and AZ b only. Every
subnet has `10.0.0.0/8` to the transit gateway. Which VMs reach shared?

```show
title: "Attachment subnets: one per Availability Zone"
text: "Simulated: prod's VPC attachment has a subnet in AZ a and in AZ b, none in AZ c. Every VM's subnet routes 10.0.0.0/8 to the transit gateway."
simplifies: "Each zone's VMs are one node and each attachment subnet one box; the transit gateway's network interface in each subnet is the box's link to the hub."
stage:
  nodes:
    vma: {at: [100, 60], kind: host, label: "VM in AZ a"}
    vmb: {at: [100, 200], kind: host, label: "VM in AZ b"}
    vmc: {at: [100, 340], kind: host, label: "VM in AZ c"}
    sna: {at: [450, 60], kind: switch, label: "tgw subnet, AZ a"}
    snb: {at: [450, 200], kind: switch, label: "tgw subnet, AZ b"}
    hub: {at: [800, 200], kind: router, label: "transit gateway"}
  links: [vma-sna, vmb-snb, sna-hub, snb-hub, {vmc-hub: "10/8 → tgw"}]
tables:
  "prod's attachment":
    columns: [zone, "attachment subnet"]
    rows:
      - ["AZ a", "yes, a /28"]
      - ["AZ b", "yes, a /28"]
      - ["AZ c", "none"]
simulate:
  - caption: "The attachment names one subnet in AZ a and one in AZ b. The transit gateway enters and leaves prod's VPC only there."
    ports: {sna:hub: {text: attachment, tone: ok}, snb:hub: {text: attachment, tone: ok}}
  - caption: "A VM in AZ a sends to shared. Its packet reaches the hub through the attachment subnet in its own zone."
    send: [{path: [vma, sna, hub], label: "to 10.3.1.10", color: "#e8590c"}]
  - caption: "A VM in AZ b does the same through AZ b's attachment subnet."
    send: [{path: [vmb, snb, hub], label: "to 10.3.1.10", color: "#e8590c"}]
  - caption: "A VM in AZ c has the same route to the hub, but AZ c has no attachment subnet, so its packet never reaches the transit gateway."
    send: [{from: vmc, to: hub, label: "to 10.3.1.10", color: "#e8590c", drop: "no attachment in AZ c"}]
  - caption: "The fix is in the attachment, not the route: add a subnet in AZ c to it. Then every zone that has VMs has its own way into the hub."
    tables: {"prod's attachment": {set: [["AZ c", "yes, a /28 (added)"]]}}
```

**What happened.** The attachment is one door per zone, and a zone without a door is cut off whatever its
route table says. When a spoke "works from some VMs only", compare the failing VMs' zones with the
attachment's.

**Appliance mode, the full story.** Part 2 named it. A stateful firewall keeps a table of the connections it
has seen and drops a reply that belongs to no connection it knows. In an inspection VPC with one firewall per
zone, both directions of a flow must therefore reach the *same* zone's firewall. Appliance mode, set on the
inspection VPC's attachment, makes the transit gateway use the same Availability Zone of that attachment for
the lifetime of a flow between a source and a destination (AWS, *Amazon VPC attachments*, "Appliance mode").
It exists only on VPC attachments, though the flows through it can come from any attachment type.

**The problem it solves, in AWS's own example.** Without appliance mode, a transit gateway tries to keep
traffic in the Availability Zone it started in. A request from a VM in zone 1 goes to zone 1's appliance;
the response, starting in zone 2, goes to zone 2's appliance, which "is not aware of the original request"
and drops it ([AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html),
"Example: Appliance in a shared services VPC"). Turning appliance mode on later is a change with a side
effect: AWS's attachment page says flows can be rebalanced across Availability Zones when you enable it on
an attachment that was created without it ([AWS, *Amazon VPC attachments*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html),
"Appliance mode").

<details class="deeper"><summary>Going deeper: how appliance mode picks the zone</summary>

AWS describes four cases:

| Flow | Zone the hub picks in the appliance VPC |
|---|---|
| source and destination in the same zone, AZ a | AZ a |
| source in AZ a, destination in AZ b | AZ a or AZ b, by a flow hash; then kept for the whole flow |
| source in AZ a, destination with no zone (the Internet) | AZ a |
| appliance only in AZ c and AZ d | AZ c or AZ d, by a flow hash; then kept |

The zone-aware choices need route propagation turned on in the table that the appliance attachment is
associated with; without it the hub can't tell the zones and falls back to the flow hash for every flow,
even one inside AZ a.

</details>

```show
title: "Appliance mode: both directions through one zone's firewall"
text: "Simulated: an inspection VPC with a stateful firewall in AZ a and AZ b; its attachment has appliance mode on. prod's VM is in AZ a, shared's in AZ b."
simplifies: "The spokes' route tables, which send everything to the inspection VPC, are not shown; each firewall stands for its zone of the inspection VPC."
stage:
  nodes:
    prod: {at: [80, 60], kind: host, label: "prod VM, AZ a"}
    shared: {at: [80, 320], kind: host, label: "shared VM, AZ b"}
    hub: {at: [450, 190], kind: router, label: "transit gateway"}
    fwa: {at: [820, 60], kind: router, label: "firewall, AZ a"}
    fwb: {at: [820, 320], kind: router, label: "firewall, AZ b"}
  links: [prod-hub, shared-hub, hub-fwa, hub-fwb]
tables:
  "flow prod ↔ shared":
    columns: [direction, "firewall that sees it"]
    rows: []
simulate:
  - caption: "prod opens a connection to shared, from AZ a to AZ b. The zones differ, so a flow hash picks one zone of the inspection VPC: here AZ a."
    send: [{path: [prod, hub, fwa], label: "SYN", color: "#e8590c"}, {path: [fwa, hub, shared], label: "SYN", color: "#e8590c", at: 1.6}]
    tables: {"flow prod ↔ shared": {set: [["prod → shared", "AZ a"]]}}
  - caption: "shared's reply comes back. Appliance mode keeps the flow on the zone chosen for it, so the reply reaches the same firewall, which knows the connection and lets it through."
    send: [{path: [shared, hub, fwa], label: "SYN-ACK", color: "#c2255c"}, {path: [fwa, hub, prod], label: "SYN-ACK", color: "#c2255c", at: 1.6}]
    tables: {"flow prod ↔ shared": {set: [["shared → prod", "AZ a, the same"]]}}
    ports: {fwa:hub: {text: "knows the flow", tone: ok}}
  - caption: "prod sends to the Internet, a destination with no zone. The hub picks the firewall in prod's own zone, AZ a. AZ b's firewall saw none of these packets."
    send: [{path: [prod, hub, fwa], label: "to the Internet", color: "#e8590c"}]
    ports: {fwb:hub: {text: "saw nothing", tone: muted}}
```

**What happened.** One flow, two directions, one firewall. The hub chose the zone once and kept it, which is
all a stateful appliance needs. The setting lives on the appliance's attachment, not on the spokes'.

```quiz
question: "prod's VMs in AZ c can't reach the hub, while those in AZ a and b can. All subnets route 10.0.0.0/8 to the transit gateway. What do you check first?"
choices:
  - text: "Whether prod's VPC attachment has a subnet in AZ c"
    correct: true
    why: "Resources in an Availability Zone with no attachment subnet can't reach the transit gateway, whatever their route table says."
  - text: "The hub route table associated with prod's attachment"
    why: "That table serves every zone's packets alike; AZ a and b work, so the hub's routes are fine."
  - text: "Whether appliance mode is on for prod's attachment"
    why: "Appliance mode keeps a flow in one zone of an appliance VPC; it doesn't give a zone a way into the hub."
```

```quiz
question: "Why turn on appliance mode for the inspection VPC's attachment, and not for the spokes'?"
choices:
  - text: "So both directions of each flow reach the same zone's stateful firewall, which is in the inspection VPC"
    correct: true
    why: "Appliance mode keeps a flow on one Availability Zone of the attachment it is set on, which must be the attachment the firewalls sit behind."
  - text: "So one flow is spread over both firewalls for more throughput"
    why: "It does the opposite: it keeps each flow on one zone for the flow's lifetime."
  - text: "So the transit gateway itself filters the traffic"
    why: "The transit gateway only routes; the firewalls in the VPC do the inspection."
```

## Part 7 — One hub, many accounts: sharing with AWS RAM

Picture a company where each team has its own AWS account, and the network team one more. The hub lives in
the **network account**, and the teams' VPCs live in theirs. A transit gateway works across accounts:
the owner shares it with **AWS Resource Access Manager (RAM)**, either with named accounts or across its
organization in AWS Organizations (for that, RAM sharing with the organization must be enabled). After the
share, the other account can attach its own VPCs to the hub (AWS, *Transit gateways*; *Shared transit
gateways*).

The split of rights is what makes this a design and not just a convenience. The owner keeps the routing:

| The network account (owner) | An account the hub is shared with |
|---|---|
| creates, updates and deletes the resource share | accepts or rejects the share invitation, or leaves the share |
| runs every transit gateway, attachment and route table API | describes the transit gateway |
| creates, changes and deletes route tables, associations and propagations | can't touch route tables, associations or propagations |
| accepts or rejects attachment requests, unless auto accept is on | creates and describes attachments for its own VPCs |
| owns Site-to-Site VPN attachments: they must be created in the owner's account | |
| may delete any attachment | may delete its own attachment |

**Auto accept shared attachments** is an option on the transit gateway. When it is on, an attachment from
another account is accepted automatically; when it is off, the attachment waits in the state
*pending acceptance* until the owner accepts or rejects it (AWS, *Create a transit gateway*; *Accept a shared
attachment*; *VPC attachment lifecycle*). Leaving it off gives the network team a checkpoint for every new
spoke.

<details class="deeper"><summary>Going deeper: zone IDs and flow logs on a shared hub</summary>

Zone *names* such as `us-east-1a` map differently in each account, so use the zone ID (`use1-az1`) when the
hub and the attachment are in different accounts. The hub's flow logs (Part 9) are created by its owner, or
by an account the owner gives permission.

</details>

**Predict.** The app team attaches its VPC to the shared hub and wants it associated with `rt-spokes`. Who can
make that association, and what state is the attachment in before anyone does anything, with auto accept off?

```show
title: "A shared transit gateway: the app team attaches, the network team routes"
text: "Simulated: the network account owns the transit gateway and shares it with the app account through AWS RAM. Auto accept shared attachments is off."
simplifies: "Each account is one box and RAM one more; the API calls are drawn as messages between them, and IAM permissions are left out."
stage:
  nodes:
    net: {at: [100, 60], kind: server, label: "network account"}
    ram: {at: [450, 60], kind: cloud, label: "AWS RAM share"}
    app: {at: [800, 60], kind: server, label: "app account"}
    hub: {at: [450, 300], kind: router, label: "transit gateway"}
    vpc: {at: [800, 300], kind: host, label: "app VPC"}
  links: [net-ram, ram-app, {net-hub: API}, {app-hub: API}, hub-vpc]
tables:
  "app VPC's attachment":
    columns: [field, value]
    rows:
      - [state, "(none yet)"]
      - ["associated with", "(none)"]
simulate:
  - caption: "The network account puts the transit gateway in a resource share for the app account. RAM sends the app account an invitation."
    send: [{from: net, to: ram, label: "share the tgw", color: "#1c7ed6"}, {from: ram, to: app, label: "invitation", color: "#1c7ed6", at: 0.8}]
  - caption: "The app account accepts. It can now describe the transit gateway, though it owns nothing in it."
    send: [{from: app, to: ram, label: "accept", color: "#2b8a3e"}]
  - caption: "The app account creates a VPC attachment for its own VPC. Auto accept is off, so the attachment waits for the owner."
    send: [{from: app, to: hub, label: "CreateTransitGatewayVpcAttachment", color: "#1c7ed6"}]
    tables: {"app VPC's attachment": {set: [[state, "pending acceptance"]]}}
    ports: {hub:vpc: {text: pending, tone: warn}}
  - caption: "The network account reviews the request and accepts it. The attachment provisions and becomes available."
    send: [{from: net, to: hub, label: "accept attachment", color: "#2b8a3e"}]
    tables: {"app VPC's attachment": {set: [[state, available]]}}
    ports: {hub:vpc: {text: available, tone: ok}}
  - caption: "The app account tries to associate its attachment with a route table. On a shared hub, associations belong to the owner, so the call is refused."
    send: [{from: app, to: hub, label: "associate", color: "#c92a2a", drop: "not the owner"}]
  - caption: "The network account associates the attachment with rt-spokes and propagates it where the design says. Routing stays in one team's hands."
    send: [{from: net, to: hub, label: "associate rt-spokes", color: "#1c7ed6"}]
    tables: {"app VPC's attachment": {set: [["associated with", "rt-spokes"]]}}
```

**What happened.** The app team did everything that concerns its own VPC; the network team did everything
that decides who reaches whom. That split is why the hub sits in its own account: a spoke team can join the
network, but can't move itself into another segment.

```quiz
question: "On a transit gateway shared through RAM, the app team wants its attachment moved from rt-spokes to tgw-rt. Who can do it?"
choices:
  - text: "Only the network account that owns the transit gateway"
    correct: true
    why: "An account the hub is shared with can't create, modify or delete its route tables, associations or propagations."
  - text: "The app team, because it owns the attachment"
    why: "It may create and delete its attachment, but the association is part of the hub's routing, which stays with the owner."
  - text: "Either account, once the attachment is available"
    why: "Acceptance changes the attachment's state, not who may change the hub's route tables."
```

## Part 8 — Azure Virtual WAN: routing intent instead of route tables

Part 4's Virtual WAN hub routes with association and propagation. For "send everything through the firewall
in the hub", Microsoft offers a shorter way: **routing intent**
with **routing policies**. You declare where traffic must go, and Virtual WAN manages the route table
associations and propagations of every connection for you (Microsoft Learn, *How to configure Virtual WAN Hub
routing policies*). The next hop is a security solution deployed in the hub: Azure Firewall, a
network virtual appliance (NVA) or a security software-as-a-service (SaaS) solution.

There are two policies, and a hub has at most one of each, each with a single next hop:

- **Internet traffic routing policy.** Every branch (site-to-site VPN, point-to-site VPN, ExpressRoute) and
  virtual network connection sends Internet-bound traffic to the next hop. Virtual WAN does it by
  advertising a default route, `0.0.0.0/0`, to all spokes, gateways and NVAs.
- **Private traffic routing policy.** All branch and virtual network traffic in and out of the hub, including
  traffic between hubs, goes through the next hop: branch to branch, branch to VNet, VNet to branch.

<details class="deeper"><summary>Going deeper: the routes routing intent writes</summary>

When you turn it on, Virtual WAN writes static routes into the hub's `defaultRouteTable`: one for the three
RFC 1918 private ranges and one for `0.0.0.0/0`, both to the firewall (the card below shows them). Private
ranges outside RFC 1918 must be listed as **private traffic prefixes**, in every hub that uses routing intent.

</details>

The price of simplicity is stated in the limits: routing intent can only be configured on a hub with no
custom route tables and no static routes in the `defaultRouteTable` that point to a virtual network
connection. Its changes to the `defaultRouteTable` are irreversible: if you remove routing intent, you
restore the earlier configuration by hand, so Microsoft recommends saving a snapshot first.

**Predict.** With both policies on, VNet 1 sends to VNet 2 in the same hub. Does the packet go hub router to
VNet 2 directly, as Part 4's Default table would send it, or somewhere else first?

```show
title: "Routing intent: one firewall in the hub sees private and Internet traffic"
text: "Simulated: a Virtual WAN hub with Azure Firewall in it; a private and an Internet routing policy both name the firewall as next hop."
simplifies: "The hub router and the firewall are one box each; the VPN gateway is folded into the branch, and the route table's other entries are not shown."
stage:
  nodes:
    vnet1: {at: [80, 60], kind: host, label: "VNet 1"}
    vnet2: {at: [80, 320], kind: host, label: "VNet 2"}
    hub: {at: [450, 190], kind: router, label: "hub router"}
    fw: {at: [820, 60], kind: server, label: "Azure Firewall (hub)"}
    branch: {at: [820, 320], kind: router, label: "branch (VPN)"}
    inet: {at: [450, 30], kind: cloud, label: "Internet"}
  links: [vnet1-hub, vnet2-hub, hub-fw, hub-branch, fw-inet]
tables:
  "defaultRouteTable, static routes":
    columns: [name, prefixes, "next hop"]
    rows: []
simulate:
  - caption: "You configure both routing policies with the firewall as next hop. Virtual WAN writes two static routes into the defaultRouteTable."
    tables: {"defaultRouteTable, static routes": {set: [["_policy_PrivateTraffic", "10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16", "Azure Firewall"], ["_policy_PublicTraffic", "0.0.0.0/0", "Azure Firewall"]]}}
  - caption: "VNet 1 sends to VNet 2. The private policy sends it to the firewall first, which inspects it and sends it on."
    send: [{path: [vnet1, hub, fw], label: "to VNet 2", color: "#e8590c"}, {path: [fw, hub, vnet2], label: "to VNet 2", color: "#e8590c", at: 1.6}]
  - caption: "The branch sends to VNet 1: also private traffic, so also through the firewall."
    send: [{path: [branch, hub, fw], label: "to VNet 1", color: "#e8590c"}, {path: [fw, hub, vnet1], label: "to VNet 1", color: "#e8590c", at: 1.6}]
  - caption: "VNet 1 sends to the Internet. The Internet policy's default route takes it to the firewall, which inspects it and sends it straight out."
    send: [{path: [vnet1, hub, fw, inet], label: "to the Internet", color: "#c2255c"}]
  - caption: "No custom route table was needed, and none is allowed: routing intent manages every connection's association and propagation itself."
```

**What happened.** Two declarations replaced a set of route tables, and every flow, private or Internet, met
the firewall. That fits most "secured hub" designs; a design that needs its own segments with custom route
tables can't use routing intent and stays with Part 4's tables.

```quiz
question: "A Virtual WAN hub separates prod and dev with two custom route tables. The team now wants routing intent with Azure Firewall. What has to happen first?"
choices:
  - text: "The custom route tables must go: routing intent can only be configured on a hub without them"
    correct: true
    why: "Routing intent manages associations and propagations for every connection, so Microsoft lists custom route tables as a blocker."
  - text: "Nothing: routing intent adds the firewall as a next hop in each custom table"
    why: "Routing intent works with the Default and None tables only; Virtual WANs with custom route tables can't use it."
  - text: "Add a static route to each VNet connection in the defaultRouteTable"
    why: "Static routes in the defaultRouteTable with a virtual network connection as next hop are a second blocker, not a step."
```

## Part 9 — Seeing the hub: flow logs and Route Analyzer

A hub has no console cable. When a spoke can't reach another, AWS gives two tools that answer two different
questions.

**Transit Gateway Flow Logs** record the IP traffic going to and from a transit gateway, as *flow log
records*, one per flow, published to Amazon CloudWatch Logs, Amazon S3 or Amazon Data Firehose. They are
collected outside the path of the traffic, so they don't slow it down, and they are not real time (AWS, *AWS
Transit Gateway Flow Logs*). Some of the fields:

| Field | What it says |
|---|---|
| `tgw-attachment-id`, `tgw-pair-attachment-id` | the attachment the record is for, and the one at the other side of the flow |
| `tgw-src-vpc-id`, `tgw-dst-vpc-id`, `tgw-src-az-id`, `tgw-dst-az-id` | where the flow came from and went, down to the zone |
| `srcaddr`, `dstaddr`, `srcport`, `dstport`, `protocol` | the flow itself |
| `packets`, `bytes`, `start`, `end` | how much, and when |
| `flow-direction` | `ingress` or `egress`, seen from the transit gateway |
| `packets-lost-no-route`, `packets-lost-blackhole`, `packets-lost-mtu-exceeded`, `packets-lost-ttl-expired` | packets the hub dropped, and why |

<details class="deeper"><summary>Going deeper: delays and limits of flow logs</summary>

A new flow log takes several minutes to start collecting, and a record's `start` and `end` can be up to 60
seconds after the packets. Only the transit gateway's owner can create one, unless the owner gives
permission. Multicast traffic isn't recorded.

</details>

**Route Analyzer**, in AWS Network Manager, reads configuration instead (AWS, *Route Analyzer*). You give a
source (a transit gateway, the attachment the traffic comes from, an IP address) and a destination; it
analyzes the routes in the route table associated with that attachment along the path, and can do the
return path too. It sends no traffic, so you can check a design before anything flows. Its limits say what
it is:

| Route Analyzer reads | It doesn't read |
|---|---|
| transit gateway route tables, along the path and back | VPC route tables, or your customer gateways |
| the transit gateways registered in your global network | security groups and network ACLs |
| peering between Regions | peering within one Region: not supported |

**In the labs**, where the hub is a Linux node with one VRF per route table (Part 5), the same question is one
line on `hub`: `ip route get 10.2.1.10 vrf rt-spokes` prints the
route a packet to `10.2.1.10` would take in that table, "exactly as the kernel sees it", and sends no packet
(`ip-route` manual). A capture on a link plays the flow log: it shows what really crossed.

```show
title: "Two questions about one blocked path"
text: "Simulated: prod is associated with rt-spokes, which has the 10.0.0.0/8 blackhole from Part 2. First ask the configuration, then watch a real packet."
simplifies: "The tools are drawn as boxes beside the hub; a flow log record has many more fields than the table lists, and appears minutes later."
stage:
  nodes:
    ra: {at: [80, 40], kind: server, label: "Route Analyzer"}
    prod: {at: [80, 260], kind: host, label: "prod1 10.1.1.10"}
    hub: {at: [450, 260], kind: router, label: "hub: rt-spokes"}
    dev: {at: [820, 360], kind: host, label: "dev1 10.2.1.10"}
    shared: {at: [820, 160], kind: host, label: "shared1 10.3.1.10"}
    logs: {at: [450, 40], kind: server, label: "flow log destination"}
  links: [ra-hub, prod-hub, hub-dev, hub-shared, hub-logs]
tables:
  "what each tool said":
    columns: [tool, about, answer]
    rows: []
simulate:
  - caption: "You ask Route Analyzer: from prod's attachment and 10.1.1.10, to 10.2.1.10. It reads rt-spokes, the table prod's attachment is associated with. No packet moves."
    send: [{from: ra, to: hub, label: "analyze the path", color: "#1c7ed6"}]
    tables: {"what each tool said": {set: [["Route Analyzer", "rt-spokes, to 10.2.1.10", "the 10.0.0.0/8 blackhole"]]}}
  - caption: "In the labs you ask the same of hub's kernel: ip route get 10.2.1.10 vrf rt-spokes. It prints the route a packet would take, and sends nothing either."
    tables: {"what each tool said": {set: [["ip route get (labs)", "VRF rt-spokes", "the blackhole route"]]}}
  - caption: "Now a real packet: prod1 sends to dev1, and the hub drops it at the blackhole."
    send: [{from: prod, to: hub, label: "to 10.2.1.10", color: "#e8590c", drop: "blackhole 10.0.0.0/8"}]
  - caption: "Minutes later the flow log has a record for prod's attachment, with the dropped packets counted in packets-lost-blackhole."
    send: [{from: hub, to: logs, label: "flow log record", color: "#2b8a3e"}]
    tables: {"what each tool said": {set: [["flow log", "the real packets", "counted in packets-lost-blackhole"]]}}
  - caption: "Neither tool looks inside the VPCs: Route Analyzer skips VPC route tables, security groups and network ACLs, and VPC Flow Logs, not these, record a VPC's own interfaces."
```

**What happened.** The configuration question and the traffic question gave the same answer from two
sides: the table says "blackhole", and the record says "dropped by a blackhole". When the hub's tables say a
path works and the traffic still fails, look where neither tool looks: VPC route tables, security groups and
network ACLs.

```quiz
question: "Route Analyzer reports a working path from prod's attachment to shared, both ways, but prod's VM still can't reach shared. Where do you look next?"
choices:
  - text: "Outside the transit gateway's tables: the VPC route tables, security groups and network ACLs on both sides"
    correct: true
    why: "Route Analyzer reads transit gateway route tables only; it doesn't analyze VPC route tables, security groups or network ACLs."
  - text: "Nowhere else: Route Analyzer sent test traffic and it arrived"
    why: "Route Analyzer sends no traffic; it analyzes the routes in the transit gateway route tables."
  - text: "Run Route Analyzer again; its answer lags behind like a flow log"
    why: "It is the flow log that is delayed by minutes; Route Analyzer reads the tables as they are."
```

```quiz
question: "A transit gateway flow log for prod's attachment shows packets counted in packets-lost-no-route for destination 10.6.1.10. What does that tell you?"
choices:
  - text: "The table associated with prod's attachment has no route that contains 10.6.1.10"
    correct: true
    why: "The field counts packets the hub lost because no route was specified for them; a blackhole would be counted in packets-lost-blackhole."
  - text: "A security group in the destination VPC dropped them"
    why: "A transit gateway flow log records what the hub did; a security group's drops would show in VPC Flow Logs."
  - text: "The packets were too large for the hub"
    why: "That is counted in packets-lost-mtu-exceeded, a different field."
```

## Part 10 — What a hub costs: the structure of the bill

This Part is about *what* is charged, not how much: the rates are on the pricing pages and are not repeated
here. The structure is what you design with.

| AWS Transit Gateway meter | How it counts |
|---|---|
| attachment-hours | each attachment, per hour it is attached; a partial hour is billed as a full one |
| who pays the hours | a VPC attachment: the VPC's owner, even on a shared hub; VPN and Connect attachments: the transit gateway's owner; a Direct Connect attachment: the Direct Connect gateway's owner |
| data processing | per gigabyte (GB) sent into the transit gateway from a VPC, a VPN or Direct Connect |
| peering | each transit gateway's owner pays the hours of its side; no data processing for data sent from a peering attachment into a transit gateway |
| data transfer | standard AWS data transfer charges, such as between Regions, come in addition |
| next to the hub | Site-to-Site VPN connection charges; flow logs' ingestion and storage, as CloudWatch vended logs |

Sources: AWS, *AWS Transit Gateway pricing*; *AWS Transit Gateway Flow Logs*, "pricing". A *Connect* attachment
joins a transit gateway to third-party virtual appliances running in a VPC
([AWS, *Connect attachments and Connect peers*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-connect.html)).

<details class="deeper"><summary>Going deeper: how Azure Virtual WAN meters a hub</summary>

Azure Virtual WAN meters a Standard hub differently: an hourly charge per hub deployment, a per-GB charge for
traffic through the hub router, hourly **scale units** (capacity) and **connection units** (one per branch
connection) for the VPN, point-to-site and ExpressRoute gateways, and hourly **routing infrastructure units**,
which grow with the number of VMs in the connected VNets. An Azure Firewall in the hub is priced on its own,
per deployment hour and per GB (Microsoft Azure, *Virtual WAN pricing*).

</details>

The levers are the same on both clouds: how many attachments or connections exist and for how long, and how
many bytes enter the hub. A design that sends spoke-to-spoke traffic through an inspection VPC, for example,
sends each packet into the transit gateway twice: once from the spoke, once from the inspection VPC.

**Predict.** prod sends data through two peered hubs to a VPC in another Region. How many times do its bytes
count as data processing?

```show
title: "Which meters turn when prod sends data"
text: "Simulated: prod and shared attached to one transit gateway, and a second transit gateway in another Region, peered. Watch which meters each step adds."
simplifies: "No amounts: only which meter counts. VPN, Direct Connect and the flow logs' charges are left out."
stage:
  nodes:
    prod: {at: [80, 60], kind: host, label: "prod VPC"}
    shared: {at: [80, 320], kind: host, label: "shared VPC"}
    hub: {at: [450, 190], kind: router, label: "tgw, Region 1"}
    hub2: {at: [820, 190], kind: router, label: "tgw, Region 2"}
    west: {at: [820, 360], kind: host, label: "west VPC"}
  links: [prod-hub, shared-hub, {hub-hub2: peering}, hub2-west]
tables:
  "meters running":
    columns: [meter, "counted for"]
    rows: []
simulate:
  - caption: "Three VPC attachments exist, so three sets of attachment-hours run, whether or not a byte moves. Each VPC's owner pays its own."
    tables: {"meters running": {set: [["attachment-hours", "prod, shared, west: per hour each"]]}}
  - caption: "The peering attachment has two sides, and each transit gateway's owner pays the hours of its own side."
    tables: {"meters running": {set: [["peering attachment-hours", "each side, per hour"]]}}
  - caption: "prod sends data to shared. The bytes sent into the hub from prod's VPC count as data processing, once."
    send: [{path: [prod, hub, shared], label: "data", color: "#e8590c"}]
    tables: {"meters running": {set: [["data processing, per GB", "sent into a hub from a VPC"]]}}
  - caption: "prod sends to west. Region 1's hub counts the bytes from prod's VPC; crossing to Region 2 adds standard inter-Region data transfer."
    send: [{path: [prod, hub, hub2, west], label: "data", color: "#c2255c"}]
    tables: {"meters running": {set: [["inter-Region data transfer", "bytes crossing the peering"]]}}
  - caption: "Region 2's hub received the bytes from a peering attachment, so it adds no data processing of its own. One packet, one processing charge, one transfer charge."
```

**What happened.** Hours count while an attachment exists, bytes when they enter a hub from a VPC. The answer
to the Predict: once; the second Region adds transfer, not processing.

```quiz
question: "The network account owns a transit gateway shared with the app account through RAM. Who is billed the hourly charge for the app VPC's attachment?"
choices:
  - text: "The app account, which owns the VPC"
    correct: true
    why: "AWS bills the VPC's owner for each hour its VPC is attached, even when the transit gateway belongs to another account."
  - text: "The network account, because it owns the transit gateway"
    why: "The transit gateway's owner pays VPN and Connect attachment hours, not other accounts' VPC attachments."
  - text: "Nobody, until data flows"
    why: "Attachment-hours run while the VPC is attached, traffic or not."
```

## The three clouds side by side

| What it does | AWS | Azure (hub VNet) | Azure Virtual WAN | Google Cloud |
|---|---|---|---|---|
| the hub | transit gateway, regional | a VNet you build, with an NVA | virtual hub with a hub router | NCC hub, global |
| a spoke's link | attachment | VNet peering | connection | spoke |
| where a spoke's traffic is looked up | the one associated route table | the subnet's route table (UDRs) | the one associated hub route table | its spoke group's route table |
| how a spoke's ranges get in | propagation to one or more tables | UDRs you write, or BGP through Route Server | propagation to tables or labels | NCC, by group and topology |
| keep two spokes apart | separate tables, blackhole routes | no UDR between them, NVA policy | separate tables, None table | star topology, edge group |
| same prefix, static and learned | static wins | UDR beats BGP beats system route | static wins | the next lesson |
| hub to hub | transit gateway peering, static routes only | global VNet peering between hub VNets | hubs in one Virtual WAN learn each other's dynamic routes | one global hub |

Read the rows as "solves the same problem". An NCC hub is global and an AWS transit gateway is regional, so a
two-region design is one hub on Google Cloud and two peered hubs on AWS.

**Predict.** The rule is "prod and dev reach shared, never each other". On each of the four hubs, what stops
prod's packet to dev: a missing route, a policy, or a refused route?

```show
title: "One rule, four hubs: prod reaches shared, never dev"
text: "Simulated: the same three spokes on each kind of hub in turn. Each step shows what stops prod's packet to dev on that hub."
simplifies: "One drawing stands for all four hubs; each cloud's own boxes (route tables, NVA, groups) are folded into the hub node."
stage:
  nodes:
    prod: {at: [80, 60], kind: host, label: "prod"}
    dev: {at: [80, 320], kind: host, label: "dev"}
    hub: {at: [450, 190], kind: router, label: "the hub"}
    shared: {at: [820, 190], kind: host, label: "shared"}
  links: [prod-hub, dev-hub, hub-shared]
tables:
  "what keeps prod from dev":
    columns: [hub, mechanism]
    rows: []
simulate:
  - caption: "AWS transit gateway: prod's packet is looked up in rt-spokes, where dev never propagated. No route, so no path."
    send: [{from: prod, to: hub, label: "to dev", color: "#e8590c", drop: "no route in rt-spokes"}]
    tables: {"what keeps prod from dev": {set: [["AWS", "a missing route in prod's table"]]}}
  - caption: "Azure hub VNet: peering alone never carries prod to dev. Where a UDR sends traffic to the NVA, the NVA's own policy decides, and drops it."
    send: [{from: prod, to: hub, label: "to dev", color: "#e8590c", drop: "NVA policy"}]
    tables: {"what keeps prod from dev": {set: [["Azure hub VNet", "no transit, or the NVA's policy"]]}}
  - caption: "Azure Virtual WAN: prod's connection is associated with a table dev doesn't propagate into."
    send: [{from: prod, to: hub, label: "to dev", color: "#e8590c", drop: "not in prod's table"}]
    tables: {"what keeps prod from dev": {set: [["Virtual WAN", "a missing route in prod's table"]]}}
  - caption: "Google Cloud NCC, star topology: prod and dev are edge spokes, and NCC refuses routes between edge spokes."
    send: [{from: prod, to: hub, label: "to dev", color: "#e8590c", drop: "no edge-to-edge route"}]
    tables: {"what keeps prod from dev": {set: [["NCC", "a route the topology refuses"]]}}
  - caption: "On all four, prod reaches shared and shared answers. Three hubs keep spokes apart by what is missing from a table; only the NVA does it by a rule that sees each packet."
    send: [{path: [prod, hub, shared], label: "to shared", color: "#2b8a3e"}, {path: [shared, hub, prod], label: "reply", color: "#c2255c", at: 1.4}]
```

**What happened.** One rule, four forms. Three keep spokes apart by what a table lacks or refuses; only the
NVA checks each packet against a policy.

## Where the model differs

| In a real cloud | In this module's labs |
|---|---|
| the provider's hub runs on its own hosts, unpublished | a Linux node with one VRF per route table |
| the hub picks between sources in its documented order | static and VPC-propagated routes are kernel routes that `cloudsync` writes, the VPN's routes come from FRR's BGP, and the kernel route wins for the same prefix; the result follows AWS's documented order for those three sources, but it is emulated, not the hub's own algorithm |
| Azure's API stores UDRs and system routes | the Azure lab is FRR and Linux built by hand; Azure's system routes are a fixed list in the lab |
| regions are far apart | a second hub "in another region" is another node; any delay is one you set |
| quotas, permissions and prices apply | none are modeled (`platform-cloud-primer`) |

```show
title: "What is real, what is a stand-in"
text: "Simulated: one change flows through a lab of this module. Each step marks a piece as real, mocked or emulated."
simplifies: "The lab's VPC routers, VMs and the Azure-style hub are left out; cloudsync is folded into the api node."
stage:
  nodes:
    ctl: {at: [80, 60], icon: "⌨", label: "ctl: OpenTofu"}
    api: {at: [500, 60], kind: cloud, label: "api: moto, cloudsync"}
    hub: {at: [500, 300], kind: router, label: "hub: Linux VRFs"}
    hub2: {at: [900, 300], kind: router, label: "hub2: Region 2"}
  links: [ctl-api, api-hub, {hub-hub2: peering}]
simulate:
  - caption: "Your OpenTofu is what you would write for AWS: the real hashicorp/aws provider makes the calls AWS would get."
    send: [{from: ctl, to: api, label: "AWS API calls", color: "#1c7ed6"}]
    ports: {ctl:api: {text: real provider, tone: ok}}
  - caption: "moto answers like AWS and stores every object, but it is a mock: it moves no packets and checks no quotas, permissions or prices."
    ports: {api:ctl: {text: mock API, tone: warn}}
  - caption: "cloudsync turns what moto stores into VRFs and routes on hub. AWS's own hub runs on hosts it doesn't publish; this one you can read with ip route."
    send: [{from: api, to: hub, label: "desired state", color: "#2b8a3e"}]
    ports: {hub:api: {text: VRF per table, tone: info}}
  - caption: "The order between sources is ordinary Linux and FRR: kernel routes beat BGP routes for the same prefix. The result matches AWS's order; the mechanism doesn't."
    ports: {hub:api: {text: order emulated, tone: warn}}
  - caption: "A second Region is another node next door, with no distance in between but a delay you set yourself."
    send: [{from: hub, to: hub2, label: "peering", color: "#1c7ed6"}]
    ports: {hub2:hub: {text: "no real distance", tone: muted}}
```

**What happened.** Your code and the Linux forwarding are real; the cloud API is a mock, and the choice between
sources is emulated. When a result surprises you, ask which piece made it.

## Summary

- A full mesh of *n* networks needs *n*(*n* − 1)/2 peerings, because peering is not transitive; a hub needs one
  attachment per network and routes between them.
- On an AWS transit gateway, association decides which route table looks up a spoke's packets, and propagation decides
  which tables can find the spoke, so a request and its reply can be looked up in two different tables.
- Two spokes are isolated when the table they use has no route between them; a broader route such as a default route
  undoes that, and a blackhole route for the private range restores it.
- In an Azure hub VNet the appliance forwards the traffic, and user-defined routes or Route Server send the traffic to
  it; Route Server exchanges routes and never forwards packets.
- Azure Virtual WAN uses association and propagation much as AWS does, or routing intent in place of custom route
  tables, while Google Cloud NCC separates spokes by a topology fixed when the hub is created.
- A VPC attachment needs a subnet in every Availability Zone whose resources use the hub, and appliance mode keeps both
  directions of a flow in one zone for a stateful firewall.
- On a hub shared between accounts, the other accounts attach their own VPCs and the owner alone controls the routing.
- In this module's labs the AWS API is a mock and the hub is a Linux node with one VRF per route table, so the
  forwarding is real but the hub's own algorithm is emulated.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hub | the one place every spoke connects to, and that routes between them | Part 1 |
| Transitive | A reaches C through B; a hub allows it, peering does not | Part 1 |
| Attachment | the link between one spoke and the hub | Concepts for this lesson |
| Association | which hub route table looks up the packets that arrive from an attachment | Part 2 |
| Propagation | which hub route tables learn a spoke's own address ranges | Part 2 |
| Blackhole route | a static route that drops whatever matches it | Part 2 |
| Network virtual appliance (NVA) | a VM that forwards traffic, such as a firewall in the hub VNet | Part 3 |
| User-defined route (UDR) | a route you add to a subnet's route table in Azure, for example to an appliance | Part 3 |
| Azure Route Server | a managed service that exchanges routes with appliances over BGP and programs them into VMs | Part 3 |
| Star topology | on an NCC hub, edge spokes reach only center spokes | Part 4 |
| Appliance mode | an attachment setting that keeps a flow in one Availability Zone for its lifetime | Part 6 |
| Routing intent | a Virtual WAN setting that sends Internet or private traffic through a security solution in the hub | Part 8 |

## Check your understanding

1. A new VPC attachment on a transit gateway with default association and propagation on reaches every
   other VPC at once. Why?

   <details class="deeper"><summary>Answer</summary>

   It was associated with the default route table and propagated into it, and every other attachment did the
   same, so that one table holds every VPC's range and looks up every attachment's packets.

   </details>

2. Two spokes associated with `rt-spokes` can't reach each other. Is that a filter? What would break it?

   <details class="deeper"><summary>Answer</summary>

   No: neither propagates into `rt-spokes`, so the table has no route between them. Any broader route that
   covers their ranges, such as a static default route, would carry the traffic; a blackhole for the private
   range keeps them apart.

   </details>

3. In an Azure hub VNet, which piece forwards spoke-to-spoke traffic, and which piece tells the VMs to send
   it there?

   <details class="deeper"><summary>Answer</summary>

   The NVA forwards. The VMs learn to send it there from UDRs on their subnets, or from Route Server, which
   learned the routes from the NVA over BGP. Route Server itself forwards nothing.

   </details>

4. Which NCC topology matches "prod and dev reach shared but not each other", and why can't you switch to it
   later on the same hub?

   <details class="deeper"><summary>Answer</summary>

   Star, with prod and dev as edge spokes and shared as a center spoke. A hub's topology is set when it is
   created and can't be changed; you would build a new hub.

   </details>

## Where you'll see this

- `cloud-transit-reading-route-order`: what the hub does when several sources offer the same prefix.
- `platform-cloud-connect-transit`: the transit gateway's route tables built by hand, with VRFs and route
  leaking.
- `platform-reading-cloud`: peering, and why it isn't transitive.
- The labs of this module, one series on one topology: route evaluation, segmentation with blackhole routes,
  central egress, two peered hubs, the Azure hub VNet with an NVA and a Route Server stand-in, and a second NVA
  beside the first with ECMP (`cloud-transit-hub-nva-ecmp`).

## Reference

- AWS, [*How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): Regional virtual router; route tables, association, propagation, blackhole and static routes; peering routes; appliance mode; the isolated VPCs with shared services scenario
- Terraform AWS provider, [`aws_ec2_transit_gateway_vpc_attachment`](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/ec2_transit_gateway_vpc_attachment.html.markdown) (default association and propagation, `appliance_mode_support`) and [`aws_ec2_transit_gateway_route`](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/ec2_transit_gateway_route.html.markdown) (`blackhole`)
- Microsoft Learn, [*Virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview): UDRs, the Virtual appliance next hop, IP forwarding, one route table per subnet
- Microsoft Learn, [*Virtual network peering*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-peering-overview): service chaining through an NVA, gateway transit
- Azure Architecture Center, [*Hub-spoke network topology in Azure*](https://learn.microsoft.com/en-us/azure/architecture/networking/architecture/hub-spoke): nontransitive peering, spoke-to-spoke through an NVA, allow forwarded traffic; the hub as central point of connectivity, shared services and primary point of egress (Introduction)
- Microsoft Learn, [*Azure Route Server frequently asked questions*](https://learn.microsoft.com/en-us/azure/route-server/route-server-faq): ASN 65515, RouteServerSubnet, both instances, not in the data path, branch-to-branch, ECMP and AS path
- Microsoft Learn, [*About virtual hub routing*](https://learn.microsoft.com/en-us/azure/virtual-wan/about-virtual-hub-routing): association, propagation, Default and None route tables, labels, static over learned
- Google Cloud, [*Network Connectivity Center overview*](https://docs.cloud.google.com/network-connectivity/docs/network-connectivity-center/concepts/overview) and [*Connectivity topologies*](https://docs.cloud.google.com/network-connectivity/docs/network-connectivity-center/concepts/connectivity-topologies): global hub, spoke types, mesh and star, center and edge groups (Introduction, Part 4)
- AWS, [*Amazon VPC attachments in AWS Transit Gateway*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html): one subnet per Availability Zone, no reach from a zone without an attachment subnet, appliance mode and its zone choices, the attachment lifecycle and *pending acceptance*
- AWS, [*AWS Transit Gateway design best practices*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-best-design-practices.html): a separate `/28` subnet per attachment, one open network ACL, one VPC route table for the attachment subnets
- AWS, [*Regions and Zones*](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/using-regions-availability-zones.html) (Amazon EC2 User Guide): Regions and Availability Zones
- AWS, [*Transit gateways in AWS Transit Gateway*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-transit-gateways.html), [*Shared transit gateways*](https://docs.aws.amazon.com/vpc/latest/tgw/transit-gateway-share.html), [*Create a transit gateway*](https://docs.aws.amazon.com/vpc/latest/tgw/create-tgw.html) and [*Accept a shared attachment*](https://docs.aws.amazon.com/vpc/latest/tgw/acccept-tgw-attach.html): sharing with AWS RAM, what the owner and a shared account may do, auto accept shared attachments, zone IDs
- Microsoft Learn, [*How to configure Virtual WAN Hub routing policies*](https://learn.microsoft.com/en-us/azure/virtual-wan/how-to-routing-policies): routing intent, Internet and private traffic routing policies, the policy routes in the defaultRouteTable, private traffic prefixes, known limitations
- AWS, [*AWS Transit Gateway Flow Logs*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-flow-logs.html): destinations, record fields, delay, owner only, vended-log charges
- AWS, [*Route Analyzer for AWS Network Manager*](https://docs.aws.amazon.com/network-manager/latest/tgwnm/route-analyzer.html): what it analyzes and what it doesn't
- [`ip-route(8)`](https://manpages.debian.org/bookworm/iproute2/ip-route.8.en.html): `ip route get` prints the route as the kernel sees it and sends no packets
- AWS, [*AWS Transit Gateway pricing*](https://aws.amazon.com/transit-gateway/pricing/): attachment-hours, who pays them, data processing, peering, data transfer (structure only)
- Microsoft Azure, [*Virtual WAN pricing*](https://azure.microsoft.com/en-us/pricing/details/virtual-wan/): hub deployment hours, hub data processing, scale and connection units, routing infrastructure units, Azure Firewall priced separately (structure only)
- FRRouting, [*Zebra*](https://docs.frrouting.org/en/latest/zebra.html): administrative distances (kernel 0, eBGP 20), routes installed in the kernel with metric 20
- [moto documentation, *Server mode*](https://docs.getmoto.org/en/latest/docs/server_mode.html); [moto EC2 coverage](https://docs.getmoto.org/en/latest/docs/services/ec2.html)
- AWS whitepaper *Building a Scalable and Secure Multi-VPC AWS Network Infrastructure*: [*VPC peering*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/vpc-peering.html) (4,950 peerings for 100 VPCs, 125 active peerings per VPC, fewer than 10 VPCs, lowest cost and highest aggregate performance), [*Transit VPC solution*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-vpc-solution.html) (the transit VPC, its costs, 1.25 Gbps per VPN tunnel, the comparison table's extra hop) and [*AWS Transit Gateway*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-gateway.html) (no appliances or VPN overlay, one gateway per Region with route tables, the case for several gateways, one gateway for all VPCs in a Region) (Introduction, Parts 1 and 2)
- AWS What's New, [*Introducing AWS Transit Gateway*](https://aws.amazon.com/about-aws/whats-new/2018/11/introducing-aws-transit-gateway/), November 26, 2018 (Introduction)
- Microsoft Learn, [*What is Azure Route Server?*](https://learn.microsoft.com/en-us/azure/route-server/overview): a BGP route reflector in the VNet, no manual route table updates (Part 3)
- RFC 4456, [*BGP Route Reflection: An Alternative to Full Mesh Internal BGP (IBGP)*](https://www.rfc-editor.org/rfc/rfc4456.html), T. Bates, E. Chen, R. Chandra, April 2006, §1: the n(n−1)/2 sessions problem (Part 3)
- RFC 6996, [*Autonomous System (AS) Reservation for Private Use*](https://www.rfc-editor.org/rfc/rfc6996.html), J. Mitchell, July 2013, §1, §5: why the private block grew; 64512 to 65534 and the 32-bit range (Part 3)
- RFC 1930, [*Guidelines for creation, selection, and registration of an Autonomous System (AS)*](https://www.rfc-editor.org/rfc/rfc1930.html), J. Hawkinson, T. Bates, March 1996, §10: IANA's original private-use block, 64512 through 65535 (Part 3)
- Google Cloud blog, [*Introducing Network Connectivity Center*](https://cloud.google.com/blog/products/networking/announcing-network-connectivity-center), Rohith Ramkumar, March 23, 2021: the preview and the problem it named (Introduction)
