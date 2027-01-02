# Steering the area's exit with cost-aware default routes

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) splits a big network into Level 1
areas joined by a Level 2 backbone (`isis-reading-levels-hierarchy`). In `levels-and-att-bit` the two
border routers of Area `49.0001` told the routers inside that they had a way out, and `r1` sent its
outside traffic to the nearest border, even though that border sat behind the slow backbone link.

**The problem this lab is about.** A Level 1 router that knows only that a border can reach other
areas has no idea what it costs to get there from that border; its nearest border is in effect a
default route without metric information ([Request for Comments (RFC) 5302 §1.1](https://www.rfc-editor.org/rfc/rfc5302.html#section-1.1)).
Tony Li, Tony Przygienda and Henk Smit first described the fix, leaking selected Level 2 prefixes
into Level 1 with their real costs, in RFC 2966 in October 2000; RFC 5302 replaced it in October
2008. This lab teaches that fix, and the loop it must avoid. Where a router doesn't implement it, the
lab uses another answer: a default route from each border, with a cost of its own.

**Where this lab fits.** This is the second of three labs in the IS-IS hierarchy series. It keeps the
two-area network from `levels-and-att-bit`, and `area-summarization` comes next, shrinking what the
area announces to the backbone.

## Before you start

- `isis-reading-levels-hierarchy`: route leaking, the Up/Down bit, and suboptimal exits.
- `isis-levels-levels-and-att-bit-frr`: L1/L2 border routers, the attached bit, and suboptimal exits.

## Scenario

`r2` and `r3` are now Level 1/Level 2 (L1/L2) border routers between Area `49.0001` and the Level 2 backbone (`49.0002`). But `r1` has only an Attached (ATT) bit default route (`0.0.0.0/0`). So outbound traffic `h1 → h2` takes the expensive north Wide Area Network (WAN) link via `r2`.

The textbook fix is to leak backbone prefixes into Level 1, but FRRouting (FRR) 10.4 cannot do that. So in this lab you give `r1` a better default instead, with Intermediate System to Intermediate System (IS-IS) features that FRR does have. Each border originates `0.0.0.0/0` into Level 1, with a metric that reflects its own backbone cost.

| Node | Role | L1 cost from `r1` | Backbone link | Default metric you set |
|------|------|-------------------|---------------|------------------------|
| `r1` | L1 (`49.0001`) | `0` | — | — |
| `r2` | L1/L2 border | `10` | `r2–r4`, metric `100` | `100` |
| `r3` | L1/L2 border | `20` | `r3–r4`, metric `10` | `10` |
| `r4` | L2 (`49.0002`) | — | — | — |

## Concepts for this lab

In the previous lab (`isis-levels-levels-and-att-bit-frr`, and the reading lesson `isis-reading-levels-hierarchy`), both L1/L2 borders set `ATT = 1`. So `r1` sent outbound traffic to its nearest exit (`r2`, total cost `110`) instead of over the fast fiber via `r3` (total cost `30`). This lab first teaches the standard fix: **Request for Comments (RFC) 5302 L2→L1 route leaking**, with its **Up/Down bit**. Then it applies the fix FRR 10.4 actually offers.

**Leaking routes down, with their real costs.** An area with two exits needs to know which exit is really closer to a destination. Under RFC 1195 alone, a Level 1 router has no information about prefixes in Level 2, so its nearest border is in effect a default route without metric information, even when that border sits behind a slow backbone link ([RFC 5302 §1.1](https://www.rfc-editor.org/rfc/rfc5302.html#section-1.1)).

RFC 5302 fixes this without flooding the whole backbone into Area `49.0001`. You pick specific L2 prefixes (`192.168.2.0/24` and `10.255.0.4/32`) and leak them into Level 1. Each one travels in **Type-Length-Value (TLV) 135** inside the border's Level 1 Link State Protocol Data Unit (LSP). It carries the border's true total L2 cost:
- `r2` reaches `192.168.2.0/24` across its metric-100 WAN plus `r4`'s metric-10 Local Area Network (LAN). So `r2` would leak it into L1 at **metric `110`**.
- `r3` reaches `192.168.2.0/24` across its metric-10 fiber plus `r4`'s metric-10 LAN. So `r3` would leak it into L1 at **metric `20`**.

On `r1`, longest-prefix match would prefer the leaked `/24` over the ATT-bit `0.0.0.0/0`. The default would stay for any remote destination that wasn't leaked. Level 1 Shortest Path First (SPF) then adds `r1`'s own L1 link cost to each border's metric: `10 + 110 = 120` via `r2`, against `20 + 20 = 40` via `r3`. It installs `r3` as the best next hop.

Step through what RFC 5302 leaking would do on this topology. It is a "what if": FRR 10.4 doesn't implement it, as you will confirm below.

```show
title: Leaking 192.168.2.0/24 into Level 1 (RFC 5302, not on FRR 10.4)
text: Both borders copy h2's subnet from Level 2 into their Level 1 LSPs, each at its own Level 2 cost.
simplifies: A what-if; only 192.168.2.0/24 is leaked, and LSP floods are drawn once per border.
tables:
  "r1's candidates for 192.168.2.10":
    columns: [prefix, via, cost]
    rows:
      - ["0.0.0.0/0 (ATT)", r2, "10"]
simulate:
  - caption: r2 reaches 192.168.2.0/24 at 100 + 10 = 110 and r3 at 10 + 10 = 20. Each puts the prefix in its Level 1 LSP at that cost, with Up/Down = 1.
    send:
      - {from: r2, to: r1, label: "L1: 192.168.2/24 m110", color: "#2b8a3e", pdu: {proto: IS-IS L1 LSP, LSP ID: r2.00-00, IP Reach: 192.168.2.0/24, Metric: "110", Up/Down: "1"}, tag: [IP Reach, Metric]}
      - {from: r3, to: r1, label: "L1: 192.168.2/24 m20", color: "#2b8a3e", pdu: {proto: IS-IS L1 LSP, LSP ID: r3.00-00, IP Reach: 192.168.2.0/24, Metric: "20", Up/Down: "1"}, tag: [IP Reach, Metric]}
  - caption: r1 adds its Level 1 cost to each border. 20 + 20 = 40 via r3 beats 10 + 110 = 120 via r2.
    tables: {"r1's candidates for 192.168.2.10": {set: [["192.168.2.0/24", r3, "40"]]}}
  - caption: The /24 is more specific than the default, so it wins for h2's traffic, and traffic leaves through r3. The default still serves every destination that wasn't leaked.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
```

**What leaking costs.** The authors of RFC 5302 call it a compromise. Areas help Intermediate System to Intermediate System (IS-IS) grow in two ways: LSPs stay inside their area, and summaries cut the number of prefixes. Leaking leaves the first alone but gives up some of the second. More prefixes mean more memory, more to transmit and more to compute across the domain. They ask operators to be aware of the trade between scalability and optimal routes ([RFC 5302 §1.2](https://www.rfc-editor.org/rfc/rfc5302.html#section-1.2)).

**The Up/Down bit prevents loops between the levels.** Leaking routes down creates a subtle loop hazard when two borders share an L1 area. `r2` and `r3` are both in Area `49.0001`. So `r2` would hear `r3`'s leaked L1 route (`192.168.2.0/24` at metric `20`) through `r1`. Its total L1 cost is `10 + 20 + 20 = 50`, cheaper than `r2`'s own L2 cost of `110`.

Without a guard, L1→L2 propagation would make `r2` copy `r3`'s leaked route right back up into Level 2 as an ordinary Level 1 prefix, so `r4` would learn it from `r2`. If the original source then withdrew the prefix, the two borders could keep each other's stale copy alive and `r4` could keep following it, which is a routing loop between the levels ([RFC 5305 §4.1](https://www.rfc-editor.org/rfc/rfc5305.html#section-4.1)).

[RFC 5302 §2](https://www.rfc-editor.org/rfc/rfc5302.html#section-2) and RFC 5305 §4.1 block that loop with the **Up/Down bit**, the top bit of TLV 135's control byte. A prefix advertised from Level 2 down into Level 1 **MUST** carry `up-down = 1`. A prefix with `up-down = 1` that an L1/L2 router learns through Level 1 **MUST NOT** be advertised back into Level 2.

Step through the loop that would happen without the bit, and how the bit stops it:

```show
title: Why r2 must not send r3's leak back up
text: On a router that leaks, r2 hears r3's 192.168.2.0/24 through r1 for 10 + 20 + 20 = 50, cheaper than its own Level 2 cost of 110.
simplifies: A what-if, since FRR 10.4 doesn't leak; only r2's decision is shown, and r3 is held to the same rule for r2's leak.
simulate:
  - caption: r3's leaked entry floods through the area and reaches r2 by way of r1.
    send: [{path: [r3, r1, r2], label: "L1: 192.168.2/24 m20 U/D=1", color: "#2b8a3e", pdu: {proto: IS-IS L1 LSP, LSP ID: r3.00-00, IP Reach: 192.168.2.0/24, Metric: "20", Up/Down: "1"}, tag: [IP Reach, Up/Down]}]
  - caption: Without the Up/Down bit, r2 would treat it as an ordinary Level 1 prefix and copy it into its Level 2 LSP, so r4 would learn 192.168.2.0/24 from r2 as well.
    send: [{from: r2, to: r4, label: "L2: 192.168.2/24 via area", color: "#c92a2a", drop: "Up/Down = 1"}]
  - caption: If r4 then withdrew the prefix, r2 and r3 could keep each other's stale copy alive, and traffic for it would loop between the levels (RFC 5305 §4.1). Because the entry carries Up/Down = 1, r2 never puts it into Level 2.
    ports: {r2:eth2: {text: "no re-advertise", tone: ok}}
```

```figure
type: header
title: "TLV 135 Extended IP Reachability, a prefix leaked from Level 2 into Level 1"
note: "Layout from RFC 5305 §4."
fields:
  - {name: "Type", bits: 8, value: "135"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow; the prefix entry below can repeat"}
  - {name: "Metric", bits: 32, about: "Cost to reach the prefix"}
  - {name: "Up/Down", bits: 1, value: 1, highlight: true, about: "Set when the prefix was leaked down from Level 2 into Level 1"}
  - {name: "Sub-TLV Present", bits: 1, about: "Set when sub-TLVs follow the prefix"}
  - {name: "Prefix Length", bits: 6, about: "Number of bits in the prefix"}
  - {name: "Prefix", bytes: "0-4", about: "Just enough bytes to hold the prefix length"}
  - {name: "Sub-TLVs Length", bits: 8, about: "Present only when Sub-TLV Present is 1"}
  - {name: "Sub-TLVs", bytes: var, about: "Optional extra attributes of the prefix"}
```

**What FRR 10.4 offers instead: a cost-aware default.** FRR 10.4 implements neither direction of inter-level route leaking; you will confirm it on `r2` below. What it does have is `default-information originate`. With it, an L1/L2 router puts a real `0.0.0.0/0` prefix into its Level 1 LSP, as an ordinary TLV 135 entry, **with a metric you choose**.

Let each border advertise its backbone cost as that metric: `100` on `r2`, `10` on `r3`. SPF on `r1` then adds the L1 cost to each border and picks the cheaper total: `10 + 100 = 110` via `r2`, against `20 + 10 = 30` via `r3`. For this destination, that is what leaking would have achieved. The price is a metric you maintain by hand.

Step through how `r1` chooses once both borders advertise a real default with a metric:

```show
title: Two real defaults, compared by total cost
text: The table is r1's candidates for 0.0.0.0/0 before and after Task 1.
simplifies: LSP floods drawn once per border; the ATT bit stays set on both borders throughout.
tables:
  "r1's candidates for 0.0.0.0/0":
    columns: [source, via, total cost]
    rows:
      - [ATT bit, r2, "10 (nearest)"]
simulate:
  - caption: Before Task 1, the only default is the one r1 derives from the ATT bit. It costs just the Level 1 distance to the nearest border, so r2 wins at 10.
    send: [{path: [h1, r1, r2, r4], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: Task 1 makes each border put 0.0.0.0/0 in its Level 1 LSP as an ordinary TLV 135 entry, r2 at metric 100 and r3 at metric 10.
    send:
      - {from: r2, to: r1, label: "L1 LSP: 0.0.0.0/0 m100", color: "#2b8a3e", pdu: {proto: IS-IS L1 LSP, LSP ID: r2.00-00, ATT/P/OL: 1/0/0, IP Reach: 0.0.0.0/0, Metric: "100"}, new: [IP Reach, Metric], tag: [IP Reach, Metric]}
      - {from: r3, to: r1, label: "L1 LSP: 0.0.0.0/0 m10", color: "#2b8a3e", pdu: {proto: IS-IS L1 LSP, LSP ID: r3.00-00, ATT/P/OL: 1/0/0, IP Reach: 0.0.0.0/0, Metric: "10"}, new: [IP Reach, Metric], tag: [IP Reach, Metric]}
  - caption: SPF adds r1's Level 1 cost to each. r3 totals 20 + 10 = 30 and r2 totals 10 + 100 = 110. With a real default prefix in its database, FRR installs that instead of the ATT-derived one.
    tables: {"r1's candidates for 0.0.0.0/0": {set: [[ATT bit, r2, "not used"], [r2 default m100, r2, "110"], [r3 default m10, r3, "30 (best)"]]}}
  - caption: Outbound traffic now leaves through r3, egress interface eth2 on r1. The return path is still missing, because r4 has no route to 192.168.1.0/24 yet.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
```

<details class="deeper"><summary>Going deeper: the preference order that backs up the Up/Down bit</summary>

The Up/Down bit does two jobs. Besides blocking re-advertisement, it lowers the route's rank: RFC 5302 §3.2 makes a router choose between routes to the same prefix by *type first, metric second*:

1. Level 1 routes from inside the area (Up/Down = 0).
2. Level 2 routes, including area prefixes other borders propagated upward.
3. Level 2 routes leaked down into Level 1 (Up/Down = 1).
4. Routes with external metrics, in the same order.

So in the example, `r2` keeps its own Level 2 route at cost 110 over the leaked Level 1 copy at cost
50: the leaked copy ranks lower, whatever its metric. Only a router with no Level 2 route at all, like
`r1`, uses the leaked copy, and there the cheaper of the two leaked copies wins.

**Newer flags.** RFC 7794 adds a Prefix Attributes sub-TLV to TLV 135 with three flags: **X**
(external: the prefix was redistributed from another protocol), **R** (re-advertised: copied from another level,
in either direction) and **N** (node: this prefix identifies the router itself, as a loopback does).
RFC 7794 §2.1 defines R as set when a prefix has been leaked
from one level to another in either direction, so unlike Up/Down it also marks an upward leak. Its §2.2 adds
sub-TLVs that carry the router ID of the router that first advertised a leaked prefix ([RFC 7794](https://www.rfc-editor.org/rfc/rfc7794.html#section-2.1)).

**Why this lab's numbers differ from the RFC's.** With leaking, each border advertises its *real*
Level 2 cost, recomputed by SPF whenever the backbone changes. A default originated with a fixed
metric is a snapshot you typed in: if `r3–r4` later slows down or fails, `r3`'s default still claims
10 until someone edits it. That is the trade this lab makes on FRR 10.4.

</details>

## Confirming what FRR offers and originating cost-aware defaults

First confirm the gap. FRR's `redistribute ipv4` sources are other routing protocols and tables, and `isis` is not one of them:

```bash on:r2
vtysh -c 'configure terminal' -c 'router isis core' -c 'redistribute ipv4 ?'
```

```text
  babel         Babel routing protocol (Babel)
  bgp           Border Gateway Protocol (BGP)
  connected     Connected routes (directly attached subnet or host)
  ...
  ospf          Open Shortest Path First (OSPFv2)
  rip           Routing Information Protocol (RIP)
  static        Statically configured routes
  table         Non-main Kernel Routing Table
  ...
```

So each border will originate a default with its own backbone cost instead:

```mermaid
flowchart LR
  r1["r1 (L1)"] -->|"m10"| r2["r2: 0.0.0.0/0 m100"]
  r1 -->|"m20"| r3["r3: 0.0.0.0/0 m10"]
  r2 -->|"L2 m100"| r4["r4"]
  r3 -->|"L2 m10"| r4
```

<details class="deeper"><summary>Going deeper: <code>always</code>, and what it trades away</summary>

Without `always`, `default-information originate ipv4 level-1` only advertises a default when the router has one in its own routing table. These containers carry a management default route through `eth0`, which says nothing about the backbone. So the lab uses `always`. The price: a border keeps advertising `0.0.0.0/0` even if it loses every Level 2 adjacency, and `r1` keeps sending traffic into it.

The ATT bit does not have that problem. International Organization for Standardization (ISO) 10589 has a border set ATT only while its Level 2 SPF can reach another area (§7.2.9.2). In production you would tie the default to a real backbone route with a `route-map` instead of `always`.

</details>

**Predict.** The Concepts worked out the totals. Before applying Task 1, predict how `r1`'s routing table will show the winner. Will `show ip route 0.0.0.0/0` list the metric `r3` advertised (`10`), or the total SPF computed?

**Task 1.** On **both** `r2` and `r3`, originate a default route into Level 1, with metric `100` on `r2` and `10` on `r3`:

```on:r2
configure terminal
router isis core
 default-information originate ipv4 level-1 always metric 100
exit
end
```

```on:r3
configure terminal
router isis core
 default-information originate ipv4 level-1 always metric 10
exit
end
```

```vendors
ios-xe:
  cmd: |
    router isis core
     redistribute isis ip level-2 into level-1 route-map LEAK-L2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-l1.html
eos:
  cmd: |
    router isis core
     redistribute isis level-2 into level-1 route-map LEAK-L2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Both vendor tabs show real L2→L1 leaking, for comparison. Inspect `r1`'s Level 1 Link-State Database (LSDB) and its new default route:

```on:r1
show isis database detail
show ip route 0.0.0.0/0
```

```text
r2.00-00                  106   0x00000003  0x9e1d    1152    1/0/0
  Hostname: r2
  Extended Reachability: 0000.0000.0001.00 (Metric: 10)
  Extended IP Reachability: 10.0.1.0/31 (Metric: 10)
  Extended IP Reachability: 10.255.0.2/32 (Metric: 10)
  Extended IP Reachability: 10.0.3.0/31 (Metric: 100)
  Extended IP Reachability: 0.0.0.0/0 (Metric: 100)
r3.00-00                  106   0x00000003  0xc192    1179    1/0/0
  Hostname: r3
  Extended Reachability: 0000.0000.0001.00 (Metric: 20)
  Extended IP Reachability: 10.0.2.0/31 (Metric: 20)
  Extended IP Reachability: 10.255.0.3/32 (Metric: 10)
  Extended IP Reachability: 10.0.4.0/31 (Metric: 10)
  Extended IP Reachability: 0.0.0.0/0 (Metric: 10)

Routing entry for 0.0.0.0/0
  Known via "isis", distance 115, metric 30, best
  * 10.0.2.1, via eth2, weight 1
```

Each border's LSP gained an `Extended IP Reachability: 0.0.0.0/0` line, and `show ip route 0.0.0.0/0` moved to `r3`. `show isis route` on `r1` shows the same choice from SPF's point of view: `0.0.0.0/0  IP TE  30  r3  eth2`.

Step through how those two LSPs move `h1`'s traffic:

```show
title: Cost-aware defaults move h1 → h2 onto the south exit
text: After Task 1, r2 originates 0.0.0.0/0 at metric 100 and r3 at metric 10, so r1 picks r3 (20 + 10 = 30) over r2 (10 + 100 = 110).
tables:
  "r1: candidates for 0.0.0.0/0":
    columns: [via, cost, installed]
    rows:
      - [r2 (ATT bit), "10", "yes"]
simulate:
  - caption: Both borders flood a new Level 1 LSP to r1 with 0.0.0.0/0 as an ordinary TLV 135 prefix, r2 at metric 100 and r3 at metric 10.
    send:
      - {from: r2, to: r1, label: "L1 LSP: 0.0.0.0/0 m100", color: "#2b8a3e", pdu: {proto: IS-IS L1 LSP, LSP ID: r2.00-00, Sequence: "0x00000003", ATT: "1", Prefix: 0.0.0.0/0 metric 100}, new: [Prefix], tag: [Prefix]}
      - {from: r3, to: r1, label: "L1 LSP: 0.0.0.0/0 m10", color: "#2b8a3e", pdu: {proto: IS-IS L1 LSP, LSP ID: r3.00-00, Sequence: "0x00000003", ATT: "1", Prefix: 0.0.0.0/0 metric 10}, new: [Prefix], tag: [Prefix]}
  - caption: r1 runs SPF and adds its own Level 1 cost to each border. Via r3 is 20 + 10 = 30, via r2 is 10 + 100 = 110. With a real default in its database, FRR stops using the ATT-derived one.
    tables: {"r1: candidates for 0.0.0.0/0": {set: [[r2 (ATT bit), "10", "no"], [r2 (prefix), "110", "no"], [r3 (prefix), "30", "yes"]]}}
  - caption: h1's traffic for 192.168.2.10 now leaves r1 out of egress interface eth2 and crosses r3's metric-10 link to r4. Replies still can't come back, because r4 has no route to 192.168.1.0/24; the next lab fixes that.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "h1 → h2 via r3", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}}
```

### What happened

Each border's Level 1 LSP now carries an explicit `0.0.0.0/0` with a metric. `r1` ran SPF over those prefixes like any other: `20 + 10 = 30` via `r3`, against `10 + 100 = 110` via `r2`. The ATT bit is still set on both borders (`1/0/0`), but `r1` no longer uses it. With a real default prefix in its Level 1 database, FRR installs that instead of the ATT-derived default. Outbound traffic now leaves through `r3`. The return path is still broken, because `r4` has no route to `192.168.1.0/24`. The next lab fixes that.

> **Think about it:** You typed the metrics `100` and `10` by hand. What happens to `r1`'s exit if someone later changes the `r3–r4` metric to `200` and forgets the default metric on `r3`? How would RFC 5302 leaking have avoided that?

Here is the "someone changes the fiber metric" case played out:

```show
title: A hand-typed default metric goes stale
text: After Task 1, someone raises the r3–r4 metric to 200 and forgets r3's default metric.
simplifies: A what-if; LSP floods and SPF runs are squeezed into one step each.
start:
  ports:
    r3:eth2: "L2 m10"
tables:
  "r1's view of the two exits":
    columns: [via, r1 thinks, real cost]
    rows:
      - [r2, "110", "110"]
      - [r3, "30", "30"]
simulate:
  - caption: The r3–r4 metric goes to 200. Only Level 2 hears about it; r1's Level 1 database doesn't change at all.
    ports: {r3:eth2: {text: "L2 m200", tone: warn}}
    send: [{from: r3, to: r4, label: "L2 LSP r3: r4 200", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, IS Reach: r4 200}, new: [IS Reach]}]
    tables: {"r1's view of the two exits": {set: [[r3, "30", "20 + 200 = 220"]]}}
  - caption: r3 still advertises its default at the typed-in 10, so r1 keeps choosing r3 at 30, though the real way out through r3 now costs far more than r2's 110.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#c92a2a"}]
  - caption: With RFC 5302 leaking, r3's leaked metric would come from its own Level 2 SPF and rise by itself, so r1 would move to r2 without anyone touching r3's configuration.
    tables: {"r1's view of the two exits": {set: [[r3, "220 (if leaked)", "220"]]}}
```

```quiz
question: "After Task 1, why does r1 send h1's traffic through r3 instead of the nearer r2?"
choices:
  - text: "Both borders now advertise a real 0.0.0.0/0 with a metric, and r3's total (20 + 10 = 30) beats r2's (10 + 100 = 110)"
    correct: true
    why: "A default in TLV 135 is an ordinary prefix to SPF: r1 adds its own Level 1 cost to the metric each border advertises."
  - text: "r2 cleared its ATT bit, so r1 can only use r3"
    why: "Both borders still show 1/0/0. r1 simply prefers a real default prefix over the ATT-derived one."
  - text: "FRR leaked 192.168.2.0/24 into Level 1 through r3"
    why: "FRR 10.4 implements no leaking; that is why this lab uses defaults. r1 has no /24 for h2's subnet."
```

```quiz
question: "On a router that implements RFC 5302, why must r2 never put r3's leaked 192.168.2.0/24 into its Level 2 LSP?"
choices:
  - text: "It could start a loop between the levels if r4 withdrew the prefix; the Up/Down bit forbids it"
    correct: true
    why: "r2 sees r3's leak at 50 through the area, cheaper than its own 110. If it advertised the prefix upward, the two borders could keep each other's stale copy alive after a withdrawal (RFC 5305 §4.1)."
  - text: "Level 2 LSPs can't carry /24 prefixes"
    why: "Level 2 carries prefixes of any length. The problem is where this one came from."
  - text: "r4 would form a Level 1 adjacency with r2"
    why: "Adjacencies depend on areas and circuit types, not on what prefixes an LSP carries."
```

```quiz
question: "What does the lab's default-information originate ... always give up compared with the ATT bit?"
choices:
  - text: "The border keeps advertising 0.0.0.0/0 even after losing every Level 2 adjacency"
    correct: true
    why: "ATT is cleared when a border has no way out; always keeps the default whatever happens, so r1 could send traffic into a dead end."
  - text: "r1 can no longer reach destinations inside the area"
    why: "Area prefixes are still in Level 1 and are more specific than the default; they're unaffected."
  - text: "The default can only have metric 10"
    why: "The metric is whatever you configure; this lab uses 100 and 10."
```

## Implementation notes

- **No inter-level route leaking in FRR 10.4.1.** The original version of this lab leaks `192.168.2.0/24` and `10.255.0.4/32` from Level 2 into Level 1 and shows the Up/Down bit on the leaked prefixes. FRR 10.4.1 has no command for that (`redistribute ipv4` has no `isis` source, and `router isis` has no `leak` command), so this lab teaches leaking in the text and fixes the exit with `default-information originate ... metric` instead.
- With a real `0.0.0.0/0` prefix in its Level 1 LSDB, FRR on `r1` installed that prefix and no longer used the ATT-bit default, even though both borders still set ATT.

## Summary

- The ATT-bit default carries no metric for the path beyond the border, so a Level 1 router can pick a poor exit.
- RFC 5302 route leaking puts chosen Level 2 prefixes into Level 1, each with the border's real Level 2 cost.
- Leaking gives up part of the scaling that areas bring. LSPs stay in their area, but every extra prefix takes memory, transmission and computation.
- A prefix leaked down carries Up/Down 1, and a border must never advertise it back into Level 2. This prevents a routing loop between the levels after the original source withdraws the prefix.
- FRR 10.4 cannot leak between levels. It can originate a default route into Level 1 with a metric you choose, so that Level 1 routers compare total costs.
- A metric typed by hand does not follow the backbone. If a backbone link changes, the default keeps claiming the old cost, and with the always keyword it stays even when the border loses the backbone.
- You gave r2's default a metric of 100 and r3's a metric of 10. r1 now leaves through r3 at a total of 30 instead of r2 at 110. The return path is still missing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Route leaking | Advertising chosen Level 2 prefixes into Level 1 with their Level 2 cost | Concepts for this lab |
| Up/Down bit | The top bit of TLV 135's control byte; 1 means the prefix came down from Level 2 | Concepts for this lab |
| TLV 135 | The LSP field that carries IPv4 prefixes with their metrics | Concepts for this lab |
| Longest-prefix match | The rule that a leaked /24 is preferred to the default route | Concepts for this lab |
| Preference order | Route type is compared before metric, so a leaked route ranks below a border's own Level 2 route | Concepts for this lab |
| Cost-aware default | A default route that a border originates into Level 1 with a metric for its own backbone cost | Concepts for this lab |
| The always keyword | Makes a border advertise the default even with no default route in its own table | Confirming what FRR offers and originating cost-aware defaults |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-levels-route-leaking-frr
```

Then continue with **Next lab ▶**.

## Security lens

- Any L1 router that originates `0.0.0.0/0` with a low metric attracts all of the area's outbound traffic, and with `always` it keeps doing so even when it has no path to the backbone.
- Notice it: `show isis database detail` on `r1` shows `0.0.0.0/0` in an unexpected LSP, or `show ip route 0.0.0.0/0` moves to a router that is not a border.
- Stop it: authenticate L1 LSPs (RFC 5304), and tie each border's default to a real backbone route with a `route-map` rather than `always`.

## Further consideration

1. A network could run flat Level 2 instead of L1/L2 plus leaking. When does an L1/L2 hierarchy still pay for itself, and what does RFC 8667 (§2.1.2) say about propagating a Segment Routing Prefix Segment Identifier (Prefix-SID) for loopback `/32`s across levels?
2. Why does RFC 5302 forbid announcing an `up/down = 1` prefix from L1 back into L2 even when the L1 path cost looks lower than the direct L2 path?

## Reference

- [RFC 5302 §2–§3](https://www.rfc-editor.org/rfc/rfc5302.html#section-2) and [§3.2](https://www.rfc-editor.org/rfc/rfc5302.html#section-3.2): Domain-wide prefix distribution (L2→L1 leaking), Up/Down bit semantics, inter-level loop prevention, and the order of preference between Level 1, Level 2 and leaked routes; the trade between scalability and optimal routes (§1.2), why a Level 1 router's nearest-border default lacks metric information (§1.1); published October 2008, replacing RFC 2966 (Introduction)
- Tony Li, Tony Przygienda and Henk Smit, ["Domain-wide Prefix Distribution with Two-Level IS-IS"](https://www.rfc-editor.org/rfc/rfc2966.html), RFC 2966, October 2000: the first description of leaking Level 2 prefixes into Level 1 (Introduction)
- [RFC 1195 §1.2](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.2): Level 1 default routing toward attached L1/L2 routers
- [RFC 5305 §4.1](https://www.rfc-editor.org/rfc/rfc5305.html#section-4.1): the loop the Up/Down bit prevents
- [RFC 1142 §7.2.9.2](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.2.9.2): ATT is set only while Level 2 SPF reaches another area
- [RFC 8667 §2.1.2](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1.2): Prefix-SID propagation across levels
- [FRRouting IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `default-information originate`, `attached-bit`, `redistribute`
- [RFC 7794 §2.1](https://www.rfc-editor.org/rfc/rfc7794.html#section-2.1): Prefix Attribute Flags (X, R, N) and the source router ID sub-TLVs (§2.2)
