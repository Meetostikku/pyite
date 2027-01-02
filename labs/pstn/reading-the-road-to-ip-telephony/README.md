# The road to IP telephony: H.323, MGCP, gateways and SIP

## Introduction

**The problem.** Until Internet Protocol (IP) telephony arrived, office buildings had **two completely separate
networks**. Copper pairs and T1/E1 trunks served the **Public Switched Telephone Network (PSTN)**.
Ethernet switches and IP routers served the computers. Running both meant double the cabling and double
the hardware. It also meant paying for dedicated 64 kbit/s circuits that sat idle in every pause in
speech.

**Where it came from.** The first lesson, `pstn-reading-a-history-of-telephony`, told how in 1995
VocalTec's *Internet Phone* sent calls as IP packets. This lesson picks up there: the standards that
followed, starting with H.323 from the International Telecommunication Union Telecommunication
Standardization Sector (ITU-T) in 1996, and the gateways that joined the new packet networks to the
Integrated Services Digital Network (ISDN) and Signaling System No. 7 (SS7) signaling of `pstn-reading-isdn-bri-and-pri` and
`pstn-reading-ss7-signalling-between-switches`.

**Where this lesson fits.** This final lesson of the telephone network (PSTN) module traces how voice moved onto IP:

- early desktop apps;
- **H.323**;
- the **Media Gateway Control Protocol (MGCP)** and **H.248/Megaco**;
- **PSTN gateways** and **T.38 fax**;
- the arrival of the **Session Initiation Protocol (SIP)**.

Then it hands you on to the area's second module, IP telephony, which starts with
`voip-reading-voice-over-ip-basics`.

## Before you start

This lesson assumes the rest of this series, above all ISDN's Q.931 call messages, SS7's ISUP messages
and the 64 kbit/s G.711 channel. From IP networking, you should know IP addresses, the Transmission
Control Protocol (TCP) and User Datagram Protocol (UDP) and their ports, the Domain Name System (DNS),
and what a firewall and address translation do.

## Concepts for this lesson

These are the terms the lesson uses. Each section below explains them in more depth.

- **Voice over IP (VoIP):** speech cut into IP packets, so voice shares the same network as data.
  The packets travel in the Real-time Transport Protocol (RTP).
- **H.323:** a 1996 suite for multimedia over IP from the International Telecommunication Union
  Telecommunication Standardization Sector (ITU-T). It combines three parts: H.225.0 (gatekeeper
  messages and Q.931 call signaling), H.245 (negotiating the media) and gatekeepers. Its messages
  are compact binary, written in Abstract Syntax Notation One (ASN.1) and encoded with the Packed
  Encoding Rules (PER).
- **MGCP and H.248 / Megaco:** "decomposed gateway" protocols, defined in Request for Comments (RFC)
  3435 and ITU-T H.248.1. A smart central **Call Agent**, or Media Gateway Controller (MGC), gives
  orders to simple **Media Gateways (MGs)**: create, modify and delete connections (`CRCX`, `MDCX`,
  `DLCX`). This is a master-slave design.
- **Media Gateway and Signaling Gateway:** devices on the border between the PSTN and IP. The Media
  Gateway converts Time-Division Multiplexing (TDM) G.711 timeslots into RTP packets. The Signaling
  Gateway translates Q.931, or the ISDN User Part (ISUP) of Signaling System No. 7 (SS7), into IP
  signaling.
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

```show
title: "Two networks to one: the desk before and after"
text: "One desk with a phone and a PC, wired the old way and then the converged way."
simplifies: "One desk, one PBX and one LAN switch; patch panels, the voice VLAN and the router are left out."
stage:
  nodes:
    phone: {at: [40, 60], kind: phone, label: "desk phone"}
    pc: {at: [40, 220], kind: host, label: "PC"}
    pbx: {at: [320, 60], kind: pbx, label: "PBX"}
    sw: {at: [320, 220], kind: switch, label: "LAN switch"}
  links: [phone-pbx, pc-sw, phone-pc, sw-pbx]
simulate:
  - caption: "Before: the phone has its own wiring to the PBX and the PC its own to the LAN switch. Two cable plants, two sets of moves and changes."
    send:
      - {from: phone, to: pbx, label: "voice wiring"}
      - {from: pc, to: sw, label: "data cabling", at: 0.4}
    ports: {phone:pbx: {text: "separate wiring", tone: warn}, pc:sw: {text: "separate cabling", tone: warn}}
  - caption: "After: one Ethernet cable runs to the desk. The phone plugs in and can be powered from the switch (Power over Ethernet); the PC plugs into the phone's second port."
    send:
      - {from: pc, to: phone, label: "PC behind the phone"}
    ports: {phone:pbx: {text: "removed", tone: muted}, pc:sw: null, phone:pc: {text: "one cable", tone: ok}}
  - caption: "The phone's calls now ride the same LAN as the PC's data to a PBX that is just another server. What you end with: one network to run, and call features in software."
    send:
      - {path: [phone, pc, sw, pbx], label: "SIP + RTP over the LAN", color: "#2b8a3e"}
    ports: {sw:pbx: {text: "PBX is a server", tone: ok}}
```

## Early VoIP and ITU-T H.323 (1996)

VocalTec's 1995 *Internet Phone* proved that real-time voice over the public Internet was possible.
Now the telecom world needed an open standard, so phones and gateways from different vendors could
talk. The ITU-T answered first, in **1996**, with **H.323**.

H.323 was written by Integrated Services Digital Network (ISDN) engineers. So it moved ISDN almost
directly onto IP, as a **multi-protocol suite**:

- **H.225.0 RAS (Registration, Admission and Status):** talks to an optional **Gatekeeper**, the
  directory and admission server, over the User Datagram Protocol (UDP).
- **H.225.0 Call Signaling:** literally ITU-T Q.931 (`SETUP`, `ALERTING`, `CONNECT`), carried over
  a Transmission Control Protocol (TCP) connection on port 1720.
- **H.245 Control Protocol:** opens a *second* TCP connection, on a port chosen at run time, just to
  negotiate codecs (the Terminal Capability Set) and open the RTP channels.

```show
title: "An H.323 call setup: Gatekeeper, H.225.0 Q.931 and H.245"
text: Watch how classic H.323 required multiple separate signaling exchanges and TCP connections before audio could flow.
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
  - caption: "Step 2 (H.225.0 Call Signaling): Phone A opens TCP port 1720 to Phone B and sends binary-encoded Q.931 SETUP -> ALERTING -> CONNECT."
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

Here is an MGCP `CRCX` command, adapted from RFC 3435. It tells a gateway to attach analog port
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

RFC 3435 lists the gateways it had in mind: trunking gateways with large numbers of digital
circuits, and residential gateways that give a home an ordinary phone jack, such as cable modems,
cable set-top boxes and xDSL devices. Every one of them is controlled by a Call Agent of the same
operator. The design was never meant for peer-to-peer calls between independent companies across
the Internet.

RFC 3435 is plain about what it assumes. The gateways "are expected to execute commands" sent by the Call
Agents, and if the assumption that Call Agents stay in step with each other is violated,
"inconsistent behavior should be expected". MGCP defines no mechanism for keeping them in step
([RFC 3435 §1](https://www.rfc-editor.org/rfc/rfc3435.html#section-1)). The passages above state the
arrangement; they do not say why the designers chose it. The fold below tells where MGCP came
from.

<details class="deeper"><summary>Going deeper: where MGCP came from</summary>

MGCP was itself a merger. RFC 2705 says that version 0.1 of MGCP "results from the fusion" of two
proposals, the Simple Gateway Control Protocol (SGCP) and the Internet Protocol Device Control
protocol (IPDC), and credits IPDC to a technical advisory committee set up by Level 3
Communications ([RFC 2705 §7.6 and §9](https://www.rfc-editor.org/rfc/rfc2705.html#section-7.6)).

SGCP had been published as an IETF draft by Mauricio Arango of RSL COM and Christian Huitema of
Bellcore in 1998 ([SGCP version 1.1 draft](https://www.ietf.org/archive/id/draft-huitema-sgcp-v1-01.txt)).

The IETF then wrote down what any such protocol had to do. RFC
2805, by Nancy Greene of Nortel Networks, Michael Ramalho of Cisco and Brian Rosen of Marconi,
April 2000, lists the requirements. Among them: be flexible in how intelligence is split between
gateway and controller, and scale from a very small to a very large controller span of control
([RFC 2805 §8](https://www.rfc-editor.org/rfc/rfc2805.html#section-8)).

RFC 3435, by F. Andreasen and B. Foster of Cisco, January 2003, obsoleted RFC 2705
([RFC 3435](https://www.rfc-editor.org/rfc/rfc3435.html)).

</details>

## Inside MGCP: endpoints, events and digit maps

A Call Agent does not command a gateway as a whole. It commands **endpoints**, each named like an
email address: a local name, an `@`, and the gateway's domain name. RFC 3435 recommends `aaln/1` for
analog access line 1, the first phone jack, so `aaln/1@rgw-2567.whatever.net` is jack 1 on one
residential gateway. Commands travel over the User Datagram Protocol (UDP): to the gateway on port
**2427**, and from the gateway to the Call Agent on port **2727**.

Two commands drive almost everything. With `RQNT` (NotificationRequest), the Call Agent tells an
endpoint what to watch for (`R:`, the requested events) and what to play (`S:`, the signals). With
**NTFY** (Notify), the gateway reports what happened (`O:`, the observed events). Events and signals
come in packages that RFC 3660 defines. In the line package `L`, `hd` is the off-hook transition,
`hu` on-hook, `dl` dial tone and `rg` ringing.

There is a practical problem in the middle of every call: dialing. The gateway could send each
digit to the Call Agent as it is dialed, but that means a message per digit. It could buffer them,
but then how does it know when the number is complete? MGCP's answer is the **digit map**. The Call
Agent loads the gateway with a pattern of its dial plan, in a syntax borrowed from the Unix `egrep`
command. RFC 3435's example office dial plan:

```text
(0T|00T|[1-7]xxx|8xxxxxxx|#xxxxxxx|*xx|91xxxxxxxxxx|9011x.T)
```

Read it as alternatives separated by `|`. An `x` is any digit, `[1-7]` any digit in the range, `T`
a timer running out, and `.` "any number of the thing before". So `[1-7]xxx` is a four-digit
extension, `91xxxxxxxxxx` is 9, 1 and ten more digits, and `9011x.T` is an international number of
any length, ended by a pause.

After each digit the gateway adds it to the current dial string and compares that string with
every alternative. If it still only *partly* matches something, the gateway waits for more. If it
matches an alternative completely, or can no longer match anything at all, the gateway sends the
digits it has. RFC 3435's own small example uses the map `(xxxxxxx|x11)`: after `41`, a final `1`
gives `411`, which only partly fits seven digits but fits `x11` completely, so the gateway reports
`411` at once.

Each requested event can carry an **action** in brackets, telling the gateway what to do when the
event happens without asking the Call Agent first. Among the actions RFC 3435 lists are `N`
(notify at once), `A` (accumulate the event but don't notify yet), `D` (accumulate according to the
digit map) and `E(...)`, an **embedded notification request**: a new set of signals and requested
events that takes effect the moment the event occurs. That is how one message can say "when the
phone goes off-hook, start dial tone and start collecting digits". RFC 3435's example reads:

```text
R: L/hd(A, E(S(L/dl),R(L/oc, L/hu, D/[0-9#*T](D))))
```

Take it apart from the outside in. On `L/hd` (off-hook), accumulate the event (`A`) and run the
embedded request `E`. That request plays `L/dl` (dial tone) and asks for three things: `L/oc`
(operation complete), `L/hu` (on-hook), and any digit, `#`, `*` or timer, each accumulated against
the digit map (`D`). The gateway can now take the user from off-hook to a complete number on its own.

The **worked call** below uses the RFC's example messages. The `RQNT` asks endpoint `aaln/1` to watch
for off-hook; on off-hook, to play dial tone and collect digits against the digit map. The NTFY
reports off-hook and twelve digits, `912018294266`, which match `91xxxxxxxxxx`. The Call Agent then
sends a `CRCX` with G.711 mu-law (`PCMU`) and a 10 ms packet period, and the gateway answers with a
connection ID and its own Session Description Protocol (SDP) description: audio on port 3456.

```show
title: "One MGCP call setup, message by message (RFC 3435 Appendix F)"
text: "The Call Agent arms the endpoint, the gateway collects digits against the digit map and reports them, and the Call Agent creates the connection."
simplifies: "One endpoint on one residential gateway; the far end, the ringing of the called phone and the MDCX that follows are left out. Every value is from the RFC's example encodings."
scene:
  type: ladder
  from: "RFC 3435 Appendix F, example commands F.1 to F.3 (rgw-2567.whatever.net, ca1.whatever.net)"
  parties: [{gw: "gateway aaln/1"}, {ca: "Call Agent"}]
simulate:
  - caption: "The Call Agent sends RQNT 1202: watch for off-hook (L/hd); then play dial tone and collect digits against the digit map in D:."
    send:
      - {from: ca, to: gw, label: "RQNT 1202 aaln/1", pdu: {proto: MGCP RQNT, Transaction: "1202", R: "L/hd(A, E(S(L/dl),R(…D/[0-9#*T](D))))", D: "(0T|00T|#xxxxxxx|*xx|91xxxxxxxxxx|…)"}}
  - caption: "The gateway accepts the request with the same transaction ID."
    send:
      - {from: gw, to: ca, label: "200 1202 OK"}
  - caption: "The user lifts the handset and dials. The gateway plays dial tone itself, matches each digit against the map, and when 912018294266 fits 91xxxxxxxxxx it sends one NTFY with everything it saw."
    send:
      - {from: gw, to: ca, label: "NTFY 2002 aaln/1", pdu: {proto: MGCP NTFY, Transaction: "2002", O: "L/hd, then D/9, D/1 … D/6", Digits: "912018294266"}, new: [Digits]}
    mark: {gw: "map matched"}
  - caption: "The Call Agent acknowledges the Notify."
    send:
      - {from: ca, to: gw, label: "200 2002 OK"}
  - caption: "It routes the number and sends CRCX 1204: a connection for call A3C47F21456789F0, PCMU with a 10 ms packet period, receive only for now."
    send:
      - {from: ca, to: gw, label: "CRCX 1204 aaln/1", pdu: {proto: MGCP CRCX, Transaction: "1204", C: "A3C47F21456789F0", L: "p:10, a:PCMU", M: "recvonly"}}
  - caption: "The gateway creates the connection and returns its ID and SDP: audio on port 3456. What you end with: the gateway only did what it was told, and the dial plan lived in the Call Agent's digit map."
    send:
      - {from: gw, to: ca, label: "200 1204 OK + SDP", pdu: {proto: MGCP response, Code: "200 OK", I: "FDE234C8", SDP m=: "audio 3456 RTP/AVP 0"}, new: [I]}
```

```quiz
question: "An MGCP gateway holds the digit map (xxxxxxx|x11) and the user has dialed 41. What happens when the user presses 1?"
choices:
  - text: "The gateway reports 411 to the Call Agent at once, because 411 matches x11 completely"
    correct: true
    why: "RFC 3435 §2.1.5 uses this exact example: 411 partly matches xxxxxxx but completely matches x11, so the gateway sends 411."
  - text: "The gateway waits for four more digits, because xxxxxxx could still match"
    why: "A complete match with one alternative triggers the report even if another alternative is still partly matched (RFC 3435 §2.1.5)."
  - text: "The gateway sends each digit to the Call Agent as it arrives"
    why: "The digit map exists to avoid a message per digit; the gateway accumulates digits and sends them in one Notify (RFC 3435 §2.1.5)."
```

## H.248 / Megaco: terminations and contexts

H.248, published by the ITU-T and by the IETF as RFC 3525 (Megaco), keeps MGCP's split between a
controller and gateways, but describes the gateway with two abstractions instead of endpoints and
connections.

A **termination** sources or sinks media. Some are physical and long-lived, such as an analog line
or a TDM channel, which exists for as long as it is provisioned. Others are **ephemeral**, such as
an RTP stream, which exists only while a call uses it. A **context** is an association of
terminations: it describes who hears whom, and how the media is mixed when more than two are joined.
There is a special **null context** for every termination that is not connected to anything, so in
an access gateway all idle lines sit in the null context. A special termination called `ROOT`
stands for the whole gateway.

RFC 3525 shows call waiting with this model. A user's line, `T1`, is in context `C1` with an RTP
stream, `T2`: an ongoing call. A second call arrives on another channel, `T3`, in its own context
`C2`, and the controller alerts `T1` with a signal while it stays in `C1`.

When the user answers the waiting call, a single **Move** command (listed below) takes `T1` out
of `C1` and into `C2`, joining it to `T3`. The first call's stream `T2` is left alone in `C1`. No connection was torn down or rebuilt: the
controller changed which terminations share a context.

The controller changes this picture with a small set of commands:

- **Add** puts a termination into a context. Adding the first one creates the context.
- **Modify** changes a termination's properties, events and signals.
- **Subtract** takes a termination out of its context and returns its statistics. Subtracting the
  last one deletes the context.
- **Move** shifts a termination from one context to another in one step. RFC 3525 draws call
  waiting this way: the line moves from the first call's context to the second's.
- **AuditValue** and **AuditCapabilities** read the current state and the possible values.
- **Notify**, from gateway to controller, reports events. **ServiceChange**, from either side,
  takes terminations out of service or back in, and registers a gateway with its controller.

RFC 3525's Appendix A.1 walks through a call between two residential gateways, and its first steps
show the model at work. Gateway MG1 registers with a ServiceChange on `ROOT`, method Restart. The
controller then sends a Modify to the idle line termination `A4444`, still in the null context
(written `Context = -`), asking it to report off-hook (`al/of`). When the user lifts the handset, MG1
sends a Notify. The controller answers with another Modify that plays dial tone (`cg/dt`) and loads a
digit map. MG1 reports the completed digits, `916135551212`.

Now the call is built. The controller sends one transaction with **two Adds** into context `$`,
which means "choose a new one for me". The first Add brings the physical line `A4444` out of the null
context. The second Add, on `$`, asks for a new ephemeral RTP termination. MG1 replies that it created
context **2000**, named the RTP termination `A4445`, and put its audio on RTP port **2222**. Both
encodings are allowed: H.248 can run as text, as in this example, or in a binary form.

```show
title: "Contexts in MG1 as a call is built (RFC 3525 Appendix A.1)"
text: "Step through how terminations move from the null context into a new context during the RFC's example call."
simplifies: "MG1 only; MG2's matching steps, the Modify that sets the remote SDP and the call's teardown are left out. Names and numbers are the RFC's example values."
scene:
  type: table
  from: "RFC 3525 Appendix A.1, MG1 124.124.124.222, MGC 123.123.123.4"
tables:
  "MG1 terminations":
    columns: [termination, kind, context, state]
    rows:
      - [ROOT, whole gateway, "-", "registering"]
      - [A4444, analog line, "null (-)", idle]
simulate:
  - caption: "MG1 sends ServiceChange on ROOT, method Restart, to register with the controller. Its line A4444 is idle in the null context."
    mark: {"MG1 terminations": {ROOT: {state: info}}}
  - caption: "The controller sends Modify to A4444 in the null context: report off-hook (al/of). The user lifts the handset and MG1 sends Notify."
    tables: {"MG1 terminations": {set: [[ROOT, whole gateway, "-", registered], [A4444, analog line, "null (-)", "off-hook reported"]]}}
    mark: {"MG1 terminations": {A4444: {state: info}}}
  - caption: "Another Modify plays dial tone (cg/dt) and loads Dialplan0. MG1 collects the digits and reports 916135551212 in a Notify."
    tables: {"MG1 terminations": {set: [[A4444, analog line, "null (-)", "digits 916135551212"]]}}
  - caption: "The controller sends Add A4444 and Add $ in context $. MG1 creates context 2000, moves the line in, and creates RTP termination A4445 on port 2222."
    tables: {"MG1 terminations": {set: [[A4444, analog line, "2000", "in call, receive only"], [A4445, "RTP (ephemeral)", "2000", "port 2222"]]}}
    mark: {"MG1 terminations": {A4444: {context: ok}, A4445: {context: ok}}}
  - caption: "What you end with: a call is a context holding a line and a stream. Subtracting both would put A4444 back in the null context, destroy A4445 and delete context 2000."
```

```quiz
question: "In H.248 (RFC 3525), what happens to a context when its last termination is subtracted?"
choices:
  - text: "The context is deleted"
    correct: true
    why: "RFC 3525 §7: the Subtract command on the last Termination in a Context deletes the Context."
  - text: "It becomes the null context"
    why: "The null context is a single special context for unconnected terminations (RFC 3525 §6.1); a physical termination returns to it, but the old context itself is deleted."
  - text: "It stays until the controller sends ServiceChange"
    why: "ServiceChange takes terminations in or out of service (RFC 3525 §7); contexts are deleted implicitly when emptied (§6.1.2)."
```

## What goes wrong: lost messages, failed Call Agents and restart storms

A master-slave design has an obvious weak point: the master. And MGCP adds a second risk by running
over UDP, which can lose datagrams. RFC 3435 spends a whole section on what happens then.

**Lost messages.** Every command carries a **transaction ID**, and a command without a timely
response is sent again. That is dangerous, because most MGCP commands are not idempotent: running a
`CRCX` twice would create two connections. So each side remembers the responses it sent recently
and the transactions still running. A repeated transaction ID is not executed again; the old
response is simply sent again. The RFC suggests keeping that history, T-HIST, for 30 seconds.

Retransmission backs off exponentially with a random part, so a burst of losses does not turn into
a burst of retries. The RFC suggests capping the retransmission timer at 4 seconds.

**When is it more than loss?** The RFC does the arithmetic. With a 1% loss rate, five failed
attempts in a row happen about once in 10 billion tries: less than once every ten days for a Call
Agent handling 1,000 transactions a second. So many failures mean something else is wrong. Two
thresholds act on that:

- At **Max1**, the "suspicion threshold", the gateway may look the Call Agent up in the Domain Name
  System (DNS) again. It then sends to the Call Agent's other addresses, if it has learned more than one.
- At **Max2**, the higher "disconnection threshold", it gives up on that address.

Time limits back this up: once a command has been outstanding longer than a limit called
T-MAX, retransmissions stop, and once twice T-HIST has passed, the endpoint counts as
**disconnected** from its Call Agent.

**Failover.** This is why a gateway knows its Call Agent by a domain name, its **notified entity**,
not by one IP address. A name can resolve to several machines, and a gateway must be able to send to
any of them. A standby Call Agent can also take over by sending a command that points the notified
entity at itself.

**Restart storms.** Picture a power cut across a town, then the power coming back. Thousands of
gateways boot at once, and each one's first job is to tell the Call Agent with a **RestartInProgress
(RSIP)** command. RFC 3435 calls this the restart avalanche. To prevent it, a gateway must wait a
random time, between zero and a maximum waiting delay, before it restarts, unless the Call Agent
contacts it first or a user lifts a handset.

```show
title: "A Call Agent fails: retransmission, suspicion and failover"
text: "A gateway's Notify gets no answer. Step through the retries, the switch to another address of the same Call Agent name, and a restart after a power cut."
simplifies: "One gateway and one Call Agent name with two addresses; the exact retransmission timers, Max1 and Max2 values and the DNS exchange are left out (RFC 3435 leaves them to the network)."
stage:
  nodes:
    gw: {at: [40, 150], kind: gateway, label: "residential gateway"}
    ca1: {at: [440, 50], kind: server, label: "CA address 1"}
    ca2: {at: [440, 250], kind: server, label: "CA address 2"}
  links:
    - {gw-ca1: "UDP 2727"}
    - {gw-ca2: "UDP 2727"}
tables:
  "gateway's view":
    columns: [step, sends to, result]
    rows: [["NTFY 2002", "address 1", "no response"]]
simulate:
  - caption: "The gateway sends NTFY 2002 to its notified entity. The machine at address 1 has failed, and no response comes back."
    send:
      - {from: gw, to: ca1, label: "NTFY 2002", color: "#c92a2a", drop: "no response"}
    links: {gw:ca1: down}
  - caption: "It retransmits with the same transaction ID, waiting longer each time (exponential backoff with a random part, timer capped at the suggested 4 s)."
    send:
      - {from: gw, to: ca1, label: "NTFY 2002 (again)", color: "#c92a2a", drop: "no response"}
    tables: {"gateway's view": {set: [["NTFY 2002 retry", "address 1", "still nothing"]]}}
  - caption: "At Max1, the suspicion threshold, the gateway may query DNS again and must try the name's other address. Same transaction ID, so it cannot be executed twice."
    send:
      - {from: gw, to: ca2, label: "NTFY 2002", color: "#2b8a3e"}
      - {from: ca2, to: gw, label: "200 2002 OK", color: "#2b8a3e", at: 0.5}
    tables: {"gateway's view": {set: [["NTFY 2002", "address 2", "200 OK"]]}}
    ports: {gw:ca2: {text: "failover", tone: ok}}
  - caption: "Later, power returns to the whole town. Instead of sending RSIP at once, every gateway waits a random time up to the maximum waiting delay. What you end with: retransmission handles loss, a name with several addresses handles a dead Call Agent, and random delays prevent the restart avalanche."
    send:
      - {from: gw, to: ca2, label: "RSIP (after random wait)", color: "#1c7ed6", pdu: {proto: MGCP RSIP, Method: "restart", Sent: "after random 0..MWD wait"}}
    tables: {"gateway's view": {set: [["RSIP restart", "address 2", "avalanche avoided"]]}}
```

## SIP arrives — and why it won

In March **1999**, the IETF published **RFC 2543**, specifying SIP. The definitive **RFC 3261**
followed in June **2002**.

<details class="deeper"><summary>Going deeper: SIP's authors</summary>

SIP's first specification was RFC 2543. Its four authors were M. Handley, H.
Schulzrinne of Columbia University, E. Schooler of Caltech and J. Rosenberg of Bell Labs. It describes SIP
as a signaling protocol that can "establish, modify and terminate multimedia sessions or calls", naming conferences, distance learning and Internet
telephony, and it can invite parties to multicast sessions as well as unicast ones ([RFC 2543
§1.1](https://www.rfc-editor.org/rfc/rfc2543.html#section-1.1)).

</details>

RFC 3261 states SIP's design stance: "SIP is not a
vertically integrated communications system." It is a component, used with other IETF protocols
to build a complete system, and it "does not provide services" itself ([RFC 3261
§2](https://www.rfc-editor.org/rfc/rfc3261.html#section-2)). The same section names its partners: RTP
to carry the real-time data, the Session Description Protocol (SDP) to describe the session, and
Megaco to control gateways to the PSTN. Instead of services, SIP supplies primitives, such as
finding a user and delivering an object to wherever that user is now, and a single primitive
typically serves several different services.

The consequence follows from that: SIP on its own is
not a telephone service, so every service is built from those primitives, with other protocols.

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

```show
title: "Setting up media: H.323's extra channel against SIP's one message"
text: "Two endpoints agree on audio, first the H.323 way, then the SIP way."
simplifies: "No gatekeeper or proxy, and H.245's capability exchange and logical-channel opening are drawn as one exchange each. The point is how many separate conversations it takes."
stage:
  nodes:
    a: {at: [40, 130], kind: phone, label: "caller"}
    b: {at: [460, 130], kind: phone, label: "callee"}
  links: [a-b]
simulate:
  - caption: "H.323: call setup runs on H.225.0, a Q.931-style binary protocol (ASN.1 PER)."
    send:
      - {from: a, to: b, label: "H.225.0 Setup"}
      - {from: b, to: a, label: "Connect", at: 0.5}
  - caption: "Then a separate H.245 TCP channel opens just to agree on codecs and media ports. Two protocols, two connections, both binary."
    send:
      - {from: a, to: b, label: "H.245: capabilities"}
      - {from: b, to: a, label: "H.245: open channel", at: 0.5}
    ports: {a:b: {text: "second channel", tone: warn}}
  - caption: "SIP: the INVITE carries its SDP offer in the body, and the 200 OK carries the answer. The ACK completes the setup. All plain text, readable like HTTP."
    send:
      - {from: a, to: b, label: "INVITE + SDP offer", color: "#2b8a3e", pdu: {proto: SIP, start-line: "INVITE sip:+12125550199@carrier.example", body: "SDP offer"}}
      - {from: b, to: a, label: "200 OK + SDP answer", color: "#2b8a3e", at: 0.4}
      - {from: a, to: b, label: "ACK", at: 0.8}
    ports: {a:b: {text: "one dialog", tone: ok}}
  - caption: "What you end with: SIP does in one text exchange what H.323 split over two binary protocols. That, and its web-like design, is a big part of why it won general IP telephony."
```

## Bridging the worlds: PSTN gateways (Q.931 and ISUP to SIP)

VoIP did not replace the PSTN overnight. For decades, IP phones had to call older landlines and
mobile phones. That job belongs to **PSTN gateways**. They are often split in two: a **Signaling
Gateway** for SS7 and ISDN control, and a **Media Gateway** that converts 64 kbit/s TDM DS0s into
RTP packets.

Standards define exact translations between the older PSTN messages and SIP:

- **RFC 3398**: ISUP to SIP;
- **RFC 4497**: the signaling between PBXs to SIP (QSIG-to-SIP);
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
had to talk to the SS7 network, it didn't buy SS7 links of its own. A signaling gateway carries
ISUP over IP with **Signaling Transport (SIGTRAN)**. The SS7 user parts, such as ISUP, stay the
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
title: "A signaling gateway joins SS7 to a softswitch"
text: Follow one call from an SS7 switch to a SIP phone, through a signaling gateway and a media gateway.
simplifies: The signaling gateway and the softswitch are separate boxes here; many products build them into one. Only the setup messages are shown.
stage:
  nodes:
    ssp: {at: [40, 120], kind: exchange, label: "SS7 switch"}
    sg: {at: [210, 40], kind: gateway, label: "signaling gateway"}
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
  - caption: "The signaling gateway keeps the ISUP message as it is and carries it over IP in M3UA, on an SCTP association to the softswitch."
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
a sensitive, high-speed analog modem working inside the 300–3400 Hz voice band. Human ears barely
notice one lost 20 ms RTP voice packet, or a little jitter (uneven packet timing). A fax modem does.
It loses its carrier synchronization and aborts the page.

**ITU-T Recommendation T.38** solves this with **fax relay**:

1. The originating gateway does not send the fax tones as raw G.711 audio. It demodulates them into
   clean digital **T.38** packets.
2. The packets cross the IP network, with built-in redundancy over UDP, or over reliable TCP.
3. The far gateway turns them back into crisp analog tones for the receiving fax machine.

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

Today the century-old copper PSTN is being retired worldwide. In Europe, one example is the United
Kingdom, where BT Group will retire its PSTN by 31 January 2027 and Openreach is withdrawing the
products that work over it (Openreach, February 2026). In North America it happens under the Federal
Communications Commission's copper retirement rules. Carriers are taking out Class 5 TDM switches,
ISDN Basic Rate Interface (BRI) and Primary Rate Interface (PRI) circuits, and copper local loops.
Fiber broadband and all-IP SIP networks replace them.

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
    why: "SIP is only signaling; voice media still travels in RTP packets (negotiated via SDP)."
```

```quiz
question: "How does MGCP / H.248 differ architecturally from SIP?"
choices:
  - text: "MGCP and H.248 are master-slave protocols where a central Call Agent commands dumb Media Gateways, whereas SIP is a peer-to-peer signaling protocol"
    correct: true
    why: "A decomposed gateway splits intelligence (Call Agent / MGC) from hardware ports (MG) using commands like CRCX and DLCX."
  - text: "MGCP carries voice packets directly inside TCP instead of RTP"
    why: "MGCP is strictly a control protocol; the Media Gateways still exchange voice directly over UDP/RTP."
  - text: "MGCP runs only on analog rotary phones"
    why: "MGCP runs over IP between a Call Agent and Media Gateways (which may themselves terminate analog or TDM lines)."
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
    why: "A lost audio packet can break an analog fax modem's carrier sync, whereas T.38 fax relay recovers lost packets and regenerates clean tones at the far gateway."
  - text: "G.711 cannot carry frequencies between 300 Hz and 3400 Hz"
    why: "G.711 was built specifically for 300–3400 Hz; the problem on IP is packet loss and jitter, not G.711's audio band."
  - text: "T.38 compresses fax pages into 64 kbit/s SS7 ISUP messages"
    why: "T.38 runs over IP (typically UDP/UDPTL or TCP) between media gateways, not over SS7."
```

## Summary

- Moving voice onto IP let an office run one network, share its capacity with data and put call features in software.
- H.323 carried ISDN's call signaling onto IP; its binary messages and extra connections on ports chosen at run time made it hard to debug and to pass through firewalls.
- MGCP and H.248 keep the intelligence in a central controller, and the gateways carry out its commands.
- A digit map lets a gateway collect a whole number by itself and report it in one message.
- H.248 describes a call as a context that holds terminations, and the controller changes the call by adding, moving and subtracting them.
- Transaction IDs, retransmission with backoff, several addresses per Call Agent name and random restart delays keep MGCP working through loss and failure.
- SIP is plain text and peer-to-peer, and it carries the media description inside its own messages, which is a large part of why it won.
- PSTN gateways translate Q.931 and ISUP into SIP and timeslots into RTP, and T.38 carries fax as data because fax modems do not survive lost audio packets.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Gatekeeper | H.323's directory and admission server | Early VoIP and ITU-T H.323 (1996) |
| Call Agent (MGC) | the central controller that owns the dial plan and the call state | MGCP and H.248 / Megaco: the decomposed gateway |
| Media Gateway (MG) | the device that converts lines or timeslots to RTP as it is told | MGCP and H.248 / Megaco: the decomposed gateway |
| Endpoint | the named port on a gateway that an MGCP command is addressed to | Inside MGCP: endpoints, events and digit maps |
| Digit map | a pattern of the dial plan that tells a gateway when a number is complete | Inside MGCP: endpoints, events and digit maps |
| Termination | an H.248 source or sink of media, such as a line or an RTP stream | H.248 / Megaco: terminations and contexts |
| Context | an H.248 association of terminations that says who hears whom | H.248 / Megaco: terminations and contexts |
| Restart avalanche | thousands of gateways announcing a restart at once, prevented by a random wait | What goes wrong: lost messages, failed Call Agents and restart storms |
| SIP | the IETF's text-based, peer-to-peer protocol for setting up sessions | SIP arrives — and why it won |
| Signaling Gateway | the device that passes PSTN call messages to the IP side | Bridging the worlds: PSTN gateways (Q.931 and ISUP to SIP) |
| SIGTRAN | the way ISUP is carried over IP, with M3UA on top of SCTP | Bridging the worlds: PSTN gateways (Q.931 and ISUP to SIP) |
| T.38 fax relay | turning fax tones into data packets at one gateway and back into tones at the other | T.38 fax over IP and retiring the old PSTN |

## Check your understanding

1. What are the two distinct jobs performed at a PSTN-to-VoIP border (Signaling Gateway vs Media
   Gateway)?

   <details class="deeper"><summary>Answer</summary>

   The Signaling Gateway translates control messages between ISDN Q.931 or SS7 ISUP and SIP (or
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

You now have the full foundation of the telephone network — from copper loops and 64 kbit/s Pulse Code
Modulation (PCM) to T1/E1, ISDN Q.931, SS7 ISUP and PSTN gateways.

- **Next step — start the IP telephony (SIP) series:** Continue directly to
  `voip-reading-voice-over-ip-basics` (*Voice over IP basics: codecs, packets, delay and quality*),
  where that 64 kbit/s G.711 DS0 becomes RTP packets, followed by `voip-reading-sip-fundamentals`
  and `voip-reading-sip-call-flow` for SIP in full detail.

## Reference

- [ITU-T Recommendation H.323](https://www.itu.int/rec/T-REC-H.323): Packet-based multimedia communications systems (1996 suite: H.225.0 RAS/Q.931 and H.245)
- [RFC 3435](https://www.rfc-editor.org/rfc/rfc3435.html): Media Gateway Control Protocol (MGCP) Version 1.0 (`CRCX`, `MDCX`, `DLCX`, Call Agent and Media Gateway model); F. Andreasen and B. Foster, Cisco, January 2003, obsoletes RFC 2705; §1 master/slave assumption, inconsistent behavior if violated, no Call Agent synchronization mechanism (MGCP and H.248 / Megaco)
- [RFC 2705](https://www.rfc-editor.org/rfc/rfc2705.html): Media Gateway Control Protocol (MGCP) Version 1.0, M. Arango et al., October 1999; §7.6 MGCP 0.1 as the fusion of SGCP and IPDC, §9 IPDC designed by a technical advisory committee set up by Level 3 Communications (MGCP and H.248 / Megaco)
- [Simple Gateway Control Protocol (SGCP) version 1.1](https://www.ietf.org/archive/id/draft-huitema-sgcp-v1-01.txt), Internet-Draft, M. Arango (RSL COM) and C. Huitema (Bellcore), July 1998: SGCP's authors and affiliations (MGCP and H.248 / Megaco)
- [RFC 2805](https://www.rfc-editor.org/rfc/rfc2805.html): Media Gateway Control Protocol Architecture and Requirements, N. Greene, M. Ramalho, B. Rosen, April 2000; §8 requirements (flexible allocation of intelligence, scalability of span of control) (MGCP and H.248 / Megaco)
- [ITU-T Recommendation H.248.1](https://www.itu.int/rec/T-REC-H.248.1): Gateway control protocol (Megaco)
- [RFC 2543](https://www.rfc-editor.org/rfc/rfc2543.html) (March 1999) and [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html) (June 2002): SIP — Session Initiation Protocol; RFC 2543 authors and affiliations and §1.1 overview; RFC 3261 §2 "not a vertically integrated communications system", "does not provide services" (SIP arrives — and why it won)
- [RFC 3398](https://www.rfc-editor.org/rfc/rfc3398.html): ISUP to SIP Mapping; [RFC 4497](https://www.rfc-editor.org/rfc/rfc4497.html): QSIG and SIP; [RFC 3372](https://www.rfc-editor.org/rfc/rfc3372.html): SIP-T
- [ITU-T Recommendation T.38](https://www.itu.int/rec/T-REC-T.38): Procedures for real-time Group 3 facsimile communication over IP networks
- [ITU-T Recommendation X.680](https://www.itu.int/rec/T-REC-X.680) and [X.691](https://www.itu.int/rec/T-REC-X.691): Abstract Syntax Notation One (ASN.1) and its Packed Encoding Rules (PER), used by H.225.0 and H.245
- [RFC 4666](https://www.rfc-editor.org/rfc/rfc4666.html): SS7 MTP3 User Adaptation Layer (M3UA); [RFC 9260](https://www.rfc-editor.org/rfc/rfc9260.html): Stream Control Transmission Protocol (SCTP)
- Openreach, ["Time for a big switch up as PSTN switch off looms"](https://www.openreach.com/news/time-for-a-big-switch-up-as-pstn-switch-off-looms/), 5 February 2026: BT Group will retire the PSTN by 31 January 2027; Openreach withdrawing the products that work over it, Wholesale Line Rental
- [RFC 3435 §2.1.5](https://www.rfc-editor.org/rfc/rfc3435.html#section-2.1.5): digit maps, the office dial plan example and the `(xxxxxxx|x11)` example; §3.5: UDP ports 2427 and 2727, at-most-once execution, T-HIST of 30 s, exponential backoff and RTO-MAX of 4 s; §4.1 and §4.3: notified entity, several addresses, Max1 and Max2, the 1% loss arithmetic; §4.4.6: the restart avalanche and the random wait; Appendix E.1: `aaln` endpoint names; Appendix F: the RQNT, NTFY and CRCX examples (Inside MGCP; What goes wrong)
- [RFC 3660](https://www.rfc-editor.org/rfc/rfc3660.html): Basic MGCP Packages: the line package events and signals `hd`, `hu`, `dl`, `rg` (Inside MGCP)
- [RFC 3525](https://www.rfc-editor.org/rfc/rfc3525.html): Gateway Control Protocol Version 1 (Megaco/H.248): terminations, contexts, the null context and ROOT (§6), the commands (§7), call waiting (Figures 2 and 3), text and binary encodings, Appendix A.1 example call (H.248 / Megaco)
