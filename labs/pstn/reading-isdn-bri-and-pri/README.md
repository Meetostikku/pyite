# ISDN BRI and PRI: end-to-end digital access and Q.931

## Introduction

**The problem.** By the 1980s, the core of the **Public Switched Telephone Network (PSTN)** was digital. Yet the last
mile to homes and offices was still an analog **Plain Old Telephone Service (POTS)** copper pair.
And North American T1 trunks to company Private Branch Exchanges (PBXs) still relied on robbed-bit
signaling, which steals voice bits to carry call state.

**What it is.** **Integrated Services Digital Network (ISDN)** fixed both. It carried clear 64 kbit/s digital
channels all the way to the customer. It also moved call control onto its own separate digital
channel, the **D channel**. Most physical ISDN lines are gone now. But its call-control protocol
(**Q.931**) and its disconnect codes (**Q.850**) live on inside modern **Session Initiation
Protocol (SIP)** and **Voice over Internet Protocol (VoIP)** gateways.

**Where it came from.** The first lesson, `pstn-reading-a-history-of-telephony`, placed ISDN in the
late 1980s, when the core of the network was already digital and the last mile was not. ISDN is
defined in the I-series of recommendations. The International Telegraph and Telephone Consultative
Committee (CCITT), today's ITU-T, adopted the I-series at its 1984 plenary assembly in
Málaga-Torremolinos and revised it in Melbourne in 1988. I.120 (1984) expected the change from the old
networks to take one or more decades ([CCITT Blue Book, Fascicle
III.7](https://search.itu.int/history/HistoryDigitalCollectionDocLibrary/4.260.43.en.1017.pdf)).

**Where this lesson fits.** This is the sixth lesson of the telephone network (PSTN) module. It
builds on the T1 and E1 frames of `pstn-reading-t1-and-e1`: a Primary Rate Interface (PRI) is one of
those trunks with one timeslot given to signaling. The next lesson,
`pstn-reading-ss7-signalling-between-switches`, follows a call past the customer's switch, into the
signaling network that connects the carriers' own switches.

## Before you start

This lesson assumes the three before it: the analog line, the 64 kbit/s channel and G.711, and T1 and
E1 framing with robbed-bit signaling. You should also know what a protocol layer is: here Layer 1 is the
wire, Layer 2 carries frames across it, and Layer 3 carries the call messages.

## Concepts for this lesson

These are the terms the lesson uses. Each section below explains them in more depth.

- **Bearer channel (B channel):** a clear, untouched 64 kbit/s digital channel. It carries voice
  (G.711) or user data.
- **Delta channel (D channel):** a separate packet-switched signaling channel. It sets up, changes
  and tears down the calls on all the B channels.
- **Basic Rate Interface (BRI):** ISDN for homes and small offices, over one copper pair. It is
  **2B+D**: two 64 kbit/s B channels plus one 16 kbit/s D channel, 144 kbit/s of payload. The line
  rate on the indoor S/T interface is 192 kbit/s.
- **Primary Rate Interface (PRI):** ISDN for business PBX trunks. On T1 it is **23B+D** at
  1.544 Mbit/s, with the D channel on Channel 24. On E1 it is **30B+D** at 2.048 Mbit/s, with the D
  channel on Timeslot 16. Its D channel runs at 64 kbit/s.
- **Reference points (R, S/T, U):** standard names for the boundaries between the boxes on an ISDN
  line, from customer devices to the carrier's 2-wire copper loop.
- **Q.921, or Link Access Procedure on the D-channel (LAPD):** the Layer 2 (data-link) protocol. It
  delivers signaling frames on the D channel reliably and in order.
- **Q.931:** the Layer 3 call-control protocol. It rides inside Q.921 frames. Its messages include
  `SETUP`, `CALL PROCEEDING`, `ALERTING`, `CONNECT`, `DISCONNECT`, `RELEASE` and `RELEASE COMPLETE`.
- **Q.850:** the standard **cause codes** inside Q.931 messages. They say *why* a call cleared or
  failed.

Q.921, Q.931, Q.850, I.430 and I.431 are all Recommendations of the International
Telecommunication Union Telecommunication Standardization Sector (ITU-T).

## BRI vs PRI and the reference points (R, S/T, U)

Why only two sizes? Picture an office in the early 1980s. Its telephones use the telephone network,
whose trunks and switches are already becoming digital. A terminal that sends data needs its own
connection to a separate data network, with its own line and its own kind of interface. Every
new service meant another network and another socket on the wall.

The CCITT (the International Telegraph and Telephone Consultative Committee, today's ITU-T)
answered in 1984 with the I-series recommendations. Recommendation I.110 defines an ISDN as a
network, usually grown from the digital telephone network, that gives **end-to-end digital
connectivity** for voice and non-voice services. I.120 asks that new services fit **64 kbit/s switched
digital connections**.

The key decision was in the same definition: users reach every service through **a limited set of
standard, multi-purpose user-network interfaces**. ISDN kept that promise with just two: a small one
for homes and small offices, and a large one for PBXs.

```show
title: "1984: one digital interface instead of one network per service"
text: Step through an office with a separate line for each network, then the same office on ISDN.
simplifies: One data network stands for the dedicated networks of the time (circuit- and packet-switched data, telex), and one ISDN exchange stands for the whole digital network.
stage:
  nodes:
    phone: {at: [40, 40], kind: phone, label: telephone}
    term: {at: [40, 220], kind: host, label: data terminal}
    nt: {at: [260, 130], kind: mux, label: one ISDN interface}
    tel: {at: [520, 40], kind: exchange, label: telephone network}
    data: {at: [520, 220], kind: cloud, label: data network}
    isdn: {at: [760, 130], kind: exchange, label: ISDN exchange}
  links: [phone-tel, term-data, phone-nt, term-nt, nt-isdn]
simulate:
  - caption: "Before ISDN: the telephone has an analog line to the telephone network, even though that network's core is turning digital."
    send:
      - {from: phone, to: tel, label: analog voice, color: "#e8590c"}
  - caption: "The data terminal needs a second line to a separate data network, with a different interface. Each new service adds another network and another socket."
    send:
      - {from: term, to: data, label: data, color: "#e8590c"}
  - caption: "1984's ISDN plan: both devices share one standard interface, and each call gets a 64 kbit/s digital channel all the way through."
    links: {phone:tel: down, term:data: down}
    send:
      - {path: [phone, nt, isdn], label: "64k voice", color: "#2b8a3e"}
      - {path: [term, nt, isdn], label: "64k data", color: "#2b8a3e", at: 0.4}
  - caption: "The result is a small set of interfaces for every service. ISDN settled on two sizes, Basic Rate and Primary Rate, which the table below describes."
    ports: {nt:isdn: {text: "BRI or PRI", tone: ok}}
```

ISDN comes in two standard sizes, both built from the same 64 kbit/s B channel:

| Interface | Standard | Channels | D channel | Total line rate | Typical use |
|---|---|---|---|---|---|
| **BRI** | ITU-T I.430 | 2 B + 1 D | 16 kbit/s | 192 kbit/s (S/T) | Homes, small offices, backup links |
| **PRI (T1)** | ITU-T I.431 | 23 B + 1 D | 64 kbit/s (Ch 24) | 1.544 Mbit/s | North American / Japanese PBX trunks |
| **PRI (E1)** | ITU-T I.431 | 30 B + 1 D | 64 kbit/s (TS16) | 2.048 Mbit/s | European / international PBX trunks |

On a BRI line, the ITU-T gives a name, a **reference point**, to each wire between two boxes:

- **U interface:** the 2-wire copper local loop from the Central Office (CO), the carrier's local
  switch, into the building.
- **Network Termination 1 (NT1):** a box that converts the carrier's 2-wire `U` loop into a 4-wire
  indoor bus, the **S/T interface**. In Europe the carrier usually owned the NT1. In North America
  the customer owned it, and it was often built into the router or phone.
- **R interface:** the link between an older non-ISDN device, such as an analog phone or fax
  machine, and a **Terminal Adapter (TA)**. The TA speaks ISDN on the `S/T` bus for it.

The U interface is the digital line between the network and the customer's premises. Because it
runs over the existing local loop, its length and quality are set by the copper already in the ground.

ITU-T **I.411** is the Recommendation behind these names, and it is more careful than the list
above. It describes the customer's side as **functional groups** separated by **reference points**
(§2, §3). A functional group is a set of jobs, which one box or several may do:

- **NT1** does Layer 1 only: it terminates the line, supplies timing and power, and resolves
  contention when several terminals share one bus (§3.4.1).
- **Network Termination 2 (NT2)** does Layers 1 to 3: switching, concentration and protocol
  handling. A Private Automatic Branch Exchange (PABX), a local area network or a terminal
  controller can be an NT2 (§3.4.2).
- **Terminal Equipment type 1 (TE1)** has a real ISDN interface; **TE2** has some other interface
  and needs a TA (§3.4.3, §3.4.4).

Reference point **S** sits between a terminal and the NT2, **T** between the NT2 and the NT1, and
**R** between a TE2 and its TA (Figure 1). With no NT2, a home line for example, S and T fall on the
same wire, which is why it is called S/T. I.411 deliberately gives the line itself no reference
point (§3.2, Note 2). "U" is the name equipment uses for that line port: Cisco, for example, sells
BRI "U" modules with a built-in NT1 and BRI "S/T" modules that need an external one.

```show
title: "ISDN BRI reference points: R, S/T and U"
text: Trace how a legacy analog phone and a native ISDN phone share a 2B+D BRI line through an NT1 to the Central Office.
simplifies: Power feeding on the S/T bus and Layer 1 activation frames (INFO 0–4) are omitted.
stage:
  nodes:
    pots: {at: [40, 50], kind: phone, label: "Analog phone"}
    ta: {at: [180, 50], kind: gateway, label: "Terminal Adapter"}
    isdn: {at: [180, 190], kind: phone, label: "ISDN phone"}
    nt1: {at: [360, 120], kind: mux, label: "NT1"}
    co: {at: [540, 120], kind: exchange, label: "ISDN CO"}
  links:
    - {pots-ta: "R"}
    - {ta-nt1: "S/T (4-wire)"}
    - {isdn-nt1: "S/T (4-wire)"}
    - {nt1-co: "U (2-wire)"}
tables:
  "BRI channel allocation":
    columns: [channel, rate, user]
    rows:
      - [B1, "64 kbit/s", idle]
      - [B2, "64 kbit/s", idle]
      - [D, "16 kbit/s", "shared signaling"]
simulate:
  - caption: "The ISDN phone connects directly to the 4-wire S/T bus. The legacy analog phone connects at reference point R through a Terminal Adapter (TA)."
    ports: {nt1:co: {text: "U · 2B+D", tone: info}}
  - caption: "Both phones place calls at the same time. Both send Q.931 SETUP messages over the shared 16 kbit/s D channel across S/T -> NT1 -> U to the CO."
    send:
      - {path: [isdn, nt1, co], label: "D: SETUP (B1)", color: "#1c7ed6"}
      - {path: [pots, ta, nt1, co], label: "D: SETUP (B2)", color: "#1c7ed6", at: 0.4}
  - caption: "The CO assigns B1 (64 kbit/s) to the ISDN phone and B2 (64 kbit/s) to the TA. Two independent clear digital calls run simultaneously over one copper pair."
    send:
      - {path: [isdn, nt1, co], label: "B1 voice (64k)", color: "#2b8a3e"}
      - {path: [ta, nt1, co], label: "B2 voice (64k)", color: "#e8590c", at: 0.3}
    tables: {"BRI channel allocation": {set: [[B1, "64 kbit/s", "ISDN phone"], [B2, "64 kbit/s", "Analog via TA"]]}}
    ports: {nt1:co: {text: "2 active calls", tone: ok}}
```

## The S/T bus: I.430's 48-bit frame and D-channel contention

**The problem.** A BRI's S/T bus is a passive pair of wires that several terminals can share: a
phone, a fax adapter, a data terminal. They all hang on the same wires. Two of them may want to
send on the D channel at the very same moment, and there is no box on the bus to referee.

**The frame.** ITU-T **I.430** sends **48 bits every 250 µs** in each direction, 192 kbit/s (§5.4).
Each frame carries two octets of B1, two octets of B2 and four D bits, plus framing and balance
bits (Tables 2 and 3). Count it out: 16 B1 bits × 4,000 frames a second = 64 kbit/s, the same for
B2, and 4 D bits × 4,000 = 16 kbit/s. The rest, 48 kbit/s, is framing and control. A terminal takes
its timing from the frames it receives and starts its own frame two bit periods later (§5.4.2.3).

The line code is **pseudo-ternary** (§5.5): a binary 1 is *no* signal, and a binary 0 is a pulse,
positive and negative in turn. That choice decides who wins on a shared bus. If one terminal sends
a 1 (silence) while another sends a 0 (a pulse), the pulse is what reaches the Network Termination (NT).

**The echo.** In its frames toward the terminals, the NT copies every D bit it received into the
next **E bit**, the D-echo channel (§6.1.2). Every terminal listens to the echo, for three reasons:

- **Waiting its turn.** A terminal counts consecutive 1s on the echo, the count C (§6.1.3). An idle
  D channel carries 1s (§6.1.1). A terminal may start sending signaling (priority class 1) only
  when C reaches 8, and other data (class 2) only when C reaches 10 (§6.1.4).
- **Taking turns.** After a terminal sends a frame successfully, its threshold rises to 9 (or 11)
  until the others have had a chance, then drops back (§6.1.4).
- **Detecting a collision.** While sending, a terminal compares each D bit it sent with the echo.
  If they differ, it stops at once and goes back to counting (§6.1.5).

Two terminals that start together send identical bits until the first bit where they differ. There
the one sending a 0 wins: its pulse reaches the NT and comes back as a 0 echo. The one that sent a 1
sees the mismatch and stops. The winner's frame is untouched, so nothing has to be sent again.

```show
title: "Two terminals, one D channel: I.430's echo decides who sends"
text: "A phone and a data terminal share a BRI S/T bus. Watch them wait for the D channel, start together, and let the echo bits settle it."
simplifies: "Two terminals and a few bits stand for the whole bus; the B channels and the framing bits are left out. Thresholds are I.430's (§6.1.4)."
stage:
  nodes:
    ph: {at: [40, 60], kind: phone, label: "ISDN phone (TE1)"}
    dt: {at: [40, 220], kind: host, label: "data terminal"}
    nt: {at: [300, 140], kind: mux, label: "NT1"}
    co: {at: [560, 140], kind: exchange, label: "CO"}
  links:
    - {ph-nt: "S/T bus"}
    - {dt-nt: "S/T bus"}
    - {nt-co: "line"}
tables:
  "D-channel access":
    columns: [terminal, "class", "needs C ≥", state]
    rows:
      - [phone, "1 (signaling)", "8", counting]
      - [data terminal, "2 (data)", "10", counting]
simulate:
  - caption: "The D channel is idle, so terminals send 1s, and the NT echoes every D bit back in the E bits. Both terminals count consecutive 1s on the echo."
    send:
      - {from: nt, to: ph, label: "E: 1 1 1 1…", color: "#1971c2"}
      - {from: nt, to: dt, label: "E: 1 1 1 1…", color: "#1971c2", at: 0.2}
  - caption: "The count reaches 10, enough for both: the phone needs 8 for signaling, the data terminal 10 for data. Both start a Layer 2 frame in the same bit."
    send:
      - {from: ph, to: nt, label: "D: 0 1 1 1 1 1 1 0 …", color: "#2b8a3e"}
      - {from: dt, to: nt, label: "D: 0 1 1 1 1 1 1 0 …", color: "#e8590c", at: 0.2}
  - caption: "Their bits match until the first bit where they differ: the phone sends 0 (a pulse), the data terminal 1 (no signal). The pulse wins on the wire, and the NT echoes 0."
    send:
      - {from: nt, to: dt, label: "E: 0 ≠ my 1", color: "#c92a2a"}
    tables: {"D-channel access": {set: [[data terminal, "2 (data)", "10", "collision: stops"]]}}
  - caption: "The data terminal sees an echo that differs from what it sent, stops at once and goes back to counting. The phone saw its own bits echoed, so its frame carries on untouched to the CO."
    send:
      - {path: [ph, nt, co], label: "SETUP frame", color: "#2b8a3e"}
    tables: {"D-channel access": {set: [[phone, "1 (signaling)", "8 → 9 after", sent]]}}
  - caption: "What you end with: no frame was lost. The phone's threshold rises to 9 so it cannot hog the channel, and the data terminal sends its frame once the echo shows 10 ones again."
    ports: {nt:co: {text: "one frame, no retry", tone: ok}}
```

## Layer 2 on the D channel: Q.921 (LAPD)

The D channel carries signaling as packets. Before any call-control message can travel, it needs
a reliable Layer 2 framing protocol. **ITU-T Recommendation Q.921** defines it: LAPD, a sibling of
High-Level Data Link Control (HDLC).

Two address fields in each frame matter here. The **Service Access Point Identifier** field,
`SAPI`, says what the frame carries: 0 means Q.931 call control. The **Terminal Endpoint
Identifier** field, `TEI`, says which device on the line it belongs to: 0 on a PRI.

```figure
type: header
title: ITU-T Q.921 (LAPD) Layer 2 frame on the D channel
note: "Layout from ITU-T Q.921 §2–3. SAPI=0 carries Q.931 call control; TEI=0 is standard on point-to-point PRI."
width: 32
fields:
  - {name: Flag, bits: 8, value: "0x7E", about: "Marks the start of the LAPD frame"}
  - {name: SAPI, bits: 6, value: 0, highlight: true, about: "Service Access Point Identifier: 0 = Q.931 call control, 63 = management"}
  - {name: "C/R", bits: 1, value: 0, about: "Command or Response bit"}
  - {name: EA, bits: 1, value: 0, about: "Address Extension bit (0 = another address octet follows)"}
  - {name: TEI, bits: 7, value: 0, highlight: true, about: "Terminal Endpoint Identifier: 0 on PRI, 64–126 dynamically assigned on BRI, 127 broadcast"}
  - {name: EA, bits: 1, value: 1, about: "Address Extension bit (1 = final address octet)"}
  - {name: Control, bits: 16, value: "0x0000", about: "Frame type (Information, Supervisory RR, Unnumbered SABME/UA) and sequence numbers"}
  - {name: "Information (Q.931 payload)", short: "Q.931 payload", bytes: var, about: "Layer 3 Q.931 call-control message"}
  - {name: FCS, bits: 16, about: "16-bit Frame Check Sequence (CRC) detecting transmission errors"}
  - {name: Flag, bits: 8, value: "0x7E", about: "Marks the end of the LAPD frame"}
```

Before a PBX can place its first call over a PRI, LAPD must bring Layer 2 up:

1. One side sends `SABME` (Set Asynchronous Balanced Mode Extended).
2. The other answers `UA` (Unnumbered Acknowledgment). Both are now in
   **`MULTIPLE_FRAME_ESTABLISHED`**.
3. While idle, both sides keep the D channel alive with periodic `RR` (Receive Ready) frames.

If Layer 2 drops, no new Q.931 calls can be set up.

Every LAPD frame is one of three formats (Q.921 Table 5). **Information (I)** frames carry Layer 3
messages, numbered for delivery in order. **Supervisory** frames manage that flow: `RR` (receive
ready) acknowledges, `RNR` (receive not ready) asks the sender to pause, and `REJ` (reject) asks for
a resend. **Unnumbered** frames set up and tear down the link (`SABME`, `UA`, `DISC`, `DM`) or carry
messages that need no acknowledgment (`UI`). The `SETUP`s in this lesson ride in I frames; the next Part
shows a `UI` frame doing a different job.

```show
title: "Q.921 (LAPD) Layer 2 bring-up on a PRI D channel"
text: Watch the PBX and Central Office establish LAPD on SAPI 0 / TEI 0 before any call can be placed.
simplifies: Physical T1/E1 Layer 1 framing (ESF/B8ZS) is already up; BRI dynamic TEI assignment (SAPI 63) is omitted.
stage:
  nodes:
    pbx: {at: [40, 120], kind: pbx, label: "Office PBX (User)"}
    co: {at: [460, 120], kind: exchange, label: "Carrier CO (Network)"}
  links:
    - {pbx-co: "PRI D (Ch24)"}
tables:
  "Q.921 LAPD state":
    columns: [side, SAPI, TEI, state]
    rows:
      - [PBX, "0", "0", TEI_ASSIGNED]
      - [CO, "0", "0", TEI_ASSIGNED]
simulate:
  - caption: "The PBX sends a LAPD SABME frame on SAPI=0 (call control), TEI=0 to request reliable Layer 2 framing."
    send:
      - {from: pbx, to: co, label: "LAPD SABME", color: "#1c7ed6", pdu: {proto: ITU-T Q.921 LAPD, SAPI: "0 (Q.931)", TEI: "0", Frame: "SABME"}}
  - caption: "The CO replies with UA (Unnumbered Acknowledgment). Both ends enter MULTIPLE_FRAME_ESTABLISHED — the D channel is now ready for Q.931 calls."
    send:
      - {from: co, to: pbx, label: "LAPD UA", color: "#2b8a3e", pdu: {proto: ITU-T Q.921 LAPD, SAPI: "0 (Q.931)", TEI: "0", Frame: "UA"}}
    tables: {"Q.921 LAPD state": {set: [[PBX, "0", "0", MULTIPLE_FRAME_ESTABLISHED], [CO, "0", "0", MULTIPLE_FRAME_ESTABLISHED]]}}
    ports: {pbx:co: {text: "L2 UP", tone: ok}}
  - caption: "While idle, both sides exchange periodic RR (Receive Ready) keepalives so either side notices immediately if the D channel fails."
    send:
      - {from: pbx, to: co, label: "LAPD RR", color: "#2b8a3e"}
      - {from: co, to: pbx, label: "LAPD RR", color: "#2b8a3e", at: 0.4}
```

## Who's who on the D channel: SAPI, TEI and reliable delivery

**The problem.** On a PRI, one PBX faces one switch, and the TEI can simply be 0. On a BRI bus,
several terminals share one D channel, any of them may be plugged in at any time, and each needs an
address the network will recognize. Once addressed, their frames must also survive line errors.

**What the address says.** Q.921 gives each frame two identifiers. The **SAPI** names the service
(Table 2): **0** for call control (Q.931), **16** for packet data under X.25 level 3 procedures,
**63** for Layer 2 management. The **TEI** names the terminal (Table 3): **0 to 63** are chosen by
the user, configured by hand; **64 to 126** are handed out automatically by the network; **127** is
the group TEI, a broadcast to every terminal (§3.3.4). Q.921's Annex A is the PRI case: a single
point-to-point signaling connection, using TEI 0 with SAPI 0.

**Getting a TEI.** A terminal of the automatic kind asks for one in a broadcast frame (§5.3): an
unnumbered frame with SAPI 63 and TEI 127 carrying **Identity request**, a random 2-byte reference
number Ri, and Ai = 127, meaning "any TEI". The network picks a free value and answers **Identity
assigned**, with the same Ri and the TEI in Ai. The Ri is how the right terminal recognizes its
answer when several ask at once. With no answer, the terminal tries again after timer `T202`, 2
seconds, with a new Ri (§5.3.2.1, §5.9.7).

**Delivering reliably.** With its TEI, the terminal sends `SABME` on SAPI 0, and numbered
information (I) frames can flow. Each I frame carries a send number N(S); each acknowledgment says
which number the receiver expects next, N(R). Q.921 sets these defaults (§5.9):

- **k**, the most signaling frames that may wait unacknowledged: **1** on a BRI and **7** on a PRI;
- timer **`T200` = 1 second** to wait for an acknowledgment;
- **`N200` = 3** retransmissions;
- **`T203` = 10 seconds** without any frames before a side checks the link.

When `T200` expires, the sender asks with its poll bit set (a bit that asks the other side for a response, as in [HDLC, Wikipedia](https://en.wikipedia.org/wiki/High-Level_Data_Link_Control)), or resends
its last I frame. After `N200` tries without an answer, it re-establishes the link with a new `SABME`
and reports the error (§5.6.7, §5.7).

```show
title: "A BRI phone gets its TEI, then a lost frame is recovered"
text: "A new ISDN phone on a BRI bus asks the network for a TEI, brings up Layer 2 and sends a SETUP that is lost on the way."
simplifies: "One terminal; TEI 64 is an example from the automatic range (64–126), and the Ri value is made up. Timers are Q.921's defaults (§5.9)."
stage:
  nodes:
    ph: {at: [40, 130], kind: phone, label: "ISDN phone"}
    co: {at: [460, 130], kind: exchange, label: "CO (network side)"}
  links: [ph-co]
tables:
  "phone's Layer 2":
    columns: [item, value]
    rows:
      - [TEI, "none yet"]
simulate:
  - caption: "The phone has no TEI, so it broadcasts: SAPI 63 (management), TEI 127 (group), Identity request with a random Ri and Ai = 127, any TEI. Timer T202 (2 s) starts."
    send:
      - {from: ph, to: co, label: "ID request, Ri 0x5A3C", color: "#1971c2", pdu: {proto: Q.921 UI, SAPI: "63 (management)", TEI: "127 (group)", message: "Identity request", Ri: "0x5A3C (random)", Ai: "127 = any TEI"}}
  - caption: "The network picks a free automatic value and answers with the same Ri, so the right phone takes it. TEI 64 is now this phone's."
    send:
      - {from: co, to: ph, label: "ID assigned, TEI 64", color: "#2b8a3e", pdu: {proto: Q.921 UI, SAPI: "63", TEI: "127 (group)", message: "Identity assigned", Ri: "0x5A3C", Ai: "64"}}
    tables: {"phone's Layer 2": {set: [[TEI, "64 (automatic)"]]}}
  - caption: "Layer 2 comes up on SAPI 0 (call control): SABME, then UA. Numbered I frames may now flow, one unacknowledged frame at a time on a BRI (k = 1)."
    send:
      - {from: ph, to: co, label: "SABME (SAPI 0, TEI 64)", color: "#1971c2"}
      - {from: co, to: ph, label: "UA", color: "#2b8a3e", at: 0.4}
  - caption: "The phone sends I frame N(S) = 0 carrying a Q.931 SETUP and starts T200, 1 second. A line error destroys the frame."
    send:
      - {from: ph, to: co, label: "I N(S)=0: SETUP", color: "#c92a2a", drop: "line error"}
    tables: {"phone's Layer 2": {set: [[T200, "running (1 s)"]]}}
  - caption: "T200 expires with no acknowledgment. Retry 1 of at most N200 = 3: the phone resends the I frame with the poll bit set, and the CO acknowledges with N(R) = 1."
    send:
      - {from: ph, to: co, label: "I N(S)=0, P=1: SETUP", color: "#e8590c"}
      - {from: co, to: ph, label: "RR N(R)=1, F=1", color: "#2b8a3e", at: 0.4}
    tables: {"phone's Layer 2": {set: [[T200, "stopped, frame 0 acked"]]}}
  - caption: "What you end with: the SETUP arrived one second late instead of never. Only after three unanswered retries would the phone reset the link with a new SABME."
    ports: {co:ph: {text: "SETUP received", tone: ok}}
```

## Layer 3 call control: Q.931 messages and call ladder

Once Q.921 is up, **ITU-T Recommendation Q.931** manages every call over the D channel. Each Q.931
message starts with a short fixed header. Then come **Information Elements (IEs)** of varying
length. Examples are Bearer Capability (speech, 64 kbit/s μ-law), Channel Identification (which B
channel to use), Calling Party Number, Called Party Number and Cause:

```figure
type: header
title: ITU-T Q.931 Layer 3 call-control message header (PRI, 2-byte Call Reference)
note: "Layout from ITU-T Q.931 §4. Protocol Discriminator 0x08 identifies ISDN call control."
width: 32
fields:
  - {name: Protocol Discriminator, short: PD, bits: 8, value: "0x08", about: "0x08 = Q.931 user-network call control"}
  - {name: Spare, bits: 4, value: 0, about: "Reserved, set to 0000"}
  - {name: Call Ref Length, short: CRL, bits: 4, value: 2, about: "Length of Call Reference Value in bytes (1 byte on BRI, 2 bytes on PRI)"}
  - {name: Call Reference Value, short: CRV, bits: 16, value: "0x0042", highlight: true, about: "Locally unique ID tying all messages for this call together (MSB is flag: 0 = originator, 1 = destination)"}
  - {name: Message Type, short: MsgType, bits: 8, value: "0x05", highlight: true, about: "0x05 SETUP, 0x02 CALL PROC, 0x01 ALERTING, 0x07 CONNECT, 0x45 DISCONNECT"}
  - {name: "Information Elements (IEs)", short: IEs, bytes: var, about: "Bearer Capability, Channel ID (B1–B23), Calling/Called Number, Cause"}
```

Here is the complete Q.931 call ladder from dial to hang-up:

```mermaid
sequenceDiagram
  participant PBX as Office PBX (User)
  participant CO as Carrier CO (Network)
  PBX->>CO: 1. SETUP (CRV 0x0042, B1, Called +1-212-555-0199)
  CO->>PBX: 2. CALL PROCEEDING (B1 confirmed)
  CO->>PBX: 3. ALERTING (far phone is ringing)
  CO->>PBX: 4. CONNECT (far party answered)
  PBX->>CO: 5. CONNECT ACKNOWLEDGE
  Note over PBX,CO: Two-way 64 kbit/s G.711 voice on B channel 1
  PBX->>CO: 6. DISCONNECT (Cause 16: Normal call clearing)
  CO->>PBX: 7. RELEASE
  PBX->>CO: 8. RELEASE COMPLETE
```

```show
title: "Full Q.931 call ladder over a PRI D channel with call states"
text: Step through an outbound call from a corporate PBX to the Carrier CO, tracking Q.931 states and B-channel audio.
simplifies: Single PRI link (23B+D); Carrier CO's downstream SS7 signaling to the distant phone is covered in the next lesson.
stage:
  nodes:
    pbx: {at: [40, 120], kind: pbx, label: "Office PBX"}
    co: {at: [460, 120], kind: exchange, label: "Carrier CO"}
  links:
    - {pbx-co: "PRI 23B+D"}
tables:
  "Q.931 call state (CRV 0x0042)":
    columns: [state, "B channel 1", "last Q.931 message"]
    rows:
      - ["U0 Null", idle, none]
simulate:
  - caption: "An employee dials +1-212-555-0199. The PBX sends Q.931 SETUP on the D channel (Ch 24), requesting B channel 1 and passing Calling and Called Party numbers."
    send:
      - {from: pbx, to: co, label: "D: SETUP (B1)", color: "#1c7ed6", pdu: {proto: ITU-T Q.931, Message: "SETUP (0x05)", CRV: "0x0042", Channel: "B1", Called: "2125550199"}}
    tables: {"Q.931 call state (CRV 0x0042)": {set: [["U1 Call Initiated", requested, SETUP]]}}
  - caption: "The CO checks the number, reserves B channel 1, and replies CALL PROCEEDING — telling the PBX no more digits are needed."
    send:
      - {from: co, to: pbx, label: "D: CALL PROCEEDING", color: "#1c7ed6", pdu: {proto: ITU-T Q.931, Message: "CALL PROCEEDING", Channel: "B1 confirmed"}}
    tables: {"Q.931 call state (CRV 0x0042)": {set: [["U3 Outgoing Proc", reserved, "CALL PROCEEDING"]]}}
  - caption: "The distant phone begins ringing. The CO sends ALERTING on the D channel and plays ringback tone on B channel 1."
    send:
      - {from: co, to: pbx, label: "D: ALERTING", color: "#2b8a3e", pdu: {proto: ITU-T Q.931, Message: "ALERTING (0x01)", Progress: "In-band ringback"}}
    tables: {"Q.931 call state (CRV 0x0042)": {set: [["U4 Call Delivered", ringback, ALERTING]]}}
    ports: {co:pbx: {text: "ringing", tone: warn}}
  - caption: "The distant party answers! The CO sends CONNECT; the PBX replies CONNECT ACKNOWLEDGE and cuts through two-way 64 kbit/s voice on B channel 1."
    send:
      - {from: co, to: pbx, label: "D: CONNECT", color: "#2b8a3e", pdu: {proto: ITU-T Q.931, Message: "CONNECT (0x07)", CRV: "0x8042"}}
      - {from: pbx, to: co, label: "D: CONNECT ACK", color: "#2b8a3e", at: 0.4}
      - {from: pbx, to: co, label: "B1: 64k voice", color: "#e8590c", at: 0.8}
    tables: {"Q.931 call state (CRV 0x0042)": {set: [["U10 Active", "64k G.711 voice", "CONNECT ACK"]]}}
    ports: {pbx:co: {text: "B1 active", tone: ok}}
  - caption: "The employee hangs up. A clean three-way teardown runs on the D channel: DISCONNECT (Cause 16) -> RELEASE -> RELEASE COMPLETE, freeing B channel 1."
    send:
      - {from: pbx, to: co, label: "D: DISCONNECT (c16)", color: "#c92a2a", pdu: {proto: ITU-T Q.931, Message: "DISCONNECT", Cause: "16 Normal clearing"}}
      - {from: co, to: pbx, label: "D: RELEASE", color: "#c92a2a", at: 0.4}
      - {from: pbx, to: co, label: "D: RELEASE COMP", color: "#c92a2a", at: 0.8}
    tables: {"Q.931 call state (CRV 0x0042)": {set: [["U0 Null", idle, "RELEASE COMPLETE"]]}}
    ports: {pbx:co: null, co:pbx: null}
```

## Inside a `SETUP`: information elements, byte by byte

**The problem.** The header says "this is a `SETUP` for call reference 0x0042". The far switch still
needs to know what kind of call it is, which B channel to use, and who is calling whom.

**The fix.** After the header, a Q.931 message is a list of **information elements (IEs)**. Most are
"variable length": one octet that names the element, one octet with the length of its contents,
then the contents (Q.931 §4.5). Table 4-3/Q.931 gives each element's identifier:

| Identifier | Element | What it says in a `SETUP` |
|---|---|---|
| `0x04` | Bearer capability | the kind of call: speech, 3.1 kHz audio or digital data, the rate and the codec |
| `0x18` | Channel identification | which B channel carries the call |
| `0x1E` | Progress indicator | in-band tones or interworking along the path |
| `0x6C` | Calling party number | who is calling |
| `0x70` | Called party number | the dialed number |
| `0x08` | Cause | (in `DISCONNECT` and `RELEASE`) why the call ended, coded by Q.850 |

A voice `SETUP`'s **bearer capability** in three content octets, built from Q.931 §4.5.5's tables:

- octet 3: coding standard ITU-T, **information transfer capability `00000`, speech** (`10000`
  would be 3.1 kHz audio, what a modem or fax needs) → `0x80`;
- octet 4: transfer mode **`00`, circuit mode**, rate **`10000`, 64 kbit/s** → `0x90`;
- octet 5: layer 1 ident `01`, user information layer 1 protocol **`00010`, G.711 µ-law**
  (`00011` is A-law) → `0xA2`.

So the element is `04 03 80 90 A2`: identifier, length 3, then the three octets. The **called party
number** starts with an octet that gives the **type of number** (`010` national, `001`
international) and the **numbering plan** (`0001`, the ISDN/telephony plan of E.164), then the
digits as characters in International Alphabet No. 5 (IA5, now ITU-T T.50's International Reference Alphabet, per [Wikipedia](https://en.wikipedia.org/wiki/T.50_%28standard%29)) (§4.5.8). A national number in the E.164 plan gives `0xA1`.

```show
title: "A PBX's call setup, element by element"
text: "The office PBX places a call to 212 555 0199 on B channel 1 of its PRI. Step through the information elements the CO reads, in order."
simplifies: "Only five elements are shown, and the channel identification's contents are summarized. The numbers are fictional; the codes are Q.931's (Table 4-3, §4.5.5, §4.5.8)."
stage:
  nodes:
    pbx: {at: [40, 130], kind: pbx, label: "office PBX"}
    co: {at: [460, 130], kind: exchange, label: "CO"}
  links: [pbx-co]
simulate:
  - caption: "The header: protocol discriminator 0x08, call reference 0x0042, message type 0x05, the setup message. Everything after it is information elements."
    send:
      - {from: pbx, to: co, label: "SETUP header", pdu: {proto: Q.931, PD: "0x08", CRV: "0x0042", MsgType: "0x05 SETUP"}}
  - caption: "Bearer capability, 04 03 80 90 A2: speech, circuit mode, 64 kbit/s, G.711 µ-law. The CO now knows this is a 64 kbit/s speech call in µ-law."
    send:
      - {from: pbx, to: co, label: "IE 0x04 bearer capability", color: "#1971c2", pdu: {proto: Q.931 IE, id: "0x04", length: "3", octet 3: "0x80 speech", octet 4: "0x90 circuit, 64 kbit/s", octet 5: "0xA2 G.711 µ-law"}}
  - caption: "Channel identification, 0x18: the PBX asks for B channel 1."
    send:
      - {from: pbx, to: co, label: "IE 0x18 channel: B1", color: "#1971c2"}
  - caption: "Calling party number (0x6C) and called party number (0x70). The called number's first content octet, 0xA1, says national number in the E.164 plan; the digits follow as characters."
    send:
      - {from: pbx, to: co, label: "IE 0x6C calling, 0x70 called", color: "#1971c2", pdu: {proto: Q.931 IE, id: "0x70 called party number", type/plan: "0xA1 national, E.164", digits: "2125550199 (IA5)"}}
  - caption: "What you end with: the CO answers CALL PROCEEDING on B1. A `SETUP` is a header and a list of tagged elements, each carrying its own length."
    send:
      - {from: co, to: pbx, label: "CALL PROCEEDING (B1)", color: "#2b8a3e"}
```

## When the answer never comes: Q.931 timers

**The problem.** The call ladder above shows each state waiting for the next message. A message can
be lost, or the far end can fail. Without a limit on each wait, a B channel could stay reserved for
a call that will never connect or never clear.

**The fix: a timer for every wait.** Q.931 defines the user-side states (§2.1.1), and Table 9-2
gives the timers that guard them, with their defaults:

- **`T303`, 4 s** (Call Initiated, `U1`): started when `SETUP` is sent. If nothing comes back, the user
  sends `SETUP` once more; if it expires a second time, the user clears the call, sends `RELEASE
  COMPLETE` and returns to Null.
- **`T310`, 30 to 120 s** (Outgoing Call Proceeding, `U3`): started by `CALL PROCEEDING`. If no
  `ALERTING`, `CONNECT`, `DISCONNECT` or `PROGRESS` follows, the user sends `DISCONNECT`.
- **`T313`, 4 s** (Connect Request, `U8`): an answering user that sent `CONNECT` and gets no `CONNECT
  ACKNOWLEDGE` sends `DISCONNECT`.
- **`T305`, 30 s** (Disconnect Request, `U11`): started by sending `DISCONNECT`. If neither `RELEASE`
  nor `DISCONNECT` comes back, the user sends `RELEASE`.
- **`T308`, 4 s** (Release Request, `U19`): started by sending `RELEASE`. On the first expiry the user
  sends `RELEASE` again; on the second, it puts the B channel into a maintenance condition and
  releases the call reference.

The network side keeps its own states, `N0` to `N25` (§2.1.2), and its own timers (Table 9-1). The
pattern is the same at both ends: every request either gets its answer, or a timer turns the
silence into a clean release. `T308`'s last step matters most. A B channel that cannot be confirmed
idle is taken out of service rather than offered to the next call.

```show
title: "A lost SETUP and a lost RELEASE: T303 and T308 at work"
text: "A PBX places a call over its PRI. Step through Q.931's user-side timers as one SETUP and, later, one RELEASE go missing."
simplifies: "One PBX and one switch; the Q.921 retransmissions underneath are left out, and the conversation in the middle is skipped. Timer values are Q.931's defaults (Table 9-2)."
stage:
  nodes:
    pbx: {at: [40, 130], kind: pbx, label: "office PBX"}
    co: {at: [460, 130], kind: exchange, label: "CO"}
  links: [pbx-co]
tables:
  "PBX's call (user side)":
    columns: [state, timer, "on expiry"]
    rows:
      - ["U1 Call Initiated", "T303 4 s", "resend SETUP"]
simulate:
  - caption: "The PBX sends SETUP, enters Call Initiated (U1) and starts T303, 4 seconds. The message is lost."
    send:
      - {from: pbx, to: co, label: "SETUP", color: "#c92a2a", drop: "lost"}
  - caption: "T303 expires. The PBX sends SETUP a second time and restarts T303. This time the CO answers CALL PROCEEDING: Outgoing Call Proceeding (U3), and T310 now guards the wait for ALERTING."
    send:
      - {from: pbx, to: co, label: "SETUP (again)", color: "#e8590c"}
      - {from: co, to: pbx, label: "CALL PROCEEDING", color: "#2b8a3e", at: 0.4}
    tables: {"PBX's call (user side)": {set: [["U3 Outgoing Proceeding", "T310 30–120 s", "send DISCONNECT"]]}}
  - caption: "The call is answered. Later the far party hangs up, so the CO sends DISCONNECT. The PBX answers RELEASE, enters Release Request (U19) and starts T308, 4 seconds. The RELEASE COMPLETE is lost."
    send:
      - {from: co, to: pbx, label: "DISCONNECT", color: "#1971c2"}
      - {from: pbx, to: co, label: "RELEASE", color: "#1971c2", at: 0.3}
      - {from: co, to: pbx, label: "RELEASE COMPLETE", color: "#c92a2a", at: 0.6, drop: "lost"}
    tables: {"PBX's call (user side)": {set: [["U19 Release Request", "T308 4 s", "resend, then maintenance"]]}}
  - caption: "T308 expires for the first time, so the PBX sends RELEASE again and restarts T308. Again no RELEASE COMPLETE comes back."
    send:
      - {from: pbx, to: co, label: "RELEASE (again)", color: "#e8590c"}
  - caption: "What you end with: if T308 expires a second time, the PBX puts that B channel into a maintenance condition and frees the call reference. No channel stays half-used, and none is reused before it is known to be idle."
    ports: {pbx:co: {text: "B1 in maintenance", tone: warn}}
```

## ITU-T Q.850 cause codes and call failures

When a call clears or fails, the Q.931 message carries a **Cause Information Element**, defined in
**ITU-T Recommendation Q.850**. Engineers don't have to guess why a call dropped. They read the
exact cause value:

| Q.850 Cause | Name | Meaning |
|---|---|---|
| **1** | Unallocated (unassigned) number | The dialed number does not exist in routing tables |
| **16** | Normal call clearing | One party hung up normally |
| **17** | User busy | The destination line is already on a call |
| **34** | No circuit / channel available | All trunks or B channels are busy (congestion) |

```show
title: "Q.931 failure case: busy line (Cause 17) and full trunk (Cause 34)"
text: See how Q.850 cause codes tell the PBX exactly why an outbound call failed without tying up a B channel.
simplifies: Two independent failed attempts shown in sequence.
stage:
  nodes:
    pbx: {at: [40, 120], kind: pbx, label: "Office PBX"}
    co: {at: [460, 120], kind: exchange, label: "Carrier CO"}
  links:
    - {pbx-co: "PRI D (Ch24)"}
tables:
  "Q.850 diagnostics":
    columns: [attempt, response, "Q.850 cause"]
    rows: []
simulate:
  - caption: "Attempt 1: PBX sends SETUP for a subscriber who is already on another call. The CO returns RELEASE COMPLETE with Cause 17 (User busy)."
    send:
      - {from: pbx, to: co, label: "D: SETUP", color: "#1c7ed6"}
      - {from: co, to: pbx, label: "D: RELEASE COMP (c17)", color: "#c92a2a", at: 0.5, pdu: {proto: ITU-T Q.931 / Q.850, Message: "RELEASE COMPLETE", Cause: "17 User busy"}}
    tables: {"Q.850 diagnostics": {set: [["Attempt 1", "RELEASE COMPLETE", "17 (User busy)"]]}}
    ports: {co:pbx: {text: "Cause 17", tone: warn}}
  - caption: "Attempt 2: All downstream carrier trunks are full. The CO rejects SETUP immediately with Cause 34 (No circuit/channel available), so the PBX can try a backup carrier."
    send:
      - {from: pbx, to: co, label: "D: SETUP", color: "#1c7ed6"}
      - {from: co, to: pbx, label: "D: RELEASE COMP (c34)", color: "#c92a2a", at: 0.5, pdu: {proto: ITU-T Q.931 / Q.850, Message: "RELEASE COMPLETE", Cause: "34 No circuit avail"}}
    tables: {"Q.850 diagnostics": {set: [["Attempt 2", "RELEASE COMPLETE", "34 (No circuit)"]]}}
    ports: {co:pbx: {text: "Cause 34", tone: bad}}
```

## Why PRI became the classic PBX trunk

Before ISDN PRI, a 200-person office needed dozens of single POTS lines or robbed-bit T1s. Those
meant slow analog dialing, no reliable control of outbound Caller ID, and a 56 kbit/s limit for
data. One **ISDN PRI** gave the PBX:

- **23 (T1) or 30 (E1) clear 64 kbit/s calls at once**, over one cable.
- **Direct Inward Dialing (DID):** the carrier could route a whole block of 100 or 1,000 phone
  numbers onto one PRI. It passed the dialed digits in the Q.931 `Called Party Number` IE, so the
  PBX could ring the right desk phone at once.
- **Fast setup:** the whole number goes in one `SETUP` message, instead of digits played out over a
  voice channel.
- **Exact cause codes:** Q.850 causes let the PBX fail over to a backup trunk automatically.

The card below follows two calls in on a PRI. The first rings an extension by its DID digits. The
second finds every B channel busy.

```show
title: "DID on a PRI: the carrier sends the digits, the PBX rings the desk"
text: Watch the carrier pass the dialed number to the PBX in a Q.931 SETUP, then turn a call away when all B channels are busy.
simplifies: One T1 PRI (23B+D). CALL PROCEEDING, ALERTING and the release messages are left out; the carrier sends the last four digits.
stage:
  nodes:
    caller: {at: [40, 120], kind: phone, label: "outside caller"}
    co: {at: [200, 120], kind: exchange, label: "carrier switch"}
    pbx: {at: [380, 120], kind: pbx, label: "office PBX"}
    desk: {at: [540, 60], kind: phone, label: "ext 2001"}
    desk2: {at: [540, 180], kind: phone, label: "ext 2002"}
  links:
    - caller-co
    - {co-pbx: "PRI 23B+D"}
    - pbx-desk
    - pbx-desk2
tables:
  "PRI channels":
    columns: [channel, state]
    rows:
      - ["B1–B22", "in use"]
      - ["B23", idle]
      - ["D (ch 24)", signaling]
simulate:
  - caption: "A caller dials +1 206 555 2001, one of the office's DID numbers. The carrier picks the free B channel and sends a SETUP on the D channel."
    send:
      - {path: [co, pbx], label: "SETUP", color: "#1c7ed6", pdu: {proto: Q.931, "Called number": "2001", "Channel ID": "B23"}}
    tables: {"PRI channels": {set: [["B1–B22", "in use"], ["B23", "call to 2001"], ["D (ch 24)", signaling]]}}
  - caption: "The PBX matches 2001 to an extension and rings that desk. No operator, no menu: the digits did the routing."
    send:
      - {path: [pbx, desk], label: "ring", color: "#2f9e44"}
    ports: {pbx:desk: {text: "ringing", tone: ok}}
  - caption: "A second caller tries 2002 while all 23 B channels are busy. The carrier cannot offer a channel, so the call fails with Q.850 cause 34, no circuit/channel available."
    send:
      - {path: [caller, co], label: "call to 2002", color: "#c92a2a"}
    ports: {co:caller: {text: "cause 34", tone: bad}}
```

```quiz
question: "On a North American T1 ISDN PRI (23B+D), which channel carries Q.921/Q.931 signaling for all 23 voice calls?"
choices:
  - text: "Channel 24, a dedicated 64 kbit/s out-of-band D channel"
    correct: true
    why: "T1 PRI uses Channels 1–23 as clear 64 kbit/s B channels and Channel 24 as the 64 kbit/s D channel (on E1 PRI 30B+D, Timeslot 16 is the D channel)."
  - text: "Bit 8 robbed from frames 6 and 12 of every B channel"
    why: "Robbed-bit signaling is used on legacy CAS T1 trunks, not ISDN PRI; PRI keeps all 23 B channels completely clear at 64 kbit/s."
  - text: "The 1-bit framing bit (F-bit) of the T1 frame"
    why: "The F-bit is only 8 kbit/s and handles ESF alignment, CRC-6 and FDL, not Q.931 call control."
```

```quiz
question: "A company's PRI voice gateway shows Q.921 LAPD in state TEI_ASSIGNED instead of MULTIPLE_FRAME_ESTABLISHED. What happens when someone tries to place an outbound call?"
choices:
  - text: "No Q.931 SETUP message can be delivered, so all outbound and inbound calls fail even if physical T1 framing is up"
    correct: true
    why: "Q.931 rides inside Q.921 LAPD Layer 2 frames; until LAPD reaches MULTIPLE_FRAME_ESTABLISHED on the D channel, Layer 3 call signaling cannot flow."
  - text: "Calls automatically fall back to robbed-bit signaling on Channel 1"
    why: "A PRI circuit does not fall back to robbed-bit signaling when LAPD fails."
  - text: "Voice works normally, but Caller ID is missing"
    why: "Without Layer 2 on the D channel, no call setup occurs at all — neither voice nor Caller ID."
```

```quiz
question: "In a Q.931 debug trace on a PBX trunk, an outbound call fails immediately with Q.850 Cause 34. What does that point to?"
choices:
  - text: "No circuit or B channel is available (trunk congestion or channel mismatch), rather than a wrong phone number"
    correct: true
    why: "Cause 34 means No circuit/channel available; a wrong/non-existent number would return Cause 1 (Unallocated number) and a busy phone would return Cause 17 (User busy)."
  - text: "The remote user hung up normally after answering"
    why: "Normal hang-up is Cause 16 (Normal call clearing)."
  - text: "The dialed phone number does not exist"
    why: "Non-existent numbers return Cause 1 (Unallocated/unassigned number)."
```

```quiz
question: "Two terminals on a BRI S/T bus start sending D-channel frames in the same bit. At the first bit where they differ, one sends 0 and the other 1. What happens?"
choices:
  - text: "The terminal that sent 1 sees a 0 in the echo, stops at once and waits; the other's frame goes through untouched"
    correct: true
    why: "In I.430's pseudo-ternary code a 0 is a pulse and a 1 is no signal (§5.5), so the NT echoes 0; a terminal whose echo differs from what it sent ceases transmission immediately (§6.1.5)."
  - text: "Both frames are destroyed and both terminals retransmit after a random delay"
    why: "I.430 has no random back-off: the collision is detected bit by bit through the D-echo channel and only the losing terminal stops (§6.1.5)."
  - text: "The NT1 queues both frames and sends them in turn"
    why: "The NT only echoes D bits (§6.1.2); access is resolved by the terminals' own monitoring (§6.1.3 to §6.1.5)."
```

```quiz
question: "A new ISDN phone on a BRI sends Identity request in a frame with SAPI 63 and TEI 127. Why those values?"
choices:
  - text: "SAPI 63 is Layer 2 management, and TEI 127 is the group TEI that every terminal and the network accept, since the phone has no TEI yet"
    correct: true
    why: "Q.921 Table 2 gives SAPI 63 to Layer 2 management, §3.3.4.1 defines 127 as the group TEI, and §5.3 sends TEI management messages in UI frames with SAPI 63 and TEI 127."
  - text: "SAPI 63 is call control and TEI 127 is the highest automatic TEI"
    why: "Call control is SAPI 0 (Table 2); automatic TEIs run from 64 to 126, and 127 is the group TEI (Table 3, §3.3.4.1)."
  - text: "They are the values used on a PRI"
    why: "A PRI's single signaling connection uses TEI 0 with SAPI 0 (Q.921 Annex A)."
```

## Summary

- ISDN carries digital channels all the way to the customer, through two standard interfaces: a small one (BRI, 2B+D) and a large one (PRI, 23B+D or 30B+D).
- B channels carry the calls at a clear 64 kbit/s each, and one shared D channel carries the signaling for all of them.
- On a BRI bus, terminals listen to the echo of the D channel; at the first differing bit the one that sent a 1 stops, and the winner's frame is untouched.
- Q.921 gives each terminal an address, numbers the frames and resends lost ones; without Layer 2 up, no call can be set up.
- Q.931 sets up and clears calls with a ladder of messages, tied together by a call reference.
- Each message is a header and a list of information elements that say what kind of call it is, which channel to use and which number to ring.
- A timer guards every wait, so a lost message ends in a retry or a clean release, never in a channel reserved forever.
- Q.850 cause codes say why a call ended, so an engineer or a PBX can tell a busy phone from a full trunk.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| B channel | a clear 64 kbit/s channel for voice or data | Concepts for this lesson |
| D channel | the packet-switched channel that carries the signaling for all the B channels | Concepts for this lesson |
| Reference point | a named boundary between two groups of functions on a customer's ISDN line | BRI vs PRI and the reference points (R, S/T, U) |
| Network Termination 1 (NT1) | the box that joins the carrier's 2-wire loop to the 4-wire indoor bus | BRI vs PRI and the reference points (R, S/T, U) |
| D-echo channel (E bit) | the network side's copy of each D bit, which lets terminals detect a collision | The S/T bus: I.430's 48-bit frame and D-channel contention |
| LAPD (Q.921) | the Layer 2 protocol that delivers D-channel frames reliably and in order | Layer 2 on the D channel: Q.921 (LAPD) |
| SAPI | the address field that names the service a frame is for; 0 is call control | Who's who on the D channel: SAPI, TEI and reliable delivery |
| TEI | the address field that names the terminal; 0 on a PRI | Who's who on the D channel: SAPI, TEI and reliable delivery |
| Call reference | the number that ties all the messages of one call together | Layer 3 call control: Q.931 messages and call ladder |
| Information element (IE) | one tagged item in a Q.931 message, such as the called number | Layer 3 call control: Q.931 messages and call ladder |
| Cause code (Q.850) | the number that says why a call cleared or failed | ITU-T Q.850 cause codes and call failures |
| Direct Inward Dialing (DID) | routing a block of numbers to one PRI and passing the dialed digits to the PBX | Why PRI became the classic PBX trunk |

## Check your understanding

1. What is the difference between Q.921 and Q.931 on an ISDN D channel?

   <details class="deeper"><summary>Answer</summary>

   Q.921 (LAPD) is the Layer 2 data-link protocol that frames, sequences and error-checks messages
   between the PBX and the CO (`SAPI`, `TEI`, `SABME`/`UA`/`RR`). Q.931 is the Layer 3 call-control
   protocol carried inside Q.921 frames (`SETUP`, `ALERTING`, `CONNECT`, `DISCONNECT`).

   </details>

2. Why does a single Q.931 message need a Call Reference Value (CRV)?

   <details class="deeper"><summary>Answer</summary>

   One D channel carries signaling for up to 23 (T1) or 30 (E1) simultaneous calls. The CRV tags
   every Q.931 message so both ends know which specific call it belongs to.

   </details>

3. What job does the NT1 perform on an ISDN BRI line?

   <details class="deeper"><summary>Answer</summary>

   The NT1 terminates the carrier's 2-wire `U` copper local loop and converts it into the 4-wire
   `S/T` bus inside the customer's premises.

   </details>

## Where you'll see this

- `pstn-reading-ss7-signalling-between-switches`: how the carrier's CO turns your Q.931 `SETUP`
  into a **Signaling System No. 7 (SS7) ISDN User Part (ISUP) Initial Address Message (`IAM`)**, to
  route the call across the core PSTN.
- `pstn-reading-the-road-to-ip-telephony`: how VoIP gateways map Q.931 messages directly to SIP.
- **In VoIP:** Q.931 call states (`SETUP` → `CALL PROCEEDING` → `ALERTING` → `CONNECT` →
  `DISCONNECT`) map closely onto SIP (`INVITE` → `100 Trying` → `180 Ringing` → `200 OK` →
  `BYE`). SIP gateways carry Q.850 causes directly in the `Reason: Q.850;cause=16` header (Request
  for Comments (RFC) 3326), covered in `voip-reading-sip-call-flow` and
  `voip-reading-pbx-trunks-and-numbering`.

## Reference

- [ITU-T Recommendation I.430 (11/95)](https://www.itu.int/rec/T-REC-I.430): Basic user-network interface — Layer 1 specification (§5.4 48-bit frames in 250 µs at 192 kbit/s, Tables 2 and 3; §5.5 pseudo-ternary code; §6.1 D-echo channel, priority thresholds 8/9 and 10/11, collision detection)
- [ITU-T Recommendation I.411 (03/93)](https://www.itu.int/rec/T-REC-I.411): ISDN user-network interfaces — reference configurations (§3 functional groups NT1, NT2, TE1, TE2, TA; reference points R, S, T; §3.2 Note 2, no reference point on the transmission line)
- Cisco, [ISDN BRI Network Modules](https://www.cisco.com/c/en/us/td/docs/routers/access/interfaces/nm/hardware/installation/guide/ConntBRI.html): BRI S/T modules use an external NT1, BRI U modules a built-in NT1
- [ITU-T Recommendation I.431](https://www.itu.int/rec/T-REC-I.431): Primary rate user-network interface — Layer 1 specification (PRI 23B+D and 30B+D)
- [ITU-T Recommendation Q.921 (09/97)](https://www.itu.int/rec/T-REC-Q.921): ISDN user-network interface — Data link layer specification (Table 2 SAPI values; §3.3.4 and Table 3 TEI ranges and group TEI 127; §5.3 TEI assignment with Ri and Ai; §5.6.7 and §5.7 T200 recovery and re-establishment; §5.9 T200, N200, k, T202, T203 defaults; Annex A TEI 0 with SAPI 0)
- [ITU-T Recommendation Q.931](https://www.itu.int/rec/T-REC-Q.931): ISDN user-network interface Layer 3 specification for basic call control (header layout, messages and states; Table 4-3 information element identifiers; §4.5.5 bearer capability and §4.5.8 called party number codings; §2.1 call states; Table 9-2 user-side timers T303, T305, T308, T310, T313; 05/98 edition)
- [ITU-T Recommendation Q.850](https://www.itu.int/rec/T-REC-Q.850): Usage of cause and location in the Digital Subscriber Signaling System No. 1 and the Signaling System No. 7 ISDN User Part (Causes 1, 16, 17, 34)
- [RFC 3326](https://www.rfc-editor.org/rfc/rfc3326.html): The Reason Header Field for the Session Initiation Protocol (carrying Q.850 cause values in SIP)
- CCITT, [Blue Book Volume III, Fascicle III.7: ISDN general structure and service capabilities, Recommendations I.110 to I.257](https://search.itu.int/history/HistoryDigitalCollectionDocLibrary/4.260.43.en.1017.pdf), Melbourne 1988 (scan by the ITU Library): I.110 (Malaga-Torremolinos, 1984) definition of an ISDN, end-to-end digital connectivity and a limited set of multi-purpose interfaces; I.120 (1984) 64 kbit/s connections, dedicated networks, one or more decades of transition (BRI vs PRI and the reference points; Introduction)
