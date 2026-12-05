# The decision process, Weight vs LOCAL_PREF, and eBGP over iBGP

## Scenario

Your dual-homed network **Autonomous System (AS) 65001** has two border routers, both running Free Range Routing (FRR): `edge1` connects to both upstream Internet Service Providers (ISPs) — `isp1` (AS 65100) and `isp2` (AS 65200) — plus host `h1`, while `edge2` connects to `isp2` and runs Intermediate System to Intermediate System (IS-IS) Level 2 plus loopback Internal Border Gateway Protocol (iBGP) with `edge1`. Both ISPs reach `dst` (AS 65300), which originates `192.168.2.0/24` (`h2`) and four test prefixes (`198.51.100.0/24`–`198.51.103.0/24`). In this lab you trace the Border Gateway Protocol (BGP) decision waterfall and use `LOCAL_PREF` to steer AS-wide outbound traffic.

| Node | Platform | Role / AS | Loopback | Interfaces |
|---|---|---|---|---|
| `edge1` | FRR | Primary border, AS 65001 | `10.255.0.1/32` | `eth1` → `isp1`, `eth2` → `isp2`, `eth3` → `edge2`, `eth4` `192.168.1.1/24` → `h1` |
| `edge2` | FRR | Secondary border, AS 65001 | `10.255.0.2/32` | `eth1` → `edge1`, `eth2` `10.0.4.0/31` → `isp2` |
| `isp1`, `isp2` | FRR | Transit A / B, AS 65100 / 65200 | `10.255.0.3/32`, `.4/32` | `isp1` → `edge1`, `dst`; `isp2` → `edge1`, `edge2`, `dst` |
| `dst` | FRR | Destination, AS 65300 | `10.255.0.5/32` | `eth1` → `isp1`, `eth2` → `isp2`, `eth3` `192.168.2.1/24` → `h2` |

## Concepts for this lab

Interior Gateway Protocols (IGPs) such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS) select paths by summing link costs inside a single organization. Between separate Autonomous Systems (ASes), commercial policy (preferring a customer link over a free peer over paid transit) matters far more than hop count. Border Gateway Protocol (BGP) therefore replaces single-metric shortest-path math with a strict, deterministic **decision waterfall** (Request for Comments (RFC) 4271 §9.1).

RFC 4271 §9.1 divides route selection into three phases: **Phase 1** computes each route's degree of preference (driven by `LOCAL_PREF`); **Phase 2** checks that `NEXT_HOP` is reachable, discards looped `AS_PATH`s, and walks down the tie-breaking waterfall to pick one best path for `Loc-RIB`; and **Phase 3** advertises only that winning path into `Adj-RIB-Out`. Every candidate stops at the **first** step where one path beats the others:

1. **Weight (highest, FRR/Cisco only):** A proprietary integer local to one router and never put on the wire (default `0` for received routes, `32768` for locally originated routes). It isn't in the RFC, and some vendors (Nokia SR Linux, for one) don't implement it at all.
2. **`LOCAL_PREF` (highest, default `100`, Attribute Type `5`, RFC 4271 §5.1.5):** A well-known discretionary 32-bit unsigned integer carried across **iBGP** to every router in your AS and stripped at **eBGP** borders. Because it sits at the top of the RFC waterfall, `LOCAL_PREF` is the primary tool for steering **AS-wide outbound traffic**.
3. **Locally originated**, then **shortest `AS_PATH`** (fewest AS hops), then **lowest BGP ORIGIN Path Attribute (`ORIGIN`)** (`i` = IGP < `e` = legacy Exterior Gateway Protocol (EGP) < `?` = Incomplete), then **lowest Multi-Exit Discriminator (MED)** (compared only between paths from the same neighbor AS by default).
4. **eBGP over iBGP** (prefer a direct external exit over traversing your own backbone), then **lowest IGP cost to `NEXT_HOP`**. That IGP-cost step implements **hot-potato routing**: hand outbound packets to the neighboring AS at your nearest exit so the neighbor carries them the rest of the way.
5. **Multipath** (if tied through IGP cost and configured), then **oldest eBGP path** (RFC 5004 — FRR's default to avoid churn unless `bgp bestpath compare-routerid` is set, as it is on both `edge1` and `edge2` here), **lowest Router ID** (or `ORIGINATOR_ID` for reflected routes), **shortest `CLUSTER_LIST`**, and **lowest peer Internet Protocol (IP) address**.

```mermaid
flowchart TD
  W["Highest Weight"] --> L["Highest LOCAL_PREF"]
  L --> O["Locally originated"]
  O --> P["Shortest AS_PATH"]
  P --> G["Lowest ORIGIN"]
  G --> M["Lowest MED"]
  M --> E["eBGP over iBGP"]
  E --> I["Lowest IGP cost"]
  I --> X["Multipath if tied"]
  X --> R["Lowest Router ID"]
```

Walk through a concrete example on AS `65001`: before you change anything, `edge2` learns `198.51.100.0/24` directly from `isp2` over eBGP (implicit `LOCAL_PREF = 100`) and from `edge1` over iBGP (`LOCAL_PREF = 100`). Because `LOCAL_PREF`, `AS_PATH` length (`2`), and `ORIGIN` (`i`) all tie, `edge2` picks `isp2` at Step 6 (`eBGP > iBGP`). Once `edge1` stamps `LOCAL_PREF = 200` on `isp1`'s route and advertises it to `edge2`, `edge2` compares `200 > 100` at Step 1 — **before** Step 6 is ever reached — and flips its best path to `edge1`.

Why is `LOCAL_PREF` stripped before sending any eBGP `UPDATE`? Because `LOCAL_PREF` expresses your internal policy (for example, preferring a cheaper upstream or a local peering link). If an external neighbor could inject `LOCAL_PREF 999999` into your AS, it could hijack every outbound route away from your preferred exits. Inside your AS, however, every router **must** see the same `LOCAL_PREF` so `edge1` and `edge2` agree on the exit and never bounce packets back and forth in a forwarding loop.

In `show bgp ipv4 unicast` (the table), look for `*>i` (valid, best, learned via iBGP) and `LocPrf 200`. Notice how FRR leaves the `LocPrf` column blank on eBGP routes (the implicit default `100`) and prints `200` once the iBGP update arrives. In the per-prefix view, `show bgp ipv4 unicast 198.51.100.0/24`, the winner carries `best (<reason>)`.

Read that reason with care. FRR doesn't sort all the paths at once: it walks the list and compares the best-so-far with the next path, one pair at a time. The reason it prints is the step that decided the **last** comparison the winner took part in, not the step where every loser fell out. With three paths, one may have lost on `ORIGIN` while the label says `Peer Type`, because the winner's last duel was against an iBGP path. When the reason surprises you, compare the paths' attributes yourself, top of the waterfall down. For a worked tie-break walkthrough and the full iBGP model, see `bgp-reading-ibgp-and-best-path`.

## Before you start

- `bgp-ibgp-route-reflection-route-reflection`: iBGP, `next-hop-self`, and route reflection.

## The BGP decision waterfall and `LOCAL_PREF`

Interior Gateway Protocols (IGPs) like Open Shortest Path First (OSPF) and IS-IS pick routes by summing link costs. BGP cannot do that because separate organizations never share internal link speeds. Instead, Request for Comments (RFC) 4271 §9.1 defines a strict **tie-breaking waterfall** for every route with a reachable `NEXT_HOP` and loop-free `AS_PATH`:

```mermaid
flowchart TD
  S1["1. Highest LOCAL_PREF"] -->|tie| S3["3. Shortest AS_PATH"]
  S3 -->|tie| S4["4. Lowest ORIGIN (i < e < ?)"]
  S4 -->|tie| S5["5. Lowest MED (same neighbor AS)"]
  S5 -->|tie| S6["6. eBGP over iBGP"]
  S6 -->|tie| S7["7. Lowest IGP cost to NEXT_HOP"]
  S7 -->|tie| S8["8–9. Multipath / Router ID / Peer IP"]
```

It works like booking a flight with strict rules: first choose your preferred airline (`LOCAL_PREF`), if tied choose fewest stops (`AS_PATH`), if tied choose a direct exit over a transfer (`eBGP > iBGP`), and so on.

Inspect the starting BGP tables on `edge1` and `edge2`:

```on:edge1
show bgp summary
show bgp ipv4 unicast
```

```on:edge2
show bgp ipv4 unicast
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

`edge1` has three sessions up (`isp1`, `isp2`, and `edge2` over iBGP) and three paths for each remote prefix:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65100        18         9        6    0    0 00:00:44            5        1 isp1
10.0.2.1        4      65200        16         9        6    0    0 00:00:44            5        1 isp2
10.255.0.2      4      65001         5         7        6    0    0 00:00:17            5        6 edge2

     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   0.0.0.0                  0         32768 i
 *>  192.168.2.0/24   10.0.1.1                               0 65100 65300 i
 *                    10.0.2.1                               0 65200 65300 i
 * i                  10.255.0.2                    100      0 65200 65300 i
 *>  198.51.100.0/24  10.0.1.1                               0 65100 65300 i
 *                    10.0.2.1                               0 65200 65300 i
 * i                  10.255.0.2                    100      0 65200 65300 i
 ...
 *>  198.51.103.0/24  10.0.2.1                               0 65200 65300 i
 * i                  10.255.0.2                    100      0 65200 65300 i
 *                    10.0.1.1                               0 65100 65300 ?
```

Several tie-breakers are already at work. On `edge1`, `198.51.103.0/24` chooses `isp2` (`ORIGIN i`) over `isp1` (`ORIGIN ?`) at Step 4; `edge2`'s iBGP copy loses at Step 6 (`eBGP > iBGP`); and `192.168.2.0/24` ties all the way down to Router ID (`10.255.0.3 < 10.255.0.4`), so `isp1` wins. `edge1`'s own local area network (LAN) shows Weight `32768` and next hop `0.0.0.0`: it's locally originated by `network 192.168.1.0/24`. On `edge2`, every prefix arrives both over External Border Gateway Protocol (eBGP) from `isp2` (`10.0.4.1`) and over iBGP from `edge1` (`10.255.0.1`), so `edge2` picks `isp2` at Step 6:

```on:edge2
show bgp ipv4 unicast 198.51.100.0/24
```

```text
BGP routing table entry for 198.51.100.0/24, version 2
Paths: (2 available, best #1, table default)
  Advertised to peers:
  10.255.0.1
  65200 65300
    10.0.4.1 from 10.0.4.1 (10.255.0.4)
      Origin IGP, valid, external, best (Peer Type)
  65100 65300
    10.255.0.1 (metric 20) from 10.255.0.1 (10.255.0.1)
      Origin IGP, localpref 100, valid, internal
```

`(metric 20)` is the IS-IS cost to the iBGP next hop `10.255.0.1`, the number Step 7 would compare; `(10.255.0.4)` after `from` is the peer's Router ID.

| Step | Attribute / rule | Preferred | Scope |
|---|---|---|---|
| 0 | **Weight** *(FRR/Cisco only, not in the RFC)* | Highest | Local router only |
| 1 | **Local Preference (`LOCAL_PREF`)** (RFC 4271 §9.1.1) | Highest (default `100`) | Local AS (iBGP only) |
| 2 | **Locally originated** | Local over received | Local router |
| 3 | **`AS_PATH` length** (RFC 4271 §9.1.2.2(a)) | Shortest | Global |
| 4 | **`ORIGIN`** (RFC 4271 §9.1.2.2(b)) | `IGP (i)` < `EGP (e)` < `Incomplete (?)` | Global |
| 5 | **Multi-Exit Discriminator (`MED`)** (RFC 4271 §9.1.2.2(c)) | Lowest (same neighbor AS) | Adjacent ASes |
| 6 | **Peer type** (RFC 4271 §9.1.2.2(d)) | eBGP over iBGP | Local router |
| 7 | **IGP cost to `NEXT_HOP`** (RFC 4271 §9.1.2.2(e)) | Lowest (hot-potato) | Local AS |
| 8–9 | **Multipath / Router ID / Peer Internet Protocol (IP)** | Lowest Router ID / peer IP | Local router |

Because Weight stays inside one router, operators use **`LOCAL_PREF`** (Step 1) to steer **every** router in an AS toward a chosen exit.

```show
title: LOCAL_PREF 200 propagates across iBGP and overrides edge2's direct eBGP exit
text: After Task 1 sets LOCAL_PREF 200 on edge1 for 198.51.100.0/24, edge1 advertises it over iBGP to edge2, overriding edge2's direct eBGP path to isp2.
live: {link: "edge1:eth3", filter: "tcp port 179", match: UPDATE, label: "iBGP UPDATE (LP 200)", color: "#2b8a3e"}
simulate:
  - {from: isp1, to: edge1, label: "eBGP UPDATE 198.51.100.0/24", at: 0, color: "#1c7ed6"}
  - {from: edge1, to: edge2, label: "iBGP UPDATE (LP=200, NH=.1)", at: 1.0, color: "#2b8a3e"}
```

**Predict:** Once `edge1` stamps `local-preference 200` on `198.51.100.0/24` inbound from `isp1`, will `edge2` stick with its direct eBGP peer `isp2` (`10.0.4.1`) or switch to the iBGP path through `edge1` (`10.255.0.1`)?

**Task 1.** On `edge1`, add prefix-list `pfx-lp` matching `198.51.100.0/24` and a new sequence `10` in route-map `import-isp1` (already applied inbound from `isp1`, with a catch-all `permit 100`) that sets `local-preference 200`:

```on:edge1
configure terminal
ip prefix-list pfx-lp seq 10 permit 198.51.100.0/24
route-map import-isp1 permit 10
 match ip address prefix-list pfx-lp
 set local-preference 200
end
```

Sequence `10` runs before `100`, so only `198.51.100.0/24` gets the new value; every other prefix falls through to `permit 100` unchanged. You don't need to reset the session: FRR notices the changed route-map, waits out its `bgp route-map delay-timer` (5 seconds by default), and re-runs the inbound policy over the routes it already has.

Inspect `198.51.100.0/24` on both `edge1` and `edge2`:

```on:edge1
show bgp ipv4 unicast 198.51.100.0/24
```

```on:edge2
show bgp ipv4 unicast 198.51.100.0/24
```

On `edge1`, `isp1`'s path now carries `localpref 200` and wins with `best (Local Pref)`:

```text
  65100 65300
    10.0.1.1 from 10.0.1.1 (10.255.0.3)
      Origin IGP, localpref 200, valid, external, best (Local Pref)
  65200 65300
    10.0.2.1 from 10.0.2.1 (10.255.0.4)
      Origin IGP, valid, external
```

The iBGP path from `edge2` has disappeared from `edge1`'s list. A BGP router advertises only its own best path, and `edge2`'s best path is now one it learned over iBGP. iBGP split horizon forbids passing an iBGP-learned route to another iBGP peer, so `edge2` withdrew its copy (and `ISP-OUT` lets only `192.168.1.0/24` out to `isp2`, so `edge2` prints `Not advertised to any peer`).

On `edge2`, the best path flipped from direct eBGP (`10.0.4.1`) to iBGP (`10.255.0.1`) with `best (Local Pref)`:

```text
  Not advertised to any peer
  65100 65300
    10.255.0.1 (metric 20) from 10.255.0.1 (10.255.0.1)
      Origin IGP, localpref 200, valid, internal, best (Local Pref)
  65200 65300
    10.0.4.1 from 10.0.4.1 (10.255.0.4)
      Origin IGP, valid, external
```

and in `show bgp ipv4 unicast` on `edge2`:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>i 198.51.100.0/24  10.255.0.1                    200      0 65100 65300 i
 *                    10.0.4.1                               0 65200 65300 i
```

Reading FRR's table columns: `*` means valid, `>` marks the winning best path, and `i` means learned via iBGP (`10.255.0.1`, `edge1`); `Metric` is `MED` (blank when absent); `LocPrf` is `200` on the iBGP path versus the implicit default `100` (blank on eBGP); `Weight` is `0` on both; and `Path` lists the `AS_PATH` followed by the `ORIGIN` code (`i`).

### What happened

`edge1` stamped `LOCAL_PREF = 200` on `198.51.100.0/24` and sent it over iBGP to `edge2`. Because `LOCAL_PREF` (Step 1) outranks `eBGP > iBGP` (Step 6), `edge2` abandoned its direct link to `isp2` and forwarded `198.51.100.0/24` across the internal link to `edge1`.

<details class="deeper"><summary>Going deeper: Weight, oldest eBGP path, and vendor differences</summary>

**Weight:** Cisco-style Weight is not part of RFC 4271. FRR 10.4 implements it above `LOCAL_PREF` (default `0` for received routes, `32768` for locally originated routes), set with `set weight` in an inbound route-map or `neighbor X weight N`. Because it never leaves the router, it steers only that one router, which is why `LOCAL_PREF` is the AS-wide tool. Nokia SR Linux leaves Weight out entirely.

**Oldest eBGP path vs Router ID (RFC 5004):** FRR prefers the oldest established eBGP path by default to avoid churn when a lower-Router-ID peer flaps — unless `bgp bestpath compare-routerid` is configured. Both `edge1` and `edge2` have it, so this lab's results don't depend on which session came up first; without it, restarting the lab could flip `192.168.2.0/24` between `isp1` and `isp2`. FRR prints `best (Older Path)` when that rule decides.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-best-path-decision-localpref-frr
```

## Security lens

- Because `LOCAL_PREF` is the highest RFC 4271 tie-breaker, an attacker who can inject a route with elevated `LOCAL_PREF` inside your AS (or abuse a customer-signaled community that sets `LOCAL_PREF`) can attract all outbound traffic for any prefix.
- Notice it: audit unexpected `LOCAL_PREF` values with `show bgp ipv4 unicast` (the `LocPrf` column) and `show route-map` (which shows how often each sequence matched).
- Stop it: strip untrusted communities at every eBGP edge, restrict which peers can trigger `LOCAL_PREF` policies, and authenticate iBGP sessions.

## Further consideration

1. Why is `LOCAL_PREF` stripped before sending an eBGP `UPDATE`? What would happen to global routing if an external peer could inject `LOCAL_PREF 999999` into your AS?
2. By default, Step 7 (lowest IGP cost to `NEXT_HOP`) implements **hot-potato routing**. When does a transit ISP override hot-potato with `LOCAL_PREF` instead?

## Reference

- [RFC 4271 §5.1.5 & §9.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.1): `LOCAL_PREF` and the BGP Decision Process
- [RFC 5004](https://www.rfc-editor.org/rfc/rfc5004): Avoid BGP Best Path Transitions from One External to Another
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): best-path selection algorithm and `set local-preference`
