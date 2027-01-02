# Tagging relationships with Standard Communities and Gao–Rexford LOCAL_PREF

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol between separately run networks, each an Autonomous System (AS), and every border applies a policy to the routes it accepts and sends. `bgp-ebgp-fundamentals-fsm-session` tells the protocol's full story, and `ingress-filters`, the first lab of this series, tells how routing policy and communities began.

**The problem.** `isp` needs to record two business decisions. Which path should outbound traffic prefer? And which routes may it export later (the next lab)? You could list every customer prefix in every export policy on every router. That breaks down as soon as the network grows past a handful of neighbors: one new customer would mean editing dozens of routers.

**Where communities came from.** The Communities attribute was published as Request for Comments (RFC) 1997 in August 1996, by Ravi Chandra, Paul Traina and Tony Li. Until then, control over which routes went where was based on prefixes or on the `AS_PATH`. The RFC proposed grouping destinations, so that a routing decision could also be based on the identity of a group, and expected that to simplify configuration a great deal. A community is a group of destinations that share some property, and each AS decides which communities its destinations belong to. One of its examples is close to this lab: tag more-specific routes with a value the neighbor filters on, so they don't spread beyond the intended scope ([RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html)).

**An early real example.** In August 1996, RFC 1998 described how the provider MCI (MCI Communications Corporation, [Wikipedia](https://en.wikipedia.org/wiki/MCI_Communications)) set local preference by where a route came from: 100 for customer routes, 90 for customer backup routes, 80 for routes from other Internet Service Providers, and 70 for customer-provided backup routes ([RFC 1998 §4](https://www.rfc-editor.org/rfc/rfc1998.html#section-4)). The numbers differ from this lab's, but the idea is the same: the value follows the kind of route. The RFC also defined communities that customers could tag their own routes with, so that MCI would set 70, 80 or 90 for them. That is the idea behind the customer-signaling lab.

**Where it's used today.** Tags like this lab's are what RFC 8195 calls *informational communities*: labels for things such as where a route was learned or the relationship with the neighbor that sent it ([RFC 8195 §2.1](https://www.rfc-editor.org/rfc/rfc8195.html#section-2.1)).

**Where this lab fits.** This is the second of four labs in the policy and communities series of the BGP module. `ingress-filters` decided which routes may enter. This lab records, at the same door, what kind of neighbor each route came from and how much the AS prefers it. The next lab, `valley-free`, reads those tags to decide what may leave, and `customer-signaling` lets the customer set tags of its own.

## Before you start

<!-- only: srl -->
- `bgp-policy-communities-ingress-filters`: ingress prefix-sets and AS-path regular expressions.
<!-- /only -->
<!-- only: frr -->
- `bgp-policy-communities-ingress-filters-frr`: ingress prefix lists and AS-path regular expressions.
<!-- /only -->
- The Border Gateway Protocol (BGP) decision process: a router with several paths to a prefix compares them step by step and picks one best path.

## Scenario

<!-- only: srl -->
`isp` (Nokia SR Linux, Autonomous System (AS) 65001) now filters, at ingress, unauthorized prefixes from `cust` (AS 65100) and third-party leaks from `peer` (AS 65200). But it still treats routes from its customer, its peer and `transit` (AS 65300) the same. `198.51.200.0/24` arrives from both `peer` and `transit`, and nothing tells `isp` to prefer free peering over paid transit. In this lab you tag every inbound route with a standard BGP community and set its Gao–Rexford Local Preference (`LOCAL_PREF`).
<!-- /only -->
<!-- only: frr -->
`isp` (FRRouting (FRR), Autonomous System (AS) 65001) now filters, at ingress, unauthorized prefixes from `cust` (AS 65100) and third-party leaks from `peer` (AS 65200). But it still treats routes from its customer, its peer and `transit` (AS 65300) the same. `198.51.200.0/24` arrives from both `peer` and `transit`, and nothing tells `isp` to prefer free peering over paid transit. In this lab you tag every inbound route with a standard BGP community and set its Gao–Rexford Local Preference (`LOCAL_PREF`).
<!-- /only -->

| Relationship | Neighbor | Ingress community | `LOCAL_PREF` |
|---|---|---|---|
| Customer | `cust` (`10.0.1.1`, AS 65100) | `65001:100` | `200` |
| Peer | `peer` (`10.0.2.1`, AS 65200) | `65001:200` | `150` |
| Transit | `transit` (`10.0.3.1`, AS 65300) | `65001:300` | `100` |

## Concepts for this lab

**The idea: tag once, at the door.** Stamp each route with a tag as it enters, at the one place where you know who sent it. Every policy after that just reads the tag. Think of airport baggage tags. Check-in prints one sticker saying where a bag came from, and every sorting belt downstream reads the sticker instead of checking the passenger list.

The analogy stops at trust: tags travel between ASes automatically, so a neighbor could pre-stamp *your* tags on its routes. The third rule below deals with that.

**Standard communities.** A BGP community is that tag (Request for Comments (RFC) 1997). It is a 32-bit value, written as two 16-bit halves: an Autonomous System Number (ASN), then a value, such as `65001:100`. It travels in the `COMMUNITIES` attribute, type `8`, which is optional transitive: a router that doesn't use it still passes it on.

You stamp the tag **once at ingress**, where you know the neighbor's business role. Every router and export policy downstream simply matches it.

Three rules keep communities safe and predictable:

<!-- only: srl -->
- **Add, don't replace.** Always append communities (`action bgp communities add` on SR Linux; `set community ... additive` on FRRouting (FRR) and Cisco). If you replace them instead, you wipe tags a customer already set, such as `no-export`.
- **They travel by default.** SR Linux and FRR send communities to both internal BGP (iBGP) and external BGP (eBGP) neighbors by default. Classic Cisco Internetwork Operating System (IOS) is the exception: it strips them unless `send-community` is enabled.
<!-- /only -->
<!-- only: frr -->
- **Add, don't replace.** Always append communities (`set community ... additive` on FRR and Cisco). If you replace them instead, you wipe tags a customer already set, such as `no-export`.
- **They travel by default.** FRR sends communities to both internal BGP (iBGP) and external BGP (eBGP) neighbors by default. Classic Cisco Internetwork Operating System (IOS) is the exception: it strips them unless `send-community` is enabled.
<!-- /only -->
- **Scrub your own tags on the way in.** In production, strip incoming communities that use your own ASN (`65001:*`) on untrusted eBGP sessions, before you stamp your own. Otherwise a peer could send `65001:100` (customer) and trick your export policies.

**`LOCAL_PREF`: prefer whoever pays.** At the same ingress step, `isp` sets `LOCAL_PREF`. It is the first thing BGP compares when it chooses a best path (Step 1 of the decision process), and higher wins. Gao–Rexford economics sets it by who pays whom:

| Neighbor | Money | `LOCAL_PREF` | Tag |
|---|---|---|---|
| customer | pays `isp` | `200` | `65001:100` |
| peer | free (settlement-free) | `150` | `65001:200` |
| transit | `isp` pays it | `100` | `65001:300` |

Why does money come before `AS_PATH` length? Sending traffic to a customer earns revenue and sending it to a peer is free. Sending it to transit costs money, even if the transit path is shorter. Gao and Rexford make the same point: an Internet service provider (ISP) has a financial incentive to prefer customer routes, because it does not pay a customer to carry traffic ([Gao and Rexford, 2001](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf), Section V-A).

**Not a new idea.** In 1996 the provider MCI already set local preference by the kind of route, with customer routes highest. The Introduction has its numbers.

**What the order protects.** Lixin Gao and Jennifer Rexford proved that BGP is safe (it has a stable state and reaches it) if every network ranks routes through a customer above routes through a peer or provider, and the customer-provider relationships contain no cycle ([Gao and Rexford, 2001](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf), Theorem 5.1). Their guideline does not rank peer routes against provider routes, so this lab's choice of peer above transit is about cost, not about that proof.

**Worked example.** `198.51.200.0/24` arrives from both `peer` (free) and `transit` (paid). With `150` against `100`, outbound traffic goes over `peer`. `transit`'s path stays valid in `Loc-RIB` (the Local Routing Information Base), ready as an automatic backup if the peering link drops. See `bgp-reading-policy-and-communities` for the full community architecture.

## Standard Communities and Gao–Rexford `LOCAL_PREF`

Task 1 puts the Concepts into `isp`'s three import policies: one tag and one `LOCAL_PREF` per relationship, as in the Scenario's table.

Step through `isp` tagging and preferring the routes once Task 1 is in place:

<!-- only: srl -->
```show
title: Tag and prefer by relationship
text: Simulated. 198.51.200.0/24 arrives twice, and isp chooses by what it costs.
tables:
  "isp: 198.51.200.0/24":
    columns: [via, community, LOCAL_PREF, result]
    rows: []
simulate:
  - caption: peer announces 198.51.200.0/24. import-peer tags it 65001:200 and sets LOCAL_PREF 150.
    send: [{from: peer, to: isp, label: "198.51.200.0/24", color: "#1c7ed6"}]
    ports: {isp:e1-2: {text: "65001:200 LP 150", tone: info}}
    tables: {"isp: 198.51.200.0/24": {set: [[peer, "65001:200", "150", candidate]]}}
  - caption: transit announces the same prefix. import-transit tags it 65001:300 and sets LOCAL_PREF 100.
    send: [{from: transit, to: isp, label: "198.51.200.0/24", color: "#1c7ed6"}]
    ports: {isp:e1-3: {text: "65001:300 LP 100", tone: info}}
    tables: {"isp: 198.51.200.0/24": {set: [[transit, "65001:300", "100", candidate]]}}
  - caption: Step 1 compares LOCAL_PREF. 150 beats 100, so the free peer wins and transit stays as a valid backup.
    tables: {"isp: 198.51.200.0/24": {set: [[peer, "65001:200", "150", best], [transit, "65001:300", "100", "backup (local-pref)"]]}}
  - caption: cust's routes get 65001:100 and LOCAL_PREF 200, the highest. A customer pays, so its routes are always preferred.
    send: [{from: cust, to: isp, label: "192.168.1.0/24", color: "#2b8a3e"}]
    ports: {isp:e1-1: {text: "65001:100 LP 200", tone: ok}}
```


What `isp` itself printed for the routes it heard directly, before and after Task 1:

```show
title: "Tag and prefer, in isp's own words"
text: Each route as isp received it from its neighbor, with the community and LOCAL_PREF its import policy stamped, from one VM run.
simplifies: Only the path heard straight from each neighbor; copies that came back with isp's own AS in the path are left out. Before Task 1 we read communities only on 198.51.200.0/24.
scene:
  type: table
  from: "bgp-policy-communities-communities-localpref, VM run before and after Task 1, isp route detail"
tables:
  "isp: routes by relationship":
    columns: [route, from, community, LOCAL_PREF, status]
    rows:
      - ["192.168.1.0/24", cust, "-", "none", "Best,Valid,Used"]
      - ["198.51.200.0/24 via peer", peer, None, "none", "Best,Valid,Used"]
      - ["198.51.200.0/24 via transit", transit, None, "none", "Valid: peer-router-id"]
      - ["203.0.113.0/24", transit, "-", "none", "Best,Valid,Used"]
simulate:
  - caption: "Before Task 1 nothing is tagged and no LOCAL_PREF is set. 198.51.200.0/24 arrives from both peer and transit, and peer's path wins only on the last tie-breaker, the lower peer router ID: luck, not policy."
    mark: {"isp: routes by relationship": {"198.51.200.0/24 via transit": {status: warn}}}
  - caption: "Task 1's import policies stamp each route by where it came from: 65001:100 and LOCAL_PREF 200 from the customer, 65001:200 and 150 from the peer, 65001:300 and 100 from transit."
    tables: {"isp: routes by relationship": {set: [["192.168.1.0/24", cust, "65001:100", "200", "Best,Valid,Used"], ["198.51.200.0/24 via peer", peer, "65001:200", "150", "Best,Valid,Used"], ["198.51.200.0/24 via transit", transit, "65001:300", "100", "Valid"], ["203.0.113.0/24", transit, "65001:300", "100", "Best,Valid,Used"]]}}
    mark: {"isp: routes by relationship": {"192.168.1.0/24": {community: info, LOCAL_PREF: info}, "198.51.200.0/24 via peer": {community: info, LOCAL_PREF: info}, "198.51.200.0/24 via transit": {community: info, LOCAL_PREF: info}, "203.0.113.0/24": {community: info, LOCAL_PREF: info}}}
  - caption: "Now 198.51.200.0/24 is decided at the first step: 150 beats 100, the free peer wins, and isp prints Tie Break Reason local-pref on transit's path. 203.0.113.0/24 is heard only from transit, so it is still best with LOCAL_PREF 100."
    tables: {"isp: routes by relationship": {set: [["198.51.200.0/24 via transit", transit, "65001:300", "100", "Valid: local-pref"]]}}
    mark: {"isp: routes by relationship": {"198.51.200.0/24 via peer": {LOCAL_PREF: ok, status: ok}, "198.51.200.0/24 via transit": {LOCAL_PREF: bad, status: bad}}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Tag and prefer by relationship
text: Simulated. 198.51.200.0/24 arrives twice, and isp chooses by what it costs.
tables:
  "isp: 198.51.200.0/24":
    columns: [via, community, LOCAL_PREF, result]
    rows: []
simulate:
  - caption: peer announces 198.51.200.0/24. import-peer tags it 65001:200 and sets LOCAL_PREF 150.
    send: [{from: peer, to: isp, label: "198.51.200.0/24", color: "#1c7ed6"}]
    ports: {isp:eth2: {text: "65001:200 LP 150", tone: info}}
    tables: {"isp: 198.51.200.0/24": {set: [[peer, "65001:200", "150", candidate]]}}
  - caption: transit announces the same prefix. import-transit tags it 65001:300 and sets LOCAL_PREF 100.
    send: [{from: transit, to: isp, label: "198.51.200.0/24", color: "#1c7ed6"}]
    ports: {isp:eth3: {text: "65001:300 LP 100", tone: info}}
    tables: {"isp: 198.51.200.0/24": {set: [[transit, "65001:300", "100", candidate]]}}
  - caption: Step 1 compares LOCAL_PREF. 150 beats 100, so the free peer wins and transit stays as a valid backup.
    tables: {"isp: 198.51.200.0/24": {set: [[peer, "65001:200", "150", best], [transit, "65001:300", "100", "backup (local-pref)"]]}}
  - caption: cust's routes get 65001:100 and LOCAL_PREF 200, the highest. A customer pays, so its routes are always preferred.
    send: [{from: cust, to: isp, label: "192.168.1.0/24", color: "#2b8a3e"}]
    ports: {isp:eth1: {text: "65001:100 LP 200", tone: ok}}
```
<!-- /only -->

In short, each relationship gets one tag and one `LOCAL_PREF`, stamped on the way in by `isp`'s import policy:

<!-- only: srl -->
```show
title: Ingress relationship tagging and Gao-Rexford LOCAL_PREF
text: After Task 1, isp stamps 65001:100/200/300 and sets LOCAL_PREF 200 > 150 > 100 so 198.51.200.0/24 prefers peer over transit.
simulate:
  - caption: Routes from cust, a paying customer, arrive with no community of isp's. import-cust tags them 65001:100 and sets LOCAL_PREF 200, the highest.
    send:
      - {from: cust, to: isp, label: "cust → tag 65001:100, LP 200", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65100", NEXT_HOP: 10.0.1.1}, tag: [NLRI, AS_PATH]}
    ports: {isp:e1-1: {text: "65001:100 LP 200", tone: ok}}
  - caption: Routes from peer, settlement-free, get 65001:200 and LOCAL_PREF 150.
    send:
      - {from: peer, to: isp, label: "peer → tag 65001:200, LP 150", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.200.0/24, AS_PATH: "65200", NEXT_HOP: 10.0.2.1}, tag: [NLRI, AS_PATH]}
    ports: {isp:e1-2: {text: "65001:200 LP 150", tone: info}}
  - caption: Routes from transit, which isp pays for, get 65001:300 and LOCAL_PREF 100. For 198.51.200.0/24, heard from both peer and transit, 150 beats 100 and the free path wins. The tags stay on the routes, so the export policies in the next lab can match them.
    send:
      - {from: transit, to: isp, label: "transit → tag 65001:300, LP 100", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 198.51.200.0/24, AS_PATH: "65300", NEXT_HOP: 10.0.3.1}, tag: [NLRI, AS_PATH]}
    ports: {isp:e1-3: {text: "65001:300 LP 100", tone: muted}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Ingress relationship tagging and Gao-Rexford LOCAL_PREF
text: After Task 1, isp stamps 65001:100/200/300 and sets LOCAL_PREF 200 > 150 > 100 so 198.51.200.0/24 prefers peer over transit.
simulate:
  - caption: Routes from cust, a paying customer, arrive with no community of isp's. import-cust tags them 65001:100 and sets LOCAL_PREF 200, the highest.
    send:
      - {from: cust, to: isp, label: "cust → tag 65001:100, LP 200", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65100", NEXT_HOP: 10.0.1.1}, tag: [NLRI, AS_PATH]}
    ports: {isp:eth1: {text: "65001:100 LP 200", tone: ok}}
  - caption: Routes from peer, settlement-free, get 65001:200 and LOCAL_PREF 150.
    send:
      - {from: peer, to: isp, label: "peer → tag 65001:200, LP 150", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.200.0/24, AS_PATH: "65200", NEXT_HOP: 10.0.2.1}, tag: [NLRI, AS_PATH]}
    ports: {isp:eth2: {text: "65001:200 LP 150", tone: info}}
  - caption: Routes from transit, which isp pays for, get 65001:300 and LOCAL_PREF 100. For 198.51.200.0/24, heard from both peer and transit, 150 beats 100 and the free path wins. The tags stay on the routes, so the export policies in the next lab can match them.
    send:
      - {from: transit, to: isp, label: "transit → tag 65001:300, LP 100", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 198.51.200.0/24, AS_PATH: "65300", NEXT_HOP: 10.0.3.1}, tag: [NLRI, AS_PATH]}
    ports: {isp:eth3: {text: "65001:300 LP 100", tone: muted}}
```
<!-- /only -->

<!-- only: srl -->
**Predict:** The cards show the choice `isp` will make. After the commit, `isp` re-advertises its routes to `cust` with their new attributes. What will `cust` see on them: the community, the `LOCAL_PREF`, or both? Why?
<!-- /only -->
<!-- only: frr -->
Look at `198.51.200.0/24` on `isp` first:
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `isp`, create the three relationship `community-set`s (`comm-cust`, `comm-peer`, `comm-transit`). Then attach both the community tag and the Gao–Rexford `local-preference` inside `import-cust`, `import-peer`, and `import-transit`:
<!-- /only -->
<!-- only: frr -->
```on:isp
show bgp ipv4 unicast 198.51.200.0/24
```
<!-- /only -->

<!-- only: srl -->
```on:isp
enter candidate
set / routing-policy community-set comm-cust member [ 65001:100 ]
set / routing-policy community-set comm-peer member [ 65001:200 ]
set / routing-policy community-set comm-transit member [ 65001:300 ]
set / routing-policy policy import-cust statement 10 action bgp local-preference set 200
set / routing-policy policy import-cust statement 10 action bgp communities add comm-cust
set / routing-policy policy import-peer statement 10 action bgp local-preference set 150
set / routing-policy policy import-peer statement 10 action bgp communities add comm-peer
set / routing-policy policy import-transit statement 10 action policy-result accept
set / routing-policy policy import-transit statement 10 action bgp local-preference set 100
set / routing-policy policy import-transit statement 10 action bgp communities add comm-transit
set / routing-policy policy import-transit default-action policy-result reject
commit now
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp 198.51.200.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 198.51.200.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp routes 198.51.200.0/24 detail
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: |
    route-map IMPORT-CUST permit 10
     set local-preference 200
     set community 65001:100 additive
    # communities are sent only with: neighbor X send-community
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-external-sp-0.html
junos:
  cmd: |
    set policy-options community comm-cust members 65001:100
    set policy-options policy-statement import-cust term 1 then local-preference 200
    set policy-options policy-statement import-cust term 1 then community add comm-cust
    set policy-options policy-statement import-cust term 1 then accept
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/example/bgp-communities.html
sros:
  cmd: |
    /configure policy-options community "comm-cust" member "65001:100"
    /configure policy-options policy-statement "import-cust" entry 10 action action-type accept
    /configure policy-options policy-statement "import-cust" entry 10 action local-preference 200
    /configure policy-options policy-statement "import-cust" entry 10 action community add ["comm-cust"]
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/route-policies.html
```
<!-- /only -->
<!-- only: frr -->
```text
  65200
    10.0.2.1 from 10.0.2.1 (10.255.0.3)
      Origin IGP, metric 0, valid, external, best (Older Path)
  65300
    10.0.3.1 from 10.0.3.1 (10.255.0.4)
      Origin IGP, metric 0, valid, external
```
<!-- /only -->

<!-- only: srl -->
Inspect `198.51.200.0/24` and `192.168.1.0/24` on `isp`:
<!-- /only -->
<!-- only: frr -->
Both paths are one AS long, with everything else equal. So FRR fell all the way through to `Older Path` (RFC 5004: keep the existing best external path rather than switch to another one that ties until the BGP Identifier comparison). Today that happens to be `peer`, but only by luck. If the `peer` session flapped, `transit`'s path would become the older one and win. You'd pay for traffic you could send for free.
<!-- /only -->

<!-- only: srl -->
```on:isp
show network-instance default protocols bgp routes ipv4 prefix 198.51.200.0/24 detail
show network-instance default protocols bgp routes ipv4 prefix 192.168.1.0/24 detail
```
<!-- /only -->
<!-- only: frr -->
**Predict:** The cards show the choice `isp` will make. After the change, `isp` re-advertises its routes to `cust` with their new attributes. What will `cust` see on them: the community, the `LOCAL_PREF`, or both? Why?
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 198.51.200.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
junos:
  cmd: show route 198.51.200.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-detail.html
```
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `isp`, add the community tag and the Gao–Rexford `local-preference` to sequence `10` of `import-cust` and `import-peer`: the filters you built in the previous lab. Then give `import-transit` a `permit 10` that does the same, in place of its catch-all `permit 100`:
<!-- /only -->

<!-- only: srl -->
On `198.51.200.0/24`, `peer` (`10.0.2.1`) wins with `LocalPref is 150` and `Communities : 65001:200`. `transit` (`10.0.3.1`, `LocalPref is 100`, `65001:300`) shows `Tie Break Reason : local-pref`:
<!-- /only -->
<!-- only: frr -->
```on:isp
configure terminal
route-map import-cust permit 10
 set local-preference 200
 set community 65001:100 additive
exit
route-map import-peer permit 10
 set local-preference 150
 set community 65001:200 additive
exit
route-map import-transit permit 10
 set local-preference 100
 set community 65001:300 additive
exit
no route-map import-transit permit 100
end
```
<!-- /only -->

<!-- only: srl -->
```text
  Path 2: <Best,Valid,Used,>
    Route source      : neighbor 10.0.2.1
    Route Preference  : MED is -, LocalPref is 150
    Path              :  i [65200]
    Communities       : 65001:200
  Path 3: <Valid,>
    Route source      : neighbor 10.0.3.1
    Route Preference  : MED is -, LocalPref is 100
    Path              :  i [65300]
    Communities       : 65001:300
    Tie Break Reason  : local-pref
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    route-map import-cust permit 10
     set local-preference 200
     set community 65001:100 additive
    route-map import-peer permit 10
     set local-preference 150
     set community 65001:200 additive
    route-map import-transit permit 10
     set local-preference 100
     set community 65001:300 additive
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-external-sp-0.html
junos:
  cmd: |
    # cust: a policy-options community with members 65001:100
    # import-peer and import-transit are the same with 150 / 65001:200 and 100 / 65001:300
    set policy-options policy-statement import-cust then local-preference 200
    set policy-options policy-statement import-cust then community add cust
    set policy-options policy-statement import-cust then accept
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/policy-configuring-actions-in-routing-policy-terms.html
```
<!-- /only -->

<!-- only: srl -->
Read the `detail` view line by line:
<!-- /only -->
<!-- only: frr -->
`route-map import-cust permit 10` reopens the existing sequence. Its `match ip address prefix-list cust-prefixes` stays, and the two `set` lines are added beside it. A `set` runs only for routes the sequence permits, so the tag lands only on routes that passed the filter. `set local-preference 100` on `transit` looks redundant (it is the default). But writing it down makes the policy say what it means.
<!-- /only -->

<!-- only: srl -->
- `Route Preference` shows both the Multi-Exit Discriminator (`MED`, `-` when absent) and `LocalPref` (`150` against `100`).
- `Communities` confirms the relationship tag stamped at ingress.
- `Tie Break Reason : local-pref` on `Path 3` says `transit` lost to `peer` at Step 1 of the decision process. It stays valid as a backup.
<!-- /only -->
<!-- only: frr -->
Inspect `198.51.200.0/24` and `192.168.1.0/24` on `isp`, and list everything tagged as a peer route:
<!-- /only -->

<!-- only: srl -->
**Before Task 1, `peer` was already winning, but for a different reason.** No policy set a value, so all three paths showed `No LocalPref`. `transit`'s path carried `Tie Break Reason : peer-router-id`. Everything else was equal (same `AS_PATH` length, no `MED`). So SR Linux fell through to the last steps of RFC 4271 §9.1.2.2 and picked the lower BGP Identifier: `peer` is `10.255.0.3`, `transit` is `10.255.0.4`.
<!-- /only -->
<!-- only: frr -->
```on:isp
show bgp ipv4 unicast 198.51.200.0/24
show bgp ipv4 unicast 192.168.1.0/24
show bgp ipv4 unicast community 65001:200
```
<!-- /only -->

<!-- only: srl -->
That was the right answer by accident. We flapped `peer`'s link in that state, and `peer` won again on `peer-router-id` once its session came back. So on SR Linux the accident is at least stable. On FRR, the same flap hands the route to `transit` (see the FRR version of this lab). Task 1 replaces the accident with a business rule.
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    show ip bgp 198.51.200.0
    show ip bgp community 65001:200
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 198.51.200.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp routes 198.51.200.0/24 detail
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```
<!-- /only -->

<!-- only: srl -->
**What crossed the wire.** Changing the policy changed the attributes of `isp`'s best routes, so `isp` sent fresh UPDATE messages. A capture on `cust`'s `eth1` during the commit caught two UPDATEs from `isp` in one segment:
<!-- /only -->
<!-- only: frr -->
On `198.51.200.0/24`, `peer` (`10.0.2.1`) now wins with `localpref 150` and `Community: 65001:200`, and the reason is `Local Pref`. `transit` (`10.0.3.1`, `localpref 100`, `65001:300`) stays valid as the backup:
<!-- /only -->

<!-- only: srl -->
- `65001:200` on `192.168.2.0/24` and `198.51.200.0/24`;
- `65001:300` on `203.0.113.0/24`.
<!-- /only -->
<!-- only: frr -->
```text
  65200
    10.0.2.1 from 10.0.2.1 (10.255.0.3)
      Origin IGP, metric 0, localpref 150, valid, external, best (Local Pref)
      Community: 65001:200
  65300
    10.0.3.1 from 10.0.3.1 (10.255.0.4)
      Origin IGP, metric 0, localpref 100, valid, external
      Community: 65001:300
```
<!-- /only -->

<!-- only: srl -->
`isp` didn't send `cust`'s own prefixes back to it, so `65001:100` never appeared on this link. Each UPDATE carried `ORIGIN`, `AS_PATH`, `NEXT_HOP` and `COMMUNITIES`, and nothing else. There was no `LOCAL_PREF`, because RFC 4271 §5.1.5 forbids sending it to an external peer. The four bytes of the community are the two 16-bit halves one after the other (`fde9 00c8` in the capture):
<!-- /only -->
<!-- only: frr -->
The customer local area network (`192.168.1.0/24`) carries the customer tag and the highest preference:

```text
  65100
    10.0.1.1 from 10.0.1.1 (10.255.0.2)
      Origin IGP, metric 0, localpref 200, valid, external, best (First path received)
      Community: 65001:100
```

(`First path received` just means there was only one path to choose from.) The community filter in the last command is how operators audit a policy. `show bgp ipv4 unicast community 65001:200` lists exactly the routes tagged as peer routes, `192.168.2.0/24` and `198.51.200.0/24`, both with `LocPrf 150`:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.2.0/24   10.0.2.1                 0    150      0 65200 i
 *>  198.51.200.0/24  10.0.2.1                 0    150      0 65200 i
```

**What crossed the wire.** Changing the policy changed the attributes of `isp`'s best routes, so `isp` sent fresh UPDATE messages to all three neighbors. A capture on `isp`'s `eth1` during the change caught the ones to `cust`: three UPDATEs in one segment, one per community.

- `65001:100` for `192.168.1.0/24`, `198.51.100.0/24` and `198.51.101.0/24`;
- `65001:200` for `192.168.2.0/24` and `198.51.200.0/24`;
- `65001:300` for `203.0.113.0/24`.

Each carried `ORIGIN`, `AS_PATH`, `NEXT_HOP` and `COMMUNITIES`, and nothing else. There was no `LOCAL_PREF`, because RFC 4271 §5.1.5 forbids sending it to an external peer. The four bytes of the community are the two 16-bit halves written one after the other:
<!-- /only -->

```figure
type: header
title: "COMMUNITIES attribute in isp's UPDATE to cust for 198.51.200.0/24"
note: "Layout from RFC 4271 §4.3 and RFC 1997."
fields:
  - {name: Optional, short: O, bits: 1, value: 1, about: "Not every BGP speaker has to understand it"}
  - {name: Transitive, short: T, bits: 1, value: 1, about: "Pass it on even if you don't understand it"}
  - {name: Partial, short: P, bits: 1, value: 0}
  - {name: Extended Length, short: E, bits: 1, value: 0, about: "Length fits in one byte"}
  - {name: Unused, bits: 4, value: 0}
  - {name: Type Code, bits: 8, value: "8 (COMMUNITIES)", highlight: true}
  - {name: Length, bits: 8, value: 4, about: "One community, 4 bytes"}
  - {name: ASN half, bits: 16, value: "65001 (0xfde9)", highlight: true}
  - {name: Value half, bits: 16, value: "200 (0x00c8)", highlight: true}
```

<!-- only: srl -->
On `cust` (FRR), `show bgp ipv4 unicast 198.51.200.0/24` shows `Community: 65001:200` and no `localpref`. The tag crossed the AS boundary; the preference stayed home. On `isp`, `info from state network-instance default protocols bgp neighbor 10.0.1.1` lists `send-community-type [ standard extended large ]`. That is the default, which is why the tag went out with no extra configuration.
<!-- /only -->
<!-- only: frr -->
The flag byte reads `0xc0`. On `cust`, `show bgp ipv4 unicast 198.51.200.0/24` shows `Community: 65001:200` and no `localpref` at all. The tag crossed the AS boundary; the preference stayed home. `show bgp neighbors 10.0.1.1` on `isp` says why the tag went out: `Community attribute sent to this neighbor(all)`, FRR's default.
<!-- /only -->

<!-- only: srl -->
About 50 milliseconds later, `cust` sent the same two UPDATEs straight back: its export is still wide open. They carried `AS_PATH 65100 65001 65200` and `isp`'s own `65001:200` tag, intact. `isp` keeps such paths in its table but never uses them. `Path 1` above shows `Invalid Reason : Rejected_Route As_Loop`, because `65001` is in the path.
<!-- /only -->
<!-- only: frr -->
The same capture shows why scrubbing matters. `cust`'s export is still wide open, so it sent `198.51.200.0/24` straight back to `isp`. It carried `AS_PATH 65100 65001 65200` and `Community: 65001:200`, `isp`'s own peer tag, intact. Here `import-cust` drops it, because the prefix isn't in `cust-prefixes`. A route whose prefix *is* on the list would keep whatever `65001:*` tags it arrived with, next to the new `65001:100`.
<!-- /only -->

<!-- only: srl -->
The output for `192.168.1.0/24` shows the scrubbing problem from the Security lens in the flesh. `transit` echoes `cust`'s route back with `cust`'s tag on it. Because `import-transit` *adds*, that path reads `Communities : 65001:300, 65001:100`: a transit-learned path carrying the customer tag. Only the AS loop keeps it out of use here. A route that never passed through AS 65001 would keep a spoofed `65001:100` just the same.

```show
title: isp's UPDATEs to cust
text: Live. Keep this card active while you commit Task 1 on isp; the re-advertised routes with their new communities cross here, and cust's echo comes back.
live:
  link: isp:e1-1
  filter: tcp port 179
  label: BGP
  color: "#1c7ed6"
```
<!-- /only -->
<!-- only: frr -->
```show
title: isp's UPDATEs to cust
text: Live. Keep this card active while you commit Task 1 on isp; the re-advertised routes with their new communities cross here, and cust's echo comes back.
live:
  link: isp:eth1
  filter: tcp port 179
  label: BGP
  color: "#1c7ed6"
```
<!-- /only -->

### What happened

Every route entering AS 65001 now carries both its relationship tag (`65001:100`, `65001:200`, or `65001:300`) and its commercial preference. `isp` sends `198.51.200.0/24` traffic over free peering instead of paid transit. If `peer` fails, `transit`'s backup path (`LocalPref 100`) takes over.

<!-- only: srl -->
```show
title: If the peer link fails, transit takes over
text: Simulated from the measurement below; the lab's tasks don't take the link down.
tables:
  "isp: 198.51.200.0/24":
    columns: [via, LOCAL_PREF, result]
    rows:
      - [peer, "150", best]
      - [transit, "100", backup]
simulate:
  - caption: Traffic for 198.51.200.0/24 leaves isp over the free peering link.
    send: [{path: [isp, peer], label: "dst 198.51.200.1", color: "#e8590c"}]
  - caption: The isp–peer link fails. The session drops and every route peer sent is removed.
    links: {isp:e1-2: down}
    tables: {"isp: 198.51.200.0/24": {del: [peer]}}
  - caption: transit's path, already in the table with LOCAL_PREF 100, becomes best without any change of policy. Traffic now leaves over paid transit.
    tables: {"isp: 198.51.200.0/24": {set: [[transit, "100", best]]}}
    send: [{path: [isp, transit], label: "dst 198.51.200.1", color: "#e8590c"}]
  - caption: When the link comes back, peer's path returns with LOCAL_PREF 150 and wins again.
    links: {isp:e1-2: up}
    tables: {"isp: 198.51.200.0/24": {set: [[peer, "150", best], [transit, "100", backup]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: If the peer link fails, transit takes over
text: Simulated from the measurement below; the lab's tasks don't take the link down.
tables:
  "isp: 198.51.200.0/24":
    columns: [via, LOCAL_PREF, result]
    rows:
      - [peer, "150", best]
      - [transit, "100", backup]
simulate:
  - caption: Traffic for 198.51.200.0/24 leaves isp over the free peering link.
    send: [{path: [isp, peer], label: "dst 198.51.200.1", color: "#e8590c"}]
  - caption: The isp–peer link fails. The session drops and every route peer sent is removed.
    links: {isp:eth2: down}
    tables: {"isp: 198.51.200.0/24": {del: [peer]}}
  - caption: transit's path, already in the table with LOCAL_PREF 100, becomes best without any change of policy. Traffic now leaves over paid transit.
    tables: {"isp: 198.51.200.0/24": {set: [[transit, "100", best]]}}
    send: [{path: [isp, transit], label: "dst 198.51.200.1", color: "#e8590c"}]
  - caption: When the link comes back, peer's path returns with LOCAL_PREF 150 and wins again.
    links: {isp:eth2: up}
    tables: {"isp: 198.51.200.0/24": {set: [[peer, "150", best], [transit, "100", backup]]}}
```
<!-- /only -->

<!-- only: srl -->
**We took the link down.** With Task 1 in place, `ip link set eth1 down` on `peer` put `isp`'s `ethernet-1/2` into `down, reason lower-layer-down`. The first `show` we ran, under half a second later, already had `transit`'s path as `<Best,Valid,Used,>`. The route table pointed `198.51.200.0/24` out of `ethernet-1/3.0`.
<!-- /only -->
<!-- only: frr -->
**We took the link down.** We ran `ip link set eth2 down` on `isp`, then `show bgp ipv4 unicast 198.51.200.0/24` straight away. One path was left, `transit`'s: `localpref 100, valid, external, best (First path received)`. The kernel route already read `via 10.0.3.1 dev eth3`.
<!-- /only -->

<!-- only: srl -->
That was fast because of SR Linux's `failure-detection fast-failover`, `true` by default. It takes an eBGP session down as soon as its interface fails, instead of waiting for the hold timer to expire.
<!-- /only -->
<!-- only: frr -->
That was fast because of FRR's `bgp fast-external-failover`, on by default. It takes an eBGP session down as soon as its link fails, without waiting for the hold timer.
<!-- /only -->

<!-- only: srl -->
With the link back up, the session took about 32 seconds to return to `established` in our run. Then `peer`'s path won again on `LocalPref is 150`, with `Tie Break Reason : local-pref` back on `transit`'s path.
<!-- /only -->
<!-- only: frr -->
With the link back up, the session was `Established` again within 8 seconds, and `peer`'s path won on `Local Pref`.

Then we repeated it with `peer`'s `LOCAL_PREF` set back to `100`, as it was before Task 1. Before the flap, `peer` won on `Older Path`.

After it, `transit` won on `Older Path`, with `peer`'s fresh path beside it as `valid`, and it stayed that way. RFC 5004 keeps the existing best external path to avoid unnecessary best-path transitions, so a returning path doesn't cause another change. That is the luck the lab started with, gone after one flap. It is the reason the preference has to be written down. We set it back to `150`.
<!-- /only -->

<details class="deeper"><summary>Going deeper: RFC 1997 wire format and send-community defaults</summary>

<!-- only: srl -->
The BGP `COMMUNITIES` attribute (RFC 1997, attribute type `8`) is an **optional, transitive** list of 32-bit values: 16 bits for the operator's ASN (`65001`) and 16 bits for the value. Both SR Linux 25.10 (`send-community-type [ standard extended large ]`) and FRR 10.4 send standard, extended, and large communities to eBGP peers by default. Classic Cisco IOS strips them unless `neighbor send-community both` is configured.
<!-- /only -->
<!-- only: frr -->
The BGP `COMMUNITIES` attribute (RFC 1997, attribute type `8`) is an **optional, transitive** list of 32-bit values: 16 bits for the operator's ASN (`65001`) and 16 bits for the value. FRR 10.4 sends standard, extended, and large communities to every neighbor by default (`no neighbor X send-community` turns one type off), and so does Nokia SR Linux 25.10. Classic Cisco IOS strips them unless `neighbor send-community both` is configured.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: designing a community scheme (information vs action tags)</summary>

A community scheme is a small numbering plan that every router in the AS agrees on. RFC 8195 §2 describes two families:

| Family | Who sets it | What it means | Example in this lab |
| --- | --- | --- | --- |
| Informational ("where did this come from") | Your own ingress policy | Relationship, region, site, Internet exchange point (IXP) | `65001:100` customer, `65001:200` peer, `65001:300` transit |
| Action ("please do this") | A customer, on routes it sends you | Prepend, lower preference, do not export to X, blackhole | `no-export`, or large communities such as `65001:1:65300` in the customer-signaling lab |

Informational tags are trusted only because you set them yourself, after scrubbing. Action tags are the opposite: you accept them from customers on purpose, but only the documented values, and only from customers. That split answers the first Further consideration question.

A good plan reserves value ranges (for example `100–199` relationship, `1000–1999` site, `3000–3999` actions) so a single regular expression can match a whole family. Publishing the plan lets customers use the action tags without opening a ticket; RFC 8195 §2 encourages operators to publish what each community means, and its §3 and §4 give worked examples of each family.

</details>

<details class="deeper"><summary>Going deeper: add, replace and delete, and the three ways they go wrong</summary>

Every routing-policy language offers three operations on the community list of a route:

- **add** (FRR `additive`, SR Linux `add`): append your tag and keep the rest.
- **replace** (FRR `set community X` without `additive`, SR Linux `replace`): throw the whole list away and write yours.
- **delete** (FRR `set comm-list NAME delete`, SR Linux `remove`): remove only the values that match a list.

Each one has a classic failure:

1. **Replace where you meant add.** A customer sends a route with `no-export` (`65535:65281`) because it must stay inside your AS. Your import policy replaces the list with `65001:100`, `no-export` disappears, and you advertise the prefix to the whole Internet.
2. **Add without scrubbing.** A peer sends `65001:100` on its own route. Your policy adds `65001:200`, so the route now carries both tags. Your export policy to transit matches `65001:100` first and leaks the peer's route to transit (an RFC 7908 Type 4 leak, peer to provider).
3. **Delete with a too-wide match.** A scrub list written as the regular expression `65001` without anchors (no `^` and `:`) matches `65001` anywhere, so it also removes a customer's own tag such as `65100:65001`.

The safe habit is one statement per neighbor that scrubs first and then adds. If you split the work across two statements and the first one ends with accept, the second never runs.

Replacing also behaves differently from vendor to vendor. RFC 8642 found that the command that sets a new community list removes every old value on Junos, keeps NO_EXPORT and a few other well-known values on Cisco IOS XR, and removes nothing at all on OpenBGPD. Policies that look identical can therefore give very different results. The RFC encourages operators to limit their use of it ([RFC 8642 §6](https://www.rfc-editor.org/rfc/rfc8642.html#section-6)).

</details>

<details class="deeper"><summary>Going deeper: LOCAL_PREF scope, default and failure modes</summary>

`LOCAL_PREF` (RFC 4271 §4.3 and §5.1.5, attribute type `5`, well-known) is a 32-bit number, and higher wins. It is carried only inside one AS. A speaker includes it in every BGP UPDATE message to iBGP peers and **must not** send it to eBGP peers (RFC 4271 §5.1.5), except inside a confederation.

Routes that arrive without one, which includes every eBGP route, get a default unless a policy sets another value. It is `100` on FRR (`BGP_DEFAULT_LOCAL_PREF` in its source) and `100` on SR Linux 25.10 (the `local-preference` default in its BGP Yet Another Next Generation (YANG) data model).

Because it is compared at the first step, it overrides everything after it, including `AS_PATH` length. That's exactly what Gao–Rexford needs, and it is also why mistakes here are dramatic:

- **Setting it only on one border router.** iBGP carries the value, so the other routers follow it. But if two borders each set a higher value on their own transit, each prefers its own exit and traffic for the same prefix leaves by two paths. That can surprise people reading traceroutes.
- **Raising it on a backup link.** A typo of `200` instead of `50` on the backup transit makes every router send all traffic over the backup.
- **Forgetting it on one session type.** A new peer added without the `import-peer` policy gets `100`, the same as transit, and best-path falls through to `AS_PATH` length.

In `show` output, the second and third mistakes look alike: the wrong path is best, and it won on `LOCAL_PREF`. Check the value on each candidate path, not only on the winner.

</details>

<!-- only: srl -->
```quiz
question: "`198.51.200.0/24` arrives from `peer` (LOCAL_PREF 150) and `transit` (LOCAL_PREF 100). Why does `transit`'s path stay in the table at all?"
choices:
  - text: "It's kept as a valid backup: it lost at step 1 but would become best if `peer`'s path disappeared"
    correct: true
    why: "Losing best-path doesn't remove a path. That's why the detail shows `<Valid,>` and `Tie Break Reason : local-pref`."
  - text: "It's kept only until the hold time expires"
    why: "The session to `transit` is healthy, so its routes stay as long as `transit` advertises them."
  - text: "It's in use too, sharing traffic with `peer`"
    why: "Only the best path is used here. Sharing would need a tie through step 7, and they differ at step 1."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "`198.51.200.0/24` arrives from `peer` (LOCAL_PREF 150) and `transit` (LOCAL_PREF 100). Why does `transit`'s path stay in the table at all?"
choices:
  - text: "It's kept as a valid backup: it lost at step 1 but would become best if `peer`'s path disappeared"
    correct: true
    why: "Losing best-path doesn't remove a path. That's why `transit`'s path still shows `valid`, while `peer`'s says `best (Local Pref)`."
  - text: "It's kept only until the hold time expires"
    why: "The session to `transit` is healthy, so its routes stay as long as `transit` advertises them."
  - text: "It's in use too, sharing traffic with `peer`"
    why: "Only the best path is used here. Sharing would need a tie through step 7, and they differ at step 1."
```
<!-- /only -->

```quiz
question: "Why is it safer to strip any incoming `65001:*` communities before tagging routes?"
choices:
  - text: "Communities are transitive, so a neighbor could pre-stamp `65001:100` and have its routes treated as a customer's"
    correct: true
    why: "Your own export policies trust your own tags. A forged one would get a peer's routes sent to transit or given top preference."
  - text: "Two copies of the same community make the UPDATE invalid"
    why: "Duplicates are harmless. The risk is a tag that claims the wrong relationship."
  - text: "LOCAL_PREF can't be set on routes that already carry a community"
    why: "A policy can set LOCAL_PREF on any route, whatever communities it carries."
```

```quiz
question: "The LOCAL_PREF values here are 200 for customers, 150 for peers and 100 for transit. What do they encode?"
choices:
  - text: "Link speeds: faster links get higher values"
    why: "The values follow the money, not bandwidth. A slow customer link still beats a fast transit link."
  - text: "Who pays: customers pay you, peers cost nothing, transit costs you"
    correct: true
    why: "Gao–Rexford: prefer routes that earn money, then free ones, then paid ones."
  - text: "AS_PATH length: shorter paths get higher values"
    why: "LOCAL_PREF is set by your policy and compared before AS_PATH length; it isn't derived from it."
```

## Summary

- Tag each route once, at ingress, where you know who sent it. Every policy after that only reads the tag.
- A standard community is a 32-bit value written as an AS number and a value. It is optional transitive, so it travels from AS to AS.
<!-- only: srl -->
- Use add when you set a community. Replacing the list would wipe tags the customer set.
<!-- /only -->
<!-- only: frr -->
- Use the additive option when you set a community. Replacing the list would wipe tags the customer set.
<!-- /only -->
- Strip your own community values from inbound routes before you stamp yours, or a neighbor can forge them.
- LOCAL_PREF is compared first, and higher wins. Here it follows the money: customer 200, peer 150, transit 100.
- LOCAL_PREF never crosses to an external peer. In the capture the tag reached cust, and the preference stayed inside isp's AS.
<!-- only: srl -->
- Before Task 1 peer's path won only on the last tie-breaker, the lower router ID. After it the path wins on policy, and transit's path takes over when the peer link fails.
<!-- /only -->
<!-- only: frr -->
- Before Task 1 peer's path won only because it was older. After it the path wins on policy, and transit's path takes over when the peer link fails.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Community | A 32-bit tag on a route, written as an AS number and a value | Concepts for this lab |
| Optional transitive | A router that doesn't use the attribute still passes it on | Concepts for this lab |
| Scrubbing | Removing inbound communities that use your own AS number | Concepts for this lab |
| LOCAL_PREF | The preference compared first in best-path selection; higher wins, and it stays inside the AS | Concepts for this lab |
| Settlement-free peer | A neighbor you exchange traffic with for free | Concepts for this lab |
| Transit | The provider you pay to carry your traffic | Concepts for this lab |
| Informational tag | A community set by your own ingress policy that says where a route came from | Going deeper: designing a community scheme |
| Action tag | A community a customer sets to ask the provider for something | Going deeper: designing a community scheme |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-policy-communities-communities-localpref
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-policy-communities-communities-localpref-frr
```
<!-- /only -->

## Security lens

- Because `COMMUNITIES` is transitive, an external peer can spoof your internal customer tag (`65001:100`) on a route it sends over a peering port, tricking your export policies into leaking it to transit.
<!-- only: srl -->
- Notice it: inspect inbound communities with `show network-instance default protocols bgp routes ipv4 prefix 198.51.200.0/24 detail`.
- Stop it: scrub all inbound communities matching your own ASN (`65001:*`) at every eBGP border before stamping your own relationship tags.
<!-- /only -->
<!-- only: frr -->
- Notice it: inspect inbound communities with `show bgp ipv4 unicast 198.51.200.0/24`, or list everything carrying one tag with `show bgp ipv4 unicast community 65001:100`.
- Stop it: scrub all inbound communities matching your own ASN (`65001:*`) at every eBGP border before stamping your own relationship tags. In FRR, a `bgp community-list expanded` matching `^65001:` and `set comm-list <name> delete` in the inbound route-map do it.
<!-- /only -->

## Further consideration

1. Why must an Internet Service Provider (ISP) scrub inbound communities matching its own ASN (`65001:*`) *except* explicitly documented customer-signaling action codes?
2. Why does Gao–Rexford economics place customer routes above peer routes and peer routes above transit routes, even when a transit path has a shorter `AS_PATH`?

## Reference

- R. Chandra, P. Traina and T. Li, [BGP Communities Attribute](https://www.rfc-editor.org/rfc/rfc1997.html), RFC 1997, August 1996: control then based on prefixes or AS_PATH, grouping destinations, the definition of a community, and the aggregation example (Introduction)
<!-- only: srl -->
- [Nokia SR Linux 25.10 Routing Policy Documentation](https://documentation.nokia.com/srlinux/): `community-set` and `action bgp communities add`
- [RFC 4271 §4.3, §5.1.5, §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5): path attribute flags and type codes (the figure), LOCAL_PREF scope and encoding, breaking ties with the lowest BGP Identifier last
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#communities-attribute): communities, `set community ... additive`, and community lists
- [RFC 4271 §4.3, §5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5): path attribute flags and type codes (the figure), LOCAL_PREF scope and encoding
<!-- /only -->
- [RFC 8195 §2](https://www.rfc-editor.org/rfc/rfc8195.html#section-2): informational and action communities, publishing their meaning; §2.1, what informational communities label (Introduction)
- [RFC 7908 §3](https://www.rfc-editor.org/rfc/rfc7908.html#section-3): route-leak types
<!-- only: srl -->
- [FRR BGP documentation, route-map set commands](https://docs.frrouting.org/en/latest/bgp.html): `set community … additive` (replaces without `additive`), `set comm-list NAME delete`, `send-community` default enabled
- [FRR source, bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/master/bgpd/bgpd.h): `BGP_DEFAULT_LOCAL_PREF 100`
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang and srl_nokia-routing-policy.yang](https://github.com/nokia/srlinux-yang-models): `local-preference` default 100, `send-community-type` sends all three types by default, communities `add`/`remove`/`replace`, `failure-detection fast-failover` default `true`
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): the `peer-router-id` tie before Task 1 and after a flap, the UPDATEs to `cust` with COMMUNITIES and no LOCAL_PREF, `cust`'s echo, the `65001:300, 65001:100` path, and the link-down failover
<!-- /only -->
<!-- only: frr -->
- [FRR BGP documentation, route-map set commands and `bgp fast-external-failover`](https://docs.frrouting.org/en/latest/bgp.html): `set community … additive` (replaces without `additive`), `set comm-list NAME delete`, `send-community` default enabled; eBGP sessions dropped at once when the link fails, the default
- [FRR 10.4 source, bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): `BGP_DEFAULT_LOCAL_PREF 100`
- [RFC 5004](https://www.rfc-editor.org/rfc/rfc5004.html): keep the existing best external path instead of switching between equal external paths (`Older Path`)
- Live output from this lab (FRR 10.4.1): the UPDATEs to `cust` with their COMMUNITIES and no LOCAL_PREF, `cust`'s view and its echo of `65001:200`, the link-down failover, and the `Older Path` flap with equal preferences
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang and srl_nokia-routing-policy.yang](https://github.com/nokia/srlinux-yang-models): `local-preference` default 100, `send-community-type` sends all three types by default, communities `add`/`remove`/`replace`
<!-- /only -->
- [Cisco IOS IP Routing: BGP Command Reference, `neighbor send-community`](https://www.cisco.com/en/US/docs/ios/iproute_bgp/command/reference/irg_bgp3.html): Command Default, no communities sent
- [RFC 1998](https://www.rfc-editor.org/rfc/rfc1998.html): MCI's local preference values and customer tags (§4) (Introduction)
- [MCI Communications](https://en.wikipedia.org/wiki/MCI_Communications): the company's full name (Introduction)
- [L. Gao and J. Rexford, Stable Internet Routing Without Global Coordination, IEEE/ACM ToN 2001](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf): the stability conditions (Guideline A, Theorem 5.1; the financial incentive, Section V-A)
- [RFC 8642](https://www.rfc-editor.org/rfc/rfc8642.html): vendor differences when a policy sets communities (§3, §4, §6)
