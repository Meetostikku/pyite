# BGP routing policy, communities, and valley-free economics

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the protocol separately run networks use to
tell each other which addresses they can reach. Each network decides for itself which routes to
accept, which to prefer and which to pass on. The BGP basics lesson, `bgp-primer`, and the first
lab, `bgp-ebgp-fundamentals-fsm-session`, tell its story.

**The problem.** Every BGP border is a business boundary. Accepting the wrong route lets a neighbor
hijack your traffic; advertising the wrong route turns your network into an unpaid transit bridge
for someone else. This lesson explains the tools operators use to enforce borders at scale: prefix
filters, Autonomous System (AS)-path regular expressions, Gao–Rexford economics, and BGP
communities.

**Why borders came to reject by default.** Many routers sent and accepted every route unless told
otherwise, a habit from the early Internet, when operators were permissive so that all networks
could reach each other. As the Internet became more densely connected, one misbehaving neighbor
could do far more harm. Request for Comments (RFC) 8212 changed the rule for external BGP (eBGP)
sessions in July 2017 ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1), and §3
for the rule).

**Why communities were invented.** Ravi Chandra and Paul Traina of Cisco and Tony Li published
[RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html) in August 1996. The Acceptable Use Policy (AUP)
of the US research backbone, the National Science Foundation Network (NSFNET), supported open
research and education and called other uses, including for-profit activity, not acceptable, with
some exceptions
([NSF, June 1992](https://discmaster.textfiles.com/view/13688/Internet%20Info%20CD-ROM%20(Walnut%20Creek)%20(1993).iso/info/nsfnet.txt)).
The RFC describes enforcing it with a complex policy routing database that generated huge prefix and
AS-path filter rules, and names the delays of maintaining it out of band: requests were mailed in,
and configurations were built in weekly runs.

**What followed.** RFC 1998, with MCI's customer-set local preference, appeared in the same month as
RFC 1997. RFC 8092, which defines large communities, was published in February 2017.

**Where this lesson fits.** It follows `bgp-reading-ibgp-and-best-path` and the best-path labs, and
it is the reading behind the policy and communities series: `bgp-policy-communities-ingress-filters`,
`bgp-policy-communities-communities-localpref`, `bgp-policy-communities-valley-free` and
`bgp-policy-communities-customer-signaling`. Multiprotocol BGP and convergence come next, in
`bgp-reading-mpbgp-and-convergence`.

## Before you start

- The earlier reading lesson on BGP sessions and the Routing Information Base (RIB) pipeline: how
  external BGP (eBGP) and internal BGP (iBGP) sessions come up, and how UPDATE messages carry routes.
- Best-path selection: a router compares Local Preference first, then AS path length, and the last
  tie-breakers at the end.

## Where a policy acts

```play
zoom: next
say: >-
  Every BGP border is a business boundary. Accept the wrong route and a neighbor can hijack your traffic;
  advertise the wrong one and you carry someone else's traffic for free. A routing policy is how an operator
  guards that border, so first, where does it sit? A BGP router keeps routes in three kinds of table, each a
  Routing Information Base, or RIB. Each neighbor has an Adj-RIB-In, holding the routes that neighbor sent.
  The router has one Loc-RIB, holding the routes it chose to use. And each neighbor has an Adj-RIB-Out,
  holding the routes the router will send that neighbor.
mark: [(none), ~, ~, ["Adj-RIB-In (one per neighbor): routes it sent", "Loc-RIB (one per router): routes it chose to use", "Adj-RIB-Out (one per neighbor): routes it will send"], "Adj-RIB-In (one per neighbor): routes it sent", "Loc-RIB (one per router): routes it chose to use", "Adj-RIB-Out (one per neighbor): routes it will send"]
```

A BGP router keeps routes in three kinds of table, each a Routing Information Base (RIB) (RFC
4271 §3.2):

- Each neighbor has an **Adj-RIB-In**: the routes that neighbor sent.
- The router has one **Loc-RIB**: the routes it chose to use.
- Each neighbor has an **Adj-RIB-Out**: the routes the router will send that neighbor.

```mermaid
flowchart LR
  IN["Adj-RIB-In (one per neighbor): routes it sent"] -->|"import policy (phase 1)"| LOC["Loc-RIB (one per router): routes it chose to use"]
  LOC -->|"export policy (phase 3)"| OUT["Adj-RIB-Out (one per neighbor): routes it will send"]
```

A policy is a gate between two of those tables. An **import policy** sits between a neighbor's
Adj-RIB-In and the Loc-RIB: a route it rejects never competes in best-path selection. An **export
policy** sits between the Loc-RIB and one neighbor's Adj-RIB-Out: a route it rejects is still used
by this router, it just isn't offered to that neighbor. `bgp-reading-sessions-and-ribs` draws the
pipeline table by table.

```play
zoom: same
say: >-
  A policy is a gate between two of those tables. An import policy sits between a neighbor's Adj-RIB-In and
  the Loc-RIB, and a route it rejects never competes in best-path selection. An export policy sits between
  the Loc-RIB and one neighbor's Adj-RIB-Out. A route it rejects is still used by this router; it just isn't
  offered to that neighbor.
mark: [["import policy (phase 1)", "export policy (phase 3)"], "import policy (phase 1)", "export policy (phase 3)", "Adj-RIB-Out (one per neighbor): routes it will send"]
```

RFC 4271 §9.1 calls the whole process the **Decision Process** and splits it into three phases.
Phase 1 gives every received route a degree of preference, or marks it ineligible; that is where
import policy acts. Phase 2 picks the best route for each prefix and puts it in the Loc-RIB.
Phase 3 copies Loc-RIB routes into each Adj-RIB-Out "according to configured policy", which is
where export policy acts.

One rule in Phase 1 matters for policy writers: the preference given to
a route may not depend on the existence or attributes of other routes. An import policy judges one
route at a time.

```play
zoom: same
say: >-
  RFC 4271 calls the whole process the Decision Process, and splits it into three phases. Phase 1 gives
  every received route a degree of preference, or marks it ineligible, and that is where import policy
  acts. Phase 2 picks the best route for each prefix and puts it in the Loc-RIB. Phase 3 copies Loc-RIB
  routes into each Adj-RIB-Out according to configured policy, which is where export policy acts. One rule
  in phase 1 matters to policy writers: the preference given to a route may not depend on the existence or
  attributes of other routes. An import policy judges one route at a time.
mark: [(none), "import policy (phase 1)", "Loc-RIB (one per router): routes it chose to use", "export policy (phase 3)", "import policy (phase 1)", ~]
```

Take `isp` (AS 65001) in the `bgp-policy-communities` labs. `cust` (AS 65100) announces
`198.51.100.0/24`. Follow the route through `isp`:

1. It lands in the Adj-RIB-In for `cust`.
2. `isp`'s import policy for `cust` checks it against the allowlist and stamps a community.
3. It wins in the Loc-RIB, because it is the only path.
4. Three export policies decide, separately, whether `cust`, `peer` and `transit` get a copy in an
   UPDATE message.

Four policies touched one route, and each could have stopped it at a different place.

```play
show: next
say: >-
  Now follow one route through a router. Take isp, AS 65001, with three neighbors: cust, peer and transit.
  cust, AS 65100, announces 198.51.100.0/24 to isp. isp stores it, as received, in the Adj-RIB-In for cust.
  Next, in phase 1, isp runs its import policy for cust. The prefix is on the allowlist, so the route is
  accepted and tagged as a customer route. With no other path to compare, the route is the best one. So in
  phase 2 it goes into the Loc-RIB, and isp now forwards traffic for 198.51.100.0/24 toward cust. In phase 3
  isp runs each export policy separately, and customer routes may go everywhere, so peer and transit each
  get a copy in an update message. isp records the route as sent in its Adj-RIB-Out for peer and in its
  Adj-RIB-Out for transit. Four policies touched one route, and each could have stopped it at a different
  place.
card: [0, 0, 1, ~, 2, ~, 3, ~, 4, ~, ~]
mark: [(none), ["isp AS 65001", "cust AS 65100", "peer AS 65200", "transit AS 65300"], "cust AS 65100", [Adj-RIB-In cust, received], ["import: accept", "isp AS 65001"], "accepted, tagged", [Loc-RIB, best], ~, ["peer AS 65200", "transit AS 65300"], [Adj-RIB-Out peer, Adj-RIB-Out transit, sent], ["import: accept", "isp AS 65001"]]
```

```show
title: One route, four policy gates
text: Step through cust's route crossing isp's import policy and its three export policies.
simplifies: The tables are drawn as a list of where the route is; real routers share one copy of a route between tables (RFC 4271 §3.2 allows that).
stage:
  nodes:
    cust: {at: [40, 150], label: "cust AS 65100"}
    isp: {at: [250, 150], label: "isp AS 65001"}
    peer: {at: [460, 50], label: "peer AS 65200"}
    transit: {at: [460, 250], label: "transit AS 65300"}
  links: [cust-isp, isp-peer, isp-transit]
tables:
  "isp: where 198.51.100.0/24 is":
    columns: [table, state]
    rows: []
simulate:
  - caption: cust announces 198.51.100.0/24. isp stores it, as received, in the Adj-RIB-In for cust.
    send: [{from: cust, to: isp, label: "198.51.100.0/24", color: "#2b8a3e"}]
    tables: {"isp: where 198.51.100.0/24 is": {set: [[Adj-RIB-In cust, received]]}}
  - caption: The import policy for cust runs (Decision Process phase 1). The prefix is on the allowlist, so the route is accepted and tagged as a customer route.
    ports: {isp:cust: {text: "import: accept", tone: ok}}
    tables: {"isp: where 198.51.100.0/24 is": {set: [[Adj-RIB-In cust, "accepted, tagged"]]}}
  - caption: With no other path to compare, the route is best and goes into the Loc-RIB (phase 2). isp now forwards traffic for 198.51.100.0/24 toward cust.
    tables: {"isp: where 198.51.100.0/24 is": {set: [[Loc-RIB, best]]}}
  - caption: Phase 3 runs each export policy. Customer routes may go everywhere, so peer and transit both get a copy in their Adj-RIB-Out and an UPDATE.
    send:
      - {from: isp, to: peer, label: "198.51.100.0/24", color: "#2b8a3e"}
      - {from: isp, to: transit, label: "198.51.100.0/24", color: "#2b8a3e", at: 1}
    tables: {"isp: where 198.51.100.0/24 is": {set: [[Adj-RIB-Out peer, sent], [Adj-RIB-Out transit, sent]]}}
```

## Filtering at ingress: prefix-sets and AS-path regex

```play
zoom: next
say: >-
  Before you decide how much you like a route, you must decide whether the neighbor is allowed to announce
  it at all. Operators combine two checks at an external BGP border: an allowlist of prefixes, and a regular
  expression matched against the text of the AS path. Start with the path. In these patterns the caret
  means "starts here" and the dollar sign means "ends here". So the first pattern, caret 65200 dollar,
  matches only the path 65200: routes that AS 65200 originated itself. It rejects 65200 65999, a route the
  peer passed on from another AS, and even 65200 65200, where the peer prepended itself. The second pattern
  adds a repeated group, so AS 65200 may prepend itself, and 65200 65200 matches too. The third, underscore
  65999 dollar, matches routes originated by AS 65999, whatever transit path comes before it, so 65999 65200
  is rejected. And caret dollar, with nothing between, matches an empty AS path: routes originated inside
  your own AS, so even a path of just 65100 is rejected.
mark: [(none), ~, ~, ["^65200$", "^65200(_65200)*$", "_65999$", "^$"], ["^65200$", "Starts (^) and ends ($) with 65200 — only directly originated routes", "only 65200", "65200 65999, 65200 65200"], ~, ["^65200(_65200)*$", "Direct from 65200, allowing 65200 to prepend itself", "65200, 65200 65200"], ["_65999$", "Originated by AS 65999 regardless of transit path", "65999 65200"], ["^$", "Empty AS_PATH — routes originated locally inside your own AS", "(empty)", "65100"]]
```

Before you decide how much you like a route, you must decide whether the neighbor is allowed to
announce it at all (RFC 7454). Operators combine two complementary checks
on External BGP (eBGP) ingress:

- **Prefix-sets (allowlists by Internet Protocol (IP) range):** Each prefix entry names a base
  network and an allowed mask-length range. Examples are `192.168.1.0/24 exact` (only the `/24`) or
  `198.51.100.0/22` with lengths `/22` to `/24`. Anything that misses the allowlist hits
  `default-action reject`. Internet Service Providers (ISPs) can build customer
  prefix-sets automatically from Internet Routing Registry (IRR) records
  ([RFC 7454 §6.1.2.2.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.2.2.1)).
  Resource Public Key Infrastructure (RPKI) Route Origin Authorizations (ROAs) are a second source
  of what a network may originate ([RFC 7454 §6.1.2.2.2](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.2.2.2)).
- **AS-path regular expressions:** Match patterns against the text representation of `AS_PATH`
  (for example, `65200 65999`). The core symbols behave like standard text regular expressions:

| Pattern | Meaning | Example matches | Example rejects |
|---|---|---|---|
| `^65200$` | Starts (`^`) and ends (`$`) with `65200` — only directly originated routes | only `65200` | `65200 65999`, `65200 65200` |
| `^65200(_65200)*$` | Direct from `65200`, allowing `65200` to prepend itself | `65200`, `65200 65200` | `65200 65999` |
| `_65999$` | Originated by AS `65999` regardless of transit path | `65200 65999` | `65999 65200` |
| `^$` | Empty `AS_PATH` — routes originated locally inside your own AS | *(empty)* | `65100` |

Policies evaluate statements in order from top to bottom and stop at the first match. A route that
matches no statement falls through to the policy's **default action**, which at an eBGP border
should always be **reject**.

BGP routers did not always reject by default. RFC 8212 changed the base BGP specification because one
misbehaving neighbor could do too much harm: on an eBGP session with no import policy, no received
route may be used, and with no export policy, none may be sent (RFC 8212 §3). The Introduction has
the history.

The RFC's stated aim is to reduce the consequences of leaks and misconfiguration. The lesson's own
reading is that a forgotten policy then costs you a missing route, which you notice, rather than a
leak, which others notice first. The RFC is frank about the limit: it gives no protection against
a malicious or incorrect explicit configuration
([RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212.html#section-4)).

Notice the limit of an AS-path filter on its own: `^65200$` stops a peer from leaking a third
party's route (`65200 65999`), but it cannot stop a misconfigured or malicious peer from
announcing someone else's IP prefix directly from AS `65200`. That is why RFC 7454 asks operators to
combine prefix filters (§6), AS-path filters (§9) and maximum-prefix limits (§8), and to add RPKI
Route Origin Validation (ROV) on top (§6.1.2.2.2).

```play
zoom: same
say: >-
  Notice the limit of an AS-path filter on its own. Caret 65200 dollar stops a peer from leaking a third
  party's route, but it can't stop a misconfigured or malicious peer from announcing someone else's prefix
  directly from AS 65200. That is why real borders combine prefix-sets, AS-path filters, maximum-prefix caps
  and route origin validation.
mark: [["^65200$", "Starts (^) and ends ($) with 65200 — only directly originated routes", "only 65200", "65200 65999, 65200 65200"], ~, (none)]
```

<details class="deeper"><summary>Going deeper: how AS-path regular expressions really match</summary>

FRR and Cisco Internetwork Operating System (IOS) turn `AS_PATH` into text: AS numbers separated by
spaces (`65200 65999`). Then they run a character-based regular expression over it. That has
consequences:

- **Unanchored numbers match inside other numbers.** `65200` alone also matches `165200` and
  `65200 652001`. Always anchor (`^`, `$`) or delimit. FRR and Cisco add `_` as a delimiter. In FRR
  it matches a space, a comma, a brace, a parenthesis, or the start or end of the string (FRR
  source, bgp_regex.c). So `_65200_` means "65200 as a whole AS number anywhere in the path".
- **SR Linux 25.10 works differently by default.** In its `asn` regex mode the expression is
  matched one complete AS number at a time, so `65200` can't match inside `165200`. A `character`
  mode that matches character by character is also available (`regex-mode` in its routing-policy
  data model).
- **Useful idioms**, in FRR/Cisco notation:

  | Pattern | Matches |
  |---|---|
  | `^$` | routes originated inside your own AS |
  | `^65200_` | routes whose neighbor (first) AS is 65200 |
  | `_65999$` | routes originated by AS 65999 |
  | `_23456_` | paths that crossed a router without 4-byte AS number support (`AS_TRANS`) |
  | `^([0-9]+_){50,}` | paths of 50 or more ASes, an example of a path-length sanity limit |

- **`AS_SET` segments** appear in braces (`{65300,65400}`), which a careless pattern can miss.

**Why prefix filters beat path filters for customers.** A path filter checks *who sent* a route,
not *what* it is. Providers therefore build per-customer prefix lists from the IRR. The customer
registers an `AS-SET`: its Autonomous System Number (ASN) plus its own customers'. A tool such as
`bgpq4` expands it into every prefix registered to those ASNs. Path filters remain useful as a
second, independent check, and for neighbors whose prefixes you do not list.

**What strict filtering costs.** RFC 7454 describes the price of registry-built filters. They can
add tens of thousands of configuration lines for some important peers, and they go stale, so it says
a daily refresh should be considered
([RFC 7454 §6.1.2.2.1](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.2.2.1)). Registries
also have missing and wrong entries. For peers the RFC therefore offers a loose option, which
refuses only prefixes that are clearly wrong, beside the strict one, and warns the reader to make
sure the solution is not worse than the problem. For customers it is stricter: accept their prefixes
and discard all others.

</details>

### What a prefix-set entry really matches

```play
zoom: next
say: >-
  Now the other check, the prefix-set. A prefix-set entry has two parts: a base prefix, which says which
  leading bits must match, and a mask-length range, which says how long the announced prefix may be. With no
  range, the length must be exactly the base length, so 192.168.1.0/24 exact matches only the /24. SR Linux
  writes that as mask-length-range exact, and the lab's cust-prefixes set uses it for each of cust's three
  /24s. Now take an entry with a range: 198.51.100.0/22, with lengths 22 to 24. In FRR, ge sets the shortest
  length accepted and le the longest, so this entry is written le 24.
mark: [(none), ["192.168.1.0/24 exact", "only the /24", "198.51.100.0/22, lengths 22 to 24", "/22, /23 or /24; in FRR 198.51.100.0/22 le 24"], ["192.168.1.0/24 exact", "only the /24"], ~, ["198.51.100.0/22, lengths 22 to 24", "/22, /23 or /24; in FRR 198.51.100.0/22 le 24"], ~]
```

A prefix-set entry has two parts: a base prefix, which says which leading bits must match, and a
**mask-length range**, which says how long the announced prefix may be. A route matches when its
first bits equal the base prefix's bits and its length falls inside the range. With no range, the
length must be exactly the base length: FRR's documentation says that for a prefix-list without
`le` or `ge`, "the prefix length must match exactly". SR Linux writes the same idea as
`mask-length-range exact`, which is what the lab's `cust-prefixes` set uses for each of `cust`'s
three /24s.

| Prefix-set entry | Lengths it accepts |
|---|---|
| `192.168.1.0/24 exact` | only the /24 |
| `198.51.100.0/22`, lengths 22 to 24 | /22, /23 or /24; in FRR `198.51.100.0/22 le 24` |

```play
zoom: next
say: >-
  That entry fixes the first 22 bits, so the third octet must be 100, 101, 102 or 103. So it matches
  198.51.100.0/22 itself, 198.51.102.0/23 and 198.51.101.0/24. It does not match 198.51.104.0/24, whose third
  octet is outside the /22. And it does not match 198.51.100.128/25: the bits are right, but 25 is longer
  than the range allows.
mark: [[198.51.100.0/22, "matches: third octet 100, length 22", 198.51.102.0/23, "matches: third octet 102, length 23", 198.51.101.0/24, "matches: third octet 101, length 24"], [198.51.100.0/22, "matches: third octet 100, length 22", 198.51.102.0/23, "matches: third octet 102, length 23", 198.51.101.0/24, "matches: third octet 101, length 24"], [198.51.104.0/24, "no match: third octet 104 is outside the /22"], [198.51.100.128/25, "no match: right bits, but 25 is longer than the range allows"]]
```

Work one range through. The entry `198.51.100.0/22`, lengths 22 to 24, fixes the first 22 bits, so
the third octet must be 100, 101, 102 or 103. It matches `198.51.100.0/22` itself,
`198.51.102.0/23` and `198.51.101.0/24`. It does not match `198.51.104.0/24` (the third octet is
outside the /22) or `198.51.100.128/25` (right bits, but 25 is longer than the range allows). In
FRR the same entry is `198.51.100.0/22 le 24`; `ge` sets the shortest length accepted and `le` the
longest.

| Announced prefix | Against `198.51.100.0/22`, lengths 22 to 24 |
|---|---|
| `198.51.100.0/22` | matches: third octet 100, length 22 |
| `198.51.102.0/23` | matches: third octet 102, length 23 |
| `198.51.101.0/24` | matches: third octet 101, length 24 |
| `198.51.104.0/24` | no match: third octet 104 is outside the /22 |
| `198.51.100.128/25` | no match: right bits, but 25 is longer than the range allows |

```play
zoom: same
say: >-
  Why allow a range at all? A customer that holds a /22 may announce more-specific /23s or /24s to steer its
  incoming traffic. The upper limit matters too: RFC 7454 cites the documented practice of the time, that
  IPv4 prefixes longer than /24, and IPv6 prefixes longer than /48, were generally neither announced nor
  accepted on the Internet. A range that ends at 24 follows that practice.
mark: [(none), [198.51.102.0/23, "matches: third octet 102, length 23", 198.51.101.0/24, "matches: third octet 101, length 24"], [198.51.100.128/25, "no match: right bits, but 25 is longer than the range allows"], ~]
```

Why allow a range at all? The lesson's reasoning: a customer that holds a /22 may announce
more-specific /23s or /24s to steer its incoming traffic. The upper limit matters too. RFC 7454 §6.1.3 cites the documented
practice of the Réseaux IP Européens (RIPE) community at the time: IPv4 prefixes longer than /24
and IPv6 prefixes longer than /48 were generally neither announced nor accepted on the Internet. A
range that ends at 24 follows that practice.

The length half of the entry matters just as much as the address half. In June 2019 a network in
Pennsylvania ran a product that split routes into more-specific pieces to steer its own traffic.
Cloudflare's 104.20.0.0/20 became two /21s. The pieces reached a customer, which passed them to
Verizon, which passed them to the Internet, and longest match did the rest.

A filter that checked
only the leading bits would have let both /21s through; one that also checked the length would have
refused them. Cloudflare's account says that, had registry-based filtering been used, none of the networks
involved would have accepted the faulty routes
([Cloudflare, 2019](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/)).
The Internet edge lesson on route leaks takes this incident further.

### The safety net: a maximum-prefix limit

```play
zoom: next
say: >-
  Filters check each route; a maximum-prefix limit checks the count. If a neighbor sends more routes than the
  configured number, the router closes the session, and RFC 4486 says it must send a Notification with error
  code Cease and subcode 1, Maximum Number of Prefixes Reached. RFC 7454 recommends a limit on every
  peering. For a peer, set it below the size of the full Internet table, so a peer that suddenly leaks the
  whole table is cut off. For an upstream that sends the full table, set it above, to protect the router's
  memory. It is a blunt tool: FRR's own documentation calls tearing the session down far more destructive
  than merely rejecting undesired prefixes. That is why the prefix filter comes first, and the limit sits
  behind it.
mark: [(none), ["A neighbor sends more routes than the limit", "the router closes the session: NOTIFICATION, error code Cease, subcode 1, \"Maximum Number of Prefixes Reached\""], (none), ["Limit for a peer", "below the size of the full Internet table, so a peer that suddenly leaks the whole table is cut off"], ["Limit for an upstream that sends the full table", "above it, to protect the router's memory"], ["A neighbor sends more routes than the limit", "the router closes the session: NOTIFICATION, error code Cease, subcode 1, \"Maximum Number of Prefixes Reached\""], ~]
```

Filters check each route. A **maximum-prefix limit** checks the count: if a neighbor sends more
routes than the configured number, the router closes the session. RFC 7454 §8 recommends a limit
on the number of routes accepted from a peer, and gives two rules of thumb:

- **For a peer:** below the size of the full Internet table, so a peer that suddenly leaks the
  whole table is cut off.
- **For an upstream that sends the full table:** above it, to protect the router's memory.

| Case | What happens |
|---|---|
| Limit for a peer | below the size of the full Internet table, so a peer that suddenly leaks the whole table is cut off |
| Limit for an upstream that sends the full table | above it, to protect the router's memory |
| A neighbor sends more routes than the limit | the router closes the session: NOTIFICATION, error code Cease, subcode 1, "Maximum Number of Prefixes Reached" |

When a router closes a session for this reason, RFC 4486 §4 says it MUST send a NOTIFICATION with
error code Cease and subcode 1, "Maximum Number of Prefixes Reached". The data field may carry the
limit.

The limit is a blunt tool, and FRR's own documentation says so: tearing the session down is "far
more destructive than merely rejecting undesired prefixes", which is why the prefix filter comes
first and the limit sits behind it. By default FRR counts only the routes that passed the import
policy; with `neighbor PEER maximum-prefix NUMBER force` it counts every route received, which
needs `soft-reconfiguration inbound` so that the rejected routes are kept to be counted.

The number itself needs care, because the Internet grows and yesterday's headroom shrinks. RFC 7454
says to review the limits regularly, and notes that some vendors offer two thresholds: the lower one
only writes a log message, and the higher one closes the session
([RFC 7454 §8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8)). The log is your chance to
tell normal growth from a leak before the session goes down.

### How a policy is evaluated, statement by statement

```play
zoom: next
say: >-
  So how does a router run a policy? A routing policy is an ordered list of statements, which FRR calls
  route-map entries, each with a sequence number. The router tries them in order: the first statement whose
  conditions all match decides, and later statements are never looked at. A permit entry that matches applies
  its set actions and permits the route. A deny entry that matches denies it at once. An exit policy can
  change that: on-match next carries on with the following entry after the set actions run. And on-match goto
  jumps forward to entry N, never backward, so a route-map can't loop. When no entry matches, the route is
  denied, as if the route-map ended with an empty deny entry. SR Linux makes the same choice explicit with
  each policy's default action, which at an external BGP border should always be reject.
mark: [(none), ["Statements are tried in order", "the first statement whose conditions all match decides; later ones are never looked at"], ~, ["A permit entry matches", "its set actions run and the route is permitted"], ["A deny entry matches", "the route is denied at once"], ["on-match next", "after the set actions run, carry on with the following entry"], ["on-match goto N", "jump forward to entry N, never backward, so a route-map can't loop"], ["No entry matches", "denied: a route-map ends with an implied empty deny entry; SR Linux sets default-action, at a border reject"], ~]
```

A routing policy is an ordered list of **statements** (FRR calls them route-map **entries**, each
with a sequence number). Each statement has match conditions and actions. The router tries the
statements in order; the first statement whose conditions all match decides, and later statements
are never looked at. A statement with no match conditions matches every route.

FRR's route-map documentation spells out what each outcome does. A `permit` entry that matches
applies its `set` actions and permits the route; a `deny` entry that matches denies it at once.
An entry can change that with an **exit policy**. `on-match next` carries on with the following
entry after the set actions run, and `on-match goto N` jumps forward to entry N. Jumping backward
is not allowed, so a route-map can't loop.

When no entry matches, the route is denied: a route-map "essentially has as its last entry an empty
deny entry". SR Linux makes the same choice explicit with each policy's `default-action`. The
`bgp-policy-communities-ingress-filters` solution sets it to `reject` on the imports from `cust`
and `peer`.

| Case | What happens |
|---|---|
| Statements are tried in order | the first statement whose conditions all match decides; later ones are never looked at |
| A `permit` entry matches | its `set` actions run and the route is permitted |
| A `deny` entry matches | the route is denied at once |
| `on-match next` | after the set actions run, carry on with the following entry |
| `on-match goto N` | jump forward to entry N, never backward, so a route-map can't loop |
| No entry matches | denied: a route-map ends with an implied empty deny entry; SR Linux sets `default-action`, at a border `reject` |

`on-match next` lets one FRR route-map both tag and filter. For example, entry 10 matches a
customer prefix-list, sets `LOCAL_PREF` 200 and a customer community, and says `on-match next`;
entry 20 then checks the AS path. Without `on-match next`, entry 10 would permit the route and stop,
and entry 20 would never see it.

```play
zoom: same
say: >-
  On-match next lets one FRR route-map both tag and filter. Entry 10 matches a customer prefix-list, sets
  local preference 200 and a customer community, and says on-match next, so entry 20 then checks the AS
  path. Without on-match next, entry 10 would permit the route and stop, and entry 20 would never see it.
mark: [["on-match next", "after the set actions run, carry on with the following entry"], ~, ["A permit entry matches", "its set actions run and the route is permitted"]]
```

Step through a peer's three announcements hitting both checks in turn:

```play
show: next
say: >-
  Now watch isp, AS 65001, run both checks on three announcements, taken from a run of the ingress-filters
  lab. First, the peer, AS 65200, announces its own 192.168.2.0/24. isp's filter for this peer allows only
  routes the peer originates, so the AS path must be exactly 65200, and it is: the route is accepted and
  used. Next, the peer passes on 198.51.201.0/24, a route it learned from AS 65999. Its path, 65200 65999,
  doesn't match, so the AS-path filter rejects it: a peer may send its own routes, not other networks'
  routes. Then the customer, AS 65100, announces 198.18.99.0/24, a prefix it doesn't hold. The AS path is
  just 65100, so a path check alone would pass it, but the prefix isn't on the customer's allowlist, and the
  prefix check rejects it. So if the peer announced someone else's prefix with the path 65200 alone, which
  check would catch it?
card: [0, 1, ~, 2, ~, 3, ~, ~]
mark: [["192.168.2.0/24 from peer", "198.51.201.0/24 from peer", "198.18.99.0/24 from cust"], ["192.168.2.0/24 from peer", "passes", "accepted, used"], ~, ["198.51.201.0/24 from peer", "65200 65999", "fails", "rejected"], ~, ["198.18.99.0/24 from cust", "65100", "not listed"], ~, (none)]
think: 4
wait: 1
```

```show
title: Two ingress checks, three announcements
text: Step through isp (AS 65001) filtering what its neighbors send, from a run of the ingress-filters lab after its task.
simplifies: Three of the six announcements isp checked. Real borders also cap the number of prefixes and run route origin validation.
scene:
  type: table
  from: "bgp-policy-communities-ingress-filters, VM run after Task 1, isp route detail per prefix"
tables:
  "isp: import checks":
    columns: [announcement, AS path, prefix allowlist, AS-path filter, result]
    rows:
      - ["192.168.2.0/24 from peer", "65200", "-", "?", "?"]
      - ["198.51.201.0/24 from peer", "65200 65999", "-", "?", "?"]
      - ["198.18.99.0/24 from cust", "65100", "?", "-", "?"]
simulate:
  - caption: "The peer, AS 65200, announces its own 192.168.2.0/24. isp's filter for this peer allows only routes the peer originates: the AS path must be exactly 65200 (^65200$). It is, so isp accepts it."
    tables: {"isp: import checks": {set: [["192.168.2.0/24 from peer", "65200", "-", "passes", "accepted, used"]]}}
    mark: {"isp: import checks": {"192.168.2.0/24 from peer": ok}}
  - caption: "The peer also passes on a route it learned from AS 65999. Its path, 65200 65999, doesn't match ^65200$, so the AS-path filter rejects it: a peer may send its own routes, not other networks' routes."
    tables: {"isp: import checks": {set: [["198.51.201.0/24 from peer", "65200 65999", "-", "fails", "rejected"]]}}
    mark: {"isp: import checks": {"198.51.201.0/24 from peer": {AS-path filter: bad, result: bad}}}
  - caption: "The customer, AS 65100, announces 198.18.99.0/24, a prefix it doesn't hold. The AS path is just 65100, so a path check alone would pass it, but the prefix isn't on the customer's allowlist, and the prefix check rejects it."
    tables: {"isp: import checks": {set: [["198.18.99.0/24 from cust", "65100", "not listed", "-", "rejected"]]}}
    mark: {"isp: import checks": {"198.18.99.0/24 from cust": {prefix allowlist: bad, result: bad}}}
```

```play
show: Two ingress checks, three announcements
say: >-
  Only a prefix check. The path, 65200, passes the AS-path filter, so only a prefix-set, or route origin
  validation, checks who may announce which addresses. That is why real borders use both.
card: [{still: 3}, ~, ~]
mark: ["not listed", ["65200", passes, "not listed"], (none)]
```

```quiz
question: "A peer's import policy uses only the AS-path filter `^65200$`. AS 65200 announces 203.0.113.0/24, which belongs to another network, with AS_PATH `65200`. What happens?"
choices:
  - text: "It's rejected: `^65200$` only allows AS 65200's own prefixes"
    why: "The filter checks only the AS_PATH text, which is exactly `65200`. It knows nothing about which prefixes AS 65200 owns."
  - text: "It's accepted, because the AS_PATH matches and nothing checks the prefix"
    correct: true
    why: "That's the limit of an AS-path filter alone. A prefix-set (or RPKI origin validation) is what checks who may announce which addresses."
  - text: "It's rejected by the default action"
    why: "The default action applies only to routes that match no statement, and this one matches `^65200$`."
```

```quiz
question: "Which AS_PATH does the pattern `_65999$` match?"
choices:
  - text: "`65999 65200`"
    why: "`$` anchors the match at the end of the path, and this path ends in 65200."
  - text: "`65200 65999`"
    correct: true
    why: "`_65999$` means 65999 is the last AS, the origin, whatever ASes come before it."
  - text: "An empty AS_PATH"
    why: "An empty path contains no 65999. `^$` is the pattern that matches an empty path."
```

## Gao–Rexford economics and valley-free routing

```play
zoom: next
say: >-
  Almost every BGP interconnection on the Internet falls into one of three commercial roles, formalized by
  Lixin Gao and Jennifer Rexford in 2001. A customer pays you, so you give its routes the highest local
  preference, for example 200, and you advertise everything to it: customer, peer and transit routes. A
  settlement-free peer is a mutual swap where neither side pays, and it gets a middle preference, for example
  150. A transit provider is one you pay, and it gets the lowest preference, for example 100. To peers and
  transit providers alike, you advertise only your customers' routes and your own.
mark: [[Customer, Settlement-free peer, Transit (provider)], [Customer, Customer pays you, "Highest (e.g. 200)", "Everything: customer, peer, and transit routes"], [Settlement-free peer, "Neither pays; mutual swap", "Middle (e.g. 150)"], [Transit (provider), You pay them, "Lowest (e.g. 100)"], "Customer (and your own) routes only"]
```

The Gao–Rexford model, from Lixin Gao and Jennifer Rexford's 2001 paper, sorts BGP interconnections
into three commercial roles. Real links are messier, as this section's fold notes. The third column is Local
Preference, a number that a router compares first when it picks a path; the higher value wins:

| Relationship | Who pays | Typical `LOCAL_PREF` | What you advertise to them |
|---|---|---|---|
| **Customer** | Customer pays you | Highest (e.g. `200`) | Everything: customer, peer, and transit routes |
| **Settlement-free peer** | Neither pays; mutual swap | Middle (e.g. `150`) | Customer (and your own) routes only |
| **Transit (provider)** | You pay them | Lowest (e.g. `100`) | Customer (and your own) routes only |

Two rules follow directly from the money:

1. **Preference rule:** Prefer customer routes over peer routes, and peer routes over transit
   routes (`200 > 150 > 100`). Setting Local Preference (`LOCAL_PREF`) at ingress guarantees your
   entire AS prefers revenue-generating or free exits over paid transit, even when transit has a
   shorter `AS_PATH`.
2. **Valley-free export rule:** Only propagate a route when **at least one end is a paying
   customer**. A route may climb "up" from a customer to a peer or provider. It may descend "down"
   from a provider or peer to a customer. It must never dip down into your AS from one peer or
   provider and climb back up to another peer or provider: that dip is the "valley".

```play
zoom: same
say: >-
  Two rules follow directly from the money. First, the preference rule: prefer customer routes over peer
  routes, and peer routes over transit routes, 200 over 150 over 100. Setting local preference at ingress
  makes your entire AS prefer revenue-generating or free exits over paid transit, even when transit has a
  shorter AS path. Second, the valley-free export rule: only propagate a route when at least one end is a
  paying customer.
mark: [(none), ["Highest (e.g. 200)", "Middle (e.g. 150)", "Lowest (e.g. 100)"], ~, ["Everything: customer, peer, and transit routes", "Customer (and your own) routes only"]]
```

```play
zoom: next
say: >-
  A route may climb up from a customer to a peer or a provider, and it may come down from a provider or a
  peer to a customer. It must never dip down into your AS from one peer or provider and climb back up to
  another peer or provider: that dip is the valley. Breaking the valley-free rule is a route leak, defined in
  RFC 7908. Because the leaked path often looks attractive, global traffic pours into your AS from one
  upstream and exits through another, saturating your links and running up your transit bill.
mark: [["Customer (pays you)", "all routes", "Transit Provider (you pay)", "Settlement-Free Peer (free swap)"], ["Your ISP", "customer routes only"], ~, ~]
```

```mermaid
flowchart LR
  C["Customer (pays you)"] <-->|"all routes"| I["Your ISP"]
  I <-->|"customer routes only"| T["Transit Provider (you pay)"]
  I <-->|"customer routes only"| P["Settlement-Free Peer (free swap)"]
```

Breaking the valley-free rule is a **route leak** (RFC 7908). Advertising a route learned from one
transit provider to a second one is a Type 1 leak ("hairpin turn"); a transit route sent to a peer
is Type 3, and a peer's route sent to a transit provider is Type 4.

Because a leaked path can look attractive, traffic can be drawn into your AS from one upstream and
out through another. RFC 7908 notes that the data may reach its destination unless it is dropped for
lack of capacity to handle the volume (§3.1). The lesson's own reading is that this can saturate your
links and raise your transit bill.

Why does a leak win? Often because the network that receives it follows the preference rule
faithfully. Suppose you leak one provider's route to your second provider. That provider may already
hear the prefix from a peer, but now a customer, you, is offering it too, and customer routes come
first. RFC 7908 gives this as the reason a Type 1 leak often succeeds
([RFC 7908 §3.1](https://www.rfc-editor.org/rfc/rfc7908.html#section-3.1)).

One of its examples is a
Telekom Malaysia leak of about 179,000 prefixes, which Level3 accepted and passed on. So the
preference rule is only safe next to a filter on what each customer may announce.

The RFC defines a leak by intent: an announcement that travels beyond its intended scope. The lesson's own
reading is that nothing in the UPDATE is malformed, so a router cannot see the mistake from the
message alone. RFC 7908 adds that leaks can be accidental or malicious but most often arise from
accidental misconfiguration
([RFC 7908 §2](https://www.rfc-editor.org/rfc/rfc7908.html#section-2)).

The two rules also buy something beyond money. BGP lets every AS choose routes by its own private
policy, and policies that are each reasonable can still clash and leave routers changing their minds
without end. Gao and Rexford showed that networks which all follow the money in this way settle on
stable routes, under a few assumptions, although nobody shares a policy with anybody
([Gao and Rexford, 2001](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf)). The next fold
explains what they proved and assumed.

<details class="deeper"><summary>Going deeper: why Gao–Rexford matters beyond money, and where it bends</summary>

**Stability.** BGP has no guarantee of converging at all: with arbitrary policies, routers can
change their minds about each other's routes forever. Gao and Rexford (2001) proved that if every AS
(1) prefers customer routes over peer and provider routes, (2) exports only along valley-free
paths, and (3) no AS is, through a chain of relationships, its own provider, then BGP always
settles on a stable answer, even after link failures or policy changes (their Theorem 5.1, for a
system of customer-provider and peer-to-peer relationships). The conditions follow the economics, which is why their paper's title
speaks of stable routing "without global coordination".

**A clash, in three networks.** The paper's Figure 2 has three ASs connected pairwise, and AS 0
originates a prefix. AS 1 and AS 2 each prefer the path through the other over the direct route to
AS 0.

If both start on the direct route and switch at the same moment, each loses the path it
switched to, so both switch back, and the cycle can repeat. Whether it ever stops depends on the
exact timing of the updates. The lesson's reading: if AS 0 is a customer of both, the first
condition removes the cycle, because each of the two must prefer its own customer's direct route.

**Why not just check everyone's policies?** The obvious alternative was a public registry of routing
policies that could be searched for conflicts. The authors gave three reasons against relying on it:
many providers may not want to reveal their policies or keep them current, checking a full set for
conflicts belongs to a class of problems with no known efficient solution, and a safe set could
still fail after a link failure or a policy change
([Gao and Rexford, 2001, section I](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf)).
Their rules need only local knowledge: each AS has to know who its own customers, peers and
providers are.

**What the proof doesn't ask for.** It requires customer routes to beat peer and provider routes. It
doesn't require peers to beat providers: the 150 over 100 in the table is about cost, not stability.
The guarantee also has assumptions. Every AS must follow the rules, and no chain of providers may
loop back on itself. The authors thought their guidelines matched what providers already did, and
that this might well explain why the Internet had not yet fallen into such a cycle.

**Where the word comes from.** The relationships are business contracts, so researchers have to
infer them from the paths they see. Dimitropoulos et al. credit Lixin Gao as the first to formulate
that inference problem; Gao assumed every path climbs through customer links, crosses at most one
peer link, then descends, and called paths of that shape valley-free or valid
([Dimitropoulos et al., 2006, section 2.1](https://arxiv.org/abs/cs/0604017)). Guessing has limits.
When that 2006 study asked operators about their real links, the BGP data it used showed only 38.7%
of the 865 peer-to-peer links
([section 4.2](https://arxiv.org/abs/cs/0604017)).

**The leak types of RFC 7908**, by which relationships the route crossed:

| Type | What happened | Example |
|---|---|---|
| 1 | provider's route sent to another provider (hairpin) | a multihomed customer re-announcing one ISP's table to the other |
| 2 | peer's route sent to another peer | a lateral leak between two peers |
| 3 | provider's route sent to a peer | your transit routes offered to an Internet exchange peer |
| 4 | peer's route sent to a provider | an AS re-announcing a peer's routes to its transit provider |
| 5 | a learned route re-originated as your own | the leaker strips the AS path and re-originates the prefix; a path to the real origin may still exist |
| 6 | internal or more-specific routes leaked | traffic-engineering more-specifics escaping |

**Where reality bends the model.** These are the lesson's own examples of relationships a
three-role model does not capture: *partial transit* (a provider that sells only its customers'
routes, or only one region) and *paid peering*. Dimitropoulos et al. also count *siblings* (two ASes
of one organization that exchange everything) as a third category beside customer-provider and
peer-to-peer. A simple three-role policy can't express these, so operators tag routes with richer
communities. RFC 9234 adds BGP **roles** negotiated in the `OPEN`
and an Only-to-Customer attribute so routers can detect leaks themselves; the BGP security and
Internet edge module builds it in `inet-route-leaks`.

</details>

```play
show: next
say: >-
  Now watch isp, AS 65001, apply both rules. Routes arrive on all three sessions: from the customer, the peer
  and the transit provider. isp stamps local preference by relationship: 200 for the customer, 150 for the
  peer, and 100 for transit. So its whole AS prefers customer exits over peers, and peers over paid transit.
  The customer's route goes everywhere, to transit and to the peer, because carrying traffic to a paying
  customer earns money. Peer and transit routes go down to the customer, who pays for a full view. But a
  transit route announced to the peer would be a valley, an RFC 7908 Type 3 leak: the peer's traffic would
  cross isp to reach the transit provider, and isp would pay for it. So isp's export policy stops it. Now
  suppose isp learns 192.0.2.0/24 from transit with an AS path two long, and from the peer with a path four
  long. Which route does isp use?
card: [0, 1, ~, ~, 2, 3, 4, ~, ~, ~]
mark: ["isp AS 65001", ["customer (pays)", "peer (free)", "transit (you pay)"], ["200", "150", "100"], ~, ["transit (you pay)", "peer (free)"], "customer (pays)", ["peer (free)", "transit (you pay)"], ~, (none), ~]
think: 4
wait: 1
```

```show
title: The money decides where routes go
text: Step through isp (AS 65001) setting preference on routes it learns and choosing where to announce them.
simplifies: One router per AS; LOCAL_PREF values 200, 150 and 100 as in the table above.
stage:
  nodes:
    transit: {at: [250, 30], label: "transit (you pay)"}
    isp: {at: [250, 150], label: "isp AS 65001"}
    peer: {at: [470, 150], label: "peer (free)"}
    cust: {at: [250, 270], label: "customer (pays)"}
  links: [transit-isp, isp-peer, isp-cust]
tables:
  "isp: LOCAL_PREF at ingress":
    columns: [learned via, LOCAL_PREF]
    rows: []
simulate:
  - caption: Routes arrive on all three sessions. isp stamps LOCAL_PREF by relationship, so its whole AS prefers customer exits over peers, and peers over paid transit.
    send:
      - {from: cust, to: isp, label: customer route, color: "#2b8a3e"}
      - {from: peer, to: isp, label: peer route, color: "#1c7ed6", at: 1}
      - {from: transit, to: isp, label: transit route, color: "#1c7ed6", at: 2}
    tables: {"isp: LOCAL_PREF at ingress": {set: [[customer, "200"], [peer, "150"], [transit, "100"]]}}
  - caption: The customer's route goes everywhere. Carrying traffic to a paying customer earns money.
    send:
      - {from: isp, to: transit, label: customer route, color: "#2b8a3e"}
      - {from: isp, to: peer, label: customer route, color: "#2b8a3e", at: 1}
  - caption: Peer and transit routes go down to the customer, who pays for a full view.
    send:
      - {from: isp, to: cust, label: "peer + transit routes", color: "#1c7ed6"}
  - caption: A transit route announced to the peer would be a valley, an RFC 7908 Type 3 leak. The peer's traffic would cross isp to reach the transit provider, and isp would pay for it. The export policy stops it.
    send: [{from: isp, to: peer, label: transit route, color: "#c92a2a", drop: "leak: not valley-free"}]
```

```play
show: The money decides where routes go
say: >-
  The peer route. Local preference 150 beats 100 at the very first step of best-path selection, so path
  length is never compared: the policy deliberately prefers the free peer over the paid provider, even on a
  longer path.
card: [{still: 1}, ~]
mark: [["150", "100"], ~]
```

```quiz
question: "isp learns 192.0.2.0/24 from its transit provider with AS_PATH length 2, and from a peer with length 4. With LOCAL_PREF 100 for transit and 150 for peers, which does isp use?"
choices:
  - text: "The transit route, because its path is shorter"
    why: "Path length is only compared when LOCAL_PREF ties. Here the peer route's 150 wins first."
  - text: "The peer route"
    correct: true
    why: "LOCAL_PREF 150 beats 100 at step 1. The policy deliberately prefers the free peer over the paid provider, even on a longer path."
  - text: "Both, sharing the traffic"
    why: "Multipath needs a tie through step 7; these routes differ at step 1."
```

```quiz
question: "isp announces a route learned from its transit provider to its settlement-free peer. What kind of mistake is that?"
choices:
  - text: "None: peers are allowed to see everything"
    why: "Peers only get your own and your customers' routes. Anything else means you carry traffic between two networks for free."
  - text: "A route leak (RFC 7908 Type 3): the peer's traffic crosses isp toward the transit provider, which isp pays for"
    correct: true
    why: "Neither end of that path is a paying customer, so it breaks the valley-free rule."
  - text: "A hijack, because isp doesn't own the prefix"
    why: "A hijack falsely claims origin. Here the AS_PATH is honest; the route is just sent somewhere it shouldn't go."
```

### Routers that know the relationship: BGP roles

```play
zoom: next
say: >-
  Everything so far is configuration the operator writes by hand, and one forgotten export statement is
  enough to leak. RFC 9234 moves the relationship into the protocol: each side of an external BGP session
  configures its role, Provider, Customer, Peer, or the route-server and route-server-client pair used at
  Internet exchanges. The role travels in the Open message as the BGP Role capability, code 9, one byte
  long. The two roles must be a valid pair: Provider with Customer, Peer with Peer, or a route server with
  its client. If they aren't, the router rejects the session with an Open error, subcode 11, Role Mismatch.
  With the roles known, RFC 9234 adds an optional transitive attribute, Only to Customer, or OTC, type code
  35, holding an AS number. A route that crosses a session going down or sideways gets an OTC naming the AS
  where that happened. After that, it may be sent only to customers.
mark: [(none), [Roles, "Provider, Customer, Peer, route server, route-server client"], [How it travels, "BGP Role capability in the OPEN message: code 9, one byte"], [Valid pairs, "Provider with Customer, Peer with Peer, route server with its client"], [Any other pair, "session rejected: OPEN error, subcode 11, Role Mismatch"], [Only to Customer (OTC), "optional transitive attribute, type code 35, holding an AS number"], [Set on a route, "when it crosses a session going down or sideways: the AS where that happened"], [A route that carries an OTC, may be sent only to customers]]
```

Everything above is configuration the operator writes by hand, and a forgotten export statement is
enough to leak. RFC 9234 moves the relationship into the protocol. Each side of an eBGP session
configures its **role**: Provider, Customer, Peer, or the route-server and route-server-client pair
used at Internet exchanges, where a route server passes routes between the members.

The role travels in the BGP OPEN message as the BGP Role capability
(capability code 9, one byte). The two roles must be a valid pair: Provider with Customer, Peer
with Peer, or route server with its client. If they aren't, the router rejects the session with an
OPEN error, subcode 11, Role Mismatch (RFC 9234 §4.2).

Why put this in the OPEN message, when communities already mark routes? Because a community scheme
is private to one operator. RFC 9234 points out that marking routes by configuration includes no
check that your configuration matches the neighbor's, and nothing makes the two sides agree on the
relationship ([RFC 9234 §1](https://www.rfc-editor.org/rfc/rfc9234.html#section-1)).

A role is
stated by both sides before any route is exchanged, so a disagreement stops the session instead of
causing a leak later. The names describe which routes may pass, not necessarily who pays: the RFC
says its terms need not represent payment agreements
([RFC 9234 §3.1](https://www.rfc-editor.org/rfc/rfc9234.html#section-3.1)).

With the roles known, RFC 9234 §5 adds an optional transitive attribute, **Only to Customer (OTC)**,
type code 35, holding an AS number. A route that crosses a session going "down" or sideways gets an
OTC naming the AS where that happened. A route that carries an OTC may afterwards be sent only to
customers. In FRR the role is
`neighbor PEER local-role <provider|customer|peer|rs-server|rs-client>`, and FRR applies the OTC
rules by itself once it is set.

| BGP roles | RFC 9234 |
|---|---|
| Roles | Provider, Customer, Peer, route server, route-server client |
| How it travels | BGP Role capability in the OPEN message: code 9, one byte |
| Valid pairs | Provider with Customer, Peer with Peer, route server with its client |
| Any other pair | session rejected: OPEN error, subcode 11, Role Mismatch |
| Only to Customer (OTC) | optional transitive attribute, type code 35, holding an AS number |
| Set on a route | when it crosses a session going down or sideways: the AS where that happened |
| A route that carries an OTC | may be sent only to customers |

```play
show: next
say: >-
  Here every session on isp has a role, and isp's export policy has been forgotten on purpose. transit sends
  192.0.2.0/24 with no OTC. It arrived from isp's provider, so the ingress rule adds OTC 65300, the
  provider's AS number. Sending it down to cust is allowed, because a route with an OTC may always go to a
  customer. But the egress rule forbids sending a route that carries an OTC to a provider, a peer or a route
  server. So the Type 3 leak to peer is stopped, even though no export policy says so.
card: [0, 1, ~, 2, 3, ~]
mark: [["role customer", "role peer", "role provider"], "transit AS 65300", [received from transit, "65300 (added)"], ["cust AS 65100", "role provider"], ["peer AS 65200", "role peer"], ~]
```

```show
title: The Only-to-Customer attribute stops a Type 3 leak
text: Step through RFC 9234's ingress and egress rules on isp, with a role configured on every session.
simplifies: One router per AS. isp's export policy has been forgotten on purpose, to show that the role rules alone stop the leak.
stage:
  nodes:
    transit: {at: [250, 30], label: "transit AS 65300"}
    isp: {at: [250, 150], label: "isp AS 65001"}
    peer: {at: [470, 150], label: "peer AS 65200"}
    cust: {at: [250, 270], label: "cust AS 65100"}
  links: [transit-isp, isp-peer, isp-cust]
start:
  ports:
    isp:transit: {text: "role customer", tone: info}
    isp:peer: {text: "role peer", tone: info}
    isp:cust: {text: "role provider", tone: info}
tables:
  "isp: OTC on 192.0.2.0/24":
    columns: [where, OTC]
    rows: []
simulate:
  - caption: transit sends 192.0.2.0/24 with no OTC. The route arrived from isp's provider, so the ingress rule adds OTC 65300, the provider's AS number.
    send: [{from: transit, to: isp, label: "192.0.2.0/24", color: "#1c7ed6"}]
    tables: {"isp: OTC on 192.0.2.0/24": {set: [[received from transit, "65300 (added)"]]}}
  - caption: Sending it down to cust is allowed. A route with an OTC may always go to a customer.
    send: [{from: isp, to: cust, label: "192.0.2.0/24 OTC 65300", color: "#2b8a3e"}]
  - caption: The egress rule forbids sending a route that carries an OTC to a provider, a peer or a route server. The Type 3 leak to peer is stopped even though no export policy says so.
    send: [{from: isp, to: peer, label: "192.0.2.0/24 OTC 65300", color: "#c92a2a", drop: "has OTC: customers only"}]
```

<details class="deeper"><summary>Going deeper: the OTC rules exactly as RFC 9234 §5 gives them</summary>

The rules are short enough to read in full. They apply to IPv4 and IPv6 unicast routes only, and an
operator may not change them. In numbers, that is Address Family Identifier (AFI) 1 or 2 with
Subsequent Address Family Identifier (SAFI) 1.

**On receipt (ingress):**

1. A route with an OTC that arrives from a Customer or a route-server client is a leak and is ineligible
   (the customer is sending back up something that was only meant to go down).
2. A route with an OTC that arrives from a Peer is a leak if the OTC value is not that peer's own
   AS number.
3. A route without an OTC that arrives from a Provider, a Peer or a route server gets one, set to the
   neighbor's AS number.

**On sending (egress):**

1. A route sent to a Customer, a Peer or (from a route server) a route-server client gets an OTC equal to
   the local AS number if it has none yet.
2. A route that already carries an OTC is never sent to a Provider, a Peer or a route server.

The lesson's reading of receipt rule 2, which the RFC doesn't spell out, is that this is why the
value is an AS number and not just a flag: a peer may legitimately send its own customers' routes,
which it has just marked with its own AS on egress, but a route marked by some other AS has been
down or sideways once already.

Because the attribute is
transitive, the RFC says an AS several hops away can detect a leak (§5). The lesson's reading is
that this works even when the leaking network doesn't run RFC 9234 itself, provided some AS before
the leak set the OTC.

**Strict mode.** For backward compatibility, a router that sends the Role capability and gets none
back SHOULD carry on and use its own configured role (RFC 9234 §4.2). In "strict mode" it
rejects the session instead with the same Role Mismatch error; FRR's form is
`neighbor PEER local-role ROLE strict-mode`.

</details>

## BGP Communities: tagging routes once at ingress

Writing prefix lists into every export policy on every border router does not scale: adding a
single customer would require touching dozens of export filters across the backbone. **BGP
communities** decouple classification from action.

This is the problem communities were invented for. When RFC 1997 was written, routing policy could match
only on address prefixes or on the AS_PATH. Its example was the US research backbone, the NSFNET,
whose AUP limited who could use it. Enforcing
that policy took huge prefix and AS-path filter rules, built from a central database in weekly runs.
The Introduction tells the story.

RFC 1997 proposed a tag instead. Mark every AUP-compliant destination "NSFNET sponsored/AUP" where
it enters the backbone. Send all routes to AUP-compliant customers, and only the tagged ones to
commercial or outside networks. Then at least one end of every connection across the backbone is
AUP-compliant, with no prefix database at all. **Tag a group of routes with a property once, where
they enter, and write every policy against the tag.** The tags in the rest of this section,
`65001:100` for a customer and so on, are the same attribute.

```show
title: From a weekly filter list to one tag
text: Step through the NSFNET example in RFC 1997, first with a prefix database and then with a community.
simplifies: One router stands for the backbone and one route for each kind of network; RFC 1997 gives this as an example of what the tag allows, not as a record of how NSFNET was run.
stage:
  nodes:
    uni: {at: [40, 50], label: AUP university}
    biz: {at: [40, 250], label: commercial network}
    bb: {at: [290, 150], label: NSFNET backbone}
    uni2: {at: [540, 50], label: AUP customer}
    corp: {at: [540, 250], label: commercial site}
  links: [uni-bb, biz-bb, bb-uni2, bb-corp]
tables:
  "bb: export to the commercial site":
    columns: [route, rule, result]
    rows: []
simulate:
  - caption: Without communities, the backbone's export filter is a list of allowed prefixes, built from a central database. A new university network isn't on this week's list yet.
    send:
      - {from: uni, to: bb, label: "new university prefix", color: "#1c7ed6"}
      - {from: bb, to: corp, label: "new university prefix", color: "#c92a2a", at: 0.6, drop: "not on the list"}
    tables: {"bb: export to the commercial site": {set: [[university prefix, "prefix list, rebuilt weekly", "waits for the next run"]]}}
  - caption: With communities, the backbone tags the university's route "NSFNET sponsored/AUP" as it enters. The commercial network's route enters with no tag.
    send:
      - {from: uni, to: bb, label: "route + tag AUP", color: "#2b8a3e"}
      - {from: biz, to: bb, label: "route, no tag", color: "#868e96", at: 0.3}
    ports: {bb:uni: {text: tag AUP, tone: ok}}
  - caption: The AUP customer gets every route, tagged or not. The commercial site gets only the tagged one, so every connection across the backbone has an AUP end.
    send:
      - {from: bb, to: uni2, label: "both routes", color: "#2b8a3e"}
      - {from: bb, to: corp, label: "tagged route", color: "#2b8a3e", at: 0.3}
      - {from: bb, to: corp, label: "untagged route", color: "#c92a2a", at: 0.6, drop: "no AUP tag"}
    tables: {"bb: export to the commercial site": {set: [[university prefix, "tag AUP", sent], [commercial prefix, no tag, held back]]}}
  - caption: No prefix list and no weekly run; a new network is covered the moment it is tagged. RFC 1997 became the standard COMMUNITIES attribute that every BGP router carries today.
    ports: {bb:corp: {text: "export: tag AUP", tone: info}}
```

Think of airport baggage tags: check-in prints one sticker noting where the bag came from, and
every sorting belt downstream reads only the sticker. In BGP, your border router stamps each
incoming route once with a community identifying its relationship (for example, `65001:100` for
customer, `65001:200` for peer, `65001:300` for transit). Every export policy then becomes two
lines: match `65001:100` and accept; reject everything else. Adding a hundred new customers
requires **zero** changes to your peer or transit export policies.

```play
show: next
say: >-
  Writing prefix lists into every export policy on every border router doesn't scale: adding a single
  customer would mean touching dozens of export filters across the backbone. BGP communities separate
  classifying a route from acting on it. Think of airport baggage tags: check-in prints one sticker saying
  where the bag came from, and every sorting belt downstream reads only the sticker. In the same way, isp1, a
  border router of AS 65001, stamps each incoming route once with a community for its relationship: the
  customer's route gets 65001:100, and the peer's route gets 65001:200. Both routes cross the AS over
  internal BGP with their tags, and because communities are transitive, nothing strips them on the way. At
  the other edge, isp2's export to transit has a single rule: accept 65001:100. So the customer route goes
  out to transit, and the peer route, with no 65001:100, is rejected. isp2 never needed a list of customer
  prefixes, and adding a hundred new customers needs zero changes to the peer or transit export policies.
card: [0, ~, ~, 1, 2, ~, 3, ~]
mark: [(none), ~, ~, ["tag 65001:100", "tag 65001:200", "customer AS 65100", "peer AS 65200"], ["tag 65001:100", "tag 65001:200"], "export: 65001:100", ["export: 65001:100", "transit AS 65300"], "export: 65001:100"]
```

```show
title: Tag once at ingress, match everywhere else
text: Step through communities set at isp1 and acted on at isp2, both in AS 65001.
simplifies: Two border routers of one AS; 65001:100 means customer and 65001:200 means peer, by isp's own convention.
stage:
  nodes:
    cust: {at: [40, 60], label: "customer AS 65100"}
    peer: {at: [40, 240], label: "peer AS 65200"}
    isp1: {at: [250, 150], label: "AS 65001 edge"}
    isp2: {at: [460, 150], label: "AS 65001 edge"}
    transit: {at: [460, 20], label: "transit AS 65300"}
  links: [cust-isp1, peer-isp1, {isp1-isp2: iBGP}, isp2-transit]
start:
  ports: {isp2:transit: {text: "export: 65001:100", tone: info}}
simulate:
  - caption: isp1 tags each route with its relationship as it arrives. The customer's route gets 65001:100, the peer's route gets 65001:200.
    send:
      - {from: cust, to: isp1, label: "cust route", color: "#2b8a3e"}
      - {from: peer, to: isp1, label: "peer route", color: "#1c7ed6", at: 1}
    ports: {isp1:cust: {text: "tag 65001:100", tone: ok}, isp1:peer: {text: "tag 65001:200", tone: info}}
  - caption: Both routes cross the AS over internal BGP (iBGP) with their tags. Communities are transitive, so nothing strips them on the way.
    send:
      - {from: isp1, to: isp2, label: "65001:100", color: "#2b8a3e"}
      - {from: isp1, to: isp2, label: "65001:200", color: "#1c7ed6", at: 1}
  - caption: isp2's export to transit has one rule, accept 65001:100. The customer route goes out; the peer route is rejected. isp2 never needed a list of customer prefixes.
    send:
      - {from: isp2, to: transit, label: "cust route", color: "#2b8a3e"}
      - {from: isp2, to: transit, label: "peer route", color: "#c92a2a", at: 1, drop: "no 65001:100"}
```

```quiz
question: "isp tags customer routes with 65001:100 at ingress and its transit export accepts only that tag. A new customer is connected. What must change in the transit export policy?"
choices:
  - text: "Add the new customer's prefixes to it"
    why: "That's the per-prefix approach communities replace. The export policy only looks at the tag."
  - text: "Nothing: the customer's routes are tagged 65001:100 at ingress, and the export policy already matches the tag"
    correct: true
    why: "Classification happens once, where the route enters. Every export policy downstream just reads the tag."
  - text: "Add the new customer's ASN to an AS-path filter"
    why: "The export decision is made on the tag, not on the AS_PATH."
```

### Three generations of communities

```play
zoom: next
say: >-
  BGP has three community attributes on the wire, all optional transitive, so routers in between forward
  them untouched. The standard community, from RFC 1997, attribute type 8, is 32 bits: a 16-bit AS number
  and a 16-bit value, written like 65001:100. It's the original relationship tag, and it also carries the
  well-known actions. The extended community, RFC 4360, type 16, is 64 bits, a type and a value, for
  structured metadata such as VPN route targets and route origin. And the large community, RFC 8092, type
  32, is 96 bits: a 32-bit global administrator, a 32-bit action and a 32-bit target, written like
  65001:1:65300.
mark: [[Standard, Extended, Large], [Standard, "RFC 1997, Type 8", "32 bits (4 bytes)", "16-bit Autonomous System Number (ASN) : 16-bit value (e.g. 65001:100)"], [Standard, Original relationship tagging and well-known actions], [Extended, "RFC 4360, Type 16", "64 bits (8 bytes)", "Type : Value (e.g. target:65001:10)", "Structured metadata such as Virtual Private Network (VPN) Route Targets and Route Origin"], [Large, "RFC 8092, Type 32", "96 bits (12 bytes)", "32-bit Global Admin : 32-bit Action : 32-bit Target (e.g. 65001:1:65300)"]]
```

BGP has three community attributes on the wire, all **optional transitive** (so intermediate
routers forward them untouched):

| Kind | RFC & Attribute Type | Size | Format | Why it exists |
|---|---|---|---|---|
| **Standard** | RFC 1997, Type `8` | 32 bits (4 bytes) | `16-bit Autonomous System Number (ASN) : 16-bit value` (e.g. `65001:100`) | Original relationship tagging and well-known actions |
| **Extended** | RFC 4360, Type `16` | 64 bits (8 bytes) | `Type : Value` (e.g. `target:65001:10`) | Structured metadata such as Virtual Private Network (VPN) Route Targets and Route Origin |
| **Large** | RFC 8092, Type `32` | 96 bits (12 bytes) | `32-bit Global Admin : 32-bit Action : 32-bit Target` (e.g. `65001:1:65300`) | Cleanly fits 4-byte ASNs alongside an action and a 4-byte target ASN |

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

```play
zoom: next
say: >-
  Standard communities ran out of room once 4-byte AS numbers arrived: a 32-bit AS number alone fills the
  entire community, leaving no space for a value or a target AS. Large communities solved that cleanly with
  three 32-bit numbers. The global administrator is the AS number that defines the tag, up to 4 bytes. The
  two local data parts are numbers that administrator defines, and RFC 8195 documents the common convention:
  an action, then a target AS.
mark: [(none), [Global Administrator, Local Data Part 1, Local Data Part 2], Global Administrator, [Local Data Part 1, Local Data Part 2]]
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

Standard 32-bit communities ran out of room once 4-byte ASNs (RFC 6793) arrived: a 32-bit ASN
alone fills the entire community, leaving no space for a value or target ASN. **Large Communities**
(RFC 8092, Attribute Type `32`) solved that cleanly with three 32-bit numbers, and **RFC 8195**
documents the common `Global-Administrator : Function : Parameter` convention (here, action and
target).

Extended communities were already there and twice as big, so why not use those? Their value field is
six bytes. One 4-byte ASN leaves two bytes over, so a tag can't name both the network that defines
it and a 4-byte target network, which is how operators commonly used communities. RFC 8092
gives exactly that as the reason extended communities were unsuitable
([RFC 8092 §1](https://www.rfc-editor.org/rfc/rfc8092.html#section-1)).

Its answer is plain: three
equal numbers and no type field, with the meaning of the last two left to the network named in the
first. What the new format doesn't change is trust. Any AS along the path may have added, changed or
removed a community ([RFC 8092 §7](https://www.rfc-editor.org/rfc/rfc8092.html#section-7)).

Letting a customer set the tag is nearly as old as the attribute itself. RFC 1998
described how the provider MCI Communications Corporation (MCI) mapped a few community values to
local preference, so that a customer could mark its own backup routes instead of asking MCI to change its
routers. Its authors argued that the customer understands its own topology and needs best, and that
the work moves to the network that wants the exception
([RFC 1998 §3.2](https://www.rfc-editor.org/rfc/rfc1998.html#section-3.2)). The Internet edge lesson
on multihoming follows that story. The example below does the same with a large community.

**Worked example:** Customer AS `65100` wants its ISP (AS `65001`) to advertise `198.51.100.0/24`
to peers, but **not** to transit provider AS `65300`. The customer attaches Large Community
`65001:1:65300` ("AS `65001`, action `1` = do not advertise, target AS `65300`"). On `isp`, an
export policy toward AS `65300` checks `65001:1:65300` **before** the general customer-accept rule
and rejects the prefix.

```play
show: next
say: >-
  Here is how a customer uses one. Customer AS 65100 wants its ISP, AS 65001, to advertise 198.51.100.0/24 to
  peers, but not to transit provider AS 65300. So it announces the prefix with large community 65001:1:65300
  attached: AS 65001, action 1, do not advertise, target AS 65300. The export to the peer has no matching
  action rule, so the general customer-accept rule sends it. But the export toward AS 65300 checks
  65001:1:65300 first, before the customer-accept rule, and rejects the prefix. The action number 1 is isp's
  published convention, not a standard.
card: [0, 0, 1, 2, 3, ~]
mark: [(none), ["customer AS 65100", "isp AS 65001", "transit AS 65300"], "customer AS 65100", "peer AS 65200", "transit AS 65300", "isp AS 65001"]
```

```show
title: A customer steers its own route with a large community
text: Step through the worked example, 65001:1:65300 meaning "AS 65001, do not advertise to AS 65300".
simplifies: One router stands for isp's whole AS; the action number 1 is isp's published convention, not a standard.
stage:
  nodes:
    cust: {at: [40, 150], label: "customer AS 65100"}
    isp: {at: [250, 150], label: "isp AS 65001"}
    peer: {at: [460, 50], label: "peer AS 65200"}
    transit: {at: [460, 250], label: "transit AS 65300"}
  links: [cust-isp, isp-peer, isp-transit]
simulate:
  - caption: The customer announces 198.51.100.0/24 with large community 65001:1:65300 attached.
    send: [{from: cust, to: isp, label: "100/24 + 65001:1:65300", color: "#2b8a3e"}]
  - caption: The export to the peer has no matching action rule, so the customer-accept rule sends it.
    send: [{from: isp, to: peer, label: "198.51.100.0/24", color: "#2b8a3e"}]
  - caption: The export to AS 65300 checks 65001:1:65300 first, before the customer-accept rule, and rejects the prefix.
    send: [{from: isp, to: transit, label: "198.51.100.0/24", color: "#c92a2a", drop: "65001:1:65300"}]
```

```quiz
question: "Why did 4-byte AS numbers need large communities?"
choices:
  - text: "A 4-byte ASN fills a whole 32-bit standard community, leaving no room for a value"
    correct: true
    why: "Standard communities are 16-bit ASN plus 16-bit value. Large communities have three 32-bit fields: ASN, action and target."
  - text: "Standard communities are not transitive"
    why: "All three kinds are optional transitive. The problem is size."
  - text: "Standard communities can't be matched in export policies"
    why: "They're matched all the time. They simply can't hold a 4-byte ASN with anything else."
```

<details class="deeper"><summary>Going deeper: communities on the wire, and how they're abused</summary>

**Encoding.** The `COMMUNITIES` attribute (type 8) is simply a list of 4-byte values, so one route
can carry dozens. Large communities (type 32) are a list of 12-byte values, and extended
communities (type 16) a list of 8-byte values whose first byte includes a *transitive* bit: an
extended community can be marked "stop at the AS border". Every community a route carries costs
memory on every router that keeps it.

**Order and duplicates don't matter.** A community list is a set: policies ask "is this tag
present?", never "is it first?".

**Abuse and hygiene.** Because communities are transitive and many networks act on them, a
community is effectively a remote control for someone else's router. Streibelt et al. (Internet
Measurement Conference 2018) showed that communities are often propagated far beyond the neighbor
they were meant for: they found that 14% of transit ASes forward received communities onward. So a distant party can trigger another provider's published actions
(blackholing, for example) through networks that don't strip them.

RFC 7454 §11 recommends
scrubbing inbound communities in your own namespace, except those the neighbor may use for
signaling, while leaving other networks' communities alone.

**More well-known values** added after RFC 1997: `GRACEFUL_SHUTDOWN` (`65535:0`, RFC 8326) asks
neighbors to lower the route's preference before planned maintenance so traffic moves away before
the session drops, and `ACCEPT_OWN` (`65535:1`, RFC 7611) is used in VPN route reflection.

</details>

### What the lab's communities look like on the wire

The `bgp-policy-communities` labs use exactly these attributes. A capture on `cust`'s link to
`isp`, taken after `bgp-policy-communities-customer-signaling` was solved, shows them byte for
byte. `tcpdump -vvv` decodes each attribute and prints its raw value underneath. Here are three of
`cust`'s `UPDATE` messages, shortened:

```play
zoom: next
say: >-
  The lab's capture shows these attributes byte for byte: here are three of cust's update messages, as
  tcpdump decodes them. The first carries the large community 65001:1:65300, and 198.51.100.0/24 is the only
  route in it. Its flags read O and T: optional, so a router may not understand it, and transitive, so it
  passes it on anyway. That pair is what lets a community cross networks that have never heard of it. Routes
  that share every attribute share one update, but a different community means a different attribute set, so
  each signaled prefix travels in a message of its own.
mark: [(none), ["65001:1:65300", "198.51.100.0/24"], "Flags [OT]:", ~, "Updated routes:"]
```

```text
Update Message (2), length: 70
  AS Path (2), length: 6, Flags [TE]: 65100
  Large Community (32), length: 12, Flags [OT]:
    65001:1:65300
  Updated routes:
    198.51.100.0/24
```

```play
zoom: next
say: >-
  The second carries the well-known community no export, on 198.51.101.0/24. Its raw value, printed under
  it, sits in the range RFC 1997 reserves, which is why tcpdump prints its name instead of two numbers.
mark: [["NO_EXPORT", "198.51.101.0/24"], "0x0000:  ffff ff01"]
```

```text
Update Message (2), length: 62
  AS Path (2), length: 6, Flags [TE]: 65100
  Community (8), length: 4, Flags [OT]:  NO_EXPORT
    0x0000:  ffff ff01
  Updated routes:
    198.51.101.0/24
```

```play
zoom: next
say: >-
  The third is a route cust learned from isp and is offering back, with isp's own path in it: 65100 65001
  65300. isp leaves it out of route selection, because its own AS number, 65001, is in the path. But look at
  what it carries: 65001:300, the tag isp put on its transit routes. isp sent its internal tag to its customer, and
  the customer echoed it back.
mark: ["65100 65001 65300", ~, "65001:300", ~]
```

```text
Update Message (2), length: 63
  AS Path (2), length: 14, Flags [TE]: 65100 65001 65300
  Community (8), length: 4, Flags [OT]: 65001:300
    0x0000:  fde9 012c
  Updated routes:
    203.0.113.0/24
```

Read them one at a time:

- Each attribute's flags read `[OT]`: **optional** (a router may not understand it) and
  **transitive** (pass it on anyway). That pair is what lets a community cross networks that have
  never heard of it.
- `65001:300` is just two 16-bit numbers side by side: `0xfde9` is 65001 and `0x012c` is 300.
  `NO_EXPORT` is `0xffffff01`, a value in the range RFC 1997 reserves, which is why `tcpdump` prints
  its name instead of `65535:65281`.
- The large community is 12 bytes, three 32-bit numbers, and `198.51.100.0/24` is the only route in
  its `UPDATE`. Routes that share every attribute share one `UPDATE`; a different community means a
  different attribute set, so each signaled prefix travels in a message of its own.
- The third message is a route `cust` learned *from* `isp` and is offering back, with `isp`'s own
  path in it. `isp` leaves it out of route selection because its own AS number, 65001, is in the path
  (RFC 4271 §9.1.2). But look at what it carries: `65001:300`, the tag `isp` put on its transit
  routes. `isp` sent its internal tag to its customer, and the customer echoed it back.

```figure
type: header
title: "COMMUNITIES attribute as cust sent it, carrying 65001:300"
note: "Layout from RFC 4271 §4.3 and RFC 1997."
fields:
  - {name: Optional, short: O, bits: 1, value: 1}
  - {name: Transitive, short: T, bits: 1, value: 1}
  - {name: Partial, short: P, bits: 1, value: 0, about: "Set when a router passed on an optional attribute it didn't understand"}
  - {name: Extended Length, short: E, bits: 1, value: 0}
  - {name: Unused, bits: 4, value: 0}
  - {name: Type Code, bits: 8, value: "8 (COMMUNITIES)"}
  - {name: Length, bits: 8, value: 4, about: "4 bytes per community; one community here"}
  - {name: ASN, bits: 16, value: "65001 (0xfde9)", highlight: true}
  - {name: Value, bits: 16, value: "300 (0x012c)", highlight: true}
```

What the neighbors ended up with confirms the policies. `peer` received `198.51.100.0/24` with
`Community: 65001:100` and `Large Community: 65001:1:65300` still attached (`show bgp ipv4 unicast
198.51.100.0/24`), while `transit` never received it. Neither `peer` nor `transit` received
`198.51.101.0/24`: on `isp` it carries `Communities: 65001:100, no-export`, and `isp` acted on
`no-export` with no policy written for it.

### Well-known standard communities

```play
zoom: next
say: >-
  RFC 1997 reserves the top of the 32-bit space and defines three well-known communities there, which every
  BGP router that supports communities acts on automatically, with no custom export policy at all. No export
  means do not advertise outside the local AS, though the route still travels over internal BGP inside the
  AS. No advertise means do not advertise to any BGP peer, external or internal. The third, for
  confederations, stops a route at the edge of a confederation sub-AS, or of the local AS. And blackhole,
  from RFC 7999, 65535:666, requests remotely triggered blackhole discard during a denial-of-service attack,
  which requires operator policy.
mark: [[NO_EXPORT, NO_ADVERTISE, NO_EXPORT_SUBCONFED], [NO_EXPORT, "0xFFFFFF01", "Do not advertise outside the local AS (still propagates over internal BGP (iBGP) inside the AS)"], [NO_ADVERTISE, "0xFFFFFF02", "Do not advertise to any BGP peer — neither eBGP nor iBGP"], [NO_EXPORT_SUBCONFED, "0xFFFFFF03", "Do not advertise outside a confederation sub-AS (or local AS)"], [BLACKHOLE (RFC 7999), "0xFFFF029A (65535:666)", "Requests Remotely Triggered Blackhole (RTBH) discard during a Distributed Denial-of-Service (DDoS) attack (requires operator policy)"]]
```

RFC 1997 reserves the top of the 32-bit space (`0xFFFF0000`–`0xFFFFFFFF`) and defines three
**well-known communities** there. Every BGP router that supports communities acts on those three
automatically, with zero custom export policy. The fourth row came later and does need a policy:

| Name | Hex Value | Behavior |
|---|---|---|
| `NO_EXPORT` | `0xFFFFFF01` | Do not advertise outside the local AS (still propagates over internal BGP (iBGP) inside the AS) |
| `NO_ADVERTISE` | `0xFFFFFF02` | Do not advertise to **any** BGP peer — neither eBGP nor iBGP |
| `NO_EXPORT_SUBCONFED` | `0xFFFFFF03` | Do not advertise to any external BGP peer, including peers in other member ASes of a confederation |
| `BLACKHOLE` (RFC 7999) | `0xFFFF029A` (`65535:666`) | Requests Remotely Triggered Blackhole (RTBH) discard during a Distributed Denial-of-Service (DDoS) attack (requires operator policy) |

A **confederation** is one AS that is split inside into several smaller member ASes but looks like a single
AS from outside.

```play
show: next
say: >-
  Watch a route tagged no export cross AS 65001. The customer announces a more-specific route tagged no
  export, meant only to steer traffic inside AS 65001. No export still allows internal BGP, so isp1 passes it
  to isp2, inside the AS. But isp2 won't send it over external BGP to any other AS. With no advertise
  instead, even the internal BGP step would have been stopped.
card: [0, 1, 2, 3, ~]
mark: [(none), "customer AS 65100", iBGP, "AS 65300", iBGP]
```

```show
title: NO_EXPORT stays inside the AS that receives it
text: Step through a route tagged NO_EXPORT crossing AS 65001.
simplifies: Two routers of AS 65001; no custom policy is involved, because routers act on NO_EXPORT by themselves.
stage:
  nodes:
    cust: {at: [40, 130], label: "customer AS 65100"}
    isp1: {at: [200, 130], label: "AS 65001"}
    isp2: {at: [360, 130], label: "AS 65001"}
    transit: {at: [520, 130], label: "AS 65300"}
  links: [cust-isp1, {isp1-isp2: iBGP}, isp2-transit]
simulate:
  - caption: The customer announces a more-specific route tagged NO_EXPORT, meant only to steer traffic inside AS 65001.
    send: [{from: cust, to: isp1, label: "UPDATE + NO_EXPORT", color: "#2b8a3e"}]
  - caption: NO_EXPORT still allows iBGP, so isp1 passes it to isp2 inside the AS.
    send: [{from: isp1, to: isp2, label: "iBGP + NO_EXPORT", color: "#2b8a3e"}]
  - caption: isp2 won't send it over eBGP to any other AS. With NO_ADVERTISE instead, even the iBGP step would have been stopped.
    send: [{from: isp2, to: transit, label: "UPDATE", color: "#c92a2a", drop: "NO_EXPORT"}]
```

The need for a built-in "stop here" came from aggregation. A network often wants to announce one
large prefix to the world, and also its more-specific parts to a direct neighbor, so that the
neighbor can pick the best entry point for each. Those parts are useful to the neighbor and only
clutter to everyone further away.

RFC 1997 gives this as its second example: tag the specifics, and
they can be sent with the assurance that they won't spread beyond their scope
([RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html)). The cost of a wrong tag is reachability.
If the tagged route is your only announcement, networks beyond that neighbor never hear of you.

BLACKHOLE solved a different problem. Networks already offered blackholing during attacks, but they
didn't agree on the trigger: some used a special next hop, some a community of their own, some a
separate session. RFC 7999 calls that unnecessarily complex and error-prone, and registers one
shared value ([RFC 7999 §1](https://www.rfc-editor.org/rfc/rfc7999.html#section-1)). The tag
alone does not make a router drop anything: the RFC says a router should not discard traffic for a
tagged prefix unless its operator has explicitly configured that ([RFC 7999 §4](https://www.rfc-editor.org/rfc/rfc7999.html#section-4)).

Even the original three are less uniform than they look. RFC 1997 lets a router modify the
communities on a route, but doesn't say what a policy that sets a new list should do to the
well-known ones already there.

RFC 8642 compared vendors in 2019. The same kind of set command
removes everything on Junos, keeps NO_EXPORT and a few others on Cisco IOS XR, and removes nothing
on OpenBGPD. It judged changing them too disruptive, and urged operators to ask a neighbor how it
treats a community before relying on it
([RFC 8642 §6](https://www.rfc-editor.org/rfc/rfc8642.html#section-6)).

```quiz
question: "A route arrives at isp1 tagged `NO_EXPORT`. Which of isp1's peers may receive it?"
choices:
  - text: "None at all"
    why: "That's `NO_ADVERTISE`. `NO_EXPORT` still allows iBGP peers inside the AS."
  - text: "Its iBGP peers in the same AS, but no eBGP peer"
    correct: true
    why: "`NO_EXPORT` means do not advertise outside the local AS, so it may cross the AS but stops at its edge."
  - text: "Only the eBGP peer it came from"
    why: "`NO_EXPORT` forbids sending the route to any eBGP peer, the one it came from included."
```

## Changing a policy on a running session

```play
zoom: next
say: >-
  Editing a policy doesn't change any route by itself. Routes already in the Loc-RIB were judged by the old
  policy, and BGP sends updates only when something changes. So the router has to run the routes through the
  new policy, and for an import policy, that needs the routes the neighbor sent, as received, before any
  policy touched them. There are two ways to get them. Soft reconfiguration inbound keeps an unmodified copy
  of every route each neighbor sent, at a cost in memory, and re-runs the import policy over that copy. Route
  refresh keeps nothing extra: the router asks the neighbor to send its whole Adj-RIB-Out again, with a
  route-refresh message, BGP message type 5. It may do that only if the neighbor advertised the Route Refresh
  capability, code 2, in its Open message. In FRR, clear bgp with soft in re-applies the import policy, and
  with soft out it re-sends to a neighbor through the export policy. Neither one closes the session.
mark: [(none), ~, ~, ["Soft reconfiguration inbound", "Route refresh (RFC 2918)"], ["Soft reconfiguration inbound", "keeps an unmodified copy of every route each neighbor sent, at a cost in memory, and re-runs the import policy over that copy"], ["Route refresh (RFC 2918)", "keeps nothing extra: asks the neighbor to send its whole Adj-RIB-Out again with a ROUTE-REFRESH, message type 5, if the neighbor advertised the Route Refresh capability (code 2)"], ~, ["FRR: clear bgp ipv4 unicast PEER soft in", "re-applies the import policy; the session stays up", "FRR: clear bgp ipv4 unicast PEER soft out", "re-sends to the neighbor through the export policy; the session stays up"], ~]
```

Editing a policy doesn't change any route by itself. Routes already in the Loc-RIB were judged by
the old policy, and BGP sends updates only when something changes. The router has to run the routes
through the new policy, and for an import policy that needs the routes the neighbor sent, as
received, before any policy touched them.

There are two ways to get them:

- **Soft reconfiguration inbound** keeps an unmodified copy of every route each neighbor sent, at
  the cost of the memory RFC 2918 §1 describes. The router re-runs the import policy over that
  copy.
- **Route refresh** (RFC 2918) keeps nothing extra. The router asks the neighbor to send its whole
  Adj-RIB-Out again with a `ROUTE-REFRESH` message, BGP message type 5. The message names one
  address family by its AFI and SAFI. A router may send one only if the neighbor advertised the
  Route Refresh capability (code 2, length 0) in its OPEN message (RFC 2918 §2, §4).

In FRR, `clear bgp ipv4 unicast PEER soft in` re-applies the import policy. `soft out` re-sends to a
neighbor through the export policy. Neither closes the session; FRR's command reference calls
them clearing the peer "using soft reconfiguration".

| Way | What happens |
|---|---|
| Soft reconfiguration inbound | keeps an unmodified copy of every route each neighbor sent, at a cost in memory, and re-runs the import policy over that copy |
| Route refresh (RFC 2918) | keeps nothing extra: asks the neighbor to send its whole Adj-RIB-Out again with a `ROUTE-REFRESH`, message type 5, if the neighbor advertised the Route Refresh capability (code 2) |
| FRR: `clear bgp ipv4 unicast PEER soft in` | re-applies the import policy; the session stays up |
| FRR: `clear bgp ipv4 unicast PEER soft out` | re-sends to the neighbor through the export policy; the session stays up |

```play
zoom: next
say: >-
  The route-refresh message body is just 4 bytes, and it names one address family: AFI 1, which is IPv4,
  then a reserved byte, sent as 0, then SAFI 1, which is unicast.
mark: [[Address Family Identifier, Reserved, SAFI]]
```

```figure
type: header
title: "ROUTE-REFRESH message body, asking for IPv4 unicast again"
note: "Layout from RFC 2918 §3. AFI 1 is IPv4 and SAFI 1 is unicast (RFC 9234 §5, RFC 4760 §6)."
fields:
  - {name: Address Family Identifier, short: AFI, bits: 16, value: 1, about: "1 is IPv4"}
  - {name: Reserved, short: Res., bits: 8, value: 0, about: "Sent as 0, ignored on receipt"}
  - {name: Subsequent Address Family Identifier, short: SAFI, bits: 8, value: 1, about: "1 is unicast"}
```

Here are both commands on a running session, captured between `cust` (FRR) and `isp` in the valley-free lab:

```play
show: next
say: >-
  Here are both commands on a running session, captured between cust, running FRR, and isp, in the
  valley-free lab. For soft in, cust wants isp's routes again, to run them through its import policy. isp
  advertised the Route Refresh capability, so cust sends a route-refresh for IPv4 unicast. isp answers 6.4
  milliseconds later by sending its Adj-RIB-Out for cust again: three routes. For soft out, no request is
  needed: 10.59 seconds later, cust simply sends its own routes again, through its export policy. And the
  session stayed Established throughout: no Notification, no new Open message, only the routes moved.
card: [0, ~, 1, 2, 3, 4]
mark: [["cust (FRR, 65100)", "isp (SR Linux)"], "cust (FRR, 65100)", "ROUTE-REFRESH: IPv4 unicast", ["UPDATEs: 3 routes again", "+6.4 ms"], ["UPDATEs: cust's routes again", "+10.59 s"], "still Established"]
```

```show
title: "soft in asks; soft out sends"
text: cust runs clear bgp ipv4 unicast 10.0.1.0 soft in, then soft out. Neither closes the session.
simplifies: TCP acknowledgments are left out. cust also sends back routes it learned from isp; isp drops those, as they carry its own AS.
scene:
  type: ladder
  from: "bgp-policy-communities-valley-free, VM run after Task 1, soft in/out on cust, capture on isp e1-1"
  parties: [{cust: "cust (FRR, 65100)"}, {isp: "isp (SR Linux)"}]
start: {mark: {cust: {text: Established, tone: ok}, isp: {text: Established, tone: ok}}}
simulate:
  - caption: "soft in: cust wants isp's routes again, to run them through its import policy. isp advertised the Route Refresh capability, so cust sends a 23-byte ROUTE-REFRESH naming AFI 1, SAFI 1."
    send: [{from: cust, to: isp, label: "ROUTE-REFRESH: IPv4 unicast", time: "0 ms", color: "#1c7ed6", pdu: {proto: BGP ROUTE-REFRESH, Type: "5", Length: 23 bytes, AFI: 1 (IPv4), SAFI: 1 (unicast)}, tag: [AFI, SAFI]}]
  - caption: "isp answers 6.4 ms later by sending its Adj-RIB-Out for cust again: 203.0.113.0/24 tagged 65001:300, then 198.51.200.0/24 and 192.168.2.0/24 tagged 65001:200."
    send: [{from: isp, to: cust, label: "UPDATEs: 3 routes again", time: "+6.4 ms", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001 65300, Community: "65001:300"}}]
  - caption: "soft out: cust re-sends its own routes through its export policy. No request is needed; it just sends UPDATEs again: 192.168.1.0/24, 198.18.99.0/24, 198.51.100.0/24 and 198.51.101.0/24."
    send: [{from: cust, to: isp, label: "UPDATEs: cust's routes again", time: "+10.59 s", color: "#2b8a3e", pdu: {proto: BGP UPDATE, AS_PATH: "65100", NLRI: 4 prefixes}}]
  - caption: "The session stayed Established throughout: no NOTIFICATION, no new OPEN. Only the routes moved."
    mark: {cust: {text: still Established, tone: ok}, isp: {text: still Established, tone: ok}}
```

The export side needs no help from the neighbor. When a new export policy excludes a route that
was already sent, RFC 4271 §9.1.3 says the previously advertised route "MUST be withdrawn", so the
neighbor gets a withdrawal in an UPDATE. That is how a fixed export policy cleans up a leak: the
moment it is applied and the routes are re-evaluated, the leaked routes are withdrawn.

```play
zoom: next
say: >-
  The export side needs no help from the neighbor. Say a router has already sent a route, and then a new
  export policy excludes it. RFC 4271 says the previously advertised route must be withdrawn, so the
  neighbor gets a withdrawal in an update. That is how a fixed export policy cleans up a leak: the moment it
  is applied and the routes are re-evaluated, the leaked routes are withdrawn.
mark: [(none), ["UPDATE: the route, under the old export policy", "a new export policy excludes the route"], "UPDATE: withdrawal (RFC 4271 §9.1.3)", ~]
```

```mermaid
sequenceDiagram
  participant R as router
  participant N as neighbor
  R->>N: UPDATE: the route, under the old export policy
  Note over R,N: a new export policy excludes the route
  R->>N: UPDATE: withdrawal (RFC 4271 §9.1.3)
```

## What goes wrong and how you see it

```play
zoom: next
say: >-
  Finally, four things that go wrong with communities. First, community spoofing: communities are optional
  transitive, so an external peer can pre-stamp your customer tag, 65001:100, on a route it sends over a
  peering link, and trick your export policy into leaking it to transit. The fix is to scrub every inbound
  community in your own AS's space at every external edge, before stamping your own tags, keeping only the
  documented customer-signaling codes. Second, your own tags leak out: the capture showed isp sending
  65001:100, 65001:200 and 65001:300 to every neighbor, because nothing on isp removes them on export. A
  neighbor that copies one of those tags onto its own routes is attempting exactly that spoofing, so strip
  internal communities on external egress as well. Third, attaching a community without the additive option
  wipes out the existing ones, such as a customer's no export or 65001:1:65300, silently breaking signaling.
  And fourth, statement order: putting the general accept 65001:100 ahead of reject 65001:1:65300 matches the
  customer tag first and leaks the suppressed prefix, so always check that the specific reject comes first.
mark: [["Community spoofing on ingress: a peer pre-stamps 65001:100", "Your own tags leak out: isp sends 65001:100, 65001:200 and 65001:300 to every neighbor", "Overwriting instead of adding: a community set without additive wipes out no-export or 65001:1:65300", "Wrong statement order: accept 65001:100 ahead of reject 65001:1:65300"], ["Community spoofing on ingress: a peer pre-stamps 65001:100", "scrub inbound 65001:* at every eBGP edge before stamping your own tags"], ~, ["Your own tags leak out: isp sends 65001:100, 65001:200 and 65001:300 to every neighbor", "strip internal communities on eBGP egress too (RFC 7454 §11)"], ~, ["Overwriting instead of adding: a community set without additive wipes out no-export or 65001:1:65300", "add communities with the additive option"], ["Wrong statement order: accept 65001:100 ahead of reject 65001:1:65300", "put the specific reject first"]]
```

- **Community spoofing on ingress:** Because communities are optional transitive, an external peer
  can pre-stamp your customer tag (`65001:100`) on a route it sends over a peering link, tricking
  your export policy into leaking it to transit. **Fix:** scrub all inbound communities matching
  your own ASN (`65001:*`) at every eBGP edge before stamping your own tags, preserving only
  explicitly documented customer-signaling codes.
- **Your own tags leak out.** The capture above shows it: `isp` sends `65001:100`, `65001:200` and
  `65001:300` to every neighbor, because nothing on `isp` removes them on export. `peer` and
  `cust` now know how `isp` classifies every route, and a neighbor that copies one of those tags
  onto its own routes is attempting exactly the spoofing in the first item. Strip your internal communities on
  eBGP egress as well as scrubbing them on ingress (RFC 7454 §11).
- **Overwriting instead of adding:** Attaching a community without the `additive` option wipes out
  existing communities (such as a customer's `no-export` or `65001:1:65300`), silently breaking
  signaling.
- **Wrong statement order in export policy:** Putting the general `accept 65001:100` statement
  *ahead* of `reject 65001:1:65300` matches the customer tag first and leaks the suppressed prefix.
  Every platform evaluates statements in a fixed order (sequence numbers on FRR, the statement
  order of the policy on SR Linux), so always check that the specific reject comes first.

| What goes wrong | Fix |
|---|---|
| Community spoofing on ingress: a peer pre-stamps `65001:100` | scrub inbound `65001:*` at every eBGP edge before stamping your own tags |
| Your own tags leak out: `isp` sends `65001:100`, `65001:200` and `65001:300` to every neighbor | strip internal communities on eBGP egress too (RFC 7454 §11) |
| Overwriting instead of adding: a community set without `additive` wipes out `no-export` or `65001:1:65300` | add communities with the `additive` option |
| Wrong statement order: `accept 65001:100` ahead of `reject 65001:1:65300` | put the specific reject first |

```play
show: next
say: >-
  Watch the first one happen, and the scrub that stops it. The peer sends a route already carrying
  65001:100, isp's own customer tag, and because communities are transitive, the tag arrives intact. Without
  a scrub, isp adds 65001:200 for the peer but keeps the forged tag, so the transit export sees 65001:100 and
  leaks the peer route. With a scrub, isp removes every community in its own AS's space on ingress, before
  adding its own 65001:200, so the transit export finds no customer tag and rejects the route.
card: [0, 1, 2, 3]
mark: [(none), "peer AS 65200", [leak, "transit AS 65300"], ["scrub 65001:*", "isp AS 65001"]]
```

```show
title: A spoofed customer tag, and the scrub that stops it
text: Step through a peer pre-stamping isp's customer community.
simplifies: One router stands for isp's AS; its transit export accepts any route tagged 65001:100.
stage:
  nodes:
    peer: {at: [40, 130], label: "peer AS 65200"}
    isp: {at: [250, 130], label: "isp AS 65001"}
    transit: {at: [460, 130], label: "transit AS 65300"}
  links: [peer-isp, isp-transit]
simulate:
  - caption: The peer sends a route already carrying 65001:100, isp's own customer tag. Communities are transitive, so the tag arrives intact.
    send: [{from: peer, to: isp, label: "route + 65001:100", color: "#c92a2a"}]
  - caption: Without a scrub, isp adds 65001:200 for peer but keeps the forged tag. The transit export sees 65001:100 and leaks the peer route.
    send: [{from: isp, to: transit, label: "leaked peer route", color: "#c92a2a"}]
    ports: {isp:transit: {text: leak, tone: bad}}
  - caption: With a scrub, isp removes every 65001:* community on ingress before adding its own 65001:200. The transit export finds no customer tag and rejects the route.
    ports: {isp:peer: {text: "scrub 65001:*", tone: ok}, isp:transit: null}
    send:
      - {from: peer, to: isp, label: "route + 65001:100", color: "#c92a2a"}
      - {from: isp, to: transit, label: "peer route", color: "#c92a2a", at: 1.5, drop: "no 65001:100"}
```

```quiz
question: "An export policy toward AS 65300 has `accept 65001:100` as statement 10 and `reject 65001:1:65300` as statement 20. A customer route carries both tags. What happens?"
choices:
  - text: "It's rejected, because reject rules always win"
    why: "Policies stop at the first matching statement. Nothing gives reject priority."
  - text: "It's advertised to AS 65300, because statement 10 matches first"
    correct: true
    why: "The general accept matches before the specific reject is ever checked. The reject must come first."
  - text: "It's advertised only if the customer's tag came first in the list"
    why: "The order of communities on the route doesn't matter; the order of statements in the policy does."
```

## Summary

- An import policy decides which of a neighbor's routes may compete for best path. An export policy
  decides which of the router's own best routes one neighbor is offered.
- Statements are tried in order and the first match decides, so a specific reject must come before a
  general accept. At an eBGP border the default action should be reject.
- Prefix filters check which addresses a neighbor may announce, and AS-path filters check whose routes
  it passes on. Neither is enough alone, so operators layer both with a maximum-prefix limit and route
  origin validation.
- Prefer customer routes over peer routes, and peer routes over transit routes. Pass a route on only
  when at least one end is a paying customer; anything else is a route leak.
- BGP roles (RFC 9234) let both sides state their relationship in the OPEN message, and the
  Only-to-Customer attribute then marks routes that may only go down to customers.
- Tag each route once, where it enters, with a community for its relationship. Export policies then match
  the tag and never need a list of prefixes.
- Large communities have three 32-bit fields, so one tag can name a 4-byte AS number, an action and a
  target AS.
- Communities are transitive, so scrub your own values from inbound routes at every eBGP edge, except the
  signals you let customers send.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Import policy | The gate between a neighbor's Adj-RIB-In and the Loc-RIB | Where a policy acts |
| Export policy | The gate between the Loc-RIB and one neighbor's Adj-RIB-Out | Where a policy acts |
| Prefix-set | An allowlist of base prefixes, each with the mask lengths it accepts | What a prefix-set entry really matches |
| Default action | What happens to a route that matches no statement; reject at an eBGP border | Filtering at ingress: prefix-sets and AS-path regex |
| Maximum-prefix limit | A cap on the number of routes from a neighbor; exceeding it closes the session | The safety net: a maximum-prefix limit |
| Valley-free rule | Pass a route on only when at least one end is a paying customer | Gao–Rexford economics and valley-free routing |
| Route leak | An announcement that travels beyond its intended scope | Gao–Rexford economics and valley-free routing |
| Only to Customer (OTC) | The attribute that marks a route which may afterwards be sent only to customers | Routers that know the relationship: BGP roles |
| Community | A tag on a route that policies can match | BGP Communities: tagging routes once at ingress |
| Large community | A 12-byte community: the defining AS, then two values, here an action and a target AS | Three generations of communities |
| NO_EXPORT | The well-known community that keeps a route inside the AS that receives it | Well-known standard communities |
| Route refresh | A message that asks a neighbor to send its routes again, so a new import policy can be applied | Changing a policy on a running session |

## Check your understanding

1. A peer in AS `65200` advertises `198.51.201.0/24` with `AS_PATH 65200 65999`. Does the regex
   `^65200$` accept or reject it?

   <details class="deeper"><summary>Answer</summary>

   It rejects it. `^65200$` requires the entire `AS_PATH` to start and end with `65200`, with no
   trailing ASNs.

   </details>

2. Under the Gao–Rexford valley-free rule, may your ISP advertise a route learned from a
   settlement-free peer to your transit provider? Why or why not?

   <details class="deeper"><summary>Answer</summary>

   No. Neither the peer nor the transit provider is paying you to carry that traffic; re-advertising
   it is a route leak (RFC 7908 Type 4, peer route to a transit provider) that makes you pay your
   transit provider to haul a peer's traffic.

   </details>

3. What is the difference between `NO_EXPORT` and `NO_ADVERTISE` inside an AS that runs iBGP?

   <details class="deeper"><summary>Answer</summary>

   `NO_EXPORT` allows the route to propagate across iBGP inside the AS but blocks re-advertisement
   to any eBGP peer. `NO_ADVERTISE` stops the receiving router from advertising the route to
   **any** peer, including iBGP peers.

   </details>

4. Why did RFC 8092 introduce 96-bit Large Communities (Attribute Type `32`) when Standard
   Communities already existed?

   <details class="deeper"><summary>Answer</summary>

   Standard communities are 32 bits (`16-bit ASN : 16-bit value`), which cannot encode a 4-byte
   ASN alongside an action code and a 4-byte target ASN. Large communities provide three 32-bit
   fields (`Global Admin : Local Data 1 : Local Data 2`).

   </details>

## Where you'll see this

- `bgp-policy-communities-ingress-filters`: building `prefix-set` and `as-path-set` filters to block unauthorized prefixes and third-party leaks.
- `bgp-policy-communities-communities-localpref`: tagging customer, peer, and transit routes with standard communities and Gao–Rexford `LOCAL_PREF`.
- `bgp-policy-communities-valley-free`: enforcing valley-free export policies by matching relationship communities.
- `bgp-policy-communities-customer-signaling`: selective suppression with well-known `NO_EXPORT` and RFC 8092 Large Communities.

## Reference

- [L. Gao and J. Rexford, Stable Internet Routing Without Global Coordination, IEEE/ACM ToN 2001](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf): the stability conditions (Guideline A), the two-provider example (Fig. 2), why a policy registry is not enough (section I), and the hierarchy assumption (section IV)
- [FRR source, bgpd/bgp_regex.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_regex.c): what `_` matches
- [Cisco, Use Regular Expressions in BGP](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/13754-26.html): `_` in Cisco AS-path filters
- [SR Linux 25.10 YANG, srl_nokia-routing-policy.yang](https://github.com/nokia/srlinux-yang-models): `as-path-set` `regex-mode` (`asn` default, `character`)
- [F. Streibelt et al., BGP Communities: Even more Worms in the Routing Can, Internet Measurement Conference 2018](https://people.csail.mit.edu/gsmaragd/publications/IMC2018-Communities-attacks): community propagation and abuse
- [RFC 7454 §11](https://www.rfc-editor.org/rfc/rfc7454.html#section-11): community scrubbing; also §6.1.2.2.1, §6.1.2.2.2 and §6.2 (registry-built filters, route origin validation, loose and strict options, customer filters) and §9 (AS-path filtering)
- [RFC 8326](https://www.rfc-editor.org/rfc/rfc8326.html) and [RFC 7611](https://www.rfc-editor.org/rfc/rfc7611.html): GRACEFUL_SHUTDOWN and ACCEPT_OWN
- R. Chandra, P. Traina and T. Li, ["BGP Communities Attribute"](https://www.rfc-editor.org/rfc/rfc1997.html), RFC 1997, August 1996: COMMUNITIES attribute, type 8, optional transitive; reserved range and NO_EXPORT 0xFFFFFF01; policy then based only on prefixes or AS_PATH, and the NSFNET AUP example with its weekly configuration runs (Introduction, Examples) (this lesson's Introduction)
- NSF, ["The NSFNET Backbone Services Acceptable Use Policy"](https://discmaster.textfiles.com/view/13688/Internet%20Info%20CD-ROM%20(Walnut%20Creek)%20(1993).iso/info/nsfnet.txt), June 1992, archived copy: backbone for open research and education; for-profit use not acceptable (Introduction)
- [RFC 4360](https://www.rfc-editor.org/rfc/rfc4360.html) (Route Target and Route Origin; the Link Bandwidth type is registered by [RFC 10005](https://www.rfc-editor.org/rfc/rfc10005.html), per the [IANA extended communities registry](https://www.iana.org/assignments/bgp-extended-communities/bgp-extended-communities.xhtml)), [RFC 8092](https://www.rfc-editor.org/rfc/rfc8092.html) and [RFC 8195](https://www.rfc-editor.org/rfc/rfc8195.html): extended and large communities, and the large-community usage conventions; RFC 8092 §1 and §7, why extended communities were unsuitable, and trust
- [RFC 7999](https://www.rfc-editor.org/rfc/rfc7999.html): the BLACKHOLE community; why one shared value (§1), explicit configuration (§4)

- [RFC 4271 §4.3, §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3): attribute flags; AS loop detection on receipt
- Live output from `bgp-policy-communities-customer-signaling` (SR Linux 25.10.1 `isp`, FRR 10.4.1 neighbors): `tcpdump -vvv` of `cust`'s `UPDATE` messages on `cust:eth1`, `show bgp ipv4 unicast` on `cust`, `peer` and `transit`, and `isp`'s route detail for `198.51.101.0/24`
- [RFC 7908 §3](https://www.rfc-editor.org/rfc/rfc7908.html#section-3): route-leak types 1–6; the working definition (§2), and why Type 1 leaks succeed, with the Telekom Malaysia example (§3.1)
- [RFC 4271 §3.2, §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): the three RIBs; the Decision Process phases, phase 1's one-route-at-a-time rule, and the withdrawal of routes an export policy now excludes (§9.1.3)
- [RFC 7454 §6.1.3, §8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8): too-specific prefixes (/24, /48 by RIPE practice); maximum-prefix recommendations, regular review and two thresholds
- [RFC 4486 §3, §4](https://www.rfc-editor.org/rfc/rfc4486.html#section-4): Cease subcode 1, Maximum Number of Prefixes Reached
- [RFC 2918](https://www.rfc-editor.org/rfc/rfc2918.html): soft reconfiguration's cost, the Route Refresh capability (code 2) and the ROUTE-REFRESH message (type 5)
- [RFC 4760 §6](https://www.rfc-editor.org/rfc/rfc4760.html#section-6): SAFI 1, unicast
- [RFC 9234 §4, §5](https://www.rfc-editor.org/rfc/rfc9234.html#section-5): BGP roles and Only-to-Customer; role capability code 9 and values, Role Mismatch (OPEN error subcode 11), strict mode, the OTC attribute (type 35) and its ingress and egress rules; why roles are negotiated (§1) and what the terms mean (§3.1)
- [FRR 10.4, Route Maps](https://docs.frrouting.org/en/stable-10.4/routemap.html): permit and deny entries, `on-match next` and `goto`, `call`, the implicit deny at the end
- [FRR 10.4, Filtering](https://docs.frrouting.org/en/stable-10.4/filter.html): prefix-list `ge` and `le`, exact length without them
- [FRR 10.4, BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): `maximum-prefix` and `force`, `set community … additive`, `local-role` and `strict-mode`, `clear bgp … soft in|out`
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): no eBGP import or export without an explicit policy, and the history of permissive defaults and the reduction of leak consequences (§1), the rule (§3), and the limit against wrong explicit configuration (§4)
- E. Chen and T. Bates, ["An Application of the BGP Community Attribute in Multi-home Routing"](https://www.rfc-editor.org/rfc/rfc1998.html), RFC 1998, August 1996: customer-set local preference at MCI (§3.2, §4). The company's full name, MCI Communications Corporation, is from [Wikipedia](https://en.wikipedia.org/wiki/MCI_Communications), which cites the court case MCI Communications Corp. v. AT&T (1974)
- [RFC 8642](https://www.rfc-editor.org/rfc/rfc8642.html): how vendors differ when a policy sets communities, and the advice to operators (§3, §4, §6)
- T. Strickx, ["How Verizon and a BGP Optimizer Knocked Large Parts of the Internet Offline Today"](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/), Cloudflare blog, 24 June 2019: the split /20, the path of the leak, and what would have stopped it
- X. Dimitropoulos et al., ["AS Relationships: Inference and Validation"](https://arxiv.org/abs/cs/0604017), arXiv, 2006: Gao's inference problem and the valley-free definition (section 2.1), and the peer-to-peer links that BGP tables miss (section 4.2)
