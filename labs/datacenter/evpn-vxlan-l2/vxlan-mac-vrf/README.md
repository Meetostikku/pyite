# VXLAN tunnels, VNIs, and the MAC-VRF

## Before you start

- `dc-evpn-vxlan-l2-evpn-overlay`: the loopback Internal Border Gateway Protocol Ethernet Virtual Private Network (iBGP EVPN) overlay control plane.
- From switching: how a bridge learns Media Access Control (MAC) addresses from arriving frames and floods what it doesn't know, access ports, and virtual Local Area Network (LAN) tags.

## Scenario

Your iBGP EVPN overlay sessions are now established between both leaves and both spine Route Reflectors. But neither leaf has a tenant Local Area Network (LAN) bridge domain or a tunnel interface yet. In this lab you build three things on each leaf:

- the Virtual Extensible LAN (VXLAN) data-plane interface that makes the leaf a VXLAN Tunnel Endpoint (VTEP),
- VXLAN Network Identifier (VNI) `10010` on it,
- a tenant Media Access Control Virtual Routing and Forwarding (MAC-VRF) bridge domain, with the host port attached.

| Node | Role | VTEP address (`system0`) | Host port | Tenant VNI |
|------|------|---------------------|-----------|------------|
| `leaf1` | Leaf / VTEP | `10.255.0.11/32` | `e1-3` → `h1` (`192.168.10.10/24`) | `10010` (`tenant-a`) |
| `leaf2` | Leaf / VTEP | `10.255.0.12/32` | `e1-3` → `h2` (`192.168.10.20/24`) | `10010` (`tenant-a`) |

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

The outer UDP header uses the fixed destination port **`4789`**. Its **source port is dynamic**: a hash of the inner frame's headers (RFC 7348 §5). That varying source port is what makes Equal-Cost Multi-Path (ECMP) work. Without it, every server flow between `leaf1` and `leaf2` would share the same outer 5-tuple (source and destination address, protocol, source and destination port) and stick to a single spine.

The RFC gives that same reason for the hash, and recommends keeping the result between 49152 and 65535 ([RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5)). There is a limit to what it buys. The same inner headers always give the same port, so one flow stays on one path, and a single large transfer can't use both spines at once. On SR Linux, flooded frames aren't spread by flow at all: all copies for one VTEP take one uplink ([Nokia VXLAN guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html)).

The outer headers only get the packet to the right leaf. One question is left when it arrives: which tenant's network does this frame belong to? The 8-byte VXLAN header exists to answer it. It holds four fields, in this order:

- 1 byte of flags. Bit 4 from the Most Significant Bit (MSB), value `0x08`, is the **`I` flag**. It is set to `1` to mark a valid VNI.
- 3 reserved bytes, all zero.
- The **24-bit VNI**, here `10010`. That allows up to 16.7 million isolated segments.
- 1 more reserved byte, zero.

So two tenants can use the same MAC address without trouble. The VNI sets the scope of the inner frame, and traffic in different VNIs never crosses over ([RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4)).

**What it costs.** Every packet grows by 50 bytes. Troubleshooting gets a second layer of addresses: a capture on a spine shows leaf loopbacks first, and the servers' own addresses only inside the VXLAN payload. And the header has no field that proves who sent it, which the Security lens comes back to.

Encapsulation adds 50 bytes, so the underlay needs a larger Maximum Transmission Unit (MTU) than the servers. The RFC forbids a VTEP to fragment VXLAN packets. A router on the way may do it, but the receiving VTEP is allowed to discard the pieces silently. So the RFC recommends an MTU across the physical network that fits the larger packets ([RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3)). Raising the fabric to 9,000 bytes or more leaves room to spare, and standard 1,500-byte server frames always pass whole.

This fabric does the same. On SR Linux each port has an `mtu`. Each routed subinterface also has its own `ip-mtu`, the largest IP packet it sends (`1500` unless you set it). The base configs raise `ip-mtu` on every leaf–spine subinterface to `9214`, inside the ports' default `mtu` of `9232`. The servers' `eth1` stays at the standard `1500`. A full 1,500-byte packet from `h1` leaves `leaf1` as a 1,550-byte outer packet and fits easily. Read both values on `leaf1`:

```on:leaf1
info from state interface ethernet-1/1 mtu
info from state interface ethernet-1/1 subinterface 0 ip-mtu
```

```text
    mtu 9232
    ip-mtu 9214
```

Suppose the fabric subinterfaces were left at `ip-mtu 1500`. You might expect full-size frames between `h1` and `h2` to be dropped there. Nokia's guide says otherwise. SR Linux doesn't check the IP MTU of VXLAN packets leaving on a fabric subinterface, so one that is too big is still forwarded, and no statistic points it out ([Nokia VXLAN guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html)).

The port's own MTU is the limit that counts: a frame larger than that is dropped ([Nokia MTU guide](https://documentation.nokia.com/srlinux/25-10/books/interfaces/mtu.html)). SR Linux also sets the Don't Fragment flag on the outer header, so no router on the way may split the packet.

A link with too small an MTU is a confusing fault, because small packets still get through: a default ping crosses, while a Transmission Control Protocol (TCP) transfer stalls as soon as it sends full-size packets. (The drop and the Don't Fragment flag are from the documentation. The ping and TCP symptom is this lesson's reasoning from them; the lab doesn't test it.)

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

### The MAC-VRF building blocks on SR Linux

The tunnel keeps tenants apart between leaves. Each leaf must also keep them apart inside itself. If two customers' machines shared one MAC table and happened to have the same address, each would overwrite the other's entry, and frames would go to the wrong customer.

A **MAC-VRF** (RFC 7432 §3) is a virtual Layer 2 switch for one tenant. Its MAC address table and broadcast domain are completely apart from every other tenant on the same physical leaf. On SR Linux you assemble it from three pieces:

- A `network-instance` of `type mac-vrf`, here `tenant-a`. It holds the other two.
- A `bridged` access subinterface facing the server, `ethernet-1/3.0`.
- A `bridged` VXLAN tunnel subinterface, `vxlan1.10`, with ingress VNI `10010`. It wraps outgoing frames, and unwraps arriving VXLAN packets that carry VNI `10010`.

This lab puts one VNI in one MAC-VRF, which RFC 7432 calls the VLAN-based service ([RFC 7432 §6.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-6.1)). The alternative is one instance that holds all of a tenant's VNIs. RFC 8365 weighs the two. With one VNI per instance, a leaf imports only the routes of the VNIs it uses. The price is more identifiers to set per VNI, unless the switch derives them from the VNI itself ([RFC 8365 §5.1.2](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.2)).

Without BGP EVPN attached, the MAC-VRF can bridge between local ports. But it knows nothing about remote VTEPs. Nokia describes VXLAN on SR Linux as tied to EVPN: a VXLAN interface has to be linked to a BGP EVPN instance before destinations can be discovered ([Nokia VXLAN guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html)).

```show
title: After Task 1, the ARP has nowhere to go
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

The first thing to read back is the VNI and the source address, because the other leaf has to agree with both. In `show tunnel-interface vxlan1 vxlan-interface brief` (columns as SR Linux 25.10 prints them):

| Column | Meaning |
|---|---|
| `Tunnel Interface` | The tunnel container, `vxlan1`. One tunnel interface holds many VXLAN subinterfaces, one per bridge domain or IP-VRF. |
| `VxLAN Interface` | The subinterface itself, `vxlan1.10`: the name you bind into `tenant-a`. The `.10` is only an index; the VNI is set separately. |
| `Type` | `bridged` (Layer 2, joins a MAC-VRF) or `routed` (Layer 3, joins an IP-VRF, used in the Integrated Routing and Bridging (IRB) labs) |
| `Ingress VNI` | The 24-bit VNI (`10010`) matched on incoming VXLAN packets to deliver them into `tenant-a` |
| `Egress source-ip` | The outer source address of everything this subinterface sends: the `system0` loopback, `10.255.0.11/32` on `leaf1` |

The `Summary` under it counts **vxlan-destinations**, the remote VTEPs this leaf can send to. They are split four ways:

- `unicast`: known MACs behind a VTEP.
- `multicast`: the flood list for broadcast and unknown frames.
- `es` and `ip`: multihoming and routed VNIs, in later modules.

In this lab every count stays `0`.

`show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination` lists the flood list itself. An empty table (`0 multicast-destinations`) means no remote VTEPs have been discovered, because BGP EVPN is not attached to `tenant-a` yet.

`show network-instance tenant-a bridge-table mac-table all` is the MAC-VRF's MAC table. Its `Type` column says where an entry came from. `learnt` means seen as a source MAC on a local port; `evpn` means from a BGP EVPN route (lab 4); there are also `static`, `irb` and others. `Aging` is the number of seconds left before a `learnt` entry is removed if it isn't seen again; it starts at the 300-second default.

<details class="deeper"><summary>Going deeper: what a VTEP does with each packet, step by step</summary>

**Sending (encapsulation).** A frame arrives on the access port and is switched in the MAC-VRF like in any bridge. If the destination MAC is known behind a remote VTEP, the frame is sent out `vxlan1.10` to that one VTEP. If it is broadcast, multicast or unknown, it is flooded: one copy per VTEP on the flood list (which is empty in this lab).

For each copy the VTEP builds the outer headers: VXLAN with the VNI, UDP to port 4789 with a source port hashed from the inner frame, IP from its own loopback to the remote VTEP, and an outer Ethernet header for the next hop toward the spine.

**Receiving (decapsulation).** SR Linux accepts a VXLAN packet if its outer destination is one of the switch's own loopback addresses, even one it doesn't send from. It then reads the VNI, and the ingress lookup uses it to find the network instance ([Nokia VXLAN guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html)); RFC 7348 §4.1 has the receiving VTEP verify the VNI.

RFC 7348 requires the `I` flag to be 1. SR Linux sends it that way but ignores it on receipt ([Nokia VXLAN guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html)). The inner frame is switched inside the matching MAC-VRF, and in an EVPN fabric the leaves learn MACs from one another through BGP, not from the data plane ([RFC 7432 §4](https://www.rfc-editor.org/rfc/rfc7432.html#section-4)).

**The MAC table.** On SR Linux the MAC-VRF's bridge table is shown with `show network-instance tenant-a bridge-table mac-table all`: local MACs appear as `learnt` with an age, remote ones (from the next labs) as `evpn`. Local entries age out after 300 seconds of silence by default ([Nokia SR Linux Yet Another Next Generation (YANG) data model, srl_nokia-bridge-table-mac-learning, age-time](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bridge-table-mac-learning.yang)).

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

Verify the tunnel subinterface on `leaf1` and confirm `tenant-a` has no remote VTEP flood entries yet:

```on:leaf1
show tunnel-interface vxlan1 vxlan-interface brief
show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination
```

```text
+------------------+-----------------+---------+-------------+------------------+
| Tunnel Interface | VxLAN Interface |  Type   | Ingress VNI | Egress source-ip |
+==================+=================+=========+=============+==================+
| vxlan1           | vxlan1.10       | bridged | 10010       | 10.255.0.11/32   |
+------------------+-----------------+---------+-------------+------------------+
Summary
  1 tunnel-interfaces, 1 vxlan interfaces
  0 vxlan-destinations, 0 unicast, 0 es, 0 multicast, 0 ip
...
Summary
  0 multicast-destinations
```

(Separator lines shortened.) Before Task 1 the same command printed `0 tunnel-interfaces, 0 vxlan interfaces`. Now there is one bridged subinterface with VNI `10010`, and its egress source is `leaf1`'s own loopback, but `0 vxlan-destinations`: `leaf1` knows no other VTEP. The full state of the subinterface says why the source is the loopback, and shows the empty destination lists:

```on:leaf1
info from state tunnel-interface vxlan1 vxlan-interface 10
```

```text
    type bridged
    oper-state up
    ingress {
        vni 10010
    }
    egress {
        source-ip use-system-ipv4-address
    }
    bridge-table {
        ...
        unicast-destinations {
        }
        multicast-destinations {
            multicast-limit {
                maximum-entries 768
                current-usage 0
            }
        }
    }
```

(Statistics shortened.) `source-ip use-system-ipv4-address` is the default you didn't set. You couldn't set another address either: Nokia says the data path supports one source tunnel address for all VXLAN interfaces ([Nokia VXLAN guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html)). The outer source is the `system0` address, the same address the EVPN sessions run from. So the next hop in `leaf1`'s EVPN routes and the source of its VXLAN packets will match.

`oper-state up` is what this lab's checks read. `multicast-limit` caps the flood list; in this lab the cap is `768` remote VTEPs, and Nokia's own example shows 1024 on another platform, so the limit depends on the platform. `current-usage 0` is the empty flood list seen from another angle.

**Try it (the Predict).** Ping `h2` from `h1` and watch both sides of `leaf1`: its host port and its uplink to `spine1`.

```on:h1
ping -c 3 -W 1 192.168.10.20
```

```text
3 packets transmitted, 0 received, 100% packet loss, time 2077ms
```

A capture on `leaf1`'s host port `e1-3` (filter `arp`) shows `h1` asking three times, once a second:

```text
08:41:44.686700 aa:c1:ab:28:d4:39 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Ethernet (len 6), IPv4 (len 4), Request who-has 192.168.10.20 tell 192.168.10.10, length 28
08:41:45.704134 aa:c1:ab:28:d4:39 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Ethernet (len 6), IPv4 (len 4), Request who-has 192.168.10.20 tell 192.168.10.10, length 28
08:41:46.728025 aa:c1:ab:28:d4:39 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Ethernet (len 6), IPv4 (len 4), Request who-has 192.168.10.20 tell 192.168.10.10, length 28
```

The same capture on `leaf1`'s uplink `e1-1`, with filter `udp port 4789`, caught nothing at all. `h1` never gets an answer: `ip neigh` on `h1` shows `192.168.10.20 FAILED`. So it never sends a single ping. The 100% loss is the Address Resolution Protocol (ARP) failing, not the Internet Control Message Protocol (ICMP) echo. The broadcast did reach `tenant-a`, though. `leaf1` learned `h1`'s MAC from it:

```on:leaf1
show network-instance tenant-a bridge-table mac-table all
```

```text
+--------------------+-----------------+------------+-----------------+---------+--------+--------------------------+
|      Address       |   Destination   | Dest Index |      Type       | Active  | Aging  |       Last Update        |
+====================+=================+============+=================+=========+========+==========================+
| AA:C1:AB:28:D4:39  | ethernet-1/3.0  | 6          | learnt          | true    | 300    | 2026-12-08T14:41:25.000Z |
+--------------------+-----------------+------------+-----------------+---------+--------+--------------------------+
Total Learnt Macs              :    1 Total    1 Active
Total Evpn Macs                :    0 Total    0 Active
```

(Columns narrowed, other totals cut.) The MAC-VRF is a working switch: it learned `h1`'s source MAC on `ethernet-1/3.0` with the default `300`-second aging, exactly as a classic bridge does. `Total Evpn Macs 0` is the other half: nothing has been learned from the fabric. Your MAC address and timestamps will differ.

```show
title: "Task 1 on leaf1, step by step"
text: Task 1 on leaf1 in a run of this lab, as leaf1 and h1 printed it.
simplifies: SR Linux's wide tables are narrowed to their first columns and the MAC table's other totals are cut. Your MAC address will differ.
scene: [{type: terminal, id: leaf1, host: "A:leaf1", prompt: "#", from: "dc-evpn-vxlan-l2-vxlan-mac-vrf, leaf1 before and after Task 1"}, {type: terminal, id: h1, host: "root@h1", prompt: "#", from: "dc-evpn-vxlan-l2-vxlan-mac-vrf, h1 after Task 1"}]
simulate:
  - caption: "Before Task 1, leaf1 has no MAC-VRF: the summary lists only default and mgmt."
    run:
      leaf1:
        cmd: show network-instance summary
        out: |
          |   Name     |   Type    | Admin state | Oper state |
          | default    | default   | enable      | up         |
          | mgmt       | ip-vrf    | enable      | up         |
  - caption: "Commit Task 1: vxlan1.10 (bridged, VNI 10010) and ethernet-1/3.0 go into mac-vrf tenant-a. The summary now has a third row."
    run:
      leaf1:
        cmd: show network-instance summary
        out: |
          |   Name     |   Type    | Admin state | Oper state |
          | default    | default   | enable      | up         |
          | mgmt       | ip-vrf    | enable      | up         |
          | tenant-a   | mac-vrf   | enable      | up         |
        hl: {"tenant-a": ok}
  - caption: "The tunnel interface exists, but its flood list is empty: no other VTEP has told leaf1 it wants VNI 10010's broadcasts."
    run:
      leaf1:
        cmd: show tunnel-interface vxlan1 vxlan-interface 10 bridge-table multicast-destinations destination
        out: |
          Show report for vxlan-interface vxlan1.10 multicast destinations (flooding-list)
          Summary
            0 multicast-destinations
        hl: {"0 multicast-destinations": warn}
  - caption: "On h1, a ping to h2 fails. Every ARP request reaches leaf1 and stops there, so h1 never learns h2's MAC: INCOMPLETE."
    run:
      h1:
        cmd: "ping -c 3 -W 1 192.168.10.20; ip neigh"
        out: |
          PING 192.168.10.20 (192.168.10.20) 56(84) bytes of data.
          --- 192.168.10.20 ping statistics ---
          3 packets transmitted, 0 received, 100% packet loss, time 2041ms
          192.168.10.20 dev eth1 INCOMPLETE
        hl: {"100% packet loss": bad, "INCOMPLETE": bad}
  - caption: "Back on leaf1, the MAC-VRF works as a switch: it learned h1's source MAC on ethernet-1/3.0, aging 300 s. Total Evpn Macs is 0: nothing has come from the fabric."
    run:
      leaf1:
        cmd: show network-instance tenant-a bridge-table mac-table all
        out: |
          |      Address       |  Destination   | Type    | Active | Aging |
          | AA:C1:AB:DE:8E:84  | ethernet-1/3.0 | learnt  | true   | 300   |
          Total Learnt Macs              :    1 Total    1 Active
          Total Evpn Macs                :    0 Total    0 Active
        hl: {"ethernet-1/3.0 | learnt": ok, "Total Evpn Macs": warn}
```

```show
title: h1's ARP requests on leaf1's host port
text: Live. Run the ping from h1 while the card is active; the requests reach leaf1 and stop there.
live:
  link: leaf1:e1-3
  filter: arp
  label: ARP who-has 192.168.10.20
  color: "#e8590c"
```

### What happened

Both leaves now have a local virtual switch (`tenant-a`) with a working VXLAN interface (`vxlan1.10`, VNI `10010`). Yet `h1` still cannot reach `h2`. The data plane is complete, but the address book is empty. `leaf1` has no idea that `10.255.0.12` (`leaf2`) also hosts VNI `10010`, because `tenant-a` is not wired into BGP EVPN yet. The broadcast entered `tenant-a`, taught it `h1`'s MAC, and had nowhere else to go.

This split is the whole point of EVPN. Plain VXLAN, as RFC 7348 §4.1–§4.2 describes it, works like a classic switch:

- It sends broadcasts to an IP multicast group per VNI. That needs multicast routing in the underlay.
- It learns which VTEP has which MAC from the outer source address of arriving packets (flood-and-learn).

RFC 7348 never claimed that flooding was the only way. It calls learning from traffic "one type of control scheme", and names others, such as a central directory or an authority that pushes the mappings out to the VTEPs ([RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4)). Flood-and-learn needs no extra protocol between the VTEPs, but it finds a server only by sending traffic everywhere first. EVPN is a scheme of the other kind: each leaf announces what it has. The gain is less flooding. The cost is what you saw in this lab: until the control plane is attached, nothing crosses the fabric at all.

EVPN replaces both with BGP. The next lab adds Route Type 3 to build the flood list. Lab 4 adds Route Type 2, so known MACs are reached without flooding.

<details class="deeper"><summary>Going deeper: VXLAN header bits, MTU overhead, and source IP</summary>

The overhead adds up as 14 (outer Ethernet) + 20 (outer IPv4) + 8 (UDP) + 8 (VXLAN) = **50 bytes**. The header layout and the MTU rule are in Concepts above.

On SR Linux, `vxlan-interface` defaults its `egress source-ip` to `use-system-ipv4-address` (`10.255.0.11` on `leaf1`). That matches the BGP EVPN next hop automatically when `evpn-overlay` peers from `system0.0`.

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

## Summary

- VXLAN wraps a whole Ethernet frame in 50 bytes of outer headers, so a Layer 2 network can cross a routed fabric.
- The outer addresses take the packet to the right leaf, and the 24-bit VNI says which tenant's network the frame belongs to.
- The outer source port is a hash of the inner headers. It lets the fabric spread flows over several paths, while one flow always stays on one path.
- The extra 50 bytes mean the fabric needs a larger MTU than the servers, because a VTEP must not fragment VXLAN packets.
- VXLAN has no authentication, so anyone who can reach a leaf's loopback on its UDP port can inject frames into a tenant's network.
- You built a MAC-VRF on each leaf from a network instance, an access port and a VXLAN interface with VNI 10010. It learned the local host's MAC like any switch.
- The ping still failed, and no VXLAN packet left the leaf. Without EVPN attached, the leaf knows no other VTEP and its flood list is empty.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| VXLAN | Wrapping an Ethernet frame inside UDP and IP so that it can cross a routed network | VXLAN encapsulation and header fields |
| VNI | The 24-bit number that says which tenant's network a frame belongs to | VXLAN encapsulation and header fields |
| VTEP | The leaf's end of the tunnel, which wraps and unwraps frames | VXLAN encapsulation and header fields |
| MAC-VRF | A virtual Layer 2 switch for one tenant, with its own MAC table and broadcast domain | The MAC-VRF building blocks on SR Linux |
| VLAN-based service | One VNI in one MAC-VRF, as in this lab | The MAC-VRF building blocks on SR Linux |
| Ingress VNI | The VNI matched on arriving packets to deliver them into the tenant | Reading the show output in this lab |
| Flood list | The remote VTEPs that get a copy of broadcast and unknown frames | Reading the show output in this lab |
| Flood-and-learn | Finding servers by sending traffic everywhere and noting where the answers come from | What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-vxlan-mac-vrf
```

## Security lens

- VXLAN carries no built-in authentication or encryption: any device that can send UDP port 4789 packets to a leaf's VTEP loopback can inject frames directly into another tenant's VNI.
- Notice it: `show tunnel-interface vxlan1 vxlan-interface` and its sub-commands show the remote VTEPs `vxlan1.10` knows. SR Linux creates these from EVPN routes, so a stranger there means a route you didn't expect. A forged packet adds no entry. Per-VTEP packet counters exist, but are off by default ([Nokia VXLAN guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html)).
- Stop it: block UDP port 4789 from host-facing subnets with underlay access lists, so only authorized leaf loopbacks can talk to VTEP addresses. On the Nokia model this lab emulates, a system filter can drop such packets before they are unwrapped ([Nokia VXLAN guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html)). Encrypt VXLAN over untrusted links with IP Security (IPsec) or MAC Security (MACsec).

## Further consideration

1. Why does VXLAN vary the outer UDP source port per inner flow instead of using a fixed source port like `4789`?
2. What happens to 1500-byte server frames if a fabric's underlay links are left at an MTU of 1500 bytes after enabling VXLAN?

## Background

**Where VXLAN came from.** RFC 7348 appeared in August 2014, with authors from Storvisor, Cumulus Networks, Arista, Broadcom, Cisco, VMware, Intel and Red Hat. It is an Informational document, not an Internet standard: its Abstract says it documents the deployed protocol ([RFC 7348, Abstract and Status of This Memo](https://www.rfc-editor.org/rfc/rfc7348.html)).

## Reference

- [RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html): §5 VXLAN frame format, UDP port 4789, 24-bit VNI, and outer UDP source-port entropy hashing; §4.1–§4.2 flood-and-learn VXLAN without EVPN, source-address learning and broadcast mapped to IP multicast (What happened); §7 security considerations
- [RFC 7348 §1, §3, §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-3): the problems VXLAN set out to solve, its authors, VNI scope and other control schemes; §4.3 no fragmentation by VTEPs, and the MTU recommendation
- [RFC 7432 §3](https://www.rfc-editor.org/rfc/rfc7432.html#section-3): MAC-VRF definition in BGP EVPN; [§4](https://www.rfc-editor.org/rfc/rfc7432.html#section-4): MAC learning between PEs in the control plane; [§6.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-6.1): the VLAN-based service
- [RFC 8365 §5.1.2](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.2): one VNI or several per EVPN instance, and the trade-off
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html): `tunnel-interface vxlan1` and `mac-vrf` configuration
- [Nokia SR Linux 25.10, VPN Services Guide, "VXLAN v4"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/vxlan-v4.html): one source address, accepted destination addresses, the I flag on receipt, MTU checks, the Don't Fragment flag, load balancing, statistics, system filters
- [Nokia SR Linux 25.10, Interfaces Guide, "MTU"](https://documentation.nokia.com/srlinux/25-10/books/interfaces/mtu.html): port MTU and IP MTU, their defaults and what is dropped
- [Nokia SR Linux YANG models v25.10.1, srl_nokia-bridge-table-mac-learning](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bridge-table-mac-learning.yang): the default MAC aging time of 300 seconds
- Live output from this lab (SR Linux 25.10): `vxlan-interface brief` columns, the `use-system-ipv4-address` default, `multicast-limit 768`, the `learnt` entry with aging 300, and the ARP capture on `leaf1`
