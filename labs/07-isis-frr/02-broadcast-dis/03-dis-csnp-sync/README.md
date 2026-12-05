# How the DIS keeps the LAN in sync with CSNPs

## Scenario

`r2` is now the Level 2 Designated Intermediate System (DIS) on the shared Local Area Network (LAN) `10.0.10.0/24` with priority `100`, originating the pseudonode Link State Protocol Data Unit (LSP) for all three routers. Unlike a point-to-point (P2P) link, broadcast LANs do not acknowledge every LSP individually. In this lab you shorten `r2`'s Complete Sequence Numbers Protocol Data Unit (CSNP) interval to `5 s` and confirm that only the DIS runs the LAN's periodic roll call.

| Node | Platform | LAN role | Shared LAN interface |
|------|----------|----------|----------------------|
| `r1` | FRRouting (FRR) | Non-DIS | `eth1` `10.0.10.1/24` → sw1 |
| `r2` | FRRouting (FRR) | DIS (priority 100) | `eth1` `10.0.10.2/24` → sw1 |
| `r3` | FRR | Non-DIS | `eth1` `10.0.10.3/24` → sw1 |

## Concepts for this lab

In the previous labs (`isis-broadcast-dis-dis-election-preemption-frr`, and reading lesson `isis-reading-broadcast-dis`), `r2` pre-empted the Designated Intermediate System (DIS) role on `10.0.10.0/24` and originated the LAN's pseudonode Link State Protocol Data Unit (LSP). This lab examines the DIS's second job: **keeping every router's Link-State Database (LSDB) synchronized on a broadcast LAN**.

**Why broadcast LANs skip per-LSP acknowledgments.** On a point-to-point link (`isis-fundamentals-lsps-flooding-spf-frr`), every LSP gets an immediate Partial Sequence Numbers PDU (PSNP) acknowledgment. On a 10-router broadcast LAN, doing that would trigger 9 PSNP frames for every single LSP flooded — and during a topology flap that floods 50 LSPs, 450 PSNP acknowledgments would storm the switch alongside the LSPs themselves.

**Periodic DIS CSNP roll call.** Instead, International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.3.17(b) uses a **periodic roll call** run strictly by the DIS. Whenever any router floods an LSP onto the LAN, nobody sends an immediate PSNP. Every **CSNP interval** (default `10 s`), **only the DIS** multicasts a Level 2 Complete Sequence Numbers PDU (CSNP) to `01:80:c2:00:00:15` listing the `(LSP ID, Sequence Number, Remaining Lifetime, Checksum)` summary of every LSP in its LSDB. Non-DIS routers (`r1` and `r3`) send **zero** CSNPs on the LAN.

When a non-DIS router receives the DIS's CSNP, it compares every entry against its own LSDB and takes one of three actions:
- **Exact match:** both routers hold the same sequence number — do nothing.
- **DIS has a newer LSP (or one the non-DIS missed):** the non-DIS sends a **PSNP** listing the missing LSP IDs, and the DIS multicasts the full LSP onto the LAN so any other router that missed it heals too.
- **Non-DIS holds a newer LSP than the DIS:** the non-DIS immediately multicasts its newer LSP onto the LAN so the DIS and all peers update.

**Timer jitter and what you see in `show` output.** Request for Comments (RFC) 1142 §7.3.15.3 requires every router to apply up to **25% negative jitter** to periodic CSNP timers so multiple DISs across a large network do not drift into lockstep and spike Central Processing Unit (CPU) load simultaneously. When you tune `r2` to `5 s`, captures show L2 CSNPs arriving roughly every `3.75–5 s` exclusively from `r2` (`source-id: 0000.0000.0002.00`).

FRR counts PDUs per router, not per interface, in `show isis summary`: on `r1` the receive (RX) `L2 CSNP` counter climbs with every roll call from `r2`. Tuning the CSNP interval trades control-plane bandwidth for faster loss recovery: if a switch microburst drops one multicast LSP, the worst-case delay before a non-DIS router discovers the missing LSP is one full CSNP interval (`5 s` instead of `10 s`).

```figure
type: header
title: "Level 2 Complete Sequence Numbers PDU (CSNP)"
fields:
  - {name: "Common Header", bytes: 8, about: "The 8 fixed bytes that start every IS-IS PDU: protocol discriminator 0x83, version, ID length, PDU type"}
  - {name: "PDU Length", bits: 16, about: "Size of the whole PDU in bytes"}
  - {name: "Source ID", bits: 56, about: "System ID of the sender plus one circuit ID byte"}
  - {name: "Start LSP ID", bits: 64, about: "Lowest LSP ID this CSNP describes"}
  - {name: "End LSP ID", bits: 64, about: "Highest LSP ID this CSNP describes"}
  - {name: "TLVs", bytes: var, highlight: true, about: "TLV 9 lists a summary of every LSP in that range"}
```

```figure
type: header
title: "TLV 9, LSP Entries (ISO/IEC 10589; RFC 1142), one entry"
fields:
  - {name: "Type", bits: 8, value: "9"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow: 16 for every LSP listed"}
  - {name: "Remaining Lifetime", bits: 16, about: "Seconds left before the LSP expires"}
  - {name: "LSP ID", bits: 64, about: "System ID, pseudonode ID and fragment number of the LSP"}
  - {name: "Sequence Number", bits: 32, highlight: true, about: "Version of the LSP the sender holds"}
  - {name: "Checksum", bits: 16, about: "Fletcher checksum of that LSP"}
```

```mermaid
sequenceDiagram
  participant r1 as r1 (Non-DIS)
  participant r2 as r2 (DIS)
  participant r3 as r3 (Non-DIS)
  r2->>r1: L2 CSNP (every 5 s)
  r2->>r3: L2 CSNP (every 5 s)
  Note over r1: Compares against local LSDB
  r1->>r2: L2 PSNP (only if an LSP is missing)
  r2->>r1: L2 LSP (retransmit missing LSP)
```

## Before you start

- `isis-reading-broadcast-dis`: periodic DIS CSNPs, jitter, and broadcast loss recovery.
- `isis-broadcast-dis-dis-election-preemption-frr`: pre-emptive DIS election and pseudonode LSP handover.

## Tuning the DIS CSNP interval

```show
title: Periodic L2 CSNPs sent exclusively by the DIS (r2)
text: After Task 1, Live mode animates r2's L2 CSNPs every ~5 s on r2–sw1 while r1 and r3 send zero CSNPs. Simulate also shows PSNP recovery if a router misses an LSP.
live: {link: "r2:eth1", filter: "isis", match: "CSNP", label: "L2 CSNP (DIS)", color: "#2b8a3e"}
simulate:
  - {path: [r2, sw1, r1], label: "L2 CSNP (every 5 s)", at: 0, every: 5, count: 2, color: "#2b8a3e"}
  - {path: [r2, sw1, r3], label: "L2 CSNP (every 5 s)", at: 0.1, every: 5, count: 2, color: "#2b8a3e"}
  - {path: [r1, sw1, r2], label: "L2 PSNP (if LSP missing)", at: 1.8, color: "#1c7ed6"}
  - {path: [r2, sw1, r1], label: "L2 LSP (retransmit)", at: 2.8, color: "#2b8a3e"}
```

**Predict.** Before shortening `r2`'s CSNP interval to `5 s`, predict which router will appear as the source of every `L2 CSNP` frame in **Capture** on `r2–sw1`, and whether `r1` sends any CSNPs at all.

**Task 1.** On the DIS (`r2`), shorten the Level 2 CSNP interval on `eth1` from `10 s` to `5 s`:

```on:r2
configure terminal
interface eth1
 isis csnp-interval 5 level-2
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1
     isis csnp-interval 5 level-2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/iri-cr-book/iri_i1.html
eos:
  cmd: |
    interface Ethernet1
     isis csnp-interval 5 level-2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Confirm the timer on `r2` and check `r1`'s PDU counters:

```on:r2
show isis interface eth1
```

```on:r1
show isis summary
```

```text
Area core:
  Net: 49.0001.0000.0000.0001.00
  TX counters per PDU type:
     L2 IIH: 150
     L2 LSP: 26
    L2 CSNP: 35
   LSP RXMT: 0
  RX counters per PDU type:
     L2 IIH: 211
     L2 LSP: 24
    L2 CSNP: 9
    L2 PSNP: 2
```

Open **Capture** on `r2–sw1` with the **IS-IS** (Intermediate System to Intermediate System) preset for 15 seconds. Every `L2 CSNP` frame on the LAN comes from `r2` alone (`source-id: 0000.0000.0002.00`), about every 4–5 s (FRR jitters the timer). 

FRR's counters in `show isis summary` are per router, not per interface, so `r1`'s transmit (TX) `L2 CSNP` counter is not zero: `r1` was the DIS on the LAN before the previous lab, and it is still the DIS on the broadcast `r1–r3` link (`r1.93-00`), where it keeps sending CSNPs. Run `show isis summary` twice a few seconds apart: the receive (RX) `L2 CSNP` counter climbs with every CSNP from `r2`.

### What happened

Changing `isis csnp-interval 5 level-2` on `r2` doubled how often the DIS runs its LAN roll call, while the non-DIS routers sent no CSNPs on the LAN at all. That also exposes the built-in delay of broadcast mode: if a switch microburst drops one multicast LSP, the affected router won't even realize it missed anything until the DIS's next CSNP arrives.

<details class="deeper"><summary>Going deeper: FRR 10.4 JSON (JavaScript Object Notation) quirks on broadcast interfaces</summary>

When automating Intermediate System to Intermediate System (IS-IS) checks on FRR 10.4, two JSON quirks are worth knowing: `show isis interface <if> json` spells the CSNP timer key as `"cnsp-interval"`, and `show isis neighbor json` on a multi-neighbor LAN emits only one neighbor per circuit. Use `show isis neighbor` (text) or `show isis interface <if> json` (`"active-neighbors"`) when inspecting multi-router LANs.

</details>

> **Think about it:** If you had set `isis csnp-interval 5 level-2` on `r3 eth1` instead of `r2 eth1`, would the CSNP rate on the LAN have changed today? When *would* `r3`'s setting kick in?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-broadcast-dis-dis-csnp-sync-frr
```

Then continue with **Next lab ▶**.

## Security lens

- An attacker on the LAN who spoofs a CSNP listing fake higher sequence numbers can trick every router on the segment into flooding PSNP requests and re-syncing continuously.
- Conversely, a rogue DIS that omits real LSPs from its periodic CSNPs causes every other router on the LAN to repeatedly re-flood those LSPs every CSNP interval (amplification).
- Notice it: `show isis summary` shows the `L2 PSNP` or `L2 LSP` TX counters climbing continuously on an otherwise stable network.
- Stop it: authenticate CSNPs and PSNPs with RFC 5304 domain-wide authentication (covered in `isis-operations-convergence-frr`).

## Further consideration

1. A switch port on a six-router broadcast LAN drops one multicast LSP during a microburst. Trace the exact CSNP, PSNP, and LSP frames that heal the database, and give the worst-case recovery delay in terms of `csnp-interval`.
2. Why does RFC 1142 require jittering periodic CSNPs by up to 25%, and what problem would occur on a large backbone if every DIS synchronized its CSNP timer?

## Reference

- [RFC 1142 §7.3.15 & §7.3.17](https://www.rfc-editor.org/rfc/rfc1142#section-7.3.15): Periodic DIS CSNP transmission, jitter, and reliable flooding on broadcast LANs
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis csnp-interval` and `show isis interface`
