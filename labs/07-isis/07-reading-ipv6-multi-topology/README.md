# IPv6 and Multi-Topology IS-IS

When Internet Protocol version 6 (IPv6) arrived, Open Shortest Path First (OSPF) had to be rebuilt as a new protocol (OSPFv3) because OSPFv2 was hard-wired to Internet Protocol version 4 (IPv4) packets and fixed Link-State Advertisement (LSA) formats. Intermediate System to Intermediate System (IS-IS) already ran directly on Layer 2 and packed data into extensible Type-Length-Value (TLV) blocks. Adding IPv6 took just a few new TLVs — yet the first design hid a dangerous operational trap that led to **Multi-Topology IS-IS**.

## Single-topology IPv6 IS-IS (RFC 5308)

**Request for Comments (RFC) 5308** added IPv6 to IS-IS with three pieces:
- **TLV 129 (*Protocols Supported*, RFC 5308 §4):** routers add Network Layer Protocol Identifier (NLPID) `0x8e` (IPv6) alongside `0xcc` (IPv4) in their Intermediate System Hellos (IIHs) and Link State Protocol Data Units (LSPs).
- **TLV 232 (*IPv6 Interface Address*, RFC 5308 §3):** carried inside IIHs with the router's **link-local** (`fe80::...`) address so neighbors can compute IPv6 next hops, and inside LSPs with global interface addresses. Using link-local next hops means IS-IS can route IPv6 cleanly even on unnumbered core links.
- **TLV 236 (*IPv6 Reachability*, RFC 5308 §2):** advertises attached IPv6 prefixes with a 32-bit metric, an Up/Down bit, and an External flag.

Step through the three new TLVs at work between `r3` and `r4`:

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
    why: "TLV 232 in the Hello carries the link-local address, which needs no configuration, so core links can stay unnumbered."
  - text: "Because global IPv6 addresses can't be carried in IS-IS"
    why: "LSPs do carry global interface addresses; link-local is just the better choice for next hops."
  - text: "Because IS-IS packets travel inside IPv6"
    why: "IS-IS travels directly in Ethernet frames, never inside IPv4 or IPv6."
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

**What a real single-topology Hello carries.** We captured the `r3`–`r4` link in `isis-ipv6-multi-topology-multi-topology-mt2` before its tasks, with `tcpdump -vvv` on `r4`'s `eth2`. FRR `r4`'s point-to-point Hello (89 bytes; the lab turns Hello padding off) carried, in this order: TLV 129 with `cc 8e` (IPv4 and IPv6), TLV 1 with area `49.0001`, TLV 240 (the point-to-point adjacency state, `Up`, with both circuit IDs), TLV 132 with its IPv4 address `10.0.4.1`, TLV 232 with exactly one address, its link-local `fe80::a8c1:abff:fe0d:be58`, and a TLV 233 holding `2001:db8:0:4::1`. TLV 233 is the IPv6 Global Interface Address from RFC 6119 §4.5, meant for IPv6 traffic engineering; the capture tool printed it as "unknown TLV". SR Linux `r3`'s Hello (71 bytes) carried the same TLVs in a different order, with its own link-local `fe80::18dc:4ff:feff:2` in TLV 232, and no TLV 233.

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

Look closely at what RFC 5308 did *not* add: a separate neighbor-link TLV for IPv6. In **single-topology** mode, IPv4 and IPv6 share **one single Shortest Path First (SPF) tree** calculated purely from **TLV 22 (*Extended IS Reachability*)**.

### The congruent-topology trap (the blackhole)

Sharing one SPF tree works fine if — and only if — every router and every link in the domain runs both IPv4 and IPv6 with identical metrics (**congruent topologies**). RFC 5308 never states this requirement; the Abstract of RFC 5120 lists separate routing for "IPv6 islands within the backbone" among the uses of Multi-Topology.

Now picture a realistic phased IPv6 rollout. In a four-router diamond (`r1–r4`), the cheap north transit router `r2` (metric `10 + 10 = 20`) is still IPv4-only, while the pricier south transit router `r3` (metric `50 + 10 = 60`) is already dual-stack:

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
3. For IPv6, `r1` looks at the exact same winning shortest-path tree branch (`r1 → r2`), checks for an IPv6 link-local next hop on `r1–r2`, finds none because `r2` is IPv4-only, and **drops `r4`'s IPv6 prefixes completely** — even though a working dual-stack path exists through `r3`!

Worse still, vendors disagree on edge cases under single-topology: Nokia Service Router Linux (SR Linux) uses the one shared tree as computed and blackholes the IPv6 route, whereas FRRouting (FRR) prunes non-IPv6 nodes (missing NLPID `0x8e`) from its IPv6 SPF. Mixing the two produces an asymmetric blackhole where one direction routes south and the other drops packets.

Step through the trap on the diamond:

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

| Function | Single-Topology (RFC 5308) | Multi-Topology MT-ID 2 (RFC 5120) |
|---|---|---|
| **Capability advertisement** | TLV 129 (NLPID `0x8e`) | TLV 229 (`MT-ID 0`, `MT-ID 2`) |
| **Neighbor graph & link cost** | Shared TLV 22 | Independent **TLV 222** (`MT-ISN`) |
| **IPv6 prefix advertisement** | TLV 236 | Independent **TLV 237** (`MT IPv6 Reachability`) |
| **IPv6 next-hop address** | TLV 232 (link-local in IIH) | TLV 232 (link-local in IIH) |
| **SPF trees** | 1 shared SPF | 2 separate SPFs (MT 0 and MT 2) |

Back in our diamond, once `r1`, `r3`, and `r4` enable MT-ID 2:
- **MT-ID 0 SPF** sees all four routers (`r1–r2–r4` cost `20` vs `r1–r3–r4` cost `60`) and keeps IPv4 on the cheap north path via `r2`.
- **MT-ID 2 SPF** sees only TLV 222 edges (`r1–r3–r4`). `r2` never advertises TLV 229 for MT-ID 2, so `r2` does not even exist in the IPv6 graph. IPv6 routes cleanly across `r3` with zero blackholes.

**Watching the switch on the wire.** In the same lab we enabled Multi-Topology on SR Linux `r1`, then `r3`, then FRR `r4`, capturing on `r3`–`r4` the whole time. Every router that switched began each Hello and its LSP fragment 0 with TLV 229, length 4: two 2-byte entries, `IPv4 unicast Topology (0x000)` and `IPv6 unicast Topology (0x002)`, flags clear. Both implementations list MT-ID 0 explicitly, as RFC 5120 §7.1 requires of any router that sends TLV 229 at all. The LSPs then show the both-ends rule at work:

| LSP (sequence) | TLV 22 neighbors | TLV 222 (MT-ID 2) neighbors | IPv6 prefixes in |
|---|---|---|---|
| `r1` (`0x00000005`), right after `r1` switched | `r3` (50), `r2` (10) | none yet: `r3`'s Hellos didn't list MT-ID 2 | TLV 237 |
| `r3` (`0x00000006`), a second later | `r1` (50), `r4` (10) | `r1` (50) only: `r4` hadn't switched | TLV 237 |
| `r4` (`0x00000005`), after `r4` switched | `r2` (10), `r3` (10) | `r3` (10) only: `r2` never announces MT-ID 2 | TLV 237, no TLV 236 left |

Each TLV 222 here is 13 bytes: the 2-byte MT-ID field plus one 11-byte neighbor entry (7-byte neighbor ID, 3-byte metric, 1-byte sub-TLV length), exactly the layout above. `r4`'s LSP grew from 181 to 204 bytes. FRR switched `r4` cleanly from TLV 236 to TLV 237 with no transition period, which is why the order you migrate routers in matters (see the migration hazards below).

Step through the same diamond with Multi-Topology turned on in `r1`, `r3` and `r4`:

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
      - {from: r2, to: r1, label: "IIH: no TLV 229", color: "#1c7ed6", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0002", "Multi-Topology": "none (MT 0 only)"}}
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
    b1["r1"] -->|"m10"| b3["r3"] -->|"m10"| b4["r4"]
  end
```

<details class="deeper"><summary>Going deeper: how RFC 5120 forms adjacencies and where the per-topology flags live</summary>

**Adjacencies.** On a point-to-point link (RFC 5120 §2.1), each router lists the MT-IDs it runs on
that interface in TLV 229 in its Hello. The adjacency forms as usual, but a neighbor goes into a
topology's TLV 222 only if *both* Hellos listed that MT-ID; routers SHOULD NOT form an adjacency at
all if they share no topology. On a broadcast Local Area Network, LAN (§2.2) the rule is different: routers always form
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

**Per-topology Overload and Attached.** The Overload and ATT bits in the LSP header describe MT 0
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

Because TLV 222 carries its own 24-bit metric independent of TLV 22, platforms that support per-topology metrics (such as SR Linux) let you assign different costs to IPv4 and IPv6 on the very same cable — for example, keeping `r1–r3` at metric `50` for IPv4 (MT 0) while lowering it to metric `10` for IPv6 (MT 2).

**What goes wrong:**
- **TLV 236 vs TLV 237 incompatibility:** A router running strict single-topology reads only TLV 236; a router running strict MT-ID 2 reads only TLV 237. Flipping half a network to MT-ID 2 drops IPv6 between the two halves. In production, several vendors offer a **transition mode**, which is not part of RFC 5120 (Cisco calls it `multi-topology transition`): routers temporarily advertise *both* TLV 236 and TLV 237 while every node is migrated, then disable single-topology once every router speaks MT-ID 2.
- **Incongruent security paths:** When IPv4 crosses `r2` and IPv6 crosses `r3`, a firewall or monitoring tap sitting only on `r2` never sees IPv6 traffic. Always check both `traceroute` and `traceroute -6` in dual-stack networks.

Step through an independent metric, then a half-done migration and the transition mode that bridges it:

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
  - caption: r1 advertises in TLV 237, which r3 doesn't read either. IPv6 between the two halves is lost.
    send: [{from: r1, to: r3, label: "LSP: TLV 237 only", color: "#c92a2a", drop: "r3 reads TLV 236", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", TLVs: "TLV 237 only"}}]
  - caption: In transition mode, routers advertise both TLV 236 and TLV 237 while the network is migrated, so each side finds what it reads. Once every router speaks MT-ID 2, single-topology is turned off.
    send:
      - {from: r1, to: r3, label: "LSP: TLV 236 + 237", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", "IPv6 TLVs": "236 and 237"}}
      - {from: r3, to: r1, label: "LSP: TLV 236 + 237", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r3.00-00", "IPv6 TLVs": "236 and 237"}}
    ports: {r1:r3: {text: transition, tone: ok}}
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

   Every IPv6-enabled interface automatically has a link-local address, so RFC 5308 §3 uses link-local addresses in IIH TLV 232 for next-hop resolution. This keeps routing working even on unnumbered IPv6 transit links that have no global interface addresses.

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

- [RFC 5120 Abstract, §2.1, §2.2, §4, §7.1, §7.2, §7.4, §7.5](https://www.rfc-editor.org/rfc/rfc5120): M-ISIS: Multi Topology Routing in IS-IS
- [RFC 5302](https://www.rfc-editor.org/rfc/rfc5302): Domain-Wide Prefix Distribution with Two-Level IS-IS
- [RFC 5308 §2, §3, §4, §5](https://www.rfc-editor.org/rfc/rfc5308): Routing IPv6 with IS-IS
- [RFC 6119 §4.5](https://www.rfc-editor.org/rfc/rfc6119#section-4.5): TLV 233, IPv6 Global Interface Address, carried in Hellos for IPv6 traffic engineering
- Live output from `isis-ipv6-multi-topology-multi-topology-mt2` (SR Linux 25.10.1, FRR 10.4.1): IS-IS captures on `r4` `eth2` before and while Multi-Topology was enabled on `r1`, `r3` and `r4`; `show isis database detail` and `show isis summary` on `r4`
- [FRR isisd documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR IS-IS commands
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): SR Linux IS-IS configuration and defaults
