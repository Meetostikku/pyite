<!-- only: srl -->
# L1→L2 area summarization
<!-- /only -->
<!-- only: frr -->
# Advertising the area into Level 2 with a discard summary
<!-- /only -->

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) splits a big network into Level 1
areas joined by a Level 2 backbone (`isis-reading-levels-hierarchy`). In the first two labs of this
series, `levels-and-att-bit` and `route-leaking`, you built the borders of Area `49.0001` and gave the
routers inside it good ways out.

**Where summarization came from.** The two levels keep each area's links out of the backbone, but not
its addresses. Request for Comments (RFC) 1195, which added Internet Protocol (IP) routing to IS-IS in December 1990,
has each Level 2 router list every address reachable in its area. It also says that for the hierarchy
to scale to large domains, that list should be abbreviated, and that operators do it by configuring
summary addresses on the Level 2 routers by hand ([RFC 1195 §3.2](https://www.rfc-editor.org/rfc/rfc1195.html#section-3.2)).
This lab configures one.

**Where this lab fits.** This is the last of three labs in the IS-IS hierarchy series. It keeps the
two-area network of the series, and the IPv6 reading, `isis-reading-ipv6-multi-topology`, comes next.

## Before you start

<!-- only: srl -->
- `isis-reading-levels-hierarchy`: Level 1 (L1) areas and the Level 2 (L2) backbone that joins them, summarizing Level 1 into Level 2, metric inheritance, and partitioned-area hazards.
- `isis-levels-route-leaking`: leaking routes from Level 2 into Level 1, and the Up/Down bit.
<!-- /only -->
<!-- only: frr -->
- `isis-reading-levels-hierarchy`: Level 1 (L1) areas and the Level 2 (L2) backbone that joins them, summarizing Level 1 into Level 2, metric inheritance, and discard routes.
- `isis-levels-route-leaking-frr`: cost-aware default routes into Level 1.
<!-- /only -->

## Scenario

<!-- only: srl -->
Thanks to Level 2 to Level 1 (L2→L1) route leaking, traffic between `h1` and `h2` now follows the optimal south path (`r1–r3–r4`) in both directions. But `r2` and `r3` still advertise Area `49.0001`'s individual `/24` subnet (`192.168.1.0/24`) straight into the Level 2 backbone. In this lab you configure L1→L2 area summarization on both border routers. Then the backbone sees only one aggregate, `192.168.0.0/23`.
<!-- /only -->
<!-- only: frr -->
`h1 → h2` traffic now leaves Area `49.0001` through `r3`, but nothing comes back. The Level 2 backbone still has no route to `192.168.1.0/24`, because FRRouting (FRR) 10.4 does not carry Level 1 prefixes into Level 2. In this lab you advertise the whole area into the backbone as one summary, `192.168.0.0/23`, from both border routers.
<!-- /only -->

<!-- only: srl -->
| Node | Platform | Role | L1 cost to `192.168.1.0/24` | Summary in L2 |
|------|----------|------|-----------------------------|---------------|
| `r2` | Nokia Service Router Linux (SR Linux) | L1/L2 border | `20` (`10 + 10`) | `192.168.0.0/23` (metric `20`) |
| `r3` | SR Linux | L1/L2 border | `30` (`20 + 10`) | `192.168.0.0/23` (metric `30`) |
| `r4` | FRRouting (FRR) | L2 core (`49.0002`) | — | Learns `192.168.0.0/23` via `r3` (cost `40`) |
<!-- /only -->
<!-- only: frr -->
| Node | Role | L1 cost to `192.168.1.0/24` | Summary metric you set |
|------|------|-----------------------------|------------------------|
| `r2` | L1/L2 border | `20` (`10 + 10`) | `20` |
| `r3` | L1/L2 border | `30` (`20 + 10`) | `30` |
| `r4` | L2 core (`49.0002`) | — | Learns `192.168.0.0/23` via `r3` (cost `40`) |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
In the first two labs (`isis-levels-route-leaking`, and the reading lesson `isis-reading-levels-hierarchy`), you built an Intermediate System to Intermediate System (IS-IS) L1/L2 boundary. Then you fixed outbound routing with Request for Comments (RFC) 5302 route leaking. This final lab delivers the main scaling payoff of Level 1 areas: **L1→L2 area summarization**.
<!-- /only -->
<!-- only: frr -->
In the first two labs (`isis-levels-route-leaking-frr`, and the reading lesson `isis-reading-levels-hierarchy`), you built an Intermediate System to Intermediate System (IS-IS) L1/L2 boundary. Then you fixed outbound routing with cost-aware default routes. This final lab delivers the main scaling payoff of Level 1 areas, **L1→L2 area summarization**. With it comes the return path the backbone has been missing.
<!-- /only -->

**Why summarize into Level 2.** Imagine Area `49.0001` grows to fifty access `/24` subnets inside `192.168.0.0/18`. Without summarization, every access link that bounces inside the area costs the backbone work. `r2` and `r3` must rebuild their Level 2 Link State Protocol Data Units (LSPs) and flood them across the whole backbone. Every core router then reruns Shortest Path First (SPF).

<!-- only: srl -->
**L1→L2 summarization** (RFC 1195 §3.2) fixes that. It collapses all matching L1 prefixes, called components, into one aggregate in Level 2.
<!-- /only -->
<!-- only: frr -->
**L1→L2 summarization** (Request for Comments (RFC) 1195, §3.2) fixes that. It collapses all matching L1 prefixes, called components, into one aggregate in Level 2.
<!-- /only -->

<!-- only: srl -->
Here the components are `192.168.1.0/24` and any future `192.168.0.0/24`, and the aggregate is `192.168.0.0/23`. The border advertises the summary as long as **at least one** component is active in its L1 Link-State Database (LSDB). It withdraws the summary only when the last component disappears. So single access flaps stay hidden from the backbone.
<!-- /only -->
<!-- only: frr -->
Here the components are `192.168.1.0/24` and any future `192.168.0.0/24`, and the aggregate is `192.168.0.0/23`. On implementations with a `summary-address` command, the border advertises the summary as long as **at least one** component is active in its L1 Link-State Database (LSDB). It withdraws the summary only when the last component disappears. So single access flaps stay hidden from the backbone.
<!-- /only -->

Step through one access flap with and without the summary. Suppose `r1` also had a second subnet,
`192.168.0.0/24`, so the `/23` has two components:

<!-- only: srl -->
```show
title: A flapping /24 behind a /23
text: The h1 link on r1 (192.168.1.0/24) goes down. The table is what r4 holds.
simplifies: A what-if with a second component subnet the lab doesn't have; only r2's Level 2 LSP is drawn.
tables:
  "r4's routes into the area":
    columns: [prefix, state]
    rows:
      - [192.168.1.0/24, "installed"]
      - [192.168.0.0/24, "installed"]
simulate:
  - caption: Without a summary, the h1 link failing removes 192.168.1.0/24 from Level 1, so both borders regenerate their Level 2 LSPs and r4 reruns SPF.
    links: {r1:e1-3: down}
    send: [{from: r2, to: r4, label: "L2 LSP: -192.168.1/24", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.1/24 removed"}}]
    tables: {"r4's routes into the area": {set: [[192.168.1.0/24, "withdrawn"]]}}
  - caption: Every bounce of that one access link would repeat this across the whole backbone.
    links: {r1:e1-3: up}
    send: [{from: r2, to: r4, label: "L2 LSP: +192.168.1/24", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.1/24"}}]
    tables: {"r4's routes into the area": {set: [[192.168.1.0/24, "installed again"]]}}
  - caption: With 192.168.0.0/23 configured, r4 holds only the summary. The same failure leaves one component, 192.168.0.0/24, still active, so the summary doesn't change and nothing is flooded into Level 2.
    links: {r1:e1-3: down}
    tables: {"r4's routes into the area": {set: [[192.168.0.0/23, "unchanged"]], del: [192.168.1.0/24, 192.168.0.0/24]}}
    ports: {r4:eth1: {text: no churn, tone: ok}, r4:eth2: {text: no churn, tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A flapping /24 behind a /23
text: The h1 link on r1 (192.168.1.0/24) goes down. The table is what r4 holds.
simplifies: A what-if with a second component subnet the lab doesn't have, on a router that announces Level 1 prefixes into Level 2 (FRR 10.4 doesn't); only r2's Level 2 LSP is drawn.
tables:
  "r4's routes into the area":
    columns: [prefix, state]
    rows:
      - [192.168.1.0/24, "installed"]
      - [192.168.0.0/24, "installed"]
simulate:
  - caption: Without a summary, the h1 link failing removes 192.168.1.0/24 from Level 1, so both borders regenerate their Level 2 LSPs and r4 reruns SPF.
    links: {r1:eth3: down}
    send: [{from: r2, to: r4, label: "L2 LSP: -192.168.1/24", color: "#c92a2a", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, IP Reach: 192.168.1.0/24 removed}, new: [IP Reach]}]
    tables: {"r4's routes into the area": {set: [[192.168.1.0/24, "withdrawn"]]}}
  - caption: Every bounce of that one access link would repeat this across the whole backbone.
    links: {r1:eth3: up}
    send: [{from: r2, to: r4, label: "L2 LSP: +192.168.1/24", color: "#2b8a3e"}]
    tables: {"r4's routes into the area": {set: [[192.168.1.0/24, "installed again"]]}}
  - caption: With 192.168.0.0/23 advertised, r4 holds only the summary. An automatic summary stays because one component, 192.168.0.0/24, is still active; FRR 10.4's redistributed static summary stays whatever happens. Either way nothing is flooded into Level 2.
    links: {r1:eth3: down}
    tables: {"r4's routes into the area": {set: [[192.168.0.0/23, "unchanged"]], del: [192.168.1.0/24, 192.168.0.0/24]}}
    ports: {r4:eth1: {text: no churn, tone: ok}, r4:eth2: {text: no churn, tone: ok}}
```
<!-- /only -->

**Addresses don't have to match areas.** RFC 1195 requires no relationship between Internet Protocol (IP) addresses and areas, but routing scales better when there is some match between the two ([RFC 1195 §1.3](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.3)). The fold below gives the reasons.

<details class="deeper"><summary>Going deeper: why addresses and areas are independent</summary>

In 1990 RFC 1195 chose not to require any relationship between Internet Protocol (IP) addresses and areas. Its author's reasons were practical: routers may be installed in networks whose addresses are already assigned, and the limits of IP addressing restrict what can be assigned. He added that routing scales better when there is some match between the two ([RFC 1195 §1.3](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.3)).

</details>

<!-- only: srl -->
**Which metric the summary carries.** A summary route inherits the **lowest L1 metric** among its active components. In this lab:
- `r2` reaches `192.168.1.0/24` at L1 cost `10 (r2→r1) + 10 (r1 e1-3) = 20`, so `r2.00-00` advertises `192.168.0.0/23` in L2 at **metric `20`**.
- `r3` reaches `192.168.1.0/24` at L1 cost `20 (r3→r1) + 10 (r1 e1-3) = 30`, so `r3.00-00` advertises `192.168.0.0/23` in L2 at **metric `30`**.
<!-- /only -->
<!-- only: frr -->
**Which metric the summary carries.** An automatic summary inherits the **lowest L1 metric** among its active components. In this lab you reproduce that by hand:
- `r2` reaches `192.168.1.0/24` at L1 cost `10 (r2→r1) + 10 (r1's eth3) = 20`, so `r2.00-00` should advertise `192.168.0.0/23` in L2 at **metric `20`**.
- `r3` reaches `192.168.1.0/24` at L1 cost `20 (r3→r1) + 10 (r1's eth3) = 30`, so `r3.00-00` should advertise `192.168.0.0/23` in L2 at **metric `30`**.
<!-- /only -->
- `r4` adds its L2 link costs — `100 + 20 = 120` via `r2` vs `10 + 30 = 40` via `r3` — and installs `192.168.0.0/23 [115/40]` via `r3`.

Step through where each border's summary metric comes from:

<!-- only: srl -->
```show
title: The summary inherits the lowest component cost
text: Each border looks up its Level 1 cost to 192.168.1.0/24 and gives the /23 that metric.
simplifies: One component prefix; with several, each border would use the lowest of their costs.
tables:
  "Summary 192.168.0.0/23":
    columns: [border, L1 cost to component, L2 metric, r4's total]
    rows:
      - [r2, "-", "-", "-"]
      - [r3, "-", "-", "-"]
simulate:
  - caption: r2 reaches 192.168.1.0/24 at 10 to r1 plus 10 for r1's e1-3, so 20. r3 reaches it at 20 + 10 = 30.
    tables: {"Summary 192.168.0.0/23": {set: [[r2, "20", "-", "-"], [r3, "30", "-", "-"]]}}
  - caption: Each border advertises the /23 into Level 2 with that cost, and holds back the /24.
    send:
      - {from: r2, to: r4, label: "L2: 192.168.0.0/23 m20", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.0.0/23 m20"}}
      - {from: r3, to: r4, label: "L2: 192.168.0.0/23 m30", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.0.0/23 m30"}}
    tables: {"Summary 192.168.0.0/23": {set: [[r2, "20", "20", "-"], [r3, "30", "30", "-"]]}}
  - caption: r4 adds its own link cost to each, 100 + 20 = 120 and 10 + 30 = 40, and installs the /23 via r3. The summary hides the /24s but still carries a real cost, so r4's choice stays optimal.
    tables: {"Summary 192.168.0.0/23": {set: [[r2, "20", "20", "120"], [r3, "30", "30", "40 (best)"]]}}
    send: [{path: [r4, r3, r1, h1], label: "dst 192.168.1.10", color: "#c2255c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: The summary inherits the lowest component cost
text: Each border looks up its Level 1 cost to 192.168.1.0/24 and gives the /23 that metric.
simplifies: One component prefix; with several, each border would use the lowest of their costs.
tables:
  "Summary 192.168.0.0/23":
    columns: [border, L1 cost to component, L2 metric, r4's total]
    rows:
      - [r2, "-", "-", "-"]
      - [r3, "-", "-", "-"]
simulate:
  - caption: r2 reaches 192.168.1.0/24 at 10 to r1 plus 10 for r1's eth3, so 20. r3 reaches it at 20 + 10 = 30.
    tables: {"Summary 192.168.0.0/23": {set: [[r2, "20", "-", "-"], [r3, "30", "-", "-"]]}}
  - caption: Each border advertises the /23 into Level 2 with that cost. An automatic summary would work the cost out itself; on FRR 10.4 you type it with redistribute ipv4 static level-2 metric 20 on r2, and metric 30 on r3.
    send:
      - {from: r2, to: r4, label: "L2: 192.168.0.0/23 m20", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, IP Reach: 192.168.0.0/23, Metric: "20"}, tag: [IP Reach, Metric]}
      - {from: r3, to: r4, label: "L2: 192.168.0.0/23 m30", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, IP Reach: 192.168.0.0/23, Metric: "30"}, tag: [IP Reach, Metric]}
    tables: {"Summary 192.168.0.0/23": {set: [[r2, "20", "20", "-"], [r3, "30", "30", "-"]]}}
  - caption: r4 adds its own link cost to each, 100 + 20 = 120 and 10 + 30 = 40, and installs the /23 via r3. The summary hides the /24 but still carries a real cost, so r4's choice stays optimal.
    tables: {"Summary 192.168.0.0/23": {set: [[r2, "20", "20", "120"], [r3, "30", "30", "40 (best)"]]}}
    send: [{path: [r4, r3, r1, h1], label: "dst 192.168.1.10", color: "#c2255c"}]
```
<!-- /only -->

<!-- only: srl -->
**Two rules for safe summarization.** First, configure the **identical** summary on every border router of the area. Say `r2` summarizes to `/23` while `r3` keeps advertising the more specific `/24`. Longest-prefix match then pins 100% of backbone traffic onto `r3`, whatever the L2 metrics say. Second, each border should install a **discard (null) route** for the summary, `192.168.0.0/23`. Then packets aimed at unused addresses inside the summary (such as `192.168.0.1`) are dropped at once. Without it, they can loop back and forth against a default route.
<!-- /only -->
<!-- only: frr -->
**Two rules for safe summarization.** First, configure the **identical** summary on every border router of the area. Say `r2` summarizes to `/23` while `r3` keeps advertising the more specific `/24`. Longest-prefix match then pins 100% of backbone traffic onto `r3`, whatever the L2 metrics say. Second, each border should install a **discard (null) route** for the summary, `192.168.0.0/23`. Then packets aimed at unused addresses inside the summary (such as `192.168.0.50`) are dropped at once. Without it, they can loop back and forth against a default route.
<!-- /only -->

<!-- only: srl -->
Step through both rules being broken, one at a time:
<!-- /only -->
<!-- only: frr -->
Step through both rules being broken, one at a time. On FRR the discard route is also the summary's source, so you can't forget it; other platforms make it optional.
<!-- /only -->

<!-- only: srl -->
```show
title: Mismatched summaries, and the missing discard route
text: Two what-ifs on this lab's routers.
simplifies: The second what-if assumes r2 has a default route pointing toward r4, as a border with a backbone default would.
simulate:
  - caption: Rule one broken. r2 advertises 192.168.0.0/23 but r3 still advertises 192.168.1.0/24. For 192.168.1.10 the /24 is the longer match, so r4 sends every packet to r3. Here that's also the cheaper path, but if r3–r4 were the slow link, metrics couldn't move it.
    send:
      - {from: r2, to: r4, label: "L2: 192.168.0.0/23", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.0.0/23"}}
      - {from: r3, to: r4, label: "L2: 192.168.1.0/24", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.1.0/24"}}
      - {path: [r4, r3, r1, h1], label: "dst 192.168.1.10", color: "#e8590c", at: 0.9}
  - caption: Rule two broken. A packet for 192.168.0.1, unused space inside the /23, reaches r2. r2 has no specific route for it. Without a discard route it follows its default back toward r4, and r4 sends it to the /23 again, until the Time to Live (TTL) runs out.
    send:
      - {from: r4, to: r2, label: "dst 192.168.0.1", color: "#e8590c"}
      - {from: r2, to: r4, label: "dst 192.168.0.1 (loop)", color: "#c92a2a", at: 0.8}
  - caption: With a discard route for 192.168.0.0/23, r2 drops the packet the first time it arrives.
    send: [{from: r4, to: r2, label: "dst 192.168.0.1", color: "#c92a2a", drop: "discard route"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Mismatched summaries, and the missing discard route
text: Two what-ifs on this lab's routers.
simplifies: The second what-if assumes r2 has a default route pointing toward r4, as a border with a backbone default would.
simulate:
  - caption: Rule one broken. r2 advertises 192.168.0.0/23 but r3 still advertises 192.168.1.0/24. For 192.168.1.10 the /24 is the longer match, so r4 sends every packet to r3. Here that's also the cheaper path, but if r3–r4 were the slow link, metrics couldn't move it.
    send:
      - {from: r2, to: r4, label: "L2: 192.168.0.0/23", color: "#2b8a3e"}
      - {from: r3, to: r4, label: "L2: 192.168.1.0/24", color: "#c92a2a"}
      - {path: [r4, r3, r1, h1], label: "dst 192.168.1.10", color: "#e8590c", at: 0.9}
  - caption: Rule two broken. A packet for 192.168.0.50, unused space inside the /23, reaches r2. r2 has no specific route for it. Without a discard route it follows its default back toward r4, and r4 sends it to the /23 again, until the Time to Live (TTL) runs out.
    send:
      - {from: r4, to: r2, label: "dst 192.168.0.50", color: "#e8590c"}
      - {from: r2, to: r4, label: "dst 192.168.0.50 (loop)", color: "#c92a2a", at: 0.8}
  - caption: With a discard route for 192.168.0.0/23, r2 drops the packet the first time it arrives.
    send: [{from: r4, to: r2, label: "dst 192.168.0.50", color: "#c92a2a", drop: "discard route"}]
```
<!-- /only -->

<!-- only: srl -->
Note that summarization only compresses what goes from L1 up into L2. Inside Area `49.0001`, `r1`, `r2` and `r3` still keep the exact `/24` component route in their Level 1 LSDBs. So forwarding inside the area never loses precision.
<!-- /only -->
<!-- only: frr -->
**How you build it on FRR 10.4.** FRR 10.4 has no IS-IS `summary-address`. And as the first lab showed, it does not announce Level 1 prefixes into Level 2 at all. But it can announce anything in its routing table that you **redistribute**. So you build the summary from the two pieces the rules above call for. The first is the discard route itself (`ip route 192.168.0.0/23 Null0`). The second redistributes it into Level 2 with the inherited metric (`redistribute ipv4 static level-2 metric 20`).

Note that summarization only compresses what goes into Level 2. Inside Area `49.0001`, `r1`, `r2` and `r3` still keep the exact `/24` in their Level 1 LSDBs. So forwarding inside the area never loses precision.
<!-- /only -->

**What the summary looks like inside the LSP.** After the task, `r3.00-00` will carry the line `Extended IP Reachability: 192.168.0.0/23 (Metric: 30)`. That line is one entry in a Type-Length-Value (TLV) field of type 135, the Extended Internet Protocol (IP) Reachability TLV (RFC 5305 §4).

Each entry is small: a 4-byte metric, one control byte, then only as many prefix bytes as the prefix length needs. A `/23` has 23 significant bits, so it takes 3 bytes (`192.168.0`). A `/32` loopback takes all 4, and a default route `0.0.0.0/0` takes none.

<!-- only: srl -->
```figure
type: header
title: One Extended IP Reachability entry, the summary in r3's Level 2 LSP
note: "Layout from RFC 5305 §4. Several entries can share one TLV 135."
fields:
  - {name: Metric, bits: 32, value: 30, highlight: true, about: "the lowest Level 1 cost to a component, inherited by the summary"}
  - {name: Up/Down, short: U/D, bits: 1, value: 0, about: "1 only when a prefix was carried down from Level 2 into Level 1"}
  - {name: Sub-TLVs present, short: S, bits: 1, about: "1 if sub-TLVs follow the prefix"}
  - {name: Prefix Length, short: Len, bits: 6, value: 23, highlight: true}
  - {name: Prefix, bytes: "0-4", value: 192.168.0, about: "only the significant bytes: 3 for a /23"}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: One Extended IP Reachability entry, the summary in r3's Level 2 LSP
note: "Layout from RFC 5305 §4. Several entries can share one TLV 135."
fields:
  - {name: Metric, bits: 32, value: 30, highlight: true, about: "the cost you typed with redistribute ... metric 30"}
  - {name: Up/Down, short: U/D, bits: 1, value: 0, about: "1 only when a prefix was carried down from Level 2 into Level 1"}
  - {name: Sub-TLVs present, short: S, bits: 1, about: "1 if sub-TLVs follow the prefix"}
  - {name: Prefix Length, short: Len, bits: 6, value: 23, highlight: true}
  - {name: Prefix, bytes: "0-4", value: 192.168.0, about: "only the significant bytes: 3 for a /23"}
```
<!-- /only -->

Two fields in that entry matter for this series. The **metric** is 32 bits wide. The original TLVs 128 and 130 of RFC 1195 allowed only 0–63. That is why costs like `100` on the `r2–r4` link are possible at all (`wide` metrics).

The **up/down bit** is loop protection between levels. A prefix starts with it at `0` when first injected. A border that copies a Level 2 prefix *down* into Level 1 sets it to `1`. A border never carries a prefix with the bit set back up into Level 2 (RFC 5305 §4.1). So a route can't circle from Level 2 into an area and back out. Your summary goes up, not down, so its bit stays `0`.

<details class="deeper"><summary>Going deeper: summary metrics, discard routes, and what you must never summarize</summary>

<!-- only: srl -->
**Which metric a summary gets is a choice.** RFC 1195 §3.2, which introduced summary addresses, has the metric configured by hand along with the address. Implementations since offer other choices. Nokia Service Router Operating System (SR OS), for one, documents the smallest metric among the more specific routes. This lab shows the same on SR Linux: `20` from `r2`, `30` from `r3`, with no metric configured.
<!-- /only -->
<!-- only: frr -->
**Which metric a summary gets is a choice.** RFC 1195 §3.2, which introduced summary addresses, has the metric configured by hand along with the address. Implementations since offer other choices. Nokia Service Router Operating System (SR OS), for one, documents the smallest metric among the more specific routes, and this lab reproduces that by hand.
<!-- /only -->

<!-- only: srl -->
The alternative is a fixed metric set by hand, as the FRR version of this lab does. Each has a cost. With "lowest", the summary's metric changes whenever the cheapest component comes or goes. So a flap can still cause a Level 2 LSP update (only the metric changes, but it is still an update). A fixed metric hides every flap, but it can no longer tell the backbone which border is really closer.
<!-- /only -->
<!-- only: frr -->
The alternative is a fixed metric that never changes. Each has a cost. With "lowest", the summary's metric changes whenever the cheapest component comes or goes. So a flap can still cause a Level 2 LSP update (only the metric changes, but it is still an update). A fixed metric hides every flap, but it can no longer tell the backbone which border is really closer.
<!-- /only -->

**The discard route.** A border that advertises `192.168.0.0/23` attracts traffic for every address in
it, including ones nobody uses. Without a local route for the whole `/23`, such a packet matches the
border's own default (or another border's summary) and bounces between routers until its Time to
Live (TTL) runs out, burning bandwidth on every hop.

With a discard route (a route to a null
interface for the summary), the border drops it at once and the more specific component routes still
win by longest-prefix match. RFC 1195 §3.2 asks for the same outcome: when the best match for a packet is the router's own manually configured summary and no component is reachable, the packet must be discarded.

**Partitioned areas.** If a link failure splits Area `49.0001` so that `r1` is reachable only from
`r3`, both borders still advertise the same `/23`, because each still has *some* component. Backbone
routers keep sending half the traffic to `r2`, which can't deliver it. Summaries trade visibility for
stability; the safeguard is to build every area with redundant Level 1 paths between its borders.

**Never summarize loopbacks used by other protocols.** Border Gateway Protocol (BGP) next hops, Label
Distribution Protocol (LDP) label bindings and Segment Routing prefix labels are all tied to exact
`/32` host routes. RFC 5036 says an LDP router should not use a label unless its routing table has an entry that exactly matches the
prefix, such as a `/32` loopback (RFC 5036 §3.5.7.1), so hiding loopbacks behind a summary quietly breaks
Multiprotocol Label Switching (MPLS) paths across the area even though every ping works. So keep
loopbacks in a separate range and leave them unsummarized.

</details>

## Summarizing Area 49.0001 into Level 2

<!-- only: srl -->
```mermaid
flowchart LR
  r1["r1 (L1)<br/>192.168.1.0/24"] -->|m10| r2["r2 (L1/L2)<br/>summarize → 192.168.0.0/23 (m20)"]
  r1 -->|m20| r3["r3 (L1/L2)<br/>summarize → 192.168.0.0/23 (m30)"]
  r2 -->|L2 m100| r4["r4 (L2)<br/>192.168.0.0/23 via r3 (cost 40)"]
  r3 -->|L2 m10| r4
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  r1["r1 (L1)<br/>192.168.1.0/24"] -->|m10| r2["r2 (L1/L2)<br/>192.168.0.0/23 → Null0, m20"]
  r1 -->|m20| r3["r3 (L1/L2)<br/>192.168.0.0/23 → Null0, m30"]
  r2 -->|L2 m100| r4["r4 (L2)<br/>192.168.0.0/23 via r3 (40)"]
  r3 -->|L2 m10| r4
```
<!-- /only -->

<!-- only: srl -->
**Predict.** The Concepts worked out what `r4` will learn. Task 1 configures only the summary address. Before applying it, predict what happens on the borders themselves: will `r2` and `r3` hold a discard route for `192.168.0.0/23`, or must you add one?
<!-- /only -->
<!-- only: frr -->
The discard route does not break traffic to the area on the border itself. For `192.168.1.10`, the longest match on `r2` and `r3` is still the Level 1 route `192.168.1.0/24` via `r1`, not the discard `/23`. Only addresses inside the `/23` with no more specific route end in `Null0`.
<!-- /only -->

<!-- only: srl -->
**Task 1.** On **both** `r2` and `r3` (SR Linux), summarize Area `49.0001`'s access range into Level 2 as `192.168.0.0/23`:
<!-- /only -->
<!-- only: frr -->
Configure the summary on **both** borders. If only `r2` advertised it, all return traffic would cross `r2`'s metric-100 Wide Area Network (WAN) link. And if one border advertised a more specific `/24`, `r4` would always prefer it by longest-prefix match, whatever the metrics.
<!-- /only -->

<!-- only: srl -->
```on:r2
enter candidate
set / network-instance default protocols isis instance core inter-level-propagation-policies level1-to-level2 summary-address 192.168.0.0/23
commit now
```
<!-- /only -->
<!-- only: frr -->
**Predict.** The Concepts worked out which route `r4` will install. Before applying Task 1 on `r2` and `r3`, predict two things they left open. How soon after your commit will `r4` learn the `/23`? And how far will a traceroute from `h1` to `192.168.0.50`, an unused address inside the summary, get before it stops?

**Task 1.** On **both** `r2` and `r3`, create the discard route and redistribute it into Level 2, with metric `20` on `r2` and `30` on `r3`:

```on:r2
configure terminal
ip route 192.168.0.0/23 Null0
router isis core
 redistribute ipv4 static level-2 metric 20
exit
end
```

```on:r3
configure terminal
ip route 192.168.0.0/23 Null0
router isis core
 redistribute ipv4 static level-2 metric 30
exit
end
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    router isis core
     summary-address 192.168.0.0 255.255.254.0 level-2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-l1.html
eos:
  cmd: |
    router isis core
     summary-address 192.168.0.0/23 level-2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

<!-- only: srl -->
```on:r3
enter candidate
set / network-instance default protocols isis instance core inter-level-propagation-policies level1-to-level2 summary-address 192.168.0.0/23
commit now
```
<!-- /only -->
<!-- only: frr -->
Give it about 40 seconds, then check the summary in `r3`'s Level 2 LSP and `r4`'s routes. Why the wait? FRR rebuilds a router's LSP at most once per `lsp-gen-interval` (30 seconds by default). So the LSP that carries the summary can follow your change by up to half a minute.
<!-- /only -->

<!-- only: srl -->
Verify the summarized Level 2 route on `r4` and confirm end-to-end symmetric reachability between `h1` and `h2`:
<!-- /only -->
<!-- only: frr -->
When we measured it in three runs, `r4` had the `/23` 34 to 38 seconds after the configuration. `h1` reached `h2` after 34 to 36 seconds. The lab's checks wait that long for you, so **Check** passes even if you click it straight away:
<!-- /only -->

<!-- only: srl -->
```on:r4
show ip route isis
show isis database detail
```
<!-- /only -->
<!-- only: frr -->
```on:r4
show isis database detail r3.00-00
show ip route isis
```
<!-- /only -->

<!-- only: srl -->
```bash on:h1
ping -c 3 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
```
<!-- /only -->
<!-- only: frr -->
```text
r3.00-00                  109   0x00000003  0x9833    1120    0/0/0
  Hostname: r3
  Extended Reachability: 0000.0000.0004.00 (Metric: 10)
  Extended IP Reachability: 10.0.2.0/31 (Metric: 20)
  Extended IP Reachability: 10.255.0.3/32 (Metric: 10)
  Extended IP Reachability: 10.0.4.0/31 (Metric: 10)
  Extended IP Reachability: 192.168.0.0/23 (Metric: 30)

I>* 192.168.0.0/23 [115/40] via 10.0.4.0, eth2, weight 1, 00:00:35
```
<!-- /only -->

<!-- only: srl -->
On `r4`, `192.168.1.0/24 [115/40]` disappears. In its place is `192.168.0.0/23 [115/40] via 10.0.4.0, eth2` (`r3`). Both `r2.00-00` and `r3.00-00` in Level 2 advertise `Extended IP Reachability: 192.168.0.0/23`, each with its inherited metric: `Metric: 20` on `r2`, `Metric: 30` on `r3`. Both **Traceroute h1 → h2** and **Traceroute h2 → h1** traverse `r1–r3–r4` symmetrically. From `show isis database detail` on `r4`, filtered to the LSP headers and the `192.168` lines:
<!-- /only -->
<!-- only: frr -->
`r4` installs `192.168.0.0/23 [115/40] via 10.0.4.0`. The full `show isis database detail` shows each border's metric: `20` in `r2.00-00`, `30` in `r3.00-00`.
<!-- /only -->

<!-- only: srl -->
```text
r2.00-00                  152   0x00000005  0xe878    1190    0/0/0
  Extended IP Reachability: 192.168.0.0/23 (Metric: 20)
r3.00-00                  152   0x00000005  0x48a8    1191    0/0/0
  Extended IP Reachability: 192.168.0.0/23 (Metric: 30)
r4.00-00             *    120   0x00000002  0x898b    1136    0/0/0
  Extended IP Reachability: 192.168.2.0/24 (Metric: 10)
```
<!-- /only -->
<!-- only: frr -->
Now test end to end from both hosts, and send one probe into the unused half of the summary:
<!-- /only -->

<!-- only: srl -->
**The discard route is already there.** On SR Linux you don't add it yourself. Right after the commit, `show network-instance default route-table ipv4-unicast prefix 192.168.0.0/23` on `r2` and on `r3` showed:
<!-- /only -->
<!-- only: frr -->
```bash on:h1
ping -c 2 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
traceroute -n -q1 -w1 -m 6 192.168.0.50
```
<!-- /only -->

<!-- only: srl -->
```text
| 192.168.0.0/23 | 2048 | isis | isis_mgr | True | default | 1 | 255 | blackholed | blackholed |
```
<!-- /only -->
<!-- only: frr -->
```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.031 ms
 2  10.0.2.1  0.044 ms
 3  10.0.4.1  0.037 ms
 4  192.168.2.10  0.021 ms
traceroute to 192.168.0.50 (192.168.0.50), 6 hops max, 60 byte packets
 1  192.168.1.1  0.012 ms
 2  *
 3  *
 4  *
 5  *
 6  *
```
<!-- /only -->

<!-- only: srl -->
It is an IS-IS route with preference `255`, the worst possible, and next hop `blackholed`. Any real route for an address inside the `/23` wins by longest match. Only addresses nobody owns fall through to it. We tested it with `traceroute -n -q1 -w1 -m8 192.168.0.1` from `h2`, an address inside the summary that no router has. Hop 1 was `192.168.2.1`, hop 2 `10.0.4.0` (`r3`), then nothing. `r3` dropped the probes silently, with no loop back toward `r4`.
<!-- /only -->
<!-- only: frr -->
```bash on:h2
traceroute -n -q1 -w1 192.168.1.10
```
<!-- /only -->

<!-- only: srl -->
```show
title: The summary arriving at r4
text: Live. Keep this card active while you commit the summary on r3; its new Level 2 LSP, with 192.168.0.0/23 in place of 192.168.1.0/24, crosses here.
live:
  link: r4:eth2
  filter: isis
  label: IS-IS
  color: "#2b8a3e"
```
<!-- /only -->
<!-- only: frr -->
```text
traceroute to 192.168.1.10 (192.168.1.10), 30 hops max, 60 byte packets
 1  192.168.2.1  0.040 ms
 2  10.0.4.0  0.026 ms
 3  10.0.2.0  0.025 ms
 4  192.168.1.10  0.020 ms
```

Both directions now cross `r1–r3–r4`. The probe to `192.168.0.50` gets no answer after `r1`: `r3` drops it on its discard route instead of looping it.

Step through the two summaries reaching `r4`, the return traffic they carry, and the probe into the unused half:

```show
title: L1→L2 area summary 192.168.0.0/23 from both borders
text: After Task 1, both borders put 192.168.0.0/23 into Level 2 with the metric you set (20 on r2, 30 on r3), and r4 picks r3 (total cost 40) for return traffic to h1.
tables:
  "r4: routes to 192.168.0.0/23":
    columns: [via, cost, installed]
    rows: []
simulate:
  - caption: Each border redistributes its discard route into its Level 2 LSP, r2 at metric 20 and r3 at metric 30, and floods it to r4.
    send:
      - {from: r2, to: r4, label: "L2 LSP: 192.168.0.0/23 (m20)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, Prefix: 192.168.0.0/23 metric 20}, new: [Prefix], tag: [Prefix]}
      - {from: r3, to: r4, label: "L2 LSP: 192.168.0.0/23 (m30)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, Prefix: 192.168.0.0/23 metric 30}, new: [Prefix], tag: [Prefix]}
  - caption: r4 adds its own Level 2 cost to each border. Via r2 is 100 + 20 = 120, via r3 is 10 + 30 = 40, so r4 installs the /23 via r3.
    tables: {"r4: routes to 192.168.0.0/23": {set: [[r2, "120", "no"], [r3, "40", "yes"]]}}
  - caption: h2's reply with destination address 192.168.1.10 matches the /23 on r4 and goes to r3. On r3 the longer Level 1 route 192.168.1.0/24 wins over the discard route, so it continues to r1 and h1. Both directions now cross r3.
    send:
      - {path: [h2, r4, r3, r1, h1], label: "h2 → h1 via /23 summary (cost 40)", color: "#c2255c", pdu: {proto: ICMP Echo Reply, Source IP: 192.168.2.10, Destination IP: 192.168.1.10}}
  - caption: h1's probe to 192.168.0.50 takes r1's default route to r3. Nothing more specific than the /23 matches it there, so r3's discard route drops it instead of sending it on.
    send:
      - {path: [h1, r1, r3], label: "probe 192.168.0.50", color: "#e8590c", drop: "discard (/23 to Null0)", pdu: {proto: UDP traceroute probe, Source IP: 192.168.1.10, Destination IP: 192.168.0.50}}
```
<!-- /only -->

### What happened

<!-- only: srl -->
Both border routers stopped sending `192.168.1.0/24` into Level 2. Instead they originated `192.168.0.0/23` with their own L1 costs (`20` and `30`). On `r4`, Level 2 SPF compared `100 + 20 = 120` via `r2` against `10 + 30 = 40` via `r3`, and installed `192.168.0.0/23` via `r3`. The backbone database stays summarized, while end-to-end forwarding stays optimal and symmetric.
<!-- /only -->
<!-- only: frr -->
Both borders announced `192.168.0.0/23` into Level 2 as a redistributed prefix, with the metric you set. On `r4`, Level 2 SPF compared `100 + 20 = 120` via `r2` against `10 + 30 = 40` via `r3`, and installed the summary via `r3`. The backbone holds one prefix for the whole area, and end-to-end forwarding is optimal and symmetric.
<!-- /only -->

<!-- only: srl -->
Step through the two summaries reaching `r4`, and the traffic that follows them:
<!-- /only -->
<!-- only: frr -->
> **Think about it:** Suppose `r1–r3` fails while `r1` is still reachable via `r2`. `r3` keeps advertising `192.168.0.0/23`, because a static route does not care about Level 1 at all. Where does return traffic go, and why would an automatic `summary-address` (which disappears when its last component does) behave better?
<!-- /only -->

<!-- only: srl -->
```show
title: L1→L2 area summarization into 192.168.0.0/23
text: Both borders replace 192.168.1.0/24 with 192.168.0.0/23 in Level 2 carrying their respective L1 costs (20 vs 30), and r4 picks r3 (total cost 40).
simulate:
  - caption: "Each border stops putting 192.168.1.0/24 in its Level 2 LSP and advertises 192.168.0.0/23 instead, at its own Level 1 cost to the component: r2 at 10 + 10 = 20, r3 at 20 + 10 = 30."
    send:
      - {from: r2, to: r4, label: "L2 LSP: 192.168.0.0/23 (m20)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.0.0/23 m20"}, tag: ["IP Reach"]}
      - {from: r3, to: r4, label: "L2 LSP: 192.168.0.0/23 (m30)", color: "#2b8a3e", at: 0.1, pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.0.0/23 m30"}, tag: ["IP Reach"]}
  - caption: "r4's Level 2 SPF adds its own cost to each border: via r2 100 + 20 = 120, via r3 10 + 30 = 40. It installs 192.168.0.0/23 via r3, where 192.168.1.0/24 used to be."
  - caption: "Traffic for h1 follows the /23 to r3. Inside the area r3 still has the exact /24 in its Level 1 database, so it forwards to r1 as before. The backbone holds one shorter entry, and the path is still the best one."
    send:
      - {path: [h2, r4, r3, r1, h1], label: "h2 → h1 via /23 summary (cost 40)", color: "#c2255c", pdu: {proto: ICMP Echo request, Src address: 192.168.2.10}}
```
<!-- /only -->
<!-- only: frr -->
Here is that failure, step by step:
<!-- /only -->

<!-- only: srl -->
> **Think about it:** Suppose `r1–r3` fails while `r1` is still reachable via `r2`. Because `r2` and `r3` have no direct L1 link between them, what happens to `r3`'s summary `192.168.0.0/23`, and why do real designs place a direct L1/L2 link between redundant border routers?
<!-- /only -->
<!-- only: frr -->
```show
title: r3 cut off from the area, still advertising the /23
text: A what-if after Task 1, in which the r1–r3 link fails.
simplifies: LSP floods and SPF runs are squeezed into one step each.
tables:
  "r4's route to 192.168.0.0/23":
    columns: [via, cost]
    rows:
      - [r3, "40 (best)"]
      - [r2, "120"]
simulate:
  - caption: r1–r3 fails. r3 loses its only Level 1 path to r1, so 192.168.1.0/24 leaves r3's Level 1 database and routing table.
    links: {r1:eth2: down}
    ports: {r3:eth1: {text: "L1 down", tone: bad}}
  - caption: The /23 on r3 is a static discard route, which doesn't look at Level 1 at all, so r3 keeps advertising it at 30 and r4 keeps choosing r3 at 40.
    send: [{from: r3, to: r4, label: "L2: 192.168.0.0/23 m30", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, IP Reach: 192.168.0.0/23, Metric: "30"}, tag: [IP Reach, Metric]}]
  - caption: h2's replies with destination address 192.168.1.10 go to r3, whose longest match is now the discard /23. r3 drops them, though r2 still has a working path.
    send: [{path: [h2, r4, r3], label: "dst 192.168.1.10", color: "#c92a2a", drop: "r3: discard route"}]
  - caption: An automatic summary-address would have been withdrawn with its last component, leaving r4 the /23 via r2 at 120. Slower, but working.
    tables: {"r4's route to 192.168.0.0/23": {set: [[r3, "withdrawn (automatic summary)"], [r2, "120 (best)"]]}}
    send: [{path: [h2, r4, r2, r1, h1], label: "dst 192.168.1.10", color: "#c2255c"}]
```
<!-- /only -->

<!-- only: srl -->
We tried it: `labctl link isis-levels-area-summarization r1:e1-2 down`. Within 10 seconds, `r3.00-00` no longer carried any `192.168` prefix. `r4` showed `192.168.0.0/23 [115/120] via 10.0.3.0, eth1` (through `r2`). `h2`'s traceroute to `h1` went `192.168.2.1`, `10.0.3.0`, `10.0.1.0`, `192.168.1.10`. `r3`'s blackhole route went with its summary: `r3` itself now reached the `/23` through `r4`, at metric 130. Bringing the link back restored the original picture.
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After Task 1, what does r4 hold for h1's subnet, and via which border?"
choices:
  - text: "192.168.0.0/23 via r3, at 10 + 30 = 40"
    correct: true
    why: "Both borders redistribute the /23 with the metric you typed. r4 adds its link costs and r3 wins."
  - text: "192.168.1.0/24 via r3"
    why: "FRR 10.4 never announced the /24 into Level 2, as the first lab showed. The /23 is the first route r4 has to the area."
  - text: "192.168.0.0/23 via r2, because r2 advertises the lower metric (20)"
    why: "r2's summary is cheaper, but r4 must first cross r2's 100 link: 120 against 40 through r3."
```
<!-- /only -->

<!-- only: srl -->
Step through that failure, then a busier area where it goes wrong:
<!-- /only -->
<!-- only: frr -->
```quiz
question: "A packet with destination address 192.168.1.10 reaches r3. Does r3's discard route for 192.168.0.0/23 drop it?"
choices:
  - text: "No: the Level 1 route 192.168.1.0/24 is a longer match, so r3 forwards it to r1"
    correct: true
    why: "Longest-prefix match picks the /24 over the /23. Only addresses in the /23 with no more specific route end in Null0."
  - text: "Yes: a discard route drops everything inside its range"
    why: "A discard route is an ordinary route with a drop action, and loses to any longer match."
  - text: "Yes, unless r3 is the DIS"
    why: "DIS election only matters on broadcast LANs and has nothing to do with forwarding lookups."
```
<!-- /only -->

<!-- only: srl -->
```show
title: When r3 is cut off from the area
text: r1–r3 fails; r2 and r3 have no Level 1 link of their own.
simplifies: The last step is a what-if with a second subnet reachable only from r3.
simulate:
  - caption: r1–r3 fails. r3 now has no Level 1 path to r1 at all, so 192.168.1.0/24 leaves r3's Level 1 database. Its last component is gone, so r3 withdraws its /23.
    links: {r1:e1-2: down}
    send: [{from: r3, to: r4, label: "L2: -192.168.0.0/23", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.0.0/23 removed"}}]
  - caption: r4 still has r2's /23 at 120 and sends traffic for h1 that way. Slower, but it works.
    send: [{path: [r4, r2, r1, h1], label: "dst 192.168.1.10", color: "#c2255c"}]
  - caption: Now suppose r3 had its own component subnet inside the /23. r3 would keep advertising the /23 at the cheaper cost, so r4 would send h1's traffic to r3, which can no longer reach r1. With a discard route, r3 drops it. A Level 1 link between r2 and r3 would have kept the area in one piece.
    send: [{from: r4, to: r3, label: "dst 192.168.1.10", color: "#c92a2a", drop: "area split"}]
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why is an automatic summary-address safer than this lab's static discard summary if r1–r3 fails?"
choices:
  - text: "It disappears with its last component, so r4 moves to r2 instead of sending traffic into r3's discard route"
    correct: true
    why: "The static route doesn't watch Level 1; it keeps r3 advertising a /23 it can no longer reach."
  - text: "It gives the summary a lower metric"
    why: "The metric question is separate; the problem is that the static summary never goes away."
  - text: "It also leaks the /24 into Level 2"
    why: "A summary's job is the opposite: it hides the components from Level 2."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "After Task 1, what does r4 hold for h1's subnet, and via which border?"
choices:
  - text: "192.168.0.0/23 via r3, at 10 + 30 = 40"
    correct: true
    why: "Both borders advertise only the /23, each with its Level 1 cost to the component. r4 adds its link costs and r3 wins."
  - text: "192.168.1.0/24 via r3, as before"
    why: "Once summarized, the borders hold the /24 back from Level 2, so r4 no longer sees it."
  - text: "192.168.0.0/23 via r2, because r2 advertises the lower metric (20)"
    why: "r2's summary is cheaper, but r4 must first cross r2's 100 link: 120 against 40 through r3."
```
<!-- /only -->
<!-- only: frr -->
## Implementation notes
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Inside area 49.0001, does r1 still have the exact 192.168.1.0/24 route after summarization?"
choices:
  - text: "Yes: summarization only changes what the borders advertise into Level 2"
    correct: true
    why: "Level 1 LSPs are untouched, so routers in the area keep every component prefix and forward precisely."
  - text: "No: every router in the area switches to the /23"
    why: "The summary is a Level 2 advertisement. Nothing about it is flooded back into Level 1."
  - text: "Only r2 and r3 keep it"
    why: "r1 originates the /24 itself in Level 1; summarization on the borders doesn't remove it anywhere in the area."
```

```quiz
question: "Why should each border install a discard route for its summary?"
choices:
  - text: "So packets for unused addresses inside the summary are dropped at once instead of looping"
    correct: true
    why: "Without one, a border with no specific route can bounce such a packet back toward the backbone, which sends it straight back to the summary."
  - text: "So the summary is withdrawn when the components disappear"
    why: "The summary is withdrawn by IS-IS when the last component leaves the Level 1 database; the discard route plays no part."
  - text: "To make r4 prefer the border with the discard route"
    why: "The discard route is local to the border and never advertised, so it can't affect r4's choice."
```
<!-- /only -->
<!-- only: frr -->
- **Summary built by hand.** The original version of this lab uses an automatic Level 1 → Level 2 summary. FRR 10.4.1 has no IS-IS `summary-address` and does not propagate Level 1 prefixes into Level 2 at all, so this lab builds the summary as a static discard route redistributed into Level 2. The summary's metric is fixed, and it stays in Level 2 even if the area's prefixes disappear.
- `redistribute ipv4 static level-2` sends **every** static route into Level 2; in a real network, add a `route-map` to pick the summary only.
<!-- /only -->

## Summary

- Without summarization, every change to an access link in the area makes the border routers flood new Level 2 LSPs
  across the backbone.
- A summary replaces the area's prefixes, its components, with one shorter prefix. Inside the area every router
  keeps the exact routes.
- Every border of the area must advertise the same summary. If one advertises a more specific prefix, it draws all
  the traffic, whatever the metrics say.
- Each border needs a discard route for the summary, so a packet for an unused address is dropped instead of
  looping.
<!-- only: srl -->
- On SR Linux the summary takes the lowest Level 1 metric among its components, and it is withdrawn when the last
  component disappears.
- You configured 192.168.0.0/23 on both borders. r2 advertised it at 20 and r3 at 30, and r4 installed it through
  r3 at a total of 40.
- SR Linux added the discard route by itself. A probe to an unused address in the summary stopped at r3.
- When the link between r1 and r3 failed, r3 withdrew its summary and r4 moved to r2.
<!-- /only -->
<!-- only: frr -->
- FRR 10.4 has no summary command for IS-IS. You built the summary from a static discard route and redistributed it
  into Level 2, with the metric typed by hand.
- r2 advertised 192.168.0.0/23 at 20 and r3 at 30. r4 installed it through r3 at a total of 40, and h1 and h2 could
  reach each other.
- A probe to an unused address in the summary was dropped at r3.
- A static summary doesn't watch Level 1. If r3 lost its path to r1, it would still advertise the summary and drop
  the traffic.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Summary route | One shorter prefix that stands for all the matching prefixes of an area | Concepts for this lab |
| Component | A Level 1 prefix that falls inside the summary | Concepts for this lab |
| Border router (L1/L2) | A router in both levels, which advertises the area into Level 2 | Concepts for this lab |
| Discard route | A route for the whole summary that drops packets that no more specific route has claimed | Concepts for this lab |
| Longest-prefix match | The rule that the most specific route to an address wins, before any metric | Concepts for this lab |
| Extended IP Reachability (TLV 135) | The LSP field that carries the summary and its 32-bit metric | Concepts for this lab |
| Up/down bit | Set to 1 when a prefix is carried down from Level 2 into Level 1, to stop loops | Concepts for this lab |
| Partitioned area | An area split in two by a failure, so that one border can't reach every component | Concepts for this lab |
<!-- only: frr -->
| Redistribution | Advertising routes from another source, here a static route, into IS-IS | Concepts for this lab |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-levels-area-summarization
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-levels-area-summarization-frr
```
<!-- /only -->

## Security lens

<!-- only: srl -->
- If an L1/L2 border summarizes `192.168.0.0/23` without installing a discard (null) route for unused portions (`192.168.0.0/24`), packets sent to unallocated addresses inside the summary can loop back and forth between the L1 border and its default route.
- Conversely, an attacker or misconfigured border that advertises a more-specific `/24` while other borders advertise `/23` will silently attract all backbone traffic to itself by longest-prefix match.
- Notice it: `show ip route isis` on `r4` shows both `192.168.0.0/23` and an unexpected `192.168.1.0/24`, or traceroutes to `192.168.0.1` bounce between borders until Time to Live (TTL) expires.
- Stop it: configure identical summaries on every border of an area, ensure each border installs a blackhole/discard route for the summary (SR Linux does it on its own, as `show network-instance default route-table` shows; check yours), and authenticate L2 LSPs.
<!-- /only -->
<!-- only: frr -->
- A border that advertises a summary with no discard route can bounce packets for unused addresses between itself and its default route until the Time to Live (TTL) expires.
- A misconfigured or hostile border that advertises a more specific `/24` while the others advertise the `/23` silently attracts all backbone traffic for that `/24`.
- Notice it: `show ip route isis` on `r4` shows both `192.168.0.0/23` and an unexpected `192.168.1.0/24`, or a traceroute to an unused address in the summary bounces between routers.
- Stop it: configure identical summaries on every border of an area, each with a discard route, and authenticate L2 LSPs.
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. Just like Open Shortest Path First (OSPF) Area 0, IS-IS requires a contiguous Level 2 backbone. What happens if an L1 area partitions into two halves behind separate L1/L2 border routers (`r2` and `r3` with no direct L1 link), and how does summarization (`192.168.0.0/23`) turn a partitioned L1 area into a blackhole?
2. Why does a summary route inherit the *lowest* L1 component metric rather than the highest, and when could that choice hide a degraded link inside the area?
<!-- /only -->
<!-- only: frr -->
1. Just like Open Shortest Path First (OSPF) Area 0, IS-IS requires a contiguous Level 2 backbone. What happens if an L1 area partitions into two halves behind separate L1/L2 border routers, and how does a summary like `192.168.0.0/23` turn that partition into a blackhole?
2. A `summary-address` takes the *lowest* L1 metric of its components. Here you typed the metric by hand. When could either choice hide a degraded link inside the area?
<!-- /only -->

## Reference

- [RFC 5305 §4, §4.1](https://www.rfc-editor.org/rfc/rfc5305.html#section-4): Extended IP Reachability TLV 135 layout, 32-bit metric, minimal prefix encoding and the up/down bit
<!-- only: srl -->
- [RFC 1195 §3.2](https://www.rfc-editor.org/rfc/rfc1195.html#section-3.2): Hierarchical summarization from Level 1 into Level 2; summaries announced only while at least one component is reachable, metric configured by hand; why IP addresses and areas need not match (§1.3); abbreviation by hand-configured summary addresses so the hierarchy scales, December 1990 (Introduction)
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): r4's routes before and after, the Level 2 LSPs, the automatic blackhole route and the traceroute into unused space, and the r1–r3 failure
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `inter-level-propagation-policies level1-to-level2 summary-address`
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `show ip route isis` and `show isis database detail`
<!-- /only -->
<!-- only: frr -->
- [RFC 1195 §3.2](https://www.rfc-editor.org/rfc/rfc1195.html#section-3.2): Hierarchical summarization from Level 1 into Level 2; why IP addresses and areas need not match (§1.3); abbreviation by hand-configured summary addresses so the hierarchy scales, December 1990 (Introduction)
- [FRRouting IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `redistribute`, `show isis database detail`
- [FRRouting static routes](https://docs.frrouting.org/en/latest/static.html): `ip route ... Null0`
<!-- /only -->
- [RFC 5036 §3.5.7.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.5.7.1): LDP uses a label only for an exact routing-table match (why loopbacks stay unsummarized)
- [Nokia SR OS 24.3 Unicast Routing Protocols Guide: IS-IS, route summarization](https://documentation.nokia.com/sr/24-3/7750-sr/books/unicast-routing-protocols/is-is-unicast-routing-protocols.html): "the smallest metric used to advertise summary addresses of all the more specific" routes (Nokia SR OS behavior)
<!-- only: frr -->
- [FRR isisd source, isis_constants.h and isis_lsp.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): `DEFAULT_MIN_LSP_GEN_INTERVAL 30`, and `_lsp_regenerate_schedule()` waiting out that interval since the last generation
- Live output from this lab (FRR 10.4.1, Dec 11 2026): checks polled every 1-2 s after Task 1's configuration in three runs (`r4` has the `/23` after 34-38 s, `h1` reaches `h2` after 34-36 s)
<!-- /only -->
