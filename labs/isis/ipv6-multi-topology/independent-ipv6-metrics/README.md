# Independent per-topology metrics (MT-ID 0 vs MT-ID 2)

## Before you start

- `isis-reading-ipv6-multi-topology`: independent per-topology metrics in Type-Length-Value (TLV) 222 vs TLV 22.
- `isis-ipv6-multi-topology-multi-topology-mt2`: Multi-Topology Intermediate System to Intermediate System (IS-IS) from Request for Comments (RFC) 5120, with TLV 229, TLV 222 and TLV 237.

## Scenario

Multi-Topology IS-IS now runs on `r1`, `r3` and `r4`. Internet Protocol version 4 (IPv4) crosses north via `r2`, and Internet Protocol version 6 (IPv6) crosses south via `r3`. But `r1–r3` still carries metric `50` in both Multi-Topology ID (MT-ID) 0 and MT-ID 2. That makes `r1`'s IPv6 cost to `2001:db8:2::/64` artificially high (`70`). In this lab you lower only the IPv6 metric on `r1–r3` to `10`, and keep IPv4 pinned on `r2`.

| Node | Platform | Interface (`r1–r3`) | MT-ID 0 (IPv4) metric | MT-ID 2 (IPv6) metric |
|------|----------|---------------------|-----------------------|-----------------------|
| `r1` | Nokia Service Router Linux (SR Linux) | `ethernet-1/2.0` | `50` (unchanged) | `50` → `10` |
| `r3` | SR Linux | `ethernet-1/1.0` | `50` (unchanged) | `50` → `10` |

## Concepts for this lab

In the previous lab (`isis-ipv6-multi-topology-multi-topology-mt2`), RFC 5120 split IPv4 (`MT-ID 0`) and IPv6 (`MT-ID 2`) into independent Shortest Path First (SPF) graphs, using TLV 222 and TLV 237. The reading lesson `isis-reading-ipv6-multi-topology` covers the background. This last lab uses that split for **per-topology traffic engineering**.

**The plain idea.** In the last lab each family got its own map. Each map can also have its own prices. You can make a link cheap for IPv6 and leave it expensive for IPv4.

**Why single topology couldn't.** Under single-topology RFC 5308, IPv4 and IPv6 shared one TLV 22 metric per link. You could never prefer a link for IPv6 while keeping IPv4 off it. RFC 5120 §7.2 gives MT-ID 2 its own **TLV 222 (*MT Intermediate Systems*)** neighbor entry, with its own 24-bit metric. SR Linux lets you set that metric, `ipv6-unicast-metric`, separately from the IPv4 `metric` on the same interface.

**One extra field.** A TLV 222 entry is a TLV 22 neighbor entry with two bytes in front that name the topology (RFC 5120 §7.2): four reserved bits and a 12-bit MT-ID. Everything after those two bytes is laid out exactly as in TLV 22: the neighbor's system ID and its 24-bit metric. So the same neighbor can appear in both TLVs with different metrics. Here is `r1`'s entry for `r3` after Task 1:

```figure
type: header
title: r1's TLV 222 entry for r3 after Task 1, without sub-TLVs
note: "Layout from RFC 5120 §7.2."
fields:
  - {name: Type, bits: 8, value: 222, about: "MT Intermediate Systems"}
  - {name: Length, bits: 8, about: "Length of the value: 2 bytes of MT-ID, then 11 or more per neighbor"}
  - {name: R, bits: 4, value: 0, about: "Reserved bits, sent as 0"}
  - {name: MT-ID, bits: 12, value: 2, highlight: true, about: "Which topology: 2 is IPv6 unicast (RFC 5120 §7.5)"}
  - {name: Neighbor ID, bytes: 7, value: 0000.0000.0003.00, about: "r3's system ID plus the pseudonode byte (00 on a point-to-point link)"}
  - {name: Metric, bits: 24, value: 10, highlight: true, about: "The outbound cost for this topology only"}
  - {name: Sub-TLV length, bits: 8, about: "Length of optional sub-TLVs that follow"}
```

TLV 22 has no MT-ID field: by definition it is MT-ID 0, the standard topology. RFC 5120 says a TLV 222 carrying MT-ID 0 must be ignored.

**The two knobs don't copy each other.** On SR Linux, `ipv6-unicast-metric` has its own default of `10`. It does not copy whatever you set in `metric`. That is why this series' starting configs set both knobs to `50` on `r1–r3`. Had they set only `metric 50`, IPv4 would see `50` while IPv6 would silently stay at `10`.

**More than the metric is separate.** RFC 5120 says a router can be overloaded, cut off or attached in one topology and not in another. So each extra topology has its own overload and attached bits (the previous lab shows them in TLV 229), and the ones in the Link State Protocol Data Unit (LSP) header describe only the default topology. The RFC also says that routes should be leaked between levels only within the same topology ([RFC 5120 §4](https://www.rfc-editor.org/rfc/rfc5120.html#section-4)).

**Metrics are outbound only.** Just like IPv4 wide metrics (`isis-fundamentals-wide-metrics-steering`), TLV 222 carries **outbound** cost only: the cost of leaving the router that advertises it. So you must set `ipv6-unicast-metric` on **both** `r1` (`ethernet-1/2.0`) and `r3` (`ethernet-1/1.0`) to keep the IPv6 cost the same in both directions.

## Decoupling IPv4 and IPv6 traffic engineering

```mermaid
flowchart LR
  r1["r1"] -->|"MT 0 (IPv4): m50<br/>MT 2 (IPv6): m10"| r3["r3"]
  r1 -->|"MT 0 (IPv4): m10"| r2["r2 (IPv4-only)"]
  r2 -->|"MT 0: m10"| r4["r4"]
  r3 -->|"MT 0 & MT 2: m10"| r4
```

<details class="deeper"><summary>Going deeper: SR Linux vs FRR per-topology metric support</summary>

SR Linux 25.10 exposes `interface <if> level 2 ipv6-unicast-metric <N>` independently of the IPv4 `metric`, so one link can advertise different costs in TLV 22 and TLV 222. FRRouting (FRR) 10.4 shares one circuit `isis metric` across both MT-ID 0 and MT-ID 2.

</details>

**Predict.** Before you set `ipv6-unicast-metric 10` on both ends of `r1–r3`, decide what you expect:

- What metric will `r1.00-00` show for `r3` in TLV 22, and what in TLV 222?
- What will `r1`'s new IPv6 total metric to `2001:db8:2::/64` be?
- Will `r1`'s IPv4 next hop change?

**Task 1.** On **both** `r1` (`ethernet-1/2.0`) and `r3` (`ethernet-1/1.0`), set the Level 2 IPv6 unicast metric to `10` while keeping the IPv4 metric at `50`:

```on:r1
enter candidate
set / network-instance default protocols isis instance core interface ethernet-1/2.0 level 2 ipv6-unicast-metric 10
commit now
```

```on:r3
enter candidate
set / network-instance default protocols isis instance core interface ethernet-1/1.0 level 2 ipv6-unicast-metric 10
commit now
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

Now read `r1.00-00` in `r4`'s Link-State Database (LSDB), and check both the IPv4 and the IPv6 route on `r1`:

```on:r4
show isis database detail
```

```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
show network-instance default route-table ipv6-unicast prefix 2001:db8:2::/64
```

Look at `r1.00-00` in `show isis database detail` on `r4`:

```text
  Extended Reachability: 0000.0000.0003.00 (Metric: 50)
  MT Reachability: 0000.0000.0003.00 (Metric: 10) ipv6-unicast
```

On `r1`, `2001:db8:2::/64` now shows metric `30` (`10 + 10 + 10`) via `ethernet-1/2.0`, while `192.168.2.0/24` stays untouched at metric `30` via `10.0.1.1` (`r2`). Before Task 1 the IPv6 route read `70`.

The whole of `r1.00-00`'s neighbor and prefix list, as `r4` saw it after Task 1 in one run, shows which lines moved:

```text
  Extended Reachability: 0000.0000.0003.00 (Metric: 50)
  Extended Reachability: 0000.0000.0002.00 (Metric: 10)
  MT Reachability: 0000.0000.0003.00 (Metric: 10) ipv6-unicast
  Extended IP Reachability: 10.0.1.0/31 (Metric: 10)
  Extended IP Reachability: 192.168.1.0/24 (Metric: 10)
  Extended IP Reachability: 10.0.2.0/31 (Metric: 50)
  Extended IP Reachability: 10.255.0.1/32 (Metric: 0)
  MT IPv6 Reachability: 2001:db8:0:2::/127 (Metric: 10) ipv6-unicast
  MT IPv6 Reachability: 2001:db8:1::/64 (Metric: 10) ipv6-unicast
  MT IPv6 Reachability: 2001:db8:ffff::1/128 (Metric: 0) ipv6-unicast
```

Two lines changed from `50` to `10`: the TLV 222 neighbor entry for `r3`, and the TLV 237 entry for the link's own IPv6 subnet, `2001:db8:0:2::/127`. The IPv4 subnet of the same link, `10.0.2.0/31` in TLV 135, still says `50`: a link's subnet is advertised at that link's metric, per family.

`show isis topology` on `r4` (FRR) prints the two SPF results one after the other. In that run they disagreed about how to reach `r1`, as they should:

```text
IS-IS paths to level-2 routers that speak IP
 r1              TE-IS        20      r2        eth1       r2(4)
IS-IS paths to level-2 routers that speak IPv6
 r1                    TE-IS         20      r3        eth2       r3(4)
```

### What happened

Changing `ipv6-unicast-metric` changed only `r1`'s and `r3`'s TLV 222 (`MT Reachability`) and TLV 237 entries. The MT-ID 2 SPF reran and dropped `r1`'s IPv6 cost to `h2` from `70` to `30`. MT-ID 0's TLV 22 kept `r1–r3` at `50`, so IPv4 wasn't disturbed. Here is the cost math:

- **Before Task 1:** `r1.00-00` advertises `r3` at `Metric: 50` in **both** TLV 22 (MT-ID 0) and TLV 222 (MT-ID 2). `r1` reaches `2001:db8:2::/64` at `50 (r1→r3) + 10 (r3→r4) + 10 (r4 eth3) = 70`. IPv4 crosses `r2` at `10 + 10 + 10 = 30`.
- **After Task 1** (`ipv6-unicast-metric 10` on both ends): `r1.00-00` keeps `Extended Reachability: 0000.0000.0003.00 (Metric: 50)` in TLV 22. Its TLV 222 now reads `MT Reachability: 0000.0000.0003.00 (Metric: 10) ipv6-unicast`. Only the MT-ID 2 tree changes: `r1`'s IPv6 cost drops to `10 + 10 + 10 = 30`, and IPv4 stays on `r2`.

So on `r4` you see TLV 22 (`Metric: 50`) and TLV 222 (`Metric: 10`) side by side for the same neighbor. On `r1`, IPv4 stays on `10.0.1.1` (`r2`, metric `30`) while IPv6 drops from `70` to `30` via `ethernet-1/2.0`, and the IPv6 cost is `30` in both directions. This decoupled control lets operators steer IPv4 and IPv6 along separate paths, even on shared dual-stack links.

Step through the before and after. Each chip on `r1–r3` shows that end's two metrics:

```show
title: One link, two metrics
text: r1–r3 starts at 50 for both families; Task 1 lowers only the IPv6 metric.
simplifies: LSP floods drawn once; SPF runs shown as the route table.
start:
  ports:
    r1:e1-2: "v4 50 · v6 50"
    r3:e1-1: "v4 50 · v6 50"
tables:
  "r1's routes to h2":
    columns: [prefix, topology, via, cost]
    rows:
      - [192.168.2.0/24, MT-ID 0, r2, "10 + 10 + 10 = 30"]
      - [2001:db8:2::/64, MT-ID 2, r3, "50 + 10 + 10 = 70"]
simulate:
  - caption: Task 1 sets ipv6-unicast-metric 10 on both ends. r1 and r3 flood new LSPs; TLV 22 still says 50, TLV 222 now says 10.
    ports: {r1:e1-2: {text: "v4 50 · v6 10", tone: ok}, r3:e1-1: {text: "v4 50 · v6 10", tone: ok}}
    send:
      - {from: r1, to: r3, label: "LSP: TLV 22=50, 222=10", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r1.00-00", "IS Reach": "metric 50", "MT IS Reach": "metric 10 (MT 2)"}}
      - {from: r3, to: r4, label: "LSP: TLV 22=50, 222=10", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IS Reach": "metric 50", "MT IS Reach": "metric 10 (MT 2)"}}
  - caption: Only the MT-ID 2 result changes. r1's IPv6 cost to h2's subnet drops to 10 + 10 + 10 = 30, still through r3.
    tables: {"r1's routes to h2": {set: [[2001:db8:2::/64, MT-ID 2, r3, "10 + 10 + 10 = 30"]]}}
  - caption: The MT-ID 0 graph still sees r1–r3 at 50, so IPv4 stays on r2. Each family now has its own cost on the same cable.
    send:
      - {path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}
      - {path: [h1, r1, r3, r4, h2], label: "dst 2001:db8:2::10", color: "#2b8a3e", at: 0.4}
```

Step through the change as it floods, and what each topology does with it:

```show
title: Independent MT-ID 2 metric update on r1–r3
text: Lowering ipv6-unicast-metric to 10 updates only TLV 222 (MT-ID 2), cutting IPv6 cost to 30 while IPv4 stays on r2 (TLV 22 still 50).
simulate:
  - caption: "r1 and r3 each re-originate their LSP. For the r1–r3 link, TLV 22 (the IPv4 topology) still says 50, while TLV 222 for MT-ID 2 now says 10. The new LSPs flood to every router."
    send:
      - {from: r1, to: r3, label: "L2 LSP: TLV 22=50, TLV 222=10", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r1.00-00", "IS Reach": "metric 50", "MT IS Reach": "metric 10 (MT 2)"}, new: ["MT IS Reach"], tag: ["IS Reach", "MT IS Reach"]}
      - {from: r3, to: r4, label: "L2 LSP: TLV 22=50, TLV 222=10", color: "#2b8a3e", at: 0.6, pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IS Reach": "metric 50", "MT IS Reach": "metric 10 (MT 2)"}, new: ["MT IS Reach"], tag: ["IS Reach", "MT IS Reach"]}
  - caption: "The MT-ID 0 SPF sees exactly the same IPv4 metrics as before, so IPv4 stays on the short path via r2 at 30. Nothing moves."
    send:
      - {path: [h1, r1, r2, r4, h2], label: "IPv4 unchanged via r2 (m30)", color: "#e8590c", pdu: {proto: ICMP Echo request, Dst address: 192.168.2.10}}
  - caption: "The MT-ID 2 SPF now prices the south path at 10 + 10 + 10 = 30 instead of 70. IPv6 still goes via r3, its only path, but at less than half the cost. One link carries two independent metrics."
    send:
      - {path: [h1, r1, r3, r4, h2], label: "IPv6 via r3 (new cost 30)", color: "#2b8a3e", pdu: {proto: ICMPv6 Echo request, Dst address: "2001:db8:2::10"}}
```

### Two ways to get the IPv6 metric wrong

Both traps come from the rules in the Concepts: the two knobs don't copy each other, and each end sets only its own outbound cost. Step through them:

```show
title: Two ways to get the IPv6 metric wrong
text: Two what-ifs on the r1–r3 link.
simplifies: Separate what-ifs; only the r1–r3 chips and the IPv6 costs are tracked.
tables:
  "IPv6 cost between r1 and r4 via r3":
    columns: [direction, cost]
    rows:
      - [r1 to r4, "-"]
      - [r4 to r1, "-"]
simulate:
  - caption: Trap one. Had the starting configs set only metric 50, IPv6 would have kept SR Linux's own default of 10 for ipv6-unicast-metric. The two knobs don't copy each other.
    ports: {r1:e1-2: {text: "v4 50 · v6 10?", tone: warn}, r3:e1-1: {text: "v4 50 · v6 10?", tone: warn}}
  - caption: Trap two. Suppose Task 1 were done on r1 only. r1's end says 10 and r3's end still says 50.
    ports: {r1:e1-2: {text: "v6 10", tone: ok}, r3:e1-1: {text: "v6 50", tone: warn}}
    tables: {"IPv6 cost between r1 and r4 via r3": {set: [[r1 to r4, "10 + 10 + 10 = 30"], [r4 to r1, "10 + 50 + prefix"]]}}
  - caption: Each direction uses the outbound metric of the router it leaves, so the two directions see different costs. Here r3 is IPv6's only path so the packets still flow, but with a second path the two directions could split.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "dst 2001:db8:2::10", color: "#2b8a3e"}
      - {path: [h2, r4, r3, r1, h1], label: "dst 2001:db8:1::10", color: "#c2255c", at: 0.6}
```

**What if only `metric` were set?** The first trap below is easy to try. Remove `r1`'s IPv6 metric on the link, leaving `metric 50`, and look at `r1.00-00` from `r4` again:

```on:r1
enter candidate
delete / network-instance default protocols isis instance core interface ethernet-1/2.0 level 2 ipv6-unicast-metric
commit now
```

In one run `r1`'s TLV 222 entry for `r3` read `Metric: 10`, SR Linux's default, while TLV 22 kept `50`. Put it back so the checks pass:

```on:r1
enter candidate
set / network-instance default protocols isis instance core interface ethernet-1/2.0 level 2 ipv6-unicast-metric 10
commit now
```

<details class="deeper"><summary>Going deeper: what per-topology metrics are used for, and what replaced them</summary>

**Uses RFC 5120 names.** Besides IPv6 (MT-ID 2), the RFC reserves topologies for in-band
management (MT-IDs 1 and 5) and for multicast (MT-IDs 3 and 4, §7.5).

A topology doesn't even have to
be used for forwarding: §8.3 gives the example of a multicast Reverse Path Forwarding (RPF) check,
where Protocol Independent Multicast (PIM) checks each multicast packet's source against a routing
table that can come from its own topology, following different links than unicast traffic. §8.2
adds a special topology for the next-hop addresses of external Border Gateway Protocol (eBGP)
routes.

**The cost of two answers.** Two metrics on one link means two shortest-path trees to reason about:
every traceroute, capacity plan and failure drill has to be checked once per family, as the two
`show isis topology` sections above show.

**What replaced it for traffic engineering.** Flexible Algorithm (RFC 9350) lets one IS-IS process
compute extra trees, each with its own metric type (RFC 9350 §5.1: the normal Interior Gateway
Protocol (IGP) metric, the minimum unidirectional link delay, or the traffic-engineering default
metric) and its own link constraints, without a new topology per tree. Where Multi-Topology splits
the network by *address family*, Flexible Algorithm splits it by *intent* (for example "lowest
delay").

</details>

> **Think about it:** Suppose `r2` is later upgraded to dual-stack and joins MT-ID 2 with default metric `10` on `r1–r2` and `r2–r4`. With `r1–r3` now at IPv6 metric `10` too, what happens to IPv6 traffic between `r1` and `r4`, and what happens to IPv4?

Here is that upgrade played out:

```show
title: r2 joins MT-ID 2
text: "A what-if after Task 1: r2 becomes dual-stack with IPv6 metric 10 on both its links."
simplifies: Equal-cost IPv6 paths drawn as two packets; whether a router installs both depends on its ECMP setting.
simulate:
  - caption: r2 starts announcing MT-ID 2 in TLV 229, and r1 and r4 add it to their TLV 222 lists. The IPv6 graph now has both halves of the diamond.
    send:
      - {from: r2, to: r1, label: "IIH: TLV 229 MT 0, 2", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s", "Multi-Topology": "MT 0 IPv4, MT 2 IPv6"}}
      - {from: r2, to: r4, label: "IIH: TLV 229 MT 0, 2", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s", "Multi-Topology": "MT 0 IPv4, MT 2 IPv6"}}
  - caption: For IPv6, r1–r2–r4 costs 10 + 10 = 20 and r1–r3–r4 costs 10 + 10 = 20, a tie. With Equal-Cost Multi-Path (ECMP), IPv6 spreads over both paths.
    send:
      - {path: [r1, r2, r4], label: IPv6, color: "#2b8a3e"}
      - {path: [r1, r3, r4], label: IPv6, color: "#2b8a3e"}
  - caption: The MT-ID 0 graph didn't change at all. r1–r3 is still 50 there, so IPv4 stays on r2 alone.
    send: [{path: [r1, r2, r4], label: IPv4, color: "#e8590c"}]
```

```quiz
question: "After Task 1, which of r1's routes changed?"
choices:
  - text: "Only the IPv6 route to 2001:db8:2::/64, from cost 70 to 30"
    correct: true
    why: "ipv6-unicast-metric changes only the TLV 222 entry, so only the MT-ID 2 SPF result moves. TLV 22 still says 50."
  - text: "Both routes, because they share the r1–r3 link"
    why: "Sharing a cable doesn't mean sharing a metric. Each topology reads its own TLV."
  - text: "Only the IPv4 route, which now crosses r3"
    why: "IPv4 uses TLV 22, still 50 on r1–r3, so north through r2 at 30 still wins."
```

```quiz
question: "If r2 joined MT-ID 2 with metric 10 on both its links, what would IPv4 do?"
choices:
  - text: "Nothing changes: the MT-ID 0 graph is untouched"
    correct: true
    why: "Joining MT-ID 2 adds IPv6 edges only. IPv4 still sees r1–r3 at 50 and keeps using r2."
  - text: "Split over r2 and r3, like IPv6"
    why: "IPv6 ties at 20 both ways, but IPv4 sees the r1–r3 link at 50, so there's no tie in MT-ID 0."
  - text: "Move to r3, because IPv6 now uses it"
    why: "The two topologies are computed separately; what IPv6 does never moves IPv4."
```

```quiz
question: "Why does Task 1 set ipv6-unicast-metric on both r1 and r3?"
choices:
  - text: "Each end advertises only its own outbound metric, so both must change for both directions"
    correct: true
    why: "TLV 222, like TLV 22, is one-way. Changing one end changes the cost only for traffic leaving that router."
  - text: "The adjacency drops if the two ends disagree"
    why: "Metrics never affect the adjacency; mismatched ends just give asymmetric costs."
  - text: "SR Linux requires matching metrics before it floods the LSP"
    why: "Each router floods its own LSP with whatever metric it has; nothing checks the far end's value."
```

## Summary

- Each topology has its own neighbor entry, so one link can carry two metrics: TLV 22 for IPv4 and TLV 222 for
  IPv6.
- A TLV 222 entry is a TLV 22 entry with two bytes in front that name the topology.
- Single topology had one metric per link, so no link could be cheap for IPv6 and expensive for IPv4.
- On SR Linux the IPv6 metric is a separate setting with its own default of 10. It doesn't copy the IPv4 metric.
- Metrics are outbound only in both topologies, so a change must be made at both ends to keep the two directions
  equal.
- Each topology also has its own overload and attached bits, and routes should be leaked between levels only within
  one topology.
- You lowered only the IPv6 metric on both ends of the link between r1 and r3. r1's IPv6 cost to h2 fell from 70 to
  30.
- IPv4 still saw 50 on that link and stayed on the path through r2 at 30.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Per-topology metric | A link cost that counts in one topology only | Concepts for this lab |
| MT Intermediate Systems (TLV 222) | The neighbor entry of one topology, with its own 24-bit metric | Concepts for this lab |
| Extended IS Reachability (TLV 22) | The neighbor entry of MT-ID 0, the standard topology | Concepts for this lab |
| MT-ID | The 12-bit number that names a topology: 0 is standard, 2 is IPv6 unicast | Concepts for this lab |
| Outbound cost | The cost of leaving the router that advertises it | Concepts for this lab |
| IPv6 unicast metric | SR Linux's separate setting for the MT-ID 2 cost of an interface, 10 by default | Concepts for this lab |
| MT IPv6 Reachability (TLV 237) | The IPv6 prefixes of a topology; a link's subnet is advertised at the link's metric | Decoupling IPv4 and IPv6 traffic engineering |
| Flexible Algorithm | Extra shortest-path trees within one topology, each with its own metric type and constraints | Two ways to get the IPv6 metric wrong |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-ipv6-multi-topology-independent-ipv6-metrics
```

## Security lens

- Independent per-topology metrics let a compromised router, or a forged Link State Protocol Data Unit (LSP), lower only TLV 222 on a link. That silently diverts IPv6 flows onto an attacker-controlled path, while IPv4 monitoring shows no change at all.
- Notice it: `show isis database detail` on FRR shows `Extended Reachability` (TLV 22) and `MT Reachability` (TLV 222) diverging unexpectedly on the same link.
- Stop it: authenticate LSPs with RFC 5304 / RFC 5310 and alert on unexpected TLV 222 metric changes in telemetry.

## Further consideration

1. Running MT-ID 0 and MT-ID 2 doubles the number of SPF runs per topology change, and TLV 222 and TLV 237 make every LSP bigger. What operational benefits justify that extra Central Processing Unit (CPU) and LSDB cost in a dual-stack network?
2. If you lower `ipv6-unicast-metric` on `r1` without also lowering it on `r3`, what happens to forward versus return IPv6 paths once `r2` is upgraded to dual-stack?

## Reference

- [RFC 5120 §7.2, §7.4, §7.5, §8.2, §8.3](https://www.rfc-editor.org/rfc/rfc5120.html#section-7.2): TLV 222 (MT Intermediate Systems) with independent per-topology metrics (§7.2), TLV 237 (MT IPv6 Reachability, §7.4), reserved MT-ID values (§7.5), and topologies for eBGP next hops and for multicast RPF checks (§8.2, §8.3, Going deeper fold); separate overload and attached bits, and leaking only within one topology (§4)
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `ipv6-unicast-metric`
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `show isis database detail`
- [RFC 5305 §4](https://www.rfc-editor.org/rfc/rfc5305.html#section-4): TLV 135, extended IPv4 reachability (What happened)
- [RFC 9350 §5.1](https://www.rfc-editor.org/rfc/rfc9350.html#section-5.1): IGP Flexible Algorithm metric types (Going deeper fold)
- Live output from this lab (Dec 2026): `r1.00-00` before and after Task 1 as seen on `r4`, `r1`'s routes (70 then 30), `r4`'s `show isis topology`, and the default `ipv6-unicast-metric` 10 when only `metric` is set
