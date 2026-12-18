# ISDN BRI and PRI: end-to-end digital access and Q.931

By the 1980s, the core of the **Public Switched Telephone Network (PSTN)** was digital. Yet the last
mile to homes and offices was still an analogue **Plain Old Telephone Service (POTS)** copper pair.
And North American T1 trunks to company Private Branch Exchanges (PBXs) still relied on robbed-bit
signalling, which steals voice bits to carry call state.

**Integrated Services Digital Network (ISDN)** fixed both. It carried clear 64 kbit/s digital
channels all the way to the customer. It also moved call control onto its own separate digital
channel, the **D channel**. Most physical ISDN lines are gone now. But its call-control protocol
(**Q.931**) and its disconnect codes (**Q.850**) live on inside modern **Session Initiation
Protocol (SIP)** and **Voice over Internet Protocol (VoIP)** gateways.

## Concepts for this lesson

These are the terms the lesson uses. Each section below explains them in more depth.

- **Bearer channel (B channel):** a clear, untouched 64 kbit/s digital channel. It carries voice
  (G.711) or user data.
- **Delta channel (D channel):** a separate packet-switched signalling channel. It sets up, changes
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
  delivers signalling frames on the D channel reliably and in order.
- **Q.931:** the Layer 3 call-control protocol. It rides inside Q.921 frames. Its messages include
  `SETUP`, `CALL PROCEEDING`, `ALERTING`, `CONNECT`, `DISCONNECT`, `RELEASE` and `RELEASE COMPLETE`.
- **Q.850:** the standard **cause codes** inside Q.931 messages. They say *why* a call cleared or
  failed.

Q.921, Q.931, Q.850, I.430 and I.431 are all Recommendations of the International
Telecommunication Union Telecommunication Standardization Sector (ITU-T).

## BRI vs PRI and the reference points (R, S/T, U)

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
- **R interface:** the link between an older non-ISDN device, such as an analogue phone or fax
  machine, and a **Terminal Adapter (TA)**. The TA speaks ISDN on the `S/T` bus for it.

```show
title: "ISDN BRI reference points: R, S/T and U"
text: Trace how a legacy analogue phone and a native ISDN phone share a 2B+D BRI line through an NT1 to the Central Office.
simplifies: Power feeding on the S/T bus and Layer 1 activation frames (INFO 0–4) are omitted.
stage:
  nodes:
    pots: {at: [40, 50], kind: phone, label: "Analogue phone"}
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
      - [D, "16 kbit/s", "shared signalling"]
simulate:
  - caption: "The ISDN phone connects directly to the 4-wire S/T bus. The legacy analogue phone connects at reference point R through a Terminal Adapter (TA)."
    ports: {nt1:co: {text: "U · 2B+D", tone: info}}
  - caption: "Both phones place calls at the same time. Both send Q.931 SETUP messages over the shared 16 kbit/s D channel across S/T -> NT1 -> U to the CO."
    send:
      - {path: [isdn, nt1, co], label: "D: SETUP (B1)", color: "#1c7ed6"}
      - {path: [pots, ta, nt1, co], label: "D: SETUP (B2)", color: "#1c7ed6", at: 0.4}
  - caption: "The CO assigns B1 (64 kbit/s) to the ISDN phone and B2 (64 kbit/s) to the TA. Two independent clear digital calls run simultaneously over one copper pair."
    send:
      - {path: [isdn, nt1, co], label: "B1 voice (64k)", color: "#2b8a3e"}
      - {path: [ta, nt1, co], label: "B2 voice (64k)", color: "#e8590c", at: 0.3}
    tables: {"BRI channel allocation": {set: [[B1, "64 kbit/s", "ISDN phone"], [B2, "64 kbit/s", "Analogue via TA"]]}}
    ports: {nt1:co: {text: "2 active calls", tone: ok}}
```

## Layer 2 on the D channel: Q.921 (LAPD)

The D channel carries signalling as packets. Before any call-control message can travel, it needs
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
simplifies: Single PRI link (23B+D); Carrier CO's downstream SS7 signalling to the distant phone is covered in the next lesson.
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

## ITU-T Q.850 cause codes and call failures

When a call clears or fails, the Q.931 message carries a **Cause Information Element**, defined in
**ITU-T Recommendation Q.850**. Engineers don't have to guess why a call dropped. They read the
exact cause value:

| Q.850 Cause | Name | Meaning |
|---|---|---|
| **1** | Unallocated (unassigned) number | The dialled number does not exist in routing tables |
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
  - caption: "Attempt 1: PBX sends SETUP for a subscriber who is already on another call. The CO returns DISCONNECT/RELEASE COMPLETE with Cause 17 (User busy)."
    send:
      - {from: pbx, to: co, label: "D: SETUP", color: "#1c7ed6"}
      - {from: co, to: pbx, label: "D: RELEASE (Cause 17)", color: "#c92a2a", at: 0.5, pdu: {proto: ITU-T Q.931 / Q.850, Message: "RELEASE COMPLETE", Cause: "17 User busy"}}
    tables: {"Q.850 diagnostics": {set: [["Attempt 1", "RELEASE COMPLETE", "17 (User busy)"]]}}
    ports: {co:pbx: {text: "Cause 17", tone: warn}}
  - caption: "Attempt 2: All downstream carrier trunks are full. The CO rejects SETUP immediately with Cause 34 (No circuit/channel available), so the PBX can try a backup carrier."
    send:
      - {from: pbx, to: co, label: "D: SETUP", color: "#1c7ed6"}
      - {from: co, to: pbx, label: "D: RELEASE (Cause 34)", color: "#c92a2a", at: 0.5, pdu: {proto: ITU-T Q.931 / Q.850, Message: "RELEASE COMPLETE", Cause: "34 No circuit avail"}}
    tables: {"Q.850 diagnostics": {set: [["Attempt 2", "RELEASE COMPLETE", "34 (No circuit)"]]}}
    ports: {co:pbx: {text: "Cause 34", tone: bad}}
```

## Why PRI became the classic PBX trunk

Before ISDN PRI, a 200-person office needed dozens of single POTS lines or robbed-bit T1s. Those
meant slow analogue dialling, no reliable control of outbound Caller ID, and a 56 kbit/s limit for
data. One **ISDN PRI** gave the PBX:

- **23 (T1) or 30 (E1) clear 64 kbit/s calls at once**, over one cable.
- **Direct Inward Dialling (DID):** the carrier could route a whole block of 100 or 1,000 phone
  numbers onto one PRI. It passed the dialled digits in the Q.931 `Called Party Number` IE, so the
  PBX could ring the right desk phone at once.
- **Fast setup:** the whole number goes in one `SETUP` message, instead of digits played out over a
  voice channel.
- **Exact cause codes:** Q.850 causes let the PBX fail over to a backup trunk automatically.

```quiz
question: "On a North American T1 ISDN PRI (23B+D), which channel carries Q.921/Q.931 signalling for all 23 voice calls?"
choices:
  - text: "Channel 24, a dedicated 64 kbit/s out-of-band D channel"
    correct: true
    why: "T1 PRI uses Channels 1–23 as clear 64 kbit/s B channels and Channel 24 as the 64 kbit/s D channel (on E1 PRI 30B+D, Timeslot 16 is the D channel)."
  - text: "Bit 8 robbed from frames 6 and 12 of every B channel"
    why: "Robbed-bit signalling is used on legacy CAS T1 trunks, not ISDN PRI; PRI keeps all 23 B channels completely clear at 64 kbit/s."
  - text: "The 1-bit framing bit (F-bit) of the T1 frame"
    why: "The F-bit is only 8 kbit/s and handles ESF alignment, CRC-6 and FDL, not Q.931 call control."
```

```quiz
question: "A company's PRI voice gateway shows Q.921 LAPD in state TEI_ASSIGNED instead of MULTIPLE_FRAME_ESTABLISHED. What happens when someone tries to place an outbound call?"
choices:
  - text: "No Q.931 SETUP message can be delivered, so all outbound and inbound calls fail even if physical T1 framing is up"
    correct: true
    why: "Q.931 rides inside Q.921 LAPD Layer 2 frames; until LAPD reaches MULTIPLE_FRAME_ESTABLISHED on the D channel, Layer 3 call signalling cannot flow."
  - text: "Calls automatically fall back to robbed-bit signalling on Channel 1"
    why: "A PRI circuit does not fall back to robbed-bit signalling when LAPD fails."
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
  - text: "The dialled phone number does not exist"
    why: "Non-existent numbers return Cause 1 (Unallocated/unassigned number)."
```

The card below follows two calls in on a PRI. The first rings an extension by its DID digits. The
second finds every B channel busy.

```show
title: "DID on a PRI: the carrier sends the digits, the PBX rings the desk"
text: Watch the carrier pass the dialled number to the PBX in a Q.931 SETUP, then turn a call away when all B channels are busy.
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
      - ["D (ch 24)", signalling]
simulate:
  - caption: "A caller dials +1 206 555 2001, one of the office's DID numbers. The carrier picks the free B channel and sends a SETUP on the D channel."
    send:
      - {path: [co, pbx], label: "SETUP", color: "#1c7ed6", pdu: {proto: Q.931, "Called number": "2001", "Channel ID": "B23"}}
    tables: {"PRI channels": {set: [["B1–B22", "in use"], ["B23", "call to 2001"], ["D (ch 24)", signalling]]}}
  - caption: "The PBX matches 2001 to an extension and rings that desk. No operator, no menu: the digits did the routing."
    send:
      - {path: [pbx, desk], label: "ring", color: "#2f9e44"}
    ports: {pbx:desk: {text: "ringing", tone: ok}}
  - caption: "A second caller tries 2002 while all 23 B channels are busy. The carrier cannot offer a channel, so the call fails with Q.850 cause 34, no circuit/channel available."
    send:
      - {path: [caller, co], label: "call to 2002", color: "#c92a2a"}
    ports: {co:caller: {text: "cause 34", tone: bad}}
```

## Check your understanding

1. What is the difference between Q.921 and Q.931 on an ISDN D channel?

   <details class="deeper"><summary>Answer</summary>

   Q.921 (LAPD) is the Layer 2 data-link protocol that frames, sequences and error-checks messages
   between the PBX and the CO (`SAPI`, `TEI`, `SABME`/`UA`/`RR`). Q.931 is the Layer 3 call-control
   protocol carried inside Q.921 frames (`SETUP`, `ALERTING`, `CONNECT`, `DISCONNECT`).

   </details>

2. Why does a single Q.931 message need a Call Reference Value (CRV)?

   <details class="deeper"><summary>Answer</summary>

   One D channel carries signalling for up to 23 (T1) or 30 (E1) simultaneous calls. The CRV tags
   every Q.931 message so both ends know which specific call it belongs to.

   </details>

3. What job does the NT1 perform on an ISDN BRI line?

   <details class="deeper"><summary>Answer</summary>

   The NT1 terminates the carrier's 2-wire `U` copper local loop and converts it into the 4-wire
   `S/T` bus inside the customer's premises.

   </details>

## Where you'll see this

- `pstn-reading-ss7-signalling-between-switches`: how the carrier's CO turns your Q.931 `SETUP`
  into a **Signalling System No. 7 (SS7) ISDN User Part (ISUP) Initial Address Message (`IAM`)**, to
  route the call across the core PSTN.
- `pstn-reading-the-road-to-ip-telephony`: how VoIP gateways map Q.931 messages directly to SIP.
- **In VoIP:** Q.931 call states (`SETUP` → `CALL PROCEEDING` → `ALERTING` → `CONNECT` →
  `DISCONNECT`) map closely onto SIP (`INVITE` → `100 Trying` → `180 Ringing` → `200 OK` →
  `BYE`). SIP gateways carry Q.850 causes directly in the `Reason: Q.850;cause=16` header (Request
  for Comments (RFC) 3326), covered in `voip-reading-sip-call-flow` and
  `voip-reading-pbx-trunks-and-numbering`.

## Reference

- [ITU-T Recommendation I.430](https://www.itu.int/rec/T-REC-I.430): Basic user-network interface — Layer 1 specification (BRI 2B+D, S/T interface)
- [ITU-T Recommendation I.431](https://www.itu.int/rec/T-REC-I.431): Primary rate user-network interface — Layer 1 specification (PRI 23B+D and 30B+D)
- [ITU-T Recommendation Q.921](https://www.itu.int/rec/T-REC-Q.921): ISDN user-network interface — Data link layer specification (LAPD, SAPI, TEI)
- [ITU-T Recommendation Q.931](https://www.itu.int/rec/T-REC-Q.931): ISDN user-network interface Layer 3 specification for basic call control (header layout, messages and states)
- [ITU-T Recommendation Q.850](https://www.itu.int/rec/T-REC-Q.850): Usage of cause and location in the Digital Subscriber Signalling System No. 1 and the Signalling System No. 7 ISDN User Part (Causes 1, 16, 17, 34)
- [RFC 3326](https://www.rfc-editor.org/rfc/rfc3326): The Reason Header Field for the Session Initiation Protocol (carrying Q.850 cause values in SIP)
