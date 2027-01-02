# Internet edge basics

## Introduction

**What the edge is.** The **edge** is where your network meets everyone else's: the border routers that run the Border
Gateway Protocol (BGP) with your upstream providers, your peers and your customers. Everything bad on
the Internet arrives there first. This module covers what an edge engineer does every day: keeping
false routes out, keeping your own sessions safe, steering traffic across two providers, and
fighting floods.

**The problem it has to solve.** BGP takes a neighbor's word. When a neighbor announces a prefix,
plain BGP has no way to check the claim, so a mistake or a lie in one network can pull other
networks' traffic to the wrong place. Most of this module is about the checks that were added
around BGP later, and about the floods and forged packets that also arrive at the border.

**Where it came from.** The first BGP specification, Request for Comments (RFC) 1105, came out in
June 1989, written by K. Lougheed of cisco Systems and Y. Rekhter of International Business Machines
(IBM) ([RFC 1105](https://www.rfc-editor.org/rfc/rfc1105.html)). Why is there no check? BGP was
among the protocols "designed before the Internet environment became perilous", and nothing inside
it guards against forged or altered routes ([RFC 4272](https://www.rfc-editor.org/rfc/rfc4272.html)). Most of the defenses in this module
were added later. The first section below shows what that gap cost in April 1997, when one
unfiltered session at AS 7007 pulled traffic for much of the Internet toward one router.

**Where it's used today.** Every network with its own Autonomous System (AS) number has an edge
like this: the CIDR Report counted 80,270 ASes in the routing system on 27 December 2026. The
defenses are in everyday use, too. On 1 May 2024, for the first time, a majority of IPv4 routes were
covered by Route Origin Authorizations (ROAs), the signed records route origin validation checks
([Madory and Snijders, 2024](https://blog.apnic.net/2024/05/08/rpki-rov-deployment-reaches-major-milestone/)),
and the Mutually Agreed Norms for Routing Security (MANRS) program asks Internet exchanges to filter
what their route servers accept with routing registry or Resource Public Key Infrastructure (RPKI)
data ([MANRS for IXPs](https://manrs.org/ixps/)).

**Where this lesson fits.** This is the first lesson of the Internet edge module: the ideas and words
the labs assume, with no commands. Each section below has a deep-dive reading and a lab:
`inet-reading-rpki-and-leaks` and `inet-rpki-rov` come next, and the list at the end names them all.

## Before you start

This lesson assumes the basics of BGP, which the BGP primer teaches:

- two neighboring routers open a BGP session and announce prefixes to each other over it;
- each route carries an AS path, the list of networks it has passed through, and a next hop;
- external BGP runs between networks, and internal BGP runs inside one.

It also assumes that you can read an IPv4 or IPv6 prefix such as a /24 or a /48.

## The problem: BGP believes what it's told

When a neighbor announces "I can reach 203.0.113.0/24", plain BGP has no way to check. It takes the
word of whoever sent it, applies your policy, and if the route looks best, uses it. That was manageable when
the Internet was small. Today the routing table holds some
80,000 Autonomous Systems (ASes): separate networks, each with its own AS number. At that size, one
mistake, or one liar, can pull other people's traffic to the wrong place.

Two kinds of false route matter most, and much of this module is about catching them:

- a **hijack**: someone announces addresses that aren't theirs;
- a **leak**: someone passes on a real route they had no business passing on.

The words upstream, provider, peer and customer name the business relationships between networks. The section on leaks explains why they matter.

```show
title: BGP takes a neighbor's word for it
text: Step through two announcements of the same prefix, one true and one false, reaching AS 65001.
simplifies: One router per AS and no filters at all, as plain BGP would behave.
stage:
  nodes:
    bank: {at: [40, 60], label: "AS 65003 (owner)"}
    liar: {at: [40, 240], label: "AS 65004"}
    t1: {at: [250, 60], label: "AS 65002"}
    r1: {at: [460, 150], label: "AS 65001"}
  links: [bank-t1, t1-r1, liar-r1]
tables:
  "r1: 203.0.113.0/24":
    columns: [via, AS_PATH, result]
    rows: []
simulate:
  - caption: The bank in AS 65003 announces its own 203.0.113.0/24. It reaches r1 through AS 65002 with a two-AS path.
    send:
      - {from: bank, to: t1, label: "UPDATE 203.0.113.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65003, NEXT_HOP: bank}, tag: [NLRI, AS_PATH]}
      - {from: t1, to: r1, label: "UPDATE 203.0.113.0/24", color: "#2b8a3e", at: 0.8, pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65002 65003, NEXT_HOP: t1}, tag: [NLRI, AS_PATH]}
    tables: {"r1: 203.0.113.0/24": {set: [[t1, "65002 65003", best]]}}
  - caption: AS 65004 announces the same prefix, which isn't its own. Nothing in BGP checks the claim, and its path is one AS long.
    send: [{from: liar, to: r1, label: "UPDATE 203.0.113.0/24", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004, NEXT_HOP: liar}, tag: [NLRI, AS_PATH]}]
    tables: {"r1: 203.0.113.0/24": {set: [[liar, "65004", "best: shorter"], [t1, "65002 65003", "lost: length"]]}}
  - caption: r1 now sends the bank's customers' traffic to AS 65004. That's an origin hijack, whether it was a typo or an attack.
    send: [{path: [r1, liar], label: "dst 203.0.113.10", color: "#e8590c"}]
```

<details class="deeper"><summary>Going deeper: why the false route wins</summary>

Two separate rules decide where a packet goes, and an attacker can use either.

**Longest prefix match comes first.** The forwarding table always uses the most specific route that
contains the destination. If 203.0.113.0/24 and 203.0.113.0/25 are both installed, a packet for
203.0.113.10 follows the /25, whatever its path. BGP never compares the two; they are different
prefixes. That's why hijacks with a more specific are the most effective.

**For the same prefix, BGP picks one best path.** The standard is RFC 4271
§9.1, and vendors add steps of their own. FRR's order, simplified, is: highest weight (local to the router), highest LOCAL_PREF, locally originated, shortest AS_PATH,
lowest origin code, lowest Multi-Exit Discriminator (MED), external over internal BGP, lowest
Interior Gateway Protocol (IGP) cost to the next hop, then tie-breakers such as the oldest route
and the lowest router ID. In the card above nothing differs until AS_PATH, so the one-AS path wins.

Most networks put customers on a higher LOCAL_PREF than peers or providers. A hijack or leak that
arrives over a customer session therefore beats a shorter path from a peer, before path length is
even looked at.

</details>

### April 1997: one router, most of the Internet

How bad can one mistake be? On 25 April 1997, at 11:30 in the morning Eastern time, the border
router of AS 7007, run by Management Analysis, Incorporated, received a full routing table,
about 23,000 routes, from a downstream Internet Service Provider (ISP). Nothing on that session filtered what the
customer could send. Its operator, Vincent Bono, explained afterwards that not having an inbound
filter was their error.

Then the router did something its operators still couldn't explain the next day. It broke the 23,000 routes into more
specific pieces and stripped their AS paths, so each one looked as if AS 7007 owned it, with the
shortest path possible. It announced them to its upstream, Sprint (AS 1790). Other ISPs began
calling: AS 7007 was announcing *their* addresses, more specific and with a better path than their
own. Routers that believed those routes sent that traffic toward AS 7007.

AS 7007 shut its sessions within the hour, but the false routes kept circulating through other
providers' tables, some until about 7 in the evening. The lesson is the one this module builds on:
**never take a neighbor's word unchecked; filter what every session may send you**. AS 7007's own
fix, in Bono's account, was a full filter on every peer. The prefix filters, limits and RPKI checks that
follow are that idea, made stronger.

```show
title: AS 7007, 25 April 1997
text: Step through one unfiltered session turning into a leak of the whole routing table.
simplifies: One router per network; the real leak reached many providers through Sprint and others. Times are Eastern, from AS 7007's own account.
stage:
  nodes:
    down: {at: [40, 220], label: downstream ISP}
    as7007: {at: [250, 220], label: AS 7007}
    sprint: {at: [460, 130], label: "Sprint AS 1790"}
    owner: {at: [250, 40], label: a prefix's real owner}
    world: {at: [680, 130], label: rest of the Internet}
  links: [down-as7007, as7007-sprint, owner-sprint, sprint-world]
tables:
  "rest of the Internet: owner's prefix":
    columns: [via, route, result]
    rows:
      - [owner, "real prefix, real path", best]
simulate:
  - caption: 11:30. The downstream ISP sends AS 7007 a full table, about 23,000 routes. No inbound filter stops them.
    send:
      - {path: [down, as7007], label: "~23,000 routes", color: "#e8590c"}
    ports: {as7007:down: {text: no inbound filter, tone: bad}}
  - caption: The router breaks the routes into more specific pieces and strips their AS paths. Every one now looks like AS 7007's own, with a one-AS path.
    send:
      - {path: [as7007, sprint, world], label: "more specifics, path 7007", color: "#c92a2a"}
    tables: {"rest of the Internet: owner's prefix": {set: [[AS 7007, "more specific, path 7007", "best: longer match"], [owner, "real prefix, real path", lost]]}}
  - caption: Traffic for the real owner's addresses now heads for AS 7007. Owners call in, seeing their own routes announced more specific and with a better path.
    send:
      - {path: [world, sprint, as7007], label: "traffic for owner", color: "#e8590c"}
  - caption: AS 7007 disconnects within the hour, but the routes keep circulating in other tables, some until about 7 p.m. Its fix, and the module's lesson, is a filter on every session.
    ports: {as7007:sprint: {text: disconnected, tone: muted}, sprint:world: {text: "routes linger until ~19:00", tone: warn}}
```

## Hijacks and RPKI

In an **origin hijack**, AS 65004 announces 203.0.113.0/24, which belongs to a bank in AS 65003.
Routers that hear the false route over a shorter path believe it, and the bank's customers end up at
an impostor's server. Often it's a typo, not malice; the effect is the same.

The fix is a signed register of who may announce what: the **Resource Public Key Infrastructure
(RPKI)**. Each **Regional Internet Registry (RIR)**, one of the five bodies that hand out addresses and
AS numbers, signs certificates for the address holders. The holder then signs a **Route Origin
Authorization (ROA)**: "203.0.113.0/24, up to /24, may be originated by AS 65003."

It's like a land registry: anyone can claim a house, but the registry says whose name is on the deed.

Why hang it on the registries? They already record who holds which addresses, so the designers made the
certificates follow that same hand-out, and the job became an extension of work the registries did
anyway ([RFC 6480 §1](https://www.rfc-editor.org/rfc/rfc6480.html#section-1)).

```mermaid
flowchart TD
  R["RIR: signs that the bank<br/>holds 203.0.113.0/24"] --> O["bank signs a ROA:<br/>AS 65003 may originate it"]
  O --> C["RPKI cache: fetches and<br/>checks every ROA"]
  C --> E["edge router: gets the<br/>list over RTR"]
```

Your router doesn't check signatures itself. A separate **RPKI cache** fetches and verifies all the
ROAs and hands the router a simple list over the **RPKI-to-Router (RTR)** protocol. Each entry in the list is a
**Validated ROA Payload (VRP)**: a prefix, a maximum length and an origin AS. The router then
does **Route Origin Validation (ROV)**: for each route, it compares the prefix and the last AS in the
AS path, the **origin**, against the list. The split is deliberate: RTR exists to move work off the
router and onto the cache ([RFC 8210 §5.3](https://www.rfc-editor.org/rfc/rfc8210.html#section-5.3)).

| Result | Meaning | Usual action |
|---|---|---|
| valid | a ROA matches prefix, length and origin | accept |
| invalid | a ROA covers the prefix but origin or length is wrong | drop |
| not found | no ROA covers the prefix | accept (many prefixes still have none) |

The hijack above comes out **invalid**, because the ROA names AS 65003, not 65004. The ROA's maximum
length matters too: if it says "up to /24", a hijacker's more specific /25 is invalid as well.

```show
title: Route Origin Validation sorts three routes
text: "edge (AS 65001) in a run of inet-rpki-rov checks the routes it hears against the VRP for 203.0.113.0/24, max length 24, origin AS 65003. The codes are the ones show bgp prints: V, I, N."
simplifies: "Three routes from two snapshots of show bgp (the /25 arrives in Task 3); next hops and the other routes are left out. In this run edge only labels them; dropping Invalid is a later step."
scene:
  type: table
  from: "inet-rpki-rov, FRR 10.4 show bgp ipv4 unicast and show rpki prefix-table on edge"
tables:
  "edge: VRP":
    columns: [prefix, max length, origin AS]
    rows:
      - ["203.0.113.0/24", "24", "65003"]
  "edge: show bgp":
    columns: [route, AS path, code]
    rows: []
simulate:
  - caption: "The cache has sent edge one VRP over RTR: 203.0.113.0/24, max length 24, AS 65003, the bank."
    mark: {"edge: VRP": {"203.0.113.0/24": info}}
  - caption: "The bank's /24 arrives through transit, AS path 65002 65003. The last AS, the origin, is 65003, and /24 is not longer than 24: V, valid."
    tables: {"edge: show bgp": {set: [["203.0.113.0/24 via transit", "65002 65003", "V"]]}}
    mark: {"edge: show bgp": {"203.0.113.0/24 via transit": ok}}
  - caption: "AS 65004 announces the same /24. A VRP covers it but names another origin: I, invalid."
    tables: {"edge: show bgp": {set: [["203.0.113.0/24 via 65004", "65004", "I"]]}}
    mark: {"edge: show bgp": {"203.0.113.0/24 via 65004": bad}}
  - caption: "AS 65004 tries a more specific /25 to win on longest match. It is longer than the max length 24, and the origin is wrong too: I, invalid."
    tables: {"edge: show bgp": {set: [["203.0.113.0/25 via 65004", "65004", "I"]]}}
    mark: {"edge: show bgp": {"203.0.113.0/25 via 65004": bad}}
```

```quiz
question: "A ROA says 203.0.113.0/24, max length /24, origin AS 65003. AS 65003 itself announces 203.0.113.0/25. What does ROV say?"
choices:
  - text: "Valid, because the origin is right"
    why: "Origin and length must both match. A /25 is longer than the ROA allows, even from the right AS."
  - text: "Invalid, because /25 is longer than the ROA's maximum length"
    correct: true
    why: "The max length stops anyone, owner included, announcing more specifics the ROA doesn't cover. The owner would need a ROA with max length /25."
  - text: "Not found, because no ROA names the /25 exactly"
    why: "Not found means no ROA covers the prefix at all. The /24 ROA covers the /25, so the result is valid or invalid, never not found."
```

```quiz
question: "Why do most networks accept routes whose ROV result is not found?"
choices:
  - text: "Many legitimate prefixes still have no ROA, so dropping them would cut off real networks"
    correct: true
    why: "ROV can only judge prefixes whose holders have signed ROAs. Unsigned isn't the same as false."
  - text: "Not found means the RPKI cache is down"
    why: "A cache outage is a different problem. Not found is a normal result for a prefix with no covering ROA."
  - text: "Not found routes are always valid in disguise"
    why: "ROV simply has no information about them; they could be right or wrong."
```

## Leaks, valley-free routing and BGP roles

Networks connect as **customer**, **peer** or **provider**. Money decides what flows where: you send
your customers everything, but routes from one peer or provider go only to your customers, never to
another peer or provider. Drawn as a hill, a good path goes up through providers, across at most
one peer link at the top, and down to customers: **valley-free**.

```mermaid
flowchart TD
  A["AS 65010<br/>customer"] -->|up| P["AS 65020<br/>provider"]
  P -->|across| Q["AS 65030<br/>peer"]
  Q -->|down| B["AS 65040<br/>customer"]
```

A **route leak** breaks that shape: a small customer with two providers passes routes from one
provider to the other. Suddenly a large provider sends a share of its traffic through a small office
link, which melts. ROV doesn't help here: the origin is genuine, only the path is wrong.

There are three defenses, from old to new:

- **Prefix filters.** Accept from each customer only a list of its own prefixes. The list is often
  built from the **Internet Routing Registry (IRR)**, a public database of who announces what.
- **Maximum-prefix limits.** Cap how many prefixes a session may bring. If a flood of routes arrives,
  the limit tears the session down.
- **BGP roles.** Both ends of a session declare which side is the customer and which is the
  provider. Routes sent down to a customer or across to a peer then carry an **Only to Customer
  (OTC)** attribute. A router that receives an OTC-marked route from a customer knows it's a leak.

Why add roles when filters exist? Filters and hand-made markings depend on one operator's configuration, and
nothing checks that the neighbor sees the relationship the same way. With roles, the two routers compare notes
as the session opens, so a mismatch shows up before any route is exchanged ([RFC 9234 §1](https://www.rfc-editor.org/rfc/rfc9234.html#section-1)).

```show
title: A customer leaks one provider's routes to the other
text: Step through a small multihomed customer passing routes the wrong way, and how BGP roles catch it.
simplifies: One router per AS; the providers' roles and OTC marking are shown as chips.
stage:
  nodes:
    p1: {at: [40, 40], label: "provider A"}
    p2: {at: [460, 40], label: "provider B"}
    cust: {at: [250, 230], label: "small customer"}
  links: [p1-cust, p2-cust]
simulate:
  - caption: Provider A sends its customer a full table, as it should. Going down to a customer, each route is marked OTC (Only to Customer).
    send: [{from: p1, to: cust, label: "full table + OTC", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: "198.51.100.0/24 …", AS_PATH: "A …", OTC: A}, tag: [OTC]}]
  - caption: By mistake the customer passes those routes up to provider B. Without roles, B sees an ordinary customer route, prefers it, and starts sending a share of its traffic down the customer's small link.
    send: [{from: cust, to: p2, label: "leaked routes", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: "198.51.100.0/24 …", AS_PATH: "cust A …", OTC: A}, tag: [OTC]}]
    ports: {cust:p2: {text: "link melts", tone: bad}}
  - caption: With BGP roles, B knows this session is a customer. A route arriving from a customer that already carries OTC must be a leak, so B drops it.
    ports: {p2:cust: {text: "role: customer", tone: ok}, cust:p2: null}
    send: [{from: cust, to: p2, label: "leaked routes", color: "#c92a2a", drop: "OTC from customer", pdu: {proto: BGP UPDATE, OTC: A}}]
```

```quiz
question: "A small customer leaks provider A's routes to provider B. Why doesn't ROV stop it?"
choices:
  - text: "The origins are genuine, so the routes are ROV valid; only the path is wrong"
    correct: true
    why: "ROV checks the prefix against the last AS in the path. This leak keeps the real origin and just sends the route somewhere it shouldn't go."
  - text: "ROV only works on IPv6"
    why: "ROV works on IPv4 and IPv6 alike."
  - text: "Provider B has no RPKI cache"
    why: "Even with a cache, a leaked route with its true origin validates fine."
```

```quiz
question: "With BGP roles configured, provider B receives a route from its customer that already carries the OTC attribute. What does B conclude?"
choices:
  - text: "The route went down to someone and is now coming back up: it's a leak, so drop it"
    correct: true
    why: "OTC is added on routes sent to customers or peers. A customer should never send it back up to a provider."
  - text: "The customer is announcing its own prefix"
    why: "A customer's own routes don't carry OTC; it's only set where a route is sent down or across."
  - text: "Nothing: OTC is informational only"
    why: "OTC is exactly what lets B detect the leak automatically."
```

**Autonomous System Provider Authorization (ASPA)** goes further. Each AS publishes, in the RPKI, the
list of its providers. A router can then check every hop of an AS path, not just the origin, and
spot a leak or a forged path anywhere along it. ASPA is new, so its lab may be partly simulated.

## Protecting the sessions themselves

A BGP session is a Transmission Control Protocol (TCP) connection to port 179, and anything that can
reach that port can try to disturb it. An edge router protects its sessions in layers:

- **Generalized TTL Security Mechanism (GTSM)**: the neighbor sends with a Time to Live (TTL) of
  255, and every router on the way takes one off. So a packet from a direct neighbor arrives with
  255, and Request for Comments (RFC) 5082 §2.2 accepts only 255. Anything lower came from further away and is dropped. An
  attacker across the Internet normally can't fake a packet that's taken no hops.
- **Authentication**: both ends share a key and sign each segment. The old way is TCP Message Digest
  5 (MD5). The newer **TCP Authentication Option (TCP-AO)** uses stronger algorithms, and lets you
  change keys without dropping the session.
- **Bogon and martian filters**: drop routes for addresses that should never appear on the
  Internet, such as 10.0.0.0/8, 192.168.0.0/16 or 0.0.0.0/8.
- **Control-plane protection**: only known neighbors may reach port 179 at all.

Why layers, and not just strong signatures? Cryptographic checks protect against many attacks, but computing a
digest costs processor time ([RFC 2385 §4.2](https://www.rfc-editor.org/rfc/rfc2385.html#section-4.2)), and many attacks that overload a router's processor can be stopped by a
simpler TTL check. GTSM works because the vast majority of peerings run between adjacent routers. Its authors
are clear that it doesn't replace
authentication ([RFC 5082 §1](https://www.rfc-editor.org/rfc/rfc5082.html#section-1)).

```show
title: GTSM drops a packet that came from far away
text: Step through r1 checking the TTL of packets aimed at its BGP port.
simplifies: The attacker is three routers away and fakes the neighbor's source address; authentication is left out.
stage:
  nodes:
    attacker: {at: [40, 40], kind: host}
    x1: {at: [180, 40]}
    x2: {at: [320, 40]}
    r2: {at: [180, 230], label: "neighbor AS 65002"}
    r1: {at: [460, 150], label: "AS 65001 edge"}
  links: [attacker-x1, x1-x2, x2-r1, r2-r1]
simulate:
  - caption: The real neighbor r2 sends its BGP packets with TTL 255. It's directly connected, so they arrive with 255 and r1 accepts them.
    send: [{from: r2, to: r1, label: "TCP :179 TTL 255", color: "#1c7ed6", pdu: {proto: TCP, Source: r2's address, Destination port: 179, TTL: 255}, tag: [TTL]}]
    ports: {r1:r2: {text: "GTSM: TTL 255", tone: ok}}
  - caption: An attacker far away forges a TCP reset with r2's address as source and TTL 255. Each router on the way takes one off, so it arrives with 253. r1 drops it before TCP ever sees it.
    send: [{path: [attacker, x1, x2, r1], label: "forged RST", color: "#c92a2a", drop: "TTL 253 < 255", pdu: {proto: TCP RST, Source: r2's address (forged), TTL at r1: 253}, tag: [TTL at r1]}]
```

```quiz
question: "With GTSM, why can't an attacker three hops away simply send its packets with TTL 255?"
choices:
  - text: "It can, but each router on the way subtracts one, so the packet arrives with at most 253"
    correct: true
    why: "TTL can only go down in transit. A sender further away can't normally deliver 255; a tunnel or a compromised router on the path is the exception."
  - text: "Routers refuse to forward packets with TTL 255"
    why: "Routers forward them normally; they just decrement the TTL at every hop."
  - text: "GTSM encrypts the session"
    why: "GTSM only checks TTL. Encryption or signing is the job of TCP-AO or MD5."
```

<details class="deeper"><summary>Going deeper: GTSM, MD5 and TCP-AO compared</summary>

The three protect against different attackers, so edges usually run GTSM plus one of the other two.

- **GTSM (RFC 5082)** needs no keys: the receiver drops anything with a TTL (IPv6: hop
  limit) below the minimum. It stops forged packets from far away, but not an
  attacker on the shared link itself, such as another member on an exchange switch.
- **TCP MD5 (RFC 2385)** adds a 16-byte digest of each segment and a shared password. It stops
  forged resets and injected data. But MD5 is weak, and it has no key identifier. RFC 5925 §1.3
  notes that a key change can lose segments in transit while the two ends switch over.
- **TCP-AO (RFC 5925, algorithms in RFC 5926)** uses HMAC-SHA-1-96 or AES-128-CMAC-96, derives a
  new key for each connection, and lets each segment name the key it was signed with (KeyID) and the
  key it would like back (RNextKeyID). Keys can be rolled while the session stays up.

Neither MD5 nor TCP-AO encrypts anything: the routes are still readable on the wire. They prove who
sent each segment and that nobody changed it.

</details>

## Watching BGP: BMP

To see what a router learned, you'd normally log in and look. With hundreds of routers and a million
routes each, that doesn't scale, and it hides what a peer sent before your filters threw it away.
The **BGP Monitoring Protocol (BMP)** has the router stream everything to a collector: every peer
going up or down, and every route both **before and after** your policy. It's a security camera
rather than a guard who walks round once an hour. Before BMP, the only way to get this
data was screen scraping: a script logging in and reading command output ([RFC 7854 §1](https://www.rfc-editor.org/rfc/rfc7854.html#section-1)).

```show
title: BMP streams what the router saw, before and after policy
text: Step through edge in inet-bmp-monitoring reporting one upstream's routes to the collector mon.
simplifies: One upstream and two of its five routes; the post-policy copies of the other routes and the TCP session are left out.
scene:
  type: ladder
  from: "inet-bmp-monitoring, nf-bmp log, rib and stats on mon (FRRouting 10.4.1 on edge)"
  parties: [{up1: "up1 (AS 65002)"}, {edge: "edge (AS 65001)"}, {mon: "mon (collector)"}]
simulate:
  - caption: edge's BGP session to up1 is up. edge tells the collector with a Peer Up message for 10.0.1.1, AS 65002.
    send: [{from: edge, to: mon, label: "session up: 10.0.1.1, AS65002 (Peer Up)", pdu: {proto: BMP Peer Up, Peer address: 10.0.1.1, Peer AS: "65002"}, tag: [Peer address, Peer AS]}]
  - caption: "up1 sends 10.99.0.0/16, private space. edge reports it to mon as received: a pre-policy Route Monitoring message."
    send:
      - {from: up1, to: edge, label: "new route 10.99.0.0/16 (UPDATE)", pdu: {proto: BGP UPDATE, NLRI: 10.99.0.0/16, AS_PATH: "65002"}, tag: [NLRI]}
      - {from: edge, to: mon, label: "seen +10.99.0.0/16 (pre-policy)", pdu: {proto: BMP Route Monitoring, Peer address: 10.0.1.1, View: pre-policy, NLRI: 10.99.0.0/16}, tag: [View, NLRI]}
  - caption: "edge's import filter drops private space, so the route never reaches its table. A login to edge would never show it; mon has it in its pre-policy view."
    mark: {edge: {text: "filter: dropped", tone: bad}, mon: "saw 10.99.0.0/16"}
  - caption: "up1's 198.51.100.0/24 passes the filter. edge reports it twice, pre-policy and post-policy, so mon sees both what arrived and what was kept."
    send:
      - {from: up1, to: edge, label: "new route 198.51.100.0/24 (UPDATE)", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65002"}, tag: [NLRI]}
      - {from: edge, to: mon, label: "seen +198.51.100.0/24 (pre-policy)", pdu: {proto: BMP Route Monitoring, Peer address: 10.0.1.1, View: pre-policy, NLRI: 198.51.100.0/24}, tag: [View]}
      - {from: edge, to: mon, label: "kept +198.51.100.0/24 (post-policy)", pdu: {proto: BMP Route Monitoring, Peer address: 10.0.1.1, View: post-policy, NLRI: 198.51.100.0/24}, tag: [View]}
    mark: {edge: {text: "filter: kept", tone: ok}}
  - caption: "Every 10 seconds a Statistics Report counts what edge refused. In this run, 10 messages from up1 rejected by inbound policy."
    send: [{from: edge, to: mon, label: "counters: 10 rejected by policy (Stats)", pdu: {proto: BMP Statistics Report, Peer address: 10.0.1.1, Policy rejects: "10"}, tag: [Policy rejects]}]
    mark: {mon: "pre 5 routes, post 1"}
```

```quiz
question: "Why can BMP show something that `show bgp` on the router can't?"
choices:
  - text: "BMP can stream routes before import policy, including ones the filters dropped"
    correct: true
    why: "Pre-policy monitoring shows exactly what a peer sent, which is what you need when a peer misbehaves."
  - text: "BMP sees traffic, not routes"
    why: "BMP carries BGP information: peer state, routes and statistics, not user traffic."
  - text: "BMP polls the router once an hour"
    why: "BMP is a push stream: the router sends changes as they happen."
```

## Two upstreams: multihoming and traffic engineering

Most edge networks buy transit from two providers, so one failure doesn't cut them off. That's
**multihoming**. With two ways out comes the question of which one to use: **traffic engineering**.
The two directions are very different.

**Outbound** (your traffic leaving) is your decision. LOCAL_PREF is a preference number your own
routers attach to each route; BGP compares it before the AS path length. Set a higher LOCAL_PREF on
routes from the provider you prefer, and every router in your network follows it.

That sharing is the reason LOCAL_PREF exists: an operator can override BGP's normal choice without setting the
same policy on every router ([RFC 4277 §8](https://www.rfc-editor.org/rfc/rfc4277.html#section-8)).

**Inbound** (traffic coming to you) is decided by everyone else's routers, so you can only *ask*:

| Tool | How it asks |
|---|---|
| AS path prepending | repeat your own AS number on one provider, so that path looks longer |
| Multi-Exit Discriminator (MED) | tell one provider which of your links to use; it may ignore it |
| more-specific prefixes | announce two /24s on one side and the /23 on both; the longest match wins |
| provider communities | tags on your routes that the provider acts on, such as "prepend twice towards Europe" |

A remote network that sets its own LOCAL_PREF looks at your prepends last, if at all. That's why the
module calls inbound a request, not a command.

The weakness is partly by design. The BGP working group made MED a "weak" metric, looked at late, so that a
neighbor couldn't push traffic onto you or pull it away against your own policy ([RFC 4277 §7.1](https://www.rfc-editor.org/rfc/rfc4277.html#section-7.1)).

More-specific prefixes are the strongest tool because they sidestep everyone's preferences. They also have a cost
that others pay: you gain, while every network that carries the full routing table has more routes to
hold ([RFC 4984 §3.1.3](https://www.rfc-editor.org/rfc/rfc4984.html#section-3.1.3)).

<details class="deeper"><summary>Going deeper: where provider communities came from</summary>

**Where provider communities came from.** In the 1990s, providers had to customize their configuration
for each customer that wanted a backup arrangement ([RFC 1998 §2](https://www.rfc-editor.org/rfc/rfc1998.html#section-2)). Published
communities replaced that work.

</details>

```show
title: Outbound you decide; inbound you can only ask
text: Step through a multihomed AS 65001 choosing its exit and asking for its way in.
simplifies: One router stands for each provider and for the rest of the Internet.
stage:
  nodes:
    r1: {at: [40, 150], label: "AS 65001"}
    isp1: {at: [250, 40], label: "provider 1"}
    isp2: {at: [250, 260], label: "provider 2"}
    net: {at: [460, 150], label: "rest of Internet"}
  links: [r1-isp1, r1-isp2, isp1-net, isp2-net]
simulate:
  - caption: Outbound. r1 sets LOCAL_PREF 200 on routes from provider 1, so all of AS 65001's outgoing traffic uses it. Nobody else is involved.
    ports: {r1:isp1: {text: "LP 200", tone: ok}, r1:isp2: {text: "LP 100", tone: muted}}
    send: [{path: [r1, isp1, net], label: outbound, color: "#e8590c"}]
  - caption: Inbound. r1 prepends its AS twice on announcements to provider 2, so that way in looks longer.
    send:
      - {from: r1, to: isp1, label: "path 65001", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65001}, tag: [AS_PATH]}
      - {from: r1, to: isp2, label: "path 65001 ×3", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65001 65001 65001}, tag: [AS_PATH]}
  - caption: Networks that tie on their own LOCAL_PREF pick the shorter path and come in through provider 1.
    send: [{path: [net, isp1, r1], label: inbound, color: "#c2255c"}]
  - caption: But a network whose policy prefers provider 2 still comes in that way. Prepending is a request, not a command.
    send: [{path: [net, isp2, r1], label: "inbound anyway", color: "#c2255c"}]
```

```quiz
question: "AS 65001 has two providers. Which direction of traffic can it control completely by itself?"
choices:
  - text: "Outbound: its own routers choose the exit with LOCAL_PREF"
    correct: true
    why: "Every router in AS 65001 follows its own LOCAL_PREF. Inbound depends on other networks' choices."
  - text: "Inbound: prepending forces other networks to use one provider"
    why: "Prepending only lengthens the path; any network whose LOCAL_PREF prefers the other provider ignores it."
  - text: "Both, by announcing more-specific prefixes"
    why: "More specifics are a strong hint for inbound, but they still depend on others accepting and using them, and add routes to everyone's table."
```

## Peering at an IXP

Paying a provider to reach a network in the same city wastes money. At an **Internet Exchange Point
(IXP)**, hundreds of networks plug into one shared switch and swap traffic directly, for free.

You could set up a separate BGP session with each member: that's **bilateral** peering. Many
networks instead peer with the IXP's **route server**. It collects everyone's routes and hands each
member the ones it's allowed. That's **multilateral** peering: one session instead of hundreds.

The reason is the work, not the hardware. Peering with everyone means contacting every member and configuring a
session with each, and the exchange's total grows with the square of its size ([RFC 7948 §2](https://www.rfc-editor.org/rfc/rfc7948.html#section-2)). The price is
that you depend on the route server to apply your policy for you.

The route server stays out of the AS path, so routes look as if they came straight from the member.
You tell it where to announce your routes with **large communities**, tags attached to the routes.

Staying invisible matters because changing a route's attributes could change which path a member picks, and so
override that member's own policy ([RFC 7947 §2.2](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2)). Large communities exist because the older kind has
only 16 bits for an AS number, and AS numbers now have 32 ([RFC 8092 §1](https://www.rfc-editor.org/rfc/rfc8092.html#section-1)).

```show
title: One session to the route server instead of many
text: Step through three members exchanging routes through an IXP route server.
simplifies: Three members instead of hundreds; the route server's filters are not shown.
stage:
  nodes:
    a: {at: [40, 40], label: "member AS 65010"}
    b: {at: [460, 40], label: "member AS 65020"}
    c: {at: [250, 260], label: "member AS 65030"}
    rs: {at: [250, 120], label: "route server", kind: switch}
  links: [a-rs, b-rs, c-rs]
simulate:
  - caption: Member AS 65010 sends its prefix to the route server once.
    send: [{from: a, to: rs, label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 65010, NEXT_HOP: a}, tag: [AS_PATH, NEXT_HOP]}]
  - caption: The route server passes it to every other member. It doesn't add its own AS, and it leaves the next hop as member a, so traffic goes member to member across the IXP switch.
    send:
      - {from: rs, to: b, label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 65010, NEXT_HOP: a}, tag: [AS_PATH, NEXT_HOP]}
      - {from: rs, to: c, label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 65010, NEXT_HOP: a}, tag: [AS_PATH, NEXT_HOP]}
```

```quiz
question: "Why does an IXP route server leave its own AS out of the AS path?"
choices:
  - text: "So routes look as if they came straight from the member, and the route server doesn't make paths longer or appear as a transit AS"
    correct: true
    why: "The route server only redistributes routes; it never carries traffic. Adding its AS would make IXP paths look worse and misleading."
  - text: "Route servers have no AS number"
    why: "They do have one, for their BGP sessions; they just don't insert it into the paths they pass on."
  - text: "Members would otherwise reject the routes as loops"
    why: "Members are in different ASes from the route server, so there would be no loop, just a longer, misleading path."
```

## Spoofing: BCP 38 and uRPF

Every packet carries a source address, and nothing in the Internet Protocol (IP) checks it. An
attacker can put *your* address as the source on packets to thousands of servers, such as Domain
Name System (DNS) servers. Their replies then all come to you: a **reflection attack**. The fix
belongs at the edge where the packets enter the Internet.

Why there? The provider that connects the attacker's network can see which prefixes that network legitimately
advertises, so it can reject sources outside them (the lesson's own reading of the RFC). Filtering there also makes an attack traceable, since the attacker is left
with only real source addresses. It does nothing against a flood sent from those ([RFC 2827 §1](https://www.rfc-editor.org/rfc/rfc2827.html#section-1)).

**Best Current Practice (BCP) 38** says: on each customer link, only accept packets whose source is
an address that customer owns. The router check that automates it is **unicast Reverse Path
Forwarding (uRPF)**. It asks the routing table: "would I send traffic *to* this source back out of
the interface it came in on?"

```show
title: A reflection attack, and BCP 38 at the customer edge
text: Step through a spoofed request bouncing off a server onto the victim.
simplifies: One server stands for the thousands an attacker would use; uRPF in strict mode on isp's customer port.
stage:
  nodes:
    bot: {at: [40, 150], kind: host, label: "customer host"}
    isp: {at: [200, 150], label: "isp edge"}
    srv: {at: [380, 40], kind: host, label: "DNS server"}
    victim: {at: [380, 260], kind: host, label: "victim 198.51.100.7"}
  links: [bot-isp, isp-srv, isp-victim]
simulate:
  - caption: Without source checks, a host on a customer link sends a small DNS query with the victim's address as its source.
    send: [{path: [bot, isp, srv], label: "query src 198.51.100.7", color: "#c92a2a", pdu: {proto: UDP DNS query, Source: 198.51.100.7 (forged), Destination port: 53, Size: 60 bytes}, tag: [Source]}]
  - caption: The server answers the address in the source field. A much larger reply lands on the victim, which never asked.
    send: [{path: [srv, isp, victim], label: "large reply", color: "#c2255c", pdu: {proto: UDP DNS reply, Destination: 198.51.100.7, Size: 3000 bytes}, tag: [Size]}]
  - caption: With BCP 38, isp checks every packet arriving on the customer port. Its route to 198.51.100.7 doesn't point back out of that port, so uRPF drops the spoofed query on entry.
    ports: {isp:bot: {text: "uRPF strict", tone: ok}}
    send: [{path: [bot, isp, srv], label: "query src 198.51.100.7", color: "#c92a2a", drop: "uRPF: wrong source"}]
```

| Mode | Accepts a packet if… | Catch |
|---|---|---|
| strict | the best route to the source points out of the arrival interface | breaks multihomed customers whose return path differs |
| loose | any route to the source exists | catches only unrouted sources |
| feasible-path | any route to the source, best or not, points out of the arrival interface | needs the customer's routes on that link |

```quiz
question: "A customer is multihomed: its traffic to you arrives on link A, but your best route back to it uses link B. Which uRPF mode drops its legitimate packets?"
choices:
  - text: "Strict"
    correct: true
    why: "Strict mode wants the best route to the source to point out of the arrival interface. Here it points out of B, so packets on A fail."
  - text: "Loose"
    why: "Loose only asks whether any route to the source exists, so it accepts them."
  - text: "Feasible-path"
    why: "Feasible-path accepts if any route to the source, best or not, points out of the arrival interface, which handles this case if the customer's routes are learned on A too."
```

## Floods: DDoS and blackholing

In a **Distributed Denial of Service (DDoS)** attack, thousands of machines send more traffic at one
address than its links can carry. Your filters can't help when the pipe from your provider is
already full; the traffic must be dropped *before* it reaches you.

With **Remotely Triggered Blackhole (RTBH)** routing you announce the attacked address, say
203.0.113.10/32, tagged with the BLACKHOLE community (65535:666). Your providers then drop all
traffic to it at their edge. The victim address goes offline, but everything else stays up: sacrifice
one house to save the street. FlowSpec (flow specification) refines this: it sends finer rules over
BGP, such as "drop User Datagram Protocol (UDP) from port 123 to this address".

Why use a route for this, rather than a filter? Most routers can hold far more routes than filter entries, and
forward faster than they filter, so a "discard" route scales where a filter list doesn't ([RFC 5635 §1](https://www.rfc-editor.org/rfc/rfc5635.html#section-1)). One
shared community value helps too: before it, each provider had its own trigger, which was error-prone for
operators ([RFC 7999 §1](https://www.rfc-editor.org/rfc/rfc7999.html#section-1)).

```show
title: Remotely triggered blackhole
text: Step through AS 65001 asking its provider to drop traffic for one attacked address.
simplifies: One provider router and one attack source; the provider's policy honors BLACKHOLE from this customer for its own addresses only.
stage:
  nodes:
    botnet: {at: [40, 150], kind: host, label: botnet}
    prov: {at: [220, 150], label: provider edge}
    r1: {at: [400, 150], label: "AS 65001"}
    web: {at: [520, 60], kind: host, label: "203.0.113.10"}
    mail: {at: [520, 240], kind: host, label: "203.0.113.20"}
  links: [botnet-prov, {prov-r1: full}, r1-web, r1-mail]
simulate:
  - caption: A flood aimed at 203.0.113.10 fills the link between the provider and AS 65001. The mail server's traffic can't get through either.
    send:
      - {path: [botnet, prov, r1, web], label: flood, color: "#c92a2a"}
      - {path: [botnet, prov, r1, mail], label: "mail traffic", color: "#e8590c", drop: "link full"}
    ports: {r1:prov: {text: "100% full", tone: bad}}
  - caption: r1 announces 203.0.113.10/32 tagged with BLACKHOLE, 65535:666.
    send: [{from: r1, to: prov, label: "UPDATE /32 BLACKHOLE", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.10/32, Community: "65535:666 (BLACKHOLE)", AS_PATH: 65001}, tag: [NLRI, Community]}]
  - caption: The provider drops everything for 203.0.113.10 at its own edge. The flood never reaches AS 65001's link, and the mail server works again. The attacked address is offline, the rest of the street is saved.
    ports: {r1:prov: {text: ok, tone: ok}}
    send:
      - {path: [botnet, prov, r1], label: flood, color: "#c92a2a", drop: "blackholed"}
      - {path: [botnet, prov, r1, mail], label: "mail traffic", color: "#e8590c", at: 0.5}
```

```quiz
question: "Why does RTBH ask the provider to drop the traffic instead of filtering it on AS 65001's own router?"
choices:
  - text: "The link from the provider is already full; dropping on your own router is too late"
    correct: true
    why: "Filtering after the bottleneck saves nothing. The traffic must be dropped before it reaches your link."
  - text: "Your router can't filter by destination address"
    why: "It can; the problem is where the congestion is, not what the router can match."
  - text: "Blackholing keeps the attacked server online"
    why: "It does the opposite: the attacked address goes offline so everything else stays up."
```

<details class="deeper"><summary>Going deeper: the BLACKHOLE community and source-based RTBH</summary>

RFC 7999 defines BLACKHOLE as 65535:666 (0xFFFF029A). A provider only honors it on routes it has
agreed to accept: normally /32 for IPv4 or /128 for IPv6, and only inside space the customer is
authorized to announce (RFC 7999 §3.3). Routes that long are usually filtered on the Internet, so
honoring them is a deliberate exception. The RFC also says the
blackholed route should carry NO_EXPORT or NO_ADVERTISE, so it never spreads beyond the provider.

Inside the provider, the trick is a static route that sends a reserved next hop (for example
192.0.2.1) to the null interface, which discards everything sent to it. The provider's policy sets the next hop of every BLACKHOLE route
to that address, and every edge router drops the traffic (RFC 5635 §3).

**Source-based RTBH** (RFC 5635) points the same null route at the attackers' *source* addresses
instead, and turns on loose uRPF at the edge. Packets whose source resolves to the null route fail
the check and are dropped (RFC 5635 §4). The victim stays online. Each attacking source needs its
own route, so it suits an attack from a limited set of sources, not one spread across millions.

</details>

## The IPv6 edge

The same ideas apply to IPv6 with different numbers. Edge filters normally accept nothing longer than a
/48 from the Internet, where IPv4 stops at a /24. These limits are community practice, and RFC 7454 notes they may change
([RFC 7454 §6.1.3](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.3)).

IPv6 has its own bogon list (for example the documentation block 2001:db8::/32). And IPv6 doesn't need Network Address
Translation (NAT), so there's usually no NAT to hide behind: a multihomed IPv6 site announces the same provider-independent
prefix (one that belongs to the site, not to a provider) to both upstreams, so the filters and ROAs have to be right for both.

<details class="deeper"><summary>Going deeper: the /48 as a site size</summary>

**The /48 as a site size.** A /48 is also the size the Internet Engineering Task Force (IETF) once recommended
for most sites; since 2011 it no longer recommends one size for all ([RFC 6177](https://www.rfc-editor.org/rfc/rfc6177.html)).

</details>

```show
title: The IPv6 edge filter
text: Step through r1's import filter checking three IPv6 announcements from an upstream.
simplifies: One upstream and one filter rule set; real bogon lists are longer.
stage:
  nodes:
    up: {at: [40, 150], label: upstream}
    r1: {at: [250, 150], label: "AS 65001 edge"}
    lan: {at: [460, 150], kind: host, label: "site /48"}
  links: [up-r1, r1-lan]
tables:
  "r1: IPv6 routes":
    columns: [prefix, result]
    rows: []
simulate:
  - caption: A /48 is the longest IPv6 prefix most networks accept, so the filter lets it in.
    send: [{from: up, to: r1, label: "a /48", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: "2400:cb00::/48", AS_PATH: 65002 65010}, tag: [NLRI]}]
    tables: {"r1: IPv6 routes": {set: [["2400:cb00::/48", accepted]]}}
  - caption: A /64 is one subnet, far too small to route across the Internet. Longer than /48, so it is dropped.
    send: [{from: up, to: r1, label: "a /64", color: "#c92a2a", drop: "longer than /48", pdu: {proto: BGP UPDATE, NLRI: "2400:cb00:0:1::/64", AS_PATH: 65002 65010}, tag: [NLRI]}]
  - caption: "2001:db8::/32 is the documentation block, a bogon: it should never appear on the Internet, whatever its length."
    send: [{from: up, to: r1, label: "2001:db8::/32", color: "#c92a2a", drop: "bogon", pdu: {proto: BGP UPDATE, NLRI: "2001:db8::/32", AS_PATH: 65002 64999}, tag: [NLRI]}]
```

```quiz
question: "An edge filter on IPv6 Internet routes accepts prefixes up to /48. Why /48 and not /64?"
choices:
  - text: "By common practice, networks neither announce nor accept IPv6 prefixes longer than /48"
    correct: true
    why: "It's the IPv6 counterpart of IPv4's /24 limit. Both are operators' habits, not protocol rules, and they may change (RFC 7454 section 6.1.3)."
  - text: "IPv6 routers can't store /64 routes"
    why: "They can. The limit is an agreed policy, not a technical limit."
  - text: "/64 prefixes are bogons"
    why: "Bogons are addresses that should never appear, such as 2001:db8::/32. A /64 is a normal subnet, just too small to route globally."
```

## Seen in a running lab

In `inet-rpki-rov`, the impostor `rogue` (AS 65004) announces the bank's `203.0.113.0/24`. Once Task 1
connects `edge` (FRR) to an RPKI cache, every route gets a validation result in the first column:

```text
edge# show bgp ipv4 unicast
...
RPKI validation codes: V valid, I invalid, N Not found

     Network          Next Hop            Metric LocPrf Weight Path
N*>  192.168.1.0/24   0.0.0.0                  0         32768 i
V*>  198.51.100.0/24  10.0.1.1                 0             0 65002 i
N*>  198.51.101.0/24  10.0.1.1                 0             0 65002 i
I*>  203.0.113.0/24   10.0.3.1                 0             0 65004 i
V*                    10.0.1.1                               0 65002 65003 i

Displayed 4 routes and 5 total paths
```

`203.0.113.0/24` has two paths. The real one ends in the bank's AS 65003 and is `V` (valid): a ROA
says 65003 may originate it. The hijack ends in 65004 and is `I` (invalid). Prefixes no ROA covers are
`N` (not found). Look at the `>`: the invalid path is still the best, because its AS path is shorter.
Validation only labels routes; until a policy drops the invalid ones (the lab's Task 2), traffic for
the bank still goes to `rogue`.

## Summary

- BGP has no built-in check on what a neighbor announces, so an edge router has to filter what every session may send it.
- A hijack announces addresses that belong to someone else. A leak passes on a real route to a neighbor that should never have received it.
- RPKI lets an address holder sign which AS may originate a prefix. Route Origin Validation then marks each route valid, invalid or not found, and the usual action is to drop invalid routes.
- Origin validation can't see a leak, because the origin is genuine. Prefix filters, maximum-prefix limits, BGP roles and ASPA cover that gap.
- A BGP session is protected in layers: GTSM, authentication with MD5 or TCP-AO, and control-plane protection. BMP shows what each peer sent, before and after your policy.
- You control outbound traffic yourself with LOCAL_PREF. Inbound traffic is decided by other networks, so prepending, MED and communities are only requests.
- Source checks belong where packets enter the Internet. Strict uRPF breaks some multihomed customers, while loose uRPF catches only unrouted sources.
- Against a flood that fills your link, the traffic must be dropped before it reaches you. Blackholing sacrifices the attacked address to save the rest.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Origin hijack | An AS announces a prefix that belongs to someone else | Hijacks and RPKI |
| Route Origin Authorization (ROA) | A signed statement of which AS may originate a prefix, and up to what length | Hijacks and RPKI |
| Route Origin Validation (ROV) | The router's comparison of a route's prefix and origin AS with the validated list | Hijacks and RPKI |
| Valley-free | The normal shape of a path: up through providers, across at most one peer link, then down to customers | Leaks, valley-free routing and BGP roles |
| Route leak | A route passed on in a way that breaks the valley-free shape | Leaks, valley-free routing and BGP roles |
| Only to Customer (OTC) | A mark on routes sent down to a customer or across to a peer; seeing it come back up reveals a leak | Leaks, valley-free routing and BGP roles |
| Generalized TTL Security Mechanism (GTSM) | Accepting only packets that arrive with a TTL of 255, which a distant sender normally can't achieve | Protecting the sessions themselves |
| BGP Monitoring Protocol (BMP) | A stream from a router to a collector of peer changes and routes, before and after policy | Watching BGP: BMP |
| Multihoming | Buying transit from two providers, so that one failure doesn't cut you off | Two upstreams: multihoming and traffic engineering |
| Route server | An exchange's BGP speaker that collects every member's routes and hands them on, without carrying traffic | Peering at an IXP |
| Unicast Reverse Path Forwarding (uRPF) | A check that the routing table would send traffic to a packet's source back out of the interface it came in on | Spoofing: BCP 38 and uRPF |
| Remotely Triggered Blackhole (RTBH) | Announcing an attacked address with a tag that asks the provider to drop all traffic to it | Floods: DDoS and blackholing |

## Check your understanding

1. A ROA says "198.51.100.0/22, up to /22, AS 65020". A route arrives for 198.51.100.0/24 with origin
   AS 65020. Valid, invalid or not found?

   <details class="deeper"><summary>Answer</summary>

   Invalid. The ROA covers the prefix and the origin matches, but the /24 is longer than the maximum
   length /22 allows.

   </details>

2. Why doesn't ROV stop a route leak?

   <details class="deeper"><summary>Answer</summary>

   In a leak the origin is genuine, so ROV says valid. The fault is in the middle of the path, which
   ROV doesn't look at. OTC and ASPA look at the path.

   </details>

3. You prepend your AS three times towards provider A, but most traffic still comes in through A.
   Name one reason.

   <details class="deeper"><summary>Answer</summary>

   Some remote networks, or A itself, prefer the route with LOCAL_PREF, which is compared before the
   AS path length. Prepending only asks.

   </details>

4. A customer is multihomed to you and to another provider, and sometimes sends traffic out through
   you that will return through the other provider. Which uRPF mode drops it?

   <details class="deeper"><summary>Answer</summary>

   Strict mode: your best route to the customer's source may point at the other provider, not at the
   customer's link with you. Feasible-path mode accepts it.

   </details>

## Where you'll see this

- `inet-reading-rpki-and-leaks`: deep dive on RPKI, RTR, ROV, route leaks and BGP roles.
- `inet-rpki-rov`: hijacks, ROAs, the RTR cache and valid, invalid and not found.
- `inet-route-leaks`: valley-free routing, leaks, BGP roles and OTC.
- `inet-session-hardening`: GTSM, TCP-AO and bogon filters.
- `inet-bmp-monitoring`: BMP and routes before and after policy.
- `inet-reading-multihoming-and-peering`: deep dive on multihoming, communities, IXPs and route servers.
- `inet-multihoming-te`: outbound with LOCAL_PREF, inbound with prepends, MED and more-specifics.
- `inet-ixp-route-servers`: IXPs and route servers.
- `inet-reading-spoofing-and-ddos`: deep dive on source spoofing, BCP 38, uRPF, RTBH and FlowSpec.
- `inet-anti-spoofing`: BCP 38 and the uRPF modes.
- `inet-ddos-rtbh`: DDoS and blackholing.
- `inet-ipv6-edge`, `inet-aspa` and `inet-troubleshooting-2`: the IPv6 edge, ASPA, and faults from all of the above.

## Reference

- Vincent J. Bono (AS 7007), ["7007 Explanation and Apology"](https://lists.nanog.org/archives/list/test@lists.nanog.org/thread/V4BT7NISHJSXVHZ2EZ3Q3GQRZ3WZDJRM/), NANOG mailing list, April 1997: the 25 April 1997 timeline, the 23,000-route view from a downstream ISP, no inbound filter, de-aggregation and stripped AS paths, routes lingering until about 7 p.m., filters on all peers (April 1997: one router, most of the Internet)
- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): BGP's decision process
- [CIDR Report](https://www.cidr-report.org/as2.0/): number of ASes in the routing system (80,270 on 27 December 2026) (The problem, Introduction)
- [FRR BGP documentation: route selection](https://docs.frrouting.org/en/latest/bgp.html#route-selection): FRR's best-path order
- [RFC 6811](https://www.rfc-editor.org/rfc/rfc6811.html) and [RFC 9582](https://www.rfc-editor.org/rfc/rfc9582.html): ROV and ROAs
- [RFC 9234](https://www.rfc-editor.org/rfc/rfc9234.html): BGP roles and OTC
- [RFC 5082 §2.2, §5.3](https://www.rfc-editor.org/rfc/rfc5082.html#section-2.2): the GTSM receive check; no protection from devices on the same link
- [RFC 2385 §4.2](https://www.rfc-editor.org/rfc/rfc2385.html#section-4.2), [RFC 5925 §1.3, §3](https://www.rfc-editor.org/rfc/rfc5925.html), [RFC 5926](https://www.rfc-editor.org/rfc/rfc5926.html): TCP MD5, its key-change problem, and TCP-AO
- [RFC 7854](https://www.rfc-editor.org/rfc/rfc7854.html): BMP
- [RFC 7999 §3](https://www.rfc-editor.org/rfc/rfc7999.html#section-3): the BLACKHOLE community, local scope, accepting blackholed prefixes
- [RFC 5635 §3, §4](https://www.rfc-editor.org/rfc/rfc5635.html): destination RTBH with a discard next hop (example 192.0.2.1), source-based RTBH with uRPF
- [BCP 38 (RFC 2827)](https://www.rfc-editor.org/rfc/rfc2827.html) and [RFC 3704](https://www.rfc-editor.org/rfc/rfc3704.html): ingress filtering and the uRPF modes
- [RFC 1105](https://www.rfc-editor.org/rfc/rfc1105.html): the first BGP specification, June 1989, by K. Lougheed and Y. Rekhter (Introduction)
- [Madory and Snijders, 2024](https://blog.apnic.net/2024/05/08/rpki-rov-deployment-reaches-major-milestone/), APNIC Blog: a majority of IPv4 routes covered by ROAs on 1 May 2024 (Introduction)
- [MANRS for IXPs, Action 1](https://manrs.org/ixps/): route server filtering with IRR and/or RPKI data (Introduction)
- [RFC 4272](https://www.rfc-editor.org/rfc/rfc4272.html), abstract: BGP designed with little consideration for protecting the information it carries (Introduction)
- [RFC 6480 §1](https://www.rfc-editor.org/rfc/rfc6480.html#section-1): the RPKI follows the existing address and AS number allocation structure (Hijacks and RPKI)
- [RFC 8210 §5.3](https://www.rfc-editor.org/rfc/rfc8210.html#section-5.3): the RPKI-to-Router protocol offloads work from the router to the cache (Hijacks and RPKI)
- [RFC 9234 §1](https://www.rfc-editor.org/rfc/rfc9234.html#section-1): why roles are agreed in the OPEN message (Leaks)
- [RFC 5082 §1](https://www.rfc-editor.org/rfc/rfc5082.html#section-1): GTSM's purpose, processor-overload attacks, and its limits (Protecting the sessions)
- [RFC 7854 §1](https://www.rfc-editor.org/rfc/rfc7854.html#section-1): monitoring by screen scraping before BMP (Watching BGP)
- [RFC 4277 §7.1, §8](https://www.rfc-editor.org/rfc/rfc4277.html#section-7.1): why MED is a weak metric and why LOCAL_PREF was added (Two upstreams)
- [RFC 1998 §2](https://www.rfc-editor.org/rfc/rfc1998.html#section-2): per-customer LOCAL_PREF configuration and its drawbacks (Going deeper: where provider communities came from)
- [RFC 4984 §3.1.3](https://www.rfc-editor.org/rfc/rfc4984.html#section-3.1.3): traffic engineering with more-specifics raises the cost for the whole routing system (Two upstreams)
- [RFC 7947 §2.2](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2) and [RFC 7948 §2](https://www.rfc-editor.org/rfc/rfc7948.html#section-2): why route servers are transparent, and the cost of bilateral peering (Peering at an IXP)
- [RFC 8092 §1](https://www.rfc-editor.org/rfc/rfc8092.html#section-1): why large communities were needed (Peering at an IXP)
- [RFC 2827 §1](https://www.rfc-editor.org/rfc/rfc2827.html#section-1): what ingress filtering stops, what it doesn't, and traceability (Spoofing)
- [RFC 5635 §1](https://www.rfc-editor.org/rfc/rfc5635.html#section-1) and [RFC 7999 §1](https://www.rfc-editor.org/rfc/rfc7999.html#section-1): why blackholing uses routes, and why one shared community (Floods)
- [RFC 7454 §6.1.3](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.3) and [RFC 6177](https://www.rfc-editor.org/rfc/rfc6177.html), abstract: the usual /24 and /48 limits (The IPv6 edge), and the end of the single /48 recommendation (Going deeper: the /48 as a site size)
