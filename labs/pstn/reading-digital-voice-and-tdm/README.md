# Digital voice and TDM: sampling, G.711 and clocking

A **Voice over Internet Protocol (VoIP)** call using the **G.711** codec carries **64 kbit/s** of
voice. That number is no accident. It comes straight from a piece of arithmetic done for the
**Public Switched Telephone Network (PSTN)** in the 1960s.

This lesson covers four things:

- why phone carriers gave up analogue long-distance trunks;
- how a voice wave is sliced into 8-bit numbers, 8,000 times a second;
- how many calls share one digital wire through **Time-Division Multiplexing (TDM)**;
- why the whole phone network must tick to one shared clock.

## Concepts for this lesson

These are the terms the lesson uses. Each section below explains them in more depth.

- **Pulse Code Modulation (PCM):** turning a smooth voice wave into a stream of numbers. You filter
  the wave, measure it at fixed intervals (sampling), and round each measurement to a fixed scale
  (quantising).
- **Nyquist–Shannon sampling theorem:** to rebuild a signal without distortion, you must sample it
  more than twice as fast as its highest frequency. The distortion you get otherwise is called
  aliasing.
- **Companding (μ-law and A-law):** before rounding each sample to 8 bits, use fine steps for quiet
  sounds and coarse steps for loud ones. The receiver undoes it. Recommendation G.711 of the
  International Telecommunication Union Telecommunication Standardization Sector (ITU-T) defines
  both laws.
- **Digital Signal 0 (DS0):** one standard 64 kbit/s digital voice channel: 8,000 samples a second
  × 8 bits a sample.
- **TDM:** interleaving bytes from several DS0 channels into repeating 125 µs frames on one faster
  digital link.
- **Clock slip:** the sender's and receiver's clocks drift slightly apart. A small buffer at the
  receiver overflows or runs dry, so one whole 125 µs frame is dropped or repeated.

## From analogue speech to a digital trunk

Every voice call that enters a digital Central Office (CO), the phone company's local switch,
passes through the same four-stage pipeline:

```mermaid
flowchart LR
  A["Analogue voice"] --> B["Band-pass filter (300–3400 Hz)"]
  B --> C["8 kHz sampler (every 125 µs)"]
  C --> D["G.711 compander (8-bit DS0)"]
  D --> E["TDM mux (shared trunk)"]
```

## Why digitise? Noise does not accumulate

On an analogue long-distance trunk, electrical noise and distortion creep onto the wire along every
kilometre. An analogue **amplifier** boosts the weakened voice, and it boosts all the noise along
with it. After ten hops across a country, the hiss and hum add up and become severe.

Digital transmission breaks that cycle. A digital **regenerative repeater** does not amplify the
incoming wave. It only asks *"was this pulse a `1` or a `0`?"*, then sends a brand-new, clean pulse
down the next hop. As long as the noise stays below the point where a `1` could be mistaken for a
`0`, a call across ten repeaters sounds the same as a call across one street.

```show
title: "Analogue amplifiers vs digital regenerative repeaters"
text: Compare noise building up across analogue hops with clean regeneration across digital hops.
simplifies: Two repeater hops shown; real long-distance copper and fibre spans used dozens of repeaters.
stage:
  nodes:
    a1: {at: [40, 60], kind: exchange, label: "Analogue TX"}
    amp1: {at: [220, 60], icon: "M5 5l14 7-14 7V5z", label: "Amp 1"}
    amp2: {at: [390, 60], icon: "M5 5l14 7-14 7V5z", label: "Amp 2"}
    a2: {at: [550, 60], kind: exchange, label: "Analogue RX"}
    d1: {at: [40, 200], kind: exchange, label: "Digital TX"}
    reg1: {at: [220, 200], icon: "M4 16h4V8h4v8h4V8h4", label: "Regen 1"}
    reg2: {at: [390, 200], icon: "M4 16h4V8h4v8h4V8h4", label: "Regen 2"}
    d2: {at: [550, 200], kind: exchange, label: "Digital RX"}
  links:
    - a1-amp1
    - amp1-amp2
    - amp2-a2
    - d1-reg1
    - reg1-reg2
    - reg2-d2
tables:
  "signal quality at receiver":
    columns: [path, "after hop 1", "after hop 2", "at receiver"]
    rows:
      - [analogue, "voice + noise", "voice + 2x noise", "hissy voice"]
      - [digital, "clean 1/0", "clean 1/0", "identical bits"]
simulate:
  - caption: "Analogue trunk: noise enters the cable before Amp 1. Amp 1 boosts both the voice and the noise, and Amp 2 boosts it again."
    send:
      - {from: a1, to: amp1, label: "voice + hiss", color: "#e8590c"}
      - {from: amp1, to: amp2, label: "louder hiss", color: "#c92a2a", at: 0.4}
      - {from: amp2, to: a2, label: "heavy noise", color: "#c92a2a", at: 0.8}
    ports: {a2:amp2: {text: "noisy", tone: bad}}
  - caption: "Digital trunk: noise slightly distorts the pulses on each cable, but Regen 1 and Regen 2 detect the bits and transmit fresh, clean 1s and 0s."
    send:
      - {from: d1, to: reg1, label: "noisy 1011", color: "#1c7ed6"}
      - {from: reg1, to: reg2, label: "clean 1011", color: "#2b8a3e", at: 0.4}
      - {from: reg2, to: d2, label: "clean 1011", color: "#2b8a3e", at: 0.8}
    ports: {d2:reg2: {text: "exact bits", tone: ok}}
```

## Nyquist and the 8 kHz sampling rate

Human speech has energy above 3,400 Hz. But almost all of what makes it understandable sits between
**300 Hz and 3,400 Hz**. So before sampling, the CO passes the signal through a band-pass filter that
cuts off frequencies above 3,400 Hz. A filter cannot cut off like a cliff; it fades out gradually.
The channel leaves room for that fade, a **guard band**, up to **4,000 Hz**.

The **Nyquist–Shannon sampling theorem** says: to capture a signal accurately, sample it **more than
twice** as fast as its highest frequency. The phone network takes twice the 4,000 Hz channel edge.
That is comfortably more than twice the 3,400 Hz top of the speech the filter lets through:

$$2 \times 4{,}000\text{ Hz} = 8{,}000\text{ samples per second (8 kHz)}$$

Taking 8,000 snapshots every second sets the heartbeat of the whole digital PSTN:

$$\frac{1\text{ second}}{8{,}000\text{ samples}} = 125\text{ microseconds (125 }\mu\text{s) per sample}$$

What if a 5,000 Hz tone sneaks past a broken filter into an 8 kHz sampler? The sampler cannot
represent anything above 4 kHz. So the tone folds back into the voice band ("aliases") as a phantom
3,000 Hz tone that corrupts the speech. That is why the filter before the sampler, the
**anti-aliasing filter**, is mandatory.

```show
title: "8 kHz sampling every 125 µs — and why the 3.4 kHz filter matters"
text: Watch normal voice pass the band-pass filter into 8 kHz PCM samples, then see an unfiltered 5 kHz tone alias.
simplifies: One sample interval (125 µs) shown per step; real speech produces 8,000 samples every second.
stage:
  nodes:
    mic: {at: [40, 120], kind: phone, label: "analogue voice"}
    flt: {at: [210, 120], icon: "M4 16h6l4-8h6", label: "300–3400 Hz filter"}
    adc: {at: [380, 120], icon: "M4 18h16M7 18v-5M11 18V8M15 18v-8M19 18v-3", label: "8 kHz sampler"}
    ds0: {at: [550, 120], kind: mux, label: "DS0 stream"}
  links:
    - mic-flt
    - flt-adc
    - adc-ds0
tables:
  "sampler output":
    columns: [input, "after filter", "8 kHz samples"]
    rows:
      - ["1000 Hz speech", "passes cleanly", "accurate 1000 Hz"]
simulate:
  - caption: "Normal speech (300–3400 Hz) passes through the band-pass filter and is sampled every 125 µs (8,000 times/sec)."
    send:
      - {from: mic, to: flt, label: "1000 Hz wave", color: "#1c7ed6"}
      - {from: flt, to: adc, label: "band-limited", color: "#2b8a3e", at: 0.4}
      - {from: adc, to: ds0, label: "8-bit byte / 125 µs", color: "#2b8a3e", at: 0.8, pdu: {proto: PCM sample, Rate: "8000 Hz", Period: "125 µs", Size: "8 bits"}}
    ports: {adc:ds0: {text: "64 kbit/s", tone: ok}}
  - caption: "Failure case without a filter: a 5000 Hz tone exceeds half the 8 kHz sampling rate (4000 Hz Nyquist limit) and aliases down to a false 3000 Hz tone."
    send:
      - {from: mic, to: flt, label: "5000 Hz tone", color: "#c92a2a", drop: "blocked by filter"}
    tables: {"sampler output": {set: [["5000 Hz (filtered)", "attenuated", "no aliasing"], ["5000 Hz (unfiltered)", "passes", "false 3000 Hz alias"]]}}
```

## 8-bit companding: ITU-T G.711 (μ-law and A-law)

You have 8,000 samples per second. How many bits should each sample use?

The simple answer is **uniform (linear) quantisation**: equal-sized voltage steps from the quietest
whisper to the loudest shout. With 8 bits you get only 256 levels. Quiet speech then sounds awful. A
whisper spans only a few coarse steps and drowns in rounding hiss (quantisation noise). Clean phone
quality with uniform steps needs **13 to 14 bits** per sample, or 104–112 kbit/s.

**ITU-T Recommendation G.711** solved this with **logarithmic companding**: *comp*ressing at the
sender and *exp*anding at the receiver. Our ears hear loudness on a logarithmic scale. So G.711 uses
**tiny, fine steps** near zero, for quiet speech, and **wide, coarse steps** for loud speech. That
fits 13–14 bits of linear range into one **8-bit codeword**:

```figure
type: header
title: ITU-T G.711 8-bit companded PCM codeword
note: "Layout from ITU-T Recommendation G.711. Transmitted 8,000 times per second (64 kbit/s)."
width: 8
fields:
  - {name: Sign, short: S, bits: 1, value: 1, about: "Polarity of the voltage sample (positive or negative)"}
  - {name: Segment, short: CCC, bits: 3, value: 3, highlight: true, about: "Selects 1 of 8 logarithmic chord segments (small to large amplitude)"}
  - {name: Step, short: XXXX, bits: 4, value: 10, about: "Selects 1 of 16 linear quantisation steps inside that segment"}
```

Two nearly identical companding curves standardised in G.711 split the world:

| Standard | Where used | Linear input precision | Compression parameter |
|---|---|---|---|
| **μ-law** (G.711u; PCM mu-law, PCMU) | North America, Japan | 14-bit linear | $\mu = 255$ |
| **A-law** (G.711a; PCM A-law, PCMA) | Europe, most of the rest of the world | 13-bit linear | $A = 87.6$ |

Say a call crosses from a μ-law country (the United States) to an A-law country (the United
Kingdom). An international gateway converts each 8-bit byte with a 256-entry lookup table. G.711
says the μ-law side is responsible for converting to and from A-law on international links.

```show
title: "G.711 companding and international μ-law to A-law conversion"
text: Watch a quiet sample get fine resolution, then see a US-to-UK call convert between μ-law and A-law.
simplifies: Lookup-table conversion happens byte by byte every 125 µs without buffering whole packets.
stage:
  nodes:
    us: {at: [40, 120], kind: phone, label: "US caller"}
    co_us: {at: [190, 120], kind: exchange, label: "US CO (μ-law)"}
    gw: {at: [350, 120], kind: gateway, label: "Intl gateway"}
    co_uk: {at: [510, 120], kind: exchange, label: "UK CO (A-law)"}
  links:
    - us-co_us
    - {co_us-gw: "G.711 μ-law"}
    - {gw-co_uk: "G.711 A-law"}
tables:
  "byte on the wire":
    columns: [segment, encoding, rate]
    rows:
      - ["US CO -> Gateway", "G.711 μ-law (8-bit)", "64 kbit/s"]
      - ["Gateway -> UK CO", "G.711 A-law (8-bit)", "64 kbit/s"]
simulate:
  - caption: "The US Central Office encodes Alice's speech using G.711 μ-law: 1 sign bit, 3 segment bits, 4 step bits — 8,000 bytes/second (64 kbit/s)."
    send:
      - {from: us, to: co_us, label: "analogue voice", color: "#e8590c"}
      - {from: co_us, to: gw, label: "μ-law byte", color: "#1c7ed6", at: 0.4, pdu: {proto: G.711 μ-law, Sign: "1", Segment: "011", Step: "1010"}}
  - caption: "The international gateway translates each μ-law byte to the matching A-law byte via a 256-byte lookup table before sending it to the UK."
    send:
      - {from: gw, to: co_uk, label: "A-law byte", color: "#2b8a3e", pdu: {proto: G.711 A-law, Converted: "μ-law -> A-law", Rate: "64 kbit/s"}}
    ports: {gw:co_uk: {text: "A-law 64k", tone: ok}}
```

## The 64 kbit/s DS0 and time-division multiplexing

Multiply the sampling rate by the codeword size, and you get the building block of the digital
PSTN, the **DS0**:

$$8{,}000\text{ samples/second} \times 8\text{ bits/sample} = 64{,}000\text{ bit/s} = 64\text{ kbit/s}$$

A separate digital wire for each 64 kbit/s DS0 would waste cable. Instead, TDM packs many DS0
channels onto one faster trunk. Each call gets a fixed 8-bit **timeslot** inside a **125 µs frame**
that repeats over and over:

- Every **125 µs**, the multiplexer takes **1 byte** from Call 1 (Timeslot 1), **1 byte** from
  Call 2 (Timeslot 2), **1 byte** from Call 3 (Timeslot 3), and so on — up to 24 channels on a T1
  or 32 timeslots on an E1 — plus framing bits so the far end knows where Timeslot 1 starts.
- Because the entire frame repeats every 125 µs, **every** timeslot delivers 8,000 bytes per second
  = 64 kbit/s, with zero packet headers and zero contention.

```show
title: "Time-Division Multiplexing: packing calls into 125 µs frames"
text: Watch three independent 64 kbit/s calls share one digital trunk in repeating 125 µs TDM frames.
simplifies: 3 channels shown instead of 24 (T1) or 32 (E1); framing bits are covered in the T1 and E1 lesson.
stage:
  nodes:
    c1: {at: [40, 40], kind: phone, label: "Call 1 (TS1)"}
    c2: {at: [40, 120], kind: phone, label: "Call 2 (TS2)"}
    c3: {at: [40, 200], kind: phone, label: "Call 3 (TS3)"}
    mux1: {at: [220, 120], kind: mux, label: "TDM Mux A"}
    mux2: {at: [420, 120], kind: mux, label: "TDM Mux B"}
    d1: {at: [580, 120], kind: exchange, label: "Far CO"}
  links:
    - c1-mux1
    - c2-mux1
    - c3-mux1
    - {mux1-mux2: "TDM trunk"}
    - mux2-d1
tables:
  "current 125 µs TDM frame":
    columns: [timeslot, owner, byte]
    rows:
      - [TS1, Call 1, "1 byte (8 bits)"]
      - [TS2, Call 2, "1 byte (8 bits)"]
      - [TS3, Call 3, "1 byte (8 bits)"]
simulate:
  - caption: "During frame 1 (0–125 µs), Mux A takes one 8-bit sample from Call 1, one from Call 2, and one from Call 3."
    send:
      - {from: c1, to: mux1, label: "TS1 byte", color: "#1c7ed6"}
      - {from: c2, to: mux1, label: "TS2 byte", color: "#2b8a3e"}
      - {from: c3, to: mux1, label: "TS3 byte", color: "#e8590c"}
  - caption: "Mux A interleaves them back-to-back as [TS1 | TS2 | TS3] on the trunk. There are no IP addresses or port headers — position in the 125 µs frame identifies the call."
    send:
      - {from: mux1, to: mux2, label: "Frame 1 [TS1|TS2|TS3]", color: "#1c7ed6", pdu: {proto: TDM Frame, Period: "125 µs", Slots: "TS1, TS2, TS3"}}
    ports: {mux1:mux2: {text: "8000 frames/s", tone: ok}}
  - caption: "Mux B demultiplexes each byte by its exact arrival time and hands Call 1, Call 2 and Call 3 to their separate channels at the far CO."
    send:
      - {from: mux2, to: d1, label: "3 x 64 kbit/s DS0", color: "#2b8a3e"}
```

## Clocking and slips: why the whole PSTN ticks together

TDM has no packet headers and no pause button. Mux B finds Timeslot 1 only because it expects
Frame 2 to arrive **exactly 125.000 µs** after Frame 1.

What if Mux A's internal clock runs slightly faster than Mux B's? Say it sends 8,001 frames per
second instead of 8,000. Every second, one extra 125 µs frame piles up in Mux B's small **elastic
slip buffer**. When the buffer fills, Mux B has no choice. It performs a **controlled frame slip**:
it throws away one whole 125 µs frame, all 24 or 30 channels at once, to get back in step. If Mux A
runs slower instead, Mux B's buffer runs dry, and it **repeats** the previous frame.

On a voice call, losing or repeating one 125 µs slice sounds like a tiny click you barely notice.
Data is less forgiving. For a fax machine, a dial-up modem or an encrypted data channel inside a
DS0, one slip breaks its framing. That forces a retransmission or drops the call.

To prevent slips, carriers lock every digital switch in a country to a strict **synchronisation
hierarchy**:

1. A primary **Stratum 1** reference clock, atomic or from the Global Positioning System (GPS),
   feeds regional **Stratum 2** toll switches.
2. Those feed **Stratum 3** local COs.
3. The COs in turn clock customer Private Branch Exchanges (PBXs) on T1 and E1 lines.

```show
title: "Clock mismatch: how unsynchronised switches cause a frame slip"
text: See what happens when Switch A clocks faster than Switch B, overflowing Switch B's elastic buffer.
simplifies: Buffer shown holding 2 frames before a slip; real elastic buffers hold 1–2 frames so slips happen cleanly on frame boundaries.
stage:
  nodes:
    clk: {at: [290, 20], icon: "M12 6v6l4 2M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20z", label: "Stratum 1 clock"}
    swA: {at: [80, 150], kind: exchange, label: "Switch A (fast)"}
    swB: {at: [500, 150], kind: exchange, label: "Switch B (local)"}
  links:
    - clk-swA
    - clk-swB
    - {swA-swB: "TDM trunk"}
tables:
  "Switch B elastic buffer":
    columns: [event, "buffer fill", result]
    rows:
      - [synchronised, "1 frame (steady)", "0 slips"]
simulate:
  - caption: "Switch B loses its link to the Stratum 1 timing reference and falls back to its free-running local crystal, which ticks slightly slower than Switch A."
    links: {clk:swB: down}
    ports: {clk:swB: {text: "clock lost", tone: bad}}
  - caption: "Switch A keeps sending TDM frames slightly faster than Switch B drains them. Switch B's elastic buffer fills up."
    send:
      - {from: swA, to: swB, label: "frames arriving fast", color: "#e8590c", pdu: {proto: TDM timing, Sender: "Stratum 1", Receiver: "Free-running (slow)"}}
    tables: {"Switch B elastic buffer": {set: [["buffer full", "2 / 2 frames", "overflow imminent"]]}}
    ports: {swB:swA: {text: "buffer full", tone: warn}}
  - caption: "Overflow! Switch B executes a controlled slip, discarding one full 125 µs frame across all channels. A voice call hears a faint click; a fax or modem sees errors."
    send:
      - {from: swA, to: swB, label: "Frame N (dropped)", color: "#c92a2a", drop: "controlled slip"}
    tables: {"Switch B elastic buffer": {set: [["controlled slip", "1 / 2 frames", "1 frame dropped"]]}}
    ports: {swB:swA: {text: "slip +1", tone: bad}}
```

```quiz
question: "Why is the PSTN voice sampling rate 8 kHz (8,000 samples/second) rather than 4 kHz?"
choices:
  - text: "The Nyquist theorem requires sampling at more than twice the highest frequency (~3.4 kHz voice + guard band up to 4 kHz), so 2 × 4 kHz = 8 kHz"
    correct: true
    why: "Sampling at 4 kHz could only capture frequencies up to 2 kHz; 8 kHz captures the full 300–3400 Hz telephone voice band without aliasing."
  - text: "Because human ears can only hear up to 8 kHz"
    why: "Human hearing reaches ~20 kHz; 8 kHz is twice the 4 kHz telephone channel bandwidth, not the limit of human hearing."
  - text: "Because a copper pair can only carry 8,000 bits per second"
    why: "8 kHz is the sample rate (samples/sec), not the bit rate; at 8 bits/sample that produces 64,000 bit/s."
```

```quiz
question: "What problem does ITU-T G.711 logarithmic companding (μ-law and A-law) solve?"
choices:
  - text: "It gives quiet speech fine quantisation steps and loud speech coarser steps, fitting 13–14 bits of dynamic range into 8 bits per sample"
    correct: true
    why: "Linear 8-bit PCM makes quiet speech noisy; companding matches human logarithmic hearing while keeping each voice channel at 64 kbit/s."
  - text: "It removes the need to filter frequencies above 4 kHz before sampling"
    why: "Companding happens after sampling and does not prevent aliasing; an anti-aliasing filter is still required."
  - text: "It compresses 24 calls into a single 64 kbit/s channel"
    why: "G.711 produces 64 kbit/s for a single voice channel (one DS0); 24 channels need 1.544 Mbit/s (T1)."
```

```quiz
question: "A company plugs a new PBX into a carrier's T1 trunk but forgets to set the PBX to take its clock from the carrier line (both run on independent clocks). What symptom appears?"
choices:
  - text: "Periodic controlled frame slips — faint clicks on voice calls and frequent fax or modem failures"
    correct: true
    why: "Two independent clocks inevitably drift, overflowing or underflowing the receiving elastic buffer and dropping or repeating 125 µs TDM frames."
  - text: "The T1 link immediately converts from μ-law to A-law"
    why: "Clocking affects frame timing, not the G.711 companding law."
  - text: "Every call doubles in bandwidth from 64 kbit/s to 128 kbit/s"
    why: "Timeslots stay 8 bits every 125 µs; clock drift causes slips, not doubled bandwidth."
```

## Check your understanding

1. Show the arithmetic that turns a 300–3400 Hz analogue voice channel into a 64 kbit/s DS0.

   <details class="deeper"><summary>Answer</summary>

   A 300–3400 Hz channel plus filter guard band reaches 4,000 Hz. By Nyquist, sampling at
   $2 \times 4{,}000 = 8{,}000$ samples/second (one every 125 µs) with 8-bit G.711 companded samples
   yields $8{,}000 \times 8 = 64{,}000$ bit/s (64 kbit/s).

   </details>

2. Why does a TDM trunk need no destination address on each voice byte?

   <details class="deeper"><summary>Answer</summary>

   Both ends agree on the 125 µs frame boundary and timeslot assignment during call setup, so a
   byte's fixed position in the repeating frame uniquely identifies which call it belongs to.

   </details>

3. What happens when a μ-law network (North America) connects to an A-law network (Europe)?

   <details class="deeper"><summary>Answer</summary>

   An international gateway translates each 8-bit sample between μ-law and A-law using a lookup
   table; by ITU-T G.711 convention, the μ-law side performs the conversion on international trunks.

   </details>

## Where you'll see this

- `pstn-reading-t1-and-e1`: how 24 DS0s become a 1.544 Mbit/s T1 frame and 32 timeslots become a
  2.048 Mbit/s E1 frame every 125 µs.
- `pstn-reading-isdn-bri-and-pri`: how Integrated Services Digital Network (ISDN) delivers 64 kbit/s B channels directly to customers.
- **In VoIP:** the 64 kbit/s DS0 is exactly why **G.711 (PCMU / PCMA)** runs at 64 kbit/s in VoIP.
  A VoIP phone packs 160 of those G.711 bytes, one per 125 µs, into each Real-time Transport
  Protocol (RTP) packet: 20 ms of speech. This is covered in `voip-reading-voice-over-ip-basics`.

## Reference

- [ITU-T Recommendation G.711](https://www.itu.int/rec/T-REC-G.711): Pulse code modulation (PCM) of voice frequencies (8 kHz sampling, 8-bit μ-law and A-law companding, 64 kbit/s, international μ-law/A-law conversion rule)
- [ITU-T Recommendation G.811](https://www.itu.int/rec/T-REC-G.811): Timing characteristics of primary reference clocks (Stratum 1 synchronisation)
- [Synchronization in telecommunications: Stratum levels (ANSI T1.101)](https://en.wikipedia.org/wiki/Synchronization_in_telecommunications)
- [ITU-T Recommendation G.822](https://www.itu.int/rec/T-REC-G.822): Controlled slip rate objectives on an international digital connection
- [RFC 3551](https://www.rfc-editor.org/rfc/rfc3551): RTP profile for audio and video; PCMU and PCMA at 8,000 Hz with a default packet of 20 ms
