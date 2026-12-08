# VXLAN tunnels, VNIs, and the MAC-VRF

## Scenario

Your Internal Border Gateway Protocol Ethernet Virtual Private Network (iBGP EVPN) overlay sessions are now established between both leaves and both spine Route Reflectors, but neither leaf has any tenant Local Area Network (LAN) bridge domain or tunnel interface yet. In this lab you build the Virtual Extensible LAN (VXLAN) data-plane interface on each VXLAN Tunnel Endpoint (VTEP), assign VXLAN Network Identifier (VNI) `10010`, and attach each host port to a tenant Media Access Control Virtual Routing and Forwarding (MAC-VRF) bridge domain.

| Node | Role | VTEP address (`system0`) | Host port | Tenant VNI |
|------|------|---------------------|-----------|------------|
| `leaf1` | Leaf / VTEP | `10.255.0.11/32` | `e1-3` → `h1` (`192.168.10.10/24`) | `10010` (`tenant-a`) |
| `leaf2` | Leaf / VTEP | `10.255.0.12/32` | `e1-3` → `h2` (`192.168.10.20/24`) | `10010` (`tenant-a`) |

## Concepts for this lab

Your loopback iBGP EVPN overlay control plane is up (`dc-reading-vxlan-evpn-l2` covers the full VXLAN and EVPN Layer 2 architecture). Here you build the **VXLAN data plane** and the **MAC-VRF** virtual switch on each leaf.

### VXLAN encapsulation and header fields

Classic Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual LAN (VLAN) tags are only 12 bits wide (4,094 segments) and stop at the first Layer 3 (L3) router. **VXLAN** (Request for Comments (RFC) 7348 §5) removes both limits by wrapping the original Layer 2 (L2) Ethernet frame inside **50 bytes** of outer headers: 14 bytes of outer Ethernet, 20 bytes of outer Internet Protocol version 4 (IPv4), 8 bytes of outer User Datagram Protocol (UDP), and an 8-byte VXLAN header.

The outer IP header is addressed from the ingress VTEP loopback (`10.255.0.11`) to the egress VTEP loopback (`10.255.0.12`), so spines route it like any normal unicast packet. The outer UDP header uses fixed destination port **`4789`** and a **dynamic source port** computed by hashing the inner frame's headers (RFC 7348 §5). Varying the outer UDP source port is essential for Equal-Cost Multi-Path (ECMP): without it, every server flow between `leaf1` and `leaf2` would share the same outer 5-tuple and pin to a single spine.

Inside the 8-byte VXLAN header sit 1 byte of flags (bit 4 from Most Significant Bit (MSB), value `0x08`, is the **`I` flag** set to `1` to mark a valid VNI), 3 reserved zero bytes, the **24-bit VNI** (up to 16.7 million isolated segments; here `10010`), and 1 trailing reserved zero byte. Because encapsulation adds 50 bytes, production fabrics raise underlay Maximum Transmission Unit (MTU) to 9,000+ bytes so standard 1,500-byte server frames never fragment.

This fabric does the same. On SR Linux each port has an `mtu`, and each routed subinterface has its own `ip-mtu`, the largest IP packet it sends (`1500` unless you set it). The base configs raise `ip-mtu` on every leaf–spine subinterface to `9214`, inside the ports' default `mtu` of `9232`, while the servers' `eth1` stays at the standard `1500`. A full 1,500-byte packet from `h1` leaves `leaf1` as a 1,550-byte outer packet and fits easily. Read both values on `leaf1`:

```on:leaf1
info from state interface ethernet-1/1 mtu
info from state interface ethernet-1/1 subinterface 0 ip-mtu
```

```text
    mtu 9232
    ip-mtu 9214
```

If the fabric subinterfaces were left at `ip-mtu 1500`, a ping would still cross the fabric, but full-size frames from the servers would be dropped and a Transmission Control Protocol (TCP) transfer between `h1` and `h2` would stall.

```show
title: One frame wrapped, routed and unwrapped
text: Simulated, as it will work at the end of this series. The outer header is shown as a label.
simplifies: ARP and the EVPN routes that tell leaf1 where h2 is come in the next labs and are assumed done here.
simulate:
  - caption: h1 (192.168.10.10) sends an Ethernet frame with destination MAC h2's. ethernet-1/3.0 on leaf1 places it in mac-vrf tenant-a.
    send: [{from: h1, to: leaf1, label: "frame · dst MAC h2", color: "#e8590c"}]
  - caption: leaf1 bridges it to vxlan1.10, which adds 50 bytes of headers, outer source address 10.255.0.11, destination 10.255.0.12, UDP destination port 4789, VNI 10010.
    send: [{from: leaf1, to: spine1, label: "VXLAN · VNI 10010", color: "#1c7ed6"}]
    ports: {leaf1:e1-3: {text: tenant-a, tone: info}}
  - caption: spine1 routes on the outer destination address only.
    send: [{from: spine1, to: leaf2, label: "outer dst 10.255.0.12", color: "#1c7ed6"}]
  - caption: leaf2 matches ingress VNI 10010 on vxlan1.10, so the frame belongs to its tenant-a, and bridges it out ethernet-1/3.0 to h2.
    send: [{from: leaf2, to: h2, label: "frame · dst MAC h2", color: "#e8590c"}]
    ports: {leaf2:e1-3: {text: tenant-a, tone: info}}
```

```figure
type: header
title: VXLAN header (RFC 7348 §5), carrying VNI 10010
fields:
  - {name: Reserved flags, short: R, bits: 4, about: "Reserved flag bits, sent as zero"}
  - {name: I flag, short: I, bits: 1, value: 1, about: "Set to 1 when the VNI field is valid"}
  - {name: Reserved flag bits, short: R, bits: 3, about: "Reserved flag bits, sent as zero"}
  - {name: Reserved, bits: 24, about: "Reserved, sent as zero"}
  - {name: VXLAN Network Identifier, short: VNI, bits: 24, value: 10010, highlight: true, about: "Which Layer 2 segment the inner frame belongs to"}
  - {name: Reserved bits, short: R, bits: 8, about: "Reserved, sent as zero"}
```

### The MAC-VRF building blocks on SR Linux

A **MAC-VRF** (RFC 7432 §6) is a virtual Layer 2 switch dedicated to one tenant, keeping its MAC address table and broadcast domain completely isolated from every other tenant on the same physical leaf. On SR Linux, you assemble it from three pieces bound together inside a `network-instance` of `type mac-vrf` (`tenant-a`): a `bridged` host-facing access subinterface (`ethernet-1/3.0`) connecting the server, and a `bridged` VXLAN tunnel subinterface (`vxlan1.10`, ingress VNI `10010`) that encapsulates outbound frames and decapsulates inbound VXLAN packets matching VNI `10010`. Without Border Gateway Protocol (BGP) EVPN attached, the MAC-VRF can bridge local ports, but it has no knowledge of remote VTEPs.

```show
title: After Task 1, the frame has nowhere to go
text: Simulated. Both MAC-VRFs exist, but tenant-a is not yet bound to BGP EVPN.
tables:
  "leaf1: tenant-a flood list (multicast-destinations)":
    columns: [VTEP]
    rows: []
start:
  ports: {leaf1:e1-3: {text: tenant-a, tone: info}, leaf2:e1-3: {text: tenant-a, tone: info}}
simulate:
  - caption: h1 ARPs for 192.168.10.20. The broadcast enters tenant-a on leaf1, which floods it to every port in the MAC-VRF.
    send: [{from: h1, to: leaf1, label: "ARP request · bcast", color: "#e8590c"}]
  - caption: The only other port is vxlan1.10, and its flood list is empty, leaf1 knows no VTEP that has VNI 10010. The broadcast dies on leaf1 and h2 never hears it.
    send: [{from: leaf1, to: spine1, label: "ARP copy", color: "#e8590c", drop: "no remote VTEPs"}]
  - caption: The next lab attaches BGP EVPN to tenant-a. Type 3 routes will fill this flood list.
```

### Reading the `show` output in this lab

In `show tunnel-interface vxlan1 vxlan-interface brief`:

| Column | Meaning |
|---|---|
| `Name` | Tunnel subinterface (`vxlan1.10`) |
| `Type` | `bridged` (Layer 2 MAC-VRF tunnel) vs `routed` (Layer 3 Internet Protocol (IP)-VRF tunnel, used later) |
| `Ingress VNI` | The 24-bit VNI (`10010`) matched on incoming VXLAN packets to deliver them into `tenant-a` |
| `Oper State` | `up` once bound to an enabled `network-instance` |

In `show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination`, an empty table confirms no remote VTEPs have been discovered yet because Border Gateway Protocol (BGP) EVPN is not attached to `tenant-a` yet.

<details class="deeper"><summary>Going deeper: what a VTEP does with each packet, step by step</summary>

**Sending (encapsulation).** A frame arrives on the access port and is switched in the MAC-VRF like in any bridge. If the destination MAC is known behind a remote VTEP, the frame is sent out `vxlan1.10` to that one VTEP. If it is broadcast, multicast or unknown, it is flooded: one copy per VTEP on the flood list (which is empty in this lab). For each copy the VTEP builds the outer headers: VXLAN with the VNI, UDP to port 4789 with a source port hashed from the inner frame, IP from its own loopback to the remote VTEP, and an outer Ethernet header for the next hop toward the spine.

**Receiving (decapsulation).** A packet is only treated as VXLAN if its outer destination address is this VTEP's own address and its UDP destination port is 4789. The VTEP then checks the `I` flag, reads the VNI and looks it up: a VNI with no local MAC-VRF is dropped. The inner frame is switched inside the matching MAC-VRF, and its source MAC is *not* learned from the data plane in an EVPN fabric; locations come from BGP.

**The MAC table.** On SR Linux the MAC-VRF's bridge table is shown with `show network-instance tenant-a bridge-table mac-table all`: local MACs appear as `learnt` with an age, remote ones (from the next labs) as `evpn`. Local entries age out after 300 seconds of silence by default.

**The security catch.** VXLAN has no authentication (RFC 7348 §7). Anyone who can deliver a UDP packet to port 4789 on a leaf's loopback, with a VNI that exists, can inject a frame into that tenant's network. Fabrics protect the underlay instead: the loopbacks aren't reachable from servers or from outside, and border devices filter UDP 4789.

</details>

## Before you start

- `dc-evpn-vxlan-l2-evpn-overlay`: the loopback iBGP EVPN overlay control plane.

## How VXLAN wraps Ethernet inside UDP

Every frame leaving `h1` toward a remote leaf gets wrapped in this 50-byte envelope before crossing the spines:

```mermaid
block-beta
  columns 5
  OE["Outer Eth<br/>14 B"] OI["Outer IP<br/>20 B<br/>VTEP→VTEP"] OU["Outer UDP<br/>8 B<br/>dst 4789"] VX["VXLAN<br/>8 B<br/>VNI 10010"] IN["Inner L2 Frame<br/>h1→h2 + payload"]
```

**Predict.** Once you bind `ethernet-1/3.0` and `vxlan1.10` into `mac-vrf tenant-a` on both leaves (before wiring BGP EVPN into `tenant-a`), can `h1` ping `h2` yet? Why or why not?

**Task 1.** On both `leaf1` and `leaf2`, create `vxlan1.10` (type `bridged`, ingress VNI `10010`), configure `ethernet-1/3.0` as an untagged bridged access interface, and bind both into `mac-vrf` network instance `tenant-a`.

```on:leaf1
enter candidate
set / tunnel-interface vxlan1 vxlan-interface 10 type bridged
set / tunnel-interface vxlan1 vxlan-interface 10 ingress vni 10010
set / interface ethernet-1/3 vlan-tagging false
set / interface ethernet-1/3 subinterface 0 type bridged
set / interface ethernet-1/3 subinterface 0 admin-state enable
set / network-instance tenant-a type mac-vrf
set / network-instance tenant-a admin-state enable
set / network-instance tenant-a interface ethernet-1/3.0
set / network-instance tenant-a vxlan-interface vxlan1.10
commit now
```

```vendors
eos:
  cmd: |
    interface Vxlan1
     vxlan source-interface Loopback0
     vxlan udp-port 4789
     vxlan vlan 10 vni 10010
  doc: https://www.arista.com/en/um-eos/eos-virtual-extensible-lans-vxlans
```

```on:leaf2
enter candidate
set / tunnel-interface vxlan1 vxlan-interface 10 type bridged
set / tunnel-interface vxlan1 vxlan-interface 10 ingress vni 10010
set / interface ethernet-1/3 vlan-tagging false
set / interface ethernet-1/3 subinterface 0 type bridged
set / interface ethernet-1/3 subinterface 0 admin-state enable
set / network-instance tenant-a type mac-vrf
set / network-instance tenant-a admin-state enable
set / network-instance tenant-a interface ethernet-1/3.0
set / network-instance tenant-a vxlan-interface vxlan1.10
commit now
```

Verify the tunnel interface is `up` on `leaf1` and confirm `tenant-a` has no remote VTEP flood entries yet:

```on:leaf1
show tunnel-interface vxlan1 vxlan-interface brief
show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination
```

### What happened

Both leaves now have local virtual switches (`tenant-a`) with an operational VXLAN interface (`vxlan1.10`, VNI `10010`), yet `h1` still cannot reach `h2`. `leaf1` has no idea that `10.255.0.12` (`leaf2`) also hosts VNI `10010`, because `tenant-a` is not wired into BGP EVPN yet.

<details class="deeper"><summary>Going deeper: VXLAN header bits, MTU overhead, and source IP</summary>

The 8-byte VXLAN header carries 1 byte of flags (bit 4 from MSB, value `0x08`, is the `I` flag, always `1` to signal a valid VNI), 3 reserved zero bytes, the 24-bit VNI, and 1 trailing reserved zero byte. Adding 14 (outer Ethernet) + 20 (outer Internet Protocol version 4 (IPv4)) + 8 (UDP) + 8 (VXLAN) = **50 bytes** of overhead, which is why production data center underlays raise fabric Maximum Transmission Unit (MTU) to 9000+ bytes so standard 1500-byte server frames never fragment.

On SR Linux, `vxlan-interface` defaults its `egress source-ip` to `use-system-ipv4-address` (`10.255.0.11` on `leaf1`), matching the BGP EVPN next hop automatically when `evpn-overlay` peers from `system0.0`.

</details>

```quiz
question: "After Task 1, h1 pings h2 and it fails. Why?"
choices:
  - text: "tenant-a isn't bound to BGP EVPN yet, so leaf1 has no remote VTEP to send the ARP to"
    correct: true
    why: "The flood list is empty until type 3 routes arrive, so h1's ARP broadcast never leaves leaf1."
  - text: "The VNIs differ on the two leaves"
    why: "Both leaves use ingress VNI 10010; the problem is that leaf1 doesn't know leaf2 exists in that VNI."
  - text: "The spines don't know VNI 10010"
    why: "Spines never need to know VNIs; they route the outer IP packet."
```

```quiz
question: "On leaf2, which setting decides that an arriving VXLAN packet belongs to tenant-a?"
choices:
  - text: "The ingress VNI 10010 on vxlan1.10, which is bound into tenant-a"
    correct: true
    why: "leaf2 reads the VNI from the VXLAN header and delivers the frame into the MAC-VRF whose tunnel subinterface expects that VNI."
  - text: "The outer source IP address 10.255.0.11"
    why: "The outer source says which VTEP sent it, not which tenant; one VTEP carries many VNIs."
  - text: "The inner destination MAC"
    why: "The MAC is looked up inside the MAC-VRF, after the VNI has picked which MAC-VRF to use."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-vxlan-mac-vrf
```

## Security lens

- VXLAN carries no built-in authentication or encryption: any device that can send UDP port 4789 packets to a leaf's VTEP loopback can inject frames directly into another tenant's VNI.
- Notice it: `show tunnel-interface vxlan1 vxlan-interface` shows unexpected ingress packets or unknown source VTEPs on `vxlan1.10`.
- Stop it: block UDP port 4789 from host-facing subnets with underlay access lists so only authorized leaf loopbacks can talk to VTEP addresses, and encrypt VXLAN over untrusted links with IP Security (IPsec) or MAC Security (MACsec).

## Further consideration

1. Why does VXLAN vary the outer UDP source port per inner flow instead of using a fixed source port like `4789`?
2. What happens to 1500-byte server frames if a fabric's underlay links are left at an MTU of 1500 bytes after enabling VXLAN?

## Reference

- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): VXLAN frame format, UDP port 4789, 24-bit VNI, and outer UDP source-port entropy hashing
- [RFC 7432 §6](https://www.rfc-editor.org/rfc/rfc7432#section-6): MAC-VRF definition in BGP EVPN
- [Nokia SR Linux 25.10 VXLAN Configuration Guide](https://documentation.nokia.com/srlinux/): `tunnel-interface vxlan1` and `mac-vrf` configuration
- [RFC 7348 §7](https://www.rfc-editor.org/rfc/rfc7348#section-7): Virtual eXtensible Local Area Network (VXLAN)
