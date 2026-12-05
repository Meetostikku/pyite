# Distributed anycast gateways

## Scenario

The Clos fabric's External Border Gateway Protocol (eBGP) underlay and Internal Border Gateway Protocol (iBGP) Ethernet Virtual Private Network (EVPN) overlay are up. Tenant A now has two separate subnets on two different leaves: `h1` (`192.168.10.10/24`) sits in `mac-vrf vlan10` on `leaf1` only, and `h2` (`192.168.20.20/24`) sits in `mac-vrf vlan20` on `leaf2` only. Neither host has a default gateway yet; in this lab you create distributed anycast gateways on both leaves.

| Node | Local Media Access Control Virtual Routing and Forwarding (MAC-VRF) | Anycast gateway | Host |
|------|---------------|-----------------|------|
| `leaf1` | `vlan10` (L2 Virtual Extensible LAN (VXLAN) Network Identifier (VNI) `10010`) | `irb0.10` `192.168.10.1/24` | `h1` `192.168.10.10/24` |
| `leaf2` | `vlan20` (L2 VNI `10020`) | `irb0.20` `192.168.20.1/24` | `h2` `192.168.20.20/24` |

## Concepts for this lab

For the full background on distributed anycast gateways, asymmetric versus symmetric Integrated Routing and Bridging (IRB), and EVPN Route Type 5, read `dc-reading-evpn-irb-border`. Everything you need to build and understand this lab is taught here.

### Why distributed anycast gateways replace centralized VRRP

In older data centers, Layer 2 (L2) Virtual LANs (VLANs) stretched up to a central pair of gateway routers running Virtual Router Redundancy Protocol (VRRP). Consider two servers in the same rack—`192.168.10.10` in VLAN 10 and `192.168.20.20` in VLAN 20—trying to talk to each other. Under a centralized gateway, every packet had to climb all the way to the core VRRP router, get routed from VLAN 10 to VLAN 20, and travel right back down to the same rack ("tromboning"), wasting uplink bandwidth and doubling latency.

EVPN fabrics eliminate tromboning with a **distributed anycast gateway** (Request for Comments (RFC) 9135 §4). Every leaf hosting subnet `192.168.10.0/24` configures the exact same gateway Internet Protocol (IP) address (`192.168.10.1/24`) and the exact same virtual Media Access Control (MAC) address on an **Integrated Routing and Bridging (`irb0`)** interface. Every server always routes at its directly attached leaf, cutting east-west inter-subnet traffic down to the shortest possible path across the fabric.

Distributed anycast gateways also make live virtual machine migration seamless. If a workload moves from `leaf1` to another leaf hosting `vlan10`, its operating system keeps sending packets to the cached default gateway MAC (`00:00:5e:00:01:01`). Because the new leaf owns that exact same IP and virtual MAC locally, it routes the very first packet without waiting for the host's Address Resolution Protocol (ARP) cache to expire.

### The two faces of an IRB interface

An `irb0` subinterface is a logical router port that bridges two worlds inside a single leaf. Its **Layer 2 face** plugs into a **MAC Virtual Routing and Forwarding (MAC-VRF)** bridge domain (`vlan10`), where local server frames and ARP requests arrive. Whenever a frame enters `vlan10` with destination MAC equal to the anycast gateway MAC, the leaf intercepts it and hands it up to Layer 3 instead of bridging it.

Its **Layer 3 (L3) face** plugs into a tenant **IP Virtual Routing and Forwarding (IP-VRF)** routing table (built in the next lab), where the leaf performs a longest-prefix IP lookup and decrements the Time to Live (TTL). Both faces must be attached before `irb0.10` becomes operationally `up` and begins answering ARP requests for `192.168.10.1`.

Enabling `anycast-gw` on SR Linux assigns a deterministic virtual MAC (`00:00:5e:00:01:01` by default, derived from `virtual-router-id 1` using the VRRP virtual MAC range in RFC 9568 §7.3) so every leaf hosting `irb0.10` generates the identical MAC automatically. In EVPN control-plane updates, leaves tag anycast gateway MACs with the **Default Gateway Extended Community** (RFC 9135 §4 / RFC 7432 §10.1) so remote leaves recognize the shared gateway MAC and never trigger duplicate-MAC mobility alarms.

Marking the IPv4 address itself with `anycast-gw true` is equally important. It tells SR Linux that `192.168.10.1/24` is a distributed gateway present on every leaf hosting `vlan10`, so each leaf answers ARP for `192.168.10.1` locally and suppresses advertising `192.168.10.1/32` as a movable host Route Type 2 across the overlay.

Trace how `h1` (`192.168.10.10`) will use `irb0.10` once the Layer 3 side is attached. When `h1` sends a packet to `192.168.20.20`, its kernel sees the destination lies outside `192.168.10.0/24`, looks up its default gateway `192.168.10.1`, and builds an Ethernet frame addressed to `00:00:5e:00:01:01`. `leaf1` receives that frame in `mac-vrf vlan10`, recognizes its own anycast gateway MAC, strips the Layer 2 header, decrements the IP Time to Live (TTL), and hands the IP packet through `irb0.10` into `tenant-a`'s routing table—routing at the very first switch rather than tromboning across the fabric.

### Reading the `show` output in this lab

When you run `show interface irb0.10` on `leaf1`, check these fields:

| Field | Meaning |
|---|---|
| `Admin State` | `enable` once configured |
| `Oper State` | Remains `down` until attached to *both* a `mac-vrf` and an `ip-vrf` |
| `Anycast GW MAC` | The shared virtual MAC (`00:00:5e:00:01:01`) that `h1` will learn via ARP |
| `Network Instance` | Lists which `mac-vrf` and `ip-vrf` currently bind `irb0.10` |

## Before you start

- `dc-evpn-vxlan-l2-route-type-2-forwarding`: Virtual Extensible LAN (VXLAN) encapsulation, MAC-VRF instances, and EVPN Route Types 2 and 3.
- `switching-inter-vlan-routing`: IRB interfaces.

## Why every leaf acts as the first-hop router

Binding `irb0.10` to `mac-vrf vlan10` completes the Layer 2 side of the gateway; the Layer 3 side stays unconnected until we create `ip-vrf tenant-a` in the next lab.

```mermaid
flowchart LR
  H1["h1 · 192.168.10.10"] --- M1["mac-vrf vlan10<br/>L2 VNI 10010"]
  M1 --- IRB["irb0.10<br/>192.168.10.1/24<br/>anycast MAC"]
  IRB -.->|"needs ip-vrf (next lab)"| L3["Layer 3 routing"]
```

**Predict.** After you configure `irb0.10` and attach it to `mac-vrf vlan10` on `leaf1` (before creating an `ip-vrf`), will `h1` be able to ping `192.168.10.1` yet? Why or why not?

**Task 1.** On `leaf1`, create anycast gateway `irb0.10` (`192.168.10.1/24`) and bind it into `mac-vrf vlan10`. On `leaf2`, create anycast gateway `irb0.20` (`192.168.20.1/24`) and bind it into `mac-vrf vlan20`.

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

```vendors
eos:
  cmd: |
    ip virtual-router mac-address 00:00:5e:00:01:01
    interface Vlan10
     ip address virtual 192.168.10.1/24
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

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

Inspect `irb0.10` on `leaf1` to see its auto-generated anycast MAC and operational state:

```on:leaf1
show interface irb0.10
```

### What happened

`irb0.10` exists and carries `192.168.10.1/24` with `anycast-gw true`, yet it cannot route packets until its Layer 3 side is attached to an `ip-vrf`. Until both halves (`mac-vrf` and `ip-vrf`) are bound, `h1` still cannot ping `192.168.10.1`.

<details class="deeper"><summary>Going deeper: auto-generated anycast gateway MAC</summary>

In SR Linux, enabling `anycast-gw` without an explicit MAC auto-generates `00:00:5e:00:01:01` (`virtual-router-id 1`, using the VRRP virtual MAC range from RFC 9568). Every leaf hosting the same IRB subinterface derives the identical MAC automatically, fulfilling RFC 9135 §4's requirement for a shared anycast gateway MAC so hosts never see a gateway MAC change during live migration.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-irb-anycast-gateways
```

## Security lens

- Because every leaf shares the same gateway IP and virtual MAC, a compromised host that sends gratuitous ARP claiming `192.168.10.1` can hijack outbound traffic from other hosts in `vlan10` (ARP spoofing).
- Notice it: `show network-instance vlan10 bridge-table mac-table all` shows a host port learning the gateway MAC, or `ip neigh` on `h1` maps `192.168.10.1` to a non-anycast MAC.
- Stop it: enable Dynamic ARP Inspection (DAI) on host-facing ports and restrict which ports may send ARP replies for the gateway IP.

## Further consideration

1. Why must every leaf hosting a stretched subnet share the *exact same* virtual MAC address on its anycast gateway, rather than each leaf using its own chassis MAC?
2. What happens if two leaves advertise the same anycast gateway MAC in EVPN Route Type 2 without marking it as a default-gateway extended community?

## Reference

- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135#section-4): Distributed anycast gateway and virtual MAC design
- [RFC 9568 §7.3](https://www.rfc-editor.org/rfc/rfc9568#section-7.3): VRRP virtual MAC address format (`00:00:5e:00:01:<VRID>`)
- [Nokia SR Linux 25.10 EVPN IRB Configuration Guide](https://documentation.nokia.com/srlinux/): `irb0` and `anycast-gw` configuration
