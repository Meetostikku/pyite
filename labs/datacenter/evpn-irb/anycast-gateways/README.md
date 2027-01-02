# Distributed anycast gateways

## Introduction

**What an anycast gateway is.** Ethernet Virtual Private Network (EVPN) over Virtual Extensible LAN
(VXLAN) stretches one subnet across racks. A tenant with several subnets also needs a router between
them, the default gateway its servers send to. A **distributed anycast gateway** puts that same
gateway address on every leaf that hosts the subnet, so each server's first hop is its own leaf
([Request for Comments (RFC) 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)).

**The problem.** In older data centers, every Virtual LAN (VLAN) stretched up to one central pair of gateway routers. The pair shared the gateway address with Virtual Router Redundancy Protocol (VRRP). Picture two servers in the same rack: `192.168.10.10` in VLAN 10 and `192.168.20.20` in VLAN 20. Every packet between them climbed to the core router, was routed from VLAN 10 to VLAN 20, and came straight back down to the same rack. This is called "tromboning". It wastes uplink bandwidth and adds delay. For today's large multi-tenant data centers, RFC 9135 calls this scheme "very inefficient and sometimes impractical" ([RFC 9135 §1](https://www.rfc-editor.org/rfc/rfc9135.html#section-1)).

**VRRP was built for a different problem.** A host usually knows one default gateway, and it is cut off if that router dies. VRRP removes that single point of failure: several routers share one address, and one of them is active at a time ([RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1)). That is a good answer to failure, but not to distance. One router still handles all the outbound traffic, even when another router is closer to the host ([RFC 7364 §3.7](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.7)).

**Where it came from.** VRRP was published in April 1998 ([RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1)). In October 2014, the problem statement for overlay networks named the distant gateway as a limit of it ([RFC 7364 §3.7](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.7)).
The reading `dc-reading-evpn-irb-border` tells how routing between EVPN subnets was then
standardized, in RFC 9135 (2021).

**Where this lab fits.** This is the first of four labs in the EVPN routing series of the data
center module, after the layer 2 series. You create the gateways on both leaves and watch each host
find its gateway on its own leaf. The next labs route between them: `dc-evpn-irb-tenant-ip-vrf`
gives the tenant its own routing table, `dc-evpn-irb-symmetric-irb-l3vni` adds the routed tunnel
between leaves, and `dc-evpn-irb-route-type-5-forwarding` advertises whole subnets.

## Before you start

<!-- only: srl -->
- `dc-evpn-vxlan-l2-route-type-2-forwarding`: Virtual Extensible LAN (VXLAN) encapsulation, Media Access Control Virtual Routing and Forwarding (MAC-VRF) instances, and Ethernet Virtual Private Network (EVPN) Route Types 2 and 3.
- `switching-inter-vlan-routing`: Integrated Routing and Bridging (IRB) interfaces.
- From the same labs: how a host finds its default gateway with the Address Resolution Protocol (ARP), how a bridge learns MAC addresses, how a router picks the longest matching prefix, and MAC mobility, the way EVPN tracks a host that moves between leaves.
<!-- /only -->
<!-- only: frr -->
- `dc-evpn-vxlan-l2-route-type-2-forwarding-frr`: Virtual Extensible LAN (VXLAN) encapsulation, Media Access Control Virtual Routing and Forwarding (MAC-VRF) instances, and Ethernet Virtual Private Network (EVPN) Route Types 2 and 3.
- `switching-inter-vlan-routing-frr`: Integrated Routing and Bridging (IRB) interfaces.
- From the same labs: how a host finds its default gateway with the Address Resolution Protocol (ARP), how a Linux bridge learns MAC addresses, how a router picks the longest matching prefix, and MAC mobility, the way EVPN tracks a host that moves between leaves.
<!-- /only -->

## Scenario

The Clos fabric is up. Its underlay runs External Border Gateway Protocol (eBGP), and its EVPN overlay runs Internal Border Gateway Protocol (iBGP). Tenant A now has two separate subnets on two different leaves:

<!-- only: srl -->
- `h1` (`192.168.10.10/24`) sits in `mac-vrf vlan10`, on `leaf1` only.
- `h2` (`192.168.20.20/24`) sits in `mac-vrf vlan20`, on `leaf2` only.
<!-- /only -->
<!-- only: frr -->
- `h1` (`192.168.10.10/24`) sits in MAC-VRF `vlan10`, on `leaf1` only.
- `h2` (`192.168.20.20/24`) sits in MAC-VRF `vlan20`, on `leaf2` only.
<!-- /only -->

Each host already points at a gateway that doesn't exist yet. `h1`'s routing table sends `192.168.0.0/16` via `192.168.10.1`, and `h2`'s sends it via `192.168.20.1`. No leaf owns those addresses. In this lab you create them as distributed anycast gateways on both leaves.

<!-- only: srl -->
| Node | Local MAC-VRF | Anycast gateway | Host |
|------|---------------|-----------------|------|
| `leaf1` | `vlan10` (Layer 2 (L2) VXLAN Network Identifier (VNI) `10010`) | `irb0.10` `192.168.10.1/24` | `h1` `192.168.10.10/24` |
| `leaf2` | `vlan20` (L2 VNI `10020`) | `irb0.20` `192.168.20.1/24` | `h2` `192.168.20.20/24` |
<!-- /only -->
<!-- only: frr -->
All four routers run FRRouting (FRR) 10.4 on Linux. On a Linux leaf, the forwarding objects are kernel devices:

- Each MAC-VRF is a Linux **bridge**.
- Each Layer 2 (L2) VXLAN Network Identifier (VNI) is a VXLAN device inside that bridge.

FRR reads them from the kernel and advertises them in BGP EVPN.

| Node | MAC-VRF (Linux bridge) | L2 VNI (VXLAN device) | Anycast gateway | Host |
|------|---------------|-----------------|-----------------|------|
| `leaf1` | `vlan10` = `br10` | `10010` = `vxlan10010` | `br10` `192.168.10.1/24` | `h1` `192.168.10.10/24` |
| `leaf2` | `vlan20` = `br20` | `10020` = `vxlan10020` | `br20` `192.168.20.1/24` | `h2` `192.168.20.20/24` |
<!-- /only -->

## Concepts for this lab

This lab teaches everything it uses. For the wider picture (anycast gateways, asymmetric and symmetric IRB, EVPN Route Type 5), read `dc-reading-evpn-irb-border`.

### Why distributed anycast gateways replace centralized VRRP

The Introduction describes the problem with a central gateway. Here is the fix.

<!-- only: srl -->
**The fix.** An EVPN fabric routes at the first switch instead, with a **distributed anycast gateway** (RFC 9135 §4.1). Every leaf that hosts `192.168.10.0/24` gets the same gateway Internet Protocol (IP) address, `192.168.10.1/24`. Every leaf also gives it the same virtual MAC address. Both live on an IRB interface, `irb0`. So every server routes at the leaf it is plugged into, and traffic between subnets takes the shortest path across the fabric.
<!-- /only -->
<!-- only: frr -->
**The fix.** An EVPN fabric routes at the first switch instead, with a **distributed anycast gateway** (RFC 9135 §4.1). Every leaf that hosts `192.168.10.0/24` gets the same gateway Internet Protocol (IP) address, `192.168.10.1/24`. Every leaf also gives it the same virtual MAC address. Both live on the leaf's IRB interface. So every server routes at the leaf it is plugged into, and traffic between subnets takes the shortest path across the fabric.
<!-- /only -->

**What it costs.** The gateway now has to be set up, identically, on every leaf that hosts the subnet. And an address that exists on every leaf can't tell you which leaf answered. When h1 pings its gateway, it only ever tests its own leaf. To test one particular leaf, an operator can give the IRB interface a second address that isn't shared. RFC 9135 describes such addresses for exactly this kind of ping and traceroute work ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)).

**A bonus: machines can move.** Say a virtual machine moves from `leaf1` to another leaf that hosts `vlan10`. Its operating system keeps sending to the gateway MAC it has cached, `00:00:5e:00:01:01`. The new leaf owns that same IP and MAC, so it routes the very first packet. Nothing waits for the host's Address Resolution Protocol (ARP) cache to expire. RFC 9135 lists this as an advantage of sharing the MAC as well as the address ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)).

It only covers traffic *leaving* the machine. Traffic toward it still depends on the fabric learning the new location, which is the job of Route Type 2.

<!-- only: srl -->
### The two faces of an IRB interface
<!-- /only -->
<!-- only: frr -->
### The IRB interface on Linux is the bridge itself
<!-- /only -->

**Why bridge and route in the same box?** Hosts in one subnet expect plain Ethernet between them, and some also run protocols that aren't IP at all. That traffic can only be bridged, while traffic between subnets has to be routed. RFC 9135 therefore asks each leaf to do both, packet by packet ([RFC 9135 §1](https://www.rfc-editor.org/rfc/rfc9135.html#section-1)). The destination MAC tells the leaf which one a frame needs.

<!-- only: srl -->
An `irb0` subinterface is a router port inside the leaf. It sits between a bridge and a routing table, and it has two faces:
<!-- /only -->
<!-- only: frr -->
An IRB interface is a router port inside the leaf. It sits between a bridge and a routing table, and it has two faces:
<!-- /only -->

<!-- only: srl -->
- Its **Layer 2 face** plugs into a MAC-VRF bridge domain (`vlan10`). Server frames and ARP requests arrive here. When a frame's destination MAC is the anycast gateway MAC, the leaf hands it up to Layer 3 instead of bridging it.
- Its **Layer 3 (L3) face** plugs into a tenant **IP Virtual Routing and Forwarding (IP-VRF)** routing table, which you build in the next lab. Here the leaf does a longest-prefix IP lookup and decrements the Time to Live (TTL).
<!-- /only -->
<!-- only: frr -->
- Its **Layer 2 face** sits in the MAC-VRF bridge domain. Server frames and ARP requests arrive here.
- Its **Layer 3 (L3) face** sits in a routing table. Here the leaf does a longest-prefix lookup and decrements the Time to Live (TTL).
<!-- /only -->

<!-- only: srl -->
`irb0.10` reports oper state `up` with only its Layer 2 face attached. But it answers no ARP for `192.168.10.1` until both faces are attached.
<!-- /only -->
<!-- only: frr -->
Many switch operating systems make the IRB a separate object: `irb0.10` on SR Linux, `interface Vlan10` on Arista. Linux needs no extra object, because a bridge device such as `br10` is already a network interface of its own:
<!-- /only -->

<!-- only: srl -->
**Where the gateway MAC comes from.** Turning on `anycast-gw` gives the IRB a virtual MAC that SR Linux derives for you: `00:00:5e:00:01:01` by default. It is built from `virtual-router-id 1` and the VRRP virtual MAC range in RFC 9568 §7.3. So every leaf that hosts `irb0.10` builds the identical MAC on its own.
<!-- /only -->
<!-- only: frr -->
- A frame whose destination MAC is the bridge's own MAC is handed up to the kernel's IP stack instead of being bridged.
- An IP address on `br10` makes it a router port.

So on a Linux leaf, `br10` *is* the MAC-VRF and its IRB at once. FRR calls it the **Switched Virtual Interface (SVI)** and shows it as `SVI interface: br10`.

That gives the recipe for an anycast gateway on Linux:

1. Give the bridge the shared virtual MAC. RFC 9568 §7.3 reserves `00:00:5e:00:01:XX` for virtual routers. `00:00:5e:00:01:01` (virtual router 1) is what RFC 9135 §4.1 arrives at by default, and every leaf must use the same one.
2. Give the bridge the shared gateway address, `192.168.10.1/24`.

**Why set the MAC by hand?** Left alone, a Linux bridge takes the lowest MAC among its ports. That differs from leaf to leaf, and can change when a port joins or leaves. Once you set a MAC yourself, the bridge keeps it (read in the [Linux source](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_stp_if.c), not tested).
<!-- /only -->

Deriving the MAC from the VRRP range has one condition: it must not collide with a MAC the customer already uses ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)). A tenant that runs VRRP itself, with virtual router ID 1, would use this very address. Choosing another ID, the same on every leaf, avoids the clash.

<!-- only: srl -->
**One shared MAC, or one per leaf.** RFC 9135 §4.1 recommends the design this lab uses: one shared anycast MAC on every leaf. It gives three reasons. One MAC is easy to set up, since the same one can serve every subnet of a tenant on every leaf. A host that moves needn't refresh its ARP entry. And the design needs no **Default Gateway extended community** (RFC 7432 §7.8). That community is for the other design, where each leaf keeps its own gateway MAC and the MACs are aliased to the shared gateway IP.
<!-- /only -->
<!-- only: frr -->
**Why the bridge's own MAC?** Some Linux designs put the gateway on a separate `macvlan` device, a second virtual interface with its own MAC, on top of the bridge. The hosts' neighbor entries then sit on the `macvlan` rather than the bridge. FRR 10.4 ignores neighbor entries that aren't on a bridge or a VLAN interface, so it sends no MAC+IP routes for them (read in the [FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt_netlink.c), not tested). So this lab puts the gateway MAC on the bridge itself.
<!-- /only -->

<!-- only: srl -->
Either way, the shared gateway MAC should not look like a remote host that keeps moving between leaves (the lesson's own reasoning).
<!-- /only -->
<!-- only: frr -->
### Gateway MACs in EVPN
<!-- /only -->

<!-- only: srl -->
**Mark the address, too.** `anycast-gw true` on the IPv4 address matters just as much. It tells SR Linux that `192.168.10.1/24` is a distributed gateway, present on every leaf that hosts `vlan10`. Each leaf then answers ARP for `192.168.10.1` locally.
<!-- /only -->
<!-- only: frr -->
RFC 9135 describes two designs: one gateway MAC shared by all leaves, or one MAC per leaf, all tied to the same gateway address. It recommends the shared one, for three reasons ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)). One MAC is easy to set up, since it can serve every subnet of a tenant on every leaf. A host that moves needn't refresh its ARP entry. And there's no need for the Default Gateway extended community, the label that ties several MACs to one gateway.
<!-- /only -->

<!-- only: srl -->
Once the gateway works, the leaf still advertises `192.168.10.1/32` across the overlay in a Route Type 2, together with the shared MAC. But Nokia says it sets the static flag on that route ([Nokia SR Linux 25.10, Anycast gateways](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)). In EVPN, a static MAC "cannot move" ([RFC 7432 §7.7](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.7)), so other leaves won't take the gateway for a host that moved. This reasoning is the lesson's own; Nokia doesn't state that purpose. The setting also turns off SR Linux's duplicate-address check for this address, which other leaves hold on purpose (same Nokia page).
<!-- /only -->
<!-- only: frr -->
The lesson's own reasoning adds a caution: the shared MAC should stay out of the MAC mobility machinery, or it would look like a host that keeps moving between leaves.
<!-- /only -->

<!-- only: srl -->
```show
title: The same gateway MAC on two leaves is not a MAC move
text: Simulated. Imagine leaf2 also hosted vlan10 with irb0.10; in this lab it hosts vlan20 only.
simulate:
  - caption: leaf1 owns the gateway MAC 00:00:5e:00:01:01 on its irb0.10, and any Type 2 route that carries it reaches leaf2.
    send: [{path: [leaf1, spine1, leaf2], label: "type 2 · gw MAC", color: "#1c7ed6"}]
  - caption: leaf2 owns the very same MAC on its own irb. Treated as an ordinary host it would look like a host moving between leaves, raising MAC Mobility sequence numbers forever. A shared gateway MAC is the leaf's own local address, so it is kept out of MAC mobility.
    ports: {leaf2:e1-1: {text: no mobility alarm, tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
FRR handles that simply. By default it doesn't advertise the SVI's own MAC and IP address as a host in Route Type 2. The source sends that route only when you configure `advertise-svi-ip` or `advertise-default-gw` for the VNI (read in the [FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_vxlan.c), not tested). EVPN multihoming has its own setting for SVI MACs. With a distributed gateway, every leaf answers ARP for `192.168.10.1` locally. So remote leaves never need to hear about that MAC at all.
<!-- /only -->

<!-- only: srl -->
**Follow one packet.** Here is how `h1` (`192.168.10.10`) will use `irb0.10` once the Layer 3 face is attached:
<!-- /only -->
<!-- only: frr -->
```show
title: The same gateway MAC on two leaves is not a MAC move
text: Simulated. Imagine leaf2 also hosted vlan10 with its own br10; in this lab it hosts vlan20 only.
simulate:
  - caption: leaf1's br10 owns the gateway MAC 00:00:5e:00:01:01. If leaf1 advertised that MAC in a Type 2 route, the route would reach leaf2.
    send: [{path: [leaf1, spine1, leaf2], label: "type 2 · gw MAC", color: "#1c7ed6", drop: "FRR doesn't advertise its own SVI MAC"}]
  - caption: leaf2 owns the very same MAC on its own bridge. Treated as an ordinary host, it would look like a host moving between leaves. FRR keeps its own SVI MAC out of Type 2, so no leaf ever sees it move.
    ports: {leaf2:eth1: {text: no mobility alarm, tone: ok}}
```

**Follow one packet.** Here is how `h1` (`192.168.10.10`) will use the gateway:
<!-- /only -->

1. `h1` wants to send to `192.168.20.20`. Its kernel sees that the destination is outside `192.168.10.0/24`, so it uses its gateway, `192.168.10.1`.
<!-- only: srl -->
2. It builds an Ethernet frame addressed to the gateway MAC, `00:00:5e:00:01:01`.
3. `leaf1` receives the frame in `mac-vrf vlan10` and recognizes its own anycast gateway MAC.
4. `leaf1` strips the Layer 2 header, decrements the TTL, and hands the IP packet through `irb0.10` to `tenant-a`'s routing table.
<!-- /only -->
<!-- only: frr -->
2. It ARPs for the gateway and builds an Ethernet frame addressed to `00:00:5e:00:01:01`.
3. `br10` on `leaf1` sees its own MAC as the destination.
4. `leaf1` strips the Layer 2 header and hands the IP packet to the routing table.
<!-- /only -->

The packet is routed at the very first switch, with no trombone.

<!-- only: srl -->
```show
title: The gateway MAC decides, bridge or route
text: Simulated, as it will work once both faces of irb0.10 are attached (next lab).
start:
  ports: {leaf1:e1-3: {text: "irb0.10 · .10.1", tone: info}}
simulate:
  - caption: h1 asks for its gateway with an ARP request for 192.168.10.1. leaf1 answers itself, with the anycast MAC 00:00:5e:00:01:01.
    send:
      - {from: h1, to: leaf1, label: "ARP who-has .10.1", color: "#e8590c"}
      - {from: leaf1, to: h1, label: "ARP reply · 00:00:5e:00:01:01", color: "#c2255c", at: 0.8}
  - caption: h1 sends a packet for 192.168.20.20, outside its subnet, so the destination MAC is the gateway's. In mac-vrf vlan10, leaf1 sees its own anycast MAC and hands the packet up through irb0.10 to layer 3 instead of bridging it.
    send: [{from: h1, to: leaf1, label: "dst MAC gw · dst IP .20.20", color: "#e8590c"}]
    ports: {leaf1:e1-3: {text: "routed · TTL-1", tone: ok}}
  - caption: leaf1 looks up 192.168.20.20 in tenant-a's routing table and routes it into the fabric, the first switch the packet met.
    send: [{path: [leaf1, spine1, leaf2, h2], label: "routed", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: The gateway MAC decides, bridge or route
text: Simulated. br10 on leaf1 with the anycast MAC 00:00:5e:00:01:01 and 192.168.10.1/24.
start:
  ports: {leaf1:eth3: {text: "br10 · .10.1", tone: info}}
simulate:
  - caption: h1 needs its gateway, so it ARPs for 192.168.10.1. br10 owns that address and answers with its own MAC, 00:00:5e:00:01:01.
    send:
      - {from: h1, to: leaf1, label: "ARP who-has .10.1", color: "#e8590c"}
      - {from: leaf1, to: h1, label: "ARP reply · 00:00:5e:00:01:01", color: "#c2255c", at: 0.8}
  - caption: h1 sends a packet for 192.168.20.20 with destination MAC 00:00:5e:00:01:01. br10 sees its own MAC, so it hands the packet up to the kernel's IP stack instead of bridging it.
    send: [{from: h1, to: leaf1, label: "dst MAC gw · dst .20.20", color: "#e8590c"}]
    ports: {leaf1:eth3: {text: "routed · TTL-1", tone: ok}}
  - caption: A frame for another host's MAC in 192.168.10.0/24 would simply be bridged by br10. Only frames for the gateway MAC are routed.
```
<!-- /only -->

<!-- only: srl -->
### Reading the `show` output in this lab
<!-- /only -->
<!-- only: frr -->
### Where the gateway's route lands (a Linux difference)
<!-- /only -->

<!-- only: srl -->
When you run `show interface irb0.10 detail` on `leaf1`, check these fields:
<!-- /only -->
<!-- only: frr -->
On SR Linux, an IRB answers nothing until it is attached to an IP-VRF. Linux has no such rule. The moment `br10` has an address, the kernel installs `192.168.10.0/24 dev br10` in the table the interface belongs to. Here that is the **main** table, the same one that holds the underlay. `h1` can ping its gateway right away. That works, but the tenant subnet now sits next to the fabric's own `10.0.x.x` and `10.255.0.x` routes. The next lab moves it into the tenant's own table.

```show
title: The gateway works at once, in the wrong table
text: Simulated. After Task 1, br10 has its MAC and address but there's no VRF yet.
tables:
  "leaf1: main table":
    columns: [prefix, via]
    rows:
      - [10.255.0.12/32, "eth1, eth2"]
      - [10.0.1.0/31, eth1]
simulate:
  - caption: The moment br10 gets 192.168.10.1/24, the kernel installs 192.168.10.0/24 in the table br10 belongs to, the main table.
    tables: {"leaf1: main table": {set: [[192.168.10.0/24, br10]]}}
  - caption: h1 pings its gateway and gets replies straight away. Unlike SR Linux, Linux doesn't wait for a VRF.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .10.1", color: "#e8590c"}
      - {from: leaf1, to: h1, label: "echo reply", color: "#c2255c", at: 0.8}
  - caption: But the tenant's subnet now sits beside the fabric's own loopbacks and links. A tenant packet for 10.255.0.12 would be routed into the underlay. The next lab moves br10 into vrf-tenant-a.
    send: [{from: h1, to: leaf1, label: "dst 10.255.0.12", color: "#c92a2a"}]
    ports: {leaf1:eth3: {text: main table!, tone: warn}}
```

### Reading the output in this lab

`ip addr show dev br10` on `leaf1`:
<!-- /only -->

| Field | Meaning |
|---|---|
<!-- only: srl -->
| `Network-instance` | The network-instances that hold `irb0.10`: after Task 1 only `vlan10`, the `mac-vrf`; after the next lab `vlan10, tenant-a` |
| `Oper state` | `up` as soon as the subinterface is configured, but it answers no ARP until an `ip-vrf` holds it too |
| `IPv4 addr` | `192.168.10.1/24 (static, None, anycast)`: configured by hand, and marked as an anycast gateway address |
| `Virtual Router Id` | `1`, the default; it becomes the last byte of the MAC below |
| `Anycast GW MAC` | The shared virtual MAC (`00:00:5E:00:01:01`) that `h1` will learn via ARP |
| `Anycast GW MAC Origin` | `vrid-auto-derived`: built from the virtual router ID rather than typed in |
| `Traffic statistics` `Packets` | Packets the IRB itself received (`Rx`) and sent (`Tx`); `0 0` after Task 1 even while `h1` is asking for its gateway |
<!-- /only -->
<!-- only: frr -->
| `<...,UP,LOWER_UP>` | The bridge is up and has at least one port with carrier |
| `link/ether 00:00:5e:00:01:01` | The bridge's own MAC, now the shared anycast gateway MAC |
| `inet 192.168.10.1/24` | The gateway address; Linux also adds the connected route `192.168.10.0/24 dev br10` |

`show interface br10` in FRR repeats this from the point of view of zebra, the FRR process that works with the kernel. It adds `vrf: default`, the routing table the interface belongs to, and `Interface Type Bridge`.
<!-- /only -->

<details class="deeper"><summary>Going deeper: the anycast gateway's MAC, ARP and IPv6</summary>

**Where the MAC comes from.** RFC 9568 §7.3 reserves two blocks for virtual routers: `00:00:5e:00:01:XX` for IPv4 and `00:00:5e:00:02:XX` for IPv6. `XX` is the virtual router ID (1–255). An anycast gateway borrows the format but doesn't run VRRP itself. No VRRP packets are sent, and every leaf is "master" at once ("active" in the newer wording of RFC 9568). A migrating host's ARP cache stays correct because the MAC is a dedicated, well-known one rather than each leaf's own hardware MAC.

<!-- only: srl -->
**ARP, step by step.** `h1` broadcasts "who has 192.168.10.1, tell 192.168.10.10". `leaf1` receives it on its access port and sees that the target is its own gateway address. It replies directly with `00:00:5e:00:01:01`. `h1` caches the answer, and sends every off-subnet packet to that MAC.
<!-- /only -->
<!-- only: frr -->
**ARP, step by step.** `h1` broadcasts "who has 192.168.10.1, tell 192.168.10.10". `leaf1` receives it on its access port and sees that the target is its own gateway address. It replies directly with `00:00:5e:00:01:01`. `h1` caches the answer. On Linux, an entry counts as valid for at least a random 15 to 45 seconds by default, then is checked again before reuse ([arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html)). It then sends every off-subnet packet to that MAC.
<!-- /only -->

<!-- only: srl -->
On Linux, an entry counts as valid for at least a random 15 to 45 seconds by default, then is checked again before reuse ([arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html)). Nokia notes that ARP aging timers on some systems "can be hours long" ([Nokia SR Linux 25.10, host route mobility](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)).
<!-- /only -->
<!-- only: frr -->
On a Linux leaf without ARP suppression, `h1`'s ARP request is a broadcast, so `br10` also floods it into VXLAN. Another leaf that owns `192.168.10.1` may answer too. That is harmless, because every answer carries the same MAC. It disappears once ARP suppression (`neigh_suppress`) keeps such requests local. This lab's VXLAN devices already have it on. The bridge then never sends a request for the leaf's own address into VXLAN (read in the [Linux source](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_arp_nd_proxy.c), not tested).
<!-- /only -->

<!-- only: srl -->
SR Linux answers ARP for an address marked `anycast-gw` from the local leaf. No remote leaf has to help, so it makes no difference whether the request is also flooded.

**IPv6 works the same way, with Neighbor Discovery.** The gateway answers Neighbor Solicitations for its IPv6 address with the gateway MAC. It can also send Router Advertisements, so hosts learn it as their default router. SR Linux uses one `anycast-gw-mac` for both IPv4 and IPv6, not a separate `00:00:5e:00:02:XX` address. That differs from RFC 9135 §4.1, which requires that range when an implementation derives the MAC for IPv6 on its own.

SR Linux supports only one gateway MAC per IRB subinterface ([Nokia SR Linux 25.10, Anycast gateways](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)). As long as every leaf sends the same addresses, a moved host never notices a change.
<!-- /only -->
<!-- only: frr -->
**IPv6 works the same way, with Neighbor Discovery.** The gateway answers Neighbor Solicitations for its IPv6 address with the gateway interface's MAC. It can also send Router Advertisements, so hosts learn it as their default router. RFC 9135 §4.1 requires `00:00:5e:00:02:XX` from an implementation that derives an IPv6 anycast MAC on its own. On a Linux leaf it is simply whatever MAC you give the gateway interface. As long as every leaf uses the same addresses, a moved host never notices a change.
<!-- /only -->

**What can go wrong.** (This is the lesson's own reasoning, not a tested result.) Two leaves serving the same subnet may disagree on the virtual MAC: a different virtual router ID, or one leaf using its hardware MAC. A migrated host then keeps sending to the old MAC, which its new leaf doesn't own. The frame is bridged as unknown unicast instead of routed, and the move breaks until the host's ARP entry expires.

**The virtual MAC is VRRP's idea.** VRRP's active router must answer ARP with the virtual MAC and never with its own, so that a host always uses the same MAC, whichever router is active ([RFC 9568 §8.1.2](https://www.rfc-editor.org/rfc/rfc9568.html#section-8.1.2)). There the router changes and the host stays put. Here the host moves and the gateway seems to stay put.

</details>

## Why every leaf acts as the first-hop router

<!-- only: srl -->
In this lab you build only half of each gateway. Binding `irb0.10` to `mac-vrf vlan10` completes its Layer 2 face. The Layer 3 face stays unconnected until you create `ip-vrf tenant-a` in the next lab.
<!-- /only -->
<!-- only: frr -->
First, look at what the lab starts with on `leaf1`: the bridge, its two ports (the server port `eth3` and the VXLAN device), and the VNI that FRR found in the kernel.
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart LR
  H1["h1 · 192.168.10.10"] --- M1["mac-vrf vlan10<br/>L2 VNI 10010"]
  M1 --- IRB["irb0.10<br/>192.168.10.1/24<br/>anycast MAC"]
  IRB -.->|"needs ip-vrf (next lab)"| L3["Layer 3 routing"]
```
<!-- /only -->
<!-- only: frr -->
```bash on:leaf1
bridge link show
ip -d link show vxlan10010
```
<!-- /only -->

<!-- only: srl -->
**Predict.** After Task 1, `irb0.10` has its address and its anycast MAC, but no `ip-vrf` yet. Will the gateway MAC appear in `vlan10`'s MAC table? Will `irb0.10`'s packet counters move while `h1` asks for its gateway?
<!-- /only -->
<!-- only: frr -->
```text
17886: eth3@if17887: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 master br10 state forwarding priority 32 cost 2
3: vxlan10010: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br10 state forwarding priority 32 cost 100
...
    vxlan id 10010 local 10.255.0.11 srcport 0 0 dstport 4789 ttl auto ageing 300 nolearning
```
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `leaf1`, create anycast gateway `irb0.10` (`192.168.10.1/24`) and bind it into `mac-vrf vlan10`. On `leaf2`, create anycast gateway `irb0.20` (`192.168.20.1/24`) and bind it into `mac-vrf vlan20`.
<!-- /only -->
<!-- only: frr -->
Three things to read in the VXLAN line:
<!-- /only -->

<!-- only: srl -->
```on:leaf1
enter candidate
set / interface irb0 admin-state enable
set / interface irb0 subinterface 10 admin-state enable
set / interface irb0 subinterface 10 ipv4 admin-state enable
set / interface irb0 subinterface 10 ipv4 address 192.168.10.1/24 anycast-gw true
set / interface irb0 subinterface 10 anycast-gw
set / network-instance vlan10 interface irb0.10
commit now
```
<!-- /only -->
<!-- only: frr -->
- `vxlan id 10010` is the VNI.
- `local 10.255.0.11` is this leaf's VXLAN Tunnel Endpoint (VTEP) address.
- `nolearning` means the kernel doesn't learn remote MACs from data traffic. FRR installs them from EVPN Route Type 2 instead.

```on:leaf1
show evpn vni 10010
```

```text
VNI: 10010
 Type: L2
 Bridge: br10
 Tenant VRF: default
 VxLAN interface: vxlan10010
 SVI interface: br10
 Local VTEP IP: 10.255.0.11
```

The gateway is two settings on the bridge. Its routing table stays the main table for now; the next lab creates the tenant's own.

```mermaid
flowchart LR
  H1["h1 · 192.168.10.10"] --- M1["br10 = MAC-VRF vlan10<br/>L2 VNI 10010"]
  M1 --- IRB["br10 as IRB / SVI<br/>192.168.10.1/24<br/>MAC 00:00:5e:00:01:01"]
  IRB -.->|"main table for now<br/>(VRF tenant-a next lab)"| L3["Layer 3 routing"]
```

**Predict.** After Task 1, `h1` can reach its gateway. Now `h1` pings `h2` (`192.168.20.20`). Will the ping vanish without a trace, or will something answer? If something answers, from which address?

**Task 1.** On `leaf1`, give `br10` the anycast gateway MAC `00:00:5e:00:01:01` and the address `192.168.10.1/24`. On `leaf2`, do the same on `br20` with `192.168.20.1/24`.

These are kernel settings, so they go in the leaf's Linux shell:

```bash on:leaf1
ip link set br10 address 00:00:5e:00:01:01
ip addr replace 192.168.10.1/24 dev br10
```
<!-- /only -->

```vendors
eos:
  cmd: |
    ip virtual-router mac-address 00:00:5e:00:01:01
    interface Vlan10
     ip address virtual 192.168.10.1/24
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
ios-xe:
  cmd: |
    # manual method: the same MAC and IP on this SVI on every leaf
    interface Vlan10
     mac-address 0000.5e00.0101
     ip address 192.168.10.1 255.255.255.0
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/26-x/configuration_guide/vxlan/26x-bgp-evpn-vxlan-9300-cg/configuring_evpn_vxlan_integrated_routing_and_bridging.html
```

<!-- only: srl -->
```on:leaf2
enter candidate
set / interface irb0 admin-state enable
set / interface irb0 subinterface 20 admin-state enable
set / interface irb0 subinterface 20 ipv4 admin-state enable
set / interface irb0 subinterface 20 ipv4 address 192.168.20.1/24 anycast-gw true
set / interface irb0 subinterface 20 anycast-gw
set / network-instance vlan20 interface irb0.20
commit now
```
<!-- /only -->
<!-- only: frr -->
```bash on:leaf2
ip link set br20 address 00:00:5e:00:01:01
ip addr replace 192.168.20.1/24 dev br20
```
<!-- /only -->

<!-- only: srl -->
Inspect `irb0.10` on `leaf1`. Look for its derived anycast MAC and its operational state:
<!-- /only -->
<!-- only: frr -->
Inspect the gateway on `leaf1`, and see which table its route went into:
<!-- /only -->

<!-- only: srl -->
```on:leaf1
show interface irb0.10 detail
```
<!-- /only -->
<!-- only: frr -->
```bash on:leaf1
ip addr show dev br10
ip route | grep 192.168
```

```text
2: br10: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000
    link/ether 00:00:5e:00:01:01 brd ff:ff:ff:ff:ff:ff
    inet 192.168.10.1/24 scope global br10
       valid_lft forever preferred_lft forever
192.168.10.0/24 dev br10 proto kernel scope link src 192.168.10.1
```

FRR sees the same interface through zebra:

```on:leaf1
show interface br10
```

```text
Interface br10 is up, line protocol is up
  vrf: default
  ...
  HWaddr: 00:00:5e:00:01:01
  inet 192.168.10.1/24
  Interface Type Bridge
```

Then ping the gateway from `h1` and look at what `h1` resolved:

```bash on:h1
ping -c 2 -W 1 192.168.10.1
ip neigh show dev eth1
```

```text
2 packets transmitted, 2 received, 0% packet loss, time 1054ms
192.168.10.1 lladdr 00:00:5e:00:01:01 REACHABLE
```

Before the task, the same Internet Control Message Protocol (ICMP) ping failed. `h1`'s entry stayed `192.168.10.1 INCOMPLETE`, because no interface answered ARP for that address. Step through what crosses the `h1`–`leaf1` link now, then watch it live.

```show
title: "One gateway MAC, answered on every leaf"
text: Simulated, after Task 1. Values from captures on h1 and h2; host MACs differ per run.
simulate:
  - caption: h1 broadcasts an ARP request for 192.168.10.1. br10 owns that address now, so leaf1's kernel answers with br10's MAC, the anycast gateway MAC.
    send:
      - {from: h1, to: leaf1, label: ARP who-has .10.1, color: "#e8590c", pdu: {proto: ARP request, Destination MAC: "ff:ff:ff:ff:ff:ff", Sender IP: 192.168.10.10, Target IP: 192.168.10.1}, tag: [Target IP]}
      - {from: leaf1, to: h1, label: ARP reply · gw MAC, color: "#c2255c", at: 0.8, pdu: {proto: ARP reply, Sender IP: 192.168.10.1, Sender MAC: "00:00:5e:00:01:01"}, new: [Sender MAC], tag: [Sender MAC]}
  - caption: h2 does the same on leaf2 for 192.168.20.1 and gets the very same MAC. Two leaves, one gateway MAC; a host moved between leaves would keep a valid ARP entry.
    send:
      - {from: h2, to: leaf2, label: ARP who-has .20.1, color: "#e8590c", pdu: {proto: ARP request, Sender IP: 192.168.20.20, Target IP: 192.168.20.1}, tag: [Target IP]}
      - {from: leaf2, to: h2, label: ARP reply · gw MAC, color: "#c2255c", at: 0.8, pdu: {proto: ARP reply, Sender IP: 192.168.20.1, Sender MAC: "00:00:5e:00:01:01"}, tag: [Sender MAC]}
  - caption: h1's echo request to its gateway is addressed to 00:00:5e:00:01:01, so br10 hands it to leaf1's IP stack, which owns 192.168.10.1 and replies.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .10.1", color: "#e8590c", pdu: {proto: ICMP Echo Request, Destination MAC: "00:00:5e:00:01:01", Source IP: 192.168.10.10, Destination IP: 192.168.10.1}, tag: [Destination MAC]}
      - {from: leaf1, to: h1, label: "echo reply", color: "#c2255c", at: 0.8}
  - caption: "h1 pings h2. leaf1's main table has no route for 192.168.20.0/24 (and no default route), so leaf1 answers Destination Unreachable, code 0 (net unreachable)."
    send:
      - {from: h1, to: leaf1, label: "echo · dst .20.20", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.10.10, Destination IP: 192.168.20.20}, tag: [Destination IP]}
      - {from: leaf1, to: h1, label: "net unreachable", color: "#c92a2a", at: 0.8, pdu: {proto: ICMP Dest Unreachable, Source IP: 192.168.10.1, Type/Code: 3/0 net unreachable}, tag: [Type/Code]}
```

```show
title: Watch h1 talk to its gateway on the leaf1–h1 link
text: Live. Run the h1 ping commands above while the card is active.
live:
  link: leaf1:eth3
  filter: icmp or arp
```

The same conversation as text, captured on `h1` while it clears its neighbor entry and pings its gateway and `h2`:

```bash on:h1
(timeout 4 tcpdump -lnni eth1 -e icmp or arp &) ; sleep 1
ip neigh flush dev eth1
ping -c1 -W1 192.168.10.1 ; ping -c1 -W1 192.168.20.20 ; sleep 3
```

```text
aa:c1:ab:53:3d:c1 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 192.168.10.1 tell 192.168.10.10, length 28
00:00:5e:00:01:01 > aa:c1:ab:53:3d:c1, ethertype ARP (0x0806), length 42: Reply 192.168.10.1 is-at 00:00:5e:00:01:01, length 28
aa:c1:ab:53:3d:c1 > 00:00:5e:00:01:01, ethertype IPv4 (0x0800), length 98: 192.168.10.10 > 192.168.10.1: ICMP echo request, id 2309, seq 1, length 64
00:00:5e:00:01:01 > aa:c1:ab:53:3d:c1, ethertype IPv4 (0x0800), length 98: 192.168.10.1 > 192.168.10.10: ICMP echo reply, id 2309, seq 1, length 64
aa:c1:ab:53:3d:c1 > 00:00:5e:00:01:01, ethertype IPv4 (0x0800), length 98: 192.168.10.10 > 192.168.20.20: ICMP echo request, id 2310, seq 1, length 64
00:00:5e:00:01:01 > aa:c1:ab:53:3d:c1, ethertype IPv4 (0x0800), length 126: 192.168.10.1 > 192.168.10.10: ICMP net 192.168.20.20 unreachable, length 92
```

Every frame `leaf1` sends carries the source MAC `00:00:5e:00:01:01`, the anycast MAC, because `br10` is the interface sending them. (Timestamps are cut; `h1`'s MAC and the ICMP ids differ per run.) The net unreachable is the main table's answer. The gateway is in the main table for now, and that table has no route for `192.168.20.0/24`.

Here is the ARP reply, the second line, field by field. Linux sends it unpadded, 42 bytes on `h1`'s link.

```figure
type: header
title: "leaf1's ARP reply to h1"
note: "Layout from RFC 826. Sent in an Ethernet frame from 00:00:5e:00:01:01 to aa:c1:ab:53:3d:c1."
fields:
  - {name: Hardware Type, short: HTYPE, bits: 16, value: 1, about: "Ethernet"}
  - {name: Protocol Type, short: PTYPE, bits: 16, value: "0x0800", about: "IPv4"}
  - {name: Hardware Address Length, short: HLEN, bits: 8, value: 6}
  - {name: Protocol Address Length, short: PLEN, bits: 8, value: 4}
  - {name: Operation, short: Op, bits: 16, value: "2 (reply)", about: "h1's request carried 1"}
  - {name: Sender Hardware Address, short: Sender MAC, bits: 48, value: "00:00:5e:00:01:01", highlight: true, about: "The anycast gateway MAC, which is br10's own MAC"}
  - {name: Sender Protocol Address, short: Sender IP, bits: 32, value: 192.168.10.1, highlight: true}
  - {name: Target Hardware Address, short: Target MAC, bits: 48, value: "aa:c1:ab:53:3d:c1", about: "h1, copied from its request"}
  - {name: Target Protocol Address, short: Target IP, bits: 32, value: 192.168.10.10}
```
<!-- /only -->

### What happened

<!-- only: srl -->
`irb0.10` exists and carries `192.168.10.1/24` with `anycast-gw true`. Yet it can't route packets until its Layer 3 face is attached to an `ip-vrf`. Until both halves (`mac-vrf` and `ip-vrf`) are bound, `h1` still can't ping `192.168.10.1`.
<!-- /only -->
<!-- only: frr -->
`br10` now owns the shared gateway MAC and address. So it answered `h1`'s ARP with `00:00:5e:00:01:01` and replied to the ping. `leaf2` did the same for `192.168.20.0/24` with the very same MAC: that is the "anycast" part. On SR Linux an IRB waits for an IP-VRF, but Linux routed immediately. The route landed in the main table (`vrf: default`), next to the underlay. `h1` still has no way to reach `h2`, because nothing carries `192.168.20.0/24` to `leaf1` yet.
<!-- /only -->

<!-- only: srl -->
**What we measured after Task 1.**
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: why the bridge MAC rather than a macvlan</summary>
<!-- /only -->

<!-- only: srl -->
- `show interface irb0.10 detail` on `leaf1` reads `Network-instance: vlan10`, `Oper state: up`, `Virtual Router Id: 1`, and `Anycast GW MAC: 00:00:5E:00:01:01` with origin `vrid-auto-derived`.
- `ping -c 3 192.168.10.1` on `h1` lost all three packets.
- A capture on `h1`'s `eth1` shows why. There were three ARP requests one second apart, `aa:c1:ab:87:e9:50 > ff:ff:ff:ff:ff:ff ... Request who-has 192.168.10.1 tell 192.168.10.10`, and no reply.
- `ip neigh` on `h1` then shows `192.168.10.1 dev eth1 FAILED`.
- On `leaf1`, the IRB's packet counters stayed at `0` received and `0` sent. The requests were flooded in `vlan10` but never handed to `irb0.10`.
- `vlan10`'s MAC table (`show network-instance vlan10 bridge-table mac-table all`) holds only `h1`'s MAC, learned on `ethernet-1/3.0`. Its `Total Irb anycast Macs` line reads `0`.
<!-- /only -->
<!-- only: frr -->
Some Linux designs put the virtual gateway address on a `macvlan` device stacked on the bridge, and FRR's source has a code path for exactly that (read in the [FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_vxlan.c), not tested).
<!-- /only -->

<!-- only: srl -->
The gateway MAC isn't in the bridge table yet, so no frame can be addressed to it.
<!-- /only -->
<!-- only: frr -->
NVIDIA's Cumulus Linux likewise keeps each VLAN interface's own hardware MAC and adds the shared MAC as a separate virtual address ([Cumulus Linux 5.15, VRR](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-515/Layer-2/Virtual-Router-Redundancy-VRR/)). That keeps the bridge's own MAC unique per switch.
<!-- /only -->

<!-- only: srl -->
**A look ahead.** To see the difference, we added the next lab's three commands on `leaf1` for a moment: an `ip-vrf` `tenant-a` holding `irb0.10`. Then we took them out again. At once the MAC table gained two entries pointing at `irb-interface`:
<!-- /only -->
<!-- only: frr -->
FRR's EVPN code learns hosts on the SVI it associates with the VNI. With the gateway on a `macvlan`, the host neighbors end up on the `macvlan`, and FRR sends no MAC+IP Route Type 2 for them. Routing then falls back to subnet routes only. Setting the anycast MAC on the bridge avoids that. The price is that the bridge MAC is no longer unique per leaf. The lesson's symmetric IRB lab (lab 3) uses a separate Router's MAC per leaf on the L3 VNI; whether this price is the reason is the lesson's own reasoning.
<!-- /only -->

<!-- only: srl -->
- `00:00:5E:00:01:01`, type `irb-interface-anycast` (`Total Irb anycast Macs: 1`)
- the IRB's own MAC `1A:13:02:FF:00:41`, type `irb-interface`
<!-- /only -->
<!-- only: frr -->
</details>
<!-- /only -->

<!-- only: srl -->
`h1`'s next ARP request got a reply, sent with source MAC `00:00:5e:00:01:01`. Both pings succeeded, `h1`'s entry became `lladdr 00:00:5e:00:01:01 REACHABLE`, and the IRB counted `2` packets each way. Here is the reply, as captured on `h1`:
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After Task 1, can h1 ping 192.168.10.1, and where is 192.168.10.0/24?"
choices:
  - text: "Yes; the route is in the main table, next to the underlay"
    correct: true
    why: "Linux routes as soon as an interface has an address, in whatever table the interface belongs to; br10 isn't in a VRF yet."
  - text: "No; the gateway waits for an IP-VRF"
    why: "That's SR Linux's IRB behavior; on Linux the bridge routes straight away."
  - text: "Yes; the route is in the tenant's VRF"
    why: "No VRF exists yet; that's the next lab."
```
<!-- /only -->

<!-- only: srl -->
```figure
type: header
title: "leaf1's ARP reply to h1"
note: "Layout from RFC 826. Sent in an Ethernet frame from 00:00:5e:00:01:01 to aa:c1:ab:87:e9:50."
fields:
  - {name: Hardware Type, short: HTYPE, bits: 16, value: 1, about: "Ethernet"}
  - {name: Protocol Type, short: PTYPE, bits: 16, value: "0x0800", about: "IPv4"}
  - {name: Hardware Address Length, short: HLEN, bits: 8, value: 6}
  - {name: Protocol Address Length, short: PLEN, bits: 8, value: 4}
  - {name: Operation, short: Op, bits: 16, value: "2 (reply)", about: "h1's request carried 1"}
  - {name: Sender Hardware Address, short: Sender MAC, bits: 48, value: "00:00:5e:00:01:01", highlight: true, about: "The anycast gateway MAC, not leaf1's own IRB MAC 1a:13:02:ff:00:41"}
  - {name: Sender Protocol Address, short: Sender IP, bits: 32, value: 192.168.10.1, highlight: true}
  - {name: Target Hardware Address, short: Target MAC, bits: 48, value: "aa:c1:ab:87:e9:50", about: "h1, copied from its request"}
  - {name: Target Protocol Address, short: Target IP, bits: 32, value: 192.168.10.10}
```

The request was 42 bytes as `h1` sent it: a 14-byte Ethernet header plus the 28-byte ARP message. The reply is 60 bytes, because `leaf1` padded it with 18 zero bytes. Ethernet's data field must be at least 46 bytes long (RFC 894). The same capture sees `h1`'s own request without any padding.

```show
title: Watch h1 talk to its gateway on the leaf1–h1 link
text: Live. Keep this card active while h1 pings 192.168.10.1. After Task 1 only requests cross here; once the next lab attaches an ip-vrf, replies from 00:00:5e:00:01:01 appear.
live:
  link: leaf1:e1-3
  filter: arp
  label: ARP
  color: "#e8590c"
```

```show
title: Half a gateway answers nothing
text: Simulated. After Task 1, irb0.10 is in mac-vrf vlan10 but no ip-vrf yet.
start:
  ports: {leaf1:e1-3: {text: "irb0.10 · no ip-vrf", tone: warn}}
simulate:
  - caption: h1 pings 192.168.10.1 and first ARPs for it.
    send: [{from: h1, to: leaf1, label: "ARP who-has .10.1", color: "#e8590c", drop: "irb0.10 not in an ip-vrf"}]
  - caption: With only its layer 2 face attached, irb0.10 is up but answers no ARP. The next lab adds ip-vrf tenant-a and the gateway comes up.
```

```quiz
question: "After Task 1, irb0.10 has 192.168.10.1/24 and is in mac-vrf vlan10. Why can't h1 ping it?"
choices:
  - text: "Its layer 3 face isn't attached to an ip-vrf, so irb0.10 answers no ARP"
    correct: true
    why: "irb0.10 shows oper state up, but it needs both a mac-vrf and an ip-vrf before it answers ARP. In this lab h1 sent three ARP requests, got no reply, and its entry for 192.168.10.1 ended FAILED."
  - text: "h1 has the wrong default gateway"
    why: "h1 uses 192.168.10.1, which is exactly what irb0.10 holds; the gateway just isn't routing yet."
  - text: "leaf2 must configure irb0.10 too"
    why: "Each leaf's gateway works on its own; leaf2 hosts vlan20 and needn't have irb0.10."
```

```quiz
question: "h1 sends a frame to h3, another server in vlan10, and a frame to 192.168.20.20. Which one does leaf1 route?"
choices:
  - text: "Only the one for 192.168.20.20, whose destination MAC is the anycast gateway MAC"
    correct: true
    why: "In the MAC-VRF, frames for the gateway MAC go up through the IRB to layer 3; frames for another host's MAC are bridged."
  - text: "Both, because leaf1 is a router"
    why: "Same-subnet traffic is bridged in mac-vrf vlan10; only frames addressed to the gateway MAC are routed."
  - text: "Neither, routing happens on the spines"
    why: "With distributed anycast gateways, the first leaf routes; spines only carry the underlay."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "On a Linux leaf, what plays the role of the IRB interface for VLAN 10?"
choices:
  - text: "The bridge br10 itself, with an address and the gateway MAC on it"
    correct: true
    why: "A Linux bridge is a network interface: frames for its own MAC go to the IP stack, so br10 is both the MAC-VRF and its IRB."
  - text: "A separate irb0.10 interface"
    why: "That's SR Linux's model; Linux needs no extra object."
  - text: "The VXLAN device vxlan10010"
    why: "vxlan10010 is a bridge port that tunnels frames; it doesn't route."
```
<!-- /only -->

## Summary

- A central pair of gateway routers makes traffic between two servers in one rack travel up and back down. A distributed anycast gateway routes it at the first leaf instead.
- Every leaf that hosts a subnet gets the same gateway address and the same virtual MAC, so a host that moves keeps a valid ARP entry.
- The price is that the gateway must be set up identically on every leaf, and a ping to it only ever tests the host's own leaf.
<!-- only: srl -->
- An IRB interface has two faces: a Layer 2 face in a MAC-VRF and a Layer 3 face in an IP-VRF. The destination MAC decides whether a frame is bridged or routed.
- SR Linux derives the gateway MAC from the virtual router ID, so every leaf builds the same one on its own.
- You created an anycast gateway on each leaf and bound it to its MAC-VRF. The interface came up, but the host's three ARP requests got no answer.
- On SR Linux the gateway answers only once an IP-VRF holds the interface too, which is the next lab.
<!-- /only -->
<!-- only: frr -->
- On Linux the bridge itself is the IRB interface. A frame for the bridge's own MAC goes up to the IP stack, and other frames are bridged.
- You set the MAC by hand, because a bridge left alone takes the lowest MAC among its ports, and that differs from leaf to leaf.
- You gave each leaf's bridge the shared MAC and a gateway address. The host's ping worked at once, and the ARP reply carried the anycast MAC.
- Linux doesn't wait for a VRF, so the tenant subnet landed in the main table, next to the underlay. The next lab moves it.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Distributed anycast gateway | The same gateway IP and MAC address on every leaf that hosts the subnet | Why distributed anycast gateways replace centralized VRRP |
| Tromboning | Traffic between two servers in one rack climbing to a central router and coming straight back | Why distributed anycast gateways replace centralized VRRP |
<!-- only: srl -->
| Virtual Router Redundancy Protocol (VRRP) | A protocol in which several routers share one gateway address and one of them is active at a time | Why distributed anycast gateways replace centralized VRRP |
| Integrated Routing and Bridging (IRB) interface | A router port inside the leaf, between a bridge and a routing table | The two faces of an IRB interface |
| Layer 2 face | The side of the IRB in the MAC-VRF, where server frames and ARP requests arrive | The two faces of an IRB interface |
| Layer 3 face | The side of the IRB in the IP-VRF, where the leaf looks up the route and lowers the TTL | The two faces of an IRB interface |
| Anycast gateway MAC | The shared virtual MAC of the gateway, built from the virtual router ID | The two faces of an IRB interface |
| Default Gateway extended community | The label for the other design, where each leaf keeps its own gateway MAC | The two faces of an IRB interface |
<!-- /only -->
<!-- only: frr -->
| VRRP | A protocol in which several routers share one gateway address and one of them is active at a time | Why distributed anycast gateways replace centralized VRRP |
| IRB interface | A router port inside the leaf, between a bridge and a routing table | The IRB interface on Linux is the bridge itself |
| SVI | FRR's name for the bridge in its role as the router port of a MAC-VRF | The IRB interface on Linux is the bridge itself |
| Anycast gateway MAC | The shared virtual MAC of the gateway, set by hand on the bridge | The IRB interface on Linux is the bridge itself |
| Default Gateway extended community | The label that ties several gateway MACs to one gateway, not needed with a shared MAC | Gateway MACs in EVPN |
| Main table | The kernel routing table that holds the underlay, and here the tenant subnet too | Where the gateway's route lands (a Linux difference) |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check dc-evpn-irb-anycast-gateways
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check dc-evpn-irb-anycast-gateways-frr
```
<!-- /only -->

## Security lens

- Because every leaf shares the same gateway IP and virtual MAC, a compromised host that sends gratuitous ARP (an ARP message nobody asked for) claiming `192.168.10.1` can hijack outbound traffic from other hosts in `vlan10` (ARP spoofing).
<!-- only: srl -->
- Notice it: `show network-instance vlan10 bridge-table mac-table all` won't give it away, because the attacker answers ARP with its own MAC, which sits on its own port as usual. The sign is on the victim: `ip neigh` on `h1` maps `192.168.10.1` to a non-anycast MAC.
- Stop it: use a feature that filters ARP on host-facing ports, such as Dynamic ARP Inspection (DAI), where the platform supports it (not checked for SR Linux 25.10), and restrict which ports may send ARP replies for the gateway IP.
<!-- /only -->
<!-- only: frr -->
- Notice it: `bridge fdb show br br10 | grep 00:00:5e:00:01:01` on `leaf1` won't give it away: it keeps showing the gateway MAC as the bridge's own (`permanent`) entry. The attacker answers ARP with its own MAC. Even a host that forges the gateway MAC can't move that entry, because the bridge refuses to relearn its own MAC and logs a warning (read in the [Linux source](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_fdb.c), not tested). The sign is on the victim: `ip neigh` on `h1` maps `192.168.10.1` to a MAC other than `00:00:5e:00:01:01`.
- Stop it: filter ARP replies for the gateway IP on host-facing ports (Dynamic ARP Inspection on switches; `tc` or `ebtables` rules on a Linux bridge) and lock down which ports may source the gateway MAC.
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. Why must every leaf hosting a stretched subnet share the *exact same* virtual MAC address on its anycast gateway, rather than each leaf using its own chassis MAC?
2. What happens if two leaves advertise the same anycast gateway MAC in EVPN Route Type 2 without marking it as a default-gateway extended community?
<!-- /only -->
<!-- only: frr -->
1. Why must every leaf hosting a stretched subnet share the *exact same* virtual MAC address on its anycast gateway, rather than each leaf using its own bridge MAC?
2. What happens if two leaves advertise the same anycast gateway MAC in EVPN Route Type 2 as an ordinary host MAC?
<!-- /only -->
3. A centralized VRRP pair also gives hosts one gateway address. What does a distributed anycast gateway give up in return for the shorter path, for example where you apply security policy between subnets?

## Reference

<!-- only: srl -->
- Live output from this lab (SR Linux 25.10.1): `show interface irb0.10 detail`, `vlan10`'s MAC table, `ip neigh` and an ARP capture on `h1` after Task 1, and again with the next lab's `ip-vrf` added for a moment
<!-- /only -->
<!-- only: frr -->
- Live output from this lab (FRR 10.4): `bridge link`, `ip -d link`, `show evpn vni`, `ip addr`, `show interface br10`, and an ARP and ICMP capture on `h1` after Task 1
<!-- /only -->
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): ARP packet format and the reply (the figure)
<!-- only: srl -->
- [RFC 894](https://www.rfc-editor.org/rfc/rfc894.html): the 46-byte minimum Ethernet data field and its zero padding
- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4) and [§4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1): the distributed anycast gateway, one shared gateway MAC versus one per leaf, and the IPv6 MAC range
<!-- /only -->
<!-- only: frr -->
- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4) and [§4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1): the distributed anycast gateway, the shared gateway MAC, and the IPv6 MAC range
<!-- /only -->
- [RFC 9568 §7.3](https://www.rfc-editor.org/rfc/rfc9568.html#section-7.3): VRRP virtual MAC address format (`00:00:5e:00:01:<VRID>`)
- [RFC 9135 §1](https://www.rfc-editor.org/rfc/rfc9135.html#section-1): why centralized gateways are inefficient, and why a leaf must bridge and route; [§4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1): the reasons for one shared MAC, the default virtual router ID, and non-shared addresses for testing
- [RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1): the 1998 VRRP specification, and the single point of failure it removes. It has since been replaced; RFC 9568 (April 2024) is the current one
- [RFC 7364 §3.7](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.7): Problem Statement: Overlays for Network Virtualization (October 2014), on gateways that aren't close to the host
- [RFC 9568 §8.1.2](https://www.rfc-editor.org/rfc/rfc9568.html#section-8.1.2): why a VRRP router answers ARP with the virtual MAC
<!-- only: srl -->
- [Nokia SR Linux 25.10 VPN Services Guide, EVPN for Layer 3, Anycast gateways](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html): `irb0` and `anycast-gw` configuration, the static Route Type 2 for the gateway, and one gateway MAC per IRB subinterface
- [RFC 7432 §7.7](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.7): the MAC Mobility extended community and its static flag ("cannot move")
<!-- /only -->
<!-- only: frr -->
- [Linux 6.12 source, net/bridge/br_stp_if.c](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_stp_if.c): how a bridge picks its MAC, and that it keeps one set by hand
- [Linux 6.12 source, net/bridge/br_fdb.c](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_fdb.c): a bridge never relearns its own MAC on a port
- [Linux 6.12 source, net/bridge/br_arp_nd_proxy.c](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_arp_nd_proxy.c): ARP suppression keeps requests for the leaf's own address local
- [FRR 10.4 source, zebra/rt_netlink.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt_netlink.c): neighbor entries that aren't on a bridge or VLAN interface are ignored for EVPN
- [FRR 10.4 source, zebra/zebra_vxlan.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_vxlan.c): the gateway MAC/IP route is sent only with SVI-IP or default-gateway advertisement; a macvlan gateway is handled as a separate case
<!-- /only -->
- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): Linux neighbor entry validity time (base reachable time), 30 seconds by default
<!-- only: srl -->
- [RFC 7432 §7.8](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.8) and [§10.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-10.1): the Default Gateway extended community, used when each leaf keeps its own gateway MAC
- [Nokia SR Linux 24.7 EVPN-VXLAN Guide, EVPN for VXLAN tunnels (Layer 3), anycast gateway](https://documentation.nokia.com/srlinux/24-7/books/evpn-guide/evpn-vxlan-tunnels-layer-3.html): `anycast-gw` MAC auto-derived from `virtual-router-id` (default 1) and used for both IPv4 and IPv6
<!-- /only -->
<!-- only: frr -->
- [Cumulus Linux 5.15, Virtual Router Redundancy (VRR)](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-515/Layer-2/Virtual-Router-Redundancy-VRR/): each VLAN interface keeps its own hardware MAC, with the shared MAC as a virtual address
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/latest/evpn.html): how zebra maps bridges, VXLAN devices and SVIs to VNIs, and `advertise-svi-ip` / `advertise-default-gw`
<!-- /only -->
