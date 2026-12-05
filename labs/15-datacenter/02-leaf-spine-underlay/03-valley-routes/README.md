# Valley routes and ASN design

## Scenario

Both leaves now load-share across `spine1` and `spine2`, but the `accept-all` export policy you added in lab 1 introduced a hidden hazard. Each leaf is re-advertising routes learned from one spine right back up to the other spine. In this lab you inspect those **valley routes** and lock down leaf export policy so leaves never act as transit switches.

| Node | Role | Autonomous System Number (ASN) | Local prefixes to advertise |
|------|------|-----|-----------------------------|
| `spine1`, `spine2` | Spines | `65001`, `65002` | — |
| `leaf1` | Leaf | `65101` | `10.255.0.11/32`, `192.168.1.0/24` |
| `leaf2` | Leaf | `65102` | `10.255.0.12/32`, `192.168.2.0/24` |

## Concepts for this lab

You already have active-active Equal-Cost Multi-Path (ECMP) running across your External Border Gateway Protocol (eBGP) underlay (`dc-reading-clos-underlay` covers the full underlay design). This lab examines **valley routing**, **BGP path hunting**, and how **ASN design** pairs with **export policy** to prevent both.

### How a valley route forms and why it hurts

In a Clos fabric, spines are transit nodes and leaves are edge nodes—traffic must never dip down from a spine into a leaf and climb back up to another spine. Yet with `accept-all` on its export policy, `leaf1` (AS `65101`) learns `192.168.2.0/24` from `spine1` (`AS_PATH [65001, 65102]`) and advertises it straight back up to `spine2` (`AS 65002`) as `[65101, 65001, 65102]`. Because `65002` is not in that `AS_PATH`, Border Gateway Protocol (BGP) loop detection does not reject it, so `spine2` stores a 3-hop **valley route** (Request for Comments (RFC) 7938 §5.1).

Valley routes cause two operational failures. First, if `spine2–leaf2` fails, `spine2` diverts inter-rack transit traffic down through `leaf1`—saturating a top-of-rack switch never sized for spine transit. Second, when `leaf2` fails completely, `spine2` loses its direct 1-hop route `[65102]` and immediately promotes `leaf1`'s stale 3-hop valley route `[65101, 65001, 65102]` as its new best path, advertising it onward until `leaf1`'s own withdrawal finally arrives. In a fabric with dozens of leaves, every spine hunts through every surviving leaf's valley path in turn—**BGP path hunting**—creating transient micro-loops and stretching convergence from milliseconds to seconds (RFC 7938 §7.2).

### Two complementary defenses

Operators prevent valley routes with two mechanisms that work best together. The first is a **scoped leaf export policy** (RFC 7938 §5.5): each leaf defines a `prefix-set` matching only its own `/32` loopback and local server `/24` with `mask-length-range exact`, paired with `default-action policy-result reject`. Because no spine-learned prefix matches the `prefix-set`, a leaf can never re-advertise another rack's subnet or a `/31` transit link back up to a spine.

The second defense is a **shared spine ASN** (RFC 7938 §5.1): assign every spine the same ASN (for example `65000`) while keeping every leaf ASN unique. Even if a leaf accidentally leaks `[65101, 65000, 65102]` to `spine2`, BGP's built-in `AS_PATH` loop check (RFC 4271 §9) sees `65000` in the path and silently drops the route on receipt—and because every spine advertises the same first ASN, ECMP works even without `allow-multiple-as`.

### Reading the `show` output in this lab

In `show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24` on `spine2`:

| Field | Meaning |
|---|---|
| `Received Paths: 2` | `spine2` holds two routes for `192.168.2.0/24`—the direct 1-hop path and the leaked 3-hop valley path |
| `Route source : neighbor 10.0.2.0` | Received from `leaf1` (`10.0.2.0` on `spine2 e1-1`), carrying valley `AS_PATH [65101, 65001, 65102]` |
| `Route source : neighbor 10.0.4.0` | Received directly from `leaf2` (`10.0.4.0` on `spine2 e1-2`), `<Best,Valid,Used,>` with `AS_PATH [65102]` |

In `show network-instance default protocols bgp neighbor` on `leaf1`, check `Sent Routes` per spine: after `export-local`, it drops to exactly `2` (`10.255.0.11/32` and `192.168.1.0/24`).

## Before you start

- `dc-leaf-spine-underlay-ecmp-multipath-relax`: active-active ECMP across both spines.

## Why unrestricted leaf export creates valley routes

Inspect `spine2`'s BGP table right now to see the leaked valley route before fixing it:

```on:spine2
show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24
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
Network: 192.168.2.0/24
Received Paths: 2
  Path 1: <Valid,>
    Route source    : neighbor 10.0.2.0
    Path            :  i [65101, 65001, 65102]
  Path 2: <Best,Valid,Used,>
    Route source    : neighbor 10.0.4.0
    Path            :  i [65102]
```

```mermaid
flowchart LR
  S2["spine2 (65002)"] -.->|"valley [65101 65001 65102]"| L1["leaf1 (65101)"]
  L1 -.-> S1["spine1 (65001)"]
  S1 -.-> L2["leaf2 (65102)"]
  S2 -->|"direct [65102]"| L2
```

```show
title: Eliminating the valley route with export-local
text: Simulate shows the leaked 3-hop route through leaf1, followed by BGP withdrawal once export-local is applied.
simulate:
  - {path: [leaf2, spine1, leaf1, spine2], label: "Valley leak [65101 65001 65102]", at: 0, color: "#c92a2a"}
  - {from: leaf1, to: spine2, label: "WITHDRAW 192.168.2.0/24", at: 2.2, color: "#2b8a3e"}
  - {from: leaf2, to: spine2, label: "Direct [65102] only", at: 3.2, color: "#1c7ed6"}
```

| ASN design | Valley-route defense | Needs `allow-multiple-as`? | When operators pick it |
|---|---|---|---|
| **Unique ASN per spine** (this lab) | Must enforce leaf export policy (`export-local`) | Yes | Multi-pod fabrics or designs needing per-spine `AS_PATH` visibility |
| **Shared ASN across spines** (RFC 7938 §5.1) | Built into BGP `AS_PATH` loop detection | No (2-stage) | Most 2-stage Clos fabrics: simplest loop prevention |

**Predict.** Once you switch `leaf1` and `leaf2` from `accept-all` to `export-local` (advertising only each leaf's loopback and `/24` server subnet), how many routes will `leaf1` advertise to each spine, and what will disappear from `spine2`'s BGP table?

**Task 1.** On `leaf1` and `leaf2`, create a `prefix-set local` matching only the node's own loopback and server `/24`, build an `export-local` policy accepting only `local`, and replace `accept-all` as the `spines` export policy.

```on:leaf1
enter candidate
set / routing-policy prefix-set local prefix 10.255.0.11/32 mask-length-range exact
set / routing-policy prefix-set local prefix 192.168.1.0/24 mask-length-range exact
set / routing-policy policy export-local statement 10 match prefix prefix-set local
set / routing-policy policy export-local statement 10 action policy-result accept
set / routing-policy policy export-local default-action policy-result reject
delete / network-instance default protocols bgp group spines export-policy
set / network-instance default protocols bgp group spines export-policy [ export-local ]
commit now
```

```on:leaf2
enter candidate
set / routing-policy prefix-set local prefix 10.255.0.12/32 mask-length-range exact
set / routing-policy prefix-set local prefix 192.168.2.0/24 mask-length-range exact
set / routing-policy policy export-local statement 10 match prefix prefix-set local
set / routing-policy policy export-local statement 10 action policy-result accept
set / routing-policy policy export-local default-action policy-result reject
delete / network-instance default protocols bgp group spines export-policy
set / network-instance default protocols bgp group spines export-policy [ export-local ]
commit now
```

Verify `spine2`'s BGP table for `192.168.2.0/24` and `leaf1`'s sent-route count:

```on:spine2
show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24
```

```on:leaf1
show network-instance default protocols bgp neighbor
```

### What happened

The moment `export-local` replaced `accept-all`, `leaf1` sent BGP `UPDATE` withdrawals to `spine2` for `192.168.2.0/24`, `10.255.0.12/32`, and `10.255.0.1/32` (and likewise to `spine1`). `spine2` now holds only the direct 1-hop route to `192.168.2.0/24` from `leaf2`, and each leaf advertises exactly `2` prefixes per spine.

<details class="deeper"><summary>Going deeper: why delete comes before set on export-policy</summary>

In SR Linux, `export-policy` is a leaf-list evaluated in order. Running `set / … export-policy [ export-local ]` without `delete` appends `export-local` after `accept-all`, so `accept-all` would keep matching and leaking valley routes. Deleting the leaf-list first ensures only `export-local` runs.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-valley-routes
```

## Security lens

- A misconfigured or compromised leaf acting as transit can draw inter-rack traffic through a single rack switch, enabling passive traffic inspection or an easy link-saturation outage.
- Route leaks between spines also amplify control-plane churn during link flaps (path hunting), which an attacker who can flap a single link can exploit to spike spine processor load.
- Notice it: `show network-instance default protocols bgp neighbor` on a spine shows `received-routes` from a leaf exceeding its local prefix count, or `show network-instance default protocols bgp routes ipv4` shows an `AS_PATH` longer than 1 hop from a leaf.
- Stop it: enforce strict `export-local` policies on leaves, filter by `AS_PATH` length (1 hop) on spines, or share one spine ASN (RFC 7938 §5.1) so BGP drops valley routes automatically.

## Further consideration

1. In a 2-stage fabric, RFC 7938 §5.1 recommends one shared ASN for all spines and unique ASNs per leaf. Why does that break down if you later link two spines directly, and what changes in a 3-stage Clos fabric with super-spines?
2. If you already enforce `export-local` on every leaf, why do many operators still add an inbound `AS_PATH` length filter on spines?

## Reference

- [RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938#section-5.1): ASN allocation schemes and valley-free routing
- [RFC 7938 §5.5 & §7.2](https://www.rfc-editor.org/rfc/rfc7938#section-5.5): Policy control and controlling BGP path hunting during convergence
- [Nokia SR Linux 25.10 Routing Policy Guide](https://documentation.nokia.com/srlinux/): `prefix-set` and `export-policy` leaf-list behavior
