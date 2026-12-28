# Distributed anycast gateways

## Before you start

- `dc-evpn-vxlan-l2-route-type-2-forwarding`: Virtual Extensible LAN (VXLAN) encapsulation, Media Access Control Virtual Routing and Forwarding (MAC-VRF) instances, and Ethernet Virtual Private Network (EVPN) Route Types 2 and 3.
- `switching-inter-vlan-routing`: Integrated Routing and Bridging (IRB) interfaces.
- From the same labs: how a host finds its default gateway with the Address Resolution Protocol (ARP), how a bridge learns MAC addresses, how a router picks the longest matching prefix, and MAC mobility, the way EVPN tracks a host that moves between leaves.

## Scenario

The Clos fabric is up. Its underlay runs External Border Gateway Protocol (eBGP), and its EVPN overlay runs Internal Border Gateway Protocol (iBGP). Tenant A now has two separate subnets on two different leaves:

- `h1` (`192.168.10.10/24`) sits in `mac-vrf vlan10`, on `leaf1` only.
- `h2` (`192.168.20.20/24`) sits in `mac-vrf vlan20`, on `leaf2` only.

Each host already points at a gateway that doesn't exist yet. `h1`'s routing table sends `192.168.0.0/16` via `192.168.10.1`, and `h2`'s sends it via `192.168.20.1`. No leaf owns those addresses. In this lab you create them as distributed anycast gateways on both leaves.

| Node | Local MAC-VRF | Anycast gateway | Host |
|------|---------------|-----------------|------|
| `leaf1` | `vlan10` (Layer 2 (L2) VXLAN Network Identifier (VNI) `10010`) | `irb0.10` `192.168.10.1/24` | `h1` `192.168.10.10/24` |
| `leaf2` | `vlan20` (L2 VNI `10020`) | `irb0.20` `192.168.20.1/24` | `h2` `192.168.20.20/24` |

## Concepts for this lab

This lab teaches everything it uses. For the wider picture (anycast gateways, asymmetric and symmetric IRB, EVPN Route Type 5), read `dc-reading-evpn-irb-border`.

### Why distributed anycast gateways replace centralized VRRP

**The problem.** In older data centers, every Virtual LAN (VLAN) stretched up to one central pair of gateway routers. The pair shared the gateway address with Virtual Router Redundancy Protocol (VRRP). Picture two servers in the same rack: `192.168.10.10` in VLAN 10 and `192.168.20.20` in VLAN 20. Every packet between them climbed to the core router, was routed from VLAN 10 to VLAN 20, and came straight back down to the same rack. This is called "tromboning". It wastes uplink bandwidth and adds delay. For today's large multi-tenant data centers, Request for Comments (RFC) 9135 calls this scheme "very inefficient and sometimes impractical" ([RFC 9135 §1](https://www.rfc-editor.org/rfc/rfc9135.html#section-1)).

**VRRP was built for a different problem.** A host usually knows one default gateway, and it is cut off if that router dies. VRRP removes that single point of failure: several routers share one address, and one of them is active at a time ([RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1)). That is a good answer to failure, but not to distance. One router still handles all the outbound traffic, even when another router is closer to the host ([RFC 7364 §3.7](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.7)).

**The fix.** An EVPN fabric routes at the first switch instead, with a **distributed anycast gateway** (RFC 9135 §4.1). Every leaf that hosts `192.168.10.0/24` gets the same gateway Internet Protocol (IP) address, `192.168.10.1/24`. Every leaf also gives it the same virtual MAC address. Both live on an IRB interface, `irb0`. So every server routes at the leaf it is plugged into, and traffic between subnets takes the shortest path across the fabric.

**What it costs.** The gateway now has to be set up, identically, on every leaf that hosts the subnet. And an address that exists on every leaf can't tell you which leaf answered. When h1 pings its gateway, it only ever tests its own leaf. To test one particular leaf, an operator can give the IRB interface a second address that isn't shared. RFC 9135 describes such addresses for exactly this kind of ping and traceroute work ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)).

**A bonus: machines can move.** Say a virtual machine moves from `leaf1` to another leaf that hosts `vlan10`. Its operating system keeps sending to the gateway MAC it has cached, `00:00:5e:00:01:01`. The new leaf owns that same IP and MAC, so it routes the very first packet. Nothing waits for the host's Address Resolution Protocol (ARP) cache to expire. RFC 9135 lists this as an advantage of sharing the MAC as well as the address ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)).

It only covers traffic *leaving* the machine. Traffic toward it still depends on the fabric learning the new location, which is the job of Route Type 2.

### The two faces of an IRB interface

**Why bridge and route in the same box?** Hosts in one subnet expect plain Ethernet between them, and some also run protocols that aren't IP at all. That traffic can only be bridged, while traffic between subnets has to be routed. RFC 9135 therefore asks each leaf to do both, packet by packet ([RFC 9135 §1](https://www.rfc-editor.org/rfc/rfc9135.html#section-1)). The destination MAC tells the leaf which one a frame needs.

An `irb0` subinterface is a router port inside the leaf. It sits between a bridge and a routing table, and it has two faces:

- Its **Layer 2 face** plugs into a MAC-VRF bridge domain (`vlan10`). Server frames and ARP requests arrive here. When a frame's destination MAC is the anycast gateway MAC, the leaf hands it up to Layer 3 instead of bridging it.
- Its **Layer 3 (L3) face** plugs into a tenant **IP Virtual Routing and Forwarding (IP-VRF)** routing table, which you build in the next lab. Here the leaf does a longest-prefix IP lookup and decrements the Time to Live (TTL).

`irb0.10` reports oper state `up` with only its Layer 2 face attached. But it answers no ARP for `192.168.10.1` until both faces are attached.

**Where the gateway MAC comes from.** Turning on `anycast-gw` gives the IRB a virtual MAC that SR Linux derives for you: `00:00:5e:00:01:01` by default. It is built from `virtual-router-id 1` and the VRRP virtual MAC range in RFC 9568 §7.3. So every leaf that hosts `irb0.10` builds the identical MAC on its own.

Deriving the MAC from the VRRP range has one condition: it must not collide with a MAC the customer already uses ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)). A tenant that runs VRRP itself, with virtual router ID 1, would use this very address. Choosing another ID, the same on every leaf, avoids the clash.

**One shared MAC, or one per leaf.** RFC 9135 §4.1 recommends the design this lab uses: one shared anycast MAC on every leaf. It gives three reasons. One MAC is easy to set up, since the same one can serve every subnet of a tenant on every leaf. A host that moves needn't refresh its ARP entry. And the design needs no **Default Gateway extended community** (RFC 7432 §7.8). That community is for the other design, where each leaf keeps its own gateway MAC and the MACs are aliased to the shared gateway IP.

Either way, the shared gateway MAC should not look like a remote host that keeps moving between leaves (the lesson's own reasoning).

**Mark the address, too.** `anycast-gw true` on the IPv4 address matters just as much. It tells SR Linux that `192.168.10.1/24` is a distributed gateway, present on every leaf that hosts `vlan10`. Each leaf then answers ARP for `192.168.10.1` locally.

Once the gateway works, the leaf still advertises `192.168.10.1/32` across the overlay in a Route Type 2, together with the shared MAC. But Nokia says it sets the static flag on that route ([Nokia SR Linux 25.10, Anycast gateways](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)). In EVPN, a static MAC "cannot move" ([RFC 7432 §7.7](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.7)), so other leaves won't take the gateway for a host that moved. This reasoning is the lesson's own; Nokia doesn't state that purpose. The setting also turns off SR Linux's duplicate-address check for this address, which other leaves hold on purpose (same Nokia page).

```show
title: The same gateway MAC on two leaves is not a MAC move
text: Simulated. Imagine leaf2 also hosted vlan10 with irb0.10; in this lab it hosts vlan20 only.
simulate:
  - caption: leaf1 owns the gateway MAC 00:00:5e:00:01:01 on its irb0.10, and any Type 2 route that carries it reaches leaf2.
    send: [{path: [leaf1, spine1, leaf2], label: "type 2 · gw MAC", color: "#1c7ed6"}]
  - caption: leaf2 owns the very same MAC on its own irb. Treated as an ordinary host it would look like a host moving between leaves, raising MAC Mobility sequence numbers forever. A shared gateway MAC is the leaf's own local address, so it is kept out of MAC mobility.
    ports: {leaf2:e1-1: {text: no mobility alarm, tone: ok}}
```

**Follow one packet.** Here is how `h1` (`192.168.10.10`) will use `irb0.10` once the Layer 3 face is attached:

1. `h1` wants to send to `192.168.20.20`. Its kernel sees that the destination is outside `192.168.10.0/24`, so it uses its gateway, `192.168.10.1`.
2. It builds an Ethernet frame addressed to the gateway MAC, `00:00:5e:00:01:01`.
3. `leaf1` receives the frame in `mac-vrf vlan10` and recognizes its own anycast gateway MAC.
4. `leaf1` strips the Layer 2 header, decrements the TTL, and hands the IP packet through `irb0.10` to `tenant-a`'s routing table.

The packet is routed at the very first switch, with no trombone.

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

**Where the MAC comes from.** RFC 9568 §7.3 reserves two blocks for virtual routers: `00:00:5e:00:01:XX` for IPv4 and `00:00:5e:00:02:XX` for IPv6. `XX` is the virtual router ID (1–255). An anycast gateway borrows the format but doesn't run VRRP itself. No VRRP packets are sent, and every leaf is "master" at once ("active" in the newer wording of RFC 9568). A migrating host's ARP cache stays correct because the MAC is a dedicated, well-known one rather than each leaf's own hardware MAC.

**ARP, step by step.** `h1` broadcasts "who has 192.168.10.1, tell 192.168.10.10". `leaf1` receives it on its access port and sees that the target is its own gateway address. It replies directly with `00:00:5e:00:01:01`. `h1` caches the answer, and sends every off-subnet packet to that MAC.

On Linux, an entry counts as valid for at least a random 15 to 45 seconds by default, then is checked again before reuse ([arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html)). Nokia notes that ARP aging timers on some systems "can be hours long" ([Nokia SR Linux 25.10, host route mobility](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)).

SR Linux answers ARP for an address marked `anycast-gw` from the local leaf. No remote leaf has to help, so it makes no difference whether the request is also flooded.

**IPv6 works the same way, with Neighbor Discovery.** The gateway answers Neighbor Solicitations for its IPv6 address with the gateway MAC. It can also send Router Advertisements, so hosts learn it as their default router. SR Linux uses one `anycast-gw-mac` for both IPv4 and IPv6, not a separate `00:00:5e:00:02:XX` address. That differs from RFC 9135 §4.1, which requires that range when an implementation derives the MAC for IPv6 on its own.

SR Linux supports only one gateway MAC per IRB subinterface ([Nokia SR Linux 25.10, Anycast gateways](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)). As long as every leaf sends the same addresses, a moved host never notices a change.

**What can go wrong.** (This is the lesson's own reasoning, not a tested result.) Two leaves serving the same subnet may disagree on the virtual MAC: a different virtual router ID, or one leaf using its hardware MAC. A migrated host then keeps sending to the old MAC, which its new leaf doesn't own. The frame is bridged as unknown unicast instead of routed, and the move breaks until the host's ARP entry expires.

</details>

## Why every leaf acts as the first-hop router

In this lab you build only half of each gateway. Binding `irb0.10` to `mac-vrf vlan10` completes its Layer 2 face. The Layer 3 face stays unconnected until you create `ip-vrf tenant-a` in the next lab.

```mermaid
flowchart LR
  H1["h1 · 192.168.10.10"] --- M1["mac-vrf vlan10<br/>L2 VNI 10010"]
  M1 --- IRB["irb0.10<br/>192.168.10.1/24<br/>anycast MAC"]
  IRB -.->|"needs ip-vrf (next lab)"| L3["Layer 3 routing"]
```

**Predict.** After Task 1, `irb0.10` has its address and its anycast MAC, but no `ip-vrf` yet. Will the gateway MAC appear in `vlan10`'s MAC table? Will `irb0.10`'s packet counters move while `h1` asks for its gateway?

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

Inspect `irb0.10` on `leaf1`. Look for its derived anycast MAC and its operational state:

```on:leaf1
show interface irb0.10 detail
```

### What happened

`irb0.10` exists and carries `192.168.10.1/24` with `anycast-gw true`. Yet it can't route packets until its Layer 3 face is attached to an `ip-vrf`. Until both halves (`mac-vrf` and `ip-vrf`) are bound, `h1` still can't ping `192.168.10.1`.

**What we measured after Task 1.**

- `show interface irb0.10 detail` on `leaf1` reads `Network-instance: vlan10`, `Oper state: up`, `Virtual Router Id: 1`, and `Anycast GW MAC: 00:00:5E:00:01:01` with origin `vrid-auto-derived`.
- `ping -c 3 192.168.10.1` on `h1` lost all three packets.
- A capture on `h1`'s `eth1` shows why. There were three ARP requests one second apart, `aa:c1:ab:87:e9:50 > ff:ff:ff:ff:ff:ff ... Request who-has 192.168.10.1 tell 192.168.10.10`, and no reply.
- `ip neigh` on `h1` then shows `192.168.10.1 dev eth1 FAILED`.
- On `leaf1`, the IRB's packet counters stayed at `0` received and `0` sent. The requests were flooded in `vlan10` but never handed to `irb0.10`.
- `vlan10`'s MAC table (`show network-instance vlan10 bridge-table mac-table all`) holds only `h1`'s MAC, learned on `ethernet-1/3.0`. Its `Total Irb anycast Macs` line reads `0`.

The gateway MAC isn't in the bridge table yet, so no frame can be addressed to it.

**A look ahead.** To see the difference, we added the next lab's three commands on `leaf1` for a moment: an `ip-vrf` `tenant-a` holding `irb0.10`. Then we took them out again. At once the MAC table gained two entries pointing at `irb-interface`:

- `00:00:5E:00:01:01`, type `irb-interface-anycast` (`Total Irb anycast Macs: 1`)
- the IRB's own MAC `1A:13:02:FF:00:41`, type `irb-interface`

`h1`'s next ARP request got a reply, sent with source MAC `00:00:5e:00:01:01`. Both pings succeeded, `h1`'s entry became `lladdr 00:00:5e:00:01:01 REACHABLE`, and the IRB counted `2` packets each way. Here is the reply, as captured on `h1`:

```figure
type: header
title: "leaf1's ARP reply to h1"
note: "Layout from RFC 826. Sent in an Ethernet frame from 00:00:5e:00:01:01 to aa:c1:ab:87:e9:50."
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

The request was 42 bytes as `h1` sent it: a 14-byte Ethernet header plus the 28-byte ARP message. The reply is 60 bytes, because `leaf1` padded it with 18 zero bytes. Ethernet's data field must be at least 46 bytes long (RFC 894). The same capture sees `h1`'s own request without any padding.

```show
title: Watch h1 talk to its gateway on the leaf1–h1 link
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

## Summary

- A central pair of gateway routers makes traffic between two servers in one rack travel up and back down. A distributed anycast gateway routes it at the first leaf instead.
- Every leaf that hosts a subnet gets the same gateway address and the same virtual MAC, so a host that moves keeps a valid ARP entry.
- The price is that the gateway must be set up identically on every leaf, and a ping to it only ever tests the host's own leaf.
- An IRB interface has two faces: a Layer 2 face in a MAC-VRF and a Layer 3 face in an IP-VRF. The destination MAC decides whether a frame is bridged or routed.
- SR Linux derives the gateway MAC from the virtual router ID, so every leaf builds the same one on its own.
- You created an anycast gateway on each leaf and bound it to its MAC-VRF. The interface came up, but the host's three ARP requests got no answer.
- On SR Linux the gateway answers only once an IP-VRF holds the interface too, which is the next lab.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Distributed anycast gateway | The same gateway IP and MAC address on every leaf that hosts the subnet | Why distributed anycast gateways replace centralized VRRP |
| Tromboning | Traffic between two servers in one rack climbing to a central router and coming straight back | Why distributed anycast gateways replace centralized VRRP |
| Virtual Router Redundancy Protocol (VRRP) | A protocol in which several routers share one gateway address and one of them is active at a time | Why distributed anycast gateways replace centralized VRRP |
| Integrated Routing and Bridging (IRB) interface | A router port inside the leaf, between a bridge and a routing table | The two faces of an IRB interface |
| Layer 2 face | The side of the IRB in the MAC-VRF, where server frames and ARP requests arrive | The two faces of an IRB interface |
| Layer 3 face | The side of the IRB in the IP-VRF, where the leaf looks up the route and lowers the TTL | The two faces of an IRB interface |
| Anycast gateway MAC | The shared virtual MAC of the gateway, built from the virtual router ID | The two faces of an IRB interface |
| Default Gateway extended community | The label for the other design, where each leaf keeps its own gateway MAC | The two faces of an IRB interface |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-irb-anycast-gateways
```

## Security lens

- Because every leaf shares the same gateway IP and virtual MAC, a compromised host that sends gratuitous ARP (an ARP message nobody asked for) claiming `192.168.10.1` can hijack outbound traffic from other hosts in `vlan10` (ARP spoofing).
- Notice it: `show network-instance vlan10 bridge-table mac-table all` won't give it away, because the attacker answers ARP with its own MAC, which sits on its own port as usual. The sign is on the victim: `ip neigh` on `h1` maps `192.168.10.1` to a non-anycast MAC.
- Stop it: use a feature that filters ARP on host-facing ports, such as Dynamic ARP Inspection (DAI), where the platform supports it (not checked for SR Linux 25.10), and restrict which ports may send ARP replies for the gateway IP.

## Further consideration

1. Why must every leaf hosting a stretched subnet share the *exact same* virtual MAC address on its anycast gateway, rather than each leaf using its own chassis MAC?
2. What happens if two leaves advertise the same anycast gateway MAC in EVPN Route Type 2 without marking it as a default-gateway extended community?
3. A centralized VRRP pair also gives hosts one gateway address. What does a distributed anycast gateway give up in return for the shorter path, for example where you apply security policy between subnets?

## Background

**VRRP came first.** VRRP was published in April 1998 ([RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1)). In October 2014, the problem statement for overlay networks named the distant gateway as a limit of it ([RFC 7364 §3.7](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.7)).

**The virtual MAC is VRRP's idea.** VRRP's active router must answer ARP with the virtual MAC and never with its own, so that a host always uses the same MAC, whichever router is active ([RFC 9568 §8.1.2](https://www.rfc-editor.org/rfc/rfc9568.html#section-8.1.2)). There the router changes and the host stays put. Here the host moves and the gateway seems to stay put.

## Reference

- Live output from this lab (SR Linux 25.10.1): `show interface irb0.10 detail`, `vlan10`'s MAC table, `ip neigh` and an ARP capture on `h1` after Task 1, and again with the next lab's `ip-vrf` added for a moment
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): ARP packet format and the reply (the figure)
- [RFC 894](https://www.rfc-editor.org/rfc/rfc894.html): the 46-byte minimum Ethernet data field and its zero padding
- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4) and [§4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1): the distributed anycast gateway, one shared gateway MAC versus one per leaf, and the IPv6 MAC range
- [RFC 9568 §7.3](https://www.rfc-editor.org/rfc/rfc9568.html#section-7.3): VRRP virtual MAC address format (`00:00:5e:00:01:<VRID>`)
- [RFC 9135 §1](https://www.rfc-editor.org/rfc/rfc9135.html#section-1): why centralized gateways are inefficient, and why a leaf must bridge and route; [§4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1): the reasons for one shared MAC, the default virtual router ID, and non-shared addresses for testing
- [RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1): the 1998 VRRP specification, and the single point of failure it removes. It has since been replaced; RFC 9568 (April 2024) is the current one
- [RFC 7364 §3.7](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.7): Problem Statement: Overlays for Network Virtualization (October 2014), on gateways that aren't close to the host
- [RFC 9568 §8.1.2](https://www.rfc-editor.org/rfc/rfc9568.html#section-8.1.2): why a VRRP router answers ARP with the virtual MAC
- [Nokia SR Linux 25.10 VPN Services Guide, EVPN for Layer 3, Anycast gateways](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html): `irb0` and `anycast-gw` configuration, the static Route Type 2 for the gateway, and one gateway MAC per IRB subinterface
- [RFC 7432 §7.7](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.7): the MAC Mobility extended community and its static flag ("cannot move")
- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): Linux neighbor entry validity time (base reachable time), 30 seconds by default
- [RFC 7432 §7.8](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.8) and [§10.1](https://www.rfc-editor.org/rfc/rfc7432.html#section-10.1): the Default Gateway extended community, used when each leaf keeps its own gateway MAC
- [Nokia SR Linux 24.7 EVPN-VXLAN Guide, EVPN for VXLAN tunnels (Layer 3), anycast gateway](https://documentation.nokia.com/srlinux/24-7/books/evpn-guide/evpn-vxlan-tunnels-layer-3.html): `anycast-gw` MAC auto-derived from `virtual-router-id` (default 1) and used for both IPv4 and IPv6
