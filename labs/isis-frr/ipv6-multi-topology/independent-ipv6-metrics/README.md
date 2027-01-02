# One link metric, two topologies (MT-ID 0 and MT-ID 2)

## Introduction

**Recap.** With Multi-Topology, Intermediate System to Intermediate System (IS-IS) keeps a separate
map for Internet Protocol version 6 (IPv6), next to the one for Internet Protocol version 4 (IPv4)
(`isis-reading-ipv6-multi-topology`). In `multi-topology-mt2` that took the router that couldn't
forward IPv6 off the IPv6 map, and both families worked again.

**The problem this lab is about.** A separate map raises a second question: can a link cost one thing
for IPv4 and another for IPv6? In single topology it couldn't, because both families read the same
neighbor entry with one metric. Request for Comments (RFC) 5120 gives the IPv6 topology its own
neighbor entry, with its own metric ([RFC 5120 §7.2](https://www.rfc-editor.org/rfc/rfc5120.html#section-7.2)).
Whether you can set the two separately depends on the router, and this lab finds out.

**Where this lab fits.** This is the last of three labs in the IPv6 and Multi-Topology series, on the
same diamond as `single-topology-blackhole` and `multi-topology-mt2`. The operations reading,
`isis-reading-operations-security`, comes next.

## Before you start

- `isis-reading-ipv6-multi-topology`: per-topology metrics in Multi-Topology Intermediate System to Intermediate System (IS-IS).
- `isis-ipv6-multi-topology-multi-topology-mt2-frr`: Multi-Topology IS-IS from Request for Comments (RFC) 5120, with Type-Length-Value (TLV) 229, TLV 222 and TLV 237.

## Scenario

Multi-Topology IS-IS now runs on `r1`, `r3` and `r4`. Internet Protocol version 4 (IPv4) crosses north via `r2`, and Internet Protocol version 6 (IPv6) crosses south via `r3`. But `r1–r3` carries metric `50`, so `r1`'s IPv6 cost to `2001:db8:2::/64` is a high `70`. The IPv6 team asks you to make the south link cheap. The IPv4 team wants IPv4 to stay on `r2`.

| Node | Interface (`r1–r3`) | Metric now | Metric after |
|------|---------------------|------------|--------------|
| `r1` | `eth2` | `50` | `10` |
| `r3` | `eth1` | `50` | `10` |

## Concepts for this lab

In the previous lab (`isis-ipv6-multi-topology-multi-topology-mt2-frr`), RFC 5120 split IPv4 (`MT-ID 0`) and IPv6 (`MT-ID 2`) into independent Shortest Path First (SPF) graphs, using TLV 222 and TLV 237. The reading lesson `isis-reading-ipv6-multi-topology` covers the background. This last lab asks whether that split also gives you **per-topology traffic engineering**, and what FRRouting (FRR) 10.4 lets you do with it.

**The plain idea.** In the last lab each family got its own map. The protocol also lets each map have its own prices, so a link could be cheap for IPv6 and expensive for IPv4. Whether you can set two prices depends on the router.

**What the protocol allows.** Under single-topology RFC 5308, IPv4 and IPv6 shared one TLV 22 metric per link. You could never prefer a link for IPv6 while keeping IPv4 off it. RFC 5120 §7.2 gives MT-ID 2 its own **TLV 222 (*MT Intermediate Systems*)** neighbor entry, with its own 24-bit metric. So the protocol *can* carry a different cost for IPv6 than for IPv4 on the same link.

Implementations that expose it (the vendor tabs below show two) let you set, say, IPv6 to `10` while IPv4 stays at `50`. Then only MT-ID 2 reruns SPF. `r1`'s IPv6 cost to `2001:db8:2::/64` would drop from `50 (r1→r3) + 10 (r3→r4) + 10 (r4's eth3) = 70` to `30`, while IPv4 stays pinned on `r2`.

**One extra field.** A TLV 222 entry is a TLV 22 neighbor entry with two bytes in front that name the topology (RFC 5120 §7.2): four reserved bits and a 12-bit MT-ID. After them, the neighbor's system ID and its 24-bit metric are laid out exactly as in TLV 22. So nothing in the format stops the two entries carrying different numbers. Here is `r1`'s entry for `r3` before Task 1:

```figure
type: header
title: r1's TLV 222 entry for r3 before Task 1, without sub-TLVs
note: "Layout from RFC 5120 §7.2."
fields:
  - {name: Type, bits: 8, value: 222, about: "MT Intermediate Systems"}
  - {name: Length, bits: 8, about: "Length of the value: 2 bytes of MT-ID, then 11 or more per neighbor"}
  - {name: R, bits: 4, value: 0, about: "Reserved bits, sent as 0"}
  - {name: MT-ID, bits: 12, value: 2, highlight: true, about: "Which topology: 2 is IPv6 unicast (RFC 5120 §7.5)"}
  - {name: Neighbor ID, bytes: 7, value: 0000.0000.0003.00, about: "r3's system ID plus the pseudonode byte (00 on a point-to-point link)"}
  - {name: Metric, bits: 24, value: 50, highlight: true, about: "The outbound cost for this topology"}
  - {name: Sub-TLV length, bits: 8, about: "Length of optional sub-TLVs that follow"}
```

TLV 22 has no MT-ID field: by definition it is MT-ID 0, the standard topology. RFC 5120 says a TLV 222 carrying MT-ID 0 must be ignored.

Step through what a separate IPv6 metric would do on a router that offers one. This is a "what if": FRR 10.4 doesn't offer it, as the next paragraph explains.

```show
title: Two metrics on one link, on a router that supports them
text: Suppose r1 and r3 could set r1–r3 to 10 for IPv6 only, keeping 50 for IPv4.
simplifies: A what-if; r1's view only, with LSP floods and SPF runs squeezed into one step each.
tables:
  "r1's routes toward h2":
    columns: [topology, prefix, path, cost]
    rows:
      - [MT-ID 0, 192.168.2.0/24, "via r2", "30"]
      - [MT-ID 2, "2001:db8:2::/64", "via r3", "70"]
simulate:
  - caption: r1 floods a new LSP. Its TLV 22 entry for r3 keeps 50, while its TLV 222 entry for r3, tagged MT-ID 2, drops to 10.
    send: [{from: r1, to: r3, label: "LSP r1: 22=50, 222=10", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, IS Reach: r3 50, MT IS Reach: r3 10 (MT 2)}, new: [MT IS Reach], tag: [IS Reach, MT IS Reach]}]
  - caption: Only the MT-ID 2 SPF sees a change. IPv6 to h2 now costs 10 + 10 + 10 = 30.
    tables: {"r1's routes toward h2": {set: [[MT-ID 2, "2001:db8:2::/64", "via r3", "30"]]}}
  - caption: MT-ID 0 still reads 50 on r1–r3, so IPv4 stays on r2 alone. Each family gets the path its team wanted.
    send:
      - {path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {path: [h1, r1, r3, r4, h2], label: "dst 2001:db8:2::10", color: "#2b8a3e", at: 0.4}
```

**What FRR 10.4 does.** FRR 10.4 has one circuit metric per interface (`isis metric`, per level). It writes the same number into both TLV 22 (MT-ID 0) and TLV 222 (MT-ID 2). The two topologies still run separate SPFs over separate graphs: `r2` is still absent from MT-ID 2.

**More than the metric is separate.** RFC 5120 says a router can be overloaded, cut off or attached in one topology and not in another. So each extra topology has its own overload and attached bits (the previous lab shows them in TLV 229), and the ones in the Link State Protocol Data Unit (LSP) header describe only the default topology. The RFC also says that routes should be leaked between levels only within the same topology ([RFC 5120 §4](https://www.rfc-editor.org/rfc/rfc5120.html#section-4)).

**Metrics are outbound only.** Just like IPv4 wide metrics (`isis-fundamentals-wide-metrics-steering-frr`), TLV 22 and TLV 222 carry the **outbound** cost only: the cost of leaving the router that advertises it. So you must update the metric on **both** `r1` (`eth2`) and `r3` (`eth1`) to keep forward and return costs the same. In `show isis database detail` on `r4`, you see TLV 22 (`Extended Reachability`) and TLV 222 (`MT Reachability ... ipv6-unicast`) side by side for the same neighbor. On FRR they always carry the same number.

## One metric, or one per topology?

Start by seeing FRR's single circuit metric in both topologies, in `r1`'s Link State Protocol Data Unit (LSP) as `r4` sees it:

```on:r4
show isis database detail r1.00-00
```

```text
  Extended Reachability: 0000.0000.0003.00 (Metric: 50)
  MT Reachability: 0000.0000.0003.00 (Metric: 50) ipv6-unicast
```

Two entries for the same neighbor, one per topology, with the same number in both.

```mermaid
flowchart LR
  r1["r1"] -->|"MT 0 and MT 2: m50"| r3["r3"]
  r1 -->|"MT 0: m10"| r2["r2 (IPv4 links)"]
  r2 -->|"MT 0: m10"| r4["r4"]
  r3 -->|"MT 0 and MT 2: m10"| r4
```

**Predict.** If you lower the `r1–r3` metric to `10` on both ends, what will `r1`'s IPv6 cost to `2001:db8:2::/64` be? The IPv4 north path costs `10 + 10 + 10 = 30` to `192.168.2.0/24`. What will the south path cost for IPv4, and what does `r1` do with two paths of equal cost?

**Task 1.** On **both** `r1` (`eth2`) and `r3` (`eth1`), set the IS-IS metric to `10`:

```on:r1
configure terminal
interface eth2
 isis metric 10
end
```

```on:r3
configure terminal
interface eth1
 isis metric 10
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet2
     isis ipv6 metric 10 level-2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-a1.html
eos:
  cmd: |
    interface Ethernet2
     isis ipv6 metric 10 level-2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Now read `r1.00-00` again from `r4`, then both routes on `r1`:

```on:r4
show isis database detail r1.00-00
```

```on:r1
show ip route 192.168.2.0/24
show ipv6 route 2001:db8:2::/64
```

```text
  Known via "isis", distance 115, metric 30, best
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1
  Known via "isis", distance 115, metric 30, best
  * fe80::a8c1:abff:fea5:74ca, via eth2, weight 1
```

In one run, `r1.00-00` as `r4` saw it afterwards:

```text
  Extended Reachability: 0000.0000.0002.00 (Metric: 10)
  Extended Reachability: 0000.0000.0003.00 (Metric: 10)
  MT Reachability: 0000.0000.0003.00 (Metric: 10) ipv6-unicast
  Extended IP Reachability: 10.0.2.0/31 (Metric: 10)
  MT IPv6 Reachability: 2001:db8:0:2::/127 (Metric: 10) ipv6-unicast
```

(Other prefixes cut.) The link's own subnets moved with it: `10.0.2.0/31` and `2001:db8:0:2::/127` are advertised at the link's metric, one per family.

### What happened

Both TLV 22 and TLV 222 for `r1–r3` now say `10`.

- **IPv6 (MT-ID 2).** The SPF run dropped `r1`'s IPv6 cost to `h2` from `70` to `30` (`10 + 10 + 10`), as the IPv6 team wanted. IPv6 has only the south path, so it uses it alone.
- **IPv4 (MT-ID 0).** That SPF saw the same change. The south path now also costs `30` for IPv4, tying the north path (`10 + 10 + 10 = 30`). So `r1` installed both as Equal-Cost Multi-Path (ECMP), and IPv4 splits across both paths. Half of IPv4's flows now cross `r3`, which the IPv4 team didn't want.

On a link both topologies share, one FRR metric change moves IPv4 and IPv6 together. Step through the same change, where one circuit metric feeds both entries:

```show
title: One FRR metric moves both topologies
text: Task 1 sets isis metric 10 on r1 eth2 and r3 eth1.
simplifies: LSP floods drawn once per router; r1's view only.
tables:
  "r1's routes toward h2":
    columns: [topology, prefix, path, cost]
    rows:
      - [MT-ID 0, 192.168.2.0/24, "via r2", "30"]
      - [MT-ID 2, "2001:db8:2::/64", "via r3", "70"]
simulate:
  - caption: r1 floods a new LSP. FRR writes the same 10 into both the TLV 22 and the TLV 222 entry for r3.
    send: [{from: r1, to: r3, label: "LSP r1: 22=10, 222=10", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, IS Reach: r3 10, MT IS Reach: r3 10 (MT 2)}, new: [IS Reach, MT IS Reach], tag: [IS Reach, MT IS Reach]}]
  - caption: MT-ID 2 drops to 30 via r3, as the IPv6 team wanted.
    tables: {"r1's routes toward h2": {set: [[MT-ID 2, "2001:db8:2::/64", "via r3", "30"]]}}
  - caption: MT-ID 0 sees the change too. South now costs 10 + 10 + 10 = 30, the same as north, so FRR installs both next hops and IPv4 flows are hashed across egress interfaces eth1 and eth2.
    tables: {"r1's routes toward h2": {set: [[MT-ID 0, 192.168.2.0/24, "via r2 and r3 (ECMP)", "30"]]}}
    send:
      - {path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c", at: 0.2}
      - {path: [h1, r1, r3, r4, h2], label: "dst 2001:db8:2::10", color: "#2b8a3e", at: 0.5}
```

Step through the one change as it floods, and what each topology does with it:

```show
title: One metric change on r1–r3 moves both topologies
text: After Task 1, r1 and r3 flood new LSPs with TLV 22 and TLV 222 both at 10. IPv6 (MT-ID 2) moves to cost 30 via r3; IPv4 (MT-ID 0) now ties at 30 and splits across r2 and r3.
start:
  ports:
    r1:eth2: {text: "50", tone: info}
    r3:eth1: {text: "50", tone: info}
simulate:
  - caption: Task 1 sets isis metric 10 on r1 eth2 and r3 eth1. FRR has one circuit metric, so r1's new LSP carries 10 in both its TLV 22 entry (MT 0) and its TLV 222 entry (MT 2) for r3. r3 floods its own new LSP on toward r4.
    ports:
      r1:eth2: {text: "10", tone: warn}
      r3:eth1: {text: "10", tone: warn}
    send:
      - {from: r1, to: r3, label: "L2 LSP: TLV 22=10, TLV 222=10", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, TLV 22 to r3: "10", TLV 222 to r3: "10 (MT 2)"}, new: [TLV 22 to r3, TLV 222 to r3]}
      - {from: r3, to: r4, label: "L2 LSP: TLV 22=10, TLV 222=10", color: "#2b8a3e", at: 0.8, pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, TLV 22 to r1: "10", TLV 222 to r1: "10 (MT 2)"}, new: [TLV 22 to r1, TLV 222 to r1]}
  - caption: The MT 0 SPF sees the change too. South now costs 10 + 10 + 10 = 30 for IPv4, the same as north through r2, so r1 installs both as ECMP and IPv4 flows split across r2 and r3.
    send:
      - {path: [h1, r1, r2, r4, h2], label: "IPv4 ECMP via r2 (m30)", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}}
      - {path: [h1, r1, r3, r4, h2], label: "IPv4 ECMP via r3 (m30)", color: "#e8590c", at: 0.3}
  - caption: The MT 2 SPF has only the south path, which drops from 70 to 30. IPv6 to 2001:db8:2::10 gets cheaper, which is what the IPv6 team wanted.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "IPv6 via r3 (cost 30)", color: "#2b8a3e", pdu: {proto: ICMPv6 Echo Request, Source IP: "2001:db8:1::10", Destination IP: "2001:db8:2::10"}}
```

With one circuit metric, you can only give the two topologies different paths through what each topology *contains*. Here, `r2` is in MT-ID 0 only. You can't do it through different costs on a shared link. Routers that implement separate per-topology metrics (the `isis ipv6 metric` command in the vendors tab above) could have set `10` for IPv6 and kept `50` for IPv4.

### Only one end lowered

Each end sets only its own outbound cost. Step through what happens if you change only `r1`'s end:

```show
title: Only r1's end lowered
text: A what-if, with r1 eth2 at 10 and r3 eth1 still at 50.
simplifies: IPv4 only; IPv6 has the south path alone, so it can't show the asymmetry in path, only in cost.
start:
  ports:
    r1:eth2: {text: "10", tone: warn}
    r3:eth1: "50"
tables:
  "IPv4 path costs":
    columns: [direction, north (r2), south (r3)]
    rows:
      - [r1 toward r4, "30", "30"]
      - [r4 toward r1, "30", "10 + 50 + 10 = 70"]
simulate:
  - caption: Forward traffic from h1 uses r1's own outbound metrics. North and south tie at 30, so it splits over both.
    send:
      - {path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c", at: 0.2}
  - caption: Return traffic toward h1 crosses r3's end of the link, which still says 50. r4 sees 70 south against 30 north and sends every reply through r2. Half the flows now return by a different path than they came.
    send: [{path: [h2, r4, r2, r1, h1], label: "dst 192.168.1.10", color: "#c2255c"}]
  - caption: Setting r3 eth1 to 10 as well, as Task 1 does, makes both directions agree. (In one run with only r1 changed, r1 had two next hops for 192.168.2.0/24 and r4 had one, via r2, for 192.168.1.0/24, both at metric 30.)
    ports: {r3:eth1: {text: "10", tone: ok}}
```

<details class="deeper"><summary>Going deeper: what per-topology metrics are used for, and what replaced them</summary>

**Uses RFC 5120 names.** Besides IPv6 (MT-ID 2), the RFC reserves topologies for in-band
management (MT-IDs 1 and 5) and for multicast (MT-IDs 3 and 4, §7.5).

A topology doesn't even have to
be used for forwarding: §8.3 gives the example of a multicast Reverse Path Forwarding (RPF) check,
where Protocol Independent Multicast (PIM) checks each multicast packet's source against a routing
table that can come from its own topology, following different links than unicast traffic. §8.2
adds a special topology for the next-hop addresses of external Border Gateway Protocol (eBGP)
routes. On FRR 10.4, with one metric per link, those topologies differ by which routers and links
they contain, as in this lab.

**The cost of two answers.** Two topologies mean two shortest-path trees to reason about: every
traceroute, capacity plan and failure drill has to be checked once per family.

**What replaced it for traffic engineering.** Flexible Algorithm (RFC 9350) lets one IS-IS process
compute extra trees, each with its own metric type (RFC 9350 §5.1: the normal Interior Gateway
Protocol (IGP) metric, the minimum unidirectional link delay, or the traffic-engineering default
metric) and its own link constraints, without a new topology per tree. FRR 10.4 has it
(`flex-algo` with `metric-type [igp|te|delay]` in its IS-IS documentation). Where Multi-Topology
splits the network by *address family*, Flexible Algorithm splits it by *intent* (for example
"lowest delay").

</details>

> **Think about it:** Suppose `r2` is later upgraded to dual-stack and joins MT-ID 2 with metric `10` on `r1–r2` and `r2–r4`. With `r1–r3` at `10` too, what happens to IPv6 traffic between `r1` and `r4`, and what happens to IPv4?

Here is that upgrade played out:

```show
title: r2 joins MT-ID 2 with metric 10
text: A what-if after Task 1, with r1–r3 at 10 and r2 now dual-stack in MT-ID 2.
simplifies: LSP floods and SPF runs squeezed into one step; r1's view only.
tables:
  "r1's routes toward h2":
    columns: [topology, paths, cost]
    rows:
      - [MT-ID 0, "r2 and r3 (ECMP)", "30"]
      - [MT-ID 2, "r3 only", "30"]
simulate:
  - caption: r2 now sends TLV 229 with MT 2 in its Hellos, so r1–r2 and r2–r4 join topology 2 at metric 10.
    send:
      - {from: r2, to: r1, label: "IIH: TLV 229 MT 0, 2", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Multi-Topology: "MT 0 IPv4, MT 2 IPv6"}, new: [Multi-Topology]}
      - {from: r2, to: r4, label: "IIH: TLV 229 MT 0, 2", color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Multi-Topology: "MT 0 IPv4, MT 2 IPv6"}, new: [Multi-Topology]}
  - caption: MT-ID 2 now has a north path at 10 + 10 + 10 = 30, tying the south path. IPv6 splits across both, like IPv4.
    tables: {"r1's routes toward h2": {set: [[MT-ID 2, "r2 and r3 (ECMP)", "30"]]}}
    send:
      - {path: [h1, r1, r2, r4, h2], label: "dst 2001:db8:2::10", color: "#2b8a3e"}
      - {path: [h1, r1, r3, r4, h2], label: "dst 2001:db8:2::10", color: "#2b8a3e", at: 0.2}
  - caption: IPv4 doesn't change at all; MT-ID 0 already had r2. With both topologies now containing the same routers and one shared metric per link, they compute the same paths, and Multi-Topology no longer separates anything.
```

```quiz
question: "After Task 1 on FRR 10.4, why does IPv4 traffic from h1 start crossing r3 as well as r2?"
choices:
  - text: "FRR wrote the new metric 10 into TLV 22 too, so the IPv4 south path now ties the north path at 30"
    correct: true
    why: "FRR has one circuit metric per interface. MT-ID 0 reran SPF, found two equal paths, and installed both."
  - text: "MT-ID 2 routes are copied into the IPv4 table"
    why: "The topologies stay separate; IPv4 routes come only from MT-ID 0's own SPF."
  - text: "r2 left MT-ID 0 when r1–r3 changed"
    why: "r2 is still in MT-ID 0 and still carries half the IPv4 flows."
```

```quiz
question: "What still separates IPv4 and IPv6 paths on FRR 10.4, given that both topologies share one metric per link?"
choices:
  - text: "Which routers and links each topology contains: r2 is in MT-ID 0 but not MT-ID 2"
    correct: true
    why: "A link only counts in topology 2 if both ends announce MT 2. Different membership gives different graphs, even with identical metrics."
  - text: "A separate IPv6 metric on each interface"
    why: "That is what FRR 10.4 lacks; it writes one number into both TLV 22 and TLV 222."
  - text: "Nothing: on FRR both topologies always compute the same paths"
    why: "Only if they contain the same routers. Today MT-ID 2 has no r2, so IPv6 can't use the north path."
```

```quiz
question: "Why must Task 1 change the metric on both r1 eth2 and r3 eth1?"
choices:
  - text: "Each end advertises only its own outbound cost, so changing one end changes only one direction"
    correct: true
    why: "With only r1 changed, h1's traffic would split over both paths while r4 would send every reply through r2."
  - text: "The adjacency goes down if the two ends disagree"
    why: "Metrics aren't checked between neighbors; mismatched metrics are allowed and only affect path choice."
  - text: "TLV 222 needs the same metric at both ends to join MT-ID 2"
    why: "Topology membership comes from TLV 229 in the Hellos, not from metrics."
```

## Summary

- Each topology has its own neighbor entry, so one link can carry two metrics: TLV 22 for IPv4 and TLV 222 for
  IPv6.
- A TLV 222 entry is a TLV 22 entry with two bytes in front that name the topology.
- RFC 5120 allows the two metrics to differ, and some routers let you set them apart. FRR 10.4 has one metric per
  interface and writes it into both TLVs.
- Metrics are outbound only in both topologies, so a change must be made at both ends to keep the two directions
  equal.
- Each topology also has its own overload and attached bits, and routes should be leaked between levels only within
  one topology.
- You lowered the metric to 10 on both ends of the link between r1 and r3. r1's IPv6 cost to h2 fell from 70 to 30.
- IPv4 saw the same change. Its south path now ties with the north path at 30, so r1 splits IPv4 traffic over both.
- On FRR, only the routers and links in each topology can give the two families different paths.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Per-topology metric | A link cost that counts in one topology only | Concepts for this lab |
| MT Intermediate Systems (TLV 222) | The neighbor entry of one topology, with its own 24-bit metric | Concepts for this lab |
| Extended IS Reachability (TLV 22) | The neighbor entry of MT-ID 0, the standard topology | Concepts for this lab |
| MT-ID | The 12-bit number that names a topology: 0 is standard, 2 is IPv6 unicast | Concepts for this lab |
| Outbound cost | The cost of leaving the router that advertises it | Concepts for this lab |
| Circuit metric | FRR's single metric per interface and level, written into both TLV 22 and TLV 222 | Concepts for this lab |
| Equal-Cost Multi-Path (ECMP) | Installing several next hops whose total cost is the same | What happened |
| Flexible Algorithm | Extra shortest-path trees within one topology, each with its own metric type and constraints | Only one end lowered |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-ipv6-multi-topology-independent-ipv6-metrics-frr
```

## Security lens

- Where a router supports per-topology metrics, a compromised router, or a forged Link State Protocol Data Unit (LSP), can lower only TLV 222 on a link. That silently diverts IPv6 flows onto an attacker-controlled path, while IPv4 monitoring shows no change at all.
- Notice it: `show isis database detail` shows `Extended Reachability` (TLV 22) and `MT Reachability` (TLV 222) for the same link. On FRR-originated LSPs they always match, so a mismatch means another router, or a forgery.
- Stop it: authenticate LSPs with RFC 5304 / RFC 5310 and alert on unexpected TLV 222 metric changes in telemetry.

## Further consideration

1. Running MT-ID 0 and MT-ID 2 doubles the number of SPF runs per topology change, and TLV 222 and TLV 237 make every LSP bigger. What operational benefits justify that extra Central Processing Unit (CPU) and Link-State Database (LSDB) cost in a dual-stack network?
2. If you lower the metric on `r1`'s end without also lowering it on `r3`'s, what happens to forward versus return paths, for IPv4 and for IPv6?

## Reference

- [RFC 5120 §7.2, §7.4, §7.5, §8.2, §8.3](https://www.rfc-editor.org/rfc/rfc5120.html#section-7.2): TLV 222 (MT Intermediate Systems) with its own per-topology metric field (§7.2), TLV 237 (MT IPv6 Reachability, §7.4), reserved MT-ID values (§7.5), and topologies for eBGP next hops and for multicast RPF checks (§8.2, §8.3, Going deeper fold); separate overload and attached bits, and leaking only within one topology (§4)
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis metric` (one circuit metric per level) and `show isis database detail`
- [RFC 9350 §5.1](https://www.rfc-editor.org/rfc/rfc9350.html#section-5.1): IGP Flexible Algorithm metric types (Going deeper fold)
- Live output from this lab (Dec 2026): `r1.00-00` after Task 1 as seen on `r4`, `r1`'s ECMP and IPv6 routes, and the one-end-only run (`r4`'s reply route via `r2` only)
