# IPv6 and Multi-Topology IS-IS

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) is a link-state routing protocol that
runs directly on Layer 2 and carries everything it knows in labeled blocks (`isis-primer`). So far
this module routed only Internet Protocol version 4 (IPv4).

**The problem this lesson is about.** When Internet Protocol version 6 (IPv6) arrived, Open Shortest Path First (OSPF) had to be rebuilt as a new protocol, OSPFv3. OSPFv2 was hard-wired to IPv4 packets and fixed Link-State Advertisement (LSA) formats. IS-IS already ran directly on Layer 2 and packed its data into extensible Type-Length-Value (TLV) blocks. Adding IPv6 took just a few new TLVs. Yet the first design hid a dangerous operational trap, and fixing it led to **Multi-Topology IS-IS**.

**Where it came from.** Request for Comments (RFC) 1195 taught IS-IS to carry IPv4 in 1990. OSPF for IPv6 first appeared as RFC 2740 in December 1999, and RFC 5340 has since replaced it. RFC 5308, which added IPv6 to IS-IS, followed in October 2008. Tony Przygienda, Naiming Shen and Nischal Sheth published [RFC 5120](https://www.rfc-editor.org/rfc/rfc5120.html), Multi-Topology IS-IS, in February 2008. The first Part tells why IS-IS needed so little for IPv6.

**Where this lesson fits.** It comes right before the IPv6 series, whose first lab,
`isis-ipv6-multi-topology-single-topology-blackhole`, runs into the trap on purpose. The operations
reading, `isis-reading-operations-security`, follows the series.

## Before you start

This lesson assumes the earlier IS-IS readings and basic IPv6. You should know:

- how neighbors exchange Hellos and flood link-state packets built from TLVs;
- how a router's neighbors (TLV 22) and IPv4 prefixes (TLV 135) become a graph that each router computes paths over;
- what Level 1 and Level 2 are, and what it means to leak a route between them;
- what an IPv6 link-local address is.

## Single-topology IPv6 IS-IS (RFC 5308)

Why did OSPF need a new version for IPv6 when IS-IS didn't? The answer lies in how
Request for Comments (RFC) 1195 taught IS-IS, an ISO protocol, to carry IPv4. It didn't change the
packets' fixed headers: it added new fields with new type codes, and kept the rule that a router
ignores any code it doesn't recognize and passes it on unchanged. So IP addresses only ever lived in
TLVs.

OSPF went the other way. Its packets and basic LSAs carried IPv4 addresses directly, so IPv6 needed
more than new fields. OSPF for IPv6 (RFC 5340) took the addressing out
of the packets and basic LSAs, added new LSA types for IPv6 addresses, and raised the OSPF version
number from 2 to 3: OSPFv3.

For IS-IS, RFC 5308 says it uses the same method as RFC 1195 with minor changes. The
decision that made that possible came from RFC 1195: **new address families go in new TLVs, never in
the fixed headers, so a router that doesn't know them still floods them on**. Routing IPv6 took two
new TLVs and one new protocol identifier, as the table below shows.

```play
show: next
say: >-
  Why did OSPF need a new version for IPv6, when IS-IS didn't? In 1990, RFC 1195 taught IS-IS to carry IPv4 by
  adding new fields with new type codes, and it kept the rule that a router passes on any code it doesn't
  recognize. OSPF went the other way: its packets carried IPv4 addresses directly, so IPv6 needed OSPF version 3.
  For IS-IS, RFC 5308, in 2008, reused the 1990 method. Here r1 floods its LSP, with its IPv6 prefix in a new
  TLV, type 236. r2 runs older software that doesn't know type 236, so it skips that TLV by its length, and
  floods the whole LSP on unchanged. r3 reads the TLV and learns r1's IPv6 prefix: one protocol, one database,
  and no new version.
card: [0, ~, ~, ~, 1, 2, 3]
mark: [(none), ~, ~, ~, "knows TLV 236", ["older software", "skips it, floods it on"], "learns the prefix"]
```

```show
title: A new TLV crosses an older router
text: r1 and r3 route IPv6; r2 runs IS-IS software that predates RFC 5308.
simplifies: One LSP on three routers; Hellos are left out, and r2's own forwarding is the subject of the trap later in this Part.
stage:
  nodes:
    r1: {at: [40, 130], label: knows TLV 236}
    r2: {at: [260, 130], label: older software}
    r3: {at: [480, 130], label: knows TLV 236}
  links: [r1-r2, r2-r3]
tables:
  "r1's IPv6 prefix 2001:db8:1::/64":
    columns: [router, what it does with TLV 236]
    rows:
      - [r2, "-"]
      - [r3, "-"]
simulate:
  - caption: r1 floods its LSP. The fixed header is the same as ever; the IPv6 prefix rides in a new TLV, type 236, next to the IPv4 TLVs.
    send: [{from: r1, to: r2, label: "LSP + TLV 236", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", "IPv6 Reach": "2001:db8:1::/64"}}]
  - caption: r2 doesn't know type 236. It skips that TLV by its length, uses the rest of the LSP, and floods the whole LSP on unchanged.
    send: [{from: r2, to: r3, label: "LSP + TLV 236", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", "IPv6 Reach": "2001:db8:1::/64"}}]
    tables: {"r1's IPv6 prefix 2001:db8:1::/64": {set: [[r2, "skips it, floods it on"]]}}
    ports: {r2:r3: {text: passed on, tone: ok}}
  - caption: r3 reads TLV 236 and learns r1's IPv6 prefix. One protocol, one database, one new TLV, and no new version. Whether r2 can forward IPv6 is another matter, the trap later in this Part.
    tables: {"r1's IPv6 prefix 2001:db8:1::/64": {set: [[r3, learns the prefix]]}}
    ports: {r3:r2: {text: IPv6 learned, tone: ok}}
```

**RFC 5308** added IPv6 to IS-IS with three pieces, carried in Intermediate System Hellos (IIHs) and Link State Protocol Data Units (LSPs):

```play
zoom: next
say: >-
  IS-IS packs its data into Type-Length-Value blocks, called TLVs, so adding IPv6 took just a few new
  ones. RFC 5308 added three. TLV 129, Protocols Supported, gets a new Network Layer Protocol Identifier,
  NLPID hex 8 E for IPv6, next to hex C C for IPv4, in the router's Hellos and LSPs. TLV 232, IPv6
  Interface Address, carries the router's link-local address in its Hellos, so its neighbors can compute
  IPv6 next hops. In LSPs, the same TLV carries the router's global interface addresses instead. TLV 236,
  IPv6 Reachability, advertises the attached IPv6 prefixes, each with a 32-bit metric, an up-down bit and
  an External flag. Next hops are link-local, so a core link needs no global
  IPv6 addresses.
mark: [["129", "232", "236"], ~, ["129", "Protocols Supported (§4)", "Network Layer Protocol Identifier (NLPID) 0x8e (IPv6) next to 0xcc (IPv4), in IIHs and LSPs"], ["232", "IPv6 Interface Address (§3)", "in IIHs, the router's link-local (fe80::...) address, so neighbors can compute IPv6 next hops; in LSPs, its global interface addresses"], ~, ["236", "IPv6 Reachability (§2)", "attached IPv6 prefixes, each with a 32-bit metric, an Up/Down bit and an External flag"], ["232", "in IIHs, the router's link-local (fe80::...) address, so neighbors can compute IPv6 next hops; in LSPs, its global interface addresses"]]
```

| TLV | Name (RFC 5308) | Carries |
|---|---|---|
| **129** | *Protocols Supported* (§4) | Network Layer Protocol Identifier (NLPID) `0x8e` (IPv6) next to `0xcc` (IPv4), in IIHs and LSPs |
| **232** | *IPv6 Interface Address* (§3) | in IIHs, the router's **link-local** (`fe80::...`) address, so neighbors can compute IPv6 next hops; in LSPs, its global interface addresses |
| **236** | *IPv6 Reachability* (§2) | attached IPv6 prefixes, each with a 32-bit metric, an Up/Down bit and an External flag |

In a Hello, TLV 232 may carry only link-local addresses, so each neighbor learns the next-hop address to use ([RFC 5308 §3](https://www.rfc-editor.org/rfc/rfc5308.html#section-3)).

Step through the three new TLVs at work between `r3` and `r4`:

```play
show: next
say: >-
  Here are r3 and r4, both dual-stack, on one link. Watch what r3 learns about the IPv6 side of r4. First,
  r4 sends a Hello whose TLV 129 lists hex 8 E, IPv6, next to hex C C, IPv4, so r3 now knows that r4
  speaks IPv6. The same Hello carries TLV 232, with the link-local address of r4 on this link, and that
  address becomes the IPv6 next hop on r3. So the link needs no global IPv6 addresses at all. Then an LSP
  from r4 carries TLV 236, with the IPv6 prefix of r4 and its metric, so r3 now knows the prefix, too.
  Notice what is still missing: there is no IPv6 version of TLV 22, the neighbor-link TLV. The link graph
  is shared with IPv4.
card: [{still: 0}, ~, 1, 2, ~, 3, ~, ~]
mark: [[r3, r4], ["speaks IPv6", "next hop", "prefix"], ["speaks IPv6", "yes", "TLV 129 in IIH"], ["next hop", "fe80::4", "TLV 232 in IIH"], ["next hop", "fe80::4", "TLV 232 in IIH"], ["prefix", "2001:db8:4::/64", "TLV 236 in LSP"], [m10, m50], ~]
```

```show
title: IPv6 rides in three new TLVs
text: r3 and r4 are both dual-stack. Watch what r3 learns about r4's IPv6 side.
simplifies: Only the r3–r4 link is used; prefixes and addresses are examples.
stage:
  nodes:
    r1: {at: [40, 130], label: dual-stack}
    r2: {at: [260, 30], label: IPv4 only}
    r3: {at: [260, 230], label: dual-stack}
    r4: {at: [480, 130], label: "dual · 2001:db8:4::/64"}
  links: [{r1-r2: m10}, {r2-r4: m10}, {r1-r3: m50}, {r3-r4: m10}]
tables:
  "r3's IPv6 knowledge of r4":
    columns: [item, value, from]
    rows:
      - [speaks IPv6, "-", "-"]
      - [next hop, "-", "-"]
      - [prefix, "-", "-"]
simulate:
  - caption: r4's Hello lists NLPID 0x8e (IPv6) next to 0xcc (IPv4) in TLV 129, so r3 knows r4 speaks IPv6.
    send: [{from: r4, to: r3, label: "IIH: TLV 129 cc 8e", color: "#1c7ed6", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0004", Protocols: "IPv4, IPv6 (0xcc 0x8e)"}}]
    tables: {"r3's IPv6 knowledge of r4": {set: [[speaks IPv6, "yes", "TLV 129 in IIH"]]}}
  - caption: The same Hello carries TLV 232 with r4's link-local address on this link. That becomes r3's IPv6 next hop, so the link needs no global IPv6 addresses at all.
    send: [{from: r4, to: r3, label: "IIH: TLV 232 fe80::4", color: "#1c7ed6", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0004", "IPv6 If Addr": "fe80::4"}}]
    tables: {"r3's IPv6 knowledge of r4": {set: [[next hop, "fe80::4", "TLV 232 in IIH"]]}}
  - caption: r4's LSP carries TLV 236 with its IPv6 prefix and metric. Notice there is still no IPv6 version of TLV 22; the link graph is shared with IPv4.
    send: [{from: r4, to: r3, label: "LSP: TLV 236 2001:db8:4::/64", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r4.00-00", "IPv6 Reach": "2001:db8:4::/64"}}]
    tables: {"r3's IPv6 knowledge of r4": {set: [[prefix, "2001:db8:4::/64", "TLV 236 in LSP"]]}}
```

```quiz
question: "Why does IS-IS use the neighbor's link-local address as the IPv6 next hop?"
choices:
  - text: "Every IPv6 interface has one automatically, so routing works even on links with no global IPv6 address"
    correct: true
    why: "TLV 232 in the Hello carries the link-local address, which needs no configuration, so core links need no global addresses."
  - text: "Because global IPv6 addresses can't be carried in IS-IS"
    why: "LSPs do carry global interface addresses; link-local is just the better choice for next hops."
  - text: "Because IS-IS packets travel inside IPv6"
    why: "IS-IS travels directly in Ethernet frames, never inside IPv4 or IPv6."
```

```play
zoom: next
say: >-
  Here is one TLV 236 prefix entry, field by field. Type is 236, followed by a Length. Then comes the
  Metric, 32 bits, the cost to reach the prefix. Next are three one-bit flags. U, the up-down bit, is set
  when the prefix was leaked down from Level 2 into Level 1. X, External Origin, is set when the prefix
  came from another routing protocol. And S is set when sub-TLVs follow the prefix. Five reserved bits are
  sent as zero. Then comes the Prefix Length, in bits, and just enough prefix bytes to hold it: a /64
  takes 8 bytes, not 16. Last come the optional sub-TLVs, with their own length.
mark: [(none), [Type, Length], Metric, [U, X, S], U, X, S, Reserved, [Prefix Length, Prefix], [Sub-TLVs Length, Sub-TLVs]]
```

```figure
type: header
title: "TLV 236 IPv6 Reachability, one prefix entry"
note: "Layout from RFC 5308 §2."
fields:
  - {name: "Type", bits: 8, value: "236"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow; the prefix entry below can repeat"}
  - {name: "Metric", bits: 32, about: "Cost to reach the prefix"}
  - {name: "Up/Down", short: "U", bits: 1, about: "Set when the prefix was leaked down from Level 2 into Level 1"}
  - {name: "External Origin", short: "X", bits: 1, about: "Set when the prefix came from another routing protocol"}
  - {name: "Sub-TLVs Present", short: "S", bits: 1, about: "Set when sub-TLVs follow the prefix"}
  - {name: "Reserved", bits: 5, value: 0, about: "Unused, sent as zero"}
  - {name: "Prefix Length", bits: 8, about: "Number of bits in the prefix"}
  - {name: "Prefix", bytes: "0-16", about: "Just enough bytes to hold the prefix length"}
  - {name: "Sub-TLVs Length", bits: 8, about: "Present only when Sub-TLVs Present is 1"}
  - {name: "Sub-TLVs", bytes: var, about: "Optional extra attributes of the prefix"}
```

**What a real single-topology Hello carries.** We captured the `r3`–`r4` link in `isis-ipv6-multi-topology-multi-topology-mt2` before its tasks, with `tcpdump -vvv` on `r4`'s `eth2`. `r4` runs FRRouting (FRR). Its point-to-point Hello was 89 bytes (the lab turns Hello padding off) and carried, in this order:

```play
zoom: next
say: >-
  Here is a real single-topology Hello, captured on the r3 to r4 link in the multi-topology lab, before its
  tasks. r4 runs FRRouting, FRR. Its point-to-point Hello was 89 bytes, with Hello padding turned off, and
  it carried six TLVs, in this order. First, TLV 129, with C C and 8 E, IPv4 and IPv6. Then TLV 1, with
  the area. TLV 240 holds the point-to-point adjacency state, Up, with both circuit IDs. TLV 132 holds the
  IPv4 address. TLV 232 holds exactly one address, the link-local one. And TLV 233 holds a global IPv6
  address. That's the IPv6 Global Interface Address from RFC 6119, meant for IPv6 traffic engineering, and
  the capture tool printed it as an unknown TLV. On the other end, r3 runs Nokia Service Router Linux, SR
  Linux. Its Hello, 71 bytes, carried the same TLVs in a different order, with its own link-local address
  in TLV 232, and no TLV 233. Order doesn't matter in IS-IS: a receiver reads TLVs by type.
mark: [["129", "1", "240", "132", "232", "233"], (none), ["129", "1", "240", "132", "232", "233"], ["129", "cc 8e (IPv4 and IPv6)"], ["1", "area 49.0001"], ["240", "point-to-point adjacency state (Up, with both circuit IDs)"], ["132", "IPv4 address 10.0.4.1"], ["232", "exactly one address, its link-local fe80::a8c1:abff:fe0d:be58"], ["233", "2001:db8:0:4::1"], ["233", "2001:db8:0:4::1"], (none), ["232", "233"], ["129", "1", "240", "132", "232", "233"]]
```

| TLV | What `r4`'s Hello carried |
|---|---|
| 129 | `cc 8e` (IPv4 and IPv6) |
| 1 | area `49.0001` |
| 240 | point-to-point adjacency state (`Up`, with both circuit IDs) |
| 132 | IPv4 address `10.0.4.1` |
| 232 | exactly one address, its link-local `fe80::a8c1:abff:fe0d:be58` |
| 233 | `2001:db8:0:4::1` |

TLV 233 is the IPv6 Global Interface Address from RFC 6119 §4.5, meant for IPv6 traffic engineering; the capture tool printed it as "unknown TLV".

`r3` runs Nokia Service Router Linux (SR Linux). Its Hello (71 bytes) carried the same TLVs in a different order, with its own link-local `fe80::18dc:4ff:feff:2` in TLV 232, and no TLV 233.

Order doesn't matter in IS-IS: a receiver reads TLVs by type. In `r4`'s LSP (`show isis database detail r4.00-00`), the IPv6 prefixes appear as `IPv6 Reachability`, FRR's name for TLV 236 entries, next to the IPv4 `Extended IP Reachability` (TLV 135) entries, all hanging off the same two `Extended Reachability` (TLV 22) neighbors.

<details class="deeper"><summary>Going deeper: the RFC 5308 TLVs, bit by bit</summary>

**TLV 236, IPv6 Reachability** (RFC 5308 §2). Each prefix entry is a 32-bit metric, a flags byte, a
prefix-length byte and then only as many prefix bytes as the length needs ((length + 7) ÷ 8, so a
`/64` takes 8 bytes, not 16). The flags byte holds three bits:

- **U** (up/down): 1 once the prefix has been leaked from Level 2 down into Level 1, exactly as the
  Up/Down bit in TLV 135.
- **X** (external): 1 if the prefix was redistributed from another protocol.
- **S** (sub-TLVs present): 1 if a length byte and sub-TLVs follow the prefix.

A prefix with a metric above **0xFE000000** (MAX_V6_PATH_METRIC) is left out of normal SPF; a path
whose total would exceed it is capped there.

**TLV 232, IPv6 Interface Address** (RFC 5308 §3) means two different things depending on where it
appears. In a Hello it MUST carry only the sender's **link-local** addresses, which become the next
hops. In an LSP it MUST carry only **non-link-local** (global or unique-local) addresses, so other
routers know the router's own addresses. That is why `show` output lists `fe80::` next hops for
IS-IS IPv6 routes: the next hop came from the neighbor's Hello, not from its global address.

**NLPID 0x8e in TLV 129** (RFC 5308 §4) is how a router says "I route IPv6". An IPv6-capable router
MUST include it. It is the router-level IPv6 signal single topology offers, and it is what FRR's IPv6 SPF looks at when it prunes routers (`isis-ipv6-multi-topology-single-topology-blackhole`).

**Level preference** (RFC 5308 §5). Before metrics, IPv6 routes are ranked: Level 1 up, then Level 2
up, then Level 2 down, then Level 1 down. A leaked (down) route only wins when there is nothing
better, the same rule RFC 5302 gives IPv4.

</details>

Look closely at what RFC 5308 did *not* add: a separate neighbor-link TLV for IPv6. In **single-topology** mode, IPv4 and IPv6 share **one Shortest Path First (SPF) tree**, calculated purely from **TLV 22 (*Extended IS Reachability*)**.

### The congruent-topology trap (the blackhole)

Sharing one SPF tree works fine if, and only if, every router and every link in the domain runs both IPv4 and IPv6 with identical metrics (**congruent topologies**). RFC 5308 never states this requirement; the Abstract of RFC 5120 lists separate routing for "IPv6 islands within the backbone" among the uses of Multi-Topology.

Now picture a realistic phased IPv6 rollout. In a four-router diamond (`r1–r4`), the cheap north transit router `r2` (metric `10 + 10 = 20`) is still IPv4-only, while the pricier south transit router `r3` (metric `50 + 10 = 60`) is already dual-stack:

```play
zoom: next
say: >-
  Look closely at what RFC 5308 did not add: a separate neighbor-link TLV for IPv6. So in single-topology
  mode, IPv4 and IPv6 share one Shortest Path First tree, an SPF tree, calculated purely from TLV 22. That
  works fine if, and only if, every router and every link runs both IPv4 and IPv6, with identical metrics.
  Those are called congruent topologies. Now picture a phased IPv6 rollout, on a diamond of four
  routers. The cheap north transit router, r2, costs 10 plus 10, which is 20, and it's still IPv4 only.
  The pricier south transit router, r3, costs 50 plus 10, which is 60, and it's already dual-stack.
mark: [(none), ["m10 (IPv4 only)", "m50 (IPv4+IPv6)", "m10 (IPv4+IPv6)"], ["r1 (IPv4+IPv6)", "r2 (IPv4 only)", "r3 (IPv4+IPv6)", "r4 (IPv4+IPv6)"], ~, ["r1 (IPv4+IPv6)", "r2 (IPv4 only)", "r3 (IPv4+IPv6)", "r4 (IPv4+IPv6)"], ["r2 (IPv4 only)", "m10 (IPv4 only)"], ["r3 (IPv4+IPv6)", "m50 (IPv4+IPv6)", "m10 (IPv4+IPv6)"]]
```

```mermaid
flowchart LR
  r1["r1 (IPv4+IPv6)"] -->|"m10 (IPv4 only)"| r2["r2 (IPv4 only)"]
  r2 -->|"m10 (IPv4 only)"| r4["r4 (IPv4+IPv6)"]
  r1 -->|"m50 (IPv4+IPv6)"| r3["r3 (IPv4+IPv6)"]
  r3 -->|"m10 (IPv4+IPv6)"| r4
```

What happens when `r1` runs single-topology SPF?
1. `r1` builds one graph from TLV 22. The shortest path from `r1` to `r4` is `r1 → r2 → r4` (cost `20 < 60`).
2. For IPv4, `r1` installs `r4`'s prefixes via `r2`. Everything works.
3. For IPv6, `r1` looks at the exact same winning branch (`r1 → r2`) and checks for an IPv6 link-local next hop on `r1–r2`. It finds none, because `r2` is IPv4-only. So it **drops `r4`'s IPv6 prefixes completely**, even though a working dual-stack path exists through `r3`.

Worse still, implementations can differ on this edge case. In this series' labs, SR Linux uses the one shared tree as computed, and blackholes the IPv6 route. FRR prunes routers without IPv6 (no NLPID `0x8e`) from its IPv6 SPF. Mix the two and you get an asymmetric blackhole: one direction routes south, and the other drops packets.

Step through the trap on the diamond:

```play
show: One SPF tree, one IPv4-only router
say: >-
  Now step through the trap. The links of r2 have no IPv6, so r2 sends no link-local address on them. First,
  r1 builds one graph from TLV 22. Through r2 the path costs 20, and through r3 it costs 60, so the tree
  goes through r2, for IPv4 and IPv6 alike. IPv4 follows the tree through r2 and arrives, so the IPv4 route
  through r2 is installed. Now IPv6. Will r1 simply send its IPv6 traffic through r3 instead?
card: [{still: 0}, ~, 1, ~, 2, ~, ~]
mark: [(none), [r2, "no IPv6"], r1, ["via r2 (20)"], ["IPv4", "installed"], (none), [r1, r3]]
think: 4
wait: 1
```

```play
show: One SPF tree, one IPv4-only router
say: >-
  No. r1 looks for an IPv6 next hop on the same winning branch, the link to r2, finds none, because r2 is
  IPv4 only, and so it drops the IPv6 prefixes of r4 completely: no route. That happens even though a
  working dual-stack path through r3 sits right there. Worse still, SR Linux and FRR differ on this edge case. SR Linux uses the one
  shared tree as computed, and blackholes the IPv6 route, as r1 does here. FRR instead prunes routers
  without IPv6, the ones that don't list hex 8 E, from its IPv6 SPF. So on r4, which behaves like FRR, the
  IPv6 replies go south, through r3. Mix the two, and you get an asymmetric blackhole: one direction routes
  south, and the other drops packets.
card: [{still: 2}, 3, ~, ~, ~, ~, 4, ~]
mark: [[r1, r2], ["IPv6", "no route!"], r3, (none), [r1, "IPv6", "no route!"], r2, [r4, r3, "IPv6 via r3"], [r4, r3, "IPv6 via r3", "IPv6", "no route!"]]
```

```show
title: One SPF tree, one IPv4-only router
text: r1 runs single-topology SPF; r2 is the cheap path but has no IPv6.
simplifies: SPF shown as its result; the vendor difference is shown as r1 behaving like SR Linux and r4 like FRR.
stage:
  nodes:
    r1: {at: [40, 130], label: dual-stack}
    r2: {at: [260, 30], label: IPv4 only}
    r3: {at: [260, 230], label: dual-stack}
    r4: {at: [480, 130], label: "dual · 2001:db8:4::/64"}
  links: [{r1-r2: m10}, {r2-r4: m10}, {r1-r3: m50}, {r3-r4: m10}]
start:
  ports: {r2:r1: {text: no IPv6, tone: warn}, r2:r4: {text: no IPv6, tone: warn}}
tables:
  "r1's routes to r4":
    columns: [family, path from shared SPF, result]
    rows:
      - [IPv4, "-", "-"]
      - [IPv6, "-", "-"]
simulate:
  - caption: r1 builds one graph from TLV 22. Through r2 costs 20, through r3 costs 60, so the tree goes through r2.
    tables: {"r1's routes to r4": {set: [[IPv4, "via r2 (20)", "-"], [IPv6, "via r2 (20)", "-"]]}}
  - caption: IPv4 follows the tree through r2 and works.
    send: [{path: [r1, r2, r4], label: IPv4 packet, color: "#e8590c"}]
    tables: {"r1's routes to r4": {set: [[IPv4, "via r2 (20)", "installed"]]}}
  - caption: For IPv6, r1 looks for an IPv6 next hop on the same branch, r1–r2. r2 sent no link-local address, so strict single-topology drops r4's IPv6 prefixes, though the dual-stack path through r3 sits right there.
    tables: {"r1's routes to r4": {set: [[IPv6, "via r2 (20)", "no route!"]]}}
    send: [{from: r1, to: r2, label: IPv6 packet, color: "#c92a2a", drop: "no IPv6 route"}]
  - caption: An FRR router instead prunes r2 from its IPv6 SPF, because r2 doesn't list 0x8e. On r4 that gives an IPv6 route through r3, so r4's replies go south while r1's traffic is dropped. One direction works and the other doesn't.
    send: [{path: [r4, r3, r1], label: IPv6 reply, color: "#c2255c"}]
    ports: {r4:r3: {text: IPv6 via r3, tone: ok}}
```

```quiz
question: "In strict single-topology IS-IS, why doesn't r1 simply send its IPv6 traffic through r3?"
choices:
  - text: "There's only one SPF tree, and its best branch to r4 goes through r2"
    correct: true
    why: "IPv6 reuses the IPv4 tree from TLV 22. When that branch has no IPv6 next hop, the route is dropped instead of recomputed."
  - text: "r3 doesn't advertise TLV 236"
    why: "r3 is dual-stack and advertises IPv6 fine. The problem is that SPF never picks r3 for r4's prefixes."
  - text: "The r1–r3 metric of 50 is too high for IPv6"
    why: "Any metric is allowed. In single topology the tree simply has no room for a second, IPv6-only answer."
```

## Multi-Topology IS-IS (RFC 5120)

**RFC 5120** (*M-ISIS: Multi Topology Routing in IS-IS*) solves the blackhole permanently by letting a single IS-IS instance maintain **separate link graphs and run independent SPF calculations**, each tagged with a 12-bit **Multi-Topology ID (MT-ID)**.

**MT-ID 0 (`standard` / IPv4 unicast)** uses classic TLV 22 and TLV 135. Every IPv4 router (`r1`, `r2`, `r3`, `r4`) participates automatically with zero changes needed on legacy IPv4-only routers like `r2`.

**MT-ID 2 (`ipv6-unicast`)** builds an independent IPv6 topology using three new MT-tagged TLVs:
- **TLV 229 (*Multi-Topology*, RFC 5120 §7.1):** carried in IIHs and LSP fragment 0, announcing which MT-IDs this router supports on each link (`MT 0`, `MT 2`).
- **TLV 222 (*MT Intermediate Systems*, RFC 5120 §7.2):** carries neighbor links and **separate 24-bit metrics** tagged with `MT-ID 2`. A router advertises a neighbor in TLV 222 only if *both* ends announced `MT-ID 2` in their Hellos' TLV 229.
- **TLV 237 (*MT IPv6 Reachability*, RFC 5120 §7.4):** replaces TLV 236, binding IPv6 prefixes explicitly to `MT-ID 2`.

```play
zoom: next
say: >-
  RFC 5120, Multi-Topology IS-IS, solves the blackhole for good. A single IS-IS instance keeps separate
  link graphs, and runs an independent SPF calculation for each one, tagged with a 12-bit Multi-Topology
  ID, an MT-ID. MT-ID 0 is the standard topology, IPv4 unicast, and MT-ID 2 is IPv6 unicast. Here is what
  changes for IPv6. Instead of NLPID hex 8 E in TLV 129, a router announces which MT-IDs it supports on
  each link, in TLV 229, Multi-Topology, carried in its Hellos and in LSP fragment 0. Instead of the shared
  TLV 22, its MT-ID 2 neighbor links go into TLV 222, MT Intermediate Systems, with separate 24-bit
  metrics. A router lists a neighbor there only if both ends announced MT-ID 2 in their Hellos. Instead of
  TLV 236, its IPv6 prefixes go into TLV 237, MT IPv6 Reachability, bound explicitly to MT-ID 2. The IPv6
  next hop still comes from TLV 232, the link-local address in the Hello. And instead of one shared SPF
  tree, there are two separate ones.
mark: [(none), ["SPF trees", "2 separate SPFs (MT 0 and MT 2)"], ["2 separate SPFs (MT 0 and MT 2)", "TLV 229 (MT-ID 0, MT-ID 2)"], (none), ["Capability advertisement", "TLV 129 (NLPID 0x8e)", "TLV 229 (MT-ID 0, MT-ID 2)"], ["Neighbor graph & link cost", "Shared TLV 22", "Independent TLV 222 (MT-ISN)"], ["Neighbor graph & link cost", "Independent TLV 222 (MT-ISN)"], ["IPv6 prefix advertisement", "TLV 236", "Independent TLV 237 (MT IPv6 Reachability)"], ["IPv6 next-hop address", "TLV 232 (link-local in IIH)"], ["SPF trees", "1 shared SPF", "2 separate SPFs (MT 0 and MT 2)"]]
```

| Function | Single-Topology (RFC 5308) | Multi-Topology MT-ID 2 (RFC 5120) |
|---|---|---|
| **Capability advertisement** | TLV 129 (NLPID `0x8e`) | TLV 229 (`MT-ID 0`, `MT-ID 2`) |
| **Neighbor graph & link cost** | Shared TLV 22 | Independent **TLV 222** (`MT-ISN`) |
| **IPv6 prefix advertisement** | TLV 236 | Independent **TLV 237** (`MT IPv6 Reachability`) |
| **IPv6 next-hop address** | TLV 232 (link-local in IIH) | TLV 232 (link-local in IIH) |
| **SPF trees** | 1 shared SPF | 2 separate SPFs (MT 0 and MT 2) |

```play
zoom: next
say: >-
  Here is one TLV 222 neighbor entry. After the Type, 222, and the Length, come 4 reserved bits. Then the
  12-bit MT-ID field, 2 here, says which topology these metrics belong to. Next comes the
  Neighbor System ID, 48 bits, the router at the far end of the link. The Pseudonode ID is 0 for a
  router, and non-zero when the neighbor is a LAN pseudonode. The Default Metric takes 24 bits: the cost of
  the link in this topology, outbound from the advertising router. Last come the optional sub-TLVs, with
  their length.
mark: [(none), [Type, Length, Reserved], MT ID, Neighbor System ID, Pseudonode ID, Default Metric, [Sub-TLVs Length, Sub-TLVs]]
```

```figure
type: header
title: "TLV 222 MT Intermediate Systems, one neighbor entry"
note: "Layout from RFC 5120 §7.2."
fields:
  - {name: "Type", bits: 8, value: "222"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow; the neighbor entry below can repeat"}
  - {name: "Reserved", bits: 4, value: 0, about: "Unused, sent as zero"}
  - {name: "MT ID", short: "MT-ID", bits: 12, value: 2, highlight: true, about: "Multi-Topology ID: which topology these metrics belong to"}
  - {name: "Neighbor System ID", bits: 48, about: "The router at the far end of the link"}
  - {name: "Pseudonode ID", bits: 8, about: "0 for a router, non-zero when the neighbor is a LAN pseudonode"}
  - {name: "Default Metric", bits: 24, about: "Cost of the link in this topology, outbound from the advertising router"}
  - {name: "Sub-TLVs Length", bits: 8, about: "Bytes of sub-TLVs that follow"}
  - {name: "Sub-TLVs", bytes: "0-244", about: "Optional extra attributes of this neighbor"}
```

**What the authors kept simple.** The authors of RFC 5120 gave the new topologies' prefixes a TLV of their own rather than a sub-TLV, so the encoding is less confusing when one prefix sits in several topologies, and SPF for each topology is faster. They also left out partition repair per topology, to prevent unnecessary complexity ([RFC 5120 §4–§5](https://www.rfc-editor.org/rfc/rfc5120.html#section-4)).

Back in our diamond, once `r1`, `r3`, and `r4` enable MT-ID 2:
- **MT-ID 0 SPF** sees all four routers (`r1–r2–r4` cost `20` vs `r1–r3–r4` cost `60`) and keeps IPv4 on the cheap north path via `r2`.
- **MT-ID 2 SPF** sees only TLV 222 edges (`r1–r3–r4`). `r2` never advertises TLV 229 for MT-ID 2, so `r2` does not even exist in the IPv6 graph. IPv6 routes cleanly across `r3` with zero blackholes.

Step through the same diamond with Multi-Topology turned on in `r1`, `r3` and `r4`:

```play
show: next
say: >-
  Back in the diamond, r1, r3 and r4 enable MT-ID 2. r2 is left untouched: every IPv4 router joins MT-ID 0
  automatically, with no change needed on a legacy IPv4-only router like r2. First, r1 and r3 list MT-ID 0
  and MT-ID 2 in TLV 229 of their Hellos, so the link between them runs both topologies: MT 0 plus 2. The
  Hellos from r2 have no TLV 229, so on the link from r1 to r2 only the standard topology runs: MT 0 only.
  Next, each router lists its MT-ID 2 neighbors in TLV 222, only where both ends announced MT-ID 2, and
  its IPv6 prefixes in TLV 237. r2 appears in no TLV 222 at all. Now r1 runs two SPFs. MT-ID 0 sees all
  four routers, so IPv4 stays on the cheap north path, through r2, at a cost of 20. MT-ID 2 sees only r1,
  r3 and r4, so IPv6 goes through r3, the only IPv6 path, at a cost of 60. r2 doesn't even exist in the
  IPv6 graph, so there is no blackhole.
card: [{still: 0}, ~, 1, ~, 2, ~, ~, 3, 4, ~]
mark: [[r1, r3, r4], r2, [r1, r3, "MT 0 + 2"], [r2, "MT 0 only"], [r4, r3], r2, ["MT-ID 0 (IPv4)", "MT-ID 2 (IPv6)"], ["MT-ID 0 (IPv4)", "r1 r2 r3 r4", "via r2 (20)"], ["MT-ID 2 (IPv6)", "r1 r3 r4", "via r3 (60)"], [r2, "MT-ID 2 (IPv6)", "r1 r3 r4", "via r3 (60)"]]
```

```show
title: Two topologies, two SPF trees
text: r1, r3 and r4 announce MT-ID 0 and MT-ID 2; r2 is untouched and announces nothing new.
simplifies: TLVs drawn once per link; both SPF runs shown as their results.
stage:
  nodes:
    r1: {at: [40, 130], label: dual-stack}
    r2: {at: [260, 30], label: IPv4 only}
    r3: {at: [260, 230], label: dual-stack}
    r4: {at: [480, 130], label: "dual · 2001:db8:4::/64"}
  links: [{r1-r2: m10}, {r2-r4: m10}, {r1-r3: m50}, {r3-r4: m10}]
tables:
  "r1's SPF trees":
    columns: [topology, graph, path to r4]
    rows:
      - [MT-ID 0 (IPv4), "-", "-"]
      - [MT-ID 2 (IPv6), "-", "-"]
simulate:
  - caption: r1 and r3 list MT-ID 0 and MT-ID 2 in TLV 229 of their Hellos. r2's Hellos have no TLV 229, so on r1–r2 only the standard topology runs.
    send:
      - {from: r3, to: r1, label: "IIH: TLV 229 MT 0, 2", color: "#1c7ed6", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0003", "Multi-Topology": "MT 0 IPv4, MT 2 IPv6"}}
      - {from: r2, to: r1, at: 1.2, label: "IIH: no TLV 229", color: "#1c7ed6", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0002", "Multi-Topology": "none (MT 0 only)"}}
    ports: {r1:r3: {text: "MT 0 + 2", tone: ok}, r1:r2: {text: MT 0 only, tone: info}}
  - caption: Each router lists MT-ID 2 neighbors in TLV 222, only where both ends announced MT-ID 2, and its IPv6 prefixes in TLV 237. r2 appears in no TLV 222 at all.
    send: [{from: r4, to: r3, label: "LSP: TLV 222 r3, TLV 237", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r4.00-00", TLVs: "TLV 222 r3, TLV 237"}}]
  - caption: r1 runs two SPFs. MT-ID 0 sees all four routers and keeps IPv4 on the cheap path through r2.
    tables: {"r1's SPF trees": {set: [[MT-ID 0 (IPv4), "r1 r2 r3 r4", "via r2 (20)"]]}}
    send: [{path: [r1, r2, r4], label: IPv4 packet, color: "#e8590c"}]
  - caption: MT-ID 2 sees only r1, r3 and r4, so IPv6 goes through r3, the only IPv6 path, and arrives.
    tables: {"r1's SPF trees": {set: [[MT-ID 2 (IPv6), "r1 r3 r4", "via r3 (60)"]]}}
    send: [{path: [r1, r3, r4], label: IPv6 packet, color: "#2b8a3e"}]
```

```quiz
question: "With Multi-Topology on, why is r2 missing from r1's IPv6 SPF?"
choices:
  - text: "r2 never announces MT-ID 2 in TLV 229, so no router lists it as an MT-ID 2 neighbor in TLV 222"
    correct: true
    why: "The MT-ID 2 graph is built only from TLV 222 edges, and an edge exists only where both ends announced MT-ID 2."
  - text: "r1 filters r2 out because its IPv4 metric is lower"
    why: "Metrics don't remove routers. r2 is absent because it never joined topology 2."
  - text: "r2 had to be configured to leave the IPv6 topology"
    why: "Nothing changes on r2. Legacy IPv4-only routers stay out of MT-ID 2 by simply not announcing it."
```

```mermaid
flowchart LR
  subgraph MT0["MT-ID 0 (IPv4 SPF)"]
    a1["r1"] -->|"m10"| a2["r2"] -->|"m10"| a4["r4"]
    a1 -.->|"m50"| a3["r3"] -.->|"m10"| a4
  end
  subgraph MT2["MT-ID 2 (IPv6 SPF)"]
    b1["r1"] -->|"m50"| b3["r3"] -->|"m10"| b4["r4"]
  end
```

**Watching the switch on the wire.** In the same lab we enabled Multi-Topology on SR Linux `r1`, then `r3`, then FRR `r4`, capturing on `r3`–`r4` the whole time. Every router that switched began each Hello, and its LSP fragment 0, with TLV 229 of length 4. That is two 2-byte entries, with flags clear:

```play
zoom: next
say: >-
  Here is that switch on the wire. In the same lab, we enabled Multi-Topology on SR Linux r1, then on r3,
  then on FRR r4, capturing on the r3 to r4 link the whole time. Every router that switched began each
  Hello, and its LSP fragment 0, with TLV 229, of length 4. That's two 2-byte entries, with flags clear:
  the IPv4 unicast topology, MT-ID 0, and the IPv6 unicast topology, MT-ID 2. Both implementations list
  MT-ID 0 explicitly, as RFC 5120 requires of any router that sends TLV 229 at all.
mark: [(none), ["IPv4 unicast Topology", "0x000", "clear", "IPv6 unicast Topology", "0x002"], ["IPv4 unicast Topology", "0x000", "IPv6 unicast Topology", "0x002"], ["IPv4 unicast Topology", "0x000", "clear", "IPv6 unicast Topology", "0x002"], ["IPv4 unicast Topology", "0x000"]]
```

| TLV 229 entry | MT-ID | Flags |
|---|---|---|
| `IPv4 unicast Topology` | `0x000` | clear |
| `IPv6 unicast Topology` | `0x002` | clear |

Both implementations list MT-ID 0 explicitly, as RFC 5120 §7.1 requires of any router that sends TLV 229 at all. The LSPs then show the both-ends rule at work:

```play
zoom: next
say: >-
  The LSPs then show the both-ends rule at work. Right after r1 switched, its LSP still listed r3, at 50,
  and r2, at 10, in TLV 22, but no TLV 222 neighbors yet, because the Hellos from r3 didn't list MT-ID 2.
  Its IPv6 prefixes were already in TLV 237, as in every switched router's LSP. A second later, r3 had switched, and listed r1, at 50, in TLV
  222, but only r1, because r4 hadn't switched yet. After r4 switched, its TLV 222 listed r3, at 10, but
  never r2, which never announces MT-ID 2. And r4 had no TLV 236 left. FRR switched r4 cleanly from TLV
  236 to TLV 237, with no transition period. That's why the order you migrate routers in matters.
mark: [(none), ["r1 (0x00000005), right after r1 switched", "r3 (50), r2 (10)", "none yet: r3's Hellos didn't list MT-ID 2"], ["r1 (0x00000005), right after r1 switched", "TLV 237", "TLV 237, no TLV 236 left"], ["r3 (0x00000006), a second later", "r1 (50), r4 (10)", "r1 (50) only: r4 hadn't switched"], ["r4 (0x00000005), after r4 switched", "r2 (10), r3 (10)", "r3 (10) only: r2 never announces MT-ID 2"], ["r4 (0x00000005), after r4 switched", "TLV 237, no TLV 236 left"], ~, (none)]
```

| LSP (sequence) | TLV 22 neighbors | TLV 222 (MT-ID 2) neighbors | IPv6 prefixes in |
|---|---|---|---|
| `r1` (`0x00000005`), right after `r1` switched | `r3` (50), `r2` (10) | none yet: `r3`'s Hellos didn't list MT-ID 2 | TLV 237 |
| `r3` (`0x00000006`), a second later | `r1` (50), `r4` (10) | `r1` (50) only: `r4` hadn't switched | TLV 237 |
| `r4` (`0x00000005`), after `r4` switched | `r2` (10), `r3` (10) | `r3` (10) only: `r2` never announces MT-ID 2 | TLV 237, no TLV 236 left |

Each TLV 222 here is 13 bytes: the 2-byte MT-ID field plus one 11-byte neighbor entry (7-byte neighbor ID, 3-byte metric, 1-byte sub-TLV length), exactly the layout above. `r4`'s LSP grew from 181 to 204 bytes. FRR switched `r4` cleanly from TLV 236 to TLV 237 with no transition period, which is why the order you migrate routers in matters (see the migration hazards below).

<details class="deeper"><summary>Going deeper: how RFC 5120 forms adjacencies and where the per-topology flags live</summary>

**Adjacencies.** On a point-to-point link (RFC 5120 §2.1), each router lists the MT-IDs it runs on
that interface in TLV 229 in its Hello. The adjacency forms as usual, but a neighbor goes into a
topology's TLV 222 only if *both* Hellos listed that MT-ID; routers SHOULD NOT form an adjacency at
all if they share no topology.

On a broadcast Local Area Network (LAN, §2.2) the rule is different: routers always form
the adjacency, even with no topology in common, so every router agrees on the same Designated Intermediate System (DIS). Topology
membership then only decides what goes into each router's LSP.

**No TLV 229 means MT 0 only.** A router that sends no TLV 229 is treated as running the standard
topology alone (§7.1). That is what keeps old IPv4-only routers like `r2` working unchanged.

**The MT-ID field** is 12 bits inside a 2-byte field. RFC 5120 §7.5 reserves the first few values:

| MT-ID | Topology |
|---|---|
| 0 | standard (IPv4 unicast) |
| 1 | IPv4 in-band management |
| 2 | IPv6 unicast |
| 3 | IPv4 multicast |
| 4 | IPv6 multicast |
| 5 | IPv6 in-band management |

**Per-topology Overload and Attached.** The Overload and Attached (ATT) bits in the LSP header describe MT 0
only (§4). Each other topology gets its own **O** (overload) and **A** (attached) bits next to its
MT-ID in TLV 229, valid only in LSP fragment 0. So a router can be overloaded for IPv6 but not for
IPv4, and a Level 1 router computes its IPv6 default from borders whose MT-2 A bit is set. Partition
repair is not supported per topology.

**Cost.** Each topology is a full SPF of its own, with its own trigger and its own count. FRR
shows them side by side in `show isis summary`: after `r4` switched in the lab, its `IPv4 route
computation` had run 13 times and its `IPv6 route computation` 11 times. How long each run takes depends on the
size of the topology and the processor. Each new topology also adds its own TLV 222 and TLV 237
entries to every LSP.

</details>

## Independent metrics and migration hazards

TLV 222 carries its own 24-bit metric, independent of TLV 22. So platforms that support per-topology metrics (such as SR Linux) let you give IPv4 and IPv6 different costs on the very same cable. For example, keep `r1–r3` at metric `50` for IPv4 (MT 0), and lower it to `10` for IPv6 (MT 2).

**What goes wrong:**
- **TLV 236 vs TLV 237 incompatibility:** A router running strict single-topology reads only TLV 236; a router running strict MT-ID 2 reads only TLV 237. Flip half a network to MT-ID 2 and IPv6 between the two halves is lost.
  - Some implementations offer a **transition mode**, which is not part of RFC 5120 (Cisco calls it `multi-topology transition`; [Cisco Internetwork Operating System (IOS) Extended Edition (XE) 17 guide](https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_ip6-route-mult-isis-xe.html)). Routers advertise *both* TLV 236 and TLV 237 while every node is migrated, then turn single-topology off once every router speaks MT-ID 2.
- **Incongruent security paths:** When IPv4 crosses `r2` and IPv6 crosses `r3`, a firewall or monitoring tap sitting only on `r2` never sees IPv6 traffic. Always check both `traceroute` and `traceroute -6` in dual-stack networks.

Step through an independent metric, then a half-done migration and the transition mode that bridges it:

```play
show: Per-topology metrics and a careful migration
say: >-
  TLV 222 carries its own 24-bit metric, independent of TLV 22. So platforms that support per-topology
  metrics, such as SR Linux, let you give IPv4 and IPv6 different costs on the very same cable. For
  example, the link from r1 to r3 can stay at metric 50 for IPv4, in TLV 22, while it's 10 for IPv6, in
  TLV 222: each SPF uses its own number. Now, what goes wrong? A router running strict single-topology
  reads only TLV 236, and a router running strict MT-ID 2 reads only TLV 237. Here r1 is already strict
  Multi-Topology, while r3 is still strict single-topology, so the TLV 236 that r3 advertises is dropped at
  r1. And r1 advertises in TLV 237, which r3 doesn't read either. Flip half a network
  to MT-ID 2 like this, and IPv6 between the two halves is lost. So how do you migrate without that gap?
card: [{still: 0}, ~, 1, ~, ~, 2, 3, ~, ~]
mark: [[r1, r3, m50], [r1, r3], [r1, r3, "v4 50 · v6 10"], (none), [r1, r3], [r1, r3, strict MT], [r1, r3, strict single], [r1, r3, strict MT, strict single], (none)]
think: 4
wait: 1
```

```play
show: Per-topology metrics and a careful migration
say: >-
  Cisco IOS XE offers a transition mode, which is not part of RFC 5120. Cisco calls it
  multi-topology transition. Routers advertise both TLV 236 and TLV 237 while every node is migrated, so
  each side finds what it reads: transition. Once every router speaks MT-ID 2, single-topology is turned
  off.
card: [{still: 3}, ~, 4, ~]
mark: [(none), (none), [r1, r3, transition], [r1, r3, transition]]
```

```show
title: Per-topology metrics and a careful migration
text: First r1–r3 gets a different IPv6 metric; then r1 moves to MT-ID 2 before r3 does.
simplifies: Two separate stories on the same diamond; only the r1–r3 link is followed in the second.
stage:
  nodes:
    r1: {at: [40, 130], label: dual-stack}
    r2: {at: [260, 30], label: IPv4 only}
    r3: {at: [260, 230], label: dual-stack}
    r4: {at: [480, 130], label: "dual · 2001:db8:4::/64"}
  links: [{r1-r2: m10}, {r2-r4: m10}, {r1-r3: m50}, {r3-r4: m10}]
simulate:
  - caption: TLV 222 has its own metric. r1–r3 can stay 50 for IPv4 in TLV 22 while being 10 for IPv6 in TLV 222; each SPF uses its own number.
    ports: {r1:r3: {text: "v4 50 · v6 10", tone: info}}
  - caption: Now a migration. r1 is strict Multi-Topology and r3 still strict single-topology. r3 advertises its IPv6 prefixes in TLV 236, which r1 no longer reads.
    send: [{from: r3, to: r1, label: "LSP: TLV 236 only", color: "#c92a2a", drop: "r1 reads TLV 237", pdu: {proto: "IS-IS LSP", "LSP ID": "r3.00-00", TLVs: "TLV 236 only"}}]
    ports: {r1:r3: {text: strict MT, tone: warn}}
  - caption: r1 advertises in TLV 237, which r3 doesn't read either. IPv6 between the two halves is lost.
    send: [{from: r1, to: r3, label: "LSP: TLV 237 only", color: "#c92a2a", drop: "r3 reads TLV 236", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", TLVs: "TLV 237 only"}}]
    ports: {r3:r1: {text: strict single, tone: warn}}
  - caption: In transition mode, routers advertise both TLV 236 and TLV 237 while the network is migrated, so each side finds what it reads. Once every router speaks MT-ID 2, single-topology is turned off.
    send:
      - {from: r1, to: r3, label: "LSP: TLV 236 + 237", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", "IPv6 TLVs": "236 and 237"}}
      - {from: r3, to: r1, at: 1.8, label: "LSP: TLV 236 + 237", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r3.00-00", "IPv6 TLVs": "236 and 237"}}
    ports: {r1:r3: {text: transition, tone: ok}, r3:r1: {text: transition, tone: ok}}
```

```quiz
question: "Half your routers are strict Multi-Topology and half strict single-topology. What happens to IPv6 between the halves?"
choices:
  - text: "It breaks: one half reads only TLV 237, the other only TLV 236"
    correct: true
    why: "Each side advertises IPv6 prefixes in a TLV the other ignores. Transition mode, advertising both, avoids the gap."
  - text: "Nothing: IS-IS negotiates the mode per adjacency"
    why: "There's no such negotiation for prefixes. Each router reads the TLVs its own mode uses."
  - text: "IPv4 breaks as well"
    why: "IPv4 keeps using TLV 22 and 135 (MT-ID 0) in both modes, so it is unaffected."
```

The second hazard, incongruent security paths, on the same diamond:

```play
zoom: next
say: >-
  The second hazard is incongruent security paths. When IPv4 crosses r2 and IPv6 crosses r3, a firewall or
  monitoring tap sitting only on r2 never sees IPv6 traffic. So in dual-stack networks, always check both
  traceroute and its IPv6 form, traceroute dash 6.
mark: [[IPv4, IPv6], [IPv4, IPv6, "r2, with a firewall or tap: never sees IPv6", r3], [IPv4, IPv6]]
```

```mermaid
flowchart LR
  r1["r1"] -->|"IPv4"| r2["r2, with a firewall or tap: never sees IPv6"] -->|"IPv4"| r4["r4"]
  r1 -->|"IPv6"| r3["r3"] -->|"IPv6"| r4
```

## Summary

- IS-IS gained IPv6 through new TLVs and one new protocol identifier. Older routers skip those TLVs but still flood them on.
- TLV 232 in a Hello carries the sender's link-local address, which becomes the neighbor's IPv6 next hop.
- In single topology, IPv4 and IPv6 share one SPF tree built from TLV 22. That works only if every router and link runs both.
- If the shared tree's best path crosses an IPv4-only router, strict single topology drops the IPv6 route, even when another path could carry it.
- Multi-Topology gives IPv6 its own graph, MT-ID 2, with its own neighbors, metrics and SPF run. IPv4-only routers need no change.
- A neighbor enters the MT-ID 2 graph only when both ends of the link announce MT-ID 2.
- Strict single-topology and strict Multi-Topology routers can't read each other's IPv6 prefixes. Cisco documents a transition mode that advertises both forms.
- IPv4 and IPv6 can take different paths, so test both and make sure that firewalls and monitoring see both.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Single topology | One link graph and one SPF tree shared by IPv4 and IPv6 | Single-topology IPv6 IS-IS (RFC 5308) |
| Protocols Supported (TLV 129) | The list of network protocols a router supports, such as IPv4 and IPv6 | Single-topology IPv6 IS-IS (RFC 5308) |
| IPv6 Interface Address (TLV 232) | Link-local addresses in Hellos, global interface addresses in LSPs | Single-topology IPv6 IS-IS (RFC 5308) |
| IPv6 Reachability (TLV 236) | The IPv6 prefixes a router reaches, each with a 32-bit metric | Single-topology IPv6 IS-IS (RFC 5308) |
| Congruent topologies | IPv4 and IPv6 running on every router and link, with identical metrics | The congruent-topology trap (the blackhole) |
| Blackhole | The loss of IPv6 traffic when the shared path has no IPv6 next hop | The congruent-topology trap (the blackhole) |
| Multi-Topology ID (MT-ID) | The 12-bit number that tags each separate topology; 0 is IPv4 unicast and 2 is IPv6 unicast | Multi-Topology IS-IS (RFC 5120) |
| Multi-Topology (TLV 229) | The field that announces which topologies a router supports | Multi-Topology IS-IS (RFC 5120) |
| MT Intermediate Systems (TLV 222) | The neighbors and metrics that belong to one topology | Multi-Topology IS-IS (RFC 5120) |
| MT IPv6 Reachability (TLV 237) | IPv6 prefixes tied to one topology | Multi-Topology IS-IS (RFC 5120) |
| Transition mode | A vendor feature that advertises TLV 236 and TLV 237 together during a migration | Independent metrics and migration hazards |

## Check your understanding

1. In single-topology IPv6 IS-IS (RFC 5308), `r1` has two paths to `r4`: `r1–r2–r4` (metric `20`, `r2` is IPv4-only) and `r1–r3–r4` (metric `60`, `r3` is dual-stack). Why does strict RFC 5308 blackhole IPv6 at `r1`?

   <details class="deeper"><summary>Answer</summary>

   Single-topology runs one SPF over TLV 22. Because `r1–r2–r4` has the lowest TLV 22 cost (`20 < 60`), `r1` selects `r2` as its path to `r4`, finds no IPv6 next hop on `r1–r2`, and drops `r4`'s IPv6 prefixes instead of falling back to `r3`.

   </details>

2. Under RFC 5120 Multi-Topology IS-IS, which three TLVs carry MT-ID 2 capability, neighbor links, and IPv6 prefixes?

   <details class="deeper"><summary>Answer</summary>

   TLV 229 (*Multi-Topology*) announces MT-ID 2 capability in Hellos and LSPs, TLV 222 (*MT Intermediate Systems*) carries MT-ID 2 neighbor links and metrics, and TLV 237 (*MT IPv6 Reachability*) carries MT-ID 2 IPv6 prefixes.

   </details>

3. Why does IS-IS install a neighbor's link-local address (`fe80::...`) from TLV 232 as the IPv6 next hop instead of a global `/127` address?

   <details class="deeper"><summary>Answer</summary>

   Every IPv6 interface must have a link-local address ([RFC 4291 §2.1](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.1)), and RFC 5308 §3 uses link-local addresses in IIH TLV 232 for next-hop resolution. This keeps routing working even on transit links that have no global addresses ([RFC 7404 §2.1](https://www.rfc-editor.org/rfc/rfc7404.html#section-2.1)).

   </details>

4. What happens if `r1` switches to strict Multi-Topology (MT-ID 2) while `r3` is still running strict single-topology (RFC 5308)?

   <details class="deeper"><summary>Answer</summary>

   IPv6 routing breaks between them: `r1` advertises IPv6 prefixes in TLV 237 and looks for TLV 229/222 neighbors, while `r3` only advertises TLV 236 and has no TLV 229. A vendor transition mode, advertising both TLVs, bridges this gap during live migrations.

   </details>

## Where you'll see this

- `isis-ipv6-multi-topology-single-topology-blackhole`: reproducing the RFC 5308 blackhole on SR Linux and observing FRR's pruning difference.
- `isis-ipv6-multi-topology-multi-topology-mt2`: migrating to RFC 5120 MT-ID 2 (TLVs 229, 222, 237) so IPv4 crosses `r2` while IPv6 crosses `r3`.
- `isis-ipv6-multi-topology-independent-ipv6-metrics`: tuning TLV 222 IPv6 metric independently of TLV 22 IPv4 metric on SR Linux.

## Reference

- Ross Callon, ["Use of OSI IS-IS for Routing in TCP/IP and Dual Environments"](https://www.rfc-editor.org/rfc/rfc1195.html), RFC 1195, December 1990: IP carried in new fields; unrecognized codes are ignored and passed on unchanged (§3.1, §5.1)
- R. Coltun, D. Ferguson and J. Moy, ["OSPF for IPv6"](https://datatracker.ietf.org/doc/rfc2740/), RFC 2740, December 1999: the first OSPF for IPv6, obsoleted by RFC 5340
- R. Coltun, D. Ferguson, J. Moy and A. Lindem (editor), ["OSPF for IPv6"](https://www.rfc-editor.org/rfc/rfc5340.html), RFC 5340, July 2008: addressing removed from packets and basic LSAs, new LSAs for IPv6 addresses, version number raised from 2 to 3 (Abstract, §2.2, §2.7, §2.8)
- Christian Hopps, ["Routing IPv6 with IS-IS"](https://www.rfc-editor.org/rfc/rfc5308.html), RFC 5308, October 2008: the same method as RFC 1195 with minor changes; two new TLVs and NLPID 0x8E (Abstract, §1)
- [RFC 5120 Abstract, §2.1, §2.2, §4, §7.1, §7.2, §7.4, §7.5](https://www.rfc-editor.org/rfc/rfc5120.html): M-ISIS: Multi Topology Routing in IS-IS; why prefixes get their own TLV, and why there is no partition repair per topology (§4–§5)
- [RFC 4291 §2.1](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.1): every IPv6 interface must have a link-local address
- [RFC 7404 §2.1](https://www.rfc-editor.org/rfc/rfc7404.html#section-2.1): routing protocols, IS-IS included, can run with only link-local addresses on the links between routers
- [RFC 5302](https://www.rfc-editor.org/rfc/rfc5302.html): Domain-Wide Prefix Distribution with Two-Level IS-IS
- [RFC 5308 §2, §3, §4, §5](https://www.rfc-editor.org/rfc/rfc5308.html): Routing IPv6 with IS-IS
- [Cisco IOS Extended Edition 17 IP Routing Configuration Guide, IPv6 Routing: IS-IS Multitopology Support for IPv6](https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_ip6-route-mult-isis-xe.html): the transition keyword advertises both TLV types; without it, single-topology and multitopology routers cannot exchange IPv6
- [RFC 6119 §4.5](https://www.rfc-editor.org/rfc/rfc6119.html#section-4.5): TLV 233, IPv6 Global Interface Address, carried in Hellos for IPv6 traffic engineering
- Live output from `isis-ipv6-multi-topology-multi-topology-mt2` (SR Linux 25.10.1, FRR 10.4.1): IS-IS captures on `r4` `eth2` before and while Multi-Topology was enabled on `r1`, `r3` and `r4`; `show isis database detail` and `show isis summary` on `r4`
- [FRR isisd documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR IS-IS commands
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): SR Linux IS-IS configuration and defaults
