# Single-topology IPv6 IS-IS (RFC 5308) and the blackhole

## Scenario

You are rolling out Internet Protocol version 6 (IPv6) across a four-router Level 2 Intermediate System to Intermediate System (IS-IS) diamond (`r1–r4`) serving dual-stack hosts `h1` and `h2`. North transit router `r2` (FRRouting, FRR) is a legacy **Internet Protocol version 4 (IPv4) only** box not yet upgraded for IPv6, even though the north path (`r1–r2–r4`, metric `10 + 10 = 20`) is cheaper than the dual-stack south path (`r1–r3–r4`, metric `50 + 10 = 60`).

At startup, IPv4 Level 2 IS-IS is converged across all four routers so IPv4 `h1 ↔ h2` crosses `r2`, and IPv6 addresses are configured on `h1`, `h2`, `r1`, `r3`, and `r4`. In this lab you enable single-topology IPv6 IS-IS and witness the textbook IPv6 blackhole.

| Node | Platform | Role | Loopbacks | South / north transit links |
|------|----------|------|-----------|-----------------------------|
| `r1` | Nokia Service Router Linux (SR Linux) | Dual-stack west | `10.255.0.1/32`, `2001:db8:ffff::1/128` | `e1-1` → r2 (m10, IPv4), `e1-2` → r3 (m50, dual-stack) |
| `r2` | FRR | **IPv4-only** north | `10.255.0.2/32` | `eth1` → r1 (m10), `eth2` → r4 (m10) |
| `r3` | SR Linux | Dual-stack south | `10.255.0.3/32`, `2001:db8:ffff::3/128` | `e1-1` → r1 (m50), `e1-2` → r4 (m10) |
| `r4` | FRR | Dual-stack east | `10.255.0.4/32`, `2001:db8:ffff::4/128` | `eth1` → r2 (m10, IPv4), `eth2` → r3 (m10, dual-stack) |

## Concepts for this lab

This is the first lab in the IPv6 and Multi-Topology IS-IS series. For the complete deep dive on single-topology versus multi-topology IS-IS, see the reading lesson `isis-reading-ipv6-multi-topology`; everything you need for this lab is taught below.

**How RFC 5308 adds IPv6 to IS-IS.** Because Open Shortest Path First (OSPF) rode inside IPv4 packets, adding IPv6 forced engineers to build a brand-new protocol (OSPFv3). Because IS-IS runs directly over Connectionless Network Service (CLNS) using extensible Type-Length-Value (TLV) blocks, **Request for Comments (RFC) 5308** added IPv6 to the exact same process and Link State Protocol Data Unit (LSP) by plugging in one protocol identifier and two TLVs:

- **TLV 129 — Protocols Supported (RFC 5308 §4):** carries 1-byte Network Layer Protocol Identifiers (NLPIDs) inside both Intermediate System Hellos (IIHs) and LSPs — `0xcc` for IPv4 and `0x8e` for IPv6 (`Protocols Supported: IPv4, IPv6`) — so every neighbor knows which address families a router speaks.
- **TLV 232 — IPv6 Interface Address (RFC 5308 §3):** plays a dual role. Inside **IIHs** it carries the interface's **link-local (`fe80::`)** address, which neighbors install directly as the IPv6 forwarding next hop (even if the transit link has no global `/127` configured); inside **LSPs** it carries global interface addresses (`IPv6 Interface Address: 2001:db8:ffff::4`).
- **TLV 236 — IPv6 Reachability (RFC 5308 §2):** advertises attached IPv6 subnets with a 32-bit metric, three control flags (`U` Up/Down for L2→L1 loop prevention, `X` External, `S` Sub-TLV), prefix length (`0–128`), and the compressed prefix (`IPv6 Reachability: 2001:db8:2::/64 (Metric: 10)`).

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

**The single-topology trap (congruent topologies).** Notice what RFC 5308 left out: a separate neighbor-link TLV for IPv6. In single-topology mode, IPv4 and IPv6 share **one Shortest Path First (SPF) tree** computed solely from TLV 22 (*Extended IS Reachability*). It is like planning an electric-car trip using only a gas-station map — the shortest route sends you onto a highway with no chargers even though a slightly longer road has chargers all the way.

**RFC 5308 §5** warns that single-topology requires **congruent topologies** — every router and link in the IPv4 graph must also forward IPv6. Walk through what `r1`'s SPF computes in our diamond:
1. `r1` runs one SPF over TLV 22 and finds `r1 → r2 → r4` (`10 + 10 = 20`) beats `r1 → r3 → r4` (`50 + 10 = 60`).
2. `r1` attaches both `r4`'s IPv4 prefixes (TLV 135) and IPv6 prefixes (TLV 236, `2001:db8:2::/64`) to vertex `r4` in that single tree.
3. To install `2001:db8:2::/64`, `r1` looks for an IPv6 next hop toward `r2` on `ethernet-1/1.0`. Because `r2` is IPv4-only and sends no TLV 232 (`fe80::`) in its Hello, `r1` has no valid IPv6 next hop and drops `2001:db8:2::/64` completely.

**Why mixed-vendor networks fail asymmetrically.** Worse still, vendors disagree on how strictly to enforce RFC 5308 §5: SR Linux follows the RFC literally and blackholes `2001:db8:2::/64` on `r1`, whereas FRR prunes routers lacking NLPID `0x8e` (`r2`) from its IPv6 SPF and installs `2001:db8:1::/64` south via `r3` on `r4`.

In `show` output, this failure looks deceptively healthy at first glance: `show isis database detail` on `r4` displays `Protocols Supported: IPv4, IPv6`, TLV 232 (`2001:db8:ffff::4`), and TLV 236 (`2001:db8:2::/64`) cleanly on `r1`, `r3`, and `r4`, while `r2.00-00` lists `IPv4` only. Yet `show network-instance default route-table ipv6-unicast summary` on `r1` omits `2001:db8:2::/64` entirely, so `h1`'s `ping -6 2001:db8:2::10` fails while IPv4 `ping 192.168.2.10` keeps working over `r2`.

Even raising the IPv4 metric on `r1–r2` to force traffic south would be a poor workaround during a phased carrier rollout, because it would yank production IPv4 traffic off the primary north path just to keep IPv6 alive. That is why phased IPv6 rollouts require Multi-Topology IS-IS (next lab).

## Before you start

- `isis-reading-ipv6-multi-topology`: RFC 5308 single-topology TLVs and the congruent-topology blackhole.
- `isis-fundamentals-wide-metrics-steering`: Level 2 LSPs, TLV 22 and TLV 135 wide metrics, and SR Linux ↔ FRR point-to-point (P2P) peering.

## Reproducing the single-topology IPv6 blackhole

```show
title: Single-topology RFC 5308 IPv6 blackhole at r1
text: Under single-topology SPF, r1's winning path to r4 crosses IPv4-only r2 (cost 20 < 60), so IPv6 to h2 fails while IPv4 succeeds.
simulate:
  - {path: [h1, r1, r2, r4, h2], label: "IPv4 ok via r2 (cost 30)", at: 0, color: "#2b8a3e"}
  - {path: [h1, r1], label: "IPv6 to 2001:db8:2::10", at: 1.8, color: "#e8590c"}
  - {from: r1, to: h1, label: "ICMPv6 No Route (blackhole!)", at: 2.6, color: "#c92a2a"}
```

**Predict.** Before enabling single-topology IPv6 on `r1`, `r3`, and `r4`, predict which TLVs (`232` and `236`) will appear in `r4`'s Link-State Database (LSDB), whether `r1` will install a route to `2001:db8:2::/64`, and what `ping -6 2001:db8:2::10` from `h1` will return.

**Task 1.** Enable **single-topology** IPv6 IS-IS (RFC 5308) on `r1`, `r3` (SR Linux), and `r4` (FRR) — leaving `r2` untouched as IPv4-only:

```on:r1
enter candidate
set / network-instance default protocols isis instance core ipv6-unicast admin-state enable
set / network-instance default protocols isis instance core interface system0.0 ipv6-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/3.0 ipv6-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv6-unicast admin-state enable
commit now
```

```on:r3
enter candidate
set / network-instance default protocols isis instance core ipv6-unicast admin-state enable
set / network-instance default protocols isis instance core interface system0.0 ipv6-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/1.0 ipv6-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv6-unicast admin-state enable
commit now
```

```on:r4
configure terminal
interface lo
 ipv6 router isis core
exit
interface eth2
 ipv6 router isis core
exit
interface eth3
 ipv6 router isis core
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet2
     ipv6 router isis core
    router isis core
     address-family ipv6
      single-topology
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/configuration/xe-16/isis-xe-16-book.html
eos:
  cmd: |
    interface Ethernet2
     isis enable core
    router isis core
     address-family ipv6 unicast
      single-topology
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Inspect the single-topology LSDB on `r4`, check IPv6 routes on `r1` and `r4`, and test IPv6 connectivity from `h1`:

```on:r4
show isis database detail
show ipv6 route isis
```

```on:r1
show network-instance default route-table ipv6-unicast summary
```

```bash on:h1
ping -6 -c 2 -W 1 2001:db8:2::10
```

### What happened

You reproduced the exact single-topology blackhole warned about in RFC 5308 §5. On `r4`, `r1.00-00`, `r3.00-00`, and `r4.00-00` advertise `Protocols Supported: IPv4, IPv6`, `IPv6 Interface Address` (TLV 232), and `IPv6 Reachability` (TLV 236), while `r2.00-00` advertises `IPv4` only. SR Linux `r1` ran one shared SPF over TLV 22, saw `r1 → r2 → r4` (metric `20`) beat `r1 → r3 → r4` (metric `60`), found no IPv6 next hop toward `r2`, and dropped `2001:db8:2::/64` so `h1`'s `ping -6` failed.

<details class="deeper"><summary>Going deeper: SR Linux vs FRR pruning under single-topology RFC 5308</summary>

Look at `show ipv6 route isis` on FRR `r4` for a sharp vendor contrast: FRR 10.4 prunes non-IPv6 routers (missing NLPID `0x8e`) from its IPv6 SPF even in single-topology mode, installing `2001:db8:1::/64` south via `r3` (metric `70`). SR Linux 25.10 follows RFC 5308 §5 strictly and blackholes the route. Mixed-vendor single-topology therefore breaks asymmetrically — making RFC 5120 Multi-Topology IS-IS essential unless 100% of the network is dual-stack.

</details>

> **Think about it:** Suppose you tried to work around this blackhole by raising IPv4 metric on `r1–r2` above `50` so both IPv4 and IPv6 crossed `r3`. Why is that unacceptable during a phased carrier IPv6 rollout?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-ipv6-multi-topology-single-topology-blackhole
```

Then continue with **Next lab ▶**.

## Security lens

- Under single-topology RFC 5308, an attacker or misconfigured router that strips NLPID `0x8e` (IPv6) on one preferred transit node can silently blackhole IPv6 across the backbone while IPv4 continues to pass health checks.
- Because IPv6 next hops rely on link-local addresses inside TLV 232 of Hellos, a spoofed Hello on a shared segment can redirect IPv6 traffic without touching IPv4.
- Notice it: `show isis database detail` on FRR shows a transit router missing `IPv6` under `Protocols Supported`, while `show network-instance default route-table ipv6-unicast summary` on SR Linux drops remote IPv6 prefixes.
- Stop it: migrate to Multi-Topology IS-IS (RFC 5120, next lab) and authenticate Hellos and LSPs (RFC 5304).

## Further consideration

1. In a greenfield 100% dual-stack carrier core where every router and link runs IPv4 and IPv6 identically, when is single-topology (RFC 5308) preferred over Multi-Topology IS-IS?
2. Why did both SR Linux and FRR install link-local (`fe80::...`) IPv6 next hops from TLV 232 instead of global `/127` addresses, and what diagnostic drawback does that introduce for `traceroute -6`?

## Reference

- [RFC 5308 §2–§5](https://www.rfc-editor.org/rfc/rfc5308#section-2): Single-topology IPv6 IS-IS — TLV 236, TLV 232, NLPID `0x8e`, and the congruent-topology requirement
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux `ipv6-unicast` configuration
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR `ipv6 router isis`
