# T1 and E1: digital trunks, framing and line coding

## Introduction

**What it is.** In the previous lesson, one analog voice call became a **64 kbit/s Digital Signal 0 (DS0)**: one
8-bit sample every 125 µs. Carriers rarely ran a single DS0 between two buildings. They bundled
dozens of DS0s onto one trunk, using **T1** (North America and Japan) or **E1** (Europe and most of
the rest of the world).

For more than forty years, T1 and E1 trunks were the workhorses. They linked Central Offices (COs,
the phone company's local switches), company Private Branch Exchanges (PBXs) and, later, **Voice
over Internet Protocol (VoIP)** gateways.

**Where it came from.** The first lesson, `pstn-reading-a-history-of-telephony`, placed T1 in the
chain of bottlenecks. T1 was built to put more
calls on cable pairs already in the ground, because city ducts were full. Part 1 ends with that story:
the 1961 trial under the streets of New Jersey.

**Where this lesson fits.** This is the fifth lesson of the telephone network (PSTN) module. It covers:

- every bit of a T1 and an E1 frame;
- how line coding keeps the receiver's clock alive;
- how trunks scale up to **Digital Signal 3 (DS3)** and the **Synchronous Optical Network
  (SONET)**.

The next lesson, `pstn-reading-isdn-bri-and-pri`, uses these trunks to carry digital channels, and
their own signaling channel, all the way to the customer.

## Before you start

This lesson assumes the previous one: G.711 samples, the 64 kbit/s DS0, the 125 µs frame, and why two
clocks that disagree cause slips. You should also know what a remainder in division is, because the
error checks here are remainders.

## Concepts for this lesson

These are the terms the lesson uses. Each section below explains them in more depth.

- **T1, or Digital Signal 1 (DS1):** the North American primary digital trunk. Each 125 µs frame
  carries 24 DS0 channels plus 1 framing bit: 193 bits × 8,000 frames/s = 1.544 Mbit/s.
- **D4 Superframe (SF) and Extended Superframe (ESF):** groups of 12 (D4) or 24 (ESF) T1 frames.
  Grouping lets the single framing bit carry more than one thing. In ESF it carries alignment, an
  error check (a 6-bit Cyclic Redundancy Check, CRC-6) and a management channel (the Facility Data
  Link, FDL).
- **Alternate Mark Inversion (AMI):** a line code. A `0` is 0 volts. Each `1` is a pulse, and the
  pulses take turns between positive (`+`) and negative (`−`).
- **B8ZS (Bipolar with 8-Zero Substitution) and HDB3 (High-Density Bipolar of order 3):** fixes for
  AMI. They replace long runs of zeros (8 on T1, 4 on E1) with a deliberate rule-breaking pattern of
  pulses. That way the receiver never loses its bit clock.
- **Robbed-Bit Signaling (RBS):** borrowing the last (8th) bit of every T1 voice channel in frames 6
  and 12 (and 18 and 24 in ESF). The borrowed bits carry on-hook and off-hook signaling.
- **E1:** the primary digital trunk of Europe and the International Telecommunication Union
  Telecommunication Standardization Sector (ITU-T). Each 125 µs frame carries 32 eight-bit
  timeslots: 256 bits × 8,000 frames/s = 2.048 Mbit/s. Timeslot 0 is for framing, Timeslot 16 for
  signaling, and 30 timeslots carry voice.
- **Channel bank:** hardware that converts 24 (or 30) analog Plain Old Telephone Service (POTS)
  lines to and from one digital T1 (or E1) trunk.

## The T1 (DS1) frame: 193 bits every 125 µs

Why is a T1 line **1.544 Mbit/s**, such an odd number? Count the bits in one 125 µs frame. The frame
is defined in **ITU-T Recommendation G.704** and **American National Standards Institute (ANSI)
T1.107**:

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
simplifies: Channels 3–23 are summarized; real T1s transmit on two twisted copper pairs (one pair transmit, one pair receive).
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

### 1961: the first T1, under the streets of New Jersey

T1 was built for a city problem. In New York, the Bell Laboratories Record wrote in 1961,
congestion below ground often made it hard to find room for more telephone conduits. Adding
cables meant digging up streets. The alternative was to make each existing cable pair carry more
calls.

In July 1961 the T1 system went on trial over customer lines between Newark and Passaic, New
Jersey. It took about 8,000 samples a second of each voice, coded them, and sent pulses down a
cable pair at about one and a half million a second, enough to interleave many voices on the
same wires. Every 6,000 feet or so, a repeater in a manhole or on a pole regenerated the pulses.
It was built for metropolitan routes of up to 25 miles.

The decision behind it: **put the new capacity into the terminals and repeaters, not the
ground**. A telephone company could install T1 terminals in the buildings at each end and
repeaters along the route, and the cable already in the duct carried many calls. Western Electric began
making T1 for the whole Bell System in 1962. The T1 frame this lesson counts, 193 bits 8,000 times a second, matches the
1961 article's rounded "one and a half million" pulses a second.

```show
title: "1961: more calls through the same duct"
text: Step through the Newark–Passaic trial, from a full duct to T1 terminals and manhole repeaters.
simplifies: Two repeaters stand for one every 6,000 feet or so along the route; the trial's channel count and cable details are left out.
stage:
  nodes:
    nwk: {at: [40, 120], kind: exchange, label: Newark}
    t1a: {at: [200, 120], kind: mux, label: T1 terminal}
    rep1: {at: [370, 120], icon: "M4 16h4V8h4v8h4V8h4", label: repeater (manhole)}
    rep2: {at: [540, 120], icon: "M4 16h4V8h4v8h4V8h4", label: repeater (pole)}
    t1b: {at: [710, 120], kind: mux, label: T1 terminal}
    pas: {at: [870, 120], kind: exchange, label: Passaic}
  links: [nwk-t1a, {t1a-rep1: cable pair}, rep1-rep2, rep2-t1b, t1b-pas]
start:
  ports: {t1a:rep1: {text: duct full, tone: bad}}
simulate:
  - caption: "The problem: under city streets the ducts are full, and adding cable means digging up the street."
  - caption: "July 1961: a T1 terminal samples each voice about 8,000 times a second, codes the samples and sends pulses down an existing pair, about 1.5 million a second."
    send:
      - {from: nwk, to: t1a, label: many calls, color: "#1c7ed6"}
      - {path: [t1a, rep1], label: "≈1.5 M pulses/s", color: "#1c7ed6", at: 0.5}
    ports: {t1a:rep1: {text: same pair, tone: info}}
  - caption: "About every 6,000 feet a repeater, in a manhole or on a pole, regenerates the pulses and sends them on clean."
    send:
      - {path: [rep1, rep2, t1b], label: regenerated, color: "#2b8a3e"}
  - caption: "The far terminal decodes the pulses back into voices. Many calls share wires that were already in the ground, and Western Electric began making T1 for the Bell System in 1962."
    send:
      - {from: t1b, to: pas, label: many calls, color: "#2b8a3e"}
    ports: {t1a:rep1: {text: no digging, tone: ok}}
```

## D4 Superframe and Extended Superframe

One framing bit per frame adds up to **8 kbit/s** of overhead. The F-bits could simply alternate
`1, 0, 1, 0`. Instead, T1 groups frames into a **superframe**, which the ITU-T calls a **multiframe**, so
that single F-bit can do several jobs:

- **D4 Superframe (SF):** groups **12 frames**. All 8 kbit/s of F-bits go to frame alignment, both
  for finding frames and for finding the signaling frames. D4 has **no** built-in error checking.
- **ESF (ANSI T1.403, ITU-T G.704):** groups **24 frames**. It splits the 8 kbit/s of F-bits into
  three sub-channels:
  - **2 kbit/s Frame Alignment Signal (FAS):** a repeating 6-bit pattern (`001011`) in frames 4, 8,
    12, 16, 20 and 24. The receiver uses it to lock onto frame 1.
  - **2 kbit/s CRC-6:** a 6-bit checksum over all 4,632 bits (24 × 193) of the previous
    superframe, counting its framing bits as 1s. Carriers can count line errors live, without
    taking the T1 out of service.
  - **4 kbit/s FDL:** a built-in maintenance channel. It carries performance reports and remote
    loopback commands.

G.704 pins each of these down (§2.1.3, Tables 1, 3 and 10):

- **D4** is its "Method 2", the 12-frame multiframe. The F-bits of the odd frames carry the frame
  alignment pattern `101010`. Those of the even frames carry `001110`, which marks frames 6 and 12 as
  the signaling frames.
- **ESF** is "Method 1". Its CRC-6 bits sit in the F-bit of frames 2, 6, 10, 14, 18 and 22.

To make the CRC-6, the sender treats the previous 4,632-bit multiframe as one long binary number,
multiplies it by x⁶ and divides it by the generator polynomial x⁶ + x + 1. The 6-bit remainder is the
check. The receiver repeats the division on what arrived and compares; in the absence of transmission
errors the two agree.

The FDL, ESF's data link, takes the F-bit of every odd frame. Idle, it repeats `01111110`. Commands are 16-bit
codewords, `11111111 0xxxxxx0`, for loopbacks and protection switching (Table 2). One is mandatory:
`11111111 00000000`, the remote alarm, which a later Part uses.

```show
title: "ESF 24-frame superframe: catching a line error live with CRC-6"
text: See how ESF shares the 8 kbit/s F-bit across alignment (FAS), error checking (CRC-6) and management (FDL).
simplifies: 24 consecutive 125 µs frames (3 ms total) are summarized into one ESF cycle.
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
  - caption: "Near T1 Channel Service Unit (CSU) transmits 24 frames (3 ms) and computes a 6-bit CRC across all 4,632 bits (counting the framing bits as 1s) and embeds it in the next superframe's F-bits."
    send:
      - {from: tx, to: rx, label: "24 frames + CRC-6", color: "#1c7ed6", pdu: {proto: T1 ESF, Frames: "24 (3 ms)", FAS: "001011", CRC-6: "computed"}}
  - caption: "Electrical noise flips a bit mid-span. Far T1 CSU recomputes CRC-6, sees a mismatch, logs a CRC error, and reports it back over the 4 kbit/s FDL without dropping active calls."
    send:
      - {from: rx, to: tx, label: "FDL: CRC error report", color: "#e8590c", pdu: {proto: ESF FDL, Rate: "4 kbit/s", Report: "1 CRC-6 error"}}
    ports: {rx:tx: {text: "CRC err +1", tone: warn}}
```

## Line coding: AMI, B8ZS and HDB3

A T1 copper span has no separate clock wire. **ITU-T Recommendation G.703**, which defines the
electrical side of these interfaces, gives the 1544 kbit/s interface one balanced twisted pair for
each direction of transmission (clause 7.1, Table 7-1). The receiver takes its bit timing from the
voltage changes on that pair, that is, from the `1` pulses.

T1 starts with AMI. A `0` is no pulse, and each `1` is a pulse whose polarity takes turns between
positive (`+`) and negative (`−`). G.703 asks for an isolated pulse between **2.4 V and 3.6 V** into
a 100 ohm test load (Table 7-1), so think of the pulses as roughly ±3 V. Because they alternate, the
average direct current (DC) voltage stays at zero.

Now, what if a channel sends a long string of
zeros (`00000000 00000000`)? There are no pulses on the wire, and the receiver's clock has nothing
to lock onto.

Plain AMI is still allowed on a T1, but only with rules about the data. G.703 permits AMI with **no
more than 15 consecutive zeros**, and at least N ones in every window of 8(N + 1) bit slots, for N
from 1 to 23 (Table 7-1). The other line code it lists for 1544 kbit/s is B8ZS. Its Note 1 says why
that matters: B8ZS gives *bit sequence independence*, which in turn allows unconstrained
*clear-channel* capability. Any byte, even `0x00`, can then cross the trunk.

- **B8ZS (1544 kbit/s; G.703 clause 7.1 and Annex A.2):** each block of **8 zeros in a row** is
  replaced by **`000VB0VB`**. `B` is a pulse that obeys the AMI rule. `V` is an AMI **violation**: a
  pulse with the same polarity as the pulse before it, which never happens in normal AMI. If the last
  pulse before the zeros was `+`, the eight slots go out as `0 0 0 + − 0 − +`. The receiver keeps
  its clock locked on those pulses, spots the pattern by its two violations, and puts back all 8
  zeros.
- **HDB3 (2048 kbit/s; G.703 clause 11.1 and Annex A.1):** E1 uses a stricter rule. Each block of
  **4 zeros** is replaced by **`000V`** or **`B00V`**. The choice is made so that the number of
  ordinary (B) pulses between consecutive V pulses is odd. Then successive V pulses alternate in
  polarity, so the violations add no DC component. The next Part works one through, pulse by pulse.

```show
title: "Why AMI fails on long zero runs and how B8ZS fixes it"
text: Watch an 8-zero byte break AMI clock recovery, then see B8ZS substitute 000VB0VB and restore the zeros.
simplifies: "Polarity signs (+/-) are represented as B (a pulse that obeys AMI) and V (an AMI violation), as in G.703 Annex A. G.703 also allows AMI on a T1 if the data never has more than 15 zeros in a row."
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
  - caption: "Plain AMI: sending an all-zero byte leaves the wire flat at 0 V. With too many zeros in a row, the receiver loses bit-clock synchronization."
    send:
      - {from: tx, to: rx, label: "00000000 (flat)", color: "#c92a2a", drop: "loss of clock sync"}
    ports: {rx:tx: {text: "sync lost", tone: bad}}
  - caption: "With B8ZS enabled on both ends, the transmitter replaces 8 consecutive zeros with 000VB0VB — injecting guaranteed pulses for clock recovery."
    send:
      - {from: tx, to: rx, label: "000VB0VB (B8ZS)", color: "#2b8a3e", pdu: {proto: B8ZS Line Code, Input: "00000000", Wire: "000VB0VB", Purpose: "Clock recovery"}}
    tables: {"wire encoding": {set: [[B8ZS, "00000000", "000VB0VB", "clock locked · 00000000"]]}}
    ports: {rx:tx: {text: "synced · 0x00", tone: ok}}
```

## HDB3 on an E1, pulse by pulse

**The problem.** Any E1 channel may send a run of zero bytes, and G.703 puts no rules on the data:
the 2048 kbit/s line code is simply HDB3 (clause 11.1). So HDB3 alone must keep pulses on the line.

**The interface.** G.703 lets an E1 use either one coaxial pair per direction, with a 75 ohm load
and a nominal pulse peak of 2.37 V, or one symmetrical (twisted) pair, with a 120 ohm load and a
3 V peak (Table 11-1). Either way the nominal pulse width is **244 ns**. One bit lasts 1 / 2,048,000
of a second, about 488 ns, so each pulse fills the first half of its bit slot and returns to zero.
The bit rate may be off by at most **50 parts per million** (ppm), or 102.4 bit/s (clause 11.1); a
T1 running free on its own clock must stay within 32 ppm (Table 7-1).

**The rule.** HDB3 is AMI with one exception (Annex A.1). Every block of 4 zeros is replaced by
`000V` or `B00V`. A **V** copies the polarity of the pulse just before it, which plain AMI never
does, so the receiver can spot it. A **B** is a normal pulse that obeys AMI. The transmitter picks
between the two forms so that an odd number of ordinary pulses separates each pair of V pulses. A
simple way to apply it: count the ordinary pulses sent since the last V. Odd count, send `000V`;
even count, send `B00V`.

**Worked through.** Take the bits `1 0000 0000 1 1 0000`, starting just after a `−` violation:

1. The first `1` goes out `+`, the opposite of the last pulse. Count: 1, odd.
2. Odd count, so the first four zeros become `000V`. V copies the `+`: `0 0 0 +`. Count resets.
3. Count 0, even, so the next four zeros become `B00V`. B obeys AMI and goes `−`; V copies it:
   `− 0 0 −`.
4. The two `1`s go out `+` then `−`. Count: 2, even, so the last zeros become `B00V`: `+ 0 0 +`.

The wire carries `+ 0 0 0 + − 0 0 − + − + 0 0 +`. No more than three zero slots ever pass in a row,
and the violations went `+`, `−`, `+`: they alternate, as the rule promises, so they add no DC.
The receiver sees each violation, removes it (and the B pulse before it, if any) and puts the four
zeros back.

```show
title: "HDB3 on an E1: four zeros never leave the line flat"
text: "Step through a short E1 bit string as an HDB3 transmitter codes it with G.703 Annex A.1's rule."
simplifies: "Fifteen bits stand for a 2.048 Mbit/s stream. The string starts just after a violation of polarity −, with no ordinary pulse since; real lines carry pulses before and after."
stage:
  nodes:
    tx: {at: [40, 120], kind: mux, label: "E1 transmitter"}
    rx: {at: [460, 120], kind: mux, label: "E1 receiver"}
  links:
    - {tx-rx: "120 ohm pair"}
tables:
  "HDB3 coding":
    columns: [data, "pulses since V", "sent on wire"]
    rows:
      - ["1", "1 (odd)", "+"]
simulate:
  - caption: "A data 1 goes out as +, the opposite of the last pulse (the earlier − violation). One ordinary pulse has gone out since that violation: an odd count."
    send:
      - {from: tx, to: rx, label: "1 → +", color: "#1c7ed6"}
  - caption: "Four zeros after an odd count: send 000V. The V copies the last pulse's polarity, so the four slots go out 0 0 0 +. This V is +, the opposite of the V before it."
    send:
      - {from: tx, to: rx, label: "0000 → 000+", color: "#e8590c", pdu: {proto: HDB3, input: "0000", rule: "odd count: 000V", wire: "0 0 0 +"}}
    tables: {"HDB3 coding": {set: [["0000 (first)", "1 (odd)", "000+ (000V)"]]}}
  - caption: "Four more zeros. No ordinary pulse since the last V, an even count, so send B00V: B obeys AMI and goes −, and V copies it. The slots go out − 0 0 −."
    send:
      - {from: tx, to: rx, label: "0000 → −00−", color: "#e8590c", pdu: {proto: HDB3, input: "0000", rule: "even count: B00V", wire: "− 0 0 −"}}
    tables: {"HDB3 coding": {set: [["0000 (second)", "0 (even)", "−00− (B00V)"]]}}
  - caption: "Two data 1s go out + then −. That is two ordinary pulses since the last V, an even count again, so the last four zeros become B00V: + 0 0 +."
    send:
      - {from: tx, to: rx, label: "1 1 0000 → +−+00+", color: "#e8590c"}
    tables: {"HDB3 coding": {set: [["1 1", "2 (even)", "+ −"], ["0000 (third)", "2 (even)", "+00+ (B00V)"]]}}
  - caption: "What you end with: + 0 0 0 + − 0 0 − + − + 0 0 +. Never more than three empty slots in a row, so the receiver's clock stays locked. It removes each V (and its B) and restores the zeros, and the V pulses went +, −, + so they add no DC."
    ports: {rx:tx: {text: "clock locked", tone: ok}}
```

## Robbed-bit signaling on T1

A T1 trunk carries 24 voice channels. How does the far switch know when a caller on Channel 7 goes
off-hook or hangs up? In the 1960s a T1 had no separate signaling channel. So Bell Labs invented
RBS. It is a form of **Channel-Associated Signaling (CAS)**: the signaling rides inside each
voice channel.

In frames 1–5, all 8 bits of each DS0 carry voice. In **frame 6**, the transmitter **steals (robs)
bit 8**, the least significant bit, of every channel. It puts signaling bit **A** there instead. In
**frame 12**, it steals bit 8 for signaling bit **B**. In the 24-frame ESF, frames 18 and 24 also
carry bits **C** and **D**.

```figure
type: header
title: One T1 DS0 byte in frame 6 or 12 (Robbed-Bit Signaling)
note: "Layout from ANSI T1.107 / ITU-T G.704. Frames 1–5 and 7–11 carry 8 voice bits; frames 6 and 12 rob bit 8."
width: 8
fields:
  - {name: Voice bits (1–7), short: "Voice (7b)", bits: 7, value: "1011010", about: "Upper 7 bits of the G.711 PCM sample"}
  - {name: Signaling bit (A/B), short: "A/B", bits: 1, value: 1, highlight: true, about: "Robbed 8th bit carrying hook/supervisory state in frames 6 and 12"}
```

G.704 counts what this buys (§3.1.3.2). In ESF, the A, B, C and D bits form four independent
333 bit/s signaling channels per voice channel; a D4 multiframe gives two 667 bit/s channels, A and
B. The voice pays for it. ITU-T G.733, the Recommendation for 1544 kbit/s channel banks, notes that
in a signaling frame only seven bits are left to code the voice, and it has the decoder shift its
output values slightly in those frames to keep the extra rounding error small (§5.3).

Losing the least significant bit of 1 in every 6 voice samples is hard to hear. **Digital data** is a
different story. On a robbed-bit T1 channel, the stolen 8th bit corrupts every 6th byte. That is
why older North American digital data lines often ran at **56 kbit/s** (7 usable bits × 8,000
frames/s) instead of **64 kbit/s**. Full 64 kbit/s came with **clear-channel** trunks: B8ZS line
coding plus separate signaling, as on an Integrated Services Digital Network (ISDN) Primary Rate
Interface (PRI).

```show
title: "Robbed-bit signaling stealing bit 8 in frames 6 and 12"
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
  - caption: "In Frame 6, Channel bank A steals bit 8 of Channel 1 to send signaling bit A = 1 (off-hook seizure). The missing least significant bit (LSB) is hard to hear."
    send:
      - {from: cb1, to: cb2, label: "Fr 6: 7b + A=1", color: "#e8590c", pdu: {proto: T1 RBS, Frame: "6", Bit8: "A=1 (off-hook)"}}
    tables: {"Channel 1 byte across frames": {set: [["Frame 6", "G.711 voice", "A bit (robbed)", "off-hook signal"]]}}
    ports: {cb2:cb1: {text: "Ch1 seized", tone: ok}}
  - caption: "In Frame 12, bit 8 is stolen again for signaling bit B. A and B together give the far end four combinations to signal the line's state."
    send:
      - {from: cb1, to: cb2, label: "Fr 12: 7b + B=1", color: "#2b8a3e", pdu: {proto: T1 RBS, Frame: "12", Bit8: "B=1"}}
    tables: {"Channel 1 byte across frames": {set: [["Frame 12", "G.711 voice", "B bit (robbed)", "supervision"]]}}
```

## The E1 frame: 32 timeslots, 2.048 Mbit/s, no bit robbing

European telecommunications administrations designed **E1** a few years after T1. It is
standardized in **ITU-T G.704**. They avoided both the awkward 193-bit frame and bit robbing.

An E1 frame contains **32 timeslots** of 8 bits each = **256 bits** every 125 µs:

$$256\text{ bits/frame} \times 8{,}000\text{ frames/second} = 2{,}048{,}000\text{ bit/s} = 2.048\text{ Mbit/s}$$

```figure
type: header
title: An ITU-T G.704 E1 frame (32 timeslots, 256 bits every 125 µs)
note: "Layout from ITU-T G.704 §2.3. Total 32 bytes per 125 µs frame (2.048 Mbit/s)."
fields:
  - {name: TS0 (Framing / CRC-4 / Alarms), short: TS0, bytes: 1, highlight: true, about: "Frame alignment signal, CRC-4 multiframe and remote alarm indication"}
  - {name: Timeslots 1–15 (Voice channels 1–15), short: "TS1–TS15 (15 ch)", bytes: 15, about: "15 clear 64 kbit/s DS0 voice/data channels"}
  - {name: TS16 (Signaling), short: TS16, bytes: 1, highlight: true, about: "Dedicated 64 kbit/s signaling channel (CAS multiframe or ISDN PRI D channel)"}
  - {name: Timeslots 17–31 (Voice channels 16–30), short: "TS17–TS31 (15 ch)", bytes: 15, about: "15 clear 64 kbit/s DS0 voice/data channels"}
```

**Timeslot 0** owns framing, and **Timeslot 16** owns signaling. So all **30 voice channels**
(TS1–TS15 and TS17–TS31) stay untouched, **clear 64 kbit/s** channels.

| Property | T1 (DS1) | E1 |
|---|---|---|
| **Total bit rate** | 1.544 Mbit/s | 2.048 Mbit/s |
| **Frame size (every 125 µs)** | 193 bits (1 F-bit + 24 × 8) | 256 bits (32 × 8) |
| **Voice channels** | 24 (or 23 plus a signaling channel on a PRI) | 30 (TS1–15, TS17–31) |
| **Framing** | 1-bit F-bit (D4 / ESF) | Dedicated TS0 (8 bits) |
| **Signaling** | Robbed-bit (CAS) or Ch 24 (PRI) | Dedicated TS16 (CAS or PRI) |
| **Line coding** | AMI / B8ZS | HDB3 |
| **Voice companding** | G.711 μ-law | G.711 A-law |

The companding row is written into the equipment Recommendations: G.733 makes 1544 kbit/s channel
banks use μ-law, and G.732 makes 2048 kbit/s ones use A-law (§1.1 of each).

```show
title: "Three timeslots of one E1 frame: framing, voice and signaling"
text: "A PBX and the CO share an E1. Step through what three of its 32 timeslots carry in one 125 µs frame, and compare a T1 voice byte."
simplifies: "Three timeslots stand in for all 32; the CRC-4 multiframe, the alarm bits and the CAS multiframe that shares TS16 among the channels are left out."
stage:
  nodes:
    pbx: {at: [40, 130], kind: pbx, label: "office PBX"}
    co: {at: [460, 130], kind: exchange, label: "CO"}
  links: [pbx-co]
simulate:
  - caption: "Timeslot 0 of every frame belongs to framing: the alignment pattern, the CRC-4 multiframe and the remote alarm. The receiver finds the frame start here."
    send:
      - {from: pbx, to: co, label: "TS0: framing", color: "#1971c2", pdu: {proto: E1 TS0, carries: "frame alignment, CRC-4, alarm", bits: "8"}}
  - caption: "Timeslot 1 carries one call's G.711 A-law byte, all 8 bits of it. On a T1, frames 6 and 12 steal bit 8 of every voice byte for robbed-bit signaling; on an E1 nothing is stolen."
    send:
      - {from: pbx, to: co, label: "TS1: voice, clear 64 kbit/s", color: "#2b8a3e", at: 0.2, pdu: {proto: E1 TS1, carries: "voice, G.711 A-law", bits: "8, none robbed"}}
  - caption: "Timeslot 16 carries the signaling: channel-associated (CAS) bits for the channels, or on an ISDN PRI the D channel's Q.931 messages."
    send:
      - {from: pbx, to: co, label: "TS16: signaling", color: "#e8590c", at: 0.4, pdu: {proto: E1 TS16, carries: "CAS or PRI D channel", rate: "64 kbit/s"}}
  - caption: "What you end with: 32 timeslots × 8 bits × 8,000 frames = 2.048 Mbit/s, of which 30 timeslots are clear voice channels. Framing and signaling each have a slot of their own."
    ports: {co:pbx: {text: "30 clear channels", tone: ok}}
```

## Inside Timeslot 0 and Timeslot 16: the E1 multiframes

**The problem.** Timeslot 0 (TS0) has 8 bits to mark the frame, check for errors and carry alarms.
Timeslot 16 (TS16) has 8 bits to carry the line state of 30 calls.

**The fix: frames that take turns.** G.704 splits TS0 between two kinds of frame (§2.3.2, Table 5A):

- **Frames with the frame alignment signal (FAS)**, every other frame. Bits 2 to 8 carry the fixed
  pattern `0011011`. The receiver hunts for it to find the frame boundary.
- **Frames without it.** Bit 2 is fixed at `1`, so these frames can never imitate the pattern. Bit 3
  is **A, the remote alarm indication**: 0 in undisturbed operation, 1 in an alarm condition. Bits 4
  to 8 (Sa4 to Sa8) are spare bits for data links and national use; one of them can carry
  synchronization status messages that say how good the sender's clock is (§2.3.4).

Bit 1 of every frame (Si) is reserved for international use. Its main job is **CRC-4** (§2.3.3).
Sixteen frames, numbered 0 to 15, form a **CRC-4 multiframe**, split into two sub-multiframes of 8
frames, 2,048 bits each. In the FAS frames, bit 1 carries the four check bits C1 to C4. In the other
frames, bit 1 carries the multiframe alignment pattern `001011` and two **E bits**.

The check works like ESF's CRC-6, with the generator x⁴ + x + 1 and the remainder sent in the next
sub-multiframe. When a sub-multiframe arrives damaged, the receiver flips one of its outgoing E
bits from 1 to 0, within one second (§2.3.3.4). So each end learns about the errors in *both*
directions.

**Timeslot 16 in channel-associated signaling** has a multiframe of its own, also 16 frames
(§5.1.3.2, Table 14), unrelated to the CRC-4 multiframe. TS16 of frame 0 starts with `0000`, the
multiframe alignment signal, plus a spare and an alarm bit.

TS16 of frames 1 to 15 each carry two
4-bit groups, **a, b, c and d**: frame 1 for telephone channels 1 and 16, frame 2 for channels 2 and
17, and so on to frame 15 for channels 15 and 30. Every channel gets four signaling channels of 500
bit/s, and a to d must not be `0000` for channels 1 to 15, so they never imitate the alignment
signal.

On an ISDN PRI, TS16 skips all this and carries one 64 kbit/s common signaling channel instead
(§5.1.3.1).

```show
title: "An E1's overhead: TS0 takes turns, TS16 shares out the signaling"
text: "A PBX and the CO run CRC-4 framing and channel-associated signaling. Step through what TS0 and TS16 carry across one 16-frame multiframe."
simplifies: "One check block and one signaling frame stand for the whole multiframe; the Sa bits, the spare bits and the TS16 alarm bit are left out. Values are G.704's (Tables 5A, 5B and 14)."
stage:
  nodes:
    pbx: {at: [40, 130], kind: pbx, label: "office PBX"}
    co: {at: [460, 130], kind: exchange, label: "CO"}
  links: [pbx-co]
tables:
  "TS0, bits 1 to 8":
    columns: [frame, bit 1, bits 2–8]
    rows:
      - ["with FAS", "C1–C4 (CRC-4)", "0011011"]
simulate:
  - caption: "Every other frame, TS0 bits 2 to 8 carry the alignment pattern 0011011. The CO locks onto it and knows where TS1 starts."
    send:
      - {from: pbx, to: co, label: "TS0: FAS 0011011", color: "#1971c2", pdu: {proto: E1 TS0, frame: "with FAS", bits 2–8: "0011011", bit 1: "C bit (CRC-4)"}}
  - caption: "In the frames between, bit 2 is fixed at 1, bit 3 is the remote alarm A (0: all well), and bit 1 spells the CRC-4 multiframe pattern 001011 over six frames."
    send:
      - {from: pbx, to: co, label: "TS0: no FAS, A = 0", color: "#1971c2", pdu: {proto: E1 TS0, frame: "without FAS", bit 2: "1", bit 3 (A): "0 no alarm", bit 1: "001011 or E bits"}}
    tables: {"TS0, bits 1 to 8": {set: [["without FAS", "001011, then E E", "1 A Sa4–Sa8"]]}}
  - caption: "The PBX divides each 2,048-bit sub-multiframe by x⁴ + x + 1 and sends the remainder as C1 to C4 in the next one. A noise burst damages one block; the CO's sum disagrees."
    send:
      - {from: pbx, to: co, label: "C1–C4 for block N", color: "#e8590c"}
    ports: {co:pbx: {text: "block N errored", tone: warn}}
  - caption: "The CO flips one of its outgoing E bits from 1 to 0, within a second. Now the PBX knows the line toward the CO is taking errors, without any test traffic."
    send:
      - {from: co, to: pbx, label: "E bit = 0", color: "#e8590c", pdu: {proto: E1 TS0, field: "E bit", value: "0 = one errored block"}}
  - caption: "Meanwhile TS16 does its own counting. Frame 0 carries the alignment signal 0000; frame 1 carries a, b, c, d for channel 1, then for channel 16."
    send:
      - {from: pbx, to: co, label: "TS16 fr 1: ch 1 + ch 16", color: "#2b8a3e", pdu: {proto: E1 TS16 CAS, frame 0: "0000 alignment", frame 1: "abcd ch 1, abcd ch 16"}}
  - caption: "What you end with: by frame 15, all 30 channels have sent their a, b, c, d bits once, 500 bit/s of signaling each, and TS0 has checked every bit of the multiframe."
    ports: {co:pbx: {text: "30 ch signaled", tone: ok}}
```

## When a trunk fails: loss of frame, AIS and the remote alarm

**The problem.** A trunk can fail in one direction only. If the pair from A to B breaks, B notices at
once, but A still receives a perfect signal from B and has no idea its calls are going silent.

**What the multiplex watches for.** G.732, the Recommendation for 2048 kbit/s channel banks, lists
the fault conditions (§4.1): power failure, loss of the incoming signal, **loss of frame
alignment**, an excessive error ratio measured on the frame alignment signal, and an alarm from the
remote end. A loss of frame alignment must be detected and reported, on average, within 3 ms
(§4.2.1).

**What it does.** Each fault leads to fixed actions (§4.2, Table 1):

- a **service alarm** to the switch, no later than 2 ms after the fault, so it stops using the
  channels; G.733 adds that brief, isolated losses of alignment should not take circuits out of
  service, but lasting ones should (§4.2.2);
- a **prompt maintenance alarm** for the staff at that end;
- an **alarm to the remote end**: on an E1, bit 3 of TS0 in the frames without the alignment signal
  changes from 0 to 1 (§4.2.3), the A bit of the last Part.

On a T1, G.733 gives three ways to send the remote alarm (§4.2.4): force bit 2 of every channel to 0,
change the S-bit of frame 12 to 1 in a D4 multiframe, or, in ESF, send the data-link codeword
`11111111 00000000`.

**AIS, the all-ones signal.** The **Alarm Indication Signal** is, in binary, a continuous stream of
1s (G.732, General Note 1). It tells the receiver that the signal failed somewhere *upstream*. So
when a multiplex detects AIS, G.732 tells it to hold back its own prompt maintenance alarm for loss
of frame and errors (§4.2.2): this span is fine, and the repair crew should look elsewhere.

```show
title: "A one-way break: the far end loses frame, the near end hears about it"
text: "The pair from multiplex A to multiplex B breaks, but B to A still works. Follow the alarms G.732 asks for."
simplifies: "Two E1 multiplexes and one fault; the switches behind them and the repair are reduced to captions. Times are G.732's limits (§4.2.1), not measured."
stage:
  nodes:
    a: {at: [60, 130], kind: mux, label: "E1 multiplex A"}
    b: {at: [480, 130], kind: mux, label: "E1 multiplex B"}
    sw: {at: [700, 130], kind: exchange, label: "B's switch"}
  links: [a-b, b-sw]
tables:
  "alarms":
    columns: [where, alarm, why]
    rows:
      - [A, none, "all well"]
simulate:
  - caption: "Normal running. Each multiplex finds the other's alignment pattern in TS0, and the A bit in each direction is 0."
    send:
      - {from: a, to: b, label: "TS0 A = 0", color: "#2b8a3e"}
      - {from: b, to: a, label: "TS0 A = 0", color: "#2b8a3e", at: 0.3}
  - caption: "The pair from A to B breaks. B's input goes dead and it loses frame alignment; G.732 asks for detection within 3 ms on average."
    send:
      - {from: a, to: b, label: "frames", color: "#c92a2a", drop: "pair broken"}
    tables: {"alarms": {set: [[B, "loss of frame", "input dead"]]}}
    ports: {b:a: {text: "loss of frame", tone: bad}}
  - caption: "Within 2 ms B sends a service alarm to its switch, which stops placing calls on the trunk, and raises a prompt maintenance alarm for the local staff."
    send:
      - {from: b, to: sw, label: "service alarm", color: "#c92a2a"}
  - caption: "B sets the A bit (TS0 bit 3) to 1 in its frames toward A. The direction B to A still works, so A receives it."
    send:
      - {from: b, to: a, label: "TS0 A = 1", color: "#e8590c", pdu: {proto: E1 TS0, frame: "without FAS", bit 3 (A): "1 = remote alarm"}}
    tables: {"alarms": {set: [[A, "remote alarm", "B cannot hear A"]]}}
  - caption: "What you end with: both ends know. B knows its input failed; A, whose input is perfect, knows its own transmit direction is broken. When the pair is repaired, the same timing rules apply to clearing the alarms."
    ports: {a:b: {text: "remote alarm", tone: warn}}
```

## Channel banks, DS3 and SONET in outline

How do analog phones reach a T1, and how do carriers bundle hundreds of T1s across a country?

- **Channel bank:** a rack-mounted device in a CO or a large office building. On one side it
  terminates 24 analog POTS lines, on Foreign Exchange Station (FXS) or Foreign Exchange Office
  (FXO) ports. It digitizes each line into a 64 kbit/s DS0. On the other side it sends out one
  1.544 Mbit/s T1 trunk.
- **DS3 (T3, 44.736 Mbit/s):** an **M13 multiplexer** bundles **28 T1 (DS1) lines**, or **672 voice
  channels**, onto one coaxial or fiber DS3 circuit. The European counterpart is **E3**, at
  34.368 Mbit/s, carrying 16 E1s.
- **SONET and SDH:** SONET in North America, and the **Synchronous Digital Hierarchy (SDH)**
  elsewhere, carry thousands of T1, E1 and DS3 circuits over fiber-optic rings. Their rates are
  named Optical Carrier (OC-n) in SONET and Synchronous Transport Module (STM-n) in SDH. For example,
  **OC-3 / STM-1** runs at 155.52 Mbit/s, **OC-12** at 622.08 Mbit/s and **OC-48** at 2.488 Gbit/s.

ITU-T **G.702** lists the rates of the older, *plesiochronous* hierarchies, whose tributaries each
run on their own clock:

- **built on T1:** 1544, 6312, then 32,064 or 44,736, then 97,728 kbit/s;
- **built on E1:** 2048, 8448, 34,368 and 139,264 kbit/s.

None is an exact multiple of the level below.

SDH, in **G.707**, fixed that. Its first level, STM-1, runs at
155,520 kbit/s, and every higher level is an exact multiple: STM-4 at 622,080, STM-16 at 2,488,320
and STM-64 at 9,953,280 kbit/s (§6.3, Table 6-2).

An STM-N frame is 9 rows of N × 270 byte columns (§7.3). For STM-1 that is 2,430 bytes × 8 bits × 8,000
frames a second, exactly 155.52 Mbit/s, on the DS0's 125 µs heartbeat. Old signals ride in
*virtual containers*: a T1 in a VC-11, an E1 in a VC-12, a DS3 or E3 in a VC-3, and 139,264 kbit/s in a VC-4 (§10.1).

Rings are how SDH survives a cut fiber. **G.841** sets the objective for a shared protection ring:
with less than 1,200 km of fiber, no extra traffic and no other switch requests in progress, the
switch around a single failed span must complete in **under 50 ms**; under other conditions it may
take longer (§7.2.2).

```show
title: "Scaling up: POTS to Channel Bank, T1, DS3 and SONET"
text: Trace 24 analog calls through a channel bank into a T1, multiplexed into a DS3 and carried across a SONET fiber ring.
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
  - caption: "The channel bank digitizes 24 analog POTS lines into 24 G.711 DS0s and multiplexes them into one 1.544 Mbit/s T1."
    send:
      - {from: pots, to: cb, label: "24 analog lines", color: "#e8590c"}
      - {from: cb, to: m13, label: "T1 (24 DS0)", color: "#1c7ed6", at: 0.4}
  - caption: "The M13 multiplexer bundles 28 T1s into a single 44.736 Mbit/s DS3 (672 voice channels) for transport onto the optical SONET backbone."
    send:
      - {from: m13, to: sonet, label: "DS3 (672 ch)", color: "#2b8a3e", pdu: {proto: North American PDH, Circuit: "DS3 (T3)", Rate: "44.736 Mbit/s", Channels: "672 DS0"}}
      - {from: sonet, to: co, label: "SONET optical", color: "#2b8a3e", at: 0.4}
    ports: {sonet:co: {text: "OC-3 / OC-48", tone: ok}}
  - caption: "A fiber in the ring is cut. Under G.841's conditions (under 1,200 km of fiber, no extra traffic, no other requests) the ring switches around a single failed span in under 50 ms, and the DS3 keeps flowing the other way round."
    ports: {sonet:co: {text: "switched < 50 ms", tone: warn}}
```

```quiz
question: "Why does a T1 carry 1.544 Mbit/s instead of 1.536 Mbit/s (24 × 64 kbit/s)?"
choices:
  - text: "Each 125 µs frame adds 1 framing bit (F-bit) to the 192 payload bits, adding 8 kbit/s of framing overhead"
    correct: true
    why: "(192 + 1) bits × 8,000 frames/second = 1,544,000 bit/s (1.544 Mbit/s)."
  - text: "Channel 24 runs at 72 kbit/s for signaling"
    why: "Every DS0 channel is 64 kbit/s; the extra 8 kbit/s comes from the single F-bit per 125 µs frame."
  - text: "B8ZS line coding adds 8 kbit/s of extra bits to the frame"
    why: "B8ZS replaces 8 zeros with 8 line symbols (`000VB0VB`) at the exact same bit rate; it adds zero bits."
```

```quiz
question: "Why did legacy North American digital data circuits running over robbed-bit T1 trunks offer 56 kbit/s per channel instead of 64 kbit/s?"
choices:
  - text: "Robbed-bit signaling steals the 8th bit of each channel in frames 6 and 12, leaving only 7 bits per sample (7 × 8 kHz = 56 kbit/s) guaranteed untouched"
    correct: true
    why: "Voice ignores a stolen least significant bit every 6th frame, but data cannot; reserving bit 8 keeps data intact at 56 kbit/s."
  - text: "G.711 μ-law only uses 7 bits per sample"
    why: "G.711 uses 8 bits per sample (64 kbit/s); it is robbed-bit signaling (and older AMI ones-density constraints) that reduced usable data to 56 kbit/s."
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
  - text: "B8ZS eliminates the need for network clock synchronization between switches"
    why: "B8ZS preserves bit-level clock recovery on the wire, but switches still need Stratum synchronization to prevent 125 µs frame slips."
```

```quiz
question: "An E1 transmitter has sent two ordinary pulses since its last violation, and now has four zeros to send. What does HDB3 put on the line?"
choices:
  - text: "B00V: a pulse that obeys AMI, two empty slots, then a violation of the same polarity as that pulse"
    correct: true
    why: "G.703 Annex A.1 picks 000V or B00V so that the number of B pulses between consecutive V pulses is odd. Two is even, so the B pulse is added to make it odd."
  - text: "000V, because four zeros are always replaced by 000V"
    why: "G.703 Annex A.1 uses 000V only when the count since the last V is already odd; here it is even."
  - text: "Four empty slots: HDB3 only replaces eight zeros"
    why: "Replacing eight zeros (000VB0VB) is B8ZS on 1544 kbit/s; HDB3 replaces every block of four zeros (G.703 Annex A)."
```

```quiz
question: "Multiplex A starts receiving the A bit set to 1 in TS0 from multiplex B. Its own input looks perfect. What does it conclude?"
choices:
  - text: "B is in alarm: most likely the direction from A to B has failed, so A's transmitted signal is not getting through"
    correct: true
    why: "G.732 §4.2.3: a multiplex signals an alarm to the remote end by changing bit 3 of TS0, in frames without the alignment signal, from 0 to 1."
  - text: "A's own receive pair has failed"
    why: "If A's input had failed, A would see loss of signal or loss of frame itself (G.732 §4.1); the remote alarm reports a fault seen at the far end."
  - text: "The CRC-4 check found one errored block"
    why: "A single errored sub-multiframe is reported in the E bits, not the A bit (G.704 §2.3.3.4)."
```

## Summary

- A T1 frame is 24 channels of 8 bits plus one framing bit: 193 bits, 8,000 times a second, or 1.544 Mbit/s.
- An E1 frame is 32 timeslots of 8 bits, 2.048 Mbit/s, with Timeslot 0 for framing, Timeslot 16 for signaling and 30 for voice.
- D4 spends its framing bits on alignment alone; ESF shares them between alignment, a CRC-6 error check and a data link.
- The receiver takes its bit clock from the pulses, so long runs of zeros are dangerous; B8ZS and HDB3 replace them with patterns that contain deliberate violations.
- Robbed-bit signaling borrows bit 8 of every channel in every sixth T1 frame, which is hard to hear in speech but corrupts data.
- An E1 needs no robbed bits, because framing, error checks, alarms and signaling take turns in Timeslots 0 and 16 across a multiframe.
- When one direction of a trunk fails, the end that loses the signal sends a remote alarm back, so both ends know.
- DS3, SONET and SDH bundle many T1s and E1s onto faster links; in SDH every higher rate is an exact multiple of STM-1.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Framing bit (F-bit) | the one extra bit per T1 frame that marks where channel 1 begins | The T1 (DS1) frame: 193 bits every 125 µs |
| Extended Superframe (ESF) | 24 T1 frames that share the framing bits between alignment, CRC-6 and the FDL | D4 Superframe and Extended Superframe |
| Alternate Mark Inversion (AMI) | a line code where each 1 is a pulse of the opposite polarity to the last | Line coding: AMI, B8ZS and HDB3 |
| Violation (V) | a pulse with the same polarity as the one before it, which plain AMI never sends | Line coding: AMI, B8ZS and HDB3 |
| B8ZS | the T1 code that replaces 8 zeros in a row with a pattern holding two violations | Line coding: AMI, B8ZS and HDB3 |
| HDB3 | the E1 code that replaces every 4 zeros with a pattern ending in a violation | HDB3 on an E1, pulse by pulse |
| Robbed-Bit Signaling (RBS) | signaling sent in bit 8 of each voice channel in the signaling frames | Robbed-bit signaling on T1 |
| Clear channel | a channel whose 64 kbit/s can carry any bits, untouched | Robbed-bit signaling on T1 |
| CRC-4 multiframe | 16 E1 frames whose first bits carry the CRC-4 check bits, the multiframe pattern and the E bits that report errors | Inside Timeslot 0 and Timeslot 16: the E1 multiframes |
| Remote alarm (A bit) | the bit that tells the far end that this end has a fault | When a trunk fails: loss of frame, AIS and the remote alarm |
| Alarm Indication Signal (AIS) | a continuous stream of 1s that says the fault is upstream | When a trunk fails: loss of frame, AIS and the remote alarm |
| Channel bank | equipment that turns 24 or 30 analog lines into one T1 or E1, and back | Channel banks, DS3 and SONET in outline |

## Check your understanding

1. Compare how T1 and E1 handle framing and signaling. Why does E1 never need robbed-bit signaling?

   <details class="deeper"><summary>Answer</summary>

   T1 only has 1 framing bit per 125 µs frame, so CAS T1s borrow bit 8 of every voice channel in
   frames 6 and 12 for signaling. E1 dedicates an entire 8-bit timeslot (TS0) to framing and
   another entire 8-bit timeslot (TS16) to signaling, leaving all 30 voice channels untouched.

   </details>

2. How does a B8ZS receiver tell the difference between a real `000VB0VB` substitution and normal data?

   <details class="deeper"><summary>Answer</summary>

   Normal AMI alternates pulse polarity (`+`, `−`, `+`, `−`). A `V` pulse deliberately repeats the
   previous polarity (a bipolar violation), which cannot occur in valid AMI data — signaling to the
   receiver to replace `000VB0VB` with `00000000`.

   </details>

3. How many DS0 voice channels fit inside one DS3 (T3) circuit?

   <details class="deeper"><summary>Answer</summary>

   28 T1s × 24 DS0s per T1 = 672 voice channels at 44.736 Mbit/s.

   </details>

## Where you'll see this

- `pstn-reading-isdn-bri-and-pri`: how ISDN Primary Rate Interface (PRI) replaces robbed-bit
  signaling on T1 (Channel 24) and CAS on E1 (Timeslot 16) with a clean 64 kbit/s Q.931 digital
  signaling channel.
- **In VoIP:** company **Public Switched Telephone Network (PSTN) voice gateways** still terminate
  T1 and E1 circuits on physical RJ-48C ports. They are configured with `framing esf` and
  `linecode b8zs` on T1, or `framing crc4` and `linecode hdb3` on E1. The gateway bridges these
  older Time-Division Multiplexing (TDM) trunks into the Session Initiation Protocol (SIP), covered
  in `voip-reading-pbx-trunks-and-numbering`.

## Reference

- [ITU-T Recommendation G.704 (10/98)](https://www.itu.int/rec/T-REC-G.704): Synchronous frame structures used at 1544, 6312, 2048, 8448 and 44 736 kbit/s hierarchical levels (T1 193-bit frame; §2.1.3 ESF FAS/CRC-6 x⁶+x+1/data link and Table 2 codewords; Table 10 D4 101010/001110; §3.1.3.2 A/B/C/D 333 and 667 bit/s; E1 Table 5A, §2.3.3 CRC-4 multiframe and E bits; §5.1.3.2 Table 14 TS16 CAS multiframe)
- [ITU-T Recommendation G.703 (04/2016)](https://www.itu.int/rec/T-REC-G.703): Physical/electrical characteristics of hierarchical digital interfaces. Clause 7.1, Table 7-1 (1544 kbit/s: AMI with at most 15 zeros and the ones-density window, or B8ZS; Note 1 bit sequence independence; 2.4–3.6 V into 100 ohms; one pair per direction; 32 ppm); clause 11 and Table 11-1 (2048 kbit/s: HDB3, 50 ppm, 75 ohm 2.37 V or 120 ohm 3 V, 244 ns); Annex A.1 (HDB3 `000V`/`B00V`, odd number of B pulses between V pulses) and A.2 (B8ZS `000VB0VB`)
- [ITU-T Recommendation G.702](https://www.itu.int/rec/T-REC-G.702): Digital hierarchy bit rates (1544/6312/32 064 or 44 736/97 728 and 2048/8448/34 368/139 264 kbit/s)
- [ITU-T Recommendation G.732](https://www.itu.int/rec/T-REC-G.732): Characteristics of primary PCM multiplex equipment operating at 2048 kbit/s (A-law; §4 fault conditions, 3 ms loss-of-frame detection, 2 ms service alarm, remote alarm in TS0 bit 3, AIS all 1s)
- [ITU-T Recommendation G.733](https://www.itu.int/rec/T-REC-G.733): Characteristics of primary PCM multiplex equipment operating at 1544 kbit/s (μ-law; §4.2.4 remote alarm options; §5.3 seven-bit coding in signaling frames)
- [ITU-T Recommendation G.841](https://www.itu.int/rec/T-REC-G.841): Types and characteristics of SDH network protection architectures (§7.2.2: switch completion under 50 ms for a single span failure on a ring under 1,200 km)
- [T-carrier (summary; the primary sources are ANSI T1.403 and T1.107)](https://en.wikipedia.org/wiki/T-carrier): ESF, robbed-bit signaling (A/B/C/D bits in frames 6, 12, 18, 24) and DS3 44.736 Mbit/s hierarchy
- [ITU-T Recommendation G.751](https://www.itu.int/rec/T-REC-G.751): digital multiplex equipment at the 34 368 kbit/s (E3) level
- [ITU-T Recommendation G.707 (01/2007)](https://www.itu.int/rec/T-REC-G.707): SDH bit rates (§6.3 Table 6-2: STM-1 155 520, STM-4 622 080, STM-16 2 488 320, STM-64 9 953 280 kbit/s), the STM-N frame of 9 rows by N × 270 columns (§7.3) and the mappings into VC-11, VC-12, VC-3 and VC-4 (§10.1)
- Bell Laboratories Record, ["Trial Begins On PCM Transmission System"](https://www.worldradiohistory.com/Archive-Bell-Laboratories-Record/60s/Bell-Laboratories-Record-1961-08.pdf), August 1961, p. 298: the Newark–Passaic trial, about 8,000 samples a second, regeneration about every 6,000 feet, about 1.5 million pulses a second, routes up to 25 miles, conduit congestion in New York, Western Electric manufacture from early 1962 (1961: the first T1, under the streets of New Jersey)
