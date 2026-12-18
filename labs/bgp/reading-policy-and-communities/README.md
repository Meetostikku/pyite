# BGP routing policy, communities, and valley-free economics

Every Border Gateway Protocol (BGP) border is a business boundary. Accepting the wrong route lets
a neighbor hijack your traffic; advertising the wrong route turns your network into an unpaid
transit bridge for someone else. This lesson explains the tools operators use to enforce borders
at scale: prefix filters, Autonomous System (AS)-path regular expressions, Gao–Rexford economics,
and BGP communities.

## Where a policy acts

A BGP router keeps routes in three kinds of table, each a Routing Information Base (RIB) (Request
for Comments (RFC) 4271 §3.2):

- Each neighbour has an **Adj-RIB-In**: the routes that neighbour sent.
- The router has one **Loc-RIB**: the routes it chose to use.
- Each neighbour has an **Adj-RIB-Out**: the routes the router will send that neighbour.

A policy is a gate between two of those tables. An **import policy** sits between a neighbour's
Adj-RIB-In and the Loc-RIB: a route it rejects never competes in best-path selection. An **export
policy** sits between the Loc-RIB and one neighbour's Adj-RIB-Out: a route it rejects is still used
by this router, it just isn't offered to that neighbour. `bgp-reading-sessions-and-ribs` draws the
pipeline table by table.

RFC 4271 §9.1 calls the whole process the **Decision Process** and splits it into three phases.
Phase 1 gives every received route a degree of preference, or marks it ineligible; that is where
import policy acts. Phase 2 picks the best route for each prefix and puts it in the Loc-RIB.
Phase 3 copies Loc-RIB routes into each Adj-RIB-Out "according to configured policy", which is
where export policy acts. One rule in Phase 1 matters for policy writers: the preference given to
a route may not depend on the existence or attributes of other routes. An import policy judges one
route at a time.

Take `isp` (AS 65001) in the `bgp-policy-communities` labs. `cust` (AS 65100) announces
`198.51.100.0/24`. Follow the route through `isp`:

1. It lands in the Adj-RIB-In for `cust`.
2. `isp`'s import policy for `cust` checks it against the allowlist and stamps a community.
3. It wins in the Loc-RIB, because it is the only path.
4. Three export policies decide, separately, whether `cust`, `peer` and `transit` get a copy in an
   UPDATE message.

Four policies touched one route, and each could have stopped it at a different place.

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
      - {from: isp, to: transit, label: "198.51.100.0/24", color: "#2b8a3e"}
    tables: {"isp: where 198.51.100.0/24 is": {set: [[Adj-RIB-Out peer, sent], [Adj-RIB-Out transit, sent]]}}
```

## Filtering at ingress: prefix-sets and AS-path regex

Before you decide how much you like a route, you must decide whether the neighbor is allowed to
announce it at all (RFC 7454). Operators combine two complementary checks
on External BGP (eBGP) ingress:

- **Prefix-sets (allowlists by Internet Protocol (IP) range):** Each prefix entry names a base
  network and an allowed mask-length range. Examples are `192.168.1.0/24 exact` (only the `/24`) or
  `198.51.100.0/22` with lengths `/22` to `/24`. Anything that misses the allowlist hits
  `default-action reject`. In production, Internet Service Providers (ISPs) build customer
  prefix-sets automatically. They use Internet Routing Registry (IRR) records and Resource Public
  Key Infrastructure (RPKI) Route Origin Authorizations (ROAs).
- **AS-path regular expressions:** Match patterns against the text representation of `AS_PATH`
  (for example, `65200 65999`). The core symbols behave like standard text regular expressions:

| Pattern | Meaning | Example matches | Example rejects |
|---|---|---|---|
| `^65200$` | Starts (`^`) and ends (`$`) with `65200` — only directly originated routes | `65200` | `65200 65999`, `65200 65200` |
| `^65200(_65200)*$` | Direct from `65200`, allowing `65200` to prepend itself | `65200`, `65200 65200` | `65200 65999` |
| `_65999$` | Originated by AS `65999` regardless of transit path | `65200 65999` | `65999 65200` |
| `^$` | Empty `AS_PATH` — routes originated locally inside your own AS | *(empty)* | `65100` |

Policies evaluate statements in order from top to bottom and stop at the first match. A route that
matches no statement falls through to the policy's **default action**, which at an eBGP border
should always be **reject**.

Notice the limit of an AS-path filter on its own: `^65200$` stops a peer from leaking a third
party's route (`65200 65999`), but it cannot stop a misconfigured or malicious peer from
announcing someone else's IP prefix directly from AS `65200`. That is why real borders combine
prefix-sets, AS-path filters, max-prefix caps, and RPKI Route Origin Validation (ROV).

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
`bgpq4` expands it into every prefix registered to those ASNs. Path filters remain useful for
peers, whose prefixes change too often to list, and as a second, independent check.

</details>

### What a prefix-set entry really matches

A prefix-set entry has two parts: a base prefix, which says which leading bits must match, and a
**mask-length range**, which says how long the announced prefix may be. A route matches when its
first bits equal the base prefix's bits and its length falls inside the range. With no range, the
length must be exactly the base length: FRR's documentation says that for a prefix-list without
`le` or `ge`, "the prefix length must match exactly". SR Linux writes the same idea as
`mask-length-range exact`, which is what the lab's `cust-prefixes` set uses for each of `cust`'s
three /24s.

Work one range through. The entry `198.51.100.0/22`, lengths 22 to 24, fixes the first 22 bits, so
the third octet must be 100, 101, 102 or 103. It matches `198.51.100.0/22` itself,
`198.51.102.0/23` and `198.51.101.0/24`. It does not match `198.51.104.0/24` (the third octet is
outside the /22) or `198.51.100.128/25` (right bits, but 25 is longer than the range allows). In
FRR the same entry is `198.51.100.0/22 le 24`; `ge` sets the shortest length accepted and `le` the
longest.

Why allow a range at all? A customer that holds a /22 may announce more-specific /23s or /24s to
steer its incoming traffic. The upper limit matters too. RFC 7454 §6.1.3 cites the documented
practice of the Réseaux IP Européens (RIPE) community at the time: IPv4 prefixes longer than /24
and IPv6 prefixes longer than /48 were generally neither announced nor accepted on the Internet. A
range that ends at 24 follows that practice.

### The safety net: a maximum-prefix limit

Filters check each route. A **maximum-prefix limit** checks the count: if a neighbour sends more
routes than the configured number, the router closes the session. RFC 7454 §8 recommends a limit
on every peering:

- **For a peer:** below the size of the full Internet table, so a peer that suddenly leaks the
  whole table is cut off.
- **For an upstream that sends the full table:** above it, to protect the router's memory.

When a router closes a session for this reason, RFC 4486 §4 says it MUST send a NOTIFICATION with
error code Cease and subcode 1, "Maximum Number of Prefixes Reached". The data field may carry the
limit.

The limit is a blunt tool, and FRR's own documentation says so: tearing the session down is "far
more destructive than merely rejecting undesired prefixes", which is why the prefix filter comes
first and the limit sits behind it. By default FRR counts only the routes that passed the import
policy; with `neighbor PEER maximum-prefix NUMBER force` it counts every route received, which
needs `soft-reconfiguration inbound` so that the rejected routes are kept to be counted.

### How a policy is evaluated, statement by statement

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

`on-match next` lets one FRR route-map both tag and filter. For example, entry 10 matches a
customer prefix-list, sets `LOCAL_PREF` 200 and a customer community, and says `on-match next`;
entry 20 then checks the AS path. Without `on-match next`, entry 10 would permit the route and stop,
and entry 20 would never see it.

Step through a peer's three announcements hitting both checks in turn:

```show
title: Two ingress checks, three announcements
text: Step through isp (AS 65001) filtering what its peer AS 65200 sends.
simplifies: One router per AS, and the import policy is reduced to two checks; real borders also cap the number of prefixes and run ROV.
stage:
  nodes:
    x: {at: [40, 130], label: "AS 65999"}
    peer: {at: [250, 130], label: "peer AS 65200"}
    isp: {at: [540, 130], label: "isp AS 65001"}
  links: [x-peer, {peer-isp: eBGP}]
start:
  ports: {isp:peer: {text: "^65200$ + prefix-set", tone: info}}
tables:
  "isp: import from AS 65200":
    columns: [prefix, AS_PATH, result]
    rows: []
simulate:
  - caption: The peer announces its own 198.51.100.0/24. The AS_PATH is exactly 65200 and the prefix is on the peer's allowlist, so isp accepts it.
    send: [{from: peer, to: isp, label: "198.51.100.0/24 65200", color: "#2b8a3e"}]
    tables: {"isp: import from AS 65200": {set: [["198.51.100.0/24", "65200", accept]]}}
  - caption: The peer passes on a route it learned from AS 65999. Its AS_PATH, 65200 65999, doesn't match ^65200$, so the AS-path filter rejects it.
    send:
      - {from: x, to: peer, label: "192.0.2.0/24 65999", color: "#1c7ed6"}
      - {from: peer, to: isp, label: "192.0.2.0/24 65200 65999", color: "#c92a2a", drop: "AS-path ^65200$"}
    tables: {"isp: import from AS 65200": {set: [["192.0.2.0/24", "65200 65999", "reject: AS path"]]}}
  - caption: The peer announces 203.0.113.0/24, a prefix that belongs to someone else, as if it were its own. The AS_PATH is just 65200 and passes, but the prefix isn't on the allowlist, so the prefix-set rejects it.
    send: [{from: peer, to: isp, label: "203.0.113.0/24 65200", color: "#c92a2a", drop: "not in prefix-set"}]
    tables: {"isp: import from AS 65200": {set: [["203.0.113.0/24", "65200", "reject: prefix"]]}}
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

Almost every BGP interconnection on the Internet falls into one of three commercial roles
(formalized by Lixin Gao and Jennifer Rexford in 2001):

| Relationship | Who pays | Typical `LOCAL_PREF` | What you advertise to them |
|---|---|---|---|
| **Customer** | Customer pays you | Highest (e.g. `200`) | Everything: customer, peer, and transit routes |
| **Settlement-free peer** | Neither pays; mutual swap | Middle (e.g. `150`) | **Customer** (and your own) routes only |
| **Transit (provider)** | You pay them | Lowest (e.g. `100`) | **Customer** (and your own) routes only |

Two rules follow directly from the money:

1. **Preference rule:** Prefer customer routes over peer routes, and peer routes over transit
   routes (`200 > 150 > 100`). Setting Local Preference (`LOCAL_PREF`) at ingress guarantees your
   entire AS prefers revenue-generating or free exits over paid transit, even when transit has a
   shorter `AS_PATH`.
2. **Valley-free export rule:** Only propagate a route when **at least one end is a paying
   customer**. A route may climb "up" from a customer to a peer or provider. It may descend "down"
   from a provider or peer to a customer. It must never dip down into your AS from one peer or
   provider and climb back up to another peer or provider: that dip is the "valley".

```mermaid
flowchart TD
  T["Transit Provider<br/>(you pay)"]
  I["Your ISP"]
  P["Settlement-Free Peer<br/>(free swap)"]
  C["Customer<br/>(pays you)"]
  C <-->|"all routes"| I
  I <-->|"customer routes only"| T
  I <-->|"customer routes only"| P
```

Breaking the valley-free rule is a **route leak** (RFC 7908). Advertising a route learned from one
transit provider to a second one is a Type 1 leak ("hairpin turn"); a transit route sent to a peer
is Type 3, and a peer's route sent to a transit provider is Type 4.
Because the leaked path often looks attractive, global traffic pours into your AS from one
upstream and exits through another, saturating your links and running up your transit bill.

<details class="deeper"><summary>Going deeper: why Gao–Rexford matters beyond money, and where it bends</summary>

**Stability.** BGP has no guarantee of converging at all: with arbitrary policies, routers can
change their minds about each other's routes forever. Gao and Rexford (2001) proved that if every AS
(1) prefers customer routes over peer and provider routes, (2) exports only along valley-free
paths, and (3) no AS is, through a chain of relationships, its own provider, then BGP always
settles on a stable answer. The conditions follow the economics, which is why their paper's title
speaks of stable routing "without global coordination".

**The leak types of RFC 7908**, by which relationships the route crossed:

| Type | What happened | Example |
|---|---|---|
| 1 | provider's route sent to another provider (hairpin) | a multihomed customer re-announcing one ISP's table to the other |
| 2 | peer's route sent to another peer | a lateral leak between two peers |
| 3 | provider's route sent to a peer | your transit routes offered to an Internet exchange peer |
| 4 | peer's route sent to a provider | an AS re-announcing a peer's routes to its transit provider |
| 5 | a learned route re-originated as your own | prefix "stolen" with a working data path |
| 6 | internal or more-specific routes leaked | traffic-engineering more-specifics escaping |

**Where reality bends the model.** Real relationships include *partial transit* (a provider that
sells only its customers' routes, or only one region), *paid peering*, and *siblings* (two ASes of
one company that exchange everything). A simple three-role policy can't express those, which is why
operators tag routes with richer communities. RFC 9234 adds BGP **roles** negotiated in the `OPEN`
and an Only-to-Customer attribute so routers can detect leaks themselves; module 09 builds it in
`inet-route-leaks`.

</details>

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
      - {from: peer, to: isp, label: peer route, color: "#1c7ed6"}
      - {from: transit, to: isp, label: transit route, color: "#1c7ed6"}
    tables: {"isp: LOCAL_PREF at ingress": {set: [[customer, "200"], [peer, "150"], [transit, "100"]]}}
  - caption: The customer's route goes everywhere. Carrying traffic to a paying customer earns money.
    send:
      - {from: isp, to: transit, label: customer route, color: "#2b8a3e"}
      - {from: isp, to: peer, label: customer route, color: "#2b8a3e"}
  - caption: Peer and transit routes go down to the customer, who pays for a full view.
    send:
      - {from: isp, to: cust, label: "peer + transit routes", color: "#1c7ed6"}
  - caption: A transit route announced to the peer would be a valley, an RFC 7908 Type 3 leak. The peer's traffic would cross isp to reach the transit provider, and isp would pay for it. The export policy stops it.
    send: [{from: isp, to: peer, label: transit route, color: "#c92a2a", drop: "leak: not valley-free"}]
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

Everything above is configuration the operator writes by hand, and a forgotten export statement is
enough to leak. RFC 9234 moves the relationship into the protocol. Each side of an eBGP session
configures its **role**: Provider, Customer, Peer, or the route-server and route-server-client pair
used at Internet exchanges. The role travels in the BGP OPEN message as the BGP Role capability
(capability code 9, one byte). The two roles must be a valid pair: Provider with Customer, Peer
with Peer, or route server with its client. If they aren't, the router rejects the session with an
OPEN error, subcode 11, Role Mismatch (RFC 9234 §4.2).

With the roles known, RFC 9234 §5 adds an optional transitive attribute, **Only to Customer (OTC)**,
type code 35, holding an AS number. A route that crosses a session going "down" or sideways gets an
OTC naming the AS where that happened. A route that carries an OTC may afterwards be sent only to
customers. In FRR the role is
`neighbor PEER local-role <provider|customer|peer|rs-server|rs-client>`, and FRR applies the OTC
rules by itself once it is set.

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
   neighbour's AS number.

**On sending (egress):**

1. A route sent to a Customer, a Peer or (from a route server) a route-server client gets an OTC equal to
   the local AS number if it has none yet.
2. A route that already carries an OTC is never sent to a Provider, a Peer or a route server.

Rule 2 on receipt is why the value is an AS number and not just a flag: a peer may legitimately
send its own customers' routes, which it has just marked with its own AS on egress, but a route
marked by some other AS has been down or sideways once already. Because the attribute is
transitive, an AS several hops away can detect a leak made by a network that doesn't run RFC 9234
itself, provided some AS before the leak set the OTC.

**Strict mode.** For backward compatibility, a router that sends the Role capability and gets none
back SHOULD carry on and use its own configured role (RFC 9234 §4.2). In "strict mode" it
rejects the session instead with the same Role Mismatch error; FRR's form is
`neighbor PEER local-role ROLE strict-mode`.

</details>

## BGP Communities: tagging routes once at ingress

Writing prefix lists into every export policy on every border router does not scale: adding a
single customer would require touching dozens of export filters across the backbone. **BGP
communities** decouple classification from action.

Think of airport baggage tags: check-in prints one sticker noting where the bag came from, and
every sorting belt downstream reads only the sticker. In BGP, your border router stamps each
incoming route once with a community identifying its relationship (for example, `65001:100` for
customer, `65001:200` for peer, `65001:300` for transit). Every export policy then becomes two
lines: match `65001:100` and accept; reject everything else. Adding a hundred new customers
requires **zero** changes to your peer or transit export policies.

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
      - {from: peer, to: isp1, label: "peer route", color: "#1c7ed6"}
    ports: {isp1:cust: {text: "tag 65001:100", tone: ok}, isp1:peer: {text: "tag 65001:200", tone: info}}
  - caption: Both routes cross the AS over internal BGP (iBGP) with their tags. Communities are transitive, so nothing strips them on the way.
    send:
      - {from: isp1, to: isp2, label: "65001:100", color: "#2b8a3e"}
      - {from: isp1, to: isp2, label: "65001:200", color: "#1c7ed6", at: 0.3}
  - caption: isp2's export to transit has one rule, accept 65001:100. The customer route goes out; the peer route is rejected. isp2 never needed a list of customer prefixes.
    send:
      - {from: isp2, to: transit, label: "cust route", color: "#2b8a3e"}
      - {from: isp2, to: transit, label: "peer route", color: "#c92a2a", at: 0.3, drop: "no 65001:100"}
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

BGP has three community attributes on the wire, all **optional transitive** (so intermediate
routers forward them untouched):

| Kind | RFC & Attribute Type | Size | Format | Why it exists |
|---|---|---|---|---|
| **Standard** | RFC 1997, Type `8` | 32 bits (4 bytes) | `16-bit Autonomous System Number (ASN) : 16-bit value` (e.g. `65001:100`) | Original relationship tagging and well-known actions |
| **Extended** | RFC 4360, Type `16` | 64 bits (8 bytes) | `Type : Value` (e.g. `target:65001:10`) | Structured metadata such as Virtual Private Network (VPN) Route Targets and Link Bandwidth |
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
note: "Layout from RFC 4360 §2."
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

Standard 32-bit communities ran out of room once 4-byte ASNs (RFC 6793) arrived: a 32-bit ASN
alone fills the entire community, leaving no space for a value or target ASN. **Large Communities**
(RFC 8092, Attribute Type `32`) solved that cleanly with three 32-bit numbers, and **RFC 8195**
documents the common `Global-Administrator : Function : Parameter` convention (here, action and
target).

**Worked example:** Customer AS `65100` wants its ISP (AS `65001`) to advertise `198.51.100.0/24`
to peers, but **not** to transit provider AS `65300`. The customer attaches Large Community
`65001:1:65300` ("AS `65001`, action `1` = do not advertise, target AS `65300`"). On `isp`, an
export policy toward AS `65300` checks `65001:1:65300` **before** the general customer-accept rule
and rejects the prefix.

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
Measurement Conference 2018) showed that communities often travel many AS hops beyond the neighbor
they were meant for. So a distant party can trigger another provider's published actions
(blackholing, for example) through networks that don't strip them. RFC 7454 §11 recommends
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

```text
Update Message (2), length: 70
  AS Path (2), length: 6, Flags [TE]: 65100
  Large Community (32), length: 12, Flags [OT]:
    65001:1:65300
  Updated routes:
    198.51.100.0/24
Update Message (2), length: 62
  AS Path (2), length: 6, Flags [TE]: 65100
  Community (8), length: 4, Flags [OT]:  NO_EXPORT
    0x0000:  ffff ff01
  Updated routes:
    198.51.101.0/24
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
  different attribute set, so each signalled prefix travels in a message of its own.
- The third message is a route `cust` learned *from* `isp` and is offering back, with `isp`'s own
  path in it. `isp` discards it on arrival because its own AS number, 65001, is in the path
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

What the neighbours ended up with confirms the policies. `peer` received `198.51.100.0/24` with
`Community: 65001:100` and `Large Community: 65001:1:65300` still attached (`show bgp ipv4 unicast
198.51.100.0/24`), while `transit` never received it. Neither `peer` nor `transit` received
`198.51.101.0/24`: on `isp` it carries `Communities: 65001:100, no-export`, and `isp` acted on
`no-export` with no policy written for it.

### Well-known standard communities

RFC 1997 reserves the top of the 32-bit space (`0xFFFF0000`–`0xFFFFFFFF`) for **well-known
communities** that every compliant BGP router acts on automatically with zero custom export
policy:

| Name | Hex Value | Behaviour |
|---|---|---|
| `NO_EXPORT` | `0xFFFFFF01` | Do not advertise outside the local AS (still propagates over internal BGP (iBGP) inside the AS) |

| `NO_ADVERTISE` | `0xFFFFFF02` | Do not advertise to **any** BGP peer — neither eBGP nor iBGP |
| `NO_EXPORT_SUBCONFED` | `0xFFFFFF03` | Do not advertise outside a confederation sub-AS (or local AS) |
| `BLACKHOLE` (RFC 7999) | `0xFFFF029A` (`65535:666`) | Requests Remotely Triggered Blackhole (RTBH) discard during a Distributed Denial-of-Service (DDoS) attack (requires operator policy) |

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

```quiz
question: "A route arrives at isp1 tagged `NO_EXPORT`. Which of isp1's peers may receive it?"
choices:
  - text: "None at all"
    why: "That's `NO_ADVERTISE`. `NO_EXPORT` still allows iBGP peers inside the AS."
  - text: "Its iBGP peers in the same AS, but no eBGP peer"
    correct: true
    why: "`NO_EXPORT` means do not advertise outside the local AS, so it may cross the AS but stops at its edge."
  - text: "Only the eBGP peer it came from"
    why: "Routes are never sent back as an echo of themselves; and `NO_EXPORT` forbids every eBGP peer."
```

## Changing a policy on a running session

Editing a policy doesn't change any route by itself. Routes already in the Loc-RIB were judged by
the old policy, and BGP sends updates only when something changes. The router has to run the routes
through the new policy, and for an import policy that needs the routes the neighbour sent, as
received, before any policy touched them.

There are two ways to get them:

- **Soft reconfiguration inbound** keeps an unmodified copy of every route each neighbour sent, at
  the cost of the memory RFC 2918 §1 describes. The router re-runs the import policy over that
  copy.
- **Route refresh** (RFC 2918) keeps nothing extra. The router asks the neighbour to send its whole
  Adj-RIB-Out again with a `ROUTE-REFRESH` message, BGP message type 5. The message names one
  address family by its AFI and SAFI. A router may send one only if the neighbour advertised the
  Route Refresh capability (code 2, length 0) in its OPEN message (RFC 2918 §2, §4).

In FRR, `clear bgp ipv4 unicast PEER soft in` re-applies the import policy. `soft out` re-sends to a
neighbour through the export policy. Neither closes the session; FRR's command reference calls
them clearing the peer "using soft reconfiguration".

```figure
type: header
title: "ROUTE-REFRESH message body, asking for IPv4 unicast again"
note: "Layout from RFC 2918 §3. AFI 1 is IPv4 and SAFI 1 is unicast (RFC 9234 §5, RFC 4760 §6)."
fields:
  - {name: Address Family Identifier, short: AFI, bits: 16, value: 1, about: "1 is IPv4"}
  - {name: Reserved, short: Res., bits: 8, value: 0, about: "Sent as 0, ignored on receipt"}
  - {name: Subsequent Address Family Identifier, short: SAFI, bits: 8, value: 1, about: "1 is unicast"}
```

The export side needs no help from the neighbour. When a new export policy excludes a route that
was already sent, RFC 4271 §9.1.3 says the previously advertised route "MUST be withdrawn", so the
neighbour gets a withdrawal in an UPDATE. That is how a fixed export policy cleans up a leak: the
moment it is applied and the routes are re-evaluated, the leaked routes are withdrawn.

## What goes wrong and how you see it

- **Community spoofing on ingress:** Because communities are optional transitive, an external peer
  can pre-stamp your customer tag (`65001:100`) on a route it sends over a peering link, tricking
  your export policy into leaking it to transit. **Fix:** scrub all inbound communities matching
  your own ASN (`65001:*`) at every eBGP edge before stamping your own tags, preserving only
  explicitly documented customer-signaling codes.
- **Your own tags leak out.** The capture above shows it: `isp` sends `65001:100`, `65001:200` and
  `65001:300` to every neighbour, because nothing on `isp` removes them on export. `peer` and
  `cust` now know how `isp` classifies every route, and a neighbour that copies one of those tags
  onto its own routes is attempting exactly the spoofing in the first item. Strip your internal communities on
  eBGP egress as well as scrubbing them on ingress (RFC 7454 §11).
- **Overwriting instead of adding:** Attaching a community without the `additive` option wipes out
  existing communities (such as a customer's `no-export` or `65001:1:65300`), silently breaking
  signaling.
- **Wrong statement order in export policy:** Putting the general `accept 65001:100` statement
  *ahead* of `reject 65001:1:65300` matches the customer tag first and leaks the suppressed prefix.
  Every platform evaluates statements in a fixed order (sequence numbers on FRR, the statement
  order of the policy on SR Linux), so always check that the specific reject comes first.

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
      - {from: isp, to: transit, label: "peer route", color: "#c92a2a", at: 0.8, drop: "no 65001:100"}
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
- [L. Gao and J. Rexford, Stable Internet Routing Without Global Coordination, IEEE/ACM ToN 2001](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf): the stability conditions
- [FRR source, bgpd/bgp_regex.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_regex.c): what `_` matches
- [Cisco, Use Regular Expressions in BGP](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/13754-26.html): `_` in Cisco AS-path filters
- [SR Linux 25.10 YANG, srl_nokia-routing-policy.yang](https://github.com/nokia/srlinux-yang-models): `as-path-set` `regex-mode` (`asn` default, `character`)
- [F. Streibelt et al., BGP Communities: Even more Worms in the Routing Can, Internet Measurement Conference 2018](https://people.csail.mit.edu/gsmaragd/publications/IMC2018-Communities-attacks): community propagation and abuse
- [RFC 7454 §11](https://www.rfc-editor.org/rfc/rfc7454#section-11): community scrubbing
- [RFC 8326](https://www.rfc-editor.org/rfc/rfc8326) and [RFC 7611](https://www.rfc-editor.org/rfc/rfc7611): GRACEFUL_SHUTDOWN and ACCEPT_OWN
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997): COMMUNITIES attribute, type 8, optional transitive; reserved range and NO_EXPORT 0xFFFFFF01
- [RFC 4360](https://www.rfc-editor.org/rfc/rfc4360), [RFC 8092](https://www.rfc-editor.org/rfc/rfc8092) and [RFC 8195](https://www.rfc-editor.org/rfc/rfc8195): extended and large communities, and the large-community usage conventions
- [RFC 7999](https://www.rfc-editor.org/rfc/rfc7999): the BLACKHOLE community

- [RFC 4271 §4.3, §9.1.2](https://www.rfc-editor.org/rfc/rfc4271#section-4.3): attribute flags; AS loop detection on receipt
- Live output from `bgp-policy-communities-customer-signaling` (SR Linux 25.10.1 `isp`, FRR 10.4.1 neighbours): `tcpdump -vvv` of `cust`'s `UPDATE` messages on `cust:eth1`, `show bgp ipv4 unicast` on `cust`, `peer` and `transit`, and `isp`'s route detail for `198.51.101.0/24`
- [RFC 7908 §3](https://www.rfc-editor.org/rfc/rfc7908#section-3): route-leak types 1–6
- [RFC 4271 §3.2, §9.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.1): the three RIBs; the Decision Process phases, phase 1's one-route-at-a-time rule, and the withdrawal of routes an export policy now excludes (§9.1.3)
- [RFC 7454 §6.1.3, §8](https://www.rfc-editor.org/rfc/rfc7454#section-8): too-specific prefixes (/24, /48 by RIPE practice); maximum-prefix recommendations
- [RFC 4486 §3, §4](https://www.rfc-editor.org/rfc/rfc4486#section-4): Cease subcode 1, Maximum Number of Prefixes Reached
- [RFC 2918](https://www.rfc-editor.org/rfc/rfc2918): soft reconfiguration's cost, the Route Refresh capability (code 2) and the ROUTE-REFRESH message (type 5)
- [RFC 4760 §6](https://www.rfc-editor.org/rfc/rfc4760#section-6): SAFI 1, unicast
- [RFC 9234 §4, §5](https://www.rfc-editor.org/rfc/rfc9234#section-5): BGP roles and Only-to-Customer; role capability code 9 and values, Role Mismatch (OPEN error subcode 11), strict mode, the OTC attribute (type 35) and its ingress and egress rules
- [FRR 10.4, Route Maps](https://docs.frrouting.org/en/stable-10.4/routemap.html): permit and deny entries, `on-match next` and `goto`, `call`, the implicit deny at the end
- [FRR 10.4, Filtering](https://docs.frrouting.org/en/stable-10.4/filter.html): prefix-list `ge` and `le`, exact length without them
- [FRR 10.4, BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): `maximum-prefix` and `force`, `set community … additive`, `local-role` and `strict-mode`, `clear bgp … soft in|out`
