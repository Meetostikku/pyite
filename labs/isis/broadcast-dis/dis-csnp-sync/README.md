# How the DIS keeps the LAN in sync with CSNPs

## Introduction

**Recap.** On a shared Local Area Network (LAN), Intermediate System to Intermediate System (IS-IS)
draws the LAN as one imaginary router, the pseudonode, and the elected Designated Intermediate System
(DIS) speaks for it (`isis-reading-broadcast-dis`). In `dis-election-preemption` the DIS role moved
to `r2`.

**The problem this lab is about.** On a point-to-point link, each router acknowledges every Link State
Protocol Data Unit (LSP) it receives. On a LAN with many routers, an acknowledgment from every router
for every LSP would multiply the traffic. The IS-IS designers chose instead to multicast each LSP on
the LAN once, with no acknowledgments, and to let a periodic summary from the DIS, the Complete
Sequence Numbers PDU (CSNP), catch any that were lost (Perlman, Callon and Shand, 1993, §7). This lab
watches that summary and tunes how often it goes out.

**Where this lab fits.** This is the third of four labs on the shared LAN of the broadcast series.
After it, `p2p-over-lan` leaves the LAN and looks at the direct cable between `r1` and `r3`.

## Before you start

- `isis-reading-broadcast-dis`: periodic Designated Intermediate System (DIS) Complete Sequence Numbers PDUs (CSNPs), jitter, and loss recovery on a broadcast Local Area Network (LAN).
<!-- only: srl -->
- `isis-broadcast-dis-dis-election-preemption`: pre-emptive DIS election and pseudonode Link State Protocol Data Unit (LSP) handover.
<!-- /only -->
<!-- only: frr -->
- `isis-broadcast-dis-dis-election-preemption-frr`: pre-emptive DIS election and pseudonode Link State Protocol Data Unit (LSP) handover.
<!-- /only -->
- From the fundamentals series: how a point-to-point link acknowledges each LSP with a Partial Sequence Numbers PDU (PSNP).

## Scenario

`r2` is now the Level 2 DIS on the shared LAN `10.0.10.0/24`, with priority `100`. It originates the pseudonode LSP for all three routers. On a point-to-point (P2P) link, Intermediate System to Intermediate System (IS-IS) acknowledges every LSP. On a broadcast LAN it doesn't. In this lab you shorten `r2`'s CSNP interval to `5 s` and confirm that only the DIS runs the LAN's periodic roll call.

| Node | Platform | LAN role | Shared LAN interface |
|------|----------|----------|----------------------|
<!-- only: srl -->
| `r1` | Nokia Service Router Linux (SR Linux) | Non-DIS | `e1-1` `10.0.10.1/24` → sw1 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRRouting (FRR) | Non-DIS | `eth1` `10.0.10.1/24` → sw1 |
<!-- /only -->
| `r2` | FRRouting (FRR) | DIS (priority 100) | `eth1` `10.0.10.2/24` → sw1 |
| `r3` | FRR | Non-DIS | `eth1` `10.0.10.3/24` → sw1 |

## Concepts for this lab

<!-- only: srl -->
In the previous labs (`isis-broadcast-dis-dis-election-preemption`, and reading lesson `isis-reading-broadcast-dis`), `r2` pre-empted the DIS role on `10.0.10.0/24` and originated the LAN's pseudonode LSP. This lab examines the DIS's second job: **keeping every router's Link-State Database (LSDB) synchronized on a broadcast LAN**.
<!-- /only -->
<!-- only: frr -->
In the previous labs (`isis-broadcast-dis-dis-election-preemption-frr`, and reading lesson `isis-reading-broadcast-dis`), `r2` pre-empted the DIS role on `10.0.10.0/24` and originated the LAN's pseudonode LSP. This lab examines the DIS's second job: **keeping every router's Link-State Database (LSDB) synchronized on a broadcast LAN**.
<!-- /only -->

<!-- only: srl -->
**Why broadcast LANs skip per-LSP acknowledgments.** On a point-to-point link (`isis-fundamentals-lsps-flooding-spf`), every LSP gets a Partial Sequence Numbers PDU (PSNP) acknowledgment, sent at the next PSNP interval (2 s by default, [Request for Comments (RFC) 1142 §7.3.15.4](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.15.4)). Do that on a 10-router broadcast LAN and every LSP flooded triggers 9 PSNP frames. A topology flap that floods 50 LSPs would add 450 PSNPs, storming the switch alongside the LSPs themselves.
<!-- /only -->
<!-- only: frr -->
**Why broadcast LANs skip per-LSP acknowledgments.** On a point-to-point link (`isis-fundamentals-lsps-flooding-spf-frr`), every LSP gets a Partial Sequence Numbers PDU (PSNP) acknowledgment, sent at the next PSNP interval (2 s by default, [Request for Comments (RFC) 1142 §7.3.15.4](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.15.4)). Do that on a 10-router broadcast LAN and every LSP flooded triggers 9 PSNP frames. A topology flap that floods 50 LSPs would add 450 PSNPs, storming the switch alongside the LSPs themselves.
<!-- /only -->

Step through one LSP on `sw1`, first with point-to-point habits and then the way a LAN really does it:

<!-- only: srl -->
```show
title: One LSP on the LAN, with and without acknowledgments
text: r1 floods a new LSP onto sw1. Count the frames.
simplifies: Three routers stand in for ten; the "with acknowledgments" half is what IS-IS avoids, not what it does.
tables:
  "PSNPs needed":
    columns: [LAN, LSPs flooded, PSNPs]
    rows:
      - [this LAN, 1 LSP, "-"]
simulate:
  - caption: r1 multicasts its new LSP once. sw1 copies it to every other port.
    send:
      - {path: [r1, sw1, r2], label: "LSP r1.00-00", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r1.00-00"}}
      - {path: [r1, sw1, r3], label: "LSP r1.00-00", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r1.00-00"}}
  - caption: If every receiver acknowledged it as on a point-to-point link, each would send a PSNP back. Here that's 2; on a ten-router LAN it's 9 for every LSP.
    send:
      - {path: [r2, sw1, r1], label: PSNP ack, color: "#c92a2a", pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0002.00", Purpose: "acknowledge"}}
      - {path: [r3, sw1, r1], label: PSNP ack, color: "#c92a2a", pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0003.00", Purpose: "acknowledge"}}
    tables: {"PSNPs needed": {set: [[this LAN, 1 LSP, "2"], [ten routers, 50 LSPs, "450"]]}}
  - caption: So on a LAN nobody acknowledges at all. r1 sends the LSP once and forgets about it; the DIS's periodic CSNP will catch anyone who missed it.
    tables: {"PSNPs needed": {set: [[this LAN, 1 LSP, "0"], [ten routers, 50 LSPs, "0"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: One LSP on the LAN, with and without acknowledgments
text: r1 floods a new LSP onto sw1. Count the frames.
simplifies: Three routers stand in for ten; the "with acknowledgments" half is what IS-IS avoids, not what it does.
tables:
  "PSNPs needed":
    columns: [case, LSPs flooded, PSNPs]
    rows:
      - [this LAN, 1 LSP, "-"]
simulate:
  - caption: r1 multicasts its new LSP once. sw1 copies it to every other port.
    send:
      - {path: [r1, sw1, r2], label: "LSP r1.00-00", color: "#2b8a3e"}
      - {path: [r1, sw1, r3], label: "LSP r1.00-00", color: "#2b8a3e"}
  - caption: If every receiver acknowledged it as on a point-to-point link, each would send a PSNP back. Here that's 2; on a ten-router LAN it's 9 for every LSP.
    send:
      - {path: [r2, sw1, r1], label: PSNP ack, color: "#c92a2a"}
      - {path: [r3, sw1, r1], label: PSNP ack, color: "#c92a2a"}
    tables: {"PSNPs needed": {set: [[this LAN, 1 LSP, "2"], [ten routers, 50 LSPs, "450"]]}}
  - caption: So on a LAN nobody acknowledges at all. r1 sends the LSP once and forgets about it; the DIS's periodic CSNP will catch anyone who missed it.
    tables: {"PSNPs needed": {set: [[this LAN, 1 LSP, "0"], [ten routers, 50 LSPs, "0"]]}}
```
<!-- /only -->

**The DIS's periodic roll call.** Instead, the International Organization for Standardization (ISO) standard, ISO/IEC 10589 §7.3.17 ([RFC 1142 §7.3.17](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.17) reprints the text), uses a **periodic roll call** run only by the DIS. When a router floods an LSP onto the LAN, nobody sends a PSNP back.

<!-- only: srl -->
Instead, every **CSNP interval** (default `10 s`), **only the DIS** multicasts a Level 2 CSNP to `01:80:c2:00:00:15`. The CSNP lists a summary of every LSP in the DIS's LSDB: `(LSP ID, Sequence Number, Remaining Lifetime, Checksum)`. Non-DIS routers (`r1` and `r3`) send **zero** CSNPs.
<!-- /only -->
<!-- only: frr -->
Instead, every **CSNP interval** (default `10 s`), **only the DIS** multicasts a Level 2 CSNP to `01:80:c2:00:00:15`. The CSNP lists a summary of every LSP in the DIS's LSDB: `(LSP ID, Sequence Number, Remaining Lifetime, Checksum)`. Non-DIS routers (`r1` and `r3`) send **zero** CSNPs on the LAN.
<!-- /only -->

When a non-DIS router receives the DIS's CSNP, it compares every entry with its own LSDB. Each entry leads to one of three outcomes:

- **Exact match:** both routers hold the same sequence number. Nothing happens.
- **The DIS has a newer LSP (or one the non-DIS missed):** the non-DIS sends a **PSNP** listing the LSP IDs it needs. The DIS multicasts the full LSP onto the LAN, so any other router that missed it heals too.
- **The non-DIS holds a newer LSP than the DIS:** the non-DIS multicasts its newer LSP onto the LAN straight away, so the DIS and all peers update.

Step through all three outcomes of one roll call:

<!-- only: srl -->
```show
title: One CSNP, three outcomes
text: r2, the DIS, multicasts its CSNP. r1 missed an LSP; r3 holds a newer one than r2.
simplifies: Each LSDB is cut down to two entries; a real CSNP lists every LSP in the database.
tables:
  "Sequence numbers held":
    columns: [LSP, r1, r2 (DIS), r3]
    rows:
      - [LSP x, "missing", "7", "7"]
      - [r3.00-00, "5", "5", "6"]
simulate:
  - caption: r2 multicasts its CSNP listing every LSP it holds; sw1 delivers it to r1 and r3. Only the DIS sends CSNPs on this LAN.
    send:
      - {path: [r2, sw1, r1], label: "CSNP: x 7, r3 5", color: "#1c7ed6", pdu: {proto: "IS-IS L2 CSNP", "Source ID": "0000.0000.0002.00", Entries: "x 7, r3 5"}}
      - {path: [r2, sw1, r3], label: "CSNP: x 7, r3 5", color: "#1c7ed6", pdu: {proto: "IS-IS L2 CSNP", "Source ID": "0000.0000.0002.00", Entries: "x 7, r3 5"}}
  - caption: r1 compares and finds it is missing LSP x, so it sends a PSNP asking for it. r1's copy of r3.00-00 matches, so nothing is needed there.
    send: [{path: [r1, sw1, r2], label: "PSNP: request x", color: "#1c7ed6", pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0001.00", Purpose: "request x"}}]
  - caption: r2 multicasts LSP x onto the LAN. Anyone else who missed it heals at the same time.
    send:
      - {path: [r2, sw1, r1], label: "LSP x seq 7", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "LSP x", Sequence: "7"}}
      - {path: [r2, sw1, r3], label: "LSP x seq 7", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "LSP x", Sequence: "7"}}
    tables: {"Sequence numbers held": {set: [[LSP x, "7", "7", "7"]]}}
  - caption: r3 sees the DIS list r3.00-00 at 5 while it holds 6, a newer copy. It multicasts its newer LSP straight away, and r1 and r2 update.
    send:
      - {path: [r3, sw1, r2], label: "LSP r3 seq 6", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", Sequence: "6"}}
      - {path: [r3, sw1, r1], label: "LSP r3 seq 6", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", Sequence: "6"}}
    tables: {"Sequence numbers held": {set: [[r3.00-00, "6", "6", "6"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: One CSNP, three outcomes
text: r2, the DIS, multicasts its CSNP. r1 missed an LSP; r3 holds a newer one than r2.
simplifies: Each LSDB is cut down to two entries; a real CSNP lists every LSP in the database.
tables:
  "Sequence numbers held":
    columns: [LSP, r1, r2 (DIS), r3]
    rows:
      - [LSP x, "missing", "7", "7"]
      - [r3.00-00, "5", "5", "6"]
simulate:
  - caption: r2 multicasts its CSNP listing every LSP it holds; sw1 delivers it to r1 and r3. Only the DIS sends CSNPs on this LAN.
    send:
      - {path: [r2, sw1, r1], label: "CSNP: x 7, r3 5", color: "#1c7ed6", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0002.00, "LSP x": seq 7, r3.00-00: seq 5}}
      - {path: [r2, sw1, r3], label: "CSNP: x 7, r3 5", color: "#1c7ed6", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0002.00, "LSP x": seq 7, r3.00-00: seq 5}}
  - caption: r1 compares and finds it is missing LSP x, so it sends a PSNP asking for it. r1's copy of r3.00-00 matches, so nothing is needed there.
    send: [{path: [r1, sw1, r2], label: "PSNP: request x", color: "#1c7ed6", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0001.00, Request: "LSP x"}}]
  - caption: r2 multicasts LSP x onto the LAN. Anyone else who missed it heals at the same time.
    send:
      - {path: [r2, sw1, r1], label: "LSP x seq 7", color: "#2b8a3e"}
      - {path: [r2, sw1, r3], label: "LSP x seq 7", color: "#2b8a3e"}
    tables: {"Sequence numbers held": {set: [[LSP x, "7", "7", "7"]]}}
  - caption: r3 sees the DIS list r3.00-00 at 5 while it holds 6, a newer copy. It multicasts its newer LSP straight away, and r1 and r2 update.
    send:
      - {path: [r3, sw1, r2], label: "LSP r3 seq 6", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, Sequence: "6"}}
      - {path: [r3, sw1, r1], label: "LSP r3 seq 6", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, Sequence: "6"}}
    tables: {"Sequence numbers held": {set: [[r3.00-00, "6", "6", "6"]]}}
```
<!-- /only -->

**A roll call in several parts.** A large database doesn't fit in one CSNP, so each one names the range of LSPs it covers. Because of that range, a router can act on one part without waiting for the rest: anything missing inside the range is something the DIS doesn't have. If one part gets lost, a gap in that range might go unnoticed until a later CSNP covers it again (Perlman, Callon and Shand, 1993, §9; see Reference).

**Timer jitter.** ISO/IEC 10589 §10.1 (published as Request for Comments (RFC) 1142, [§10.1](https://www.rfc-editor.org/rfc/rfc1142.html#section-10.1)) asks every router to jitter each periodic timer that sends PDUs. Each interval is shortened by a random amount of up to **25%**. Without it, many DISs across a large network could drift into lockstep. The standard's reason: synchronized timers make traffic peaks, which can overload both the medium and the systems receiving the PDUs. FRR jitters less: its CSNP timer uses `CSNP_JITTER` 10%.

<!-- only: srl -->
**The trade-off.** Tuning `csnp-interval` trades control-plane bandwidth for faster loss recovery. Say a switch microburst drops one multicast LSP. The worst-case delay before a non-DIS router discovers the gap is one full CSNP interval (`5 s` instead of `10 s`).
<!-- /only -->
<!-- only: frr -->
**Counters and the trade-off.** FRR counts PDUs per IS-IS area (one per router here), not per interface, in `show isis summary`. On `r1` the receive (RX) `L2 CSNP` counter climbs with every roll call from `r2`. Tuning the CSNP interval trades control-plane bandwidth for faster loss recovery. Say a switch microburst drops one multicast LSP. The worst-case delay before a non-DIS router discovers the gap is one full CSNP interval (`5 s` instead of `10 s`).
<!-- /only -->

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
title: "TLV 9, LSP Entries, one entry"
note: "Layout from ISO/IEC 10589 and RFC 1142."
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

<details class="deeper"><summary>Going deeper: how a CSNP describes a large database, and why LAN flooding sends once</summary>

A CSNP's fixed header names a range: **Start LSP ID** and **End LSP ID** (8 bytes each). The CSNP
promises "I have listed every LSP I hold between these two IDs". Each entry is 16 bytes (Remaining
Lifetime 2, LSP ID 8, Sequence Number 4, Checksum 2), and the LSP Entries Type-Length-Value (TLV 9) holds at most 15 of
them, so a full database needs many TLVs and, once the entries no longer fit in one PDU, several CSNPs (a 1492-byte CSNP has room for six full TLVs: (1492 − 33) ÷ 242 = 6, so 90 entries).

The first
starts at `0000.0000.0000.00-00`, the last ends at `ffff.ffff.ffff.ff-ff`, and the ranges in between
join up with no gaps.

The range matters because absence is information. If an LSP falls inside the range but isn't listed,
the DIS doesn't have it, so a router that does holds something newer and floods it onto the LAN.
That is how the roll call repairs gaps in both directions.

<!-- only: srl -->
Here is one of `r2`'s roll calls, captured on `r1` in the FRR version of this lab before Task 1:
<!-- /only -->
<!-- only: frr -->
Here is one of `r2`'s roll calls, captured on `r1` before Task 1:
<!-- /only -->

```figure
type: header
title: "r2's L2 CSNP, as captured: 115 bytes, five entries"
note: "Fixed fields from RFC 1142 §9.11 (the ISO/IEC 10589 text) as decoded by tcpdump; the 8-byte common header that every IS-IS PDU starts with is left out. Values from one run."
fields:
  - {name: PDU Length, bits: 16, value: 115, about: "33-byte header plus one TLV 9 of 2 + 80 bytes"}
  - {name: Source ID, bits: 56, value: "0000.0000.0002.00", about: "r2 itself (pseudonode byte 00), not the pseudonode it speaks for"}
  - {name: Start LSP ID, bits: 64, value: "0000.0000.0000.00-00"}
  - {name: End LSP ID, bits: 64, value: "ffff.ffff.ffff.ff-ff", about: "first and last possible IDs: this one CSNP covers the whole database"}
  - {name: "TLV 9: LSP Entries", short: TLV 9, bits: var, value: "length 80 = 5 × 16", highlight: true, about: "r1.00, r1.dc, r2.00, r2.da (the pseudonode) and r3.00"}
```

Five LSPs at 16 bytes each make the 80-byte TLV, and the whole database fits in one CSNP, so its range is the full `0000…` to `ffff…`. Two of the entries are pseudonode LSPs: `0000.0000.0002.da-00` is the LAN's current pseudonode, and `0000.0000.0001.dc-00` is one `r1` originated: only a DIS originates pseudonode LSPs, so `r1` held the role at some point before `r2` took it, and that LSP stays in every database while its Remaining Lifetime counts down.

The capture also shows the interval is not exact. Two consecutive CSNPs left `r2` 9.0 s apart, not 10 s: FRR's `isis_jitter()` shortens each CSNP timer by a random amount up to 10 % (`CSNP_JITTER` in `isis_constants.h`). The standard asks for this on every periodic timer that sends PDUs, so that routers' timers don't become synchronized and send in bursts (RFC 1142 §10.1, which uses 25 %; FRR picks 10 % for CSNPs).

Requests are batched: a router that finds several stale entries sends one PSNP listing them all at
its next PSNP interval (FRR default 2 s), and the DIS then floods the requested LSPs to the LAN
multicast address, so every router that missed them catches up at once.

**Why a LAN sends each LSP once.** Inside each router, flooding is a per-interface "send this LSP"
flag (ISO/IEC 10589 §7.3.15). On a point-to-point link the flag stays set until a PSNP acknowledges
the LSP, so it is resent every 5 s.

On a broadcast LAN the flag is cleared as soon as the LSP has
been multicast once. Reliability comes entirely from the DIS's next CSNP. So on a LAN the
worst case for a lost LSP is one CSNP interval plus one PSNP interval, about 12 s with FRR's
defaults (10 s + 2 s) and 7 s after this lab's change.

</details>

## Tuning the DIS CSNP interval

<!-- only: srl -->
**Predict.** Before shortening `r2`'s CSNP interval to `5 s`, make two guesses. Concepts said only the DIS sends CSNPs, and that FRR jitters its CSNP timer by up to 10%. How far apart will the `L2 CSNP` frames be in **Capture** on `r2–sw1`: exactly 5 s, or something else? And what `CSNP sent` count will `r1` show on `ethernet-1/1.0`?
<!-- /only -->
<!-- only: frr -->
**Predict.** Before shortening `r2`'s CSNP interval to `5 s`, make two guesses. How far apart will the `L2 CSNP` frames be in **Capture** on `r2–sw1`: exactly 5 s, or something else? And will `r1`'s transmit counter for `L2 CSNP` in `show isis summary` stay at zero?
<!-- /only -->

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-a1.html
eos:
  cmd: |
    interface Ethernet1
     isis csnp-interval 5 level-2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

<!-- only: srl -->
Confirm the timer on `r2` and check `r1`'s `ethernet-1/1.0` L2 PDU counters:
<!-- /only -->
<!-- only: frr -->
Confirm the timer on `r2` and check `r1`'s PDU counters:
<!-- /only -->

```on:r2
show isis interface eth1
```

<!-- only: srl -->
```on:r1
info from state network-instance default protocols isis instance core interface ethernet-1/1.0 level 2 statistics
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show isis summary
```
<!-- /only -->

<!-- only: srl -->
Open **Capture** on `r2–sw1` with the **IS-IS** preset for 15 seconds. Every `L2 CSNP` frame comes from `r2` alone (`Source-ID: 0000.0000.0002.00`), every 4 s. FRR's jitter takes 1 s off the 5 s interval. In the FRR version of this lab, whose `r2` runs the same FRR 10.4.1, every interval between L2 CSNPs after Task 1 was 4.00 s (19 in a row). A DIS left at the default 10 s sent them every 9.00 s.
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
Meanwhile, SR Linux's per-interface L2 statistics on `r1` show `pdu CSNP` with `sent 0` and `received` climbing steadily. Non-DIS routers stay silent until they spot a gap.
<!-- /only -->
<!-- only: frr -->
Open **Capture** on `r2–sw1` with the **IS-IS** preset for 15 seconds. Every `L2 CSNP` frame on the LAN comes from `r2` alone (`source-id: 0000.0000.0002.00`), every 4 s. FRR's jitter takes 1 s off the 5 s interval. When we measured on `r2` after Task 1, every interval between L2 CSNPs was 4.00 s (19 in a row). A DIS left at the default 10 s sent them every 9.00 s.
<!-- /only -->

<!-- only: srl -->
Here is the 5-second roll call after Task 1, with `r1`'s counters:
<!-- /only -->
<!-- only: frr -->
FRR's counters in `show isis summary` are per IS-IS area (one per router here), not per interface. So `r1`'s transmit (TX) `L2 CSNP` counter is usually not zero: `r1` sends CSNPs on any broadcast link where it is DIS. That is often the broadcast `r1–r3` cable (pseudonode `r1.<cid>-00`, for example `r1.0f-00`). `r1` wins there when its Media Access Control (MAC) address is higher than `r3`'s. In some runs `r1` was also the LAN's DIS before the previous lab.
<!-- /only -->

<!-- only: srl -->
```show
title: CSNPs every 4 s, from r2 only
text: After Task 1, r2's Level 2 CSNP interval is 5 s. FRR's jitter took 1 s off every interval when we measured it.
simplifies: The counters show the trend, not exact values.
tables:
  "r1 ethernet-1/1.0, Level 2 CSNP counters":
    columns: [counter, value]
    rows:
      - [sent, "0"]
      - [received, "n"]
simulate:
  - caption: At t = 0 s r2 multicasts a CSNP; r1 and r3 both receive it.
    send:
      - {path: [r2, sw1, r1], label: "CSNP t=0", color: "#1c7ed6", pdu: {proto: "IS-IS L2 CSNP", "Source ID": "0000.0000.0002.00"}}
      - {path: [r2, sw1, r3], label: "CSNP t=0", color: "#1c7ed6", pdu: {proto: "IS-IS L2 CSNP", "Source ID": "0000.0000.0002.00"}}
    tables: {"r1 ethernet-1/1.0, Level 2 CSNP counters": {set: [[received, "n + 1"]]}}
  - caption: The next one comes 4.0 s later, not 5. The standard shortens every interval by a random amount up to 25% so DISs across a big network don't drift into step; FRR's 10% jitter on a 5 s timer took 1 s off each one here.
    send:
      - {path: [r2, sw1, r1], label: "CSNP t=4.0", color: "#1c7ed6", pdu: {proto: "IS-IS L2 CSNP", "Source ID": "0000.0000.0002.00"}}
      - {path: [r2, sw1, r3], label: "CSNP t=4.0", color: "#1c7ed6", pdu: {proto: "IS-IS L2 CSNP", "Source ID": "0000.0000.0002.00"}}
    tables: {"r1 ethernet-1/1.0, Level 2 CSNP counters": {set: [[received, "n + 2"]]}}
  - caption: r1 and r3 never send a CSNP of their own, so r1's sent counter stays at 0 however long you watch.
    ports: {r1:e1-1: {text: "CSNP sent 0", tone: info}, r3:eth1: {text: "CSNP sent 0", tone: info}}
  - caption: If a microburst on sw1 drops an LSP on its way to r1, the worst case is now one 5 s interval before the next CSNP shows r1 the gap, instead of 10 s.
    send: [{path: [r2, sw1, r1], label: "CSNP t=8.0", color: "#1c7ed6", pdu: {proto: "IS-IS L2 CSNP", "Source ID": "0000.0000.0002.00"}}]
```
<!-- /only -->
<!-- only: frr -->
Run `show isis summary` twice a few seconds apart: the RX `L2 CSNP` counter climbs with every CSNP from `r2`.
<!-- /only -->

<!-- only: frr -->
Here is the 5-second roll call after Task 1, with `r1`'s counters (example values from the output above):

```show
title: CSNPs every 4 s, from r2 only
text: After Task 1, r2's Level 2 CSNP interval is 5 s. FRR's jitter took 1 s off every interval in this lab.
simplifies: The counters show the trend, not exact values.
tables:
  "r1 show isis summary, L2 CSNP":
    columns: [counter, value]
    rows:
      - [TX (all links), "35"]
      - [RX (all links), "9"]
simulate:
  - caption: At t = 0 s r2 multicasts a CSNP; r1 and r3 both receive it.
    send:
      - {path: [r2, sw1, r1], label: "CSNP t=0", color: "#1c7ed6", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0002.00, Start LSP: 0000.0000.0000.00-00, End LSP: ffff.ffff.ffff.ff-ff}}
      - {path: [r2, sw1, r3], label: "CSNP t=0", color: "#1c7ed6", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0002.00, Start LSP: 0000.0000.0000.00-00, End LSP: ffff.ffff.ffff.ff-ff}}
    tables: {"r1 show isis summary, L2 CSNP": {set: [[RX (all links), "10"]]}}
  - caption: The next one comes 4.0 s later, not 5. The standard shortens every interval by a random amount up to 25% so DISs across a big network don't drift into step; FRR's 10% jitter on a 5 s timer took 1 s off each one here.
    send:
      - {path: [r2, sw1, r1], label: "CSNP t=4.0", color: "#1c7ed6", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0002.00, Start LSP: 0000.0000.0000.00-00, End LSP: ffff.ffff.ffff.ff-ff}}
      - {path: [r2, sw1, r3], label: "CSNP t=4.0", color: "#1c7ed6", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0002.00, Start LSP: 0000.0000.0000.00-00, End LSP: ffff.ffff.ffff.ff-ff}}
    tables: {"r1 show isis summary, L2 CSNP": {set: [[RX (all links), "11"]]}}
  - caption: r1 and r3 never send a CSNP onto the LAN. r1's TX counter still climbs, but only because r1 is DIS on the broadcast r1–r3 link (r1.93-00) and runs a roll call there, out of egress interface eth2. FRR counts per router, so both links land in one number.
    ports: {r1:eth1: {text: "LAN: no CSNP", tone: info}, r3:eth1: {text: "LAN: no CSNP", tone: info}}
    send: [{from: r1, to: r3, label: "CSNP on r1–r3", color: "#1c7ed6", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0001.93, Entries: every LSP in r1's LSDB}}]
    tables: {"r1 show isis summary, L2 CSNP": {set: [[TX (all links), "36"]]}}
  - caption: If a microburst on sw1 drops an LSP on its way to r1, the worst case is now one 5 s interval before the next CSNP shows r1 the gap, instead of 10 s.
    send: [{path: [r2, sw1, r1], label: "CSNP t=8.0", color: "#1c7ed6", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0002.00, Start LSP: 0000.0000.0000.00-00, End LSP: ffff.ffff.ffff.ff-ff}}]
```
<!-- /only -->

### What happened

<!-- only: srl -->
Changing `isis csnp-interval 5 level-2` on `r2` doubled how often the DIS runs its LAN roll call, while non-DIS routers (`r1` and `r3`) stayed silent (`sent 0`). That also exposes the built-in delay of broadcast mode: if a switch microburst drops one multicast LSP, the affected router won't even realize it missed anything until the DIS's next CSNP arrives.
<!-- /only -->
<!-- only: frr -->
Changing `isis csnp-interval 5 level-2` on `r2` doubled how often the DIS runs its LAN roll call, while the non-DIS routers sent no CSNPs on the LAN at all. That also exposes the built-in delay of broadcast mode: if a switch microburst drops one multicast LSP, the affected router won't even realize it missed anything until the DIS's next CSNP arrives.
<!-- /only -->

<!-- only: srl -->
Step through the roll call at its new pace, and what happens when one router missed an LSP:
<!-- /only -->
<!-- only: frr -->
Step through that recovery on `sw1`, with the 5 s interval from Task 1:
<!-- /only -->

<!-- only: srl -->
```show
title: Periodic L2 CSNPs sent exclusively by the DIS (r2)
text: After Task 1, Live mode animates r2's L2 CSNPs, about every 4 s (5 s less FRR's jitter), on r2–sw1 while r1 and r3 send none. Simulate steps through one roll call that finds a missed LSP and the PSNP that fixes it.
live: {link: "r2:eth1", filter: "isis", match: "CSNP", label: "L2 CSNP (DIS)", color: "#2b8a3e"}
simulate:
  - caption: "Only the DIS takes the roll call on a LAN. Every 5 seconds r2 sends a CSNP listing the header of every LSP it holds; sw1 delivers it to r1 and r3. They compare it with their own databases and send no CSNPs of their own."
    send:
      - {path: [r2, sw1, r1], label: "L2 CSNP (every 5 s)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 CSNP", "Source ID": "0000.0000.0002.00", Entries: "every LSP in r2's LSDB"}, tag: ["Source ID"]}
      - {path: [r2, sw1, r3], label: "L2 CSNP (every 5 s)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 CSNP", "Source ID": "0000.0000.0002.00", Entries: "every LSP in r2's LSDB"}, tag: ["Source ID"]}
  - caption: "Suppose a microburst on sw1 dropped r2's latest r2.00-00 on its way to r1. The CSNP lists a newer r2.00-00 than r1 holds, so r1 asks for it with a PSNP."
    send:
      - {path: [r1, sw1, r2], label: "L2 PSNP (if LSP missing)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0001.00", Requests: "r2.00-00"}, tag: [Requests]}
  - caption: "r2 sends the LSP again. On a LAN, LSPs aren't acknowledged one by one; the next CSNP, 5 seconds later, shows whether r1 is now in step. Before Task 1 the gap could last up to 10 seconds."
    send:
      - {path: [r2, sw1, r1], label: "L2 LSP (retransmit)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00"}, tag: ["LSP ID"]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Periodic L2 CSNPs sent exclusively by the DIS (r2)
text: After Task 1, Live mode animates r2's L2 CSNPs, about every 4 s (5 s less FRR's jitter), on r2–sw1 while r1 and r3 send zero CSNPs. Simulate shows a lost LSP being recovered through the next CSNP.
live: {link: "r2:eth1", filter: "isis", match: "CSNP", label: "L2 CSNP (DIS)", color: "#2b8a3e"}
simplifies: The lost LSP is r2's own, sequence numbers are examples, and the wait for the next CSNP is shortened.
tables:
  "r1's copy of r2.00-00":
    columns: [LSP, sequence]
    rows:
      - [r2.00-00, "0x00000004"]
simulate:
  - caption: r2 multicasts a new version of its LSP onto the LAN. r3 gets it, but a microburst on sw1 drops the copy for r1. On a LAN nobody acknowledges LSPs, so nobody notices.
    send:
      - {path: [r2, sw1, r3], label: "L2 LSP r2.00-00", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, Sequence: "0x00000005"}}
      - {path: [r2, sw1, r1], label: "L2 LSP r2.00-00", color: "#2b8a3e", drop: "microburst"}
  - caption: Within 5 s r2, the DIS, multicasts its periodic CSNP listing every LSP header it holds. r1 and r3 never send CSNPs on this LAN.
    send:
      - {path: [r2, sw1, r1], label: "L2 CSNP (every 5 s)", color: "#2b8a3e", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0002.00, Lists: "r2.00-00 seq 0x5, ..."}}
      - {path: [r2, sw1, r3], label: "L2 CSNP (every 5 s)", color: "#2b8a3e", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0002.00, Lists: "r2.00-00 seq 0x5, ..."}}
  - caption: r1 compares the list with its database. Its r2.00-00 is older, so it multicasts a PSNP asking for that one LSP. r3's copy matches, so r3 stays quiet.
    send:
      - {path: [r1, sw1, r2], label: "L2 PSNP (if LSP missing)", color: "#1c7ed6", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0001, Requests: r2.00-00}}
  - caption: r2 sends the LSP again. r1 installs it and reruns SPF, about 5 s late instead of up to 10 s before Task 1.
    send:
      - {path: [r2, sw1, r1], label: "L2 LSP (retransmit)", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r2.00-00, Sequence: "0x00000005"}}
    tables: {"r1's copy of r2.00-00": {set: [[r2.00-00, "0x00000005"]]}}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: FRR 10.4 JSON (JavaScript Object Notation) quirks on broadcast interfaces</summary>

When automating IS-IS checks on FRR 10.4, two JSON quirks are worth knowing: `show isis interface <if> json` spells the CSNP timer key as `"cnsp-interval"`, and `show isis neighbor json` on a multi-neighbor LAN emits only one neighbor per circuit. Use `show isis neighbor` (text) or `show isis interface <if> json` (`"active-neighbors"`) when inspecting multi-router LANs.

</details>

> **Think about it:** If you had set `isis csnp-interval 5 level-2` on `r3 eth1` instead of `r2 eth1`, would the CSNP rate on the LAN have changed today? When *would* `r3`'s setting kick in?

```quiz
question: "Suppose you had set the 5 s CSNP interval on r3's eth1 instead of r2's. What would the LAN see today?"
choices:
  - text: "No change: r3 isn't DIS, so it sends no CSNPs; its timer only matters if r3 becomes DIS"
    correct: true
    why: "Only the DIS runs the roll call. r3's setting waits unused until r3 wins an election, for example if r2 goes down."
  - text: "CSNPs every 5 s from r3 as well as every 10 s from r2"
    why: "Non-DIS routers send no CSNPs on a LAN at all, whatever their interval is set to."
  - text: "r2 would switch to 5 s to match r3"
    why: "CSNP intervals aren't negotiated or advertised. The DIS uses its own setting."
```

```quiz
question: "r1, a non-DIS router, receives r2's CSNP and finds an LSP listed that it doesn't have. What does r1 send?"
choices:
  - text: "A PSNP asking for that LSP, which r2 then multicasts onto the LAN"
    correct: true
    why: "The PSNP is the request. The DIS answers with a multicast, so every router that missed it is repaired at once."
  - text: "Its own CSNP, so r2 can see what r1 holds"
    why: "Non-DIS routers don't send CSNPs on a LAN. A PSNP naming the missing LSP is all that's needed."
  - text: "Nothing: it waits for the LSP's next refresh"
    why: "That could take many minutes. The CSNP exists so r1 can ask straight away."
```

```quiz
question: "What do you trade when you shorten the DIS's CSNP interval from 10 s to 5 s?"
choices:
  - text: "Twice as many CSNPs on the LAN, for half the worst-case wait to notice a lost LSP"
    correct: true
    why: "Loss on a LAN is only found at the next roll call, so a shorter interval finds it sooner, at the cost of more CSNP frames."
  - text: "Faster adjacency bring-up, for less stable adjacencies"
    why: "CSNPs don't affect adjacencies; Hellos do. The CSNP interval only changes how quickly the LSDBs are checked."
  - text: "Nothing: per-LSP PSNPs already catch every loss"
    why: "On a broadcast LAN nobody acknowledges individual LSPs, so the CSNP is the only safety net."
```

## Summary

- On a point-to-point link every LSP is acknowledged. On a LAN with ten routers that would add nine acknowledgments
  to every LSP, so a LAN does without them.
- Instead the DIS multicasts a CSNP, a list of every LSP it holds, every 10 seconds by default. Routers that are
  not the DIS send none on the LAN.
- Each router compares the list with its own database. If they match, nothing happens. If the DIS has something
  newer, the router asks for it with a PSNP. If the router has something newer, it floods it.
- Each CSNP names the range of LSPs it covers, so a missing entry is information too: the DIS doesn't have that
  LSP.
- Periodic timers are jittered, that is, shortened by a random amount, so routers don't all send at the same
  moment.
<!-- only: srl -->
- You set the interval to 5 seconds on r2, the DIS. FRR's jitter makes that one CSNP every 4 seconds, and r1
  counted CSNPs received but none sent on its LAN interface.
<!-- /only -->
<!-- only: frr -->
- You set the interval to 5 seconds on r2, the DIS. In the measured run it then sent a CSNP every 4 seconds,
  because FRR's jitter shortens the timer.
- FRR counts PDUs for the whole router, not per interface. So r1's count of CSNPs sent may not be zero: it can be
  the DIS on its cable to r3.
<!-- /only -->
- A shorter interval costs more control traffic and finds a lost LSP sooner: the longest wait falls from 10 seconds
  to 5.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Complete Sequence Numbers PDU (CSNP) | A list of every LSP the sender holds, with sequence number, lifetime and checksum | Concepts for this lab |
| Partial Sequence Numbers PDU (PSNP) | On a LAN, a request for the LSPs a router is missing; on a point-to-point link, a receipt | Concepts for this lab |
| CSNP interval | How often the DIS sends its CSNP, 10 seconds by default | Concepts for this lab |
| Periodic roll call | This lesson's name for the DIS's regular CSNP, against which every router checks its database | Concepts for this lab |
| LSP ID range | The start and end LSP IDs in a CSNP; anything missing between them is something the DIS lacks | Concepts for this lab |
| Jitter | A random shortening of a periodic timer, so that routers don't fall into step | Concepts for this lab |
| LSP Entries (TLV 9) | The part of a CSNP that holds the 16-byte entries, one for each LSP | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-broadcast-dis-dis-csnp-sync
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-broadcast-dis-dis-csnp-sync-frr
```
<!-- /only -->

Then continue with **Next lab ▶**.

## Security lens

- An attacker on the LAN who spoofs a CSNP listing fake higher sequence numbers can trick every router on the segment into flooding PSNP requests and re-syncing continuously.
- Conversely, a rogue DIS that omits real LSPs from its periodic CSNPs causes every other router on the LAN to repeatedly re-flood those LSPs every CSNP interval (amplification).
<!-- only: srl -->
- Notice it: `info from state network-instance default protocols isis instance core interface ethernet-1/1.0 level 2 statistics` on SR Linux shows `pdu PSNP` sent or `pdu LSP` sent climbing continuously on an otherwise stable network.
- Stop it: authenticate CSNPs and PSNPs with RFC 5304 domain-wide authentication (covered in `isis-operations-convergence`).
<!-- /only -->
<!-- only: frr -->
- Notice it: `show isis summary` shows the `L2 PSNP` or `L2 LSP` TX counters climbing continuously on an otherwise stable network.
- Stop it: authenticate CSNPs and PSNPs with RFC 5304 domain-wide authentication (covered in `isis-operations-convergence-frr`).
<!-- /only -->

## Further consideration

1. A switch port on a six-router broadcast LAN drops one multicast LSP during a microburst. Trace the exact CSNP, PSNP, and LSP frames that heal the database, and give the worst-case recovery delay in terms of `csnp-interval`.
2. Why does ISO/IEC 10589 §10.1 (RFC 1142) require jittering periodic CSNPs by up to 25%, and what problem would occur on a large backbone if every DIS synchronized its CSNP timer?

## Reference

- Packet capture of the FRR version of this lab (tcpdump on `r1` `eth1`, December 2026): `r2`'s L2 CSNP, PDU length 115, TLV 9 length 80, five entries, two CSNPs 9.0 s apart (Going deeper: how a CSNP describes a large database)
- [FRR 10.4 isisd source: `isis_constants.h`, `isis_misc.c`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_misc.c): `DEFAULT_CSNP_INTERVAL` 10, `CSNP_JITTER` 10 %, `isis_jitter()` only ever shortens the timer (Going deeper: how a CSNP describes a large database)
- [RFC 1142 §9.11, §10.1](https://www.rfc-editor.org/rfc/rfc1142.html) (the ISO/IEC 10589 text): §9.11, Level 2 CSNP fields; §10.1, Generating Jitter on Timers, `Jitter = 25` (Concepts, and Going deeper: how a CSNP describes a large database)
- [RFC 1142 §7.3.15 & §7.3.17](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.15): Periodic DIS CSNP transmission, jitter, and reliable flooding on broadcast LANs
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis csnp-interval` and `show isis interface`
<!-- only: srl -->
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): Per-interface L2 PDU statistics
<!-- /only -->
- [FRR isisd source, isis_constants.h and isis_pdu.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): `CSNP_JITTER 10`, and `send_l2_csnp()` re-arming the timer with `isis_jitter(csnp_interval, CSNP_JITTER)`
- Live capture from `isis-broadcast-dis-dis-csnp-sync-frr` (FRR 10.4.1, Dec 2026): L2 CSNP timestamps on `r2:eth1` after Task 1, and on a DIS interface left at 10 s
- Radia Perlman, Ross Callon and Michael Shand, ["Routing Architecture"](https://www.zx.net.nz/mirror/digital/DTJ/www.hpl.hp.com/hpjournal/dtj/vol5num1/vol5num1art5.pdf), Digital Technical Journal vol. 5 no. 1, 1993: CSNP ranges, and acting on one CSNP without waiting for the others (§9); on a LAN an LSP is multicast once without acknowledgments, and the designated router's periodic CSNP detects lost ones (§7; Introduction)
