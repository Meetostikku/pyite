# VXLAN tunnels, VNIs, and the MAC-VRF

## Scenario

Your Internal Border Gateway Protocol Ethernet Virtual Private Network (iBGP EVPN) overlay sessions are now established between both leaves and both spine Route Reflectors, but neither leaf has any tenant Local Area Network (LAN) bridge domain or tunnel interface yet. In this lab you build the Virtual Extensible LAN (VXLAN) data-plane interface on each VXLAN Tunnel Endpoint (VTEP), assign VXLAN Network Identifier (VNI) `10010`, and attach each host port to a tenant Media Access Control Virtual Routing and Forwarding (MAC-VRF) bridge domain.

On FRR the data plane belongs to the Linux kernel, so this lab is built in each leaf's Linux shell, not in `vtysh`.

| Node | Role | VTEP address (`lo`) | Host port | Tenant VNI |
|------|------|---------------------|-----------|------------|
| `leaf1` | Leaf / VTEP | `10.255.0.11/32` | `eth3` → `h1` (`192.168.10.10/24`) | `10010` (`tenant-a`, bridge `br10`) |
| `leaf2` | Leaf / VTEP | `10.255.0.12/32` | `eth3` → `h2` (`192.168.10.20/24`) | `10010` (`tenant-a`, bridge `br10`) |

## Concepts for this lab

Your loopback iBGP EVPN overlay control plane is up (`dc-reading-vxlan-evpn-l2` covers the full VXLAN and EVPN Layer 2 architecture). Here you build the **VXLAN data plane** and the **MAC-VRF** virtual switch on each leaf.

### VXLAN encapsulation and header fields

Classic Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual LAN (VLAN) tags are only 12 bits wide (4,094 segments) and stop at the first Layer 3 (L3) router. **VXLAN** (Request for Comments (RFC) 7348 §5) removes both limits by wrapping the original Layer 2 (L2) Ethernet frame inside **50 bytes** of outer headers: 14 bytes of outer Ethernet, 20 bytes of outer Internet Protocol version 4 (IPv4), 8 bytes of outer User Datagram Protocol (UDP), and an 8-byte VXLAN header.

The outer IP header is addressed from the ingress VTEP loopback (`10.255.0.11`) to the egress VTEP loopback (`10.255.0.12`), so spines route it like any normal unicast packet. The outer UDP header uses fixed destination port **`4789`** and a **dynamic source port** computed by hashing the inner frame's headers (RFC 7348 §5). Varying the outer UDP source port is what lets spines and hardware switches spread tunnels across Equal-Cost Multi-Path (ECMP) links: without it, every server flow between `leaf1` and `leaf2` would share the same outer 5-tuple and pin to a single path.

Inside the 8-byte VXLAN header sit 1 byte of flags (bit 4 from Most Significant Bit (MSB), value `0x08`, is the **`I` flag** set to `1` to mark a valid VNI), 3 reserved zero bytes, the **24-bit VNI** (up to 16.7 million isolated segments; here `10010`), and 1 trailing reserved zero byte.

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

### MTU: why the servers stay at 1,500 bytes and the fabric runs jumbo

Encapsulation adds 50 bytes, and VXLAN must never fragment. A server sending a full 1,500-byte frame produces a 1,550-byte packet on the fabric, so the fabric links need a Maximum Transmission Unit (MTU) of at least 1,550; production fabrics run 9,000+ bytes. In this lab every fabric link is at `9500`, and the servers' `eth1` is set to the standard `1500`.

The VXLAN device has an MTU of its own (`1500` by default), and a Linux bridge forwards a frame to a port only if it fits that port's MTU. If a server sent jumbo frames into a VXLAN segment, the bridge would silently drop every large frame at the `vxlan10010` port: a ping works, but a Transmission Control Protocol (TCP) transfer stalls. So the access port and the server stay at `1500`, matching the VXLAN device.

### The MAC-VRF building blocks on FRR and Linux

A **MAC-VRF** (RFC 7432 §6) is a virtual Layer 2 switch dedicated to one tenant, keeping its MAC address table and broadcast domain completely isolated from every other tenant on the same physical leaf. FRR doesn't forward packets itself; the Linux kernel does, and FRR's `zebra` daemon watches the kernel's devices and tables and tells `bgpd` what it finds. A MAC-VRF on FRR is therefore three Linux devices:

- A **bridge** (`br10`): the virtual switch. It has its own MAC table (the Forwarding Database (FDB), `bridge fdb show`) and floods broadcast, unknown-unicast and multicast (BUM) frames to its ports. One bridge per tenant segment keeps tenants apart.
- The **access port** (`eth3`), added to the bridge with `ip link set eth3 master br10`. A bridge port has no IP address: frames from `h1` are switched, not routed.
- A **VXLAN device** (`vxlan10010`), also a bridge port. `id 10010` is the VNI it stamps on frames it sends and accepts on packets it receives; `local 10.255.0.11` is the outer source address (the VTEP, which must be the address BGP advertises as next hop); `dstport 4789` is the standard UDP port.

Two settings hand MAC learning to EVPN. `nolearning` on the VXLAN device and `bridge link set dev vxlan10010 learning off` stop the kernel learning remote MACs from arriving packets (flood-and-learn); `zebra` installs remote MACs from BGP EVPN routes instead. `addrgenmode none` stops the kernel giving the bridge and the VXLAN port IPv6 link-local addresses they don't need.

`zebra` links the pieces itself: a VXLAN device whose master is a bridge makes that bridge the VNI's bridge domain. Nothing ties the VNI to EVPN yet—that is `advertise-all-vni` in the next lab—so without EVPN the bridge can switch between local ports but knows no remote VTEPs.

### Reading the `show` output in this lab

`ip -d link show vxlan10010` (`-d` for details) prints the VXLAN settings on its third line:

| Field | Meaning |
|---|---|
| `mtu 1500` | Largest inner frame the device sends (see above) |
| `master br10` | The bridge this VXLAN port belongs to |
| `vxlan id 10010` | The VNI |
| `local 10.255.0.11` | Outer source IP: this leaf's VTEP address |
| `dstport 4789` | Outer UDP destination port |
| `nolearning` | No data-plane learning of remote MACs |
| `bridge_slave ... learning off ... flood on` | As a bridge port: no MAC learning, but BUM frames are flooded to it (head-end replication, next lab) |

`bridge link` lists every bridge port with its MTU, master bridge and Spanning Tree state (`forwarding`). `bridge fdb show dev vxlan10010` lists the VXLAN port's forwarding entries: a remote MAC with `dst <VTEP>`, or the all-zeros MAC `00:00:00:00:00:00` whose `dst` entries are the flood list. In `vtysh`, `show interface vxlan10010` shows what `zebra` knows about the device (`VTEP IP`, `VxLAN Id`, `Master interface`), and `show evpn vni` lists the VNIs EVPN is using.

## Before you start

- `dc-evpn-vxlan-l2-evpn-overlay-frr`: the loopback iBGP EVPN overlay control plane.
- `switching-mac-learning`: how a bridge learns MAC addresses into its FDB.

## How VXLAN wraps Ethernet inside UDP

Every frame leaving `h1` toward a remote leaf gets wrapped in this 50-byte envelope before crossing the spines:

```mermaid
block-beta
  columns 5
  OE["Outer Eth<br/>14 B"] OI["Outer IP<br/>20 B<br/>VTEP→VTEP"] OU["Outer UDP<br/>8 B<br/>dst 4789"] VX["VXLAN<br/>8 B<br/>VNI 10010"] IN["Inner L2 Frame<br/>h1→h2 + payload"]
```

**Predict.** Once you bridge `eth3` and `vxlan10010` together in `br10` on both leaves (before turning on EVPN for the VNI), can `h1` ping `h2` yet? Why or why not?

**Task 1.** On both `leaf1` and `leaf2`, in the Linux shell, create bridge `br10` and VXLAN device `vxlan10010` (VNI `10010`, `local` = the leaf's loopback, UDP port `4789`, no learning), and make `vxlan10010` and the access port `eth3` ports of `br10`.

```bash on:leaf1
ip link add br10 type bridge
ip link set br10 addrgenmode none
ip link add vxlan10010 type vxlan id 10010 local 10.255.0.11 dstport 4789 nolearning
ip link set vxlan10010 master br10 addrgenmode none
bridge link set dev vxlan10010 learning off
ip link set eth3 mtu 1500
ip link set eth3 master br10
ip link set vxlan10010 up
ip link set br10 up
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

```bash on:leaf2
ip link add br10 type bridge
ip link set br10 addrgenmode none
ip link add vxlan10010 type vxlan id 10010 local 10.255.0.12 dstport 4789 nolearning
ip link set vxlan10010 master br10 addrgenmode none
bridge link set dev vxlan10010 learning off
ip link set eth3 mtu 1500
ip link set eth3 master br10
ip link set vxlan10010 up
ip link set br10 up
```

Verify the VXLAN device and the bridge ports on `leaf1`:

```bash on:leaf1
ip -d link show vxlan10010
bridge link
bridge fdb show dev vxlan10010
```

```text
9: vxlan10010: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue master br10 state UNKNOWN mode DEFAULT group default qlen 1000
    link/ether 32:4b:82:d2:df:51 brd ff:ff:ff:ff:ff:ff promiscuity 1 allmulti 1 minmtu 68 maxmtu 65535
    vxlan id 10010 local 10.255.0.11 srcport 0 0 dstport 4789 ttl auto ageing 300 nolearning
    bridge_slave state forwarding priority 32 cost 100 hairpin off guard off root_block off fastleave off learning off flood on ...

23593: eth3@if23592: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br10 state forwarding priority 32 cost 2
9: vxlan10010: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br10 state forwarding priority 32 cost 100
```

`bridge fdb show dev vxlan10010` prints only the bridge's own permanent entries: there is no `00:00:00:00:00:00 dst ...` line, so the VXLAN port has nowhere to send a flooded frame. `state UNKNOWN` on a VXLAN device is normal: a tunnel has no carrier to report, so the kernel shows `UNKNOWN`; the `UP,LOWER_UP` flags are what count.

Now ask FRR what it sees:

```on:leaf1
show interface vxlan10010
show evpn vni
```

```text
Interface vxlan10010 is up, line protocol is up
  ...
  Interface Type Vxlan
  Interface Slave Type Bridge
 VTEP IP: 10.255.0.11  VxLAN Id 10010 Access VLAN Id 1

  Master interface: br10
```

`zebra` found the device, its VNI, its VTEP address and its bridge. `show evpn vni` prints nothing at all: no VNI is in use by EVPN yet. Try `ping -c 2 -W 1 192.168.10.20` on `h1`: 100% loss.

### What happened

Both leaves now have a local virtual switch (`br10`, the `tenant-a` MAC-VRF) with an operational VXLAN port (`vxlan10010`, VNI `10010`), yet `h1` still cannot reach `h2`. `h1`'s Address Resolution Protocol (ARP) request is a broadcast; `br10` floods it to `vxlan10010`, and the VXLAN device drops it because its flood list is empty. `leaf1` has no idea that `10.255.0.12` (`leaf2`) also hosts VNI `10010`, because EVPN isn't turned on for the VNI yet.

<details class="deeper"><summary>Going deeper: one bridge per VNI vs one VLAN-aware bridge, and the source IP</summary>

This lab uses the simplest Linux layout: one traditional bridge per VNI, one VXLAN device per VNI. Larger FRR deployments often use one **VLAN-aware bridge** with VLAN filtering and a single VXLAN device in "external" mode (`ip link add vxlan0 type vxlan external vnifilter`), mapping each VLAN to a VNI with `bridge vlan add ... tunnel_info id 10010`. That scales to thousands of VNIs without thousands of devices; `zebra` supports both.

The `local` address on the VXLAN device is the outer source IP, and FRR advertises it as the EVPN next hop (`zebra` reports it as `VTEP IP`). It must be an address the other VTEPs can reach through the underlay: the loopback advertised in lab 1 of this module's underlay series. Other platforms derive it from a source interface (Arista `vxlan source-interface Loopback0`, Nokia SR Linux the system loopback).

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-vxlan-mac-vrf-frr
```

## Security lens

- VXLAN carries no built-in authentication or encryption: any device that can send UDP port 4789 packets to a leaf's VTEP loopback can inject frames directly into another tenant's VNI.
- Notice it: `ip -s link show vxlan10010` shows receive counters rising when no remote VTEP should be sending, or `bridge fdb show dev vxlan10010` shows an unknown `dst`.
- Stop it: block UDP port 4789 from host-facing subnets with underlay access lists so only authorized leaf loopbacks can talk to VTEP addresses, and encrypt VXLAN over untrusted links with IP Security (IPsec) or MAC Security (MACsec).

## Further consideration

1. Why does VXLAN vary the outer UDP source port per inner flow instead of using a fixed source port like `4789`?
2. What happens to 1500-byte server frames if a fabric's underlay links are left at an MTU of 1500 bytes after enabling VXLAN? And what happens if the servers send 9000-byte frames into this lab's `vxlan10010`?
3. Why must the VXLAN device's `local` address be the loopback and not the `eth1` link address?

## Reference

- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): VXLAN frame format, UDP port 4789, 24-bit VNI, and outer UDP source-port entropy hashing
- [RFC 7432 §6](https://www.rfc-editor.org/rfc/rfc7432#section-6): MAC-VRF definition in BGP EVPN
- [FRR EVPN documentation](https://docs.frrouting.org/en/latest/evpn.html): how `zebra` discovers VXLAN devices and bridges
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html) and [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): Linux VXLAN device and bridge options
