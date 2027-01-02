# AS_PATH length, prepending, and ORIGIN

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol between separately run networks, each an Autonomous System (AS). Every route carries the `AS_PATH`, the list of ASes it has crossed, and each router picks one best path per prefix by walking a fixed list of rules. `bgp-ebgp-fundamentals-fsm-session` tells the protocol's full story, `bgp-primer` covers the basics, and `decision-localpref` walks the whole list.

**The problem.** In the previous lab (`decision-localpref`), `LOCAL_PREF` steered **outbound** traffic, leaving AS `65001`. It can't steer **inbound** traffic, arriving from remote networks. Border routers strip `LOCAL_PREF` before they send External Border Gateway Protocol (eBGP) updates, so outside networks never see it ([Request for Comments (RFC) 4271 §5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5)).

**A workaround for something BGP lacks.** A 1995 report on BGP-4 describes a site with a primary and a backup provider, both connected to a third network. That third network makes the real decision, and the report notes that BGP has no mechanism for telling it which provider the site prefers ([RFC 1773, Metrics](https://www.rfc-editor.org/rfc/rfc1773.html)). RFC 4271 made prepending official in 2006: its list of changes includes letting a router add its own AS more than once for inter-AS traffic engineering.

**Where it's used today.** On the Internet, widely: a 2019 count found about 60,000 of some 750,000 IPv4 routes seen prepended by at least 95% of the measurement sources (Madory, linked below; a fold in the first Part has more).

**Where this lab fits.** This is the second of four labs in the best-path series of the BGP module. It follows `decision-localpref` and moves down the list to path length (step 3) and the origin code (step 4), the steps a distant network can see. The next labs take step 5, the Multi-Exit Discriminator (`med-comparison`), and sharing traffic over tied paths (`multipath-ecmp`).

## Before you start

<!-- only: srl -->
- `bgp-best-path-decision-localpref`: the Border Gateway Protocol (BGP) decision waterfall and `LOCAL_PREF`.
<!-- /only -->
<!-- only: frr -->
- `bgp-best-path-decision-localpref-frr`: the Border Gateway Protocol (BGP) decision waterfall and `LOCAL_PREF`.
<!-- /only -->

You should know the order of the first steps: highest LOCAL_PREF (step 1), locally originated (step 2), shortest AS_PATH (step 3), then lowest BGP ORIGIN Path Attribute (ORIGIN, step 4). The first step where two paths differ decides.

## Scenario

<!-- only: srl -->
`edge1` (Nokia SR Linux) and `edge2` (FRRouting (FRR)) are the two border routers of Autonomous System (AS) 65001. After the previous lab, they steer `198.51.100.0/24` via `isp1` using `LOCAL_PREF`. `198.51.101.0/24` is still untouched. It arrives from both `isp1` (AS 65100) and `isp2` (AS 65200) with paths of equal length, so `edge1` picks `isp1` by Router ID. In this lab you make `isp1` prepend its own AS number to what it sends `edge1`, and watch `edge1` shift to `isp2`.
<!-- /only -->
<!-- only: frr -->
`edge1` and `edge2` are the two border routers of Autonomous System (AS) 65001. Both run FRRouting (FRR). After the previous lab, they steer `198.51.100.0/24` via `isp1` using `LOCAL_PREF`. `198.51.101.0/24` is still untouched. It arrives from both `isp1` (AS 65100) and `isp2` (AS 65200) with paths of equal length, so `edge1` picks `isp1` by Router ID. In this lab you make `isp1` prepend its own AS number to what it sends `edge1`, and watch `edge1` shift to `isp2`.
<!-- /only -->

| Node | Platform | Role / AS | Key link |
|---|---|---|---|
<!-- only: srl -->
| `edge1` | SR Linux | Primary border, AS 65001 | `e1-1` `10.0.1.0/31` → `isp1`, `e1-2` `10.0.2.0/31` → `isp2` |
<!-- /only -->
<!-- only: frr -->
| `edge1` | FRR | Primary border, AS 65001 | `eth1` `10.0.1.0/31` → `isp1`, `eth2` `10.0.2.0/31` → `isp2` |
<!-- /only -->
| `isp1` | FRR | Transit A, AS 65100 | `eth1` `10.0.1.1/31` → `edge1` (outbound route-map `TO-EDGE1`) |
| `isp2` | FRR | Transit B, AS 65200 | `eth1` `10.0.2.1/31` → `edge1` |

## Concepts for this lab

**The gist.** To influence how outside ASes reach your prefixes, you change something they do see and compare. Operators turn to Steps 3 and 4 of the BGP decision waterfall (RFC 4271 §9.1.2.2(a–b)):

- **`AS_PATH` length (Step 3).** `AS_PATH` is attribute type `2`, well-known mandatory. Shorter total length wins. The path is built from segments. The common one is an ordered `AS_SEQUENCE` (segment type `2`), where every AS entry counts as one hop. Route aggregation, summarizing several routes into one, can create an unordered `AS_SET` (segment type `1`), which counts as one hop in total, however many ASes it holds.
- **AS-path prepending.** On the eBGP updates it sends out of a backup link, a router repeats its **own** AS number extra times. The path then looks longer to downstream networks. Prepend only your own AS. Injecting a third party's AS makes that AS discard your prefix as a loop ([RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2)). An Internet Engineering Task Force (IETF) draft on prepending adds that non-local AS numbers can lead to route rejection or AS-path validation failures (§5, linked below), such as with Autonomous System Provider Authorization (ASPA).
<!-- only: srl -->
- **`ORIGIN` (Step 4).** The BGP ORIGIN Path Attribute (`ORIGIN`) is attribute type `1`, well-known mandatory. It records how a prefix entered BGP, and the lowest wins. **`i`** (Interior Gateway Protocol (IGP)) comes from an explicit `network` statement or SR Linux policy origination. It beats **`e`** (the legacy Exterior Gateway Protocol (EGP), RFC 904), which beats **`?`** (incomplete), from redistribution.
<!-- /only -->
<!-- only: frr -->
- **`ORIGIN` (Step 4).** The BGP ORIGIN Path Attribute (`ORIGIN`) is attribute type `1`, well-known mandatory. It records how a prefix entered BGP, and the lowest wins. **`i`** (Interior Gateway Protocol (IGP)) comes from an explicit `network` statement. It beats **`e`** (the legacy Exterior Gateway Protocol (EGP), RFC 904), which beats **`?`** (incomplete), from redistribution.
<!-- /only -->

**Two limits of prepending.** First, it is only a polite hint. `LOCAL_PREF` runs *before* `AS_PATH`, so any remote AS that sets a higher `LOCAL_PREF` on the prepended link ignores the extra hops completely. Second, excessive prepending (say, 10 copies) makes your legitimate route so long that an attacker advertising a short forged path can win over much of the Internet ([IETF draft, §3.2](https://datatracker.ietf.org/doc/draft-ietf-grow-as-path-prepending/)).

**Why it is only a hint.** BGP has no way to tell a distant network which of your providers you prefer (see the Introduction). Prepending bends an existing attribute to that purpose. The path is there to record the ASes crossed and to catch loops, and its length happens to be compared. That explains the limits above, by the lesson's own reasoning: the extra copies carry no meaning of their own, so nobody has to honor them.

**The origin code can be overwritten.** RFC 4271 §5.1.1 says that only the router originating the information should set the code, but the attribute is still a knob: on 198.51.103.0/24, a route-map on the first provider overwrites it with incomplete.

<!-- only: srl -->
**Where to read the decision.** SR Linux's `show network-instance default protocols bgp routes ipv4 prefix <prefix> detail` prints each path's `Path`: the `ORIGIN` code, then the `AS_PATH`. Every path that lost also prints a `Tie Break Reason`, the step where it dropped out. `198.51.103.0/24` already shows Step 4 at work: its losing path prints `Tie Break Reason : origin` (`i` beating `?`). For the full decision waterfall, see `bgp-reading-ibgp-and-best-path`.
<!-- /only -->
<!-- only: frr -->
**Where to read the decision.** In FRR's `show bgp ipv4 unicast <prefix>`, each path starts with its `AS_PATH` on a line of its own. The next line shows `Origin IGP` or `Origin incomplete`. The winner's `best (<reason>)` names the step that decided its **last** pairwise comparison. That isn't always the step where a given loser fell out (the previous lab explains why). So read the attributes as well as the label. For the full decision waterfall, see `bgp-reading-ibgp-and-best-path`.
<!-- /only -->

## Influencing inbound traffic with `AS_PATH` prepending

`LOCAL_PREF` can't reach outside your AS, so to nudge **inbound** traffic away from a backup link you make that path look farther away. You **prepend**: repeat your own AS number extra times on outbound eBGP updates. Remote networks see a longer `AS_PATH` and prefer the shorter alternative at **Step 3** (RFC 4271 §9.1.2.2(a)).

For example, `isp1` normally advertises `198.51.101.0/24` with path `[65100, 65300]` (length 2). If `isp1` prepends `65100 65100`, `edge1` receives `[65100, 65100, 65100, 65300]` (length 4) and switches to `isp2`'s `[65200, 65300]` (length 2).

Step through how the extra hops change `edge1`'s choice:

<!-- only: srl -->
```show
title: Prepending makes isp1's path look longer
text: Simulated. 198.51.101.0/24 before and after isp1 prepends 65100 twice.
tables:
  "edge1: 198.51.101.0/24":
    columns: [via, AS_PATH, length, result]
    rows:
      - [isp1, "65100 65300", "2", best]
      - [isp2, "65200 65300", "2", "-"]
simulate:
  - caption: Both paths tie on LOCAL_PREF and length, and isp1 wins further down the list. edge1 sends traffic through isp1.
    ports: {edge1:e1-1: {text: best, tone: ok}}
  - caption: isp1's export policy prepends 65100 twice. edge1 receives an UPDATE with AS_PATH 65100 65100 65100 65300, length 4.
    send: [{from: isp1, to: edge1, label: "65100 65100 65100 65300", color: "#2b8a3e"}]
    tables: {"edge1: 198.51.101.0/24": {set: [[isp1, "65100 ×3 65300", "4", "-"]]}}
  - caption: LOCAL_PREF still ties, so step 3 decides. Length 2 beats length 4, and isp2 wins.
    ports: {edge1:e1-1: {text: "lost: length", tone: muted}, edge1:e1-2: {text: best, tone: ok}}
    tables: {"edge1: 198.51.101.0/24": {set: [[isp1, "65100 ×3 65300", "4", "lost: as-path-length"], [isp2, "65200 65300", "2", best]]}}
  - caption: edge1 tells edge2 about its new best path over iBGP, and traffic for 198.51.101.0/24 now leaves through isp2.
    send:
      - {from: edge1, to: edge2, label: "iBGP: best via isp2", color: "#1c7ed6"}
      - {path: [h1, edge1, isp2, dst], label: "dst 198.51.101.1", color: "#e8590c", at: 0.8}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Prepending makes isp1's path look longer
text: Simulated. 198.51.101.0/24 before and after isp1 prepends 65100 twice.
tables:
  "edge1: 198.51.101.0/24":
    columns: [via, AS_PATH, length, result]
    rows:
      - [isp1, "65100 65300", "2", best]
      - [isp2, "65200 65300", "2", "-"]
simulate:
  - caption: Both eBGP paths tie on LOCAL_PREF, length, ORIGIN and MED, and isp1 wins on router ID. edge1 sends traffic through isp1.
    ports: {edge1:eth1: {text: best, tone: ok}}
  - caption: isp1's export policy prepends 65100 twice. edge1 receives an UPDATE with AS_PATH 65100 65100 65100 65300, length 4.
    send: [{from: isp1, to: edge1, label: "65100 65100 65100 65300", color: "#2b8a3e"}]
    tables: {"edge1: 198.51.101.0/24": {set: [[isp1, "65100 ×3 65300", "4", "-"]]}}
  - caption: LOCAL_PREF still ties, so step 3 decides. Length 2 beats length 4, and isp2 wins.
    ports: {edge1:eth1: {text: "lost: length", tone: muted}, edge1:eth2: {text: best, tone: ok}}
    tables: {"edge1: 198.51.101.0/24": {set: [[isp1, "65100 ×3 65300", "4", "lost: AS_PATH length"], [isp2, "65200 65300", "2", best]]}}
  - caption: edge1 tells edge2 about its new best path over iBGP, and traffic for 198.51.101.0/24 now leaves through isp2.
    send:
      - {from: edge1, to: edge2, label: "iBGP: best via isp2", color: "#1c7ed6"}
      - {path: [h1, edge1, isp2, dst], label: "dst 198.51.101.1", color: "#e8590c", at: 0.8}
```
<!-- /only -->

Remember the first limit from Concepts: a remote AS that raises `LOCAL_PREF` on the prepended path ignores the extra hops. The card below shows that as a what-if. And repeat only your **own** AS number: someone else's AS can trigger false loop detection, or fail AS-path validation built on the Resource Public Key Infrastructure (RPKI), the system of signed records about who may announce which prefixes.

<!-- only: srl -->
```show
title: LOCAL_PREF beats any amount of prepending
text: Simulated. A what-if, not this lab's configuration. edge1's policy gives isp1 LOCAL_PREF 200 for 198.51.101.0/24.
tables:
  "edge1: 198.51.101.0/24":
    columns: [via, LocPrf, length, result]
    rows:
      - [isp1, "200", "4 (prepended)", "-"]
      - [isp2, "100", "2", "-"]
simulate:
  - caption: isp1 prepends to push traffic away, and edge1 receives the long path.
    send: [{from: isp1, to: edge1, label: "65100 65100 65100 65300", color: "#2b8a3e"}]
  - caption: But edge1 compares LOCAL_PREF first. 200 beats 100, so isp1 still wins and the path length is never compared.
    ports: {edge1:e1-1: {text: "best: LP 200", tone: ok}}
    tables: {"edge1: 198.51.101.0/24": {set: [[isp1, "200", "4 (prepended)", best], [isp2, "100", "2", "lost: LP"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: LOCAL_PREF beats any amount of prepending
text: Simulated. A what-if, not this lab's configuration. edge1's policy gives isp1 LOCAL_PREF 200 for 198.51.101.0/24.
tables:
  "edge1: 198.51.101.0/24":
    columns: [via, LocPrf, length, result]
    rows:
      - [isp1, "200", "4 (prepended)", "-"]
      - [isp2, "100", "2", "-"]
simulate:
  - caption: isp1 prepends to push traffic away, and edge1 receives the long path.
    send: [{from: isp1, to: edge1, label: "65100 65100 65100 65300", color: "#2b8a3e"}]
  - caption: But edge1 compares LOCAL_PREF first. 200 beats 100, so isp1 still wins and the path length is never compared.
    ports: {edge1:eth1: {text: "best: LP 200", tone: ok}}
    tables: {"edge1: 198.51.101.0/24": {set: [[isp1, "200", "4 (prepended)", best], [isp2, "100", "2", "lost: LP"]]}}
```
<!-- /only -->

<!-- only: srl -->
**Predict:** The first card showed `isp1`'s prepended path losing at Step 3, AS_PATH length. `edge1` also holds a third path for `198.51.101.0/24`: `edge2`'s Internal Border Gateway Protocol (iBGP) copy, via `isp2`. Once `isp1` is out, will that copy win, and what `Tie Break Reason` will SR Linux print on it?
<!-- /only -->
<!-- only: frr -->
Before you change anything, look at `198.51.101.0/24` on `edge1`:

```on:edge1
show bgp ipv4 unicast 198.51.101.0/24
```

```vendors
ios-xe:
  cmd: show ip bgp 198.51.101.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 198.51.101.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp routes 198.51.101.0/24 detail
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```

```text
  65100 65300
    10.0.1.1 from 10.0.1.1 (10.255.0.3)
      Origin IGP, valid, external, best (Router ID)
  65200 65300
    10.0.2.1 from 10.0.2.1 (10.255.0.4)
      Origin IGP, valid, external
  65200 65300
    10.255.0.2 (metric 20) from 10.255.0.2 (10.255.0.2)
      Origin IGP, localpref 100, valid, internal
```

Both eBGP paths are two ASes long, with `ORIGIN` IGP and no `MED`. So they tie all the way down to Router ID (Step 9b), and `isp1` (`10.255.0.3`) beats `isp2` (`10.255.0.4`).

**Predict:** The first card showed `isp1`'s prepended path losing at Step 3, AS_PATH length. After Task 1, which reason will FRR print in the winner's `best (...)` label for `198.51.101.0/24`? Remember that `edge1` holds three paths, not two.
<!-- /only -->

**Task 1.** On `isp1` (FRR), match `198.51.101.0/24` in `TO-EDGE1` (sequence `15`) and prepend `65100 65100` so `edge1` receives `[65100, 65100, 65100, 65300]`:

```on:isp1
configure terminal
ip prefix-list PFX-PREPEND seq 10 permit 198.51.101.0/24
route-map TO-EDGE1 permit 15
 match ip address prefix-list PFX-PREPEND
 set as-path prepend 65100 65100
exit
end
```

<!-- only: srl -->
```vendors
junos:
  cmd: |
    set policy-options policy-statement to-edge1 term 1 from route-filter 198.51.101.0/24 exact
    set policy-options policy-statement to-edge1 term 1 then as-path-prepend "65100 65100"
    set policy-options policy-statement to-edge1 term 1 then accept
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/example/routing-policy-security-routing-policy-to-prepend-to-as-path-configuring.html
sros:
  cmd: |
    /configure policy-options prefix-list "pfx-prepend" prefix 198.51.101.0/24 type exact
    /configure policy-options policy-statement "to-edge1" entry 15 from prefix-list ["pfx-prepend"]
    /configure policy-options policy-statement "to-edge1" entry 15 action action-type accept
    /configure policy-options policy-statement "to-edge1" entry 15 action as-path-prepend as-path 65100
    /configure policy-options policy-statement "to-edge1" entry 15 action as-path-prepend repeat 2
  doc: https://documentation.nokia.com/sr/26-7/7750-sr/books/md-cli-command-reference/policy-options-policy-options_0.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    route-map TO-EDGE1 permit 15
     # match 198.51.101.0/24 here, as in the FRR config
     set as-path prepend 65100 65100
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-external-sp-0.html
junos:
  cmd: |
    # PFX-PREPEND: a policy-options prefix-list holding 198.51.101.0/24
    set policy-options policy-statement TO-EDGE1 term prepend from prefix-list PFX-PREPEND
    set policy-options policy-statement TO-EDGE1 term prepend then as-path-prepend "65100 65100"
    set policy-options policy-statement TO-EDGE1 term prepend then accept
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/policy-configuring-actions-in-routing-policy-terms.html
```
<!-- /only -->

<!-- only: srl -->
Inspect `198.51.101.0/24` (and compare with `198.51.103.0/24`, where `ORIGIN` broke the tie) on `edge1`:
<!-- /only -->
<!-- only: frr -->
Inspect `198.51.101.0/24` (and compare with `198.51.103.0/24`, where `ORIGIN` broke the tie) on `edge1`, along with the routing-table entry:
<!-- /only -->

<!-- only: srl -->
```on:edge1
show network-instance default protocols bgp routes ipv4 prefix 198.51.101.0/24 detail
show network-instance default protocols bgp routes ipv4 prefix 198.51.103.0/24 detail
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
show bgp ipv4 unicast 198.51.101.0/24
show bgp ipv4 unicast 198.51.103.0/24
show ip route 198.51.101.0/24
```
<!-- /only -->

<!-- only: srl -->
On `198.51.101.0/24`, `Path 1` (`10.0.1.1`, `isp1`) now shows `Path : i [65100, 65100, 65100, 65300]` with `Tie Break Reason : as-path-length`. `Path 2` (`10.0.2.1`, `isp2`) becomes `<Best,Valid,Used,>`:
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp 198.51.101.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 198.51.101.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp routes 198.51.101.0/24 detail
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```
<!-- /only -->

<!-- only: srl -->
```text
  Path 1: <Valid,>
    Route source      : neighbor 10.0.1.1
    BGP next-hop      : 10.0.1.1
    Path              :  i [65100, 65100, 65100, 65300]
    Tie Break Reason  : as-path-length
  Path 2: <Best,Valid,Used,>
    Route source      : neighbor 10.0.2.1
    BGP next-hop      : 10.0.2.1
    Path              :  i [65200, 65300]
    Tie Break Reason  : none
```
<!-- /only -->
<!-- only: frr -->
On `198.51.101.0/24`, `isp1`'s path now carries the four-AS path and has dropped to the bottom of the list. `isp2` (`10.0.2.1`) is best:
<!-- /only -->

<!-- only: srl -->
How to read SR Linux's `detail` block:
<!-- /only -->
<!-- only: frr -->
```text
  65200 65300
    10.0.2.1 from 10.0.2.1 (10.255.0.4)
      Origin IGP, valid, external, best (Peer Type)
  65200 65300
    10.255.0.2 (metric 20) from 10.255.0.2 (10.255.0.2)
      Origin IGP, localpref 100, valid, internal
  65100 65100 65100 65300
    10.0.1.1 from 10.0.1.1 (10.255.0.3)
      Origin IGP, valid, external
```
<!-- /only -->

<!-- only: srl -->
- `<Best,Valid,Used,>` means `Path 2` passed validation, won best-path selection, and is programmed into the Forwarding Information Base (FIB).
- `Route source` identifies the advertising peer.
- `Path` displays the `ORIGIN` code (`i`), followed by the `AS_PATH` sequence.
- `Tie Break Reason : as-path-length` on `Path 1` names the exact waterfall step where `isp1` lost. The winner shows `none`.
<!-- /only -->
<!-- only: frr -->
```text
Routing entry for 198.51.101.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.0.2.1, via eth2, weight 1
```

Why `best (Peer Type)` and not "AS path"? FRR compared `isp2` with `isp1` first, and `isp2` won on `AS_PATH` length (`2 < 4`). Then it compared the winner with `edge2`'s Internal Border Gateway Protocol (iBGP) copy, which has the same `AS_PATH`, and `isp2` won that duel at Step 6 (`eBGP > iBGP`).

The label reports that last duel. The `AS_PATH` lines are the evidence that Step 3 decided `isp1`'s fate. The routing table confirms the move: traffic for `198.51.101.0/24` now leaves on `eth2` toward `isp2`.
<!-- /only -->

Step through the UPDATE that caused the change, and where the traffic goes now:

<!-- only: srl -->
```show
title: AS_PATH prepending on isp1 shifts edge1's best path for 198.51.101.0/24 to isp2
text: After Task 1 prepends 65100 twice on isp1, edge1 sees length 4 from isp1 vs length 2 from isp2 and switches to isp2.
live: {link: "edge1:e1-1", filter: "tcp port 179", match: UPDATE, label: "UPDATE (prepended AS_PATH)", color: "#2b8a3e"}
tables:
  "edge1: 198.51.101.0/24":
    columns: [via, AS_PATH, length, result]
    rows:
      - [isp1 10.0.1.1, 65100 65300, "2", best]
      - [isp2 10.0.2.1, 65200 65300, "2", "-"]
simulate:
  - caption: isp1's outbound route-map now prepends its own AS twice, so it sends a fresh UPDATE for 198.51.101.0/24 with AS_PATH 65100 65100 65100 65300.
    send:
      - {from: isp1, to: edge1, label: "UPDATE [65100 65100 65100 65300]", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.101.0/24, AS_PATH: 65100 65100 65100 65300, NEXT_HOP: 10.0.1.1}, new: [AS_PATH], tag: [AS_PATH]}
    tables: {"edge1: 198.51.101.0/24": {set: [[isp1 10.0.1.1, 65100 65100 65100 65300, "4", "-"]]}}
  - caption: edge1 reruns best-path. LOCAL_PREF ties at 100, so step 3 decides. isp2's length 2 beats isp1's 4, and isp2 becomes best.
    tables: {"edge1: 198.51.101.0/24": {set: [[isp1 10.0.1.1, 65100 65100 65100 65300, "4", "lost: AS_PATH"], [isp2 10.0.2.1, 65200 65300, "2", best]]}}
    ports: {edge1:e1-2: {text: "best: len 2", tone: ok}, edge1:e1-1: {text: "len 4", tone: muted}}
  - caption: AS 65001's traffic with a destination address in 198.51.101.0/24 now leaves edge1 out of egress interface e1-2 to isp2, which is what isp1 wanted. AS 65300 still receives it, through the other provider.
    send:
      - {path: [h1, edge1, isp2, dst], label: "dst 198.51.101.0", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 198.51.101.0}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: AS_PATH prepending on isp1 shifts edge1's best path for 198.51.101.0/24 to isp2
text: After Task 1 prepends 65100 twice on isp1, edge1 sees length 4 from isp1 vs length 2 from isp2 and switches to isp2.
live: {link: "edge1:eth1", filter: "tcp port 179", match: UPDATE, label: "UPDATE (prepended AS_PATH)", color: "#2b8a3e"}
tables:
  "edge1: 198.51.101.0/24":
    columns: [via, AS_PATH, length, result]
    rows:
      - [isp1 10.0.1.1, 65100 65300, "2", best]
      - [isp2 10.0.2.1, 65200 65300, "2", "-"]
simulate:
  - caption: isp1's outbound route-map now prepends its own AS twice, so it sends a fresh UPDATE for 198.51.101.0/24 with AS_PATH 65100 65100 65100 65300.
    send:
      - {from: isp1, to: edge1, label: "UPDATE [65100 65100 65100 65300]", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.101.0/24, AS_PATH: 65100 65100 65100 65300, NEXT_HOP: 10.0.1.1}, new: [AS_PATH], tag: [AS_PATH]}
    tables: {"edge1: 198.51.101.0/24": {set: [[isp1 10.0.1.1, 65100 65100 65100 65300, "4", "-"]]}}
  - caption: edge1 reruns best-path. LOCAL_PREF ties at 100, so step 3 decides. isp2's length 2 beats isp1's 4, and isp2 becomes best.
    tables: {"edge1: 198.51.101.0/24": {set: [[isp1 10.0.1.1, 65100 65100 65100 65300, "4", "lost: AS_PATH"], [isp2 10.0.2.1, 65200 65300, "2", best]]}}
    ports: {edge1:eth2: {text: "best: len 2", tone: ok}, edge1:eth1: {text: "len 4", tone: muted}}
  - caption: AS 65001's traffic with a destination address in 198.51.101.0/24 now leaves edge1 out of egress interface eth2 to isp2, which is what isp1 wanted. AS 65300 still receives it, through the other provider.
    send:
      - {path: [h1, edge1, isp2, dst], label: "dst 198.51.101.0", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 198.51.101.0}}
```
<!-- /only -->

<!-- only: srl -->
### Measured: the UPDATE, the timing, and the three paths
<!-- /only -->
<!-- only: frr -->
`198.51.103.0/24` shows the same pattern one step lower. All three paths are two ASes long. But `isp1`'s says `Origin incomplete` (its `TO-EDGE1` route-map sets `origin incomplete`), while `isp2`'s says `Origin IGP`. So Step 4 knocked `isp1` out:
<!-- /only -->

<!-- only: srl -->
In this lab's run (Dec 2026), before Task 1, `edge1` held **three** paths for `198.51.101.0/24`, not two. Each `Tie Break Reason` names the step where that path lost:
<!-- /only -->
<!-- only: frr -->
```text
  65200 65300
    10.0.2.1 from 10.0.2.1 (10.255.0.4)
      Origin IGP, valid, external, best (Peer Type)
  65200 65300
    10.255.0.2 (metric 20) from 10.255.0.2 (10.255.0.2)
      Origin IGP, localpref 100, valid, internal
  65100 65300
    10.0.1.1 from 10.0.1.1 (10.255.0.3)
      Origin incomplete, valid, external
```
<!-- /only -->

<!-- only: srl -->
| Path | `Path` | `Tie Break Reason` | Step that decided |
|---|---|---|---|
| `isp1` `10.0.1.1` | `i [65100, 65300]` | `none` (best) | |
| `isp2` `10.0.2.1` | `i [65200, 65300]` | `peer-router-id` | Step 9b, RFC 4271 §9.1.2.2(f): lowest Router ID (the RFC says BGP Identifier). `isp1`'s is `10.255.0.3`, `isp2`'s `10.255.0.4` |
| `edge2` `10.255.0.2` (iBGP) | `i [65200, 65300]` | `ebgp-route` | Step 6, §9.1.2.2(d): a path learned over eBGP beats one learned over iBGP |

`traceroute -n -q1 -w1 -m5 198.51.101.1` from `h1` went `192.168.1.1` (`edge1`), then `10.0.1.1` (`isp1`), then stars. `dst` routes the `/24` to a blackhole, so nothing answers beyond the provider.

**The UPDATE.** FRR did not send anything the moment Task 1's route-map changed. The first BGP message left `isp1` exactly **5.0 s** after the command: FRR waits `bgp route-map delay-timer` seconds (default 5, `RMAP_DEFAULT_UPDATE_TIMER` in `bgpd.h`) before it processes a route-map change.
<!-- /only -->
<!-- only: frr -->
**The UPDATE, measured.** `isp1` is the same FRR router, with the same Task 1, in both versions of this lab. So this capture from the SR Linux version's run (Dec 2026) shows what `isp1` sends here too. FRR did not send anything the moment Task 1's route-map changed. The first BGP message left `isp1` exactly **5.0 s** after the command: FRR waits `bgp route-map delay-timer` seconds (default 5, `RMAP_DEFAULT_UPDATE_TIMER` in `bgpd.h`) before it processes a route-map change.
<!-- /only -->

FRR's help text says only that it is the time to wait before processing route-map changes. Batching several edits is the lesson's reading of the purpose.

After the wait, FRR re-sent its whole table to `edge1`. That was five UPDATE messages, one per group of prefixes sharing the same attributes, packed into one 279-byte Transmission Control Protocol (TCP) segment. The one for `198.51.101.0/24`:

```text
Update Message (2), length: 60
  Origin (1), length: 1, Flags [T]: IGP
  AS Path (2), length: 18, Flags [TE]: 65100 65100 65100 65300
    0x0000:  0204 0000 fe4c 0000 fe4c 0000 fe4c 0000
    0x0010:  ff14
  Next Hop (3), length: 4, Flags [T]: 10.0.1.1
  Updated routes:
    198.51.101.0/24
```

```figure
type: header
title: "The AS_PATH attribute isp1 sent for 198.51.101.0/24 after Task 1 (22 bytes)"
fields:
  - {name: Attr Flags, bits: 8, value: "0x50", about: "Transitive + Extended Length"}
  - {name: Attr Type, bits: 8, value: 2, about: "AS_PATH"}
  - {name: Attr Length, bits: 16, value: 18, about: "Two bytes because Extended Length is set"}
  - {name: Segment Type, bits: 8, value: 2, about: "AS_SEQUENCE"}
  - {name: Segment Length, bits: 8, value: 4, highlight: true, about: "Number of ASNs, not bytes"}
  - {name: ASN 1, bits: 32, value: 65100, highlight: true, about: "0x0000fe4c, prepended"}
  - {name: ASN 2, bits: 32, value: 65100, highlight: true, about: "prepended"}
  - {name: ASN 3, bits: 32, value: 65100, about: "isp1's normal eBGP hop"}
  - {name: ASN 4, bits: 32, value: 65300, about: "0x0000ff14, the origin AS"}
```

Each AS number takes 4 bytes, even though `65100` would fit in 2. Both ends advertised four-octet AS support, and between two such speakers every AS_PATH entry is four octets (RFC 6793 §3).

Before Task 1 the same attribute was `0202 0000 fe4c 0000 ff14`, 10 bytes. So each prepend adds 4 bytes to every UPDATE that carries the route. The whole message grew from 52 to 60 bytes: the 19-byte header, 2 + 2 length fields, 33 bytes of attributes and 4 bytes of prefix (`18 c6 33 65`: length 24, then `198.51.101`).

<!-- only: srl -->
**AS loop detection, live.** The same burst carried `192.168.1.0/24` with AS_PATH `65100 65001`: `isp1` advertised `edge1`'s own prefix straight back to it. `edge1` listed it under `received-routes` without the `*` valid flag (`6 received BGP routes : 3 used 5 valid`). Its own AS `65001` is in the path, and RFC 4271 §9.1.2 excludes such a route from selection. That is exactly what happens to a route if you prepend somebody else's AS: that AS discards it.

Step through the UPDATE as the capture decoded it, next to what `edge1` made of it:

```show
title: Three copies of 65100 in the UPDATE, and the step that decided
text: isp1's prepended UPDATE as tcpdump decoded it, and edge1's route detail after Task 1.
simplifies: One of the five UPDATEs in isp1's burst; the hex dump, the next-hop lines and edge2's iBGP path are cut.
scene:
  - {type: terminal, id: cap, host: "capture on isp1–edge1", prompt: "$", from: "bgp-best-path-as-path-prepending, tcpdump -vv after Task 1 (this README)"}
  - {type: terminal, id: edge1, host: "edge1 (SR Linux 25.10.1)", prompt: "A:edge1#", from: "bgp-best-path-as-path-prepending, route detail after Task 1 (this README)"}
simulate:
  - caption: "5 s after Task 1, isp1 re-sends its routes. The UPDATE for 198.51.101.0/24 now carries AS 65100 three times: once for the normal hop, twice prepended."
    run:
      cap:
        cmd: tcpdump -vv tcp port 179
        out: |
          Update Message (2), length: 60
            Origin (1), length: 1, Flags [T]: IGP
            AS Path (2), length: 18, Flags [TE]: 65100 65100 65100 65300
            Next Hop (3), length: 4, Flags [T]: 10.0.1.1
            Updated routes:
              198.51.101.0/24
        hl: {"65100 65100 65100 65300": warn}
  - caption: "edge1 compares path lengths at step 3: 4 ASes through isp1, 2 through isp2. isp1's path loses at as-path-length, and isp2's becomes best."
    run:
      edge1:
        cmd: show network-instance default protocols bgp routes ipv4 prefix 198.51.101.0/24 detail
        out: |
          Path 1: <Valid,>
            Route source      : neighbor 10.0.1.1
            Path              :  i [65100, 65100, 65100, 65300]
            Tie Break Reason  : as-path-length
          Path 2: <Best,Valid,Used,>
            Route source      : neighbor 10.0.2.1
            Path              :  i [65200, 65300]
            Tie Break Reason  : none
        hl: {"as-path-length": bad, "Path 2: <Best,Valid,Used,>": ok}
```

**After.** `edge1`'s detail showed `isp1`'s path `<Valid,>` with `Tie Break Reason : as-path-length`, and `isp2`'s `<Best,Valid,Used,>`. `edge2`'s iBGP path was still losing, on `ebgp-route`.

The route table entry for `198.51.101.0/24` moved to `ethernet-1/2.0`, resolved through `10.0.2.0/31`, and the traceroute's second hop became `10.0.2.1` (`isp2`).

About 4 s after `isp1`'s UPDATE, `edge2`'s copy from `edge1` (`show bgp ipv4 unicast 198.51.101.0/24`) changed to `65200 65300`. `edge2` itself was unaffected: it already preferred its own eBGP path from `isp2` (`best (Peer Type)`).

<!-- /only -->
### What happened

<!-- only: srl -->
`isp1` sent an incremental eBGP `UPDATE` carrying the 4-hop `AS_PATH` (`65100` once normally, twice prepended, plus `65300`). `edge1` re-ran best-path selection and saw length `2 < 4` at Step 3. It demoted `isp1` (`Tie Break Reason : as-path-length`), promoted `isp2`, and replaced its iBGP advertisement to `edge2`.
<!-- /only -->
<!-- only: frr -->
`isp1` sent an incremental eBGP `UPDATE` carrying the 4-hop `AS_PATH` (`65100` once normally, twice prepended, plus `65300`). `edge1` re-ran best-path selection and saw length `2 < 4` at Step 3. It demoted `isp1`, promoted `isp2`, and replaced its iBGP advertisement to `edge2`.
<!-- /only -->

Meanwhile on `198.51.103.0/24`, both paths had length `2`, so Step 4 (`ORIGIN`) picked `isp2`'s IGP (`i`) over `isp1`'s incomplete (`?`). Legacy EGP (`e`) sits in between.

<details class="deeper"><summary>Going deeper: how AS_PATH length is really counted</summary>

"Length" means the number of AS entries a router counts, which isn't always the number it prints:

| Segment | Written as | Counts as | Where it comes from |
|---|---|---|---|
| `AS_SEQUENCE` (type 2) | `65100 65100 65300` | one per entry: 3 | every normal eBGP hop and every prepend |
| `AS_SET` (type 1) | `{65300,65400}` | 1 in total | aggregation of routes from different paths (RFC 4271 §9.2.2.2) |
| `AS_CONFED_SEQUENCE` / `AS_CONFED_SET` | `(65010 65020)` | 0 | hops between sub-ASes of a confederation ([RFC 5065 §5.3](https://www.rfc-editor.org/rfc/rfc5065.html#section-5.3)) |

So `65100 {65300,65400}` has length 2. Each segment holds at most 255 AS numbers; a longer path is
encoded as several segments. Prepends are ordinary `AS_SEQUENCE` entries: once sent, nothing in
the message says which copies were "real".

**Sets are being retired.** Since May 2025, a BGP speaker must not advertise a path that contains a set,
plain or confederation, and must treat one it receives as withdrawn, unless its operator explicitly configures
otherwise ([RFC 9774 §3](https://www.rfc-editor.org/rfc/rfc9774.html#section-3)). The reason is security. A set is unordered, so it
blurs which AS originated the route, and that is the question RPKI origin validation has to answer.
The counting rule in the table still matters on routers that follow the older specification.

**Which `ORIGIN` an aggregate gets.** When a router summarizes several routes into one, the
aggregate's `ORIGIN` is the worst of its parts: incomplete if any component is incomplete, else EGP
if any is EGP, else IGP. A single redistributed component can therefore make an aggregate lose at
step 4 everywhere.

**Why the origin code ranks at all.** BGP grew up next to the older EGP and had to carry routes learned from it. The 1990 guide to using BGP reasoned that a path BGP has carried all the way is generally better than one partly learned through EGP or some other means ([RFC 1164 §4.1](https://www.rfc-editor.org/rfc/rfc1164.html#section-4.1)). The order of the three codes (IGP, then EGP, then incomplete) fits that view. The RFCs don't say it was the reason.

**Knobs that change the count.** Some networks tell their routers to skip the length step entirely
(FRR: `bgp bestpath as-path ignore`), for example in a network where every path has the same length anyway (the lesson's example; FRR's documentation doesn't say when to use it). At an Internet border it would throw away BGP's main distance signal.

</details>

<details class="deeper"><summary>Going deeper: prepending on the real Internet</summary>

**It works less well than it looks.** Prepending only changes the `AS_PATH`-length step of
best-path selection. A neighbor may prefer customer routes unconditionally, and then prepending does nothing there ([IETF draft, §5](https://datatracker.ietf.org/doc/draft-ietf-grow-as-path-prepending/)). Gao and Rexford describe the usual policy: prefer a route through a customer over one through a peer or provider ([paper, §V](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf)). That preference is set with `LOCAL_PREF`, long before path length is compared. By the lesson's own reasoning, only networks where both your paths arrive with the same relationship react at all.

**Long prepends are a security risk.** A route prepended ten times is easy to beat. Someone may
announce your prefix with a short forged path: a hijack that keeps your AS as the origin, so origin
validation still passes. They win over large parts of the Internet, because their path is now
shorter than your real one. The draft also notes that long AS paths increase memory use on BGP speakers (§3.3).

**Prepending to everyone does nothing useful.** Prepending works by making one path longer than another.
If every provider gets the same extra copies, the difference is gone and only the risk is left.

In
2019 Doug Madory counted about 60,000 of some 750,000 IPv4 routes that were seen prepended by at least
95% of his measurement sources ([blog of the Asia Pacific Network Information Centre (APNIC), 2019](https://blog.apnic.net/2019/07/15/excessive-bgp-as-path-prepending-is-a-self-inflicted-vulnerability/)).

An Internet Engineering Task Force (IETF) draft he co-wrote gives this advice: check that the neighbor
will honor it, prepend only your own AS, expect little benefit beyond five copies, and don't prepend if the AS is single-homed. The draft expired in October 2026 without becoming an RFC. A check of the IETF datatracker on 27 December 2026 found no successor draft, so read it as experienced advice, not as a standard.

**Better tools for inbound control**, in rough order of preference:

1. **Provider communities.** Transit providers can publish communities such as "set my
   `LOCAL_PREF` for this route to 80" or "prepend only towards this peer". That acts inside the
   provider's network, at the step that actually decides, rather than hoping distant networks compare lengths. [RFC 8195 §4](https://www.rfc-editor.org/rfc/rfc8195.html#section-4) shows examples.
2. **Selective prepending.** Prepend only towards the neighbors whose choice you need to change.
3. **More-specific prefixes.** Announcing a `/24` on the primary link and only the covering `/23` on
   the backup works everywhere, because longest-prefix match beats any BGP attribute. It also adds
   routes to every table in the world, so use it sparingly.

</details>

```quiz
question: "`isp1` prepended `65100 65100`. Who decides whether that moves traffic?"
choices:
  - text: "`isp1`: prepending forces neighbors to use another path"
    why: "Prepending only changes an attribute others see. Each receiving AS still runs its own best-path, with LOCAL_PREF first."
  - text: "`edge1` (AS 65001): it moves only if its own earlier steps tie"
    correct: true
    why: "Here LOCAL_PREF tied, so step 3, AS_PATH length, decided in favor of `isp2`. A LOCAL_PREF policy on `edge1` would have overridden it."
  - text: "`dst` (AS 65300), the origin of the prefix"
    why: "The origin AS has no say in how `isp1` or `edge1` treat the route on the way."
```

```quiz
question: "Why should `isp1` prepend its own AS number, 65100, rather than some other AS's number?"
choices:
  - text: "An AS that saw its own number in the path would reject the route as a loop, and the path would falsely claim to cross that AS"
    correct: true
    why: "Adding another network's ASN makes that network drop the route as an AS loop, and can fail AS-path validation. (Origin validation looks only at the origin AS.)"
  - text: "Routers only count the prepender's own ASN when measuring length"
    why: "Every entry in AS_PATH counts toward length. The danger is in what a foreign number means."
  - text: "Only the origin AS may appear more than once"
    why: "Any AS may prepend itself several times; that's exactly what `isp1` did here."
```

<!-- only: srl -->
```quiz
question: "On `198.51.101.0/24`, SR Linux shows `Tie Break Reason : as-path-length` on `isp1`'s path. What does that tell you?"
choices:
  - text: "isp1's path lost to the winner at step 3, AS_PATH length"
    correct: true
    why: "SR Linux names the step at which a path lost. Steps 1 and 2 tied, so the length difference decided."
  - text: "The two paths tied all the way to the AS_PATH tie-breaker"
    why: "There's no separate tie-breaker for AS_PATH; the reason names where the losing path dropped out."
  - text: "isp1's path was rejected for a malformed AS_PATH"
    why: "The path is still `Valid`. It's a candidate that lost, not one that was refused."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After Task 1, `isp2`'s path for `198.51.101.0/24` says `best (Peer Type)`, not AS path. Why?"
choices:
  - text: "FRR compares paths in pairs and labels the last duel: `isp2` beat `isp1` on AS_PATH length, then beat `edge2`'s iBGP copy on peer type"
    correct: true
    why: "The label names the step that decided the final comparison. The prepended `isp1` path had already lost on length."
  - text: "AS_PATH length isn't a best-path step in FRR"
    why: "It is, step 3. It's just not the step that decided the last comparison here."
  - text: "`isp2` was chosen because it's an eBGP peer, whatever the path lengths"
    why: "Peer type comes after AS_PATH length. Had `isp2`'s path been longer, it would have lost before peer type mattered."
```
<!-- /only -->

## Summary

- LOCAL_PREF never leaves your AS, so it can't steer inbound traffic. To influence other networks you change something they see, such as the length of AS_PATH.
- Prepending means adding your own AS number extra times. The path looks longer, and a network that compares lengths at step 3 prefers the shorter one.
- It is a hint. A network that sets LOCAL_PREF on the longer path never compares the length.
- Prepend only your own AS. Another network's number makes that network drop the route as a loop.
- ORIGIN is step 4. A route from a network statement (i) beats one from redistribution (?).
- You made isp1 prepend 65100 twice. edge1 saw length 4 against 2 and moved 198.51.101.0/24 to isp2.
<!-- only: srl -->
- SR Linux names the step on the path that lost: Tie Break Reason as-path-length for isp1's.
<!-- /only -->
<!-- only: frr -->
- FRR's label names the winner's last comparison. Here it says Peer Type, although isp1's path had already lost on length.
<!-- /only -->
- Many copies make your real route easy to beat with a short forged path, and prepending to everyone gains nothing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
<!-- only: srl -->
| AS-path prepending | Repeating your own AS number in AS_PATH to make a path look longer | Concepts for this lab |
<!-- /only -->
<!-- only: frr -->
| AS-path prepending | Repeating your own Autonomous System (AS) number in AS_PATH to make a path look longer | Concepts for this lab |
<!-- /only -->
| AS_PATH length | The number of ASes a router counts in the path; the shortest wins at step 3 | Concepts for this lab |
| AS_SEQUENCE | An ordered path segment; every entry counts as one hop | Concepts for this lab |
| AS_SET | An unordered segment left by aggregation; it counts as one hop in total | Concepts for this lab |
| ORIGIN | The attribute that records how a prefix entered BGP; the lowest wins at step 4 | Concepts for this lab |
| AS loop | A path that contains the receiver's own AS; the receiver excludes it | Concepts for this lab |
| Inbound traffic | Traffic arriving from other networks; they choose its path, not you | Concepts for this lab |
<!-- only: srl -->
| Tie Break Reason | SR Linux's note on a losing path: the step where it dropped out | Concepts for this lab |
<!-- /only -->
<!-- only: frr -->
| best (reason) | FRR's label on the winner: the step that decided its last comparison | Concepts for this lab |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-best-path-as-path-prepending
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-best-path-as-path-prepending-frr
```
<!-- /only -->

## Security lens

- Excessive `AS_PATH` prepending makes a legitimate route very long. An attacker announcing a forged 1-hop or 2-hop path (a path-shortening hijack) can then win across much of the Internet.
- Prepending a third party's AS number causes that network to drop your legitimate prefix as a loop and can fail ASPA validation.
<!-- only: srl -->
- Notice it: inspect received `AS_PATH` lengths with `show network-instance default protocols bgp routes ipv4 prefix 198.51.101.0/24 detail`.
<!-- /only -->
<!-- only: frr -->
- Notice it: inspect received `AS_PATH` lengths with `show bgp ipv4 unicast 198.51.101.0/24`, or list every route whose path repeats `65100` with `show bgp ipv4 unicast regexp _65100_65100_` (`_` matches the space or edge between AS numbers).
<!-- /only -->
- Stop it: cap outbound prepends at a small number of copies of your own AS (the IETF draft sees little benefit beyond five) and enforce maximum `AS_PATH` length filters inbound (covered in `bgp-policy-communities-ingress-filters`).

## Further consideration

1. Why does the IETF draft expect little benefit from more than five copies, and why is 10 copies riskier than 2 or 3? What breaks if an operator prepends 15 copies of their AS?
2. Why can `AS_PATH` prepending fail to shift inbound traffic even when your backup path is 4 hops longer than your primary path?

## Reference

- P. Traina, [Experience with the BGP-4 protocol](https://www.rfc-editor.org/rfc/rfc1773.html), RFC 1773, March 1995, section Metrics: no mechanism for an originating AS to tell a third network its preferred provider (Introduction)
- [RFC 1164 §4.1](https://www.rfc-editor.org/rfc/rfc1164.html#section-4.1), June 1990: a path carried by BGP all the way generally better than one partly learned via EGP or other means (Going deeper: how AS_PATH length is really counted)
- [RFC 4271 §5.1.1, §5.1.2 and Appendix A](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.1): ORIGIN set by the originating speaker; adding your own AS more than once, a change from RFC 1771 for inter-AS traffic engineering (Concepts, Introduction)
- [RFC 9774 §1 and §3](https://www.rfc-editor.org/rfc/rfc9774.html#section-3), May 2025: AS_SET and AS_CONFED_SET prohibited, and why (Going deeper)
- D. Madory, [Excessive BGP AS-PATH prepending is a self-inflicted vulnerability](https://blog.apnic.net/2019/07/15/excessive-bgp-as-path-prepending-is-a-self-inflicted-vulnerability/), APNIC Blog, 15 July 2019: routes prepended to nearly every source (Introduction, Going deeper)
- M. McBride, D. Madory and others, [AS Path Prepending](https://datatracker.ietf.org/doc/draft-ietf-grow-as-path-prepending/), draft-ietf-grow-as-path-prepending-19, April 2026, expired Internet-Draft (no successor found on 27 December 2026), §3.2, §3.2.2, §3.3, §4 and §5: problems, memory and advice (Concepts, Going deeper)
<!-- only: srl -->
- [RFC 8195 §4](https://www.rfc-editor.org/rfc/rfc8195.html): action communities for selective prepending, selective NO_EXPORT and LOCAL_PREF changes (Going deeper)
- [RFC 4271 §4.3, §9.1.2, §9.1.2.2 and §9.2.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2): UPDATE format, attribute flags (Transitive, Extended Length) and AS_PATH segments; routes with an AS loop are excluded; the `AS_PATH` length and `ORIGIN` tie-breakers, eBGP over iBGP, lowest BGP Identifier; AS_SET and ORIGIN of aggregated routes (Going deeper)
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `set as-path prepend`
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): BGP route detail and `Tie Break Reason`
<!-- /only -->
- [RFC 5065 §5.3](https://www.rfc-editor.org/rfc/rfc5065.html#section-5.3): confederation segments not counted in AS_PATH length
- [L. Gao and J. Rexford, Stable Internet Routing Without Global Coordination, IEEE/ACM ToN 2001](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf), §V, Guideline A: prefer customer routes over peer and provider routes (Going deeper)
- [APNIC, About APNIC](https://www.apnic.net/about-apnic/): the spelled-out name Asia Pacific Network Information Centre
<!-- only: srl -->
- [RFC 6793 §3](https://www.rfc-editor.org/rfc/rfc6793.html#section-3): four-octet AS numbers in AS_PATH between speakers that both support them
- [FRR bgpd source, bgpd.h and bgp_vty.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): `RMAP_DEFAULT_UPDATE_TIMER 5` and `bgp route-map delay-timer (0-600)`
- Live output from this lab (Dec 2026): capture on `isp1:eth1` during Task 1; route detail, `received-routes` and route table on `edge1`; `show bgp ipv4 unicast 198.51.101.0/24` on `edge2`; traceroutes from `h1`
<!-- /only -->
<!-- only: frr -->
- [RFC 6793 §3](https://www.rfc-editor.org/rfc/rfc6793.html#section-3): four-octet AS numbers in AS_PATH
- [FRR source, `bgpd/bgpd.h`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): `RMAP_DEFAULT_UPDATE_TIMER` 5 s, the `bgp route-map delay-timer` default
- [RFC 8195 §4](https://www.rfc-editor.org/rfc/rfc8195.html): action communities for selective prepending, selective NO_EXPORT and LOCAL_PREF changes (Going deeper)
- [RFC 4271 §4.3, §9.1.2.2 and §9.2.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2): UPDATE format, attribute flags (Transitive, Extended Length) and AS_PATH segments; the `AS_PATH` length and `ORIGIN` tie-breakers; AS_SET and ORIGIN of aggregated routes (Going deeper)
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-best-path-selection): `set as-path prepend`; best-path selection and the reason it prints
<!-- /only -->
