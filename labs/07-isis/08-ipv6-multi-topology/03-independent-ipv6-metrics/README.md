# Independent per-topology metrics (MT-ID 0 vs MT-ID 2)

## Scenario

Multi-Topology Intermediate System to Intermediate System (IS-IS) is now running across `r1`, `r3`, and `r4`: Internet Protocol version 4 (IPv4) crosses north via `r2`, while Internet Protocol version 6 (IPv6) crosses south via `r3`. However, `r1–r3` still carries metric `50` in both Multi-Topology ID (MT-ID) 0 and MT-ID 2, making `r1`'s IPv6 cost to `2001:db8:2::/64` artificially high (`70`). In this lab you lower only the IPv6 metric on `r1–r3` to `10` while keeping IPv4 pinned on `r2`.

| Node | Platform | Interface (`r1–r3`) | MT-ID 0 (IPv4) metric | MT-ID 2 (IPv6) metric |
|------|----------|---------------------|-----------------------|-----------------------|
| `r1` | Nokia Service Router Linux (SR Linux) | `ethernet-1/2.0` | `50` (unchanged) | `50` → `10` |
| `r3` | SR Linux | `ethernet-1/1.0` | `50` (unchanged) | `50` → `10` |

## Concepts for this lab

In the previous lab (`isis-ipv6-multi-topology-multi-topology-mt2`, and reading lesson `isis-reading-ipv6-multi-topology`), Request for Comments (RFC) 5120 separated IPv4 (`MT-ID 0`) and IPv6 (`MT-ID 2`) into independent Shortest Path First (SPF) graphs using Type-Length-Value (TLV) 222 and TLV 237. This final lab uses that separation for **per-topology traffic engineering**.

**Independent TLV 22 vs TLV 222 link metrics.** Under single-topology RFC 5308, IPv4 and IPv6 shared one TLV 22 metric per link — you could never prefer a link for IPv6 while keeping IPv4 off it. Because RFC 5120 §7.2 gives MT-ID 2 its own **TLV 222 (*MT Intermediate Systems*)** neighbor entry with its own 24-bit metric, SR Linux lets you configure `ipv6-unicast-metric` independently of the IPv4 `metric` on the exact same interface.

Trace the exact cost math on `r1–r3` before and after Task 1:
- **Before:** `r1.00-00` advertises `r3` at `Metric: 50` in **both** TLV 22 (MT-ID 0) and TLV 222 (MT-ID 2). `r1` reaches `2001:db8:2::/64` at `50 (r1→r3) + 10 (r3→r4) + 10 (r4 eth3) = 70`, while IPv4 crosses `r2` at `10 + 10 + 10 = 30`.
- **After lowering `ipv6-unicast-metric` to `10` on both ends:** `r1.00-00` keeps `Extended Reachability: 0000.0000.0003.00 (Metric: 50)` in TLV 22, while updating `MT Reachability: 0000.0000.0003.00 (Metric: 10) ipv6-unicast` in TLV 222. Only MT-ID 2 reruns SPF, dropping `r1`'s IPv6 cost to `10 + 10 + 10 = 30` while IPv4 stays pinned on `r2`.

**The two metrics don't follow each other, and both ends are outbound-only.** On SR Linux, `ipv6-unicast-metric` has its own default of `10`; it does not copy whatever you set in `metric`. That is why this series' starting configs set both knobs to `50` on `r1–r3` — had they set only `metric 50`, IPv4 would see `50` while IPv6 would silently stay at `10`.

Just like IPv4 wide metrics (`isis-fundamentals-wide-metrics-steering`), TLV 222 carries **outbound** cost only, so you must update `ipv6-unicast-metric` on **both** `r1` (`ethernet-1/2.0`) and `r3` (`ethernet-1/1.0`) to keep forward and return IPv6 costs symmetric (`30` in both directions). In `show isis database detail` on `r4`, you will see TLV 22 (`Metric: 50`) and TLV 222 (`Metric: 10`) side by side for the exact same neighbor, while `show network-instance default route-table ipv4-unicast` vs `ipv6-unicast` on `r1` proves IPv4 stays on `10.0.1.1` (`r2`, metric `30`) as IPv6 drops from `70` to `30` via `ethernet-1/2.0`. This decoupled control lets operators steer IPv6 and IPv4 along separate paths even on shared dual-stack links.

## Before you start

- `isis-reading-ipv6-multi-topology`: independent per-topology metrics in TLV 222 vs TLV 22.
- `isis-ipv6-multi-topology-multi-topology-mt2`: Multi-Topology IS-IS (RFC 5120), TLV 229, TLV 222, and TLV 237.

## Decoupling IPv4 and IPv6 traffic engineering

```mermaid
flowchart LR
  r1["r1"] -->|"MT 0 (IPv4): m50<br/>MT 2 (IPv6): m10"| r3["r3"]
  r1 -->|"MT 0 (IPv4): m10"| r2["r2 (IPv4-only)"]
  r2 -->|"MT 0: m10"| r4["r4"]
  r3 -->|"MT 0 & MT 2: m10"| r4
```

```show
title: Independent MT-ID 2 metric update on r1–r3
text: Lowering ipv6-unicast-metric to 10 updates only TLV 222 (MT-ID 2), cutting IPv6 cost to 30 while IPv4 stays on r2 (TLV 22 still 50).
simulate:
  - {from: r1, to: r3, label: "L2 LSP: TLV 22=50, TLV 222=10", at: 0, color: "#2b8a3e"}
  - {from: r3, to: r4, label: "L2 LSP: TLV 22=50, TLV 222=10", at: 0.9, color: "#2b8a3e"}
  - {path: [h1, r1, r2, r4, h2], label: "IPv4 unchanged via r2 (m30)", at: 2.0, color: "#e8590c"}
  - {path: [h1, r1, r3, r4, h2], label: "IPv6 via r3 (new cost 30)", at: 2.2, color: "#2b8a3e"}
```

<details class="deeper"><summary>Going deeper: SR Linux vs FRR per-topology metric support</summary>

SR Linux 25.10 exposes `interface <if> level 2 ipv6-unicast-metric <N>` independently of the IPv4 `metric`, so one link can advertise different costs in TLV 22 and TLV 222. FRRouting (FRR) 10.4 shares one circuit `isis metric` across both MT-ID 0 and MT-ID 2.

</details>

**Predict.** Before setting `ipv6-unicast-metric 10` on both ends of `r1–r3`, predict the TLV 22 versus TLV 222 metric in `r1.00-00`, the new IPv6 total metric for `2001:db8:2::/64` on `r1`, and whether `r1`'s IPv4 next hop will change.

**Task 1.** On **both** `r1` (`ethernet-1/2.0`) and `r3` (`ethernet-1/1.0`), set the Level 2 IPv6 unicast metric to `10` while keeping the IPv4 metric at `50`:

```on:r1
enter candidate
set / network-instance default protocols isis instance core interface ethernet-1/2.0 level 2 ipv6-unicast-metric 10
commit now
```

```on:r3
enter candidate
set / network-instance default protocols isis instance core interface ethernet-1/1.0 level 2 ipv6-unicast-metric 10
commit now
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet2
     isis ipv6 metric 10 level-2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/iri-cr-book/iri_i1.html
eos:
  cmd: |
    interface Ethernet2
     isis ipv6 metric 10 level-2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Inspect `r1.00-00` in `r4`'s Link-State Database (LSDB) and verify both IPv4 and IPv6 routes on `r1`:

```on:r4
show isis database detail
```

```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
show network-instance default route-table ipv6-unicast prefix 2001:db8:2::/64
```

Look at `r1.00-00` in `show isis database detail` on `r4`:

```text
  Extended Reachability: 0000.0000.0003.00 (Metric: 50)
  MT Reachability: 0000.0000.0003.00 (Metric: 10) ipv6-unicast
```

On `r1`, `2001:db8:2::/64` now shows metric `30` (`10 + 10 + 10`) via `ethernet-1/2.0`, while `192.168.2.0/24` stays untouched at metric `30` via `10.0.1.1` (`r2`).

### What happened

Changing `ipv6-unicast-metric` modified only `r1` and `r3`'s TLV 222 (`MT Reachability`) and TLV 237 entries, running an MT-ID 2 Shortest Path First (SPF) that dropped `r1`'s IPv6 cost to `h2` from `70` to `30` while MT-ID 0's TLV 22 kept `r1–r3` at `50` and left IPv4 undisturbed.

> **Think about it:** Suppose `r2` is later upgraded to dual-stack and joins MT-ID 2 with default metric `10` on `r1–r2` and `r2–r4`. With `r1–r3` now at IPv6 metric `10` too, what happens to IPv6 traffic between `r1` and `r4`, and what happens to IPv4?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-ipv6-multi-topology-independent-ipv6-metrics
```

## Security lens

- Independent per-topology metrics let a compromised router or forged Link State Protocol Data Unit (LSP) lower only TLV 222 on a link, silently diverting IPv6 flows onto an attacker-controlled path while IPv4 monitoring shows zero change.
- Notice it: `show isis database detail` on FRR shows `Extended Reachability` (TLV 22) and `MT Reachability` (TLV 222) diverging unexpectedly on the same link.
- Stop it: authenticate LSPs with RFC 5304 / RFC 5310 and alert on unexpected TLV 222 metric changes in telemetry.

## Further consideration

1. Running MT-ID 0 and MT-ID 2 doubles the number of SPF runs per topology change and grows LSP sizes with TLV 222 and TLV 237. What operational benefits justify that extra Central Processing Unit (CPU) and LSDB cost in a dual-stack network?
2. If you lower `ipv6-unicast-metric` on `r1` without also lowering it on `r3`, what happens to forward versus return IPv6 paths once `r2` is upgraded to dual-stack?

## Reference

- [RFC 5120 §7.2 & §7.4](https://www.rfc-editor.org/rfc/rfc5120#section-7.2): TLV 222 (MT Intermediate Systems) independent per-topology metrics and TLV 237 (MT IPv6 Reachability)
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `ipv6-unicast-metric`
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `show isis database detail`
