# A history of telephony: from copper pairs to packets

## Introduction

**What the PSTN is.** Modern Voice over Internet Protocol (VoIP) looks brand new. Yet almost every rule it follows was
invented for the **Public Switched Telephone Network (PSTN)**, the worldwide phone network: voice
sampled 8,000 times a second, 64 kbit/s channels, dial tone, international phone numbers in the
E.164 format, and call state machines. Know the problems telephone engineers solved over
150 years, and the design of both the PSTN and IP telephony makes sense.

**Where it came from.** This lesson tells that history as a chain of bottlenecks. Each generation of hardware and standards
fixed a concrete limit of the one before it. It starts on 7 March 1876, when Alexander Graham Bell received his
telephone patent, and ends in the 1990s, when the first widely available commercial software sent calls as Internet
Protocol (IP) packets and United States law let customers keep their numbers when they changed
carrier. Each Part below is one step of that chain, with the problem it solved and the new limit it
exposed.

**Where it's used today.** The copper PSTN is being switched off, but its rules are not. In the
United Kingdom, BT Group will retire its PSTN by 31 January 2027, and operators are moving customers
to all-IP digital services such as VoIP (Openreach, February 2026). The old network's voice format
lives on inside the new one. Web Real-Time Communication (WebRTC), the calling built into web
browsers, requires every endpoint to implement G.711, the 64 kbit/s PSTN voice coding, so that
browsers can talk to legacy phone systems (RFC 7874 §3 and §6). International phone numbers still
follow E.164 (ITU-T E.164).

**Where this lesson fits.** This is the first lesson of the Telephony area and of its first module,
the telephone network (PSTN). It tells the whole story once; the seven lessons after it open up one
piece each. `pstn-reading-how-the-phone-network-works` covers circuits, the switching hierarchy and
numbering. `pstn-reading-pots-the-analog-line`, `pstn-reading-digital-voice-and-tdm` and
`pstn-reading-t1-and-e1` cover the line, digital voice and digital trunks.
`pstn-reading-isdn-bri-and-pri` and `pstn-reading-ss7-signalling-between-switches` cover signaling,
and `pstn-reading-the-road-to-ip-telephony` hands on to the area's second module, IP telephony.

## Before you start

This is the first lesson of the telephone network series, and it assumes no knowledge of telephony. It
helps to know in outline what an Internet Protocol (IP) packet is, because the story ends with voice sent
as packets.

## Concepts for this lesson

These are the terms the story uses. Each section below shows them at work.

- **PSTN:** all the world's phone networks, run by local, national and international carriers and
  joined together. A call holds a whole circuit for its length (circuit switching).
- **Central Office (CO):** the phone company building where your line ends. Its switch connects one
  line to another. It is also called an exchange.
- **Trunk:** a circuit between two switches, as opposed to a line, which runs from a switch to a
  customer. Trunks that lead to the same place form a trunk group.
- **Manual switchboard:** a panel of jacks and cords. A human operator plugs a cord between the
  caller's line and the called line.
- **Step-by-step (Strowger) switch:** a machine moved directly by the pulses of a rotary dial. Each
  digit steps a contact arm up and around to pick a line.
- **Common control:** one shared unit collects the digits and finds a path. Then it lets go, and the
  call stays up without it. The 1920s panel switch began this idea; crossbar made it standard.
- **Stored-Program Control (SPC):** the switch's logic runs as software on a computer, instead of
  being wired into relays.
- **Pulse Code Modulation (PCM):** turning a voice wave into numbers. You measure the wave at regular
  moments and round each measurement to a fixed scale.
- **Dual-Tone Multi-Frequency (DTMF):** push-button dialing, sold as Touch-Tone. Each key sends two
  tones at once instead of a train of pulses.
- **Out-of-band (common-channel) signaling:** call-setup messages travel on a separate data network,
  not down the voice path.

## The big picture: 150 years of solving bottlenecks

Every leap in telephony answered one question: *how do we connect more people, farther away, faster
and at lower cost?*

```mermaid
flowchart TD
  A["1876–1878: Bell patent & manual switchboards"] --> B["1891–1892: Strowger automatic switching"]
  B --> C["1899–1900: Pupin loading coils extend distance"]
  C --> D["1938: No. 1 Crossbar introduces common control"]
  D --> E["1962–1965: T1 digital trunks, Touch-Tone & 1ESS software"]
  E --> F["1973–1984: Cellular trials, CCIS/SS7 & Bell breakup"]
  F --> G["1988–1995: ISDN digital access & first commercial VoIP"]
  G --> H["1996: Telecommunications Act & number portability"]
```

```show
title: "150 years, one question: what was the bottleneck, and what removed it?"
text: "Step through the eras on the timeline above. Each answer removed one bottleneck, and the next one showed up."
simplifies: "Seven eras on one row each; the inventions in between and the countries that went first are left out. The timeline's last step, number portability in 1996, has its own card in the last Part. Dates and figures are the ones this lesson's own Parts give and cite."
scene:
  type: lanes
  from: "the publications in this lesson's Reference list (dates and figures)"
  lanes: [{need: "bottleneck"}, {fix: "what removed it"}]
  slots: [{s1878: "1876–78"}, {s1892: "1891–92"}, {s1900: "1899–1900"}, {s1938: "1938"}, {s1962: "1962–65"}, {s1976: "1973–84"}, {s1995: "1988–95"}]
simulate:
  - caption: "1876–1878. Phones came in pairs on a private wire: ten people need 45 wires to reach each other. The exchange gives each home one pair to a central board."
    pins: {now: s1878}
    mark: {need.s1878: {text: "a wire per pair", tone: bad}, fix.s1878: {text: "the exchange", tone: ok}}
  - caption: "1891–1892. Every call waits for an operator. Strowger's step-by-step switch lets the caller's own dial set up the call; La Porte, Indiana, 1892."
    pins: {now: s1892}
    mark: {need.s1892: {text: "operators", tone: bad}, fix.s1892: {text: "automatic switch", tone: ok}}
  - caption: "1899–1900. Over tens of kilometers the pair's capacitance soaks up the high voice frequencies. Pupin's loading coils balance it."
    pins: {now: s1900}
    mark: {need.s1900: {text: "distance", tone: bad}, fix.s1900: {text: "loading coils", tone: ok}}
  - caption: "1938. Control is wired into every path. No. 1 Crossbar makes common control the norm: the control plane leaves the voice path."
    pins: {now: s1938}
    mark: {need.s1938: {text: "control in every path", tone: bad}, fix.s1938: {text: "common control", tone: ok}}
  - caption: "1962–1965. City ducts are full of copper. T1 puts 24 digitized calls on two pairs with TDM; Touch-Tone and the 1ESS's software follow."
    pins: {now: s1962}
    mark: {need.s1962: {text: "full cable ducts", tone: bad}, fix.s1962: {text: "T1, Touch-Tone, software", tone: ok}}
  - caption: "1973–1984. In-band 2600 Hz tones waste trunks and can be forged. CCIS (1976), then SS7, move signaling to its own network."
    pins: {now: s1976}
    mark: {need.s1976: {text: "in-band signaling", tone: bad}, fix.s1976: {text: "CCIS, then SS7", tone: ok}}
  - caption: "1988–1995. The core is digital, the last mile still analog. ISDN carries digital channels to the customer; in 1995 VocalTec's Internet Phone sends voice as IP packets. What you end with: each fix moved the limit, and IP telephony is the latest move."
    pins: {now: s1995}
    mark: {need.s1995: {text: "analog last mile", tone: bad}, fix.s1995: {text: "ISDN, then VoIP", tone: ok}}
```

## 1876–1878: From point-to-point wires to the first exchange

On 7 March 1876, Alexander Graham Bell received U.S. Patent No. 174,465 for transmitting speech
electrically over wire. The earliest telephones were sold in pairs connected by a single private
wire: Alice could only talk to Bob. Connecting ten people directly to every other person required
45 separate wires; connecting 1,000 people would have required 499,500 wires.

The solution was the **telephone exchange** (or Central Office). Instead of stringing a wire from
every home to every other home, each subscriber ran a single pair of wires to one central building.
On 28 January 1878, George W. Coy opened the world's first commercial telephone exchange in New
Haven, Connecticut, serving 21 subscribers through a manual switchboard.

When Alice lifted her handset, a small drop shutter or lamp alerted a human operator. The operator
plugged into Alice's jack, asked *"Number, please?"*, plugged the other end of a cord pair into
Bob's jack, and rang Bob's bell. When the call ended, the operator pulled the cords out.

```show
title: A call through a manual switchboard (1878)
text: Step through how a human operator patched Alice to Bob at an early central office.
simplifies: One local switchboard with two subscribers; multiple switchboard positions and trunking between offices are omitted.
stage:
  nodes:
    alice: {at: [40, 120], kind: rotary, label: "Alice (line 14)"}
    board: {at: [250, 120], kind: switchboard, label: "switchboard"}
    op: {at: [250, 20], kind: operator, label: "operator"}
    bob: {at: [460, 120], kind: rotary, label: "Bob (line 19)"}
  links:
    - {alice-board: copper pair}
    - op-board
    - {board-bob: copper pair}
tables:
  "switchboard cord pair 1":
    columns: [cord, jack, state]
    rows:
      - [answering, unplugged, idle]
      - [calling, unplugged, idle]
simulate:
  - caption: Alice lifts her receiver. Current flows on her copper pair and lights the line-14 lamp on the switchboard.
    send:
      - {from: alice, to: board, label: "off-hook", color: "#1c7ed6", pdu: {proto: Local loop, Line: "14", Event: "Loop closed", Lamp: "Lit"}}
    ports: {alice:board: {text: "off-hook", tone: info}}
  - caption: The operator plugs the answering cord into jack 14 and asks, "Number, please?" Alice asks for line 19.
    send:
      - {from: op, to: board, label: "plug jack 14", color: "#2b8a3e"}
      - {from: alice, to: board, label: "Number 19", color: "#e8590c", at: 0.4}
    tables: {"switchboard cord pair 1": {set: [[answering, "jack 14", connected]]}}
  - caption: The operator plugs the calling cord into jack 19 and sends ringing current down Bob's line.
    send:
      - {from: op, to: board, label: "plug jack 19", color: "#2b8a3e"}
      - {from: board, to: bob, label: "ringing", color: "#1c7ed6", at: 0.4, pdu: {proto: Local loop, Line: "19", Event: "Ring generator"}}
    tables: {"switchboard cord pair 1": {set: [[calling, "jack 19", ringing]]}}
    ports: {board:bob: {text: "ringing", tone: warn}}
  - caption: Bob answers. The cord pair now forms one continuous electrical circuit between Alice and Bob, and the operator disconnects her headset.
    send:
      - {from: bob, to: board, label: "off-hook", color: "#2b8a3e"}
      - {path: [alice, board, bob], label: "analog voice", color: "#e8590c", at: 0.5}
    tables: {"switchboard cord pair 1": {set: [[calling, "jack 19", talking]]}}
    ports: {board:bob: {text: "talking", tone: ok}}
  - caption: Both hang up. Supervisory lamps signal disconnect, and the operator pulls both cords so the pair is free for the next call.
    send:
      - {from: alice, to: board, label: "on-hook", color: "#c92a2a"}
      - {from: bob, to: board, label: "on-hook", color: "#c92a2a"}
    tables: {"switchboard cord pair 1": {set: [[answering, unplugged, idle], [calling, unplugged, idle]]}}
    ports: {alice:board: null, board:bob: null}
```

Manual switchboards solved the wire-explosion problem, but they introduced two new ones: human
labor scaled with call volume, and operators could listen in or misdirect calls.

## 1891–1892: Strowger's automatic switch and rotary dialing

**Almon Brown Strowger**, a Kansas City undertaker, is credited with inventing the first automatic
telephone exchange. The story goes that a rival undertaker's wife worked as the local switchboard
operator. Strowger believed she sent callers who asked for an undertaker to her husband.

In 1891 Strowger patented an electromechanical **step-by-step switch**. His company's advertising
later promised "the girl-less, cuss-less, out-of-order-less, wait-less telephone". The first
commercial Strowger exchange opened in La Porte, Indiana, on 3 November 1892.

Early sets used push-buttons to pulse the line. Soon after came the **rotary dial**. The caller
spins a finger wheel, and a spring returns it. On the way back it opens and closes the circuit once
per unit: three pulses for `3`, ten pulses for `0`.

Inside the exchange, those pulses moved a mechanical arm, the **wiper**. The wiper stepped up a bank
of ten levels, then rotated across ten contacts. Each digit drove the next switch stage as it was
dialed. This is called **direct progressive control**.

```show
title: A Strowger step-by-step call (1892) — and what happens when a group is full
text: Watch how rotary dial pulses step two Strowger selectors directly to Bob's line, then see a busy failure.
simplifies: Two-digit numbering (35) instead of seven digits; real exchanges cascaded line finders, multiple group selectors and a final connector.
stage:
  nodes:
    alice: {at: [40, 120], kind: rotary, label: "Alice (rotary)"}
    s1: {at: [210, 120], icon: "M4 18h16M8 18V6m0 0l8 4-8 4", label: "group selector"}
    s2: {at: [370, 120], icon: "M4 18h16M8 18V6m0 0l8 4-8 4", label: "connector"}
    bob: {at: [520, 60], kind: rotary, label: "Bob (35)"}
    busy: {at: [520, 180], kind: rotary, label: "Carol (36)"}
  links:
    - alice-s1
    - s1-s2
    - s2-bob
    - s2-busy
tables:
  "switch positions":
    columns: [stage, digit, wiper]
    rows:
      - [group selector, "-", home]
      - [connector, "-", home]
simulate:
  - caption: Alice dials 3. Her rotary dial interrupts the loop current 3 times, stepping the group selector wiper up to level 3 and hunting for a free trunk to the 30s connector.
    send:
      - {from: alice, to: s1, label: "3 pulses", color: "#1c7ed6", pdu: {proto: Loop pulses, Digit: "3", Pulses: "3 breaks"}}
    tables: {"switch positions": {set: [[group selector, "3", "level 3 -> trunk"]]}}
    ports: {s1:s2: {text: "seized", tone: info}}
  - caption: Alice dials 5. Because the group selector already bridged her line to the connector, the 5 pulses step the connector directly to contact 5 (Bob's line).
    send:
      - {path: [alice, s1, s2], label: "5 pulses", color: "#1c7ed6", pdu: {proto: Loop pulses, Digit: "5", Pulses: "5 breaks"}}
    tables: {"switch positions": {set: [[connector, "5", "contact 5 (Bob)"]]}}
    ports: {s2:bob: {text: "ringing", tone: warn}}
  - caption: Bob answers. Both electromechanical selectors stay mechanically latched for the entire call, holding the path open until Alice hangs up.
    send:
      - {path: [alice, s1, s2, bob], label: "voice path", color: "#e8590c"}
    ports: {s2:bob: {text: "talking", tone: ok}}
  - caption: "Failure case: if all trunks out of level 3 are already busy when another caller dials 3, the group selector hunts past the last contact and returns an all-trunks-busy tone — it cannot try an alternate route."
    send:
      - {from: alice, to: s1, label: "3 pulses", color: "#c92a2a", drop: "all trunks busy"}
    ports: {s1:s2: {text: "busy", tone: bad}}
```

Strowger switches removed the operator from local calls and served well into the late twentieth
century. But direct progressive control had limits:

- The switches were noisy, and their contacts wore out.
- Callers waited while the wipers stepped.
- If a route was busy, the switch could not back up and try another path.

```quiz
question: "Why couldn't a Strowger step-by-step exchange easily reroute a call when a trunk group was full?"
choices:
  - text: "Each digit physically stepped a switch stage as soon as it was dialed, before the exchange even knew the full destination number"
    correct: true
    why: "Direct progressive control committed to a trunk group digit by digit, with no central memory of the whole number to pick an alternate route."
  - text: "Strowger switches could only connect to a single subscriber line"
    why: "A Strowger exchange served hundreds or thousands of lines by cascading selector stages, not just one line."
  - text: "Rotary dials could not send the digit 0"
    why: "Rotary dials sent ten pulses for the digit 0; the limitation was in the switch's lack of stored routing logic."
```

## 1899–1900: Loading coils and the battle against distance

Early copper phone wires worked fine across a town. Over tens of kilometers, though, speech grew
faint and muffled until no one could understand it. The cause is **capacitance**: the two wires of a
pair store a little charge between them. That soaks up the higher voice frequencies like a sponge.

Physicist **Mihajlo Pupin** built on Oliver Heaviside's transmission-line theory. He patented
**loading coils** in 1899–1900, and AT&T acquired the patents. A loading coil is an inductor placed in
series along the copper pair, at regular intervals. The coils balance the line's capacitance across
the voice band, roughly 300 to 3,400 Hz. Speech then travels much farther before it fades. Who deserves
the credit is still argued over; the fold at the end of this Part gives the claims.

```show
title: How Pupin loading coils extended copper reach (1900)
text: Compare voice attenuation on a long unloaded copper trunk against a coil-loaded line.
simplifies: Two coils stand in for coils spaced evenly along a long loop; the filter's pass-band, about 0–4 kHz, is noted in the last caption.
stage:
  nodes:
    co1: {at: [40, 120], kind: exchange, label: "Origin CO"}
    coil1: {at: [200, 120], icon: "M3 12c1.5-5 3 5 4.5 0s3 5 4.5 0 3 5 4.5 0 3 5 4.5 0", label: "loading coil 1"}
    coil2: {at: [360, 120], icon: "M3 12c1.5-5 3 5 4.5 0s3 5 4.5 0 3 5 4.5 0 3 5 4.5 0", label: "loading coil 2"}
    co2: {at: [520, 120], kind: exchange, label: "Distant CO"}
  links:
    - co1-coil1
    - coil1-coil2
    - coil2-co2
tables:
  "signal at distant CO":
    columns: [line type, "300–3400 Hz voice", "above 4 kHz"]
    rows:
      - [unloaded copper, "heavily attenuated", "attenuated"]
simulate:
  - caption: Without loading coils, line capacitance drains voice frequencies over long copper runs, leaving speech faint and muffled at the distant exchange.
    send:
      - {path: [co1, coil1, coil2], label: "faint voice", color: "#c92a2a", drop: "too attenuated"}
    ports: {co2:coil2: {text: "weak", tone: bad}}
  - caption: Adding Pupin loading coils introduces inductance that cancels the line's capacitance across the 300–3400 Hz voice band, letting speech arrive clearly.
    send:
      - {path: [co1, coil1, coil2, co2], label: "clear voice", color: "#2b8a3e", pdu: {proto: Loaded loop, Band: "300–3400 Hz", Effect: "Low voice-band loss"}}
    tables: {"signal at distant CO": {set: [[coil-loaded copper, "clear (low loss)", "sharply cut off"]]}}
    ports: {co2:coil2: {text: "clear voice", tone: ok}}
  - caption: "The trade-off: loading coils act as a low-pass filter with a pass-band of about 0–4 kHz (US patent 7,289,610). That suited voice, but decades later it blocked Digital Subscriber Line (DSL) and other high-speed digital services until the coils were removed."
    ports: {coil1:coil2: {text: "passes ~0–4 kHz", tone: warn}}
```

Loading coils helped AT&T push long-distance telephony from New York to Denver by 1911, and on
25 January 1915 the line carried a call from New York to San Francisco, about 3,400 miles.

<details class="deeper"><summary>Going deeper: who invented loading</summary>

Heaviside discovered the condition for a distortionless line in 1887
([Loading coil, Wikipedia](https://en.wikipedia.org/wiki/Loading_coil), citing Heaviside in The
Electrician, 3 June 1887). A timeline at Grace's Guide records that in 1893 he proposed loading
telephone lines with inductance by inserting coils at suitable intervals
([Grace's Guide, Oliver Heaviside](https://www.gracesguide.co.uk/Oliver_Heaviside)). He never
patented the idea. Pupin was the first to patent loading in the United States: his US patent 652,230
was filed on 14 December 1899 and issued on 19 June 1900
([Google Patents, US652230](https://patents.google.com/patent/US652230A/en)).

</details>

## 1938: Crossbar and the birth of common control

In February 1938, Bell Telephone Laboratories and Western Electric put the first **No. 1 Crossbar**
exchange into commercial service in Brooklyn, New York. The No. 4 toll crossbar followed in 1943,
and the widely used No. 5 Crossbar in 1948.

Crossbar was not the first switch with common control. The Bell System's panel switch of the 1920s
already stored digits in a sender. But crossbar made the idea the norm. The idea is **separating the
control plane from the data (voice) plane**, and it still governs routers, Session Initiation
Protocol (SIP) proxies and software-defined networks today.

Here is how it worked. The caller's dial pulses no longer steered the voice path. Instead:

1. A **sender** stored all the dialed digits first.
2. A fast, shared **marker** read the full number.
3. The marker looked for a free path through the **crossbar matrix**, a grid of precious-metal
   relay contacts, and closed the crosspoints.
4. The marker let go at once, ready for the next call.

```show
title: "Crossbar common control (1938): control plane leaves the voice path"
text: Watch how a sender and marker set up a call through a crossbar matrix, then step aside while the call continues.
simplifies: One matrix stands for multi-stage crossbar switching frames; translation and alternate routing tables are condensed.
stage:
  nodes:
    alice: {at: [40, 140], kind: rotary, label: "Alice"}
    sender: {at: [210, 40], kind: server, label: "sender (buffer)"}
    marker: {at: [390, 40], kind: server, label: "marker (brain)"}
    matrix: {at: [290, 160], icon: "M4 8h16M4 16h16M8 4v16M16 4v16", label: "crossbar matrix"}
    bob: {at: [520, 140], kind: rotary, label: "Bob"}
  links:
    - alice-matrix
    - alice-sender
    - sender-marker
    - marker-matrix
    - matrix-bob
tables:
  "common control units":
    columns: [unit, state, holding]
    rows:
      - [sender, idle, none]
      - [marker, idle, none]
      - [matrix, open, none]
simulate:
  - caption: Alice dials Bob's full number. The sender collects and stores all digits instead of moving the voice switch immediately.
    send:
      - {from: alice, to: sender, label: "digits 555-0192", color: "#1c7ed6", pdu: {proto: Common control, Digits: "555-0192", Action: "Store"}}
    tables: {"common control units": {set: [[sender, busy, "555-0192"]]}}
  - caption: The sender hands the complete number to the marker. Because the marker sees the whole destination, it can check primary and alternate paths.
    send:
      - {from: sender, to: marker, label: "route 555-0192", color: "#1c7ed6"}
    tables: {"common control units": {set: [[marker, busy, "path search"]]}}
  - caption: The marker selects an idle path across the crossbar matrix and energizes the hold magnets to latch the crosspoints.
    send:
      - {from: marker, to: matrix, label: "latch path", color: "#2b8a3e"}
    tables: {"common control units": {set: [[matrix, latched, "Alice <-> Bob"]]}}
    ports: {matrix:bob: {text: "latched", tone: ok}}
  - caption: Both the sender and marker immediately release and become idle for the next caller, while Alice and Bob talk through the latched matrix.
    send:
      - {path: [alice, matrix, bob], label: "analog voice", color: "#e8590c"}
    tables: {"common control units": {set: [[sender, idle, none], [marker, idle, none]]}}
```

Common control meant a handful of expensive markers could serve thousands of calls at once. And
because the marker saw the whole number, it could pick an alternate route when the first trunk group
was full.

## 1962–1965: Digital trunks, Touch-Tone and software switches

In the early 1960s, three Bell Labs breakthroughs moved telephony into the digital and software era:

1. **T1 carrier (1962):** the ducts under city streets were running out of room for copper cables
   between central offices. Instead of digging up streets, Bell Labs introduced the **T1** digital
   transmission system. T1 digitized 24 voice calls with PCM. It then interleaved them onto one
   digital trunk with **Time-Division Multiplexing (TDM)**: each call gets its own repeating time
   slot. T1 carried 24 conversations over two copper pairs, where each pair had carried one.
2. **Touch-Tone (1963):** first sold in Carnegie and Greensburg, Pennsylvania. DTMF replaced slow
   rotary pulses with pairs of audible tones. A key press takes a fraction of a second whatever the
   digit, where a rotary 0 takes ten pulses. The tones can also pass through a connected call, so
   they could later drive voicemail and phone menus.
3. **No. 1 Electronic Switching System, or 1ESS (1965):** cut over on 30 May 1965 in Succasunna,
   New Jersey. The 1ESS replaced hardwired relay logic with SPC: a purpose-built computer running
   software from memory. Its voice path still used metal reed relays. But a new service like Call
   Waiting, Call Forwarding or Three-Way Calling no longer meant rewiring a building. Engineers
   changed the software.

```show
title: "1960s modernization: Touch-Tone, 1ESS software and T1 digital trunks"
text: Follow a Touch-Tone call into a 1ESS stored-program switch and across a 24-channel T1 trunk to another exchange.
simplifies: One call shown out of 24 multiplexed onto the T1 trunk; metallic reed switching inside 1ESS is abstracted as one exchange node.
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "Alice (Touch-Tone)"}
    ess: {at: [180, 120], kind: exchange, label: "1ESS (SPC)"}
    mux1: {at: [310, 120], kind: mux, label: "T1 channel bank"}
    mux2: {at: [440, 120], kind: mux, label: "T1 channel bank"}
    bob: {at: [560, 120], kind: phone, label: "Bob"}
  links:
    - {alice-ess: analog}
    - ess-mux1
    - {mux1-mux2: "T1 (24 ch)"}
    - mux2-bob
tables:
  "1ESS software & T1":
    columns: [element, mechanism, benefit]
    rows:
      - [dialing, DTMF tones, "fast, end-to-end"]
      - [control, "1ESS stored program", "features in software"]
      - [trunk, "T1 PCM + TDM", "24 calls per trunk"]
simulate:
  - caption: Alice presses Touch-Tone keys. Each button sends a pair of tones over her analog loop — far faster than waiting for a rotary dial to spin back.
    send:
      - {from: alice, to: ess, label: "DTMF tones", color: "#1c7ed6", pdu: {proto: DTMF, Digit: "5", Tones: "770 Hz + 1336 Hz"}}
  - caption: "The 1ESS processor runs stored-program logic: it checks Alice's features, looks up the route in memory, and assigns the call to timeslot 1 on the T1 trunk."
    ports: {ess:mux1: {text: "slot 1", tone: info}}
    send:
      - {from: ess, to: mux1, label: "assign ch 1", color: "#2b8a3e"}
  - caption: The T1 channel bank digitizes Alice's voice with PCM and interleaves it with 23 other calls onto one digital trunk between exchanges.
    send:
      - {from: mux1, to: mux2, label: "T1 digital (24 ch)", color: "#e8590c", pdu: {proto: T1 DS1, Channels: "24 DS0", Rate: "1.544 Mbit/s"}}
    ports: {mux1:mux2: {text: "24 calls", tone: ok}}
  - caption: The distant channel bank decodes timeslot 1 back to analog voice and delivers it to Bob.
    send:
      - {from: mux2, to: bob, label: "analog voice", color: "#e8590c"}
```

## 1954–1971: 2600 Hz, MF tones and the blue box

Inside one town, switches signaled each other with direct current (DC) on the trunk wires, just as a
phone signals its own exchange. Long-distance trunks could not do that. Many were too long, and
carrier systems that stacked many calls on one cable had no DC path at all. A. Weaver and N. A.
Newell of Bell Labs described the answer in the Bell System Technical Journal (BSTJ) in November 1954:
**in-band Single-Frequency (SF) signaling**. The control signal is a tone sent inside the voice
channel itself.

The plan is simple. While a trunk is idle, a steady tone flows over it and holds relays operated at
the far end. To seize the trunk, the near end removes the tone. Dial pulses travel as short bursts
of tone, and putting the tone back for good means "hang up, the trunk is free". Only two states
exist in each direction: tone on or tone off.

Why 2600 Hz? The paper explains that the danger is speech imitating the signal, and that imitation
drops quickly as the frequency rises. So engineers chose the highest frequency the line could
carry reliably. Some older four-wire lines could only manage 1,600 Hz; lines that could carry it
got the newer 2,600 Hz system. Even so, a voice can contain energy at 2600 Hz, so the receiver used
**guard action**: it took nearly all the other frequencies in the voice band and used them to oppose
the signal frequency. Speech spreads energy across many frequencies, so the guard holds the
receiver back. The paper gives a practical guard ratio of 6 to 10 dB.

A second trick kept the tone from leaking onward. Once the receiver heard the tone, it switched in a
**band elimination filter**, so the 2600 Hz did not pass into the next trunk of the connection and
confuse the switches there.

The digits themselves went faster on a separate in-band system, **multi-frequency (MF)** signaling
(Bell's version was later standardized as Signalling System R1). Each digit is two tones at once,
picked from six: 700, 900, 1100, 1300, 1500 and 1700 Hz. A **Key Pulse (KP)** tone pair,
1100 + 1700 Hz, opens the digit string, and a **Start (ST)** pair, 1500 + 1700 Hz, closes it.

Timing mattered as much as frequency. Most intertoll trunks (trunks between long-distance offices)
were two-way: a call could start at either end. Weaver and Newell explain that while a seizure signal
is still on its way, the other end might seize the same trunk, and the two calls would collide. That is why they capped the time a
signal may take between trunk ends at about 175 milliseconds, and why the shortest dial-pulse
element they had to carry was about 30 milliseconds.

MF digits were faster still: the early rule
was at least 27 milliseconds per digit with 20 milliseconds between digits, and at least 55
milliseconds for KP, so that a stray transient could not start the receiver.

Here is the weakness. The guard defends against sounds with energy spread across the band, like
speech. A steady, pure 2600 Hz tone has nothing at the other frequencies for the guard to work
with.

In the 1960s a toy whistle given away in cereal boxes produced 2600 Hz when one of its holes was
covered. John Draper, a **phone phreak** (someone who plays with the network's own tones, often for free
calls), took his nickname, Captain Crunch, from it. In November 1960,
C. Breen and C. A. Dahlbom's BSTJ survey of signaling systems disclosed the signal frequencies. With
both in hand, a homemade **blue box** could send 2600 Hz to free a trunk, then KP, any number and ST.
Ron Rosenbaum's article "Secrets of the Little Blue Box", in the October 1971 Esquire, made it
famous.

The phone company first fought back with detective work: security staff searched billing records
for odd patterns, such as long calls to toll-free numbers. The lasting fix was structural. Digital
T1 trunks filtered out the supervisory tones, and switches moved call setup onto signaling channels
that callers could not reach. The next section follows that move.

```show
title: "What a 2600 Hz receiver listens for, and why a whistle beat it"
text: "One long-distance trunk with SF signaling. Step through idle, seizure and digits, then see why speech is rejected and a pure tone is not."
simplifies: "One trunk between two toll offices; the dial-pulse timing, the 1,600 Hz system and the two-wire variant are left out. Values are the ones the 1954 and 1960 BSTJ papers give."
stage:
  nodes:
    caller: {at: [40, 140], kind: rotary, label: "caller"}
    tollA: {at: [240, 140], kind: exchange, label: "toll office A"}
    tollB: {at: [480, 140], kind: exchange, label: "toll office B"}
    next: {at: [680, 140], kind: exchange, label: "next trunk"}
  links: [caller-tollA, tollA-tollB, tollB-next]
tables:
  "SF receiver at B":
    columns: [hears, guard, "trunk state"]
    rows: [["2600 Hz steady", "nothing to oppose", idle]]
simulate:
  - caption: "Idle: A sends a steady 2600 Hz tone. B's receiver holds its relays operated, and its band elimination filter keeps the tone from passing on to the next trunk."
    send:
      - {from: tollA, to: tollB, label: "2600 Hz (idle)", color: "#868e96", pdu: {proto: In-band SF, Tone: "2600 Hz on", Meaning: "trunk idle"}}
    ports: {tollB:next: {text: "tone filtered", tone: muted}}
  - caption: "A seizes the trunk by removing the tone, then sends the digits in MF: KP (1100 + 1700 Hz), the number as two-of-six tone pairs, then ST (1500 + 1700 Hz)."
    send:
      - {from: tollA, to: tollB, label: "tone off = seize", color: "#1c7ed6"}
      - {from: tollA, to: tollB, label: "KP, digits, ST", color: "#1c7ed6", at: 0.5, pdu: {proto: MF (R1), KP: "1100 + 1700 Hz", Digit 5: "900 + 1300 Hz", ST: "1500 + 1700 Hz"}}
    tables: {"SF receiver at B": {set: [["no tone", "-", seized]]}}
    ports: {tollA:tollB: {text: "seized", tone: info}}
  - caption: "During the call the talker says something with energy near 2600 Hz. The rest of the voice band feeds the guard, which opposes the signal, so the trunk stays up."
    send:
      - {path: [caller, tollA, tollB], label: "speech", color: "#2b8a3e"}
    tables: {"SF receiver at B": {set: [["speech, some 2600 Hz", "opposes (6–10 dB)", talking]]}}
  - caption: "A caller blows a pure 2600 Hz tone. There is no energy elsewhere in the band, so the guard has nothing to oppose it with: B takes it as 'trunk idle' and waits for new digits."
    send:
      - {path: [caller, tollA, tollB], label: "pure 2600 Hz", color: "#c92a2a"}
    tables: {"SF receiver at B": {set: [["pure 2600 Hz", "nothing to oppose", "idle (fooled)"]]}}
    ports: {tollA:tollB: {text: "fooled", tone: bad}}
  - caption: "What you end with: the caller sends KP, any number and ST, and B routes it as an operator's call. The fix was to move signaling where callers could not reach it."
    send:
      - {path: [caller, tollA, tollB], label: "forged KP … ST", color: "#c92a2a"}
```

```quiz
question: "Why could a pure 2600 Hz whistle fool an SF receiver that ordinary speech could not?"
choices:
  - text: "The receiver's guard used energy at the other voice frequencies to oppose the signal; speech has such energy, a pure tone has none"
    correct: true
    why: "Weaver and Newell (BSTJ, November 1954) describe guard action: nearly all other voice-band frequencies generate a voltage that opposes the signal frequency."
  - text: "Speech never contains any energy near 2600 Hz"
    why: "It can, which is why the 1954 paper needed guard action, narrow filters, volume limiting and long operate times at all."
  - text: "The whistle sent the tone out of band, on a separate wire"
    why: "The whistle's sound went into the mouthpiece, inside the voice channel: that is what in-band means."
```

## 1973–1984: Out-of-band signaling, cellular and the Bell breakup

Three big shifts between the mid-1970s and mid-1980s reshaped how the network was built and who
ran it.

```show
title: "In-band 2600 Hz against common-channel signaling"
text: "A long-distance trunk between two switches, first with its control tones in the voice channel, then with signaling on a network of its own."
simplifies: "Two switches and one trunk; the operator positions, the multi-frequency digits that followed the 2600 Hz tone and SS7's signal transfer points are left out."
stage:
  nodes:
    caller: {at: [40, 160], kind: rotary, label: "caller"}
    swA: {at: [220, 160], kind: exchange, label: "switch A"}
    swB: {at: [460, 160], kind: exchange, label: "switch B"}
    sig: {at: [340, 40], kind: server, label: "signaling network"}
  links: [caller-swA, swA-swB, swA-sig, sig-swB]
simulate:
  - caption: "Before 1976: the trunk carries its own control tones. An idle trunk has 2600 Hz on it, and the switches listen for tones in the same channel as the voice."
    send:
      - {from: swA, to: swB, label: "2600 Hz: trunk idle", color: "#e8590c"}
    ports: {swA:swB: {text: "tones in band", tone: warn}}
  - caption: "A phone phreak plays 2600 Hz into the handset. The far switch can't tell it from its own tone, and the trunk is his for a free call."
    send:
      - {path: [caller, swA, swB], label: "forged 2600 Hz", color: "#c92a2a"}
    ports: {swB:swA: {text: "trunk seized", tone: bad}}
  - caption: "With CCIS (1976) and then SS7, the switches send call setup as messages on a separate network. The trunk carries only voice."
    send:
      - {path: [swA, sig, swB], label: "call setup message", color: "#2b8a3e"}
    ports: {swA:swB: {text: "voice only", tone: ok}, swA:sig: {text: "signaling", tone: ok}}
  - caption: "What you end with: the same forged tone now reaches switch B as sound and nothing else. Setup is faster, trunks aren't held while digits are signaled, and switches can query databases for toll-free numbers and caller ID."
    send:
      - {path: [caller, swA, swB], label: "2600 Hz: just noise", color: "#868e96"}
```

**Out-of-band signaling: Common Channel Interoffice Signaling (CCIS) in 1976, then Signaling
System No. 7 (SS7) in the 1980s.** Older long-distance trunks sent their control tones, such as
2600 Hz, *in-band*: right down the voice channel. That wasted trunk time during call setup. It also
let phone phreaks play forged tones into a handset and seize trunks for free calls.

AT&T deployed CCIS in 1976. In the 1980s the International Telecommunication Union (ITU), through its
International Telegraph and Telephone Consultative Committee (CCITT), standardized SS7. SS7 moved all
call-control messages onto a separate packet-switched data network. Call setup became sub-second,
in-band tone fraud stopped working, and switches could query central databases for services like
toll-free numbers and caller ID.

**Cellular telephony: a 1973 trial, then the Advanced Mobile Phone System (AMPS) in 1983.** On
3 April 1973, Motorola engineer Martin Cooper placed the first public handheld cellular call, in New
York City, on a DynaTAC prototype. Famously, he called his rival Joel Engel at Bell Labs. In 1983,
AMPS launched commercially in the United States as first-generation (1G) analog cellular. It split
cities into radio cells that reused frequencies and handed calls from tower to tower.

**The breakup of the Bell System, 1 January 1984.** The U.S. Department of Justice brought an
antitrust suit (*United States v. AT&T*), settled by a 1982 consent decree. On 1 January 1984 the
Bell System monopoly split. AT&T kept its long-distance network, Bell Labs and Western Electric. The
22 local Bell Operating Companies were spun off into seven independent regional companies, the "Baby
Bells". Competition then sped up new ideas in long-distance service, customer equipment and, later,
IP telephony.

## 1988–1995: ISDN and the first Voice over IP

By the late 1980s the *core* of the phone network was digital: T1 and E1 trunks (E1 is the
European counterpart of T1) and electronic switches. But the *last mile* to homes and offices was
still an analog copper pair.

**Integrated Services Digital Network (ISDN)** aimed to carry digital channels all the way to the
customer. The ITU standardized it in the 1980s, with its landmark 1988 "Blue Book" recommendations.
ISDN carries voice and data together, plus a separate digital signaling channel, the D channel.
Home ISDN saw modest use in North America and more in Europe. For business, Primary Rate Interface
(PRI) trunks became the workhorse that linked company Private Branch Exchanges (PBXs) to the PSTN.

Meanwhile, the public Internet was growing fast. In 1995 **VocalTec** released *Internet Phone*, the
first widely available commercial software for real-time voice calls over IP networks. VoIP did not
reserve a 64 kbit/s circuit from end to end. It chopped speech into small IP packets and sent them
across the same best-effort network that carried email and web traffic.

```show
title: From SS7 circuit switching to Voice over IP (1980s vs 1995+)
text: Contrast an SS7-signaled PSTN circuit with a packet-switched VoIP call across an IP network.
simplifies: One signaling node stands for the SS7 network and one cloud stands for an IP routed network; codecs and SIP servers are covered in later lessons.
stage:
  nodes:
    p1: {at: [40, 60], kind: phone, label: "PSTN phone A"}
    co1: {at: [180, 60], kind: exchange, label: "Switch A"}
    stp: {at: [310, 10], kind: server, label: "SS7 network"}
    co2: {at: [440, 60], kind: exchange, label: "Switch B"}
    p2: {at: [560, 60], kind: phone, label: "PSTN phone B"}
    pc1: {at: [40, 200], kind: host, label: "VoIP PC A"}
    ip: {at: [310, 200], kind: cloud, label: "IP network"}
    pc2: {at: [560, 200], kind: host, label: "VoIP PC B"}
  links:
    - p1-co1
    - {co1-stp: SS7}
    - {stp-co2: SS7}
    - {co1-co2: "64k circuit"}
    - co2-p2
    - pc1-ip
    - ip-pc2
tables:
  "comparison":
    columns: [network, signaling, media path]
    rows:
      - [PSTN + SS7, "separate SS7 network", "dedicated 64 kbit/s circuit"]
      - [VoIP, "IP control packets", "shared packet network"]
simulate:
  - caption: In the modern PSTN, Switch A asks Switch B to reserve a circuit. It sends an SS7 Initial Address Message (IAM) over a separate packet-switched signaling network.
    send:
      - {path: [co1, stp, co2], label: "SS7 IAM", color: "#1c7ed6", pdu: {proto: SS7 ISUP, Message: "IAM", Path: "Out-of-band"}}
  - caption: Once Switch B confirms, a dedicated 64 kbit/s timeslot stays reserved between Switch A and Switch B for the entire call — even during silence.
    send:
      - {path: [p1, co1, co2, p2], label: "64k PCM circuit", color: "#2b8a3e"}
    ports: {co1:co2: {text: "reserved 64k", tone: ok}}
  - caption: In VoIP (pioneered commercially by VocalTec in 1995), voice is compressed into IP packets and sent over the same shared packet network as data — no dedicated circuit is held.
    send:
      - {path: [pc1, ip, pc2], label: "voice packets", color: "#e8590c", pdu: {proto: VoIP over IP, Transport: "Packet-switched", Circuit: "None reserved"}}
    ports: {pc1:ip: {text: "packets", tone: info}}
```

```quiz
question: "Which architectural idea did No. 1 Crossbar make standard in 1938 that later reappeared in 1ESS, SS7 and VoIP?"
choices:
  - text: "Separating call-setup control from the voice path, so shared control logic sets up the call and then steps aside"
    correct: true
    why: "Crossbar's senders and markers decoupled control from the voice matrix (the panel switch had started it with senders) — the same control-plane vs media-plane split used by 1ESS, SS7 and SIP."
  - text: "Digitizing voice into 64 kbit/s PCM streams"
    why: "Digital PCM trunks arrived later with the T1 carrier in 1962; No. 1 Crossbar still switched analog voice paths."
  - text: "Sending voice inside IP packets"
    why: "IP packet voice did not appear until decades later (commercialized in the 1990s)."
```

```quiz
question: "Why did telephone carriers move from in-band trunk signaling to out-of-band common-channel signaling (CCIS and SS7)?"
choices:
  - text: "In-band tones tied up voice circuits during setup and could be forged by callers over the voice path"
    correct: true
    why: "Moving signaling to a separate digital network sped up call setup, stopped in-band tone fraud and enabled central database lookups."
  - text: "Analog copper lines could not carry audible tones"
    why: "Analog lines carried audible tones easily — that was the problem, because callers could generate those same tones themselves."
  - text: "Out-of-band signaling eliminated the need for central office switches"
    why: "Central office switches still switched the voice circuits; SS7 connected the switches' control planes."
```

```quiz
question: "How did T1 (1962) let carriers add capacity between central offices without digging up city streets?"
choices:
  - text: "It digitized 24 voice calls with PCM and interleaved them onto a single digital trunk using time-division multiplexing"
    correct: true
    why: "Multiplexing 24 digital channels onto existing copper pairs multiplied trunk capacity without laying new cables."
  - text: "It replaced copper cables with cellular radio towers"
    why: "Cellular mobile telephony came later (1973 prototype, 1983 commercial AMPS) and solved mobility, not inter-office trunk density."
  - text: "It removed loading coils so analog phones could dial faster"
    why: "Faster dialing came from Touch-Tone (1963), not T1, and T1 required repeaters rather than analog loading coils."
```

## 1996: Competition and number portability

The 1984 breakup opened long distance to competition, but the local line stayed a near monopoly. One
reason was the number itself. As the next lesson shows, a North American number was built as an
address: its central office code named the switch that served it. Move to another local carrier,
and you moved to another switch, so you needed a new number. For a shop printed on every van and
business card, that cost alone kept customers where they were.

The **Telecommunications Act of 1996**, signed on 8 February 1996, attacked that lock-in. It defines
**number portability** as the ability of users to keep their existing numbers, at the same
location, when they switch from one carrier to another, "without impairment of quality,
reliability, or convenience" (47 U.S.C. § 153). Section 251(b)(2) gives every local exchange carrier
the duty to provide it, as far as technically feasible, under rules set by the Federal
Communications Commission (FCC). Section 251(e) adds two things. Numbering must be run by impartial
entities, so no carrier controls its rivals' numbers. And every carrier shares the cost of
portability on a competitively neutral basis.

The FCC's rules, in Title 47 of the Code of Federal Regulations (CFR), Part 52, chose a **database
method**: one that uses external databases to supply the routing information for a called number. They also listed what any method had to
achieve, among them that it "does not require end users to change their telecommunications
numbers" and does not degrade service or reliability when customers switch carriers.

Read the definition closely: the customer keeps the number "at the same location". The rules call
this **service provider portability**. Taking a number along when you move house to another town is
a different idea, **location portability**, which the same rules define separately. The local
network could now let a number change carriers, but not wander across the country.

The rollout came in steps. The FCC adopted its rules on 27 June 1996. Carriers had to comply first
in the 100 largest metropolitan areas, then everywhere else. Local number portability went live in
1998, starting with the original database center in Chicago for parts of the Ameritech region.

Mobile carriers had to port numbers in metropolitan areas from 24 November 2003. A ruling that same
month let a landline number move to a mobile phone. In 2007 the duty was extended to Voice over IP
(VoIP) providers. Toll-free numbers had become portable earlier, in 1993, through responsible
organizations (RespOrgs).

Notice the pattern this lesson keeps finding. Portability was only practical because SS7 and its
databases already existed: a switch could stop and ask where a number lives now before routing the
call. Each era's fix was built on the one before. How that lookup works, with its **Location
Routing Number (LRN)**, is the subject of `pstn-reading-how-the-phone-network-works` and
`pstn-reading-ss7-signalling-between-switches`.

```show
title: "Number portability, step by step"
text: "Step through the U.S. rules and dates that let a number leave its switch."
simplifies: "U.S. federal steps only; state rules, Canada's portability and the porting process between carriers are left out. Dates are from the Act, 47 CFR Part 52 and this lesson's Reference list."
scene:
  type: lanes
  from: "47 U.S.C. 153 and 251, 47 CFR 52.21–52.26, and the LNP article in References"
  lanes: [{rule: "what changed"}, {who: "who can move"}]
  slots: [{y1993: "1993"}, {y1996: "1996"}, {y1998: "1998"}, {y2003: "2003"}, {y2007: "2007"}]
simulate:
  - caption: "1993: toll-free numbers become portable between carriers, through responsible organizations (RespOrgs)."
    pins: {now: y1993}
    mark: {rule.y1993: {text: "toll-free via RespOrg", tone: ok}, who.y1993: {text: "800 numbers", tone: info}}
  - caption: "1996: the Telecommunications Act defines number portability and makes it a duty of every local exchange carrier. The FCC adopts its rules on 27 June."
    pins: {now: y1996}
    mark: {rule.y1996: {text: "Act, § 251(b)(2)", tone: ok}, who.y1996: {text: "local numbers (law)", tone: info}}
  - caption: "1998: the database method goes live, starting in Chicago, after the deadline for the 100 largest metropolitan areas."
    pins: {now: y1998}
    mark: {rule.y1998: {text: "database method live", tone: ok}, who.y1998: {text: "landline to landline", tone: info}}
  - caption: "2003: mobile carriers must port numbers from 24 November, and a landline number may now move to a mobile phone."
    pins: {now: y2003}
    mark: {rule.y2003: {text: "wireless porting", tone: ok}, who.y2003: {text: "landline to mobile", tone: info}}
  - caption: "2007: the obligation extends to VoIP providers. What you end with: the number belongs to the customer, not to the switch, and a database tells the network where it lives."
    pins: {now: y2007}
    mark: {rule.y2007: {text: "VoIP providers too", tone: ok}, who.y2007: {text: "any to VoIP", tone: info}}
```

```quiz
question: "Before number portability, why did changing local phone company usually mean changing your number?"
choices:
  - text: "The number's central office code named the switch that served the line, so a new carrier's switch meant a new number"
    correct: true
    why: "NANP numbers were built as addresses (NANPA; Bell Laboratories Record, May 1951); portability (47 U.S.C. 153 and 251(b)(2)) let users keep their numbers when changing carrier."
  - text: "The law required every carrier to issue its own numbers to new customers"
    why: "The 1996 Act did the opposite: it required local carriers to offer number portability (47 U.S.C. 251(b)(2))."
  - text: "Copper loops could only carry one carrier's numbers"
    why: "The limit was in routing: the switches routed on the number's office code, not on any property of the copper."
```

## Summary

- Telephone history is a chain of bottlenecks: each generation of equipment removed one limit and exposed the next.
- The exchange replaced a wire between every two phones with one pair per subscriber to a central switch.
- Strowger's step-by-step switch let the caller's dial set up the call, but it committed to a path digit by digit and could not back up and try another.
- Crossbar made common control the norm: a sender stores the whole number, a marker finds a path, and both let go while the call goes on.
- Loading coils carried speech farther, T1 put 24 calls on two copper pairs, and the 1ESS moved the switch's logic into software.
- In-band signaling tied up trunks and could be forged, because a receiver's guard could reject speech but not a pure 2600 Hz tone.
- CCIS, and then SS7, moved call setup to a separate network that callers cannot reach, which also made database lookups possible.
- Number portability uses those lookups so that a customer keeps a number after changing carrier; VoIP then dropped the reserved circuit and sent speech as packets.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Central Office (CO) | the building and switch where a customer's line ends; also called an exchange | Concepts for this lesson |
| Trunk | a circuit between two switches | Concepts for this lesson |
| Direct progressive control | each dialed digit moves the next switch stage at once | 1891–1892: Strowger's automatic switch and rotary dialing |
| Loading coil | an inductor in series with a copper pair that balances its capacitance across the voice band | 1899–1900: Loading coils and the battle against distance |
| Common control | shared equipment that collects the digits, finds a path and then releases | 1938: Crossbar and the birth of common control |
| Stored-Program Control (SPC) | switch logic that runs as software on a computer | 1962–1965: Digital trunks, Touch-Tone and software switches |
| Time-Division Multiplexing (TDM) | many calls on one digital trunk, each in its own repeating time slot | 1962–1965: Digital trunks, Touch-Tone and software switches |
| Single-Frequency (SF) signaling | a tone in the voice channel that is on while the trunk is idle and off while it is in use | 1954–1971: 2600 Hz, MF tones and the blue box |
| Guard action | using the rest of the voice band to oppose the signal frequency, so that speech does not imitate it | 1954–1971: 2600 Hz, MF tones and the blue box |
| Multi-frequency (MF) signaling | digits sent between switches as pairs of tones chosen from six | 1954–1971: 2600 Hz, MF tones and the blue box |
| Out-of-band signaling | call setup sent as messages on a network separate from the voice path | 1973–1984: Out-of-band signaling, cellular and the Bell breakup |
| Number portability | keeping a number, at the same location, when changing carrier | 1996: Competition and number portability |

## Check your understanding

1. Why did early telephone companies build central offices instead of wiring subscribers directly to each other?

   <details class="deeper"><summary>Answer</summary>

   Direct point-to-point wiring grows quadratically ($N(N-1)/2$ wires for $N$ subscribers). A central
   office reduces that to one pair of wires per subscriber, with switching concentrated in one place.

   </details>

2. What problem did Pupin loading coils solve in 1900, and what later technology did they interfere with?

   <details class="deeper"><summary>Answer</summary>

   Loading coils added inductance to counteract cable capacitance across the 300–3400 Hz voice band,
   greatly extending analog reach. Because they formed a low-pass filter with a pass-band of about 0–4 kHz
   ([US patent 7,289,610](https://patents.google.com/patent/US7289610)), they later blocked
   high-frequency digital services like Digital Subscriber Line (DSL) until removed.

   </details>

3. What was the biggest operational difference between No. 5 Crossbar and the 1ESS (1965)?

   <details class="deeper"><summary>Answer</summary>

   No. 5 Crossbar's common control was hardwired in electromechanical relays, whereas 1ESS used
   Stored-Program Control (software in memory). That let carriers roll out features like Call Waiting
   and Call Forwarding by changing software instead of rewiring switches.

   </details>

## Where you'll see this

- `pstn-reading-how-the-phone-network-works`: how central offices, tandem switches and E.164
  numbering grew out of this history into a global circuit-switched hierarchy.
- `pstn-reading-pots-the-analog-line` through `pstn-reading-ss7-signalling-between-switches`: the
  electrical, digital and signaling mechanics behind Plain Old Telephone Service (POTS), PCM, T1/E1, ISDN and SS7.
- `pstn-reading-the-road-to-ip-telephony`: how VoIP moved from VocalTec's early software to H.323,
  Media Gateway Control Protocol (MGCP)/Megaco and SIP.
- **In VoIP:** the split between control and media that crossbar switches and SS7 pioneered lives
  on in SIP (signaling) and the Real-time Transport Protocol (RTP, the media), covered starting in
  `voip-reading-voice-over-ip-basics`.

## Reference

- [US Patent 174,465 (Bell, 7 March 1876)](https://patents.google.com/patent/US174465A/en)
- [Telephone exchange: history, including the New Haven District Telephone Company, 1878](https://en.wikipedia.org/wiki/Telephone_exchange)
- [Strowger switch: the 1891 patent, La Porte 1892, the slogan, direct progressive control](https://en.wikipedia.org/wiki/Strowger_switch)
- [Panel switch: senders and common control in the 1920s](https://en.wikipedia.org/wiki/Panel_switch)
- [Loading coil](https://en.wikipedia.org/wiki/Loading_coil), Wikipedia (citing Heaviside, The Electrician, 3 June 1887): Heaviside's distortionless-line condition, 1887 (1899–1900: Loading coils and the battle against distance)
- [Oliver Heaviside](https://www.gracesguide.co.uk/Oliver_Heaviside), Grace's Guide timeline: 1893 proposal to load telephone lines with inductance by inserting coils at intervals; never patented (1899–1900: Loading coils and the battle against distance)
- [US patent 652,230](https://patents.google.com/patent/US652230A/en), M. I. Pupin, Art of reducing attenuation of electrical waves and apparatus therefor: filed 14 December 1899, issued 19 June 1900 (1899–1900: Loading coils and the battle against distance)
- [US patent 7,289,610](https://patents.google.com/patent/US7289610), Digital subscriber line service over loaded loops: load coils form a low-pass filter with a pass-band of the 0–4 kHz POTS baseband, which generally prohibits DSL (1899–1900: Loading coils and the battle against distance)
- [First transcontinental telephone call, 1915](https://en.wikipedia.org/wiki/First_transcontinental_telephone_call)
- [Crossbar switch: No. 1 Crossbar (Brooklyn, 1938), No. 4 (1943), No. 5 (1948), markers](https://en.wikipedia.org/wiki/Crossbar_switch)
- [T-carrier: T1, 1962](https://en.wikipedia.org/wiki/T-carrier)
- [Dual-tone multi-frequency signaling: Touch-Tone, Carnegie and Greensburg PA, 1963](https://en.wikipedia.org/wiki/Dual-tone_multi-frequency_signaling)
- [Number One Electronic Switching System: Succasunna NJ, 30 May 1965](https://en.wikipedia.org/wiki/Number_One_Electronic_Switching_System)
- [Common Channel Interoffice Signaling, 1976, and 2600 Hz in-band signaling](https://en.wikipedia.org/wiki/Common_Channel_Interoffice_Signaling)
- [Martin Cooper: the 3 April 1973 call](https://en.wikipedia.org/wiki/Martin_Cooper_(inventor)) · [Advanced Mobile Phone System, 1983](https://en.wikipedia.org/wiki/Advanced_Mobile_Phone_System)
- [Breakup of the Bell System: 1982 decree, 1 January 1984, 22 BOCs into seven regional companies](https://en.wikipedia.org/wiki/Breakup_of_the_Bell_System)
- [Integrated Services Digital Network: the 1988 Blue Book](https://en.wikipedia.org/wiki/Integrated_Services_Digital_Network)
- [VocalTec: Internet Phone, 1995](https://en.wikipedia.org/wiki/VocalTec)
- Openreach, ["Time for a big switch up as PSTN switch off looms"](https://www.openreach.com/news/time-for-a-big-switch-up-as-pstn-switch-off-looms/), 5 February 2026: BT Group will retire the PSTN by 31 January 2027; digital services such as VoIP and All-IP products replace it (Introduction)
- [RFC 7874](https://www.rfc-editor.org/rfc/rfc7874.html), WebRTC Audio Codec and Processing Requirements, May 2016: §3 endpoints must implement Opus and G.711 (PCMA and PCMU); §6 G.711 ensures voice interoperability with legacy phone systems (Introduction)
- [ITU-T G.711: PCM of voice frequencies, 8,000 samples per second, 64 kbit/s](https://www.itu.int/rec/T-REC-G.711)
- [ITU-T E.164: the international public telecommunication numbering plan](https://www.itu.int/rec/T-REC-E.164)
- [ITU-T Q.23: push-button (DTMF) telephone set frequencies, such as 770 Hz + 1336 Hz for 5](https://www.itu.int/rec/T-REC-Q.23)
- A. Weaver and N. A. Newell, ["In-Band Single-Frequency Signaling"](https://explodingthephone.com/hoppdocs/weaver1954.pdf), Bell System Technical Journal, November 1954: tone on when idle, off when seized, why 2,600 Hz, guard action and the 6–10 dB guard ratio, the band elimination filter (1954–1971)
- [Multi-frequency signaling: R1 two-of-six tones, KP 1100 + 1700 Hz and ST 1500 + 1700 Hz](https://en.wikipedia.org/wiki/Multi-frequency_signaling) (1954–1971)
- [Blue box: the cereal whistle, Breen and Dahlbom's November 1960 BSTJ paper, Rosenbaum's October 1971 Esquire article, billing-record detection, T1 and separate signaling channels](https://en.wikipedia.org/wiki/Blue_box) (1954–1971)
- [47 U.S.C. § 153: the definition of number portability](https://www.law.cornell.edu/uscode/text/47/153) and [47 U.S.C. § 251: the duty in (b)(2), impartial numbering administration and shared costs in (e); Pub. L. 104-104, 8 February 1996](https://www.law.cornell.edu/uscode/text/47/251) (1996)
- [47 CFR § 52.21: the database method, service provider portability and location portability](https://www.law.cornell.edu/cfr/text/47/52.21) and [47 CFR § 52.23: the performance criteria for a portability method](https://www.law.cornell.edu/cfr/text/47/52.23) (1996)
- [Local number portability: FCC rules of 27 June 1996, the 100 largest metropolitan areas, Chicago 1998, wireless from 24 November 2003, landline to mobile, VoIP in 2007, toll-free via RespOrg since 1993](https://en.wikipedia.org/wiki/Local_number_portability) (1996)
