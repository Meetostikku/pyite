# Inter-area summarization and blackhole aggregates

## Scenario

In the last lab `r2` became an Area Border Router (ABR) between Area 1 and Area 0, and immediately injected three separate Type 3 Summary Link-State Advertisements (Summary-LSAs) into Area 0 for `r1`'s `172.16.1.0/24`, `172.16.2.0/24`, and `172.16.3.0/24` subnets. In this lab you collapse those three `/24`s into a single `172.16.0.0/22` summary on `r2` and protect the unassigned `172.16.0.0/24` slice with a local blackhole discard route.

| Node | Platform | Role | Relevant Prefixes |
|------|----------|------|-------------------|
| `r1` | Nokia SR Linux | Area 1 internal router | `lo0.1–3`: `172.16.1.1/24`, `172.16.2.1/24`, `172.16.3.1/24` |
| `r2` | Nokia SR Linux | ABR (Area 1 ↔ Area 0) | summarizes Area 1 into `172.16.0.0/22` |
| `r3` | FRRouting (FRR) | ABR (Area 0 ↔ Area 2) | receives `172.16.0.0/22` Type 3 Summary-LSA |

## Concepts for this lab

In `ospf-multi-area-abr-summary` you saw `r2` originate individual Type 3 Summary Link-State Advertisements (Summary-LSAs) into Area 0; for the full multi-area overview, read `ospf-reading-areas-external-and-stubs`. This lab adds **area-range summarization**, **summary metric selection**, and **local blackhole discard routes**.

### Area ranges and summary metric rules

By default, an Area Border Router (ABR) injects one Type 3 Summary-LSA per internal subnet. Even though Area 1 hides its Router-LSAs, a flapping loopback on `r1` still withdraws and re-originates a Type 3 Summary-LSA across Area 0 and Area 2. Configuring an **area range** (Request for Comments (RFC) 2328 §3.5) on the originating ABR collapses every matching intra-area subnet into a single Type 3 Summary-LSA (or suppresses them completely with `advertise false` to hide internal management subnets):

- **Flap isolation:** As long as at least one component subnet inside the range stays up in Area 1, the ABR keeps advertising the single summary and hides internal flaps locally. Only when the **last** component subnet disappears does the ABR flush the summary with `MaxAge = 3600`.
- **Maximum component metric (RFC 2328 §12.4.3):** Suppose an area holds three `/24` subnets at costs `10`, `20`, and `35` from the ABR. The ABR sets the `/22` summary's metric to **`35`** — the **maximum** cost among its active components (not the minimum or average). If the cost-`35` subnet fails, the summary stays up and its metric drops to `20`; if the cost-`10` subnet flaps, nothing floods out of the area.

### Why summarizing requires a blackhole discard route

Summarizing creates a subtle forwarding hazard whenever part of the aggregate is unassigned. Suppose `r2` advertises `172.16.0.0/22` into Area 0 while `172.16.0.0/24` does not exist inside Area 1. When a packet arrives at `r3` for `172.16.0.99`, `r3` forwards it to `r2` along the `/22` summary. If `r2` has no `/24` for `172.16.0.0/24` and holds a default route (`0.0.0.0/0`) pointing back toward `r3`, `r2` bounces the packet right back to `r3` — looping until its Time to Live (TTL) hits zero!

```mermaid
sequenceDiagram
  participant R3 as r3 (Area 0)
  participant R2 as r2 (ABR)
  Note over R3,R2: Without blackhole-aggregate (loop!)
  R3->>R2: Dst 172.16.0.99 (matches /22)
  R2->>R3: Dst 172.16.0.99 (matches 0.0.0.0/0 -> TTL loop)
  Note over R3,R2: With blackhole-aggregate (clean drop)
  R3->>R2: Dst 172.16.0.99 (matches /22)
  Note over R2: Hits local /22 discard -> drop!
```

Installing a local **blackhole (discard) aggregate route** for `172.16.0.0/22` on `r2` closes that loop: real `/24` subnets (`172.16.1–3.0/24`) always win by longest-prefix match, while unassigned addresses inside the `/22` match the discard route instead of `0.0.0.0/0` and drop cleanly at `r2`.

### Reading SR Linux's discard route entry

In `show network-instance default route-table ipv4-unicast prefix 172.16.0.0/22`, `ospfv2` shows Open Shortest Path First (OSPF) installed the aggregate, `True` confirms it is active in the Forwarding Information Base (FIB), `Pref 255` is the lowest possible route preference (so any real `/22` route would beat it, yet `/22` still beats `0.0.0.0/0` by longest-prefix match), and `blackholed [discard]` confirms traffic to unassigned space drops locally.

## Before you start

- `ospf-multi-area-abr-summary`: ABR promotion and Type 3 Summary-LSAs across Area 0.

## Inter-area summarization and blackhole aggregates

Look at `r3`'s Area 0 Link-State Database (LSDB) right now: `r2` injected **three separate Type 3 Summary-LSAs** for `172.16.1.0/24`, `172.16.2.0/24`, and `172.16.3.0/24`. Now you collapse them into one `/22` summary on `r2`.

```show
title: "Summarizing Area 1 into 172.16.0.0/22 and dropping unassigned space"
text: "After Task 1, r3 holds one 172.16.0.0/22 Type 3 Summary-LSA. Traffic to 172.16.1.1 reaches r1; unassigned 172.16.0.99 drops cleanly at r2's blackhole-aggregate route."
simulate:
  - {path: [r3, r2, r1], label: "172.16.1.1 (matches /24 → r1)", at: 0, color: "#2b8a3e"}
  - {from: r3, to: r2, label: "172.16.0.99 (matches /22 → drop!)", at: 1.8, color: "#c92a2a"}
```

**Predict.** When you summarize Area 1 into `172.16.0.0/22` on `r2`, what happens to the three old `/24` Type 3 LSAs in `r3`'s database, and what happens to a ping from `r3` to `172.16.0.99`?

**Task 1.** On ABR `r2`, summarize Area `0.0.0.1` into `172.16.0.0/22` (`advertise true`) and enable `blackhole-aggregate true`:

```on:r2
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.1 area-range 172.16.0.0/22 advertise true
set / network-instance default protocols ospf instance main area 0.0.0.1 blackhole-aggregate true
commit now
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

Verify that `r3` now holds a single `172.16.0.0/22` summary and `r2` installs the local blackhole discard route:

```on:r3
show ip ospf database summary
show ip ospf database summary 172.16.0.0
```

```on:r2
show network-instance default route-table ipv4-unicast prefix 172.16.0.0/22
```

```text
| 172.16.0.0/22 | 0 | ospfv2 | ospf_mgr | True | default | 10 | 255 | blackholed [discard] | blackholed |
```

Test both paths in **Tests**: **Ping r3 → summarized prefix (172.16.1.1)** succeeds, while **Ping r3 → unassigned address inside summary (172.16.0.99)** drops immediately at `r2`.

### What happened

`r2` flushed the three `/24` Type 3 LSAs with `MaxAge = 3600` and originated one `172.16.0.0/22` Type 3 Summary-LSA (`Metric: 10`), shrinking both Area 0 and Area 2 LSDBs. Enabling `blackhole-aggregate true` installed the `/22` discard route at preference `255` (lowest priority, yet more specific than `0.0.0.0/0`), closing any potential summary loop.

<details class="deeper"><summary>Going deeper: SR Linux vs FRR blackhole defaults and overlapping Link State IDs</summary>

- **Blackhole aggregate defaults:** FRR installs a local `blackhole` discard route automatically with `area range`; SR Linux requires enabling `blackhole-aggregate true` explicitly (`Pref 255`, `blackholed [discard]`).
- **Overlapping Link State IDs on FRR 10.4:** Notice `r1` originates `172.16.1–3.0/24` (leaving `172.16.0.0/24` unassigned). Replacing a live `172.16.0.0/24` Type 3 LSA with `172.16.0.0/22` shares `Link State ID 172.16.0.0` (RFC 2328 Appendix E) and triggered an `ospfd` restart on FRR 10.4 during testing; leaving `.0.0/24` unassigned avoids that collision and lets you test the discard route directly.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-multi-area-summarization
```

## Security lens

- Without a local blackhole discard route on a summarizing ABR, an attacker can scan unassigned addresses inside `172.16.0.0/22` to trigger a TTL-exhaustion forwarding loop between the ABR and backbone, amplifying traffic by up to 64x (a routing-loop Denial of Service).
- Notice it: `show network-instance default route-table ipv4-unicast prefix 172.16.0.0/22` (SR Linux) or `show ip route 172.16.0.0/22` (FRR) should show a local `blackholed` / `blackhole` discard route.
- Stop it: always keep `blackhole-aggregate true` (or automatic discard routes) enabled whenever summarizing on an ABR.

## Further consideration

1. If Area 1 had **two** ABRs (`r2a` and `r2b`) both summarizing `172.16.0.0/22` into Area 0, how can summarization hide intra-area distance and pull Area 0 traffic to the wrong ABR — or black-hole traffic if Area 1 partitions internally?
2. Why does RFC 2328 §12.4.3 set a summary LSA's metric to the *maximum* cost among its active component subnets (rather than the minimum or average)?

## Reference

- [RFC 2328 §3.5 & §12.4.3](https://www.rfc-editor.org/rfc/rfc2328#section-3.5): Area address ranges and summary metric rules
- [RFC 2328 Appendix E](https://www.rfc-editor.org/rfc/rfc2328#appendix-E): Overlapping Link State IDs for different prefix lengths
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `area-range` and `blackhole-aggregate`
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `area range` and automatic discard routes
