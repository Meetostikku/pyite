# T1 and E1: digital trunks, framing and line coding

In the previous lesson you saw how one analogue voice call becomes a **64 kbit/s Digital Signal 0
(DS0)** — one 8-bit sample every 125 µs. Carriers rarely ran a single DS0 between two buildings.
Instead, they bundled dozens of DS0s onto a single trunk using **T1** (North America and Japan) or
**E1** (Europe and most of the rest of the world).

For more than forty years, T1 and E1 trunks were the workhorses linking Central Offices (COs),
corporate Private Branch Exchanges (PBXs) and later **Voice over Internet Protocol (VoIP)**
gateways. This lesson unpacks every bit of a T1 and E1 frame, how line coding keeps the receiver's
clock alive, and how trunks scale up to **Digital Signal 3 (DS3)** and **Synchronous Optical Network (SONET)**.

## Concepts for this lesson

- **T1 / Digital Signal 1 (DS1):** The North American primary digital trunk carrying 24 DS0 channels plus 1 framing bit per 125 µs frame (193 bits × 8,000 frames/s = 1.544 Mbit/s).
- **D4 (Superframe, SF) and Extended Superframe (ESF):** Multi-frame patterns grouping 12 (D4) or 24 (ESF) T1 frames so the single framing bit can carry alignment, error checks (CRC-6) and management data (Facility Data Link, FDL).
- **Alternate Mark Inversion (AMI):** A bipolar line code where `0` is 0 volts and consecutive `1` bits alternate between positive (`+`) and negative (`−`) pulses.
- **B8ZS (Bipolar with 8-Zero Substitution) and HDB3 (High-Density Bipolar of order 3):** Line-coding enhancements that replace long runs of zeros (8 zeros on T1, 4 zeros on E1) with intentional bipolar violation patterns so the receiver never loses bit-clock recovery.
- **Robbed-Bit Signalling (RBS):** Borrowing the least significant (8th) bit of every T1 voice channel in frames 6 and 12 (and 18 and 24 in ESF) to carry on-hook/off-hook supervisory signalling.
- **E1:** The European/International Telecommunication Union, Telecommunication Standardization Sector (ITU-T) primary digital trunk carrying 32 eight-bit timeslots per 125 µs frame (256 bits × 8,000 frames/s = 2.048 Mbit/s): Timeslot 0 for framing, Timeslot 16 for signalling, and 30 voice channels.
- **Channel bank:** Hardware that converts 24 (or 30) analogue Plain Old Telephone Service (POTS) lines to and from a single digital T1 (or E1) trunk.

## The T1 (DS1) frame: 193 bits every 125 µs

Why is a T1 line **1.544 Mbit/s** — such an unusual number? Count the bits in one 125 µs frame
(defined in **ITU-T Recommendation G.704** and **American National Standards Institute (ANSI) T1.107**):

- 24 voice channels (DS0s) × 8 bits each = **192 bits**
- Plus **1 framing bit (F-bit)** at the start of the frame so the receiver can find where Channel 1
  begins = **193 bits per frame**
- Sent **8,000 times per second** (every 125 µs):

$$193\text{ bits/frame} \times 8{,}000\text{ frames/second} = 1{,}544{,}000\text{ bit/s} = 1.544\text{ Mbit/s}$$

```mermaid
flowchart LR
  F["F-bit (1 bit)"] --- C1["Ch 1 (8 bits)"]
  C1 --- C2["Ch 2 (8 bits)"]
  C2 --- Dots["... Ch 3–23 ..."]
  Dots --- C24["Ch 24 (8 bits)"]
```

```show
title: "Filling a 193-bit T1 frame every 125 µs"
text: Watch a T1 multiplexer prepend 1 framing bit to 24 DS0 bytes and transmit 8,000 frames per second.
simplifies: Channels 3–23 are summarised; real T1s transmit on two twisted copper pairs (one pair transmit, one pair receive).
stage:
  nodes:
    ch: {at: [40, 120], kind: phone, label: "24 voice calls"}
    mux1: {at: [220, 120], kind: mux, label: "T1 Mux A"}
    mux2: {at: [440, 120], kind: mux, label: "T1 Mux B"}
    co: {at: [590, 120], kind: exchange, label: "Far CO"}
  links:
    - {ch-mux1: "24 x 64k"}
    - {mux1-mux2: "T1 1.544M"}
    - mux2-co
tables:
  "T1 frame budget (125 µs)":
    columns: [part, bits, "bit rate"]
    rows:
      - [F-bit, "1 bit", "8 kbit/s"]
      - ["Ch 1–24", "192 bits", "1.536 Mbit/s"]
      - [total, "193 bits", "1.544 Mbit/s"]
simulate:
  - caption: "Every 125 µs, Mux A collects one 8-bit G.711 sample from each of the 24 active voice channels (192 bits total)."
    send:
      - {from: ch, to: mux1, label: "24 x 8-bit DS0", color: "#1c7ed6"}
  - caption: "Mux A prepends 1 framing bit (F-bit) to mark the frame boundary and sends the 193-bit frame onto the T1 span."
    send:
      - {from: mux1, to: mux2, label: "193-bit DS1 frame", color: "#2b8a3e", pdu: {proto: T1 DS1 Frame, F-bit: "1 bit", Payload: "24 x 8 bits", Rate: "1.544 Mbit/s"}}
    ports: {mux1:mux2: {text: "1.544 Mbit/s", tone: ok}}
  - caption: "Mux B locks onto the repeating F-bit pattern, slices out the 24 bytes in order, and delivers them to the far Central Office."
    send:
      - {from: mux2, to: co, label: "24 DS0 channels", color: "#2b8a3e"}
```

## D4 Superframe and Extended Superframe (ESF)

One framing bit per frame gives **8 kbit/s** of overhead. Rather than just alternating `1, 0, 1, 0`,
T1 groups consecutive frames into a **superframe** so that single F-bit can do multiple jobs:

- **D4 (Superframe, SF):** Groups **12 frames**. All 8 kbit/s of F-bits are spent on terminal and
  signalling frame alignment; D4 has **no** built-in error checking.
- **Extended Superframe (ESF, ANSI T1.403 / ITU-T G.704):** Groups **24 frames** and divides the
  8 kbit/s of F-bits into three distinct sub-channels:
  - **2 kbit/s Frame Alignment Signal (FAS):** A repeating 6-bit pattern (`001011`) in frames 4, 8,
    12, 16, 20 and 24 so the receiver locks onto frame 1.
  - **2 kbit/s Cyclic Redundancy Check (CRC-6):** A 6-bit checksum across all 4,632 bits (24 × 193) of
    the previous 24-frame superframe, with its framing bits counted as 1s, letting carriers count line errors live without taking the T1
    out of service.
  - **4 kbit/s Facility Data Link (FDL):** An embedded maintenance channel carrying performance
    reports and remote loopback commands.

```show
title: "ESF 24-frame superframe: catching a line error live with CRC-6"
text: See how ESF shares the 8 kbit/s F-bit across alignment (FAS), error checking (CRC-6) and management (FDL).
simplifies: 24 consecutive 125 µs frames (3 ms total) are summarised into one ESF cycle.
stage:
  nodes:
    tx: {at: [40, 120], kind: mux, label: "Near T1 CSU"}
    rx: {at: [460, 120], kind: mux, label: "Far T1 CSU"}
  links:
    - {tx-rx: "T1 ESF"}
tables:
  "ESF 8 kbit/s F-bit split":
    columns: [channel, rate, purpose]
    rows:
      - [FAS, "2 kbit/s", "24-frame alignment"]
      - [CRC-6, "2 kbit/s", "live error detection"]
      - [FDL, "4 kbit/s", "OAM & loopbacks"]
simulate:
  - caption: "Near T1 Channel Service Unit (CSU) transmits 24 frames (3 ms) and computes a 6-bit CRC across all payload bits, embedding it in the next superframe's F-bits."
    send:
      - {from: tx, to: rx, label: "24 frames + CRC-6", color: "#1c7ed6", pdu: {proto: T1 ESF, Frames: "24 (3 ms)", FAS: "001011", CRC-6: "computed"}}
  - caption: "Electrical noise flips a bit mid-span. Far T1 CSU recomputes CRC-6, sees a mismatch, logs a CRC error, and reports it back over the 4 kbit/s FDL without dropping active calls."
    send:
      - {from: rx, to: tx, label: "FDL: CRC error report", color: "#e8590c", pdu: {proto: ESF FDL, Rate: "4 kbit/s", Report: "1 CRC-6 error"}}
    ports: {rx:tx: {text: "CRC err +1", tone: warn}}
```

## Line coding: AMI, B8ZS and HDB3

A T1 copper span does not carry a separate clock wire. The receiver extracts bit timing directly
from the voltage transitions (`1` pulses) on the data pair.

T1 starts with **Alternate Mark Inversion (AMI)**: a `0` is 0 volts, and each `1` alternates between
`+3 V` and `−3 V` (keeping the average Direct Current (DC) voltage at zero). What goes wrong if a channel sends a
long string of zeros (`00000000 00000000`)? With no voltage pulses on the wire, the receiver's clock
recovery drifts and loses sync!

- **B8ZS (T1, ITU-T G.703):** Whenever the transmitter sees **8 consecutive zeros**, it substitutes
  the fixed 8-symbol pattern **`000VB0VB`**, where `B` is a normal alternating bipolar pulse and `V`
  is an intentional **bipolar violation** (same polarity as the previous pulse). Because a real `V`
  never happens under normal AMI, the receiver spots `000VB0VB`, recovers clock from the pulses, and
  quietly restores all 8 zeros.
- **HDB3 (E1, ITU-T G.703):** European E1 uses an even stricter rule: any run of **4 consecutive
  zeros** is replaced with **`000V`** or **`B00V`** (chosen to keep DC balance at zero).

```show
title: "Why AMI fails on long zero runs and how B8ZS fixes it"
text: Watch an 8-zero byte break AMI clock recovery, then see B8ZS substitute 000VB0VB and restore the zeros.
simplifies: Polarity signs (+/-) are represented as B (normal alternating pulse) and V (intentional violation).
stage:
  nodes:
    tx: {at: [40, 120], kind: mux, label: "T1 Transmitter"}
    rx: {at: [460, 120], kind: mux, label: "T1 Receiver"}
  links:
    - {tx-rx: "copper span"}
tables:
  "wire encoding":
    columns: [mode, input, "sent on wire", "receiver result"]
    rows:
      - [AMI only, "00000000", "00000000 (flat)", "clock drift"]
simulate:
  - caption: "Plain AMI: sending an all-zero byte leaves the wire flat at 0 V. With too many zeros in a row, the receiver loses bit-clock synchronisation."
    send:
      - {from: tx, to: rx, label: "00000000 (flat)", color: "#c92a2a", drop: "loss of clock sync"}
    ports: {rx:tx: {text: "sync lost", tone: bad}}
  - caption: "With B8ZS enabled on both ends, the transmitter replaces 8 consecutive zeros with 000VB0VB — injecting guaranteed pulses for clock recovery."
    send:
      - {from: tx, to: rx, label: "000VB0VB (B8ZS)", color: "#2b8a3e", pdu: {proto: B8ZS Line Code, Input: "00000000", Wire: "000VB0VB", Purpose: "Clock recovery"}}
    tables: {"wire encoding": {set: [[B8ZS, "00000000", "000VB0VB", "clock locked · 00000000"]]}}
    ports: {rx:tx: {text: "synced · 0x00", tone: ok}}
```

## Robbed-bit signalling on T1

A T1 trunk carries 24 voice channels, but how does the far switch know when a caller on Channel 7
goes off-hook or hangs up? In the 1960s there was no separate signalling channel on a T1. So Bell
Labs invented **Robbed-Bit Signalling (RBS)** — also called **Channel-Associated Signalling (CAS)**.

In frames 1–5, all 8 bits of each DS0 carry voice. In **frame 6**, the transmitter **steals (robs)
bit 8** (the least significant bit) of every channel and puts signalling bit **A** there instead. In
**frame 12**, it steals bit 8 for signalling bit **B** (and in 24-frame ESF, frames 18 and 24 carry
bits **C** and **D**).

```figure
type: header
title: One T1 DS0 byte in frame 6 or 12 (Robbed-Bit Signalling)
note: "Layout from ANSI T1.107 / ITU-T G.704. Frames 1–5 and 7–11 carry 8 voice bits; frames 6 and 12 rob bit 8."
width: 8
fields:
  - {name: Voice bits (1–7), short: "Voice (7b)", bits: 7, value: "1011010", about: "Upper 7 bits of the G.711 PCM sample"}
  - {name: Signalling bit (A/B), short: "A/B", bits: 1, value: 1, highlight: true, about: "Robbed 8th bit carrying hook/supervisory state in frames 6 and 12"}
```

Losing the least significant bit of 1 out of every 6 voice samples is completely inaudible to human
ears. However, if you try to send **digital data** over a robbed-bit T1 channel, that stolen 8th bit
corrupts every 6th byte — which is why legacy North American digital data lines often ran at
**56 kbit/s** (7 usable bits × 8,000 frames/s) instead of **64 kbit/s** until **clear-channel**
(B8ZS + out-of-band Integrated Services Digital Network (ISDN) Primary Rate Interface (PRI)) trunks arrived!

```show
title: "Robbed-bit signalling stealing bit 8 in frames 6 and 12"
text: Watch normal 8-bit voice travel in frames 1–5, then see frame 6 borrow bit 8 to signal off-hook.
simplifies: One DS0 channel shown out of 24; ESF repeats the pattern in frames 18 (C) and 24 (D).
stage:
  nodes:
    cb1: {at: [40, 120], kind: mux, label: "Channel bank A"}
    cb2: {at: [460, 120], kind: mux, label: "Channel bank B"}
  links:
    - {cb1-cb2: "T1 (RBS)"}
tables:
  "Channel 1 byte across frames":
    columns: [frame, "bits 1–7", "bit 8", meaning]
    rows:
      - ["Frames 1–5", "G.711 voice", "voice bit 8", "full 8-bit PCM"]
simulate:
  - caption: "Frames 1 through 5 carry all 8 bits of G.711 voice in Channel 1."
    send:
      - {from: cb1, to: cb2, label: "Fr 1–5: 8b voice", color: "#1c7ed6", pdu: {proto: T1 DS0, Frame: "1–5", Bit8: "Voice LSB"}}
  - caption: "In Frame 6, Channel bank A steals bit 8 of Channel 1 to send signalling bit A = 1 (off-hook seizure). Human ears never notice the missing LSB."
    send:
      - {from: cb1, to: cb2, label: "Fr 6: 7b + A=1", color: "#e8590c", pdu: {proto: T1 RBS, Frame: "6", Bit8: "A=1 (off-hook)"}}
    tables: {"Channel 1 byte across frames": {set: [["Frame 6", "G.711 voice", "A bit (robbed)", "off-hook signal"]]}}
    ports: {cb2:cb1: {text: "Ch1 seized", tone: ok}}
  - caption: "In Frame 12, bit 8 is stolen again for signalling bit B. Together A and B encode idle, off-hook, wink and disconnect states."
    send:
      - {from: cb1, to: cb2, label: "Fr 12: 7b + B=1", color: "#2b8a3e", pdu: {proto: T1 RBS, Frame: "12", Bit8: "B=1"}}
    tables: {"Channel 1 byte across frames": {set: [["Frame 12", "G.711 voice", "B bit (robbed)", "supervision"]]}}
```

## The E1 frame: 32 timeslots, 2.048 Mbit/s, no bit robbing

When European telecommunications administrations designed **E1** (standardised in **ITU-T G.704**)
a few years after T1, they avoided both the awkward 193-bit frame and bit robbing.

An E1 frame contains **32 timeslots** of 8 bits each = **256 bits** every 125 µs:

$$256\text{ bits/frame} \times 8{,}000\text{ frames/second} = 2{,}048{,}000\text{ bit/s} = 2.048\text{ Mbit/s}$$

```figure
type: header
title: An ITU-T G.704 E1 frame (32 timeslots, 256 bits every 125 µs)
note: "Layout from ITU-T G.704 §2.3. Total 32 bytes per 125 µs frame (2.048 Mbit/s)."
fields:
  - {name: TS0 (Framing / CRC-4 / Alarms), short: TS0, bytes: 1, highlight: true, about: "Frame alignment signal, CRC-4 multiframe and remote alarm indication"}
  - {name: Timeslots 1–15 (Voice channels 1–15), short: "TS1–TS15 (15 ch)", bytes: 15, about: "15 clear 64 kbit/s DS0 voice/data channels"}
  - {name: TS16 (Signalling), short: TS16, bytes: 1, highlight: true, about: "Dedicated 64 kbit/s signalling channel (CAS multiframe or ISDN PRI D channel)"}
  - {name: Timeslots 17–31 (Voice channels 16–30), short: "TS17–TS31 (15 ch)", bytes: 15, about: "15 clear 64 kbit/s DS0 voice/data channels"}
```

Because **Timeslot 0** owns framing and **Timeslot 16** owns signalling, all **30 voice channels**
(TS1–TS15 and TS17–TS31) remain completely untouched **clear 64 kbit/s** channels.

| Property | T1 (DS1) | E1 |
|---|---|---|
| **Total bit rate** | 1.544 Mbit/s | 2.048 Mbit/s |
| **Frame size (every 125 µs)** | 193 bits (1 F-bit + 24 × 8) | 256 bits (32 × 8) |
| **Voice channels** | 24 (or 23B+D for PRI) | 30 (TS1–15, TS17–31) |
| **Framing** | 1-bit F-bit (D4 / ESF) | Dedicated TS0 (8 bits) |
| **Signalling** | Robbed-bit (CAS) or Ch 24 (PRI) | Dedicated TS16 (CAS or PRI) |
| **Line coding** | AMI / B8ZS | HDB3 |
| **Voice companding** | G.711 μ-law | G.711 A-law |

## Channel banks, DS3 and SONET in outline

How do analogue phones reach a T1, and how do carriers bundle hundreds of T1s across a country?

- **Channel bank:** A rack-mounted device sitting at a Central Office or large office building that
  terminates 24 analogue POTS lines (on Foreign Exchange Station (FXS) or Foreign Exchange Office (FXO) ports) on one side, digitises each into a 64 kbit/s DS0, and
  outputs a single 1.544 Mbit/s T1 trunk on the other.
- **DS3 (T3, 44.736 Mbit/s):** An **M13 multiplexer** bundles **28 T1 (DS1) lines** — **672 voice
  channels** — onto a single coaxial or fibre DS3 circuit (the European counterpart is **E3** at
  34.368 Mbit/s, carrying 16 E1s).
- **SONET / SDH:** **Synchronous Optical Networking (SONET)** in North America and **Synchronous
  Digital Hierarchy (SDH)** internationally carry thousands of T1/E1/DS3 circuits over fibre-optic
  rings (for example, **OC-3 / STM-1** at 155.52 Mbit/s, **OC-12** at 622.08 Mbit/s, and **OC-48**
  at 2.488 Gbit/s), with sub-50 ms ring protection when a fibre is cut.

```show
title: "Scaling up: POTS to Channel Bank, T1, DS3 and SONET"
text: Trace 24 analogue calls through a channel bank into a T1, multiplexed into a DS3 and carried across a SONET fibre ring.
simplifies: Only one channel bank and one T1 are drawn feeding the M13 mux; in reality 28 T1s feed one DS3.
stage:
  nodes:
    pots: {at: [40, 120], kind: phone, label: "24 POTS lines"}
    cb: {at: [170, 120], kind: mux, label: "Channel bank"}
    m13: {at: [310, 120], kind: mux, label: "M13 mux"}
    sonet: {at: [460, 120], kind: cloud, label: "SONET ring"}
    co: {at: [590, 120], kind: exchange, label: "Core switch"}
  links:
    - pots-cb
    - {cb-m13: "T1 1.544M"}
    - {m13-sonet: "DS3 44.7M"}
    - {sonet-co: "OC-3+"}
tables:
  "multiplexing hierarchy":
    columns: [level, rate, "voice channels"]
    rows:
      - [DS0, "64 kbit/s", "1"]
      - ["T1 (DS1)", "1.544 Mbit/s", "24"]
      - ["DS3 (T3)", "44.736 Mbit/s", "672 (28 T1s)"]
      - ["OC-3 / STM-1", "155.52 Mbit/s", "2,016"]
simulate:
  - caption: "The channel bank digitises 24 analogue POTS lines into 24 G.711 DS0s and multiplexes them into one 1.544 Mbit/s T1."
    send:
      - {from: pots, to: cb, label: "24 analogue lines", color: "#e8590c"}
      - {from: cb, to: m13, label: "T1 (24 DS0)", color: "#1c7ed6", at: 0.4}
  - caption: "The M13 multiplexer bundles 28 T1s into a single 44.736 Mbit/s DS3 (672 voice channels) for transport onto the optical SONET backbone."
    send:
      - {from: m13, to: sonet, label: "DS3 (672 ch)", color: "#2b8a3e", pdu: {proto: North American PDH, Circuit: "DS3 (T3)", Rate: "44.736 Mbit/s", Channels: "672 DS0"}}
      - {from: sonet, to: co, label: "SONET optical", color: "#2b8a3e", at: 0.4}
    ports: {sonet:co: {text: "OC-3 / OC-48", tone: ok}}
```

```quiz
question: "Why does a T1 carry 1.544 Mbit/s instead of 1.536 Mbit/s (24 × 64 kbit/s)?"
choices:
  - text: "Each 125 µs frame adds 1 framing bit (F-bit) to the 192 payload bits, adding 8 kbit/s of framing overhead"
    correct: true
    why: "(192 + 1) bits × 8,000 frames/second = 1,544,000 bit/s (1.544 Mbit/s)."
  - text: "Channel 24 runs at 72 kbit/s for signalling"
    why: "Every DS0 channel is 64 kbit/s; the extra 8 kbit/s comes from the single F-bit per 125 µs frame."
  - text: "B8ZS line coding adds 8 kbit/s of extra bits to the frame"
    why: "B8ZS replaces 8 zeros with 8 line symbols (`000VB0VB`) at the exact same bit rate; it adds zero bits."
```

```quiz
question: "Why did legacy North American digital data circuits running over robbed-bit T1 trunks offer 56 kbit/s per channel instead of 64 kbit/s?"
choices:
  - text: "Robbed-bit signalling steals the 8th bit of each channel in frames 6 and 12, leaving only 7 bits per sample (7 × 8 kHz = 56 kbit/s) guaranteed untouched"
    correct: true
    why: "Voice ignores a stolen least significant bit every 6th frame, but data cannot; reserving bit 8 keeps data intact at 56 kbit/s."
  - text: "G.711 μ-law only uses 7 bits per sample"
    why: "G.711 uses 8 bits per sample (64 kbit/s); it is robbed-bit signalling (and older AMI ones-density constraints) that reduced usable data to 56 kbit/s."
  - text: "Because T1 only samples at 7,000 Hz instead of 8,000 Hz"
    why: "T1 always frames at 8,000 Hz (125 µs)."
```

```quiz
question: "A carrier replaces a T1's D4 framing with ESF and AMI with B8ZS. What two operational improvements do they gain?"
choices:
  - text: "Live in-service error monitoring (CRC-6) and management (FDL) from ESF, plus clear-channel 64 kbit/s clock recovery on all-zero bytes from B8ZS"
    correct: true
    why: "ESF adds CRC-6 and FDL in the 8 kbit/s F-bit, while B8ZS replaces 8-zero runs with 000VB0VB so zeros never break clock recovery."
  - text: "T1 capacity increases from 24 channels to 30 channels"
    why: "ESF and B8ZS keep T1 at 24 channels (1.544 Mbit/s); 30 voice channels is E1 (2.048 Mbit/s)."
  - text: "B8ZS eliminates the need for network clock synchronisation between switches"
    why: "B8ZS preserves bit-level clock recovery on the wire, but switches still need Stratum synchronisation to prevent 125 µs frame slips."
```

## Check your understanding

1. Compare how T1 and E1 handle framing and signalling. Why does E1 never need robbed-bit signalling?

   <details class="deeper"><summary>Answer</summary>

   T1 only has 1 framing bit per 125 µs frame, so CAS T1s borrow bit 8 of every voice channel in
   frames 6 and 12 for signalling. E1 dedicates an entire 8-bit timeslot (TS0) to framing and
   another entire 8-bit timeslot (TS16) to signalling, leaving all 30 voice channels untouched.

   </details>

2. How does a B8ZS receiver tell the difference between a real `000VB0VB` substitution and normal data?

   <details class="deeper"><summary>Answer</summary>

   Normal AMI alternates pulse polarity (`+`, `−`, `+`, `−`). A `V` pulse deliberately repeats the
   previous polarity (a bipolar violation), which cannot occur in valid AMI data — signalling to the
   receiver to replace `000VB0VB` with `00000000`.

   </details>

3. How many DS0 voice channels fit inside one DS3 (T3) circuit?

   <details class="deeper"><summary>Answer</summary>

   28 T1s × 24 DS0s per T1 = 672 voice channels at 44.736 Mbit/s.

   </details>

## Where you'll see this

- `pstn-reading-isdn-bri-and-pri`: how ISDN Primary Rate Interface (PRI) replaces robbed-bit
  signalling on T1 (Channel 24) and CAS on E1 (Timeslot 16) with a clean 64 kbit/s Q.931 digital
  signalling channel.
- **In VoIP:** Enterprise **Public Switched Telephone Network (PSTN) voice gateways** still terminate T1/E1 circuits on physical RJ-48C
  ports (configured with `framing esf` and `linecode b8zs` on T1, or `framing crc4` and `linecode
  hdb3` on E1) to bridge legacy Time-Division Multiplexing (TDM) trunks into Session Initiation Protocol (SIP), covered in `voip-reading-pbx-trunks-and-numbering`.

## Reference

- [ITU-T Recommendation G.704](https://www.itu.int/rec/T-REC-G.704): Synchronous frame structures used at 1544, 6312, 2048, 8448 and 44 736 kbit/s hierarchical levels (T1 193-bit frame, ESF 24-frame FAS/CRC-6/FDL, E1 32-timeslot frame)
- [ITU-T Recommendation G.703](https://www.itu.int/rec/T-REC-G.703): Physical/electrical characteristics of hierarchical digital interfaces (AMI, B8ZS `000VB0VB` and HDB3 `000V`/`B00V` line codes)
- [ANSI T1.403 / T1.107 (open technical summaries)](https://en.wikipedia.org/wiki/T-carrier): ESF, robbed-bit signalling (A/B/C/D bits in frames 6, 12, 18, 24) and DS3 44.736 Mbit/s hierarchy
