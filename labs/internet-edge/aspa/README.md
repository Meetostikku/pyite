# Path validation with ASPA

## Introduction

**What it is.** Autonomous System Provider Authorization (ASPA) lets each Autonomous System (AS)
publish a signed list of its providers. A router that receives a route can then check the path hop
by hop: could each step really be a customer sending its routes up to one of its providers?

**The problem it solves.** Route Origin Validation (ROV) checks only the last AS in a path, and the
Only to Customer (OTC) attribute catches a leak only if a network along the path deployed Border
Gateway Protocol (BGP) roles and stamped the route. A path forged to end in the right origin, or a
leak nobody stamped, gets through. Part 1 shows two such routes that ROV calls Valid.

**Where ASPA came from.** `inet-rpki-rov` and `inet-reading-rpki-and-leaks` told the story of the
signed records ASPA builds on. A. Azimov and
E. Bogomazov of Qrator Labs, with R. Bush, K. Patel and J. Snijders, published the first draft in June 2018.
They argued that an attacker could sidestep BGPsec anyway, by downgrading to plain BGP-4
([first draft §1](https://www.ietf.org/archive/id/draft-azimov-sidrops-aspa-verification-00.txt)).

**Where this lab fits.** This lab comes near the end of the Internet edge module, after
`inet-ipv6-edge`, and closes the routing-security thread that `inet-rpki-rov` and
`inet-route-leaks` began. `inet-troubleshooting-2` comes next.

## Before you start

- `inet-rpki-rov`: how Route Origin Authorizations (ROAs) say who may originate a prefix, how a Resource Public Key Infrastructure (RPKI) cache sends them to a router over the RPKI-to-Router (RTR) protocol, and what Valid / Invalid / NotFound mean.
- `inet-route-leaks`: what customers, peers and providers are, which routes may go to whom (valley-free export), and how the Only to Customer (OTC) attribute catches a leak.
- From those labs: how local preference ranks routes, and how an inbound route-map drops them.

## Scenario

You run `edge`, Autonomous System (AS) 65001. You buy transit from `transit` (AS 65002), you peer
with `rogue` (AS 65004), and you sell transit to `cust` (AS 65010), which also buys from
`transit`. Your users (`client`) bank at AS 65003, whose server is `203.0.113.10`.

You already run Route Origin Validation (ROV) on your Border Gateway Protocol (BGP) sessions, from
`inet-rpki-rov`, and every Invalid route is dropped. Yet `edge` hears the bank's prefix three ways, and two of them are bad: `cust` is leaking
it, and `rogue` is forging a path to it. ROV calls all three Valid.

Your job: check each path hop by hop against **Autonomous System Provider Authorization (ASPA)**
records, and make `edge` act on the result.

**This lab simulates ASPA.** FRR 10.4 can't fetch or check ASPA records (see Implementation
notes). The records live in a file on `rpki`, a small tool there works the verification, and
`edge` enforces the verdict with ordinary AS-path filters generated from the records. The leak, the
forgery and the filtering are all real.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | you (FRR) | 65001 | lo `10.255.0.1`; eth1 `10.0.1.0/31` → transit; eth2 `10.0.3.0/31` → rogue; eth3 `10.0.4.0/31` → cust; eth4 `192.168.1.1/24` → client; eth5 `192.168.9.1/24` → rpki |
| `transit` | your provider, and cust's and bank's (FRR) | 65002 | lo `10.255.0.2`; eth1 `10.0.1.1/31`; eth2 `10.0.2.0/31` → bank; eth3 `10.0.5.0/31` → cust |
| `bank` | the bank's router (FRR) | 65003 | lo `10.255.0.3`; eth1 `10.0.2.1/31`; eth2 `203.0.113.1/24` → web; originates `203.0.113.0/24` |
| `cust` | your multihomed customer (FRR) | 65010 | lo `10.255.0.10`; eth1 `10.0.4.1/31`; eth2 `10.0.5.1/31`; originates `192.0.2.0/24` |
| `rogue` | a peer with bad intentions (FRR) | 65004 | lo `10.255.0.4`; eth1 `10.0.3.1/31`; announces `203.0.113.0/24` with a forged path |
| `web` | the bank's server | | `203.0.113.10` |
| `client` | your users | | `192.168.1.10` |
| `rpki` | RPKI cache (stayrtr), plus `aspa-verify` and `aspa-filters` | | `192.168.9.10`, RTR on tcp/323 |

`edge` sets local preference by relationship: customer 200, peer 150, provider 100.

## Concepts for this lab

For the foundation on RPKI, ROV and Request for Comments (RFC) 9234 route-leak defense, read
`inet-reading-rpki-and-leaks`. Everything specific to **ASPA** path verification is taught here.

### Why ROV and OTC still leave gaps

**The plain idea.** ROV (RFC 6811) checks *who originated* a prefix. It never checks *how the
route got to you*. It looks only at the **rightmost** AS in `AS_PATH`. So two major attacks pass
ROV as **Valid**:

- **Forged-origin hijack:** an attacker (AS 65004) appends the victim's real origin AS (65003) at
  the end of its announcement (`65004 65003`). The origin matches the ROA, so ROV sees nothing
  wrong, even though AS 65004 has no link to AS 65003.
- **Unstamped route leak:** a multihomed customer leaks a provider's route to another provider.
  RFC 9234's OTC attribute catches this *only* if an upstream or peer along the path deployed BGP
  roles and stamped the route.

**ASPA** goes after both gaps. Each AS publishes a signed list of its providers. With those lists, a
receiver can check *every customer-to-provider hop* in the path. It spots forged origins and
unstamped leaks without relying on routers along the way to stamp OTC.

### Why a list of providers, and not a signed path

The obvious fix is to have every AS sign the path as the route passes. That exists: BGPsec (RFC 8205). It
proves the route really traveled the path shown, but the proof only reaches from the origin to the AS
before the first one that doesn't take part ([RFC 8205 §7.9](https://www.rfc-editor.org/rfc/rfc8205.html#section-7.9)). The verification draft adds that BGPsec does not
detect route leaks ([Appendix B.3](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#appendix-B.3)). The draft gives no reason; the lesson's own reading is that every AS
on a leaked path really did pass the route on, so a signed path is still a leaked one.

ASPA asks an easier question. Instead of "did this route take this path?", it asks "could it have, given who
buys transit from whom?". The BGPsec designers had considered checking paths against signed relationships
and turned it down: it can show that a path is "plausible", but never that it is definitely valid
([RFC 8374 §9.5](https://www.rfc-editor.org/rfc/rfc8374.html#section-9.5)).

ASPA accepts that weaker answer, and the current draft stresses that it also helps networks that adopt it
early ([Appendix C](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#appendix-C)).

### ASPA signed objects and RTR version 2

An **ASPA record** (`draft-ietf-sidrops-aspa-profile`) is a cryptographically signed RPKI object.
A **Customer AS** publishes it, listing its authorized **Provider ASes**: its upstream transit
providers.

- Publishing a record reveals nothing about your customers or peers.
- It protects your own prefixes at once, wherever ASPA validation runs.
- A transit-free (Tier-1) network has no upstream providers. It publishes **`AS 0`** as its only
  provider entry, which says that no AS may legitimately appear above it as a provider.

RPKI validators check ASPA signatures. They hand the resulting `(customer_asid, providers[])`
records to routers over **RTR version 2** (`draft-ietf-sidrops-8210bis`, ASPA Protocol Data Unit (PDU) type `11`).
FRR 10.4 speaks only RTR version 1. So this lab runs the exact verification algorithm on `rpki`
(`aspa-verify`), and enforces the upstream verdict on `edge` with generated AS-path filters.

```figure
type: header
title: RTR version 2 ASPA PDU
note: "Layout from draft-ietf-sidrops-8210bis, ASPA PDU section."
fields:
  - {name: Protocol Version, short: Ver, bits: 8, value: 2, about: "RTR version 2 adds ASPA"}
  - {name: PDU Type, short: Type, bits: 8, value: 11, about: "11 means ASPA"}
  - {name: Reserved flags, short: Rsv, bits: 7, about: "Sent as zero"}
  - {name: Announce, short: A, bits: 1, about: "1 adds this record, 0 withdraws it"}
  - {name: Zero, bits: 8, about: "Sent as zero"}
  - {name: Length, bits: 32, about: "Whole PDU in bytes"}
  - {name: Customer Autonomous System Number, short: Customer AS, bits: 32, highlight: true, about: "The AS that published the ASPA"}
  - {name: Provider Autonomous System Numbers, short: Provider ASes, bits: var, highlight: true, about: "Its authorized providers, 4 bytes each"}
```

The layout tells you how updates behave. An announcement always carries the customer's complete provider
list and replaces whatever the router held for that AS. A withdrawal carries no list at all
([RTR version 2 draft §5.12](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-8210bis-32#section-5.12)). If a list is too long to fit, the cache must send nothing for that AS, never a shortened list.
The reason is the damage a partial list would do: routes through the missing providers would turn Invalid, while
no list at all only leaves them unproven ([profile draft §5.5](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-profile-34#section-5.5)).

### The hop check and ramp lengths (`draft-ietf-sidrops-aspa-verification`)

**The plain idea.** A normal, valley-free BGP path is a mountain walk. It climbs from the origin
through providers (the **up-ramp**). At the top it may cross one lateral hop, sideways between two
peers. Then it
descends through customers (the **down-ramp**) to you:

```mermaid
flowchart LR
  O["Origin AS1"] -->|"Up-ramp (Provider+)"| P1["Peak / Provider"]
  P1 -.->|"Optional 1 peer hop"| P2["Peer / Provider"]
  P2 -->|"Down-ramp (Provider+ reversed)"| N["Neighbor ASN"]
```

Before checking an `AS_PATH`, the router tidies it:

1. It collapses consecutive duplicate ASes, which removes prepends.
2. It treats any path containing an `AS_SET` (an unordered set of ASes instead of a sequence) as
   **Invalid** (§5.5 and §5.6, step 3).
3. It numbers the collapsed path from the origin ($AS_1$) to the neighbor ($AS_N$), so $N$ is the
   number of ASes left.

Then it runs a **hop check** on every adjacent pair $(A, B)$ (§5.3):

| Result | When |
|---|---|
| **Provider+** | $A$ published an ASPA record, and $B$ *is* in $A$'s provider set |
| **Not Provider+** | $A$ published an ASPA record, and $B$ is *not* in $A$'s provider set |
| **No Attestation** | $A$ has no ASPA record |

The last row is what makes gradual rollout possible. Silence and denial are different answers. A missing
record says nothing about the hop, while a record that leaves $B$ out says the hop isn't a climb. The plus
sign in Provider+ is there because the list may hold one other kind of neighbor: an Internet exchange's
route server that adds its own AS to the path ([verification draft §5.3](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#section-5.3)).

From the hop checks, the algorithm computes four **ramp lengths** (§5.4): how far the path
*could* climb and how far it *provably* climbs, from the origin end (up-ramp) and from your end
(down-ramp). `aspa-verify` prints all four, and Part 3 explains the ones you need.

Why two numbers per ramp? With records missing, nobody can know the true length, only its limits. The longest
possible climb treats every silent hop as fine, and the shortest treats it as a stop. If even the
generous reading can't give the path a legal shape, no missing record could rescue it, so it is Invalid.
If the strict reading already gives it one, it is Valid. Anything between is Unknown
([verification draft §5.4](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#section-5.4)). So a missing record can never condemn a route.

The direction of the check depends on who sent you the route:

- **Upstream verification** (§5.5): for routes from a customer, a lateral peer or a route server.
  The path must be a pure climb.
- **Downstream verification** (§5.6): for routes from a transit provider. The path may climb,
  cross at most one peer hop, and descend.

Each check ends in **Valid**, **Invalid** or **Unknown**. Operators drop **Invalid** routes and
accept **Valid** and **Unknown** (§5.7), which makes step-by-step deployment safe. The draft words
it carefully: an Invalid route SHOULD be made ineligible for best-path selection but MUST stay in
the Adj-RIB-In (§5.7). That way it can be re-evaluated when records change (§5.8).

The Adj-RIB-In is the router's store of routes as each neighbor sent them. Keeping the rejected ones is a lesson
from ROV. Some routers used to discard them, then ask every neighbor to send its routes again
whenever RPKI data changed. The burden on neighbors was heavy enough that some ended their peerings, and the
authors expected ASPA to make it worse ([RFC 9324 §3](https://www.rfc-editor.org/rfc/rfc9324.html#section-3)).

<details class="deeper"><summary>Going deeper: the four ramps and the exact verdict rules, with a worked example</summary>

The four ramp lengths (§5.4):

- **Up-ramp** (climbing customer → provider from $AS_1$): `min_up_ramp` stops at the first hop
  that is *not* `Provider+`; `max_up_ramp` stops at the first `Not Provider+` hop.
- **Down-ramp** (climbing from $AS_N$ back toward the peak): `min_down_ramp` and `max_down_ramp`
  mirror the same counts from the far end.

**Upstream verification** (§5.5, routes from a customer, lateral peer or route server): a
valley-free route from a customer or peer must be a *pure climb* (`max_down_ramp = 0`).

- If `max_up_ramp < N` (any hop is `Not Provider+`): **Invalid**.
- Else if `min_up_ramp < N` (at least one hop has `No Attestation`): **Unknown**.
- Else (`min_up_ramp == N`, every hop is `Provider+`): **Valid**.

**Downstream verification** (§5.6, routes from a transit provider): the path may climb, cross at
most one peer hop, and descend.

- If `max_up_ramp + max_down_ramp < N`: **Invalid**. A valley exists: the climb and the descent
  can't meet within one hop.
- Else if `min_up_ramp + min_down_ramp < N`: **Unknown**.
- Else: **Valid**.

**A worked example.** `cust` leaks `65010 65002 65003` to `edge`. That is an upstream check, on
origin-first `65003 → 65002 → 65010`, with $N=3$.

- Hop 1 (`65003 → 65002`) is `Provider+`.
- Hop 2 (`65002 → 65010`) is `Not Provider+`, because `65002` published `AS 0`.
- That caps `max_up_ramp = 2 < 3`, so the leak is **Invalid**.

By contrast, `65002 65003` arriving from `transit` (a downstream check, $N=2$) has
`min_up_ramp = max_up_ramp = 2`, and returns **Valid**.

</details>

### Reading `aspa-verify` and FRR AS-path regular expressions

- `aspa-verify <up|down> <AS_PATH>` reverses the BGP path into origin-first order. It prints each
  hop's check (`Provider+`, `Not Provider+`, `No Attestation`), reports all four ramp values, and
  gives the verdict.
- In FRR `bgp as-path access-list` regular expressions, `^` anchors the start of the path (your
  immediate neighbor), and `_` matches a space or either end of the path.

<details class="deeper"><summary>Going deeper: the algorithm step by step, with a valley</summary>

The draft's procedures are short enough to run by hand. Both start the same way (§5.5, §5.6):

1. If the path is empty, the result is Invalid.
2. If the leftmost AS isn't the neighbor's AS, the result is Invalid. Upstream, the one exception
   is a route from a transparent Internet Exchange Point route server, which doesn't add its own AS
   (RFC 7947); the receiving router knows it is a route-server client on that session.
3. If the path contains an `AS_SET`, the result is Invalid.
4. Collapse prepends, number the path from the origin `AS(1)` to the neighbor `AS(N)`.

The ramps are counted in ASes, not hops. `max_up_ramp` is the largest `L` such that no hop between
`AS(1)` and `AS(L)` is `Not Provider+`: the furthest the climb *could* go. `min_up_ramp` is the
largest `L` such that every hop up to `AS(L)` is `Provider+`: the part of the climb that is
*proven*. The down-ramp values are the same counts from `AS(N)` backwards, with each hop asking
whether the AS nearer the origin is a provider of the one nearer you.

A valley, worked with this lab's records. Suppose `transit` had accepted `cust`'s leak and sent
`edge` the path `65002 65010 65003`. It arrives from a provider, so `edge` runs the downstream check
on origin-first `65003 → 65010 → 65002`, `N = 3`:

| Side | Hop | Question | Answer |
|---|---|---|---|
| up, from the origin | 65003 → 65010 | is 65010 in the bank's list (65002)? | Not Provider+ |
| down, from your end | 65002 → 65010 | is 65010 in transit's list (`AS0`)? | Not Provider+ |

So `max_up_ramp = 1` (the climb stops at the bank) and `max_down_ramp = 1` (the descent stops at
transit). `1 + 1 = 2 < 3`: there is an AS in the middle, 65010, that neither ramp can reach. The route
went down into `cust` and back up again, a valley, and the result is Invalid. If the bank had no
record, the first hop would be No Attestation, `max_up_ramp` would be 3, and the path could only be
Unknown: missing records never make a path Invalid.
</details>

## Part 1 — Two bad paths that ROV calls Valid

### The problem

ROV answers one question: may this AS originate this prefix? It looks only at the last AS in the
path. Everything in front of it is unchecked, so two kinds of bad route sail through:

- **A forged origin.** The attacker writes the real owner's AS at the end of its own announcement.
  The origin now matches the ROA.
- **A route leak.** A real route, with a real origin and real path, passed somewhere it should
  never go (`inet-route-leaks`).

In August 2022 an attacker stole about 235,000 dollars from the Celer Bridge cryptocurrency service
this way. It announced a /24 of Amazon's address space through AS 209243 with Amazon's AS 14618
forged as the origin, so origin checks saw nothing wrong.

### See it here

**Predict:** `edge` drops RPKI-Invalid routes. It hears `203.0.113.0/24` from `transit`
(`65002 65003`), `cust` (`65010 65002 65003`) and `rogue` (`65004 65003`). ROV calls all three
Valid, so all three survive. Which one wins, and which way does your users' traffic go?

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
V*>  203.0.113.0/24   10.0.4.1                      200      0 65010 65002 65003 i
V*                    10.0.3.1                 0    150      0 65004 65003 i
V*                    10.0.1.1                      100      0 65002 65003 i
```

If the first column is blank, the RTR session to `rpki` isn't up yet. `edge` first tries before
the cache is listening, then retries every 30 seconds (`rpki retry_interval 30` in its config). On
the lab it connected 30 seconds after the lab started. `show rpki cache-connection` says
`(connected)` once it's up.

All three are `V`, Valid. The leaked path wins on local preference, and your users' traffic
detours through your customer's small network. Run **Trace the path to the bank** from **Tests**:
hop 2 is `10.0.4.1`, `cust`.

```show
title: Two bad paths, both Valid
text: Step through the three paths and the detour. To see cust's real UPDATE, start the card, then on cust run clear bgp ipv4 unicast 10.0.4.0 soft out to resend its routes.
live:
  link: edge:eth3
  filter: tcp port 179
  match: UPDATE
  color: "#c92a2a"
simulate:
  - caption: The real path. The bank originates 203.0.113.0/24 and transit passes it to edge on eth1 as 65002 65003. Origin 65003 matches the ROA, so it is Valid.
    send:
      - {path: [bank, transit, edge], label: "[65002 65003] real", color: "#1c7ed6", speed: 600, pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65002 65003, NEXT_HOP: 10.0.1.1}, tag: [AS_PATH]}
  - caption: The leak. transit also sends the route down to its customer cust, which passes it up to edge on eth3 as 65010 65002 65003. The origin is still 65003, so ROV says Valid.
    send:
      - {path: [transit, cust, edge], label: "[65010 65002 65003] leak", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65010 65002 65003, NEXT_HOP: 10.0.4.1}, tag: [AS_PATH]}
  - caption: The forgery. rogue has no link to the bank, but it sends 65004 65003 on eth2, with the bank's AS at the end. ROV only checks that last AS, so this is Valid too.
    send:
      - {from: rogue, to: edge, label: "[65004 65003] forged", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004 65003, NEXT_HOP: 10.0.3.1}, tag: [AS_PATH]}
  - caption: edge gives customer routes local preference 200, so the leak wins. client's traffic for the bank leaves edge on eth3 and detours through cust's small network.
    send:
      - {path: [client, edge, cust, transit, bank, web], label: "traffic detours", color: "#e8590c", pdu: {proto: ICMP echo request, Source IP: 192.168.1.10, Destination IP: 203.0.113.10}, tag: [Destination IP]}
    ports: {edge:eth3: {text: "best (LP 200)", tone: warn}}
```

### What happened

Each path ends in `65003`, and the ROA says AS 65003 may originate the /24, so ROV is satisfied
three times. The leak is a real path that went "down" from `transit` to `cust` and then back "up"
to you. The forgery is a path that never existed: `rogue` has no link to the bank at all.

`inet-route-leaks` stopped a leak with OTC, but only because a network upstream ran BGP roles and
stamped the route. `transit` runs no roles here, so the leaked route arrives unstamped. To catch
both, `edge` needs one more fact per AS: **who are its providers?**

```show
title: Three Valid routes, and local preference picks the worst
text: Step through edge receiving 203.0.113.0/24 on three sessions, each passing ROV.
tables:
  "edge: 203.0.113.0/24":
    columns: [via, AS path, local pref, ROV, result]
    rows: []
simulate:
  - caption: transit, your provider, sends the real path. Its origin 65003 matches the ROA. Valid.
    send: [{from: transit, to: edge, label: "real", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65002 65003, NEXT_HOP: 10.0.1.1}, tag: [AS_PATH]}]
    tables: {"edge: 203.0.113.0/24": {set: [[transit, "65002 65003", "100", V, ""]]}}
  - caption: rogue, a peer, forges 65003 at the end of its own path. The origin matches, so ROV says Valid.
    send: [{from: rogue, to: edge, label: "forged", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004 65003, NEXT_HOP: 10.0.3.1}, tag: [AS_PATH]}]
    tables: {"edge: 203.0.113.0/24": {set: [[rogue, "65004 65003", "150", V, ""]]}}
  - caption: cust, your customer, leaks transit's route back up to you. Real origin, real path, Valid.
    send: [{from: cust, to: edge, label: "leak", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65010 65002 65003, NEXT_HOP: 10.0.4.1}, tag: [AS_PATH]}]
    tables: {"edge: 203.0.113.0/24": {set: [[cust, "65010 65002 65003", "200", V, "best (Local Pref)"]]}}
  - caption: Customer routes get local preference 200, so the leak wins and client's traffic leaves on eth3.
    send: [{path: [client, edge, cust, transit, bank, web], label: "dst 203.0.113.10", color: "#e8590c"}]
```

```quiz
question: "rogue sends 203.0.113.0/24 with path 65004 65003. Why does ROV call it Valid?"
choices:
  - text: "ROV checks only the last AS, and 65003 is what the ROA names"
    correct: true
    why: "The forger simply wrote the owner's AS at the end. Nothing in ROV checks the hop before it."
  - text: "rogue has a ROA of its own"
    why: "No ROA names 65004; the match comes from the forged origin."
  - text: "Peers are never checked by ROV"
    why: "ROV checks every route; this one just passes."
```

```quiz
question: "Why doesn't OTC catch cust's leak in this lab, as it did in inet-route-leaks?"
choices:
  - text: "transit runs no BGP roles, so the route reached cust without an OTC stamp"
    correct: true
    why: "OTC needs some role-aware router upstream to stamp the route on its way down. Here nobody did."
  - text: "OTC only works on IPv6"
    why: "By default OTC covers both IPv4 and IPv6 unicast routes; there's simply no stamp here."
  - text: "The leak is Valid under ROV"
    why: "ROV and OTC are independent; OTC failed for lack of a stamp."
```

## Part 2 — ASPA records: "these are my providers"

### The idea

An ASPA record is a signed statement from one AS, the **customer**, listing its **providers**:
the networks it buys transit from. It's like a delivery note saying "parcels for me only ever come
from these two depots". A parcel that claims to have come via anyone else was rerouted or faked.

The bank's record in this lab:

```text
customer AS65003   providers AS65002
```

It tells every router: "AS 65003 only ever sends its routes *up* to AS 65002." If a path shows
AS 65003 handing its route to anyone else, that hop is not a customer-to-provider hop.

Notice who makes the statement: the customer, about itself. It is the party that knows whom it pays, and the
AS whose routes suffer if the list is wrong. The provider doesn't sign anything. There is a price,
because your list of providers becomes public. BGPsec's requirements had ruled out revealing such
relationships beyond what BGP already shows ([RFC 7353 §3](https://www.rfc-editor.org/rfc/rfc7353.html#section-3)). ASPA makes one of them public on purpose, and
the draft assumes no confidentiality for it ([profile draft §6](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-profile-34#section-6)).

A network with no providers at all, such as a large transit network, publishes **AS0** (Autonomous
System 0, a reserved number) as its only provider. `transit`'s record says exactly that, and it's a strong statement: "anyone who appears to
have received my routes from me, going up, is wrong."

Records are RPKI signed objects, like ROAs, defined in draft-ietf-sidrops-aspa-profile. A
validator checks the signatures and hands routers a plain list, the same way it turns ROAs into
validated ROA payloads (VRPs).

<details class="deeper"><summary>Going deeper: the ASPA object and who supports it</summary>

An ASPA's content is small: a version (1), the customer AS (`customerASID`) and its set of provider
ASes. The profile draft (draft-ietf-sidrops-aspa-profile) adds rules that matter to operators:

- **Providers are listed once each, in ascending order,** and the customer AS must not list itself.
  The list has no address-family split: one list covers IPv4 and IPv6. A provider you use for only one
  of them is therefore accepted for both. The authors chose that looseness because it keeps records and checks
  simple and never makes a good route Invalid ([verification draft §7.1](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#section-7.1)).
- **One object per customer AS.** Operators SHOULD keep a single ASPA listing all providers, to avoid
  races during updates. If several exist, validators use the union of their provider sets.
- **List every provider,** including the AS of a *non-transparent* route server, one that puts its own
  AS in the path. Transparent route servers, the common case (RFC 7947), don't need listing.
- **AS0 means "no providers"** and must be the only entry. When ASPAs are merged, AS0 is dropped if
  any other provider is present.
- **A sanity limit.** Validators MUST support a cap on the number of providers per customer AS (the draft
  suggests a default between 4,000 and 10,000) and treat every ASPA for an AS over the cap as invalid.
  The limit is there to blunt attacks that try to exhaust validators and routers with huge lists
  ([profile draft §5.5](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-profile-34#section-5.5)).
- **Standby providers belong in the list too.** If you would switch to an emergency provider or an
  attack-scrubbing service, add it in advance. If you wait until the day, the
  new record races the new route across the Internet, and the route may arrive first ([verification draft §4](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#section-4)).

A missing provider turns your legitimate paths through it into Invalid wherever ASPA is enforced, so
the record must change before, not after, a new transit contract goes live.

The two possible mistakes aren't equal. Leave a real provider out, and your own routes can become Invalid
elsewhere. List one too many, and nothing breaks, but leaks through that AS get harder to spot. The draft
also tells providers to check that they appear in their customers' records ([verification draft §7.2](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#section-7.2)).
</details>

### Where the records are in this lab

On `rpki`, the cache's file holds VRPs and ASPA records side by side, in the JavaScript Object
Notation (JSON) a validator such as rpki-client writes:

```bash on:rpki
jq .aspas /rpki/vrps.json
```

```text
[
  { "customer_asid": 65002, "providers": [0] },
  { "customer_asid": 65003, "providers": [65002] },
  { "customer_asid": 65010, "providers": [65001, 65002] }
]
```

Your router never sees them. Records travel to routers in an ASPA PDU, which exists only in
version 2 of RTR (draft-ietf-sidrops-8210bis). FRR 10.4 speaks version 1,
and this cache (stayrtr) removed its draft ASPA support.

```show
title: The RTR session carries no ASPA
text: Start the card, then run rpki reset on edge. Reset Query shows version 1 in the capture.
live:
  link: edge:eth5
  filter: tcp port 323
  color: "#1c7ed6"
simulate:
  - caption: edge opens its RTR session and asks for everything, using protocol version 1.
    send:
      - {from: edge, to: rpki, label: "Reset Query (v1)", color: "#1c7ed6", pdu: {proto: RTR Reset Query, Version: 1, Type: 2}, tag: [Version]}
  - caption: The cache answers with every VRP, then End of Data. ROV works as in inet-rpki-rov.
    send:
      - {from: rpki, to: edge, label: "IPv4 Prefix 203.0.113.0/24", color: "#2b8a3e", pdu: {proto: RTR IPv4 Prefix, Version: 1, Prefix: 203.0.113.0/24, Max length: 24, Origin AS: 65003}, tag: [Prefix, Origin AS]}
      - {from: rpki, to: edge, label: "End of Data", at: 0.8, color: "#1c7ed6"}
  - caption: An ASPA PDU is type 11, defined only for version 2. On a version 1 session it is never sent.
    send:
      - {from: rpki, to: edge, label: "ASPA AS65003", color: "#c92a2a", drop: "RTR v1 only", pdu: {proto: RTR ASPA, Version: 2, Type: 11, Customer AS: 65003, Providers: 65002}, tag: [Version, Type]}
```

```on:edge
rpki reset
show rpki cache-connection
```

### Your own record

Publishing a record protects *your* routes from being leaked by others. Watch it on `transit`:
`cust` sends it your prefix too, as `65010 65001`.

```on:transit
show bgp ipv4 unicast 192.168.1.0/24
```

That path claims AS 65001 sent its route up to AS 65010, your own customer. Ask `aspa-verify`,
the tool on `rpki` that works the check, what a router at `transit` would conclude. `up` means the
route came from a customer, like this one:

```bash on:rpki
aspa-verify up 65010 65001
```

```text
AS_PATH, origin first: 65001 65010   (N=2)
  hop 1: 65001 -> 65010  up: No Attestation  (65001: no ASPA record)
  max_up_ramp=2 max_down_ramp=0   min_up_ramp=1 min_down_ramp=0
upstream verification: Unknown
```

**Unknown** means "can't tell": AS 65001 never said who its providers are, so nobody can call this
hop wrong. Unknown routes are accepted like Valid ones.

**Predict:** once you publish "AS 65001's provider is AS 65002", what does that path become?

**Task 1.** Publish `edge`'s record: add `{"customer_asid": 65001, "providers": [65002]}` to the
`aspas` list in `/rpki/vrps.json`, then run `aspa-verify up 65010 65001` again.

```bash on:rpki
jq '.aspas += [{"customer_asid": 65001, "providers": [65002]}]' /rpki/vrps.json > /tmp/v.json && mv /tmp/v.json /rpki/vrps.json
aspa-verify up 65010 65001
```

### What happened

The hop now returns **Not Provider+**: AS 65001 has a record, and AS 65010 isn't on it. A path
that needs a non-provider hop going up is **Invalid**. Any network that checks ASPA would now
reject `cust`'s leak of your prefix, even though you aren't on that session.

That's the incentive to publish: your record protects your own routes, wherever they travel. A
record also says nothing about who your *customers* or peers are, so publishing it gives little
away.

The draft lists this early benefit as a property of the method. It takes just two networks. If you publish, and one distant network checks,
that network detects a forged path claiming to start at your AS whenever it arrives from its customer or
peer and the forger isn't one of your providers. Nobody between you has to take part
([verification draft, Appendix C](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#appendix-C)).

```show
title: Task 1, your record protects your own prefix
text: Step through transit checking cust's leak of your 192.168.1.0/24, before and after AS 65001 publishes.
tables:
  "ASPA records":
    columns: [customer, providers]
    rows: [["65002", "AS0"], ["65003", "65002"], ["65010", "65001, 65002"]]
simulate:
  - caption: cust sends transit your prefix with path 65010 65001. It claims AS 65001 sent its route up to AS 65010.
    send: [{from: cust, to: transit, label: "65010 65001", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: 65010 65001}, tag: [AS_PATH]}]
  - caption: Hop 65001 to 65010. AS 65001 has no record, so the answer is No Attestation, and the path is Unknown, accepted.
    ports: {transit:eth3: {text: "Unknown", tone: warn}}
  - caption: After Task 1, AS 65001's record lists only 65002. 65010 isn't on it, so the hop is Not Provider+ and the path is Invalid.
    tables: {"ASPA records": {set: [["65001", "65002"]]}}
    ports: {transit:eth3: {text: "Invalid", tone: ok}}
    send: [{from: cust, to: transit, label: "65010 65001", color: "#c92a2a", drop: "ASPA Invalid", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: 65010 65001}, tag: [AS_PATH]}]
```

```quiz
question: "Whose routes does publishing AS 65001's ASPA record protect?"
choices:
  - text: "AS 65001's own, wherever they travel, because any network checking ASPA can spot a hop AS 65001 didn't make"
    correct: true
    why: "Your record says who you send routes up to. A path showing you sending up to anyone else is caught."
  - text: "Only routes edge receives"
    why: "The record is used by other networks checking paths that contain 65001."
  - text: "Your customers' routes"
    why: "The record lists your providers; it says nothing about your customers."
```

```quiz
question: "transit's ASPA record lists AS0 as its only provider. What does that tell everyone?"
choices:
  - text: "AS 65002 has no providers, so any path showing it sending a route up to someone is wrong"
    correct: true
    why: "AS0 is reserved; listing it as the only provider means every up hop from 65002 is Not Provider+."
  - text: "AS 65002 has no record"
    why: "A missing record gives No Attestation; AS0 is a strong, explicit statement."
  - text: "AS 65002 accepts routes from anyone"
    why: "The record is about where 65002 sends routes up, not what it accepts."
```

```quiz
question: "Why does edge never see the ASPA records in this lab?"
choices:
  - text: "ASPA PDUs exist only in RTR version 2, and FRR 10.4 speaks version 1"
    correct: true
    why: "The cache sends VRPs as usual over version 1; ASPA has no place on that session."
  - text: "ASPA records are sent in BGP UPDATEs"
    why: "Like ROAs, they reach routers over RTR from a cache, never over BGP."
  - text: "The cache is down"
    why: "The RTR session is up and ROV works; only ASPA is missing."
```

## Part 3 — Verifying a path, hop by hop

### The idea

Picture an AS path as a mountain walk. Starting at the origin, a route may climb: each hop goes
from a customer up to its provider. At the top it may cross over once, to a peer. Then it may
only descend, provider to customer, until it reaches you. That's valley-free routing from
`inet-route-leaks`, written as rules a router can check.

ASPA checks each hop with one question (draft-ietf-sidrops-aspa-verification §5.3): is the
next AS on the customer's provider list?

| Answer | Meaning |
|---|---|
| **Provider+** | yes, listed: this hop can go up |
| **Not Provider+** | the customer has a record, and this AS isn't on it: not an up hop |
| **No Attestation** | the customer has no record: can't tell |

### Upstream: routes from a customer or a peer

A route from a customer or a peer must be a pure climb, because anything that had already
descended may not come back up to you. So every hop, from the origin to your neighbor, must be
Provider+ (§5.5):

- any **Not Provider+** hop: **Invalid**;
- otherwise, any **No Attestation** hop: **Unknown**;
- otherwise **Valid**.

```show
title: Checking the leak, hop by hop
text: Simulated. edge receives 65010 65002 65003 from a customer, so the whole path must climb.
tables:
  "ASPA records":
    columns: [customer, providers]
    rows:
      - ["65002", "AS0 (none)"]
      - ["65003", "65002"]
      - ["65010", "65001, 65002"]
simulate:
  - caption: Hop 1, 65003 to 65002. The bank lists transit as its provider, so this hop climbs.
    send:
      - {from: bank, to: transit, label: "[65003]", color: "#2b8a3e"}
    ports: {bank:eth1: {text: "Provider+", tone: ok}}
  - caption: Hop 2, 65002 to 65010. transit's record says AS0, no providers. This hop goes down.
    send:
      - {from: transit, to: cust, label: "[65002 65003]", color: "#e8590c"}
    ports: {transit:eth3: {text: "Not Provider+", tone: bad}}
  - caption: cust sends it on to edge, its provider. From a customer the path must only climb, so it is Invalid.
    send:
      - {from: cust, to: edge, label: "[65010 65002 65003]", color: "#c92a2a", drop: "upstream Invalid"}
  - caption: The same prefix straight from transit is checked downstream, where one descent is allowed. Valid.
    send:
      - {from: transit, to: edge, label: "[65002 65003]", color: "#2b8a3e"}
    ports: {edge:eth1: {text: "down · Valid", tone: ok}}
```

Run the same check on `rpki`:

```bash on:rpki
aspa-verify up 65010 65002 65003
```

```text
AS_PATH, origin first: 65003 65002 65010   (N=3)
  hop 1: 65003 -> 65002  up: Provider+       (65003: providers 65002)
  hop 2: 65002 -> 65010  up: Not Provider+   (65002: providers AS0 (none))
  max_up_ramp=2 max_down_ramp=0   min_up_ramp=2 min_down_ramp=0
upstream verification: Invalid
```

```show
title: aspa-verify works the leak, one hop at a time
text: The check on rpki, next to the records it reads. Each hop looks up the record of the AS on its left.
simplifies: The tool's output is split over the steps; the ramp numbers are explained in the text below.
scene:
  - {type: terminal, host: "root@rpki", prompt: "#", from: "inet-aspa, aspa-verify on rpki (the lab's ASPA records in /rpki/vrps.json)"}
  - type: table
    refs: {"hop checks": {record: ASPA records}}
tables:
  ASPA records:
    columns: [customer, providers]
    rows: [["65002", "AS0 (none)"], ["65003", "65002"], ["65010", "65001, 65002"]]
  hop checks:
    columns: [hop, record, answer]
    rows: []
simulate:
  - caption: "The path arrived from cust, a customer, so it is checked upstream: every hop must climb. The tool drops prepends and numbers the path from the origin, 65003."
    run:
      cmd: aspa-verify up 65010 65002 65003
      out: "AS_PATH, origin first: 65003 65002 65010   (N=3)"
      hl: {"65003 65002 65010": info}
  - caption: "Hop 1, 65003 to 65002. The bank's record lists 65002 as its provider, so this hop climbs: Provider+."
    run:
      out: "  hop 1: 65003 -> 65002  up: Provider+       (65003: providers 65002)"
      hl: {"Provider+": ok}
    tables: {"hop checks": {set: [["65003 -> 65002", "65003", Provider+]]}}
    mark: {"hop checks": {"65003 -> 65002": {answer: ok}}}
  - caption: "Hop 2, 65002 to 65010. transit's record says AS0, no providers at all, so handing the route to 65010 cannot be a climb: Not Provider+."
    run:
      out: "  hop 2: 65002 -> 65010  up: Not Provider+   (65002: providers AS0 (none))"
      hl: {"Not Provider+": bad}
    tables: {"hop checks": {set: [["65002 -> 65010", "65002", Not Provider+]]}}
    mark: {"hop checks": {"65002 -> 65010": {answer: bad}}}
  - caption: One Not Provider+ hop is enough. Upstream, the path is Invalid.
    run:
      out: "  max_up_ramp=2 max_down_ramp=0   min_up_ramp=2 min_down_ramp=0\nupstream verification: Invalid"
      hl: {"upstream verification: Invalid": bad}
```

The tool removes prepends first (an AS repeated next to itself counts once). Then it numbers the
path from the origin, as the draft does. `max_up_ramp` is the furthest the climb could go: 2 of
the 3 ASes, so the path can't be a pure climb. `min_up_ramp` is how far it provably goes; the two
differ only when a record is missing.

**Predict:** work the forged path `65004 65003` from `rogue`, a peer, by hand. Which hop fails,
and why? Then check with `aspa-verify up 65004 65003`.

### Downstream: routes from a provider

A route from your provider may have climbed, crossed and descended, so the check is weaker (§5.6).
It looks for the climb from the origin end and the descent from your end. The path is **Invalid**
only if they can't meet: the gap between them is more than one hop, a valley.

```bash on:rpki
aspa-verify down 65002 65003
```

The climb covers both ASes (`max_up_ramp=2`), the whole path, so it's Valid. The same path
received from a customer would be checked upstream instead. The direction depends on who sent it,
so a router must know each neighbor's relationship; the BGP roles of RFC 9234 can supply it.

Why allow exactly one hop between the two ramps? That hop is the peering link at the top of the mountain. Neither
peer is the other's provider, so it belongs to neither ramp, and a leak-free path has at most one
([verification draft §5.2](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#section-5.2)).

Calling this check the weaker one is the lesson's own reading of the two algorithms: the downstream rule
accepts more path shapes, so it can let more bad paths through than the upstream rule. The draft makes a
similar point about the downstream rule for complex relationships, where two networks are provider and
customer for some prefixes and peers for others ([§6.4](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#section-6.4)).

That makes the direction setting matter. Check a customer's session downstream by mistake, and some of
its leaks will pass. The draft therefore recommends configuring BGP roles alongside ASPA: when both
ends support roles, they compare them as the session opens, so a mismatch is caught there ([verification draft §6.3](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#section-6.3)).

### What happened

The forged path fails at its first hop: `rogue` wrote `65003` behind `65004`, but the bank
lists only `65002`. A forger must invent a hop to connect itself to the victim, and the victim's
record says that hop doesn't exist. The leak fails one hop later, where `transit`'s AS0 says it
has no providers.

Neither check needed a single prefix list. Each verdict comes from a handful of small records,
one per AS, that change only when an AS buys or drops transit.

```show
title: The forged path fails at its first hop
text: Step through edge checking rogue's 65004 65003 upstream, as a route from a peer must be.
tables:
  "hop checks":
    columns: [hop, record, answer]
    rows: []
simulate:
  - caption: rogue is a peer, so the whole path must be a climb. Hop 1 is 65003 to 65004. The bank's record lists only 65002.
    send: [{from: rogue, to: edge, label: "65004 65003", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004 65003, NEXT_HOP: 10.0.3.1}, tag: [AS_PATH]}]
    tables: {"hop checks": {set: [["65003 → 65004", "65003: 65002", "Not Provider+"]]}}
  - caption: One Not Provider+ hop makes an upstream path Invalid. To forge a route, rogue had to invent a hop, and the victim's record says it doesn't exist.
    send: [{from: rogue, to: edge, label: "65004 65003", color: "#c92a2a", drop: "upstream Invalid", pdu: {proto: BGP UPDATE, AS_PATH: 65004 65003}, tag: [AS_PATH]}]
    ports: {edge:eth2: {text: "Invalid", tone: ok}}
  - caption: transit's 65002 65003 comes from a provider and is checked downstream. The climb covers the whole path, so it is Valid.
    send: [{from: transit, to: edge, label: "65002 65003", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65002 65003}, tag: [AS_PATH]}]
    tables: {"hop checks": {set: [["65003 → 65002", "65003: 65002", "Provider+"]]}}
```

```quiz
question: "Why must a route from a customer or a peer be checked as a pure climb?"
choices:
  - text: "Anything that had already gone down or across may not come back up to you"
    correct: true
    why: "Valley-free routing: only climbs may reach a provider or peer. Every hop must be Provider+."
  - text: "Customers and peers are less trustworthy than providers"
    why: "It's about the shape of a valid path, not trust."
  - text: "Downstream checks are too slow for customers"
    why: "Speed isn't the reason; the allowed shapes differ."
```

```quiz
question: "The same path 65010 65002 65003 is Invalid from cust but would be checked differently if a provider sent it. Why?"
choices:
  - text: "From a provider, a path may climb, cross and descend, so the weaker downstream check applies"
    correct: true
    why: "The direction depends on who sent the route, which is why routers need to know each neighbor's relationship."
  - text: "Providers are exempt from ASPA"
    why: "Provider routes are still checked, just for a valley rather than a pure climb."
  - text: "The path changes when a provider sends it"
    why: "The path is the same; the rule applied to it differs."
```

```quiz
question: "A path's upstream check finds no Not Provider+ hop, but one hop has No Attestation. What's the verdict?"
choices:
  - text: "Unknown, and the route is accepted like a Valid one"
    correct: true
    why: "No Attestation means can't tell. Only a hop someone's record forbids makes a path Invalid."
  - text: "Invalid"
    why: "Invalid needs at least one hop that a record rules out."
  - text: "Valid"
    why: "Valid needs every hop to be Provider+."
```

## Part 4 — Enforcing the verdict with AS-path filters

### Turning a record into a filter

FRR 10.4 can't run the check, but an upstream verdict depends on each record separately: a path is
upstream-Invalid if *any* record forbids *any* hop. So each record becomes one AS-path access list
that matches a forbidden hop. In FRR's AS-path regular expressions, `_` matches a space or either
end of the path.

The bank's record (providers: 65002) becomes:

```text
bgp as-path access-list ASPA-65003 seq 5 deny ^65003_
bgp as-path access-list ASPA-65003 seq 10 deny _65002_65003_
bgp as-path access-list ASPA-65003 seq 100 permit _65003_
```

Read it top down; the first line that matches decides:

| Path | First match | Means |
|---|---|---|
| `65003` or `65003 65003` | seq 5 | 65003 is your neighbor: no hop to check |
| `65010 65002 65003` | seq 10 | 65003 handed its route to a provider: fine |
| `65004 65003` | seq 100 (permit) | 65003 handed its route to someone else: **forbidden hop** |

A route-map entry `deny` + `match as-path ASPA-65003` then drops whatever the list permits. AS 65003
appears only once in a loop-free path (repeats aside), so its left neighbor is checked exactly once.

```show
title: ASPA-65003 reads three paths
text: Step through the bank's list deciding each path; the first matching line wins, and a permit means drop.
tables:
  "ASPA-65003":
    columns: [path, first match, route-map does]
    rows: []
simulate:
  - caption: The bank as your direct neighbor, path 65003. seq 5 matches ^65003_, a deny, so the route-map entry doesn't drop it.
    tables: {"ASPA-65003": {set: [["65003", "seq 5 deny", keep]]}}
  - caption: Path 65010 65002 65003. seq 10 matches _65002_65003_, the bank handing its route to its listed provider. Keep.
    tables: {"ASPA-65003": {set: [["65010 65002 65003", "seq 10 deny", keep]]}}
  - caption: Path 65004 65003. Neither deny matches, seq 100 permits _65003_, and the route-map entry drops the route.
    send: [{from: rogue, to: edge, label: "65004 65003", color: "#c92a2a", drop: "match as-path ASPA-65003", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004 65003}, tag: [AS_PATH]}]
    tables: {"ASPA-65003": {set: [["65004 65003", "seq 100 permit", drop]]}}
```

```show
title: Which line of ASPA-65003 each path hits
text: The three paths on the left, the bank's list on the right. Each arrow goes to the first line that matches.
simplifies: The route-map entry that calls the list is left out; it drops whatever the list permits.
scene:
  type: table
  from: "inet-aspa: ASPA-65003 from Task 3's edge.conf; first matches checked with python3 re"
  refs: {paths: {first match: ASPA-65003}}
tables:
  ASPA-65003:
    columns: [line (seq), action, AS-path pattern (regex)]
    rows: [["5", deny, "^65003_"], ["10", deny, "_65002_65003_"], ["100", permit, "_65003_"]]
  paths:
    columns: [AS path, first match, route-map does]
    rows: []
simulate:
  - caption: "65003 alone: the bank is your direct neighbor, so there is no hop to check. seq 5 matches ^65003_, a deny, and the route stays."
    tables: {paths: {set: [["65003", "5", keep]]}}
    mark: {paths: {"65003": {route-map does: ok}}}
  - caption: "65010 65002 65003: the bank handed its route to 65002, the provider its record lists. seq 10 matches, a deny, and the route stays."
    tables: {paths: {set: [["65010 65002 65003", "10", keep]]}}
    mark: {paths: {"65010 65002 65003": {route-map does: ok}}}
  - caption: "65004 65003: the bank's left neighbor is 65004, not on its record. Neither deny matches, seq 100 permits, and the route-map drops the route."
    tables: {paths: {set: [["65004 65003", "100", drop]]}}
    mark: {paths: {"65004 65003": {route-map does: bad}}}
```

**Predict:** `transit`'s record is AS0: no providers at all. What does its list look like?

**Task 2.** Stop the leak: write the list for AS 65002 and drop its matches in `FROM-CUST`, the
inbound route-map on `cust`'s session. Use sequence 2, ahead of the RPKI entry at 50.

```on:edge
configure terminal
bgp as-path access-list ASPA-65002 seq 5 deny ^65002_
bgp as-path access-list ASPA-65002 seq 100 permit _65002_
route-map FROM-CUST deny 2
 match as-path ASPA-65002
exit
end
clear bgp ipv4 unicast 10.0.4.1 soft in
```

Wait a moment for the refreshed routes to pass the new filter, then look:

```on:edge
show bgp ipv4 unicast 203.0.113.0/24
```

```vendors
junos:
  cmd: |
    # Junos AS-path regexes match whole AS numbers and the whole path: ". .*" = one AS, then any
    set policy-options as-path ASPA-65002 ". .* 65002 .*"
    set policy-options policy-statement FROM-CUST term aspa-65002 from as-path ASPA-65002
    set policy-options policy-statement FROM-CUST term aspa-65002 then reject
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/policy-configuring-as-path-regular-expressions-to-use-as-routing-policy-match-conditions.html
```

```text
  65004 65003
    10.0.3.1 from 10.0.3.1 (10.255.0.4)
      Origin IGP, metric 0, localpref 150, valid, external, best (Local Pref), rpki validation-state: valid
  65002 65003
    10.0.1.1 from 10.0.1.1 (10.255.0.2)
      Origin IGP, localpref 100, valid, external, rpki validation-state: valid
```

Run **Who answers for the bank?** from **Tests**. It times out.

### What happened

The leak is gone, and `cust`'s own `192.0.2.0/24` is still accepted (`show bgp ipv4 unicast`):
its path, `65010`, has no forbidden hop. The leaked route still arrives; it just isn't believed:

```on:edge
show bgp ipv4 unicast neighbors 10.0.4.1 received-routes
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.4.1 received-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
```

But fixing one blind spot exposed the other. The forged path from `rogue` is next in line: a peer
at local preference 150 beats your provider at 100. And `rogue` drops what it attracts. Its
`203.0.113.0/24` points at a blackhole.

### Generate them all

Filters like these are more than a lab trick. Large carriers use a method called **Peerlock** to protect
one another from leaks: AS-path filters built from who is allowed to carry whose routes. The draft calls its upkeep a
laborious manual process, in which operators swap those facts by hand with each other. ASPA is meant to
replace it by publishing the same facts once, in signed form, where any network can fetch them ([verification draft, Appendix B.4](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#appendix-B.4)).

Writing lists by hand doesn't scale, and they go stale as soon as a record changes. Operators
generate filters from data, the way they build prefix lists from routing registries. `aspa-filters`
on `rpki` prints the full set from the current records, for the route-maps you name.

```show
title: Upstream filters on both sessions
text: Start the card, then apply the generated filters. rogue's UPDATE still arrives; edge drops it.
live:
  link: edge:eth2
  filter: tcp port 179
  match: UPDATE
  color: "#c92a2a"
simulate:
  - caption: cust's leaked route reaches edge. ASPA-65002 matches the hop 65002 to 65010.
    send:
      - {from: cust, to: edge, label: "[65010 65002 65003]", color: "#c92a2a", drop: "ASPA-65002"}
  - caption: rogue's forged route reaches edge. ASPA-65003 matches the hop 65003 to 65004.
    send:
      - {from: rogue, to: edge, label: "[65004 65003]", color: "#c92a2a", drop: "ASPA-65003"}
  - caption: Only transit's path is left, and the traffic takes it.
    send:
      - {path: [client, edge, transit, bank, web], label: "GET / → web", color: "#e8590c"}
```

**Task 3.** Generate the filters for both upstream sessions, `FROM-CUST` and `FROM-PEER`, and
paste the output into `edge`:

```bash on:rpki
aspa-filters FROM-CUST FROM-PEER
```

```on:edge
clear bgp ipv4 unicast 10.0.3.1 soft in
```

Wait a moment, then look:

```on:edge
show bgp ipv4 unicast 203.0.113.0/24
```

```bash on:client
curl -s -m 3 http://203.0.113.10/
traceroute -n -q1 -w1 -m6 203.0.113.10
```

```text
hello from web
 1  192.168.1.1
 2  10.0.1.1
 3  10.0.2.1
 4  203.0.113.10
```

### What happened

Each record became a list, and each list became one `deny` entry in front of your RPKI check. The
forged path died at the bank's list, the leak at transit's, and the one real path is left. The
filter set also includes the record you published in Task 1.

### What if the bank hadn't published?

On `rpki`, remove the bank's record and work the forgery again:

```bash on:rpki
cp /rpki/vrps.json /tmp/keep.json
jq 'del(.aspas[] | select(.customer_asid == 65003))' /tmp/keep.json > /rpki/vrps.json
aspa-verify up 65004 65003
aspa-verify up 65004 65002 65003
cp /tmp/keep.json /rpki/vrps.json
```

`65004 65003` becomes Unknown: with no record, the bank can't be protected from a forger who sits
right next to it. The longer forgery `65004 65002 65003` is still Invalid, thanks to `transit`'s
record. ASPA protects you partly from the first day, and more with each AS that publishes.

Look at what the forger is forced to do. Each record on the genuine path pushes the invented hop one step
further out, and the false route gets longer. BGP prefers a shorter AS path when other things tie
([RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2)), so that makes it less attractive, though the draft doesn't make this point.

If every AS from the origin up to
the top of the climb has published, no forged segment of any length gets past the upstream check
([verification draft, Appendix C](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#appendix-C)).

```show
title: When the bank hasn't published
text: Step through the two forgeries checked without AS 65003's record.
tables:
  "aspa-verify up":
    columns: [path, failing hop, verdict]
    rows: []
simulate:
  - caption: Path 65004 65003. Hop 65003 to 65004 has no record to check, so No Attestation. The verdict is Unknown, and the forgery is accepted.
    send: [{from: rogue, to: edge, label: "65004 65003", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004 65003}, tag: [AS_PATH]}]
    tables: {"aspa-verify up": {set: [["65004 65003", "none", Unknown]]}}
  - caption: Path 65004 65002 65003. Hop 65002 to 65004 hits transit's AS0 record, Not Provider+. Still Invalid.
    send: [{from: rogue, to: edge, label: "65004 65002 65003", color: "#c92a2a", drop: "Invalid via 65002's AS0", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65004 65002 65003}, tag: [AS_PATH]}]
    tables: {"aspa-verify up": {set: [["65004 65002 65003", "65002 → 65004", Invalid]]}}
```

```quiz
question: "In ASPA-65003, why is `seq 100 permit _65003_` the line that leads to a drop?"
choices:
  - text: "The route-map entry is a deny that matches whatever the list permits, so a permit here means drop"
    correct: true
    why: "The deny lines carve out allowed cases first; anything else containing 65003 is a forbidden hop."
  - text: "Permit lines always drop routes in FRR"
    why: "It's the route-map entry's deny that drops; the list just selects the routes."
  - text: "seq 100 is the default action"
    why: "It's an explicit line; without it the list would match nothing."
```

```quiz
question: "After Task 2 stopped the leak, client still couldn't reach web. Why?"
choices:
  - text: "rogue's forged path, at local preference 150, became best, and rogue drops what it attracts"
    correct: true
    why: "Fixing one blind spot exposed the other. Task 3's generated filters cover both sessions."
  - text: "Task 2 dropped transit's real route too"
    why: "ASPA-65002's first line keeps paths where 65002 is your neighbor, so transit's route stays."
  - text: "The RTR session dropped"
    why: "ROV still works; the forgery is Valid under ROV."
```

```quiz
question: "Why does ASPA help from the first day, before everyone publishes?"
choices:
  - text: "Each published record protects every path through that AS; a missing record only weakens checks near it"
    correct: true
    why: "The longer forgery 65004 65002 65003 was still Invalid thanks to transit's record."
  - text: "Unknown routes are dropped"
    why: "Unknown is accepted like Valid; that's why partial deployment is weaker near unpublished ASes."
  - text: "ROV fills the gaps for missing records"
    why: "ROV checks only the origin; it can't judge the forged hop."
```

<details class="deeper"><summary>Going deeper: what ASPA can and can't see</summary>

ASPA proves only one kind of fact: "B is (or isn't) a provider of A". Everything it detects follows
from that, and the verification draft lists what it misses.

**Caught, when records exist:** a customer leaking a provider's or a peer's route upward, like
`cust`'s leak, and a forged path that claims a customer-to-provider link the customer never listed,
like `rogue`'s `65004 65003`.

**Not caught** (draft-ietf-sidrops-aspa-verification):

- **Forgery by a real provider.** An AS that *is* in the victim's provider list can forge the origin or
  the path, and ASPA gives only "limited detection". The authors judge this unlikely in practice: the
  two normally have a contract, and the customer can leave and remove the record ([verification draft §7.3](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34#section-7.3)).
- **Prepends.** Adding or removing repeated AS numbers isn't detected, though it doesn't affect leak
  detection.
- **Your own leaks.** A leak your AS starts towards a neighbor is for OTC to catch (RFC 9234).
- **Complex relationships** along the path may also hide leaks.
- **Paths where nobody published.** Every hop is No Attestation, so the result is Unknown and the
  route is accepted. ASPA protects you in proportion to how many ASes on the path have records.

**Choosing the direction.** A router must know whether each neighbor is a provider (downstream
check) or a customer, peer or route server (upstream check). For a "complex" neighbor, §6.4 says:
if the relationship can be split into sessions of ordinary types, pick the algorithm per session;
if not, per prefix; and if that isn't feasible, the downstream algorithm avoids false positives at
the cost of missing some leaks.

**BGPsec** (RFC 8205) is complementary rather than a replacement: the draft notes that it protects
against unauthorized path changes but "does not detect route leaks".
</details>

## Implementation notes

- **FRR 10.4 has no ASPA.** `match aspa …` and `show rpki aspa` are unknown commands. FRR added
  ASPA to its development branch in October 2026 (pull request 23470): `match aspa
  <upstream|downstream> <valid|invalid|unknown>` in a route-map, with the direction set per
  route-map rather than taken from BGP roles. It isn't in any release used here, and it needs an
  RTR library with ASPA; this image has rtrlib 0.8.0.
- **RTR version 1 only.** The capture shows FRR's Reset Query as version 1. ASPA needs version 2
  (draft-ietf-sidrops-8210bis, PDU type 11). stayrtr 0.6.4 parses the `aspas` key without error
  but serves only VRPs; its 0.6.1 release removed the draft ASPA code.
- **What the filters get right.** Per record, the AS-path lists match the upstream check exactly
  for loop-free paths: any Not Provider+ hop makes the path Invalid, and Unknown is accepted, as
  the draft recommends (§5.7). An `AS_SET` (draft §5.1, Invalid) isn't handled.
- **What they can't do.** The downstream check asks whether a climb and a descent meet, which
  pairs two records; one list per record can't say that, so `transit`'s session has no ASPA
  filter here. Real ASPA also re-checks routes when records change; the lists change only when you
  regenerate and paste them.
- **Re-evaluation.** FRR re-ran the inbound route-map within a few seconds of the route-map
  change. The `clear … soft in` lines make it immediate.
- **Status of the drafts.** ASPA isn't an RFC yet, and its three documents are at different stages. This
  is what the Internet Engineering Task Force (IETF) datatracker showed as of 26 December 2026:
  - The record format (draft-ietf-sidrops-aspa-profile, version 34) is approved and waiting in the RFC
    Editor's queue.
  - The path check (draft-ietf-sidrops-aspa-verification, version 34) is still in Internet Engineering
    Steering Group (IESG) Evaluation, with two blocking objections to settle.
  - RTR version 2 (draft-ietf-sidrops-8210bis, version 32) is in Last Call until 7 January 2027.

  Details can still change, so check the datatracker before relying on exact wording.

## Summary

- ROV reads only the last AS in the path. The leak through cust and rogue's forged path both ended in the bank's AS, so ROV called them Valid.
- An ASPA record is a customer's signed list of its providers. A record that lists only AS 0 says that the network has no providers.
- The hop check asks whether the next AS is on the customer's list. The answer is Provider+, Not Provider+ or, if there is no record, No Attestation.
- A route from a customer or a peer must be a pure climb. A route from a provider may climb, cross one peer link and descend, so its check is weaker.
- Invalid routes are dropped. Unknown routes are accepted, so a missing record never condemns a route.
- You published AS 65001's record, and cust's leak of your own prefix changed from Unknown to Invalid.
- You turned the records into AS-path filters on edge. They dropped the leak and the forgery, and the client reached the real bank server.
- FRR 10.4 can't check ASPA itself, so this lab simulates it. One list per record can enforce the upstream check, but not the downstream one.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| ASPA record | A signed RPKI object in which a customer AS lists its provider ASes | ASPA signed objects and RTR version 2 |
| AS 0 (AS0) | A reserved number that, as the only provider entry, means the network has no providers | ASPA signed objects and RTR version 2 |
| RTR version 2 | The version of the cache-to-router protocol that can carry ASPA records | ASPA signed objects and RTR version 2 |
| Hop check | The test of one pair of neighboring ASes in the path against the customer's record | Part 3 — Verifying a path, hop by hop |
| Provider+ | The next AS is on the customer's list, so the hop can go up | Part 3 — Verifying a path, hop by hop |
| No Attestation | The customer has no record, so nobody can tell | Part 3 — Verifying a path, hop by hop |
| Up-ramp and down-ramp | The climb from the origin, and the descent to you | The hop check and ramp lengths (draft-ietf-sidrops-aspa-verification) |
| Upstream verification | The check for routes from a customer, peer or route server: the path must only climb | Upstream: routes from a customer or a peer |
| Downstream verification | The check for routes from a provider: climb, at most one peer hop, descend | Downstream: routes from a provider |
| Unknown | The verdict when a missing record leaves the path unproven; the route is accepted | Your own record |
| Peerlock | AS-path filters that large carriers maintain by hand to protect one another from leaks | Generate them all |

## Verify

```console
labctl check inet-aspa
```

## Further consideration

1. A customer that is also your peer in another region has a "complex" relationship. Which ASPA
   direction would you use on each session, and what goes wrong if you pick the stricter one?
2. ASPA records list providers, not peers or customers. Why is that enough for leak detection, and
   what does it mean that a network can publish its record without its providers' consent?
3. An attacker who is a real provider of the victim can still forge a path. Why does ASPA not
   help there, and what would BGPsec (RFC 8205) add, at what cost?
4. Upstream verification breaks if `cust` forgets to list a new provider. Who notices first, and
   how would you monitor for it before turning on `deny`?
5. Your filters are a snapshot. How would you regenerate and deploy them safely across 200
   routers, and what happens to traffic if one router runs an old set?

## Reference

- [RFC 6811 §2](https://www.rfc-editor.org/rfc/rfc6811.html#section-2): ROV looks only at the origin AS (Part 1)
- [draft-ietf-sidrops-aspa-verification-34 §5](https://datatracker.ietf.org/doc/draft-ietf-sidrops-aspa-verification/): neighbor-AS and `AS_SET` checks (§5.1, §5.5–5.6 steps 2–3), the provider authorization function (§5.3), ramp lengths (§5.4), upstream (§5.5) and downstream (§5.6) verification, mitigation policy (§5.7), re-evaluation (§5.8), complex relationships (§6.4), limitations (§7.3, §7.4, Appendix B.2, B.3) (Parts 3–4, `aspa-verify`)
- [draft-ietf-sidrops-aspa-profile-34 §3, §5](https://datatracker.ietf.org/doc/draft-ietf-sidrops-aspa-profile/): the ASPA object, customer AS, provider list ordering and uniqueness, one object per AS, route servers, AS0, provider cap (Part 2 and fold)
- [draft-ietf-sidrops-8210bis-32 §5.12](https://datatracker.ietf.org/doc/draft-ietf-sidrops-8210bis/): RTR version 2 and the ASPA PDU (Part 2, Implementation notes)
- [RFC 7908 §3](https://www.rfc-editor.org/rfc/rfc7908.html#section-3): route leak types (Part 1)
- [RFC 9234 §5](https://www.rfc-editor.org/rfc/rfc9234.html#section-5): BGP roles and OTC, which need roles along the path (Parts 1, 3)
- [RFC 7947](https://www.rfc-editor.org/rfc/rfc7947.html): transparent Internet Exchange Point route servers (Going deeper folds)
- [RFC 8205](https://www.rfc-editor.org/rfc/rfc8205.html): BGPsec path signing (Further consideration)
- [FRR: BGP, RPKI and AS-path access lists](https://docs.frrouting.org/en/latest/bgp.html): `bgp as-path access-list`, `match as-path`, `rpki reset`; the development branch's "ASPA AS_PATH Verification" section (Part 4, Implementation notes)
- [FRR pull request 23470, bgpd: Add ASPA support](https://github.com/FRRouting/frr/pull/23470): merged to master on 2026-10-20 (Implementation notes)
- [stayrtr releases](https://github.com/bgp/stayrtr/releases): 0.6.1 removed preliminary ASPA support (Implementation notes)
- Doug Madory, APNIC blog, [What can be learned from BGP hijacks targeting cryptocurrency services?](https://blog.apnic.net/2022/11/07/what-can-be-learned-from-bgp-hijacks-targeting-cryptocurrency-services/) (2022): the Celer Bridge forged-origin hijack (Part 1)
- [Verification draft, version 34: §4, §5.2, §6.3, §6.4, §7.1–7.3, Appendix B.3, B.4, C](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-verification-34): registering standby providers, the one-hop rule, roles, record mistakes, BGPsec, Peerlock, early adoption (Concepts, Parts 2–4)
- [Profile draft, version 34: §5.5, §6](https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-profile-34): why partial lists are never sent, the provider cap, no confidentiality (Concepts, Part 2)
- [draft-azimov-sidrops-aspa-verification-00](https://www.ietf.org/archive/id/draft-azimov-sidrops-aspa-verification-00.txt), June 2018: the first ASPA verification draft, its authors and their argument about BGPsec (Introduction)
- [RFC 8205 §7.9](https://www.rfc-editor.org/rfc/rfc8205.html#section-7.9): BGPsec in partial deployment (Concepts)
- [RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2): shortest AS path as a tie-break (Part 3)
- [RFC 8374 §9.5](https://www.rfc-editor.org/rfc/rfc8374.html#section-9.5): the BGPsec designers on signed peering relationships (Concepts)
- [RFC 7353 §3](https://www.rfc-editor.org/rfc/rfc7353.html#section-3): BGPsec requirements, item 3.18 on not revealing relationships (Part 2)
- [RFC 9324 §3](https://www.rfc-editor.org/rfc/rfc9324.html#section-3): route refresh trouble with ROV, expected to grow with ASPA (Concepts)
- [IETF datatracker pages](https://datatracker.ietf.org/doc/draft-ietf-sidrops-aspa-verification/) for the three drafts (aspa-verification, aspa-profile, 8210bis): their states as of 26 December 2026 (Implementation notes)
