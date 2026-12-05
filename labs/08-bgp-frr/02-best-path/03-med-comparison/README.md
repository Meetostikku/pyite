# MED and the always-compare-med rule

## Scenario

Both border routers in Autonomous System (AS) 65001, `edge1` and `edge2` (Free Range Routing (FRR)), receive `198.51.102.0/24` from two different upstream providers: `isp1` (AS 65100) advertises it with Multi-Exit Discriminator (`MED`) `200`, while `isp2` (AS 65200) advertises `MED 50`. Yet `edge1` still picks `isp1`. In this lab you see why Border Gateway Protocol (BGP) ignores cross-AS `MED` by default and enable `always-compare-med` consistently on both border routers.

| Node | Platform | Role / AS | Received `MED` for `198.51.102.0/24` |
|---|---|---|---|
| `edge1` | FRR | Primary border, AS 65001 | `200` from `isp1` (`eth1`), `50` from `isp2` (`eth2`), `50` over iBGP from `edge2` |
| `edge2` | FRR | Secondary border, AS 65001 | `50` from `isp2` (`eth2`), iBGP from `edge1` |

## Concepts for this lab

After `LOCAL_PREF`, `AS_PATH` length, and `ORIGIN` tie (`bgp-best-path-as-path-prepending-frr`), Step 5 of the BGP decision waterfall compares **Multi-Exit Discriminator (`MED`)** (Attribute Type `4`, optional non-transitive, 32-bit unsigned integer, Request for Comments (RFC) 4271 §5.1.4). When two ASes connect at multiple links (for example, East Coast and West Coast peering points), `MED` lets one AS signal which entry link is closer to the destination.

Lower `MED` wins, implementing **cold-potato routing** — your AS carries traffic farther across its own backbone to hand packets to the neighbor at the link *it* prefers (the opposite of Step 7's hot-potato routing). Because `MED` is optional non-transitive, routers propagate a received `MED` across Internal BGP (iBGP) so every border router in your AS sees the same value, and then strip it before advertising the prefix to any third AS.

Two subtle RFC rules govern how `MED` is compared:

- **Same-neighbor-AS guard (RFC 4271 §9.1.2.2(c)):** By default, a router compares `MED` **only** between paths learned from the same neighboring AS, because two independent ASes can derive `MED` from completely incompatible scales (one from Interior Gateway Protocol (IGP) cost, another from latency). On `198.51.102.0/24`, `isp1` (AS `65100`) sends `MED 200` and `isp2` (AS `65200`) sends `MED 50`; because `65100 != 65200`, `edge1` skips Step 5 entirely and falls through to Router ID (`10.255.0.3 < 10.255.0.4`), picking `isp1`.
- **`always-compare-med` and oscillation risk:** Enabling **`always-compare-med`** lifts that guard so `edge1` compares `50 < 200` directly across AS `65100` and AS `65200`. However, every router in your AS **must** use the same setting — if `edge1` compares cross-AS `MED` while `edge2` does not, the two routers can disagree on the best path or create non-transitive preference cycles (`A > B > C > A`) that cause persistent route oscillations (RFC 3345 / RFC 4451).
- **Missing `MED`:** By default, a route arriving with no `MED` attribute is treated as `MED = 0` (the best possible value), unless `bgp bestpath med missing-as-worst` is enabled to treat missing `MED` as infinity (`4294967295`).

In FRR, `MED` appears as `metric` in `show bgp ipv4 unicast 198.51.102.0/24` (`Origin IGP, metric 200, ...`) and in the `Metric` column of the table view, which is blank when no `MED` arrived. Don't confuse it with `(metric 20)` after an iBGP next hop: that one is the IGP cost to reach the next hop, the number Step 7 compares. Before Task 1, `isp1` wins with `best (Router ID)`; afterwards `isp2` wins, but the label reads `best (Peer Type)`, because the winner's last pairwise comparison was against `edge2`'s iBGP copy. The `metric` values are the evidence that Step 5 decided `isp1`'s fate. For the full decision waterfall, see `bgp-reading-ibgp-and-best-path`.

## Before you start

- `bgp-best-path-as-path-prepending-frr`: `AS_PATH` length and `ORIGIN` tie-breakers.

## `MED` and the same-neighbor-AS rule

When two ASes connect at more than one link, **Multi-Exit Discriminator (`MED`)** (Request for Comments (RFC) 4271 §5.1.4) lets one AS say "please enter through this link instead of that one." Lowest `MED` wins at **Step 5** — known as **cold-potato routing**, because the sender holds traffic slightly longer to honor its neighbor's preferred entry point.

There is one crucial guard in **RFC 4271 §9.1.2.2(c)**: by default, a router compares `MED` **only between paths learned from the same neighboring AS**. Comparing `MED 200` from AS 65100 against `MED 50` from AS 65200 is like comparing Fahrenheit to Celsius — one provider might set `MED` from latency in microseconds while the other uses hop counts.

Inspect `198.51.102.0/24` on `edge1` right now:

```on:edge1
show bgp ipv4 unicast 198.51.102.0/24
```

```text
  65100 65300
    10.0.1.1 from 10.0.1.1 (10.255.0.3)
      Origin IGP, metric 200, valid, external, best (Router ID)
  65200 65300
    10.0.2.1 from 10.0.2.1 (10.255.0.4)
      Origin IGP, metric 50, valid, external
  65200 65300
    10.255.0.2 (metric 20) from 10.255.0.2 (10.255.0.2)
      Origin IGP, metric 50, localpref 100, valid, internal
```

Because `65100 != 65200`, `edge1` skipped Step 5 when comparing `isp1` with `isp2` and fell through to Router ID (`10.255.0.3 < 10.255.0.4`), picking `isp1` despite its higher `MED`. Notice that `MED 50` also arrived over iBGP from `edge2`: `edge2` passes the `MED` it received from `isp2` on to `edge1` unchanged, which is how every border router in an AS sees the same value. `edge2` is in the same position, choosing its direct `isp2` path over `edge1`'s `isp1` path at Step 6 (`eBGP > iBGP`), not because of `MED`.

```show
title: Enabling always-compare-med lets MED 50 (isp2) beat MED 200 (isp1)
text: After Task 1 enables always-compare-med on both edge1 and edge2, AS65001 compares MED across AS65100 and AS65200 consistently.
simulate:
  - {from: isp1, to: edge1, label: "198.51.102.0/24 MED=200 (AS65100)", at: 0, color: "#c92a2a"}
  - {from: isp2, to: edge1, label: "198.51.102.0/24 MED=50 (AS65200)", at: 0.4, color: "#2b8a3e"}
  - {from: edge1, to: edge2, label: "iBGP UPDATE best=isp2 (MED 50)", at: 1.5, color: "#2b8a3e"}
```

**Predict:** Why must you configure `always-compare-med` on **both** `edge1` and `edge2` rather than on `edge1` alone?

**Task 1.** Enable `always-compare-med` on both `edge1` and `edge2`:

```on:edge1
configure terminal
router bgp 65001
 bgp always-compare-med
exit
end
```

```on:edge2
configure terminal
router bgp 65001
 bgp always-compare-med
exit
end
```

FRR re-runs best-path selection as soon as the setting changes; no session reset is needed, because `MED` is already stored on every path. Verify that `edge1` now selects `isp2` (`eth2`, `MED 50`) for `198.51.102.0/24`:

```on:edge1
show bgp ipv4 unicast 198.51.102.0/24
show ip route 198.51.102.0/24
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 198.51.102.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 198.51.102.0/24 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```text
  65200 65300
    10.0.2.1 from 10.0.2.1 (10.255.0.4)
      Origin IGP, metric 50, valid, external, best (Peer Type)
  65200 65300
    10.255.0.2 (metric 20) from 10.255.0.2 (10.255.0.2)
      Origin IGP, metric 50, localpref 100, valid, internal
  65100 65300
    10.0.1.1 from 10.0.1.1 (10.255.0.3)
      Origin IGP, metric 200, valid, external

Routing entry for 198.51.102.0/24
  Known via "bgp", distance 20, metric 50, best
  * 10.0.2.1, via eth2, weight 1
```

`isp1`'s path (`metric 200`) dropped to the bottom; `isp2` (`metric 50`) won the `MED` comparison and then beat `edge2`'s iBGP copy at Step 6. The routing table even carries the `MED` as its route `metric 50`. On `edge2`, `show bgp ipv4 unicast 198.51.102.0/24` now lists `edge1`'s iBGP path as `65200 65300` with `metric 50`, since `edge1`'s new best path also goes through `isp2`.

### What happened

`always-compare-med` lifted RFC 4271 §9.1.2.2(c)'s same-neighbor-AS guard, so `edge1` compared `MED 50` (AS 65200) directly against `MED 200` (AS 65100), flipped `198.51.102.0/24` to `isp2`, and sent the new best path to `edge2` over Internal Border Gateway Protocol (iBGP). Enabling the same knob on `edge2` keeps both border routers using one consistent rule set so they cannot disagree or loop packets.

<details class="deeper"><summary>Going deeper: cross-AS MED oscillation and deterministic-med</summary>

Comparing `MED` across different ASes (or inconsistently across routers inside the same AS) breaks transitivity: three candidate routes A, B, and C can satisfy `A > B > C > A`. Combined with route reflectors, that non-transitive preference can trigger persistent BGP route oscillations (RFC 3345 / RFC 4451).

**Pairwise order matters:** because FRR compares paths one pair at a time in the order they arrived, same-AS `MED` comparisons can give different winners depending on that order when three or more paths from two ASes are involved. `bgp deterministic-med` makes FRR group paths by neighbor AS first, pick the best of each group by `MED`, and only then compare the group winners, so the result no longer depends on arrival order. Many operators turn it on everywhere together with (or instead of) `always-compare-med`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-best-path-med-comparison-frr
```

## Security lens

- When `always-compare-med` is enabled, an external peer can advertise `MED 0` to attract traffic away from a competing provider whenever `LOCAL_PREF`, `AS_PATH`, and `ORIGIN` tie.
- Enabling `always-compare-med` inconsistently on only some routers in an AS can cause persistent route oscillations and forwarding loops.
- Notice it: inspect received `MED` values (the `Metric` column) with `show bgp ipv4 unicast`, and check `show running-config bgpd` on every border router for the same `always-compare-med` setting.
- Stop it: strip or reset untrusted inbound `MED` on eBGP sessions unless your peering agreement explicitly honors `MED`, and apply `always-compare-med` uniformly across every router in the AS.

## Further consideration

1. Suppose `isp1` sends `MED 50` and `isp2` sends **no `MED` attribute at all**. Per RFC 4271 §9.1.2.2(c), is a missing `MED` treated as `0` (best) or `infinity` (worst), and what does `bgp bestpath med missing-as-worst` change in FRR?
2. How does `bgp deterministic-med` fix intra-AS `MED` ordering, and why can route reflection still oscillate without a full mesh or `ADD-PATH`?

## Reference

- [RFC 4271 §5.1.4 & §9.1.2.2(c)](https://www.rfc-editor.org/rfc/rfc4271#section-5.1.4): `MULTI_EXIT_DISC` (MED) and same-neighbor-AS comparison
- [RFC 4451](https://www.rfc-editor.org/rfc/rfc4451): BGP MULTI_EXIT_DISC (MED) Considerations
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp always-compare-med`
