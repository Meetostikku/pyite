# VXLAN tunnels, VNIs, and the MAC-VRF

## Introduction

**The overlay in brief.** Virtual Extensible LAN (VXLAN) carries a tenant's Ethernet frames between
racks inside Internet Protocol (IP) packets, and Ethernet Virtual Private Network (EVPN) tells each
leaf where every host is. The first lab of this series, `dc-evpn-vxlan-l2-evpn-overlay`, tells
where EVPN came from and brings up its sessions.

**The problem VXLAN solves.** A data center that rents out virtual machines gives each customer a
private network, and the customers may pick the same Virtual LAN (VLAN) numbers and addresses. A
VLAN tag has room for only 4,094 segments, and it stops at the first router. VXLAN carries a
24-bit segment number instead, and crosses the routed fabric inside User Datagram Protocol (UDP)
([Request for Comments (RFC) 7348 §3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3) and
[§5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5)).

**Where VXLAN came from.** RFC 7348 appeared in August 2014, with authors from Storvisor, Cumulus Networks, Arista, Broadcom, Cisco, VMware, Intel and Red Hat. It is an Informational document, not an Internet standard: its Abstract says it documents the deployed protocol ([RFC 7348, Abstract and Status of This Memo](https://www.rfc-editor.org/rfc/rfc7348.html)).

**Where this lab fits.** This is the second of four labs in the EVPN-VXLAN layer 2 series of the
data center module. The EVPN sessions are up; here you build the data plane on each leaf: the
VXLAN interface, its segment number, and the tenant's bridge. Next,
`dc-evpn-vxlan-l2-route-type-3-imet` fills the flood list, and
`dc-evpn-vxlan-l2-route-type-2-forwarding` teaches the leaves where each host is.

## Before you start

- `dc-evpn-vxlan-l2-evpn-overlay-frr`: the loopback Internal Border Gateway Protocol Ethernet Virtual Private Network (iBGP EVPN) overlay control plane.
- `switching-mac-learning`: how a bridge learns Media Access Control (MAC) addresses into its Forwarding Database (FDB).
- From Linux networking: bridges, interfaces that are ports of a bridge, and the difference between the Linux shell and the router's own command line.

## Scenario

Your iBGP EVPN overlay sessions are now established between both leaves and both spine Route Reflectors. But neither leaf has a tenant Local Area Network (LAN) bridge domain or a tunnel interface yet. In this lab you build three things on each leaf:

- the Virtual Extensible LAN (VXLAN) data-plane interface that makes the leaf a VXLAN Tunnel Endpoint (VTEP),
- VXLAN Network Identifier (VNI) `10010` on it,
- a tenant MAC Virtual Routing and Forwarding (MAC-VRF) bridge domain, with the host port attached.

On FRRouting (FRR) the data plane belongs to the Linux kernel. So this lab is built in each leaf's Linux shell, not in `vtysh`.

| Node | Role | VTEP address (`lo`) | Host port | Tenant VNI |
|------|------|---------------------|-----------|------------|
| `leaf1` | Leaf / VTEP | `10.255.0.11/32` | `eth3` → `h1` (`192.168.10.10/24`) | `10010` (`tenant-a`, bridge `br10`) |
| `leaf2` | Leaf / VTEP | `10.255.0.12/32` | `eth3` → `h2` (`192.168.10.20/24`) | `10010` (`tenant-a`, bridge `br10`) |

## Concepts for this lab

Your loopback iBGP EVPN overlay control plane is up (`dc-reading-vxlan-evpn-l2` covers the full VXLAN and EVPN Layer 2 architecture). Here you build the **VXLAN data plane** and the **MAC-VRF** virtual switch on each leaf.

### VXLAN encapsulation and header fields

Picture a data center that rents out virtual machines. One physical server runs many of them, for customers who have never heard of each other. Each customer wants a private LAN, may pick the same Virtual LAN (VLAN) numbers and MAC addresses as the next customer, and may get a machine in any rack.

The authors of VXLAN listed what broke under that load. There were too few VLAN numbers. Different customers' addresses could clash. Spanning Tree blocked links that had been paid for. And every top-of-rack switch had to learn the MAC addresses of virtual machines by the hundred per server ([Request for Comments (RFC) 7348 §3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3)).

Classic Institute of Electrical and Electronics Engineers (IEEE) 802.1Q VLAN tags have two limits. They are only 12 bits wide (4,094 segments), and they stop at the first Layer 3 (L3) router. **VXLAN** removes both (RFC 7348 §3.1 and §4). It wraps the original Layer 2 (L2) Ethernet frame inside **50 bytes** of outer headers:

| Outer header | Bytes |
|---|---|
| Ethernet | 14 |
| Internet Protocol version 4 (IPv4) | 20 |
| User Datagram Protocol (UDP) | 8 |
| VXLAN | 8 |

A tunnel has two ends. The ingress VTEP wraps the frame, and the egress VTEP unwraps it. The outer IP header runs from the ingress VTEP loopback (`10.255.0.11`) to the egress VTEP loopback (`10.255.0.12`). So spines route it like any normal unicast packet.

The outer UDP header uses the fixed destination port **`4789`**. Its **source port is dynamic**: a hash of the inner frame's headers (RFC 7348 §5). That varying source port is what lets spines and hardware switches spread tunnels across Equal-Cost Multi-Path (ECMP) links. Without it, every server flow between `leaf1` and `leaf2` would share the same outer 5-tuple (source and destination address, protocol, source and destination port) and stick to a single path.

The RFC gives that same reason for the hash, and recommends keeping the result between 49152 and 65535 ([RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5)). There is a limit to what it buys. The same inner headers always give the same port, so one flow stays on one path, and a single large transfer can't use both spines at once.

The outer headers only get the packet to the right leaf. One question is left when it arrives: which tenant's network does this frame belong to? The 8-byte VXLAN header exists to answer it. It holds four fields, in this order:

- 1 byte of flags. Bit 4 from the Most Significant Bit (MSB), value `0x08`, is the **`I` flag**. It is set to `1` to mark a valid VNI.
- 3 reserved bytes, all zero.
- The **24-bit VNI**, here `10010`. That allows up to 16.7 million isolated segments.
- 1 more reserved byte, zero.

So two tenants can use the same MAC address without trouble. The VNI sets the scope of the inner frame, and traffic in different VNIs never crosses over ([RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4)).

**What it costs.** Every packet grows by 50 bytes. Troubleshooting gets a second layer of addresses: a capture on a spine shows leaf loopbacks first, and the servers' own addresses only inside the VXLAN payload. And the header has no field that proves who sent it, which the Security lens comes back to.

```show
title: One frame wrapped, routed and unwrapped
text: Simulated, as it will work at the end of this series. The outer header is shown as a label.
simplifies: ARP and the EVPN routes that tell leaf1 where h2 is come in the next labs and are assumed done here.
simulate:
  - caption: h1 (192.168.10.10) sends an Ethernet frame with destination MAC h2's. It arrives on eth3, a port of bridge br10.
    send: [{from: h1, to: leaf1, label: "frame · dst MAC h2", color: "#e8590c"}]
    ports: {leaf1:eth3: {text: br10, tone: info}}
  - caption: br10 forwards it to its other port, vxlan10010, which adds 50 bytes, outer source 10.255.0.11, destination 10.255.0.12, UDP destination port 4789, VNI 10010.
    send: [{from: leaf1, to: spine1, label: "VXLAN · VNI 10010", color: "#1c7ed6"}]
  - caption: spine1 routes on the outer destination address only.
    send: [{from: spine1, to: leaf2, label: "outer dst 10.255.0.12", color: "#1c7ed6"}]
  - caption: leaf2's vxlan10010 accepts VNI 10010, strips the headers and hands the frame to br10, which switches it out eth3 to h2.
    send: [{from: leaf2, to: h2, label: "frame · dst MAC h2", color: "#e8590c"}]
    ports: {leaf2:eth3: {text: br10, tone: info}}
```

```figure
type: header
title: VXLAN header, carrying VNI 10010
note: "Layout from RFC 7348 §5."
fields:
  - {name: Reserved flags, short: R, bits: 4, about: "Reserved flag bits, sent as zero"}
  - {name: I flag, short: I, bits: 1, value: 1, about: "Set to 1 when the VNI field is valid"}
  - {name: Reserved flag bits, short: R, bits: 3, about: "Reserved flag bits, sent as zero"}
  - {name: Reserved, bits: 24, about: "Reserved, sent as zero"}
  - {name: VXLAN Network Identifier, short: VNI, bits: 24, value: 10010, highlight: true, about: "Which Layer 2 segment the inner frame belongs to"}
  - {name: Reserved bits, short: R, bits: 8, about: "Reserved, sent as zero"}
```

### Maximum Transmission Unit (MTU): why the servers stay at 1,500 bytes and the fabric runs jumbo

Encapsulation adds 50 bytes. A server sending a full 1,500-byte packet produces a 1,550-byte packet on the fabric. So the fabric links need an MTU of at least 1,550. The RFC forbids a VTEP to fragment VXLAN packets. A router on the way may do it, but the receiving VTEP is allowed to discard the pieces silently. So the RFC recommends an MTU across the physical network that fits the larger packets ([RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3)). Running the fabric at 9,000 bytes or more leaves room to spare.

In this lab every fabric link is at `9500`, which is the default MTU that containerlab gives its veth links ([containerlab network documentation](https://containerlab.dev/manual/network/)), and the servers' `eth1` is set to the standard `1500`.

The VXLAN device has an MTU of its own (`1500` by default). A Linux bridge forwards a frame to a port only if the frame fits that port's MTU ([Linux 6.12 source, net/bridge/br_forward.c, which calls is_skb_forwardable](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_forward.c)).

Suppose a server sent jumbo frames into a VXLAN segment. The bridge would drop every large frame at the `vxlan10010` port. Small packets such as a default ping would still work, while a Transmission Control Protocol (TCP) transfer stalls (this lesson's reasoning from that rule; the lab doesn't test it). So the access port and the server stay at `1500`, matching the VXLAN device.

```show
title: Where a jumbo frame would die
text: Simulated. What would happen if h1 sent 9,000-byte frames; in this lab h1 stays at 1,500.
start:
  ports: {leaf1:eth1: {text: MTU 9500, tone: ok}}
simulate:
  - caption: A full 1,500-byte frame fits vxlan10010's MTU of 1,500. With 50 bytes added it becomes 1,550 bytes, well inside the fabric's 9,500.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "1500 → 1550 B", color: "#2b8a3e"}]
  - caption: A 9,000-byte frame enters br10, but the bridge only forwards to a port whose MTU it fits. vxlan10010 is 1,500, so the frame is dropped silently inside leaf1.
    send: [{from: h1, to: leaf1, label: "9000 B frame", color: "#e8590c", drop: "too big for vxlan10010"}]
  - caption: A small ping still works, which is what makes this fault confusing. That's why the servers and access ports stay at 1,500.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "ping · 84 B", color: "#2b8a3e"}]
```

### The MAC-VRF building blocks on FRR and Linux

The tunnel keeps tenants apart between leaves. Each leaf must also keep them apart inside itself. If two customers' machines shared one MAC table and happened to have the same address, each would overwrite the other's entry, and frames would go to the wrong customer.

A **MAC-VRF** (RFC 7432 §3) is a virtual Layer 2 switch for one tenant. Its MAC address table and broadcast domain are completely apart from every other tenant on the same physical leaf. FRR doesn't forward packets itself; the Linux kernel does. FRR's `zebra` daemon watches the kernel's devices and tables, and tells `bgpd` what it finds. So a MAC-VRF on FRR is three Linux devices:

- A **bridge** (`br10`): the virtual switch. It has its own MAC table, the FDB (`bridge fdb show`). It floods broadcast, unknown-unicast and multicast (BUM) frames to its ports. One bridge per tenant segment keeps tenants apart.
- The **access port** (`eth3`), added to the bridge with `ip link set eth3 master br10`. A bridge port has no IP address: frames from `h1` are switched, not routed.
- A **VXLAN device** (`vxlan10010`), also a bridge port. Its settings:
  - `id 10010` is the VNI. The device stamps it on frames it sends, and accepts it on packets it receives.
  - `local 10.255.0.11` is the outer source address. This is the VTEP, and it must be the address BGP advertises as next hop.
  - `dstport 4789` is the standard UDP port.

Two settings hand MAC learning to EVPN. `nolearning` on the VXLAN device and `bridge link set dev vxlan10010 learning off` stop the kernel learning remote MACs from arriving packets (flood-and-learn). `zebra` installs remote MACs from BGP EVPN routes instead. A third setting, `addrgenmode none`, stops the kernel giving the bridge and the VXLAN port IPv6 link-local addresses they don't need.

This lab puts one VNI in one MAC-VRF, which RFC 7432 calls the VLAN-based service ([RFC 7432 §6.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-6.1)). The alternative is one instance that holds all of a tenant's VNIs. RFC 8365 weighs the two. With one VNI per instance, a leaf imports only the routes of the VNIs it uses. The price is more identifiers to set per VNI, unless the switch derives them from the VNI itself ([RFC 8365 §5.1.2](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.2)).

The two learning settings look like duplicates, but they belong to two different tables. The bridge learns which *port* a MAC is behind. The VXLAN driver learns which *VTEP* it is behind. Both learn unless told not to, and the FRR documentation says to switch both off on VXLAN interfaces used for EVPN ([FRR EVPN documentation](https://docs.frrouting.org/en/latest/evpn.html)). In the lesson's own reasoning, two sources of truth would otherwise compete: what BGP says, and what the last packet seemed to say.

The UDP port is spelled out for a historical reason. Linux had VXLAN before the Internet Assigned Numbers Authority (IANA) assigned 4789, and it still defaults to its own earlier choice so that old setups keep working ([kernel VXLAN documentation](https://docs.kernel.org/networking/vxlan.html)). That default is 8472 in the driver source. A leaf left on it would send to a port the other leaves don't listen on.

`zebra` finds the pieces itself: FRR learns the system's interface configuration from the kernel over netlink and doesn't manage the interfaces ([FRR EVPN documentation](https://docs.frrouting.org/en/latest/evpn.html)). Nothing ties the VNI to EVPN yet; that is `advertise-all-vni` in the next lab. So without EVPN the bridge can switch between local ports, but it knows no remote VTEPs.

### Reading the `show` output in this lab

No error message will tell you that this leaf's VNI or UDP port differs from the other leaf's. So read the settings back. `ip -d link show vxlan10010` (`-d` for details) prints the VXLAN settings on its third line:

| Field | Meaning |
|---|---|
| `mtu 1500` | Largest inner frame the device sends (see above) |
| `master br10` | The bridge this VXLAN port belongs to |
| `vxlan id 10010` | The VNI |
| `local 10.255.0.11` | Outer source IP: this leaf's VTEP address |
| `dstport 4789` | Outer UDP destination port |
| `nolearning` | No data-plane learning of remote MACs |
| `bridge_slave ... learning off ... flood on` | As a bridge port: no MAC learning, but BUM frames are flooded to it (head-end replication, next lab) |

`bridge link` lists every bridge port with its MTU, master bridge and Spanning Tree state (`forwarding`).

`bridge fdb show dev vxlan10010` lists the VXLAN port's forwarding entries. A remote MAC shows with `dst <VTEP>`. The all-zeros MAC `00:00:00:00:00:00` is special: its `dst` entries are the flood list.

In `vtysh`, `show interface vxlan10010` shows what `zebra` knows about the device (`VTEP IP`, `VxLAN Id`, `Master interface`). `show evpn vni` lists the VNIs EVPN is using.

<details class="deeper"><summary>Going deeper: what a VTEP does with each packet, step by step</summary>

**Sending (encapsulation).** A frame arrives on the access port and is switched in the MAC-VRF like in any bridge. If the destination MAC is known behind a remote VTEP, the frame is sent out `vxlan10010` to that one VTEP. If it is broadcast, multicast or unknown, it is flooded: one copy per VTEP on the flood list (which is empty in this lab).

For each copy the VTEP builds the outer headers: VXLAN with the VNI, UDP to port 4789 with a source port hashed from the inner frame, IP from its own loopback to the remote VTEP, and an outer Ethernet header for the next hop toward the spine.

**Receiving (decapsulation).** A packet reaches the VXLAN driver if it is addressed to the switch itself and its UDP destination port is 4789. The socket isn't tied to the VTEP address, so any address of the leaf will do. The driver checks the `I` flag, reads the VNI and looks it up: a VNI with no local device is dropped.

It also drops packets with unexpected reserved bits set, where RFC 7348 says to ignore them. A comment in the code calls that more robust and a little more secure ([Linux 6.12 driver source](https://github.com/torvalds/linux/blob/v6.12/drivers/net/vxlan/vxlan_core.c); read, not tested here). The inner frame is switched inside the matching MAC-VRF, and in an EVPN fabric the leaves learn MACs from one another through BGP, not from the data plane ([RFC 7432 §4](https://www.rfc-editor.org/rfc/rfc7432.html#section-4)).

**The MAC table.** On Linux the MAC table is the bridge's Forwarding Database: `bridge fdb show br br10` lists local MACs on `eth3` with the kernel's aging (300 seconds by default, per [Linux 6.12 source, include/linux/if_bridge.h](https://github.com/torvalds/linux/blob/v6.12/include/linux/if_bridge.h)) and, once EVPN fills it, remote MACs on `vxlan10010` with a `dst` VTEP address and the flag `extern_learn`, meaning "installed by `zebra`, not learned from traffic".

**The security catch.** VXLAN has no authentication (RFC 7348 §7). Anyone who can deliver a UDP packet to port 4789 on a leaf's loopback, with a VNI that exists, can inject a frame into that tenant's network. On a plain LAN an attacker had to be on the LAN; the RFC says carrying it over IP "significantly extends this attack surface".

It adds no protection of its own and relies on what IP networks already have, such as access lists and IP Security (IPsec). Fabrics can protect the underlay instead: keep the loopbacks unreachable from servers and from outside, and filter UDP 4789 at the border.

</details>

## How VXLAN wraps Ethernet inside UDP

Every frame leaving `h1` toward a remote leaf gets wrapped in this 50-byte envelope before crossing the spines:

```mermaid
block-beta
  columns 5
  OE["Outer Eth<br/>14 B"] OI["Outer IP<br/>20 B<br/>VTEP→VTEP"] OU["Outer UDP<br/>8 B<br/>dst 4789"] VX["VXLAN<br/>8 B<br/>VNI 10010"] IN["Inner L2 Frame<br/>h1→h2 + payload"]
```

**Predict.** Once you bridge `eth3` and `vxlan10010` together in `br10` on both leaves (before turning on EVPN for the VNI), can `h1` ping `h2` yet? Why or why not?

**Task 1.** On both `leaf1` and `leaf2`, in the Linux shell:

1. Create bridge `br10`.
2. Create VXLAN device `vxlan10010`: VNI `10010`, `local` set to the leaf's loopback, UDP port `4789`, no learning.
3. Make `vxlan10010` and the access port `eth3` ports of `br10`.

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
ios-xe:
  cmd: |
    interface nve1
     source-interface loopback0
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-16/configuration_guide/vxlan/b_1716_bgp_evpn_vxlan_9300_cg/configuring_evpn_vxlan_layer_2_overlay_network.html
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
3: vxlan10010: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue master br10 state UNKNOWN mode DEFAULT group default qlen 1000
    link/ether 82:ed:e2:eb:ca:e6 brd ff:ff:ff:ff:ff:ff promiscuity 1 allmulti 1 minmtu 68 maxmtu 65535
    vxlan id 10010 local 10.255.0.11 srcport 0 0 dstport 4789 ttl auto ageing 300 nolearning
    bridge_slave state forwarding priority 32 cost 100 hairpin off guard off root_block off fastleave off learning off flood on ...

17912: eth3@if17913: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br10 state forwarding priority 32 cost 2
3: vxlan10010: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br10 state forwarding priority 32 cost 100
```

`bridge fdb show dev vxlan10010` prints only the bridge's own permanent entries. There is no `00:00:00:00:00:00 dst ...` line, so the VXLAN port has nowhere to send a flooded frame. `state UNKNOWN` on a VXLAN device is normal. The kernel reports `UNKNOWN` for this device; the `UP,LOWER_UP` flags are what count.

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

Both leaves now have a local virtual switch (`br10`, the `tenant-a` MAC-VRF) with a working VXLAN port (`vxlan10010`, VNI `10010`). Yet `h1` still cannot reach `h2`. `h1`'s Address Resolution Protocol (ARP) request is a broadcast. `br10` floods it to `vxlan10010`, and the VXLAN device drops it because its flood list is empty. `leaf1` has no idea that `10.255.0.12` (`leaf2`) also hosts VNI `10010`, because EVPN isn't turned on for the VNI yet.

Plain VXLAN would have got further here. As RFC 7348 §4.1–§4.2 describes it, a VTEP sends broadcasts to an IP multicast group per VNI, and learns which VTEP has which MAC from the outer source address of arriving packets. You turned that learning off, and gave the device no multicast group.

RFC 7348 never claimed that flooding was the only way. It calls learning from traffic "one type of control scheme", and names others, such as a central directory or an authority that pushes the mappings out to the VTEPs ([RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4)). Flood-and-learn needs no extra protocol between the VTEPs, but it finds a server only by sending traffic everywhere first. EVPN is a scheme of the other kind: each leaf announces what it has. The gain is less flooding. The cost is what you saw in this lab: until the control plane is attached, nothing crosses the fabric at all.

```show
title: h1's ARP requests on leaf1's host port
text: Live. Run the ping from h1 while the card is active; the requests reach leaf1 and stop there.
live:
  link: leaf1:eth3
  filter: arp
  label: ARP who-has 192.168.10.20
  color: "#e8590c"
```

```show
title: After Task 1, the ARP has nowhere to go
text: Simulated. br10 exists on both leaves, but EVPN is not on for VNI 10010 yet.
tables:
  "leaf1: vxlan10010 flood list":
    columns: [remote VTEP]
    rows: []
simulate:
  - caption: h1 ARPs for 192.168.10.20. br10 floods the broadcast to every port, including vxlan10010.
    send: [{from: h1, to: leaf1, label: "ARP request · bcast", color: "#e8590c"}]
  - caption: vxlan10010 has no remote VTEPs to send to, so the copy is dropped and h2 never hears it.
    send: [{from: leaf1, to: spine1, label: "ARP copy", color: "#e8590c", drop: "empty flood list"}]
  - caption: Learning is off on vxlan10010, so leaf1 won't learn remote MACs from traffic either. The next lab's advertise-all-vni lets EVPN fill this list.
```

<details class="deeper"><summary>Going deeper: one bridge per VNI vs one VLAN-aware bridge, and the source IP</summary>

This lab uses the simplest Linux layout: one traditional bridge per VNI, and one VXLAN device per VNI. FRR's current documentation recommends Single VXLAN Devices for all EVPN deployments, which means a single **VLAN-aware bridge** with VLAN filtering ([FRR EVPN documentation](https://docs.frrouting.org/en/latest/evpn.html)). It has one VXLAN device in "external" mode (`ip link add vxlan0 type vxlan external vnifilter`), and maps each VLAN to a VNI with `bridge vlan add ... tunnel_info id 10010`. That scales to thousands of VNIs without thousands of devices; `zebra` supports both layouts.

The `local` address on the VXLAN device is the outer source IP. FRR advertises it as the EVPN next hop (`zebra` reports it as `VTEP IP`). It must be an address the other VTEPs can reach through the underlay: the loopback advertised in lab 1 of this module's underlay series. Other platforms derive it from a source interface: Arista uses `vxlan source-interface Loopback0`, and Nokia SR Linux uses the system loopback.

</details>

```quiz
question: "After Task 1, h1 pings h2 and it fails. Why?"
choices:
  - text: "EVPN isn't enabled for VNI 10010, so vxlan10010's flood list is empty and the ARP broadcast is dropped"
    correct: true
    why: "Without Type 3 routes, leaf1 knows no remote VTEP for the VNI, and flood-and-learn is switched off."
  - text: "eth3 needs an IP address"
    why: "eth3 is a bridge port; it switches frames and needs no address."
  - text: "The spines don't know VNI 10010"
    why: "Spines never need VNIs; they route the outer packet."
```

```quiz
question: "Why are `nolearning` and `learning off` set on vxlan10010?"
choices:
  - text: "So the kernel doesn't learn remote MACs from arriving packets; zebra installs them from EVPN routes instead"
    correct: true
    why: "EVPN replaces flood-and-learn with a control plane, so data-plane learning on the tunnel port is turned off."
  - text: "To stop the bridge learning h1's MAC on eth3"
    why: "Learning stays on for the access port; local hosts are still learned from their frames."
  - text: "Because VXLAN devices can't learn MACs"
    why: "They can, which is exactly why it's switched off here."
```

## Summary

- VXLAN wraps a whole Ethernet frame in 50 bytes of outer headers, so a Layer 2 network can cross a routed fabric.
- The outer addresses take the packet to the right leaf, and the 24-bit VNI says which tenant's network the frame belongs to.
- The outer source port is a hash of the inner headers. It lets the fabric spread flows over several paths, while one flow always stays on one path.
- The extra 50 bytes mean the fabric needs a larger MTU than the servers, because a VTEP must not fragment VXLAN packets.
- VXLAN has no authentication, so anyone who can reach a leaf's loopback on its UDP port can inject frames into a tenant's network.
- You built a MAC-VRF on each leaf from three Linux pieces: a bridge, the access port and a VXLAN device with VNI 10010. FRR found them by itself.
- You turned MAC learning off for the tunnel in two places, because the bridge and the VXLAN driver each keep a table of their own.
- The ping still failed. The bridge flooded the ARP request to the VXLAN device, which dropped it because its flood list is empty.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| VXLAN | Wrapping an Ethernet frame inside UDP and IP so that it can cross a routed network | VXLAN encapsulation and header fields |
| VNI | The 24-bit number that says which tenant's network a frame belongs to | VXLAN encapsulation and header fields |
| VTEP | The leaf's end of the tunnel, which wraps and unwraps frames | VXLAN encapsulation and header fields |
| MAC-VRF | A virtual Layer 2 switch for one tenant, with its own MAC table and broadcast domain | The MAC-VRF building blocks on FRR and Linux |
| FDB | The MAC table of a Linux bridge | The MAC-VRF building blocks on FRR and Linux |
| VXLAN device | The Linux interface, also a bridge port, that wraps and unwraps frames for one VNI | The MAC-VRF building blocks on FRR and Linux |
| VLAN-based service | One VNI in one MAC-VRF, as in this lab | The MAC-VRF building blocks on FRR and Linux |
| Flood list | The remote VTEPs that get a copy of flooded frames, stored under the all-zeros MAC | Reading the show output in this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-vxlan-mac-vrf-frr
```

## Security lens

- VXLAN carries no built-in authentication or encryption: any device that can send UDP port 4789 packets to a leaf's VTEP loopback can inject frames directly into another tenant's VNI.
- Notice it: `ip -s link show vxlan10010` shows receive counters rising when no remote VTEP should be sending, or `bridge fdb show dev vxlan10010` shows an unknown `dst`.
- Stop it: block UDP port 4789 from host-facing subnets with underlay access lists, so only authorized leaf loopbacks can talk to VTEP addresses. Cover the leaf's link addresses too, not just the loopback, since the Linux driver accepts VXLAN on any of them. Encrypt VXLAN over untrusted links with IP Security (IPsec) or MAC Security (MACsec).

## Further consideration

1. Why does VXLAN vary the outer UDP source port per inner flow instead of using a fixed source port like `4789`?
2. What happens to 1500-byte server frames if a fabric's underlay links are left at an MTU of 1500 bytes after enabling VXLAN? And what happens if the servers send 9000-byte frames into this lab's `vxlan10010`?
3. Why must the VXLAN device's `local` address be the loopback and not the `eth1` link address?

## Reference

- [RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html): §5 VXLAN frame format, UDP port 4789, 24-bit VNI, and outer UDP source-port entropy hashing; §4.1–§4.2 flood-and-learn VXLAN without EVPN (What happened); §7 security considerations
- [RFC 7348 §1, §3, §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-3): the problems VXLAN set out to solve, its authors, VNI scope and other control schemes; §4.3 no fragmentation by VTEPs, and the MTU recommendation
- [RFC 7432 §3](https://www.rfc-editor.org/rfc/rfc7432.html#section-3): MAC-VRF definition in BGP EVPN; [§4](https://www.rfc-editor.org/rfc/rfc7432.html#section-4): MAC learning between PEs in the control plane; [§6.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-6.1): the VLAN-based service
- [RFC 8365 §5.1.2](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.2): one VNI or several per EVPN instance, and the trade-off
- [FRR EVPN documentation](https://docs.frrouting.org/en/latest/evpn.html): how `zebra` discovers VXLAN devices and bridges, turning off MAC and VTEP learning, and Single VXLAN Devices as the recommended layout
- [containerlab network documentation](https://containerlab.dev/manual/network/): the default veth link MTU of 9500
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html) and [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): Linux VXLAN device and bridge options
- [Linux kernel documentation, "Virtual eXtensible Local Area Networking"](https://docs.kernel.org/networking/vxlan.html): why the default UDP port isn't 4789
- [Linux 6.12 source, drivers/net/vxlan/vxlan_core.c](https://github.com/torvalds/linux/blob/v6.12/drivers/net/vxlan/vxlan_core.c): the 8472 default, the socket, and the flag, reserved-bit and VNI checks on received packets
- [Linux 6.12 source, net/bridge/br_forward.c](https://github.com/torvalds/linux/blob/v6.12/net/bridge/br_forward.c) and [include/linux/if_bridge.h](https://github.com/torvalds/linux/blob/v6.12/include/linux/if_bridge.h): the MTU check when a bridge forwards, and the 300-second default ageing time
