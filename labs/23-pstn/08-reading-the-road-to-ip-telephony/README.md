# The road to IP telephony: H.323, MGCP, gateways and SIP

Until IP telephony arrived, office buildings had **two completely separate networks**. Copper
pairs and T1/E1 trunks served the **Public Switched Telephone Network (PSTN)**. Ethernet switches
and Internet Protocol (IP) routers served the computers. Running both meant double the cabling and
double the hardware. It also meant paying for dedicated 64 kbit/s circuits that sat idle in every
pause in speech.

This final lesson in the PSTN series traces how voice moved onto IP:

- early desktop apps;
- **H.323**;
- the **Media Gateway Control Protocol (MGCP)** and **H.248/Megaco**;
- **PSTN gateways** and **T.38 fax**;
- the arrival of the **Session Initiation Protocol (SIP)**.

Then it hands you on to the IP telephony series.

## Concepts for this lesson

These are the terms the lesson uses. Each section below explains them in more depth.

- **Voice over IP (VoIP):** speech cut into IP packets, so voice shares the same network as data.
  The packets travel in the Real-time Transport Protocol (RTP).
- **H.323:** a 1996 suite for multimedia over IP from the International Telecommunication Union
  Telecommunication Standardization Sector (ITU-T). It combines three parts: H.225.0 (gatekeeper
  messages and Q.931 call signalling), H.245 (negotiating the media) and gatekeepers. Its messages
  are compact binary, written in Abstract Syntax Notation One (ASN.1) and encoded with the Packed
  Encoding Rules (PER).
- **MGCP and H.248 / Megaco:** "decomposed gateway" protocols, defined in Request for Comments (RFC)
  3435 and ITU-T H.248.1. A smart central **Call Agent**, or Media Gateway Controller (MGC), gives
  orders to simple **Media Gateways (MGs)**: create, modify and delete connections (`CRCX`, `MDCX`,
  `DLCX`). This is a master-slave design.
- **Media Gateway and Signalling Gateway:** devices on the border between the PSTN and IP. The Media
  Gateway converts Time-Division Multiplexing (TDM) G.711 timeslots into RTP packets. The Signalling
  Gateway translates Q.931, or the ISDN User Part (ISUP) of Signalling System No. 7 (SS7), into IP
  signalling.
- **SIP:** the text-based, peer-to-peer session control protocol of the Internet Engineering Task
  Force (IETF): RFC 2543 in 1999, then RFC 3261 in 2002. It became the universal standard for VoIP.
- **T.38:** an ITU-T standard for real-time Group 3 fax over IP. The gateway demodulates the fax
  tones into sturdy digital IP packets, instead of trusting them to an audio codec.

## From two networks to one

```mermaid
flowchart TD
  A["1995: First PC VoIP (VocalTec)"] --> B["1996: ITU-T H.323 (telecom-style suite)"]
  B --> C["1999–2003: MGCP & H.248/Megaco (split Call Agent / Gateway)"]
  C --> D["1999–2002: IETF SIP (RFC 2543 -> RFC 3261)"]
  D --> E["Today: All-IP cores, SIP trunks & copper PSTN retirement"]
```

Why did enterprises and carriers embrace VoIP?

1. **One converged network.** One Ethernet cable to a desk can serve both a computer and an IP
   phone, and even power the phone (Power over Ethernet). No parallel voice wiring, and no
   proprietary Private Branch Exchange (PBX) racks.
2. **Sharing and compression.** Silence suppression and modern codecs shrink voice far below a
   fixed 64 kbit/s Digital Signal 0 (DS0). And idle moments carry data traffic at once.
3. **Features in software.** Call routing, voicemail-to-email, video, presence and mobile clients
   run on standard servers instead of proprietary telecom hardware.

## Early VoIP and ITU-T H.323 (1996)

VocalTec's 1995 *Internet Phone* proved that real-time voice over the public Internet was possible.
Now the telecom world needed an open standard, so phones and gateways from different vendors could
talk. The ITU-T answered first, in **1996**, with **H.323**.

H.323 was written by Integrated Services Digital Network (ISDN) engineers. So it moved ISDN almost
directly onto IP, as a **multi-protocol suite**:

- **H.225.0 RAS (Registration, Admission and Status):** talks to an optional **Gatekeeper**, the
  directory and admission server, over the User Datagram Protocol (UDP).
- **H.225.0 Call Signalling:** literally ITU-T Q.931 (`SETUP`, `ALERTING`, `CONNECT`), carried over
  a Transmission Control Protocol (TCP) connection on port 1720.
- **H.245 Control Protocol:** opens a *second* TCP connection, on a port chosen at run time, just to
  negotiate codecs (the Terminal Capability Set) and open the RTP channels.

```show
title: "An H.323 call setup: Gatekeeper, H.225.0 Q.931 and H.245"
text: Watch how classic H.323 required multiple separate signalling exchanges and TCP connections before audio could flow.
simplifies: Classic H.323v1 non-fast-start flow shown; later H.323v2 added Fast Connect to combine H.225.0 and H.245.
stage:
  nodes:
    epA: {at: [40, 150], kind: phone, label: "H.323 Phone A"}
    gk: {at: [290, 20], kind: server, label: "Gatekeeper"}
    epB: {at: [540, 150], kind: phone, label: "H.323 Phone B"}
  links:
    - epA-gk
    - gk-epB
    - {epA-epB: "IP network"}
tables:
  "H.323 channels opened":
    columns: [channel, protocol, purpose]
    rows: []
simulate:
  - caption: "Step 1 (H.225.0 RAS): Phone A asks the Gatekeeper (ARQ) for permission and Phone B's IP address; the Gatekeeper replies (ACF)."
    send:
      - {from: epA, to: gk, label: "RAS ARQ", color: "#1c7ed6", pdu: {proto: H.225.0 RAS, Msg: "Admission Request", Transport: "UDP"}}
      - {from: gk, to: epA, label: "RAS ACF", color: "#2b8a3e", at: 0.5}
    tables: {"H.323 channels opened": {set: [["1. RAS", "UDP", "Gatekeeper admission"]]}}
  - caption: "Step 2 (H.225.0 Call Signalling): Phone A opens TCP port 1720 to Phone B and sends binary-encoded Q.931 SETUP -> ALERTING -> CONNECT."
    send:
      - {from: epA, to: epB, label: "H.225 SETUP (TCP 1720)", color: "#1c7ed6", pdu: {proto: H.225.0 Q.931, Encoding: "ASN.1 PER binary", Msg: "SETUP"}}
      - {from: epB, to: epA, label: "H.225 CONNECT", color: "#2b8a3e", at: 0.5}
    tables: {"H.323 channels opened": {set: [["2. H.225.0", "TCP 1720", "Q.931 call control"]]}}
  - caption: "Step 3 (H.245): Both phones open a second dynamic TCP connection to exchange codec capabilities and OpenLogicalChannel before RTP voice finally starts."
    send:
      - {from: epA, to: epB, label: "H.245 Capabilities", color: "#1c7ed6", pdu: {proto: H.245, Transport: "Dynamic TCP", Action: "Codec negotiation"}}
      - {from: epA, to: epB, label: "RTP voice (UDP)", color: "#e8590c", at: 0.6}
    tables: {"H.323 channels opened": {set: [["3. H.245", "Dynamic TCP", "codecs & ports"], ["4. RTP", "Dynamic UDP", "voice media"]]}}
    ports: {epA:epB: {text: "4 channels!", tone: warn}}
```

H.323 worked, and it dominated early company VoIP and video conferencing. But it felt heavy to
Internet engineers. Messages were binary, in **ASN.1 PER**: unreadable without a decoder. And it
opened several TCP and UDP ports chosen at run time. That made H.323 notoriously painful behind
Network Address Translation (NAT) and firewalls.

## MGCP and H.248 / Megaco: the decomposed gateway

Carriers replacing giant Class 5 switches liked a different model: **keep the intelligence in a
central server, and make the edge gateways simple and cheap**.

In this **master-slave** design, a central **Call Agent** (the MGC) owns all dial plans and call
states. The **MGs** simply obey orders to connect a copper line or a TDM timeslot to an RTP stream:

- **MGCP (RFC 3435):** uses simple text verbs, such as `CRCX` (Create Connection), `MDCX` (Modify
  Connection), `DLCX` (Delete Connection), `RQNT` (Request Notification, of off-hook or digits) and
  `NTFY` (Notify).
- **H.248 / Megaco (ITU-T H.248.1):** a joint ITU-T and IETF successor to MGCP, designed for large
  carrier-grade gateways. It supports both text and binary encodings.

Here is an MGCP `CRCX` command, adapted from RFC 3435. It tells a gateway to attach analogue port
`aaln/1` to a new RTP stream:

```text
CRCX 1204 aaln/1@rgw-2567.whatever.net MGCP 1.0
C: A3C47F21456789F0
L: p:10, a:PCMU
M: recvonly
```

```show
title: "MGCP / H.248: a smart Call Agent controlling dumb Media Gateways"
text: Watch the Call Agent orchestrate two Media Gateways using CRCX and MDCX so RTP flows directly between them.
simplifies: Endpoint off-hook notification (NTFY) and digit collection already completed before CRCX.
stage:
  nodes:
    mg1: {at: [40, 160], kind: gateway, label: "Media GW A"}
    ca: {at: [290, 20], kind: server, label: "Call Agent (MGC)"}
    mg2: {at: [540, 160], kind: gateway, label: "Media GW B"}
  links:
    - {mg1-ca: "MGCP/H.248"}
    - {ca-mg2: "MGCP/H.248"}
    - {mg1-mg2: "IP / RTP"}
tables:
  "Call Agent view":
    columns: [step, target, command]
    rows: []
simulate:
  - caption: "The Call Agent sends CRCX (Create Connection) to Media GW A. GW A allocates an RTP port and returns its Session Description Protocol (SDP) info in a 200 OK."
    send:
      - {from: ca, to: mg1, label: "CRCX (create)", color: "#1c7ed6", pdu: {proto: MGCP (RFC 3435), Verb: "CRCX", Mode: "recvonly"}}
      - {from: mg1, to: ca, label: "200 OK (SDP A)", color: "#2b8a3e", at: 0.5}
    tables: {"Call Agent view": {set: [["1", "GW A", "CRCX -> got SDP A"]]}}
  - caption: "The Call Agent sends CRCX to Media GW B containing GW A's SDP. GW B allocates its RTP port and returns SDP B."
    send:
      - {from: ca, to: mg2, label: "CRCX (with SDP A)", color: "#1c7ed6"}
      - {from: mg2, to: ca, label: "200 OK (SDP B)", color: "#2b8a3e", at: 0.5}
    tables: {"Call Agent view": {set: [["2", "GW B", "CRCX -> got SDP B"]]}}
  - caption: "The Call Agent sends MDCX (Modify Connection) to GW A with GW B's SDP and mode sendrecv. RTP voice now flows directly between GW A and GW B."
    send:
      - {from: ca, to: mg1, label: "MDCX (SDP B, sendrecv)", color: "#2b8a3e"}
      - {from: mg1, to: mg2, label: "RTP voice (G.711)", color: "#e8590c", at: 0.5}
    tables: {"Call Agent view": {set: [["3", "GW A <-> GW B", "direct RTP active"]]}}
    ports: {mg1:mg2: {text: "RTP direct", tone: ok}}
```

MGCP and H.248 are still widely used inside carrier access networks, for example for cable-modem
voice ports and carrier trunk gateways. But they were never meant for peer-to-peer calls between
independent companies across the Internet.

## SIP arrives — and why it won

In March **1999**, the IETF published **RFC 2543**, specifying SIP. The definitive **RFC 3261**
followed in June **2002**.

SIP looked nothing like binary telecom specs. It looked like the web's **Hypertext Transfer
Protocol (HTTP)** and email's **Simple Mail Transfer Protocol (SMTP)**:

```text
INVITE sip:+12125550199@carrier.example SIP/2.0
Via: SIP/2.0/UDP 192.0.2.10:5060;branch=z9hG4bK776asdhds
From: "Alice" <sip:+14155550100@office.example>;tag=1928301774
To: <sip:+12125550199@carrier.example>
Call-ID: a84b4c76e66710@192.0.2.10
CSeq: 314159 INVITE
Content-Type: application/sdp
```

Why did SIP win over H.323 and MGCP for general IP telephony?

| Feature | H.323 | MGCP / H.248 | SIP (RFC 3261) |
|---|---|---|---|
| **Architecture** | Peer-to-peer + Gatekeeper | Master–slave (MGC → MG) | Peer-to-peer + optional Proxies |
| **Encoding** | Binary (ASN.1 PER) | Text (or binary in H.248) | Plain human-readable text |
| **Media negotiation** | Separate TCP H.245 channel | SDP inside `CRCX`/`MDCX` | SDP carried right inside `INVITE` / `200 OK` |
| **Debuggability** | Requires binary decoder | Easy to read | Easy to read (like HTTP) |

## Bridging the worlds: PSTN gateways (Q.931 and ISUP to SIP)

VoIP did not replace the PSTN overnight. For decades, IP phones had to call older landlines and
mobile phones. That job belongs to **PSTN gateways**. They are often split in two: a **Signalling
Gateway** for SS7 and ISDN control, and a **Media Gateway** that converts 64 kbit/s TDM DS0s into
RTP packets.

Standards define exact translations between the older PSTN messages and SIP:

- **RFC 3398**: ISUP to SIP;
- **RFC 4497**: the signalling between PBXs to SIP (QSIG-to-SIP);
- **RFC 3372**: SIP for Telephones (SIP-T).

| ISDN Q.931 | SS7 ISUP | SIP (RFC 3261 / RFC 3398) | Meaning |
|---|---|---|---|
| `SETUP` | `IAM` | `INVITE` | Initiate a new call |
| `CALL PROCEEDING` | — | `100 Trying` | Digits received, routing in progress |
| `ALERTING` | `ACM` | `180 Ringing` / `183 Session Progress` | Far phone is ringing |
| `CONNECT` | `ANM` | `200 OK` (+ `ACK`) | Far party answered |
| `DISCONNECT` / `RELEASE` | `REL` (+ `RLC`) | `BYE` (+ `200 OK`) | Hang up and free resources |

```show
title: "A PSTN gateway translating ISDN Q.931 SETUP into SIP INVITE"
text: Watch a border gateway bridge an ISDN Primary Rate Interface (PRI) trunk on the left with a SIP phone on the right.
simplifies: Media conversion (DS0 G.711 <-> RTP G.711) happens inside the same gateway box; provisional 100 Trying is combined with CALL PROCEEDING.
stage:
  nodes:
    co: {at: [40, 120], kind: exchange, label: "PSTN CO (PRI)"}
    gw: {at: [290, 120], kind: gateway, label: "Voice Gateway"}
    sip: {at: [540, 120], kind: phone, label: "SIP Phone"}
  links:
    - {co-gw: "ISDN PRI"}
    - {gw-sip: "SIP / RTP"}
tables:
  "gateway translation":
    columns: ["PSTN side (Q.931)", "IP side (SIP)"]
    rows: []
simulate:
  - caption: "A PSTN caller dials an office extension. The carrier's Central Office (CO) sends Q.931 SETUP on the PRI D channel; the gateway translates it into a SIP INVITE with an SDP G.711 offer."
    send:
      - {from: co, to: gw, label: "Q.931 SETUP (B1)", color: "#1c7ed6", pdu: {proto: ITU-T Q.931, Message: "SETUP", Channel: "B1", Called: "2125550199"}}
      - {from: gw, to: sip, label: "SIP INVITE (SDP)", color: "#1c7ed6", at: 0.5, pdu: {proto: SIP (RFC 3261), Method: "INVITE", To: "+12125550199", Codec: "PCMU"}}
    tables: {"gateway translation": {set: [[SETUP, INVITE]]}}
  - caption: "The SIP phone rings and returns 180 Ringing. The gateway translates that into Q.931 ALERTING toward the PSTN CO."
    send:
      - {from: sip, to: gw, label: "SIP 180 Ringing", color: "#2b8a3e"}
      - {from: gw, to: co, label: "Q.931 ALERTING", color: "#2b8a3e", at: 0.5}
    tables: {"gateway translation": {set: [[ALERTING, "180 Ringing"]]}}
  - caption: "The SIP phone answers with 200 OK (SDP). The gateway sends SIP ACK, sends Q.931 CONNECT to the CO, and bridges B1's 64 kbit/s PCM directly into RTP packets."
    send:
      - {from: sip, to: gw, label: "SIP 200 OK", color: "#2b8a3e"}
      - {from: gw, to: co, label: "Q.931 CONNECT", color: "#2b8a3e", at: 0.4}
      - {path: [co, gw, sip], label: "B1 PCM <-> RTP", color: "#e8590c", at: 0.8}
    tables: {"gateway translation": {set: [[CONNECT, "200 OK (+ ACK)"]]}}
    ports: {co:gw: {text: "B1 64k", tone: ok}, gw:sip: {text: "RTP G.711", tone: ok}}
  - caption: "When the SIP user hangs up (SIP BYE), the gateway sends Q.931 DISCONNECT with Q.850 Cause 16 and tears down both legs cleanly."
    send:
      - {from: sip, to: gw, label: "SIP BYE", color: "#c92a2a"}
      - {from: gw, to: co, label: "Q.931 DISCONNECT (c16)", color: "#c92a2a", at: 0.5}
    tables: {"gateway translation": {set: [["DISCONNECT (c16)", BYE]]}}
```

A **softswitch** is a call agent: a phone switch built as software on servers. When a softswitch
had to talk to the SS7 network, it didn't buy SS7 links of its own. A signalling gateway carries
ISUP over IP with **Signalling Transport (SIGTRAN)**. The SS7 user parts, such as ISUP, stay the
same. IP replaces the lower SS7 layers, levels 2 and 3 of the Message Transfer Part (MTP2 and
MTP3). The pieces are:

- **MTP3 User Adaptation (M3UA)**, RFC 4666, which offers ISUP the same service MTP3 did;
- the **Stream Control Transmission Protocol (SCTP)**, RFC 9260, underneath it.

```figure
type: stack
title: ISUP carried over IP by SIGTRAN (M3UA)
note: "Layering from RFC 4666 §1.3. SCTP is RFC 9260."
layers:
  - {name: "ISUP", note: "the same call-control messages as on an SS7 link"}
  - {name: "M3UA", note: "offers ISUP the MTP3 service, point codes included"}
  - {name: "SCTP", note: "reliable, message-based, several streams and addresses"}
  - {name: "IP", note: "the carrier's data network"}
```

```show
title: "A signalling gateway joins SS7 to a softswitch"
text: Follow one call from an SS7 switch to a SIP phone, through a signalling gateway and a media gateway.
simplifies: The signalling gateway and the softswitch are separate boxes here; many products build them into one. Only the setup messages are shown.
stage:
  nodes:
    ssp: {at: [40, 120], kind: exchange, label: "SS7 switch"}
    sg: {at: [210, 40], kind: gateway, label: "signalling gateway"}
    mgc: {at: [380, 40], kind: server, label: "softswitch (MGC)"}
    mg: {at: [210, 200], kind: gateway, label: "media gateway"}
    phone: {at: [540, 120], kind: phone, label: "SIP phone"}
  links:
    - {ssp-sg: "SS7 link"}
    - {sg-mgc: "M3UA/SCTP"}
    - {ssp-mg: "T1 trunk"}
    - mg-mgc
    - mgc-phone
    - mg-phone
simulate:
  - caption: "The SS7 switch sends an IAM for trunk circuit 7 over its SS7 link, exactly as it would to another switch."
    send:
      - {path: [ssp, sg], label: "IAM", color: "#1c7ed6", pdu: {proto: ISUP, Message: IAM, CIC: "7"}}
  - caption: "The signalling gateway keeps the ISUP message as it is and carries it over IP in M3UA, on an SCTP association to the softswitch."
    send:
      - {path: [sg, mgc], label: "IAM in M3UA", color: "#1c7ed6", pdu: {proto: "M3UA / SCTP", Payload: "ISUP IAM", CIC: "7"}}
  - caption: "The softswitch tells the media gateway to connect circuit 7 to RTP, and invites the SIP phone."
    send:
      - {path: [mgc, mg], label: "connect CIC 7", color: "#e67700"}
      - {path: [mgc, phone], label: "INVITE", color: "#e67700", pdu: {proto: SIP, Method: INVITE}}
  - caption: "Once the phone answers, voice flows as TDM on the T1 and as RTP on the IP side, with the media gateway converting between them."
    send:
      - {path: [ssp, mg, phone], label: "voice", color: "#2f9e44"}
```

## T.38 fax over IP and retiring the old PSTN

One old PSTN service refused to move quietly onto VoIP: **Group 3 fax machines**. A fax machine is
a sensitive, high-speed analogue modem working inside the 300–3400 Hz voice band. Human ears barely
notice one lost 20 ms RTP voice packet, or a little jitter (uneven packet timing). A fax modem does.
It loses its carrier synchronisation and aborts the page.

**ITU-T Recommendation T.38** solves this with **fax relay**:

1. The originating gateway does not send the fax tones as raw G.711 audio. It demodulates them into
   clean digital **T.38** packets.
2. The packets cross the IP network, with built-in redundancy over UDP, or over reliable TCP.
3. The far gateway turns them back into crisp analogue tones for the receiving fax machine.

```show
title: "Why raw G.711 breaks fax — and how ITU-T T.38 fax relay saves it"
text: Contrast a lost audio packet aborting a pass-through fax with redundant T.38 fax relay across IP.
simplifies: T.38 UDP Transport Layer (UDPTL) redundancy shown as sending each fax packet twice so a single drop does not break the page.
stage:
  nodes:
    f1: {at: [40, 120], icon: "📠", label: "Fax A"}
    gw1: {at: [190, 120], kind: gateway, label: "GW A (T.38)"}
    ip: {at: [340, 120], kind: cloud, label: "IP network"}
    gw2: {at: [480, 120], kind: gateway, label: "GW B (T.38)"}
    f2: {at: [610, 120], icon: "📠", label: "Fax B"}
  links:
    - f1-gw1
    - gw1-ip
    - ip-gw2
    - gw2-f2
tables:
  "fax transport":
    columns: [mode, "a lost packet", outcome]
    rows:
      - ["G.711 pass-through", "modem tones garbled", "page fails"]
simulate:
  - caption: "G.711 pass-through: a single dropped RTP packet breaks the fax modem's delicate timing, causing Fax B to abort the transmission."
    send:
      - {path: [f1, gw1, ip], label: "G.711 fax tone", color: "#c92a2a", drop: "packet lost"}
    ports: {ip:gw2: {text: "fax abort", tone: bad}}
  - caption: "T.38 fax relay: GW A demodulates the fax signal into T.38 digital packets with redundancy. Even if one packet drops, GW B reconstructs the data and remodulates clean tones for Fax B."
    send:
      - {from: f1, to: gw1, label: "fax tones", color: "#1c7ed6"}
      - {path: [gw1, ip, gw2], label: "T.38 IFP (redundant)", color: "#2b8a3e", at: 0.4, pdu: {proto: ITU-T T.38, Mode: "Fax relay", Transport: "UDPTL + redundancy"}}
      - {from: gw2, to: f2, label: "clean fax tones", color: "#2b8a3e", at: 0.8}
    tables: {"fax transport": {set: [["ITU-T T.38 relay", "recovered via redundancy", "page succeeds"]]}}
    ports: {gw2:f2: {text: "page OK", tone: ok}}
```

Today the century-old copper PSTN is being retired worldwide. In Europe, one example is
Openreach's U.K. PSTN switch-off programme. In North America it happens under the Federal
Communications Commission's copper retirement rules. Carriers are taking out Class 5 TDM switches,
ISDN Basic Rate Interface (BRI) and PRI circuits, and copper local loops. Fibre broadband and all-IP
SIP networks replace them.

Yet every idea from this series still runs inside every SIP trunk and VoIP phone on Earth: 64 kbit/s
G.711, E.164 numbers, Dual-Tone Multi-Frequency (DTMF) digits, echo cancellation, Q.850 cause codes
and call state machines.

```quiz
question: "Why did SIP (RFC 3261) largely displace ITU-T H.323 for general IP telephony?"
choices:
  - text: "SIP uses human-readable HTTP-style text and carries SDP media offers right inside INVITE/200 OK instead of binary ASN.1 and multiple dynamic TCP channels"
    correct: true
    why: "Combining call control and SDP codec negotiation in a single text protocol made SIP far easier to debug, extend and traverse firewalls than H.323's separate H.225.0 + H.245 binary TCP streams."
  - text: "H.323 could only carry text messages and never supported voice"
    why: "H.323 carried voice and video over RTP widely in the late 1990s and 2000s; its drawback was protocol complexity, not lack of voice."
  - text: "SIP eliminated the need for RTP to carry voice packets"
    why: "SIP is only signalling; voice media still travels in RTP packets (negotiated via SDP)."
```

```quiz
question: "How does MGCP / H.248 differ architecturally from SIP?"
choices:
  - text: "MGCP and H.248 are master-slave protocols where a central Call Agent commands dumb Media Gateways, whereas SIP is a peer-to-peer signalling protocol"
    correct: true
    why: "A decomposed gateway splits intelligence (Call Agent / MGC) from hardware ports (MG) using commands like CRCX and DLCX."
  - text: "MGCP carries voice packets directly inside TCP instead of RTP"
    why: "MGCP is strictly a control protocol; the Media Gateways still exchange voice directly over UDP/RTP."
  - text: "MGCP runs only on analogue rotary phones"
    why: "MGCP runs over IP between a Call Agent and Media Gateways (which may themselves terminate analogue or TDM lines)."
```

```quiz
question: "A border gateway receives a Q.931 ALERTING (or SS7 ISUP ACM) from the PSTN while setting up an outbound call from a SIP phone. Which SIP response does it send back?"
choices:
  - text: "180 Ringing (or 183 Session Progress if early in-band audio is present)"
    correct: true
    why: "RFC 3398 maps ISUP ACM / Q.931 ALERTING to SIP 180 Ringing (or 183 Session Progress for early media)."
  - text: "200 OK"
    why: "200 OK corresponds to Q.931 CONNECT / ISUP ANM (when the far party actually answers)."
  - text: "BYE"
    why: "BYE corresponds to Q.931 DISCONNECT / ISUP REL (call teardown)."
```

```quiz
question: "Why do VoIP networks use ITU-T T.38 instead of simply sending Group 3 fax tones inside a normal G.711 voice call?"
choices:
  - text: "Fax modems are intolerant of IP jitter and packet loss; T.38 demodulates the fax at the gateway into resilient digital packets with redundancy"
    correct: true
    why: "A lost audio packet can break an analogue fax modem's carrier sync, whereas T.38 fax relay recovers lost packets and regenerates clean tones at the far gateway."
  - text: "G.711 cannot carry frequencies between 300 Hz and 3400 Hz"
    why: "G.711 was built specifically for 300–3400 Hz; the problem on IP is packet loss and jitter, not G.711's audio band."
  - text: "T.38 compresses fax pages into 64 kbit/s SS7 ISUP messages"
    why: "T.38 runs over IP (typically UDP/UDPTL or TCP) between media gateways, not over SS7."
```

## Check your understanding

1. What are the two distinct jobs performed at a PSTN-to-VoIP border (Signalling Gateway vs Media
   Gateway)?

   <details class="deeper"><summary>Answer</summary>

   The Signalling Gateway translates control messages between ISDN Q.931 or SS7 ISUP and SIP (or
   carries SS7 over IP via SIGTRAN). The Media Gateway converts 64 kbit/s TDM DS0 voice timeslots
   into IP RTP packets (and vice versa).

   </details>

2. In an MGCP call, what do the verbs `CRCX`, `MDCX` and `DLCX` instruct a Media Gateway to do?

   <details class="deeper"><summary>Answer</summary>

   `CRCX` creates a new media connection (allocating an RTP port), `MDCX` modifies an existing
   connection (for example, adding the remote SDP and switching to `sendrecv`), and `DLCX` tears the
   connection down.

   </details>

3. Which SIP messages correspond to Q.931 `SETUP`, `ALERTING`, `CONNECT` and `DISCONNECT`?

   <details class="deeper"><summary>Answer</summary>

   `INVITE`, `180 Ringing` (or `183 Session Progress`), `200 OK` (followed by `ACK`), and `BYE`.

   </details>

## Where you'll see this

You now have the full foundation of the telephone network — from copper loops and 64 kbit/s Pulse Code Modulation (PCM) to
T1/E1, ISDN Q.931, SS7 ISUP and PSTN gateways.

- **Next step — start the IP telephony (SIP) series:** Continue directly to
  `voip-reading-voice-over-ip-basics` (*Voice over IP basics: codecs, packets, delay and quality*),
  where that 64 kbit/s G.711 DS0 becomes RTP packets, followed by `voip-reading-sip-fundamentals`
  and `voip-reading-sip-call-flow` for SIP in full detail.

## Reference

- [ITU-T Recommendation H.323](https://www.itu.int/rec/T-REC-H.323): Packet-based multimedia communications systems (1996 suite: H.225.0 RAS/Q.931 and H.245)
- [RFC 3435](https://www.rfc-editor.org/rfc/rfc3435): Media Gateway Control Protocol (MGCP) Version 1.0 (`CRCX`, `MDCX`, `DLCX`, Call Agent and Media Gateway model)
- [ITU-T Recommendation H.248.1](https://www.itu.int/rec/T-REC-H.248.1): Gateway control protocol (Megaco)
- [RFC 2543](https://www.rfc-editor.org/rfc/rfc2543) (March 1999) and [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261) (June 2002): SIP — Session Initiation Protocol
- [RFC 3398](https://www.rfc-editor.org/rfc/rfc3398): ISUP to SIP Mapping; [RFC 4497](https://www.rfc-editor.org/rfc/rfc4497): QSIG and SIP; [RFC 3372](https://www.rfc-editor.org/rfc/rfc3372): SIP-T
- [ITU-T Recommendation T.38](https://www.itu.int/rec/T-REC-T.38): Procedures for real-time Group 3 facsimile communication over IP networks
- [ITU-T Recommendation X.680](https://www.itu.int/rec/T-REC-X.680) and [X.691](https://www.itu.int/rec/T-REC-X.691): Abstract Syntax Notation One (ASN.1) and its Packed Encoding Rules (PER), used by H.225.0 and H.245
- [RFC 4666](https://www.rfc-editor.org/rfc/rfc4666): SS7 MTP3 User Adaptation Layer (M3UA); [RFC 9260](https://www.rfc-editor.org/rfc/rfc9260): Stream Control Transmission Protocol (SCTP)
- [Openreach: the UK PSTN switch-off (Digital Voice)](https://www.openreach.co.uk/orpg/home/updates/briefings/thedigitalfuture.do)
