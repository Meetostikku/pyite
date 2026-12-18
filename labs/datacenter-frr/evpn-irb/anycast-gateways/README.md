# Distributed anycast gateways

## Before you start

- `dc-evpn-vxlan-l2-route-type-2-forwarding-frr`: Virtual Extensible LAN (VXLAN) encapsulation, Media Access Control Virtual Routing and Forwarding (MAC-VRF) instances, and Ethernet Virtual Private Network (EVPN) Route Types 2 and 3.
- `switching-inter-vlan-routing-frr`: Integrated Routing and Bridging (IRB) interfaces.

## Scenario

The Clos fabric is up. Its underlay runs External Border Gateway Protocol (eBGP), and its EVPN overlay runs Internal Border Gateway Protocol (iBGP). Tenant A now has two separate subnets on two different leaves:

- `h1` (`192.168.10.10/24`) sits in MAC-VRF `vlan10`, on `leaf1` only.
- `h2` (`192.168.20.20/24`) sits in MAC-VRF `vlan20`, on `leaf2` only.

Each host already points at a gateway that doesn't exist yet. `h1`'s routing table sends `192.168.0.0/16` via `192.168.10.1`, and `h2`'s sends it via `192.168.20.1`. No leaf owns those addresses. In this lab you create them as distributed anycast gateways on both leaves.

All four routers run FRRouting (FRR) 10.4 on Linux. On a Linux leaf, the forwarding objects are kernel devices:

- Each MAC-VRF is a Linux **bridge**.
- Each Layer 2 (L2) VXLAN Network Identifier (VNI) is a VXLAN device inside that bridge.

FRR reads them from the kernel and advertises them in BGP EVPN.

| Node | MAC-VRF (Linux bridge) | L2 VNI (VXLAN device) | Anycast gateway | Host |
|------|---------------|-----------------|-----------------|------|
| `leaf1` | `vlan10` = `br10` | `10010` = `vxlan10010` | `br10` `192.168.10.1/24` | `h1` `192.168.10.10/24` |
| `leaf2` | `vlan20` = `br20` | `10020` = `vxlan10020` | `br20` `192.168.20.1/24` | `h2` `192.168.20.20/24` |

## Concepts for this lab

This lab teaches everything it uses. For the wider picture (anycast gateways, asymmetric and symmetric IRB, EVPN Route Type 5), read `dc-reading-evpn-irb-border`.

### Why distributed anycast gateways replace centralized VRRP

**The problem.** In older data centers, every Virtual LAN (VLAN) stretched up to one central pair of gateway routers. The pair shared the gateway address with Virtual Router Redundancy Protocol (VRRP). Picture two servers in the same rack: `192.168.10.10` in VLAN 10 and `192.168.20.20` in VLAN 20. Every packet between them climbed to the core router, was routed from VLAN 10 to VLAN 20, and came straight back down to the same rack. This is called "tromboning". It wastes uplink bandwidth and doubles the latency.

**The fix.** An EVPN fabric routes at the first switch instead, with a **distributed anycast gateway** (Request for Comments (RFC) 9135 §4.1). Every leaf that hosts `192.168.10.0/24` gets the same gateway Internet Protocol (IP) address, `192.168.10.1/24`. Every leaf also gives it the same virtual MAC address. Both live on the leaf's IRB interface. So every server routes at the leaf it is plugged into, and traffic between subnets takes the shortest path across the fabric.

**A bonus: machines can move.** Say a virtual machine moves from `leaf1` to another leaf that hosts `vlan10`. Its operating system keeps sending to the gateway MAC it has cached, `00:00:5e:00:01:01`. The new leaf owns that same IP and MAC, so it routes the very first packet. Nothing waits for the host's Address Resolution Protocol (ARP) cache to expire.

### The IRB interface on Linux is the bridge itself

An IRB interface is a router port inside the leaf. It sits between a bridge and a routing table, and it has two faces:

- Its **Layer 2 face** sits in the MAC-VRF bridge domain. Server frames and ARP requests arrive here.
- Its **Layer 3 (L3) face** sits in a routing table. Here the leaf does a longest-prefix lookup and decrements the Time to Live (TTL).

Many switch operating systems make the IRB a separate object: `irb0.10` on SR Linux, `interface Vlan10` on Arista. Linux needs no extra object, because a bridge device such as `br10` is already a network interface of its own:

- A frame whose destination MAC is the bridge's own MAC is handed up to the kernel's IP stack instead of being bridged.
- An IP address on `br10` makes it a router port.

So on a Linux leaf, `br10` *is* the MAC-VRF and its IRB at once. FRR calls it the **Switched Virtual Interface (SVI)** and shows it as `SVI interface: br10`.

That gives the recipe for an anycast gateway on Linux:

1. Give the bridge the shared virtual MAC. RFC 9568 §7.3 reserves `00:00:5e:00:01:XX` for virtual routers. `00:00:5e:00:01:01` (virtual router 1) is the usual choice, and every leaf must use the same one.
2. Give the bridge the shared gateway address, `192.168.10.1/24`.

**Why the bridge's own MAC?** Some Linux designs put the gateway on a separate `macvlan` device on top of the bridge. FRR then learns the hosts on the `macvlan` rather than the bridge, and sends no MAC+IP routes for them. So this lab puts the gateway MAC on the bridge itself.

### Gateway MACs in EVPN

With one shared gateway MAC, RFC 9135 §4.1 needs no Default Gateway extended community. But the shared MAC must still stay out of the MAC mobility machinery, or it would look like a host that keeps moving between leaves.

FRR handles that simply. It never advertises its own SVI MAC as a host in Route Type 2, unless you ask it to (`advertise-svi-ip`, or `advertise-default-gw` for a centralized gateway). With a distributed gateway, every leaf answers ARP for `192.168.10.1` locally. So remote leaves never need to hear about that MAC at all.

```show
title: The same gateway MAC on two leaves is not a MAC move
text: Simulated. Imagine leaf2 also hosted vlan10 with its own br10; in this lab it hosts vlan20 only.
simulate:
  - caption: leaf1's br10 owns the gateway MAC 00:00:5e:00:01:01. If leaf1 advertised that MAC in a Type 2 route, the route would reach leaf2.
    send: [{path: [leaf1, spine1, leaf2], label: "type 2 · gw MAC", color: "#1c7ed6", drop: "FRR doesn't advertise its own SVI MAC"}]
  - caption: leaf2 owns the very same MAC on its own bridge. Treated as an ordinary host, it would look like a host moving between leaves. FRR keeps its own SVI MAC out of Type 2, so no leaf ever sees it move.
    ports: {leaf2:eth1: {text: no mobility alarm, tone: ok}}
```

**Follow one packet.** Here is how `h1` (`192.168.10.10`) will use the gateway:

1. `h1` wants to send to `192.168.20.20`. Its kernel sees that the destination is outside `192.168.10.0/24`, so it uses its gateway, `192.168.10.1`.
2. It ARPs for the gateway and builds an Ethernet frame addressed to `00:00:5e:00:01:01`.
3. `br10` on `leaf1` sees its own MAC as the destination.
4. `leaf1` strips the Layer 2 header and hands the IP packet to the routing table.

The packet is routed at the very first switch, with no trombone.

```show
title: The gateway MAC decides, bridge or route
text: Simulated. br10 on leaf1 with the anycast MAC 00:00:5e:00:01:01 and 192.168.10.1/24.
start:
  ports: {leaf1:eth3: {text: "br10 · .10.1", tone: info}}
simulate:
  - caption: h1 needs its gateway, so it ARPs for 192.168.10.1. br10 owns that address and answers with its own MAC, 00:00:5e:00:01:01.
    send:
      - {from: h1, to: leaf1, label: "ARP who-has .10.1", color: "#e8590c"}
      - {from: leaf1, to: h1, label: "ARP reply · 00:00:5e:00:01:01", color: "#c2255c", at: 0.8}
  - caption: h1 sends a packet for 192.168.20.20 with destination MAC 00:00:5e:00:01:01. br10 sees its own MAC, so it hands the packet up to the kernel's IP stack instead of bridging it.
    send: [{from: h1, to: leaf1, label: "dst MAC gw · dst .20.20", color: "#e8590c"}]
    ports: {leaf1:eth3: {text: "routed · TTL-1", tone: ok}}
  - caption: A frame for another host's MAC in 192.168.10.0/24 would simply be bridged by br10. Only frames for the gateway MAC are routed.
```

### Where the gateway's route lands (a Linux difference)

On SR Linux, an IRB answers nothing until it is attached to an IP-VRF. Linux has no such rule. The moment `br10` has an address, the kernel installs `192.168.10.0/24 dev br10` in the table the interface belongs to. Here that is the **main** table, the same one that holds the underlay. `h1` can ping its gateway right away. That works, but the tenant subnet now sits next to the fabric's own `10.0.x.x` and `10.255.0.x` routes. The next lab moves it into the tenant's own table.

```show
title: The gateway works at once, in the wrong table
text: Simulated. After Task 1, br10 has its MAC and address but there's no VRF yet.
tables:
  "leaf1: main table":
    columns: [prefix, via]
    rows:
      - [10.255.0.12/32, "eth1, eth2"]
      - [10.0.1.0/31, eth1]
simulate:
  - caption: The moment br10 gets 192.168.10.1/24, the kernel installs 192.168.10.0/24 in the table br10 belongs to, the main table.
    tables: {"leaf1: main table": {set: [[192.168.10.0/24, br10]]}}
  - caption: h1 pings its gateway and gets replies straight away. Unlike SR Linux, Linux doesn't wait for a VRF.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .10.1", color: "#e8590c"}
      - {from: leaf1, to: h1, label: "echo reply", color: "#c2255c", at: 0.8}
  - caption: But the tenant's subnet now sits beside the fabric's own loopbacks and links. A tenant packet for 10.255.0.12 would be routed into the underlay. The next lab moves br10 into vrf-tenant-a.
    send: [{from: h1, to: leaf1, label: "dst 10.255.0.12", color: "#c92a2a"}]
    ports: {leaf1:eth3: {text: main table!, tone: warn}}
```

### Reading the output in this lab

`ip addr show dev br10` on `leaf1`:

| Field | Meaning |
|---|---|
| `<...,UP,LOWER_UP>` | The bridge is up and has at least one port with carrier |
| `link/ether 00:00:5e:00:01:01` | The bridge's own MAC, now the shared anycast gateway MAC |
| `inet 192.168.10.1/24` | The gateway address; Linux also adds the connected route `192.168.10.0/24 dev br10` |

`show interface br10` in FRR repeats this from zebra's point of view and adds `vrf: default`, the routing table the interface belongs to, and `Interface Type Bridge`.

<details class="deeper"><summary>Going deeper: the anycast gateway's MAC, ARP and IPv6</summary>

**Where the MAC comes from.** RFC 9568 §7.3 reserves two blocks for virtual routers: `00:00:5e:00:01:XX` for IPv4 and `00:00:5e:00:02:XX` for IPv6. `XX` is the virtual router ID (1–255). An anycast gateway borrows the format but doesn't run VRRP itself. No VRRP packets are sent, and every leaf is "master" at once. A migrating host's ARP cache stays correct because the MAC is a dedicated, well-known one rather than each leaf's own hardware MAC.

**ARP, step by step.** `h1` broadcasts "who has 192.168.10.1, tell 192.168.10.10". `leaf1` receives it on its access port and sees that the target is its own gateway address. It replies directly with `00:00:5e:00:01:01`. `h1` caches the answer, typically for tens of seconds on Linux and much longer on some systems. It then sends every off-subnet packet to that MAC.

On a Linux leaf without ARP suppression, `h1`'s ARP request is a broadcast, so `br10` also floods it into VXLAN. Another leaf that owns `192.168.10.1` may answer too. That is harmless, because every answer carries the same MAC. It disappears once ARP suppression (`neigh_suppress`) keeps such requests local.

**IPv6 works the same way, with Neighbor Discovery.** The gateway answers Neighbor Solicitations for its IPv6 address with the gateway interface's MAC. It can also send Router Advertisements, so hosts learn it as their default router. RFC 9135 §4.1 lists `00:00:5e:00:02:XX` for an implementation that derives an IPv6 anycast MAC on its own. On a Linux leaf it is simply whatever MAC you give the gateway interface. As long as every leaf uses the same addresses, a moved host never notices a change.

**What can go wrong.** Two leaves serving the same subnet may disagree on the virtual MAC: a different virtual router ID, or one leaf using its hardware MAC. A migrated host then keeps sending to the old MAC, which its new leaf doesn't own. The frame is bridged as unknown unicast instead of routed, and the move breaks until the host's ARP entry expires.

</details>

## Why every leaf acts as the first-hop router

First, look at what the lab starts with on `leaf1`: the bridge, its two ports (the server port `eth3` and the VXLAN device), and the VNI that FRR found in the kernel.

```bash on:leaf1
bridge link show
ip -d link show vxlan10010
```

```text
17886: eth3@if17887: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 master br10 state forwarding priority 32 cost 2
3: vxlan10010: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br10 state forwarding priority 32 cost 100
...
    vxlan id 10010 local 10.255.0.11 srcport 0 0 dstport 4789 ttl auto ageing 300 nolearning
```

Three things to read in the VXLAN line:

- `vxlan id 10010` is the VNI.
- `local 10.255.0.11` is this leaf's VXLAN Tunnel Endpoint (VTEP) address.
- `nolearning` means the kernel doesn't learn remote MACs from data traffic. FRR installs them from EVPN Route Type 2 instead.

```on:leaf1
show evpn vni 10010
```

```text
VNI: 10010
 Type: L2
 Bridge: br10
 Tenant VRF: default
 VxLAN interface: vxlan10010
 SVI interface: br10
 Local VTEP IP: 10.255.0.11
```

The gateway is two settings on the bridge. Its routing table stays the main table for now; the next lab creates the tenant's own.

```mermaid
flowchart LR
  H1["h1 · 192.168.10.10"] --- M1["br10 = MAC-VRF vlan10<br/>L2 VNI 10010"]
  M1 --- IRB["br10 as IRB / SVI<br/>192.168.10.1/24<br/>MAC 00:00:5e:00:01:01"]
  IRB -.->|"main table for now<br/>(VRF tenant-a next lab)"| L3["Layer 3 routing"]
```

**Predict.** After Task 1, `h1` can reach its gateway. Now `h1` pings `h2` (`192.168.20.20`). Will the ping vanish without a trace, or will something answer? If something answers, from which address?

**Task 1.** On `leaf1`, give `br10` the anycast gateway MAC `00:00:5e:00:01:01` and the address `192.168.10.1/24`. On `leaf2`, do the same on `br20` with `192.168.20.1/24`.

These are kernel settings, so they go in the leaf's Linux shell:

```bash on:leaf1
ip link set br10 address 00:00:5e:00:01:01
ip addr replace 192.168.10.1/24 dev br10
```

```vendors
eos:
  cmd: |
    ip virtual-router mac-address 00:00:5e:00:01:01
    interface Vlan10
     ip address virtual 192.168.10.1/24
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```bash on:leaf2
ip link set br20 address 00:00:5e:00:01:01
ip addr replace 192.168.20.1/24 dev br20
```

Inspect the gateway on `leaf1`, and see which table its route went into:

```bash on:leaf1
ip addr show dev br10
ip route | grep 192.168
```

```text
2: br10: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000
    link/ether 00:00:5e:00:01:01 brd ff:ff:ff:ff:ff:ff
    inet 192.168.10.1/24 scope global br10
       valid_lft forever preferred_lft forever
192.168.10.0/24 dev br10 proto kernel scope link src 192.168.10.1
```

FRR sees the same interface through zebra:

```on:leaf1
show interface br10
```

```text
Interface br10 is up, line protocol is up
  vrf: default
  ...
  HWaddr: 00:00:5e:00:01:01
  inet 192.168.10.1/24
  Interface Type Bridge
```

Then ping the gateway from `h1` and look at what `h1` resolved:

```bash on:h1
ping -c 2 -W 1 192.168.10.1
ip neigh show dev eth1
```

```text
2 packets transmitted, 2 received, 0% packet loss, time 1054ms
192.168.10.1 lladdr 00:00:5e:00:01:01 REACHABLE
```

Before the task, the same Internet Control Message Protocol (ICMP) ping failed. `h1`'s entry stayed `192.168.10.1 INCOMPLETE`, because no interface answered ARP for that address. Step through what crosses the `h1`–`leaf1` link now, then watch it live.

```show
title: "One gateway MAC, answered on every leaf"
text: Simulated, after Task 1. Values from captures on h1 and h2; host MACs differ per run.
simulate:
  - caption: h1 broadcasts an ARP request for 192.168.10.1. br10 owns that address now, so leaf1's kernel answers with br10's MAC, the anycast gateway MAC.
    send:
      - {from: h1, to: leaf1, label: ARP who-has .10.1, color: "#e8590c", pdu: {proto: ARP request, Destination MAC: "ff:ff:ff:ff:ff:ff", Sender IP: 192.168.10.10, Target IP: 192.168.10.1}, tag: [Target IP]}
      - {from: leaf1, to: h1, label: ARP reply · gw MAC, color: "#c2255c", at: 0.8, pdu: {proto: ARP reply, Sender IP: 192.168.10.1, Sender MAC: "00:00:5e:00:01:01"}, new: [Sender MAC], tag: [Sender MAC]}
  - caption: h2 does the same on leaf2 for 192.168.20.1 and gets the very same MAC. Two leaves, one gateway MAC; a host moved between leaves would keep a valid ARP entry.
    send:
      - {from: h2, to: leaf2, label: ARP who-has .20.1, color: "#e8590c", pdu: {proto: ARP request, Sender IP: 192.168.20.20, Target IP: 192.168.20.1}, tag: [Target IP]}
      - {from: leaf2, to: h2, label: ARP reply · gw MAC, color: "#c2255c", at: 0.8, pdu: {proto: ARP reply, Sender IP: 192.168.20.1, Sender MAC: "00:00:5e:00:01:01"}, tag: [Sender MAC]}
  - caption: h1's echo request to its gateway is addressed to 00:00:5e:00:01:01, so br10 hands it to leaf1's IP stack, which owns 192.168.10.1 and replies.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .10.1", color: "#e8590c", pdu: {proto: ICMP Echo Request, Destination MAC: "00:00:5e:00:01:01", Source IP: 192.168.10.10, Destination IP: 192.168.10.1}, tag: [Destination MAC]}
      - {from: leaf1, to: h1, label: "echo reply", color: "#c2255c", at: 0.8}
  - caption: "h1 pings h2. leaf1's main table has no route for 192.168.20.0/24 (and no default route), so leaf1 answers Destination Unreachable, code 0 (net unreachable)."
    send:
      - {from: h1, to: leaf1, label: "echo · dst .20.20", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.10.10, Destination IP: 192.168.20.20}, tag: [Destination IP]}
      - {from: leaf1, to: h1, label: "net unreachable", color: "#c92a2a", at: 0.8, pdu: {proto: ICMP Dest Unreachable, Source IP: 192.168.10.1, Type/Code: 3/0 net unreachable}, tag: [Type/Code]}
```

```show
title: Watch h1 talk to its gateway on the leaf1–h1 link
text: Live. Run the h1 ping commands above while the card is active.
live:
  link: leaf1:eth3
  filter: icmp or arp
```

The same conversation as text, captured on `h1` while it clears its neighbor entry and pings its gateway and `h2`:

```bash on:h1
(timeout 4 tcpdump -lnni eth1 -e icmp or arp &) ; sleep 1
ip neigh flush dev eth1
ping -c1 -W1 192.168.10.1 ; ping -c1 -W1 192.168.20.20 ; sleep 3
```

```text
aa:c1:ab:53:3d:c1 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 192.168.10.1 tell 192.168.10.10, length 28
00:00:5e:00:01:01 > aa:c1:ab:53:3d:c1, ethertype ARP (0x0806), length 42: Reply 192.168.10.1 is-at 00:00:5e:00:01:01, length 28
aa:c1:ab:53:3d:c1 > 00:00:5e:00:01:01, ethertype IPv4 (0x0800), length 98: 192.168.10.10 > 192.168.10.1: ICMP echo request, id 2309, seq 1, length 64
00:00:5e:00:01:01 > aa:c1:ab:53:3d:c1, ethertype IPv4 (0x0800), length 98: 192.168.10.1 > 192.168.10.10: ICMP echo reply, id 2309, seq 1, length 64
aa:c1:ab:53:3d:c1 > 00:00:5e:00:01:01, ethertype IPv4 (0x0800), length 98: 192.168.10.10 > 192.168.20.20: ICMP echo request, id 2310, seq 1, length 64
00:00:5e:00:01:01 > aa:c1:ab:53:3d:c1, ethertype IPv4 (0x0800), length 126: 192.168.10.1 > 192.168.10.10: ICMP net 192.168.20.20 unreachable, length 92
```

Every frame `leaf1` sends carries the source MAC `00:00:5e:00:01:01`, the anycast MAC, because `br10` is the interface sending them. (Timestamps are cut; `h1`'s MAC and the ICMP ids differ per run.) The net unreachable is the main table's answer. The gateway is in the main table for now, and that table has no route for `192.168.20.0/24`.

Here is the ARP reply, the second line, field by field. Linux sends it unpadded, 42 bytes on `h1`'s link.

```figure
type: header
title: "leaf1's ARP reply to h1"
note: "Layout from RFC 826. Sent in an Ethernet frame from 00:00:5e:00:01:01 to aa:c1:ab:53:3d:c1."
fields:
  - {name: Hardware Type, short: HTYPE, bits: 16, value: 1, about: "Ethernet"}
  - {name: Protocol Type, short: PTYPE, bits: 16, value: "0x0800", about: "IPv4"}
  - {name: Hardware Address Length, short: HLEN, bits: 8, value: 6}
  - {name: Protocol Address Length, short: PLEN, bits: 8, value: 4}
  - {name: Operation, short: Op, bits: 16, value: "2 (reply)", about: "h1's request carried 1"}
  - {name: Sender Hardware Address, short: Sender MAC, bits: 48, value: "00:00:5e:00:01:01", highlight: true, about: "The anycast gateway MAC, which is br10's own MAC"}
  - {name: Sender Protocol Address, short: Sender IP, bits: 32, value: 192.168.10.1, highlight: true}
  - {name: Target Hardware Address, short: Target MAC, bits: 48, value: "aa:c1:ab:53:3d:c1", about: "h1, copied from its request"}
  - {name: Target Protocol Address, short: Target IP, bits: 32, value: 192.168.10.10}
```

### What happened

`br10` now owns the shared gateway MAC and address. So it answered `h1`'s ARP with `00:00:5e:00:01:01` and replied to the ping. `leaf2` did the same for `192.168.20.0/24` with the very same MAC: that is the "anycast" part. On SR Linux an IRB waits for an IP-VRF, but Linux routed immediately. The route landed in the main table (`vrf: default`), next to the underlay. `h1` still has no way to reach `h2`, because nothing carries `192.168.20.0/24` to `leaf1` yet.

<details class="deeper"><summary>Going deeper: why the bridge MAC rather than a macvlan</summary>

Cumulus-style Linux designs often put the virtual gateway address on a `macvlan` device stacked on the bridge. That keeps the bridge's own MAC unique per switch. FRR's EVPN code learns hosts on the SVI it associates with the VNI. With the gateway on a `macvlan`, the host neighbors end up on the `macvlan`, and FRR sends no MAC+IP Route Type 2 for them. Routing then falls back to subnet routes only. Setting the anycast MAC on the bridge avoids that. The price is that the bridge MAC is no longer unique per leaf. That is why symmetric IRB (lab 3) uses a separate Router's MAC per leaf on the L3 VNI.

</details>

```quiz
question: "After Task 1, can h1 ping 192.168.10.1, and where is 192.168.10.0/24?"
choices:
  - text: "Yes; the route is in the main table, next to the underlay"
    correct: true
    why: "Linux routes as soon as an interface has an address, in whatever table the interface belongs to; br10 isn't in a VRF yet."
  - text: "No; the gateway waits for an IP-VRF"
    why: "That's SR Linux's IRB behaviour; on Linux the bridge routes straight away."
  - text: "Yes; the route is in the tenant's VRF"
    why: "No VRF exists yet; that's the next lab."
```

```quiz
question: "On a Linux leaf, what plays the role of the IRB interface for VLAN 10?"
choices:
  - text: "The bridge br10 itself, with an address and the gateway MAC on it"
    correct: true
    why: "A Linux bridge is a network interface: frames for its own MAC go to the IP stack, so br10 is both the MAC-VRF and its IRB."
  - text: "A separate irb0.10 interface"
    why: "That's SR Linux's model; Linux needs no extra object."
  - text: "The VXLAN device vxlan10010"
    why: "vxlan10010 is a bridge port that tunnels frames; it doesn't route."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-irb-anycast-gateways-frr
```

## Security lens

- Because every leaf shares the same gateway IP and virtual MAC, a compromised host that sends gratuitous ARP claiming `192.168.10.1` can hijack outbound traffic from other hosts in `vlan10` (ARP spoofing).
- Notice it: `bridge fdb show br br10 | grep 00:00:5e:00:01:01` on `leaf1` shows the gateway MAC learned on a host port instead of only as the bridge's own (`permanent`) entry, or `ip neigh` on `h1` maps `192.168.10.1` to a MAC other than `00:00:5e:00:01:01`.
- Stop it: filter ARP replies for the gateway IP on host-facing ports (Dynamic ARP Inspection on switches; `tc` or `ebtables` rules on a Linux bridge) and lock down which ports may source the gateway MAC.

## Further consideration

1. Why must every leaf hosting a stretched subnet share the *exact same* virtual MAC address on its anycast gateway, rather than each leaf using its own bridge MAC?
2. What happens if two leaves advertise the same anycast gateway MAC in EVPN Route Type 2 as an ordinary host MAC?
3. A centralized VRRP pair also gives hosts one gateway address. What does a distributed anycast gateway give up in return for the shorter path, for example where you apply security policy between subnets?

## Reference

- Live output from this lab (FRR 10.4): `bridge link`, `ip -d link`, `show evpn vni`, `ip addr`, `show interface br10`, and an ARP and ICMP capture on `h1` after Task 1
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826): ARP packet format and the reply (the figure)
- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135#section-4) and [§4.1](https://www.rfc-editor.org/rfc/rfc9135#section-4.1): the distributed anycast gateway, the shared gateway MAC, and the IPv6 MAC range
- [RFC 9568 §7.3](https://www.rfc-editor.org/rfc/rfc9568#section-7.3): VRRP virtual MAC address format (`00:00:5e:00:01:<VRID>`)
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/latest/evpn.html): how zebra maps bridges, VXLAN devices and SVIs to VNIs, and `advertise-svi-ip` / `advertise-default-gw`
