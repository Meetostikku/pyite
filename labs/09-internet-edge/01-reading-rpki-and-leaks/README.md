# Routing security: RPKI, route leaks and BGP roles

The Border Gateway Protocol (BGP) was designed in 1989 for a small community of networks that trusted
one another. It carries no built-in proof that an Autonomous System (AS) owns the Internet Protocol
(IP) prefixes it announces, nor that the path a route followed obeys anyone's business agreements.
This lesson explains the two main ways that missing trust breaks the Internet — **origin hijacks**
and **route leaks** — and the mechanisms modern edge routers use to stop them before you build them
in the labs that follow.

## Two different failures: hijacks versus leaks

When a bad route steals traffic, the first question is whether the **origin** (the last AS in the
AS path) is allowed to announce that prefix at all.

- An **origin hijack** is a false claim of ownership. AS 65004 announces `203.0.113.0/24`, which
  belongs to AS 65003. Sometimes it is a typo; sometimes it is deliberate theft. Either way, any
  router that prefers the shorter path or a more-specific prefix sends traffic to the wrong network.
- A **route leak** is a real route sent where it does not belong (Request for Comments (RFC) 7908).
  AS 65003 genuinely originated `203.0.113.0/24`, and its provider passed it down to a customer, AS
  65010. That customer then mistakenly announced it *back up* to a second provider. The origin is
  authentic, so ownership checks see nothing wrong.

Because these two failures break different assumptions, they need different defences. Resource
Public Key Infrastructure (RPKI) solves origin hijacks. BGP roles, the Only to Customer (OTC)
attribute, prefix filters and Autonomous System Provider Authorization (ASPA) solve route leaks.

## The RPKI trust chain: from registry to router

To prove who owns an IP prefix, the Internet uses a public key certificate hierarchy anchored at the
five **Regional Internet Registries (RIRs)** (one for each global region), defined in RFC 6480. Each
Regional Internet Registry (RIR) publishes a **Trust Anchor Locator (TAL)**: a small file containing its public key and the
address of its repository.

Think of the chain like a property deed system. The land registry (the RIR) holds the master book
and issues a signed deed (a resource certificate) to a bank for its address block. The bank then
signs a **Route Origin Authorization (ROA)** (RFC 9582): a small cryptographic object stating which
origin AS may announce which prefixes, and up to what maximum prefix length (`maxLength`).

```mermaid
flowchart TD
  R["RIR Trust Anchor<br/>(signed root certificate)"] --> CA["Address holder CA<br/>(resource certificate for 203.0.113.0/24)"]
  CA --> ROA["Signed ROA<br/>(prefix, maxLength, origin AS)"]
  ROA --> VAL["RPKI Validator<br/>(checks signatures & expiry)"]
  VAL --> VRP["VRP table<br/>(plain prefix, maxLength, ASN)"]
  VRP --> RTR["Edge router via RTR<br/>(TCP port 323)"]
```

Routers do not fetch certificates or verify signatures themselves. Cryptographic validation on
hundreds of thousands of objects belongs on a dedicated server called a **relying party** or
**validator** (such as Routinator or rpki-client). The validator downloads every RIR repository,
checks every certificate chain and signature, discards expired or revoked objects, and produces a
flat list of **Validated ROA Payloads (VRPs)** — plain records the router can look up quickly.

Each VRP is a plain triple:

| Field | Example | Meaning |
|---|---|---|
| Prefix | `203.0.113.0/24` | The IPv4 or IPv6 block covered by this authorisation |
| Maximum length | `24` | The longest prefix length allowed (must be ≥ prefix length) |
| Origin AS | `65003` | The AS permitted to originate matching routes (or `0` to forbid all) |

An **AS 0 ROA** is a special case (RFC 6483, RFC 9582): setting the origin AS to `0` (a reserved
number no real network can use) means "this address block must never be announced on the Internet."
Networks use AS 0 ROAs to protect unallocated or unused space from hijacks.

## Delivering VRPs: the RTR protocol

The validator, or a cache server fed by it, delivers VRPs to routers over the **RPKI-to-Router
(RTR)** protocol (RFC 8210). RTR runs over Transmission Control Protocol (TCP), with Internet
Assigned Numbers Authority (IANA) port 323 assigned, and is designed to be simple enough for any
router to run with minimal memory and Central Processing Unit (CPU) overhead.

Every RTR message is a **Protocol Data Unit (PDU)** with an 8-byte common header: a 1-byte protocol
version (`1` for RFC 8210, `2` for the draft adding ASPA), a 1-byte PDU type, a 2-byte Session ID
(or zero/flags), and a 4-byte total length.

```figure
type: header
title: RTR IPv4 Prefix PDU (RFC 8210 §5.6), one VRP from the cache
fields:
  - {name: Protocol Version, short: Ver, bits: 8, value: 1, about: "RTR version; 1 for RFC 8210"}
  - {name: PDU Type, short: Type, bits: 8, value: 4, about: "4 means IPv4 Prefix"}
  - {name: Zero, bits: 16, about: "Sent as zero"}
  - {name: Length, bits: 32, value: 20, about: "Whole PDU in bytes"}
  - {name: Reserved flags, short: Rsv, bits: 7, about: "Sent as zero"}
  - {name: Announce, short: A, bits: 1, highlight: true, about: "1 adds this VRP, 0 withdraws it"}
  - {name: Prefix Length, bits: 8, about: "Length of the ROA's prefix"}
  - {name: Max Length, bits: 8, highlight: true, about: "Longest announcement the ROA allows"}
  - {name: Zero, bits: 8, about: "Sent as zero"}
  - {name: IPv4 Prefix, bits: 32, about: "The address block the ROA covers"}
  - {name: Autonomous System Number, short: Origin AS, bits: 32, about: "The AS allowed to originate it"}
```

| PDU type | Name | Direction | Purpose |
|---|---|---|---|
| `0` | Serial Notify | cache → router | Tells the router a newer serial number is available |
| `1` | Serial Query | router → cache | Asks for changes since the router's last serial number |
| `2` | Reset Query | router → cache | Asks for the complete VRP table from scratch |
| `3` | Cache Response | cache → router | Opens a transfer and gives the cache's Session ID |
| `4` | IPv4 Prefix | cache → router | One IPv4 VRP, with a flags byte (`1` = announce, `0` = withdraw) |
| `6` | IPv6 Prefix | cache → router | One IPv6 VRP, with the same announce/withdraw flag |
| `7` | End of Data | cache → router | Marks the end of a transfer; carries the new serial and timers |
| `8` | Cache Reset | cache → router | Tells the router its serial is too old and it must send Reset Query |

When a router first connects, it sends a **Reset Query**. The cache answers with **Cache Response**,
streams every IPv4 and IPv6 Prefix PDU with the announce flag set, and closes the batch with **End
of Data** carrying the current **serial number** (say `0`) and three timers:

- **Refresh interval** (default 3,600 seconds / 1 hour, RFC 8210 §6): how often the router polls
  with a Serial Query if it has heard nothing.
- **Retry interval** (default 600 seconds / 10 minutes): how long the router waits before retrying
  after a failed query.
- **Expire interval** (default 7,200 seconds / 2 hours): how long the router keeps its cached VRPs
  if the cache stays unreachable. Once this expires, the router flushes the VRPs and every route
  reverts to NotFound so validation fails open rather than dropping the Internet.

```mermaid
sequenceDiagram
  participant R as Edge router
  participant C as RTR cache
  R->>C: Reset Query
  C->>R: Cache Response (Session ID)
  C->>R: IPv4 Prefix (announce 203.0.113.0/24-24 AS65003)
  C->>R: End of Data (serial 0, refresh/retry/expire)
  Note over C: New ROA published (serial 1)
  C->>R: Serial Notify (serial 1)
  R->>C: Serial Query (I have serial 0)
  C->>R: Cache Response
  C->>R: IPv4 Prefix (announce 198.51.100.0/24-24 AS65002)
  C->>R: End of Data (serial 1)
```

Later, when a new ROA is published or withdrawn, the cache increments its serial number and sends a
tiny **Serial Notify**. The router replies with a **Serial Query** naming its current serial, and
the cache sends only the delta — each added or withdrawn VRP — followed by **End of Data**. If the
cache restarts and generates a new Session ID, the router detects the mismatch and performs a full
Reset Query.

## Route Origin Validation (ROV) step by step

Once VRPs are loaded, the router runs **Route Origin Validation (ROV)** (RFC 6811 §2) on each BGP
route. It extracts two values from the route: the destination prefix and the **origin AS** (the
rightmost AS in the `AS_PATH`). Then it scans its VRP table in two steps:

1. **Find all covering VRPs.** A VRP *covers* a route if the VRP's prefix contains the route's
   prefix (its prefix length is less than or equal to the route's length, and all prefix bits match).
2. **Test whether any covering VRP matches.** A covering VRP *matches* if its origin AS equals the
   route's origin AS **and** the route's prefix length is less than or equal to the VRP's
   `maxLength`.

Those two questions produce three mutually exclusive states:

- **NotFound**: zero VRPs cover the route. Nobody has published a ROA for this address space.
- **Valid**: at least one covering VRP matches both origin AS and `maxLength`.
- **Invalid**: at least one VRP covers the route, but *none* of them matches (either the origin AS
  is wrong, or the prefix is longer than `maxLength`, or both).

### Worked example: three routes against one VRP

Suppose the router holds one VRP: `203.0.113.0/24`, `maxLength 24`, origin `AS 65003`.

| Received route | Covering VRP? | Origin matches? | Length ≤ 24? | ROV state |
|---|---|---|---|---|
| `203.0.113.0/24`, path `65002 65003` | Yes | Yes (`65003`) | Yes (`24 ≤ 24`) | **Valid** |
| `203.0.113.0/24`, path `65004` | Yes | No (`65004 ≠ 65003`) | Yes (`24 ≤ 24`) | **Invalid** |
| `203.0.113.0/25`, path `65003` | Yes (`/24` covers `/25`) | Yes (`65003`) | No (`25 > 24`) | **Invalid** |
| `198.51.101.0/24`, path `65002` | No | — | — | **NotFound** |

Notice the third row: even the legitimate owner AS 65003 is marked **Invalid** if it announces a
`/25` when its ROA says `maxLength 24`. That tight `maxLength` is deliberate (RFC 9319 §5). If an
operator lazily sets `maxLength 28` on a `/24` ROA while only announcing the `/24`, a hijacker who
forges AS 65003 at the end of a `/25` announcement would be marked **Valid** and win by longest
prefix match.

Validation itself only attaches a state label; it never drops routes on its own (RFC 8481 §5, "set
state, don't act"). Operator policy decides what to do with the label. The universal edge policy
today is **drop Invalid, accept Valid and NotFound**.

### What ROV cannot stop

ROV inspects only the rightmost AS in the path. Two attacks pass it with a **Valid** label:

- **Forged-origin hijack**: an attacker in AS 65004 prepends `65003` to the end of its own
  announcement, sending path `65004 65003`. The origin matches the ROA.
- **Route leak**: a genuine route with a genuine origin is re-advertised across a forbidden
  business boundary.

## Valley-free routing and RFC 7908 route leaks

Every external BGP session represents a business relationship: **customer** (pays you for transit),
**provider** (you pay them for transit), or **peer** (settlement-free exchange of each other's
customer cones). From these agreements comes the **Gao-Rexford valley-free rule**:

- Routes learned from a **customer** are advertised everywhere: to providers, peers and other
  customers.
- Routes learned from a **provider** or a **peer** are advertised **only to customers**, never to
  another provider or peer.

Picture a valid Internet path as a mountain: it climbs zero or more customer-to-provider hops,
optionally crosses at most one peer-to-peer link at the peak, and descends zero or more
provider-to-customer hops. It never dips into a valley (down to a customer, then back up to a
provider).

```mermaid
flowchart TD
  C1["Customer A"] -->|"up (to provider)"| P1["Provider 1"]
  P1 -->|"across (to peer)"| P2["Provider 2"]
  P2 -->|"down (to customer)"| C2["Customer B"]
  C2 -.->|"LEAK: back up!"| P3["Provider 3"]
```

RFC 7908 §3 classifies six types of route leak:

| Type | Pattern | Plain description |
|---|---|---|
| Type 1 | Provider → Customer → Provider | Hairpin turn: a multihomed customer passes one provider's routes to another |
| Type 2 | Peer → Customer → Peer | Lateral Internet Service Provider (ISP) leak |
| Type 3 | Provider → Customer → Peer | Transit routes leaked to a lateral peer |
| Type 4 | Peer → Customer → Provider | Peer routes leaked up to a transit provider |
| Type 5 | Re-origination | A network strips the original path and originates a provider's prefix as its own |
| Type 6 | Internal leak | Private or internal prefixes accidentally exported into public BGP |

Why is a Type 1 hairpin leak so destructive? Because every Internet Service Provider (ISP) sets a higher local preference on
routes learned from its **customers** (for example, 200) than on routes from peers (100) or
providers (50), so traffic prefers revenue-generating links. When a small customer leaks a full
table from Provider 2 to Provider 1, Provider 1's own customer-preference policy chooses the
customer's link over its direct backbone peerings, flooding the customer's small circuit.

## BGP roles and the Only to Customer (OTC) attribute

Classic leak defence relies on per-customer prefix filters built from **Internet Routing Registry
(IRR)** databases. Prefix filters work well, but they require constant maintenance and break when
IRR records go stale.

RFC 9234 adds a protocol-level defence in two parts: **BGP roles** negotiated at session start-up,
and the **Only to Customer (OTC)** path attribute carried on routes.

### Step 1: Role negotiation in the BGP Open message

During session setup, each router includes the **BGP Role Capability** (Capability Code `9`, length
`1` byte) in its `OPEN` message, declaring its own role (RFC 9234 §4):

| Value | Local role | Required remote role |
|---|---|---|
| `0` | Provider | Customer (`1`) |
| `1` | Customer | Provider (`0`) |
| `2` | Route Server (`rs`) | Route Server Client (`3`) |
| `3` | Route Server Client (`rs-client`) | Route Server (`2`) |
| `4` | Peer | Peer (`4`) |

If both sides send the capability and their roles do not match a valid pair (for example, both
claim to be Provider), the router sends a `NOTIFICATION` (OPEN Message Error, code `2`, subcode
`11`, Role Mismatch) and refuses the session. In non-strict mode, a router still peers with an
older neighbour that omits the capability.

### Step 2: Stamping and checking the OTC attribute

OTC is an **optional transitive** path attribute (type code `35`) carrying a single 4-byte AS
number. Because it is transitive (RFC 4271 §5), any router along the path that does not understand
OTC still passes it onward unchanged.

```figure
type: header
title: Only to Customer (OTC) path attribute (RFC 9234 §5; flags from RFC 4271 §4.3)
fields:
  - {name: Optional, short: O, bits: 1, value: 1, about: "Optional attribute: not every router must understand it"}
  - {name: Transitive, short: T, bits: 1, value: 1, about: "Passed on even by routers that don't understand it"}
  - {name: Partial, short: P, bits: 1, about: "Set when a router along the way didn't understand it"}
  - {name: Extended Length, short: E, bits: 1, value: 0, about: "0: the Length field is one byte"}
  - {name: Unused flags, short: Unused, bits: 4, about: "Sent as zero"}
  - {name: Attribute Type Code, short: Type, bits: 8, value: 35, about: "35 means OTC"}
  - {name: Length, bits: 8, value: 4, about: "Value length in bytes"}
  - {name: OTC AS Number, short: OTC AS, bits: 32, highlight: true, about: "The AS that first sent the route toward a customer, peer or rs-client"}
```

RFC 9234 §5 defines four simple rules for any router with a configured role:

1. **Ingress from a Customer or Route Server Client:** if the route already carries an OTC attribute, it was
   sent downhill earlier and is now climbing back up. **It is a route leak — drop it.**
2. **Ingress from a Peer:** if the route carries an OTC attribute whose AS number does *not* equal
   the peer's own AS, the peer is leaking a route it learned from another peer or provider. **Drop
   it.**
3. **Ingress from a Provider, Peer or Route Server:** if the route has *no* OTC attribute yet, attach OTC set
   to the neighbour's AS number. This ensures routes get stamped even when the upstream does not
   run RFC 9234.
4. **Egress to a Customer, Peer or Route Server Client:** if the route has *no* OTC attribute yet, attach OTC
   set to your own AS number.

The beauty of OTC is **incremental deployment**. If a customer runs older software with no role
support, it still forwards the transitive OTC attribute unchanged. As long as *any* provider or
peer upstream stamped the route — or the receiving provider configured roles — the leak is caught
at the receiving provider's border without touching the leaking customer's router.

## The seatbelt: maximum-prefix limits

OTC cannot catch an RFC 7908 Type 6 leak (a customer accidentally redistributing hundreds of its
own internal static routes into BGP), because those routes never travelled downhill and carry no
OTC stamp.

To protect your router's memory and the rest of the Internet from a sudden flood, edge routers set
a **maximum-prefix** cap on every customer and peer session. When the count of prefixes exceeds the
limit, the router tears down the session with a BGP `NOTIFICATION` message carrying error code `6`
(Cease) and subcode `1` (**Maximum Number of Prefixes Reached**, RFC 4486 §3).

A maximum-prefix limit is a blunt instrument: it protects your network at the cost of taking that
customer completely offline until the prefix count drops and either an operator or a restart timer
brings the session back. Setting a warning threshold (commonly 75%–80%) alerts operations before
normal growth trips the hard cap.

## What goes wrong and how you'd see it

- **Stale or unreachable RPKI cache:** when the RTR session drops, VRPs remain valid until the
  expire timer (default 2 hours) runs out. After that, the VRP table empties and all routes flip to
  NotFound, leaving the edge blind to hijacks while keeping legitimate traffic flowing.
- **Misconfigured ROA `maxLength`:** publishing a ROA for `/22` with `maxLength 22` when you
  actually announce four `/24`s marks your own prefixes **Invalid** across the Internet. Always
  match ROAs to the exact prefixes announced before tightening `maxLength`.
- **Role mismatch on `OPEN`:** configuring `provider` on one side and `peer` on the other in strict
  mode leaves the session stuck in `Idle` or `Active` with a `Role Mismatch` notification.
- **Tripped maximum-prefix cap:** the session drops to `Idle` with `Cease/Maximum Number of
  Prefixes Reached` recorded as the last reset reason, and even the customer's legitimate prefixes
  disappear until the flood stops.

## Check your understanding

1. A ROA covers `198.51.100.0/22` with `maxLength 23` and origin `AS 65020`. What ROV state does a
   route for `198.51.100.0/24` with origin `AS 65020` receive, and why?

   <details class="deeper"><summary>Answer</summary>

   **Invalid.** The VRP covers `198.51.100.0/24` and the origin AS matches, but the route's prefix
   length (`/24`) is longer than the ROA's `maxLength` (`23`).

   </details>

2. An RTR cache restarts and comes up with a new Session ID. Why can the router not simply send a
   Serial Query for its last serial number?

   <details class="deeper"><summary>Answer</summary>

   Serial numbers are only meaningful within a single Session ID. A new Session ID tells the router
   the cache's state may have been rebuilt from scratch, so it must send a Reset Query to fetch a
   fresh full table.

   </details>

3. A multihomed customer does not run RFC 9234 BGP roles. How does its provider still catch a Type
   1 route leak from that customer using OTC?

   <details class="deeper"><summary>Answer</summary>

   OTC is an optional transitive path attribute. An upstream provider or peer stamped the route
   with OTC when sending it downhill; the non-supporting customer forwarded the attribute unchanged;
   and the receiving provider, configured with local role `provider`, dropped the route because it
   arrived from a customer already carrying OTC.

   </details>

4. Why does a router need a maximum-prefix limit even when it already runs both RPKI ROV and BGP
   roles with OTC?

   <details class="deeper"><summary>Answer</summary>

   Neither ROV nor OTC stops a customer from leaking thousands of its own internal or unregistered
   prefixes (RFC 7908 Type 6): those routes have no ROAs (so they are NotFound) and no OTC stamp.
   Maximum-prefix caps the blast radius before the flood overwhelms the router or propagates.

   </details>

## Where you'll see this

- `inet-rpki-rov`: connect an edge router to an RTR cache, watch incremental updates, classify Valid
  / Invalid / NotFound routes, drop Invalids, and test the forged-origin bypass.
- `inet-route-leaks`: reproduce a Type 1 hairpin leak, stop it with RFC 9234 BGP roles and OTC, and
  trip a maximum-prefix limit with an internal static leak.
- `inet-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
- `inet-aspa`: close the forged-origin and unstamped-leak gaps that ROV and OTC leave behind.
