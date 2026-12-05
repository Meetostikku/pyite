# Multi-Topology IS-IS (RFC 5120) on FRR

## Scenario

Single-topology Internet Protocol version 6 (IPv6) Intermediate System to Intermediate System (IS-IS) is now running on `r1`, `r3`, and `r4`, while `r2`'s links remain Internet Protocol version 4 (IPv4) only. Because IPv4 and IPv6 share one Shortest Path First (SPF) tree, IPv6 replies to `h1` loop between `r3` and `r4`. In this lab you migrate `r1`, `r3`, and `r4` to Multi-Topology (MT) IS-IS so IPv4 stays on the cheap north path (`r2`) while IPv6 routes cleanly over the dual-stack south path (`r3`).

| Node | Platform | MT topologies after this lab | Active transit path |
|------|----------|------------------------------|---------------------|
| `r1` | FRRouting (FRR) | MT-ID 0 (IPv4) + MT-ID 2 (IPv6) | IPv4 → `r2`, IPv6 → `r3` |
| `r2` | FRR | MT-ID 0 (IPv4 links) | IPv4 north transit |
| `r3` | FRR | MT-ID 0 (IPv4) + MT-ID 2 (IPv6) | IPv6 south transit |
| `r4` | FRR | MT-ID 0 (IPv4) + MT-ID 2 (IPv6) | IPv4 → `r2`, IPv6 → `r3` |

## Concepts for this lab

In the previous lab (`isis-ipv6-multi-topology-single-topology-blackhole-frr`, and reading lesson `isis-reading-ipv6-multi-topology`), single-topology Request for Comments (RFC) 5308 broke IPv6 because IPv4 and IPv6 shared one Type-Length-Value (TLV) 22 graph that preferred `r2`, whose links are IPv4-only. This lab separates the two address families using **RFC 5120 Multi-Topology IS-IS**.

**Two Multi-Topology IDs (MT-IDs), two independent SPFs.** **RFC 5120** lets one IS-IS process build separate link graphs and run independent Shortest Path First (SPF) calculations per 12-bit MT-ID (`0–4095`). Standard IDs keep every vendor aligned (RFC 5120 §7.5): **MT-ID 0** is the standard IPv4 unicast topology, and **MT-ID 2** is the IPv6 unicast topology.

**MT-ID 0 (IPv4 unicast)** keeps classic TLV 22 and TLV 135 — including `r1`, `r2`, `r3`, and `r4`. IPv4-only routers like `r2` need **zero configuration changes**: they keep speaking TLV 22/135 and ignore unknown MT TLVs, so IPv4 stays on the cheaper north path (`r2`, cost `30`).

**MT-ID 2 (IPv6 unicast)** builds its own independent graph using three tagged TLVs:

- **Hello negotiation — TLV 229 (*Multi-Topology*, RFC 5120 §7.1):** carried in Intermediate System Hellos (IIHs) and Link State Protocol Data Unit (LSP) fragment 0 (`MT Router Info: ipv4-unicast, ipv6-unicast`). A link joins MT-ID 2 only when **both** peers advertise `MT-ID 2` in their Hellos — because `r2` never sends TLV 229, neither `r1` nor `r4` ever puts `r2` into the IPv6 graph.
- **Separate link graph — TLV 222 (*MT Intermediate Systems*, RFC 5120 §7.2):** carries neighbor links and separate 24-bit metrics tagged to `MT-ID 2` (`MT Reachability: 0000.0000.0003.00 (Metric: 50) ipv6-unicast`), building an `r1–r3–r4` graph that excludes `r2`.

Once TLV 222 builds the graph, **TLV 237 (*MT IPv6 Reachability*, RFC 5120 §7.4)** replaces TLV 236 and binds IPv6 prefixes strictly to `MT-ID 2` (`MT IPv6 Reachability: 2001:db8:2::/64 (Metric: 10) ipv6-unicast`). `r1` then runs MT-ID 2 SPF over TLV 222 alone, installs `2001:db8:2::/64` at cost `50 + 10 + 10 = 70` via `r3`'s link-local `fe80::...` (still learned from TLV 232 in `r3`'s Hello), and leaves MT-ID 0 IPv4 untouched via `r2`.

**Migration and what you see in `show` output.** In FRR, `topology ipv6-unicast` under `router isis` turns MT-ID 2 on. Because TLV 237 and TLV 236 are distinct TLVs, all IPv6 routers in the domain (`r1`, `r3`, and `r4`) must switch to MT-ID 2 together (or use transition mode during a live migration, RFC 5120 §9). After Tasks 1 and 2, `show isis database detail` on `r4` shows `MT Reachability` and `MT IPv6 Reachability` on `r1`, `r3`, and `r4` while `r2.00-00` carries only MT-ID 0 TLVs, and **Capture** on `r3–r4` shows TLV 229 in every point-to-point (P2P) Hello.

```figure
type: header
title: "TLV 222 MT Intermediate Systems (RFC 5120 §7.2), one neighbor entry"
fields:
  - {name: "Type", bits: 8, value: "222"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow; the neighbor entry below can repeat"}
  - {name: "Reserved", bits: 4, value: 0, about: "Unused, sent as zero"}
  - {name: "MT ID", short: "MT-ID", bits: 12, value: 2, highlight: true, about: "Multi-Topology ID: which topology these metrics belong to"}
  - {name: "Neighbor System ID", bits: 48, about: "The router at the far end of the link"}
  - {name: "Pseudonode ID", bits: 8, about: "0 for a router, non-zero when the neighbor is a LAN pseudonode"}
  - {name: "Default Metric", bits: 24, about: "Cost of the link in this topology, outbound from the advertising router"}
  - {name: "Sub-TLVs Length", bits: 8, about: "Bytes of sub-TLVs that follow"}
  - {name: "Sub-TLVs", bytes: "0-244", about: "Optional extra attributes of this neighbor"}
```

## Before you start

- `isis-reading-ipv6-multi-topology`: Multi-Topology IS-IS, MT-IDs, and TLVs 229, 222 and 237.
- `isis-ipv6-multi-topology-single-topology-blackhole-frr`: single-topology IPv6 IS-IS (RFC 5308) and the congruent-topology failure.

## Migrating to Multi-Topology IPv6 (MT-ID 2)

<details class="deeper"><summary>Going deeper: RFC 5308 vs RFC 5120 TLV recap and migration rule</summary>

| Function | Single-Topology (RFC 5308) | Multi-Topology MT-ID 2 (RFC 5120) |
|---|---|---|
| Capability | TLV 129 (Network Layer Protocol Identifier, NLPID `0x8e`) | TLV 229 (`M-Topologies`: MT 0, MT 2) |
| Neighbor graph | Shared TLV 22 | Separate TLV 222 (`MT-ISN`) |
| IPv6 prefixes | TLV 236 | TLV 237 (`MT IPv6 Reachability`) |
| Next-hop link-local | TLV 232 (in IIH) | TLV 232 (in IIH) |

Because TLV 237 and TLV 236 are distinct TLVs, an MT-only router will not exchange IPv6 routes with a single-topology-only router. Every IPv6 router in the domain must switch to MT-ID 2 together (or use transition mode during migration, RFC 5120 §9).

</details>

```show
title: Incongruent forwarding under RFC 5120 Multi-Topology IS-IS
text: After Tasks 1 and 2, Live mode animates MT-ID 2 Hellos (TLV 229) on r3–r4. Simulate shows IPv4 (MT 0) crossing r2 while IPv6 (MT 2) crosses r3.
live: {link: "r3:eth2", filter: "isis", match: "HELLO", label: "P2P IIH (TLV 229)", color: "#1c7ed6"}
simulate:
  - {path: [h1, r1, r2, r4, h2], label: "IPv4 (MT 0) via r2", at: 0, every: 3.5, color: "#e8590c"}
  - {path: [h1, r1, r3, r4, h2], label: "IPv6 (MT 2) via r3", at: 1.5, every: 3.5, color: "#2b8a3e"}
```

**Predict.** Before switching `r1`, `r3`, and `r4` to Multi-Topology IPv6, predict which TLV replaces TLV 236 in `show isis database detail`, whether `r1`'s IPv6 next hop will be link-local (`fe80::`) or global (`2001:db8:...`), and which router IPv4 versus IPv6 traceroutes will cross.

**Task 1.** On **both** `r1` and `r3`, enable Multi-Topology IPv6 (`topology ipv6-unicast`):

```on:r1
configure terminal
router isis core
 topology ipv6-unicast
exit
end
```

```on:r3
configure terminal
router isis core
 topology ipv6-unicast
exit
end
```

```on:r1
show isis database detail r1.00-00
```

`r1`'s LSP now carries `MT Router Info: ipv6-unicast` (TLV 229), `MT Reachability: 0000.0000.0003.00 (Metric: 50) ipv6-unicast` (TLV 222) and `MT IPv6 Reachability` (TLV 237), and no TLV 236 any more. `h1`'s IPv6 still fails: `r4` speaks only single-topology IPv6, so it can't follow `r1` and `r3` into MT-ID 2 yet.

**Task 2.** On `r4`, enable Multi-Topology IPv6 (`topology ipv6-unicast`):

```on:r4
configure terminal
router isis core
 topology ipv6-unicast
exit
end
```

```vendors
ios-xe:
  cmd: |
    router isis core
     address-family ipv6
      multi-topology
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/configuration/xe-16/isis-xe-16-book.html
eos:
  cmd: |
    router isis core
     address-family ipv6 unicast
      multi-topology
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Wait about 20 seconds for `r3`'s next point-to-point (P2P) Hello carrying TLV 229 to reach `r4` and for the routers to rerun SPF, then inspect the Link-State Database (LSDB), routing tables, and both IPv4 and IPv6 traceroutes:

```on:r4
show isis database detail
show ipv6 route isis
```

```on:r1
show ip route 192.168.2.0/24
show ipv6 route isis
```

```bash on:h1
ping -c 2 192.168.2.10 && ping -6 -c 2 2001:db8:2::10
traceroute -n -q1 -w1 192.168.2.10
traceroute -6 -n -q1 -w1 2001:db8:2::10
```

Open **Capture** on `r3–r4` with the **IS-IS** preset and inspect a `P2P HELLO` to verify TLV 229 (`Multi Topology: IPv6 unicast 0x002`) and TLV 232 (`fe80::...`).

### What happened

Enabling MT-ID 2 split SPF into two independent graphs inside one IS-IS instance. On `r4`, `r1.00-00`, `r3.00-00`, and `r4.00-00` now carry TLV 229, TLV 222 (`r1–r3` and `r3–r4` only), and TLV 237, while `r2.00-00` has zero MT TLVs: its loopback's TLV 236 is single-topology, and the MT routers ignore it. So `2001:db8:ffff::2` is now unreachable over IPv6, which is honest: `r2` has no IPv6 links. MT-ID 0 (IPv4) kept `r2` as the shortest path (`10.0.1.1`), while MT-ID 2 (IPv6) routed `2001:db8:2::/64` south via `r3`'s link-local `fe80::...` at metric `70` (`50 + 10 + 10`).

> **Think about it:** Why did `r1` install `r3`'s **link-local** address (`fe80::...`) as its IPv6 next hop instead of `2001:db8:0:2::1`? How does that help operators who want to run unnumbered global IPv6 core links?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-ipv6-multi-topology-multi-topology-mt2-frr
```

Then continue with **Next lab ▶**.

## Security lens

- Incongruent IPv4 and IPv6 paths mean IPv4 and IPv6 traffic between the same two hosts traverse different routers — potentially bypassing an IPv4-only firewall or packet-inspection appliance sitting on `r2`.
- Dropping or stripping TLV 229 in Hellos on a single link tears down only the MT-ID 2 IPv6 topology while leaving IPv4 completely green.
- Notice it: `show isis database detail` shows missing `MT Reachability` (TLV 222) on a dual-stack link, and `traceroute` vs `traceroute -6` follow different hops.
- Stop it: enforce identical security policies on both IPv4 and IPv6 transit paths and authenticate all IS-IS PDUs (RFC 5304).

## Further consideration

1. Switching a live dual-stack network from single-topology (TLV 236) to multi-topology (TLVs 222/237) is a flag day unless staged carefully. How does RFC 5120 §9 ("Transition") recommend migrating a production core without dropping IPv6 traffic?
2. RFC 5120 defines up to 4096 MT-IDs, yet modern traffic-engineered networks overwhelmingly use IS-IS Flex-Algo (RFC 9350) rather than custom MT-IDs for low-latency versus high-bandwidth paths. What operational overhead makes Flex-Algo scale better than per-SLA Multi-Topology?

## Reference

- [RFC 5120 §5, §7.1–§7.4 & §9](https://www.rfc-editor.org/rfc/rfc5120#section-7.1): Multi-Topology IS-IS — MT-ID 2 independent SPF, TLV 229, TLV 222, TLV 237, and transition mode
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `topology ipv6-unicast`
