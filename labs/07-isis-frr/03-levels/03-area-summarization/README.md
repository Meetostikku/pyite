# Advertising the area into Level 2 with a discard summary

## Scenario

`h1 → h2` traffic now leaves Area `49.0001` through `r3`, but nothing comes back: the Level 2 backbone still has no route to `192.168.1.0/24`, because FRRouting (FRR) 10.4 does not carry Level 1 prefixes into Level 2. In this lab you advertise the whole area into the backbone as one summary, `192.168.0.0/23`, from both border routers.

| Node | Role | L1 cost to `192.168.1.0/24` | Summary metric you set |
|------|------|-----------------------------|------------------------|
| `r2` | L1/L2 border | `20` (`10 + 10`) | `20` |
| `r3` | L1/L2 border | `30` (`20 + 10`) | `30` |
| `r4` | L2 core (`49.0002`) | — | Learns `192.168.0.0/23` via `r3` (cost `40`) |

## Concepts for this lab

In the first two labs (`isis-levels-route-leaking-frr`, and reading lesson `isis-reading-levels-hierarchy`), you built an Intermediate System to Intermediate System (IS-IS) L1/L2 boundary and fixed outbound routing with cost-aware default routes. This final lab delivers the main scaling payoff of Level 1 areas, **L1→L2 area summarization**, and with it the return path the backbone has been missing.

**Why summarize into Level 2.** Imagine Area `49.0001` grows to fifty access `/24` subnets inside `192.168.0.0/18`. Without summarization, every access link that bounces inside Area `49.0001` forces `r2` and `r3` to regenerate their Level 2 Link State Protocol Data Units (LSPs), flood them across the entire backbone, and trigger Shortest Path First (SPF) on every core router. **L1→L2 summarization** (Request for Comments, RFC 1195 §3.2) collapses all matching L1 component prefixes (`192.168.1.0/24` and any future `192.168.0.0/24`) into one aggregate (`192.168.0.0/23`) in Level 2. On implementations with a `summary-address` command, the border originates the summary as soon as **at least one** component prefix is active in the L1 Link-State Database (LSDB), and withdraws it only when the last component disappears — hiding individual access flaps from the backbone completely.

**Metric inheritance and worked cost math.** An automatic summary inherits the **lowest L1 metric** among its currently active component prefixes. In this lab you reproduce that by hand:
- `r2` reaches `192.168.1.0/24` at L1 cost `10 (r2→r1) + 10 (r1's eth3) = 20`, so `r2.00-00` should advertise `192.168.0.0/23` in L2 at **metric `20`**.
- `r3` reaches `192.168.1.0/24` at L1 cost `20 (r3→r1) + 10 (r1's eth3) = 30`, so `r3.00-00` should advertise `192.168.0.0/23` in L2 at **metric `30`**.
- `r4` adds its L2 link costs — `100 + 20 = 120` via `r2` vs `10 + 30 = 40` via `r3` — and installs `192.168.0.0/23 [115/40]` via `r3`.

**Two operational rules for safe summarization.** First, configure the **identical** summary on every border router of the area: if `r2` summarizes to `/23` while `r3` keeps advertising the more-specific `/24`, longest-prefix match pins 100% of backbone traffic onto `r3` regardless of L2 metrics. Second, each border should install a **discard (null) route** for the summary (`192.168.0.0/23`) so packets aimed at unallocated addresses inside the summary (such as `192.168.0.50`) are dropped immediately instead of looping back and forth against a default route.

**How you build it on FRR 10.4.** FRR 10.4 has no IS-IS `summary-address`, and (as the first lab showed) it does not announce Level 1 prefixes into Level 2 at all. It can announce anything in its routing table that you **redistribute**, though, so you build the summary from the two pieces the rules above call for: the discard route itself (`ip route 192.168.0.0/23 Null0`), redistributed into Level 2 with the inherited metric (`redistribute ipv4 static level-2 metric 20`). In `show` output on `r4`, `show ip route isis` then shows `192.168.0.0/23 [115/40] via 10.0.4.0`, and `show isis database detail` shows each border's metric (`20` in `r2.00-00`, `30` in `r3.00-00`). Summarization only compresses what goes into Level 2: inside Area `49.0001`, `r1`, `r2`, and `r3` still keep the exact `/24` in their Level 1 LSDBs, so local forwarding never loses precision.

## Before you start

- `isis-reading-levels-hierarchy`: L1→L2 summarization, metric inheritance, and discard routes.
- `isis-levels-route-leaking-frr`: cost-aware default routes into Level 1.

## Summarizing Area 49.0001 into Level 2

```mermaid
flowchart LR
  r1["r1 (L1)<br/>192.168.1.0/24"] -->|m10| r2["r2 (L1/L2)<br/>192.168.0.0/23 → Null0, m20"]
  r1 -->|m20| r3["r3 (L1/L2)<br/>192.168.0.0/23 → Null0, m30"]
  r2 -->|L2 m100| r4["r4 (L2)<br/>192.168.0.0/23 via r3 (40)"]
  r3 -->|L2 m10| r4
```

The discard route does not break traffic to the area on the border itself: for `192.168.1.10`, the longest match on `r2` and `r3` is still the Level 1 route `192.168.1.0/24` via `r1`, not the discard `/23`. Only addresses inside the `/23` with no more specific route end in `Null0`.

Configure the summary on **both** borders. If only `r2` advertised it, all return traffic would cross `r2`'s metric-100 Wide Area Network (WAN) link; if one border advertised a more specific `/24`, `r4` would always prefer it by longest-prefix match, whatever the metrics.

```show
title: L1→L2 area summary 192.168.0.0/23 from both borders
text: After Task 1, both borders put 192.168.0.0/23 into Level 2 with the metric you set (20 on r2, 30 on r3), and r4 picks r3 (total cost 40) for return traffic to h1.
simulate:
  - {from: r2, to: r4, label: "L2 LSP: 192.168.0.0/23 (m20)", at: 0, color: "#2b8a3e"}
  - {from: r3, to: r4, label: "L2 LSP: 192.168.0.0/23 (m30)", at: 0.1, color: "#2b8a3e"}
  - {path: [h2, r4, r3, r1, h1], label: "h2 → h1 via /23 summary (cost 40)", at: 1.5, color: "#c2255c"}
```

**Predict.** Before applying Task 1 on `r2` and `r3`, predict which route to the area `r4` will install, its metric via `r2` versus `r3`, and what happens to a packet from `h1` to `192.168.0.50`, an unused address inside the summary.

**Task 1.** On **both** `r2` and `r3`, create the discard route and redistribute it into Level 2, with metric `20` on `r2` and `30` on `r3`:

```on:r2
configure terminal
ip route 192.168.0.0/23 Null0
router isis core
 redistribute ipv4 static level-2 metric 20
exit
end
```

```on:r3
configure terminal
ip route 192.168.0.0/23 Null0
router isis core
 redistribute ipv4 static level-2 metric 30
exit
end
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

Give it about 30 seconds, then check the summary in `r3`'s Level 2 LSP and `r4`'s routes:

```on:r4
show isis database detail r3.00-00
show ip route isis
```

```text
r3.00-00                  109   0x00000003  0x9833    1120    0/0/0
  Hostname: r3
  Extended Reachability: 0000.0000.0004.00 (Metric: 10)
  Extended IP Reachability: 10.0.2.0/31 (Metric: 20)
  Extended IP Reachability: 10.255.0.3/32 (Metric: 10)
  Extended IP Reachability: 10.0.4.0/31 (Metric: 10)
  Extended IP Reachability: 192.168.0.0/23 (Metric: 30)

I>* 192.168.0.0/23 [115/40] via 10.0.4.0, eth2, weight 1, 00:00:35
```

Now test end to end from both hosts, and send one probe into the unused half of the summary:

```bash on:h1
ping -c 2 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
traceroute -n -q1 -w1 -m 6 192.168.0.50
```

```bash on:h2
traceroute -n -q1 -w1 192.168.1.10
```

```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.031 ms
 2  10.0.2.1  0.044 ms
 3  10.0.4.1  0.037 ms
 4  192.168.2.10  0.021 ms

traceroute to 192.168.1.10 (192.168.1.10), 30 hops max, 60 byte packets
 1  192.168.2.1  0.040 ms
 2  10.0.4.0  0.026 ms
 3  10.0.2.0  0.025 ms
 4  192.168.1.10  0.020 ms
```

Both directions now cross `r1–r3–r4`. The probe to `192.168.0.50` gets no answer after `r1`: `r3` drops it on its discard route instead of looping it.

### What happened

Both borders announced `192.168.0.0/23` into Level 2 as a redistributed prefix with the metric you set. On `r4`, Level 2 Shortest Path First (SPF) compared `100 + 20 = 120` via `r2` against `10 + 30 = 40` via `r3` and installed the summary via `r3`. The backbone holds one prefix for the whole area, and end-to-end forwarding is optimal and symmetric.

> **Think about it:** Suppose `r1–r3` fails while `r1` is still reachable via `r2`. `r3` keeps advertising `192.168.0.0/23`, because a static route does not care about Level 1 at all. Where does return traffic go, and why would an automatic `summary-address` (which disappears when its last component does) behave better?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-levels-area-summarization-frr
```

## Security lens

- A border that advertises a summary with no discard route can bounce packets for unused addresses between itself and its default route until the Time to Live (TTL) expires.
- A misconfigured or hostile border that advertises a more specific `/24` while the others advertise the `/23` silently attracts all backbone traffic for that `/24`.
- Notice it: `show ip route isis` on `r4` shows both `192.168.0.0/23` and an unexpected `192.168.1.0/24`, or a traceroute to an unused address in the summary bounces between routers.
- Stop it: configure identical summaries on every border of an area, each with a discard route, and authenticate L2 LSPs.

## Further consideration

1. Just like Open Shortest Path First (OSPF) Area 0, IS-IS requires a contiguous Level 2 backbone. What happens if an L1 area partitions into two halves behind separate L1/L2 border routers, and how does a summary like `192.168.0.0/23` turn that partition into a blackhole?
2. A `summary-address` takes the *lowest* L1 metric of its components. Here you typed the metric by hand. When could either choice hide a degraded link inside the area?

## Implementation notes

- **Summary built by hand.** The original version of this lab uses an automatic Level 1 → Level 2 summary. FRR 10.4.1 has no IS-IS `summary-address` and does not propagate Level 1 prefixes into Level 2 at all, so this lab builds the summary as a static discard route redistributed into Level 2. The summary's metric is fixed, and it stays in Level 2 even if the area's prefixes disappear.
- `redistribute ipv4 static level-2` sends **every** static route into Level 2; in a real network, add a `route-map` to pick the summary only.

## Reference

- [RFC 1195 §3.2](https://www.rfc-editor.org/rfc/rfc1195#section-3.2): Hierarchical summarization from Level 1 into Level 2
- [FRRouting IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `redistribute`, `show isis database detail`
- [FRRouting static routes](https://docs.frrouting.org/en/latest/static.html): `ip route ... Null0`
