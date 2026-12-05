# TI-LFA: bridging P-space and Q-space

## Scenario

Six Free Range Routing (FRR) routers form an asymmetric metro ring linking Site A (`h1`) on `r1` to Site B (`h2`) on `r3`. Every ring link has Intermediate System to Intermediate System (IS-IS) metric `10` except `r4–r5`, which has metric `100` to keep bulk traffic on the north path (`r1–r2–r3`, cost `20`).

IS-IS Level 2, Segment Routing over Multiprotocol Label Switching (SR-MPLS) with Segment Routing Global Block (SRGB) `16000–23999` and Segment Identifiers (SIDs), and internal Border Gateway Protocol (iBGP) between `r1` and `r3` are up. No Fast Reroute is configured yet; here you see why older backup methods give `0%` loopback coverage, then deploy Topology-Independent Loop-Free Alternate (TI-LFA) to reach `100%`.

| Node | Role | Loopback | Node-SID | Ring interfaces (metric) |
|------|------|----------|----------|--------------------------|
| `r1` | Edge · Point of Local Repair (PLR) | 10.255.0.1/32 | `1` (`16001`) | `eth1` → `r2` (10), `eth2` → `r6` (10) |
| `r2` | North transit | 10.255.0.2/32 | `2` (`16002`) | `eth1` → `r1` (10), `eth2` → `r3` (10) |
| `r3` | Edge (Site B) | 10.255.0.3/32 | `3` (`16003`) | `eth1` → `r2` (10), `eth2` → `r4` (10) |
| `r4` | South-east (Q-node) | 10.255.0.4/32 | `4` (`16004`) | `eth1` → `r3` (10), `eth2` → `r5` (**100**) |
| `r5` | South (P-node) | 10.255.0.5/32 | `5` (`16005`) | `eth1` → `r4` (**100**), `eth2` → `r6` (10) |
| `r6` | South-west | 10.255.0.6/32 | `6` (`16006`) | `eth1` → `r5` (10), `eth2` → `r1` (10) |

## Before you start

- `srmpls-reading-fast-reroute`: classic LFA inequality, P-space and Q-space, reverse Shortest Path First (SPF), and TI-LFA repair-list construction.
- `srmpls-segment-routing-php-flags`: IS-IS Segment Identifiers (SIDs) — Node-SIDs and local Adjacency-SIDs (Adj-SIDs) — and Multiprotocol Label Switching (MPLS) Label Forwarding Information Base (LFIB) tables.

## Concepts for this lab

**Why Internet Protocol (IP) Fast Reroute exists.** When a backbone link fails, global Interior Gateway Protocol (IGP) convergence requires four sequential steps: detecting link loss, flooding a new Link State Protocol Data Unit (LSP) across the domain, running Shortest Path First (SPF) on every router, and reprogramming every Forwarding Information Base (FIB). That cycle takes hundreds of milliseconds to seconds, dropping voice, video, and financial flows. **IP Fast Reroute (IP-FRR)** eliminates that wait by having the router directly attached to the failed link — the **Point of Local Repair (PLR)** (`r1`) — pre-compute a loop-free backup path *before* anything breaks and switch traffic onto it locally the instant the link goes down.

**Classic Loop-Free Alternate (LFA, Request for Comments, RFC 5286 §3.1).** The simplest backup is sending packets to another directly connected neighbor `N`. Neighbor `N` is a valid loop-free alternate for PLR `S` and destination `D` only if it satisfies the strict inequality `Distance(N, D) < Distance(N, S) + Distance(S, D)`. If that inequality is false (even equal), `N`'s own shortest path to `D` goes right back through `S`, creating a forwarding micro-loop. On our asymmetric ring (`r4–r5` has metric `100`, all other links `10`), test `r1 → r3` when `r1–r2` fails: `r6`'s shortest path to `r3` is `r6–r1–r2–r3` (cost `30`, far cheaper than `r6–r5–r4–r3` at cost `120`). Because `Distance(r6, r3) = 30`, `Distance(r6, r1) = 10`, and `Distance(r1, r3) = 20`, `30 < 10 + 20` is **false** — `r6` would bounce packets right back to `r1`, leaving classic LFA with **`0%` loopback coverage**.

**P-space, Extended P-space, Q-space, and Remote LFA (RFC 7490).** When no direct neighbor is loop-free, the PLR computes two node sets relative to the failed link `r1–r2`:

- **P-space and Extended P-space (`P'`):** routers reachable from `r1` (or from backup neighbor `r6`) using normal shortest paths that never cross `r1–r2`. On this ring, `r1` can reach `r6` (cost `10`) and `r5` (cost `20`) without crossing `r1–r2`, so `P' = {r6, r5}`. It cannot reach `r4` cleanly because the shortest path to `r4` goes north (`r1–r2–r3–r4`, cost `30` vs south `120`).
- **Q-space (`Q`):** routers whose own normal shortest paths to destination `r3` do not cross `r1–r2`, computed by running a **reverse SPF** rooted at `r3`. Here `Q = {r2, r3, r4}`, because `r4` goes directly to `r3` (cost `10`), whereas `r5` prefers `r5–r6–r1–r2–r3` (cost `40`) over `r5–r4–r3` (cost `110`).

**Remote LFA (rLFA)** tunnels traffic to a **P-space and Q-space intersection (PQ) node** in `P' ∩ Q` so one tunnel label carries packets out of the looping zone. Here `{r6, r5} ∩ {r2, r3, r4} = ∅`: the high-metric `r4–r5` link separates P-space from Q-space, so no PQ node exists and rLFA also gives **`0%` loopback coverage**.

**TI-LFA step by step (RFC 9855 §4–§6).** TI-LFA achieves `100%` coverage in any connected topology in three steps:

1. **Compute the post-convergence path:** remove `r1–r2` from the Link-State Database (LSDB) and run SPF to find the exact path IS-IS will use after convergence (`r1 → r6 → r5 → r4 → r3`).
2. **Find the P-node and Q-node on that path:** locate the farthest node in Extended P-space (`r5`, the P-node) and the first node in Q-space (`r4`, the Q-node).
3. **Push a minimal repair list:** stack `[16005, Adj-SID(r5→r4)]` ahead of the destination's Node-SID (`16003`). Label `16005` steers packets to `r5` (popped by Penultimate Hop Popping, PHP, at `r6`); `Adj-SID(r5→r4)` forces `r5` across the metric-100 link into Q-space `r4` even before `r5` knows `r1–r2` failed; and `16003` delivers the packet from `r4` to `r3`.

```mermaid
flowchart LR
  R1["r1 (PLR)<br/>push [16005, Adj, 16003]"] --> R6["r6 (P-space)<br/>PHP 16005"]
  R6 --> R5["r5 (P-node)<br/>pop Adj(r5->r4)"]
  R5 -->|"metric 100 bridge"| R4["r4 (Q-node)<br/>PHP 16003"]
  R4 --> R3["r3 (Dest)<br/>IPv4 delivery"]
```

Because traffic moves immediately onto the post-convergence path, it never shifts a second time when IS-IS finishes converging. In FRR, `show isis fast-reroute summary` reports coverage across four priority buckets (`Critical`, `High`, `Medium` for `/32` loopbacks, `Low` for `/31` links), and `show isis route backup` lists each protected prefix's post-convergence metric, backup interface/nexthop, and top-to-bottom repair label stack. See `srmpls-reading-fast-reroute` for the full derivation.

## Why LFA and Remote LFA fail — and how TI-LFA fixes it

Compare how the three IP-FRR mechanisms behave on this ring for `r1 → r3` (`10.255.0.3/32`) when `r1–r2` fails:

```text
Post-convergence path (r1–r2 removed):  r1 ──► r6 ──► r5 ══(metric 100)══► r4 ──► r3
                                         └──── P-space ───┘   Adj-SID     └─ Q-space ─┘
```

For `r3` (`10.255.0.3/32`), `r1` pushes three labels: **`16005`** (Node-SID of P-node `r5`, popped at `r6` by Penultimate Hop Popping, PHP), **`Adj-SID(r5→r4)`** (forces `r5` across the metric-100 link into Q-space `r4`), and **`16003`** (Node-SID of `r3`, which `r4` already forwards straight to `r3`).

| Method | RFC | Backup mechanism | Loopback coverage | Post-convergence path? |
|--------|-----|------------------|-------------------|------------------------|
| Classic LFA | RFC 5286 | Single adjacent neighbor | `0 / 5` (`0.00%`) | Not guaranteed |
| Remote LFA | RFC 7490 | 1 tunnel label to PQ node (`P ∩ Q`) | `0 / 5` (`0.00%`) | Not guaranteed |
| **TI-LFA** | **RFC 9855** | **Node-SID (P) + Adj-SID(s) + Dest SID** | **`5 / 5` (`100.00%`)** | **Yes — always** |

```show
title: TI-LFA 3-label repair stack around r1–r2 failure
text: Simulate shows r1 pushing [16005, Adj(r5→r4), 16003] to bridge P-space (r5) to Q-space (r4) along the exact post-convergence path.
live: {link: "r1:eth2", filter: "mpls", match: "Echo", label: "MPLS on r1–r6", color: "#2b8a3e"}
simulate:
  - {from: r1, to: r2, label: "r1–r2 LINK DOWN", at: 0, color: "#c92a2a"}
  - {from: r1, to: r6, label: "PUSH [16005, Adj, 16003]", at: 0.8, color: "#2b8a3e"}
  - {from: r6, to: r5, label: "PHP 16005 → [Adj, 16003]", at: 1.6, color: "#2b8a3e"}
  - {from: r5, to: r4, label: "POP Adj → [16003]", at: 2.4, color: "#2b8a3e"}
  - {from: r4, to: r3, label: "PHP 16003 → IPv4", at: 3.2, color: "#2b8a3e"}
```

Optionally verify classic LFA's `0.00%` loopback coverage on `r1` first (`isis fast-reroute lfa` on `eth1` and `eth2`, then `show isis fast-reroute summary` — all 5 `Medium`-priority loopbacks stay `Unprotected`).

**Predict.** When you enable `isis fast-reroute ti-lfa` on `r1`'s `eth1` and `eth2`, what will the backup label stack for `10.255.0.4/32` (`r4`) look like compared to `10.255.0.3/32` (`r3`)? Why does `r4` need only two labels instead of three?

**Task 1.** Enable TI-LFA on `eth1` and `eth2` on both `r1` and `r3` (removing classic LFA on `r1` if you tested it):

```on:r1
configure terminal
interface eth1
 no isis fast-reroute lfa
 isis fast-reroute ti-lfa
exit
interface eth2
 no isis fast-reroute lfa
 isis fast-reroute ti-lfa
exit
end
```

```vendors
ios-xr:
  cmd: |
    router isis core
     interface GigabitEthernet0/0/0/1
      address-family ipv4 unicast
       fast-reroute per-prefix
       fast-reroute per-prefix ti-lfa
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/24xx/configuration/guide/b-segment-routing-cg-ncs5500-24xx/configuring-topology-independent-loop-free-alternate.html
junos:
  cmd: |
    set protocols isis backup-spf-options use-post-convergence-lfa
    set protocols isis backup-spf-options use-source-packet-routing
    set protocols isis interface ge-0/0/1.0 level 2 post-convergence-lfa
  doc: https://apps.juniper.net/feature-explorer/feature/5767
sros:
  cmd: |
    configure router isis loopfree-alternates ti-lfa
  doc: https://documentation.nokia.com/sar-gen-2/26-7/7705-sar/books/segment-routing-pce-user/segment-rout-with-mpls-data-plane-sr-mpls.html
```

```on:r3
configure terminal
interface eth1
 isis fast-reroute ti-lfa
exit
interface eth2
 isis fast-reroute ti-lfa
exit
end
```

Wait 2–3 seconds for Shortest Path First (SPF) recalculation, then inspect `r1`'s protection summary, backup table, and `r5`'s Adj-SIDs:

```on:r1
show isis fast-reroute summary
show isis route backup
show isis database detail r5.00-00
```

```vendors
ios-xr:
  cmd: |
    show isis fast-reroute summary
    show isis fast-reroute 10.255.0.3/32 detail
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/24xx/configuration/guide/b-segment-routing-cg-ncs5500-24xx/configuring-topology-independent-loop-free-alternate.html
```

Protection coverage reaches **`100.00%` (`11/11` prefixes)**, and `show isis route backup` shows the exact repair stacks:

```text
 Prefix         Metric  Interface  Nexthop   Label(s)
 ---------------------------------------------------------------
 10.255.0.2/32  150     eth2       10.0.6.0  16005/15001/16002
 10.255.0.3/32  140     eth2       10.0.6.0  16005/15001/16003
 10.255.0.4/32  130     eth2       10.0.6.0  16005/15001
 10.255.0.5/32  140     eth1       10.0.1.1  16004/15001
 10.255.0.6/32  150     eth1       10.0.1.1  16004/15001/16006
```

### What happened

Reading the two `show` tables confirms every detail of the TI-LFA calculation:

- **`show isis fast-reroute summary`** groups protected prefixes into four priority buckets (`Critical`, `High`, `Medium`, `Low`) plus `Total`. By default FRR classifies `/32` router loopbacks (`5` remote loopbacks) as **`Medium`** priority and transit `/31` links (`6` ring links) as **`Low`** priority — giving `11/11` (`100.00%`) protected by `Topology Independent LFA` and `0` `Unprotected`.
- **`show isis route backup`** lists each protected **`Prefix`**, its post-convergence **`Metric`** (`140` for `r3`: `10+10+100+10` plus `r3`'s loopback metric `10`), the backup outgoing **`Interface`** and **`Nexthop`**, and the **`Label(s)`** repair stack pushed from top to bottom.

For `10.255.0.4/32` (`r4`), the `r5 → r4` Adj-SID pops at `r5` and lands directly on `r4`, so only two labels (`16005/<adj>`) are needed; `10.255.0.3/32` (`r3`) needs a third label (`16003`) to traverse `r4 → r3`. On `eth2`, protecting `r1–r6` for `r5` mirrors the stack (`[16004, Adj(r4→r5)]`).

> **Think about it:** Suppose `r1`'s hardware had a Maximum SID Depth (MSD) of 2 labels. Which prefixes on `r1` could still be protected by TI-LFA on this ring, and which would drop back to unprotected?

<details class="deeper"><summary>Going deeper: FRR Remote LFA dependency and dynamic Adj-SID values</summary>

- **FRR Remote LFA dependency:** On FRR 10.4, configuring `isis fast-reroute remote-lfa tunnel mpls-ldp` without first enabling `isis fast-reroute lfa` is rejected by the YANG (Yet Another Next Generation) data model's validation (`Remote LFA depends on classic LFA being configured in the interface`). TI-LFA (`isis fast-reroute ti-lfa`) is standalone and replaces both.
- **Dynamic Adj-SID values:** Because FRR allocates dynamic Adj-SIDs from its Segment Routing Local Block (SRLB, `15000–15999`) in adjacency bring-up order, `r5`'s Adj-SID toward `r4` may be `15000` or `15001` across restarts. Always verify the exact value in `show isis database detail r5.00-00`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-ti-lfa-ti-lfa-basics
```

## Security lens

- An attacker who can inject forged IS-IS metrics or fake Adj-SIDs into the Link-State Database (LSDB) can cause the PLR to pre-compute broken or attacker-controlled TI-LFA repair stacks that activate silently on the next link cut.
- Deeper repair stacks (`3+` labels) can exceed older line cards' MSD or Maximum Transmission Unit (MTU), causing silent blackholing only during a failure when operators least expect it.
- Notice it: `show isis fast-reroute summary` shows `Unprotected` prefixes or `show isis route backup` lists unexpected P-node or Adj-SID labels.
- Stop it: authenticate IS-IS Link State Protocol Data Units (LSPs) with HMAC-SHA256, monitor `Unprotected` counters, and audit MSD limits (RFC 8491) across core platforms.

## Further consideration

1. **Maximum SID Depth (MSD) vs TI-LFA coverage:** On this 6-router ring, TI-LFA needed a 3-label repair stack (`16005 / Adj(r5→r4) / 16003`). In carrier cores with Shared Risk Link Group (SRLG) protection, repair stacks can reach 4–6 labels on top of Virtual Private Network (VPN) service labels. How do operators design IGP metrics and use Router MSD (RFC 8491) so TI-LFA never exceeds a line card's push limit?
2. **Post-convergence path vs backup link congestion:** TI-LFA steers traffic onto the post-convergence path immediately so traffic only moves once. What happens if `r4–r5` is a narrow low-bandwidth link given metric `100` specifically to keep bulk traffic off it, and when would you pair TI-LFA with Segment Routing Traffic Engineering (SR-TE) instead?

## Reference

- [RFC 9855 §2.1, §4–§6](https://www.rfc-editor.org/rfc/rfc9855#section-4): Topology Independent Fast Reroute Using Segment Routing — P-space, Q-space, post-convergence paths, and repair list construction
- [RFC 5286 §3.1](https://www.rfc-editor.org/rfc/rfc5286#section-3.1): Basic LFA inequality
- [RFC 7490 §2, §5.2.1](https://www.rfc-editor.org/rfc/rfc7490#section-5.2.1): Remote LFA — Extended P-space, Q-space, and PQ node calculation
- [FRR IS-IS Fast Reroute documentation](https://docs.frrouting.org/en/latest/isisd.html#fast-reroute): `isis fast-reroute ti-lfa`, `show isis fast-reroute summary`, and `show isis route backup`
