# POTS: how the analogue telephone line works

Plug a classic desk phone into a wall jack, and it works even when the building's mains power is
out. **Plain Old Telephone Service (POTS)** needs only two copper wires, called **Tip** and
**Ring**. Over them it powers the handset, notices when you pick up, hears the digits you dial,
rings a loud bell, and carries speech both ways at once.

This lesson opens up that copper pair:

- the voltages and currents on the line;
- how numbers are dialled;
- how ringing stops the instant you answer;
- why the boundary between your two-wire line and the four-wire core network creates echo.

## Concepts for this lesson

These are the terms the lesson uses. Each section below explains them in more depth.

- **POTS:** traditional analogue phone service over one twisted pair of copper wires, from a
  Central Office (CO), the phone company's local building.
- **Talk battery (−48 V DC):** a direct current (DC) voltage from the CO's backup battery banks.
  It powers your phone and lets the CO sense whether the handset is up.
- **On-hook and off-hook:** on-hook means the handset is down. The circuit is open, and no DC current
  flows. Off-hook means the handset is lifted. The circuit is closed, and DC loop current flows.
- **Dual-Tone Multi-Frequency (DTMF):** push-button dialling. Each key sends one low tone and one
  high tone at the same time. Recommendation Q.23 of the International Telecommunication Union
  Telecommunication Standardization Sector (ITU-T) defines it.
- **Ring trip:** during ringing, the CO notices DC off-hook current. It cuts off the high-voltage
  alternating current (AC) ringing signal at once.
- **Two-wire to four-wire hybrid:** a circuit that splits one copper pair carrying both directions
  (2-wire) into separate transmit and receive paths (4-wire) inside the network.
- **Hybrid echo:** far-end speech that leaks across a poorly balanced hybrid, from the receive path
  into the transmit path, and returns to the speaker.
- **Loading coil (H88):** an 88 mH inductor placed in series every 6,000 feet on long copper loops,
  to reduce voice-band loss.

## The POTS line state machine

Every analogue line moves through a small set of electrical states. The phone's hook switch and
the CO's line card control them.

Voice gateways have two names for the two ends of the line, and the cards below use them:

- A port that acts like the CO line card (battery, dial tone, ringing) is a **Foreign Exchange
  Station (FXS)** port.
- A port that acts like a phone (it goes off-hook and dials) is a **Foreign Exchange Office (FXO)**
  port.

```mermaid
stateDiagram-v2
  [*] --> OnHookIdle: "-48 V DC · 0 mA"
  OnHookIdle --> DialTone: "caller lifts handset (~20+ mA)"
  DialTone --> Dialling: "first digit (pulse or DTMF)"
  Dialling --> Connected: "far end answers"
  OnHookIdle --> Ringing: "incoming call (~90 Vrms 20 Hz AC)"
  Ringing --> Connected: "ring trip (callee lifts handset)"
  Connected --> OnHookIdle: "hang up (0 mA)"
```

## Talk battery, loop current and dial tone

Inside the CO sits a room full of −48 V DC battery banks, backed up by generators. Why
**negative** 48 volts, measured against earth ground? Buried copper cables always meet moisture.
Keeping the wires negative to ground reduces the electrolytic corrosion that would otherwise eat
through the copper. This is called cathodic protection.

When your phone is **on-hook** (hung up), a switch inside it holds the DC path open. You would
measure roughly −48 V DC across Tip and Ring, and essentially **0 mA** of current.

When you lift the handset (**off-hook**), the hook switch closes the circuit through the phone. DC
**loop current** flows through the copper pair at once: typically **20 mA to 23 mA** or more,
depending on loop length. The voltage across the phone drops to roughly 6–12 V DC.

The CO line card senses that current. It attaches a digit receiver and sends **dial tone** down the
pair. In North America (Telcordia GR-506 and the Precise Tone Plan), dial tone is a steady mix of
**350 Hz + 440 Hz**.

```show
title: "Off-hook detection, loop current and dial tone"
text: Watch the line voltage, DC current and state change when Alice lifts her handset.
simplifies: Loop resistance and exact off-hook voltage vary with cable length; typical North American nominal values are shown.
stage:
  nodes:
    phone: {at: [40, 120], kind: phone, label: "Alice (FXO)"}
    co: {at: [460, 120], kind: exchange, label: "CO line card (FXS)"}
  links:
    - {phone-co: "Tip & Ring"}
tables:
  "electrical state on Tip & Ring":
    columns: [state, "DC voltage", "loop current", "audio on pair"]
    rows:
      - [on-hook idle, "-48 V DC", "0 mA", silence]
simulate:
  - caption: "On-hook idle: the CO holds -48 V DC across Tip and Ring, but the phone's hook switch is open so no DC current flows."
    ports: {co:phone: {text: "-48 V · 0 mA", tone: muted}}
  - caption: "Alice lifts the handset (off-hook). The phone closes the DC loop and ~23 mA of loop current flows through the CO line card."
    send:
      - {from: phone, to: co, label: "loop closed (~23 mA)", color: "#1c7ed6", pdu: {proto: POTS loop, Event: "Off-hook", Current: "~23 mA DC"}}
    tables: {"electrical state on Tip & Ring": {set: [[off-hook, "~8 V DC", "~23 mA", "awaiting tone"]]}}
    ports: {phone:co: {text: "off-hook", tone: info}}
  - caption: "The CO senses the loop current, attaches a digit receiver, and sends dial tone (350 Hz + 440 Hz) back down the same pair."
    send:
      - {from: co, to: phone, label: "dial tone (350+440 Hz)", color: "#2b8a3e", pdu: {proto: Call progress, Tone: "Dial tone", Freq: "350 + 440 Hz"}}
    tables: {"electrical state on Tip & Ring": {set: [[dial tone, "~8 V DC", "~23 mA", "350 + 440 Hz"]]}}
    ports: {co:phone: {text: "dial tone", tone: ok}}
```

What if the copper pair is cut outside the house? That is an **open circuit**. When Alice lifts the
handset, no loop current can flow (`0 mA`). The CO never learns she went off-hook, so Alice hears
dead silence instead of dial tone.

```show
title: "Failure case: a broken copper pair (open loop)"
text: See why a cut wire produces dead silence when the subscriber lifts the handset.
simplifies: Open fault shown as a broken link between phone and Central Office.
stage:
  nodes:
    phone: {at: [40, 120], kind: phone, label: "Alice"}
    ped: {at: [240, 120], kind: mux, label: "street splice"}
    co: {at: [460, 120], kind: exchange, label: "CO line card"}
  links:
    - phone-ped
    - ped-co
tables:
  "CO line card reading":
    columns: [reading, value, meaning]
    rows:
      - [loop current, "0 mA", "still sees on-hook"]
simulate:
  - caption: "A digger snaps the buried copper pair between the street splice and the Central Office."
    links: {ped:co: down}
    ports: {ped:co: {text: "open pair", tone: bad}}
  - caption: "Alice lifts her handset. Her hook switch closes, but because the circuit is broken, 0 mA reaches the CO — so no dial tone ever arrives."
    send:
      - {path: [phone, ped, co], label: "loop current", color: "#c92a2a", drop: "open circuit"}
    ports: {phone:ped: {text: "dead line", tone: bad}}
```

## Dialling: rotary pulses and the 4×4 DTMF grid

Once the CO sends dial tone, it waits for the caller's digits. POTS supports two ways of dialling
on the same copper pair.

### 1. Rotary (pulse) dialling

As the spring-loaded wheel spins back, a rotary dial briefly **breaks** (opens) the DC loop, at
**10 pulses per second (pps)**. Dialling `3` breaks the loop three times; dialling `0` breaks it ten
times.

This has two costs. The CO must wait for each spin and for a pause between digits, so a 10-digit
number takes several seconds to dial. And pulses stop at the local CO: they cannot cross a connected
call to reach, say, a bank's phone menu.

### 2. Touch-Tone / DTMF (ITU-T Q.23 and Q.24)

DTMF replaces the mechanical breaks with pairs of audible tones (sine waves). The tones come from a
**4 × 4 frequency grid** in **ITU-T Recommendation Q.23**; **ITU-T Q.24** sets the receiver
tolerances. Each key sends **one low-group frequency** (its row) and **one high-group frequency**
(its column) at the same time:

| Low \ High | 1209 Hz | 1336 Hz | 1477 Hz | 1633 Hz |
|---|---|---|---|---|
| **697 Hz** | `1` | `2` | `3` | `A` |
| **770 Hz** | `4` | `5` | `6` | `B` |
| **852 Hz** | `7` | `8` | `9` | `C` |
| **941 Hz** | `*` | `0` | `#` | `D` |

The fourth column (`A`, `B`, `C`, `D`) was kept for military priority systems, such as the
Automatic Voice Network (AUTOVON), and for special network functions. Consumer phones leave those
four buttons out.

Why these eight odd frequencies? None is a harmonic (a whole-number multiple) of another. Human
speech and room noise are full of harmonics, so they almost never produce a valid row-plus-column
pair. That prevents false digits, which engineers call "talk-off".

```show
title: "DTMF digit collection at the Central Office"
text: Watch Alice press 5-5-5; the CO breaks dial tone on the first digit and collects the number in its digit buffer.
simplifies: Three digits shown instead of seven or ten; inter-digit timeouts are omitted.
stage:
  nodes:
    phone: {at: [40, 120], kind: phone, label: "Alice (Touch-Tone)"}
    co: {at: [460, 120], kind: exchange, label: "CO digit receiver"}
  links:
    - {phone-co: "Tip & Ring"}
tables:
  "CO digit buffer":
    columns: [step, tones, "buffer"]
    rows:
      - [dial tone, "350 + 440 Hz", "(empty)"]
simulate:
  - caption: "Alice presses '5' (770 Hz + 1336 Hz). The moment the CO hears the first valid DTMF pair, it cuts off dial tone and stores '5'."
    send:
      - {from: phone, to: co, label: "DTMF '5'", color: "#1c7ed6", pdu: {proto: ITU-T Q.23 DTMF, Key: "5", Low: "770 Hz", High: "1336 Hz"}}
    tables: {"CO digit buffer": {set: [["digit 1", "770 + 1336 Hz", "5"]]}}
  - caption: "Alice presses '1' (697 Hz + 1209 Hz). Each key press only needs tens of milliseconds, so dialling is far faster than 10 pps rotary pulses."
    send:
      - {from: phone, to: co, label: "DTMF '1'", color: "#1c7ed6", pdu: {proto: ITU-T Q.23 DTMF, Key: "1", Low: "697 Hz", High: "1209 Hz"}}
    tables: {"CO digit buffer": {set: [["digit 2", "697 + 1209 Hz", "51"]]}}
  - caption: "Alice presses '#' (941 Hz + 1477 Hz) or completes the expected digit length. The CO hands the collected number to call routing."
    send:
      - {from: phone, to: co, label: "DTMF '#'", color: "#2b8a3e", pdu: {proto: ITU-T Q.23 DTMF, Key: "#", Low: "941 Hz", High: "1477 Hz"}}
    tables: {"CO digit buffer": {set: [["complete", "941 + 1477 Hz", "51# -> route"]]}}
    ports: {co:phone: {text: "routing", tone: ok}}
```

```quiz
question: "Why did DTMF designers pick eight seemingly odd frequencies (697, 770, 852, 941, 1209, 1336, 1477, 1633 Hz) instead of round multiples like 500, 1000, 1500, 2000 Hz?"
choices:
  - text: "So no frequency is a harmonic of another, making it very unlikely for human voice or noise to falsely trigger a digit"
    correct: true
    why: "Human speech contains strong harmonics (multiples of a fundamental pitch). Non-harmonic pairs let the receiver reject speech and accept real keypad presses."
  - text: "Because copper cables cannot carry exact multiples of 100 Hz"
    why: "Copper loops pass the entire 300–3400 Hz voice band smoothly; the choice was about avoiding harmonic false triggers."
  - text: "So rotary dials could generate the same tones automatically"
    why: "Rotary dials interrupt DC current mechanically and do not generate DTMF tones."
```

## Ringing voltage, cadence and ring trip

When a call arrives for Bob, his handset is on-hook, so his DC circuit is open. How does the CO
make his phone ring?

Inside Bob's phone, the ringer sits behind a capacitor. The capacitor blocks DC (the −48 V) but
passes low-frequency AC. To ring the phone, the CO adds roughly **90 Vrms AC at 20 Hz** on top of the
−48 V DC feed. (Vrms means volts "root mean square", the usual way to state an AC voltage.) That is
the North American value; 25 Hz is common in Europe. The ringing comes in a repeating **cadence**:
in North America, **2 seconds on, 4 seconds off**.

Meanwhile, the CO plays a separate, gentle **ringback tone** to Alice, so she knows Bob's phone is
ringing. In North America it is 440 Hz + 480 Hz. Ringback is not the ringing voltage on Bob's line.

The instant Bob lifts his handset, his hook switch closes the DC path. DC loop current (~23 mA)
starts to flow right through the ringing signal. The CO detects that current; this is **ring trip**.
Within a fraction of a second it cuts off the 90 Vrms ringing, which protects Bob's ear and the
phone. Then it connects Alice's and Bob's voice paths.

```show
title: "Ringing, cadence and ring trip when Bob answers"
text: Follow the AC ringing voltage and DC loop current on Bob's line from idle through answer.
simplifies: North American 90 Vrms 20 Hz ringing and 2 s on / 4 s off cadence shown; European lines typically use 25 Hz and different cadences.
stage:
  nodes:
    co: {at: [40, 120], kind: exchange, label: "CO line card (FXS)"}
    bob: {at: [460, 120], kind: phone, label: "Bob's phone (FXO)"}
  links:
    - {co-bob: "Tip & Ring"}
tables:
  "Bob's line state":
    columns: [phase, "AC ringing", "DC loop current", status]
    rows:
      - [idle, "0 V", "0 mA", on-hook]
simulate:
  - caption: "Incoming call arrives. The CO applies ~90 Vrms at 20 Hz for 2 seconds. AC passes through Bob's ringer capacitor and rings the bell."
    send:
      - {from: co, to: bob, label: "90 Vrms 20 Hz (2 s ON)", color: "#1c7ed6", pdu: {proto: POTS ringing, Voltage: "~90 Vrms AC", Freq: "20 Hz", Cadence: "2 s ON / 4 s OFF"}}
    tables: {"Bob's line state": {set: [[ring burst 1, "90 Vrms 20 Hz", "0 mA DC", ringing]]}}
    ports: {co:bob: {text: "ringing ON", tone: warn}}
  - caption: "Cadence silent interval: the CO turns AC ringing off for 4 seconds while still monitoring for DC current."
    tables: {"Bob's line state": {set: [[silent interval, "0 V", "0 mA DC", "waiting (4 s)"]]}}
    ports: {co:bob: {text: "4 s silence", tone: info}}
  - caption: "During the next ring burst, Bob lifts his handset. DC loop current (~23 mA) suddenly flows — triggering ring trip."
    send:
      - {from: bob, to: co, label: "DC ~23 mA (ring trip)", color: "#2b8a3e", pdu: {proto: POTS loop, Event: "Ring trip", Current: "~23 mA DC"}}
    tables: {"Bob's line state": {set: [[ring trip, "0 V (cut off)", "~23 mA DC", answered]]}}
  - caption: "The CO immediately removes the 90 Vrms AC ringing and cuts through the two-way voice path."
    send:
      - {from: co, to: bob, label: "two-way voice", color: "#e8590c"}
    ports: {co:bob: {text: "talking", tone: ok}}
```

## The two-wire to four-wire hybrid and where echo comes from

Your local loop uses **two wires** to carry both directions of speech at once (full duplex over
one copper pair). Inside the digital network, transmit and receive must travel on **separate
paths**. So must they on any long-distance trunk with amplifiers or digital encoders. This is
called **four-wire**: two wires (or one channel) to transmit, and two wires (or one channel) to
receive.

At the CO line card, a **two-wire to four-wire hybrid** joins those two worlds. Its job is simple to
state:

- send far-end speech from the 4-wire **receive** path out onto Bob's 2-wire loop;
- send *only* Bob's voice from the 2-wire loop onto the 4-wire **transmit** path.

To do that, the hybrid uses an internal **balancing impedance** that copies the electrical impedance
of Bob's copper loop. Here is the catch. Every local loop differs in length, wire gauge,
temperature and bridged taps. So a fixed balancing network **never matches perfectly**. A small
part of Alice's voice leaks across Bob's hybrid, from the receive path into the transmit path. It
travels back to Alice's ear as **hybrid echo**.

```show
title: "How an imperfectly balanced 2-wire/4-wire hybrid creates echo"
text: Trace Alice's voice arriving at Bob's Central Office hybrid, leaking across the impedance mismatch, and returning to Alice.
simplifies: One hybrid shown at Bob's end; in reality both ends have hybrids, and networks add echo control when the one-way delay passes about 25 ms (ITU-T G.131).
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "Alice (talker)"}
    net: {at: [210, 120], kind: cloud, label: "4-wire core"}
    hyb: {at: [380, 120], icon: "M4 8h10l6 4-6 4H4M14 12h6", label: "Bob's CO hybrid"}
    bob: {at: [550, 120], kind: phone, label: "Bob (2-wire loop)"}
  links:
    - alice-net
    - {net-hyb: "4-wire Tx/Rx"}
    - {hyb-bob: "2-wire loop"}
tables:
  "signal at Bob's hybrid":
    columns: [signal, path, result]
    rows:
      - ["Alice's voice", "4-wire Rx -> 2-wire", "delivered to Bob"]
simulate:
  - caption: "Alice speaks. Her voice travels across the 4-wire core network on the receive path to Bob's Central Office hybrid."
    send:
      - {path: [alice, net, hyb], label: "Alice's voice (Rx)", color: "#1c7ed6"}
  - caption: "The hybrid passes Alice's voice onto Bob's 2-wire copper loop so Bob hears her clearly."
    send:
      - {from: hyb, to: bob, label: "to Bob's ear", color: "#2b8a3e"}
  - caption: "Because Bob's copper loop impedance does not match the hybrid's balancing network perfectly, a fraction of Alice's voice leaks into the 4-wire transmit path and reflects back to Alice as echo."
    send:
      - {path: [hyb, net, alice], label: "leaked echo (Tx)", color: "#c92a2a", pdu: {proto: Hybrid reflection, Cause: "Impedance mismatch", Effect: "Talker echo"}}
    tables: {"signal at Bob's hybrid": {set: [["reflected energy", "Rx -> Tx leak", "returns to Alice"]]}}
    ports: {hyb:net: {text: "echo leak", tone: bad}}
```

On a short local call in the Public Switched Telephone Network (PSTN), that reflection returns in a
few milliseconds. Your brain blends it with normal sidetone (the bit of your own voice you hear in
the earpiece) and never notices. Now let the call cross a continent, a satellite link or a Voice over
Internet Protocol (VoIP) gateway. Each adds tens of milliseconds of round-trip delay. The same small
reflection becomes a distracting echo. That is why carriers and VoIP gateways run digital **echo
cancellers**.

## Loading coils and loop length

Copper wire has two properties that matter here:

- **Resistance** limits DC loop current on long runs.
- **Capacitance** between the two wires drains the higher voice frequencies.

On shorter town loops, ordinary unloaded twisted pair carries 300–3400 Hz speech cleanly. Rural
loops can run beyond roughly 18,000 feet (~5.5 km). On those, carriers added **H88 loading coils**:
88 mH inductors wired in series every **6,000 feet**. The first coil typically sat 3,000 feet from
the CO.

The coils flattened voice-band loss and stretched analogue reach. But they also cut off sharply just
above 3.4–4 kHz, like a low-pass filter. That did no harm to POTS. Decades later, Digital Subscriber
Line (DSL) broadband arrived. Technicians had to find and remove every loading coil on a pair before
its high-frequency data could pass.

```quiz
question: "How does a Central Office know to stop sending 90 Vrms 20 Hz ringing voltage the moment a called subscriber picks up?"
choices:
  - text: "Lifting the handset closes the DC path so loop current flows, triggering ring trip at the CO line card"
    correct: true
    why: "The ringer capacitor only passes AC while on-hook; going off-hook closes the DC circuit, and the CO senses that DC current to cut off ringing immediately."
  - text: "The phone sends a special DTMF tone back to the Central Office"
    why: "Standard POTS phones do not send DTMF on answer; ring trip is purely a DC loop-current detection."
  - text: "The 90 Vrms ringing always stops after exactly one 2-second burst regardless of answer"
    why: "Ringing repeats its 2 s on / 4 s off cadence until either ring trip occurs or the caller hangs up."
```

```quiz
question: "Why does hybrid echo become noticeable on long-distance and VoIP calls when the same local loop had no audible echo on a call across town?"
choices:
  - text: "The hybrid leaks energy on both calls, but longer round-trip delay separates the reflection from the talker's own speech"
    correct: true
    why: "A reflection arriving within a few milliseconds blends into normal sidetone; once round-trip delay reaches tens of milliseconds, the human ear hears it as distinct echo."
  - text: "Local calls do not use a two-wire to four-wire hybrid"
    why: "Every modern digital Central Office converts every 2-wire analogue line through a hybrid onto its 4-wire digital line card."
  - text: "VoIP codecs amplify 20 Hz ringing voltage into echo"
    why: "Ringing voltage is removed at ring trip before voice begins; echo comes from impedance mismatch at the hybrid (or acoustic coupling at a speakerphone)."
```

## Check your understanding

1. Why does a POTS Central Office feed **negative** 48 V DC instead of positive 48 V DC?

   <details class="deeper"><summary>Answer</summary>

   Keeping the copper conductors negative with respect to earth ground provides cathodic protection,
   reducing electrolytic corrosion when underground cables are exposed to moisture.

   </details>

2. What is the electrical difference on Tip and Ring between an on-hook idle phone and an off-hook phone?

   <details class="deeper"><summary>Answer</summary>

   On-hook is an open DC circuit: roughly −48 V DC sits across the pair with ~0 mA of current.
   Off-hook closes the loop: roughly 20–23 mA (or more) of DC current flows and voltage across the
   phone drops to roughly 6–12 V DC.

   </details>

3. Why does a caller hear ringback tone even though Bob's phone is being driven by 90 Vrms at 20 Hz?

   <details class="deeper"><summary>Answer</summary>

   The 90 Vrms 20 Hz ringing voltage is only applied to Bob's local loop to drive his bell. The
   Central Office generates a separate, low-level audible ringback tone (440 Hz + 480 Hz in North
   America) toward Alice's ear.

   </details>

## Where you'll see this

- `pstn-reading-digital-voice-and-tdm`: what happens right after the hybrid inside the Central
  Office line card, where that 300–3400 Hz analogue voice is sampled into a 64 kbit/s digital stream.
- `pstn-reading-t1-and-e1`: how channel banks bundle 24 or 30 of these analogue voice channels onto
  a single digital trunk.
- **In VoIP:** Analogue Telephone Adapters (ATAs) and FXS/FXO voice gateways recreate −48 V battery,
  ringing, ring trip, hybrids and echo cancellation for legacy phones, while DTMF digits travel in
  Real-time Transport Protocol (RTP) telephone-event packets (Request for Comments (RFC) 4733), covered in
  `voip-reading-voice-over-ip-basics` and `voip-reading-sdp-and-rtp`.

## Reference

- [ITU-T Recommendation Q.23](https://www.itu.int/rec/T-REC-Q.23): Technical features of push-button telephone sets (the 4×4 DTMF frequency grid: 697/770/852/941 Hz and 1209/1336/1477/1633 Hz)
- [ITU-T Recommendation Q.24](https://www.itu.int/rec/T-REC-Q.24): Multifrequency push-button signal reception
- [Plain old telephone service (summary of North American values; the primary source is Telcordia GR-506)](https://en.wikipedia.org/wiki/Plain_old_telephone_service): −48 V DC talk battery, ~20–23 mA nominal loop current, ~90 Vrms 20 Hz ringing, 2 s on / 4 s off cadence, 350 + 440 Hz dial tone
- [Precise Tone Plan](https://en.wikipedia.org/wiki/Precise_Tone_Plan): North American dial tone 350 + 440 Hz and ringback 440 + 480 Hz
- [H88 loading coil specification (88 mH at 6,000 ft spacing)](https://en.wikipedia.org/wiki/Loading_coil): voice-band attenuation flattening and ~3.4–4 kHz cutoff
- [ITU-T Recommendation G.131](https://www.itu.int/rec/T-REC-G.131): talker echo and when echo control is needed
- [Foreign exchange service: FXS and FXO](https://en.wikipedia.org/wiki/Foreign_exchange_service_(telecommunications))
- [RFC 4733](https://www.rfc-editor.org/rfc/rfc4733): RTP Payload for DTMF Digits, Telephony Tones, and Telephony Signals
