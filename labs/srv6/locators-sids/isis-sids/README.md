# Advertising locators, End, and End.X SIDs in IS-IS

## Introduction

**Where the series stands.** Segment Routing over IPv6 (SRv6) writes a packet's path as Internet
Protocol version 6 (IPv6) addresses called Segment Identifiers (SIDs); `srv6-primer` tells its full
story. In `srv6-locators-sids-locator` each router carved out its locator, the prefix its SIDs are
numbered from.

**The problem this lab solves.** A locator that only its own router knows about is no use. Every
other router needs a route to it, or packets for its SIDs go nowhere. And whoever writes a segment
list needs to know which SIDs a router offers and what each one does, because the number alone
doesn't say. The routers already run a link-state protocol, Intermediate System to Intermediate
System (IS-IS), that floods what each router is attached to, so SRv6 adds its facts to that flood.

**Where it came from.** The IS-IS extensions for SRv6 are Request for Comments (RFC) 9352, published
in February 2023, with authors from Cisco, Orange and Huawei.

**Where this lab fits.** This is the second of three labs in the `srv6-locators-sids` series. It
makes the locators from `srv6-locators-sids-locator` known everywhere and gives each router its
`End` and `End.X` SIDs. `srv6-locators-sids-srh-forwarding` then sends packets through them.

## Before you start

- `srv6-locators-sids-locator`: SRv6 locator `MAIN` (`fc00:0:<i>::/48`, 32/16/16) configured in Zebra on `r1`–`r4`.
- Link-state routing as Intermediate System to Intermediate System (IS-IS) does it: neighbors form adjacencies, every router floods a description of itself, and each one computes shortest paths from the result.
- Segment routing with labels: a Node-SID names a router and an Adjacency-SID names one link. This lab builds the IPv6 counterparts.

## Scenario

All four routers (`r1`–`r4`) now have their Segment Routing over IPv6 (SRv6) locator `MAIN` configured in Zebra. None of them knows the others' `/48` prefixes yet. In this lab you bind Intermediate System to Intermediate System (IS-IS) to `MAIN` so every router floods its locator, allocates `End` and `End.X` Segment Identifiers (SIDs), and programs local forwarding instructions in Linux. The first kind of SID names the router itself, the second names one of its neighbor links. In the table, m10 means an IS-IS metric of 10.

| Node | Role | SRv6 locator | Active IS-IS neighbor links |
|------|------|--------------|-----------------------------|
| `r1` | West edge | `fc00:0:1::/48` | `eth1` → `r2` (m10), `eth2` → `r3` (m20) |
| `r2` | North transit | `fc00:0:2::/48` | `eth1` → `r1` (m10), `eth2` → `r4` (m10), `eth3` → `r3` (m50) |
| `r3` | South transit | `fc00:0:3::/48` | `eth1` → `r1` (m20), `eth2` → `r4` (m20), `eth3` → `r2` (m50) |
| `r4` | East edge | `fc00:0:4::/48` | `eth1` → `r2` (m10), `eth2` → `r3` (m20) |

## Concepts for this lab

The previous lab carved out each router's `32/16/16/0` locator pool in Zebra (`fc00:0:<i>::/48`). This lab has IS-IS flood those locators, and has each router program its own SID actions into the Linux kernel. For the full wire-level walkthrough, see `srv6-reading-sids-and-srh`.

### IS-IS SRv6 advertisements (RFC 9352)

**The plain idea.** Each IS-IS router floods its own Link-State Packet (LSP) describing itself: its neighbors and its prefixes. Each item in it is a Type-Length-Value (TLV) record. A plain Internet Protocol version 6 (IPv6) prefix travels in IPv6 Reachability TLV 236, which says only "this subnet lives on `r2`". For SRv6, the other routers need more: which prefix is `r2`'s locator, and which SIDs `r2` runs. Request for Comments (RFC) 9352 adds four records to the LSP for that:

| Record | Where it sits in the LSP | What it tells the other routers |
|---|---|---|
| **SRv6 Capabilities** | sub-TLV 25 in Router Capability TLV 242 (RFC 9352 §2) | "I run SRv6", plus capability flags |
| **SRv6 Node Maximum SID Depth (MSD)** | sub-TLV 23 in TLV 242 (RFC 8491; RFC 9352 §4) | how many SIDs this router can read or push in one header |
| **SRv6 Locator** | TLV 27 (RFC 9352 §7) | "this `/48` is my locator", with its metric and algorithm, and the node's `End` SID inside it |
| **SRv6 End.X SID** | sub-TLV 43 in Extended IS Reachability TLV 22 (RFC 9352 §8.1) | one SID per neighbor link, for steering out that exact link |

You will read the last two in this lab's output. The first two are details:

- The Capabilities flags include the O-flag, for Operations, Administration, and Maintenance (OAM).
- The MSD types are 41 (`SRH Max SL`), 42 (`SRH Max End Pop`), 44 (`SRH Max H.Encaps`) and 45 (`SRH Max End D`). They describe how deep a Segment Routing Header (SRH) the node can parse or push. The SRH is the next lab's topic.

Why advertise limits at all? Whoever writes the segment list, a headend (the router that sends a packet into SRv6) or a controller, isn't the router that has to process it. A controller that doesn't know a node's limit can compute a list the node can't handle ([RFC 8491 §1](https://www.rfc-editor.org/rfc/rfc8491.html#section-1)). A missing number isn't neutral either: with no type 41 value, others must assume the router supports 0 segments left, that is, it can act only on a SID that is the last in its list ([RFC 9352 §4.1](https://www.rfc-editor.org/rfc/rfc9352.html#section-4.1)).

In FRR 10.4 the numbers are fixed defaults you can [change by configuration](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_cli.c), 3, 3, 2 and 5 in the order listed above. They're not measured from the platform ([isis_srv6.h](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_srv6.h)).

**Inside TLV 27.** The locator entry carries the `/48`, a metric, and an algorithm number. Algorithm `0` means Shortest Path First (SPF). Nested inside are the **SRv6 End SID sub-TLV (Type 5)**, carrying the node SID (`fc00:0:2::`), and the **SID Structure sub-sub-TLV (Type 1)**, announcing the `32 / 16 / 16 / 0` split.

The nesting carries meaning. An End SID takes its algorithm from the locator around it, so it doesn't repeat it. If the SID isn't inside that locator's prefix, receivers must ignore it ([RFC 9352 §7.2](https://www.rfc-editor.org/rfc/rfc9352.html#section-7.2)). The SID Structure is meant for the control and management planes, such as controllers checking an operator's allocation scheme, and a transit node must not use it to forward packets ([RFC 9352 §9](https://www.rfc-editor.org/rfc/rfc9352.html#section-9)).

**Inside sub-TLV 43.** Each `End.X` entry carries one adjacency SID, three flags (`B` Backup, `S` Set, `P` Persistent), a `Weight`, an `Algorithm` and a SID Structure.

Why isn't this SID in TLV 27 with the other one? Because it belongs to a link, and links are described in the neighbor records. Those records know nothing about algorithms, so here each SID has to carry its own algorithm number. It must also match a locator the same router advertises for that algorithm, or it's ignored ([RFC 9352 §8](https://www.rfc-editor.org/rfc/rfc9352.html#section-8)).

**A second copy for older routers.** Every router also advertises its locator in the standard **IPv6 Reachability TLV 236**. RFC 9352 §5 recommends this for algorithm 0 and 1 locators, and makes the TLV 236 copy win if both arrive. So even an older IPv6 router that ignores TLV 27 installs `fc00:0:2::/48` and forwards SRv6 packets toward `r2`.

Making the *old* copy win sounds backwards. The reason is agreement. An old router can only follow TLV 236. If new routers followed the other copy and the two ever differed, neighbors would send the same packet different ways ([RFC 9352 §5](https://www.rfc-editor.org/rfc/rfc9352.html#section-5)).

There's one kind of locator that should stay out of TLV 236. A Flexible Algorithm locator is meant to follow paths computed by special rules. Listed as a plain prefix, it would follow the ordinary shortest path instead. Advertise one there by mistake and the locator can still be reachable, just not over the links you intended. Check the path, not only the ping.

**SIDs are not routes.** The same section says a router must not install SIDs it hears from others. It installs the locator and nothing else. So when you look for r2's SIDs on r1 later, finding only a /48 is correct.

```figure
type: header
title: IS-IS SRv6 Locator TLV, Type 27, one locator entry
note: "Layout from RFC 9352 §7.1."
fields:
  - {name: Type, bits: 8, value: 27, about: "27 means SRv6 Locator"}
  - {name: Length, bits: 8, about: "Length of the rest of the TLV in bytes"}
  - {name: Reserved, bits: 4, about: "Sent as 0"}
  - {name: MT ID, bits: 12, about: "Multi-Topology Identifier"}
  - {name: Metric, bits: 32, about: "Cost to reach the locator"}
  - {name: D flag, short: D, bits: 1, about: "Set when the locator was leaked from Level 2 into Level 1"}
  - {name: Reserved flags, short: Rsv, bits: 7, about: "Sent as 0"}
  - {name: Algorithm, bits: 8, value: 0, about: "0 means shortest path first"}
  - {name: Loc Size, bits: 8, value: 48, highlight: true, about: "Locator prefix length in bits"}
  - {name: Locator, bits: var, about: "The locator prefix, such as fc00:0:2::"}
  - {name: Sub-TLV-Len, bits: 8, about: "Length of the sub-TLVs in bytes"}
  - {name: Sub-TLVs, bits: var, about: "Such as the SRv6 End SID sub-TLV"}
```

```figure
type: header
title: SRv6 End SID sub-TLV, Type 5
note: "Layout from RFC 9352 §7.2."
fields:
  - {name: Type, bits: 8, value: 5, about: "5 means SRv6 End SID"}
  - {name: Length, bits: 8, about: "Length of the rest in bytes"}
  - {name: Flags, bits: 8, about: "Unused; sent as 0"}
  - {name: Endpoint Behavior, bits: 16, about: "Which behavior the SID runs, such as End"}
  - {name: SID, bits: 128, value: "fc00:0:2::", highlight: true, about: "The 128-bit End SID"}
  - {name: Sub-Sub-TLV-Len, bits: 8, about: "Length of the sub-sub-TLVs in bytes"}
  - {name: Sub-Sub-TLVs, bits: var, about: "Such as the SID Structure"}
```

```figure
type: header
title: SRv6 SID Structure sub-sub-TLV, Type 1
note: "Layout from RFC 9352 §9."
fields:
  - {name: Type, bits: 8, value: 1, about: "1 means SID Structure"}
  - {name: Length, bits: 8, value: 4, about: "Length of the rest in bytes"}
  - {name: Locator Block Length, short: LBL, bits: 8, value: 32, about: "Bits in the Locator Block"}
  - {name: Locator Node Length, short: LNL, bits: 8, value: 16, about: "Bits in the Locator Node"}
  - {name: Function Length, short: FL, bits: 8, value: 16, about: "Bits in the Function"}
  - {name: Argument Length, short: AL, bits: 8, value: 0, about: "Bits in the Argument"}
```

### `End` vs `End.X` and Linux `seg6local` routes

When IS-IS binds to `locator MAIN`, it asks Zebra for two kinds of local SID. It installs them in the Linux IPv6 Forwarding Information Base (FIB) as `seg6local` routes, routes that run an action instead of just forwarding:

- **`End` (Endpoint, RFC 8986 §4.1)** belongs to the router itself (`fc00:0:3::` on `r3`). A packet can carry a list of SIDs, with a counter called `Segments Left` saying how many are still to come (the next lab watches it). When a packet hits `End`, the kernel decrements `Segments Left` and copies the next SID into the IPv6 destination address. Then it forwards by the normal IPv6 FIB. It is the SRv6 counterpart of a Node-SID.
- **`End.X` (Endpoint with Layer 3 cross-connect, RFC 8986 §4.2)** belongs to one active neighbor link (such as `fc00:0:2:1::` on `r2`, out `eth3` to `r3`). It advances to the next SID the same way. But then it forces the packet out toward that neighbor, instead of looking up the new destination. It is the counterpart of an Adjacency-SID. Linux does this by a route lookup on the neighbor's address, `nh6`, which is why the implementation note below matters.

**Which one would you pick?** End costs one SID per router and survives a link failure, because routing finds another way to the same node. End.X costs one SID per neighbor and does exactly what you say, which is its purpose in traffic engineering ([RFC 8986 §4.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.2)). That's why r2 below holds one of the first kind and three of the second.

<details class="deeper"><summary>Going deeper: the End.X sub-TLV's flags, weight, and shared links</summary>

Each `End.X` SID sits in the neighbor's entry in TLV 22 as sub-TLV 43 (RFC 9352 §8.1). It holds
one byte of flags, one of Algorithm, one of Weight, and two of Endpoint Behavior. Behavior 5 is
`End.X`; 6–8 are `End.X` with the Penultimate Segment Pop (PSP) and Ultimate Segment Pop (USP)
flavors (RFC 8986 §10.2). Then come the 16-byte SID and optional sub-sub-TLVs such as the SID
Structure. The three defined flags:

| Flag | Set means | Why it matters |
|---|---|---|
| B (Backup) | this SID may be protected by a fast-reroute backup | a repair path can be computed for traffic using it |
| S (Set) | the SID stands for a *set* of adjacencies and may be shared | one SID can load-share over parallel links |
| P (Persistent) | the value survives a restart or interface flap | controllers can store it safely |

A SID advertised without the P flag carries no such promise: after a restart `r2`'s `eth3` could
get a different function number, and any path a controller built from the old value
breaks. **Weight** lets several `End.X` SIDs for parallel links share traffic in proportion.

On a broadcast segment the TLV 22 entry points at the pseudonode, not the real neighbor, so
RFC 9352 §8.2 adds the Local Area Network (LAN) `End.X` sub-TLV 44, which also carries the neighbor's
System-ID (its length is the IS-IS ID Length, 6 bytes in practice). This lab's links are point-to-point, so you only see sub-TLV 43.

</details>

Step through End and End.X on `r2`, where the `r2–r3` cross-link has metric 50 and the FIB never uses it.

```show
title: End uses the FIB; End.X forces the metric-50 link
text: Step through a packet for r3 arriving at r2 with r2's End SID active, then with r2's End.X SID for eth3.
simplifies: Conceptual. In this lab Linux 6.8 drops End.X with link-local next hops (see the notes below), so you won't see the End.X step live.
start:
  ports: {r2:eth3: {text: metric 50, tone: muted}}
tables:
  "r2's local SIDs":
    columns: [SID, behavior, context]
    rows:
      - ["fc00:0:2::", End, "-"]
      - ["fc00:0:2:1::", End.X, eth3 to r3]
simulate:
  - caption: With End active, r2 advances to the next segment, r3's SID, and looks it up in the FIB. The two cheapest paths to r3, via r1 and via r4, both avoid the metric-50 link. This packet goes via r1.
    send: [{path: [r2, r1, r3], label: "dst fc00:0:3::", color: "#e8590c"}]
  - caption: With End.X active, r2 advances the same way but sends the packet straight out eth3, the cross-link, bypassing the FIB.
    ports: {r2:eth3: {text: End.X, tone: info}}
    send: [{path: [r2, r3], label: "dst fc00:0:3::", color: "#2b8a3e"}]
```

### Reading the `show` output in this lab

- **`show segment-routing srv6 sid`** lists every local SID (`SID`) and its RFC 8986 behavior (`Behavior`). It also shows the link or table the SID binds to (`Context`), the daemon that asked for it (`Daemon/Instance`: `isis(0)`), its `Locator` (`MAIN`), and `AllocationType` (`dynamic` or `explicit`).
- **`ip -6 route show`** prints the Linux kernel FIB. Remote locators appear as plain `/48` IPv6 routes (`via fe80::... dev eth1 proto isis`). Your own `End` SID appears as a `/128` entry, `encap seg6local action End dev sr0 proto isis`. `nhid` is Linux's internal ID for the next-hop object.

## How IS-IS floods SRv6 locators and SIDs

Each router has a locator pool, but nobody else knows about it. IS-IS already floods every router's prefixes to every other router. Turning on SRv6 in IS-IS adds the locator and the SIDs to that flood, so each router learns the others' locators as ordinary IPv6 routes.

This reuse is worth a second look. There's no new protocol, session or timer. SRv6 information travels in the same LSPs, gets the same acknowledgments and ages out the same way as everything else in IS-IS. RFC 9352 only defines new records to put inside. The cost is larger LSPs, and one more reason to rebuild them: a new neighbor now means a new SID to advertise.

Step through the LSPs the four routers flood once SRv6 is on in IS-IS.

```show
title: IS-IS floods SRv6 Locator TLV 27 and End.X sub-TLV 43
text: Step through each router flooding its updated LSP with TLV 27. After Task 1, Live animates real IS-IS LSPs on r1–r2, and the complete sequence number packets (CSNPs) that summarize the database.
live: {link: "r1:eth1", filter: "isis", match: "LSP|CSNP|PSNP", label: "IS-IS LSP/CSNP", color: "#2b8a3e"}
simulate:
  - caption: r1 re-originates its LSP with its locator fc00:0:1::/48 in SRv6 Locator TLV 27, its End SID inside it, and the same prefix again in plain IPv6 TLV 236 for routers that don't speak SRv6. Each adjacency's link entry gains an End.X SID (sub-TLV 43). It floods out eth1 and eth2.
    send:
      - {from: r1, to: r2, label: "LSP (TLV 27 fc00:0:1::/48)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, Locator TLV 27: fc00:0:1::/48, End SID: "fc00:0:1::", IPv6 TLV 236: "fc00:0:1::/48, metric 0", End.X SIDs: "2 (eth1, eth2)"}, tag: [Locator TLV 27, End.X SIDs]}
      - {from: r1, to: r3, label: "LSP (TLV 27 fc00:0:1::/48)", color: "#2b8a3e", at: 0.1, pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, Locator TLV 27: fc00:0:1::/48, End SID: "fc00:0:1::", IPv6 TLV 236: "fc00:0:1::/48, metric 0", End.X SIDs: "2 (eth1, eth2)"}, tag: [Locator TLV 27, End.X SIDs]}
  - caption: r2 floods its own LSP out eth1, eth2 and eth3. It has three IS-IS neighbors, including r3 over the metric-50 cross-link on eth3, so it lists three End.X SIDs.
    send:
      - {from: r2, to: r1, label: "LSP (TLV 27 + 3x End.X)", color: "#1c7ed6", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, Locator TLV 27: fc00:0:2::/48, End SID: "fc00:0:2::", IPv6 TLV 236: "fc00:0:2::/48, metric 0", End.X SIDs: "3 (eth1, eth2, eth3)"}, tag: [Locator TLV 27, End.X SIDs]}
      - {from: r2, to: r4, label: "LSP (TLV 27 + 3x End.X)", color: "#1c7ed6", at: 0.1, pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, Locator TLV 27: fc00:0:2::/48, End SID: "fc00:0:2::", IPv6 TLV 236: "fc00:0:2::/48, metric 0", End.X SIDs: "3 (eth1, eth2, eth3)"}, tag: [Locator TLV 27, End.X SIDs]}
      - {from: r2, to: r3, label: "LSP (TLV 27 + 3x End.X)", color: "#1c7ed6", at: 0.2, pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, Locator TLV 27: fc00:0:2::/48, End SID: "fc00:0:2::", IPv6 TLV 236: "fc00:0:2::/48, metric 0", End.X SIDs: "3 (eth1, eth2, eth3)"}, tag: [Locator TLV 27, End.X SIDs]}
  - caption: r3 does the same, also with three neighbors. r1 now holds r2's and r3's locators and installs each as an ordinary /48 IPv6 route.
    send:
      - {from: r3, to: r1, label: "LSP (TLV 27 + 3x End.X)", color: "#1c7ed6", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, Locator TLV 27: fc00:0:3::/48, End SID: "fc00:0:3::", IPv6 TLV 236: "fc00:0:3::/48, metric 0", End.X SIDs: "3 (eth1, eth2, eth3)"}, tag: [Locator TLV 27, End.X SIDs]}
  - caption: r4's LSP reaches r2 and floods on, so all four link-state databases (LSDBs) hold all four locators. No Multiprotocol Label Switching (MPLS) label is involved anywhere; a locator is just an IPv6 prefix.
    send:
      - {from: r4, to: r2, label: "LSP (TLV 27 fc00:0:4::/48)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Locator TLV 27: fc00:0:4::/48, End SID: "fc00:0:4::", IPv6 TLV 236: "fc00:0:4::/48, metric 0", End.X SIDs: "2 (eth1, eth2)"}, tag: [Locator TLV 27, End.X SIDs]}
```

What one of those LSPs holds, from `show isis database detail r2.00-00` after Task 1:

```show
title: "Inside r2's LSP: the locator and one End.X SID"
text: Step through the parts of r2.00-00 that SRv6 added.
simplifies: "Two of r2's entries: its link to r3 and its locator. The other two links and the IPv6 reachability TLV 236 are left out. One run (this README)."
scene:
  type: tree
  from: "srv6-locators-sids-isis-sids, show isis database detail r2.00-00 after Task 1 (this README)"
  nodes:
    - {id: lsp, label: "r2's LSP (r2.00-00)"}
    - {id: ext, parent: lsp, label: "link to r3 (TLV 22)"}
    - {id: metric, parent: ext, label: "cost 50"}
    - {id: endx, parent: ext, label: "End.X fc00:0:2:1::", hidden: true}
    - {id: struct, parent: endx, label: "block 32, node 16, fn 16", hidden: true}
    - {id: loc, parent: lsp, label: "locator (TLV 27)", hidden: true}
    - {id: pfx, parent: loc, label: "fc00:0:2::/48, cost 0", hidden: true}
    - {id: end, parent: loc, label: "End SID fc00:0:2::", hidden: true}
simulate:
  - caption: "Before SRv6, r2's LSP already lists its link to r3 (Extended IS Reachability, TLV 22) with cost 50, the cross-link."
    mark: {ext: info}
  - caption: "With SRv6 on, that link entry gains an End.X SID (sub-TLV 43), fc00:0:2:1::: send it out this link."
    add: [endx]
    mark: {endx: ok}
  - caption: "The End.X SID carries its layout (SID Structure): 32 bits of block, 16 of node, 16 of function, 0 of argument."
    add: [struct]
  - caption: "A new entry, the SRv6 Locator (TLV 27), carries r2's locator fc00:0:2::/48 and, inside it, r2's End SID fc00:0:2::."
    add: [loc, pfx, end]
    mark: {loc: ok, end: ok}
```

**Predict.** The card shows the LSPs flying. After you enable SRv6 on the last router, how soon will `r1` install the three remote `/48` locators: at once, or later? (Hint: each router must first rebuild its own LSP.)

**Task 1.** Enable `segment-routing srv6` with `locator MAIN` and `interface sr0` under `router isis core` on `r1`, `r2`, `r3`, and `r4`.

FRRouting (FRR) installs the router's own SIDs, `End` and `End.X`, as `seg6local` routes in the Linux kernel. Each `End.X` route points out its own link. The `End` route goes on a dummy interface, the one you name with `interface`. FRR's documentation says to create that dummy interface yourself. Its default name is `sr0`. This lab's routers already have one: `configs/sr0.sh` made it when the lab started. Check it with `ip -d link show sr0`.

```on:r1
configure terminal
router isis core
 segment-routing srv6
  locator MAIN
  interface sr0
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    router isis core
     address-family ipv6 unicast
      segment-routing srv6
       locator MAIN
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
junos:
  cmd: |
    # Junos names the End SID it advertises with the locator
    set protocols isis source-packet-routing srv6 locator MAIN end-sid fc00:0:1::1 flavor usd
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/is-is/topics/example/isis-configuring-srv6-network-programming.html
sros:
  cmd: |
    configure router "Base" isis 0 segment-routing-v6 admin-state enable
    configure router "Base" isis 0 segment-routing-v6 locator "MAIN" level-capability 2
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1235-srv6-for-vprn-md-cli.html
```

Repeat the exact same block on `r2`, `r3`, and `r4`:

```on:r2
configure terminal
router isis core
 segment-routing srv6
  locator MAIN
  interface sr0
 exit
exit
end
```

```on:r3
configure terminal
router isis core
 segment-routing srv6
  locator MAIN
  interface sr0
 exit
exit
end
```

```on:r4
configure terminal
router isis core
 segment-routing srv6
  locator MAIN
  interface sr0
 exit
exit
end
```

Give it about 40 seconds before you read the routes. Each router adds its locator to its own LSP.
FRR rebuilds a router's LSP at most once per `lsp-gen-interval` (30 seconds by default). So a
remote locator can follow your change by half a minute. When we measured it, `r1` listed all four
SRv6 nodes within a second, but installed the three remote `/48` locators 33 seconds after the
configuration. The lab's checks wait that long for you, so **Check** passes even if you click it
straight away.

Inspect the IS-IS SRv6 node table, `r2`'s LSP and local SIDs, and `r3`'s Linux kernel FIB:

```on:r1
show isis segment-routing srv6 node
show ipv6 route isis
```

```on:r2
show segment-routing srv6 sid
show isis database detail r2.00-00
```

```vendors
ios-xr:
  cmd: |
    show segment-routing srv6 sid
    show isis database verbose r2.00-00
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
junos:
  cmd: show isis database r2.00-00 extensive
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-isis-database.html
sros:
  cmd: |
    show router segment-routing-v6 local-sid
    show router isis database detail
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1235-srv6-for-vprn-md-cli.html
eos:
  cmd: show isis database detail
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

```bash on:r3
ip -6 route show | grep -E "fc00|seg6"
```

On `r2`, you will see one `End` SID (`fc00:0:2::`) and three dynamic `End.X` SIDs. Which interface gets function `1`, `2` or `3` depends on the order IS-IS allocated them, so yours may be numbered differently:

```text
 SID           Behavior    Context             Daemon/Instance    Locator    AllocationType
 ------------------------  ------------------  -----------------  ---------  ----------------
 fc00:0:2::    End         -                   isis(0)            MAIN       dynamic
 fc00:0:2:1::  End.X       Interface 'eth3'    isis(0)            MAIN       dynamic
 fc00:0:2:2::  End.X       Interface 'eth2'    isis(0)            MAIN       dynamic
 fc00:0:2:3::  End.X       Interface 'eth1'    isis(0)            MAIN       dynamic
```

Inside `r2.00-00` from `show isis database detail r2.00-00`:

```text
  Extended Reachability: 0000.0000.0003.00 (Metric: 50)
    SRv6 End.X SID: fc00:0:2:1::, Algorithm: SPF, Weight: 0, Endpoint Behavior: End.X, Flags: B:0, S:0, P:0
        SRv6 SID Structure Locator Block length: 32, Locator Node length: 16, Function length: 16, Argument length: 0,
  SRv6 Locator: fc00:0:2::/48 (Metric: 0) standard
    Sub-TLVs:
      SRv6 End SID Endpoint Behavior: End, SID value: fc00:0:2::
```

And in `r3`'s Linux kernel, remote locators are plain `/48` IPv6 routes (`fc00:0:2::/48` has two equal-cost next hops, printed on lines the `grep` hides) while `r3`'s own `End` and `End.X` SIDs are `/128` `seg6local` instructions:

```text
fc00:0:1::/48 nhid 24 via fe80::... dev eth1 proto isis metric 20 pref medium
fc00:0:2::/48 nhid 26 proto isis metric 20 pref medium
fc00:0:3:: nhid 31  encap seg6local action End dev sr0 proto isis metric 20 pref medium
fc00:0:3:1:: nhid 32  encap seg6local action End.X nh6 fe80::... dev eth3 proto isis metric 20 pref medium
fc00:0:3:2:: nhid 33  encap seg6local action End.X nh6 fe80::... dev eth1 proto isis metric 20 pref medium
fc00:0:3:3:: nhid 34  encap seg6local action End.X nh6 fe80::... dev eth2 proto isis metric 20 pref medium
fc00:0:4::/48 nhid 25 via fe80::... dev eth2 proto isis metric 20 pref medium
```

### What happened

`r1` allocated two `End.X` SIDs, for `eth1` and `eth2`. Its `eth3` to `h1` is passive: IS-IS advertises that subnet but forms no adjacency there. `r2` allocated three, including one for the metric-50 `r2–r3` cross-link on `eth3`. One `End.X` SID per adjacency, used for routing or not.

RFC 8986 gives the same rule with a router that has 30 neighbors and would usually get 30 such SIDs ([§4.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.2)). It gives you a quick check in real life too. If a router shows fewer of these SIDs than it has neighbors, look for an adjacency that isn't up before you suspect SRv6.

Every router flooded TLV 27 and TLV 236. So `r1` installed ordinary `/48` IPv6 routes for `fc00:0:2::/48`, `fc00:0:3::/48` and `fc00:0:4::/48`, with no Multiprotocol Label Switching (MPLS) tables anywhere. They arrived about half a minute after the change, the `lsp-gen-interval` wait. On `r3`, `interface sr0` let Zebra install `fc00:0:3::` on `sr0` as a kernel `seg6local action End` entry.

Step through Task 1's results on three routers.

```show
title: Locators become routes, SIDs become kernel instructions
text: Step through r2's SIDs, its LSP flooding, and r3's kernel FIB.
simplifies: "End.X SIDs are allocated dynamically, so they are not shown here; the next card has one run's. Flooding is drawn on two links."
tables:
  "r3 kernel: ip -6 route (fc00)":
    columns: [prefix, action]
    rows: []
simulate:
  - caption: isisd on r2 asks Zebra for single SIDs and gets one End SID, fc00:0:2::, and one End.X SID for each of its three IS-IS neighbors.
    ports: {r2:eth1: {text: End.X, tone: info}, r2:eth2: {text: End.X, tone: info}, r2:eth3: {text: End.X, tone: info}}
  - caption: r1 has only two IS-IS neighbors, since eth3 facing h1 is passive, so it allocates two End.X SIDs.
    ports: {r1:eth1: {text: End.X, tone: info}, r1:eth2: {text: End.X, tone: info}}
  - caption: Each router floods TLV 27 and TLV 236 with its locator. r3 installs the remote locators as plain /48 routes.
    send:
      - {from: r1, to: r3, label: "LSP r1: fc00:0:1::/48", color: "#1c7ed6"}
      - {from: r4, to: r3, label: "LSP r4: fc00:0:4::/48", color: "#1c7ed6"}
    tables: {"r3 kernel: ip -6 route (fc00)": {set: [["fc00:0:1::/48", "via eth1"], ["fc00:0:4::/48", "via eth2"]]}}
  - caption: r3's own End SID goes in as a /128 seg6local route on sr0. A packet addressed to it runs the End behavior instead of being delivered.
    tables: {"r3 kernel: ip -6 route (fc00)": {set: [["fc00:0:3::/128", "seg6local End, dev sr0"]]}}
```

The real lines from `r3`'s kernel after Task 1:

```show
title: "r3's kernel: routes for other routers, instructions for its own SIDs"
text: Step through ip -6 route on r3 after Task 1, a few lines at a time.
simplifies: "One run (this README); link-local next hops are shortened to fe80::..., fc00:0:2::/48's two equal-cost next hops are on lines left out, and the End.X lines end before pref medium."
scene: {type: terminal, host: "r3 (shell)", prompt: "#", from: "srv6-locators-sids-isis-sids, ip -6 route on r3 after Task 1 (this README)"}
simulate:
  - caption: "The other routers' locators arrive by IS-IS as plain /48 IPv6 routes, like any prefix. No label, no special action: forward toward the router that owns it."
    run:
      cmd: ip -6 route | grep fc00
      out: |
        fc00:0:1::/48 nhid 24 via fe80::... dev eth1 proto isis metric 20 pref medium
        fc00:0:2::/48 nhid 26 proto isis metric 20 pref medium
        fc00:0:4::/48 nhid 25 via fe80::... dev eth2 proto isis metric 20 pref medium
      hl: {"fc00:0:1::/48": info, "fc00:0:4::/48": info}
  - caption: "r3's own End SID is a single address (/128) with an instruction attached (encap seg6local action End): a packet sent to it is processed by r3, not delivered."
    run:
      cmd: ""
      out: |
        fc00:0:3:: nhid 31  encap seg6local action End dev sr0 proto isis metric 20 pref medium
      hl: {"encap seg6local action End dev sr0": ok}
  - caption: "One End.X SID per IS-IS neighbor: each tells r3 to send the packet out one particular link (eth3, eth1, eth2), whatever the shortest path says."
    run:
      cmd: ""
      out: |
        fc00:0:3:1:: nhid 32  encap seg6local action End.X nh6 fe80::... dev eth3 proto isis metric 20
        fc00:0:3:2:: nhid 33  encap seg6local action End.X nh6 fe80::... dev eth1 proto isis metric 20
        fc00:0:3:3:: nhid 34  encap seg6local action End.X nh6 fe80::... dev eth2 proto isis metric 20
      hl: {"action End.X nh6 fe80::... dev eth3": ok}
```

<details class="deeper"><summary>Going deeper: FRR 10.4 and Linux 6.8 implementation notes</summary>

- **IS-IS `End` kernel interface:** `interface NAME` under `router isis ... segment-routing srv6` names the dummy interface FRR installs SRv6 SIDs on. FRR's documentation says to create it by hand (`ip link add sr0 type dummy`, then `ip link set sr0 up`); the default name is `sr0`.
- **Dynamic `End.X` with link-local `nh6`:** FRR IS-IS advertises `End.X` in TLV 22 sub-TLV 43 and installs `seg6local action End.X nh6 fe80::... dev ethX`. In Linux 6.8, `seg6_local` looks up `nh6` with `oif = 0`, so link-local `fe80::` next hops fail lookup and drop packets; global `nh6` addresses work. This is a reading of the 6.8 source, together with what this lab shows.
- **Dual TLV 27 + TLV 236 advertisement:** FRR advertises each locator in both TLV 27 and IPv6 Reachability TLV 236 (metric 0), matching RFC 9352 §5 for mixed SRv6/legacy IPv6 cores.

</details>

```quiz
question: "Why does r2 allocate three End.X SIDs while r1 allocates two?"
choices:
  - text: "r2 has three IS-IS neighbors (r1, r4, and r3 over the cross-link); r1's interface facing h1 is passive"
    correct: true
    why: "One End.X SID per active adjacency. A passive interface forms no adjacency."
  - text: "Because r2's locator is bigger"
    why: "Every locator is a /48; the count follows the adjacencies."
  - text: "Because End.X SIDs are allocated per prefix"
    why: "They're per adjacency; End is the per-node SID."
```

```quiz
question: "In r3's kernel, why is fc00:0:4::/48 a plain route while fc00:0:3:: is a seg6local route?"
choices:
  - text: "r3 only forwards toward r4's locator, but it must execute its own End SID"
    correct: true
    why: "Remote locators need ordinary forwarding; local SIDs need an instruction, which Linux expresses as seg6local."
  - text: "Because r4 doesn't run SRv6"
    why: "r4 runs SRv6; its own kernel has the seg6local entry for fc00:0:4::."
  - text: "Because seg6local routes are only for /48s"
    why: "Local SIDs are installed as /128s; the remote locators are the /48s."
```

```quiz
question: "In this lab, where does FRR put r3's End seg6local route in the Linux kernel?"
choices:
  - text: "On sr0, the dummy interface named with `interface sr0` under `segment-routing srv6`"
    correct: true
    why: "FRR installs local SIDs on the dummy interface you name. FRR's documentation says to create it yourself; configs/sr0.sh did that here."
  - text: "On eth1, the interface toward the shortest path"
    why: "That's where End.X SIDs and remote locators point. The node's own End SID goes on the dummy interface."
  - text: "Nowhere: Linux has no SRv6 support"
    why: "Linux runs SRv6 as seg6local routes; ip -6 route shows them."
```

## Summary

- IS-IS carries SRv6 in the LSPs it already floods. RFC 9352 adds new records to them, with no new
  protocol, session or timer.
- TLV 27 carries the locator, with its metric, its algorithm and the End SID inside it. Sub-TLV 43
  carries one End.X SID per neighbor link.
- Each locator is also advertised as a plain prefix in TLV 236, so an older router that ignores
  TLV 27 can still forward SRv6 packets. If both copies arrive, the TLV 236 one wins.
- A router installs the locators it hears and not the SIDs. Its own SIDs go into the Linux kernel as
  seg6local routes, which run an action instead of just forwarding.
- End belongs to the router and forwards by normal routing. End.X belongs to one neighbor link and
  forces the packet out toward that neighbor.
- You turned SRv6 on in IS-IS and saw one End.X SID per adjacency: three on r2 and two on r1, whose
  interface to h1 is passive.
- In FRR, the loopback has to be named as the SRv6 interface. Without it, FRR tries a dummy interface
  that does not exist, and the End route is silently skipped.
- Remote locators can follow a change by half a minute, because FRR rebuilds a router's LSP at most
  once per 30 seconds by default.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Type-Length-Value (TLV) record | One item in an LSP, such as a neighbor or a prefix | IS-IS SRv6 advertisements (RFC 9352) |
| SRv6 Locator TLV (27) | "This /48 is my locator", with metric, algorithm and the node's End SID | IS-IS SRv6 advertisements (RFC 9352) |
| SRv6 End.X SID sub-TLV (43) | One SID per neighbor link, listed in that neighbor's record | IS-IS SRv6 advertisements (RFC 9352) |
| IPv6 Reachability TLV (236) | The standard prefix record, which repeats the locator for older routers | IS-IS SRv6 advertisements (RFC 9352) |
| Maximum SID Depth (MSD) | How many SIDs a router can read or push in one header | IS-IS SRv6 advertisements (RFC 9352) |
| SID Structure | The announced bit split, such as 32/16/16/0; not used to forward packets | IS-IS SRv6 advertisements (RFC 9352) |
| End | The SID of the router itself: go to the next SID, then forward by normal routing | End vs End.X and Linux seg6local routes |
| End.X | The SID of one neighbor link: go to the next SID, then send toward that neighbor | End vs End.X and Linux seg6local routes |
| seg6local route | A Linux route that runs an action instead of just forwarding | End vs End.X and Linux seg6local routes |
| LSP generation interval | The least time between two rebuilds of a router's LSP, 30 seconds by default in FRR | How IS-IS floods SRv6 locators and SIDs |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-locators-sids-isis-sids
```

## Security lens

- An attacker who joins an unauthenticated IS-IS link can inject a forged TLV 27 for another router's locator (`fc00:0:3::/48`) and attract SRv6 traffic toward themselves.
- Notice it: `show isis database detail` shows two routers originating the same locator prefix, or `show ipv6 route fc00:0:3::/48` points out an unexpected interface.
- Stop it: authenticate IS-IS with a Hashed Message Authentication Code (HMAC). `isis-operations-convergence-hmac-md5-auth` teaches HMAC-MD5 (RFC 5304); RFC 5310 adds the stronger HMAC-SHA. Also mark host-facing interfaces `passive`, so hosts cannot form adjacencies.

## Further consideration

1. Suppose `r2` hosts 1,000 service SIDs inside `fc00:0:2::/48`. How many IPv6 routes does `r1` need to reach all 1,000 of them, and how does that compare to Label Distribution Protocol (LDP) label state?
2. Why does RFC 9352 §5 advertise an SRv6 locator in standard IPv6 Reachability TLV 236 alongside TLV 27, and how does that let an operator deploy SRv6 edge-to-edge across legacy IPv6 core routers?

## Reference

- [RFC 8491 §1, §2](https://www.rfc-editor.org/rfc/rfc8491.html#section-1): Signaling Maximum SID Depth (MSD) using IS-IS (Node MSD sub-TLV 23); why a controller needs each node's limit
- [RFC 8986 §4.1–§4.2, §10.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.1): `End` and `End.X` endpoint behaviors; Endpoint Behavior codepoints
- [RFC 9352 §2, §4, §5, §7–§9](https://www.rfc-editor.org/rfc/rfc9352.html#section-7): IS-IS extensions for SRv6 — Capabilities sub-TLV 25, SRv6 MSD types 41/42/44/45, locator in TLV 236 and which copy wins, Locator TLV 27, End SID sub-TLV 5, End.X SID sub-TLV 43 and LAN End.X sub-TLV 44 and their flags (§8.1, §8.2), and SID Structure sub-sub-TLV 1
- [FRRouting 10.4 IS-IS SRv6 Documentation](https://docs.frrouting.org/en/latest/isisd.html): `segment-routing srv6`, `locator`, and `interface` (the dummy interface, `sr0` by default, which you create by hand)
- [Linux net/ipv6/seg6_local.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv6/seg6_local.c): `input_action_end_x_finish` looks up the route to `nh6`
- [FRR isisd source, isis_constants.h and isis_lsp.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): `DEFAULT_MIN_LSP_GEN_INTERVAL 30`, and `_lsp_regenerate_schedule()` waiting out that interval since the last generation
- [RFC 9352 §9](https://www.rfc-editor.org/rfc/rfc9352.html#section-9): the SID Structure sub-sub-TLV is for informational use by the control and management planes and not for forwarding at a transit node
- [RFC 5304](https://www.rfc-editor.org/rfc/rfc5304.html) and [RFC 5310](https://www.rfc-editor.org/rfc/rfc5310.html): IS-IS cryptographic authentication with HMAC-MD5, and generic cryptographic authentication with the HMAC-SHA family
- [RFC 9352 §4.1, §5, §7.2, §8](https://www.rfc-editor.org/rfc/rfc9352.html#section-5): what a missing MSD value means; why TLV 236 is preferred, why Flexible Algorithm locators stay out of it, and SIDs not installed as routes; SIDs that don't match their locator are ignored
- [RFC 8986 §4.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.2): End.X for traffic engineering, one per adjacency
- [FRR 10.4, isisd/isis_srv6.h](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_srv6.h) and [isis_cli.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_cli.c): the default MSD values and the commands that change them (read, not run)
- Live output from this lab (FRR 10.4.1, Dec 11 2026): checks polled every 2 s after Task 1's configuration (all four SRv6 nodes after 1 s, the remote locators after 33 s)
- [RFC 9352](https://www.rfc-editor.org/rfc/rfc9352.html): February 2023; front matter for the authors (Introduction)
