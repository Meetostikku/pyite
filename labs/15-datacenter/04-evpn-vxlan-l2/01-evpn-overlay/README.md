# The EVPN overlay control plane

## Scenario

Your leaf-spine External Border Gateway Protocol (eBGP) underlay is up: both spines share Autonomous System Number (ASN) `65000`, every loopback is reachable over Equal-Cost Multi-Path (ECMP), and `spine1` and `spine2` already act as Internal Border Gateway Protocol (iBGP) Route Reflectors (RRs) for overlay ASN `65500`.

Two servers in different racks—`h1` (`192.168.10.10/24`) and `h2` (`192.168.10.20/24`)—must share one Layer 2 (L2) Local Area Network (LAN) subnet across this Layer 3 (L3) fabric. In this lab you bring up the Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN) overlay control plane between the spines and the leaves—the Virtual Extensible LAN (VXLAN) nodes that act as each rack's VXLAN Tunnel Endpoint (VTEP).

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

Early VXLAN had no control plane and relied on flooding unknown frames over underlay multicast to learn remote MAC addresses. **Multiprotocol BGP (MP-BGP) EVPN** (RFC 4760; Address Family Identifier (AFI) `25` / Subsequent Address Family Identifier (SAFI) `70`, Request for Comments (RFC) 7432 §7) replaces flood-and-learn with a BGP control plane. When two EVPN peers bring up a Transmission Control Protocol (TCP) port `179` session, they negotiate `AFI 25 / SAFI 70` in their `OPEN` capabilities; thereafter, leaves learn local host MACs on access ports and advertise them in BGP `UPDATE` messages before remote traffic even begins.

### Why loopback iBGP with spine Route Reflectors

In this fabric, each switch runs two independent BGP peering layers in parallel inside one BGP process. The **underlay** runs eBGP (`ipv4-unicast` only) over every `/31` leaf-spine link using each leaf's unique rack ASN (`65101`, `65102`) and the shared spine ASN (`65000`), exchanging `/32` loopbacks. The **overlay** runs loopback-to-loopback iBGP (`evpn` only) using `local-as 65500` and `peer-as 65500` between `system0` addresses, with `spine1` and `spine2` acting as Route Reflectors (RFC 4456).

Disabling `evpn` on the `/31` `spines` peer group and disabling `ipv4-unicast` on the loopback `evpn-overlay` peer group keeps the two planes strictly isolated. Tenant EVPN routes can never leak into the underlay peering, and underlay IPv4 prefixes are never carried over the overlay peering.

```show
title: Two BGP layers on the same cables
text: Simulated. leaf1's four sessions and what each one is allowed to carry.
start:
  ports:
    leaf1:e1-1: {text: "eBGP · ipv4", tone: info}
    leaf1:e1-2: {text: "eBGP · ipv4", tone: info}
simulate:
  - caption: The underlay first. Over its /31 links leaf1 (AS 65101) tells the spines (AS 65000) only its loopback, 10.255.0.11/32.
    send:
      - {from: leaf1, to: spine1, label: "ipv4 · 10.255.0.11/32", color: "#2b8a3e"}
      - {from: leaf1, to: spine2, label: "ipv4 · 10.255.0.11/32", color: "#2b8a3e"}
  - caption: With loopbacks reachable, leaf1 opens iBGP sessions from 10.255.0.11 to the spines' loopbacks 10.255.0.1 and 10.255.0.2, as AS 65500, offering only AFI 25 / SAFI 70, EVPN.
    send:
      - {from: leaf1, to: spine1, label: "OPEN · AS 65500 · EVPN", color: "#1c7ed6"}
      - {from: leaf1, to: spine2, label: "OPEN · AS 65500 · EVPN", color: "#1c7ed6"}
    ports:
      leaf1:e1-1: {text: "+ iBGP · evpn", tone: ok}
      leaf1:e1-2: {text: "+ iBGP · evpn", tone: ok}
  - caption: These packets still ride the same cables, but tenant routes only ever travel in the EVPN sessions, and the /31 sessions never carry EVPN.
```

Loopback iBGP with dual spine Route Reflectors delivers three critical benefits. First, an iBGP Route Reflector reflects EVPN routes **without rewriting the BGP next hop** (RFC 4456 §10), so `leaf2` receives `leaf1`'s EVPN routes with next hop `10.255.0.11`—the exact VTEP loopback needed for VXLAN encapsulation. Second, each leaf peers with both RRs, so losing one spine (or one spine link) drops only the overlay session to that spine while the other RR still carries every route, and two RRs remove the need for a full `N×(N-1)/2` leaf-to-leaf mesh. The session to the failed spine does drop: with the shared spine ASN `65000`, the only path from `leaf1` to `spine1`'s loopback is the direct link, because a detour through `leaf2` would be a valley that the loop check forbids. Finally, RFC 8212 default-deny applies only to eBGP, so iBGP overlay sessions exchange EVPN routes without needing `accept-all` policies.

To keep two Route Reflectors from looping reflected EVPN updates back and forth, RFC 4456 §8 adds two optional, non-transitive BGP path attributes: `ORIGINATOR_ID` (set to the originating leaf's Router ID, `10.255.0.11`, so `leaf1` discards any reflection of its own route) and `CLUSTER_LIST` (each RR prepends its Cluster ID so an RR drops any route already carrying its own Cluster ID). Meanwhile, SR Linux's per-group `local-as 65500` lets a single BGP process present `AS 65101` on `/31` underlay links while presenting `AS 65500` on loopback overlay sessions—preserving iBGP next-hop transparency without requiring a second BGP daemon.

```show
title: A reflected route keeps leaf1 as next hop, and never loops back
text: Simulated. leaf1 sends one EVPN route; spine1 reflects it.
tables:
  "EVPN route from leaf1, as received":
    columns: [receiver, next hop, ORIGINATOR_ID]
    rows: []
simulate:
  - caption: leaf1 sends an EVPN route to its route reflector spine1, next hop 10.255.0.11.
    send: [{from: leaf1, to: spine1, label: "EVPN · NH 10.255.0.11", color: "#1c7ed6"}]
  - caption: spine1 reflects it to its other client, leaf2. It adds ORIGINATOR_ID 10.255.0.11 and its Cluster ID to CLUSTER_LIST, but leaves the next hop alone.
    send: [{from: spine1, to: leaf2, label: "EVPN · NH 10.255.0.11", color: "#1c7ed6"}]
    tables: {"EVPN route from leaf1, as received": {set: [[leaf2, 10.255.0.11, 10.255.0.11]]}}
  - caption: If a copy of the route ever came back to leaf1, leaf1 would see its own router ID in ORIGINATOR_ID and discard it.
    send: [{from: spine2, to: leaf1, label: "reflected copy", color: "#c92a2a", drop: "ORIGINATOR_ID is me"}]
  - caption: The leaf1–spine1 cable fails. 10.255.0.1 is now unreachable from leaf1 (a detour via spine2 and leaf2 would be a valley, blocked by the shared spine ASN), so that session drops. The session to spine2 stays up, and spine2 still reflects every route.
    links: {leaf1:e1-1: down}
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

**Capability negotiation.** Each side lists the families it supports in the Multiprotocol capability of its BGP OPEN Message (OPEN) (capability code 1, one entry per AFI/SAFI). A family is active only if *both* lists include it. If one leaf forgets to enable EVPN, the session can still come up, and EVPN simply never flows. On SR Linux the neighbor then shows `established` but with no `evpn` in its negotiated address families, and nothing is exchanged.

**Route reflection attributes.** When a spine reflects a route it adds ORIGINATOR_ID (type code 9, 4 bytes, the originating leaf's router ID) if it isn't already there, and prepends its cluster ID to CLUSTER_LIST (type code 10, a list of 4-byte IDs). Both are optional and non-transitive: they never leave the AS. A long CLUSTER_LIST also loses best-path selection, after the router-ID step, which is how a route that went through fewer reflectors is preferred.

</details>

### Reading the `show` output in this lab

When you run `show network-instance default protocols bgp neighbor` on `leaf1`, you will see four neighbors:

| Peer IP | Peer Group | ASN | Address Family | What it proves |
|---|---|---|---|---|
| `10.0.1.1`, `10.0.2.1` | `spines` | `65000` | `ipv4-unicast` | Underlay `/31` eBGP sessions carrying VTEP loopbacks |
| `10.255.0.1`, `10.255.0.2` | `evpn-overlay` | `65500` | `evpn` | Overlay loopback iBGP sessions carrying `AFI 25 / SAFI 70` routes |

Check that `Session State` is `established` on all four rows and that `evpn` is active only on the loopback peers.

## Before you start

- `dc-leaf-spine-underlay-fast-failover`: leaf-spine eBGP underlays and ECMP routing.
- `bgp-ibgp-route-reflection-route-reflection`: iBGP and Route Reflectors.

## Separating the EVPN overlay from the underlay

Keeping `ipv4-unicast` strictly on the `/31` `spines` peer group and `evpn` strictly on the loopback `evpn-overlay` peer group prevents underlay link flaps from tearing down overlay sessions and keeps tenant routes out of the underlay table.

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
  - caption: leaf1 opens TCP port 179 from its loopback 10.255.0.11 to spine1's loopback 10.255.0.1, reachable over the underlay, and sends an OPEN in overlay AS 65500 offering only the EVPN family.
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

**Predict.** Why do we disable `evpn` on the underlay `spines` peer group and disable `ipv4-unicast` on the overlay `evpn-overlay` peer group?

**Task 1.** On `leaf1` and `leaf2`, enable the `evpn` address family and configure the `evpn-overlay` iBGP peer group (`local-as 65500`, `peer-as 65500`, loopback `local-address`) peering with `10.255.0.1` and `10.255.0.2`.

```on:leaf1
enter candidate
set / network-instance default protocols bgp afi-safi evpn admin-state enable
set / network-instance default protocols bgp group spines afi-safi evpn admin-state disable
set / network-instance default protocols bgp group evpn-overlay peer-as 65500
set / network-instance default protocols bgp group evpn-overlay local-as as-number 65500
set / network-instance default protocols bgp group evpn-overlay afi-safi ipv4-unicast admin-state disable
set / network-instance default protocols bgp group evpn-overlay afi-safi evpn admin-state enable
set / network-instance default protocols bgp group evpn-overlay transport local-address 10.255.0.11
set / network-instance default protocols bgp neighbor 10.255.0.1 peer-group evpn-overlay
set / network-instance default protocols bgp neighbor 10.255.0.2 peer-group evpn-overlay
commit now
```

```on:leaf2
enter candidate
set / network-instance default protocols bgp afi-safi evpn admin-state enable
set / network-instance default protocols bgp group spines afi-safi evpn admin-state disable
set / network-instance default protocols bgp group evpn-overlay peer-as 65500
set / network-instance default protocols bgp group evpn-overlay local-as as-number 65500
set / network-instance default protocols bgp group evpn-overlay afi-safi ipv4-unicast admin-state disable
set / network-instance default protocols bgp group evpn-overlay afi-safi evpn admin-state enable
set / network-instance default protocols bgp group evpn-overlay transport local-address 10.255.0.12
set / network-instance default protocols bgp neighbor 10.255.0.1 peer-group evpn-overlay
set / network-instance default protocols bgp neighbor 10.255.0.2 peer-group evpn-overlay
commit now
```

Verify both `ipv4-unicast` (underlay) and `evpn` (overlay) sessions are `established` on `leaf1`:

```on:leaf1
show network-instance default protocols bgp neighbor
```

```vendors
eos:
  cmd: show bgp evpn summary
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

### What happened

Each leaf now runs two clean planes in parallel: `/31` eBGP (`spines`) advertises only `ipv4-unicast` loopbacks, while loopback iBGP (`evpn-overlay`) advertises only `evpn` routes. Notice we did not need an import or export policy on `evpn-overlay`—RFC 8212's default-deny applies only to eBGP, not iBGP.

<details class="deeper"><summary>Going deeper: overlay local-as in a single BGP instance</summary>

Setting `local-as 65500` and `peer-as 65500` on `evpn-overlay` lets SR Linux run an iBGP EVPN overlay over an eBGP underlay inside one BGP instance. The alternative—running eBGP EVPN directly over `/31` links—requires disabling next-hop rewriting (`next-hop-unchanged`) on the spines so VTEP loopbacks stay intact as EVPN next hops.

</details>

```quiz
question: "leaf2 receives leaf1's EVPN route through spine1. Why is the next hop 10.255.0.11 and not spine1's address?"
choices:
  - text: "An iBGP route reflector reflects routes without changing the next hop"
    correct: true
    why: "RFC 4456 reflection leaves the next hop alone, so leaf2 tunnels straight to leaf1's VTEP loopback."
  - text: "leaf2 rewrites it to the address it received the UPDATE on"
    why: "A BGP receiver never rewrites the next hop; it uses what the route carries."
  - text: "Because the session is eBGP"
    why: "eBGP usually does rewrite the next hop to the sender's address; the overlay is iBGP (AS 65500) precisely so it doesn't."
```

```quiz
question: "You cut the leaf1–spine1 cable. What happens to leaf1's EVPN session with spine1 (10.255.0.1)?"
choices:
  - text: "It stays up, because the loopbacks remain reachable over other links"
    correct: true
    why: "The iBGP session runs between loopbacks, and the underlay still has a path between them; only a /31 session rides that one cable."
  - text: "It drops at once, like the underlay eBGP session on that link"
    why: "The /31 eBGP session drops because its addresses were on that link; the loopback session doesn't depend on any one link."
  - text: "It drops after the 90-second hold timer"
    why: "Nothing stops the KEEPALIVEs; they're simply routed another way."
```

```quiz
question: "Why does the evpn-overlay group need no import or export policy, while the eBGP spines group did?"
choices:
  - text: "RFC 8212's default deny applies only to eBGP sessions"
    correct: true
    why: "The overlay is iBGP (AS 65500 on both ends), so routes flow without explicit policy."
  - text: "EVPN routes are exempt from all BGP policy"
    why: "EVPN routes can be filtered by policy; it's just not required on iBGP."
  - text: "The spines attach the policy for the leaves"
    why: "Policy is local to each router; leaf1 would need its own if it were required."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-evpn-overlay
```

## Security lens

- Because iBGP sessions carry no RFC 8212 default-deny policy, any unauthorized peer that establishes an `evpn-overlay` session with a spine Route Reflector can inject forged MAC or IP routes into every tenant across the fabric.
- Because `evpn-overlay` peers between loopbacks (multi-hop), an attacker who reaches the loopback subnet from an exposed host could attempt to spoof or reset the Transmission Control Protocol (TCP) session.
- Notice it: `show network-instance default protocols bgp neighbor` on a spine shows an unexpected neighbor address or rising `received-routes` count in `evpn`.
- Stop it: block host subnets from reaching the loopback `/24` with infrastructure access lists, authenticate `evpn-overlay` sessions with TCP Authentication Option (TCP-AO), and never enable `evpn` on external or untrusted peer groups.

## Further consideration

1. This lab ran iBGP EVPN over an eBGP underlay so spine Route Reflectors preserve leaf VTEP next hops automatically. What extra knobs are needed if you instead run eBGP EVPN directly over the `/31` underlay links?
2. Why does loopback-to-loopback peering survive a single spine-link failure when direct `/31` peering would drop the session immediately?

## Reference

- [RFC 7432 §7](https://www.rfc-editor.org/rfc/rfc7432#section-7): BGP MPLS-Based EVPN NLRI (`AFI 25 / SAFI 70`)
- [RFC 4456 §8, §10](https://www.rfc-editor.org/rfc/rfc4456#section-8): ORIGINATOR_ID and CLUSTER_LIST; a reflector does not modify NEXT_HOP, AS_PATH, LOCAL_PREF or MED
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212#section-3): Default eBGP policy behavior vs iBGP
- [Nokia SR Linux 25.10 EVPN Configuration Guide](https://documentation.nokia.com/srlinux/): `afi-safi evpn` and `local-as` overlay peering
- [RFC 4760](https://www.rfc-editor.org/rfc/rfc4760): Multiprotocol Extensions for BGP-4
