# Private circuits on the wire: VLANs, BGP settings and route priority

## Before you start

`cloud-hybrid-primer` introduced the pieces: a Direct Connect connection is a cable, and each virtual
interface (VIF) on it is one link to a Virtual Private Cloud (VPC), a transit gateway or AWS's public
services. This reading looks at a VIF the way your router sees it. It assumes:

- `switching-vlans`: the IEEE 802.1Q tag in an Ethernet frame, and trunk ports.
- `inet-session-hardening`: a TCP MD5 signature on a Border Gateway Protocol (BGP) session, and prefix
  limits.
- `routing-bfd`: Bidirectional Forwarding Detection (BFD), the fast "are you still there?" check under a
  routing session.
- `bgp-policy-communities` and `inet-multihoming-te`: communities, local preference and the other tools
  that steer traffic between two links.

## The big picture

On a private circuit, almost nothing is up to you except your own router. The provider fixes the encapsulation
(802.1Q, one tag per VIF), runs BGP from its side with settings it documents, and decides with its own
documented rules which of your routes it uses. Your job is to configure your side so it matches, and to
use the few levers the provider gives you to steer traffic. This reading covers four of those facts, one per
Part: what the frame looks like, what the session must have, how you tell AWS which circuit to prefer, and
which route wins when a VPN offers the same prefix. A fifth Part covers the limit that brings a session down, and
what the cloud announces to you in return; a sixth, how many circuits it takes to survive a failure, and how to
encrypt what crosses them.

```show
title: "Your router's view of a private circuit"
text: "Simulated: a customer router with one physical port to AWS, carrying two VIFs. Each VIF is a VLAN, an address and a BGP session."
simplifies: "One connection, two VIFs, and AWS's side is one router. VLANs and addresses are this card's examples, not values AWS assigns."
stage:
  nodes:
    cr: {at: [120, 200], kind: router, label: "customer router"}
    aws: {at: [520, 200], kind: router, label: "AWS router"}
    vpc: {at: [880, 60], kind: cloud, label: "VPC (private VIF)"}
    tgw: {at: [880, 340], kind: router, label: "transit gateway"}
  links: [{cr-aws: eth1}, aws-vpc, aws-tgw]
tables:
  "customer router: eth1":
    columns: [subinterface, VLAN, "BGP session"]
    rows: []
simulate:
  - caption: "The physical port eth1 carries no address of its own. Each VIF gets a VLAN subinterface on it."
    tables: {"customer router: eth1": {set: [[eth1.101, "101", "-"], [eth1.102, "102", "-"]]}}
  - caption: "On each subinterface, an address from that VIF's /30 and a BGP session with AWS, signed with that VIF's MD5 key."
    send: [{from: cr, to: aws, label: "OPEN on 101", color: "#1c7ed6"}, {from: cr, to: aws, label: "OPEN on 102", color: "#1c7ed6", at: 0.4}]
    tables: {"customer router: eth1": {set: [[eth1.101, "101", Established], [eth1.102, "102", Established]]}}
  - caption: "Traffic for the VPC leaves on eth1.101 and traffic for the transit gateway on eth1.102: the route your router chose decides the subinterface, and the subinterface decides the tag."
    send: [{path: [cr, aws, vpc], label: "VLAN 101", color: "#e8590c"}, {path: [cr, aws, tgw], label: "VLAN 102", color: "#e8590c", at: 0.4}]
```

## Concepts for this lesson

- **Subinterface.** A logical interface on top of a physical one, which sends and receives only frames with
  one VLAN tag. In Linux it is a device of type `vlan`, named by convention `eth1.101`. Each has its own
  address, routes and BGP sessions, as if it were its own port.
- **TCP MD5 signature.** An option in every TCP segment of a session that carries a hash of the segment and
  a shared key (Message Digest 5 (MD5), RFC 2385). A segment with a missing or wrong signature is dropped
  before BGP sees it, so a wrong key looks like a session that never comes up.
- **BFD.** A protocol that sends small packets between two routers many times a second and declares the
  path down after a set number go missing (RFC 5880). BGP, told by BFD, then drops the session at once
  instead of waiting for its hold timer.
- **Community.** A tag on a BGP route, written `ASN:value`. A provider can publish what certain
  communities mean to it, which turns them into a remote control: you tag a route, and the provider's
  routers treat it as documented.
- **Local preference.** A BGP attribute that ranks routes to the same prefix inside one network; higher is
  preferred, and it is compared before AS path length. Over a circuit, it is AWS's local preference you
  want to influence, which you can't set directly; the communities are how you ask.
- **Route priority.** The order a cloud router uses to choose between routes to the same destination from
  different sources (a VPC, a circuit, a VPN, a static entry). Each provider documents its own.

## Part 1 — A virtual interface on the wire

**Why a tag.** A Direct Connect connection is one physical Ethernet port at each end. You want several
separate links over it: one to a VPC, one to a transit gateway, perhaps one to public services. Each needs
its own addresses and its own BGP session, so frames for one must never be mistaken for another. 802.1Q
solves exactly this, and AWS requires it across the whole connection, including any device between you
and AWS (AWS, *What is Direct Connect?*).

**How it looks.** Every frame on the connection carries a 4-byte 802.1Q tag after the source address. Its
12-bit VLAN identifier is the VIF's tag, which you chose from 1 to 4094 when you created the VIF; it is
unique on the connection and can't be changed afterwards (AWS, *Direct Connect virtual interfaces*).

| Field, in wire order | Bytes | Value on VIF 101 |
|---|---|---|
| destination address | 6 | the other end's MAC address |
| source address | 6 | the sender's MAC address |
| 802.1Q tag: type `0x8100`, priority, VLAN id | 4 | VLAN 101 |
| EtherType | 2 | `0x0800` (IPv4) |
| IP packet | up to the VIF's MTU | your traffic, or BGP on TCP port 179 |
| frame check sequence (FCS) | 4 | |

AWS documents the frame size this produces: 1522 bytes at the default MTU of 1500, or 9023 bytes with
jumbo frames (AWS, *Direct Connect virtual interfaces*). The MTU (maximum transmission unit) of a private
VIF is 1500 or 9001, and of a transit VIF 1500 or 8500. Both ends must agree, or large packets are lost
while small ones pass.

**On your router.** In the circuit labs, you build each VIF's end on an FRR router running Linux. You run
this on the customer router in the lab, not here:

```
ip link add link eth1 name eth1.101 type vlan id 101
ip address add 172.16.101.2/30 dev eth1.101
ip link set eth1.101 up
```

| Part | Means |
|---|---|
| `link eth1` | the physical port the subinterface rides on |
| `name eth1.101` | the new device's name; the number after the dot is only a convention |
| `type vlan id 101` | send with, and accept only, tag 101: this is what must match the VIF |
| `172.16.101.2/30` | your side's BGP address; the `/30` is this example's, the real one comes with the VIF |

`ip -d link show eth1.101` then shows `vlan protocol 802.1Q id 101`, the line to read when a VIF stays down.

```show
title: "A tag mismatch: the link is up, the VIF is not"
text: "Simulated: AWS has the VIF on VLAN 101, and the customer router's subinterface was made with id 201."
simplifies: "ARP and the BGP retries are one frame each; the AWS router is one box."
stage:
  nodes:
    cr: {at: [150, 200], kind: router, label: "customer router"}
    aws: {at: [750, 200], kind: router, label: "AWS router"}
  links: [{cr-aws: eth1}]
start:
  ports: {cr:aws: {text: "link up", tone: ok}}
simulate:
  - caption: "The physical link is up: lights on, both sides see Ethernet. That says nothing about the VIF."
  - caption: "The customer router tries to reach AWS's BGP address. Its frame leaves eth1.201, so it carries tag 201."
    send: [{from: cr, to: aws, label: "ARP, VLAN 201", color: "#c92a2a", drop: "no VIF on VLAN 201"}]
  - caption: "AWS has no VIF on 201, so the frame belongs to nothing. No ARP reply, no TCP, no BGP: the session stays in Active or Connect."
    ports: {cr:aws: {text: "BGP Active", tone: bad}}
  - caption: "Recreate the subinterface with id 101 and the same frame is accepted, ARP is answered and BGP opens."
    send: [{from: cr, to: aws, label: "ARP, VLAN 101", color: "#2b8a3e"}, {from: aws, to: cr, label: "reply", color: "#2b8a3e", at: 0.6}]
    ports: {cr:aws: {text: "BGP Established", tone: ok}}
```

**The other two clouds.** A Google Cloud VLAN attachment is the same idea: it allocates one 802.1Q VLAN on
the connection (Google Cloud, *Cloud Interconnect key terms*). Microsoft's own ExpressRoute example
configuration puts private peering on a subinterface with two tags, an outer and an inner one
(`encapsulation dot1Q 15 second-dot1q 150`, Microsoft Learn, *Configure BFD*), so check which form your
connectivity provider hands over.

**Predict.** A VIF stays down although the connection shows link up and your router's `eth1` is up. Name
two settings on your router to compare with the VIF's details, before any BGP setting.

The subinterface's VLAN id and its address (the `/30` the VIF was given). Either one wrong stops the frames
or the packets before BGP ever runs.

```quiz
question: "A connection carries VIF 101 and VIF 102. Your router sends a BGP OPEN from eth1.102. Which VIF's session does it belong to?"
choices:
  - text: "VIF 102, because the subinterface tags every frame it sends with 102"
    correct: true
    why: "A VLAN subinterface sends only with its own tag, and the AWS router uses the tag to find the VIF."
  - text: "Whichever VIF has the matching ASN"
    why: "The frame is placed in a VIF by its tag before anyone looks at BGP; ASNs can even be the same on several VIFs."
  - text: "Both, because they share the physical port"
    why: "Sharing the port is the point of the tags: each frame belongs to exactly one VLAN."
```

## Part 2 — The BGP settings the provider fixes

**Why fixed settings.** A provider runs thousands of these sessions on shared routers, and you can't log in
to its side. So it fixes some settings for everyone and publishes them, and your router must match. Getting
one wrong produces a session that never comes up, or one that comes up and fails slowly.

**MD5: always on for Direct Connect.** When you create a VIF, AWS enables MD5 authentication by default and
you can't turn it off; you give the key or let AWS generate one (AWS, *Direct Connect virtual interfaces*).
Your router needs the same key on that session. In FRR:

```
router bgp 65010
 neighbor 172.16.101.1 remote-as 64512
 neighbor 172.16.101.1 password EXAMPLE-KEY-101
```

`remote-as` is AWS's side of this VIF: the ASN of the virtual private gateway or Direct Connect gateway it
attaches to, which can't be the same as yours (AWS, *Direct Connect virtual interfaces*); 64512 is a
virtual private gateway's default (AWS, *How AWS Site-to-Site VPN works*). `password` turns on the TCP MD5
signature with that key, so a typo in it leaves the session silent: the segments are dropped before BGP
reads them. ExpressRoute is different here: authentication isn't required, and you may add an MD5 hash
(Microsoft Learn, *ExpressRoute routing requirements*).

**BFD: on at the provider, waiting for you.** BGP alone notices a dead path only when its hold timer runs
out. AWS turns on asynchronous BFD for every Direct Connect VIF automatically, and it takes effect once you
configure it on your router (AWS, *What is Direct Connect?*). Azure configures BFD by default on the
Microsoft Enterprise Edge (MSEE) routers for newly created private and Microsoft peerings; its transmit and
receive intervals are 300 ms, in some cases 750 ms, and the slower of the two peers sets the rate, so you
can make them longer but not shorter (Microsoft Learn, *Configure BFD*). Microsoft also recommends turning
BFD echo mode off on these links.

Why it matters is in Microsoft's numbers: its routers' BGP keepalive and hold times are typically 60 and
180 seconds, so without BFD a failed link can take up to three minutes to notice (Microsoft Learn,
*Configure BFD*). AWS doesn't publish its BFD intervals or BGP timers on the pages this reading uses.

**The lab's values.** The circuit labs run BFD with a transmit and receive interval of 300 ms and a
multiplier of 3 (a path declared down after about 900 ms of silence), and BGP with keepalive 30 s and hold
90 s. **These are this module's choices**, picked so failover runs are quick and readable; they are not
AWS's documented values. In FRR:

```
bfd
 profile circuit
  transmit-interval 300
  receive-interval 300
  detect-multiplier 3
router bgp 65010
 neighbor 172.16.101.1 bfd profile circuit
 neighbor 172.16.101.1 timers 30 90
```

```show
title: "The circuit fails: BFD against the hold timer"
text: "Simulated: the circuit's path goes silent. With BFD the session drops after three missed packets; without it, BGP waits for its hold timer."
simplifies: "The lab's own timers (BFD 300 ms × 3, BGP hold 90 s), not AWS's; one VIF; the VPN backup appears only as a table row."
stage:
  nodes:
    cr: {at: [150, 200], kind: router, label: "customer router"}
    aws: {at: [750, 200], kind: router, label: "AWS router"}
  links: [{cr-aws: VIF 101}]
tables:
  "customer router: 10.1.0.0/16":
    columns: [via, state]
    rows:
      - [circuit, best]
      - [VPN, backup]
simulate:
  - caption: "Normal: BFD packets cross the VIF every 300 ms in both directions, and BGP keepalives every 30 s."
    send: [{from: cr, to: aws, label: "BFD", color: "#1c7ed6"}, {from: aws, to: cr, label: "BFD", color: "#1c7ed6", at: 0.3}]
  - caption: "The path goes silent: frames are lost somewhere in between, but neither port goes down, so nothing tells the routers."
    links: {cr:aws: blocked}
    send: [{from: aws, to: cr, label: "BFD", color: "#c92a2a", drop: "path silent"}]
  - caption: "With BFD: three intervals pass with nothing received, about 900 ms. BFD declares the path down and BGP drops the session at once."
    ports: {cr:aws: {text: "BFD down", tone: bad}}
    tables: {"customer router: 10.1.0.0/16": {del: [circuit], set: [[VPN, best]]}}
  - caption: "Without BFD the router would keep the circuit route until the 90 s hold timer ran out, sending traffic into the silent path all that time."
```

**Predict.** You configure BFD on your router with a 100 ms interval toward ExpressRoute. What interval
does the session run at?

300 ms (or 750 ms where Microsoft uses that): the slower peer sets the rate, and Microsoft's side can't be
made faster.

```quiz
question: "A Direct Connect VIF's BGP session never reaches Established. The VLAN and addresses are right, and a capture on your router shows your SYNs leaving with no reply. What do you check first?"
choices:
  - text: "The MD5 key on your neighbor, since AWS always signs and checks these sessions"
    correct: true
    why: "MD5 is always on for Direct Connect; a missing or wrong key makes AWS drop your segments without a reply."
  - text: "Whether BFD is enabled on AWS's side"
    why: "AWS enables BFD automatically; BFD only speeds up failure detection, and doesn't stop a session from forming."
  - text: "Whether you turned MD5 off on the VIF"
    why: "MD5 can't be turned off on a Direct Connect VIF."
```

```quiz
question: "Which of these timers in the module's circuit labs is a documented provider value?"
choices:
  - text: "None of BFD 300 ms × 3 and BGP 30/90: they are the lab's own choices"
    correct: true
    why: "AWS documents that BFD is enabled automatically, not its intervals; the lab picks its values and says so."
  - text: "BGP keepalive 30 and hold 90, from AWS's documentation"
    why: "The pages this module relies on don't give Direct Connect's BGP timers; Microsoft documents 60 and 180 for its own routers."
  - text: "BFD 300 ms, from AWS's documentation"
    why: "300 ms is Microsoft's documented MSEE interval. For Direct Connect it is only the lab's choice."
```

## Part 3 — Telling AWS which circuit to prefer

**The problem.** With two circuits, you decide which one your traffic toward AWS takes: that is your own
routers' local preference. Traffic coming back is AWS's decision, made on its routers with its own local
preference. You can't configure AWS's routers, so AWS gives you a remote control instead.

**How AWS decides.** For private and transit VIFs, AWS evaluates in this order (AWS, *Direct Connect
routing policies and BGP communities*):

1. **Longest prefix first.** A `/24` beats a `/16` whatever its other attributes.
2. **Local preference**, which you set with a community on each route you announce.
3. **AS path length**, when prefix and local preference are equal.
4. **Multi-Exit Discriminator (MED)**, last; AWS doesn't recommend relying on it.

If everything is equal, AWS uses Equal-Cost Multi-Path (ECMP) routing across the VIFs.

**The communities.** Tag a route with one of three standard communities, and AWS sets its local preference
from it:

| Community | AWS's local preference for that path |
|---|---|
| `7224:7100` | low |
| `7224:7200` | medium |
| `7224:7300` | high |

They are evaluated before AS path, and they are mutually exclusive. Same tag on both circuits: AWS
load-balances across them. `7224:7300` on the primary and `7224:7100` on the backup: active and passive.
With no tag, AWS gives medium preference to locations associated with the same AWS Region and a lower one
to others. Set them as standard communities: AWS doesn't read extended communities for this, and doesn't
return an error if you use one (AWS, *Direct Connect routing policies and BGP communities*).

In FRR, on the primary circuit's customer router:

```
route-map TO-AWS-PRIMARY permit 10
 set community 7224:7300
router bgp 65010
 address-family ipv4 unicast
  neighbor 172.16.101.1 route-map TO-AWS-PRIMARY out
```

The backup's router does the same with `7224:7100`. `set community` replaces any communities already on
the route; that is what you want here, since the values are mutually exclusive.

```show
title: "Two circuits, one preferred by community"
text: "Simulated: the data center announces 10.50.0.0/16 over two circuits, tagged high on location 1 and low on location 2. AWS's return traffic follows the tag."
simplifies: "Both locations are associated with the same Region, AS paths are equal, and AWS's side is one hub."
stage:
  nodes:
    dc: {at: [100, 200], kind: router, label: "data center core"}
    cr1: {at: [400, 60], kind: router, label: "customer router 1"}
    cr2: {at: [400, 340], kind: router, label: "customer router 2"}
    hub: {at: [850, 200], kind: router, label: "AWS (transit gateway)"}
  links: [dc-cr1, dc-cr2, {cr1-hub: location 1}, {cr2-hub: location 2}]
tables:
  "AWS: paths to 10.50.0.0/16":
    columns: [via, community, "local pref", state]
    rows: []
simulate:
  - caption: "Customer router 1 announces the prefix tagged 7224:7300, customer router 2 tagged 7224:7100."
    send: [{from: cr1, to: hub, label: "10.50/16 7224:7300", color: "#1c7ed6"}, {from: cr2, to: hub, label: "10.50/16 7224:7100", color: "#1c7ed6", at: 0.3}]
    tables: {"AWS: paths to 10.50.0.0/16": {set: [["location 1", "7224:7300", high, best], ["location 2", "7224:7100", low, backup]]}}
  - caption: "Same prefix length, so local preference decides: return traffic from the VPCs uses location 1."
    send: [{path: [hub, cr1, dc], label: "to 10.50.1.10", color: "#e8590c"}]
  - caption: "Location 1's session drops. Location 2's path is the only one left, and traffic moves there."
    links: {cr1:hub: down}
    tables: {"AWS: paths to 10.50.0.0/16": {del: ["location 1"], set: [["location 2", "7224:7100", low, best]]}}
    send: [{path: [hub, cr2, dc], label: "to 10.50.1.10", color: "#e8590c"}]
  - caption: "One trap: if router 2 had announced 10.50.1.0/24 as well, AWS would send traffic for that /24 over location 2 all along. Longest prefix comes before local preference."
```

<details class="deeper"><summary>Going deeper: maintenance signals and AS 7224 twice</summary>

Before planned maintenance on one of its endpoints, AWS signals it on the affected VIFs three ways at
once: it prepends its ASN three more times, and adds the community `7224:2200` and the well-known
graceful shutdown community `65535:0` (RFC 8326). The prepend works by itself unless your own local
preference overrides it; the two communities move traffic only if your import policy acts on them, for
example by lowering local preference.

AWS also applies ordinary eBGP loop prevention: a route whose AS path holds 7224 twice or more isn't
installed. That happens when a route learned on one VIF is announced back to AWS on another, so filter
AWS's routes out of what you announce (AWS, *Direct Connect routing policies and BGP communities*).

</details>

**Predict.** Router 1 tags 10.50.0.0/16 with `7224:7300`; router 2 announces the same /16 with no tag but
prepends its ASN twice. Which location carries AWS's return traffic?

Location 1. The community is evaluated before AS path length, so high local preference wins, and here
the untagged path also has the longer AS path.

```quiz
question: "You want location 1 primary and location 2 backup for AWS's traffic toward 10.50.0.0/16. What do you announce?"
choices:
  - text: "The same /16 on both, tagged 7224:7300 on location 1 and 7224:7100 on location 2"
    correct: true
    why: "Same prefix length, so local preference decides, and the communities set it high on 1 and low on 2."
  - text: "The /16 on location 1 and a /24 inside it on location 2"
    why: "Longest prefix is evaluated first, so the /24 would pull its traffic to location 2."
  - text: "The /16 on both, with a lower MED on location 1"
    why: "MED is compared only after local preference and AS path, and AWS advises against relying on it."
```

## Part 4 — Circuit or VPN: which route wins

**The problem.** The design from `cloud-hybrid-primer` announces your prefixes over a circuit and over a
VPN, so the cloud learns each one twice. Which route it uses depends on the gateway it reaches you through,
and the two AWS gateways don't rank in quite the same way.

**On a virtual private gateway.** Longest prefix first, as long as the tunnel endpoints are healthy. For
equal prefixes, from most to least preferred (AWS, *Route tables and Site-to-Site VPN route priority*):

1. BGP routes from Direct Connect
2. static routes you added to a Site-to-Site VPN connection
3. BGP routes from a Site-to-Site VPN connection
4. among VPN BGP routes: the shortest AS path, then the lowest MED

**On a transit gateway.** Most specific route first. For equal prefixes from different attachment types,
the order begins (AWS, *How AWS Transit Gateway works*):

1. static routes, including Site-to-Site VPN static routes
2. system routes (for one-to-one NAT), then routes from prefix lists
3. routes propagated from VPCs
4. routes propagated from a Direct Connect gateway
5. Transit Gateway Connect, VPN over private Direct Connect, then Site-to-Site VPN propagated routes, and
   the rest of the list after them

Within one attachment type, BGP attributes decide: shorter AS path, then lower MED. A transit gateway shows
only the preferred route in its table; the VPN route appears only once the Direct Connect route is no
longer announced.

```mermaid
flowchart TD
  A["same destination learned twice"] --> B{"one prefix longer?"}
  B -->|yes| L["the longer prefix wins"]
  B -->|no| C{"which gateway?"}
  C -->|"virtual private gateway"| V["circuit BGP, then VPN static,<br/>then VPN BGP"]
  C -->|"transit gateway"| T["any static route, then VPC,<br/>then circuit, then VPN"]
```

The difference that bites is a **static** VPN route. On a virtual private gateway, a circuit's BGP route
still beats it. On a transit gateway, static routes come first, so a static route toward the VPN attachment
takes the traffic away from the circuit for that prefix. AWS's own advice for preferring the circuit on a
transit gateway is to use a BGP VPN and propagate its routes.

```show
title: "A static VPN route on a transit gateway"
text: "Simulated: 10.50.0.0/16 is propagated from the Direct Connect gateway and from a BGP VPN. Then someone adds a static route for the same prefix toward the VPN attachment."
simplifies: "One transit gateway route table; the two attachments are drawn as their links."
stage:
  nodes:
    vpc: {at: [100, 200], kind: cloud, label: "VPC"}
    tgw: {at: [450, 200], kind: router, label: "transit gateway"}
    dx: {at: [800, 60], kind: gateway, label: "DX gateway attachment"}
    vpn: {at: [800, 340], kind: gateway, label: "VPN attachment"}
  links: [vpc-tgw, tgw-dx, tgw-vpn]
tables:
  "route table: 10.50.0.0/16":
    columns: [via, type, state]
    rows:
      - [DX gateway, propagated, best]
      - [VPN, propagated, "hidden backup"]
simulate:
  - caption: "Both routes are propagated. A Direct Connect gateway route ranks above a VPN route, so VPC traffic goes over the circuit."
    send: [{path: [vpc, tgw, dx], label: "to 10.50.1.10", color: "#e8590c"}]
  - caption: "A static route for 10.50.0.0/16 toward the VPN attachment is added, perhaps during a test."
    tables: {"route table: 10.50.0.0/16": {set: [[VPN, static, best], [DX gateway, propagated, "not used"]]}}
  - caption: "Static routes come first on a transit gateway. The same traffic now goes through the VPN tunnels although the circuit is healthy."
    send: [{path: [vpc, tgw, vpn], label: "to 10.50.1.10", color: "#e8590c"}]
  - caption: "Delete the static route and the circuit wins again. On a virtual private gateway, the circuit's BGP route would have won all along."
    tables: {"route table: 10.50.0.0/16": {del: [VPN], set: [[DX gateway, propagated, best]]}}
```

**Predict.** On a virtual private gateway, the circuit announces 10.50.0.0/16 and the VPN announces
10.50.1.0/24 by BGP. Where does traffic for 10.50.1.10 go?

Over the VPN: the /24 is the longer prefix, and longest prefix is decided before the source ranking. The
ranking only breaks ties between equal prefixes.

```quiz
question: "On a transit gateway, 10.50.0.0/16 is propagated from a Direct Connect gateway, and a static route for 10.50.0.0/16 points at the VPN attachment. Which carries the traffic?"
choices:
  - text: "The VPN, because static routes come first on a transit gateway"
    correct: true
    why: "For equal prefixes, a transit gateway ranks static routes above every propagated route, the Direct Connect gateway's included."
  - text: "The circuit, because Direct Connect routes always beat VPN routes"
    why: "That holds for propagated VPN routes; a static route is ranked first on a transit gateway."
  - text: "Both, by ECMP"
    why: "A transit gateway doesn't use ECMP between different attachment types."
```

## Part 5 — Route limits: the 101st prefix

**Why limits.** The provider's routers hold routes for many customers. A customer that suddenly announces
its whole routing table, by a redistribution mistake for example, could fill them. So each session accepts
a documented number of prefixes, and the providers chose to drop the session rather than keep part of the
list.

**The numbers.** From each provider's quota pages:

| Session | Limit (routes you announce to the provider) | Over the limit |
|---|---|---|
| Direct Connect private or transit VIF | 100 IPv4 and 100 IPv6 per BGP session by default; raisable to 1,000 each with prefix controls | session goes idle, status shown as down |
| Direct Connect public VIF | 1,000 per session | |
| Site-to-Site VPN on a virtual private gateway | 100 dynamic routes; 100 static routes | |
| Site-to-Site VPN on a transit gateway | 1,000 dynamic routes | |
| ExpressRoute private peering | 4,000 IPv4 (10,000 with the Premium add-on), 100 IPv6 | session drops |
| ExpressRoute Microsoft peering | 200 per session | session drops |

Sources: AWS, *Direct Connect quotas*; AWS, *Site-to-Site VPN quotas*; Microsoft Learn, *ExpressRoute
routing requirements*. In the other direction AWS sends up to 1,000 routes on a VPN on a virtual private
gateway and 5,000 on a transit gateway, and up to 200 prefixes per transit gateway on a transit VIF, IPv4 and IPv6 combined.

```show
title: "The 101st prefix on a private VIF"
text: "Simulated: a redistribution mistake makes the customer router announce more prefixes than the VIF's default limit of 100."
simplifies: "Prefixes are counted in one step; the VPN backup is a table row. The limit is AWS's documented default."
stage:
  nodes:
    cr: {at: [150, 200], kind: router, label: "customer router"}
    aws: {at: [750, 200], kind: router, label: "AWS (private VIF)"}
  links: [{cr-aws: VIF 101}]
start:
  ports: {cr:aws: {text: "Established", tone: ok}}
tables:
  "the VIF's session":
    columns: [prefixes announced, state]
    rows:
      - ["12", Established]
simulate:
  - caption: "Normal: the customer router announces 12 summarized prefixes, well under the limit."
    send: [{from: cr, to: aws, label: "UPDATE x12", color: "#1c7ed6"}]
  - caption: "Someone redistributes the data center's internal routes into BGP. The router starts announcing hundreds of prefixes."
    send: [{from: cr, to: aws, label: "UPDATE x300", color: "#c92a2a"}]
    tables: {"the VIF's session": {set: [["300", "over 100"]]}}
  - caption: "Past 100, AWS puts the session into Idle and reports its status as down. All routes on this VIF go, not only the extra ones."
    links: {cr:aws: down}
    ports: {cr:aws: {text: "Idle", tone: bad}}
    tables: {"the VIF's session": {set: [["300", "Idle, status down"]]}}
  - caption: "The fix is on your side: an outbound prefix list that announces only the summaries, and a check of the count before you change any redistribution."
```

The defense is a prefix list on every session toward the provider, allowing only the summaries you mean to
announce, as `inet-session-hardening` builds for Internet peers. The provider's limit isn't a setting you
can change from your router; your own outbound filter is what keeps you under it.

**Predict.** A VPN on a transit gateway accepts 1,000 dynamic routes; a private VIF accepts 100 by default.
You announce the same 150 prefixes over both as primary and backup. What happens?

The VPN session stays up and the VIF session goes idle, so all traffic takes the backup VPN. Size the
announcement for the smallest limit on any path that carries it.

```quiz
question: "Your router announces 120 IPv4 prefixes on a Direct Connect private VIF with the default limit. What happens?"
choices:
  - text: "AWS puts the session into Idle, so every route on that VIF is lost until you announce 100 or fewer"
    correct: true
    why: "Over the configured allocation, the BGP session goes idle and its status is reported as down; it doesn't keep the first 100."
  - text: "AWS accepts the first 100 and ignores the other 20"
    why: "AWS documents that the session goes idle; nothing is kept from a session that is down."
  - text: "Nothing, because the limit is 1,000 on every VIF"
    why: "1,000 is the public VIF's limit; private and transit VIFs default to 100 per address family, raisable with prefix controls."
```

**What the cloud sends you: allowed prefixes.** The limit counts what you announce. What AWS announces to
you over a transit VIF is set somewhere else, on the Direct Connect gateway's association with the transit
gateway: its *allowed prefixes*. "For Transit Gateway associations, only the allowed prefixes entered will
be advertised to on-premises", as routes from the Direct Connect gateway's ASN (AWS, *Allowed prefixes
interactions*). They are announced as written, not as a filter over the VPCs' ranges: with a VPC of
`10.0.0.0/16` and an allowed prefix of `10.0.0.0/24`, you receive the `/24` and not the `/16`. On a
virtual private gateway association the same list is a filter instead, and only the VPC's own range goes
out.

The consequence catches teams in production: a VPN on the same transit gateway announces every range
propagated into its route table, so a new VPC, or a new CIDR block on an old one, is reachable over the VPN
at once and over the circuits only once someone adds it to the allowed list. `cloud-hybrid-dc-allowed-prefixes`
builds exactly that, and the 101st prefix after it.

```quiz
question: "A new VPC, 10.40.0.0/16, is attached to the transit gateway and propagates into the route table that both the VPN and the Direct Connect gateway use. The allowed prefixes are 10.20.0.0/16 only. How does the data center reach 10.40.0.0/16?"
choices:
  - text: "Over the VPN only, until 10.40.0.0/16 (or a prefix covering it) is added to the allowed list"
    correct: true
    why: "The VPN announces its route table, new range included; the Direct Connect gateway announces only its allowed prefixes."
  - text: "Over the circuits, because Direct Connect routes are preferred to VPN routes"
    why: "That ranking is the transit gateway's choice among routes it receives. Your routers can only use what the circuits announce."
  - text: "Not at all, until both attachments are changed"
    why: "The VPN needs no change: it announces whatever is in its associated route table."
```

## Part 6 — Resiliency and encryption: how many circuits, and what protects them

**Why.** One circuit is one port on one device in one building. Every provider documents how many circuits,
in how many places, it takes for its availability commitment to hold, and none of them encrypts a circuit
for you by default. Both are design decisions you make before you order.

**AWS's resiliency models.** The *Direct Connect Resiliency Toolkit* offers three (AWS, *Direct Connect
Resiliency Toolkit*):

| Model | What you order | What it survives | Service Level Agreement (SLA) |
|---|---|---|---|
| Maximum resiliency | "separate connections that terminate on separate devices in more than one location" | a device and a whole location | "an SLA of 99.99%" |
| High resiliency | "two single connections to multiple locations" | a location, one connection each | "an SLA of 99.9%" |
| Development and test | "separate connections that terminate on separate devices in one location" | a device, not a location: it "does not provide resiliency against location failure" | not given for this model |

The SLA itself names the deployments differently: *Multi-Site Redundant* is "at least four Connections
deployed across a minimum of two different Direct Connect locations", two in each, "each Connection is on
a unique AWS device"; *Multi-Site Non-Redundant* is "at least two Connections" across two locations. AWS
"does not recommend using any Deployment other than" those two for production (AWS, *Direct Connect
Service Level Agreement*). The module's labs build the high-resiliency shape: two locations, one circuit
each, with a VPN behind them.

```show
title: "Maximum resiliency: four circuits, two locations"
text: "Simulated: what fails, and what is left, in AWS's maximum resiliency model."
simplifies: "Each circuit is one line; customer routers and AWS devices are one box per location side. The labs build one circuit per location."
stage:
  nodes:
    dc: {at: [100, 200], kind: router, label: "data center"}
    loc1: {at: [480, 80], kind: router, label: "location 1, two devices"}
    loc2: {at: [480, 320], kind: router, label: "location 2, two devices"}
    aws: {at: [860, 200], kind: cloud, label: "AWS Region"}
  links: [{dc-loc1: "2 circuits"}, {dc-loc2: "2 circuits"}, loc1-aws, loc2-aws]
tables:
  "circuits up":
    columns: [location, circuits]
    rows: [["location 1", "2 of 2"], ["location 2", "2 of 2"]]
simulate:
  - caption: "Normal: four circuits, two at each location, each on its own AWS device."
    send: [{path: [dc, loc1, aws], label: traffic, color: "#e8590c"}, {path: [dc, loc2, aws], label: traffic, color: "#e8590c", at: 0.4}]
  - caption: "One AWS device at location 1 is under maintenance: its circuit's sessions close, the second circuit at location 1 keeps carrying traffic."
    tables: {"circuits up": {set: [["location 1", "1 of 2"]]}}
  - caption: "A whole location goes dark, power or a fiber cut: location 2's two circuits carry everything. The high resiliency model would be down to one circuit here, with nothing left for a device failure."
    links: {dc:loc1: down}
    tables: {"circuits up": {set: [["location 1", "0 of 2"]]}}
    send: [{path: [dc, loc2, aws], label: traffic, color: "#e8590c"}]
```

**Encryption on the circuit.** "AWS Direct Connect does not encrypt your traffic that is in transit by
default" (AWS, *Encryption in AWS Direct Connect*). Two ways to add it:

- **MACsec** (IEEE 802.1AE) encrypts every Ethernet frame between your router and the AWS device it
  connects to. AWS supports it "on 10 Gbps, 100 Gbps, and 400 Gbps dedicated Direct Connect connections at
  selected points of presence", with the cipher suites GCM-AES-256 and GCM-AES-XPN-256 (XPN only on 100
  and 400 Gbps), 256-bit keys given as a connectivity association key name and key (CKN and CAK) pair, and
  two modes, `should_encrypt` (the default for new connections) and `must_encrypt`. It "is not supported on
  hosted connections", and it is hop by hop: it "does not provide end-to-end encryption across multiple
  sequential Ethernet or other network segments" (AWS, *MAC Security in Direct Connect*).
- **Private IP VPN** runs a Site-to-Site VPN's IPsec tunnels over a transit VIF, with private addresses on
  both ends instead of public ones: "deploy IPsec VPN over Direct Connect, encrypting traffic between your
  on-premises network and AWS, without the use of public IP addresses". It needs a transit gateway and a
  Direct Connect gateway, and the transit gateway's own private range in the association's allowed
  prefixes (AWS, *Private IP AWS Site-to-Site VPN with Direct Connect*). It needs a transit VIF, which a hosted
  connection can carry too (one VIF per hosted connection, AWS, *Direct Connect quotas*), and it protects the
  whole way to the transit gateway; the price is the VPN's per-tunnel limit,
  "Up to 1.25 Gbps" for a standard tunnel and "Up to 5 Gbps" for a large bandwidth tunnel (AWS, *Site-to-Site
  VPN quotas*).

```show
title: "What each kind of encryption covers"
text: "Simulated: one packet from the data center to a VPC, and where it is encrypted with MACsec, and with a private IP VPN."
simplifies: "The colocation facility's cross-connect is one link; AWS's own backbone is one link."
stage:
  nodes:
    dc: {at: [80, 200], kind: router, label: "your router"}
    dxr: {at: [400, 200], kind: router, label: "AWS device, location"}
    tgw: {at: [700, 200], kind: router, label: "transit gateway"}
    vpc: {at: [920, 200], kind: cloud, label: "VPC"}
  links: [{dc-dxr: "X-connect"}, {dxr-tgw: "backbone"}, tgw-vpc]
simulate:
  - caption: "MACsec: the frame is encrypted on the cross-connect only, from your router's port to the AWS device's port, and decrypted there."
    send: [{from: dc, to: dxr, label: "MACsec frame", color: "#2b8a3e"}, {path: [dxr, tgw, vpc], label: "clear", color: "#868e96", at: 0.8}]
    ports: {dc:dxr: {text: "802.1AE", tone: ok}}
  - caption: "Private IP VPN: the packet is in an ESP tunnel from your router to the transit gateway, on any transit VIF."
    send: [{path: [dc, dxr, tgw], label: "ESP", color: "#1c7ed6"}, {from: tgw, to: vpc, label: "clear", color: "#868e96", at: 1.4}]
  - caption: "Both can be combined. AWS adds that it encrypts data at the physical layer between Direct Connect locations and AWS Regions; the cross-connect in the facility is the part you protect."
```

**The other two clouds.** The same questions have the same shape of answer:

| | AWS Direct Connect | Azure ExpressRoute | Google Cloud Interconnect |
|---|---|---|---|
| built-in redundancy | none: each connection is one port | every circuit "consists of two connections to two Microsoft Enterprise edge routers (MSEEs)", and Microsoft "requires dual BGP connections" | none: each connection is one port |
| the highest documented model | maximum resiliency: separate devices in two or more locations, 99.99% | maximum resiliency: "a pair of circuits across two distinct locations" | 99.99%: "At least four Dedicated Interconnect connections, two connections in one metropolitan area (metro) and two connections in another metro" (a single-region option exists too) |
| the next model | high resiliency: two locations, one connection each, 99.9% | high resiliency, "also referred to as ExpressRoute Metro": one circuit split across two sites | 99.9%: two connections in one metro, in different edge availability domains |
| encryption on the link | MACsec on dedicated 10, 100 and 400 Gbps connections | MACsec, "available only on ExpressRoute Direct", keys in Azure Key Vault | MACsec for Cloud Interconnect on 10, 100 and 400 Gbps circuits |
| IPsec over the circuit | Private IP VPN over a transit VIF | site-to-site VPN over private peering with "Gateway Private IPs" | HA VPN over Cloud Interconnect, chosen when the VLAN attachment is created |

Sources: Microsoft Learn, *Azure ExpressRoute Overview*, *Design and architect Azure ExpressRoute for
resiliency*, *About encryption for Azure ExpressRoute*, *Site-to-Site VPN connections over ExpressRoute
private peering*; Google Cloud, *Dedicated Interconnect overview*, *MACsec for Cloud Interconnect
overview*, *HA VPN over Cloud Interconnect overview*. Microsoft's warning for its VPN-over-ExpressRoute
design applies to all three: "If you advertise the same prefixes over both ExpressRoute and VPN
connections, Azure will use the ExpressRoute path directly without VPN protection". An encrypted path is
only used if the routes make it the only path.

**Predict.** A security policy says traffic between the data center and the cloud must be encrypted. The
data center reaches AWS through a hosted connection from a partner. Which of AWS's two options can you use?

Only the private IP VPN, on a transit VIF: MACsec is for dedicated connections, and AWS's MACsec ends at the
device your router is cabled to.

```quiz
question: "Kestrel orders two circuits, one at each of two Direct Connect locations. Which AWS model is that, and what does it not survive?"
choices:
  - text: "High resiliency (99.9%): it survives a whole location failing, but with one circuit left it has no spare for a device or port failure at the other location"
    correct: true
    why: "Maximum resiliency adds a second connection on a separate device at each location for that case."
  - text: "Maximum resiliency, because there are two locations"
    why: "Maximum resiliency needs separate devices at each location too: at least four connections."
  - text: "Development and test, because there is only one circuit per location"
    why: "Development and test is two connections in one location: it survives a device, not a location."
```

```quiz
question: "A MACsec-enabled dedicated connection is set to should_encrypt. What does that allow that must_encrypt doesn't?"
choices:
  - text: "Traffic keeps flowing unencrypted if MACsec can't be established, for example during a key change gone wrong"
    correct: true
    why: "should_encrypt prefers encryption but doesn't require it; must_encrypt drops traffic that isn't protected. Choose must_encrypt where the policy says encrypted or nothing."
  - text: "Encryption all the way to the VPC"
    why: "MACsec covers only the link between your router and the AWS device, in either mode."
  - text: "MACsec on a hosted connection"
    why: "Neither mode is available on hosted connections."
```

## One problem, three clouds

| Setting | AWS Direct Connect | Azure ExpressRoute | Google Cloud Interconnect |
|---|---|---|---|
| one logical link | VIF: one 802.1Q VLAN, one BGP session | peering: two BGP sessions, primary and secondary | VLAN attachment: one 802.1Q VLAN |
| provider's ASN | the gateway's ASN on private and transit VIFs; 7224 on public VIFs | 12076 | (not covered here) |
| MD5 | always on, can't be turned off | optional | an option on the Cloud Router's BGP session |
| BFD | asynchronous, on for every VIF, active once you configure it | on by default for new peerings; MSEE intervals 300 ms (sometimes 750 ms) | on Cloud Router's sessions over Interconnect VLAN attachments, not on HA VPN tunnels |
| BGP timers published | not on the pages used here | MSEE keepalive 60 s, hold 180 s, typically | (not covered here) |
| steering return traffic | communities 7224:7100, 7200, 7300 | Microsoft doesn't honor communities you send | (not covered here) |
| prefix limit toward the provider | 100 per address family per private or transit VIF session (default) | 4,000 IPv4 on private peering (10,000 Premium) | 5,000 prefixes from one BGP peer; over it, Cloud Router resets the session |
| what the cloud announces to you | the Direct Connect gateway's allowed prefixes (transit VIF) | the virtual network's address space, always | subnet ranges by default, or custom ranges |

```show
title: "One VLAN and one session, three names"
text: "Simulated: the same customer router joined to each cloud's private circuit; what you configure is the same in all three."
simplifies: "One circuit per cloud; Azure's second connection, which every ExpressRoute circuit has, is drawn as a second link."
stage:
  nodes:
    cr: {at: [100, 200], kind: router, label: "customer router"}
    aws: {at: [700, 60], kind: router, label: "AWS: VIF"}
    az: {at: [700, 200], kind: router, label: "Azure: MSEEs"}
    gcp: {at: [700, 340], kind: router, label: "Google: VLAN attachment"}
  links: [{cr-aws: "VLAN + BGP"}, {cr-az: "2 × VLAN"}, {cr-gcp: "VLAN + BGP"}]
simulate:
  - caption: "AWS: a virtual interface is one 802.1Q VLAN and one BGP session with MD5 always on; you steer AWS's return traffic with 7224 communities."
    send: [{from: cr, to: aws, label: "BGP OPEN", color: "#1c7ed6"}]
  - caption: "Azure: a peering is a VLAN on both of the circuit's connections, with two BGP sessions to AS 12076; communities you send are not honored."
    send: [{from: cr, to: az, label: "BGP OPEN × 2", color: "#1c7ed6"}]
  - caption: "Google: a VLAN attachment is one 802.1Q VLAN to a Cloud Router; it announces your VPC's subnets by default and sends a MED, its base advertised priority, as a hint."
    send: [{from: cr, to: gcp, label: "BGP OPEN", color: "#1c7ed6"}]
```

"Not covered here" means this reading didn't check that provider's page for the setting, not that it has
none; look it up before you design for it.

## Check your understanding

1. A VIF's BGP session is stuck in Active. Name, in order, three things on your router you compare with
   the VIF's details.

   <details class="deeper"><summary>Answer</summary>

   The subinterface's VLAN id, its address against the VIF's peer addresses, and the MD5 key on the
   neighbor. A VLAN or address mistake stops packets; a wrong key makes AWS drop the TCP segments.

   </details>

2. Why does turning on BFD toward ExpressRoute need configuration only on your side?

   <details class="deeper"><summary>Answer</summary>

   Microsoft configures BFD by default on its MSEE routers for new peerings. You configure it on your
   interface and link it to the BGP session.

   </details>

3. You want AWS to load-balance its return traffic over two circuits. What do you announce?

   <details class="deeper"><summary>Answer</summary>

   The same prefixes on both, with the same local-preference community on both (for example `7224:7200`),
   and equal AS paths. AWS then uses ECMP across the VIFs.

   </details>

4. During a test, a static route toward the VPN attachment was added on a transit gateway for a prefix the
   circuit also carries. Where does that prefix's traffic go, and what would a virtual private gateway have
   done?

   <details class="deeper"><summary>Answer</summary>

   On the transit gateway, through the VPN: static routes are ranked first. A virtual private gateway ranks
   Direct Connect BGP routes above static VPN routes, so it would have kept using the circuit.

   </details>

5. Why do the circuit labs say "lab choice" next to BFD 300 ms × 3 and BGP 30/90?

   <details class="deeper"><summary>Answer</summary>

   Because AWS doesn't document those values on the pages the module relies on. The lab picks them so
   failover is quick to observe; a real circuit runs whatever AWS's side and your router negotiate.

   </details>

## Where you'll see this

- `cloud-hybrid-primer`: the circuit, the VIF types, and what the labs build where the API stops.
- `inet-session-hardening`: MD5 and prefix limits on Internet peers, the same tools on a circuit.
- `routing-bfd`: BFD's timers and how a routing protocol uses them.
- `bgp-policy-communities` and `inet-multihoming-te`: communities, local preference and the order they are
  compared in, used here as AWS's remote control.
- `switching-vlans`: the 802.1Q tag and trunk ports.

## Reference

- [AWS, *What is Direct Connect?*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/Welcome.html): 802.1Q across the whole connection; BGP and MD5 support required; asynchronous BFD enabled automatically per VIF, active once configured on your router
- [AWS, *Direct Connect virtual interfaces*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/WorkingWithVirtualInterfaces.html): VLAN 1–4094, unique and fixed; MD5 on by default and unchangeable; ASN rules; frame sizes 1522 and 9023; MTUs 1500/9001 (private) and 1500/8500 (transit)
- [AWS, *Direct Connect routing policies and BGP communities*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/routing-and-bgp.html): longest prefix first; communities 7224:7100, 7200, 7300; AS path, MED, ECMP; maintenance signals; loop prevention with 7224
- [AWS, *Direct Connect quotas*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/limits.html): 100 routes per address family per private or transit VIF session (prefix controls up to 1,000), idle when exceeded; 1,000 on public VIFs; 200 transit gateway prefixes toward on-premises
- [AWS, *Route tables and Site-to-Site VPN route priority*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-route-priority.html): a virtual private gateway's order, Direct Connect BGP over static VPN over VPN BGP
- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): route evaluation order, static first, Direct Connect gateway above VPN; only the preferred route shown
- [AWS, *Site-to-Site VPN quotas*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-limits.html): dynamic routes 100 (virtual private gateway) and 1,000 (transit gateway) toward AWS; 1,000 and 5,000 toward you; 100 static
- [AWS, *How AWS Site-to-Site VPN works*](https://docs.aws.amazon.com/vpn/latest/s2svpn/how_it_works.html): a virtual private gateway's default ASN 64512
- [Microsoft Learn, *ExpressRoute routing requirements*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-routing): MD5 optional, AS 12076, prefix limits, communities not honored
- [Microsoft Learn, *Configure BFD over ExpressRoute*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-bfd): BFD on by default for new peerings, 300 ms (sometimes 750 ms), slower peer sets the rate, echo mode off, MSEE BGP timers 60/180
- [AWS, *Allowed prefixes interactions*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/allowed-to-prefixes.html): only the allowed prefixes announced on a transit gateway association, as written; a filter on a virtual private gateway association (Part 5)
- [AWS, *Direct Connect Resiliency Toolkit*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/resiliency_toolkit.html): maximum resiliency, high resiliency, development and test (Part 6)
- [AWS, *Direct Connect Service Level Agreement*](https://aws.amazon.com/directconnect/sla/): Multi-Site Redundant and Multi-Site Non-Redundant deployments, 99.99% and 99.9% (Part 6)
- [AWS, *Encryption in AWS Direct Connect*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/encryption-in-transit.html): no encryption by default; VPN or MACsec (Part 6)
- [AWS, *MAC Security in Direct Connect*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/MACsec.html): speeds, cipher suites, 256-bit CKN/CAK, `should_encrypt` and `must_encrypt`, not on hosted connections, not end to end; AWS's own encryption between Direct Connect locations and Regions (Part 6)
- [AWS, *Private IP AWS Site-to-Site VPN with Direct Connect*](https://docs.aws.amazon.com/vpn/latest/s2svpn/private-ip-dx.html): IPsec over a transit VIF with private addresses; transit gateway, Direct Connect gateway and allowed prefixes (Part 6)
- [Microsoft Learn, *Azure ExpressRoute Overview*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-introduction): two connections to two MSEEs, dual BGP sessions (Part 6)
- [Microsoft Learn, *Design and architect Azure ExpressRoute for resiliency*](https://learn.microsoft.com/en-us/azure/expressroute/design-architecture-for-resiliency): maximum, high (ExpressRoute Metro) and standard resiliency (Part 6)
- [Microsoft Learn, *About encryption for Azure ExpressRoute*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-about-encryption): MACsec on ExpressRoute Direct only, keys in Key Vault (Part 6)
- [Microsoft Learn, *Site-to-Site VPN connections over ExpressRoute private peering*](https://learn.microsoft.com/en-us/azure/vpn-gateway/site-to-site-vpn-private-peering): Gateway Private IPs; the same prefixes over both paths bypass the VPN (Part 6)
- [Microsoft Learn, *FAQ - Azure ExpressRoute*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-faqs): the virtual network address space always advertised (One problem, three clouds)
- [Google Cloud, *Dedicated Interconnect overview*](https://docs.cloud.google.com/network-connectivity/docs/interconnect/concepts/dedicated-overview): 99.99% and 99.9% topologies (Part 6)
- [Google Cloud, *MACsec for Cloud Interconnect overview*](https://docs.cloud.google.com/network-connectivity/docs/interconnect/concepts/macsec-overview) and [*HA VPN over Cloud Interconnect overview*](https://docs.cloud.google.com/network-connectivity/docs/interconnect/concepts/ha-vpn-interconnect): MACsec speeds; IPsec over VLAN attachments (Part 6)
- [Google Cloud, *Advertised routes*](https://docs.cloud.google.com/network-connectivity/docs/router/concepts/advertised-routes), [*Cloud Router quotas and limits*](https://docs.cloud.google.com/network-connectivity/docs/router/quotas) and [*BFD overview*](https://docs.cloud.google.com/network-connectivity/docs/router/concepts/bfd): default and custom advertisements; 5,000 prefixes per peer and the session reset; BFD on Interconnect, not HA VPN (One problem, three clouds)
- [AWS, *Site-to-Site VPN quotas*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-limits.html): 1.25 Gbps per standard tunnel, 5 Gbps per large bandwidth tunnel (Part 6)
- [Google Cloud, *Cloud Interconnect key terms*](https://docs.cloud.google.com/network-connectivity/docs/interconnect/concepts/terminology): a VLAN attachment allocates an 802.1Q VLAN
- RFC 2385 (TCP MD5 signature option), RFC 5880 (BFD), RFC 8326 (the graceful shutdown community), IEEE 802.1Q, IEEE 802.1AE (MACsec)
