# Steering a service onto the low-latency algorithm

## Scenario

Flexible Algorithm (Flex-Algo) 128 now avoids the slow `r2–r3` long-haul link: on r1, label
16105 reaches r5 south while 16005 still goes north. But no customer packet carries 16105 yet.
Both Bulk (`h2`) and Gold (`h3`) still cross the long haul. In this lab you put Gold, and only
Gold, onto algorithm 128, measure what it gains, and then break the south path to see what
happens to it.

| Service | Prefix | BGP color from r5 | Today on r1 | Goal on r1 |
|---|---|---|---|---|
| Bulk | 192.168.2.0/24 | none | `eth1`, 16005 | unchanged |
| Gold | 192.168.3.0/24 | 100 | `eth1`, 16005 | `eth2`, 16105 |

## Before you start

- `srmpls-reading-policies-and-flex-algo`: combining Flex-Algo Segment Identifiers (SIDs) with SR Policies, unidirectional steering, and failure fallback.
- `srmpls-flex-algo-constraints`: algorithm 128 excludes the `HIGH-DELAY` link.
- `srmpls-traffic-engineering-color-steering`: Border Gateway Protocol (BGP) color and `set sr-te color`.

## Concepts for this lab

Algorithm `128` now avoids the 15 ms long-haul link `r2–r3`, so `r1` holds two Multiprotocol Label Switching (MPLS) labels for `r5`: `16005` (Algorithm `0`, north) and `16105` (Algorithm `128`, south). Because customer prefixes learned over Border Gateway Protocol (BGP) still resolve recursively onto Algorithm `0` by default, moving Gold (`192.168.3.0/24`) onto `16105` while leaving Bulk (`192.168.2.0/24`) on `16005` combines **Flex-Algo** with **BGP Color Automated Steering** (`srmpls-reading-policies-and-flex-algo` covers both mechanisms in full).

**Why a single-label Flex-Algo SR Policy scales better than explicit waypoints.** In the Segment Routing Traffic Engineering (SR-TE) series, steering Gold south required an explicit multi-label segment list (`[16006, 16005]`) that pinned each waypoint by hand and added an extra 4-byte MPLS shim header. With Flex-Algo, the SR Policy needs only **one label** (`[16105]`). Every transit router already knows `16105` means "reach `r5` along the algorithm `128` Shortest Path First (SPF) tree," so if a south-plane link metric changes, Intermediate System to Intermediate System (IS-IS) recomputes the constrained tree automatically while the policy and Binding Segment Identifier (BSID, `24100`) stay untouched.

**Unidirectional steering and asymmetric round-trip latency (Request for Comments, RFC 9256 §2.1).** An SR Policy is identified by its headend, color and endpoint, so it exists only on the headend (`r1`) and steers packets in **one direction only** (`r1 → r5`). On this topology, `r2–r3` adds `15 ms` of delay in each direction (`~30 ms` round-trip when both echo request and echo reply cross `r2–r3`). Steering Gold's outbound traffic onto `16105` removes the outbound `15 ms` hop, dropping Gold's round-trip time from **`~30 ms` to `~15 ms`** — not `0 ms`, because `r5` still returns replies using Algorithm `0` (`16001`) north across `r3–r2` unless `r5` configures a reverse policy toward `16101`.

**Failure semantics: RFC 9350 §14.1 fail-closed vs BGP `CO=00` fallback (RFC 9256 §8.8.1).** Watch what happens when `r4–r6` fails and no algorithm `128` path to `r5` remains:

1. IS-IS withdraws `16105` from `r1`'s Label Forwarding Information Base (LFIB), honoring RFC 9350 §14.1's rule that packets carrying a Flex-Algo SID must be **dropped** rather than silently forwarded on Algorithm `0`.
2. Because `16105` is the policy's first segment and r1 can no longer resolve it to an egress interface and next hop (RFC 9256 §5.1), Free Range Routing (FRR) `pathd` marks policy `<color 100, endpoint 10.255.0.5>` **`Inactive`**.
3. Because Gold's BGP route carries `Color:00:100` (`CO=00`), BGP recursive resolution falls back to Algorithm `0` (`eth1`, label `16005`), restoring reachability at `~30 ms` instead of failing closed.

The fallback in step 3 is decided by two bits inside the color the route carries. The Color is an 8-byte extended community, and since RFC 9830 the top two bits of its Flags field are the Color-Only (CO) type:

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

So Gold's color is the bytes `03 0B 00 00 00 00 00 64`. With CO type 0 (RFC 9256 §8.8.1), `r1` steers Gold into the policy `(r5, 100)` if that policy is valid, and otherwise onto the ordinary Interior Gateway Protocol (IGP) path to the next hop `r5`: exactly the fallback in step 3. Types 1 and 2 widen the search to policies with a null or any endpoint before falling back; type 3 is reserved and treated as type 0. None of the CO types makes the route fail closed: every one ends with the IGP path. If Gold must never ride algorithm 0, RFC 9256 §8.2 describes a separate, optional behaviour, *drop-upon-invalid*: the invalid policy stays in the forwarding plane with an action to drop, and traffic steered onto it is dropped instead of rerouted. This lab doesn't configure it, so Gold falls back.

**What it looks like in `show` output.** In `show sr-te policy`, watch **`Status`** transition between `Active` and `Inactive`; in `show mpls table`, confirm `16105` (`SR (IS-IS)`) and `24100` (`SR-TE`) share nexthop `10.0.2.1`; and in `show ip route`, verify `192.168.3.0/24` uses `eth2, label 16105` while `192.168.2.0/24` keeps `eth1, label 16005`.

## Part 1 — A policy of one label

**The problem.** IS-IS, Intermediate System to Intermediate System, now computes a low-delay
path to every router, but forwarding still follows the BGP next hop: Gold's next hop is r5, and
r5 resolves through the default algorithm. Something on the headend must say "for this service,
use the algorithm 128 SID".

**The gist.** In the traffic-engineering labs, an SR policy (identified by color and endpoint)
held a *list* of Segment Identifiers (SIDs) that pinned a path hop by hop: `[16006, 16005]`
forced Gold through r6. With Flex-Algo the list can shrink to **one** label, 16105. That label
already means "to r5, avoiding the long haul" on every router. If the south path changes,
IS-IS recomputes the tree and the label follows. The policy never changes.

| Approach | Segment list | Who keeps the path right after a change |
|---|---|---|
| explicit waypoints | `[16006, 16005]` | the operator or a controller |
| Flex-Algo SID | `[16105]` | every router's algorithm 128 Shortest Path First (SPF) |

Nokia SR Linux can resolve a colored route straight onto an algorithm with no policy at all.
FRR 10.4 can't, so here a one-label policy does the job.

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
SID, with Binding Segment Identifier (BSID) 24100:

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
16105, out `eth2` to r4. The BSID 24100 is installed with that same next hop and label, so
anything sent to 24100 rides algorithm 128. Gold doesn't use it yet: nothing points Gold's route
at color 100.

<details class="deeper"><summary>Going deeper: what the one label carries, and why every hop agrees on it</summary>

16105 is not special on the wire. It is a 4-byte MPLS shim like any other label; the meaning
lives in each router's table. r5 created it in the definitions lab with
`segment-routing prefix 10.255.0.5/32 algorithm 128 index 105`, and floods it as a second Prefix-SID
sub-TLV in the same Extended Internet Protocol (IP) Reachability entry for its loopback (RFC 8667 §2.1):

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

**What it costs.** Each algorithm adds one Prefix-SID per router to every label table (six routers,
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
    why: "The BSID is a stable handle; it never changes with the path."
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

In **Capture** (preset **MPLS**, Multiprotocol Label Switching) on `r1–r4`, Gold's requests carry one label:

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
threshold. 15 ms would be advertised as 15000 (`0x003A98`). A Flex-Algo with metric type 1 uses
the *minimum* delay (RFC 9350 §5.1, §18.1.2). A path rule built on measured delay follows a fibre reroute on its own; a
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

```mermaid
flowchart TD
  F["r4–r6 fails"] --> N["no algorithm 128 path to r5"]
  N --> L["16105 removed from r1's table"]
  L --> D["policy color 100: Inactive"]
  D --> B["Gold resolves by algorithm 0"]
```

**Predict.** Will Gold stop, or keep working at some round-trip time? Start **Steady ping to Bulk
and Gold (30 s)**, then pull the `r4–r6` link:

```console
labctl link srmpls-flex-algo-low-latency r4:eth2 down
```

On r1, `show mpls table` loses 16105, `show sr-te policy` shows **Inactive**, and
`show ip route 192.168.3.0/24` falls back to `eth1`, label 16005. Gold keeps working, at 30 ms.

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
  - caption: BGP then resolves Gold through algorithm 0, label 16005 out eth1. Gold keeps working at about 30 ms; RFC 9350 would rather drop labelled Flex-Algo traffic than send it another way.
    tables: {"r1": {set: [["Gold route", "eth1, 16005"]]}}
    send: [{path: [h1, r1, r2, r3, r5, h3], label: "Gold 16005", color: "#e8590c"}]
```

Request for Comments (RFC) 9350 §14.1 says traffic meant for a Flex-Algo path "MUST be dropped
when there are no such paths available". FRR drops the label, as the RFC asks: no packet is ever
forwarded on 16105 along a non-algorithm-128 path. But the choice of *which label to push* is made
earlier, at the headend. RFC 9256 §8.8.1 says a route whose color matches no valid policy, with
the default color-only type 0, is steered "on the IGP path to the next-hop" (the Interior Gateway Protocol, here IS-IS), and that is what
BGP does with Gold. Whether that's right
depends on the service: a trading feed might rather fail than be slow. Put the link back:

```console
labctl link srmpls-flex-algo-low-latency r4:eth2 up
```

The policy goes **Active** again within about 30 seconds, once IS-IS adjacency `r4–r6` is back.

```quiz
question: "Gold's round trip fell from 30 ms to about 15 ms, not to almost zero. Why?"
choices:
  - text: "Only the request uses algorithm 128; r5 sends replies by algorithm 0, across the long haul"
    correct: true
    why: "SR policies are unidirectional. r5 would need its own policy toward 16101 for a fast return."
  - text: "Algorithm 128's south path has 15 ms of delay too"
    why: "The delay is configured only on r2–r3; the south path has almost none."
  - text: "The MPLS label adds 15 ms of processing"
    why: "Label processing takes microseconds; the 15 ms is the long-haul link the replies cross."
```

```quiz
question: "With r4–r6 down, Gold keeps working at 30 ms. What made that happen?"
choices:
  - text: "The policy went Inactive, so BGP re-resolved Gold through algorithm 0 and 16005"
    correct: true
    why: "FRR drops the 16105 entry as the RFC asks, but BGP falls back to the default algorithm for new packets."
  - text: "Algorithm 128 used the long haul as a backup"
    why: "The long haul is excluded from algorithm 128 entirely; it has no path to r5."
  - text: "TI-LFA repaired the policy"
    why: "No TI-LFA is configured here; the fallback is BGP resolution, not a repair."
```

## Implementation notes

<details class="deeper"><summary>Going deeper: FRR 10.4 policies on Flex-Algo SIDs</summary>

- `pathd` accepts an algorithm 128 SID as a segment like any other label and resolves it through
  the label table, so the policy follows algorithm 128's tree without knowing about Flex-Algo.
- In our tests, `pathd` stopped when a new policy was created with a `name` line in the same
  configuration file, so this lab's policy has no name.
- When the policy was configured a few seconds after the algorithm 128 change, r1 sometimes left
  BSID 24100 out of `show mpls table` until 16105 next changed. Gold's steering doesn't use the
  BSID, so it still worked.
- Nokia SR Linux can resolve a BGP route straight onto a Flex-Algo SID with no SR policy
  (`set-flex-algo` in a route policy). FRR needs the one-label policy.

</details>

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
- [RFC 9012 §4.3](https://www.rfc-editor.org/rfc/rfc9012#section-4.3): Color Extended Community layout, type 0x03, sub-type 0x0b (Concepts)
- [RFC 9830 §3, §6.9](https://www.rfc-editor.org/rfc/rfc9830): the C and O bits of the Color flags and the Color-Only types 0–3 (Concepts)
- [RFC 9256 §8.8.1, §8.2](https://www.rfc-editor.org/rfc/rfc9256#section-8.8.1): steering for Color-Only types 0, 1 and 2; drop-upon-invalid (Concepts)

- [RFC 9350 §14.1](https://www.rfc-editor.org/rfc/rfc9350#section-14.1): Flex-Algo prefix SIDs in MPLS forwarding and the rule to drop when there is no path (Part 2)
- [RFC 9256 §2, §8.4](https://www.rfc-editor.org/rfc/rfc9256#section-8.4): SR policies, one direction each, and color steering (Parts 1–2)
- [RFC 9256 §5.1, §8.8.1](https://www.rfc-editor.org/rfc/rfc9256#section-5.1): when a segment list is invalid, and the IGP fallback for a color with no valid policy (Part 2)
- [RFC 8667 §2.1](https://www.rfc-editor.org/rfc/rfc8667#section-2.1): the Prefix-SID sub-TLV and its Algorithm field (Part 1)
- [RFC 8570 §4.2](https://www.rfc-editor.org/rfc/rfc8570#section-4.2): the Min/Max Unidirectional Link Delay sub-TLV (Part 2)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): the Linux delay emulator used on r2–r3 (Part 2)
- [RFC 9012 §4.3](https://www.rfc-editor.org/rfc/rfc9012#section-4.3): the Color Extended Community (Part 2)
- [FRR pathd documentation](https://docs.frrouting.org/en/latest/pathd.html): `segment-list`, `policy`, `binding-sid`, `candidate-path`
- [Nokia SR Linux: Flex-Algo for IS-IS](https://documentation.nokia.com/srlinux/26-3/books/segment-routing/flex-algorithm-isis.html): BGP steering with `set-flex-algo` (Implementation notes)
- [Cisco: Understand Segment Routing Traffic Engineering](https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html): IOS-XR policy commands in the vendor tab
- [RFC 9350 §5.1, §15.5, §18.1.2](https://www.rfc-editor.org/rfc/rfc9350#section-18.1.2): metric types (1 = minimum unidirectional delay) and the number of Flex-Algos (Going deeper)
- [RFC 5357](https://www.rfc-editor.org/rfc/rfc5357): Two-Way Active Measurement Protocol; [RFC 8762](https://www.rfc-editor.org/rfc/rfc8762): Simple Two-way Active Measurement Protocol (Going deeper)
