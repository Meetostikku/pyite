# VRFs, tunnels and policy-based routing

## Introduction

**What this lesson is about.** Standard Internet Protocol (IP) forwarding makes two strong assumptions:

1. Every router keeps **one** routing table, for all its interfaces.
2. Every forwarding decision depends **only** on the packet's destination IP address.

Real networks break both, regularly. Two tenants reuse the same private addresses. Private traffic must cross a transit network that knows nothing about it. Business policy wants traffic steered by its source or its protocol.

This lesson explains the three tools for those cases: Virtual Routing and Forwarding (VRF), IP tunneling, and Policy-Based Routing (PBR).

**Where VRFs came from: separate tables per customer.** Separate tables for customers who reuse the same addresses appear in a service-provider design: Request for Comments (RFC) 2547, "BGP/MPLS VPNs", published in March 1999 by E. Rosen and Y. Rekhter of Cisco Systems, on Virtual Private Networks (VPNs) built with the Border Gateway Protocol (BGP) and Multiprotocol Label Switching (MPLS). It assumed that two customers' networks "may have overlapping address spaces", and gave each provider edge router "per-site forwarding tables", consulted only for packets that arrive from a site tied to that table ([RFC 2547 §1.3, §3](https://www.rfc-editor.org/rfc/rfc2547.html#section-3)). Its successor, RFC 4364 of February 2006, named them "VPN Routing and Forwarding tables", or VRFs; there the V stands for Virtual Private Network ([RFC 4364 §3](https://www.rfc-editor.org/rfc/rfc4364.html#section-3)).

On Linux, the VRF driver's source file carries 2015 copyright lines for Cumulus Networks, Shrijeet Mukherjee and David Ahern ([Linux vrf.c](https://github.com/torvalds/linux/blob/master/drivers/net/vrf.c)).

**Where tunnels came from: GRE.** RFC 1701, the first specification of Generic Routing Encapsulation (GRE), was published in October 1994, by Stan Hanks of NetSmiths and Tony Li, Dino Farinacci and Paul Traina of Cisco Systems. Before it, Novell's protocol inside IP was RFC 1234 in 1991, and amateur packet radio's link protocol inside IP was RFC 1226 the same year. Others were proposed for carrying IP inside IP. RFC 2784 followed in March 2000.

**IP-in-IP.** IP-in-IP has a different origin: mobility. RFC 2003 (October 1996, C. Perkins of International Business Machines (IBM)) says the Mobile IP working group had chosen encapsulation to deliver datagrams from a mobile node's "home network" to an agent near wherever the node currently is ([RFC 2003 §2](https://www.rfc-editor.org/rfc/rfc2003.html#section-2)). It also explains why a tunnel beats IP's loose source routing option for steering a packet: source routing has unsolved security problems, routers of the time had performance problems forwarding packets with IP options, and firewalls may drop source-routed packets.

**Where PBR came from.** PBR is an old idea, and so is the warning that comes with it. In June 1989, H-W. Braun of Merit compared models of policy-based routing in RFC 1104. One of them, policy-based packet filtering and forwarding, is what this lesson describes: enforcing flows of traffic "on a per packet basis". His main concerns were cost. For tight policies, "each packet to be forwarded would need to be verified against a policy data base", which he expected to hurt router performance, and the sheer number of policies could mean "a very high administrative effort" ([RFC 1104 §5](https://www.rfc-editor.org/rfc/rfc1104.html#section-5)).

**Where this lesson fits.** This is the module's fourth and last deeper reading, after the labs on gateways and route choice. You build each of the three tools in the next three labs: `routing-vrf-lite`, `routing-tunnels` and `routing-pbr`. The module then ends with `routing-troubleshooting`.

## Before you start

This reading goes deeper into ideas from the module's first lesson, Routing basics. You should already know:

- how a router looks up a packet's destination in its routing table, and that the longest matching prefix wins;
- what the Routing Information Base (RIB) and the Forwarding Information Base (FIB) hold;
- what a virtual LAN (VLAN) is, and that a tag in the Ethernet frame names it;
- what the Maximum Transmission Unit (MTU) of a link is, and how Path MTU Discovery finds the smallest one on a path.

## Multiple routing tables: VRFs and VRF-lite

```play
show: next
say: >-
  Private IPv4 addresses, from RFC 1918, are reused everywhere. So when a service provider connects two
  customers, or a company acquires a partner, both sides may use 192.168.1.0/24. One routing table can't hold
  two different destinations for that prefix: the router would have no way to know which customer owns
  192.168.1.10. A Virtual Routing and Forwarding instance, a VRF, solves this. It slices one physical router
  into several independent virtual routers, like one building split into separate, locked flats. Each VRF has
  its own Routing Information Base, its own Forwarding Information Base, and its own set of interfaces. Here r1
  binds its Red port to VRF red, and its Blue port to VRF blue. A packet from red1 arrives on the Red port, for
  192.168.2.10. r1 looks up the destination only in VRF red, and the packet leaves toward red2. An
  identical-looking packet from blue1 arrives on the Blue port, with the same source and destination. This time
  r1 looks in VRF blue, so the packet leaves toward blue2. The ingress interface, not the address, decides the
  table.
card: [0, ~, ~, ~, ~, ~, ~, 1, ~, 2, ~, ~]
mark: [(none), [red1, blue1, "192.168.1.0/24"], ~, r1, ~, ["192.168.1.0/24", Red port, Blue port, "192.168.2.0/24", Red server port, Blue server port], [Red port, Blue port], [red1, Red port], [r1, Red server port, red2], [blue1, Blue port], [r1, Blue server port, blue2], [Red port, Blue port]]
```

The private IPv4 address blocks (RFC 1918: `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`) are reused everywhere. So when a service provider connects two customers, or a company acquires a partner, both sides can end up using `192.168.1.0/24`. One routing table can't hold two different destinations for `192.168.1.0/24`. The router would have no way to know which customer owns `192.168.1.10`.

A **VRF** instance solves this. It slices one physical router into several independent virtual routers. Each VRF has its own Routing Information Base (RIB), its own Forwarding Information Base (FIB), and its own set of interfaces and subinterfaces. When a packet arrives on an interface bound to VRF `blue`, the router looks up the destination *only* in `blue`'s FIB. Traffic does not cross into VRF `red` unless routes are leaked on purpose, even if both use identical IP addresses. It's like one building split into separate, locked flats.

```show
title: Two tenants, one address, two tables
text: red1 and blue1 both use 192.168.1.10. r1 binds its Red port to VRF red and its Blue port to VRF blue.
simplifies: One router, two hosts; the lab's second router comes in the next card.
stage:
  nodes:
    red1: {at: [60, 40], kind: host, label: "192.168.1.10"}
    blue1: {at: [60, 230], kind: host, label: "192.168.1.10"}
    r1: {at: [330, 135]}
    red2: {at: [600, 40], kind: host, label: "red server"}
    blue2: {at: [600, 230], kind: host, label: "blue server"}
  links: [red1-r1, blue1-r1, r1-red2, r1-blue2]
tables:
  "r1: VRF red":
    columns: [prefix, interface]
    rows: [["192.168.1.0/24", Red port], ["192.168.2.0/24", Red server port]]
  "r1: VRF blue":
    columns: [prefix, interface]
    rows: [["192.168.1.0/24", Blue port], ["192.168.2.0/24", Blue server port]]
simulate:
  - caption: A packet arrives on r1's Red ingress interface. r1 looks up destination 192.168.2.10 only in VRF red, and it egresses toward red2.
    send: [{path: [red1, r1, red2], label: "src 192.168.1.10", color: "#c92a2a"}]
  - caption: An identical-looking packet arrives on the Blue ingress interface. Same source and destination addresses, but r1 looks in VRF blue, so it egresses toward blue2. The ingress interface, not the address, decides the table.
    send: [{path: [blue1, r1, blue2], label: "src 192.168.1.10", color: "#1c7ed6"}]
```

```play
show: next
say: >-
  The same thing happens on a real router, in a run of the routing-vrf-lite lab. r1 runs SR Linux, which calls a
  VRF a network instance, and it has one per tenant: red and blue. Both tables hold 192.168.1.0/24, but on
  different ports: ethernet-1/1.0 in red, and ethernet-1/2.0 in blue. red1's packet for 192.168.2.10 arrives on
  ethernet-1/1.0, so r1 looks only in red. Red's default route sends it out VLAN 10, on ethernet-1/3.10. blue1's
  packet has the same source and destination, but arrives on ethernet-1/2.0, so r1 looks in blue. It leaves by
  VLAN 20, on ethernet-1/3.20, and reaches blue2.
card: [0, ~, 1, 2, ~, 3, ~]
mark: [(none), ["r1: network-instance red", "r1: network-instance blue"], ["192.168.1.0/24", local, ethernet-1/1.0, ethernet-1/2.0], ethernet-1/1.0, ["static, via 10.0.1.0/31", ethernet-1/3.10], ethernet-1/2.0, ["static, via 10.0.2.0/31", ethernet-1/3.20]]
```

```show
title: Two tenants in a real router
text: "From a run of the routing-vrf-lite lab: red1 and blue1 both have 192.168.1.10/24, and so do the two servers, red2 and blue2, at 192.168.2.10. r1 (SR Linux) has one table per tenant."
simplifies: "Two of the six routes in each table and three of their columns; each table also has its own link and host routes."
scene:
  type: table
  from: "routing-vrf-lite run, r1 route tables (SR Linux 25.10.1), traceroute on red1 and blue1"
tables:
  "r1: network-instance red":
    columns: [prefix, kind, out of]
    rows:
      - ["192.168.1.0/24", local, ethernet-1/1.0]
      - ["0.0.0.0/0", "static, via 10.0.1.0/31", ethernet-1/3.10]
  "r1: network-instance blue":
    columns: [prefix, kind, out of]
    rows:
      - ["192.168.1.0/24", local, ethernet-1/2.0]
      - ["0.0.0.0/0", "static, via 10.0.2.0/31", ethernet-1/3.20]
simulate:
  - caption: "Both tables hold 192.168.1.0/24, on different ports. The same addresses can exist twice because each port belongs to one table."
    mark: {"r1: network-instance red": {"192.168.1.0/24": info}, "r1: network-instance blue": {"192.168.1.0/24": info}}
  - caption: "red1's packet for 192.168.2.10 arrives on ethernet-1/1.0, so r1 looks only in red. Red's default route sends it out VLAN 10: red1's traceroute goes 192.168.1.1, 10.0.1.1, then 192.168.2.10, red2."
    mark: {"r1: network-instance red": {"0.0.0.0/0": ok}, "r1: network-instance blue": {"0.0.0.0/0": muted}}
  - caption: "blue1's packet has the same source and destination, but arrives on ethernet-1/2.0, so r1 looks in blue. It leaves by VLAN 20: 192.168.1.1, 10.0.2.1, then 192.168.2.10, which here is blue2."
    mark: {"r1: network-instance blue": {"0.0.0.0/0": ok}, "r1: network-instance red": {"0.0.0.0/0": muted}}
```

```quiz
question: "red1 and blue1 both have 192.168.1.10. How does r1 decide where a reply from the server side should go?"
choices:
  - text: "The reply arrives on an interface bound to one VRF, and r1 looks up 192.168.1.10 only in that VRF's table"
    correct: true
    why: "Each VRF has its own RIB and FIB. The same prefix can exist in both without conflict."
  - text: "It can't: two hosts with one address always conflict"
    why: "They'd conflict in one routing table. VRFs give each tenant its own."
  - text: "It looks at the MAC address in the IP header"
    why: "The IP header has no MAC and no VRF field. The ingress interface's VRF binding decides."
```

<details class="deeper"><summary>Going deeper: how a VRF is built inside Linux and SR Linux</summary>

**Linux** (the FRR routers in these labs) implements a VRF as a special network device, `type vrf`, tied to a routing table number (the VRF driver arrived in kernel 4.3, the "L3 master device" layer in 4.4, and the single `l3mdev` rule described next in 4.8). Enslaving an interface to the VRF device moves its connected routes into that table. A single policy rule, `l3mdev`, makes every packet that arrives on an enslaved interface look up the VRF's table instead of `main`.

Sockets work the same way: a program started with `ip vrf exec red` only sees VRF `red`'s routes, which is how a ping or a routing daemon is run "inside" a VRF. FRR runs one RIB per VRF in zebra and shows it with `show ip route vrf red`.

**SR Linux** calls a VRF a **network instance** of type `ip-vrf`. Its `default` network instance is the global table; `mgmt` is a separate instance created for the management port. Subinterfaces are added to exactly one network instance, and each instance has its own route table, protocols and next-hop groups.

In both, a VRF is purely local. Nothing in an IP packet names the VRF. That's why VRF-lite needs a Virtual LAN (VLAN) tag per VRF on the wire, and why Border Gateway Protocol/Multiprotocol Label Switching (BGP/MPLS) Layer 3 Virtual Private Networks (L3VPNs) carry a label per VRF and a **Route Distinguisher**, an 8-byte value prepended to each prefix in BGP so that `red`'s and `blue`'s identical `192.168.1.0/24` stay distinct (RFC 4364 §4.1).

</details>

The idea comes from service providers, whose customers' networks "may have overlapping address spaces" ([RFC 2547 §1.3](https://www.rfc-editor.org/rfc/rfc2547.html#section-1)).

### Extending VRFs across routers: VRF-lite

```play
zoom: next
say: >-
  A VRF is local to one router, and nothing in an IP packet names the VRF. So to carry several VRFs over one
  cable between two routers, each VRF needs its own tag on the wire. VRF-lite uses IEEE 802.1Q VLAN tags on
  subinterfaces. For example, VLAN 10 carries VRF red, and VLAN 20 carries VRF blue. Each router binds
  subinterface dot 10 to VRF red, and dot 20 to VRF blue. VRF-lite needs no extra control-plane protocol: just
  VRFs, VLANs, and normal routing inside each VRF. Its limit is scale: N tenants across M hops need N times M
  subinterfaces and routing configurations, on every transit link.
mark: [(none), ~, [VLAN 10, VLAN 20], [r1 VRF red, VLAN 10, r2 VRF red, r1 VRF blue, VLAN 20, r2 VRF blue], ~, (none), ~]
```

A VRF is local to one router, and the IP header carries no VRF identifier. So to carry several VRFs over one cable between two routers, each VRF needs its own tag on the wire. **VRF-lite** uses **Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual Local Area Network (VLAN)** tags on subinterfaces. For example, VLAN `10` carries VRF `red` and VLAN `20` carries VRF `blue`. Each router binds subinterface `.10` to VRF `red` and `.20` to VRF `blue`.

```mermaid
flowchart LR
  R1R["r1 VRF red"] ---|"VLAN 10"| R2R["r2 VRF red"]
  R1B["r1 VRF blue"] ---|"VLAN 20"| R2B["r2 VRF blue"]
```

VRF-lite needs no extra control-plane protocol: just VRFs, VLANs, and normal routing inside each VRF. Its limit is scale. `N` tenants across `M` hops need `N × M` subinterfaces and routing configurations, on every transit link.

Service providers get past that limit with Border Gateway Protocol / Multiprotocol Label Switching (BGP/MPLS) Layer 3 Virtual Private Networks (L3VPNs, RFC 4364). They keep VRFs only at the edge routers, and carry a label across a core that knows nothing of the VRFs.

```play
show: next
say: >-
  Here r1 and r2 share one cable. VLAN 10 is Red, and VLAN 20 is Blue. r1 forwards Red's packet out its
  subinterface in VRF red, which tags it VLAN 10. r2 receives it on eth1 dot 10, which belongs to VRF red, and
  delivers it to red2. Blue's packet, with the same addresses, leaves on VLAN 20 and lands in VRF blue on r2.
  Each tenant needs its own subinterface, address pair and routing on every link it crosses.
card: [0, ~, 1, ~, 2, ~]
mark: [[r1, r2], "VLAN 10, 20", [red1, r1], [r2, red2], [blue1, r1, r2, blue2], (none)]
```

```show
title: VRF-lite carries each tenant on its own VLAN
text: r1 and r2 share one cable. Virtual Local Area Network (VLAN) 10 is Red (10.0.1.0/31), VLAN 20 is Blue (10.0.2.0/31).
simplifies: The two tenants' packets are drawn on the one physical link; the VLAN tag tells them apart.
stage:
  nodes:
    red1: {at: [40, 40], kind: host}
    blue1: {at: [40, 230], kind: host}
    r1: {at: [250, 135]}
    r2: {at: [480, 135]}
    red2: {at: [700, 40], kind: host}
    blue2: {at: [700, 230], kind: host}
  links: [red1-r1, blue1-r1, {r1-r2: "VLAN 10, 20"}, r2-red2, r2-blue2]
simulate:
  - caption: r1 forwards Red's packet out its subinterface in VRF red, which tags it VLAN 10. r2 receives it on eth1.10, which belongs to VRF red.
    send: [{path: [red1, r1, r2, red2], label: "VLAN 10", color: "#c92a2a", pdu: {proto: 802.1Q frame + IPv4, VLAN ID: "10", Source IP: "192.168.1.10", Destination IP: "192.168.2.10"}, tag: [VLAN ID]}]
  - caption: Blue's packet, with the same addresses, leaves on VLAN 20 and lands in VRF blue on r2's eth1.20. Each tenant needs its own subinterface, address pair and routing on every link it crosses.
    send: [{path: [blue1, r1, r2, blue2], label: "VLAN 20", color: "#1c7ed6", pdu: {proto: 802.1Q frame + IPv4, VLAN ID: "20", Source IP: "192.168.1.10", Destination IP: "192.168.2.10"}, tag: [VLAN ID]}]
```

```quiz
question: "Why does VRF-lite need a separate VLAN per VRF on the link between routers?"
choices:
  - text: "The IP header carries no VRF identifier, so the receiving router needs the VLAN tag to know which VRF a packet belongs to"
    correct: true
    why: "Each subinterface is bound to one VRF. Without the tag, packets with overlapping addresses would be indistinguishable."
  - text: "Because VLANs encrypt each tenant's traffic"
    why: "VLAN tags separate traffic but provide no confidentiality."
  - text: "It doesn't; one subinterface can carry every VRF"
    why: "A subinterface belongs to exactly one VRF, so one subinterface means one tenant."
```

```play
zoom: next
say: >-
  The tag itself is 4 bytes, inserted between the source MAC address and the EtherType of the Ethernet frame.
  Its 12-bit VLAN Identifier is 1 to 4094 on Cisco switches. The tag adds 4 bytes to every frame.
mark: [(none), [VLAN Identifier (VID), "12", "1–4094 are the IDs a Cisco switch assigns; the field's other two values, 0 and 4095, fall outside that range"], (none)]
```

<details class="deeper"><summary>Going deeper: the 802.1Q tag that carries the VRF</summary>

The tag is 4 bytes inserted into the Ethernet frame (IEEE 802.1Q; [Cisco: 802.1Q frame format](https://www.cisco.com/c/en/us/support/docs/lan-switching/8021q/17056-741-4.html)):

| Field | Bits | Purpose |
|---|---|---|
| Tag Protocol Identifier (TPID) | 16 | `0x8100`: "a VLAN tag follows" |
| Priority | 3 | The IEEE 802.1p priority |
| Canonical Format Indicator (CFI) | 1 | One more flag bit in the tag (Cisco's page calls it CFI) |
| VLAN Identifier (VID) | 12 | `1`–`4094` are the IDs a Cisco switch assigns; the field's other two values, `0` and `4095`, fall outside that range |

So the 12-bit field limits how many VRFs one link can separate this way, and every frame grows by 4 bytes. A tagged subinterface on Linux is named `eth1.10`; on SR Linux it's subinterface `10` of `ethernet-1/1` with `vlan encap single-tagged vlan-id 10`.

</details>

### Management VRFs and route leaking

- **Management VRF.** Put the router's management interface in its own `mgmt` VRF: Secure Shell (SSH), monitoring, and its Dynamic Host Configuration Protocol (DHCP) default route. Then management traffic uses a routing table of its own, separate from the tenants' tables.
- **Route leaking.** Say a tenant in VRF `red` must reach a shared service, such as an update server, in VRF `shared`. Operators then **leak** routes on purpose, in *both* directions. `red` gets a route to `shared`'s prefix with a next hop in `shared`. `shared` gets a return route to `red`'s prefix with a next hop in `red`.
- **The overlap limit.** Route leaking only works for prefixes that don't overlap. Say `red` and `blue` both use `192.168.1.0/24`, and both are leaked into `shared`. Now `shared` has two identical routes for `192.168.1.0/24`, pointing to different VRFs. Return packets from the shared server can't tell `red`'s `192.168.1.10` from `blue`'s. The fix is renumbering, or **Network Address Translation (NAT)** at the VRF boundary.

```play
zoom: next
say: >-
  Operators also put the router's management interface in its own VRF, called mgmt. Secure Shell, monitoring,
  and its DHCP default route all live there. That keeps tenant routes out of the management table.
mark: [VRF mgmt, [Operators, "SSH, monitoring", DHCP default route], [Tenant traffic, VRF red, kept out of]]
```

```mermaid
flowchart LR
  OPS["Operators"] ---|"SSH, monitoring"| MG["VRF mgmt"]
  MG --- DR["DHCP default route"]
  TEN["Tenant traffic"] --- RED["VRF red"]
  RED -.-|"kept out of"| MG
```

```play
show: next
say: >-
  Say a tenant in VRF red must reach a shared service, such as an
  update server. Here srv, at 192.168.3.10, sits in VRF shared on r2. Operators then leak routes on purpose, in
  both directions, and red1's ping to srv works both ways. Red gets a route to 192.168.3.0/24 in VRF shared,
  and shared gets a return route for 192.168.1.0/24 in VRF red. But route leaking only works for prefixes
  that don't overlap. Now Blue is leaked too, with the same 192.168.1.0/24. VRF shared can hold only one route
  for that prefix, so srv's reply to blue1 goes back into VRF red instead. The return packets can't tell red's
  192.168.1.10 from blue's. The fix is renumbering, or Network Address Translation, NAT, at the VRF boundary.
card: [0, ~, 1, ~, ~, 2, ~, ~, ~]
mark: [(none), [srv, "192.168.3.0/24", connected], [red1, srv], ["192.168.3.0/24", connected, "192.168.1.0/24", VRF red], (none), [blue1, "192.168.1.0/24"], [blue1, srv], ["192.168.1.0/24", "VRF red (blue lost)"], ~]
```

```show
title: Leaking a shared server into two overlapping tenants
text: srv (192.168.3.10) sits in VRF shared on r2. Red and Blue both use 192.168.1.0/24.
simplifies: The routes are shown as tables; red1 and blue1 hang directly off r2.
stage:
  nodes:
    red1: {at: [60, 40], kind: host, label: "192.168.1.10"}
    blue1: {at: [60, 230], kind: host, label: "192.168.1.10"}
    r2: {at: [330, 135]}
    srv: {at: [600, 135], kind: host, label: "192.168.3.10"}
  links: [red1-r2, blue1-r2, r2-srv]
tables:
  "r2: VRF shared":
    columns: [prefix, via]
    rows: [["192.168.3.0/24", connected]]
simulate:
  - caption: Red gets a route to 192.168.3.0/24 in VRF shared, and shared gets a return route for 192.168.1.0/24 in VRF red. red1's ping to srv works in both directions.
    tables: {"r2: VRF shared": {set: [["192.168.1.0/24", VRF red]]}}
    send:
      - {path: [red1, r2, srv], label: "echo request", color: "#e8590c"}
      - {path: [srv, r2, red1], label: "echo reply", color: "#c2255c", at: 1}
  - caption: Now Blue is leaked too. VRF shared can only hold one route for 192.168.1.0/24, so srv's reply to blue1's destination address 192.168.1.10 goes back into VRF red instead.
    tables: {"r2: VRF shared": {set: [["192.168.1.0/24", "VRF red (blue lost)"]]}}
    send:
      - {path: [blue1, r2, srv], label: "echo request", color: "#e8590c"}
      - {path: [srv, r2, red1], label: "wrong tenant", color: "#c92a2a", at: 1, drop: "reply lands in VRF red"}
```

```quiz
question: "Red and Blue both use 192.168.1.0/24 and both are leaked into VRF shared. What breaks?"
choices:
  - text: "Replies from the shared server: VRF shared has one route for 192.168.1.0/24, so it can't send replies to both tenants"
    correct: true
    why: "Leaking needs unique prefixes. Overlapping tenants need NAT or renumbering at the VRF boundary."
  - text: "Nothing; leaking keeps each VRF's routes separate"
    why: "The leaked routes land in the same shared table, where the overlap collides."
  - text: "The tenants' requests can't reach the server"
    why: "Requests to 192.168.3.10 route fine. It's the return path that collides."
```

<details class="deeper"><summary>Going deeper: how FRR leaks a route between VRFs</summary>

There are two ways to leak a route in FRR, one per protocol.

**A static route with a next hop in another VRF.** FRR's `ip route` command takes `vrf NAME` for the
table the route goes into and `nexthop-vrf NAME` for the table where its next hop lives (FRR static
routing documentation). In `routing-vrf-lite`, `ip route 192.168.3.0/24 eth4 nexthop-vrf shared`, typed inside
`vrf red`, puts a route for the shared service's subnet into red, pointing out of `eth4`, which
belongs to `shared`.

That's the `S>* 192.168.3.0/24 … eth4 (vrf shared)` line in the lab output
below. The return routes are static routes inside `vrf shared`, each with `nexthop-vrf red`.

**BGP's VPN machinery inside one router.** `import vrf red` under `router bgp … vrf shared` leaks
every BGP route of `red` into `shared`. FRR does it by exporting through its VPN table, the same
table an L3VPN uses, with the route distinguisher and route targets derived automatically (FRR BGP
documentation, VRF Route Leaking). That scales to many routes and keeps itself up to date, where a
static route must be edited by hand.

Neither way changes the overlap limit above. Each leaked route is still one prefix in the target
VRF's table, so two tenants' identical prefixes still collide there.

</details>

## Tunnels: encapsulation across an unaware core

```play
zoom: next
say: >-
  Sometimes two sites need to exchange private IPv4 or IPv6 packets across an Internet Service Provider, an ISP,
  that only forwards public IPv4. A tunnel solves this by encapsulation, like putting a letter inside a second
  envelope. The tunnel's entrance wraps the entire original packet inside a new outer IP packet, from the local
  endpoint's public IP to the remote endpoint's public IP. Transit routers read only the outer header, and
  forward it normally. The tunnel's exit strips the outer header and forwards the original inner packet. Generic
  Routing Encapsulation, GRE, from RFC 2784, is the classic example. Its outer IPv4 header is 20 bytes, with IP
  protocol 47, and a 4-byte GRE header comes after it. The GRE header's Protocol Type field names the inner
  packet with a standard EtherType, for IPv4 in RFC 2784 and for IPv6 in RFC 7676, so one GRE tunnel can carry
  IPv4 and IPv6 at the same time across an IPv4-only core.
mark: [(none), Inner packet, [Outer IPv4, Inner packet], Outer IPv4, Inner packet, GRE, [Outer IPv4, protocol 47, GRE], Protocol Type 0x0800]
```

Sometimes two sites need to exchange private IPv4 or IPv6 packets across an Internet Service Provider (ISP) that only forwards public IPv4. A **tunnel** solves this by **encapsulation**, like putting a letter inside a second envelope:

1. The tunnel's entrance wraps the entire original packet inside a new **outer** IP packet. The outer packet goes from the local endpoint's public IP to the remote endpoint's public IP.
2. Transit routers read only the outer header, and forward it normally.
3. The tunnel's exit strips the outer header and forwards the original **inner** packet.

### GRE versus IP-in-IP

Two classic IP tunneling protocols illustrate the design trade-off:

- **Generic Routing Encapsulation (GRE)** (RFC 2784) adds a 20-byte outer IPv4 header with IP protocol `47`. After it comes a 4-byte GRE header. Its 16-bit **Protocol Type** field names the inner packet with a standard EtherType: `0x0800` for IPv4, `0x86DD` for IPv6 ([RFC 7676 §3](https://www.rfc-editor.org/rfc/rfc7676.html#section-3)), `0x8847` for MPLS. Because the inner payload is named, one GRE tunnel can carry IPv4 and IPv6 at the same time across an IPv4-only core. Optional fields add 4 bytes each: a checksum (RFC 2784 itself), and a 32-bit key or a sequence number (RFC 2890). The key is a tunnel identifier, not encryption.
- **IP-in-IP** (RFC 2003) adds only a 20-byte outer IPv4 header, with IP protocol `4` ("IPv4 inside") and no tunnel header. It saves 4 bytes per packet, but it can carry *only* IPv4.

```figure
type: stack
title: A packet inside a GRE tunnel, outermost header first
note: "Encapsulation from RFC 2784."
layers:
  - {name: Outer IPv4, bytes: 20, note: "protocol 47", about: "Added by the tunnel entrance; source and destination are the tunnel endpoints"}
  - {name: GRE, bytes: 4, note: "Protocol Type 0x0800", about: "Generic Routing Encapsulation header: names the inner protocol"}
  - {name: Inner packet, note: "the original packet", about: "The packet that entered the tunnel, unchanged", highlight: true}
```

```play
zoom: next
say: >-
  Side by side, GRE's overhead is 20 plus 4, 24 bytes, so on a 1,500-byte link the inner packet can be at most
  1,476 bytes. IP-in-IP, from RFC 2003, adds only the 20-byte outer header, with IP protocol 4 and no tunnel
  header, which leaves 1,480 bytes. It saves 4 bytes per packet, but it can carry only IPv4.
mark: [[GRE (RFC 2784), "47", 20 + 4 = 24 bytes, "1,476 bytes", "IPv4, IPv6, MPLS, Ethernet"], [IP-in-IP (RFC 2003), "4", 20 bytes, "1,480 bytes", IPv4 only], ~]
```

| Protocol | Outer IP protocol | Header overhead | Inner Maximum Transmission Unit (MTU) on 1,500-byte link | Supported payloads |
|---|---|---|---|---|
| **GRE** (RFC 2784) | `47` | 20 + 4 = 24 bytes | 1,476 bytes | IPv4, IPv6, MPLS, Ethernet |
| **IP-in-IP** (RFC 2003) | `4` | 20 bytes | 1,480 bytes | IPv4 only |

Why does GRE name the inner protocol at all? Because it was written for networks that carried more
than IP. Its first specification, RFC 1701, set out to carry any network-layer protocol inside
any other. Its table of Protocol Type values includes Novell's Internetwork Packet Exchange,
AppleTalk and DECnet as well as IP.

Before it, each pairing had its own document. One document per "X over Y" pair grows with the square of the number of
protocols: ten protocols, each carried over each of the others, make 90 pairs. RFC 1701 calls this
the O(n²) problem of encapsulation.

```play
zoom: next
say: >-
  Why does GRE name the inner protocol at all? Because it was written for networks that carried more than IP.
  Its first specification, RFC 1701 of October 1994, by Stan Hanks, of NetSmiths, and Tony Li, Dino Farinacci
  and Paul Traina, of Cisco Systems, set out to carry any network-layer protocol inside any other. Its table
  of Protocol Type values includes Novell's Internetwork Packet Exchange, AppleTalk and DECnet, as well as IP.
  Before it, each pairing had its own document: Novell's protocol inside IP was RFC 1234, in 1991, and the
  amateur packet radio's link protocol inside IP was RFC 1226, the same year. Others were proposed for carrying
  IP inside IP. One document per pair grows with the square of the number of protocols: ten protocols, each
  carried over each of the others, make 90 pairs. RFC 1701 calls this the n squared problem of encapsulation.
mark: [(none), (none), "RFC 1701, October 1994: any protocol inside any other", "RFC 1701, October 1994: any protocol inside any other", ["Novell's protocol inside IP: RFC 1234, 1991", "packet radio inside IP: RFC 1226, 1991"], "IP inside IP: more proposals", "10 protocols: 90 pairs", "10 protocols: 90 pairs"]
```

```mermaid
flowchart LR
  A["Novell's protocol inside IP: RFC 1234, 1991"] --> N["10 protocols: 90 pairs"]
  B["packet radio inside IP: RFC 1226, 1991"] --> N
  C["IP inside IP: more proposals"] --> N
  N --> G["RFC 1701, October 1994: any protocol inside any other"]
```

**So GRE puts one small header between the outer and inner packets, and its Protocol Type field
names what is inside, using the existing EtherType numbers.** One mechanism replaces a document per
pair. RFC 2784 kept that header and dropped RFC 1701's optional key, sequence number
and routing fields; RFC 2890 later added the key and sequence number back as extensions. That is
why the same GRE tunnel carries IPv4, IPv6 or MPLS today.

```play
show: next
say: >-
  Here, r1 and r3 are two sites, joined across an IP core. In 1991, carrying Novell's protocol across it had a
  document of its own, RFC 1234. Every other protocol needed its own document too, one per pair. GRE, in 1994,
  gave every inner protocol the same small header, with one Protocol Type field naming what is inside, using
  the existing EtherType numbers. RFC 2784, in March 2000, kept that header, and dropped the optional key,
  sequence number and routing fields, and RFC 2890 later added the key and sequence number back. That is why
  the same GRE tunnel carries IPv4, IPv6 or MPLS today.
card: [{still: 0}, 0, 1, 2, ~, 3]
mark: [[r1, r3, IP core], [r1, "RFC 1234: one protocol"], [r1, "one document per pair"], [r1, "GRE: Protocol Type names it"], (none), [r3, "IPv4, IPv6, MPLS: one header"]]
```

```show
title: From one document per pair to one generic header
text: r1 and r3 are two sites, joined across an IP core.
simplifies: Three protocols stand for the many in RFC 1701's table; the outer IP header is not drawn.
stage:
  nodes:
    r1: {at: [40, 160]}
    r2: {at: [300, 40], label: IP core}
    r3: {at: [560, 160]}
  links: [r1-r2, r2-r3]
simulate:
  - caption: "1991: Novell's Internetwork Packet Exchange crosses an IP network inside UDP, the way RFC 1234 specifies, a document for this one pairing."
    send: [{path: [r1, r2, r3], label: "Novell in IP", color: "#e8590c"}]
    ports: {r1:r2: {text: "RFC 1234: one protocol", tone: warn}}
  - caption: Every other protocol carried over IP needs its own document too. The count grows with the square of the number of protocols.
    send:
      - {path: [r1, r2, r3], label: AppleTalk, color: "#868e96"}
      - {path: [r1, r2, r3], label: DECnet, color: "#868e96", at: 1.2}
    ports: {r1:r2: {text: one document per pair, tone: bad}}
  - caption: "1994, RFC 1701: every inner protocol gets the same GRE header, and its Protocol Type field names what is inside."
    send:
      - {path: [r1, r2, r3], label: GRE, color: "#2b8a3e", pdu: {proto: GRE header, Protocol Type: "0x8137 (Novell)"}, tag: [Protocol Type]}
      - {path: [r1, r2, r3], label: GRE, color: "#2b8a3e", at: 1.2, pdu: {proto: GRE header, Protocol Type: "0x809B (AppleTalk)"}, tag: [Protocol Type]}
    ports: {r1:r2: {text: "GRE: Protocol Type names it", tone: ok}}
  - caption: "In the end: RFC 2784, in March 2000, kept the generic header. The same GRE tunnel carries IPv4 (0x0800), IPv6 (0x86DD) or MPLS (0x8847) today."
    send: [{path: [r1, r2, r3], label: GRE, color: "#2b8a3e", pdu: {proto: GRE header, Protocol Type: "0x0800 (IPv4)"}, tag: [Protocol Type]}]
    ports: {r3:r2: {text: "IPv4, IPv6, MPLS: one header", tone: ok}}
```

A tunnel steers a packet through a chosen point with nothing but an ordinary outer header. RFC 2003 prefers this to IP's loose source routing option, partly because firewalls may drop source-routed packets.

Say the tunnel entrance gives the outer header a fixed **Time to Live (TTL)** of its own, such as `64`. Then the ISP's routers lower only the outer TTL. To the inner packet, and to a `traceroute` between the two offices, the whole ISP shrinks to a single hop. (Linux's default is `ttl inherit`, which copies the inner TTL into the outer header instead; the tunnels lab sets `ttl 64`.)

```play
show: next
think: 4
wait: 1
say: >-
  Here h1 pings h2 across r2, the ISP, which knows only the public addresses 10.0.1.0 and 10.0.2.1. Without a
  tunnel, r2 has no route for 192.168.2.0/24, and drops the packet. With the tunnel gre1, r1 wraps the whole
  packet in GRE and an outer IPv4 header, whose source and destination are the public endpoints. r2 reads only
  the outer header. r1 gives the outer header a fixed Time to Live of its own, 64, so the ISP's routers lower
  only the outer TTL. So how many hops does a traceroute between the two offices show for the ISP?
card: [0, 1, 2, ~, ~, ~]
mark: [[r2, "10.0.1.0", "10.0.2.1"], r2, ["10.0.1.0", "10.0.2.1"], r2, r1, (none)]
```

```show
title: A GRE tunnel hides the offices behind r2
text: h1 (192.168.1.10) pings h2 (192.168.2.10). r2 is the ISP and knows only the public addresses 10.0.1.0 and 10.0.2.1.
simplifies: IPv4 only; the GRE header shown without optional fields.
stage:
  nodes:
    h1: {at: [40, 135], kind: host, label: "192.168.1.10"}
    r1: {at: [220, 135], label: "10.0.1.0"}
    r2: {at: [400, 135], label: ISP}
    r3: {at: [580, 135], label: "10.0.2.1"}
    h2: {at: [740, 135], kind: host, label: "192.168.2.10"}
  links: [h1-r1, {r1-r2: underlay}, {r2-r3: underlay}, r3-h2]
simulate:
  - caption: Without a tunnel, r2 has no route for 192.168.2.0/24 and drops the packet.
    send: [{path: [h1, r1, r2], label: "dst 192.168.2.10", color: "#c92a2a", drop: "ISP: no route"}]
  - caption: With gre1, r1 wraps the whole packet in GRE and an outer IPv4 header whose source and destination are the public endpoints.
    send: [{from: h1, to: r1, label: "inner only", color: "#e8590c"}, {path: [r1, r2, r3], label: "GRE", color: "#e8590c", at: 0.6, pdu: {proto: Outer IPv4 + GRE, Outer src: "10.0.1.0", Outer dst: "10.0.2.1", IP protocol: 47 (GRE), Outer TTL: "64", GRE type: 0x0800 (IPv4), Inner src: "192.168.1.10", Inner dst: "192.168.2.10"}, tag: [Outer dst, Inner dst]}]
  - caption: r2 reads only the outer header. r3 recognizes its own address and protocol 47, strips the outer header and GRE, and routes the inner packet to its destination h2.
    send: [{from: r3, to: h2, label: "inner only", color: "#2b8a3e"}]
```

```play
show: A GRE tunnel hides the offices behind r2
say: >-
  None of its own. To the inner packet, and to a traceroute between the two offices, the whole ISP shrinks to a
  single hop. r3 recognizes its own address and protocol 47, strips the outer header and GRE, and routes the
  inner packet to its destination, h2.
card: [{still: 2}, ~, 3]
mark: [r2, ["10.0.1.0", r2, "10.0.2.1"], ["10.0.2.1", h2]]
```

```quiz
question: "A traceroute between h1 and h2 through the GRE tunnel shows how many hops for the ISP?"
choices:
  - text: "None of its own: the ISP decrements only the outer TTL, so the tunnel looks like one hop"
    correct: true
    why: "The inner packet's TTL is touched only by r1 and r3. The underlay is invisible to the inner traceroute."
  - text: "One hop per ISP router, as usual"
    why: "ISP routers never see the inner header or its TTL."
  - text: "Zero hops in total, because tunnels bypass routing"
    why: "r1 and r3 still route the inner packet and decrement its TTL."
```

<details class="deeper"><summary>Going deeper: the GRE header bit by bit, and other tunnels' overhead</summary>

The base GRE header (RFC 2784, with RFC 2890's additions) is 4 bytes:

| Field | Bits | Meaning |
|---|---|---|
| C | 1 | A 4-byte checksum (plus 2 reserved bytes) follows |
| (reserved) | 1 | |
| K | 1 | A 4-byte key follows (RFC 2890) |
| S | 1 | A 4-byte sequence number follows (RFC 2890) |
| Reserved0 | 9 | Must be 0 |
| Version | 3 | Must be 0 |
| Protocol Type | 16 | EtherType of the inner packet: `0x0800` IPv4, `0x86DD` IPv6, `0x8847` MPLS, `0x6558` Ethernet |

The **key** lets two tunnels between the same pair of addresses be told apart, and lets one router terminate many tunnels on one address. GRE itself has no keepalive in the standard; Cisco adds one (off by default), and without it a Cisco tunnel interface stays up even when the far end is unreachable.

Every tunnel costs bytes, and the cost is the inner MTU you lose on a 1,500-byte path:

| Encapsulation | Overhead | Inner MTU |
|---|---|---|
| IP-in-IP (RFC 2003) | 20 | 1,480 |
| GRE (RFC 2784) | 24 | 1,476 |
| GRE with key | 28 | 1,472 |
| GRE over IPv6 (RFC 7676) | 44 | 1,456 |
| Virtual Extensible LAN (VXLAN, carrying Ethernet) | 50 | 1,450 |
| WireGuard over IPv4 / IPv6 | 60 / 80 | 1,440 / 1,420 |

RFC 7348 recommends setting the MTUs across the physical network to a value that accommodates the larger frame size due to the encapsulation.

</details>

### Two classic tunnel failures: MTU overhead and recursive routing

1. **MTU shrinkage and Path MTU Discovery (PMTUD) black holes (RFC 4459, which covers MTU and fragmentation issues with tunnels in the network).** Every encapsulating header eats into the room left for the inner packet. Over a 1,500-byte Ethernet path, GRE leaves only 1,476 bytes. If any link on the ISP path has a 1,400-byte MTU, the GRE inner MTU drops to `1,400 − 24 = 1,376` bytes.

   A router drops outer packets that are too big and sends an error back: Internet Control Message Protocol (ICMP) Fragmentation Needed (Type `3`, Code `4`, RFC 1191), or IPv6 Packet Too Big (Type `2`). If that error is filtered, large Transmission Control Protocol (TCP) transfers hang silently, while small pings succeed.
2. **Recursive routing failure.** A tunnel's outer destination must *always* be reachable through the physical network underneath, the **underlay** (here, the ISP). Suppose a summary static route, or a routing protocol running over the tunnel, sends the remote endpoint's public IP *through the tunnel itself*. The router encapsulates a packet, looks up the outer destination, finds the tunnel again, and loops. Linux detects this loop and drops the packets (see the kernel source in the references).

Modern data-center and service-provider overlays are built on the same encapsulation idea: Virtual Extensible LAN (VXLAN, RFC 7348) and Segment Routing over IPv6 (SRv6, RFC 8986), for example. They add header bytes too, so the same MTU cost applies.

```play
show: next
say: >-
  Every encapsulating header eats into the room left for the inner packet: over a 1,500-byte path, GRE leaves
  only 1,476 bytes. Here h1 sends a 1,500-byte packet with Don't Fragment set. With 24 bytes of GRE it would be
  1,524, so r1 drops it, and sends back an ICMP Fragmentation Needed message, type 3, code 4, with MTU 1476. If
  that message is filtered, large TCP transfers hang silently while small pings succeed: a Path MTU Discovery
  black hole. The second failure is recursive routing. A tunnel's outer destination must always be reachable
  through the physical network underneath, the underlay. Now someone adds a route sending 10.0.2.0/24 into
  gre1. It is longer than the underlay's /8, so the outer destination 10.0.2.1 now resolves into the tunnel
  itself. Every encapsulated packet would be encapsulated again, for ever. Linux spots the recursion and drops
  the packets at once, and the tunnel's error counters climb.
card: [0, 1, ~, ~, {still: 1}, ~, 2, ~, 3, ~]
mark: [[r1, r3], h1, r1, r1, (none), ["10.0.0.0/8", "underlay, egress eth2"], ["10.0.2.0/24", gre1 (loop)], ["10.0.2.0/24", gre1 (loop)], [h1, r1], ~]
```

```show
title: Tunnel overhead, and the route that sends a tunnel into itself
text: The r1–r3 path is 1,500 bytes; GRE adds 24.
simplifies: One full-size packet and one bad route.
stage:
  nodes:
    h1: {at: [40, 135], kind: host}
    r1: {at: [220, 135]}
    r2: {at: [400, 135], label: ISP}
    r3: {at: [580, 135]}
    h2: {at: [740, 135], kind: host}
  links: [h1-r1, r1-r2, r2-r3, r3-h2]
tables:
  "r1: routes":
    columns: [prefix, via]
    rows: [["192.168.2.0/24", gre1], ["10.0.0.0/8", "underlay, egress eth2"]]
simulate:
  - caption: h1 sends a 1,500-byte packet with Don't Fragment set. Plus 24 bytes of GRE it would be 1,524, so r1 drops it and returns ICMP Fragmentation Needed with MTU 1476.
    send:
      - {from: h1, to: r1, label: "1500 bytes, DF", color: "#e8590c"}
      - {from: r1, to: h1, label: "Frag Needed", color: "#1c7ed6", at: 0.7, pdu: {proto: ICMP Fragmentation Needed, Type/Code: 3 / 4, Next-hop MTU: "1476"}, tag: [Next-hop MTU]}
  - caption: Someone adds a route sending 10.0.2.0/24 into gre1. It is longer than the underlay's /8, so the outer destination 10.0.2.1 now resolves into the tunnel itself.
    tables: {"r1: routes": {set: [["10.0.2.0/24", "gre1 (loop)"]]}}
  - caption: Every encapsulated packet would be encapsulated again, for ever. Linux spots the recursion and drops it, and the tunnel's error counters climb.
    send: [{from: h1, to: r1, label: data, color: "#c92a2a", drop: "recursive routing"}]
```

```quiz
question: "Why must the tunnel endpoint 10.0.2.1 never be reachable through the tunnel itself?"
choices:
  - text: "The outer packet would be routed back into gre1 and encapsulated again, a loop that kills all tunnel traffic"
    correct: true
    why: "The outer destination must always resolve via the underlay. Routing protocols run over the tunnel must not advertise the endpoint."
  - text: "Because GRE packets can't be larger than 1,476 bytes"
    why: "That's the MTU problem, a separate failure."
  - text: "It's allowed, and gives faster failover"
    why: "It causes recursive routing; Linux drops the packets."
```

### Living with a smaller MTU: tunnel MTU and clamping the segment size

The tunnel itself is an interface with its own MTU, and the router uses it the same way as any
link's MTU. A GRE tunnel over a 1,500-byte path should have an MTU of 1,476. A 1,500-byte inner
packet that arrives for the tunnel is then too big *before* it is encapsulated. So the router does
what any router does with a packet too big for its egress interface:

- if the Don't Fragment (DF) bit is clear, it fragments the packet;
- if DF is set, it drops the packet and sends ICMP Fragmentation Needed, with the next-hop MTU of 1,476.

```play
zoom: next
say: >-
  The tunnel itself is an interface with its own MTU: a GRE tunnel over a 1,500-byte path should have an MTU of
  1,476. A 1,500-byte inner packet is then too big before it is encapsulated. If its Don't Fragment bit is
  clear, the router fragments it. If the bit is set, the router drops it and sends ICMP Fragmentation Needed,
  with the next-hop MTU of 1,476. That message comes from the tunnel router itself, so no filter inside the ISP
  can eat it.
mark: ["gre1, MTU 1,476", "1,500-byte inner packet", [DF clear, fragment it], [DF set, "drop it, send ICMP Fragmentation Needed, MTU 1,476"], "drop it, send ICMP Fragmentation Needed, MTU 1,476"]
```

```mermaid
flowchart LR
  P["1,500-byte inner packet"] --> T{"gre1, MTU 1,476"}
  T -->|"DF clear"| F["fragment it"]
  T -->|"DF set"| D["drop it, send ICMP Fragmentation Needed, MTU 1,476"]
```

The sender's PMTUD learns 1,476 from that message. The message comes from the tunnel router itself,
so no filter inside the ISP can eat it. On Linux, PMTUD on a tunnel is on by default, and a tunnel
with a fixed `ttl` always does it (ip-tunnel(8), `nopmtudisc`).

That still leaves hosts whose own PMTUD is broken by a firewall somewhere else. So a network
can also **clamp the TCP Maximum Segment Size (MSS)**. The MSS is the largest amount of TCP data a host
will accept in one segment. Each side announces it in the MSS option of its Synchronize (SYN)
segment, the first segment of the connection; it may appear in no other segment (RFC 9293 §3.1,
§3.7.1).

A host on Ethernet announces 1,500 − 20 (IPv4 header) − 20 (TCP header) = **1,460**. A router that
forwards the SYN into a GRE tunnel can rewrite the option down to 1,476 − 40 = **1,436**. Both ends
then send segments that fit the tunnel, and no ICMP message is ever needed.

```play
show: next
say: >-
  That still leaves hosts whose own Path MTU Discovery is broken by a firewall somewhere else, so a router can
  also clamp the TCP Maximum Segment Size, the MSS. The MSS is the largest amount of TCP data a host will accept
  in one segment, and each side announces it only in its SYN, the first segment of the connection. The pc is on
  1,500-byte Ethernet, so its SYN announces 1,500 minus 20 bytes of IPv4 header and 20 of TCP header: 1,460. r1
  routes the SYN into gre1, whose MTU is 1,476, and its clamping rule rewrites the option to 1,476 minus 40:
  1,436. The SYN crosses the ISP inside GRE. The server now sends at most 1,436 bytes of data per segment, a
  1,476-byte IP packet. With 24 bytes of GRE and outer IPv4 it is exactly 1,500 bytes on the ISP links, so
  nothing needs fragmenting and no ICMP message is needed. Clamping only helps TCP, and only connections whose
  SYN crossed the clamping router. UDP and ICMP traffic still depends on fragmentation or a working Path MTU
  Discovery.
card: [0, ~, 1, 2, ~, 3, ~, 4, ~]
mark: [(none), ~, "pc 192.168.1.10", [Ethernet, "1500", "1460", "r1 (gre1 MTU 1476)"], [gre1, "1476", "1436"], server, ISP, TCP only, ~]
```

```show
title: Clamping the MSS of a SYN entering a GRE tunnel
text: Step through a TCP connection set up across a GRE tunnel whose MTU is 1,476 bytes.
simplifies: Only the SYN and one full-size data segment are drawn; the reply SYN is clamped the same way on its way back.
stage:
  nodes:
    pc: {at: [40, 140], kind: host, label: "pc 192.168.1.10"}
    r1: {at: [250, 140], kind: router, label: "r1 (gre1 MTU 1476)"}
    isp: {at: [470, 140], kind: router, label: ISP}
    r2: {at: [680, 140], kind: router, label: r2}
    srv: {at: [880, 140], kind: host, label: "server"}
  links: [pc-r1, r1-isp, isp-r2, r2-srv]
tables:
  "MSS arithmetic":
    columns: [link, MTU, "MSS = MTU - 40"]
    rows: []
simulate:
  - caption: The pc is on 1,500-byte Ethernet, so its SYN announces MSS 1460, 1500 minus 20 bytes of IPv4 header and 20 of TCP header.
    send:
      - {path: [pc, r1], label: "SYN MSS 1460", color: "#1c7ed6", pdu: {proto: TCP SYN, MSS option: "1460"}}
    tables: {"MSS arithmetic": {set: [[Ethernet, "1500", "1460"]]}}
  - caption: r1 routes the SYN into gre1, whose MTU is 1476. Its clamping rule rewrites the option to 1436 and fixes the TCP checksum. The SYN crosses the ISP inside GRE.
    send:
      - {path: [r1, isp, r2, srv], label: "SYN MSS 1436", color: "#2b8a3e", pdu: {proto: TCP SYN (inside GRE), MSS option: "1436"}, new: [MSS option]}
    tables: {"MSS arithmetic": {set: [[gre1, "1476", "1436"]]}}
    ports: {r1:isp: {text: MSS clamped, tone: info}}
  - caption: The server now sends at most 1436 bytes of data per segment, a 1476-byte IP packet. With 24 bytes of GRE and outer IPv4 it is exactly 1500 on the ISP links, so nothing needs fragmenting and no ICMP message is needed.
    send:
      - {path: [srv, r2, isp, r1, pc], label: "1436 data bytes", color: "#2b8a3e", pdu: {proto: TCP, IP length: "1476", outer length: "1500"}}
  - caption: Clamping only helps TCP, and only connections whose SYN crossed the clamping router. User Datagram Protocol (UDP) and ICMP traffic still depends on fragmentation or a working PMTUD.
    ports: {r1:isp: {text: "TCP only", tone: warn}}
```

```play
show: next
say: >-
  Here is the same clamp in a run of the routing-tunnels lab. Without a clamp, h1's SYN offers MSS 1460, the
  most its 1,500-byte Ethernet can carry, and h2 receives exactly that. Then r1 gets an iptables rule that
  clamps the SYNs leaving by gre1. On a new connection, h1 still offers 1460, but the SYN that reaches h2 says
  MSS 1436: gre1's 1476 minus 40 bytes of IPv4 and TCP headers. The rule's counter shows 1 packet. h2's SYN-ACK
  still says 1460 when it reaches h1. It entered r1 by gre1 instead of leaving by it, so this rule didn't touch
  it. That direction needs the same rule on r3, where the SYN-ACK leaves by its own gre1.
card: [0, 1, 2, 3, ~, 4, ~, ~]
mark: [(none), [h1, h2], "clamp rule, -o gre1", [h1, h2], "rule: 1 packet", told 1460, r1, (none)]
```

```show
title: An MSS clamp on a real GRE tunnel
text: "From a run of the routing-tunnels lab: h1 opens a TCP connection to h2 across r1's gre1 (MTU 1476), first without and then with a clamping rule on r1."
simplifies: "Only the SYNs and SYN-ACKs, captured on h1 and h2; the rest of each connection and the GRE wrapping are left out."
scene:
  type: ladder
  parties: [{h1: "h1 192.168.1.10"}, {r1: "r1, gre1 MTU 1476"}, {h2: "h2 192.168.2.10"}]
  from: "routing-tunnels run with a TCPMSS rule added on r1, tcpdump on h1 and h2, iptables on r1"
simulate:
  - caption: "Without a clamp, h1's SYN offers mss 1460, the most its 1,500-byte Ethernet can carry, and h2 receives exactly that."
    send:
      - {from: h1, to: r1, label: "SYN, mss 1460", pdu: {proto: TCP SYN, Ports: 55434 > 8080, MSS: "1460"}, tag: [MSS]}
      - {from: r1, to: h2, label: "SYN, mss 1460 (unchanged)", at: 0.8}
  - caption: "r1 gets a clamping rule for SYNs that leave by gre1: iptables -t mangle -A FORWARD -o gre1 ... -j TCPMSS --clamp-mss-to-pmtu."
    mark: {r1: {text: "clamp rule, -o gre1", tone: info}}
  - caption: "A new connection. h1 still offers 1460, but the SYN that reaches h2 says mss 1436: gre1's 1476 minus 40 bytes of IPv4 and TCP headers. The rule's counter shows 1 packet."
    send:
      - {from: h1, to: r1, label: "SYN, mss 1460", pdu: {proto: TCP SYN, Ports: 55446 > 8080, MSS: "1460"}, tag: [MSS]}
      - {from: r1, to: h2, label: "SYN, mss 1436 (clamped)", at: 0.8, pdu: {proto: TCP SYN, Ports: 55446 > 8080, MSS: "1436"}, new: [MSS], tag: [MSS]}
    mark: {r1: {text: "rule: 1 packet", tone: ok}}
  - caption: "h2's SYN-ACK still says mss 1460 when it reaches h1. It entered r1 by gre1 instead of leaving by it, so this rule didn't touch it. That direction needs the same rule on r3, where the SYN-ACK leaves by its own gre1."
    send:
      - {from: h2, to: h1, label: "SYN-ACK, mss 1460", pdu: {proto: TCP SYN-ACK, Ports: 8080 > 55446, MSS: "1460"}, tag: [MSS]}
    mark: {h1: {text: told 1460, tone: warn}}
```

```quiz
question: "A GRE tunnel's MTU is 1,476 bytes. To what MSS should a router clamp IPv4 TCP SYNs entering it?"
choices:
  - text: "1,436: the tunnel MTU minus 20 bytes of IPv4 header and 20 bytes of TCP header"
    correct: true
    why: "The MSS counts only TCP data, so both headers come off the tunnel MTU."
  - text: "1,452: the tunnel MTU minus the 24 bytes of GRE overhead"
    why: "The 24 bytes are already out of the tunnel MTU (1,500 − 24 = 1,476); what's left to subtract is the inner IPv4 and TCP headers."
  - text: "1,460: the MSS doesn't depend on the tunnel"
    why: "1,460 fits a 1,500-byte link, not a 1,476-byte tunnel; that mismatch is the whole problem."
```

<details class="deeper"><summary>Going deeper: MSS clamping and tunnel loops on Linux</summary>

Linux clamps with the `TCPMSS` target of iptables in the `mangle` table, applied to forwarded SYNs:
`--clamp-mss-to-pmtu` sets the MSS to the path MTU minus 40 for IPv4 or 60 for IPv6, and
`--set-mss` sets a fixed value. Since Linux 2.6.25 neither will *raise* an MSS that is already
lower (iptables-extensions(8)).

The man page warns that `--clamp-mss-to-pmtu` uses the MTU of the
path the router itself would use, which can be wrong where routes are asymmetric. FRR and SR Linux
don't change this: on an FRR router clamping is a kernel firewall rule, not routing configuration.

The recursive-routing failure has a precise signature on Linux. When the kernel encapsulates a packet
for an IPv4 tunnel, it looks up the route to the outer destination; if that route leads out of the
tunnel device itself, it drops the packet, adds one to the tunnel device's `collisions` counter and
counts a transmit error (`net/ipv4/ip_tunnel.c`). So `ip -s link show gre1` shows the collisions
climbing while nothing gets through: that's the "kernel detects the loop" behavior from the list
above.

</details>

## Policy-Based Routing (PBR): overriding the routing table

```play
zoom: next
say: >-
  Even with VRFs and tunnels, normal forwarding still asks only one question: where is this packet going?
  Policy-Based Routing, PBR, asks more. It catches packets as they arrive on an ingress interface, and checks an
  ordered list of match-and-set rules before the main forwarding table is consulted. Rule 1 here sends a local
  destination to the main routing table. Rule 2 matches a source prefix, or UDP, and forwards the packet via a
  policy next hop, from a separate policy table. A packet that matches no rule goes to the main table. Rules can
  match the source IP prefix, the destination IP prefix, the IP protocol, such as UDP versus TCP, or
  Differentiated Services Code Point markings.
mark: [(none), ~, Packet arrives on ingress interface, ["Matches rule 1(e.g., local destination)?", Lookup main routing table], ["Matches rule 2(e.g., src prefix or UDP)?", "Forward via policy next hop(separate policy table)"], Lookup main routing table, "Matches rule 2(e.g., src prefix or UDP)?"]
```

Even with VRFs and tunnels, normal forwarding still asks only one question: "where is this packet going?" **PBR** asks more. It catches packets **as they arrive on an ingress interface**, and checks an ordered list of match-and-set rules *before* the main FIB is consulted.

```mermaid
flowchart LR
  P["Packet arrives on ingress interface"] --> R1{"Matches rule 1<br/>(e.g., local destination)?"}
  R1 -->|yes| M["Lookup main routing table"]
  R1 -->|no| R2{"Matches rule 2<br/>(e.g., src prefix or UDP)?"}
  R2 -->|yes| N["Forward via policy next hop<br/>(separate policy table)"]
  R2 -->|no| M
```

Rules can match the source IP prefix, the destination IP prefix, the IP protocol (such as User Datagram Protocol (UDP) versus TCP), or Differentiated Services Code Point (DSCP) markings. Matching traffic is steered to a specific next hop. For example, Customer B's traffic goes out ISP B while Customer A uses ISP A. Or real-time UDP traffic takes a low-latency link.

```play
show: next
say: >-
  For example, customer B's traffic goes out ISP B, r3, while customer A's goes out the other provider, r2. Here
  r1's main table says to use r2. Its policy on eth2, customer B's port, has two rules. Customer A's packet arrives on eth1, which has
  no policy, so r1 uses its main table, and the packet leaves toward r2. Customer B's packet arrives on eth2.
  Rule 10 matches its source, 192.168.3.0/24, so r1 forwards it toward ISP B, whatever the main table says.
  Customer B now pings customer A. Rule 5 sees the local destination first, and hands the packet to the main
  table, so it stays inside the building. Without rule 5, rule 10 would catch this packet too, and send it out to
  ISP B and back again: that's called tromboning. So exemption rules go ahead of the steering rule, with lower
  sequence numbers, so they are checked first.
card: [0, ~, ~, 1, 2, ~, 3, ~, ~, ~]
mark: [[h1, h3, r2, r3], [r1, r2], ["5", "dst 192.168.1.0/24", main table, "10", "src 192.168.3.0/24", "next hop r3"], [h1, r2], h3, ["10", "src 192.168.3.0/24", "next hop r3", r3], [h3, h1], ["5", "dst 192.168.1.0/24", main table], ["10", "src 192.168.3.0/24", "next hop r3", r3], ["5", "dst 192.168.1.0/24", main table]]
```

```show
title: Policy sends customer B out ISP B
text: h1 (customer A, 192.168.1.10) and h3 (customer B, 192.168.3.10) both reach h2. r1's main table says use ISP A (r2).
simplifies: The internet r4 is drawn as one router; return traffic is not shown.
stage:
  nodes:
    h1: {at: [40, 40], kind: host, label: customer A}
    h3: {at: [40, 230], kind: host, label: customer B}
    r1: {at: [230, 135], label: edge}
    r2: {at: [430, 40], label: ISP A}
    r3: {at: [430, 230], label: ISP B}
    r4: {at: [640, 135], label: internet}
  links: [h1-r1, h3-r1, r1-r2, r1-r3, r2-r4, r3-r4]
tables:
  "r1: policy on eth2 (customer B)":
    columns: [seq, match, action]
    rows: [["5", "dst 192.168.1.0/24", main table], ["10", "src 192.168.3.0/24", "next hop r3"]]
simulate:
  - caption: Customer A's packet arrives on eth1, which has no policy. r1 uses its main table, and the packet egresses toward ISP A.
    send: [{path: [h1, r1, r2, r4], label: "src 192.168.1.10", color: "#e8590c"}]
  - caption: Customer B's packet arrives on eth2. Rule 10 matches source 192.168.3.0/24, so r1 forwards it toward ISP B, whatever the main table says.
    send: [{path: [h3, r1, r3, r4], label: "src 192.168.3.10", color: "#c2255c"}]
  - caption: Customer B pings customer A. Rule 5 sees the local destination first and hands the packet to the main table, so it stays inside the building.
    send: [{path: [h3, r1, h1], label: "dst 192.168.1.10", color: "#2b8a3e"}]
```

```quiz
question: "A PBR rule matches source 192.168.3.0/24 and sets next hop ISP B. What does it do to customer B's traffic to customer A, if there's no exemption rule?"
choices:
  - text: "Sends it out ISP B, so local traffic trombones through the provider and back"
    correct: true
    why: "PBR runs before the main table. An earlier rule that sends local destinations to the main table prevents this."
  - text: "Nothing; PBR only applies to internet traffic"
    why: "PBR matches only what its rules say. A source match catches every destination."
  - text: "Drops it"
    why: "It's forwarded, just the wrong way."
```

```play
zoom: next
say: >-
  On Linux, PBR is built from the Routing Policy Database: an ordered list of rules, each saying which table
  matching packets should look up. A fresh system has three rules. Priority 0 looks up the local table: the
  router's own addresses, broadcast and loopback. Priority 32766 looks up main, the normal routing table, and
  32767 looks up default, which is usually empty. Rules are checked from the lowest priority number up. If a
  rule's table has no route for the destination, the kernel moves on to the next rule. That fall-through is how
  "use the policy next hop, or the normal table if it's gone" works.
mark: [(none), ["0", from all lookup local, "The router's own addresses, broadcast and loopback", "32766", from all lookup main, The normal routing table, "32767", from all lookup default, Usually empty], ["0", from all lookup local, "The router's own addresses, broadcast and loopback"], ["32766", from all lookup main, The normal routing table, "32767", from all lookup default, Usually empty], ["0", from all lookup local, "The router's own addresses, broadcast and loopback", "32766", from all lookup main, The normal routing table, "32767", from all lookup default, Usually empty], (none), ~]
```

<details class="deeper"><summary>Going deeper: how Linux runs policy before the routing table</summary>

On Linux, PBR is built from the **Routing Policy Database (RPDB)**: an ordered list of rules, each saying "packets that match these selectors, look up *this* table". `ip rule` prints it. A fresh system has three:

| Priority | Rule | Effect |
|---|---|---|
| `0` | `from all lookup local` | The router's own addresses, broadcast and loopback |
| `32766` | `from all lookup main` | The normal routing table |
| `32767` | `from all lookup default` | Usually empty |

Rules are checked from the lowest priority number up. A rule's selectors can be source and destination prefix, ingress interface (`iif`), protocol, ports, DSCP and firewall marks. The first rule whose table has a matching route wins; if the table has no route for the destination, the kernel moves on to the next rule. That fall-through is how "use the policy next hop, or the normal table if it's gone" works.

FRR's pbrd writes these rules for you: one rule per `pbr-map` sequence, pointing at a private table (numbered from 10000) that holds a single default route via the policy's next hop. 
</details>

The cost of PBR was described early. RFC 1104 expected that a large number of policies could mean "a very high administrative effort" ([RFC 1104 §5](https://www.rfc-editor.org/rfc/rfc1104.html#section-5)). The cautions below are the operational side of that cost.

### Why operators treat PBR with caution

PBR is powerful, but harder to operate, for four reasons:

- **The routing table no longer tells the whole truth.** The main RIB shows the default exit. It doesn't show the policy rule and the separate forwarding table that actually steer matching packets.
- **Tromboning.** Take a broad rule matching `src-ip 192.168.3.0/24`, with no exemption for local subnets first. It also catches east-west traffic meant for another local customer, and sends it out to an ISP and back again. Operators must place explicit exemption rules ahead of the steering rule, with lower sequence numbers so they are checked first.
- **Next-hop failure and return-path asymmetry.** Some PBR implementations, such as FRR's `pbrd`, track the policy next hop and fall back to the main table if it dies. But if return traffic from the Internet still arrives via the failed ISP, failover is still broken.
- **Protocol-dependent troubleshooting.** When a policy steers UDP differently from ICMP, `ping` and the default UDP `traceroute` take completely different paths. That misleads anyone who doesn't check which protocol their diagnostic tool sent.

```play
show: next
say: >-
  The routing table no longer tells the whole truth: the main table shows the default exit, not the policy rule
  and the separate table that actually steer matching packets. An implementation can track the policy next hop,
  and fall back to the main table if it dies. Here customer B's rule points at ISP B, r3, and the r1 to r3 link
  goes down. pbrd sees that its next hop is unreachable, and removes the rule from the kernel. Customer B's
  traffic falls back to the main table, and leaves toward r2, the default exit. But if return traffic from the
  Internet still arrives via the failed ISP, failover is still broken.
card: [0, ~, 1, ~, 2, ~]
mark: [["seq 10 → r3", "yes"], r3, [r1, r3], ["seq 10 → r3", "no"], [h3, r1, r2], [r3, r4]]
```

```show
title: When the policy next hop dies
text: Customer B's rule points at ISP B (r3). The r1–r3 link fails.
simplifies: Next-hop tracking assumed on; return path not shown.
stage:
  nodes:
    h3: {at: [40, 135], kind: host, label: customer B}
    r1: {at: [230, 135], label: edge}
    r2: {at: [430, 40], label: ISP A}
    r3: {at: [430, 230], label: ISP B}
    r4: {at: [640, 135], label: internet}
  links: [h3-r1, r1-r2, r1-r3, r2-r4, r3-r4]
tables:
  "r1: show pbr map":
    columns: [rule, Installed]
    rows: [["seq 10 → r3", "yes"]]
simulate:
  - caption: The r1–r3 link goes down. pbrd sees its next hop is unreachable and removes the rule from the kernel.
    links: {r1:r3: down}
    tables: {"r1: show pbr map": {set: [["seq 10 → r3", "no"]]}}
  - caption: Customer B's traffic falls back to the main table and egresses toward ISP A, the default exit.
    send: [{path: [h3, r1, r2, r4], label: "src 192.168.3.10", color: "#e8590c"}]
```

```quiz
question: "Someone checks r1's main routing table to see where customer B's traffic goes. Why might they be wrong?"
choices:
  - text: "PBR steers matching packets before the main table, so the main table shows only the default exit"
    correct: true
    why: "Always check the policy (show pbr map, ip rule) as well as the routing table when PBR is in use."
  - text: "Because the main table is only updated once a minute"
    why: "The main table is current; it just isn't the whole story."
  - text: "Because PBR rewrites the destination addresses"
    why: "PBR chooses a next hop; it doesn't change the packet's addresses."
```

## What goes wrong and how you'd see it

- **Overlapping subnets in one VRF.** Leaking two identical tenant subnets into one shared VRF breaks the return path: the shared VRF holds one route for the prefix, or two competing routes, so replies can reach the wrong tenant or only one tenant.

- **Unencrypted tunnels.** The GRE and IP-in-IP specifications define no encryption or authentication of the inner packet. RFC 2890 §3 says IP security protocols must protect a GRE header that carries a sequence number, and RFC 2003 §6 notes that encapsulation makes it difficult for border routers to filter datagrams. A tunnel can be wrapped in Internet Protocol Security (IPsec) or replaced by WireGuard.

- **Recursive tunnel loop.** Add a prefix that covers the tunnel's remote public IP into the tunnel. The tunnel's transmit error and collision counters climb, and all tunnel traffic stops at once.

- **PBR source spoofing.** PBR trusts the packet's source IP. So a host of Customer A that fakes Customer B's IP gets Customer B's exit, unless ingress source-address filtering is enforced.

```play
zoom: next
say: >-
  Four faults turn up with these tools. Leaking two identical tenant subnets into one shared VRF sends replies
  to the wrong tenant, or to only one tenant. GRE and IP-in-IP provide no confidentiality and no authentication.
  Anyone on the path can read the inner packets. The protection is to wrap the tunnel in IPsec or WireGuard, and
  to filter at the ingress. Add a prefix that covers the tunnel's remote public IP into the tunnel, and the
  tunnel's transmit error and collision counters climb, while all tunnel traffic stops at once. PBR trusts the
  packet's source IP. So a host of customer A that fakes customer B's IP gets customer B's exit, unless ingress
  source-address filtering is enforced.
mark: [[Overlapping subnets in one VRF, "Replies reach the wrong tenant or only one tenant", Unencrypted tunnels, "No encryption or authentication is defined for the inner packet", Recursive tunnel loop, "Transmit error and collision counters climb; all tunnel traffic stops", PBR source spoofing, "A host faking Customer B's IP gets Customer B's exit"], [Overlapping subnets in one VRF, "Replies reach the wrong tenant or only one tenant"], [Unencrypted tunnels, "No encryption or authentication is defined for the inner packet"], ~, ~, [Recursive tunnel loop, "Transmit error and collision counters climb; all tunnel traffic stops"], [PBR source spoofing, "A host faking Customer B's IP gets Customer B's exit"], ~]
```

| Fault | How you'd see it |
|---|---|
| Overlapping subnets in one VRF | Replies reach the wrong tenant or only one tenant |
| Unencrypted tunnels | No encryption or authentication is defined for the inner packet |
| Recursive tunnel loop | Transmit error and collision counters climb; all tunnel traffic stops |
| PBR source spoofing | A host faking Customer B's IP gets Customer B's exit |

## Seen in a running lab

In `routing-vrf-lite`, r2 is an FRR router on Linux with one kernel VRF per tenant. The kernel
shows the pieces from the Linux VRF fold: one VRF device per tenant, each bound to its own table,
and a rule that sends lookups for VRF traffic to the `l3mdev` tables:

```play
zoom: next
say: >-
  In the routing-vrf-lite lab, r2 is an FRR router on Linux, with one kernel VRF per tenant. The kernel shows
  one VRF device per tenant: red, blue and shared. Each device names its table: red uses table 10, blue 20, and
  shared 30.
mark: [(none), ["2: red:", "3: blue:", "4: shared:"], [vrf table 10, vrf table 20, vrf table 30]]
```

```text
r2# ip -d link show type vrf
2: red: <NOARP,MASTER,UP,LOWER_UP> mtu 65575 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    ...
    vrf table 10 addrgenmode eui64 ...
3: blue: <NOARP,MASTER,UP,LOWER_UP> mtu 65575 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    ...
    vrf table 20 addrgenmode eui64 ...
4: shared: <NOARP,MASTER,UP,LOWER_UP> mtu 65575 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    ...
    vrf table 30 addrgenmode eui64 ...
```

Each VRF device names its table: red uses table 10, blue 20, shared 30.

```play
zoom: next
say: >-
  ip rule lists the rules, and they are tried in order of their number. The l3mdev rule, at 1000, comes before
  main, at 32766. So a packet that arrived on a VRF's interface is looked up in that VRF's table, and never
  reaches main.
mark: [[lookup local, "lookup [l3mdev-table]", lookup main, lookup default], ["lookup [l3mdev-table]", lookup main], "lookup [l3mdev-table]"]
```

```text
r2# ip rule show
0:	from all lookup local
1000:	from all lookup [l3mdev-table]
32766:	from all lookup main
32767:	from all lookup default
```

The rules are tried in order of their number. The `l3mdev` rule at 1000 comes before `main` at
32766. So a packet that arrived on a VRF's interface is looked up in that VRF's table, and never reaches `main`.

```play
zoom: next
say: >-
  In red's table, the connected and static routes sit on red's own interfaces, eth1 dot 10 and eth2. The last
  route is the one leaked in from VRF shared: 192.168.3.0/24, out of eth4, in VRF shared. The first line is the
  kernel's catch-all, an unreachable default. A lookup that matches nothing in red is answered with an ICMP
  unreachable, instead of falling through to another table. In the kernel, this route carries metric
  4278198272, the value the kernel VRF documentation recommends. FRR reads that number's top byte as the
  distance, 255, and the rest as the metric, 8192, which is why it shows 255 over 8192.
mark: [[eth1.10, "eth2,"], "eth4 (vrf shared)", "K>* 0.0.0.0/0", "unreachable (ICMP unreachable)", "unreachable default metric 4278198272", "[255/8192]"]
```

```text
r2# show ip route vrf red
...
IPv4 unicast VRF red:
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:00:35
C>* 10.0.1.0/31 is directly connected, eth1.10, weight 1, 00:00:35
L>* 10.0.1.1/32 is directly connected, eth1.10, weight 1, 00:00:35
S>* 192.168.1.0/24 [1/0] via 10.0.1.0, eth1.10, weight 1, 00:00:35
C>* 192.168.2.0/24 is directly connected, eth2, weight 1, 00:00:35
L>* 192.168.2.1/32 is directly connected, eth2, weight 1, 00:00:35
S>* 192.168.3.0/24 [1/0] is directly connected, eth4 (vrf shared), weight 1, 00:00:20
r2# ip route show table 10
unreachable default metric 4278198272
...
```

In red's table, the connected and static routes sit on red's own interfaces (`eth1.10`, `eth2`).
The last line is the route leaked in from VRF `shared` (`eth4 (vrf shared)`). The first line is the
kernel's catch-all: an `unreachable` default. A lookup that matches nothing in red is answered with
an ICMP unreachable, instead of falling through to another table.

In the kernel this route carries
metric 4278198272, the value the kernel VRF documentation recommends. FRR reads that number's top
byte as the distance (255) and the rest as the metric (8192), which is why it shows `[255/8192]`.

In `routing-pbr`, the policy on r1 is a rule that runs before the main table. `ip rule show` lists
it with its priority, its match and the table it points to.

This was captured after the lab's first task, which sends customer B (`192.168.3.0/24`, arriving on
`eth2`) to the next hop `10.0.2.1`:

```play
zoom: next
say: >-
  In the routing-pbr lab, the policy on r1 is a rule that runs before the main table. This was captured after the
  lab's first task, which sends customer B, 192.168.3.0/24 arriving on eth2, to the next hop 10.0.2.1. FRR's PBR
  daemon turned the policy into one kernel rule, at priority 309. That is between local, at 0, and main, at
  32766, so it is tried before the main table. It matches two things: the source prefix, and the ingress
  interface, eth2. Matching packets go to table 10,000, which FRR created for this policy, and which holds a
  single default route via 10.0.2.1. Packets from customer A, or from anywhere else, don't match the rule and
  fall through to main, the ordinary routing table. Its proto zebra tag marks the rule as installed by FRR.
mark: [(none), "from 192.168.3.0/24 iif eth2", "309:", [lookup local, "309:", lookup main], ["from 192.168.3.0/24", iif eth2], [lookup 10000, default nhid 31 via 10.0.2.1], lookup main, proto zebra]
```

```text
r1# ip rule show
0:	from all lookup local
309:	from 192.168.3.0/24 iif eth2 lookup 10000 proto zebra
32766:	from all lookup main
32767:	from all lookup default
r1# ip route show table 10000
default nhid 31 via 10.0.2.1 dev eth4 proto 195 metric 20
```

FRR's PBR daemon turned the policy into one kernel rule at priority 309. That is between `local` (0)
and `main` (32766), so it is tried before the main table. It matches two things: the source prefix
(`from 192.168.3.0/24`) and the ingress interface (`iif eth2`). Matching packets go to table 10000.
FRR created that table for this policy, and it holds a single default route via `10.0.2.1`.

Packets from customer A, or from anywhere else, don't match the rule and fall through to `main`,
the ordinary routing table. `proto zebra` marks the rule as installed by FRR.

## Summary

- A VRF is a separate routing table inside one router, with its own interfaces. Two tenants can use the same addresses, because each lookup happens in one table only.
- An IP packet doesn't name its VRF. VRF-lite therefore gives each VRF its own VLAN tag on every link between routers.
- Route leaking copies chosen routes between VRFs, in both directions. It works only for prefixes that don't overlap.
- A tunnel wraps a whole packet inside a new IP packet. Routers in the middle read only the outer header.
- GRE names the protocol inside it, so it can carry several, at a cost of 24 bytes. IP-in-IP costs 20 bytes and carries only IPv4.
- Every tunnel header shrinks the inner MTU. A router can lower the TCP segment size in passing connections so that they fit.
- A tunnel's outer destination must be reached through the network underneath. A route that sends it into the tunnel itself stops all tunnel traffic.
- Policy-Based Routing chooses the next hop from the source or protocol before the main table is used, so the main routing table no longer shows the whole picture.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Virtual Routing and Forwarding (VRF) | an independent routing table, with its own interfaces, inside one router | Multiple routing tables: VRFs and VRF-lite |
| VRF-lite | carrying each VRF between routers on its own VLAN, with no extra control protocol | Extending VRFs across routers: VRF-lite |
| Route leaking | copying chosen routes from one VRF into another on purpose | Management VRFs and route leaking |
| Tunnel | a path that carries whole packets inside other packets | Tunnels: encapsulation across an unaware core |
| Generic Routing Encapsulation (GRE) | a tunnel header that names the protocol of the packet inside it | GRE versus IP-in-IP |
| Underlay | the physical network that carries a tunnel's outer packets | Two classic tunnel failures: MTU overhead and recursive routing |
| Recursive routing failure | a tunnel's outer destination being routed into the tunnel itself | Two classic tunnel failures: MTU overhead and recursive routing |
| Maximum Segment Size (MSS) clamping | a router lowering the TCP segment size announced in passing connections | Living with a smaller MTU: tunnel MTU and clamping the segment size |
| Policy-Based Routing (PBR) | choosing a next hop by source, protocol or marking before the main table | Policy-Based Routing (PBR): overriding the routing table |
| Tromboning | local traffic sent out to a provider and back because a policy rule was too broad | Why operators treat PBR with caution |

## Check your understanding

1. Two tenants both use `192.168.1.0/24` and connect through one router to a shared update server in VRF `shared`. Why does leaking both tenants into `shared` break connectivity?

   <details class="deeper"><summary>Answer</summary>

   VRF `shared` receives two routes for `192.168.1.0/24` pointing to different tenant VRFs. When the server replies to `192.168.1.10`, the router cannot tell which tenant sent the request, so replies for at least one tenant go the wrong way.

   </details>

2. A GRE tunnel runs between two routers across an ISP path whose narrowest link has an MTU of 1,400 bytes. What is the largest inner IPv4 packet that crosses the tunnel without fragmentation?

   <details class="deeper"><summary>Answer</summary>

   1,376 bytes: 1,400 bytes minus 20 bytes for the outer IPv4 header and 4 bytes for the GRE header.

   </details>

3. Why does adding `10.0.2.0/24` routed via `gre1` immediately kill a GRE tunnel whose remote endpoint is `10.0.2.1`?

   <details class="deeper"><summary>Answer</summary>

   Longest-prefix match selects the `/24` over the underlay route to the ISP, pointing the tunnel's outer destination (`10.0.2.1`) back into `gre1` itself—a recursive routing loop.

   </details>

4. Customer A has a PBR rule sending UDP traffic out ISP B while TCP and ICMP use ISP A. An engineer runs `ping` (which succeeds via ISP A) and default Linux `traceroute` (which takes ISP B). Why did the two tools disagree?

   <details class="deeper"><summary>Answer</summary>

   `ping` sends ICMP Echo packets, which miss the UDP PBR rule and follow the main routing table (ISP A). Default Linux `traceroute` sends UDP probes, which match the PBR rule and exit via ISP B.

   </details>

## Where you'll see this

- `routing-vrf-lite`: creating VRFs, 802.1Q VRF-lite subinterfaces, management VRFs, and route leaking.
- `routing-tunnels`: GRE for IPv4 and IPv6, IP-in-IP MTU comparison, and recursive routing failure.
- `routing-pbr`: source-based and protocol-based PBR, tromboning, and next-hop tracking.
- `routing-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- S. Hanks, T. Li, D. Farinacci and P. Traina, [RFC 1701](https://www.rfc-editor.org/rfc/rfc1701.html), IETF, October 1994: authors and companies, encapsulating any network-layer protocol in any other, the O(n²) problem, the earlier RFC 1234 and RFC 1226 and IP-in-IP proposals, the Protocol Type table (Introduction; GRE versus IP-in-IP).
- D. Provan, [RFC 1234](https://www.rfc-editor.org/rfc/rfc1234.html), June 1991: IPX inside UDP across an IP internet; B. Kantor, [RFC 1226](https://www.rfc-editor.org/rfc/rfc1226.html), May 1991: AX.25 amateur packet-radio frames inside IP (Introduction).
- D. Farinacci, T. Li, S. Hanks, D. Meyer and P. Traina, [RFC 2784](https://www.rfc-editor.org/rfc/rfc2784.html), IETF, March 2000, §2.3 and §5: EtherType Protocol Types, RFC 1701's key, sequence number and routing fields dropped; G. Dommety, [RFC 2890](https://www.rfc-editor.org/rfc/rfc2890.html), September 2000: key and sequence number extensions (Introduction; GRE versus IP-in-IP).
- [Linux kernel: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): VRF devices, the `l3mdev` rule (preference 1000, since 4.8), moving connected and local routes, the `unreachable default metric 4278198272` route; [VRF driver commit 193125dbd8eb](https://github.com/torvalds/linux/commit/193125dbd8eb) (v4.3).
- [FRR zebra/rt_netlink.c](https://github.com/FRRouting/frr/blob/master/zebra/rt_netlink.c): for kernel routes, zebra takes the top byte of the kernel metric as the distance and the low 24 bits as the metric (Seen in a running lab).
- [SR Linux: network instances](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html): `default`, `mgmt` and `ip-vrf` instances.
- [RFC 4459](https://www.rfc-editor.org/rfc/rfc4459.html): MTU and fragmentation issues with in-the-network tunneling; [RFC 2784 §6](https://www.rfc-editor.org/rfc/rfc2784.html#section-6): GRE security considerations; [RFC 2890 §3](https://www.rfc-editor.org/rfc/rfc2890.html#section-3): IPsec to protect GRE with a sequence number; [RFC 2003 §6](https://www.rfc-editor.org/rfc/rfc2003.html#section-6): encapsulation and filtering; [RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4): underlay MTU recommendation.
- [Cisco Catalyst 9300 VLAN configuration guide](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-9/configuration_guide/vlan/b_179_vlan_9300_cg/configuring_vlans.html): VLANs are identified by a number from 1 to 4094
- [Cisco: 802.1Q frame format](https://www.cisco.com/c/en/us/support/docs/lan-switching/8021q/17056-741-4.html): 4-byte tag, TPID 0x8100, 3-bit priority, 12-bit VID.
- [RFC 4364 §4.1–§4.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1): Route Distinguishers and route targets.
- [IEEE 802.1Q](https://standards.ieee.org/ieee/802.1Q/10323/): the VLAN tag (TPID `0x8100`, PCP, DEI, 12-bit VID).
- [RFC 2784](https://www.rfc-editor.org/rfc/rfc2784.html) and [RFC 2890](https://www.rfc-editor.org/rfc/rfc2890.html): GRE header, checksum, key and sequence number; [RFC 2003](https://www.rfc-editor.org/rfc/rfc2003.html): IP-in-IP; [RFC 7676](https://www.rfc-editor.org/rfc/rfc7676.html): IPv6 as GRE payload (§3) and GRE over IPv6 (§4).
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5) and [WireGuard protocol](https://www.wireguard.com/protocol/): VXLAN and WireGuard header sizes behind the overhead table.
- [Cisco: How GRE Keepalives Work](https://www.cisco.com/c/en/us/support/docs/ip/generic-routing-encapsulation-gre/63760-gre-keepalives-63760.html): keepalives off by default; without them the tunnel stays up when the far end is unreachable.
- [ip-tunnel(8)](https://man7.org/linux/man-pages/man8/ip-tunnel.8.html): IPv4 tunnel TTL defaults to `inherit`; PMTUD on by default (`nopmtudisc`), always on with a fixed `ttl`.
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): the routing policy database and its three default rules; [FRR: PBR](https://docs.frrouting.org/en/latest/pbr.html): PBR maps become `ip rule` entries pointing at tables of 10000 and up.
- [RFC 9293 §3.1, §3.7.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.7.1): the MSS option is sent only in SYN segments; effective send MSS (MSS clamping)
- [iptables-extensions(8), TCPMSS](https://man7.org/linux/man-pages/man8/iptables-extensions.8.html): `--clamp-mss-to-pmtu` (path MTU minus 40 or 60), `--set-mss`, never raising a lower MSS
- [Linux net/ipv4/ip_tunnel.c](https://github.com/torvalds/linux/blob/master/net/ipv4/ip_tunnel.c): a route for the outer destination through the tunnel itself is dropped and counted in `collisions`
- [FRR static routing](https://docs.frrouting.org/en/latest/static.html): `ip route … nexthop-vrf VRFNAME`; [FRR BGP, VRF Route Leaking](https://docs.frrouting.org/en/latest/bgp.html): `import vrf VRFNAME` through the VPN RIB with automatic RD and RT
- E. Rosen and Y. Rekhter, [RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html), March 1999, §1.3 and §3: overlapping address spaces and per-site forwarding tables; [RFC 4364 §3](https://www.rfc-editor.org/rfc/rfc4364.html#section-3), February 2006: the name "VPN Routing and Forwarding tables" (Introduction; Multiple routing tables)
- [Linux drivers/net/vrf.c](https://github.com/torvalds/linux/blob/master/drivers/net/vrf.c): the VRF driver's 2015 copyright lines, Cumulus Networks, Shrijeet Mukherjee and David Ahern (Introduction)
- C. Perkins, [RFC 2003 §2](https://www.rfc-editor.org/rfc/rfc2003.html#section-2), October 1996: Mobile IP as the motivation for IP-in-IP, and why encapsulation is preferred to loose source routing (Introduction; GRE versus IP-in-IP)
- H-W. Braun, [RFC 1104](https://www.rfc-editor.org/rfc/rfc1104.html), "Models of Policy Based Routing", June 1989, §5: goals and concerns of policy-based packet filtering and forwarding (Introduction; Policy-Based Routing)
