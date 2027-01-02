# Routing security: RPKI, route leaks and BGP roles

## Introduction

**What goes wrong.** The Border Gateway Protocol (BGP) was designed in 1989 for a small community of networks that trusted
one another. It has no built-in proof of two things. First, that an Autonomous System (AS) owns the
Internet Protocol (IP) prefixes it announces. Second, that the path a route took obeys anyone's
business agreements.

A later security review lists both among BGP's three fundamental vulnerabilities. Nothing in BGP
validates an AS's authority to announce a prefix, and nothing ensures that the path attributes it sends
are authentic (Request for Comments (RFC) 4272, [§3](https://www.rfc-editor.org/rfc/rfc4272.html#section-3)).
This lesson follows those two gaps in that order.

Missing trust breaks the Internet in two main ways: **origin hijacks** and **route leaks**. This
lesson explains both, and the defenses modern edge routers use against them. The labs that follow
build each defense.

**Where it came from.** `inet-primer` told how BGP came to trust its neighbors and what that cost
in 1997; this lesson picks up with the defenses. The signed register of address holders came first.
M. Lepinski and S. Kent of BBN Technologies wrote the architecture of the Resource Public Key
Infrastructure (RPKI) ([RFC 6480](https://www.rfc-editor.org/rfc/rfc6480.html)), published in 2012.
R. Bush and R. Austein wrote the RPKI-to-Router (RTR) protocol that carries its results to routers.

**Where this lesson fits.** This is the deep-dive reading for the routing-security half of the
Internet edge module, right after `inet-primer`. The labs that build each defense follow it:
`inet-rpki-rov` for origin validation, `inet-route-leaks` for BGP roles and the Only to Customer (OTC) attribute, and later
`inet-aspa` for provider records.

## Before you start

This reading assumes the readings of the BGP module on sessions, best path and policy. You should know:

- how two BGP routers open a session with OPEN messages and then exchange routes in UPDATE messages;
- that the AS path lists the networks a route has crossed, and that a router compares local preference
  before AS path length;
- that a router forwards on the longest matching prefix, so a more specific (longer) prefix beats a
  shorter one;
- how an import policy accepts, rejects or changes the routes a neighbor sends.

## Two different failures: hijacks versus leaks

When a bad route steals traffic, the first question is whether the **origin** (the last AS in the
AS path) is allowed to announce that prefix at all.

- An **origin hijack** is a false claim of ownership. AS 65004 announces `203.0.113.0/24`, which
  belongs to AS 65003. Sometimes it is a typo; sometimes it is deliberate theft. Either way, any
  router that prefers the shorter path or a more-specific prefix sends traffic to the wrong network.
- A **route leak** is a real route sent where it does not belong (RFC 7908).
  AS 65003 genuinely originated `203.0.113.0/24`, and its provider (the network it pays to carry its
  traffic) passed it down to another customer, AS 65010. That customer then mistakenly announced it *back up* to a second provider. The origin is
  authentic, so ownership checks see nothing wrong.

The two failures break different assumptions, so they need different defenses:

- **Origin hijacks:** the Resource Public Key Infrastructure (RPKI) is a signed register of who may
  originate which prefix. Routers check each route against it; that check is **Route Origin
  Validation (ROV)**.
- **Route leaks:** BGP roles and the Only to Customer (OTC) attribute, which mark a route that may
  only go down to customers; prefix filters; and Autonomous System Provider Authorization (ASPA), in
  which each AS publishes a signed list of its providers. Later sections explain each one.

<details class="deeper"><summary>Going deeper: three real incidents, one of each kind</summary>

The first two lasted about two hours each, and each of the three shows a different gap.

- **YouTube, February 2008 (origin hijack, more specific).** Pakistan Telecom (AS 17557) meant to
  block YouTube inside Pakistan and announced `208.65.153.0/24`, a more specific of YouTube's /22.
  One of its upstream providers, PCCW Global (AS 3491), passed it on to the rest of the Internet
  ([RIPE NCC](https://www.ripe.net/publications/news/industry-developments/youtube-hijacking-a-ripe-ncc-ris-case-study)).
  Longest-prefix match then pulled YouTube traffic from around the world toward Pakistan. Had
  YouTube signed its /22 with a tight `maxLength` (the longest prefix a signed record allows),
  today's ROV would mark that /24 Invalid, meaning that it contradicts a signed record.
- **Amazon Route 53, April 2018 (hijack used for theft).** Routes for some of Amazon's Domain Name
  System (DNS) server prefixes were announced from AS 10297 as more specific /24s. Users of some
  resolvers got a fake answer for the cryptocurrency wallet site myetherwallet.com, which pointed
  them at a phishing copy of the site. The traffic went to the wrong place because more specifics
  always win, whatever the path.
- **Verizon and a BGP optimizer, June 2019 (route leak).** A "BGP optimizer" at DQE Communications
  created more specific routes inside its network. Its customer leaked them up to a second provider,
  Verizon (AS 701), which sent them on. Cloudflare, Amazon and others lost traffic through a small
  regional network. The route went in from one provider and out to another, the hairpin turn that the
  table of leak types below lists as Type 1. Three kinds of defense could have helped:
  - Cloudflare's write-up says a maximum-prefix limit or Internet Routing Registry (IRR) filtering on
    that session would have stopped it.
  - The origins were genuine, but Cloudflare's own prefixes were signed for nothing longer than /20, so
    ROV would have marked those more specifics Invalid.
  - By the lesson's own reasoning, not Cloudflare's, OTC, ASPA or a customer prefix filter, if deployed
    on that session, would have caught the leak whatever the Route Origin Authorizations (ROAs, the
    signed records) said.

The common thread: a router believed an announcement because nothing told it not to.

</details>

```show
title: Hijack or leak, seen at the same router
text: Step through two bad routes for 203.0.113.0/24 arriving at provider AS 65001, and what each one gets wrong.
simplifies: One router per AS; no filters are running yet.
stage:
  nodes:
    owner: {at: [40, 40], label: "AS 65003 (owner)"}
    p2: {at: [250, 40], label: "provider AS 65002"}
    cust: {at: [250, 250], label: "customer AS 65010"}
    liar: {at: [40, 250], label: "AS 65004"}
    p1: {at: [460, 150], label: "provider AS 65001"}
  links: [owner-p2, p2-cust, cust-p1, liar-p1, p2-p1]
simulate:
  - caption: The real route. AS 65003 originates the prefix and its provider AS 65002 passes it on, down to its customer and across to AS 65001.
    send:
      - {from: owner, to: p2, label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65003}, tag: [AS_PATH]}
      - {from: p2, to: cust, label: UPDATE, color: "#2b8a3e", at: 0.8, pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65002 65003}, tag: [AS_PATH]}
  - caption: "Hijack: AS 65004 claims the prefix as its own. The origin, the last AS in the path, is wrong."
    send: [{from: liar, to: p1, label: "hijack", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004}, new: [AS_PATH], tag: [AS_PATH]}]
  - caption: "Leak: customer AS 65010 passes its provider's route back up to its other provider. The origin is genuine; the path broke a business rule."
    send: [{from: cust, to: p1, label: "leak", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65010 65002 65003}, tag: [AS_PATH]}]
```

```quiz
question: "AS 65010 re-announces 203.0.113.0/24 with AS_PATH 65010 65002 65003, where AS 65003 really owns it. Is this a hijack or a leak?"
choices:
  - text: "A leak: the origin AS 65003 is genuine, but the route went somewhere it shouldn't"
    correct: true
    why: "Hijacks lie about the origin. Here the last AS is the real owner; the problem is the path."
  - text: "A hijack, because AS 65010 is in the path"
    why: "Being in the path isn't claiming ownership. A hijack changes who appears to originate the prefix."
  - text: "Neither, because the path is three ASes long"
    why: "Path length says nothing about whether the route followed business agreements."
```

## The RPKI trust chain: from registry to router

To prove who owns an IP prefix, the Internet uses a chain of signed certificates (RFC 6480). The
chain starts at the five **Regional Internet Registries (RIRs)**, one for each region of the world,
which hand out addresses and AS numbers. Each RIR publishes a **Trust Anchor Locator (TAL)**: a
small file with its public key and the address of its repository.

Why build the chain on the registries? Because they already keep the record that matters. Addresses are
handed down in steps, from a registry to a provider to a customer, and each step can become one
certificate signing the next. The architecture's authors describe managing it as a natural extension of
work the registries already did ([RFC 6480 §1](https://www.rfc-editor.org/rfc/rfc6480.html#section-1)).

The certificates are also narrower than the ones websites use. They say which addresses and AS numbers a
key holds, and deliberately not who the holder is. That spares the registry the cost and liability of
proving anyone's identity, which made it easier for registries to take on the signing role
([RFC 6480 §2.1](https://www.rfc-editor.org/rfc/rfc6480.html#section-2.1)).

Think of the chain like a property deed system. The land registry (the RIR) holds the master book
and issues a signed deed (a resource certificate) to a bank for its address block. The bank then
signs a **Route Origin Authorization (ROA)** (RFC 9582): a small cryptographic object stating which
origin AS may announce which prefixes, and up to what maximum prefix length (`maxLength`).

Why isn't the deed enough by itself? Holding addresses and choosing who announces them are separate
decisions. A company may hold a block and ask its provider, or a second network, to announce it. The
certificate only proves the holding, so the ROA adds the missing sentence: "this AS may originate this
prefix" ([RFC 6480 §3](https://www.rfc-editor.org/rfc/rfc6480.html#section-3)).

```mermaid
flowchart TD
  R["RIR Trust Anchor<br/>(signed root certificate)"] --> CA["Address holder<br/>(resource certificate for 203.0.113.0/24)"]
  CA --> ROA["Signed ROA<br/>(prefix, maxLength, origin AS)"]
  ROA --> VAL["RPKI Validator<br/>(checks signatures & expiry)"]
  VAL --> VRP["VRP table<br/>(plain prefix, maxLength, origin AS)"]
  VRP --> RTR["Edge router via RTR<br/>(TCP port 323)"]
```

Routers don't fetch certificates or check signatures themselves. There are a great many
signed objects, so the cryptography runs on a separate server called a **validator** (the RFCs say
**relying party**). Routinator and rpki-client are two examples. The validator:

1. downloads every RIR repository;
2. checks every certificate chain and signature;
3. throws away expired or revoked objects;
4. produces a flat list of **Validated ROA Payloads (VRPs)**: plain records the router can look up
   quickly.

The split is a deliberate trade. The designers wanted to spare routers the load of validating
certificates, so the protocol that feeds them carries only results, and the router can't check those
results against a trust anchor itself ([RFC 7115 §3](https://www.rfc-editor.org/rfc/rfc7115.html#section-3)). It gains speed and simplicity, and it pays by
trusting the validator completely. The specification is blunt about the last step, from cache to router:
"You're betting your routing on this" ([RFC 8210 §13](https://www.rfc-editor.org/rfc/rfc8210.html#section-13)). That's why the cache belongs close to the
router, on a path you control.

```show
title: From a signed ROA to a plain VRP on the router
text: Step through the RPKI chain, from the registry's trust anchor to one line in the router's VRP table.
simplifies: One registry, one ROA and one validator; real validators fetch a great many objects from every registry.
stage:
  nodes:
    rir: {at: [40, 60], kind: host, label: "RIR repository"}
    bank: {at: [40, 250], kind: host, label: "AS 65003's repository"}
    val: {at: [260, 150], kind: host, label: validator}
    r1: {at: [470, 150], label: edge router}
  links: [rir-val, bank-val, val-r1]
tables:
  "r1: VRP table":
    columns: [prefix, maxLength, origin AS]
    rows: []
simulate:
  - caption: The validator starts from the RIR's Trust Anchor Locator (TAL) and fetches the RIR's root certificate.
    send: [{from: rir, to: val, label: "root cert", color: "#1c7ed6"}]
  - caption: It fetches AS 65003's resource certificate and its signed ROA, and checks every signature in the chain and every expiry date.
    send: [{from: bank, to: val, label: "cert + ROA", color: "#1c7ed6", pdu: {proto: ROA, Prefix: 203.0.113.0/24, maxLength: 24, Origin AS: 65003, Signed by: AS 65003's cert}, tag: [Prefix, Origin AS]}]
  - caption: The router never sees a certificate. It receives just the checked result, a Validated ROA Payload (VRP), over RTR.
    send: [{from: val, to: r1, label: "VRP", color: "#2b8a3e", pdu: {proto: RTR IPv4 Prefix, Prefix: 203.0.113.0/24, Max length: 24, Origin AS: 65003, Flags: announce}, tag: [Prefix, Origin AS]}]
    tables: {"r1: VRP table": {set: [["203.0.113.0/24", "24", "65003"]]}}
```

Each VRP is a plain triple:

| Field | Example | Meaning |
|---|---|---|
| Prefix | `203.0.113.0/24` | The IPv4 or IPv6 block covered by this authorization |
| Maximum length | `24` | The longest prefix length allowed (must be ≥ prefix length) |
| Origin AS | `65003` | The AS permitted to originate matching routes (or `0` to forbid all) |

<details class="deeper"><summary>Going deeper: what a validator really downloads and checks</summary>

A validator walks a tree of signed files, and checks that nothing is missing, stale or forged.

1. **Trust Anchor Locator (TAL, RFC 8630).** A few lines: where the RIR's root certificate lives, and
   the public key it must carry. The validator fetches the certificate and compares the key.
2. **Resource certificates (RFC 6487).** X.509 certificates with an extension listing the address
   blocks and AS numbers the holder may use (RFC 3779). A child certificate may only hold a subset
   of its parent's resources. RFC 6487 rejects a certificate that claims more; RFC 8360 later let
   an issuer choose to accept it for the overlapping resources only.
3. **Publication points.** Each certificate authority publishes its files in one folder. A
   **manifest** (RFC 9286) lists every file there with its SHA-256 hash, and a **Certificate
   Revocation List (CRL)** lists revoked certificates. A missing file, a wrong hash or an expired
   manifest makes the validator distrust the folder.
4. **The ROA itself (RFC 6488, RFC 9582).** A Cryptographic Message Syntax (CMS) signed object, signed
   by a one-time End-Entity (EE) certificate. One ROA names one origin AS and one or more prefixes,
   each with an optional `maxLength`.

Why so much machinery around a signed file? A signature proves nobody altered a file, but not that you
were given every file, or the newest one. An attacker could hold back a fresh ROA or replay an old one
that hasn't expired. The manifest exists to expose exactly that ([RFC 9286 §1](https://www.rfc-editor.org/rfc/rfc9286.html#section-1)). The one-time certificate
solves a different problem, taking a ROA back: revoke its certificate, and the ROA goes with it. No
second revocation system is needed ([RFC 6480 §2.3](https://www.rfc-editor.org/rfc/rfc6480.html#section-2.3)).

Validators fetch over the RPKI Repository Delta Protocol (RRDP, RFC 8182), which uses HTTP Secure (HTTPS) and
sends only changes, falling back to rsync, a general-purpose file-copying tool. A full pass repeats on a schedule set per validator
(Routinator by default waits 600 seconds after each pass), on top of the time the holder's publication point
takes to publish. So a new ROA reaches routers in minutes, not seconds: publish
the ROA well before you announce a new prefix, or the first announcement may be Invalid (if an older
ROA covers the same space).

RRDP came from experience with rsync. Rsync let operators start without inventing a protocol, but every
connection costs the server processor time and memory, and thousands of validators query a few central
repositories. RRDP's files are prepared once and served to everyone, through ordinary web caches
([RFC 8182 §1](https://www.rfc-editor.org/rfc/rfc8182.html#section-1)).

</details>

```quiz
question: "Why don't edge routers check RPKI signatures themselves?"
choices:
  - text: "Checking a great many certificates and signatures belongs on a validator; the router just needs plain VRPs to look up quickly"
    correct: true
    why: "Splitting the work keeps router memory and CPU low. The validator does the cryptography and hands over a flat table."
  - text: "Routers can't store public keys"
    why: "They could; it's simply wasteful to repeat heavy cryptography on every router."
  - text: "ROAs aren't signed"
    why: "They are signed, which is the whole point. The validator checks those signatures."
```

## Delivering VRPs: the RTR protocol

The validator, or a cache server fed by it, hands VRPs to routers over the **RPKI-to-Router (RTR)**
protocol (RFC 8210). RTR runs over the Transmission Control Protocol (TCP), on port 323 assigned by
the Internet Assigned Numbers Authority (IANA). It is designed to be simple, so any router can run
it with little memory and Central Processing Unit (CPU) time.

That simplicity was a constraint, not a taste. The protocol's authors say the design is "intentionally constrained to be usable on much of the current generation of ISP router
platforms" ([RFC 8210 §1](https://www.rfc-editor.org/rfc/rfc8210.html#section-1); an ISP is an Internet Service Provider). Origin validation was meant to reach
routers already in service without significant hardware upgrades ([RFC 7115 §1](https://www.rfc-editor.org/rfc/rfc7115.html#section-1)).

Every RTR message is a **Protocol Data Unit (PDU)**. Each starts with the same 8-byte header:

- a 1-byte protocol version (`1` for RFC 8210, `2` for the draft adding ASPA);
- a 1-byte PDU type;
- a 2-byte Session ID (or zero, or flags, depending on the type);
- a 4-byte total length.

The figure shows the message you'll meet most, and the table after it lists them all. They do only
three jobs: ask for data, deliver data, and say that something changed or went wrong. When you read a capture, sort each message into one of those
three and the exchange becomes easy to follow.

```figure
type: header
title: RTR IPv4 Prefix PDU, one VRP from the cache
note: "Layout from RFC 8210 §5.6."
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
| `9` | Router Key | cache → router | A router's public key for BGPsec, which signs AS paths (unused by ROV) |
| `10` | Error Report | either way | Reports a malformed or unexpected PDU, then the session usually closes |

When a router first connects, it sends a **Reset Query**: "send me everything". The cache answers
with a **Cache Response**, then streams every IPv4 and IPv6 Prefix PDU with the announce flag set.
It closes the batch with **End of Data**. That carries the current **serial number** (say `0`), a
version number for the table, and three timers:

- **Refresh interval** (recommended default 3,600 seconds / 1 hour, RFC 8210 §6): how often the router polls
  with a Serial Query if it has heard nothing.
- **Retry interval** (recommended default 600 seconds / 10 minutes): how long the router waits before retrying
  after a failed query.
- **Expire interval** (recommended default 7,200 seconds / 2 hours): how long the router keeps its cached VRPs
  if the cache stays unreachable. Once this expires, the router flushes the VRPs and every route
  goes back to NotFound, the state for a route that no record covers. Validation fails open: it stops
  protecting you, but it doesn't drop legitimate traffic.

Why does the cache choose these values, rather than each router? Only the cache knows how often it
fetches from the global RPKI, so only it can say how often polling is worthwhile and how long the data
is likely to stay good. Setting them centrally also lets the cache limit the load its routers put on it
([RFC 8210 §6](https://www.rfc-editor.org/rfc/rfc8210.html#section-6)).

The expire timer is the one to think about. A long value rides out a cache outage, but keeps acting on
old data. A short one drops protection soon after the cache disappears.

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

Later, a ROA is published or withdrawn. The cache adds one to its serial number and sends a tiny
**Serial Notify**. The router replies with a **Serial Query** naming the serial it has. The cache
sends only the changes, each added or withdrawn VRP, followed by **End of Data**. If the cache
restarts with a new Session ID, the router notices the mismatch and starts again with a full Reset
Query.

Why serial numbers, when the router could simply ask for everything again? It could, but the RFC calls
that "very inefficient" when only a few records changed. The Serial Notify, in turn, is only a hint:
the router still has to poll on its own timer, so a lost notice delays an update but never loses it
([RFC 8210 §4](https://www.rfc-editor.org/rfc/rfc8210.html#section-4)). So if a new ROA hasn't reached a router, a missed notice explains a wait of up to the
refresh interval, not a permanent gap.

<details class="deeper"><summary>Going deeper: RTR serials, errors and transport</summary>

The protocol is small, so a few details carry most of its behavior.

- **Session ID** is 16 bits, chosen by the cache when it starts. **Serial** is 32 bits and wraps
  round; routers compare serials with serial-number arithmetic (RFC 1982), so `0` after
  `4294967295` counts as newer.
- **Cache Reset** (type 8) answers a Serial Query the cache can't serve as a delta, for example
  because it no longer keeps history that old. The router then sends a Reset Query.
- **Error Report** (type 10) carries an error code and a copy of the offending PDU. A cache that is
  still loading answers "No Data Available"; the router tries its other caches, and keeps sending
  periodic Reset Queries until one has data (§8.4). The other error codes are fatal and close the
  session (§12).
- **Timer ranges** (RFC 8210 §6): Refresh 1–86,400 s, Retry 1–7,200 s, Expire 600–172,800 s, and
  Expire must be larger than both of the others.
- **Transport** (RFC 8210 §9): RTR itself has no authentication. Plain TCP on port 323 is acceptable
  only inside your own network; the RFC lists Secure Shell (SSH), Transport Layer Security (TLS) on port 324, TCP-MD5 and
  the TCP Authentication Option (TCP-AO) as protected options. Many operators run their own caches next to the routers for this reason.
- **Redundancy.** Routers can hold sessions to several caches with a preference order. Two caches
  fed by two different validator programs protect against one validator's bug.

**The timers came later.** RTR's first version sent no refresh, retry and expire timers; version 1
added them ([RFC 8210 §1.2](https://www.rfc-editor.org/rfc/rfc8210.html#section-1.2)).

</details>

```show
title: RTR keeps the router's VRP table in step with the cache
text: "A first full sync, then one small update when a new ROA appears: tshark on edge's RTR link in a run of inet-rpki-rov. Times are from the first TCP SYN."
simplifies: "TCP ACKs and keepalives are left out. Serial numbers and the session ID weren't decoded in this run, so they aren't shown; the table is show rpki prefix-table."
scene:
  - type: ladder
    from: "inet-rpki-rov, tshark on edge eth4 (tcp port 323), start-up and Task 1"
    parties: [{r1: "edge (router)"}, {cache: "rpki (cache)"}]
  - type: table
    from: "inet-rpki-rov, FRR 10.4 show rpki prefix-table on edge"
tables:
  "edge: VRP table":
    columns: [prefix, max length, origin AS]
    rows: []
simulate:
  - caption: "The router connects to TCP port 323 and asks for everything with a Reset Query."
    send: [{from: r1, to: cache, label: "send me all of it (Reset Query)", time: "+0.2 ms", pdu: {proto: RTR Reset Query, Type: "2"}}]
  - caption: "7 ms later the cache opens the transfer, sends one IPv4 Prefix for its one VRP, and ends with End of Data."
    send:
      - {from: cache, to: r1, label: "here it comes (Cache Response)", time: "+7.3 ms"}
      - {from: cache, to: r1, label: "add 203.0.113.0/24-24 AS65003", time: "+7.5 ms", at: 0.5, pdu: {proto: RTR IPv4 Prefix, Flags: announce, Prefix: 203.0.113.0/24, Max length: "24", Origin AS: "65003"}, tag: [Prefix, Origin AS]}
      - {from: cache, to: r1, label: "that's all (End of Data)", time: "+7.5 ms", at: 1.0}
    tables: {"edge: VRP table": {set: [["203.0.113.0/24", "24", "65003"]]}}
  - caption: "A new ROA is published, and the cache sends a tiny Serial Notify; the router answers with a Serial Query naming the serial it has."
    send:
      - {from: cache, to: r1, label: "something changed (Serial Notify)", time: "+30.899 s"}
      - {from: r1, to: cache, label: "what's new since mine? (Serial Query)", time: "+30.900 s", at: 0.6}
  - caption: "The cache sends just the one new VRP and End of Data. The router now holds two VRPs. If the cache went away, it would keep them until the expire timer (7200 s here) ran out."
    send:
      - {from: cache, to: r1, label: "add 198.51.100.0/24-24 AS65002", time: "+30.942 s", pdu: {proto: RTR IPv4 Prefix, Flags: announce, Prefix: 198.51.100.0/24, Max length: "24", Origin AS: "65002"}, new: [Prefix, Origin AS], tag: [Prefix, Origin AS]}
    tables: {"edge: VRP table": {set: [["198.51.100.0/24", "24", "65002"]]}}
```

```quiz
question: "The RTR cache has been unreachable for three hours (expire 7,200 s). What happens to a hijacked route that used to be Invalid?"
choices:
  - text: "It becomes NotFound and is accepted, because the VRP table has been flushed"
    correct: true
    why: "After expire, the router has no VRPs, so nothing covers any route. RPKI fails open: traffic keeps flowing, but hijacks get through."
  - text: "It stays Invalid, because the router remembers the last result"
    why: "The router keeps VRPs only until the expire timer; after that it forgets them."
  - text: "Every route becomes Invalid and the Internet goes dark"
    why: "That would be failing closed. RTR is designed so that losing the cache never drops legitimate traffic."
```

```quiz
question: "The cache restarts with a new Session ID. What does the router do?"
choices:
  - text: "Sends a Reset Query and fetches the full table again"
    correct: true
    why: "Serial numbers only mean something within one session. A new Session ID means the cache's history may be different."
  - text: "Sends a Serial Query with its old serial"
    why: "Its old serial belongs to the previous session, so the cache can't answer with a reliable delta."
  - text: "Keeps its VRPs forever"
    why: "It keeps them only until it can resync, or until expire."
```

## Route Origin Validation, step by step

Once VRPs are loaded, the router runs **ROV** (RFC 6811 §2) on each BGP route. It takes two values
from the route: the destination prefix and the **origin AS** (the rightmost AS in the `AS_PATH`).
Then it checks its VRP table in two steps:

1. **Find all covering VRPs.** A VRP *covers* a route if the VRP's prefix contains the route's
   prefix. That means its prefix length is less than or equal to the route's, and all its prefix
   bits match.
2. **Test whether any covering VRP matches.** A covering VRP *matches* if its origin AS equals the
   route's origin AS **and** the route's prefix length is less than or equal to the VRP's
   `maxLength`.

Those two questions produce three mutually exclusive states:

- **NotFound**: zero VRPs cover the route. Nobody has published a ROA for this address space.
- **Valid**: at least one covering VRP matches both origin AS and `maxLength`.
- **Invalid**: at least one VRP covers the route, but *none* of them matches (either the origin AS
  is wrong, or the prefix is longer than `maxLength`, or both).

Why three states and not two? Because "nobody has said" and "somebody said no" need different
treatment. The designers expected ROAs to appear slowly, with coverage "incomplete for a long time", so
routes marked NotFound had to keep working ([RFC 7115 §5](https://www.rfc-editor.org/rfc/rfc7115.html#section-5)). A two-state check that dropped
everything unproven would have cut off most of the Internet for years. The fold below says how
long the wait turned out to be.

<details class="deeper"><summary>Going deeper: how long ROAs took</summary>

**How long ROAs took.** The designers expected coverage to stay incomplete for a long time, and they
were right about the pace. The architecture dates from 2012, and it was May 2024 before a majority of
IPv4 routes had a ROA ([Madory and Snijders, 2024](https://blog.apnic.net/2024/05/08/rpki-rov-deployment-reaches-major-milestone/)).

</details>

Notice also that one match is enough. A prefix can have several ROAs with different origin ASes, and a
route is Valid if it fits any of them. That lets an address holder authorize two networks at once, for
example during a move from one provider to another.

The same rules hold a trap for large networks. Suppose a provider signs a ROA for its whole block
while a customer announces a piece of it from the customer's own AS. That ROA now covers the
customer's route without matching it, so it flips from NotFound to Invalid. The guidance is to make
sure the customers' ROAs exist first ([RFC 7115 §3](https://www.rfc-editor.org/rfc/rfc7115.html#section-3)).

### Worked example: three routes against one VRP

Suppose the router holds one VRP: `203.0.113.0/24`, `maxLength 24`, origin `AS 65003`.

| Received route | Covering VRP? | Origin matches? | Length ≤ 24? | ROV state |
|---|---|---|---|---|
| `203.0.113.0/24`, path `65002 65003` | Yes | Yes (`65003`) | Yes (`24 ≤ 24`) | **Valid** |
| `203.0.113.0/24`, path `65004` | Yes | No (`65004 ≠ 65003`) | Yes (`24 ≤ 24`) | **Invalid** |
| `203.0.113.0/25`, path `65003` | Yes (`/24` covers `/25`) | Yes (`65003`) | No (`25 > 24`) | **Invalid** |
| `198.51.101.0/24`, path `65002` | No | — | — | **NotFound** |

Notice the third row: even the real owner AS 65003 is marked **Invalid** if it announces a `/25`
when its ROA says `maxLength 24`. That tight `maxLength` is deliberate (RFC 9319 §5). Suppose an
operator lazily sets `maxLength 28` on a `/24` ROA but only announces the `/24`. A hijacker can then
announce a `/25` with AS 65003 forged at the end of the path. It is marked **Valid** and wins by
longest prefix match.

Why have the field at all, then? It is a shorthand. One line can authorize every prefix between two
lengths, instead of a list naming each one. The convenience turned out to be costly. Measurements in June 2017
found that 84% of the ROA prefixes using a longer maximum length were open to this forged-origin
trick, because they allowed prefixes nobody announced ([RFC 9319 §4](https://www.rfc-editor.org/rfc/rfc9319.html#section-4)). The current advice is a **minimal ROA**,
which lists only what you really announce, and in general leaves the field out ([RFC 9319 §5](https://www.rfc-editor.org/rfc/rfc9319.html#section-5)).

Minimal ROAs have a price too. Suppose you hire a scrubbing service that announces a more specific prefix
for you during a denial-of-service attack. A ROA created at that moment would arrive too slowly, so it must
exist beforehand. Until the day it's used, it authorizes a prefix nobody announces ([RFC 9319 §5.1](https://www.rfc-editor.org/rfc/rfc9319.html#section-5.1)).

Validation itself only attaches a label; it never drops routes on its own (RFC 8481 §5, "set state,
don't act"). The operator's policy decides what to do with the label. A common edge policy, and the
one RFC 7115 §5 advises, is **drop Invalid, accept Valid and NotFound**.

There is a sound reason to be careful with the drop. Once Invalid routes are blocked, the RPKI data
itself becomes something an attacker might want to tamper with: a false record could make a good route
Invalid ([RFC 6811 §6](https://www.rfc-editor.org/rfc/rfc6811.html#section-6)). Honest mistakes do the same. So the operating advice is to look at logs first
when deploying, and drop once you know the results are right ([RFC 7115 §5](https://www.rfc-editor.org/rfc/rfc7115.html#section-5)).

<details class="deeper"><summary>Going deeper: how routers run ROV at scale</summary>

A full IPv4 table holds on the order of a million routes (the Classless Inter-Domain Routing (CIDR)
Report publishes today's count). The VRP list is large too, so the lookup must be cheap.

- **Covering lookup.** Implementations typically keep VRPs in a prefix tree. Finding every VRP that
  covers a route is a walk from the root down to the route's prefix length, collecting VRPs on the way: at most 32 steps
  for IPv4 and 128 for IPv6.
- **Revalidation.** When a VRP is added or withdrawn, the router re-checks only the routes that VRP
  covers, then re-runs best path for them. Without stored received routes this needs a route refresh
  (a request to a neighbor to send its routes again), which the next bullet explains is costly for them.
- **Why the copy matters to your neighbors.** A router that threw away the routes its policy dropped
  had to ask neighbors to resend them whenever new RPKI data arrived. Some implementations did exactly
  that, asking every neighbor each time. RFC 9324 calls the result "very destructive": some networks
  turned ROV off, and some neighbors ended their peerings ([RFC 9324 §3](https://www.rfc-editor.org/rfc/rfc9324.html#section-3)). A router doing ROV must now keep at least the routes
  it dropped.
- **Evaluate all prefixes** (RFC 8481 §4): routes from internal BGP (iBGP) neighbors and your own
  originated routes get a state too, not only routes from external neighbors.
- **Set state, don't act** (RFC 8481 §5): enabling ROV must not change any route's fate by itself.
  Dropping or de-preferring Invalid is a separate policy the operator writes.
- **Carrying the state inside your AS.** An edge router can tag a route with the origin validation
  state extended community (RFC 8097: 0 Valid, 1 NotFound, 2 Invalid), so internal routers act on
  one router's verdict without their own RTR session.

RFC 7115 §5 also advises preferring Valid routes over NotFound ones, and not using Invalid routes
at all except for special operational needs.

**Why "set state, don't act" was written down.** Products got it wrong. The first specification already said a
router must not exclude a route because of its state unless configured to ([RFC 6811 §2](https://www.rfc-editor.org/rfc/rfc6811.html#section-2)). Testing in
real networks still found implementations that differed on which routes they checked, and on whether they
applied a policy nobody had asked for. R. Bush's short 2018 clarification settled both points: check every
route, and leave the action to the operator ([RFC 8481 §1](https://www.rfc-editor.org/rfc/rfc8481.html#section-1)).

</details>

```show
title: ROV sorts four routes against one VRP
text: "edge in a run of inet-rpki-rov, holding one VRP: 203.0.113.0/24, max length 24, AS 65003. Each route's code is what show bgp printed: V, I or N."
simplifies: "Four routes from two snapshots of show bgp (the /25 arrives in Task 3, after a second VRP for 198.51.100.0/24 that doesn't cover it). Next hops are left out; edge only labels the routes here."
scene:
  type: table
  from: "inet-rpki-rov, FRR 10.4 show bgp ipv4 unicast and show rpki prefix-table on edge"
tables:
  "edge: ROV state":
    columns: [route, AS path, code]
    rows: []
simulate:
  - caption: "Covered, the origin (the last AS) is 65003, and /24 is not longer than 24: V, valid."
    tables: {"edge: ROV state": {set: [["203.0.113.0/24 via transit", "65002 65003", "V"]]}}
    mark: {"edge: ROV state": {"203.0.113.0/24 via transit": ok}}
  - caption: "Covered, but the origin is 65004: I, invalid."
    tables: {"edge: ROV state": {set: [["203.0.113.0/24 via 65004", "65004", "I"]]}}
    mark: {"edge: ROV state": {"203.0.113.0/24 via 65004": bad}}
  - caption: "/25 is longer than max length 24, so it is invalid whatever its origin: I."
    tables: {"edge: ROV state": {set: [["203.0.113.0/25 via 65004", "65004", "I"]]}}
    mark: {"edge: ROV state": {"203.0.113.0/25 via 65004": bad}}
  - caption: "No VRP covers 198.51.101.0/24 at all: N, NotFound. It is accepted like any route without ROV."
    tables: {"edge: ROV state": {set: [["198.51.101.0/24", "65002", "N"]]}}
    mark: {"edge: ROV state": {"198.51.101.0/24": info}}
```

```quiz
question: "An operator's ROA for 203.0.113.0/24 says maxLength 28, but it only ever announces the /24. Why is that risky?"
choices:
  - text: "A hijacker can announce a /25 with a forged origin 65003; it is Valid and wins by longest prefix match"
    correct: true
    why: "A loose maxLength pre-authorizes more specifics nobody announces. A forged origin then passes ROV and beats the real /24."
  - text: "The operator's own /24 becomes Invalid"
    why: "A /24 is shorter than 28 and has the right origin, so it stays Valid."
  - text: "Routers reject ROAs with maxLength above 24"
    why: "maxLength can be anything from the prefix length up to 32; it is just a policy choice."
```

### A special case: AS 0 ROAs

An **AS 0 ROA** sets the origin AS to `0`, a reserved number no real network can use (RFC 6483, RFC
9582). It means "this address block must never be announced on the Internet." Networks use AS 0
ROAs to protect unallocated or unused space from hijacks.

It works with no new rule in the router. No real route can come from AS 0, so the record covers the block
but never matches. It is also safe to combine with others: because any one match makes a route Valid,
an ordinary ROA for the same space always beats an AS 0 one. A holder can therefore close a whole block by default
and open just the prefixes in use ([RFC 6483 §4](https://www.rfc-editor.org/rfc/rfc6483.html#section-4)).

```quiz
question: "A ROA for 192.0.2.0/24 has origin AS 0. What does ROV say about any announcement of 192.0.2.0/24?"
choices:
  - text: "Invalid, because no real announcement can come from AS 0"
    correct: true
    why: "AS 0 is reserved. A covering VRP that never matches makes every announcement of the block Invalid."
  - text: "NotFound, because AS 0 means no ROA"
    why: "The ROA exists and covers the prefix, so the answer can't be NotFound."
  - text: "Valid for whoever announces it first"
    why: "ROV has no notion of first come; it only compares against the VRP's origin."
```

### What ROV cannot stop

ROV inspects only the rightmost AS in the path. Two attacks pass it with a **Valid** label:

- **Forged-origin hijack**: an attacker in AS 65004 prepends `65003` to the end of its own
  announcement, sending path `65004 65003`. The origin matches the ROA.
- **Route leak**: a genuine route with a genuine origin is re-advertised across a forbidden
  business boundary.

The designers never claimed otherwise. The ROV specification says an attacker "need only prepend" the valid
origin AS to defeat it. It asks to be thought of as protection against misconfiguration more than security
"in the strong sense" ([RFC 6811 §6](https://www.rfc-editor.org/rfc/rfc6811.html#section-6)). In return it asks little:
the router compares each route with a table, and BGP itself doesn't change.

Checking the rest of the path has been tried two ways:

- **Prove it.** With BGPsec, every AS signs the route as it passes, so the receiver knows the path is
  the one the route really took ([RFC 8205 §8.1](https://www.rfc-editor.org/rfc/rfc8205.html#section-8.1)). It asks much more of every router.
- **Rule out the impossible.** With ASPA, each AS publishes its providers, and receivers reject paths
  that contradict those lists. It proves less, but needs no change to BGP messages.

A 2021 survey by G. Huston calls the second idea path "plausibility" and judges it the more practically
achievable of the two ([Huston, 2021](https://blog.apnic.net/2021/07/09/a-survey-on-securing-inter-domain-routing-part-2/)). The ASPA lab at the end of this module builds it.

```show
title: A forged origin passes ROV
text: Step through AS 65004 adding the owner's AS number to the end of its own path.
simplifies: One VRP for 203.0.113.0/24, origin AS 65003; the edge router drops Invalid.
stage:
  nodes:
    owner: {at: [40, 40], label: "AS 65003 (owner)"}
    liar: {at: [40, 260], label: "AS 65004"}
    r1: {at: [440, 150], label: edge router}
  links: [owner-r1, liar-r1]
simulate:
  - caption: A plain hijack names AS 65004 as the origin. ROV marks it Invalid.
    send: [{from: liar, to: r1, label: "path 65004", color: "#c92a2a", drop: "Invalid", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004}, tag: [AS_PATH]}]
  - caption: Now AS 65004 sends path 65004 65003. ROV only looks at the last AS, sees 65003 and marks the route Valid.
    send: [{from: liar, to: r1, label: "path 65004 65003", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004 65003}, new: [AS_PATH], tag: [AS_PATH]}]
    ports: {r1:liar: {text: "ROV: Valid", tone: warn}}
  - caption: AS 65004 and AS 65003 have no link between them, but ROV can't know that. Checking the path itself is ASPA's job, later in this module.
```

```quiz
question: "Which bad route does ROV mark Valid?"
choices:
  - text: "203.0.113.0/24 with path 65004 65003, where AS 65004 has no link to AS 65003"
    correct: true
    why: "ROV only checks the rightmost AS. A forged origin keeps the right last AS, so the route validates."
  - text: "203.0.113.0/24 with path 65004"
    why: "The origin 65004 doesn't match the VRP's 65003, so this is Invalid."
  - text: "203.0.113.0/25 with path 65003, against a maxLength 24 VRP"
    why: "The /25 is longer than the VRP allows, so this is Invalid."
```

## Valley-free routing and RFC 7908 route leaks

Every external BGP session stands for a business relationship:

- a **customer** pays you to carry its traffic to the rest of the Internet (transit);
- a **provider** is someone you pay for transit;
- a **peer** swaps traffic with you for free, but only traffic for each other's own networks and
  customers.

From these agreements comes the **Gao-Rexford valley-free rule**:

- Routes learned from a **customer** are advertised everywhere: to providers, peers and other
  customers.
- Routes learned from a **provider** or a **peer** are advertised **only to customers**, never to
  another provider or peer.

Picture a valid Internet path as a mountain. It climbs zero or more customer-to-provider hops. At
the peak it may cross one peer-to-peer link, at most. Then it descends zero or more
provider-to-customer hops. It never dips into a valley: down to a customer, then back up to a
provider.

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
| Type 1 | Provider → AS → Provider | Hairpin turn: a multihomed customer passes one provider's routes to another |
| Type 2 | Peer → AS → Peer | Lateral Internet Service Provider (ISP) leak |
| Type 3 | Provider → AS → Peer | Transit routes leaked to a lateral peer |
| Type 4 | Peer → AS → Provider | Peer routes leaked up to a transit provider |
| Type 5 | Re-origination | A network strips the original path and originates a provider's prefix as its own |
| Type 6 | Internal leak | Internal prefixes, or more specifics of your own prefixes, accidentally exported into public BGP |

Why is a Type 1 hairpin leak so destructive? It turns the providers' own policy against them. BGP
compares **LOCAL_PREF**, a preference number each network sets on its own routes, before AS path
length. ISPs usually give routes from their **customers** a higher LOCAL_PREF (for example, 200)
than routes from peers (100) or providers (50), because customers pay. Now a small customer leaks a
full table from Provider 2 to Provider 1. Provider 1's customer preference picks the customer's link
over its direct peering with Provider 2, and floods the customer's small circuit.

```show
title: A Type 1 hairpin leak
text: Step through a multihomed customer passing Provider 2's routes up to Provider 1.
simplifies: One router per network; Provider 1 sets LOCAL_PREF 200 on customer routes and 100 on peer routes.
stage:
  nodes:
    p1: {at: [60, 50], label: "Provider 1"}
    p2: {at: [440, 50], label: "Provider 2"}
    cust: {at: [250, 260], label: "small customer"}
  links: [p1-p2, p1-cust, p2-cust]
tables:
  "Provider 1: 198.51.100.0/24":
    columns: [via, LOCAL_PREF, result]
    rows: [[Provider 2, "100", best]]
simulate:
  - caption: Provider 1 reaches Provider 2's customer prefix 198.51.100.0/24 across their peering, as it should.
    send: [{from: p2, to: p1, label: "peer route", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65002 …"}, tag: [AS_PATH]}]
  - caption: Provider 2 sends the same route down to its customer. That is fine; customers get everything.
    send: [{from: p2, to: cust, label: "full table", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65002 …"}, tag: [AS_PATH]}]
  - caption: The customer passes it back up to Provider 1. This is the leak, a valley in the path.
    send: [{from: cust, to: p1, label: "leaked route", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65010 65002 …"}, new: [AS_PATH], tag: [AS_PATH]}]
  - caption: Provider 1 gives customer routes LOCAL_PREF 200, so the leaked path wins despite being longer. Its traffic for that prefix now squeezes through the customer's small link.
    tables: {"Provider 1: 198.51.100.0/24": {set: [[Provider 2, "100", "lost: LP"], [customer, "200", best]]}}
    ports: {cust:p1: {text: "link full", tone: bad}}
```

```quiz
question: "Why does Provider 1 prefer the leaked route even though its AS path is longer?"
choices:
  - text: "It sets a higher LOCAL_PREF on customer routes, and LOCAL_PREF is compared before AS path length"
    correct: true
    why: "Providers prefer customer routes because they earn money. That business preference is exactly what a leak exploits."
  - text: "The leaked route has a lower Multi-Exit Discriminator (MED)"
    why: "MED is only compared much later, and only between routes from the same neighboring AS."
  - text: "Provider 1 has no other route"
    why: "It still has the direct peer route; it just ranks it lower."
```

## BGP roles and the Only to Customer (OTC) attribute

The classic leak defense is a prefix filter per customer, built from **Internet Routing Registry
(IRR)** databases: public databases that record which AS originates which prefix. Prefix filters work
well, but they need constant upkeep, and they are only as current as the IRR records.

RFC 9234 adds a defense inside BGP itself, in two parts:

- **BGP roles**, agreed when the session starts;
- the **OTC** path attribute, carried on routes.

### Step 1: Role negotiation in the BGP Open message

During session setup, each router includes the **BGP Role Capability** (Capability Code `9`, length
`1` byte) in its `OPEN` message, declaring its own role (RFC 9234 §4):

| Value | Local role | Required remote role |
|---|---|---|
| `0` | Provider | Customer (`3`) |
| `1` | Route Server (`rs`) | Route Server Client (`2`) |
| `2` | Route Server Client (`rs-client`) | Route Server (`1`) |
| `3` | Customer | Provider (`0`) |
| `4` | Peer | Peer (`4`) |

A route server usually sits at an Internet exchange point and passes routes between the networks there,
which are its clients.

Suppose both sides send the capability, but their roles are not a valid pair: for example, both
claim to be Provider. The router then sends a `NOTIFICATION` (OPEN Message Error, code `2`, subcode
`11`, Role Mismatch) and refuses the session. An older neighbor may not send the capability at
all. In non-strict mode, the router still peers with it.

```show
title: BGP roles are agreed in the OPEN message
text: Step through two sessions, one with matching roles and one with a mismatch.
simplifies: Only the role capability is shown; other OPEN fields are left out.
stage:
  nodes:
    prov: {at: [250, 40], label: "provider AS 65001"}
    cust: {at: [60, 250], label: "customer AS 65010"}
    other: {at: [440, 250], label: "AS 65020"}
  links: [prov-cust, prov-other]
simulate:
  - caption: The provider declares role Provider (0) and the customer declares Customer (3). That is a valid pair, so the session comes up.
    send:
      - {from: prov, to: cust, label: "OPEN role 0", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65001, Capability: Role (code 9), Role: 0 Provider}, tag: [Role]}
      - {from: cust, to: prov, label: "OPEN role 3", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65010, Capability: Role (code 9), Role: 3 Customer}, tag: [Role]}
    ports: {prov:cust: {text: "role: customer", tone: ok}}
  - caption: AS 65020 was configured as Provider too. Two providers is not a valid pair.
    send:
      - {from: prov, to: other, label: "OPEN role 0", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65001, Role: 0 Provider}, tag: [Role]}
      - {from: other, to: prov, label: "OPEN role 0", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: 65020, Role: 0 Provider}, tag: [Role]}
  - caption: The router refuses the session with an OPEN Message Error, subcode 11, Role Mismatch.
    send: [{from: prov, to: other, label: NOTIFICATION, color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error: 2 OPEN Message Error, Subcode: 11 Role Mismatch}, tag: [Subcode]}]
    links: {prov:other: down}
    ports: {prov:other: {text: "Idle", tone: bad}}
```

```show
title: A role mismatch in a real run
text: "Two runs of the same session in inet-route-leaks: isp1 and cdn both peer, then isp1 changed to provider and the session reset."
simplifies: "Duplicate OPENs from a connection collision are left out. tshark printed subcode 11 as 'Unknown'; FRR on both sides named it: OPEN Message Error/Role Mismatch."
scene:
  type: ladder
  from: "inet-route-leaks, tshark on isp1 eth2 (tcp port 179) and vtysh show bgp neighbors"
  parties: [{isp1: "isp1 (AS 65001)"}, {cdn: "cdn (AS 65003)"}]
simulate:
  - caption: "Both declare Peer (4) in the BGP Role capability. Peer and peer is a valid pair, so the session comes up."
    send:
      - {from: isp1, to: cdn, label: "OPEN, Role Peer (4)", time: "08:25:11.929", pdu: {proto: BGP OPEN, My AS: "65001", Capability: BGP Role (9), Role: Peer (4)}, tag: [Role]}
      - {from: cdn, to: isp1, label: "OPEN, Role Peer (4)", time: "08:25:11.928", at: 0.4, pdu: {proto: BGP OPEN, My AS: "65003", Capability: BGP Role (9), Role: Peer (4)}, tag: [Role]}
  - caption: "isp1 is changed to provider toward cdn and the session is reset. Its new OPEN says Provider (0); cdn still says peer. Provider and peer is not a valid pair."
    send: [{from: isp1, to: cdn, label: "OPEN, Role Provider (0)", time: "08:25:51.508", pdu: {proto: BGP OPEN, My AS: "65001", Capability: BGP Role (9), Role: Provider (0)}, tag: [Role]}]
  - caption: "cdn refuses at once with a NOTIFICATION: OPEN Message Error (2), subcode 11, Role Mismatch. Both sides stay Idle."
    send: [{from: cdn, to: isp1, label: "no: Role Mismatch (2/11)", time: "08:25:51.509", pdu: {proto: BGP NOTIFICATION, Error: 2 OPEN Message Error, Subcode: 11 Role Mismatch}, tag: [Subcode]}]
    mark: {isp1: {text: "Idle", tone: bad}, cdn: {text: "Idle", tone: bad}}
```

### Step 2: Stamping and checking the OTC attribute

OTC is a path attribute (type code `35`) that carries one 4-byte AS number. It is **optional
transitive** (RFC 4271 §5): a router doesn't have to understand it, and one that doesn't still
passes it on. It sets only a flag, Partial, to show that it didn't recognize the attribute.

```figure
type: header
title: Only to Customer (OTC) path attribute
note: "Layout from RFC 9234 §5. Flags from RFC 4271 §4.3."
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

RFC 9234 §5 defines five rules for any router with a configured role, three on ingress and two on
egress. In short, OTC marks a route that has already been sent down to a customer or across to a peer.
From there it may only go down:

1. **Ingress from a Customer or Route Server Client:** if the route already carries an OTC attribute, it was
   sent downhill earlier and is now climbing back up. **It is a route leak — drop it.**
2. **Ingress from a Peer:** if the route carries an OTC attribute whose AS number does *not* equal
   the peer's own AS, the peer is leaking a route it learned from another peer or provider. **Drop
   it.**
3. **Ingress from a Provider, Peer or Route Server:** if the route has *no* OTC attribute yet, attach OTC set
   to the neighbor's AS number. This ensures routes get stamped even when the upstream does not
   run RFC 9234.
4. **Egress to a Customer, Peer or Route Server Client:** if the route has *no* OTC attribute yet, attach OTC
   set to your own AS number.
5. **Egress to a Provider, Peer or Route Server:** if the route already carries OTC, don't send it at
   all. This is the leaking router's own seatbelt: a role-aware customer can't make the mistake.

Networks can deploy OTC one at a time. A customer running older software
with no role support still passes the transitive OTC attribute on. Two things are enough:
some provider or peer upstream stamped the route, and the receiving provider has its role
configured. Then the leak is caught at the receiving provider's border, without touching the
leaking customer's router.

<details class="deeper"><summary>Going deeper: OTC in the RFC and in routers</summary>

The rules are short, but a few details decide how they behave in a real network.

- **"Ineligible", not deleted.** RFC 9234 says a leaked route MUST be "considered ineligible": it stays
  in the received table but can't be chosen as best or passed on. In `show` output it looks filtered.
- **Scope.** The procedures apply to IPv4 and IPv6 unicast only (address family 1 and 2, subsequent
  address family 1), and the operator may not switch them off once roles are set.
- **Never rewritten.** Once present, OTC is carried unchanged. A malformed OTC (length other than 4)
  is handled as treat-as-withdraw (RFC 7606): the route is removed, the session stays up.
- **Strict mode.** With strict mode, a neighbor that sends no Role capability is refused with Role
  Mismatch too. RFC 9234 §8 strongly discourages making strict the default, because sessions to
  older routers would fail.
- **Where OTC can't help.** A route the customer originates itself, or one learned from a neighbor
  with no role and no OTC upstream, carries no stamp. Prefix filters, maximum-prefix limits and ASPA
  cover those cases.

</details>

```show
title: OTC catches the hairpin leak
text: Step through the OTC stamp being added on the way down and checked on the way back up.
simplifies: Provider 2 is AS 65002 and Provider 1 is AS 65001; the customer runs no role support at all.
stage:
  nodes:
    p1: {at: [60, 50], label: "Provider 1 AS 65001"}
    p2: {at: [440, 50], label: "Provider 2 AS 65002"}
    cust: {at: [250, 260], label: "customer, no roles"}
  links: [p1-cust, p2-cust]
simulate:
  - caption: Provider 2 sends the route to its customer. Rule 4, egress to a customer, stamps OTC with its own AS 65002.
    send: [{from: p2, to: cust, label: "UPDATE + OTC", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65002 …", OTC: 65002}, new: [OTC], tag: [OTC]}]
  - caption: The customer doesn't understand OTC, but the attribute is transitive, so it passes it on unchanged when it leaks the route.
    send: [{from: cust, to: p1, label: "leak, OTC kept", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65010 65002 …", OTC: 65002}, tag: [OTC]}]
  - caption: Rule 1, ingress from a customer. The route already carries OTC, so it once went downhill and is now climbing back up. Provider 1 drops it.
    ports: {p1:cust: {text: "role: customer", tone: ok}}
    send: [{from: cust, to: p1, label: "leak, OTC kept", color: "#c92a2a", drop: "OTC from customer", pdu: {proto: BGP UPDATE, OTC: 65002}, tag: [OTC]}]
```

```quiz
question: "Provider 1 (role provider on this session) receives a route from its customer carrying OTC 65002. What does it do?"
choices:
  - text: "Drops it: a route with OTC that arrives from a customer is a leak"
    correct: true
    why: "Rule 1: OTC means the route was already sent down to a customer or peer, so a customer must not send it up."
  - text: "Accepts it and replaces OTC with 65001"
    why: "OTC is never replaced once set; and rule 1 drops the route anyway."
  - text: "Accepts it, because the customer didn't negotiate roles"
    why: "Provider 1's own role configuration is enough; the customer's lack of support doesn't matter."
```

```quiz
question: "Both ends of a session are configured with role provider. What happens?"
choices:
  - text: "The session is refused with a Role Mismatch NOTIFICATION"
    correct: true
    why: "Provider and provider is not a valid pair, so neither side will bring the session up."
  - text: "The session comes up and both mark routes with OTC"
    why: "The check happens in OPEN, before any routes are exchanged."
  - text: "The router with the lower AS number becomes the customer"
    why: "Roles are configured, never negotiated by AS number."
```

## The seatbelt: maximum-prefix limits

Some leaks never went downhill, so they carry no OTC stamp. An RFC 7908 Type 6 leak is one: a
customer accidentally redistributes hundreds of its own internal static routes into BGP. OTC can't
catch it.

A sudden flood of routes threatens your router's memory and the rest of the Internet. So edge
routers set a **maximum-prefix** cap on every customer and peer session. When the number of prefixes
passes the limit, the router tears the session down. It sends a BGP `NOTIFICATION` with error code
`6` (Cease) and subcode `1` (**Maximum Number of Prefixes Reached**, RFC 4486 §3).

A maximum-prefix limit is a blunt instrument. It protects your network, but it takes that customer
completely offline. The session stays down until the prefix count drops and an operator or a
restart timer brings it back. A warning threshold set below the hard cap (the example later in this
lesson uses 80%) alerts operations before normal growth trips it.

<details class="deeper"><summary>Going deeper: the Cease notification and the restart choices</summary>

When the cap trips, the router doesn't just close TCP; it says why. The NOTIFICATION carries error
code 6 (Cease), subcode 1, and may carry a data field (RFC 4486 §4): the address family (2 bytes),
the subsequent address family (1 byte) and the limit (4 bytes). The neighbor logs it, so both sides
know it was the limit and not a fault.

What happens next is local policy. The common choices are: stay down until an operator clears the
session; come back by itself after a restart interval (often minutes); or **warning-only**, which
logs and keeps the session up. Check what your router counts: routes received, or routes accepted
after import policy. A limit that counts after policy won't trip on routes your filter already
threw away, so read your router's documentation before choosing the number.

</details>

```show
title: Maximum-prefix stops a Type 6 leak
text: Step through a customer accidentally sending its internal routes, with a limit of 100 prefixes and a warning at 80%.
simplifies: One session; prefix counts are shown as a chip instead of hundreds of UPDATEs.
stage:
  nodes:
    cust: {at: [60, 150], label: "customer AS 65010"}
    prov: {at: [440, 150], label: "provider AS 65001"}
  links: [cust-prov]
simulate:
  - caption: The customer normally announces 12 prefixes. Well under the limit of 100.
    send: [{from: cust, to: prov, label: "12 prefixes", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: "12 customer prefixes"}}]
    ports: {prov:cust: {text: "12 / 100", tone: ok}}
  - caption: A redistribution mistake leaks the customer's internal static routes. They have no OTC and no ROA, so nothing else stops them. The count passes 80 and a warning fires.
    send: [{from: cust, to: prov, label: "internal routes", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: "70 internal /30s"}}]
    ports: {prov:cust: {text: "82 / 100 warning", tone: warn}}
  - caption: The count passes 100. The provider tears the session down with Cease, Maximum Number of Prefixes Reached. The customer's real prefixes go too.
    send: [{from: prov, to: cust, label: NOTIFICATION, color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error: 6 Cease, Subcode: 1 Max Prefixes}, tag: [Subcode]}]
    links: {cust:prov: down}
    ports: {prov:cust: {text: "Idle", tone: bad}}
```

```quiz
question: "Why don't ROV or OTC catch a customer leaking its own internal static routes?"
choices:
  - text: "Those routes have no ROA, so they're NotFound, and they never went downhill, so they carry no OTC"
    correct: true
    why: "Both checks need evidence the route is wrong. Unsigned internal prefixes look like any other customer route."
  - text: "ROV and OTC only work on IPv6"
    why: "Both work on IPv4 and IPv6."
  - text: "Static routes can't be sent in BGP"
    why: "They can, once redistributed. That's exactly the mistake."
```

## What goes wrong and how you'd see it

- **Stale or unreachable RPKI cache:** when the RTR session drops, the router keeps its VRPs until
  the expire timer (default 2 hours) runs out. After that, the VRP table empties and all routes flip
  to NotFound. Legitimate traffic keeps flowing, but the edge is blind to hijacks.
- **Misconfigured ROA `maxLength`:** publishing a ROA for `/22` with `maxLength 22` when you
  actually announce four `/24`s marks your own prefixes **Invalid** across the Internet. Always
  match ROAs to the exact prefixes announced before tightening `maxLength`.
- **Role mismatch on `OPEN`:** configuring `provider` on one side and `peer` on the other leaves
  the session stuck in `Idle` or `Active` with a `Role Mismatch` notification.
- **Tripped maximum-prefix cap:** the session drops to `Idle` with `Cease/Maximum Number of
  Prefixes Reached` recorded as the last reset reason, and even the customer's legitimate prefixes
  disappear until the flood stops.

```quiz
question: "An operator publishes a ROA for 198.51.100.0/22, maxLength 22, but announces four /24s. What do other networks see?"
choices:
  - text: "All four /24s are Invalid, and networks that drop Invalid stop reaching them"
    correct: true
    why: "Each /24 is longer than maxLength 22. The ROA now works against its owner."
  - text: "The /24s are NotFound, so nothing changes"
    why: "The /22 ROA covers them, so they get Valid or Invalid, never NotFound."
  - text: "The /24s are Valid because the origin matches"
    why: "Origin and length must both match; the length fails."
```

## Seen in a running lab

In `inet-rpki-rov`, Task 1 points FRR router `edge` at the lab's RTR cache (`rpki`, TCP port 323).
A few seconds later the session is up and the VRPs are loaded:

```text
edge# show rpki cache-connection
Connected to group 1
rpki tcp cache 192.168.9.10 323 pref 1 (connected)

edge# show rpki prefix-table
RPKI/RTR prefix table
Prefix                                   Prefix Length  Origin-AS
203.0.113.0                                 24 -  24   65003
198.51.100.0                                24 -  24   65002
Number of IPv4 Prefixes: 2
Number of IPv6 Prefixes: 0
```

Each row is one VRP: prefix, the range of lengths it covers (`24 - 24`: the prefix length up to the
maxLength) and the AS allowed to originate it. With maxLength 24, even the bank's own AS may not
announce a `/25` of its block. The route under attack, before any policy:

```text
edge# show bgp ipv4 unicast 203.0.113.0/24
BGP routing table entry for 203.0.113.0/24, version 2
Paths: (2 available, best #1, table default)
  Advertised to peers:
  10.0.1.1 10.0.3.1
  65004
    10.0.3.1 from 10.0.3.1 (10.255.0.4)
      Origin IGP, metric 0, valid, external, best (AS Path), rpki validation-state: invalid
      Last update: Wed Dec  9 04:52:57 2026
  65002 65003
    10.0.1.1 from 10.0.1.1 (10.255.0.2)
      Origin IGP, valid, external, rpki validation-state: valid
      Last update: Wed Dec  9 04:52:57 2026
```

Mind the two meanings of "valid": the first `valid` on each path is BGP's own (the next hop is
reachable), and `rpki validation-state` is the ROV result. The hijack (origin 65004) is invalid yet
`best (AS Path)`, one AS shorter than the real path. Task 2 adds route-map `FROM-PEERS` with `match
rpki invalid` as a deny on both external BGP (eBGP) neighbors:

```text
edge# show bgp ipv4 unicast 203.0.113.0/24
BGP routing table entry for 203.0.113.0/24, version 5
Paths: (1 available, best #1, table default)
  Advertised to peers:
  10.0.1.1 10.0.3.1
  65002 65003
    10.0.1.1 from 10.0.1.1 (10.255.0.2)
      Origin IGP, valid, external, best (First path received), rpki validation-state: valid
      Last update: Wed Dec  9 04:54:02 2026
```

Only the bank's real path is left. The invalid route was not just ranked lower; it is gone from the
table, so it can't come back as a fallback either.

## Summary

- An origin hijack is a false claim to own a prefix. A route leak is a genuine route sent somewhere it shouldn't go. They break different assumptions, so they need different defenses.
- The RPKI follows the way addresses are handed out. A registry certifies the address holder, and the holder signs a ROA that names the origin AS and the longest prefix length allowed.
- A validator checks the signatures and gives routers a plain list of VRPs over RTR. The router can't check that list itself, so the cache belongs close to it.
- RTR sends the full table once, then only the changes, numbered by serial. If the cache stays unreachable past the expire timer, every route becomes NotFound and validation fails open.
- ROV finds the VRPs that cover a route, then tests origin AS and length. One match makes the route Valid, no match makes it Invalid, and no covering VRP makes it NotFound. The common policy drops only Invalid.
- ROV reads only the last AS in the path. A forged origin or a leak can therefore pass as Valid.
- Valley-free routing sends routes learned from a provider or a peer only to customers. OTC marks such a route, so a router with roles configured can spot it climbing back up.
- A maximum-prefix limit catches floods that ROV and OTC miss, such as leaked internal routes. The price is that the whole session closes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Origin hijack | An AS announces a prefix that belongs to another network | Two different failures: hijacks versus leaks |
| Route leak | A real route sent across a business boundary it should not cross | Two different failures: hijacks versus leaks |
| Resource Public Key Infrastructure (RPKI) | The signed register of who may originate which prefix | Two different failures: hijacks versus leaks |
| Route Origin Authorization (ROA) | A signed statement of which AS may announce which prefixes, up to what length | The RPKI trust chain: from registry to router |
| Validator (relying party) | The server that checks every certificate and signature for the routers | The RPKI trust chain: from registry to router |
| Validated ROA Payload (VRP) | A plain record of prefix, maximum length and origin AS | The RPKI trust chain: from registry to router |
| RPKI-to-Router (RTR) protocol | The TCP protocol that hands VRPs from a cache to routers | Delivering VRPs: the RTR protocol |
| Covering VRP | A VRP whose prefix contains the route's prefix | Route Origin Validation, step by step |
| Minimal ROA | A ROA that lists only the prefixes really announced | Worked example: three routes against one VRP |
| Valley-free rule | Routes from a provider or a peer go only to customers | Valley-free routing and RFC 7908 route leaks |
| Only to Customer (OTC) | A path attribute that marks a route as already sent to a customer or a peer | Step 2: Stamping and checking the OTC attribute |
| Maximum-prefix limit | A cap on a neighbor's prefixes that closes the session when passed | The seatbelt: maximum-prefix limits |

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
   with OTC when sending it downhill; the non-supporting customer passed the attribute on;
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
- `inet-troubleshooting`: the module's first troubleshooting lab, where you find faults with these
  tools yourself.
- `inet-aspa`: close the forged-origin and unstamped-leak gaps that ROV and OTC leave behind.

## Reference

- [RFC 6480](https://www.rfc-editor.org/rfc/rfc6480.html): the RPKI architecture and trust chain, its authors and date (Introduction)
- [RFC 8630](https://www.rfc-editor.org/rfc/rfc8630.html), [RFC 6487](https://www.rfc-editor.org/rfc/rfc6487.html), [RFC 9286](https://www.rfc-editor.org/rfc/rfc9286.html), [RFC 6488](https://www.rfc-editor.org/rfc/rfc6488.html): TALs, resource certificates, manifests and signed objects
- [RFC 9582](https://www.rfc-editor.org/rfc/rfc9582.html): the ROA format and `maxLength`
- [RFC 8360](https://www.rfc-editor.org/rfc/rfc8360.html): validation reconsidered, certificates that claim more than their issuer holds
- [RFC 7606](https://www.rfc-editor.org/rfc/rfc7606.html): treat-as-withdraw for a malformed attribute such as OTC
- [RFC 8182](https://www.rfc-editor.org/rfc/rfc8182.html): RRDP, how validators fetch repositories
- [Routinator manual page](https://routinator.docs.nlnetlabs.nl/en/stable/manual-page.html): 600-second default refresh
- [RFC 8210 §5, §6, §8.4, §9, §10, §12](https://www.rfc-editor.org/rfc/rfc8210.html): RTR PDUs, timers and their ranges, No Data Available, transport security, several caches with preference, fatal errors
- [RFC 6811 §2](https://www.rfc-editor.org/rfc/rfc6811.html#section-2): the Valid, Invalid and NotFound states
- [RFC 8481 §4, §5](https://www.rfc-editor.org/rfc/rfc8481.html): evaluate all prefixes; set state, don't act
- [RFC 8097](https://www.rfc-editor.org/rfc/rfc8097.html): the origin validation state extended community
- [RFC 9319 §5](https://www.rfc-editor.org/rfc/rfc9319.html#section-5): minimal ROAs and avoiding `maxLength`
- [RFC 7908 §3](https://www.rfc-editor.org/rfc/rfc7908.html#section-3): the six route leak types
- [RFC 9234 §3, §4, §5, §8](https://www.rfc-editor.org/rfc/rfc9234.html): "ineligible", BGP Role values, Role Mismatch, OTC ingress and egress rules, strict mode
- [RFC 4486 §3, §4](https://www.rfc-editor.org/rfc/rfc4486.html): Cease subcode 1 and its data field
- [RIPE NCC: YouTube hijacking, a RIS case study](https://www.ripe.net/publications/news/industry-developments/youtube-hijacking-a-ripe-ncc-ris-case-study): the 2008 incident
- [Cloudflare: BGP leaks and cryptocurrencies](https://blog.cloudflare.com/bgp-leaks-and-crypto-currencies/): the 2018 Route 53 incident
- [Cloudflare: How Verizon and a BGP optimizer knocked large parts of the Internet offline](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/): the 2019 leak
- [RFC 1105](https://www.rfc-editor.org/rfc/rfc1105.html): the first BGP specification, 1989 (Introduction)
- [RFC 4272, abstract and §3](https://www.rfc-editor.org/rfc/rfc4272.html): BGP security vulnerabilities analysis (Introduction)
- [RFC 6480 §1, §2.1, §2.3, §3](https://www.rfc-editor.org/rfc/rfc6480.html#section-2): why the RPKI follows address allocation, certificates without identity, one-time certificates, why ROAs are separate
- [RFC 7115 §1, §3, §5](https://www.rfc-editor.org/rfc/rfc7115.html): why routers don't do the cryptography, NotFound during rollout, ROAs for a whole block, checking before dropping
- [RFC 8210 §1, §1.2, §4, §6, §13](https://www.rfc-editor.org/rfc/rfc8210.html): RTR design limits, changes since version 0 (Going deeper: RTR serials, errors and transport), serials as an optimization, who sets the timers, trust in the cache
- [RFC 9286 §1](https://www.rfc-editor.org/rfc/rfc9286.html#section-1) and [RFC 8182 §1](https://www.rfc-editor.org/rfc/rfc8182.html#section-1): what manifests protect against; why RRDP was added beside rsync
- [RFC 6811 §2, §6](https://www.rfc-editor.org/rfc/rfc6811.html#section-6) and [RFC 8481 §1](https://www.rfc-editor.org/rfc/rfc8481.html#section-1): no action without configuration, the limits of origin validation, why the clarification was needed (Going deeper: how routers run ROV at scale)
- [RFC 9319 §4, §5.1](https://www.rfc-editor.org/rfc/rfc9319.html#section-4): the June 2017 measurements; ROAs for attack mitigation services
- [RFC 9324 §1, §3](https://www.rfc-editor.org/rfc/rfc9324.html#section-3): ROV without route refresh
- [RFC 6483 §4](https://www.rfc-editor.org/rfc/rfc6483.html#section-4): AS 0 ROAs and how they combine with others
- [RFC 8205 §8.1](https://www.rfc-editor.org/rfc/rfc8205.html#section-8.1): what BGPsec guarantees
- D. Madory and J. Snijders, [RPKI ROV deployment reaches major milestone](https://blog.apnic.net/2024/05/08/rpki-rov-deployment-reaches-major-milestone/), APNIC Blog, 2024: a majority of IPv4 routes with ROAs (Going deeper: how long ROAs took)
- G. Huston, [A survey on securing inter-domain routing: Part 2](https://blog.apnic.net/2021/07/09/a-survey-on-securing-inter-domain-routing-part-2/), APNIC Blog, 2021: path validation versus path plausibility
