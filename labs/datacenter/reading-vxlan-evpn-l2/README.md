# VXLAN encapsulation and EVPN Layer 2

A routed Clos underlay eliminates Spanning Tree Protocol (STP) and unlocks full Equal-Cost Multi-Path (ECMP) bandwidth. But it brings a new constraint: every rack is now a separate Layer 3 (L3) subnet. Many data center workloads still need two servers in different racks to share one Layer 2 (L2) broadcast domain. Examples are clustered databases, live virtual machine migrations, and tenant Local Area Networks (LANs) that span racks.

Two pieces solve it. **Virtual Extensible LAN (VXLAN)** is the data-plane tunnel that carries the frames. **Ethernet Virtual Private Network (EVPN)** is the control plane that tells switches where every host lives.

## Separating the overlay from the underlay

An **overlay** stretches virtual networks on top of an existing Internet Protocol (IP) fabric. The spines never learn a single server Media Access Control (MAC) address or tenant subnet.

Think of sending a sealed letter inside a courier pouch. The server writes an ordinary Ethernet frame addressed to another server. The ingress leaf acts as a **VXLAN Tunnel Endpoint (VTEP)**. It drops that entire frame inside an outer User Datagram Protocol (UDP) and IP packet. The outer packet goes from the leaf's own loopback (`10.255.0.11`) to the remote leaf's loopback (`10.255.0.12`). The spines read only the outer IP addresses and route the pouch like any other IP packet. The egress leaf opens the pouch and delivers the untouched Ethernet frame to the destination server.

The spines hold no tenant state at all. So you can add thousands of virtual networks without touching a single spine configuration.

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
  - caption: spine1 routes on the outer destination address alone. It holds no server MACs and no tenant subnets.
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

The VXLAN specification, RFC 7348 (August 2014), was written by engineers from switch, chip,
hypervisor and operating-system makers, among them Cisco, VMware, Arista, Broadcom and Red Hat. Its
§3 names three walls that design hits. STP blocks redundant links, so the operator pays for ports and
cables that carry nothing. The 12-bit VLAN ID allows about 4,094 segments, which the RFC calls
"often inadequate" for a multi-tenant cloud. And each top-of-rack switch must learn the MAC of every
virtual machine behind it, possibly hundreds per server; when its table fills, it stops learning and
floods frames for unknown destinations.

The answer was **to carry each tenant's Ethernet frames inside UDP and IP between the edge switches,
tagged with a 24-bit VXLAN Network Identifier (VNI), room for about 16 million segments** (§4). The
network in between is then routed: no STP blocks a link, and the switches in the middle never see
a tenant's MAC. That is the courier pouch above, and the header that carries the VNI is next.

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
  - caption: "In the end, RFC 7348 (2014): edge switches wrap each frame in UDP and IP with a 24-bit VNI, about 16 million segments. The core just routes, so no link is blocked and no VM MAC is learned there."
    links: {tor2:core2: up}
    ports: {tor2:core2: null, tor1:vm1: {text: VTEP, tone: ok}, tor2:vm3: {text: VTEP, tone: ok}}
    send:
      - {path: [vm1, tor1, core2, tor2, vm3], label: VNI 10010 · outer IP, color: "#1c7ed6"}
    tables: {"segment IDs": {set: [[ID width, 24-bit VNI], [segments, "16,777,216"]]}}
```

## The VXLAN packet format

Classic Virtual LAN (VLAN) tags, defined in Institute of Electrical and Electronics Engineers (IEEE) 802.1Q, have two limits. They are 12 bits wide, so there are at most 4,094 segments. And they cannot cross Layer 3 boundaries. **VXLAN** solves both by adding a 50-byte wrapper around the original Ethernet frame (Request for Comments (RFC) 7348 §5):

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

Every field in the wrapper has a specific job:

- **Outer Ethernet (14 bytes):** Hop-by-hop framing between the leaf and its directly attached spine, rewritten at every Layer 3 hop.
- **Outer IPv4 (20 bytes):** Source IP is the ingress VTEP loopback (`10.255.0.11`); destination IP is the egress VTEP loopback (`10.255.0.12`).
- **Outer UDP (8 bytes):** Destination port is always **4789**, assigned to VXLAN by the Internet Assigned Numbers Authority (IANA) (RFC 7348 §5). The **source port** is *not* fixed. The ingress VTEP hashes the inner frame's headers (inner MACs, IPs, and ports) into an ephemeral port, typically `49152–65535`. Spines hash the outer 5-tuple for ECMP. So varying the outer UDP source port spreads different server flows inside the *same* VXLAN tunnel evenly across every spine.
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

### MTU overhead

The wrapper adds 14 + 20 + 8 + 8 = **50 bytes**. It is 54 bytes if the outer link carries an 802.1Q tag, and 70 bytes over IPv6. So a standard 1,500-byte server frame becomes a 1,550-byte outer packet. RFC 7348 §4.3 states that VTEPs MUST NOT fragment VXLAN packets. If the underlay Maximum Transmission Unit (MTU) is left at 1,500 bytes, the spines drop the oversized packets. Production fabrics therefore configure jumbo frames (9,000–9,216 bytes) on all leaf-spine underlay links.

<details class="deeper"><summary>Going deeper: the rest of RFC 7348's rules for the envelope</summary>

- **UDP checksum.** Over IPv4 the outer UDP checksum *should* be sent as zero (RFC 7348 §5), so VTEPs don't have to compute a checksum over the whole frame; the inner frame carries its own protection. Over IPv6 a zero checksum is only allowed under the conditions of RFC 6935 and RFC 6936.
- **Outer TTL and Differentiated Services Code Point (DSCP).** The outer IP header gets its own Time to Live, decremented by every spine, so a routing loop in the underlay can't keep a VXLAN packet alive forever. Some VTEPs can copy the inner packet's DSCP to the outer header, so the spines can apply quality of service to traffic they can't otherwise see into; RFC 7348 leaves this to the implementation.
- **Inner VLAN tags.** RFC 7348 §6.1 says a VTEP should drop inner frames carrying an 802.1Q tag unless configured otherwise: the VNI replaces the VLAN, and the access port's VLAN is removed before encapsulation.
- **Who else does this.** VXLAN's 8-byte header has room for nothing but the VNI. Generic Network Virtualization Encapsulation (Geneve, RFC 8926) uses the same UDP idea with extensible options and is the default in several cloud and hypervisor networks. EVPN can signal more than one encapsulation: RFC 8365 covers VXLAN, Network Virtualization using Generic Routing Encapsulation (GRE), and Multiprotocol Label Switching (MPLS) over GRE.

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

RFC 7348 originally described VXLAN with no control plane at all. Leaves flooded unknown unicast and broadcast frames over underlay IP multicast groups. They learned remote MAC addresses by reading the inner source MAC and the outer source IP of each incoming VXLAN packet. That approach had three major drawbacks:

- it required running Protocol Independent Multicast (PIM) across the entire underlay;
- it flooded every unknown destination across the fabric;
- it offered no loop-free active-active multihoming.

**EVPN** replaces this data-plane flood-and-learn with a control plane in Border Gateway Protocol (BGP), defined in RFC 7432 and RFC 8365. Instead of flooding frames to find a host, each leaf learns local host MACs on its access ports. It advertises them to the other leaves in BGP UPDATE messages. Every remote leaf installs the MAC-to-VTEP mapping before the first packet even leaves the remote server.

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

In a Clos fabric, leaves commonly run two kinds of BGP session:

- **External BGP (eBGP)** on the `/31` links, only for `ipv4-unicast` underlay loopbacks;
- **Internal BGP (iBGP)** between `system0` loopbacks, only for `evpn`, with the spines acting as **Route Reflectors (RRs)**.

Loopback iBGP with spine Route Reflectors has two advantages. First, a Route Reflector reflects EVPN routes **without rewriting the BGP next hop**. So `leaf2` receives `leaf1`'s EVPN routes with next hop `10.255.0.11`, the exact VTEP loopback it needs for VXLAN encapsulation. Second, each leaf peers with *both* reflectors. Losing one spine, or one leaf-spine link, drops only the session to that spine, and the other reflector still carries every route.

The session to the lost spine really does drop. In a valley-free fabric, the only path from a leaf to a spine's loopback is the direct link, so the session has no detour to take.

<details class="deeper"><summary>Going deeper: why iBGP needs route reflectors, and what they change</summary>

An iBGP speaker never passes a route learned from one iBGP peer to another iBGP peer (RFC 4271 §9.2), because iBGP has no AS_PATH growth to stop loops. Without help, every leaf would need a session to every other leaf: 100 leaves means 4,950 sessions. A **route reflector** (RFC 4456) is allowed to break that rule for its *clients*: a route from one client is reflected to all the others. Each leaf then needs only two sessions, one per spine.

To stop reflected routes looping between reflectors, the RR adds two attributes:

- **ORIGINATOR_ID**, the router ID of the leaf that first sent the route. A leaf that sees its own ID drops the route.
- **CLUSTER_LIST**, the cluster IDs of every reflector the route passed. A reflector that sees its own cluster ID drops it.

Two spines may share a cluster ID, so neither accepts the other's reflection of a route; giving each its own ID is just as common.

A reflector changes nothing else: not the next hop, not the Route Targets, not the EVPN fields. It also doesn't need a MAC-VRF or a VTEP itself. It only needs the EVPN address family turned on, which is why the spines in this module stay out of the data plane entirely.

Some fabrics skip iBGP and carry EVPN on the same eBGP sessions as the underlay. That works, but on eBGP a spine by default advertises its own address as the next hop (RFC 4271 §5.1.3). The leaves need the original VTEP address, so the spines must be told to leave it alone (for example `next-hop-unchanged`). Either design is common; this module uses iBGP with reflectors.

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

EVPN borrows the multi-tenant machinery of Multiprotocol Label Switching (MPLS) Layer 3 VPNs (RFC 4364), the BGP service that keeps many customers' routes apart on one provider network. It applies that machinery to Layer 2 bridge domains (RFC 7432 §6, §7.9):

- **MAC-VRF:** A per-tenant Layer 2 forwarding table (bridge domain) on a leaf, isolating one tenant's MAC addresses and broadcasts from every other tenant.
- **Ethernet VPN Instance (EVI):** The logical EVPN service spanning all leaves that participate in a tenant's Layer 2 segment (for example, `evi 10` for `tenant-a`).
- **Route Distinguisher (RD):** An 8-byte value put in front of every EVPN route. It makes identical MAC addresses or prefixes from different leaves unique in BGP. The Type 1 format is `<vtep-ip>:<evi>`, such as `10.255.0.11:10` on `leaf1` and `10.255.0.12:10` on `leaf2`. If two leaves accidentally shared the same RD, a spine Route Reflector would treat their announcements as competing paths for one route and hide one of them.
- **Route Target (RT):** An 8-byte BGP Extended Community (such as `target:65500:10010`) that controls **import and export**. A leaf tags its outgoing EVPN routes with its `export-rt`, and imports any incoming EVPN route whose RT matches a local MAC-VRF's `import-rt`.
- **BGP Encapsulation Extended Community:** Carries **Tunnel Type 8 (VXLAN)**, so remote leaves know to encapsulate traffic in VXLAN rather than MPLS. RFC 8365 §5.1.3 requires it on every EVPN route. The value is registered in RFC 8365 §12, and the community is defined in RFC 9012.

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

Typing an RD and RT for every MAC-VRF on every leaf invites typos, so most implementations can derive them:

- **RD:** RFC 7432 §7.9 recommends a Type 1 RD, the leaf's router ID or VTEP address followed by a per-leaf number for the EVI, for example `10.255.0.11:10`. Unique per leaf by construction.
- **RT:** RFC 8365 §5.1.2.1 defines an automatic format: the 2-byte Autonomous System Number (ASN), then a 4-byte value holding a flag (auto or manual), a type (1 = VXLAN), a domain ID and the 24-bit VNI. Every leaf that uses the same ASN and VNI derives the same RT, so they import each other with no RT typed at all.

  The catch: with a different ASN on every leaf (an eBGP-everywhere design), auto-derived RTs differ. Implementations handle that differently. FRRouting (FRR), for one, compares only the VNI part of automatic RTs on import, so its leaves still match. Elsewhere you configure a shared RT. RFC 8365 also limits the automatic format to 2-byte ASNs; with 4-byte ASNs the RT must be set by hand.

**Route reflectors don't filter by RT.** A plain reflector sends every EVPN route to every client, and each leaf drops what it doesn't import. With thousands of tenants spread across hundreds of leaves, that's a lot of routes received just to be dropped. **RT Constraint** (RFC 4684) lets a leaf tell the reflector which RTs it imports, so the reflector only sends those. You see the absence of RT Constraint as large "received" counts on leaves that serve few tenants.

</details>

## Route Type 3 and ingress replication

Even with a control plane, some Layer 2 frames have no single destination MAC. This is **Broadcast, Unknown Unicast, and Multicast (BUM)** traffic, such as an initial Address Resolution Protocol (ARP) request (`ff:ff:ff:ff:ff:ff`). Without underlay multicast, a leaf uses **ingress replication** (head-end replication). It sends one unicast VXLAN copy of the BUM frame to each remote VTEP that hosts the same VNI.

Leaves discover that flood list automatically, through **EVPN Route Type 3, Inclusive Multicast Ethernet Tag (IMET)** (RFC 7432 §7.3, RFC 8365 §5.1.3 and §9). As soon as a MAC-VRF binds to BGP EVPN, even with zero hosts connected, the leaf originates a Type 3 route containing:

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

The Type 3 route itself only says "I am in this EVI". *How* to send flooded traffic to the leaf travels in a separate path attribute, the **Provider Multicast Service Interface (PMSI) Tunnel** attribute, borrowed from multicast VPNs (RFC 6514 §5):

| Field | Size | In leaf1's route |
|---|---|---|
| Flags | 1 byte | 0 (no leaf information required) |
| Tunnel Type | 1 byte | 6, Ingress Replication |
| MPLS Label | 3 bytes | 10010, the VNI to use on the copies |
| Tunnel Identifier | variable | `10.255.0.11`, where to send the copies |

Tunnel type 6 is what makes the underlay multicast-free. Other values select an underlay multicast tree instead: 3 for a Protocol Independent Multicast Source-Specific Multicast (PIM-SSM) tree, 4 for PIM Sparse Mode, 5 for Bidirectional PIM. With a multicast tree the ingress leaf sends *one* copy and the spines replicate it.

The trade-off is plain arithmetic. With ingress replication, one broadcast in a VNI spread over *N* leaves costs the ingress leaf *N − 1* copies on its uplinks. At 10 leaves that's nothing; at 300 leaves with chatty ARP and multicast applications it is real bandwidth, and that's when operators turn on ARP suppression (below) or move flooded traffic to underlay multicast.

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

When `h1` sends that ARP request, `leaf1` learns `h1`'s MAC address locally (`type: learnt`). The entry is subject to normal local MAC aging, such as 300 seconds. `leaf1` immediately originates an **EVPN Route Type 2, MAC/IP Advertisement Route** (RFC 7432 §7.2):

- **Route Distinguisher:** `10.255.0.11:10`
- **Ethernet Segment Identifier (ESI):** `00:00:00:00:00:00:00:00:00:00` (all zeros for a single-homed host)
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

`leaf2` imports this Route Type 2 into `tenant-a`'s MAC table. The entry has `type: evpn`, destination `vxlan1.10 → vtep 10.255.0.11, vni 10010`, and **`Aging: N/A`**. Remote EVPN MAC entries never age out locally; they stay installed until the owning leaf withdraws the BGP route.

When `h2` answers the ARP, `leaf2` advertises `h2`'s MAC in a Route Type 2 back to `leaf1`. Every later frame between `h1` and `h2` travels as pure **unicast VXLAN**, with no flooding.

<details class="deeper"><summary>Going deeper: one host, two Type 2 routes, and the second label</summary>

Leaves commonly advertise *two* Type 2 routes per host. The first carries only the MAC (IP Address Length 0): it is what the remote MAC table needs. The second carries MAC and IP, once the leaf has seen the host's ARP or Neighbor Discovery traffic: it feeds the remote leaves' ARP suppression tables and, in routed designs, their host routes. BGP treats them as two different routes because the IP field is part of the route's key. When you count Type 2 routes, expect up to twice the number of hosts.

The optional **MPLS Label2** field is empty in a pure Layer 2 service. In symmetric Integrated Routing and Bridging (IRB, covered in a later lesson), it carries the tenant's Layer 3 VNI, so a remote leaf can route straight to the host rather than bridge to it.

A Type 2 route's key fields are the RD, the Ethernet Tag, the MAC and the IP (RFC 7432 §7.2); the ESI and labels are not part of the key. Two leaves advertising the same MAC with different RDs are two routes, which is how the fabric notices a move or a duplicate.

</details>

```show
title: Type 2 turns flooding into unicast
text: Continuing from h1's ARP request, both leaves learn locally and advertise.
simplifies: One spine reflects both routes; MAC aging and the ARP reply's own flooding check are not shown.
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

**MAC mobility.** A virtual machine live-migrates from `leaf1` to `leaf2`, keeping the same MAC address. `leaf2` learns the MAC locally, but it already holds `leaf1`'s Type 2 route for it. Which one is right? To break the tie cleanly, `leaf2` advertises a new Type 2 route with the **MAC Mobility Extended Community** (RFC 7432 §15). It carries a **sequence number incremented by 1**, from `0` to `1`. Every leaf prefers the higher sequence number, and `leaf1` withdraws its stale route.

**Duplication detection.** A misconfiguration or a spoofed MAC can make the same MAC bounce between `leaf1` and `leaf2` again and again. After too many moves (by default 5 within 180 seconds, RFC 7432 §15.1), **MAC duplication detection** freezes the MAC and stops advertising it. That way control-plane churn cannot overwhelm the fabric.

**ARP suppression.** When leaves advertise both MAC and IP in Route Type 2, a leaf can answer local ARP requests itself, from its EVPN proxy-ARP cache. The broadcast never floods across the fabric (RFC 7432 §10).

<details class="deeper"><summary>Going deeper: the MAC Mobility community and sticky MACs</summary>

The **MAC Mobility** extended community (RFC 7432 §7.7) is 8 bytes: type `0x06`, sub-type `0x00`, a flags byte, a reserved byte and a 4-byte sequence number. A route with no MAC Mobility community counts as sequence 0. The rules (§15):

1. A leaf that learns locally a MAC for which it holds a remote route advertises its own with sequence = remote sequence + 1.
2. Every leaf picks the route with the highest sequence; on a tie, the route from the lowest VTEP address wins.
3. A leaf that loses the race withdraws its route.

The lowest bit of the flags byte is the **sticky** (static) flag. A MAC configured statically, such as a gateway, is advertised as sticky, and other leaves must not accept a move for it: someone else claiming that MAC is treated as an attack, not a migration.

**Duplicate detection** (§15.1) counts moves: by default *N* = 5 moves within *M* = 180 seconds marks the MAC duplicate, and the leaves stop advertising it until an operator clears it or a hold-down expires. It's the fabric's defense against a Layer 2 loop outside it, which would otherwise make the MAC bounce between leaves thousands of times a second and flood BGP with updates.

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
label `10010`, the VNI) and one Route Type 3. `leaf1` hears each twice, once through each spine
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
| Small pings work across VXLAN, but large Transmission Control Protocol (TCP) transfers stall | Underlay MTU left at 1,500 bytes (cannot fit 50-byte VXLAN wrapper) | Underlay interface MTU and `ping -M do -s 1472` |
| Same MAC bounces between `learnt` and `evpn` on two leaves | Spoofed MAC, Layer 2 loop outside the fabric, or missing ESI on a dual-homed host | MAC table entries and EVPN Route Type 2 sequence numbers |

## Check your understanding

1. A server sends a 1,500-byte IPv4 packet inside an Ethernet frame (1,514 bytes without Frame Check Sequence (FCS)). How big is the outer IPv4 packet on a leaf-spine link after VXLAN encapsulation, and why must the underlay MTU be higher than 1,500 bytes?

   <details class="deeper"><summary>Answer</summary>

   The VXLAN wrapper adds 50 bytes total (14 outer Ethernet + 20 outer IPv4 + 8 UDP + 8 VXLAN), making the outer IPv4 packet 1,550 bytes (1,564 bytes including the outer Ethernet header). Because VTEPs do not fragment VXLAN packets, a 1,500-byte underlay drops full-sized server frames.

   </details>

2. Why does the ingress VTEP hash the inner frame to choose a dynamic outer UDP source port while keeping the destination port fixed at `4789`?

   <details class="deeper"><summary>Answer</summary>

   Spines hash the outer 5-tuple (outer IPs, UDP protocol, outer source and destination ports) for ECMP. Since all traffic between `leaf1` and `leaf2` shares the same outer IPs and destination port `4789`, varying the outer source port per inner flow is what spreads traffic evenly across every spine.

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

- RFC 4271, A Border Gateway Protocol 4 (BGP-4): [§5.1.3](https://www.rfc-editor.org/rfc/rfc4271#section-5.1.3) NEXT_HOP rules for internal and external peers, [§9.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.2) iBGP route propagation
- [RFC 4364](https://www.rfc-editor.org/rfc/rfc4364): BGP/MPLS IP Virtual Private Networks (VPNs)
- [RFC 4456](https://www.rfc-editor.org/rfc/rfc4456): BGP Route Reflection
- [RFC 4684](https://www.rfc-editor.org/rfc/rfc4684): Constrained Route Distribution for BGP/MPLS IP VPNs
- [RFC 6514 §5](https://www.rfc-editor.org/rfc/rfc6514#section-5): BGP Encodings and Procedures for Multicast in MPLS/BGP IP VPNs
- [RFC 6935](https://www.rfc-editor.org/rfc/rfc6935): IPv6 and UDP Checksums for Tunneled Packets
- [RFC 6936](https://www.rfc-editor.org/rfc/rfc6936): Applicability Statement for the Use of IPv6 UDP Datagrams with Zero Checksums
- RFC 7348, Virtual eXtensible Local Area Network (VXLAN): [§3](https://www.rfc-editor.org/rfc/rfc7348#section-3) the problem statement: STP blocked links, the 4,094-VLAN limit for multi-tenant clouds, top-of-rack MAC tables and flooding; the August 2014 date and authors' affiliations (Why VXLAN was written), [§4](https://www.rfc-editor.org/rfc/rfc7348#section-4) the 24-bit VNI, [§4.3](https://www.rfc-editor.org/rfc/rfc7348#section-4.3) no fragmentation, [§5](https://www.rfc-editor.org/rfc/rfc7348#section-5) the header, UDP ports and checksum, [§6.1](https://www.rfc-editor.org/rfc/rfc7348#section-6.1) inner VLAN tags
- RFC 7432, BGP MPLS-Based Ethernet VPN: [§6](https://www.rfc-editor.org/rfc/rfc7432#section-6) EVPN instances, [§7.2](https://www.rfc-editor.org/rfc/rfc7432#section-7.2) Route Type 2, [§7.3](https://www.rfc-editor.org/rfc/rfc7432#section-7.3) Route Type 3, [§7.7](https://www.rfc-editor.org/rfc/rfc7432#section-7.7) MAC Mobility community, [§7.9](https://www.rfc-editor.org/rfc/rfc7432#section-7.9) RDs and RTs, [§10](https://www.rfc-editor.org/rfc/rfc7432#section-10) ARP suppression, [§15](https://www.rfc-editor.org/rfc/rfc7432#section-15) MAC mobility, [§15.1](https://www.rfc-editor.org/rfc/rfc7432#section-15.1) duplicate detection
- RFC 8365, A Network Virtualization Overlay Solution Using Ethernet VPN (EVPN): [§5.1.2.1](https://www.rfc-editor.org/rfc/rfc8365#section-5.1.2.1) auto-derived RTs, [§5.1.3](https://www.rfc-editor.org/rfc/rfc8365#section-5.1.3) VNI in the label field, Encapsulation community, [§9](https://www.rfc-editor.org/rfc/rfc8365#section-9) ingress replication, [§12](https://www.rfc-editor.org/rfc/rfc8365#section-12) tunnel type registry
- [RFC 8926](https://www.rfc-editor.org/rfc/rfc8926): Geneve: Generic Network Virtualization Encapsulation
- [RFC 9012](https://www.rfc-editor.org/rfc/rfc9012): The BGP Tunnel Encapsulation Attribute
