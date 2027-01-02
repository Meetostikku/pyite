# Wide metrics and symmetric path steering

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) is a link-state routing protocol:
every router floods its links, with a cost on each, and runs Shortest Path First (SPF) over the shared
map (`isis-primer`). In `lsps-flooding-spf` the four routers of this diamond converged on the same
map, and traffic took the cheapest paths across it.

**Where wide metrics came from.** The cost on each link is the operator's lever for moving traffic.
The original IS-IS gave it only 6 bits, as Concepts shows. The larger, "wide" metrics came with new
link and prefix entries that Henk Smit and Tony Li first published in June 2004, as Request for
Comments (RFC) 3784, and that RFC 5305 replaced in October 2008. Their main goal was to carry the
link details that traffic engineering needs; a larger metric range and a better encoding of prefixes
were secondary goals ([RFC 5305 §1](https://www.rfc-editor.org/rfc/rfc5305.html#section-1)).

**Where this lab fits.** This is the last of four labs in the IS-IS fundamentals series. It keeps the
diamond from `lsps-flooding-spf` and uses wide metrics to move traffic between `r1` and `r4` onto one
path in both directions. The broadcast series comes next, after the reading lesson
`isis-reading-broadcast-dis`.

## Before you start

- `isis-reading-framing-adjacencies-lsps`: wide metrics (Request for Comments (RFC) 5305), and Dijkstra's Shortest Path First (SPF) calculation over outbound edges.
<!-- only: srl -->
- `isis-fundamentals-lsps-flooding-spf`: Link State Protocol Data Units (LSPs), Type-Length-Value (TLV) blocks 22 and 135, and SPF.
<!-- /only -->
<!-- only: frr -->
- `isis-fundamentals-lsps-flooding-spf-frr`: Link State Protocol Data Units (LSPs), Type-Length-Value (TLV) blocks 22 and 135, and SPF.
<!-- /only -->

## Scenario

All four routers now share a synchronized Level 2 Intermediate System to Intermediate System (IS-IS) Link-State Database (LSDB). `r1` and `r4` can ping each other's loopbacks across both halves of the diamond. Every transit link carries the default metric `10`, so traffic can take either the north path (`r1–r2–r4`) or the south path (`r1–r3–r4`). In this lab you use wide metrics to steer `r1 ↔ r4` traffic symmetrically onto the south path.

| Node | Platform | Loopback | North / south transit link |
|------|----------|----------|----------------------------|
<!-- only: srl -->
| `r1` | Nokia Service Router Linux (SR Linux) | `10.255.0.1/32` | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3 |
| `r2` | FRRouting (FRR) | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| `r3` | SR Linux | `10.255.0.3/32` | `e1-1` `10.0.2.1/31` → r1, `e1-2` `10.0.4.0/31` → r4 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRRouting (FRR) | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → r2, `eth2` `10.0.2.0/31` → r3 |
| `r2` | FRR | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| `r3` | FRR | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.0/31` → r4 |
<!-- /only -->
| `r4` | FRR | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.1/31` → r3 |

## Concepts for this lab

<!-- only: srl -->
In the previous lab (`isis-fundamentals-lsps-flooding-spf`, and the reading lesson `isis-reading-framing-adjacencies-lsps`), every router converged on the same four LSPs. They carry TLV 22 neighbor links and TLV 135 prefixes. This lab focuses on **wide metrics** and **directional SPF cost math**.
<!-- /only -->
<!-- only: frr -->
In the previous lab (`isis-fundamentals-lsps-flooding-spf-frr`, and the reading lesson `isis-reading-framing-adjacencies-lsps`), every router converged on the same four LSPs. They carry TLV 22 neighbor links and TLV 135 prefixes. This lab focuses on **wide metrics** and **directional SPF cost math**.
<!-- /only -->

**Narrow vs wide metrics (RFC 5305).** Original IS-IS encoded neighbor links in TLV 2, and Internet Protocol (IP) prefixes in TLV 128/130. Their link metric had only **6 bits** (`1–63`), and a whole path was capped at **10 bits** (`1023`). A modern backbone mixes 1G, 10G, 100G and 400G links. With 63 steps you can't even express the speed ratio between the slowest and fastest links, and a 20-hop path hits the ceiling.

**RFC 5305** replaced those limits with **wide metrics**: TLV 22 (*Extended IS Reachability*) carries a **24-bit** link metric (`0–16,777,215`), and TLV 135 (*Extended IP Reachability*) carries a **32-bit** prefix metric.

Step through a common scheme, one metric unit per 1 Gbit/s below 400G, and see where narrow metrics
run out:

<!-- only: srl -->
```show
title: Fitting four link speeds into 6 bits and 24 bits
text: An operator wants metric = 400 Gbit/s divided by the link speed, so faster links cost less.
simplifies: A made-up stage with one link of each speed; the lab itself uses the flat default of 10 on every link.
stage:
  nodes:
    a: {at: [60, 130]}
    b: {at: [260, 30]}
    c: {at: [460, 130]}
    d: {at: [260, 230]}
  links: [{a-b: 400G}, {b-c: 100G}, {c-d: 10G}, {d-a: 1G}]
tables:
  "Metric per link":
    columns: [link speed, wanted, "narrow (max 63)", "wide (max 16,777,215)"]
    rows:
      - [400G, "1", "-", "-"]
      - [100G, "4", "-", "-"]
      - [10G, "40", "-", "-"]
      - [1G, "400", "-", "-"]
simulate:
  - caption: 400G, 100G and 10G fit easily into narrow metrics' 6 bits.
    tables: {"Metric per link": {set: [[400G, "1", "1", "1"], [100G, "4", "4", "4"], [10G, "40", "40", "40"]]}}
  - caption: 1G wants 400, but narrow metrics stop at 63. It gets squashed to 63, so a 1G link looks only about one and a half times worse than 10G, instead of ten times worse.
    ports: {a:d: {text: "narrow: 63", tone: bad}, d:a: {text: "narrow: 63", tone: bad}}
    tables: {"Metric per link": {set: [[1G, "400", "63 (squashed)", "400"]]}}
  - caption: With wide metrics the 1G link gets its full 400, and SPF routes around it whenever a faster path exists.
    ports: {a:d: {text: "wide: 400", tone: ok}, d:a: {text: "wide: 400", tone: ok}}
    send: [{path: [a, b, c], label: traffic a to c, color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Fitting four link speeds into 6 bits and 24 bits
text: An operator wants metric = 400 Gbit/s divided by the link speed, so faster links cost less.
simplifies: A made-up stage with one link of each speed; the lab itself uses FRR's flat default of 10 on every link.
stage:
  nodes:
    a: {at: [60, 130]}
    b: {at: [260, 30]}
    c: {at: [460, 130]}
    d: {at: [260, 230]}
  links: [{a-b: 400G}, {b-c: 100G}, {c-d: 10G}, {d-a: 1G}]
tables:
  "Metric per link":
    columns: [link speed, wanted, "narrow (max 63)", "wide (max 16,777,215)"]
    rows:
      - [400G, "1", "-", "-"]
      - [100G, "4", "-", "-"]
      - [10G, "40", "-", "-"]
      - [1G, "400", "-", "-"]
simulate:
  - caption: 400G, 100G and 10G fit easily into narrow metrics' 6 bits.
    tables: {"Metric per link": {set: [[400G, "1", "1", "1"], [100G, "4", "4", "4"], [10G, "40", "40", "40"]]}}
  - caption: 1G wants 400, but narrow metrics stop at 63. It gets squashed to 63, so a 1G link looks only about one and a half times worse than 10G, instead of ten times worse.
    ports: {a:d: {text: "narrow: 63", tone: bad}, d:a: {text: "narrow: 63", tone: bad}}
    tables: {"Metric per link": {set: [[1G, "400", "63 (squashed)", "400"]]}}
  - caption: With wide metrics the 1G link gets its full 400, and SPF routes around it whenever a faster path exists.
    ports: {a:d: {text: "wide: 400", tone: ok}, d:a: {text: "wide: 400", tone: ok}}
    send: [{path: [a, b, c], label: traffic a to c, color: "#e8590c"}]
```
<!-- /only -->

**No bigger on the wire.** A wide neighbor entry has a single metric and room for optional extra fields, called sub-TLVs. Without them, a neighbor still takes 11 bytes, as in the old format ([RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305.html#section-3)). The fold below explains where the extra bits came from.

<details class="deeper"><summary>Going deeper: where the extra bits came from</summary>

The original neighbor entry had room for four metrics: the default one, delay, expense and error. RFC 3719 reports that deployed networks used only the default, and RFC 5305 calls the other three unused overhead. It lays the entry out again with a single metric of 3 bytes and a length byte for sub-TLVs. Without sub-TLVs, a neighbor still takes 11 bytes, exactly as before ([RFC 3719 §4](https://www.rfc-editor.org/rfc/rfc3719.html#section-4); [RFC 5305 §3](https://www.rfc-editor.org/rfc/rfc5305.html#section-3)).

</details>

One wide-metric value has special meaning. Setting a TLV 22 link metric to the maximum, **`16,777,215` (`0xffffff`)**, tells every router's SPF not to use that link for normal transit traffic (RFC 5305 §3). The adjacency stays alive for testing.

<!-- only: srl -->
Open Shortest Path First (OSPF) calculates a default cost from interface bandwidth. IS-IS doesn't: it assigns every transit interface a flat default metric of **`10`** on both SR Linux and FRR. So operators set link metrics deliberately, to reflect latency, bandwidth or traffic-engineering policy.
<!-- /only -->
<!-- only: frr -->
Open Shortest Path First (OSPF) calculates a default cost from interface bandwidth. IS-IS doesn't: it gives every interface a flat default metric of **`10`** in FRR. So operators set link metrics deliberately, to reflect latency, bandwidth or traffic-engineering policy. In FRR, `isis metric 50` under the interface sets the metric for that interface's TLV 22 neighbor entry and its TLV 135 subnet.
<!-- /only -->

Here is that maximum metric at work on this lab's diamond (this lab doesn't configure it; it's a "what
if"):

<!-- only: srl -->
```show
title: Metric 16,777,215 takes r1–r2 out of SPF
text: Suppose both ends of r1–r2 advertised the maximum wide metric.
simplifies: A what-if on the lab topology; only r1's view is shown.
start:
  ports:
    r1:e1-1: "10"
    r2:eth1: "10"
simulate:
  - caption: Both ends advertise 16,777,215 for the link in TLV 22. The Hellos keep flowing, so the adjacency stays Up.
    ports: {r1:e1-1: {text: "max · adj Up", tone: warn}, r2:eth1: {text: "max · adj Up", tone: warn}}
    send:
      - {from: r1, to: r2, label: IIH, color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}
      - {from: r2, to: r1, label: IIH, color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s"}}
  - caption: Every router's SPF now leaves the link out completely. Traffic from r1 to r4's loopback goes south.
    send: [{path: [r1, r3, r4], label: "dst 10.255.0.4", color: "#e8590c"}]
  - caption: Even r1's traffic for r2's own loopback avoids the direct link and goes around the ring. The link carries IS-IS Hellos and LSPs, ready for testing, but no routed traffic.
    send: [{path: [r1, r3, r4, r2], label: "dst 10.255.0.2", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Metric 16,777,215 takes r1–r2 out of SPF
text: Suppose both ends of r1–r2 advertised the maximum wide metric.
simplifies: A what-if on the lab topology; only r1's view is shown.
start:
  ports:
    r1:eth1: "10"
    r2:eth1: "10"
simulate:
  - caption: Both ends advertise 16,777,215 for the link in TLV 22. The Hellos keep flowing, so the adjacency stays Up.
    ports: {r1:eth1: {text: "max · adj Up", tone: warn}, r2:eth1: {text: "max · adj Up", tone: warn}}
    send:
      - {from: r1, to: r2, label: IIH, color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Circuit Type: L2, Holding Time: 30 s, "3-way state": Up}}
      - {from: r2, to: r1, label: IIH, color: "#1c7ed6", pdu: {proto: IS-IS P2P IIH, Circuit Type: L2, Holding Time: 30 s, "3-way state": Up}}
  - caption: Every router's SPF now leaves the link out completely. Traffic from r1 to r4's loopback goes south.
    send: [{path: [r1, r3, r4], label: "dst 10.255.0.4", color: "#e8590c"}]
  - caption: Even r1's traffic for r2's own loopback avoids the direct link and goes around the ring. The link carries IS-IS Hellos and LSPs, ready for testing, but no routed traffic.
    send: [{path: [r1, r3, r4, r2], label: "dst 10.255.0.2", color: "#e8590c"}]
```
<!-- /only -->

<!-- only: srl -->
**Outbound-only cost and symmetric steering.** Each router advertises only its **outbound** cost in TLV 22. It never tells neighbors what cost to charge coming back. Dijkstra's SPF adds up those outbound edges strictly in the direction packets travel:
<!-- /only -->
<!-- only: frr -->
**Outbound-only cost and symmetric steering.** Each router advertises only its **outbound** cost in TLV 22. It never tells neighbors what cost to charge coming back. Dijkstra's SPF adds up those outbound edges strictly in the direction packets travel, then adds the prefix metric of the destination:
<!-- /only -->
- **Forward (`r1 → r4`):** `metric(r1→r2) + metric(r2→r4) + lo(r4)`.
<!-- only: srl -->
- **Return (`r4 → r1`):** `metric(r4→r2) + metric(r2→r1) + system0(r1)`.
<!-- /only -->
<!-- only: frr -->
- **Return (`r4 → r1`):** `metric(r4→r2) + metric(r2→r1) + lo(r1)`.
<!-- /only -->

Consider what happens if you raise only `r1`'s side of `r1–r2` from `10` to `50`, and forget `r2`:

- Forward traffic from `r1` sees north at `50 + 10 + 10 = 70` and south at `10 + 10 + 10 = 30`. So `r1` sends packets south, via `r3`.
<!-- only: srl -->
- Return traffic from `r4` still sees north at `10 + 10 + 0 = 20` and south at `10 + 10 + 0 = 20`. So `r4` keeps sending half its packets north, through `r2`.
<!-- /only -->
<!-- only: frr -->
- Return traffic from `r4` still sees north at `10 + 10 + 10 = 30` and south at `10 + 10 + 10 = 30`. So `r4` keeps sending half its packets north, through `r2`.
<!-- /only -->

Asymmetric paths confuse troubleshooting. They also break stateful firewalls that expect to see both halves of a flow.

Raising **both** ends fixes this. It triggers two LSP sequence-number increments (`r1.00-00` and `r2.00-00`) and floods the new TLV 22 values across the domain. Every router then reruns SPF. You can see it in `show isis database detail` (new TLV 22 metric `50`) and in `show ip route` (a single best next hop over the south path).

Step through the half-done change, with only `r1`'s end raised:

<!-- only: srl -->
```show
title: Raising only r1's end of r1–r2
text: The chip at each end of r1–r2 is the metric that router advertises outbound.
simplifies: Only r1–r4 loopback traffic is shown; r4's two equal paths are drawn as two packets.
start:
  ports:
    r1:e1-1: "10"
    r2:eth1: "10"
tables:
  "Path costs":
    columns: [direction, north (r2), south (r3)]
    rows:
      - [r1 to r4, "30", "30"]
      - [r4 to r1, "20", "20"]
simulate:
  - caption: r1 raises its own end to 50 and floods a new r1.00-00 with the new TLV 22 metric.
    ports: {r1:e1-1: {text: "50", tone: warn}}
    send:
      - {from: r1, to: r2, label: "LSP r1 (r2: 50)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r1.00-00", "IS Reach": "r2 50"}}
      - {from: r1, to: r3, label: "LSP r1 (r2: 50)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r1.00-00", "IS Reach": "r2 50"}}
    tables: {"Path costs": {set: [[r1 to r4, "70", "30"]]}}
  - caption: Forward traffic from r1 now goes south, where 30 beats 70.
    send: [{path: [r1, r3, r4], label: "dst 10.255.0.4", color: "#e8590c"}]
  - caption: r4's return path uses r2's end of the link, which still says 10. r4 sees 20 both ways and keeps sending half its replies north. The flow is now asymmetric.
    send:
      - {path: [r4, r2, r1], label: "dst 10.255.0.1", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "dst 10.255.0.1", color: "#c2255c"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Raising only r1's end of r1–r2
text: The chip at each end of r1–r2 is the metric that router advertises outbound.
simplifies: Only r1–r4 loopback traffic is shown; r4's two equal paths are drawn as two packets.
start:
  ports:
    r1:eth1: "10"
    r2:eth1: "10"
tables:
  "Path costs":
    columns: [direction, north (r2), south (r3)]
    rows:
      - [r1 to r4, "30", "30"]
      - [r4 to r1, "30", "30"]
simulate:
  - caption: r1 raises its own end to 50 and floods a new r1.00-00 with the new TLV 22 metric.
    ports: {r1:eth1: {text: "50", tone: warn}}
    send:
      - {from: r1, to: r2, label: "LSP r1 (r2: 50)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, Sequence: "0x00000003", IS Reach: "r2 50, r3 10", IP Reach: "10.0.1.0/31 m50"}, new: [Sequence, IS Reach, IP Reach], tag: [LSP ID, IS Reach]}
      - {from: r1, to: r3, label: "LSP r1 (r2: 50)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, Sequence: "0x00000003", IS Reach: "r2 50, r3 10", IP Reach: "10.0.1.0/31 m50"}, new: [Sequence, IS Reach, IP Reach], tag: [LSP ID, IS Reach]}
    tables: {"Path costs": {set: [[r1 to r4, "70", "30"]]}}
  - caption: Forward traffic from r1 now goes south, where 30 beats 70.
    send: [{path: [r1, r3, r4], label: "dst 10.255.0.4", color: "#e8590c"}]
  - caption: r4's return path uses r2's end of the link, which still says 10. r4 sees 30 both ways and keeps sending half its replies north. The flow is now asymmetric.
    send:
      - {path: [r4, r2, r1], label: "dst 10.255.0.1", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "dst 10.255.0.1", color: "#c2255c"}
```
<!-- /only -->

```figure
type: header
title: "TLV 22 Extended IS Reachability, one neighbor entry"
note: "Layout from RFC 5305 §3."
fields:
  - {name: "Type", bits: 8, value: "22"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow; the neighbor entry below can repeat"}
  - {name: "Neighbor System ID", bits: 48, about: "The router at the far end of the link"}
  - {name: "Pseudonode ID", bits: 8, about: "0 for a router, non-zero when the neighbor is a LAN pseudonode"}
  - {name: "Default Metric", bits: 24, highlight: true, about: "Cost of the link, outbound from the advertising router"}
  - {name: "Sub-TLVs Length", bits: 8, about: "Bytes of sub-TLVs that follow"}
  - {name: "Sub-TLVs", bytes: "0-244", about: "Optional extra attributes of this neighbor"}
```

<!-- only: srl -->
```mermaid
flowchart LR
  r1["r1 (lo m0)"] <-->|"m50 both ends"| r2["r2 (lo m10)"]
  r2 <-->|"m10"| r4["r4 (lo m10)"]
  r1 <-->|"m10"| r3["r3 (lo m0)"]
  r3 <-->|"m10"| r4
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  r1["r1 (lo m10)"] <-->|"m50 both ends"| r2["r2 (lo m10)"]
  r2 <-->|"m10"| r4["r4 (lo m10)"]
  r1 <-->|"m10"| r3["r3 (lo m10)"]
  r3 <-->|"m10"| r4
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: migrating from narrow to wide, and what else wide TLVs carry</summary>

**Why you can't just flip the switch.** A router set to narrow reads only TLV 2 and TLV 128/130; a
router set to wide reads only TLV 22 and TLV 135. During a rolling change, each half sees the other
half's routers with no links at all, and the network splits. RFC 3787 §5 describes the safe path,
which FRR exposes as `metric-style transition`:

1. Every router sends **both** styles and accepts both (FRR `transition`).
2. Once every router does, switch them all to sending wide only.
3. Finally accept wide only, and raise metrics above 63 where you want them.

A side effect to watch in step 1: the narrow and wide copies of a link may carry different metrics. RFC 3787 §5.2 then has every router use the lower of the two, so all routers still compute the same paths. That works only if every implementation follows it, and §5.1 says the two copies SHOULD agree. The safe habit is to keep them equal until narrow is gone.

**The limits, precisely.** A TLV 22 link metric is 24 bits; the top value, 0xFFFFFF, is reserved
to keep a link out of SPF (RFC 5305 §3). A TLV 135 prefix metric is 32 bits. But a prefix advertised above **0xFE000000** (MAX_PATH_METRIC) is left out of normal SPF (RFC 5305 §4). Path totals at or above that value are capped there (§3), so arithmetic on long paths can't overflow 32 bits.

**Wide TLVs have room for more.** TLV 22 and TLV 135 carry *sub-TLVs* after each entry. That is
where traffic engineering puts link bandwidth and admin groups (RFC 5305 §3), and where Segment
Routing puts its adjacency and prefix labels (RFC 8667). The narrow TLVs have no such room, so a network that uses traffic engineering or Segment Routing needs wide metrics.

**Picking metrics.** The IS-IS standard has no bandwidth-based cost. FRR and SR Linux start every interface at 10 (SR Linux also offers an optional reference-bandwidth `auto-cost`). Two schemes an operator can use:

- *Reference bandwidth*: cost = a reference speed ÷ link speed. With a reference of 1 Tbit/s, a 100G link costs 10 and a 10G link 100.
- *Latency-based*: cost derived from the link's one-way delay, for example one unit per 10 microseconds. This keeps traffic on short fibers.

Either way, set both ends of a link to the same value, unless you want the two directions to differ.

</details>

## Steering traffic symmetrically onto the south path

**Predict.** Before applying Task 1, predict two things. Once both ends of `r1–r2` are `50`, what north and south path costs will `r1` and `r4` compute? And which way will `r2` itself route to `10.255.0.1/32`?

<!-- only: srl -->
**Task 1.** Raise the Level 2 IS-IS metric on `r1–r2` from `10` to `50` on **both** `r1` (`ethernet-1/1.0`) and `r2` (`eth1`), steering `r1 ↔ r4` traffic symmetrically onto the south path (`r1–r3–r4`):
<!-- /only -->
<!-- only: frr -->
**Task 1.** Raise the Level 2 IS-IS metric on `r1–r2` from `10` to `50` on **both** `r1` and `r2` (`eth1` on each), steering `r1 ↔ r4` traffic symmetrically onto the south path (`r1–r3–r4`):
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols isis instance core interface ethernet-1/1.0 level 2 metric 50
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
interface eth1
 isis metric 50
exit
end
```
<!-- /only -->

```on:r2
configure terminal
interface eth1
 isis metric 50
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1
     isis metric 50 level-2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-a1.html
eos:
  cmd: |
    interface Ethernet1
     isis metric 50 level-2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Inspect the updated routes on `r1`, `r4`, and `r2`:

<!-- only: srl -->
```on:r1
show network-instance default route-table ipv4-unicast prefix 10.255.0.4/32
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip route 10.255.0.4/32
```
<!-- /only -->

```on:r4
show ip route 10.255.0.1/32
```

<!-- only: srl -->
```text
Routing entry for 10.255.0.1/32
  Known via "isis", distance 115, metric 20, best
  * 10.0.4.0, via eth2, weight 1
```
<!-- /only -->
<!-- only: frr -->
```text
r4# show ip route 10.255.0.1/32
Routing entry for 10.255.0.1/32
  Known via "isis", distance 115, metric 30, best
  Last update 00:00:34 ago
  * 10.0.4.0, via eth2, weight 1
```
<!-- /only -->

<!-- only: srl -->
How to read FRR's `show ip route 10.255.0.1/32` on `r4`:
<!-- /only -->
<!-- only: frr -->
```on:r2
show ip route 10.255.0.1/32
```
<!-- /only -->

<!-- only: frr -->
```text
r2# show ip route 10.255.0.1/32
Routing entry for 10.255.0.1/32
  Known via "isis", distance 115, metric 40, best
  Last update 00:00:35 ago
  * 10.0.3.1, via eth2, weight 1
```

How to read `show ip route 10.255.0.1/32`:

- `Known via "isis"` names the protocol.
<!-- /only -->
- `distance 115` is FRR's Administrative Distance (AD) for IS-IS.
<!-- only: srl -->
- `metric 20` is `10 (r4→r3) + 10 (r3→r1) + 0 (r1 system0)`.
<!-- /only -->
<!-- only: frr -->
- `metric 30` on `r4` is `10 (r4→r3) + 10 (r3→r1) + 10 (r1's lo)`.
<!-- /only -->
- `best` and `*` confirm this entry is installed in the Forwarding Information Base (FIB).
- `10.0.4.0, via eth2` is `r3`, on the south path.

<!-- only: srl -->
```on:r2
show ip route 10.255.0.1/32
```
<!-- /only -->
<!-- only: frr -->
A single `*` line means one next hop: the north–south tie from the previous lab is gone.
<!-- /only -->

<!-- only: srl -->
```text
Routing entry for 10.255.0.1/32
  Known via "isis", distance 115, metric 30, best
  * 10.0.3.1, via eth2, weight 1
```
<!-- /only -->
<!-- only: frr -->
To see the change at its source, read `r1`'s new LSP from any router:
<!-- /only -->

<!-- only: srl -->
On `r2`, the route to its own neighbor's loopback leaves through `eth2` toward `r4` (`10.0.3.1`), not across `eth1`, at `metric 30`. The next section explains why.
<!-- /only -->
<!-- only: frr -->
```on:r4
show isis database detail r1.00-00
```

```text
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00                  112   0x00000003  0x0f16    1096    0/0/0
...
  Extended Reachability: 0000.0000.0002.00 (Metric: 50)
  Extended Reachability: 0000.0000.0003.00 (Metric: 10)
  IPv4 Interface Address: 10.255.0.1
  Extended IP Reachability: 10.0.1.0/31 (Metric: 50)
  Extended IP Reachability: 10.255.0.1/32 (Metric: 10)
  Extended IP Reachability: 10.0.2.0/31 (Metric: 10)
```

`SeqNumber` went up by one, because `r1` rebuilt its LSP. Here it went from `0x00000002` to `0x00000003`; the exact numbers depend on how often `r1` has rebuilt its LSP since it started. The TLV 22 entry toward `r2` (`0000.0000.0002.00`) now carries `Metric: 50`. So does the TLV 135 entry for the `r1–r2` subnet `10.0.1.0/31`. The south link stays at `10`.
<!-- /only -->

From **Tests**, run **Traceroute r1 → r4 (loopback)** and **Traceroute r4 → r1 (loopback)** — both highlight `r1–r3–r4`. Start **Steady ping r1 → r4 (30 s)** and open **Flows** to watch Internet Control Message Protocol (ICMP) traffic follow the south path.

<!-- only: frr -->
Step through one ping from `r1`'s loopback to `r4`'s and its reply, as the traceroutes show them:

```show
title: Symmetric traffic steered over the south path (r1–r3–r4)
text: After Task 1 raises r1–r2 to metric 50 on both ends, forward and return traffic both cross r3.
start:
  ports:
    r1:eth1: {text: "50", tone: warn}
    r2:eth1: {text: "50", tone: warn}
simulate:
  - caption: r1 sends an echo request with destination address 10.255.0.4. North now costs 50 + 10 + 10 = 70 against 30 south, so r1 forwards it out eth2 to r3, and r3 on to r4.
    send:
      - {path: [r1, r3, r4], label: "ICMP echo (cost 30)", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 10.255.0.1, Destination IP: 10.255.0.4}}
  - caption: r4's reply, with destination address 10.255.0.1, makes the same comparison from the other end. r2's side of r1–r2 is 50 too, so the reply also comes back through r3, and the flow is symmetric.
    send:
      - {path: [r4, r3, r1], label: "echo reply (cost 30)", color: "#c2255c", pdu: {proto: ICMP Echo Reply, Source IP: 10.255.0.4, Destination IP: 10.255.0.1}}
```

<!-- /only -->
### What happened

<!-- only: srl -->
Raising `r1–r2` to `50` on both ends caused `r1` and `r2` to increment their LSP sequence numbers and flood the new TLV 22 cost. North now costs `70` (`r1 → r4`) and `60` (`r4 → r1`), cleanly losing to south (`30` and `20`).
<!-- /only -->
<!-- only: frr -->
Raising `r1–r2` to `50` on both ends caused `r1` and `r2` to increment their LSP sequence numbers and flood the new TLV 22 cost. North now costs `50 + 10 + 10 = 70` in both directions, cleanly losing to south (`10 + 10 + 10 = 30`).
<!-- /only -->

<!-- only: srl -->
Step through a ping between the loopbacks of `r1` and `r4` with both ends at `50`:

```show
title: Symmetric traffic steered over the south path (r1–r3–r4)
text: After Task 1 raises r1–r2 to metric 50 on both ends, forward and return traffic both cross r3.
start:
  ports:
    r1:e1-1: {text: "metric 50", tone: warn}
    r2:eth1: {text: "metric 50", tone: warn}
simulate:
  - caption: "r1 and r2 each advertise 50 for the r1–r2 link in their TLV 22, one number per direction. Each floods a new LSP, so every router's SPF now sees 50 both ways on that link."
  - caption: "r1's echo request with destination address 10.255.0.4: north costs 50 + 10 + 10 = 70 (r4 advertises its lo at 10), south 10 + 10 + 10 = 30. r1 sends it via r3."
    send:
      - {path: [r1, r3, r4], label: "ICMP echo (metric 30)", color: "#e8590c", pdu: {proto: ICMP Echo request, Src address: 10.255.0.1, Dst address: 10.255.0.4}}
  - caption: "r4's echo reply with destination address 10.255.0.1: north costs 10 + 50 + 0 = 60 (SR Linux advertises system0 at 0), south 10 + 10 + 0 = 20. The reply also goes via r3, so both directions share one path."
    send:
      - {path: [r4, r3, r1], label: "echo reply (metric 20)", color: "#c2255c", pdu: {proto: ICMP Echo reply, Src address: 10.255.0.4, Dst address: 10.255.0.1}}
```

Now look at `r2`'s route to `10.255.0.1/32`. Going directly across `eth1` costs `50`. Going the long way around, `r2 → r4 → r3 → r1`, costs `10 + 10 + 10 + 0 = 30`. SPF optimizes the whole graph globally, so `r2` now routes to its own neighbor around the back of the ring.
<!-- /only -->
<!-- only: frr -->
Now look at `r2`'s route to `10.255.0.1/32`. Going directly across `eth1` costs `50`. Going the long way around, `r2 → r4 → r3 → r1`, costs `10 + 10 + 10 = 30` to reach `r1`. Both add `10` for `r1`'s `lo`: `60` direct against `40` around. SPF optimizes the whole graph globally, so `r2` now routes to its own neighbor around the back of the ring.
<!-- /only -->

Step through the finished change, including `r2`'s detour:

<!-- only: srl -->
```show
title: Both ends at 50, and r2's long way round
text: After Task 1, both r1 and r2 advertise 50 for the r1–r2 link.
simplifies: Only loopback traffic is shown; the LSP floods and SPF runs are squeezed into the first step.
start:
  ports:
    r1:e1-1: {text: "50", tone: warn}
    r2:eth1: "10"
tables:
  "Path costs":
    columns: [direction, north, south]
    rows:
      - [r1 to r4, "70", "30"]
      - [r4 to r1, "20", "20"]
      - [r2 to r1, "10 (direct)", "-"]
simulate:
  - caption: r2 raises its end to 50 and floods a new r2.00-00. Every router reruns SPF.
    ports: {r2:eth1: {text: "50", tone: warn}}
    send:
      - {from: r2, to: r1, label: "LSP r2 (r1: 50)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IS Reach": "r1 50"}}
      - {from: r2, to: r4, label: "LSP r2 (r1: 50)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IS Reach": "r1 50"}}
    tables: {"Path costs": {set: [[r4 to r1, "60", "20"], [r2 to r1, "50 (direct)", "30 (via r4, r3)"]]}}
  - caption: Both directions of the r1–r4 flow now use the south path.
    send:
      - {path: [r1, r3, r4], label: "dst 10.255.0.4", color: "#e8590c"}
      - {path: [r4, r3, r1], label: "dst 10.255.0.1", color: "#c2255c", at: 0.8}
  - caption: r2's own traffic for r1's loopback also leaves the direct link. Through r4 and r3 it costs 10 + 10 + 10 + 0 = 30, less than 50 direct, so SPF sends it round the back of the ring.
    send: [{path: [r2, r4, r3, r1], label: "dst 10.255.0.1", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: Both ends at 50, and r2's long way round
text: After Task 1, both r1 and r2 advertise 50 for the r1–r2 link.
simplifies: Only loopback traffic is shown; the LSP floods and SPF runs are squeezed into the first step.
start:
  ports:
    r1:eth1: {text: "50", tone: warn}
    r2:eth1: "10"
tables:
  "Path costs":
    columns: [direction, north, south]
    rows:
      - [r1 to r4, "70", "30"]
      - [r4 to r1, "30", "30"]
      - [r2 to r1, "20 (direct)", "-"]
simulate:
  - caption: r2 raises its end to 50 and floods a new r2.00-00. Every router reruns SPF.
    ports: {r2:eth1: {text: "50", tone: warn}}
    send:
      - {from: r2, to: r1, label: "LSP r2 (r1: 50)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, IS Reach: "r1 50, r4 10", IP Reach: "10.0.1.0/31 m50"}, new: [IS Reach, IP Reach], tag: [LSP ID, IS Reach]}
      - {from: r2, to: r4, label: "LSP r2 (r1: 50)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, IS Reach: "r1 50, r4 10", IP Reach: "10.0.1.0/31 m50"}, new: [IS Reach, IP Reach], tag: [LSP ID, IS Reach]}
    tables: {"Path costs": {set: [[r4 to r1, "70", "30"], [r2 to r1, "60 (direct)", "40 (via r4, r3)"]]}}
  - caption: Both directions of the r1–r4 flow now use the south path.
    send:
      - {path: [r1, r3, r4], label: "dst 10.255.0.4", color: "#e8590c"}
      - {path: [r4, r3, r1], label: "dst 10.255.0.1", color: "#c2255c", at: 0.8}
  - caption: r2's own traffic for r1's loopback also leaves the direct link. Through r4 and r3 it costs 10 + 10 + 10 plus 10 for r1's lo, 40 in all, less than 50 + 10 = 60 direct, so SPF sends it round the back of the ring.
    send: [{path: [r2, r4, r3, r1], label: "dst 10.255.0.1", color: "#e8590c"}]
```
<!-- /only -->

> **Think about it:** Suppose you need to take `r2` down for maintenance without losing Secure Shell (SSH) access to `r2`'s loopback. Why is the IS-IS **overload bit** (the LSP flag that asks other routers not to send transit traffic through this one) cleaner than manually raising metrics on every interface of `r2`?

<!-- only: srl -->
```quiz
question: "You raise r1–r2 to 50 on r1 only. Which direction of the r1 ↔ r4 flow still uses r2?"
choices:
  - text: "The return direction, from r4 toward r1"
    correct: true
    why: "r4's path through r2 uses r2's outbound metric toward r1, which is still 10. So r4 still sees 20 both ways and keeps sending some replies north."
  - text: "The forward direction, from r1 toward r4"
    why: "r1 now charges itself 50 to reach r2, so its north path costs 70 against 30 south. r1 sends everything south."
  - text: "Neither: the whole link is now 50 in both directions"
    why: "IS-IS link metrics are one-way. r2 still advertises 10 until you change r2's end too."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "You raise r1–r2 to 50 on r1 only. Which direction of the r1 ↔ r4 flow still uses r2?"
choices:
  - text: "The return direction, from r4 toward r1"
    correct: true
    why: "r4's path through r2 uses r2's outbound metric toward r1, which is still 10. So r4 still sees 30 both ways and keeps sending some replies north."
  - text: "The forward direction, from r1 toward r4"
    why: "r1 now charges itself 50 to reach r2, so its north path costs 70 against 30 south. r1 sends everything south."
  - text: "Neither: the whole link is now 50 in both directions"
    why: "IS-IS link metrics are one-way. r2 still advertises 10 until you change r2's end too."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "After Task 1, why does r2 reach r1's loopback through r4 and r3 instead of its direct link?"
choices:
  - text: "Its direct link now costs 50, and the way round costs 10 + 10 + 10 + 0 = 30"
    correct: true
    why: "SPF only compares total costs; it has no preference for direct neighbors. The three-hop path is simply cheaper."
  - text: "Its adjacency to r1 went down when the metric changed"
    why: "Changing a metric never touches the adjacency; Hellos keep flowing on r1–r2. Only the path choice changes."
  - text: "FRR never routes to a neighbor over a link with a raised metric"
    why: "There's no such rule. If the way round had cost more than 50, r2 would still use the direct link."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After Task 1, why does r2 reach r1's loopback through r4 and r3 instead of its direct link?"
choices:
  - text: "Its direct link now costs 50 + 10 = 60, and the way round costs 10 + 10 + 10 + 10 = 40"
    correct: true
    why: "SPF only compares total costs; it has no preference for direct neighbors. The three-hop path is simply cheaper."
  - text: "Its adjacency to r1 went down when the metric changed"
    why: "Changing a metric never touches the adjacency; Hellos keep flowing on r1–r2. Only the path choice changes."
  - text: "FRR never routes to a neighbor over a link with a raised metric"
    why: "There's no such rule. If the way round had cost more than the direct path, r2 would still use the direct link."
```
<!-- /only -->

```quiz
question: "On a backbone of 1G and 400G links, why are narrow metrics a problem?"
choices:
  - text: "At most 63 per link can't express how much slower 1G is than 400G"
    correct: true
    why: "Either the fast links get squeezed together or the slow ones are capped at 63, and SPF picks slow paths it shouldn't."
  - text: "Narrow metrics can't describe links faster than 100G"
    why: "A metric is just a number the operator chooses; any speed can be given one. The trouble is the small range of numbers."
  - text: "Narrow metrics stop the adjacency from forming on fast links"
    why: "The metric style doesn't affect Hellos. It only limits the costs SPF can work with."
```

## Summary

- Narrow metrics have 6 bits for a link, so 63 is the highest cost. Wide metrics have 24 bits for a link and 32 for
  a prefix.
- The highest link metric, 16,777,215, takes a link out of the normal SPF calculation while the adjacency stays up.
- IS-IS doesn't derive a cost from bandwidth. Every link starts at 10, so operators set metrics on purpose.
- A router advertises only its outbound cost. Raising the metric on one end of a link moves traffic in one
  direction only.
- You raised both ends of the link between r1 and r2 to 50. Each router built a new LSP, and SPF moved the traffic
  in both directions to the path through r3.
<!-- only: srl -->
- The north path now costs 70 from r1 and 60 from r4, against 30 and 20 for the south path.
- r2 reaches its own neighbor r1 the long way round, through r4 and r3, because that costs 30 against 50 for the
<!-- /only -->
<!-- only: frr -->
- The north path now costs 70 in both directions, against 30 for the south path.
- r2 reaches its own neighbor r1 the long way round, through r4 and r3, because that costs 40 against 60 for the
<!-- /only -->
  direct link.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Narrow metric | The original link metric: 6 bits, 1 to 63 | Concepts for this lab |
| Wide metric | The RFC 5305 metric: 24 bits for a link, 32 bits for a prefix | Concepts for this lab |
| Extended IS Reachability (TLV 22) | The LSP field that carries a neighbor and the wide link metric | Concepts for this lab |
| Extended IP Reachability (TLV 135) | The LSP field that carries a prefix and its 32-bit metric | Concepts for this lab |
| Maximum link metric | 16,777,215, which keeps a link out of normal SPF | Concepts for this lab |
| Outbound cost | The cost of leaving the router that advertises it; path costs add these up | Concepts for this lab |
| Asymmetric path | Traffic that goes one way and returns another | Concepts for this lab |
| Sub-TLV | An optional extra field after a TLV 22 or TLV 135 entry | Concepts for this lab |
| Metric style transition | The migration step in which routers send and accept both formats | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-fundamentals-wide-metrics-steering
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-fundamentals-wide-metrics-steering-frr
```
<!-- /only -->

## Security lens

- An attacker who controls one router, or injects a spoofed LSP, can advertise artificially low TLV 22 metrics. That pulls backbone traffic through a node they control, for eavesdropping (man-in-the-middle).
- Asymmetric metric tampering on one end of a link can also steer one direction of a flow around a stateful firewall, breaking inspection or causing silent drops.
<!-- only: srl -->
- Notice it: `show isis database detail` on FRR or `show network-instance default protocols isis database` on SR Linux shows unexpected TLV 22 metrics on transit links, and bidirectional traceroutes follow different paths.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show isis database detail` shows unexpected TLV 22 metrics on transit links, and bidirectional traceroutes follow different paths.
<!-- /only -->
- Stop it: protect LSPs with cryptographic authentication (RFC 5304) and audit IS-IS interface metrics with automated configuration checks.

## Further consideration

1. Setting the overload bit in a router's LSP tells peers not to transit it while keeping its loopback reachable. How does `overload on-boot` interact with Border Gateway Protocol (BGP) convergence to prevent transit blackholes after a reload?
2. Why does raising a link's metric on only one end create asymmetric routing in IS-IS, and when (if ever) is asymmetric Interior Gateway Protocol (IGP) routing acceptable in a production backbone?

## Reference

- [RFC 3787 §5](https://www.rfc-editor.org/rfc/rfc3787.html#section-5): migrating from narrow to wide metrics; §5.1–§5.2: the transition steps, and using the lower metric when narrow and wide disagree
- [RFC 8667](https://www.rfc-editor.org/rfc/rfc8667.html): Segment Routing sub-TLVs carried in TLV 22 and TLV 135
- [RFC 5305 §3–§4](https://www.rfc-editor.org/rfc/rfc5305.html#section-3): Wide metrics — Extended IS Reachability TLV 22 (24-bit link metric) and Extended IP Reachability TLV 135 (32-bit prefix metric); 11 bytes per neighbor in both the old and the new entry (§3)
- Henk Smit and Tony Li, ["IS-IS Extensions for Traffic Engineering"](https://www.rfc-editor.org/rfc/rfc3784.html), RFC 3784, June 2004: the first publication of the wide TLVs, replaced by RFC 5305 in October 2008; traffic engineering as the main goal, metric range and prefix encoding secondary (RFC 5305 §1) (Introduction)
<!-- only: srl -->
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): Per-level interface metrics
<!-- /only -->
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis metric` and `metric-style wide`
- [SR Linux 25.10.1 YANG, srl_nokia-isis.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang): defaults: Hello interval 9 s (3 s while DIS), multiplier 3, route preference L1/L2 internal 15/18 and external 160/165, LSP refresh = half the 1200 s lifetime (600 s), Hello padding disabled
- Jeff Parker (editor), ["Recommendations for Interoperable Networks using IS-IS"](https://www.rfc-editor.org/rfc/rfc3719.html), RFC 3719, February 2004: four metrics defined, only the default used (§4)
