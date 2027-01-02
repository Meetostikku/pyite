<!-- only: srl -->
# Fixing suboptimal exits with L2→L1 route leaking (RFC 5302)
<!-- /only -->
<!-- only: frr -->
# Steering the area's exit with cost-aware default routes
<!-- /only -->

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

<!-- only: srl -->
- `isis-reading-levels-hierarchy`: leaking routes from Level 2 into Level 1, and the Up/Down bit.
- `isis-levels-levels-and-att-bit`: L1/L2 border routers, the attached bit, and suboptimal exits.
<!-- /only -->
<!-- only: frr -->
- `isis-reading-levels-hierarchy`: route leaking, the Up/Down bit, and suboptimal exits.
- `isis-levels-levels-and-att-bit-frr`: L1/L2 border routers, the attached bit, and suboptimal exits.
<!-- /only -->

## Scenario

<!-- only: srl -->
`r2` and `r3` now run as Level 1/Level 2 (L1/L2) border routers between Area `49.0001` and the Level 2 backbone (`49.0002`). But `r1` has only an Attached (ATT) bit default route (`0.0.0.0/0`). So outbound traffic `h1 → h2` takes the expensive north Wide Area Network (WAN) link via `r2` (cost `120`). Return traffic `h2 → h1` uses `r3`'s fast fiber (cost `40`). In this lab you leak `192.168.2.0/24` and `10.255.0.4/32` from L2 into L1 on both borders. Then `r1` can pick the true shortest path, without creating a routing loop between the levels.
<!-- /only -->
<!-- only: frr -->
`r2` and `r3` are now Level 1/Level 2 (L1/L2) border routers between Area `49.0001` and the Level 2 backbone (`49.0002`). But `r1` has only an Attached (ATT) bit default route (`0.0.0.0/0`). So outbound traffic `h1 → h2` takes the expensive north Wide Area Network (WAN) link via `r2`.
<!-- /only -->

<!-- only: srl -->
| Node | Platform | Role | L1 cost from `r1` | L2 cost to `192.168.2.0/24` |
|------|----------|------|-------------------|-----------------------------|
| `r1` | Nokia Service Router Linux (SR Linux) | L1 (`49.0001`) | `0` | — |
| `r2` | SR Linux | L1/L2 border | `10` | `110` (`100 + 10`) |
| `r3` | SR Linux | L1/L2 border | `20` | `20` (`10 + 10`) |
| `r4` | FRRouting (FRR) | L2 (`49.0002`) | — | `10` (local `eth3`) |
<!-- /only -->
<!-- only: frr -->
The textbook fix is to leak backbone prefixes into Level 1, but FRRouting (FRR) 10.4 cannot do that. So in this lab you give `r1` a better default instead, with Intermediate System to Intermediate System (IS-IS) features that FRR does have. Each border originates `0.0.0.0/0` into Level 1, with a metric that reflects its own backbone cost.

| Node | Role | L1 cost from `r1` | Backbone link | Default metric you set |
|------|------|-------------------|---------------|------------------------|
| `r1` | L1 (`49.0001`) | `0` | — | — |
| `r2` | L1/L2 border | `10` | `r2–r4`, metric `100` | `100` |
| `r3` | L1/L2 border | `20` | `r3–r4`, metric `10` | `10` |
| `r4` | L2 (`49.0002`) | — | — | — |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
In the previous lab (`isis-levels-levels-and-att-bit`, and the reading lesson `isis-reading-levels-hierarchy`), both L1/L2 borders set `ATT = 1`. So `r1` sent outbound traffic to its nearest exit (`r2`, total cost `120`) instead of over the fast fiber via `r3` (total cost `40`). This lab fixes that suboptimal exit. The tool is **Request for Comments (RFC) 5302 L2→L1 route leaking**, with its **Up/Down bit** to prevent loops.
<!-- /only -->
<!-- only: frr -->
In the previous lab (`isis-levels-levels-and-att-bit-frr`, and the reading lesson `isis-reading-levels-hierarchy`), both L1/L2 borders set `ATT = 1`. So `r1` sent outbound traffic to its nearest exit (`r2`, total cost `110`) instead of over the fast fiber via `r3` (total cost `30`). This lab first teaches the standard fix: **Request for Comments (RFC) 5302 L2→L1 route leaking**, with its **Up/Down bit**. Then it applies the fix FRR 10.4 actually offers.
<!-- /only -->

**Leaking routes down, with their real costs.** An area with two exits needs to know which exit is really closer to a destination. Under RFC 1195 alone, a Level 1 router has no information about prefixes in Level 2, so its nearest border is in effect a default route without metric information, even when that border sits behind a slow backbone link ([RFC 5302 §1.1](https://www.rfc-editor.org/rfc/rfc5302.html#section-1.1)).

RFC 5302 fixes this without flooding the whole backbone into Area `49.0001`. You pick specific L2 prefixes (`192.168.2.0/24` and `10.255.0.4/32`) and leak them into Level 1. Each one travels in **Type-Length-Value (TLV) 135** inside the border's Level 1 Link State Protocol Data Unit (LSP). It carries the border's true total L2 cost:
<!-- only: srl -->
- `r2` reaches `192.168.2.0/24` across its metric-100 WAN plus `r4`'s metric-10 Local Area Network (LAN). So `r2` leaks it into L1 at **metric `110`**.
- `r3` reaches `192.168.2.0/24` across its metric-10 fiber plus `r4`'s metric-10 LAN. So `r3` leaks it into L1 at **metric `20`**.
<!-- /only -->
<!-- only: frr -->
- `r2` reaches `192.168.2.0/24` across its metric-100 WAN plus `r4`'s metric-10 Local Area Network (LAN). So `r2` would leak it into L1 at **metric `110`**.
- `r3` reaches `192.168.2.0/24` across its metric-10 fiber plus `r4`'s metric-10 LAN. So `r3` would leak it into L1 at **metric `20`**.
<!-- /only -->

<!-- only: srl -->
On `r1`, longest-prefix match prefers the leaked `/24` over the ATT-bit `0.0.0.0/0`. The default stays in the table for any remote destination that wasn't leaked. Level 1 Shortest Path First (SPF) then adds `r1`'s own L1 link cost to each border's metric: `10 + 110 = 120` via `r2`, against `20 + 20 = 40` via `r3`. It installs `r3` as the best next hop.
<!-- /only -->
<!-- only: frr -->
On `r1`, longest-prefix match would prefer the leaked `/24` over the ATT-bit `0.0.0.0/0`. The default would stay for any remote destination that wasn't leaked. Level 1 Shortest Path First (SPF) then adds `r1`'s own L1 link cost to each border's metric: `10 + 110 = 120` via `r2`, against `20 + 20 = 40` via `r3`. It installs `r3` as the best next hop.
<!-- /only -->

<!-- only: srl -->
Step through the leak on this lab's routers, with `r1`'s route table:
<!-- /only -->
<!-- only: frr -->
Step through what RFC 5302 leaking would do on this topology. It is a "what if": FRR 10.4 doesn't implement it, as you will confirm below.
<!-- /only -->

<!-- only: srl -->
```show
title: Two leaks, one winner
text: Both borders leak 192.168.2.0/24 into Level 1 with Up/Down = 1 and their true Level 2 cost.
simplifies: Only 192.168.2.0/24 is shown; 10.255.0.4/32 is leaked the same way.
tables:
  "r1's routes":
    columns: [prefix, next hop, cost]
    rows:
      - ["0.0.0.0/0", "r2 (ATT)", "10"]
simulate:
  - caption: r2 reaches 192.168.2.0/24 over its 100 link plus r4's 10, so it leaks it into Level 1 at metric 110.
    send: [{from: r2, to: r1, label: "L1: 192.168.2/24 m110 U/D=1", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.2/24 m110", "Up/Down": "1"}}]
  - caption: r3 reaches it over its 10 fiber plus r4's 10, so it leaks it at metric 20.
    send: [{from: r3, to: r1, label: "L1: 192.168.2/24 m20 U/D=1", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.2/24 m20", "Up/Down": "1"}}]
  - caption: r1 adds its own Level 1 link cost to each, 10 + 110 = 120 through r2 and 20 + 20 = 40 through r3, and installs r3. The default route stays on r2 for anything not leaked.
    tables: {"r1's routes": {set: [[192.168.2.0/24, "r3", "40"]]}}
  - caption: For destination address 192.168.2.10 the /24 is the longest match, so h1's traffic now leaves through r3, the same path the replies take.
    send: [{path: [h1, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

**What leaking costs.** The authors of RFC 5302 call it a compromise. Areas help Intermediate System to Intermediate System (IS-IS) grow in two ways: LSPs stay inside their area, and summaries cut the number of prefixes. Leaking leaves the first alone but gives up some of the second. More prefixes mean more memory, more to transmit and more to compute across the domain. They ask operators to be aware of the trade between scalability and optimal routes ([RFC 5302 §1.2](https://www.rfc-editor.org/rfc/rfc5302.html#section-1.2)).

<!-- only: srl -->
**The Up/Down bit prevents loops between the levels.** Leaking routes down creates a subtle loop hazard when two borders share an L1 area. `r2` and `r3` are both in Area `49.0001`. So `r2` hears `r3`'s leaked L1 route (`192.168.2.0/24` at metric `20`) through `r1`. Its total L1 cost is `10 + 20 + 20 = 50`, cheaper than `r2`'s own L2 cost of `110`.
<!-- /only -->
<!-- only: frr -->
**The Up/Down bit prevents loops between the levels.** Leaking routes down creates a subtle loop hazard when two borders share an L1 area. `r2` and `r3` are both in Area `49.0001`. So `r2` would hear `r3`'s leaked L1 route (`192.168.2.0/24` at metric `20`) through `r1`. Its total L1 cost is `10 + 20 + 20 = 50`, cheaper than `r2`'s own L2 cost of `110`.
<!-- /only -->

<!-- only: srl -->
Now recall that L1 prefixes go up into Level 2 automatically. Without a guard, `r2` would copy `r3`'s leaked route right back up into Level 2 as an ordinary Level 1 prefix, so `r4` would learn it from `r2`. If the original source then withdrew the prefix, the two borders could keep each other's stale copy alive and `r4` could keep following it, which is a routing loop between the levels ([RFC 5305 §4.1](https://www.rfc-editor.org/rfc/rfc5305.html#section-4.1)).
<!-- /only -->
<!-- only: frr -->
Without a guard, L1→L2 propagation would make `r2` copy `r3`'s leaked route right back up into Level 2 as an ordinary Level 1 prefix, so `r4` would learn it from `r2`. If the original source then withdrew the prefix, the two borders could keep each other's stale copy alive and `r4` could keep following it, which is a routing loop between the levels ([RFC 5305 §4.1](https://www.rfc-editor.org/rfc/rfc5305.html#section-4.1)).
<!-- /only -->

<!-- only: srl -->
[RFC 5302 §2](https://www.rfc-editor.org/rfc/rfc5302.html#section-2) and RFC 5305 §4.1 block that loop with the **Up/Down bit**, the top bit of TLV 135's control byte. A prefix advertised from Level 2 down into Level 1 **MUST** carry `up-down = 1`. A prefix with `up-down = 1` that an L1/L2 router learns through Level 1 **MUST NOT** be advertised back into Level 2. On SR Linux the leaked prefix also carries RFC 7794's `readvertisement-flag`.
<!-- /only -->
<!-- only: frr -->
[RFC 5302 §2](https://www.rfc-editor.org/rfc/rfc5302.html#section-2) and RFC 5305 §4.1 block that loop with the **Up/Down bit**, the top bit of TLV 135's control byte. A prefix advertised from Level 2 down into Level 1 **MUST** carry `up-down = 1`. A prefix with `up-down = 1` that an L1/L2 router learns through Level 1 **MUST NOT** be advertised back into Level 2.
<!-- /only -->

Step through the loop that would happen without the bit, and how the bit stops it:

<!-- only: srl -->
```show
title: Why r2 must not send r3's leak back up
text: r2 hears r3's leaked 192.168.2.0/24 through r1 for 10 + 20 + 20 = 50, cheaper than its own Level 2 cost of 110.
simplifies: Only r2's decision is shown; r3 is held to the same rule for r2's leak.
simulate:
  - caption: r3's leaked entry floods through the area and reaches r2 by way of r1.
    send: [{path: [r3, r1, r2], label: "L1: 192.168.2/24 m20 U/D=1", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.2/24 m20", "Up/Down": "1"}}]
  - caption: Without the Up/Down bit, r2 would treat it as an ordinary Level 1 prefix and copy it into its Level 2 LSP, so r4 would learn 192.168.2.0/24 from r2 as well.
    send: [{from: r2, to: r4, label: "L2: 192.168.2/24 via area?", color: "#c92a2a", drop: "Up/Down = 1", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.2/24"}}]
  - caption: If r4 then withdrew the prefix, r2 and r3 could keep each other's stale copy alive, and traffic for it would loop between the levels (RFC 5305 §4.1). Because the entry carries Up/Down = 1, r2 never puts it into Level 2, and r2.00-00 on r4 never lists 192.168.2.0/24.
    ports: {r2:e1-2: {text: "no re-advertise", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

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
<!-- only: frr -->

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
<!-- /only -->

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

<!-- only: srl -->
**Another way to fix exits.** Instead of leaking, you can originate a default route from each border
with a metric that reflects the border's real distance to the outside, and optionally stop L1 routers from
installing the ATT default (FRR: `attached-bit receive ignore`, [FRR IS-IS docs](https://docs.frrouting.org/en/latest/isisd.html)).
The `isis-levels-route-leaking-frr` lab takes the first part of that approach.
<!-- /only -->
<!-- only: frr -->
**Why this lab's numbers differ from the RFC's.** With leaking, each border advertises its *real*
Level 2 cost, recomputed by SPF whenever the backbone changes. A default originated with a fixed
metric is a snapshot you typed in: if `r3–r4` later slows down or fails, `r3`'s default still claims
10 until someone edits it. That is the trade this lab makes on FRR 10.4.
<!-- /only -->

</details>

<!-- only: srl -->
## Configuring L2→L1 route leaking on r2 and r3
<!-- /only -->
<!-- only: frr -->
## Confirming what FRR offers and originating cost-aware defaults
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: SR Linux export-policy dual-direction rule and RFC 7794 R-flag</summary>
<!-- /only -->
<!-- only: frr -->
First confirm the gap. FRR's `redistribute ipv4` sources are other routing protocols and tables, and `isis` is not one of them:
<!-- /only -->

<!-- only: srl -->
In this lab's runs (see the live output under Reference), once an `export-policy` was attached to an SR Linux Intermediate System to Intermediate System (IS-IS) instance, SR Linux applied it in **both** directions, L2→L1 and L1→L2. So a `default-action reject` policy with only an L2→L1 statement would quietly stop the automatic L1→L2 propagation!
<!-- /only -->
<!-- only: frr -->
```bash on:r2
vtysh -c 'configure terminal' -c 'router isis core' -c 'redistribute ipv4 ?'
```
<!-- /only -->

<!-- only: srl -->
Our `l2-to-l1` policy therefore uses two statements:
- `statement 10`: matches `isis level 2` + `prefix-set leak-l2` → `accept` into `isis level 1` (leaks with `up-down true` plus RFC 7794 `readvertisement-flag`).
- `statement 20`: matches `isis level 1` → `accept` into `isis level 2` (keeps normal L1→L2 working while SR Linux's RFC 5302 check still blocks any `up-down true` prefix from looping back to L2).
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
FRR 10.4 sets `ATT = 1` on `level-1-2` routers, but it has no native L2→L1 leaking (`redistribute ipv4` does not include `isis`). That is why this lab puts SR Linux on `r2` and `r3`.
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

</details>

<!-- only: srl -->
**Predict.** The Concepts worked out the costs on paper. Before applying Task 1, predict what you will see live. Which routers will flood new Level 1 LSPs? How will a packet capture mark the leaked prefix? And which hop of **Traceroute h1 → h2** will change?
<!-- /only -->
<!-- only: frr -->
**Predict.** The Concepts worked out the totals. Before applying Task 1, predict how `r1`'s routing table will show the winner. Will `show ip route 0.0.0.0/0` list the metric `r3` advertised (`10`), or the total SPF computed?
<!-- /only -->

<!-- only: srl -->
**Task 1.** On **both** `r2` and `r3` (SR Linux), configure routing policy `l2-to-l1` to leak `192.168.2.0/24` and `10.255.0.4/32` from Level 2 into Level 1 while preserving L1→L2 propagation, and attach it as `export-policy` on IS-IS instance `core`:
<!-- /only -->
<!-- only: frr -->
**Task 1.** On **both** `r2` and `r3`, originate a default route into Level 1, with metric `100` on `r2` and `10` on `r3`:
<!-- /only -->

<!-- only: srl -->
```on:r2
enter candidate
set / routing-policy prefix-set leak-l2 prefix 192.168.2.0/24 mask-length-range exact
set / routing-policy prefix-set leak-l2 prefix 10.255.0.4/32 mask-length-range exact
set / routing-policy policy l2-to-l1 statement 10 match protocol isis
set / routing-policy policy l2-to-l1 statement 10 match isis level 2
set / routing-policy policy l2-to-l1 statement 10 match prefix prefix-set leak-l2
set / routing-policy policy l2-to-l1 statement 10 action policy-result accept
set / routing-policy policy l2-to-l1 statement 10 action isis level 1
set / routing-policy policy l2-to-l1 statement 20 match protocol isis
set / routing-policy policy l2-to-l1 statement 20 match isis level 1
set / routing-policy policy l2-to-l1 statement 20 action policy-result accept
set / routing-policy policy l2-to-l1 statement 20 action isis level 2
set / routing-policy policy l2-to-l1 default-action policy-result reject
set / network-instance default protocols isis instance core export-policy l2-to-l1
commit now
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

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

<!-- only: srl -->
```on:r3
enter candidate
set / routing-policy prefix-set leak-l2 prefix 192.168.2.0/24 mask-length-range exact
set / routing-policy prefix-set leak-l2 prefix 10.255.0.4/32 mask-length-range exact
set / routing-policy policy l2-to-l1 statement 10 match protocol isis
set / routing-policy policy l2-to-l1 statement 10 match isis level 2
set / routing-policy policy l2-to-l1 statement 10 match prefix prefix-set leak-l2
set / routing-policy policy l2-to-l1 statement 10 action policy-result accept
set / routing-policy policy l2-to-l1 statement 10 action isis level 1
set / routing-policy policy l2-to-l1 statement 20 match protocol isis
set / routing-policy policy l2-to-l1 statement 20 match isis level 1
set / routing-policy policy l2-to-l1 statement 20 action policy-result accept
set / routing-policy policy l2-to-l1 statement 20 action isis level 2
set / routing-policy policy l2-to-l1 default-action policy-result reject
set / network-instance default protocols isis instance core export-policy l2-to-l1
commit now
```
<!-- /only -->
<!-- only: frr -->
Both vendor tabs show real L2→L1 leaking, for comparison. Inspect `r1`'s Level 1 Link-State Database (LSDB) and its new default route:
<!-- /only -->

<!-- only: srl -->
Inspect the leaked L1 LSPs and updated route table on `r1`, verify loop prevention on `r4`, and re-run **Traceroute h1 → h2**:
<!-- /only -->
<!-- only: frr -->
```on:r1
show isis database detail
show ip route 0.0.0.0/0
```
<!-- /only -->

<!-- only: srl -->
```on:r1
info from state network-instance default protocols isis instance core level 1 link-state-database lsp 0000.0000.0002.00-00
show network-instance default route-table ipv4-unicast summary
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
```on:r4
show isis database detail
```
<!-- /only -->
<!-- only: frr -->
Each border's LSP gained an `Extended IP Reachability: 0.0.0.0/0` line, and `show ip route 0.0.0.0/0` moved to `r3`. `show isis route` on `r1` shows the same choice from SPF's point of view: `0.0.0.0/0  IP TE  30  r3  eth2`.
<!-- /only -->

<!-- only: srl -->
```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

### What happened

<!-- only: srl -->
Longest-prefix match on `r1` chose the leaked `/24` over the ATT-bit `/0`. L1 SPF picked `r3` (`20 + 20 = 40`) over `r2` (`10 + 110 = 120`), while `0.0.0.0/0` stayed pointing at `r2`. Both borders stamped `up-down: true` in TLV 135. So RFC 5302 stopped either border from reflecting `192.168.2.0/24` back up into Level 2 on `r4`. **Traceroute h1 → h2** flipped onto the symmetric south path `r1–r3–r4`.
<!-- /only -->
<!-- only: frr -->
Each border's Level 1 LSP now carries an explicit `0.0.0.0/0` with a metric. `r1` ran SPF over those prefixes like any other: `20 + 10 = 30` via `r3`, against `10 + 100 = 110` via `r2`. The ATT bit is still set on both borders (`1/0/0`), but `r1` no longer uses it. With a real default prefix in its Level 1 database, FRR installs that instead of the ATT-derived default. Outbound traffic now leaves through `r3`. The return path is still broken, because `r4` has no route to `192.168.1.0/24`. The next lab fixes that.
<!-- /only -->

<!-- only: srl -->
**The leaked entry in the database.** Inside `r3`'s Level 1 LSP, the leaked TLV 135 entry reads as below. (The command above opens `r2`'s LSP, `0000.0000.0002.00-00`, where the same entry carries `r2`'s cost, `110`, as the capture further down shows.)
<!-- /only -->
<!-- only: frr -->
> **Think about it:** You typed the metrics `100` and `10` by hand. What happens to `r1`'s exit if someone later changes the `r3–r4` metric to `200` and forgets the default metric on `r3`? How would RFC 5302 leaking have avoided that?
<!-- /only -->

<!-- only: srl -->
```text
prefix 192.168.2.0/24 {
    up-down true
    s-bit true
    metric 20
}
```
<!-- /only -->
<!-- only: frr -->
Here is the "someone changes the fiber metric" case played out:
<!-- /only -->

<!-- only: srl -->
`up-down true` sits alongside `metric 20`. `s-bit true` is TLV 135's Sub-TLV bit (RFC 5305 §4): the entry carries sub-TLVs, here the RFC 7794 flags that mark the prefix as re-advertised.
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
#### Measured: before and after on this lab
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
Before Task 1, `r1` had no route for `192.168.2.0/24` at all, only the ATT-bit default (`0.0.0.0/0`, metric `10`, next hop `10.0.1.1` on `ethernet-1/1.0`, towards `r2`), and the traceroute went north:
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
```text
 1  192.168.1.1  1.437 ms
 2  10.0.1.1  5.170 ms
 3  10.0.4.1  0.665 ms
 4  192.168.2.10  0.674 ms
```
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
We applied Task 1 with a capture on `r1:e1-2` (the `r1`–`r3` link). Within a second both borders flooded new Level 1 LSPs. `tcpdump` decodes the Up/Down bit as `Distribution`:
<!-- /only -->
<!-- only: frr -->
## Implementation notes
<!-- /only -->

<!-- only: srl -->
```text
L1 LSP, lsp-id: 0000.0000.0002.00-00, seq: 0x00000004, lifetime: 1200s
  Flags: [ default ATT bit set, L2 IS ]
  IPv4 prefix:        10.0.1.0/31, Distribution: up, Metric: 10
  IPv4 prefix:     192.168.2.0/24, Distribution: down, Metric: 110, sub-TLVs present (3)
        0x0000:  40
  IPv4 prefix:      10.255.0.2/32, Distribution: up, Metric: 0
  IPv4 prefix:      10.255.0.4/32, Distribution: down, Metric: 110, sub-TLVs present (3)
L1 LSP, lsp-id: 0000.0000.0003.00-00, seq: 0x00000004, lifetime: 1200s
  IPv4 prefix:     192.168.2.0/24, Distribution: down, Metric: 20, sub-TLVs present (3)
```

`Distribution: down` is Up/Down = 1, and the metrics are the borders' Level 2 costs, `110` from `r2` and `20` from `r3`, as the Concepts worked out. The three sub-TLV bytes on each leaked prefix are the RFC 7794 Prefix Attribute Flags sub-TLV (type 4, length 1) with value `0x40`: only the R flag (re-advertised) set. `r2`'s own prefixes carry no sub-TLV. The ATT bit stays set, so the default route remains for everything not leaked.

`r1`'s table now has the `/24` via `r3` at metric `40` (`20` for the `r1`–`r3` link plus the `20` `r3` advertised), and `10.255.0.4/32` the same way:

```text
| 192.168.2.0/24 | 0 | isis | isis_mgr | True | default | 40 | 15 | 10.0.2.1 | ethernet-1/2.0 |
```

The traceroute moved south: hop 2 is `10.0.2.1` (`r3`) instead of `10.0.1.1`.

On `r4`, the Level 2 LSPs of `r2` and `r3` (`show isis database detail`) list the area's prefixes, `192.168.1.0/24`, the `/31`s and the loopbacks, but neither `192.168.2.0/24` nor `10.255.0.4/32`. The leaked copies stayed in Level 1, which is the Up/Down rule at work: a border never propagates an Up/Down = 1 prefix back into Level 2.

To see the LSPs yourself, keep this card active while you commit Task 1 on `r2` and `r3`:

```show
title: IS-IS on the r1–r3 link
text: Live. Keep this card active, then commit Task 1 on r2 and r3. Expect new Level 1 LSPs from r2 and r3 carrying 192.168.2.0/24 with the Up/Down bit set, which tcpdump prints as Distribution down.
live: {link: "r1:e1-2", filter: "isis", label: "r1–r3", color: "#2b8a3e"}
```

Step through the leak and the traffic it moves:

```show
title: L2→L1 route leaking flips h1 → h2 onto the symmetric south path
text: After Task 1, r2 and r3 leak 192.168.2.0/24 into L1 with up-down=1 and true L2 metrics (110 vs 20), steering h1 → h2 symmetrically over r3.
simulate:
  - caption: "Each border copies 192.168.2.0/24 from Level 2 into its Level 1 LSP with its own Level 2 cost: r2 at 110 (its 100 link plus r4's 10), r3 at 20. Both set the up/down bit to 1, meaning 'came down from Level 2, never send it back up'."
    send:
      - {from: r2, to: r1, label: "L1 LSP: 192.168.2.0/24 m110 (Down)", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.2.0/24 m110", "Up/Down": "1"}, tag: ["IP Reach", "Up/Down"]}
      - {from: r3, to: r1, label: "L1 LSP: 192.168.2.0/24 m20 (Down)", color: "#2b8a3e", at: 0.1, pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.2.0/24 m20", "Up/Down": "1"}, tag: ["IP Reach", "Up/Down"]}
  - caption: "r1 now has a /24 that beats its 0.0.0.0/0 by longest-prefix match. L1 SPF adds its cost to each border: via r3 20 + 20 = 40, via r2 10 + 110 = 120. h1's traffic with destination address 192.168.2.10 goes south."
    send:
      - {path: [h1, r1, r3, r4, h2], label: "h1 → h2 optimal (cost 40)", color: "#e8590c", pdu: {proto: ICMP Echo request, Dst address: 192.168.2.10}}
  - caption: "The reply already went via r3, so the two directions now share the same south path. The default route still points at r2, for anything that wasn't leaked."
    send:
      - {path: [h2, r4, r3, r1, h1], label: "h2 → h1 symmetric (cost 40)", color: "#c2255c", pdu: {proto: ICMP Echo reply, Src address: 192.168.2.10}}
```

> **Think about it:** If `r3–r4` fails now, how does `r1` fail over for `192.168.2.0/24` — via `r2`'s leaked metric-110 entry or via `0.0.0.0/0`?

Here is that failure, step by step:

```show
title: The fast fiber fails
text: r3–r4 goes down after Task 1.
simplifies: A what-if; LSP floods and SPF runs squeezed into one step each.
tables:
  "r1's routes":
    columns: [prefix, next hop, cost]
    rows:
      - [192.168.2.0/24, r3, "40"]
      - ["0.0.0.0/0", r2, "10"]
simulate:
  - caption: The r3–r4 link fails. r3 has no Level 2 path to 192.168.2.0/24 any more, so it withdraws its leaked entry. With no Level 2 adjacency left, it also clears its ATT bit.
    links: {r3:e1-2: down}
    send: [{from: r3, to: r1, label: "L1 LSP r3: no leak, ATT=0", color: "#c92a2a", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r3.00-00", "ATT bit": "0"}}]
  - caption: r1 reruns SPF. r2's leaked 192.168.2.0/24 at 110 is still there, so r1 uses it at 10 + 110 = 120. The /24 still beats the default.
    tables: {"r1's routes": {set: [[192.168.2.0/24, r2, "120"]]}}
  - caption: Traffic for h2 now crosses the slow link through r2, the only way left, and r4 sends its replies back through r2 as well.
    send: [{path: [h1, r1, r2, r4, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
```

```quiz
question: "If r3–r4 fails after Task 1, which route does r1 use for 192.168.2.0/24?"
choices:
  - text: "r2's leaked /24 at 120: the /24 is still more specific than the default"
    correct: true
    why: "r3 withdraws its leak, but r2's is still in the Level 1 database. Longest-prefix match keeps r1 on a /24, now through r2."
  - text: "The default route via r2, because leaked routes vanish when any border link fails"
    why: "Only r3's leak goes. r2's leak is independent and still valid, so the default isn't needed for this prefix."
  - text: "r3's leaked route, until it ages out after 1200 s"
    why: "r3 re-originates its LSP without the leak straight away; nothing waits for lifetimes to expire."
```

```quiz
question: "After Task 1, where does r1's default route 0.0.0.0/0 point?"
choices:
  - text: "Still at r2, the nearest router with ATT set"
    correct: true
    why: "Leaking adds specific routes; it doesn't change how the default is chosen. Unleaked destinations still go to the nearest exit."
  - text: "At r3, because the leak showed r3 is the better exit"
    why: "The default is chosen by Level 1 cost to each ATT router alone. Leaked metrics only affect the leaked prefixes."
  - text: "Nowhere: leaking removes the default"
    why: "Both borders still set ATT, so the default stays, for every destination that wasn't leaked."
```

```quiz
question: "r2 hears r3's leak at a total of 50, cheaper than its own Level 2 path of 110. What may r2 advertise into Level 2 for 192.168.2.0/24?"
choices:
  - text: "Nothing based on that Level 1 entry: Up/Down = 1 forbids it"
    correct: true
    why: "RFC 5302 is absolute: a prefix that came down from Level 2 never goes back up, however cheap it looks."
  - text: "The cheaper path, at metric 50"
    why: "That's the loop hazard: if r4 withdrew the prefix, r2 and r3 could keep each other's stale copy alive (RFC 5305 §4.1)."
  - text: "Its own Level 2 path, re-leaked with Up/Down = 0"
    why: "r2 doesn't need to advertise r4's prefix into Level 2 at all; r4 originates it there itself."
```
<!-- /only -->
<!-- only: frr -->
- **No inter-level route leaking in FRR 10.4.1.** The original version of this lab leaks `192.168.2.0/24` and `10.255.0.4/32` from Level 2 into Level 1 and shows the Up/Down bit on the leaked prefixes. FRR 10.4.1 has no command for that (`redistribute ipv4` has no `isis` source, and `router isis` has no `leak` command), so this lab teaches leaking in the text and fixes the exit with `default-information originate ... metric` instead.
- With a real `0.0.0.0/0` prefix in its Level 1 LSDB, FRR on `r1` installed that prefix and no longer used the ATT-bit default, even though both borders still set ATT.
<!-- /only -->

## Summary

- The ATT-bit default carries no metric for the path beyond the border, so a Level 1 router can pick a poor exit.
- RFC 5302 route leaking puts chosen Level 2 prefixes into Level 1, each with the border's real Level 2 cost.
- Leaking gives up part of the scaling that areas bring. LSPs stay in their area, but every extra prefix takes memory, transmission and computation.
- A prefix leaked down carries Up/Down 1, and a border must never advertise it back into Level 2. This prevents a routing loop between the levels after the original source withdraws the prefix.
<!-- only: srl -->
- Routes are compared by type first and metric second, so a border keeps its own Level 2 route even when a leaked copy looks cheaper.
- In this lab SR Linux applied the export policy in both directions, so the policy also needs a statement that keeps Level 1 prefixes going up.
- You leaked two prefixes on both borders. r1 now reaches h2's network through r3 at a cost of 40, the same path the replies take, and r4 never saw the leaked copies come back.
<!-- /only -->
<!-- only: frr -->
- FRR 10.4 cannot leak between levels. It can originate a default route into Level 1 with a metric you choose, so that Level 1 routers compare total costs.
- A metric typed by hand does not follow the backbone. If a backbone link changes, the default keeps claiming the old cost, and with the always keyword it stays even when the border loses the backbone.
- You gave r2's default a metric of 100 and r3's a metric of 10. r1 now leaves through r3 at a total of 30 instead of r2 at 110. The return path is still missing.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Route leaking | Advertising chosen Level 2 prefixes into Level 1 with their Level 2 cost | Concepts for this lab |
| Up/Down bit | The top bit of TLV 135's control byte; 1 means the prefix came down from Level 2 | Concepts for this lab |
| TLV 135 | The LSP field that carries IPv4 prefixes with their metrics | Concepts for this lab |
| Longest-prefix match | The rule that a leaked /24 is preferred to the default route | Concepts for this lab |
| Preference order | Route type is compared before metric, so a leaked route ranks below a border's own Level 2 route | Concepts for this lab |
<!-- only: srl -->
| Re-advertised (R) flag | The RFC 7794 flag set on a prefix copied from one level to the other | Concepts for this lab |
| Export policy | The SR Linux routing policy that selects which prefixes are leaked | Configuring L2→L1 route leaking on r2 and r3 |
<!-- /only -->
<!-- only: frr -->
| Cost-aware default | A default route that a border originates into Level 1 with a metric for its own backbone cost | Concepts for this lab |
| The always keyword | Makes a border advertise the default even with no default route in its own table | Confirming what FRR offers and originating cost-aware defaults |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-levels-route-leaking
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-levels-route-leaking-frr
```
<!-- /only -->

Then continue with **Next lab ▶**.

## Security lens

<!-- only: srl -->
- A misconfigured or tampered route-leaking policy that leaks the entire L2 Link-State Database (LSDB) into a small L1 access router can exhaust its Forwarding Information Base (FIB) or Central Processing Unit (CPU).
- If a compromised L1 router injects a forged `/24` with `up-down: false` and a lower metric, it can hijack traffic inside Area `49.0001` and even propagate it up into Level 2.
- Notice it: `info from state network-instance default protocols isis instance core level 1 link-state-database` on SR Linux shows unexpected prefixes or `up-down false` on remote backbone subnets.
- Stop it: leak only explicit prefix sets (such as core loopbacks or key destinations), keep L1→L2 export policies strict, and authenticate LSPs (RFC 5304).
<!-- /only -->
<!-- only: frr -->
- Any L1 router that originates `0.0.0.0/0` with a low metric attracts all of the area's outbound traffic, and with `always` it keeps doing so even when it has no path to the backbone.
- Notice it: `show isis database detail` on `r1` shows `0.0.0.0/0` in an unexpected LSP, or `show ip route 0.0.0.0/0` moves to a router that is not a border.
- Stop it: authenticate L1 LSPs (RFC 5304), and tie each border's default to a real backbone route with a `route-map` rather than `always`.
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. A network could run flat Level 2 instead of L1/L2 plus RFC 5302 leaking. When does an L1/L2 hierarchy still pay for itself, and what does RFC 8667 (§2.1.2) say about propagating a Segment Routing Prefix Segment Identifier (Prefix-SID) for loopback `/32`s across levels?
2. Why does RFC 5302 forbid re-advertising an `up-down = 1` prefix from L1 back to L2 even when the L1 path cost looks lower than the direct L2 path?
<!-- /only -->
<!-- only: frr -->
1. A network could run flat Level 2 instead of L1/L2 plus leaking. When does an L1/L2 hierarchy still pay for itself, and what does RFC 8667 (§2.1.2) say about propagating a Segment Routing Prefix Segment Identifier (Prefix-SID) for loopback `/32`s across levels?
2. Why does RFC 5302 forbid announcing an `up/down = 1` prefix from L1 back into L2 even when the L1 path cost looks lower than the direct L2 path?
<!-- /only -->

## Reference

- [RFC 5302 §2–§3](https://www.rfc-editor.org/rfc/rfc5302.html#section-2) and [§3.2](https://www.rfc-editor.org/rfc/rfc5302.html#section-3.2): Domain-wide prefix distribution (L2→L1 leaking), Up/Down bit semantics, inter-level loop prevention, and the order of preference between Level 1, Level 2 and leaked routes; the trade between scalability and optimal routes (§1.2), why a Level 1 router's nearest-border default lacks metric information (§1.1); published October 2008, replacing RFC 2966 (Introduction)
- Tony Li, Tony Przygienda and Henk Smit, ["Domain-wide Prefix Distribution with Two-Level IS-IS"](https://www.rfc-editor.org/rfc/rfc2966.html), RFC 2966, October 2000: the first description of leaking Level 2 prefixes into Level 1 (Introduction)
<!-- only: srl -->
- [RFC 5305 §4](https://www.rfc-editor.org/rfc/rfc5305.html#section-4): Extended IP Reachability TLV 135, its Up/Down and Sub-TLV (S) bits; the loop the Up/Down bit prevents (§4.1)
<!-- /only -->
<!-- only: frr -->
- [RFC 1195 §1.2](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.2): Level 1 default routing toward attached L1/L2 routers
- [RFC 5305 §4.1](https://www.rfc-editor.org/rfc/rfc5305.html#section-4.1): the loop the Up/Down bit prevents
- [RFC 1142 §7.2.9.2](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.2.9.2): ATT is set only while Level 2 SPF reaches another area
<!-- /only -->
- [RFC 8667 §2.1.2](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1.2): Prefix-SID propagation across levels
<!-- only: srl -->
- [FRR IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): attached-bit receive ignore, default-information originate, redistribute sources
- [RFC 7794 §2.1](https://www.rfc-editor.org/rfc/rfc7794.html#section-2.1): IS-IS Prefix Attribute Flags sub-TLV (`readvertisement-flag` on leaked prefixes)
- [Nokia SR Linux 25.7 IS-IS guide](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): the `export-policy` option for L2→L1 route leaking
- Live output from this lab (Dec 2026): with an export policy holding only the Level 2→1 statement and `default-action reject`, `r3` stopped carrying `192.168.1.0/24` into Level 2 and `r4` moved to `r2` at metric 120; `r1`'s route table and traceroute before and after Task 1, Level 1 LSPs captured on `r1:e1-2`, `show isis database detail` on `r4`
<!-- /only -->
<!-- only: frr -->
- [FRRouting IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `default-information originate`, `attached-bit`, `redistribute`
- [RFC 7794 §2.1](https://www.rfc-editor.org/rfc/rfc7794.html#section-2.1): Prefix Attribute Flags (X, R, N) and the source router ID sub-TLVs (§2.2)
<!-- /only -->
