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

### Reading the `show` output in this lab

In `show tunnel-interface vxlan1 vxlan-interface brief`:

| Column | Meaning |
|---|---|
| `Name` | Tunnel subinterface (`vxlan1.10`) |
| `Type` | `bridged` (Layer 2 MAC-VRF tunnel) vs `routed` (Layer 3 Internet Protocol (IP)-VRF tunnel, used later) |
| `Ingress VNI` | The 24-bit VNI (`10010`) matched on incoming VXLAN packets to deliver them into `tenant-a` |
| `Oper State` | `up` once bound to an enabled `network-instance` |

In `show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination`, an empty table confirms no remote VTEPs have been discovered yet because Border Gateway Protocol (BGP) EVPN is not attached to `tenant-a` yet.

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
