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

**Unidirectional steering and asymmetric round-trip latency (Request for Comments, RFC 9256 §2.1).** An SR Policy steers packets in **one direction only** (`r1 → r5`). On this topology, `r2–r3` adds `15 ms` of delay in each direction (`~30 ms` round-trip when both echo request and echo reply cross `r2–r3`). Steering Gold's outbound traffic onto `16105` removes the outbound `15 ms` hop, dropping Gold's round-trip time from **`~30 ms` to `~15 ms`** — not `0 ms`, because `r5` still returns replies using Algorithm `0` (`16001`) north across `r3–r2` unless `r5` configures a reverse policy toward `16101`.

**Failure semantics: RFC 9350 §14.1 fail-closed vs BGP `CO=00` fallback (RFC 9256 §8.8.1).** Watch what happens when `r4–r6` fails and no algorithm `128` path to `r5` remains:

1. IS-IS withdraws `16105` from `r1`'s Label Forwarding Information Base (LFIB), honoring RFC 9350 §14.1's rule that packets carrying a Flex-Algo SID must be **dropped** rather than silently forwarded on Algorithm `0`.
2. Because `16105` is the policy's first segment, Free Range Routing (FRR) `pathd` marks policy `<color 100, endpoint 10.255.0.5>` **`Inactive`**.
3. Because Gold's BGP route carries `Color:00:100` (`CO=00`), BGP recursive resolution falls back to Algorithm `0` (`eth1`, label `16005`), restoring reachability at `~30 ms` instead of failing closed.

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
text: After both tasks, run Steady ping to Bulk and Gold and click Live to watch 16105 cross r1–r4.
live: {link: "r1:eth2", filter: "mpls", match: "request", label: "Gold [16105]", color: "#2b8a3e"}
simulate:
  - {path: [h1, r1, r2, r3, r5, h2], label: "Bulk [16005]", color: "#e8590c", at: 0}
  - {path: [h1, r1, r4, r6, r5, h3], label: "Gold [16105]", color: "#2b8a3e", at: 0.4}
  - {path: [h3, r5, r3, r2, r1, h1], label: "Gold reply [16001]", color: "#c2255c", at: 3.5}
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

Request for Comments (RFC) 9350 §14.1 takes the opposite view: traffic meant for a Flex-Algo path "MUST be dropped when there are no such paths available". FRR drops the label, as
the RFC asks, but BGP then resolves Gold through the default algorithm. Whether that's right
depends on the service: a trading feed might rather fail than be slow. Put the link back:

```console
labctl link srmpls-flex-algo-low-latency r4:eth2 up
```

The policy goes **Active** again within about 30 seconds, once IS-IS adjacency `r4–r6` is back.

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

- [RFC 9350 §14.1](https://www.rfc-editor.org/rfc/rfc9350#section-14.1): Flex-Algo prefix SIDs in MPLS forwarding and the rule to drop when there is no path (Part 2)
- [RFC 9256 §2, §8.4](https://www.rfc-editor.org/rfc/rfc9256#section-8.4): SR policies, one direction each, and color steering (Parts 1–2)
- [RFC 9012 §4.3](https://www.rfc-editor.org/rfc/rfc9012#section-4.3): the Color Extended Community (Part 2)
- [FRR pathd documentation](https://docs.frrouting.org/en/latest/pathd.html): `segment-list`, `policy`, `binding-sid`, `candidate-path`
- [Nokia SR Linux: Flex-Algo for IS-IS](https://documentation.nokia.com/srlinux/26-3/books/segment-routing/flex-algorithm-isis.html): BGP steering with `set-flex-algo` (Implementation notes)
- [Cisco: Understand Segment Routing Traffic Engineering](https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html): IOS-XR policy commands in the vendor tab
