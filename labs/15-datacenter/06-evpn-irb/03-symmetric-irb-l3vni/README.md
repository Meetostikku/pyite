# Symmetric IRB, L3 VNI, and the Router's MAC

## Scenario

Both `h1` and `h2` can now ping their local gateways inside `ip-vrf tenant-a`, yet `leaf1` does not host `vlan20` and `leaf2` does not host `vlan10`. To route between the two subnets across Virtual Extensible LAN (VXLAN) without stretching every Virtual LAN (VLAN) to every leaf, both leaves need a shared Layer 3 (L3) transit tunnel. In this lab you bind a routed Layer 3 VXLAN Network Identifier (L3 VNI) `50000` to Internet Protocol Virtual Routing and Forwarding (`ip-vrf`) `tenant-a` and see why symmetric Integrated Routing and Bridging (IRB) relies on each leaf's Media Access Control (MAC) address.

| Node | Local L2 VNI | Shared L3 VNI | IP-VRF |
|------|--------------|---------------|--------|
| `leaf1` | `10010` (`vxlan1.10`) | `50000` (`vxlan1.500`, `routed`) | `tenant-a` |
| `leaf2` | `10020` (`vxlan1.20`) | `50000` (`vxlan1.500`, `routed`) | `tenant-a` |

## Concepts for this lab

Both hosts can now reach their local gateways inside `ip-vrf tenant-a` (`dc-reading-evpn-irb-border` covers the full symmetric IRB architecture). Here you build the **routed L3 VNI** transit tunnel that connects `tenant-a` across leaves.

### Asymmetric vs symmetric IRB

Request for Comments (RFC) 9135 §5 defines two architectures for routing between `vlan10` (on `leaf1`) and `vlan20` (on `leaf2`) over VXLAN. In **asymmetric IRB** ("route-bridge"), the ingress leaf (`leaf1`) performs the only Layer 3 lookup: it routes `h1`'s packet from `vlan10` into `vlan20` locally, rewrites the inner destination MAC to `h2`'s MAC, and bridges the frame across Layer 2 (L2) VNI `10020` to `leaf2`, which simply bridges it out to `h2`. The catch is scale: every leaf must configure *every* tenant VLAN and hold every host MAC and Address Resolution Protocol (ARP) entry in the fabric, even on leaves with zero hosts in that VLAN.

**Symmetric IRB** ("route-route") eliminates that waste by introducing one shared **L3 VNI (`50000`)** per tenant IP-VRF. `leaf1` routes `h1`'s packet inside `ip-vrf tenant-a` into L3 VNI `50000` toward `leaf2`; `leaf2` decapsulates VNI `50000` and routes the packet a second time inside its own `ip-vrf tenant-a` out to `h2` on `vlan20`. `leaf1` never needs `vlan20` or `h2`'s MAC, and `leaf2` never needs `vlan10` or `h1`'s MAC—cutting Media Access Control Virtual Routing and Forwarding (MAC-VRF) and ARP state across large fabrics dramatically.

### Why VXLAN L3 VNI needs the Router's MAC (RMAC)

VXLAN always encapsulates an inner Ethernet frame (RFC 7348 §5), even when carrying routed Layer 3 traffic. When `leaf1` routes a packet from `h1` (`192.168.10.10`) to `h2` (`192.168.20.20`) into **L3 VNI `50000`**, `leaf1` does not know `h2`'s MAC address (because `vlan20` does not exist on `leaf1`), and it cannot use the shared anycast MAC. Instead, each leaf advertises its unique system MAC in Border Gateway Protocol (BGP) via the **Ethernet Virtual Private Network (EVPN) Router's MAC Extended Community** (RFC 9135 §8.1).

On the wire, `leaf1` wraps the packet with outer IP `10.255.0.11 → 10.255.0.12`, outer User Datagram Protocol (UDP) destination port `4789`, VXLAN `VNI 50000`, and an inner Ethernet header whose source MAC is `leaf1`'s **Router's MAC (RMAC)** and whose destination MAC is `leaf2`'s RMAC. When `leaf2` decapsulates VNI `50000`, seeing its own RMAC as the inner destination tells its forwarding plane to perform a Layer 3 IP lookup inside `ip-vrf tenant-a`, rewrite the Ethernet header to `h2`'s MAC, and deliver the packet locally.

Because every VXLAN packet carries a single 24-bit VNI, the egress leaf uses that VNI to choose whether to hand the decapsulated frame to a `bridged` `mac-vrf` (`10010`/`10020`) or a `routed` `ip-vrf` (`50000`). Keeping L3 VNIs in a dedicated numbering range (such as `50000+`) guarantees an L3 VNI never collides with any tenant's L2 VNI.

```figure
type: header
title: Inner Ethernet header (IEEE 802.3) in a symmetric IRB packet, leaf1 to leaf2
fields:
  - {name: Destination MAC, bytes: 6, value: "leaf2 RMAC", highlight: true, about: "Router's MAC (RMAC) of the egress leaf: tells it to route, not bridge"}
  - {name: Source MAC, bytes: 6, value: "leaf1 RMAC", about: "Router's MAC (RMAC) of the ingress leaf"}
  - {name: EtherType, bytes: 2, value: "0x0800", about: "Which protocol follows: 0x0800 is IPv4"}
```

### Reading the `show` output in this lab

In `show tunnel-interface vxlan1 vxlan-interface brief` on `leaf1`, compare the two rows:

| Interface | `Type` | `Ingress VNI` | Bound to |
|---|---|---|---|
| `vxlan1.10` | `bridged` | `10010` | `mac-vrf vlan10` (performs a Layer 2 MAC lookup on decapsulation) |
| `vxlan1.500` | `routed` | `50000` | `ip-vrf tenant-a` (performs a Layer 3 IP lookup on decapsulation) |

## Before you start

- `dc-evpn-irb-tenant-ip-vrf`: isolated Internet Protocol Virtual Routing and Forwarding (`ip-vrf`) `tenant-a` with local gateways up.

## Asymmetric vs symmetric IRB and the Router's MAC

With symmetric IRB, one routed L3 VNI (`50000`) carries all inter-subnet traffic for `tenant-a` between leaves:

```mermaid
flowchart LR
  H1["h1<br/>.10.10"] --> L1["leaf1<br/>route in tenant-a"]
  L1 -->|"VXLAN L3 VNI 50000<br/>inner dst = leaf2 RMAC"| L2["leaf2<br/>route in tenant-a"]
  L2 --> H2["h2<br/>.20.20"]
```

**Predict.** What `type` must `vxlan1.500` use (`bridged` or `routed`) so SR Linux allows attaching it to an `ip-vrf`?

**Task 1.** On both `leaf1` and `leaf2`, create the routed VXLAN interface `vxlan1.500` (`type routed`, ingress VNI `50000`) and attach it to `ip-vrf tenant-a`.

```on:leaf1
enter candidate
set / tunnel-interface vxlan1 vxlan-interface 500 type routed
set / tunnel-interface vxlan1 vxlan-interface 500 ingress vni 50000
set / network-instance tenant-a vxlan-interface vxlan1.500
commit now
```

```vendors
eos:
  cmd: |
    interface Vxlan1
     vxlan vrf tenant-a vni 50000
  doc: https://www.arista.com/en/um-eos/eos-virtual-extensible-lans-vxlans
```

```on:leaf2
enter candidate
set / tunnel-interface vxlan1 vxlan-interface 500 type routed
set / tunnel-interface vxlan1 vxlan-interface 500 ingress vni 50000
set / network-instance tenant-a vxlan-interface vxlan1.500
commit now
```

Confirm both `bridged` (L2 VNI) and `routed` (L3 VNI `50000`) tunnel interfaces appear side by side on `leaf1`:

```on:leaf1
show tunnel-interface vxlan1 vxlan-interface brief
```

### What happened

Each leaf now has a routed VXLAN tunnel endpoint (`vxlan1.500`, L3 VNI `50000`) wired directly into `ip-vrf tenant-a`. Unlike `vxlan1.10`, a `routed` VXLAN interface has no bridge table or MAC-VRF—every packet arriving with VNI `50000` goes straight to IP routing inside `tenant-a`.

<details class="deeper"><summary>Going deeper: how SR Linux derives the Router's MAC</summary>

SR Linux derives the Router's MAC automatically from the chassis/system MAC and attaches it to EVPN routes via the Router's MAC Extended Community (RFC 9135 §8.1). You will see both leaves' RMACs inside the inner Ethernet header in the next lab's VXLAN packet capture.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-irb-symmetric-irb-l3vni
```

## Security lens

- If two tenants are accidentally assigned the same L3 VNI (`50000`), packets encapsulated for one tenant can be decapsulated and routed inside another tenant's IP-VRF (cross-tenant leakage).
- Notice it: `show tunnel-interface vxlan1 vxlan-interface brief` shows duplicate or mismatched `ingress vni` mappings across VRFs.
- Stop it: allocate L3 VNIs from a dedicated range (such as `50000+`) managed by automation, and never reuse an L2 VNI number as an L3 VNI.

## Further consideration

1. With 500 tenants and 2,000 VLANs across 100 leaves, how much MAC-VRF and ARP table state does symmetric IRB save compared to asymmetric IRB, and what extra work does it add at the egress leaf?
2. Why can't `leaf1` just put `h2`'s MAC address in the inner Ethernet header when encapsulating into L3 VNI `50000`?

## Reference

- [RFC 9135 §5 & §8.1](https://www.rfc-editor.org/rfc/rfc9135#section-5): Asymmetric vs symmetric IRB and the EVPN Router's MAC Extended Community
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): VXLAN inner Ethernet frame encapsulation
- [Nokia SR Linux 25.10 EVPN IRB Configuration Guide](https://documentation.nokia.com/srlinux/): Routed `vxlan-interface` configuration
