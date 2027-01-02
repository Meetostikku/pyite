<!-- only: srl -->
# Ingress filtering with prefix-sets and AS-path regular expressions
<!-- /only -->
<!-- only: frr -->
# Ingress filtering with prefix lists and AS-path regular expressions
<!-- /only -->

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol between separately run networks, each an Autonomous System (AS). Neighbors send each other routes, each carrying the `AS_PATH`, the list of ASes it has crossed, and every router picks its best path per prefix. `bgp-ebgp-fundamentals-fsm-session` tells the protocol's full story, and `bgp-primer` covers the basics.

**The problem.** A border router believes what its External BGP (eBGP) neighbors tell it. If a customer types the wrong prefix, or a peer passes on routes it learned from someone else, those routes enter your network. From there they leave again, out to your transit provider and the rest of the Internet. Request for Comments (RFC) 7454 recommends rules for received and advertised routes at every border, which protects a network and its peer even when one of them misconfigures ([RFC 7454 §6.2](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.2)).

**Policy was the point from the start.** BGP-2's specification says the AS path is enough to build a graph of AS connectivity, from which loops can be pruned and some policy decisions at the AS level enforced ([RFC 1163 §2](https://www.rfc-editor.org/rfc/rfc1163.html#section-2)). Yet many routers sent and accepted every route by default, a habit from the early Internet, when operators were permissive so that all networks could reach each other. As the Internet became more densely connected, one misbehaving neighbor could do far more harm. RFC 8212 changed the rule in July 2017: no route crosses an eBGP session without an explicit policy ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1); `bgp-ebgp-fundamentals-import-rfc8212` covers it).

**Filters came first, then tags.** In 1996, control over which routes went where was based on prefixes or on the `AS_PATH`. The US research backbone, the National Science Foundation Network (NSFNET), supported open research and education and called other uses, including for-profit activity, not acceptable, with some exceptions ([NSF, June 1992](https://discmaster.textfiles.com/view/13688/Internet%20Info%20CD-ROM%20(Walnut%20Creek)%20(1993).iso/info/nsfnet.txt)). Enforcing that took a complex policy database that generated huge prefix and AS-path filters, with requests mailed in and configurations built in weekly runs. RFC 1997 proposed **communities**, tags on groups of routes, so that policy could match the tag instead ([RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html)). This series uses both tools.

**The June 2019 leak.** A network in Pennsylvania used a product that split routes into more-specific pieces, so that Cloudflare's 104.20.0.0/20 became two /21s. The pieces leaked through a customer to Verizon, which passed them on, and routers that received them preferred them because they were more specific. Cloudflare reported losing about 15% of its global traffic at the worst point. Its account says that registry-built prefix lists would have stopped the routes, and so would a max-prefix limit at Verizon ([Cloudflare, 2019](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/)).

**Where this lab fits.** This is the first of four labs in the policy and communities series of the BGP module, after the best-path series (`multipath-ecmp`). It starts with the first question at any border: is this neighbor allowed to announce this route? The next labs tag routes by relationship (`communities-localpref`), stop leaks on the way out (`valley-free`), and let a customer steer its provider with tags (`customer-signaling`).

## Before you start

<!-- only: srl -->
- `bgp-best-path-multipath-ecmp`: the Border Gateway Protocol (BGP) decision process, `LOCAL_PREF`, and SR Linux / FRR routing policy.
<!-- /only -->
<!-- only: frr -->
- `bgp-best-path-multipath-ecmp-frr`: the Border Gateway Protocol (BGP) decision process, `LOCAL_PREF`, and FRR route-maps.
<!-- /only -->
- The reading lesson on policy and communities, or the same ideas from elsewhere: a router keeps what each neighbor sent apart from the routes it uses, and an UPDATE message can announce a route or withdraw it.

## Scenario

<!-- only: srl -->
You run **Autonomous System (AS) 65001**: `isp`, a regional Internet Service Provider (ISP) on Nokia SR Linux. It has three external BGP (eBGP) neighbors, all running FRRouting (FRR):
<!-- /only -->
<!-- only: frr -->
You run **Autonomous System (AS) 65001**: `isp`, a regional Internet Service Provider (ISP). It has three external BGP (eBGP) neighbors. Every router runs FRRouting (FRR):
<!-- /only -->

- `cust` (AS 65100), a paying customer
- `peer` (AS 65200), a settlement-free peer: you swap traffic for free
- `transit` (AS 65300), your upstream provider, which you pay

<!-- only: srl -->
Right now every import policy on `isp` simply accepts. Two bad routes get in: a prefix `cust` doesn't own (`198.18.99.0/24`), and a third party's route that `peer` passes on (`198.51.201.0/24`, `AS_PATH [65200, 65999]`). Your job is to lock down ingress with a prefix-set and an AS-path regular expression.
<!-- /only -->
<!-- only: frr -->
Right now every import policy on `isp` simply accepts. Two bad routes get in: a prefix `cust` doesn't own (`198.18.99.0/24`), and a third party's route that `peer` passes on (`198.51.201.0/24`, `AS_PATH [65200, 65999]`). Your job is to lock down ingress with a prefix list and an AS-path regular expression.
<!-- /only -->

| Node | Platform | Role / AS | Key prefixes / links |
|---|---|---|---|
<!-- only: srl -->
| `isp` | SR Linux | Regional ISP, AS 65001 | `e1-1` → `cust`, `e1-2` → `peer`, `e1-3` → `transit` |
<!-- /only -->
<!-- only: frr -->
| `isp` | FRR | Regional ISP, AS 65001 | `eth1` → `cust`, `eth2` → `peer`, `eth3` → `transit` |
<!-- /only -->
| `cust` | FRR | Customer, AS 65100 | `192.168.1.0/24` (`h1`), `198.51.100.0/24`, `198.51.101.0/24`, rogue `198.18.99.0/24` |
| `peer` | FRR | Peer, AS 65200 | `192.168.2.0/24` (`h2`), `198.51.200.0/24`, leaked `198.51.201.0/24` (`65200 65999`) |
| `transit` | FRR | Transit, AS 65300 | `203.0.113.0/24`, backup `198.51.200.0/24` |

## Concepts for this lab

This lab puts that check first: is this neighbor allowed to announce the route? Only then does preference matter.

In this lab two routes fail that check:

| Route | Sent by | What's wrong |
|---|---|---|
| `198.18.99.0/24` | `cust` | `cust` doesn't own it: a typo, or a hijack of another network's addresses |
| `198.51.201.0/24`, `AS_PATH [65200, 65999]` | `peer` | It belongs to AS 65999. `peer` learned it and passed it on: a leak |

<!-- only: srl -->
**How a policy decides.** An SR Linux `import-policy` is a list of numbered statements. `isp` tries them top to bottom and stops at the first statement that matches. That statement's action, `accept` or `reject`, decides the route. A route that matches no statement gets the policy's `default-action`. Set that to `reject` and the policy becomes an **allowlist**: only what you named gets in.
<!-- /only -->
<!-- only: frr -->
**How a policy decides.** In FRR a routing policy is a **route-map**: a list of numbered sequences such as `permit 10` or `deny 20`. `isp` tries them lowest number first. It stops at the first sequence whose `match` lines all succeed, and that sequence's `permit` or `deny` decides the route. A route that matches no sequence hits the route-map's **implicit deny** at the end. So a route-map is an **allowlist**: only what you named gets in.
<!-- /only -->

<!-- only: srl -->
**Match 1: a prefix-set.** This is a list of allowed prefixes. Each entry is a base prefix plus the mask lengths you allow, its **mask-length-range**: `exact`, or a range such as `/22`–`/24`. For example, `192.168.1.0/24 exact` admits `192.168.1.0/24` and nothing else. It rejects the broader aggregate `192.168.0.0/23` and the more-specific hijack `192.168.1.0/25`.
<!-- /only -->
<!-- only: frr -->
**Match 1: a prefix list.** This is a list of allowed prefixes. Each line is a base prefix plus, optionally, a range of mask lengths (`ge` and `le`). With neither, the match is exact. For example, `permit 192.168.1.0/24` admits `192.168.1.0/24` and nothing else. It rejects the broader aggregate `192.168.0.0/23` and the more-specific hijack `192.168.1.0/25`. `permit 192.168.0.0/22 le 24` would admit anything from `/22` to `/24` inside it.
<!-- /only -->

Operators don't have to type these lists by hand. RFC 7454 describes building them with scripts from Internet Routing Registry (IRR) records ([RFC 7454 §6.1.2.2.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.2.2.1)), and it separately recommends checking routes against Resource Public Key Infrastructure (RPKI) Route Origin Authorizations (ROAs) ([RFC 7454 §6.1.2.2.2](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.2.2.2)).

<!-- only: srl -->
**Match 2: an AS-path regular expression.** An `as-path-set` holds a regular expression. `isp` writes the route's `AS_PATH` as a string of AS numbers, such as `"65200"` or `"65200 65999"`, and tests it. Anchors do the work: `^` means "start of the path" and `$` means "end of the path". So `^65200$` matches only `[65200]`: a route `peer` originated itself, with no prepends. It rejects `[65200, 65999]`.
<!-- /only -->
<!-- only: frr -->
**Match 2: an AS-path regular expression.** A `bgp as-path access-list` holds a Portable Operating System Interface (POSIX) regular expression. `isp` writes the route's `AS_PATH` as a string of AS numbers, such as `"65200"` or `"65200 65999"`, and tests it. Anchors do the work: `^` means "start of the path" and `$` means "end of the path".
<!-- /only -->

<!-- only: srl -->
By default SR Linux 25.10 matches in `asn` mode, one whole AS number at a time, so `65200` can't match part of `165200`. FRR matches character by character instead; the Part's first fold compares them.
<!-- /only -->
<!-- only: frr -->
| Expression | Matches |
|---|---|
| `^65200$` | only `[65200]`: a route `peer` originated itself, with no prepends. It rejects `[65200, 65999]` |
| `^$` | routes originated locally (an empty path) |
| `^65200( 65200)*$` | `peer`'s own routes, prepended or not |
| `_65999_` | AS 65999 anywhere in the path |

FRR offers `_` as a boundary. In FRR it matches a space, a comma, a brace, a parenthesis, or the start or end of the string.
<!-- /only -->

**Which filter for which neighbor.** It follows the business relationship.

<!-- only: srl -->
- `cust` is single-homed and owns three prefixes: `192.168.1.0/24`, `198.51.100.0/24` and `198.51.101.0/24`. An exact prefix-set (`cust-prefixes`) is the strictest gate. It catches typos and unauthorized subnets such as `198.18.99.0/24` at once.
<!-- /only -->
<!-- only: frr -->
- `cust` is single-homed and owns three prefixes: `192.168.1.0/24`, `198.51.100.0/24` and `198.51.101.0/24`. An exact prefix list (`cust-prefixes`) is the strictest gate. It catches typos and unauthorized subnets such as `198.18.99.0/24` at once.
<!-- /only -->
- A peer may add or renumber prefixes behind its AS, which makes a fixed prefix list hard to keep true. This lab matches its AS path instead: `^65200$` for a peer with no customers of its own, or an IRR-generated `AS-SET` (a registered list of the peer's AS and its customers' ASes) for one that has customers.

For a peer, RFC 7454 asks at least that the first AS in the path be the peer's ([§9](https://www.rfc-editor.org/rfc/rfc7454.html#section-9)). It also calls for prefix filters ([§6.2.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.2.1)) and a max-prefix limit, a cap on how many routes the neighbor may send ([§8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8)). The lab's aim is that together they stop the peer leaking a third party's routes, such as `[65200, 65999]`.

<!-- only: srl -->
**Neither filter is enough alone.** `^65200$` stops `peer` passing on AS 65999's routes. It can't stop `peer` announcing someone else's prefix as if it originated it, from AS 65200. A prefix-set alone doesn't check the ASes in the path. RFC 7454 recommends layering them: prefix filters (§6), max-prefix limits (§8), AS-path filters (§9) and RPKI Route Origin Validation (ROV) (§6.1.2.2.2).
<!-- /only -->
<!-- only: frr -->
**Neither filter is enough alone.** `^65200$` stops `peer` passing on AS 65999's routes. It can't stop `peer` announcing someone else's prefix as if it originated it, from AS 65200. A prefix list alone doesn't check the ASes in the path. RFC 7454 recommends layering them: prefix filters (§6), max-prefix limits (§8), AS-path filters (§9) and RPKI Route Origin Validation (ROV) (§6.1.2.2.2).
<!-- /only -->

<!-- only: srl -->
**Why not a strict prefix-set for everyone?** Because someone has to keep it true. From a customer, RFC 7454 says to accept only its own prefixes and discard the rest ([RFC 7454 §6.2.2.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.2.2.1)). The RFC allows an exception when a customer has too many prefixes to list.
<!-- /only -->
<!-- only: frr -->
**Why not a strict prefix list for everyone?** Because someone has to keep it true. From a customer, RFC 7454 says to accept only its own prefixes and discard the rest ([RFC 7454 §6.2.2.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.2.2.1)). The RFC allows an exception when a customer has too many prefixes to list.
<!-- /only -->

A large peer is harder. A filter built from registry data can add tens of thousands of configuration lines for some important peers ([RFC 7454 §6.1.2.2.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.2.2.1)), and registries have missing and wrong entries. A list that is out of date blocks good routes. So for peers the RFC describes a loose option as well as a strict one, and warns the reader to check that the solution is not worse than the problem ([RFC 7454 §6.2.1.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.2.1.1)).

**Why the length counts.** Routers prefer the more specific of two routes, so a leaked piece of a prefix beats the whole. In 2019 two /21 halves of Cloudflare's 104.20.0.0/20 leaked to the Internet that way (the Introduction tells the story). An exact match, as in this lab, refuses such pieces.

<!-- only: srl -->
**A policy change doesn't reset the session.** When you commit, SR Linux keeps both Transmission Control Protocol (TCP) sessions up. It re-checks the routes it already received against the new policies. A route that now fails leaves `isp`'s route table and Forwarding Information Base (FIB), and `isp` sends BGP `UPDATE` withdrawals so its other neighbors forget it too. The Part shows where a rejected route ends up. See `bgp-reading-policy-and-communities` for the full regex table and community architecture.
<!-- /only -->
<!-- only: frr -->
**A policy change doesn't reset the session.** FRR keeps both Transmission Control Protocol (TCP) sessions up. `isp` has `soft-reconfiguration inbound` on every neighbor, so it keeps an unfiltered copy of what each neighbor sent. When a route-map changes, it simply re-runs it over that copy. A route that now fails leaves `isp`'s BGP table and Forwarding Information Base (FIB), and `isp` sends BGP `UPDATE` withdrawals so its other neighbors forget it too. The Part shows where a rejected route ends up. See `bgp-reading-policy-and-communities` for the full regex table and community architecture.
<!-- /only -->

## Prefix filters and AS-path regular expressions

Task 1 builds the two checks from the Concepts:

<!-- only: srl -->
- **Prefix-set `cust-prefixes`** permits only `192.168.1.0/24`, `198.51.100.0/24` and `198.51.101.0/24`. Anything else from `cust`, such as `198.18.99.0/24`, hits `default-action reject`.
- **AS-path set `peer-only`** holds `^65200$`. It accepts `[65200]` and rejects any multi-AS path such as `[65200, 65999]`.
<!-- /only -->
<!-- only: frr -->
- **Prefix list `cust-prefixes`** permits only `192.168.1.0/24`, `198.51.100.0/24` and `198.51.101.0/24`. Anything else from `cust`, such as `198.18.99.0/24`, falls through to the route-map's implicit deny.
- **AS-path access list `peer-only`** holds `^65200$`. It accepts `[65200]` and rejects any multi-AS path such as `[65200, 65999]`.
<!-- /only -->

<!-- only: srl -->
Step through the routes `cust` and `peer` send, and how each check treats them once Task 1 is in place:
<!-- /only -->
<!-- only: frr -->
Every route-map on `isp` starts wide open. `import-cust`, `import-peer` and the others each hold a single `permit 100` with no `match` lines, so everything is accepted. Inspect what that lets in:
<!-- /only -->

<!-- only: srl -->
```show
title: Two checks at isp's ingress
text: Simulated. What import-cust and import-peer will do after Task 1.
tables:
  "isp: import result":
    columns: [prefix, from, AS_PATH, result]
    rows: []
simulate:
  - caption: cust announces its three owned prefixes and 198.18.99.0/24, which it doesn't own. import-cust checks each prefix against cust-prefixes.
    send: [{from: cust, to: isp, label: "4 prefixes, AS_PATH 65100", color: "#2b8a3e"}]
    ports: {isp:e1-1: {text: cust-prefixes, tone: info}}
    tables: {"isp: import result": {set: [["192.168.1.0/24", cust, "65100", accept], ["198.51.100.0/24", cust, "65100", accept], ["198.51.101.0/24", cust, "65100", accept]]}}
  - caption: 198.18.99.0/24 misses the allowlist and falls through to default-action reject.
    send: [{from: cust, to: isp, label: "198.18.99.0/24", color: "#c92a2a", drop: "not in cust-prefixes"}]
    tables: {"isp: import result": {set: [["198.18.99.0/24", cust, "65100", "reject (default)"]]}}
  - caption: peer announces its own 192.168.2.0/24 with AS_PATH 65200. It matches ^65200$ exactly, so import-peer accepts it.
    send: [{from: peer, to: isp, label: "192.168.2.0/24 65200", color: "#2b8a3e"}]
    ports: {isp:e1-2: {text: "^65200$", tone: info}}
    tables: {"isp: import result": {set: [["192.168.2.0/24", peer, "65200", accept]]}}
  - caption: peer also passes on 198.51.201.0/24 with AS_PATH 65200 65999, a third party's route. 65999 follows 65200, so ^65200$ fails and the route is rejected.
    send: [{from: peer, to: isp, label: "198.51.201.0/24 65200 65999", color: "#c92a2a", drop: "fails ^65200$"}]
    tables: {"isp: import result": {set: [["198.51.201.0/24", peer, "65200 65999", "reject (default)"]]}}
```
<!-- /only -->
<!-- only: frr -->
```on:isp
show bgp ipv4 unicast
```
<!-- /only -->

<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-protocol.html
sros:
  cmd: show router bgp routes
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```
<!-- /only -->

<!-- only: srl -->
After Task 1 we read each prefix's detail on `isp`:
<!-- /only -->
<!-- only: frr -->
```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   10.0.1.1                 0             0 65100 i
 *>  192.168.2.0/24   10.0.2.1                 0             0 65200 i
 *>  198.18.99.0/24   10.0.1.1                 0             0 65100 i
 *>  198.51.100.0/24  10.0.1.1                 0             0 65100 i
 *>  198.51.101.0/24  10.0.1.1                 0             0 65100 i
 *>  198.51.200.0/24  10.0.2.1                 0             0 65200 i
 *                    10.0.3.1                 0             0 65300 i
 *>  198.51.201.0/24  10.0.2.1                 0             0 65200 65999 i
 *>  203.0.113.0/24   10.0.3.1                 0             0 65300 i
```
<!-- /only -->

<!-- only: srl -->
```show
title: "Two checks at isp's ingress, in isp's own words"
text: Each announcement from cust and peer, the check it met, and the status isp printed after Task 1.
simplifies: The copies that came back through peer and transit with isp's own AS 65001 in the path are left out; isp rejects those as As_Loop, filter or no filter.
scene:
  type: table
  from: "bgp-policy-communities-ingress-filters, VM run after Task 1, isp route detail per prefix"
tables:
  "isp: what came in":
    columns: [prefix, from, AS path, check, isp printed]
    rows:
      - ["192.168.1.0/24", cust, "65100", "in cust-prefixes", "?"]
      - ["198.51.100.0/24", cust, "65100", "in cust-prefixes", "?"]
      - ["198.51.101.0/24", cust, "65100", "in cust-prefixes", "?"]
      - ["198.18.99.0/24", cust, "65100", "not in cust-prefixes", "?"]
      - ["192.168.2.0/24", peer, "65200", "matches ^65200$", "?"]
      - ["198.51.201.0/24", peer, "65200 65999", "fails ^65200$", "?"]
simulate:
  - caption: "import-cust checks each of cust's prefixes against the allowlist cust-prefixes. Its three own prefixes are listed and become Best,Valid,Used. 198.18.99.0/24 isn't, falls through to default-action reject, and isp keeps it with an empty status: Rejected_Route."
    tables: {"isp: what came in": {set: [["192.168.1.0/24", cust, "65100", "in cust-prefixes", "Best,Valid,Used"], ["198.51.100.0/24", cust, "65100", "in cust-prefixes", "Best,Valid,Used"], ["198.51.101.0/24", cust, "65100", "in cust-prefixes", "Best,Valid,Used"], ["198.18.99.0/24", cust, "65100", "not in cust-prefixes", "<> Rejected_Route"]]}}
    mark: {"isp: what came in": {"198.18.99.0/24": {check: bad, isp printed: bad}}}
  - caption: "import-peer checks the AS path instead. peer's own 192.168.2.0/24 has the path 65200 and matches ^65200$. The third party's 198.51.201.0/24 arrives as 65200 65999: 65999 follows 65200, the expression fails, and the route is rejected."
    tables: {"isp: what came in": {set: [["192.168.2.0/24", peer, "65200", "matches ^65200$", "Best,Valid,Used"], ["198.51.201.0/24", peer, "65200 65999", "fails ^65200$", "<> Rejected_Route"]]}}
    mark: {"isp: what came in": {"198.51.201.0/24": {check: bad, isp printed: bad}, "192.168.2.0/24": ok}}
```
<!-- /only -->
<!-- only: frr -->
Both bad routes are best paths: `198.18.99.0/24` from `cust`, and `198.51.201.0/24` from `peer` with `AS_PATH 65200 65999`. Every export route-map is open too, so `isp` passes them on to all its neighbors. `transit` now reaches `198.51.201.0/24` through you.
<!-- /only -->

<!-- only: srl -->
Inspect the current leaks on `peer` and `transit` before changing anything:
<!-- /only -->
<!-- only: frr -->
Step through the routes `cust` and `peer` send, and how each check will treat them once Task 1 is in place:
<!-- /only -->

<!-- only: srl -->
```on:peer
show bgp ipv4 unicast
```
<!-- /only -->
<!-- only: frr -->
```show
title: Two checks at isp's ingress
text: Simulated. What import-cust and import-peer will do after Task 1.
tables:
  "isp: import result":
    columns: [prefix, from, AS_PATH, result]
    rows: []
simulate:
  - caption: cust announces its three owned prefixes and 198.18.99.0/24, which it doesn't own. import-cust checks each prefix against cust-prefixes.
    send: [{from: cust, to: isp, label: "4 prefixes, AS_PATH 65100", color: "#2b8a3e"}]
    ports: {isp:eth1: {text: cust-prefixes, tone: info}}
    tables: {"isp: import result": {set: [["192.168.1.0/24", cust, "65100", accept], ["198.51.100.0/24", cust, "65100", accept], ["198.51.101.0/24", cust, "65100", accept]]}}
  - caption: 198.18.99.0/24 misses the allowlist and falls through to the route-map's implicit deny.
    send: [{from: cust, to: isp, label: "198.18.99.0/24", color: "#c92a2a", drop: "not in cust-prefixes"}]
    tables: {"isp: import result": {set: [["198.18.99.0/24", cust, "65100", "deny (implicit)"]]}}
  - caption: peer announces its own 192.168.2.0/24 with AS_PATH 65200. It matches ^65200$ exactly, so import-peer accepts it.
    send: [{from: peer, to: isp, label: "192.168.2.0/24 65200", color: "#2b8a3e"}]
    ports: {isp:eth2: {text: "^65200$", tone: info}}
    tables: {"isp: import result": {set: [["192.168.2.0/24", peer, "65200", accept]]}}
  - caption: peer also passes on 198.51.201.0/24 with AS_PATH 65200 65999, a third party's route. 65999 follows 65200, so ^65200$ fails and the route is rejected.
    send: [{from: peer, to: isp, label: "198.51.201.0/24 65200 65999", color: "#c92a2a", drop: "fails ^65200$"}]
    tables: {"isp: import result": {set: [["198.51.201.0/24", peer, "65200 65999", "deny (implicit)"]]}}
```
<!-- /only -->

<!-- only: srl -->
```on:transit
show bgp ipv4 unicast
```
<!-- /only -->
<!-- only: frr -->
**Predict:** Once `import-cust` and `import-peer` permit only what their filters match, will `198.18.99.0/24` and `198.51.201.0/24` still appear in `isp`'s BGP table? Will they still appear in `received-routes`, the copy of what `peer` sent?
<!-- /only -->

<!-- only: srl -->
The leaks have already spread. `peer` holds `198.18.99.0/24` and `203.0.113.0/24` via `isp`. `transit` holds `192.168.2.0/24` and `198.51.201.0/24` (`65001 65200 65999`) via `isp`.
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `isp`, define prefix list `cust-prefixes` (`192.168.1.0/24`, `198.51.100.0/24`, `198.51.101.0/24`) and AS-path access list `peer-only` (`^65200$`). Then give `import-cust` and `import-peer` a `permit 10` that matches them. Delete the catch-all `permit 100`, so anything else hits the implicit deny:
<!-- /only -->

<!-- only: srl -->
On `isp`, `show network-instance default protocols bgp neighbor` sums up each session as
`[Rx/Active/Tx]`: routes received, routes in use, routes sent. Before Task 1, one run read
`[12/4/8]` for `cust`, `[12/3/9]` for `peer` and `[12/1/11]` for `transit`.
<!-- /only -->
<!-- only: frr -->
```on:isp
configure terminal
ip prefix-list cust-prefixes seq 10 permit 192.168.1.0/24
ip prefix-list cust-prefixes seq 20 permit 198.51.100.0/24
ip prefix-list cust-prefixes seq 30 permit 198.51.101.0/24
bgp as-path access-list peer-only seq 10 permit ^65200$
route-map import-cust permit 10
 match ip address prefix-list cust-prefixes
exit
no route-map import-cust permit 100
route-map import-peer permit 10
 match as-path peer-only
exit
no route-map import-peer permit 100
end
```
<!-- /only -->

<!-- only: srl -->
Each neighbor sends `isp` 12 routes, but most of them are `isp`'s own routes coming back. An FRR
neighbor re-advertises everything it learned to every eBGP peer, even the one it learned it from,
with `65001` in the path. `isp` refuses those as AS-path loops (RFC 4271 §9.1.2). That is why only
4, 3 and 1 routes are active. Rx counts what arrived, not what was usable.
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    ip prefix-list cust-prefixes permit 192.168.1.0/24
    ip prefix-list cust-prefixes permit 198.51.100.0/24
    ip prefix-list cust-prefixes permit 198.51.101.0/24
    ip as-path access-list 10 permit ^65200$
    route-map import-peer permit 10
     match as-path 10
    router bgp 65001
     neighbor 10.0.1.1 prefix-list cust-prefixes in
     neighbor 10.0.2.1 route-map import-peer in
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-external-sp-0.html
junos:
  cmd: |
    # Junos matches the whole AS path, so "65200" means exactly 65200
    set policy-options as-path peer-only "65200"
    set policy-options policy-statement import-peer term 1 from as-path peer-only
    set policy-options policy-statement import-peer term 1 then accept
    set policy-options policy-statement import-peer term 2 then reject
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/example/policy-as-path-regular-expressions.html
```
<!-- /only -->

<!-- only: srl -->
**Predict:** Once `import-cust` and `import-peer` switch to `default-action reject`, will `198.18.99.0/24` and `198.51.201.0/24` still be in `isp`'s route table? Will BGP still remember that they arrived?
<!-- /only -->
<!-- only: frr -->
Verify that both `198.18.99.0/24` and `198.51.201.0/24` vanished from `isp`'s BGP table, though `peer` still sends the leak:
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `isp` (SR Linux), define `prefix-set cust-prefixes` (`192.168.1.0/24`, `198.51.100.0/24`, `198.51.101.0/24`, `exact`) and `as-path-set peer-only` (`^65200$`). Then enforce them in `import-cust` and `import-peer`, with `default-action policy-result reject`:
<!-- /only -->
<!-- only: frr -->
```on:isp
show bgp ipv4 unicast
show bgp ipv4 unicast neighbors 10.0.2.1 received-routes
show bgp summary
```
<!-- /only -->

<!-- only: srl -->
```on:isp
enter candidate
set / routing-policy prefix-set cust-prefixes prefix 192.168.1.0/24 mask-length-range exact
set / routing-policy prefix-set cust-prefixes prefix 198.51.100.0/24 mask-length-range exact
set / routing-policy prefix-set cust-prefixes prefix 198.51.101.0/24 mask-length-range exact
set / routing-policy as-path-set peer-only as-path-set-member [ "^65200$" ]
set / routing-policy policy import-cust statement 10 match prefix prefix-set cust-prefixes
set / routing-policy policy import-cust statement 10 action policy-result accept
set / routing-policy policy import-cust default-action policy-result reject
set / routing-policy policy import-peer statement 10 match bgp as-path as-path-set peer-only
set / routing-policy policy import-peer statement 10 action policy-result accept
set / routing-policy policy import-peer default-action policy-result reject
commit now
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    show ip bgp
    show ip bgp neighbors 10.0.2.1 received-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route receive-protocol bgp 10.0.2.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp neighbor 10.0.2.1 received-routes
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: |
    ip as-path access-list 1 permit ^65200$
    ip prefix-list CUST-PREFIXES seq 10 permit 192.168.1.0/24
    ip prefix-list CUST-PREFIXES seq 20 permit 198.51.100.0/24
    ip prefix-list CUST-PREFIXES seq 30 permit 198.51.101.0/24
    # then on the neighbors, under address-family ipv4 unicast:
    #  neighbor CUST prefix-list CUST-PREFIXES in
    #  neighbor PEER filter-list 1 in
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-external-sp-0.html
junos:
  cmd: |
    # Junos AS-path regexes match the whole path, so "65200" = ^65200$
    set policy-options as-path peer-only "65200"
    set policy-options policy-statement import-peer term 1 from as-path peer-only
    set policy-options policy-statement import-peer term 1 then accept
    set policy-options policy-statement import-peer term 2 then reject
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/example/policy-as-path-regular-expressions.html
sros:
  cmd: |
    /configure policy-options as-path "peer-only" expression "65200"
    /configure policy-options policy-statement "import-peer" entry 10 from as-path name "peer-only"
    /configure policy-options policy-statement "import-peer" entry 10 action action-type accept
    /configure policy-options policy-statement "import-peer" default-action action-type reject
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/route-policies.html
```
<!-- /only -->
<!-- only: frr -->
```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   10.0.1.1                 0             0 65100 i
 *>  192.168.2.0/24   10.0.2.1                 0             0 65200 i
 *>  198.51.100.0/24  10.0.1.1                 0             0 65100 i
 *>  198.51.101.0/24  10.0.1.1                 0             0 65100 i
 *>  198.51.200.0/24  10.0.2.1                 0             0 65200 i
 *                    10.0.3.1                 0             0 65300 i
 *>  203.0.113.0/24   10.0.3.1                 0             0 65300 i
```
<!-- /only -->

<!-- only: srl -->
Now look at both routes on `isp`: first the route table, then BGP's detail view of each:
<!-- /only -->
<!-- only: frr -->
```text
     Network          Next Hop            Metric LocPrf Weight Path
 *> 192.168.1.0/24   10.0.2.1                               0 65200 65001 65100 i
 *> 192.168.2.0/24   10.0.2.1                 0             0 65200 i
 *> 198.51.100.0/24  10.0.2.1                               0 65200 65001 65100 i
 *> 198.51.101.0/24  10.0.2.1                               0 65200 65001 65100 i
 *> 198.51.200.0/24  10.0.2.1                 0             0 65200 i
 *> 198.51.201.0/24  10.0.2.1                 0             0 65200 65999 i
 *> 203.0.113.0/24   10.0.2.1                               0 65200 65001 65300 i

Total number of prefixes 7 (5 filtered)

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65100        18        15       10    0    0 00:01:18            3        6 cust
10.0.2.1        4      65200        18        15       10    0    0 00:01:18            2        6 peer
10.0.3.1        4      65300        14        15       10    0    0 00:01:17            2        6 transit
```
<!-- /only -->

<!-- only: srl -->
```on:isp
show network-instance default route-table ipv4-unicast summary
show network-instance default protocols bgp routes ipv4 prefix 198.18.99.0/24 detail
show network-instance default protocols bgp routes ipv4 prefix 198.51.201.0/24 detail
```
<!-- /only -->
<!-- only: frr -->
**Reading the three outputs.** The first, `show bgp ipv4 unicast`, no longer lists either bad route.
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show bgp ipv4 unicast
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
junos:
  cmd: show route protocol bgp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-peering-sessions.html
sros:
  cmd: show router bgp routes
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1224-ebgp-def-reject-policy-md-cli.html
```
<!-- /only -->
<!-- only: frr -->
The second, `received-routes`, is the raw `Adj-RIB-In` (Adjacent Routing Information Base, In) that `soft-reconfiguration inbound` keeps. `198.51.201.0/24` is still there, with its `65200 65999` path. Don't be misled by the `*>` markers in this view: they describe the stored copy, not the BGP table.
<!-- /only -->

<!-- only: srl -->
Both routes are gone from the route table, yet BGP's detail view still lists them, marked `Invalid Reason : Rejected_Route`. Step through where each route ends up on `isp`: BGP keeps every one it received, but only the accepted ones reach the route table:
<!-- /only -->
<!-- only: frr -->
The `(5 filtered)` count at its end tells you how many of the seven your policy, or loop detection, dropped. They are the leak, plus four routes that `peer` simply echoed back with `65001` already in the path (`65200 65001 65100`). FRR advertises its best routes to every eBGP neighbor, even the one it learned them from. (FRR's sender-side check, `neighbor PEER sender-as-path-loop-detection`, is off by default.) The receiver drops them because it finds its own AS in the `AS_PATH`: loop detection.
<!-- /only -->

<!-- only: srl -->
```show
title: Ingress filters drop unauthorized prefixes and third-party AS leaks at the border
text: After Task 1, isp admits only cust's authorized prefixes and peer's directly originated ^65200$ routes into Loc-RIB.
tables:
  "isp":
    columns: [prefix, in BGP, route table]
    rows: []
simulate:
  - caption: cust's 198.18.99.0/24 arrives and is kept in BGP. import-cust finds it missing in cust-prefixes, so default-action reject marks it Rejected_Route and it never reaches the route table.
    send:
      - {from: cust, to: isp, label: "198.18.99.0/24 (REJECT)", color: "#c92a2a", drop: "not in cust-prefixes", pdu: {proto: BGP UPDATE, NLRI: 198.18.99.0/24, AS_PATH: "65100", NEXT_HOP: 10.0.1.1}, tag: [NLRI]}
    tables: {"isp": {set: [["198.18.99.0/24", "rejected", "no"]]}}
  - caption: cust's 192.168.1.0/24 is on the allowlist, so it is stored and accepted.
    send:
      - {from: cust, to: isp, label: "192.168.1.0/24 (ACCEPT)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65100", NEXT_HOP: 10.0.1.1}, tag: [NLRI]}
    tables: {"isp": {set: [["192.168.1.0/24", "accepted", "yes"]]}}
  - caption: peer's 198.51.201.0/24 carries AS_PATH 65200 65999, a route peer learned from someone else. It is kept, but ^65200$ fails, so it is marked Rejected_Route and stays out of the route table.
    send:
      - {from: peer, to: isp, label: "198.51.201.0/24 [65200 65999] (REJECT)", color: "#c92a2a", drop: "fails ^65200$", pdu: {proto: BGP UPDATE, NLRI: 198.51.201.0/24, AS_PATH: 65200 65999, NEXT_HOP: 10.0.2.1}, tag: [NLRI, AS_PATH]}
    tables: {"isp": {set: [["198.51.201.0/24", "rejected", "no"]]}}
  - caption: peer's own 192.168.2.0/24, AS_PATH 65200, matches ^65200$ exactly and is accepted. The route table holds only the accepted routes; BGP's detail view still lists the rejected two, with Invalid Reason Rejected_Route.
    send:
      - {from: peer, to: isp, label: "192.168.2.0/24 [65200] (ACCEPT)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS_PATH: "65200", NEXT_HOP: 10.0.2.1}, tag: [NLRI, AS_PATH]}
    tables: {"isp": {set: [["192.168.2.0/24", "accepted", "yes"]]}}
```
<!-- /only -->
<!-- only: frr -->
The third, `show bgp summary`, counts in `PfxRcd` only what passed: `3` from `cust` and `2` from `peer`.

Step through where each route ends up on `isp`: every one is kept in `received-routes`, but only the accepted ones reach the BGP table:

```show
title: Ingress filters drop unauthorized prefixes and third-party AS leaks at the border
text: After Task 1, isp admits only cust's authorized prefixes and peer's directly originated ^65200$ routes into Loc-RIB.
tables:
  "isp":
    columns: [prefix, received-routes, BGP table]
    rows: []
simulate:
  - caption: cust's 198.18.99.0/24 arrives and is stored in Adj-RIB-In, so received-routes shows it. import-cust finds it missing in cust-prefixes, and the implicit deny keeps it out of the BGP table.
    send:
      - {from: cust, to: isp, label: "198.18.99.0/24 (DENY prefix-list)", color: "#c92a2a", drop: "not in cust-prefixes", pdu: {proto: BGP UPDATE, NLRI: 198.18.99.0/24, AS_PATH: "65100", NEXT_HOP: 10.0.1.1}, tag: [NLRI]}
    tables: {"isp": {set: [["198.18.99.0/24", "yes", "no"]]}}
  - caption: cust's 192.168.1.0/24 is on the allowlist, so it is stored and accepted.
    send:
      - {from: cust, to: isp, label: "192.168.1.0/24 (ACCEPT)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65100", NEXT_HOP: 10.0.1.1}, tag: [NLRI]}
    tables: {"isp": {set: [["192.168.1.0/24", "yes", "yes"]]}}
  - caption: peer's 198.51.201.0/24 carries AS_PATH 65200 65999, a route peer learned from someone else. It is stored, but ^65200$ fails, so it stays out of the BGP table.
    send:
      - {from: peer, to: isp, label: "198.51.201.0/24 [65200 65999] (REJECT)", color: "#c92a2a", drop: "fails ^65200$", pdu: {proto: BGP UPDATE, NLRI: 198.51.201.0/24, AS_PATH: 65200 65999, NEXT_HOP: 10.0.2.1}, tag: [NLRI, AS_PATH]}
    tables: {"isp": {set: [["198.51.201.0/24", "yes", "no"]]}}
  - caption: peer's own 192.168.2.0/24, AS_PATH 65200, matches ^65200$ exactly and is accepted. show bgp shows only the accepted routes; received-routes shows all of them.
    send:
      - {from: peer, to: isp, label: "192.168.2.0/24 [65200] (ACCEPT)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS_PATH: "65200", NEXT_HOP: 10.0.2.1}, tag: [NLRI, AS_PATH]}
    tables: {"isp": {set: [["192.168.2.0/24", "yes", "yes"]]}}
```
<!-- /only -->

### What happened

<!-- only: srl -->
BGP keeps what each neighbor sent in its `Adj-RIB-In` (Adjacent Routing Information Base, In). The routes it chose to use go into the `Loc-RIB` (Local RIB). When you committed, `isp` re-ran the new import policies over `Adj-RIB-In`. It didn't drop either TCP session: the neighbor table's `Uptime` kept counting through the commit, and captures on `peer` and `transit` show no new `OPEN`.
<!-- /only -->
<!-- only: frr -->
BGP keeps what each neighbor sent in its `Adj-RIB-In`. The routes it chose to use go into the `Loc-RIB` (Local RIB). When you changed the route-maps, `isp` re-ran them over `Adj-RIB-In`, without dropping either TCP session.
<!-- /only -->

<!-- only: srl -->
- `198.18.99.0/24` missed `cust-prefixes` and hit `default-action reject`.
<!-- /only -->
<!-- only: frr -->
- `198.18.99.0/24` missed `cust-prefixes` and hit the implicit deny.
<!-- /only -->
- `198.51.201.0/24` failed `^65200$`, because `65999` follows `65200`.

<!-- only: srl -->
Both routes left `Loc-RIB` and the FIB, and `isp` withdrew them from its other neighbors. Both stay in `Adj-RIB-In`, marked as rejected:
<!-- /only -->
<!-- only: frr -->
Both routes left `Loc-RIB` and the FIB, and `isp` withdrew them from its other neighbors. Both stay in `Adj-RIB-In`, visible only in `received-routes`:
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart LR
  IN["Adj-RIB-In<br/>from cust / peer"] --> MATCH{"Matches prefix-set<br/>or as-path-set?"}
  MATCH -->|Yes: accept| LOC["Loc-RIB & FIB<br/>(active route)"]
  MATCH -->|No: default reject| REJ["Stays in Adj-RIB-In<br/>Invalid: Rejected_Route"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  IN["Adj-RIB-In<br/>from cust / peer"] --> MATCH{"Matches prefix-list<br/>or as-path access list?"}
  MATCH -->|Yes: permit 10| LOC["Loc-RIB & FIB<br/>(active route)"]
  MATCH -->|No: implicit deny| REJ["Stays in Adj-RIB-In<br/>(received-routes only)"]
```
<!-- /only -->

<!-- only: srl -->
Keeping rejected routes is very useful in operations. You can see *what* a neighbor is trying to advertise, and *why* your policy dropped it, without a packet capture or a session reset.
<!-- /only -->
<!-- only: frr -->
Keeping rejected routes is very useful in operations. You can see *what* a neighbor is trying to advertise without a packet capture or a session reset.
<!-- /only -->

<!-- only: srl -->
The detail view for the leaked route, after Task 1:

```text
Network: 198.51.201.0/24
Received Paths: 1
  Path 1: <>
    Route source      : neighbor 10.0.2.1
    Route Preference  : MED is -, No LocalPref
    BGP next-hop      : 10.0.2.1
    Path              :  i [65200, 65999]
    ...
    Invalid Reason    : Rejected_Route
```

`Path 1: <>` is empty. An accepted route shows flags here, such as `<Best,Valid,Used,>`. Empty
means the path is stored, but nothing about it is used. `No LocalPref` follows from that: the
import policy that would have set one rejected the route. The route table
(`route-table ipv4-unicast summary`) keeps six BGP routes. Every one has preference `170`, SR
Linux's default for eBGP routes.

**What crossed the wire.** Captures on `peer:eth1` and `transit:eth1` during the commit caught
exactly two `UPDATE` messages from `isp`, two seconds apart in our run:

- to `peer`, a withdrawal of `198.18.99.0/24`;
- to `transit`, a withdrawal of `198.51.201.0/24` and `198.18.99.0/24` together.

About 50 milliseconds after each, the neighbor sent `isp` a withdrawal of its own for the same
prefixes. These were the echoed copies it had been offering back to `isp`. Once it had lost its own
route, it could no longer offer them.

A pure withdrawal is close to the smallest `UPDATE` there is (RFC 4271 §4.3 sets the minimum at 23 bytes). The one to `peer` is 27 bytes:
<!-- /only -->
<!-- only: frr -->
A withdrawal is close to the smallest `UPDATE` there is (RFC 4271 §4.3 sets the minimum at 23 bytes). For IPv4 unicast, RFC 4271 §4.3 puts withdrawn prefixes in their own field near the start of the message. FRR writes them there unless the session uses extended next hops (`subgroup_withdraw_packet()` in `bgpd/bgp_updgrp_packet.c`). Each prefix takes one length byte plus only as many address bytes as that length needs, so a `/24` costs 4 bytes. Laid out from the RFC, the withdrawal `isp` sends `peer` is 27 bytes:
<!-- /only -->

```figure
type: header
title: "UPDATE from isp to peer withdrawing 198.18.99.0/24"
note: "Layout from RFC 4271 §4.1, §4.3."
fields:
  - {name: Marker, bits: 128, value: "all ones", about: "16 bytes of 0xff in every BGP message"}
  - {name: Length, bits: 16, value: 27, about: "Whole message in bytes, header included"}
  - {name: Type, bits: 8, value: "2 (UPDATE)"}
  - {name: Withdrawn Routes Length, bits: 16, value: 4}
  - {name: Prefix length, bits: 8, value: 24, highlight: true}
  - {name: Prefix, bits: 24, value: "198.18.99", highlight: true, about: "Only as many bytes as the prefix length needs"}
  - {name: Total Path Attribute Length, bits: 16, value: 0, about: "No attributes and no new routes: a withdrawal only"}
```

<!-- only: srl -->
The one to `transit` is 31 bytes: the same 23 bytes of header and empty attributes, plus two
4-byte withdrawn prefixes.
<!-- /only -->
<!-- only: frr -->
There are no path attributes, because a withdrawal says only "forget this prefix": the receiver removes the route from its `Adj-RIB-In` and runs its own best-path selection again.
<!-- /only -->

```show
title: Rejected at import means withdrawn everywhere
text: Simulated. What isp's neighbors saw after Task 1.
simulate:
  - caption: Before Task 1, isp had passed 198.18.99.0/24 on to peer and 198.51.201.0/24 on to transit. Both were leaks.
    ports: {peer:eth1: {text: "has 198.18.99/24", tone: bad}, transit:eth1: {text: "has 198.51.201/24", tone: bad}}
  - caption: The new import policies drop both routes from isp's Loc-RIB. isp can't advertise what it no longer has, so it sends withdrawals.
    send:
      - {from: isp, to: peer, label: "WITHDRAW 198.18.99.0/24", color: "#c92a2a"}
      - {from: isp, to: transit, label: "WITHDRAW 198.51.201.0/24", color: "#c92a2a"}
    ports: {peer:eth1: {text: clean, tone: ok}, transit:eth1: {text: clean, tone: ok}}
  - caption: Both TCP sessions stayed up throughout. Only the routes changed.
```

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: AS-path regex delimiters across vendors</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: testing an AS-path regex before you apply it</summary>
<!-- /only -->

<!-- only: srl -->
SR Linux 25.10 puts the expression (`^65200$`) under `as-path-set <name> as-path-set-member`. By default (`regex-mode asn`) it matches one complete AS number at a time; `regex-mode character` matches character by character instead.
<!-- /only -->
<!-- only: frr -->
FRR can show you what a regular expression matches before you put it in a policy. `show bgp ipv4 unicast regexp ^65200$` lists the routes in the BGP table whose path matches. `show bgp as-path-access-list peer-only` prints the list you built.
<!-- /only -->

<!-- only: srl -->
FRR matches character by character. It supports the `_` boundary delimiter (`^65200$` or `_65200_`) in `bgp as-path access-list`. In FRR, `_` matches a space, a comma, a brace, a parenthesis, or the start or end of the string.
<!-- /only -->
<!-- only: frr -->
Other platforms spell the same expression differently. Nokia SR Linux puts it in an `as-path-set`, matched by default one complete AS number at a time (`regex-mode asn`, no `_`). Junos uses AS-number regular expressions in `as-path` definitions, where `.` matches a whole AS number rather than one character.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: prefix matching, bit by bit</summary>

A prefix filter answers two questions about each route: do its first *N* bits equal the filter's
base prefix, and is the route's own length inside the allowed range?

<!-- only: srl -->
**SR Linux `mask-length-range`.** A `prefix-set` entry is a base prefix plus a range of lengths.
`192.168.0.0/16 mask-length-range 16..24` matches any prefix whose first 16 bits are `192.168` and
whose own length is between 16 and 24: `192.168.0.0/16`, `192.168.1.0/24` and `192.168.4.0/22` all
match, `192.168.1.0/25` doesn't (too long) and `192.0.0.0/8` doesn't (too short). `exact` is
shorthand for "the base length only".
<!-- /only -->
<!-- only: frr -->
**FRR prefix-list `ge` / `le`.** A prefix-list line is a base prefix plus optional bounds on the
route's own length. `permit 192.168.0.0/16 le 24` matches any prefix whose first 16 bits are
`192.168` and whose length is 16 to 24: `192.168.0.0/16`, `192.168.1.0/24` and `192.168.4.0/22`
all match, `192.168.1.0/25` doesn't (too long). `ge 20 le 24` sets both ends. A line without
`ge`/`le` matches that one prefix and length only, as this lab's lines do. Lines are tried in
sequence order and the first match decides; a prefix that matches no line is denied.
<!-- /only -->

**Three classic mistakes:**

- **Too wide a range.** `0.0.0.0/0 le 32` (or `0.0.0.0/0 mask-length-range 0..32`) matches every
  IPv4 route there is.
- **Forgetting more-specifics.** A customer who owns `198.51.100.0/22` and may announce its `/24`s
  needs `198.51.100.0/22` with lengths 22 to 24. `exact` blocks the `/24`s; no upper bound lets a
  typo announce `/32`s.
- **Filtering the base but not the length.** Without a length check, `192.168.1.0/25` from a
  customer would pass a filter meant for `192.168.1.0/24` and, being more specific, win in every
  forwarding table that accepts it.

<!-- only: srl -->
SR Linux keeps rejected routes visible in `Adj-RIB-In` (`Rejected_Route`), which is exactly what you want for an audit like this.
<!-- /only -->
<!-- only: frr -->
With `soft-reconfiguration inbound`, FRR keeps the rejected routes in `received-routes`, so you can still see what the neighbor tried to send.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: where real filter data comes from, and what each check misses</summary>

**Internet Routing Registries.** Operators publish *route objects* ("prefix P may be originated by
AS X") and *AS-SETs* ("AS X and its customers") in databases such as RADb or the regional
registries' databases. Providers expand a customer's AS-SET with a tool such as `bgpq4` into a
prefix list and regenerate it on a schedule; RFC 7454 §6.1.2.2.1 suggests considering a daily refresh. The weakness is trust: a filter built from IRR data is only as
good as the registry's checks on who may create the objects.

**RPKI.** Route Origin Authorizations are signed by the
address holder, so they can't be forged the same way. ROV checks the
origin AS of each route against them (`inet-rpki-rov`). It still can't see the rest of the path.

**What each check stops, and what it misses:**

| Check | Stops | Misses |
|---|---|---|
| prefix list | wrong prefixes from this neighbor | a leak of a prefix the neighbor *is* allowed to send, via the wrong path |
| AS-path filter | third-party routes behind a peer | the peer originating someone else's prefix itself |
| max-prefix | a full-table leak | one bad prefix among good ones |
| ROV | wrong origin AS | a correct origin with a forged or leaked path |

**Max-prefix in practice.** Set it above what the neighbor is supposed to advertise, with some headroom to permit growth ([RFC 7454 §8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8)). Too tight, and a peer's
normal growth tears the session down; too loose, and a leak gets through before the limit bites.

</details>

```quiz
question: "`peer` announces `198.51.201.0/24` with AS_PATH `65200 65999`. Why does `^65200$` reject it?"
choices:
  - text: "The path must be exactly `65200` from start to end, and here `65999` follows"
    correct: true
    why: "`^` anchors the start and `$` the end, so only a path of AS 65200 alone matches. That's how directly originated routes are told apart from re-advertised ones."
  - text: "`65999` is a private AS number (ASN)"
    why: "The filter doesn't care which ASNs are private; it only compares the path text with the pattern."
  - text: "The prefix isn't in `cust-prefixes`"
    why: "`cust-prefixes` is applied in `import-cust`, on `cust`'s session. `import-peer` checks the AS_PATH."
```

```quiz
question: "What would `^65200$` do if `peer` announced `203.0.113.0/24`, a prefix it doesn't own, with AS_PATH `65200`?"
choices:
  - text: "Reject it, because AS 65200 doesn't own that prefix"
    why: "The filter has no idea who owns what. It sees a path of exactly `65200` and matches."
  - text: "Accept it"
    correct: true
    why: "An AS-path filter can't catch a peer announcing someone else's addresses as its own. That needs a prefix list or RPKI origin validation."
  - text: "Reject it, because `peer` already sends other prefixes"
    why: "Nothing limits a neighbor to the prefixes it sent before; a max-prefix cap counts them but doesn't name them."
```

## Summary

- A border router believes its eBGP neighbors, so the first question for each route is whether this neighbor may announce it at all.
<!-- only: srl -->
- A policy tries its rules in order and stops at the first match. A default action of reject turns it into an allowlist.
- A prefix-set checks the prefix and its length. An exact entry refuses both a wider aggregate and a more-specific piece.
<!-- /only -->
<!-- only: frr -->
- A policy tries its rules in order and stops at the first match. The route-map's implicit deny turns it into an allowlist.
- A prefix list checks the prefix and its length. An exact entry refuses both a wider aggregate and a more-specific piece.
<!-- /only -->
- An AS-path expression checks the path. Anchored at both ends, it accepts only routes the peer originated itself.
- Neither check is enough alone: the path filter can't see who owns a prefix, and the prefix filter doesn't check the path.
- You blocked the prefix the customer doesn't own and the third-party route the peer passed on. The sessions stayed up, and isp sent withdrawals to the neighbors that had the bad routes.
<!-- only: srl -->
- SR Linux keeps a rejected route in its BGP detail view, marked as rejected, so you can see what a neighbor tried to send.
<!-- /only -->
<!-- only: frr -->
- With soft reconfiguration inbound, FRR keeps the rejected routes in its received-routes view, so you can see what a neighbor tried to send.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Allowlist | A policy that accepts only what it names and rejects the rest | Concepts for this lab |
<!-- only: srl -->
| Prefix-set | The list of allowed prefixes, each exact or with a range of mask lengths | Concepts for this lab |
<!-- /only -->
<!-- only: frr -->
| Prefix list | The list of allowed prefixes, each exact or with a range of mask lengths | Concepts for this lab |
<!-- /only -->
| AS-path regular expression | A pattern tested against the route's list of AS numbers | Concepts for this lab |
| Anchors | The marks for the start and the end of the path, so the pattern must match all of it | Concepts for this lab |
| Max-prefix limit | A cap on how many routes a neighbor may send | Concepts for this lab |
| Adj-RIB-In | What each neighbor sent, kept apart from the routes in use | What happened |
| Withdrawal | An UPDATE that takes a route back | What happened |
<!-- only: srl -->
| Default action | What the policy does with a route that no statement matches | Concepts for this lab |
<!-- /only -->
<!-- only: frr -->
| Implicit deny | The unwritten last rule of a route-map: a route that matches nothing is denied | Concepts for this lab |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-policy-communities-ingress-filters
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-policy-communities-ingress-filters-frr
```
<!-- /only -->

## Security lens

- An AS-path filter like `^65200$` alone does not stop a peer from hijacking any prefix on the Internet by announcing it directly from its own AS (`AS_PATH [65200]`).
<!-- only: srl -->
- Without ingress prefix-sets and max-prefix limits, a single misconfigured customer can leak the full Internet table or hijack another customer's space.
- Notice it: inspect rejected and accepted routes with `show network-instance default protocols bgp routes ipv4 summary`.
- Stop it: combine prefix-sets generated from IRR/RPKI data, AS-path filters, and RPKI ROV (`inet-rpki-rov`).
<!-- /only -->
<!-- only: frr -->
- Without ingress prefix lists and max-prefix limits (`neighbor X maximum-prefix N`), a single misconfigured customer can leak the full Internet table or hijack another customer's space.
- Notice it: compare `show bgp ipv4 unicast neighbors <peer> received-routes` (what arrived) with `show bgp ipv4 unicast` (what you accepted).
- Stop it: combine prefix lists generated from IRR/RPKI data, AS-path filters, and RPKI ROV (`inet-rpki-rov`).
<!-- /only -->

## Further consideration

1. Why is an AS-path filter like `^65200$` alone not enough to stop a peer from hijacking a prefix? What can a malicious or misconfigured peer still announce with `AS_PATH [65200]`?
<!-- only: srl -->
2. How do operators keep customer prefix-sets up to date across hundreds of peers without manual edits?
<!-- /only -->
<!-- only: frr -->
2. How do operators keep customer prefix lists up to date across hundreds of peers without manual edits?
<!-- /only -->

## Reference

<!-- only: frr -->
- [RFC 4271 §4.1, §4.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3): BGP header and UPDATE layout, the Withdrawn Routes field and prefix encoding
- [FRR source, `bgpd/bgp_updgrp_packet.c`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_updgrp_packet.c): IPv4 unicast withdrawals written to the Withdrawn Routes field
<!-- /only -->
- [RFC 7454](https://www.rfc-editor.org/rfc/rfc7454.html): BGP Operations and Security: ingress prefix and AS-path filtering; §6.1.2.2.1 and §6.1.2.2.2, registry-built filters and RPKI; §6.2, §6.2.1.1 and §6.2.2.1, the peer and customer options; §8, maximum prefixes; §9, AS-path filtering
<!-- only: srl -->
- [Nokia SR Linux 25.10 Routing Policy Documentation](https://documentation.nokia.com/srlinux/): `prefix-set` and `as-path-set`
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): route table preference for eBGP routes, default 170
- [RFC 4271 §4.1, §4.3, §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3): message header, `UPDATE` layout with Withdrawn Routes, AS-path loop detection
- Live output from this lab (SR Linux 25.10.1 `isp`, FRR 10.4.1 neighbors): `show bgp ipv4 unicast` on `peer` and `transit`, `isp`'s neighbor table, route-table summary and route detail before and after Task 1, and `tcpdump` on `peer:eth1` and `transit:eth1` during the commit
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#as-path-access-lists): AS-path access lists and route-maps
<!-- /only -->
- [FRR source, bgpd/bgp_regex.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_regex.c): what FRR's `_` matches
<!-- only: srl -->
- [SR Linux 25.10 YANG, srl_nokia-routing-policy.yang](https://github.com/nokia/srlinux-yang-models): `as-path-set` `regex-mode` (`asn` default, `character`); srl_nokia-rib-bgp.yang `rejected-route`
<!-- /only -->
<!-- only: frr -->
- [FRR docs, neighbor PEER sender-as-path-loop-detection](https://docs.frrouting.org/en/latest/bgp.html): disabled by default
- [SR Linux 25.10 YANG, srl_nokia-routing-policy.yang](https://github.com/nokia/srlinux-yang-models): `regex-mode asn` default
- [Juniper, Understanding AS Path Regular Expressions for Use as Routing Policy Match Conditions](https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/policy-configuring-as-path-regular-expressions-to-use-as-routing-policy-match-conditions.html): `.` matches any single AS number
<!-- /only -->
- [bgpq4](https://github.com/bgp/bgpq4): a tool that builds filters from IRR data
- T. Strickx, ["How Verizon and a BGP Optimizer Knocked Large Parts of the Internet Offline Today"](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/), Cloudflare blog, 24 June 2019: the leaked more-specifics, and which filters would have stopped them (Introduction)
- K. Lougheed and Y. Rekhter, [A Border Gateway Protocol (BGP)](https://www.rfc-editor.org/rfc/rfc1163.html), RFC 1163, June 1990, §2: the AS path enough to prune loops and enforce some policy at the AS level (Introduction)
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html), July 2017: the history of permissive defaults (§1), and no eBGP import or export without an explicit policy (§3) (Introduction)
- R. Chandra, P. Traina and T. Li, ["BGP Communities Attribute"](https://www.rfc-editor.org/rfc/rfc1997.html), RFC 1997, August 1996: policy then based only on prefixes or AS_PATH, and the NSFNET AUP example with its weekly configuration runs (its sections Introduction and Examples) (Introduction)
- NSF, ["The NSFNET Backbone Services Acceptable Use Policy"](https://discmaster.textfiles.com/view/13688/Internet%20Info%20CD-ROM%20(Walnut%20Creek)%20(1993).iso/info/nsfnet.txt), June 1992, archived copy: backbone for open research and education; for-profit use not acceptable (Introduction)
