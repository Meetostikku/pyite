# Valley routes and ASN design

## Introduction

**The underlay in brief.** In a Clos fabric every leaf connects to every spine, and External Border
Gateway Protocol (eBGP) runs on each of those links. `dc-leaf-spine-underlay-ebgp-underlay`, the
first lab of this series, tells where the design came from, and
`dc-leaf-spine-underlay-ecmp-multipath-relax` spreads traffic over both spines.

**The problem: a leaf in the middle.** Traffic between two racks should go up to a spine and
straight back down. A leaf that passes routes from one spine on to the other offers the spines a
path that dips down through that leaf and climbs back up: a **valley route**. A top-of-rack switch
was never sized to carry other racks' traffic, and when a rack fails, the spines can keep trying
such stale paths for a while. The Internet has the same problem between companies and calls it a
route leak ([Request for Comments (RFC) 7908 §3.1](https://www.rfc-editor.org/rfc/rfc7908.html#section-3.1)).

**Where the word came from.** In a 2001 paper, L. Gao assumed that every BGP path climbs from customers to their providers, crosses at most one link between equals, and from there only descends. Paths of that shape are called valley-free ([Dimitropoulos and others, §2.1](https://ar5iv.labs.arxiv.org/html/cs/0604017)).

**Where this lab fits.** This is the third of four labs in the leaf-spine underlay series of the
data center module. You find the valley routes that the first lab's accept-all export policy
created, and lock the leaves' export down. The last lab, `dc-leaf-spine-underlay-fast-failover`,
makes failures quick to notice.

## Before you start

- `dc-leaf-spine-underlay-ecmp-multipath-relax-frr`: active-active Equal-Cost Multi-Path (ECMP) across both spines.
- From the first lab of this series: the accept-all route-maps, and why a session without any policy exchanges no routes.
- The loop check: a router refuses a route whose list of crossed networks already contains its own.
- How to read which path in a routing protocol's table is the best one.

## Scenario

Both leaves now load-share across `spine1` and `spine2`. But the `accept-all` export route-map you added in lab 1 introduced a hidden hazard. Each leaf is re-advertising routes learned from one spine right back up to the other spine. In this lab you inspect those **valley routes** and lock down leaf export policy so leaves never act as transit switches.

| Node | Role | Autonomous System Number (ASN) | Local prefixes to advertise |
|------|------|-----|-----------------------------|
| `spine1`, `spine2` | Spines | `65001`, `65002` | — |
| `leaf1` | Leaf | `65101` | `10.255.0.11/32`, `192.168.1.0/24` |
| `leaf2` | Leaf | `65102` | `10.255.0.12/32`, `192.168.2.0/24` |

## Concepts for this lab

You already have active-active ECMP running across your External Border Gateway Protocol (eBGP) underlay. (`dc-reading-clos-underlay` covers the full underlay design.) This lab examines **valley routing**, **BGP path hunting**, and how **ASN design** pairs with **export policy** to prevent both.

### How a valley route forms and why it hurts

In a Clos fabric, spines are transit nodes and leaves are edge nodes. Traffic must never dip down from a spine into a leaf and climb back up to another spine. Yet look at what `accept-all` on the export side does. `leaf1` (AS `65101`) learns `192.168.2.0/24` from `spine1` (`AS_PATH 65001 65102`). It advertises it straight back up to `spine2` (AS `65002`) as `65101 65001 65102`. `65002` is not in that `AS_PATH`, so Border Gateway Protocol (BGP) loop detection does not reject it. `spine2` stores a 3-hop **valley route**.

The word comes from research on Internet routing, where a path without such a dip is called **valley-free**. Request for Comments (RFC) 7938 doesn't use the word; it speaks of "complex unwanted paths".

The Internet has the same problem between companies, where it is called a route leak. In the first type listed by RFC 7908, a network with two upstream providers learns a route from one and passes it to the other, often by accident. The path makes a "hairpin turn" through a network that may not be able to carry the traffic ([RFC 7908 §3.1](https://www.rfc-editor.org/rfc/rfc7908.html#section-3.1)). A leaf with two spines is in exactly that position.

Valley routes cause two operational failures:

- **Transit through a leaf.** If the `spine2`–`leaf2` link fails, `spine2` diverts inter-rack transit traffic down through `leaf1`. That can saturate a top-of-rack switch never sized for spine transit.
- **A stale backup.** When `leaf2` fails completely, `spine2` loses its direct 1-hop route (`65102`). It immediately promotes `leaf1`'s stale 3-hop valley route (`65101 65001 65102`) as its new best path, and advertises it onward until `leaf1`'s own withdrawal finally arrives.

In a fabric with dozens of leaves, a spine can hunt through many leaves' valley paths in turn. This is **BGP path hunting**. While it lasts, packets can loop briefly, and the fabric takes longer to agree that the prefix is gone. RFC 7938 §5.1 names a well-defined ASN scheme, together with BGP's standard loop detection, as the way to control it.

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
    links: {leaf2:eth1: down, leaf2:eth2: down}
    tables: {"spine2: paths to 192.168.2.0/24": {del: [leaf2 10.0.4.0]}}
  - caption: spine2 promotes leaf1's stale valley path to best, as if 192.168.2.0/24 were still reachable through leaf1 and spine1, and advertises the change.
    tables: {"spine2: paths to 192.168.2.0/24": {set: [[leaf1 10.0.2.0, "65101 65001 65102", "best (stale)"]]}}
    send: [{from: spine2, to: leaf1, label: "UPDATE · via valley", color: "#c92a2a", drop: "own AS 65101 in path"}]
  - caption: Meanwhile spine1 has withdrawn the prefix from leaf1, so leaf1 withdraws its leaked copy from spine2. Only now is the prefix truly gone. With dozens of leaves, this could repeat once per leaked copy.
    send:
      - {from: spine1, to: leaf1, label: WITHDRAW, color: "#c92a2a"}
      - {from: leaf1, to: spine2, label: WITHDRAW, color: "#c92a2a", at: 0.7}
    tables: {"spine2: paths to 192.168.2.0/24": {del: [leaf1 10.0.2.0]}}
```

**Didn't default deny protect you?** The traditional defaults of FRRouting (FRR), used here, exchange no routes on an external session until a filter is attached in each direction ([FRR BGP documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html)). That is the RFC 8212 rule, written because permissive defaults can cause route leaks. But an explicit accept-all satisfies the rule and undoes its purpose. The RFC says so itself: there is "no protection against a malicious or incorrect explicit configuration" ([RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212.html#section-4)). The default catches a forgotten route-map, not a careless one.

**What should happen instead?** Without valleys, a spine that loses its link to leaf2 has no other way there, and it says so by withdrawing the route. The other leaves then send everything through the remaining spine. The repair happens at the leaves, where a second path really exists, and no rack switch carries other racks' traffic.

<details class="deeper"><summary>Going deeper: why each round of path hunting costs time</summary>

The Internet met this problem first. A two-year study of what happens after a route fails found that routers could take "several minutes" to agree again. It traced the delay to each router running BGP's path selection on its own ([Labovitz and others, 2000](https://conferences2.sigcomm.org/sigcomm/2000/conf/abstract/5-2.htm)).

Path hunting is what any path-vector protocol does when a prefix disappears and stale alternatives remain. Each router that still holds a backup promotes it and tells its neighbors. They may promote *their* backups in turn, until the last withdrawal arrives and everyone agrees the prefix is gone. By this lesson's own reasoning (no source gives a figure), with *n* leaves all leaking, a spine could try up to *n − 1* alternatives in turn.

Two things set the price of each round. Processing and sending a BGP UPDATE message takes time that depends on the router's processor, the table size and the implementation. On top of that, BGP may wait the **Minimum Route Advertisement Interval (MRAI)** between two UPDATEs for the same prefix to the same neighbor. RFC 4271 §9.2.1.1 defines it and §10 suggests 30 seconds on eBGP.

Waiting limits how often a router repeats itself about a prefix that keeps changing, and the cost is slower convergence. FRR's default is 0 for every peer (FRR BGP documentation, `advertisement-interval`).

In this lab, `show bgp neighbors 10.0.2.0` on `spine2` says `Minimum time between advertisement runs is 0 seconds`. Other implementations differ, but the principle stands. Announcements of new paths can be rate-limited, while the first withdrawals after an event are commonly sent without waiting (RFC 7938 §7.2; RFC 4271 itself allows MRAI on withdrawals too). By this lesson's own reasoning, a fabric with no valley paths only sends withdrawals when a leaf dies, so it should converge in one round.

While the hunt runs, packets follow the stale path. `spine2` sends them to `leaf1`. By now `leaf1` may have no route, or a route back via a spine, so it drops or bounces them. A packet that bounces is in a short-lived micro-loop. RFC 7938 §7.5 describes a related one, between an upstream switch and one that has lost the prefix and falls back to its default route.

**Slow convergence on the Internet.** Craig Labovitz and three co-authors presented their study of failed routes at a research conference in 2000 ([Labovitz and others, 2000](https://conferences2.sigcomm.org/sigcomm/2000/conf/abstract/5-2.htm)).

</details>

### Two complementary defenses

Operators prevent valley routes with two mechanisms that work best together. The first is a **scoped leaf export policy** (RFC 7938 §5.2.3 covers which prefixes each tier advertises). On FRR that is two pieces:

- An **Internet Protocol (IP) prefix-list** names prefixes. `ip prefix-list local seq 10 permit 10.255.0.11/32` matches exactly `10.255.0.11/32`. Without `ge` or `le` keywords, a prefix-list entry matches only that prefix length, so a `/31` transit link or another rack's `/24` never matches. A prefix-list ends with an implicit deny.

  The length keywords are where prefix-lists bite. `permit 192.168.1.0/24` matches that one route. `permit 192.168.1.0/24 le 32` matches the `/24` and every longer prefix inside it, `/25` down to `/32`. `permit 10.255.0.0/16 ge 32` matches only `/32` host routes inside `10.255.0.0/16`, a common way to say "any loopback". Entries are checked in `seq` order and the first match decides.
- A **route-map** applies it: `route-map export-local permit 10` with `match ip address prefix-list local` permits a route only if the prefix-list matches. A route-map also ends with an implicit deny, so every other route is dropped.

Attached with `neighbor spines route-map export-local out`, it replaces `accept-all` on the export side. FRR allows one route-map per neighbor and direction, so the new line takes the place of the old one. The import side keeps `accept-all`. Because no spine-learned prefix matches the prefix-list, a leaf can never re-advertise another rack's subnet back up to a spine.

The strength of this policy is that it states what a leaf *is*: the owner of these prefixes and nothing else. New routes in the fabric can't leak by surprise, because anything not on the list stays home. The cost is upkeep. When you add a server subnet to a rack, nobody else can reach it until it is on that leaf's list, and the symptom is a subnet that works inside the rack and nowhere else.

This fabric doesn't advertise its point-to-point links either, and that has a cost as well. A traceroute then shows addresses that nothing in the fabric can reach, which RFC 7938 lists as a possible complication for operations ([RFC 7938 §5.2.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.3)). Its reason for leaving them out is that they add routes and BGP work "for little benefit".

```show
title: export-local lets out only leaf1's own prefixes
text: Simulated. leaf1's export policy checks each route against prefix-list local before advertising it.
start:
  ports: {leaf1:eth2: {text: export-local, tone: ok}}
simulate:
  - caption: leaf1's own loopback 10.255.0.11/32 matches prefix-list local exactly, so it goes out to spine2.
    send: [{from: leaf1, to: spine2, label: "UPDATE 10.255.0.11/32", color: "#2b8a3e"}]
  - caption: Its server subnet 192.168.1.0/24 matches too and is advertised.
    send: [{from: leaf1, to: spine2, label: "UPDATE 192.168.1.0/24", color: "#2b8a3e"}]
  - caption: 192.168.2.0/24 was learned from spine1. It isn't in the prefix-list, so the route-map's implicit deny drops it and it never leaves leaf1.
    send: [{from: leaf1, to: spine2, label: "192.168.2.0/24", color: "#c92a2a", drop: "export-local rejects"}]
```

The second defense is a **shared spine ASN** (RFC 7938 §5.2.1). You assign every spine the same ASN (for example `65000`) while keeping every leaf ASN unique. Suppose a leaf accidentally leaks `65101 65000 65102` to `spine2`. BGP's built-in `AS_PATH` loop check (RFC 4271 §9.1.2) sees `65000` in the path and silently drops the route on receipt. And because every spine advertises the same first ASN, ECMP works even without multipath relax. The Ethernet Virtual Private Network (EVPN) series that follows uses exactly that design.

The two defenses fail differently, which is why they work well together. The export route-map acts at the sender and needs every leaf to be right. The loop check acts at the receiver, costs no policy at all, and still works when a leaf is wrong. RFC 7938 relies on it as a backstop: even where the check is relaxed on other switches, Tier 1 "will not accept routes with a path including its own ASN" ([RFC 7938 §5.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.2)).

What you give up is detail. With one number for all spines, the AS path no longer tells you which spine a route came through. A spine also can't learn another spine's loopback through a leaf, because the loop check removes that route too.

```show
title: The other defense, a shared spine ASN
text: Simulated, as if spine1 and spine2 were both AS 65000. This lab keeps 65001 and 65002.
simulate:
  - caption: leaf1, still exporting everything, leaks spine1's route up to spine2 with AS path 65101 65000 65102.
    send: [{from: leaf1, to: spine2, label: "65101 65000 65102", color: "#c92a2a", drop: "own AS 65000 in path"}]
  - caption: spine2 finds its own ASN in the path and drops the route on receipt. No export policy was needed for this one.
    ports: {spine2:eth1: {text: loop check, tone: ok}}
  - caption: Both spines now hand leaf1 the path 65000 65102, identical ASN for ASN, so ECMP works without multipath relax.
    send:
      - {from: spine1, to: leaf1, label: "65000 65102", color: "#1c7ed6"}
      - {from: spine2, to: leaf1, label: "65000 65102", color: "#1c7ed6"}
```

### Reading the `show` output in this lab

In `show bgp ipv4 unicast 192.168.2.0/24` on `spine2`:

| Field | Meaning |
|---|---|
| `Paths: (2 available, best #1, ...)` | `spine2` holds two routes for `192.168.2.0/24`—the direct 1-hop path and the leaked 3-hop valley path |
| `65102` / `10.0.4.0 from 10.0.4.0` | Received directly from `leaf2` (`10.0.4.0` on `spine2 eth2`); `best (AS Path)` because it is the shorter `AS_PATH` |
| `65101 65001 65102` / `10.0.2.0 from 10.0.2.0` | Received from `leaf1` (`10.0.2.0` on `spine2 eth1`): the valley path |

`show bgp ipv4 unicast neighbors 10.0.1.1 advertised-routes` on `leaf1` lists every prefix `leaf1` sends to `spine1`. `show bgp summary` gives the count in the `PfxSnt` column.

## Part 1 — Why unrestricted leaf export creates valley routes

Inspect `spine2`'s BGP table right now to see the leaked valley route before fixing it. Then look at what `leaf1` is sending up to `spine1`:

```on:spine2
show bgp ipv4 unicast 192.168.2.0/24
```

```vendors
eos:
  cmd: show ip bgp 192.168.2.0/24
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
junos:
  cmd: show route protocol bgp 192.168.2.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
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

Two of the six even go back to the spine they came from. `10.255.0.1/32` is `spine1`'s own loopback, with `spine1`'s ASN `65001` in the path. `spine1` throws it away on receipt (its own ASN is in the path), but `leaf1` still sends it. FRR checks for AS path loops only on the receiving side, unless you configure `neighbor <peer> sender-as-path-loop-detection`. The FRR documentation says that option "is disabled by default".

#### Measured: what the valley path does when a link fails

We tried both failure orders in this lab before the fix, with a capture of BGP on `spine2:eth1` (the `spine2`–`leaf1` link). Keep this card active and do the same. Take a link down with the **link** control on the topology, or `labctl link dc-leaf-spine-underlay-valley-routes-frr leaf2:eth2 down` from a terminal, and `up` afterwards.

```show
title: BGP on the spine2–leaf1 link
text: Live. Keep this card active, then take leaf2:eth2 down (the leaf2–spine2 link). Expect spine2 to send leaf1 an UPDATE for 192.168.2.0/24 with four ASNs in the AS path.
live: {link: "spine2:eth1", filter: "tcp port 179", label: "spine2–leaf1", color: "#c92a2a"}
```

**Only the `leaf2`–`spine2` link fails.** Within a second `spine2`'s table held one path, the valley path, now best:

```text
Paths: (1 available, best #1, table default)
  65101 65001 65102
    10.0.2.0 from 10.0.2.0 (10.255.0.11)
      Origin IGP, valid, external, best (First path received)
```

`spine2` then told `leaf1` about its new best path: an `UPDATE` with `AS Path 65002 65101 65001 65102`, next hop `10.0.2.1`. `leaf1` found its own `65101` in it and dropped it, as the first simulation in Concepts shows. The path was not stale this time: `leaf2` was still up behind `spine1`, so the valley really worked. A traceroute from `spine2`'s loopback shows rack transit through `leaf1`:

```text
traceroute to 192.168.2.10 (192.168.2.10) from 10.255.0.2, 30 hops max, 46 byte packets
 1  10.0.2.0  0.005 ms
 2  10.0.1.1  0.002 ms
 3  10.0.3.0  0.002 ms
 4  192.168.2.10  0.003 ms
```

Hop 1 is `leaf1`, hop 2 `spine1`, hop 3 `leaf2`. With both links up, the same traceroute has two hops, `10.0.4.0` (`leaf2`) and `192.168.2.10`. Every packet `spine2` has for `leaf2`'s rack now crosses `leaf1`'s two uplinks: the first failure in the Concepts.

**Then `leaf2`'s other link fails too.** About 0.2 s after `labctl link` returned, `leaf1` withdrew `10.255.0.12/32` and `192.168.2.0/24` from `spine2`, and 60 ms later `spine2` withdrew them from `leaf1`. `spine2` had nothing left: `% Network not in table`.

**Both at once, `leaf2:eth1` first.** In our first try `spine1` lost `leaf2` first. `leaf1` switched to `spine2`'s path and sent it straight back up, `AS Path 65101 65002 65102`, which `spine2` dropped (its own ASN). A moment later `spine2` lost its direct path too and withdrew. No stale path was ever best.

So what the valley path costs depends on which session drops first and how fast each router reacts. In a two-leaf fabric it is one extra round. With more leaves leaking, there are more stale copies to work through. Timings here are from one run on this lab's virtual machine and change from run to run.

```mermaid
flowchart LR
  S2["spine2 (65002)"] -.->|"valley 65101 65001 65102"| L1["leaf1 (65101)"]
  L1 -.-> S1["spine1 (65001)"]
  S1 -.-> L2["leaf2 (65102)"]
  S2 -->|"direct 65102"| L2
```

| ASN design | Valley-route defense | Needs multipath relax? | When operators pick it |
|---|---|---|---|
| **Unique ASN per spine** (this lab) | Must enforce leaf export policy (`export-local`) | Yes | Designs needing per-spine `AS_PATH` visibility |
| **Shared ASN across spines** (RFC 7938 §5.2.1) | Built into BGP `AS_PATH` loop detection | No (two tiers) | The example scheme in RFC 7938: simplest loop prevention |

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

## Part 2 — Lock down leaf export

**Predict.** Next you switch `leaf1` and `leaf2` from `accept-all` to `export-local` on the export side. It advertises only each leaf's loopback and `/24` server subnet. Look back at the six prefixes `leaf1` advertised to `spine1`. Which ones will `leaf1` withdraw from each spine, and will it need one UPDATE or several?

**Task 1.** On `leaf1` and `leaf2`, create a prefix-list `local` matching only the node's own loopback and server `/24`. Build an `export-local` route-map permitting only `local`, and make it the `spines` export route-map in place of `accept-all`.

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

The moment `export-local` replaced `accept-all`, FRR re-ran the outbound policy for every route. It sent `spine2` one BGP `UPDATE` withdrawing four routes: `10.255.0.1/32`, `10.255.0.2/32` (`spine2`'s own loopback, which `spine2` had already dropped on receipt), `10.255.0.12/32` and `192.168.2.0/24`. It did the same towards `spine1`. `spine2` now holds only the direct 1-hop route to `192.168.2.0/24` from `leaf2`. It shows `best (First path received)`: with one path left there's nothing to compare. Each leaf advertises exactly `2` prefixes per spine.

Step through the leak and its withdrawal as `spine2` saw them.

```show
title: Eliminating the valley route with export-local
text: Step through the leaked 3-hop route through leaf1, then the BGP withdrawal once export-local is applied.
simulate:
  - caption: Before the fix. leaf2's subnet reaches spine1, spine1 passes it to leaf1, and leaf1's accept-all route-map sends it on up to spine2 with three ASNs in the AS path. spine2 keeps it as a backup to the direct path.
    send:
      - {path: [leaf2, spine1, leaf1, spine2], label: "Valley leak 65101 65001 65102", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS_PATH: 65101 65001 65102, Next hop: 10.0.2.0}, tag: [NLRI, AS_PATH]}
  - caption: export-local replaces accept-all on the way out. 192.168.2.0/24 is not in prefix-list local, so leaf1 withdraws it from spine2, along with every other route it learned from a spine.
    send:
      - {from: leaf1, to: spine2, label: "WITHDRAW 192.168.2.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Withdrawn: "192.168.2.0/24 + 3 more"}, tag: [Withdrawn]}
  - caption: spine2 is left with one path to 192.168.2.0/24, the direct one from leaf2. If leaf2 now fails, spine2 has nothing to hunt through and withdraws the route at once.
    send:
      - {from: leaf2, to: spine2, label: "Direct 65102 only", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS_PATH: "65102", Next hop: 10.0.4.0}, tag: [NLRI, AS_PATH]}
```

#### On the wire: one UPDATE, four withdrawals

We captured the fix on `spine2:eth1` (the live card above shows it if you keep it active while you apply Task 1). `leaf1` sent this 42-byte `UPDATE`:

```text
Update Message (2), length: 42
  Withdrawn routes:
    10.255.0.1/32
    10.255.0.2/32
    10.255.0.12/32
    192.168.2.0/24
0x0030:  .... .... ffff ffff ffff ffff ffff ffff
0x0040:  ffff ffff 002a 0200 1320 0aff 0001 200a
0x0050:  ff00 0220 0aff 000c 18c0 a802 0000
```

`tcpdump` also prints `End-of-Rib Marker (empty NLRI)` under it. Ignore that: the message carries withdrawals. For IPv4 unicast an End-of-RIB marker is an `UPDATE` of the minimum length (RFC 4724 §2), 23 bytes with nothing after the two zero length fields. Read the bytes after the 16 `ff` marker bytes (RFC 4271 §4.3):

```figure
type: header
title: leaf1's withdrawal UPDATE to spine2 (42 bytes)
fields:
  - {name: Marker, bits: 128, value: "all ff", about: "Always all ones"}
  - {name: Length, bits: 16, value: 42, about: "0x002a: the whole message"}
  - {name: Type, bits: 8, value: 2, about: "UPDATE"}
  - {name: Withdrawn Routes Length, bits: 16, value: 19, highlight: true, about: "0x0013: four prefixes in 5+5+5+4 bytes"}
  - {name: Withdrawn Routes, bits: 152, value: "20 0aff0001 · 20 0aff0002 · 20 0aff000c · 18 c0a802", highlight: true, about: "Each prefix is a length byte (0x20 = /32, 0x18 = /24) and only the bytes that length needs"}
  - {name: Total Path Attribute Length, bits: 16, value: 0, about: "Nothing announced, so no attributes and no NLRI"}
```

16 + 2 + 1 + 2 + 19 + 2 = 42 bytes. A /24 costs 4 bytes in the list and a /32 costs 5, because BGP sends only as many address bytes as the prefix length needs.

What `spine2` sends back depends on whether `leaf2` still leaks. In one run we configured both leaves together. 50 ms later `spine2` sent `leaf1` a 28-byte `UPDATE` withdrawing `10.255.0.1/32`. `spine2` had learned `spine1`'s loopback only through the leaves, so with the leaks gone it has no route to it. In a later run we configured `leaf2` about 20 s after `leaf1`. 50 ms after the 42-byte withdrawal, `spine2` instead sent `leaf1` a 57-byte `UPDATE`. It advertised `10.255.0.1/32` with `AS Path 65002 65102 65001`: the copy still leaking from `leaf2`. The 28-byte withdrawal came only once `leaf2`'s `export-local` was in place. Nothing in this lab needs spine-to-spine reachability, and `show bgp summary` on `spine2` now shows `2` received from each leaf.

<details class="deeper"><summary>Going deeper: one route-map per direction, and why the withdrawals came at once</summary>

On FRR a neighbor (or peer group) has at most one route-map per direction. So `neighbor spines route-map export-local out` replaces `accept-all out`, and you don't need a `no` line first. Other platforms differ. SR Linux holds a list of export policies evaluated in order, so adding `export-local` behind `accept-all` would change nothing until `accept-all` is removed. If you need several policy pieces on FRR, chain them inside one route-map with `call` or `continue`.

Changing an outbound route-map needs no manual reset. FRR re-evaluates every route against the new map and sends only the difference (withdrawals here). Changing an **inbound** route-map takes one more step, because FRR normally keeps no copy of the routes it filtered out. It needs the peer to send them again, and BGP's Route Refresh capability exists for that (RFC 2918). In the FRR 10.4 source, attaching a different inbound route-map sends the refresh request by itself ([bgpd.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.c)). Editing the contents of an attached one does the same after a short delay, 5 seconds by default ([bgp_routemap.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_routemap.c)). You can ask by hand with `clear bgp <peer> soft in`, and you need to on platforms that don't do it for you.

</details>

```quiz
question: "After Task 1, how many prefixes does leaf1 send to each spine, and why?"
choices:
  - text: "Two: its loopback 10.255.0.11/32 and server subnet 192.168.1.0/24, the only matches in prefix-list local"
    correct: true
    why: "export-local permits only prefix-list local, and the implicit deny drops everything else, including spine-learned routes."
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

<details class="deeper"><summary>Going deeper: defense in depth on the spines</summary>

Export policy on the leaves stops leaks at the source. A spine can also refuse them on arrival. Two import checks do that:

- **AS_PATH length.** A route from a leaf in a two-tier fabric must have exactly one ASN in its path, the leaf's own. A regular expression such as `^65101$` per leaf, or "exactly one ASN" for the whole group, drops any longer path. A leaf then can't offer transit even if its export policy is wrong.
- **Prefix ownership.** The spine accepts from `leaf1` only `leaf1`'s loopback and its server range. That also stops a leaf announcing someone else's prefix, deliberately or by typo.

These checks cost one policy per leaf on every spine, so it makes sense to generate them from the same source of truth that generates the leaf configs. Combined with a shared spine ASN, a valley needs three independent mistakes to form.

</details>

## Summary

- A valley route comes up from one spine into a leaf and goes back up to another spine. It appears when a leaf re-advertises what it learned from a spine.
- With unique spine ASNs, BGP's loop check doesn't stop it, because the receiving spine's own number isn't in the path.
- A valley route waits as a backup, since its AS path is longer. The harm comes on a failure: a rack switch then carries traffic between racks, or a spine keeps a route that is already dead.
- Path hunting is the trying of one stale path after another. The more leaves leak, the more copies there can be to work through.
- A scoped export policy is the first defense. On FRR a prefix-list names the leaf's own loopback and server subnet, and a route-map permits only those.
- A shared spine ASN is the second defense. The loop check then drops a leaked route on arrival, but the AS path no longer shows which spine a route came through.
- What the valley costs depends on the failure. When only the link from leaf2 to spine2 failed in our run, leaf1 really carried spine2's traffic for the rack, as the traceroute showed.
- You replaced accept-all on both leaves. FRR sent the withdrawals at once, each leaf now sends two prefixes per spine, and spine2 holds only the direct route to the other rack.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Valley route | A route that a leaf learned from one spine and passed up to another | How a valley route forms and why it hurts |
| Route leak | The same problem between companies on the Internet | How a valley route forms and why it hurts |
| Path hunting | Trying one stale alternative after another before a prefix is given up | How a valley route forms and why it hurts |
| Minimum Route Advertisement Interval (MRAI) | The time BGP may wait between two UPDATEs for the same prefix to the same neighbor | How a valley route forms and why it hurts |
| Scoped export policy | A policy that advertises only the leaf's own loopback and server subnet | Two complementary defenses |
| Prefix-list | A list of prefixes checked in order, first match wins, ending in an implicit deny | Two complementary defenses |
| Route-map | The FRR policy that applies the prefix-list to a neighbor, also ending in an implicit deny | Two complementary defenses |
| Shared spine ASN | One AS number for every spine, so the loop check removes leaked routes | Two complementary defenses |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-valley-routes-frr
```

## Security lens

- A misconfigured or compromised leaf acting as transit can draw inter-rack traffic through a single rack switch. That enables passive traffic inspection, or an easy link-saturation outage.
- Route leaks between spines also amplify control-plane churn during link flaps (path hunting). By this lesson's own reasoning, an attacker who could repeatedly flap a single link might use that to raise spine processor load.
- Notice it: `show bgp summary` on a spine shows `State/PfxRcd` from a leaf exceeding its local prefix count, or `show bgp ipv4 unicast` shows an `AS_PATH` longer than 1 hop from a leaf.
- Stop it: enforce strict `export-local` route-maps on leaves. Filter by `AS_PATH` length on spines (`bgp as-path access-list leaf-only permit ^[0-9]+$` matched in the import route-map). Or share one spine ASN (RFC 7938 §5.2.1) so BGP drops valley routes automatically.

## Further consideration

1. In a two-tier fabric, RFC 7938 §5.2.1 recommends one shared ASN for all spines and unique ASNs per leaf. Why does that break down if you later link two spines directly, and what changes in a five-stage Clos fabric with super-spines?
2. If you already enforce `export-local` on every leaf, why do many operators still add an inbound `AS_PATH` length filter on spines?
3. The prefix-list matches exact prefixes. What would `ip prefix-list local seq 20 permit 192.168.1.0/24 le 32` let `leaf1` advertise, and why is that a risk?

## Reference

- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938.html), Use of BGP for Routing in Large-Scale Data Centers: [§5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1) why eBGP, and how an ASN scheme plus the loop check controls path hunting; [§5.2.1–§5.2.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1) the example ASN scheme (shared Tier 1 ASN) and prefix advertisement; [§7.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.2) event propagation timing during convergence; [§7.5](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.5) transient micro-loops
- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html), A Border Gateway Protocol 4 (BGP-4): [§4.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3) UPDATE message format, Withdrawn Routes encoding; [§9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2) AS_PATH loop detection; [§9.2.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2.1.1) the Minimum Route Advertisement Interval; [§10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10) BGP timers and suggested defaults
- [RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724.html#section-2): End-of-RIB marker
- [RFC 2918](https://www.rfc-editor.org/rfc/rfc2918.html): Route Refresh Capability for BGP-4
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): neighbor route-maps and advertised-routes; Peer Filtering and Configuring Peers, `sender-as-path-loop-detection` ("disabled by default") and `advertisement-interval` (default 0)
- [FRR route-map documentation](https://docs.frrouting.org/en/latest/routemap.html): route-maps and prefix-lists
- Live output from this lab (Dec 2026): `spine2` paths and traceroute with `leaf2:eth2` down, BGP UPDATEs captured on `spine2:eth1` during both failure orders and during Task 1
- [RFC 7938 §5.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.2): Tier 1 rejects paths with its own ASN; [§5.2.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.3): what leaving out link addresses costs
- [RFC 7908 §3.1](https://www.rfc-editor.org/rfc/rfc7908.html#section-3.1), Problem Definition and Classification of BGP Route Leaks: the hairpin turn
- [RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212.html#section-4), Default External BGP (EBGP) Route Propagation Behavior without Policies: what default deny can't protect against
- [X. Dimitropoulos and others, AS Relationships: Inference and Validation, §2.1](https://ar5iv.labs.arxiv.org/html/cs/0604017), arXiv cs/0604017: the valley-free path pattern, credited to L. Gao, On inferring Autonomous System relationships in the Internet, 2001
- [C. Labovitz, A. Ahuja and others, An Experimental Study of Delayed Internet Routing Convergence](https://conferences2.sigcomm.org/sigcomm/2000/conf/abstract/5-2.htm), conference paper, 2000 (abstract): delayed convergence after a route fails
- [FRR 10.4 BGP documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html): filters required on external sessions in the traditional profile
- FRR 10.4.1 source, read and not run: [bgpd.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgpd.c) and [bgp_routemap.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_routemap.c), what happens when an inbound route-map changes
