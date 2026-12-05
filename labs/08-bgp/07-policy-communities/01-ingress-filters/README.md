# Ingress filtering with prefix-sets and AS-path regular expressions

## Scenario

You run **Autonomous System (AS) 65001** (`isp`, Nokia SR Linux), a regional Internet Service Provider (ISP) with three External Border Gateway Protocol (eBGP) neighbors running Free Range Routing (FRR): paying customer `cust` (AS 65100), settlement-free peer `peer` (AS 65200), and upstream provider `transit` (AS 65300). Right now `isp` runs wide-open `accept` policies on every peer, admitting an unauthorized customer prefix (`198.18.99.0/24`) and a third-party route leaked by `peer` (`198.51.201.0/24`, `AS_PATH [65200, 65999]`). Your job is to lock down ingress with a prefix-set and an AS-path regular expression.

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
- **AS-path regular expressions (`as-path-set`):** Convert the route's `AS_PATH` into a space-separated string (for example, `"65200"` or `"65200 65999"`) and match it with Portable Operating System Interface (POSIX) regular expressions. Anchors are essential: `^` matches the start of the path and `$` matches the end. Thus `^65200$` matches **only** `[65200]` (directly originated by `peer` with no prepends) and rejects `[65200, 65999]`, whereas `^$` matches locally originated routes and `^65200( 65200)*$` allows prepending. (FRR and Cisco IOS-XE also provide `_` as a boundary delimiter.)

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

Inspect the current leaks on `peer` and `transit` before changing anything:

```on:peer
show bgp ipv4 unicast
```

```on:transit
show bgp ipv4 unicast
```

`peer` holds `198.18.99.0/24` and `203.0.113.0/24` via `isp`, while `transit` holds `192.168.2.0/24` and `198.51.201.0/24` (`65001 65200 65999`) via `isp`.

```show
title: Ingress filters drop unauthorized prefixes and third-party AS leaks at the border
text: After Task 1, isp admits only cust's authorized prefixes and peer's directly originated ^65200$ routes into Loc-RIB.
simulate:
  - {from: cust, to: isp, label: "198.18.99.0/24 (REJECT prefix-set)", at: 0, color: "#c92a2a"}
  - {from: cust, to: isp, label: "192.168.1.0/24 (ACCEPT)", at: 0.6, color: "#2b8a3e"}
  - {from: peer, to: isp, label: "198.51.201.0/24 [65200 65999] (REJECT)", at: 1.2, color: "#c92a2a"}
  - {from: peer, to: isp, label: "192.168.2.0/24 [65200] (ACCEPT)", at: 1.8, color: "#2b8a3e"}
```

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

### What happened

`isp` re-evaluated `Adj-RIB-In` (Adjacent Routing Information Base In) without dropping either Transmission Control Protocol (TCP) session. `198.18.99.0/24` missed `cust-prefixes` and hit `default-action reject`, while `198.51.201.0/24` failed `^65200$` because `65999` followed `65200`. Both routes left `Loc-RIB` (Local RIB) and the Forwarding Information Base (FIB) and were withdrawn from `isp`'s other neighbors.

<details class="deeper"><summary>Going deeper: AS-path regex delimiters across vendors</summary>

SR Linux 25.10 uses standard Portable Operating System Interface (POSIX)-style regular expressions (`^65200$`) under `as-path-set <name> as-path-set-member`, whereas FRR and Cisco IOS-XE support `_` boundary delimiters (`^65200$` or `_65200_`) in `bgp as-path access-list`.

</details>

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
