# Proving topology-prefix decoupling

## Scenario

In the last lab you brought up multi-area Open Shortest Path First version 3 (OSPFv3) on `r2`, connecting Area 1 (`r1–r2`) to Area 0 (`r2–r3`). In this lab you add a new Internet Protocol version 6 (IPv6) stub prefix (`2001:db8:100::/64`) on `r1` and prove that OSPFv3 updates only the **Intra-Area-Prefix Link-State Advertisement (LSA)** without touching `r1`'s Router-LSA or triggering a full Shortest Path First (SPF) tree recalculation.

| Node | Platform | Role | New Stub Prefix |
|------|----------|------|-----------------|
| `r1` | FRRouting (FRR) | Area 1 internal router | `lo0` `2001:db8:100::1/64` (passive) |
| `r2` | FRR | Area Border Router (ABR) (Area 1 ↔ Area 0) | translates to Inter-Area-Prefix-LSA |
| `r3` | FRR | Area 0 router | installs `2001:db8:100::/64` |

## Concepts for this lab

In `ospf-ospfv3-link-local-frr` you brought up link-local OSPFv3 adjacencies and saw how `Router-LSA` (`0x2001`) carries zero IPv6 prefixes; for the full OSPFv3 redesign, read `ospf-reading-ospfv3`. This lab proves **topology-prefix decoupling**, inspects the **`Intra-Area-Prefix-LSA` (`0x2009`)**, and explains **Partial Route Calculation (PRC)**.

### Road map vs phone book: why prefixes moved out of Router-LSAs

In Open Shortest Path First version 2 (OSPFv2) (`ospf-lsdb-spf-lsa-flooding-frr`), stub subnets live inside each router's **Type 1 Router-LSA**. Whenever a customer interface or passive loopback flaps, the router must rebuild and re-flood its entire Router-LSA, forcing every router in the area to re-parse the topology graph and re-run **Shortest Path First (SPF)** even though not a single router-to-router cable changed.

Think of a road map versus a phone book: if a new business opens on Main Street, you update the phone book without redrawing the street map. OSPFv3 splits the road map (`Router-LSA` `0x2001` and `Network-LSA` `0x2002`) from the phone book (`Intra-Area-Prefix-LSA` `0x2009`, Request for Comments (RFC) 5340 §4.4.3.9).

### How `Intra-Area-Prefix-LSA` (`0x2009`) attaches to the SPF tree

Every `Intra-Area-Prefix-LSA` begins with three reference fields that point at the topology vertex owning those prefixes: **`Referenced LS Type`** (`0x2001` for a router's own stub/loopback prefixes, or `0x2002` for a broadcast Designated Router (DR) segment), **`Referenced Link State ID`**, and **`Referenced Advertising Router`**. Beneath those fields sits a compact list of variable-length IPv6 prefixes, prefix lengths, options, and metrics.

```figure
type: header
title: OSPFv3 Intra-Area-Prefix-LSA body (RFC 5340 Appendix A.4.10), after the 20-byte LSA header
fields:
  - {name: Number of Prefixes, short: Count, bits: 16, about: "How many prefixes follow"}
  - {name: Referenced LS Type, short: Ref. LS Type, bits: 16, highlight: true, about: "LSA type the prefixes attach to: 0x2001 router or 0x2002 network"}
  - {name: Referenced Link State ID, short: Ref. LS ID, bits: 32, highlight: true, about: "Link State ID of the referenced LSA"}
  - {name: Referenced Advertising Router, short: Ref. Adv. Router, bits: 32, about: "Router that originated the referenced LSA"}
  - {name: Prefixes, bits: var, about: "Each has a prefix length, options, metric and address prefix"}
```

When an edge router hosting 200 customer subnets adds or loses one `/64` prefix, only its `Intra-Area-Prefix-LSA` (`0x2009`) increments its sequence number and floods. Receiving routers see that `Router-LSA` (`0x2001`) did **not** change, skip Phase 1 Dijkstra completely, and run a lightweight **Partial Route Calculation (PRC)** — updating only the leaf prefixes attached to that already-computed vertex in microseconds. Across area borders, the Area Border Router (ABR) translates each new `0x2009` prefix into an **`Inter-Area-Prefix-LSA` (`0x2003`)** for Area 0 without touching any Area 0 Router-LSA either.

### Reading `show ipv6 ospf6 database` before and after a stub change

In `show ipv6 ospf6 database self-originated` on `r1`, compare the `SeqNum` and `Age` columns of the `Rtr` row (`Router-LSA`) and the `INP` rows (`Intra-Area-Prefix-LSA`). FRR prints one `INP` row per prefix the LSA carries, so the rows share one `LSId` and one `SeqNum`: they are a single LSA. An incremented `SeqNum` and reset `Age` on the `INP` rows, paired with an unchanged `SeqNum` and a steadily climbing `Age` on the `Rtr` row, proves the topology graph was never touched. On FRR `r3`, `show ipv6 ospf6 database inter-prefix` confirms ABR `r2` translated the new `/64` into Area 0 as an `Inter-Area-Prefix-LSA`.

## Before you start

- `ospf-ospfv3-link-local-frr`: OSPFv3 link-local adjacencies and LSA types (`0x2001`, `0x2009`, `0x2003`).

## Proving topology-prefix decoupling

```mermaid
flowchart LR
  S["Add stub prefix<br/>2001:db8:100::/64"] --> INP["Intra-Area-Prefix-LSA<br/>Seq +1 → fast PRC"]
  S -. "unchanged!" .-> RTR["Router-LSA (0x2001)<br/>Seq same → no full SPF"]
```

Before making any change, record the `SeqNum` of `r1`'s own `Rtr` (Router-LSA) and `INP` (Intra-Area-Prefix-LSA) entries in Area `0.0.0.1`:

```on:r1
show ipv6 ospf6 database self-originated
```

**Predict.** When you add `2001:db8:100::1/64` on the passive interface `lo0` on `r1`, which of `r1`'s two LSAs will bump its sequence number — both, or only one?

**Task 1.** On `r1`, add `2001:db8:100::1/64` to `lo0` (a Linux dummy interface the lab created for stub prefixes) and put it in OSPFv3 Area `0.0.0.1` as passive:

```on:r1
configure terminal
interface lo0
 ipv6 address 2001:db8:100::1/64
 ipv6 ospf6 area 0.0.0.1
 ipv6 ospf6 passive
exit
end
```

```vendors
sros:
  cmd: |
    /configure router "Base" ospf3 0 area 0.0.0.1 interface "lo0" passive true
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

Re-check `r1`'s Link-State Database (LSDB) and confirm `r3` learned `2001:db8:100::/64`:

```on:r1
show ipv6 ospf6 database self-originated
```

```on:r3
show ipv6 ospf6 database inter-prefix
show ipv6 route 2001:db8:100::/64
```

Compare `r1`'s two LSAs before and after Task 1:

Before:

```text
        Area Scoped Link State Database (Area 0.0.0.1)

Type LSId           AdvRouter       Age   SeqNum                        Payload
Rtr  0.0.0.0        10.255.0.1        8 80000002           10.255.0.2/0.0.3.109
INP  0.0.0.0        10.255.0.1        8 80000004             2001:db8:0:1::/127
INP  0.0.0.0        10.255.0.1        8 80000004             2001:db8:0:1::/128
INP  0.0.0.0        10.255.0.1        8 80000004                2001:db8:1::/64
INP  0.0.0.0        10.255.0.1        8 80000004           2001:db8:ffff::1/128
```

After:

```text
        Area Scoped Link State Database (Area 0.0.0.1)

Type LSId           AdvRouter       Age   SeqNum                        Payload
Rtr  0.0.0.0        10.255.0.1       17 80000002           10.255.0.2/0.0.3.109
INP  0.0.0.0        10.255.0.1        9 80000005             2001:db8:0:1::/127
INP  0.0.0.0        10.255.0.1        9 80000005             2001:db8:0:1::/128
INP  0.0.0.0        10.255.0.1        9 80000005                2001:db8:1::/64
INP  0.0.0.0        10.255.0.1        9 80000005              2001:db8:100::/64
INP  0.0.0.0        10.255.0.1        9 80000005           2001:db8:ffff::1/128
```

### What happened

Adding `2001:db8:100::/64` bumped only `r1`'s `INP` (Intra-Area-Prefix-LSA) (`0x80000004 → 0x80000005`, age reset). `r1`'s `Rtr` (Router-LSA) stayed untouched: same sequence number `0x80000002`, and its age kept ticking from 8 to 17 instead of resetting. The new prefix shows up as one more line of the same `INP` LSA (`LSId 0.0.0.0`): FRR lists each prefix it carries on its own row.

ABR `r2` updated its Area 1 prefixes without re-running full Dijkstra SPF and injected a new `Inter-Area-Prefix-LSA` (`IAP`) into Area 0 so `r3` installed `2001:db8:100::/64` via `r2`'s link-local address.

> **Think about it:** On an access router hosting 500 customer IPv6 subnets, how does decoupling prefixes from Router-LSAs change Central Processing Unit (CPU) load when a single access Virtual LAN (VLAN) flaps?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-ospfv3-prefix-decoupling-frr
```

## Security lens

- Decoupling prefixes from Router-LSAs reduces the CPU impact of flapping stub subnets, making it harder for an attacker on a customer access link to trigger full-SPF Denial of Service across the core — though flooding thousands of forged `Intra-Area-Prefix-LSAs` can still exhaust routing table memory.
- Notice it: `show ipv6 ospf6 database intra-prefix` shows every router's originated prefixes and sequence churn.
- Stop it: summarize prefixes at ABR boundaries, set `max-lsa` limits, and keep customer-facing interfaces passive.

## Further consideration

1. Even RFC 5340's fixed-format LSAs hit limits when Segment Routing and Traffic Engineering arrived. How does RFC 8362 replace fixed LSA layouts with Type-Length-Value (TLV) `E-Router` and `E-Intra-Area-Prefix` LSAs, bringing OSPFv3's extensibility closer to Intermediate System to Intermediate System (IS-IS)?
2. Why does OSPFv2 not enjoy the same clean separation between topology and stub prefixes without external extensions?

## Reference

- [RFC 5340 §4.4.3.9](https://www.rfc-editor.org/rfc/rfc5340#section-4.4.3.9): Intra-Area-Prefix-LSA (`0x2009`)
- [RFC 8362](https://www.rfc-editor.org/rfc/rfc8362): OSPFv3 Link State Advertisement Extendibility
- [FRRouting 10.4 OSPFv3 (`ospf6d`) Documentation](https://docs.frrouting.org/en/latest/ospf6d.html): `show ipv6 ospf6 database inter-prefix`
