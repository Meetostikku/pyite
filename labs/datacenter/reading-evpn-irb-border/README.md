# EVPN routing, symmetric IRB and border leaves

## Introduction

**The problem.** Virtual Extensible LAN (VXLAN) can stretch one Layer 2 (L2) subnet across racks, so servers in the same subnet can talk. But a real tenant runs many subnets. Its web servers sit in `192.168.10.0/24`, its databases in `192.168.20.0/24`, and some services it needs live outside the data center. Something has to route between them.

This lesson covers four ideas, one per section:

- **Distributed anycast gateways:** every leaf is the local first-hop router for its servers.
- **Symmetric Integrated Routing and Bridging (IRB):** leaves route between subnets without stretching every Virtual LAN (VLAN) to every leaf.
- **Route Type 5:** how leaves tell each other about whole Internet Protocol (IP) subnets.
- **The border leaf:** how tenant traffic leaves the fabric for the outside world.

**Where it came from.** The Virtual Router Redundancy Protocol (VRRP) was published in April 1998 (Request for Comments (RFC) 2338), and the problem statement for overlay networks in 2014 (RFC 7364). The first specification of Ethernet VPN (EVPN), RFC 7432 (February 2015), was mainly about bridging inside one subnet. Between subnets, traffic typically went to a centralized gateway. RFC 9135 (October 2021), by authors from Cisco, Juniper and Nokia, changed that.

**The two IRB models.** In February 2013, Ali Sajassi and Samer Salam of Cisco, with Yakov Rekhter and John Drake of Juniper, proposed routing between EVPN subnets. The ingress device did all of the routing work, and the egress device only bridged ([first draft, §4.1](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-evpn-inter-subnet-forwarding-00.txt)). A year later, the February 2014 version described two models and named them asymmetric and symmetric ([draft version 03, §4 and §5](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-evpn-inter-subnet-forwarding-03.txt)). Both made it into RFC 9135 in 2021.

**Where this lesson fits.** `dc-primer` told the module's story, and `dc-reading-vxlan-evpn-l2`
stretched one subnet across racks. This reading adds routing between subnets and out of the
fabric. Two lab series build it: the EVPN routing labs `dc-evpn-irb-anycast-gateways`,
`dc-evpn-irb-tenant-ip-vrf`, `dc-evpn-irb-symmetric-irb-l3vni` and
`dc-evpn-irb-route-type-5-forwarding`, then the border leaf labs `dc-border-leaf-vrf-lite-handoff`,
`dc-border-leaf-external-ebgp-type-5` and `dc-border-leaf-default-route-injection`. Multihoming
comes next, in `dc-reading-evpn-multihoming`.

## Before you start

This lesson assumes the layer 2 half of the overlay, which the reading on VXLAN and Ethernet VPN (EVPN) for layer 2 teaches:

- **VXLAN:** a leaf wraps a frame in a packet between two loopbacks. The leaf address where a tunnel starts or ends is a VXLAN Tunnel Endpoint (VTEP), and each virtual network has a number, the VXLAN Network Identifier (VNI).
- **EVPN:** the leaves tell each other in Border Gateway Protocol (BGP) routes which addresses are behind them. A Type 2 route carries one host's address. Route reflectors, here the spines, pass the routes on, and Route Targets decide which tables import them.
- **The routed underlay:** external BGP between leaves and spines, from the reading on Clos fabrics.
- **Host basics:** a host uses the Address Resolution Protocol (ARP) to find the hardware address of its default gateway, and a router lowers a packet's Time to Live by one.

## Distributed anycast gateways

**The problem.** In older data centers, VLANs stretched up to central gateway routers, sometimes a redundant pair running Virtual Router Redundancy Protocol (VRRP). Picture a web server and a database in the same rack but in different subnets. Every packet between them had to climb up to the central router and come straight back down. This wasteful detour is called **tromboning**. Request for Comments (RFC) 9135 calls it backhauling and hairpinning ([RFC 9135 §1](https://www.rfc-editor.org/rfc/rfc9135.html#section-1)).

**VRRP was built for a different problem.** A server usually knows one default gateway, and it is cut off if that router dies. VRRP removes that single point of failure: several routers share one address, and one of them is active at a time ([RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1)). That is a good answer to failure, but not to distance. One router still handles all the outbound traffic, however far away it is. The problem statement for overlay networks named this as a limit of VRRP ([RFC 7364 §3.7](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.7)).

That detour is also the problem the routing standard for Ethernet Virtual Private Network (EVPN) opens with. RFC 9135 says in its §1 that sending two servers in different subnets on the same leaf through a central gateway and back is "very inefficient and sometimes impractical" in large multi-tenant data centers. **Its decision was to put routing on every leaf, packet by packet, and keep bridging for traffic inside a subnet.**

**The fix.** An EVPN fabric puts the gateway on every leaf instead. This is a **distributed anycast gateway** (RFC 9135 §4.1). "Anycast" means many devices share one address. Here every leaf owns the gateway address, and each server uses the copy on its own leaf.

**Why keep bridging at all?** Servers in one subnet expect plain Ethernet between them, and some also run protocols that aren't IP. That traffic can only be bridged. So the standard asks each leaf to do both jobs: bridge what stays in the subnet and route what leaves it ([RFC 9135 §1](https://www.rfc-editor.org/rfc/rfc9135.html#section-1)). The IRB interface below is where the two jobs meet.

**What it costs.** One gateway to configure has become one per leaf, and all the copies must match. An address that exists everywhere also can't tell you which leaf answered: a ping to the gateway only ever tests the server's own leaf. For testing one particular leaf, the standard describes a second address on the interface that isn't shared ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)).

Every leaf that hosts subnet `192.168.10.0/24` gets an **IRB interface** with:

- the **same gateway IP address**, `192.168.10.1/24`, and
- the **same virtual Media Access Control (MAC) address**, for example `00:00:5e:00:01:01`. That value follows the VRRP virtual MAC format, which RFC 9135 takes from RFC 5798 (since replaced by RFC 9568). It is also the one a leaf arrives at if it derives the MAC itself and nobody sets another virtual router ID ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)).

An IRB interface has two sides:

- Its **Layer 2 side** plugs into the subnet's **MAC Virtual Routing and Forwarding (MAC-VRF)** bridge domain (`vlan10`).
- Its **Layer 3 (L3) side** plugs into the tenant's private **IP Virtual Routing and Forwarding (IP-VRF)** routing table (`tenant-a`).

On SR Linux, the labs in this series observed that the gateway answers Address Resolution Protocol (ARP) requests only once both sides are attached. Nokia's guide describes the association but doesn't state this behavior, so treat it as an observation. The questions below assume it. Linux has no such rule: with FRRouting (FRR) on Linux, the gateway answers as soon as the bridge has its address. Forget the tenant's table there, and the gateway seems fine while its route sits among the underlay's.

In this design the gateway lives inside a tenant IP-VRF, not in the `default` underlay table. That keeps customer traffic apart from the fabric loopbacks (`10.255.0.x`). It also lets two different tenants both use `192.168.10.0/24` on the same leaf without colliding.

Because every leaf shares the same gateway IP and virtual MAC, a server is always routed by the leaf it plugs into. If a virtual machine (VM) live-migrates from `leaf1` to `leaf2`, its cached ARP entry for `192.168.10.1` is still right on the new leaf.

That only covers traffic *leaving* the VM. Traffic toward it still depends on the fabric learning where it went, which is the job of the MAC mobility rules.

**Why share the MAC too?** Sharing only the IP address would also work. RFC 9135 §4.1 describes both options and recommends the shared MAC, for three reasons ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)):

- **It is easy to set up.** One MAC can serve every subnet of a tenant on every leaf.
- **A server that moves needn't refresh its ARP entry.** With one MAC per leaf, the cached one would belong to the old leaf.
- **It needs no extra signaling.** In the other option, a label called the **Default Gateway Extended Community** (RFC 7432 §7.8) has to tie the different MACs to the one gateway address.

One catch: leaves must not mistake the shared gateway MAC for a server that keeps moving between them. Implementations solve this differently. SR Linux advertises the gateway, but marks the route as static ([Nokia SR Linux 25.10, Anycast gateways](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)). FRR doesn't advertise the gateway's own MAC and address unless you tell it to ([FRR 10.4 user guide, EVPN](https://docs.frrouting.org/en/stable-10.4/evpn.html)).

```show
title: Tromboning versus a gateway on every leaf
text: A web server and a database in different subnets, both in leaf1's rack.
simplifies: The central router stands for a VRRP pair; ARP is skipped and both servers already know their gateway MAC.
stage:
  nodes:
    agg: {at: [500, 40], label: central router}
    leaf1: [250, 200]
    leaf2: [750, 200]
    web: {at: [150, 360], kind: host, label: 192.168.10.10}
    db: {at: [350, 360], kind: host, label: 192.168.20.10}
  links: [agg-leaf1, agg-leaf2, web-leaf1, db-leaf1]
simulate:
  - caption: The old way. Only the central router has the gateway, so the packet climbs up and comes straight back down to the same rack, tromboning.
    send: [{path: [web, leaf1, agg, leaf1, db], label: "web → db via center", color: "#c92a2a"}]
    ports: {agg:leaf1: {text: busy both ways, tone: bad}}
  - caption: With a distributed anycast gateway, leaf1 owns 192.168.10.1 and 192.168.20.1 with the shared virtual MAC 00:00:5e:00:01:01, and routes the packet itself in ip-vrf tenant-a.
    ports: {agg:leaf1: null, leaf1:web: {text: "gw .10.1", tone: ok}, leaf1:db: {text: "gw .20.1", tone: ok}}
    send: [{path: [web, leaf1, db], label: "routed on leaf1", color: "#e8590c"}]
  - caption: leaf2 has the very same gateway address and MAC, so a virtual machine that moves there keeps a valid ARP entry for its gateway.
    ports: {leaf2:agg: {text: "gw .10.1 too", tone: ok}}
```

```quiz
question: "A virtual machine (VM) live-migrates from leaf1 to leaf2. Why can it keep sending to its gateway at once, without a new ARP?"
choices:
  - text: "leaf2 has the same gateway IP 192.168.10.1 and the same virtual MAC, so the cached ARP entry is still right"
    correct: true
    why: "An anycast gateway is identical on every leaf, so the VM's first hop is simply its new leaf."
  - text: "leaf1 forwards the VM's gateway traffic to leaf2 over VXLAN"
    why: "That would be tromboning across the fabric; with anycast gateways each leaf routes for its own servers."
  - text: "The VM sends a gratuitous ARP that updates every leaf"
    why: "A gratuitous ARP helps others find the VM; its own gateway entry needs no update, because nothing changed."
```

```quiz
question: "On an SR Linux leaf, an IRB interface is in mac-vrf vlan10 but has not been bound to ip-vrf tenant-a. What does a server in vlan10 see?"
choices:
  - text: "It can't ping its gateway 192.168.10.1, because the gateway doesn't answer"
    correct: true
    why: "In this series' SR Linux labs, the gateway answered ARP only once both sides of the IRB were attached."
  - text: "Its gateway works, but traffic is routed in the default underlay table"
    why: "That is closer to a Linux leaf, where the gateway answers as soon as the bridge has its address. On SR Linux it doesn't answer without its IP-VRF."
  - text: "Everything works; the IP-VRF is only needed for Type 5 routes"
    why: "The IP-VRF is where the routing happens; without it, the SR Linux gateway answers nothing."
```

<details class="deeper"><summary>Going deeper: how a leaf answers for a gateway address every leaf owns</summary>

The trick works because the gateway's MAC and IP never need to be unique *between* leaves: a host's frame to `00:00:5e:00:01:01` is consumed by its own leaf's IRB and routed there. Three kinds of message could still upset that, so it helps to know what happens to each:

- **Type 2 routes. No leaf may learn the gateway MAC as a remote host.** If `leaf2` advertised the anycast MAC in a Type 2 route as a normal host, `leaf1` would see the same MAC behind two VXLAN Tunnel Endpoints (VTEPs) and its MAC mobility logic would see endless moves. So gateway MACs are either not advertised, or advertised as static (the static flag in the MAC Mobility community, RFC 7432 §15.2), which other leaves never treat as a move. The Default Gateway community marks gateway MACs in the other design, where each leaf has its own.
- **ARP requests for the gateway.** The leaf answers requests for `192.168.10.1` itself. The request is a broadcast, though. A Linux leaf without ARP suppression, the feature that answers such requests locally, also floods it into VXLAN, and another leaf may reply too ([Linux 6.12 source](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_arp_nd_proxy.c), read, not tested). That is harmless: every answer names the same MAC.
- **Gratuitous ARP from the gateway.** A leaf may announce its gateway address unasked. Whichever leaf a host hears, it learns nothing new.

There is one more reason to share the MAC. If applications on a server rely on some form of MAC security, they expect replies from the same MAC they send to. RFC 9135 says the shared-MAC option should then be used ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)).

</details>

## Asymmetric vs symmetric IRB

Suppose `h1` (`192.168.10.10` in `vlan10` on `leaf1`) sends a packet to `h2` (`192.168.20.20` in `vlan20` on `leaf2`). The two hosts are in different subnets on different leaves. RFC 9135 §4 defines two ways an EVPN fabric can route between them, and §5 and §6 give the procedures for each. The difference is which leaf does the routing.

**Why two?** The asymmetric way came first, and the symmetric one was added a year later. The standard doesn't declare a winner: it calls the choice the operator's preference, a trade-off between scale and a simpler control plane ([RFC 9135 §4.2](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.2)).

### Asymmetric IRB (route-bridge)

In **asymmetric IRB**, the ingress leaf (`leaf1`, where the packet enters the fabric) does all the routing. It routes the packet from `vlan10` into `vlan20` itself and resolves `h2`'s MAC address. Then it bridges the packet across the **Layer 2 VXLAN Network Identifier (VNI) `10020`**, the tunnel ID of `vlan20`, to `leaf2`. `leaf2` only does a Layer 2 lookup.

The catch is scale. `leaf1` must carry `vlan20` and hold every MAC and ARP entry in it, even though no `vlan20` server is plugged into `leaf1`. Picture a fabric with 2,000 VLANs across 100 leaves: every leaf's MAC and ARP tables fill up with entries for subnets it does not even host. RFC 9135 makes this a rule, not an accident. In asymmetric IRB each leaf must hold every subnet of the tenant and the ARP entries of remote hosts, so it warns designers to check table sizes first ([RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4)).

It also explains the name. The ingress leaf does three lookups (MAC, IP, then MAC again) and the egress leaf does one. The path back is the mirror image, with the other leaf doing the hard work. So the two directions of one conversation use two different VNIs, the destination subnet's each time.

```show
title: Asymmetric IRB, route at the ingress and bridge across
text: h1 (192.168.10.10, vlan10 on leaf1) sends to h2 (192.168.20.20, vlan20 on leaf2).
simplifies: One packet; leaf1 is assumed to have h2's MAC already in its vlan20 table.
stage:
  nodes:
    spine1: [500, 40]
    leaf1: {at: [250, 200], label: "VTEP .11"}
    leaf2: {at: [750, 200], label: "VTEP .12"}
    h1: {at: [250, 360], kind: host, label: 192.168.10.10}
    h2: {at: [750, 360], kind: host, label: 192.168.20.20}
  links: [leaf1-spine1, leaf2-spine1, h1-leaf1, h2-leaf2]
tables:
  "leaf1 must hold":
    columns: [table, why]
    rows:
      - [vlan10, h1 is local]
simulate:
  - caption: h1 sends the packet to its gateway MAC. leaf1 routes it from vlan10 into vlan20 itself.
    send: [{from: h1, to: leaf1, label: "dst 192.168.20.20", color: "#e8590c"}]
  - caption: To finish the job leaf1 needs h2's MAC, so it must carry vlan20 and its MAC and ARP entries even though no vlan20 server is plugged into leaf1.
    tables: {"leaf1 must hold": {set: [[vlan20, "to bridge to h2"]]}}
  - caption: leaf1 bridges the routed frame across L2 VNI 10020 with h2's MAC as the inner destination. leaf2 only does a Layer 2 lookup.
    send: [{path: [leaf1, spine1, leaf2, h2], label: "VNI 10020 · dst MAC h2", color: "#1c7ed6"}]
```

### Symmetric IRB (route-route)

In **symmetric IRB**, **both** leaves route. The ingress leaf and the egress leaf (where the packet leaves the fabric) each do a Layer 3 lookup inside `ip-vrf tenant-a`. Between them runs one transit tunnel per tenant, the **L3 VNI** (here `50000`).

Because `leaf1` routes into a tunnel instead of into `vlan20`, it doesn't know `h2`'s MAC. It addresses the inner frame to `leaf2` itself, using `leaf2`'s **Router's MAC (RMAC)**. The next section explains where that MAC comes from.

```mermaid
flowchart LR
  H1["h1<br/>192.168.10.10"] --> L1["leaf1<br/>route in tenant-a"]
  L1 -->|"VXLAN L3 VNI 50000<br/>inner dst = leaf2 RMAC"| L2["leaf2<br/>route in tenant-a"]
  L2 --> H2["h2<br/>192.168.20.20"]
```

| Model | Ingress leaf | Egress leaf | Transit VNI | Must every leaf hold every tenant VLAN? |
|---|---|---|---|---|
| **Asymmetric IRB** | Bridge + Route | Bridge only | Destination L2 VNI (`10020`) | Yes |
| **Symmetric IRB** | Bridge + Route | Route + Bridge | Shared tenant L3 VNI (`50000`) | No (only local VLANs) |

With symmetric IRB, `leaf1` never needs `vlan20` and `leaf2` never needs `vlan10`. Each tenant needs only **one** L3 VNI across the whole fabric, however many subnets that tenant creates.

**When is the older model still better?** When every subnet is on almost every leaf anyway. Then each leaf has to learn all those MAC and ARP entries whatever you do, and symmetric IRB only adds a host route for each server on top. RFC 9135 says asymmetric IRB saves routing table space in that case. Where subnets stay on a few leaves, symmetric IRB saves ARP and bridge table space instead ([RFC 9135 §4.2](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.2)).

```show
title: Symmetric IRB, route, tunnel, route
text: The same packet with symmetric IRB and L3 VNI 50000.
simplifies: The Type 5 route and Router's MAC (RMAC) that leaf1 needs are assumed learned; the Time to Live (TTL) of the packet is shown on the labels.
stage:
  nodes:
    spine1: [500, 40]
    leaf1: {at: [250, 200], label: "VTEP .11"}
    leaf2: {at: [750, 200], label: "VTEP .12"}
    h1: {at: [250, 360], kind: host, label: 192.168.10.10}
    h2: {at: [750, 360], kind: host, label: 192.168.20.20}
  links: [leaf1-spine1, leaf2-spine1, h1-leaf1, h2-leaf2]
tables:
  "leaf1 must hold":
    columns: [table, why]
    rows:
      - [vlan10, h1 is local]
      - [ip-vrf tenant-a, "routes, one L3 VNI"]
simulate:
  - caption: h1 sends 192.168.10.10 to 192.168.20.20, TTL 64, destination MAC the anycast gateway 00:00:5e:00:01:01.
    send: [{from: h1, to: leaf1, label: "TTL 64 · dst gw MAC", color: "#e8590c"}]
  - caption: leaf1 routes in ip-vrf tenant-a, so the TTL drops to 63. The route points at leaf2 over L3 VNI 50000, so the inner frame gets leaf1's RMAC as source MAC and leaf2's RMAC as destination MAC.
    send: [{from: leaf1, to: spine1, label: "VNI 50000 · inner TTL 63", color: "#1c7ed6"}]
  - caption: spine1 routes on the outer header and decrements only the outer TTL. The inner packet is untouched.
    send: [{from: spine1, to: leaf2, label: "outer dst 10.255.0.12", color: "#1c7ed6"}]
  - caption: VNI 50000 tells leaf2 to route again in tenant-a. (A Linux leaf also needs to see its own RMAC; SR Linux ignores the inner Ethernet header.) leaf2 resolves h2's MAC on irb0.20 and delivers. leaf1 never needed vlan20.
    send: [{from: leaf2, to: h2, label: "dst MAC h2", color: "#e8590c"}]
```

<details class="deeper"><summary>Going deeper: how a leaf tells which kind of IRB a route asks for</summary>

A fabric can mix both models, so a leaf needs a way to tell which one a remote leaf expects. The answer is in the host's Type 2 route, where the two models leave different fingerprints (RFC 9135 §4.2, with the details in [RFC 9135 §5.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.1) and [RFC 9135 §6.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-6.1)):

| Field | Asymmetric IRB | Symmetric IRB |
|---|---|---|
| Label1 | L2 VNI (`10020`) | L2 VNI (`10020`) |
| Label2 | absent | L3 VNI (`50000`) |
| Route Targets (RTs) | the MAC-VRF's RT (the IP-VRF's is optional) | the MAC-VRF's RT **and** the IP-VRF's RT |
| Router's MAC community | absent | the advertising leaf's RMAC |

A receiving leaf with only the MAC-VRF imports the MAC for bridging. A leaf with the IP-VRF also imports the IP as a `/32` host route pointing at L3 VNI `50000` and the RMAC. That route sends traffic straight to the host's leaf.

Asymmetric IRB has one real advantage: the egress leaf only bridges, so there is no second lookup and no L3 VNI to configure. Its cost is state. Take a tenant with *S* subnets spread over *L* leaves. In asymmetric mode every leaf holds all *S* subnets and every host's ARP entry. In symmetric mode it holds only its own subnets, plus the host routes and prefixes it learns from Border Gateway Protocol (BGP) routes.

</details>

## The Router's MAC and inner packet fields

**The problem.** VXLAN always carries a whole Ethernet frame inside it (RFC 7348 §5), so the inner frame needs a destination MAC. When `leaf1` routes `h1`'s packet into L3 VNI `50000`, it can't use `h2`'s MAC. `leaf1` doesn't host `vlan20` and doesn't know `h2`'s MAC.

The problem comes from the tunnel, not from routing. Over a tunnel that carries bare IP packets, such as Multiprotocol Label Switching (MPLS), RFC 9135 sends the packet with no inner Ethernet header at all ([RFC 9135 §5.4](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.4)). VXLAN was designed to carry Ethernet frames, so a routed packet has to be dressed as one. Those extra 14 bytes are part of the price of using one tunnel type for both bridged and routed traffic.

**The fix.** Each leaf advertises its own unique system MAC address in its EVPN routes, in the **Router's MAC Extended Community** (RFC 9135 §8.1). Other leaves put that MAC in the inner frame when they route to it. The shared gateway MAC can't do this job: every leaf owns it, so it names no leaf in particular. Trace the packet step by step:

1. `h1` sends an IP packet (`192.168.10.10 → 192.168.20.20`, Time to Live (TTL) `64`). Its Ethernet destination is the anycast gateway MAC (`00:00:5e:00:01:01`).
2. `leaf1` sees the anycast MAC and knows the packet is for it to route. It strips `h1`'s Ethernet header and lowers the inner IP TTL from `64` to `63`. Then it looks up `192.168.20.20` in `ip-vrf tenant-a`.
3. The route points to `leaf2` (`10.255.0.12`) over L3 VNI `50000`, with `leaf2`'s RMAC. `leaf1` builds an inner Ethernet frame with `src = leaf1 RMAC` and `dst = leaf2 RMAC`. It wraps that in VXLAN (`VNI 50000`, `outer src = 10.255.0.11`, `outer dst = 10.255.0.12`) and sends it to a spine.
4. The spine routes only on the outer IP header. It lowers the *outer* TTL and leaves the inner packet untouched.
5. `leaf2` removes the VXLAN wrapper. VNI `50000` tells it which tenant's table to use, so it does a Layer 3 lookup in `ip-vrf tenant-a`, resolves `h2`'s MAC on `irb0.20`, and delivers the frame to `h2`. RFC 9135 §5.5 says the egress leaf lowers the inner TTL again (63 to 62). Not every implementation does, as the traceroute below shows.

**Does leaf2 need to see its RMAC?** That depends on the platform. The VNI always picks the tenant's table: the inner destination MAC "is not needed to identify the IP-VRF" ([RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1)). But a leaf may still use its own MAC as the sign that it must route rather than bridge, and RFC 9135 walks through a leaf that does ([RFC 9135 §9.1.2](https://www.rfc-editor.org/rfc/rfc9135.html#section-9.1.2)).

SR Linux ignores the inner Ethernet header at the egress leaf ([Nokia SR Linux 25.10, symmetric IRB](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)). A Linux leaf does care, because there the L3 VNI ends in an ordinary bridge. The bridge passes a frame up to be routed when it is addressed to the bridge's own MAC ([Linux 6.12 source](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_input.c), read, not tested). That is why, on FRR, the RMAC and the MAC of the L3 VNI's bridge are the same address. Sending the right RMAC works with both.

The Router's MAC Extended Community (RFC 9135 §8.1) is 8 bytes: type `0x06` (EVPN), sub-type `0x03`, then the 6-byte MAC. Each leaf attaches it to the routes it advertises for its IP-VRF. The receiving leaf remembers it per remote VXLAN Tunnel Endpoint (VTEP), the address where a leaf's tunnels start and end: "to route to `10.255.0.12` in this tenant, address the inner frame to this MAC".

```figure
type: stack
title: Symmetric IRB packet from leaf1 to leaf2 (h1 to h2)
layers:
  - {name: Outer Ethernet, bytes: 14, note: "hop-by-hop framing", group: "VXLAN wrapper added by leaf1"}
  - {name: Outer IPv4, bytes: 20, note: "10.255.0.11 → 10.255.0.12", group: "VXLAN wrapper added by leaf1"}
  - {name: Outer UDP, bytes: 8, note: "destination port 4789", group: "VXLAN wrapper added by leaf1"}
  - {name: VXLAN, bytes: 8, note: "L3 VNI 50000", highlight: true, group: "VXLAN wrapper added by leaf1"}
  - {name: Inner Ethernet, bytes: 14, note: "leaf1 RMAC → leaf2 RMAC", highlight: true, group: "Routed packet from h1"}
  - {name: Inner IPv4, bytes: 20, note: "192.168.10.10 → 192.168.20.20, TTL 63", group: "Routed packet from h1"}
```

Because the spines never lower the inner IP TTL, `traceroute` from `h1` to `h2` never shows a spine. What it does show depends on the leaves. RFC 9135 §4 says the TTL "is decremented by both ingress and egress PEs (once by each)". Provider Edge (PE) is the RFC's word for a leaf. In asymmetric IRB only the ingress leaf routes, so the TTL drops once.

| Leaf behavior | Example | `traceroute` from `h1` shows |
|---|---|---|
| Lowers the TTL at both leaves, as the RFC says | FRRouting (FRR) on Linux | `192.168.10.1` (ingress gateway), `192.168.20.1` (egress leaf), `h2` |
| Lowers it only at the ingress leaf | SR Linux | `192.168.10.1`, `h2`: the whole fabric looks like one router |

Either way the spines are invisible. The SR Linux row is what this lesson's lab traceroute showed. Nokia's guide says the inner TTL is decremented but doesn't say at which leaf.

```quiz
question: "In symmetric IRB, what destination MAC does leaf1 put in the inner frame of h1's packet for h2?"
choices:
  - text: "leaf2's Router's MAC, learned from the RMAC extended community"
    correct: true
    why: "leaf1 doesn't host vlan20 or know h2's MAC; it addresses the inner frame to the router that will route it next, leaf2."
  - text: "h2's MAC"
    why: "That's asymmetric IRB, which needs leaf1 to carry vlan20 and learn h2's MAC."
  - text: "The anycast gateway MAC 00:00:5e:00:01:01"
    why: "Every leaf owns that MAC, so it can't name leaf2 in particular; it's only used between a server and its own leaf."
```

```quiz
question: "h1 runs traceroute to 192.168.20.20 across symmetric IRB between SR Linux leaves. Which hops appear?"
choices:
  - text: "The gateway 192.168.10.1 and h2, but no spines"
    correct: true
    why: "The spines only touch the outer header and never decrement the inner TTL, so they're invisible to the tenant."
  - text: "leaf1, spine1, leaf2, then h2"
    why: "The spines forward the VXLAN packet by its outer header; the inner TTL that traceroute uses never reaches them."
  - text: "Only h2, because VXLAN hides all routers"
    why: "The ingress leaf decrements the inner TTL, so its gateway does show up. On FRR the egress leaf shows up too."
```

```quiz
question: "A tenant adds a 40th subnet behind leaf7. How many new L3 VNIs does symmetric IRB need for it?"
choices:
  - text: "None; the tenant's one L3 VNI 50000 carries routed traffic for every subnet"
    correct: true
    why: "The L3 VNI belongs to the IP-VRF, not to a subnet, so new subnets reuse it."
  - text: "One per subnet, so 40 in all"
    why: "L2 VNIs are per subnet; the routed L3 VNI is per tenant."
  - text: "One per leaf that has the subnet"
    why: "Every leaf in the tenant shares the same L3 VNI; leaves are told apart by VTEP address and RMAC."
```

## EVPN Route Type 5 (IP Prefix Route)

**The problem.** EVPN Route Type 2 advertises one host at a time: its MAC address, and optionally its `/32` host IP address. A leaf only sends one for a host it has heard from. That can't describe a whole subnet (`/24`), a summary, or an outside Wide Area Network (WAN) route such as `0.0.0.0/0`.

**The fix.** **RFC 9136** defines **EVPN Route Type 5 (IP Prefix Route)**, which carries a prefix between tenant IP-VRFs.

**Why a new route type?** A Type 2 route already has a field for the length of its IP address, so it could have been stretched to hold a prefix. The authors explain why they didn't. Picture a pair of firewalls that share a floating address, with 1,000 prefixes behind it. The RFC's own example is a floating IP address that moves between two devices. If each prefix were tied to the active device's MAC, a switch to the other would mean withdrawing and re-sending 1,000 routes. With a separate route type, the prefixes point at the floating address, and one Type 2 route says who owns that address now ([RFC 9136 §2.2](https://www.rfc-editor.org/rfc/rfc9136.html#section-2.2)).

**Why not the routes that provider networks already used?** Virtual Private Networks (VPNs) built on MPLS had carried customer prefixes in BGP for years. The first Type 5 draft weighed that and said no, for three reasons. Data center tunnels carry Ethernet, not bare IP. Some edge devices only speak EVPN. And data center operators wanted one BGP address family instead of two side by side ([first draft, §1.2](https://www.ietf.org/archive/id/draft-rabadan-l2vpn-evpn-prefix-advertisement-00.txt)).

**What it costs.** A prefix hides detail. If a subnet lives on several leaves, its Type 5 route says where the subnet is, not where one server is. A packet may then reach a leaf that has the subnet but not the server, and has to be bridged one step further.

RFC 9136 describes three ways to connect the tenant's IP-VRFs with these routes ([RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4)). The labs here use the simplest, the **Interface-less IP-VRF-to-IP-VRF** model (RFC 9136 §4.4.1): the tunnel runs straight from one IP-VRF to the other. The two "interface-ful" models put an extra bridge domain between the tables.

Two leaves have to agree on the model. By default, SR Linux's interface-less model doesn't work with other vendors' interface-ful ones ([Nokia SR Linux 25.10](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)).

In the interface-less model, each leaf's IP-VRF sends a Type 5 route for every subnet on its `irb0` interfaces, and for any external route it learned. How much of that is automatic depends on the platform. SR Linux advertises all of the tenant's interface and local routes without any export policy ([Nokia SR Linux 25.10](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)). FRR sends none until you tell the tenant's BGP instance to advertise its IPv4 routes, and then only those that are in its BGP table ([FRR 10.4 user guide, EVPN](https://docs.frrouting.org/en/stable-10.4/evpn.html)).

Each field below answers one question the receiving leaf has: whose route is it, which addresses does it cover, where do I send the packet, and how do I wrap it? Each route carries:

- **Route Distinguisher (RD):** `<vtep-ip>:<l3-evi>` (for example, `10.255.0.12:500`).
- **IP Prefix Length and IP Prefix:** `192.168.20.0/24`.
- **MPLS Label field:** carries the 24-bit **L3 VNI `50000`** (RFC 9136 §4.4.1).
- **BGP Next Hop:** the advertising leaf's VTEP loopback (`10.255.0.12`).
- **Extended Communities:** the IP-VRF's **Route Target (RT)** (`target:65500:50000`), the **Router's MAC** of the advertising leaf, and the **BGP Encapsulation Extended Community** (Tunnel Type 8, VXLAN).

```figure
type: header
title: EVPN Route Type 5, IP Prefix, IPv4 variant, from leaf2
note: "Layout from RFC 9136 §3.1."
fields:
  - {name: Route Type, bits: 8, value: 5, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 34, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.12:500", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:00:00:00:00:00:00:00:00:00", about: "An overlay index: the prefix's next hop inside the tenant, named by Ethernet Segment; all zeros when it isn't used that way"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: IP Prefix Length, bytes: 1, value: 24, about: "Prefix length in bits"}
  - {name: IP Prefix, bytes: 4, value: "192.168.20.0", highlight: true, about: "The IPv4 subnet being advertised"}
  - {name: Gateway IP Address, short: Gateway IP, bytes: 4, value: "0.0.0.0", about: "Overlay next hop; all zeros in the interface-less model"}
  - {name: MPLS Label, bytes: 3, value: 50000, highlight: true, about: "Carries the Layer 3 VNI of the IP-VRF"}
```

<details class="deeper"><summary>Going deeper: overlay indexes and the Type 5 route key</summary>

Two fields in the figure are zero in this fabric and worth knowing anyway: the Ethernet Segment Identifier (ESI) and the Gateway IP Address. They exist for prefixes that sit *behind* something, such as a firewall or a virtual appliance. There the route should resolve through that thing rather than straight to a VTEP.

RFC 9136 calls them **overlay indexes**, next hops inside the tenant's own address space ([RFC 9136 §2.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-2.1)). This is the firewall example from above, seen in the route itself. A Type 5 route with a Gateway IP says "send traffic for this prefix to whichever VTEP currently hosts this IP". When the appliance moves, only its Type 2 route changes, and every prefix behind it follows. The ESI does the same job for a device with no IP address of its own, such as a Layer 2 firewall. When it isn't used that way it must be all zeros, whether the servers are multihomed or not ([RFC 9136 §3.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.1)). In the interface-less model used here both are zero, and the route resolves through its BGP next hop and Router's MAC alone.

The route key is the RD, Ethernet Tag, prefix length and prefix. Two border leaves advertising `0.0.0.0/0` with different RDs are therefore two routes, and a compute leaf can use both as Equal-Cost Multi-Path (ECMP) next hops.

**Where Route Type 5 came from.** The first draft dates from July 2013. Its authors came from Alcatel-Lucent, Nuage Networks and Bloomberg. Like RFC 9135, the result became an RFC in October 2021.

</details>

When `leaf1`'s `ip-vrf tenant-a` imports `target:65500:50000`, it installs `192.168.20.0/24` as a `bgp-evpn` route. The next hop is `10.255.0.12`, over VXLAN L3 VNI `50000`.

A subnet can also be stretched across several leaves. Then symmetric IRB uses both route types together:

- Type 2 `/32` host routes, carrying both the L2 VNI and the L3 VNI, send traffic straight to whichever leaf hosts that server now.
- The Type 5 `/24` route is the fallback for silent hosts, servers that haven't sent anything yet, so no leaf has a Type 2 route for them.

The second point is why RFC 9135 requires leaves to advertise subnet routes in symmetric IRB when not every leaf has every subnet. Here leaf1 doesn't have the server's subnet, so it can't send an ARP request there itself. The Type 5 route brings the packet to a leaf that can. That leaf's ARP request wakes the server, its reply produces a Type 2 route, and later packets go straight to the right leaf ([RFC 9135 §5.3](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.3)).

```show
title: Type 5 carries a whole subnet, then the leaves route to it
text: leaf2 serves 192.168.20.0/24 in ip-vrf tenant-a; leaf1 does not.
simplifies: One route through one spine; the route reflector passes it on unchanged.
stage:
  nodes:
    spine1: [500, 40]
    leaf1: {at: [250, 200], label: "VTEP .11"}
    leaf2: {at: [750, 200], label: "VTEP .12"}
    h1: {at: [250, 360], kind: host, label: 192.168.10.10}
    h2: {at: [750, 360], kind: host, label: 192.168.20.20}
  links: [leaf1-spine1, leaf2-spine1, h1-leaf1, h2-leaf2]
tables:
  "leaf1: ip-vrf tenant-a":
    columns: [prefix, next hop, VNI]
    rows:
      - [192.168.10.0/24, irb0.10, local]
simulate:
  - caption: leaf2 originates a Type 5 route for its irb0 subnet, RD 10.255.0.12:500, prefix 192.168.20.0/24, label L3 VNI 50000, next hop 10.255.0.12, RT target:65500:50000 and its RMAC.
    send: [{path: [leaf2, spine1, leaf1], label: "Type 5 · 192.168.20.0/24", color: "#1c7ed6"}]
  - caption: leaf1's tenant-a imports target:65500:50000 and installs the prefix as a bgp-evpn route.
    tables: {"leaf1: ip-vrf tenant-a": {set: [[192.168.20.0/24, "10.255.0.12", "50000"]]}}
  - caption: h1 sends to h2, a silent host leaf1 has never heard of. The /24 matches, and leaf1 routes it over L3 VNI 50000 to leaf2, which can ARP for h2 locally.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "dst 192.168.20.20", color: "#e8590c"}]
```

```quiz
question: "Why does a fabric need Type 5 routes when Type 2 routes can already carry host IPs?"
choices:
  - text: "Type 5 carries whole prefixes such as 192.168.20.0/24 or 0.0.0.0/0, including subnets with silent hosts and external routes"
    correct: true
    why: "Type 2 only covers hosts a leaf has actually learned; a prefix route reaches every address in the subnet."
  - text: "Type 2 routes can't carry an L3 VNI"
    why: "Type 2 can carry both an L2 and an L3 VNI; the gap is prefixes, not VNIs."
  - text: "Type 5 replaces Type 3 for flooding"
    why: "Type 3 still builds flood lists; Type 5 is purely for IP prefixes."
```

## Border leaves, VRF-lite, and default-route injection

**The problem.** Tenants need to reach the outside world, but the spines should stay simple. A spine forwards packets using only the underlay `/31` links and the leaf loopbacks. It has no VXLAN tunnels, no tenant IP-VRFs and no WAN routes in its forwarding tables. Plugging the WAN routers into the spines would change that: every spine would need every tenant's IP-VRF. A mistake in one tenant's WAN peering would then sit on the devices that every other tenant depends on.

One thing the spines do hold. In these labs they are the EVPN route reflectors, so they keep the tenants' EVPN routes in BGP memory and pass them on ([RFC 4456 §6](https://www.rfc-editor.org/rfc/rfc4456.html#section-6)). A WAN route that the border leaf sends into the fabric passes through them too. They just never forward a packet with it.

**The fix.** A dedicated **border leaf** (`border1`) connects to the spines just like any compute leaf. Like any leaf, it holds each tenant's IP-VRF (`tenant-a`, L3 VNI `50000`). On its outside, it hands plain IPv4 routing to an external WAN router (`wan1`), over one interface or subinterface per tenant. This design is called **VRF-lite**.

**What it costs.** The standard for provider VPNs describes the same handoff. It says the method "just works", and adds that it doesn't scale as well as the others ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)). That is still the trade-off. You gain a neighbor that needs to know nothing about your fabric, and you pay with one more interface and session for every tenant.

```mermaid
flowchart LR
  H1["h1<br/>192.168.10.10"] --> L1["leaf1<br/>ip-vrf tenant-a"]
  L1 -->|"EVPN Type 5<br/>L3 VNI 50000"| B1["border1<br/>ip-vrf tenant-a"]
  B1 -->|"VRF-lite eBGP<br/>10.0.100.0/31"| W1["wan1<br/>AS 65200"]
  W1 --> E1["ext1<br/>203.0.113.10"]
```

The two worlds must not mix: the fabric's own addresses are none of the WAN's business. So the border leaf runs two separate BGP instances:

1. **Fabric BGP (in `default`):** the `/31` external BGP (eBGP) underlay, plus internal BGP (iBGP) EVPN sessions between loopbacks to the spines.
2. **External eBGP (inside `ip-vrf tenant-a`):** plain IPv4 eBGP to `wan1`. `wan1` sees only standard IPv4 eBGP, so it never needs to speak VXLAN or EVPN.

`border1` learns an external prefix (`203.0.113.0/24`) from `wan1` inside `tenant-a`. It then **re-originates** it into the fabric: it sends it out again, as its own EVPN Route Type 5, carrying L3 VNI `50000` and `border1`'s VTEP loopback (`10.255.0.12`) as next hop.

Compute leaves never need `wan1`'s IP address or Autonomous System Number (ASN) to forward a packet: the next hop they see is border1. The ASN is still visible to them, though, because border1 leaves it in the route's Autonomous System path (AS_PATH), the list of networks a route has crossed.

**Just send a default.** The Internet's IPv4 table held about 1,050,000 prefixes at the start of 2026 ([APNIC, January 2026](https://blog.apnic.net/2026/01/08/bgp-in-2025/)). Copying every one into every compute leaf wastes the leaf's Forwarding Information Base (FIB) memory, the table its hardware forwards from. Instead:

1. `wan1` sends a single **default route (`0.0.0.0/0`)** over eBGP.
2. `border1`'s inbound policy accepts `0.0.0.0/0`.
3. `border1` re-originates `0.0.0.0/0` as one EVPN Route Type 5 into `tenant-a`.

What a default costs is knowledge. A leaf with only a default can't tell a reachable destination from an unreachable one, and can't pick the better of two exits. It sends everything to the border and lets the border decide.

Why learn the default from `wan1` rather than configure a static default route on `border1`? Because a learned route follows the session. When the session ends, `border1` withdraws `0.0.0.0/0` from EVPN instead of blackholing tenant traffic.

It depends on what fails. If the link itself goes down, a plain static route disappears too: SR Linux removes one that has no usable next hop left ([Nokia SR Linux 25.10, Static routes](https://documentation.nokia.com/srlinux/25-10/books/config-basics/network-instances.html)). The difference shows when the link stays up but the WAN router stops working. The eBGP session then ends when its hold timer runs out, and the learned default goes with it. The static route stays, because its interface is still up. (Bidirectional Forwarding Detection (BFD) on the next hop can close that gap.)

RFC 7938 gives the same advice, with a border router in mind that loses all its WAN sessions at once: pass on the default learned from the WAN, rather than creating one with complicated conditions ([RFC 7938 §5.2.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.4)). One limit remains. A learned default proves only that the WAN router is alive and sending it, not that it can still reach the outside itself.

```show
title: The border leaf re-originates the outside world
text: wan1 speaks plain IPv4 eBGP in VRF tenant-a; the fabric speaks EVPN.
simplifies: One tenant and one spine; the fabric BGP and the VRF-lite session run in separate instances on border1.
stage:
  nodes:
    h1: {at: [60, 360], kind: host, label: 192.168.10.10}
    leaf1: [60, 180]
    spine1: [330, 40]
    border1: {at: [600, 180], label: "VTEP .12"}
    wan1: {at: [850, 180], label: AS65200}
    ext1: {at: [850, 360], kind: host, label: 203.0.113.10}
  links: [h1-leaf1, leaf1-spine1, border1-spine1, border1-wan1, wan1-ext1]
tables:
  "leaf1: ip-vrf tenant-a":
    columns: [prefix, next hop]
    rows:
      - [192.168.10.0/24, local]
simulate:
  - caption: wan1 originates a default route over VRF-lite eBGP inside tenant-a. border1's inbound policy accepts 0.0.0.0/0.
    send: [{from: wan1, to: border1, label: "eBGP · 0.0.0.0/0", color: "#1c7ed6"}]
  - caption: border1 re-originates it into the fabric as one EVPN Type 5 route, L3 VNI 50000, next hop its VTEP 10.255.0.12. leaf1 never needs wan1's address or ASN to forward; the ASN is still visible in the AS path.
    send: [{path: [border1, spine1, leaf1], label: "Type 5 · 0.0.0.0/0", color: "#1c7ed6"}]
    tables: {"leaf1: ip-vrf tenant-a": {set: [[0.0.0.0/0, "border1 · VNI 50000"]]}}
  - caption: h1 sends to ext1, 203.0.113.10. leaf1 follows the default to border1, which routes it out its VRF-lite interface to wan1.
    send: [{path: [h1, leaf1, spine1, border1, wan1, ext1], label: "dst 203.0.113.10", color: "#e8590c"}]
  - caption: The WAN link fails. border1's eBGP session drops, the learned default is gone, and border1 withdraws its Type 5 route, so leaf1 stops sending traffic into a dead end. Had wan1 died behind a live link, the hold timer would have ended the session with the same result, but a static default would have stayed.
    links: {border1:wan1: down}
    send: [{path: [border1, spine1, leaf1], label: "WITHDRAW 0.0.0.0/0", color: "#c92a2a"}]
    tables: {"leaf1: ip-vrf tenant-a": {del: [0.0.0.0/0]}}
```

```quiz
question: "Why does border1 learn 0.0.0.0/0 from wan1 by eBGP instead of using a static default route?"
choices:
  - text: "If wan1 stops working, the session ends, the learned route disappears and border1 withdraws it from the fabric"
    correct: true
    why: "A learned route follows the session, so the fabric stops sending traffic toward a dead exit. A static route would stay as long as the link is up, and blackhole it."
  - text: "Static routes can't be re-originated as Type 5"
    why: "They can be; the problem is that a static route doesn't notice when wan1 dies while the link stays up."
  - text: "eBGP gives the default route a shorter AS path"
    why: "There's only one way out here; the reason is failure handling, not path selection."
```

```quiz
question: "Why connect wan1 to a border leaf rather than directly to the spines?"
choices:
  - text: "So spines need no tenant VRFs, and no external routes in their forwarding tables"
    correct: true
    why: "The border leaf holds the tenant IP-VRFs like any leaf. The spines still reflect its EVPN routes, but never forward a packet with them."
  - text: "Because spines can't run eBGP"
    why: "Spines run eBGP in the underlay; the point is keeping tenant forwarding off them."
  - text: "Because wan1 must speak VXLAN to reach the fabric"
    why: "wan1 speaks plain IPv4 eBGP; the border leaf does the VXLAN and EVPN part."
```

<details class="deeper"><summary>Going deeper: border leaf design choices</summary>

- **Why not peer with the WAN in the default table?** Tenant routes and fabric loopbacks would share one table, and a route from outside could collide with an underlay address or take it over. VRF-lite keeps each tenant's external routes inside that tenant's IP-VRF.
- **Why more than one border leaf.** With a single one, its failure cuts every tenant off from the outside. The 2014 framework for these networks describes two or more gateways to the outside, and says a gateway may itself connect to two or more edge nodes in the external network ([RFC 7365 §3.2](https://www.rfc-editor.org/rfc/rfc7365.html#section-3.2)). With a pair, each has its own WAN session and both originate `0.0.0.0/0` as Type 5. Compute leaves can use both as ECMP next hops, and losing one border withdraws only its route.
- **AS_PATH through the fabric.** When a border leaf re-originates the WAN's routes as EVPN, the external AS_PATH may or may not be kept on the Type 5 route. Keeping it lets ordinary AS loop detection see where a route has been ([RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2)). Dropping it can leave redundant gateways open to loops. RFC 10039 (September 2026) describes both ways. Its default starts the attributes afresh, and it warns that redundant gateways may then see routing loops ([RFC 10039 §5.1](https://www.rfc-editor.org/rfc/rfc10039.html#section-5.1)). The other mode keeps a chosen set of them, AS_PATH included ([§5.2](https://www.rfc-editor.org/rfc/rfc10039.html#section-5.2)). The same RFC adds a new attribute, D-PATH, that lists the domains a route has crossed. Check what your platform does before connecting two fabrics through the same WAN.
- **Scale of VRF-lite.** Each tenant needs its own subinterface and BGP session on the border and the WAN router. With hundreds of tenants that is a lot to keep in step. The alternative is an MPLS or EVPN handoff, where one session carries every tenant, separated by RDs and RTs. The WAN side must then understand those routes, and both sides must agree on which Route Targets cross the border ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)).

**Where the border leaf and VRF-lite came from.** Neither part is new. RFC 7938, the 2016 description of BGP in large data centers, already suggests a dedicated cluster for the WAN connections, with "Border Routers" in it ([RFC 7938 §5.2.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.4)). The handoff is older still. The 2006 standard for provider VPNs lists it as the first way to join two networks: one subinterface per VPN, plain IPv4 over eBGP, each side treating the other as a customer router ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)).

**Where the default route came from.** The idea was there from the start: the first version of the draft on routing in EVPN, from February 2013, already gave data center devices a default route pointing at the WAN gateway, so they needn't know addresses elsewhere ([draft version 00, §4.3](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-evpn-inter-subnet-forwarding-00.txt)).

</details>

## Seen in a running lab

In `dc-evpn-irb-route-type-5-forwarding`, `leaf2` advertises its subnet `192.168.20.0/24` as a
Route Type 5. `leaf1` receives it from both route reflectors; the one it uses (trimmed):

```text
A:leaf1# show network-instance default protocols bgp routes evpn route-type 5 detail
...
Route Distinguisher: 10.255.0.12:500
Tag-ID             : 0
ip-prefix-len      : 24
ip-prefix          : 192.168.20.0/24
neighbor           : 10.255.0.1
path-id            : 0
Gateway IP         : 0.0.0.0
Received paths     : 1
  Path 1: <Best,Valid,Used,>
    ESI               : 00:00:00:00:00:00:00:00:00:00
    Label             : 50000
...
    BGP next-hop      : 10.255.0.12
...
    Communities       : [target:65500:50000, mac-nh:1a:e5:03:ff:00:00, bgp-tunnel-encap:VXLAN]
    RR Attributes     : Originator-ID 10.255.0.12, Cluster-List is [10.255.0.1]
...
A:leaf2# info from state /platform chassis hw-mac-address
    hw-mac-address 1A:E5:03:FF:00:00
```

The prefix and its length are in the route itself. `Gateway IP 0.0.0.0` with an all-zero
Ethernet Segment Identifier (ESI) means "route straight to the next hop", the interface-less model. `Label 50000` is the L3 VNI.
`mac-nh` is SR Linux's name for the Router's MAC community, and its value is `leaf2`'s chassis
MAC. `target:65500:50000` imports the route into `tenant-a`, and `bgp-tunnel-encap:VXLAN` says
the tunnel type. In `tenant-a` the prefix becomes a `bgp-evpn` route to `10.255.0.12/32`
`(indirect/vxlan)`.

Then `h1` pings `h2`. `h1`'s gateway is the anycast address, and a capture on `spine1`'s link to
`leaf1` shows the routed packet:

```text
h1$ ip neigh
192.168.10.1 dev eth1 lladdr 00:00:5e:00:01:01 REACHABLE

$ labctl capture -c 1 dc-evpn-irb-route-type-5-forwarding spine1 e1-1 "udp port 4789"
...
22:34:57.550828 1a:98:02:ff:00:02 > 1a:9b:05:ff:00:01, ethertype IPv4 (0x0800), length 148: (tos 0x0, ttl 255, id 8, offset 0, flags [DF], proto UDP (17), length 134)
    10.255.0.11.49210 > 10.255.0.12.4789: VXLAN, flags [I] (0x08), vni 50000
1a:98:02:ff:00:00 > 1a:e5:03:ff:00:00, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 63, id 59110, offset 0, flags [DF], proto ICMP (1), length 84)
    192.168.10.10 > 192.168.20.20: ICMP echo request, id 5249, seq 1, length 64
```

This is the trace from this lesson, measured:

- `h1` resolved its gateway to the shared virtual MAC `00:00:5e:00:01:01`.
- On the wire the packet travels in VNI `50000`, not a VLAN's VNI.
- The inner frame runs from `leaf1`'s system MAC (`1a:98:02:ff:00:00`; compare it with the output of the same
  `hw-mac-address` command on `leaf1`) to `leaf2`'s Router's MAC from the route above.
- The inner TTL is `63`: `leaf1` has already routed it once.

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| Host cannot ping its local anycast gateway (`192.168.10.1`) | `irb0` subinterface is bound to `mac-vrf` only, missing from `ip-vrf` (or admin down) | `irb0` operational state and `ip-vrf` interface bindings |
| Local gateways work, but inter-subnet pings across leaves fail | Missing routed L3 VNI (`type routed`), L3 VNI mismatch, or IP-VRF Route Target mismatch | Routed `vxlan-interface` state, EVPN Route Type 5 table, and `ip-vrf` route table |
| Border leaf learns `0.0.0.0/0` from `wan1`, yet compute leaves do not | Border leaf inbound eBGP policy (RFC 8212) rejects `0.0.0.0/0` before it enters the IP-VRF | Border leaf `prefix-set` and IP-VRF BGP `received-routes` |
| External WAN router cannot reach fabric hosts even though `leaf1` has the external route | Border leaf `export-policy` toward `wan1` is missing the tenant subnet | Border leaf `sent-routes` to `wan1` and `wan1` BGP table |

## Summary

- A distributed anycast gateway puts the same gateway address and MAC on every leaf, so a server is always routed by the leaf it plugs into. A virtual machine that moves keeps a valid ARP entry.
- An IRB interface joins a bridged subnet, the MAC-VRF, to the tenant's routing table, the IP-VRF.
- In asymmetric IRB the ingress leaf does all the routing, so every leaf must hold every subnet of the tenant. In symmetric IRB both leaves route, and each holds only its own subnets.
- Symmetric IRB needs one L3 VNI per tenant, however many subnets the tenant has.
- VXLAN always carries an Ethernet frame. The ingress leaf therefore addresses a routed packet's inner frame to the egress leaf's Router's MAC, which that leaf advertises in its EVPN routes.
- Spines change only the outer header, so a tenant's traceroute never shows them.
- A Type 5 route carries a whole prefix: a subnet with silent hosts, a summary, or a route from outside.
- The border leaf learns outside routes over plain IPv4 eBGP inside the tenant's IP-VRF and sends them into the fabric as its own Type 5 routes. A default learned this way disappears with the session. A static one stays while the link is up, even if the WAN router is dead.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Tromboning | The detour of traffic up to a central router and straight back down | Distributed anycast gateways |
| Distributed anycast gateway | The same gateway address on every leaf; each server uses the copy on its own leaf | Distributed anycast gateways |
| Integrated Routing and Bridging (IRB) interface | An interface with one side in a bridged subnet and one side in a routing table | Distributed anycast gateways |
| IP-VRF | The tenant's private routing table | Distributed anycast gateways |
| Asymmetric IRB | The ingress leaf routes; the egress leaf only bridges | Asymmetric IRB (route-bridge) |
| Symmetric IRB | Both leaves route, with one transit tunnel per tenant between them | Symmetric IRB (route-route) |
| L3 VNI | The number of the tenant's transit tunnel for routed traffic | Symmetric IRB (route-route) |
| Router's MAC (RMAC) | The egress leaf's own MAC, used as the destination of the inner frame | The Router's MAC and inner packet fields |
| Route Type 5 | An EVPN route that carries an IP prefix between tenant IP-VRFs | EVPN Route Type 5 (IP Prefix Route) |
| Interface-less model | The tunnel runs straight from one IP-VRF to the other | EVPN Route Type 5 (IP Prefix Route) |
| Border leaf | A leaf that connects the tenants' IP-VRFs to an external router | Border leaves, VRF-lite, and default-route injection |
| VRF-lite | Plain IPv4 routing handed over on one interface or subinterface per tenant | Border leaves, VRF-lite, and default-route injection |

## Check your understanding

1. Why must an `irb0` subinterface be bound to *both* a `mac-vrf` and an `ip-vrf` before a server can ping its default gateway?

   <details class="deeper"><summary>Answer</summary>

   The `mac-vrf` attaches the gateway to the Layer 2 broadcast domain, so ARP requests and frames from the host can reach it. The `ip-vrf` gives the gateway a Layer 3 IP stack and routing table. Without both bindings, the IRB on SR Linux answers no ARP and routes nothing. (SR Linux still shows it oper `up` with only the `mac-vrf`.) On a Linux leaf the gateway would answer, but from the wrong table.

   </details>

2. In symmetric IRB, `leaf1` hosts `vlan10` and `leaf2` hosts `vlan20`, both inside `ip-vrf tenant-a` (L3 VNI `50000`). What destination MAC address does `leaf1` put in the **inner** Ethernet header of a VXLAN packet routed from `h1` to `h2`?

   <details class="deeper"><summary>Answer</summary>

   `leaf2`'s **RMAC**, learned from the Router's MAC Extended Community on `leaf2`'s EVPN Route Type 5. `leaf1` does not know `h2`'s MAC, and doesn't need it. `leaf2` takes the L3 VNI as the sign to do a Layer 3 lookup inside `ip-vrf tenant-a`.

   </details>

3. When `h1` runs `traceroute` to `h2` across a symmetric IRB fabric, why do `spine1` and `spine2` not appear as hops?

   <details class="deeper"><summary>Answer</summary>

   Spines route only on the outer IP header and lower only the outer TTL. They never touch the inner TTL, so `traceroute` sees only the leaves and the destination host. It shows the ingress gateway, then the egress leaf too where that leaf lowers the TTL (as RFC 9135 says and FRR does), then `h2`.

   </details>

4. Why is it safer for a border leaf to learn `0.0.0.0/0` dynamically via eBGP from `wan1` than to redistribute a local static default route into EVPN?

   <details class="deeper"><summary>Answer</summary>

   A learned `0.0.0.0/0` disappears by itself if the `border1–wan1` session fails. `border1` then withdraws its EVPN Route Type 5, so traffic can shift to a redundant border leaf instead of blackholing. A plain static default goes away only when its link goes down. If the WAN router dies while the link stays up, the static route stays and attracts traffic into a dead end.

   </details>

## Where you'll see this

- `dc-evpn-irb-anycast-gateways`: building distributed anycast gateways `irb0.10` and `irb0.20`.
- `dc-evpn-irb-tenant-ip-vrf`: creating `ip-vrf tenant-a` and bringing local gateways up.
- `dc-evpn-irb-symmetric-irb-l3vni`: attaching routed `vxlan1.500` (L3 VNI `50000`) to `ip-vrf tenant-a`.
- `dc-evpn-irb-route-type-5-forwarding`: exchanging EVPN Route Type 5 prefixes and capturing L3 VNI `50000` with Router's MACs.
- `dc-border-leaf-vrf-lite-handoff`, `dc-border-leaf-external-ebgp-type-5`, `dc-border-leaf-default-route-injection`: terminating `tenant-a` on `border1`, peering over VRF-lite eBGP with `wan1`, and injecting `0.0.0.0/0`.
- `dc-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Sajassi et al., ["Integrated Routing and Bridging in Ethernet VPN (EVPN)"](https://www.rfc-editor.org/rfc/rfc9135.html), RFC 9135, October 2021, §1: the centralized gateway, backhauling and hairpinning called "very inefficient and sometimes impractical", routing moved onto the PEs; authors' affiliations (Distributed anycast gateways)
- Sajassi et al., ["BGP MPLS-Based Ethernet VPN"](https://www.rfc-editor.org/rfc/rfc7432.html), RFC 7432, February 2015: the first EVPN specification, its date (Distributed anycast gateways)
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): Virtual eXtensible Local Area Network (VXLAN), the inner Ethernet frame every VXLAN packet carries (The Router's MAC)
- [RFC 7432 §7.8](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.8): BGP MPLS-Based Ethernet VPN, the Default Gateway Extended Community (Distributed anycast gateways)
- [RFC 7432 §15.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-15.2): BGP MPLS-Based Ethernet VPN, sticky (static) MAC addresses (anycast gateway fold)
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): Default External BGP (EBGP) Route Propagation Behavior without Policies (What goes wrong)
- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4): Integrated Routing and Bridging in EVPN, the asymmetric and symmetric models and the TTL decrement by both PEs
- [RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1): the distributed anycast gateway and the shared gateway MAC option
- [RFC 9135 §4.2](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.2): how Type 2 routes differ between asymmetric and symmetric IRB (symmetric IRB fold)
- [RFC 9135 §5.5](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.5): the egress leaf decrements the inner TTL again
- [RFC 9135 §8.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-8.1): the Router's MAC Extended Community and its encoding
- [RFC 9136 §3.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.1): IP Prefix Advertisement in EVPN, the Route Type 5 encoding (figure)
- [RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1): the interface-less IP-VRF-to-IP-VRF model and the L3 VNI in the label field
- [RFC 5798](https://www.rfc-editor.org/rfc/rfc5798.html) and [RFC 9568](https://www.rfc-editor.org/rfc/rfc9568.html#section-7.3): Virtual Router Redundancy Protocol (VRRP) Version 3, the virtual MAC format the anycast gateway MAC follows; RFC 9568 replaced RFC 5798
- [RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1): the 1998 Virtual Router Redundancy Protocol specification and the single point of failure it removes. It has since been replaced; RFC 9568 is the current one
- [RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10): BGP/MPLS IP Virtual Private Networks (February 2006), one subinterface and one eBGP session per VPN, and how it compares with the other options (VRF-lite)
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): BGP-4, a route whose AS path contains the receiver's own AS is excluded from route selection (border leaf fold)
- [RFC 4456 §6](https://www.rfc-editor.org/rfc/rfc4456.html#section-6): BGP Route Reflection, what a route reflector receives and passes on
- [RFC 7364 §3.7](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.7): Problem Statement: Overlays for Network Virtualization (October 2014), on gateways that aren't close to the host
- [RFC 7365 §3.2](https://www.rfc-editor.org/rfc/rfc7365.html#section-3.2): Framework for Data Center Network Virtualization (October 2014), two or more gateways to the outside
- [RFC 7938 §5.2.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.4): Use of BGP for Routing in Large-Scale Data Centers (August 2016), the border cluster and why to pass on a learned default
- RFC 9135 [§1](https://www.rfc-editor.org/rfc/rfc9135.html#section-1), [§4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4), [§4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1) and [§4.2](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.2): why a leaf must bridge and route, the lookups and table sizes of the two models, the reasons for one shared MAC, and when each model fits
- RFC 9135 [§5.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.1) and [§6.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-6.1): the Type 2 route in each model; [§5.3](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.3): why subnet routes are mandatory in symmetric IRB; [§5.4](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.4): when an inner Ethernet header is needed; [§9.1.2](https://www.rfc-editor.org/rfc/rfc9135.html#section-9.1.2): an egress leaf that recognizes its own MAC
- RFC 9136 [§2.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-2.1) and [§2.2](https://www.rfc-editor.org/rfc/rfc9136.html#section-2.2): overlay indexes, and why Type 2 routes don't suit prefixes; [§3.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.1): when the Ethernet Segment Identifier must be zero; [§4.4](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4) and [§4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1): the three models, and the VNI as the key to the IP-VRF
- Rabadan et al., [Interconnecting EVPN and IPVPN Domains](https://www.rfc-editor.org/rfc/rfc10039.html), RFC 10039, September 2026: [§5.1](https://www.rfc-editor.org/rfc/rfc10039.html#section-5.1) and [§5.2](https://www.rfc-editor.org/rfc/rfc10039.html#section-5.2), what happens to AS_PATH when a route is re-originated, and the D-PATH attribute (border leaf fold)
- Sajassi, Salam, Rekhter and Drake, [IP Inter-Subnet Forwarding in E-VPN, draft version 00](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-evpn-inter-subnet-forwarding-00.txt), February 2013: the first proposal, where the ingress device does the routing, and the default route toward the WAN gateway
- Sajassi et al., [IP Inter-Subnet Forwarding in EVPN, draft version 03](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-evpn-inter-subnet-forwarding-03.txt), February 2014: the asymmetric and symmetric models by name
- Rabadan et al., [IP Prefix Advertisement in E-VPN, draft version 00](https://www.ietf.org/archive/id/draft-rabadan-l2vpn-evpn-prefix-advertisement-00.txt), July 2013: the authors, and why existing VPN routes weren't used
- [Nokia SR Linux 25.10 VPN Services Guide, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html): the static route for the anycast gateway, the interface-less model, routes advertised without a policy, and the ignored inner Ethernet header
- [Nokia SR Linux 25.10 Configuration Basics, Network-instances](https://documentation.nokia.com/srlinux/25-10/books/config-basics/network-instances.html): when a static route is removed, and BFD for its next hop
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/stable-10.4/evpn.html): advertising the gateway's own address, and advertising IPv4 routes as Type 5
- Linux 6.12 source: [net/bridge/br_arp_nd_proxy.c](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_arp_nd_proxy.c) (ARP suppression on a bridge) and [net/bridge/br_input.c](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_input.c) (a frame for the bridge's own MAC is passed up)
- Geoff Huston, [BGP in 2025](https://blog.apnic.net/2026/01/08/bgp-in-2025/), APNIC Blog, January 2026: the size of the IPv4 table
