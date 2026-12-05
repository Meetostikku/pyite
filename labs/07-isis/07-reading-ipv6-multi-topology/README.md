# IPv6 and Multi-Topology IS-IS

When Internet Protocol version 6 (IPv6) arrived, Open Shortest Path First (OSPF) had to be rebuilt as a new protocol (OSPFv3) because OSPFv2 was hard-wired to Internet Protocol version 4 (IPv4) packets and fixed Link-State Advertisement (LSA) formats. Intermediate System to Intermediate System (IS-IS) already ran directly on Layer 2 and packed data into extensible Type-Length-Value (TLV) blocks. Adding IPv6 took just a few new TLVs — yet the first design hid a dangerous operational trap that led to **Multi-Topology IS-IS**.

## Single-topology IPv6 IS-IS (RFC 5308)

**Request for Comments (RFC) 5308** added IPv6 to IS-IS with three pieces:
- **TLV 129 (*Protocols Supported*, RFC 5308 §4):** routers add Network Layer Protocol Identifier (NLPID) `0x8e` (IPv6) alongside `0xcc` (IPv4) in their Intermediate System Hellos (IIHs) and Link State Protocol Data Units (LSPs).
- **TLV 232 (*IPv6 Interface Address*, RFC 5308 §3):** carried inside IIHs with the router's **link-local** (`fe80::...`) address so neighbors can compute IPv6 next hops, and inside LSPs with global interface addresses. Using link-local next hops means IS-IS can route IPv6 cleanly even on unnumbered core links.
- **TLV 236 (*IPv6 Reachability*, RFC 5308 §2):** advertises attached IPv6 prefixes with a 32-bit metric, an Up/Down bit, and an External flag.

```figure
type: header
title: "TLV 236 IPv6 Reachability (RFC 5308 §2), one prefix entry"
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

Look closely at what RFC 5308 did *not* add: a separate neighbor-link TLV for IPv6. In **single-topology** mode, IPv4 and IPv6 share **one single Shortest Path First (SPF) tree** calculated purely from **TLV 22 (*Extended IS Reachability*)**.

### The congruent-topology trap (the blackhole)

Sharing one SPF tree works fine if — and only if — every router and every link in the domain runs both IPv4 and IPv6 with identical metrics (**congruent topologies**, RFC 5308 §5).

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

Worse still, vendors disagree on edge cases under single-topology: Nokia Service Router Linux (SR Linux) follows RFC 5308 §5 strictly and blackholes the IPv6 route, whereas FRRouting (FRR) prunes non-IPv6 nodes (missing NLPID `0x8e`) from its IPv6 SPF. Mixing the two produces an asymmetric blackhole where one direction routes south and the other drops packets.

## Multi-Topology IS-IS (RFC 5120)

**RFC 5120** (*M-ISIS: Multi Topology Routing in IS-IS*) solves the blackhole permanently by letting a single IS-IS instance maintain **separate link graphs and run independent SPF calculations**, each tagged with a 12-bit **Multi-Topology ID (MT-ID)**.

**MT-ID 0 (`standard` / IPv4 unicast)** uses classic TLV 22 and TLV 135. Every IPv4 router (`r1`, `r2`, `r3`, `r4`) participates automatically with zero changes needed on legacy IPv4-only routers like `r2`.

**MT-ID 2 (`ipv6-unicast`)** builds an independent IPv6 topology using three new MT-tagged TLVs:
- **TLV 229 (*Multi-Topology*, RFC 5120 §7.1):** carried in IIHs and LSP fragment 0, announcing which MT-IDs this router supports on each link (`MT 0`, `MT 2`).
- **TLV 222 (*MT Intermediate Systems*, RFC 5120 §7.2):** carries neighbor links and **separate 24-bit metrics** tagged with `MT-ID 2`. A router advertises a neighbor in TLV 222 only if *both* ends announced `MT-ID 2` in their Hellos' TLV 229.
- **TLV 237 (*MT IPv6 Reachability*, RFC 5120 §7.4):** replaces TLV 236, binding IPv6 prefixes explicitly to `MT-ID 2`.

```figure
type: header
title: "TLV 222 MT Intermediate Systems (RFC 5120 §7.2), one neighbor entry"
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

## Independent metrics and migration hazards

Because TLV 222 carries its own 24-bit metric independent of TLV 22, platforms that support per-topology metrics (such as SR Linux) let you assign different costs to IPv4 and IPv6 on the very same cable — for example, keeping `r1–r3` at metric `50` for IPv4 (MT 0) while lowering it to metric `10` for IPv6 (MT 2).

**What goes wrong:**
- **TLV 236 vs TLV 237 incompatibility:** A router running strict single-topology reads only TLV 236; a router running strict MT-ID 2 reads only TLV 237. Flipping half a network to MT-ID 2 drops IPv6 between the two halves. In production, **RFC 5120 §9** defines **transition mode**: routers temporarily advertise *both* TLV 236 and TLV 237 while every node is migrated, then disable single-topology once every router speaks MT-ID 2.
- **Incongruent security paths:** When IPv4 crosses `r2` and IPv6 crosses `r3`, a firewall or monitoring tap sitting only on `r2` never sees IPv6 traffic. Always check both `traceroute` and `traceroute -6` in dual-stack networks.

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

   IPv6 routing breaks between them: `r1` advertises IPv6 prefixes in TLV 237 and looks for TLV 229/222 neighbors, while `r3` only advertises TLV 236 and has no TLV 229. RFC 5120 §9 transition mode bridges this gap during live migrations.

   </details>

## Where you'll see this

- `isis-ipv6-multi-topology-single-topology-blackhole`: reproducing the RFC 5308 blackhole on SR Linux and observing FRR's pruning difference.
- `isis-ipv6-multi-topology-multi-topology-mt2`: migrating to RFC 5120 MT-ID 2 (TLVs 229, 222, 237) so IPv4 crosses `r2` while IPv6 crosses `r3`.
- `isis-ipv6-multi-topology-independent-ipv6-metrics`: tuning TLV 222 IPv6 metric independently of TLV 22 IPv4 metric on SR Linux.
