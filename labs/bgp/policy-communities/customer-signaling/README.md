# Customer signaling with NO_EXPORT and Large Communities

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol between separately run networks, each an Autonomous System (AS), and every border applies a policy to the routes it accepts and sends. `bgp-ebgp-fundamentals-fsm-session` tells the protocol's full story, and `ingress-filters`, the first lab of this series, tells how routing policy and communities began.

**The problem.** With valley-free routing in place (`valley-free`), `isp` sends all of `cust`'s prefixes to both `peer` and `transit`. Customers with more than one connection often want finer control, prefix by prefix. They might want to keep a staging subnet local, hide one prefix from one upstream, ask for AS-path prepending, or blackhole a `/32` under attack. And they want it without waiting for the provider to edit its policy by hand.

**Where customer signaling began.** The idea goes back to August 1996. Request for Comments (RFC) 1998, by authors at MCI Communications Corporation (MCI) and cisco Systems, shows how MCI let customers tag routes to set the local preference it used ([RFC 1998 §4](https://www.rfc-editor.org/rfc/rfc1998.html#section-4)).

Before that, a customer that wanted special treatment typically needed its provider to customize router configuration, and the work had to be repeated each time something changed ([RFC 1998 §1, §2](https://www.rfc-editor.org/rfc/rfc1998.html#section-2)). With agreed community values the provider can apply one uniform configuration, and the customer, being in a better position to understand its own topology and policy, sends the tag ([RFC 1998 §3.2](https://www.rfc-editor.org/rfc/rfc1998.html#section-3.2)).

**A bigger tag.** Standard communities have room for a 2-byte AS number only. Large communities, published as RFC 8092 in February 2017, make room for 4-byte AS numbers; Concepts explains the format ([RFC 8092 §1](https://www.rfc-editor.org/rfc/rfc8092.html#section-1)).

**Where it's used today.** Networks have offered blackholing, dropping traffic toward an address under a distributed denial-of-service attack. Because each network used its own trigger, RFC 7999 (October 2016) defined one well-known community for it, `BLACKHOLE` ([RFC 7999 §1](https://www.rfc-editor.org/rfc/rfc7999.html#section-1)).

**Where this lab fits.** This is the last of four labs in the policy and communities series of the BGP module. In `ingress-filters`, `communities-localpref` and `valley-free`, the provider set every tag and made every decision. Here the customer sets tags too, and the provider acts on them.

## Before you start

<!-- only: srl -->
- `bgp-policy-communities-valley-free`: valley-free export policies and community matching.
<!-- /only -->
<!-- only: frr -->
- `bgp-policy-communities-valley-free-frr`: valley-free export policies and community matching.
<!-- /only -->
- The three relationship tags that isp stamps at ingress, and the rule that a policy stops at the first match.

## Scenario

<!-- only: srl -->
`isp` (Nokia SR Linux, Autonomous System (AS) 65001) now enforces valley-free routing. It advertises all three of `cust`'s prefixes (`192.168.1.0/24`, `198.51.100.0/24`, `198.51.101.0/24`) to both `peer` (AS 65200) and `transit` (AS 65300). Now `cust` (FRRouting (FRR), AS 65100) wants two changes. `198.51.101.0/24` must stay strictly inside AS 65001. `198.51.100.0/24` should reach `peer` but not `transit`. In this lab you do both with `NO_EXPORT` and Large Communities.
<!-- /only -->
<!-- only: frr -->
`isp` (FRRouting (FRR), Autonomous System (AS) 65001) now enforces valley-free routing. It advertises all three of `cust`'s prefixes (`192.168.1.0/24`, `198.51.100.0/24`, `198.51.101.0/24`) to both `peer` (AS 65200) and `transit` (AS 65300). Now `cust` (FRR, AS 65100) wants two changes. `198.51.101.0/24` must stay strictly inside AS 65001. `198.51.100.0/24` should reach `peer` but not `transit`. In this lab you do both with `NO_EXPORT` and Large Communities.
<!-- /only -->

| Prefix | Customer goal | Community signal | Result on `peer` / `transit` |
|---|---|---|---|
| `198.51.101.0/24` | Local to AS 65001 only | `no-export` (Request for Comments (RFC) 1997) | Suppressed from both |
| `198.51.100.0/24` | Reach `peer`, hide from `transit` | `65001:1:65300` (RFC 8092) | Reaches `peer`, blocked from `transit` |

## Concepts for this lab

**The idea: the customer tags its own routes.** The customer attaches a community, and the provider acts on it. That is self-service signaling. Two kinds of community do it (see `bgp-reading-policy-and-communities` for the full wire formats).

**1. Well-known communities (RFC 1997).** These are reserved 32-bit values. Every community-aware Border Gateway Protocol (BGP) speaker implements them by itself, with no custom policy ([RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html)).

- **`NO_EXPORT`** (`0xFFFFFF01`) keeps a route inside the AS that receives it. Internal BGP (iBGP) may still carry it across your backbone, but no External BGP (eBGP) neighbor gets it.
- **`NO_ADVERTISE`** (`0xFFFFFF02`) is stricter: don't pass the route to *any* peer, iBGP included.

What are they for? One of RFC 1997's own examples is aggregation. A network advertises an aggregate prefix and also the more-specific component prefixes, to optimize "next hop" routing. The components are only useful to the neighboring peer, or perhaps its AS, so a community lets that neighbor filter them and keeps them from propagating beyond their intended scope ([RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html)).

The tag still depends on the neighbor's configuration. RFC 8642 found that vendors differ in whether a policy that sets new communities also wipes the well-known ones, and it advises confirming with a neighbor how it treats a community before you rely on it ([RFC 8642 §6](https://www.rfc-editor.org/rfc/rfc8642.html#section-6)).

**2. Large communities (RFC 8092).** `NO_EXPORT` is all or nothing. To say "send this to `peer` but not to AS 65300", the customer needs a tag that can name a target AS. A large community is 96 bits: three 32-bit unsigned numbers, `Global-Administrator : Local-Data-1 : Local-Data-2`. It travels in an optional transitive attribute, type `32`.

Why a new format? A standard community is 16 bits plus 16 bits (`16:16`). That broke once 4-octet Autonomous System Numbers (ASNs, RFC 6793) arrived: a 4-byte ASN doesn't fit in 16 bits.

The 64-bit Extended Communities (RFC 4360, type `16`) don't fit either: RFC 8092 says their six-byte value rules out putting a 4-byte ASN in both the Global Administrator and the Local Administrator fields ([RFC 8092 §1](https://www.rfc-editor.org/rfc/rfc8092.html#section-1)). The three formats side by side:

```figure
type: header
title: "Standard community: 4 bytes, written 65001:100"
note: "Layout from RFC 1997."
fields:
  - {name: Autonomous System, short: ASN, bits: 16, value: 65001, about: "The AS that defines the tag"}
  - {name: Value, bits: 16, value: 100, about: "What that AS means by the tag"}
```

```figure
type: header
title: "Extended community: 8 bytes"
note: "Layout from RFC 4360 §2, §3."
fields:
  - {name: Type (high-order), short: Type, bits: 8, about: "Community family and whether it is transitive"}
  - {name: Sub-Type (low-order), short: Sub-Type, bits: 8, about: "Which community within that family, such as route target"}
  - {name: Value, bits: 48, about: "Structure depends on the type"}
```

```figure
type: header
title: "Large community: 12 bytes, written 65001:1:65300"
note: "Layout from RFC 8092 §3."
fields:
  - {name: Global Administrator, bits: 32, value: 65001, about: "The AS number that defines the tag, up to 4 bytes"}
  - {name: Local Data Part 1, bits: 32, value: 1, highlight: true, about: "First number the administrator defines, here the action"}
  - {name: Local Data Part 2, bits: 32, value: 65300, highlight: true, about: "Second number the administrator defines, here the target AS"}
```

**What the numbers mean.** RFC 8195 describes a layout of ASN:Function:Parameter, with the function in Local Data Part 1 and, for a "do not export to AS x" function, the neighboring ASN as the parameter ([RFC 8195 §2, §4.1.1](https://www.rfc-editor.org/rfc/rfc8195.html#section-4.1.1)). This lab writes that as `Operator-ASN : Action : Target-ASN`. The numbers mean only what the operator publishes. In AS 65001's scheme, `65001:1:65300` means "AS 65001, do action 1 (do not advertise) toward AS 65300":

```text
Global-Administrator : Local-Data-1 (Action) : Local-Data-2 (Target ASN)
       65001         :          1            :          65300
```

**What `isp` will do with each prefix:**

- **`198.51.101.0/24` (`no-export`).** `isp` accepts it into `Loc-RIB`, the routes it uses. It would share it over iBGP inside AS `65001`. But it withholds it from both `peer` and `transit` by itself, with no export rule at all.
<!-- only: srl -->
- **`198.51.100.0/24` (`65001:1:65300`).** `cust` attaches the large community. `isp`'s `import-cust` then adds `65001:100`, so the route enters `Loc-RIB` carrying **both**. In `export-to-peer` it matches `comm-cust` and goes out normally.
<!-- /only -->
<!-- only: frr -->
- **`198.51.100.0/24` (`65001:1:65300`).** `cust` attaches the large community. `isp`'s `import-cust` then adds `65001:100` (`additive`), so the route enters `Loc-RIB` carrying **both**. In `export-to-peer` it matches `comm-cust` and goes out normally.
<!-- /only -->

<!-- only: srl -->
  In `export-to-transit`, **statement order is critical**. A `reject` statement matching `65001:1:65300` must sit *before* the general `accept` statement matching `65001:100`. Otherwise `statement 10` matches first and leaks the prefix to `transit`. SR Linux runs policy statements in the order they were inserted (`ordered-by-user`), not by statement number. So Task 1 deletes and re-adds `statement 10` after inserting `statement 5`.
<!-- /only -->
<!-- only: frr -->
  In `export-to-transit`, **sequence order is critical**. A `deny` sequence matching `65001:1:65300` must sit *before* the `permit 10` that matches `65001:100`. Otherwise `permit 10` matches first and leaks the prefix to `transit`. FRR always runs sequences in numeric order, whatever order you typed them in, so a new `deny 5` lands ahead of `permit 10` on its own. (Leaving gaps between sequence numbers, `10`, `20`, `30`, is the habit that makes this possible.)
<!-- /only -->

## Well-known `NO_EXPORT` and RFC 8092 Large Communities

Customers often need to steer where their Internet Service Provider (ISP) advertises specific prefixes, without opening a support ticket. Task 1 uses both tools from the Concepts:

- **`NO_EXPORT`** is a built-in "do not leave this AS" sticker that every BGP router understands. `cust` attaches it to `198.51.101.0/24`, and `isp` needs no custom export policy.
- **A large community** handles the finer request. `cust` attaches `65001:1:65300` to `198.51.100.0/24`, and one new rule on `isp` acts on it.

Step through both signals, as they'll behave once Task 1 is in place:

<!-- only: srl -->
```show
title: Two customer signals, two different reaches
text: Simulated. How isp treats each tagged prefix after Task 1.
tables:
  "Where each prefix ends up":
    columns: [prefix, signal, peer, transit]
    rows: []
simulate:
  - caption: cust announces 198.51.101.0/24 with NO_EXPORT and 198.51.100.0/24 with large community 65001:1:65300. isp also adds its own 65001:100 to both.
    send:
      - {from: cust, to: isp, label: "101/24 no-export", color: "#2b8a3e"}
      - {from: cust, to: isp, label: "100/24 65001:1:65300", color: "#2b8a3e", at: 0.4}
  - caption: NO_EXPORT needs no policy at all. isp keeps 198.51.101.0/24 for its own use but sends it to no eBGP neighbor.
    send:
      - {from: isp, to: peer, label: "198.51.101.0/24", color: "#c92a2a", drop: "no-export"}
      - {from: isp, to: transit, label: "198.51.101.0/24", color: "#c92a2a", drop: "no-export"}
    tables: {"Where each prefix ends up": {set: [["198.51.101.0/24", "no-export", "-", "-"]]}}
  - caption: 198.51.100.0/24 goes to peer, because export-to-peer has no rule about 65001:1:65300 and accepts 65001:100.
    send: [{from: isp, to: peer, label: "198.51.100.0/24", color: "#2b8a3e"}]
    tables: {"Where each prefix ends up": {set: [["198.51.100.0/24", "65001:1:65300", sent, "-"]]}}
  - caption: export-to-transit checks statement 5 first, lc-no-transit, and rejects it before statement 10 can accept its 65001:100.
    send: [{from: isp, to: transit, label: "198.51.100.0/24", color: "#c92a2a", drop: "statement 5"}]
    tables: {"Where each prefix ends up": {set: [["198.51.100.0/24", "65001:1:65300", sent, "rejected"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Two customer signals, two different reaches
text: Simulated. How isp treats each tagged prefix after Task 1.
tables:
  "Where each prefix ends up":
    columns: [prefix, signal, peer, transit]
    rows: []
simulate:
  - caption: cust announces 198.51.101.0/24 with NO_EXPORT and 198.51.100.0/24 with large community 65001:1:65300. isp also adds its own 65001:100 to both.
    send:
      - {from: cust, to: isp, label: "101/24 no-export", color: "#2b8a3e"}
      - {from: cust, to: isp, label: "100/24 65001:1:65300", color: "#2b8a3e", at: 0.4}
  - caption: NO_EXPORT needs no policy at all. isp keeps 198.51.101.0/24 for its own use but sends it to no eBGP neighbor.
    send:
      - {from: isp, to: peer, label: "198.51.101.0/24", color: "#c92a2a", drop: "no-export"}
      - {from: isp, to: transit, label: "198.51.101.0/24", color: "#c92a2a", drop: "no-export"}
    tables: {"Where each prefix ends up": {set: [["198.51.101.0/24", "no-export", "-", "-"]]}}
  - caption: 198.51.100.0/24 goes to peer, because export-to-peer has no rule about 65001:1:65300 and accepts 65001:100.
    send: [{from: isp, to: peer, label: "198.51.100.0/24", color: "#2b8a3e"}]
    tables: {"Where each prefix ends up": {set: [["198.51.100.0/24", "65001:1:65300", sent, "-"]]}}
  - caption: export-to-transit runs deny 5 first, matching lc-no-transit, and drops it before permit 10 can accept its 65001:100.
    send: [{from: isp, to: transit, label: "198.51.100.0/24", color: "#c92a2a", drop: "deny 5"}]
    tables: {"Where each prefix ends up": {set: [["198.51.100.0/24", "65001:1:65300", sent, "rejected"]]}}
```
<!-- /only -->

**Predict:** The card shows where each prefix ends up. But what about `isp` itself? Will `198.51.101.0/24` (`no-export`) still be a usable route on `isp`? And what will `isp`'s view of that route say about where it was advertised?

<!-- only: srl -->
**Task 1.** On `cust` (FRR), in `route-map TO-ISP`, tag `198.51.100.0/24` with Large Community `65001:1:65300` and `198.51.101.0/24` with well-known `no-export`. Then on `isp` (SR Linux), add `statement 5` (before `statement 10`) in `export-to-transit` to reject `lc-no-transit`:
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `cust`, in `route-map TO-ISP`, tag `198.51.100.0/24` with Large Community `65001:1:65300` and `198.51.101.0/24` with well-known `no-export`. Then on `isp`, add a large-community list `lc-no-transit` and a `deny 5` sequence in `export-to-transit` that matches it:
<!-- /only -->

```on:cust
configure terminal
ip prefix-list PFX-NO-TRANSIT seq 10 permit 198.51.100.0/24
ip prefix-list PFX-NO-EXPORT seq 10 permit 198.51.101.0/24
route-map TO-ISP permit 10
 match ip address prefix-list PFX-NO-TRANSIT
 set large-community 65001:1:65300 additive
exit
route-map TO-ISP permit 20
 match ip address prefix-list PFX-NO-EXPORT
 set community no-export additive
exit
end
```

<!-- only: srl -->
```vendors
junos:
  cmd: |
    set policy-options community lc-no-transit members large:65001:1:65300
    set policy-options policy-statement to-isp term 1 from route-filter 198.51.100.0/24 exact
    set policy-options policy-statement to-isp term 1 then community add lc-no-transit
    set policy-options policy-statement to-isp term 1 then accept
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/example/example-configuring-bgp-large-communities.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    route-map TO-ISP permit 10
     # match 198.51.100.0/24 here, as in the FRR config
     set large-community 65001:1:65300 additive
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-large-comm.html
junos:
  cmd: |
    set policy-options community lc-no-transit members large:65001:1:65300
    set policy-options policy-statement TO-ISP term 1 from route-filter 198.51.100.0/24 exact
    set policy-options policy-statement TO-ISP term 1 then community add lc-no-transit
    set policy-options policy-statement TO-ISP term 1 then accept
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/example/example-configuring-bgp-large-communities.html
```
<!-- /only -->

<!-- only: srl -->
```on:isp
enter candidate
delete / routing-policy policy export-to-transit statement 10
set / routing-policy community-set lc-no-transit member [ 65001:1:65300 ]
set / routing-policy policy export-to-transit statement 5 match bgp community-set lc-no-transit
set / routing-policy policy export-to-transit statement 5 action policy-result reject
set / routing-policy policy export-to-transit statement 10 match bgp community-set comm-cust
set / routing-policy policy export-to-transit statement 10 action policy-result accept
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:isp
configure terminal
bgp large-community-list standard lc-no-transit seq 10 permit 65001:1:65300
route-map export-to-transit deny 5
 match large-community lc-no-transit
exit
end
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: |
    ip large-community-list standard LC-NO-TRANSIT permit 65001:1:65300
    route-map EXPORT-TO-TRANSIT deny 5
     match large-community LC-NO-TRANSIT
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-large-comm.html
sros:
  cmd: |
    /configure policy-options community "lc-no-transit" member "65001:1:65300"
    /configure policy-options policy-statement "export-to-transit" entry 5 from community name "lc-no-transit"
    /configure policy-options policy-statement "export-to-transit" entry 5 action action-type reject
  doc: https://documentation.nokia.com/sr/26-7/7750-sr/books/md-cli-command-reference/policy-options-policy-options_0.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    ip large-community-list standard lc-no-transit permit 65001:1:65300
    route-map export-to-transit deny 5
     match large-community lc-no-transit
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-large-comm.html
```
<!-- /only -->

<!-- only: srl -->
SR Linux evaluates policy statements in insertion order (`ordered-by-user`), not numerically by name, so deleting and re-adding `statement 10` places `statement 5` ahead of it.
<!-- /only -->
<!-- only: frr -->
A `deny` sequence ends the route-map for whatever it matches: the route isn't advertised, and `permit 10` never sees it.
<!-- /only -->

<!-- only: srl -->
Wait 5 seconds, then inspect both prefixes on `isp` and `transit`:
<!-- /only -->
<!-- only: frr -->
Wait a few seconds, then inspect both prefixes on `isp`, and `transit`'s table:
<!-- /only -->

<!-- only: srl -->
```on:isp
show network-instance default protocols bgp routes ipv4 prefix 198.51.100.0/24 detail
show network-instance default protocols bgp routes ipv4 prefix 198.51.101.0/24 detail
```
<!-- /only -->
<!-- only: frr -->
```on:isp
show bgp ipv4 unicast 198.51.100.0/24
show bgp ipv4 unicast 198.51.101.0/24
show route-map export-to-transit
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 198.51.100.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
junos:
  cmd: show route 198.51.100.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-detail.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp 198.51.100.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 198.51.100.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp routes 198.51.100.0/24 detail
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```
<!-- /only -->

```on:transit
show bgp ipv4 unicast
```

<!-- only: srl -->
On `isp`, `198.51.100.0/24` shows `Communities : 65001:100, 65001:1:65300` and `was advertised to: [ 10.0.2.1 ]` (`peer` only), while `198.51.101.0/24` shows `no-export` and is advertised to no eBGP peer. Run **Traceroute h1 → h2** from **Tests** to confirm `h1 → cust → isp → peer → h2` still works.
<!-- /only -->
<!-- only: frr -->
On `isp`:

```text
BGP routing table entry for 198.51.100.0/24, version 17
Paths: (1 available, best #1, table default)
  Advertised to peers:
  10.0.1.1 10.0.2.1
  65100
    10.0.1.1 from 10.0.1.1 (10.255.0.2)
      Origin IGP, metric 0, localpref 200, valid, external, best (First path received)
      Community: 65001:100
      Large Community: 65001:1:65300

BGP routing table entry for 198.51.101.0/24, version 18
Paths: (1 available, best #1, table default, not advertised to EBGP peer)
  Not advertised to any peer
  65100
    10.0.1.1 from 10.0.1.1 (10.255.0.2)
      Origin IGP, metric 0, localpref 200, valid, external, best (First path received)
      Community: 65001:100 no-export
```

`198.51.100.0/24` is advertised to `cust` (`10.0.1.1`, which drops it on seeing its own AS in the path) and `peer` (`10.0.2.1`), but not to `transit` (`10.0.3.1`). `198.51.101.0/24` carries `no-export` beside the `65001:100` tag `isp` added, and FRR spells out the consequence on the `Paths:` line: `not advertised to EBGP peer`. In `show route-map export-to-transit`, under `BGP:`, the `deny, sequence 5` entry has its own `Invoked` count, so you can see the new sequence doing its work. (FRR prints the route-map once per routing daemon; only the `BGP:` block is in use here.)

On `transit`, `198.51.100.0/24` and `198.51.101.0/24` are gone; only `192.168.1.0/24` still arrives from `isp`. Run **Traceroute h1 → h2** from **Tests** to confirm `h1 → cust → isp → peer → h2` still works.
<!-- /only -->

Step through the UPDATE messages behind that output, with the signals `cust` attached:

<!-- only: srl -->
```show
title: Selective suppression via NO_EXPORT and Large Community 65001:1:65300
text: After Task 1, 198.51.101.0/24 (no-export) stays inside isp, while 198.51.100.0/24 (65001:1:65300) reaches peer but is blocked from transit.
simulate:
  - caption: cust's route-map TO-ISP attaches well-known NO_EXPORT to 198.51.101.0/24. isp accepts it (adding its own 65001:100) but, by RFC 1997, sends it to no eBGP neighbor.
    send:
      - {from: cust, to: isp, label: "198.51.101.0/24 [no-export]", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.101.0/24, AS_PATH: "65100", COMMUNITY: no-export}, tag: [NLRI, COMMUNITY]}
    ports: {isp:e1-1: {text: "101/24: keep", tone: warn}}
  - caption: cust attaches Large Community 65001:1:65300 to 198.51.100.0/24, which asks isp (global administrator 65001) not to advertise it (action 1) to AS 65300.
    send:
      - {from: cust, to: isp, label: "198.51.100.0/24 [65001:1:65300]", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65100", LARGE_COMMUNITY: "65001:1:65300"}, tag: [NLRI, LARGE_COMMUNITY]}
  - caption: export-to-peer has no rule about the large community and accepts the 65001:100 tag, so peer gets 198.51.100.0/24.
    send:
      - {from: isp, to: peer, label: "198.51.100.0/24 → peer (OK)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65001 65100, NEXT_HOP: 10.0.2.0}, tag: [NLRI, AS_PATH]}
  - caption: export-to-transit checks statement 5 first. It matches lc-no-transit and rejects the route before statement 10 is ever checked. transit gets neither prefix.
    send:
      - {from: isp, to: transit, label: "198.51.100.0/24 → transit (BLOCKED)", color: "#c92a2a", drop: "statement 5 (lc-no-transit)"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Selective suppression via NO_EXPORT and Large Community 65001:1:65300
text: After Task 1, 198.51.101.0/24 (no-export) stays inside isp, while 198.51.100.0/24 (65001:1:65300) reaches peer but is blocked from transit.
simulate:
  - caption: cust's route-map TO-ISP attaches well-known NO_EXPORT to 198.51.101.0/24. isp accepts it (adding its own 65001:100) but, by RFC 1997, sends it to no eBGP neighbor.
    send:
      - {from: cust, to: isp, label: "198.51.101.0/24 [no-export]", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.101.0/24, AS_PATH: "65100", COMMUNITY: no-export}, tag: [NLRI, COMMUNITY]}
    ports: {isp:eth1: {text: "101/24: keep", tone: warn}}
  - caption: cust attaches Large Community 65001:1:65300 to 198.51.100.0/24, which asks isp (global administrator 65001) not to advertise it (action 1) to AS 65300.
    send:
      - {from: cust, to: isp, label: "198.51.100.0/24 [65001:1:65300]", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65100", LARGE_COMMUNITY: "65001:1:65300"}, tag: [NLRI, LARGE_COMMUNITY]}
  - caption: export-to-peer has no rule about the large community and permits the 65001:100 tag, so peer gets 198.51.100.0/24.
    send:
      - {from: isp, to: peer, label: "198.51.100.0/24 → peer (OK)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65001 65100, NEXT_HOP: 10.0.2.0}, tag: [NLRI, AS_PATH]}
  - caption: export-to-transit runs deny 5 first. It matches lc-no-transit, so the route is dropped before permit 10 is ever checked. transit gets neither prefix.
    send:
      - {from: isp, to: transit, label: "198.51.100.0/24 → transit (BLOCKED)", color: "#c92a2a", drop: "deny 5 (lc-no-transit)"}
```
<!-- /only -->

### What happened

<!-- only: srl -->
Statement order inside `export-to-transit` did the work: placing `statement 5` (`lc-no-transit` → `reject`) **before** `statement 10` (`comm-cust` → `accept`) blocked `198.51.100.0/24` from AS 65300 even though it also carried `65001:100`. Meanwhile `198.51.101.0/24` needed no policy rule at all — SR Linux honored RFC 1997's built-in `no-export` automatically.
<!-- /only -->
<!-- only: frr -->
Sequence order inside `export-to-transit` did the work: `deny 5` (`lc-no-transit`) runs **before** `permit 10` (`comm-cust`), so it blocked `198.51.100.0/24` from AS 65300 even though the route also carried `65001:100`. Meanwhile `198.51.101.0/24` needed no policy rule at all — FRR honored RFC 1997's built-in `no-export` automatically.
<!-- /only -->

<!-- only: srl -->
```show
title: Why the order of the rules matters
text: export-to-transit on isp, checked for 198.51.100.0/24 (communities 65001:100 and 65001:1:65300), as solved and then reordered, from one VM run.
simplifies: For the what-if we moved the reject to statement 15, after statement 10, and committed it on isp; it isn't this lab's solution.
scene:
  type: table
  from: "bgp-policy-communities-customer-signaling, VM run after Task 1, then the reordered what-if on isp"
tables:
  "isp: export-to-transit":
    columns: [checked, statement, matches a route with, action, "198.51.100.0/24"]
    rows:
      - [1st, "5", "65001:1:65300 (lc-no-transit)", reject, "?"]
      - [2nd, "10", "65001:100 (comm-cust)", accept, "?"]
      - [last, default, anything left, reject, "?"]
simulate:
  - caption: "As solved, statement 5 is checked first. The route carries 65001:1:65300, the customer's \"don't send to AS 65300\", so statement 5 matches and rejects it. Checking stops at the first match."
    tables: {"isp: export-to-transit": {set: [[1st, "5", "65001:1:65300 (lc-no-transit)", reject, "match: rejected"], [2nd, "10", "65001:100 (comm-cust)", accept, "never checked"]]}}
    mark: {"isp: export-to-transit": {1st: {"198.51.100.0/24": ok}, 2nd: {"198.51.100.0/24": muted}}}
  - caption: "So isp advertises 1 route to transit, 192.168.1.0/24, and transit has no 198.51.100.0/24 from isp."
    mark: {"isp: export-to-transit": {1st: ok}}
  - caption: "The what-if: the same reject moved after the accept (statement 15). Now statement 10 is checked first. The route also carries 65001:100, so statement 10 matches and accepts it, and the reject is never reached."
    tables: {"isp: export-to-transit": {set: [[1st, "10", "65001:100 (comm-cust)", accept, "match: sent"], [2nd, "15", "65001:1:65300 (lc-no-transit)", reject, "never checked"]]}}
    mark: {"isp: export-to-transit": {1st: {"198.51.100.0/24": bad}, 2nd: {"198.51.100.0/24": muted}}}
  - caption: "isp now advertises 2 routes to transit, and transit holds 198.51.100.0/24 with Large Community 65001:1:65300 still on it: the customer's request, carried along and silently ignored."
    mark: {"isp: export-to-transit": {1st: bad}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Why the order of the rules matters
text: "Simulated. A what-if: export-to-transit with permit 10 placed before the deny."
simulate:
  - caption: 198.51.100.0/24 carries both 65001:100 and 65001:1:65300. The permit matching 65001:100 is checked first.
    ports: {isp:eth3: {text: "permit matches", tone: warn}}
  - caption: Evaluation stops at the first match, so the route is sent to transit and the deny is never reached. The customer's request is silently ignored.
    send: [{from: isp, to: transit, label: "198.51.100.0/24", color: "#c92a2a"}]
    ports: {isp:eth3: {text: leaked, tone: bad}}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: 4-octet ASNs, RFC 8092 wire format, and vendor community syntax</summary>

Well-known `NO_EXPORT` has the fixed 32-bit value `0xFFFFFF01` (RFC 1997). The Concepts explain why standard and extended communities couldn't carry `32-bit ASN : Action : 32-bit Target ASN`. **RFC 8092** solved this with a **96-bit** optional transitive attribute (type `32`), and **RFC 8195** documents operator conventions such as `ASN:Action:Target` (the RFC's own field names are ASN, Function and Parameter, §2).

<!-- only: srl -->
**SR Linux vs FRR:** SR Linux 25.10 stores standard, well-known, and large communities in one unified `community-set`, while FRR 10.4 separates `bgp community-list` / `set community` from `bgp large-community-list` / `set large-community`.
<!-- /only -->
<!-- only: frr -->
**Vendor syntax:** FRR 10.4 separates `bgp community-list` / `set community` from `bgp large-community-list` / `set large-community`, as Cisco does; Nokia SR Linux 25.10 keeps standard, well-known, and large communities in one unified `community-set`. Whatever the syntax, the wire format is the same, so a customer on one vendor can signal a provider on another.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: the well-known communities and what each one does</summary>

Well-known communities are values in the reserved range `65535:0`–`65535:65535` (`0xFFFF0000`–`0xFFFFFFFF`). Only the first three below come from RFC 1997, which says every community-aware BGP speaker implements them. The others were defined later. A router acts on them only if a policy or a feature tells it to.

| Value | Name | Defined in | What it does |
| --- | --- | --- | --- |
| `0xFFFFFF01` (`65535:65281`) | `NO_EXPORT` | RFC 1997 | Don't send outside this AS (or outside this confederation) |
| `0xFFFFFF02` (`65535:65282`) | `NO_ADVERTISE` | RFC 1997 | Don't send to any peer, iBGP included |
| `0xFFFFFF03` (`65535:65283`) | `NO_EXPORT_SUBCONFED` | RFC 1997 | Don't send to any external peer, including other member ASes of a confederation (one AS split inside into several smaller ones) |
| `65535:0` | `GRACEFUL_SHUTDOWN` | RFC 8326 | "I'm about to take this link down": receivers lower `LOCAL_PREF` so traffic moves first |
| `65535:1` | `ACCEPT_OWN` | RFC 7611 | Lets a Provider Edge router accept a Virtual Private Network (VPN) route it originated itself, after a route reflector (a router that passes iBGP routes on to other iBGP routers) changed the route's targets |
| `65535:6` / `65535:7` | `LLGR_STALE` / `NO_LLGR` | RFC 9494 | Long-lived graceful restart marking |
| `65535:666` | `BLACKHOLE` | RFC 7999 | "Drop traffic to this prefix", honored only where the provider has agreed to it |

`NO_EXPORT` is checked when a route is **sent**, not when it is received. That's why `isp` keeps `198.51.101.0/24` in its own `Loc-RIB` and still uses it to forward traffic to `cust`. It just never puts it in an eBGP `Adj-RIB-Out`, the routes it sends a neighbor.

A mistake to avoid: a customer attaching `NO_EXPORT` to its **only** announcement of a prefix to a single upstream. The upstream uses the route but never re-announces it. So the rest of the Internet can't reach that prefix through that upstream. `NO_EXPORT` suits more-specific routes used for traffic engineering inside a provider, with a covering aggregate announced normally.

One more registered value shows the limits of a tag. NOPEER (RFC 3765, April 2004; the name points at its job, keeping a route off peering links) lets the origin say that a route need not cross peering links between other networks, far beyond its own neighbors. The RFC's author, G. Huston of Telstra, proposed it to help slow the growth of the routing table: more-specific routes used for traffic engineering often travel well past the point where they steer anything ([RFC 3765 §3](https://www.rfc-editor.org/rfc/rfc3765.html#section-3)).

But it is only advisory. It permits a network not to pass the route on, and doesn't require that.

</details>

<details class="deeper"><summary>Going deeper: a large community byte by byte</summary>

`65001:1:65300` is three 4-byte unsigned integers, so it is always 12 bytes:

| Field | Decimal | Hex on the wire |
| --- | --- | --- |
| Global Administrator | 65001 | `00 00 FD E9` |
| Local Data Part 1 | 1 | `00 00 00 01` |
| Local Data Part 2 | 65300 | `00 00 FF 14` |

The attribute in the BGP UPDATE message adds a 3-byte header: flags `0xC0` (optional, transitive), type `32` (`0x20`), length `12` (`0x0C`). So the whole attribute is `C0 20 0C 00 00 FD E9 00 00 00 01 00 00 FF 14`, 15 bytes. A second large community on the same route adds 12 more bytes and changes the length to 24.

RFC 8092 rules that matter in practice:

- The attribute length must be a non-zero multiple of 12. If it isn't, the receiver treats the UPDATE as a withdrawal of its routes instead of resetting the session (RFC 8092 §6, using the RFC 7606 treat-as-withdraw approach).
- Senders must not repeat a value, and a receiver silently removes any duplicates (§3); duplicates alone don't make the attribute malformed.
- The Global Administrator should be the ASN of the network that defines the meaning, and the Local Data parts mean what that ASN's owner says (§3). A first field that is someone else's ASN therefore has no meaning agreed with its owner. The RFC also advises against the reserved ASNs 0, 65535 and 4294967295.

The same request written as a standard community would need two 32-bit ASNs in 32 bits in total, which is impossible once either ASN is above 65535. That mismatch with 4-byte ASNs is the problem RFC 8092 §1 gives as its reason for large communities.

</details>

<details class="deeper"><summary>Going deeper: how a provider implements action communities</summary>

An action community does nothing until the provider writes a policy that looks for it. In this lab, `65001:1:65300` works only because `isp`'s export policy toward `transit` has a statement that matches it and rejects. In this lesson's own summary, a safe implementation of each action has three pieces:

1. **Accept it only from customers.** Scrub `65001:*:*` large communities and `65001:*` standard communities from peers and transit at import, so only customers can ask for actions. RFC 7454 §11 likewise recommends scrubbing inbound communities that carry your own number, except those you let neighbors use ([RFC 7454 §11](https://www.rfc-editor.org/rfc/rfc7454.html#section-11)).
2. **Check the prefix first.** The action applies only to prefixes that already passed the customer's prefix filter. Otherwise a customer could, for example, attach a "do not advertise" or blackhole value to a prefix it doesn't own.
3. **Match it at export, before the general accept.** The "do not send to AS X" check sits in the policy toward AS X, ahead of the statement that accepts all customer routes.

RFC 8195 §4 gives example action families: do not export to a given AS or region, prepend toward a given AS or region, and change `LOCAL_PREF` inside the provider (making the link a backup). Blackholing (RFC 7999) is another. RFC 8195 §2 encourages providers to publish the values they support.

The price of customer signaling is that the provider now acts on instructions from outside, which is why the three pieces above matter. The idea dates from 1996; the Introduction tells how it began.

Blackholing deserves extra care. A `/32` with `BLACKHOLE` makes the provider drop all traffic toward that address. That is the point during an attack, and a disaster if misused. RFC 7999 says:

- a receiver accepts it only under conditions agreed with the customer, such as prefixes the customer is authorized to announce (§3.3);
- blackhole prefixes are typically `/32` or `/128`;
- the receiver should add `NO_EXPORT` or `NO_ADVERTISE`, so the blackhole stays local (§3.2).

A shared value exists because different networks used different triggers, which RFC 7999 calls unnecessarily complex and error-prone for operators ([RFC 7999 §1](https://www.rfc-editor.org/rfc/rfc7999.html#section-1)).

</details>

<!-- only: srl -->
```quiz
question: "Why did `isp` need no policy change at all for `198.51.101.0/24` (`no-export`)?"
choices:
  - text: "NO_EXPORT is a well-known community that every BGP router acts on by itself"
    correct: true
    why: "RFC 1997 reserves it with a fixed meaning: never advertise outside the local AS. No custom rule is needed."
  - text: "`export-to-transit` statement 5 covers it too"
    why: "Statement 5 matches the large community `65001:1:65300` only. `198.51.101.0/24` is held back by NO_EXPORT on every eBGP session."
  - text: "`cust` didn't announce it to `isp`"
    why: "`cust` did announce it, and `isp` has it in its table. It just isn't passed to any other AS."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why did `isp` need no policy change at all for `198.51.101.0/24` (`no-export`)?"
choices:
  - text: "NO_EXPORT is a well-known community that every BGP router acts on by itself"
    correct: true
    why: "RFC 1997 reserves it with a fixed meaning: never advertise outside the local AS. No custom rule is needed."
  - text: "`export-to-transit` deny 5 covers it too"
    why: "`deny 5` matches the large community `65001:1:65300` only. `198.51.101.0/24` is held back by NO_EXPORT on every eBGP session."
  - text: "`cust` didn't announce it to `isp`"
    why: "`cust` did announce it, and `isp` has it in its table. It just isn't passed to any other AS."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "`198.51.100.0/24` carries `65001:100` and `65001:1:65300`. Why must the reject statement come before the customer-accept statement?"
choices:
  - text: "Statements are evaluated in order and the first match ends the evaluation"
    correct: true
    why: "If the general accept came first it would match `65001:100` and the specific reject would never be checked."
  - text: "Large communities are only checked after standard ones"
    why: "The policy checks whatever its statements ask for, in statement order, whatever the community type."
  - text: "Reject statements are ignored when they come last"
    why: "A reject works anywhere, but only on routes that reach it without matching an earlier statement."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "`198.51.100.0/24` carries `65001:100` and `65001:1:65300`. Why must `deny 5` come before `permit 10`?"
choices:
  - text: "Sequences are evaluated in order and the first match ends the evaluation"
    correct: true
    why: "If the general permit came first it would match `65001:100` and the specific deny would never be checked."
  - text: "Large communities are only checked after standard ones"
    why: "The route-map checks whatever its sequences ask for, in sequence order, whatever the community type."
  - text: "Deny sequences are ignored when they come last"
    why: "A deny works anywhere, but only on routes that reach it without matching an earlier sequence."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Why use `65001:1:65300` instead of NO_EXPORT for `198.51.100.0/24`?"
choices:
  - text: "NO_EXPORT would also block it from `peer`; the large community blocks only AS 65300"
    correct: true
    why: "NO_EXPORT stops every eBGP neighbor. The large community names one action and one target AS."
  - text: "NO_EXPORT doesn't work on SR Linux"
    why: "It works: `198.51.101.0/24` in this same lab is held back by NO_EXPORT."
  - text: "Standard communities can't carry the value 65300"
    why: "65300 fits in 16 bits. The issue is the meaning: NO_EXPORT has one fixed, all-or-nothing meaning."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why use `65001:1:65300` instead of NO_EXPORT for `198.51.100.0/24`?"
choices:
  - text: "NO_EXPORT would also block it from `peer`; the large community blocks only AS 65300"
    correct: true
    why: "NO_EXPORT stops every eBGP neighbor. The large community names one action and one target AS."
  - text: "NO_EXPORT isn't supported by FRR"
    why: "It works everywhere: `198.51.101.0/24` in this same lab is held back by NO_EXPORT."
  - text: "Standard communities can't carry the value 65300"
    why: "65300 fits in 16 bits. The issue is the meaning: NO_EXPORT has one fixed, all-or-nothing meaning."
```
<!-- /only -->

## Summary

- Customer signaling lets the customer steer its own routes: it attaches a community, and the provider's policy acts on it.
- NO_EXPORT is well-known, so a router that supports communities acts on it with no custom policy. The route stays inside the AS that receives it.
- NO_ADVERTISE is stricter: the route goes to no peer at all, iBGP included.
- A large community has three 32-bit fields. In isp's scheme they mean the operator's AS, an action and the target AS.
<!-- only: srl -->
- The specific reject must come before the general customer rule, because the first match decides. SR Linux runs statements in the order they were inserted, not by number.
<!-- /only -->
<!-- only: frr -->
- The specific deny must come before the general customer rule, because the first match decides. FRR runs sequences in numeric order, so a lower number is enough.
<!-- /only -->
- An action community does nothing until the provider writes a policy for it. Accept such tags only from customers, and only on prefixes that passed their filter.
- You sent two signals from cust: one prefix stayed inside AS 65001, and the other reached peer but not transit.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Well-known community | A reserved value whose meaning every community-aware router implements by itself | Concepts for this lab |
| NO_EXPORT | Keep the route inside the AS that receives it; iBGP may still carry it | Concepts for this lab |
| NO_ADVERTISE | Pass the route to no peer, iBGP included | Concepts for this lab |
| Large community | A 96-bit tag of three 32-bit numbers in an optional transitive attribute | Concepts for this lab |
| Global Administrator | The first field: the AS that defines what the tag means | Going deeper: a large community byte by byte |
| Action community | A tag that asks the provider to do something, and needs a policy that matches it | Going deeper: how a provider implements action communities |
| BLACKHOLE | A registered value that asks the provider to drop all traffic to a prefix | Going deeper: the well-known communities and what each one does |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-policy-communities-customer-signaling
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-policy-communities-customer-signaling-frr
```
<!-- /only -->

## Security lens

- If an ISP accepts Remotely Triggered Blackhole (RTBH) (`65535:666`, RFC 7999) or suppression communities without validating prefix ownership, one customer can blackhole or hide another customer's Internet Protocol (IP) space.
<!-- only: srl -->
- Notice it: inspect received communities and export targets with `show network-instance default protocols bgp routes ipv4 prefix 198.51.100.0/24 detail`.
<!-- /only -->
<!-- only: frr -->
- Notice it: inspect received communities and export targets with `show bgp ipv4 unicast 198.51.100.0/24` (its `Advertised to peers` line), or list every route carrying the signal with `show bgp ipv4 unicast large-community 65001:1:65300`.
<!-- /only -->
- Stop it: accept signaling communities only on prefixes that already passed the customer's ingress prefix-set (and Resource Public Key Infrastructure (RPKI) or Internet Routing Registry (IRR) validation), and strip internal action communities on egress.

## Further consideration

1. Suppose `isp` has an internal route reflector inside AS 65001. Does `no-export` stop `isp` from advertising `198.51.101.0/24` to its iBGP route reflector, and which well-known RFC 1997 community stops even iBGP propagation?
2. Some ISPs let customers signal `BLACKHOLE` (`65535:666`, RFC 7999) on a `/32` during a Distributed Denial-of-Service (DDoS) attack. What happens inside `isp` when that `/32` is accepted, and what guardrails stop a customer from blackholing someone else's IP?

## Reference

- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html): well-known communities: `NO_EXPORT`, `NO_ADVERTISE`, `NO_EXPORT_SUBCONFED` and the reserved range; the aggregation example
- [RFC 8092 §1, §3, §6, §8](https://www.rfc-editor.org/rfc/rfc8092.html#section-1), February 2017: BGP Large Communities Attribute: why a new format (Introduction, Concepts), format, duplicates, error handling, type code 32
- [RFC 4360 §2, §3](https://www.rfc-editor.org/rfc/rfc4360.html#section-2): BGP Extended Communities Attribute: type code 16, 8-byte format; the type and sub-type bytes (§3)
- [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793.html): four-octet AS numbers
- [RFC 7454 §11](https://www.rfc-editor.org/rfc/rfc7454.html#section-11): BGP Operations and Security: scrubbing inbound communities
<!-- only: srl -->
- [Nokia SR Linux 25.10 Routing Policy Documentation](https://documentation.nokia.com/srlinux/): unified `community-set`
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#large-communities-attribute): large communities and large-community lists
<!-- /only -->
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `set large-community additive`
- [RFC 8326](https://www.rfc-editor.org/rfc/rfc8326.html): GRACEFUL_SHUTDOWN community
- [RFC 7611](https://www.rfc-editor.org/rfc/rfc7611.html): ACCEPT_OWN (0xFFFF0001)
- [RFC 9494](https://www.rfc-editor.org/rfc/rfc9494.html): LLGR_STALE (0xFFFF0006) and NO_LLGR (0xFFFF0007)
- [RFC 8195 §2, §4, §4.1.1](https://www.rfc-editor.org/rfc/rfc8195.html#section-4.1.1): large community operational conventions: informational and action communities, action examples
- [RFC 7999 §3.2–3.3](https://www.rfc-editor.org/rfc/rfc7999.html#section-3.2), October 2016: the BLACKHOLE community, its local scope and when to accept it; why one shared value (§1, Introduction)
- [RFC 1998](https://www.rfc-editor.org/rfc/rfc1998.html): customer-set communities, described by authors at MCI Communications Corporation (§1, §2, §3.2, §4) (Introduction)
- [MCI Communications, Wikipedia](https://en.wikipedia.org/wiki/MCI_Communications): the company's name in 1996 (history only)
- [RFC 8642](https://www.rfc-editor.org/rfc/rfc8642.html): vendor differences when a policy sets communities, and asking the neighbor first (§3, §6)
- [RFC 3765](https://www.rfc-editor.org/rfc/rfc3765.html): the NOPEER community and its motivation (§2, §3)
