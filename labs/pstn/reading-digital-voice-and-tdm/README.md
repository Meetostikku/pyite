# Digital voice and TDM: sampling, G.711 and clocking

## Introduction

**What it is.** A **Voice over Internet Protocol (VoIP)** call using the **G.711** codec carries **64 kbit/s** of
voice. That number is no accident. It comes straight from a piece of arithmetic done for the
**Public Switched Telephone Network (PSTN)** in the 1960s.

**Where it came from.** The first lesson, `pstn-reading-a-history-of-telephony`, told how Bell Labs
introduced the T1 digital trunk in 1962, to carry more calls on the copper already under city
streets. This lesson explains what those trunks carry. The idea underneath them is older still: in 1938 Alec
Reeves filed a patent for pulse code modulation, which sends each level of a signal as a code of
pulses, so that noise below a threshold has no effect.
The Part "Why digitize? Noise does not accumulate" tells that story, once it has shown the
regenerative repeater that depends on it.

**Where this lesson fits.** This is the fourth lesson of the telephone network (PSTN) module. It covers four things:

- why phone carriers gave up analog long-distance trunks;
- how a voice wave is sliced into 8-bit numbers, 8,000 times a second;
- how many calls share one digital wire through **Time-Division Multiplexing (TDM)**;
- why the whole phone network must tick to one shared clock.

The next lesson, `pstn-reading-t1-and-e1`, bundles these 64 kbit/s channels onto T1 and E1 trunks.

## Before you start

This lesson assumes the previous one: the analog line, its 300–3400 Hz voice band, and the line card
where it ends. You should be able to read an 8-bit binary number and a power of ten such as 10⁻⁶.

## Concepts for this lesson

These are the terms the lesson uses. Each section below explains them in more depth.

- **Pulse Code Modulation (PCM):** turning a smooth voice wave into a stream of numbers. You filter
  the wave, measure it at fixed intervals (sampling), and round each measurement to a fixed scale
  (quantizing).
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
- **Clock slip (controlled frame slip):** the sender's and receiver's clocks drift slightly apart. A small buffer at the
  receiver overflows or runs dry, so one whole 125 µs frame is dropped or repeated.

## From analog speech to a digital trunk

Every voice call that enters a digital Central Office (CO), the phone company's local switch,
passes through the same four-stage pipeline:

```mermaid
flowchart LR
  A["Analog voice"] --> B["Band-pass filter (300–3400 Hz)"]
  B --> C["8 kHz sampler (every 125 µs)"]
  C --> D["G.711 compander (8-bit DS0)"]
  D --> E["TDM mux (shared trunk)"]
```

```show
title: "One spoken word, from the mouthpiece to a timeslot"
text: "Follow alice's voice through the four stages above, with what each stage hands the next."
simplifies: "One call into one CO; the line card's other jobs (battery, ringing, the hybrid) and the 23 other calls on the trunk are left out."
stage:
  nodes:
    phone: {at: [40, 130], kind: phone, label: "alice"}
    filt: {at: [180, 130], icon: "M3 12h4l2-6 2 12 2-12 2 12 2-6h4", label: "band-pass filter"}
    samp: {at: [320, 130], icon: "M4 20V12M8 20V6M12 20V9M16 20V4M20 20V14", label: "8 kHz sampler"}
    comp: {at: [460, 130], kind: server, label: "G.711 coder"}
    mux: {at: [600, 130], kind: mux, label: "TDM mux"}
  links: [phone-filt, filt-samp, samp-comp, comp-mux]
simulate:
  - caption: "The line carries alice's voice as a continuous analog signal. The filter keeps only 300–3400 Hz, so nothing above half the sampling rate reaches the sampler."
    send:
      - {path: [phone, filt, samp], label: "voice, 300–3400 Hz"}
  - caption: "The sampler measures the filtered signal 8,000 times a second: one sample every 125 µs."
    send:
      - {from: samp, to: comp, label: "a sample every 125 µs", pdu: {proto: PAM sample, rate: "8000 per second", interval: "125 µs"}}
  - caption: "The G.711 coder compands each sample into one 8-bit codeword, µ-law in North America and A-law elsewhere. 8 bits × 8,000 = 64 kbit/s: one DS0."
    send:
      - {from: comp, to: mux, label: "8-bit codeword", pdu: {proto: G.711, bits: "8 per sample", rate: "64 kbit/s (DS0)"}}
  - caption: "What you end with: the mux puts alice's byte in her own timeslot of every 125 µs frame, next to other calls' bytes. Her voice is now a number that repeaters can regenerate perfectly."
    ports: {mux:comp: {text: "her timeslot", tone: ok}}
```

## Why digitize? Noise does not accumulate

On an analog long-distance trunk, electrical noise and distortion creep onto the wire along every
kilometer. An analog **amplifier** boosts the weakened voice, and it boosts all the noise along
with it. After ten hops across a country, the hiss and hum add up and become severe.

Digital transmission breaks that cycle. A digital **regenerative repeater** does not amplify the
incoming wave. It only asks *"was this pulse a `1` or a `0`?"*, then sends a brand-new, clean pulse
down the next hop. As long as the noise stays below the point where a `1` could be mistaken for a
`0`, a call across ten repeaters sounds the same as a call across one street.

```show
title: "Analog amplifiers vs digital regenerative repeaters"
text: Compare noise building up across analog hops with clean regeneration across digital hops.
simplifies: Two repeater hops shown; real long-distance copper and fiber spans used dozens of repeaters.
stage:
  nodes:
    a1: {at: [40, 60], kind: exchange, label: "Analog TX"}
    amp1: {at: [220, 60], icon: "M5 5l14 7-14 7V5z", label: "Amp 1"}
    amp2: {at: [390, 60], icon: "M5 5l14 7-14 7V5z", label: "Amp 2"}
    a2: {at: [550, 60], kind: exchange, label: "Analog RX"}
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
      - [analog, "voice + noise", "voice + 2x noise", "hissy voice"]
      - [digital, "clean 1/0", "clean 1/0", "identical bits"]
simulate:
  - caption: "Analog trunk: noise enters the cable before Amp 1. Amp 1 boosts both the voice and the noise, and Amp 2 boosts it again."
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

### 1938: Alec Reeves and pulse code modulation

The idea is older than any digital trunk. In 1938 Alec Reeves filed a patent for what we now call
**Pulse Code Modulation (PCM)**. Its goal was a signaling system with practically no background noise.

His method was to stop sending the wave's height as a height. **Measure the wave at regular
instants, turn each measured level into a short code of on/off pulses, and send the code.** Noise
on the line can bend a pulse, but as long as it stays below a set threshold the receiver still
reads the same code, so the level it rebuilds is the level that was sent. That is exactly the
property the regenerative repeater above relies on.

Every DS0 in this lesson is Reeves' idea: a level, measured 8,000 times a second, sent as an 8-bit code.

```show
title: "Reeves' idea: send a code for each level, not the level"
text: Step through one sample sent as a height, then as a pulse code, across a noisy line.
simplifies: One sample and a three-pulse code; G.711 uses 8-bit codes, and Reeves' patent describes the method in general terms, not this exact code.
stage:
  nodes:
    mic: {at: [40, 120], kind: phone, label: talker}
    enc: {at: [230, 120], kind: mux, label: coder}
    line: {at: [430, 120], icon: "〰", label: noisy line}
    dec: {at: [630, 120], kind: mux, label: decoder}
    ear: {at: [820, 120], kind: phone, label: listener}
  links: [mic-enc, enc-line, line-dec, dec-ear]
tables:
  "one sample":
    columns: [method, sent, received]
    rows: []
simulate:
  - caption: "Sent as a height, a sample of level 5 picks up noise on the line. The receiver can't tell noise from voice, so it plays back about 5.3: the hiss is now part of the call."
    send:
      - {path: [mic, enc, line, dec, ear], label: "level 5 (+ noise)", color: "#e8590c"}
    tables: {"one sample": {set: [[height, "5", "≈ 5.3"]]}}
    ports: {ear:dec: {text: hiss, tone: bad}}
  - caption: "Reeves' method: the coder turns level 5 into the pulse code 101 and sends that instead."
    send:
      - {from: mic, to: enc, label: "level 5", color: "#1c7ed6"}
      - {path: [enc, line], label: "code 101", color: "#1c7ed6", at: 0.5}
  - caption: "Noise bends the pulses, but each one stays clearly on or off. The decoder reads 101 and rebuilds level 5 exactly."
    send:
      - {path: [line, dec, ear], label: "101 → level 5", color: "#2b8a3e"}
    tables: {"one sample": {set: [[pulse code, "101", "101 = 5"]]}}
    ports: {ear:dec: {text: exact level, tone: ok}}
  - caption: "Reeves patented this in 1938; it reached ordinary calls with the T1 carrier in 1962. Every 64 kbit/s DS0 is the same idea: 8,000 codes a second, 8 bits each."
```

<details class="deeper"><summary>Going deeper: Reeves' patents</summary>

Alec Reeves was an engineer in Paris when he filed his French patent in 1938. The US
version, granted in 1942, asks for signaling systems that have practically no background noise
([US patent 2,272,070](https://patents.google.com/patent/US2272070A/en)). Nearly a quarter of a century
passed before PCM carried ordinary calls, on the T1 carrier of 1962. The history lesson tells that part
of the story.

</details>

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

G.711 itself states the rate as a number with a tolerance: a nominal **8,000 samples per second,
plus or minus 50 parts per million (ppm)** (§2). Fifty ppm is 0.4 samples a second. That small
allowance matters later in this lesson: two sampling clocks that are both "correct" can still
differ by up to 0.8 samples a second, and something has to absorb the difference.

```show
title: "8 kHz sampling every 125 µs — and why the 3.4 kHz filter matters"
text: Watch normal voice pass the band-pass filter into 8 kHz PCM samples, then see an unfiltered 5 kHz tone alias.
simplifies: One sample interval (125 µs) shown per step; real speech produces 8,000 samples every second.
stage:
  nodes:
    mic: {at: [40, 120], kind: phone, label: "analog voice"}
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

The simple answer is **uniform (linear) quantization**: equal-sized voltage steps from the quietest
whisper to the loudest shout. With 8 bits you get only 256 levels. Quiet speech then sounds awful. A
whisper spans only a few coarse steps and drowns in rounding hiss (quantization noise). Clean phone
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
  - {name: Step, short: XXXX, bits: 4, value: 10, about: "Selects 1 of 16 linear quantization steps inside that segment"}
```

Why go to that trouble instead of sending more bits? Cisco's note on waveform coding explains the
engineering benefit. Most voice signals are low-level ones, and uniform steps give exactly those
signals a poor signal-to-noise ratio. Logarithmic compression makes the quantization noise grow
with the signal, which keeps that ratio about constant across the whole range ([Cisco, Waveform
Coding Techniques](https://www.cisco.com/c/en/us/support/docs/voice/h323/8123-waveform-coding.html)).
The cost is that a loud sound is coded more coarsely than a linear 13- or 14-bit sample would code
it.

Two nearly identical companding curves standardized in G.711 split the world. G.711 §3.6 pairs
each law with a uniform PCM code of 14 bits for μ-law and 13 bits for A-law ([ITU-T G.711](https://www.itu.int/rec/T-REC-G.711)):

| Standard | Where used | Linear input precision | Compression parameter |
|---|---|---|---|
| **μ-law** (G.711u; PCM mu-law, PCMU) | North America, Japan | 14-bit linear | $\mu = 255$ |
| **A-law** (G.711a; PCM A-law, PCMA) | Europe, most of the rest of the world | 13-bit linear | $A = 87.6$ |

Say a call crosses from a μ-law country (the United States) to an A-law country (the United
Kingdom). An international gateway converts each 8-bit byte with a 256-entry lookup table. G.711
says the μ-law side is responsible for converting to and from A-law on international links.

The rule in full has three parts (§3.4):

- digital paths between countries that use different laws carry A-law;
- if both countries use the same law, that law is used;
- any conversion is done by the countries using μ-law.

The lookup tables are G.711's own: Table 3 for μ-law to A-law, and Table 4 for A-law to μ-law (§3.5).
They cannot be a perfect one-to-one match, because the steps differ. Near zero,
μ-law's steps are finer, so Table 3 maps pairs of μ-law values onto a single A-law value: μ-law
decoder values 0 and 1 both become A-law value 1, 2 and 3 become 2, and so on. A call that crosses
the border has its quietest sounds rounded once more.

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
      - {from: us, to: co_us, label: "analog voice", color: "#e8590c"}
      - {from: co_us, to: gw, label: "μ-law byte", color: "#1c7ed6", at: 0.4, pdu: {proto: G.711 μ-law, Sign: "1", Segment: "011", Step: "1010"}}
  - caption: "The international gateway translates each μ-law byte to the matching A-law byte via a 256-byte lookup table before sending it to the UK."
    send:
      - {from: gw, to: co_uk, label: "A-law byte", color: "#2b8a3e", pdu: {proto: G.711 A-law, Converted: "μ-law -> A-law", Rate: "64 kbit/s"}}
    ports: {gw:co_uk: {text: "A-law 64k", tone: ok}}
```

## Inside a G.711 byte: segments and steps

**The problem.** "Fine steps for quiet sounds, coarse steps for loud ones" is the idea. A codec chip
needs exact numbers: where each step starts, and which 8 bits to send for it.

**The fix.** G.711 publishes them as tables: Table 1 for A-law, Table 2 for μ-law. Each law splits
the positive half of the range into **segments**, and the negative half mirrors it. A segment holds
**16 equal steps**, and each segment's step is **twice** as wide as the one below. So the byte reads
as three parts:

- bit 1 gives the polarity, and is sent first (§4);
- the next three bits pick the segment;
- the last four pick the step inside it, with bit 8 sent last.

**A-law** (Table 1a) measures on a scale where 4,096 units is the overload point, the loudest sine
wave the code can carry (+3.14 dBm0: decibel-milliwatts measured at a zero transmission level point,
per [dBm0, Wikipedia](https://en.wikipedia.org/wiki/DBm0)). Its bottom segment holds 32 steps of 2 units, from 0 to 64.
Above it, six segments of 16 steps each use steps of 4, 8, 16, 32, 64 and 128 units and end at 128,
256, 512, 1,024, 2,048 and 4,096. Those values need a 13-bit uniform code to write down (§3.6).

Before sending, A-law inverts the even bits, 2, 4, 6 and 8, of every voice byte (Table 1 Note 2;
G.732 §1.1).

**μ-law** (Table 2a) uses a scale of 8,159 units (+3.17 dBm0) and needs 14 bits (§3.6). Its bottom
segment holds one step of 1 unit and fifteen of 2, up to 31. Seven more segments use steps of 4 to
256 units and end at 95, 223, 479, 991, 2,015, 4,063 and 8,159.

The byte sent is 255 minus the step
number, so every bit is inverted: the loudest positive value is `10000000`. μ-law has 255 distinct
values and A-law 256. Some μ-law networks never send `00000000` at all, because an all-zero byte leaves
a T1 line without pulses (G.711 §3.2; G.732 and G.733 §1.1).

**Why it works.** In A-law's segment from 256 to 512, the step is 16, so rounding moves a value by
at most 8: about 2 to 3 percent of it. In the segment from 2,048 to 4,096 the step is 128, and the
worst error is again about 2 to 3 percent. Quiet and loud sounds get the same *relative* precision.
Spread 256 equal levels over the same −4,096 to +4,096 range instead, and every step would be 32
units: a quiet sound of 40 units would be barely more than one step.

**Worked through.** Take an input of +300 units on each law's own scale (the two scales differ, so
this is not the same loudness):

- **A-law:** 300 sits in the segment from 256 to 512, between the decision values 288 and 304,
  numbered 66 and 67. The code is 128 + 66 = 194, `11000010`. Inverting bits 2, 4, 6 and 8 gives
  `10010111` on the wire. The decoder outputs the middle of the step, 296 (Table 1a, Notes 2 and 3).
- **μ-law:** 300 sits in the segment from 223 to 479, between 287 and 303, numbered 52 and 53. The
  code is 255 − 52 = 203, `11001011`, and the decoder outputs 295 (Table 2a, Notes 2 and 3).

```show
title: "One sample, two laws: how G.711 picks the 8 bits"
text: "Step through G.711's own tables as a codec codes an input of +300 units, first in A-law and then in μ-law."
simplifies: "One positive sample; each law uses its own scale (A-law tops out at 4,096 units, μ-law at 8,159), so +300 is a slightly different loudness in each. Values are from Tables 1a and 2a of G.711 (11/88)."
stage:
  nodes:
    mic: {at: [40, 120], kind: phone, label: "caller"}
    cod: {at: [260, 120], kind: mux, label: "G.711 codec"}
    far: {at: [480, 120], kind: exchange, label: "far switch"}
  links:
    - {mic-cod: "+300 units"}
    - {cod-far: "8 bits"}
tables:
  "G.711 coding of +300":
    columns: [step, A-law, μ-law]
    rows:
      - [segment, "256–512, step 16", "223–479, step 16"]
simulate:
  - caption: "The sample is positive, so bit 1, the polarity bit, is 1 in both laws. G.711 sends it first."
    send:
      - {from: mic, to: cod, label: "+300", color: "#e8590c"}
  - caption: "Pick the segment. In A-law, 300 falls in the segment from 256 to 512, whose 16 steps are 16 units wide. In μ-law it falls in the segment from 223 to 479, also with steps of 16."
    ports: {cod:far: {text: "segment found", tone: info}}
  - caption: "Pick the step. A-law: between decision values 288 and 304, number 66, so the code is 128 + 66 = 194, 11000010. μ-law: between 287 and 303, number 52, so the code is 255 − 52 = 203, 11001011."
    tables: {"G.711 coding of +300": {set: [[step number, "66 → 128+66 = 194", "52 → 255−52 = 203"]]}}
  - caption: "A-law inverts bits 2, 4, 6 and 8 before sending, so 11000010 goes out as 10010111. μ-law sends 11001011 as it is."
    send:
      - {from: cod, to: far, label: "A-law 10010111", color: "#1c7ed6", pdu: {proto: G.711 A-law, code: "194 = 11000010", after inversion: "10010111"}}
    tables: {"G.711 coding of +300": {set: [[on the wire, "10010111", "11001011"]]}}
  - caption: "What you end with: the far decoder outputs the middle of the step, 296 for A-law and 295 for μ-law, 4 or 5 units from the original. A step of 16 near 300 is a rounding error of at most about 3 percent."
    tables: {"G.711 coding of +300": {set: [[decoded, "296", "295"]]}}
    ports: {cod:far: {text: "296 / 295", tone: ok}}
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

How long does one byte actually spend on the wire? A T1 carries 1,544,000 bits a second, so one bit
lasts about 648 ns, the *unit interval* ITU-T G.703 gives for that interface (clause 7.1). A channel's
8 bits pass in about 5.2 µs, and then the line moves on to the next channel's byte; the same channel
comes round again 125 µs later.

On an E1, at 2,048,000 bits a second, a bit lasts about 488 ns and a
byte about 3.9 µs. Each byte goes out polarity bit first (G.711 §4). The receiver needs no address
to find a call's byte. It needs only to count bits from the start of the frame.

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

To prevent slips, carriers lock every digital switch in a country to a strict **synchronization
hierarchy**:

1. A primary **Stratum 1** reference clock, atomic or from the Global Positioning System (GPS),
   feeds regional **Stratum 2** toll switches.
2. Those feed **Stratum 3** local COs.
3. The COs in turn clock customer Private Branch Exchanges (PBXs) on T1 and E1 lines.

```show
title: "Clock mismatch: how unsynchronized switches cause a frame slip"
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
      - [synchronized, "1 frame (steady)", "0 slips"]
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
  - text: "It gives quiet speech fine quantization steps and loud speech coarser steps, fitting 13–14 bits of dynamic range into 8 bits per sample"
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

## Clocks for a whole network: G.811, G.812 and holdover

**The problem.** The last Part locked every switch to a shared reference. Two questions follow: how
good must that reference be, and what does a switch do when its link to the reference fails?

**The reference: ITU-T G.811.** A **Primary Reference Clock (PRC)** must stay within **1 part in
10¹¹** of the right frequency over any period longer than a week, verified against Coordinated
Universal Time (UTC) (§1, §5). G.811 allows two ways to build one: an autonomous clock that runs on
its own, or a clock disciplined by UTC-derived signals from a radio or satellite system (§1). One
part in 10¹¹ is a hundred-thousandth of a microsecond per second.

Work out what that means. If two networks each run on their own PRC, and the two clocks are off by
10⁻¹¹ in opposite directions, they differ by 2 × 10⁻¹¹. For their frames to drift apart by one
whole 125 µs frame takes 125 × 10⁻⁶ ÷ (2 × 10⁻¹¹) = 6.25 million seconds, about 72 days. That is the
size of G.822's allowance of one slip in 70 days between two such networks, from the next Part.

**The followers: ITU-T G.812.** Switches do not each own a PRC. They carry **node clocks** that
lock onto a reference and keep running on their own memory of it, called **holdover**, if the
reference is lost. G.812 defines several types (§2.2, Table 1):

- **Type I** is for networks built on the 2048 kbit/s hierarchy.
- **Type II** is typically used at distribution hubs of the 1544 kbit/s hierarchy. In prolonged
  holdover it must stay within **1.6 × 10⁻⁸** over a year.
- **Type III** is typically used in end offices, and must stay within **4.6 × 10⁻⁶**.

North American practice calls these layers
*strata*, as in the last Part; G.812 names them by type.

**What holdover buys.** Divide 125 µs by each offset to see how often a clock at that limit slips
against a neighbor still locked to the PRC: about every 2.2 hours for a Type II clock at 1.6 × 10⁻⁸,
about every 27 seconds for a Type III clock at 4.6 × 10⁻⁶. A T1 transmitter running free at the 32
ppm G.703 allows would slip about every 4 seconds (Table 7-1). Good holdover turns a lost reference
from an emergency into a repair job.

**How timing travels.** A 2048 kbit/s or 1544 kbit/s channel bank must be able to take its transmit
timing from three places: an internal source, the incoming digital signal, or an external source
(G.732 §1.3, G.733 §1.3). On an E1, one of the spare bits of Timeslot 0, the framing timeslot that the
next lesson explains, can also carry a **synchronization status message**. It says how good the sender's
clock is, so a node can choose the best of its inputs (G.704 §2.3.4).

```show
title: "A chain of clocks: PRC, hub, end office, and a reference that fails"
text: "Timing flows down from a primary reference clock. Step through normal running, a cut reference link and holdover, with G.811 and G.812's numbers."
simplifies: "One clock at each level; real networks give each node two or more references. Slip intervals are arithmetic (125 µs divided by the clock offset), not measurements."
stage:
  nodes:
    prc: {at: [40, 120], kind: server, label: "PRC (G.811)"}
    hub: {at: [250, 120], kind: exchange, label: "hub, Type II"}
    eo: {at: [460, 120], kind: exchange, label: "end office, Type III"}
    pbx: {at: [670, 120], kind: pbx, label: "customer PBX"}
  links:
    - {prc-hub: "timing"}
    - {hub-eo: "T1 line"}
    - {eo-pbx: "T1 line"}
tables:
  "clock offsets":
    columns: [clock, "allowed offset", "slip every"]
    rows:
      - ["PRC", "1 × 10⁻¹¹", "≈ 72 days (2 PRCs)"]
simulate:
  - caption: "The PRC stays within 1 part in 10¹¹ of UTC. The hub locks to it, the end office takes its timing from the incoming T1, and the PBX from its line: one clock for the whole chain."
    send:
      - {path: [prc, hub, eo, pbx], label: "timing", color: "#2b8a3e"}
  - caption: "The link from the PRC to the hub is cut. The hub's Type II clock goes into holdover: it keeps running on its memory of the reference, within 1.6 × 10⁻⁸ over a year."
    send:
      - {from: prc, to: hub, label: "timing", color: "#c92a2a", drop: "link cut"}
    tables: {"clock offsets": {set: [["Type II in holdover", "1.6 × 10⁻⁸", "≈ 2.2 hours"]]}}
    ports: {hub:prc: {text: "holdover", tone: warn}}
  - caption: "Everything below the hub follows it, so the chain stays in step with itself. Against a neighbor still on the PRC, a clock at the Type II limit would slip about every 2.2 hours; a Type III clock at its limit, about every 27 seconds."
    send:
      - {path: [hub, eo, pbx], label: "timing (holdover)", color: "#e8590c"}
    tables: {"clock offsets": {set: [["Type III at its limit", "4.6 × 10⁻⁶", "≈ 27 s"]]}}
  - caption: "What you end with: the link is repaired and the hub locks to the PRC again. Holdover turned a lost reference into a few rare slips instead of one every few seconds, which is what a free-running T1 at G.703's 32 ppm would give."
    send:
      - {path: [prc, hub, eo, pbx], label: "timing", color: "#2b8a3e"}
    ports: {hub:prc: {text: "locked", tone: ok}}
```

## How many slips are too many: ITU-T G.822

**The problem.** The last Part showed that a slip happens whenever two clocks disagree. Even good
clocks never agree exactly, so a network can't promise zero slips. It needs a number to design to.

**The fix.** **ITU-T G.822** sets slip objectives for a 64 kbit/s international connection. It
measures them on a **Hypothetical Reference Connection (HRX)** of 27,500 km with up to 13 switching
nodes (§2.2, §2.4, from G.801).

Its arithmetic starts with the clocks. Two international switching centers that run
**plesiochronously** (each on its own G.811 primary reference clock, close but not locked together) can slip at most once in **70 days** on the link between them (§2.3).

A connection crosses many links, and each adds its own slips:

- If all 13 nodes of the HRX ran plesiochronously, the connection could slip once in **70/12 = 5.8
  days** (§2.4).
- In practice the national networks at each end are synchronized inside themselves, so only the
  international links count. With at most four of them, that is once in **70/4 = 17.5 days**
  (§2.4).

Real connections do worse than the arithmetic: the configuration of the international network, the
national timing arrangements and other design and operating conditions add slips (§2.5). So G.822 sets
objectives as a share of time, over at least a year (Table 1/G.822):

| Category | Mean slip rate | Share of time |
|---|---|---|
| (a) | at most 5 slips in 24 hours | more than 98.9 % |
| (b) | more than 5 in 24 hours, at most 30 in 1 hour | less than 1.0 % |
| (c) | more than 30 slips in 1 hour | less than 0.1 % |

It then splits the time allowed in (b) and (c) among the parts of the connection, with tighter
limits on international and national transit exchanges than on small local ones (§3.2, Table 2).

```show
title: "Counting slips along one international call"
text: "A call crosses two national networks and four international links. Step through G.822's arithmetic, then its objectives."
simplifies: "The 13 nodes of the HRX are drawn as six; the national networks are one box each. The rates are G.822's theoretical figures, not measurements."
stage:
  nodes:
    natA: {at: [40, 130], kind: exchange, label: "national network A"}
    isc1: {at: [180, 130], kind: exchange, label: "ISC 1"}
    isc2: {at: [300, 130], kind: exchange, label: "ISC 2"}
    isc3: {at: [420, 130], kind: exchange, label: "ISC 3"}
    isc4: {at: [540, 130], kind: exchange, label: "ISC 4"}
    natB: {at: [680, 130], kind: exchange, label: "national network B"}
  links: [natA-isc1, isc1-isc2, isc2-isc3, isc3-isc4, isc4-natB]
tables:
  "Slip budget":
    columns: [what runs plesiochronously, one slip in]
    rows: []
simulate:
  - caption: "One international link between two centers, each on its own G.811 clock: at most one slip in 70 days (G.822 §2.3)."
    ports: {isc1:isc2: {text: "1 in 70 days", tone: info}}
    tables: {"Slip budget": {set: [["one international link", "70 days"]]}}
  - caption: "The national networks are synchronized inside, so only the international links slip. Four of them in a row: one slip in 70/4 = 17.5 days (§2.4)."
    ports: {isc2:isc3: {text: "1 in 70 days", tone: info}, isc3:isc4: {text: "1 in 70 days", tone: info}, natA:isc1: {text: "synchronized", tone: ok}, natB:isc4: {text: "synchronized", tone: ok}}
    tables: {"Slip budget": {set: [["four international links", "17.5 days"]]}}
  - caption: "If every one of the HRX's 13 nodes ran on its own clock, twelve links would slip: one slip in 70/12 = 5.8 days (§2.4). That is the worst the clocks alone allow."
    tables: {"Slip budget": {set: [["all 13 nodes", "5.8 days"]]}}
  - caption: "Real networks add slips from their design and operation (§2.5), so the objective is a share of the year: at most 5 slips a day for more than 98.9 % of the time, and more than 30 an hour for less than 0.1 % (Table 1)."
    send:
      - {path: [natA, isc1, isc2, isc3, isc4, natB], label: "64 kbit/s call", color: "#2b8a3e"}
  - caption: "What you end with: a slip is a click on a voice call and a lost frame on fax or data, so the network is designed to a rate, not to zero. Locking each country to one clock is what keeps the rate down."
```

```quiz
question: "A G.711 A-law codec codes a sample as 11000010 before the final step. What goes on the wire?"
choices:
  - text: "10010111: A-law inverts bits 2, 4, 6 and 8 of every voice byte"
    correct: true
    why: "G.711 Table 1 Note 2: A-law character signals are obtained by inverting the even bits; G.732 §1.1 notes the inversion of bits 2, 4, 6 and 8."
  - text: "00111101: all eight bits are inverted"
    why: "Inverting every bit is μ-law's convention (the code is 255 − n, G.711 Table 2 Note 2), not A-law's."
  - text: "11000010 unchanged"
    why: "G.711 Table 1 Note 2: A-law always inverts the even bits before sending."
```

```quiz
question: "A switch loses its timing reference and its G.812 Type III clock runs at its holdover limit of 4.6 × 10⁻⁶. Roughly how often does it slip against a neighbor still locked to the PRC?"
choices:
  - text: "About every 27 seconds: 125 µs ÷ 4.6 × 10⁻⁶"
    correct: true
    why: "A slip is one 125 µs frame of accumulated drift; 125 × 10⁻⁶ ÷ 4.6 × 10⁻⁶ ≈ 27 s. The 4.6 × 10⁻⁶ limit is G.812 Table 1."
  - text: "About every 72 days"
    why: "72 days is the arithmetic for two G.811 PRCs each within 10⁻¹¹ (G.811 §5), far better clocks than a Type III node clock in holdover."
  - text: "Never, because holdover keeps the clock exact"
    why: "Holdover keeps a clock close to its last reference, within the limits of G.812 Table 1, not exact."
```

## Summary

- A digital repeater decides whether each pulse is a 1 or a 0 and sends a clean one, so noise does not add up from hop to hop as it does through amplifiers.
- Telephone speech is filtered to 300–3400 Hz and sampled 8,000 times a second, twice the 4,000 Hz channel edge, which gives one sample every 125 µs.
- G.711 uses fine steps for quiet sounds and coarse steps for loud ones, so 8 bits do the work of 13 or 14.
- 8,000 samples of 8 bits make one 64 kbit/s DS0, and a TDM trunk carries many of them, each known only by its position in the 125 µs frame.
- μ-law and A-law bytes differ, so an international call between them is converted by table, and the μ-law side does the converting.
- Two clocks that disagree fill or empty the receiver's buffer until a whole frame is dropped or repeated: a slip.
- Networks therefore follow a primary reference clock, and node clocks in holdover keep slips rare when the reference is lost.
- No network promises zero slips; G.822 sets how many are acceptable, and for how much of the time.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Regenerative repeater | a device that reads each incoming pulse and sends a new, clean one | Why digitize? Noise does not accumulate |
| Pulse Code Modulation (PCM) | sending a wave as a series of coded measurements | 1938: Alec Reeves and pulse code modulation |
| Aliasing | a tone above half the sampling rate showing up as a false lower tone | Nyquist and the 8 kHz sampling rate |
| Companding | compressing at the sender and expanding at the receiver, so quiet sounds get finer steps | 8-bit companding: ITU-T G.711 (μ-law and A-law) |
| Segment | a stretch of G.711's range with 16 equal steps; each segment's step is twice the one below | Inside a G.711 byte: segments and steps |
| DS0 | one 64 kbit/s voice channel | The 64 kbit/s DS0 and time-division multiplexing |
| Timeslot | a call's fixed 8-bit place in every 125 µs frame | The 64 kbit/s DS0 and time-division multiplexing |
| Controlled frame slip | dropping or repeating one whole frame to get back in step | Clocking and slips: why the whole PSTN ticks together |
| Primary Reference Clock (PRC) | a clock that stays within 1 part in 10¹¹ of the right frequency | Clocks for a whole network: G.811, G.812 and holdover |
| Holdover | a node clock running on its memory of a lost reference | Clocks for a whole network: G.811, G.812 and holdover |
| Plesiochronous | running on separate clocks that are close but not locked together | How many slips are too many: ITU-T G.822 |

## Check your understanding

1. Show the arithmetic that turns a 300–3400 Hz analog voice channel into a 64 kbit/s DS0.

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

- [ITU-T Recommendation G.711 (11/88)](https://www.itu.int/rec/T-REC-G.711): Pulse code modulation (PCM) of voice frequencies (§2 8,000 samples/s ± 50 ppm; §3.2 μ-law zero suppression; §3.4 international μ-law/A-law rule; §3.6 13- and 14-bit uniform codes; §4 polarity bit first; §5 load capacity +3.14/+3.17 dBm0; Tables 1a and 2a segments, steps and character signals)
- [ITU-T Recommendation G.811 (09/97)](https://www.itu.int/rec/T-REC-G.811): Timing characteristics of primary reference clocks (§1 and §5: 1 part in 10¹¹ over more than a week, autonomous or UTC-disciplined)
- [ITU-T Recommendation G.812 (06/2004)](https://www.itu.int/rec/T-REC-G.812): Timing requirements of slave clocks suitable for use as node clocks in synchronization networks (§2.2 Types I–III; Table 1 holdover accuracy 1.6 × 10⁻⁸ and 4.6 × 10⁻⁶)
- [ITU-T Recommendation G.732](https://www.itu.int/rec/T-REC-G.732) and [G.733](https://www.itu.int/rec/T-REC-G.733): primary PCM multiplex equipment at 2048 and 1544 kbit/s (§1.1 A-law with even-bit inversion and 256 values, μ-law with 255 values and all-zero suppression; §1.3 timing from internal, incoming or external source)
- [ITU-T Recommendation G.703](https://www.itu.int/rec/T-REC-G.703): clause 7.1, 1544 kbit/s unit interval 648 ns and free-running accuracy 32 ppm
- [ITU-T Recommendation G.704](https://www.itu.int/rec/T-REC-G.704): §2.3.4 synchronization status messages in the E1 Sa bits
- [Synchronization in telecommunications: Stratum levels (ANSI T1.101)](https://en.wikipedia.org/wiki/Synchronization_in_telecommunications)
- [ITU-T Recommendation G.822](https://www.itu.int/rec/T-REC-G.822): Controlled slip rate objectives on an international digital connection
- [RFC 3551](https://www.rfc-editor.org/rfc/rfc3551.html): RTP profile for audio and video; PCMU and PCMA at 8,000 Hz with a default packet of 20 ms
- A. H. Reeves, ["Electric signaling system", US patent 2,272,070](https://patents.google.com/patent/US2272070A/en), International Standard Electric Corporation, priority France 3 October 1938, granted 3 February 1942: pulse code modulation, each amplitude sent as a pulse code so that noise below a threshold has no effect (1938: Alec Reeves and pulse code modulation)
- Cisco, ["Waveform Coding Techniques"](https://www.cisco.com/c/en/us/support/docs/voice/h323/8123-waveform-coding.html), support document 8123: most voice signals are low-level, uniform quantization gives them a poor signal-to-noise ratio, logarithmic companding keeps it constant across the range (8-bit companding: ITU-T G.711)
