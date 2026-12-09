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

In `show tunnel-interface vxlan1 vxlan-interface brief` (columns as SR Linux 25.10 prints them):

| Column | Meaning |
|---|---|
| `Tunnel Interface` | The tunnel container, `vxlan1`. One tunnel interface holds many VXLAN subinterfaces, one per bridge domain or IP-VRF. |
| `VxLAN Interface` | The subinterface itself, `vxlan1.10`: the name you bind into `tenant-a`. The `.10` is only an index; the VNI is set separately. |
| `Type` | `bridged` (Layer 2, joins a MAC-VRF) or `routed` (Layer 3, joins an IP-VRF, used in the Integrated Routing and Bridging (IRB) labs) |
| `Ingress VNI` | The 24-bit VNI (`10010`) matched on incoming VXLAN packets to deliver them into `tenant-a` |
| `Egress source-ip` | The outer source address of everything this subinterface sends: the `system0` loopback, `10.255.0.11/32` on `leaf1` |

The `Summary` under it counts **vxlan-destinations**: remote VTEPs this leaf can send to, split into `unicast` (known MACs behind a VTEP), `multicast` (the flood list for broadcast and unknown frames), `es` and `ip` (multihoming and routed VNIs, later modules). In this lab every count stays `0`.

`show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination` lists the flood list itself. An empty table (`0 multicast-destinations`) means no remote VTEPs have been discovered, because BGP EVPN is not attached to `tenant-a` yet.

`show network-instance tenant-a bridge-table mac-table all` is the MAC-VRF's MAC table. Its `Type` column says where an entry came from: `learnt` (seen as a source MAC on a local port), `evpn` (from a BGP EVPN route, next lab), `static`, `irb` and others, and `Aging` is the idle time in seconds after which a `learnt` entry is removed.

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

(Statistics shortened.) `source-ip use-system-ipv4-address` is the default you didn't set: the outer source is the `system0` address, the same address the EVPN sessions run from, so the next hop in `leaf1`'s EVPN routes and the source of its VXLAN packets will match. `oper-state up` is what this lab's checks read. `multicast-limit` caps the flood list at `768` remote VTEPs, and `current-usage 0` is the empty flood list from the other angle.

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

The same capture on `leaf1`'s uplink `e1-1` with filter `udp port 4789` caught nothing at all. `h1` never gets an answer (`ip neigh` on `h1` shows `192.168.10.20 FAILED`), so it never sends a single ping: the 100% loss is the Address Resolution Protocol (ARP) failing, not the Internet Control Message Protocol (ICMP) echo. The broadcast did reach `tenant-a`, though. `leaf1` learnt `h1`'s MAC from it:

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

(Columns narrowed, other totals cut.) The MAC-VRF is a working switch: it learnt `h1`'s source MAC on `ethernet-1/3.0` with the default `300`-second ageing, exactly as a classic bridge does. `Total Evpn Macs 0` is the other half: nothing has been learnt from the fabric. Your MAC address and timestamps will differ.

```show
title: "Task 1 on leaf1, step by step"
text: Simulated, Task 1. Values from this lab's outputs; the MAC address is per deploy.
tables:
  "leaf1: vxlan1 summary":
    columns: [item, value]
    rows:
      - [vxlan interfaces, "0"]
      - [vxlan-destinations, "0"]
  "leaf1: tenant-a MAC table":
    columns: [MAC, destination, type]
    rows: []
simulate:
  - caption: "Before Task 1 leaf1 has no MAC-VRF and no tunnel interface: show network-instance summary lists only default and mgmt."
  - caption: "Task 1 creates vxlan1.10 (bridged, ingress VNI 10010) and puts it and ethernet-1/3.0 into mac-vrf tenant-a. Its egress source defaults to the system address, 10.255.0.11."
    tables: {"leaf1: vxlan1 summary": {set: [[vxlan interfaces, "1 · vxlan1.10 · VNI 10010"]]}}
    ports: {leaf1:e1-3: {text: tenant-a, tone: info}}
  - caption: "h1 broadcasts an ARP request for 192.168.10.20. leaf1 learns h1's source MAC on ethernet-1/3.0, type learnt, ageing 300 s."
    send:
      - {from: h1, to: leaf1, label: "ARP who-has .20", color: "#e8590c", pdu: {proto: ARP Request, Sender IP: 192.168.10.10, Target IP: 192.168.10.20, Destination MAC: "ff:ff:ff:ff:ff:ff"}, tag: [Target IP]}
    tables: {"leaf1: tenant-a MAC table": {set: [["AA:C1:AB:28:D4:39", ethernet-1/3.0, learnt]]}}
  - caption: "A broadcast is flooded to every other port of the MAC-VRF. vxlan1.10 is the only one, and its flood list is empty (0 vxlan-destinations), so no VXLAN packet leaves: a capture on e1-1 stays silent."
    send:
      - {from: leaf1, to: spine1, label: "VXLAN copy", color: "#1c7ed6", drop: "flood list empty"}
  - caption: "h1 asks twice more, one second apart, then gives up: ip neigh shows 192.168.10.20 FAILED and no echo request is ever sent."
    send:
      - {from: h1, to: leaf1, label: "ARP who-has .20", color: "#e8590c", drop: "no answer"}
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

Both leaves now have local virtual switches (`tenant-a`) with an operational VXLAN interface (`vxlan1.10`, VNI `10010`), yet `h1` still cannot reach `h2`. The data plane is complete, the address book is empty: `leaf1` has no idea that `10.255.0.12` (`leaf2`) also hosts VNI `10010`, because `tenant-a` is not wired into BGP EVPN yet. The broadcast entered `tenant-a`, taught it `h1`'s MAC, and had nowhere else to go.

This split is the whole point of EVPN. A plain VXLAN tunnel, as RFC 7348 §4.1–§4.2 describes it, sends broadcasts to an IP multicast group per VNI and learns which VTEP has which MAC from the outer source address of arriving packets; that needs multicast routing in the underlay and learns by flood-and-learn, like a classic switch. EVPN replaces both with BGP: the next lab adds Route Type 3 to build the flood list, and lab 4 adds Route Type 2 so known MACs are reached without flooding.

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
- [RFC 7348 §7](https://www.rfc-editor.org/rfc/rfc7348#section-7): Virtual eXtensible Local Area Network (VXLAN) security considerations
- [RFC 7348 §4.1–§4.2](https://www.rfc-editor.org/rfc/rfc7348#section-4.1): flood-and-learn VXLAN without EVPN: source-address learning, broadcast mapped to IP multicast (What happened)
- Live output from this lab (SR Linux 25.10): `vxlan-interface brief` columns, the `use-system-ipv4-address` default, `multicast-limit 768`, the `learnt` entry with ageing 300, and the ARP capture on `leaf1`
