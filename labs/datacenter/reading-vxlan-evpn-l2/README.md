# VXLAN encapsulation and EVPN Layer 2

## Introduction

**The problem.** A routed Clos underlay eliminates Spanning Tree Protocol (STP) and unlocks full Equal-Cost Multi-Path (ECMP) bandwidth. But it brings a new constraint: every rack is now a separate Layer 3 (L3) subnet. Many data center workloads still need two servers in different racks to share one Layer 2 (L2) broadcast domain. Examples are clustered databases, live virtual machine migrations, and tenant Local Area Networks (LANs) that span racks.

Why can't the workload just take an address from its new rack? A virtual machine that moves while it runs must keep its IP address, or its open connections break. It may need the same Media Access Control (MAC) address too, for example when a software license is tied to it ([Request for Comments (RFC) 7364 §3.2](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.2)). A routed fabric ties an address to a rack, and the workload needs it to follow the machine.

**Two pieces solve it.** **Virtual Extensible LAN (VXLAN)** is the data-plane tunnel that carries the frames. **Ethernet Virtual Private Network (EVPN)** is the control plane that tells switches where every host lives.

**Where VXLAN came from.** In August 2011, engineers from VMware, Cisco, Arista, Broadcom, Citrix and Red Hat published a first draft of a way out ([VXLAN draft 00](https://www.ietf.org/archive/id/draft-mahalingam-dutt-dcops-vxlan-00.txt)). Between them they made hypervisors, switches, chips and operating systems. The same eight people, some with new employers by then, turned it into RFC 7348 in August 2014.

That RFC is Informational: it isn't a standard, but a record of a protocol that was already deployed ([RFC 7348 §1](https://www.rfc-editor.org/rfc/rfc7348.html#section-1)).

**Two proposals become EVPN.** In March 2010, within three days of each other, two groups proposed moving MAC learning into the Border Gateway Protocol (BGP). Ali Sajassi, Samer Salam and Keyur Patel of Cisco called theirs [Routed VPLS](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-rvpls-bgp-00.txt), after an older provider service, Virtual Private LAN Service (VPLS). Rahul Aggarwal and R. Shekhar of Juniper, with A. Isaac of Bloomberg and J. Uttaro of AT&T, called theirs [MAC VPN](https://www.ietf.org/archive/id/draft-raggarwa-mac-vpn-00.txt).

On October 18, 2010, people from both groups signed one joint draft, [BGP MPLS Based Ethernet VPN](https://www.ietf.org/archive/id/draft-raggarwa-sajassi-l2vpn-evpn-00.txt). It became RFC 7432 in February 2015, written for Multiprotocol Label Switching (MPLS) networks. RFC 8365 fitted it to VXLAN and similar overlays in March 2018.

**Where this lesson fits.** `dc-primer` told the module's story, and `dc-reading-clos-underlay`
built the routed underlay that this lesson runs on. This reading opens the overlay half of the
data center module. The EVPN-VXLAN layer 2 labs build it step by step:
`dc-evpn-vxlan-l2-evpn-overlay`, `dc-evpn-vxlan-l2-vxlan-mac-vrf`,
`dc-evpn-vxlan-l2-route-type-3-imet` and `dc-evpn-vxlan-l2-route-type-2-forwarding`. Routing
between subnets comes next, in `dc-reading-evpn-irb-border`.

## Before you start

This lesson assumes three things from earlier modules:

- The Clos underlay: leaves and spines, point-to-point links, loopbacks, Equal-Cost Multi-Path routing, and why no leaf carries traffic between two spines. The lesson on the Clos underlay covers them.
- Switching: virtual LANs, how a switch learns MAC addresses and floods unknown frames, Spanning Tree, and what an Address Resolution Protocol (ARP) request does.
- BGP: external and internal sessions, the AS path, the next hop, and update and withdraw messages.

## Separating the overlay from the underlay

An **overlay** stretches virtual networks on top of an existing Internet Protocol (IP) fabric. The spines forward on the leaves' addresses alone. No server MAC address and no tenant subnet appears in their forwarding tables.

Think of sending a sealed letter inside a courier pouch. The server writes an ordinary Ethernet frame addressed to another server. The ingress leaf acts as a **VXLAN Tunnel Endpoint (VTEP)**. It drops that entire frame inside an outer User Datagram Protocol (UDP) and IP packet. The outer packet goes from the leaf's own loopback (`10.255.0.11`) to the remote leaf's loopback (`10.255.0.12`). The spines read only the outer IP addresses and route the pouch like any other IP packet. The egress leaf opens the pouch and delivers the untouched Ethernet frame to the destination server.

Every overlay does the same three things, whatever its packet format. The first switch looks up which edge device the destination sits behind. It wraps the packet. The network in between then forwards on the outer address, and can ignore what is inside ([RFC 7364 §4.1](https://www.rfc-editor.org/rfc/rfc7364.html#section-4.1)). The rest of this lesson follows from that split. The VXLAN header is the wrapping, and EVPN fills in the lookup.

What it buys is independence. The spines need no Virtual LAN (VLAN), segment number or tenant table, so you can add virtual networks without touching a spine's configuration. Here the spines do have a second job: they pass EVPN routes between the leaves. For that they keep tenant routes in the memory of the Border Gateway Protocol (BGP), but not in the tables that forward packets.

What it costs is a second network to run. There are two sets of addresses, two sets of tables and two sets of sessions, and the upper network works only while the lower one does. When a tenant reports a fault, you first have to find out which of the two it is in.

```show
title: The courier pouch, hop by hop
text: h1 sends one frame to h2 in the same virtual LAN, across the routed fabric.
simplifies: One frame and one spine; ARP and the EVPN routes that taught leaf1 where h2 is are assumed done.
stage:
  nodes:
    spine1: [300, 40]
    spine2: [700, 40]
    leaf1: {at: [300, 220], label: VTEP 10.255.0.11}
    leaf2: {at: [700, 220], label: VTEP 10.255.0.12}
    h1: {at: [300, 380], kind: host}
    h2: {at: [700, 380], kind: host}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, h1-leaf1, h2-leaf2]
simulate:
  - caption: h1 sends an ordinary Ethernet frame, destination MAC h2's. It knows nothing about the fabric.
    send: [{from: h1, to: leaf1, label: "frame · dst MAC h2", color: "#e8590c"}]
  - caption: leaf1, the ingress VTEP, puts the whole frame inside outer UDP and IP headers, source address 10.255.0.11, destination address 10.255.0.12.
    ports: {leaf1:h1: {text: encapsulate, tone: info}}
    send: [{from: leaf1, to: spine1, label: "outer .11 → .12", color: "#1c7ed6"}]
  - caption: spine1 routes on the outer destination address alone. Its forwarding tables hold no server MACs and no tenant subnets.
    send: [{from: spine1, to: leaf2, label: "outer .11 → .12", color: "#1c7ed6"}]
  - caption: leaf2, the egress VTEP, removes the outer headers and delivers the untouched frame out its egress interface toward h2.
    ports: {leaf2:h2: {text: decapsulate, tone: info}}
    send: [{from: leaf2, to: h2, label: "frame · dst MAC h2", color: "#e8590c"}]
```

```quiz
question: "A new tenant with 500 virtual networks is added to the fabric. What has to change on the spines?"
choices:
  - text: "Nothing; spines only route between VTEP loopbacks"
    correct: true
    why: "Tenant MACs and subnets live inside the VXLAN pouch, which spines never open."
  - text: "Each spine needs the 500 new VLANs"
    why: "That would be a layer 2 fabric; here spines carry only outer IP packets between leaves."
  - text: "Each spine must learn the tenant's server MACs"
    why: "Only the leaves (VTEPs) learn server MACs; the spines see leaf loopback addresses."
```

### Why VXLAN was written

Picture a data center that rents its servers to hundreds of companies at once. Each company, a
**tenant**, wants its own private LANs, often several, and some reuse the very same IP addresses as
a neighbor. On a classic Layer 2 network, every one of those private LANs is a VLAN, and every
virtual machine's MAC address has to be learned by the switch above its rack.

RFC 7348, the document that describes VXLAN, names three walls that design hits (§3). STP blocks redundant links, so the operator pays for ports and
cables that carry nothing. The 12-bit VLAN ID allows about 4,094 segments, which the RFC calls
"often inadequate" for a multi-tenant cloud. And each top-of-rack switch must learn the MAC of every
virtual machine behind it, possibly hundreds per server. When its table fills, it may stop learning and
flood frames for unknown destinations.

Why not simply route everything, then? The RFC considers that too. Two tenants may use the same IP
addresses, so the provider would still need some other way to keep them apart. And some customers
need Layer 2, or protocols that aren't IP
([RFC 7348 §3.2](https://www.rfc-editor.org/rfc/rfc7348.html#section-3.2)).

The answer was **to carry each tenant's Ethernet frames inside UDP and IP between tunnel endpoints,
tagged with a 24-bit VXLAN Network Identifier (VNI), room for about 16 million segments** (§4). The
network in between is then routed: no STP blocks a link, and the switches in the middle never see
a tenant's MAC. That is the courier pouch above, and the header that carries the VNI is next.

#### Where the tunnel ends

The RFC's authors pictured the VTEP inside the server, in the hypervisor that runs the virtual
machines. A physical switch could be one too
([RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4)).
The choice decides who learns what. With the VTEP in the server, even the top-of-rack switch sees only
tunnel addresses, so the third wall is gone. In this module the leaf is the VTEP. The servers then need
no tunnel software and don't know the overlay exists, but the leaf still learns the MAC of every
machine behind it. The relief is for the switches in the middle.

```show
title: Three walls of a Layer 2 data center, and the VXLAN answer
text: Step through the three problems RFC 7348 §3 lists, then the tunnel that replaced them.
simplifies: Two racks and two core switches stand for a whole data center; RFC 7348 lists these limits in general, it does not describe one particular network.
stage:
  nodes:
    core1: {at: [300, 40], kind: switch}
    core2: {at: [700, 40], kind: switch}
    tor1: {at: [300, 220], kind: switch, label: top of rack}
    tor2: {at: [700, 220], kind: switch, label: top of rack}
    vm1: {at: [180, 380], kind: host}
    vm2: {at: [420, 380], kind: host}
    vm3: {at: [700, 380], kind: host}
  links: [tor1-core1, tor1-core2, tor2-core1, tor2-core2, vm1-tor1, vm2-tor1, vm3-tor2]
tables:
  "segment IDs":
    columns: [field, value]
    rows:
      - [ID width, 12-bit VLAN ID]
      - [segments, "about 4,094"]
simulate:
  - caption: Wall 1. Spanning Tree blocks the tor2–core2 link to break the loop. The operator paid for that link, and it carries nothing.
    links: {tor2:core2: blocked}
    ports: {tor2:core2: {text: STP blocked, tone: warn}}
  - caption: Wall 2. A new tenant wants its own segment. A 12-bit VLAN ID gives about 4,094, and in a cloud with hundreds of tenants, each wanting several, they run out.
    send:
      - {from: vm1, to: tor1, label: "new tenant VLAN?", color: "#e8590c", drop: no VLAN ID left}
    tables: {"segment IDs": {set: [[segments, "about 4,094: all used"]]}}
  - caption: Wall 3. tor1 must learn the MAC of every virtual machine behind it. Its table is full, so it stops learning and floods frames for unknown destinations out of every port.
    ports: {tor1:vm1: {text: MAC table full, tone: bad}}
    send:
      - {path: [vm1, tor1, core1, tor2, vm3], label: flooded, color: "#868e96"}
      - {from: tor1, to: vm2, label: flooded, color: "#868e96"}
  - caption: "In the end, RFC 7348 (2014): tunnel endpoints (in the hypervisor, or in a switch) wrap each frame in UDP and IP with a 24-bit VNI, about 16 million segments. The core just routes, so no link is blocked and no VM MAC is learned there."
    links: {tor2:core2: up}
    ports: {tor2:core2: null, tor1:vm1: {text: VTEP, tone: ok}, tor2:vm3: {text: VTEP, tone: ok}}
    send:
      - {path: [vm1, tor1, core2, tor2, vm3], label: VNI 10010 · outer IP, color: "#1c7ed6"}
    tables: {"segment IDs": {set: [[ID width, 24-bit VNI], [segments, "16,777,216"]]}}
```

## The VXLAN packet format

Classic VLAN tags, defined in Institute of Electrical and Electronics Engineers (IEEE) 802.1Q, have two limits. They are 12 bits wide, so there are at most 4,094 segments. And they cannot cross Layer 3 boundaries. **VXLAN** solves both by adding a 50-byte wrapper around the original Ethernet frame (RFC 7348 §5):

```mermaid
block-beta
  columns 5
  OE["Outer Eth<br/>14 B"] OI["Outer IPv4<br/>20 B<br/>VTEP→VTEP"] OU["Outer UDP<br/>8 B<br/>dst 4789"] VX["VXLAN<br/>8 B<br/>I=1 · VNI"] IN["Inner L2 Frame<br/>src/dst MAC + payload"]
```

```figure
type: header
title: VXLAN header, carrying VNI 10010
note: "Layout from RFC 7348 §5."
fields:
  - {name: Reserved flags, short: R, bits: 4, about: "Reserved flag bits, sent as zero"}
  - {name: I flag, short: I, bits: 1, value: 1, about: "Set to 1 when the VNI field is valid"}
  - {name: Reserved flag bits, short: R, bits: 3, about: "Reserved flag bits, sent as zero"}
  - {name: Reserved, bits: 24, about: "Reserved, sent as zero"}
  - {name: VXLAN Network Identifier, short: VNI, bits: 24, value: 10010, highlight: true, about: "Which Layer 2 segment the inner frame belongs to"}
  - {name: Reserved bits, short: R, bits: 8, about: "Reserved, sent as zero"}
```

Read the wrapper from the outside in. Each layer answers a question of its own. Which wire is next? Which leaf is it for? What kind of packet is it, and which path may it take? Which tenant does it belong to? Only the last one is new. The other three reuse headers that every router already understands, which is why the spines need no change:

- **Outer Ethernet (14 bytes):** Hop-by-hop framing between the leaf and its directly attached spine, rewritten at every Layer 3 hop.
- **Outer IPv4 (20 bytes):** Source IP is the ingress VTEP loopback (`10.255.0.11`); destination IP is the egress VTEP loopback (`10.255.0.12`).
- **Outer UDP (8 bytes):** Destination port is **4789** by default, assigned to VXLAN by the Internet Assigned Numbers Authority (IANA) (RFC 7348 §5). Some early versions used other ports, so the RFC asks that it be configurable. The **source port** is *not* fixed. The ingress VTEP hashes the inner frame's headers (inner MACs, IPs, and ports) into a port. The RFC recommends the range `49152–65535`. Spines hash the outer 5-tuple (both addresses, the protocol and both ports) for ECMP. So varying the outer UDP source port spreads different server flows inside the *same* VXLAN tunnel across the spines.
- **VXLAN header (8 bytes):** It holds four things, in order:
  - one byte of flags. Bit 4, counting from 0 at the most significant bit (value `0x08`), is the **`I` flag**, always `1` to mark a valid VNI;
  - three reserved zero bytes;
  - the **24-bit VXLAN Network Identifier (VNI)**, room for 16,777,216 isolated segments (for example, VNI `10010`);
  - one trailing reserved zero byte.

```show
title: The outer UDP source port spreads one tunnel across both spines
text: Two different server conversations between the same two VTEPs.
simplifies: Hash results are made up; the destination port 4789 never changes.
stage:
  nodes:
    spine1: [300, 40]
    spine2: [700, 40]
    leaf1: {at: [300, 220], label: VTEP 10.255.0.11}
    leaf2: {at: [700, 220], label: VTEP 10.255.0.12}
    h1: {at: [300, 380], kind: host}
    h2: {at: [700, 380], kind: host}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, h1-leaf1, h2-leaf2]
simulate:
  - caption: Both conversations travel between the same pair of VTEPs, outer source 10.255.0.11 and destination 10.255.0.12. If the outer UDP ports were fixed, every packet would hash the same way.
  - caption: leaf1 hashes flow A's inner headers into outer source port 51012. The spines' ECMP hash puts that on spine1.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "flow A · sport 51012", color: "#e8590c"}]
  - caption: Flow B's inner headers give source port 60457, and its outer 5-tuple hashes onto spine2. One tunnel, both spines busy.
    send: [{path: [h1, leaf1, spine2, leaf2, h2], label: "flow B · sport 60457", color: "#c2255c"}]
```

#### Why UDP, and what the source port can't do

A tunnel doesn't need UDP. A rival design, Network Virtualization using Generic Routing Encapsulation (NVGRE), put the frame straight into a GRE (Generic Routing Encapsulation) header, which has no ports. It carries a 24-bit network number and, next to it, 8 bits that vary per flow. For load balancing it recommends that routers hash that GRE key, or the headers inside ([RFC 7637 §4.1](https://www.rfc-editor.org/rfc/rfc7637.html#section-4.1)).

VXLAN puts the variation in the UDP source port, where a router that hashes ordinary 5-tuples already looks. The RFC gives load balancing as the reason for the hashed port ([RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5)).

It doesn't say why it chose UDP. For tunnels in general, another RFC notes that firewalls and other middleboxes make new protocol numbers unlikely to be deployable, while a UDP packet can pass through them ([RFC 6935 §1](https://www.rfc-editor.org/rfc/rfc6935.html#section-1)).

The trick has a limit. The same inner headers always give the same source port, so one conversation stays on one path. That keeps its packets in order. It also means one very large transfer can't use two spines at once, however idle the second one is.

### MTU overhead

The wrapper adds 14 + 20 + 8 + 8 = **50 bytes**. It is 54 bytes if the outer link carries an 802.1Q tag, and 70 bytes over IPv6. So a standard 1,500-byte server frame becomes a 1,550-byte outer packet. RFC 7348 §4.3 states that VTEPs MUST NOT fragment VXLAN packets.

A link that can carry only 1,500-byte packets therefore drops them. The RFC recommends setting the Maximum Transmission Unit (MTU) across the whole physical network to fit the larger packets. Jumbo frames (9,000–9,216 bytes) on all leaf-spine links do that with room to spare.

The rule has a gap. A router on the way is allowed to split the packet, but the receiving VTEP may silently throw the pieces away ([RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3)). So a fabric that relies on fragmentation may lose exactly the full-size packets, and nothing reports it. That is what makes this fault confusing: pings and logins work, and file transfers hang.

Find out which MTU your platform enforces. SR Linux doesn't check the IP MTU of VXLAN packets leaving on the fabric, and sets the Don't Fragment flag on the outer header ([Nokia VXLAN guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html)). What limits it is the port MTU: a frame over that is dropped, and not counted ([Nokia MTU guide](https://documentation.nokia.com/srlinux/25-10/books/interfaces/mtu.html)).

<details class="deeper"><summary>Going deeper: the rest of RFC 7348's rules for the envelope</summary>

- **UDP checksum.** The outer UDP checksum *should* be sent as zero (RFC 7348 §5). That RFC doesn't say why. Another one names the general reason for tunnels: a tunnel endpoint may carry many users' traffic, and a second checksum over each packet can be "an unwarranted burden", above all when the packets inside have their own. IPv4 can live with that, because its header has a checksum. The IPv6 header has none, so over IPv6 a zero checksum is only allowed under the conditions of RFC 6935 and RFC 6936 ([RFC 6935 §1](https://www.rfc-editor.org/rfc/rfc6935.html#section-1)).
- **Outer TTL and Differentiated Services Code Point (DSCP).** The outer IP header gets its own Time to Live, decremented by every spine, so a routing loop in the underlay can't keep a VXLAN packet alive forever. Some VTEPs can copy the inner packet's DSCP to the outer header, so the spines can apply quality of service to traffic they can't otherwise see into. RFC 7348 says nothing about either value. SR Linux always starts at 255 (you can see it in the capture near the end) and either copies the DSCP or sets a fixed one.
- **Inner VLAN tags.** RFC 7348 §6.1 says a VTEP should drop inner frames carrying an 802.1Q tag unless configured otherwise: the VNI replaces the VLAN, and the access port's VLAN is removed before encapsulation.
- **Who else does this.** VXLAN wasn't alone. Microsoft described NVGRE in RFC 7637 (September 2015), with the same 24 bits for the network number. In October 2014 the Internet Engineering Task Force's (IETF) problem statement for overlays remarked that yet another format hardly seemed necessary ([RFC 7364 §4.6](https://www.rfc-editor.org/rfc/rfc7364.html#section-4.6)).
- **Why another came anyway.** VXLAN's 8-byte header has room for nothing but the VNI. Generic Network Virtualization Encapsulation (Geneve, RFC 8926, November 2020) uses the same UDP idea with extensible options. Its authors wanted to carry more than a tenant number, such as the port a packet came in on, and not to be outdated by the next change in the control plane ([RFC 8926 §1](https://www.rfc-editor.org/rfc/rfc8926.html#section-1)).
- **What EVPN supports.** EVPN can signal more than one encapsulation: RFC 8365 covers VXLAN, NVGRE, and Multiprotocol Label Switching (MPLS) over GRE.

</details>

```show
title: 1,500 + 50 does not fit in 1,500
text: h1 sends a full-size 1,500-byte packet with the underlay links still at MTU 1,500.
simplifies: Only the leaf1–spine1 link is shown at the low MTU; the rest is the same.
stage:
  nodes:
    spine1: [300, 40]
    spine2: [700, 40]
    leaf1: {at: [300, 220], label: VTEP 10.255.0.11}
    leaf2: {at: [700, 220], label: VTEP 10.255.0.12}
    h1: {at: [300, 380], kind: host}
    h2: {at: [700, 380], kind: host}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, h1-leaf1, h2-leaf2]
start:
  ports: {leaf1:spine1: {text: MTU 1500, tone: warn}}
simulate:
  - caption: A small ping, 100 bytes, becomes 150 bytes with the VXLAN wrapper and crosses the fabric fine.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "150 B outer", color: "#2b8a3e"}]
  - caption: A full 1,500-byte frame becomes a 1,550-byte outer packet. VTEPs must not fragment VXLAN, and the link can't carry it, so it is dropped.
    send: [{path: [h1, leaf1, spine1], label: "1550 B outer", color: "#e8590c", drop: "exceeds MTU 1500"}]
  - caption: With jumbo frames on the underlay links the same packet fits easily.
    ports: {leaf1:spine1: {text: MTU 9214, tone: ok}}
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "1550 B outer", color: "#e8590c"}]
```

```quiz
question: "Small pings between h1 and h2 work across VXLAN, but large file transfers stall. What is the likely cause?"
choices:
  - text: "The underlay MTU is 1,500, so full-size frames plus the 50-byte wrapper are dropped"
    correct: true
    why: "Small packets fit after encapsulation; 1,500-byte ones become 1,550 and VTEPs must not fragment them."
  - text: "A Route Target mismatch"
    why: "An RT mismatch would stop the remote MAC being learned at all, so small pings would fail too."
  - text: "The spines don't know the VNI"
    why: "Spines never need the VNI; only the VTEPs read it."
```

```quiz
question: "Why does leaf1 vary the outer UDP source port instead of always using 4789?"
choices:
  - text: "So spines hashing the outer 5-tuple spread different flows of one tunnel across their uplinks"
    correct: true
    why: "Every packet in the tunnel shares outer IP addresses; the source port is what gives ECMP something to hash on."
  - text: "So leaf2 can tell which VNI the frame belongs to"
    why: "The VNI is in the VXLAN header; the source port carries no meaning to leaf2."
  - text: "Because 4789 is reserved for the destination and can't appear twice"
    why: "Nothing forbids it; the source port varies on purpose, for load spreading."
```

## Why EVPN replaced flood-and-learn VXLAN

The wrapper leaves one question open. Before leaf1 can wrap a frame for h2, it has to know which leaf h2 sits behind. RFC 7348 described the way every Ethernet switch already works: watch the traffic. Broadcasts and frames for unknown destinations went to an underlay IP multicast group ([RFC 7348 §4.2](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.2)), one that every VTEP of the segment had joined. A VTEP that received a packet noted the inner source MAC and the outer source IP address, and from then on knew where that MAC lived ([RFC 7348 §4.1](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.1)).

Its merit is that the VTEPs need no extra protocol between them. It also has three drawbacks:

- it needs multicast in the underlay, for example with Protocol Independent Multicast (PIM), so every router in the fabric keeps multicast state;
- it has to flood before it can learn, so a conversation with an unknown host starts by bothering every VTEP in the segment;
- it has no answer for a server connected to two leaves at once. RFC 7348 doesn't mention the case.

The authors didn't claim learning was the only way. They called it "one type of control scheme" and named others: a central directory the VTEPs ask, or an authority that pushes the mappings out to them ([RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4)). The IETF's problem statement two months later listed another model, extending a routing protocol such as BGP ([RFC 7364 §4.5](https://www.rfc-editor.org/rfc/rfc7364.html#section-4.5)). That is the road EVPN took.

**EVPN** replaces this data-plane flood-and-learn with a control plane in Border Gateway Protocol (BGP), defined in RFC 7432 and RFC 8365. Instead of flooding frames to find a host, each leaf learns local host MACs on its access ports. It advertises them to the other leaves in BGP UPDATE messages. A remote leaf can then install the MAC-to-VTEP mapping without having received a single frame from that host.

The first half still depends on traffic. A leaf must support ordinary Ethernet learning toward its own servers, so a server that has never sent anything is unknown to the whole fabric. Only the second half, from leaf to leaf, has to go through BGP ([RFC 7432 §9](https://www.rfc-editor.org/rfc/rfc7432.html#section-9)).

#### Where EVPN came from

EVPN is older than its use with VXLAN, and it wasn't invented for data centers. Service providers sold Ethernet between a customer's sites with Virtual Private LAN Service (VPLS). VPLS behaves like one big switch: a frame for an unknown destination goes to every other provider router in the service ([RFC 4761 §4.2.3](https://www.rfc-editor.org/rfc/rfc4761.html#section-4.2.3)). It worked and was widely used, but a site connected to two provider routers could use only one of them at a time for a given VLAN. And virtual machines were multiplying the MAC addresses the network had to handle ([RFC 7209 §1](https://www.rfc-editor.org/rfc/rfc7209.html#section-1)).

The answer, EVPN, moved MAC learning into BGP. RFC 7432 defined it for Multiprotocol Label Switching (MPLS) networks, where a label on the packet tells the receiving router which table to use. RFC 8365 then fitted it to VXLAN and similar overlays. The Introduction tells how it came about.

#### Why BGP, and what it costs

The reason RFC 7432 gives for learning through a control plane is control. An operator can decide who learns what, and apply policy to it. A site can use several active connections at once, and the network recovers faster from some failures. The RFC points to BGP's use in IP VPNs as the model: it can keep groups of hosts apart from each other ([RFC 7432 §4](https://www.rfc-editor.org/rfc/rfc7432.html#section-4)).

For overlays, RFC 8365 adds that learning from routes doesn't need the flooding that learning from traffic does, and that route reflectors and filtering limit who has to hear what ([RFC 8365 §4](https://www.rfc-editor.org/rfc/rfc8365.html#section-4)).

The cost is a route for every host. Each server that appears, moves or falls silent becomes a BGP update that reaches every interested leaf. The fabric also gains a dependency. A leaf now believes what BGP tells it, so when a route is missing, late or filtered, forwarding is wrong even though every cable and every port is fine. That is why so much of this module is about reading routes.

#### How BGP carries it

EVPN routes travel in **Multiprotocol BGP (MP-BGP)**, the extension that lets BGP carry more than IPv4 routes. Each kind of route is an address family, named by two numbers. EVPN uses **Address Family Identifier (AFI) 25**, Layer 2 Virtual Private Network (L2VPN), with **Subsequent Address Family Identifier (SAFI) 70**, EVPN.

```show
title: Flood-and-learn versus EVPN for h2's first frame
text: h2 sends to h1 before either leaf has seen traffic from the other.
simplifies: The flood-and-learn half is shown with unicast copies instead of an underlay multicast group.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 220], label: VTEP .11}
    leaf2: {at: [500, 220], label: VTEP .12}
    leaf3: {at: [800, 220], label: VTEP .13}
    h1: {at: [200, 380], kind: host}
    h2: {at: [500, 380], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h2-leaf2]
tables:
  "leaf2: where is h1's MAC?":
    columns: [method, answer]
    rows: []
simulate:
  - caption: Flood-and-learn. leaf2 doesn't know h1's MAC, so it floods h2's frame to every VTEP in the segment, including leaf3, which has no use for it.
    send:
      - {path: [h2, leaf2, spine1, leaf1], label: "unknown unicast", color: "#c92a2a"}
      - {path: [leaf2, spine1, leaf3], label: "unknown unicast", color: "#c92a2a", at: 0.7}
    tables: {"leaf2: where is h1's MAC?": {set: [[flood-and-learn, "flood, then learn from replies"]]}}
  - caption: EVPN. leaf1 learned h1's MAC on its access port and advertised it in a BGP UPDATE long before; the route reflector passed it on.
    send: [{path: [leaf1, spine1, leaf2], label: "type 2 · h1 MAC → .11", color: "#1c7ed6"}]
    tables: {"leaf2: where is h1's MAC?": {set: [[EVPN, "behind VTEP 10.255.0.11"]]}}
  - caption: So h2's first frame goes straight to leaf1 as unicast VXLAN. leaf3 never sees it.
    send: [{path: [h2, leaf2, spine1, leaf1, h1], label: "unicast VXLAN", color: "#e8590c"}]
```

### Underlay vs overlay BGP sessions

Two different things now travel in BGP, and they change at different speeds. The underlay carries a handful of leaf and spine addresses that rarely change. The overlay carries every tenant host. In this module each gets its own kind of session:

- **External BGP (eBGP)** on the `/31` links, only for `ipv4-unicast` underlay loopbacks;
- **Internal BGP (iBGP)** between `system0` loopbacks, only for `evpn`, with the spines acting as **Route Reflectors (RRs)**.

This split has two advantages (the lesson's own reasoning). First, a Route Reflector reflects EVPN routes **without rewriting the BGP next hop**. So `leaf2` receives `leaf1`'s EVPN routes with next hop `10.255.0.11`, the exact VTEP loopback it needs for VXLAN encapsulation. That matters because in EVPN the next hop is not just a direction to send in. It is the address that goes into the outer header.

Second, each leaf peers with *both* reflectors. Losing one spine, or one leaf-spine link, drops only the session to that spine, and the other reflector still carries every route.

The session to the lost spine really does drop. In a valley-free fabric, where no leaf carries traffic between spines, the only path from a leaf to a spine's loopback is the direct link, so the session has no detour to take.

The price is one more set of sessions to configure and watch, and an order of dependence. The overlay sessions run between loopbacks, so they come up only after the underlay has made those loopbacks reachable.

<details class="deeper"><summary>Going deeper: why iBGP needs route reflectors, and what they change</summary>

An iBGP speaker never passes a route learned from one iBGP peer to another iBGP peer (RFC 4271 §9.2). BGP spots a loop by finding its own number in the AS_PATH, and inside one Autonomous System (AS) that attribute doesn't change ([RFC 4271 §5.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.2)). So it can't reveal a loop there. RFC 4271 doesn't say that this is why the rule exists; that link is the lesson's own reasoning.

Without help, every leaf would need a session to every other leaf: 100 leaves means 4,950 sessions. A **route reflector** (RFC 4456) is allowed to break that rule for its *clients*: a route from one client is reflected to all the others. Each leaf then needs only two sessions, one per spine.

The idea dates from RFC 1966 in June 1996, and RFC 4456 is its current version. Its authors, among them T. Bates and R. Chandra, set three aims drawn from running a very large network. It had to be simple to configure, allow a move from a full mesh without redesigning the AS, and work alongside routers that don't know about it ([RFC 4456 §3](https://www.rfc-editor.org/rfc/rfc4456.html#section-3)). The cost is hidden information: a reflector passes on only its best path, so a leaf may never hear about an alternative ([RFC 4456 §11](https://www.rfc-editor.org/rfc/rfc4456.html#section-11)).

Passing routes on brings back the danger the old rule prevented, at least if someone makes a configuration mistake. To stop reflected routes looping between reflectors, the RR adds two attributes:

- **ORIGINATOR_ID**, the router ID of the leaf that first sent the route. A leaf that sees its own ID ignores the route.
- **CLUSTER_LIST**, the cluster IDs of every reflector the route passed. A reflector that sees its own cluster ID ignores it.

Two spines may share a cluster ID, so neither accepts the other's reflection of a route. In this module each has its own.

A reflector should not modify the NEXT_HOP, AS_PATH, LOCAL_PREF or MED of a route it reflects ([RFC 4456 §10](https://www.rfc-editor.org/rfc/rfc4456.html#section-10)). By the same logic, the lesson leaves the Route Targets and the EVPN fields alone too. It also doesn't need a MAC-VRF (a tenant's table of MAC addresses, explained in the next section) or a VTEP itself. It only needs the EVPN address family turned on, which is why the spines in this module stay out of the data plane entirely.

The alternative is to skip iBGP and carry EVPN on the same eBGP sessions as the underlay. That saves a set of sessions, but by default an eBGP speaker advertises its own address as the next hop (RFC 4271 §5.1.3), and the leaves need the original VTEP address.

How a spine is made to keep it depends on the platform. FRRouting (FRR) 10.4 leaves the EVPN next hop unchanged by default ([bgpd.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.c), read, not tested). In SR Linux 25.10 the setting called `next-hop-unchanged` covers only labeled unicast routes, not EVPN. Check the next hop a leaf receives before you build on such a design. This module uses iBGP with reflectors.

</details>

```show
title: The route reflector keeps leaf1's next hop
text: The iBGP EVPN sessions run between loopbacks, through the eBGP underlay.
simplifies: One route through spine1 only; spine2 reflects a second copy the same way.
stage:
  nodes:
    spine1: [300, 40]
    spine2: [700, 40]
    leaf1: {at: [300, 220], label: VTEP 10.255.0.11}
    leaf2: {at: [700, 220], label: VTEP 10.255.0.12}
    h1: {at: [300, 380], kind: host}
    h2: {at: [700, 380], kind: host}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, h1-leaf1, h2-leaf2]
simulate:
  - caption: leaf1 sends a type 2 route over its iBGP EVPN session to spine1, next hop 10.255.0.11.
    send: [{from: leaf1, to: spine1, label: "type 2 · NH 10.255.0.11", color: "#1c7ed6"}]
  - caption: spine1 reflects it to leaf2 unchanged. The next hop is still leaf1's loopback, exactly the VTEP address leaf2 must tunnel to.
    send: [{from: spine1, to: leaf2, label: "type 2 · NH 10.255.0.11", color: "#1c7ed6"}]
  - caption: The leaf1–spine1 link fails. leaf1 can no longer reach spine1's loopback, so that EVPN session drops, but the session to spine2 stays up and spine2 still reflects every route.
    links: {leaf1:spine1: down}
    ports: {leaf1:spine2: {text: carries iBGP, tone: ok}}
```

```quiz
question: "leaf2 receives leaf1's type 2 route through spine1 acting as route reflector. What is the BGP next hop?"
choices:
  - text: "10.255.0.11, leaf1's loopback, because a route reflector doesn't rewrite the next hop"
    correct: true
    why: "iBGP reflection preserves the next hop, which is exactly the VTEP address leaf2 needs to encapsulate to."
  - text: "spine1's loopback, because it sent the UPDATE"
    why: "That would make leaf2 tunnel to spine1, which isn't a VTEP; route reflectors leave the next hop alone."
  - text: "leaf2's own /31 link address to spine1"
    why: "That's the underlay next hop for reaching spine1, not the EVPN next hop of the route."
```

## MAC-VRFs, EVIs, Route Distinguishers, and Route Targets

Suppose two tenants both use the address 192.168.10.10, or a cloned virtual machine gives both the same MAC. All their routes meet in one BGP table on the route reflectors. Two questions then need answers. How does BGP know these are two routes and not one? And how does each leaf know which of them belongs to which tenant?

MPLS Layer 3 VPNs, the BGP service that keeps many customers' routes apart on one provider network, had solved both. RFC 4364 describes the answer. EVPN borrows it and applies it to Layer 2 bridge domains (RFC 7432 §3, §7.9 and §7.10):

- **MAC-VRF:** A per-tenant Layer 2 forwarding table (bridge domain) on a leaf, isolating one tenant's MAC addresses and broadcasts from every other tenant.
- **Ethernet VPN Instance (EVI):** The logical EVPN service spanning all leaves that participate in a tenant's Layer 2 segment (for example, `evi 10` for `tenant-a`).
- **Route Distinguisher (RD):** An 8-byte value put in front of every EVPN route. It makes identical MAC addresses or prefixes from different tenants or leaves unique in BGP. The Type 1 format is `<vtep-ip>:<evi>`, such as `10.255.0.11:10` on `leaf1` and `10.255.0.12:10` on `leaf2`. If two leaves accidentally shared the same RD, a spine Route Reflector would treat their announcements of the same address as competing paths for one route, and hide one of them.
- **Route Target (RT):** An 8-byte BGP Extended Community (such as `target:65500:10010`) that controls **import and export**. A leaf tags its outgoing EVPN routes with its `export-rt`, and imports any incoming EVPN route whose RT matches a local MAC-VRF's `import-rt`.
- **BGP Encapsulation Extended Community:** Carries **Tunnel Type 8 (VXLAN)**, so remote leaves know to encapsulate traffic in VXLAN rather than MPLS. RFC 8365 §5.1.3 has VXLAN leaves include it with every EVPN route. The value is registered in RFC 8365 §12, and the community is defined in RFC 9012.

**Why two identifiers and not one?** The RD looks as if it could do both jobs, since it differs per tenant. RFC 4364 says an RD holds no information about where a route came from or who should receive it. Its only purpose is to keep routes distinct ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)).

Membership belongs to the RT, and that split buys something. A route has exactly one RD but may carry several RTs. RFC 4364 says BGP scales better with one route carrying several attributes than with several routes ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)). A shared service imported by many tenants is the lesson's example of that.

**Why does a VNI sit in a field named after MPLS?** You'll see this in both route types below. EVPN was written for MPLS, where a label tells the receiving router which table to use. A VNI does very similar work on arrival. RFC 8365 gives that likeness as its reason for reusing the field, along with leaving room for VNIs that each leaf picks for itself.

It is also why the encapsulation community is needed. Without it, a receiver assumes the number is an MPLS label, or whatever it was configured to expect ([RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.3)).

```show
title: The Route Target decides who imports a route
text: leaf1 and leaf2 serve tenant-a; leaf3 has a typo in its import-rt.
simplifies: One type 3 route from leaf1; real leaves exchange one per MAC-VRF.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 220], label: VTEP .11}
    leaf2: {at: [500, 220], label: VTEP .12}
    leaf3: {at: [800, 220], label: VTEP .13}
    h1: {at: [200, 380], kind: host}
    h2: {at: [500, 380], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h2-leaf2]
start:
  ports: {leaf3:spine1: {text: "import 65500:10011", tone: warn}}
tables:
  "Who imported leaf1's route?":
    columns: [leaf, MAC-VRF, imported]
    rows: []
simulate:
  - caption: leaf1 sends its route with RD 10.255.0.11:10 and export RT target:65500:10010.
    send: [{from: leaf1, to: spine1, label: "RD .11:10 · RT 65500:10010", color: "#1c7ed6"}]
  - caption: The route reflector sends it to every client. It doesn't look at RTs, it just reflects.
    send:
      - {from: spine1, to: leaf2, label: "RT 65500:10010", color: "#1c7ed6"}
      - {from: spine1, to: leaf3, label: "RT 65500:10010", color: "#1c7ed6"}
  - caption: leaf2's tenant-a MAC-VRF imports target:65500:10010, so it installs the route. leaf3 imports 65500:10011, nothing matches, so the route sits unused and leaf3 never learns leaf1.
    tables: {"Who imported leaf1's route?": {set: [[leaf2, tenant-a, "yes"], [leaf3, tenant-a, "no, RT mismatch"]]}}
    ports: {leaf2:spine1: {text: imported, tone: ok}, leaf3:spine1: {text: RT mismatch, tone: bad}}
```

```quiz
question: "Which value decides whether leaf2 installs leaf1's EVPN route into its tenant-a MAC-VRF?"
choices:
  - text: "The Route Target, matched against the MAC-VRF's import-rt"
    correct: true
    why: "RTs control import and export; a route is installed in every local MAC-VRF whose import-rt matches."
  - text: "The Route Distinguisher, which must equal leaf2's own RD"
    why: "The RD only makes routes unique; leaf1's and leaf2's RDs are meant to differ."
  - text: "The VNI, which must be 10010"
    why: "The VNI tells the data plane which segment a frame belongs to; import is decided by the RT."
```

```quiz
question: "By mistake leaf1 and leaf2 both use RD 10.255.0.11:10, and both advertise the same anycast MAC. What can go wrong?"
choices:
  - text: "The route reflector sees one route with two paths, picks one, and hides the other leaf's announcement"
    correct: true
    why: "The RD is what keeps identical MACs from different leaves distinct in BGP; with equal RDs they collapse into one."
  - text: "Nothing, because the Route Targets still differ"
    why: "RTs control import, not uniqueness; the collision happens in BGP's table before import is considered."
  - text: "The VXLAN packets are dropped for a VNI mismatch"
    why: "The VNIs are unchanged; the problem is in the control plane."
```

<details class="deeper"><summary>Going deeper: auto-derived RDs and RTs, and who filters by RT</summary>

Typing an RD and RT for every MAC-VRF on every leaf invites typos, so they can be derived instead:

- **RD:** RFC 7432 §7.9 recommends a Type 1 RD, the leaf's router ID or VTEP address followed by a per-leaf number for the EVI, for example `10.255.0.11:10`. Unique per leaf by construction.
- **RT:** RFC 8365 §5.1.2.1 defines an automatic format: the 2-byte Autonomous System Number (ASN), then a 4-byte value holding a flag (auto or manual), a type (1 = VXLAN), a domain ID and the 24-bit VNI. Every leaf that uses the same ASN and VNI derives the same RT, so they import each other with no RT typed at all.

  The catch: with a different ASN on every leaf (an eBGP-everywhere design), auto-derived RTs differ. Implementations handle that differently.

  FRR, for one, ignores the ASN part of automatic RTs on import, so its leaves still match ([bgp_evpn.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_evpn.c), read, not tested). SR Linux derives the RT from the ASN and the EVI ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)), so by that rule leaves with different ASNs don't match. Elsewhere you configure a shared RT. RFC 8365 defines the automatic format only with a 2-byte ASN in the global field, so with 4-byte ASNs check what your platform does.

**Route reflectors don't filter by RT.** A plain reflector sends every EVPN route to every client, and each leaf drops what it doesn't import. With thousands of tenants spread across hundreds of leaves, that's a lot of routes received just to be dropped. **RT Constraint** ([RFC 4684](https://www.rfc-editor.org/rfc/rfc4684.html#section-1), November 2006) lets a leaf tell the reflector which RTs it imports, so the reflector only sends those.

The wish list travels in ordinary BGP updates, because, as RFC 4684 §1 puts it, BGP already has the machinery to spread information without loops. You see the absence of RT Constraint as large "received" counts on leaves that serve few tenants.

**One VNI per instance, or all of a tenant's VNIs in one?** Both are allowed, and RFC 8365 weighs them. With one VNI per instance, as in this module, a leaf imports only the routes of the VNIs it uses. The price is an RD and an RT for every VNI, unless they are derived automatically. With one instance per tenant there is less to configure, but leaves also import routes for VNIs they don't have ([RFC 8365 §5.1.2](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.2)).

The two identifiers are older than EVPN. E. Rosen and Y. Rekhter described the Route Distinguisher and the Route Target for MPLS Layer 3 VPNs in RFC 4364, in February 2006 ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1) and [§4.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3)).

</details>

## Route Type 3 and ingress replication

Even with a control plane, some Layer 2 frames have no single destination. This is **Broadcast, Unknown Unicast, and Multicast (BUM)** traffic, such as an initial Address Resolution Protocol (ARP) request (`ff:ff:ff:ff:ff:ff`). On one switch the answer is easy: send it out of every port. Here some listeners are in other racks, behind routers that don't pass a LAN broadcast on.

There are two ways to do it, and they put the work in different places. With underlay multicast, the leaf sends one copy to a group and the routers replicate it, but every router on the way has to keep state for that group. The alternative keeps the spines free of all that and makes the sender do the copying ([RFC 9574 §1](https://www.rfc-editor.org/rfc/rfc9574.html#section-1)). That is **ingress replication** (head-end replication). It sends one unicast VXLAN copy of the BUM frame to each remote VTEP that hosts the same VNI.

Leaves discover that flood list automatically, through **EVPN Route Type 3, Inclusive Multicast Ethernet Tag (IMET)** (RFC 7432 §7.3, RFC 8365 §5.1.3 and §9). You could type that list on every leaf by hand, but then every new leaf means editing all the others. RFC 7432 makes the route mandatory: each member of the instance must send one, so that the rest can include it ([RFC 7432 §11](https://www.rfc-editor.org/rfc/rfc7432.html#section-11)). As soon as a MAC-VRF binds to BGP EVPN, even with zero hosts connected, the leaf originates a Type 3 route. It names no host. It says only "I'm here, and I carry this LAN", with these fields:

- **Route Distinguisher:** `10.255.0.11:10`
- **Ethernet Tag ID:** `0` (RFC 8365 §5.1.3 requires zero in a VLAN-based service, one VNI per MAC-VRF)
- **Originating Router's IP Address:** `10.255.0.11` (the VTEP loopback)
- **Provider Multicast Service Interface (PMSI) Tunnel Attribute:** Tunnel Type `6` (Ingress Replication), carrying VNI `10010` in the 24-bit label field and tunnel endpoint `10.255.0.11`.

```mermaid
sequenceDiagram
  participant L1 as leaf1 (10.255.0.11)
  participant S1 as spine1 (RR)
  participant L2 as leaf2 (10.255.0.12)
  L1->>S1: Type 3 IMET (VNI 10010, RT 65500:10010)
  S1->>L2: Reflect Type 3 IMET (NH 10.255.0.11)
  L2->>S1: Type 3 IMET (VNI 10010, RT 65500:10010)
  S1->>L1: Reflect Type 3 IMET (NH 10.255.0.12)
  Note over L1,L2: Both leaves add each other to VNI 10010 flood list
```

```figure
type: header
title: EVPN Route Type 3, Inclusive Multicast Ethernet Tag, from leaf1
note: "Layout from RFC 7432 §7.3."
fields:
  - {name: Route Type, bits: 8, value: 3, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 17, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.11:10", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: IP Address Length, bytes: 1, value: 32, about: "Length in bits of the address that follows (32 for IPv4)"}
  - {name: Originating Router IP Address, short: Originating Router IP, bytes: 4, value: "10.255.0.11", highlight: true, about: "The leaf's VXLAN tunnel endpoint (VTEP) address; remote leaves add it to their flood list"}
```

<details class="deeper"><summary>Going deeper: the PMSI Tunnel attribute and the multicast alternative</summary>

The Type 3 route itself only says "I am in this EVI". *How* to send flooded traffic to the leaf travels in a separate path attribute, the **Provider Multicast Service Interface (PMSI) Tunnel** attribute, borrowed from multicast VPNs (RFC 6514 §5, February 2012):

| Field | Size | In leaf1's route |
|---|---|---|
| Flags | 1 byte | 0 (no leaf information required) |
| Tunnel Type | 1 byte | 6, Ingress Replication |
| MPLS Label | 3 bytes | 10010, the VNI to use on the copies |
| Tunnel Identifier | variable | `10.255.0.11`, where leaf1 wants to receive the copies |

The same address appears three times: here, in the route's Originating Router field and as the BGP next hop. If they ever differ, it matters which one a leaf floods to. RFC 9574 says RFC 8365 builds the flood list from the next hops of the received Type 3 routes ([RFC 9574 §1](https://www.rfc-editor.org/rfc/rfc9574.html#section-1)). FRR takes the Originating Router's address instead ([bgp_evpn.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_evpn.c), read, not tested). The Nokia guide doesn't say which one SR Linux uses, so check it if the two ever differ.

Tunnel type 6 is what makes the underlay multicast-free. Other values select an underlay multicast tree instead: 3 for a Protocol Independent Multicast Source-Specific Multicast (PIM-SSM) tree, 4 for PIM Sparse Mode, 5 for Bidirectional PIM. With a multicast tree the ingress leaf sends *one* copy and the spines replicate it.

The trade-off is plain arithmetic. With ingress replication, one broadcast in a VNI spread over *N* leaves costs the ingress leaf *N − 1* copies on its uplinks. At 10 leaves that is 9 copies; at 300 leaves it is 299, all leaving through one leaf's uplinks.

RFC 9574 names the conditions under which this stays harmless: ARP is mostly answered locally (ARP suppression, below), addresses are learned through the control plane, and nobody runs multicast applications. When the last one fails, RFC 9574 says that copying a lot of multicast traffic from a hypervisor or a low-performance switch can seriously degrade the sender. That RFC, from May 2024, adds two remedies: a helper that replicates on the leaf's behalf, and leaves that opt out of some kinds of flooding ([RFC 9574 §1](https://www.rfc-editor.org/rfc/rfc9574.html#section-1)).

</details>

When `leaf1` and `leaf2` both import `target:65500:10010`, each adds the other's VTEP address to its VXLAN multicast-destination (flood) list. Now `h1`'s ARP broadcast reaches `h2` across the routed fabric.

```show
title: Type 3 builds the flood list, ingress replication uses it
text: leaf1, leaf2 and leaf3 all bind VNI 10010 to EVPN; h1 sends an ARP request.
simplifies: The route reflector is drawn as one spine, and two of the three type 3 routes are shown.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [200, 220], label: VTEP .11}
    leaf2: {at: [500, 220], label: VTEP .12}
    leaf3: {at: [800, 220], label: VTEP .13}
    h1: {at: [200, 380], kind: host}
    h2: {at: [500, 380], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1, h2-leaf2]
tables:
  "leaf1: VNI 10010 flood list":
    columns: [VTEP]
    rows: []
simulate:
  - caption: As soon as their MAC-VRFs bind to EVPN, even with no hosts, leaf2 and leaf3 each send a type 3 route with a PMSI tunnel attribute, ingress replication, VNI 10010.
    send:
      - {from: leaf2, to: spine1, label: "type 3 · .12 · VNI 10010", color: "#1c7ed6"}
      - {from: leaf3, to: spine1, label: "type 3 · .13 · VNI 10010", color: "#1c7ed6"}
  - caption: Reflected to leaf1, the routes match its import RT, so leaf1 adds both VTEPs to its flood list.
    send: [{from: spine1, to: leaf1, label: "2 × type 3", color: "#1c7ed6"}]
    tables: {"leaf1: VNI 10010 flood list": {set: [["10.255.0.12"], ["10.255.0.13"]]}}
  - caption: h1's ARP request has destination MAC ff:ff:ff:ff:ff:ff. leaf1 sends one unicast VXLAN copy to each VTEP on the list, ingress replication, no underlay multicast.
    send:
      - {from: h1, to: leaf1, label: "ARP request · bcast", color: "#e8590c"}
      - {path: [leaf1, spine1, leaf2], label: "copy · dst .12", color: "#e8590c", at: 0.7}
      - {path: [leaf1, spine1, leaf3], label: "copy · dst .13", color: "#e8590c", at: 0.9}
  - caption: leaf2 delivers its copy to h2. leaf3 has no host on the segment yet, so its copy goes nowhere, the cost of flooding.
    send: [{from: leaf2, to: h2, label: "ARP request", color: "#e8590c"}]
```

```quiz
question: "leaf3 has VNI 10010 bound to EVPN but no hosts connected. Does leaf1 send it copies of h1's broadcasts?"
choices:
  - text: "Yes, because leaf3 sends a type 3 route as soon as the MAC-VRF binds to EVPN"
    correct: true
    why: "Type 3 announces membership in the VNI, not the presence of hosts, so leaf3 is on leaf1's flood list."
  - text: "No, leaves only join the flood list once a host is learned"
    why: "Type 3 is originated with zero hosts; the flood list follows VNI membership."
  - text: "Only if the underlay runs PIM"
    why: "Ingress replication needs no multicast; leaf1 sends unicast copies."
```

## Route Type 2 (MAC/IP) and unicast forwarding

The flood list answers "who is in this LAN?". It doesn't say where h2 is. With nothing better, every frame for h2 would be copied to every leaf in the segment. The Type 2 route supplies the missing half: one host, one location.

When `h1` sends that ARP request, `leaf1` learns `h1`'s MAC address locally (`type: learnt`). The entry is subject to normal local MAC aging, such as 300 seconds. `leaf1` immediately originates an **EVPN Route Type 2, MAC/IP Advertisement Route** (RFC 7432 §7.2). Its fields tell a remote leaf which host this is, which LAN it is in, and how to reach it:

- **Route Distinguisher:** `10.255.0.11:10`
- **Ethernet Segment Identifier (ESI):** `00:00:00:00:00:00:00:00:00:00` (names the link to the server; all zeros for a single-homed host, one connected to a single leaf)
- **MAC Address:** `h1`'s 48-bit MAC
- **IP Address (optional):** `192.168.10.10` (included when ARP or Neighbor Discovery (ND) snooping is active)
- **MPLS Label1 field:** carries the 24-bit L2 VNI `10010` (RFC 8365 §5.1.3)
- **BGP Next Hop:** `10.255.0.11` (VTEP loopback)

```figure
type: header
title: EVPN Route Type 2, MAC/IP Advertisement, from leaf1 for h1
note: "Layout from RFC 7432 §7.2."
fields:
  - {name: Route Type, bits: 8, value: 2, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.11:10", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:00:00:00:00:00:00:00:00:00", about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: MAC Address Length, bytes: 1, value: 48, about: "Length in bits of the MAC address that follows"}
  - {name: MAC Address, bytes: 6, highlight: true, about: "The host MAC address being advertised"}
  - {name: IP Address Length, bytes: 1, about: "Length in bits of the IP address that follows: 0, 32 (IPv4) or 128 (IPv6)"}
  - {name: IP Address, bytes: "0-16", value: "192.168.10.10", about: "Optional host IP address: absent, 4 bytes (IPv4) or 16 bytes (IPv6)"}
  - {name: MPLS Label1, bytes: 3, value: 10010, highlight: true, about: "Carries the Layer 2 VNI of the MAC-VRF in EVPN over VXLAN"}
  - {name: MPLS Label2, bytes: "0-3", about: "Optional second label, used for Layer 3 (routed) forwarding"}
```

`leaf2` imports this Route Type 2 into `tenant-a`'s MAC table. The entry has `type: evpn`, destination `vxlan1.10 → vtep 10.255.0.11, vni 10010`, and **`Aging: N/A`**. Remote EVPN MAC entries never age out locally. They stay as long as the BGP route does, normally until the owning leaf withdraws it.

In effect, the timer sits on the one leaf that can judge it, because only the leaf with the host attached sees whether the host still talks (the lesson's own reasoning). It also means that a leaf which loses its BGP sessions sooner or later loses these entries with the routes, however busy the hosts are.

When `h2` answers the ARP, `leaf2` advertises `h2`'s MAC in a Route Type 2 back to `leaf1`. Every later frame between `h1` and `h2` travels as pure **unicast VXLAN**, with no flooding.

What happens to a frame for a MAC that no route describes, such as a host that has never spoken? RFC 7432 leaves flooding it as "an administrative choice" ([RFC 7432 §12](https://www.rfc-editor.org/rfc/rfc7432.html#section-12)). Flood it, and silent hosts stay reachable at the price of copies to everyone. Drop it, and the fabric stays quiet, but a silent host can't be reached until it speaks.

<details class="deeper"><summary>Going deeper: one host, two Type 2 routes, and the second label</summary>

A leaf may advertise *two* Type 2 routes for one host. The first carries only the MAC (IP Address Length 0): it is what the remote MAC table needs. The second carries MAC and IP, once the leaf has learned the host's IP address from ARP or Neighbor Discovery: it feeds the remote leaves' ARP suppression tables and, in routed designs, their host routes. BGP treats them as two different routes because the IP field is part of the route's key. A host with several IP addresses gets one such route for each.

Why send the MAC alone as well? The two facts expire separately. When the leaf's ARP entry for the host times out, the MAC and IP route is withdrawn. With a separate MAC-only route, the fabric still knows where the MAC is ([RFC 7432 §10](https://www.rfc-editor.org/rfc/rfc7432.html#section-10)). So when you count Type 2 routes, don't expect the number of hosts.

The optional **MPLS Label2** field is empty in a pure Layer 2 service. In symmetric Integrated Routing and Bridging (IRB, covered in a later lesson), it carries the tenant's Layer 3 VNI, so a remote leaf can route straight to the host rather than bridge to it.

A Type 2 route's key fields are the RD, the Ethernet Tag, the MAC and the IP (RFC 7432 §7.2); the ESI and labels are not part of the key. Two leaves advertising the same MAC with different RDs are two routes, which is what the leaves see during a move or a duplicate.

</details>

```show
title: Type 2 turns flooding into unicast
text: Continuing from h1's ARP request, both leaves learn locally and advertise.
simplifies: One spine reflects both routes; MAC aging and the ARP reply's own flooding check are not shown. h1's route carries its IP address too; the running lab further down sends only the MAC.
stage:
  nodes:
    spine1: [300, 40]
    spine2: [700, 40]
    leaf1: {at: [300, 220], label: VTEP 10.255.0.11}
    leaf2: {at: [700, 220], label: VTEP 10.255.0.12}
    h1: {at: [300, 380], kind: host}
    h2: {at: [700, 380], kind: host}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, h1-leaf1, h2-leaf2]
tables:
  "leaf2: tenant-a MAC table":
    columns: [MAC, type, destination, aging]
    rows: []
simulate:
  - caption: leaf1 learned h1's MAC on its access port from the ARP request and sends a type 2 route, MAC, IP 192.168.10.10, VNI 10010, next hop 10.255.0.11.
    send: [{path: [leaf1, spine1, leaf2], label: "type 2 · h1", color: "#1c7ed6"}]
    tables: {"leaf2: tenant-a MAC table": {set: [["h1 MAC", evpn, "vtep 10.255.0.11", "N/A"]]}}
  - caption: h2 answers the ARP. leaf2 already knows h1's MAC, so the reply goes as unicast VXLAN to leaf1, no flooding.
    send: [{path: [h2, leaf2, spine2, leaf1, h1], label: "ARP reply · unicast", color: "#c2255c"}]
    tables: {"leaf2: tenant-a MAC table": {set: [["h2 MAC", learned, "local port", "300 s"]]}}
  - caption: leaf2 advertises h2's MAC in its own type 2 route. From now on every frame either way is unicast. The remote entry shows Aging N/A, it stays until leaf1 withdraws it.
    send: [{path: [leaf2, spine1, leaf1], label: "type 2 · h2", color: "#1c7ed6"}]
```

### MAC mobility, duplication detection, and ARP suppression

**MAC mobility.** A virtual machine live-migrates from `leaf1` to `leaf2`, keeping the same MAC address. `leaf2` learns the MAC locally, but it already holds `leaf1`'s Type 2 route for it. Which one is right?

The old leaf can't settle it. It learned the MAC from traffic, and all it notices is silence. And if the machine moves more than once, several withdrawals and new routes may be crossing each other in BGP, so the order of arrival proves nothing either ([RFC 7432 §15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15)).

To break the tie cleanly, `leaf2` advertises a new Type 2 route with the **MAC Mobility Extended Community** (RFC 7432 §15). It carries a **sequence number incremented by 1**, from `0` to `1`. Every leaf prefers the higher sequence number, and `leaf1` withdraws its stale route. Until the new route arrives, the other leaves still send to the old place.

**Duplication detection.** A misconfiguration or a spoofed MAC can make the same MAC bounce between `leaf1` and `leaf2` again and again. Each move raises the sequence number and sends new routes to everyone, with no end in sight. After too many moves (by default 5 within 180 seconds, RFC 7432 §15.1), **MAC duplication detection** steps in. The RFC requires the leaf to alert the operator, and to stop sending and processing routes for that MAC until someone fixes the cause. Real switches differ in how far they go; the fold below has the details.

**ARP suppression.** When leaves advertise both MAC and IP in Route Type 2, a leaf can answer local ARP requests itself, from its EVPN proxy-ARP cache. The broadcast never floods across the fabric (RFC 7432 §10). This is worth doing because an ARP request is for one host but lands on all of them. In a large LAN every machine keeps being interrupted by questions meant for others ([RFC 9161 §1.1](https://www.rfc-editor.org/rfc/rfc9161.html#section-1.1)).

<details class="deeper"><summary>Going deeper: the MAC Mobility community and sticky MACs</summary>

The **MAC Mobility** extended community (RFC 7432 §7.7) is 8 bytes: type `0x06`, sub-type `0x00`, a flags byte, a reserved byte and a 4-byte sequence number. A route with no MAC Mobility community counts as sequence 0. The rules (§15):

1. A leaf that learns locally a MAC for which it holds a remote route advertises its own with sequence = remote sequence + 1.
2. Every leaf picks the route with the highest sequence; on a tie, the route from the leaf with the lowest IP address wins.
3. A leaf that loses the race withdraws its route.

The lowest bit of the flags byte is the **sticky** (static) flag. A MAC that an operator configures as static, because it should never move, is advertised with this flag and sequence 0. A leaf that later learns the same MAC on a local port must alert the operator ([RFC 7432 §15.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-15.2)). The 2014 requirements for EVPN had asked for this, to limit spoofed MAC addresses ([RFC 7209 §11](https://www.rfc-editor.org/rfc/rfc7209.html#section-11)).

**Duplicate detection** (§15.1) counts moves: by default *N* = 5 moves within *M* = 180 seconds marks the MAC duplicate. The RFC's example is two hosts misconfigured with the same address, and its worry is a sequence number that climbs forever.

Implementations handle a duplicate differently:

- **SR Linux 25.10** has detection on by default, with 5 moves in a 3-minute window. It keeps the MAC where it was, drops frames from it on other ports, and starts over after 9 minutes ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bridge-table-mac-duplication.yang)).
- **FRR 10.4** has it on by default too, but only marks the MAC and logs a warning, unless its freeze option is set ([zebra_evpn_mac.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_evpn_mac.c), read, not tested).

</details>

```show
title: A VM moves, the sequence number settles it
text: A virtual machine with MAC vm1 moves from h1's rack on leaf1 to leaf2.
simplifies: The migration itself is not shown; the VM's first frame on leaf2 starts the story.
stage:
  nodes:
    spine1: [300, 40]
    spine2: [700, 40]
    leaf1: {at: [300, 220], label: VTEP 10.255.0.11}
    leaf2: {at: [700, 220], label: VTEP 10.255.0.12}
    h1: {at: [300, 380], kind: host}
    h2: {at: [700, 380], kind: host}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, h1-leaf1, h2-leaf2]
tables:
  "Best route for vm1's MAC":
    columns: [VTEP, MAC Mobility seq]
    rows:
      - [10.255.0.11, "0"]
simulate:
  - caption: After the move, the VM sends a frame on leaf2. leaf2 learns the MAC locally even though it holds leaf1's type 2 route for it.
    send: [{from: h2, to: leaf2, label: "src MAC vm1", color: "#e8590c"}]
  - caption: leaf2 advertises a new type 2 route with the MAC Mobility community, sequence 1, one higher than leaf1's.
    send: [{path: [leaf2, spine1, leaf1], label: "type 2 · vm1 · seq 1", color: "#1c7ed6"}]
    tables: {"Best route for vm1's MAC": {set: [[10.255.0.12, "1"]]}}
  - caption: Every leaf prefers the higher sequence number. leaf1 sees it has lost the MAC and withdraws its stale route.
    send: [{path: [leaf1, spine1, leaf2], label: "WITHDRAW vm1 · seq 0", color: "#c92a2a"}]
    tables: {"Best route for vm1's MAC": {del: [10.255.0.11]}}
```

```quiz
question: "leaf2's MAC table lists h1's MAC as type evpn with Aging N/A. When does that entry go away?"
choices:
  - text: "When leaf1 withdraws its type 2 route"
    correct: true
    why: "Remote EVPN entries follow the BGP route, not a local timer; leaf1's own entry ages, and its withdrawal clears leaf2's."
  - text: "After 300 seconds without traffic from h1"
    why: "That's the local learned entry's aging on leaf1, not the remote evpn entry on leaf2."
  - text: "Never, until leaf2 is rebooted"
    why: "It's removed as soon as leaf1 withdraws the route, for example when h1's MAC ages out on leaf1."
```

```quiz
question: "A VM moves from leaf1 to leaf2 and leaf2 advertises its MAC with sequence number 1. leaf1 still has its route with sequence 0. Which does leaf3 use?"
choices:
  - text: "leaf2's, because the higher MAC Mobility sequence number wins"
    correct: true
    why: "The sequence number orders the moves, so every leaf agrees the newest location is leaf2."
  - text: "leaf1's, because it was learned first"
    why: "Without the sequence number that ambiguity would exist; MAC Mobility exists to resolve it in favor of the newer route."
  - text: "Both, as ECMP"
    why: "A single-homed MAC has one location; sharing it across both would send half the traffic to the old rack."
```

## Seen in a running lab

In `dc-evpn-vxlan-l2-route-type-2-forwarding`, after `h1` (`192.168.10.10` on `leaf1`) pings `h2`
(`192.168.10.20` on `leaf2`), a capture on `spine1`'s link to `leaf1` shows the echo request and
reply in their VXLAN envelopes:

```text
$ labctl capture -c 2 dc-evpn-vxlan-l2-route-type-2-forwarding spine1 e1-1 "udp port 4789"
...
22:31:52.526792 1a:41:02:ff:00:01 > 1a:35:04:ff:00:01, ethertype IPv4 (0x0800), length 148: (tos 0x0, ttl 255, id 11, offset 0, flags [DF], proto UDP (17), length 134)
    10.255.0.11.65509 > 10.255.0.12.4789: VXLAN, flags [I] (0x08), vni 10010
aa:c1:ab:6d:d4:e3 > aa:c1:ab:19:17:7b, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 64, id 64712, offset 0, flags [DF], proto ICMP (1), length 84)
    192.168.10.10 > 192.168.10.20: ICMP echo request, id 5242, seq 1, length 64
22:31:52.527201 1a:35:04:ff:00:01 > 1a:41:02:ff:00:01, ethertype IPv4 (0x0800), length 148: (tos 0x0, ttl 254, id 10, offset 0, flags [DF], proto UDP (17), length 134)
    10.255.0.12.60261 > 10.255.0.11.4789: VXLAN, flags [I] (0x08), vni 10010
aa:c1:ab:19:17:7b > aa:c1:ab:6d:d4:e3, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 64, id 42268, offset 0, flags [none], proto ICMP (1), length 84)
    192.168.10.20 > 192.168.10.10: ICMP echo reply, id 5242, seq 1, length 64
```

Each packet prints as two layers. The outer one runs between the VTEP loopbacks `10.255.0.11` and
`10.255.0.12`, to UDP port `4789`, from a source port the sending leaf picked (`65509` one way,
`60261` the other). `flags [I] (0x08), vni 10010` is the VXLAN header. Inside is `h1`'s untouched
Ethernet frame, 98 bytes. The outer frame is 148 bytes: 98 + 14 + 20 + 8 + 8, the 50 bytes of
overhead this lesson counts. Both packets crossed `spine1`; in this run neither went through `spine2`.

On `leaf1`, the EVPN routes and the MAC table show where that forwarding came from (trimmed):

```text
A:leaf1# show network-instance default protocols bgp routes evpn route-type summary
...
Type 2 MAC-IP Advertisement Routes
...
| u*>   | 10.255.0.12:10   | 0         | AA:C1:AB:19:17:7 | 0.0.0.0          | 10.255.0.1       | 0     | 10.255.0.12      | 10010            | 00:00:00:00:00:00:00:00:00:00 | -                |
|       |                  |           | B                |                  |                  |       |                  |                  |                               |                  |
| *     | 10.255.0.12:10   | 0         | AA:C1:AB:19:17:7 | 0.0.0.0          | 10.255.0.2       | 0     | 10.255.0.12      | 10010            | 00:00:00:00:00:00:00:00:00:00 | -                |
|       |                  |           | B                |                  |                  |       |                  |                  |                               |                  |
...
Type 3 Inclusive Multicast Ethernet Tag Routes
...
| u*>    | 10.255.0.12:10                                | 0          | 10.255.0.12         | 10.255.0.1                                    | 0      | 10.255.0.12                                   |
| *      | 10.255.0.12:10                                | 0          | 10.255.0.12         | 10.255.0.2                                    | 0      | 10.255.0.12                                   |
...
A:leaf1# show network-instance tenant-a bridge-table mac-table all
...
| AA:C1:AB:19:17:7B  | vxlan-interface:vxlan1.10 vtep:10.255.0.12 vni:10010    | 8384148359 | evpn            | true    | N/A    | 2026-12-09T04:30:29.000Z                                |
| AA:C1:AB:6D:D4:E3  | ethernet-1/3.0                                          | 5          | learnt          | true    | 300    | 2026-12-09T04:30:27.000Z                                |
...
A:leaf1# show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination
...
| 10.255.0.12  | 10010      | 8384148359        | BUM                  | up                 |
```

`leaf2` originated one Route Type 2 for `h2`'s MAC (RD `10.255.0.12:10`, next hop `10.255.0.12`,
label `10010`, the VNI) and one Route Type 3.

`leaf1` hears each twice, once through each spine
(`neighbor 10.255.0.1` and `10.255.0.2`), and uses one (`u*>`). The IP column is `0.0.0.0`: this
Layer 2-only service advertises the MAC without an IP. The all-zero ESI means a single-homed host.

In the MAC table, `h1`'s MAC is `learnt` on the local port with a 300-second aging timer, while `h2`'s is
type `evpn`, installed from the route with no aging (`N/A`) and pointing at the VTEP and VNI.
The Route Type 3 built the flooding list: one ingress replication destination, `10.255.0.12`, for
BUM traffic.

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| Local host MAC is `learnt`, but remote host MAC never appears and pings fail | Route Target mismatch (`export-rt` / `import-rt`) or `bgp-evpn` not enabled on one leaf | VXLAN flood list (`multicast-destinations`) and EVPN Route Type 3 table |
| Flood list contains the remote VTEP, but VXLAN packets are dropped on the remote leaf | VNI mismatch (`10010` vs `10011`) between the two leaves | `vxlan-interface` ingress VNI vs egress VNI in Route Type 3 / Type 2 |
| Small pings work across VXLAN, but large Transmission Control Protocol (TCP) transfers stall | A fabric link whose MTU leaves no room for the 50-byte VXLAN wrapper | Port MTU and IP MTU on every fabric link, and `ping -M do -s 1472` |
| Same MAC bounces between `learnt` and `evpn` on two leaves | Spoofed MAC, Layer 2 loop outside the fabric, or missing ESI on a dual-homed host | MAC table entries and EVPN Route Type 2 sequence numbers |

## Summary

- An overlay carries virtual networks across a routed fabric. The leaf wraps each frame in a packet to another leaf, and the spines forward on the outer address alone.
- VXLAN adds 50 bytes of headers and a 24-bit VNI, room for about 16 million segments. The fabric's MTU must fit the larger packets, because a tunnel endpoint must not fragment them.
- The outer UDP source port is a hash of the inner headers. It spreads flows over the spines, but one flow always stays on one path.
- EVPN replaces flood-and-learn between the leaves with BGP. A leaf learns its own hosts from traffic and announces them to the others.
- In this module, EVPN runs on iBGP sessions between loopbacks. The spines reflect the routes without changing the next hop, which is the address for the outer header.
- The Route Distinguisher keeps routes distinct in BGP, and the Route Target decides which leaf imports them.
- Route Type 3 says which leaves belong to a LAN and builds the flood list. Route Type 2 says where one host is, so its traffic travels as unicast.
- When a host moves, a higher sequence number settles which leaf owns its MAC. Duplicate detection stops a MAC that keeps bouncing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Overlay | Virtual networks stretched on top of an existing IP fabric | Separating the overlay from the underlay |
| VTEP | The tunnel endpoint that wraps and unwraps frames; in this module, the leaf | Separating the overlay from the underlay |
| VNI | The 24-bit number that tags each tenant's segment | Why VXLAN was written |
| Flood-and-learn | Finding hosts by flooding frames and watching where traffic comes from | Why EVPN replaced flood-and-learn VXLAN |
| Route reflector | An iBGP speaker that passes a client's routes on to the other clients | Underlay vs overlay BGP sessions |
| MAC-VRF | A per-tenant Layer 2 forwarding table on a leaf | MAC-VRFs, EVIs, Route Distinguishers, and Route Targets |
| Route Distinguisher (RD) | An 8-byte value that makes identical addresses from different tenants or leaves unique in BGP | MAC-VRFs, EVIs, Route Distinguishers, and Route Targets |
| Route Target (RT) | A community that controls which MAC-VRF imports a route | MAC-VRFs, EVIs, Route Distinguishers, and Route Targets |
| Ingress replication | The sending leaf makes one unicast copy of a flooded frame per remote VTEP | Route Type 3 and ingress replication |
| Route Type 3 (IMET) | The route by which a leaf says that it carries a LAN | Route Type 3 and ingress replication |
| Route Type 2 (MAC/IP) | The route that announces one host and the leaf it sits behind | Route Type 2 (MAC/IP) and unicast forwarding |
| MAC mobility | The sequence number by which the newest location of a MAC wins | MAC mobility, duplication detection, and ARP suppression |

## Check your understanding

1. A server sends a 1,500-byte IPv4 packet inside an Ethernet frame (1,514 bytes without Frame Check Sequence (FCS)). How big is the outer IPv4 packet on a leaf-spine link after VXLAN encapsulation, and why must the underlay MTU be higher than 1,500 bytes?

   <details class="deeper"><summary>Answer</summary>

   The VXLAN wrapper adds 50 bytes total (14 outer Ethernet + 20 outer IPv4 + 8 UDP + 8 VXLAN), making the outer IPv4 packet 1,550 bytes (1,564 bytes including the outer Ethernet header). Because VTEPs do not fragment VXLAN packets, a link that carries no more than 1,500 bytes drops full-sized server frames.

   </details>

2. Why does the ingress VTEP hash the inner frame to choose a dynamic outer UDP source port while keeping the destination port fixed at `4789`?

   <details class="deeper"><summary>Answer</summary>

   Spines hash the outer 5-tuple (outer IPs, UDP protocol, outer source and destination ports) for ECMP. Since all traffic between `leaf1` and `leaf2` shares the same outer IPs and destination port `4789`, varying the outer source port per inner flow is what spreads traffic across the spines.

   </details>

3. What happens on `leaf1` if `leaf1` and `leaf2` both configure `evi 10` and `vni 10010`, but `leaf1` uses `target:65500:10010` while `leaf2` uses `target:65500:10020`?

   <details class="deeper"><summary>Answer</summary>

   Neither leaf imports the other's Route Type 3 (IMET) or Route Type 2 (MAC/IP) routes. `leaf1`'s VXLAN flood list stays empty, ARP broadcasts never cross the fabric, and `h1` cannot reach `h2`.

   </details>

4. Why do remote EVPN MAC entries display `Aging: N/A` in a leaf's bridge table?

   <details class="deeper"><summary>Answer</summary>

   Because remote MACs are controlled by BGP EVPN, not data-plane timers. Only the locally attached leaf ages out a silent host; when it does, it sends a BGP Route Type 2 withdrawal to remove the entry everywhere else.

   </details>

## Where you'll see this

- `dc-evpn-vxlan-l2-evpn-overlay`: bringing up loopback iBGP EVPN (`AFI 25 / SAFI 70`) sessions to spine Route Reflectors.
- `dc-evpn-vxlan-l2-vxlan-mac-vrf`: building `vxlan1.10` (VNI `10010`) and `mac-vrf tenant-a`.
- `dc-evpn-vxlan-l2-route-type-3-imet`: originating EVPN Route Type 3 (IMET) and inspecting the RD and Route Target.
- `dc-evpn-vxlan-l2-route-type-2-forwarding`: populating the flood list, watching Route Type 2 MAC advertisements, and capturing VXLAN UDP/4789 packets.
- `dc-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- RFC 4271, A Border Gateway Protocol 4 (BGP-4): [§5.1.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.3) NEXT_HOP rules for internal and external peers, [§9.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2) iBGP route propagation
- [RFC 4364](https://www.rfc-editor.org/rfc/rfc4364.html): BGP/MPLS IP Virtual Private Networks (VPNs)
- [RFC 4456](https://www.rfc-editor.org/rfc/rfc4456.html): BGP Route Reflection
- [RFC 4684](https://www.rfc-editor.org/rfc/rfc4684.html): Constrained Route Distribution for BGP/MPLS IP VPNs (RT Constraint, November 2006); [§1](https://www.rfc-editor.org/rfc/rfc4684.html#section-1) BGP can already spread this information without loops
- [RFC 6514 §5](https://www.rfc-editor.org/rfc/rfc6514.html#section-5): BGP Encodings and Procedures for Multicast in MPLS/BGP IP VPNs
- [RFC 6935](https://www.rfc-editor.org/rfc/rfc6935.html): IPv6 and UDP Checksums for Tunneled Packets
- [RFC 6936](https://www.rfc-editor.org/rfc/rfc6936.html): Applicability Statement for the Use of IPv6 UDP Datagrams with Zero Checksums
- RFC 7348, Virtual eXtensible Local Area Network (VXLAN): [§3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3) the problem statement: STP blocked links, the 4,094-VLAN limit for multi-tenant clouds, top-of-rack MAC tables and flooding; the August 2014 date and authors' affiliations (Why VXLAN was written), [§4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4) the 24-bit VNI, [§4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3) no fragmentation, [§5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5) the header, UDP ports and checksum, [§6.1](https://www.rfc-editor.org/rfc/rfc7348.html#section-6.1) inner VLAN tags
- RFC 7432, BGP MPLS-Based Ethernet VPN: [§6](https://www.rfc-editor.org/rfc/rfc7432.html#section-6) the Ethernet Tag ID and the VLAN-based service, [§7.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.2) Route Type 2, [§7.3](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.3) Route Type 3, [§7.7](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.7) MAC Mobility community, [§7.9](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.9) RDs, [§7.10](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.10) RTs, [§10](https://www.rfc-editor.org/rfc/rfc7432.html#section-10) ARP suppression, [§15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15) MAC mobility, [§15.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-15.1) duplicate detection
- RFC 8365, A Network Virtualization Overlay Solution Using Ethernet VPN (EVPN): [§5.1.2.1](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.2.1) auto-derived RTs, [§5.1.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.3) VNI in the label field, Encapsulation community, [§9](https://www.rfc-editor.org/rfc/rfc8365.html#section-9) ingress replication, [§12](https://www.rfc-editor.org/rfc/rfc8365.html#section-12) tunnel type registry
- [RFC 8926](https://www.rfc-editor.org/rfc/rfc8926.html): Geneve: Generic Network Virtualization Encapsulation
- [RFC 9012](https://www.rfc-editor.org/rfc/rfc9012.html): The BGP Tunnel Encapsulation Attribute

Sources for the history, the design reasons and the platform behavior:

- RFC 4271, BGP-4: [§5.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.2) AS_PATH stays the same inside an AS
- RFC 4364, BGP/MPLS IP VPNs (E. Rosen and Y. Rekhter, February 2006): [§4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1) what the RD is for, [§4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1) what the RT is for, and several RTs on one route
- RFC 4456, BGP Route Reflection (April 2006): [§3](https://www.rfc-editor.org/rfc/rfc4456.html#section-3) the three design aims and where they came from, [§10](https://www.rfc-editor.org/rfc/rfc4456.html#section-10) attributes a reflector shouldn't modify, [§11](https://www.rfc-editor.org/rfc/rfc4456.html#section-11) only the best path is reflected. It lists its 1996 original, RFC 1966, among its references
- RFC 4761, Virtual Private LAN Service (VPLS) Using BGP (January 2007): [§4.2.3](https://www.rfc-editor.org/rfc/rfc4761.html#section-4.2.3) flooding of unknown destinations
- RFC 6935, IPv6 and UDP Checksums for Tunneled Packets: [§1](https://www.rfc-editor.org/rfc/rfc6935.html#section-1) why tunnels use UDP, and why they skip its checksum
- RFC 7209, Requirements for Ethernet VPN (May 2014): [§1](https://www.rfc-editor.org/rfc/rfc7209.html#section-1) the limits of VPLS, [§11](https://www.rfc-editor.org/rfc/rfc7209.html#section-11) sticky MACs
- RFC 7348, VXLAN: [§1](https://www.rfc-editor.org/rfc/rfc7348.html#section-1) it documents a deployed protocol, [§3.2](https://www.rfc-editor.org/rfc/rfc7348.html#section-3.2) why routing alone doesn't separate tenants, [§4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4) where the VTEP sits, and other control schemes, [§4.1](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.1) learning from traffic, [§4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3) MTU and fragments, [§5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5) the port and the hashed source port
- RFC 7364, Problem Statement: Overlays for Network Virtualization (October 2014): [§3.2](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.2) why a moved virtual machine keeps its addresses, [§4.1](https://www.rfc-editor.org/rfc/rfc7364.html#section-4.1) map, encapsulate, forward, [§4.5](https://www.rfc-editor.org/rfc/rfc7364.html#section-4.5) ways to distribute the mappings, [§4.6](https://www.rfc-editor.org/rfc/rfc7364.html#section-4.6) no need for another format
- RFC 7432, BGP MPLS-Based Ethernet VPN (February 2015): [§3](https://www.rfc-editor.org/rfc/rfc7432.html#section-3) MAC-VRF and EVI definitions, [§4](https://www.rfc-editor.org/rfc/rfc7432.html#section-4) why a BGP control plane, [§9](https://www.rfc-editor.org/rfc/rfc7432.html#section-9) local and remote learning, [§10](https://www.rfc-editor.org/rfc/rfc7432.html#section-10) MAC-only routes, one route per IP address, [§11](https://www.rfc-editor.org/rfc/rfc7432.html#section-11) every member must send a Type 3 route, [§12](https://www.rfc-editor.org/rfc/rfc7432.html#section-12) flooding unknown unicast is a choice, [§15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15) why a sequence number, and the tie-break, [§15.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-15.2) sticky MACs
- RFC 7637, NVGRE (Microsoft, September 2015): [§4.1](https://www.rfc-editor.org/rfc/rfc7637.html#section-4.1) load balancing on the GRE key
- RFC 8365, EVPN for Network Virtualization Overlays (March 2018): [§4](https://www.rfc-editor.org/rfc/rfc8365.html#section-4) what EVPN brings to overlays, [§5.1.2](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.2) one VNI or several per instance, [§5.1.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.3) why the VNI uses the MPLS label field, and why the encapsulation community is needed
- RFC 8926, Geneve (November 2020): [§1](https://www.rfc-editor.org/rfc/rfc8926.html#section-1) why another format
- RFC 9161, Operational Aspects of Proxy ARP/ND in EVPN: [§1.1](https://www.rfc-editor.org/rfc/rfc9161.html#section-1.1) ARP broadcasts in a large data center LAN
- RFC 9574, Optimized Ingress Replication Solution for EVPN (May 2024): [§1](https://www.rfc-editor.org/rfc/rfc9574.html#section-1) ingress replication against multicast trees, when each fits, and a flood list built from next hops
- [draft-mahalingam-dutt-dcops-vxlan-00](https://www.ietf.org/archive/id/draft-mahalingam-dutt-dcops-vxlan-00.txt), August 2011: the first VXLAN draft, its authors and their employers
- [draft-sajassi-l2vpn-rvpls-bgp-00](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-rvpls-bgp-00.txt), March 23, 2010: Routed VPLS using BGP
- [draft-raggarwa-mac-vpn-00](https://www.ietf.org/archive/id/draft-raggarwa-mac-vpn-00.txt), March 26, 2010: BGP MPLS Based MAC VPN
- [draft-raggarwa-sajassi-l2vpn-evpn-00](https://www.ietf.org/archive/id/draft-raggarwa-sajassi-l2vpn-evpn-00.txt), October 18, 2010: BGP MPLS Based Ethernet VPN, the joint draft
- [Nokia SR Linux 25.10, VPN Services Guide, "VXLAN v4"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html): IP MTU not checked, the Don't Fragment flag, outer TTL and DSCP
- [Nokia SR Linux 25.10, Interfaces Guide, "MTU"](https://documentation.nokia.com/srlinux/25-10/books/interfaces/mtu.html): port MTU and what happens to larger frames
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html): the RT derived from the AS number and EVI
- [Nokia SR Linux 25.10 data model, srl_nokia-bridge-table-mac-duplication.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bridge-table-mac-duplication.yang): MAC duplication defaults
- [Nokia SR Linux 25.10 data model, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): the next-hop-unchanged setting exists only for labeled unicast
- FRR 10.4.1 source: [bgpd.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.c) EVPN next hop unchanged by default, [bgp_evpn.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_evpn.c) automatic RT matching and the flood address, [zebra_evpn_mac.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_evpn_mac.c) what happens to a duplicate MAC
