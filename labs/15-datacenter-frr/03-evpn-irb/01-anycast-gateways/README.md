# Distributed anycast gateways

## Scenario

The Clos fabric's External Border Gateway Protocol (eBGP) underlay and Internal Border Gateway Protocol (iBGP) Ethernet Virtual Private Network (EVPN) overlay are up. Tenant A now has two separate subnets on two different leaves: `h1` (`192.168.10.10/24`) sits in MAC-VRF `vlan10` on `leaf1` only, and `h2` (`192.168.20.20/24`) sits in MAC-VRF `vlan20` on `leaf2` only. Neither host has a default gateway yet; in this lab you create distributed anycast gateways on both leaves.

All four routers run FRRouting (FRR) 10.4 on Linux. On a Linux leaf the forwarding objects are kernel devices: each Media Access Control Virtual Routing and Forwarding (MAC-VRF) instance is a Linux **bridge**, and each Layer 2 (L2) Virtual Extensible LAN (VXLAN) Network Identifier (VNI) is a VXLAN device inside that bridge. FRR reads them from the kernel and advertises them in BGP EVPN.

| Node | MAC-VRF (Linux bridge) | L2 VNI (VXLAN device) | Anycast gateway | Host |
|------|---------------|-----------------|-----------------|------|
| `leaf1` | `vlan10` = `br10` | `10010` = `vxlan10010` | `br10` `192.168.10.1/24` | `h1` `192.168.10.10/24` |
| `leaf2` | `vlan20` = `br20` | `10020` = `vxlan10020` | `br20` `192.168.20.1/24` | `h2` `192.168.20.20/24` |

## Concepts for this lab

For the full background on distributed anycast gateways, asymmetric versus symmetric Integrated Routing and Bridging (IRB), and EVPN Route Type 5, read `dc-reading-evpn-irb-border`. Everything you need to build and understand this lab is taught here.

### Why distributed anycast gateways replace centralized VRRP

In older data centers, Layer 2 Virtual LANs (VLANs) stretched up to a central pair of gateway routers running Virtual Router Redundancy Protocol (VRRP). Consider two servers in the same rack—`192.168.10.10` in VLAN 10 and `192.168.20.20` in VLAN 20—trying to talk to each other. Under a centralized gateway, every packet had to climb all the way to the core VRRP router, get routed from VLAN 10 to VLAN 20, and travel right back down to the same rack ("tromboning"), wasting uplink bandwidth and doubling latency.

EVPN fabrics eliminate tromboning with a **distributed anycast gateway** (Request for Comments (RFC) 9135 §4). Every leaf hosting subnet `192.168.10.0/24` configures the exact same gateway Internet Protocol (IP) address (`192.168.10.1/24`) and the exact same virtual Media Access Control (MAC) address on its **Integrated Routing and Bridging (IRB)** interface. Every server always routes at its directly attached leaf, cutting east-west inter-subnet traffic down to the shortest possible path across the fabric.

Distributed anycast gateways also make live virtual machine migration seamless. If a workload moves from `leaf1` to another leaf hosting `vlan10`, its operating system keeps sending packets to the cached default gateway MAC (`00:00:5e:00:01:01`). Because the new leaf owns that exact same IP and virtual MAC locally, it routes the very first packet without waiting for the host's Address Resolution Protocol (ARP) cache to expire.

### The IRB interface on Linux is the bridge itself

An IRB interface is a logical router port that joins two worlds inside one leaf. Its **Layer 2 face** sits in the MAC-VRF bridge domain, where server frames and ARP requests arrive. Its **Layer 3 (L3) face** sits in a routing table, where the leaf does a longest-prefix lookup and decrements the Time to Live (TTL).

Many switch operating systems make the IRB a separate object (SR Linux `irb0.10`, Arista `interface Vlan10`). Linux needs no extra object: a bridge device such as `br10` is already a network interface of its own. Frames whose destination MAC is the bridge's own MAC are handed up to the kernel's IP stack instead of being bridged, and an IP address on `br10` makes it a router port. So on a Linux leaf, `br10` *is* the MAC-VRF and its IRB at once. Linux people call this the **Switched Virtual Interface (SVI)**, and FRR shows it as `SVI interface: br10`.

That gives the recipe for an anycast gateway on Linux:

1. Give the bridge the shared virtual MAC. RFC 9568 §7.3 reserves `00:00:5e:00:01:XX` for virtual routers; `00:00:5e:00:01:01` (virtual router 1) is the usual choice, and every leaf must use the same one.
2. Give the bridge the shared gateway address, `192.168.10.1/24`.

Why the bridge's own MAC and not a separate virtual interface? Some Linux designs put the gateway on a `macvlan` on top of the bridge. FRR then learns the hosts on the `macvlan` rather than the bridge and sends no MAC+IP routes for them, so this lab uses the bridge MAC directly.

### Gateway MACs in EVPN

RFC 9135 §4 asks leaves to keep the shared gateway MAC out of the MAC mobility machinery. FRR does that simply: it never advertises its own SVI MAC as a host in Route Type 2 unless you ask it to (`advertise-svi-ip`, or `advertise-default-gw` for a centralized gateway). With a distributed gateway every leaf answers ARP for `192.168.10.1` locally, so remote leaves never need to hear about that MAC at all.

Trace how `h1` (`192.168.10.10`) will use the gateway. When `h1` sends a packet to `192.168.20.20`, its kernel sees the destination lies outside `192.168.10.0/24`, looks up its gateway `192.168.10.1`, ARPs for it, and builds an Ethernet frame addressed to `00:00:5e:00:01:01`. `br10` on `leaf1` sees its own MAC as the destination, strips the Layer 2 header, and hands the IP packet to the routing table: routing at the very first switch rather than tromboning across the fabric.

### Where the gateway's route lands (a Linux difference)

On SR Linux an IRB stays down until it is attached to an IP-VRF. Linux has no such rule: the moment `br10` has an address, the kernel installs `192.168.10.0/24 dev br10` in the table the interface belongs to, which is the **main** table, the same one that holds the underlay. `h1` can ping its gateway right away. That works, but the tenant subnet now sits next to the fabric's own `10.0.x.x` and `10.255.0.x` routes; the next lab moves it into the tenant's own table.

### Reading the output in this lab

`ip addr show dev br10` on `leaf1`:

| Field | Meaning |
|---|---|
| `<...,UP,LOWER_UP>` | The bridge is up and has at least one port with carrier |
| `link/ether 00:00:5e:00:01:01` | The bridge's own MAC, now the shared anycast gateway MAC |
| `inet 192.168.10.1/24` | The gateway address; Linux also adds the connected route `192.168.10.0/24 dev br10` |

`show interface br10` in FRR repeats this from zebra's point of view and adds `vrf: default`, the routing table the interface belongs to, and `Interface Type Bridge`.

## Before you start

- `dc-evpn-vxlan-l2-route-type-2-forwarding-frr`: Virtual Extensible LAN (VXLAN) encapsulation, MAC-VRF instances, and EVPN Route Types 2 and 3.
- `switching-inter-vlan-routing-frr`: IRB interfaces.

Look at what the lab starts with on `leaf1`: the bridge, its two ports (the server port `eth3` and the VXLAN device), and the VNI that FRR found in the kernel.

```bash on:leaf1
bridge link show
ip -d link show vxlan10010
```

```text
23484: eth3@if23485: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 master br10 state forwarding priority 32 cost 2
7: vxlan10010: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br10 state forwarding priority 32 cost 100
...
    vxlan id 10010 local 10.255.0.11 srcport 0 0 dstport 4789 ttl auto ageing 300 nolearning
```

`vxlan id 10010` is the VNI, `local 10.255.0.11` is this leaf's VXLAN Tunnel Endpoint (VTEP) address, and `nolearning` means the kernel does not learn remote MACs from data traffic: FRR installs them from EVPN Route Type 2 instead.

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

## Why every leaf acts as the first-hop router

The gateway is two settings on the bridge. Its routing table stays the main table for now; the next lab creates the tenant's own.

```mermaid
flowchart LR
  H1["h1 · 192.168.10.10"] --- M1["br10 = MAC-VRF vlan10<br/>L2 VNI 10010"]
  M1 --- IRB["br10 as IRB / SVI<br/>192.168.10.1/24<br/>MAC 00:00:5e:00:01:01"]
  IRB -.->|"main table for now<br/>(VRF tenant-a next lab)"| L3["Layer 3 routing"]
```

**Predict.** After you give `br10` the gateway MAC and address (before any VRF exists), will `h1` be able to ping `192.168.10.1` yet? Which routing table will hold `192.168.10.0/24`?

**Task 1.** On `leaf1`, give `br10` the anycast gateway MAC `00:00:5e:00:01:01` and the address `192.168.10.1/24`. On `leaf2`, do the same on `br20` with `192.168.20.1/24`.

These are kernel settings, so they go in the leaf's Linux shell:

```bash on:leaf1
ip link set br10 address 00:00:5e:00:01:01
ip addr replace 192.168.10.1/24 dev br10
```

```vendors
eos:
  cmd: |
    ip virtual-router mac-address 00:00:5e:00:01:01
    interface Vlan10
     ip address virtual 192.168.10.1/24
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```bash on:leaf2
ip link set br20 address 00:00:5e:00:01:01
ip addr replace 192.168.20.1/24 dev br20
```

Inspect the gateway on `leaf1`, and see which table its route went into:

```bash on:leaf1
ip addr show dev br10
ip route | grep 192.168
```

```text
6: br10: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000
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

### What happened

`br10` now owns the shared gateway MAC and address, so it answered `h1`'s ARP with `00:00:5e:00:01:01` and replied to the ping. `leaf2` did the same for `192.168.20.0/24` with the very same MAC: that is the "anycast" part. Unlike SR Linux, where an IRB waits for an IP-VRF, Linux routed immediately, and the route landed in the main table (`vrf: default`) next to the underlay. `h1` still has no way to reach `h2`: nothing carries `192.168.20.0/24` to `leaf1` yet.

<details class="deeper"><summary>Going deeper: why the bridge MAC rather than a macvlan</summary>

Cumulus-style Linux designs often put the virtual gateway address on a `macvlan` device stacked on the bridge, keeping the bridge's own MAC unique per switch. FRR's EVPN code learns hosts on the SVI it associates with the VNI; with the gateway on a `macvlan`, the host neighbors end up on the `macvlan` and FRR sends no MAC+IP Route Type 2 for them, so routing falls back to subnet routes only. Setting the anycast MAC on the bridge avoids that. The price is that the bridge MAC is no longer unique per leaf, which is why symmetric IRB (lab 3) uses a separate Router's MAC per leaf on the L3 VNI.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-irb-anycast-gateways-frr
```

## Security lens

- Because every leaf shares the same gateway IP and virtual MAC, a compromised host that sends gratuitous ARP claiming `192.168.10.1` can hijack outbound traffic from other hosts in `vlan10` (ARP spoofing).
- Notice it: `bridge fdb show br br10 | grep 00:00:5e:00:01:01` on `leaf1` shows the gateway MAC learned on a host port instead of only as the bridge's own (`permanent`) entry, or `ip neigh` on `h1` maps `192.168.10.1` to a MAC other than `00:00:5e:00:01:01`.
- Stop it: filter ARP replies for the gateway IP on host-facing ports (Dynamic ARP Inspection on switches; `tc` or `ebtables` rules on a Linux bridge) and lock down which ports may source the gateway MAC.

## Further consideration

1. Why must every leaf hosting a stretched subnet share the *exact same* virtual MAC address on its anycast gateway, rather than each leaf using its own bridge MAC?
2. What happens if two leaves advertise the same anycast gateway MAC in EVPN Route Type 2 without marking it with the Default Gateway extended community?

## Reference

- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135#section-4): Distributed anycast gateway and virtual MAC design
- [RFC 9568 §7.3](https://www.rfc-editor.org/rfc/rfc9568#section-7.3): VRRP virtual MAC address format (`00:00:5e:00:01:<VRID>`)
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/latest/evpn.html): how zebra maps bridges, VXLAN devices and SVIs to VNIs
