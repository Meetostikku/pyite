<!-- only: srl -->
# Single-topology IPv6 IS-IS (RFC 5308) and the blackhole
<!-- /only -->
<!-- only: frr -->
# Single-topology IPv6 IS-IS (RFC 5308) and the broken return path
<!-- /only -->

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) is a link-state routing protocol that
carries everything it knows in labeled blocks, so a new address family needs new blocks, not a new
protocol (`isis-reading-ipv6-multi-topology` tells how Internet Protocol version 6 (IPv6) was added
that way). So far this module's labs routed only Internet Protocol version 4 (IPv4).

**The plain idea.** IS-IS can carry IPv6 without a new protocol. You switch IPv6 on, and the same IS-IS process starts advertising IPv6 next to IPv4. The catch, which this lab shows, is that both families then share one map of the network.

**Where this lab fits.** This is the first lab in the IPv6 and Multi-Topology IS-IS series. The reading lesson `isis-reading-ipv6-multi-topology` goes deeper into single-topology versus multi-topology IS-IS. Everything this lab needs is taught below. It is the first of three labs on one diamond:
here you switch on IPv6 the simple way and watch one router that can't forward IPv6 break it.
`multi-topology-mt2` then gives IPv6 a map of its own, and `independent-ipv6-metrics` gives it its own
costs.

## Before you start

<!-- only: srl -->
- `isis-reading-ipv6-multi-topology`: Request for Comments (RFC) 5308 single-topology Type-Length-Value (TLV) blocks and the congruent-topology blackhole.
- `isis-fundamentals-wide-metrics-steering`: Level 2 Link State Protocol Data Units (LSPs), TLV 22 and TLV 135 wide metrics, and SR Linux ↔ FRR point-to-point (P2P) peering.
<!-- /only -->
<!-- only: frr -->
- `isis-reading-ipv6-multi-topology`: single-topology versus multi-topology Intermediate System to Intermediate System (IS-IS), Type-Length-Value (TLV) blocks 229, 222, 236 and 237.
- `isis-fundamentals-wide-metrics-steering-frr`: Level 2 Link State Protocol Data Units (LSPs), TLV 22 and TLV 135 wide metrics, and point-to-point (P2P) peering.
<!-- /only -->

## Scenario

<!-- only: srl -->
You are rolling out Internet Protocol version 6 (IPv6) across a diamond of four routers, `r1` to `r4`. They run Level 2 Intermediate System to Intermediate System (IS-IS) and serve two dual-stack hosts, `h1` and `h2`. The north transit router `r2` (FRRouting, FRR) is a legacy box that runs **Internet Protocol version 4 (IPv4) only**. It hasn't been upgraded for IPv6 yet. Its north path (`r1–r2–r4`, metric `10 + 10 = 20`) is cheaper than the dual-stack south path (`r1–r3–r4`, metric `50 + 10 = 60`).
<!-- /only -->
<!-- only: frr -->
You are rolling out Internet Protocol version 6 (IPv6) across a diamond of four routers, `r1` to `r4`. They run Level 2 IS-IS and serve two dual-stack hosts, `h1` and `h2`. All four routers run FRRouting (FRR). The north transit router `r2` is **half-upgraded**: its loopback already has an IPv6 address in IS-IS, but its links are still **Internet Protocol version 4 (IPv4) only**. Its north path (`r1–r2–r4`, metric `10 + 10 = 20`) is cheaper than the dual-stack south path (`r1–r3–r4`, metric `50 + 10 = 60`).
<!-- /only -->

<!-- only: srl -->
At the start, IPv4 IS-IS has converged on all four routers, so IPv4 between `h1` and `h2` crosses `r2`. IPv6 addresses are already configured on `h1`, `h2`, `r1`, `r3` and `r4`. In this lab you switch on single-topology IPv6 IS-IS and watch the textbook IPv6 blackhole happen.
<!-- /only -->
<!-- only: frr -->
At the start, IPv4 IS-IS has converged on all four routers, so IPv4 between `h1` and `h2` crosses `r2`. IPv6 addresses are already configured on `h1`, `h2`, `r1`, `r3` and `r4`. In this lab you switch on single-topology IPv6 IS-IS and watch IPv6 break on a path that IPv4 uses happily.
<!-- /only -->

| Node | Platform | Role | Loopbacks | South / north transit links |
|------|----------|------|-----------|-----------------------------|
<!-- only: srl -->
| `r1` | Nokia Service Router Linux (SR Linux) | Dual-stack west | `10.255.0.1/32`, `2001:db8:ffff::1/128` | `e1-1` → r2 (m10, IPv4), `e1-2` → r3 (m50, dual-stack) |
| `r2` | FRR | **IPv4-only** north | `10.255.0.2/32` | `eth1` → r1 (m10), `eth2` → r4 (m10) |
| `r3` | SR Linux | Dual-stack south | `10.255.0.3/32`, `2001:db8:ffff::3/128` | `e1-1` → r1 (m50), `e1-2` → r4 (m10) |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | Dual-stack west | `10.255.0.1/32`, `2001:db8:ffff::1/128` | `eth1` → r2 (m10, IPv4), `eth2` → r3 (m50, dual-stack) |
| `r2` | FRR | North, **IPv4-only links** | `10.255.0.2/32`, `2001:db8:ffff::2/128` | `eth1` → r1 (m10), `eth2` → r4 (m10) |
| `r3` | FRR | Dual-stack south | `10.255.0.3/32`, `2001:db8:ffff::3/128` | `eth1` → r1 (m50), `eth2` → r4 (m10) |
<!-- /only -->
| `r4` | FRR | Dual-stack east | `10.255.0.4/32`, `2001:db8:ffff::4/128` | `eth1` → r2 (m10, IPv4), `eth2` → r3 (m10, dual-stack) |

## Concepts for this lab

<!-- only: srl -->
**Why IS-IS needed so little.** Open Shortest Path First (OSPF) rides inside IPv4 packets. Adding IPv6 to it meant building a new protocol, OSPFv3. IS-IS doesn't ride on IP at all: it runs directly over Connectionless Network Service (CLNS). Its messages are built from TLV blocks: a type number, a length, then the data. A new feature is just a new TLV. So RFC 5308 added IPv6 to the same process and the same LSP. It needed one protocol identifier and two new TLVs.
<!-- /only -->
<!-- only: frr -->
**Why IS-IS needed so little.** Open Shortest Path First (OSPF) rides inside IPv4 packets. Adding IPv6 to it meant building a new protocol, OSPFv3. IS-IS doesn't ride on IP at all: it runs directly over Connectionless Network Service (CLNS). Its messages are built from TLV blocks: a type number, a length, then the data. A new feature is just a new TLV. So Request for Comments (RFC) 5308 added IPv6 to the same process and the same LSP. It needed one protocol identifier and two new TLVs.
<!-- /only -->

**The three TLVs you'll see.** Routers send them in two kinds of message. Intermediate System Hellos (IIHs) go to the neighbor on each link. LSPs are flooded to every router.

| TLV | Name | Sent in | What it tells the others | In `show isis database detail` |
|-----|------|---------|--------------------------|--------------------------------|
| 129 | Protocols Supported (RFC 5308 §4) | Hellos and LSPs | Which address families the router speaks, as 1-byte Network Layer Protocol Identifiers (NLPIDs): `0xcc` for IPv4, `0x8e` for IPv6 | `Protocols Supported: IPv4, IPv6` |
| 232 | IPv6 Interface Address (RFC 5308 §3) | Hellos and LSPs | An IPv6 address of the router (see below) | `IPv6 Interface Address: 2001:db8:ffff::4` |
| 236 | IPv6 Reachability (RFC 5308 §2) | LSPs | An attached IPv6 subnet and its 32-bit metric | `IPv6 Reachability: 2001:db8:2::/64 (Metric: 10)` |

<!-- only: frr -->
**When FRR lists IPv6.** FRR adds `0x8e` to TLV 129 as soon as any interface of the router has `ipv6 router isis`, even if that is only its loopback. That detail matters for `r2`.

<!-- /only -->
**TLV 232 has two jobs.** In a Hello, it carries the interface's link-local (`fe80::`) address. The neighbor installs that address directly as its IPv6 next hop, even if the link has no global `/127` configured. In an LSP, it carries global interface addresses instead. Keep the Hello job in mind: a neighbor whose Hellos carry no TLV 232 gives you no IPv6 next hop.

**What's inside TLV 236.** Each entry holds a metric, a prefix length (`0–128`) and the prefix, cut down to just the bytes it needs. Three flags come with it. `U` (Up/Down) is set when a prefix was leaked from Level 2 down into Level 1, to prevent loops. `X` (External) marks a prefix from another protocol. `S` says sub-TLVs follow. The figure below shows the layout.

Step through what `r1` will learn on each of its two transit links once Task 1 is in:

<!-- only: srl -->
```show
title: What r1 hears from r2 and from r3
text: r3 is dual-stack; r2 is IPv4 only and stays untouched.
simplifies: One Hello per neighbor; link-local addresses are examples.
tables:
  "r1's neighbors, IPv6 view":
    columns: [neighbor, TLV 129 lists, IPv6 next hop (TLV 232)]
    rows:
      - [r2, "-", "-"]
      - [r3, "-", "-"]
simulate:
  - caption: r3's Hello lists NLPIDs 0xcc and 0x8e in TLV 129 and its link-local address on e1-1 in TLV 232. r1 now has an IPv6 next hop toward r3.
    send: [{from: r3, to: r1, label: "IIH: 129 cc 8e, 232 fe80::", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0003", "Holding Time": "27 s", Protocols: "IPv4, IPv6 (0xcc 0x8e)", "IPv6 If Addr": "fe80:: (link-local)"}}]
    tables: {"r1's neighbors, IPv6 view": {set: [[r3, "IPv4, IPv6", "fe80:: on e1-2"]]}}
  - caption: r2's Hello lists only 0xcc and carries no TLV 232. The IPv4 adjacency is fine, but r1 has no IPv6 next hop toward r2.
    send: [{from: r2, to: r1, label: "IIH: 129 cc only", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s", Protocols: "IPv4 (0xcc)"}}]
    tables: {"r1's neighbors, IPv6 view": {set: [[r2, "IPv4", "none"]]}}
  - caption: r4's LSP, flooded through r3, carries TLV 236 with h2's subnet 2001:db8:2::/64. r1 now knows where the prefix lives; the question is which way it will route there.
    send: [{path: [r4, r3, r1], label: "LSP r4: TLV 236 2001:db8:2::/64", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r4.00-00", "IPv6 Reach": "2001:db8:2::/64"}}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: What r1 hears from r2 and from r3
text: r3 is dual-stack; r2's links are IPv4 only, but its loopback runs IPv6 in IS-IS.
simplifies: One Hello per neighbor; link-local addresses are examples.
tables:
  "r1's neighbors, IPv6 view":
    columns: [neighbor, TLV 129 lists, IPv6 next hop (TLV 232)]
    rows:
      - [r2, "-", "-"]
      - [r3, "-", "-"]
simulate:
  - caption: r3's Hello lists NLPIDs 0xcc and 0x8e in TLV 129 and its link-local address on eth1 in TLV 232. r1 now has an IPv6 next hop toward r3.
    send: [{from: r3, to: r1, label: "IIH: 129 cc 8e, 232 fe80::", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Protocols: "IPv4, IPv6 (0xcc 0x8e)", IPv6 If Addr: "fe80:: (link-local)"}, tag: [Protocols]}]
    tables: {"r1's neighbors, IPv6 view": {set: [[r3, "IPv4, IPv6", "fe80:: on eth2"]]}}
  - caption: r2's Hello lists 0xcc and 0x8e in TLV 129, because FRR adds IPv6 as soon as any interface (here r2's loopback) runs IPv6 in IS-IS. But eth1 has no IPv6, so there is no TLV 232, and r1 has no IPv6 next hop toward r2.
    send: [{from: r2, to: r1, label: "IIH: 129 cc 8e, no 232", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Protocols: "IPv4, IPv6 (0xcc 0x8e)", IPv6 If Addr: none}, tag: [Protocols, IPv6 If Addr]}]
    tables: {"r1's neighbors, IPv6 view": {set: [[r2, "IPv4, IPv6 (loopback only)", "none"]]}}
  - caption: r4's LSP, flooded through r3, carries TLV 236 with h2's subnet 2001:db8:2::/64. r1 now knows where the prefix lives; the question is which way it will route there.
    send: [{path: [r4, r3, r1], label: "LSP r4: TLV 236 2001:db8:2::/64", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, IPv6 Reach: "2001:db8:2::/64 m10"}}]
```
<!-- /only -->

```figure
type: header
title: "TLV 236 IPv6 Reachability, one prefix entry"
note: "Layout from RFC 5308 §2."
fields:
  - {name: "Type", bits: 8, value: "236"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow; the prefix entry below can repeat"}
  - {name: "Metric", bits: 32, about: "Cost to reach the prefix"}
  - {name: "Up/Down", short: "U", bits: 1, about: "Set when the prefix was leaked down from Level 2 into Level 1"}
  - {name: "External Origin", short: "X", bits: 1, about: "Set when the prefix came from another routing protocol"}
  - {name: "Sub-TLVs Present", short: "S", bits: 1, about: "Set when sub-TLVs follow the prefix"}
  - {name: "Reserved", bits: 5, value: 0, about: "Unused, sent as zero"}
  - {name: "Prefix Length", bits: 8, about: "Number of bits in the prefix"}
  - {name: "Prefix", bytes: "0-16", about: "Just enough bytes to hold the prefix length"}
  - {name: "Sub-TLVs Length", bits: 8, about: "Present only when Sub-TLVs Present is 1"}
  - {name: "Sub-TLVs", bytes: var, about: "Optional extra attributes of the prefix"}
```

**The single-topology trap.** Notice what RFC 5308 left out: an IPv6 version of the neighbor TLV. In single-topology mode, IPv4 and IPv6 share **one Shortest Path First (SPF) tree**. Each router builds it only from TLV 22 (*Extended IS Reachability*), which lists neighbors and link metrics. IPv6 prefixes are then hung on that same tree.

It is like planning an electric-car trip with only a gas-station map. The shortest route can send you down a highway with no chargers, even though a slightly longer road has chargers all the way.

<!-- only: srl -->
**Congruent topologies.** So single-topology quietly needs **congruent topologies**: every router and link in the IPv4 map must also forward IPv6. RFC 5308 never says so. The Abstract of RFC 5120 names IPv6 islands within the backbone as one problem Multi-Topology solves. In this diamond, `r2` breaks congruence: it is on the IPv4 map but can't forward IPv6.
<!-- /only -->
<!-- only: frr -->
**Congruent topologies.** So single-topology quietly needs **congruent topologies**: every router and link in the IPv4 map must also forward IPv6. RFC 5308 never says so. The Abstract of RFC 5120 names IPv6 islands within the backbone as one problem Multi-Topology solves.

**What a strict router does.** Walk through what a strict implementation on `r1` would compute in this diamond:

1. `r1` runs one SPF over TLV 22. It finds `r1 → r2 → r4` (`10 + 10 = 20`) beats `r1 → r3 → r4` (`50 + 10 = 60`).
2. `r1` hangs both of `r4`'s IPv4 prefixes (TLV 135) and its IPv6 prefixes (TLV 236, `2001:db8:2::/64`) on vertex `r4` in that single tree.
3. To install `2001:db8:2::/64`, `r1` needs an IPv6 next hop toward `r2` on `eth1`. But `r2`'s links are IPv4-only, so its Hello carries no TLV 232 (`fe80::`). With no valid IPv6 next hop, `r1` drops `2001:db8:2::/64` completely: a blackhole.

Step through those three SPF steps on `r1`:

```show
title: r1's one SPF tree, applied to both families
text: The table is what r1 installs for h2's subnets.
simplifies: The SPF run is shown as its result; costs are to r4 only. The last step is what a strict implementation does; FRR's own behavior comes next.
start:
  ports: {r2:eth1: {text: IPv4 only, tone: warn}, r2:eth2: {text: IPv4 only, tone: warn}}
tables:
  "r1's routes toward h2":
    columns: [prefix, tree branch, installed]
    rows:
      - [192.168.2.0/24, "-", "-"]
      - [2001:db8:2::/64, "-", "-"]
simulate:
  - caption: One SPF over TLV 22. Through r2 costs 10 + 10 = 20; through r3 costs 50 + 10 = 60. The tree reaches r4 through r2.
    tables: {"r1's routes toward h2": {set: [[192.168.2.0/24, "r4 via r2", "-"], [2001:db8:2::/64, "r4 via r2", "-"]]}}
  - caption: Both of r4's prefixes hang off vertex r4 in that single tree. For IPv4 the next hop on eth1 is r2's IPv4 address, so 192.168.2.0/24 is installed.
    tables: {"r1's routes toward h2": {set: [[192.168.2.0/24, "r4 via r2", "yes, via r2"]]}}
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: For IPv6 r1 needs a link-local next hop on eth1, but r2 never sent one. A strict implementation drops the route rather than look for another branch, leaving a blackhole.
    tables: {"r1's routes toward h2": {set: [[2001:db8:2::/64, "r4 via r2", "no: blackhole"]]}}
    send: [{path: [h1, r1, r2], label: "dst 2001:db8:2::10", color: "#c92a2a", drop: "no IPv6 route"}]
```
<!-- /only -->

**The limit is older than IPv6.** RFC 1195 stated it for IP and International Organization for Standardization (ISO) traffic sharing one map: each area had to be IP-only, ISO-only or dual ([RFC 1195 §1.3](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.3); see the fold below).

<details class="deeper"><summary>Going deeper: the same limit in 1990</summary>

When RFC 1195 put IP and International Organization for Standardization (ISO) traffic on one IS-IS map in 1990, it stated the restriction openly. Each area had to be IP-only, ISO-only or dual. The two kinds of area could not partly overlap, and there was no provision for separate backbones ([RFC 1195 §1.3](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.3)).

</details>

<!-- only: srl -->
**Vendors disagree.** RFC 5308 doesn't say what a router should do when the topologies don't match. SR Linux and FRR answer differently, and this network has both. You'll see each answer in the Part below.
<!-- /only -->
<!-- only: frr -->
**Vendors disagree.** RFC 5308 doesn't say what a router should do when the topologies don't match. A strict one blackholes, as above. FRR 10.4 does something else, and you'll find out what in the Part below.
<!-- /only -->

<!-- only: srl -->
## Reproducing the single-topology IPv6 blackhole
<!-- /only -->
<!-- only: frr -->
## Reproducing the single-topology IPv6 failure
<!-- /only -->

**Predict.** Before you enable single-topology IPv6 on `r1`, `r3` and `r4`, decide what you expect:

- Which TLVs (`232` and `236`) will appear in `r4`'s Link-State Database (LSDB)?
<!-- only: srl -->
- Will `r1` install a route to `2001:db8:2::/64`?
<!-- /only -->
<!-- only: frr -->
- Which way will `r3` and `r4` send traffic for each other's hosts?
<!-- /only -->
- What will `ping -6 2001:db8:2::10` from `h1` return?

<!-- only: srl -->
**Task 1.** Enable **single-topology** IPv6 IS-IS (RFC 5308) on `r1`, `r3` (SR Linux) and `r4` (FRR). Leave `r2` untouched as IPv4-only:
<!-- /only -->
<!-- only: frr -->
**Task 1.** Enable **single-topology** IPv6 IS-IS (RFC 5308) on the links and loopbacks of `r1`, `r3` and `r4`. Leave `r2` untouched:
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols isis instance core ipv6-unicast admin-state enable
set / network-instance default protocols isis instance core interface system0.0 ipv6-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/3.0 ipv6-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv6-unicast admin-state enable
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
interface lo
 ipv6 router isis core
exit
interface eth2
 ipv6 router isis core
exit
interface eth3
 ipv6 router isis core
exit
end
```
<!-- /only -->

<!-- only: srl -->
```on:r3
enter candidate
set / network-instance default protocols isis instance core ipv6-unicast admin-state enable
set / network-instance default protocols isis instance core interface system0.0 ipv6-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/1.0 ipv6-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv6-unicast admin-state enable
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r3
configure terminal
interface lo
 ipv6 router isis core
exit
interface eth1
 ipv6 router isis core
exit
interface eth2
 ipv6 router isis core
exit
end
```
<!-- /only -->

```on:r4
configure terminal
interface lo
 ipv6 router isis core
exit
interface eth2
 ipv6 router isis core
exit
interface eth3
 ipv6 router isis core
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet2
     ipv6 router isis core
    router isis core
     address-family ipv6
      single-topology
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_ip6-route-mult-isis-xe.html
eos:
  cmd: |
    interface Ethernet2
     isis enable core
    router isis core
     address-family ipv6 unicast
      single-topology
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

<!-- only: srl -->
Now look at three things. On `r4`, read the LSDB and its IPv6 routes. On `r1`, read the IPv6 route table. From `h1`, ping `h2` over IPv6:
<!-- /only -->
<!-- only: frr -->
Give it about 20 seconds. Then read the LSDB and IPv6 routes on `r4`, compare the route to `h1`'s subnet on `r3` and on `r4`, and ping `h2` over IPv6 from `h1`:
<!-- /only -->

```on:r4
show isis database detail
show ipv6 route isis
```

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv6-unicast summary
```
<!-- /only -->
<!-- only: frr -->
```on:r3
show ipv6 route 2001:db8:1::/64
```

```on:r4
show ipv6 route 2001:db8:1::/64
```
<!-- /only -->

```bash on:h1
ping -6 -c 2 -W 1 2001:db8:2::10
```

<!-- only: frr -->
The ping fails. Ping again, and watch where its packets go from `r4`'s shell:

```bash on:r4
timeout 8 tcpdump -nni any -c 8 'icmp6 and (icmp6[0]==128 or icmp6[0]==129)'
```

```text
eth2  In  IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, id 524, seq 1, length 64
eth3  Out IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, id 524, seq 1, length 64
eth3  In  IP6 2001:db8:2::10 > 2001:db8:1::10: ICMP6, echo reply, id 524, seq 1, length 64
eth2  Out IP6 2001:db8:2::10 > 2001:db8:1::10: ICMP6, echo reply, id 524, seq 1, length 64
eth2  In  IP6 2001:db8:2::10 > 2001:db8:1::10: ICMP6, echo reply, id 524, seq 1, length 64
eth2  Out IP6 2001:db8:2::10 > 2001:db8:1::10: ICMP6, echo reply, id 524, seq 1, length 64
```

<!-- /only -->
### What happened

<!-- only: srl -->
**It looks healthy at first.** Read `show isis database detail` on `r4`. The LSPs `r1.00-00`, `r3.00-00` and `r4.00-00` all advertise `Protocols Supported: IPv4, IPv6`, an `IPv6 Interface Address` (TLV 232) and `IPv6 Reachability` (TLV 236). Only `r2.00-00` lists `IPv4` alone. Yet `show network-instance default route-table ipv6-unicast summary` on `r1` has no `2001:db8:2::/64` at all. So `h1`'s `ping -6 2001:db8:2::10` fails, while IPv4 `ping 192.168.2.10` keeps working over `r2`. You've reproduced the single-topology blackhole that motivated RFC 5120.
<!-- /only -->
<!-- only: frr -->
**It looks healthy at first.** Read `show isis database detail` on `r4`. The LSPs `r1.00-00`, `r3.00-00` and `r4.00-00` all advertise `Protocols Supported: IPv4, IPv6`, an `IPv6 Interface Address` (TLV 232) and `IPv6 Reachability` (TLV 236). So does `r2.00-00`, because of its loopback. Yet `h1`'s `ping -6 2001:db8:2::10` fails, while IPv4 `ping 192.168.2.10` keeps working over `r2`. You've reproduced the congruence failure that motivated RFC 5120.
<!-- /only -->

<!-- only: srl -->
**Why `r1` drops the route.** Walk through what `r1`'s SPF computes in this diamond:
<!-- /only -->
<!-- only: frr -->
**The request got through.** `r1` sent it to `r3`, its only IPv6 neighbor, and `r3` and `r4` forwarded it to `h2`. The reply didn't make it back.
<!-- /only -->

<!-- only: srl -->
1. `r1` runs one SPF over TLV 22. It finds `r1 → r2 → r4` (`10 + 10 = 20`) beats `r1 → r3 → r4` (`50 + 10 = 60`).
2. `r1` hangs both of `r4`'s IPv4 prefixes (TLV 135) and its IPv6 prefixes (TLV 236, `2001:db8:2::/64`) on vertex `r4` in that single tree.
3. To install `2001:db8:2::/64`, `r1` needs an IPv6 next hop toward `r2` on `ethernet-1/1.0`. But `r2` is IPv4-only and sends no TLV 232 (`fe80::`) in its Hello. With no valid IPv6 next hop, `r1` drops `2001:db8:2::/64` completely.
<!-- /only -->
<!-- only: frr -->
**FRR prunes, but only by router.** FRR's IPv6 SPF leaves out routers that don't list IPv6 in TLV 129. This lab's `r2` is half-upgraded: its loopback runs IPv6 in IS-IS, so it lists `0x8e` and stays in FRR's IPv6 tree. None of its links can carry IPv6, though. Each router then picks whatever IPv6 next hop it can.
<!-- /only -->

<!-- only: srl -->
Step through those three SPF steps on `r1`:
<!-- /only -->
<!-- only: frr -->
**The reply loops.** `r3` computes its single tree over TLV 22. Its shortest way to `r1` is `r3 → r4 → r2 → r1` (`10 + 10 + 10 = 30`, against `50` direct). So it sends `2001:db8:1::/64` toward `r4`, at metric `40`. `r4` can't use its IPv4-only link to `r2`, so it sends the same prefix back to `r3`.
<!-- /only -->

<!-- only: srl -->
```show
title: r1's one SPF tree, applied to both families
text: The table is what r1 installs for h2's subnets.
simplifies: The SPF run is shown as its result; costs are to r4 only.
start:
  ports: {r2:eth1: {text: IPv4 only, tone: warn}, r2:eth2: {text: IPv4 only, tone: warn}}
tables:
  "r1's routes toward h2":
    columns: [prefix, tree branch, installed]
    rows:
      - [192.168.2.0/24, "-", "-"]
      - [2001:db8:2::/64, "-", "-"]
simulate:
  - caption: One SPF over TLV 22. Through r2 costs 10 + 10 = 20; through r3 costs 50 + 10 = 60. The tree reaches r4 through r2.
    tables: {"r1's routes toward h2": {set: [[192.168.2.0/24, "r4 via r2", "-"], [2001:db8:2::/64, "r4 via r2", "-"]]}}
  - caption: Both of r4's prefixes hang off vertex r4 in that single tree. For IPv4 the next hop on e1-1 is r2's IPv4 address, so 192.168.2.0/24 is installed.
    tables: {"r1's routes toward h2": {set: [[192.168.2.0/24, "r4 via r2", "yes, via r2"]]}}
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: For IPv6 r1 needs a link-local next hop on e1-1, but r2 never sent one. SR Linux follows RFC 5308 strictly and drops the route rather than look for another branch.
    tables: {"r1's routes toward h2": {set: [[2001:db8:2::/64, "r4 via r2", "no: blackhole"]]}}
    send: [{path: [h1, r1, r2], label: "dst 2001:db8:2::10", color: "#c92a2a", drop: "no IPv6 route"}]
```
<!-- /only -->
<!-- only: frr -->
The reply bounces between `r3` and `r4` until its hop limit runs out. That's what the capture shows: the same echo reply goes in and out of `r4`'s eth2 again and again.
<!-- /only -->

<!-- only: srl -->
Now step through the two pings from `h1`, IPv4 and then IPv6:
<!-- /only -->
<!-- only: frr -->
Step through what FRR's choices add up to for one IPv6 ping from `h1`:
<!-- /only -->

<!-- only: srl -->
```show
title: Single-topology RFC 5308 IPv6 blackhole at r1
text: Under single-topology SPF, r1's winning path to r4 crosses IPv4-only r2 (cost 20 < 60), so IPv6 to h2 fails while IPv4 succeeds.
simulate:
  - caption: "In single topology, IPv4 and IPv6 share one SPF over the TLV 22 links. For r1, r1 → r2 → r4 costs 20 and r1 → r3 → r4 costs 60, so r2 wins. h1's IPv4 ping crosses r2 and works."
    send:
      - {path: [h1, r1, r2, r4, h2], label: "IPv4 ok via r2 (cost 30)", color: "#2b8a3e", pdu: {proto: ICMP Echo request, Dst address: 192.168.2.10}}
  - caption: "The same tree says IPv6 must go via r2 too. But r2 runs IPv4 only: its Hellos carry no link-local address (TLV 232), so r1 has no IPv6 next hop toward it. SR Linux r1 drops 2001:db8:2::/64 from its table. h1's IPv6 ping arrives at r1 anyway."
    send:
      - {path: [h1, r1], label: "IPv6 to 2001:db8:2::10", color: "#e8590c", pdu: {proto: ICMPv6 Echo request, Dst address: "2001:db8:2::10"}}
  - caption: "r1 has no route, so it answers h1 with an Internet Control Message Protocol for IPv6 (ICMPv6) error instead. The south path through r3 is dual-stack all the way, but the shared SPF never picks it."
    send:
      - {from: r1, to: h1, label: "ICMPv6 No Route (blackhole!)", color: "#c92a2a", pdu: {proto: ICMPv6 Dest Unreachable, Code: 0 (no route), Dst address: h1}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: FRR's single topology turns the reply into a loop
text: h1 pings 2001:db8:2::10 after Task 1. The table is each router's IPv6 next hop for h1's subnet.
simplifies: One echo request and its reply; the loop is drawn as two bounces, though it continues until the hop limit runs out.
tables:
  "IPv6 next hop for 2001:db8:1::/64":
    columns: [router, single-tree path to r1, next hop it can use]
    rows:
      - [r4, "-", "-"]
      - [r3, "-", "-"]
simulate:
  - caption: r1's only IPv6 neighbor is r3, so the echo request with destination address 2001:db8:2::10 goes south, and r3 and r4 deliver it to h2.
    send: [{path: [h1, r1, r3, r4, h2], label: "echo request", color: "#e8590c"}]
  - caption: h2 replies with destination address 2001:db8:1::10. r4's tree reaches r1 through r2 (10 + 10 = 20), but r4–r2 is IPv4 only, so r4 uses the IPv6 next hop it has, r3.
    tables: {"IPv6 next hop for 2001:db8:1::/64": {set: [[r4, "via r2 (20)", "r3"]]}}
    send: [{path: [h2, r4, r3], label: "echo reply", color: "#c2255c"}]
  - caption: r3's own tree reaches r1 through r4 and r2 (10 + 10 + 10 = 30, against 50 direct), and r2 stays in FRR's IPv6 tree because it lists 0x8e. So r3 sends the reply back to r4.
    tables: {"IPv6 next hop for 2001:db8:1::/64": {set: [[r3, "via r4, r2 (30)", "r4"]]}}
    send: [{from: r3, to: r4, label: "echo reply (loop)", color: "#c92a2a"}]
  - caption: r4 sends it to r3 again, and so on, until the hop limit runs out. The capture on r4 shows the same echo reply in and out of eth2 again and again.
    send: [{from: r4, to: r3, label: "echo reply (loop)", color: "#c92a2a", drop: "hop limit exceeded"}]
```
<!-- /only -->

<!-- only: srl -->
### The other direction: FRR on `r4`
<!-- /only -->
<!-- only: frr -->
Now step through both families side by side, as your pings saw them:
<!-- /only -->

<!-- only: srl -->
Look at `show ipv6 route isis` on `r4`. It does have a route to `h1`'s subnet `2001:db8:1::/64`, south via `r3` (metric `70`). FRR 10.4 prunes routers that don't list NLPID `0x8e` (here `r2`) from its IPv6 SPF, even in single-topology mode. SR Linux 25.10 uses the one shared tree as computed and blackholes the route. So in a mixed-vendor network, single topology breaks in one direction only. Unless every router and link is dual-stack, you need Multi-Topology IS-IS (RFC 5120).
<!-- /only -->
<!-- only: frr -->
```show
title: Single-topology RFC 5308 and a half-upgraded r2
text: IPv4 crosses r2 happily. IPv6 reaches h2 via r3, but h2's reply to 2001:db8:1::/64 bounces between r4 and r3, because each thinks the other is closer to r2's shortcut.
simulate:
  - caption: IPv4 works. The single SPF tree reaches r4 through r2 at 10 + 10 + 10 = 30, and every link on that path has IPv4, so h1's ping to 192.168.2.10 crosses r2.
    send:
      - {path: [h1, r1, r2, r4, h2], label: "IPv4 ok via r2 (cost 30)", color: "#2b8a3e", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}}
  - caption: The IPv6 echo request goes south. r1's only IPv6 neighbor is r3, so r1 uses it, and r3 and r4 deliver the request to h2.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "IPv6 request via r3", color: "#e8590c", pdu: {proto: ICMPv6 Echo Request, Source IP: "2001:db8:1::10", Destination IP: "2001:db8:2::10"}}
  - caption: The reply with destination address 2001:db8:1::10 goes wrong. r4's tree says go via r2, but r4–r2 has no IPv6, so r4 hands it to r3. r3's tree says go via r4 and r2 (30, against 50 direct), so r3 hands it back. It bounces until the hop limit runs out.
    send:
      - {path: [h2, r4, r3, r4, r3], label: "IPv6 reply loops", color: "#c92a2a", drop: "hop limit exceeded", pdu: {proto: ICMPv6 Echo Reply, Source IP: "2001:db8:2::10", Destination IP: "2001:db8:1::10"}}
```
<!-- /only -->

<!-- only: srl -->
Step through a ping from `h2` to see the two vendors disagree on one flow:
<!-- /only -->
<!-- only: frr -->
### What if `r2` didn't speak IPv6 at all?
<!-- /only -->

<!-- only: srl -->
```show
title: One direction works, the other doesn't
text: h2 pings h1 over IPv6 after Task 1.
simplifies: One echo request and its reply; ICMPv6 errors are not drawn.
tables:
  "IPv6 routes":
    columns: [router, prefix, via]
    rows:
      - [r4 (FRR), 2001:db8:1::/64, "r3 (r2 pruned)"]
      - [r1 (SR Linux), 2001:db8:2::/64, "none"]
simulate:
  - caption: r4 is FRR. It removed r2 from its IPv6 SPF because r2 doesn't list 0x8e, so it has a route to h1's subnet through r3. The echo request with destination address 2001:db8:1::10 reaches h1.
    send: [{path: [h2, r4, r3, r1, h1], label: "echo request", color: "#e8590c"}]
  - caption: h1 answers with destination address 2001:db8:2::10. r1 is SR Linux and has no route for it, so the reply dies at r1. The request arrived; the reply never leaves r1.
    send: [{path: [h1, r1, r3], label: "echo reply", color: "#c92a2a", drop: "no IPv6 route on r1"}]
```
<!-- /only -->
<!-- only: frr -->
**Predict:** take the IPv6 off `r2`'s loopback in IS-IS, so `r2` announces only IPv4. Does IPv6 get better or worse?

```on:r2
configure terminal
interface lo
 no ipv6 router isis core
end
```

```bash on:h1
ping -6 -c 2 -W 1 2001:db8:2::10
```

After about 20 seconds the ping works. FRR leaves a router whose TLV 129 lacks IPv6 out of its IPv6 SPF, so `r3` and `r4` now compute IPv6 paths that avoid `r2` entirely. That is FRR being kind; RFC 5308 doesn't promise it, and a stricter router would blackhole the prefixes behind `r2` instead. Either way the design depends on every router's IPv6 state matching its links.

Step through why removing IPv6 from `r2` entirely helps on FRR:

```show
title: r2 leaves FRR's IPv6 tree
text: r2's loopback stops running IPv6 in IS-IS, so r2 announces only IPv4 in TLV 129.
simplifies: LSP floods and SPF runs squeezed into one step each.
tables:
  "IPv6 next hop for 2001:db8:1::/64":
    columns: [router, next hop]
    rows:
      - [r4, r3]
      - [r3, "r4 (loop)"]
simulate:
  - caption: r2 floods a new LSP whose TLV 129 lists only IPv4.
    send:
      - {from: r2, to: r4, label: "LSP r2: 129 cc only", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, Protocols: IPv4 (0xcc)}, new: [Protocols]}
      - {from: r2, to: r1, label: "LSP r2: 129 cc only", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, Protocols: IPv4 (0xcc)}, new: [Protocols]}
  - caption: FRR's IPv6 SPF leaves out routers that don't list IPv6, so r3's IPv6 tree now reaches r1 directly at 50. The loop is gone.
    tables: {"IPv6 next hop for 2001:db8:1::/64": {set: [[r3, "r1 (direct, 50)"]]}}
  - caption: The reply now goes r4, r3, r1, h1, and the ping works. RFC 5308 doesn't promise this pruning; a stricter router would blackhole instead.
    send: [{path: [h2, r4, r3, r1, h1], label: "echo reply", color: "#c2255c"}]
```

Put `r2` back as it was, for the next lab:

```on:r2
configure terminal
interface lo
 ipv6 router isis core
end
```
<!-- /only -->

### Why not just raise the metric?

**Predict.** Suppose you raised the IPv4 metric on `r1–r2` above `50`, so both IPv4 and IPv6 crossed `r3`. IPv6 would work. Why is that unacceptable during a phased carrier IPv6 rollout?

Because IPv4 follows the same tree. Raising the metric yanks production IPv4 traffic off its primary north path, just to keep IPv6 alive. In single topology the two families can't be steered apart. That is why phased IPv6 rollouts need Multi-Topology IS-IS, the next lab.

Step through that workaround to see what it costs:

<!-- only: srl -->
```show
title: The metric workaround moves both families
text: Suppose r1–r2 were raised from 10 to 60 on both ends.
simplifies: A what-if; LSP floods and SPF are squeezed into the first step.
simulate:
  - caption: With r1–r2 at 60, the north path costs 70 against 60 south, so the single SPF tree now reaches r4 through r3.
    ports: {r1:e1-1: {text: "60", tone: warn}, r2:eth1: {text: "60", tone: warn}}
  - caption: IPv6 now finds a next hop on the r3 branch, so it works.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 2001:db8:2::10", color: "#2b8a3e"}]
  - caption: But IPv4 follows the same tree, so production IPv4 traffic also leaves the primary north path it was built for. You'd be moving every customer's traffic to fix a rollout gap.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#c92a2a"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: The metric workaround moves both families
text: Suppose r1–r2 were raised from 10 to 60 on both ends.
simplifies: A what-if; LSP floods and SPF are squeezed into the first step.
simulate:
  - caption: With r1–r2 at 60, the north path costs 70 against 60 south, so the single SPF tree now reaches r4 through r3.
    ports: {r1:eth1: {text: "60", tone: warn}, r2:eth1: {text: "60", tone: warn}}
  - caption: IPv6 now finds a next hop on the r3 branch, so it works.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 2001:db8:2::10", color: "#2b8a3e"}]
  - caption: But IPv4 follows the same tree, so production IPv4 traffic also leaves the primary north path it was built for. You'd be moving every customer's traffic to fix a rollout gap.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#c92a2a"}]
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: why one tree can't fall back, and why pruning by NLPID isn't a cure</summary>

**Next hops are inherited.** In Dijkstra's SPF a router doesn't pick a next hop per destination; each
vertex inherits the first hop of the path that reached it. Every router and prefix behind `r2` in
`r1`'s tree inherits "next hop `r2`". Once that first hop has no IPv6 address, every IPv6 prefix in
that branch loses its next hop at once. There is no second-best path to fall back on, because SPF
kept only the best one.

**What pruning does, and doesn't, fix.** Some implementations (FRR among them, as this lab shows)
drop routers that don't list NLPID `0x8e` in TLV 129 before running the IPv6 part of SPF. In effect
they compute a second tree without the IPv4-only routers, which is Multi-Topology by another name,
without any signal on the wire. Two gaps remain:

- **It is per router, not per link.** NLPID says what a *router* supports. A dual-stack router with
  one IPv4-only interface still lists `0x8e`, so a pruning router keeps the IPv4-only link in its IPv6
  tree and blackholes traffic over it. Only per-link information (Multi-Topology's TLV 222, sent only
  where both ends run IPv6) catches that.
- **Every router must agree.** Hop-by-hop forwarding works only if every router along the path
<!-- only: srl -->
  computes compatible trees. One router that prunes and one that doesn't produce the one-way failure
  this lab shows.
<!-- /only -->
<!-- only: frr -->
  computes compatible trees. One router that prunes and one that doesn't produce a one-way failure (the SR Linux version of this lab shows it); here every router is FRR, and the loop you saw comes from the first gap.
<!-- /only -->

**What operators do.** Either run IPv6 on every router and every link before turning it on in IS-IS
(true congruence), or use Multi-Topology from the start. 

</details>

<!-- only: srl -->
```quiz
question: "After Task 1, why does h1's `ping -6 2001:db8:2::10` fail while IPv4 to 192.168.2.10 works?"
choices:
  - text: "r1's single SPF tree reaches r4 through r2, which sent no IPv6 next hop, so SR Linux drops the IPv6 route"
    correct: true
    why: "Single topology shares one tree between both families. The best branch has no IPv6 on it, and strict RFC 5308 doesn't look for another."
  - text: "r4 doesn't advertise 2001:db8:2::/64"
    why: "r4's LSP carries it in TLV 236, as the LSDB shows. The problem is on r1's side, at route install."
  - text: "The r1–r3 link has no IPv6 enabled"
    why: "r1–r3 is dual-stack. It just isn't on the shared tree's path to r4."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After Task 1, why does h1's ping -6 2001:db8:2::10 fail while IPv4 to 192.168.2.10 works?"
choices:
  - text: "The request reaches h2, but the reply loops between r4 and r3 until its hop limit runs out"
    correct: true
    why: "Each router's single tree points at r2 for r1's side, but r2 has no IPv6 links, so r4 falls back to r3 and r3 points back at r4."
  - text: "r4 doesn't advertise 2001:db8:2::/64"
    why: "r4's LSP carries it in TLV 236, and the request does reach h2. The failure is on the way back."
  - text: "r1 drops the request because it has no IPv6 route"
    why: "On FRR, r1 sends the request to r3, its only IPv6 neighbor. A strict implementation would blackhole at r1; FRR loops instead."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "h2 pings h1 over IPv6. Where does it fail?"
choices:
  - text: "The request reaches h1 through r3, but h1's reply is dropped at r1"
    correct: true
    why: "FRR on r4 prunes r2 from its IPv6 SPF and routes south; SR Linux on r1 has no route back to 2001:db8:2::/64."
  - text: "At r4: FRR follows the RFC strictly too"
    why: "FRR prunes routers without NLPID 0x8e from its IPv6 SPF, so r4 does have a route through r3."
  - text: "It succeeds, because the reply follows the request's path back"
    why: "Each router routes each packet on its own table. The reply needs a route on r1, which r1 doesn't have."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why does r2 stay in FRR's IPv6 SPF even though none of its links carry IPv6?"
choices:
  - text: "Its loopback runs IPv6 in IS-IS, so its TLV 129 lists 0x8e"
    correct: true
    why: "FRR prunes only routers that don't list IPv6 at all. Announcing IPv6 for the loopback is enough to stay in the tree."
  - text: "Single topology always includes every router for both families"
    why: "Strict RFC 5308 does, but FRR prunes routers without 0x8e, as the what-if with r2's loopback shows."
  - text: "r2's Hellos carry a link-local address in TLV 232"
    why: "r2's links have no IPv6, so its Hellos carry no TLV 232. That's why nobody can use r2 as an IPv6 next hop."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "What does raising the r1–r2 metric above 50 do in single-topology mode?"
choices:
  - text: "Moves both IPv4 and IPv6 onto the r3 path, because they share one SPF tree"
    correct: true
    why: "IPv6 is fixed, but only by dragging IPv4 off its primary path too; the two can't be steered apart."
  - text: "Moves only IPv6, leaving IPv4 on r2"
    why: "That needs separate IPv6 metrics, which only Multi-Topology provides."
  - text: "Nothing, since r2 has no IPv6"
    why: "The metric changes the one shared tree, so both families move."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "What does raising the r1–r2 metric above 50 do in single-topology mode?"
choices:
  - text: "Moves both IPv4 and IPv6 onto the r3 path, because they share one SPF tree"
    correct: true
    why: "IPv6 is fixed, but only by dragging IPv4 off its primary path too; the two can't be steered apart."
  - text: "Moves only IPv6, leaving IPv4 on r2"
    why: "That needs separate IPv6 metrics, which only Multi-Topology provides."
  - text: "Nothing, since r2's links have no IPv6"
    why: "The metric changes the one shared tree, so both families move."
```
<!-- /only -->

## Summary

- IS-IS doesn't run over IP, so it could add IPv6 with a protocol identifier and two new TLVs. The same process and
  the same LSP carry both families.
- TLV 129 lists the address families a router speaks. TLV 232 carries its IPv6 address, and TLV 236 its IPv6
  prefixes.
- In a Hello, TLV 232 holds the link-local address that the neighbor uses as its IPv6 next hop.
- In single topology, both families share one SPF tree built from TLV 22. It works only if every router and link on
  the IPv4 map can also carry IPv6.
<!-- only: srl -->
- You enabled IPv6 on r1, r3 and r4 and left r2 with IPv4 only. r1's tree reached r4 through r2, which gave it no
  IPv6 next hop, so SR Linux installed no route to h2's IPv6 subnet.
- FRR on r4 left r2 out of its IPv6 calculation and did have a route. So IPv6 worked in one direction only, while
  IPv4 kept working in both.
<!-- /only -->
<!-- only: frr -->
- You enabled IPv6 on r1, r3 and r4. h1's request reached h2, but the reply looped between r3 and r4 until its hop
  limit ran out.
- The loop came from r2. Its loopback runs IPv6, so FRR kept it in the IPv6 tree, although none of its links can
  carry IPv6.
- With IPv6 removed from r2's loopback, FRR left r2 out of the tree and the ping worked. RFC 5308 doesn't promise
  that.
<!-- /only -->
- Raising the metric on the link between r1 and r2 would fix IPv6 only by moving IPv4 as well.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Single topology | IPv4 and IPv6 sharing one SPF tree, as in RFC 5308 | Concepts for this lab |
| Congruent topologies | Every router and link on the IPv4 map can also forward IPv6 | Concepts for this lab |
| Protocols Supported (TLV 129) | The address families a router speaks, as one-byte identifiers | Concepts for this lab |
| Network Layer Protocol Identifier (NLPID) | The one-byte protocol number: 0xcc for IPv4, 0x8e for IPv6 | Concepts for this lab |
| IPv6 Interface Address (TLV 232) | A router's IPv6 address; in a Hello, the link-local address used as next hop | Concepts for this lab |
| IPv6 Reachability (TLV 236) | An attached IPv6 prefix and its 32-bit metric | Concepts for this lab |
| Extended IS Reachability (TLV 22) | The neighbor list from which the one shared tree is built | Concepts for this lab |
<!-- only: srl -->
| Blackhole | Traffic lost because a router on its way has no route or next hop for it | What happened |
<!-- /only -->
<!-- only: frr -->
| Blackhole | Traffic lost because a router on its way has no route or next hop for it | Concepts for this lab |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-ipv6-multi-topology-single-topology-blackhole
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-ipv6-multi-topology-single-topology-blackhole-frr
```
<!-- /only -->

Then continue with **Next lab ▶**.

## Security lens

<!-- only: srl -->
- Under single-topology RFC 5308, one preferred transit router that stops listing NLPID `0x8e` (IPv6), by mistake or by an attacker's hand, can silently blackhole IPv6 across the backbone. IPv4 keeps passing health checks the whole time.
<!-- /only -->
<!-- only: frr -->
- Under single-topology RFC 5308, one router that announces IPv6 (NLPID `0x8e`) without carrying it on its links, by mistake or on purpose, can break IPv6 across the backbone. IPv4 keeps passing health checks the whole time.
<!-- /only -->
- IPv6 next hops come from the link-local addresses in the TLV 232 of Hellos. A spoofed Hello on a shared segment can redirect IPv6 traffic without touching IPv4.
<!-- only: srl -->
- Notice it: `show isis database detail` on FRR shows a transit router missing `IPv6` under `Protocols Supported`. On SR Linux, `show network-instance default route-table ipv6-unicast summary` is missing the remote IPv6 prefixes.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show isis database detail` shows which routers list `IPv6` under `Protocols Supported`. Two neighbors whose `show ipv6 route` point at each other for the same prefix are a loop.
<!-- /only -->
- Stop it: migrate to Multi-Topology IS-IS (RFC 5120, next lab) and authenticate Hellos and LSPs (RFC 5304).

## Further consideration

1. In a greenfield core where every router and link runs IPv4 and IPv6 identically, when would you still choose single-topology (RFC 5308) over Multi-Topology IS-IS?
<!-- only: srl -->
2. Why did both SR Linux and FRR install link-local (`fe80::...`) IPv6 next hops from TLV 232 instead of the global `/127` addresses? What does that make harder when you read `traceroute -6`?
<!-- /only -->
<!-- only: frr -->
2. Why did FRR install link-local (`fe80::...`) IPv6 next hops from TLV 232 instead of the global `/127` addresses? What does that make harder when you read `traceroute -6`?
<!-- /only -->

## Reference

- [RFC 5308 §2–§5](https://www.rfc-editor.org/rfc/rfc5308.html#section-2): single-topology IPv6 IS-IS: TLV 236, TLV 232 and NLPID `0x8e` (§2–§4), and SPF preference (§5). RFC 5308 does not discuss mixed support; the congruent-topology problem is what Multi-Topology addresses ([RFC 5120, Abstract](https://www.rfc-editor.org/rfc/rfc5120.html)).
<!-- only: srl -->
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux `ipv6-unicast` configuration
<!-- /only -->
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR `ipv6 router isis`
- Ross Callon (Digital Equipment Corporation), ["Use of OSI IS-IS for Routing in TCP/IP and Dual Environments"](https://www.rfc-editor.org/rfc/rfc1195.html), RFC 1195, December 1990: areas had to be IP-only, OSI-only or dual, with one backbone (§1.3)
