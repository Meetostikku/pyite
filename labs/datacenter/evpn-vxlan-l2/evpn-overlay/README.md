# The EVPN overlay control plane

## Before you start

- `dc-leaf-spine-underlay-fast-failover`: leaf-spine External Border Gateway Protocol (eBGP) underlays and Equal-Cost Multi-Path (ECMP) routing.
- `bgp-ibgp-route-reflection-route-reflection`: Internal Border Gateway Protocol (iBGP) and Route Reflectors (RRs).

## Scenario

Your leaf-spine eBGP underlay is up. Both spines share Autonomous System Number (ASN) `65000`, and every loopback is reachable over ECMP. `spine1` and `spine2` already act as iBGP Route Reflectors for overlay ASN `65500`.

Two servers in different racks, `h1` (`192.168.10.10/24`) and `h2` (`192.168.10.20/24`), must share one Layer 2 (L2) Local Area Network (LAN) subnet across this Layer 3 (L3) fabric. In this lab you bring up the control plane for that: Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN) sessions between the spines and the leaves. Each leaf is a Virtual Extensible LAN (VXLAN) node, its rack's VXLAN Tunnel Endpoint (VTEP).

| Node | Role | Underlay ASN | Overlay ASN | Loopback / VTEP address |
|------|------|--------------|-------------|--------------------|
| `spine1`, `spine2` | Spines / EVPN RRs | `65000` | `65500` | `10.255.0.1/32`, `10.255.0.2/32` |
| `leaf1` | Leaf / VTEP | `65101` | `65500` | `10.255.0.11/32` |
| `leaf2` | Leaf / VTEP | `65102` | `65500` | `10.255.0.12/32` |

## Concepts for this lab

For the full background on VXLAN encapsulation, EVPN route types, and control-plane Media Access Control (MAC) learning, read `dc-reading-vxlan-evpn-l2`. Everything you need to build and understand this lab is taught here.

### Why separate the overlay from the underlay

A routed Layer 3 underlay needs no Spanning Tree Protocol (STP), and it uses ECMP across both spines. The catch is that every rack sits in its own Layer 3 subnet. Some workloads need two racks to share one Layer 2 subnet, such as live virtual machine migration or clustered databases. They ride over an **overlay**. Leaves wrap Ethernet frames inside User Datagram Protocol (UDP) and Internet Protocol (IP) packets, addressed from one leaf loopback to another. Spines route only those outer IP packets.

Keeping the two planes apart keeps the fabric simple to run at scale. Spines never hold tenant MAC addresses, tenant IP prefixes or VXLAN state. So onboarding hundreds of new tenants touches only the leaves where those tenants attach. Underlay routing stays tiny and stable: nothing more than `/31` links and `/32` switch loopbacks.

Early VXLAN had no control plane. It flooded unknown frames over underlay multicast to learn where remote MAC addresses were. **Multiprotocol BGP (MP-BGP) EVPN** replaces that flood-and-learn with a BGP control plane (Request for Comments (RFC) 4760, RFC 7432 §7). Two EVPN peers open a Transmission Control Protocol (TCP) session on port `179`. In their `OPEN` capabilities they agree on the EVPN family: Address Family Identifier (AFI) `25` / Subsequent Address Family Identifier (SAFI) `70`. From then on, leaves learn local host MACs on their access ports. They advertise them in BGP `UPDATE` messages before any remote traffic starts.

### Why loopback iBGP with spine Route Reflectors

In this fabric each switch runs two separate layers of BGP peering side by side, inside one BGP process:

- The **underlay** runs eBGP over every `/31` leaf-spine link, `ipv4-unicast` only. Each leaf uses its own rack ASN (`65101`, `65102`), and the spines share `65000`. They exchange `/32` loopbacks.
- The **overlay** runs iBGP from loopback to loopback (the `system0` addresses), `evpn` only, with `local-as 65500` and `peer-as 65500`. `spine1` and `spine2` act as Route Reflectors (RFC 4456).

Each family is switched off where it doesn't belong: `evpn` on the `/31` `spines` peer group, and `ipv4-unicast` on the loopback `evpn-overlay` peer group. That keeps the two planes strictly apart. Tenant EVPN routes can never leak into the underlay peering, and underlay IPv4 prefixes never ride the overlay peering.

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

Loopback iBGP with two spine Route Reflectors brings three benefits:

1. **The next hop survives.** An iBGP Route Reflector reflects EVPN routes **without rewriting the BGP next hop** (RFC 4456 §10). So `leaf2` receives `leaf1`'s EVPN routes with next hop `10.255.0.11`. That is exactly the VTEP loopback it needs for VXLAN encapsulation.
2. **One spine can fail.** Each leaf peers with both RRs. Losing one spine, or one spine link, drops only the overlay session to that spine; the other RR still carries every route. Two RRs also remove the need for a full `N×(N-1)/2` mesh of leaf-to-leaf sessions.
3. **No policy needed.** The RFC 8212 default-deny applies only to eBGP. So the iBGP overlay sessions exchange EVPN routes without any `accept-all` policy.

Why does the session to a failed spine drop at all? The only path from `leaf1` to `spine1`'s loopback is the direct link. A detour through `leaf2` would be a valley, and this lab blocks it twice. First, `leaf2`'s `export-local` policy advertises only its own loopback. Second, even if `leaf2` passed `spine1`'s loopback on, `spine2` would discard a route whose AS path already holds its own ASN `65000` (RFC 4271 §9.1.2). The session isn't torn down at once, though. Nothing tells BGP the peer is gone, so it waits for the hold timer (measured below).

With two Route Reflectors, what stops a reflected update from looping between them? RFC 4456 §8 adds two optional, non-transitive BGP path attributes:

- `ORIGINATOR_ID` is set to the originating leaf's router ID, `10.255.0.11`. `leaf1` discards any reflection of its own route.
- `CLUSTER_LIST` gets each RR's Cluster ID prepended. An RR drops any route that already carries its own Cluster ID.

How does one BGP process speak two ASNs? SR Linux's per-group `local-as 65500` does it. The process presents `AS 65101` on the `/31` underlay links and `AS 65500` on the loopback overlay sessions. The overlay keeps iBGP's untouched next hop, and no second BGP daemon is needed.

One more `local-as` setting matters here. By default SR Linux's `local-as` also has `prepend-global-as true`: "the global ASN value is prepended to the AS path in outbound routes" toward the group's peers (SR Linux 25.10 data model, `srl_nokia-bgp.yang`). On the spines, that would put their global AS `65000` in front of every route they reflect. `leaf2` would then see `leaf1`'s routes with AS path `65000`, although a reflector "SHOULD NOT modify" the AS_PATH it reflects (RFC 4456 §10). That is why both the spines' and the leaves' `evpn-overlay` groups set `local-as prepend-global-as false`.

We captured `spine1`'s reflected BGP UPDATEs both ways in the border-leaf labs (`dc-border-leaf-external-ebgp-type-5`), whose spines use the same `evpn-overlay` group. The AS_PATH was `65000` with the default, and empty with `false`, as it should be inside one AS. Changing the setting resets the group's sessions, so it belongs in the first configuration, as here.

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
  - caption: The leaf1–spine1 cable fails. 10.255.0.1 is now unreachable from leaf1 (a detour via leaf2 and spine2 would be a valley, blocked by the shared spine ASN), so that session drops when its 90-second hold timer runs out. The session to spine2 stays up, and spine2 still reflects every route.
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
  S->>L: UPDATE, empty MP_UNREACH_NLRI (End-of-RIB)
  L->>S: UPDATE, empty MP_UNREACH_NLRI (End-of-RIB)
```

<details class="deeper"><summary>Going deeper: how EVPN rides inside an ordinary BGP UPDATE</summary>

BGP's original UPDATE could only carry IPv4 prefixes. Multiprotocol BGP (RFC 4760) adds two path attributes that wrap any other kind of route:

| Attribute | Type code | Carries |
|---|---|---|
| MP_REACH_NLRI | 14 | AFI (2 bytes), SAFI (1 byte), next-hop length and next hop, then the routes being announced |
| MP_UNREACH_NLRI | 15 | AFI, SAFI, then the routes being withdrawn |

For EVPN the AFI is 25 and the SAFI 70, the next hop is the leaf's VTEP address (`10.255.0.11`, 4 bytes), and each route inside starts with its 1-byte EVPN route type and length (RFC 7432 §7). The other attributes, the BGP ORIGIN Path Attribute (ORIGIN), AS_PATH, LOCAL_PREF and the extended communities that carry Route Targets and the tunnel type, sit beside it in the same UPDATE as usual.

**Capability negotiation.** Each side lists the families it supports in the Multiprotocol capability of its BGP OPEN Message (OPEN) (capability code 1, one entry per AFI/SAFI). A family is active only if *both* lists include it. What happens when the lists share nothing is up to the implementation, so we tried it on SR Linux 25.10: `leaf2`'s `evpn-overlay` group set to `ipv4-unicast` only, `spine1` still offering only EVPN. The session never came up. `leaf2` received `spine1`'s `OPEN`, acknowledged it, then closed the TCP connection (a finish (FIN) segment, then a reset (RST)) without sending a NOTIFICATION. `leaf2` reported `Last-state was opensent, last-event was parseError` and the neighbor sat in `active`. SR Linux also refuses to commit a group with every family disabled: `One of the address families must be enabled.`

**Route reflection attributes.** When a spine reflects a route it adds ORIGINATOR_ID (type code 9, 4 bytes, the originating leaf's router ID) if it isn't already there, and prepends its cluster ID to CLUSTER_LIST (type code 10, a list of 4-byte IDs). Both are optional and non-transitive: they never leave the AS. A long CLUSTER_LIST also loses best-path selection, after the router-ID step, which is how a route that went through fewer reflectors is preferred.

</details>

### Reading the `show` output in this lab

After Task 1, `show network-instance default protocols bgp neighbor` on `leaf1` lists four neighbors:

| Peer IP | Peer Group | ASN | Address Family | What it proves |
|---|---|---|---|---|
| `10.0.1.1`, `10.0.2.1` | `spines` | `65000` | `ipv4-unicast` | Underlay `/31` eBGP sessions carrying VTEP loopbacks |
| `10.255.0.1`, `10.255.0.2` | `evpn-overlay` | `65500` | `evpn` | Overlay loopback iBGP sessions carrying `AFI 25 / SAFI 70` routes |

Check that `State` is `established` on all four rows, and that `evpn` is active only on the loopback peers. In this lab the overlay rows read `[0/0/0]` under `[Rx/Active/Tx]`. No leaf has an EVPN instance yet, so there is no EVPN route to send. The sessions stay up and empty until lab 3 binds `tenant-a` to EVPN.

## Separating the EVPN overlay from the underlay

Keep `ipv4-unicast` strictly on the `/31` `spines` peer group, and `evpn` strictly on the loopback `evpn-overlay` peer group. That keeps tenant routes out of the underlay table, and underlay routes out of the overlay.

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

**Task 1.** On `leaf1` and `leaf2`, enable the `evpn` address family and configure the `evpn-overlay` iBGP peer group (`local-as 65500` without the global AS prepend, `peer-as 65500`, loopback `local-address`) peering with `10.255.0.1` and `10.255.0.2`. The spines already have the same group.

```on:leaf1
enter candidate
set / network-instance default protocols bgp afi-safi evpn admin-state enable
set / network-instance default protocols bgp group spines afi-safi evpn admin-state disable
set / network-instance default protocols bgp group evpn-overlay peer-as 65500
set / network-instance default protocols bgp group evpn-overlay local-as as-number 65500
set / network-instance default protocols bgp group evpn-overlay local-as prepend-global-as false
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
set / network-instance default protocols bgp group evpn-overlay local-as prepend-global-as false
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

Each leaf now runs two clean planes side by side. The `/31` eBGP group (`spines`) advertises only `ipv4-unicast` loopbacks. The loopback iBGP group (`evpn-overlay`) advertises only `evpn` routes. Notice we needed no import or export policy on `evpn-overlay`: RFC 8212's default-deny applies only to eBGP, not iBGP.

### What the overlay session looks like on the wire

We applied Task 1, then reset `leaf1`'s session to `spine1` (neighbor `admin-state disable`, then `enable`). Meanwhile we captured TCP port `179` on `leaf1`'s `e1-1`. Each side's `OPEN` was 49 bytes: the 19-byte BGP header, then these fields:

```figure
type: header
title: "leaf1's OPEN to spine1, as captured on leaf1's e1-1"
note: "Layout from RFC 4271 §4.2."
fields:
  - {name: Version, bits: 8, value: 4}
  - {name: My Autonomous System, short: My AS, bits: 16, value: 65500, highlight: true, about: "The per-group local-as, not the underlay ASN 65101"}
  - {name: Hold Time, bits: 16, value: "90 s"}
  - {name: BGP Identifier, short: BGP ID, bits: 32, value: 10.255.0.11, about: "leaf1's router ID; a reflector copies it into ORIGINATOR_ID"}
  - {name: Opt Param Len, bits: 8, value: 20}
  - {name: "Optional Parameter header", short: "Param 2", bits: 16, value: "type 2 (Capabilities), length 18"}
  - {name: Graceful Restart capability, short: "Cap 64", bits: 32, value: "restart time 300 s"}
  - {name: Multiprotocol capability, short: "Cap 1", bits: 48, value: "AFI 25 / SAFI 70", highlight: true, about: "The only family offered: no IPv4 unicast entry"}
  - {name: Route Refresh capability, short: "Cap 2", bits: 16, value: "(empty)"}
  - {name: 4-octet AS capability, short: "Cap 65", bits: 48, value: 65500}
```

`spine1`'s `OPEN` was the same apart from `BGP ID 10.255.0.1`. There is exactly one Multiprotocol entry, so this session can carry EVPN and nothing else. The underlay sessions on the same cable never offer EVPN. After the `KEEPALIVE` messages, each side sent a 30-byte `UPDATE`, a few seconds apart. It held only an empty `MP_UNREACH_NLRI` for AFI 25 / SAFI 70. That is the End-of-RIB marker for the EVPN family (RFC 4724 §2): "I have sent you everything, which is nothing yet."

**Cutting the leaf1–spine1 cable.** We then set `interface ethernet-1/1 admin-state disable` on `leaf1`. Straight away `leaf1`'s route table lost `10.255.0.1/32`. Only `10.255.0.2/32` and `10.255.0.12/32` stayed, both via `ethernet-1/2`. `spine2` had no route for `10.255.0.1/32` either. A capture on `leaf1`'s `e1-2` saw no packet to `10.255.0.1` at all: with no route, the `KEEPALIVE` messages had nowhere to go.

Yet the overlay session to `10.255.0.1` stayed `established` for between 82 and 87 seconds. Then it dropped to `connect`, and `leaf1` recorded `last-event was holdTime`. That is the 90-second hold time, counted from the last `KEEPALIVE` received before the cut. The session to `spine2` stayed up throughout.

Re-enabling the interface brought the session back, but not at once. In our runs it sat in `connect` for between about 20 and 60 seconds, then went `active` and then `established`. A session in `connect` waits for its next connection attempt (`timers connect-retry` is `120` on this group).

```show
title: BGP on the leaf1–spine1 cable
text: Live. Both the underlay /31 session and the overlay loopback session to spine1 cross this link. Keep this card active while you apply Task 1 to see the EVPN OPENs, the KEEPALIVEs and the empty End-of-RIB UPDATEs.
live:
  link: leaf1:e1-1
  filter: tcp port 179
  label: BGP
  color: "#1c7ed6"
```

<details class="deeper"><summary>Going deeper: overlay local-as in a single BGP instance</summary>

Setting `local-as 65500` and `peer-as 65500` on `evpn-overlay` lets SR Linux run an iBGP EVPN overlay over an eBGP underlay, inside one BGP instance. The alternative is eBGP EVPN directly over the `/31` links. That needs next-hop rewriting turned off on the spines (`next-hop-unchanged`), so the VTEP loopbacks stay intact as EVPN next hops.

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
    why: "They don't. The only other path runs leaf1, spine2, leaf2, spine1, a valley: leaf2 exports only its own loopback, and spine2 would reject a path holding its own ASN 65000. leaf1 loses its route to 10.255.0.1."
  - text: "It drops at once, like the underlay eBGP session on that link"
    why: "The /31 session's own interface went down. The loopback session has no interface of its own, so nothing tells it the peer is gone."
  - text: "It stays established until the 90-second hold timer runs out, then drops"
    correct: true
    why: "In this lab it dropped 82–87 seconds after the cut, with last-event holdTime. The session to spine2 stayed up and carries every route."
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

- iBGP sessions carry no RFC 8212 default-deny policy. So any unauthorized peer that establishes an `evpn-overlay` session with a spine Route Reflector can inject forged MAC or IP routes into every tenant across the fabric.
- `evpn-overlay` peers between loopbacks (multi-hop). An attacker who reaches the loopback subnet from an exposed host could try to spoof or reset the TCP session.
- Notice it: `show network-instance default protocols bgp neighbor` on a spine shows an unexpected neighbor address or rising `received-routes` count in `evpn`.
- Stop it: block host subnets from reaching the loopback `/24` with infrastructure access lists, authenticate `evpn-overlay` sessions with TCP Authentication Option (TCP-AO), and never enable `evpn` on external or untrusted peer groups.

## Further consideration

1. This lab ran iBGP EVPN over an eBGP underlay so spine Route Reflectors preserve leaf VTEP next hops automatically. What extra knobs are needed if you instead run eBGP EVPN directly over the `/31` underlay links?
2. In this lab the loopback session to `spine1` died with the `leaf1`–`spine1` cable, after the hold timer. What would have to change in the fabric for it to survive (think about where else `10.255.0.1` could be learned), and what could make it drop sooner than 90 seconds?

## Reference

- [RFC 4760](https://www.rfc-editor.org/rfc/rfc4760): Multiprotocol Extensions for BGP-4 (MP_REACH_NLRI and MP_UNREACH_NLRI, the Multiprotocol capability)
- [RFC 7432 §7](https://www.rfc-editor.org/rfc/rfc7432#section-7): BGP MPLS-Based EVPN NLRI (`AFI 25 / SAFI 70`)
- [RFC 4456 §8, §10](https://www.rfc-editor.org/rfc/rfc4456#section-8): ORIGINATOR_ID and CLUSTER_LIST; a reflector "SHOULD NOT modify" NEXT_HOP, AS_PATH, LOCAL_PREF or MED
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212#section-3): Default eBGP policy behavior vs iBGP
- [Nokia SR Linux 25.10 EVPN Configuration Guide](https://documentation.nokia.com/srlinux/): `afi-safi evpn` and `local-as` overlay peering
- SR Linux 25.10 data model, `srl_nokia-bgp.yang` (`/opt/srlinux/models/srl_nokia/models/network-instance/` on any SR Linux node): `local-as prepend-global-as` and `prepend-local-as` descriptions
- [RFC 4271 §4.2, §9.1.2](https://www.rfc-editor.org/rfc/rfc4271#section-4.2): OPEN message format; a route whose AS path holds the local ASN is not considered
- [RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724#section-2): End-of-RIB marker (an `UPDATE` with an empty `MP_UNREACH_NLRI` for other families)
- Measured in this lab (SR Linux 25.10): `tcpdump` on `leaf1`'s `e1-1` and `e1-2`, `show network-instance default protocols bgp neighbor 10.255.0.1 detail`, route tables on `leaf1` and `spine2`, and a mismatched-family test on `leaf2`
