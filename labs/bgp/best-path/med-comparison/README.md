# MED and the always-compare-med rule

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol between separately run networks, each an Autonomous System (AS). Each router picks one best path per prefix by walking a fixed list of rules, and the first rule where two paths differ decides. `bgp-ebgp-fundamentals-fsm-session` tells the protocol's full story, `bgp-primer` covers the basics, and `decision-localpref` walks the whole list.

**The problem.** Two ASes often connect at more than one link, for example at East Coast and West Coast peering points. The neighbor may want your traffic to enter by the link closer to the destination. How does it tell you? BGP's answer is the Multi-Exit Discriminator (MED).

**A metric that kept changing.** The first BGP (1989) had a 16-bit metric that could be compared only if two routes had exactly the same AS path ([Request for Comments (RFC) 1105 §3.4](https://www.rfc-editor.org/rfc/rfc1105.html#section-3.4)). In 1990 it became the inter-AS metric, used to choose among several links to the same neighbor. BGP-4 widened it to 32 bits and gave it today's name, which says what it does: it discriminates among multiple exits.

**Where it's used today.** Between providers and their customers: of commercial networks in 2006, RFC 4451 §2.2 says many exchanged this metric with customers, but not with bilateral peers.

**Where this lab fits.** This is the third of four labs in the best-path series of the BGP module. After `decision-localpref` (`LOCAL_PREF`) and `as-path-prepending` (path length and `ORIGIN`), it takes step 5, the MED, and the rule that limits which paths it compares. The last lab, `multipath-ecmp`, shares traffic over paths that tie all the way down.

## Before you start

<!-- only: srl -->
- `bgp-best-path-as-path-prepending`: `AS_PATH` length and `ORIGIN` tie-breakers.
<!-- /only -->
<!-- only: frr -->
- `bgp-best-path-as-path-prepending-frr`: `AS_PATH` length and `ORIGIN` tie-breakers.
<!-- /only -->

You should know the decision steps on either side of this one: LOCAL_PREF (step 1), AS_PATH length (step 3) and the origin code (step 4) come before the Multi-Exit Discriminator (MED, step 5); external (eBGP) over internal (iBGP) paths (step 6), the internal routing cost to the exit (step 7) and Router ID (step 9b) come after it.

## Scenario

<!-- only: srl -->
Autonomous System (AS) 65001 has two border routers: `edge1` (Nokia SR Linux) and `edge2` (FRRouting (FRR)). Both receive `198.51.102.0/24` from two different upstream providers. `isp1` (AS 65100) advertises it with Multi-Exit Discriminator (`MED`) `200`, and `isp2` (AS 65200) with `MED 50`. Lower is better, yet `edge1` still picks `isp1`. In this lab you see why Border Gateway Protocol (BGP) ignores `MED` from different ASes by default. Then you enable `always-compare-med` consistently on both border routers.
<!-- /only -->
<!-- only: frr -->
Both border routers in Autonomous System (AS) 65001, `edge1` and `edge2`, run FRRouting (FRR). Both receive `198.51.102.0/24` from two different upstream providers. `isp1` (AS 65100) advertises it with Multi-Exit Discriminator (`MED`) `200`, and `isp2` (AS 65200) with `MED 50`. Lower is better, yet `edge1` still picks `isp1`. In this lab you see why Border Gateway Protocol (BGP) ignores `MED` from different ASes by default. Then you enable `always-compare-med` consistently on both border routers.
<!-- /only -->

| Node | Platform | Role / AS | Received `MED` for `198.51.102.0/24` |
|---|---|---|---|
<!-- only: srl -->
| `edge1` | SR Linux | Primary border, AS 65001 | `200` from `isp1` (`e1-1`), `50` from `isp2` (`e1-2`) |
<!-- /only -->
<!-- only: frr -->
| `edge1` | FRR | Primary border, AS 65001 | `200` from `isp1` (`eth1`), `50` from `isp2` (`eth2`), `50` over iBGP from `edge2` |
<!-- /only -->
| `edge2` | FRR | Secondary border, AS 65001 | `50` from `isp2` (`eth2`), iBGP from `edge1` |

## Concepts for this lab

<!-- only: srl -->
**The gist.** It sets `MED` on the routes it sends. After `LOCAL_PREF`, `AS_PATH` length and `ORIGIN` tie (`bgp-best-path-as-path-prepending`), Step 5 of the BGP decision waterfall compares `MED`, and the lower value wins. Honoring it is **cold-potato routing**: your AS carries traffic farther across its own backbone, to hand it to the neighbor at the link *it* prefers. That is the opposite of Step 7's hot-potato routing.
<!-- /only -->
<!-- only: frr -->
**The gist.** It sets `MED` on the routes it sends. After `LOCAL_PREF`, `AS_PATH` length and `ORIGIN` tie (`bgp-best-path-as-path-prepending-frr`), Step 5 of the BGP decision waterfall compares `MED`, and the lower value wins. Honoring it is **cold-potato routing**: your AS carries traffic farther across its own backbone, to hand it to the neighbor at the link *it* prefers. That is the opposite of Step 7's hot-potato routing.
<!-- /only -->

- **The attribute.** `MED` is attribute type `4`, MULTI_EXIT_DISC. It is optional and non-transitive (never passed on beyond the next AS), a 32-bit unsigned integer (Request for Comments (RFC) 4271 §5.1.4). It travels over External BGP (eBGP) to the neighbor AS. A router may pass a received `MED` on over Internal BGP (iBGP), so every border router in your AS sees the same value. It must not pass it to any other AS: a `MED` only ever means something between two neighbors.
- **The same-neighbor-AS guard** (RFC 4271 §9.1.2.2(c)). By default, a router compares `MED` **only** between paths learned from the same neighboring AS. Two independent ASes can derive `MED` from completely incompatible scales: one from Interior Gateway Protocol (IGP) cost, another from latency.
- **`always-compare-med`** lifts that guard, so `MED` is compared across neighbor ASes too. Task 1 turns it on for both border routers, and the Part asks you why both. (The default per-AS rule has its own hazard: A can beat B and B beat C, while C beats A. A fold works through it.)
<!-- only: srl -->
- **Missing `MED`.** RFC 4271 §9.1.2.2(c) says a route with no `MED` attribute is "considered to have the lowest possible" value, `0`, the best. FRR can turn that around with `bgp bestpath med missing-as-worst`, which treats a missing `MED` as the worst value instead. (Earlier versions of the specification read it as the worst; see the fold "Going deeper: where MED values come from, and who honors them" in the first Part.)
<!-- /only -->
<!-- only: frr -->
- **Missing `MED`.** By default, a route arriving with no `MED` attribute is treated as `MED = 0`, the best possible value. With `bgp bestpath med missing-as-worst` enabled, a missing `MED` is treated as infinity (`4294967295`) instead. (Earlier versions of the specification read it as the worst; see the fold "Going deeper: where MED values come from, and who honors them" in the first Part.)
<!-- /only -->

**Weak on purpose.** MED is a number that another company sets for one purpose: to influence *your* routers. The BGP working group worried about that, and designed it as a weak metric, used late, so that a value chosen by a remote operator matters only if you have expressed no other preference. A paramount goal was that a neighbor must not be able to shed or absorb traffic for the networks it advertises ([RFC 4451 §5](https://www.rfc-editor.org/rfc/rfc4451.html#section-5)).

Task 1 works against that design: comparing the metric across ASes lets every provider's number compete in a contest that otherwise ignores them (this is the lesson's reading, not the RFC's).

<!-- only: srl -->
**Where to read it.** In SR Linux's `show network-instance default protocols bgp routes ipv4 prefix 198.51.102.0/24 detail`, every losing path carries a `Tie Break Reason`: the step at which it lost to the best path (`none` on the best path itself). `edge1` holds three paths for this prefix, not two: `isp1`'s, `isp2`'s, and `edge2`'s copy of `isp2`'s over iBGP.

The detail view prints `MED is 200`, or `MED is -` when none was received, and the summary table leaves the `MED` column blank for those. FRR (`edge2`) prints `metric 50` in `show bgp ipv4 unicast <prefix>`, and nothing when `MED` is absent. For the full decision waterfall, see `bgp-reading-ibgp-and-best-path`.
<!-- /only -->
<!-- only: frr -->
**Where to read it.** In FRR, `MED` appears as `metric` in `show bgp ipv4 unicast 198.51.102.0/24` (`Origin IGP, metric 200, ...`). In the table view it is the `Metric` column, blank when no `MED` arrived. Don't confuse it with `(metric 20)` after an iBGP next hop. That one is the IGP cost to reach the next hop, the number Step 7 compares. As in the previous labs, the winner's `best (<reason>)` names its **last** pairwise comparison, so the `metric` values are your evidence for Step 5. For the full decision waterfall, see `bgp-reading-ibgp-and-best-path`.
<!-- /only -->

## `MED` and the same-neighbor-AS rule

When two ASes connect at more than one link, `MED` (RFC 4271 §5.1.4) lets one AS say "please enter through this link instead of that one." Lowest `MED` wins at **Step 5**. That is **cold-potato routing**: the sender holds traffic slightly longer, to honor its neighbor's preferred entry point.

There is one guard in **RFC 4271 §9.1.2.2(c)**. By default, a router compares `MED` **only between paths learned from the same neighboring AS**. Comparing `MED 200` from AS 65100 against `MED 50` from AS 65200 is like comparing Fahrenheit to Celsius. One provider might set `MED` from latency in microseconds, while the other uses hop counts.

Inspect `198.51.102.0/24` on `edge1` right now:

<!-- only: srl -->
```on:edge1
show network-instance default protocols bgp routes ipv4 prefix 198.51.102.0/24 detail
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
show bgp ipv4 unicast 198.51.102.0/24
```
<!-- /only -->

<!-- only: srl -->
```text
Network: 198.51.102.0/24
Received Paths: 3
  Path 1: <Best,Valid,Used,>
    Route source      : neighbor 10.0.1.1
    Route Preference  : MED is 200, No LocalPref
    Path              :  i [65100, 65300]
    Tie Break Reason  : none
  Path 2: <Valid,>
    Route source      : neighbor 10.0.2.1
    Route Preference  : MED is 50, No LocalPref
    Path              :  i [65200, 65300]
    Tie Break Reason  : peer-router-id
  Path 3: <Valid,>
    Route source      : neighbor 10.255.0.2
    Route Preference  : MED is 50, LocalPref is 100
    Path              :  i [65200, 65300]
    Tie Break Reason  : ebgp-route
Path 1 was advertised to: 
[ 10.255.0.2 ]
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp 198.51.102.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 198.51.102.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp routes 198.51.102.0/24 detail
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```
<!-- /only -->

<!-- only: srl -->
(Lines cut.) Because `65100 != 65200`, SR Linux skipped Step 5 completely. It fell through to the peer's router ID, Step 9b (`10.255.0.3 < 10.255.0.4`) and picked `isp1`, despite its higher `MED`. `isp2`'s path says it lost at `peer-router-id`.
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
Path 3 is `edge2`'s iBGP copy of `isp2`'s route. It lost earlier, at Step 6, because `edge1` prefers its own eBGP paths. Note that it arrived with `MED is 50`: `edge2` passed `isp2`'s `MED` on over iBGP, as RFC 4271 §5.1.4 allows. `edge1` does the same in the other direction: on `edge2` (`show bgp ipv4 unicast 198.51.102.0/24`), the path from `edge1` reads `metric 200`.
<!-- /only -->
<!-- only: frr -->
Because `65100 != 65200`, `edge1` skipped Step 5 when comparing `isp1` with `isp2`. It fell through to Router ID, Step 9b (`10.255.0.3 < 10.255.0.4`) and picked `isp1`, despite its higher `MED`.
<!-- /only -->

<!-- only: srl -->
A traceroute shows where `h1`'s packets leave AS 65001 (hop 2 is the provider's address):
<!-- /only -->
<!-- only: frr -->
Notice that `MED 50` also arrived over iBGP from `edge2`. `edge2` passes the `MED` it received from `isp2` on to `edge1` unchanged: that is how every border router in an AS sees the same value. `edge2` is in the same position, choosing its direct `isp2` path over `edge1`'s `isp1` path at Step 6 (`eBGP > iBGP`), not because of `MED`.
<!-- /only -->

<!-- only: srl -->
```bash on:h1
traceroute -n -q1 -w1 -m3 198.51.102.1
```
<!-- /only -->
<!-- only: frr -->
**Why Router ID, and not FRR's usual tie-breaker.** Left to its defaults, FRR settles a tie between two external paths by keeping the one it received first, and labels it `Older Path` (Step 9a in this series, step 12 in the comments of `bgpd/bgp_route.c`, after RFC 5004). That way a newer path can't displace a working one. This lab's routers carry `bgp bestpath compare-routerid` in `show running-config bgpd`. It skips that step and goes straight to the lowest router ID. With it, the answer no longer depends on which UPDATE message arrived first.
<!-- /only -->

<!-- only: srl -->
```text
 1  192.168.1.1  0.802 ms
 2  10.0.1.1  0.751 ms
 3  *
```
<!-- /only -->
<!-- only: frr -->
The running config also shows `frr defaults traditional`, under which `bgp deterministic-med` is off (`FRR_CFG_DEFAULT_BOOL(BGP_DETERMINISTIC_MED, ...)` in `bgpd/bgp_vty.c`: on only for the `datacenter` profile).
<!-- /only -->

<!-- only: srl -->
Hop 2 is `isp1`. Hop 3 never answers. On `dst`, the four test prefixes are only `blackhole` routes, there to be announced, so `dst` discards the probes. The test prefixes exist for path selection, not for reaching a host.
<!-- /only -->
<!-- only: frr -->
**What the `MED` looks like on the wire.** We asked `isp2` to resend its routes (`clear bgp ipv4 unicast 10.0.2.1 soft in`, which sends a `ROUTE-REFRESH` message) and captured on `edge1`. `198.51.102.0/24` came in an UPDATE of its own. Its attributes differ from `isp2`'s other prefixes by exactly one attribute: `Multi Exit Discriminator (4), length: 4, Flags [O]: 50`. The other four prefixes in the same segment arrived with no `MED` at all.

```figure
type: header
title: "MULTI_EXIT_DISC attribute in isp2's UPDATE for 198.51.102.0/24"
note: "Layout from RFC 4271 §4.3, §5.1.4."
fields:
  - {name: Optional, short: O, bits: 1, value: 1, about: "Not every BGP speaker has to understand it"}
  - {name: Transitive, short: T, bits: 1, value: 0, highlight: true, about: "Non-transitive: never passed on to a third AS"}
  - {name: Partial, short: P, bits: 1, value: 0}
  - {name: Extended Length, short: E, bits: 1, value: 0, about: "Length fits in one byte"}
  - {name: Unused, bits: 4, value: 0}
  - {name: Type Code, bits: 8, value: "4 (MULTI_EXIT_DISC)", highlight: true}
  - {name: Length, bits: 8, value: 4}
  - {name: Metric, bits: 32, value: "50 (0x00000032)", highlight: true, about: "Four-octet unsigned; lower is preferred"}
```

The flag byte is `0x80`: optional, and unlike `COMMUNITIES` not transitive. The same capture shows `edge1`'s own UPDATE to `isp2` for `192.168.1.0/24`, carrying `Flags [O]: 0`. `edge1` sends a `MED` of its own: the `metric 0` in its entry for that locally originated prefix. Nothing it received from `isp1` or `isp2` goes the other way, because `export-ebgp` only lets `192.168.1.0/24` out.
<!-- /only -->

Step through why the lower MED lost:

<!-- only: srl -->
```show
title: MED from two different ASes is not compared
text: Simulated. edge1 choosing a path for 198.51.102.0/24 before Task 1.
tables:
  "edge1: 198.51.102.0/24":
    columns: [via, neighbor AS, MED, result]
    rows: []
simulate:
  - caption: isp1 (AS 65100) sends the prefix with MED 200, and isp2 (AS 65200) sends it with MED 50.
    send:
      - {from: isp1, to: edge1, label: "102/24 MED 200", color: "#2b8a3e"}
      - {from: isp2, to: edge1, label: "102/24 MED 50", color: "#2b8a3e"}
    tables: {"edge1: 198.51.102.0/24": {set: [[isp1, "65100", "200", candidate], [isp2, "65200", "50", candidate]]}}
  - caption: LOCAL_PREF, AS_PATH length and ORIGIN all tie. At step 5, the neighbor ASes differ, so edge1 skips MED entirely. 50 and 200 may be on unrelated scales.
    ports: {edge1:e1-1: {text: MED skipped, tone: muted}, edge1:e1-2: {text: MED skipped, tone: muted}}
  - caption: Peer type and IGP cost tie too, so router ID decides. isp1's 10.255.0.3 is lower, and isp1 wins despite its higher MED.
    ports: {edge1:e1-1: {text: "best: router ID", tone: ok}, edge1:e1-2: null}
    tables: {"edge1: 198.51.102.0/24": {set: [[isp1, "65100", "200", "best (router ID)"], [isp2, "65200", "50", lost at step 9b]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: MED from two different ASes is not compared
text: Simulated. edge1 choosing a path for 198.51.102.0/24 before Task 1.
tables:
  "edge1: 198.51.102.0/24":
    columns: [via, neighbor AS, MED, result]
    rows: []
simulate:
  - caption: isp1 (AS 65100) sends the prefix with MED 200, and isp2 (AS 65200) sends it with MED 50.
    send:
      - {from: isp1, to: edge1, label: "102/24 MED 200", color: "#2b8a3e"}
      - {from: isp2, to: edge1, label: "102/24 MED 50", color: "#2b8a3e"}
    tables: {"edge1: 198.51.102.0/24": {set: [[isp1, "65100", "200", candidate], [isp2, "65200", "50", candidate]]}}
  - caption: LOCAL_PREF, AS_PATH length and ORIGIN all tie. At step 5, the neighbor ASes differ, so edge1 skips MED entirely. 50 and 200 may be on unrelated scales.
    ports: {edge1:eth1: {text: MED skipped, tone: muted}, edge1:eth2: {text: MED skipped, tone: muted}}
  - caption: Peer type and IGP cost tie too, so router ID decides. isp1's 10.255.0.3 is lower, and isp1 wins despite its higher MED.
    ports: {edge1:eth1: {text: "best: router ID", tone: ok}, edge1:eth2: null}
    tables: {"edge1: 198.51.102.0/24": {set: [[isp1, "65100", "200", "best (router ID)"], [isp2, "65200", "50", lost at step 9b]]}}
```
<!-- /only -->

Here is what Task 1 changes on `edge1` for the same two routes:

<!-- only: srl -->
```show
title: Enabling always-compare-med lets MED 50 (isp2) beat MED 200 (isp1)
text: After Task 1 enables always-compare-med on both edge1 and edge2, AS65001 compares MED across AS65100 and AS65200 consistently.
tables:
  "edge1: 198.51.102.0/24":
    columns: [via, neighbor AS, MED, result]
    rows:
      - [isp1, "65100", "-", "-"]
      - [isp2, "65200", "-", "-"]
simulate:
  - caption: isp1 advertises 198.51.102.0/24 with MED 200, its hint that this entrance is the less preferred one.
    send:
      - {from: isp1, to: edge1, label: "198.51.102.0/24 MED=200 (AS65100)", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.102.0/24, AS_PATH: 65100 65300, MED: "200"}, tag: [MED, AS_PATH]}
    tables: {"edge1: 198.51.102.0/24": {set: [[isp1, "65100", "200", "-"]]}}
  - caption: isp2 advertises the same prefix with MED 50. Both paths tie on LOCAL_PREF, AS_PATH length and ORIGIN, so MED is next.
    send:
      - {from: isp2, to: edge1, label: "198.51.102.0/24 MED=50 (AS65200)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.102.0/24, AS_PATH: 65200 65300, MED: "50"}, tag: [MED, AS_PATH]}
    tables: {"edge1: 198.51.102.0/24": {set: [[isp2, "65200", "50", "-"]]}}
  - caption: Normally MED is only compared between paths from the same neighbor AS. With always-compare-med, edge1 compares them anyway, and the lower MED, 50, wins.
    tables: {"edge1: 198.51.102.0/24": {set: [[isp1, "65100", "200", "lost: MED"], [isp2, "65200", "50", best]]}}
    ports: {edge1:e1-2: {text: "best: MED 50", tone: ok}}
  - caption: edge1 tells edge2 about its new best path over iBGP. MED rides along, so edge2 can make the same comparison.
    send:
      - {from: edge1, to: edge2, label: "iBGP UPDATE best=isp2 (MED 50)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.102.0/24, AS_PATH: 65200 65300, MED: "50", NEXT_HOP: 10.255.0.1}, tag: [MED, NEXT_HOP]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Enabling always-compare-med lets MED 50 (isp2) beat MED 200 (isp1)
text: After Task 1 enables always-compare-med on both edge1 and edge2, AS65001 compares MED across AS65100 and AS65200 consistently.
tables:
  "edge1: 198.51.102.0/24":
    columns: [via, neighbor AS, MED, result]
    rows:
      - [isp1, "65100", "-", "-"]
      - [isp2, "65200", "-", "-"]
simulate:
  - caption: isp1 advertises 198.51.102.0/24 with MED 200, its hint that this entrance is the less preferred one.
    send:
      - {from: isp1, to: edge1, label: "198.51.102.0/24 MED=200 (AS65100)", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.102.0/24, AS_PATH: 65100 65300, MED: "200"}, tag: [MED, AS_PATH]}
    tables: {"edge1: 198.51.102.0/24": {set: [[isp1, "65100", "200", "-"]]}}
  - caption: isp2 advertises the same prefix with MED 50. Both paths tie on LOCAL_PREF, AS_PATH length and ORIGIN, so MED is next.
    send:
      - {from: isp2, to: edge1, label: "198.51.102.0/24 MED=50 (AS65200)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.102.0/24, AS_PATH: 65200 65300, MED: "50"}, tag: [MED, AS_PATH]}
    tables: {"edge1: 198.51.102.0/24": {set: [[isp2, "65200", "50", "-"]]}}
  - caption: Normally MED is only compared between paths from the same neighbor AS. With always-compare-med, edge1 compares them anyway, and the lower MED, 50, wins.
    tables: {"edge1: 198.51.102.0/24": {set: [[isp1, "65100", "200", "lost: MED"], [isp2, "65200", "50", best]]}}
    ports: {edge1:eth2: {text: "best: MED 50", tone: ok}}
  - caption: edge1 tells edge2 about its new best path over iBGP. MED rides along, so edge2 can make the same comparison.
    send:
      - {from: edge1, to: edge2, label: "iBGP UPDATE best=isp2 (MED 50)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.102.0/24, AS_PATH: 65200 65300, MED: "50", NEXT_HOP: 10.255.0.1}, tag: [MED, NEXT_HOP]}
```
<!-- /only -->

**Predict:** Why must you configure `always-compare-med` on **both** `edge1` and `edge2` rather than on `edge1` alone?

<!-- only: srl -->
**Task 1.** Enable `always-compare-med` on both `edge1` (SR Linux) and `edge2` (FRR):
<!-- /only -->
<!-- only: frr -->
**Task 1.** Enable `always-compare-med` on both `edge1` and `edge2`:
<!-- /only -->

<!-- only: srl -->
```on:edge1
enter candidate
set / network-instance default protocols bgp best-path-selection always-compare-med true
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
configure terminal
router bgp 65001
 bgp always-compare-med
exit
end
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: |
    router bgp 65001
     bgp always-compare-med
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-a1.html
junos:
  cmd: set protocols bgp path-selection always-compare-med
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/ref/statement/path-selection-edit-protocols-bgp.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    router bgp 65001
     bgp always-compare-med
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-external-sp-0.html
junos:
  cmd: set protocols bgp path-selection always-compare-med
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/path-selection-edit-protocols-bgp.html
```
<!-- /only -->

```on:edge2
configure terminal
router bgp 65001
 bgp always-compare-med
exit
end
```

<!-- only: srl -->
Verify that `edge1` now selects `isp2` (`ethernet-1/2.0`, `MED 50`) for `198.51.102.0/24` and reports `Tie Break Reason : med` on `isp1`'s path:
<!-- /only -->
<!-- only: frr -->
FRR re-runs best-path selection as soon as the setting changes. No session reset is needed, because `MED` is already stored on every path. Verify that `edge1` now selects `isp2` (`eth2`, `MED 50`) for `198.51.102.0/24`:
<!-- /only -->

<!-- only: srl -->
```on:edge1
show network-instance default protocols bgp routes ipv4 prefix 198.51.102.0/24 detail
show network-instance default route-table ipv4-unicast prefix 198.51.102.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
show bgp ipv4 unicast 198.51.102.0/24
show ip route 198.51.102.0/24
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 198.51.102.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
junos:
  cmd: show route 198.51.102.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-detail.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp 198.51.102.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 198.51.102.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp routes 198.51.102.0/24 detail
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```
<!-- /only -->

<!-- only: srl -->
```text
  Path 1: <Valid,>
    Route source      : neighbor 10.0.1.1
    Route Preference  : MED is 200, No LocalPref
    Tie Break Reason  : med
  Path 2: <Best,Valid,Used,>
    Route source      : neighbor 10.0.2.1
    Route Preference  : MED is 50, No LocalPref
    Tie Break Reason  : none
  Path 3: <Valid,>
    Route source      : neighbor 10.255.0.2
    Route Preference  : MED is 50, LocalPref is 100
    Tie Break Reason  : ebgp-route
...
| 198.51.102.0/24 | 0 | bgp | bgp_mgr | True | default | 0 | 170 | 10.0.2.0/31 (indirect/local) | ethernet-1/2.0 |
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
(Lines cut, route table columns narrowed.) `isp1` now loses at `med`. Run the traceroute again: hop 2 is `10.0.2.1`, `isp2`.
<!-- /only -->
<!-- only: frr -->
`isp1`'s path (`metric 200`) dropped to the bottom. `isp2` (`metric 50`) won the `MED` comparison, then beat `edge2`'s iBGP copy at Step 6. The routing table even carries the `MED` as its route `metric 50`. On `edge2`, `show bgp ipv4 unicast 198.51.102.0/24` now lists `edge1`'s iBGP path as `65200 65300` with `metric 50`, since `edge1`'s new best path also goes through `isp2`.
<!-- /only -->

<!-- only: srl -->
Read the same command twice, before and after Task 1, and watch where the decision is made:
<!-- /only -->
<!-- only: frr -->
**What we measured.** We enabled the command on `edge1` alone first. Within 0.2 seconds of the change, `edge1` sent `edge2` one iBGP UPDATE for `198.51.102.0/24` with `AS_PATH 65200 65300`, `Multi Exit Discriminator: 50` and `Local Preference: 100`. On iBGP the `MED` rides along unchanged (RFC 4271 §5.1.4 allows it), and `LOCAL_PREF` is added, which never happens on an eBGP session. `edge2` then held two paths from AS 65200, both `metric 50`, and kept its own with `best (Peer Type)`.
<!-- /only -->

<!-- only: srl -->
```show
title: "edge1's own words: MED skipped, then compared"
text: The route detail for 198.51.102.0/24 on edge1, before and after always-compare-med.
simplifies: Three lines of each path are kept, and edge2's iBGP path 3 is cut; the route table keeps five of its columns.
scene: {type: terminal, host: "edge1 (SR Linux 25.10.1)", prompt: "A:edge1#", from: "bgp-best-path-med-comparison, route detail before and after Task 1 (this README)"}
simulate:
  - caption: "Before Task 1, isp1's path is best even with MED 200. isp2's lower MED 50 lost at the router ID tie-break (peer-router-id): the two MEDs came from different ASes, so edge1 never compared them."
    run:
      cmd: show network-instance default protocols bgp routes ipv4 prefix 198.51.102.0/24 detail
      out: |
        Path 1: <Best,Valid,Used,>
          Route source      : neighbor 10.0.1.1
          Route Preference  : MED is 200, No LocalPref
          Tie Break Reason  : none
        Path 2: <Valid,>
          Route source      : neighbor 10.0.2.1
          Route Preference  : MED is 50, No LocalPref
          Tie Break Reason  : peer-router-id
      hl: {"MED is 200": warn, "peer-router-id": bad}
  - caption: "After Task 1 the same command names a new reason. isp1's path now loses at med: 50 beats 200, and isp2's path is best."
    run:
      cmd: show network-instance default protocols bgp routes ipv4 prefix 198.51.102.0/24 detail
      out: |
        Path 1: <Valid,>
          Route source      : neighbor 10.0.1.1
          Route Preference  : MED is 200, No LocalPref
          Tie Break Reason  : med
        Path 2: <Best,Valid,Used,>
          Route source      : neighbor 10.0.2.1
          Route Preference  : MED is 50, No LocalPref
          Tie Break Reason  : none
      hl: {"Tie Break Reason  : med": ok, "Path 2: <Best,Valid,Used,>": ok}
  - caption: "The route table agrees: 198.51.102.0/24 now leaves through ethernet-1/2.0, the link to isp2."
    run:
      cmd: show network-instance default route-table ipv4-unicast prefix 198.51.102.0/24
      out: |
        | 198.51.102.0/24 | bgp | True | 170 | 10.0.2.0/31 (indirect/local) | ethernet-1/2.0 |
      hl: {"ethernet-1/2.0": ok}
```
<!-- /only -->
<!-- only: frr -->
Adding the command to `edge2` changed nothing it chose. In this small topology, `edge2` only ever hears AS 65100's path through `edge1`, so a mismatch stays invisible here.
<!-- /only -->

<!-- only: srl -->
```show
title: h1's traceroute probes on edge1's link to isp2
text: Live. Run the traceroute from h1 with this card active; after Task 1 its probes for 198.51.102.1 leave by this link.
live:
  link: edge1:e1-2
  filter: udp and dst net 198.51.102.0/24
  label: traceroute probe
  color: "#e8590c"
```
<!-- /only -->
<!-- only: frr -->
The reason to configure both is that the rule must hold wherever an AS 65100 path and an AS 65200 path meet, as the fold below explains.
<!-- /only -->

<!-- only: srl -->
On `edge2` nothing visible changes, and that is worth understanding. `edge2` has two paths: `isp2`'s over eBGP and `edge1`'s over iBGP. Before Task 1, `edge1`'s path came from AS 65100 with `MED 200`. That is a different neighbor AS, so `MED` was skipped and `edge2` chose its eBGP path (`best (Peer Type)`).

After `edge1` switched, its iBGP path comes from AS 65200 with `MED 50` too. The two tie on `MED`, and eBGP still wins. In this small topology the knob on `edge2` is about rule consistency, not about today's answer.
<!-- /only -->
<!-- only: frr -->
A capture on `isp2` while `h1` pinged `198.51.102.1` showed the echo requests arriving on `isp2`'s `eth1`, the link to `edge1`, and none on `eth2`, the link to `edge2`.
<!-- /only -->

### What happened

`always-compare-med` lifted RFC 4271 §9.1.2.2(c)'s same-neighbor-AS guard. So `edge1` compared `MED 50` (AS 65200) directly against `MED 200` (AS 65100). It flipped `198.51.102.0/24` to `isp2`, and sent the new best path to `edge2` over iBGP. Enabling the same knob on `edge2` keeps both border routers on one rule set, so they do not apply different comparison rules to the same paths.

<!-- only: srl -->
```show
title: always-compare-med on both border routers
text: Simulated, in the order Task 1 produced it.
tables:
  "198.51.102.0/24 best path":
    columns: [router, best via, why]
    rows:
      - [edge1, isp1, "router ID"]
simulate:
  - caption: With always-compare-med, edge1 compares MED across the two ASes. 50 beats 200, so isp2 wins at step 5.
    ports: {edge1:e1-2: {text: "best: MED 50", tone: ok}, edge1:e1-1: {text: "lost: MED", tone: muted}}
    tables: {"198.51.102.0/24 best path": {set: [[edge1, isp2, "MED 50 < 200"]]}}
  - caption: edge1 sends its new best path to edge2 over iBGP, so both border routers agree on how AS 65001 leaves for this prefix.
    send: [{from: edge1, to: edge2, label: "iBGP: best via isp2", color: "#2b8a3e"}]
    tables: {"198.51.102.0/24 best path": {set: [[edge2, isp2, "same rule as edge1"]]}}
  - caption: "h1's traffic for 198.51.102.0/24 now leaves AS 65001 through isp2, the entry AS 65200 asked for with the lower MED (traceroute hop 2 is 10.0.2.1). dst discards it: the test prefix is only a blackhole route there."
    send: [{path: [h1, edge1, isp2, dst], label: "dst 198.51.102.1", color: "#e8590c", drop: "blackhole on dst"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: always-compare-med on both border routers
text: Simulated, in the order Task 1 produced it.
tables:
  "198.51.102.0/24 best path":
    columns: [router, best via, why]
    rows:
      - [edge1, isp1, "router ID"]
simulate:
  - caption: With always-compare-med, edge1 compares MED across the two ASes. 50 beats 200, so isp2 wins at step 5 and then beats edge2's iBGP copy at step 6.
    ports: {edge1:eth2: {text: "best: MED 50", tone: ok}, edge1:eth1: {text: "lost: MED", tone: muted}}
    tables: {"198.51.102.0/24 best path": {set: [[edge1, isp2, "MED 50 < 200"]]}}
  - caption: edge1 sends its new best path to edge2 over iBGP, so both border routers agree on how AS 65001 leaves for this prefix.
    send: [{from: edge1, to: edge2, label: "iBGP: best via isp2", color: "#2b8a3e"}]
    tables: {"198.51.102.0/24 best path": {set: [[edge2, isp2, "same rule as edge1"]]}}
  - caption: h1's traffic for 198.51.102.0/24 now leaves AS 65001 through isp2, the entry AS 65200 asked for with the lower MED.
    send: [{path: [h1, edge1, isp2, dst], label: "dst 198.51.102.1", color: "#e8590c"}]
```
<!-- /only -->

On the wire, `isp2`'s `MED` is one 7-byte path attribute in its `UPDATE` for `198.51.102.0/24` (RFC 4271 §4.3):

```figure
type: header
title: The MED attribute isp2 sends to edge1 for 198.51.102.0/24
note: "Path attribute layout from RFC 4271 §4.3; MULTI_EXIT_DISC from §5.1.4."
fields:
  - {name: Optional, short: O, bits: 1, value: 1, about: "optional: a BGP speaker need not support it"}
  - {name: Transitive, short: T, bits: 1, value: 0, about: "non-transitive: never passed beyond the next AS"}
  - {name: Partial, short: P, bits: 1, value: 0, about: "always 0 for an optional non-transitive attribute"}
  - {name: Extended Length, short: E, bits: 1, value: 0, about: "the length fits in one byte"}
  - {name: Unused flags, short: Unused, bits: 4, value: 0}
  - {name: Attribute Type Code, short: Type, bits: 8, value: "4 (MULTI_EXIT_DISC)"}
  - {name: Attribute Length, short: Length, bits: 8, value: 4}
  - {name: Value, bits: 32, value: 50, highlight: true, about: "an unsigned 32-bit number: lower is preferred"}
```

The flags byte is `0x80` and the whole attribute is `80 04 04 00 00 00 32`. The Optional and Transitive bits explain how far a `MED` travels. Because it is optional, a router that doesn't implement it may ignore it. Because it is non-transitive, such a router must also drop it rather than pass it on (RFC 4271 §5).

Routers that do implement it follow §5.1.4: carry it to iBGP peers inside the AS, never to another AS. That is why `edge2`'s copy reaches `edge1` with `MED 50` intact, and why no AS beyond 65001 ever sees the value `isp2` set.

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: cross-AS MED oscillation and SR Linux MED display</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: cross-AS MED oscillation and deterministic-med</summary>
<!-- /only -->

**The default rule makes preference non-transitive.** Because `MED` is compared only between paths
from the same neighbor AS, "A beats B" and "B beats C" no longer imply "A beats C". A worked example
with three paths to one prefix, everything above `MED` tied:

| Path | Neighbor AS | `MED` | IGP cost to next hop |
|---|---|---|---|
| A | 65100 | 10 | 5 |
| B | 65100 | 5 | 30 |
| C | 65200 | none | 10 |

- B beats A: same neighbor AS, and `MED` 5 < 10.
- C beats B: different ASes, so `MED` is skipped and IGP cost decides, 10 < 30.
- A beats C: again `MED` is skipped, and IGP cost 5 < 10.

There is no "best" that beats both others. A router comparing in arrival order picks whichever path
survives its sequence of duels, so its answer depends on timing. Worse, with route reflectors each
router sees only some of the paths: the reflector's choice changes what clients advertise, which
changes what the reflector sees, and the network can flip between answers forever. RFC 3345
documents this **persistent MED oscillation**.

Two fixes exist. **Deterministic MED** compares `MED` inside each neighbor-AS group first (B wins
group 65100), then compares group winners on the later steps (C beats B on IGP cost): always C,
regardless of order. **always-compare-med**, set on every router, makes `MED` a total order (C's
<!-- only: srl -->
missing `MED` counts as 0, so C wins).

Neither is a cure-all. RFC 4451 §3.3 and §4.1 warn about comparing MEDs between ASes. For the
<!-- /only -->
<!-- only: frr -->
missing `MED` counts as 0, so C wins). Neither is a cure-all. RFC 4451 §3.3 and §4.1 warn about comparing MEDs between ASes. For the
<!-- /only -->
reflector case, RFC 3345 §2.3 prefers IGP metrics that keep intra-cluster links cheaper than
inter-cluster ones, calling always-compare-med "probably a bad idea".

<!-- only: srl -->
**SR Linux MED display:** In `show network-instance default protocols bgp routes ipv4 summary` on `edge1`, look at `10.255.0.2/32`. That is `edge2`'s loopback, learned through Intermediate System to Intermediate System (IS-IS), and it shows `20` in the `MED` column: its IS-IS metric. eBGP routes that arrived without a `MED` leave the column blank there, and the detail view prints `MED is -`.
<!-- /only -->
<!-- only: frr -->
**Pairwise order matters:** FRR compares paths one pair at a time, in the order they arrived. With three or more paths from two ASes, same-AS `MED` comparisons can then give different winners depending on that order. `bgp deterministic-med` makes FRR group paths by neighbor AS first, pick the best of each group by `MED`, and only then compare the group winners. The result no longer depends on arrival order. FRR's documentation also names setting `always-compare-med` on all speakers as one way to avoid MED oscillation, with the caveat that it may not give coherent results by itself.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: where MED values come from, and who honors them</summary>

**How a network sets `MED`.** A common recipe is "`MED` = my IGP cost from this border router to the
destination" (RFC 4451 §4.1 notes that speakers often derive MED from the IGP metric). If AS 65200 connects to you in two cities and the destination sits near city A, its
border router in city A advertises a low `MED` and the one in city B a high one.

If you honor it,
you carry the traffic to city A on *your* backbone and AS 65200 carries it only a short way. That
is why honoring `MED` is called cold-potato routing: it costs you backbone capacity and saves your
neighbor's.

**The catch with a metric copied from the IGP.** It publishes your internal events. If the value follows
the IGP cost, one unstable link inside your AS changes the metric, and each change goes out to your
neighbors as a new update message, for a route that is still perfectly reachable. RFC 4451 warns that this
churn can spread across several ASes, and that your routes may even be suppressed for flapping
([§3.5](https://www.rfc-editor.org/rfc/rfc4451.html#section-3.5)). It adds that many implementations avoid the problem, for example
by keeping the metric they first advertised.

**On the wire.** `MED` is attribute type 4, a 4-byte unsigned number (0 to 4,294,967,295), flagged
optional non-transitive. It travels on the eBGP session to the neighbor, may be carried across that
neighbor's iBGP, and is never passed to a third AS. A router that re-advertises the route to another
AS either sends no `MED` or a new one of its own.

**Who honors it.** Only networks that agreed to. A provider may honor a customer's `MED` as
part of the service, and between two peers it is a matter for the peering agreement (RFC 4451 §4 notes that accepting MEDs lets other networks traffic-engineer yours, which may or may not be acceptable).

A network that
doesn't want to honor it can remove or reset received `MED`s on import (RFC 3345 §2.3 lists not
accepting MEDs as one workaround). Then a neighbor can't make it carry traffic further than it would like. That is also the first line of
defense against the abuse in the Security lens: a `MED` you've overwritten can't attract anything.

**A network that did honor it.** RFC 4451 §2.2 gives the National Science Foundation Network (NSFNET)
backbone and its regional networks in the mid-1990s as an example of widespread cold-potato routing.
Of commercial networks in 2006 it says that many exchanged this metric with customers, but not with
bilateral peers.

**Towards your own customers.** Providers use `MED` in the other direction too: RFC 4451 §2.2 says many commercial networks exchange it with customers. A provider can then set it on the
routes it sends a dual-homed customer, so the customer's traffic enters the provider at the nearer
of its two links.

**A missing value changed meaning too.** Even a missing value changed meaning, because earlier versions of the specification read it as the worst possible value, not the best. RFC 4451 §3.2 reports that many operators therefore reset the metric on every route coming in, so as not to depend on each router's version.

</details>

```quiz
question: "Before Task 1, why did `edge1` pick `isp1` (MED 200) over `isp2` (MED 50) for `198.51.102.0/24`?"
choices:
  - text: "Higher MED wins"
    why: "Lowest MED wins. MED simply wasn't compared here."
  - text: "The paths come from different neighbor ASes, so MED was skipped and router ID decided"
    correct: true
    why: "RFC 4271 compares MED only between paths from the same neighbor AS. Everything else tied, so isp1's lower router ID won."
  - text: "MED isn't carried over eBGP"
    why: "MED is sent to a neighboring AS over eBGP; that's its whole purpose. It's just not passed on beyond that neighbor."
```

<!-- only: srl -->
```quiz
question: "Why turn on `always-compare-med` on both `edge1` and `edge2` rather than just `edge1`?"
choices:
  - text: "It's an OPEN capability that both ends must agree on"
    why: "It's a local best-path setting, not negotiated in OPEN. That's exactly why routers can silently disagree."
  - text: "Routers in one AS that compare differently can choose different best paths for the same prefix"
    correct: true
    why: "Best-path must follow the same rules everywhere in the AS. With mixed rules, the exit can depend on which router a packet meets. Nothing warns you, because the setting is local."
  - text: "`edge2` needs it to receive MED from `edge1`"
    why: "MED crosses iBGP whatever the setting. The setting only changes how a router compares paths."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why turn on `always-compare-med` on both `edge1` and `edge2` rather than just `edge1`?"
choices:
  - text: "It's an OPEN capability that both ends must agree on"
    why: "It's a local best-path setting, not negotiated in OPEN, and FRR applied it without any session reset. That's exactly why routers can silently disagree."
  - text: "Routers in one AS that compare differently can choose different best paths for the same prefix"
    correct: true
    why: "Best-path must follow the same rules everywhere in the AS. With mixed rules, the exit can depend on which router a packet meets. Nothing warns you, because the setting is local."
  - text: "`edge2` needs it to receive MED from `edge1`"
    why: "MED crosses iBGP whatever the setting. The setting only changes how a router compares paths."
```
<!-- /only -->

```quiz
question: "What is MED for?"
choices:
  - text: "Letting a neighbor AS say which of several links between you it would like traffic to enter by"
    correct: true
    why: "When two ASes connect in more than one place, lower MED marks the preferred entry. Honoring it is cold-potato routing."
  - text: "Ranking your own exits for your whole AS"
    why: "That's LOCAL_PREF, which you set yourself and which never leaves your AS."
  - text: "Counting how many ASes a route has crossed"
    why: "That's AS_PATH length, step 3."
```

## Summary

- MED lets a neighbor AS say which of several links between you it would like your traffic to enter by. The lowest value wins, at step 5.
- By default a router compares MED only between paths from the same neighbor AS, because two ASes may use unrelated scales.
- Honoring MED is cold-potato routing: your network carries the traffic further, to the link the neighbor prefers. Hot-potato routing is the opposite.
- MED may be passed on inside your AS over iBGP, but never to a third AS.
- A route with no MED counts as 0, the best value, unless you configure otherwise.
- Before Task 1, edge1 skipped MED and chose isp1 on Router ID. With always-compare-med it compared 50 with 200 and moved to isp2.
- The setting is local to each router, so set it the same way on every router in the AS. On edge2 it changed nothing visible here.
- MED was designed as a weak metric, because another company sets it. You can reset or ignore it on import.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| MED | Multi-Exit Discriminator: a neighbor's 32-bit hint about its preferred link; lowest wins | Concepts for this lab |
| Same-neighbor-AS guard | The default rule that MED is compared only between paths from one neighbor AS | Concepts for this lab |
| always-compare-med | The setting that compares MED across neighbor ASes too | Concepts for this lab |
| Cold-potato routing | Carrying traffic across your own network to the link the neighbor prefers | Concepts for this lab |
| Missing MED | A route without the attribute; read as 0, the best, by default | Concepts for this lab |
| Non-transitive attribute | An attribute that is never passed on beyond the next AS | Concepts for this lab |
<!-- only: srl -->
| Deterministic MED | Comparing MED inside each neighbor-AS group first, so arrival order doesn't matter | Going deeper: cross-AS MED oscillation and SR Linux MED display |
<!-- /only -->
<!-- only: frr -->
| Deterministic MED | Comparing MED inside each neighbor-AS group first, so arrival order doesn't matter | Going deeper: cross-AS MED oscillation and deterministic-med |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-best-path-med-comparison
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-best-path-med-comparison-frr
```
<!-- /only -->

## Security lens

- When `always-compare-med` is enabled, an external peer can advertise `MED 0` to attract traffic away from a competing provider whenever `LOCAL_PREF`, `AS_PATH`, and `ORIGIN` tie.
- Enabling `always-compare-med` on only some routers in an AS means they apply different comparison rules to the same paths, so their best-path choices can disagree (the lesson's reasoning). With route reflection, MED comparison is also a documented cause of persistent route oscillation (RFC 3345).
<!-- only: srl -->
- Notice it: inspect received `MED` values and `Tie Break Reason` with `show network-instance default protocols bgp routes ipv4 prefix 198.51.102.0/24 detail`.
<!-- /only -->
<!-- only: frr -->
- Notice it: inspect received `MED` values (the `Metric` column) with `show bgp ipv4 unicast`, and check `show running-config bgpd` on every border router for the same `always-compare-med` setting.
<!-- /only -->
- Stop it: strip or reset untrusted inbound `MED` on eBGP sessions, unless your peering agreement explicitly honors `MED`. Apply `always-compare-med` uniformly across every router in the AS.

## Further consideration

1. Suppose `isp1` sends `MED 50` and `isp2` sends **no `MED` attribute at all**. Per RFC 4271 §9.1.2.2(c), is a missing `MED` treated as `0` (best) or `infinity` (worst), and what does `bgp bestpath med missing-as-worst` change in FRR?
2. How does `bgp deterministic-med` fix intra-AS `MED` ordering, and why can route reflection still oscillate without a full mesh or `ADD-PATH`?

## Reference

- [RFC 1105 §3.4](https://www.rfc-editor.org/rfc/rfc1105.html#section-3.4), June 1989, [RFC 1163 §5](https://www.rfc-editor.org/rfc/rfc1163.html#section-5), June 1990, and [RFC 1654 §5.1.4](https://www.rfc-editor.org/rfc/rfc1654.html), July 1994: the 16-bit metric, the two-octet INTER-AS METRIC, and the four-octet MULTI_EXIT_DISC of BGP-4 (Introduction)
- [RFC 4451, BGP MULTI_EXIT_DISC (MED) Considerations, §3.3, §4.1](https://www.rfc-editor.org/rfc/rfc4451.html): comparing MEDs between ASes; MEDs derived from IGP metrics (Going deeper); §5, a weak metric by design (Concepts), and §3.2, the changing meaning of a missing MED (Going deeper); §2.2 and §3.5, cold-potato examples and MED churn (Going deeper), and MED exchanged with customers, not peers (Introduction)
<!-- only: srl -->
- [RFC 4271 §4.3, §5, §5.1.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.4): path attribute flags and layout; MULTI_EXIT_DISC type 4, optional non-transitive, carried to internal peers and never to other ASes; unrecognized non-transitive attributes dropped (What happened); same-neighbor-AS comparison, and a route without MED has the lowest possible value, 0 (§9.1.2.2(c))
<!-- /only -->
<!-- only: frr -->
- [RFC 4271 §4.3, §5, §5.1.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.4): path attribute flags and layout; MULTI_EXIT_DISC type 4, optional non-transitive, carried to internal peers and never to other ASes; unrecognized non-transitive attributes dropped (What happened); same-neighbor-AS comparison (§9.1.2.2(c)); path attribute flags and type codes (the figures)
<!-- /only -->
- [RFC 3345, §2.3](https://www.rfc-editor.org/rfc/rfc3345.html): persistent route oscillation caused by MED, and workarounds for it (Going deeper)
<!-- only: srl -->
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `best-path-selection always-compare-med`
<!-- /only -->
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp always-compare-med`
<!-- only: srl -->
- Live output from this lab (SR Linux 25.10, FRR 10.4): the three paths and their `Tie Break Reason` before and after, `MED is 50` on the iBGP path, edge2's `metric 200`/`metric 50` and `best (Peer Type)`, the traceroutes, and dst's blackhole routes
<!-- /only -->
<!-- only: frr -->
- [RFC 5004](https://www.rfc-editor.org/rfc/rfc5004.html): prefer the older of equal external paths
- [FRR 10.4 source, bgpd/bgp_route.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_route.c): step 12 oldest external path skipped under `compare-routerid`; missing `MED` read as 0 unless `missing-as-worst`
- [FRR 10.4 source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `deterministic-med` default on only in the `datacenter` profile
- Live output from this lab (FRR 10.4.1): the captured UPDATEs with and without `MED`, `edge1`'s iBGP UPDATE to `edge2` after the change, both routers' tables, and the `isp2` capture of `h1`'s traffic
<!-- /only -->
