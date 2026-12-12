# SS7: common-channel signalling between telephone switches

In the previous lesson you saw how **Integrated Services Digital Network (ISDN) Q.931** connects a customer's Private Branch Exchange
(PBX) to its local Central Office (CO). Once a call enters the carrier's core network, however, it
may cross multiple tandem switches, toll offices and competing carriers before reaching the
destination phone.

The protocol that connects those switches — and powers toll-free `800` numbers, Caller ID and
keeping your phone number when you switch carriers — is **Signalling System No. 7 (SS7)**, defined
by the International Telecommunication Union Telecommunication Standardization Sector (ITU-T) in
the **Q.700–Q.764** series.

## Concepts for this lesson

- **In-band signalling:** Sending trunk control tones (such as 2600 Hz) inside the same audio path that carries human speech.
- **Common Channel Signalling (CCS):** Separating call-control messages onto a dedicated, out-of-band packet-switched network that subscribers cannot touch.
- **Service Switching Point (SSP):** A voice telephone switch (Class 5 end office or tandem) that originates, terminates or switches voice trunks and speaks SS7.
- **Signal Transfer Point (STP):** A high-reliability packet router in the SS7 network (deployed in redundant mated pairs) that forwards SS7 messages between SSPs and SCPs.
- **Service Control Point (SCP):** A central SS7 database server queried for toll-free number translation, Local Number Portability (LNP) and intelligent-network services.
- **Message Transfer Part (MTP):** SS7's lower transport layers (MTP1 physical, MTP2 data link, MTP3 routing by Point Code).
- **ISDN User Part (ISUP):** The SS7 call-control protocol (`IAM`, `ACM`, `ANM`, `REL`, `RLC`) that reserves and releases voice circuits between SSPs.
- **SCCP and TCAP:** Signalling Connection Control Part (global-title routing) and Transaction Capabilities Application Part (request/reply transactions) used to query SCP databases.

## Why in-band signalling had to go

Before Common Channel Signalling, long-distance trunks signalled call state by playing audible tones
straight down the voice channel. In North America, an idle trunk carried a continuous **2600 Hz**
tone; seizing the trunk turned the tone off, and multi-frequency (MF) tones dialled the digits.

That created three severe problems:

1. **Slow setup and wasted trunks:** A call had to seize a full end-to-end voice circuit across the
   country just to dial digits — and if the far phone was busy, the whole voice path had been tied
   up for seconds for nothing.
2. **No signalling during an active call:** You could not easily pass rich data (Caller ID, redirect
   reasons, database lookups) while people were talking.
3. **Toll fraud ("phone phreaking"):** Because the 2600 Hz supervisory tone lived inside the same
   audio band as the caller's microphone, anyone with a tone generator ("blue box") could dial a
   free number, blow a 2600 Hz whistle into the handset to trick the distant toll switch into
   dropping the far leg while keeping the trunk open, and then play MF tones to dial anywhere in the
   world for free.

```show
title: "The in-band signalling flaw: 2600 Hz tone fraud"
text: See why carrying trunk control inside the voice path allowed a caller to hijack a long-distance trunk.
simplifies: Classic Bell System single-frequency 2600 Hz trunk supervision; MF key-pulse and start tones are condensed.
stage:
  nodes:
    caller: {at: [40, 120], kind: phone, label: "Caller (blue box)"}
    eo: {at: [200, 120], kind: exchange, label: "Local CO"}
    toll: {at: [370, 120], kind: exchange, label: "Toll switch"}
    far: {at: [530, 120], kind: phone, label: "International"}
  links:
    - caller-eo
    - {eo-toll: "in-band"}
    - toll-far
tables:
  "toll switch view":
    columns: [event, "trunk state", billing]
    rows:
      - ["dial toll-free", connected, "$0.00"]
simulate:
  - caption: "Caller dials a toll-free number. Local CO opens an in-band trunk to the Toll switch and starts $0 billing."
    send:
      - {path: [caller, eo, toll], label: "free call", color: "#1c7ed6"}
  - caption: "Caller plays a 2600 Hz tone into the mouthpiece. Because control shares the voice band, the Toll switch mistakes it for an on-hook disconnect and resets its outgoing trunk — while Local CO still sees a free call."
    send:
      - {path: [caller, eo, toll], label: "2600 Hz spoof", color: "#c92a2a", pdu: {proto: In-band SF, Tone: "2600 Hz", Source: "Caller audio!"}}
    tables: {"toll switch view": {set: [["2600 Hz heard", "seized · ready", "still $0 at CO"]]}}
    ports: {toll:eo: {text: "hijacked", tone: bad}}
  - caption: "Caller plays MF trunk digits to route an international call directly through the Toll switch without Local CO billing it."
    send:
      - {path: [caller, eo, toll, far], label: "MF digits -> free call", color: "#c92a2a"}
```

Moving signalling onto a **separate packet-switched network (SS7)** that subscriber lines can never
inject audio into ended in-band tone fraud on every trunk it reached, and made setup faster: a whole
number goes across in one message instead of tones played out on each trunk in turn.

## SS7 architecture: SSP, STP, SCP and the protocol stack

An SS7 network is a dedicated, ultra-reliable packet network built from three node types:

- **SSP (Service Switching Point):** Every voice switch (Class 5 or tandem). It switches 64 kbit/s
  Time-Division Multiplexing (TDM) voice trunks on one side and sends/receives SS7 signalling packets on the other.
- **STP (Signal Transfer Point):** A packet switch that routes SS7 messages by **Point Code** (like
  an Internet Protocol (IP) router, using 14-bit ITU international or 24-bit American National Standards Institute (ANSI) North American addresses). STPs are
  always deployed in **mated pairs** connected in a quad mesh so no single link or STP failure can
  isolate a switch.
- **SCP (Service Control Point):** A central database queried over SS7 for toll-free (`800`)
  routing, Local Number Portability (LNP) and mobile roaming.

```figure
type: stack
title: The SS7 protocol stack (call setup vs database queries)
note: "Based on ITU-T Q.700. MTP1–3 provide reliable packet transport; ISUP handles voice trunks, SCCP/TCAP handle SCP databases."
layers:
  - {name: "ISUP (call control)  |  TCAP (database transactions)", note: "User & Application Parts"}
  - {name: "— (direct on MTP3)  |  SCCP (Global Title routing)", note: "Network-service extension for SCPs"}
  - {name: "MTP3 (Point Code routing & link failover)", note: "ITU-T Q.704"}
  - {name: "MTP2 (Framing, sequencing & error correction)", note: "ITU-T Q.703"}
  - {name: "MTP1 (Physical 56/64 kbit/s DS0 signalling link)", note: "ITU-T Q.702"}
```

Signal Transfer Points (STPs) come in mated pairs, and every switch has a link to both: losing one link, or one
STP, must not stop calls. The card shows MTP3 moving traffic to the other link.

```show
title: "Mated STPs: MTP3 moves signalling off a failed link"
text: Follow an ISUP message around a broken signalling link, using the changeover procedure of ITU-T Q.704.
simplifies: One switch, two STPs and one far switch; link sets and the retrieval of unacknowledged messages are left out.
stage:
  nodes:
    ssp1: {at: [40, 120], kind: exchange, label: "SSP A"}
    stp1: {at: [260, 40], kind: router, label: "STP 1"}
    stp2: {at: [260, 200], kind: router, label: "STP 2"}
    ssp2: {at: [480, 120], kind: exchange, label: "SSP B"}
  links:
    - {ssp1-stp1: "A-link 1"}
    - {ssp1-stp2: "A-link 2"}
    - {stp1-stp2: "C-link"}
    - stp1-ssp2
    - stp2-ssp2
simulate:
  - caption: "SSP A shares its signalling across both A-links. This IAM happens to go through STP 1."
    send:
      - {path: [ssp1, stp1, ssp2], label: "IAM", color: "#1c7ed6", pdu: {proto: ISUP, Message: IAM, CIC: "12"}}
  - caption: "A-link 1 fails. MTP2 on both ends notices the lost link, and MTP3 starts a changeover. Its Changeover Order (COO) goes to STP 1, the far end of the failed link, by another route: through STP 2 and the C-link."
    ports: {ssp1:stp1: {text: "link down", tone: bad}}
    send:
      - {path: [ssp1, stp2, stp1], label: "COO", color: "#e67700", pdu: {proto: MTP3, Message: "Changeover Order"}}
  - caption: "STP 1 answers with a Changeover Acknowledgement (COA) the same way. With the changeover done, the next message for SSP B takes A-link 2 through STP 2. The voice call on CIC 12 never noticed."
    send:
      - {path: [ssp1, stp2, ssp2], label: "ACM, ANM", color: "#2f9e44", pdu: {proto: ISUP, Message: "ACM / ANM", CIC: "12"}}
```

## Inside an ISUP message and a full call ladder

When SSP A wants to set up a voice call to SSP B, it uses **ISDN User Part (ISUP, ITU-T Q.763)**.
Every ISUP message carries an MTP3 **Routing Label** (Destination Point Code, Origination Point
Code, Signalling Link Selection), a **12-bit Circuit Identification Code (CIC)** naming the exact
64 kbit/s voice timeslot between SSP A and SSP B, and an 8-bit **Message Type**:

```figure
type: header
title: ITU-T Q.704 / Q.763 ISUP message (International 14-bit Point Codes)
note: "Layout from ITU-T Q.704 and Q.763. ANSI North America uses 24-bit Point Codes."
width: 32
fields:
  - {name: Destination Point Code, short: DPC, bits: 14, value: "2-104-1", about: "SS7 address of the destination switch"}
  - {name: Origination Point Code, short: OPC, bits: 14, value: "2-101-3", about: "SS7 address of the sending switch"}
  - {name: SLS, bits: 4, value: 12, about: "Signalling Link Selection (matches 4 LSBs of CIC to keep call messages in order)"}
  - {name: Circuit ID Code, short: CIC, bits: 12, value: 12, highlight: true, about: "Identifies the exact 64 kbit/s voice trunk timeslot between the two SSPs"}
  - {name: Spare, bits: 4, value: 0, about: "Reserved bits (set to 0)"}
  - {name: Message Type, short: MsgType, bits: 8, value: "0x01", highlight: true, about: "0x01 IAM, 0x06 ACM, 0x09 ANM, 0x0C REL, 0x10 RLC"}
  - {name: "Parameters (Fixed, Variable, Optional)", short: Parameters, bytes: var, about: "Called/Calling Party Number, Nature of Connection, Q.850 Cause Indicators"}
```

Here is the five-message ISUP call ladder across two SSPs and an STP:

```mermaid
sequenceDiagram
  participant A as SSP A (Origin)
  participant STP as STP (SS7 Router)
  participant B as SSP B (Destination)
  A->>STP: 1. IAM (CIC 12, Called +1-212-555-0199)
  STP->>B: 1. IAM (CIC 12)
  B->>STP: 2. ACM (CIC 12, ringing)
  STP->>A: 2. ACM (CIC 12)
  B->>STP: 3. ANM (CIC 12, answered — start billing)
  STP->>A: 3. ANM (CIC 12)
  Note over A,B: Two-way 64 kbit/s PCM voice on trunk CIC 12 (does NOT cross STP)
  A->>STP: 4. REL (CIC 12, Q.850 Cause 16)
  STP->>B: 4. REL (CIC 12)
  B->>STP: 5. RLC (CIC 12, circuit idle)
  STP->>A: 5. RLC (CIC 12)
```

Notice a crucial detail: **voice never touches the STP**. The STP routes tiny signalling packets
between SSP A and SSP B, while the 64 kbit/s voice flows directly across the TDM trunk (`CIC 12`)
connecting the two switches.

```show
title: "ISUP call setup and teardown across two SSPs and an STP"
text: Step through IAM, ACM, ANM, REL and RLC over SS7 while voice uses the direct trunk CIC 12.
simplifies: One STP shown instead of a mated pair; downstream subscriber local loops are omitted.
stage:
  nodes:
    sspA: {at: [60, 160], kind: exchange, label: "SSP A (OPC 101)"}
    stp: {at: [290, 30], kind: router, label: "STP (SS7 router)"}
    sspB: {at: [520, 160], kind: exchange, label: "SSP B (DPC 104)"}
  links:
    - {sspA-stp: "SS7 link"}
    - {stp-sspB: "SS7 link"}
    - {sspA-sspB: "TDM CIC 12"}
tables:
  "trunk CIC 12 state":
    columns: [message, "CIC 12", "call state"]
    rows:
      - [(idle), free, Idle]
simulate:
  - caption: "SSP A selects idle voice timeslot CIC 12 and sends an ISUP IAM (Initial Address Message) via the STP with the Called and Calling numbers."
    send:
      - {path: [sspA, stp, sspB], label: "ISUP IAM (CIC 12)", color: "#1c7ed6", pdu: {proto: SS7 ISUP, Message: "IAM (0x01)", CIC: "12", Called: "2125550199"}}
    tables: {"trunk CIC 12 state": {set: [[IAM, seized, "Routing / alerting"]]}}
  - caption: "SSP B checks that Bob's line is idle, starts ringing Bob's phone, and returns ACM (Address Complete Message) via the STP."
    send:
      - {path: [sspB, stp, sspA], label: "ISUP ACM (CIC 12)", color: "#1c7ed6", pdu: {proto: SS7 ISUP, Message: "ACM (0x06)", CIC: "12", Status: "Subscriber free"}}
    tables: {"trunk CIC 12 state": {set: [[ACM, "ringback", Ringing]]}}
    ports: {sspA:sspB: {text: "ringing", tone: warn}}
  - caption: "Bob answers! SSP B sends ANM (Answer Message). Billing starts and two-way 64 kbit/s voice flows directly over TDM trunk CIC 12 (bypassing the STP)."
    send:
      - {path: [sspB, stp, sspA], label: "ISUP ANM (CIC 12)", color: "#2b8a3e", pdu: {proto: SS7 ISUP, Message: "ANM (0x09)", CIC: "12", Event: "Answered"}}
      - {from: sspA, to: sspB, label: "64k voice (CIC 12)", color: "#e8590c", at: 0.5}
    tables: {"trunk CIC 12 state": {set: [[ANM, "active voice", Talking]]}}
    ports: {sspA:sspB: {text: "CIC 12 active", tone: ok}}
  - caption: "Alice hangs up. SSP A sends REL (Release) with Q.850 Cause 16; SSP B frees the timeslot and replies RLC (Release Complete) so CIC 12 can be reused."
    send:
      - {path: [sspA, stp, sspB], label: "ISUP REL (c16)", color: "#c92a2a", pdu: {proto: SS7 ISUP, Message: "REL (0x0C)", CIC: "12", Cause: "16 Normal clearing"}}
      - {path: [sspB, stp, sspA], label: "ISUP RLC (CIC 12)", color: "#c92a2a", at: 0.5}
    tables: {"trunk CIC 12 state": {set: [[RLC, free, Idle]]}}
    ports: {sspA:sspB: null}
```

What if Bob's line is already busy? SSP B does not send `ACM` or `ANM`; it immediately returns
`REL` with **Q.850 Cause 17 (User busy)**, and SSP A confirms with `RLC` — releasing `CIC 12` in
milliseconds without ever holding an active voice path.

```show
title: "STP failover: mated pairs keep SS7 alive when an STP fails"
text: See how MTP3 reroutes an ISUP IAM through the mated backup STP when the primary STP goes down.
simplifies: Cross-links (C-links) between the mated STP pair are omitted for clarity.
stage:
  nodes:
    sspA: {at: [40, 130], kind: exchange, label: "SSP A"}
    stp1: {at: [270, 30], kind: router, label: "STP-1 (primary)"}
    stp2: {at: [270, 230], kind: router, label: "STP-2 (mate)"}
    sspB: {at: [500, 130], kind: exchange, label: "SSP B"}
  links:
    - sspA-stp1
    - stp1-sspB
    - sspA-stp2
    - stp2-sspB
tables:
  "SSP A MTP3 linkset":
    columns: [via, state, traffic]
    rows:
      - [STP-1, active, "load-shared"]
      - [STP-2, active, "load-shared"]
simulate:
  - caption: "STP-1 suffers a hardware failure. MTP2 detects lost framing immediately and alerts MTP3 on SSP A."
    links: {sspA:stp1: down, stp1:sspB: down}
    tables: {"SSP A MTP3 linkset": {set: [[STP-1, failed, "none"]]}}
    ports: {sspA:stp1: {text: "link down", tone: bad}}
  - caption: "MTP3 shifts 100% of ISUP signalling to mated STP-2 within milliseconds. New calls continue setting up normally."
    send:
      - {path: [sspA, stp2, sspB], label: "ISUP IAM (via STP-2)", color: "#2b8a3e", pdu: {proto: MTP3 Changeover, Route: "STP-2 (mate)", Message: "ISUP IAM"}}
    tables: {"SSP A MTP3 linkset": {set: [[STP-2, active, "100% traffic"]]}}
    ports: {sspA:stp2: {text: "failover OK", tone: ok}}
```

## Database lookups: toll-free numbers and number portability

Because SS7 is a general-purpose packet network, switches do not only exchange ISUP trunk messages
with each other — they also query central **Service Control Points (SCPs)** using **SCCP** (which
routes by dialled digits, called **Global Title Translation**) and **TCAP** (which runs a quick
query/response transaction):

- **Toll-free (`1-800`) translation:** `1-800-555-0100` is not a real geographic destination. The
  originating SSP pauses call setup, sends a TCAP query to an SCP, and gets back the real
  geographic routing number (for example, a call centre in Dallas during business hours or Dublin at
  night) before sending ISUP `IAM`.
- **Local Number Portability (LNP):** Historically, the first six digits (`NPA-NXX`) uniquely named
  the owning carrier's Class 5 switch. Once regulators let customers keep their phone numbers when
  switching carriers, `NPA-NXX` could no longer be trusted alone. Before routing, the SSP queries an
  LNP SCP database, which returns a 10-digit **Location Routing Number (LRN)** identifying the
  switch that *currently* hosts that ported subscriber.

```show
title: "SCP database lookup: toll-free and Local Number Portability (LNP)"
text: Watch SSP A pause call setup to query an SCP over SCCP/TCAP, get the real routing number, then send ISUP IAM.
simplifies: Single STP and SCP shown; real networks use regional mated SCP databases.
stage:
  nodes:
    sspA: {at: [40, 160], kind: exchange, label: "SSP A"}
    stp: {at: [260, 160], kind: router, label: "STP"}
    scp: {at: [260, 20], kind: server, label: "SCP (LNP/800 DB)"}
    sspB: {at: [500, 160], kind: exchange, label: "Ported SSP B"}
  links:
    - sspA-stp
    - stp-scp
    - stp-sspB
tables:
  "routing lookup":
    columns: [step, protocol, result]
    rows:
      - ["1. Dialled", "local", "+1-212-555-0199"]
simulate:
  - caption: "SSP A sees that the NPA-NXX 212-555 is open to porting. Before seizing any trunk, it sends an SCCP/TCAP query via the STP to the LNP SCP."
    send:
      - {path: [sspA, stp, scp], label: "TCAP: LNP query", color: "#1c7ed6", pdu: {proto: SCCP / TCAP, Query: "LNP lookup", Dialled: "2125550199"}}
    tables: {"routing lookup": {set: [["2. Query", "SCCP/TCAP", "asking SCP for LRN"]]}}
  - caption: "The SCP replies with the Location Routing Number (LRN) pointing to Ported SSP B (the customer's new carrier)."
    send:
      - {path: [scp, stp, sspA], label: "TCAP: LRN -> SSP B", color: "#2b8a3e", pdu: {proto: SCCP / TCAP, LRN: "212-555-9000", Target: "SSP B"}}
    tables: {"routing lookup": {set: [["3. Reply", "SCCP/TCAP", "LRN -> Ported SSP B"]]}}
  - caption: "Now SSP A routes the ISUP IAM directly toward Ported SSP B carrying the LRN as the routing address and the original number in the Generic Address Parameter."
    send:
      - {path: [sspA, stp, sspB], label: "ISUP IAM (to SSP B)", color: "#2b8a3e"}
    ports: {stp:sspB: {text: "routed by LRN", tone: ok}}
```

```quiz
question: "In an SS7 ISUP call between SSP A and SSP B routed through an STP, which path does the actual 64 kbit/s voice audio take?"
choices:
  - text: "Directly over the TDM voice trunk (identified by the CIC) between SSP A and SSP B — voice never passes through the STP"
    correct: true
    why: "The STP only routes SS7 signalling packets (IAM, ACM, ANM, REL, RLC); voice travels directly on the TDM circuit named by the CIC."
  - text: "Encapsulated inside MTP3 packets through the STP"
    why: "SS7 signalling links are narrow 56/64 kbit/s control links and never carry customer voice media."
  - text: "Through the SCP database server so billing can monitor the audio"
    why: "The SCP only answers quick TCAP database queries before or during setup; it never carries voice media."
```

```quiz
question: "Why did moving from in-band 2600 Hz trunk signalling to SS7 stop classic 'blue box' toll fraud?"
choices:
  - text: "SS7 moves trunk control messages onto a separate packet network that subscriber audio paths cannot inject signals into"
    correct: true
    why: "A caller can still blow a 2600 Hz whistle into their handset, but it is just harmless audio inside the voice channel — switches only obey out-of-band SS7 ISUP messages."
  - text: "SS7 filters out all frequencies above 2000 Hz on voice calls"
    why: "PSTN voice channels still pass 300–3400 Hz; 2600 Hz simply no longer has any signalling meaning."
  - text: "SS7 encrypts analogue copper local loops"
    why: "SS7 operates between carrier switches, not on analogue local loops."
```

```quiz
question: "Which SS7 protocol pair is used when a switch queries a central SCP database for a toll-free 800 number or Local Number Portability (LNP) lookup?"
choices:
  - text: "SCCP and TCAP (riding over MTP1–3)"
    correct: true
    why: "SCCP provides Global Title Translation to route to the right database, and TCAP carries the request/response transaction; ISUP is for voice trunk setup."
  - text: "ISUP and Q.921"
    why: "ISUP sets up voice circuits between switches, and Q.921 is the ISDN Layer 2 protocol on a subscriber D channel."
  - text: "MTP1 and B8ZS"
    why: "MTP1 and B8ZS are physical/line-coding layers, not database transaction protocols."
```

## Check your understanding

1. What does the 12-bit Circuit Identification Code (CIC) inside an ISUP message identify?

   <details class="deeper"><summary>Answer</summary>

   It identifies the exact 64 kbit/s voice timeslot on the TDM trunk between the two adjacent SSPs
   that this call's `IAM`, `ACM`, `ANM`, `REL` and `RLC` messages control.

   </details>

2. Why are Signal Transfer Points (STPs) always deployed in mated pairs?

   <details class="deeper"><summary>Answer</summary>

   Because a single STP handles signalling for hundreds of switches; losing an unmated STP would
   prevent any new calls from being set up across an entire region. Mated pairs let MTP3 fail over
   in milliseconds with zero service interruption.

   </details>

3. What is the difference between ISUP `ACM` and ISUP `ANM`?

   <details class="deeper"><summary>Answer</summary>

   `ACM` (Address Complete Message) means the destination switch has received all digits and the
   called phone is ringing. `ANM` (Answer Message) means the called party actually picked up,
   connecting two-way audio and starting call billing.

   </details>

## Where you'll see this

- `pstn-reading-the-road-to-ip-telephony`: how VoIP media and signalling gateways bridge SS7 ISUP
  directly into Session Initiation Protocol (SIP) (and how Signalling Transport (SIGTRAN) carries SS7 over IP using Stream Control Transmission Protocol,
  SCTP).
- **In VoIP:** **Request for Comments (RFC) 3398** maps ISUP messages directly onto SIP (`IAM` ↔ `INVITE`, `ACM` ↔
  `180 Ringing` / `183 Session Progress`, `ANM` ↔ `200 OK`, `REL` ↔ `BYE` / `CANCEL` / `4xx–6xx`),
  and carrier interconnections still tunnel raw ISUP inside SIP bodies via **SIP for Telephones (SIP-T) (RFC 3372)**,
  covered starting in `voip-reading-sip-fundamentals` and `voip-reading-sip-call-flow`.

## Reference

- [ITU-T Recommendation Q.700](https://www.itu.int/rec/T-REC-Q.700): Introduction to CCITT Signalling System No. 7 (architecture, SSP/STP/SCP, protocol stack)
- [ITU-T Recommendation Q.704](https://www.itu.int/rec/T-REC-Q.704): Signalling network functions and messages (MTP3 Routing Label: DPC, OPC, SLS, failover)
- [ITU-T Recommendation Q.763](https://www.itu.int/rec/T-REC-Q.763): Signalling System No. 7 — ISDN User Part formats and codes (CIC, IAM, ACM, ANM, REL, RLC)
- [ITU-T Recommendation Q.764](https://www.itu.int/rec/T-REC-Q.764): Signalling System No. 7 — ISDN User Part signalling procedures
- [RFC 3398](https://www.rfc-editor.org/rfc/rfc3398): Integrated Services Digital Network (ISDN) User Part (ISUP) to Session Initiation Protocol (SIP) Mapping
- [RFC 3372](https://www.rfc-editor.org/rfc/rfc3372): Session Initiation Protocol for Telephones (SIP-T)
- [Local number portability: the LRN method](https://en.wikipedia.org/wiki/Local_number_portability)
- [Blue box: 2600 Hz and MF tone fraud](https://en.wikipedia.org/wiki/Blue_box)
