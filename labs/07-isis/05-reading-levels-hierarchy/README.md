# IS-IS hierarchy: levels, areas, ATT bit, leaking, and summarization

In a flat link-state network, every link flap anywhere floods a Link State Protocol Data Unit (LSP) to every router and triggers Shortest Path First (SPF) everywhere. To scale beyond a single flooding domain, Intermediate System to Intermediate System (IS-IS) splits a network into a two-tier hierarchy: **Level 1 (L1)** local areas connected by a **Level 2 (L2)** backbone (Request for Comments, RFC 1195 §3.2 & §4).

## Two levels and link-based area borders

In Open Shortest Path First (OSPF), area borders run *through* an Area Border Router (ABR): one interface belongs to Area 0 and another belongs to Area 1. IS-IS works differently. Every router's **Network Entity Title (NET)** assigns the *entire router* to an Area Address (for example, `49.0001`), so **area boundaries sit on the links between routers**, not inside a router.

Each IS-IS router operates in one of three roles:
- **Level 1 (L1) router:** routes strictly inside its own area. It maintains only an L1 Link-State Database (LSDB) and knows nothing about other areas.
- **Level 2 (L2) router:** forms the inter-area backbone. It maintains only an L2 LSDB and learns routes from every area.
- **Level 1/Level 2 (L1/L2) border router:** runs **two completely separate LSDBs and two independent SPF runs** — one for its local L1 area and one for the L2 backbone.

```mermaid
flowchart TD
  subgraph A1["Area 49.0001 (L1)"]
    r1["r1 (L1)"] ---|"L1 m10"| r2["r2 (L1/L2)"]
    r1 ---|"L1 m20"| r3["r3 (L1/L2)"]
  end
  subgraph A2["Area 49.0002 (L2 backbone)"]
    r4["r4 (L2)"]
  end
  r2 ---|"L2 m100 (border link)"| r4
  r3 ---|"L2 m10 (border link)"| r4
```

Which adjacencies form depends on both the routers' levels and whether their Area Addresses match:

| Router A | Router B | Area Addresses match? | Adjacency formed |
|---|---|---|---|
| L1 | L1 or L1/L2 | **Must match** | Level 1 only |
| L2 | L2 or L1/L2 | Not required | Level 2 only |
| L1/L2 | L1/L2 | Yes (same area) | Both L1 and L2 (unless restricted per interface) |
| L1/L2 | L1/L2 | No (different areas) | Level 2 only |
| L1 | L2 | Any | **None** (incompatible levels) |

Notice the key rule: **Level 1 requires a matching Area Address; Level 2 ignores Area Addresses** so the backbone can stitch different areas together. Just like OSPF Area 0, the L2 backbone must remain contiguous — every L2 and L1/L2 router must be able to reach every other L2 router without crossing an L1-only router.

## Automatic L1→L2 propagation and the Attached (ATT) bit

By default, prefix flow across levels is one-way:
- **L1 → L2 is automatic:** an L1/L2 border takes every Internet Protocol (IP) prefix it learned in its L1 LSDB and advertises it into its L2 LSP (Type-Length-Value, TLV 135) with its cumulative L1 metric. Backbone routers like `r4` therefore know every L1 subnet and its exact cost through each border.
- **L2 → L1 does NOT happen by default:** L1 areas behave like OSPF totally stubby areas. An L1 router like `r1` never receives individual L2 prefixes.

How, then, does `r1` reach destinations outside Area `49.0001`? International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.2.9 (RFC 1142 §7.2.9) defines the **Attached (ATT) bit** in the flags byte of every Level 1 LSP header (`P | ATT | Overload (OL) | IS Type`).

```figure
type: header
title: "LSP flags byte (ISO/IEC 10589), in a Level 1 LSP from an attached router"
width: 8
fields:
  - {name: "Partition Repair", short: "P", bits: 1, about: "Whether the router supports repairing a partitioned Level 1 area"}
  - {name: "ATT Error", bits: 1, about: "Attached via the error metric; IP routers do not use it"}
  - {name: "ATT Expense", bits: 1, about: "Attached via the expense metric; IP routers do not use it"}
  - {name: "ATT Delay", bits: 1, about: "Attached via the delay metric; IP routers do not use it"}
  - {name: "ATT Default", bits: 1, value: 1, highlight: true, about: "Attached via the default metric: this router reaches other areas through Level 2"}
  - {name: "LSP Database Overload", short: "OL", bits: 1, about: "Overload: other routers must not send transit traffic through this router"}
  - {name: "IS Type", bits: 2, about: "Level of the originating router: 1 means Level 1, 3 means Level 2"}
```

An L1/L2 router sets `ATT = 1` (specifically the Default-metric ATT bit, `attached-default`) in its L1 LSP **if and only if it has an active Level 2 adjacency to a router in a different Area Address**. When `r1` runs L1 SPF and sees one or more L1 LSPs with `ATT = 1`, `r1` automatically generates a default route (`0.0.0.0/0`) pointing to its **nearest `ATT = 1` border router** by L1 cost.

### The suboptimal exit problem

Relying solely on the ATT bit is like taking whichever highway on-ramp is closest to your house without checking whether that highway is backed up for ten miles. Look at our diagram above.

Inside Area `49.0001`, `r2` is closer to `r1` (`L1 metric 10`) than `r3` (`L1 metric 20`). Both `r2` and `r3` have L2 adjacencies to `r4` (Area `49.0002`), so both set `ATT = 1`. `r1` installs `0.0.0.0/0` via `r2` because `10 < 20`, with **no visibility** into the L2 backbone metrics beyond `r2` and `r3`.

On the backbone, however, `r2–r4` is a slow backup Wide Area Network (WAN) link (`L2 metric 100`), while `r3–r4` is fast fiber (`L2 metric 10`). Outbound traffic `r1 → r4` takes the slow north path (`10 + 100 + 10 = 120`), while return traffic `r4 → r1` — which sees exact L1→L2 metrics — takes the fast south path (`10 + 20 + 10 = 40`).

That asymmetry and suboptimal exit happen in every multi-homed L1 area that relies on the ATT bit alone.

## Fixing suboptimal exits: RFC 5302 L2→L1 route leaking

To give `r1` visibility into true end-to-end costs without flooding the entire backbone into L1, **RFC 5302** (*Domain-Wide Prefix Distribution with Two-Level IS-IS*) lets L1/L2 border routers **leak** selected L2 prefixes down into Level 1 inside TLV 135, carrying their real cumulative L2 metrics.

Worked example for prefix `192.168.2.0/24` (metric `10` on `r4`):
- `r2` learns `192.168.2.0/24` in L2 at cost `100 + 10 = 110`, and leaks it into L1 with `metric = 110`.
- `r3` learns `192.168.2.0/24` in L2 at cost `10 + 10 = 20`, and leaks it into L1 with `metric = 20`.
- `r1` computes two L1 paths to `192.168.2.0/24`: via `r2` (`10 + 110 = 120`) vs via `r3` (`20 + 20 = 40`).
- Longest-prefix match prefers the leaked `/24` over the ATT-bit `0.0.0.0/0`, and L1 SPF picks `r3` (cost `40`) — making forward and return paths both optimal and symmetric!

### The Up/Down bit: stopping inter-level loops

Leaking L2 routes into an area with two L1/L2 borders creates an immediate loop hazard. Because `r2` and `r3` share Area `49.0001`, `r2` receives `r3`'s leaked L1 LSP for `192.168.2.0/24`. Look at `r2`'s cost comparison:
- `r2`'s direct L2 path to `r4`: `100 + 10 = 110`.
- `r2`'s L1 path through `r1` and `r3`: `10 (r2→r1) + 20 (r1→r3) + 20 (r3's leaked metric) = 50`.

Without loop prevention, `r2` would prefer the cheaper L1 route (`50 < 110`), install it, and — because L1→L2 propagation is automatic — re-advertise `192.168.2.0/24` **right back up into Level 2**, creating an inter-level routing loop!

**RFC 5302 §2–§3** stops this with a single flag: the **Up/Down bit** (bit 7, the top bit of TLV 135's prefix-length/control byte).

```figure
type: header
title: "TLV 135 Extended IP Reachability (RFC 5305 §4), one prefix entry"
fields:
  - {name: "Type", bits: 8, value: "135"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow; the prefix entry below can repeat"}
  - {name: "Metric", bits: 32, about: "Cost to reach the prefix"}
  - {name: "Up/Down", bits: 1, highlight: true, about: "Set when the prefix was leaked down from Level 2 into Level 1"}
  - {name: "Sub-TLV Present", bits: 1, about: "Set when sub-TLVs follow the prefix"}
  - {name: "Prefix Length", bits: 6, about: "Number of bits in the prefix"}
  - {name: "Prefix", bytes: "0-4", about: "Just enough bytes to hold the prefix length"}
  - {name: "Sub-TLVs Length", bits: 8, about: "Present only when Sub-TLV Present is 1"}
  - {name: "Sub-TLVs", bytes: var, about: "Optional extra attributes of the prefix"}
```

```mermaid
flowchart LR
  L2["L2 Backbone<br/>192.168.2.0/24"] -->|"r3 leaks L2->L1<br/>sets Up/Down = 1"| L1["Area 49.0001 (L1)<br/>r1 sees cost 40"]
  L1 -->|"r2 hears Up/Down = 1"| BLOCK["RFC 5302 Rule:<br/>NEVER re-advertise<br/>Up/Down = 1 to L2"]
```

The rule is ironclad:
1. Any prefix leaked from Level 2 down into Level 1 **MUST** have `Up/Down = 1` (meaning "this route has already travelled down"). Modern routers also attach the RFC 7794 **Re-advertisement Flag (`R-flag`)** sub-TLV.
2. An L1/L2 router **MUST NEVER** advertise a prefix with `Up/Down = 1` back up into Level 2.
3. In addition, an L1/L2 router prefers native L2 routes over L1 `Up/Down = 1` routes when deciding what to advertise into L2.

## L1→L2 area summarization

The main reason to run Level 1 areas in the first place is to hide local subnet churn from the Level 2 backbone. Without summarization, every `/24` or `/30` inside Area `49.0001` is advertised individually into L2; if one access link flaps, every backbone router runs SPF.

**L1→L2 summarization** (RFC 1195 §3.2) configures an aggregate prefix (for example, `192.168.0.0/23`) on the L1/L2 border routers:
- As long as at least one matching component prefix (`192.168.1.0/24`) exists in the L1 LSDB, the border suppresses the individual `/24`s in L2 and advertises only `192.168.0.0/23`.
- The summary inherits the **lowest L1 metric** among its active component prefixes (`20` on `r2`, `30` on `r3`).
- Backbone router `r4` compares `100 + 20 = 120` via `r2` against `10 + 30 = 40` via `r3` and still chooses the optimal path.

**What goes wrong with summarization:**
- **Asymmetric configuration:** If `r2` summarizes to `192.168.0.0/23` while `r3` forgets and keeps advertising `192.168.1.0/24`, longest-prefix match forces all backbone traffic through `r3` regardless of metrics. Always configure identical summaries on every border of an area.
- **Unallocated space loops:** If traffic arrives at `r2` for an unused address inside `192.168.0.0/23` (say `192.168.0.55`) and `r2` does not install a **discard (null) route** for the summary, `r2` can bounce packets back onto a default route until Time to Live (TTL) expires.
- **Partitioned L1 area:** If an L1 area splits into two disconnected halves behind `r2` and `r3` (with no direct L1 link between them), both borders may still advertise the same summary `192.168.0.0/23` into L2 — causing backbone routers to blackhole traffic sent to the wrong half. Production designs always interconnect redundant L1/L2 borders inside L1.

## Check your understanding

1. Router `r1` is `L1` in Area `49.0001`, `r2` is `L1/L2` in Area `49.0001`, and `r4` is `L2` in Area `49.0002`. Which level(s) of adjacency form on `r1–r2`, `r2–r4`, and what would happen if `r1` were accidentally placed in Area `49.0002`?

   <details class="deeper"><summary>Answer</summary>

   `r1–r2` forms Level 1 only (matching Area `49.0001`). `r2–r4` forms Level 2 only (L2 ignores Area IDs). If `r1` were placed in Area `49.0002`, `r1–r2` would fail to form an adjacency because Level 1 requires matching Area Addresses.

   </details>

2. An L1/L2 router in Area `49.0001` has an active L2 adjacency to another L1/L2 router that is *also* in Area `49.0001`, and no other L2 neighbors. Will it set the ATT bit in its L1 LSP?

   <details class="deeper"><summary>Answer</summary>

   No. ISO/IEC 10589 §7.2.9 specifies that an L1/L2 router sets `ATT = 1` only when it has a Level 2 adjacency to a router in a *different* Area Address.

   </details>

3. Why does RFC 5302 require setting the Up/Down bit (`1`) on every prefix leaked from L2 into L1?

   <details class="deeper"><summary>Answer</summary>

   In a multi-homed L1 area, a second L1/L2 border might hear the leaked prefix over L1 at a lower cost than its own L2 path. Without `Up/Down = 1`, automatic L1→L2 propagation would re-advertise that prefix back into L2, causing an inter-level routing loop.

   </details>

4. Border `r2` summarizes Area `49.0001` as `192.168.0.0/23`, while border `r3` accidentally omits the summary and advertises `192.168.1.0/24`. Which border will backbone router `r4` use for `192.168.1.10`, even if `r2` has a lower metric?

   <details class="deeper"><summary>Answer</summary>

   `r3`. Longest-prefix match always beats Interior Gateway Protocol (IGP) metric, so `192.168.1.0/24` via `r3` wins over `192.168.0.0/23` via `r2`.

   </details>

## Where you'll see this

- `isis-levels-levels-and-att-bit`: configuring L1/L2 borders, verifying the ATT-bit default route, and observing the suboptimal north exit.
- `isis-levels-route-leaking`: RFC 5302 L2→L1 leaking with `up-down true` and verifying loop prevention on the backbone.
- `isis-levels-area-summarization`: L1→L2 summarization into `192.168.0.0/23` on both borders.
- `isis-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
