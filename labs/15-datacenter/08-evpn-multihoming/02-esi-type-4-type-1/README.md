# Ethernet Segment Identifier, Route Type 4, and Route Type 1

## Scenario

`h1`'s Link Aggregation Control Protocol (LACP) bond `bond0` now has both uplinks active across `leaf1` and `leaf2`, yet neither leaf knows it shares `h1` with the other. In this lab you bind `lag1` on both leaves to a shared **Ethernet Segment Identifier (ESI)** and watch Border Gateway Protocol Ethernet Virtual Private Network (BGP EVPN) advertise Route Type 4 and Route Type 1 across the fabric.

| Node | Role | Ethernet Segment | ESI |
|------|------|------------------|-----|
| `leaf1` (`10.255.0.11`) | Multihomed Leaf 1 | `es-h1` (`lag1`) | `00:11:11:11:11:11:11:11:11:01` |
| `leaf2` (`10.255.0.12`) | Multihomed Leaf 2 | `es-h1` (`lag1`) | `00:11:11:11:11:11:11:11:11:01` |
| `leaf3` (`10.255.0.13`) | Remote Leaf (`h2`) | — | Imports Type 1 A-D routes |

## Concepts for this lab

In lab 1 you brought up LACP `lag1` across `leaf1` and `leaf2` (`dc-reading-evpn-multihoming` covers the full EVPN multihoming architecture). Here you bind `lag1` to a shared **Ethernet Segment** so BGP EVPN can coordinate `leaf1`, `leaf2`, and remote leaf `leaf3`.

### The 10-byte ESI and EVPN Route Types 4 and 1

Every multihomed access link receives a globally unique 10-byte **ESI** (Request for Comments (RFC) 7432 §5): a 1-byte ESI Type followed by 9 identifier bytes. Here we configure a manual Type `0` ESI (`00:11:11:11:11:11:11:11:11:01`, where leading `00` means operator-assigned; Type `1` auto-derives from LACP System Media Access Control (MAC) address and Key, while all zeros indicates a single-homed port). Binding `lag1` to `es-h1` in `all-active` mode triggers two EVPN route types that coordinate the multihomed pair and all remote leaves (RFC 7432 §8).

**EVPN Route Type 4 — Ethernet Segment (ES) Route** (RFC 7432 §8.1) is tagged with an **ES-Import Route Target (RT)** auto-derived from bytes 1–6 of the ESI (`11:11:11:11:11:11`). Because **only** leaves attached to that exact ESI import that ES-Import RT, `leaf1` and `leaf2` auto-discover each other for Designated Forwarder (DF) election and **Local Bias** split horizon (RFC 8365 §8.3.1, where `leaf2` drops any Broadcast, Unknown Unicast, and Multicast (BUM) Virtual Extensible LAN (VXLAN) packet arriving from peer VXLAN Tunnel Endpoint (VTEP) `10.255.0.11` so `h1`'s own broadcasts never loop back down `lag1`), while `leaf3` ignores Type 4 completely.

**EVPN Route Type 1 — Ethernet Auto-Discovery (A-D) Route** (RFC 7432 §8.2, §8.4) is imported by remote leaves like `leaf3` in two distinct flavors. **A-D per-ES** (`Ethernet Tag = 0xFFFFFFFF` / `MAX-ET`) carries the ESI Label Extended Community with the Single-Active bit set to `0` (`all-active`) and enables **Mass Withdraw**: withdrawing this single route invalidates every Media Access Control (MAC) address behind `es-h1` in one shot. **A-D per-EVI** (`Ethernet Tag = 0`, VXLAN Network Identifier (VNI) `10010`) tells `leaf3` that both `leaf1` and `leaf2` can reach `es-h1` inside `tenant-a`, enabling **Aliasing** in lab 4.

The 10-byte ESI also ties Route Type 2 MAC learning into multihoming. Once `es-h1` is active, any local MAC learned on `lag1.0`—such as `h1`'s MAC—is advertised in Route Type 2 carrying `ESI 00:11:11:11:11:11:11:11:11:01` instead of all zeros. When `leaf2` receives that Route Type 2, seeing its own local ESI tells `leaf2` to program `h1` locally out `lag1.0` instead of over VXLAN, eliminating MAC flapping.

```figure
type: header
title: EVPN Route Type 1, Ethernet Auto-discovery (RFC 7432 §7.1)
fields:
  - {name: Route Type, bits: 8, value: 1, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 25, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:11:11:11:11:11:11:11:11:01", highlight: true, about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, about: "A VLAN tag, or all ones (the maximum value) for a per-segment route (RFC 7432 §8.2)"}
  - {name: MPLS Label, bytes: 3, about: "Label used for aliasing; zero for a per-segment route (RFC 7432 §8.2)"}
```

### Reading the `show` output in this lab

In `show network-instance default protocols bgp routes evpn route-type 4 summary` on `spine1`, verify **two** rows with the exact same `ESI` (`00:11:11:11:11:11:11:11:11:01`) and different `Originator-IP` / `Next-Hop` values (`10.255.0.11` and `10.255.0.12`).

In `show network-instance default protocols bgp routes evpn route-type 1 summary` on `leaf3`:

| Column | Meaning |
|---|---|
| `ESI` | `00:11:11:11:11:11:11:11:11:01` — identifies `es-h1` |
| `Tag-ID` | `4294967295` (`0xFFFFFFFF`, `MAX-ET`) = A-D per-ES; `0` = A-D per-EVI |
| `Next-Hop` | `10.255.0.11` (`leaf1`) and `10.255.0.12` (`leaf2`) — both leaves can reach `es-h1` |

## Before you start

- `dc-evpn-multihoming-mc-lag-no-peer-link`: multi-chassis LACP `lag1` across `leaf1` and `leaf2`.

## How EVPN coordinates two independent leaves

Watch how Route Type 4 stays scoped between `leaf1` and `leaf2` while Route Type 1 propagates to `leaf3`:

```show
title: EVPN Route Type 4 and Type 1 signaling for es-h1
text: Simulate shows leaf1 and leaf2 auto-discovering each other via Type 4 and advertising Type 1 A-D routes to leaf3.
simulate:
  - {path: [leaf1, spine1, leaf2], label: "Type 4 ES (es-h1)", at: 0, color: "#1c7ed6"}
  - {path: [leaf2, spine1, leaf1], label: "Type 4 ES (es-h1)", at: 0.5, color: "#1c7ed6"}
  - {path: [leaf1, spine1, leaf3], label: "Type 1 A-D (per-ES + per-EVI)", at: 1.6, color: "#2b8a3e"}
  - {path: [leaf2, spine1, leaf3], label: "Type 1 A-D (per-ES + per-EVI)", at: 2.1, color: "#2b8a3e"}
```

**Predict.** Once `es-h1` is configured on `leaf1` and `leaf2`, which nodes will import the Route Type 4 (ES) routes—`leaf1` and `leaf2` only, or `leaf3` as well? What about Route Type 1 (A-D)?

**Task 1.** On both `leaf1` and `leaf2`, create Ethernet Segment `es-h1` with `esi 00:11:11:11:11:11:11:11:11:01`, `multi-homing-mode all-active`, and `interface lag1`.

```on:leaf1
enter candidate
set / system network-instance protocols bgp-vpn bgp-instance 1
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 admin-state enable
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 esi 00:11:11:11:11:11:11:11:11:01
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 multi-homing-mode all-active
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 interface lag1
commit now
```

```on:leaf2
enter candidate
set / system network-instance protocols bgp-vpn bgp-instance 1
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 admin-state enable
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 esi 00:11:11:11:11:11:11:11:11:01
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 multi-homing-mode all-active
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 interface lag1
commit now
```

Inspect Route Type 4 on `spine1` and Route Type 1 on `leaf3`, then ping `h2` from `h1`:

```on:spine1
show network-instance default protocols bgp routes evpn route-type 4 summary
```

```on:leaf3
show network-instance default protocols bgp routes evpn route-type 1 summary
```

```vendors
eos:
  cmd: |
    show bgp evpn route-type ethernet-segment
    show bgp evpn route-type auto-discovery
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```bash on:h1
ping -c 4 -W 1 192.168.10.20
```

### What happened

Both `leaf1` and `leaf2` originated Route Type 4 (ES) and Route Type 1 (A-D) for `00:11:11:11:11:11:11:11:11:01`. Only `leaf1` and `leaf2` imported each other's Type 4 routes (matching the ES-Import RT), while `leaf3` imported both leaves' Type 1 A-D routes into `tenant-a`. When `h1` pinged `h2`, its Type 2 MAC route carried `ESI 00:11:11:11:11:11:11:11:11:01` instead of all zeros—telling `leaf3` that `h1` is multihomed.

<details class="deeper"><summary>Going deeper: system bgp-vpn instance and VXLAN Local Bias split horizon</summary>

SR Linux requires `system network-instance protocols bgp-vpn bgp-instance 1` to exist before referencing `bgp-instance 1` under `ethernet-segments` because Yet Another Next Generation (YANG) leafref validation checks the reference at commit time.

For split horizon—preventing `leaf2` from looping a broadcast originated by `leaf1` on `es-h1` back down to `h1`—Virtual Extensible LAN (VXLAN) EVPN uses **Local Bias** (RFC 8365 §8.3.1): when a Broadcast, Unknown Unicast, and Multicast (BUM) VXLAN packet arrives from a peer VXLAN Tunnel Endpoint (VTEP) (`10.255.0.11`) sharing the same ESI, `leaf2` suppresses forwarding it back out `lag1`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-esi-type-4-type-1
```

## Security lens

- Assigning the same ESI accidentally to two *different* servers on different racks causes EVPN to treat them as one multihomed host, misdirecting traffic between unrelated servers.
- Notice it: `show network-instance default protocols bgp routes evpn route-type 4 summary` on a spine shows an unexpected leaf VTEP originating the same ESI.
- Stop it: derive ESIs deterministically from LACP system MACs (Type 1 ESI) or generate unique Type 0 ESIs from your inventory source of truth.

## Further consideration

1. If `h1` hashes all its outbound traffic up `leaf1` (`eth1`), how does `leaf2` learn `h1`'s MAC address so it can forward return traffic locally out `lag1` without tromboning back across the spines?
2. Why does VXLAN EVPN use Local Bias (outer source VTEP address) for split horizon instead of the Multiprotocol Label Switching (MPLS) ESI label defined in RFC 7432 §8.3?

## Reference

- [RFC 7432 §8.1–§8.4](https://www.rfc-editor.org/rfc/rfc7432#section-8.1): EVPN Route Type 4 (ES), Route Type 1 (Ethernet A-D per-ES and per-EVI), and split horizon
- [RFC 8365 §8.3.1](https://www.rfc-editor.org/rfc/rfc8365#section-8.3.1): Local Bias split-horizon filtering for VXLAN EVPN multihoming
- [Nokia SR Linux 25.10 EVPN Multihoming Guide](https://documentation.nokia.com/srlinux/): `ethernet-segments` configuration
