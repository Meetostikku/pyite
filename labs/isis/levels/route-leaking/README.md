# Fixing suboptimal exits with L2→L1 route leaking (RFC 5302)

## Before you start

- `isis-reading-levels-hierarchy`: leaking routes from Level 2 into Level 1, and the Up/Down bit.
- `isis-levels-levels-and-att-bit`: L1/L2 border routers, the attached bit, and suboptimal exits.

## Scenario

`r2` and `r3` now run as Level 1/Level 2 (L1/L2) border routers between Area `49.0001` and the Level 2 backbone (`49.0002`). But `r1` has only an Attached (ATT) bit default route (`0.0.0.0/0`). So outbound traffic `h1 → h2` takes the expensive north Wide Area Network (WAN) link via `r2` (cost `120`). Return traffic `h2 → h1` uses `r3`'s fast fiber (cost `40`). In this lab you leak `192.168.2.0/24` and `10.255.0.4/32` from L2 into L1 on both borders. Then `r1` can pick the true shortest path, without creating a routing loop between the levels.

| Node | Platform | Role | L1 cost from `r1` | L2 cost to `192.168.2.0/24` |
|------|----------|------|-------------------|-----------------------------|
| `r1` | Nokia Service Router Linux (SR Linux) | L1 (`49.0001`) | `0` | — |
| `r2` | SR Linux | L1/L2 border | `10` | `110` (`100 + 10`) |
| `r3` | SR Linux | L1/L2 border | `20` | `20` (`10 + 10`) |
| `r4` | FRRouting (FRR) | L2 (`49.0002`) | — | `10` (local `eth3`) |

## Concepts for this lab

In the previous lab (`isis-levels-levels-and-att-bit`, and the reading lesson `isis-reading-levels-hierarchy`), both L1/L2 borders set `ATT = 1`. So `r1` sent outbound traffic to its nearest exit (`r2`, total cost `120`) instead of over the fast fiber via `r3` (total cost `40`). This lab fixes that suboptimal exit. The tool is **Request for Comments (RFC) 5302 L2→L1 route leaking**, with its **Up/Down bit** to prevent loops.

**Leaking routes down, with their real costs.** An area with two exits needs to know which exit is really closer to a destination. Under RFC 1195 alone, a Level 1 router has no information about prefixes in Level 2, so its nearest border is in effect a default route without metric information, even when that border sits behind a slow backbone link ([RFC 5302 §1.1](https://www.rfc-editor.org/rfc/rfc5302.html#section-1.1)).

RFC 5302 fixes this without flooding the whole backbone into Area `49.0001`. You pick specific L2 prefixes (`192.168.2.0/24` and `10.255.0.4/32`) and leak them into Level 1. Each one travels in **Type-Length-Value (TLV) 135** inside the border's Level 1 Link State Protocol Data Unit (LSP). It carries the border's true total L2 cost:
- `r2` reaches `192.168.2.0/24` across its metric-100 WAN plus `r4`'s metric-10 Local Area Network (LAN). So `r2` leaks it into L1 at **metric `110`**.
- `r3` reaches `192.168.2.0/24` across its metric-10 fiber plus `r4`'s metric-10 LAN. So `r3` leaks it into L1 at **metric `20`**.

On `r1`, longest-prefix match prefers the leaked `/24` over the ATT-bit `0.0.0.0/0`. The default stays in the table for any remote destination that wasn't leaked. Level 1 Shortest Path First (SPF) then adds `r1`'s own L1 link cost to each border's metric: `10 + 110 = 120` via `r2`, against `20 + 20 = 40` via `r3`. It installs `r3` as the best next hop.

Step through the leak on this lab's routers, with `r1`'s route table:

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

**What leaking costs.** The authors of RFC 5302 call it a compromise. Areas help Intermediate System to Intermediate System (IS-IS) grow in two ways: LSPs stay inside their area, and summaries cut the number of prefixes. Leaking leaves the first alone but gives up some of the second. More prefixes mean more memory, more to transmit and more to compute across the domain. They ask operators to be aware of the trade between scalability and optimal routes ([RFC 5302 §1.2](https://www.rfc-editor.org/rfc/rfc5302.html#section-1.2)).

**The Up/Down bit prevents loops between the levels.** Leaking routes down creates a subtle loop hazard when two borders share an L1 area. `r2` and `r3` are both in Area `49.0001`. So `r2` hears `r3`'s leaked L1 route (`192.168.2.0/24` at metric `20`) through `r1`. Its total L1 cost is `10 + 20 + 20 = 50`, cheaper than `r2`'s own L2 cost of `110`.

Now recall that L1 prefixes go up into Level 2 automatically. Without a guard, `r2` would copy `r3`'s leaked route right back up into Level 2 as an ordinary Level 1 prefix, so `r4` would learn it from `r2`. If the original source then withdrew the prefix, the two borders could keep each other's stale copy alive and `r4` could keep following it, which is a routing loop between the levels ([RFC 5305 §4.1](https://www.rfc-editor.org/rfc/rfc5305.html#section-4.1)).

[RFC 5302 §2](https://www.rfc-editor.org/rfc/rfc5302.html#section-2) and RFC 5305 §4.1 block that loop with the **Up/Down bit**, the top bit of TLV 135's control byte. A prefix advertised from Level 2 down into Level 1 **MUST** carry `up-down = 1`. A prefix with `up-down = 1` that an L1/L2 router learns through Level 1 **MUST NOT** be advertised back into Level 2. On SR Linux the leaked prefix also carries RFC 7794's `readvertisement-flag`.

Step through the loop that would happen without the bit, and how the bit stops it:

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

**Another way to fix exits.** Instead of leaking, you can originate a default route from each border
with a metric that reflects the border's real distance to the outside, and optionally stop L1 routers from
installing the ATT default (FRR: `attached-bit receive ignore`, [FRR IS-IS docs](https://docs.frrouting.org/en/latest/isisd.html)).
The `isis-levels-route-leaking-frr` lab takes the first part of that approach.

</details>

## Configuring L2→L1 route leaking on r2 and r3

<details class="deeper"><summary>Going deeper: SR Linux export-policy dual-direction rule and RFC 7794 R-flag</summary>

In this lab's runs (see the live output under Reference), once an `export-policy` was attached to an SR Linux Intermediate System to Intermediate System (IS-IS) instance, SR Linux applied it in **both** directions, L2→L1 and L1→L2. So a `default-action reject` policy with only an L2→L1 statement would quietly stop the automatic L1→L2 propagation!

Our `l2-to-l1` policy therefore uses two statements:
- `statement 10`: matches `isis level 2` + `prefix-set leak-l2` → `accept` into `isis level 1` (leaks with `up-down true` plus RFC 7794 `readvertisement-flag`).
- `statement 20`: matches `isis level 1` → `accept` into `isis level 2` (keeps normal L1→L2 working while SR Linux's RFC 5302 check still blocks any `up-down true` prefix from looping back to L2).

FRR 10.4 sets `ATT = 1` on `level-1-2` routers, but it has no native L2→L1 leaking (`redistribute ipv4` does not include `isis`). That is why this lab puts SR Linux on `r2` and `r3`.

</details>

**Predict.** The Concepts worked out the costs on paper. Before applying Task 1, predict what you will see live. Which routers will flood new Level 1 LSPs? How will a packet capture mark the leaked prefix? And which hop of **Traceroute h1 → h2** will change?

**Task 1.** On **both** `r2` and `r3` (SR Linux), configure routing policy `l2-to-l1` to leak `192.168.2.0/24` and `10.255.0.4/32` from Level 2 into Level 1 while preserving L1→L2 propagation, and attach it as `export-policy` on IS-IS instance `core`:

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

Inspect the leaked L1 LSPs and updated route table on `r1`, verify loop prevention on `r4`, and re-run **Traceroute h1 → h2**:

```on:r1
info from state network-instance default protocols isis instance core level 1 link-state-database lsp 0000.0000.0002.00-00
show network-instance default route-table ipv4-unicast summary
```

```on:r4
show isis database detail
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

### What happened

Longest-prefix match on `r1` chose the leaked `/24` over the ATT-bit `/0`. L1 SPF picked `r3` (`20 + 20 = 40`) over `r2` (`10 + 110 = 120`), while `0.0.0.0/0` stayed pointing at `r2`. Both borders stamped `up-down: true` in TLV 135. So RFC 5302 stopped either border from reflecting `192.168.2.0/24` back up into Level 2 on `r4`. **Traceroute h1 → h2** flipped onto the symmetric south path `r1–r3–r4`.

**The leaked entry in the database.** Inside `r3`'s Level 1 LSP, the leaked TLV 135 entry reads as below. (The command above opens `r2`'s LSP, `0000.0000.0002.00-00`, where the same entry carries `r2`'s cost, `110`, as the capture further down shows.)

```text
prefix 192.168.2.0/24 {
    up-down true
    s-bit true
    metric 20
}
```

`up-down true` sits alongside `metric 20`. `s-bit true` is TLV 135's Sub-TLV bit (RFC 5305 §4): the entry carries sub-TLVs, here the RFC 7794 flags that mark the prefix as re-advertised.

#### Measured: before and after on this lab

Before Task 1, `r1` had no route for `192.168.2.0/24` at all, only the ATT-bit default (`0.0.0.0/0`, metric `10`, next hop `10.0.1.1` on `ethernet-1/1.0`, towards `r2`), and the traceroute went north:

```text
 1  192.168.1.1  1.437 ms
 2  10.0.1.1  5.170 ms
 3  10.0.4.1  0.665 ms
 4  192.168.2.10  0.674 ms
```

We applied Task 1 with a capture on `r1:e1-2` (the `r1`–`r3` link). Within a second both borders flooded new Level 1 LSPs. `tcpdump` decodes the Up/Down bit as `Distribution`:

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

## Summary

- The ATT-bit default carries no metric for the path beyond the border, so a Level 1 router can pick a poor exit.
- RFC 5302 route leaking puts chosen Level 2 prefixes into Level 1, each with the border's real Level 2 cost.
- Leaking gives up part of the scaling that areas bring. LSPs stay in their area, but every extra prefix takes memory, transmission and computation.
- A prefix leaked down carries Up/Down 1, and a border must never advertise it back into Level 2. This prevents a routing loop between the levels after the original source withdraws the prefix.
- Routes are compared by type first and metric second, so a border keeps its own Level 2 route even when a leaked copy looks cheaper.
- In this lab SR Linux applied the export policy in both directions, so the policy also needs a statement that keeps Level 1 prefixes going up.
- You leaked two prefixes on both borders. r1 now reaches h2's network through r3 at a cost of 40, the same path the replies take, and r4 never saw the leaked copies come back.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Route leaking | Advertising chosen Level 2 prefixes into Level 1 with their Level 2 cost | Concepts for this lab |
| Up/Down bit | The top bit of TLV 135's control byte; 1 means the prefix came down from Level 2 | Concepts for this lab |
| TLV 135 | The LSP field that carries IPv4 prefixes with their metrics | Concepts for this lab |
| Longest-prefix match | The rule that a leaked /24 is preferred to the default route | Concepts for this lab |
| Preference order | Route type is compared before metric, so a leaked route ranks below a border's own Level 2 route | Concepts for this lab |
| Re-advertised (R) flag | The RFC 7794 flag set on a prefix copied from one level to the other | Concepts for this lab |
| Export policy | The SR Linux routing policy that selects which prefixes are leaked | Configuring L2→L1 route leaking on r2 and r3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-levels-route-leaking
```

Then continue with **Next lab ▶**.

## Security lens

- A misconfigured or tampered route-leaking policy that leaks the entire L2 Link-State Database (LSDB) into a small L1 access router can exhaust its Forwarding Information Base (FIB) or Central Processing Unit (CPU).
- If a compromised L1 router injects a forged `/24` with `up-down: false` and a lower metric, it can hijack traffic inside Area `49.0001` and even propagate it up into Level 2.
- Notice it: `info from state network-instance default protocols isis instance core level 1 link-state-database` on SR Linux shows unexpected prefixes or `up-down false` on remote backbone subnets.
- Stop it: leak only explicit prefix sets (such as core loopbacks or key destinations), keep L1→L2 export policies strict, and authenticate LSPs (RFC 5304).

## Further consideration

1. A network could run flat Level 2 instead of L1/L2 plus RFC 5302 leaking. When does an L1/L2 hierarchy still pay for itself, and what does RFC 8667 (§2.1.2) say about propagating a Segment Routing Prefix Segment Identifier (Prefix-SID) for loopback `/32`s across levels?
2. Why does RFC 5302 forbid re-advertising an `up-down = 1` prefix from L1 back to L2 even when the L1 path cost looks lower than the direct L2 path?

## Reference

- [RFC 5302 §2–§3](https://www.rfc-editor.org/rfc/rfc5302.html#section-2) and [§3.2](https://www.rfc-editor.org/rfc/rfc5302.html#section-3.2): Domain-wide prefix distribution (L2→L1 leaking), Up/Down bit semantics, inter-level loop prevention, and the order of preference between Level 1, Level 2 and leaked routes; the trade between scalability and optimal routes (§1.2), why a Level 1 router's nearest-border default lacks metric information (§1.1)
- [RFC 5305 §4](https://www.rfc-editor.org/rfc/rfc5305.html#section-4): Extended IP Reachability TLV 135, its Up/Down and Sub-TLV (S) bits; the loop the Up/Down bit prevents (§4.1)
- [RFC 8667 §2.1.2](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1.2): Prefix-SID propagation across levels
- [FRR IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): attached-bit receive ignore, default-information originate, redistribute sources
- [RFC 7794 §2.1](https://www.rfc-editor.org/rfc/rfc7794.html#section-2.1): IS-IS Prefix Attribute Flags sub-TLV (`readvertisement-flag` on leaked prefixes)
- [Nokia SR Linux 25.7 IS-IS guide](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): the `export-policy` option for L2→L1 route leaking
- Live output from this lab (Dec 2026): with an export policy holding only the Level 2→1 statement and `default-action reject`, `r3` stopped carrying `192.168.1.0/24` into Level 2 and `r4` moved to `r2` at metric 120; `r1`'s route table and traceroute before and after Task 1, Level 1 LSPs captured on `r1:e1-2`, `show isis database detail` on `r4`
