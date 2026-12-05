# L1→L2 area summarization

## Scenario

Forward and return traffic between `h1` and `h2` now both follow the optimal south path (`r1–r3–r4`) thanks to Level 2 to Level 1 (L2→L1) route leaking. However, `r2` and `r3` are still advertising Area `49.0001`'s individual `/24` subnet (`192.168.1.0/24`) directly into the Level 2 backbone. In this lab you configure L1→L2 area summarization on both border routers so the backbone only sees one aggregate (`192.168.0.0/23`).

| Node | Platform | Role | L1 cost to `192.168.1.0/24` | Summary in L2 |
|------|----------|------|-----------------------------|---------------|
| `r2` | Nokia Service Router Linux (SR Linux) | L1/L2 border | `20` (`10 + 10`) | `192.168.0.0/23` (metric `20`) |
| `r3` | SR Linux | L1/L2 border | `30` (`20 + 10`) | `192.168.0.0/23` (metric `30`) |
| `r4` | FRRouting (FRR) | L2 core (`49.0002`) | — | Learns `192.168.0.0/23` via `r3` (cost `40`) |

## Concepts for this lab

In the first two labs (`isis-levels-route-leaking`, and reading lesson `isis-reading-levels-hierarchy`), you built an Intermediate System to Intermediate System (IS-IS) L1/L2 boundary and fixed outbound routing with Request for Comments (RFC) 5302 route leaking. This final lab delivers the main scaling payoff of Level 1 areas: **L1→L2 area summarization**.

**Why summarize into Level 2.** Imagine Area `49.0001` grows to fifty access `/24` subnets inside `192.168.0.0/18`. Without summarization, every access link that bounces inside Area `49.0001` forces `r2` and `r3` to regenerate their Level 2 Link State Protocol Data Units (LSPs), flood them across the entire backbone, and trigger Shortest Path First (SPF) on every core router. **L1→L2 summarization** (RFC 1195 §3.2) collapses all matching L1 component prefixes (`192.168.1.0/24` and any future `192.168.0.0/24`) into one aggregate (`192.168.0.0/23`) in Level 2. The border originates the summary as soon as **at least one** component prefix is active in the L1 Link-State Database (LSDB), and withdraws it only when the last component disappears — hiding individual access flaps from the backbone completely.

**Metric inheritance and worked cost math.** A summary route inherits the **lowest L1 metric** among its currently active component prefixes. In this lab:
- `r2` reaches `192.168.1.0/24` at L1 cost `10 (r2→r1) + 10 (r1 e1-3) = 20`, so `r2.00-00` advertises `192.168.0.0/23` in L2 at **metric `20`**.
- `r3` reaches `192.168.1.0/24` at L1 cost `20 (r3→r1) + 10 (r1 e1-3) = 30`, so `r3.00-00` advertises `192.168.0.0/23` in L2 at **metric `30`**.
- `r4` adds its L2 link costs — `100 + 20 = 120` via `r2` vs `10 + 30 = 40` via `r3` — and installs `192.168.0.0/23 [115/40]` via `r3`.

**Two operational rules for safe summarization.** First, configure the **identical** summary on every border router of the area: if `r2` summarizes to `/23` while `r3` keeps advertising the more-specific `/24`, longest-prefix match pins 100% of backbone traffic onto `r3` regardless of L2 metrics. Second, each border should install a **discard (null) route** for the summary (`192.168.0.0/23`) so packets aimed at unallocated addresses inside the summary (such as `192.168.0.1`) are dropped immediately instead of looping back and forth against a default route.

In `show` output on `r4`, `show ip route isis` shows `192.168.0.0/23 [115/40] via 10.0.4.0` replacing `192.168.1.0/24`, and `show isis database detail` shows each border's inherited metric (`20` on `r2.00-00` vs `30` on `r3.00-00`). Notice also that summarization only compresses L1→L2 advertisements: inside Area `49.0001`, `r1`, `r2`, and `r3` still keep the exact `/24` component route in their Level 1 LSDBs so local forwarding never loses precision.

## Before you start

- `isis-reading-levels-hierarchy`: L1→L2 summarization, metric inheritance, and partitioned-area hazards.
- `isis-levels-route-leaking`: L2→L1 route leaking and the Up/Down bit.

## Summarizing Area 49.0001 into Level 2

```mermaid
flowchart LR
  r1["r1 (L1)<br/>192.168.1.0/24"] -->|m10| r2["r2 (L1/L2)<br/>summarize → 192.168.0.0/23 (m20)"]
  r1 -->|m20| r3["r3 (L1/L2)<br/>summarize → 192.168.0.0/23 (m30)"]
  r2 -->|L2 m100| r4["r4 (L2)<br/>192.168.0.0/23 via r3 (cost 40)"]
  r3 -->|L2 m10| r4
```

```show
title: L1→L2 area summarization into 192.168.0.0/23
text: Both borders replace 192.168.1.0/24 with 192.168.0.0/23 in Level 2 carrying their respective L1 costs (20 vs 30), and r4 picks r3 (total cost 40).
simulate:
  - {from: r2, to: r4, label: "L2 LSP: 192.168.0.0/23 (m20)", at: 0, color: "#2b8a3e"}
  - {from: r3, to: r4, label: "L2 LSP: 192.168.0.0/23 (m30)", at: 0.1, color: "#2b8a3e"}
  - {path: [h2, r4, r3, r1, h1], label: "h2 → h1 via /23 summary (cost 40)", at: 1.5, color: "#c2255c"}
```

**Predict.** Before applying Task 1 on `r2` and `r3`, predict what replaces `192.168.1.0/24` in `r4`'s `show ip route isis`, what metric `r4` computes via `r2` versus `r3`, and which next hop `r4` installs.

**Task 1.** On **both** `r2` and `r3` (SR Linux), summarize Area `49.0001`'s access range into Level 2 as `192.168.0.0/23`:

```on:r2
enter candidate
set / network-instance default protocols isis instance core inter-level-propagation-policies level1-to-level2 summary-address 192.168.0.0/23
commit now
```

```vendors
ios-xe:
  cmd: |
    router isis core
     summary-address 192.168.0.0 255.255.254.0 level-2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-book/irs_s1.html
eos:
  cmd: |
    router isis core
     summary-address 192.168.0.0/23 level-2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

```on:r3
enter candidate
set / network-instance default protocols isis instance core inter-level-propagation-policies level1-to-level2 summary-address 192.168.0.0/23
commit now
```

Verify the summarized Level 2 route on `r4` and confirm end-to-end symmetric reachability between `h1` and `h2`:

```on:r4
show ip route isis
show isis database detail
```

```bash on:h1
ping -c 3 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
```

On `r4`, `192.168.1.0/24` disappears and is replaced by `192.168.0.0/23 [115/40] via 10.0.4.0, eth2` (`r3`), while both `r2.00-00` and `r3.00-00` in Level 2 advertise `Extended IP Reachability: 192.168.0.0/23` (`Metric: 20` on `r2`, `Metric: 30` on `r3`). Both **Traceroute h1 → h2** and **Traceroute h2 → h1** traverse `r1–r3–r4` symmetrically.

### What happened

Both border routers suppressed `192.168.1.0/24` in Level 2 and originated `192.168.0.0/23` with their respective L1 costs (`20` and `30`). On `r4`, Level 2 Shortest Path First (SPF) compared `100 + 20 = 120` via `r2` against `10 + 30 = 40` via `r3` and installed `192.168.0.0/23` via `r3`, keeping the backbone database summarized while end-to-end forwarding stays optimal and symmetric.

> **Think about it:** Suppose `r1–r3` fails while `r1` is still reachable via `r2`. Because `r2` and `r3` have no direct L1 link between them, what happens to `r3`'s summary `192.168.0.0/23`, and why do real designs place a direct L1/L2 link between redundant border routers?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-levels-area-summarization
```

## Security lens

- If an L1/L2 border summarizes `192.168.0.0/23` without installing a discard (null) route for unused portions (`192.168.0.0/24`), packets sent to unallocated addresses inside the summary can loop back and forth between the L1 border and its default route.
- Conversely, an attacker or misconfigured border that advertises a more-specific `/24` while other borders advertise `/23` will silently attract all backbone traffic to itself by longest-prefix match.
- Notice it: `show ip route isis` on `r4` shows both `192.168.0.0/23` and an unexpected `192.168.1.0/24`, or traceroutes to `192.168.0.1` bounce between borders until Time to Live (TTL) expires.
- Stop it: configure identical summaries on every border of an area, ensure each border installs a blackhole/discard route for the summary, and authenticate L2 LSPs.

## Further consideration

1. Just like Open Shortest Path First (OSPF) Area 0, IS-IS requires a contiguous Level 2 backbone. What happens if an L1 area partitions into two halves behind separate L1/L2 border routers (`r2` and `r3` with no direct L1 link), and how does summarization (`192.168.0.0/23`) turn a partitioned L1 area into a blackhole?
2. Why does a summary route inherit the *lowest* L1 component metric rather than the highest, and when could that choice hide a degraded link inside the area?

## Reference

- [RFC 1195 §3.2](https://www.rfc-editor.org/rfc/rfc1195#section-3.2): Hierarchical summarization from Level 1 into Level 2
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `inter-level-propagation-policies level1-to-level2 summary-address`
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `show ip route isis` and `show isis database detail`
