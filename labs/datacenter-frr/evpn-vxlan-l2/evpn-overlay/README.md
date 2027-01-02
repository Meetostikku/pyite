# The EVPN overlay control plane

## Introduction

**What EVPN-VXLAN is.** A routed underlay puts every rack in its own subnet. Some workloads still
need two racks to share one Layer 2 (L2) subnet: a virtual machine that moves while it runs must
keep its Internet Protocol (IP) address, or its open connections break
([Request for Comments (RFC) 7364 §3.2](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.2)).
Virtual Extensible LAN (VXLAN) carries the Ethernet frames between racks inside IP packets.
Ethernet Virtual Private Network (EVPN), a kind of Border Gateway Protocol (BGP) route, tells each
leaf which host sits behind which other leaf, so nothing has to be learned by flooding.

**Where EVPN came from.** It wasn't built for VXLAN. In May 2014, RFC 7209 listed what an older service, Virtual Private LAN Service (VPLS), did poorly: redundancy, multicast and simple provisioning. It also noted that virtualization was multiplying the Media Access Control (MAC) addresses a network must handle ([RFC 7209 §1](https://www.rfc-editor.org/rfc/rfc7209.html#section-1)). RFC 7432 answered in February 2015 with EVPN for Multiprotocol Label Switching (MPLS) networks. RFC 8365 extended it to data center overlays such as VXLAN in March 2018. Ali Sajassi of Cisco is the first author of all three.
The reading `dc-reading-vxlan-evpn-l2` tells the longer story, from the first drafts of 2010 on.

**Where this lab fits.** This is the first of four labs in the EVPN-VXLAN layer 2 series of the
data center module. It runs on the underlay from the leaf-spine series, and starts with the
control plane: BGP EVPN sessions from each leaf's loopback to the spines, which act as route
reflectors. The next labs build the rest: `dc-evpn-vxlan-l2-vxlan-mac-vrf` adds the tunnel and the
tenant bridge, `dc-evpn-vxlan-l2-route-type-3-imet` the flood list, and
`dc-evpn-vxlan-l2-route-type-2-forwarding` the host routes.

## Before you start

- `dc-leaf-spine-underlay-fast-failover-frr`: leaf-spine External Border Gateway Protocol (eBGP) underlays and Equal-Cost Multi-Path (ECMP) routing.
- `bgp-ibgp-route-reflection-route-reflection`: Internal Border Gateway Protocol (iBGP) and Route Reflectors (RRs).
- From those labs: autonomous systems and the AS path, the BGP next hop, address families, peer groups, the hold timer, and why iBGP peers usually meet on loopbacks.
- From switching: virtual Local Area Networks (LANs), Media Access Control (MAC) address learning, broadcast, and what the Address Resolution Protocol (ARP) does.

## Scenario

Your leaf-spine eBGP underlay is up. Both spines share Autonomous System Number (ASN) `65000`, and every loopback is reachable over ECMP. `spine1` and `spine2` already act as iBGP Route Reflectors for overlay ASN `65500`.

Two servers in different racks, `h1` (`192.168.10.10/24`) and `h2` (`192.168.10.20/24`), must share one Layer 2 (L2) Local Area Network (LAN) subnet across this Layer 3 (L3) fabric. In this lab you bring up the control plane for that: Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN) sessions between the spines and the leaves. Each leaf is a Virtual Extensible LAN (VXLAN) node, its rack's VXLAN Tunnel Endpoint (VTEP). Every switch runs FRRouting (FRR).

| Node | Role | Underlay ASN | Overlay ASN | Loopback / VTEP address |
|------|------|--------------|-------------|--------------------|
| `spine1`, `spine2` | Spines / EVPN RRs | `65000` | `65500` | `10.255.0.1/32`, `10.255.0.2/32` |
| `leaf1` | Leaf / VTEP | `65101` | `65500` | `10.255.0.11/32` |
| `leaf2` | Leaf / VTEP | `65102` | `65500` | `10.255.0.12/32` |

## Concepts for this lab

For the full background on VXLAN encapsulation, EVPN route types, and control-plane Media Access Control (MAC) learning, read `dc-reading-vxlan-evpn-l2`. Everything you need to build and understand this lab is taught here.

### Why separate the overlay from the underlay

A routed Layer 3 underlay needs no Spanning Tree Protocol (STP), and it uses ECMP across both spines. The catch is that every rack sits in its own Layer 3 subnet. Some workloads need two racks to share one Layer 2 subnet, such as live virtual machine migration or clustered databases. They ride over an **overlay**, a second network that runs on top of the routed one, the **underlay**. Leaves wrap Ethernet frames inside User Datagram Protocol (UDP) and Internet Protocol (IP) packets, addressed from one leaf loopback to another. Spines route only those outer IP packets.

Why must the subnet follow the workload? A virtual machine that moves while running has to keep its IP address, or its open connections break. It may have to keep its MAC address too, for example when a software license is tied to it ([Request for Comments (RFC) 7364 §3.2](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.2)). In a routed fabric, though, an IP address belongs to one rack. The overlay separates the two ideas. The server's address says *who* it is, and the leaf's loopback says *where* it is. A move changes only the second.

Keeping the two planes apart keeps the fabric simple to run at scale. Spines have no VXLAN state, and no tenant MAC address or IP prefix in their forwarding tables. As Route Reflectors they do keep the EVPN routes in BGP, but that uses control-plane memory, not forwarding entries. So onboarding hundreds of new tenants touches only the leaves where those tenants attach. Underlay routing stays tiny and stable: nothing more than `/31` links and `/32` switch loopbacks.

The price is that there are now two networks to troubleshoot, and one depends on the other. The overlay sessions run between loopbacks, so they can't come up until the underlay routes those loopbacks. When an overlay session is down, check the underlay first.

VXLAN as first described learned from traffic. It flooded unknown frames over underlay multicast, and noted which VTEP each source MAC address came from ([RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4)). **Multiprotocol BGP (MP-BGP) EVPN** replaces that flood-and-learn with a BGP control plane (RFC 4760, RFC 7432 §7).

Two EVPN peers open a Transmission Control Protocol (TCP) session on port `179`. In their `OPEN` capabilities they agree on the EVPN family: Address Family Identifier (AFI) `25` / Subsequent Address Family Identifier (SAFI) `70`. FRR calls this address family `l2vpn evpn`. From then on, leaves learn local host MACs on their access ports. They advertise them in BGP `UPDATE` messages, so the other racks know a host without having received a frame from it.

**What BGP buys here.** Learning from traffic requires flooding unknown frames and Address Resolution Protocol (ARP) requests; learning from routes doesn't. BGP also brings Route Reflectors, and filtering that keeps a tenant's routes to the leaves that need them ([RFC 8365 §4](https://www.rfc-editor.org/rfc/rfc8365.html#section-4)). The cost is a new dependency. A leaf knows only what its sessions tell it, so if it loses every reflector, it sooner or later loses the remote MACs as well.

### Why loopback iBGP with spine Route Reflectors

In this fabric each switch runs two separate layers of BGP peering side by side, inside one BGP process (`router bgp 65101` on `leaf1`):

- The **underlay** runs eBGP over every `/31` leaf-spine link, IPv4 unicast only. Each leaf uses its own rack ASN (`65101`, `65102`), and the spines share `65000`. They exchange `/32` loopbacks.
- The **overlay** runs iBGP from loopback to loopback (the `lo` addresses), `l2vpn evpn` only, in AS `65500`. `spine1` and `spine2` act as Route Reflectors (RFC 4456).

Each address family is activated only where it belongs, which keeps the two planes strictly apart. FRR activates a new neighbor for IPv4 unicast automatically (with `frr defaults traditional`), and for nothing else. So the underlay `spines` group never carries EVPN unless you add it. The overlay group needs two lines: `no neighbor evpn-overlay activate` under IPv4 unicast, and `neighbor evpn-overlay activate` under `l2vpn evpn`. Tenant EVPN routes can then never leak into the underlay peering, and underlay IPv4 prefixes never ride the overlay peering.

```show
title: Two BGP layers on the same cables
text: Simulated. leaf1's four sessions and what each one is allowed to carry.
start:
  ports:
    leaf1:eth1: {text: "eBGP · ipv4", tone: info}
    leaf1:eth2: {text: "eBGP · ipv4", tone: info}
simulate:
  - caption: The underlay first. Over its /31 links leaf1 (AS 65101) tells the spines (AS 65000) its loopback 10.255.0.11/32, IPv4 unicast only.
    send:
      - {from: leaf1, to: spine1, label: "ipv4 · 10.255.0.11/32", color: "#2b8a3e"}
      - {from: leaf1, to: spine2, label: "ipv4 · 10.255.0.11/32", color: "#2b8a3e"}
  - caption: With loopbacks reachable, leaf1 opens sessions from lo (update-source lo) to 10.255.0.1 and 10.255.0.2, presenting AS 65500 and activated only for l2vpn evpn.
    send:
      - {from: leaf1, to: spine1, label: "OPEN · AS 65500 · EVPN", color: "#1c7ed6"}
      - {from: leaf1, to: spine2, label: "OPEN · AS 65500 · EVPN", color: "#1c7ed6"}
    ports:
      leaf1:eth1: {text: "+ iBGP · evpn", tone: ok}
      leaf1:eth2: {text: "+ iBGP · evpn", tone: ok}
  - caption: Both kinds of session share the same cables, but tenant routes travel only in the EVPN sessions, and the /31 sessions never carry EVPN.
```

Loopback iBGP with two spine Route Reflectors brings three benefits:

1. **The next hop survives.** An iBGP Route Reflector reflects EVPN routes **without rewriting the BGP next hop** (RFC 4456 §10). So `leaf2` receives `leaf1`'s EVPN routes with next hop `10.255.0.11`. That is exactly the VTEP loopback it needs for VXLAN encapsulation.
2. **One spine can fail.** Each leaf peers with both RRs. Losing one spine, or one spine link, drops only one of the two overlay sessions; the other RR still carries every route. Two RRs also remove the need for a full `N×(N-1)/2` mesh of leaf-to-leaf sessions.
3. **No policy needed.** The RFC 8212 default-deny applies only to eBGP. It was written against route leaks and configuration mistakes between networks ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)). So the iBGP overlay sessions exchange EVPN routes without any `accept-all` route-map.

**Why reflection had to be invented.** An iBGP router doesn't pass on what it learned from another iBGP router. So every router needs a session with every other. With 100 leaves that is 4,950 sessions; with two reflectors it is 200.

Reflection has a cost too. A reflector passes on only its best path, so a leaf may never hear of an alternative ([RFC 4456 §11](https://www.rfc-editor.org/rfc/rfc4456.html#section-11)).

With two Route Reflectors, what stops a reflected update from looping between them? RFC 4456 §8 adds two optional, non-transitive BGP path attributes:

- `ORIGINATOR_ID` is set to the originating leaf's router ID, `10.255.0.11`. `leaf1` discards any reflection of its own route.
- `CLUSTER_LIST` gets each RR's Cluster ID prepended. An RR drops any route that already carries its own Cluster ID. Each spine's `bgp cluster-id` is its own loopback.

RFC 4456 describes such loops as the result of misconfiguration. In this fabric the two spines have no EVPN session with each other, so these attributes are a safety net. Two reflectors can also share one Cluster ID, and then each discards routes that came through the other ([RFC 4456 §7](https://www.rfc-editor.org/rfc/rfc4456.html#section-7)).

<details class="deeper"><summary>Going deeper: where route reflection came from</summary>

T. Bates and R. Chandra published route reflection in June 1996 as RFC 1966. The current version, RFC 4456, lists three aims: simple to configure, easy to move to from a full mesh, and compatible with routers that don't know about it. It says they came from running a very large network ([RFC 4456 §3](https://www.rfc-editor.org/rfc/rfc4456.html#section-3)).

</details>

```show
title: A reflected route keeps leaf1 as next hop, and never loops back
text: Simulated. leaf1 sends one EVPN route; spine1 reflects it.
tables:
  "EVPN route from leaf1, as received":
    columns: [receiver, next hop, ORIGINATOR_ID, CLUSTER_LIST]
    rows: []
simulate:
  - caption: leaf1 sends an EVPN route to its route reflector spine1, next hop 10.255.0.11.
    send: [{from: leaf1, to: spine1, label: "EVPN · NH 10.255.0.11", color: "#1c7ed6"}]
  - caption: spine1 reflects it to leaf2. It adds ORIGINATOR_ID 10.255.0.11 and its cluster ID 10.255.0.1 to CLUSTER_LIST, but leaves the next hop alone.
    send: [{from: spine1, to: leaf2, label: "EVPN · NH 10.255.0.11", color: "#1c7ed6"}]
    tables: {"EVPN route from leaf1, as received": {set: [[leaf2, 10.255.0.11, 10.255.0.11, 10.255.0.1]]}}
  - caption: If a reflected copy ever came back to leaf1, leaf1 would see its own router ID in ORIGINATOR_ID and discard it.
    send: [{from: spine2, to: leaf1, label: "reflected copy", color: "#c92a2a", drop: "ORIGINATOR_ID is me"}]
  - caption: The leaf1–spine1 cable fails. FRR sends these sessions with TTL 1, so the session to spine1 can't take a longer path and drops. The session to spine2 stays up, and spine2 still reflects every route.
    links: {leaf1:eth1: down}
    ports: {leaf1:eth2: {text: carries EVPN, tone: ok}}
```

### One BGP process, two ASNs: `local-as` on FRR

A BGP process has one ASN (`router bgp 65101`), yet the overlay needs every switch to speak as AS `65500`.

The setting was made for moving a network from one ASN to another, and implementations of it differ slightly ([RFC 7705 §1](https://www.rfc-editor.org/rfc/rfc7705.html#section-1)). That is why the AS path options below have to be checked on each platform.

<details class="deeper"><summary>Going deeper: where the local AS setting came from</summary>

When two providers merge, every router moves to one ASN, but thousands of customers still expect the old one. Presenting the old ASN per session lets customers change over in their own time. Vendors had built this before any standard covered it. RFC 7705, by W. George and S. Amante, wrote the practice down in November 2015 ([RFC 7705 §1](https://www.rfc-editor.org/rfc/rfc7705.html#section-1)).

</details>

FRR's `neighbor evpn-overlay local-as 65500 no-prepend replace-as` presents a different ASN on just those sessions:

- `local-as 65500` puts `65500` in the `OPEN` message instead of `65101`. With `remote-as 65500` too, both ends of the session are in the same AS.
- `no-prepend` stops FRR adding `65500` to the `AS_PATH` of routes it receives on these sessions.
- `replace-as` stops it adding `65101` to routes it sends. Together with `no-prepend`, the overlay `AS_PATH` stays empty, as it would inside one real AS.

FRR still labels these sessions `external link` in `show bgp neighbors`. That label is printed by comparing the peer's AS with the router's own AS. The session type that bgpd works with is decided elsewhere: it compares the peer's AS with the local AS you set for the session ([FRR 10.4.1 source](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.c)). Both ends present the same AS, so FRR applies the iBGP rules. Routes keep their next hop, carry `LOCAL_PREF`, and are reflected with `ORIGINATOR_ID` and `CLUSTER_LIST` (you'll see all three in lab 3).

The two views show up side by side in `show bgp neighbors 10.255.0.1`. The first line says `external link`. Further down FRR prints `Internal BGP neighbor may be up to 1 hops away`. That second line matters: FRR sends these sessions' TCP packets with a Time to Live (TTL) of 1, as for a directly connected peer. It works here because each spine's loopback is exactly one hop from every leaf. Adding `neighbor evpn-overlay ebgp-multihop 2` in this lab is accepted, but it leaves the limit at 1 hop.

The source code explains both oddities. FRR picks the TTL when a neighbor is created, by comparing its AS with the router's own: different, so eBGP, so 1. Applying the local AS then turns the session into iBGP, but doesn't pick the TTL again. And the multihop command does nothing on an iBGP session ([FRR 10.4.1 source](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.c); read, not traced in a running daemon). So test on FRR first before you design overlay peers that sit further away.

`neighbor evpn-overlay update-source lo` makes FRR open the session from the loopback address. The peer then sees `10.255.0.11`, the address it has configured as the neighbor, and not the `/31` link address.

```show
title: local-as 65500 no-prepend replace-as keeps the overlay AS path empty
text: Simulated. leaf1 runs router bgp 65101 but speaks AS 65500 on the overlay.
simulate:
  - caption: In its OPEN on the overlay session, leaf1 says AS 65500, not 65101. spine1 has remote-as 65500 and does the same, so both ends are in one AS.
    send:
      - {from: leaf1, to: spine1, label: "OPEN · My AS 65500", color: "#1c7ed6"}
      - {from: spine1, to: leaf1, label: "OPEN · My AS 65500", color: "#1c7ed6", at: 0.6}
  - caption: replace-as stops leaf1 adding 65101 to routes it sends, and no-prepend stops it adding 65500 to routes it receives, so EVPN routes travel with an empty AS path, as inside any single AS.
    send: [{path: [leaf1, spine1, leaf2], label: "EVPN · AS path empty", color: "#2b8a3e"}]
```

```mermaid
sequenceDiagram
  participant L as leaf1 (10.255.0.11)
  participant S as spine1 RR (10.255.0.1)
  L->>S: TCP SYN (port 179)
  S->>L: TCP SYN-ACK
  L->>S: TCP ACK
  L->>S: OPEN (AS 65500, AFI 25 / SAFI 70)
  S->>L: OPEN (AS 65500, AFI 25 / SAFI 70)
  L->>S: KEEPALIVE
  S->>L: KEEPALIVE
  Note over L,S: Established (EVPN)
```

<details class="deeper"><summary>Going deeper: how EVPN rides inside an ordinary BGP UPDATE</summary>

BGP's original UPDATE could only carry IPv4 prefixes. Multiprotocol BGP (RFC 4760) adds two path attributes that wrap any other kind of route:

| Attribute | Type code | Carries |
|---|---|---|
| MP_REACH_NLRI | 14 | AFI (2 bytes), SAFI (1 byte), next-hop length and next hop, then the routes being announced |
| MP_UNREACH_NLRI | 15 | AFI, SAFI, then the routes being withdrawn |

Why add attributes instead of changing the UPDATE itself? RFC 4760 names the reason: backward compatibility. Both attributes are optional and non-transitive, so an older router that doesn't know them ignores them and doesn't pass them on. The next hop moved inside the first attribute because it only makes sense next to the routes it belongs to ([RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1)).

For EVPN the AFI is 25 and the SAFI 70, the next hop is the leaf's VTEP address (`10.255.0.11`, 4 bytes), and each route inside starts with its 1-byte EVPN route type and length (RFC 7432 §7). The other attributes, the BGP ORIGIN Path Attribute (ORIGIN), AS_PATH, LOCAL_PREF and the extended communities that carry Route Targets and the tunnel type, sit beside it in the same UPDATE as usual.

**Capability negotiation.** Each side lists the families it supports in the Multiprotocol capability of its BGP OPEN Message (OPEN) (capability code 1, one entry per AFI/SAFI). A family is active only if *both* lists include it. If one leaf forgets to enable EVPN, the session can still come up, and EVPN simply never flows.

On FRR, on the leaf that did enable EVPN, `show bgp neighbors` then lists `Address Family L2VPN EVPN: advertised` without `and received`, and `show bgp l2vpn evpn summary` shows `NoNeg` where the prefix count would be; the leaf that forgot doesn't list the neighbor under EVPN at all.

**Route reflection attributes.** When a spine reflects a route it adds ORIGINATOR_ID (type code 9, 4 bytes, the originating leaf's router ID) if it isn't already there, and prepends its cluster ID to CLUSTER_LIST (type code 10, a list of 4-byte IDs). Both are optional and non-transitive: they never leave the AS. A long CLUSTER_LIST also loses best-path selection, after the router-ID step, which is how a route that went through fewer reflectors is preferred.

</details>

### Reading the `show` output in this lab

FRR prints one summary per address family. On `leaf1`, `show bgp summary` (IPv4 unicast) lists the underlay neighbors, and `show bgp l2vpn evpn summary` lists the overlay neighbors:

| Peer IP | Peer group | `AS` column | Summary it appears in | What it proves |
|---|---|---|---|---|
| `10.0.1.1`, `10.0.2.1` | `spines` | `65000` | `show bgp summary` | Underlay `/31` eBGP sessions carrying VTEP loopbacks |
| `10.255.0.1`, `10.255.0.2` | `evpn-overlay` | `65500` | `show bgp l2vpn evpn summary` | Overlay loopback sessions carrying `AFI 25 / SAFI 70` routes |

Each neighbor appears only in the summary of the families it is active for. In the EVPN summary, `State/PfxRcd` and `PfxSnt` count EVPN routes. They stay `0` until a leaf has something to advertise (lab 3). The `Desc` column shows the peer's software version (`FRRouting/10.4.1_git`), which FRR learns through the Software Version capability.

## Separating the EVPN overlay from the underlay

Keep IPv4 unicast strictly on the `/31` `spines` peer group, and `l2vpn evpn` strictly on the loopback `evpn-overlay` peer group. That keeps tenant routes out of the underlay table, and underlay routes out of the overlay.

```mermaid
flowchart TD
  S1["spine1 · EVPN RR<br/>10.255.0.1"]
  S2["spine2 · EVPN RR<br/>10.255.0.2"]
  L1["leaf1 · VTEP<br/>10.255.0.11"]
  L2["leaf2 · VTEP<br/>10.255.0.12"]
  S1 -.->|"iBGP EVPN (AS 65500)"| L1
  S2 -.->|"iBGP EVPN (AS 65500)"| L1
  S1 -.->|"iBGP EVPN (AS 65500)"| L2
  S2 -.->|"iBGP EVPN (AS 65500)"| L2
```

Step through the overlay sessions coming up to `spine1` (the sessions to `spine2` look the same).

```show
title: iBGP EVPN overlay peering via spine route reflectors
text: Step through leaf1 and leaf2 bringing up loopback iBGP EVPN sessions (AFI 25 / SAFI 70) to spine1.
simplifies: The sessions to spine2 and the KEEPALIVEs are not shown. The TCP session rides the eBGP underlay, which already routes the loopbacks.
simulate:
  - caption: With update-source lo, leaf1 opens TCP port 179 from its loopback 10.255.0.11 to spine1's loopback 10.255.0.1 and sends an OPEN in overlay AS 65500 (local-as) offering the EVPN family.
    send:
      - {from: leaf1, to: spine1, label: "OPEN EVPN (AS 65500)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65500", BGP ID: 10.255.0.11, Source: 10.255.0.11, Destination: 10.255.0.1, MP capability: AFI 25 / SAFI 70 (EVPN)}, tag: [My AS, MP capability]}
  - caption: spine1 answers in the same AS, so the session is iBGP. spine1 is a route reflector, so it may pass routes from one leaf on to the other, which plain iBGP forbids.
    send:
      - {from: spine1, to: leaf1, label: "OPEN EVPN (RR)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65500", BGP ID: 10.255.0.1, Source: 10.255.0.1, Destination: 10.255.0.11, MP capability: AFI 25 / SAFI 70 (EVPN)}, tag: [My AS, MP capability]}
  - caption: leaf2 does the same from 10.255.0.12. Neither leaf peers with the other; both learn each other's EVPN routes through spine1.
    send:
      - {from: leaf2, to: spine1, label: "OPEN EVPN (AS 65500)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65500", BGP ID: 10.255.0.12, Source: 10.255.0.12, Destination: 10.255.0.1, MP capability: AFI 25 / SAFI 70 (EVPN)}, tag: [My AS, MP capability]}
      - {from: spine1, to: leaf2, label: "OPEN EVPN (RR)", color: "#1c7ed6", at: 0.7, pdu: {proto: BGP OPEN, My AS: "65500", BGP ID: 10.255.0.1, Source: 10.255.0.1, Destination: 10.255.0.12, MP capability: AFI 25 / SAFI 70 (EVPN)}, tag: [My AS, MP capability]}
```

First look at the spines' side, which is already configured:

```on:spine1
show running-config bgpd
```

Find the `evpn-overlay` peer group: `remote-as 65500`, `local-as 65500 no-prepend replace-as`, `update-source lo`, active only under `address-family l2vpn evpn`, with `route-reflector-client` there too.

**Predict.** Why do we keep `l2vpn evpn` off the underlay `spines` peer group, and turn IPv4 unicast off on the overlay `evpn-overlay` peer group?

**Task 1.** On `leaf1` and `leaf2`, configure the `evpn-overlay` peer group (`remote-as 65500`, `local-as 65500 no-prepend replace-as`, `update-source lo`) peering with `10.255.0.1` and `10.255.0.2`, active only for `l2vpn evpn`.

```on:leaf1
configure terminal
router bgp 65101
 neighbor evpn-overlay peer-group
 neighbor evpn-overlay remote-as 65500
 neighbor evpn-overlay local-as 65500 no-prepend replace-as
 neighbor evpn-overlay update-source lo
 neighbor 10.255.0.1 peer-group evpn-overlay
 neighbor 10.255.0.2 peer-group evpn-overlay
 address-family ipv4 unicast
  no neighbor evpn-overlay activate
 exit-address-family
 address-family l2vpn evpn
  neighbor evpn-overlay activate
 exit-address-family
end
```

```on:leaf2
configure terminal
router bgp 65102
 neighbor evpn-overlay peer-group
 neighbor evpn-overlay remote-as 65500
 neighbor evpn-overlay local-as 65500 no-prepend replace-as
 neighbor evpn-overlay update-source lo
 neighbor 10.255.0.1 peer-group evpn-overlay
 neighbor 10.255.0.2 peer-group evpn-overlay
 address-family ipv4 unicast
  no neighbor evpn-overlay activate
 exit-address-family
 address-family l2vpn evpn
  neighbor evpn-overlay activate
 exit-address-family
end
```

Verify both the underlay (IPv4 unicast) and the overlay (EVPN) sessions on `leaf1`:

```on:leaf1
show bgp summary
show bgp l2vpn evpn summary
show bgp neighbors 10.255.0.1
```

```vendors
eos:
  cmd: show bgp evpn summary
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
junos:
  cmd: |
    # all families; read the bgp.evpn.0 line of each peer
    show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/nce/evpn-vxlan-interoperability-arista-eos-junos-os/evpn-vxlan-interoperability-arista-eos-junos-os.pdf
ios-xe:
  cmd: show bgp l2vpn evpn summary
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-16/configuration_guide/vxlan/b_1716_bgp_evpn_vxlan_9300_cg/configuring_evpn_vxlan_layer_2_overlay_network.html
sros:
  cmd: show router bgp summary
  doc: https://documentation.nokia.com/sr/26-7/7750-sr/books/services-configuration-reference/show-commands.html
```

`show bgp summary` now prints one section per address family. Its `IPv4 Unicast Summary` section still lists only the two `/31` underlay neighbors in AS `65000`:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65000        25        18        6    0    0 00:00:28            2        1 N/A
10.0.2.1        4      65000        27        19        6    0    0 00:00:28            2        1 N/A
```

Its `L2VPN EVPN Summary` section, the same as `show bgp l2vpn evpn summary`, lists the two loopback neighbors in AS `65500`, established and (for now) exchanging nothing:

```text
L2VPN EVPN Summary:
BGP router identifier 10.255.0.11, local AS number 65101 VRF default vrf-id 0

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.255.0.1      4      65500         3         3        0    0    0 00:00:06            0        0 FRRouting/10.4.1_git
10.255.0.2      4      65500         3         3        0    0    0 00:00:06            0        0 FRRouting/10.4.1_git
```

The neighbor detail shows the `local-as` in action and the EVPN capability (trimmed):

```text
BGP neighbor is 10.255.0.1, remote AS 65500, local AS 65500 no-prepend replace-as, external link
 Member of peer-group evpn-overlay for session parameters
  BGP version 4, remote router ID 10.255.0.1, local router ID 10.255.0.11
  BGP state = Established, up for 00:00:07
  Neighbor capabilities:
    4 Byte AS: advertised and received
    Address Family L2VPN EVPN: advertised and received
```

### What happened

Each leaf now runs two clean planes side by side. The `/31` eBGP group (`spines`) advertises only IPv4 unicast loopbacks. The loopback iBGP group (`evpn-overlay`) carries only `l2vpn evpn`. `Address Family L2VPN EVPN: advertised and received` is the `AFI 25 / SAFI 70` capability that both `OPEN` messages carried. Notice we needed no import or export route-map on `evpn-overlay`, even though FRR prints `external link`. Both ends speak AS `65500`, and RFC 8212's default-deny applies only to eBGP.

**What the two `OPEN`s agreed, byte by byte.** The whole agreement is one 6-byte entry in each `OPEN`'s capability list. It has the same shape as for any other family; only the two numbers differ:

```figure
type: header
title: The Multiprotocol capability entry that turns on EVPN
note: "Layout from RFC 4760 §8; AFI 25 and SAFI 70 from RFC 7432 §7."
fields:
  - {name: Capability Code, short: Code, bits: 8, value: 1, about: "Multiprotocol Extensions"}
  - {name: Capability Length, short: Length, bits: 8, value: 4}
  - {name: AFI, bits: 16, value: "25 (L2VPN)", highlight: true}
  - {name: Reserved, short: Res, bits: 8, value: 0}
  - {name: SAFI, bits: 8, value: "70 (EVPN)", highlight: true}
```

On the underlay sessions `l2vpn evpn` is not activated, so no such entry for AFI `25` is sent. EVPN can never flow there: the separation of the two planes is written into the `OPEN`s.

With no VXLAN Network Identifiers (VNIs) in use by EVPN yet, the overlay sessions have nothing to announce. A peer can still send the End-of-RIB marker, "that is everything I have". For any family other than IPv4 unicast, that is an `UPDATE` holding nothing but an `MP_UNREACH_NLRI` attribute with AFI `25`, SAFI `70` and no routes in it (RFC 4724 §2). Lab 2 builds the VNI, and the first EVPN routes arrive in lab 3, once EVPN is turned on for it.

```show
title: BGP on the leaf1–spine1 cable
text: Live. Both the underlay /31 session and the overlay loopback session to spine1 cross this link. Keep this card active while you apply Task 1 to watch the BGP messages of both sessions.
live:
  link: leaf1:eth1
  filter: tcp port 179
  label: BGP
  color: "#1c7ed6"
```

<details class="deeper"><summary>Going deeper: other ways to build the overlay</summary>

One alternative skips the separate overlay AS. It activates `l2vpn evpn` on the eBGP underlay sessions themselves. NVIDIA's guide for Cumulus Linux, which uses FRR, shows this between a leaf and a spine ([Cumulus Linux 5.15 guide](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-515/Network-Virtualization/Ethernet-Virtual-Private-Network-EVPN/Basic-Configuration/)). It saves a set of sessions, but the VTEP loopback must survive as the EVPN next hop, and by default an eBGP speaker puts its own address there ([RFC 4271 §5.1.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.3)).

FRR makes an exception for EVPN: it leaves the next hop unchanged by default on every peer ([FRR 10.4.1 source](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.c)). The command `neighbor leaves attribute-unchanged next-hop` under `address-family l2vpn evpn` asks for the same thing, so it isn't needed there. On another vendor's spines, check. A third design runs the overlay iBGP in the leaves' own AS. That only works when every leaf shares one ASN, and the underlay uses an Interior Gateway Protocol (IGP) or allows the AS to repeat.

The `local-as` design used here keeps one rule for every switch (underlay eBGP per rack ASN, overlay iBGP in `65500`) and isn't tied to one vendor. Nokia lists the same combination as a supported design ([Nokia EVPN guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/bgp-rout-policy-extensions-evpn.html)); SR Linux sets the overlay ASN per peer group with `local-as` and `peer-as`.

</details>

```quiz
question: "leaf2 receives leaf1's EVPN route through spine1. Why is the next hop 10.255.0.11 and not spine1's address?"
choices:
  - text: "Both ends present AS 65500, so iBGP rules apply and a route reflector leaves the next hop alone"
    correct: true
    why: "Reflection preserves the next hop, which is exactly the VTEP address leaf2 needs to tunnel to."
  - text: "leaf2 rewrites it to the address it received the UPDATE on"
    why: "A receiver doesn't rewrite the next hop on its own; it uses what the route carries."
  - text: "Because FRR labels the session `external link`"
    why: "That label comes from comparing with the router's own ASN; the handling follows iBGP rules because both ends present 65500."
```

```quiz
question: "The leaf1–spine1 cable fails. What happens to leaf1's EVPN routes?"
choices:
  - text: "The overlay session to spine1 drops (TTL 1), but spine2 still reflects every route, so nothing is lost"
    correct: true
    why: "Each leaf peers with both route reflectors, so one spine or link can fail without losing the overlay."
  - text: "Both overlay sessions drop, since they share one BGP process"
    why: "Each session is independent; only the one whose single-hop path broke goes down."
  - text: "The session to spine1 reroutes through spine2 and stays up"
    why: "FRR sends these sessions with TTL 1, so a three-hop detour isn't possible here."
```

```quiz
question: "Why does evpn-overlay need no route-map, though FRR shows the session as an `external link`?"
choices:
  - text: "Both ends speak AS 65500, so the routes are handled as iBGP and RFC 8212's default deny doesn't apply"
    correct: true
    why: "ebgp-requires-policy applies to eBGP route exchange; these routes are treated as internal."
  - text: "EVPN routes are exempt from all route-maps"
    why: "EVPN routes can be filtered by route-maps; it's just not required here."
  - text: "The spines attach the route-map for the leaves"
    why: "Policy is local to each router."
```

## Summary

- The underlay routes between racks, and the overlay carries Layer 2 frames across it, from one leaf loopback to another. A server that moves changes only its leaf, not its address.
- Spines keep EVPN routes in BGP memory as Route Reflectors, but no tenant address in their forwarding tables.
- Two networks also mean two to troubleshoot. The overlay sessions run between loopbacks, so check the underlay first when one is down.
- EVPN announces hosts in BGP, so other racks know a host without having received a frame from it. A leaf that loses every reflector sooner or later loses the remote MACs too.
- iBGP with Route Reflectors keeps the next hop, which is the leaf's VTEP address, and it saves a full mesh of sessions between leaves.
- You brought up the EVPN sessions from both leaves to both spines, with a local AS number of 65500 inside one BGP process. They stayed up and empty, because EVPN uses no VNI yet.
- FRR labels these sessions as external, yet it applies the iBGP rules. It also sends them with a TTL of 1, so the reflectors must be exactly one hop away.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay | The routed fabric, which carries only link and loopback addresses | Why separate the overlay from the underlay |
| Overlay | Ethernet frames carried inside UDP and IP packets from one leaf loopback to another | Why separate the overlay from the underlay |
| VTEP | A leaf in its role as VXLAN tunnel endpoint, known by its loopback address | Scenario |
| EVPN address family | The BGP family, AFI 25 and SAFI 70, that carries EVPN routes | Why separate the overlay from the underlay |
| Route Reflector | An iBGP router that passes one client's routes on to the others, with the next hop unchanged | Why loopback iBGP with spine Route Reflectors |
| Originator ID | The router ID of the leaf a reflected route came from, so that leaf can discard its own route | Why loopback iBGP with spine Route Reflectors |
| Cluster list | The reflectors a route has passed, so a reflector can drop a route it has already seen | Why loopback iBGP with spine Route Reflectors |
| Local AS | A setting that presents a different AS number on chosen sessions | One BGP process, two ASNs: local-as on FRR |
| End-of-RIB marker | An empty update that says a speaker has sent everything it has | What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-evpn-overlay-frr
```

## Security lens

- iBGP sessions carry no RFC 8212 default-deny policy. So any unauthorized peer that establishes an `evpn-overlay` session with a spine Route Reflector can inject forged MAC or IP routes into every tenant across the fabric.
- `evpn-overlay` peers between loopbacks. An attacker who reaches the loopback range from an exposed host could try to spoof or reset the TCP session.
- Notice it: `show bgp l2vpn evpn summary` on a spine shows an unexpected neighbor address or a rising `State/PfxRcd` count.
- Stop it: block host subnets from reaching the loopback range with infrastructure access lists. Authenticate `evpn-overlay` sessions (`neighbor evpn-overlay password ...`, or TCP Authentication Option (TCP-AO) where supported). Never activate `l2vpn evpn` on external or untrusted peer groups.

## Further consideration

1. This lab ran iBGP EVPN over an eBGP underlay so spine Route Reflectors preserve leaf VTEP next hops automatically. What extra knobs are needed if you instead run eBGP EVPN directly over the `/31` underlay links?
2. Each overlay session here crosses exactly one leaf-spine link. What happens to `leaf1`'s two EVPN sessions when `leaf1–spine1` fails, and why does `leaf1` still receive every EVPN route?
3. FRR labels the overlay sessions `external link` and sends them with TTL 1. What would break if a third tier of switches sat between the leaves and the Route Reflectors?

## Reference

- [RFC 4760](https://www.rfc-editor.org/rfc/rfc4760.html): Multiprotocol Extensions for BGP-4 (MP_REACH_NLRI and MP_UNREACH_NLRI; §8, the Multiprotocol capability layout)
- [RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724.html#section-2): End-of-RIB marker for families other than IPv4 unicast
- [RFC 7432 §7](https://www.rfc-editor.org/rfc/rfc7432.html#section-7): BGP MPLS-Based EVPN NLRI (`AFI 25 / SAFI 70`)
- [RFC 4456 §8, §10](https://www.rfc-editor.org/rfc/rfc4456.html#section-8): ORIGINATOR_ID and CLUSTER_LIST; a reflector does not modify NEXT_HOP, AS_PATH, LOCAL_PREF or MED
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): Default eBGP policy behavior vs iBGP
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `neighbor local-as`, `update-source`, `route-reflector-client`, and EVPN
- [FRR 10.4 source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `show bgp summary` prints `NoNeg` when an address family was not received from the peer
- [RFC 7364 §3.2](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.2): why a moved virtual machine must keep its addresses
- [RFC 7348 §4](https://www.rfc-editor.org/rfc/rfc7348.html#section-4): VXLAN with learning from traffic
- [RFC 7209 §1](https://www.rfc-editor.org/rfc/rfc7209.html#section-1): Requirements for Ethernet VPN, and the limits of VPLS
- [RFC 8365 §4](https://www.rfc-editor.org/rfc/rfc8365.html#section-4): EVPN for network virtualization overlays, and the features it brings
- [RFC 4456 §3, §7, §11, §14.2](https://www.rfc-editor.org/rfc/rfc4456.html#section-3): design criteria and origin of route reflection, redundant reflectors, best path only, and the 1996 original (RFC 1966)
- [RFC 7705 §1](https://www.rfc-editor.org/rfc/rfc7705.html#section-1): the local AS setting as an AS migration tool
- [RFC 4760 §1](https://www.rfc-editor.org/rfc/rfc4760.html#section-1): why the two new attributes were added
- [RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1): the reasons for the eBGP default deny
- [RFC 4271 §5.1.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.3): next hop rules toward internal and external peers
- [Nokia SR Linux 25.10, VPN Services Guide, "BGP and routing policy extensions for EVPN"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/bgp-rout-policy-extensions-evpn.html): eBGP with a local AS override toward an iBGP reflector
- [FRR 10.4.1 source, bgpd/bgpd.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.c): session type, default TTL, the multihop command, and the EVPN next-hop default
- [NVIDIA Cumulus Linux 5.15, "Basic Configuration" (EVPN)](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-515/Network-Virtualization/Ethernet-Virtual-Private-Network-EVPN/Basic-Configuration/): EVPN activated on the leaf-spine sessions
