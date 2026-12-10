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

Step through one LSP on `sw1`, first with point-to-point habits and then the way a LAN really does it:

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

**Periodic DIS CSNP roll call.** Instead, International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.3.17(b) uses a **periodic roll call** run strictly by the DIS. Whenever any router floods an LSP onto the LAN, nobody sends an immediate PSNP. Every **CSNP interval** (default `10 s`), **only the DIS** multicasts a Level 2 Complete Sequence Numbers PDU (CSNP) to `01:80:c2:00:00:15` listing the `(LSP ID, Sequence Number, Remaining Lifetime, Checksum)` summary of every LSP in its LSDB. Non-DIS routers (`r1` and `r3`) send **zero** CSNPs on the LAN.

When a non-DIS router receives the DIS's CSNP, it compares every entry against its own LSDB and takes one of three actions:
- **Exact match:** both routers hold the same sequence number — do nothing.
- **DIS has a newer LSP (or one the non-DIS missed):** the non-DIS sends a **PSNP** listing the missing LSP IDs, and the DIS multicasts the full LSP onto the LAN so any other router that missed it heals too.
- **Non-DIS holds a newer LSP than the DIS:** the non-DIS immediately multicasts its newer LSP onto the LAN so the DIS and all peers update.

Step through all three outcomes of one roll call:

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

**Timer jitter and what you see in `show` output.** International Organization for Standardization (ISO) standard ISO/IEC 10589 §10.1 (published as Request for Comments (RFC) 1142) asks every router to jitter each periodic timer that sends PDUs, shortening each interval by a random amount of up to **25%**, so that many DISs across a large network don't drift into lockstep and load the network and their Central Processing Units (CPUs) at the same moment. FRR jitters less: its CSNP timer uses `CSNP_JITTER` 10%, and in this lab the result was a fixed 1 s. Measured on `r2` after Task 1, every interval between L2 CSNPs was 4.00 s (19 in a row), all from `r2` (`source-id: 0000.0000.0002.00`); a DIS left at the default 10 s sent them every 9.00 s.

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
them, so a full database needs many TLVs and, once the entries no longer fit in one PDU, several CSNPs (a 1492-byte CSNP has room for six full TLVs: (1492 − 33) ÷ 242 = 6, so 90 entries). The first
starts at `0000.0000.0000.00-00`, the last ends at `ffff.ffff.ffff.ff-ff`, and the ranges in between
join up with no gaps.

The range matters because absence is information. If an LSP falls inside the range but isn't listed,
the DIS doesn't have it, so a router that does holds something newer and floods it onto the LAN.
That is how the roll call repairs gaps in both directions.

Here is one of `r2`'s roll calls, captured on `r1` before Task 1:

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

The capture also shows the interval is not exact. Two consecutive CSNPs left `r2` 9.0 s apart, not 10 s: FRR's `isis_jitter()` shortens each CSNP timer by a random amount up to 10 % (`CSNP_JITTER` in `isis_constants.h`), The standard asks for this on every periodic timer that sends PDUs, so that routers' timers don't become synchronised and send in bursts (RFC 1142 §10.1, which uses 25 %; FRR picks 10 % for CSNPs).

Requests are batched: a router that finds several stale entries sends one PSNP listing them all at
its next PSNP interval (FRR default 2 s), and the DIS then floods the requested LSPs to the LAN
multicast address, so every router that missed them catches up at once.

**Why a LAN sends each LSP once.** Inside each router, flooding is a per-interface "send this LSP"
flag (ISO/IEC 10589 §7.3.15). On a point-to-point link the flag stays set until a PSNP acknowledges
the LSP, so it is resent every 5 s. On a broadcast LAN the flag is cleared as soon as the LSP has
been multicast once. Reliability comes entirely from the DIS's next CSNP. So on a LAN the
worst case for a lost LSP is one CSNP interval plus one PSNP interval, about 12 s with FRR's
defaults (10 s + 2 s) and 7 s after this lab's change.

</details>

## Before you start

- `isis-reading-broadcast-dis`: periodic DIS CSNPs, jitter, and broadcast loss recovery.
- `isis-broadcast-dis-dis-election-preemption-frr`: pre-emptive DIS election and pseudonode LSP handover.

## Tuning the DIS CSNP interval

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-a1.html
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

Open **Capture** on `r2–sw1` with the **IS-IS** (Intermediate System to Intermediate System) preset for 15 seconds. Every `L2 CSNP` frame on the LAN comes from `r2` alone (`source-id: 0000.0000.0002.00`), every 4 s (FRR's jitter takes 1 s off the 5 s interval). 

FRR's counters in `show isis summary` are per router, not per interface, so `r1`'s transmit (TX) `L2 CSNP` counter is usually not zero: `r1` sends CSNPs on any broadcast link where it is DIS. That is often the broadcast `r1–r3` cable (pseudonode `r1.<cid>-00`, for example `r1.0f-00`), which `r1` wins when its Media Access Control (MAC) address there is higher than `r3`'s, and in some runs `r1` was also the LAN's DIS before the previous lab. Run `show isis summary` twice a few seconds apart: the receive (RX) `L2 CSNP` counter climbs with every CSNP from `r2`.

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

### What happened

Changing `isis csnp-interval 5 level-2` on `r2` doubled how often the DIS runs its LAN roll call, while the non-DIS routers sent no CSNPs on the LAN at all. That also exposes the built-in delay of broadcast mode: if a switch microburst drops one multicast LSP, the affected router won't even realize it missed anything until the DIS's next CSNP arrives.

Step through that recovery on `sw1`, with the 5 s interval from Task 1:

```show
title: Periodic L2 CSNPs sent exclusively by the DIS (r2)
text: After Task 1, Live mode animates r2's L2 CSNPs every ~5 s on r2–sw1 while r1 and r3 send zero CSNPs. Simulate shows a lost LSP being recovered through the next CSNP.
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

<details class="deeper"><summary>Going deeper: FRR 10.4 JSON (JavaScript Object Notation) quirks on broadcast interfaces</summary>

When automating Intermediate System to Intermediate System (IS-IS) checks on FRR 10.4, two JSON quirks are worth knowing: `show isis interface <if> json` spells the CSNP timer key as `"cnsp-interval"`, and `show isis neighbor json` on a multi-neighbor LAN emits only one neighbor per circuit. Use `show isis neighbor` (text) or `show isis interface <if> json` (`"active-neighbors"`) when inspecting multi-router LANs.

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
2. Why does ISO/IEC 10589 §10.1 (RFC 1142) require jittering periodic CSNPs by up to 25%, and what problem would occur on a large backbone if every DIS synchronized its CSNP timer?

## Reference
- Packet capture of the FRR version of this lab (tcpdump on `r1` `eth1`, December 2026): `r2`'s L2 CSNP, PDU length 115, TLV 9 length 80, five entries, two CSNPs 9.0 s apart (Going deeper: how a CSNP describes a large database)
- [FRR 10.4 isisd source: `isis_constants.h`, `isis_misc.c`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_misc.c): `DEFAULT_CSNP_INTERVAL` 10, `CSNP_JITTER` 10 %, `isis_jitter()` only ever shortens the timer (Going deeper: how a CSNP describes a large database)
- [RFC 1142 §9.11, §10.1](https://www.rfc-editor.org/rfc/rfc1142) (the ISO/IEC 10589 text): Level 2 CSNP fields; jitter on periodic timers (Going deeper: how a CSNP describes a large database)

- [RFC 1142 §7.3.15 & §7.3.17](https://www.rfc-editor.org/rfc/rfc1142#section-7.3.15): Periodic DIS CSNP transmission, jitter, and reliable flooding on broadcast LANs
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis csnp-interval` and `show isis interface`
- [RFC 1142 §10.1](https://www.rfc-editor.org/rfc/rfc1142) (ISO/IEC 10589): Generating Jitter on Timers, `Jitter = 25`
- [FRR isisd source, isis_constants.h and isis_pdu.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): `CSNP_JITTER 10`, and `send_l2_csnp()` re-arming the timer with `isis_jitter(csnp_interval, CSNP_JITTER)`
- Live capture from `isis-broadcast-dis-dis-csnp-sync-frr` (FRR 10.4.1, Dec 2026): L2 CSNP timestamps on `r2:eth1` after Task 1, and on a DIS interface left at 10 s
