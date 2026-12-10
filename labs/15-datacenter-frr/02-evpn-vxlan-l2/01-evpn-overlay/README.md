# The EVPN overlay control plane

## Scenario

Your leaf-spine External Border Gateway Protocol (eBGP) underlay is up: both spines share Autonomous System Number (ASN) `65000`, every loopback is reachable over Equal-Cost Multi-Path (ECMP), and `spine1` and `spine2` already act as Internal Border Gateway Protocol (iBGP) Route Reflectors (RRs) for overlay ASN `65500`.

Two servers in different racks—`h1` (`192.168.10.10/24`) and `h2` (`192.168.10.20/24`)—must share one Layer 2 (L2) Local Area Network (LAN) subnet across this Layer 3 (L3) fabric. In this lab you bring up the Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN) overlay control plane between the spines and the leaves—the Virtual Extensible LAN (VXLAN) nodes that act as each rack's VXLAN Tunnel Endpoint (VTEP). Every switch runs FRRouting (FRR).

| Node | Role | Underlay ASN | Overlay ASN | Loopback / VTEP address |
|------|------|--------------|-------------|--------------------|
| `spine1`, `spine2` | Spines / EVPN RRs | `65000` | `65500` | `10.255.0.1/32`, `10.255.0.2/32` |
| `leaf1` | Leaf / VTEP | `65101` | `65500` | `10.255.0.11/32` |
| `leaf2` | Leaf / VTEP | `65102` | `65500` | `10.255.0.12/32` |

## Concepts for this lab

For the full background on VXLAN encapsulation, EVPN route types, and control-plane Media Access Control (MAC) learning, read `dc-reading-vxlan-evpn-l2`. Everything you need to build and understand this lab is taught here.

### Why separate the overlay from the underlay

A routed Layer 3 underlay eliminates Spanning Tree Protocol (STP) and unlocks full ECMP across both spines, but it puts every rack in its own Layer 3 subnet. Workloads that need two racks to share one Layer 2 subnet—such as live virtual machine migrations or clustered databases—ride over an **overlay**: leaves encapsulate Ethernet frames inside User Datagram Protocol (UDP) and Internet Protocol (IP) packets addressed between leaf loopbacks, while spines route only the outer IP packets.

Separating the two planes keeps the fabric simple to operate at scale. Spines never hold tenant MAC addresses, tenant IP prefixes, or VXLAN state, so onboarding hundreds of new tenants touches only the leaves where those tenants attach. Underlay routing stays tiny and stable, carrying nothing more than `/31` links and `/32` switch loopbacks.

Early VXLAN had no control plane and relied on flooding unknown frames over underlay multicast to learn remote MAC addresses. **Multiprotocol BGP (MP-BGP) EVPN** (RFC 4760; Address Family Identifier (AFI) `25` / Subsequent Address Family Identifier (SAFI) `70`, Request for Comments (RFC) 7432 §7) replaces flood-and-learn with a BGP control plane. When two EVPN peers bring up a Transmission Control Protocol (TCP) port `179` session, they negotiate `AFI 25 / SAFI 70` in their `OPEN` capabilities; thereafter, leaves learn local host MACs on access ports and advertise them in BGP `UPDATE` messages before remote traffic even begins. FRR calls this address family `l2vpn evpn`.

### Why loopback iBGP with spine Route Reflectors

In this fabric, each switch runs two independent BGP peering layers in parallel inside one BGP process (`router bgp 65101` on `leaf1`). The **underlay** runs eBGP (IPv4 unicast only) over every `/31` leaf-spine link using each leaf's unique rack ASN (`65101`, `65102`) and the shared spine ASN (`65000`), exchanging `/32` loopbacks. The **overlay** runs loopback-to-loopback iBGP (`l2vpn evpn` only) in AS `65500` between `lo` addresses, with `spine1` and `spine2` acting as Route Reflectors (RFC 4456).

Activating each address family only where it belongs keeps the two planes strictly isolated. FRR activates a new neighbor for IPv4 unicast automatically (with `frr defaults traditional`) and for nothing else, so the underlay `spines` group never carries EVPN unless you add it, and the overlay group needs `no neighbor evpn-overlay activate` under IPv4 unicast plus `neighbor evpn-overlay activate` under `l2vpn evpn`. Tenant EVPN routes can then never leak into the underlay peering, and underlay IPv4 prefixes are never carried over the overlay peering.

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

Loopback iBGP with dual spine Route Reflectors delivers three critical benefits. First, an iBGP Route Reflector reflects EVPN routes **without rewriting the BGP next hop** (RFC 4456 §10), so `leaf2` receives `leaf1`'s EVPN routes with next hop `10.255.0.11`—the exact VTEP loopback needed for VXLAN encapsulation. Second, each leaf peers with both RRs, so losing one spine (or one spine link) drops only one of the two overlay sessions while the other RR still carries every route, and two RRs remove the need for a full `N×(N-1)/2` leaf-to-leaf mesh. Finally, RFC 8212 default-deny applies only to eBGP, so iBGP overlay sessions exchange EVPN routes without needing `accept-all` route-maps.

To keep two Route Reflectors from looping reflected EVPN updates back and forth, RFC 4456 §8 adds two optional, non-transitive BGP path attributes: `ORIGINATOR_ID` (set to the originating leaf's Router ID, `10.255.0.11`, so `leaf1` discards any reflection of its own route) and `CLUSTER_LIST` (each RR prepends its Cluster ID so an RR drops any route already carrying its own Cluster ID). Each spine's `bgp cluster-id` is its own loopback.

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

A BGP process has one ASN (`router bgp 65101`), yet the overlay needs every switch to speak as AS `65500`. FRR's `neighbor evpn-overlay local-as 65500 no-prepend replace-as` presents a different ASN on just those sessions:

- `local-as 65500` puts `65500` in the `OPEN` message instead of `65101`. With `remote-as 65500` too, both ends of the session are in the same AS.
- `no-prepend` stops FRR adding `65500` to the `AS_PATH` of routes it receives on these sessions; `replace-as` stops it adding `65101` to routes it sends. Together the overlay `AS_PATH` stays empty, as it would inside one real AS.

FRR decides that a session is internal by comparing the peer's AS with the router's own AS, so it still labels these sessions `external link` in `show bgp neighbors`. What matters is how the routes are handled, and there FRR applies the iBGP rules because both ends present the same AS: routes keep their next hop, carry `LOCAL_PREF`, and are reflected with `ORIGINATOR_ID` and `CLUSTER_LIST` (you'll see all three in lab 3).

The two views show up side by side in `show bgp neighbors 10.255.0.1`: the first line says `external link`, and further down FRR prints `Internal BGP neighbor may be up to 1 hops away`. That second line matters: FRR sends these sessions' TCP packets with a Time to Live (TTL) of 1, as for a directly connected peer. It works here because each spine's loopback is exactly one hop from every leaf. (Adding `neighbor evpn-overlay ebgp-multihop 2` in this lab is accepted but leaves the limit at 1 hop, so a design with overlay peers further away needs testing on FRR first.)

`neighbor evpn-overlay update-source lo` makes FRR open the session from the loopback address, so the peer sees `10.255.0.11` (the address it has configured as the neighbor) and not the `/31` link address.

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

For EVPN the AFI is 25 and the SAFI 70, the next hop is the leaf's VTEP address (`10.255.0.11`, 4 bytes), and each route inside starts with its 1-byte EVPN route type and length (RFC 7432 §7). The other attributes, the BGP ORIGIN Path Attribute (ORIGIN), AS_PATH, LOCAL_PREF and the extended communities that carry Route Targets and the tunnel type, sit beside it in the same UPDATE as usual.

**Capability negotiation.** Each side lists the families it supports in the Multiprotocol capability of its BGP OPEN Message (OPEN) (capability code 1, one entry per AFI/SAFI). A family is active only if *both* lists include it. If one leaf forgets to enable EVPN, the session can still come up, and EVPN simply never flows. On FRR, on the leaf that did enable EVPN, `show bgp neighbors` then lists `Address Family L2VPN EVPN: advertised` without `and received`, and `show bgp l2vpn evpn summary` shows `NoNeg` where the prefix count would be; the leaf that forgot doesn't list the neighbor under EVPN at all.

**Route reflection attributes.** When a spine reflects a route it adds ORIGINATOR_ID (type code 9, 4 bytes, the originating leaf's router ID) if it isn't already there, and prepends its cluster ID to CLUSTER_LIST (type code 10, a list of 4-byte IDs). Both are optional and non-transitive: they never leave the AS. A long CLUSTER_LIST also loses best-path selection, after the router-ID step, which is how a route that went through fewer reflectors is preferred.

</details>

### Reading the `show` output in this lab

FRR prints one summary per address family. On `leaf1`, `show bgp summary` (IPv4 unicast) lists the underlay neighbors, and `show bgp l2vpn evpn summary` lists the overlay neighbors:

| Peer IP | Peer group | `AS` column | Summary it appears in | What it proves |
|---|---|---|---|---|
| `10.0.1.1`, `10.0.2.1` | `spines` | `65000` | `show bgp summary` | Underlay `/31` eBGP sessions carrying VTEP loopbacks |
| `10.255.0.1`, `10.255.0.2` | `evpn-overlay` | `65500` | `show bgp l2vpn evpn summary` | Overlay loopback sessions carrying `AFI 25 / SAFI 70` routes |

Each neighbor appears only in the summary of the families it is active for. `State/PfxRcd` and `PfxSnt` count EVPN routes in the EVPN summary; they stay `0` until a leaf has something to advertise (lab 3). The `Desc` column shows the peer's software version (`FRRouting/10.4.1_git`), which FRR learns through the Software Version capability.

## Before you start

- `dc-leaf-spine-underlay-fast-failover-frr`: leaf-spine eBGP underlays and ECMP routing.
- `bgp-ibgp-route-reflection-route-reflection`: iBGP and Route Reflectors.

## Separating the EVPN overlay from the underlay

Keeping IPv4 unicast strictly on the `/31` `spines` peer group and `l2vpn evpn` strictly on the loopback `evpn-overlay` peer group keeps tenant routes out of the underlay table, and underlay routes out of the overlay.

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

Each leaf now runs two clean planes in parallel: `/31` eBGP (`spines`) advertises only IPv4 unicast loopbacks, while loopback iBGP (`evpn-overlay`) carries only `l2vpn evpn`. `Address Family L2VPN EVPN: advertised and received` is the `AFI 25 / SAFI 70` capability both `OPEN` messages carried. Notice we did not need an import or export route-map on `evpn-overlay`, even though FRR prints `external link`: both ends speak AS `65500`, and RFC 8212's default-deny applies only to eBGP.

**What the two `OPEN`s agreed, byte by byte.** The whole agreement is one 6-byte entry in each `OPEN`'s capability list, the same shape as for any other family; only the two numbers differ:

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

On the underlay sessions, where `l2vpn evpn` is not activated, no such entry for AFI `25` is sent, so EVPN can never flow there: the separation of the two planes is written into the `OPEN`s. With no VXLAN Network Identifiers (VNIs) configured yet, the overlay sessions have nothing to announce. What a peer can still send is the End-of-RIB marker, "that is everything I have", which for any family other than IPv4 unicast is an `UPDATE` holding nothing but an `MP_UNREACH_NLRI` attribute with AFI `25`, SAFI `70` and no routes in it (RFC 4724 §2). The first EVPN routes arrive in the next lab, once VNIs exist.

<details class="deeper"><summary>Going deeper: other ways to build the overlay</summary>

Many FRR fabrics (and the Cumulus Linux designs FRR grew up with) skip the separate overlay AS entirely and activate `l2vpn evpn` on the eBGP underlay sessions themselves, often with BGP unnumbered. Each spine then rewrites the next hop like any eBGP router, so the spines need `neighbor leaves attribute-unchanged next-hop` under `address-family l2vpn evpn` to keep the VTEP loopback as the EVPN next hop. Another common design runs the overlay iBGP in the leaves' own AS, which only works when every leaf shares one ASN (and the underlay uses an Interior Gateway Protocol (IGP) or allows the AS to repeat).

The `local-as` design used here keeps one rule for every switch (underlay eBGP per rack ASN, overlay iBGP in `65500`) and matches how many multi-vendor fabrics do it. Nokia SR Linux, for example, sets the overlay ASN per peer group with `local-as` and `peer-as`.

</details>

```quiz
question: "leaf2 receives leaf1's EVPN route through spine1. Why is the next hop 10.255.0.11 and not spine1's address?"
choices:
  - text: "Both ends present AS 65500, so iBGP rules apply and a route reflector leaves the next hop alone"
    correct: true
    why: "Reflection preserves the next hop, which is exactly the VTEP address leaf2 needs to tunnel to."
  - text: "leaf2 rewrites it to the address it received the UPDATE on"
    why: "A receiver never rewrites the next hop; it uses what the route carries."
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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-evpn-overlay-frr
```

## Security lens

- Because iBGP sessions carry no RFC 8212 default-deny policy, any unauthorized peer that establishes an `evpn-overlay` session with a spine Route Reflector can inject forged MAC or IP routes into every tenant across the fabric.
- Because `evpn-overlay` peers between loopbacks, an attacker who reaches the loopback range from an exposed host could attempt to spoof or reset the Transmission Control Protocol (TCP) session.
- Notice it: `show bgp l2vpn evpn summary` on a spine shows an unexpected neighbor address or a rising `State/PfxRcd` count.
- Stop it: block host subnets from reaching the loopback range with infrastructure access lists, authenticate `evpn-overlay` sessions (`neighbor evpn-overlay password ...`, or TCP Authentication Option (TCP-AO) where supported), and never activate `l2vpn evpn` on external or untrusted peer groups.

## Further consideration

1. This lab ran iBGP EVPN over an eBGP underlay so spine Route Reflectors preserve leaf VTEP next hops automatically. What extra knobs are needed if you instead run eBGP EVPN directly over the `/31` underlay links?
2. Each overlay session here crosses exactly one leaf-spine link. What happens to `leaf1`'s two EVPN sessions when `leaf1–spine1` fails, and why does `leaf1` still receive every EVPN route?
3. FRR labels the overlay sessions `external link` and sends them with TTL 1. What would break if a third tier of switches sat between the leaves and the Route Reflectors?

## Reference

- [RFC 4760 §8](https://www.rfc-editor.org/rfc/rfc4760#section-8): Multiprotocol capability layout
- [RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724#section-2): End-of-RIB marker for families other than IPv4 unicast
- [RFC 7432 §7](https://www.rfc-editor.org/rfc/rfc7432#section-7): BGP MPLS-Based EVPN NLRI (`AFI 25 / SAFI 70`)
- [RFC 4456 §8, §10](https://www.rfc-editor.org/rfc/rfc4456#section-8): ORIGINATOR_ID and CLUSTER_LIST; a reflector does not modify NEXT_HOP, AS_PATH, LOCAL_PREF or MED
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212#section-3): Default eBGP policy behavior vs iBGP
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `neighbor local-as`, `update-source`, `route-reflector-client`, and EVPN
- [RFC 4760](https://www.rfc-editor.org/rfc/rfc4760): Multiprotocol Extensions for BGP-4
- [FRR 10.4 source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `show bgp summary` prints `NoNeg` when an address family was not received from the peer
