# Valley-free export policies (stopping the route leak)

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol between separately run networks, each an Autonomous System (AS), and every border applies a policy to the routes it accepts and sends. `bgp-ebgp-fundamentals-fsm-session` tells the protocol's full story, and `ingress-filters`, the first lab of this series, tells how routing policy and communities began.

**The problem.** In the previous lab (`communities-localpref`), `isp` tagged every inbound route with its relationship and set `LOCAL_PREF`. Its export policies still send every route to every neighbor. That means `isp` advertises `peer`'s routes to `transit`, and `transit`'s routes to `peer`.

Say `peer` now sends traffic for `203.0.113.0/24` (a `transit` route) through `isp`. `isp` pays its transit provider to carry traffic between two networks that pay `isp` nothing. The extra traffic can overload its own links ([Request for Comments (RFC) 7908 §3.1](https://www.rfc-editor.org/rfc/rfc7908.html#section-3.1)).

**Where the rule came from.** The export rule is older than the name for the problem. In 2001 Lixin Gao and Jennifer Rexford set out guidelines for what an AS exports and prefers, based on whether each neighbor is a customer, a peer or a provider ([Gao and Rexford, 2001, section V](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf)). A working definition of a **route leak** came in June 2016, when RFC 7908 described it as an announcement that travels beyond its intended scope, and noted that the intended scope is often defined by those same pairwise business relationships ([RFC 7908 §2](https://www.rfc-editor.org/rfc/rfc7908.html#section-2)).

**A leak in practice.** One example in the RFC is the Hathway-Airtel route leak of 336 Google prefixes, which caused widespread interruption of Google services in Europe and Asia. The RFC files it under Type 4: routes learned from a peer, leaked to the leaking AS's own transit provider ([RFC 7908 §3.4](https://www.rfc-editor.org/rfc/rfc7908.html#section-3.4)). That is the same mistake `isp` makes here with `peer`'s routes.

**Where this lab fits.** This is the third of four labs in the policy and communities series of the BGP module. `ingress-filters` checked what comes in, and `communities-localpref` tagged it by relationship. This lab uses those tags to decide what goes out. The last lab, `customer-signaling`, lets the customer add tags that change how `isp` treats its routes.

## Before you start

<!-- only: srl -->
- `bgp-policy-communities-communities-localpref`: standard Border Gateway Protocol (BGP) communities and Gao–Rexford `LOCAL_PREF`.
<!-- /only -->
<!-- only: frr -->
- `bgp-policy-communities-communities-localpref-frr`: standard Border Gateway Protocol (BGP) communities and Gao–Rexford `LOCAL_PREF`.
<!-- /only -->
- The three business relationships from the reading lesson on policy: a customer pays you, a settlement-free peer swaps traffic for free, and you pay your transit provider.

## Scenario

<!-- only: srl -->
`isp` (Nokia SR Linux, Autonomous System (AS) 65001) now stamps every inbound route with its relationship community: `65001:100` for `cust`, `65001:200` for `peer`, `65001:300` for `transit`. But `isp`'s export policies still accept everything. So `isp` leaks `peer`'s routes to `transit` and `transit`'s routes to `peer`. It pays its upstream to carry traffic between two networks that pay `isp` nothing. In this lab you replace those wide-open exports with valley-free community policies.
<!-- /only -->
<!-- only: frr -->
`isp` (FRRouting (FRR), Autonomous System (AS) 65001) now stamps every inbound route with its relationship community: `65001:100` for `cust`, `65001:200` for `peer`, `65001:300` for `transit`. But `isp`'s export policies still accept everything. So `isp` leaks `peer`'s routes to `transit` and `transit`'s routes to `peer`. It pays its upstream to carry traffic between two networks that pay `isp` nothing. In this lab you replace those wide-open exports with valley-free community policies.
<!-- /only -->

| Export policy | Advertise to | Allowed communities | Blocked |
|---|---|---|---|
<!-- only: srl -->
| `export-to-cust` | `cust` (AS 65100) | `65001:100`, `65001:200`, `65001:300` | Internal `/31` links |
<!-- /only -->
<!-- only: frr -->
| `export-to-cust` | `cust` (AS 65100) | `65001:100`, `65001:200`, `65001:300` | Anything untagged |
<!-- /only -->
| `export-to-peer` | `peer` (AS 65200) | `65001:100` only | Peer and transit routes |
| `export-to-transit` | `transit` (AS 65300) | `65001:100` only | Peer and transit routes |

## Concepts for this lab

**It has a name: a route leak.** RFC 7908 sorts leaks into types by the two relationships involved. `transit`'s routes sent to `peer` are a Type 3 leak; `peer`'s routes sent to `transit` are a Type 4 leak.

**Why leaks spread.** Nothing in a leaked UPDATE is malformed. RFC 7908 defines a leak by intent: a route that travels beyond its intended scope, most often through an accidental misconfiguration ([RFC 7908 §2](https://www.rfc-editor.org/rfc/rfc7908.html#section-2)).

The preference rule can even help it along: the RFC says a customer's leak to a second provider often succeeds because that provider prefers a customer's announcement over a peer's ([RFC 7908 §3.1](https://www.rfc-editor.org/rfc/rfc7908.html#section-3.1)).

**The fix: follow the money.** The Gao–Rexford valley-free rule, in this lesson's words, says: pass a route on only when at least one end of the deal is a paying customer. The paper behind it says an AS would not normally advertise routes learned from one peer to another peer ([Gao and Rexford, 2001, section V](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf)). Picture the Internet as a landscape:

| Link | Direction |
|---|---|
| customer → provider | climbs "up" |
| peer ↔ peer | "flat" |
| provider → customer | goes "down" |

A valid path may climb up, cross at most one flat peering link, then go down. It never dips into an AS and climbs back up to another peer or provider. That dip is the "valley".

**The rule on `isp`, using the tags from the previous lab:**

- **Customer routes** (`65001:100`, such as `192.168.1.0/24`) go to `peer` and `transit`. Customers pay `isp` to be reachable from everywhere.
- **Peer routes** (`65001:200`, such as `192.168.2.0/24`) and **transit routes** (`65001:300`, such as `203.0.113.0/24`) go **only** to `cust`, never to each other.
<!-- only: srl -->
- **Untagged internal routes** (such as `10.0.1.0/31`–`10.0.3.0/31`) match no community statement, so they hit `default-action reject`.
<!-- /only -->
<!-- only: frr -->
- **Untagged routes** match no community sequence, so they hit the route-map's implicit deny. An example would be `isp`'s own `10.0.1.0/31`–`10.0.3.0/31` links, if someone later adds `redistribute connected`.
<!-- /only -->

<!-- only: srl -->
**Why the tags make this cheap.** Every route was colored at ingress. So `export-to-peer` and `export-to-transit` need only one accept statement (`comm-cust`), plus `default-action reject`. `export-to-cust` accepts all three tags (`comm-cust`, `comm-peer`, `comm-transit`), so `cust` gets the full table it pays for.
<!-- /only -->
<!-- only: frr -->
**Why the tags make this cheap.** Every route was colored at ingress. So `export-to-peer` and `export-to-transit` need only one `permit` sequence (matching community list `comm-cust`), plus the implicit deny. `export-to-cust` permits all three tags (`comm-cust`, `comm-peer`, `comm-transit`), so `cust` gets the full table it pays for.
<!-- /only -->

Adding a hundred new customers or peers later needs no change to any export policy. You only attach each new neighbor to the right import policy, so its routes get the matching tag.

**Local, not global.** Community-driven export policy enforces the rule only on your own exports. RFC 9234 (`inet-route-leaks`) adds protection in the protocol itself, across AS boundaries. See `bgp-reading-policy-and-communities` for the full economic model.

## The Gao–Rexford valley-free rule

The Concepts gave the rule. RFC 7908 defines six types of leak (§3). Types 1 to 4 depend on the two relationships involved; provider to provider is the Type 1 "hairpin turn". Here is the rule drawn on this lab's network:

```mermaid
flowchart TD
  T["transit (AS65300)"]
  I["isp (AS65001)"]
  P["peer (AS65200)"]
  C["cust (AS65100)"]
  C <-->|"all routes (65001:100/200/300)"| I
  I <-->|"cust only (65001:100)"| T
  I <-->|"cust only (65001:100)"| P
```

<!-- only: srl -->
Each export policy is just one to three statements matching communities, with `default-action reject` behind them. For example, `export-to-peer` matches only `comm-cust` (`65001:100`). So `192.168.1.0/24` goes to `peer`, while `203.0.113.0/24` (`65001:300`) and `isp`'s own `/31` links (untagged) are rejected.
<!-- /only -->
<!-- only: frr -->
Each export route-map is just one to three `permit` sequences matching community lists, with the implicit deny behind them. For example, `export-to-peer` matches only community list `comm-cust` (`65001:100`). So `192.168.1.0/24` goes to `peer`, while `203.0.113.0/24` (`65001:300`) and anything untagged are denied.
<!-- /only -->

Step through all three export policies, route by route, once Task 1 is in place:

<!-- only: srl -->
```show
title: Three export policies, one rule
text: Simulated. Which tagged routes each neighbor receives after Task 1.
tables:
  "isp: export result":
    columns: [route, tag, cust, peer, transit]
    rows: []
simulate:
  - caption: cust's 192.168.1.0/24 carries 65001:100. A paying customer's route goes up to peer and transit.
    send:
      - {from: isp, to: peer, label: "192.168.1.0/24", color: "#2b8a3e"}
      - {from: isp, to: transit, label: "192.168.1.0/24", color: "#2b8a3e"}
    tables: {"isp: export result": {set: [["192.168.1.0/24", "65001:100", "-", sent, sent]]}}
  - caption: transit's 203.0.113.0/24 carries 65001:300. It goes down to cust, but export-to-peer accepts only 65001:100, so peer doesn't get it.
    send:
      - {from: isp, to: cust, label: "203.0.113.0/24", color: "#1c7ed6"}
      - {from: isp, to: peer, label: "203.0.113.0/24", color: "#c92a2a", drop: "not 65001:100"}
    tables: {"isp: export result": {set: [["203.0.113.0/24", "65001:300", sent, "rejected", "-"]]}}
  - caption: peer's 192.168.2.0/24 carries 65001:200. It goes down to cust, never across to transit.
    send:
      - {from: isp, to: cust, label: "192.168.2.0/24", color: "#1c7ed6"}
      - {from: isp, to: transit, label: "192.168.2.0/24", color: "#c92a2a", drop: "not 65001:100"}
    tables: {"isp: export result": {set: [["192.168.2.0/24", "65001:200", sent, "-", "rejected"]]}}
  - caption: isp's own /31 links carry no tag at all, so default-action reject keeps them away from peer and transit.
    tables: {"isp: export result": {set: [["10.0.x.0/31", none, "-", "rejected", "rejected"]]}}
```


What `isp` actually advertised to each neighbor, read with `advertised-routes` before and after Task 1:

```show
title: "Three export policies, read from isp"
text: The routes isp sent each neighbor, grouped by where isp learned them, from one VM run.
simplifies: Routes are grouped by the neighbor isp learned them from. cust's are 192.168.1.0/24, 198.51.100.0/24 and 198.51.101.0/24; "own" is isp's three /31 links and its loopback.
scene:
  type: table
  from: "bgp-policy-communities-valley-free, VM run before and after Task 1, isp advertised-routes"
tables:
  "isp: sent to":
    columns: [learned from, routes, cust, peer, transit]
    rows:
      - [cust, "192.168.1.0/24 + 2 more", "-", sent, sent]
      - [peer, "192.168.2.0/24, 198.51.200.0/24", sent, "-", sent]
      - [transit, "203.0.113.0/24", sent, sent, "-"]
      - [own, "3 links + loopback", sent, sent, sent]
simulate:
  - caption: "Before Task 1 isp sends everything it uses to everyone. Peer's routes go to transit and transit's go to peer: isp carries traffic between two networks that don't pay it, a valley."
    mark: {"isp: sent to": {peer: {transit: bad}, transit: {peer: bad}}}
  - caption: "After Task 1, export-to-peer and export-to-transit accept only 65001:100, the customer tag. cust's three routes still go up to peer and transit."
    tables: {"isp: sent to": {set: [[peer, "192.168.2.0/24, 198.51.200.0/24", sent, "-", "not sent"], [transit, "203.0.113.0/24", sent, "not sent", "-"]]}}
    mark: {"isp: sent to": {cust: {peer: ok, transit: ok}, peer: {transit: ok}, transit: {peer: ok}}}
  - caption: "export-to-cust sends cust everything, peer's and transit's routes included: the customer pays for the whole table. isp's own untagged links and loopback now go nowhere, caught by each policy's default reject."
    tables: {"isp: sent to": {set: [[own, "3 links + loopback", "not sent", "not sent", "not sent"]]}}
    mark: {"isp: sent to": {peer: {cust: ok}, transit: {cust: ok}, own: muted}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Three export policies, one rule
text: Simulated. Which tagged routes each neighbor receives after Task 1.
tables:
  "isp: export result":
    columns: [route, tag, cust, peer, transit]
    rows: []
simulate:
  - caption: cust's 192.168.1.0/24 carries 65001:100. A paying customer's route goes up to peer and transit.
    send:
      - {from: isp, to: peer, label: "192.168.1.0/24", color: "#2b8a3e"}
      - {from: isp, to: transit, label: "192.168.1.0/24", color: "#2b8a3e"}
    tables: {"isp: export result": {set: [["192.168.1.0/24", "65001:100", "-", sent, sent]]}}
  - caption: transit's 203.0.113.0/24 carries 65001:300. It goes down to cust, but export-to-peer accepts only 65001:100, so peer doesn't get it.
    send:
      - {from: isp, to: cust, label: "203.0.113.0/24", color: "#1c7ed6"}
      - {from: isp, to: peer, label: "203.0.113.0/24", color: "#c92a2a", drop: "not 65001:100"}
    tables: {"isp: export result": {set: [["203.0.113.0/24", "65001:300", sent, "rejected", "-"]]}}
  - caption: peer's 192.168.2.0/24 carries 65001:200. It goes down to cust, never across to transit.
    send:
      - {from: isp, to: cust, label: "192.168.2.0/24", color: "#1c7ed6"}
      - {from: isp, to: transit, label: "192.168.2.0/24", color: "#c92a2a", drop: "not 65001:100"}
    tables: {"isp: export result": {set: [["192.168.2.0/24", "65001:200", sent, "-", "rejected"]]}}
  - caption: isp's own /31 links carry no tag at all, so the implicit deny keeps them away from peer and transit.
    tables: {"isp: export result": {set: [["10.0.x.0/31", none, "-", "rejected", "rejected"]]}}
```
<!-- /only -->

Now follow two routes all the way through `isp`, in and out, to see the rule as a whole:

<!-- only: srl -->
```show
title: Valley-free route propagation across AS65001
text: Customer routes propagate to peer and transit; peer and transit routes propagate ONLY to cust — never to each other.
live: {link: "isp:e1-3", filter: "tcp port 179", match: UPDATE, label: "UPDATE (withdraw leaks)", color: "#2b8a3e"}
simulate:
  - caption: cust announces 192.168.1.0/24. import-cust tags it 65001:100 as it enters isp.
    send:
      - {from: cust, to: isp, label: "65001:100 (cust)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65100"}, tag: [NLRI]}
    ports: {isp:e1-1: {text: "tag 65001:100", tone: ok}}
  - caption: export-to-peer and export-to-transit both permit 65001:100, so the customer's route goes up to both. Carrying it earns isp money from cust.
    send:
      - {from: isp, to: peer, label: "Export 65001:100 to peer", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: 65001 65100}, tag: [NLRI, AS_PATH]}
      - {from: isp, to: transit, label: "Export 65001:100 to transit", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: 65001 65100}, tag: [NLRI, AS_PATH]}
  - caption: transit announces 203.0.113.0/24. import-transit tags it 65001:300.
    send:
      - {from: transit, to: isp, label: "65001:300 (transit)", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: "65300"}, tag: [NLRI]}
    ports: {isp:e1-3: {text: "tag 65001:300", tone: info}}
  - caption: Only export-to-cust permits 65001:300, so the route goes down to cust and nowhere else. Sending it across to peer would make isp carry transit's traffic for free, a valley.
    send:
      - {from: isp, to: cust, label: "Export 65001:300 ONLY to cust", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001 65300}, tag: [NLRI, AS_PATH]}
      - {from: isp, to: peer, label: "203.0.113.0/24", color: "#c92a2a", drop: "not 65001:100"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Valley-free route propagation across AS65001
text: Customer routes propagate to peer and transit; peer and transit routes propagate ONLY to cust — never to each other.
live: {link: "isp:eth3", filter: "tcp port 179", match: UPDATE, label: "UPDATE (withdraw leaks)", color: "#2b8a3e"}
simulate:
  - caption: cust announces 192.168.1.0/24. import-cust tags it 65001:100 as it enters isp.
    send:
      - {from: cust, to: isp, label: "65001:100 (cust)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65100"}, tag: [NLRI]}
    ports: {isp:eth1: {text: "tag 65001:100", tone: ok}}
  - caption: export-to-peer and export-to-transit both permit 65001:100, so the customer's route goes up to both. Carrying it earns isp money from cust.
    send:
      - {from: isp, to: peer, label: "Export 65001:100 to peer", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: 65001 65100}, tag: [NLRI, AS_PATH]}
      - {from: isp, to: transit, label: "Export 65001:100 to transit", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: 65001 65100}, tag: [NLRI, AS_PATH]}
  - caption: transit announces 203.0.113.0/24. import-transit tags it 65001:300.
    send:
      - {from: transit, to: isp, label: "65001:300 (transit)", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: "65300"}, tag: [NLRI]}
    ports: {isp:eth3: {text: "tag 65001:300", tone: info}}
  - caption: Only export-to-cust permits 65001:300, so the route goes down to cust and nowhere else. Sending it across to peer would make isp carry transit's traffic for free, a valley.
    send:
      - {from: isp, to: cust, label: "Export 65001:300 ONLY to cust", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001 65300}, tag: [NLRI, AS_PATH]}
      - {from: isp, to: peer, label: "203.0.113.0/24", color: "#c92a2a", drop: "not 65001:100"}
```
<!-- /only -->

<!-- only: srl -->
**Predict:** The cards show the tagged routes. `peer` also holds a route the cards leave out: `isp`'s own loopback, `10.255.0.1/32`. Will `peer` lose it too? Will `cust` lose anything? And will `h1` still be able to ping `h2`?
<!-- /only -->
<!-- only: frr -->
**Predict:** The cards show what each neighbor will receive. Will `cust`'s own table lose anything? Will `isp` have to reset a session to apply the change? And will `h1` still be able to ping `h2`?
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `isp`, replace the permissive export policies with community-based valley-free policies (`export-to-cust`, `export-to-peer`, `export-to-transit`):
<!-- /only -->
<!-- only: frr -->
Before you change anything, look at what `peer` and `transit` learn from `isp`:
<!-- /only -->

<!-- only: srl -->
```on:isp
enter candidate
set / routing-policy policy export-to-cust statement 10 match bgp community-set comm-cust
set / routing-policy policy export-to-cust statement 10 action policy-result accept
set / routing-policy policy export-to-cust statement 20 match bgp community-set comm-peer
set / routing-policy policy export-to-cust statement 20 action policy-result accept
set / routing-policy policy export-to-cust statement 30 match bgp community-set comm-transit
set / routing-policy policy export-to-cust statement 30 action policy-result accept
set / routing-policy policy export-to-cust default-action policy-result reject
set / routing-policy policy export-to-peer statement 10 match bgp community-set comm-cust
set / routing-policy policy export-to-peer statement 10 action policy-result accept
set / routing-policy policy export-to-peer default-action policy-result reject
set / routing-policy policy export-to-transit statement 10 match bgp community-set comm-cust
set / routing-policy policy export-to-transit statement 10 action policy-result accept
set / routing-policy policy export-to-transit default-action policy-result reject
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:peer
show bgp ipv4 unicast
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: |
    ip community-list 1 permit 65001:100
    route-map EXPORT-TO-PEER permit 10
     match community 1
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-external-sp-0.html
junos:
  cmd: |
    set policy-options policy-statement export-to-peer term 1 from community comm-cust
    set policy-options policy-statement export-to-peer term 1 then accept
    set policy-options policy-statement export-to-peer term 2 then reject
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/example/bgp-communities.html
sros:
  cmd: |
    /configure policy-options policy-statement "export-to-peer" entry 10 from community name "comm-cust"
    /configure policy-options policy-statement "export-to-peer" entry 10 action action-type accept
    /configure policy-options policy-statement "export-to-peer" default-action action-type reject
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/route-policies.html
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
Wait 5 seconds for the Minimum Route Advertisement Interval (MRAI), then inspect the BGP tables on `cust`, `peer`, and `transit`:
<!-- /only -->
<!-- only: frr -->
```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   10.0.2.0                               0 65001 65100 i
 *>  192.168.2.0/24   0.0.0.0                  0         32768 i
 *>  198.51.100.0/24  10.0.2.0                               0 65001 65100 i
 *>  198.51.101.0/24  10.0.2.0                               0 65001 65100 i
 *>  198.51.200.0/24  0.0.0.0                  0         32768 i
 *>  198.51.201.0/24  0.0.0.0                  0         32768 i
 *>  203.0.113.0/24   10.0.2.0                               0 65001 65300 i
```

```on:transit
show bgp ipv4 unicast
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   10.0.3.0                               0 65001 65100 i
 *>  192.168.2.0/24   10.0.3.0                               0 65001 65200 i
 *>  198.51.100.0/24  10.0.3.0                               0 65001 65100 i
 *>  198.51.101.0/24  10.0.3.0                               0 65001 65100 i
 *>  198.51.200.0/24  0.0.0.0                  0         32768 i
 *                    10.0.3.0                               0 65001 65200 i
 *>  203.0.113.0/24   0.0.0.0                  0         32768 i
```

Both leaks are live. `peer` reaches `transit`'s `203.0.113.0/24` through `isp` (`65001 65300`). `transit` reaches `peer`'s `192.168.2.0/24` and `198.51.200.0/24` through `isp` (`65001 65200`). `isp` is the valley in the middle.

**Task 1.** On `isp`, define one standard community list per relationship tag, then replace each catch-all `permit 100` in the export route-maps with `permit` sequences that match those lists:

```on:isp
configure terminal
bgp community-list standard comm-cust seq 10 permit 65001:100
bgp community-list standard comm-peer seq 10 permit 65001:200
bgp community-list standard comm-transit seq 10 permit 65001:300
route-map export-to-cust permit 10
 match community comm-cust
exit
route-map export-to-cust permit 20
 match community comm-peer
exit
route-map export-to-cust permit 30
 match community comm-transit
exit
no route-map export-to-cust permit 100
route-map export-to-peer permit 10
 match community comm-cust
exit
no route-map export-to-peer permit 100
route-map export-to-transit permit 10
 match community comm-cust
exit
no route-map export-to-transit permit 100
end
```

```vendors
ios-xe:
  cmd: |
    ip community-list 1 permit 65001:100
    ip community-list 2 permit 65001:200
    ip community-list 3 permit 65001:300
    route-map export-to-peer permit 10
     match community 1
    route-map export-to-transit permit 10
     match community 1
    # export-to-cust has one permit entry per list (1, 2 and 3)
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-external-sp-0.html
junos:
  cmd: |
    # export-to-transit is the same; export-to-cust also accepts 65001:200 and 65001:300
    set policy-options community comm-cust members 65001:100
    set policy-options policy-statement export-to-peer term 1 from community comm-cust
    set policy-options policy-statement export-to-peer term 1 then accept
    set policy-options policy-statement export-to-peer term 2 then reject
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/routing-policies-communities.html
```

`match community comm-cust` succeeds when the route carries **any** community the list permits; the route may carry others too. `export-to-cust` keeps three separate sequences, so `show route-map export-to-cust` counts how many routes of each kind it sends.

A few seconds later (FRR's route-map delay plus the advertisement interval), inspect what `isp` now sends `transit`, and the BGP tables on `cust`, `peer`, and `transit`:

```on:isp
show bgp ipv4 unicast neighbors 10.0.3.1 advertised-routes
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.3.1 advertised-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route advertising-protocol bgp 10.0.3.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp neighbor 10.0.3.1 advertised-routes
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```
<!-- /only -->

```on:cust
show bgp ipv4 unicast
```

```on:peer
show bgp ipv4 unicast
```

```on:transit
show bgp ipv4 unicast
```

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
`isp` now advertises only the customer's three prefixes to `transit`:
<!-- /only -->

<!-- only: srl -->
`peer` no longer has `203.0.113.0/24` (or any `10.0.x.0/31` link), `transit` no longer has `192.168.2.0/24`, and `cust` still has both `192.168.2.0/24` and `203.0.113.0/24`.
<!-- /only -->
<!-- only: frr -->
```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   0.0.0.0                       200      0 65100 i
 *>  198.51.100.0/24  0.0.0.0                       200      0 65100 i
 *>  198.51.101.0/24  0.0.0.0                       200      0 65100 i

Total number of prefixes 3
```
<!-- /only -->

<!-- only: srl -->
#### Measured: the tables before and after, and the withdrawals
<!-- /only -->
<!-- only: frr -->
This view shows each route as `isp` holds it before the outbound update is built. That is why `LocPrf 200` and next hop `0.0.0.0` ("myself") appear here. On the wire, `LOCAL_PREF` is stripped at the external BGP (eBGP) border and the next hop becomes `10.0.3.0`. On the neighbors:
<!-- /only -->

<!-- only: srl -->
We ran Task 1 in this lab with a capture on `peer:eth1` and `transit:eth1`. Before the commit, `peer` held eleven routes. Five came from `isp` but belong to nobody who pays `isp`: `isp`'s three link `/31`s, its loopback `10.255.0.1/32`, and `transit`'s `203.0.113.0/24`:
<!-- /only -->
<!-- only: frr -->
```text
peer:
 *>  192.168.1.0/24   10.0.2.0                               0 65001 65100 i
 *>  192.168.2.0/24   0.0.0.0                  0         32768 i
 *>  198.51.100.0/24  10.0.2.0                               0 65001 65100 i
 *>  198.51.101.0/24  10.0.2.0                               0 65001 65100 i
 *>  198.51.200.0/24  0.0.0.0                  0         32768 i
 *>  198.51.201.0/24  0.0.0.0                  0         32768 i

transit:
 *>  192.168.1.0/24   10.0.3.0                               0 65001 65100 i
 *>  198.51.100.0/24  10.0.3.0                               0 65001 65100 i
 *>  198.51.101.0/24  10.0.3.0                               0 65001 65100 i
 *>  198.51.200.0/24  0.0.0.0                  0         32768 i
 *>  203.0.113.0/24   0.0.0.0                  0         32768 i

cust:
 *>  192.168.1.0/24   0.0.0.0                  0         32768 i
 *>  192.168.2.0/24   10.0.1.0                               0 65001 65200 i
 *>  198.18.99.0/24   0.0.0.0                  0         32768 i
 *>  198.51.100.0/24  0.0.0.0                  0         32768 i
 *>  198.51.101.0/24  0.0.0.0                  0         32768 i
 *>  198.51.200.0/24  10.0.1.0                               0 65001 65200 i
 *>  203.0.113.0/24   10.0.1.0                               0 65001 65300 i
```
<!-- /only -->

<!-- only: srl -->
```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.0.1.0/31      10.0.2.0                               0 65001 i
 *>  10.0.2.0/31      10.0.2.0                               0 65001 i
 *>  10.0.3.0/31      10.0.2.0                               0 65001 i
 *>  10.255.0.1/32    10.0.2.0                               0 65001 i
 *>  192.168.1.0/24   10.0.2.0                               0 65001 65100 i
 *>  192.168.2.0/24   0.0.0.0                  0         32768 i
 *>  198.51.100.0/24  10.0.2.0                               0 65001 65100 i
 *>  198.51.101.0/24  10.0.2.0                               0 65001 65100 i
 *>  198.51.200.0/24  0.0.0.0                  0         32768 i
 *>  198.51.201.0/24  0.0.0.0                  0         32768 i
 *>  203.0.113.0/24   10.0.2.0                               0 65001 65300 i
```

`transit` had the same five `isp` routes, plus `peer`'s `192.168.2.0/24` and a second path to `198.51.200.0/24` with `AS_PATH 65001 65200`: the Type 4 leak.

About 0.4 s after the commit returned, `peer` received one `UPDATE` withdrawing all five at once:

```text
Update Message (2), length: 47
  Withdrawn routes:
    10.255.0.1/32
    10.0.2.0/31
    10.0.3.0/31
    10.0.1.0/31
    203.0.113.0/24
```

The withdrawal for `transit` came about 4 s later than `peer`'s. It was 51 bytes: the same four `isp` routes, plus `198.51.200.0/24` and `192.168.2.0/24`. Both arrived inside the 5-second MRAI, but don't read the gap as a fixed figure; it is one run.

The byte count checks out:

| Part | Bytes |
|---|---|
| header | 19 |
| Withdrawn Routes Length | 2 |
| prefixes: four of 5 bytes (the `/32` and `/31`s need all 4 address bytes), one of 4 bytes (the `/24`) | 24 |
| Total Path Attribute Length, value 0 | 2 |

`tcpdump` also prints `End-of-Rib Marker (empty NLRI)` under it. That label is wrong here: an End-of-RIB marker is an UPDATE with no withdrawn routes and no Network Layer Reachability Information (NLRI) ([RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724.html#section-2)), and this message withdraws five prefixes.

```figure
type: header
title: isp's withdrawal UPDATE to peer (47 bytes)
fields:
  - {name: Marker, bits: 128, value: "all ff", about: "BGP header, always all ones"}
  - {name: Length, bits: 16, value: 47, about: "Whole message"}
  - {name: Type, bits: 8, value: 2, about: "UPDATE"}
  - {name: Withdrawn Routes Length, bits: 16, value: 24, highlight: true, about: "4 × 5 bytes + 1 × 4 bytes"}
  - {name: Withdrawn Routes, bits: 192, value: "/32, 3 × /31, 203.0.113.0/24", highlight: true, about: "Length byte, then only the prefix bytes that length needs"}
  - {name: Total Path Attribute Length, bits: 16, value: 0, about: "No attributes, no new routes"}
```

50 ms after each withdrawal, `peer` and `transit` (both FRR) each sent `isp` a withdrawal of their own for the same prefixes. FRR had been advertising them back to `isp`, which drops them on receipt because its own `65001` is in the path. With the routes gone, FRR withdraws those copies too.

After the commit, `peer` holds six routes: `192.168.1.0/24`, `198.51.100.0/24` and `198.51.101.0/24` from `cust`, plus its own three. `transit` holds five. `transit` now has no route at all to `h2`: `ip route get 192.168.2.10` on `transit` answers `Network unreachable`. A ping from `h1` to `192.168.2.10` still gets both replies.

One more thing the capture shows: `peer`'s copy of `192.168.1.0/24` arrives with `Community: 65001:100`. `isp`'s relationship tag is an internal label, but nothing in this lab removes it on export. So `peer` can read how `isp` classifies the route. Whether to strip internal communities on export is a policy decision each network makes.
<!-- /only -->
<!-- only: frr -->
- `peer` no longer has `203.0.113.0/24`.
- `transit` no longer has `192.168.2.0/24`, or the `65001 65200` copy of `198.51.200.0/24`.
- `cust` still has both `192.168.2.0/24` and `203.0.113.0/24`. (`cust` still lists its own rogue `198.18.99.0/24`. That is its local `network` statement; `isp` simply refuses it.)
<!-- /only -->

### What happened

`isp` re-ran each neighbor's export policy against its `Loc-RIB` (Local Routing Information Base): the routes it uses. It sent BGP `UPDATE` withdrawals for every route that no longer matched. It didn't reset the Transmission Control Protocol (TCP) sessions to do it. `peer` and `transit` can no longer reach each other across AS 65001: valley-free. `h1 ↔ h2` stays up, because customer (`65001:100`) ↔ peer (`65001:200`) is a valid path.

<!-- only: srl -->
```show
title: Valley-free, and h1 still reaches h2
text: Simulated. The withdrawals Task 1 caused, then a ping that still works.
simulate:
  - caption: isp withdraws the leaked routes. peer loses transit's 203.0.113.0/24, and transit loses peer's 192.168.2.0/24.
    send:
      - {from: isp, to: peer, label: "WITHDRAW 203.0.113.0/24", color: "#c92a2a"}
      - {from: isp, to: transit, label: "WITHDRAW 192.168.2.0/24", color: "#c92a2a"}
  - caption: h1 pings h2. cust's route reached peer and peer's route reached cust, because one end, cust, is a paying customer.
    send:
      - {path: [h1, cust, isp, peer, h2], label: "echo dst 192.168.2.10", color: "#e8590c"}
      - {path: [h2, peer, isp, cust, h1], label: "reply dst 192.168.1.10", color: "#c2255c", at: 1.6}
  - caption: Traffic between transit and peer can no longer cross isp. transit has no route for 192.168.2.0/24 any more, so its packets never leave it. Neither network pays isp for that traffic, so they must reach each other some other way.
    send: [{path: [transit, isp], label: "dst 192.168.2.10", color: "#e8590c", drop: "no route on transit"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Valley-free, and h1 still reaches h2
text: Simulated. The withdrawals Task 1 caused, then a ping that still works.
simulate:
  - caption: isp withdraws the leaked routes. peer loses transit's 203.0.113.0/24, and transit loses peer's 192.168.2.0/24.
    send:
      - {from: isp, to: peer, label: "WITHDRAW 203.0.113.0/24", color: "#c92a2a"}
      - {from: isp, to: transit, label: "WITHDRAW 192.168.2.0/24", color: "#c92a2a"}
  - caption: h1 pings h2. cust's route reached peer and peer's route reached cust, because one end, cust, is a paying customer.
    send:
      - {path: [h1, cust, isp, peer, h2], label: "echo dst 192.168.2.10", color: "#e8590c"}
      - {path: [h2, peer, isp, cust, h1], label: "reply dst 192.168.1.10", color: "#c2255c", at: 1.6}
  - caption: Traffic between transit and peer can no longer cross isp. Neither pays isp for it, so they must reach each other some other way.
    send: [{path: [transit, isp, peer], label: "dst 192.168.2.10", color: "#e8590c", drop: "no route"}]
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: reading a valley in an AS_PATH</summary>

You can check any path for a valley by writing the relationship of each hop beside it. Read the `AS_PATH` from right to left, origin first. Label each link **up** (customer → provider), **flat** (peer ↔ peer) or **down** (provider → customer). A path is valley-free when its labels have the shape:

`up* , flat? , down*`

That means zero or more ups, then at most one flat, then zero or more downs. Anything else, such as down then up, or flat then flat, is a valley.

Worked example with this lab's names. Before Task 1, `peer` receives `203.0.113.0/24` with `AS_PATH 65001 65300`:

| Hop (origin first) | Relationship | Label |
| --- | --- | --- |
| 65300 (`transit`) → 65001 (`isp`) | provider → customer | down |
| 65001 (`isp`) → 65200 (`peer`) | peer ↔ peer | flat |

Down then flat is a valley: `isp` carried a route learned from its provider to a peer, an RFC 7908 Type 3 leak. After Task 1, the only route `peer` hears from `isp` is `192.168.1.0/24`, `AS_PATH 65001 65100`: up (cust → isp), then flat (isp → peer). That is a valid shape.

The rule is local in practice. Each AS enforces it only on its own exports, by the tag set at import. No router can see the business relationships of the other ASes in a path. That is why a leak two hops away looks perfectly normal to you. Research datasets such as the Center for Applied Internet Data Analysis AS Relationships dataset infer them from public data.

L. Gao was the first to formulate that inference problem, and assumed that valid paths have this shape, which the 2006 study below calls valley-free ([Dimitropoulos et al., 2006, section 2.1](https://arxiv.org/abs/cs/0604017)). The guesses rest on incomplete data: when that study asked operators about their real links, public BGP tables held only 38.7% of the peer-to-peer ones (section 4.2).

The authors trace that to the rule in this lab: a peer's routes are never sent up to a provider, so by default only customers further down can see the peering link in a path.

</details>

<details class="deeper"><summary>Going deeper: what an export-policy change sends on the wire</summary>

On FRR and SR Linux, changing an export policy doesn't reset the session. The router re-runs the new policy over its `Loc-RIB` for that neighbor, compares the result with what it last sent (its `Adj-RIB-Out`), and sends only the difference:

- A route that the new policy rejects goes out as a **withdrawal**. For IPv4 unicast it sits in the Withdrawn Routes field of a BGP UPDATE message (RFC 4271 §4.3): just the prefix length and prefix, no attributes. `203.0.113.0/24` costs 4 bytes (1 length byte + 3 prefix bytes).
- A route that the new policy now accepts goes out as a normal advertisement with all its attributes.
- A route whose attributes changed (a different prepend, say) is simply re-advertised. The new copy replaces the old one, so no withdrawal is needed (an implicit withdraw).

<!-- only: srl -->
RFC 4271 §9.2.1.1 applies the MRAI to withdrawals as well as advertisements.
<!-- /only -->
<!-- only: frr -->
RFC 4271 §9.2.1.1 applies the Minimum Route Advertisement Interval (MRAI) to withdrawals as well as advertisements.
<!-- /only -->

Inbound changes are different. To apply a new **import** policy, the router needs the routes as the neighbor originally sent them. Either it kept a copy (soft reconfiguration inbound, which costs memory), or it asks the neighbor to send everything again with a Route Refresh message (RFC 2918). Outbound changes never need either, because the router already has everything in its own `Loc-RIB`.

<!-- only: srl -->
On SR Linux the new policy takes effect at `commit`. The withdrawals follow within the MRAI, 5 seconds by default (`minimum-advertisement-interval`). The MRAI covers withdrawals unless `rapid-withdrawal` is enabled, which it isn't by default.
<!-- /only -->
<!-- only: frr -->
On FRR, `bgp route-map delay-timer` sets how long bgpd waits before processing route-map changes, 5 seconds by default (`RMAP_DEFAULT_UPDATE_TIMER` in its source). FRR's MRAI is 0 by default (FRR BGP documentation), so the updates go out once that processing finishes.
<!-- /only -->

</details>

```quiz
question: "After Task 1, why does `transit` no longer have `192.168.2.0/24`?"
choices:
  - text: "`peer` stopped announcing it"
    why: "`peer` still announces it, and `cust` still receives it through `isp`."
  - text: "It carries `65001:200` (peer), and `export-to-transit` accepts only `65001:100` (customer)"
    correct: true
    why: "A peer's route must not go up to a transit provider: neither end of that path is a paying customer."
  - text: "`transit`'s import policy rejected it"
    why: "The route never left `isp`; `isp` sent a withdrawal when its own export policy changed."
```

```quiz
question: "Does `h1` still reach `h2` after the valley-free policies?"
choices:
  - text: "Yes: the path is customer to peer, and one end is a paying customer"
    correct: true
    why: "`cust`'s routes go to `peer`, and `peer`'s routes go to `cust`, so both directions have a route."
  - text: "No: peer routes may only be sent to transit"
    why: "It's the other way round. Peer routes go only to customers."
  - text: "Only if `transit` carries the traffic"
    why: "Traffic goes `cust`–`isp`–`peer`; `transit` isn't on the path."
```

## Summary

- Without export policy, isp carried traffic between its peer and its transit provider, two networks that pay it nothing. That is a route leak.
- The valley-free rule: pass a route on only when at least one end is a paying customer.
- Customer routes go to every neighbor. Peer routes and transit routes go only to customers.
<!-- only: srl -->
- Because every route was tagged at ingress, one accept statement toward the peer and the transit provider is enough. The default action rejects the rest, untagged routes included.
<!-- /only -->
<!-- only: frr -->
- Because every route was tagged at ingress, one permit sequence toward the peer and the transit provider is enough. The route-map's implicit deny stops the rest, untagged routes included.
<!-- /only -->
- A new customer or peer needs no change to any export policy, only the right import policy.
- An export change does not reset the session: isp re-ran the policy over the routes it uses and sent withdrawals for those that no longer matched.
<!-- only: srl -->
- You measured it: peer lost transit's route, transit lost peer's routes, and h1 still reached h2, because one end of that path is a customer.
<!-- /only -->
<!-- only: frr -->
- You checked it: peer lost transit's route, transit lost peer's routes, and h1 still reached h2, because one end of that path is a customer.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Route leak | A route that travels beyond its intended scope | Concepts for this lab |
| Type 3 leak | A transit provider's route sent to a peer | Concepts for this lab |
| Type 4 leak | A peer's route sent to a transit provider | Concepts for this lab |
| Valley-free rule | Pass a route on only when at least one end is a paying customer | Concepts for this lab |
<!-- only: srl -->
| Valley | A path that dips into an AS from a peer or provider and climbs back up to another | Concepts for this lab |
| Default action | What the policy does with a route that no statement matches; here reject | Concepts for this lab |
<!-- /only -->
<!-- only: frr -->
| Valley | A path that dips down into an AS and climbs back up to another peer or provider | Concepts for this lab |
| Implicit deny | The unwritten last rule of a route-map: a route that matches nothing is denied | Concepts for this lab |
<!-- /only -->
| Adj-RIB-Out | What the router last sent a neighbor; a policy change sends only the difference | Going deeper: what an export-policy change sends on the wire |
| Withdrawal | An UPDATE that takes a route back, listing only the prefix | Going deeper: what an export-policy change sends on the wire |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-policy-communities-valley-free
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-policy-communities-valley-free-frr
```
<!-- /only -->

## Security lens

- A mistake in an export policy can turn a stub or regional Internet Service Provider (ISP) into a transit hair-pin, pulling traffic onto links that were not sized for it. RFC 7908 §3 lists real incidents.
<!-- only: srl -->
- Notice it: audit advertised routes per neighbor with `show network-instance default protocols bgp neighbor 10.0.3.1 advertised-routes ipv4` on `isp`.
- Stop it: enforce community-driven valley-free exports with `default-action reject` and add protocol-level protection with RFC 9234 BGP Roles and the Only to Customer (`OTC`) attribute (`inet-route-leaks`).
<!-- /only -->
<!-- only: frr -->
- Notice it: audit advertised routes per neighbor with `show bgp ipv4 unicast neighbors 10.0.3.1 advertised-routes` on `isp`.
- Stop it: enforce community-driven valley-free exports that end in a deny: FRR's implicit one, or an explicit `route-map X deny 1000` so the intent is visible. Add protocol-level protection with RFC 9234 BGP Roles and the Only to Customer (`OTC`) attribute (`inet-route-leaks`).
<!-- /only -->

## Further consideration

1. Suppose AS 65001 later adds a **second** settlement-free peer `peer2` (AS 65201) and a **second** customer `cust2` (AS 65101). How many lines of export policy on `isp` do you have to change to keep the whole network valley-free?
2. How does RFC 9234 (`OTC`, covered in `inet-route-leaks`) move valley-free leak prevention from manual export policies into the BGP protocol itself?

## Reference

- [RFC 7908](https://www.rfc-editor.org/rfc/rfc7908.html): Problem Definition and Classification of BGP Route Leaks, June 2016; the definition (§2, Introduction and Concepts), why customer leaks win (§3.1), the Hathway example and Type 4 (§3.4, Introduction)
<!-- only: srl -->
- [Nokia SR Linux 25.10 Routing Policy Documentation](https://documentation.nokia.com/srlinux/): matching `community-set` in export policies
- [RFC 4271 §4.3, §9.2.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2.1.1): withdrawals and the MRAI
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#community-lists): community lists and `match community`
- [RFC 4271 §4.3, §9.2.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2.1.1): withdrawals and MRAI
<!-- /only -->
- [RFC 2918](https://www.rfc-editor.org/rfc/rfc2918.html): Route Refresh
- [RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724.html#section-2): the End-of-RIB marker
- L. Gao and J. Rexford, ["Stable Internet routing without global coordination"](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf), IEEE/ACM Transactions on Networking, 2001: the customer, provider and peer export and preference guidelines (section V) (Introduction, Concepts)
- [RFC 9234 §5](https://www.rfc-editor.org/rfc/rfc9234.html#section-5): BGP Roles and the Only to Customer attribute
<!-- only: srl -->
- Live output from this lab (Dec 2026): `show bgp ipv4 unicast` on `peer`, `transit` and `cust` before and after Task 1; withdrawal UPDATEs captured on `peer:eth1` and `transit:eth1`; `ip route get` on `transit`
<!-- /only -->
- [Center for Applied Internet Data Analysis: AS relationships](https://www.caida.org/catalog/datasets/as-relationships/): inferred customer/peer/provider links
<!-- only: srl -->
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `minimum-advertisement-interval` default 5, `rapid-withdrawal` default false
<!-- /only -->
<!-- only: frr -->
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `advertisement-interval` default 0, `soft-reconfiguration inbound`
- [FRR source, bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/master/bgpd/bgpd.h): `RMAP_DEFAULT_UPDATE_TIMER 5` (`bgp route-map delay-timer`)
<!-- /only -->
- X. Dimitropoulos et al., ["AS Relationships: Inference and Validation"](https://arxiv.org/abs/cs/0604017), arXiv, 2006: Gao's inference problem, the valley-free name (section 2.1), and why BGP tables miss peer-to-peer links (section 4.2)
