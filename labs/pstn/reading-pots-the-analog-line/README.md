# POTS: how the analog telephone line works

## Introduction

**What it is.** Plug a classic desk phone into a wall jack, and it works even when the building's mains power is
out. **Plain Old Telephone Service (POTS)** needs only two copper wires, called **Tip** and
**Ring**. Over them it powers the handset, notices when you pick up, hears the digits you dial,
rings a loud bell, and carries speech both ways at once.

**Where it came from.** The first lesson, `pstn-reading-a-history-of-telephony`, told how the
telephone exchange gave each subscriber one pair of wires to a central building instead of a wire to
every other phone. `pstn-reading-how-the-phone-network-works` followed that pair, the local loop,
into the switching hierarchy. This lesson stays on the pair itself: the battery the central office
puts on it, the bell the switch rings over it, and speech carried both ways on the same two wires.

**Where this lesson fits.** This is the third lesson of the telephone network (PSTN) module. It opens up that copper pair:

- the voltages and currents on the line;
- how numbers are dialed;
- how ringing stops the instant you answer;
- why the boundary between your two-wire line and the four-wire core network creates echo.

The next lesson, `pstn-reading-digital-voice-and-tdm`, follows the voice from the line card into the
digital network.

## Before you start

This lesson assumes the previous one: the local loop, the central office where it ends, and the switches
behind it. You should also know what voltage, current and resistance are, and the difference between
direct current (DC) and alternating current (AC).

## Concepts for this lesson

These are the terms the lesson uses. Each section below explains them in more depth.

- **POTS:** traditional analog phone service over one twisted pair of copper wires, from a
  Central Office (CO), the phone company's local building.
- **Talk battery (−48 V DC):** a direct current (DC) voltage from the CO's backup battery banks.
  It powers your phone and lets the CO sense whether the handset is up.
- **On-hook and off-hook:** on-hook means the handset is down. The circuit is open, and no DC current
  flows. Off-hook means the handset is lifted. The circuit is closed, and DC loop current flows.
- **Dual-Tone Multi-Frequency (DTMF):** push-button dialing. Each key sends one low tone and one
  high tone at the same time. Recommendation Q.23 of the International Telecommunication Union
  Telecommunication Standardization Sector (ITU-T) defines it.
- **Ring trip:** during ringing, the CO notices DC off-hook current. It cuts off the high-voltage
  alternating current (AC) ringing signal at once.
- **Two-wire to four-wire hybrid:** a circuit that splits one copper pair carrying both directions
  (2-wire) into separate transmit and receive paths (4-wire) inside the network.
- **Hybrid echo:** far-end speech that leaks across a poorly balanced hybrid, from the receive path
  into the transmit path, and returns to the speaker.
- **Loading coil:** an inductor placed in series on long copper loops to reduce voice-band loss.
  The common H88 loading coil is 88 mH, placed every 6,000 feet.

## The POTS line state machine

Every analog line moves through a small set of electrical states. The phone's hook switch and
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
  DialTone --> Dialing: "first digit (pulse or DTMF)"
  Dialing --> Connected: "far end answers"
  OnHookIdle --> Ringing: "incoming call (~90 Vrms 20 Hz AC)"
  Ringing --> Connected: "ring trip (callee lifts handset)"
  Connected --> OnHookIdle: "hang up (0 mA)"
```

```show
title: "One line, every state: idle, dial tone, a call out and a call in"
text: "Step through the state machine above on one line between Bob's phone and the CO line card (the FXS side)."
simplifies: "One line and one CO; the digits, the far end and the talk path are drawn as single steps. The values are this lesson's North American ones (−48 V battery, about 20 mA, 90 Vrms 20 Hz ringing)."
stage:
  nodes:
    bob: {at: [40, 130], kind: rotary, label: "Bob's phone"}
    co: {at: [320, 130], kind: exchange, label: "CO line card (FXS)"}
  links: [bob-co]
tables:
  "Line state":
    columns: [state, DC on the pair, loop current]
    rows: [["On-hook idle", "−48 V", "0 mA"]]
simulate:
  - caption: "On-hook idle: the CO holds −48 V on the pair and no current flows, because the hook switch is open."
    ports: {co:bob: {text: "−48 V, 0 mA", tone: muted}}
  - caption: "Bob lifts the handset. The hook switch closes the loop, about 20 mA flows, the line card sees it and sends dial tone."
    send:
      - {from: co, to: bob, label: "dial tone"}
    ports: {co:bob: {text: "loop closed, ~20 mA", tone: ok}}
    tables: {"Line state": {set: [["Dial tone", "battery on a closed loop", "about 20 mA or more"]]}}
  - caption: "He dials. The first digit, rotary pulses or a DTMF tone pair, stops the dial tone; the CO collects the rest and connects the call. He talks, hangs up, and the current drops to 0 mA: back to idle."
    send:
      - {from: bob, to: co, label: "digits (pulse or DTMF)"}
    tables: {"Line state": {set: [["Connected, then on-hook", "closed, then open", "flows, then 0 mA"]]}}
  - caption: "An incoming call: the CO puts about 90 Vrms of 20 Hz AC on the idle line. The ringer's capacitor passes the AC, so the bell rings, but no DC flows."
    send:
      - {from: co, to: bob, label: "ringing, ~90 Vrms 20 Hz", color: "#e8590c"}
    ports: {co:bob: {text: "ringing", tone: warn}}
    tables: {"Line state": {set: [["Ringing", "AC on the idle line", "no DC"]]}}
  - caption: "What you end with: Bob answers, DC loop current flows again, and the line card trips the ringing at once and connects the call. Every state is told apart by voltage and current alone."
    ports: {co:bob: {text: "ring trip, connected", tone: ok}}
    tables: {"Line state": {set: [["Connected", "closed loop", "flows"]]}}
```

## Talk battery, loop current and dial tone

Inside the CO sits a room full of −48 V DC battery banks, backed up by generators. Why
**negative** 48 volts, measured against earth ground? Buried copper cables always meet moisture.
Keeping the wires negative to ground reduces the electrolytic corrosion that would otherwise eat
through the copper: any leakage current to ground then deposits copper onto the wires rather than
carrying it away. This is called cathodic protection.

When your phone is **on-hook** (hung up), a switch inside it holds the DC path open. You would
measure roughly −48 V DC across Tip and Ring, and essentially **0 mA** of current.

When you lift the handset (**off-hook**), the hook switch closes the circuit through the phone. DC
**loop current** flows through the copper pair at once. How much depends on the length of the loop
and on the phone: a University of British Columbia course note gives typical off-hook currents of
**20 to 120 mA**, and puts the CO's detection threshold on the order of 6 to 25 mA. Most of the
battery voltage is now dropped across the CO's current-limiting resistors (400 to 800 ohms) and the
copper, so the voltage left across the phone is well below 48 V.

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
  - caption: "Alice lifts the handset (off-hook). The phone closes the DC loop and loop current, 20 mA or more, flows through the CO line card."
    send:
      - {from: phone, to: co, label: "loop closed (20+ mA)", color: "#1c7ed6", pdu: {proto: POTS loop, Event: "Off-hook", Current: "20 mA or more DC"}}
    tables: {"electrical state on Tip & Ring": {set: [[off-hook, "well below 48 V", "20 mA or more", "awaiting tone"]]}}
    ports: {phone:co: {text: "off-hook", tone: info}}
  - caption: "The CO senses the loop current, attaches a digit receiver, and sends dial tone (350 Hz + 440 Hz) back down the same pair."
    send:
      - {from: co, to: phone, label: "dial tone (350+440 Hz)", color: "#2b8a3e", pdu: {proto: Call progress, Tone: "Dial tone", Freq: "350 + 440 Hz"}}
    tables: {"electrical state on Tip & Ring": {set: [[dial tone, "well below 48 V", "20 mA or more", "350 + 440 Hz"]]}}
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

## Dialing: rotary pulses and the 4×4 DTMF grid

Once the CO sends dial tone, it waits for the caller's digits. POTS supports two ways of dialing
on the same copper pair.

### 1. Rotary (pulse) dialing

As the spring-loaded wheel spins back, a rotary dial briefly **breaks** (opens) the DC loop, at
**10 pulses per second (pps)**. Dialing `3` breaks the loop three times; dialing `0` breaks it ten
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

### What the digit receiver checks (ITU-T Q.24)

The keypad and the CO's receiver are specified separately. Q.23 tells the phone what to send: each
tone within ±1.8% of its nominal frequency, and harmonics and intermodulation products at least
20 dB below the two tones. Q.24 tells the exchange how to listen. Its first rule is strict: a valid
digit has **one and only one** frequency from the low group and **one and only one** from the high
group, present at the same time. Two low tones, or a low tone alone, is not a digit.

The rest is timing, because time is the receiver's best defense against speech. Q.24 lists the
values that several administrations adopted. AT&T's column, for example, reads:

- accept a tone whose frequency is within 1.5% of nominal;
- accept a digit that lasts at least 40 ms, and ignore one shorter than 23 ms;
- treat a gap of up to 10 ms inside a tone as a break in transmission, not as two key presses;
- recognize a pause between digits of at least 40 ms;
- keep up with digits as fast as one every 93 ms.

The 10 ms rule matters on a noisy line. A crackle that interrupts a tone for a few milliseconds
would otherwise register the key twice. Q.24 names that failure: "double-registration".

```show
title: "DTMF digit collection at the Central Office"
text: "Watch Alice press 5, 1 and #; the CO breaks dial tone on the first digit and collects the number in its digit buffer."
simplifies: "Two digits and # shown instead of a seven- or ten-digit number; inter-digit timeouts are omitted."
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
  - caption: "Alice presses '1' (697 Hz + 1209 Hz). Each key press only needs tens of milliseconds, so dialing is far faster than 10 pps rotary pulses."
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

The instant Bob lifts his handset, his hook switch closes the DC path. DC loop current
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
  - caption: "During the next ring burst, Bob lifts his handset. DC loop current suddenly flows — triggering ring trip."
    send:
      - {from: bob, to: co, label: "DC loop current (ring trip)", color: "#2b8a3e", pdu: {proto: POTS loop, Event: "Ring trip", Current: "20 mA or more DC"}}
    tables: {"Bob's line state": {set: [[ring trip, "0 V (cut off)", "20 mA or more DC", answered]]}}
  - caption: "The CO immediately removes the 90 Vrms AC ringing and cuts through the two-way voice path."
    send:
      - {from: co, to: bob, label: "two-way voice", color: "#e8590c"}
    ports: {co:bob: {text: "talking", tone: ok}}
```

## Loop start, ground start and glare

Everything so far describes **loop start** signaling, the kind on almost every home line. The phone
seizes the line by closing the loop; the CO announces a call by ringing. That works well for one
person and one phone. It works badly when the far end is a machine that places many calls, such as
a company's Private Branch Exchange (PBX) on a trunk line from the CO.

The trouble is called **glare**: the CO starts a call toward the line, and the other end tries to
make a call on the same line before it has noticed the ring. Look at the cadence above and you can
see the window. Ringing is 2 seconds on, 4 seconds off. If the CO picks the line at the start of a
silent interval, the line can look idle for seconds. A PBX that seizes it then gets, instead of dial
tone, a caller who was trying to reach someone else.

**Ground start** closes that window by marking a seizure at once, with a ground on one wire, before
any ringing. Hewlett Packard Enterprise (HPE) documentation for its FXS and FXO interfaces sets
out the steps:

- **Idle:** the FXO end's ring lead is connected to neither tip nor ground, and the FXS end's tip
  is not grounded.
- **Outgoing call from the FXO (the PBX):** the FXO grounds the ring lead. The FXS (the CO)
  responds by grounding its tip lead, and the FXO then closes the loop between tip and ring.
- **Incoming call from the FXS (the CO):** the FXS grounds its tip and puts ringing voltage on the
  ring lead. The FXO has 100 ms to respond to the grounded tip; it answers by closing the loop.

Because the tip ground appears the moment the CO takes the line, the PBX sees "this line is
taken" right away instead of waiting for a ring burst. The same document states the purpose plainly:
ground start is used to minimize the chance of glare.

Ground start fixes a second problem: knowing when the far end hung up. Cisco's documentation for
its FXO ports explains that on loop start the port expects the switch to tell it when to hang up,
and plain loop start gives it no such signal. The result can be ports that stay busy after the
caller is gone. Ground start gives a clear one: the switch removes the ground. On loop start lines,
gateways fall back on other cues that Cisco lists: **power denial** (an interruption of the line
voltage lasting at least 350 ms), **battery reversal** at answer and again at disconnect, or
listening for the PBX's busy or reorder tone.

The two methods are not compatible. Both ends must be set to the same one, which is why voice
gateway ports have a setting for it.

```show
title: "Loop start glare, and how ground start prevents it"
text: "A PBX trunk on one line from the CO. First both ends seize it at once on loop start, then the same moment on ground start."
simplifies: "One trunk line; the PBX's line-hunting, battery polarity and the CO's ringing generator are left out. Steps follow HPE's FXS/FXO description; the 2 s / 4 s cadence is this lesson's."
stage:
  nodes:
    pbx: {at: [40, 140], kind: pbx, label: "PBX (FXO)"}
    co: {at: [460, 140], kind: exchange, label: "CO line card (FXS)"}
    caller: {at: [680, 140], kind: phone, label: "outside caller"}
  links:
    - {pbx-co: "trunk line"}
    - co-caller
tables:
  "the trunk line":
    columns: [signaling, "CO end", "PBX end"]
    rows: [["loop start", "idle", "idle"]]
simulate:
  - caption: "Loop start. An outside caller dials the PBX. The CO picks the trunk, but it is in a 4-second silent part of the ring cadence: nothing on the line shows it is taken."
    send:
      - {from: caller, to: co, label: "call for the PBX", color: "#1c7ed6"}
    tables: {"the trunk line": {set: [["loop start", "seized, silent", "looks idle"]]}}
    ports: {co:pbx: {text: "4 s silence", tone: warn}}
  - caption: "In that window a PBX user dials out, and the PBX closes the loop to seize the same line. It hears no dial tone, just the outside caller: glare."
    send:
      - {from: pbx, to: co, label: "loop closed (seize)", color: "#c92a2a"}
    tables: {"the trunk line": {set: [["loop start", "call in", "call out: glare"]]}}
    ports: {pbx:co: {text: "glare", tone: bad}}
  - caption: "Ground start, same moment. The CO seizes by grounding tip at once and then applies ringing. The PBX sees the tip ground and has 100 ms to answer by closing the loop."
    send:
      - {from: co, to: pbx, label: "tip grounded", color: "#2b8a3e", pdu: {proto: Ground start, Seize: "FXS grounds tip", Then: "ringing on ring lead", FXO reply: "within 100 ms"}}
    tables: {"the trunk line": {set: [["ground start", "tip grounded", "sees seizure"]]}}
    ports: {co:pbx: {text: "taken", tone: ok}}
  - caption: "An outgoing call on ground start: the PBX grounds the ring lead, the CO grounds tip in reply, and only then does the PBX close the loop. What you end with: each side sees the other's seizure before either commits, so glare is rare, and removing the ground also signals hang-up."
    send:
      - {from: pbx, to: co, label: "ring grounded", color: "#1c7ed6"}
      - {from: co, to: pbx, label: "tip grounded", color: "#2b8a3e", at: 0.5}
    tables: {"the trunk line": {set: [["ground start", "tip grounded", "loop closed"]]}}
```

```quiz
question: "Why is ground start preferred over loop start for PBX trunks?"
choices:
  - text: "The CO marks a seizure at once by grounding tip, so the PBX sees the line is taken before it tries to use it, and removing the ground signals disconnect"
    correct: true
    why: "HPE's FXS/FXO documentation says ground start is used to minimize glare and gives the FXO 100 ms to respond to the grounded tip; Cisco's FXO disconnect note lists removing the ground as ground start's disconnect signal."
  - text: "Ground start lines need no battery from the CO"
    why: "Both methods use the CO's battery for loop current; ground start adds a ground on tip or ring to signal seizure."
  - text: "Ground start lets a PBX and a CO use different signaling on the same trunk"
    why: "Cisco's documentation stresses that loop start and ground start are not compatible: both ends must use the same."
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
temperature and bridged taps (extra wire left connected to the pair, [Bridged tap, Wikipedia](https://en.wikipedia.org/wiki/Bridge_tap)). So a fixed balancing network
**never matches perfectly**. A small part of Alice's voice leaks across Bob's hybrid, from the receive path into the transmit path. It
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

### Satellites and the first echo cancellers

Communication satellites made echo far worse. On a satellite circuit, a
1966 Bell Labs patent noted, the delay may be several hundred milliseconds, so a talker hears a
clear copy of their own words long after speaking them. The usual fix then was an **echo
suppressor**, which cut off the return path while one person was talking. The same patent called
such devices inadequate for long-delayed echoes.

Two Bell Labs engineers proposed a different approach in that patent: **don't block the return path; learn the echo and
subtract it**. An adaptive filter watches the speech going out to the hybrid, builds a replica of
the echo that leaks back, and subtracts that replica from the return signal.

Whatever is left over is used to correct the filter, so it keeps adapting as the loop changes. Both
directions stay open the whole time. The digital echo cancellers in carrier switches and VoIP gateways are
built on the same idea.

```show
title: "Echo on a long-delay circuit: suppress it or cancel it"
text: Step through Alice's echo coming back over a satellite path, then a canceller removing it.
simplifies: One hybrid, at Bob's end, and one canceller in front of it; real circuits have hybrids and cancellers at both ends, and the filter's adaptation is shown as a single step.
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: Alice}
    co1: {at: [220, 120], kind: exchange, label: "Alice's CO"}
    sat: {at: [420, 40], icon: "🛰", label: satellite link}
    co2: {at: [620, 120], kind: exchange, label: "Bob's CO + hybrid"}
    bob: {at: [800, 120], kind: phone, label: Bob}
  links: [alice-co1, co1-sat, sat-co2, co2-bob]
simulate:
  - caption: "Alice speaks. Her voice crosses the satellite path to Bob's CO, where the hybrid puts it onto Bob's two-wire loop."
    send:
      - {path: [alice, co1, sat, co2, bob], label: "Alice's voice", color: "#1c7ed6"}
  - caption: "A little of Alice's voice leaks across Bob's imperfect hybrid and travels all the way back. On a satellite circuit it reaches her several hundred milliseconds later: a clear echo."
    send:
      - {path: [co2, sat, co1, alice], label: echo, color: "#c92a2a"}
    ports: {alice:co1: {text: hears echo, tone: bad}}
  - caption: "An echo suppressor blocks the return path while Alice talks. The 1966 patent calls that inadequate for such long delays."
    links: {sat:co2: blocked}
    ports: {co2:sat: {text: suppressor, tone: warn}}
  - caption: "The 1966 echo canceller leaves both paths open. It learns the echo from Alice's own outgoing speech and subtracts its replica, so Alice hears Bob, not herself. Cancellers in switches and VoIP gateways build on the same idea."
    links: {sat:co2: up}
    send:
      - {path: [bob, co2, sat, co1, alice], label: "Bob, echo removed", color: "#2b8a3e"}
    ports: {co2:sat: {text: canceller, tone: ok}, alice:co1: {text: no echo, tone: ok}}
```

<details class="deeper"><summary>Going deeper: who patented the echo canceller</summary>

John L. Kelly, Jr. and Benjamin F. Logan, Jr. of Bell Telephone Laboratories filed
their patent on the self-adaptive echo canceller in October 1966. It was granted as US patent 3,500,000
in 1970 ([US patent 3,500,000](https://patents.google.com/patent/US3500000A/en)).

</details>

## Inside a network echo canceller (ITU-T G.168)

The adaptive canceller became a standard. ITU-T Recommendation G.165 specified network echo
cancellers, and G.168 is the current one. G.131 says when a network needs them: echo control
devices on any connection whose one-way talker echo path takes more than **25 ms**.

G.168 defines an echo canceller as a device in the **4-wire** part of a circuit that reduces echo
by subtracting an estimate of it. It sits facing one hybrid, the **canceled end**, and it has four
ports. Far-end speech enters at **Rin** (receive in) and leaves at **Rout** toward the hybrid.
Whatever comes back from the hybrid enters at **Sin** (send in): the near talker's voice plus the
echo. The cleaned signal leaves at **Sout** (send out).

Inside, four parts work together:

- **The echo estimator** keeps a model of the echo path's impulse response (what comes back after one
  very short click) in its **H register**. It runs the speech going out at Rin through that model to predict the echo.
- **The subtractor** takes that prediction away from the Sin signal. G.168 calls the reduction it
  achieves the **echo return loss enhancement (ERLE)**.
- **Adaptation**, or **convergence**, keeps adjusting the model while far-end speech flows, so the
  canceller follows the line as it changes.
- **The non-linear processor (NLP)** handles what is left. It suppresses signals below a threshold,
  removing the faint residual echo, and passes louder ones, such as the near talker's speech.
  Speech with background noise followed by dead silence is annoying, so G.168 lets the NLP insert
  **comfort noise** in the quiet intervals instead.

Two quantities describe how hard the job is. The **echo return loss (ERL)** is how much the hybrid
and the line already weaken the signal from Rout back to Sin. G.168's tests use an ERL of at least
**6 dB**, and note that 6 dB is a typical worst case for most networks. The **echo path delay** is
how long the echo takes to come back from Rout to Sin. A canceller's **echo path capacity** is the
longest delay it is designed to handle.

**What goes wrong.**

- **Echo beyond the tail.** If the echo returns later than the canceller's echo path capacity, the
  model has no place to put it, and that part of the echo passes through.
- **Double-talk.** G.168 defines it as signals at Rin and at the near end at the same time: both
  people talking. Now Sin holds the near talker's voice as well as the echo, and a canceller that
  kept adapting would learn the wrong thing. G.168 therefore expects a **double-talk detector**
  that operates fast enough to prevent large divergence of the model, but is not so sensitive that
  echo alone sets it off.
- **Fax and modem calls.** A canceller built for speech can harm some data signals. So G.168 asks for
  a **tone disabler**. A **2100 Hz tone with periodic phase reversals** disables the canceller,
  which then passes both directions untouched. A 2100 Hz tone *without* phase reversals leaves the
  canceller on, though it may turn off just the NLP to help fax. The disabler must operate within
  one second and must not release for drop-outs shorter than 100 ms.

```show
title: "One echo canceller, one call: converge, cancel, handle double-talk"
text: "A canceller faces Bob's hybrid. Step through Alice's speech, Bob's echo being learned and removed, both talking at once, and a modem's disabling tone."
simplifies: "One canceller at Bob's end, drawn as its four ports and parts; the canceller at Alice's end, the echo path's real impulse response and the NLP's threshold are left out. Terms and values are ITU-T G.168's."
stage:
  nodes:
    alice: {at: [40, 60], kind: phone, label: "Alice (far end)"}
    est: {at: [300, 60], kind: server, label: "estimator + H register"}
    sub: {at: [300, 220], kind: server, label: "subtractor + NLP"}
    hyb: {at: [560, 140], icon: "M4 8h10l6 4-6 4H4M14 12h6", label: "Bob's hybrid"}
    bob: {at: [760, 140], kind: phone, label: "Bob (canceled end)"}
  links:
    - {alice-est: "Rin"}
    - {est-hyb: "Rout"}
    - {hyb-sub: "Sin"}
    - {sub-alice: "Sout"}
    - est-sub
    - hyb-bob
tables:
  "canceller state":
    columns: [phase, model, "back to Alice"]
    rows: [["call starts", "empty", "echo"]]
simulate:
  - caption: "Alice talks. Her speech enters at Rin and leaves at Rout for Bob's hybrid. Part of it leaks back to Sin as echo; at the 6 dB worst-case ERL that G.168's tests use, the echo is only 6 dB quieter."
    send:
      - {path: [alice, est, hyb, bob], label: "Alice's speech", color: "#1c7ed6"}
      - {from: hyb, to: sub, label: "echo at Sin", color: "#c92a2a", at: 0.6}
    ports: {hyb:sub: {text: "ERL 6 dB", tone: warn}}
  - caption: "The canceller converges: it compares Alice's speech at Rin with what comes back at Sin and builds a model of the echo path in its H register."
    send:
      - {from: est, to: sub, label: "echo estimate", color: "#e8590c", pdu: {proto: G.168 canceller, Model: "H register", Input: "Rin speech", Output: "estimate of echo"}}
    tables: {"canceller state": {set: [["converging", "learning", "echo fading"]]}}
  - caption: "Converged: the subtractor removes the estimate (that is the ERLE), and the NLP suppresses the faint residual, adding comfort noise. Alice hears no echo."
    send:
      - {from: sub, to: alice, label: "residual removed", color: "#2b8a3e"}
    tables: {"canceller state": {set: [["converged", "matches echo path", "no echo"]]}}
    ports: {sub:alice: {text: "clean", tone: ok}}
  - caption: "Double-talk: Bob speaks while Alice does. Sin now holds his voice plus her echo. The double-talk detector stops the model adapting to Bob's voice, and the NLP passes it because it is loud."
    send:
      - {path: [bob, hyb, sub, alice], label: "Bob's voice", color: "#2b8a3e"}
    tables: {"canceller state": {set: [["double-talk", "held, not adapting", "Bob only"]]}}
    ports: {hyb:sub: {text: "double-talk", tone: info}}
  - caption: "A modem sends 2100 Hz with periodic phase reversals. Within one second the tone disabler takes the canceller out: no estimate is subtracted and the NLP is transparent. What you end with: the canceller removes echo for speech and gets out of the way for data."
    send:
      - {path: [bob, hyb, sub, alice], label: "2100 Hz, phase reversals", color: "#868e96"}
    tables: {"canceller state": {set: [["disabled by tone", "not used", "passes as is"]]}}
    ports: {sub:alice: {text: "disabled", tone: muted}}
```

```quiz
question: "In ITU-T G.168, what does the non-linear processor (NLP) of an echo canceller do?"
choices:
  - text: "It suppresses signals below a threshold, such as the faint residual echo left after subtraction, and passes louder signals"
    correct: true
    why: "G.168 clause 3.21 defines the NLP by its suppression threshold: signals below it are suppressed, signals above it are passed."
  - text: "It learns the echo path and stores it in the H register"
    why: "That is the echo estimator's job; G.168 clause 3.17 defines the H register as the store for the echo path model."
  - text: "It detects the 2100 Hz tone that disables the canceller"
    why: "That is the tone disabler (G.168 clause 7); the tone can switch the NLP off, but detecting it is not the NLP's function."
```

## Loading coils and loop length

Copper wire has two properties that matter here:

- **Resistance** limits DC loop current on long runs.
- **Capacitance** between the two wires drains the higher voice frequencies.

On shorter town loops, ordinary unloaded twisted pair carries 300–3400 Hz speech cleanly. Rural
loops can run beyond roughly 18,000 feet (~5.5 km). On those, carriers added **H88 loading coils**:
88 mH inductors wired in series about every **6,000 feet**
([US patent 7,072,385](https://patents.google.com/patent/US7072385), for the loop length and the 88 mH).

The coils flattened voice-band loss and stretched analog reach. But they also formed a
low-pass filter with a pass-band of about 0–4 kHz
([US patent 7,289,610](https://patents.google.com/patent/US7289610)). That did no harm to POTS.
Decades later, Digital Subscriber Line (DSL) broadband arrived. Technicians had to find and remove
every loading coil on a pair before its high-frequency data could pass.

Why should adding inductance help at all? A line passes a signal without distortion when its series
impedance is proportional to its shunt admittance at every frequency: the **Heaviside condition**. On a
telephone pair that meant adding inductance to stop the amplitude and delay distortion ([Loading coil, Wikipedia](https://en.wikipedia.org/wiki/Loading_coil)). The
other way to meet the condition, more leakage between the wires, would also have raised the loss.

<details class="deeper"><summary>Going deeper: where the condition came from</summary>

Oliver Heaviside worked out the condition for a distortionless line in
1887 ([Loading coil, Wikipedia](https://en.wikipedia.org/wiki/Loading_coil), citing his article in The
Electrician, 3 June 1887). The history lesson tells how loading was then proposed and patented.

</details>

Coils placed at intervals only approximate a line loaded all along its length, and the cut-off is
the price of that shortcut. A series inductor makes a low-pass filter, so the loaded loop passes
voice well and attenuates the higher frequencies DSL needs. That is the trade-off the DSL
technicians inherited: the coils, generally placed on loops of about 18,000 feet or longer, must
come out before DSL can run, and removing them is expensive
([Digital subscriber line service over loaded loops, US patent 7,289,610](https://patents.google.com/patent/US7289610)).

```show
title: "A loaded rural loop: fine for voice, a wall for DSL"
text: "A long rural pair with H88 coils about every 6,000 feet. Send voice down it, then DSL."
simplifies: "Three coils and one house; the pair's gauge, bridged taps and the DSL equipment's own reach are left out. The pass-band is the lesson's, about 0–4 kHz (US patent 7,289,610)."
stage:
  nodes:
    co: {at: [40, 130], kind: exchange, label: "CO"}
    c1: {at: [180, 130], icon: "M3 12c1.5-5 3 5 4.5 0s3 5 4.5 0 3 5 4.5 0 3 5 4.5 0", label: "coil 1"}
    c2: {at: [320, 130], icon: "M3 12c1.5-5 3 5 4.5 0s3 5 4.5 0 3 5 4.5 0 3 5 4.5 0", label: "coil 2, +6,000 ft"}
    c3: {at: [460, 130], icon: "M3 12c1.5-5 3 5 4.5 0s3 5 4.5 0 3 5 4.5 0 3 5 4.5 0", label: "coil 3, +6,000 ft"}
    home: {at: [600, 130], kind: rotary, label: "farm"}
  links: [co-c1, c1-c2, c2-c3, c3-home]
simulate:
  - caption: "A call on the loaded loop. The 88 mH coils balance the pair's capacitance, so 300–3400 Hz speech arrives clear at the far end of a loop longer than 18,000 feet."
    send:
      - {path: [co, c1, c2, c3, home], label: "voice 300–3400 Hz", color: "#2b8a3e"}
    ports: {home:c3: {text: "clear speech", tone: ok}}
  - caption: "The carrier turns on DSL on the same pair. Its signal sits far above 4 kHz, and the first coil acts as a low-pass filter: nothing gets past it."
    send:
      - {path: [co, c1], label: "DSL, far above 4 kHz", color: "#c92a2a"}
      - {path: [c1, c2], label: "blocked", color: "#c92a2a", drop: true, at: 0.5}
    ports: {c1:co: {text: "cut off above ~4 kHz", tone: bad}}
  - caption: "What you end with: before the pair can carry DSL, a technician must find and remove every coil on it. A fix for one era's bottleneck became the next era's obstacle."
    ports: {c1:co: {text: "coil to remove", tone: warn}, c2:c1: {text: "coil to remove", tone: warn}, c3:c2: {text: "coil to remove", tone: warn}}
```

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
    why: "Every modern digital Central Office converts every 2-wire analog line through a hybrid onto its 4-wire digital line card."
  - text: "VoIP codecs amplify 20 Hz ringing voltage into echo"
    why: "Ringing voltage is removed at ring trip before voice begins; echo comes from impedance mismatch at the hybrid (or acoustic coupling at a speakerphone)."
```

## Summary

- The CO feeds −48 V to the line and reads its state from the current: no DC flows on-hook, and lifting the handset closes the loop.
- A rotary dial breaks the loop once per unit; a DTMF key sends one low and one high tone, so digits are faster and can cross a connected call.
- A DTMF receiver accepts exactly one tone from each group and checks how long they last, which keeps speech from being read as digits.
- Ringing is AC on an open DC circuit; when the callee answers, DC flows and the CO trips the ringing.
- On loop start both ends can seize the line at once (glare); ground start marks the seizure immediately and also signals hang-up.
- A hybrid's balancing network never matches the loop perfectly, so some far-end speech leaks back, and a long delay turns that leak into audible echo.
- An echo canceller learns the echo path and subtracts its estimate; it holds its model during double-talk and switches off for a 2100 Hz tone with phase reversals.
- Loading coils flatten voice-band loss on long loops, but they pass only about 0–4 kHz, so they must come out before DSL can run.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Loop current | the DC that flows when the handset is up; the CO detects off-hook by it | Talk battery, loop current and dial tone |
| FXS and FXO | the port that acts like the CO (battery, ringing) and the port that acts like a phone | The POTS line state machine |
| Dual-Tone Multi-Frequency (DTMF) | dialing with one low-group and one high-group tone per key | Dialing: rotary pulses and the 4×4 DTMF grid |
| Cadence | the repeating on and off pattern of ringing, 2 s on and 4 s off in North America | Ringing voltage, cadence and ring trip |
| Ring trip | the CO seeing DC during ringing and cutting the ringing off | Ringing voltage, cadence and ring trip |
| Glare | both ends of a line starting a call on it at the same time | Loop start, ground start and glare |
| Ground start | seizing a line by grounding one wire, before any ringing | Loop start, ground start and glare |
| Hybrid | the circuit that joins the two-wire loop to separate four-wire transmit and receive paths | The two-wire to four-wire hybrid and where echo comes from |
| Echo canceller | a device that subtracts an estimate of the echo from the return path | Inside a network echo canceller (ITU-T G.168) |
| Double-talk | both people talking at once, when a canceller must not adapt | Inside a network echo canceller (ITU-T G.168) |
| Non-linear processor (NLP) | the canceller part that suppresses the faint residual echo and passes louder signals | Inside a network echo canceller (ITU-T G.168) |
| Loading coil | an inductor in series on a long loop that lowers voice-band loss | Loading coils and loop length |

## Check your understanding

1. Why does a POTS Central Office feed **negative** 48 V DC instead of positive 48 V DC?

   <details class="deeper"><summary>Answer</summary>

   Keeping the copper conductors negative with respect to earth ground provides cathodic protection,
   reducing electrolytic corrosion when underground cables are exposed to moisture.

   </details>

2. What is the electrical difference on Tip and Ring between an on-hook idle phone and an off-hook phone?

   <details class="deeper"><summary>Answer</summary>

   On-hook is an open DC circuit: roughly −48 V DC sits across the pair with ~0 mA of current.
   Off-hook closes the loop: DC loop current flows, typically 20 mA or more, and most of the
   battery voltage is dropped across the loop and the CO's feed resistors, so the voltage across the
   phone falls well below 48 V.

   </details>

3. Why does a caller hear ringback tone even though Bob's phone is being driven by 90 Vrms at 20 Hz?

   <details class="deeper"><summary>Answer</summary>

   The 90 Vrms 20 Hz ringing voltage is only applied to Bob's local loop to drive his bell. The
   Central Office generates a separate, low-level audible ringback tone (440 Hz + 480 Hz in North
   America) toward Alice's ear.

   </details>

## Where you'll see this

- `pstn-reading-digital-voice-and-tdm`: what happens right after the hybrid inside the Central
  Office line card, where that 300–3400 Hz analog voice is sampled into a 64 kbit/s digital stream.
- `pstn-reading-t1-and-e1`: how channel banks bundle 24 or 30 of these analog voice channels onto
  a single digital trunk.
- **In VoIP:** Analog Telephone Adapters (ATAs) and FXS/FXO voice gateways recreate −48 V battery,
  ringing, ring trip, hybrids and echo cancellation for legacy phones, while DTMF digits travel in
  Real-time Transport Protocol (RTP) telephone-event packets (Request for Comments (RFC) 4733), covered in
  `voip-reading-voice-over-ip-basics` and `voip-reading-sdp-and-rtp`.

## Reference

- [ITU-T Recommendation Q.23](https://www.itu.int/rec/T-REC-Q.23): Technical features of push-button telephone sets (the 4×4 DTMF frequency grid: 697/770/852/941 Hz and 1209/1336/1477/1633 Hz)
- [ITU-T Recommendation Q.24](https://www.itu.int/rec/T-REC-Q.24): Multifrequency push-button signal reception
- [Plain old telephone service](https://en.wikipedia.org/wiki/Plain_old_telephone_service): −48 V on-hook, 60 to 105 V rms 20 Hz ringing, loading coils on loops longer than 18,000 feet
- [Ringing signal](https://en.wikipedia.org/wiki/Ringing_signal): about 90 V AC at 20 Hz in North America, 25 Hz in Europe, 2 s on / 4 s off cadence, ringing superimposed on the −48 V DC, ring trip
- [Tip and ring](https://en.wikipedia.org/wiki/Tip_and_ring): negative operating potential for cathodic protection against corrosion
- ["POTS Signalling"](https://people.ece.ubc.ca/edc/4550.fall2017/lec2.pdf), ELEX 4550 lecture notes, University of British Columbia, 2017: typical off-hook currents 20–120 mA, off-hook detection threshold 6–25 mA, CO feed resistors 400–800 ohms, leakage current depositing copper onto the wires, loop start and ground start
- [Test and Measurement Tips: what is a load coil](https://www.testandmeasurementtips.com/what-is-a-load-coil-and-how-do-you-measure-it-faq/): 88 mH coils about every 6,000 ft on loops of at least 18,000 ft
- [Precise Tone Plan](https://en.wikipedia.org/wiki/Precise_Tone_Plan): North American dial tone 350 + 440 Hz and ringback 440 + 480 Hz
- [Loading coil](https://en.wikipedia.org/wiki/Loading_coil), Wikipedia: loading lowers voice-band attenuation and attenuation rises sharply above a low-pass cut-off; the Heaviside condition (Heaviside, The Electrician, 3 June 1887) and why it called for more inductance rather than more leakage (Loading coils and loop length)
- [comp.dcom.telecom: H88 loading](https://groups.google.com/g/comp.dcom.telecom/c/rDlE8okaUdM/m/4YVSCTQ8oAkJ): H88 coils of 88 mH spaced 6,000 feet apart (Loading coils and loop length)
- [Load coil and DSL repeater including same](https://patents.google.com/patent/US7072385), US patent 7,072,385: load coils improve voice transmission on loops longer than about 18,000 feet; 88 mH is the typical total inductance (Loading coils and loop length)
- [Digital subscriber line service over loaded loops](https://patents.google.com/patent/US7289610), US patent 7,289,610: a series inductor forms a low-pass filter, load coils have a pass-band of the 0–4 kHz POTS baseband, which generally prohibits DSL, coils generally on loops of about 18,000 feet or longer, removal needed for DSL and expensive (Loading coils and loop length)
- [ITU-T Recommendation G.131](https://www.itu.int/rec/T-REC-G.131): talker echo and when echo control is needed
- [Foreign exchange service: FXS and FXO](https://en.wikipedia.org/wiki/Foreign_exchange_service_(telecommunications))
- [RFC 4733](https://www.rfc-editor.org/rfc/rfc4733.html): RTP Payload for DTMF Digits, Telephony Tones, and Telephony Signals
- J. L. Kelly, Jr. and B. F. Logan, Jr., ["Self-adaptive echo canceller", US patent 3,500,000](https://patents.google.com/patent/US3500000A/en), Bell Telephone Laboratories, filed 31 October 1966, granted 10 March 1970: satellite delay of several hundred milliseconds, echo suppressors inadequate, replica subtracted and the filter adapted from the residual (Satellites and the first echo cancellers)
- [ITU-T Q.23 (11/88)](https://www.itu.int/rec/T-REC-Q.23-198811-I) §7: each DTMF frequency within ±1.8%, distortion products at least 20 dB down; [ITU-T Q.24 (11/88)](https://www.itu.int/rec/T-REC-Q.24-198811-I) §2.2 one and only one frequency per group, §2.5 double-registration, Annex A Table A-1 AT&T values (1.5%, 40 ms / 23 ms, 10 ms, 40 ms pause, 93 ms per digit) (What the digit receiver checks)
- Hewlett Packard Enterprise, ["CTP2000: FXS and FXO interfaces"](https://networkingdocs.hpe.com/documentation/us/en/hardware/ctp2000/topics/concept/ctp2000-im-fxs-fxo.html): loop start and ground start idle states and seizures, glare, the 100 ms response (Loop start, ground start and glare)
- Cisco, [support document 8120 on FXO disconnect](https://www.cisco.com/c/en/us/support/docs/voice/analog-signaling-e-m-did-fxs-fxo/8120-fxo-disconnect.html): no disconnect supervision on loop start, ground start, power denial of at least 350 ms, battery reversal, tone disconnect; and [support document 214636 on analog ports](https://www.cisco.com/c/en/us/support/docs/voice/analog-signaling-e-m-did-fxs-fxo/214636-troubleshoot-and-monitor-analog-ports.html) (Loop start, ground start and glare)
- [ITU-T G.168 (04/2015)](https://www.itu.int/rec/T-REC-G.168-201504-I): digital network echo cancellers: clause 3 definitions (Rin, Sin, H register, ERL, ERLE, NLP, comfort noise, double-talk, echo path capacity), the 6 dB worst-case ERL, double-talk detection, clause 7 tone disabler (2100 Hz with phase reversals, 1 s operate, 100 ms drop-outs); [ITU-T G.165](https://www.itu.int/rec/T-REC-G.165) its predecessor (Inside a network echo canceller)
- [ITU-T G.131 (11/2003)](https://www.itu.int/rec/T-REC-G.131-200311-I): echo control on connections whose one-way talker echo path exceeds 25 ms (Inside a network echo canceller)
