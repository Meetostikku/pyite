# One VPC over two hosts: VXLAN, and EVPN as the mapping service

## Introduction

**Where the module stands.** `cloud-design-primer` told this module's story, and `reading-under-the-hood` showed
what the published papers say a provider runs under a Virtual Private Cloud (VPC): no router box, but software on
every server that runs one of the VPC's virtual machines (VMs), over a data center network that knows nothing about
the VPC's addresses.

**The problem it solves.** Those hosts have to find each other's VMs. Each host must know which other host holds
the VM a packet is for, wrap the packet so the data center network can carry it, and route between the VPC's
subnets itself. The reading calls the part that answers "which host?" the mapping service. This lab builds a
stand-in for all of it by hand, as an analogy, with two open standards of data center switches.

**Where VXLAN came from.** Virtual Extensible Local Area Network (VXLAN) was in use before it was a Request for Comments (RFC). RFC 7348 says it documents "the deployed VXLAN protocol" ([RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html)); who wrote it, and when, is in the Introduction of `platform-cloud-vpc-no-layer2`.

**Where EVPN came from.** Ethernet VPN (EVPN), RFC 7432, came out in February 2015, edited by A. Sajassi of Cisco with authors from Verizon, AT&T, Bloomberg, Juniper and others. It set out to get past the limits of Virtual Private LAN Service, an existing way to offer Ethernet as a virtual private network: redundancy, multicast and ease of provisioning, which all matter in data centers ([RFC 7432 §1](https://www.rfc-editor.org/rfc/rfc7432.html#section-1)).

**Where this lab fits.** This is the fifth and last lab of the `zones` series, after `overlapping-ranges`, and the
one that needs `dc-evpn-vxlan-l2` too. Unlike the series' other labs it has no OpenTofu: only the hosts.
`troubleshooting` closes the module.

## Scenario

Halden Outfitters' developers have a VPC of their own, `vpc-dev`, `10.34.0.0/16`. So far one node played a whole VPC. This lab builds, by hand with FRRouting (FRR) and Linux, what a provider's software does on the servers under one: three VMs on two hypervisor hosts, over a data center network that knows nothing about the VPC.

Your job: the hosts find each other's VMs (Parts 1 and 2), route between subnets with a router on every host (Part 3), and stop asking the network for what they already know (Part 4).

This is an **analogy**. VXLAN and EVPN over the Border Gateway Protocol (BGP) are open standards of data center switches; providers do the same jobs with their own formats, mostly unpublished (`cloud-design-reading-under-the-hood`). There is no OpenTofu and no cloud application programming interface (API) here, only the hosts.

| Node | Role | Underlay (the data center network) | VM side |
|---|---|---|---|
| `fabric` | the data center network; becomes the EVPN route reflector | `lo` `10.200.0.254`; `eth1` `10.201.1.0/31` to `hv1`, `eth2` `10.201.2.0/31` to `hv2` | none |
| `hv1` | hypervisor host 1, VXLAN tunnel endpoint `10.200.0.1` | `lo` `10.200.0.1`; `eth1` `10.201.1.1/31` | `eth2` to `ovm1` |
| `hv2` | hypervisor host 2, VXLAN tunnel endpoint `10.200.0.2` | `lo` `10.200.0.2`; `eth1` `10.201.2.1/31` | `eth2` to `ovm2`, `eth3` to `ovm3` |
| `ovm1` | VM of `vpc-dev` on `hv1` | none | `10.34.1.11/24`, gateway `.1`, Media Access Control (MAC) address `02:00:0a:22:01:0b` |
| `ovm2` | VM on `hv2`, same subnet as `ovm1` | none | `10.34.1.12/24`, gateway `.1`, MAC `02:00:0a:22:01:0c` |
| `ovm3` | VM on `hv2`, subnet 2 | none | `10.34.2.13/24`, gateway `10.34.2.1`, MAC `02:00:0a:22:02:0d` |

All three routers are in autonomous system (AS) 65200, this lab's value. At the start only the underlay works: static routes between the loopbacks. No BGP, no bridges, no tunnels. The series' other nodes aren't used.

## Before you start

- `cloud-design-reading-under-the-hood`: host-based networking, encapsulation, the mapping service, and what Amazon Web Services (AWS), Azure and Google Cloud publish.
- `dc-evpn-vxlan-l2-route-type-2-forwarding-frr`, `dc-evpn-irb-route-type-5-forwarding-frr`: the same EVPN on leaf switches, slowly: how a Media Access Control (MAC) address route and an Internet Protocol (IP) prefix route are announced and used.
- Linux bridges and VXLAN devices, and BGP sessions between loopbacks, from the lessons those two build on.

## Concepts for this lab

**Underlay and overlay.** The *underlay* is the physical network, `fabric` and its links, carrying packets between host addresses `10.200.0.x`. The *overlay* is the VPC on top, VM addresses `10.34.x.x`, which the underlay never routes.

A host wraps each VM packet in an outer header from its own underlay address to the other host's: the reading's provider and customer addresses.

**VXLAN.** The VM's whole Ethernet frame goes inside a User Datagram Protocol (UDP) packet to port 4789, behind an 8-byte header (RFC 7348 §5) with a 24-bit **VXLAN network identifier (VNI)**: which virtual network the frame is in, "up to 16 M" of them (§4).

The box that wraps and unwraps is a **VXLAN tunnel endpoint (VTEP)**, here each host's loopback; in Linux, a `vxlan` device in a bridge with the VM ports.

**Why VXLAN exists.** Traditional data center networks isolated tenants with Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual Local Area Networks (VLANs), whose 12-bit VLAN ID served data centers needing fewer than 4094 VLANs, and relied on the Spanning Tree Protocol (STP), which blocks links to avoid looping frames, so some operators saw themselves paying for ports and links they could not use ([RFC 7348 §3.1](https://www.rfc-editor.org/rfc/rfc7348.html#section-3.1)).

RFC 7348 §3.2 calls the 4094 VLAN limit "often inadequate" for a provider with many tenants.

Wrapping frames in UDP over a routed layer-3 underlay allows up to 16 million VXLAN segments and, with Equal-Cost Multi-Path (ECMP) forwarding, avoids disabled links, at the trade-off of 50 bytes of encapsulation overhead per packet.

<details class="deeper"><summary>Going deeper: what the wrapping costs</summary>

The outer Ethernet (14 bytes), Internet Protocol (IP, 20), UDP (8) and VXLAN (8) headers add 50 bytes to each VM packet. "VTEPs MUST NOT fragment VXLAN packets", and the RFC recommends an underlay maximum transmission unit (MTU) that fits the bigger frames ([RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3)). This lab's underlay links run MTU 9000, so a VM's full 1500-byte packet fits; Task 2's checks send one.

</details>

**The mapping problem.** When `ovm1` sends to `ovm2`'s MAC address, `hv1` must know that MAC is behind `hv2`. Plain VXLAN floods the first frames to every host and learns from the answers: slow, noisy, and every host gets everyone's broadcasts. In a cloud, a mapping service tells each host where every VM is.

**EVPN, the analogy.** EVPN (RFC 7432) is a BGP address family for layer 2: "this MAC, with this IP, is behind this VTEP". Each host learns its own VMs' MACs from their frames, like any bridge, and announces them ([RFC 7432 §9](https://www.rfc-editor.org/rfc/rfc7432.html#section-9)). Over VXLAN, the VNI goes in the route's label field and an encapsulation community says VXLAN, type 8 (RFC 8365 §5.1.3, §12).

The route types used here:

| Type | Name | What it says here | Part |
|---|---|---|---|
| 2 | MAC/IP Advertisement | "MAC `02:00:0a:22:01:0c` (and IP `10.34.1.12`) is behind `10.200.0.2`" | 2, 3 |
| 3 | Inclusive Multicast Ethernet Tag | "`hv2` has VNI 10341: send me its broadcasts" | 2 |
| 5 | IP Prefix (RFC 9136) | "subnet `10.34.2.0/24` of the VPC is behind `10.200.0.2`" | 3 |

**A route reflector as the directory.** Internal BGP (iBGP) normally needs a session between every pair of routers because an iBGP router does not re-advertise routes it learned from one iBGP peer to another ([RFC 4271 §9.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2)); n routers need n(n-1)/2 sessions ([RFC 4456 §1](https://www.rfc-editor.org/rfc/rfc4456.html#section-1)).

With a **route reflector** (RFC 4456), each host peers only with it, and it passes each host's routes to the others adding an originator ID and a cluster list; a router ignores a route that carries its own ID or cluster ID (RFC 4456 §8).

`fabric` plays it: one place that holds every VM's location, like a provider's directory.

<details class="deeper"><summary>Going deeper: the first route reflectors</summary>

T. Bates and R. Chandra of Cisco proposed route reflection in June 1996, because a full mesh of sessions "clearly does not scale" with finite bandwidth and router processing power ([RFC 1966 §1](https://www.rfc-editor.org/rfc/rfc1966.html#section-1)).

The current specification, RFC 4456, dates from April 2006. It is by Tony Bates and Enke Chen of Cisco Systems and Ravi Chandra of Sonoa Systems, and replaces RFC 2796 and RFC 1966 ([RFC 4456](https://www.rfc-editor.org/rfc/rfc4456.html)).

</details>

Where the analogy stops: that directory isn't BGP, and the reading's hosts ask on a miss instead of being told everything in advance.

**A router on every host.** A cloud has no router box at `.1`: the VM's own host answers. EVPN's **anycast gateway**, in the first of the two options RFC 9135 describes, gives every host the same gateway IP and MAC ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)). The VPC's routing table is a Linux virtual routing and forwarding table (VRF), and routed packets between hosts use its **layer 3 VNI**.

<details class="deeper"><summary>Going deeper: symmetric versus asymmetric routing</summary>

RFC 9135 §4 compares two ways to do Integrated Routing and Bridging (IRB) across hosts. In *asymmetric* IRB, the sending host routes straight into the *destination* subnet's layer 2 VNI, which forces every host in a tenant to instantiate every subnet's bridge and MAC table—even for subnets that have zero local VMs.

In *symmetric* IRB (used here), the sending host routes into one shared tenant layer 3 VNI and the receiving host routes out of it into the local subnet. Each host only maintains layer 2 state for subnets with locally attached VMs, keeping bridge tables small as the tenant grows.

RFC 9135 §4.2 calls the choice a trade-off between scale, which is better with symmetric IRB, and control plane simplicity; symmetric IRB also decrements Time to Live (TTL) at both the ingress and egress host.

</details>

## Part 1 — The hosts talk to the directory

**Why.** Before a host can learn where anything is, it needs a session to whoever knows: one iBGP session from each host to `fabric`, carrying only EVPN. The underlay stays as it is.

**How.** Sessions run between loopbacks (`update-source lo`), so they survive the loss of one link in a fabric with several paths. `advertise-all-vni` turns EVPN on for the BGP instance ([FRR, *EVPN*](https://docs.frrouting.org/en/latest/evpn.html)); there are none until Part 2.

On `fabric`, `route-reflector-client` reflects each host's routes to the other, with an originator and cluster list against loops (RFC 4456 §8), and the next hop unchanged: a reflector "SHOULD NOT modify" it (§10), so each host's address stays the next hop and VXLAN traffic goes host to host.

`fabric` has no VNI: it stores EVPN routes and never forwards by them.

```show
title: Two hosts and a directory
text: Step through the sessions of Task 1, then what fabric will do with a route.
simplifies: The TCP handshake and BGP OPEN are one step per host; the first route is a preview of Part 2.
stage:
  nodes:
    hv1: {at: [100, 260], kind: server, label: "hv1 · 10.200.0.1"}
    fabric: {at: [420, 60], kind: router, label: "fabric · reflector"}
    hv2: {at: [740, 260], kind: server, label: "hv2 · 10.200.0.2"}
  links: [hv1-fabric, fabric-hv2]
tables:
  "fabric: EVPN sessions":
    columns: [neighbor, state]
    rows: [["10.200.0.1", "Idle"], ["10.200.0.2", "Idle"]]
simulate:
  - caption: "hv1 opens BGP from its loopback 10.200.0.1 to 10.200.0.254, AS 65200 on both ends, offering only the EVPN address family (AFI 25, SAFI 70)."
    send: [{from: hv1, to: fabric, label: "OPEN, AS 65200, EVPN", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65200", Capability: "multiprotocol L2VPN EVPN"}}]
    tables: {"fabric: EVPN sessions": {set: [["10.200.0.1", "Established"]]}}
  - caption: "hv2 does the same. Each host has one session, to fabric only; the hosts never peer with each other."
    send: [{from: hv2, to: fabric, label: "OPEN, AS 65200, EVPN", color: "#1c7ed6"}]
    tables: {"fabric: EVPN sessions": {set: [["10.200.0.2", "Established"]]}}
  - caption: "Later, hv2 announces a route. fabric keeps it, adds itself to the cluster list, and reflects it to hv1 with the next hop unchanged: the route still points at hv2, not at fabric."
    send:
      - {from: hv2, to: fabric, label: "UPDATE, next hop 10.200.0.2", color: "#2b8a3e"}
      - {from: fabric, to: hv1, label: "reflected, next hop 10.200.0.2", color: "#2b8a3e", at: 0.6}
```

**Predict.** `fabric` will hold every VM's MAC and IP in its BGP table. Will its own routing table, the one it forwards packets with, learn any `10.34.x.x` address? Why or why not?

**Task 1.** Make `fabric` an EVPN route reflector for both hosts, and give each host one iBGP EVPN session to it.

```on:fabric
configure terminal
router bgp 65200
 bgp router-id 10.200.0.254
 bgp cluster-id 10.200.0.254
 no bgp default ipv4-unicast
 neighbor hosts peer-group
 neighbor hosts remote-as 65200
 neighbor hosts update-source lo
 neighbor 10.200.0.1 peer-group hosts
 neighbor 10.200.0.1 description hv1
 neighbor 10.200.0.2 peer-group hosts
 neighbor 10.200.0.2 description hv2
 address-family l2vpn evpn
  neighbor hosts activate
  neighbor hosts route-reflector-client
 exit-address-family
end
```

```on:hv1
configure terminal
router bgp 65200
 bgp router-id 10.200.0.1
 no bgp default ipv4-unicast
 neighbor 10.200.0.254 remote-as 65200
 neighbor 10.200.0.254 description fabric, the route reflector
 neighbor 10.200.0.254 update-source lo
 address-family l2vpn evpn
  neighbor 10.200.0.254 activate
  advertise-all-vni
 exit-address-family
end
```

Do the mirror image on `hv2`, with router ID `10.200.0.2`. Then, on `fabric`:

```on:fabric
show bgp l2vpn evpn summary
```

```vendors
eos:
  cmd: show bgp evpn summary
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```text
BGP router identifier 10.200.0.254, local AS number 65200 VRF default vrf-id 0
...
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.200.0.1      4      65200         6         6        0    0    0 00:03:23            0        0 hv1
10.200.0.2      4      65200         6         7        0    0    0 00:03:23            0        0 hv2
```

### What happened

Both sessions are up and carry nothing yet (`PfxRcd 0`): no host has a VNI. `no bgp default ipv4-unicast` keeps them EVPN-only.

The Predict: no. EVPN routes live in their own table, and `fabric` has no VRF or VXLAN device to install them in; `show ip route` keeps only `10.200.0.x` and the links, through every later task (a check confirms it). The directory knows where the VMs are, and the network that forwards packets never does.

```quiz
question: "Why does each host peer only with fabric, and not with the other host?"
choices:
  - text: "fabric reflects each host's routes to all the others, so each host needs one session however many hosts there are"
    correct: true
    why: "Without a reflector, internal BGP needs a session between every pair of hosts: that grows with the square of their number."
  - text: "The hosts can't reach each other's loopbacks"
    why: "They can: the underlay routes 10.200.0.0/24 between them. The choice is about scale, not reachability."
  - text: "VXLAN tunnels must go through the route reflector"
    why: "The tunnels go host to host; the reflector only carries routes. The next hop of a reflected route stays the host that sent it."
```

## Part 2 — A subnet stretched over two hosts

**Why.** `ovm1` on `hv1` and `ovm2` on `hv2` share subnet `10.34.1.0/24`. To them it is a Local Area Network (LAN): `ovm1` sends an Address Resolution Protocol (ARP) request for `10.34.1.12` and expects an answer.

**How.** On each host the subnet becomes a Linux bridge `br-s1` with the VM's port and a VXLAN device `vx10341` (VNI 10341) from the host's loopback. `nolearning` and `learning off` keep the device from learning remote MACs from traffic: EVPN fills that table.

FRR advises disabling dynamic MAC and VTEP learning on VXLAN devices used with EVPN, and RFC 7432 §4 says control-plane learning gives greater control over the MAC learning process.

FRR picks the device up and announces:

1. A **type 3** route per VNI, "I am a VTEP for 10341": every host with the VNI adds the sender to its flood list. A broadcast is copied once per remote host, *ingress replication* ([RFC 8365 §9](https://www.rfc-editor.org/rfc/rfc8365.html#section-9)), one of the tunnel types RFC 8365 allows, so this lab's underlay carries no multicast.
2. A **type 2** route per local MAC, once the VM has sent a frame: "`02:00:0a:22:01:0c` is behind `10.200.0.2`". `hv1` installs it in `br-s1`'s forwarding table, toward the tunnel to `hv2`.

<details class="deeper"><summary>Going deeper: route targets with nothing to configure</summary>

Route targets decide which VNI imports which route. FRR derives them as "`(AS & 0xFFFF):VNI`" for export and "`*:VNI`" for import (FRR, *EVPN*, Automatic Route Targets), so with one AS and the same VNI on both hosts they match. `hv2` also gets `br-s2`, VNI 10342, for `ovm3`; `hv1` has no VM in subnet 2 and doesn't need it.

</details>

```show
title: ovm1 finds ovm2 on the other host
text: Step through what EVPN announces, then ovm1's first ping to ovm2.
simplifies: Type 2 routes are drawn for one MAC; the reflector's copy of each route is one step.
stage:
  nodes:
    ovm1: {at: [60, 260], kind: host, label: "ovm1 · 10.34.1.11"}
    hv1: {at: [280, 160], kind: switch, label: "hv1 · br-s1"}
    fabric: {at: [500, 40], kind: router, label: "fabric"}
    hv2: {at: [720, 160], kind: switch, label: "hv2 · br-s1"}
    ovm2: {at: [940, 260], kind: host, label: "ovm2 · 10.34.1.12"}
  links: [ovm1-hv1, hv1-fabric, fabric-hv2, hv2-ovm2]
tables:
  "hv1: VNI 10341 MACs":
    columns: [MAC, where]
    rows: []
simulate:
  - caption: "Both hosts create VNI 10341. Each announces a type 3 route; fabric reflects it. Now each host knows one other host has the subnet: its flood list for 10341 is the other host."
    send:
      - {from: hv2, to: fabric, label: "type 3: VTEP 10.200.0.2, VNI 10341", color: "#2b8a3e"}
      - {from: fabric, to: hv1, label: "reflected", color: "#2b8a3e", at: 0.6}
  - caption: "ovm1 asks who has 10.34.1.12. hv1's bridge has no answer, so it floods the broadcast to its flood list: one VXLAN copy to hv2. hv2 unwraps it and delivers it to ovm2."
    send:
      - {from: ovm1, to: hv1, label: "ARP who-has 10.34.1.12", color: "#e8590c"}
      - {path: [hv1, fabric, hv2, ovm2], label: "VXLAN 10341, outer 10.200.0.1 → .2", color: "#e8590c", at: 0.4, pdu: {proto: VXLAN, Outer src: 10.200.0.1, Outer dst: "10.200.0.2, UDP 4789", VNI: "10341", Inner: ARP request}}
    tables: {"hv1: VNI 10341 MACs": {set: [["02:00:0a:22:01:0b (ovm1)", "local, eth2"]]}}
  - caption: "ovm2 answers. hv2's bridge learns ovm2's MAC on eth2 from the reply, and FRR announces it at once in a type 2 route."
    send:
      - {from: hv2, to: fabric, label: "type 2: 02:00:0a:22:01:0c via 10.200.0.2", color: "#2b8a3e"}
      - {from: fabric, to: hv1, label: "reflected", color: "#2b8a3e", at: 0.6}
    tables: {"hv1: VNI 10341 MACs": {set: [["02:00:0a:22:01:0c (ovm2)", "remote, 10.200.0.2"]]}}
  - caption: "From now on, frames to ovm2's MAC go straight into a tunnel to hv2: no flooding, no learning from traffic. In the end the mapping came from BGP, not from the data plane."
    send: [{path: [ovm1, hv1, fabric, hv2, ovm2], label: "ICMP echo, unicast", color: "#1c7ed6"}]
```

**Predict.** After `ovm1` has pinged `ovm2`, `hv1` lists `ovm2`'s MAC as `remote`. Would it still, if you made `hv2`'s VXLAN device learn from traffic and turned EVPN off? What would `hv1` have to do first?

**Task 2.** On each host, build a bridge and a VXLAN device for each subnet it has VMs in: subnet 1 (`br-s1`, VNI 10341) on both hosts, subnet 2 (`br-s2`, VNI 10342) on `hv2`. Put the VMs' ports in the bridges.

```bash on:hv1
ip link add br-s1 type bridge
ip link set br-s1 addrgenmode none
ip link add vx10341 type vxlan id 10341 local 10.200.0.1 dstport 4789 nolearning
ip link set vx10341 mtu 1500
ip link set vx10341 master br-s1 addrgenmode none
bridge link set dev vx10341 learning off
ip link set eth2 master br-s1
ip link set vx10341 up
ip link set br-s1 up
ip -d link show vx10341
```

```bash on:hv2
ip link add br-s1 type bridge
ip link set br-s1 addrgenmode none
ip link add vx10341 type vxlan id 10341 local 10.200.0.2 dstport 4789 nolearning
ip link set vx10341 mtu 1500
ip link set vx10341 master br-s1 addrgenmode none
bridge link set dev vx10341 learning off
ip link set eth2 master br-s1
ip link set vx10341 up
ip link set br-s1 up
ip link add br-s2 type bridge
ip link set br-s2 addrgenmode none
ip link add vx10342 type vxlan id 10342 local 10.200.0.2 dstport 4789 nolearning
ip link set vx10342 mtu 1500
ip link set vx10342 master br-s2 addrgenmode none
bridge link set dev vx10342 learning off
ip link set eth3 master br-s2
ip link set vx10342 up
ip link set br-s2 up
```

Now send something, and look at what each host learned:

```bash on:ovm1
ping -c 3 10.34.1.12
ping -c 2 -M do -s 1472 10.34.1.12
```

```on:hv1
show evpn vni 10341
show evpn mac vni 10341
show bgp l2vpn evpn route type macip
```

```vendors
eos:
  cmd: |
    show mac address-table dynamic
    show bgp evpn route-type mac-ip
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```show
title: Subnet 1 between the hosts, live
text: After Task 2, real packets on fabric's link to hv2 while you run the test ovm1 pings ovm2. Every one is UDP port 4789 between the hosts' loopbacks; the decoded VNI is 10341, and ovm1's and ovm2's own frames ride inside.
live: {link: "fabric:eth2", filter: udp port 4789, after: 2}
```

```text
VNI: 10341
 Type: L2
 Vlan: 1
 Bridge: br-s1
 Tenant VRF: default
 VxLAN interface: vx10341
...
 Local VTEP IP: 10.200.0.1
 Mcast group: 0.0.0.0
 Remote VTEPs for this VNI:
  10.200.0.2 flood: HER
...
MAC               Type   Flags Intf/Remote ES/VTEP            VLAN  Seq #'s
02:00:0a:22:01:0c remote       10.200.0.2                           0/0
02:00:0a:22:01:0b local        eth2                                 0/0
...
   Network          Next Hop            Metric LocPrf Weight Path
                    Extended Community
Route Distinguisher: 10.200.0.1:2
 *>  [2]:[0]:[48]:[02:00:0a:22:01:0b]
                    10.200.0.1                         32768 i
                    ET:8 RT:65200:10341
Route Distinguisher: 10.200.0.2:2
 *>i [2]:[0]:[48]:[02:00:0a:22:01:0c]
                    10.200.0.2               0    100      0 i
                    RT:65200:10341 ET:8
```

(trimmed)

### What happened

`Remote VTEPs ... 10.200.0.2 flood: HER` is the type 3 route at work (`HER`, head-end replication, is FRR's label for the ingress replication list). `02:00:0a:22:01:0c remote 10.200.0.2` is the type 2 route: `hv1` knows which host holds `ovm2` because `hv2` said so, through `fabric`.

<details class="deeper"><summary>Going deeper: reading the route</summary>

`[2]` is the type, `[48]` the MAC length, `RT:65200:10341` the automatic route target and `ET:8` the VXLAN encapsulation ([RFC 8365 §12](https://www.rfc-editor.org/rfc/rfc8365.html#section-12)). The route distinguisher `10.200.0.2:2` keeps `hv2`'s routes apart from anyone else's with the same MAC. The 1472-byte ping with Don't Fragment set (`-M do`) is a full 1500-byte IP packet: it crossed because the underlay runs MTU 9000.

</details>

The Predict: without EVPN, `hv1` would flood frames for an unknown MAC to every host and learn from the reply's outer source address, VXLAN's flood-and-learn. Every host would see every subnet's broadcasts, and a VM that moved would stay wrong until the old entry aged out.

```quiz
question: "hv1 has VNI 10341 and no VNI 10342. hv2 floods a broadcast from ovm3, in subnet 2. Who gets a copy?"
choices:
  - text: "No other host: only hosts that announced a type 3 route for VNI 10342 are on its flood list, and hv1 didn't"
    correct: true
    why: "Ingress replication copies a broadcast once per remote VTEP of that VNI, as the type 3 routes list them."
  - text: "hv1, because every host is on every flood list"
    why: "Flood lists are per VNI, built from type 3 routes; a host without the VNI never announces one."
  - text: "fabric, which forwards it to every host"
    why: "fabric only reflects routes; it has no VXLAN device and copies no frames."
```

## Part 3 — The VPC's router, on every host

**Why.** `ovm1` (`10.34.1.11`, on `hv1`) wants `ovm3` (`10.34.2.13`, on `hv2`), in the other subnet, through its gateway `10.34.1.1`. Each host will answer for `.1` itself and route, as the reading's virtual switch does.

**How.** Three pieces on each host:

1. **A VRF `vpc-dev`**, the VPC's routing table, apart from the host's own. Its default route is *unreachable*, so a VM's packet with no match stops here.
2. **An anycast gateway.** `br-s1` gets `10.34.1.1/24` and MAC `02:00:0a:22:00:01` on **both** hosts, `br-s2` on `hv2` gets `10.34.2.1/24` with the same MAC: all hosts "use the same anycast default gateway IP and MAC addresses" ([RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1)). A VM that moves finds the same gateway MAC.
3. **A layer 3 VNI, 10340**, for routed packets between hosts, in a bridge `br-vpc` in the VRF with a MAC per host, the *router MAC*. FRR maps it with `vni 10340` under `vrf vpc-dev`.

Routing is *symmetric*: the sending host routes into VNI 10340 and the receiving host routes out of it; the ingress host does a MAC lookup then an IP lookup, the egress host an IP lookup then a MAC lookup ([RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4)).

A type 2 route now carries the VM's IP too, both VNIs and the sender's router MAC (RFC 9135 §5.1, §8.1).

A **type 5** route carries a whole subnet, "`10.34.2.0/24` is behind `10.200.0.2`" (RFC 9136 §3), kept apart from MAC/IP routes on purpose (§2.2). FRR sends a VRF's prefixes as type 5 after `advertise ipv4 unicast` (FRR, *EVPN*).

A host learns a VM's IP when the VM ARPs for its gateway: the kernel adds a neighbor entry on the bridge, and FRR announces it.

```show
title: ovm1 to ovm3, routed on both hosts
text: Step through the routes that build vpc-dev's router, then one ping between subnets.
simplifies: The reflector's copies are drawn as straight arrows between the hosts; ARP between ovm3 and hv2 is one step.
stage:
  nodes:
    ovm1: {at: [60, 260], kind: host, label: "ovm1 · 10.34.1.11"}
    hv1: {at: [300, 160], kind: router, label: "hv1 · vpc-dev"}
    fabric: {at: [520, 40], kind: router, label: "fabric"}
    hv2: {at: [740, 160], kind: router, label: "hv2 · vpc-dev"}
    ovm3: {at: [960, 260], kind: host, label: "ovm3 · 10.34.2.13"}
  links: [ovm1-hv1, hv1-fabric, fabric-hv2, hv2-ovm3]
tables:
  "hv1: VRF vpc-dev":
    columns: [destination, via]
    rows: [["10.34.1.0/24", "br-s1 (connected)"], ["default", "unreachable"]]
simulate:
  - caption: "hv2 announces its connected subnet 2 as a type 5 route with layer 3 VNI 10340 and its router MAC. hv1 installs 10.34.2.0/24 via 10.200.0.2 on br-vpc."
    send: [{path: [hv2, fabric, hv1], label: "type 5: 10.34.2.0/24, VNI 10340", color: "#2b8a3e"}]
    tables: {"hv1: VRF vpc-dev": {set: [["10.34.2.0/24", "10.200.0.2, br-vpc (type 5)"]]}}
  - caption: "ovm1 ARPs for its gateway 10.34.1.1. hv1 answers itself with the anycast MAC 02:00:0a:22:00:01, and learns ovm1's IP; FRR announces it in a type 2 route with IP."
    send:
      - {from: ovm1, to: hv1, label: "ARP who-has 10.34.1.1", color: "#e8590c"}
      - {from: hv1, to: ovm1, label: "10.34.1.1 is 02:00:0a:22:00:01", color: "#e8590c", at: 0.5}
      - {path: [hv1, fabric, hv2], label: "type 2: 10.34.1.11 via 10.200.0.1", color: "#2b8a3e", at: 0.8}
  - caption: "ovm1's echo request reaches hv1, which routes it in vpc-dev: 10.34.2.0/24 via hv2. It wraps the packet in VNI 10340, inner destination MAC hv2's router MAC."
    send: [{path: [ovm1, hv1, fabric, hv2], label: "VNI 10340", color: "#1c7ed6", pdu: {proto: VXLAN, Outer: "10.200.0.1 → 10.200.0.2", VNI: "10340", Inner MAC: "02:00:0a:c8:00:01 → 02:00:0a:c8:00:02", Inner IP: "10.34.1.11 → 10.34.2.13"}}]
  - caption: "hv2 unwraps it, routes it again in its own vpc-dev to connected 10.34.2.0/24, and delivers it to ovm3. The reply comes back the same way, on hv2's type 2 route for 10.34.1.11. In the end each host routed once, and no box in the middle routed at all."
    send:
      - {from: hv2, to: ovm3, label: "echo request", color: "#1c7ed6"}
      - {path: [ovm3, hv2, fabric, hv1, ovm1], label: "echo reply, VNI 10340", color: "#1c7ed6", at: 0.5}
```

**Predict.** Before `ovm3` has sent a single packet, `hv1` already has a route for it. Which route type is it, and why couldn't a type 2 route have given it?

**Task 3.** On each host, create VRF `vpc-dev` with layer 3 VNI 10340 and the host's own router MAC, give each subnet's bridge its anycast gateway address and the shared MAC, and have BGP send the VRF's subnets as type 5 routes. On `hv1`:

```bash on:hv1
ip link add vpc-dev type vrf table 1034
ip link set vpc-dev up
ip route replace unreachable default metric 4278198272 vrf vpc-dev
ip link add br-vpc type bridge
ip link set br-vpc address 02:00:0a:c8:00:01
ip link set br-vpc addrgenmode none
ip link add vx10340 type vxlan id 10340 local 10.200.0.1 dstport 4789 nolearning
ip link set vx10340 mtu 1500
ip link set vx10340 master br-vpc addrgenmode none
bridge link set dev vx10340 learning off
ip link set br-vpc master vpc-dev
ip link set vx10340 up
ip link set br-vpc up
ip link set br-s1 address 02:00:0a:22:00:01
ip link set br-s1 master vpc-dev
ip addr replace 10.34.1.1/24 dev br-s1
```

```on:hv1
configure terminal
vrf vpc-dev
 vni 10340
exit-vrf
router bgp 65200 vrf vpc-dev
 bgp router-id 10.200.0.1
 address-family ipv4 unicast
  redistribute connected
 exit-address-family
 address-family l2vpn evpn
  advertise ipv4 unicast
 exit-address-family
end
```

Do the mirror image on `hv2`: router MAC `02:00:0a:c8:00:02`, `local 10.200.0.2`, router ID `10.200.0.2`, and both gateways, `10.34.1.1/24` on `br-s1` and `10.34.2.1/24` on `br-s2`, each with MAC `02:00:0a:22:00:01` and in `vpc-dev`. Then:

```bash on:ovm2
ping -c 2 10.34.1.1
```

```bash on:ovm1
ping -c 3 10.34.2.13
```

```bash on:hv1
ip route show vrf vpc-dev
```

```on:hv1
show evpn vni 10340
show bgp l2vpn evpn route type prefix
show bgp l2vpn evpn route type macip
```

```vendors
eos:
  cmd: |
    show bgp evpn route-type ip-prefix ipv4
    show ip route vrf vpc-dev
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```text
unreachable default metric 4278198272 
10.34.1.0/24 dev br-s1 proto kernel scope link src 10.34.1.1 
10.34.1.12 nhid 20 via 10.200.0.2 dev br-vpc proto bgp metric 20 onlink 
10.34.2.0/24 nhid 20 via 10.200.0.2 dev br-vpc proto bgp metric 20 onlink 
10.34.2.13 nhid 20 via 10.200.0.2 dev br-vpc proto bgp metric 20 onlink 
...
Route Distinguisher: 10.200.0.2:5
 *>i [5]:[0]:[24]:[10.34.1.0]
                    10.200.0.2               0    100      0 ?
                    RT:65200:10340 ET:8 Rmac:02:00:0a:c8:00:02
 *>i [5]:[0]:[24]:[10.34.2.0]
                    10.200.0.2               0    100      0 ?
                    RT:65200:10340 ET:8 Rmac:02:00:0a:c8:00:02
...
 *>i [2]:[0]:[48]:[02:00:0a:22:01:0c]:[32]:[10.34.1.12]
                    10.200.0.2               0    100      0 i
                    RT:65200:10340 RT:65200:10341 ET:8 Rmac:02:00:0a:c8:00:02
```

(trimmed; yours may show other `nhid` numbers)

### What happened

`hv1`'s VPC table has three kinds of line: subnet 1, connected; subnet 2 from `hv2`'s **type 5** route; a `/32` per VM on `hv2` from the **type 2** routes with IP. The type 2 route for `10.34.1.12` carries both route targets, `10341` and `10340`, and `Rmac`: the inner destination MAC `hv1` uses when it routes toward `hv2`.

<details class="deeper"><summary>Going deeper: onlink, and why ovm2 pinged first</summary>

`onlink` means the next hop `10.200.0.2` isn't on `br-vpc`'s subnet (it has none); FRR installs a neighbor entry for it with the router MAC instead. `hv1`'s route to `10.34.1.12` exists only after `ovm2` has talked to its gateway on `hv2`: `show evpn arp-cache vni 10341` on `hv2` shows `10.34.1.12` as `local`. On `fabric`, `show bgp l2vpn evpn route type macip` now lists every VM with its host: the whole mapping, in one place.

</details>

The Predict: the type 5 route for its subnet. A type 2 route needs `ovm3`'s MAC, which `hv2` learns only from `ovm3`'s own traffic; the type 5 route comes from `hv2`'s connected subnet, so the first packet already has somewhere to go.

> **Think about it:** both hosts answer `10.34.1.1` with the same MAC on the same stretched subnet. What would go wrong if `hv2` sent an ARP request from `10.34.1.1` across the tunnel to `ovm1`, and who would get `ovm1`'s reply?

```quiz
question: "ovm1 (on hv1) pings ovm3 (on hv2). Which VNI carries the packet between the hosts, and why?"
choices:
  - text: "10340, the VRF's layer 3 VNI: hv1 routed the packet, so it travels between the two hosts' VPC routers"
    correct: true
    why: "In symmetric routing, the sending host routes into the layer 3 VNI and the receiving host routes out of it (RFC 9135 §4)."
  - text: "10341, ovm1's subnet"
    why: "That VNI carries frames within subnet 1, such as ovm1 to ovm2; a packet to another subnet is routed first."
  - text: "10342, ovm3's subnet"
    why: "hv1 has no VNI 10342 at all; it reaches subnet 2 only through the VRF."
```

```quiz
question: "Why does every host use the same gateway MAC 02:00:0a:22:00:01, but its own router MAC on br-vpc?"
choices:
  - text: "VMs must find one gateway wherever they run; between hosts, each host must be addressed on its own"
    correct: true
    why: "The anycast MAC is what VMs see; the router MAC tells a sending host which host's VPC router a routed packet is for."
  - text: "The gateway MAC is required by Linux bridges"
    why: "Linux takes any MAC; the shared value is a design choice so VMs see one gateway (RFC 9135 §4.1)."
  - text: "Router MACs are only used by the route reflector"
    why: "fabric never sees inner MACs; router MACs travel in the type 2 and type 5 routes and in the inner frames between hosts."
```

## Part 4 — Hosts that answer ARP themselves

**Why.** `hv1` knows `ovm2`'s MAC and IP from EVPN, yet still floods `ovm1`'s ARP request for `10.34.1.12` to `hv2`. Each flooded ARP request is copied to every other host that has the VNI by ingress replication; RFC 7432 §10 describes ARP proxying as a way to minimize that flooding.

A cloud host answers ARP itself (`platform-reading-cloud`); Azure's virtual networks "are Layer 3 overlays" with no layer 2 semantics (Microsoft Learn, *Azure Virtual Network* frequently asked questions).

A host answers from the routes it holds, so after a VM moves it relies on the new host's advertisement and the MAC mobility sequence number ([RFC 7432 §15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15)) to replace the old entry.

**How.** RFC 7432 §10: a provider edge router (PE, here a host) that has the MAC for the requested IP "SHOULD perform ARP proxy by responding to the ARP Request".

In Linux it is the bridge-port flag `neigh_suppress` on the VXLAN device: the bridge looks the IP up in the neighbor table FRR filled and answers locally; an unknown IP is still flooded.

ARP and IPv6 Neighbor Discovery (ND) suppression "is a kernel function, it is not managed by FRR" ([FRR, *EVPN*](https://docs.frrouting.org/en/latest/evpn.html)).

```show
title: One ARP request, before and after suppression
text: Step through ovm1 asking for ovm2's MAC, first flooded, then answered by hv1.
simplifies: The neighbor entry hv1 got from EVPN is shown as already there; the reply's timing isn't measured.
stage:
  nodes:
    ovm1: {at: [60, 240], kind: host, label: "ovm1"}
    hv1: {at: [300, 140], kind: switch, label: "hv1 · br-s1"}
    fabric: {at: [520, 40], kind: router, label: "fabric"}
    hv2: {at: [740, 140], kind: switch, label: "hv2 · br-s1"}
    ovm2: {at: [960, 240], kind: host, label: "ovm2"}
  links: [ovm1-hv1, hv1-fabric, fabric-hv2, hv2-ovm2]
start:
  ports: {hv1:fabric: {text: "neigh_suppress off", tone: warn}}
simulate:
  - caption: "Before Task 4: ovm1 broadcasts who-has 10.34.1.12. hv1 floods it to hv2 by ingress replication, and ovm2 answers across the fabric."
    send:
      - {path: [ovm1, hv1, fabric, hv2, ovm2], label: "ARP who-has 10.34.1.12", color: "#e8590c"}
      - {path: [ovm2, hv2, fabric, hv1, ovm1], label: "ARP reply", color: "#e8590c", at: 0.6}
  - caption: "Task 4 turns on neigh_suppress on vx10341. hv1's br-s1 already holds 10.34.1.12 → 02:00:0a:22:01:0c, installed by FRR from hv2's type 2 route."
    ports: {hv1:fabric: {text: "neigh_suppress on", tone: ok}}
  - caption: "Now ovm1's request stops at hv1, which answers with ovm2's MAC itself. In the end nothing crossed the fabric: the host answered from the mapping."
    send:
      - {from: ovm1, to: hv1, label: "ARP who-has 10.34.1.12", color: "#e8590c"}
      - {from: hv1, to: ovm1, label: "10.34.1.12 is 02:00:0a:22:01:0c", color: "#2b8a3e", at: 0.5}
```

**Measure it.** In **Experiments → Runs**, the lever sets `neigh_suppress` on `hv1`'s `vx10341`; each run counts what crosses `fabric`'s `eth2` while `ovm1` flushes its neighbors and pings `ovm2`. Pin a run with it off, run with it on, compare. **Reset** turns it off.

**Predict.** With suppression on, `ovm1` asks for `10.34.1.99`, an address no VM has. What does `hv1` do with that request?

**Task 4.** Turn on ARP suppression on every VXLAN device of the subnets: `vx10341` on `hv1`, `vx10341` and `vx10342` on `hv2`.

```bash on:hv1
bridge link set dev vx10341 neigh_suppress on
bridge -d link show dev vx10341
ip neigh show dev br-s1
```

```bash on:hv2
bridge link set dev vx10341 neigh_suppress on
bridge link set dev vx10342 neigh_suppress on
```

Now watch what the physical network carries. Start the **Tests** entry *What the fabric sees on hv2's link* (or run it yourself), then send ARP and a ping from `ovm1`:

```bash on:fabric
timeout 15 tcpdump -nn -e -c 8 -i eth2 udp port 4789
```

```bash on:ovm1
ip neigh flush dev eth1
ping -c 2 10.34.1.12
ping -c 2 10.34.2.13
```

```text
10.34.1.12 lladdr 02:00:0a:22:01:0c extern_learn NOARP proto zebra 
10.34.1.11 lladdr 02:00:0a:22:01:0b STALE 
...
02:24:01.897346 aa:c1:ab:4b:4b:3d > aa:c1:ab:66:00:b0, ethertype IPv4 (0x0800), length 148: 10.200.0.1.38880 > 10.200.0.2.4789: VXLAN, flags [I] (0x08), vni 10341
02:00:0a:22:01:0b > 02:00:0a:22:01:0c, ethertype IPv4 (0x0800), length 98: 10.34.1.11 > 10.34.1.12: ICMP echo request, id 2203, seq 1, length 64
02:24:01.897438 aa:c1:ab:66:00:b0 > aa:c1:ab:4b:4b:3d, ethertype IPv4 (0x0800), length 148: 10.200.0.2.38880 > 10.200.0.1.4789: VXLAN, flags [I] (0x08), vni 10341
02:00:0a:22:01:0c > 02:00:0a:22:01:0b, ethertype IPv4 (0x0800), length 98: 10.34.1.12 > 10.34.1.11: ICMP echo reply, id 2203, seq 1, length 64
...
02:24:02.947922 aa:c1:ab:4b:4b:3d > aa:c1:ab:66:00:b0, ethertype IPv4 (0x0800), length 148: 10.200.0.1.44613 > 10.200.0.2.4789: VXLAN, flags [I] (0x08), vni 10340
02:00:0a:c8:00:01 > 02:00:0a:c8:00:02, ethertype IPv4 (0x0800), length 98: 10.34.1.11 > 10.34.2.13: ICMP echo request, id 2205, seq 1, length 64
02:24:02.947995 aa:c1:ab:66:00:b0 > aa:c1:ab:4b:4b:3d, ethertype IPv4 (0x0800), length 148: 10.200.0.2.44613 > 10.200.0.1.4789: VXLAN, flags [I] (0x08), vni 10340
02:00:0a:c8:00:02 > 02:00:0a:c8:00:01, ethertype IPv4 (0x0800), length 98: 10.34.2.13 > 10.34.1.11: ICMP echo reply, id 2205, seq 1, length 64
```

(trimmed: the second ping of each pair is left out; yours will show other outer MAC addresses, times and UDP source ports)

```show
title: The fabric after suppression, live
text: After Task 4, real packets on fabric's link to hv2 while you run the test ovm1 to ovm3, across the hosts and subnets. The routed packets carry VNI 10340; no ARP request from ovm1 crosses.
live: {link: "fabric:eth2", filter: udp port 4789, after: 4}
```

### What happened

`ip neigh show dev br-s1` shows what suppression answers from: `extern_learn`, `proto zebra`, installed by FRR from the type 2 route. After `ip neigh flush`, no ARP appeared on `fabric eth2`: `hv1` answered. The Predict: an IP nobody announced has no entry, so `hv1` floods that request as before.

The capture is the whole lab in a few lines: every packet on the wire goes between `10.200.0.1` and `10.200.0.2`, UDP 4789, and `fabric` forwards on that outer header alone.

Each record is two lines: the outer frame with its VXLAN header, then the inner frame the VM sent. The VNI says which network: `10341` for `ovm1` to `ovm2`, with the VMs' own MAC addresses inside; `10340` for the routed packets to and from `ovm3`, between the two router MACs.

<details class="deeper"><summary>Going deeper: why the UDP source port changes</summary>

RFC 7348 §5 recommends a source port from a "hash of fields from the inner packet", so the underlay can spread flows over equal-cost paths while each flow stays on one.

</details>

```quiz
question: "With ARP suppression on, why does fabric still see VXLAN packets between hv1 and hv2?"
choices:
  - text: "Suppression only answers ARP locally; the VMs' own traffic still has to cross between the hosts"
    correct: true
    why: "The ping itself goes over VXLAN; only the ARP request for a known IP stays on hv1."
  - text: "fabric still forwards every ARP request"
    why: "For a known IP, hv1 answers and the request never leaves it."
  - text: "Because fabric is the route reflector"
    why: "BGP updates go over TCP port 179, not UDP 4789; the VXLAN packets are the VMs' traffic."
```

## The real cloud against what we built

What each provider publishes about its hosts, on the pages cited here; "not described" means not in these sources.

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| what runs the VPC on the host | Nitro Cards "provide all I/O interfaces, such as those needed to provide software-defined networking"; one is the *Nitro Card for VPC*. The Nitro Hypervisor has "no networking stack" | the Virtual Filtering Platform (VFP), "a programmable virtual switch that powers Microsoft Azure" (2017 paper) | Andromeda, "Google Cloud Platform's network virtualization stack" (2018 paper); VPC networks are "implemented inside of Google's production network by using Andromeda" | a Linux bridge, VXLAN devices and a VRF on `hv1` and `hv2`, FRR |
| layer 2 for VMs | not described | "Layer 3 overlays", no layer 2 semantics; multicast and broadcast not supported | "VPC networks do not support broadcast or multicast addresses" | a real layer 2 VNI per subnet; known ARP answered by the host after Task 4 |
| encapsulation between hosts | not described | the virtual network layer of VFP encapsulates (see the reading) | hidden behind the controller's API (see the reading) | VXLAN, UDP 4789 |
| where a VM lives (the mapping) | not described | a directory system the host asks on a miss (see the reading) | controllers program hosts; Hoverboard gateways carry flows with no direct route (see the reading) | EVPN type 2 and 5 routes, reflected by `fabric`, pushed to every host in advance |
| traffic between hosts protected | recent Nitro Cards for VPC encrypt VPC traffic between compatible hosts with AES-256-GCM (Advanced Encryption Standard), under conditions | not described | not described | none: VXLAN is clear text |
| the gateway at `.1` | the VPC router's reserved address (`cloud-design-primer`) | the default gateway's reserved address (`cloud-design-primer`) | the default gateway's reserved address (`cloud-design-primer`) | an anycast gateway on every host |

## Implementation notes

- **Linux and FRR split the work.** The kernel does the data plane: bridges, VXLAN devices, the VRF, ARP suppression. FRR's `zebra` reads those devices over netlink, and `bgpd` turns them into EVPN routes and back. That is why Tasks 2 and 4 are Linux commands with no FRR line, and why `advertise-all-vni` from Task 1 picked up Task 2's VNIs on its own.
- **Automatic route targets.** FRR derives them from the AS and the VNI. Same AS on every host, same VNI, so nothing to configure. Where each switch has its own AS, as the leaves in `dc-evpn-vxlan-l2-evpn-overlay-frr`, they no longer match and are set by hand.
- **The router MAC is fixed** (`02:00:0a:c8:00:0x`, this lab's values) before any port joins `br-vpc`, so it doesn't change with the ports a Linux bridge has.
- **`rp_filter`** is loose (2) on the hosts in this lab's start scripts: a routed reply can arrive over `br-vpc` while the subnet is also connected on `br-s1`.
- **What this analogy does differently from the papers.** Every host gets every route of the VNIs and VRF it has, in advance. The reading's VFP asks a directory on a miss, and Andromeda programs direct routes only for busy flows. The mechanism of mapping is the same; when and how much each host is told is not.

## Summary

- The underlay carries packets between host addresses and never learns a VM's address. The overlay is the VPC on top, carried
  inside VXLAN packets.
- A VXLAN packet's network identifier says which virtual network the frame inside belongs to, so one physical network can
  carry many.
- You gave each host one BGP session to a route reflector, which plays the provider's directory: it stores every VM's
  location and forwards none of the VMs' traffic by it.
- EVPN type 2 routes say which host holds a MAC and IP address, type 3 routes build the flood list, and type 5 routes carry
  whole subnets.
- You stretched one subnet over two hosts, then put the VPC's router on both of them, with the same gateway IP and MAC on
  each.
- Traffic between subnets travels in a layer 3 VNI: the sending host routes into it and the receiving host routes out of it.
- With ARP suppression on, a host answers for the VMs it knows, and only requests for unknown addresses are still flooded.
- This is an analogy. Providers do the same jobs with their own formats, and tell each host less, or tell it later.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay | the physical network that carries packets between host addresses | Concepts for this lab |
| Overlay | the virtual network on top, whose addresses the underlay never routes | Concepts for this lab |
| VNI | the 24-bit number in a VXLAN header that says which virtual network a frame is in | Concepts for this lab |
| VTEP | the box that wraps and unwraps VXLAN packets; here each host's loopback | Concepts for this lab |
| EVPN | a BGP address family that announces which MAC and IP addresses are behind which VTEP | Concepts for this lab |
| Route reflector | a BGP router that passes each client's routes to the others, so clients need one session | Concepts for this lab |
| Ingress replication | copying a broadcast once to each remote host that has the VNI | Part 2 |
| Anycast gateway | the same gateway IP and MAC address on every host | Part 3 |
| Layer 3 VNI | the VNI that carries routed packets between hosts for one VPC | Part 3 |
| Router MAC | each host's own MAC address for routed packets that arrive in the layer 3 VNI | Part 3 |
| ARP suppression | a host answering an ARP request itself from what EVPN told it | Part 4 |

## Verify

```console
labctl check cloud-design-zones-overlay-hosts
```

## Security lens

- **The mapping is the trust.** Whatever announces a type 2 route can pull a VM's traffic to itself. Real fabrics limit sessions to known loopbacks, often with Transmission Control Protocol (TCP) authentication (RFC 5925), and filter what each host may announce.
- **The underlay must be closed.** VXLAN has no authentication: anyone who can send UDP 4789 to a VTEP can inject frames into any VNI. Filter it at the underlay's edge. This lab has no encryption between hosts.
- **Watch it.** The reflector's `show bgp l2vpn evpn route type macip` is the inventory of every VM and its host; a MAC behind two hosts, or moving often, deserves an alarm.

## Further consideration

1. `ovm2` is live-migrated from `hv2` to `hv1`. Which routes change, in what order, and what does RFC 7432's MAC mobility sequence number (§15) do for `hv1`'s old view of `ovm2`?
2. A data center with 5,000 hosts and 100,000 VMs: every host in this design gets the type 2 routes of every VNI it has. Compare that with the reading's Hoverboard model. What would you have to change in this design to tell hosts less?
3. Two customers both use `10.34.1.0/24`. What in this lab keeps them apart on the same hosts, and what would you add for the second customer?

## Reference

- [RFC 7348 §3.1, §3.2, §4, §4.3, §5](https://www.rfc-editor.org/rfc/rfc7348.html): VXLAN problem statement (4,094 VLAN limit and Spanning Tree Protocol), 24-bit VNI and "up to 16 M" segments, no fragmentation by VTEPs and the MTU recommendation, UDP port 4789, the 8-byte header and the source port hash; the deployed protocol and its authors (Introduction, Concepts, Part 2, Part 4)
- [RFC 7432 §1, §4, §7, §9, §10, §11, §15](https://www.rfc-editor.org/rfc/rfc7432.html): EVPN route types 1 to 4, local learning and advertising MACs, ARP proxy, the inclusive multicast route, MAC mobility; the date, authors and limits of VPLS (Introduction, Concepts, Part 2, Part 4, Further consideration)
- [RFC 8365 §5.1.3, §9, §12](https://www.rfc-editor.org/rfc/rfc8365.html): EVPN over VXLAN, the VNI in the label field, ingress replication, encapsulation type 8 (Concepts, Part 2)
- [RFC 9135 §4, §4.1, §4.2, §5.1, §8.1](https://www.rfc-editor.org/rfc/rfc9135.html): symmetric and asymmetric routing, the anycast gateway, two route targets and labels on a MAC/IP route, the Router's MAC community (Concepts, Part 3)
- [RFC 9136 §2.2, §3](https://www.rfc-editor.org/rfc/rfc9136.html): the IP prefix route, type 5, and why it is decoupled from MAC/IP routes (Part 3)
- [RFC 4456 §8, §10](https://www.rfc-editor.org/rfc/rfc4456.html): BGP route reflection, originator and cluster list, the next hop left unchanged (Concepts, Part 1)
- [RFC 4271 §9.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2): an iBGP router does not re-distribute routes learned from an internal peer to other internal peers (Concepts)
- [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925.html): TCP Authentication Option (Security lens)
- [FRR, *EVPN*](https://docs.frrouting.org/en/latest/evpn.html): `advertise-all-vni`, automatic route targets, `vni` under `vrf`, `advertise ipv4 unicast`, ARP suppression as a kernel function, the router MAC (Parts 1 to 4, Implementation notes)
- [AWS whitepaper, *The components of the Nitro System*](https://docs.aws.amazon.com/whitepapers/latest/security-design-of-aws-nitro-system/the-components-of-the-nitro-system.html): Nitro Cards and the Nitro Card for VPC, no networking stack in the Nitro Hypervisor, encryption between compatible hosts (comparison, Security lens)
- [Microsoft Learn, *Azure Virtual Network FAQ*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-faq): "Layer 3 overlays", no layer 2 semantics, no multicast or broadcast (Part 4, comparison)
- [Google Cloud, *VPC networks*](https://docs.cloud.google.com/vpc/docs/vpc): implemented with Andromeda, no broadcast or multicast (comparison)
- Daniel Firestone, [*VFP: A Virtual Switch Platform for Host SDN in the Public Cloud*](https://www.usenix.org/conference/nsdi17/technical-sessions/presentation/firestone), NSDI 2017, and Michael Dalton et al., [*Andromeda: Performance, Isolation, and Velocity at Scale in Cloud Network Virtualization*](https://www.usenix.org/conference/nsdi18/presentation/dalton), NSDI 2018: the papers `cloud-design-reading-under-the-hood` summarizes (comparison, Implementation notes)
- [RFC 1966, *BGP Route Reflection: An alternative to full mesh IBGP*](https://www.rfc-editor.org/rfc/rfc1966.html), §1, June 1996: the original proposal and its authors (Concepts)
