# RPKI route origin validation

## Scenario

You run `edge` (Autonomous System (AS) 65001), the border router for a small Internet Service Provider (ISP). Your customers (`client`) bank at
AS 65003, whose web server is `203.0.113.10`. You reach the bank through `transit` (AS 65002).

You also peer directly with AS 65004, `rogue`. This morning, customers report that the bank's site
looks wrong. `rogue` has started announcing the bank's prefix, and it runs its own server, `fake`,
on the same address.

Your job: see why Border Gateway Protocol (BGP) fell for it, then deploy **route origin validation (ROV)** so `edge` can tell
a legitimate origin from a hijack, and act on the difference.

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

Both web servers answer Hypertext Transfer Protocol (HTTP) with their own name, so `curl` tells you instantly who you reached.

## Concepts for this lab

If you want the full background on how RPKI and route leaks fit together across the Internet edge,
read `inet-reading-rpki-and-leaks`. Everything you need to run and understand this lab is taught
here.

### Why BGP trusts the origin AS

Every Border Gateway Protocol (BGP) `UPDATE` message carries a list of prefixes (Network Layer
Reachability Information (NLRI)) and a sequence of Autonomous System Numbers (ASNs) in the
`AS_PATH` attribute. The rightmost AS in `AS_PATH` is the **origin AS**: the network claiming to
hold that prefix. Plain BGP (Request for Comments (RFC) 4271) has no cryptographic check on who
may originate a prefix. When two peers announce the same prefix, the router compares path quality
— local preference, then AS-path length — never legitimacy. If a hijacker announces a shorter AS
path, or a more-specific prefix (which wins by Longest-Prefix Match (LPM) before BGP even compares
attributes), routers blindly forward traffic to the hijacker.

### The RPKI chain, ROAs and Validated ROA Payloads (VRPs)

The **Resource Public Key Infrastructure (RPKI)** (RFC 6480) solves the ownership problem with a
certificate tree rooted at the five **Regional Internet Registries (RIRs)**. Each Regional
Internet Registry (RIR) publishes a **Trust Anchor Locator (TAL)** and issues a signed resource
certificate to every organisation that holds Internet Protocol (IP) space. The address holder uses
that certificate to sign a **Route Origin Authorization (ROA)** (RFC 9582) — a cryptographic
statement binding three facts:

- **Prefix:** the IPv4 or IPv6 block being authorised (for example `203.0.113.0/24`).
- **Maximum length (`maxLength`):** the longest prefix length allowed (for example `24`, meaning
  only `/24` is permitted, never `/25` or `/26`).
- **Origin AS:** the AS permitted to originate that prefix (for example `AS 65003`, or `AS 0` to
  declare that *no* AS may announce unallocated space).

Routers do not verify cryptographic signatures themselves. A separate **validator** (relying-party
software such as Routinator or rpki-client) downloads every RIR repository, checks every signature
and expiry date, and boils the result down to a flat list of **Validated ROA Payloads (VRPs)**:
plain `(prefix, maxLength, origin AS)` triples.

### Delivering VRPs over the RTR protocol

A cache server delivers VRPs to routers over the **RPKI-to-Router (RTR)** protocol (RFC 8210),
running over Transmission Control Protocol (TCP) port 323. Each RTR message is a **Protocol Data
Unit (PDU)** with an 8-byte common header (version, PDU type, Session ID, and length).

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

On start-up, the router sends a **Reset Query** (type `2`). The cache replies with a **Cache
Response** (type `3`), streams every **IPv4 Prefix** (type `4`) and **IPv6 Prefix** (type `6`)
record with the announce flag (`1`), and finishes with **End of Data** (type `7`) carrying the
current **serial number** and three timers (RFC 8210 §6):

- **Refresh** (default 3,600 s): how often the router polls for updates if it hears nothing.
- **Retry** (default 600 s): how long to wait after a failed query.
- **Expire** (default 7,200 s / 2 hours): how long cached VRPs survive if the cache becomes
  unreachable before the router flushes them and fails open to NotFound.

When a ROA changes later, the cache increments its serial and sends a **Serial Notify** (type
`0`). The router replies with a **Serial Query** (type `1`) naming its old serial, and the cache
sends only the added or withdrawn VRPs plus a new **End of Data**.

### Route Origin Validation (ROV) states and policy

For each BGP route, the router checks its VRP table (RFC 6811 §2):

1. Does any VRP **cover** the route's prefix (VRP prefix length ≤ route length, and prefix bits
   match)? If none, the state is **NotFound**.
2. Among covering VRPs, does at least one match both the route's **origin AS** and **prefix length
   ≤ `maxLength`**? If yes, the state is **Valid**; otherwise, **Invalid**.

By design, validation only attaches a state label ("set state, don't act", RFC 8481 §5). Your
inbound BGP route-map then enforces policy — almost universally **drop Invalid, accept Valid and
NotFound**. Because ROV checks only the rightmost AS in `AS_PATH`, a tight `maxLength` (RFC 9319
§5) stops forged sub-prefix hijacks, but an exact-prefix forged-origin path (`65004 65003`) still
evaluates as Valid and requires path validation (`inet-aspa`).

### Reading the `show` output in this lab

When you run `show bgp ipv4 unicast` on FRR, read each column from left to right:

| Column / code | Meaning |
|---|---|
| `V` / `I` / `N` | RPKI validation state: Valid, Invalid, or NotFound (shown once RPKI is active) |
| `*` and `>` | `*` means the next hop is reachable (valid candidate); `>` marks the **best** path installed in the Routing Information Base (RIB) |
| `Network` | Destination IPv4 prefix |
| `Next Hop` | Neighbour IP address to forward packets toward |
| `Metric` / `LocPrf` / `Weight` | Multi-Exit Discriminator (MED), Local Preference (default 100 when blank), and local Weight |
| `Path` | `AS_PATH` from left (closest neighbour) to right (origin AS), ending with origin code `i` (Interior Gateway Protocol (IGP)) |

In `show rpki prefix-table`, `24 - 24` shows the VRP's `prefix length - maxLength`, and `Origin-AS`
is the authorised origin ASN.

## Before you start

- `bgp-policy-communities-ingress-filters`: route-maps and inbound policy.

## Part 1 — Why BGP believes anyone

### The problem

BGP has no idea who owns an address. When a neighbor says "I can reach 203.0.113.0/24", BGP takes
it at its word. Then it picks the best of the paths it has heard, using rules about path *quality*
(shortest AS path, for instance), never *legitimacy*.

So a hijacker doesn't need to break anything. It only needs to make an announcement that looks
better than the real one. In February 2008, Pakistan Telecom announced a more-specific slice of
YouTube's addresses to block the site at home. The announcement leaked out, and much of the
Internet followed it for about two hours.

### See it happen

**Predict:** `edge` hears `203.0.113.0/24` from `transit` (two AS hops: `65002 65003`) and from `rogue` (one AS hop: `65004`). With plain BGP, which path will `edge` pick, and which server will `client` reach?

Run **Who answers for the bank?** from the **Tests** panel, or:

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  203.0.113.0/24   10.0.3.1                 0             0 65004 i
 *                    10.0.1.1                               0 65002 65003 i
```

```show
title: Two origins for one prefix
text: Both announcements look like ordinary routes to edge. The shorter AS path wins.
simulate:
  - {path: [bank, transit, edge], label: "203.0.113.0/24 [65002 65003]", color: "#1c7ed6", speed: 600}
  - {from: rogue, to: edge, label: "203.0.113.0/24 [65004]", at: 1.4, color: "#c92a2a"}
  - {path: [client, edge, rogue, fake], label: "GET / → fake", at: 3, color: "#e8590c"}
```

### What happened

`edge` has two paths for the same prefix. The last AS in each path is the **origin**, the network
that claims the addresses: `65003` for the real one and `65004` for the hijack. Nothing in BGP
says which origin is entitled to the prefix, so `edge` compared AS-path length (1 hop vs 2) and
picked `rogue`.

To fix this, the router needs one fact BGP can't provide: **who is allowed to originate this
prefix**.

## Part 2 — ROAs and the RTR session

### The idea

The five organisations that hand out addresses (each a **Regional Internet Registry (RIR)**) also run
a public certificate system, the **RPKI** (Resource Public Key Infrastructure). Whoever holds an
address block can publish a signed statement called a **ROA** (Route Origin Authorization):

> "AS 65003 may originate 203.0.113.0/24, and nothing longer than /24."

Think of a land registry. The RIR's certificate proves the bank holds the deed, and the ROA is the
bank's signed note naming who may build on its land. Unlike a deed, though, a ROA says nothing
about the route the traffic takes to get there. Part 4 comes back to that gap.

### From signatures to a simple list

Routers don't check signatures. A server called a **validator** (rpki-client, Routinator…) fetches
every ROA, verifies the certificate chains, and boils the result down to a plain list of
**VRPs** (validated ROA payloads): prefix, maximum length, origin AS.

The validator, or a **cache** fed by it, hands that list to routers over the **RPKI-to-Router
protocol (RTR)**, a small Transmission Control Protocol (TCP) protocol on port 323 (Request for Comments (RFC) 8210). In this lab, `rpki` runs
`stayrtr`, a cache serving a ready-made VRP file. The crypto is skipped, but the router sees
exactly what it would see in production. That file holds one VRP:

```text
203.0.113.0/24  maxLength 24  origin AS65003
```

### Watch the session start

```show
title: RTR initial sync
text: Do Task 1 with this card running. edge asks for everything; the cache sends each VRP, then marks the end.
live:
  link: edge:eth4
  filter: tcp port 323
  color: "#1c7ed6"
simulate:
  - {from: edge, to: rpki, label: "Reset Query", color: "#1c7ed6"}
  - {from: rpki, to: edge, label: "Cache Response", at: 0.8, color: "#1c7ed6"}
  - {from: rpki, to: edge, label: "IPv4 Prefix 203.0.113.0/24-24 AS65003", at: 1.6, color: "#2b8a3e"}
  - {from: rpki, to: edge, label: "End of Data (serial 0)", at: 2.4, color: "#1c7ed6"}
```

**Task 1.** Point `edge` at the cache:

```on:edge
configure terminal
rpki
 rpki cache tcp 192.168.9.10 323 preference 1
exit
end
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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-3s/irg-xe-3s-book/bgp-origin-as-validation.html
junos:
  cmd: |
    set routing-options validation group RPKI session 192.168.9.10 port 323
    # verify
    show validation session
    show validation database
  doc: https://www.juniper.net/documentation/en_US/junos/topics/reference/command-summary/show-validation-database.html
```

```text
rpki tcp cache 192.168.9.10 323 pref 1 (connected)
Prefix                                   Prefix Length  Origin-AS
203.0.113.0                                 24 -  24   65003
```

`24 - 24` is the prefix length and the maxLength: this ROA covers only the /24 itself.

### Publish a ROA and watch it arrive

Now play transit's operator. AS 65002 publishes a ROA for `198.51.100.0/24`, but not yet for
`198.51.101.0/24`. On `rpki`, add the VRP to the cache's file. stayrtr re-reads it every 10 s:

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
  - {from: rpki, to: edge, label: "Serial Notify (serial 1)", color: "#2b8a3e"}
  - {from: edge, to: rpki, label: "Serial Query (I have 0)", at: 0.8, color: "#1c7ed6"}
  - {from: rpki, to: edge, label: "Cache Response", at: 1.6, color: "#1c7ed6"}
  - {from: rpki, to: edge, label: "IPv4 Prefix 198.51.100.0/24 announce", at: 2.4, color: "#2b8a3e"}
  - {from: rpki, to: edge, label: "End of Data (serial 1)", at: 3.2, color: "#1c7ed6"}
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

If the session drops, the router keeps its VRPs for a while (the expire interval, 2 hours by
default), so a cache restart doesn't wipe out validation.

## Part 3 — Valid, Invalid, NotFound

### The rules

With VRPs loaded, `edge` labels every route by comparing it to the VRPs that **cover** it (VRPs
whose prefix contains the route's prefix; RFC 6811 §2):

| State | Rule | In this lab |
|---|---|---|
| **Valid** | a covering VRP matches the origin AS, and the route's length ≤ maxLength | `203.0.113.0/24` from 65003 |
| **Invalid** | covering VRPs exist, but none matches | `203.0.113.0/24` from 65004 |
| **NotFound** | no VRP covers the route | `198.51.101.0/24`, the client Local Area Network (LAN) |

```mermaid
flowchart TD
  A[BGP route: prefix + origin AS] --> B{Any VRP covers prefix?}
  B -->|no| C[NotFound]
  B -->|yes| D{Origin AS matches and len <= maxLength?}
  D -->|yes| E[Valid]
  D -->|no| F[Invalid]
```

NotFound is not a failure: it means "nobody has published anything about this". A large share of
the Internet still has no ROAs, so NotFound routes must keep working.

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
N*>  198.51.101.0/24  10.0.1.1                 0             0 65002 i
I*>  203.0.113.0/24   10.0.3.1                 0             0 65004 i
V*                    10.0.1.1                               0 65002 65003 i
```

**Predict:** the hijack is now labelled Invalid. What does `client` get from the bank?

```bash on:client
curl -s -m 3 http://203.0.113.10/
```

Still `hello from fake`. Look at the flags: `I*>` is Invalid, and still best.

### Why labelling isn't enough

Validation only attaches a label; it never changes path selection by itself. That is deliberate.
RFC 8481 §5 says routers must "set state, don't act": what to do with the label is the operator's
policy. Early adopters needed to watch the labels for a while before trusting them, because a
mistaken ROA would otherwise take a legitimate network offline.

The common policy today: **drop Invalid, accept Valid and NotFound**.

**Task 2.** Apply that policy to both eBGP neighbors:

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-3s/irg-xe-3s-book/bgp-origin-as-validation.html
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

### What happened

```mermaid
flowchart TD
  A["rogue sends 203.0.113.0/25 (AS 65004)"] --> B["len > maxLength 24 -> Invalid -> Dropped"]
  C["rogue forges 203.0.113.0/24 (65004 65003)"] --> D["Last AS is 65003, len 24 -> Valid -> Accepted"]
```

ROV answers "is this origin allowed?", not "is this path real?". It stops accidents and lazy
hijacks, which are most real-world incidents, but not a determined attacker who forges the origin.
Checking the rest of the path is the job of newer work: **Autonomous System Provider Authorization (ASPA)** (each AS publishes its upstream
providers, so impossible paths stand out) and **BGPsec** (RFC 8205, every AS signs the path, rarely
deployed). Clean up with `no route-map FORGE` on `rogue` when you're done.

## Implementation notes

- **Labels update, decisions may not.** When a VRP changed *after* the initial sync (here: editing
  the ROA for `198.51.100.0/24` to a different AS), FRR 10.4 updated the route's label to
  `invalid` within seconds. The route stayed installed, though, until `clear bgp ipv4 unicast
  10.0.1.1 soft in` re-ran the inbound route-map. That happened even with soft-reconfiguration
  enabled, which the FRR docs say is required for revalidation. The initial sync behaved
  correctly. After changing ROAs in a lab, re-run inbound policy and check; in production, verify
  how your platform behaves before relying on it.
- **Validation is off the data path.** FRR validates in bgpd's `rpki` module (`bgpd -M rpki`). With
  no cache connected, every route is NotFound, so a dead cache fails open, not closed.
  `neighbor X rpki strict` keeps a session down until the cache is up, if you'd rather fail closed.
- **Port.** IANA assigns tcp/323 to RTR. Many deployments use 3323 or 8282 (stayrtr's default) to
  avoid running as root.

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

- [RFC 6480](https://www.rfc-editor.org/rfc/rfc6480): the RPKI architecture, RIR certificates and ROAs (Part 2)
- [RFC 9582](https://www.rfc-editor.org/rfc/rfc9582): the ROA profile, origin AS, prefixes and maxLength (Part 2; obsoletes RFC 6482)
- [RFC 8210 §5](https://www.rfc-editor.org/rfc/rfc8210#section-5) and [§8](https://www.rfc-editor.org/rfc/rfc8210#section-8): RTR v1 PDUs (Serial Notify, Serial/Reset Query, Cache Response, Prefix, End of Data) and the start-up and incremental exchanges (Part 2)
- [RFC 6811 §2](https://www.rfc-editor.org/rfc/rfc6811#section-2): covering VRPs and the Valid / Invalid / NotFound rules (Part 3)
- [RFC 8481 §5](https://www.rfc-editor.org/rfc/rfc8481#section-5): set state, don't act; policy belongs to the operator (Part 3)
- [RFC 9319 §5](https://www.rfc-editor.org/rfc/rfc9319#section-5) (BCP 185): use minimal ROAs and avoid maxLength; the forged-origin sub-prefix hijack (Part 4)
- [RFC 8205](https://www.rfc-editor.org/rfc/rfc8205): BGPsec path validation (Part 4)
- [FRR: Prefix Origin Validation Using RPKI](https://docs.frrouting.org/en/latest/bgp.html#prefix-origin-validation-using-rpki): `rpki cache`, `match rpki`, show commands, soft-reconfiguration requirement (Tasks 1–2, Implementation notes)
- [stayrtr](https://github.com/bgp/stayrtr): the RTR cache used on `rpki`
- RIPE NCC, [YouTube hijacking: A RIPE NCC RIS case study](https://www.ripe.net/publications/news/industry-developments/youtube-hijacking-a-ripe-ncc-ris-case-study) (2008): the hijack in Part 1
