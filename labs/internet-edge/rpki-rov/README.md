# RPKI route origin validation

## Introduction

**What it is.** Route origin validation (ROV) lets a router check one thing the Border Gateway
Protocol (BGP) never checks by itself: whether the Autonomous System (AS) that announces a block of
addresses is allowed to. Address holders publish signed records in the Resource Public Key
Infrastructure (RPKI), each one naming the AS that may originate a prefix, and routers compare every
route against them.

**The problem it solves.** Plain BGP takes a neighbor's word. An origin hijack, whether a typo or an
attack, only needs an announcement that looks better than the real one, and traffic follows it.
Part 1 shows a real one, from 2008, before you watch it happen in this lab.

**Where it came from.** `inet-primer` told how BGP came to trust its neighbors, and
`inet-reading-rpki-and-leaks` told who designed the RPKI and its router protocol. This lab builds the
check those designs were for, from the signed record to the router's policy.

**Where it's used today.** As of 1 May 2024, for the first time, a majority of IPv4
routes were covered by Route Origin Authorizations (ROAs), the signed records ROV checks ([Madory and Snijders, 2024](https://blog.apnic.net/2024/05/08/rpki-rov-deployment-reaches-major-milestone/)). That left close to half without
one at the time. Several validator programs do the cryptography for the routers, among them
Routinator, rpki-client and Fort.

**Where this lab fits.** This is the first hands-on lab of the Internet edge module. It stops false
origins; `inet-route-leaks` comes next and handles real routes sent where they don't belong, and
`inet-aspa` later checks the path as well.

## Before you start

- `bgp-policy-communities-ingress-filters`: how a route-map with permit and deny entries filters the routes a neighbor sends you (inbound policy).
- General Border Gateway Protocol (BGP) and routing knowledge: how two routers open a BGP session, that BGP compares local preference before Autonomous System (AS) path length, and that a router forwards on the longest matching prefix.

## Scenario

You run `edge` (AS 65001), the border router for a small Internet Service
Provider (ISP). Your customers (`client`) bank at AS 65003, whose web server is `203.0.113.10`.
You reach the bank through `transit` (AS 65002).

You also peer directly with AS 65004, `rogue`. This morning, customers report that the bank's site
looks wrong. `rogue` has started announcing the bank's prefix, and it runs its own server, `fake`,
on the same address.

Your job: see why BGP fell for it. Then deploy **route origin validation
(ROV)** so `edge` can tell a legitimate origin from a hijack, and act on the difference.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | your border router (FRR) | 65001 | lo `10.255.0.1`, eth1 `10.0.1.0/31` → transit, eth2 `10.0.3.0/31` → rogue, eth3 `192.168.1.1/24` → client, eth4 `192.168.9.1/24` → rpki |
| `transit` | your upstream (FRR) | 65002 | lo `10.255.0.2`, eth1 `10.0.1.1/31`, eth2 `10.0.2.0/31`; originates `198.51.100.0/24`, `198.51.101.0/24` |
| `bank` | the bank's router (FRR) | 65003 | lo `10.255.0.3`, eth1 `10.0.2.1/31`, eth2 `203.0.113.1/24`; originates `203.0.113.0/24` |
| `rogue` | the hijacker (FRR) | 65004 | lo `10.255.0.4`, eth1 `10.0.3.1/31`, eth2 `203.0.113.1/24`; also originates `203.0.113.0/24` |
| `web` | the bank's real server | | `203.0.113.10` behind `bank` |
| `fake` | the impostor server | | `203.0.113.10` behind `rogue` |
| `client` | your customers | | `192.168.1.10` |
| `rpki` | Resource Public Key Infrastructure (RPKI) cache (stayrtr) | | `192.168.9.10`, RPKI-to-Router (RTR) on tcp/323 |

Both web servers answer Hypertext Transfer Protocol (HTTP) with their own name, so `curl` tells
you instantly who you reached.

## Concepts for this lab

If you want the full background on how RPKI and route leaks fit together across the Internet edge,
read `inet-reading-rpki-and-leaks`. Everything you need to run and understand this lab is taught
here.

### Why BGP trusts the origin AS

**The gist:** BGP routers tell each other "I can reach this block of addresses". Nobody checks
that the network which first said it really holds those addresses.

Each BGP `UPDATE` message carries two things this lab cares about:

- **The prefixes it announces**, called the Network Layer Reachability Information (NLRI).
- **The `AS_PATH` attribute:** the list of Autonomous System Numbers (ASNs) the route has crossed.
  Each AS adds its own number on the left as it passes the route on.

So the rightmost AS in `AS_PATH` is the **origin AS**: the network claiming to hold that prefix.

Plain BGP (Request for Comments (RFC) 4271) has no cryptographic check on who may originate a
prefix. When two peers announce the same prefix, the router compares path quality: local
preference first, then AS-path length. It never compares legitimacy. So a hijacker with a shorter
AS path wins, and routers forward traffic to it.

A hijacker can also announce a more-specific prefix. That wins even earlier. Routers forward on
the Longest-Prefix Match (LPM), so a longer prefix beats a shorter one before BGP compares any
attributes.

This isn't a bug in one vendor's router. A 2006 security review of BGP lists it among the protocol's basic
weaknesses: no mechanism exists "to validate the authority of an AS" to announce a prefix
([RFC 4272 §3](https://www.rfc-editor.org/rfc/rfc4272.html#section-3)). It also points out that protecting the session doesn't help. A password on the connection
proves you're talking to the right neighbor, not that the neighbor is telling the truth
([RFC 4272 §2](https://www.rfc-editor.org/rfc/rfc4272.html#section-2)). In this lab the session with rogue is perfectly healthy; it's the content that is false.

### Who may originate a prefix: the RPKI and ROAs

**The gist:** a public, signed register that says "this address block has this holder, and this AS
may announce it".

That register is the **RPKI** (RFC 6480). It is a tree of certificates, rooted at the five
**Regional Internet Registries (RIRs)**: the organizations that hand out Internet Protocol (IP)
addresses.

- Each RIR publishes a **Trust Anchor Locator (TAL)**, the starting point a validator trusts.
- Each RIR issues a signed resource certificate to every organization that holds IP space.
- The address holder uses that certificate to sign a **Route Origin Authorization (ROA)**
  (RFC 9582).

The registries are the natural root because they already record who was given which addresses, and the
certificates simply mirror that record ([RFC 6480 §2](https://www.rfc-editor.org/rfc/rfc6480.html#section-2)). The certificate alone wouldn't be enough, though. It
proves who holds the block, but says nothing about which network may announce it, and those can be
different companies. The ROA supplies that missing authorization ([RFC 6480 §3](https://www.rfc-editor.org/rfc/rfc6480.html#section-3)).

A ROA is a signed statement that binds three facts:

- **Prefix:** the IPv4 or IPv6 block being authorized (for example `203.0.113.0/24`).
- **Maximum length (`maxLength`):** the longest prefix length allowed (for example `24`, meaning
  only `/24` is permitted, never `/25` or `/26`).
- **Origin AS:** the AS permitted to originate that prefix (for example `AS 65003`). `AS 0` declares
  that *no* AS may announce the space, marking it as not to be routed
  ([RFC 6483 §4](https://www.rfc-editor.org/rfc/rfc6483.html#section-4)).

### From signatures to a flat list: validators and VRPs

Routers do not verify signatures themselves. A separate program, the **validator**, does that
work. It is also called relying-party software; Routinator and rpki-client are two examples.

The validator downloads every RIR repository and checks every signature and expiry date. It boils
what passes down to a flat list of **Validated ROA Payloads (VRPs)**. Each VRP is a plain triple:
`(prefix, maxLength, origin AS)`.

Why not let the router check for itself? The designers wanted to relieve routers of certificate and
cryptographic work ([RFC 7115 §3](https://www.rfc-editor.org/rfc/rfc7115.html#section-3)), and RTR was made light enough for much of the then-current
generation of ISP routers ([RFC 8210 §1](https://www.rfc-editor.org/rfc/rfc8210.html#section-1)). The price
is trust: a router has no way to tell a true VRP from a false one, and believes whatever its cache
says. That is why operators keep the cache near the router and protect the connection between them.

### Delivering VRPs over the RTR protocol

A cache server hands the VRPs to routers over the **RTR** protocol (RFC 8210). RTR runs over
Transmission Control Protocol (TCP) port 323. Each RTR message is a **Protocol Data Unit (PDU)**.
Every PDU starts with the same 8-byte header: version, PDU type, a 16-bit field (the Session ID in some
PDU types, zero in others) and length. The PDU you'll meet most carries one VRP:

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

**At start-up**, the router has no VRPs, so it asks for all of them:

1. The router sends a **Reset Query** (type `2`).
2. The cache replies with a **Cache Response** (type `3`).
3. The cache streams every **IPv4 Prefix** (type `4`) and **IPv6 Prefix** (type `6`) record, each
   with the announce flag set (`1`).
4. The cache finishes with **End of Data** (type `7`). It carries the current **serial number**
   and three timers (RFC 8210 §6).

The timers answer a practical worry: what should the router do when the cache goes quiet? The cache sets
them, because only it knows how often its own data changes and how long that data stays good
([RFC 8210 §6](https://www.rfc-editor.org/rfc/rfc8210.html#section-6)). Expire matters most to you. It decides how long protection outlives a dead cache.

| Timer | Recommended default | What it controls |
|---|---|---|
| **Refresh** | 3,600 s | How often the router polls for updates if it hears nothing |
| **Retry** | 600 s | How long to wait after a failed query |
| **Expire** | 7,200 s (2 hours) | How long cached VRPs survive if the cache becomes unreachable. After that the router flushes them and fails open: every route becomes NotFound (no rule known) and stays usable. |

**When a ROA changes later**, the cache does not resend everything:

1. The cache increments its serial and sends a **Serial Notify** (type `0`).
2. The router replies with a **Serial Query** (type `1`) naming its old serial.
3. The cache sends only the added or withdrawn VRPs, plus a new **End of Data**.

The router could ask for the full list every time, but the RFC calls that very inefficient. The notify is
only a hint, too: the router must still poll on its refresh timer, so a lost notify costs time and never
data ([RFC 8210 §4](https://www.rfc-editor.org/rfc/rfc8210.html#section-4)).

Part 2 lets you watch both exchanges.

### The three validation states

**The gist:** for each BGP route, the router asks "has anyone published a rule about this prefix?
If so, does this route follow it?"

The router checks its VRP table in two steps (RFC 6811 §2):

1. Does any VRP **cover** the route's prefix? A VRP covers a route when the VRP's prefix length is
   the same or shorter, and the prefix bits match. If none does, the state is **NotFound**.
2. Does at least one covering VRP match both the route's **origin AS** and its length (route
   length ≤ `maxLength`)? If yes, the state is **Valid**; otherwise, **Invalid**.

Keep NotFound and Invalid apart in your mind. NotFound is silence: no holder has spoken about this
address space. Invalid is a contradiction: someone has, and this route doesn't fit. ROAs were always expected
to arrive gradually, so the operating guidance says to keep using NotFound routes "for a long time"
([RFC 7115 §5](https://www.rfc-editor.org/rfc/rfc7115.html#section-5)). Treating silence as guilt would have cut early adopters off from most of the Internet.

Part 3 shows what that state changes on its own, and the policy most networks attach to it.
Part 4 tests where ROV's protection ends.

### Reading the `show` output in this lab

When you run `show bgp ipv4 unicast` on FRR, read each column from left to right:

| Column / code | Meaning |
|---|---|
| `V` / `I` / `N` | RPKI validation state: Valid, Invalid, or NotFound (shown once RPKI is active) |
| `*` and `>` | `*` means the next hop is reachable (valid candidate); `>` marks the **best** path installed in the Routing Information Base (RIB) |
| `Network` | Destination IPv4 prefix |
| `Next Hop` | Neighbor IP address to forward packets toward |
| `Metric` / `LocPrf` / `Weight` | Multi-Exit Discriminator (MED), Local Preference (default 100 when blank), and local Weight |
| `Path` | `AS_PATH` from left (closest neighbor) to right (origin AS), ending with origin code `i` (Interior Gateway Protocol (IGP)) |

In `show rpki prefix-table`, `24 - 24` shows the VRP's `prefix length - maxLength`, and `Origin-AS`
is the authorized origin ASN.

<details class="deeper"><summary>Going deeper: every status code FRR can print in front of a route</summary>

FRR prints up to three columns of codes before `Network`. You'll meet only a few in this lab, but
the rest turn up in production.

| Code | Meaning |
|---|---|
| `V` `I` `N` | RPKI state, as above; blank when RPKI isn't in use |
| `*` | valid candidate: the next hop resolves and the route passed import policy |
| `>` | best path, the one offered to the routing table and to neighbors |
| `=` | multipath: also installed, sharing traffic with the best path |
| `i` (status column) | learned from an internal BGP (iBGP) neighbor |
| `s` / `d` / `h` | suppressed by aggregation / damped by flap damping / history entry of a damped route |
| `r` | RIB-failure: BGP chose it, but it wasn't installed in the routing table, for example because a route from another source won |
| `S` / `R` | stale during a graceful restart / removed |

The `i`, `e` or `?` at the end of `Path` is a different thing: the origin attribute (IGP,
Exterior Gateway Protocol (EGP), incomplete), set by whoever first injected the route. `network`
statements give `i`; `redistribute` gives `?`.

</details>

## Part 1 — Why BGP believes anyone

### The problem

BGP has no idea who owns an address. When a neighbor says "I can reach 203.0.113.0/24", BGP takes
it at its word. Then it picks the best of the paths it has heard, using rules about path *quality*
(shortest AS path, for instance), never *legitimacy*.

So a hijacker doesn't need to break anything. It only needs an announcement that looks better
than the real one. In February 2008, Pakistan Telecom announced a more-specific slice of
YouTube's addresses to block the site at home. The announcement leaked out, and much of the
Internet followed it for about two hours
([Réseaux IP Européens (RIPE) Network Coordination Centre (NCC), 2008](https://www.ripe.net/about-us/news/youtube-hijacking-a-ripe-ncc-ris-case-study/)).

### See it happen

**Predict:** `edge` hears `203.0.113.0/24` from `transit` (two AS hops: `65002 65003`) and from `rogue` (one AS hop: `65004`). With plain BGP, which path will `edge` pick, and which server will `client` reach?

Run **Who answers for the bank? (client → 203.0.113.10)** and **Trace the path to the bank** from
the **Tests** panel, or type:

```bash on:client
curl -s -m 3 http://203.0.113.10/
traceroute -n -q1 -w1 203.0.113.10
```

```text
hello from fake
 1  192.168.1.1
 2  10.0.3.1
 3  203.0.113.10
```

Your customers are talking to `fake`, through `rogue` (`10.0.3.1`). Look at why `edge` chose it:

```on:edge
show bgp ipv4 unicast
```

```vendors
ios-xe:
  cmd: show ip bgp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  203.0.113.0/24   10.0.3.1                 0             0 65004 i
 *                    10.0.1.1                               0 65002 65003 i
```

```show
title: Two origins for one prefix
text: Step through the curl you just ran. Both announcements look like ordinary routes to edge, and the shorter AS path wins.
simulate:
  - caption: The real route. The bank's prefix reaches edge through transit on eth1, with the AS path 65002 65003, two ASes long.
    send:
      - {path: [bank, transit, edge], label: "203.0.113.0/24 [65002 65003]", color: "#1c7ed6", speed: 600, pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65002 65003, NEXT_HOP: 10.0.1.1}, tag: [NLRI, AS_PATH]}
  - caption: The hijack. rogue announces the same prefix on edge's eth2 as if it were its own. Its AS path, 65004, is only one AS long, so edge makes it best.
    send:
      - {from: rogue, to: edge, label: "203.0.113.0/24 [65004]", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: "65004", NEXT_HOP: 10.0.3.1}, tag: [NLRI, AS_PATH]}
  - caption: client asks for the bank's web page at 203.0.113.10. edge follows its best path out of eth2, and fake answers.
    send:
      - {path: [client, edge, rogue, fake], label: "GET / → fake", color: "#e8590c", pdu: {proto: HTTP GET, Source IP: 192.168.1.10, Destination IP: 203.0.113.10, Destination port: 80}, tag: [Destination IP]}
```

### What happened

`edge` has two paths for the same prefix. The last AS in each path is the **origin**, the network
that claims the addresses: `65003` for the real one and `65004` for the hijack. Nothing in BGP
says which origin is entitled to the prefix, so `edge` compared AS-path length (1 hop vs 2) and
picked `rogue`.

```show
title: Why edge believes rogue
text: Step through the two announcements arriving at edge and the best-path choice that follows.
tables:
  "edge: 203.0.113.0/24":
    columns: [next hop, AS path, origin, result]
    rows: []
simulate:
  - caption: The bank in AS 65003 announces its prefix. transit adds AS 65002 and passes it to edge on eth1.
    send:
      - {from: bank, to: transit, label: UPDATE, color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65003, NEXT_HOP: 10.0.2.1}, tag: [AS_PATH]}
      - {from: transit, to: edge, label: UPDATE, color: "#1c7ed6", at: 0.8, pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65002 65003, NEXT_HOP: 10.0.1.1}, tag: [AS_PATH, NEXT_HOP]}
    tables: {"edge: 203.0.113.0/24": {set: [["10.0.1.1", "65002 65003", "65003", best]]}}
  - caption: rogue announces the same prefix on edge's eth2 with itself as origin. BGP has no way to check the claim.
    send: [{from: rogue, to: edge, label: UPDATE, color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004, NEXT_HOP: 10.0.3.1}, tag: [AS_PATH, NEXT_HOP]}]
    tables: {"edge: 203.0.113.0/24": {set: [["10.0.3.1", "65004", "65004", "best: 1 AS"], ["10.0.1.1", "65002 65003", "65003", "lost: 2 ASes"]]}}
    ports: {edge:eth2: {text: best, tone: warn}}
  - caption: The client's request for 203.0.113.10 leaves edge on eth2, and fake answers.
    send: [{path: [client, edge, rogue, fake], label: "dst 203.0.113.10", color: "#e8590c"}]
```

To fix this, the router needs one fact BGP can't provide: **who is allowed to originate this
prefix**.

```quiz
question: "Why did edge pick rogue's path for 203.0.113.0/24?"
choices:
  - text: "Its AS path is one AS long, shorter than transit's two, and BGP never checks who owns a prefix"
    correct: true
    why: "Best path compares quality (here AS path length), never legitimacy. A shorter false path wins."
  - text: "rogue's route is more specific"
    why: "Both are /24s in Part 1. The more-specific trick comes in Part 4."
  - text: "edge prefers routes from eth2"
    why: "No interface preference exists; the AS path length decided it."
```

```quiz
question: "In the AS path 65002 65003, which AS is the origin?"
choices:
  - text: "65003, the last (rightmost) AS"
    correct: true
    why: "Each AS adds itself on the left as it passes the route on, so the originator stays on the right."
  - text: "65002, the first AS"
    why: "65002 is the neighbor that sent the route to edge, transit."
  - text: "65001, edge's own AS"
    why: "edge only adds its AS when it sends the route onward."
```

## Part 2 — ROAs and the RTR session

### The idea

The five organizations that hand out addresses (the **RIRs**) also run a public certificate
system, the **RPKI**. Whoever holds an address block can publish a signed statement called a
**ROA**:

> "AS 65003 may originate 203.0.113.0/24, and nothing longer than /24."

Think of a land registry. The RIR's certificate proves the bank holds the deed, and the ROA is the
bank's signed note naming who may build on its land. Unlike a deed, though, a ROA says nothing
about the route the traffic takes to get there. Part 4 comes back to that gap.

### From signatures to a simple list

Routers don't check signatures. A server called a **validator** (rpki-client, Routinator…) fetches
every ROA and verifies the certificate chains. It boils the result down to a plain list of
**VRPs**: prefix, maximum length, origin AS.

The validator, or a **cache** fed by it, hands that list to routers over **RTR**, a small TCP
protocol on port 323 (RFC 8210). In this lab, `rpki` runs `stayrtr`, a cache serving a ready-made
VRP file. The crypto is skipped, but the router sees exactly what it would see in production. That
file holds one VRP:

```text
203.0.113.0/24  maxLength 24  origin AS65003
```

<details class="deeper"><summary>Going deeper: how a production RPKI pipeline is built</summary>

In production the file `stayrtr` reads is written by a validator, not by hand.

1. A validator (Routinator, rpki-client, Fort) starts from the five RIR TALs, downloads every repository, and checks every signature, expiry date and manifest.
2. It writes the resulting VRPs, for example as JavaScript Object Notation (JSON) in the same
   `{"roas": [...]}` shape this lab uses, and repeats the whole run on a schedule (Routinator's default is every 600 seconds).
3. An RTR server (`stayrtr`, or Routinator's own built-in one) serves that list to routers and sends
   Serial Notify whenever it changes.

RFC 7115 §3 recommends that a router peer with more than one cache, at least one of them local. RTR
supports this by giving each cache a `preference` value, where a lower value is preferred
([RFC 8210 §10](https://www.rfc-editor.org/rfc/rfc8210.html#section-10)).

RTR has no mandatory-to-implement transport with authentication ([RFC 8210 §9](https://www.rfc-editor.org/rfc/rfc8210.html#section-9)). So a cache
across an untrusted network should be reached over a protected transport. The RFC lists the TCP
Authentication Option (TCP-AO), Secure Shell (SSH), Transport Layer Security (TLS) and IPsec, and also
Transmission Control Protocol Message Digest 5 (TCP MD5), which TCP-AO has obsoleted. Plain TCP is only for a cache on the same trusted network.

A new ROA doesn't reach routers at once. It waits for the holder's publication point, then for
every validator's next run (its interval is set per validator), then for the RTR refresh or
notify. Plan for
the slowest of those, not the fastest. That is why Further consideration 3 asks about ordering.

</details>

### Watch the session start

When `edge` first connects, it has no VRPs at all, so it asks the cache for the whole list. Step
through that first exchange, or start the card and do Task 1 to see the real packets:

```show
title: RTR initial sync
text: Do Task 1 with this card running. edge asks for everything; the cache sends each VRP, then marks the end.
live:
  link: edge:eth4
  filter: tcp port 323
  color: "#1c7ed6"
simulate:
  - caption: edge opens a TCP session to the cache on port 323 and, having no data yet, asks for everything with a Reset Query.
    send:
      - {from: edge, to: rpki, label: "Reset Query", color: "#1c7ed6", pdu: {proto: RTR Reset Query, Version: 1, Type: 2}}
  - caption: The cache answers with Cache Response, which opens the transfer, then one IPv4 Prefix PDU for each VRP. Here there is one, the bank's 203.0.113.0/24, maxLength 24, AS 65003.
    send:
      - {from: rpki, to: edge, label: "Cache Response", color: "#1c7ed6", pdu: {proto: RTR Cache Response, Type: 3}}
      - {from: rpki, to: edge, label: "IPv4 Prefix 203.0.113.0/24-24 AS65003", at: 0.8, color: "#2b8a3e", pdu: {proto: RTR IPv4 Prefix, Flags: announce, Prefix: 203.0.113.0/24, Max length: 24, Origin AS: 65003}, tag: [Prefix, Origin AS]}
  - caption: End of Data closes the transfer. It carries the serial number of this version of the data, 0, and the timers that say how often edge should check back and how long it may keep the VRPs.
    send:
      - {from: rpki, to: edge, label: "End of Data (serial 0)", color: "#1c7ed6", pdu: {proto: RTR End of Data, Serial: 0, Refresh: 3600 s, Retry: 600 s, Expire: 7200 s}, tag: [Serial]}
```

```show
title: RTR initial sync, and the table it fills
text: "The start-up exchange as RFC 8210 orders it, next to the prefix table edge printed after Task 1."
simplifies: "Message names and types are RFC 8210's (§5, §8.1); the session ID, serial and timers are left out. The table is show rpki prefix-table from this lab, one VRP."
scene:
  - type: ladder
    from: "RFC 8210 §5 and §8.1 (message order)"
    parties: [{edge: "edge (router)"}, {rpki: "rpki (cache)"}]
  - type: table
    from: "inet-rpki-rov, FRR 10.4 show rpki prefix-table on edge after Task 1"
tables:
  "edge: RPKI/RTR prefix table":
    columns: [prefix, prefix length, max length, origin AS]
    rows: []
simulate:
  - caption: "edge connects to the cache on TCP port 323. It has no data yet, so it asks for everything (Reset Query, type 2)."
    send: [{from: edge, to: rpki, label: "send me all of it (Reset Query)", pdu: {proto: RTR Reset Query, Type: "2"}}]
  - caption: "The cache opens the transfer (Cache Response, type 3), then sends one IPv4 Prefix (type 4) for each VRP, with the announce flag set. Here there is one: the bank's."
    send:
      - {from: rpki, to: edge, label: "here it comes (Cache Response)", pdu: {proto: RTR Cache Response, Type: "3"}}
      - {from: rpki, to: edge, label: "add 203.0.113.0/24-24 AS65003", at: 0.8, pdu: {proto: RTR IPv4 Prefix, Type: "4", Flags: announce, Prefix: 203.0.113.0/24, Max length: "24", Origin AS: "65003"}, tag: [Prefix, Origin AS]}
    tables: {"edge: RPKI/RTR prefix table": {set: [["203.0.113.0", "24", "24", "65003"]]}}
    mark: {"edge: RPKI/RTR prefix table": {"203.0.113.0": ok}}
  - caption: "End of Data (type 7) closes the transfer. edge prints one IPv4 prefix: '24 -  24' is the length and the max length, so this ROA covers the /24 and nothing longer."
    send: [{from: rpki, to: edge, label: "that's all (End of Data)", pdu: {proto: RTR End of Data, Type: "7"}}]
    mark: {edge: {text: "1 IPv4 VRP", tone: ok}}
```

**Task 1.** Point `edge` at the cache:

```on:edge
configure terminal
rpki
 rpki cache tcp 192.168.9.10 323 preference 1
exit
end
```

The RTR session takes a few seconds to open. Wait a moment, then look:

```on:edge
show rpki cache-connection
show rpki prefix-table
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     bgp rpki server tcp 192.168.9.10 port 323 refresh 300
    !
    show ip bgp rpki servers
    show ip bgp rpki table
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-origin-as-0.html
junos:
  cmd: |
    set routing-options validation group RPKI session 192.168.9.10 port 323
    # verify
    show validation session
    show validation database
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-validation-database.html
sros:
  cmd: |
    # MD-CLI; origin validation is also turned on per EBGP neighbor or group
    configure router "Base" origin-validation rpki-session 192.168.9.10 admin-state enable
    configure router "Base" origin-validation rpki-session 192.168.9.10 port 323
  doc: https://documentation.nokia.com/sr/25-3/7750-sr/books/md-cli-command-reference/router-router_0.html
```

```text
Connected to group 1
rpki tcp cache 192.168.9.10 323 pref 1 (connected)

RPKI/RTR prefix table
Prefix                                   Prefix Length  Origin-AS
203.0.113.0                                 24 -  24   65003
Number of IPv4 Prefixes: 1
Number of IPv6 Prefixes: 0
```

On the lab the session came up about 4 seconds after the `rpki cache` line was entered. The
cache was already listening, so the first connect attempt succeeded. Had it failed, FRR would wait
its retry interval before trying again: 600 seconds by default, as `show rpki configuration`
prints on this FRR 10.4.1.

`24 - 24` is the prefix length and the maxLength: this ROA covers only the /24 itself.

### Publish a ROA and watch it arrive

Now play transit's operator. This step is still part of Task 1: the last Task 1 check looks for
it. AS 65002 publishes a ROA for `198.51.100.0/24`, but not yet for `198.51.101.0/24`. On `rpki`,
add the VRP to the cache's file. stayrtr re-reads it every 10 s:

```bash on:rpki
cat > /rpki/vrps.json <<'JSON'
{"roas": [
  {"prefix": "203.0.113.0/24", "maxLength": 24, "asn": "AS65003", "ta": "pyite"},
  {"prefix": "198.51.100.0/24", "maxLength": 24, "asn": "AS65002", "ta": "pyite"}
]}
JSON
```

**Predict:** the router asked for data once. How does it learn about this change without polling
every few seconds?

```show
title: RTR incremental update
text: Run with the card active, then edit the VRP file. The cache taps edge on the shoulder; edge asks only for what changed.
live:
  link: edge:eth4
  filter: tcp port 323
  color: "#2b8a3e"
simulate:
  - caption: The cache re-reads its file, sees a new VRP and moves to serial 1. It sends edge a tiny Serial Notify, a tap on the shoulder with no data in it.
    send:
      - {from: rpki, to: edge, label: "Serial Notify (serial 1)", color: "#2b8a3e", pdu: {proto: RTR Serial Notify, Type: 0, Serial: 1}}
  - caption: edge answers with a Serial Query naming the serial it already has, 0. It asks only for what changed since then.
    send:
      - {from: edge, to: rpki, label: "Serial Query (I have 0)", color: "#1c7ed6", pdu: {proto: RTR Serial Query, Type: 1, Serial: 0}}
  - caption: The cache sends just the difference, one IPv4 Prefix PDU flagged announce for transit's 198.51.100.0/24, AS 65002.
    send:
      - {from: rpki, to: edge, label: "Cache Response", color: "#1c7ed6", pdu: {proto: RTR Cache Response, Type: 3}}
      - {from: rpki, to: edge, label: "IPv4 Prefix 198.51.100.0/24 announce", at: 0.8, color: "#2b8a3e", pdu: {proto: RTR IPv4 Prefix, Flags: announce, Prefix: 198.51.100.0/24, Max length: 24, Origin AS: 65002}, tag: [Prefix, Origin AS]}
  - caption: End of Data with serial 1 closes the update. edge now holds two VRPs and is at serial 1, the same as the cache.
    send:
      - {from: rpki, to: edge, label: "End of Data (serial 1)", color: "#1c7ed6", pdu: {proto: RTR End of Data, Serial: 1}}
```

```show
title: The incremental update in a real run
text: "Task 1 in a run of this lab: the ROA for 198.51.100.0/24 is published, and tshark on edge's eth4 shows what crossed the RTR session. Times are from the Serial Notify."
simplifies: "TCP ACKs and keepalives are left out; tshark named each RTR message, the prefix and AS are from show rpki prefix-table. Serial numbers weren't decoded in this run, so they aren't shown."
scene:
  - type: ladder
    from: "inet-rpki-rov, tshark on edge eth4 (tcp port 323) during Task 1"
    parties: [{edge: "edge (router)"}, {rpki: "rpki (cache)"}]
  - type: table
    from: "inet-rpki-rov, FRR 10.4 show rpki prefix-table on edge before and after Task 1"
tables:
  "edge: RPKI/RTR prefix table":
    columns: [prefix, prefix length, max length, origin AS]
    rows:
      - ["203.0.113.0", "24", "24", "65003"]
simulate:
  - caption: "The cache re-reads its file (stayrtr checks every 10 s here), finds a new VRP and sends edge a Serial Notify: a 12-byte tap on the shoulder with no data in it."
    send: [{from: rpki, to: edge, label: "something changed (Serial Notify)", time: "+0 ms", pdu: {proto: RTR Serial Notify, Type: "0"}}]
  - caption: "0.4 ms later edge answers with a Serial Query naming the serial it already has. It asks only for what changed since then."
    send: [{from: edge, to: rpki, label: "what's new since mine? (Serial Query)", time: "+0.4 ms", pdu: {proto: RTR Serial Query, Type: "1"}}]
  - caption: "The cache answers with a Cache Response, then one IPv4 Prefix and End of Data together in one TCP segment, 42 ms later. Only the difference crosses: one VRP, not the whole table."
    send:
      - {from: rpki, to: edge, label: "here it comes (Cache Response)", time: "+1.0 ms"}
      - {from: rpki, to: edge, label: "add 198.51.100.0/24-24 AS65002", time: "+42.6 ms", at: 0.7, pdu: {proto: RTR IPv4 Prefix, Type: "4", Flags: announce, Prefix: 198.51.100.0/24, Max length: "24", Origin AS: "65002"}, tag: [Prefix, Origin AS]}
    tables: {"edge: RPKI/RTR prefix table": {set: [["198.51.100.0", "24", "24", "65002"]]}}
    mark: {"edge: RPKI/RTR prefix table": {"198.51.100.0": ok}}
  - caption: "End of Data closes the update. edge's prefix table now holds two VRPs, and transit's 198.51.100.0/24 turns from N to V in show bgp."
    send: [{from: rpki, to: edge, label: "that's all (End of Data)", time: "+42.6 ms"}]
    mark: {edge: {text: "2 IPv4 VRPs", tone: ok}}
```

```on:edge
show rpki prefix-table
show bgp ipv4 unicast 198.51.100.0/24
```

### What happened

Every version of the cache's data has a **serial number**. When the data changes, the cache sends a
tiny **Serial Notify**. The router replies "I have serial 0", and the cache sends only the
difference: each VRP flagged as announce or withdraw, then **End of Data** with the new serial.
It works like a news feed that only sends you the stories you haven't read.

The serial only makes sense together with the cache's **Session ID**, a number the cache generates when
it starts. The RFC says it binds that cache instance to the sequence of serials it produces, so a router
can restart a failed session knowing its serial still matches the cache's. If the two sides disagree on
the Session ID, the session ends with an Error Report and the router must flush the data it learned from
that cache ([RFC 8210 §5.1](https://www.rfc-editor.org/rfc/rfc8210.html#section-5.1)).

Look for `rpki validation-state: valid` in the `198.51.100.0/24` output: transit's route now has a
matching VRP.

If the session drops, the router keeps its VRPs for a while (the expire interval, 2 hours by
default), so a cache restart doesn't wipe out validation.

```show
title: The cache goes away; the VRPs stay for a while
text: Step through what edge does when its RTR session to rpki drops.
simplifies: The 2-hour expire timer is shortened to one step.
tables:
  "edge: VRP table":
    columns: [prefix, maxLength, origin AS]
    rows: [["203.0.113.0/24", "24", "65003"], ["198.51.100.0/24", "24", "65002"]]
simulate:
  - caption: edge holds two VRPs at serial 1 and keeps labeling routes with them.
    ports: {edge:eth4: {text: "serial 1", tone: ok}}
  - caption: The cache restarts. The RTR session on eth4 drops, but edge keeps its VRPs and goes on validating.
    links: {edge:eth4: down}
    ports: {edge:eth4: {text: "cache down, VRPs kept", tone: warn}}
  - caption: The cache is back within the expire interval. edge reconnects; if the Session ID is unchanged it asks only for changes since serial 1.
    links: {edge:eth4: up}
    send: [{from: edge, to: rpki, label: "Serial Query", color: "#1c7ed6", pdu: {proto: RTR Serial Query, Type: 1, Serial: 1}, tag: [Serial]}]
    ports: {edge:eth4: {text: "serial 1", tone: ok}}
```

```show
title: The cache goes away, in a real run
text: "After Task 2 in a run of this lab: stayrtr on rpki is stopped, then started again 32 s later. What edge printed, by the run's clock."
simplifies: "Four snapshots of show rpki cache-connection and show rpki prefix-table; the 600 s retry and 7200 s expire were not waited out. Timers are FRR's, from show rpki configuration."
scene:
  type: table
  from: "inet-rpki-rov, FRR 10.4 show rpki cache-connection / prefix-table / configuration on edge"
tables:
  "edge: RTR session":
    columns: [item, value]
    rows:
      - [cache, "192.168.9.10:323 (connected)"]
      - [VRPs held, "2"]
      - [203.0.113.0/24 via 65003, valid]
      - [timers, "retry 600 s, expire 7200 s"]
simulate:
  - caption: "08:05:13: the cache program is stopped. It closes the TCP session (a FIN from rpki)."
    mark: {"edge: RTR session": {cache: warn}}
  - caption: "08:05:36: edge shows the cache without '(connected)', but it keeps both VRPs and goes on validating. The bank's route via 65003 is still valid."
    tables: {"edge: RTR session": {set: [[cache, "192.168.9.10:323"]]}}
    mark: {"edge: RTR session": {cache: bad, VRPs held: ok, "203.0.113.0/24 via 65003": ok}}
  - caption: "08:05:45: the cache is back. 43 s later edge still hasn't reconnected: FRR's retry interval here is 600 s. The VRPs stay until expire, 7200 s, after the last good update."
    tables: {"edge: RTR session": {set: [[cache, "back, edge not yet retried"]]}}
    mark: {"edge: RTR session": {timers: info}}
```

```quiz
question: "After Task 1, why does edge learn about the new ROA for 198.51.100.0/24 within seconds, without asking again and again?"
choices:
  - text: "The cache sends a Serial Notify, and edge then asks only for the changes since its serial"
    correct: true
    why: "RTR pushes a tiny notice when the data changes. The router pulls just the difference."
  - text: "edge re-downloads the whole table every second"
    why: "That's what RTR is designed to avoid; full transfers happen only with a Reset Query."
  - text: "The bank's router tells edge over BGP"
    why: "ROAs never travel in BGP; they reach the router only over RTR from the cache."
```

```quiz
question: "In `show rpki prefix-table`, the bank's entry shows `24 - 24`. What does that mean?"
choices:
  - text: "The prefix length is 24 and the maxLength is 24, so only the /24 itself is covered as Valid"
    correct: true
    why: "The first number is the ROA prefix length, the second the longest announcement it allows."
  - text: "The ROA is valid for 24 hours"
    why: "RTR shows lengths here, not times; timers are sent separately in End of Data."
  - text: "Any prefix from /0 to /24 is allowed"
    why: "Shorter prefixes than the ROA's own aren't covered by it at all."
```

## Part 3 — Valid, Invalid, NotFound

### The rules

With VRPs loaded, `edge` labels every route by comparing it to the VRPs that **cover** it (VRPs
whose prefix contains the route's prefix; RFC 6811 §2):

| State | Rule | In this lab |
|---|---|---|
| **Valid** | a covering VRP matches the origin AS, and the route's length ≤ maxLength | `203.0.113.0/24` from 65003 |
| **Invalid** | covering VRPs exist, but none matches | `203.0.113.0/24` from 65004 |
| **NotFound** | no VRP covers the route | `198.51.101.0/24`, and `edge`'s own client Local Area Network (LAN), `192.168.1.0/24` |

```mermaid
flowchart TD
  A[BGP route: prefix + origin AS] --> B{Any VRP covers prefix?}
  B -->|no| C[NotFound]
  B -->|yes| D{Origin AS matches and len <= maxLength?}
  D -->|yes| E[Valid]
  D -->|no| F[Invalid]
```

NotFound is not a failure: it means "nobody has published anything about this". A large share of
the Internet has no ROAs, so NotFound routes must keep working. (The Introduction gives a
measured share.)

```show
title: edge labels every route
text: Step through edge comparing each received route with its two VRPs (203.0.113.0/24-24 AS 65003, 198.51.100.0/24-24 AS 65002).
tables:
  "edge: BGP table":
    columns: [prefix, path, state]
    rows: []
simulate:
  - caption: 203.0.113.0/24 via transit has origin 65003, and a VRP matches both origin and length. Valid.
    send: [{from: transit, to: edge, label: "203.0.113.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65002 65003}, tag: [AS_PATH]}]
    tables: {"edge: BGP table": {set: [["203.0.113.0/24 via transit", "65002 65003", V]]}}
  - caption: The same prefix via rogue has origin 65004. The VRP covers it but doesn't match. Invalid.
    send: [{from: rogue, to: edge, label: "203.0.113.0/24", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004}, tag: [AS_PATH]}]
    tables: {"edge: BGP table": {set: [["203.0.113.0/24 via rogue", "65004", "I, still best"]]}}
  - caption: 198.51.101.0/24 has no covering VRP at all. NotFound, and that's fine.
    send: [{from: transit, to: edge, label: "198.51.101.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.101.0/24, AS_PATH: 65002}, tag: [NLRI]}]
    tables: {"edge: BGP table": {set: [["198.51.101.0/24", "65002", N]]}}
  - caption: The labels change nothing on their own. The Invalid route is still best, and traffic still leaves on eth2.
    send: [{path: [client, edge, rogue, fake], label: "dst 203.0.113.10", color: "#e8590c"}]
```

```on:edge
show bgp ipv4 unicast
```

```vendors
ios-xe:
  cmd: show ip bgp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
```

```text
RPKI validation codes: V valid, I invalid, N Not found
     Network          Next Hop            Metric LocPrf Weight Path
N*>  198.51.101.0/24  10.0.1.1                 0             0 65002 i
I*>  203.0.113.0/24   10.0.3.1                 0             0 65004 i
V*                    10.0.1.1                               0 65002 65003 i
```

```show
title: The three codes in edge's own table
text: Read show bgp ipv4 unicast line by line; the first letter on each line is the ROV state.
simplifies: Three routes of edge's table; the header lines above the legend are left out.
scene: {type: terminal, host: "edge", prompt: "#", from: "inet-rpki-rov, FRR 10.4 show bgp ipv4 unicast after Task 1"}
simulate:
  - caption: "198.51.101.0/24 has no VRP covering it: N, NotFound. It is still best (>), and that is fine: most prefixes have no ROA."
    run:
      cmd: show bgp ipv4 unicast
      out: |
        RPKI validation codes: V valid, I invalid, N Not found
             Network          Next Hop            Metric LocPrf Weight Path
        N*>  198.51.101.0/24  10.0.1.1                 0             0 65002 i
      hl: {"N*>  198.51.101.0/24": info}
  - caption: "The hijack from rogue, origin 65004, is covered by the bank's VRP but doesn't match it: I, Invalid. Yet it is still marked best (>), one AS shorter than the real path."
    run:
      out: "I*>  203.0.113.0/24   10.0.3.1                 0             0 65004 i"
      hl: {"I*>": bad}
  - caption: "The bank's real path via transit ends in 65003, matching the VRP: V, Valid. It is a candidate (*) but not best. The labels change nothing until a policy acts on them."
    run:
      out: "V*                    10.0.1.1                               0 65002 65003 i"
      hl: {"V*": ok, "65002 65003": ok}
```

**Predict:** the hijack is now labeled Invalid. What does `client` get from the bank?

```bash on:client
curl -s -m 3 http://203.0.113.10/
```

Still `hello from fake`. Look at the flags: `I*>` is Invalid, and still best.

### Why labeling isn't enough

Validation only attaches a label; it never changes path selection by itself. That is deliberate.
RFC 8481 §5 says routers must "set state, don't act": what to do with the label is the operator's
policy.

Leaving the choice to you also makes a careful rollout possible. A mistaken ROA turns a legitimate route
Invalid, and a router that acted by itself would cut that network off at once. So the deployment guidance
allows an easier start: until the community trusts the RPKI data, a router may accept Invalid routes at a
low preference ([RFC 7115 §5](https://www.rfc-editor.org/rfc/rfc7115.html#section-5)). The same section warns that
this alone doesn't stop a more-specific hijack, which the next fold explains.

The common policy today: **drop Invalid, accept Valid and NotFound**.

<details class="deeper"><summary>Going deeper: why "set state, don't act" was written down</summary>

**Why "set state, don't act" was written down.** The rule was spelled out in 2018 because some
products had been applying a policy nobody configured
([RFC 8481 §1](https://www.rfc-editor.org/rfc/rfc8481.html#section-1)).

</details>

<details class="deeper"><summary>Going deeper: why "lower the preference of Invalid" doesn't stop sub-prefix hijacks</summary>

Some networks, instead of dropping Invalid routes, give them a low LOCAL_PREF so they lose to any
Valid or NotFound path for the same prefix. That protects against a mistaken ROA cutting off a real
network. But it only works when another path *for the same prefix* exists.

A hijacker's /25 has no competitor: the real owner announces only the /24. BGP keeps the /25 as the
only (and so best) /25, installs it, and longest prefix match sends the traffic there. The low
preference never mattered. Dropping is what defeats a more-specific hijack, which is why dropping
Invalid is the common policy (and why Part 4's /25 needs the drop from Task 2).

The operating guidance saw this coming. It says accepting Invalid routes, however low their preference,
"will often be the equivalent of treating them as fully Valid", and gives a more-specific prefix as the
example ([RFC 7115 §5](https://www.rfc-editor.org/rfc/rfc7115.html#section-5)).

FRR offers the three states as route-map matches, `match rpki valid`, `match rpki invalid` and
`match rpki notfound`, so either policy is one sequence. A cautious rollout is: first match Invalid
and only count or log it, look at what would be dropped, then switch to deny.

</details>

**Task 2.** Apply that policy to both external BGP (eBGP) neighbors:

```on:edge
configure terminal
route-map FROM-PEERS deny 10
 match rpki invalid
exit
route-map FROM-PEERS permit 20
exit
router bgp 65001
 address-family ipv4 unicast
  neighbor 10.0.1.1 route-map FROM-PEERS in
  neighbor 10.0.3.1 route-map FROM-PEERS in
 exit-address-family
end
```

FRR applies the new inbound route-map a few seconds later. Wait a moment, then look:

```on:edge
show bgp ipv4 unicast 203.0.113.0/24
```

```vendors
ios-xe:
  cmd: |
    route-map FROM-PEERS deny 10
     match rpki invalid
    route-map FROM-PEERS permit 20
    router bgp 65001
     address-family ipv4
      neighbor 10.0.1.1 route-map FROM-PEERS in
      neighbor 10.0.3.1 route-map FROM-PEERS in
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-origin-as-0.html
junos:
  cmd: |
    set policy-options policy-statement validation term invalid from protocol bgp
    set policy-options policy-statement validation term invalid from validation-database invalid
    set policy-options policy-statement validation term invalid then reject
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp_origin_validation.html
```

```bash on:client
curl -s -m 3 http://203.0.113.10/
traceroute -n -q1 -w1 203.0.113.10
```

### What happened

The route-map dropped the Invalid path as it came in, leaving the Valid path via `transit` as the
only one. The client now gets `hello from web`. The hijacker's announcement still reaches `edge`;
it just isn't believed. You can see it in what rogue sent
(`show bgp ipv4 unicast neighbors 10.0.3.1 received-routes`), which works because `edge` keeps a
copy of each neighbor's raw routes (`soft-reconfiguration inbound`).

That copy does more than help you debug. ROAs change, so a route dropped today may be Valid tomorrow. A router
that threw it away would have to ask the neighbor to send everything again. Some early ROV routers did
that to every neighbor whenever the data changed, and it was disruptive enough that peerings were
ended over it ([RFC 9324 §3](https://www.rfc-editor.org/rfc/rfc9324.html#section-3)).

Implementations are now required to be able to keep the routes ROV drops, behind a global switch the
operator sets ([RFC 9324 §4](https://www.rfc-editor.org/rfc/rfc9324.html#section-4)). The cost is memory.

```show
title: The FROM-PEERS route-map drops Invalid
text: Step through rogue's hijack meeting edge's inbound policy after Task 2.
tables:
  "edge: 203.0.113.0/24":
    columns: [next hop, path, state]
    rows: []
simulate:
  - caption: rogue's announcement still arrives on eth2 and is stored as received, but route-map FROM-PEERS sequence 10 matches rpki invalid and denies it.
    send: [{from: rogue, to: edge, label: "203.0.113.0/24", color: "#c92a2a", drop: "match rpki invalid", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004, NEXT_HOP: 10.0.3.1}, tag: [AS_PATH]}]
    ports: {edge:eth2: {text: "deny Invalid", tone: ok}}
  - caption: transit's Valid route passes sequence 20 and is the only path left.
    send: [{from: transit, to: edge, label: "203.0.113.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65002 65003, NEXT_HOP: 10.0.1.1}, tag: [AS_PATH]}]
    tables: {"edge: 203.0.113.0/24": {set: [["10.0.1.1", "65002 65003", "V, best"]]}}
  - caption: The client's request now leaves edge on eth1 and reaches the real web server.
    send: [{path: [client, edge, transit, bank, web], label: "dst 203.0.113.10", color: "#2b8a3e"}]
```

```quiz
question: "After Task 1, edge labeled rogue's route Invalid, yet the client still reached fake. Why?"
choices:
  - text: "Validation only attaches a label; nothing drops Invalid routes until a policy says so"
    correct: true
    why: "RFC 8481 §5 says a router sets the state and leaves what to do with it to the operator's policy."
  - text: "The RTR session wasn't up yet"
    why: "The I flag in the table shows the VRPs were loaded and used."
  - text: "Invalid routes are preferred over Valid ones"
    why: "The label plays no part in best path; rogue won on AS path length, as before."
```

```quiz
question: "With `match rpki invalid` denying routes, what happens to 198.51.101.0/24, which has no ROA?"
choices:
  - text: "It's NotFound, so it passes sequence 20 and stays usable"
    correct: true
    why: "Only Invalid is denied. Dropping NotFound would cut off the large part of the Internet with no ROAs."
  - text: "It's dropped, because it has no ROA"
    why: "Having no ROA makes it NotFound, not Invalid."
  - text: "It becomes Valid once the policy is applied"
    why: "Policy doesn't change the state; only a matching VRP can make it Valid."
```

## Part 4 — Longer prefixes, and what ROV can't stop

### The more-specific trick

Routers forward on the **longest matching prefix**. A /25 beats a /24, whatever its AS path or
local preference. That's how the 2008 hijack won: the attacker announced something more specific
than the real owner's route.

**Predict:** if `rogue` announces `203.0.113.0/25`, what label does it get? Will `client` follow it?

**Task 3.** Play the attacker. On `rogue`, announce the /25:

```on:rogue
configure terminal
ip route 203.0.113.0/25 eth2
router bgp 65004
 address-family ipv4 unicast
  network 203.0.113.0/25
 exit-address-family
end
```

```on:edge
show bgp ipv4 unicast neighbors 10.0.3.1 received-routes
show bgp ipv4 unicast 203.0.113.0/25
```

```text
 *> 203.0.113.0/25   10.0.3.1                 0             0 65004 i
% Network not in table
```

`edge` received the /25 and refused it. The bank's ROA covers it, but the ROA's maxLength is 24,
so *no* origin is allowed to announce a /25. The route is Invalid even before anyone compares the
AS. That's why a ROA should be exactly as long as what you announce. A loose maxLength (say /24-28)
would let an attacker announce your /25s too (RFC 9319).

The field was meant as a shorthand, so that one entry could cover many prefixes. In practice it was often
set too loosely: of the prefixes in ROAs that used it in June 2017, 84% were open to exactly this attack
([RFC 9319 §4](https://www.rfc-editor.org/rfc/rfc9319.html#section-4)). An unannounced prefix is the attacker's best target, because no genuine route
competes with the false one. With a tight ROA the attacker has to announce the whole /24 instead, where the
bank's own route is a rival and forging the origin adds one AS to the false path
([RFC 9319 §3](https://www.rfc-editor.org/rfc/rfc9319.html#section-3)).

```show
title: A /25 beats a /24, unless ROV stops it
text: Step through rogue's more-specific announcement after Task 3.
tables:
  "edge: routes for 203.0.113.10":
    columns: [prefix, path, state]
    rows: [["203.0.113.0/24", "65002 65003", "V, best"]]
simulate:
  - caption: rogue announces 203.0.113.0/25. Without ROV, longest match would send traffic for 203.0.113.10 to it whatever the AS path says.
    send: [{from: rogue, to: edge, label: "203.0.113.0/25", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/25, AS_PATH: 65004, NEXT_HOP: 10.0.3.1}, new: [NLRI], tag: [NLRI, AS_PATH]}]
  - caption: The bank's VRP covers the /25 but allows nothing longer than /24. Invalid, so FROM-PEERS denies it before it can reach the routing table.
    send: [{from: rogue, to: edge, label: "203.0.113.0/25", color: "#c92a2a", drop: "Invalid: /25 > maxLength 24", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/25, AS_PATH: 65004}, tag: [NLRI]}]
    ports: {edge:eth2: {text: "/25 Invalid", tone: ok}}
  - caption: The only route left is the bank's /24, and the client still reaches web.
    send: [{path: [client, edge, transit, bank, web], label: "dst 203.0.113.10", color: "#2b8a3e"}]
```

### A smarter attacker

ROV checks one thing: **the last AS in the path**. Anything before it is unchecked. So what if
`rogue` simply writes the bank's AS at the end of its own announcement?

Try it (this is exploration, not a graded task):

```on:rogue
configure terminal
route-map FORGE permit 10
 set as-path prepend 65003
exit
router bgp 65004
 address-family ipv4 unicast
  neighbor 10.0.3.0 route-map FORGE out
 exit-address-family
end
clear bgp ipv4 unicast 10.0.3.0 soft out
```

```on:edge
show bgp ipv4 unicast 203.0.113.0/24
```

The forged path `65004 65003` is now **Valid**: same origin, same length. It ties with the real
path on AS-path length and loses only on a late tie-breaker ("Older Path"). Bounce the transit
session so the forged path becomes the older one, then ask the bank again:

```on:edge
clear bgp ipv4 unicast 10.0.1.1
```

```bash on:client
sleep 10; curl -s -m 3 http://203.0.113.10/
```

`hello from fake`, with ROV fully deployed. The forged /25, by contrast, is still dropped: tight
maxLength defeats the forged sub-prefix even when the origin looks right.

```show
title: The forged origin gets through
text: Step through rogue prepending 65003 with route-map FORGE.
tables:
  "edge: 203.0.113.0/24":
    columns: [next hop, path, state]
    rows: [["10.0.1.1", "65002 65003", "V, best"]]
simulate:
  - caption: rogue now sends path 65004 65003. ROV looks only at the last AS, 65003, which matches the ROA. Valid.
    send: [{from: rogue, to: edge, label: "path 65004 65003", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004 65003, NEXT_HOP: 10.0.3.1}, new: [AS_PATH], tag: [AS_PATH]}]
    tables: {"edge: 203.0.113.0/24": {set: [["10.0.3.1", "65004 65003", "V"]]}}
    ports: {edge:eth2: {text: "Valid", tone: warn}}
  - caption: Both paths are two ASes long. After the transit session is cleared, the forged path is the older one and wins the tie-break.
    links: {edge:eth1: down}
    tables: {"edge: 203.0.113.0/24": {set: [["10.0.3.1", "65004 65003", "V, best: older"], ["10.0.1.1", "65002 65003", "V"]]}}
  - caption: With ROV fully deployed, the client's request leaves on eth2 and fake answers again.
    links: {edge:eth1: up}
    send: [{path: [client, edge, rogue, fake], label: "dst 203.0.113.10", color: "#e8590c"}]
```

### What happened

```mermaid
flowchart TD
  A["rogue sends 203.0.113.0/25 (AS 65004)"] --> B["len > maxLength 24 -> Invalid -> Dropped"]
  C["rogue forges 203.0.113.0/24 (65004 65003)"] --> D["Last AS is 65003, len 24 -> Valid -> Accepted"]
```

ROV answers "is this origin allowed?", not "is this path real?". It stops accidents and lazy
hijacks. It does not stop a determined attacker who forges the origin.

Its authors said so from the start. The specification warns that an attacker "need only prepend" the
valid origin AS, and describes ROV as protection against misconfiguration more than true security
([RFC 6811 §6](https://www.rfc-editor.org/rfc/rfc6811.html#section-6)). What it offered in return was easy adoption: it was designed
to run on existing routers without significant hardware upgrades
([RFC 7115 §1](https://www.rfc-editor.org/rfc/rfc7115.html#section-1)). Checking the rest of the path is the job of newer work:

- **Autonomous System Provider Authorization (ASPA):** each AS publishes its upstream providers,
  so impossible paths stand out.
- **BGPsec** (RFC 8205): every AS signs the path. It is rarely deployed.

Before you verify, undo the forgery on `rogue`. Put its original export policy `ALL` back in place
of `FORGE`. You replace it rather than just removing `FORGE`: a neighbor has one outbound
route-map, and with none at all FRR exports nothing to an eBGP peer (RFC 8212). `rogue`'s /24 is
back to origin 65004, which is Invalid, so `edge` drops it and forwards through `transit` again:

```on:rogue
configure terminal
router bgp 65004
 address-family ipv4 unicast
  neighbor 10.0.3.0 route-map ALL out
 exit-address-family
exit
no route-map FORGE
end
clear bgp ipv4 unicast 10.0.3.0 soft out
```

```bash on:client
sleep 5; curl -s -m 3 http://203.0.113.10/
```

<details class="deeper"><summary>Going deeper: why BGPsec never took off, and what ASPA does instead</summary>

BGPsec (RFC 8205) replaces AS_PATH with a chain of signatures: each AS signs the path plus the next
AS it sends to, with a key the RPKI certifies. A forged `65004 65003` fails at once, because AS 65003
never signed a hop towards AS 65004.

**Signing the whole path.** The idea of BGPsec is older than the name. An earlier design, Secure BGP, also had each AS sign the path, and it met the
same objections about computing load and piecemeal rollout. The Internet Engineering Task Force (IETF)
began BGPsec in 2011 and published it in 2017 ([Huston, 2021](https://blog.apnic.net/2021/07/09/a-survey-on-securing-inter-domain-routing-part-2/)).

In 2025, researchers testing BGPsec reported no production deployment
([test report, 2025](https://blog.apnic.net/2025/05/23/bgpsec-could-you-run-it-if-you-wanted-to/)).
They and an earlier survey ([Huston, 2021](https://blog.apnic.net/2021/07/09/a-survey-on-securing-inter-domain-routing-part-2/))
point to the same costs, which follow from the design:

- Every update message carries one prefix (no packing, RFC 8205 §4.1).
- Every hop adds a signature segment: an Elliptic Curve Digital Signature Algorithm (ECDSA) P-256
  signature (RFC 8208), plus a 20-byte key identifier.
- Every router must verify the whole chain on every change: one check per hop, for every prefix in
  the table.

Protection is also all or nothing along a path. If one AS in the middle lacks BGPsec, the route
falls back to plain BGP.

None of this was careless. The one-prefix rule exists because a signature covers exactly what was signed.
If an AS passed on only some prefixes from a signed group, the signature would break ([RFC 8205 §4.1](https://www.rfc-editor.org/rfc/rfc8205.html#section-4.1)).
Listing the dropped ones would repair it, but would also reveal what that AS filtered, so the designers
accepted the slower updates instead ([RFC 8374 §2.2.2](https://www.rfc-editor.org/rfc/rfc8374.html#section-2.2.2)). They also expected routers to need
"significantly upgraded hardware" ([RFC 8374 §9.4](https://www.rfc-editor.org/rfc/rfc8374.html#section-9.4)).

The last cost is about incentives. Early adopters are protected only inside a connected group of ASes
that all run BGPsec ([RFC 8205 §7.9](https://www.rfc-editor.org/rfc/rfc8205.html#section-7.9)). A network that upgrades alone gains almost nothing.

ASPA trades strength for deployability. Nothing in BGP changes. Each AS publishes one signed list
of its providers, and receivers check that each hop in the path could be a customer-to-provider
step. It catches the forged `65004 65003` if AS 65003 published an ASPA without 65004 in it. `inet-aspa` builds it.

</details>

```quiz
question: "rogue announces 203.0.113.0/25 with origin 65004. Which check makes it Invalid first?"
choices:
  - text: "The length: /25 is longer than the ROA's maxLength 24, so no origin could make it Valid"
    correct: true
    why: "A covering VRP must match both origin and length. With maxLength 24, every /25 fails before the origin matters."
  - text: "The origin: 65004 isn't 65003"
    why: "The origin is also wrong, but even 65003 announcing the /25 would be Invalid."
  - text: "Nothing: more specifics are always NotFound"
    why: "The /24 VRP covers the /25, so it gets Valid or Invalid."
```

```quiz
question: "rogue sends 203.0.113.0/24 with path 65004 65003. Why does ROV call it Valid?"
choices:
  - text: "ROV checks only the last AS and the length, and both match the ROA"
    correct: true
    why: "Nothing checks that AS 65004 is really connected to AS 65003. That's the gap ASPA closes."
  - text: "Prepending makes a route Valid"
    why: "Prepending only changes the path; it is Valid because the forged last AS happens to match."
  - text: "The RTR session dropped"
    why: "The VRPs are still loaded; ROV did its job, which simply doesn't cover the path."
```

```quiz
question: "Which defense still works against rogue's forged origin on a /25?"
choices:
  - text: "A tight maxLength 24, which makes any /25 Invalid whatever its origin"
    correct: true
    why: "A forged origin fixes the origin check but not the length check."
  - text: "Nothing, because the origin is forged"
    why: "The lab shows the forged /25 is still dropped."
  - text: "A looser maxLength 28"
    why: "That would make the forged /25 Valid and let longest match win."
```

## Implementation notes

- **Labels update, decisions may not.** In a test run, a VRP was changed *after* the initial
  sync: the ROA for `198.51.100.0/24` was edited to a different AS.
  - FRR 10.4 updated the route's label to `invalid`
    within seconds. The route stayed installed, though, until `clear bgp ipv4 unicast 10.0.1.1 soft
    in` re-ran the inbound route-map.
  - That happened even with soft-reconfiguration enabled, which the FRR docs say is required for
    revalidation. The initial sync behaved correctly.
  - After changing ROAs in a lab, re-run inbound policy and check. In production, verify how your
    platform behaves before relying on it.
- **Validation is off the data path.** FRR validates in bgpd's `rpki` module (`bgpd -M rpki`). With
  no cache connected, every route is NotFound, so a dead cache fails open, not closed.
  If you'd rather fail closed, FRR 10.5 and later add `neighbor X rpki strict`, which keeps a
  session down until the cache is connected. FRR 10.4, the version in this lab, doesn't have it.
- **Port.** The Internet Assigned Numbers Authority (IANA) assigns tcp/323 to RTR ([RFC 8210 §9](https://www.rfc-editor.org/rfc/rfc8210.html#section-9)). It is a privileged port, so Routinator's
  documentation uses 3323 in its examples to avoid running as root
  ([Routinator: RTR service](https://routinator.docs.nlnetlabs.nl/en/stable/rtr-service.html)). stayrtr's default bind is
  port 8282 ([stayrtr source](https://github.com/bgp/stayrtr/blob/master/cmd/stayrtr/stayrtr.go)).

## Summary

- Plain BGP compares path quality, never legitimacy. A hijacker wins with a shorter AS path, or with a more specific prefix.
- A ROA is a signed statement of three facts: a prefix, a maximum length and the origin AS allowed to announce it.
- A validator checks the signatures, and the router receives only plain VRPs over RTR. You connected edge to a cache, then published a second ROA and saw it arrive as a small update.
- ROV labels each route Valid, Invalid or NotFound. NotFound means that nobody has published a ROA covering the prefix, so those routes must keep working.
- The label changes nothing by itself. rogue's Invalid route stayed best until you applied a route-map that denies Invalid, and then the client reached the bank's real server.
- A tight maximum length makes every longer prefix Invalid. That stopped rogue's /25, whatever origin it claimed.
- ROV checks only the last AS in the path. When rogue added the bank's AS to the end of its own announcement, the forged route was Valid and the client reached the fake server again.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Origin AS | The rightmost AS in the AS path: the network claiming to hold the prefix | Why BGP trusts the origin AS |
| Resource Public Key Infrastructure (RPKI) | A public, signed register of who holds which addresses and who may announce them | Who may originate a prefix: the RPKI and ROAs |
| Route Origin Authorization (ROA) | A signed statement that binds a prefix, a maximum length and an origin AS | Who may originate a prefix: the RPKI and ROAs |
| Maximum length (maxLength) | The longest prefix length a ROA allows | Who may originate a prefix: the RPKI and ROAs |
| Validator | The program that downloads the RPKI and checks every signature and expiry date | From signatures to a flat list: validators and VRPs |
| Validated ROA Payload (VRP) | One plain record: prefix, maximum length, origin AS | From signatures to a flat list: validators and VRPs |
| RPKI-to-Router (RTR) protocol | The protocol a cache uses to hand VRPs to routers, over TCP port 323 | Delivering VRPs over the RTR protocol |
| Serial number | The version number of the cache's data, used to ask only for changes | Delivering VRPs over the RTR protocol |
| Route origin validation (ROV) | Comparing a route's prefix and origin AS with the VRPs that cover it | The three validation states |
| NotFound | The state of a route that no VRP covers | The three validation states |
| Invalid | The state of a route that is covered by a VRP but matches none | The three validation states |
| Forged origin | A hijacker writes the owner's AS at the end of its own path, so the route is Valid | A smarter attacker |

## Verify

```console
labctl check inet-rpki-rov
```

## Further consideration

1. Dropping Invalid is widely deployed, but some networks instead lower the local preference of
   Invalid routes. What failure is each choice protecting against, and which would you pick for a
   transit network versus an enterprise edge?
2. Your validator stops updating, and its VRPs go stale for three days. What breaks, for whom, and
   how would you notice? How many independent validators or caches would you run, and why?
3. A customer asks you to originate their /22 from your AS during a migration. What has to happen
   in the RPKI, in what order, so that nothing goes Invalid mid-cutover?
4. ROV stops origin hijacks; ASPA aims at route leaks and forged paths. What does ASPA need from
   your upstreams and customers before it protects you, and what does partial deployment buy?

## Reference

- [RFC 6480](https://www.rfc-editor.org/rfc/rfc6480.html): the RPKI architecture, RIR certificates and ROAs (Part 2)
- [RFC 9582](https://www.rfc-editor.org/rfc/rfc9582.html): the ROA profile, origin AS, prefixes and maxLength (Part 2; obsoletes RFC 6482)
- [RFC 8210 §5](https://www.rfc-editor.org/rfc/rfc8210.html#section-5) and [§8](https://www.rfc-editor.org/rfc/rfc8210.html#section-8): RTR v1 PDUs (Serial Notify, Serial/Reset Query, Cache Response, Prefix, End of Data) and the start-up and incremental exchanges (Part 2)
- [RFC 6811 §2](https://www.rfc-editor.org/rfc/rfc6811.html#section-2): covering VRPs and the Valid / Invalid / NotFound rules (Part 3)
- [RFC 8481 §5](https://www.rfc-editor.org/rfc/rfc8481.html#section-5): set state, don't act; policy belongs to the operator (Part 3)
- [RFC 9319 §5](https://www.rfc-editor.org/rfc/rfc9319.html#section-5) (BCP 185): use minimal ROAs and avoid maxLength; the forged-origin sub-prefix hijack (Part 4)
- [RFC 8205 §4.1, §4.4](https://www.rfc-editor.org/rfc/rfc8205.html): BGPsec path validation, one prefix per update, falling back to AS_PATH (Part 4)
- [RFC 8208](https://www.rfc-editor.org/rfc/rfc8208.html): BGPsec algorithms, ECDSA P-256 (Part 4)
- [RFC 8210 §9, §10](https://www.rfc-editor.org/rfc/rfc8210.html#section-9): RTR transports and security; several caches with preference (Going deeper: production pipeline)
- [Routinator manual page](https://routinator.docs.nlnetlabs.nl/en/stable/manual-page.html): 600-second default refresh, built-in RTR server, `json` output with a `roas` member (Going deeper: production pipeline); other validators (Introduction): [rpki-client](https://www.rpki-client.org/), [Fort](https://github.com/NICMx/FORT-validator)
- [FRR 10.4.1 `bgp_route.h`](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_route.h): status, origin and RPKI code legends (Going deeper: status codes)
- [FRR: Prefix Origin Validation Using RPKI](https://docs.frrouting.org/en/latest/bgp.html#prefix-origin-validation-using-rpki): `rpki cache`, `match rpki`, show commands, soft-reconfiguration requirement (Tasks 1–2, Implementation notes)
- [stayrtr](https://github.com/bgp/stayrtr): the RTR cache used on `rpki`
- [FRR RPKI documentation, stable/10.5](https://github.com/FRRouting/frr/blob/stable/10.5/doc/user/rpki.rst): `neighbor PEER rpki strict` (absent from stable/10.4) (Implementation notes)
- RIPE NCC, [YouTube hijacking: A RIPE NCC RIS case study](https://www.ripe.net/about-us/news/youtube-hijacking-a-ripe-ncc-ris-case-study/) (2008): the hijack in Part 1
- [RFC 4272 §2, §3](https://www.rfc-editor.org/rfc/rfc4272.html#section-3): BGP's missing authority check, and why session protection doesn't replace it (Concepts)
- [RFC 6480 §2, §3](https://www.rfc-editor.org/rfc/rfc6480.html#section-2): certificates that mirror address allocation, and why ROAs are separate (Concepts)
- [RFC 7115 §1, §3, §5](https://www.rfc-editor.org/rfc/rfc7115.html): designed for existing routers, keeping cryptography off the router, NotFound during rollout, low preference versus dropping, checking before dropping (Concepts, Part 3)
- [RFC 6483 §4](https://www.rfc-editor.org/rfc/rfc6483.html#section-4): AS 0 ROAs mark space as not to be routed (Concepts)
- [RFC 8210 §1](https://www.rfc-editor.org/rfc/rfc8210.html#section-1): RTR designed to be usable on much of the current generation of ISP routers (Concepts)
- [Routinator: RTR service](https://routinator.docs.nlnetlabs.nl/en/stable/rtr-service.html): why its examples use port 3323 instead of 323 (Implementation notes); stayrtr's default bind (port 8282) is in its [source](https://github.com/bgp/stayrtr/blob/master/cmd/stayrtr/stayrtr.go)
- [RFC 8210 §4, §5.1, §6](https://www.rfc-editor.org/rfc/rfc8210.html#section-4): serials and notify as a hint, Session ID, who sets the timers (Concepts, Part 2)
- [RFC 6811 §6](https://www.rfc-editor.org/rfc/rfc6811.html#section-6) and [RFC 8481 §1](https://www.rfc-editor.org/rfc/rfc8481.html#section-1): the limits of origin validation; why the clarification was written (Part 4, Going deeper: why "set state, don't act" was written down)
- [RFC 9324 §3, §4](https://www.rfc-editor.org/rfc/rfc9324.html#section-3): keeping dropped routes instead of asking neighbors to resend (Part 3)
- [RFC 9319 §3, §4](https://www.rfc-editor.org/rfc/rfc9319.html#section-3): why an unannounced prefix is the better target; the June 2017 measurements (Part 4)
- [RFC 8205 §7.9](https://www.rfc-editor.org/rfc/rfc8205.html#section-7.9) and [RFC 8374 §2.2.2, §9.4](https://www.rfc-editor.org/rfc/rfc8374.html): BGPsec partial deployment; its design choices, one prefix per update and new hardware (Going deeper: BGPsec)
- D. Madory and J. Snijders, [RPKI ROV deployment reaches major milestone](https://blog.apnic.net/2024/05/08/rpki-rov-deployment-reaches-major-milestone/), APNIC Blog, 2024: a majority of IPv4 routes with ROAs (Introduction)
- G. Huston, [A survey on securing inter-domain routing: Part 2](https://blog.apnic.net/2021/07/09/a-survey-on-securing-inter-domain-routing-part-2/), APNIC Blog, 2021: Secure BGP, BGPsec's history and costs (Going deeper: BGPsec)
- [BGPsec: could you run it if you wanted to?](https://blog.apnic.net/2025/05/23/bgpsec-could-you-run-it-if-you-wanted-to/), APNIC Blog, 2025: no production deployment, and the reasons (Going deeper: BGPsec)
