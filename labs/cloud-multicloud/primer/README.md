# Two clouds and a data center: joining AWS and Azure

## Before you start

This module joins a second cloud to the network you built in `cloud-hybrid`. It leans on these lessons and
doesn't teach them again:

- `cloud-hybrid-primer`: a site-to-site Virtual Private Network (VPN) into a transit gateway, with two
  tunnels and Border Gateway Protocol (BGP) in each, and private circuits such as Direct Connect.
- `wan-ipsec`: Internet Protocol Security (IPsec) tunnels negotiated with the Internet Key Exchange (IKE),
  and BGP over a route-based tunnel.
- `tcp-segments-latency-pmtud` and `tcp-segments-latency-mss-clamping`: how a sender learns the largest
  packet a path can carry, and how a router in the middle can shrink TCP's segments when that fails.
- `auto-opentofu`: OpenTofu plans, state and modules, used by this module's as-code lab.

It also uses the vocabulary of one cloud's network without explaining it: a VPC or virtual network, its
subnets and route tables, security groups, and a transit gateway with its attachments, route tables,
associations and propagations. The earlier cloud lessons teach those.

## The big picture

Your company runs its web shop on virtual machines (VMs) in an AWS Virtual Private Cloud (VPC) and its data center behind a
transit gateway, the network `cloud-hybrid` built. Then it buys another company whose applications live
in Microsoft Azure. Now an application server in Azure must reach a database in AWS, privately, on the
addresses of your own plan. That is a **multicloud** network: two providers, each with its own
gateways, its own defaults and its own idea of how big a packet may be.

Joining them is mostly the same job as joining a data center to one cloud: a tunnel or a circuit, with
BGP on top. The difference is that neither end is yours. You can't log in to either gateway, so
everything must match through the settings each provider publishes. Most problems in this module come
from two defaults that are fine on their own and wrong together.

```show
title: "One request, two clouds"
text: "Simulated: the application server in Azure asks the database in AWS for a page of rows. The request is small; the answer is large."
simplifies: "Each cloud's network is one gateway and one VM. Encryption and the Internet's routers are left out; the next Parts open them up."
stage:
  nodes:
    azvm: {at: [80, 200], kind: host, label: "azvm 10.30.1.10"}
    azgw: {at: [330, 200], kind: gateway, label: "Azure VPN gateway"}
    tgw: {at: [620, 200], kind: router, label: "AWS transit gateway"}
    app1: {at: [900, 200], kind: server, label: "app1 10.20.1.10"}
  links: [azvm-azgw, {azgw-tgw: "2 tunnels"}, tgw-app1]
tables:
  "what each side assumes":
    columns: [side, BGP ASN, VM MTU]
    rows: []
simulate:
  - caption: "The Azure VM sends a small query. It fits in any packet, so it crosses the tunnel to the AWS side without trouble."
    send: [{path: [azvm, azgw, tgw, app1], label: "SELECT, 200 B", color: "#e8590c"}]
    tables: {"what each side assumes": {set: [["Azure", "65515", "1500"]]}}
  - caption: "The AWS server answers with a large reply. It thinks in packets of up to 9001 bytes inside its own network."
    tables: {"what each side assumes": {set: [["AWS", "64512", "9001"]]}}
  - caption: "The reply's packets are bigger than the tunnel can carry. If nothing on the path shrinks them or tells the sender, they are dropped, and the application waits."
    send: [{path: [app1, tgw], label: "rows, 1500 B", color: "#c2255c"}, {from: tgw, to: azgw, label: "too big", color: "#c92a2a", drop: "larger than the tunnel"}]
  - caption: "In the end the query worked and the answer never arrived. Part 3 shows why, and which of the two clouds fixes it for you."
```

## Concepts for this lesson

- **Provider gateway.** The VPN endpoint a cloud runs for you: a transit gateway or virtual private
  gateway on AWS, a VPN gateway on Azure, a high availability (HA) VPN gateway on Google Cloud. You
  configure it only through the provider's Application Programming Interface (API) and console.
- **Autonomous System Number (ASN).** The number that names each side of a BGP session. The two sides of
  an external BGP session need different ones, and each provider has a default for its own side.
- **Link-local address.** An address from `169.254.0.0/16`, valid only on one link and never routed.
  Cloud VPNs use them as the two ends of the BGP session inside each tunnel. Microsoft calls them
  Automatic Private IP Addressing (APIPA) addresses.
- **Maximum transmission unit (MTU) and maximum segment size (MSS).** The MTU is the largest packet a
  link carries; the MSS is the largest TCP payload a host will accept, announced in its first packet.
  With 20 bytes of IP header and 20 of TCP header, MSS = MTU − 40.
- **Active-active gateway.** A provider gateway made of two instances that both carry tunnels, each with
  its own public address, instead of one instance with a standby.

## Part 1 — Three ways to join two clouds

**Why it's a question at all.** Inside one provider, joining two networks is a peering or a transit
gateway attachment, created in minutes and carried on the provider's own backbone. Between two providers
there is no shared backbone and no shared API. Traffic has to leave one provider and enter the other,
and you choose where it crosses.

**Way 1: a VPN directly between the two clouds' gateways.** Each cloud treats the other cloud's gateway as a
customer's router. On AWS you create a customer gateway with Azure's public address and a VPN connection to
it; on Azure you create a local network gateway for each AWS tunnel and a connection to it.

Microsoft publishes exactly this design as a tutorial, and Google publishes the same for its HA VPN to AWS,
with four tunnels for its 99.99% availability service level agreement (SLA). It needs no new hardware, only
configuration on both sides, and it rides on the Internet between the two providers (Microsoft Learn,
*Configure a BGP-enabled connection between Azure and AWS*; Google Cloud, *Connect HA VPN to AWS peer
gateways*).

**Way 2: through your data center.** If both clouds already have a VPN or circuit to your data center,
traffic between them can simply go there and back: in from AWS, out to Azure. This is a **hairpin**. It
needs no new link, so it can happen without anyone planning it.

But every byte between the clouds now crosses your data center's links twice, once in and once out, so it
uses your bandwidth in both directions, and it adds the distance from each cloud region to your building to
every round trip. When the data center is down, the two clouds can't talk at all.

**Way 3: a router in a colocation facility.** A **colocation facility** is a building where many networks
rent space and cable to each other. Put your own router there, order a private circuit from it to each cloud
(AWS Direct Connect, Azure ExpressRoute, Google Cloud Interconnect), and the router joins them. The path
never touches the Internet, but you order, pay for and run the router and two circuits.

AWS lists "colocated with an existing Direct Connect location" as one way to connect, and Microsoft lists
"CloudExchange colocation" among ExpressRoute's connectivity models (AWS, *What is Direct Connect?*;
Microsoft Learn, *ExpressRoute connectivity models*).

```show
title: "Three paths from AWS to Azure"
text: "Simulated: the same packet from app1 in AWS to azvm in Azure, over each of the three paths in turn."
simplifies: "One box per Internet, data center and colocation router; the two private circuits are one link each, and each cloud's gateway side is one node."
stage:
  nodes:
    app1: {at: [40, 200], kind: server, label: "app1 (AWS)"}
    tgw: {at: [230, 200], kind: router, label: "transit gateway"}
    inet: {at: [500, 40], kind: cloud, label: "the Internet"}
    dc: {at: [500, 200], kind: router, label: "your data center"}
    colo: {at: [500, 360], kind: router, label: "colocation router"}
    azgw: {at: [770, 200], kind: gateway, label: "Azure gateways"}
    azvm: {at: [960, 200], kind: host, label: "azvm (Azure)"}
  links: [app1-tgw, tgw-inet, inet-azgw, {tgw-dc: VPN}, {dc-azgw: VPN}, {tgw-colo: circuit}, {colo-azgw: circuit}, azgw-azvm]
tables:
  "the three paths":
    columns: [path, crosses, you run]
    rows: []
simulate:
  - caption: "Way 1: the transit gateway encrypts the packet into a tunnel that ends on Azure's VPN gateway, across the Internet. Nothing of yours is on the path."
    send: [{path: [app1, tgw, inet, azgw, azvm], label: "IPsec", color: "#e8590c"}]
    tables: {"the three paths": {set: [["direct VPN", "the Internet", "settings only"]]}}
  - caption: "Way 2: the packet goes down the AWS tunnel to your data center, and back up another tunnel to Azure. Your links carry it twice."
    send: [{path: [app1, tgw, dc, azgw, azvm], label: "hairpin", color: "#e8590c"}]
    tables: {"the three paths": {set: [["through the data center", "your links, twice", "your VPN routers"]]}}
  - caption: "Way 3: the packet leaves AWS on a private circuit to your router in the colocation facility, which sends it down a second circuit to Azure."
    send: [{path: [app1, tgw, colo, azgw, azvm], label: "circuits", color: "#e8590c"}]
    tables: {"the three paths": {set: [["colocation router", "two private circuits", "a router, two circuits"]]}}
  - caption: "All three deliver the same packet. They differ in what it crosses and in what you must order and run, which is what the choice comes down to."
```

<details class="deeper"><summary>Managed versions of way 3: Cross-Cloud Interconnect and AWS Interconnect – multicloud</summary>

**Managed versions of way 3.** The providers now sell the colocation router as a service. Google's
**Cross-Cloud Interconnect** is a dedicated physical connection Google provisions between its network and
another provider's (AWS, Azure, Oracle Cloud Infrastructure and Alibaba Cloud), and its managed variant for
AWS needs no physical ordering at all (Google Cloud, *Cross-Cloud Interconnect overview*; *Partner
Cross-Cloud Interconnect for AWS*).

**AWS Interconnect – multicloud** joins AWS VPCs to VPCs in other clouds, always attached on the AWS side to
a Direct Connect gateway, over four connections with equal-cost multipath (ECMP) routing, with Media Access
Control Security (MACsec) encryption on the physical links (AWS, *What is AWS Interconnect?*).

Which clouds each one reaches, and whether it is in preview, can change: read the provider's page before you
design with it.

</details>

```mermaid
flowchart TD
  Q1{"Traffic between clouds<br/>small, or needed this week?"} -->|yes| V["direct VPN between the gateways"]
  Q1 -->|no| Q2{"Already a router and circuits<br/>in a colocation facility?"}
  Q2 -->|yes| C["colocation router"]
  Q2 -->|no| M["managed interconnect,<br/>or circuits ordered for it"]
  H["through the data center"] -.->|"only as a stopgap"| V
```

**Predict.** Both clouds already have VPNs to your data center, so the hairpin works today with no new
link. Name two things that get worse as traffic between the clouds grows.

Your data center's Internet or circuit capacity, used twice for every byte; and latency, since each round
trip now includes the trip to your building and back. A third: the clouds' link now depends on your data
center being up.

```quiz
question: "A team joins AWS and Azure by letting traffic hairpin through their data center. What does each gigabyte between the clouds cost them in their own link capacity?"
choices:
  - text: "It crosses their data center's links twice: once in from one cloud, once out to the other"
    correct: true
    why: "The data center is a middle hop, so every byte arrives on one link and leaves on another."
  - text: "Nothing, because the providers carry it on their backbones"
    why: "That is true of a direct VPN or a colocation router, not of a path through your own building."
  - text: "It crosses once, because the two VPNs share one tunnel"
    why: "Each cloud has its own VPN to the data center; the traffic uses both."
```

## Part 2 — The defaults that differ: ASNs and tunnel addresses

**Two ASNs that must differ.** Each provider has a default ASN for its own side:

- **AWS.** A virtual private gateway gets the Amazon-side ASN 64512 if you don't choose one, and it can't be
  changed later (AWS, *How AWS Site-to-Site VPN works*). A transit gateway also defaults to 64512, and
  accepts 64512–65534 or 4200000000–4294967294 (AWS, *Transit gateway request options*; *Create a transit
  gateway*).
- **Azure.** A VPN gateway has the ASN 65515 whether or not BGP is on, and you can change it (Microsoft
  Learn, *VPN Gateway FAQ*).

So the defaults already differ, which is what an external BGP session needs. The trap is the other
direction: Azure reserves ASNs it won't accept from the other side, and from Azure's point of view the AWS
gateway is "the other side".

| ASN | Who uses or reserves it | What it means for you |
|---|---|---|
| 64512 | default for AWS virtual private gateways and transit gateways | fine as AWS's side; avoid it for Azure if AWS keeps it |
| 65515 | Azure VPN gateway default; reserved by Azure | AWS's side must not use it |
| 65517–65520 | reserved by Azure | AWS's side must not use them |
| 8074, 8075, 12076 | public ASNs reserved by Azure | not usable by either side |
| 64512–65514, 65521–65534 | private ASNs Azure accepts | pick both sides' ASNs from here if you change them |
| 64512–65534, 4200000000–4294967294 | private ranges a Google Cloud Router must use | Partner Interconnect is the exception: Google's 16550 |

The Azure rows are from the *VPN Gateway FAQ*; the Google row is from *Create a Cloud Router* (Google
Cloud), which also says your side may use a public ASN.

**Where the private ranges come from.** AWS's and Azure's defaults both sit in a block the Internet set
aside for private use. The trade is that anyone may use these numbers without registering them, and in
return they must never reach the global Internet. The two private ranges in force today, 64512–65534 and
4200000000–4294967294, are exactly the two ranges AWS and Google list above ([RFC 6996
§5](https://www.rfc-editor.org/rfc/rfc6996.html#section-5)). Background tells how there came to be two.

**Why the tunnels use 169.254 addresses.** A packet to or from an address in the 169.254.0.0/16 block "MUST
NOT be sent to any router for forwarding" ([RFC 3927
§2.7](https://www.rfc-editor.org/rfc/rfc3927.html#section-2.7)). A BGP session inside a tunnel needs an
address on each end, but nothing beyond the tunnel needs to reach it, so addresses that are never routed are
enough, and they take no space from either company's address plan.

That is what the choice gives you; the AWS and Microsoft pages this lesson cites don't say why they made it.

**Link-local addresses on both ends.** Each AWS tunnel has an inside `/30` from `169.254.0.0/16`. Azure
accepts BGP addresses for VPN only from `169.254.21.0` to `169.254.22.255`, so each AWS `/30` must be
chosen inside that range. AWS takes the first usable address of the `/30` and Azure the second: for
`169.254.21.0/30`, AWS is `169.254.21.1` and Azure `169.254.21.2` (Microsoft Learn, *Configure a
BGP-enabled connection between Azure and AWS*). Leave the inside addresses to AWS's random choice and
nothing makes AWS pick from Azure's range, so choose them yourself.

**Why Azure must be active-active.** One AWS VPN connection has two tunnels with two different `/30`s, so
the Azure end of the two BGP sessions needs two link-local addresses. Microsoft's tutorial says an
active-passive VPN gateway supports only one custom APIPA address, so it enables **active-active** to
reach both AWS tunnels. Then it goes further: each Azure instance has its own public address, AWS sees
each as a separate customer gateway, and the full design is two AWS VPN connections and four tunnels.

```show
title: "Two AWS tunnels to Azure instance 0"
text: "Simulated: AWS's VPN connection to Azure's first instance brings up its two tunnels and a BGP session in each, using the inside addresses from Microsoft's tutorial."
simplifies: "Only instance 0's two tunnels are shown, as this module's labs build them; the second instance and its two tunnels are left out. IKE is one step."
stage:
  nodes:
    tgw: {at: [80, 200], kind: router, label: "AWS, AS 64512"}
    t1: {at: [480, 60], kind: gateway, label: "tunnel 1"}
    t2: {at: [480, 340], kind: gateway, label: "tunnel 2"}
    azgw: {at: [880, 200], kind: gateway, label: "Azure inst 0, AS 65515"}
  links: [{tgw-t1: ".21.1"}, {t1-azgw: ".21.2"}, {tgw-t2: ".22.1"}, {t2-azgw: ".22.2"}]
tables:
  "BGP sessions":
    columns: [tunnel, inside /30, AWS end, Azure end, state]
    rows:
      - ["1", "169.254.21.0/30", ".1", ".2", Idle]
      - ["2", "169.254.22.0/30", ".1", ".2", Idle]
simulate:
  - caption: "Both tunnels come up with IKE. Each carries its own /30: AWS takes the first address, Azure the second."
    send: [{path: [tgw, t1, azgw], label: "IKE", color: "#1c7ed6"}, {path: [tgw, t2, azgw], label: "IKE", color: "#1c7ed6", at: 0.3}]
  - caption: "In an active-passive gateway Azure holds only one custom link-local address, 169.254.21.2. Tunnel 1's session comes up; tunnel 2's has no Azure end to talk to."
    send: [{path: [tgw, t1, azgw], label: "OPEN 64512", color: "#1c7ed6"}, {path: [tgw, t2], label: "OPEN 64512", color: "#c92a2a", drop: "no .22.2 on Azure"}]
    tables: {"BGP sessions": {set: [["1", "169.254.21.0/30", ".1", ".2", Established]]}}
  - caption: "With active-active, instance 0 holds both 169.254.21.2 and 169.254.22.2, so the second session forms too."
    send: [{path: [tgw, t2, azgw], label: "OPEN 64512", color: "#1c7ed6"}, {path: [azgw, t2, tgw], label: "OPEN 65515", color: "#1c7ed6", at: 0.3}]
    tables: {"BGP sessions": {set: [["2", "169.254.22.0/30", ".1", ".2", Established]]}}
  - caption: "Both sessions are up between two different ASNs, so either tunnel can carry the routes if AWS takes the other down for maintenance."
```

**Predict.** To make the two ends easy to tell apart, a colleague sets the transit gateway's ASN to
65515, "the same number as Azure, so we remember it". What happens?

Azure refuses it: 65515 is Azure's own default and on its reserved list, and the two ends of an external
BGP session must differ anyway. A virtual private gateway's ASN can't be changed after it is created, so
choose both sides' ASNs before you create the gateways.

```quiz
question: "AWS proposes 169.254.44.0/30 as a tunnel's inside CIDR. Why does it fail with an Azure VPN gateway, and what do you choose instead?"
choices:
  - text: "Azure accepts BGP link-local addresses for VPN only from 169.254.21.0 to 169.254.22.255; choose a /30 such as 169.254.21.0/30"
    correct: true
    why: "Both ends must agree on the /30, and Azure's custom APIPA addresses must come from its reserved range."
  - text: "Link-local addresses can't carry BGP; use a private /30 from 10.0.0.0/8"
    why: "Both providers run BGP over link-local inside addresses; the problem is which part of 169.254.0.0/16."
  - text: "AWS takes the second address and Azure the first, so the /30 must be reversed"
    why: "AWS takes the first address and Azure the second; the problem is the range, not the order."
```

## Part 3 — Packet size across clouds

**Three clouds, three sizes.** Each provider sets its own largest packet, and AWS sets several:

- **AWS, inside a VPC.** Current Elastic Compute Cloud (EC2) instances support **jumbo frames** of up to
  9001 bytes, but AWS caps traffic over an internet gateway and over VPN connections at 1500 (AWS, *Network
  MTU for your EC2 instance*).
- **AWS, across a transit gateway.** It carries 8500 bytes between VPCs, Direct Connect and peering
  attachments, and 1500 over VPN (AWS, *Transit gateway quotas*).
- **AWS, inside the tunnel.** AWS's Site-to-Site VPN supports at most an MTU of 1446 and an MSS of 1406,
  less with some algorithms (AWS, *Site-to-Site VPN quotas*). With this module's encryption and integrity
  suite, `aes256-sha256`, the tunnel carries 1438.
- **Azure.** A VM's default MTU is 1500, and larger sizes work only inside the virtual network, never
  through a gateway (Microsoft Learn, *Configure MTU for virtual machines in Azure*).
- **Google Cloud.** A VPC network defaults to 1460 and can be set from 1300 to 8896 (Google Cloud, *Maximum
  transmission unit*).

<details class="deeper"><summary>Where this module's 1438 comes from: the arithmetic</summary>

**Where this module's 1438 comes from.** AWS's 1446 is a ceiling, reached only with AES-GCM; its table lists
1438 for AES-CBC with SHA-1 or SHA2-256 and no NAT traversal (AWS, *Best practices for your customer gateway
device*). This module's tunnels use `aes256-sha256` for ESP, so 1438 is their number, and you can work it
out. In tunnel mode each packet gets:

| Part | Bytes |
|---|---|
| a new IP header | 20 |
| ESP's header (the security parameter index and a sequence number) | 8 |
| an initialization vector for AES in CBC mode | 16 |
| an integrity check value, HMAC-SHA-256 cut to 128 bits | 16 |
| total | 60 |

The inner packet plus 2 bytes (pad length and next header) is padded up to a multiple of AES's 16-byte
block. The largest inner packet whose padded size fits 1500 − 60 = 1440 is 1440 − 2 = 1438 (RFC 4303; RFC
3602; RFC 4868).

With AES-GCM the vector is 8 bytes and padding is needed only to a multiple of 4 (RFC 4106; RFC 4303): 20 +
8 + 8 + 16 = 52 bytes, 1500 − 52 = 1448, and the largest inner packet is 1446, AWS's maximum. The lab
measures 1438 in `cloud-multicloud-net-mtu-path`.

</details>

**What should happen.** A host sends a 1500-byte packet with the Don't Fragment (DF) bit set. The router
whose next link is smaller drops it and sends back an Internet Control Message Protocol (ICMP)
"Fragmentation Needed" message carrying the smaller size; the host lowers its packet size and resends.
That is **Path MTU Discovery (PMTUD)**, which `tcp-segments-latency-pmtud` takes apart.

**What does happen.** AWS states plainly that a Site-to-Site VPN connection doesn't support Path MTU
Discovery, and that a transit gateway generates "Fragmentation Needed" only for traffic arriving from VPC
and Connect attachments, not on VPN attachments (AWS, *Site-to-Site VPN quotas*; *Transit gateway quotas*).
A Connect attachment joins a transit gateway to third-party virtual appliances in a VPC ([AWS, *Connect
attachments and Connect peers*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-connect.html)).

Even where an ICMP message is sent, a security group that doesn't allow inbound ICMP, or a network access
control list that blocks it, keeps it from the sender (AWS, *Network MTU for your EC2 instance*). Microsoft
describes the result: the sender never learns, "and repeatedly retransmits the packet" (Microsoft Learn,
*TCP/IP performance tuning for Azure VMs*).

**Why only big transfers hang.** A ping, a login and a database query fit in small packets, so they
cross. A bulk reply fills packets to the full MSS the two hosts agreed on, and every one of them is too
big for the tunnel. The connection opens, the first bytes arrive, then it stalls: the classic
**black hole**.

**An old problem with an old name.** The weak spot in PMTUD, its dependence on an ICMP message that may
never arrive, was described in RFC 2923 in 2000, and the name "black hole" is older still. Background tells
how PMTUD came about and where it broke.

<details class="deeper"><summary>Going deeper: probing without ICMP, and why fragments are fragile</summary>

**Probing instead of waiting for ICMP.** Packetization Layer Path MTU Discovery (PLPMTUD), RFC 4821 (M. Mathis
and J. Heffner, March 2007), lets TCP find the path MTU by "starting with small packets and probing with
successively larger packets", so it works even when no ICMP message ever comes back
([RFC 4821 §1](https://www.rfc-editor.org/rfc/rfc4821.html#section-1)).

**What the Internet Engineering Task Force (IETF) says now.** In September 2020 it published
RFC 8900, *IP Fragmentation Considered Fragile* (R. Bonica, F. Baker, G. Huston, R. Hinden, O. Troan, F. Gont). It says the delivery of "Packet Too Big" messages "is not reliable", and that
black holes caused by their loss don't happen when the sender learns its estimate from PLPMTUD instead
([RFC 8900 §3.8](https://www.rfc-editor.org/rfc/rfc8900.html#section-3.8)). It also lists TCP's ways around
fragmentation, with their costs. A hand-set MSS is always possible, but "prevents TCP from taking advantage of
larger link MTUs" ([§4.1](https://www.rfc-editor.org/rfc/rfc8900.html#section-4.1)).

**Fragments and ECMP.** RFC 8900 adds a reason that matters for Part 5. A load-sharing router hashes a
packet's addresses, protocol and ports to pick a link. A fragment without a transport header has no ports,
so it is hashed on the addresses and protocol alone. The fragments of a flow can then take a different link
from its whole packets ([RFC 8900 §3.5](https://www.rfc-editor.org/rfc/rfc8900.html#section-3.5)).

</details>

**MSS clamping, and who does it for you.** A router on the path can rewrite the MSS in each TCP
handshake to a value that fits, so neither host ever sends a segment too big for the tunnel. The three
providers handle this differently, and this is the default you must know:

- **Azure's VPN gateway clamps by itself**, in both directions: to 1360 bytes for IPv4 and 1340 for IPv6
  over the Internet, 1250 over ExpressRoute (Microsoft Learn, *About VPN devices*).
- **Google Cloud VPN** clamps the MSS too, sends "Fragmentation Needed" when DF is set, and has a gateway
  MTU of 1460 (Google Cloud, *MTU considerations*); the page gives no clamp value.
- **AWS** says a transit gateway "enforces Maximum Segment Size (MSS) clamping for all packets", without
  naming a value (AWS, *Transit gateway quotas*), and tells you to set the MTU and MSS on your own device
  to match its algorithm table (AWS, *Best practices for your customer gateway device*).

So between real AWS and Azure gateways, TCP is clamped from both sides. Black holes come back wherever
one end is a router you run yourself: a gateway built on a virtual machine, an appliance in the path, or
the hand-built Azure gateway in this module's `mtu-path` lab, which starts without the clamp Azure would
do for you.

**What the clamp rewrites, and what it costs.** The MSS option is an announcement from the receiver to the
sender, "often mistakenly called a negotiation", and each direction of a connection can use a different size
([RFC 879 §3](https://www.rfc-editor.org/rfc/rfc879.html)). Each host announces its own MSS in its own
handshake packet, so a clamp must rewrite both handshake packets that carry one, the SYN and the SYN-ACK, to
protect both directions.

RFC 4459 calls clamping a "hack". It notes it doesn't work for UDP or other protocols that have no MSS, and
that it assumes all the traffic goes through tunnel endpoints that clamp ([RFC 4459
§3.2](https://www.rfc-editor.org/rfc/rfc4459.html)). The Predict below meets the first of those limits.

```show
title: "A black hole, then a clamp"
text: "Simulated: app1 (MTU 9001) sends a large reply to azvm (MTU 1500) through a tunnel that carries at most 1438 bytes with this module's suite (AWS's maximum is 1446), first with no clamp anywhere, then with the clamp Azure's gateway does."
simplifies: "One tunnel, IPv4 only, the TCP handshake and one data packet per step. The sizes are the providers' documented values and this card's example."
stage:
  nodes:
    app1: {at: [60, 200], kind: server, label: "app1, MTU 9001"}
    tgw: {at: [340, 200], kind: router, label: "AWS tunnel end"}
    azgw: {at: [640, 200], kind: gateway, label: "azgw, Azure end"}
    azvm: {at: [920, 200], kind: host, label: "azvm, MTU 1500"}
  links: [app1-tgw, {tgw-azgw: "1438 max"}, azgw-azvm]
tables:
  "the connection":
    columns: [setting, value]
    rows: []
simulate:
  - caption: "azvm opens the connection to app1 with MSS 1460, from its MTU of 1500. app1 answers with MSS 8961, from its 9001."
    send: [{path: [azvm, azgw, tgw, app1], label: "SYN MSS 1460", color: "#1c7ed6"}, {path: [app1, tgw, azgw, azvm], label: "SYN-ACK 8961", color: "#1c7ed6", at: 0.4}]
    tables: {"the connection": {set: [["app1 may send up to", "1460 B of data"]]}}
  - caption: "The query is small and arrives."
    send: [{path: [azvm, azgw, tgw, app1], label: "query, 200 B", color: "#e8590c"}]
  - caption: "app1's reply fills full 1500-byte packets with DF set. They don't fit the tunnel, and the AWS end sends no Fragmentation Needed back."
    send: [{path: [app1, tgw], label: "1500 B, DF", color: "#c2255c"}, {from: tgw, to: azgw, label: "1500 B", color: "#c92a2a", drop: "too big, no ICMP"}]
  - caption: "app1 retransmits the same size after its timeout, and it's dropped again. The connection is open and stuck."
    send: [{path: [app1, tgw], label: "retransmit", color: "#c2255c"}, {from: tgw, to: azgw, label: "1500 B", color: "#c92a2a", drop: "too big, no ICMP"}]
  - caption: "Now azgw clamps, as Azure's gateway does: it rewrites the MSS in both handshake packets that cross it to 1360."
    send: [{path: [azvm, azgw], label: "SYN MSS 1460", color: "#1c7ed6"}, {path: [azgw, tgw, app1], label: "SYN MSS 1360", color: "#2b8a3e", at: 0.3}]
    tables: {"the connection": {set: [["app1 may send up to", "1360 B of data"]]}}
  - caption: "app1 now sends packets of 1400 bytes, which fit inside the tunnel's 1438. The reply arrives in full: the transfer that hung now completes."
    send: [{path: [app1, tgw, azgw, azvm], label: "1400 B", color: "#c2255c"}]
```

**Predict.** With the clamp in place, a large ping with DF set (`ping -M do -s 1472`) from app1 to azvm
still fails. Why doesn't the clamp help it?

A clamp rewrites only TCP's MSS option in handshake packets. ICMP and UDP have no MSS, so a too-big
packet with DF set is still dropped, and with no "Fragmentation Needed" coming back the sender never
learns. Clamping fixes TCP; only working PMTUD or smaller packets fix the rest.

```quiz
question: "Between two clouds, SSH sessions and small API calls work, but copying a large file hangs after the first few kilobytes. What is the most likely cause?"
choices:
  - text: "Full-size packets don't fit the tunnel, and no ICMP Fragmentation Needed reaches the sender, so they are dropped silently"
    correct: true
    why: "Small packets fit and cross; full-size ones are dropped, and without the ICMP message the sender keeps resending the same size."
  - text: "The BGP session flaps whenever traffic is heavy"
    why: "A routing problem would break small and large traffic alike."
  - text: "The ASNs on the two sides are the same"
    why: "Then the BGP session wouldn't come up at all, and nothing would cross."
```

## Part 4 — Routing between clouds: who learns what

**On the AWS side.** A transit gateway sends a VPN's customer gateway, by BGP, the routes in the route table
the VPN attachment is associated with, and it can propagate the routes it learns by BGP from that VPN into
any of its route tables (AWS, *How transit gateways work*).

Put both VPNs (the data center's and Azure's) in one route table that they both use, and the transit gateway
passes routes between them: Azure learns your data center's prefix, the data center learns Azure's, and both
learn the VPC's. AWS adds that you can't filter routes on propagation, so to keep a prefix away from one
side you use separate route tables, not a filter.

**The VPC needs a static route.** A VPC route table learns routes by propagation only from a virtual
private gateway (AWS, *Manage subnet route tables*). Routes in a transit gateway don't appear there by
themselves: AWS's own example gives each VPC a route to the transit gateway by hand (AWS, *How transit
gateways work*). Forget it and app1 has no route to Azure, however healthy BGP looks.

**On the Azure side.** Every subnet gets **system routes**: its own virtual network's prefix, a default
route to the Internet, and drops for private ranges not in use. A VPN gateway adds a route to every subnet
for each prefix it learns by BGP, with the next hop "Virtual network gateway"; on equal prefixes a route you
add wins over a BGP route, which wins over a system route (Microsoft Learn, *Virtual network traffic
routing*).

Toward its peers, an Azure VPN gateway advertises its virtual network's prefixes and routes learned from its
other BGP peers, except the default route and anything that overlaps a virtual network prefix (Microsoft
Learn, *VPN Gateway FAQ*).

```show
title: "Who learns which prefix"
text: "Simulated: the AWS VPC, the data center and the Azure virtual network each announce one prefix, and the transit gateway passes them on."
simplifies: "One transit gateway route table that every attachment uses, one BGP session per side instead of two tunnels, and the VPC's route table as one table."
stage:
  nodes:
    vpc: {at: [80, 200], kind: router, label: "vpc-app 10.20/16"}
    tgw: {at: [440, 200], kind: router, label: "transit gw, tgw-rt"}
    dc: {at: [840, 60], kind: router, label: "onprem1, AS 65010"}
    azgw: {at: [840, 340], kind: gateway, label: "azgw, AS 65515"}
  links: [vpc-tgw, {tgw-dc: VPN}, {tgw-azgw: VPN}]
tables:
  "tgw-rt":
    columns: [prefix, learned from]
    rows: []
  "vpc-app route table":
    columns: [destination, target]
    rows:
      - ["10.20.0.0/16", local]
simulate:
  - caption: "The VPC attachment propagates 10.20.0.0/16 into tgw-rt; the data center announces 192.168.10.0/24 and Azure 10.30.0.0/16 over their VPNs."
    send: [{from: dc, to: tgw, label: "UPDATE 192.168.10/24", color: "#1c7ed6"}, {from: azgw, to: tgw, label: "UPDATE 10.30/16", color: "#1c7ed6", at: 0.3}]
    tables: {"tgw-rt": {set: [["10.20.0.0/16", "VPC attachment"], ["192.168.10.0/24", "data center VPN"], ["10.30.0.0/16", "Azure VPN"]]}}
  - caption: "Both VPNs use tgw-rt, so each gets every route in it: Azure hears about the VPC and the data center, the data center about the VPC and Azure."
    send: [{from: tgw, to: azgw, label: "10.20/16, 192.168.10/24", color: "#1c7ed6"}, {from: tgw, to: dc, label: "10.20/16, 10.30/16", color: "#1c7ed6", at: 0.3}]
  - caption: "app1 sends to azvm at 10.30.1.10. The VPC's route table has only its local route, so the packet goes nowhere."
    send: [{from: vpc, to: tgw, label: "to 10.30.1.10", color: "#c92a2a", drop: "no route in VPC"}]
  - caption: "A static route for 10.30.0.0/16 to the transit gateway goes into the VPC's table, and the same packet now reaches Azure."
    tables: {"vpc-app route table": {set: [["10.30.0.0/16", "transit gateway"]]}}
    send: [{path: [vpc, tgw, azgw], label: "to 10.30.1.10", color: "#e8590c"}]
```

**The planning trap: overlapping address space.** Two companies that grew apart may both have used
`10.0.0.0/16`. Routing can't tell two identical prefixes apart: a transit gateway route table holds one
best route per prefix, Azure's gateway won't advertise routes that overlap its own virtual network, and
Azure lets you link virtual networks only when their address blocks don't overlap (Microsoft Learn,
*Virtual Network FAQ*). Fixing an overlap means renumbering one side or translating addresses, both far
harder than choosing different blocks before the first VPN.

RFC 1918, which set the private ranges aside, warns about this: if two organizations using private addresses
"later wish to establish IP connectivity with each other, then there is a risk that address uniqueness would
be violated". Its advice is to choose sub-blocks at random from the reserved pool ([RFC 1918
§5](https://www.rfc-editor.org/rfc/rfc1918.html#section-5)).

The same RFC lists what the ranges buy: more address space than a company could get from the globally unique
pool ([§4](https://www.rfc-editor.org/rfc/rfc1918.html#section-4)). The price is that nothing keeps two
companies' plans apart, and an acquisition like this module's is when that price comes due.

**Predict.** Your data center can now reach Azure through AWS, because the transit gateway passes routes
between the two VPNs. Is that what you want, and how would you stop it?

Maybe not: it makes AWS the path between your own sites, with AWS's VPN limits and charges on it. Since a
transit gateway can't filter routes, you would give each VPN its own route table and propagate into each
only the prefixes it may reach.

```quiz
question: "BGP over the AWS–Azure tunnels is up, and the transit gateway's route table shows 10.30.0.0/16. app1 in the VPC still can't reach Azure. What is missing?"
choices:
  - text: "A static route in the VPC's route table sending 10.30.0.0/16 (or a wider prefix) to the transit gateway"
    correct: true
    why: "Only a virtual private gateway propagates routes into VPC route tables; a transit gateway's routes need a route you add."
  - text: "Route propagation enabled on the VPC route table for the transit gateway"
    why: "Route propagation into a VPC route table exists for a virtual private gateway only."
  - text: "A third tunnel, because two tunnels can't carry routes for three networks"
    why: "One BGP session can carry any number of prefixes; the problem is the VPC's own table."
```

## Part 5 — How fast a tunnel goes, and ECMP past it

**One tunnel has a ceiling.** A VPN tunnel is not a pipe of any size you like. AWS documents a standard
tunnel at up to 1.25 Gbps and 140,000 packets per second, and a **Large Bandwidth Tunnel** at up to 5 Gbps
and 400,000 packets per second (AWS, *Site-to-Site VPN quotas*). Large Bandwidth Tunnels exist only for
VPN connections on a transit gateway or Cloud WAN, not on a virtual private gateway, and both tunnels of a
connection must use the same size (AWS, *Tunnel options for your Site-to-Site VPN connection*).

<details class="deeper"><summary>The same limit on Google Cloud and Azure</summary>

Google
gives each Cloud VPN tunnel up to 250,000 packets per second, ingress and egress together, which it puts at
between 1 and 3 Gbps depending on packet size, and says to create more tunnels for more (Google Cloud,
*Cloud VPN overview*). On Azure the limit belongs to the gateway, not the tunnel: each gateway size has an aggregate
throughput benchmark, from 1.25 Gbps for the second-generation VpnGw2AZ to 10 Gbps for VpnGw5AZ, shared by
all tunnels that connect to an instance (Microsoft Learn, the VPN Gateway sizes page listed in Reference).

</details>

**ECMP adds tunnels together.** On a transit gateway, VPN connections with dynamic routing (BGP) can use
**equal-cost multipath (ECMP)**: a prefix learned over several tunnels can use them all at once, and the
transit gateway spreads traffic across them. AWS documents it for VPN connections on a transit gateway and
not for static routing (AWS, *Site-to-Site VPN quotas*).

Scaling past 5 Gbps works the same way, with ECMP across several connections, for example 20 Gbps from two
connections of Large Bandwidth Tunnels. A virtual private gateway has no such option: its traffic toward you
prefers one of the two tunnels (AWS, *Tunnel options*).

**But one flow takes one tunnel.** The transit gateway picks a tunnel by a hash of five fields, the
protocol, the source and destination addresses and the source and destination ports, so all packets of a
flow follow one tunnel and arrive in order. AWS's own walkthrough says it plainly: a single flow "cannot get
more than 1.25Gbps throughput", tests need several parallel streams to use several tunnels, and the far end
must hash the same way for its direction (AWS Networking blog, *Scaling VPN throughput using AWS Transit
Gateway*).

The same post notes that hashing each direction on its own makes the two halves of a flow take different
tunnels, which is fine for routers and a problem for a firewall that tracks connections per tunnel (Further
consideration 1).

**Why hash flows and not spread packets.** Sending each packet down the next tunnel in turn would use them
all evenly, so why hash? RFC 2992, an analysis of one hash-based ECMP algorithm, gives a reason: "Protocols
such as TCP perform better if the path they flow along does not change while the stream is connected" ([RFC
2992 §2.2](https://www.rfc-editor.org/rfc/rfc2992.html#section-2.2)).

The cost is the one this Part measures: no single flow can go faster than the one tunnel its hash picked.
The five fields AWS uses are the input RFC 8900 describes as a commonly deployed hash ([RFC 8900
§3.5](https://www.rfc-editor.org/rfc/rfc8900.html#section-3.5)).

```show
title: "Four tunnels, one flow at a time"
text: "Simulated: three flows from app1's VPC to Azure cross a transit gateway with ECMP over four tunnels. Each flow is hashed onto one tunnel; the total grows, a single flow doesn't."
simplifies: "Four tunnels as four links to one Azure side; the hash is shown by color, not computed. 1.25 Gbps is AWS's documented figure for a standard tunnel; Azure's gateway-size limit is left out."
stage:
  nodes:
    vpc: {at: [60, 200], kind: server, label: "vpc-app"}
    tgw: {at: [300, 200], kind: router, label: "transit gw, ECMP"}
    t1: {at: [560, 40], kind: gateway, label: "tunnel 1"}
    t2: {at: [560, 150], kind: gateway, label: "tunnel 2"}
    t3: {at: [560, 260], kind: gateway, label: "tunnel 3"}
    t4: {at: [560, 370], kind: gateway, label: "tunnel 4"}
    az: {at: [860, 200], kind: gateway, label: "Azure, 2 instances"}
  links: [vpc-tgw, tgw-t1, tgw-t2, tgw-t3, tgw-t4, t1-az, t2-az, t3-az, t4-az]
tables:
  "what each flow can get":
    columns: [flow, tunnel, "up to"]
    rows: []
simulate:
  - caption: "BGP brings 10.30.0.0/16 in over all four tunnels with equal attributes, so the transit gateway installs four next hops."
    send: [{path: [az, t1, tgw], label: "10.30/16", color: "#1c7ed6"}, {path: [az, t2, tgw], label: "10.30/16", color: "#1c7ed6", at: 0.1}, {path: [az, t3, tgw], label: "10.30/16", color: "#1c7ed6", at: 0.2}, {path: [az, t4, tgw], label: "10.30/16", color: "#1c7ed6", at: 0.3}]
  - caption: "A backup copies one large file over one TCP connection. Its five fields hash to tunnel 2, and every packet of it goes there."
    send: [{path: [vpc, tgw, t2, az], label: "backup", color: "#e8590c"}]
    tables: {"what each flow can get": {set: [["backup, 1 TCP flow", "2", "1.25 Gbps"]]}}
  - caption: "Two other flows hash to tunnels 1 and 4. The four tunnels together carry more; the backup alone is still held to one tunnel's limit."
    send: [{path: [vpc, tgw, t1, az], label: "web", color: "#c2255c"}, {path: [vpc, tgw, t4, az], label: "sync", color: "#2b8a3e", at: 0.2}]
    tables: {"what each flow can get": {set: [["web", "1", "1.25 Gbps"], ["sync", "4", "1.25 Gbps"]]}}
  - caption: "To move the backup faster, split it into parallel streams (different source ports hash apart), or use Large Bandwidth Tunnels of 5 Gbps on the transit gateway."
```

**Predict.** A team needs 3 Gbps between AWS and Azure for a nightly copy, which runs as one TCP stream.
They add a second VPN connection, so the transit gateway has four tunnels with ECMP. Does the copy get
faster?

No: four tunnels carry more in total, but the copy's one flow hashes onto one tunnel and stays at its 1.25
Gbps. The copy needs several streams, or bigger tunnels, and Azure's gateway size must allow the total too.

```quiz
question: "A transit gateway has ECMP over four standard VPN tunnels to Azure. What can one TCP connection between the clouds reach at most?"
choices:
  - text: "About one tunnel's worth, up to 1.25 Gbps: the five-field hash keeps all its packets on one tunnel"
    correct: true
    why: "ECMP spreads flows, not packets of one flow; AWS's walkthrough says a single flow can't exceed 1.25 Gbps."
  - text: "Up to 5 Gbps, because ECMP sends its packets round-robin over the four tunnels"
    why: "Round-robin would reorder a flow's packets; the transit gateway hashes each flow onto one tunnel."
  - text: "Up to 5 Gbps, but only with a virtual private gateway instead of a transit gateway"
    why: "It is the other way round: ECMP across VPN tunnels is a transit gateway feature."
```

## Part 6 — The Google Cloud side: HA VPN and Cloud Router

**Why it comes up.** AWS may just as well have to meet Google Cloud, where the pieces have different names
and different defaults. Google's VPN for this is **HA VPN**: a regional gateway with two interfaces, each
with its own external address.

Google's guide for AWS builds four tunnels: two AWS VPN connections (two customer gateways, one for each HA
VPN interface), each with its two tunnels, so interface 0 reaches AWS's first connection and interface 1 the
second. On Google's side the AWS end is one **peer VPN gateway** with four interfaces, `FOUR_IPS_REDUNDANCY`
(Google Cloud, *Connect HA VPN to AWS peer gateways*).

That topology is what earns HA VPN's 99.99% availability service level agreement; a gateway with only one
active interface has no availability SLA, and Classic VPN offers 99.9% (Google Cloud, *Cloud VPN overview*).

<details class="deeper"><summary>Cloud Router: BGP, ASNs and link-local addresses</summary>

**Cloud Router speaks BGP.** HA VPN supports only dynamic routing, and the BGP speaker is **Cloud Router**,
a managed control plane with an ASN you choose from the private ranges in Part 2 (Google Cloud, *Cloud VPN
overview*; *Create a Cloud Router*). Each tunnel gets a BGP session over link-local addresses from
`169.254.0.0/16` (Google Cloud, *Establish BGP sessions*).

With AWS, you take those addresses from AWS's downloaded configuration files and type them into the Cloud
Router's sessions (Google Cloud, *Connect HA VPN to AWS peer gateways*). There is no narrow range to respect
as there is with Azure's `169.254.21.0`–`169.254.22.255`. Google also asks for the same prefixes to be
advertised on every link, possibly with different priorities (Google Cloud, *Cloud VPN overview*).

</details>

<details class="deeper"><summary>Packet size and IKE messages on the Google side</summary>

**Packet size, again.** A Google Cloud network defaults to an MTU of 1460, not 1500 (Part 3). Cloud VPN's
gateway MTU is 1460; it clamps TCP's MSS so segments fit before encryption, and when a packet with DF set is
too big it sends "Fragmentation Needed" back, which reaches the VM only if a firewall rule lets it in. Cloud
VPN doesn't fragment after encapsulation, so Google asks the peer to fragment before encrypting and to use a
matching MTU (Google Cloud, *MTU considerations*).

**IKE messages that are too large.** One more trap is specific to AWS: AWS's default offers many transform
sets, and the resulting IKE messages are large enough to be fragmented, which Cloud VPN doesn't support, so
tunnels can fail to rekey. Google's guide says to limit the AWS side to one combination of algorithms
(Google Cloud, *Connect HA VPN to AWS peer gateways*).

</details>

```show
title: "HA VPN to AWS: two interfaces, four tunnels"
text: "Simulated: Google's HA VPN gateway brings up four tunnels to two AWS VPN connections, and Cloud Router opens a BGP session in each."
simplifies: "Each AWS VPN connection is one node with its two tunnels as two links; Cloud Router is drawn inside the HA VPN gateway. IKE is one step."
stage:
  nodes:
    tgw: {at: [80, 200], kind: router, label: "AWS transit gw"}
    vpnA: {at: [340, 80], kind: gateway, label: "AWS VPN conn. A"}
    vpnB: {at: [340, 320], kind: gateway, label: "AWS VPN conn. B"}
    if0: {at: [640, 80], kind: gateway, label: "HA VPN interface 0"}
    if1: {at: [640, 320], kind: gateway, label: "HA VPN interface 1"}
    cr: {at: [900, 200], kind: router, label: "Cloud Router"}
  links: [tgw-vpnA, tgw-vpnB, {vpnA-if0: "A1, A2"}, {vpnB-if1: "B1, B2"}, if0-cr, if1-cr]
tables:
  "tunnels and the SLA":
    columns: [interface, to AWS, tunnels]
    rows: []
simulate:
  - caption: "Interface 0 has its own external address. AWS knows it as customer gateway 1, and VPN connection A gives it two tunnels."
    send: [{path: [if0, vpnA], label: "IKEv2 x2", color: "#1c7ed6"}]
    tables: {"tunnels and the SLA": {set: [["0", "connection A", "2"]]}}
  - caption: "Interface 1 is customer gateway 2, with VPN connection B and two more tunnels: four in all, which is what the 99.99% SLA asks for."
    send: [{path: [if1, vpnB], label: "IKEv2 x2", color: "#1c7ed6"}]
    tables: {"tunnels and the SLA": {set: [["1", "connection B", "2"]]}}
  - caption: "Cloud Router runs one BGP session per tunnel, on the link-local addresses from AWS's configuration files, and announces the same prefixes on all four."
    send: [{path: [cr, if0, vpnA, tgw], label: "OPEN, UPDATE", color: "#2b8a3e"}, {path: [cr, if1, vpnB, tgw], label: "OPEN, UPDATE", color: "#2b8a3e", at: 0.3}]
  - caption: "If interface 0 or connection A fails, two tunnels and their sessions remain, through the other interface and the other connection."
    send: [{path: [cr, if1, vpnB, tgw], label: "traffic", color: "#e8590c"}, {from: if0, to: vpnA, label: "down", color: "#c92a2a", drop: "interface 0 lost"}]
```

**Predict.** To save money, a team builds HA VPN to AWS with one AWS VPN connection, two tunnels, both on
HA VPN interface 0. Does it work, and what have they given up?

It works: two tunnels and two BGP sessions carry traffic. But interface 1 is unused, so the gateway has only
one active interface, and Google gives that topology no availability SLA; the four-tunnel design over both
interfaces is the one with 99.99%.

```quiz
question: "What does Google's guide build to join an HA VPN gateway to AWS with the 99.99% SLA?"
choices:
  - text: "Four tunnels: two AWS VPN connections, one per HA VPN interface, with two tunnels each, and a BGP session from Cloud Router in every tunnel"
    correct: true
    why: "Each HA VPN interface is a customer gateway to AWS; two connections of two tunnels give four, across both interfaces."
  - text: "Two tunnels from interface 0 to one AWS VPN connection, with static routes"
    why: "HA VPN supports only dynamic routing, and one active interface carries no availability SLA."
  - text: "One tunnel per AWS Availability Zone, with BGP addresses from 169.254.21.0 to 169.254.22.255"
    why: "That range is Azure's restriction; with Google, the link-local addresses come from AWS's configuration files."
```

## Part 7 — What this module builds, and where the model stops

**The AWS side through the API.** As in `cloud-hybrid`, you write OpenTofu with the real AWS provider,
and a mock of AWS in the lab, moto, stores what you create. The lab's reconciler, `cloudsync`, reads those
objects and builds the Linux networking and FRR routing that move packets: `vpc-app` (`10.20.0.0/16`) with `app1` at
`10.20.1.10` and an interface MTU of 9001, and a transit gateway on node `hub` (AS 64512, route table
`tgw-rt`). The data center from `cloud-hybrid` (`onprem1`, AS 65010, office network `192.168.10.0/24`) is already
joined to it by a VPN when the labs start.

**The Azure side by hand.** moto mocks only AWS, so the Azure side is built in FRR and Linux and labeled
that way. Node `azgw` plays the hub virtual network `vnet-hub` (`10.30.0.0/16`) and instance 0 of its
active-active VPN gateway: AS 65515, public address `192.0.2.10`, link-local BGP addresses `169.254.21.2`
and `169.254.22.2`. `azvm` at `10.30.1.10` has an MTU of 1500. You configure `azgw` with strongSwan (for
IPsec) and FRR (for BGP) the way Azure would behave, which is also how you learn what Azure does for you.

**The labs, in order.**

- `cloud-multicloud-net-cloud-to-cloud`: your OpenTofu creates a customer gateway for `192.0.2.10` and a VPN
  connection whose two tunnels use the inside `/30`s from Microsoft's tutorial, and you bring up both
  tunnels and BGP on `azgw`.
- `cloud-multicloud-net-mtu-path`: large transfers from app1 to azvm hang, and you build Azure's clamp on
  `azgw` and compare runs before and after.
- `cloud-multicloud-net-as-code`: the AWS side becomes OpenTofu modules per environment with remote state in
  a bucket on the mock API; a change made by hand in a console-like tool is the drift `tofu plan` finds.
- `cloud-multicloud-net-cloud-dns`: joins the clouds' DNS and ends the unplanned transit.
- `cloud-multicloud-troubleshooting`: ends the module: an Azure app can't reach an AWS database by name.

```show
title: "Where each piece of the multicloud lab comes from"
text: "Simulated: the start of a multicloud lab, piece by piece: what your code creates, what cloudsync builds, what the lab built for Azure, and what you configure."
simplifies: "One VPN connection with its two tunnels as one link; moto and cloudsync are one node; the data center's VPN is already up and shown as one link."
stage:
  nodes:
    ctl: {at: [60, 60], icon: "⌨", label: "ctl: tofu apply"}
    api: {at: [360, 60], kind: cloud, label: "api: moto + cloudsync"}
    hub: {at: [360, 260], kind: router, label: "hub: transit gateway"}
    app1: {at: [60, 260], kind: server, label: "app1 10.20.1.10"}
    onprem1: {at: [360, 420], kind: router, label: "onprem1 (data center)"}
    azgw: {at: [700, 260], kind: gateway, label: "azgw, built by hand"}
    azvm: {at: [940, 260], kind: host, label: "azvm 10.30.1.10"}
  links: [ctl-api, api-hub, app1-hub, hub-onprem1, {hub-azgw: "2 tunnels"}, azgw-azvm]
tables:
  "who made it":
    columns: [piece, made by]
    rows: []
simulate:
  - caption: "Your tofu apply creates the customer gateway for Azure's address and the VPN connection. moto stores them and moves no packets."
    send: [{from: ctl, to: api, label: "CreateVpnConnection", color: "#1c7ed6"}]
    tables: {"who made it": {set: [["customer gateway, VPN connection", "your OpenTofu, stored by moto"]]}}
  - caption: "cloudsync reads them and builds AWS's two tunnel ends on hub, with the inside /30s from Microsoft's ranges."
    send: [{from: api, to: hub, label: "desired state", color: "#2b8a3e"}]
    tables: {"who made it": {set: [["AWS tunnel ends on hub", "cloudsync"]]}}
  - caption: "azgw and azvm exist from the lab's start: Azure has no mock here, so the lab built them in FRR and Linux, with no clamp yet."
    tables: {"who made it": {set: [["Azure hub and VM", "the lab, by hand"]]}}
  - caption: "You configure azgw's tunnels and BGP. Routes cross, and app1 reaches azvm; the data center's VPN on hub was there all along."
    send: [{from: azgw, to: hub, label: "IKE, BGP", color: "#1c7ed6"}, {path: [app1, hub, azgw, azvm], label: "to 10.30.1.10", color: "#e8590c", at: 0.4}]
    tables: {"who made it": {set: [["azgw tunnels and BGP", "you, in strongSwan and FRR"]]}}
```

```mermaid
flowchart TD
  T["your OpenTofu"] -->|"customer gateway,<br/>VPN connection"| M["moto: stores them"]
  M --> S["cloudsync"]
  S -->|"strongSwan + FRR"| H["hub: AWS tunnel ends"]
  L["the lab itself"] -->|"no Azure API: built at start"| A["azgw, azvm"]
  Y["you"] -->|"tunnels, BGP, clamp"| A
```

**The real cloud against what we built.**

| | Real AWS and Azure | This module |
|---|---|---|
| Azure gateway | active-active, two instances, four tunnels to two AWS VPN connections | instance 0 only: one AWS VPN connection, two tunnels, on `azgw` |
| Azure's MSS clamp | done by the gateway itself, 1360 bytes for IPv4 | built by you on `azgw` in `mtu-path` |
| Transit gateway clamp | AWS says it clamps the MSS of all packets | `cloudsync`'s hub doesn't clamp, which is why the black hole shows |
| Azure's routes | system routes and gateway routes in every subnet | `azgw`'s own routing table |
| DNS | each cloud's resolver | Azure's resolver built by hand in the DNS and troubleshooting labs; the VPC's resolver built by the reconciler in the DNS lab |
| Latency, prices, quotas | real distances, egress charges, limits | not modeled |

**Predict.** In `mtu-path`, a classmate says "the real Azure gateway would never have this problem". Are
they right, and what does the lab teach anyway?

They are right for TCP: Azure clamps both directions by itself. The lab shows what that clamp prevents,
so that you recognize the black hole on the next router that doesn't do it for you.

```quiz
question: "In this module's labs, which side of the cloud-to-cloud VPN does your OpenTofu create?"
choices:
  - text: "The AWS side: the customer gateway and the VPN connection; the Azure side is built and configured in FRR and Linux"
    correct: true
    why: "moto mocks only AWS, so the Azure gateway is a hand-built node the workbook labels as such."
  - text: "Both sides, through moto's Azure API"
    why: "moto is an AWS mock; there is no Azure API in the lab."
  - text: "Neither: the tunnels are fixed in the topology"
    why: "Your OpenTofu creates the AWS objects, and cloudsync builds the AWS tunnel ends from them."
```

## One problem, three clouds

| What it does | AWS | Azure | Google Cloud |
|---|---|---|---|
| VPN gateway | virtual private gateway or transit gateway | VPN gateway, active-passive or active-active | HA VPN gateway, two interfaces |
| Provider-side ASN | 64512 by default (both gateways) | 65515 by default; reserves 65515, 65517–65520 | Cloud Router: any private ASN you choose (16550 for Partner Interconnect) |
| BGP addresses in tunnels | a `/30` from `169.254.0.0/16`; AWS takes the first | APIPA `169.254.21.0`–`169.254.22.255`; takes the second with AWS | link-local from `169.254.0.0/16`; with AWS, the addresses in AWS's files |
| VM or network MTU | 1500 for every instance, 9001 jumbo inside a VPC | 1500 default; more only inside the virtual network | 1460 default network MTU, 1300–8896 |
| VPN MTU | 1446 max (MSS 1406), less by algorithm; no PMTUD | (not stated) | gateway MTU 1460 |
| TCP clamp | transit gateway clamps all packets (value not stated) | gateway clamps both ways: 1360 (IPv4), 1340 (IPv6) | Cloud VPN clamps (value not stated) |
| Tells the sender "too big" | transit gateway only for VPC and Connect attachments | (not stated) | yes, when DF is set |
| Tunnels in the full design | two per VPN connection, two connections | active-active: four, to two AWS connections | HA VPN: four to AWS, for the 99.99% SLA |
| Throughput | 1.25 Gbps per standard tunnel, 5 Gbps per Large Bandwidth Tunnel; ECMP on a transit gateway | aggregate per gateway size, 1.25 to 10 Gbps for the second-generation zone-redundant sizes | 250,000 packets per second per tunnel, about 1 to 3 Gbps; more tunnels |
| Managed link to other clouds | AWS Interconnect – multicloud | (not covered here) | Cross-Cloud Interconnect |

## Security lens

- **The keys.** Each tunnel has its own pre-shared key, typed into both consoles. Generate them, keep them
  in a secret store, and rotate them; a key pasted into a ticket is a key someone else has.
- **What each side may announce.** Over BGP, Azure could announce a more specific route than your data
  center's and pull its traffic into Azure. Azure drops a session that sends it more than 4,000 prefixes
  (Microsoft Learn, *VPN Gateway FAQ*), and AWS caps a transit gateway VPN at 1,000 learned routes (AWS,
  *Site-to-Site VPN quotas*): limits, not filters. Filter on the routers you run, and separate route
  tables where you can't.
- **The exposed end.** A gateway you run answers IKE on a public address. Allow UDP 500 and 4500 and ESP
  (Encapsulating Security Payload) only from the other cloud's tunnel addresses.
- **Private isn't encrypted.** A colocation router's circuits carry traffic unencrypted by default.
  Where policy says traffic between sites must be encrypted, run IPsec over the circuits too; the managed
  interconnects that use MACsec say so on their pages.
- **ICMP is not the enemy.** Blocking every ICMP message breaks PMTUD. Allow "Fragmentation Needed" and
  "Packet Too Big" from inside your own networks.

## Further consideration

1. The full Azure design has four tunnels across two AWS VPN connections. Azure doesn't guarantee that a
   flow returns on the tunnel it left on (Microsoft Learn, *VPN Gateway FAQ*). What breaks if a firewall
   in either cloud tracks connections per tunnel, and where would you put it instead?
2. Should traffic between your data center and Azure be allowed to transit AWS once both are joined to
   the transit gateway? Sketch the route tables that allow it and the ones that don't.
3. You move a database from AWS to Azure and its clients' packets now cross the tunnel at 9001 bytes from
   the AWS side. Which of the three providers' behaviors from Part 3 protect TCP, and which traffic is
   still exposed?
4. When does a managed interconnect beat a direct VPN for two clouds, and what do you give up in control
   when the provider runs the BGP sessions for you?

## Background

**Private AS numbers.** In March 1996, RFC 1930 (J. Hawkinson and T. Bates) recorded that the Internet
Assigned Numbers Authority (IANA) had reserved 64512 through 65535 "for private use (not to be advertised on
the global Internet)" ([RFC 1930 §10](https://www.rfc-editor.org/rfc/rfc1930.html#section-10)).

By 2013 the block of 1023 was too small: BGP had spread to new uses "such as data center networks".
Four-octet AS numbers had made the whole space far larger, and the old block couldn't be renumbered, because
nobody registers private numbers. So RFC 6996 (J. Mitchell, Microsoft, July 2013) kept 64512–65534 and added
4200000000–4294967294 ([RFC 6996 §1, §5](https://www.rfc-editor.org/rfc/rfc6996.html#section-5)).

**Link-local addresses.** The 169.254.0.0/16 block comes from RFC 3927 (S. Cheshire, Apple Computer; B.
Aboba, Microsoft; E. Guttman, Sun Microsystems; May 2005). Its opening example is two people with laptops
who meet and want to exchange files without configuring static addresses or setting up a Dynamic Host
Configuration Protocol (DHCP) server ([RFC 3927 §1](https://www.rfc-editor.org/rfc/rfc3927.html#section-1)).

**Private address space.** RFC 1918, whose warning Part 4 quotes, is by Y. Rekhter, B. Moskowitz, D.
Karrenberg, G. J. de Groot and E. Lear, February 1996.

**Path MTU Discovery and the black hole.** PMTUD itself dates from RFC 1191 (J. Mogul, Digital Equipment
Corporation, and S. Deering, Stanford University, November 1990). Before it, a host sending off its own
network used the lesser of 576 bytes and its first hop's MTU, which RFC 1191 says wastes Internet resources
on the many paths that carry more. For the case against simply letting routers fragment, the RFC points to
Kent and Mogul's 1987 paper *Fragmentation Considered Harmful* ([RFC 1191
§1](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)).

The weak spot showed within a decade. RFC 2923 (K. Lahey, dotRocket, September 2000) lists routers that fail
to send the ICMP message and firewalls "misconfigured to suppress all ICMP messages". It describes the
symptom this module builds: pings and interactive sessions work, while bulk transfers fail with the first
large packet ([RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html#section-2)). The name "black
hole", it notes, had already been in use for many years.

**The MSS option and its clamp.** The MSS option is old: RFC 879 (J. Postel) dates from November 1983. RFC
4459, which describes clamping, is by P. Savola, April 2006.

**Hash-based ECMP.** RFC 2992, the analysis Part 5 quotes, is by C. Hopps, NextHop Technologies, November
2000.

## Summary

- Two clouds can be joined by a VPN between their gateways, by a hairpin through your data center, or by
  your own router in a colocation facility with a private circuit to each cloud. The three differ in what
  the traffic crosses and in what you must order and run.
- Neither end of a cloud-to-cloud VPN is yours to log in to, so ASNs, inside addresses and keys must match
  through the settings each provider publishes.
- AWS defaults to ASN 64512 and Azure to 65515. The two sides must differ, and AWS's side must avoid the
  ASNs Azure reserves.
- Azure accepts BGP addresses for VPN only from 169.254.21.0 to 169.254.22.255, and only an active-active
  gateway can hold the two that one AWS VPN connection needs.
- Small packets cross a tunnel and full-size ones may not. When no "Fragmentation Needed" message reaches
  the sender, large transfers hang; an MSS clamp on the path fixes that for TCP only.
- A transit gateway passes routes between all VPNs that share one of its route tables, but it puts no route
  into a VPC's route table: that route is a static one you add.
- ECMP adds up the capacity of several tunnels for many flows. One flow stays on one tunnel and is held to
  that tunnel's limit.
- Google's HA VPN reaches AWS with four tunnels over two interfaces, with a Cloud Router BGP session in
  each, and that topology is what its 99.99% SLA requires.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Provider gateway | the VPN endpoint a cloud runs for you, configured only through its API and console | Concepts for this lesson |
| Link-local address | an address from 169.254.0.0/16, valid on one link and never routed; Microsoft calls it APIPA | Concepts for this lesson |
| Active-active gateway | a provider gateway of two instances that both carry tunnels, each with its own public address | Concepts for this lesson |
| Hairpin | traffic between two clouds that goes in and out of your data center | Part 1 — Three ways to join two clouds |
| Colocation facility | a building where many networks rent space and cable to each other | Part 1 — Three ways to join two clouds |
| MTU | the largest packet a link carries | Concepts for this lesson |
| MSS | the largest TCP payload a host will accept, announced in its first packet | Concepts for this lesson |
| Path MTU Discovery | a sender lowers its packet size when a router reports that a packet with DF set was too big | Part 3 — Packet size across clouds |
| Black hole | full-size packets are dropped, the sender is never told, and the transfer stalls | Part 3 — Packet size across clouds |
| MSS clamping | a router on the path rewrites the MSS in each TCP handshake to a value that fits | Part 3 — Packet size across clouds |
| ECMP | a prefix learned over several tunnels uses them all, with each flow hashed onto one | Part 5 — How fast a tunnel goes, and ECMP past it |
| Cloud Router | Google's managed BGP speaker, with an ASN you choose from the private ranges | Part 6 — The Google Cloud side: HA VPN and Cloud Router |

## Check your understanding

1. Name the three ways to join two clouds and one cost each one puts on you.

   <details class="deeper"><summary>Answer</summary>

   A direct VPN: Internet path and tunnel limits. Through the data center: your links carry every byte
   twice and every round trip gets longer. A colocation router: you order, pay for and run the router and
   two circuits.

   </details>

2. Why must an Azure VPN gateway be active-active to peer with both tunnels of one AWS VPN connection?

   <details class="deeper"><summary>Answer</summary>

   The two tunnels have different inside `/30`s, so Azure needs two link-local BGP addresses, and an
   active-passive gateway supports only one custom APIPA address.

   </details>

3. Which ASNs must the AWS side avoid when it peers with Azure?

   <details class="deeper"><summary>Answer</summary>

   Azure's reserved ones: 65515, 65517–65520, and the public 8074, 8075 and 12076. AWS's default 64512 is
   fine as long as Azure doesn't use it.

   </details>

4. A transfer between the clouds hangs after the first packets while pings work. What do you check
   first, and what fixes it for TCP?

   <details class="deeper"><summary>Answer</summary>

   Whether full-size packets fit the tunnel and whether ICMP "Fragmentation Needed" reaches the sender.
   An MSS clamp on a router in the path fixes TCP.

   </details>

5. BGP is up and the transit gateway knows the Azure prefix. Where else must the route exist before a VM
   in the VPC can reach Azure?

   <details class="deeper"><summary>Answer</summary>

   In the VPC's route table, as a static route to the transit gateway.

   </details>

6. A transit gateway has ECMP over four VPN tunnels. Why does one large copy still run at no more than one
   tunnel's speed?

   <details class="deeper"><summary>Answer</summary>

   The transit gateway hashes each flow's five fields onto one tunnel, so every packet of that flow takes
   the same one, up to 1.25 Gbps for a standard tunnel. ECMP adds up many flows, not one.

   </details>

7. How many tunnels does Google's HA VPN guide build to AWS, and why that many?

   <details class="deeper"><summary>Answer</summary>

   Four: two AWS VPN connections, one per HA VPN interface, with two tunnels each. Using both interfaces is
   what the 99.99% SLA needs.

   </details>

## Where you'll see this

- `cloud-multicloud-net-cloud-to-cloud`: the AWS VPN connection to Azure's address, two tunnels and BGP
  on `azgw`, and who learns which prefixes.
- `cloud-multicloud-net-mtu-path`: the black hole between app1 and azvm, and the clamp that ends it.
- `cloud-multicloud-net-as-code`: the AWS side as OpenTofu modules with remote state, and a drift found
  by `tofu plan`.
- `cloud-multicloud-net-cloud-dns`: DNS between the clouds, and a route table per VPN.
- `cloud-multicloud-troubleshooting`: an Azure app that can't reach an AWS database by name.
- `tcp-segments-latency-pmtud` and `tcp-segments-latency-mss-clamping`: PMTUD and clamping on their own.

## Reference

- [Microsoft Learn, *Configure a BGP-enabled connection between Azure and AWS*](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-howto-aws-bgp): APIPA range `169.254.21.0`–`169.254.22.255`, AWS first address and Azure second, one custom APIPA on active-passive, the four-tunnel design and its addresses (Parts 1, 2)
- [RFC 1930](https://www.rfc-editor.org/rfc/rfc1930.html) (J. Hawkinson, T. Bates, March 1996), §10: IANA's original private-use block, 64512 through 65535 (Background)
- [RFC 6996](https://www.rfc-editor.org/rfc/rfc6996.html) (J. Mitchell, July 2013), §1, §4, §5: why the private block grew, the two private-use ranges, removing private ASNs before the global Internet (Part 2, Background)
- [RFC 3927](https://www.rfc-editor.org/rfc/rfc3927.html) (S. Cheshire, B. Aboba, E. Guttman, May 2005), §1, §2.7: what IPv4 link-local addresses were designed for, and that they are never forwarded (Part 2, Background)
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html) (J. Mogul, S. Deering, November 1990), §1: PMTUD, the 576-byte practice before it, the pointer to Kent and Mogul's *Fragmentation Considered Harmful* (SIGCOMM '87 workshop, August 1987) (Background)
- [RFC 2923](https://www.rfc-editor.org/rfc/rfc2923.html) (K. Lahey, September 2000), §2.1: the PMTUD black hole, its causes and symptoms (Part 3, Background)
- [RFC 4821](https://www.rfc-editor.org/rfc/rfc4821.html) (M. Mathis, J. Heffner, March 2007), §1: PLPMTUD, probing without ICMP (Part 3)
- [RFC 8900](https://www.rfc-editor.org/rfc/rfc8900.html) (R. Bonica et al., September 2020), §3.5, §3.8, §4.1: fragments and ECMP hashing, unreliable Packet Too Big delivery, TCP's ways around fragmentation (Parts 3, 5)
- [RFC 879](https://www.rfc-editor.org/rfc/rfc879.html) (J. Postel, November 1983), §3: the MSS option as an announcement, independent in each direction (Part 3)
- [RFC 4459](https://www.rfc-editor.org/rfc/rfc4459.html) (P. Savola, April 2006), §3.2: MSS clamping as a "hack", its limits (Part 3)
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html) (Y. Rekhter et al., February 1996), §4, §5: what private address space buys, and the risk when two organizations using it connect (Part 4)
- [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992.html) (C. Hopps, November 2000), §2.2: why ECMP keeps a flow on one path (Part 5)
- [RFC 4303](https://www.rfc-editor.org/rfc/rfc4303.html), [RFC 3602](https://www.rfc-editor.org/rfc/rfc3602.html), [RFC 4868](https://www.rfc-editor.org/rfc/rfc4868.html), [RFC 4106](https://www.rfc-editor.org/rfc/rfc4106.html): ESP's header, padding and trailer, AES-CBC's 16-byte vector, HMAC-SHA-256-128's 16-byte check value, AES-GCM's 8-byte vector and minimal padding (Part 3)
- [Microsoft Learn, *Azure VPN Gateway FAQ*](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-vpn-faq): default ASN 65515, reserved and usable ASNs, what the gateway advertises, 4,000-prefix limit, no symmetric routing guarantee in active-active (Parts 2, 4, Security lens)
- [Microsoft Learn, *About VPN devices and IPsec/IKE parameters*](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-about-vpn-devices): bidirectional MSS clamp, 1360 / 1340 over the Internet, 1250 over ExpressRoute (Part 3)
- [Microsoft Learn, *TCP/IP performance tuning for Azure VMs*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-tcpip-performance-tuning): default VM MTU 1500, blocked ICMP makes the sender retransmit (Part 3)
- [Microsoft Learn, *Configure MTU for virtual machines in Azure*](https://learn.microsoft.com/en-us/azure/virtual-network/how-to-virtual-machine-mtu): larger MTU only inside the virtual network, not through gateways (Part 3)
- [Microsoft Learn, *Virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview): system routes, gateway routes, route priority (Part 4)
- [Microsoft Learn, *Azure Virtual Network FAQ*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-faq): non-overlapping address blocks to link virtual networks (Part 4)
- [Microsoft Learn, *About gateway SKUs*](https://learn.microsoft.com/en-us/azure/vpn-gateway/about-gateway-skus): aggregate throughput benchmarks per gateway size, shared by the tunnels of an instance (Part 5)
- [Microsoft Learn, *ExpressRoute connectivity models*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-connectivity-models): CloudExchange colocation (Part 1)
- [AWS, *How AWS Site-to-Site VPN works*](https://docs.aws.amazon.com/vpn/latest/s2svpn/how_it_works.html): virtual private gateway default ASN 64512, not changeable (Part 2)
- [AWS, *TransitGatewayRequestOptions*](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_TransitGatewayRequestOptions.html): transit gateway ASN default 64512 and ranges (Part 2)
- [AWS, *Create a transit gateway*](https://docs.aws.amazon.com/vpc/latest/tgw/create-tgw.html): ASN ranges, ECMP needs dynamic routing (Part 2)
- [AWS, *Network MTU for your EC2 instance*](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/network_mtu.html): 9001 jumbo frames, 1500 over internet gateways and VPN, ICMP and security groups (Part 3)
- [AWS, *Transit gateway quotas*](https://docs.aws.amazon.com/vpc/latest/tgw/transit-gateway-quotas.html): MTU 8500 and 1500 over VPN, MSS clamping, PMTUD only on VPC and Connect attachments (Part 3)
- [AWS, *Connect attachments and Connect peers*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-connect.html): what a Connect attachment joins (Part 3)
- [AWS, *Site-to-Site VPN quotas*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-limits.html): MTU 1446 and MSS 1406, no Path MTU Discovery, 1,000 routes from a customer gateway on a transit gateway, 1.25 Gbps and 5 Gbps per tunnel, ECMP on a transit gateway with dynamic routing (Parts 3, 5, Security lens)
- [AWS, *Best practices for your customer gateway device*](https://docs.aws.amazon.com/vpn/latest/s2svpn/cgw-best-practice.html): MTU and MSS by algorithm, 1446 for AES-GCM and 1438 for AES-CBC with SHA2-256 without NAT traversal (Part 3)
- [AWS, *Tunnel options for your Site-to-Site VPN connection*](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPNTunnels.html): standard and Large Bandwidth Tunnels, transit gateway or Cloud WAN only, scaling past 5 Gbps with ECMP, one preferred tunnel toward you (Part 5)
- [AWS Networking blog, *Scaling VPN throughput using AWS Transit Gateway*](https://aws.amazon.com/blogs/networking-and-content-delivery/scaling-vpn-throughput-using-aws-transit-gateway/): ECMP's five-field hash, one flow on one tunnel, the customer gateway hashing too, asymmetric paths (Part 5)
- [AWS, *How transit gateways work*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): propagation, routes advertised to a customer gateway, no filtering, a VPC route to the transit gateway (Part 4)
- [AWS, *Manage subnet route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/WorkWithRouteTables.html): route propagation from a virtual private gateway only (Part 4)
- [AWS, *What is Direct Connect?*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/Welcome.html): colocated at a Direct Connect location (Part 1)
- [AWS, *What is AWS Interconnect?*](https://docs.aws.amazon.com/interconnect/latest/userguide/what-is.html): multicloud interconnect, Direct Connect gateway attach point, four connections, MACsec (Part 1)
- [Google Cloud, *Connect HA VPN to AWS peer gateways*](https://docs.cloud.google.com/network-connectivity/docs/vpn/how-to/connect-ha-vpn-aws-peer-gateway): four tunnels for the 99.99% SLA, two interfaces and two AWS connections, `FOUR_IPS_REDUNDANCY`, BGP addresses from AWS's files, one transform set against IKE fragmentation (Parts 1, 6)
- [Google Cloud, *Cloud VPN overview*](https://docs.cloud.google.com/network-connectivity/docs/vpn/concepts/overview): HA VPN 99.99% and Classic VPN 99.9%, no SLA with one active interface, dynamic routing only, 250,000 packets per second per tunnel, the same prefixes on all links (Parts 5, 6)
- [Google Cloud, *Establish BGP sessions*](https://docs.cloud.google.com/network-connectivity/docs/router/how-to/configuring-bgp): link-local `169.254.0.0/16` BGP addresses for HA VPN (Part 6)
- [Google Cloud, *Cross-Cloud Interconnect overview*](https://docs.cloud.google.com/network-connectivity/docs/interconnect/concepts/cci-overview): dedicated connections to other clouds (Part 1)
- [Google Cloud, *Partner Cross-Cloud Interconnect for AWS*](https://docs.cloud.google.com/network-connectivity/docs/interconnect/concepts/partner-cci-for-aws-overview): the managed variant (Part 1)
- [Google Cloud, *Create a Cloud Router*](https://docs.cloud.google.com/network-connectivity/docs/router/how-to/creating-routers): private ASN ranges, 16550 for Partner Interconnect (Part 2)
- [Google Cloud, *Maximum transmission unit*](https://docs.cloud.google.com/vpc/docs/mtu): default 1460, range 1300–8896 (Part 3)
- [Google Cloud, *MTU considerations* for Cloud VPN](https://docs.cloud.google.com/network-connectivity/docs/vpn/concepts/mtu-considerations): gateway MTU 1460, MSS clamping, Fragmentation Needed when DF is set, no fragmentation after encapsulation (Parts 3, 6)
