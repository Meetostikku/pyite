# One link metric, two topologies (MT-ID 0 and MT-ID 2)

## Scenario

Multi-Topology Intermediate System to Intermediate System (IS-IS) is now running across `r1`, `r3`, and `r4`: Internet Protocol version 4 (IPv4) crosses north via `r2`, while Internet Protocol version 6 (IPv6) crosses south via `r3`. But `r1–r3` carries metric `50`, so `r1`'s IPv6 cost to `2001:db8:2::/64` is a high `70`. The IPv6 team asks you to make the south link cheap. The IPv4 team wants IPv4 to stay on `r2`.

| Node | Interface (`r1–r3`) | Metric now | Metric after |
|------|---------------------|------------|--------------|
| `r1` | `eth2` | `50` | `10` |
| `r3` | `eth1` | `50` | `10` |

## Concepts for this lab

In the previous lab (`isis-ipv6-multi-topology-multi-topology-mt2-frr`, and reading lesson `isis-reading-ipv6-multi-topology`), Request for Comments (RFC) 5120 separated IPv4 (`MT-ID 0`) and IPv6 (`MT-ID 2`) into independent Shortest Path First (SPF) graphs using Type-Length-Value (TLV) 222 and TLV 237. This final lab asks whether that separation also gives you **per-topology traffic engineering**, and what FRR 10.4 lets you do with it.

**Independent TLV 22 vs TLV 222 link metrics, in the protocol.** Under single-topology RFC 5308, IPv4 and IPv6 shared one TLV 22 metric per link — you could never prefer a link for IPv6 while keeping IPv4 off it. RFC 5120 §7.2 gives MT-ID 2 its own **TLV 222 (*MT Intermediate Systems*)** neighbor entry with its own 24-bit metric. So the protocol *can* carry a different cost for IPv6 than for IPv4 on the same link, and implementations that expose it (the vendor tabs below show two) let you set, say, IPv6 to `10` while IPv4 stays at `50`. Then only MT-ID 2 reruns SPF: `r1`'s IPv6 cost to `2001:db8:2::/64` would drop from `50 (r1→r3) + 10 (r3→r4) + 10 (r4's eth3) = 70` to `30`, while IPv4 stays pinned on `r2`.

**What FRR 10.4 does.** FRR 10.4 has one circuit metric per interface (`isis metric`, per level) and writes the same number into both TLV 22 (MT-ID 0) and TLV 222 (MT-ID 2). The two topologies still run separate SPFs over separate graphs — `r2` is still absent from MT-ID 2 — but on a link both topologies share, a metric change moves IPv4 and IPv6 together. Lowering `r1–r3` from `50` to `10` therefore makes the south path cost `30` for IPv6 *and* for IPv4, which ties with IPv4's north path (`10 + 10 + 10 = 30`): IPv4 splits across both paths with Equal-Cost Multi-Path (ECMP), and IPv6, which has only the south path, uses it alone.

**Both ends are outbound-only.** Just like IPv4 wide metrics (`isis-fundamentals-wide-metrics-steering-frr`), TLV 22 and TLV 222 carry **outbound** cost only, so you must update the metric on **both** `r1` (`eth2`) and `r3` (`eth1`) to keep forward and return costs symmetric. In `show isis database detail` on `r4`, you see TLV 22 (`Extended Reachability`) and TLV 222 (`MT Reachability ... ipv6-unicast`) side by side for the exact same neighbor, and on FRR they always carry the same number.

## Before you start

- `isis-reading-ipv6-multi-topology`: per-topology metrics in Multi-Topology IS-IS.
- `isis-ipv6-multi-topology-multi-topology-mt2-frr`: Multi-Topology IS-IS (RFC 5120), TLV 229, TLV 222, and TLV 237.

## One metric, or one per topology?

Start by seeing FRR's single circuit metric in both topologies, in `r1`'s Link State Protocol Data Unit (LSP) as `r4` sees it:

```on:r4
show isis database detail r1.00-00
```

```text
  Extended Reachability: 0000.0000.0003.00 (Metric: 50)
  MT Reachability: 0000.0000.0003.00 (Metric: 50) ipv6-unicast
```

Two entries for the same neighbor, one per topology, with the same number in both.

```mermaid
flowchart LR
  r1["r1"] -->|"MT 0 and MT 2: m50"| r3["r3"]
  r1 -->|"MT 0: m10"| r2["r2 (IPv4 links)"]
  r2 -->|"MT 0: m10"| r4["r4"]
  r3 -->|"MT 0 and MT 2: m10"| r4
```

```show
title: One metric change on r1–r3 moves both topologies
text: After Task 1, r1 and r3 flood new LSPs with TLV 22 and TLV 222 both at 10. IPv6 (MT-ID 2) moves to cost 30 via r3; IPv4 (MT-ID 0) now ties at 30 and splits across r2 and r3.
simulate:
  - {from: r1, to: r3, label: "L2 LSP: TLV 22=10, TLV 222=10", at: 0, color: "#2b8a3e"}
  - {from: r3, to: r4, label: "L2 LSP: TLV 22=10, TLV 222=10", at: 0.9, color: "#2b8a3e"}
  - {path: [h1, r1, r2, r4, h2], label: "IPv4 ECMP via r2 (m30)", at: 2.0, color: "#e8590c"}
  - {path: [h1, r1, r3, r4, h2], label: "IPv4 ECMP via r3 (m30)", at: 2.2, color: "#e8590c"}
  - {path: [h1, r1, r3, r4, h2], label: "IPv6 via r3 (cost 30)", at: 3.4, color: "#2b8a3e"}
```

**Predict.** If you lower the `r1–r3` metric to `10` on both ends, what will `r1`'s IPv6 cost to `2001:db8:2::/64` be? The IPv4 north path costs `10 + 10 + 10 = 30` to `192.168.2.0/24`. What will the south path cost for IPv4, and what does `r1` do with two paths of equal cost?

**Task 1.** On **both** `r1` (`eth2`) and `r3` (`eth1`), set the IS-IS metric to `10`:

```on:r1
configure terminal
interface eth2
 isis metric 10
end
```

```on:r3
configure terminal
interface eth1
 isis metric 10
end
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

Inspect `r1.00-00` again, then both routes on `r1`:

```on:r4
show isis database detail r1.00-00
```

```on:r1
show ip route 192.168.2.0/24
show ipv6 route 2001:db8:2::/64
```

```text
  Known via "isis", distance 115, metric 30, best
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1
  Known via "isis", distance 115, metric 30, best
  * fe80::a8c1:abff:fea5:74ca, via eth2, weight 1
```

### What happened

Both TLV 22 and TLV 222 for `r1–r3` now say `10`. The MT-ID 2 Shortest Path First (SPF) run dropped `r1`'s IPv6 cost to `h2` from `70` to `30` (`10 + 10 + 10`), as the IPv6 team wanted. But the MT-ID 0 SPF saw the same change: the south path now also costs `30` for IPv4, tying the north path, so `r1` installed both as Equal-Cost Multi-Path (ECMP). Half of IPv4's flows now cross `r3`, which the IPv4 team didn't want.

With one circuit metric, you can only give the two topologies different paths through what each topology *contains* (here, `r2` is in MT-ID 0 only), not through different costs on a shared link. Routers that implement separate per-topology metrics (the `isis ipv6 metric` command in the vendors tab above) could have set `10` for IPv6 and kept `50` for IPv4.

> **Think about it:** Suppose `r2` is later upgraded to dual-stack and joins MT-ID 2 with metric `10` on `r1–r2` and `r2–r4`. With `r1–r3` at `10` too, what happens to IPv6 traffic between `r1` and `r4`, and what happens to IPv4?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-ipv6-multi-topology-independent-ipv6-metrics-frr
```

## Security lens

- Where a router supports per-topology metrics, a compromised router or forged Link State Protocol Data Unit (LSP) can lower only TLV 222 on a link, silently diverting IPv6 flows onto an attacker-controlled path while IPv4 monitoring shows zero change.
- Notice it: `show isis database detail` shows `Extended Reachability` (TLV 22) and `MT Reachability` (TLV 222) for the same link; on FRR-originated LSPs they always match, so a mismatch means another router, or a forgery.
- Stop it: authenticate LSPs with RFC 5304 / RFC 5310 and alert on unexpected TLV 222 metric changes in telemetry.

## Further consideration

1. Running MT-ID 0 and MT-ID 2 doubles the number of SPF runs per topology change and grows LSP sizes with TLV 222 and TLV 237. What operational benefits justify that extra Central Processing Unit (CPU) and Link-State Database (LSDB) cost in a dual-stack network?
2. If you lower the metric on `r1`'s end without also lowering it on `r3`'s, what happens to forward versus return paths, for IPv4 and for IPv6?

## Reference

- [RFC 5120 §7.2 & §7.4](https://www.rfc-editor.org/rfc/rfc5120#section-7.2): TLV 222 (MT Intermediate Systems) with its own per-topology metric field, and TLV 237 (MT IPv6 Reachability)
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis metric` (one circuit metric per level) and `show isis database detail`
