# MED and the always-compare-med rule

## Scenario

Both `edge1` (Nokia SR Linux) and `edge2` (Free Range Routing (FRR)) in Autonomous System (AS) 65001 receive `198.51.102.0/24` from two different upstream providers: `isp1` (AS 65100) advertises it with Multi-Exit Discriminator (`MED`) `200`, while `isp2` (AS 65200) advertises `MED 50`. Yet `edge1` still picks `isp1`. In this lab you see why Border Gateway Protocol (BGP) ignores cross-AS `MED` by default and enable `always-compare-med` consistently on both border routers.

| Node | Platform | Role / AS | Received `MED` for `198.51.102.0/24` |
|---|---|---|---|
| `edge1` | SR Linux | Primary border, AS 65001 | `200` from `isp1` (`e1-1`), `50` from `isp2` (`e1-2`) |
| `edge2` | FRR | Secondary border, AS 65001 | `50` from `isp2` (`eth2`), iBGP from `edge1` |

## Concepts for this lab

After `LOCAL_PREF`, `AS_PATH` length, and `ORIGIN` tie (`bgp-best-path-as-path-prepending`), Step 5 of the BGP decision waterfall compares **Multi-Exit Discriminator (`MED`)** (Attribute Type `4`, optional non-transitive, 32-bit unsigned integer, Request for Comments (RFC) 4271 §5.1.4). When two ASes connect at multiple links (for example, East Coast and West Coast peering points), `MED` lets one AS signal which entry link is closer to the destination.

Lower `MED` wins, implementing **cold-potato routing** — your AS carries traffic farther across its own backbone to hand packets to the neighbor at the link *it* prefers (the opposite of Step 7's hot-potato routing). Because `MED` is optional non-transitive, routers propagate a received `MED` across Internal BGP (iBGP) so every border router in your AS sees the same value, and then strip it before advertising the prefix to any third AS.

Two subtle RFC rules govern how `MED` is compared:

- **Same-neighbor-AS guard (RFC 4271 §9.1.2.2(c)):** By default, a router compares `MED` **only** between paths learned from the same neighboring AS, because two independent ASes can derive `MED` from completely incompatible scales (one from Interior Gateway Protocol (IGP) cost, another from latency). On `198.51.102.0/24`, `isp1` (AS `65100`) sends `MED 200` and `isp2` (AS `65200`) sends `MED 50`; because `65100 != 65200`, `edge1` skips Step 5 entirely and falls through to Router ID (`10.255.0.3 < 10.255.0.4`), picking `isp1`.
- **`always-compare-med` and oscillation risk:** Enabling **`always-compare-med`** lifts that guard so `edge1` compares `50 < 200` directly across AS `65100` and AS `65200`. However, every router in your AS **must** use the same setting — if `edge1` compares cross-AS `MED` while `edge2` does not, the two routers can disagree on the best path or create non-transitive preference cycles (`A > B > C > A`) that cause persistent route oscillations (RFC 3345 / RFC 4451).
- **Missing `MED`:** By default, a route arriving with no `MED` attribute is treated as `MED = 0` (the best possible value), unless `bgp bestpath med missing-as-worst` is enabled to treat missing `MED` as infinity (`4294967295`).

In SR Linux's `show network-instance default protocols bgp routes ipv4 prefix 198.51.102.0/24 detail`, watch `Tie Break Reason` on `isp1`'s path: before Task 1, `isp1` is `<Best,Valid,Used,>` and `isp2` loses on Router ID; after enabling `always-compare-med`, `isp2` becomes `<Best,Valid,Used,>` and `isp1` reports `Tie Break Reason : med`. Note also a display quirk across platforms: SR Linux prints `-` when no `MED` was received on an eBGP route (and shows the IGP metric in the `MED` column for locally redistributed IGP routes), whereas FRR prints a blank `Metric` column when `MED` is absent. For the full decision waterfall, see `bgp-reading-ibgp-and-best-path`.

## Before you start

- `bgp-best-path-as-path-prepending`: `AS_PATH` length and `ORIGIN` tie-breakers.

## `MED` and the same-neighbor-AS rule

When two ASes connect at more than one link, **Multi-Exit Discriminator (`MED`)** (Request for Comments (RFC) 4271 §5.1.4) lets one AS say "please enter through this link instead of that one." Lowest `MED` wins at **Step 5** — known as **cold-potato routing**, because the sender holds traffic slightly longer to honor its neighbor's preferred entry point.

There is one crucial guard in **RFC 4271 §9.1.2.2(c)**: by default, a router compares `MED` **only between paths learned from the same neighboring AS**. Comparing `MED 200` from AS 65100 against `MED 50` from AS 65200 is like comparing Fahrenheit to Celsius — one provider might set `MED` from latency in microseconds while the other uses hop counts.

Inspect `198.51.102.0/24` on `edge1` right now:

```on:edge1
show network-instance default protocols bgp routes ipv4 prefix 198.51.102.0/24 detail
```

Because `65100 != 65200`, SR Linux skipped Step 5 completely and fell through to Router ID (`10.255.0.3 < 10.255.0.4`), picking `isp1` despite its higher `MED`.

```show
title: Enabling always-compare-med lets MED 50 (isp2) beat MED 200 (isp1)
text: After Task 1 enables always-compare-med on both edge1 and edge2, AS65001 compares MED across AS65100 and AS65200 consistently.
simulate:
  - {from: isp1, to: edge1, label: "198.51.102.0/24 MED=200 (AS65100)", at: 0, color: "#c92a2a"}
  - {from: isp2, to: edge1, label: "198.51.102.0/24 MED=50 (AS65200)", at: 0.4, color: "#2b8a3e"}
  - {from: edge1, to: edge2, label: "iBGP UPDATE best=isp2 (MED 50)", at: 1.5, color: "#2b8a3e"}
```

**Predict:** Why must you configure `always-compare-med` on **both** `edge1` and `edge2` rather than on `edge1` alone?

**Task 1.** Enable `always-compare-med` on both `edge1` (SR Linux) and `edge2` (FRR):

```on:edge1
enter candidate
set / network-instance default protocols bgp best-path-selection always-compare-med true
commit now
```

```on:edge2
configure terminal
router bgp 65001
 bgp always-compare-med
exit
end
```

Verify that `edge1` now selects `isp2` (`ethernet-1/2.0`, `MED 50`) for `198.51.102.0/24` and reports `Tie Break Reason : med` on `isp1`'s path:

```on:edge1
show network-instance default protocols bgp routes ipv4 prefix 198.51.102.0/24 detail
show network-instance default route-table ipv4-unicast prefix 198.51.102.0/24
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 198.51.102.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 198.51.102.0/24 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

### What happened

`always-compare-med` lifted RFC 4271 §9.1.2.2(c)'s same-neighbor-AS guard, so `edge1` compared `MED 50` (AS 65200) directly against `MED 200` (AS 65100), flipped `198.51.102.0/24` to `isp2`, and sent the new best path to `edge2` over Internal Border Gateway Protocol (iBGP). Enabling the same knob on `edge2` keeps both border routers using one consistent rule set so they cannot disagree or loop packets.

<details class="deeper"><summary>Going deeper: cross-AS MED oscillation and SR Linux MED display</summary>

Comparing `MED` across different ASes (or inconsistently across routers inside the same AS) breaks transitivity: three candidate routes A, B, and C can satisfy `A > B > C > A`. Combined with route reflectors, that non-transitive preference can trigger persistent BGP route oscillations (RFC 3345 / RFC 4451).

**SR Linux MED display:** On SR Linux, locally learned Interior Gateway Protocol (IGP) routes shown in `show ... bgp routes ipv4 summary` display their IGP metric in the `MED` column (`10.255.0.2/32` shows `20`), whereas External Border Gateway Protocol (eBGP) routes without a received `MED` show `-`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-best-path-med-comparison
```

## Security lens

- When `always-compare-med` is enabled, an external peer can advertise `MED 0` to attract traffic away from a competing provider whenever `LOCAL_PREF`, `AS_PATH`, and `ORIGIN` tie.
- Enabling `always-compare-med` inconsistently on only some routers in an AS can cause persistent route oscillations and forwarding loops.
- Notice it: inspect received `MED` values and `Tie Break Reason` with `show network-instance default protocols bgp routes ipv4 prefix 198.51.102.0/24 detail`.
- Stop it: strip or reset untrusted inbound `MED` on eBGP sessions unless your peering agreement explicitly honors `MED`, and apply `always-compare-med` uniformly across every router in the AS.

## Further consideration

1. Suppose `isp1` sends `MED 50` and `isp2` sends **no `MED` attribute at all**. Per RFC 4271 §9.1.2.2(c), is a missing `MED` treated as `0` (best) or `infinity` (worst), and what does `bgp bestpath med missing-as-worst` change in FRR?
2. How does `bgp deterministic-med` fix intra-AS `MED` ordering, and why can route reflection still oscillate without a full mesh or `ADD-PATH`?

## Reference

- [RFC 4271 §5.1.4 & §9.1.2.2(c)](https://www.rfc-editor.org/rfc/rfc4271#section-5.1.4): `MULTI_EXIT_DISC` (MED) and same-neighbor-AS comparison
- [RFC 4451](https://www.rfc-editor.org/rfc/rfc4451): BGP MULTI_EXIT_DISC (MED) Considerations
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `best-path-selection always-compare-med`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp always-compare-med`
