# Steering the area's exit with cost-aware default routes

## Scenario

`r2` and `r3` are now Level 1/Level 2 (L1/L2) border routers between Area `49.0001` and the Level 2 backbone (`49.0002`). Because `r1` only has an Attached (ATT) bit default route (`0.0.0.0/0`), outbound traffic `h1 → h2` takes the expensive north Wide Area Network (WAN) via `r2`.

The textbook fix is to leak backbone prefixes into Level 1, but FRRouting (FRR) 10.4 cannot do that. In this lab you give `r1` a better default instead, using Intermediate System to Intermediate System (IS-IS) features that FRR has: each border originates `0.0.0.0/0` into Level 1 with a metric that reflects its own backbone cost.

| Node | Role | L1 cost from `r1` | Backbone link | Default metric you set |
|------|------|-------------------|---------------|------------------------|
| `r1` | L1 (`49.0001`) | `0` | — | — |
| `r2` | L1/L2 border | `10` | `r2–r4`, metric `100` | `100` |
| `r3` | L1/L2 border | `20` | `r3–r4`, metric `10` | `10` |
| `r4` | L2 (`49.0002`) | — | — | — |

## Concepts for this lab

In the previous lab (`isis-levels-levels-and-att-bit-frr`, and reading lesson `isis-reading-levels-hierarchy`), both L1/L2 borders set `ATT = 1`, which caused `r1` to send outbound traffic over its nearest exit (`r2`, total cost `110`) instead of the fast fiber via `r3` (total cost `30`). This lab teaches the standard fix, **Request for Comments (RFC) 5302 L2→L1 route leaking** with its **Up/Down bit**, then applies the fix FRR 10.4 actually offers.

**L2→L1 route leaking with true cumulative metrics.** Before RFC 5302, multi-homed Level 1 areas had no way to avoid suboptimal exits whenever the nearest L1 border sat behind a slow backbone link. RFC 5302 solves this without flooding the entire backbone into Area `49.0001`: you select specific L2 prefixes (`192.168.2.0/24` and `10.255.0.4/32`) and leak them into Level 1 inside **Type-Length-Value (TLV) 135** carrying each border's true cumulative L2 cost:
- `r2` reaches `192.168.2.0/24` across its metric-100 WAN plus `r4`'s metric-10 Local Area Network (LAN), so `r2` would leak `192.168.2.0/24` into L1 at **metric `110`**.
- `r3` reaches `192.168.2.0/24` across its metric-10 fiber plus `r4`'s metric-10 LAN, so `r3` would leak `192.168.2.0/24` into L1 at **metric `20`**.

On `r1`, longest-prefix match would prefer the leaked `/24` over the ATT-bit `0.0.0.0/0` (which remains for any unleaked remote destinations). Level 1 Shortest Path First (SPF) then adds `r1`'s local L1 link cost to each border's advertised metric — `10 + 110 = 120` via `r2` vs `20 + 20 = 40` via `r3` — and installs `r3` as the best next hop.

**The Up/Down bit prevents inter-level loops.** Leaking routes downward introduces a subtle loop hazard whenever two borders share an L1 area. Because `r2` and `r3` are both in Area `49.0001`, `r2` hears `r3`'s leaked L1 route (`192.168.2.0/24` at metric `20`) through `r1` at a total L1 cost of `10 + 20 + 20 = 50` — cheaper than `r2`'s own L2 cost of `110`. Without loop prevention, L1→L2 propagation would make `r2` re-advertise `r3`'s L1 route right back up into Level 2, telling `r4` that `r2` has a shorter path to `r4`'s own LAN!

**RFC 5302 §2–§3** blocks that loop with the **Up/Down bit** (bit 7, the top bit of TLV 135's control byte): any prefix leaked from L2 to L1 **MUST** carry `up-down = 1`. Every L1/L2 router is strictly forbidden from advertising an `up-down = 1` prefix back up into Level 2.

```figure
type: header
title: "TLV 135 Extended IP Reachability (RFC 5305 §4), a prefix leaked from Level 2 into Level 1"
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

**What FRR 10.4 offers instead: a cost-aware default.** FRR 10.4 implements neither direction of inter-level route leaking (you will confirm it on `r2` below). What it does have is `default-information originate`: an L1/L2 router can put a real `0.0.0.0/0` prefix into its Level 1 Link State Protocol Data Unit (LSP) as an ordinary TLV 135 entry, **with a metric you choose**. If each border advertises its backbone cost as that metric (`100` on `r2`, `10` on `r3`), SPF on `r1` adds the L1 cost to each border and picks the cheaper total: `10 + 100 = 110` via `r2` against `20 + 10 = 30` via `r3`. For this destination that is what leaking would have achieved, at the price of a metric you maintain by hand.

In `show isis database detail` on `r1`, each border's LSP gains an `Extended IP Reachability: 0.0.0.0/0` line, and `show ip route 0.0.0.0/0` moves to `r3`.

## Before you start

- `isis-reading-levels-hierarchy`: route leaking, the Up/Down bit, and suboptimal exits.
- `isis-levels-levels-and-att-bit-frr`: L1/L2 border routers, the ATT bit, and suboptimal exits.

## Confirming what FRR offers and originating cost-aware defaults

First confirm the gap. FRR's `redistribute ipv4` sources are other routing protocols and tables, and `isis` is not one of them:

```bash on:r2
vtysh -c 'configure terminal' -c 'router isis core' -c 'redistribute ipv4 ?'
```

```text
  babel         Babel routing protocol (Babel)
  bgp           Border Gateway Protocol (BGP)
  connected     Connected routes (directly attached subnet or host)
  ...
  ospf          Open Shortest Path First (OSPFv2)
  rip           Routing Information Protocol (RIP)
  static        Statically configured routes
  table         Non-main Kernel Routing Table
  ...
```

So each border will originate a default with its own backbone cost instead:

```mermaid
flowchart LR
  r1["r1 (L1)"] -->|"m10"| r2["r2: 0.0.0.0/0 m100"]
  r1 -->|"m20"| r3["r3: 0.0.0.0/0 m10"]
  r2 -->|"L2 m100"| r4["r4"]
  r3 -->|"L2 m10"| r4
```

<details class="deeper"><summary>Going deeper: <code>always</code>, and what it trades away</summary>

`default-information originate ipv4 level-1` without `always` only advertises a default when the router has one in its own routing table. These containers carry a management default route through `eth0`, which says nothing about the backbone, so the lab uses `always`. The price: a border keeps advertising `0.0.0.0/0` even if it loses every Level 2 adjacency, and `r1` keeps sending traffic into it. The ATT bit does not have that problem: International Organization for Standardization (ISO) 10589 has a border set ATT only while it has a Level 2 adjacency to another area. In production you would tie the default to a real backbone route with a `route-map` instead of `always`.

</details>

```show
title: Cost-aware defaults move h1 → h2 onto the south exit
text: After Task 1, r2 originates 0.0.0.0/0 at metric 100 and r3 at metric 10, so r1 picks r3 (20 + 10 = 30) over r2 (10 + 100 = 110).
simulate:
  - {from: r2, to: r1, label: "L1 LSP: 0.0.0.0/0 m100", at: 0, color: "#2b8a3e"}
  - {from: r3, to: r1, label: "L1 LSP: 0.0.0.0/0 m10", at: 0.1, color: "#2b8a3e"}
  - {path: [h1, r1, r3, r4, h2], label: "h1 → h2 via r3", at: 1.5, color: "#e8590c"}
```

**Predict.** Before applying Task 1, predict the total metric `r1` will compute for `0.0.0.0/0` via `r2` and via `r3`, and whether the ATT-bit default (metric `10` via `r2`) will still win.

**Task 1.** On **both** `r2` and `r3`, originate a default route into Level 1, with metric `100` on `r2` and `10` on `r3`:

```on:r2
configure terminal
router isis core
 default-information originate ipv4 level-1 always metric 100
exit
end
```

```on:r3
configure terminal
router isis core
 default-information originate ipv4 level-1 always metric 10
exit
end
```

```vendors
ios-xe:
  cmd: |
    router isis core
     redistribute isis ip level-2 into level-1 route-map LEAK-L2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/configuration/xe-16/isis-xe-16-book.html
eos:
  cmd: |
    router isis core
     redistribute isis level-2 into level-1 route-map LEAK-L2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Both vendor tabs show real L2→L1 leaking, for comparison. Inspect `r1`'s Level 1 Link-State Database (LSDB) and its new default route:

```on:r1
show isis database detail
show ip route 0.0.0.0/0
```

```text
r2.00-00                  106   0x00000003  0x9e1d    1152    1/0/0
  Hostname: r2
  Extended Reachability: 0000.0000.0001.00 (Metric: 10)
  Extended IP Reachability: 10.0.1.0/31 (Metric: 10)
  Extended IP Reachability: 10.255.0.2/32 (Metric: 10)
  Extended IP Reachability: 10.0.3.0/31 (Metric: 100)
  Extended IP Reachability: 0.0.0.0/0 (Metric: 100)
r3.00-00                  106   0x00000003  0xc192    1179    1/0/0
  Hostname: r3
  Extended Reachability: 0000.0000.0001.00 (Metric: 20)
  Extended IP Reachability: 10.0.2.0/31 (Metric: 20)
  Extended IP Reachability: 10.255.0.3/32 (Metric: 10)
  Extended IP Reachability: 10.0.4.0/31 (Metric: 10)
  Extended IP Reachability: 0.0.0.0/0 (Metric: 10)

Routing entry for 0.0.0.0/0
  Known via "isis", distance 115, metric 30, best
  * 10.0.2.1, via eth2, weight 1
```

`show isis route` on `r1` shows the same choice from SPF's point of view: `0.0.0.0/0  IP TE  30  r3  eth2`.

### What happened

Each border's Level 1 LSP now carries an explicit `0.0.0.0/0` with a metric. `r1` ran SPF over those prefixes like any other: `20 + 10 = 30` via `r3` against `10 + 100 = 110` via `r2`. The ATT bit is still set on both borders (`1/0/0`), but `r1` no longer uses it: with a real default prefix in its Level 1 database, FRR installs that instead of the ATT-derived default. Outbound traffic now leaves through `r3`. The return path is still broken (`r4` has no route to `192.168.1.0/24`), which the next lab fixes.

> **Think about it:** You typed the metrics `100` and `10` by hand. What happens to `r1`'s exit if someone later changes the `r3–r4` metric to `200` and forgets the default metric on `r3`? How would RFC 5302 leaking have avoided that?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-levels-route-leaking-frr
```

Then continue with **Next lab ▶**.

## Security lens

- Any L1 router that originates `0.0.0.0/0` with a low metric attracts all of the area's outbound traffic, and with `always` it keeps doing so even when it has no path to the backbone.
- Notice it: `show isis database detail` on `r1` shows `0.0.0.0/0` in an unexpected LSP, or `show ip route 0.0.0.0/0` moves to a router that is not a border.
- Stop it: authenticate L1 LSPs (RFC 5304), and tie each border's default to a real backbone route with a `route-map` rather than `always`.

## Further consideration

1. Many Internet Service Providers (ISPs) run flat Level 2 across hundreds of routers instead of L1/L2 plus leaking. When does an L1/L2 hierarchy still pay for itself, and why does Segment Routing need loopback `/32`s leaked across levels?
2. Why does RFC 5302 forbid announcing an `up/down = 1` prefix from L1 back into L2 even when the L1 path cost looks lower than the direct L2 path?

## Implementation notes

- **No inter-level route leaking in FRR 10.4.1.** The original version of this lab leaks `192.168.2.0/24` and `10.255.0.4/32` from Level 2 into Level 1 and shows the Up/Down bit on the leaked prefixes. FRR 10.4.1 has no command for that (`redistribute ipv4` has no `isis` source, and `router isis` has no `leak` command), so this lab teaches leaking in the text and fixes the exit with `default-information originate ... metric` instead.
- With a real `0.0.0.0/0` prefix in its Level 1 LSDB, FRR on `r1` installed that prefix and no longer used the ATT-bit default, even though both borders still set ATT.

## Reference

- [RFC 5302 §2–§3](https://www.rfc-editor.org/rfc/rfc5302#section-2): Domain-wide prefix distribution (L2→L1 leaking), Up/Down bit semantics, and inter-level loop prevention
- [RFC 1195 §3.2](https://www.rfc-editor.org/rfc/rfc1195#section-3.2): Level 1 default routing toward attached L1/L2 routers
- [FRRouting IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `default-information originate`, `attached-bit`, `redistribute`
