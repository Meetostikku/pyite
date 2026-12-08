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

Valley routes cause two operational failures. First, if `spine2–leaf2` fails, `spine2` diverts inter-rack transit traffic down through `leaf1`—saturating a top-of-rack switch never sized for spine transit. Second, when `leaf2` fails completely, `spine2` loses its direct 1-hop route `[65102]` and immediately promotes `leaf1`'s stale 3-hop valley route `[65101, 65001, 65102]` as its new best path, advertising it onward until `leaf1`'s own withdrawal finally arrives. In a fabric with dozens of leaves, every spine hunts through every surviving leaf's valley path in turn—**BGP path hunting**—creating transient micro-loops and stretching convergence from milliseconds to seconds (RFC 7938 §5.1, §7.2).

```show
title: leaf2 fails and spine2 hunts through the valley path
text: Simulated, before the fix. spine2 holds the direct path [65102] and leaf1's leaked [65101, 65001, 65102].
tables:
  "spine2: paths to 192.168.2.0/24":
    columns: [source, AS path, state]
    rows:
      - [leaf2 10.0.4.0, "65102", best]
      - [leaf1 10.0.2.0, "65101 65001 65102", valid]
simulate:
  - caption: leaf2 fails completely, so both its uplinks go down and spine2 loses the direct path.
    links: {leaf2:e1-1: down, leaf2:e1-2: down}
    tables: {"spine2: paths to 192.168.2.0/24": {del: [leaf2 10.0.4.0]}}
  - caption: spine2 promotes leaf1's stale valley path to best, as if 192.168.2.0/24 were still reachable through leaf1 and spine1, and advertises the change.
    tables: {"spine2: paths to 192.168.2.0/24": {set: [[leaf1 10.0.2.0, "65101 65001 65102", "best (stale)"]]}}
    send: [{from: spine2, to: leaf1, label: "UPDATE · via valley", color: "#c92a2a", drop: "own AS 65101 in path"}]
  - caption: Meanwhile spine1 has withdrawn the prefix from leaf1, so leaf1 withdraws its leaked copy from spine2. Only now is the prefix truly gone. With dozens of leaves, this repeats once per leaked copy.
    send:
      - {from: spine1, to: leaf1, label: WITHDRAW, color: "#c92a2a"}
      - {from: leaf1, to: spine2, label: WITHDRAW, color: "#c92a2a", at: 0.7}
    tables: {"spine2: paths to 192.168.2.0/24": {del: [leaf1 10.0.2.0]}}
```

<details class="deeper"><summary>Going deeper: why each round of path hunting costs time</summary>

Path hunting is what any path-vector protocol does when a prefix disappears and stale alternatives remain. Each router that still holds a backup promotes it and tells its neighbours, who may promote *their* backups, until the last withdrawal arrives and everyone agrees the prefix is gone. With *n* leaves all leaking, a spine can try up to *n − 1* alternatives in turn.

Two things set the price of each round. Processing and sending a BGP UPDATE message takes time that depends on the router's processor, the table size and the implementation. On top of that, BGP may wait the **Minimum Route Advertisement Interval (MRAI)** between two UPDATEs for the same prefix to the same neighbour: RFC 4271 §9.2.1.1 defines it and §10 suggests 30 seconds on eBGP. Data center implementations run with a far smaller value, but the principle stands: announcements of new paths can be rate-limited, while the first withdrawals after an event are commonly sent without waiting (RFC 7938 §7.2; RFC 4271 itself allows MRAI on withdrawals too). A fabric with no valley paths only ever sends withdrawals when a leaf dies, so it converges in one round.

While the hunt runs, packets follow the stale path: `spine2` sends them to `leaf1`, `leaf1` (which by now may have no route, or a route back via a spine) drops or bounces them. Those are the transient micro-loops RFC 7938 §7.5 describes.

</details>

### Two complementary defenses

Operators prevent valley routes with two mechanisms that work best together. The first is a **scoped leaf export policy** (RFC 7938 §5.2.3 covers which prefixes each tier advertises): each leaf defines a `prefix-set` matching only its own `/32` loopback and local server `/24` with `mask-length-range exact`, paired with `default-action policy-result reject`. `mask-length-range exact` means "this prefix and this length only"; a range such as `24..32` would also match every longer prefix inside the `/24`, which is how a leaf could leak a more-specific `/25` or `/32` by accident. Because no spine-learned prefix matches the `prefix-set`, a leaf can never re-advertise another rack's subnet or a `/31` transit link back up to a spine.

```show
title: export-local lets out only leaf1's own prefixes
text: Simulated. leaf1's export policy checks each route against prefix-set local before advertising it.
start:
  ports: {leaf1:e1-2: {text: export-local, tone: ok}}
simulate:
  - caption: leaf1's own loopback 10.255.0.11/32 matches prefix-set local exactly, so it goes out to spine2.
    send: [{from: leaf1, to: spine2, label: "UPDATE 10.255.0.11/32", color: "#2b8a3e"}]
  - caption: Its server subnet 192.168.1.0/24 matches too and is advertised.
    send: [{from: leaf1, to: spine2, label: "UPDATE 192.168.1.0/24", color: "#2b8a3e"}]
  - caption: 192.168.2.0/24 was learned from spine1. It isn't in the prefix-set, so the default action rejects it and it never leaves leaf1.
    send: [{from: leaf1, to: spine2, label: "192.168.2.0/24", color: "#c92a2a", drop: "export-local rejects"}]
```

The second defense is a **shared spine ASN** (RFC 7938 §5.2.1): assign every spine the same ASN (for example `65000`) while keeping every leaf ASN unique. Even if a leaf accidentally leaks `[65101, 65000, 65102]` to `spine2`, BGP's built-in `AS_PATH` loop check (RFC 4271 §9.1.2) sees `65000` in the path and silently drops the route on receipt—and because every spine advertises the same first ASN, ECMP works even without `allow-multiple-as`.

```show
title: The other defence, a shared spine ASN
text: Simulated, as if spine1 and spine2 were both AS 65000. This lab keeps 65001 and 65002.
simulate:
  - caption: leaf1, still exporting everything, leaks spine1's route up to spine2 with AS path 65101 65000 65102.
    send: [{from: leaf1, to: spine2, label: "65101 65000 65102", color: "#c92a2a", drop: "own AS 65000 in path"}]
  - caption: spine2 finds its own ASN in the path and drops the route on receipt. No export policy was needed for this one.
    ports: {spine2:e1-1: {text: loop check, tone: ok}}
  - caption: Both spines now hand leaf1 the path 65000 65102, identical ASN for ASN, so ECMP works without multipath relax.
    send:
      - {from: spine1, to: leaf1, label: "65000 65102", color: "#1c7ed6"}
      - {from: spine2, to: leaf1, label: "65000 65102", color: "#1c7ed6"}
```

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

| ASN design | Valley-route defense | Needs `allow-multiple-as`? | When operators pick it |
|---|---|---|---|
| **Unique ASN per spine** (this lab) | Must enforce leaf export policy (`export-local`) | Yes | Multi-pod fabrics or designs needing per-spine `AS_PATH` visibility |
| **Shared ASN across spines** (RFC 7938 §5.2.1) | Built into BGP `AS_PATH` loop detection | No (2-stage) | Most 2-stage Clos fabrics: simplest loop prevention |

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

Step through the leak and its withdrawal as `spine2` saw them.

```show
title: Eliminating the valley route with export-local
text: Step through the leaked 3-hop route through leaf1, then the BGP withdrawal once export-local is applied.
simulate:
  - caption: Before the fix. leaf2's subnet reaches spine1, spine1 passes it to leaf1, and leaf1's accept-all export sends it on up to spine2 with three ASNs in the AS path. spine2 keeps it as a backup to the direct path.
    send:
      - {path: [leaf2, spine1, leaf1, spine2], label: "Valley leak [65101 65001 65102]", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS_PATH: 65101 65001 65102, Next hop: 10.0.2.0}, tag: [NLRI, AS_PATH]}
  - caption: export-local replaces accept-all on leaf1. 192.168.2.0/24 is not in prefix-set local, so leaf1 withdraws it from spine2, along with every other route it learned from a spine.
    send:
      - {from: leaf1, to: spine2, label: "WITHDRAW 192.168.2.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Withdrawn: "192.168.2.0/24 + 2 more"}, tag: [Withdrawn]}
  - caption: spine2 is left with one path to 192.168.2.0/24, the direct one from leaf2. If leaf2 now fails, spine2 has nothing to hunt through and withdraws the route at once.
    send:
      - {from: leaf2, to: spine2, label: "Direct [65102] only", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS_PATH: "65102", Next hop: 10.0.4.0}, tag: [NLRI, AS_PATH]}
```

<details class="deeper"><summary>Going deeper: why delete comes before set on export-policy</summary>

In SR Linux, `export-policy` is a leaf-list evaluated in order. Running `set / … export-policy [ export-local ]` without `delete` appends `export-local` after `accept-all`, so `accept-all` would keep matching and leaking valley routes. Deleting the leaf-list first ensures only `export-local` runs.

</details>

```quiz
question: "Before the fix, spine2 holds `[65102]` via leaf2 and `[65101, 65001, 65102]` via leaf1. Which path does spine2 use while everything is up?"
choices:
  - text: "The direct path via leaf2, because its AS path is shorter"
    correct: true
    why: "One ASN beats three, so the valley path waits as a backup; the harm comes when the direct path fails."
  - text: "Both, as ECMP"
    why: "ECMP needs equal AS path length, and 1 and 3 are not equal."
  - text: "The path via leaf1, because it was learned first"
    why: "Arrival order isn't compared before AS path length; the shorter path wins."
```

```quiz
question: "After Task 1, how many prefixes does leaf1 send to each spine, and why?"
choices:
  - text: "Two: its loopback 10.255.0.11/32 and server subnet 192.168.1.0/24, the only matches in prefix-set local"
    correct: true
    why: "export-local accepts only prefix-set local and rejects everything else by default, including spine-learned routes."
  - text: "Four: its own two plus leaf2's two"
    why: "leaf2's prefixes were learned from a spine; re-advertising them is exactly the leak export-local stops."
  - text: "Zero, because export policies only affect imports"
    why: "An export policy controls what a router advertises; that's the one that stops the leak."
```

```quiz
question: "Spines share AS 65000 and leaf1 accidentally keeps `accept-all`. What does spine2 do with leaf1's leaked route?"
choices:
  - text: "Drops it, because 65000 is already in the AS path"
    correct: true
    why: "BGP's loop check rejects any route carrying the receiver's own ASN, so a shared spine ASN blocks valleys by itself."
  - text: "Keeps it as a backup, as with unique ASNs"
    why: "With unique ASNs spine2's number isn't in the path; with a shared one it is, so the route is rejected."
  - text: "Accepts it but marks it invalid for ECMP"
    why: "The loop check discards the route outright; it never reaches best-path selection."
```

<details class="deeper"><summary>Going deeper: defence in depth on the spines</summary>

Export policy on the leaves stops leaks at the source; a spine can also refuse them on arrival. Two common import checks on a spine:

- **AS_PATH length.** A route from a leaf in a two-tier fabric must have exactly one ASN in its path, the leaf's own. A regular expression such as `^65101$` per leaf, or "exactly one ASN" for the whole group, drops any longer path, so a leaf can't offer transit even if its export policy is wrong.
- **Prefix ownership.** The spine accepts from `leaf1` only `leaf1`'s loopback and its server range. That also stops a leaf announcing someone else's prefix, deliberately or by typo.

These checks cost one policy per leaf on every spine, which is why large operators generate them from the same source of truth that generates the leaf configs. Combined with a shared spine ASN, a valley needs three independent mistakes to form.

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
- Stop it: enforce strict `export-local` policies on leaves, filter by `AS_PATH` length (1 hop) on spines, or share one spine ASN (RFC 7938 §5.2.1) so BGP drops valley routes automatically.

## Further consideration

1. In a two-tier fabric, RFC 7938 §5.2.1 recommends one shared ASN for all spines and unique ASNs per leaf. Why does that break down if you later link two spines directly, and what changes in a five-stage Clos fabric with super-spines?
2. If you already enforce `export-local` on every leaf, why do many operators still add an inbound `AS_PATH` length filter on spines?

## Reference

- [RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938#section-5.1): why eBGP, and how an ASN scheme plus the loop check controls path hunting
- [RFC 7938 §5.2.1–§5.2.3](https://www.rfc-editor.org/rfc/rfc7938#section-5.2.1): the example ASN scheme (shared Tier 1 ASN) and prefix advertisement
- [RFC 4271 §9.1.2, §9.2.1.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2): AS_PATH loop detection; the Minimum Route Advertisement Interval
- [RFC 7938 §7.2](https://www.rfc-editor.org/rfc/rfc7938#section-7.2): event propagation timing during convergence
- [Nokia SR Linux 25.10 Routing Policy Guide](https://documentation.nokia.com/srlinux/): `prefix-set` and `export-policy` leaf-list behavior
- [RFC 7938 §7.5](https://www.rfc-editor.org/rfc/rfc7938#section-7.5): Use of BGP for Routing in Large-Scale Data Centers
- [RFC 4271 §10](https://www.rfc-editor.org/rfc/rfc4271#section-10): A Border Gateway Protocol 4 (BGP-4), BGP timers and suggested defaults
