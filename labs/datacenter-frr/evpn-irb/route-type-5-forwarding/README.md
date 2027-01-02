# EVPN Route Type 5 and inter-subnet forwarding

## Introduction

**The routing layer in brief.** Each leaf is the gateway for its own servers, each tenant has its
own routing table on every leaf, and a routed tunnel joins those tables. The first lab of this
series, `dc-evpn-irb-anycast-gateways`, tells where distributed gateways came from.

**The problem: hosts, not subnets.** Ethernet Virtual Private Network (EVPN) Route Type 2
advertises single hosts: a Media Access Control (MAC) address and one Internet Protocol (IP)
address, inside a stretched Layer 2 segment. A leaf that routes for a tenant needs whole subnets,
and later routes from outside the fabric too. Route Type 5, the IP Prefix Route, carries those.

**Where it came from.** The first draft of Route Type 5 is from July 2013. It came from engineers at Alcatel-Lucent, Nuage Networks and Bloomberg, and it became Request for Comments (RFC) 9136 in October 2021.

**What came before it.** The older Border Gateway Protocol (BGP) routes for private networks are described in [RFC 4364 §1](https://www.rfc-editor.org/rfc/rfc4364.html#section-1), from February 2006. The draft gives two aims for using one address family instead: to keep control-plane load low on top-of-rack switches and hypervisors, and to simplify operations ([Rabadan et al., 2013, §1.2](https://www.ietf.org/archive/id/draft-rabadan-l2vpn-evpn-prefix-advertisement-00.txt)).

**Where this lab fits.** This is the last of four labs in the EVPN routing series of the data
center module. You advertise each leaf's tenant subnet as a Route Type 5 route and watch `h1` route
to `h2` across the routed tunnel. After it, the multihoming reading `dc-reading-evpn-multihoming`
and later the border leaf series, starting with `dc-border-leaf-vrf-lite-handoff`, build on this
tenant.

## Before you start

- `dc-evpn-irb-symmetric-irb-l3vni-frr`: symmetric Integrated Routing and Bridging (IRB), the routed tunnel `vxlan50000`, and the Router's MAC (RMAC).
- From the earlier labs in this module: Route Types 2 and 3, route distinguishers and Route Targets, route reflectors that leave the next hop alone, and overlay sessions that use a local Autonomous System (AS) number.
- From routing basics: longest prefix match, and how traceroute uses the Time to Live (TTL).

## Scenario

`leaf1` and `leaf2` now have a Layer 3 Virtual Extensible LAN (VXLAN) Network Identifier (L3 VNI), `50000`. It is mapped to Virtual Routing and Forwarding (VRF) instance `tenant-a`. But neither leaf has advertised its tenant subnet into Ethernet Virtual Private Network (EVPN) yet. In this lab you start Border Gateway Protocol (BGP) for VRF `tenant-a` and export its subnets as **Route Type 5** prefixes. Then you watch `h1` route to `h2` over L3 VNI `50000`.

| Node | Local subnet | L3 VNI | BGP instance for the VRF | Route Target |
|------|--------------|--------------|--------------|------|
| `leaf1` | `192.168.10.0/24` (`h1` `.10`) | `50000` | `router bgp 65101 vrf tenant-a` | `65500:50000` |
| `leaf2` | `192.168.20.0/24` (`h2` `.20`) | `50000` | `router bgp 65102 vrf tenant-a` | `65500:50000` |

## Concepts for this lab

Your L3 VNI (`vxlan50000` in `br50000`, VNI `50000`) is mapped to VRF `tenant-a` on both leaves. Here you turn on **EVPN Route Type 5** to exchange tenant subnets across the fabric. For the full symmetric IRB architecture, read `dc-reading-evpn-irb-border`.

### EVPN Route Type 5 and the interface-less IP-VRF model

**The problem.** Route Type 2 advertises single hosts: a Media Access Control (MAC) address and a `/32` Internet Protocol (IP) address, inside a stretched Layer 2 segment. But `leaf1` needs to reach a whole subnet on `leaf2`.

**The fix.** **Request for Comments (RFC) 9136** adds **EVPN Route Type 5, the IP Prefix Route**. It advertises whole IP prefixes directly between IP-VRFs. That covers `/24` subnets, summaries, default routes, and external prefixes learned at border leaves.

**Why not a Type 2 route with a shorter mask?** Type 2 already has a length field for its IP address, so it looks possible. The trouble is that a Type 2 route is always about a MAC as well. Picture two firewalls sharing one address, with 1,000 prefixes behind them. If each prefix were tied to the active firewall's MAC, a failover would mean withdrawing 1,000 routes and advertising 1,000 new ones. With a separate route type, the prefixes point at the shared address and stay put. A single Type 2 route says which firewall holds that address now ([RFC 9136 §2.2](https://www.rfc-editor.org/rfc/rfc9136.html#section-2.2)).

There is another reason. When a MAC shows up in two places, EVPN takes it as a host that moved. A prefix advertised from two places is no move at all, just two ways to get there ([Rabadan et al., 2013, §1.3](https://www.ietf.org/archive/id/draft-rabadan-l2vpn-evpn-prefix-advertisement-00.txt)).

**Why not the VPN routes that already existed?** BGP could carry a tenant's prefixes between VRFs long before EVPN. But data center tunnels such as VXLAN carry Ethernet frames, which those routes weren't built for. And data center operators wanted a single BGP address family for all addresses inside the data center ([Rabadan et al., 2013, §1.2](https://www.ietf.org/archive/id/draft-rabadan-l2vpn-evpn-prefix-advertisement-00.txt)).

**How FRR uses it.** FRRouting (FRR) uses the **interface-less IP-VRF-to-IP-VRF** model of RFC 9136 §4.4.1, explained further down. Each leaf exports the routes in its VRF's BGP table as Route Type 5 Network Layer Reachability Information (NLRI), the part of a BGP update that names what can be reached. For `leaf2`'s subnet, a route carries:

- its **Route Distinguisher (RD)**, `10.255.0.12:3`
- the **IP prefix and its length**, `192.168.20.0/24`
- the 24-bit **L3 VNI `50000`**, in the **Multiprotocol Label Switching (MPLS) Label** field

**What the receiver needs, and where it finds it.** In the interface-less model, the Ethernet Segment Identifier (ESI) and Gateway IP Address fields are all zeros. The receiver needs no extra overlay lookup (a search for a second EVPN route that says where to send the packet), because the route already carries everything:

| The receiver needs | It finds it in |
|---|---|
| the outer destination address | the BGP next hop `10.255.0.12`, the egress VXLAN Tunnel Endpoint (VTEP) |
| which VRF imports the route | the Route Target `65500:50000` |
| the inner destination MAC | the **Router's MAC** extended community (RFC 9135 §8.1), with `leaf2`'s RMAC |
| how to encapsulate | the VXLAN encapsulation community (`ET:8`, tunnel type 8, [RFC 8365 §11](https://www.rfc-editor.org/rfc/rfc8365.html#section-11)) |
| the VNI | the MPLS Label field, `50000` |

```figure
type: header
title: EVPN Route Type 5, IP Prefix, IPv4 variant, from leaf2
note: "Layout from RFC 9136 §3.1."
fields:
  - {name: Route Type, bits: 8, value: 5, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 34, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.12:3", about: "Makes routes from different VRFs and leaves unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:00:00:00:00:00:00:00:00:00", about: "In Type 5, a pointer to the server link (Ethernet Segment) behind which the prefix sits; all zeros when not used that way, as here"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: IP Prefix Length, bytes: 1, value: 24, about: "Prefix length in bits"}
  - {name: IP Prefix, bytes: 4, value: "192.168.20.0", highlight: true, about: "The IPv4 subnet being advertised"}
  - {name: Gateway IP Address, short: Gateway IP, bytes: 4, value: "0.0.0.0", about: "Overlay next hop; all zeros in the interface-less model"}
  - {name: MPLS Label, bytes: 3, value: 50000, highlight: true, about: "Carries the Layer 3 VNI of the IP-VRF"}
```

**Why "interface-less"?** The two IP-VRFs are joined directly by the tunnel, with no extra bridge domain and gateway interface in between ([RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1)). That keeps the route self-contained, and it has a price.

Every prefix is tied to the leaf that advertised it. If 1,000 prefixes move to another leaf, 1,000 routes change. The other models avoid that by pointing the prefix at something inside the tenant's network, as in the firewall example. RFC 9136 calls that indirection necessary for fast convergence when the thing pointed at fails ([RFC 9136 §3.2](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.2)). In this lab each subnet sits on its own leaf, so there is nothing else to point at.

### Three pieces of FRR configuration

FRR splits the job into a BGP instance per VRF, with three parts:

1. **`router bgp 65101 vrf tenant-a`** creates BGP for the VRF. Here it uses the same Autonomous System (AS) as the main instance and shares its EVPN sessions. The VRF instance has no neighbors of its own here. Its `bgp router-id 10.255.0.11` also sets the RD, `<router-id>:<number>`.
2. **`redistribute connected`** under `address-family ipv4 unicast` puts the VRF's connected subnet (`192.168.10.0/24` on `br10`) into the VRF's BGP table. Nothing reaches EVPN that is not in this table first.
3. **`advertise ipv4 unicast`** under `address-family l2vpn evpn` exports the best routes in the VRF's BGP table as Route Type 5. Routes that came in from EVPN are left out, so leaf1 never offers leaf2's subnet as its own (read in the [FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn.c), not tested). Without it, FRR sends no Type 5 at all (SR Linux exports its connected subnets automatically).

The route targets go in the same `l2vpn evpn` section. FRR would derive them automatically, as `<AS>:<L3 VNI>`. Each leaf is its own AS in this fabric (`65101`, `65102`), so the automatic targets would be `65101:50000` and `65102:50000`.

FRR 10.4 compares only the part after the colon when it matches automatic L3 route targets, so those might import anyway (read in the [FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn.c), not tested). This lab sets both leaves to the explicit `65500:50000` (the overlay AS), so the match doesn't depend on that, and the targets look like the L2 VNIs' `65500:10010` and `65500:10020`.

### The overlay sessions that carry Type 5

The Type 5 routes travel on the leaf-to-spine iBGP sessions in AS `65500`. FRR builds them with `neighbor evpn-overlay local-as 65500 no-prepend replace-as`. Each leaf speaks AS `65500` on these sessions only, while its underlay sessions stay in `65101` or `65102`.

FRR reports such a session as `external link`, because the router's own AS is not `65500`. Yet the spines treat the leaves as route-reflector clients. The routes arrive with `localpref 100`, `Originator` and `Cluster list`, exactly as on iBGP.

```show
title: From connected subnet to Type 5, three steps on leaf2
text: Simulated. How 192.168.20.0/24 reaches leaf1's VRF tenant-a.
tables:
  "leaf2: BGP table, vrf tenant-a":
    columns: [prefix, source]
    rows: []
  "leaf1: VRF tenant-a":
    columns: [prefix, next hop]
    rows:
      - [192.168.10.0/24, br10]
simulate:
  - caption: router bgp 65102 vrf tenant-a with redistribute connected puts br20's subnet into the VRF's BGP table. Nothing reaches EVPN without passing through this table.
    tables: {"leaf2: BGP table, vrf tenant-a": {set: [[192.168.20.0/24, connected]]}}
  - caption: advertise ipv4 unicast exports it as a Type 5, RD 10.255.0.12:3, label VNI 50000, next hop 10.255.0.12, RT 65500:50000, and leaf2's RMAC.
    send: [{path: [leaf2, spine1, leaf1], label: "type 5 · 192.168.20.0/24", color: "#1c7ed6"}]
  - caption: leaf1's tenant-a imports 65500:50000, installs the prefix, and zebra programs leaf2's RMAC as the neighbor for VTEP 10.255.0.12.
    tables: {"leaf1: VRF tenant-a": {set: [[192.168.20.0/24, "10.255.0.12 · VNI 50000"]]}}
```

### Type 2 host routes join in

Once the VRF has route targets, a second kind of route arrives too. Each leaf sends Route Type 2 MAC+IP routes for its hosts, learned from Address Resolution Protocol (ARP) on the bridge. These now carry both the L2 VNI's route target and the VRF's `65500:50000`, plus the RMAC.

So `leaf1` imports `h2`'s `192.168.20.20/32` from `leaf2`'s Type 2 route into `tenant-a`, next to the Type 5 `/24`. Longest match picks the `/32` for `h2`. The `/24` covers hosts the remote leaf hasn't heard from yet (silent hosts).

The prefix is the half you can't leave out. Say nobody has heard from h2 yet, so no host route for it exists. leaf1 can't look for h2 itself, because h2's segment doesn't exist there. The prefix brings the packet to a leaf that does, and that leaf asks on its own segment. So RFC 9135 requires leaves to advertise their subnets as Type 5 wherever some leaves lack some of the tenant's subnets ([RFC 9135 §5.3](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.3)). In this lesson's reasoning, the host routes cost more, one per server, and pay off when a subnet lives on several leaves: they lead straight to the right one.

```show
title: A /32 from Type 2 beside a /24 from Type 5
text: Simulated. leaf1's tenant-a after leaf2 has learned h2 by ARP.
tables:
  "leaf1: VRF tenant-a":
    columns: [prefix, from, next hop]
    rows:
      - [192.168.20.0/24, type 5, 10.255.0.12]
simulate:
  - caption: leaf2 learned h2's MAC and IP from ARP on br20. Its Type 2 MAC+IP route now carries the VRF's RT 65500:50000 and the RMAC, so leaf1 imports 192.168.20.20/32 into tenant-a.
    send: [{path: [leaf2, spine2, leaf1], label: "type 2 · h2 · RT 65500:50000", color: "#1c7ed6"}]
    tables: {"leaf1: VRF tenant-a": {set: [[192.168.20.20/32, type 2, 10.255.0.12]]}}
  - caption: A packet for h2 matches the /32, the longest match.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "dst .20.20 · /32", color: "#e8590c"}]
  - caption: A packet for a silent host such as 192.168.20.30, which leaf2 hasn't heard from, matches the /24 and still reaches leaf2, which can ARP for it locally.
    send: [{path: [h1, leaf1, spine1, leaf2], label: "dst .20.30 · /24", color: "#c2255c"}]
```

### Two TTLs in one packet

Every IP header has a Time to Live (TTL). Why? It stops a routing mistake from melting the network: a packet caught in a loop dies when the count runs out ([RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1)). The two headers are routed by two separate sets of tables, the tenant's and the fabric's, and a loop could form in either. So each header has a count of its own. That last step is this lesson's reasoning; the RFCs state the rule, not this reason.

A routed VXLAN packet therefore has two TTLs. The spines only forward the outer packet and never touch the inner TTL. So no spine ever shows up in a tenant's `traceroute`. That hides something useful too. If a spine drops packets, the tenant's traceroute can't point at it. To find it, trace between the leaves' own addresses instead.

The leaves are different. RFC 9135 expects both to count: in symmetric IRB, the ingress leaf and the egress leaf each lower the TTL when they route the packet ([RFC 9135 §5.4](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.4), [§5.5](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.5)). A Linux leaf is a real router at both ends:

- `leaf1` decrements the inner TTL when it routes from `br10` into `br50000` (64 to 63).
- `leaf2` decrements it again when it routes from `br50000` into `br20`.

So `traceroute` from `h1` to `h2` shows three lines: `192.168.10.1`, `192.168.20.1`, then `h2`. SR Linux decrements only at the ingress leaf, so the same fabric on SR Linux shows two lines.

```show
title: Inner and outer TTL in a traceroute
text: Simulated. traceroute from h1 to h2 on this FRR fabric.
simulate:
  - caption: Probe with TTL 1. leaf1 routes it from br10 toward br50000, the TTL hits 0, and leaf1 answers from 192.168.10.1.
    send:
      - {from: h1, to: leaf1, label: "probe · TTL 1", color: "#e8590c"}
      - {from: leaf1, to: h1, label: "Time Exceeded · .10.1", color: "#c92a2a", at: 0.8}
  - caption: Probe with TTL 2. leaf1 decrements it to 1 and tunnels it; the spine only changes the outer TTL. leaf2 routes from br50000 into br20, the TTL hits 0, and leaf2 answers from 192.168.20.1.
    send:
      - {path: [h1, leaf1, spine1, leaf2], label: "probe · inner TTL 1", color: "#e8590c"}
      - {path: [leaf2, spine1, leaf1, h1], label: "Time Exceeded · .20.1", color: "#c92a2a", at: 1.6}
  - caption: Probe with TTL 3 survives both leaves and reaches h2, the third line. No spine ever appears.
    send: [{path: [h1, leaf1, spine2, leaf2, h2], label: "probe · TTL 3", color: "#e8590c"}]
```

<details class="deeper"><summary>Going deeper: the Type 5 route field by field, and how it meets Type 2</summary>

A Type 5 route is a small, fixed record: enough to name a prefix, say which VRF it belongs to, and tell the receiver how to tunnel to it. RFC 9136 §3.1 lays it out for IPv4 as 34 bytes (58 for IPv6):

| Field | Bytes | In this lab |
|---|---|---|
| Route Distinguisher | 8 | `leaf2`'s auto RD, router ID plus a per-VRF number |
| Ethernet Segment Identifier (ESI) | 10 | all zeros (no overlay index) |
| Ethernet Tag ID | 4 | `0` |
| IP Prefix Length | 1 | `24` (0–32 for IPv4) |
| IP Prefix | 4 (16 for IPv6) | `192.168.20.0` |
| Gateway IP Address | 4 (16 for IPv6) | `0.0.0.0` (no overlay index) |
| MPLS Label | 3 | the L3 VNI `50000`, as RFC 8365 §5.1.3 puts a VNI in the label field |

Only the RD, Ethernet Tag, prefix length and prefix form the BGP key (RFC 9136 §3.1). So when two leaves advertise the same `/24`, their different RDs keep both routes alive at every receiver. Whether the receiver installs one or both as equal-cost paths depends on the VRF's multipath setting.

The label has a safety rule. If it is zero and there is no overlay index either, the receiver has nothing to forward with, and must treat the route as withdrawn ([RFC 9136 §3.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.1)).

The ESI, the Gateway IP and, in some models, the MAC in the Router's MAC community can each serve as an "overlay index" ([RFC 9136 §3.2](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.2)). In the use cases of RFC 9136 §4.1–§4.3, and in the interface-ful models of §4.4.2–§4.4.3, the index points the receiver at another route that resolves the next hop. The interface-less model in this lab (§4.4.1) sets the ESI and Gateway IP to zero. It puts the VRF's VNI in the label field, and sends the RMAC community because VXLAN carries Ethernet frames.

**Old leaves and new routes.** A new route type can be added to a running fabric. Every EVPN route states its type, and a BGP speaker discards types it doesn't recognize ([RFC 7606 §5.4](https://www.rfc-editor.org/rfc/rfc7606.html#section-5.4)). So a leaf that knows nothing of Type 5 ignores it and keeps bridging as before. But leaves that hold different subnets of one tenant must all support it, or they can't route between those subnets ([RFC 9136 §3](https://www.rfc-editor.org/rfc/rfc9136.html#section-3)).

**Type 2 and Type 5 side by side.** A MAC+IP Type 2 route that carries the VRF's route target installs a `/32` (or `/128`) host route; a Type 5 route installs the whole prefix. Ordinary longest-prefix match chooses between them per packet, so the two never conflict:

- A known host is reached through its `/32`, which follows the host when it moves (the Type 2 route carries the MAC Mobility sequence number, RFC 7432 §7.7).
- A silent host matches the `/24`. The packet reaches a leaf that owns the subnet, which resolves the host with ARP and then advertises its `/32`.

**Failure behavior.** The route is only usable while the next hop is reachable in the underlay. Say `leaf2`'s loopback `10.255.0.12` disappears from the underlay table. The route then fails BGP's route resolvability condition. RFC 4271 §9.1.2.1 excludes it from best-path selection, and §9.1.2 removes it from the routing table, while keeping it in case the next hop comes back. That can happen before any withdrawal arrives.

RFC 9136 repeats the rule for Type 5: with no route to the next hop, the prefix must not be installed ([RFC 9136 §3.2](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.2)). If `leaf2` loses the subnet itself (its gateway interface goes down), it withdraws the Type 5 route, and the route reflectors pass the withdrawal on.

</details>

### Reading the output in this lab

`show bgp l2vpn evpn route type prefix` on `leaf1`:

| Part | Meaning |
|---|---|
| `Route Distinguisher: 10.255.0.12:3` | Routes from `leaf2`'s VRF `tenant-a` (router ID `:` VRF number) |
| `*>` / `*=` | Valid and best / valid and equal-cost: one copy from each route reflector (spine) |
| `[5]:[0]:[24]:[192.168.20.0]` | Type 5, Ethernet tag 0, a `/24` prefix |
| Next hop `10.255.0.12` | `leaf2`'s VTEP, unchanged by the route reflectors |
| `RT:65500:50000 ET:8 Rmac:...` | Route target, VXLAN encapsulation, `leaf2`'s Router's MAC |

`show ip route vrf tenant-a` shows `B>* 192.168.20.0/24 [200/0] via 10.255.0.12, br50000 onlink`:

- `B` is BGP, and `200` is the iBGP administrative distance.
- `via 10.255.0.12, br50000 onlink` means "send it out of the L3 VNI towards VTEP `10.255.0.12`". That address isn't on `br50000`'s subnet, which is what `onlink` allows.

Zebra makes that work with two kernel entries. You can see them in `show evpn next-hops vni 50000` and `show evpn rmac vni 50000`:

- a neighbor `10.255.0.12 → leaf2's RMAC` on `br50000`
- a VXLAN forwarding entry `leaf2's RMAC → dst 10.255.0.12` on `vxlan50000`

## How EVPN Route Type 5 advertises subnets

Once both leaves run BGP in VRF `tenant-a`, they exchange Route Type 5 updates through the spine route reflectors. Right away, they start routing packets between the subnets over L3 VNI `50000`.

```show
title: EVPN Route Type 5 exchange and L3 VNI 50000 forwarding
text: Step through the two Type 5 routes and one routed ping across L3 VNI 50000. After Task 1, run Ping h1 → h2 from Tests while Live animates VXLAN L3 VNI 50000 packets on leaf1–spine1 (the flow may hash to leaf1–spine2 instead).
live: {link: "leaf1:eth1", filter: "udp port 4789", label: "VXLAN L3 VNI 50000", color: "#e8590c"}
simplifies: Routes are drawn through spine1 only; spine2 reflects the same routes. Which spine each VXLAN packet crosses depends on the underlay ECMP hash.
simulate:
  - caption: leaf1 advertises its whole subnet, 192.168.10.0/24, as one Type 5 route, with label VNI 50000, its Router's MAC and next hop 10.255.0.11. spine1 reflects it to leaf2.
    send:
      - {path: [leaf1, spine1, leaf2], label: "EVPN Type 5: 192.168.10.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 5 (IP Prefix), Prefix: 192.168.10.0/24, VNI: "50000", RT: "65500:50000", Router's MAC: leaf1's RMAC, Next hop: 10.255.0.11}, tag: [Route type, Prefix]}
  - caption: leaf2 does the same for 192.168.20.0/24. Each leaf's VRF tenant-a now has a route to the other subnet via the other leaf's VTEP.
    send:
      - {path: [leaf2, spine1, leaf1], label: "EVPN Type 5: 192.168.20.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 5 (IP Prefix), Prefix: 192.168.20.0/24, VNI: "50000", RT: "65500:50000", Router's MAC: leaf2's RMAC, Next hop: 10.255.0.12}, tag: [Route type, Prefix]}
  - caption: h1's echo request reaches its gateway on leaf1. leaf1 routes it in tenant-a, sets the inner destination MAC to leaf2's RMAC and sends it in VXLAN with VNI 50000. The spines only see the outer header.
    send:
      - {path: [h1, leaf1, spine2, leaf2, h2], label: "VXLAN L3 VNI 50000 Echo", color: "#e8590c", pdu: {proto: VXLAN + IPv4, Outer src: 10.255.0.11, Outer dst: 10.255.0.12, VNI: "50000", Inner dst MAC: leaf2's RMAC, Inner: "192.168.10.10 > 192.168.20.20"}, tag: [Outer dst, VNI]}
  - caption: leaf2 sees VNI 50000, routes the inner packet in tenant-a again and delivers it to h2. The reply makes the same trip in the other direction.
    send:
      - {path: [h2, leaf2, spine1, leaf1, h1], label: "VXLAN L3 VNI 50000 Reply", color: "#c2255c", pdu: {proto: VXLAN + IPv4, Outer src: 10.255.0.12, Outer dst: 10.255.0.11, VNI: "50000", Inner dst MAC: leaf1's RMAC, Inner: "192.168.20.20 > 192.168.10.10"}, tag: [Outer dst, VNI]}
```

**Predict.** When `h1` runs `traceroute` to `h2` (`192.168.20.20`), will `spine1` or `spine2` appear as hops? How many lines will you see in total? What VNI will a VXLAN capture on `leaf1`'s uplinks show?

**Task 1.** On both `leaf1` and `leaf2`, start BGP for VRF `tenant-a` with the leaf's own AS and router ID, redistribute its connected routes, advertise them as EVPN Route Type 5, and set the import and export route target `65500:50000`.

```on:leaf1
configure terminal
router bgp 65101 vrf tenant-a
 bgp router-id 10.255.0.11
 address-family ipv4 unicast
  redistribute connected
 exit-address-family
 address-family l2vpn evpn
  advertise ipv4 unicast
  route-target import 65500:50000
  route-target export 65500:50000
 exit-address-family
exit
end
```

```on:leaf2
configure terminal
router bgp 65102 vrf tenant-a
 bgp router-id 10.255.0.12
 address-family ipv4 unicast
  redistribute connected
 exit-address-family
 address-family l2vpn evpn
  advertise ipv4 unicast
  route-target import 65500:50000
  route-target export 65500:50000
 exit-address-family
exit
end
```

Inspect the Route Type 5 table and VRF `tenant-a`'s routing table on `leaf1`:

```on:leaf1
show bgp l2vpn evpn route type prefix
show ip route vrf tenant-a
```

```vendors
eos:
  cmd: |
    show bgp evpn route-type ip-prefix ipv4
    show ip route vrf tenant-a
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
junos:
  cmd: show evpn ip-prefix-database l3-context tenant-a
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/nce/evpn-vxlan-interoperability-arista-eos-junos-os/evpn-vxlan-interoperability-arista-eos-junos-os.pdf
sros:
  cmd: show router bgp routes evpn ip-prefix
  doc: https://documentation.nokia.com/sr/26-7/7750-sr/books/services-configuration-reference/show-commands.html
```

```text
   Network          Next Hop            Metric LocPrf Weight Path
                    Extended Community
Route Distinguisher: 10.255.0.11:3
 *>  [5]:[0]:[24]:[192.168.10.0]
                    10.255.0.11              0         32768 ?
                    ET:8 RT:65500:50000 Rmac:02:00:0a:ff:00:0b
Route Distinguisher: 10.255.0.12:3
 *>  [5]:[0]:[24]:[192.168.20.0]
                    10.255.0.12              0    100      0 ?
                    RT:65500:50000 ET:8 Rmac:02:00:0a:ff:00:0c
 *=  [5]:[0]:[24]:[192.168.20.0]
                    10.255.0.12              0    100      0 ?
                    RT:65500:50000 ET:8 Rmac:02:00:0a:ff:00:0c

IPv4 unicast VRF tenant-a:
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:00:37
C>* 192.168.10.0/24 is directly connected, br10, weight 1, 00:01:15
L>* 192.168.10.1/32 is directly connected, br10, weight 1, 00:01:15
B>* 192.168.20.0/24 [200/0] via 10.255.0.12, br50000 onlink, weight 1, 00:00:09
                            via 10.255.0.12, br50000 onlink, weight 1, 00:00:09
B>* 192.168.20.20/32 [200/0] via 10.255.0.12, br50000 onlink, weight 1, 00:00:03
                             via 10.255.0.12, br50000 onlink, weight 1, 00:00:03
```

The `?` origin (incomplete) is the mark of `redistribute connected`. Look at one Type 5 route in full, the one from `leaf2`:

```on:leaf1
show bgp l2vpn evpn route rd 10.255.0.12:3 type prefix
```

```text
BGP routing table entry for 10.255.0.12:3:[5]:[0]:[24]:[192.168.20.0]
Paths: (2 available, best #1)
  Route [5]:[0]:[24]:[192.168.20.0] VNI 50000
  Local
    10.255.0.12 from 10.255.0.1 (10.255.0.12)
      Origin incomplete, metric 0, localpref 100, valid, external, multipath, best (Neighbor IP)
      Extended Community: RT:65500:50000 ET:8 Rmac:02:00:0a:ff:00:0c
      Originator: 10.255.0.12, Cluster list: 10.255.0.1
```

Your RD number and RMACs may differ. Then see how zebra turned the RMAC into forwarding state:

```on:leaf1
show evpn rmac vni 50000
show evpn next-hops vni 50000
```

```text
Number of Remote RMACs known for this VNI: 1
MAC               Remote VTEP
02:00:0a:ff:00:0c 10.255.0.12
Number of NH Neighbors known for this VNI: 1
IP              RMAC
10.255.0.12     02:00:0a:ff:00:0c
```

Now test from `h1`:

```bash on:h1
ping -c 4 -W 1 192.168.20.20
traceroute -n -q1 -w1 192.168.20.20
```

```text
4 packets transmitted, 4 received, 0% packet loss, time 3072ms
traceroute to 192.168.20.20 (192.168.20.20), 30 hops max, 60 byte packets
 1  192.168.10.1  0.067 ms
 2  192.168.20.1  0.262 ms
 3  192.168.20.20  0.088 ms
```

Open **Capture** on `leaf1–spine1` with the **VXLAN** preset (`udp port 4789`) while you ping `h2`. (The flow may hash onto `leaf1–spine2` instead.) Confirm three things:

- The VXLAN header carries **`vni 50000`**.
- The inner Ethernet addresses are `leaf1`'s and `leaf2`'s Router MACs.
- The inner TTL is `63`.

From a capture on `leaf1` (`tcpdump -nev`):

```text
10.255.0.11.37151 > 10.255.0.12.4789: VXLAN, flags [I] (0x08), vni 50000
02:00:0a:ff:00:0b > 02:00:0a:ff:00:0c, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 63, ... proto ICMP (1), length 84)
    192.168.10.10 > 192.168.20.20: ICMP echo request, id 2682, seq 1, length 64
10.255.0.12.37151 > 10.255.0.11.4789: VXLAN, flags [I] (0x08), vni 50000
02:00:0a:ff:00:0c > 02:00:0a:ff:00:0b, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 63, ... proto ICMP (1), length 84)
    192.168.20.20 > 192.168.10.10: ICMP echo reply, id 2682, seq 1, length 64
```

### What happened

`redistribute connected` put each leaf's gateway subnet into its VRF's BGP table. `advertise ipv4 unicast` exported it as a Route Type 5 prefix, with route target `65500:50000`, L3 VNI `50000`, and the leaf's Router's MAC. The spines reflected it unchanged. The other leaf imported it into `tenant-a`, and zebra, the FRR process that works with the kernel, programmed the RMAC as the neighbor for the remote VTEP. With route targets in place, the hosts' Type 2 MAC+IP routes joined in as `/32` host routes.

`traceroute` showed both leaves as routing hops, and no spine: the spines only ever saw the outer header. Neither leaf learned the other's Virtual LAN (VLAN) or host MACs in a bridge table. That is symmetric IRB.

<details class="deeper"><summary>Going deeper: other ways to feed Type 5</summary>

`advertise ipv4 unicast` exports what the VRF's BGP table holds, apart from the routes that came in from EVPN. So `network 192.168.10.0/24` would work instead of `redistribute connected`. And a route-map on `advertise ipv4 unicast route-map NAME` can filter what goes out. Two related knobs:

- `default-originate ipv4` under the VRF's `l2vpn evpn` originates a Type 5 default route.
- `vni 50000 prefix-routes-only` under `vrf tenant-a` stops FRR attaching the L3 VNI to Type 2 routes (read in the FRR source, not tested). Its name says the L3 VNI is then used for prefix routes, that is Type 5, only.

</details>

```quiz
question: "On this FRR fabric, how many lines does `traceroute` from h1 to h2 show?"
choices:
  - text: "Three: 192.168.10.1, 192.168.20.1, then h2"
    correct: true
    why: "Linux routes at both leaves and decrements the inner TTL each time; the spines only touch the outer header."
  - text: "Two: 192.168.10.1, then h2"
    why: "That's the SR Linux result, where only the ingress leaf decrements the inner TTL."
  - text: "Four, including a spine"
    why: "Spines never decrement the inner TTL, so they never answer a tenant's traceroute."
```

```quiz
question: "leaf2 has `redistribute connected` in its VRF instance but no `advertise ipv4 unicast`. What does leaf1 receive?"
choices:
  - text: "No Type 5 route for 192.168.20.0/24"
    correct: true
    why: "redistribute only fills the VRF's BGP table; advertise ipv4 unicast is what exports it into EVPN."
  - text: "The prefix as a Type 2 route instead"
    why: "Type 2 carries MACs and host IPs, not subnets."
  - text: "The prefix over a separate IPv4 session in the VRF"
    why: "The VRF instance has no neighbors of its own; it relies on the EVPN sessions."
```

## Summary

- A Type 5 route advertises a whole IP prefix between IP-VRFs. A Type 2 route is always about a single MAC as well, so it doesn't fit prefixes.
- In the interface-less model the route carries everything the receiver needs: next hop, Route Target, Router's MAC, encapsulation and VNI.
- FRR needs three pieces: a BGP instance for the VRF, connected routes put into its table, and a line that advertises that table into EVPN.
- Without that last line, FRR sends no Type 5 route at all.
- Host routes from Type 2 join in once the VRF has route targets. Longest match picks them for known hosts, and the subnet route covers silent ones.
- A routed VXLAN packet has two TTLs. The spines lower only the outer one, so they never appear in a tenant's traceroute.
- You configured both leaves, and each installed the other's subnet through the L3 VNI's bridge. The hosts could then ping each other.
- Your capture showed VNI 50000, both Router's MACs and an inner TTL of 63. The traceroute showed three lines, because a Linux leaf lowers the inner TTL at both ends.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Route Type 5 | The EVPN route that advertises an IP prefix between IP-VRFs | EVPN Route Type 5 and the interface-less IP-VRF model |
| Interface-less model | Two IP-VRFs joined directly by the tunnel, with no bridge domain or gateway interface in between | EVPN Route Type 5 and the interface-less IP-VRF model |
| Route Target | The community that decides which VRF imports the route | EVPN Route Type 5 and the interface-less IP-VRF model |
| Router's MAC | The advertising leaf's own MAC, used as the inner destination of routed packets | EVPN Route Type 5 and the interface-less IP-VRF model |
| VRF instance | A BGP instance for one VRF, which here has no neighbors and shares the main instance's EVPN sessions | Three pieces of FRR configuration |
| Host route | A single-address route from a Type 2 route, preferred over the subnet by longest match | Type 2 host routes join in |
| Silent host | A host the remote leaf hasn't heard from yet, reached through the subnet route | Type 2 host routes join in |
| Inner TTL | The count in the tenant's own IP header, lowered by each leaf that routes the packet | Two TTLs in one packet |
| Outer TTL | The count in the VXLAN packet's outer IP header, the only one the spines touch | Two TTLs in one packet |
| Overlay index | A field that points the receiver at another route, which resolves the next hop; not used in this lab | Two TTLs in one packet |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-irb-route-type-5-forwarding-frr
```

## Security lens

- A route target typo (an import target matching another tenant's export target) leaks Layer 3 subnets straight across tenant VRFs, with no firewall in between.
- Notice it: `show ip route vrf tenant-a` shows unfamiliar prefixes from another tenant's address space, or `show bgp l2vpn evpn route type prefix` lists a route target you did not expect.
- Stop it: enforce per-tenant route target conventions through automation, filter imports with route-maps on border and leaf nodes, and steer inter-tenant traffic through a firewall rather than cross-importing route targets.

## Further consideration

1. Suppose `vlan10` (`192.168.10.0/24`) *were* stretched across both `leaf1` and `leaf2` while `leaf2` also hosted `vlan20`. Why must leaves also advertise `/32` host routes in EVPN Route Type 2 (with both L2 VNI and L3 VNI) alongside the `/24` Type 5 route?
2. In a stretched subnet with symmetric IRB, a silent host has no Type 2 `/32` route. How does a remote leaf still reach that host using the `/24` Type 5 route?
3. A border leaf advertises a default route into `tenant-a` as a Type 5 route. Which leaves' traffic would follow it, and what would you check before adding it?

## Reference

- [RFC 9136 §3](https://www.rfc-editor.org/rfc/rfc9136.html#section-3) and [§3.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.1): the Route Type 5 format, its 34-byte IPv4 layout (the figure), and which fields form the BGP key
- [RFC 9136 §4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.1) to [§4.3](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.3), and §4.4.1–§4.4.3: the overlay-index use cases, and the interface-less and interface-ful IP-VRF-to-IP-VRF models
- [RFC 9135 §5](https://www.rfc-editor.org/rfc/rfc9135.html#section-5): symmetric IRB procedures
- [RFC 9135 §8.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-8.1): the Router's MAC extended community
- [RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.3): a VNI carried in the MPLS Label field; [§11](https://www.rfc-editor.org/rfc/rfc8365.html#section-11): the VXLAN tunnel type value, 8
- [RFC 7432 §7.7](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.7): the MAC Mobility sequence number on Type 2 routes
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2) and [§9.1.2.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.1): route resolvability, and what happens when the next hop disappears
- RFC 9136 [§2.2](https://www.rfc-editor.org/rfc/rfc9136.html#section-2.2): why prefixes got their own route type; [§3](https://www.rfc-editor.org/rfc/rfc9136.html#section-3): leaves that don't know Type 5; [§3.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.1): the zero-label rule; [§3.2](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.2): overlay indexes and the unreachable next hop; [§4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1): the interface-less model
- [J. Rabadan et al., IP Prefix Advertisement in E-VPN, first Internet-Draft, July 2013](https://www.ietf.org/archive/id/draft-rabadan-l2vpn-evpn-prefix-advertisement-00.txt): §1.2, why existing VPN routes didn't fit, and §1.3, why not Type 2. It was work in progress, and RFC 9136 is the current text
- [RFC 4364 §1](https://www.rfc-editor.org/rfc/rfc4364.html#section-1): the older BGP virtual private networks
- [RFC 9135 §5.3](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.3): why leaves must advertise their subnets, and how a silent host is found
- [RFC 7606 §5.4](https://www.rfc-editor.org/rfc/rfc7606.html#section-5.4): unknown route types are discarded
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): what the TTL protects against
- RFC 9135 [§5.4](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.4) and [§5.5](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.5): the TTL decrement at the ingress and egress leaves
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/stable-10.4/evpn.html): `advertise ipv4 unicast` and L3 VNIs
- [FRR 10.4 user guide: BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): EVPN route targets for an L3 VNI
- FRR 10.4 source: [bgpd/bgp_evpn.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn.c), which routes are exported as Type 5, how automatic route targets are formed and matched, and the automatic route distinguisher; [bgpd/bgp_evpn_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn_vty.c) and [zebra/zebra_cli.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_cli.c), the commands `default-originate` and `prefix-routes-only`
