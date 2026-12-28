# A transit gateway and its route tables

## Before you start

- The previous lab of this series: peering, static routes on each Virtual Private Cloud (VPC) router, and why peering is not transitive.
- The lesson on virtual routing and forwarding: several routing tables on one router, and an interface that belongs to one of them.
- Longest prefix match: a more specific route beats a shorter one.

## Scenario

The peerings from the last lab don't scale, and A still can't reach C. The network team replaces them with a hub: a *transit gateway*, `tgw`, with one *attachment*, the object that lets a VPC route traffic to and from the hub ([Amazon Web Services (AWS), VPC attachments](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html)), per Virtual Private Cloud (VPC). Then security asks for one more thing: the two business VPCs, A and B, must both reach shared services in C but never each other. A hub with one route table can't do that; a hub with two can.

| Attachment | `tgw` port | VPC router port | VPC range |
|---|---|---|---|
| VPC A | `eth1` `10.255.1.1` | `vpca` `eth3` `10.255.1.0` | `10.1.0.0/16` |
| VPC B | `eth2` `10.255.2.1` | `vpcb` `eth4` `10.255.2.0` | `10.2.0.0/16` |
| VPC C (shared services) | `eth3` `10.255.3.1` | `vpcc` `eth3` `10.255.3.0` | `10.3.0.0/16` |

## Concepts for this lab

**The problem a transit gateway solves — and the trade-off.** A full mesh of non-transitive peerings grows as *n*(*n*−1)/2: 50 VPCs need 1,225 peerings, each with routes on both sides, and adding one data-center Virtual Private Network (VPN) means terminating it separately in every VPC. A **transit gateway** replaces that mesh with a regional hub router the cloud runs for you.

Amazon Web Services (AWS) Transit Gateway, Azure Virtual WAN hubs (Microsoft's managed wide area network, WAN) and Google Cloud's Network Connectivity Center all do the same job: every VPC attaches once to the hub, and the hub routes between attachments, so *n* VPCs need *n* attachments instead of *n*(*n*−1)/2 peerings. Unlike peering, a hub *is* transitive: that is its purpose.

What it buys you is linear scaling, centralized segmentation, and one place to attach on-premises links; the trade-off is an extra hop, hub charges (AWS bills Transit Gateway per attachment per hour and per gigabyte of data processed; [AWS, *Transit Gateway pricing*](https://aws.amazon.com/transit-gateway/pricing/)), and a lower intra-region Maximum Transmission Unit (MTU) (8,500 bytes on AWS Transit Gateway versus 9,001 over same-region peering; AWS documents both).

**Two halves of the routing.** Inside each VPC, its own route table must send the other VPCs' ranges to the transit gateway; the cloud never adds those routes for you in AWS. Inside the transit gateway, its own route tables decide which attachment a packet leaves by.

**Association and propagation.** A transit gateway can have several route tables. An attachment is associated with one table, the table its packets are looked up in, and it can propagate its routes into one or more tables. Separate tables let you build isolated or hub-and-spoke routing. AWS uses two words for those two jobs:

- *Association*: "Each attachment can be associated with one route table." A packet that arrives *from* an attachment is looked up in that attachment's associated table.
- *Propagation*: "An attachment can propagate its routes to one or more route tables." For a VPC attachment, "the CIDR blocks of the VPC are propagated" (a Classless Inter-Domain Routing (CIDR) block is a range such as `10.1.0.0/16`), so the VPC's range appears in each table it propagates to, pointing at that attachment.

So isolation is not a filter. VPC A can't reach VPC B because the table A's packets are looked up in has no route to B. The operational consequence is that a single accidental propagation (propagating *spoke* B, a VPC that hangs off the hub, into the spokes' table) can break isolation without touching any firewall rule.

**A worked example.** Take `a1` pinging `c1` after Task 2. The echo request enters `tgw` on attachment A. Attachment A is associated with `rt-spokes`, so `tgw` looks up `10.3.1.10` there and finds `10.3.0.0/16` (propagated from C), so the packet leaves by attachment C.

The echo reply enters on attachment C, which is associated with `rt-shared`, so the lookup for `10.1.1.10` happens in a *different* table, where A's range is propagated. Two directions, two tables: each must hold a route for its own direction, or the ping fails.

**Defaults that matter.** When you create an AWS transit gateway, it comes with a default route table, and both *default route table association* and *default route table propagation* are enabled ([AWS, transit gateway options](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_TransitGatewayRequestOptions.html)). Every new attachment is then associated with that table and propagates into it, so every VPC reaches every other. That is Part 1's single table.

If a static route and a propagated route have the same destination, the static route wins. You can also add a *blackhole* route, which drops what matches it. Propagation itself can't be filtered: an attachment propagates all of its routes or none.

**How this lab builds it.** A route table is a Linux Virtual Routing and Forwarding (VRF) device (`routing-vrf-lite`, `hostnet-linux-namespaces`): each has its own kernel routing table, and an interface enslaved to it does every lookup there. Association is "put the attachment's interface in that VRF". Propagation is a route *in* one VRF whose next hop is in *another*, which FRR writes as `nexthop-vrf` (route leaking).

Three kernel details explain the output you'll read. A VRF device is created with a table number (`table 10`), and a single policy rule of type `l3mdev` sends every lookup for a packet that arrived on an enslaved interface to that table. When an interface is enslaved, its connected and local routes move into the VRF's table automatically; any other route that used the interface is deleted and must be added again in the VRF.

That is why the default table's static routes have to be re-created inside the VRFs in Task 2. And a VRF changes only layer 3 and above: layer-2 tools such as the Link Layer Discovery Protocol (LLDP) are not affected.

<details class="deeper"><summary>Going deeper: how AWS Transit Gateway really carries a packet</summary>

AWS calls a transit gateway "a Regional virtual router" that "scales elastically". The details an engineer runs into:

- **Attachments live in subnets.** A VPC attachment puts an elastic network interface in one subnet per Availability Zone you enable. Only resources in a zone with an attachment subnet can reach the transit gateway; once a zone is enabled, every subnet in that zone can use it.
- **Appliance mode.** For a stateful appliance such as a firewall in an inspection VPC, AWS offers appliance mode on that VPC's attachment: the transit gateway then uses the same Availability Zone of that attachment for the whole lifetime of a flow, in both directions.
- **Route evaluation.** First the most specific route. For the same prefix from different attachment types, static routes beat propagated ones, and VPC-propagated routes beat Direct Connect, Connect and Virtual Private Network (VPN) propagated ones. Among Border Gateway Protocol (BGP) routes of one attachment type, the shorter autonomous system (AS) path wins, then the lower Multi-Exit Discriminator (MED).
- **Packet size.** 8500 bytes between VPC, Direct Connect, Connect and peering attachments, 1500 bytes over a VPN. A VPC peering allows 9001 bytes in one Region, so moving a pair of VPCs from peering to a transit gateway can drop jumbo packets in one direction if only one side changes. The transit gateway clamps the Transmission Control Protocol (TCP) maximum segment size on all packets. It supports Path Maximum Transmission Unit (MTU) Discovery, sending Internet Control Message Protocol (ICMP) "fragmentation needed", only for traffic entering on VPC and Connect attachments, not on VPN, Direct Connect or peering attachments.
- **Scale (AWS default quotas).** 20 route tables per transit gateway, 10,000 routes across them, 5,000 attachments. AWS lists bandwidth per VPC attachment per Availability Zone as "up to 100 Gbps each direction" ([AWS, transit gateway quotas](https://docs.aws.amazon.com/vpc/latest/tgw/transit-gateway-quotas.html)).
- **Equal-cost multipath (ECMP).** Supported across VPN tunnels with BGP, not between two VPC attachments (their ranges can't overlap) and not between different attachment types.

</details>

<details class="deeper"><summary>Going deeper: Azure Virtual WAN and Google Cloud Network Connectivity Center</summary>

**Azure Virtual WAN.** A virtual hub contains a router that "manages all routing between gateways using Border Gateway Protocol (BGP)" and gives transit between the VNets connected to it, with "an aggregate throughput of 50 Gbps" according to Microsoft. The vocabulary matches AWS: "Each connection is associated to one route table", and connections propagate routes to one or more tables.

Two Azure additions: *labels* group route tables, so propagating to the label `Default` reaches the default table of every hub in the Virtual WAN; and a **None** route table, for a connection that should propagate nowhere. Static routes in a hub table take precedence over learned ones for the same prefix.

**Google Cloud Network Connectivity Center.** A hub is a global resource; spokes (VPC networks, or hybrid spokes such as VPN tunnels) attach to it. In a *mesh* topology every spoke is in one group and reaches every other. In a *star* topology there are two spoke groups, each with its own route table: spokes in the *center* group reach everyone, while *edge* spokes reach only the center, and Network Connectivity Center refuses routes that would connect two edge spokes. That is this lab's design: A and B are edge spokes, C is the center.

</details>

```mermaid
flowchart TD
  A["attachment A<br/>eth1"] --> SP["rt-spokes<br/>10.3/16 → C"]
  B["attachment B<br/>eth2"] --> SP
  C["attachment C<br/>eth3"] --> SH["rt-shared<br/>10.1/16 → A<br/>10.2/16 → B<br/>10.3/16 → C"]
```

For now `tgw` has a single table, the default VRF, with all three VPC ranges propagated:

```on:tgw
show ip route static
```

```vendors
ios-xe:
  cmd: show ip route static
  doc: https://www.cisco.com/c/en/us/td/docs/ios/iproute_pi/command/reference/iri_book/iri_pi2.html
junos:
  cmd: show route protocol static
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/topic-map/policy-static-routing.html
sros:
  cmd: show router route-table protocol static
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```

## Part 1 — Attach the VPCs to the hub

**Predict.** Each VPC router gets one route, `10.0.0.0/8` via the transit gateway, and loses its peering routes. Which way will `a1`'s packets to `b1` go: through the peering or through `tgw`? Why does the `/8` not swallow each VPC's own traffic?

```show
title: One hop through the hub
text: Simulated, step by step. Every VPC sends what isn't its own to the transit gateway.
start:
  ports:
    tgw:eth1: {text: "rt: default", tone: info}
    tgw:eth3: {text: "rt: default", tone: info}
simulate:
  - caption: a1 sends to c1. vpca's route table sends 10.0.0.0/8 to the transit gateway attachment.
    send:
      - {path: [a1, vpca, tgw], label: "10.1.1.10 → 10.3.1.10", color: "#e8590c"}
  - caption: tgw looks the destination up in the table associated with attachment A. VPC C's propagated route sends it out of attachment C.
    send:
      - {path: [tgw, vpcc, c1], label: "10.1.1.10 → 10.3.1.10", color: "#e8590c"}
  - caption: The reply takes the mirror path. The hub is transitive, where peering was not.
    send:
      - {path: [c1, vpcc, tgw, vpca, a1], label: "reply", color: "#c2255c"}
```

**Task 1.** On each VPC router, delete the peering routes from the last lab and send `10.0.0.0/8` to the transit gateway.

```on:vpca
configure terminal
no ip route 10.2.0.0/16 10.255.12.1
ip route 10.0.0.0/8 10.255.1.1
end
```

```vendors
ios-xe:
  cmd: |
    no ip route 10.2.0.0 255.255.0.0 10.255.12.1
    ip route 10.0.0.0 255.0.0.0 10.255.1.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios/iproute_pi/command/reference/iri_book/iri_pi1.html
junos:
  cmd: set routing-options static route 10.0.0.0/8 next-hop 10.255.1.1
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/topic-map/policy-static-routing.html
```

```on:vpcb
configure terminal
no ip route 10.1.0.0/16 10.255.12.0
no ip route 10.3.0.0/16 10.255.23.1
ip route 10.0.0.0/8 10.255.2.1
end
```

```on:vpcc
configure terminal
no ip route 10.2.0.0/16 10.255.23.0
ip route 10.0.0.0/8 10.255.3.1
end
```

```bash on:a1
traceroute -n -q1 -w1 10.2.1.10
ping -c 2 10.3.1.10
```

```text
traceroute to 10.2.1.10 (10.2.1.10), 30 hops max, 60 byte packets
 1  10.1.1.1  0.088 ms
 2  10.255.1.1  0.065 ms
 3  10.255.2.0  0.077 ms
 4  10.2.1.10  0.064 ms
PING 10.3.1.10 (10.3.1.10) 56(84) bytes of data.
64 bytes from 10.3.1.10: icmp_seq=1 ttl=61 time=1.06 ms
64 bytes from 10.3.1.10: icmp_seq=2 ttl=61 time=0.173 ms

--- 10.3.1.10 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1001ms
rtt min/avg/max/mdev = 0.173/0.614/1.056/0.441 ms
```


```show
title: "Live: a1's pings to c1 through the hub"
text: "Live: ICMP on the transit gateway's attachment to VPC C, after Task 1. Start the card, then run a1 pings b1, c1 and o1. The pings to c1 arrive here from the hub with a1's own address: the transit gateway routes, it doesn't translate."
live:
  link: tgw:eth3
  filter: ICMP
  after: 1
```

### What happened

Hop 2 is `tgw`'s attachment address; hop 3 is `vpcb`. A now reaches C, which peering could never give it. Each VPC's own range still wins inside the VPC by longest prefix match: `10.1.1.0/24` (connected) and the VPC's `/16` are both more specific than `/8`. In AWS you'd add the same `10.0.0.0/8` route with the transit gateway (`tgw-…`) as target, and many designs keep a more specific peering route alongside when two VPCs exchange heavy traffic.

```quiz
question: "Each VPC sends 10.0.0.0/8 to the transit gateway. Why doesn't a1's traffic to another host in 10.1.0.0/16 go there too?"
choices:
  - text: "Longest prefix match: the VPC's own /24 and /16 routes are more specific than /8"
    correct: true
    why: "The /8 only catches what nothing more specific covers: the other VPCs."
  - text: "The transit gateway sends it back"
    why: "It would never reach the transit gateway: vpca's own routes win first."
  - text: "Static routes to a transit gateway never apply to the local VPC"
    why: "No such rule exists; it is ordinary longest-prefix routing."
```

## Part 2 — Two route tables: spokes and shared

**Predict.** After Task 2, `rt-spokes` holds only a route to C. `a1` pings `b1`. Where does the packet die, and does anything send `a1` an error? What about `c1`'s reply to `a1`: which table is it looked up in, and how does it find A?

```show
title: Isolation by omission
text: Simulated, step by step. Two tables; no filter anywhere.
start:
  ports:
    tgw:eth1: {text: "rt-spokes", tone: info}
    tgw:eth2: {text: "rt-spokes", tone: info}
    tgw:eth3: {text: "rt-shared", tone: info}
simulate:
  - caption: a1 sends to c1. Attachment A is associated with rt-spokes, which has 10.3.0.0/16, leaked from rt-shared.
    send:
      - {path: [a1, vpca, tgw, vpcc, c1], label: "to c1", color: "#e8590c"}
  - caption: c1 replies. Attachment C is associated with rt-shared, where A's range is propagated, pointing at eth1 in rt-spokes.
    send:
      - {path: [c1, vpcc, tgw, vpca, a1], label: "reply", color: "#c2255c"}
  - caption: a1 sends to b1. rt-spokes has no route to 10.2.0.0/16, so the packet stops at the hub.
    send:
      - {path: [a1, vpca, tgw], label: "to b1", color: "#c92a2a", drop: "no route in rt-spokes"}
```

**Task 2.** On `tgw`, make the two route tables as VRFs and associate the attachments (Linux shell), then propagate the VPC ranges into the right tables (FRR).

```bash on:tgw
ip link add rt-spokes type vrf table 10
ip link add rt-shared type vrf table 20
ip link set rt-spokes up
ip link set rt-shared up
ip link set eth1 master rt-spokes
ip link set eth2 master rt-spokes
ip link set eth3 master rt-shared
```

```on:tgw
configure terminal
no ip route 10.1.0.0/16 10.255.1.0
no ip route 10.2.0.0/16 10.255.2.0
no ip route 10.3.0.0/16 10.255.3.0
vrf rt-spokes
 ip route 10.3.0.0/16 10.255.3.0 nexthop-vrf rt-shared
exit-vrf
vrf rt-shared
 ip route 10.1.0.0/16 10.255.1.0 nexthop-vrf rt-spokes
 ip route 10.2.0.0/16 10.255.2.0 nexthop-vrf rt-spokes
 ip route 10.3.0.0/16 10.255.3.0
exit-vrf
end
show ip route vrf rt-spokes
```

```vendors
ios-xe:
  cmd: show ip route vrf rt-spokes
  doc: https://www.cisco.com/c/en/us/td/docs/routers/secure-routers/cloud-mgmt/vrf.html
junos:
  cmd: show route table rt-spokes.inet.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-table.html
```

```text
Codes: K - kernel route, C - connected, L - local, S - static,
       R - RIP, O - OSPF, I - IS-IS, B - BGP, E - EIGRP, N - NHRP,
       T - Table, v - VNC, V - VNC-Direct, A - Babel, F - PBR,
       f - OpenFabric, t - Table-Direct,
       > - selected route, * - FIB route, q - queued, r - rejected, b - backup
       t - trapped, o - offload failure

IPv4 unicast VRF rt-spokes:
S>* 10.3.0.0/16 [1/0] via 10.255.3.0, eth3 (vrf rt-shared), weight 1, 00:00:21
C>* 10.255.1.0/31 is directly connected, eth1, weight 1, 00:00:21
L>* 10.255.1.1/32 is directly connected, eth1, weight 1, 00:00:21
C>* 10.255.2.0/31 is directly connected, eth2, weight 1, 00:00:21
L>* 10.255.2.1/32 is directly connected, eth2, weight 1, 00:00:21
```


```bash on:a1
ping -c 2 -W 1 10.3.1.10
ping -c 2 -W 1 10.2.1.10
```

```text
PING 10.3.1.10 (10.3.1.10) 56(84) bytes of data.
64 bytes from 10.3.1.10: icmp_seq=1 ttl=61 time=0.212 ms
64 bytes from 10.3.1.10: icmp_seq=2 ttl=61 time=0.173 ms

--- 10.3.1.10 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1036ms
rtt min/avg/max/mdev = 0.173/0.192/0.212/0.019 ms
PING 10.2.1.10 (10.2.1.10) 56(84) bytes of data.

--- 10.2.1.10 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1010ms
```

### What happened

Read the table line by line. The first letter is the route's source: `S` static, `C` connected (the attachment's `/31`), `L` local (`tgw`'s own address on it, as a `/32`). `>` marks the best route for the prefix and `*` that it is installed in the kernel. `[1/0]` is administrative distance 1, FRR's default for a static route, and metric 0. The two connected `/31`s are in `rt-spokes` because enslaving `eth1` and `eth2` moved them there.

`(vrf rt-shared)` after the next hop is the leak: a lookup in `rt-spokes` finds C's range and forwards out of an interface in another VRF. `rt-spokes` knows A and B only as the `/31` attachment links (an artifact of this build; AWS attachments have no addresses), so `a1`'s packets to `10.2.1.10` are dropped at the hub.

Linux would send an Internet Control Message Protocol (ICMP) "network unreachable" error (the kernel's `ip_error()` maps a failed route lookup to that code, rate-limited per source), but that error is routed in `rt-spokes` too, which has no route back to A, so the drop is silent, as it is in a cloud.

The reply direction works because `rt-shared` holds both spokes. That asymmetry, spokes see the hub and the hub sees everyone, is the standard "shared services" design.

### What if one spoke propagates into rt-spokes?

In AWS, the isolation you just built holds only as long as nobody turns on propagation for a spoke attachment into the spokes' route table. Do that for VPC B, with a static route in `rt-spokes`:

```on:tgw
configure terminal
vrf rt-spokes
 ip route 10.2.0.0/16 10.255.2.0
end
show ip route vrf rt-spokes static
```

```text
Codes: K - kernel route, C - connected, L - local, S - static,
       R - RIP, O - OSPF, I - IS-IS, B - BGP, E - EIGRP, N - NHRP,
       T - Table, v - VNC, V - VNC-Direct, A - Babel, F - PBR,
       f - OpenFabric, t - Table-Direct,
       > - selected route, * - FIB route, q - queued, r - rejected, b - backup
       t - trapped, o - offload failure

IPv4 unicast VRF rt-spokes:
S>* 10.2.0.0/16 [1/0] via 10.255.2.0, eth2, weight 1, 00:00:10
S>* 10.3.0.0/16 [1/0] via 10.255.3.0, eth3 (vrf rt-shared), weight 1, 00:01:17
```

If you paste the whole block at once, the `show` may still list only `10.3.0.0/16`: FRR's static route daemon hands the new route to zebra a moment after `end`. Run `show ip route vrf rt-spokes static` again. The last column is each route's age, so your times will differ.

**Predict.** `rt-spokes` now knows VPC B. Does `a1` reach `b1`?

```bash on:a1
ping -c 2 -W 1 10.2.1.10
```

```text
PING 10.2.1.10 (10.2.1.10) 56(84) bytes of data.

--- 10.2.1.10 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1064ms
```

Not yet. The echo request does reach `b1`: `tgw` looks up `10.2.1.10` in `rt-spokes`, the table of its ingress attachment, and finds the new route. The reply comes back on attachment B, which is also associated with `rt-spokes`, and that table still has no route for destination `10.1.1.10`, so `tgw` drops it. A route table is one-way; reachability needs a route in each direction. Add VPC A as well:

```on:tgw
configure terminal
vrf rt-spokes
 ip route 10.1.0.0/16 10.255.1.0
end
show ip route vrf rt-spokes static
```

```text
Codes: K - kernel route, C - connected, L - local, S - static,
       R - RIP, O - OSPF, I - IS-IS, B - BGP, E - EIGRP, N - NHRP,
       T - Table, v - VNC, V - VNC-Direct, A - Babel, F - PBR,
       f - OpenFabric, t - Table-Direct,
       > - selected route, * - FIB route, q - queued, r - rejected, b - backup
       t - trapped, o - offload failure

IPv4 unicast VRF rt-spokes:
S>* 10.1.0.0/16 [1/0] via 10.255.1.0, eth1, weight 1, 00:00:13
S>* 10.2.0.0/16 [1/0] via 10.255.2.0, eth2, weight 1, 00:00:47
S>* 10.3.0.0/16 [1/0] via 10.255.3.0, eth3 (vrf rt-shared), weight 1, 00:01:54
```

Again, if `10.1.0.0/16` is missing, run the `show` a second time.

```bash on:a1
ping -c 2 -W 1 10.2.1.10
```

```text
PING 10.2.1.10 (10.2.1.10) 56(84) bytes of data.
64 bytes from 10.2.1.10: icmp_seq=1 ttl=61 time=0.187 ms
64 bytes from 10.2.1.10: icmp_seq=2 ttl=61 time=0.658 ms

--- 10.2.1.10 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1057ms
rtt min/avg/max/mdev = 0.187/0.422/0.658/0.235 ms
```

Now the spokes reach each other, with no change on `vpca`, `vpcb` or the hosts: the whole isolation policy lives in the hub's route tables. That is why, in a real account, who may change transit gateway route tables matters as much as who may change security groups. Take both routes away again:

```on:tgw
configure terminal
vrf rt-spokes
 no ip route 10.1.0.0/16 10.255.1.0
 no ip route 10.2.0.0/16 10.255.2.0
end
```

```bash on:a1
ping -c 2 -W 1 10.2.1.10
```

```text
PING 10.2.1.10 (10.2.1.10) 56(84) bytes of data.

--- 10.2.1.10 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1047ms
```

```show
title: Which table each attachment reads
text: tgw's two route tables after Task 2, read for each ping in this Part and its "What if".
simplifies: rt-spokes is as show ip route vrf rt-spokes printed it, without its local /32s; rt-shared is Task 2's static routes, which the lab doesn't print. The B and C hosts' own routes are left out.
scene:
  type: table
  from: "platform-cloud-connect-transit, show ip route vrf rt-spokes on tgw, ping on a1 (Part 2)"
tables:
  "attachments":
    columns: [VPC, tgw port, reads table]
    rows:
      - [A, eth1, rt-spokes]
      - [B, eth2, rt-spokes]
      - [C, eth3, rt-shared]
  "rt-spokes (table 10)":
    columns: [prefix, via, out]
    rows:
      - [10.3.0.0/16, 10.255.3.0, "eth3 (vrf rt-shared)"]
      - [10.255.1.0/31, connected, eth1]
      - [10.255.2.0/31, connected, eth2]
  "rt-shared (table 20)":
    columns: [prefix, via, out]
    rows:
      - [10.1.0.0/16, 10.255.1.0, "eth1 (vrf rt-spokes)"]
      - [10.2.0.0/16, 10.255.2.0, "eth2 (vrf rt-spokes)"]
      - [10.3.0.0/16, 10.255.3.0, eth3]
simulate:
  - caption: a1 pings c1, 10.3.1.10. The packet arrives on eth1, A's attachment, so tgw looks in rt-spokes and finds C's range, leaked from rt-shared. 2 of 2 replies.
    mark: {attachments: {A: info}, "rt-spokes (table 10)": {10.3.0.0/16: ok}}
  - caption: c1's reply arrives on eth3, so tgw looks in rt-shared, which holds every VPC. 10.1.0.0/16 points back into rt-spokes' eth1.
    mark: {attachments: {A: null, C: info}, "rt-spokes (table 10)": {10.3.0.0/16: null}, "rt-shared (table 20)": {10.1.0.0/16: ok}}
  - caption: a1 pings b1, 10.2.1.10. rt-spokes has no route for it, only the /31 link to B, so tgw drops it silently. 0 of 2 replies.
    mark: {attachments: {C: null, A: bad}, "rt-shared (table 20)": {10.1.0.0/16: null}, "rt-spokes (table 10)": {10.255.2.0/31: muted}}
  - caption: What if B propagates into rt-spokes? Now a1's ping reaches b1, but b1's reply also arrives on an rt-spokes port, and rt-spokes has no route to A. Still 0 of 2.
    tables: {"rt-spokes (table 10)": {set: [[10.2.0.0/16, 10.255.2.0, eth2]]}}
    mark: {attachments: {A: null, B: bad}, "rt-spokes (table 10)": {10.255.2.0/31: null, 10.2.0.0/16: ok}}
  - caption: Add A's range as well, and the spokes reach each other, 2 of 2, with no change on any VPC or host. The whole policy lives in these tables.
    tables: {"rt-spokes (table 10)": {set: [[10.1.0.0/16, 10.255.1.0, eth1]]}}
    mark: {attachments: {B: ok, A: ok}, "rt-spokes (table 10)": {10.2.0.0/16: ok, 10.1.0.0/16: ok}}
  - caption: Take both routes away again and the isolation is back. 0 of 2.
    tables: {"rt-spokes (table 10)": {del: [10.2.0.0/16, 10.1.0.0/16]}}
    mark: {attachments: {A: null, B: null}}
```

```quiz
question: "a1 can reach c1 but not b1, though all three are attached to tgw. What enforces that?"
choices:
  - text: "Attachments A and B use route table rt-spokes, which has no route to 10.2.0.0/16 (or to 10.1.0.0/16)"
    correct: true
    why: "Isolation comes from what is missing in the table the ingress attachment is associated with, not from a filter."
  - text: "A firewall rule on tgw between eth1 and eth2"
    why: "There is no filter on tgw; remove the VRFs and a1 reaches b1 again, as in Part 1."
  - text: "rt-shared has no route to VPC B"
    why: "rt-shared has all three ranges; it is the table for attachment C, which is why c1's replies reach A and B."
```

## The real cloud against what we built

| | AWS Transit Gateway | Azure Virtual WAN hub | Google Cloud Network Connectivity Center | This lab |
|---|---|---|---|---|
| What it is | a regional router run by AWS | a Microsoft-managed hub virtual network | a hub with VPC and hybrid spokes | FRR on `tgw` |
| Route tables | many; each attachment associated with one | hub route tables; connections associate and propagate | route tables per hub; spokes in groups | Linux VRFs |
| Propagation | VPC CIDRs automatically, Virtual Private Network (VPN) and Direct Connect by Border Gateway Protocol (BGP) | similar, with labels | automatic for spokes in a group | static routes with `nexthop-vrf` |
| Isolation of spokes | separate tables | custom route tables | separate groups (star topology) | `rt-spokes` without A or B |
| VPC side | you add routes to `tgw-…` | the hub programs routes | automatic | `10.0.0.0/8` on each VPC router |

## Summary

- A transit gateway is a hub router: each VPC attaches once, so the number of links grows with the number of networks, not with the number of pairs.
- Two sets of routes matter. Each VPC's table must send traffic to the hub, and the hub's own tables decide which attachment a packet leaves by.
- Association chooses the table that packets from an attachment are looked up in; propagation puts an attachment's ranges into one or more tables.
- You attached three VPCs to a hub with one table, and every VPC reached every other.
- You then split the hub into a table for the spokes and one for the shared services. The spokes reached the shared VPC but not each other.
- That isolation is a missing route, not a filter, so one wrong propagation in each direction undoes it. You added both routes and the spokes could talk.
- Request and reply are looked up in different tables, and each table must hold a route for its own direction.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Transit gateway | a regional hub router the cloud runs for you | Concepts for this lab |
| Attachment | the object that lets a VPC route traffic to and from the hub | Scenario |
| Association | ties an attachment to the one table its packets are looked up in | Concepts for this lab |
| Propagation | puts an attachment's ranges into one or more of the hub's tables | Concepts for this lab |
| Spoke | a network attached to the hub, here the two business VPCs | Concepts for this lab |
| Blackhole route | a route that drops whatever matches it | Concepts for this lab |
| VRF | a separate routing table on one router; an interface in it does every lookup there | Concepts for this lab |
| Route leaking | a route in one VRF whose next hop is in another | Concepts for this lab |
| Shared services design | the spokes reach the shared VPC, and the shared VPC reaches every spoke | Part 2 |

## Verify

```console
labctl check platform-cloud-connect-transit
```

Then go on with **Next lab ▶**.

## Security lens

- A hub with one route table makes everything reach everything. That is the default AWS creates (a default route table with association and propagation on), and it's often left that way.
- Isolation here comes from missing routes, not from a firewall. A single wrong propagation (B into `rt-spokes`) silently joins A and B. Review the tables, not just the security groups: `show ip route vrf rt-spokes` here, `aws ec2 search-transit-gateway-routes` in AWS.
- To inspect traffic between spokes, put a firewall VPC in the shared table and point the spokes' default route at it (an "inspection VPC").

## Further consideration

1. VPC D is added with the range `10.1.128.0/17`, which overlaps A. What happens in `rt-shared`, and what would AWS do when D propagates?
2. Why does `rt-spokes` need the route to C even though C's reply table has routes to A and B?

## Background

**Where it came from.** Jeff Barr announced Amazon Web Services (AWS) Transit Gateway on 26 November 2018. He wrote that it was not uncommon for customers to have hundreds of VPCs, and that the existing options were strictly point-to-point, so the number of VPC-to-VPC connections grows quickly. At launch a gateway could take up to 5,000 VPC attachments, each handling up to 50 Gbit/s of bursty traffic, plus VPN connections, with Direct Connect planned for early 2019 ([Barr, 2018](https://aws.amazon.com/blogs/aws/new-use-an-aws-transit-gateway-to-simplify-your-network-architecture/)).

## Reference

- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): attachments and Availability Zones, appliance mode, route tables, "Each attachment can be associated with one route table", propagation of VPC CIDRs, no filtering of propagated routes, static over propagated, blackhole routes, route evaluation order, ECMP
- [AWS, *Transit Gateway pricing*](https://aws.amazon.com/transit-gateway/pricing/): hourly charge per attachment and a data processing charge per gigabyte sent from a VPC
- [AWS, *TransitGatewayRequestOptions*](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_TransitGatewayRequestOptions.html): default route table association and propagation enabled by default, Amazon side ASN 64512
- [AWS, *Transit Gateway quotas*](https://docs.aws.amazon.com/vpc/latest/tgw/transit-gateway-quotas.html): route tables, routes, attachments, bandwidth per VPC attachment, MTU 8500/1500, MSS clamping, PMTUD
- [AWS CLI, `search-transit-gateway-routes`](https://docs.aws.amazon.com/cli/latest/reference/ec2/search-transit-gateway-routes.html) (Security lens)
- [Microsoft Learn, *About virtual hub routing*](https://learn.microsoft.com/en-us/azure/virtual-wan/about-virtual-hub-routing): hub router, association, propagation, labels, None route table, static precedence
- [Google Cloud, *Network Connectivity Center overview*](https://docs.cloud.google.com/network-connectivity/docs/network-connectivity-center/concepts/overview) and [*Connectivity topologies*](https://docs.cloud.google.com/network-connectivity/docs/network-connectivity-center/concepts/connectivity-topologies): hubs, spokes, mesh and star, center and edge groups
- [FRR documentation, *Static Route Commands*](https://docs.frrouting.org/en/latest/static.html): `nexthop-vrf`, default distance 1; [*Zebra*](https://docs.frrouting.org/en/latest/zebra.html): the `show ip route` codes
- [Linux kernel, *Virtual Routing and Forwarding (VRF)*](https://docs.kernel.org/networking/vrf.html): VRF table, the l3mdev rule, connected and local routes moving on enslavement
- [Linux `net/ipv4/route.c`, `ip_error()`](https://github.com/torvalds/linux/blob/master/net/ipv4/route.c): ICMP net unreachable for a failed lookup, per-source rate limit
- Jeff Barr, [*New – Use an AWS Transit Gateway to Simplify Your Network Architecture*](https://aws.amazon.com/blogs/aws/new-use-an-aws-transit-gateway-to-simplify-your-network-architecture/), AWS News Blog, 26 November 2018 (point-to-point connections grow quickly; hub-and-spoke; 5,000 VPCs and 50 Gbit/s bursty per attachment at launch; VPN at launch, Direct Connect planned for early 2019)
