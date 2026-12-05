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

Loopback iBGP with dual spine Route Reflectors delivers three critical benefits. First, an iBGP Route Reflector reflects EVPN routes **without rewriting the BGP next hop** (RFC 4456 §8), so `leaf2` receives `leaf1`'s EVPN routes with next hop `10.255.0.11`—the exact VTEP loopback needed for VXLAN encapsulation. Second, because `10.255.0.1` and `10.255.0.2` are reachable over both spine uplinks via ECMP, cutting a single spine link never drops the EVPN session, and two RRs eliminate any single point of failure without requiring a full `N×(N-1)/2` leaf-to-leaf mesh. Finally, RFC 8212 default-deny applies only to eBGP, so iBGP overlay sessions exchange EVPN routes without needing `accept-all` policies.

To keep two Route Reflectors from looping reflected EVPN updates back and forth, RFC 4456 §8–§9 adds two non-transitive BGP path attributes: `ORIGINATOR_ID` (set to the originating leaf's Router ID, `10.255.0.11`, so `leaf1` discards any reflection of its own route) and `CLUSTER_LIST` (each RR prepends its Cluster ID so an RR drops any route already carrying its own Cluster ID). Meanwhile, SR Linux's per-group `local-as 65500` lets a single BGP process present `AS 65101` on `/31` underlay links while presenting `AS 65500` on loopback overlay sessions—preserving iBGP next-hop transparency without requiring a second BGP daemon.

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

```show
title: iBGP EVPN overlay peering via spine route reflectors
text: Simulate shows leaf1 and leaf2 bringing up loopback iBGP EVPN sessions (AFI 25 / SAFI 70) to spine1.
simulate:
  - {from: leaf1, to: spine1, label: "OPEN EVPN (AS 65500)", at: 0, color: "#1c7ed6"}
  - {from: spine1, to: leaf1, label: "OPEN EVPN (RR)", at: 0.7, color: "#1c7ed6"}
  - {from: leaf2, to: spine1, label: "OPEN EVPN (AS 65500)", at: 1.4, color: "#1c7ed6"}
  - {from: spine1, to: leaf2, label: "OPEN EVPN (RR)", at: 2.1, color: "#1c7ed6"}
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
- [RFC 4456 §8](https://www.rfc-editor.org/rfc/rfc4456#section-8): BGP Route Reflection preserving BGP next hops
- [RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212#section-4): Default eBGP policy behavior vs iBGP
- [Nokia SR Linux 25.10 EVPN Configuration Guide](https://documentation.nokia.com/srlinux/): `afi-safi evpn` and `local-as` overlay peering
