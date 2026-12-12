# Tagging relationships with Standard Communities and Gao–Rexford LOCAL_PREF

## Scenario

`isp` (Nokia SR Linux, Autonomous System (AS) 65001) now filters unauthorized prefixes from `cust` (AS 65100) and third-party leaks from `peer` (AS 65200) at ingress. However, `isp` still treats customer, peer, and `transit` (AS 65300) routes equally, so `198.51.200.0/24` has no business preference between free peering and paid transit. In this lab you tag every inbound route with a standard Border Gateway Protocol (BGP) community and set Gao–Rexford Local Preference (`LOCAL_PREF`).

| Relationship | Neighbor | Ingress community | `LOCAL_PREF` |
|---|---|---|---|
| Customer | `cust` (`10.0.1.1`, AS 65100) | `65001:100` | `200` |
| Peer | `peer` (`10.0.2.1`, AS 65200) | `65001:200` | `150` |
| Transit | `transit` (`10.0.3.1`, AS 65300) | `65001:300` | `100` |

## Concepts for this lab

With unauthorized prefixes filtered at ingress (`bgp-policy-communities-ingress-filters`), `isp` now needs a scalable way to encode two business decisions: **which path to prefer outbound**, and **which routes are allowed to be exported later**. Listing every customer prefix inside every export policy on every router breaks down as soon as a network grows beyond a handful of peers.

**Standard BGP Communities** (Request for Comments (RFC) 1997, Attribute Type `8`, optional transitive) decouple ingress classification from egress policy. A standard community is a 32-bit tag written as `16-bit ASN : 16-bit value` (such as `65001:100`). You stamp the tag **once at ingress** where you know the neighbor's business role, and every downstream router and export policy simply matches the tag.

Three operational rules keep communities safe and predictable:

- **Use `add` / `additive`:** Always append communities (`action bgp communities add` on SR Linux; `set community ... additive` on FRRouting (FRR)/Cisco) rather than replacing them, or you will accidentally wipe existing customer tags such as `no-export`.
- **Transitivity and defaults:** Because `COMMUNITIES` is optional transitive, SR Linux and FRR propagate communities across both Internal BGP (iBGP) and External BGP (eBGP) by default (unlike classic Cisco Internetwork Operating System (IOS), which strips them unless `send-community` is enabled).
- **Ingress scrubbing:** In production, always strip inbound communities matching your own Autonomous System Number (ASN) (`65001:*`) on untrusted eBGP sessions before stamping your own tags, so a peer cannot spoof `65001:100` (customer) and trick your export policies.

At the same ingress step, `isp` applies **Gao–Rexford commercial economics** using `LOCAL_PREF` (Step 1 of the decision waterfall): prefer paying **customers** (`LOCAL_PREF 200`, `65001:100`) over settlement-free **peers** (`150`, `65001:200`) over paid **transit** (`100`, `65001:300`). Why does commercial preference sit above `AS_PATH` length? Because sending traffic to a paying customer generates revenue and sending it to a peer is free, whereas sending it to transit costs money per Megabit per second (Mbps) — even if transit happens to have a shorter `AS_PATH`.

Trace `198.51.200.0/24`: it arrives from both `peer` (free) and `transit` (paid). Stamping `150` vs `100` steers outbound traffic over `peer` while leaving `transit` valid in `Loc-RIB` as an automatic failover backup if the peering link ever drops.

In SR Linux's `show network-instance default protocols bgp routes ipv4 prefix 198.51.200.0/24 detail`, look for `LocalPref is 150` and `Communities : 65001:200` on the `<Best,Valid,Used,>` path, and `LocalPref is 100`, `Communities : 65001:300`, and `Tie Break Reason : local-pref` on `transit`'s backup path. See `bgp-reading-policy-and-communities` for the full community architecture.

## Before you start

- `bgp-policy-communities-ingress-filters`: ingress prefix-sets and AS-path regular expressions.

## Standard Communities and Gao–Rexford `LOCAL_PREF`

Hard-coding customer and peer prefix lists into every **export** policy on every border router breaks down fast: adding one new customer would require editing dozens of routers. Instead, operators stamp every incoming route **once at ingress** with a **BGP community** (Request for Comments (RFC) 1997) — a tag written `ASN:VALUE` (using your Autonomous System Number (ASN)) — and set its economic priority (`LOCAL_PREF`) at the same time.

Think of airport baggage tags: check-in prints one sticker saying where a bag came from, and every sorting belt downstream reads the sticker instead of checking the passenger manifest. The analogy stops at trust: BGP communities travel between ASes automatically, so an untrusted neighbor could pre-stamp your own tags unless you strip your ASN's communities on ingress.

Take `198.51.200.0/24`: it arrives from both `peer` (settlement-free, zero per Megabit per second (Mbps)) and `transit` (paid upstream). Stamping `cust` with `65001:100` (`LOCAL_PREF 200`), `peer` with `65001:200` (`150`), and `transit` with `65001:300` (`100`) implements Gao–Rexford economics: always prefer customer > peer > transit, while keeping `transit` as a valid backup.

Step through `isp` tagging and preferring the routes once Task 1 is in place:

```show
title: Tag and prefer by relationship
text: Simulated. 198.51.200.0/24 arrives twice, and isp chooses by what it costs.
tables:
  "isp: 198.51.200.0/24":
    columns: [via, community, LOCAL_PREF, result]
    rows: []
simulate:
  - caption: peer announces 198.51.200.0/24. import-peer tags it 65001:200 and sets LOCAL_PREF 150.
    send: [{from: peer, to: isp, label: "198.51.200.0/24", color: "#1c7ed6"}]
    ports: {isp:e1-2: {text: "65001:200 LP 150", tone: info}}
    tables: {"isp: 198.51.200.0/24": {set: [[peer, "65001:200", "150", candidate]]}}
  - caption: transit announces the same prefix. import-transit tags it 65001:300 and sets LOCAL_PREF 100.
    send: [{from: transit, to: isp, label: "198.51.200.0/24", color: "#1c7ed6"}]
    ports: {isp:e1-3: {text: "65001:300 LP 100", tone: info}}
    tables: {"isp: 198.51.200.0/24": {set: [[transit, "65001:300", "100", candidate]]}}
  - caption: Step 1 compares LOCAL_PREF. 150 beats 100, so the free peer wins and transit stays as a valid backup.
    tables: {"isp: 198.51.200.0/24": {set: [[peer, "65001:200", "150", best], [transit, "65001:300", "100", "backup (local-pref)"]]}}
  - caption: cust's routes get 65001:100 and LOCAL_PREF 200, the highest. A customer pays, so its routes are always preferred.
    send: [{from: cust, to: isp, label: "192.168.1.0/24", color: "#2b8a3e"}]
    ports: {isp:e1-1: {text: "65001:100 LP 200", tone: ok}}
```

In short, each relationship gets one tag and one `LOCAL_PREF`, stamped on the way in by `isp`'s import policy:

```show
title: Ingress relationship tagging and Gao-Rexford LOCAL_PREF
text: After Task 1, isp stamps 65001:100/200/300 and sets LOCAL_PREF 200 > 150 > 100 so 198.51.200.0/24 prefers peer over transit.
simulate:
  - caption: Routes from cust, a paying customer, arrive with no community of isp's. import-cust tags them 65001:100 and sets LOCAL_PREF 200, the highest.
    send:
      - {from: cust, to: isp, label: "cust → tag 65001:100, LP 200", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.168.1.0/24, AS_PATH: "65100", NEXT_HOP: 10.0.1.1}, tag: [NLRI, AS_PATH]}
    ports: {isp:e1-1: {text: "65001:100 LP 200", tone: ok}}
  - caption: Routes from peer, settlement-free, get 65001:200 and LOCAL_PREF 150.
    send:
      - {from: peer, to: isp, label: "peer → tag 65001:200, LP 150", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.200.0/24, AS_PATH: "65200", NEXT_HOP: 10.0.2.1}, tag: [NLRI, AS_PATH]}
    ports: {isp:e1-2: {text: "65001:200 LP 150", tone: info}}
  - caption: Routes from transit, which isp pays for, get 65001:300 and LOCAL_PREF 100. For 198.51.200.0/24, heard from both peer and transit, 150 beats 100 and the free path wins. The tags stay on the routes, so the export policies in the next lab can match them.
    send:
      - {from: transit, to: isp, label: "transit → tag 65001:300, LP 100", color: "#e8590c", pdu: {proto: BGP UPDATE, NLRI: 198.51.200.0/24, AS_PATH: "65300", NEXT_HOP: 10.0.3.1}, tag: [NLRI, AS_PATH]}
    ports: {isp:e1-3: {text: "65001:300 LP 100", tone: muted}}
```

**Predict:** Once `LOCAL_PREF` is `150` on `peer` and `100` on `transit`, which neighbor will `isp` choose for `198.51.200.0/24`, and what `Tie Break Reason` will SR Linux display on `transit`'s path?

**Task 1.** On `isp`, create the three relationship `community-set`s (`comm-cust`, `comm-peer`, `comm-transit`) and attach both the community tag and Gao–Rexford `local-preference` inside `import-cust`, `import-peer`, and `import-transit`:

```on:isp
enter candidate
set / routing-policy community-set comm-cust member [ 65001:100 ]
set / routing-policy community-set comm-peer member [ 65001:200 ]
set / routing-policy community-set comm-transit member [ 65001:300 ]
set / routing-policy policy import-cust statement 10 action bgp local-preference set 200
set / routing-policy policy import-cust statement 10 action bgp communities add comm-cust
set / routing-policy policy import-peer statement 10 action bgp local-preference set 150
set / routing-policy policy import-peer statement 10 action bgp communities add comm-peer
set / routing-policy policy import-transit statement 10 action policy-result accept
set / routing-policy policy import-transit statement 10 action bgp local-preference set 100
set / routing-policy policy import-transit statement 10 action bgp communities add comm-transit
set / routing-policy policy import-transit default-action policy-result reject
commit now
```

Inspect `198.51.200.0/24` and `192.168.1.0/24` on `isp`:

```on:isp
show network-instance default protocols bgp routes ipv4 prefix 198.51.200.0/24 detail
show network-instance default protocols bgp routes ipv4 prefix 192.168.1.0/24 detail
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 198.51.200.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 198.51.200.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

On `198.51.200.0/24`, `peer` (`10.0.2.1`) wins with `LocalPref is 150` and `Communities : 65001:200`, while `transit` (`10.0.3.1`, `LocalPref is 100`, `65001:300`) shows `Tie Break Reason : local-pref`:

```text
  Path 2: <Best,Valid,Used,>
    Route source      : neighbor 10.0.2.1
    Route Preference  : MED is -, LocalPref is 150
    Path              :  i [65200]
    Communities       : 65001:200
  Path 3: <Valid,>
    Route source      : neighbor 10.0.3.1
    Route Preference  : MED is -, LocalPref is 100
    Path              :  i [65300]
    Communities       : 65001:300
    Tie Break Reason  : local-pref
```

In SR Linux's `detail` view, `Route Preference` displays both `MED` (`-` when absent) and `LocalPref` (`150` vs `100`), `Communities` confirms the relationship tag stamped at ingress, and `Tie Break Reason : local-pref` on `Path 3` proves `transit` stays valid as a backup while losing to `peer` at Step 1 of the decision process.

**Before Task 1, `peer` was already winning, but for a different reason.** With no policy setting a value, all three paths showed `No LocalPref`, and `transit`'s path carried `Tie Break Reason : peer-router-id`. Everything else was equal (same `AS_PATH` length, no Multi-Exit Discriminator (MED)), so SR Linux fell through to the last steps of RFC 4271 §9.1.2.2 and picked the lower BGP Identifier: `peer` is `10.255.0.3`, `transit` is `10.255.0.4`. The right answer by accident. We flapped `peer`'s link in that state and `peer` won again on `peer-router-id` once its session came back, so on SR Linux the accident is at least stable; on FRR, the same flap hands the route to `transit` (see the FRR version of this lab). Task 1 replaces the accident with a business rule.

**What crossed the wire.** Changing the policy changed the attributes of `isp`'s best routes, so `isp` sent fresh UPDATE messages. A capture on `cust`'s `eth1` during the commit caught two UPDATEs from `isp` in one segment: `65001:200` on `192.168.2.0/24` and `198.51.200.0/24`, `65001:300` on `203.0.113.0/24`. `isp` didn't send `cust`'s own prefixes back to it, so `65001:100` never appeared on this link. Each UPDATE carried `ORIGIN`, `AS_PATH`, `NEXT_HOP` and `COMMUNITIES`, and nothing else: no `LOCAL_PREF`, because RFC 4271 §5.1.5 forbids sending it to an external peer. The four bytes of the community are the two 16-bit halves one after the other (`fde9 00c8` in the capture):

```figure
type: header
title: "COMMUNITIES attribute in isp's UPDATE to cust for 198.51.200.0/24"
note: "Layout from RFC 4271 §4.3 and RFC 1997."
fields:
  - {name: Optional, short: O, bits: 1, value: 1, about: "Not every BGP speaker has to understand it"}
  - {name: Transitive, short: T, bits: 1, value: 1, about: "Pass it on even if you don't understand it"}
  - {name: Partial, short: P, bits: 1, value: 0}
  - {name: Extended Length, short: E, bits: 1, value: 0, about: "Length fits in one byte"}
  - {name: Unused, bits: 4, value: 0}
  - {name: Type Code, bits: 8, value: "8 (COMMUNITIES)", highlight: true}
  - {name: Length, bits: 8, value: 4, about: "One community, 4 bytes"}
  - {name: ASN half, bits: 16, value: "65001 (0xfde9)", highlight: true}
  - {name: Value half, bits: 16, value: "200 (0x00c8)", highlight: true}
```

On `cust` (FRR), `show bgp ipv4 unicast 198.51.200.0/24` shows `Community: 65001:200` and no `localpref`: the tag crossed the AS boundary, the preference stayed home. On `isp`, `info from state network-instance default protocols bgp neighbor 10.0.1.1` lists `send-community-type [ standard extended large ]`, the default, which is why the tag went out with no extra configuration.

About 50 milliseconds later `cust`, whose export is still wide open, sent the same two UPDATEs straight back with `AS_PATH 65100 65001 65200` and `isp`'s own `65001:200` tag intact. `isp` keeps such paths in its table but never uses them: `Path 1` above shows `Invalid Reason : Rejected_Route As_Loop`, because `65001` is in the path. The output for `192.168.1.0/24` shows the scrubbing problem from the Security lens in the flesh. `transit` echoes `cust`'s route back with `cust`'s tag on it, and because `import-transit` *adds*, that path reads `Communities : 65001:300, 65001:100`: a transit-learned path carrying the customer tag. Only the AS loop keeps it out of use here; a route that never passed through AS 65001 would keep a spoofed `65001:100` just the same.

```show
title: isp's UPDATEs to cust
text: Live. Keep this card active while you commit Task 1 on isp; the re-advertised routes with their new communities cross here, and cust's echo comes back.
live:
  link: isp:e1-1
  filter: tcp port 179
  label: BGP
  color: "#1c7ed6"
```

### What happened

Every route entering AS 65001 now carries both its relationship tag (`65001:100`, `65001:200`, or `65001:300`) and its commercial preference. `isp` automatically sends `198.51.200.0/24` traffic over free peering instead of paid transit — and if `peer` fails, `transit`'s backup path (`LocalPref 100`) takes over seamlessly.

```show
title: If the peer link fails, transit takes over
text: Simulated from the measurement below; the lab's tasks don't take the link down.
tables:
  "isp: 198.51.200.0/24":
    columns: [via, LOCAL_PREF, result]
    rows:
      - [peer, "150", best]
      - [transit, "100", backup]
simulate:
  - caption: Traffic for 198.51.200.0/24 leaves isp over the free peering link.
    send: [{path: [isp, peer], label: "dst 198.51.200.1", color: "#e8590c"}]
  - caption: The isp–peer link fails. The session drops and every route peer sent is removed.
    links: {isp:e1-2: down}
    tables: {"isp: 198.51.200.0/24": {del: [peer]}}
  - caption: transit's path, already in the table with LOCAL_PREF 100, becomes best without any change of policy. Traffic now leaves over paid transit.
    tables: {"isp: 198.51.200.0/24": {set: [[transit, "100", best]]}}
    send: [{path: [isp, transit], label: "dst 198.51.200.1", color: "#e8590c"}]
  - caption: When the link comes back, peer's path returns with LOCAL_PREF 150 and wins again.
    links: {isp:e1-2: up}
    tables: {"isp: 198.51.200.0/24": {set: [[peer, "150", best], [transit, "100", backup]]}}
```

**We took the link down.** With Task 1 in place, `ip link set eth1 down` on `peer` put `isp`'s `ethernet-1/2` into `down, reason lower-layer-down`, and the first `show` we ran, under half a second later, already had `transit`'s path as `<Best,Valid,Used,>` and the route table pointing `198.51.200.0/24` out of `ethernet-1/3.0`. SR Linux's `failure-detection fast-failover`, `true` by default, takes an eBGP session down as soon as its interface fails instead of waiting out the 90-second negotiated hold time. With the link back up, the session took about 32 seconds to return to `established` in our run; then `peer`'s path won again on `LocalPref is 150`, with `Tie Break Reason : local-pref` back on `transit`'s path.

<details class="deeper"><summary>Going deeper: RFC 1997 wire format and send-community defaults</summary>

The BGP `COMMUNITIES` attribute (RFC 1997, attribute type `8`) is an **optional, transitive** list of 32-bit values: 16 bits for the operator's ASN (`65001`) and 16 bits for the value. Both SR Linux 25.10 (`send-community-type [ standard extended large ]`) and FRRouting (FRR) 10.4 send standard, extended, and large communities to External Border Gateway Protocol (eBGP) peers by default — unlike classic Cisco Internetwork Operating System (IOS), which strips them unless `neighbor send-community both` is configured.

</details>

<details class="deeper"><summary>Going deeper: designing a community scheme (information vs action tags)</summary>

A community scheme is a small numbering plan that every router in the AS agrees on. RFC 8195 §2 describes two families:

| Family | Who sets it | What it means | Example in this lab |
| --- | --- | --- | --- |
| Informational ("where did this come from") | Your own ingress policy | Relationship, region, site, Internet exchange point (IXP) | `65001:100` customer, `65001:200` peer, `65001:300` transit |
| Action ("please do this") | A customer, on routes it sends you | Prepend, lower preference, do not export to X, blackhole | `no-export`, or large communities such as `65001:1:65300` in the customer-signaling lab |

Informational tags are trusted only because you set them yourself, after scrubbing. Action tags are the opposite: you accept them from customers on purpose, but only the documented values, and only from customers. That split answers the first Further consideration question.

A good plan reserves value ranges (for example `100–199` relationship, `1000–1999` site, `3000–3999` actions) so a single regular expression can match a whole family. Publishing the plan lets customers use the action tags without opening a ticket; RFC 8195 §2 encourages operators to publish what each community means, and its §3 and §4 give worked examples of each family.

</details>

<details class="deeper"><summary>Going deeper: add, replace and delete, and the three ways they go wrong</summary>

Every routing-policy language offers three operations on the community list of a route:

- **add** (FRR `additive`, SR Linux `add`): append your tag and keep the rest.
- **replace** (FRR `set community X` without `additive`, SR Linux `replace`): throw the whole list away and write yours.
- **delete** (FRR `set comm-list NAME delete`, SR Linux `remove`): remove only the values that match a list.

Each one has a classic failure:

1. **Replace where you meant add.** A customer sends a route with `no-export` (`65535:65281`) because it must stay inside your AS. Your import policy replaces the list with `65001:100`, `no-export` disappears, and you advertise the prefix to the whole Internet.
2. **Add without scrubbing.** A peer sends `65001:100` on its own route. Your policy adds `65001:200`, so the route now carries both tags. Your export policy to transit matches `65001:100` first and leaks the peer's route to transit (an RFC 7908 Type 4 leak, peer to provider).
3. **Delete with a too-wide match.** A scrub list written as the regular expression `65001` without anchors (no `^` and `:`) matches `65001` anywhere, so it also removes a customer's own tag such as `65100:65001`.

The safe habit is one statement per neighbor that scrubs first and then adds. If you split the work across two statements and the first one ends with accept, the second never runs.

</details>

<details class="deeper"><summary>Going deeper: LOCAL_PREF scope, default and failure modes</summary>

`LOCAL_PREF` (RFC 4271 §4.3 and §5.1.5, attribute type `5`, well-known) is a 32-bit number that higher wins. It is carried only inside one AS: a speaker includes it in every BGP UPDATE message to iBGP peers and **must not** send it to eBGP peers (RFC 4271 §5.1.5), except inside a confederation. Routes that arrive without one, which includes every eBGP route, get a default unless a policy sets another value: `100` on FRR (`BGP_DEFAULT_LOCAL_PREF` in its source) and `100` on SR Linux 25.10 (the `local-preference` default in its BGP Yet Another Next Generation (YANG) data model).

Because it is compared at the first step, it overrides everything after it, including `AS_PATH` length. That's exactly what Gao–Rexford needs, and it is also why mistakes here are dramatic:

- **Setting it only on one border router.** iBGP carries the value, so the other routers follow it. But if two borders each set a higher value on their own transit, each prefers its own exit and traffic for the same prefix leaves by two paths. That can surprise people reading traceroutes.
- **Raising it on a backup link.** A typo of `200` instead of `50` on the backup transit makes every router send all traffic over the backup.
- **Forgetting it on one session type.** A new peer added without the `import-peer` policy gets `100`, the same as transit, and best-path falls through to `AS_PATH` length.

In `show` output, the second and third mistakes look alike: the wrong path is best, and it won on `LOCAL_PREF`. Check the value on each candidate path, not only on the winner.

</details>

```quiz
question: "`198.51.200.0/24` arrives from `peer` (LOCAL_PREF 150) and `transit` (LOCAL_PREF 100). Why does `transit`'s path stay in the table at all?"
choices:
  - text: "It's kept as a valid backup: it lost at step 1 but would become best if `peer`'s path disappeared"
    correct: true
    why: "Losing best-path doesn't remove a path. That's why the detail shows `<Valid,>` and `Tie Break Reason : local-pref`."
  - text: "It's kept only until the hold time expires"
    why: "The session to `transit` is healthy, so its routes stay as long as `transit` advertises them."
  - text: "It's in use too, sharing traffic with `peer`"
    why: "Only the best path is used here. Sharing would need a tie through step 7, and they differ at step 1."
```

```quiz
question: "Why is it safer to strip any incoming `65001:*` communities before tagging routes?"
choices:
  - text: "Communities are transitive, so a neighbor could pre-stamp `65001:100` and have its routes treated as a customer's"
    correct: true
    why: "Your own export policies trust your own tags. A forged one would get a peer's routes sent to transit or given top preference."
  - text: "Two copies of the same community make the UPDATE invalid"
    why: "Duplicates are harmless. The risk is a tag that claims the wrong relationship."
  - text: "LOCAL_PREF can't be set on routes that already carry a community"
    why: "A policy can set LOCAL_PREF on any route, whatever communities it carries."
```

```quiz
question: "The LOCAL_PREF values here are 200 for customers, 150 for peers and 100 for transit. What do they encode?"
choices:
  - text: "Link speeds: faster links get higher values"
    why: "The values follow the money, not bandwidth. A slow customer link still beats a fast transit link."
  - text: "Who pays: customers pay you, peers cost nothing, transit costs you"
    correct: true
    why: "Gao–Rexford: prefer routes that earn money, then free ones, then paid ones."
  - text: "AS_PATH length: shorter paths get higher values"
    why: "LOCAL_PREF is set by your policy and compared before AS_PATH length; it isn't derived from it."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-policy-communities-communities-localpref
```

## Security lens

- Because `COMMUNITIES` is transitive, an external peer can spoof your internal customer tag (`65001:100`) on a route it sends over a peering port, tricking your export policies into leaking it to transit.
- Notice it: inspect inbound communities with `show network-instance default protocols bgp routes ipv4 prefix 198.51.200.0/24 detail`.
- Stop it: scrub all inbound communities matching your own ASN (`65001:*`) at every eBGP border before stamping your own relationship tags.

## Further consideration

1. Why must an Internet Service Provider (ISP) scrub inbound communities matching its own ASN (`65001:*`) *except* explicitly documented customer-signaling action codes?
2. Why does Gao–Rexford economics place customer routes above peer routes and peer routes above transit routes, even when a transit path has a shorter `AS_PATH`?

## Reference

- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997): BGP Communities Attribute
- [Nokia SR Linux 25.10 Routing Policy Documentation](https://documentation.nokia.com/srlinux/): `community-set` and `action bgp communities add`
- [RFC 4271 §5.1.5](https://www.rfc-editor.org/rfc/rfc4271#section-5.1.5): LOCAL_PREF scope and encoding
- [RFC 8195 §2](https://www.rfc-editor.org/rfc/rfc8195#section-2): informational and action communities, publishing their meaning
- [RFC 7908 §3](https://www.rfc-editor.org/rfc/rfc7908#section-3): route-leak types
- [FRR BGP documentation, route-map set commands](https://docs.frrouting.org/en/latest/bgp.html): `set community … additive` (replaces without `additive`), `set comm-list NAME delete`, `send-community` default enabled
- [FRR source, bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/master/bgpd/bgpd.h): `BGP_DEFAULT_LOCAL_PREF 100`
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang and srl_nokia-routing-policy.yang](https://github.com/nokia/srlinux-yang-models): `local-preference` default 100, `send-community-type` sends all three types by default, communities `add`/`remove`/`replace`
- [RFC 4271 §4.3](https://www.rfc-editor.org/rfc/rfc4271#section-4.3): path attribute flags and type codes (the figure)
- [RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2.2): breaking ties, lowest BGP Identifier last
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `failure-detection fast-failover`, default `true`
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): the `peer-router-id` tie before Task 1 and after a flap, the UPDATEs to `cust` with COMMUNITIES and no LOCAL_PREF, `cust`'s echo, the `65001:300, 65001:100` path, and the link-down failover
- [Cisco IOS IP Routing: BGP Command Reference, `neighbor send-community`](https://www.cisco.com/en/US/docs/ios/iproute_bgp/command/reference/irg_bgp3.html): Command Default, no communities sent
