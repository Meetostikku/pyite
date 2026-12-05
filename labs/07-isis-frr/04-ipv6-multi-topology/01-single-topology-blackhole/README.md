# Single-topology IPv6 IS-IS (RFC 5308) and the broken return path

## Scenario

You are rolling out Internet Protocol version 6 (IPv6) across a four-router Level 2 Intermediate System to Intermediate System (IS-IS) diamond (`r1–r4`) serving dual-stack hosts `h1` and `h2`. All four routers run FRRouting (FRR). North transit router `r2` is **half-upgraded**: its loopback already has an IPv6 address in IS-IS, but its links are still **Internet Protocol version 4 (IPv4) only**, even though the north path (`r1–r2–r4`, metric `10 + 10 = 20`) is cheaper than the dual-stack south path (`r1–r3–r4`, metric `50 + 10 = 60`).

At startup, IPv4 Level 2 IS-IS is converged across all four routers so IPv4 `h1 ↔ h2` crosses `r2`, and IPv6 addresses are configured on `h1`, `h2`, `r1`, `r3`, and `r4`. In this lab you enable single-topology IPv6 IS-IS and watch IPv6 break on a path that IPv4 uses happily.

| Node | Platform | Role | Loopbacks | South / north transit links |
|------|----------|------|-----------|-----------------------------|
| `r1` | FRR | Dual-stack west | `10.255.0.1/32`, `2001:db8:ffff::1/128` | `eth1` → r2 (m10, IPv4), `eth2` → r3 (m50, dual-stack) |
| `r2` | FRR | North, **IPv4-only links** | `10.255.0.2/32`, `2001:db8:ffff::2/128` | `eth1` → r1 (m10), `eth2` → r4 (m10) |
| `r3` | FRR | Dual-stack south | `10.255.0.3/32`, `2001:db8:ffff::3/128` | `eth1` → r1 (m50), `eth2` → r4 (m10) |
| `r4` | FRR | Dual-stack east | `10.255.0.4/32`, `2001:db8:ffff::4/128` | `eth1` → r2 (m10, IPv4), `eth2` → r3 (m10, dual-stack) |

## Concepts for this lab

This is the first lab in the IPv6 and Multi-Topology IS-IS series. For the complete deep dive on single-topology versus multi-topology IS-IS, see the reading lesson `isis-reading-ipv6-multi-topology`; everything you need for this lab is taught below.

**How RFC 5308 adds IPv6 to IS-IS.** Because Open Shortest Path First (OSPF) rode inside IPv4 packets, adding IPv6 forced engineers to build a brand-new protocol (OSPFv3). Because IS-IS runs directly over Connectionless Network Service (CLNS) using extensible Type-Length-Value (TLV) blocks, **Request for Comments (RFC) 5308** added IPv6 to the exact same process and Link State Protocol Data Unit (LSP) by plugging in one protocol identifier and two TLVs:

- **TLV 129 — Protocols Supported (RFC 5308 §4):** carries 1-byte Network Layer Protocol Identifiers (NLPIDs) inside both Intermediate System Hellos (IIHs) and LSPs — `0xcc` for IPv4 and `0x8e` for IPv6 (`Protocols Supported: IPv4, IPv6`) — so every neighbor knows which address families a router speaks. FRR adds `0x8e` as soon as any interface of the router has `ipv6 router isis`, even only its loopback.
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

**RFC 5308 §5** warns that single-topology requires **congruent topologies** — every router and link in the IPv4 graph must also forward IPv6. Walk through what a strict implementation on `r1` computes in our diamond:
1. `r1` runs one SPF over TLV 22 and finds `r1 → r2 → r4` (`10 + 10 = 20`) beats `r1 → r3 → r4` (`50 + 10 = 60`).
2. `r1` attaches both `r4`'s IPv4 prefixes (TLV 135) and IPv6 prefixes (TLV 236, `2001:db8:2::/64`) to vertex `r4` in that single tree.
3. To install `2001:db8:2::/64`, `r1` looks for an IPv6 next hop toward `r2` on `eth1`. Because `r2`'s links are IPv4-only and its Hello carries no TLV 232 (`fe80::`), `r1` has no valid IPv6 next hop and drops `2001:db8:2::/64` completely: a blackhole.

**Why implementations fail differently.** Vendors disagree on how to handle a non-congruent topology. A strict one blackholes, as above. FRR 10.4 tries to help: its IPv6 SPF prunes routers that do not announce IPv6 in TLV 129. That works for a router with no IPv6 at all. But this lab's `r2` is half-upgraded: its loopback runs IPv6 in IS-IS, so it announces `0x8e` and stays in FRR's IPv6 tree even though none of its links can carry IPv6. Each router then picks the IPv6 next hop it can, and the result is a forwarding loop between `r3` and `r4` instead of a blackhole.

In `show` output, this failure looks deceptively healthy at first glance: `show isis database detail` on `r4` displays `Protocols Supported: IPv4, IPv6`, TLV 232 (`IPv6 Interface Address`), and TLV 236 (`IPv6 Reachability`) cleanly on `r1`, `r3`, and `r4`, and even `r2.00-00` lists `IPv6`. Yet `h1`'s `ping -6 2001:db8:2::10` fails while IPv4 `ping 192.168.2.10` keeps working over `r2`.

Even raising the IPv4 metric on `r1–r2` to force traffic south would be a poor workaround during a phased carrier rollout, because it would yank production IPv4 traffic off the primary north path just to keep IPv6 alive. That is why phased IPv6 rollouts require Multi-Topology IS-IS (next lab).

## Before you start

- `isis-reading-ipv6-multi-topology`: single-topology versus multi-topology IS-IS, TLVs 229, 222, 236 and 237.
- `isis-fundamentals-wide-metrics-steering-frr`: Level 2 LSPs, TLV 22 and TLV 135 wide metrics, and point-to-point (P2P) peering.

## Reproducing the single-topology IPv6 failure

```show
title: Single-topology RFC 5308 and a half-upgraded r2
text: IPv4 crosses r2 happily. IPv6 reaches h2 via r3, but h2's reply to 2001:db8:1::/64 bounces between r4 and r3, because each thinks the other is closer to r2's shortcut.
simulate:
  - {path: [h1, r1, r2, r4, h2], label: "IPv4 ok via r2 (cost 30)", at: 0, color: "#2b8a3e"}
  - {path: [h1, r1, r3, r4, h2], label: "IPv6 request via r3", at: 1.8, color: "#e8590c"}
  - {path: [h2, r4, r3, r4, r3], label: "IPv6 reply loops", at: 3.2, color: "#c92a2a"}
```

**Predict.** Before enabling single-topology IPv6 on `r1`, `r3`, and `r4`, predict which TLVs (`232` and `236`) will appear in `r4`'s Link-State Database (LSDB), which way `r3` and `r4` will send traffic for each other's hosts, and what `ping -6 2001:db8:2::10` from `h1` will return.

**Task 1.** Enable **single-topology** IPv6 IS-IS (RFC 5308) on the links and loopbacks of `r1`, `r3` and `r4`, leaving `r2` untouched:

```on:r1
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

```on:r3
configure terminal
interface lo
 ipv6 router isis core
exit
interface eth1
 ipv6 router isis core
exit
interface eth2
 ipv6 router isis core
exit
end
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

Give it about 20 seconds, then inspect the single-topology LSDB on `r4`, compare IPv6 routes on `r3` and `r4`, and test IPv6 from `h1`:

```on:r4
show isis database detail
show ipv6 route isis
```

```on:r3
show ipv6 route 2001:db8:1::/64
```

```on:r4
show ipv6 route 2001:db8:1::/64
```

```bash on:h1
ping -6 -c 2 -W 1 2001:db8:2::10
```

The ping fails. Watch where its packets go from `r4`'s shell while you ping again:

```bash on:r4
timeout 8 tcpdump -nni any -c 8 'icmp6 and (icmp6[0]==128 or icmp6[0]==129)'
```

```text
eth2  In  IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, id 524, seq 1, length 64
eth3  Out IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, id 524, seq 1, length 64
eth3  In  IP6 2001:db8:2::10 > 2001:db8:1::10: ICMP6, echo reply, id 524, seq 1, length 64
eth2  Out IP6 2001:db8:2::10 > 2001:db8:1::10: ICMP6, echo reply, id 524, seq 1, length 64
eth2  In  IP6 2001:db8:2::10 > 2001:db8:1::10: ICMP6, echo reply, id 524, seq 1, length 64
eth2  Out IP6 2001:db8:2::10 > 2001:db8:1::10: ICMP6, echo reply, id 524, seq 1, length 64
```

### What happened

You reproduced the congruence failure RFC 5308 §5 warns about. On `r4`, `r1.00-00`, `r3.00-00` and `r4.00-00` advertise `Protocols Supported: IPv4, IPv6`, `IPv6 Interface Address` (TLV 232) and `IPv6 Reachability` (TLV 236), and so does `r2.00-00`, because of its loopback.

The request got through: `r1` sent it to `r3` (its only IPv6 neighbor), and `r3` and `r4` forwarded it to `h2`. The reply didn't.

`r3` computes its single tree over TLV 22: its shortest way to `r1` is `r3 → r4 → r2 → r1` (`10 + 10 + 10 = 30`, against `50` direct), so it sends `2001:db8:1::/64` towards `r4`, at metric `40`. `r4` can't use its IPv4-only link to `r2`, so it sends the same prefix back to `r3`. The reply bounces between `r3` and `r4` until its hop limit runs out: in the capture, the same echo reply goes in and out of `r4`'s eth2 again and again.

### What if `r2` didn't speak IPv6 at all?

**Predict:** take the IPv6 off `r2`'s loopback in IS-IS, so `r2` announces only IPv4. Does IPv6 get better or worse?

```on:r2
configure terminal
interface lo
 no ipv6 router isis core
end
```

```bash on:h1
ping -6 -c 2 -W 1 2001:db8:2::10
```

After about 20 seconds the ping works. FRR leaves a router whose TLV 129 lacks IPv6 out of its IPv6 SPF, so `r3` and `r4` now compute IPv6 paths that avoid `r2` entirely. That is FRR being kind; RFC 5308 doesn't promise it, and a stricter router would blackhole the prefixes behind `r2` instead. Either way the design depends on every router's IPv6 state matching its links. Put `r2` back as it was, for the next lab:

```on:r2
configure terminal
interface lo
 ipv6 router isis core
end
```

> **Think about it:** Suppose you tried to work around this failure by raising the IPv4 metric on `r1–r2` above `50` so both IPv4 and IPv6 crossed `r3`. Why is that unacceptable during a phased carrier IPv6 rollout?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-ipv6-multi-topology-single-topology-blackhole-frr
```

Then continue with **Next lab ▶**.

## Security lens

- Under single-topology RFC 5308, one router that announces IPv6 (Network Layer Protocol Identifier, NLPID `0x8e`) without carrying it on its links, by mistake or on purpose, can break IPv6 across the backbone while IPv4 continues to pass health checks.
- Because IPv6 next hops rely on link-local addresses inside TLV 232 of Hellos, a spoofed Hello on a shared segment can redirect IPv6 traffic without touching IPv4.
- Notice it: `show isis database detail` shows which routers list `IPv6` under `Protocols Supported`, and `show ipv6 route` on two neighbors that point at each other for the same prefix is a loop.
- Stop it: migrate to Multi-Topology IS-IS (RFC 5120, next lab) and authenticate Hellos and LSPs (RFC 5304).

## Further consideration

1. In a greenfield 100% dual-stack carrier core where every router and link runs IPv4 and IPv6 identically, when is single-topology (RFC 5308) preferred over Multi-Topology IS-IS?
2. Why did FRR install link-local (`fe80::...`) IPv6 next hops from TLV 232 instead of global `/127` addresses, and what diagnostic drawback does that introduce for `traceroute -6`?

## Reference

- [RFC 5308 §2–§5](https://www.rfc-editor.org/rfc/rfc5308#section-2): Single-topology IPv6 IS-IS — TLV 236, TLV 232, NLPID `0x8e`, and the congruent-topology requirement
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR `ipv6 router isis`
