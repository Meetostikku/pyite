# LSPs, TLVs, flooding, and Shortest Path First (SPF)

## Scenario

Three of the four FRRouting (FRR) routers (`r1`, `r2`, and `r3`) are now running Level 2 Intermediate System to Intermediate System (IS-IS). Only `r4` is still silent, leaving the diamond open on the east side. In this lab you bring `r4` online, watch its Link State Protocol Data Unit (LSP) flood both halves of the ring, and read how every router builds its own routing table from the exact same database.

| Node | Platform | Loopback | NET (Network Entity Title) | Transit interfaces |
|------|----------|----------|-----|--------------------|
| `r1` | FRR | `10.255.0.1/32` (`lo`) | `49.0001.0000.0000.0001.00` | `eth1` `10.0.1.0/31` → r2, `eth2` `10.0.2.0/31` → r3 |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| `r3` | FRR | `10.255.0.3/32` (`lo`) | `49.0001.0000.0000.0003.00` | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.0/31` → r4 |
| `r4` | FRR | `10.255.0.4/32` (`lo`) | `49.0001.0000.0000.0004.00` | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.1/31` → r3 |

## Concepts for this lab

In the first two labs (`isis-fundamentals-below-ip-three-way-frr`, `isis-fundamentals-interop-padding-timers-frr`, and reading lesson `isis-reading-framing-adjacencies-lsps`), you brought up point-to-point adjacencies. This lab opens up the **Link-State Database (LSDB)**, reliable flooding, and the Shortest Path First (SPF) calculation.

**One extensible LSP per router.** Open Shortest Path First (OSPF) splits topology and prefixes into separate fixed Link State Advertisement (LSA) types (Type 1, 2, 3, 5). IS-IS instead gives each router one extensible container per level — a **Link State Protocol Data Unit (LSP)** named `<System-ID>.<Pseudonode-ID>-<Fragment>` — and packs self-describing **Type-Length-Value (TLV)** records inside it. In `r4.00-00`, `.00` identifies a normal router LSP (nonzero values like `.01` belong to broadcast pseudonodes), and `-00` is fragment zero; if a router has more TLVs than fit in one ~1492-byte PDU, it spills the overflow into `-01`, `-02`, and so on. FRR prints the hostname in place of the System ID (`r4.00-00` rather than `0000.0000.0004.00-00`).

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

Three TLVs form the heart of every IPv4 LSP you inspect in this lab, shown here with real lines from `r1.00-00`:
- **TLV 137 — Dynamic Hostname (Request for Comments, RFC 5301 §3):** *"What is this router's human name?"* Resolves System IDs in `show` output (`Hostname: r1`).
- **TLV 22 — Extended IS Reachability (RFC 5305 §3):** *"Which neighbors can I reach directly, and at what 24-bit outbound cost?"* SPF builds its router-to-router graph strictly from TLV 22 (`Extended Reachability: 0000.0000.0003.00 (Metric: 10)`).
- **TLV 135 — Extended IP Reachability (RFC 5305 §4):** *"Which Internet Protocol version 4 (IPv4) subnets are attached to me?"* SPF hangs these prefixes as leaves off each router vertex (`Extended IP Reachability: 10.255.0.1/32 (Metric: 10)`).

**Reliable flooding: Complete Sequence Numbers PDU (CSNP) and Partial Sequence Numbers PDU (PSNP).** When `r4` joins the ring, it originates `r4.00-00` and floods it to `r2` and `r3`. Each receiver compares `(Sequence Number, Remaining Lifetime, Checksum)` against its LSDB:
- **Newer LSP:** install it, send a **Partial Sequence Numbers Protocol Data Unit (PSNP)** back as an explicit receipt on the point-to-point link, and flood the LSP out every other IS-IS interface toward `r1`.
- **Same LSP:** acknowledge with a PSNP and stop flooding so frames do not loop around the diamond.
- **Older LSP:** send our newer copy back to bring the neighbor up to date.

As a safety net against silently dropped frames, FRR also sends a **Complete Sequence Numbers PDU (CSNP)** — a full table of contents of its LSDB — every `10 s` on point-to-point links (`CNSP interval: 10` in `show isis interface`); any router that spots a missing or newer entry requests it via PSNP.

**SPF and FRR's defaults.** Every router runs Dijkstra's SPF over the exact same four-LSP database. Two FRR defaults shape the routing table you will read. First, FRR advertises every IS-IS interface at metric `10`, the passive `lo` included, so the cost to a remote loopback counts the loopback's own `10` too: `r1 → r4` totals `10 + 10 + 10 = 30`. Second, FRR installs every Equal-Cost Multi-Path (ECMP) next hop it finds (up to the build's multipath limit), so where the north and south halves of the diamond tie, both stay in the table.

## Before you start

- `isis-reading-framing-adjacencies-lsps`: LSP headers, TLVs 22/135/137, CSNP/PSNP flooding, and SPF.
- `isis-fundamentals-interop-padding-timers-frr`: hello padding, Maximum Transmission Unit (MTU), and asymmetric timers.

## Closing the diamond and inspecting the LSDB

<details class="deeper"><summary>Going deeper: full TLV inventory and FRR defaults</summary>

| TLV | Name | RFC | Purpose |
|---|---|---|---|
| **1** | Area Addresses | RFC 1195 §5.1 | Lists local area IDs (`49.0001`) |
| **129** | Protocols Supported | RFC 1195 §5.3.1 | Lists supported Network Layer Protocol Identifiers (NLPIDs): `0xcc` IPv4, `0x8e` IPv6 |
| **132** | IPv4 Interface Address | RFC 1195 §5.3.2 | Local IPv4 interface addresses |
| **137** | Dynamic Hostname | RFC 5301 §3 | Maps System ID to hostname |
| **22** | Extended IS Reachability | RFC 5305 §3 | Adjacent neighbor System ID + 24-bit outbound metric |
| **135** | Extended IP Reachability | RFC 5305 §4 | Local IPv4 prefixes + 32-bit metric + up/down bit |

FRR defaults you will observe in this lab:

| Behaviour | FRR 10.4 |
|---|---|
| **Passive loopback metric** | `10` in TLV 135 (`lo`), like any other interface. |
| **Equal-Cost Multi-Path (ECMP)** | Installs every equal-cost path, up to the build's multipath limit |
| **Administrative Distance (AD)** | `115` in the Routing Information Base (RIB) |
| **NLPID TLV 129** | Advertises IPv4 only until `ipv6 router isis` is configured |
| **Periodic CSNP on P2P (Point-to-Point)** | Enabled (`csnp-interval 10`, every `10 s`) |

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
exit
interface eth2
 ip router isis core
 isis network point-to-point
exit
router isis core
 net 49.0001.0000.0000.0004.00
 is-type level-2-only
 metric-style wide
 log-adjacency-changes
exit
end
```

Inspect the synchronized Level 2 LSDB and routing tables at both ends of the diamond:

```on:r1
show isis database
show ip route isis
```

```on:r4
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

```text
Area core:
IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00                  112   0x00000003  0x0f66    1095    0/0/0
  Protocols Supported: IPv4
  Area Address: 49.0001
  Hostname: r1
  TE Router ID: 10.255.0.1
  Router Capability: 10.255.0.1 , D:0, S:0
  Extended Reachability: 0000.0000.0002.00 (Metric: 10)
  Extended Reachability: 0000.0000.0003.00 (Metric: 10)
  IPv4 Interface Address: 10.255.0.1
  Extended IP Reachability: 10.0.1.0/31 (Metric: 10)
  Extended IP Reachability: 10.255.0.1/32 (Metric: 10)
  Extended IP Reachability: 10.0.2.0/31 (Metric: 10)
...
r4.00-00             *    112   0x00000002  0x75ea    1174    0/0/0
...
    4 LSPs
```

How to read every column of `show isis database`:
- **`LSP ID`:** `<hostname>.<pseudonode>-<fragment>`. The `*` next to `r4.00-00` marks the router's own self-originated LSP; `.00` means non-pseudonode (router LSP) and `-00` is fragment 0.
- **`PduLen`:** total LSP length in bytes. Every router here advertises the same number of TLVs, so all four are `112`.
- **`SeqNumber`:** 32-bit version counter (`0x00000003`); increments by 1 on every regeneration. Higher wins.
- **`Chksum`:** 16-bit Fletcher checksum verifying LSP integrity (`0x0000` means purged).
- **`Holdtime`:** remaining lifetime counting **down** from `1200 s` toward `0`. Each router refreshes its own LSP well before it reaches zero.
- **`ATT/P/OL`:** the three LSP header flags — Attached (L1/L2 border), Partition Repair (unused), and Overload (transit drain). `0/0/0` is normal flat L2 operation.

In the detail lines, `TE Router ID` and `Router Capability` are TLVs FRR adds by default for traffic engineering and Segment Routing; this lab does not use them. `IPv4 Interface Address` is TLV 132, which FRR fills with the loopback address.

And the routes on `r4`: every loopback and link, with two next hops to `r1`'s loopback:

```text
IPv4 unicast VRF default:
I>* 10.0.1.0/31 [115/20] via 10.0.3.0, eth1, weight 1, 00:00:12
I>* 10.0.2.0/31 [115/20] via 10.0.4.0, eth2, weight 1, 00:00:12
I   10.0.3.0/31 [115/20] via 10.0.3.0, eth1 inactive, weight 1, 00:00:12
I   10.0.4.0/31 [115/20] via 10.0.4.0, eth2 inactive, weight 1, 00:00:12
I>* 10.255.0.1/32 [115/30] via 10.0.3.0, eth1, weight 1, 00:00:12
  *                        via 10.0.4.0, eth2, weight 1, 00:00:12
I>* 10.255.0.2/32 [115/20] via 10.0.3.0, eth1, weight 1, 00:00:12
I>* 10.255.0.3/32 [115/20] via 10.0.4.0, eth2, weight 1, 00:00:12
```

To watch flooding as numbers rather than frames, count the PDUs `r4` has sent and received since it started IS-IS:

```on:r4
show isis summary
```

```text
Area core:
  Net: 49.0001.0000.0000.0004.00
  TX counters per PDU type:
    P2P IIH: 26
     L2 LSP: 6
    L2 CSNP: 8
    L2 PSNP: 3
   LSP RXMT: 0
  RX counters per PDU type:
    P2P IIH: 26
     L2 LSP: 3
    L2 CSNP: 8
    L2 PSNP: 5
...
  Level-2:
    LSP0 regenerated: 2
...
    IPv4 route computation:
      last run elapsed  : 00:00:04 ago
      last run duration : 275 usec
      run count         : 2
```

`L2 LSP` sent and received shows `r4.00-00` going out on both links and the three other routers' LSPs coming in. `L2 CSNP` climbs on both sides every `10 s` per link, and `L2 PSNP` counts the receipts. `LSP RXMT: 0` means no LSP had to be retransmitted for lack of a PSNP. `run count` is how many times SPF has run; on four routers it takes well under a millisecond (`275 usec`).

Verify end-to-end reachability from `r1` to `r4`, or run **Traceroute r1 → r4 (loopback)** in **Tests**:

```on:r1
ping -c 3 -I 10.255.0.1 10.255.0.4
```

### What happened

Every router converged on the exact same four LSPs — one per router, with zero pseudonodes because all four links are `point-to-point`. FRR advertises a passive `lo` at metric `10`, so `r1 → r4` costs `10 + 10 + 10 = 30` both north and south, and so does `r4 → r1`. Because the two halves of the diamond tie, SPF keeps both paths: `r1` installs two next hops (`10.0.1.1` via `eth1` and `10.0.2.1` via `eth2`) and `r4` installs two (`10.0.3.0` and `10.0.4.0`), and the kernel spreads flows across them (ECMP).

> **Think about it:** Why are there zero pseudonode LSPs (such as `r2.01-00`) in `show isis database`? What would change if `r2–r4` were left at the default broadcast network type?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-fundamentals-lsps-flooding-spf-frr
```

Then continue with **Next lab ▶**.

## Security lens

- Because every router floods LSPs unconditionally across the domain, a single compromised router can inject a forged LSP with a higher sequence number or bogus TLV 135 prefix to hijack traffic across the entire backbone.
- An attacker can also flood rapid LSP updates (or spoof a zero-lifetime purge) to force continuous SPF recalculations and starve router CPUs (Central Processing Units).
- Notice it: `show isis database` shows unexpected LSP IDs, rapidly climbing `SeqNumber`, or unexpected prefixes in `show isis database detail`.
- Stop it: enable domain-wide LSP authentication (RFC 5304, covered in `isis-operations-convergence-frr`) and use RFC 6232 Purge Originator Identification to trace purges.

## Further consideration

1. Every router holds the exact same four LSPs, yet each one computes its own routes. Some vendors advertise loopbacks at metric `0` and install only one path by default. In a network that mixes such a router with FRR, what would `r1 → r4` and `r4 → r1` cost, and when would that difference cause a real operational surprise?
2. International Organization for Standardization (ISO) 10589 only requires an initial CSNP when a point-to-point link comes up, yet FRR sends periodic CSNPs every `10 s` by default. What failure mode does periodic CSNP exchange catch that PSNP acknowledgments alone might miss?

## Reference

- [RFC 1195 §5](https://www.rfc-editor.org/rfc/rfc1195#section-5): Area Addresses (TLV 1), Protocols Supported (TLV 129), and IPv4 Interface Address (TLV 132)
- [RFC 5301 §3](https://www.rfc-editor.org/rfc/rfc5301#section-3): Dynamic Hostname TLV 137
- [RFC 5305 §3–§4](https://www.rfc-editor.org/rfc/rfc5305#section-3): Extended IS Reachability (TLV 22) and Extended IP Reachability (TLV 135)
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR interface metric defaults and LSDB inspection
