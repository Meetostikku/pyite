# BGP multipath (ECMP) across multiple autonomous systems

## Before you start

- `bgp-best-path-med-comparison`: `MED` and `always-compare-med`.

You should know the whole decision waterfall by now, from Weight (step 0) down to Router ID (step 9b). This lab uses the point where paths are still tied after step 7.

## Scenario

`edge1` (Nokia SR Linux) is a border router in Autonomous System (AS) 65001. It receives `192.168.2.0/24` (`h2`) from both `isp1` (AS 65100) and `isp2` (AS 65200). The two routes have identical `LOCAL_PREF`, `AS_PATH` length, `ORIGIN` and `MED`. Yet `edge1` installs only `isp1` in its Forwarding Information Base (FIB), and the link to `isp2` sits idle for this prefix. In this lab you enable cross-AS Border Gateway Protocol (BGP) multipath on both `edge1` and `edge2` (FRRouting (FRR)).

| Node | Platform | Role / AS | Upstream links |
|---|---|---|---|
| `edge1` | SR Linux | Primary border, AS 65001 | `e1-1` `10.0.1.0/31` → `isp1`, `e1-2` `10.0.2.0/31` → `isp2` |
| `edge2` | FRR | Secondary border, AS 65001 | `eth1` → `edge1` (iBGP), `eth2` `10.0.4.0/31` → `isp2` |
| `h1`, `h2` | Host | Source / destination | `192.168.1.10/24` → `edge1`, `192.168.2.10/24` → `dst` |

## Concepts for this lab

**The problem.** In the previous labs (`bgp-best-path-decision-localpref` through `bgp-best-path-med-comparison`), every tie-breaker narrowed a prefix down to a **single** winning path. Left at defaults, BGP installs only that one best path in the FIB. An equal-cost second link then sits completely idle, even when you pay for two identical upstream connections.

**The gist.** **BGP multipath** sits at Step 8 of the decision waterfall: right after Interior Gateway Protocol (IGP) cost to `NEXT_HOP`, and before Router ID. It lets a router install up to `maximum-paths` tied routes in the FIB, for **Equal-Cost Multi-Path (ECMP)** load sharing.

Rather than spraying packets round-robin, which reorders Transmission Control Protocol (TCP) segments, the forwarding plane hashes each flow's 5-tuple onto one next hop. The 5-tuple is the source and destination Internet Protocol (IP) address, the protocol, and the source and destination port. So every packet in a given flow follows the same link.

- **What must tie.** Routes qualify only if they tie on **every** earlier step: Weight, `LOCAL_PREF`, `AS_PATH`, `ORIGIN`, `MED`, peer type (all External BGP (eBGP) or all Internal BGP (iBGP)), and IGP cost to `NEXT_HOP`.
- **Vendor rules on top.** Request for Comments (RFC) 4271 doesn't define multipath at all, so the rest is vendor practice. By default, FRR treats eBGP paths as equal only when they come from the same neighboring AS, per its documentation. (iBGP paths need identical `AS_PATH`s.) Cisco's best-path document likewise lists `AS_PATH` length and the neighboring AS among the attributes that must match.
- **The knob.** `allow-multiple-as true` (SR Linux) or `bgp bestpath as-path multipath-relax` (FRR) lifts the same-neighbor-AS rule, so an `AS_PATH` of equal length is enough. Two eBGP paths that differ only in the transit Autonomous System Number (ASN) can then share the load.

**Control plane and data plane are separate.** Even with two ECMP next hops in its FIB, a router still runs Step 9 to pick **one** overall best path. That is the only path it advertises to its peers. (Advertising multiple paths requires `ADD-PATH`, covered in `bgp-convergence-add-path`.)

**What you give up.** A single best path is wasteful, but simple to reason about. With one path in use, a change on the other link has no effect on your traffic. With two in use, trouble on either one reaches part of it, and RFC 2991 warns that route flaps can then cause much more reordering and loss ([§3](https://www.rfc-editor.org/rfc/rfc2991.html#section-3)).

Troubleshooting gets harder as well: a ping or traceroute may take a different link from the flow you're chasing (§2 of the same RFC). And your neighbors get an incomplete picture. After Task 1, the primary border router announces a path through AS 65100 only, although some of its traffic leaves through AS 65200.

**Why the relaxed rule exists.** RFC 7938, which describes running BGP inside large data centers, shows a network that needs it. There, one prefix is advertised by several switches at once, for load balancing between servers. Each switch has its own AS number, so the paths have the same length but different contents, and the default rule would use only one of them.

The RFC therefore says that implementations must be able to share load over such paths, and names the feature "multipath relax" or "multipath multiple-AS" ([§6.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.2)). At an Internet border the same setting means trusting two unrelated providers equally, so turn it on only where you mean that.

**A platform difference you will verify.** In this lab's SR Linux 25.10.1, edge1 already reported `allow-multiple-as` as `true` before Task 1, so raising `ebgp maximum-paths` enables cross-AS ECMP immediately. (Nokia's documentation describes false as the default, so check your release.) FRR by default shares only between eBGP paths from the same neighboring AS, so equal-length `AS_PATH`s through different neighbors don't qualify, and needs `bgp bestpath as-path multipath-relax`.

**Where to look.** In SR Linux, look for **two** `u*>` rows in `show ... bgp routes ipv4 summary`. In `show ... route-table ipv4-unicast`, look for two `Next-hop Interface` entries (`ethernet-1/1.0` and `ethernet-1/2.0`) under one active prefix. See `bgp-reading-ibgp-and-best-path` for the full decision waterfall.

## Equal-Cost Multi-Path across different neighbor ASes

By default, BGP installs only **one** best path per prefix in the FIB, leaving a second upstream link idle. **BGP multipath** (Step 8, after IGP cost and before Router ID) lets a router install up to `maximum-paths` tied routes for ECMP load sharing.

To qualify, paths must tie on **every** step up through Step 7 (`Weight`, `LOCAL_PREF`, `AS_PATH`, `ORIGIN`, `MED`, peer type, IGP cost). By default FRR also requires eBGP paths to come from the same neighboring AS (FRR documentation, best-path step 9). `192.168.2.0/24` arrives via `[65100, 65300]` from `isp1` and `[65200, 65300]` from `isp2`. So ECMP across the two Internet Service Providers (ISPs) requires relaxing that check (`allow-multiple-as true` on SR Linux; `bgp bestpath as-path multipath-relax` on FRR).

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
  - caption: Both paths tie on LOCAL_PREF, length, ORIGIN, MED, peer type and IGP cost. With maximum-paths 1, router ID picks isp1 and only that path goes into the forwarding table.
    send: [{path: [h1, edge1, isp1, dst, h2], label: "every flow via isp1", color: "#e8590c"}]
  - caption: Task 1 raises maximum-paths to 2. The AS_PATHs differ (65100 against 65200), which the default same-neighbor-AS rule would refuse, but allow-multiple-as accepts equal length.
    ports: {edge1:e1-1: {text: ECMP, tone: ok}, edge1:e1-2: {text: ECMP, tone: ok}}
    tables: {"edge1: 192.168.2.0/24": {set: [[isp1, "65100 65300", tie, "yes"], [isp2, "65200 65300", tie, "yes"]]}}
  - caption: edge1 now hashes each flow onto one of the two links. Packets of one flow stay on one path, so they don't arrive out of order.
    send:
      - {path: [h1, edge1, isp1, dst, h2], label: "flow A", color: "#e8590c"}
      - {path: [h1, edge1, isp2, dst, h2], label: "flow B", color: "#e8590c", at: 0.4}
```

What `edge1` itself reported in our run, before and after Task 1:

```show
title: "edge1's own words: one best path, then two"
text: edge1's three paths for 192.168.2.0/24, then its route table after Task 1.
simplifies: One row per path, the status and tie-break fields only; the route table keeps six of its columns.
scene:
  - {type: table, from: "bgp-best-path-multipath-ecmp, edge1 route detail before and after Task 1 (this README)"}
  - {type: terminal, host: "edge1 (SR Linux 25.10.1)", prompt: "A:edge1#", from: "bgp-best-path-multipath-ecmp, edge1 route table after Task 1 (this README)"}
tables:
  "edge1: paths for 192.168.2.0/24":
    columns: [from, AS path, status, tie-break reason]
    rows:
      - ["isp1 (id 10.255.0.3)", "65100 65300", "Best,Valid,Used", "-"]
      - ["isp2 (id 10.255.0.4)", "65200 65300", "Valid", "peer-router-id"]
      - ["edge2 (iBGP)", "-", "Valid", "ebgp-route"]
simulate:
  - caption: "Before Task 1, maximum-paths is 1. isp1 and isp2 tie on everything up to the router ID, and the lower ID, isp1's 10.255.0.3, wins. edge2's iBGP copy lost earlier, at eBGP over iBGP."
    mark: {"edge1: paths for 192.168.2.0/24": {"isp1 (id 10.255.0.3)": ok, "isp2 (id 10.255.0.4)": {tie-break reason: warn}, "edge2 (iBGP)": {tie-break reason: muted}}}
  - caption: "Task 1 raises ebgp maximum-paths to 2. allow-multiple-as was already true, so two paths from different ASes may share. isp2 becomes Best,Valid,Used too; edge2's iBGP path doesn't, because it lost before the tie."
    tables: {"edge1: paths for 192.168.2.0/24": {set: [["isp2 (id 10.255.0.4)", "65200 65300", "Best,Valid,Used", "-"]]}}
    mark: {"edge1: paths for 192.168.2.0/24": {"isp1 (id 10.255.0.3)": ok, "isp2 (id 10.255.0.4)": ok}}
  - caption: "The route table installs one route with two next hops, one per link. Each flow hashes onto one of them."
    run:
      cmd: show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
      out: |
        | Prefix         | Type | Active | Pref | Next-hop (Type)              | Next-hop Interface |
        | 192.168.2.0/24 | bgp  | True   | 170  | 10.0.1.0/31 (indirect/local) | ethernet-1/1.0     |
        |                |      |        |      | 10.0.2.0/31 (indirect/local) | ethernet-1/2.0     |
      hl: {"ethernet-1/1.0": ok, "ethernet-1/2.0": ok}
```

Here is the result on `edge1` once Task 1 is in, with two different flows:

```show
title: eBGP multipath across isp1 and isp2 for 192.168.2.0/24
text: After Task 1 relaxes the AS_PATH rule on edge1, edge1 installs both isp1 (e1-1) and isp2 (e1-2) as active ECMP next hops to h2.
start:
  ports:
    edge1:e1-1: {text: "ECMP 10.0.1.1", tone: ok}
    edge1:e1-2: {text: "ECMP 10.0.2.1", tone: ok}
simulate:
  - caption: Flow A, h1's traffic for 192.168.2.10, hashes to the first next hop. edge1 forwards it out egress interface e1-1 to isp1, and every packet of that flow follows the same link.
    send:
      - {path: [h1, edge1, isp1, dst, h2], label: "Flow A (via isp1)", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}}
  - caption: Flow B, a UDP flow from h1 with a different source port, hashes to the second next hop and leaves through e1-2 to isp2. With many flows, both links carry traffic for the same prefix at once.
    send:
      - {path: [h1, edge1, isp2, dst, h2], label: "Flow B (via isp2)", color: "#1c7ed6"}
```

**Predict:** After enabling 2-way eBGP multipath on `edge1` and `edge2`, why will `edge1` install **two** ECMP next hops for `192.168.2.0/24` while `edge2` still installs only **one** (`10.0.4.1`)?

**Task 1.** Enable 2-way eBGP multipath across different neighbor ASes on `edge1` (SR Linux) and enable `multipath-relax` plus `maximum-paths 2` on `edge2` (FRR):

```on:edge1
enter candidate
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath allow-multiple-as true
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath ebgp maximum-paths 2
commit now
```

```vendors
junos:
  cmd: |
    set protocols bgp group ebgp multipath multiple-as
    set policy-options policy-statement loadbal then load-balance per-packet
    set routing-options forwarding-table export loadbal
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.2/topics/topic-map/bgp-multipath.html
sros:
  cmd: |
    # as-path-ignore lets paths from different neighbor ASes share
    /configure router "Base" bgp multipath max-paths 2
    /configure router "Base" bgp multipath ebgp 2
    /configure router "Base" bgp best-path-selection as-path-ignore ipv4 true
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1121-bgp-mpath-md-cli.html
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

Inspect `192.168.2.0/24` in `edge1`'s BGP Routing Information Base (RIB) and system route table:

```on:edge1
show network-instance default protocols bgp routes ipv4 summary
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 192.168.2.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
junos:
  cmd: show route 192.168.2.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-detail.html
```

Both `10.0.1.1` (`[65100, 65300]`) and `10.0.2.1` (`[65200, 65300]`) are marked `u*>` in BGP, and the route table installs both `ethernet-1/1.0` and `ethernet-1/2.0`:

```text
+------------------+----+------------+-------------+--------+----------+--------+------+-------------------------------+-----------------+
|      Prefix      | ID | Route Type | Route Owner | Active |  Origin  | Metric | Pref | Next-hop (Type)               | Next-hop        |
|                  |    |            |             |        | Network  |        |      |                               | Interface       |
|                  |    |            |             |        | Instance |        |      |                               |                 |
+==================+====+============+=============+========+==========+========+======+===============================+=================+
| 192.168.2.0/24   | 0  | bgp        | bgp_mgr     | True   | default  | 0      | 170  | 10.0.1.0/31 (indirect/local)  | ethernet-1/1.0  |
|                  |    |            |             |        |          |        |      | 10.0.2.0/31 (indirect/local)  | ethernet-1/2.0  |
+------------------+----+------------+-------------+--------+----------+--------+------+-------------------------------+-----------------+
```

(Captured from this lab after Task 1, with the two empty backup next-hop columns removed and the wrapped `Next-hop (Type)` cells joined.)

How to read SR Linux's route table:

- `Route Type` (`bgp`) and `Route Owner` (`bgp_mgr`) show the daemon that installed the route.
- `Active: True` confirms it won over any other protocol.
- `Pref: 170` is SR Linux's default BGP route preference.
- The two rows under `Next-hop (Type)` / `Next-hop Interface` (`ethernet-1/1.0` and `ethernet-1/2.0`) prove both upstream links are programmed as active ECMP next hops.
 The next hop shows as a subnet, `10.0.1.0/31 (indirect/local)`, because SR Linux resolves the BGP next hop `10.0.1.1` through the connected route for that link.

Run **Traceroute h1 → h2** and **Steady ping h1 → h2 (60 s)** from **Tests** to confirm end-to-end Internet Control Message Protocol (ICMP) forwarding. A steady ping is a single flow, so expect every echo request to take the same link. One flow can't show ECMP.

```show
title: h1's traffic to h2 leaving edge1 for isp2
text: Live. Before Task 1 this link carries nothing toward h2. After it, some flows from h1 hash onto isp2 and appear here; the rest stay on e1-1 toward isp1.
live:
  link: edge1:e1-2
  filter: dst host 192.168.2.10
  label: to h2 via isp2
  color: "#1c7ed6"
```

### What happened

**Measured in this lab, before Task 1.** `edge1` already had `allow-multiple-as true` in its state, with `ebgp maximum-paths 1` and `ibgp maximum-paths 1`. It held three paths for `192.168.2.0/24`: `isp1` (`Best,Valid,Used`), `isp2` (`Valid`, `Tie Break Reason: peer-router-id`), and `edge2`'s iBGP copy (`Valid`, `Tie Break Reason: ebgp-route`). The router IDs explain the second one: `isp1` is `10.255.0.3` and `isp2` is `10.255.0.4`, and the lower one wins.

**After Task 1**, the `isp2` path became `Best,Valid,Used` too, and the summary showed two `u*>` rows. The iBGP path stayed `*` only.

**On `edge2`**, after its half of Task 1, FRR still listed two paths: `65200 65300` via `10.0.4.1`, marked `best (Peer Type)`, and `edge1`'s `65100 65300` (local preference 100, internal). `show ip route 192.168.2.0/24` had a single next hop, `10.0.4.1` via `eth2`. `edge1` advertised only its `isp1` path, as described below.

To see the hash, we sent 3 User Datagram Protocol (UDP) packets from each of 20 source ports on `h1` (40001 to 40020) to `192.168.2.10`, and captured on `isp1`'s and `isp2`'s links to `edge1`.

Every flow's 3 packets went the same way. Ten flows went through `isp1` and ten through `isp2`. (In this run, the odd source ports went through `isp1`, the even ones through `isp2`.) A 3-packet ping in the same run went through `isp1`.

`info from state system load-balancing` on `edge1` shows what the hash covers: `source-address`, `destination-address`, `protocol`, `source-port`, `destination-port`, `vlan` and `mpls-label-stack` all `true`, `ipv6-flow-label false`, and `hash-seed 0`.

`192.168.2.0/24` tied on every step through IGP cost on `edge1`, differing only in the ISP AS number (`65100` vs `65200`). With `allow-multiple-as true` and `ebgp maximum-paths 2`, SR Linux installed both paths as 2-way ECMP. It still advertised only its single overall best path (`isp1`) to `edge2`.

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

<details class="deeper"><summary>Going deeper: SR Linux vs FRR allow-multiple-as defaults</summary>

In this lab, SR Linux 25.10.1 reported `multipath allow-multiple-as` as **`true`** (with `ebgp maximum-paths 1`) before Task 1, although Nokia's documentation describes false as the default, so raising `maximum-paths` immediately enables cross-AS ECMP. FRR 10.4 by default shares only between eBGP paths from the same neighboring AS, even when the `AS_PATH` length ties, and requires explicit `bgp bestpath as-path multipath-relax` alongside `maximum-paths`.

</details>

<details class="deeper"><summary>Going deeper: how a router spreads flows over equal paths</summary>

**Per flow, not per packet.** Sending packets of one TCP connection down two links with different
delays reorders them, and TCP can mistake reordering for loss and retransmit needlessly ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)). So the forwarding plane
computes a hash over fields that stay constant for a flow and uses it to pick a next hop. Every
packet of a flow lands on the same link; different flows spread out.

**Which fields.** The classic choice is the **5-tuple**: source and destination IP address,
protocol, source and destination port. Hashing only the two addresses (a Layer 3 hash) is
cheaper, and also works for fragments, which carry no ports. But every flow between the same two
hosts then shares one link. A single big backup between two servers can never use more than one
path.

The Linux kernel, which forwards for FRR, defaults to the address-only hash
(`net.ipv4.fib_multipath_hash_policy = 0`); setting it to 1 adds the ports. Hardware platforms
have their own defaults for the hash fields and often a per-router **seed**; check the platform's
documentation. SR Linux keeps them under `system load-balancing hash-options`; in this lab every
field except the IPv6 flow label is on, and the seed is `0`.

**Polarization.** Suppose every router in a chain uses the same hash function with the same seed.
The flows that the first router sent left then all hash the same way on the next router too, and
half of the next router's links sit idle. Per-router seeds, or hashing different fields at different tiers,
avoid it. (This paragraph and the next are the lesson's own explanation, not taken from a cited source.)

**When a path is added or removed.** A plain "hash modulo number of paths" changes the path of (N-1)/N of all flows
when a next hop is added or removed ([RFC 2991 §4](https://www.rfc-editor.org/rfc/rfc2991.html#section-4)). Long-lived TCP connections then move links, and may be reset
by stateful devices on the way. **Resilient** hashing keeps a table of buckets, so a group "is resilient to addition and deletion of nexthops" (ip-nexthop(8)). Linux supports it with `resilient` next-hop groups (`ip nexthop … type resilient buckets N`).

**What the hash can't do.** ECMP balances *flows*, not bytes. A handful of very large flows
(elephant flows) can still pile onto one link while the other stays quiet, and the split is equal
regardless of the links' capacities.

</details>

<details class="deeper"><summary>Going deeper: the multipath rules, precisely</summary>

What has to tie, and what doesn't, varies a little by implementation. In FRR:

- **Everything through IGP cost must tie**: weight, `LOCAL_PREF`, `AS_PATH` length, `ORIGIN`, `MED`,
  peer type and IGP metric to the next hop.
- **Same neighbor AS for eBGP, identical `AS_PATH` for iBGP**, unless `bgp bestpath as-path
  multipath-relax` is set, in which case equal length is enough. (FRR 10.4's documentation numbers
  this step 9, because its list starts at 1 with weight; this series counts weight as step 0.)
- **eBGP and iBGP paths are not mixed by default**: `maximum-paths` counts eBGP paths, `maximum-paths ibgp`
  counts iBGP paths, and a tie between one of each is broken normally. FRR's documentation describes an option, peer-type multipath-relax, that lets paths from any peer type share the load.

The router still picks one **best** path among the multipaths (here by router ID) and advertises
only that one, with that path's attributes. Peers therefore can't tell the prefix is load-shared,
and a downstream router that also wants to share load needs its own tied paths. Sending all the
paths onward is what Advertisement of Multiple Paths (ADD-PATH), later in this module, is for.

</details>

```quiz
question: "Why did `edge1` need `allow-multiple-as` (FRR: `multipath-relax`) to load-share `192.168.2.0/24` across `isp1` and `isp2`?"
choices:
  - text: "By default, eBGP paths may share only if they come from the same neighboring AS, and these don't"
    correct: true
    why: "`65100 65300` and `65200 65300` have the same length but come from different neighboring ASes. FRR needs `multipath-relax` to share them. On `edge1`, this lab's SR Linux 25.10.1 already reported that setting as true, so `maximum-paths 2` is what turns ECMP on. Nokia's documentation names false as the default, so set it explicitly."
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

## Summary

- By default BGP uses one best path per prefix, and an equal second link carries nothing for it.
- Multipath is step 8. Paths that tie through step 7 may all be installed, and the router shares the load between them.
- By default FRR shares only between eBGP paths from the same neighboring AS. Sharing across two providers means relaxing that rule.
- You allowed two paths on edge1, and its route table showed two next hops for 192.168.2.0/24. In our run, 20 flows split ten and ten.
- The router hashes each flow onto one link, so the packets of one flow stay in order. One ping can't show load sharing; many flows can.
- A multipath router still advertises only its single best path. Sending more takes ADD-PATH.
- edge2 kept one path, because its two candidates differ at step 6, before multipath is reached.
- Two links in use also means that trouble on either one reaches part of your traffic.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| BGP multipath | Installing several tied BGP paths for one prefix (step 8) | Concepts for this lab |
| ECMP | Equal-Cost Multi-Path: sharing traffic over next hops of equal cost | Concepts for this lab |
| Flow | Packets that share the same header fields and so follow the same link | Concepts for this lab |
| 5-tuple | Source and destination address, protocol, source and destination port | Concepts for this lab |
| maximum-paths | The most paths a router may install for one prefix | Concepts for this lab |
| allow-multiple-as | SR Linux's setting that lets paths from different neighbor ASes share | Concepts for this lab |
| Polarization | Routers in a chain hashing the same way, so some links sit idle | Going deeper: how a router spreads flows over equal paths |
| Resilient hashing | Hashing that moves few flows when a next hop is added or removed | Going deeper: how a router spreads flows over equal paths |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-best-path-multipath-ecmp
```

## Security lens

- Relaxing `AS_PATH` matching with `multipath-relax` means a hijacker who announces a forged path of the same length as a legitimate provider can attract a share of your outbound flows instead of none.
- Multipath also splits stateful flows across different providers, which can break strict reverse-path checks or asymmetric firewalls.
- Notice it: audit active ECMP next hops with `show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24`.
- Stop it: pair BGP multipath with Resource Public Key Infrastructure (RPKI) Route Origin Validation (ROV) (`inet-rpki-rov`) and strict inbound prefix filtering so only valid paths compete for ECMP slots.

## Further consideration

1. Under what circumstances is enabling **eiBGP multipath** (load-balancing across eBGP and iBGP together) safe, and what forwarding loop risk arises if `edge1` and `edge2` both send traffic to each other?
2. Standard BGP multipath splits flows 50/50 even if `isp1` is 100 Gigabits per second (Gbps) and `isp2` is 10 Gbps. How does the BGP Link Bandwidth Extended Community enable weighted Unequal-Cost Multi-Path (UCMP)?

## Reference

- [RFC 2991 §2, §3 and §4](https://www.rfc-editor.org/rfc/rfc2991.html#section-3): reordering mistaken for loss by TCP, ping and traceroute less reliable over multiple paths; route flaps affecting more traffic when several routes are in use; modulo-N hashing moving (N-1)/N of flows (Concepts, Going deeper)
- [RFC 7938 §6.1 and §6.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.2), August 2016: ECMP over multiple AS numbers in data centers, "multipath relax" (Concepts)
- [ip-nexthop(8)](https://man7.org/linux/man-pages/man8/ip-nexthop.8.html): resilient next-hop groups (Going deeper)
- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): BGP Decision Process
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `multipath allow-multiple-as` and `ebgp maximum-paths`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp bestpath as-path multipath-relax` and `maximum-paths`
- [Linux kernel ip-sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy` (Going deeper)
- [FRR 10.4 BGP documentation, Route Selection, step 9 (Multi-path check)](https://github.com/FRRouting/frr/blob/stable/10.4/doc/user/bgp.rst): same neighboring AS for eBGP, identical AS_PATH for iBGP (later FRR releases renumber it step 10)
- [Cisco, Select BGP Best-path Algorithm, section BGP Multipath](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/13753-25.html): attributes that must match; default of 1 path
- [Nokia SR Linux BGP multipath documentation](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html): `allow-multiple-as` allows a multipath set from different neighbor ASes; the documentation names false as the default, which differs from what this lab's 25.10.1 reported (Concepts, Going deeper)
- Measured in this lab (SR Linux 25.10, FRR 10.4): `edge1` BGP route detail before and after Task 1, route table, `info from state system load-balancing`, `edge2` `show bgp ipv4 unicast 192.168.2.0/24`, and a 20-flow UDP test from `h1` captured on `isp1` and `isp2`
