# Ingress filtering with prefix-sets and AS-path regular expressions

## Scenario

You run **Autonomous System (AS) 65001** (`isp`, Nokia SR Linux), a regional Internet Service Provider (ISP) with three External Border Gateway Protocol (eBGP) neighbors running FRRouting (FRR): paying customer `cust` (AS 65100), settlement-free peer `peer` (AS 65200), and upstream provider `transit` (AS 65300). Right now `isp` runs wide-open `accept` policies on every peer, admitting an unauthorized customer prefix (`198.18.99.0/24`) and a third-party route leaked by `peer` (`198.51.201.0/24`, `AS_PATH [65200, 65999]`). Your job is to lock down ingress with a prefix-set and an AS-path regular expression.

| Node | Platform | Role / AS | Key prefixes / links |
|---|---|---|---|
| `isp` | SR Linux | Regional ISP, AS 65001 | `e1-1` → `cust`, `e1-2` → `peer`, `e1-3` → `transit` |
| `cust` | FRR | Customer, AS 65100 | `192.168.1.0/24` (`h1`), `198.51.100.0/24`, `198.51.101.0/24`, rogue `198.18.99.0/24` |
| `peer` | FRR | Peer, AS 65200 | `192.168.2.0/24` (`h2`), `198.51.200.0/24`, leaked `198.51.201.0/24` (`65200 65999`) |
| `transit` | FRR | Transit, AS 65300 | `203.0.113.0/24`, backup `198.51.200.0/24` |

## Concepts for this lab

Before applying commercial preferences, every External Border Gateway Protocol (eBGP) border router must verify that a neighbor is actually authorized to announce each incoming prefix (Request for Comments (RFC) 7454). Without ingress filters, a single typo at a customer site can hijack another network's addresses (`198.18.99.0/24`), and a misconfigured peer can leak a third party's routes (`198.51.201.0/24`, `AS_PATH [65200, 65999]`) into your backbone and out to your transit provider.

BGP routing policies follow an **allowlist** model: statements in an `import-policy` are evaluated **top to bottom**, stopping at the first statement that matches (`accept` or `reject`), and any route that matches no statement falls through to `default-action reject`. Operators combine two complementary filters inside that pipeline:

- **Prefix-sets (Internet Protocol (IP) allowlists):** Match both a base prefix and an allowed **mask-length range** (`exact`, or a range such as `/22`–`/24`). For example, `192.168.1.0/24 exact` admits `192.168.1.0/24`, while rejecting both a broader aggregate (`192.168.0.0/23`) and a more-specific hijack (`192.168.1.0/25`). Production Internet Service Providers (ISPs) generate customer prefix-sets automatically from Internet Routing Registry (IRR) records and Resource Public Key Infrastructure (RPKI) Route Origin Authorizations (ROAs).
- **AS-path regular expressions (`as-path-set`):** Convert the route's `AS_PATH` into a space-separated string (for example, `"65200"` or `"65200 65999"`) and match it with a regular expression. By default SR Linux 25.10 matches in `asn` mode, one complete AS number at a time, so `65200` can't match part of `165200`. Anchors are essential: `^` matches the start of the path and `$` matches the end. Thus `^65200$` matches **only** `[65200]` (directly originated by `peer` with no prepends) and rejects `[65200, 65999]`. (FRR and Cisco IOS-XE match character by character and provide `_` as a boundary delimiter.)

```mermaid
flowchart LR
  IN["Adj-RIB-In<br/>from cust / peer"] --> MATCH{"Matches prefix-set<br/>or as-path-set?"}
  MATCH -->|Yes: accept| LOC["Loc-RIB & FIB<br/>(active route)"]
  MATCH -->|No: default reject| REJ["Stays in Adj-RIB-In<br/>Invalid: Rejected_Route"]
```

Neither filter is sufficient on its own. An AS-path filter like `^65200$` stops `peer` from leaking routes learned from AS `65999`, yet it cannot stop `peer` from hijacking someone else's prefix by originating it directly from AS `65200`. Conversely, a prefix-set alone does not verify the transit ASes in the path. Real Internet borders therefore layer prefix-sets, AS-path filters, max-prefix limits, and RPKI Route Origin Validation (ROV).

Notice how **why** you choose one filter over the other depends on the neighbor's business role. A single-homed customer (`cust`, AS `65100`) owns a small, well-defined list of prefixes (`192.168.1.0/24`, `198.51.100.0/24`, `198.51.101.0/24`), so an explicit `exact` prefix-set (`cust-prefixes`) is the strictest, safest ingress gate — it catches both typos and unauthorized subnets (`198.18.99.0/24`) immediately. A settlement-free peer (`peer`, AS `65200`), on the other hand, may add or renumber prefixes behind its AS, so operators combine an `as-path-set` (`^65200$` for a single-AS peer, or an IRR-generated `AS-SET` for a peer with downstream customers) with a prefix filter and max-prefix cap so the peer can never leak a third party's transit routes (`[65200, 65999]`).

Trace what happens inside `isp` the moment you commit `import-cust` and `import-peer`. SR Linux does not tear down either Transmission Control Protocol (TCP) session; instead, it re-evaluates every route already sitting in `Adj-RIB-In` in memory against the updated policies. `198.18.99.0/24` misses `cust-prefixes` and hits `default-action reject`; `198.51.201.0/24` fails `^65200$` because `65999` follows `65200`. Both prefixes are removed from `Loc-RIB` and the Forwarding Information Base (FIB), and `isp` immediately transmits Border Gateway Protocol (BGP) `UPDATE` withdrawals to `peer` and `transit` so the leaked routes vanish across the rest of the network.

In `show` output, confirm both effects: `198.18.99.0/24` and `198.51.201.0/24` disappear from `show network-instance default route-table ipv4-unicast summary`, while `show network-instance default protocols bgp routes ipv4 prefix ... detail` still displays them in `Adj-RIB-In` with `Invalid Reason : Rejected_Route`. Keeping rejected routes in `Adj-RIB-In` is operationally invaluable: you can verify *what* a neighbor is trying to advertise and *why* your policy dropped it without running a live packet capture or resetting the session. See `bgp-reading-policy-and-communities` for the full regex table and community architecture.

## Before you start

- `bgp-best-path-multipath-ecmp`: Border Gateway Protocol (BGP) decision process, `LOCAL_PREF`, and SR Linux / FRR routing policy.

## Prefix-sets and AS-path regular expressions

Before any business policy runs, a border router must drop routes a neighbor has no right to announce (Request for Comments (RFC) 7454). Operators combine two checks at ingress:

- **Prefix-sets (allowlist by Internet Protocol (IP) range):** A customer owns a small, known set of prefixes — in production, built automatically from Internet Routing Registry (IRR) records or Resource Public Key Infrastructure (RPKI) Route Origin Authorizations (ROAs). Here, `cust-prefixes` permits only `192.168.1.0/24`, `198.51.100.0/24`, and `198.51.101.0/24`, so `198.18.99.0/24` hits `default-action reject`.
- **AS-path regular expressions (`as-path-set`):** Where a peer should advertise only its own directly originated networks, the anchored regex `^65200$` requires the entire `AS_PATH` to start (`^`) and end (`$`) with `65200`. It accepts `[65200]` and rejects any multi-AS leak such as `[65200, 65999]`.

Step through the routes `cust` and `peer` send, and how each check treats them once Task 1 is in place:

```show
title: Two checks at isp's ingress
text: Simulated. What import-cust and import-peer will do after Task 1.
tables:
  "isp: import result":
    columns: [prefix, from, AS_PATH, result]
    rows: []
simulate:
  - caption: cust announces its three owned prefixes and 198.18.99.0/24, which it doesn't own. import-cust checks each prefix against cust-prefixes.
    send: [{from: cust, to: isp, label: "4 prefixes, AS_PATH 65100", color: "#2b8a3e"}]
    ports: {isp:e1-1: {text: cust-prefixes, tone: info}}
    tables: {"isp: import result": {set: [["192.168.1.0/24", cust, "65100", accept], ["198.51.100.0/24", cust, "65100", accept], ["198.51.101.0/24", cust, "65100", accept]]}}
  - caption: 198.18.99.0/24 misses the allowlist and falls through to default-action reject.
    send: [{from: cust, to: isp, label: "198.18.99.0/24", color: "#c92a2a", drop: "not in cust-prefixes"}]
    tables: {"isp: import result": {set: [["198.18.99.0/24", cust, "65100", "reject (default)"]]}}
  - caption: peer announces its own 192.168.2.0/24 with AS_PATH 65200. It matches ^65200$ exactly, so import-peer accepts it.
    send: [{from: peer, to: isp, label: "192.168.2.0/24 65200", color: "#2b8a3e"}]
    ports: {isp:e1-2: {text: "^65200$", tone: info}}
    tables: {"isp: import result": {set: [["192.168.2.0/24", peer, "65200", accept]]}}
  - caption: peer also passes on 198.51.201.0/24 with AS_PATH 65200 65999, a third party's route. 65999 follows 65200, so ^65200$ fails and the route is rejected.
    send: [{from: peer, to: isp, label: "198.51.201.0/24 65200 65999", color: "#c92a2a", drop: "fails ^65200$"}]
    tables: {"isp: import result": {set: [["198.51.201.0/24", peer, "65200 65999", "reject (default)"]]}}
```

Inspect the current leaks on `peer` and `transit` before changing anything:

```on:peer
show bgp ipv4 unicast
```

```on:transit
show bgp ipv4 unicast
```

`peer` holds `198.18.99.0/24` and `203.0.113.0/24` via `isp`, while `transit` holds `192.168.2.0/24` and `198.51.201.0/24` (`65001 65200 65999`) via `isp`.

On `isp`, `show network-instance default protocols bgp neighbor` sums up each session as
`[Rx/Active/Tx]`. Before Task 1, one run read `[12/4/8]` for `cust`, `[12/3/9]` for `peer` and
`[12/1/11]` for `transit`. Each neighbor sends `isp` 12 routes, but most of them are `isp`'s own
routes coming back: an FRR neighbor re-advertises everything it learned to every eBGP peer,
including the one it learned it from, with `65001` in the path. `isp` refuses those as AS-path
loops (RFC 4271 §9.1.2), which is why only 4, 3 and 1 routes are active. Rx counts what arrived,
not what was usable.

**Predict:** Once `import-cust` and `import-peer` switch to `default-action reject`, what will `isp`'s route table and BGP `detail` view show for `198.18.99.0/24` and `198.51.201.0/24`?

**Task 1.** On `isp` (SR Linux), define `prefix-set cust-prefixes` (`192.168.1.0/24`, `198.51.100.0/24`, `198.51.101.0/24`, `exact`) and `as-path-set peer-only` (`^65200$`), and enforce them in `import-cust` and `import-peer` with `default-action policy-result reject`:

```on:isp
enter candidate
set / routing-policy prefix-set cust-prefixes prefix 192.168.1.0/24 mask-length-range exact
set / routing-policy prefix-set cust-prefixes prefix 198.51.100.0/24 mask-length-range exact
set / routing-policy prefix-set cust-prefixes prefix 198.51.101.0/24 mask-length-range exact
set / routing-policy as-path-set peer-only as-path-set-member [ "^65200$" ]
set / routing-policy policy import-cust statement 10 match prefix prefix-set cust-prefixes
set / routing-policy policy import-cust statement 10 action policy-result accept
set / routing-policy policy import-cust default-action policy-result reject
set / routing-policy policy import-peer statement 10 match bgp as-path as-path-set peer-only
set / routing-policy policy import-peer statement 10 action policy-result accept
set / routing-policy policy import-peer default-action policy-result reject
commit now
```

Verify that both `198.18.99.0/24` and `198.51.201.0/24` vanished from `isp`'s route table and show `Invalid Reason : Rejected_Route` in BGP:

```on:isp
show network-instance default route-table ipv4-unicast summary
show network-instance default protocols bgp routes ipv4 prefix 198.18.99.0/24 detail
show network-instance default protocols bgp routes ipv4 prefix 198.51.201.0/24 detail
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

Step through where each route ends up on `isp`: BGP keeps every one it received, but only the accepted ones reach the route table:

```show
title: Ingress filters drop unauthorized prefixes and third-party AS leaks at the border
text: After Task 1, isp admits only cust's authorized prefixes and peer's directly originated ^65200$ routes into Loc-RIB.
tables:
  "isp":
    columns: [prefix, in BGP, route table]
    rows: []
simulate:
  - caption: cust's 198.18.99.0/24 arrives and is kept in BGP. import-cust finds it missing in cust-prefixes, so default-action reject marks it Rejected_Route and it never reaches the route table.
    send:
      - {from: cust, to: isp, label: "198.18.99.0/24 (DENY prefix-list)", color: "#c92a2a", drop: "not in cust-prefixes", pdu: {proto: BGP UPDATE, NLRI: 198.18.99.0/24, AS_PATH: "65100", NEXT_HOP: 10.0.1.1}, tag: [NLRI]}
    tables: {"isp": {set: [["198.18.99.0/24", "rejected", "no"]]}}
  - caption: cust's 192.168.1.0/24 is on the allowlist, so it is stored and accepted.
    send:
      - {from: cust, to: isp, label: "192.168.1.0/24 (ACCEPT)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65100", NEXT_HOP: 10.0.1.1}, tag: [NLRI]}
    tables: {"isp": {set: [["192.168.1.0/24", "accepted", "yes"]]}}
  - caption: peer's 198.51.201.0/24 carries AS_PATH 65200 65999, a route peer learned from someone else. It is kept, but ^65200$ fails, so it is marked Rejected_Route and stays out of the route table.
    send:
      - {from: peer, to: isp, label: "198.51.201.0/24 [65200 65999] (REJECT)", color: "#c92a2a", drop: "fails ^65200$", pdu: {proto: BGP UPDATE, NLRI: 198.51.201.0/24, AS_PATH: 65200 65999, NEXT_HOP: 10.0.2.1}, tag: [NLRI, AS_PATH]}
    tables: {"isp": {set: [["198.51.201.0/24", "rejected", "no"]]}}
  - caption: peer's own 192.168.2.0/24, AS_PATH 65200, matches ^65200$ exactly and is accepted. The route table holds only the accepted routes; BGP's detail view still lists the rejected two, with Invalid Reason Rejected_Route.
    send:
      - {from: peer, to: isp, label: "192.168.2.0/24 [65200] (ACCEPT)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS_PATH: "65200", NEXT_HOP: 10.0.2.1}, tag: [NLRI, AS_PATH]}
    tables: {"isp": {set: [["192.168.2.0/24", "accepted", "yes"]]}}
```

### What happened

`isp` re-evaluated `Adj-RIB-In` (Adjacent Routing Information Base In) without dropping either Transmission Control Protocol (TCP) session: the neighbor table's `Uptime` kept counting through the commit, and captures on `peer` and `transit` show no new `OPEN`. `198.18.99.0/24` missed `cust-prefixes` and hit `default-action reject`, while `198.51.201.0/24` failed `^65200$` because `65999` followed `65200`. Both routes left `Loc-RIB` (Local RIB) and the Forwarding Information Base (FIB) and were withdrawn from `isp`'s other neighbors.

The detail view for the leaked route, after Task 1:

```text
Network: 198.51.201.0/24
Received Paths: 1
  Path 1: <>
    Route source      : neighbor 10.0.2.1
    Route Preference  : MED is -, No LocalPref
    BGP next-hop      : 10.0.2.1
    Path              :  i [65200, 65999]
    ...
    Invalid Reason    : Rejected_Route
```

`Path 1: <>` is empty where an accepted route shows flags such as `<Best,Valid,Used,>`: the path is
stored, but nothing about it is used. `No LocalPref` follows from that, because the import policy
that would have set one rejected it. The route table (`route-table ipv4-unicast summary`) keeps six
BGP routes, every one with preference `170`, SR Linux's default for eBGP routes.

**What crossed the wire.** Captures on `peer:eth1` and `transit:eth1` during the commit caught
exactly two `UPDATE` messages from `isp`, two seconds apart in our run: to `peer`, a withdrawal of
`198.18.99.0/24`; to `transit`, a withdrawal of `198.51.201.0/24` and `198.18.99.0/24` together.
About 50 milliseconds after each, the neighbor sent `isp` a withdrawal of its own for the same
prefixes: the echoed copies it had been offering back, which it could no longer offer once it had
lost its own route.

A pure withdrawal is the smallest `UPDATE` there is. The one to `peer` is 27 bytes:

```figure
type: header
title: "UPDATE from isp to peer withdrawing 198.18.99.0/24"
note: "Layout from RFC 4271 §4.1, §4.3."
fields:
  - {name: Marker, bits: 128, value: "all ones", about: "16 bytes of 0xff in every BGP message"}
  - {name: Length, bits: 16, value: 27, about: "Whole message in bytes, header included"}
  - {name: Type, bits: 8, value: "2 (UPDATE)"}
  - {name: Withdrawn Routes Length, bits: 16, value: 4}
  - {name: Prefix length, bits: 8, value: 24, highlight: true}
  - {name: Prefix, bits: 24, value: "198.18.99", highlight: true, about: "Only as many bytes as the prefix length needs"}
  - {name: Total Path Attribute Length, bits: 16, value: 0, about: "No attributes and no new routes: a withdrawal only"}
```

The one to `transit` is 31 bytes: the same 23 bytes of header and empty attributes, plus two
4-byte withdrawn prefixes.

```show
title: Rejected at import means withdrawn everywhere
text: Simulated. What isp's neighbors saw after Task 1.
simulate:
  - caption: Before Task 1, isp had passed 198.18.99.0/24 on to peer and 198.51.201.0/24 on to transit. Both were leaks.
    ports: {peer:eth1: {text: "has 198.18.99/24", tone: bad}, transit:eth1: {text: "has 198.51.201/24", tone: bad}}
  - caption: The new import policies drop both routes from isp's Loc-RIB. isp can't advertise what it no longer has, so it sends withdrawals.
    send:
      - {from: isp, to: peer, label: "WITHDRAW 198.18.99.0/24", color: "#c92a2a"}
      - {from: isp, to: transit, label: "WITHDRAW 198.51.201.0/24", color: "#c92a2a"}
    ports: {peer:eth1: {text: clean, tone: ok}, transit:eth1: {text: clean, tone: ok}}
  - caption: Both TCP sessions stayed up throughout. Only the routes changed.
```

<details class="deeper"><summary>Going deeper: AS-path regex delimiters across vendors</summary>

SR Linux 25.10 puts the expression (`^65200$`) under `as-path-set <name> as-path-set-member` and, by default (`regex-mode asn`), matches it one complete AS number at a time; `regex-mode character` matches character by character instead. FRR and Cisco IOS-XE match character by character and support the `_` boundary delimiter (`^65200$` or `_65200_`) in `bgp as-path access-list`; in FRR `_` matches a space, a comma, a brace, a parenthesis, or the start or end of the string.

</details>

<details class="deeper"><summary>Going deeper: prefix matching, bit by bit</summary>

A prefix filter answers two questions about each route: do its first *N* bits equal the filter's
base prefix, and is the route's own length inside the allowed range?

**SR Linux `mask-length-range`.** A `prefix-set` entry is a base prefix plus a range of lengths.
`192.168.0.0/16 mask-length-range 16..24` matches any prefix whose first 16 bits are `192.168` and
whose own length is between 16 and 24: `192.168.0.0/16`, `192.168.1.0/24` and `192.168.4.0/22` all
match, `192.168.1.0/25` doesn't (too long) and `192.0.0.0/8` doesn't (too short). `exact` is
shorthand for "the base length only".

**Three classic mistakes:**

- **Too wide a range.** `0.0.0.0/0 le 32` (or `0.0.0.0/0 mask-length-range 0..32`) matches every
  IPv4 route there is. It sometimes appears as a "temporary" catch-all and stays for years.
- **Forgetting more-specifics.** A customer who owns `198.51.100.0/22` and may announce its `/24`s
  needs `198.51.100.0/22` with lengths 22 to 24. `exact` blocks the `/24`s; no upper bound lets a
  typo announce `/32`s.
- **Filtering the base but not the length.** Without a length check, `192.168.1.0/25` from a
  customer would pass a filter meant for `192.168.1.0/24` and, being more specific, win in every
  forwarding table that accepts it.

SR Linux keeps rejected routes visible in `Adj-RIB-In` (`Rejected_Route`), which is exactly what you want for an audit like this.

</details>

<details class="deeper"><summary>Going deeper: where real filter data comes from, and what each check misses</summary>

**Internet Routing Registries.** Operators publish *route objects* ("prefix P may be originated by
AS X") and *AS-SETs* ("AS X and its customers") in databases such as RADb or the regional
registries' databases. Providers expand a customer's AS-SET with a tool such as `bgpq4` into a
prefix list and regenerate it on a schedule. The weakness is trust: a filter built from IRR data is only as
good as the registry's checks on who may create the objects.

**Resource Public Key Infrastructure (RPKI).** Route Origin Authorizations are signed by the
address holder, so they can't be forged the same way. Route Origin Validation (ROV) checks the
origin AS of each route against them (`inet-rpki-rov`). It still can't see the rest of the path.

**What each check stops, and what it misses:**

| Check | Stops | Misses |
|---|---|---|
| prefix list | wrong prefixes from this neighbor | a leak of a prefix the neighbor *is* allowed to send, via the wrong path |
| AS-path filter | third-party routes behind a peer | the peer originating someone else's prefix itself |
| max-prefix | a full-table leak | one bad prefix among good ones |
| ROV | wrong origin AS | a correct origin with a forged or leaked path |

**Max-prefix in practice.** Set it a comfortable margin above what the neighbor normally sends (for example,
twice), using the counts peers publish in PeeringDB. Too tight, and a peer's
normal growth tears the session down; too loose, and a leak gets through before the limit bites.

</details>

```quiz
question: "`peer` announces `198.51.201.0/24` with AS_PATH `65200 65999`. Why does `^65200$` reject it?"
choices:
  - text: "The path must be exactly `65200` from start to end, and here `65999` follows"
    correct: true
    why: "`^` anchors the start and `$` the end, so only a path of AS 65200 alone matches. That's how directly originated routes are told apart from re-advertised ones."
  - text: "`65999` is a private ASN"
    why: "The filter doesn't care which ASNs are private; it only compares the path text with the pattern."
  - text: "The prefix isn't in `cust-prefixes`"
    why: "`cust-prefixes` is applied in `import-cust`, on `cust`'s session. `import-peer` checks the AS_PATH."
```

```quiz
question: "What would `^65200$` do if `peer` announced `203.0.113.0/24`, a prefix it doesn't own, with AS_PATH `65200`?"
choices:
  - text: "Reject it, because AS 65200 doesn't own that prefix"
    why: "The filter has no idea who owns what. It sees a path of exactly `65200` and matches."
  - text: "Accept it"
    correct: true
    why: "An AS-path filter can't catch a peer announcing someone else's addresses as its own. That needs a prefix list or RPKI origin validation."
  - text: "Reject it, because `peer` already sends other prefixes"
    why: "Nothing limits a neighbor to the prefixes it sent before; a max-prefix cap counts them but doesn't name them."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-policy-communities-ingress-filters
```

## Security lens

- An AS-path filter like `^65200$` alone does not stop a peer from hijacking any prefix on the Internet by announcing it directly from its own AS (`AS_PATH [65200]`).
- Without ingress prefix-sets and max-prefix limits, a single misconfigured customer can leak the full Internet table or hijack another customer's space.
- Notice it: inspect rejected and accepted routes with `show network-instance default protocols bgp routes ipv4 summary`.
- Stop it: combine prefix-sets generated from IRR/RPKI data, AS-path filters, and RPKI Route Origin Validation (ROV) (`inet-rpki-rov`).

## Further consideration

1. Why is an AS-path filter like `^65200$` alone not enough to stop a peer from hijacking a prefix? What can a malicious or misconfigured peer still announce with `AS_PATH [65200]`?
2. How do operators keep customer prefix-sets up to date across hundreds of peers without manual edits?

## Reference

- [RFC 7454](https://www.rfc-editor.org/rfc/rfc7454): BGP Operations and Security — ingress prefix and AS-path filtering
- [Nokia SR Linux 25.10 Routing Policy Documentation](https://documentation.nokia.com/srlinux/): `prefix-set` and `as-path-set`
- [RFC 4271 §4.1, §4.3, §9.1.2](https://www.rfc-editor.org/rfc/rfc4271#section-4.3): message header, `UPDATE` layout with Withdrawn Routes, AS-path loop detection
- Live output from this lab (SR Linux 25.10.1 `isp`, FRR 10.4.1 neighbors): `show bgp ipv4 unicast` on `peer` and `transit`, `isp`'s neighbor table, route-table summary and route detail before and after Task 1, and `tcpdump` on `peer:eth1` and `transit:eth1` during the commit
- [RFC 7454 §6](https://www.rfc-editor.org/rfc/rfc7454#section-6): prefix filtering guidance (Going deeper)
- [FRR source, bgpd/bgp_regex.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_regex.c): what FRR's `_` matches
- [SR Linux 25.10 YANG, srl_nokia-routing-policy.yang](https://github.com/nokia/srlinux-yang-models): `as-path-set` `regex-mode` (`asn` default, `character`); srl_nokia-rib-bgp.yang `rejected-route`
