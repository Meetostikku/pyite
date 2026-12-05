# LSPs, TLVs, flooding, and Shortest Path First (SPF)

## Scenario

Three of the four routers (`r1`, `r2`, and `r3`) are now running Level 2 Intermediate System to Intermediate System (IS-IS) across both Nokia Service Router Linux (SR Linux) and FRRouting (FRR). Only `r4` (FRR) is still silent, leaving the diamond open on the east side. In this lab you bring `r4` online, watch its Link State Protocol Data Unit (LSP) flood both halves of the ring, and compare how SR Linux and FRR build their routing tables from the exact same database.

| Node | Platform | Loopback | NET (Network Entity Title) | Transit interfaces |
|------|----------|----------|-----|--------------------|
| `r1` | SR Linux | `10.255.0.1/32` (`system0`) | `49.0001.0000.0000.0001.00` | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3 |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| `r3` | SR Linux | `10.255.0.3/32` (`system0`) | `49.0001.0000.0000.0003.00` | `e1-1` `10.0.2.1/31` → r1, `e1-2` `10.0.4.0/31` → r4 |
| `r4` | FRR | `10.255.0.4/32` (`lo`) | `49.0001.0000.0000.0004.00` | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.1/31` → r3 |

## Concepts for this lab

In the first two labs (`isis-fundamentals-below-ip-three-way`, `isis-fundamentals-interop-padding-timers`, and reading lesson `isis-reading-framing-adjacencies-lsps`), you brought up point-to-point adjacencies across SR Linux and FRR. This lab opens up the **Link-State Database (LSDB)**, reliable flooding, and Shortest Path First (SPF) calculation.

**One extensible LSP per router.** Open Shortest Path First (OSPF) splits topology and prefixes into separate fixed Link-State Advertisement (LSA) types (Type 1, 2, 3, 5). IS-IS instead gives each router one extensible container per level — an **LSP** named `<System-ID>.<Pseudonode-ID>-<Fragment>` — and packs self-describing **Type-Length-Value (TLV)** records inside it. In `r4.00-00`, `.00` identifies a normal router LSP (nonzero values like `.01` belong to broadcast pseudonodes), and `-00` is fragment zero; if a router has more TLVs than fit in one ~1492-byte PDU, it spills the overflow into `-01`, `-02`, and so on.

Every LSP header carries three fields that let routers tell old from new: a 32-bit `SeqNumber` that increments by `1` on each update, a 16-bit `Holdtime` (Remaining Lifetime) that counts **down** from `1200 s` toward `0` (the opposite of OSPF's Age counting up), and a 16-bit Fletcher `Chksum` that verifies integrity.

```figure
type: header
title: "IS-IS LSP header (ISO/IEC 10589; RFC 1142)"
fields:
  - {name: "Common Header", bytes: 8, about: "The 8 fixed bytes that start every IS-IS PDU: protocol discriminator 0x83, version, ID length, PDU type"}
  - {name: "PDU Length", bits: 16, about: "Size of the whole PDU in bytes"}
  - {name: "Remaining Lifetime", bits: 16, highlight: true, about: "Seconds until this LSP expires; counts down"}
  - {name: "System ID", bits: 48, about: "Which router originated this LSP"}
  - {name: "Pseudonode ID", bits: 8, about: "0 for a router's own LSP; non-zero for a LAN pseudonode"}
  - {name: "LSP Number", bits: 8, about: "Fragment number; 0 unless the LSP did not fit in one piece"}
  - {name: "Sequence Number", bits: 32, highlight: true, about: "Rises with every new version of this LSP; higher wins"}
  - {name: "Checksum", bits: 16, about: "Fletcher checksum over the LSP, used to detect corruption"}
  - {name: "Partition Repair", short: "P", bits: 1, about: "Whether the router supports repairing a partitioned Level 1 area"}
  - {name: "ATT Error", bits: 1, about: "Attached via the error metric; IP routers do not use it"}
  - {name: "ATT Expense", bits: 1, about: "Attached via the expense metric; IP routers do not use it"}
  - {name: "ATT Delay", bits: 1, about: "Attached via the delay metric; IP routers do not use it"}
  - {name: "ATT Default", bits: 1, about: "Attached via the default metric: this router reaches other areas through Level 2"}
  - {name: "LSP Database Overload", short: "OL", bits: 1, about: "Overload: other routers must not send transit traffic through this router"}
  - {name: "IS Type", bits: 2, about: "Level of the originating router: 1 means Level 1, 3 means Level 2"}
```

Three TLVs form the heart of every IPv4 LSP you inspect in this lab:
- **TLV 137 — Dynamic Hostname (Request for Comments, RFC 5301 §3):** *"What is this router's human name?"* Resolves System IDs in `show` output (`Hostname: r1`).
- **TLV 22 — Extended IS Reachability (RFC 5305 §3):** *"Which neighbors can I reach directly, and at what 24-bit outbound cost?"* SPF builds its router-to-router graph strictly from TLV 22 (`Extended Reachability: 0000.0000.0003.00 (Metric: 10)`).
- **TLV 135 — Extended IP Reachability (RFC 5305 §4):** *"Which Internet Protocol version 4 (IPv4) subnets are attached to me?"* SPF hangs these prefixes as leaves off each router vertex (`Extended IP Reachability: 10.255.0.1/32 (Metric: 0)`).

**Reliable flooding: Complete Sequence Numbers PDU (CSNP) and Partial Sequence Numbers PDU (PSNP).** When `r4` joins the ring, it originates `r4.00-00` and floods it to `r2` and `r3`. Each receiver compares `(Sequence Number, Remaining Lifetime, Checksum)` against its LSDB:
- **Newer LSP:** install it, send a **Partial Sequence Numbers Protocol Data Unit (PSNP)** back as an explicit receipt on the point-to-point link, and flood the LSP out every other IS-IS interface toward `r1`.
- **Same LSP:** acknowledge with a PSNP and stop flooding so frames do not loop around the diamond.
- **Older LSP:** send our newer copy back to bring the neighbor up to date.

As a safety net against silently dropped frames, both vendors also exchange a **Complete Sequence Numbers PDU (CSNP)** — a full table of contents of their LSDB — every `10 s` on point-to-point links; any router that spots a missing or newer entry requests it via PSNP.

**SPF and vendor defaults.** Every router runs Dijkstra's SPF over the exact same four-LSP database, yet two vendor defaults produce different routing tables. SR Linux advertises its passive loopback (`system0.0`) at metric `0` and defaults to `max-ecmp-paths 1`, whereas FRR advertises `lo` at metric `10` and installs all Equal-Cost Multi-Path (ECMP) next hops automatically. Across two hops of metric `10`, `r1 → r4` totals `10 + 10 + 10 = 30` (one path on SR Linux), while `r4 → r1` totals `10 + 10 + 0 = 20` (two ECMP paths on FRR).

## Before you start

- `isis-reading-framing-adjacencies-lsps`: LSP headers, TLVs 22/135/137, CSNP/PSNP flooding, and SPF.
- `isis-fundamentals-interop-padding-timers`: SR Linux ↔ FRR hello padding, Maximum Transmission Unit (MTU), and asymmetric timers.

## Closing the diamond and inspecting the LSDB

<details class="deeper"><summary>Going deeper: full TLV inventory and SR Linux vs FRR defaults</summary>

| TLV | Name | RFC | Purpose |
|---|---|---|---|
| **1** | Area Addresses | RFC 1195 §5.1 | Lists local area IDs (`49.0001`) |
| **129** | Protocols Supported | RFC 1195 §5.3.1 | Lists supported Network Layer Protocol Identifiers (NLPIDs): `0xcc` IPv4, `0x8e` IPv6 |
| **132** | IPv4 Interface Address | RFC 1195 §5.3.2 | Local IPv4 interface addresses |
| **137** | Dynamic Hostname | RFC 5301 §3 | Maps System ID to hostname |
| **22** | Extended IS Reachability | RFC 5305 §3 | Adjacent neighbor System ID + 24-bit outbound metric |
| **135** | Extended IP Reachability | RFC 5305 §4 | Local IPv4 prefixes + 32-bit metric + up/down bit |

Vendor defaults you will observe in this lab:

| Behaviour | Nokia SR Linux 25.10 | FRRouting 10.4 |
|---|---|---|
| **Passive loopback metric** | `0` in TLV 135 (`system0.0`) | `10` in TLV 135 (`lo`) |
| **Equal-Cost Multi-Path (ECMP) default** | `max-ecmp-paths 1` | Installs all equal-cost paths automatically |
| **Route preference / Administrative Distance (AD)** | `18` (L2 internal), `165` (L2 external) | `115` in the Routing Information Base (RIB) |
| **NLPID TLV 129** | Advertises IPv4 and IPv6 by default | Advertises IPv4 only until `ipv6 router isis` is configured |
| **Periodic CSNP on P2P (Point-to-Point)** | Enabled (`enable-csnp-on-p2p-links true`, every `10 s`) | Enabled (`csnp-interval 10`, every `10 s`) |

</details>

```show
title: LSP flooding and PSNP acknowledgment across the ring
text: Simulate shows r4's LSP flooding around both halves of the diamond. After Task 1, Live mode animates real CSNPs and LSPs on r2–r4.
live: {link: "r2:eth2", filter: "isis", match: "LSP|CSNP|PSNP", label: "CSNP / LSP", color: "#2b8a3e"}
simulate:
  - {from: r4, to: r2, label: "L2 LSP r4.00-00", at: 0, color: "#2b8a3e"}
  - {from: r4, to: r3, label: "L2 LSP r4.00-00", at: 0.1, color: "#2b8a3e"}
  - {from: r2, to: r4, label: "L2 PSNP", at: 1.0, color: "#1c7ed6"}
  - {from: r3, to: r4, label: "L2 PSNP", at: 1.1, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "L2 LSP r4.00-00", at: 1.6, color: "#2b8a3e"}
  - {from: r3, to: r1, label: "L2 LSP r4.00-00", at: 1.7, color: "#2b8a3e"}
  - {from: r1, to: r2, label: "L2 PSNP", at: 2.7, color: "#1c7ed6"}
  - {from: r1, to: r3, label: "L2 PSNP", at: 2.8, color: "#1c7ed6"}
```

**Predict.** Before configuring `r4`, predict how many LSPs will appear in the Level 2 LSDB, whether `r1 → r4` and `r4 → r1` will have the same total metric, and whether both `r1` and `r4` will install two Equal-Cost Multipath (ECMP) next hops across the diamond.

**Task 1.** On `r4` (FRR), configure IS-IS Level 2 (`router isis core`) with Network Entity Title (NET) `49.0001.0000.0000.0004.00` to close the diamond:

```on:r4
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 isis network point-to-point
 no isis hello padding
exit
interface eth2
 ip router isis core
 isis network point-to-point
 no isis hello padding
exit
router isis core
 net 49.0001.0000.0000.0004.00
 is-type level-2-only
 metric-style wide
 log-adjacency-changes
exit
end
```

Inspect the synchronized Level 2 LSDB and routing tables on both vendors:

```on:r1
show network-instance default protocols isis database
show network-instance default route-table ipv4-unicast summary
```

```on:r4
show isis database
show isis database detail
show ip route isis
```

```vendors
ios-xe:
  cmd: show isis database detail
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-book/irs_s1.html
junos:
  cmd: show isis database detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-isis-database.html
eos:
  cmd: show isis database detail
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

The summary output of `show isis database` on `r4` looks like this:

```text
Area core:
IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00                  134   0x00000003  0x5b6b    1183    0/0/0
r2.00-00                  112   0x00000003  0x2b43    1173    0/0/0
r3.00-00                  134   0x00000003  0xdfd1    1164    0/0/0
r4.00-00             *    112   0x00000003  0x7ce2    1191    0/0/0
    4 LSPs
```

How to read every column of `show isis database`:
- **`LSP ID`:** `<hostname>.<pseudonode>-<fragment>`. The `*` next to `r4.00-00` marks the router's own self-originated LSP; `.00` means non-pseudonode (router LSP) and `-00` is fragment 0.
- **`PduLen`:** total LSP length in bytes (SR Linux is slightly larger because it advertises IPv6 in TLV 129 by default).
- **`SeqNumber`:** 32-bit version counter (`0x00000003`); increments by 1 on every regeneration. Higher wins.
- **`Chksum`:** 16-bit Fletcher checksum verifying LSP integrity (`0x0000` means purged).
- **`Holdtime`:** remaining lifetime counting **down** from `1200 s` toward `0`.
- **`ATT/P/OL`:** the three LSP header flags — Attached (L1/L2 border), Partition Repair (unused), and Overload (transit drain). `0/0/0` is normal flat L2 operation.

Verify end-to-end reachability from `r1` to `r4`, or run **Traceroute r1 → r4 (loopback)** in **Tests**:

```on:r1
ping -c 3 -I 10.255.0.1 network-instance default 10.255.0.4
```

### What happened

Every router converged on the exact same four LSPs — one per router, with zero pseudonodes because all four links are `point-to-point`. Two vendor defaults stood out in the routing tables: SR Linux advertises `system0.0` at metric `0` while FRR advertises `lo` at metric `10`, making `r4 → r1` cost `10 + 10 + 0 = 20` while `r1 → r4` costs `10 + 10 + 10 = 30`. Meanwhile FRR installed both equal-cost next hops (`10.0.3.0` and `10.0.4.0`), whereas SR Linux defaults to `max-ecmp-paths 1` and picked one tie-broken path.

> **Think about it:** Why are there zero pseudonode LSPs (such as `r2.01-00`) in `show isis database`? What would change if `r2–r4` were left at the default broadcast network type?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-fundamentals-lsps-flooding-spf
```

Then continue with **Next lab ▶**.

## Security lens

- Because every router floods LSPs unconditionally across the domain, a single compromised router can inject a forged LSP with a higher sequence number or bogus TLV 135 prefix to hijack traffic across the entire backbone.
- An attacker can also flood rapid LSP updates (or spoof a zero-lifetime purge) to force continuous SPF recalculations and starve router CPUs (Central Processing Units).
- Notice it: `show isis database` on FRR or `show network-instance default protocols isis database` on SR Linux shows unexpected LSP IDs, rapidly climbing `SeqNumber`, or unexpected prefixes in `show isis database detail`.
- Stop it: enable domain-wide LSP authentication (RFC 5304, covered in `isis-operations-convergence`) and use RFC 6232 Purge Originator Identification to trace purges.

## Further consideration

1. Every router in the diamond holds the exact same four LSPs, yet `r1` and `r4` compute different total metrics (`30` vs `20`) and different next-hop counts (`1` vs `2`). When would those vendor default differences cause a real operational surprise?
2. International Organization for Standardization (ISO) 10589 only requires an initial CSNP when a point-to-point link comes up, yet both SR Linux and FRR send periodic CSNPs every `10 s` by default. What failure mode does periodic CSNP exchange catch that PSNP acknowledgments alone might miss?

## Reference

- [RFC 1195 §5](https://www.rfc-editor.org/rfc/rfc1195#section-5): Area Addresses (TLV 1), Protocols Supported (TLV 129), and IPv4 Interface Address (TLV 132)
- [RFC 5301 §3](https://www.rfc-editor.org/rfc/rfc5301#section-3): Dynamic Hostname TLV 137
- [RFC 5305 §3–§4](https://www.rfc-editor.org/rfc/rfc5305#section-3): Extended IS Reachability (TLV 22) and Extended IP Reachability (TLV 135)
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `max-ecmp-paths 1` and passive loopback metric 0
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR interface metric defaults and LSDB inspection
