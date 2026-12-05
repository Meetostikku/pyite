# Valley routes and ASN design

## Scenario

Both leaves now load-share across `spine1` and `spine2`, but the `accept-all` export route-map you added in lab 1 introduced a hidden hazard. Each leaf is re-advertising routes learned from one spine right back up to the other spine. In this lab you inspect those **valley routes** and lock down leaf export policy so leaves never act as transit switches.

| Node | Role | Autonomous System Number (ASN) | Local prefixes to advertise |
|------|------|-----|-----------------------------|
| `spine1`, `spine2` | Spines | `65001`, `65002` | — |
| `leaf1` | Leaf | `65101` | `10.255.0.11/32`, `192.168.1.0/24` |
| `leaf2` | Leaf | `65102` | `10.255.0.12/32`, `192.168.2.0/24` |

## Concepts for this lab

You already have active-active Equal-Cost Multi-Path (ECMP) running across your External Border Gateway Protocol (eBGP) underlay (`dc-reading-clos-underlay` covers the full underlay design). This lab examines **valley routing**, **BGP path hunting**, and how **ASN design** pairs with **export policy** to prevent both.

### How a valley route forms and why it hurts

In a Clos fabric, spines are transit nodes and leaves are edge nodes—traffic must never dip down from a spine into a leaf and climb back up to another spine. Yet with `accept-all` on its export side, `leaf1` (AS `65101`) learns `192.168.2.0/24` from `spine1` (`AS_PATH 65001 65102`) and advertises it straight back up to `spine2` (AS `65002`) as `65101 65001 65102`. Because `65002` is not in that `AS_PATH`, Border Gateway Protocol (BGP) loop detection does not reject it, so `spine2` stores a 3-hop **valley route** (Request for Comments (RFC) 7938 §5.1).

Valley routes cause two operational failures. First, if `spine2–leaf2` fails, `spine2` diverts inter-rack transit traffic down through `leaf1`—saturating a top-of-rack switch never sized for spine transit. Second, when `leaf2` fails completely, `spine2` loses its direct 1-hop route (`65102`) and immediately promotes `leaf1`'s stale 3-hop valley route (`65101 65001 65102`) as its new best path, advertising it onward until `leaf1`'s own withdrawal finally arrives. In a fabric with dozens of leaves, every spine hunts through every surviving leaf's valley path in turn—**BGP path hunting**—creating transient micro-loops and stretching convergence from milliseconds to seconds (RFC 7938 §7.2).

### Two complementary defenses

Operators prevent valley routes with two mechanisms that work best together. The first is a **scoped leaf export policy** (RFC 7938 §5.5). On FRR that is two pieces:

- An **Internet Protocol (IP) prefix-list** names prefixes. `ip prefix-list local seq 10 permit 10.255.0.11/32` matches exactly `10.255.0.11/32`; without `ge` or `le` keywords, a prefix-list entry matches only that prefix length, so a `/31` transit link or another rack's `/24` never matches. A prefix-list ends with an implicit deny.
- A **route-map** applies it: `route-map export-local permit 10` with `match ip address prefix-list local` permits a route only if the prefix-list matches. A route-map also ends with an implicit deny, so every other route is dropped.

Attached with `neighbor spines route-map export-local out`, it replaces `accept-all` on the export side. FRR allows one route-map per neighbor and direction, so the new line takes the place of the old one; the import side keeps `accept-all`. Because no spine-learned prefix matches the prefix-list, a leaf can never re-advertise another rack's subnet back up to a spine.

The second defense is a **shared spine ASN** (RFC 7938 §5.1): assign every spine the same ASN (for example `65000`) while keeping every leaf ASN unique. Even if a leaf accidentally leaks `65101 65000 65102` to `spine2`, BGP's built-in `AS_PATH` loop check (RFC 4271 §9) sees `65000` in the path and silently drops the route on receipt—and because every spine advertises the same first ASN, ECMP works even without multipath relax. The Ethernet Virtual Private Network (EVPN) series that follows uses exactly that design.

### Reading the `show` output in this lab

In `show bgp ipv4 unicast 192.168.2.0/24` on `spine2`:

| Field | Meaning |
|---|---|
| `Paths: (2 available, best #1, ...)` | `spine2` holds two routes for `192.168.2.0/24`—the direct 1-hop path and the leaked 3-hop valley path |
| `65102` / `10.0.4.0 from 10.0.4.0` | Received directly from `leaf2` (`10.0.4.0` on `spine2 eth2`); `best (AS Path)` because it is the shorter `AS_PATH` |
| `65101 65001 65102` / `10.0.2.0 from 10.0.2.0` | Received from `leaf1` (`10.0.2.0` on `spine2 eth1`): the valley path |

`show bgp ipv4 unicast neighbors 10.0.1.1 advertised-routes` on `leaf1` lists every prefix `leaf1` sends to `spine1`. After `export-local`, it drops to exactly `2` (`10.255.0.11/32` and `192.168.1.0/24`). `show bgp summary` gives the same count in the `PfxSnt` column.

## Before you start

- `dc-leaf-spine-underlay-ecmp-multipath-relax-frr`: active-active ECMP across both spines.

## Why unrestricted leaf export creates valley routes

Inspect `spine2`'s BGP table right now to see the leaked valley route before fixing it, and what `leaf1` is sending up to `spine1`:

```on:spine2
show bgp ipv4 unicast 192.168.2.0/24
```

```vendors
eos:
  cmd: show ip bgp 192.168.2.0/24
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
junos:
  cmd: show route protocol bgp 192.168.2.0/24
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```

```text
BGP routing table entry for 192.168.2.0/24, version 5
Paths: (2 available, best #1, table default)
  Advertised to peers:
  10.0.2.0 10.0.4.0
  65102
    10.0.4.0 from 10.0.4.0 (10.255.0.12)
      Origin IGP, metric 0, valid, external, best (AS Path)
  65101 65001 65102
    10.0.2.0 from 10.0.2.0 (10.255.0.11)
      Origin IGP, valid, external
```

```on:leaf1
show bgp ipv4 unicast neighbors 10.0.1.1 advertised-routes
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.255.0.1/32    0.0.0.0                                0 65001 i
 *>  10.255.0.2/32    0.0.0.0                                0 65002 i
 *>  10.255.0.11/32   0.0.0.0                  0         32768 i
 *>  10.255.0.12/32   0.0.0.0                                0 65001 65102 i
 *=  10.255.0.12/32   0.0.0.0                                0 65001 65102 i
 *>  192.168.1.0/24   0.0.0.0                  0         32768 i
 *>  192.168.2.0/24   0.0.0.0                                0 65001 65102 i
 *=  192.168.2.0/24   0.0.0.0                                0 65001 65102 i

Total number of prefixes 6
```

Only two of those six belong to `leaf1`. `Next Hop 0.0.0.0` means "me": on eBGP `leaf1` puts its own link address in the `NEXT_HOP` when it sends the route. The `Path` column is the `AS_PATH` as `leaf1` holds it, before it prepends `65101`.

```mermaid
flowchart LR
  S2["spine2 (65002)"] -.->|"valley 65101 65001 65102"| L1["leaf1 (65101)"]
  L1 -.-> S1["spine1 (65001)"]
  S1 -.-> L2["leaf2 (65102)"]
  S2 -->|"direct 65102"| L2
```

```show
title: Eliminating the valley route with export-local
text: Simulate shows the leaked 3-hop route through leaf1, followed by BGP withdrawal once export-local is applied.
simulate:
  - {path: [leaf2, spine1, leaf1, spine2], label: "Valley leak 65101 65001 65102", at: 0, color: "#c92a2a"}
  - {from: leaf1, to: spine2, label: "WITHDRAW 192.168.2.0/24", at: 2.2, color: "#2b8a3e"}
  - {from: leaf2, to: spine2, label: "Direct 65102 only", at: 3.2, color: "#1c7ed6"}
```

| ASN design | Valley-route defense | Needs multipath relax? | When operators pick it |
|---|---|---|---|
| **Unique ASN per spine** (this lab) | Must enforce leaf export policy (`export-local`) | Yes | Multi-pod fabrics or designs needing per-spine `AS_PATH` visibility |
| **Shared ASN across spines** (RFC 7938 §5.1) | Built into BGP `AS_PATH` loop detection | No (2-stage) | Most 2-stage Clos fabrics: simplest loop prevention |

**Predict.** Once you switch `leaf1` and `leaf2` from `accept-all` to `export-local` on the export side (advertising only each leaf's loopback and `/24` server subnet), how many routes will `leaf1` advertise to each spine, and what will disappear from `spine2`'s BGP table?

**Task 1.** On `leaf1` and `leaf2`, create a prefix-list `local` matching only the node's own loopback and server `/24`, build an `export-local` route-map permitting only `local`, and make it the `spines` export route-map in place of `accept-all`.

```on:leaf1
configure terminal
ip prefix-list local seq 10 permit 10.255.0.11/32
ip prefix-list local seq 20 permit 192.168.1.0/24
route-map export-local permit 10
 match ip address prefix-list local
exit
router bgp 65101
 address-family ipv4 unicast
  neighbor spines route-map export-local out
 exit-address-family
end
```

```on:leaf2
configure terminal
ip prefix-list local seq 10 permit 10.255.0.12/32
ip prefix-list local seq 20 permit 192.168.2.0/24
route-map export-local permit 10
 match ip address prefix-list local
exit
router bgp 65102
 address-family ipv4 unicast
  neighbor spines route-map export-local out
 exit-address-family
end
```

Verify `spine2`'s BGP table for `192.168.2.0/24` and `leaf1`'s advertised routes:

```on:spine2
show bgp ipv4 unicast 192.168.2.0/24
```

```text
BGP routing table entry for 192.168.2.0/24, version 5
Paths: (1 available, best #1, table default)
  Advertised to peers:
  10.0.2.0 10.0.4.0
  65102
    10.0.4.0 from 10.0.4.0 (10.255.0.12)
      Origin IGP, metric 0, valid, external, best (First path received)
```

```on:leaf1
show bgp ipv4 unicast neighbors 10.0.1.1 advertised-routes
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.255.0.11/32   0.0.0.0                  0         32768 i
 *>  192.168.1.0/24   0.0.0.0                  0         32768 i

Total number of prefixes 2
```

### What happened

The moment `export-local` replaced `accept-all`, FRR re-ran the outbound policy for every route and sent BGP `UPDATE` withdrawals to `spine2` for `192.168.2.0/24`, `10.255.0.12/32`, and `10.255.0.1/32` (and likewise to `spine1`). `spine2` now holds only the direct 1-hop route to `192.168.2.0/24` from `leaf2` (`best (First path received)`: with one path left there's nothing to compare), and each leaf advertises exactly `2` prefixes per spine.

<details class="deeper"><summary>Going deeper: one route-map per direction, and why the withdrawals came at once</summary>

On FRR a neighbor (or peer group) has at most one route-map per direction, so `neighbor spines route-map export-local out` replaces `accept-all out`; you don't need a `no` line first. Other platforms differ: SR Linux holds a list of export policies evaluated in order, so adding `export-local` behind `accept-all` would change nothing until `accept-all` is removed. If you need several policy pieces on FRR, chain them inside one route-map with `call` or `continue`.

Changing an outbound route-map needs no manual reset: FRR re-evaluates every route against the new map and sends only the difference (withdrawals here). Changing an **inbound** route-map is different: the routes already accepted stay until you ask the peer to resend them with `clear bgp <peer> soft in`, which uses the Route Refresh capability (RFC 2918).

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-valley-routes-frr
```

## Security lens

- A misconfigured or compromised leaf acting as transit can draw inter-rack traffic through a single rack switch, enabling passive traffic inspection or an easy link-saturation outage.
- Route leaks between spines also amplify control-plane churn during link flaps (path hunting), which an attacker who can flap a single link can exploit to spike spine processor load.
- Notice it: `show bgp summary` on a spine shows `State/PfxRcd` from a leaf exceeding its local prefix count, or `show bgp ipv4 unicast` shows an `AS_PATH` longer than 1 hop from a leaf.
- Stop it: enforce strict `export-local` route-maps on leaves, filter by `AS_PATH` length on spines (`bgp as-path access-list leaf-only permit ^[0-9]+$` matched in the import route-map), or share one spine ASN (RFC 7938 §5.1) so BGP drops valley routes automatically.

## Further consideration

1. In a 2-stage fabric, RFC 7938 §5.1 recommends one shared ASN for all spines and unique ASNs per leaf. Why does that break down if you later link two spines directly, and what changes in a 3-stage Clos fabric with super-spines?
2. If you already enforce `export-local` on every leaf, why do many operators still add an inbound `AS_PATH` length filter on spines?
3. The prefix-list matches exact prefixes. What would `ip prefix-list local seq 20 permit 192.168.1.0/24 le 32` let `leaf1` advertise, and why is that a risk?

## Reference

- [RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938#section-5.1): ASN allocation schemes and valley-free routing
- [RFC 7938 §5.5 & §7.2](https://www.rfc-editor.org/rfc/rfc7938#section-5.5): Policy control and controlling BGP path hunting during convergence
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): neighbor route-maps and advertised-routes
- [FRR route-map documentation](https://docs.frrouting.org/en/latest/routemap.html): route-maps and prefix-lists
