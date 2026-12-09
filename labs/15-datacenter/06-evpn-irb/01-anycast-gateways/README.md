# Distributed anycast gateways

## Scenario

The Clos fabric's External Border Gateway Protocol (eBGP) underlay and Internal Border Gateway Protocol (iBGP) Ethernet Virtual Private Network (EVPN) overlay are up. Tenant A now has two separate subnets on two different leaves: `h1` (`192.168.10.10/24`) sits in `mac-vrf vlan10` on `leaf1` only, and `h2` (`192.168.20.20/24`) sits in `mac-vrf vlan20` on `leaf2` only. Each host already points at a gateway that doesn't exist yet: `h1`'s routing table sends `192.168.0.0/16` via `192.168.10.1`, and `h2`'s via `192.168.20.1`, but no leaf owns those addresses. In this lab you create them as distributed anycast gateways on both leaves.

| Node | Local Media Access Control Virtual Routing and Forwarding (MAC-VRF) | Anycast gateway | Host |
|------|---------------|-----------------|------|
| `leaf1` | `vlan10` (L2 Virtual Extensible LAN (VXLAN) Network Identifier (VNI) `10010`) | `irb0.10` `192.168.10.1/24` | `h1` `192.168.10.10/24` |
| `leaf2` | `vlan20` (L2 VNI `10020`) | `irb0.20` `192.168.20.1/24` | `h2` `192.168.20.20/24` |

## Concepts for this lab

For the full background on distributed anycast gateways, asymmetric versus symmetric Integrated Routing and Bridging (IRB), and EVPN Route Type 5, read `dc-reading-evpn-irb-border`. Everything you need to build and understand this lab is taught here.

### Why distributed anycast gateways replace centralized VRRP

In older data centers, Layer 2 (L2) Virtual LANs (VLANs) stretched up to a central pair of gateway routers running Virtual Router Redundancy Protocol (VRRP). Consider two servers in the same rack—`192.168.10.10` in VLAN 10 and `192.168.20.20` in VLAN 20—trying to talk to each other. Under a centralized gateway, every packet had to climb all the way to the core VRRP router, get routed from VLAN 10 to VLAN 20, and travel right back down to the same rack ("tromboning"), wasting uplink bandwidth and doubling latency.

EVPN fabrics eliminate tromboning with a **distributed anycast gateway** (Request for Comments (RFC) 9135 §4.1). Every leaf hosting subnet `192.168.10.0/24` configures the exact same gateway Internet Protocol (IP) address (`192.168.10.1/24`) and the exact same virtual Media Access Control (MAC) address on an **Integrated Routing and Bridging (`irb0`)** interface. Every server always routes at its directly attached leaf, cutting east-west inter-subnet traffic down to the shortest possible path across the fabric.

Distributed anycast gateways also make live virtual machine migration seamless. If a workload moves from `leaf1` to another leaf hosting `vlan10`, its operating system keeps sending packets to the cached default gateway MAC (`00:00:5e:00:01:01`). Because the new leaf owns that exact same IP and virtual MAC locally, it routes the very first packet without waiting for the host's Address Resolution Protocol (ARP) cache to expire.

### The two faces of an IRB interface

An `irb0` subinterface is a logical router port that bridges two worlds inside a single leaf. Its **Layer 2 face** plugs into a **MAC Virtual Routing and Forwarding (MAC-VRF)** bridge domain (`vlan10`), where local server frames and ARP requests arrive. Whenever a frame enters `vlan10` with destination MAC equal to the anycast gateway MAC, the leaf intercepts it and hands it up to Layer 3 instead of bridging it.

Its **Layer 3 (L3) face** plugs into a tenant **IP Virtual Routing and Forwarding (IP-VRF)** routing table (built in the next lab), where the leaf performs a longest-prefix IP lookup and decrements the Time to Live (TTL). `irb0.10` reports oper state `up` with only its Layer 2 face attached, but both faces must be attached before it begins answering ARP requests for `192.168.10.1`.

Enabling `anycast-gw` on SR Linux assigns a deterministic virtual MAC (`00:00:5e:00:01:01` by default, derived from `virtual-router-id 1` using the VRRP virtual MAC range in RFC 9568 §7.3) so every leaf hosting `irb0.10` generates the identical MAC automatically. RFC 9135 §4.1 recommends this option, one shared anycast MAC on every leaf, partly because it needs no **Default Gateway Extended Community** (RFC 7432 §7.8): that community is for the other option, where each leaf keeps its own gateway MAC and the MACs are aliased to the shared gateway IP. Either way, a leaf must never treat the shared gateway MAC as a remote host that keeps moving between leaves.

Marking the IPv4 address itself with `anycast-gw true` is equally important. It tells SR Linux that `192.168.10.1/24` is a distributed gateway present on every leaf hosting `vlan10`, so each leaf answers ARP for `192.168.10.1` locally and suppresses advertising `192.168.10.1/32` as a movable host Route Type 2 across the overlay.

```show
title: The same gateway MAC on two leaves is not a MAC move
text: Simulated. Imagine leaf2 also hosted vlan10 with irb0.10; in this lab it hosts vlan20 only.
simulate:
  - caption: leaf1 owns the gateway MAC 00:00:5e:00:01:01 on its irb0.10, and any Type 2 route that carries it reaches leaf2.
    send: [{path: [leaf1, spine1, leaf2], label: "type 2 · gw MAC", color: "#1c7ed6"}]
  - caption: leaf2 owns the very same MAC on its own irb. Treated as an ordinary host it would look like a host moving between leaves, raising MAC Mobility sequence numbers forever. A shared gateway MAC is the leaf's own local address, so it is kept out of MAC mobility.
    ports: {leaf2:e1-1: {text: no mobility alarm, tone: ok}}
```

Trace how `h1` (`192.168.10.10`) will use `irb0.10` once the Layer 3 side is attached. When `h1` sends a packet to `192.168.20.20`, its kernel sees the destination lies outside `192.168.10.0/24`, looks up its default gateway `192.168.10.1`, and builds an Ethernet frame addressed to `00:00:5e:00:01:01`. `leaf1` receives that frame in `mac-vrf vlan10`, recognizes its own anycast gateway MAC, strips the Layer 2 header, decrements the IP Time to Live (TTL), and hands the IP packet through `irb0.10` into `tenant-a`'s routing table—routing at the very first switch rather than tromboning across the fabric.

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

### Reading the `show` output in this lab

When you run `show interface irb0.10 detail` on `leaf1`, check these fields:

| Field | Meaning |
|---|---|
| `Network-instance` | The network-instances that hold `irb0.10`: after Task 1 only `vlan10`, the `mac-vrf`; after the next lab `vlan10, tenant-a` |
| `Oper state` | `up` as soon as the subinterface is configured, but it answers no ARP until an `ip-vrf` holds it too |
| `IPv4 addr` | `192.168.10.1/24 (static, None, anycast)`: configured by hand, and marked as an anycast gateway address |
| `Virtual Router Id` | `1`, the default; it becomes the last byte of the MAC below |
| `Anycast GW MAC` | The shared virtual MAC (`00:00:5E:00:01:01`) that `h1` will learn via ARP |
| `Anycast GW MAC Origin` | `vrid-auto-derived`: built from the virtual router ID rather than typed in |
| `Traffic statistics` `Packets` | Packets the IRB itself received (`Rx`) and sent (`Tx`); `0 0` after Task 1 even while `h1` is asking for its gateway |

<details class="deeper"><summary>Going deeper: the anycast gateway's MAC, ARP and IPv6</summary>

**Where the MAC comes from.** RFC 9568 §7.3 reserves two blocks for virtual routers: `00:00:5e:00:01:XX` for IPv4 and `00:00:5e:00:02:XX` for IPv6, where `XX` is the virtual router ID (1–255). An anycast gateway borrows the format without running Virtual Router Redundancy Protocol (VRRP) itself: no VRRP packets are sent, every leaf is "master" at once. Using a dedicated, well-known MAC rather than each leaf's own hardware MAC is what makes a migrating host's ARP cache stay correct.

**ARP, step by step.** `h1` broadcasts "who has 192.168.10.1, tell 192.168.10.10". `leaf1` receives it on its access port, sees the target is its own gateway address, and replies directly with `00:00:5e:00:01:01`. `h1` caches the answer (typically for tens of seconds on Linux, much longer on some systems) and sends every off-subnet packet to that MAC. SR Linux answers ARP for an address marked `anycast-gw` from the local leaf; the request doesn't need a remote leaf's help, so it makes no difference whether it is also flooded.

**IPv6 works the same way with Neighbor Discovery.** The gateway answers Neighbor Solicitations for its IPv6 address with the gateway MAC, and can send Router Advertisements so hosts learn it as their default router. SR Linux uses one `anycast-gw-mac` for both IPv4 and IPv6 rather than a separate `00:00:5e:00:02:XX` address; RFC 9135 §4.1 allows that range when an implementation derives the MAC for IPv6 on its own. As long as every leaf sends the same addresses, a moved host never notices a change.

**What can go wrong.** If two leaves serving the same subnet disagree on the virtual MAC (a different virtual router ID, or one leaf using its hardware MAC), a migrated host keeps sending to the old MAC, which its new leaf doesn't own: the frame is bridged as unknown unicast instead of routed, and the move breaks until the host's ARP entry expires.

</details>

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
show interface irb0.10 detail
```

### What happened

`irb0.10` exists and carries `192.168.10.1/24` with `anycast-gw true`, yet it cannot route packets until its Layer 3 side is attached to an `ip-vrf`. Until both halves (`mac-vrf` and `ip-vrf`) are bound, `h1` still cannot ping `192.168.10.1`.

**What we measured after Task 1.** `show interface irb0.10 detail` on `leaf1` reads `Network-instance: vlan10`, `Oper state: up`, `Virtual Router Id: 1`, `Anycast GW MAC: 00:00:5E:00:01:01` with origin `vrid-auto-derived`. Then `ping -c 3 192.168.10.1` on `h1` lost all three packets. A capture on `h1`'s `eth1` shows why: three ARP requests one second apart, `aa:c1:ab:87:e9:50 > ff:ff:ff:ff:ff:ff ... Request who-has 192.168.10.1 tell 192.168.10.10`, and no reply. `ip neigh` on `h1` then shows `192.168.10.1 dev eth1 FAILED`. On `leaf1` the IRB's packet counters stayed at `0` received, `0` sent: the requests were flooded in `vlan10` but never handed to `irb0.10`. And `vlan10`'s MAC table (`show network-instance vlan10 bridge-table mac-table all`) holds only `h1`'s MAC, learnt on `ethernet-1/3.0`; its `Total Irb anycast Macs` line reads `0`. The gateway MAC isn't in the bridge table yet, so no frame can be addressed to it.

**A look ahead.** To see the difference, we added the next lab's three commands on `leaf1` (an `ip-vrf` `tenant-a` holding `irb0.10`) and took them out again afterwards. At once the MAC table gained two entries pointing at `irb-interface`: `00:00:5E:00:01:01` (type `irb-interface-anycast`, `Total Irb anycast Macs: 1`) and the IRB's own MAC `1A:13:02:FF:00:41` (type `irb-interface`). `h1`'s next ARP request got a reply, sent with source MAC `00:00:5e:00:01:01`, both pings succeeded, `h1`'s entry became `lladdr 00:00:5e:00:01:01 REACHABLE`, and the IRB counted `2` packets each way. The reply, as captured on `h1`:

```figure
type: header
title: "leaf1's ARP reply to h1, inside an Ethernet frame from 00:00:5e:00:01:01 to aa:c1:ab:87:e9:50"
note: "Layout from RFC 826."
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

The request was 42 bytes as `h1` sent it (14-byte Ethernet header plus the 28-byte ARP message); the reply is 60 bytes because `leaf1` padded it with 18 zero bytes: Ethernet's data field must be at least 46 bytes long (RFC 894). The same capture sees `h1`'s own request without any padding.

```show
title: h1 asking for its gateway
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

<details class="deeper"><summary>Going deeper: auto-generated anycast gateway MAC</summary>

In SR Linux, enabling `anycast-gw` without an explicit MAC auto-generates `00:00:5e:00:01:01` (`virtual-router-id 1`, using the VRRP virtual MAC range from RFC 9568). Every leaf hosting the same IRB subinterface derives the identical MAC automatically, fulfilling RFC 9135 §4.1's requirement for a shared anycast gateway MAC so hosts never see a gateway MAC change during live migration.

</details>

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

- Live output from this lab (SR Linux 25.10.1): `show interface irb0.10 detail`, `vlan10`'s MAC table, `ip neigh` and an ARP capture on `h1` after Task 1, and again with the next lab's `ip-vrf` added for a moment
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826): ARP packet format and the reply (the figure)
- [RFC 894](https://www.rfc-editor.org/rfc/rfc894): the 46-byte minimum Ethernet data field and its zero padding
- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135#section-4): Distributed anycast gateway and virtual MAC design
- [RFC 9568 §7.3](https://www.rfc-editor.org/rfc/rfc9568#section-7.3): VRRP virtual MAC address format (`00:00:5e:00:01:<VRID>`)
- [Nokia SR Linux 25.10 EVPN IRB Configuration Guide](https://documentation.nokia.com/srlinux/): `irb0` and `anycast-gw` configuration
- [RFC 7432 §10.1](https://www.rfc-editor.org/rfc/rfc7432#section-10.1): BGP MPLS-Based Ethernet VPN
- [RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135#section-4.1): Integrated Routing and Bridging in Ethernet VPN (EVPN)
- [RFC 7432 §7.8](https://www.rfc-editor.org/rfc/rfc7432#section-7.8): BGP MPLS-Based Ethernet VPN, Default Gateway extended community
- [Nokia SR Linux 24.7 EVPN-VXLAN Guide, EVPN for VXLAN tunnels (Layer 3), anycast gateway](https://documentation.nokia.com/srlinux/24-7/books/evpn-guide/evpn-vxlan-tunnels-layer-3.html): `anycast-gw` MAC auto-derived from `virtual-router-id` (default 1) and used for both IPv4 and IPv6
