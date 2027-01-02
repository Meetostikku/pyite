# Steering a service onto the low-latency algorithm

## Introduction

**The story so far.** `srmpls-reading-policies-and-flex-algo` tells the story of Flexible Algorithm
(Flex-Algo). The two labs before this one defined algorithm 128 and kept it off the slow long-haul
link, so every router now has a second, lower-delay path to each loopback.

**The problem this lab solves.** An algorithm builds paths and nothing more. Customer routes learned
over the Border Gateway Protocol (BGP) still use the default paths, until the ingress router is told
to put one service on the new ones.

**Where it came from.** This lab joins two pieces of the module: the color steering of the
Segment Routing (SR) Policy Architecture, Request for Comments (RFC) 9256, from
`srmpls-traffic-engineering-color-steering`, and the algorithm from RFC 9350. Flex-Algo has
grown since: RFC 9843, on Flexible Algorithm bandwidth and delay metrics, was published in September 2025 ([RFC 9843](https://www.rfc-editor.org/rfc/rfc9843.html)).

**Where this lab fits.** This is the last of three labs in the Flexible Algorithm series, after
`srmpls-flex-algo-constraints`. You steer one service onto the algorithm with a one-label policy,
measure the delay, then break the path and watch what happens. `srmpls-troubleshooting` closes the
module.

## Before you start

- `srmpls-reading-policies-and-flex-algo`: combining Flexible Algorithm (Flex-Algo) Segment Identifiers (SIDs) with Segment Routing (SR) Policies, unidirectional steering, and failure fallback.
- `srmpls-flex-algo-constraints`: algorithm 128 excludes the `HIGH-DELAY` link.
- `srmpls-traffic-engineering-color-steering`: Border Gateway Protocol (BGP) color and `set sr-te color`.

## Scenario

Flex-Algo 128 now avoids the slow `r2–r3` long-haul link. On r1, label 16105 reaches r5 south,
while 16005 still goes north. But no customer packet carries 16105 yet.
Both Bulk (`h2`) and Gold (`h3`) still cross the long haul. In this lab you put Gold, and only
Gold, onto algorithm 128, measure what it gains, and then break the south path to see what
happens to it.

| Service | Prefix | BGP color from r5 | Today on r1 | Goal on r1 |
|---|---|---|---|---|
| Bulk | 192.168.2.0/24 | none | `eth1`, 16005 | unchanged |
| Gold | 192.168.3.0/24 | 100 | `eth1`, 16005 | `eth2`, 16105 |

## Concepts for this lab

Algorithm `128` now avoids the 15 ms long-haul link `r2–r3`. So `r1` holds two Multiprotocol Label Switching (MPLS) labels for `r5`: `16005` (Algorithm `0`, north) and `16105` (Algorithm `128`, south). But customer prefixes learned over BGP still resolve recursively onto Algorithm `0` by default. To move Gold (`192.168.3.0/24`) onto `16105` and leave Bulk (`192.168.2.0/24`) on `16005`, you combine **Flex-Algo** with **BGP Color Automated Steering**. (`srmpls-reading-policies-and-flex-algo` covers both mechanisms in full.)

**Why steering is a separate step.** An algorithm builds paths, and nothing more. It's a new express lane with no signs pointing to it. A packet uses the lane only if somebody puts the algorithm's label on it, and that somebody is the headend: the router where the policy is configured, here r1. Request for Comments (RFC) 9256 lets it do so for a BGP route when three things come together: the route carries a color, a valid policy exists for that color and the route's next hop, and the headend's own BGP policy allows the color to be used ([RFC 9256 §8.4](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.4)). The color says what the service would like. The third condition leaves the last word with the headend.

**Why a one-label Flex-Algo policy scales better than explicit waypoints.** In the Segment Routing Traffic Engineering (SR-TE) series, steering Gold south took an explicit multi-label segment list, `[16006, 16005]`. It pinned each waypoint by hand and added an extra 4-byte MPLS shim header.

With Flex-Algo, the SR Policy needs only **one label**, `[16105]`. Every transit router already knows that `16105` means "reach `r5` along the algorithm `128` Shortest Path First (SPF) tree". So if a south-plane link metric changes, Intermediate System to Intermediate System (IS-IS) recomputes the constrained tree by itself. The policy and its Binding Segment Identifier (BSID, `24100`) stay untouched. Part 1 builds this policy.

**What the single label can't do.** The rule belongs to the algorithm, so everyone who uses it gets the same path. And the algorithm picks that path from link properties, not from load. If every service asked for low latency, they would all fill the same links. Even the bandwidth metric that RFC 9843 adds to Flex-Algo reflects a link's total capacity, not its traffic, and its authors say it doesn't replace a controller with a live view of the network ([RFC 9843 §1](https://www.rfc-editor.org/rfc/rfc9843.html#section-1)).

**One direction only (RFC 9256 §2.1).** An SR Policy is identified by its headend, color and endpoint. So it exists only on the headend (`r1`), and it steers packets in **one direction only** (`r1 → r5`). On this topology, `r2–r3` adds `15 ms` of delay in each direction: about `30 ms` of round trip when both the echo request and the echo reply cross it. Keep the one-direction rule in mind when you predict Gold's new round trip in Part 1.

**Two rules for when the Flex-Algo path is gone (Part 2).** Part 2 cuts the south plane, so algorithm `128` has no path left to `r5`. Two RFCs say what happens next, at two different places:

- **In the label table (RFC 9350 §14.1).** Packets carrying a Flex-Algo SID must be **dropped** when no path for that algorithm exists. They must not be forwarded silently on Algorithm `0`.
- **At the headend (RFC 9256 §5.1).** An explicit segment list is invalid when the headend can't resolve its first SID to an egress interface and next hop. A policy with no valid candidate path goes down.

**Why drop a packet that could still get there?** RFC 9350 states the rule in that section without giving a reason. RFC 9256 describes an operator's side of the same choice. The RFC says drop-upon-invalid has been deployed where an operator wants a pseudowire (a Layer 2 circuit carried over the network) carried only on a path that meets its constraints, and does not want it routed on the Interior Gateway Protocol (IGP) shortest path when the constraints fail ([RFC 9256 §8.2](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.2)). If the constraint is "stay on encrypted links", you can see why (that example is the lesson's own).

The price is an outage for a destination that plain IS-IS still reaches. RFC 9350 recommends enough redundancy inside an area for each Flex-Algo, to limit the risk that an algorithm's constraints partition the area ([RFC 9350 §13.1](https://www.rfc-editor.org/rfc/rfc9350.html#section-13.1)).

The two rules act at different moments. The first is about packets that already carry the label; the second is about which label the headend puts on the next one.

What `r1` then does with Gold's route depends on the BGP color it carries. Part 2 lets you find out.

## Part 1 — A policy of one label

**The problem.** IS-IS now computes a low-delay path to every router. But forwarding still
follows the BGP next hop. Gold's next hop is r5, and r5 resolves through the default algorithm. Something on the headend must say "for this service,
use the algorithm 128 SID".

**The gist.** In the traffic-engineering labs, an SR policy (identified by color and endpoint)
held a *list* of SIDs that pinned a path hop by hop: `[16006, 16005]`
forced Gold through r6. With Flex-Algo the list can shrink to **one** label, 16105. That label
already means "to r5, avoiding the long haul" on every router. If the south path changes,
IS-IS recomputes the tree and the label follows. The policy never changes.

| Approach | Segment list | Who keeps the path right after a change |
|---|---|---|
| explicit waypoints | `[16006, 16005]` | the operator or a controller |
| Flex-Algo SID | `[16105]` | every router's algorithm 128 SPF |

Nokia SR Linux can resolve a colored route straight onto an algorithm with no policy at all.
FRRouting (FRR) 10.4 can't, so here a one-label policy does the job.

```show
title: Gold on algorithm 128
text: Step through Bulk, Gold and Gold's reply after both tasks. Then run Steady ping to Bulk and Gold and use Live to watch 16105 cross r1–r4.
live: {link: "r1:eth2", filter: "mpls", match: "request", label: "Gold [16105]", color: "#2b8a3e"}
simulate:
  - caption: Bulk has no color, so r1 sends it on r5's algorithm 0 Node-SID 16005, out eth1 and north across the long haul.
    send:
      - {path: [h1, r1, r2, r3, r5, h2], label: "Bulk [16005]", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "16005 (algo 0)", destination: 192.168.2.10}, tag: [label]}
  - caption: Gold is colored 100, so r1 steers it into the policy whose only segment is 16105, r5's algorithm 128 SID. It leaves eth2 and every router follows its algorithm 128 tree south through r4 and r6.
    send:
      - {path: [h1, r1, r4, r6, r5, h3], label: "Gold [16105]", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, label: "16105 (algo 128)", destination: 192.168.3.10}, tag: [label]}
  - caption: Now the reply. r5 has no policy, so h3's reply goes on r1's ordinary Node-SID 16001, by algorithm 0.
    send:
      - {path: [h3, r5, r3, r2, r1, h1], label: "Gold reply [16001]", color: "#c2255c", pdu: {proto: MPLS + IPv4, label: "16001 (algo 0)", destination: 192.168.1.10}, tag: [label]}
```

**Predict.** Gold's round trip is about 30 ms today, all of it the long haul. After both tasks,
roughly what will it be: 0, 15 or 30 ms? Look at the card for a clue.

**Task 1.** On r1, build a policy for color 100 to r5 whose only segment is r5's algorithm 128
SID, with BSID 24100:

```on:r1
configure terminal
segment-routing
 traffic-eng
  segment-list FA128-TO-R5
   index 10 mpls label 16105
  exit
  policy color 100 endpoint 10.255.0.5
   binding-sid 24100
   candidate-path preference 100 name FA128 explicit segment-list FA128-TO-R5
  exit
 exit
exit
end
show sr-te policy
show mpls table
```

```vendors
ios-xr:
  cmd: |
    show segment-routing traffic-eng policy name <policy-name>
    show segment-routing traffic-eng forwarding policy name <policy-name>
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
```

```text
 Endpoint    Color  Name  BSID   Status
 10.255.0.5  100          24100  Active

 16105          SR (IS-IS)  10.0.2.1  16105
 24100          SR-TE       10.0.2.1  16105
```

### What happened

The policy came up because its first (and only) label resolves: r1 has an algorithm 128 entry for
16105, out `eth2` to r4. In `show sr-te policy`, **`Status`** is `Active`. In `show mpls table`,
`16105` (`SR (IS-IS)`) and the BSID `24100` (`SR-TE`) share next hop `10.0.2.1` and label `16105`.
So anything sent to 24100 rides algorithm 128. Gold doesn't use it yet: nothing points Gold's
route at color 100.

<details class="deeper"><summary>Going deeper: what the one label carries, and why every hop agrees on it</summary>

16105 is not special on the wire. It is a 4-byte MPLS shim like any other label; the meaning
lives in each router's table. r5 created it in the definitions lab with
`segment-routing prefix 10.255.0.5/32 algorithm 128 index 105`, and floods it as a second Prefix-SID
sub-TLV in the same Extended Internet Protocol (IP) Reachability entry for its loopback (RFC 8667 §2.1; RFC 8402 §3.1 allows several SIDs for one prefix when the algorithm differs):

```text
03 06 40 00 00 00 00 05    Prefix-SID: flags N, Algorithm 0,   index 5   -> 16000 + 5   = 16005
03 06 40 80 00 00 00 69    Prefix-SID: flags N, Algorithm 128, index 105 -> 16000 + 105 = 16105
```

The only difference is the Algorithm byte (`0x80` = 128) and the index. Every router that takes
part in algorithm 128 installs 16105 with the next hop from its *algorithm 128* tree, never from
the default one: RFC 9350 §14.1 says a Flex-Algo path must be installed under that algorithm's
Prefix-SID label, and if the Prefix-SID isn't known the path can't be installed at all.

**Why the headend checks only the first label.** RFC 9256 §5.1 makes an explicit segment list
invalid when the headend cannot resolve its *first* SID to an egress interface and next hop. Later
SIDs only need to be translated into labels. In a one-label list the first SID is the whole path,
so the policy's state tracks algorithm 128's reachability to r5 exactly. With `[16006, 16005]`,
r1 checks only 16006; a broken r6–r5 link would leave that policy Active while 16005 quietly
follows algorithm 0 onward from r6.

**What it costs.** By the lesson's own count, each algorithm adds one Prefix-SID per router to every label table (six routers,
six more labels each) and one more SPF run per topology change. RFC 9350 §15.5 caps the count at
128 (algorithms 128–255) and expects only a few to be deployed at once.

</details>

Step through how the one-label policy comes up, and what it doesn't do yet.

```show
title: Policy (100, r5) with one segment, 16105
text: Step through r1 validating the policy and installing BSID 24100.
simplifies: Only r1's view is shown. The algorithm 128 tree is the pruned one from the previous lab.
tables:
  "r1":
    columns: [entry, value]
    rows: []
simulate:
  - caption: The policy's only segment is 16105. r1 finds it in its LFIB, out eth2 to r4, so the candidate path is valid and the policy is Active.
    tables: {"r1": {set: [["policy (100, 10.255.0.5)", Active], ["16105", "eth2 (r4)"]]}}
  - caption: BSID 24100 is installed with the same next hop and label. Anything sent to 24100 rides algorithm 128.
    tables: {"r1": {set: [["BSID 24100", "eth2, push 16105"]]}}
  - caption: Gold still goes north on 16005. Nothing has pointed Gold's route at color 100 yet; that is Task 2.
    send: [{path: [h1, r1, r2, r3, r5, h3], label: "Gold 16005", color: "#e8590c"}]
```

```quiz
question: "Why can a one-label policy with 16105 replace the explicit list [16006, 16005]?"
choices:
  - text: "16105 already means 'to r5 on the tree that avoids the long haul' at every router"
    correct: true
    why: "The constraint lives in the IGP. Every hop follows the algorithm 128 tree, so no waypoints are needed."
  - text: "Because 16105 is a Binding SID"
    why: "16105 is r5's algorithm 128 Prefix-SID; the BSID is 24100."
  - text: "Because the south plane has fewer routers"
    why: "Router count isn't the reason; the algorithm encodes the path rule."
```

```quiz
question: "If an IGP metric change moved algorithm 128's best path, what would have to change in r1's policy?"
choices:
  - text: "Nothing: every router recomputes the algorithm 128 tree and 16105 follows it"
    correct: true
    why: "That's the advantage over explicit waypoints, which an operator or controller would have to edit."
  - text: "The segment list, to the new waypoints"
    why: "There are no waypoints in this policy, only the destination's algorithm 128 SID."
  - text: "The BSID"
    why: "This policy's BSID is configured as 24100, so it stays the same when the path changes."
```

## Part 2 — Steer Gold, measure, then break it

**Task 2.** On r1, set `sr-te color 100` on routes from r5 that carry color 100, as in the
color-steering lab:

```on:r1
configure terminal
bgp extcommunity-list standard GOLD-COLOR permit color 00:100
route-map STEER-SRTE permit 10
 match extcommunity GOLD-COLOR
 set sr-te color 100
exit
route-map STEER-SRTE permit 20
exit
router bgp 65000
 address-family ipv4 unicast
  neighbor 10.255.0.5 route-map STEER-SRTE in
 exit-address-family
exit
end
show ip route 192.168.3.0/24
show ip route 192.168.2.0/24
```

```text
Routing entry for 192.168.3.0/24
  *   10.0.2.1, via eth2, label 16105, weight 1
Routing entry for 192.168.2.0/24
  *   10.0.1.1, via eth1, label 16005, weight 1
```

Now run **Ping Gold (h1 → h3)** and **Ping Bulk (h1 → h2)** in **Tests**:

```bash on:h1
ping -c 5 -q 192.168.3.10
ping -c 5 -q 192.168.2.10
```

```text
rtt min/avg/max/mdev = 15.922/16.274/16.872/0.424 ms
rtt min/avg/max/mdev = 30.318/32.546/36.586/2.861 ms
```

In **Capture** (preset **MPLS**) on `r1–r4`, Gold's requests carry one label:

```text
MPLS (label 16105, tc 0, [S], ttl 63) IP 192.168.1.10 > 192.168.3.10: ICMP echo request
```

### What happened

Gold dropped from about 30 ms to about 15 ms, not to zero. The request went south on 16105, but
the reply is r5's business: r5 sends it to r1's loopback by the default algorithm, label 16001,
north across the long haul. An SR policy works in one direction only. To make the whole round
trip fast, r5 needs its own policy towards r1's algorithm 128 SID, 16101.

<details class="deeper"><summary>Going deeper: where the 15 ms lives, and how a real network would learn it</summary>

In this lab the delay is a Linux queueing discipline, not distance. The series startup runs
`tc qdisc replace dev eth2 root netem delay 15ms` on r2 and the same on r3's `eth1`. A netem
qdisc delays packets on *egress* only, so each router delays what it sends into the long haul:
r2 delays traffic heading east, r3 delays traffic heading west. A packet crossing the link once
waits 15 ms; an echo request and its reply that both cross it wait 30 ms.

The ping numbers follow from that. Gold's request goes south (no netem) and its reply goes north
through r3's `eth1` (15 ms): about 16 ms average. Bulk crosses the long haul both ways: about
32 ms. The extra millisecond or two is the containers' own scheduling, and it is also why `mdev`
is not zero.

**In a real network nobody types the delay in.** Routers measure it with active probes (the
Two-Way Active Measurement Protocol, RFC 5357, or the Simple Two-way Active Measurement Protocol, RFC 8762) and advertise
the result in IS-IS. RFC 8570 §4.2 defines the Min/Max Unidirectional Link Delay sub-TLV, type 34,
in microseconds as 24-bit integers, with an Anomalous (A) bit for a value above a configured
threshold. 15 ms would be advertised as 15000 (`0x003A98`).

A Flex-Algo with metric type 1 uses
the *minimum* delay (RFC 9350 §5.1, §18.1.2). The value describes one direction only, from the
advertising router to its neighbor, so the two ends of a link can report different delays ([RFC 8570 §4.2](https://www.rfc-editor.org/rfc/rfc8570.html#section-4.2)). A path rule built on measured delay follows a fiber reroute on its own; a
hand-set affinity does not.

</details>

Step through why only half the delay went away.

```show
title: Fast out, slow back
text: Step through Gold's echo request on 16105 and r5's reply on 16001.
simplifies: The 15 ms delay sits on r2–r3 in both directions; other delays are tiny and not shown.
start:
  ports:
    r2:eth2: {text: 15 ms, tone: warn}
    r3:eth1: {text: 15 ms, tone: warn}
tables:
  "Gold round trip":
    columns: [direction, label, path, delay]
    rows: []
simulate:
  - caption: Gold's request is steered into the policy and leaves eth2 with 16105. It follows algorithm 128 south, with almost no delay.
    send: [{path: [h1, r1, r4, r6, r5, h3], label: "16105", color: "#2b8a3e"}]
    tables: {"Gold round trip": {set: [[request, "16105", south, "about 0 ms"]]}}
  - caption: r5 has no policy. It sends the reply by algorithm 0 with r1's Node-SID 16001, north across the long haul.
    send: [{path: [h3, r5, r3, r2, r1, h1], label: "16001", color: "#c2255c"}]
    tables: {"Gold round trip": {set: [[reply, "16001", north, "about 15 ms"]]}}
  - caption: Total about 15 ms. A policy on r5 toward r1's algorithm 128 SID, 16101, would remove the rest.
```

**What if the south path fails?** Algorithm 128 has only one path to r5, because the other one
crosses the long haul.

**Predict.** Will Gold stop, or keep working at some round-trip time? Start **Steady ping to Bulk
and Gold (30 s)**, then pull the `r4–r6` link:

```console
labctl link srmpls-flex-algo-low-latency r4:eth2 down
```

On r1, `show mpls table` loses 16105, `show sr-te policy` shows **Inactive**, and
`show ip route 192.168.3.0/24` falls back to `eth1`, label 16005. Gold keeps working, at 30 ms.

Here is the chain of events, in order:

```mermaid
flowchart TD
  F["r4–r6 fails"] --> N["no algorithm 128 path to r5"]
  N --> L["16105 removed from r1's table"]
  L --> D["policy color 100: Inactive"]
  D --> B["Gold resolves by algorithm 0"]
```

Step through the failure and FRR's fallback.

```show
title: r4–r6 fails, algorithm 128 has no path, Gold falls back
text: Step through the cut and what r1 does with Gold.
simplifies: IS-IS convergence is shown in one step. The r2–r3 link is excluded from algorithm 128 throughout.
start:
  links: {r2:eth2: blocked}
tables:
  "r1":
    columns: [entry, value]
    rows:
      - ["16105", "eth2 (r4)"]
      - ["policy (100, r5)", Active]
      - ["Gold route", "BSID 24100, 16105"]
simulate:
  - caption: The r4–r6 link goes down. IS-IS floods it, and algorithm 128 has no path left to r5, because its only other path crosses the excluded long haul.
    links: {r4:eth2: down}
    ports: {r4:eth2: {text: down, tone: muted}}
    tables: {"r1": {set: [["16105", "removed"]]}}
  - caption: 16105 no longer resolves, so the policy's only candidate path is invalid and the policy goes Inactive.
    tables: {"r1": {set: [["policy (100, r5)", Inactive]]}}
  - caption: BGP then resolves Gold through algorithm 0, label 16005 out eth1. Gold keeps working at about 30 ms; RFC 9350 would rather drop labeled Flex-Algo traffic than send it another way.
    tables: {"r1": {set: [["Gold route", "eth1, 16005"]]}}
    send: [{path: [h1, r1, r2, r3, r5, h3], label: "Gold 16005", color: "#e8590c"}]
```

**Why Gold fell back instead of failing.** Follow the two rules from Concepts, then the headend's BGP step:

1. IS-IS withdrew `16105` from `r1`'s Label Forwarding Information Base (LFIB). RFC 9350 §14.1 says traffic meant for a Flex-Algo path "MUST be dropped when there are no such paths available". In the FRR 10.4.1 source, the IS-IS daemon deletes the label when the algorithm 128 route is gone (read in the source, not run), so nothing is left to forward 16105 along a non-algorithm-128 path.
2. `16105` is the policy's first segment, and r1 can no longer resolve it to an egress interface and next hop (RFC 9256 §5.1). FRR's zebra daemon does that lookup. It found the label gone and reported the policy down to `pathd`, so policy `<color 100, endpoint 10.255.0.5>` became **`Inactive`**.
3. The choice of *which label to push* is made earlier, at the headend, by BGP. Gold's route carries `Color:00:100` (`CO=00`), so BGP recursive resolution fell back to Algorithm `0` (`eth1`, label `16005`). Reachability came back at about 30 ms, instead of failing closed (dropping the traffic when the path it asked for is gone).

Step 3 is decided by two bits inside the color the route carries. The Color is an 8-byte extended community. Since RFC 9830, the top two bits of its Flags field are the Color-Only (CO) type:

```figure
type: header
title: "Color extended community on Gold's route: Color:00:100"
note: "Layout from RFC 9012 §4.3; C and O bits from RFC 9830 §3 (Figure 19)."
fields:
  - {name: Type, bits: 8, value: "0x03", about: "transitive opaque extended community"}
  - {name: Sub-Type, bits: 8, value: "0x0b", about: "Color"}
  - {name: Color-Only type, short: C O, bits: 2, value: "00", highlight: true, about: "type 0: match only a policy whose endpoint is the BGP next hop"}
  - {name: Unassigned flags, short: Unassigned, bits: 14, value: 0}
  - {name: Color Value, bits: 32, value: 100, about: "matched against the policy's color"}
```

So Gold's color is the bytes `03 0B 00 00 00 00 00 64`. With CO type 0 (RFC 9256 §8.8.1), `r1` steers Gold into the policy `(r5, 100)` if that policy is valid. Otherwise Gold goes "on the IGP path to the next-hop": the ordinary Interior Gateway Protocol (IGP) path to `r5`, here IS-IS. Types 1 and 2 widen the search to policies with a null or any endpoint before falling back. Type 3 is reserved and treated as type 0. None of the CO types makes the route fail closed: every one ends with the IGP path.

If Gold must never ride algorithm 0, RFC 9256 §8.2 describes a separate, optional behavior, *drop-upon-invalid*. The invalid policy stays in the forwarding plane with an action to drop, so traffic steered onto it is dropped instead of rerouted. This lab doesn't configure it, so Gold falls back. Whether falling back is right depends on the service: a trading feed might rather fail than be slow.

Put the link back:

```console
labctl link srmpls-flex-algo-low-latency r4:eth2 up
```

The policy goes **Active** again once IS-IS adjacency `r4–r6` is back, which takes a little while.

```quiz
question: "Gold's round trip fell from 30 ms to about 15 ms, not to almost zero. Why?"
choices:
  - text: "Only the request uses algorithm 128; r5 sends replies by algorithm 0, across the long haul"
    correct: true
    why: "A policy exists only on its headend, so r1's policy steers one way. r5 would need its own policy toward 16101 for a fast return."
  - text: "Algorithm 128's south path has 15 ms of delay too"
    why: "The delay is configured only on r2–r3; the south path has almost none."
  - text: "The MPLS label adds 15 ms of processing"
    why: "Gold's request carries a label too and crosses the south path with almost no delay; the 15 ms is the long-haul link the replies cross."
```

```quiz
question: "With r4–r6 down, Gold keeps working at 30 ms. What made that happen?"
choices:
  - text: "The policy went Inactive, so BGP re-resolved Gold through algorithm 0 and 16005"
    correct: true
    why: "FRR drops the 16105 entry as the RFC asks, but BGP falls back to the default algorithm for new packets."
  - text: "Algorithm 128 used the long haul as a backup"
    why: "The long haul is excluded from algorithm 128 entirely; it has no path to r5."
  - text: "Topology Independent Loop-Free Alternate (TI-LFA) repaired the policy"
    why: "No TI-LFA is configured here; the fallback is BGP resolution, not a repair."
```

## Implementation notes

<details class="deeper"><summary>Going deeper: FRR 10.4 policies on Flex-Algo SIDs</summary>

- `pathd` accepts an algorithm 128 SID as a segment like any other label. It hands the list to FRR's
  zebra daemon, which looks the first label up in the label table and reports the result back (read in
  the 10.4.1 source). So the policy follows algorithm 128's tree without knowing about Flex-Algo.
- The FRR 10.4.1 guide to its path daemon describes no drop-upon-invalid option. Its zebra source treats a
  policy that goes down as a fallback to the IGP's shortest path, which is what Part 2 shows.
- In our tests, `pathd` stopped when a new policy was created with a `name` line in the same
  configuration file, so this lab's policy has no name.
- When the policy was configured a few seconds after the algorithm 128 change, r1 sometimes left
  BSID 24100 out of `show mpls table` until 16105 next changed. Gold's steering doesn't use the
  BSID, so it still worked.
- Nokia SR Linux can resolve a BGP route straight onto a Flex-Algo SID with no SR policy
  (`set-flex-algo` in a route policy). FRR needs the one-label policy.

</details>

## Summary

- An algorithm only builds paths. The headend must still put its label on a packet.
- A colored BGP route is steered when a valid policy matches its color and next hop, and the headend's own BGP policy allows it.
- One label, 16105, replaces a list of waypoints, because every router already knows the algorithm 128 tree and recomputes it after a change.
- A policy steers one way. Gold's round trip fell only to about 15 ms, because replies still crossed the long haul.
- RFC 9350 says packets that carry an algorithm's label must be dropped when no path is left. The headend then decides which label new packets get.
- You cut the south path. The policy went inactive and Gold fell back to algorithm 0, about 30 ms.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Headend | The router where a policy is configured, which puts the label on the packet; r1 here | Concepts for this lab |
| SR Policy | A steering rule identified by headend, color and endpoint; it works in one direction | Concepts for this lab; Part 1 |
| Color | A number on a BGP route that says what the service would like, matched against a policy's color | Concepts for this lab; Part 2 |
| Binding SID (BSID) | The label that stands for the policy itself; 24100 here | Part 1 |
| Segment list | The labels a policy pushes; a single one, 16105, in this lab | Part 1 |
| Valid segment list | One whose first SID the headend can resolve to an interface and next hop | Concepts for this lab |
| Fallback | Gold resolving through algorithm 0 again once the policy is inactive | Part 2 |
| Drop-upon-invalid | An optional behavior that drops steered traffic when the policy is invalid, instead of rerouting it | Concepts for this lab; Part 2 |
| Color-Only (CO) type | Two bits in the color that say how widely the headend may search for a policy | Part 2 |

## Verify

```console
labctl check srmpls-flex-algo-low-latency
```

## Security lens

- Color is just a BGP extended community: a route that arrives with color 100 is steered onto the
  low-delay plane, whoever set it. A customer who tags its own routes takes capacity meant for Gold.
- Notice it: `show bgp ipv4 unicast <prefix>` shows `Color:00:100` on a prefix that shouldn't
  have it, or `show ip route <prefix>` shows label 16105.
- Stop it: strip color communities from routes learned outside your network, and only set them on
  your own Provider Edge (PE) routers.

## Further consideration

1. Fallback hid the south failure from Gold's users but broke its latency promise. How would you
   make Gold fail closed instead, and who should be told when it does?
2. With 500 PEs and three latency classes, compare the state needed for explicit-path policies
   with Flex-Algo: how many policies, and how many extra labels per router?

## Reference

- [RFC 9256 §8.2, §8.4](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.4): the three conditions for steering a colored route; why some operators prefer to drop (Concepts)
- [RFC 9350 §13.1](https://www.rfc-editor.org/rfc/rfc9350.html#section-13.1): planning enough redundancy for each algorithm (Concepts)
- [RFC 9843 §1](https://www.rfc-editor.org/rfc/rfc9843.html#section-1): Flexible Algorithm bandwidth and delay metrics, September 2025; capacity is not load (Concepts)
- FRR 10.4.1: [zebra/zebra_srte.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_srte.c) and [pathd/path_zebra.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pathd/path_zebra.c) (who looks up the first label and what happens when it is gone; source read, not run), [pathd guide](https://github.com/FRRouting/frr/blob/frr-10.4.1/doc/user/pathd.rst) (Part 2, Implementation notes)
- [RFC 9012 §4.3](https://www.rfc-editor.org/rfc/rfc9012.html#section-4.3): the Color Extended Community layout, type 0x03, sub-type 0x0b (Part 2)
- [RFC 9830 §3, §6.9](https://www.rfc-editor.org/rfc/rfc9830.html): the C and O bits of the Color flags and the Color-Only types 0–3 (Part 2)
- [RFC 9256 §5.1, §8.2, §8.8.1](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.8.1): when a segment list is invalid; drop-upon-invalid; steering for Color-Only types 0, 1 and 2, and the IGP fallback for a color with no valid policy (Concepts, Part 2)
- [RFC 9350 §14.1](https://www.rfc-editor.org/rfc/rfc9350.html#section-14.1): Flex-Algo prefix SIDs in MPLS forwarding and the rule to drop when there is no path (Part 2)
- [RFC 9256 §2, §8.4](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.4): SR policies, one direction each, and color steering (Parts 1–2)
- [RFC 8402 §3.1](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1): several SIDs for one prefix, one per algorithm
- [RFC 8667 §2.1](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1): the Prefix-SID sub-TLV and its Algorithm field (Part 1)
- [RFC 8570 §4.2](https://www.rfc-editor.org/rfc/rfc8570.html#section-4.2): the Min/Max Unidirectional Link Delay sub-TLV (Part 2)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): the Linux delay emulator used on r2–r3 (Part 2)
- [FRR pathd documentation](https://docs.frrouting.org/en/latest/pathd.html): `segment-list`, `policy`, `binding-sid`, `candidate-path`
- [Nokia SR Linux: Flex-Algo for IS-IS](https://documentation.nokia.com/srlinux/26-3/books/segment-routing/flex-algorithm-isis.html): BGP steering with `set-flex-algo` (Implementation notes)
- [Cisco: Understand Segment Routing Traffic Engineering](https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html): IOS-XR policy commands in the vendor tab
- [RFC 9350 §5.1, §15.5, §18.1.2](https://www.rfc-editor.org/rfc/rfc9350.html#section-18.1.2): metric types (1 = minimum unidirectional delay) and the number of Flex-Algos (Going deeper)
- [RFC 5357](https://www.rfc-editor.org/rfc/rfc5357.html): Two-Way Active Measurement Protocol; [RFC 8762](https://www.rfc-editor.org/rfc/rfc8762.html): Simple Two-way Active Measurement Protocol (Going deeper)
