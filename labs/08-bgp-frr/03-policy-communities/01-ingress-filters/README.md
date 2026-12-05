# Ingress filtering with prefix lists and AS-path regular expressions

## Scenario

You run **Autonomous System (AS) 65001** (`isp`), a regional Internet Service Provider (ISP) with three External Border Gateway Protocol (eBGP) neighbors; every router runs Free Range Routing (FRR): paying customer `cust` (AS 65100), settlement-free peer `peer` (AS 65200), and upstream provider `transit` (AS 65300). Right now `isp` runs wide-open `accept` policies on every peer, admitting an unauthorized customer prefix (`198.18.99.0/24`) and a third-party route leaked by `peer` (`198.51.201.0/24`, `AS_PATH [65200, 65999]`). Your job is to lock down ingress with a prefix list and an AS-path regular expression.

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
- **AS-path regular expressions (`bgp as-path access-list`):** Convert the route's `AS_PATH` into a space-separated string (for example, `"65200"` or `"65200 65999"`) and match it with Portable Operating System Interface (POSIX) regular expressions. Anchors are essential: `^` matches the start of the path and `$` matches the end. Thus `^65200$` matches **only** `[65200]` (directly originated by `peer` with no prepends) and rejects `[65200, 65999]`, whereas `^$` matches locally originated routes and `^65200( 65200)*$` allows prepending. FRR (like Cisco IOS-XE) also offers `_`, which matches a space, the start or the end, so `_65999_` finds AS `65999` anywhere in the path.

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

```show
title: Ingress filters drop unauthorized prefixes and third-party AS leaks at the border
text: After Task 1, isp admits only cust's authorized prefixes and peer's directly originated ^65200$ routes into Loc-RIB.
simulate:
  - {from: cust, to: isp, label: "198.18.99.0/24 (DENY prefix-list)", at: 0, color: "#c92a2a"}
  - {from: cust, to: isp, label: "192.168.1.0/24 (ACCEPT)", at: 0.6, color: "#2b8a3e"}
  - {from: peer, to: isp, label: "198.51.201.0/24 [65200 65999] (REJECT)", at: 1.2, color: "#c92a2a"}
  - {from: peer, to: isp, label: "192.168.2.0/24 [65200] (ACCEPT)", at: 1.8, color: "#2b8a3e"}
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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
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

`received-routes` is the raw `Adj-RIB-In` that `soft-reconfiguration inbound` keeps: `198.51.201.0/24` is still there, with its `65200 65999` path. Don't be misled by the `*>` markers in this view; they describe the stored copy, not the BGP table. Five of the seven were `filtered`: the leak, plus four routes that `peer` simply echoed back with `65001` already in the path (`65200 65001 65100`). FRR, like most BGP speakers, advertises its best routes to every eBGP neighbor, even the one it learned them from, and the receiver drops them because it finds its own AS in the `AS_PATH` (loop detection). `PfxRcd` in `show bgp summary` counts only what passed: `3` from `cust` and `2` from `peer`.

### What happened

`isp` re-evaluated `Adj-RIB-In` (Adjacent Routing Information Base In) without dropping either Transmission Control Protocol (TCP) session. `198.18.99.0/24` missed `cust-prefixes` and hit the implicit deny, while `198.51.201.0/24` failed `^65200$` because `65999` followed `65200`. Both routes left `Loc-RIB` (Local RIB) and the Forwarding Information Base (FIB) and were withdrawn from `isp`'s other neighbors.

<details class="deeper"><summary>Going deeper: testing an AS-path regex before you apply it</summary>

FRR can show you what a regular expression matches before you put it in a policy: `show bgp ipv4 unicast regexp ^65200$` lists the routes in the BGP table whose path matches, and `show bgp as-path-access-list peer-only` prints the list you built. The same expression is spelled differently on other platforms: Nokia SR Linux puts it in an `as-path-set` with POSIX syntax (no `_`), and Junos uses AS-number regular expressions in `as-path` definitions, where `.` matches a whole AS number rather than one character.

</details>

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

- [RFC 7454](https://www.rfc-editor.org/rfc/rfc7454): BGP Operations and Security — ingress prefix and AS-path filtering
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#as-path-access-lists): AS-path access lists and route-maps
