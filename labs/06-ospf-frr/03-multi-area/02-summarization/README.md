# Inter-area summarization and discard routes

## Scenario

In the last lab `r2` became an Area Border Router (ABR) between Area 1 and Area 0, and immediately injected three separate Type 3 Summary Link-State Advertisements (Summary-LSAs) into Area 0 for `r1`'s `172.16.1.0/24`, `172.16.2.0/24`, and `172.16.3.0/24` subnets. In this lab you collapse those three `/24`s into a single `172.16.0.0/22` summary on `r2` and see how the local discard route FRR adds protects the unassigned `172.16.0.0/24` slice.

| Node | Platform | Role | Relevant Prefixes |
|------|----------|------|-------------------|
| `r1` | FRRouting (FRR) | Area 1 internal router | `lo0`: `172.16.1.1/24`, `172.16.2.1/24`, `172.16.3.1/24` |
| `r2` | FRR | ABR (Area 1 ↔ Area 0) | summarizes Area 1 into `172.16.0.0/22` |
| `r3` | FRR | ABR (Area 0 ↔ Area 2) | receives `172.16.0.0/22` Type 3 Summary-LSA |

## Concepts for this lab

In `ospf-multi-area-abr-summary-frr` you saw `r2` originate individual Type 3 Summary Link-State Advertisements (Summary-LSAs) into Area 0; for the full multi-area overview, read `ospf-reading-areas-external-and-stubs`. This lab adds **area-range summarization**, **summary metric selection**, and **local discard (blackhole) routes**.

### Area ranges and summary metric rules

By default, an Area Border Router (ABR) injects one Type 3 Summary-LSA per internal subnet. Even though Area 1 hides its Router-LSAs, a flapping loopback on `r1` still withdraws and re-originates a Type 3 Summary-LSA across Area 0 and Area 2. Configuring an **area range** (Request for Comments (RFC) 2328 §3.5) on the originating ABR collapses every matching intra-area subnet into a single Type 3 Summary-LSA (or suppresses them completely with `not-advertise` to hide internal management subnets):

- **Flap isolation:** As long as at least one component subnet inside the range stays up in Area 1, the ABR keeps advertising the single summary and hides internal flaps locally. Only when the **last** component subnet disappears does the ABR flush the summary with `MaxAge = 3600`.
- **Maximum component metric (RFC 2328 §12.4.3):** Suppose an area holds three `/24` subnets at costs `10`, `20`, and `35` from the ABR. The ABR sets the `/22` summary's metric to **`35`** — the **maximum** cost among its active components (not the minimum or average). If the cost-`35` subnet fails, the summary stays up and its metric drops to `20`; if the cost-`10` subnet flaps, nothing floods out of the area.

### Why summarizing requires a discard route

Summarizing creates a subtle forwarding hazard whenever part of the aggregate is unassigned. Suppose `r2` advertises `172.16.0.0/22` into Area 0 while `172.16.0.0/24` does not exist inside Area 1. When a packet arrives at `r3` for `172.16.0.99`, `r3` forwards it to `r2` along the `/22` summary. If `r2` has no `/24` for `172.16.0.0/24` and holds a default route (`0.0.0.0/0`) pointing back toward `r3`, `r2` bounces the packet right back to `r3` — looping until its Time to Live (TTL) hits zero!

```mermaid
sequenceDiagram
  participant R3 as r3 (Area 0)
  participant R2 as r2 (ABR)
  Note over R3,R2: Without a discard route (loop!)
  R3->>R2: Dst 172.16.0.99 (matches /22)
  R2->>R3: Dst 172.16.0.99 (matches 0.0.0.0/0 -> TTL loop)
  Note over R3,R2: With the /22 discard route (clean drop)
  R3->>R2: Dst 172.16.0.99 (matches /22)
  Note over R2: Hits local /22 discard -> drop!
```

Installing a local **discard (blackhole) route** for `172.16.0.0/22` on `r2` closes that loop: real `/24` subnets (`172.16.1–3.0/24`) always win by longest-prefix match, while unassigned addresses inside the `/22` match the discard route instead of `0.0.0.0/0` and drop cleanly at `r2`.

### Reading FRR's discard route entry

FRR installs the discard route for you as soon as an `area range` has an active component. In `show ip route 172.16.0.0/22` on `r2`, `Known via "ospf"` shows Open Shortest Path First (OSPF) installed it, `distance 110` is OSPF's administrative distance, `metric 0` marks it as a local aggregate rather than a path through a neighbor, `best` means it won Routing Information Base (RIB) selection, and the next-hop line **`* unreachable (blackhole)`** means it sits in the Forwarding Information Base (FIB) and drops what it matches. The `/24`s still beat it by longest-prefix match, and the `/22` still beats `0.0.0.0/0`.

## Before you start

- `ospf-multi-area-abr-summary-frr`: ABR promotion and Type 3 Summary-LSAs across Area 0.

## Inter-area summarization and discard routes

Look at `r3`'s Area 0 Link-State Database (LSDB) right now: `r2` injected **three separate Type 3 Summary-LSAs** for `172.16.1.0/24`, `172.16.2.0/24`, and `172.16.3.0/24`. Now you collapse them into one `/22` summary on `r2`.

```show
title: "Summarizing Area 1 into 172.16.0.0/22 and dropping unassigned space"
text: "After Task 1, r3 holds one 172.16.0.0/22 Type 3 Summary-LSA. Traffic to 172.16.1.1 reaches r1; unassigned 172.16.0.99 drops cleanly at r2's discard route."
simulate:
  - {path: [r3, r2, r1], label: "172.16.1.1 (matches /24 → r1)", at: 0, color: "#2b8a3e"}
  - {from: r3, to: r2, label: "172.16.0.99 (matches /22 → drop!)", at: 1.8, color: "#c92a2a"}
```

**Predict.** When you summarize Area 1 into `172.16.0.0/22` on `r2`, what happens to the three old `/24` Type 3 LSAs in `r3`'s database, and what happens to a ping from `r3` to `172.16.0.99`?

**Task 1.** On ABR `r2`, summarize Area `0.0.0.1` into `172.16.0.0/22` (an area range is advertised unless you add `not-advertise`):

```on:r2
configure terminal
router ospf
 area 0.0.0.1 range 172.16.0.0/22
exit
end
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     area 1 range 172.16.0.0 255.255.252.0
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: |
    /configure router "Base" ospf 0 area 0.0.0.1 area-range 172.16.0.0/22 advertise true
    /configure router "Base" ospf 0 area 0.0.0.1 blackhole-aggregate true
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

Verify that `r3` now holds a single `172.16.0.0/22` summary and that `r2` installed a local discard route on its own:

```on:r3
show ip ospf database summary
show ip ospf database summary 172.16.0.0
```

```on:r2
show ip route 172.16.0.0/22
```

```text
Routing entry for 172.16.0.0/22
  Known via "ospf", distance 110, metric 0, best
  Last update 00:00:04 ago
  * unreachable (blackhole), weight 1
```

Test both paths in **Tests**: **Ping r3 → summarized prefix (172.16.1.1)** succeeds, while **Ping r3 → unassigned address inside summary (172.16.0.99)** drops immediately at `r2`.

### What happened

`r2` flushed the three `/24` Type 3 LSAs (for a few seconds you can see them in other routers' databases at `Age 3600`, `MaxAge`, before they disappear) and originated one `172.16.0.0/22` Type 3 Summary-LSA (`Metric: 20`, the largest cost among its components), shrinking both Area 0 and Area 2 LSDBs. Without being asked, `ospfd` also installed the `/22` as an OSPF route pointing to `unreachable (blackhole)`. The real `/24`s still win by longest-prefix match, and anything else inside the `/22` is dropped at `r2` instead of looping.

<details class="deeper"><summary>Going deeper: discard-route defaults and overlapping Link State IDs</summary>

- **Discard-route defaults:** FRR installs the local `blackhole` route automatically for every active `area range` (metric `0`, distance `110`). Not every platform does: Nokia routers need `blackhole-aggregate true`, and on Cisco it is the `discard-route` default you can turn off. Check before you rely on it.
- **Overlapping Link State IDs on FRR 10.4:** Notice `r1` originates `172.16.1–3.0/24` (leaving `172.16.0.0/24` unassigned). Replacing a live `172.16.0.0/24` Type 3 LSA with `172.16.0.0/22` shares `Link State ID 172.16.0.0` (RFC 2328 Appendix E) and triggered an `ospfd` restart on FRR 10.4 during testing; leaving `.0.0/24` unassigned avoids that collision and lets you test the discard route directly.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-multi-area-summarization-frr
```

## Security lens

- Without a local blackhole discard route on a summarizing ABR, an attacker can scan unassigned addresses inside `172.16.0.0/22` to trigger a TTL-exhaustion forwarding loop between the ABR and backbone, amplifying traffic by up to 64x (a routing-loop Denial of Service).
- Notice it: `show ip route 172.16.0.0/22` on the ABR should show a local `blackhole` discard route.
- Stop it: keep a discard route for every summary an ABR advertises. FRR adds it automatically; on platforms that don't (Nokia's `blackhole-aggregate`, in the vendor tabs), turn it on.

## Further consideration

1. If Area 1 had **two** ABRs (`r2a` and `r2b`) both summarizing `172.16.0.0/22` into Area 0, how can summarization hide intra-area distance and pull Area 0 traffic to the wrong ABR — or black-hole traffic if Area 1 partitions internally?
2. Why does RFC 2328 §12.4.3 set a summary LSA's metric to the *maximum* cost among its active component subnets (rather than the minimum or average)?

## Reference

- [RFC 2328 §3.5 & §12.4.3](https://www.rfc-editor.org/rfc/rfc2328#section-3.5): Area address ranges and summary metric rules
- [RFC 2328 Appendix E](https://www.rfc-editor.org/rfc/rfc2328#appendix-E): Overlapping Link State IDs for different prefix lengths
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `area range` and automatic discard routes
