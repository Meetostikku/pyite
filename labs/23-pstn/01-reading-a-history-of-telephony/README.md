# A history of telephony: from copper pairs to packets

Modern Voice over Internet Protocol (VoIP) looks brand new on the surface, yet almost every rule it
follows — 8 kHz voice sampling, 64 kbit/s channels, dial tones, E.164 phone numbers and call state
machines — was invented for the **Public Switched Telephone Network (PSTN)**. Knowing the problems
telephone engineers solved over 150 years makes the design of both the PSTN and IP telephony click
into place.

This lesson tells that history as a chain of practical bottlenecks: each generation of hardware and
standards existed to fix a concrete limit of the generation before it.

## Concepts for this lesson

- **Public Switched Telephone Network (PSTN):** The global collection of interconnected circuit-switched telephone networks operated by local, national and international carriers.
- **Central Office (CO):** The telephone company building (also called an exchange) where subscriber lines terminate and switches connect one line to another.
- **Manual switchboard:** A panel of jacks and patch cords where a human operator physically connects a calling subscriber's line to the called subscriber's line.
- **Step-by-step (Strowger) switch:** An electromechanical switch driven directly by electrical pulses from a caller's rotary dial, stepping a contact arm up and around to select a line.
- **Common control:** A switching architecture (begun with the senders of the 1920s panel switch, and made general by crossbar exchanges) where a shared control unit collects digits and finds a path, then releases so the voice path stays up without tying up the controller.
- **Stored-Program Control (SPC):** Running switch logic in software on an electronic processor rather than hardwiring every feature in relays.
- **Pulse Code Modulation (PCM):** Converting an analogue voice waveform into a stream of digital numbers by sampling it periodically and quantising each sample.
- **Dual-Tone Multi-Frequency (DTMF):** Push-button dialling (commercialised as Touch-Tone) where each key sends a pair of audible tones instead of mechanical pulses.
- **Out-of-band (common-channel) signalling:** Sending call-setup and routing messages over a separate digital control network rather than through the voice path itself.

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
      - {path: [alice, board, bob], label: "analogue voice", color: "#e8590c", at: 0.5}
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
labour scaled with call volume, and operators could listen in or misdirect calls.

## 1891–1892: Strowger's automatic switch and rotary dialling

Legend and historical records alike credit **Almon Brown Strowger**, a Kansas City undertaker, with
inventing the first automatic telephone exchange. Strowger believed a rival undertaker's wife — who
worked as a local switchboard operator — was diverting callers who asked for an undertaker to her
husband's business.

In 1891 Strowger patented an electromechanical **step-by-step switch**; his company's advertising
later promised "the girl-less, cuss-less, out-of-order-less, wait-less telephone". On 3 November 1892, the first commercial Strowger exchange
opened in La Porte, Indiana. Early sets used push-buttons to pulse the line; soon after, the
**rotary dial** was added so a caller could spin a finger wheel and let a spring return it, opening
and closing the electrical circuit once per unit (three pulses for `3`, ten pulses for `0`).

Inside the exchange, those pulses directly moved a mechanical arm (the **wiper**) up a bank of ten
vertical levels and then rotated it across ten contacts. Each digit drove the next switch stage in
real time — **direct progressive control**.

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

Strowger switches eliminated the need for operators on local calls and served well into the late
twentieth century. However, direct progressive control had serious limits: switches were noisy and
prone to contact wear, callers had to wait for mechanical wipers to step, and if a route was busy
the switch could not back up and try an alternative path.

```quiz
question: "Why couldn't a Strowger step-by-step exchange easily reroute a call when a trunk group was full?"
choices:
  - text: "Each digit physically stepped a switch stage as soon as it was dialled, before the exchange even knew the full destination number"
    correct: true
    why: "Direct progressive control committed to a trunk group digit by digit, with no central memory of the whole number to pick an alternate route."
  - text: "Strowger switches could only connect to a single subscriber line"
    why: "A Strowger exchange served hundreds or thousands of lines by cascading selector stages, not just one line."
  - text: "Rotary dials could not send the digit 0"
    why: "Rotary dials sent ten pulses for the digit 0; the limitation was in the switch's lack of stored routing logic."
```

## 1899–1900: Loading coils and the battle against distance

Early copper telephone wires worked fine across a town, but over tens of kilometres the electrical
capacitance between the two wires acted like a sponge for high frequencies, attenuating and
distorting speech until it became unintelligible.

Building on Oliver Heaviside's transmission-line theory, physicist **Mihajlo Pupin** patented
**loading coils** in 1899–1900 (acquired by AT&T). Placing inductor coils in series along the copper
pair at regular intervals balanced the line's capacitance across the voice band (roughly 300 to
3,400 Hz), so speech travelled much farther before it faded.

```show
title: How Pupin loading coils extended copper reach (1900)
text: Compare voice attenuation on a long unloaded copper trunk against a coil-loaded line.
simplifies: Two coils stand in for coils spaced evenly along a long loop; the sharp drop-off above ~3.4 kHz is noted in the caption.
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
  - caption: "The trade-off: loading coils act as a low-pass filter that blocks frequencies above ~3.4–4 kHz. That worked great for voice, but decades later it blocked DSL and high-speed digital lines until coils were removed."
    ports: {coil1:coil2: {text: "cutoff ~3.4 kHz", tone: warn}}
```

Loading coils helped AT&T push long-distance telephony from New York to Denver by 1911; vacuum-tube
repeaters soon carried speech coast to coast (New York to San Francisco in 1915).

## 1938: Crossbar and the birth of common control

In February 1938, Bell Telephone Laboratories and Western Electric placed the first **No. 1 Crossbar**
exchange into commercial service in Brooklyn, New York (followed by the No. 4 toll crossbar in 1943
and the ubiquitous No. 5 Crossbar in 1948).

Crossbar was not the first switch with common control (the Bell System's panel switch of the 1920s
already stored digits in a sender), but it made the idea the norm, and the idea still governs modern
routers, Session Initiation Protocol (SIP) proxies and software-defined networks: **separating the
control plane from the data (voice) plane**.
Instead of having the caller's dial pulses mechanically steer the voice path, a **sender** stored
all the dialled digits first. Then a fast shared **marker** examined the full number, looked for a
free path through a two-dimensional grid of precious-metal relay contacts (the **crossbar matrix**),
closed the crosspoints, and immediately disconnected to handle the next call.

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
  - caption: The marker selects an idle path across the crossbar matrix and energises the hold magnets to latch the crosspoints.
    send:
      - {from: marker, to: matrix, label: "latch path", color: "#2b8a3e"}
    tables: {"common control units": {set: [[matrix, latched, "Alice <-> Bob"]]}}
    ports: {matrix:bob: {text: "latched", tone: ok}}
  - caption: Both the sender and marker immediately release and become idle for the next caller, while Alice and Bob talk through the latched matrix.
    send:
      - {path: [alice, matrix, bob], label: "analogue voice", color: "#e8590c"}
    tables: {"common control units": {set: [[sender, idle, none], [marker, idle, none]]}}
```

Common control meant a handful of expensive markers could serve thousands of simultaneous calls, and
if the primary trunk group was full, the marker could automatically select an alternate route.

## 1962–1965: Digital trunks, Touch-Tone and software switches

In the early 1960s, three Bell Labs breakthroughs moved telephony into the digital and software era:

1. **T1 carrier (1962):** City streets were running out of duct space for copper cables between
   central offices. Instead of digging up streets to lay more copper, Bell Labs introduced the **T1**
   digital transmission system. T1 sampled 24 analogue voice calls using **Pulse Code Modulation
   (PCM)** and interleaved them onto a single digital trunk using **Time-Division Multiplexing
   (TDM)** — carrying 24 conversations over two copper pairs, where each pair had carried one.
2. **Touch-Tone (1963):** Commercialised in Carnegie and Greensburg, Pennsylvania, **Dual-Tone
   Multi-Frequency (DTMF)** replaced slow rotary pulses with pairs of audible tones. A key press
   takes a fraction of a second whatever the digit, where a rotary 0 takes ten pulses, and the tones could
   pass through an already-connected call to drive voicemail and interactive menus.
3. **No. 1 Electronic Switching System — 1ESS (1965):** Cut over on 30 May 1965 in Succasunna, New
   Jersey, the **1ESS** replaced hardwired relay logic with **Stored-Program Control (SPC)** — a
   purpose-built computer running software from memory. Although its voice path still used metallic
   reed relays, adding a new service like Call Waiting, Call Forwarding or Three-Way Calling no
   longer meant rewiring an entire building; engineers changed software.

```show
title: "1960s modernisation: Touch-Tone, 1ESS software and T1 digital trunks"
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
    - {alice-ess: analogue}
    - ess-mux1
    - {mux1-mux2: "T1 (24 ch)"}
    - mux2-bob
tables:
  "1ESS software & T1":
    columns: [element, mechanism, benefit]
    rows:
      - [dialling, DTMF tones, "fast, end-to-end"]
      - [control, "1ESS stored program", "features in software"]
      - [trunk, "T1 PCM + TDM", "24 calls per trunk"]
simulate:
  - caption: Alice presses Touch-Tone keys. Each button sends a pair of tones over her analogue loop — far faster than waiting for a rotary dial to spin back.
    send:
      - {from: alice, to: ess, label: "DTMF tones", color: "#1c7ed6", pdu: {proto: DTMF, Digit: "5", Tones: "770 Hz + 1336 Hz"}}
  - caption: "The 1ESS processor runs stored-program logic: it checks Alice's features, looks up the route in memory, and assigns the call to timeslot 1 on the T1 trunk."
    ports: {ess:mux1: {text: "slot 1", tone: info}}
    send:
      - {from: ess, to: mux1, label: "assign ch 1", color: "#2b8a3e"}
  - caption: The T1 channel bank digitises Alice's voice with PCM and interleaves it with 23 other calls onto one digital trunk between exchanges.
    send:
      - {from: mux1, to: mux2, label: "T1 digital (24 ch)", color: "#e8590c", pdu: {proto: T1 DS1, Channels: "24 DS0", Rate: "1.544 Mbit/s"}}
    ports: {mux1:mux2: {text: "24 calls", tone: ok}}
  - caption: The distant channel bank decodes timeslot 1 back to analogue voice and delivers it to Bob.
    send:
      - {from: mux2, to: bob, label: "analogue voice", color: "#e8590c"}
```

## 1973–1984: Out-of-band signalling, cellular and the Bell breakup

Three major shifts between the mid-1970s and mid-1980s reshaped the network's architecture and
industry structure:

- **Out-of-band signalling (CCIS 1976 → Signalling System No. 7 (SS7) 1980s):** Earlier long-distance trunks sent supervisory
  tones (such as 2600 Hz) *in-band* right down the voice channel. That wasted trunk time during call
  setup and let "phone phreaks" inject spoofed tones from a handset to hijack trunks for free calls.
  AT&T deployed **Common Channel Interoffice Signaling (CCIS)** in 1976, and the International
  Telecommunication Union (ITU), through its International Telegraph and Telephone Consultative Committee (CCITT), standardised **Signalling System No. 7 (SS7)** in the
  1980s. SS7 moved all call-control messages onto a separate packet-switched digital network, making
  call setup sub-second, blocking in-band tone fraud, and enabling central database lookups like
  toll-free numbers and caller ID.
- **Cellular telephony (1973 trial → 1983 AMPS):** On 3 April 1973, Motorola engineer Martin Cooper
  placed the first public handheld cellular phone call in New York City using a DynaTAC prototype
  (famously calling his rival Joel Engel at Bell Labs). In 1983, the **Advanced Mobile Phone System
  (AMPS)** launched commercially in the United States as first-generation (1G) analogue cellular,
  dividing cities into radio cells that reused frequencies and handed calls off between towers.
- **The breakup of the Bell System (1 January 1984):** Following a U.S. Department of Justice
  antitrust suit (*United States v. AT&T*) and a 1982 consent decree, the Bell System monopoly split
  on 1 January 1984. AT&T kept its long-distance network, Bell Labs and Western Electric, while 22
  local Bell Operating Companies were spun off into seven independent regional companies ("Baby
  Bells"). Competition accelerated innovation in long-distance carriers, customer equipment and
  later IP telephony.

## 1988–1995: ISDN and the first Voice over IP

By the late 1980s, the *core* of the telephone network was digital (T1/E1 trunks and electronic
switches), but the *last mile* to homes and offices was still an analogue copper pair.
**Integrated Services Digital Network (ISDN)** — standardised by the ITU in the 1980s (with its
landmark 1988 "Blue Book" recommendations) — aimed to extend digital channels all the way to the
customer, carrying voice and data together with an out-of-band digital signalling channel (the D
channel). Residential ISDN saw modest adoption in North America (and stronger adoption in Europe),
while business Primary Rate Interface (PRI) trunks became the workhorse connecting corporate
Private Branch Exchanges (PBXs) to the PSTN.

Meanwhile, the public Internet was growing rapidly. In 1995, **VocalTec** released *Internet Phone*,
the first widely available commercial software for real-time voice calls over IP networks. Instead
of reserving a dedicated 64 kbit/s circuit from end to end, VoIP chopped speech into small IP packets
and sent them across the same best-effort packet network carrying email and web traffic.

```show
title: From SS7 circuit switching to Voice over IP (1980s vs 1995+)
text: Contrast an SS7-signalled PSTN circuit with a packet-switched VoIP call across an IP network.
simplifies: One signalling node stands for the SS7 network and one cloud stands for an IP routed network; codecs and SIP servers are covered in later lessons.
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
    columns: [network, signalling, media path]
    rows:
      - [PSTN + SS7, "separate SS7 network", "dedicated 64 kbit/s circuit"]
      - [VoIP, "IP control packets", "shared packet network"]
simulate:
  - caption: In the modern PSTN, Switch A asks Switch B to reserve a circuit by sending an SS7 message over a separate packet-switched signalling network.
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
  - text: "Digitising voice into 64 kbit/s PCM streams"
    why: "Digital PCM trunks arrived later with the T1 carrier in 1962; No. 1 Crossbar still switched analogue voice paths."
  - text: "Sending voice inside IP packets"
    why: "IP packet voice did not appear until decades later (commercialised in the 1990s)."
```

```quiz
question: "Why did telephone carriers move from in-band trunk signalling to out-of-band common-channel signalling (CCIS and SS7)?"
choices:
  - text: "In-band tones tied up voice circuits during setup and could be forged by callers over the voice path"
    correct: true
    why: "Moving signalling to a separate digital network sped up call setup, stopped in-band tone fraud and enabled central database lookups."
  - text: "Analogue copper lines could not carry audible tones"
    why: "Analogue lines carried audible tones easily — that was the problem, because callers could generate those same tones themselves."
  - text: "Out-of-band signalling eliminated the need for central office switches"
    why: "Central office switches still switched the voice circuits; SS7 connected the switches' control planes."
```

```quiz
question: "How did T1 (1962) let carriers add capacity between central offices without digging up city streets?"
choices:
  - text: "It digitised 24 voice calls with PCM and interleaved them onto a single digital trunk using time-division multiplexing"
    correct: true
    why: "Multiplexing 24 digital channels onto existing copper pairs multiplied trunk capacity without laying new cables."
  - text: "It replaced copper cables with cellular radio towers"
    why: "Cellular mobile telephony came later (1973 prototype, 1983 commercial AMPS) and solved mobility, not inter-office trunk density."
  - text: "It removed loading coils so analogue phones could dial faster"
    why: "Faster dialling came from Touch-Tone (1963), not T1, and T1 required repeaters rather than analogue loading coils."
```

## Check your understanding

1. Why did early telephone companies build central offices instead of wiring subscribers directly to each other?

   <details class="deeper"><summary>Answer</summary>

   Direct point-to-point wiring grows quadratically ($N(N-1)/2$ wires for $N$ subscribers). A central
   office reduces that to one pair of wires per subscriber, with switching concentrated in one place.

   </details>

2. What problem did Pupin loading coils solve in 1900, and what later technology did they interfere with?

   <details class="deeper"><summary>Answer</summary>

   Loading coils added inductance to counteract cable capacitance across the 300–3400 Hz voice band,
   greatly extending analogue reach. Because they sharply cut off frequencies above ~3.4–4 kHz, they
   later blocked high-frequency digital services like Digital Subscriber Line (DSL) until removed.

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
  electrical, digital and signalling mechanics behind Plain Old Telephone Service (POTS), PCM, T1/E1, ISDN and SS7.
- `pstn-reading-the-road-to-ip-telephony`: how VoIP moved from VocalTec's early software to H.323,
  Media Gateway Control Protocol (MGCP)/Megaco and SIP.
- **In VoIP:** The control-plane vs media-plane split pioneered by crossbar switches and SS7 lives
  on directly in SIP (signalling) and Real-time Transport Protocol (RTP, media), covered starting in
  `voip-reading-voice-over-ip-basics`.

## Reference

- [US Patent 174,465 (Bell, 7 March 1876)](https://patents.google.com/patent/US174465A/en)
- [Telephone exchange: history, including the New Haven District Telephone Company, 1878](https://en.wikipedia.org/wiki/Telephone_exchange)
- [Strowger switch: the 1891 patent, La Porte 1892, the slogan, direct progressive control](https://en.wikipedia.org/wiki/Strowger_switch)
- [Panel switch: senders and common control in the 1920s](https://en.wikipedia.org/wiki/Panel_switch)
- [Loading coil: Heaviside, Pupin and Campbell, the low-pass cut-off, removal for DSL](https://en.wikipedia.org/wiki/Loading_coil)
- [First transcontinental telephone call, 1915](https://en.wikipedia.org/wiki/First_transcontinental_telephone_call)
- [Crossbar switch: No. 1 Crossbar (Brooklyn, 1938), No. 4 (1943), No. 5 (1948), markers](https://en.wikipedia.org/wiki/Crossbar_switch)
- [T-carrier: T1, 1962](https://en.wikipedia.org/wiki/T-carrier)
- [Dual-tone multi-frequency signaling: Touch-Tone, Carnegie and Greensburg PA, 1963](https://en.wikipedia.org/wiki/Dual-tone_multi-frequency_signaling)
- [Number One Electronic Switching System: Succasunna NJ, 30 May 1965](https://en.wikipedia.org/wiki/Number_One_Electronic_Switching_System)
- [Common Channel Interoffice Signaling, 1976, and 2600 Hz in-band signalling](https://en.wikipedia.org/wiki/Common_Channel_Interoffice_Signaling)
- [Martin Cooper: the 3 April 1973 call](https://en.wikipedia.org/wiki/Martin_Cooper_(inventor)) · [Advanced Mobile Phone System, 1983](https://en.wikipedia.org/wiki/Advanced_Mobile_Phone_System)
- [Breakup of the Bell System: 1982 decree, 1 January 1984, 22 BOCs into seven regional companies](https://en.wikipedia.org/wiki/Breakup_of_the_Bell_System)
- [Integrated Services Digital Network: the 1988 Blue Book](https://en.wikipedia.org/wiki/Integrated_Services_Digital_Network)
- [VocalTec: Internet Phone, 1995](https://en.wikipedia.org/wiki/VocalTec)
