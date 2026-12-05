# Deterministic DIS election and pre-emption

## Scenario

All three routers (`r1`, `r2`, and `r3`) now form a full mesh of Level 2 Intermediate System to Intermediate System (IS-IS) adjacencies on the shared Local Area Network (LAN) `10.0.10.0/24`. Because every router is still at the default priority `64`, whichever container happened to get the highest Media Access Control (MAC) address won the Designated Intermediate System (DIS) role. In this lab you make `r2` the deterministic DIS with priority `100` and watch immediate pre-emption and pseudonode handover.

| Node | Platform | Priority (start) | Shared LAN interface |
|------|----------|------------------|----------------------|
| `r1` | FRRouting (FRR) | `64` | `eth1` `10.0.10.1/24` → sw1 |
| `r2` | FRR | `64` → `100` | `eth1` `10.0.10.2/24` → sw1 |
| `r3` | FRR | `64` | `eth1` `10.0.10.3/24` → sw1 |

## Concepts for this lab

In the previous lab (`isis-broadcast-dis-lan-dis-pseudonode-frr`, and reading lesson `isis-reading-broadcast-dis`), all three routers formed a full mesh of `Up` adjacencies on `10.0.10.0/24` and elected a Designated Intermediate System (DIS) to originate the LAN's pseudonode Link State Protocol Data Unit (LSP). This lab focuses on **pre-emptive DIS election** and **pseudonode handover**.

**Priority and SNPA tie-breaking.** Leaving every router at the default priority `64` hands the DIS role to whichever interface draws the highest 6-byte Media Access Control (MAC) address — its Subnetwork Point of Attachment (SNPA). In container or virtualized environments, MAC addresses can change across rebuilds or line-card replacements, causing the pseudonode owner to shift unpredictably: in the previous lab, containerlab's random MAC addresses decided it. Configuring an explicit priority (`0–127`, carried as a 7-bit integer in every LAN Hello) makes DIS ownership deterministic: setting `r2` to `100` beats every default `64` router while leaving headroom up to `127` for an emergency override. Priority is also set **per level** (`isis priority 100 level-2` in FRR), so a Level 1/2 router can be DIS for one level without taking over the other.

**Immediate pre-emption and pseudonode handover.** Unlike Open Shortest Path First (OSPF) — where raising a router's priority does nothing until the current Designated Router (DR) fails — IS-IS DIS election is **strictly pre-emptive** (Request for Comments, RFC 1142 §8.4). The moment `r2` raises its priority to `100`, four events happen in sequence:
1. `r2` multicasts a Level 2 LAN Intermediate System Hello (L2 LAN IIH) advertising `Priority: 100` and stamping `LAN ID` with its own `0000.0000.0002.<cid>`.
2. `r1` and `r3` immediately accept `r2` as DIS, update the `LAN ID` in their own Hellos, and regenerate their router LSPs (`r1.00-00` and `r3.00-00`) so Type-Length-Value (TLV) 22 points to `0000.0000.0002.<cid>`.
3. `r2` originates a new pseudonode LSP (`r2.<cid>-00`) listing all three routers (`r1`, `r2`, and `r3`) at `Metric: 0`.
4. The old DIS **purges** its retired pseudonode LSP by flooding a copy with `Remaining Lifetime = 0` and no TLVs.

**Why purged LSPs linger for 60 seconds.** International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.3.16 does not delete a purged LSP from the Link-State Database (LSDB) immediately. Instead, every router retains the zero-lifetime header for **`ZeroAgeLifetime` (`60 s`)** so any delayed copy of the old pseudonode still bouncing around the network cannot resurrect it.

In FRR's `show isis database` right after pre-emption, the purged entry shrinks to a 27-byte header (`PduLen 27`: the LSP header with no TLVs), and its `Holdtime` column shows a countdown in parentheses such as `(42)` instead of a lifetime. At the same time, `show isis interface eth1` on `r2` flips to `LAN Priority: 100, is DIS` and reveals the 1-byte hex `Circuit Id` (such as `0x62`) that becomes the pseudonode suffix in `r2.62-00`.

```mermaid
stateDiagram-v2
  direction TB
  [*] --> OldDIS
  OldDIS: Old DIS active
  OldDIS --> Prio
  Prio: r2 sends L2 IIH with priority 100
  Prio --> NewPN
  NewPN: r2 originates new pseudonode LSP
  NewPN --> Purged
  Purged: Old pseudonode purged
  Purged --> [*]: kept 60 s (ZeroAgeLifetime)
```

## Before you start

- `isis-reading-broadcast-dis`: DIS election rules, pre-emption, and pseudonode purges.
- `isis-broadcast-dis-lan-dis-pseudonode-frr`: broadcast LANs, the DIS, and pseudonode LSPs.

## Pre-emptive DIS election and pseudonode handover

```show
title: DIS pre-emption and pseudonode LSP handover to r2
text: Simulate shows r2 pre-empting the DIS with priority 100, originating r2.<cid>-00, and the old DIS purging its pseudonode LSP.
simulate:
  - {path: [r2, sw1, r1], label: "L2 IIH (prio 100, DIS=r2)", at: 0, color: "#1c7ed6"}
  - {path: [r2, sw1, r3], label: "L2 IIH (prio 100, DIS=r2)", at: 0.1, color: "#1c7ed6"}
  - {path: [r2, sw1, r1], label: "L2 LSP r2.<cid>-00 (new)", at: 1.0, color: "#2b8a3e"}
  - {path: [r2, sw1, r3], label: "L2 LSP r2.<cid>-00 (new)", at: 1.1, color: "#2b8a3e"}
  - {path: [r1, sw1, r2], label: "Purge old pseudonode (LT=0)", at: 1.9, color: "#c92a2a"}
  - {path: [r1, sw1, r3], label: "Purge old pseudonode (LT=0)", at: 2.0, color: "#c92a2a"}
```

**Predict.** Before raising `r2`'s priority to `100`, predict what happens to `r1.00-00`'s TLV 22 neighbor pointer for the LAN, and what you will see for the old DIS's pseudonode LSP in `r1`'s Link-State Database (LSDB) right after pre-emption.

**Task 1.** On `r2`, set the Level 2 DIS priority on `eth1` to `100` so `r2` pre-empts and owns the pseudonode for `10.0.10.0/24`:

```on:r2
configure terminal
interface eth1
 isis priority 100 level-2
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1
     isis priority 100 level-2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/iri-cr-book/iri_i1.html
eos:
  cmd: |
    interface Ethernet1
     isis priority 100 level-2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Verify DIS ownership on `r2` and inspect the database on both `r2` and `r1`:

```on:r2
show isis interface eth1
show isis database detail
```

```on:r1
show isis database
```

On `r2`, `show isis interface eth1` confirms the takeover:

```text
Area core:
  Interface: eth1, State: Up, Active, Circuit Id: 0x62
    Type: lan, Level: L2, SNPA: aac1.ab66.c262
    Level-2 Information:
      Metric: 10, Active neighbors: 2
      Hello interval: 3, Holddown count: 10, Padding: no
      CNSP interval: 10, PSNP interval: 2
      LAN Priority: 100, is DIS
```

`Type: lan` is the broadcast circuit type, and `SNPA` is `r2`'s own MAC address on the LAN, the value `r1` and `r3` echo in their TLV 6. `Active neighbors: 2` counts the full mesh (`r1` and `r3`). `LAN Priority: 100, is DIS` confirms `r2` won the election, and `Circuit Id` (`0x62` in this capture) is the 1-byte pseudonode ID that `r2` appends to its System ID to name the pseudonode LSP (`r2.62-00`). Circuit IDs are assigned at start-up, so yours may differ. On `r1`, `show isis database` shows the handover from the outside:

```text
IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00             *    119   0x00000003  0x29dc    1180    0/0/0
r1.65-00             *     51   0x00000001  0xe67e    1126    0/0/0
r2.00-00                   91   0x00000002  0xed72    1177    0/0/0
r2.62-00                   62   0x00000001  0x3d1d    1137    0/0/0
r3.00-00                  119   0x00000003  0x0eea    1179    0/0/0
r3.64-00                   27   0x00000003  0x266c     (42)   0/0/0
    6 LSPs
```

In this run `r3` had won the LAN on MAC address in the previous lab. `r2.62-00` is `r2`'s new 62-byte pseudonode LSP (three TLV 22 entries at `Metric: 0`, which `show isis database detail` on `r2` lists). `r3.64-00` is the old one after its purge: only the 27-byte header is left, its sequence number went up to `0x00000003` with the purge, and the holding time in parentheses counts down the time it is kept before deletion. `r1.65-00` is unrelated: it is the pseudonode for the broadcast `r1–r3` cable, where `r1` is DIS.

### What happened

Unlike Open Shortest Path First (OSPF) — where raising a router's priority does nothing until the current Designated Router (DR) fails — IS-IS handed the DIS role to `r2` immediately. `r2` originated `r2.<cid>-00`, all three routers updated their `.00-00` LSPs to point TLV 22 at `0000.0000.0002.<cid>`, and the old DIS flooded a purge: its pseudonode LSP with no TLVs and a Remaining Lifetime of zero. International Organization for Standardization (ISO) 10589 §7.3.16 keeps purged headers for **ZeroAgeLifetime (`60 s`)** so stale copies floating around the network cannot accidentally reinstall it; that is the `(42)` countdown on `r1`.

<details class="deeper"><summary>Going deeper: DIS hello rate and purged LSP display on FRR</summary>

- **DIS hello rate:** ISO 10589 §8.4.4 recommends that the DIS send Hellos 3× faster, so a dead DIS is detected quickly without a backup. FRR 10.4 does not: a 20-second capture on `r2–sw1` counted 8 LAN IIHs from `r2` as DIS, 8 from `r1` and 7 from `r3`, all at the configured `hello-interval` (`3 s`).
- **Purged LSP display:** FRR shows a purged LSP as a 27-byte header (`PduLen 27`) with its remaining keep time in parentheses. The originator itself keeps its own purged pseudonode LSP much longer: in one run `r1` still listed its own purged `r1.91-00` with `(1175)` after `r2` had already deleted its copy.

</details>

> **Think about it:** Suppose a fourth router joins this LAN during maintenance with `isis priority 127 level-2`. What brief churn hits the LSDB when it pre-empts `r2`?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-broadcast-dis-dis-election-preemption-frr
```

Then continue with **Next lab ▶**.

## Security lens

- Because IS-IS DIS election is strictly pre-emptive, an attacker on the LAN can send Hellos with `priority 127` (or a higher MAC address at equal priority) to seize the DIS role at any time.
- Rapidly alternating between `priority 127` and stopping causes repeated pseudonode originations, purges, and Shortest Path First (SPF) recalculations across the entire Level 2 domain.
- Notice it: `show isis interface eth1` shows `DIS` changing unexpectedly, and `show isis database` accumulates purged pseudonode LSPs (`PduLen` 27, holding time in parentheses).
- Stop it: enable RFC 5304 cryptographic authentication on LAN Hellos and LSPs so unauthorized nodes cannot participate in election.

## Further consideration

1. Why does ISO 10589 retain a purged LSP header in every router's LSDB for 60 seconds (`ZeroAgeLifetime`) instead of deleting it immediately upon receiving `Remaining Lifetime = 0`?
2. When a higher-priority router reloads and rejoins a broadcast LAN, it pre-empts the DIS immediately. How can that trigger a brief traffic blackhole if the returning router's LSDB is not yet fully synchronized?

## Reference

- [RFC 1142 §8.4](https://www.rfc-editor.org/rfc/rfc1142#section-8.4): Pre-emptive DIS election by priority and SNPA
- [RFC 1142 §7.3.16](https://www.rfc-editor.org/rfc/rfc1142#section-7.3.16): Purged LSPs and ZeroAgeLifetime (60 s)
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis priority` and `show isis interface`
