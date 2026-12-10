# L1→L2 area summarization

## Scenario

Forward and return traffic between `h1` and `h2` now both follow the optimal south path (`r1–r3–r4`) thanks to Level 2 to Level 1 (L2→L1) route leaking. However, `r2` and `r3` are still advertising Area `49.0001`'s individual `/24` subnet (`192.168.1.0/24`) directly into the Level 2 backbone. In this lab you configure L1→L2 area summarization on both border routers so the backbone only sees one aggregate (`192.168.0.0/23`).

| Node | Platform | Role | L1 cost to `192.168.1.0/24` | Summary in L2 |
|------|----------|------|-----------------------------|---------------|
| `r2` | Nokia Service Router Linux (SR Linux) | L1/L2 border | `20` (`10 + 10`) | `192.168.0.0/23` (metric `20`) |
| `r3` | SR Linux | L1/L2 border | `30` (`20 + 10`) | `192.168.0.0/23` (metric `30`) |
| `r4` | FRRouting (FRR) | L2 core (`49.0002`) | — | Learns `192.168.0.0/23` via `r3` (cost `40`) |

## Concepts for this lab

In the first two labs (`isis-levels-route-leaking`, and reading lesson `isis-reading-levels-hierarchy`), you built an Intermediate System to Intermediate System (IS-IS) L1/L2 boundary and fixed outbound routing with Request for Comments (RFC) 5302 route leaking. This final lab delivers the main scaling payoff of Level 1 areas: **L1→L2 area summarization**.

**Why summarize into Level 2.** Imagine Area `49.0001` grows to fifty access `/24` subnets inside `192.168.0.0/18`. Without summarization, every access link that bounces inside Area `49.0001` forces `r2` and `r3` to regenerate their Level 2 Link State Protocol Data Units (LSPs), flood them across the entire backbone, and trigger Shortest Path First (SPF) on every core router. **L1→L2 summarization** (RFC 1195 §3.2) collapses all matching L1 component prefixes (`192.168.1.0/24` and any future `192.168.0.0/24`) into one aggregate (`192.168.0.0/23`) in Level 2. The border originates the summary as soon as **at least one** component prefix is active in the L1 Link-State Database (LSDB), and withdraws it only when the last component disappears — hiding individual access flaps from the backbone completely.

Step through one access flap with and without the summary. Suppose `r1` also had a second subnet,
`192.168.0.0/24`, so the `/23` has two components:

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

**Metric inheritance and worked cost math.** A summary route inherits the **lowest L1 metric** among its currently active component prefixes. In this lab:
- `r2` reaches `192.168.1.0/24` at L1 cost `10 (r2→r1) + 10 (r1 e1-3) = 20`, so `r2.00-00` advertises `192.168.0.0/23` in L2 at **metric `20`**.
- `r3` reaches `192.168.1.0/24` at L1 cost `20 (r3→r1) + 10 (r1 e1-3) = 30`, so `r3.00-00` advertises `192.168.0.0/23` in L2 at **metric `30`**.
- `r4` adds its L2 link costs — `100 + 20 = 120` via `r2` vs `10 + 30 = 40` via `r3` — and installs `192.168.0.0/23 [115/40]` via `r3`.

Step through where each border's summary metric comes from:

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

**Two operational rules for safe summarization.** First, configure the **identical** summary on every border router of the area: if `r2` summarizes to `/23` while `r3` keeps advertising the more-specific `/24`, longest-prefix match pins 100% of backbone traffic onto `r3` regardless of L2 metrics. Second, each border should install a **discard (null) route** for the summary (`192.168.0.0/23`) so packets aimed at unallocated addresses inside the summary (such as `192.168.0.1`) are dropped immediately instead of looping back and forth against a default route.

Step through both rules being broken, one at a time:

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

In `show` output on `r4`, `show ip route isis` shows `192.168.0.0/23 [115/40] via 10.0.4.0` replacing `192.168.1.0/24`, and `show isis database detail` shows each border's inherited metric (`20` on `r2.00-00` vs `30` on `r3.00-00`). Notice also that summarization only compresses L1→L2 advertisements: inside Area `49.0001`, `r1`, `r2`, and `r3` still keep the exact `/24` component route in their Level 1 LSDBs so local forwarding never loses precision.

**What the summary looks like inside the LSP.** The line `Extended IP Reachability: 192.168.0.0/23 (Metric: 30)` in `r3.00-00` is one entry in a Type-Length-Value (TLV) field of type 135, the Extended Internet Protocol (IP) Reachability TLV (RFC 5305 §4). Each entry is small: a 4-byte metric, one control byte, then only as many prefix bytes as the prefix length needs. A `/23` has 23 significant bits, so it takes 3 bytes (`192.168.0`); a `/32` loopback takes all 4, and a default route `0.0.0.0/0` takes none.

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

Two fields in that entry matter for this series. The **metric** is 32 bits wide, where the original TLV 128 and 130 of RFC 1195 allowed only 0–63; that is why costs like `100` on the `r2–r4` link are possible at all (`wide` metrics). The **up/down bit** is loop protection between levels: a prefix is sent with it at `0` when first injected, and a border that copies a Level 2 prefix *down* into Level 1 sets it to `1`. A border never carries a prefix with the bit set back up into Level 2 (RFC 5305 §4.1), so a route can't circle from Level 2 into an area and back out. Your summary goes up, not down, so its bit stays `0`.

<details class="deeper"><summary>Going deeper: summary metrics, discard routes, and what you must never summarize</summary>

**Which metric a summary gets is a choice.** RFC 1195 §3.2, which introduced summary addresses, has the metric configured by hand along with the address. Implementations since offer other choices: Nokia Service Router Operating System (SR OS), for one, documents the smallest metric among the more specific routes, and this lab shows the same on SR Linux (`20` from `r2`, `30` from `r3`, with no metric configured). The alternative is a fixed metric set by hand, as the FRR version of this lab does. Each has a cost. "Lowest" means the summary's metric changes
whenever the cheapest component comes or goes, so a flap can still cause a Level 2 LSP update (only
the metric changes, but it is still an update). A fixed metric hides every flap but can no longer
tell the backbone which border is really closer.

**The discard route.** A border that advertises `192.168.0.0/23` attracts traffic for every address in
it, including ones nobody uses. Without a local route for the whole `/23`, such a packet matches the
border's own default (or another border's summary) and bounces between routers until its Time to
Live (TTL) runs out, burning bandwidth on every hop. With a discard route (a route to a null
interface for the summary), the border drops it at once and the more specific component routes still
win by longest-prefix match.

**Partitioned areas.** If a link failure splits Area `49.0001` so that `r1` is reachable only from
`r3`, both borders still advertise the same `/23`, because each still has *some* component. Backbone
routers keep sending half the traffic to `r2`, which can't deliver it. Summaries trade visibility for
stability; the safeguard is to build every area with redundant Level 1 paths between its borders.

**Never summarize loopbacks used by other protocols.** Border Gateway Protocol (BGP) next hops, Label
Distribution Protocol (LDP) label bindings and Segment Routing prefix labels are all tied to exact
`/32` host routes. LDP, by default, only uses a label when the routing table has an exact match for
the remote router's `/32` (RFC 5036 §3.5.7.1), so hiding loopbacks behind a summary quietly breaks
Multiprotocol Label Switching (MPLS) paths across the area even though every ping works. Operators
keep loopbacks in a separate range and leave them unsummarized.

</details>

## Before you start

- `isis-reading-levels-hierarchy`: L1→L2 summarization, metric inheritance, and partitioned-area hazards.
- `isis-levels-route-leaking`: L2→L1 route leaking and the Up/Down bit.

## Summarizing Area 49.0001 into Level 2

```mermaid
flowchart LR
  r1["r1 (L1)<br/>192.168.1.0/24"] -->|m10| r2["r2 (L1/L2)<br/>summarize → 192.168.0.0/23 (m20)"]
  r1 -->|m20| r3["r3 (L1/L2)<br/>summarize → 192.168.0.0/23 (m30)"]
  r2 -->|L2 m100| r4["r4 (L2)<br/>192.168.0.0/23 via r3 (cost 40)"]
  r3 -->|L2 m10| r4
```

**Predict.** Before applying Task 1 on `r2` and `r3`, predict what replaces `192.168.1.0/24` in `r4`'s `show ip route isis`, what metric `r4` computes via `r2` versus `r3`, and which next hop `r4` installs.

**Task 1.** On **both** `r2` and `r3` (SR Linux), summarize Area `49.0001`'s access range into Level 2 as `192.168.0.0/23`:

```on:r2
enter candidate
set / network-instance default protocols isis instance core inter-level-propagation-policies level1-to-level2 summary-address 192.168.0.0/23
commit now
```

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

```on:r3
enter candidate
set / network-instance default protocols isis instance core inter-level-propagation-policies level1-to-level2 summary-address 192.168.0.0/23
commit now
```

Verify the summarized Level 2 route on `r4` and confirm end-to-end symmetric reachability between `h1` and `h2`:

```on:r4
show ip route isis
show isis database detail
```

```bash on:h1
ping -c 3 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
```

On `r4`, `192.168.1.0/24 [115/40]` disappears and is replaced by `192.168.0.0/23 [115/40] via 10.0.4.0, eth2` (`r3`), while both `r2.00-00` and `r3.00-00` in Level 2 advertise `Extended IP Reachability: 192.168.0.0/23` (`Metric: 20` on `r2`, `Metric: 30` on `r3`). Both **Traceroute h1 → h2** and **Traceroute h2 → h1** traverse `r1–r3–r4` symmetrically. From `show isis database detail` on `r4`, filtered to the LSP headers and the `192.168` lines:

```text
r2.00-00                  152   0x00000005  0xe878    1190    0/0/0
  Extended IP Reachability: 192.168.0.0/23 (Metric: 20)
r3.00-00                  152   0x00000005  0x48a8    1191    0/0/0
  Extended IP Reachability: 192.168.0.0/23 (Metric: 30)
r4.00-00             *    120   0x00000002  0x898b    1136    0/0/0
  Extended IP Reachability: 192.168.2.0/24 (Metric: 10)
```

**The discard route is already there.** On SR Linux you don't add it yourself. Right after the commit, `show network-instance default route-table ipv4-unicast prefix 192.168.0.0/23` on `r2` and on `r3` showed:

```text
| 192.168.0.0/23 | 2048 | isis | isis_mgr | True | default | 1 | 255 | blackholed | blackholed |
```

An IS-IS route with preference `255`, the worst possible, and next hop `blackholed`: any real route for an address inside the `/23` wins by longest match, and only addresses nobody owns fall through to it. We tested it with `traceroute -n -q1 -w1 -m8 192.168.0.1` from `h2`, an address inside the summary that no router has: hop 1 `192.168.2.1`, hop 2 `10.0.4.0` (`r3`), then nothing. `r3` dropped the probes silently, with no loop back toward `r4`.

```show
title: The summary arriving at r4
text: Live. Keep this card active while you commit the summary on r3; its new Level 2 LSP, with 192.168.0.0/23 in place of 192.168.1.0/24, crosses here.
live:
  link: r4:eth2
  filter: isis
  label: IS-IS
  color: "#2b8a3e"
```

### What happened

Both border routers suppressed `192.168.1.0/24` in Level 2 and originated `192.168.0.0/23` with their respective L1 costs (`20` and `30`). On `r4`, Level 2 Shortest Path First (SPF) compared `100 + 20 = 120` via `r2` against `10 + 30 = 40` via `r3` and installed `192.168.0.0/23` via `r3`, keeping the backbone database summarized while end-to-end forwarding stays optimal and symmetric.

Step through the two summaries reaching `r4`, and the traffic that follows them:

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

> **Think about it:** Suppose `r1–r3` fails while `r1` is still reachable via `r2`. Because `r2` and `r3` have no direct L1 link between them, what happens to `r3`'s summary `192.168.0.0/23`, and why do real designs place a direct L1/L2 link between redundant border routers?

We tried it: `labctl link isis-levels-area-summarization r1:e1-2 down`. Within 10 seconds `r3.00-00` no longer carried any `192.168` prefix, `r4` showed `192.168.0.0/23 [115/120] via 10.0.3.0, eth1` (through `r2`), and `h2`'s traceroute to `h1` went `192.168.2.1`, `10.0.3.0`, `10.0.1.0`, `192.168.1.10`. `r3`'s blackhole route went with its summary: `r3` itself now reached the `/23` through `r4`, at metric 130. Bringing the link back restored the original picture.

Step through that failure, then a busier area where it goes wrong:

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-levels-area-summarization
```

## Security lens

- If an L1/L2 border summarizes `192.168.0.0/23` without installing a discard (null) route for unused portions (`192.168.0.0/24`), packets sent to unallocated addresses inside the summary can loop back and forth between the L1 border and its default route.
- Conversely, an attacker or misconfigured border that advertises a more-specific `/24` while other borders advertise `/23` will silently attract all backbone traffic to itself by longest-prefix match.
- Notice it: `show ip route isis` on `r4` shows both `192.168.0.0/23` and an unexpected `192.168.1.0/24`, or traceroutes to `192.168.0.1` bounce between borders until Time to Live (TTL) expires.
- Stop it: configure identical summaries on every border of an area, ensure each border installs a blackhole/discard route for the summary (SR Linux does it on its own, as `show network-instance default route-table` shows; check yours), and authenticate L2 LSPs.

## Further consideration

1. Just like Open Shortest Path First (OSPF) Area 0, IS-IS requires a contiguous Level 2 backbone. What happens if an L1 area partitions into two halves behind separate L1/L2 border routers (`r2` and `r3` with no direct L1 link), and how does summarization (`192.168.0.0/23`) turn a partitioned L1 area into a blackhole?
2. Why does a summary route inherit the *lowest* L1 component metric rather than the highest, and when could that choice hide a degraded link inside the area?

## Reference

- [RFC 5305 §4, §4.1](https://www.rfc-editor.org/rfc/rfc5305#section-4): Extended IP Reachability TLV 135 layout, 32-bit metric, minimal prefix encoding and the up/down bit
- [RFC 1195 §3.2](https://www.rfc-editor.org/rfc/rfc1195#section-3.2): Hierarchical summarization from Level 1 into Level 2; summaries announced only while at least one component is reachable, metric configured by hand
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): r4's routes before and after, the Level 2 LSPs, the automatic blackhole route and the traceroute into unused space, and the r1–r3 failure
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `inter-level-propagation-policies level1-to-level2 summary-address`
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `show ip route isis` and `show isis database detail`
- [RFC 5036 §3.5.7.1](https://www.rfc-editor.org/rfc/rfc5036#section-3.5.7.1): LDP uses a label only for an exact routing-table match (why loopbacks stay unsummarized)

- [Nokia SR OS 24.3 Unicast Routing Protocols Guide: IS-IS, route summarization](https://documentation.nokia.com/sr/24-3/7750-sr/books/unicast-routing-protocols/is-is-unicast-routing-protocols.html): "the smallest metric used to advertise summary addresses of all the more specific" routes (Nokia SR OS behaviour)
