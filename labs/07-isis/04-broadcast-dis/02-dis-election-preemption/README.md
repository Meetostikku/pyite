# Deterministic DIS election and pre-emption

## Scenario

All three routers (`r1`, `r2`, and `r3`) now form a full mesh of Level 2 Intermediate System to Intermediate System (IS-IS) adjacencies on the shared Local Area Network (LAN) `10.0.10.0/24`. Because every router is still at the default priority `64`, whichever container happened to get the highest Media Access Control (MAC) address won the Designated Intermediate System (DIS) role. In this lab you make `r2` the deterministic DIS with priority `100` and watch immediate pre-emption and pseudonode handover.

| Node | Platform | Priority (start) | Shared LAN interface |
|------|----------|------------------|----------------------|
| `r1` | Nokia Service Router Linux (SR Linux) | `64` | `e1-1` `10.0.10.1/24` → sw1 |
| `r2` | FRRouting (FRR) | `64` → `100` | `eth1` `10.0.10.2/24` → sw1 |
| `r3` | FRR | `64` | `eth1` `10.0.10.3/24` → sw1 |

## Concepts for this lab

In the previous lab (`isis-broadcast-dis-lan-dis-pseudonode`, and reading lesson `isis-reading-broadcast-dis`), all three routers formed a full mesh of `Up` adjacencies on `10.0.10.0/24` and elected a DIS to originate the LAN's pseudonode Link State Protocol Data Unit (LSP). This lab focuses on **pre-emptive DIS election** and **pseudonode handover**.

**Priority and SNPA tie-breaking.** Leaving every router at the default priority `64` hands the DIS role to whichever interface draws the highest 6-byte MAC address — its Subnetwork Point of Attachment (SNPA). In container or virtualized environments, MAC addresses can change across rebuilds or line-card replacements, causing the pseudonode owner to shift unpredictably. Configuring an explicit priority (`0–127`, carried as a 7-bit integer in every LAN Hello) makes DIS ownership deterministic: setting `r2` to `100` beats every default `64` router while leaving headroom up to `127` for an emergency override. Priority is also set **per level** (`level-1` or `level-2`), so a Level 1/2 router can be DIS for one level without taking over the other.

**Immediate pre-emption and pseudonode handover.** Unlike Open Shortest Path First (OSPF) — where raising a router's priority does nothing until the current Designated Router (DR) fails — IS-IS DIS election is **strictly pre-emptive** (Request for Comments, RFC 1142 §8.4). The moment `r2` raises its priority to `100`, four events happen in sequence:
1. `r2` multicasts a Level 2 LAN Intermediate System Hello (L2 LAN IIH) advertising `Priority: 100` and stamping `LAN ID` with its own `0000.0000.0002.<cid>`.
2. `r1` and `r3` immediately accept `r2` as DIS, update the `LAN ID` in their own Hellos, and regenerate their router LSPs (`r1.00-00` and `r3.00-00`) so Type-Length-Value (TLV) 22 points to `0000.0000.0002.<cid>`.
3. `r2` originates a new pseudonode LSP (`r2.<cid>-00`) listing all three routers (`r1`, `r2`, and `r3`) at `Metric: 0`.
4. The old DIS **purges** its retired pseudonode LSP by flooding a copy with `Remaining Lifetime = 0` and `Checksum = 0`.

**Why purged LSPs linger for 60 seconds.** International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.3.16 does not delete a purged LSP from the Link-State Database (LSDB) immediately. Instead, every router retains the zero-lifetime header for **`ZeroAgeLifetime` (`60 s`)** so any delayed copy of the old pseudonode still bouncing around the network cannot resurrect it.

In `show` output right after pre-emption, SR Linux prints the purged entry with `Checksum: 0`, while FRR prints `Chksum 0x0000` alongside a parenthesized countdown such as `(53)` until the 60 seconds expire. At the same time, `show isis interface eth1` on `r2` flips to `LAN Priority: 100, is DIS` and reveals the 1-byte hex `Circuit Id` (such as `0x97`) that becomes the pseudonode suffix in `r2.97-00`.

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
- `isis-broadcast-dis-lan-dis-pseudonode`: broadcast LANs, the DIS, and pseudonode LSPs.

## Pre-emptive DIS election and pseudonode handover

```show
title: DIS pre-emption and pseudonode LSP handover to r2
text: Simulate shows r2 pre-empting the DIS with priority 100, originating r2.<cid>-00, and the old DIS purging its pseudonode LSP.
simulate:
  - {path: [r2, sw1, r1], label: "L2 IIH (prio 100, DIS=r2)", at: 0, color: "#1c7ed6"}
  - {path: [r2, sw1, r3], label: "L2 IIH (prio 100, DIS=r2)", at: 0.1, color: "#1c7ed6"}
  - {path: [r2, sw1, r1], label: "L2 LSP r2.<cid>-00 (new)", at: 1.0, color: "#2b8a3e"}
  - {path: [r2, sw1, r3], label: "L2 LSP r2.<cid>-00 (new)", at: 1.1, color: "#2b8a3e"}
  - {path: [r3, sw1, r2], label: "Purge old pseudonode (LT=0)", at: 1.9, color: "#c92a2a"}
  - {path: [r3, sw1, r1], label: "Purge old pseudonode (LT=0)", at: 2.0, color: "#c92a2a"}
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
show network-instance default protocols isis database
```

On `r2`, `show isis interface eth1` reports `LAN Priority: 100, is DIS` with a non-zero `Circuit Id` (such as `0x97`), and `show isis database detail` shows `r2`'s new pseudonode LSP:

```text
r2.97-00             *     62   0x00000001  0xde46    1147    0/0/0
  Extended Reachability: 0000.0000.0002.00 (Metric: 0)
  Extended Reachability: 0000.0000.0001.00 (Metric: 0)
  Extended Reachability: 0000.0000.0003.00 (Metric: 0)
```

In `show isis interface eth1`, `LAN Priority: 100, is DIS` confirms `r2` won election, and `Circuit Id` (`0x97` in this capture) is the 1-byte pseudonode ID appended to `r2`'s System ID (`r2.97-00`). Inside `r2.97-00`, all three routers — including `r2` itself — appear at `Metric: 0`.

### What happened

Unlike OSPF — where raising a router's priority does nothing until the current DR fails — IS-IS handed the DIS role to `r2` immediately. `r2` originated `r2.<cid>-00`, all three routers updated their `.00-00` LSPs to point TLV 22 at `0000.0000.0002.<cid>`, and the old DIS flooded a purge (`Checksum: 0`). Notice on `r1` that the purged pseudonode LSP stays visible briefly with `Checksum: 0`: ISO/IEC 10589 §7.3.16 keeps purged headers for **ZeroAgeLifetime (`60 s`)** so stale copies floating around the network cannot accidentally reinstall it.

<details class="deeper"><summary>Going deeper: DIS hello rate and purged LSP display across vendors</summary>

- **DIS hello rate:** ISO 10589 §8.4.4 recommends sending DIS Hellos 3× faster so a dead DIS is detected quickly without a backup. SR Linux 25.10 divides `hello-interval` by 3 when DIS (`3 s` vs `9 s`), whereas FRR 10.4 sends LAN IIHs at its configured `hello-interval` (`3 s`) even as DIS.
- **Purged LSP display:** During the 60-second ZeroAgeLifetime, SR Linux shows purged headers with `Checksum: 0`, while FRR shows `Chksum 0x0000` with a parenthesized countdown such as `(53)`.

</details>

> **Think about it:** Suppose a fourth router joins this LAN during maintenance with `isis priority 127 level-2`. What brief churn hits the LSDB when it pre-empts `r2`?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-broadcast-dis-dis-election-preemption
```

Then continue with **Next lab ▶**.

## Security lens

- Because IS-IS DIS election is strictly pre-emptive, an attacker on the LAN can send Hellos with `priority 127` (or a higher MAC address at equal priority) to seize the DIS role at any time.
- Rapidly alternating between `priority 127` and stopping causes repeated pseudonode originations, purges, and Shortest Path First (SPF) recalculations across the entire Level 2 domain.
- Notice it: `show isis interface eth1` shows `DIS` changing unexpectedly, and `show network-instance default protocols isis database` accumulates purged pseudonode LSPs (`Checksum: 0`).
- Stop it: enable RFC 5304 cryptographic authentication on LAN Hellos and LSPs so unauthorized nodes cannot participate in election.

## Further consideration

1. Why does ISO 10589 retain a purged LSP header in every router's LSDB for 60 seconds (`ZeroAgeLifetime`) instead of deleting it immediately upon receiving `Remaining Lifetime = 0`?
2. When a higher-priority router reloads and rejoins a broadcast LAN, it pre-empts the DIS immediately. How can that trigger a brief traffic blackhole if the returning router's LSDB is not yet fully synchronized?

## Reference

- [RFC 1142 §8.4](https://www.rfc-editor.org/rfc/rfc1142#section-8.4): Pre-emptive DIS election by priority and SNPA
- [RFC 1142 §7.3.16](https://www.rfc-editor.org/rfc/rfc1142#section-7.3.16): Purged LSPs and ZeroAgeLifetime (60 s)
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis priority` and `show isis interface`
