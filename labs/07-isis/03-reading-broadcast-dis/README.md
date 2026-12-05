# Broadcast LANs, the DIS, and pseudonodes

On a point-to-point cable, two routers meet directly and know who sits on the other end. Plug five or ten routers into the same Ethernet switch, though, and every router can hear every other router at once. This lesson explains how Intermediate System to Intermediate System (IS-IS) represents a shared Local Area Network (LAN) cleanly, how it elects a spokesperson called the **Designated Intermediate System (DIS)**, and why operators still turn broadcast mode off whenever only two routers share a wire.

## Why a shared LAN needs a pseudonode

Suppose ten routers share one Ethernet Virtual LAN (VLAN). If every router advertised a separate Type-Length-Value (TLV) 22 neighbor link to all nine peers, that single switch would put `10 × 9 = 90` directed edges into the Link-State Database (LSDB). Add ten more routers and the edge count jumps to `380` — growing quadratically ($N(N-1)$) with every router on the segment.

IS-IS solves this by modelling the Ethernet switch itself as an imaginary router called a **pseudonode** (International Organization for Standardization, ISO/IEC 10589 §7.2.4; Request for Comments, RFC 1142 §3.6.7). One real router on the LAN — the **DIS** — acts on the pseudonode's behalf and originates a **pseudonode Link State Protocol Data Unit (LSP)** listing every router attached to the LAN.

```mermaid
flowchart TD
  r1["r1"] -->|"metric 10"| PN(("Pseudonode<br/>r2.97-00"))
  r2["r2 (DIS)"] -->|"metric 10"| PN
  r3["r3"] -->|"metric 10"| PN
  PN -.->|"metric 0"| r1
  PN -.->|"metric 0"| r2
  PN -.->|"metric 0"| r3
```

Now ten routers need only `10` edges into the pseudonode and `10` edges back out (`20` edges instead of `90`). Look closely at the return costs:
- Each real router advertises its configured outbound interface metric (for example, `10`) toward the pseudonode `<DIS-SysID>.<Circuit-ID>`.
- The pseudonode LSP advertises every attached router (including the DIS itself) at **metric `0`**.

That zero-cost return edge keeps Shortest Path First (SPF) path math exact: crossing the LAN from `r1` to `r3` costs `10 (r1 → pseudonode) + 0 (pseudonode → r3) = 10`, never `20`.

## LAN Hellos and TLV 6 neighbor verification

On a broadcast circuit, IS-IS does not use Point-to-Point (P2P) Hellos or RFC 5303 TLV 240. Instead, routers multicast **Level 1 LAN Intermediate System Hello (IIH)** (PDU Type 15) to Media Access Control (MAC) address `01:80:c2:00:00:14` (*AllL1IS*) and **Level 2 LAN IIH** (PDU Type 16) to `01:80:c2:00:00:15` (*AllL2IS*).

```figure
type: header
title: "Level 2 LAN Hello (IIH), carrying TLV 6"
fields:
  - {name: "Common Header", bytes: 8, about: "The 8 fixed bytes that start every IS-IS PDU: protocol discriminator 0x83, version, ID length, PDU type"}
  - {name: "Reserved", bits: 6, value: 0, about: "Unused, sent as zero"}
  - {name: "Circuit Type", bits: 2, about: "Levels the sender runs on this link: 1 Level 1, 2 Level 2, 3 both"}
  - {name: "Source ID", bits: 48, about: "System ID of the router sending this Hello"}
  - {name: "Holding Time", bits: 16, about: "Seconds a neighbor waits for the next Hello before declaring this router down"}
  - {name: "PDU Length", bits: 16, about: "Size of the whole PDU in bytes"}
  - {name: "Reserved ", bits: 1, value: 0, about: "Unused, sent as zero"}
  - {name: "Priority", bits: 7, about: "DIS election priority, 0 to 127; highest wins"}
  - {name: "LAN ID", bits: 56, highlight: true, about: "System ID of the DIS plus its circuit ID byte, as the sender sees it"}
  - {name: "TLVs", bytes: var, about: "Includes TLV 6, IS Neighbors: the MAC addresses this router has heard"}
```

```figure
type: header
title: "TLV 6, IS Neighbors (ISO/IEC 10589; RFC 1142)"
fields:
  - {name: "Type", bits: 8, value: "6"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow: 6 for every neighbor listed"}
  - {name: "Neighbor SNPA", bytes: var, highlight: true, about: "Subnetwork Point of Attachment: the 6-byte MAC address of a neighbor heard on this LAN; repeats"}
```

How does a router confirm bidirectional reachability on a shared switch? Every LAN IIH carries **TLV 6 (*IS Neighbors*)**, listing the 6-byte MAC address — called the **Subnetwork Point of Attachment (SNPA)** — of every neighbor from which it has recently heard a LAN Hello (RFC 1142 §8.4).
1. When `r2` joins the LAN, it sends an L2 LAN IIH with an empty TLV 6.
2. `r1` and `r3` hear `r2`, add `r2`'s MAC address to their own TLV 6 lists, and multicast their next LAN IIHs.
3. As soon as `r2` sees its own MAC address inside `r1`'s TLV 6 and `r3`'s TLV 6, `r2` brings both adjacencies to `Up`.

Crucially, **every router on a broadcast LAN forms a full mesh of `Up` adjacencies with every other router** — not just with the DIS. In Open Shortest Path First (OSPF), non-Designated Router (DR) peers stop at `2-Way` and never become `Full` with each other; in IS-IS, `r1` and `r3` are `Up` with each other even while `r2` is the DIS.

## DIS election, pre-emption, and handover

Every LAN IIH carries a 7-bit **Priority** field (`0–127`, default `64`) and a 7-byte **LAN ID** naming the router the sender currently considers DIS (`<System-ID>.<1-byte-Circuit-ID>`). The election rules (RFC 1142 §8.4.5) are deliberately simple:

1. **Highest Priority wins** (`127` beats `100`, which beats `64`). Unlike OSPF, **`priority 0` is still eligible** — a router with priority `0` still becomes DIS if every neighbor has priority `0` or goes down.
2. **Tie-breaker: highest MAC address (SNPA)** on that interface (not highest Internet Protocol (IP) address or System ID).
3. **No backup DIS:** there is no Backup Designated Router (BDR) equivalent.
4. **Strictly pre-emptive:** if a new router joins the LAN with a higher priority (or higher MAC at equal priority), it takes over the DIS role immediately.

| Property | OSPF DR / BDR | IS-IS DIS |
|---|---|---|
| **Backup coordinator** | Yes (BDR) | None |
| **Pre-emption** | Non-preemptive | Pre-emptive |
| **Priority 0** | Disqualified | Still eligible |
| **Tie-breaker** | Highest IPv4 Router ID | Highest MAC address (SNPA) |
| **Non-DR/DIS peering** | Stops at `2-Way` | Full mesh of `Up` adjacencies |
| **LAN representation** | Type 2 Network Link-State Advertisement (LSA) | Pseudonode LSP `<DIS>.<cid>-00` |

Why could IS-IS skip a backup DIS and allow pre-emption without breaking the LAN? Because every router is *already* `Up` with every other router, and ISO/IEC 10589 §8.4.4 recommends that the DIS send LAN Hellos **three times faster** than non-DIS routers (for example, every `3 s` instead of `9 s`), so a dead DIS is detected rapidly and the next highest router steps in right away.

### What happens during a DIS handover

When `r2` raises its priority to `100` and pre-empts `r3`:
1. `r2` stamps `Priority = 100` and `LAN ID = r2.<cid>` in its next L2 LAN IIH.
2. `r1` and `r3` immediately recognize `r2` as the new DIS.
3. `r2` originates a brand-new pseudonode LSP (`r2.<cid>-00`) listing `r1`, `r2`, and `r3` at metric `0`.
4. All three routers update their own `.00-00` LSPs so TLV 22 points to `r2.<cid>` instead of `r3.<old-cid>`.
5. The old DIS (`r3`) **purges** its old pseudonode LSP by flooding `r3.<old-cid>-00` with `Remaining Lifetime = 0` and `Checksum = 0`. Every router holds that purged header in its LSDB for **ZeroAgeLifetime (`60 s`, RFC 1142 §7.3.16)** so a delayed copy floating around the network cannot accidentally resurrect it.

## Periodic DIS Complete Sequence Numbers PDU (CSNP) synchronization

On a point-to-point link, every LSP receives an immediate Partial Sequence Numbers PDU (PSNP) acknowledgment. On a 10-router LAN, doing that would trigger 9 PSNP frames for every single LSP flooded — an acknowledgment storm.

Instead, broadcast LANs use a **periodic roll call** run **only by the DIS** (RFC 1142 §7.3.15 & §7.3.17):
- When any router floods a new LSP onto the LAN, nobody sends an immediate PSNP.
- Every **Complete Sequence Numbers PDU (CSNP) interval** (default `10 s`, jittered by up to 25% so multiple DISs do not synchronize), **only the DIS** multicasts a CSNP listing every LSP in its LSDB. Non-DIS routers send **zero** CSNPs.
- Each non-DIS router compares the DIS's CSNP against its own LSDB:
  - If the DIS lists an LSP that the router is missing (or a newer sequence number), the router sends a **PSNP** requesting it, and the DIS retransmits the LSP.
  - If the router holds a *newer* LSP than the DIS's CSNP, the router multicasts that newer LSP onto the LAN so the DIS and all peers catch up.

```mermaid
sequenceDiagram
  participant r1 as r1 (Non-DIS)
  participant r2 as r2 (DIS)
  participant r3 as r3 (Non-DIS)
  r2->>r1: L2 CSNP (every 10 s: full LSDB list)
  r2->>r3: L2 CSNP (every 10 s: full LSDB list)
  Note over r1: Missing LSP r3.00-00 seq 5
  r1->>r2: L2 PSNP (request r3.00-00)
  r2->>r1: L2 LSP r3.00-00 (Seq 5)
  r2->>r3: L2 LSP r3.00-00 (Seq 5)
```

**What goes wrong:** Notice the built-in recovery latency. If a switch microburst drops one multicast LSP destined for `r1`, `r1` does not know it missed anything until the DIS's next CSNP arrives — up to one full CSNP interval later (`10 s` by default).

## Why point-to-point beats broadcast on two-router links

Every Ethernet interface defaults to `broadcast` in both Nokia Service Router Linux (SR Linux) and FRRouting (FRR), even when a `/31` cable connects just two routers. Leaving a two-router Ethernet link in `broadcast` mode wastes resources:
- **Unnecessary pseudonode LSPs:** a 200-router backbone with 300 two-router Ethernet links creates 300 extra pseudonode LSPs and 300 extra vertices for SPF to traverse.
- **Slower loss recovery:** a dropped LSP waits up to `10 s` for the DIS's periodic CSNP instead of triggering an immediate P2P PSNP acknowledgment and retransmission.
- **No RFC 5303 protection:** broadcast links use TLV 6 instead of TLV 240, and remain exposed to DIS pre-emption churn.

**RFC 5309** (*Point-to-Point Operation over LAN in Link State Routing Protocols*) therefore recommends configuring every two-router Ethernet link as `point-to-point`. Both ends must be switched together: if one end sends P2P Hellos (`09:00:2b:00:00:05`) while the other sends L2 LAN Hellos (`01:80:c2:00:00:15`), the adjacency drops immediately.

## Check your understanding

1. Four routers share a broadcast LAN with default interface metric `10`. What is the total IS-IS path cost from `r1` to `r4` across the pseudonode, and why is it not `20`?

   <details class="deeper"><summary>Answer</summary>

   `10`. `r1` advertises metric `10` to the pseudonode, and the pseudonode LSP advertises metric `0` back to every attached router (`r1`, `r2`, `r3`, `r4`), so `10 + 0 = 10`.

   </details>

2. On a shared LAN, `r1` has priority `64` and MAC `02:aa:00:00:00:01`; `r2` has priority `64` and MAC `02:bb:00:00:00:02`; `r3` joins later with priority `100` and MAC `02:00:00:00:00:03`. Who is DIS before and after `r3` joins?

   <details class="deeper"><summary>Answer</summary>

   Before `r3` joins, `r2` is DIS (tied at priority `64`, higher MAC wins). As soon as `r3` joins, `r3` pre-empts `r2` immediately because priority `100 > 64`, even though `r3`'s MAC is lower.

   </details>

3. On a broadcast LAN where `r2` is DIS, `r1` and `r3` show `CSNP sent = 0` on their LAN interfaces. Is something broken?

   <details class="deeper"><summary>Answer</summary>

   No — that is normal broadcast behavior. Only the DIS sends periodic CSNPs on a LAN; non-DIS routers only receive CSNPs and send PSNPs if they are missing an LSP.

   </details>

4. Why does configuring `point-to-point` on only one end of a two-router Ethernet link break the adjacency?

   <details class="deeper"><summary>Answer</summary>

   The `point-to-point` end sends P2P IIHs (PDU Type 17) to `09:00:2b:00:00:05`, while the `broadcast` end sends LAN IIHs (PDU Type 15/16) to `01:80:c2:00:00:14` or `15`. The two PDU types and state machines do not interoperate.

   </details>

## Where you'll see this

- `isis-broadcast-dis-lan-dis-pseudonode`: joining a three-router Ethernet bridge, full-mesh `Up` adjacencies, and inspecting a pseudonode LSP.
- `isis-broadcast-dis-dis-election-preemption`: deterministic DIS priority `100`, immediate pre-emption, and purged pseudonode headers (`ZeroAgeLifetime`).
- `isis-broadcast-dis-dis-csnp-sync`: tuning the DIS CSNP interval to `5 s` and confirming non-DIS routers send zero CSNPs.
- `isis-broadcast-dis-p2p-over-lan`: converting a two-router Ethernet cable to RFC 5309 point-to-point and eliminating its redundant pseudonode.
