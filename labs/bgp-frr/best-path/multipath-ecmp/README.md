# BGP multipath (ECMP) across multiple autonomous systems

## Before you start

- `bgp-best-path-med-comparison-frr`: `MED` and `always-compare-med`.

## Scenario

`edge1` is a FRRouting (FRR) border router in Autonomous System (AS) 65001. It receives `192.168.2.0/24` (`h2`) from both `isp1` (AS 65100) and `isp2` (AS 65200). The two routes have identical `LOCAL_PREF`, `AS_PATH` length, `ORIGIN` and `MED`. Yet `edge1` installs only `isp1` in its Forwarding Information Base (FIB), and the link to `isp2` sits idle for this prefix. In this lab you enable cross-AS Border Gateway Protocol (BGP) multipath on both `edge1` and `edge2`.

| Node | Platform | Role / AS | Upstream links |
|---|---|---|---|
| `edge1` | FRR | Primary border, AS 65001 | `eth1` `10.0.1.0/31` → `isp1`, `eth2` `10.0.2.0/31` → `isp2` |
| `edge2` | FRR | Secondary border, AS 65001 | `eth1` → `edge1` (iBGP), `eth2` `10.0.4.0/31` → `isp2` |
| `h1`, `h2` | Host | Source / destination | `192.168.1.10/24` → `edge1`, `192.168.2.10/24` → `dst` |

## Concepts for this lab

**The problem.** In the previous labs (`bgp-best-path-decision-localpref-frr` through `bgp-best-path-med-comparison-frr`), every tie-breaker narrowed a prefix down to a **single** winning path. Left at defaults, BGP installs only that one best path in the FIB. An equal-cost second link then sits completely idle, even when you pay for two identical upstream connections.

**The gist.** **BGP multipath** sits at Step 8 of the decision waterfall: right after Interior Gateway Protocol (IGP) cost to `NEXT_HOP`, and before Router ID. It lets a router install up to `maximum-paths` tied routes in the FIB, for **Equal-Cost Multi-Path (ECMP)** load sharing. Rather than spraying packets round-robin, which reorders Transmission Control Protocol (TCP) segments, the forwarding plane hashes fields of each packet's header onto one next hop. So every packet in a given flow follows the same link. A common choice is the 5-tuple: source and destination Internet Protocol (IP) address, protocol, and source and destination port. The Linux kernel under FRR hashes only the source and destination address unless told otherwise.

- **What must tie.** Routes qualify only if they tie on **every** earlier step: Weight, `LOCAL_PREF`, `AS_PATH`, `ORIGIN`, `MED`, peer type (all External BGP (eBGP) or all Internal BGP (iBGP)), and IGP cost to `NEXT_HOP`.
- **Vendor rules on top.** Request for Comments (RFC) 4271 doesn't define multipath at all, so the rest is vendor practice. By default, FRR treats eBGP paths as equal only when they come from the same neighboring AS, per its documentation. (iBGP paths need identical `AS_PATH`s.) Cisco's best-path document likewise lists `AS_PATH` length and the neighboring AS among the attributes that must match.
- **The knob.** `bgp bestpath as-path multipath-relax` on FRR (the same command on Cisco; `allow-multiple-as` on Nokia SR Linux) relaxes the identical-`AS_PATH` rule to same-length matching. Then two eBGP paths that differ only in the transit Autonomous System Number (ASN) can share the load.

**Control plane and data plane are separate.** Even with two ECMP next hops in its FIB, a router still runs Steps 9 and on to pick **one** overall best path. That is the only path it advertises to its peers. (Advertising multiple paths requires `ADD-PATH`, covered in `bgp-convergence-add-path`.)

**An FRR default you will see.** FRR's `maximum-paths` already defaults to `64` for both eBGP and iBGP. So on `edge1`, the only thing stopping ECMP is the identical-`AS_PATH` rule. Configuring `maximum-paths 2` anyway caps the fan-out at two, and documents the intent in the configuration.

**Where to look.** In `show bgp ipv4 unicast 192.168.2.0/24`, look for `multipath` on the paths that share the load. The `show bgp ipv4 unicast` table marks the second one with `=`. `show ip route 192.168.2.0/24` lists two `*` next hops under one prefix. See `bgp-reading-ibgp-and-best-path` for the full decision waterfall.

## Equal-Cost Multi-Path across different neighbor ASes

By default, BGP installs only **one** best path per prefix in the FIB, leaving a second upstream link idle. **BGP multipath** (Step 8, after IGP cost and before Router ID) lets a router install up to `maximum-paths` tied routes for ECMP load sharing.

To qualify, paths must tie on **every** step up through Step 7 (`Weight`, `LOCAL_PREF`, `AS_PATH`, `ORIGIN`, `MED`, peer type, IGP cost). By default FRR also requires eBGP paths to come from the same neighboring AS (FRR documentation, best-path step 9). `192.168.2.0/24` arrives via `[65100, 65300]` from `isp1` and `[65200, 65300]` from `isp2`. So ECMP across the two Internet Service Providers (ISPs) requires relaxing that check with `bgp bestpath as-path multipath-relax`.

Step through how `edge1` gets two active paths for `192.168.2.0/24`:

```show
title: Two tied paths become two forwarding entries
text: Simulated. edge1 and 192.168.2.0/24, before and after Task 1.
tables:
  "edge1: 192.168.2.0/24":
    columns: [via, AS_PATH, steps 1–7, in FIB]
    rows:
      - [isp1, "65100 65300", tie, "yes (router ID)"]
      - [isp2, "65200 65300", tie, "no"]
simulate:
  - caption: Both paths tie on LOCAL_PREF, length, ORIGIN, MED, peer type and IGP cost. But their AS_PATHs differ, and FRR's strict rule wants identical paths for multipath, so router ID picks isp1 and only that path goes into the forwarding table.
    send: [{path: [h1, edge1, isp1, dst, h2], label: "every flow via isp1", color: "#e8590c"}]
  - caption: Task 1 turns on bgp bestpath as-path multipath-relax, with maximum-paths 2 as a cap. The AS_PATHs differ (65100 against 65200), which strict multipath would refuse; multipath-relax accepts equal length.
    ports: {edge1:eth1: {text: ECMP, tone: ok}, edge1:eth2: {text: ECMP, tone: ok}}
    tables: {"edge1: 192.168.2.0/24": {set: [[isp1, "65100 65300", tie, "yes"], [isp2, "65200 65300", tie, "yes"]]}}
  - caption: edge1 now hashes each flow, by source and destination address, onto one of the two links. Packets of one flow stay on one path, so they don't arrive out of order.
    send:
      - {path: [h1, edge1, isp1, dst, h2], label: "flow A", color: "#e8590c"}
      - {path: [h1, edge1, isp2, dst, h2], label: "flow B", color: "#e8590c", at: 0.4}
```

Here is the result on `edge1` once Task 1 is in, with two different flows:

```show
title: eBGP multipath across isp1 and isp2 for 192.168.2.0/24
text: After Task 1 relaxes the AS_PATH rule on edge1, edge1 installs both isp1 (eth1) and isp2 (eth2) as active ECMP next hops to h2.
start:
  ports:
    edge1:eth1: {text: "ECMP 10.0.1.1", tone: ok}
    edge1:eth2: {text: "ECMP 10.0.2.1", tone: ok}
simulate:
  - caption: Flow A, h1's traffic for 192.168.2.10, hashes to the first next hop. edge1 forwards it out egress interface eth1 to isp1, and every packet of that flow follows the same link.
    send:
      - {path: [h1, edge1, isp1, dst, h2], label: "Flow A (via isp1)", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}}
  - caption: Flow B, from another source address on h1's LAN, hashes to the second next hop and leaves through eth2 to isp2. With many flows, both links carry traffic for the same prefix at once.
    send:
      - {path: [h1, edge1, isp2, dst, h2], label: "Flow B (via isp2)", color: "#1c7ed6"}
```

**Predict:** After enabling 2-way eBGP multipath on `edge1` and `edge2`, why will `edge1` install **two** ECMP next hops for `192.168.2.0/24` while `edge2` still installs only **one** (`10.0.4.1`)?

Before you change anything, look at the route on `edge1`:

```on:edge1
show ip route 192.168.2.0/24
```

```vendors
ios-xe:
  cmd: show ip route 192.168.2.0
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-multi-load-0.html
junos:
  cmd: show route 192.168.2.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
sros:
  cmd: show router route-table 192.168.2.0/24
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```

```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.0.1.1, via eth1, weight 1
```

One next hop, through `isp1`, chosen at Router ID.

**Task 1.** Enable 2-way eBGP multipath across different neighbor ASes on both `edge1` and `edge2`: `multipath-relax` plus `maximum-paths 2` for eBGP and iBGP:

```on:edge1
configure terminal
router bgp 65001
 bgp bestpath as-path multipath-relax
 address-family ipv4 unicast
  maximum-paths 2
  maximum-paths ibgp 2
 exit-address-family
exit
end
```

```vendors
junos:
  cmd: |
    # multiple-as: paths from different neighbor ASes may share the load
    # (what bgp bestpath as-path multipath-relax does in FRR)
    set protocols bgp multipath multiple-as
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/multipath-edit-protocols-bgp.html
```

```on:edge2
configure terminal
router bgp 65001
 bgp bestpath as-path multipath-relax
 address-family ipv4 unicast
  maximum-paths 2
  maximum-paths ibgp 2
 exit-address-family
exit
end
```

Inspect `192.168.2.0/24` in `edge1`'s BGP Routing Information Base (RIB), its routing table, and the Linux kernel's Forwarding Information Base (FIB):

```on:edge1
show bgp ipv4 unicast 192.168.2.0/24
show ip route 192.168.2.0/24
```

```vendors
ios-xe:
  cmd: |
    show ip bgp 192.168.2.0
    show ip route 192.168.2.0
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-multi-load-0.html
junos:
  cmd: show route 192.168.2.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp routes 192.168.2.0/24 detail
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```

```sh on:edge1
ip route show 192.168.2.0/24
```

Both `10.0.1.1` (`65100 65300`) and `10.0.2.1` (`65200 65300`) are now marked `multipath`, and the routing table and the kernel each install both next hops:

```text
  65100 65300
    10.0.1.1 from 10.0.1.1 (10.255.0.3)
      Origin IGP, valid, external, multipath, best (Router ID)
  65200 65300
    10.0.2.1 from 10.0.2.1 (10.255.0.4)
      Origin IGP, valid, external, multipath
  65200 65300
    10.255.0.2 (metric 20) from 10.255.0.2 (10.255.0.2)
      Origin IGP, localpref 100, valid, internal

Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1

192.168.2.0/24 nhid 40 proto bgp metric 20
	nexthop via 10.0.1.1 dev eth1 weight 1
	nexthop via 10.0.2.1 dev eth2 weight 1
```

How to read the three views:

- In BGP, `multipath` marks every path that tied far enough to share the load. `best (Router ID)` still names the single overall winner, `isp1`.
- In `zebra`'s routing table, each `*` line is a next hop installed in the FIB. `weight 1` on both means traffic splits evenly.
- In the kernel, `nhid 40` is the shared next-hop group zebra created. `proto bgp` names the source. The kernel's `metric 20` is the administrative distance zebra stored there, not a BGP value.

The `edge2` iBGP path stays out: it differs at Step 6 (`eBGP > iBGP`), before multipath runs. In the `show bgp ipv4 unicast` table, the second path shows `*=` instead of `*`:

```text
 *>  192.168.2.0/24   10.0.1.1                               0 65100 65300 i
 *=                   10.0.2.1                               0 65200 65300 i
 * i                  10.255.0.2                    100      0 65200 65300 i
```

The kernel hashes each flow (source and destination address, by default) onto one of the next hops, so one ping always takes the same link, while many flows spread over both.

Run **Traceroute h1 → h2** and **Steady ping h1 → h2 (60 s)** from **Tests** to confirm end-to-end Internet Control Message Protocol (ICMP) forwarding.

### What happened

`192.168.2.0/24` tied on every step through IGP cost on `edge1`, differing only in the ISP AS number (`65100` vs `65200`). With `bgp bestpath as-path multipath-relax` (and `maximum-paths 2` as a cap), FRR installed both paths as 2-way ECMP. It still advertised only its single overall best path (`isp1`) to `edge2`.

`edge2` still has only one active path (`10.0.4.1`, eBGP), because its two candidates differ at Step 6 (`eBGP > iBGP`), before multipath runs. None of the four test prefixes became ECMP, because earlier steps broke their ties (`LOCAL_PREF`, `AS_PATH`, `ORIGIN`, `MED`).

```show
title: Why edge2 still uses one path
text: Simulated. What edge1 tells edge2, and how edge2 compares.
tables:
  "edge2: 192.168.2.0/24":
    columns: [via, type, result]
    rows:
      - [isp2 10.0.4.1, eBGP, best]
      - [edge1 10.255.0.1, iBGP, "-"]
simulate:
  - caption: edge1 installs two paths but advertises only one best path over iBGP. Sending more than one needs ADD-PATH.
    send: [{from: edge1, to: edge2, label: "iBGP: one best path", color: "#1c7ed6"}]
  - caption: edge2 compares its eBGP path via isp2 with the iBGP path via edge1. They differ at step 6, eBGP over iBGP, so there's no tie and multipath never applies.
    ports: {edge2:eth2: {text: "best: eBGP", tone: ok}, edge2:eth1: {text: lost at step 6, tone: muted}}
    tables: {"edge2: 192.168.2.0/24": {set: [[edge1 10.255.0.1, iBGP, "lost: eBGP > iBGP"]]}}
```

<details class="deeper"><summary>Going deeper: multipath defaults differ between vendors</summary>

FRR 10.4 allows multipath by default but only across paths from the same neighboring AS, so in this lab `multipath-relax` alone turns on ECMP. Cisco's Internetwork Operating System (IOS) defaults to `maximum-paths 1`, so nothing load-shares until you raise it. Nokia SR Linux 25.10 is the mirror image of FRR: it allows different neighbor ASes by default (`multipath allow-multiple-as true`) but installs only one path until `ebgp maximum-paths` is raised. The lesson is to set both knobs explicitly and check the routing table, rather than trust a default you remember from another platform.

</details>

<details class="deeper"><summary>Going deeper: how a router spreads flows over equal paths</summary>

**Per flow, not per packet.** Sending packets of one TCP connection down two links with different
delays reorders them, and TCP treats reordering as loss and slows down. So the forwarding plane
computes a hash over fields that stay constant for a flow and uses it to pick a next hop. Every
packet of a flow lands on the same link; different flows spread out.

**Which fields.** The classic choice is the **5-tuple**: source and destination IP address,
protocol, source and destination port. Hashing only the two addresses (a Layer 3 hash) is
cheaper, and also works for fragments, which carry no ports. But every flow between the same two
hosts then shares one link. a single big backup between two servers can never use more than one
path. The Linux kernel, which forwards for FRR, defaults to the address-only hash
(`net.ipv4.fib_multipath_hash_policy = 0`); setting it to 1 adds the ports. Hardware platforms
have their own defaults for the hash fields and often a per-router **seed**; check the platform's
documentation.

**Which next hop a hash picks, on `edge1`.** With policy 0, a ping from `h1` (`192.168.1.10`) to
`h2` (`192.168.2.10`) is hashed on those two addresses alone, so every packet of it gets the same
number. The kernel keeps 31 bits of the hash (`fib_multipath_hash()` returns it shifted right by
one) and gives each next hop in the group (`nhid 40`) an upper bound of
`round(cumulative weight × 2³¹ ÷ total weight) − 1` (`nh_hthr_group_rebalance()`). With both
weights 1:

| Next hop | Cumulative weight | Upper bound | Takes hashes |
|---|---|---|---|
| `10.0.1.1` via `eth1` (`isp1`) | 1 of 2 | 2³⁰ − 1 = 1,073,741,823 | 0 to 1,073,741,823 |
| `10.0.2.1` via `eth2` (`isp2`) | 2 of 2 | 2³¹ − 1 = 2,147,483,647 | 1,073,741,824 to 2,147,483,647 |

The selector (`nexthop_select_path_hthr()`) walks the list and takes the first next hop whose bound
is not below the hash, so each upstream owns half of the hash space; this is the
**hash-threshold** method of RFC 2992. It skips a next hop that isn't usable: if `isp1`'s link fails, flows that
hashed into its half move to `isp2`, and flows already on `isp2` stay put.

**Polarization.** Suppose every router in a chain uses the same hash function with the same seed.
The flows that the first router sent left then all hash the same way on the next router too, and
half of the next router's links sit idle. Per-router seeds, or hashing different fields at different tiers,
avoid it.

**When a path is added or removed.** A plain "hash modulo number of paths" reshuffles almost every
flow when the number of paths changes. Long-lived TCP connections then move links, and may be reset
by stateful devices on the way. **Resilient** (consistent) hashing keeps a table of buckets and only
moves the flows that were on the lost path. Linux supports it with `resilient` next-hop groups (`ip nexthop … type resilient buckets N`).

**What the hash can't do.** ECMP balances *flows*, not bytes. A handful of very large flows
(elephant flows) can still pile onto one link while the other stays quiet, and the split is equal
regardless of the links' capacities.

</details>

<details class="deeper"><summary>Going deeper: the multipath rules, precisely</summary>

What has to tie, and what doesn't, varies a little by implementation. In FRR:

- **Everything through IGP cost must tie**: weight, `LOCAL_PREF`, `AS_PATH` length, `ORIGIN`, `MED`,
  peer type and IGP metric to the next hop.
- **Same neighbor AS for eBGP, identical `AS_PATH` for iBGP**, unless `bgp bestpath as-path
  multipath-relax` is set, in which case equal length is enough. (FRR 10.4's documentation numbers this
  step 9, because its list starts at 1 with weight; this series counts weight as step 0.)
- **eBGP and iBGP paths are never mixed**: `maximum-paths` counts eBGP paths, `maximum-paths ibgp`
  counts iBGP paths, and a tie between one of each is broken normally.

The router still picks one **best** path among the multipaths (here by router ID) and advertises
only that one, with that path's attributes. Peers therefore can't tell the prefix is load-shared,
and a downstream router that also wants to share load needs its own tied paths. Sending all the
paths onward is what Advertisement of Multiple Paths (ADD-PATH), later in this module, is for.

</details>

```quiz
question: "Why did `edge1` need `bgp bestpath as-path multipath-relax` to load-share `192.168.2.0/24` across `isp1` and `isp2`?"
choices:
  - text: "Standard multipath requires identical AS_PATHs, and these differ in the first AS"
    correct: true
    why: "`65100 65300` and `65200 65300` have the same length but aren't the same sequence. Relaxing the rule lets equal length be enough."
  - text: "eBGP can never do multipath without it"
    why: "eBGP multipath works with plain `maximum-paths` when two paths come through the same neighbor AS."
  - text: "Without it, the paths differ in length"
    why: "Both paths have length 2. Only the AS numbers in them differ."
```

```quiz
question: "None of the four 198.51.x.0/24 test prefixes became ECMP on `edge1`. Why?"
choices:
  - text: "`maximum-paths` applies only to 192.168.2.0/24"
    why: "It applies to every prefix. The test prefixes just never reach the multipath step."
  - text: "An earlier step already separates their paths (LOCAL_PREF, AS_PATH length, ORIGIN or MED)"
    correct: true
    why: "Multipath comes after IGP cost. Earlier labs gave each test prefix a different winning step, so there's no tie to share."
  - text: "Multipath only works for prefixes from AS 65300"
    why: "All four test prefixes come from AS 65300 too. What matters is whether the paths tie through step 7."
```

```quiz
question: "`edge1` has two active paths for `192.168.2.0/24`. How many does it advertise to `edge2`?"
choices:
  - text: "Two, so `edge2` can load-share too"
    why: "BGP normally advertises only its single best path. Sending more takes ADD-PATH, a later lab."
  - text: "One, its overall best path"
    correct: true
    why: "Multipath changes the forwarding table, not what BGP advertises. `edge2` sees just the one path."
  - text: "None, because the route is now ECMP"
    why: "The route is still advertised, just as one path."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-best-path-multipath-ecmp-frr
```

## Security lens

- Relaxing `AS_PATH` matching with `multipath-relax` means a hijacker who announces a forged path of the same length as a legitimate provider can siphon roughly half of your outbound flows instead of zero.
- Multipath also splits stateful flows across different providers, which can break strict reverse-path checks or asymmetric firewalls.
- Notice it: audit active ECMP next hops with `show ip route 192.168.2.0/24`.
- Stop it: pair BGP multipath with Resource Public Key Infrastructure (RPKI) Route Origin Validation (ROV) (`inet-rpki-rov`) and strict inbound prefix filtering so only valid paths compete for ECMP slots.

## Further consideration

1. Under what circumstances is enabling **eiBGP multipath** (load-balancing across eBGP and iBGP together) safe, and what forwarding loop risk arises if `edge1` and `edge2` both send traffic to each other?
2. Standard BGP multipath splits flows 50/50 even if `isp1` is 100 Gigabits per second (Gbps) and `isp2` is 10 Gbps. How does the BGP Link Bandwidth Extended Community enable weighted Unequal-Cost Multi-Path (UCMP)?

## Reference

- [FRR source, bgpd/bgpd.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.c): `maximum-paths` defaults to the compiled-in `MULTIPATH_NUM` for eBGP and iBGP
- [ip-nexthop(8)](https://man7.org/linux/man-pages/man8/ip-nexthop.8.html): resilient next-hop groups (Going deeper)
- [Linux `net/ipv4/nexthop.c`, `nh_hthr_group_rebalance()` and `nexthop_select_path_hthr()`](https://github.com/torvalds/linux/blob/master/net/ipv4/nexthop.c): upper bounds from cumulative weights, first usable next hop at or above the hash (Going deeper: spreading flows)
- [RFC 2992 §1](https://www.rfc-editor.org/rfc/rfc2992#section-1): hash-threshold, each next hop owning a region of the hash space (Going deeper: spreading flows)
- [Linux `net/ipv4/route.c`, `fib_multipath_hash()`](https://github.com/torvalds/linux/blob/master/net/ipv4/route.c): policy 0 hashes the two addresses; the result is shifted to 31 bits (Going deeper: spreading flows)
- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.1): BGP Decision Process
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp bestpath as-path multipath-relax` and `maximum-paths`
- [Linux kernel ip-sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy` (Going deeper)
- [FRR 10.4 BGP documentation, Route Selection, step 9 (Multi-path check)](https://github.com/FRRouting/frr/blob/stable/10.4/doc/user/bgp.rst): same neighboring AS for eBGP, identical AS_PATH for iBGP (later FRR releases renumber it step 10)
- [Cisco, Select BGP Best-path Algorithm, section BGP Multipath](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/13753-25.html): attributes that must match; default of 1 path
