# Ingress filtering with prefix lists and AS-path regular expressions

## Scenario

You run **Autonomous System (AS) 65001** (`isp`), a regional Internet Service Provider (ISP) with three External Border Gateway Protocol (eBGP) neighbors; every router runs FRRouting (FRR): paying customer `cust` (AS 65100), settlement-free peer `peer` (AS 65200), and upstream provider `transit` (AS 65300). Right now `isp` runs wide-open `accept` policies on every peer, admitting an unauthorized customer prefix (`198.18.99.0/24`) and a third-party route leaked by `peer` (`198.51.201.0/24`, `AS_PATH [65200, 65999]`). Your job is to lock down ingress with a prefix list and an AS-path regular expression.

| Node | Platform | Role / AS | Key prefixes / links |
|---|---|---|---|
| `isp` | FRR | Regional ISP, AS 65001 | `eth1` → `cust`, `eth2` → `peer`, `eth3` → `transit` |
| `cust` | FRR | Customer, AS 65100 | `192.168.1.0/24` (`h1`), `198.51.100.0/24`, `198.51.101.0/24`, rogue `198.18.99.0/24` |
| `peer` | FRR | Peer, AS 65200 | `192.168.2.0/24` (`h2`), `198.51.200.0/24`, leaked `198.51.201.0/24` (`65200 65999`) |
| `transit` | FRR | Transit, AS 65300 | `203.0.113.0/24`, backup `198.51.200.0/24` |

## Concepts for this lab

Before applying commercial preferences, every External Border Gateway Protocol (eBGP) border router must verify that a neighbor is actually authorized to announce each incoming prefix (Request for Comments (RFC) 7454). Without ingress filters, a single typo at a customer site can hijack another network's addresses (`198.18.99.0/24`), and a misconfigured peer can leak a third party's routes (`198.51.201.0/24`, `AS_PATH [65200, 65999]`) into your backbone and out to your transit provider.

BGP routing policies follow an **allowlist** model. In FRR the policy is a **route-map**: its sequences (`permit 10`, `deny 20`, ...) are evaluated **lowest number first**, stopping at the first sequence whose `match` lines all succeed, and any route that matches no sequence hits the route-map's **implicit deny** at the end. Operators combine two complementary filters inside that pipeline:

- **Prefix lists (Internet Protocol (IP) allowlists):** Match a base prefix and, optionally, a range of mask lengths (`ge`/`le`). With neither, the match is exact: `permit 192.168.1.0/24` admits `192.168.1.0/24`, while rejecting both a broader aggregate (`192.168.0.0/23`) and a more-specific hijack (`192.168.1.0/25`); `permit 192.168.0.0/22 le 24` would admit anything from `/22` to `/24` inside it. Production Internet Service Providers (ISPs) generate customer prefix lists automatically from Internet Routing Registry (IRR) records and Resource Public Key Infrastructure (RPKI) Route Origin Authorizations (ROAs).
- **AS-path regular expressions (`bgp as-path access-list`):** Convert the route's `AS_PATH` into a space-separated string (for example, `"65200"` or `"65200 65999"`) and match it with Portable Operating System Interface (POSIX) regular expressions. Anchors are essential: `^` matches the start of the path and `$` matches the end. Thus `^65200$` matches **only** `[65200]` (directly originated by `peer` with no prepends) and rejects `[65200, 65999]`, whereas `^$` matches locally originated routes and `^65200( 65200)*$` allows prepending. FRR (like Cisco IOS-XE) also offers `_`, which in FRR matches a space, a comma, a brace, a parenthesis, or the start or end of the string, so `_65999_` finds AS `65999` anywhere in the path.

```mermaid
flowchart LR
  IN["Adj-RIB-In<br/>from cust / peer"] --> MATCH{"Matches prefix-list<br/>or as-path access list?"}
  MATCH -->|Yes: permit 10| LOC["Loc-RIB & FIB<br/>(active route)"]
  MATCH -->|No: implicit deny| REJ["Stays in Adj-RIB-In<br/>(received-routes only)"]
```

Neither filter is sufficient on its own. An AS-path filter like `^65200$` stops `peer` from leaking routes learned from AS `65999`, yet it cannot stop `peer` from hijacking someone else's prefix by originating it directly from AS `65200`. Conversely, a prefix list alone does not verify the transit ASes in the path. Real Internet borders therefore layer prefix lists, AS-path filters, max-prefix limits, and RPKI Route Origin Validation (ROV).

Notice how **why** you choose one filter over the other depends on the neighbor's business role. A single-homed customer (`cust`, AS `65100`) owns a small, well-defined list of prefixes (`192.168.1.0/24`, `198.51.100.0/24`, `198.51.101.0/24`), so an explicit, exact prefix list (`cust-prefixes`) is the strictest, safest ingress gate — it catches both typos and unauthorized subnets (`198.18.99.0/24`) immediately. A settlement-free peer (`peer`, AS `65200`), on the other hand, may add or renumber prefixes behind its AS, so operators combine an AS-path access list (`^65200$` for a single-AS peer, or an IRR-generated `AS-SET` for a peer with downstream customers) with a prefix filter and max-prefix cap so the peer can never leak a third party's transit routes (`[65200, 65999]`).

Trace what happens inside `isp` the moment you change `import-cust` and `import-peer`. FRR doesn't tear down either Transmission Control Protocol (TCP) session. Because `isp` has `soft-reconfiguration inbound` on every neighbor, it keeps an unfiltered copy of what each neighbor sent (`Adj-RIB-In`) and simply re-runs the changed route-maps over that copy. `198.18.99.0/24` misses `cust-prefixes` and hits the implicit deny; `198.51.201.0/24` fails `^65200$` because `65999` follows `65200`. Both prefixes are removed from `Loc-RIB` and the Forwarding Information Base (FIB), and `isp` immediately sends Border Gateway Protocol (BGP) `UPDATE` withdrawals to its other neighbors so the bad routes vanish across the rest of the network.

In `show` output, confirm both effects: `198.18.99.0/24` and `198.51.201.0/24` disappear from `show bgp ipv4 unicast`, while `show bgp ipv4 unicast neighbors <peer> received-routes` still lists them, and the `(N filtered)` count at its end tells you how many of them your policy (or loop detection) dropped. Keeping rejected routes in `Adj-RIB-In` is operationally invaluable: you can verify *what* a neighbor is trying to advertise without running a live packet capture or resetting the session. See `bgp-reading-policy-and-communities` for the full regex table and community architecture.

## Before you start

- `bgp-best-path-multipath-ecmp-frr`: Border Gateway Protocol (BGP) decision process, `LOCAL_PREF`, and FRR route-maps.

## Prefix lists and AS-path regular expressions

Before any business policy runs, a border router must drop routes a neighbor has no right to announce (Request for Comments (RFC) 7454). Operators combine two checks at ingress:

- **Prefix lists (allowlist by Internet Protocol (IP) range):** A customer owns a small, known set of prefixes — in production, built automatically from Internet Routing Registry (IRR) records or Resource Public Key Infrastructure (RPKI) Route Origin Authorizations (ROAs). Here, `cust-prefixes` permits only `192.168.1.0/24`, `198.51.100.0/24`, and `198.51.101.0/24`, so `198.18.99.0/24` falls through to the route-map's implicit deny.
- **AS-path regular expressions (`bgp as-path access-list`):** Where a peer should advertise only its own directly originated networks, the anchored regex `^65200$` requires the entire `AS_PATH` to start (`^`) and end (`$`) with `65200`. It accepts `[65200]` and rejects any multi-AS leak such as `[65200, 65999]`.

Every route-map on `isp` starts wide open: `import-cust`, `import-peer` and the others each hold a single `permit 100` with no `match` lines, so everything is accepted. Inspect what that lets in:

```on:isp
show bgp ipv4 unicast
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   10.0.1.1                 0             0 65100 i
 *>  192.168.2.0/24   10.0.2.1                 0             0 65200 i
 *>  198.18.99.0/24   10.0.1.1                 0             0 65100 i
 *>  198.51.100.0/24  10.0.1.1                 0             0 65100 i
 *>  198.51.101.0/24  10.0.1.1                 0             0 65100 i
 *>  198.51.200.0/24  10.0.2.1                 0             0 65200 i
 *                    10.0.3.1                 0             0 65300 i
 *>  198.51.201.0/24  10.0.2.1                 0             0 65200 65999 i
 *>  203.0.113.0/24   10.0.3.1                 0             0 65300 i
```

Both bad routes are best paths: `198.18.99.0/24` from `cust`, and `198.51.201.0/24` from `peer` with `AS_PATH 65200 65999`. Because every export route-map is open too, `isp` passes them on to all its neighbors, so `transit` now reaches `198.51.201.0/24` through you.

Step through the routes `cust` and `peer` send, and how each check will treat them once Task 1 is in place:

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
    ports: {isp:eth1: {text: cust-prefixes, tone: info}}
    tables: {"isp: import result": {set: [["192.168.1.0/24", cust, "65100", accept], ["198.51.100.0/24", cust, "65100", accept], ["198.51.101.0/24", cust, "65100", accept]]}}
  - caption: 198.18.99.0/24 misses the allowlist and falls through to the route-map's implicit deny.
    send: [{from: cust, to: isp, label: "198.18.99.0/24", color: "#c92a2a", drop: "not in cust-prefixes"}]
    tables: {"isp: import result": {set: [["198.18.99.0/24", cust, "65100", "deny (implicit)"]]}}
  - caption: peer announces its own 192.168.2.0/24 with AS_PATH 65200. It matches ^65200$ exactly, so import-peer accepts it.
    send: [{from: peer, to: isp, label: "192.168.2.0/24 65200", color: "#2b8a3e"}]
    ports: {isp:eth2: {text: "^65200$", tone: info}}
    tables: {"isp: import result": {set: [["192.168.2.0/24", peer, "65200", accept]]}}
  - caption: peer also passes on 198.51.201.0/24 with AS_PATH 65200 65999, a third party's route. 65999 follows 65200, so ^65200$ fails and the route is rejected.
    send: [{from: peer, to: isp, label: "198.51.201.0/24 65200 65999", color: "#c92a2a", drop: "fails ^65200$"}]
    tables: {"isp: import result": {set: [["198.51.201.0/24", peer, "65200 65999", "deny (implicit)"]]}}
```

**Predict:** Once `import-cust` and `import-peer` permit only what their filters match, will `198.18.99.0/24` and `198.51.201.0/24` still appear in `isp`'s BGP table? In `received-routes`?

**Task 1.** On `isp`, define prefix list `cust-prefixes` (`192.168.1.0/24`, `198.51.100.0/24`, `198.51.101.0/24`) and AS-path access list `peer-only` (`^65200$`). Then give `import-cust` and `import-peer` a `permit 10` that matches them, and delete the catch-all `permit 100`, so anything else hits the implicit deny:

```on:isp
configure terminal
ip prefix-list cust-prefixes seq 10 permit 192.168.1.0/24
ip prefix-list cust-prefixes seq 20 permit 198.51.100.0/24
ip prefix-list cust-prefixes seq 30 permit 198.51.101.0/24
bgp as-path access-list peer-only seq 10 permit ^65200$
route-map import-cust permit 10
 match ip address prefix-list cust-prefixes
exit
no route-map import-cust permit 100
route-map import-peer permit 10
 match as-path peer-only
exit
no route-map import-peer permit 100
end
```

Verify that both `198.18.99.0/24` and `198.51.201.0/24` vanished from `isp`'s BGP table, though `peer` still sends the leak:

```on:isp
show bgp ipv4 unicast
show bgp ipv4 unicast neighbors 10.0.2.1 received-routes
show bgp summary
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   10.0.1.1                 0             0 65100 i
 *>  192.168.2.0/24   10.0.2.1                 0             0 65200 i
 *>  198.51.100.0/24  10.0.1.1                 0             0 65100 i
 *>  198.51.101.0/24  10.0.1.1                 0             0 65100 i
 *>  198.51.200.0/24  10.0.2.1                 0             0 65200 i
 *                    10.0.3.1                 0             0 65300 i
 *>  203.0.113.0/24   10.0.3.1                 0             0 65300 i
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *> 192.168.1.0/24   10.0.2.1                               0 65200 65001 65100 i
 *> 192.168.2.0/24   10.0.2.1                 0             0 65200 i
 *> 198.51.100.0/24  10.0.2.1                               0 65200 65001 65100 i
 *> 198.51.101.0/24  10.0.2.1                               0 65200 65001 65100 i
 *> 198.51.200.0/24  10.0.2.1                 0             0 65200 i
 *> 198.51.201.0/24  10.0.2.1                 0             0 65200 65999 i
 *> 203.0.113.0/24   10.0.2.1                               0 65200 65001 65300 i

Total number of prefixes 7 (5 filtered)

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65100        18        15       10    0    0 00:01:18            3        6 cust
10.0.2.1        4      65200        18        15       10    0    0 00:01:18            2        6 peer
10.0.3.1        4      65300        14        15       10    0    0 00:01:17            2        6 transit
```

`received-routes` is the raw `Adj-RIB-In` that `soft-reconfiguration inbound` keeps: `198.51.201.0/24` is still there, with its `65200 65999` path. Don't be misled by the `*>` markers in this view; they describe the stored copy, not the BGP table. Five of the seven were `filtered`: the leak, plus four routes that `peer` simply echoed back with `65001` already in the path (`65200 65001 65100`). Here FRR advertised its best routes to every eBGP neighbor, even the one it learned them from (FRR's sender-side check, `neighbor PEER sender-as-path-loop-detection`, is off by default), and the receiver dropped them because it finds its own AS in the `AS_PATH` (loop detection). `PfxRcd` in `show bgp summary` counts only what passed: `3` from `cust` and `2` from `peer`.

Step through where each route ends up on `isp`: every one is kept in `received-routes`, but only the accepted ones reach the BGP table:

```show
title: Ingress filters drop unauthorized prefixes and third-party AS leaks at the border
text: After Task 1, isp admits only cust's authorized prefixes and peer's directly originated ^65200$ routes into Loc-RIB.
tables:
  "isp":
    columns: [prefix, received-routes, BGP table]
    rows: []
simulate:
  - caption: cust's 198.18.99.0/24 arrives and is stored in Adj-RIB-In, so received-routes shows it. import-cust finds it missing in cust-prefixes, and the implicit deny keeps it out of the BGP table.
    send:
      - {from: cust, to: isp, label: "198.18.99.0/24 (DENY prefix-list)", color: "#c92a2a", drop: "not in cust-prefixes", pdu: {proto: BGP UPDATE, NLRI: 198.18.99.0/24, AS_PATH: "65100", NEXT_HOP: 10.0.1.1}, tag: [NLRI]}
    tables: {"isp": {set: [["198.18.99.0/24", "yes", "no"]]}}
  - caption: cust's 192.168.1.0/24 is on the allowlist, so it is stored and accepted.
    send:
      - {from: cust, to: isp, label: "192.168.1.0/24 (ACCEPT)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65100", NEXT_HOP: 10.0.1.1}, tag: [NLRI]}
    tables: {"isp": {set: [["192.168.1.0/24", "yes", "yes"]]}}
  - caption: peer's 198.51.201.0/24 carries AS_PATH 65200 65999, a route peer learned from someone else. It is stored, but ^65200$ fails, so it stays out of the BGP table.
    send:
      - {from: peer, to: isp, label: "198.51.201.0/24 [65200 65999] (REJECT)", color: "#c92a2a", drop: "fails ^65200$", pdu: {proto: BGP UPDATE, NLRI: 198.51.201.0/24, AS_PATH: 65200 65999, NEXT_HOP: 10.0.2.1}, tag: [NLRI, AS_PATH]}
    tables: {"isp": {set: [["198.51.201.0/24", "yes", "no"]]}}
  - caption: peer's own 192.168.2.0/24, AS_PATH 65200, matches ^65200$ exactly and is accepted. show bgp shows only the accepted routes; received-routes shows all of them.
    send:
      - {from: peer, to: isp, label: "192.168.2.0/24 [65200] (ACCEPT)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS_PATH: "65200", NEXT_HOP: 10.0.2.1}, tag: [NLRI, AS_PATH]}
    tables: {"isp": {set: [["192.168.2.0/24", "yes", "yes"]]}}
```

### What happened

`isp` re-evaluated `Adj-RIB-In` (Adjacent Routing Information Base In) without dropping either Transmission Control Protocol (TCP) session. `198.18.99.0/24` missed `cust-prefixes` and hit the implicit deny, while `198.51.201.0/24` failed `^65200$` because `65999` followed `65200`. Both routes left `Loc-RIB` (Local RIB) and the Forwarding Information Base (FIB) and were withdrawn from `isp`'s other neighbors.

A withdrawal is the smallest `UPDATE` there is. For IPv4 unicast, RFC 4271 §4.3 puts withdrawn prefixes in their own field near the start of the message, and FRR writes them there unless the session uses extended next hops (`subgroup_withdraw_packet()` in `bgpd/bgp_updgrp_packet.c`). Each prefix takes one length byte plus only as many address bytes as that length needs, so a `/24` costs 4 bytes. Laid out from the RFC, the withdrawal `isp` sends `peer` is 27 bytes:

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

There are no path attributes, because a withdrawal says only "forget this prefix": the receiver removes the route from its `Adj-RIB-In` and runs its own best-path selection again.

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

<details class="deeper"><summary>Going deeper: testing an AS-path regex before you apply it</summary>

FRR can show you what a regular expression matches before you put it in a policy: `show bgp ipv4 unicast regexp ^65200$` lists the routes in the BGP table whose path matches, and `show bgp as-path-access-list peer-only` prints the list you built. The same expression is spelled differently on other platforms: Nokia SR Linux puts it in an `as-path-set`, matched by default one complete AS number at a time (`regex-mode asn`, no `_`), and Junos uses AS-number regular expressions in `as-path` definitions, where `.` matches a whole AS number rather than one character.

</details>

<details class="deeper"><summary>Going deeper: prefix matching, bit by bit</summary>

A prefix filter answers two questions about each route: do its first *N* bits equal the filter's
base prefix, and is the route's own length inside the allowed range?

**FRR prefix-list `ge` / `le`.** A prefix-list line is a base prefix plus optional bounds on the
route's own length. `permit 192.168.0.0/16 le 24` matches any prefix whose first 16 bits are
`192.168` and whose length is 16 to 24: `192.168.0.0/16`, `192.168.1.0/24` and `192.168.4.0/22`
all match, `192.168.1.0/25` doesn't (too long). `ge 20 le 24` sets both ends. A line without
`ge`/`le` matches that one prefix and length only, as this lab's lines do. Lines are tried in
sequence order and the first match decides; a prefix that matches no line is denied.

**Three classic mistakes:**

- **Too wide a range.** `0.0.0.0/0 le 32` (or `0.0.0.0/0 mask-length-range 0..32`) matches every
  IPv4 route there is. It sometimes appears as a "temporary" catch-all and stays for years.
- **Forgetting more-specifics.** A customer who owns `198.51.100.0/22` and may announce its `/24`s
  needs `198.51.100.0/22` with lengths 22 to 24. `exact` blocks the `/24`s; no upper bound lets a
  typo announce `/32`s.
- **Filtering the base but not the length.** Without a length check, `192.168.1.0/25` from a
  customer would pass a filter meant for `192.168.1.0/24` and, being more specific, win in every
  forwarding table that accepts it.

With `soft-reconfiguration inbound`, FRR keeps the rejected routes in `received-routes`, so you can still see what the neighbor tried to send.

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
labctl check bgp-policy-communities-ingress-filters-frr
```

## Security lens

- An AS-path filter like `^65200$` alone does not stop a peer from hijacking any prefix on the Internet by announcing it directly from its own AS (`AS_PATH [65200]`).
- Without ingress prefix lists and max-prefix limits (`neighbor X maximum-prefix N`), a single misconfigured customer can leak the full Internet table or hijack another customer's space.
- Notice it: compare `show bgp ipv4 unicast neighbors <peer> received-routes` (what arrived) with `show bgp ipv4 unicast` (what you accepted).
- Stop it: combine prefix lists generated from IRR/RPKI data, AS-path filters, and RPKI Route Origin Validation (ROV) (`inet-rpki-rov`).

## Further consideration

1. Why is an AS-path filter like `^65200$` alone not enough to stop a peer from hijacking a prefix? What can a malicious or misconfigured peer still announce with `AS_PATH [65200]`?
2. How do operators keep customer prefix lists up to date across hundreds of peers without manual edits?

## Reference

- [RFC 4271 §4.1, §4.3](https://www.rfc-editor.org/rfc/rfc4271#section-4.3): BGP header and UPDATE layout, the Withdrawn Routes field and prefix encoding
- [FRR source, `bgpd/bgp_updgrp_packet.c`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_updgrp_packet.c): IPv4 unicast withdrawals written to the Withdrawn Routes field
- [RFC 7454](https://www.rfc-editor.org/rfc/rfc7454): BGP Operations and Security — ingress prefix and AS-path filtering
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#as-path-access-lists): AS-path access lists and route-maps
- [RFC 7454 §6](https://www.rfc-editor.org/rfc/rfc7454#section-6): prefix filtering guidance (Going deeper)
- [FRR source, bgpd/bgp_regex.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_regex.c): what FRR's `_` matches
- [FRR docs, neighbor PEER sender-as-path-loop-detection](https://docs.frrouting.org/en/latest/bgp.html): disabled by default
- [SR Linux 25.10 YANG, srl_nokia-routing-policy.yang](https://github.com/nokia/srlinux-yang-models): `regex-mode asn` default
- [Juniper, Understanding AS Path Regular Expressions for Use as Routing Policy Match Conditions](https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/policy-configuring-as-path-regular-expressions-to-use-as-routing-policy-match-conditions.html): `.` matches any single AS number
