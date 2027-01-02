# Symmetric IRB, L3 VNI, and the Router's MAC

## Introduction

**The routing layer in brief.** Each leaf is the gateway for its own servers, and each tenant has
its own routing table, an IP-VRF, on every leaf. The first lab of this series,
`dc-evpn-irb-anycast-gateways`, tells where distributed gateways came from.

**The problem: which leaf routes?** A packet from `vlan10` on one leaf to `vlan20` on another has
to be routed somewhere. If the first leaf does all the routing, it must carry every subnet of the
tenant and know the address of every host in them, even where it has none of its own
([Request for Comments (RFC) 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4)).
Symmetric Integrated Routing and Bridging (IRB) shares the work: each leaf routes, and the two meet
in one routed tunnel per tenant.

**Where it came from.** The first proposal for routing between Ethernet Virtual Private Network
(EVPN) subnets, in February 2013, had the ingress device do all of the routing work, and the egress
device only bridge ([first draft, §4.1](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-evpn-inter-subnet-forwarding-00.txt)). The February 2014 version described two models and named them asymmetric and
symmetric ([draft version 03, §4 and §5](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-evpn-inter-subnet-forwarding-03.txt)).
Both made it into RFC 9135 in 2021. The reading `dc-reading-evpn-irb-border` tells that story.

**Where this lab fits.** This is the third of four labs in the EVPN routing series of the data
center module. You bind a routed Layer 3 VXLAN Network Identifier (L3 VNI) to the tenant's IP-VRF,
and see why symmetric IRB needs each leaf's own Media Access Control (MAC) address. The last lab,
`dc-evpn-irb-route-type-5-forwarding`, advertises the tenant's subnets over it.

## Before you start

<!-- only: srl -->
- `dc-evpn-irb-tenant-ip-vrf`: the isolated Internet Protocol Virtual Routing and Forwarding (IP-VRF) instance `tenant-a`, with local gateways up.
<!-- /only -->
<!-- only: frr -->
- `dc-evpn-irb-tenant-ip-vrf-frr`: Virtual Routing and Forwarding (VRF) instance `tenant-a`, with the local gateways in it.
<!-- /only -->
- From the earlier labs in this module: anycast gateways, the Virtual Extensible LAN (VXLAN) header and the VXLAN Network Identifier (VNI) in it, Route Types 2 and 3, Route Targets, and route reflection on the spines.
<!-- only: frr -->
- From Linux networking: creating bridges and VXLAN devices, and putting an interface into a VRF.
<!-- /only -->

## Scenario

<!-- only: srl -->
`h1` and `h2` can now ping their local gateways inside `ip-vrf tenant-a`. Yet `leaf1` doesn't host `vlan20`, and `leaf2` doesn't host `vlan10`. The two leaves must route between the subnets across Virtual Extensible LAN (VXLAN), without stretching every Virtual LAN (VLAN) to every leaf. For that they need a shared Layer 3 (L3) transit tunnel. In this lab you bind a routed Layer 3 VXLAN Network Identifier (L3 VNI), `50000`, to `ip-vrf tenant-a`. You also see why symmetric Integrated Routing and Bridging (IRB) relies on each leaf's own Media Access Control (MAC) address.
<!-- /only -->
<!-- only: frr -->
`h1` and `h2` can ping their gateways inside VRF `tenant-a`. Yet `leaf1` has no `vlan20`, and `leaf2` has no `vlan10`. The two leaves must route between the subnets across Virtual Extensible LAN (VXLAN), without stretching every Virtual LAN (VLAN) to every leaf. For that they need a shared Layer 3 (L3) transit tunnel. In this lab you build the routed Layer 3 VXLAN Network Identifier (L3 VNI), `50000`, for VRF `tenant-a`. You also see why symmetric Integrated Routing and Bridging (IRB) relies on each leaf's own Media Access Control (MAC) address.
<!-- /only -->

<!-- only: srl -->
| Node | Local L2 VNI | Shared L3 VNI | IP-VRF |
<!-- /only -->
<!-- only: frr -->
| Node | Local L2 VNI | Shared L3 VNI (Linux devices) | VRF |
<!-- /only -->
|------|--------------|---------------|--------|
<!-- only: srl -->
| `leaf1` | `10010` (`vxlan1.10`) | `50000` (`vxlan1.500`, `routed`) | `tenant-a` |
| `leaf2` | `10020` (`vxlan1.20`) | `50000` (`vxlan1.500`, `routed`) | `tenant-a` |
<!-- /only -->
<!-- only: frr -->
| `leaf1` | `10010` (`vxlan10010` in `br10`) | `50000` (`vxlan50000` in `br50000`) | `tenant-a` |
| `leaf2` | `10020` (`vxlan10020` in `br20`) | `50000` (`vxlan50000` in `br50000`) | `tenant-a` |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
Here you build the **routed L3 VNI**, the transit tunnel that connects `tenant-a` across leaves. For the full symmetric IRB architecture, read `dc-reading-evpn-irb-border`.
<!-- /only -->
<!-- only: frr -->
Here you build the **routed L3 VNI** that connects `tenant-a` across leaves. For the full symmetric IRB architecture, read `dc-reading-evpn-irb-border`.
<!-- /only -->

### Asymmetric vs symmetric IRB

**The question.** `h1` in `vlan10` on `leaf1` sends to `h2` in `vlan20` on `leaf2`. Which leaf routes the packet? Request for Comments (RFC) 9135 §4 defines two answers.

**Asymmetric IRB ("route-bridge").** The ingress leaf, where the packet enters the fabric (`leaf1`), does the only Layer 3 lookup:

1. `leaf1` routes `h1`'s packet from `vlan10` into `vlan20`, locally.
2. It rewrites the inner destination MAC to `h2`'s MAC.
3. It bridges the frame across Layer 2 (L2) VNI `10020` to `leaf2`, which simply bridges it out to `h2`.

<!-- only: srl -->
The catch is scale. The ingress leaf has to know the destination's MAC. So every leaf that serves the tenant must configure *every* VLAN of that tenant. It must also hold the MAC and Address Resolution Protocol (ARP) entry of every host in them, even in VLANs where it has no hosts of its own ([RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4)).
<!-- /only -->
<!-- only: frr -->
The catch is scale. The ingress leaf has to know the destination's MAC. So every leaf that serves the tenant must carry *every* VLAN of that tenant. It must also hold the MAC and Address Resolution Protocol (ARP) entry of every host in them, even in VLANs where it has no hosts of its own ([RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4)).
<!-- /only -->

<!-- only: srl -->
**Symmetric IRB ("route-route").** One shared **L3 VNI (`50000`)** per tenant IP-VRF removes that waste:
<!-- /only -->
<!-- only: frr -->
**Symmetric IRB ("route-route").** One shared **L3 VNI (`50000`)** per tenant VRF removes that waste:
<!-- /only -->

<!-- only: srl -->
1. `leaf1` routes `h1`'s packet inside `ip-vrf tenant-a`, into L3 VNI `50000` toward `leaf2`.
2. `leaf2` decapsulates VNI `50000` and routes the packet a second time, inside its own `ip-vrf tenant-a`, out to `h2` on `vlan20`.
<!-- /only -->
<!-- only: frr -->
1. `leaf1` routes `h1`'s packet inside VRF `tenant-a`, into L3 VNI `50000` toward `leaf2`.
2. `leaf2` decapsulates it and routes the packet a second time, inside its own `tenant-a`, out to `h2` on `vlan20`.
<!-- /only -->

<!-- only: srl -->
`leaf1` never needs `vlan20` or `h2`'s MAC, and `leaf2` never needs `vlan10` or `h1`'s MAC. When most VLANs live on only a few leaves, that saves a lot of Media Access Control Virtual Routing and Forwarding (MAC-VRF) and ARP state.
<!-- /only -->
<!-- only: frr -->
`leaf1` never needs `vlan20` or `h2`'s MAC, and `leaf2` never needs `vlan10` or `h1`'s MAC. When most VLANs live on only a few leaves, that saves a lot of MAC and ARP state.
<!-- /only -->

**What it costs.** Now the egress leaf, where the packet leaves the fabric, has to route too, and every tenant needs an L3 VNI of its own. The saving also depends on where the hosts are. If every leaf has hosts in every subnet of the tenant, each leaf needs all those MAC and ARP entries anyway. Asymmetric IRB is then the simpler choice, and it saves room in the routing table, because it installs no host routes there.

RFC 9135 leaves the decision to the operator. It calls it a trade-off between scale, where symmetric IRB does better, and a simpler control plane, where asymmetric IRB does ([RFC 9135 §4.2](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.2)). In this lab each VLAN exists on one leaf only, which is the case symmetric IRB suits.

```show
title: Asymmetric and symmetric IRB on the same packet
text: Simulated. h1 (192.168.10.10, vlan10 on leaf1) sends to h2 (192.168.20.20, vlan20 on leaf2).
tables:
  "State leaf1 needs":
    columns: [item, asymmetric, symmetric]
    rows:
      - [vlan10 + h1 MAC, "yes", "yes"]
      - [vlan20 + h2 MAC, "yes", "no"]
      - [L3 VNI 50000, "no", "yes"]
simulate:
  - caption: Asymmetric. leaf1 routes into vlan20 and bridges across L2 VNI 10020 with h2's MAC inside; leaf2 just bridges. leaf1 had to carry vlan20 and h2's MAC.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "VNI 10020 · dst MAC h2", color: "#c92a2a"}]
  - caption: Symmetric. leaf1 routes in tenant-a into L3 VNI 50000; leaf2 routes again in its own tenant-a and bridges to h2. Neither leaf needs the other's VLAN.
    send: [{path: [h1, leaf1, spine2, leaf2, h2], label: "VNI 50000 · routed twice", color: "#2b8a3e"}]
```

<!-- only: srl -->
### Why VXLAN L3 VNI needs the Router's MAC (RMAC)
<!-- /only -->
<!-- only: frr -->
### Why the L3 VNI needs the Router's MAC (RMAC)
<!-- /only -->

<!-- only: srl -->
**The problem.** VXLAN always carries an inner Ethernet frame (RFC 7348 §5), even for routed Layer 3 traffic. So the routed packet needs an inner destination MAC. `leaf1` routes a packet from `h1` (`192.168.10.10`) to `h2` (`192.168.20.20`) into **L3 VNI `50000`**. But it doesn't know `h2`'s MAC, because `vlan20` doesn't exist on `leaf1`. And it can't use the shared anycast MAC, because every leaf owns that one.
<!-- /only -->
<!-- only: frr -->
**The problem.** VXLAN always carries an inner Ethernet frame (RFC 7348 §5), even for routed traffic. So the routed packet needs an inner destination MAC. `leaf1` routes a packet from `h1` (`192.168.10.10`) to `h2` (`192.168.20.20`) into **L3 VNI `50000`**. But it doesn't know `h2`'s MAC, because there is no `vlan20` on `leaf1`. And it can't use the shared anycast MAC, because every leaf owns that one.
<!-- /only -->

<!-- only: srl -->
**The fix.** Each leaf has a unique **Router's MAC (RMAC)**: on SR Linux, its system MAC. It advertises the RMAC in Border Gateway Protocol (BGP), in the **Ethernet Virtual Private Network (EVPN) Router's MAC Extended Community** (RFC 9135 §8.1).
<!-- /only -->
<!-- only: frr -->
**The fix.** Each leaf has a unique **Router's MAC (RMAC)**. It advertises the RMAC in Border Gateway Protocol (BGP), in the **Ethernet Virtual Private Network (EVPN) Router's MAC Extended Community** (RFC 9135 §8.1).
<!-- /only -->

<!-- only: srl -->
**Why carry a MAC for a routed packet at all?** The reason is the tunnel, not the routing. A Multiprotocol Label Switching (MPLS) tunnel can carry the bare IP packet, with no Ethernet header inside. VXLAN can't, so two MAC addresses have to be filled in, and the ingress leaf must learn the second one from somewhere ([RFC 9135 §5.4](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.4)).
<!-- /only -->
<!-- only: frr -->
**Why carry a MAC for a routed packet at all?** The reason is the tunnel, not the routing. A Multiprotocol Label Switching (MPLS) tunnel can carry the routed packet bare, with no Ethernet header inside. VXLAN can't, so two MAC addresses have to be filled in, and the ingress leaf must learn the second one from somewhere ([RFC 9135 §5.4](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.4)).
<!-- /only -->

<!-- only: srl -->
One RMAC per leaf is enough, however many tenants the leaf serves: RFC 9136 says the MAC identifies the leaf and may be reused for all its IP-VRFs ([RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1)). The lesson's reading is that the VNI already says which tenant a packet belongs to, so the MAC only has to name the leaf.
<!-- /only -->
<!-- only: frr -->
One RMAC per leaf is enough, however many tenants the leaf serves. The VNI already says which tenant a packet belongs to, so the MAC only has to name the leaf ([RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1)).
<!-- /only -->

**On the wire**, `leaf1` wraps the packet like this:

| Layer | Value |
|---|---|
<!-- only: srl -->
| Outer IP | `10.255.0.11 → 10.255.0.12` |
<!-- /only -->
<!-- only: frr -->
| Outer Internet Protocol (IP) | `10.255.0.11 → 10.255.0.12` |
<!-- /only -->
| Outer User Datagram Protocol (UDP) | destination port `4789` |
| VXLAN | `VNI 50000` |
| Inner Ethernet | source `leaf1`'s RMAC, destination `leaf2`'s RMAC |

<!-- only: srl -->
`leaf2` decapsulates VNI `50000`. On SR Linux the VNI alone tells it to do a Layer 3 IP lookup inside `ip-vrf tenant-a`, and the inner Ethernet header is ignored ([Nokia SR Linux 25.10, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)). It builds a new Ethernet header with `h2`'s MAC and delivers the packet locally.
<!-- /only -->
<!-- only: frr -->
`leaf2` decapsulates VNI `50000` and sees its own RMAC as the inner destination. So it routes the packet in VRF `tenant-a`, rewrites the Ethernet header with `h2`'s MAC, and delivers it.
<!-- /only -->

<!-- only: srl -->
So does the RMAC matter? Yes, because not every leaf works that way. RFC 9135 walks through the same step for a leaf that does look: it finds its own MAC as the inner destination, and so knows that it must route ([RFC 9135 §9.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-9.1)). RFC 9136 has the sender use the MAC from the Router's MAC community as the inner destination ([RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1)).
<!-- /only -->
<!-- only: frr -->
On Linux that MAC really decides. A bridge hands a frame up to the IP layer only when the destination is one of its own addresses. Any other unicast address it treats as a frame to pass on to some port (read in the [Linux source](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_input.c), not tested). So a leaf that advertises the wrong RMAC still receives the packets, but never routes them.
<!-- /only -->

<!-- only: srl -->
**The VNI decides, bridge or route.** Every VXLAN packet carries a single 24-bit VNI. The egress leaf uses it to choose where the decapsulated frame goes: to a `bridged` `mac-vrf` (`10010`/`10020`) or to a `routed` `ip-vrf` (`50000`). Keeping L3 VNIs in their own number range (such as `50000+`) is a habit that helps an L3 VNI avoid colliding with a tenant's L2 VNI.
<!-- /only -->
<!-- only: frr -->
**The VNI decides, bridge or route.** Every VXLAN packet carries a single 24-bit VNI. The egress leaf uses it to decide what to do with the inner frame: bridge it in a MAC-VRF (`10010`/`10020`) or route it in an IP-VRF (`50000`). Keeping L3 VNIs in their own number range (such as `50000+`) is a habit that helps an L3 VNI avoid colliding with a tenant's L2 VNI.
<!-- /only -->

<!-- only: srl -->
```show
title: The VNI tells leaf2 whether to bridge or route
text: Simulated, as it will work after the next lab adds Type 5 routes.
tables:
  "leaf2: VXLAN interfaces":
    columns: [VNI, type, bound to]
    rows:
      - ["10020", bridged, mac-vrf vlan20]
      - ["50000", routed, ip-vrf tenant-a]
simulate:
  - caption: leaf1 routes h1's packet and sends it in VNI 50000, inner source MAC leaf1's RMAC, inner destination MAC leaf2's RMAC, outer 10.255.0.11 to 10.255.0.12.
    send: [{path: [h1, leaf1, spine1, leaf2], label: "VNI 50000 · dst RMAC leaf2", color: "#1c7ed6"}]
  - caption: leaf2 reads VNI 50000, finds vxlan1.500, type routed, and hands the packet to an IP lookup in tenant-a. A VNI 10020 packet would instead go to a MAC lookup in vlan20.
    ports: {leaf2:e1-1: {text: "VNI 50000 → route", tone: info}}
  - caption: leaf2 rewrites the Ethernet header with h2's MAC, found in its own vlan20, and delivers.
    send: [{from: leaf2, to: h2, label: "dst MAC h2", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: The VNI tells leaf2 whether to bridge or route
text: Simulated, as it will work once the next lab adds Type 5 routes. h1 (192.168.10.10) sends to h2 (192.168.20.20).
tables:
  "leaf2: what a VNI means":
    columns: [VNI, device, then]
    rows:
      - ["10020", vxlan10020 in br20, bridge]
      - ["50000", vxlan50000 in br50000, "route in tenant-a"]
simulate:
  - caption: h1 sends the packet to its gateway MAC on br10. leaf1 routes it in VRF tenant-a and out br50000, so the inner frame gets leaf1's RMAC as source and leaf2's RMAC as destination.
    send: [{from: h1, to: leaf1, label: "dst .20.20 · gw MAC", color: "#e8590c"}]
  - caption: vxlan50000 wraps it, VNI 50000, outer 10.255.0.11 to 10.255.0.12, UDP 4789. The spine routes the outer header only.
    send: [{path: [leaf1, spine1, leaf2], label: "VNI 50000 · dst RMAC leaf2", color: "#1c7ed6"}]
  - caption: On leaf2, VNI 50000 belongs to vxlan50000. The inner destination is br50000's own MAC, so the packet goes up to VRF tenant-a, is routed to br20, and is delivered to h2 with h2's MAC.
    send: [{from: leaf2, to: h2, label: "dst MAC h2", color: "#e8590c"}]
    ports: {leaf2:eth3: {text: "routed · br20", tone: ok}}
```
<!-- /only -->

<!-- only: srl -->
```figure
type: header
title: Inner Ethernet header in a symmetric IRB packet, leaf1 to leaf2
note: "Layout from IEEE 802.3."
fields:
  - {name: Destination MAC, bytes: 6, value: "leaf2 RMAC", highlight: true, about: "Router's MAC (RMAC) of the egress leaf; SR Linux ignores it and routes because of the VNI"}
  - {name: Source MAC, bytes: 6, value: "leaf1 RMAC", about: "Router's MAC (RMAC) of the ingress leaf"}
  - {name: EtherType, bytes: 2, value: "0x0800", about: "Which protocol follows: 0x0800 is IPv4"}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: Inner Ethernet header in a symmetric IRB packet, leaf1 to leaf2
note: "Layout from IEEE 802.3."
fields:
  - {name: Destination MAC, bytes: 6, value: "leaf2 RMAC", highlight: true, about: "Router's MAC (RMAC) of the egress leaf: tells it to route, not bridge"}
  - {name: Source MAC, bytes: 6, value: "leaf1 RMAC", about: "Router's MAC (RMAC) of the ingress leaf"}
  - {name: EtherType, bytes: 2, value: "0x0800", about: "Which protocol follows: 0x0800 is IPv4"}
```
<!-- /only -->

<!-- only: srl -->
### Reading the `show` output in this lab
<!-- /only -->
<!-- only: frr -->
### How Linux and FRR build an L3 VNI
<!-- /only -->

<!-- only: srl -->
In `show tunnel-interface vxlan1 vxlan-interface brief` on `leaf1`, compare the two rows:
<!-- /only -->
<!-- only: frr -->
Linux itself lets a VXLAN device stand alone ([Linux kernel documentation, VXLAN](https://docs.kernel.org/networking/vxlan.html)). The EVPN setup of FRRouting (FRR) puts each one in a bridge, and a "routed" VNI is no exception ([FRR 10.4, EVPN](https://docs.frrouting.org/en/stable-10.4/evpn.html)). The L3 VNI is built from the same pieces as an L2 VNI, put together differently:
<!-- /only -->

<!-- only: srl -->
| Interface | `Type` | `Ingress VNI` | Bound to |
|---|---|---|---|
| `vxlan1.10` | `bridged` | `10010` | `mac-vrf vlan10` (performs a Layer 2 MAC lookup on decapsulation) |
| `vxlan1.500` | `routed` | `50000` | `ip-vrf tenant-a` (performs a Layer 3 IP lookup on decapsulation) |
<!-- /only -->
<!-- only: frr -->
| Piece | L2 VNI 10010 | L3 VNI 50000 |
|---|---|---|
| VXLAN device | `vxlan10010` | `vxlan50000` |
| Bridge | `br10`, with the server port `eth3` | `br50000`, with nothing but the VXLAN device |
| Bridge's place | in VRF `tenant-a`, carrying the gateway address | in VRF `tenant-a`, no address at all |
| FRR's view | Type `L2`, found by `advertise-all-vni` | Type `L3`, once FRR is told `vrf tenant-a` / `vni 50000` |

`br50000` is the L3 VNI's **Switched Virtual Interface (SVI)**. It has two jobs:

- It gives routed packets an interface to leave through.
- **Its MAC becomes this leaf's RMAC.** A packet routed from `br10` into `br50000` gets that MAC as its inner source. A packet arriving on `vxlan50000` whose inner destination is that MAC is handed up to VRF `tenant-a` for routing.

FRR's guide asks for exactly this shape: a bridge with the VXLAN device as its only member, and no IP address on it, not even a link-local one ([FRR 10.4, EVPN](https://docs.frrouting.org/en/stable-10.4/evpn.html)). The guide doesn't say why. The effect is that nothing can be addressed there: the bridge is a doorway between the VRF and the tunnel, not a subnet with hosts.

The one line in FRR tells zebra, its process that works with the kernel, which VRF the VNI belongs to:

```text
vrf tenant-a
 vni 50000
exit-vrf
```

From then on, zebra lists VNI `50000` as type `L3`. It names the VNI's VRF, its SVI and its Router MAC. And it links to it every L2 VNI whose bridge is in the same VRF (`L2 VNIs: 10010`).

```show
title: Two bridges in one VRF, one L3 VNI
text: Simulated. What Task 1 builds on leaf1, step by step.
tables:
  "leaf1: show evpn vni":
    columns: [VNI, type, VRF / bridge]
    rows:
      - ["10010", L2, br10]
simulate:
  - caption: vxlan50000 is created with local 10.255.0.11 and put in a new bridge br50000. br50000 gets no address and no server port.
  - caption: br50000 is enslaved to VRF tenant-a, beside br10. Its own MAC will be leaf1's Router MAC, unique to this leaf.
  - caption: In FRR, vrf tenant-a / vni 50000 tells zebra the VNI is routed. zebra lists it as L3, names its VRF, SVI and Router MAC, and links L2 VNI 10010 to it because br10 is in the same VRF.
    tables: {"leaf1: show evpn vni": {set: [["50000", L3, "tenant-a · br50000"]]}}
```

### Reading the output in this lab

`show evpn vni` on `leaf1`, after the task:

| Column | `10010` | `50000` |
|---|---|---|
| `Type` | `L2`: bridged, MAC lookup after decapsulation | `L3`: routed, IP lookup in the VRF after decapsulation |
| `VxLAN IF` | `vxlan10010` | `vxlan50000` |
| `# MACs`, `# ARPs`, `# Remote VTEPs` | Counts for the stretched segment | Not used (`n/a` for VXLAN Tunnel Endpoints (VTEPs)) |
| `Tenant VRF` | `tenant-a`: its bridge `br10` is in the VRF | `tenant-a`: set by `vrf tenant-a / vni 50000` |

`show evpn vni 50000` adds `State: Up` (the VXLAN device, its bridge and the VRF are all present and up), `SVI-If: br50000`, and `Router MAC`.
<!-- /only -->

<details class="deeper"><summary>Going deeper: what must match across leaves, and how a routed route is resolved</summary>

<!-- only: srl -->
**Give a tenant one L3 VNI, everywhere.** It is a good rule for every leaf serving `tenant-a`, but SR Linux doesn't enforce it. A leaf sends with the VNI that the *other* leaf advertised, and accepts routes whose VNI differs from its own ([Nokia SR Linux 25.10, VXLAN v4](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html)). Say `leaf2` used `50001` and `leaf1` used `50000`. By that rule each would send with the other's number, and the traffic would still arrive. This is Nokia's documented behavior; the lab does not test it.
<!-- /only -->
<!-- only: frr -->
**The L3 VNI is a fabric-wide contract.** Every leaf serving `tenant-a` must use the same L3 VNI. Say `leaf2` used `50001` while `leaf1` used `50000`. The route from `leaf2` would still arrive in BGP. But zebra compares the VNI in the route with the VRF's own. If they differ, and each VNI has its own VXLAN device as here, it marks the next hop unusable (read in the [FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_nhg.c), not tested). So look at the VRF's routing table as well as at BGP: a route can be present in one and unused in the other.
<!-- /only -->

<!-- only: srl -->
RFC 9135 calls this *downstream mode*. It also allows *global mode*, where every leaf must have the same VNI. There, a route with a different VNI must not be used, and the leaf should log an error ([RFC 9135 §5.4](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.4)). So one number is the safe choice in a mixed fabric, and it is easier to follow in a capture. What must match in any case is the IP-VRF's Route Target. If `leaf2` exports one that nobody imports, its routes go nowhere.
<!-- /only -->
<!-- only: frr -->
The IP-VRF's Route Target must match too, or the routes are never imported.
<!-- /only -->

<!-- only: srl -->
**Which routes carry the RMAC.** Each leaf attaches its Router's MAC community to the Type 5 prefixes it advertises for the IP-VRF. The MAC+IP Type 2 route of a host can carry it too, together with a second label, Label2 = `50000` and the IP-VRF's Route Target (RFC 9135 §5.1). A remote leaf reads the RMAC from whichever route it uses.
<!-- /only -->
<!-- only: frr -->
RFC 9135 allows two kinds of leaf here. In *global mode* all VNIs must match, and a route with a different one must not be used. In *downstream mode* a leaf simply sends with the VNI it was told ([RFC 9135 §5.4](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.4)).
<!-- /only -->

<!-- only: srl -->
On SR Linux the Type 2 half is something you turn on. A leaf doesn't advertise the ARP entries it has learned unless told to, and adding the second label is a separate setting ([Nokia SR Linux 25.10, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)). This lab configures neither, so in the next lab the RMAC arrives with the Type 5 routes only.
<!-- /only -->
<!-- only: frr -->
**Which routes carry the RMAC.** Each leaf attaches its Router's MAC community to every route it advertises for the IP-VRF: Type 5 prefixes, and the MAC+IP Type 2 routes of its hosts (which then also carry a second label, Label2 = `50000` and the IP-VRF's Route Target, RFC 9135 §5.1). A remote leaf reads the RMAC from whichever route it uses.
<!-- /only -->

<!-- only: srl -->
Inside the leaf, a route learned this way resolves in three steps: the prefix points at the remote VXLAN Tunnel Endpoint (VTEP) `10.255.0.12` through the routed VXLAN interface; the VTEP maps to `leaf2`'s RMAC, used as the inner destination MAC; and the outer header goes to `10.255.0.12` through the underlay. Route, next-hop MAC, tunnel: the same three lookups any router does, built from BGP instead of ARP.
<!-- /only -->
<!-- only: frr -->
On FRR you can see the three pieces `zebra` installs in the kernel for a remote host learned this way:

1. **A route** in table `tenant-a`: `192.168.20.20 via 10.255.0.12 dev br50000 onlink`. The next hop is the remote VTEP, reached "on link" through the L3 VNI's bridge.
2. **A neighbor entry** on `br50000`, mapping `10.255.0.12` to `leaf2`'s RMAC. Now the kernel knows what inner destination MAC to write.
3. **A forwarding entry** on `vxlan50000`, mapping that RMAC to `dst 10.255.0.12`. Now the bridge knows which tunnel to use.

Route, neighbor, tunnel: the same three lookups any router does, built from BGP instead of ARP.
<!-- /only -->

**Both modes in one fabric.** Leaves can mix the two, and the egress leaf chooses, host by host. A Type 2 route with a second VNI and the tenant's Route Target asks for symmetric forwarding. A route with neither asks for asymmetric ([RFC 9135 §4.2](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.2)). An ingress leaf that supports both can then work with either kind of neighbor.

**Why the egress lookup is cheap.** The egress leaf holds `h2` in its own ARP table because `h2` is local. It needs nothing from the ingress side except the packet. That is why symmetric IRB scales: each leaf resolves only its own hosts' MACs.

</details>

## Asymmetric vs symmetric IRB and the Router's MAC

With symmetric IRB, one routed L3 VNI (`50000`) carries all inter-subnet traffic for `tenant-a` between leaves:

```mermaid
flowchart LR
  H1["h1<br/>.10.10"] --> L1["leaf1<br/>route in tenant-a"]
  L1 -->|"VXLAN L3 VNI 50000<br/>inner dst = leaf2 RMAC"| L2["leaf2<br/>route in tenant-a"]
  L2 --> H2["h2<br/>.20.20"]
```

<!-- only: srl -->
**Predict.** After Task 1, both leaves have a routed interface for VNI `50000`. How many remote VTEPs (`vxlan-destinations`) will `leaf1` list? What will `h1`'s ping to `h2` get back?
<!-- /only -->
<!-- only: frr -->
**Predict.** After Task 1, both leaves have L3 VNI `50000`. Will `leaf1` know `leaf2`'s Router MAC yet? What will `h1`'s ping to `h2` get back?
<!-- /only -->

<!-- only: srl -->
**Task 1.** On both `leaf1` and `leaf2`, create the routed VXLAN interface `vxlan1.500` (`type routed`, ingress VNI `50000`) and attach it to `ip-vrf tenant-a`.
<!-- /only -->
<!-- only: frr -->
**Task 1.** On both `leaf1` and `leaf2`, build L3 VNI `50000`: a VXLAN device `vxlan50000` (local VTEP address = the leaf's loopback) in a new bridge `br50000`, with `br50000` enslaved to VRF `tenant-a`. Then map VNI `50000` to VRF `tenant-a` in FRR.
<!-- /only -->

<!-- only: srl -->
```on:leaf1
enter candidate
set / tunnel-interface vxlan1 vxlan-interface 500 type routed
set / tunnel-interface vxlan1 vxlan-interface 500 ingress vni 50000
set / network-instance tenant-a vxlan-interface vxlan1.500
commit now
```
<!-- /only -->
<!-- only: frr -->
The devices, in `leaf1`'s Linux shell:

```bash on:leaf1
ip link add br50000 type bridge
ip link set br50000 address 02:00:0a:ff:00:0b
ip link set br50000 addrgenmode none
ip link add vxlan50000 type vxlan id 50000 local 10.255.0.11 dstport 4789 nolearning
ip link set vxlan50000 master br50000 addrgenmode none
bridge link set dev vxlan50000 learning off
ip link set br50000 master tenant-a
ip link set vxlan50000 up
ip link set br50000 up
```

The second line gives `br50000` a fixed MAC, and that MAC becomes `leaf1`'s RMAC. Why fix it? A Linux bridge starts with a random MAC, and takes a new one when its first port (here `vxlan50000`) joins.

If FRR has already advertised the old MAC by then, the other leaf sends routed traffic to a MAC that no longer exists. Symmetric IRB then fails without any error. SR Linux uses its system MAC the same way ([Nokia SR Linux 25.10, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)).

`02:00:0a:ff:00:0b` is the loopback `10.255.0.11` in hex, behind `02:00`, which marks a locally administered address.

The mapping, in `leaf1`'s FRR:

```on:leaf1
configure terminal
vrf tenant-a
 vni 50000
exit-vrf
end
```
<!-- /only -->

```vendors
eos:
  cmd: |
    interface Vxlan1
     vxlan vrf tenant-a vni 50000
  doc: https://www.arista.com/en/um-eos/eos-virtual-extensible-lans-vxlans
ios-xe:
  cmd: |
    interface nve1
     member vni 50000 vrf tenant-a
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/26-x/configuration_guide/vxlan/26x-bgp-evpn-vxlan-9300-cg/configuring_evpn_vxlan_integrated_routing_and_bridging.html
```

<!-- only: srl -->
```on:leaf2
enter candidate
set / tunnel-interface vxlan1 vxlan-interface 500 type routed
set / tunnel-interface vxlan1 vxlan-interface 500 ingress vni 50000
set / network-instance tenant-a vxlan-interface vxlan1.500
commit now
```
<!-- /only -->
<!-- only: frr -->
Do the same on `leaf2`; only the VTEP address differs:
<!-- /only -->

<!-- only: srl -->
Confirm both `bridged` (L2 VNI) and `routed` (L3 VNI `50000`) tunnel interfaces appear side by side on `leaf1`:
<!-- /only -->
<!-- only: frr -->
```bash on:leaf2
ip link add br50000 type bridge
ip link set br50000 address 02:00:0a:ff:00:0c
ip link set br50000 addrgenmode none
ip link add vxlan50000 type vxlan id 50000 local 10.255.0.12 dstport 4789 nolearning
ip link set vxlan50000 master br50000 addrgenmode none
bridge link set dev vxlan50000 learning off
ip link set br50000 master tenant-a
ip link set vxlan50000 up
ip link set br50000 up
```
<!-- /only -->

<!-- only: srl -->
```on:leaf1
show tunnel-interface vxlan1 vxlan-interface brief
```
<!-- /only -->
<!-- only: frr -->
```on:leaf2
configure terminal
vrf tenant-a
 vni 50000
exit-vrf
end
```
<!-- /only -->

<!-- only: srl -->
```text
+------------------+-----------------+---------+-------------+------------------+
| Tunnel Interface | VxLAN Interface |  Type   | Ingress VNI | Egress source-ip |
+==================+=================+=========+=============+==================+
| vxlan1           | vxlan1.10       | bridged | 10010       | 10.255.0.11/32   |
| vxlan1           | vxlan1.500      | routed  | 50000       | 10.255.0.11/32   |
+------------------+-----------------+---------+-------------+------------------+
  1 tunnel-interfaces, 2 vxlan interfaces
  0 vxlan-destinations, 0 unicast, 0 es, 0 multicast, 0 ip
```
<!-- /only -->
<!-- only: frr -->
Compare the two kinds of VNI on `leaf1`:
<!-- /only -->

<!-- only: srl -->
Both interfaces share one tunnel, `vxlan1`, and one outer source address, `leaf1`'s system loopback `10.255.0.11`. A leaf is one VXLAN Tunnel Endpoint (VTEP), however many VNIs it serves. The VNI, not the tunnel, decides what happens after decapsulation.
<!-- /only -->
<!-- only: frr -->
```on:leaf1
show evpn vni
show evpn vni 50000
```
<!-- /only -->

<!-- only: srl -->
Note `0 vxlan-destinations`: `leaf1` knows no remote VTEP for either VNI yet. `leaf2` has no `vlan10`, so nothing shares L2 VNI `10010`. And nothing advertises into L3 VNI `50000` until the next lab.
<!-- /only -->
<!-- only: frr -->
```text
VNI        Type VxLAN IF              # MACs   # ARPs   # Remote VTEPs  Tenant VRF
10010      L2   vxlan10010            1        2        0               tenant-a
50000      L3   vxlan50000            0        0        n/a             tenant-a

VNI: 50000
  Type: L3
  Tenant VRF: tenant-a
  Vlan: 1
  Bridge: br50000
  Local Vtep Ip: 10.255.0.11
  Vxlan-Intf: vxlan50000
  SVI-If: br50000
  State: Up
  VNI Filter: none
  System MAC: 02:00:0a:ff:00:0b
  Router MAC: 02:00:0a:ff:00:0b
  L2 VNIs: 10010
```
<!-- /only -->

<!-- only: srl -->
The routed interface also knows which inner source MAC it will put on routed packets. Ask the state tree:
<!-- /only -->
<!-- only: frr -->
And see the VRF's members in the kernel:
<!-- /only -->

<!-- only: srl -->
```on:leaf1
info from state /tunnel-interface vxlan1 vxlan-interface 500
info from state /platform chassis hw-mac-address
```
<!-- /only -->
<!-- only: frr -->
```bash on:leaf1
ip -br link show master tenant-a
```
<!-- /only -->

<!-- only: srl -->
```text
    type routed
    oper-state up
    ingress {
        vni 50000
    }
    egress {
        source-ip use-system-ipv4-address
        inner-ethernet-header {
            used-source-mac 1A:81:02:FF:00:00
        }
    }
    hw-mac-address 1A:81:02:FF:00:00
```
<!-- /only -->
<!-- only: frr -->
```text
br10             UP             00:00:5e:00:01:01 <BROADCAST,MULTICAST,UP,LOWER_UP>
br50000          UP             02:00:0a:ff:00:0b <BROADCAST,MULTICAST,UP,LOWER_UP>
```
<!-- /only -->

<!-- only: srl -->
`used-source-mac` is `leaf1`'s Router's MAC, and it is the chassis MAC (`hw-mac-address`). On `leaf2`, the chassis MAC in the same run was `1A:22:03:FF:00:00`. These values come from one deploy; yours may differ.
<!-- /only -->
<!-- only: frr -->
Run `show evpn vni 50000` on `leaf2` too: its `Router MAC` is different, `02:00:0a:ff:00:0c`, the MAC you gave its `br50000`.
<!-- /only -->

<!-- only: srl -->
The EVPN sessions say the same from the BGP side. On `leaf1`:
<!-- /only -->
<!-- only: frr -->
Each leaf knows its own RMAC now, but not the other's, and nothing routes across yet:
<!-- /only -->

<!-- only: srl -->
```on:leaf1
show network-instance default protocols bgp neighbor
```
<!-- /only -->
<!-- only: frr -->
```on:leaf1
show evpn rmac vni all
show bgp l2vpn evpn route type prefix
```
<!-- /only -->

<!-- only: srl -->
```text
| default              | 10.255.0.1                     | evpn-overlay         | S      | 65500      | established      | 0d:0h:0m:56s     | evpn           | [0/0/3]                        |
| default              | 10.255.0.2                     | evpn-overlay         | S      | 65500      | established      | 0d:0h:0m:56s     | evpn           | [0/0/3]                        |
```
<!-- /only -->
<!-- only: frr -->
```text
No EVPN prefixes (of requested type) exist
```
<!-- /only -->

<!-- only: srl -->
(The two EVPN rows only. Uptimes and counts are from one run.)
<!-- /only -->
<!-- only: frr -->
`show evpn rmac vni all` prints nothing. `leaf1` has learned no other leaf's Router MAC, because no route from another leaf has arrived for this VRF. And there are no Type 5 (prefix) routes. `h1`'s ping to `h2` still gets `Destination Host Unreachable` from `192.168.10.1`: the catch-all from the last lab.
<!-- /only -->

<!-- only: srl -->
**What `leaf1` sends.** `[Rx/Active/Tx]` reads `[0/0/3]` here. `leaf1` sends its routes for `vlan10` (Route Target `65500:10010`) and keeps nothing from the route reflectors. The Tx count depends on what `leaf1` has learned. In another run it was `[0/0/4]`, and `show network-instance default protocols bgp neighbor 10.255.0.1 advertised-routes evpn` listed four routes:

- a Type 2 for the anycast gateway (`00:00:5E:00:01:01`, `192.168.10.1`)
- a Type 2 for the IRB's own MAC
- a Type 2 for `h1`'s MAC
- the Type 3

`h1`'s route is there only while `leaf1` has `h1`'s MAC learned. That entry ages out 300 s after `h1` last sent a frame.

**Why `leaf1` keeps nothing.** The reflectors do send. `spine1` shows the same count in both directions (`[3/0/3]` or `[4/0/4]`), so `leaf2`'s routes, with Route Target `65500:10020`, reach `leaf1`. But no network instance on `leaf1` imports `65500:10020`. SR Linux drops such routes on arrival, unless `keep-all-routes` is set under `afi-safi evpn`. It is `false` here (`info detail network-instance default protocols bgp afi-safi evpn`). So `received-routes 0` is not a broken session.

In the next lab, `tenant-a` joins EVPN with Route Target `65500:50000` on both leaves. The count then becomes `[1/1/5]`: `leaf2`'s Type 5 route is imported.

```show
title: "The L3 VNI is built, but nothing travels on it yet"
text: Simulated, Task 1 on both leaves, then h1 pings h2 (tried in the lab after the task).
start:
  ports:
    leaf1:e1-3: {text: vlan10 · tenant-a, tone: info}
    leaf2:e1-3: {text: vlan20 · tenant-a, tone: info}
tables:
  "leaf1: tenant-a routes":
    columns: [prefix, type, via]
    rows:
      - [192.168.10.0/24, local, irb0.10]
      - [192.168.10.1/32, host, "-"]
simulate:
  - caption: leaf1 commits vxlan1.500, type routed, ingress VNI 50000, and binds it to tenant-a. A VNI 50000 packet arriving at leaf1 would now go straight to an IP lookup in tenant-a.
    ports: {leaf1:e1-1: {text: "VNI 50000 → route", tone: ok}}
  - caption: leaf2 does the same, with the same VNI. Using one number is a convention; each leaf advertises its own in its routes.
    ports: {leaf2:e1-1: {text: "VNI 50000 → route", tone: ok}}
  - caption: h1 pings h2. tenant-a on leaf1 still has no route for 192.168.20.0/24, because no leaf advertises tenant prefixes yet (EVPN Type 5, next lab), so leaf1 answers net unreachable, as before.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .20.20", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.10.10, Destination IP: 192.168.20.20}, tag: [Destination IP]}
      - {from: leaf1, to: h1, label: "net unreachable", color: "#c92a2a", at: 0.8, pdu: {proto: ICMP Dest Unreachable, Source IP: 192.168.10.1, Type/Code: 3/0 net unreachable}, tag: [Type/Code]}
```

The same moment read from `leaf1` and `h1` in a run of this lab, about 25 s after Task 1:

```show
title: L3 VNI built, no destinations yet, read on leaf1
text: show tunnel-interface on leaf1 and a ping from h1, after Task 1 on both leaves.
simplifies: The detail output is cut to type, VNI, source MAC and the destination counters.
scene: [{type: terminal, id: leaf1, host: "A:leaf1", prompt: "#", from: "dc-evpn-irb-symmetric-irb-l3vni after Task 1, leaf1"}, {type: terminal, id: h1, host: "root@h1", prompt: "#", from: "dc-evpn-irb-symmetric-irb-l3vni after Task 1, h1"}]
simulate:
  - caption: "Both tunnel interfaces now sit side by side: vxlan1.10 bridged with VNI 10010, vxlan1.500 routed with VNI 50000. Same source, leaf1's VTEP 10.255.0.11. But the summary counts 0 vxlan-destinations."
    run:
      leaf1:
        cmd: show tunnel-interface vxlan1 vxlan-interface brief
        out: |
          | Tunnel Interface | VxLAN Interface |  Type   | Ingress VNI | Egress source-ip |
          | vxlan1           | vxlan1.10       | bridged | 10010       | 10.255.0.11/32   |
          | vxlan1           | vxlan1.500      | routed  | 50000       | 10.255.0.11/32   |
          Summary
            1 tunnel-interfaces, 2 vxlan interfaces
            0 vxlan-destinations, 0 unicast, 0 es, 0 multicast, 0 ip
        hl: {"routed  | 50000": ok, "0 vxlan-destinations": warn}
  - caption: "The routed interface has what the bridged one lacks: an inner source MAC, leaf1's Router's MAC (RMAC), for the inner Ethernet header of routed packets. Its ip-destinations are 0: no remote VTEP has advertised a tenant-a prefix yet."
    run:
      leaf1:
        cmd: show tunnel-interface vxlan1 vxlan-interface 500 detail
        out: |
          Vxlan interface vxlan1.500
            Type         :  routed
            Ingress
              vni        : 50000
            Egress
              source-ip  : 10.255.0.11/32
              inner-ethernet-header:
                source-mac : 1A:B5:02:FF:00:00
              Number of ip-destinations         : 0
        hl: {"source-mac : 1A:B5:02:FF:00:00": info, "Number of ip-destinations         : 0": warn}
  - caption: "So h1's ping to h2 still dies at its gateway: leaf1's tenant-a has no route for 192.168.20.0/24, and it answers Destination Net Unreachable."
    run:
      h1:
        cmd: ping -c1 -W1 192.168.20.20
        out: |
          PING 192.168.20.20 (192.168.20.20) 56(84) bytes of data.
          From 192.168.10.1 icmp_seq=1 Destination Net Unreachable
          --- 192.168.20.20 ping statistics ---
          1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
        hl: {"Destination Net Unreachable": bad}
```

```bash on:h1
ping -c1 -W1 192.168.20.20
```

```text
From 192.168.10.1 icmp_seq=1 Destination Net Unreachable
```

**What if: a bridged interface in an IP-VRF.** Try to bind a `bridged` VXLAN interface to `tenant-a`. SR Linux refuses the commit, and `discard now` throws the attempt away. Before you run it, guess which rule the commit will hit first:

```on:leaf1
enter candidate
set / tunnel-interface vxlan1 vxlan-interface 501 type bridged
set / tunnel-interface vxlan1 vxlan-interface 501 ingress vni 50001
set / network-instance tenant-a vxlan-interface vxlan1.501
commit now
discard now
```

```text
At line 5: Error in /network-instance[name=tenant-a]:
    Too many elements of vxlan-interface, 2 present but requires at most 1
Error: Commit failed
```

That is the first rule the commit hit: an `ip-vrf` takes at most one VXLAN interface, and `tenant-a` already holds `vxlan1.500` from Task 1. To reach the type rule, we also removed `vxlan1.500` from `tenant-a` in the same candidate. (`delete / network-instance tenant-a vxlan-interface vxlan1.500` went before the three `set` lines.) Then the commit failed on the type:

```text
At line 6: Error in /tunnel-interface[name=vxlan1]/vxlan-interface[index=501]:
    Type mismatch with .network-instance{.name=="tenant-a"}
Error: Commit failed
```

Both checks run at commit time, before anything reaches the forwarding plane. A `bridged` interface needs a MAC table to deliver into, and an `ip-vrf` has none.
<!-- /only -->
<!-- only: frr -->
```show
title: "The L3 VNI is built, but nothing travels on it yet"
text: Simulated, Task 1 on both leaves, then h1 pings h2 (tried in the lab after the task).
start:
  ports:
    leaf1:eth3: {text: br10 · tenant-a, tone: info}
    leaf2:eth3: {text: br20 · tenant-a, tone: info}
tables:
  "leaf1: remote RMACs (show evpn rmac)":
    columns: [VTEP, RMAC]
    rows: []
simulate:
  - caption: "leaf1 builds vxlan50000 in br50000, puts br50000 in tenant-a, and maps VNI 50000 to the VRF. Its own Router MAC is br50000's MAC, 02:00:0a:ff:00:0b."
    ports: {leaf1:eth1: {text: "VNI 50000 → route", tone: ok}}
  - caption: "leaf2 does the same with the same VNI; its Router MAC is 02:00:0a:ff:00:0c. The VNI number is a fabric-wide agreement, never negotiated."
    ports: {leaf2:eth1: {text: "VNI 50000 → route", tone: ok}}
  - caption: "h1 pings h2. tenant-a on leaf1 has no route for 192.168.20.0/24 and no remote RMAC, because no BGP instance advertises the VRF yet (next lab). The catch-all answers."
    send:
      - {from: h1, to: leaf1, label: "echo · dst .20.20", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.10.10, Destination IP: 192.168.20.20}, tag: [Destination IP]}
      - {from: leaf1, to: h1, label: "host unreachable", color: "#c92a2a", at: 0.8, pdu: {proto: ICMP Dest Unreachable, Source IP: 192.168.10.1, Type/Code: 3/1 host unreachable}, tag: [Type/Code]}
```
<!-- /only -->

### What happened

<!-- only: srl -->
Each leaf now has a routed VXLAN interface (`vxlan1.500`, L3 VNI `50000`) wired directly into `ip-vrf tenant-a`. Unlike `vxlan1.10`, a `routed` VXLAN interface has no bridge table or MAC-VRF. Every packet arriving with VNI `50000` goes straight to IP routing inside `tenant-a`. Nothing travels on it yet: no leaf advertises tenant prefixes until the next lab.
<!-- /only -->
<!-- only: frr -->
Each leaf now has a routed VXLAN endpoint for VRF `tenant-a`. `br50000` has no address and no server port. Its only jobs are to give routed packets an exit and to supply the Router MAC. That is simply `br50000`'s own MAC, different on every leaf. FRR linked L2 VNI `10010` to L3 VNI `50000`, because both bridges sit in the same VRF. Nothing crosses the fabric yet. No BGP instance exists for `tenant-a`, so no routes carry the RMAC to the other leaf. That is the next lab.
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: how SR Linux derives the Router's MAC</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: pinning the Router's MAC</summary>
<!-- /only -->

<!-- only: srl -->
SR Linux derives the Router's MAC automatically from the chassis (system) MAC. There is nothing to choose: in the 25.10 data model, the system MAC is the only value the inner source MAC can take ([Nokia SR Linux data model, tunnel interfaces](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/tunnel/srl_nokia-tunnel-interfaces.yang)). It attaches it to EVPN routes in the Router's MAC Extended Community (RFC 9135 §8.1). You will see both leaves' RMACs in the inner Ethernet header in the next lab's VXLAN packet capture.
<!-- /only -->
<!-- only: frr -->
FRR takes the RMAC from the L3 VNI's SVI. Without a fixed MAC, the RMAC would change whenever `br50000` is rebuilt with a new random one. Pinning it as you did in Task 1 (`ip link set br50000 address ...`) avoids that. The value can come from anything unique to the switch, such as its base MAC or, as here, its loopback address. SR Linux derives the RMAC from its system MAC. Whatever the source, it must be unique per VTEP. That is why it can't be the shared anycast MAC.
<!-- /only -->

</details>

<!-- only: srl -->
```quiz
question: "Why must vxlan1.500 be `type routed` to join ip-vrf tenant-a?"
choices:
  - text: "A routed VXLAN interface hands decapsulated packets to an IP lookup; a bridged one feeds a MAC table, which an ip-vrf doesn't have"
    correct: true
    why: "The tunnel's type must match what it connects to: bridged for a mac-vrf, routed for an ip-vrf."
  - text: "Because L3 VNIs must be above 50000"
    why: "The 50000+ range is only a numbering habit to avoid collisions; the type is what SR Linux checks."
  - text: "Because routed interfaces don't need a VNI"
    why: "vxlan1.500 has ingress VNI 50000; every VXLAN packet carries a VNI."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Which MAC does FRR report as leaf1's Router MAC, and is it the same on leaf2?"
choices:
  - text: "br50000's own MAC; it differs on every leaf"
    correct: true
    why: "The L3 VNI's SVI supplies the RMAC, and each leaf's br50000 has its own MAC, so leaf2 can address leaf1 in particular."
  - text: "The anycast gateway MAC 00:00:5e:00:01:01, the same on both"
    why: "Every leaf owns the anycast MAC, so it can't name one leaf; the RMAC must be unique."
  - text: "eth1's MAC, the uplink to spine1"
    why: "Uplink MACs only matter for the outer Ethernet header on each hop."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "leaf1 routes h1's packet into L3 VNI 50000. What inner destination MAC does it use?"
choices:
  - text: "leaf2's Router's MAC"
    correct: true
    why: "leaf1 doesn't know h2's MAC (no vlan20 on leaf1), so it addresses the frame to the router at the far end, learned from the RMAC extended community."
  - text: "h2's MAC"
    why: "That is asymmetric IRB; in symmetric IRB leaf1 never learns h2's MAC."
  - text: "The anycast gateway MAC 00:00:5e:00:01:01"
    why: "Every leaf owns that MAC, so it can't single out leaf2."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "leaf2 receives a VXLAN packet with VNI 50000 whose inner destination MAC is br50000's. What does it do?"
choices:
  - text: "Routes it in VRF tenant-a, then delivers it to h2 on br20 with h2's MAC"
    correct: true
    why: "VNI 50000 maps to the routed L3 VNI, and its own RMAC as destination means 'route this'."
  - text: "Bridges it in br50000 and floods it"
    why: "br50000 has no server ports; it exists to hand routed packets to and from the VRF."
  - text: "Drops it, because leaf2 has no vlan10"
    why: "Symmetric IRB doesn't need vlan10 on leaf2; the packet is routed, not bridged."
```
<!-- /only -->

## Summary

- Asymmetric IRB routes at the ingress leaf only, so every leaf needs every VLAN of the tenant and the MAC and ARP entry of every host in them.
- Symmetric IRB routes at both leaves, across one L3 VNI per tenant. A leaf then needs only the VLANs of its own hosts.
- Symmetric IRB isn't free: the egress leaf routes too, and the saving disappears when every leaf has hosts in every subnet.
- VXLAN always carries an Ethernet frame, so a routed packet needs an inner destination MAC. The Router's MAC of the egress leaf fills that place.
<!-- only: srl -->
- On SR Linux the VNI alone tells the egress leaf to route, and it ignores the inner Ethernet header. Other leaves do look at the MAC.
- You built a routed VXLAN interface with VNI 50000 on both leaves and attached it to the tenant's IP-VRF. SR Linux refused a bridged one there.
- Nothing travels on the new tunnel yet. The interface listed no remote destinations and the ping still got net unreachable, because no leaf advertises tenant prefixes.
<!-- /only -->
<!-- only: frr -->
- On Linux that MAC decides. A leaf that advertises the wrong Router's MAC still receives the packets but never routes them.
- You built the L3 VNI from a VXLAN device alone in its own bridge, put the bridge in the tenant's VRF, and mapped VNI 50000 to the VRF in FRR.
- You fixed the bridge's MAC by hand, so the Router's MAC that FRR reports is different on each leaf and doesn't change.
- Nothing travels on the new tunnel yet. No remote Router's MAC was known and the ping still got host unreachable, because no BGP instance advertises the VRF.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Asymmetric IRB | Only the ingress leaf routes; the egress leaf just bridges the frame to the host | Asymmetric vs symmetric IRB |
| Symmetric IRB | Both leaves route the packet, across a shared L3 VNI | Asymmetric vs symmetric IRB |
<!-- only: srl -->
| L3 VNI | The VXLAN number of a tenant's IP-VRF, which carries its routed packets between leaves | Asymmetric vs symmetric IRB |
| Router's MAC (RMAC) | A MAC unique to each leaf, used as the inner address of routed packets; on SR Linux its system MAC | Why VXLAN L3 VNI needs the Router's MAC (RMAC) |
| Router's MAC Extended Community | The BGP community in which a leaf advertises its RMAC | Why VXLAN L3 VNI needs the Router's MAC (RMAC) |
| Routed VXLAN interface | A tunnel interface that hands decapsulated packets to an IP lookup | Reading the show output in this lab |
| Bridged VXLAN interface | A tunnel interface that hands decapsulated frames to a MAC lookup | Reading the show output in this lab |
| Downstream mode | Each leaf sends with the VNI that the other leaf advertised | Reading the show output in this lab |
| Global mode | Every leaf must use the same VNI, and a route with another one isn't used | Reading the show output in this lab |
<!-- /only -->
<!-- only: frr -->
| L3 VNI | The VXLAN number of a tenant's VRF, which carries its routed packets between leaves | Asymmetric vs symmetric IRB |
| Router's MAC (RMAC) | A MAC unique to each leaf, used as the inner address of routed packets; in FRR the MAC of the L3 VNI's bridge | Why the L3 VNI needs the Router's MAC (RMAC) |
| Router's MAC Extended Community | The BGP community in which a leaf advertises its RMAC | Why the L3 VNI needs the Router's MAC (RMAC) |
| Switched Virtual Interface (SVI) | The bridge of the L3 VNI, which gives routed packets an exit and supplies the RMAC | How Linux and FRR build an L3 VNI |
| Downstream mode | Each leaf sends with the VNI that the other leaf advertised | Reading the output in this lab |
| Global mode | Every leaf must use the same VNI, and a route with another one isn't used | Reading the output in this lab |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check dc-evpn-irb-symmetric-irb-l3vni
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check dc-evpn-irb-symmetric-irb-l3vni-frr
```
<!-- /only -->

## Security lens

<!-- only: srl -->
- If two tenants are accidentally assigned the same L3 VNI (`50000`), packets encapsulated for one tenant can be decapsulated and routed inside another tenant's IP-VRF (cross-tenant leakage). Whether SR Linux accepts the second assignment is not tested here.
- Notice it: `show tunnel-interface vxlan1 vxlan-interface brief` gives the `ingress vni` of each VXLAN interface on one leaf, but not the tenant that uses it. So look up which network instance holds each routed interface, and compare the leaves. The same number under two tenant names is the fault.
<!-- /only -->
<!-- only: frr -->
- If two tenants are accidentally given the same L3 VNI (`50000`), packets encapsulated for one tenant are decapsulated and routed inside the other tenant's VRF (cross-tenant leakage).
- Notice it: one leaf alone won't show it, because FRR refuses to map a VNI to a second VRF (read in the [FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_nb_config.c), not tested). The mistake sits between leaves. Run `show vrf vni` on each one, or read the last column of `show evpn vni`, and look for the same number under two VRF names.
<!-- /only -->
- Stop it: allocate L3 VNIs from a dedicated range (such as `50000+`) managed by automation, and never reuse an L2 VNI number as an L3 VNI.
- Remember what a VNI is: a label, not a lock. This design doesn't encrypt tenant traffic or prove who sent it. If you need that, it has to come from something else ([RFC 9135 §10](https://www.rfc-editor.org/rfc/rfc9135.html#section-10)).

## Further consideration

1. With 500 tenants and 2,000 VLANs across 100 leaves, how much MAC-VRF and ARP table state does symmetric IRB save compared to asymmetric IRB, and what extra work does it add at the egress leaf?
2. Why can't `leaf1` just put `h2`'s MAC address in the inner Ethernet header when encapsulating into L3 VNI `50000`?
3. A leaf's Router's MAC changes after a hardware swap. What must happen in BGP before the other leaves can route to it again?

## Reference

- [draft-sajassi-l2vpn-evpn-inter-subnet-forwarding-03](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-evpn-inter-subnet-forwarding-03.txt), February 2014, §4 and §5: the asymmetric and symmetric models named (Introduction)
- [draft-sajassi-l2vpn-evpn-inter-subnet-forwarding-00](https://www.ietf.org/archive/id/draft-sajassi-l2vpn-evpn-inter-subnet-forwarding-00.txt), February 2013, §4.1: the first proposal, routing at the ingress device only (Introduction)
<!-- only: srl -->
- Live output from this lab (SR Linux 25.10): EVPN `[Rx/Active/Tx]` on `leaf1` and `spine1`, the Route Targets of each leaf's routes, `keep-all-routes false` (Gitea #214)
<!-- /only -->
- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4): symmetric and asymmetric IRB
- [RFC 9135 §5](https://www.rfc-editor.org/rfc/rfc9135.html#section-5) and [§5.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.1): symmetric IRB procedures; the advertising leaf's Type 2 routes with Label2 and the IP-VRF's Route Target
- [RFC 9135 §8.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-8.1): the EVPN Router's MAC Extended Community
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): VXLAN inner Ethernet frame encapsulation
- RFC 9135 [§4.2](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.2): when each mode suits, and how the two share a fabric; [§5.4](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.4): the inner MAC addresses, and whether VNIs may differ between leaves; [§10](https://www.rfc-editor.org/rfc/rfc9135.html#section-10): security properties the design doesn't provide
- [RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1): one Router's MAC can serve every tenant on a leaf
<!-- only: srl -->
- [RFC 9135 §9.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-9.1): an egress leaf that recognizes its own MAC
- [Nokia SR Linux 25.10 VPN Services Guide, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html): symmetric IRB, the ignored inner header, and which Type 2 settings are off by default
- [Nokia SR Linux 25.10 VPN Services Guide, VXLAN v4](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html): Routed `vxlan-interface` configuration, and VNIs that differ between leaves
- [Nokia SR Linux 25.10.1 data model, bridge-table mac-learning](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bridge-table-mac-learning.yang): the default MAC aging time of 300 seconds
- [Nokia SR Linux 25.10.1 data model, tunnel interfaces](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/tunnel/srl_nokia-tunnel-interfaces.yang): the system MAC as the only inner source MAC
<!-- /only -->
<!-- only: frr -->
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/stable-10.4/evpn.html): L3 VNIs, `vrf ... vni`, and the Router MAC, and how to build the bridge for an L3 VNI
- [FRR 10.4 source, zebra/zebra_nhg.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_nhg.c): what happens to a route whose VNI differs from the VRF's
- [FRR 10.4 source, zebra/zebra_nb_config.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_nb_config.c): one VNI can't be mapped to two VRFs
- [Linux kernel documentation, VXLAN](https://docs.kernel.org/networking/vxlan.html): a VXLAN device created without a bridge
- [Linux 6.12 source, net/bridge/br_input.c](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_input.c): a bridge passes a frame up only if the destination is its own
- [Nokia SR Linux 25.10 VPN Services Guide, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html): SR Linux builds the inner source MAC from its system MAC
<!-- /only -->
