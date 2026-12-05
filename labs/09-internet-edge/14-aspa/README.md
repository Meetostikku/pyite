# Path validation with ASPA

## Scenario

You run `edge`, Autonomous System (AS) 65001. You buy transit from `transit` (AS 65002), you peer
with `rogue` (AS 65004), and you sell transit to `cust` (AS 65010), which also buys from
`transit`. Your users (`client`) bank at AS 65003, whose server is `203.0.113.10`.

You already run Route Origin Validation (ROV) on your Border Gateway Protocol (BGP) sessions from `inet-rpki-rov`, and every Invalid route is
dropped. Yet `edge` hears the bank's prefix three ways, and two of them are bad: `cust` is leaking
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
| `rpki` | Resource Public Key Infrastructure (RPKI) cache (stayrtr), plus `aspa-verify` and `aspa-filters` | | `192.168.9.10`, RPKI-to-Router (RTR) on tcp/323 |

`edge` sets local preference by relationship: customer 200, peer 150, provider 100.

## Concepts for this lab

For the foundation on RPKI, Route Origin Validation (ROV) and RFC 9234 route-leak defence, read
`inet-reading-rpki-and-leaks`. Everything specific to **Autonomous System Provider Authorization
(ASPA)** path verification is taught here.

### Why ROV and Only to Customer (OTC) still leave gaps

Route Origin Validation (ROV, Request for Comments (RFC) 6811) inspects only the **rightmost**
Autonomous System (AS) in `AS_PATH`—checking who originated the prefix, never how the route got to
you. Two major attacks therefore pass ROV as **Valid**:

- **Forged-origin hijack:** an attacker (AS 65004) appends the victim's real origin AS (65003) at
  the end of its announcement (`65004 65003`). The origin matches the Route Origin Authorization
  (ROA), so ROV sees nothing wrong even though AS 65004 has no link to AS 65003.
- **Unstamped route leak:** a multihomed customer leaks a provider's route to another provider.
  RFC 9234's Only to Customer (OTC) attribute catches this *only* if an upstream or peer along the
  path deployed BGP roles and stamped the route.

**ASPA** closes both gaps by cryptographically attesting *every customer-to-provider edge* in the
path, letting receivers detect forged origins and unstamped leaks without relying on intermediate
routers to stamp OTC.

### ASPA signed objects and RTR version 2

An **ASPA record** (`draft-ietf-sidrops-aspa-profile`) is a cryptographically signed RPKI object
published by a **Customer AS**, listing its set of authorised **Provider ASes** (its upstream
transit providers). Publishing an ASPA record reveals nothing about your customers or peers, and
immediately protects your own prefixes wherever ASPA validation runs. A transit-free (Tier-1)
network with no upstream providers publishes **`AS 0`** as its sole provider entry, asserting that
no AS may legitimately appear above it as a provider.

RPKI validators verify ASPA signatures and deliver the resulting `(customer_asid, providers[])`
records to routers over **RPKI-to-Router (RTR) version 2** (`draft-ietf-sidrops-8210bis`, ASPA
Protocol Data Unit (PDU) type `11`). Because FRR 10.4 speaks only RTR version 1, this lab runs the
exact verification algorithm on `rpki` (`aspa-verify`) and enforces the upstream verdict on `edge`
with generated AS-path filters.

```figure
type: header
title: RTR version 2 ASPA PDU (draft-ietf-sidrops-8210bis, ASPA PDU section)
fields:
  - {name: Protocol Version, short: Ver, bits: 8, value: 2, about: "RTR version 2 adds ASPA"}
  - {name: PDU Type, short: Type, bits: 8, value: 11, about: "11 means ASPA"}
  - {name: Reserved flags, short: Rsv, bits: 7, about: "Sent as zero"}
  - {name: Announce, short: A, bits: 1, about: "1 adds this record, 0 withdraws it"}
  - {name: Zero, bits: 8, about: "Sent as zero"}
  - {name: Length, bits: 32, about: "Whole PDU in bytes"}
  - {name: Customer Autonomous System Number, short: Customer AS, bits: 32, highlight: true, about: "The AS that published the ASPA"}
  - {name: Provider Autonomous System Numbers, short: Provider ASes, bits: var, highlight: true, about: "Its authorised providers, 4 bytes each"}
```

### The hop check and ramp lengths (`draft-ietf-sidrops-aspa-verification`)

A valley-free BGP path climbs from the origin through providers (**up-ramp**), optionally crosses
one lateral peer hop at the peak, and descends through customers (**down-ramp**):

```mermaid
flowchart LR
  O["Origin AS1"] -->|"Up-ramp (Provider+)"| P1["Peak / Provider"]
  P1 -.->|"Optional 1 peer hop"| P2["Peer / Provider"]
  P2 -->|"Down-ramp (Provider+ reversed)"| N["Neighbour ASN"]
```

Before verifying an `AS_PATH`, the router collapses consecutive duplicate ASes (removing prepends)
and rejects any path containing an `AS_SET` as **Invalid** (§5.1). Numbering the collapsed path
from the origin ($AS_1$) to the neighbour ($AS_N$), the router runs a **hop check** on every
adjacent pair $(A, B)$ (§5.3):

- **Provider+:** $A$ published an ASPA record and $B$ *is* in $A$'s provider set.
- **Not Provider+:** $A$ published an ASPA record and $B$ is *not* in $A$'s provider set.
- **No Attestation:** $A$ has no ASPA record.

From these hop checks, the algorithm computes two pairs of **ramps** (§5.4):

- **Up-ramp** (climbing customer → provider from $AS_1$): `min_up_ramp` stops at the first hop
  that is *not* `Provider+`; `max_up_ramp` stops at the first `Not Provider+` hop.
- **Down-ramp** (climbing from $AS_N$ back toward the peak): `min_down_ramp` and `max_down_ramp`
  mirror the same counts from the far end.

### Upstream versus downstream verification (worked example)

The final verdict depends on the relationship with the neighbour that sent the route:

- **Upstream verification (§5.5, routes from a customer, lateral peer, or route server):** a
  valley-free route from a customer or peer must be a *pure climb* (`max_down_ramp = 0`).
  - If `max_up_ramp < N` (any hop is `Not Provider+`): **Invalid**.
  - Else if `min_up_ramp < N` (at least one hop has `No Attestation`): **Unknown**.
  - Else (`min_up_ramp == N`, every hop is `Provider+`): **Valid**.
- **Downstream verification (§5.6, routes from a transit provider):** the path may climb, cross at
  most one peer hop, and descend.
  - If `max_up_ramp + max_down_ramp < N` (a valley exists—climb and descent cannot meet within one
    hop): **Invalid**.
  - Else if `min_up_ramp + min_down_ramp < N`: **Unknown**.
  - Else: **Valid**.

For example, when `cust` leaks `65010 65002 65003` to `edge` (upstream check, origin-first
`65003 → 65002 → 65010`, $N=3$), hop 1 (`65003 → 65002`) is `Provider+`, while hop 2
(`65002 → 65010`) is `Not Provider+` because `65002` published `AS 0`. That caps `max_up_ramp = 2
< 3`, so the leak is **Invalid**. By contrast, `65002 65003` arriving from `transit` (downstream
check, $N=2$) has `min_up_ramp = max_up_ramp = 2`, returning **Valid**. Operators drop **Invalid**
routes and accept **Valid** and **Unknown** (§5.7), enabling safe incremental deployment.

### Reading `aspa-verify` and FRR AS-path regular expressions

`aspa-verify <up|down> <AS_PATH>` reverses the BGP path into origin-first order, prints each hop's
check (`Provider+`, `Not Provider+`, `No Attestation`), reports all four ramp values, and gives the
verdict. In FRR `bgp as-path access-list` regular expressions, `^` anchors the start of the path
(your immediate neighbour) and `_` matches a space or either end of the path.

## Before you start

- `inet-rpki-rov`: Route Origin Authorizations (ROAs), the RTR cache, Valid / Invalid / NotFound.
- `inet-route-leaks`: customer, peer and provider; valley-free export; leaks and the Only to Customer (OTC) attribute.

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
(`65002 65003`), `cust` (`65010 65002 65003`) and `rogue` (`65004 65003`). Which survive, and
which wins?

```on:edge
show bgp ipv4 unicast
```

```vendors
ios-xe:
  cmd: show ip bgp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
```

```text
RPKI validation codes: V valid, I invalid, N Not found
     Network          Next Hop            Metric LocPrf Weight Path
V*>  203.0.113.0/24   10.0.4.1                      200      0 65010 65002 65003 i
V*                    10.0.3.1                 0    150      0 65004 65003 i
V*                    10.0.1.1                      100      0 65002 65003 i
```

All three are `V`, Valid. The leaked path wins on local preference, and your users' traffic
detours through your customer's small network. Run **Trace the path to the bank** from **Tests**:
hop 2 is `10.0.4.1`, `cust`.

```show
title: Two bad paths, both Valid
text: Start the card, then on cust run clear bgp ipv4 unicast 10.0.4.0 soft out to resend its routes.
live:
  link: edge:eth3
  filter: tcp port 179
  match: UPDATE
  color: "#c92a2a"
simulate:
  - {path: [bank, transit, edge], label: "[65002 65003] real", color: "#1c7ed6", speed: 600}
  - {path: [transit, cust, edge], label: "[65010 65002 65003] leak", at: 1.4, color: "#c92a2a"}
  - {from: rogue, to: edge, label: "[65004 65003] forged", at: 2.8, color: "#c92a2a"}
  - {path: [client, edge, cust, transit, bank, web], label: "traffic detours", at: 4, color: "#e8590c"}
```

### What happened

Each path ends in `65003`, and the ROA says AS 65003 may originate the /24, so ROV is satisfied
three times. The leak is a real path that went "down" from `transit` to `cust` and then back "up"
to you. The forgery is a path that never existed: `rogue` has no link to the bank at all.

`inet-route-leaks` stopped a leak with OTC, but only because a network upstream ran BGP roles and
stamped the route. `transit` runs no roles here, so the leaked route arrives unstamped. To catch
both, `edge` needs one more fact per AS: **who are its providers?**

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

A network with no providers at all, such as a large transit network, publishes **AS0** (Autonomous System 0, a reserved number) as its only
provider. `transit`'s record says exactly that, and it's a strong statement: "anyone who appears to
have received my routes from me, going up, is wrong."

Records are RPKI signed objects, like ROAs, defined in draft-ietf-sidrops-aspa-profile. A
validator checks the signatures and hands routers a plain list, the same way it turns ROAs into
validated ROA payloads (VRPs).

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

Your router never sees them. Records travel to routers in an ASPA Protocol Data Unit (PDU),
which exists only in version 2 of RTR (draft-ietf-sidrops-8210bis). FRR 10.4 speaks version 1,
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
      - {from: edge, to: rpki, label: "Reset Query (v1)", color: "#1c7ed6"}
  - caption: The cache answers with every VRP, then End of Data. ROV works as in inet-rpki-rov.
    send:
      - {from: rpki, to: edge, label: "IPv4 Prefix 203.0.113.0/24", color: "#2b8a3e"}
      - {from: rpki, to: edge, label: "End of Data", at: 0.8, color: "#1c7ed6"}
  - caption: An ASPA PDU is type 11, defined only for version 2. On a version 1 session it is never sent.
    send:
      - {from: rpki, to: edge, label: "ASPA AS65003", color: "#c92a2a", drop: "RTR v1 only"}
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

The tool removes prepends first (an AS repeated next to itself counts once) and numbers the path
from the origin, as the draft does. `max_up_ramp` is how far the climb provably goes: 2 of the 3
ASes, so the path can't be a pure climb.

**Predict:** work the forged path `65004 65003` from `rogue`, a peer, by hand. Which hop fails,
and why? Then check with `aspa-verify up 65004 65003`.

### Downstream: routes from a provider

A route from your provider may have climbed, crossed and descended, so the check is weaker (§5.6).
It looks for the climb from the origin end and the descent from your end. The path is **Invalid**
only if they can't meet: the gap between them is more than one hop, a valley.

```bash on:rpki
aspa-verify down 65002 65003
```

The climb is 2 hops long (`max_up_ramp=2`) and covers the whole path, so it's Valid. The same
path received from a customer would be checked upstream instead: the direction depends on who
sent it, so a router must know each neighbor's relationship (the BGP roles of Request for Comments (RFC) 9234
can supply it).

### What happened

The forged path fails at its first hop: `rogue` wrote `65003` behind `65004`, but the bank
lists only `65002`. A forger must invent a hop to connect itself to the victim, and the victim's
record says that hop doesn't exist. The leak fails one hop later, where `transit`'s AS0 says it
has no providers.

Neither check needed a single prefix list. Each verdict comes from a handful of small records,
one per AS, that change only when an AS buys or drops transit.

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
show bgp ipv4 unicast 203.0.113.0/24
```

```vendors
junos:
  cmd: |
    # Junos AS-path regexes match whole AS numbers and the whole path: ". .*" = one AS, then any
    set policy-options as-path ASPA-65002 ". .* 65002 .*"
    set policy-options policy-statement FROM-CUST term aspa-65002 from as-path ASPA-65002
    set policy-options policy-statement FROM-CUST term aspa-65002 then reject
  doc: https://www.juniper.net/documentation/us/en/software/junos/routing-policy/topics/concept/policy-configuring-as-path-regular-expressions-to-use-as-routing-policy-match-conditions.html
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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
```

But fixing one blind spot exposed the other. The forged path from `rogue` is next in line, a peer
at local preference 150 beats your provider at 100, and `rogue` drops what it attracts. Its
`203.0.113.0/24` points at a blackhole.

### Generate them all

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
- **Status of the drafts.** draft-ietf-sidrops-aspa-profile-31 and
  draft-ietf-sidrops-aspa-verification-31 were in Internet Engineering Task Force (IETF) Last Call
  in November 2026, with no RFC number yet.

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

- [draft-ietf-sidrops-aspa-verification-31 §5](https://datatracker.ietf.org/doc/draft-ietf-sidrops-aspa-verification/): the provider authorization function (§5.3), ramp lengths (§5.4), upstream (§5.5) and downstream (§5.6) verification, mitigation policy (§5.7) (Parts 3–4, `aspa-verify`)
- [draft-ietf-sidrops-aspa-profile-31 §3](https://datatracker.ietf.org/doc/draft-ietf-sidrops-aspa-profile/): the ASPA object, customer AS, provider list, AS0 (Part 2)
- [draft-ietf-sidrops-8210bis-29 §5.12](https://datatracker.ietf.org/doc/draft-ietf-sidrops-8210bis/): RTR version 2 and the ASPA PDU (Part 2, Implementation notes)
- [RFC 6811 §2](https://www.rfc-editor.org/rfc/rfc6811#section-2): ROV looks only at the origin AS (Part 1)
- [RFC 7908 §3](https://www.rfc-editor.org/rfc/rfc7908#section-3): route leak types (Part 1)
- [RFC 9234 §5](https://www.rfc-editor.org/rfc/rfc9234#section-5): BGP roles and OTC, which need roles along the path (Parts 1, 3)
- [RFC 8205](https://www.rfc-editor.org/rfc/rfc8205): BGPsec path signing (Further consideration)
- [FRR: BGP, RPKI and AS-path access lists](https://docs.frrouting.org/en/latest/bgp.html): `bgp as-path access-list`, `match as-path`, `rpki reset`; the development branch's "ASPA AS_PATH Verification" section (Part 4, Implementation notes)
- [FRR pull request 23470, bgpd: Add ASPA support](https://github.com/FRRouting/frr/pull/23470): merged to master on 2026-10-20 (Implementation notes)
- [stayrtr releases](https://github.com/bgp/stayrtr/releases): 0.6.1 removed preliminary ASPA support (Implementation notes)
- Doug Madory, APNIC blog, [What can be learned from BGP hijacks targeting cryptocurrency services?](https://blog.apnic.net/2022/11/07/what-can-be-learned-from-bgp-hijacks-targeting-cryptocurrency-services/) (2022): the Celer Bridge forged-origin hijack (Part 1)
