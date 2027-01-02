# Peering is not transitive

## Introduction

**What it is.** A peering connection joins two Virtual Private Clouds (VPCs) so their private addresses
reach each other directly over the provider's network, with no gateway and no Virtual Private Network
(VPN). It is not transitive: traffic may cross it only between the two VPCs it joins.

**The problem it solves.** Separate VPCs keep teams and accounts apart by default, and some of them still
need to talk. Peering is the simplest way to let two of them do so, and this lab's three teams find out
where it stops.

**Where it came from.** The cloud primer, `platform-cloud-primer`, tells how the VPC itself began, and the
series `platform-cloud-vpc` built one by hand. Amazon Web Services (AWS) announced VPC peering, non-transitive from the start, on 26 March 2014; a fold in the peering section of `platform-reading-cloud` tells that launch.

**Where this lab fits.** This is the first lab of the series `platform-cloud-connect` in the
`cloud-foundations` module. The next lab, `platform-cloud-connect-transit`, replaces the peerings with a
hub, and `platform-cloud-connect-hybrid-vpn` reaches a data center from that hub.

## Before you start

- The series that builds a Virtual Private Cloud (VPC) by hand: route tables, the longest prefix match, and why each side of a connection needs a route.
- The routing lessons: a static route on an FRR router, and how to read its routing table.
- Ping and traceroute: time to live, and the error a router sends when it runs out.

## Scenario

Three teams each have their own Virtual Private Cloud (VPC): A runs the shop, B the warehouse system, C the shared services (logging, Domain Name System (DNS), monitoring). A and B must talk; B and C must talk. Someone suggests the cheapest wiring: peer A with B and B with C, and let B "pass things along". In this lab you build both peerings and test that idea. `platform-cloud-vpc` built the inside of one VPC; here each VPC is one FRR router (its route table) and one virtual machine (VM).

| VPC | Range | Router | VM | Peering connections |
|---|---|---|---|---|
| A | `10.1.0.0/16` | `vpca` | `a1` `10.1.1.10` | `pcx-ab` on `eth2` |
| B | `10.2.0.0/16` | `vpcb` | `b1` `10.2.1.10` | `pcx-ab` on `eth2`, `pcx-bc` on `eth3` |
| C | `10.3.0.0/16` | `vpcc` | `c1` `10.3.1.10` | `pcx-bc` on `eth2` |

The peering links have `/31` addresses (`10.255.12.0/31`, `10.255.23.0/31`) so FRR has a next hop; a real peering connection has none, and a route names the connection (`pcx-…`) instead. A `/31` holds exactly two addresses, and on a point-to-point link both are usable host addresses, with no network or broadcast address to waste (Request for Comments (RFC) 3021). The transit gateway, the customer gateway `onprem` and `o1` are for the next two labs.

## Concepts for this lab

**A peering connection — what it buys us and what it costs.** A peering connection joins two VPCs so their private addresses reach each other directly over the provider's network, with no gateway, no Virtual Private Network (VPN) and no bandwidth bottleneck. You request it from one VPC, the owner of the other accepts, and then *each side* adds routes to the other's range pointing at the connection.

The ranges must not overlap, since a route can't tell two copies of `10.1.0.0/16` apart. The trade-off is that peering is strictly point-to-point: it is one peering for two networks and n(n-1)/2 for n networks, a *full mesh*.

**Requested, accepted, then routed.** In Amazon Web Services (AWS) a peering connection moves through states you can see in the console: `pending-acceptance` while the other owner decides (an unanswered request expires after 7 days), briefly `provisioning`, then `active`. `active` only means traffic *may* flow, "provided that your security groups and route tables allow" it. The connection adds no routes by itself. You add them, and the route's target is the connection: destination `10.2.0.0/16`, target `pcx-…`.

A VPC route table picks a route the way every router does, by longest prefix match: of all the routes whose range contains the destination, the most specific one wins.

A route table is one-way. The table in VPC A decides where packets *from* A go; it says nothing about the replies. That is why a peering needs a route on each side, and why Part 1 asks you to predict what one missing route does.

<details class="deeper"><summary>Going deeper: what else AWS says about a peering connection</summary>

A peering connection is not a box you could find in a rack. AWS "uses the existing infrastructure of a VPC to create a VPC peering connection; it is neither a gateway nor a VPN connection", so there is no device to size and no single path to fail. The limits that matter in practice:

- **How many.** 50 active peering connections per VPC by default, adjustable up to 125 ([AWS, peering quotas](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-connection-quotas.html)), and at most one peering connection between the same two VPCs.
- **No transit of any kind.** Besides the A–B–C case in this lab, VPC B can't use VPC A's internet gateway, Network Address Translation (NAT) device, VPN, Direct Connect or Amazon S3 gateway endpoint (the *edge-to-edge* rule).
- **Replies follow your routes, not the request.** AWS does not support unicast Reverse Path Forwarding (uRPF) on peering connections and does not send a reply back the way the request came. If you peer with two VPCs that use the same range, a reply goes wherever *your* longest-prefix route for that range points, which may be the wrong VPC. AWS's fix is more specific routes (a subnet or a single host) per peering.
- **Packet size.** The Maximum Transmission Unit (MTU) across a peering is 9001 bytes inside one Region and 8500 bytes between Regions.
- **Cost and encryption.** Creating a peering is free. Traffic that stays in one Availability Zone is free; traffic that crosses zones or Regions is charged. Traffic between Regions is encrypted and stays on the AWS backbone.
- **DNS.** You can't query the Amazon DNS server in the peer VPC. By default an instance's public DNS hostname resolves to its public address even from the peer VPC; with DNS resolution turned on for the peering it resolves to the private address. Between Regions, or when a VPC uses addresses outside the RFC 1918 private ranges, you need that option before the peer's private hostnames resolve to private addresses at all.

</details>

<details class="deeper"><summary>Going deeper: how Azure and Google Cloud do peering</summary>

The rule is the same everywhere; who adds the routes is not.

**Azure virtual network (VNet) peering** is made of two links, one created from each side; the peering shows *Connected* once both exist, and *Disconnected* if one is deleted. Azure then adds the routes for you: every subnet in each VNet gets a system route with next hop type **Virtual network peering** for each address range of the peer. So the one-sided mistake of Part 1 can't happen the same way in Azure.

Microsoft states there is no extra bandwidth limit on a peering; bandwidth is limited only by the virtual machine size. *Gateway transit* lets one peered VNet use the other's VPN or ExpressRoute gateway, and a VNet can enable **Use Remote Gateway** on only one of its peerings.

**Google Cloud VPC Network Peering** exchanges routes, not links: "Subnet routes, except for IPv4 subnet routes using privately used public IPv4 addresses, are always exchanged". Static and dynamic ("custom") routes cross only if one side exports them (`--export-custom-routes`) and the other imports them (`--import-custom-routes`). No subnet range may match, contain or fit inside a subnet range of the peer. Firewall rules are not exchanged: each network still filters its own traffic.

</details>

**Not transitive.** All three clouds say it plainly. AWS: "VPC peering does not support transitive peering relationships." Microsoft Azure: "Transitive peering is not supported." Google Cloud: "VPC Network Peering does not provide transitive routing." A packet may cross a peering connection only if its source is in one of the two peered VPCs and its destination is in the other. B is not a router for A's traffic; B is a destination.

None of the three providers' documentation says why peering is not transitive. Each states the behavior and the workaround: peer the two networks directly, or use a hub such as a transit gateway.

AWS extends the rule to *edge-to-edge* routing: VPC B can't use VPC A's internet gateway, Network Address Translation (NAT) gateway, VPN or Direct Connect through a peering either.

The providers document the rule but not how their fabric enforces it, so this lab copies the observable result, not the internals.

**How this lab enforces it.** The rule lives in the provider's fabric, so here it lives on each VPC router as an nftables filter on its peering ports, already in place. nftables is the Linux kernel's packet filter. Its rules sit in *chains*, and a chain is attached to a *hook*, a point on the packet's path through the kernel. This chain uses the `forward` hook, which sees only packets the router routes from one interface to another; packets addressed to `vpcb` itself take the `input` hook and never meet these rules.

```bash on:vpcb
nft list chain inet peering forward
```

```text
table inet peering {
	chain forward {
		type filter hook forward priority filter; policy accept;
		iifname @peering_links ip daddr != 10.2.0.0/16 counter packets 0 bytes 0 drop comment "peering is not transitive: not for this VPC"
		oifname @peering_links ip saddr != 10.2.0.0/16 counter packets 0 bytes 0 drop comment "peering is not transitive: not from this VPC"
	}
}
```

A packet that arrives on a peering link must be *for* VPC B; a packet leaving on one must be *from* VPC B.

Read the first rule left to right: `iifname @peering_links` matches when the ingress interface's name is in the named set `peering_links` (`eth2` and `eth3`), `ip daddr != 10.2.0.0/16` when the destination address is outside VPC B, and then `counter` counts the packet and its bytes and `drop` discards it. The second rule does the same with `oifname`, the egress interface, and the source address.

`drop` sends nothing back; nftables has a separate `reject` statement for that. Anything that matches neither rule falls through to the chain's `policy accept` and is routed normally.

| Packet on `vpcb` | Ingress | Egress | Rule 1 (for B?) | Rule 2 (from B?) | Result |
|---|---|---|---|---|---|
| `a1` → `b1` | `eth2` (pcx-ab) | `eth1` | destination in B | egress not a peering | forwarded |
| `b1` → `c1` | `eth1` | `eth3` (pcx-bc) | ingress not a peering | source in B | forwarded |
| `a1` → `c1` | `eth2` (pcx-ab) | `eth3` (pcx-bc) | destination outside B: **drop** | (never reached) | dropped |

```mermaid
flowchart LR
  A["VPC A"] ---|pcx-ab| B["VPC B"]
  B ---|pcx-bc| C["VPC C"]
  A -.-x|"no path through B"| C
```

## Part 1 — Peer A with B

**Predict.** You add only the route on `vpca` (10.2.0.0/16 through `pcx-ab`) and ping `b1` from `a1`. What happens to the echo request, and to the reply?

```show
title: A peering needs a route on both sides
text: Simulated, step by step. pcx-ab is the link between vpca and vpcb; a route table on each side decides whether it is used.
start:
  ports:
    vpca:eth2: {text: "pcx-ab", tone: info}
    vpcb:eth2: {text: "pcx-ab", tone: info}
simulate:
  - caption: Before the task. a1 pings b1. vpca has no route for 10.2.0.0/16 (only its own subnet and the blackhole for its own range), so it drops the echo request.
    send:
      - {path: [a1, vpca], label: "10.1.1.10 → 10.2.1.10", color: "#c92a2a", drop: "no route"}
  - caption: Add the route on vpca only. The echo request now crosses pcx-ab and reaches b1.
    ports: {vpca:eth2: {text: "pcx-ab: 10.2/16", tone: ok}}
    send:
      - {path: [a1, vpca, vpcb, b1], label: "echo request", color: "#e8590c"}
  - caption: b1 replies, but vpcb has no route for 10.1.0.0/16. The reply is dropped in VPC B, and a1 sees 100% loss.
    send:
      - {path: [b1, vpcb], label: "echo reply", color: "#c92a2a", drop: "no route"}
  - caption: Add the route on vpcb too. Now both directions have a route, and the reply crosses pcx-ab.
    ports: {vpcb:eth2: {text: "pcx-ab: 10.1/16", tone: ok}}
    send:
      - {path: [b1, vpcb, vpca, a1], label: "echo reply", color: "#c2255c"}
```

**Task 1.** Add a route through `pcx-ab` on both sides.

```on:vpca
configure terminal
ip route 10.2.0.0/16 10.255.12.1
end
```

```vendors
ios-xe:
  cmd: ip route 10.2.0.0 255.255.0.0 10.255.12.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios/iproute_pi/command/reference/iri_book/iri_pi1.html
junos:
  cmd: set routing-options static route 10.2.0.0/16 next-hop 10.255.12.1
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/topic-map/policy-static-routing.html
```

```on:vpcb
configure terminal
ip route 10.1.0.0/16 10.255.12.0
end
```

```bash on:a1
ping -c 2 10.2.1.10
```

```on:vpca
show ip route 10.2.0.0/16
```

```vendors
ios-xe:
  cmd: show ip route 10.2.0.0 255.255.0.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios/iproute_pi/command/reference/iri_book/iri_pi2.html
junos:
  cmd: show route 10.2.0.0/16
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
sros:
  cmd: show router route-table 10.2.0.0/16
  doc: https://documentation.nokia.com/sar/24-4-1/books/services/show-router-commands.html
```
```text
PING 10.2.1.10 (10.2.1.10) 56(84) bytes of data.
64 bytes from 10.2.1.10: icmp_seq=1 ttl=62 time=0.131 ms
64 bytes from 10.2.1.10: icmp_seq=2 ttl=62 time=0.105 ms

--- 10.2.1.10 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1003ms
rtt min/avg/max/mdev = 0.105/0.118/0.131/0.013 ms
Routing entry for 10.2.0.0/16
  Known via "static", distance 1, metric 0, best
  Last update 00:03:38 ago
  * 10.255.12.1, via eth2, weight 1
```

`Last update` is the route's age and the ping's `time` its total run time, so both will differ on yours.

```show
title: "Live: pings across pcx-ab"
text: "Live: ICMP on vpcb's end of pcx-ab, after Task 1. Start the card, then run a1 pings b1, c1 and o1. Only the pings to b1 cross this link both ways; the destinations in other networks have no route yet."
live:
  link: vpcb:eth2
  filter: ICMP
  after: 1
```

### What happened

With only `vpca`'s route, the request reached `b1`, but `vpcb` had no route back to `10.1.0.0/16`, so the reply died. A peering connection is just the cable: each side's route table decides whether to use it. In AWS the same mistake looks the same: the peering shows *active*, and nothing flows until both route tables point at it.

```quiz
question: "vpca has a route to 10.2.0.0/16 through pcx-ab, but vpcb has none back. What happens to a1's ping of b1?"
choices:
  - text: "The request reaches b1, but the reply has no route back, so the ping fails"
    correct: true
    why: "A peering connection carries nothing by itself: each side's route table has to point at it."
  - text: "The peering connection carries the reply automatically"
    why: "In AWS you add routes on both sides; until then the connection is active and nothing flows."
  - text: "The request is dropped by the non-transitive rule"
    why: "The packet is from A and for B, exactly what pcx-ab allows; the reply simply has no route."
```

## Part 2 — Peer B with C, then try A to C

**Task 2.** Peer B with C the same way, through `pcx-bc`.

```on:vpcb
configure terminal
ip route 10.3.0.0/16 10.255.23.1
end
```

```on:vpcc
configure terminal
ip route 10.2.0.0/16 10.255.23.0
end
```

```bash on:b1
ping -c 2 10.3.1.10
```

```text
PING 10.3.1.10 (10.3.1.10) 56(84) bytes of data.
64 bytes from 10.3.1.10: icmp_seq=1 ttl=62 time=0.163 ms
64 bytes from 10.3.1.10: icmp_seq=2 ttl=62 time=0.138 ms

--- 10.3.1.10 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1043ms
rtt min/avg/max/mdev = 0.138/0.150/0.163/0.012 ms
```

Now B reaches both. **Predict.** Add the obvious routes for A to reach C through B (below). `vpcb` already has routes to both A and C. Will `a1` reach `c1`? If not, which node drops the packet, and which of its two rules?

```show
title: B is a destination, not a transit
text: Simulated, step by step. The routes are all there; the peering rule is what stops it.
start:
  ports:
    vpcb:eth2: {text: "pcx-ab", tone: info}
    vpcb:eth3: {text: "pcx-bc", tone: info}
simulate:
  - caption: a1 sends to c1. vpca's new route sends 10.3.0.0/16 into pcx-ab.
    send:
      - {path: [a1, vpca, vpcb], label: "10.1.1.10 → 10.3.1.10", color: "#e8590c"}
  - caption: vpcb would forward it into pcx-bc, but the packet arrived on a peering link and is not for VPC B.
    send:
      - {from: vpcb, to: vpcc, label: "10.1.1.10 → 10.3.1.10", color: "#c92a2a", drop: "not for VPC B"}
  - caption: b1's own traffic is fine either way. It comes from VPC B, so both peerings carry it.
    send:
      - {path: [b1, vpcb, vpcc, c1], label: "10.2.1.10 → 10.3.1.10", color: "#e8590c"}
```

### What if A routes to C through B?

```on:vpca
configure terminal
ip route 10.3.0.0/16 10.255.12.1
end
```

```on:vpcc
configure terminal
ip route 10.1.0.0/16 10.255.23.0
end
```

```bash on:a1
ping -c 2 -W 1 10.3.1.10
traceroute -n -q1 -w1 -m4 10.3.1.10
```

```text
PING 10.3.1.10 (10.3.1.10) 56(84) bytes of data.

--- 10.3.1.10 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1000ms
traceroute to 10.3.1.10 (10.3.1.10), 4 hops max, 60 byte packets
 1  10.1.1.1  0.152 ms
 2  10.255.12.1  0.124 ms
 3  *
 4  *
```

```bash on:vpcb
nft list chain inet peering forward
```

```text
table inet peering {
	chain forward {
		type filter hook forward priority filter; policy accept;
		iifname @peering_links ip daddr != 10.2.0.0/16 counter packets 4 bytes 288 drop comment "peering is not transitive: not for this VPC"
		oifname @peering_links ip saddr != 10.2.0.0/16 counter packets 0 bytes 0 drop comment "peering is not transitive: not from this VPC"
	}
}
```

The packets reached `vpcb` (hop 2) and stopped: they arrived on `pcx-ab` with a destination outside VPC B. The counter adds up exactly: 2 echo requests of 84 bytes (a 20-byte Internet Protocol (IP) header, an 8-byte Internet Control Message Protocol (ICMP) header and 56 bytes of data) plus the 2 traceroute probes for hops 3 and 4, at 60 bytes each, make 4 packets and 288 bytes.

Why does hop 2 answer at all, if `vpcb` drops the traffic? Linux checks the Time To Live (TTL) before the forward hook. The probe sent with TTL 2 reaches `vpcb` with TTL 1, so the kernel answers "time exceeded" and never forwards it. That reply is generated by `vpcb` itself, and so it leaves through the output hook, not the forward chain. The probe with TTL 3 arrives with TTL 2, passes the TTL check, is decremented, and only then meets the forward chain, which drops it without a word: `*`.

<details class="deeper"><summary>Going deeper: the order inside the Linux forwarding path</summary>

In `net/ipv4/ip_forward.c`, `ip_forward()` does three things in this order: if the TTL is 1 or less it jumps to `too_many_hops`, which sends ICMP time exceeded; otherwise it decrements the TTL with `ip_decrease_ttl()`; then it hands the packet to `NF_HOOK(NFPROTO_IPV4, NF_INET_FORWARD, …)`, where the `forward` chains run. So a filter in the forward hook can never hide the hop that drops: traceroute always shows the filtering router's address, and then stars. The drop itself is silent because the rule says `drop`; with `reject` the same router would answer each probe with an ICMP error instead.

</details>

Remove the two routes before you go on, so the checks see the lab as Task 2 left it:

```on:vpca
configure terminal
no ip route 10.3.0.0/16 10.255.12.1
end
```

```on:vpcc
configure terminal
no ip route 10.1.0.0/16 10.255.23.0
end
```

To connect A and C you need a third peering, `pcx-ac`. Three VPCs need 3 peerings for a full mesh; *n* VPCs need *n*(*n*−1)/2, so 50 VPCs need 1,225, each with routes on both sides. That arithmetic is why the next lab builds a hub.

It also collides with the quota: at 50 peerings per VPC by default (125 at most), a full mesh in AWS stops at 51 VPCs, or 126 with the raised quota.

```quiz
question: "vpcb has routes to both VPC A and VPC C. Why can't a1 reach c1 through B?"
choices:
  - text: "A peering connection only carries packets whose source and destination are the two VPCs it joins"
    correct: true
    why: "The packet arrived on pcx-ab with a destination outside VPC B, and the peering rule dropped it."
  - text: "vpcb has no route to 10.3.0.0/16"
    why: "Task 2 added it, which is why b1 reaches c1."
  - text: "The TTL runs out at vpcb"
    why: "The traceroute shows the packet reached vpcb at hop 2 and stopped there, which is a drop, not an expired TTL."
```

## The real cloud against what we built

| | AWS VPC peering | Azure VNet peering | Google Cloud VPC Network Peering | This lab |
|---|---|---|---|---|
| Transitive | no | no (unless a hub with a network virtual appliance or gateway transit) | no | no: nftables on each peering port |
| Routes | you add them on both sides, target `pcx-…` | added automatically | exchanged automatically (subnet routes; custom routes optional) | static routes in FRR, both sides |
| Overlapping ranges | not allowed | not allowed | not allowed | would break the routes |
| Edge-to-edge (use the peer's gateway) | not supported | gateway transit, as an option | custom route export, as an option | not built |
| Addresses on the link | none | none | none | a `/31` per peering, for FRR's next hop |

Azure's *gateway transit* lets a peered virtual network use the hub's VPN gateway: "you can also configure the gateway in the peered virtual network as a transit point to an on-premises network". It is a feature you turn on per peering, not transitivity in general.

## Summary

- A peering connection joins two VPCs so their private addresses reach each other directly. Their ranges must not overlap.
- The connection adds no routes by itself in AWS. Each side needs a route to the other's range, because a route table decides only for packets leaving its own VPC.
- You peered A with B and B with C, and both pairs could ping each other once both sides had their routes.
- Peering is not transitive: a packet may cross only if its source is in one of the two peered VPCs and its destination is in the other.
- You added routes from A to C through B, and B's router still dropped the packets. A counter on the filter matched the packets you sent.
- A full mesh needs a peering for every pair of networks, 1,225 for 50 VPCs, which is why the next lab builds a hub.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Peering connection | joins two VPCs directly over the provider's network, with no gateway between them | Concepts for this lab |
| Transitive | passing traffic on from one peer to another, which peering does not do | Concepts for this lab |
| Edge-to-edge routing | using a peer's internet gateway, NAT or VPN through the peering, which AWS does not support | Concepts for this lab |
| Full mesh | one peering for every pair of networks | Concepts for this lab |
| Longest prefix match | of all routes that contain the destination, the most specific one wins | Concepts for this lab |
| Chain | a list of nftables rules, attached to a hook | Concepts for this lab |
| Hook | a point on a packet's path through the kernel where rules can run | Concepts for this lab |
| Gateway transit | an Azure option that lets one peered network use the other's VPN gateway | Concepts for this lab |

## Verify

```console
labctl check platform-cloud-connect-peering
```

Then go on with **Next lab ▶**.

## Security lens

- Peering is often treated as "private, so trusted". It is a path into your VPC from another team's: their compromised VM reaches yours as directly as a neighbor does. Security groups still apply on both sides; use them.
- Non-transitivity is a security property too: a partner you peer with can't reach your other peers through you.
- Notice it: the drop counters here, VPC Flow Logs in AWS. Unexpected traffic from a peered range is worth an alert.

## Further consideration

1. Two VPCs were both created with `10.0.0.0/16`, the console default. What are your options when they now need to talk?
2. Peering has no bandwidth bottleneck and no per-gigabyte hub charge. When would you keep a direct peering even after the transit gateway of the next lab exists?

## Reference

- [AWS, *How VPC peering connections work*](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html): request and accept, routes on both sides, lifecycle states and the 7-day expiry, limitations (overlap, transitive, edge-to-edge, one peering per pair, no uRPF, Amazon DNS, MTU 9001/8500); [*Unsupported VPC peering configurations*](https://docs.aws.amazon.com/vpc/latest/peering/invalid-peering-configurations.html) (transitive peering)
- [AWS, *What is VPC peering?*](https://docs.aws.amazon.com/vpc/latest/peering/what-is-vpc-peering.html): "neither a gateway nor a VPN connection", no bandwidth bottleneck, inter-Region encryption, pricing
- [AWS, *VPC peering connection quotas*](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-connection-quotas.html): 50 active peerings per VPC, adjustable to 125
- [AWS, *VPC peering configurations with specific routes*](https://docs.aws.amazon.com/vpc/latest/peering/peering-configurations-partial-access.html): longest prefix match, "Routing for response traffic"
- [Microsoft Learn, *Azure Virtual Network FAQ*, VNet peering](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-faq): "Transitive peering is not supported", no overlap, Connected/Disconnected links, no bandwidth limit, Use Remote Gateway on one peering only
- [Microsoft Learn, *Virtual network peering*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-peering-overview): gateway transit, system routes with next hop type Virtual network peering
- [Google Cloud, *VPC Network Peering*](https://docs.cloud.google.com/vpc/docs/vpc-peering): "does not provide transitive routing", subnet routes always exchanged, custom route import/export, overlap rule, firewall rules not exchanged
- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021.html): 31-bit prefixes on point-to-point links
- [FRR documentation, *Static Route Commands*](https://docs.frrouting.org/en/latest/static.html): `ip route`, distance 1
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): sets referenced with `@`, `iifname`/`oifname`, `counter`, `drop` and `reject`, chain policy; [nftables wiki, *Netfilter hooks*](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): which packets the `forward` hook sees
- [Linux `net/ipv4/ip_forward.c`](https://github.com/torvalds/linux/blob/master/net/ipv4/ip_forward.c): TTL check and decrement before the `NF_INET_FORWARD` hook
- AWS, [*Amazon VPC peering connection quotas*](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-connection-quotas.html) (50 active peering connections per VPC by default, up to 125)
