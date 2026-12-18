# SDP and RTP: media negotiation, packet headers and DTMF

The Session Initiation Protocol (SIP) sets up a phone call, but SIP itself knows nothing about
audio codecs, media ports, or keypad tones. To fill that gap, SIP carries a **Session Description
Protocol (SDP)** body inside its messages. Think of SDP as two people agreeing on a shared language
and a meeting room before they start talking.

Once both phones agree, voice packets flow over the **Real-time Transport Protocol (RTP)**. At the
same time, the **RTP Control Protocol (RTCP)** quietly sends back reports on packet loss, jitter,
and delay. This lesson opens up each piece:

- how the SDP **offer/answer** exchange picks an IP address, port, and codec;
- how the 12-byte RTP header tracks order, timing, and silence gaps;
- how RTCP measures loss, jitter, and round-trip time without synchronised clocks;
- how **Dual-Tone Multi-Frequency (DTMF)** keypad digits cross compressed calls.

## SDP offer/answer and codec negotiation

**The problem.** Alice's softphone supports Opus, G.711 μ-law (`PCMU`), and G.711 A-law (`PCMA`).
Bob's older desk phone only supports `PCMU` and `PCMA`. Before either phone sends a single voice
packet, they must agree on an Internet Protocol (IP) address, a User Datagram Protocol (UDP) port,
a codec, and how keypad digits will travel.

**The fix.** **SDP** (Request for Comments (RFC) 8866) is a plain-text format carried inside SIP
messages to describe media streams. Under the **offer/answer model** (RFC 3264), Alice puts an
**SDP offer** in her `INVITE`. It lists her receive IP (`c=`), her receive UDP port (`m=audio`),
and her supported **Payload Types (PTs)** in order of preference. Bob replies in `200 OK` with an
**SDP answer** carrying *his* receive IP, *his* UDP port, and the codecs he accepts from Alice's
list.

Here is a real-world example of an SDP offer and answer (adapted from RFC 3264 and RFC 8866):

```text
Example — Alice's SDP offer (in INVITE)
v=0
o=alice 2890844526 2890844526 IN IP4 192.0.2.10
s=-
c=IN IP4 192.0.2.10
t=0 0
m=audio 16384 RTP/AVP 111 0 8 101
a=rtpmap:111 opus/48000/2
a=rtpmap:0 PCMU/8000
a=rtpmap:8 PCMA/8000
a=rtpmap:101 telephone-event/8000
a=fmtp:101 0-16
a=ptime:20
a=sendrecv

Example — Bob's SDP answer (in 200 OK)
v=0
o=bob 2890844730 2890844730 IN IP4 198.51.100.50
s=-
c=IN IP4 198.51.100.50
t=0 0
m=audio 20000 RTP/AVP 0 101
a=rtpmap:0 PCMU/8000
a=rtpmap:101 telephone-event/8000
a=fmtp:101 0-16
a=ptime:20
a=sendrecv
```

Every line in SDP has a fixed single-letter type (RFC 8866 §5):

| Line | Meaning | What it tells the far end |
|---|---|---|
| `v=0` | Protocol version | Always `0` |
| `o=` | Origin | Username, session ID, session version (increments on re-`INVITE`), address |
| `s=-` | Session name | Required by SDP; SIP phones usually put `-` |
| `c=IN IP4 ...` | Connection data | **The IP address where this phone wants to receive RTP** |
| `t=0 0` | Timing | Unbounded session (SIP controls start/stop, not SDP) |
| `m=audio 16384 RTP/AVP ...` | Media description | Media type (`audio`), **receive UDP port**, profile (`RTP/AVP` or `RTP/SAVP`), ordered list of payload types |
| `a=rtpmap:` | Payload mapping | Maps payload type number to `codec/clock-rate[/channels]` |
| `a=fmtp:` | Format parameters | Codec-specific options (e.g. DTMF events `0-16`, Opus Forward Error Correction (FEC)) |
| `a=ptime:20` | Packetisation | Preferred milliseconds of audio per packet (20 ms) |
| `a=sendrecv` | Direction | `sendrecv`, `sendonly`, `recvonly`, or `inactive` |

```mermaid
sequenceDiagram
  participant A as Alice (.10)
  participant B as Bob (.50)
  A->>B: INVITE + SDP offer (c=.10, port 16384, PT 111 0 8 101)
  B->>A: 200 OK + SDP answer (c=.50, port 20000, PT 0 101)
  A->>B: ACK
  A->>B: RTP PT 0 (PCMU) → 198.51.100.50:20000
  B->>A: RTP PT 0 (PCMU) → 192.0.2.10:16384
```

```show
title: "SDP offer/answer picking a common codec"
text: "Alice prefers Opus (111), then PCMU (0), then PCMA (8). Bob's desk phone doesn't support Opus, so it answers with PCMU (0)."
simplifies: "Direct call; 100 Trying and 180 Ringing are omitted to focus on the SDP exchange."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice .10"}
    bob: {at: [460, 120], kind: phone, label: "bob .50"}
  links: [alice-bob]
tables:
  "Negotiated media":
    columns: [direction, dest IP:port, codec]
    rows: []
simulate:
  - caption: "Alice sends INVITE with her SDP offer: receive on 192.0.2.10:16384, codecs in order 111 (Opus), 0 (PCMU), 8 (PCMA), plus 101 (DTMF)."
    send:
      - path: [alice, bob]
        label: "INVITE (offer: 111,0,8)"
        color: "#1c7ed6"
        pdu: {proto: SDP Offer, c=: 192.0.2.10, m=audio: 16384, Codecs: "111(Opus), 0(PCMU), 8(PCMA)", DTMF: "101"}
        tag: [m=audio, Codecs]
    tables: {"Negotiated media": {set: [["Bob → Alice", "192.0.2.10:16384", "pending"]]}}
  - caption: "Bob skips 111 (unsupported) and picks Alice's next preference, 0 (PCMU), plus 101 (DTMF). He sends 200 OK with his receive endpoint 198.51.100.50:20000."
    send:
      - path: [bob, alice]
        label: "200 OK (answer: 0)"
        color: "#2b8a3e"
        pdu: {proto: SDP Answer, c=: 198.51.100.50, m=audio: 20000, Codec: "0 (PCMU)", DTMF: "101"}
        new: [c=, m=audio, Codec]
        tag: [m=audio, Codec]
    tables: {"Negotiated media": {set: [["Alice → Bob", "198.51.100.50:20000", "PCMU (PT 0)"], ["Bob → Alice", "192.0.2.10:16384", "PCMU (PT 0)"]]}}
  - caption: "Alice sends ACK and two-way G.711 PCMU audio flows. Each phone sends to the address and port the OTHER one wrote in its SDP: Alice to 198.51.100.50:20000, Bob to 192.0.2.10:16384. Opus went unused because only one side had it."
    send:
      - path: [alice, bob]
        label: "RTP PCMU → :20000"
        color: "#e8590c"
      - path: [bob, alice]
        label: "RTP PCMU → :16384"
        color: "#c2255c"
        at: 0.3
    ports: {alice:bob: {text: "PCMU active", tone: ok}, bob:alice: {text: "PCMU active", tone: ok}}
```

What if the two phones share **no codec**, or what if a Back-to-Back User Agent (B2BUA) needs to
connect two phones before it knows the first phone's codecs?

- **No common codec:** Bob rejects the `INVITE` with **`488 Not Acceptable Here`** (RFC 3261
  §21.4.26), or answers with `m=audio 0` to decline the stream. A Private Branch Exchange (PBX)
  acting as a B2BUA can bridge them by **transcoding**—decoding G.729 on one leg and re-encoding
  G.711 on the other—at the cost of Central Processing Unit (CPU) load and extra delay.
- **Late-offer SDP:** an `INVITE` may carry **no SDP body at all**. Bob then puts the SDP **offer**
  in his `200 OK`, and Alice sends her SDP **answer** in the `ACK` (RFC 3261 §13.2.1). PBXs and
  Session Border Controllers (SBCs) use late-offer constantly for call transfers and third-party
  call control.

```show
title: "Codec mismatch (488 Not Acceptable Here) and late-offer SDP"
text: "See what happens when endpoints share no codec, and how late-offer SDP reverses the offer/answer into 200 OK and ACK."
simplifies: "Two separate short calls shown back to back on the same pair of phones; 100 Trying, 180 Ringing and the ACK of the 488 are left out."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    bob: {at: [460, 120], kind: phone, label: "bob"}
  links: [alice-bob]
tables:
  "Outcome":
    columns: [scenario, offer in, answer in, result]
    rows: []
simulate:
  - caption: "Mismatch: Alice offers only G.729 (PT 18), but Bob only supports G.711 (PT 0, 8). Bob cannot agree on a codec and replies 488 Not Acceptable Here."
    send:
      - path: [alice, bob]
        label: "INVITE (only PT 18)"
        color: "#1c7ed6"
        pdu: {proto: SDP Offer, Codecs: "18 (G.729 only)"}
      - path: [bob, alice]
        label: "488 Not Acceptable"
        color: "#c92a2a"
        at: 0.7
        pdu: {proto: SIP 488, Reason: "No common codec"}
    ports: {bob:alice: {text: "488 rejected", tone: bad}}
    tables: {"Outcome": {set: [[Mismatch, INVITE, "— (488)", "call fails (needs transcoding)"]]}}
  - caption: "Late offer: Alice (or a PBX) sends INVITE with NO SDP body. Bob puts HIS SDP offer inside 200 OK, and Alice sends her SDP answer inside ACK."
    send:
      - path: [alice, bob]
        label: "INVITE (no SDP)"
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Body: "(empty — late offer)"}
      - path: [bob, alice]
        label: "200 OK (SDP offer)"
        color: "#2b8a3e"
        at: 0.6
        pdu: {proto: SIP 200 OK, SDP: "Offer (PT 0, 8)"}
      - path: [alice, bob]
        label: "ACK (SDP answer)"
        color: "#2b8a3e"
        at: 1.2
        pdu: {proto: SIP ACK, SDP: "Answer (PT 0)"}
    ports: {bob:alice: {text: "late-offer OK", tone: ok}}
    tables: {"Outcome": {set: [["Late offer", "200 OK", "ACK", "media negotiated"]]}}
  - caption: "What you end with: with no codec in common the call fails at once with 488, unless a PBX in the middle transcodes. With late offer the call still negotiates one codec; only the messages that carry the offer and the answer change."
```

## The RTP header, field by field

**The problem.** Plain UDP sends packets with no sequence numbers, no timing marks, and no label
saying which codec is inside. If two packets arrive out of order, or if the speaker pauses in
silence, how does the receiver rebuild the audio?

**The fix.** **RTP** (RFC 3550 §5.1) puts a compact **12-byte fixed header** in front of every
voice payload, including a 7-bit Payload Type and a random 32-bit stream ID called the
**Synchronization Source (SSRC)**:

```figure
type: header
title: "The 12-byte RTP header carrying a G.711 PCMU voice frame"
note: "Layout from RFC 3550 §5.1. Optional CSRC identifiers (4 bytes each) follow only when CC > 0."
fields:
  - {name: Version, short: V, bits: 2, value: 2, about: "RTP version, always 2"}
  - {name: Padding, short: P, bits: 1, value: 0, about: "1 if padding octets follow the payload"}
  - {name: Extension, short: X, bits: 1, value: 0, about: "1 if a header extension follows the fixed header"}
  - {name: CSRC Count, short: CC, bits: 4, value: 0, about: "Number of 32-bit contributing source IDs (mixers)"}
  - {name: Marker, short: M, bits: 1, value: 1, highlight: true, about: "For audio: 1 on the first packet of a talkspurt after silence"}
  - {name: Payload Type, short: PT, bits: 7, value: 0, highlight: true, about: "Codec/format ID: 0 = PCMU, 8 = PCMA, 18 = G729, 96-127 = dynamic"}
  - {name: Sequence Number, short: Seq, bits: 16, value: 4102, highlight: true, about: "Increments by 1 per RTP packet; detects loss and reordering"}
  - {name: Timestamp, bits: 32, value: 160000, highlight: true, about: "Sampling instant of the first octet in the payload (random initial value)"}
  - {name: Synchronization Source, short: SSRC, bits: 32, value: "0x3a91c04f", about: "Random 32-bit ID uniquely identifying this media stream"}
```

Look closely at the **two different counters** in every RTP packet. Think of the Sequence Number as
a **page number** and the Timestamp as a **clock**: a silence pause skips time on the clock without
skipping a page number.

- **Sequence Number (16 bits):** starts at a random value and increments by **+1 for every packet
  sent**. A gap (`4102` → `4104`) tells the receiver right away that packet `4103` was lost.
- **Timestamp (32 bits):** starts at a random value and advances by the **number of audio samples**
  in the packet, measured at the codec's RTP clock rate:
  - For 8 kHz G.711 or G.729 at 20 ms: $8{,}000 \times 0.020 = \mathbf{+160}$ per packet.
  - For Opus (always a 48 kHz RTP clock per RFC 7587 §4.2) at 20 ms: $48{,}000 \times 0.020 = \mathbf{+960}$ per packet.
- **Marker bit (`M`):** set to `1` on the first packet of a new **talkspurt** after silence. If
  Voice Activity Detection (VAD) pauses sending during 1 second of silence, the next packet's
  **Sequence Number** rises by only **+1**, while its **Timestamp** jumps by **+8,000** (at 8 kHz).
  Setting `M=1` tells the receiver's jitter buffer it is safe to readjust its playout delay.

```show
title: "RTP sequence number, timestamp and Marker bit across a silence pause"
text: "Watch how Sequence Number (+1 per packet) and Timestamp (+160 per 20 ms at 8 kHz) behave differently when Alice pauses for 100 ms of silence."
simplifies: "G.711 PCMU (8 kHz, 20 ms = 160 samples) with Voice Activity Detection (VAD) suppressing packets during silence."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice (sender)"}
    bob: {at: [460, 120], kind: phone, label: "bob (jitter buffer)"}
  links: [alice-bob]
tables:
  "Bob's RTP tracker":
    columns: [seq, timestamp, M bit, interpretation]
    rows: []
simulate:
  - caption: "Start of speech: packet seq 100 arrives with timestamp 1600 and M=1 (first packet of talkspurt)."
    send:
      - path: [alice, bob]
        label: "seq 100 · ts 1600"
        color: "#e8590c"
        pdu: {proto: RTP PCMU, Seq: 100, Timestamp: 1600, Marker: 1, SSRC: "0x3a91c04f"}
        tag: [Seq, Timestamp, Marker]
    tables: {"Bob's RTP tracker": {set: [[100, 1600, 1, "new talkspurt"]]}}
  - caption: "20 ms later: seq increments by 1 (101), timestamp increments by 160 samples (1760), and Marker returns to 0."
    send:
      - path: [alice, bob]
        label: "seq 101 · ts 1760"
        color: "#e8590c"
        pdu: {proto: RTP PCMU, Seq: 101, Timestamp: 1760, Marker: 0}
        new: [Seq, Timestamp, Marker]
        tag: [Seq, Timestamp, Marker]
    tables: {"Bob's RTP tracker": {set: [[101, 1760, 0, "contiguous (+160)"]]}}
  - caption: "Alice pauses for 100 ms (800 samples of silence), then speaks again. Seq advances by just +1 (102: no packet was lost), while the timestamp jumps by +960 to 2720: 160 for packet 101's own 20 ms plus 800 samples of silence. M=1 marks the new talkspurt. Bob's lesson: the sequence number counts packets (and so losses), the timestamp counts time."
    send:
      - path: [alice, bob]
        label: "seq 102 · ts 2720 (M=1)"
        color: "#2b8a3e"
        pdu: {proto: RTP PCMU, Seq: 102, Timestamp: 2720, Marker: 1}
        new: [Seq, Timestamp, Marker]
        tag: [Seq, Timestamp, Marker]
    ports: {bob:alice: {text: "0% loss (silence)", tone: ok}}
    tables: {"Bob's RTP tracker": {set: [[102, 2720, 1, "silence gap, 0 lost"]]}}
```

### Static versus dynamic payload types

RFC 3551 Table 4 reserves **static payload types (`0`–`95`)** for classic codecs so both sides know
their meaning even without `a=rtpmap:`. Common examples are `0` for `PCMU` (8 kHz), `8` for `PCMA`
(8 kHz), `9` for `G722` (which uses a historic 8 kHz RTP clock rate despite sampling at 16 kHz,
RFC 3551 §4.5.2), and `18` for `G729` (8 kHz).

Newer codecs and events—such as Opus, Adaptive Multi-Rate Wideband (AMR-WB), and RFC 4733 DTMF—use
**dynamic payload types (`96`–`127`)**. Their meaning is set per call by `a=rtpmap:` in SDP. For
example, `101` means DTMF only because SDP said `a=rtpmap:101 telephone-event/8000`.

## The RTCP header and reception reports

**The problem.** RTP flows one way. Alice sends voice packets to Bob, but RTP alone never tells
Alice whether Bob hears her cleanly or is suffering 8% packet loss and 45 ms of jitter.

**The fix.** **RTCP** (RFC 3550 §6) runs beside RTP—traditionally on the next higher odd UDP port
(`RTP port + 1`), or shared on the same port with `a=rtcp-mux` (RFC 5761). Using at most ~5% of
session bandwidth, endpoints exchange periodic reports:

- **Sender Reports (SR, PT = 200)** from active senders;
- **Receiver Reports (RR, PT = 201)** from receivers;
- **Source Description (SDES, PT = 202)** identifying the stream;
- **`BYE` (PT = 203)** when a source leaves the session.

```figure
type: header
title: "RTCP Receiver Report (RR, PT = 201) with one reception report block"
note: "Layout from RFC 3550 §6.4.2 (8-byte header + 24-byte report block = 32 bytes)."
fields:
  - {name: Version, short: V, bits: 2, value: 2, about: "RTCP version, always 2"}
  - {name: Padding, short: P, bits: 1, value: 0, about: "1 if padding octets are present"}
  - {name: Report Count, short: RC, bits: 5, value: 1, about: "Number of reception report blocks in this packet"}
  - {name: Packet Type, short: PT, bits: 8, value: 201, highlight: true, about: "200 = Sender Report (SR), 201 = Receiver Report (RR)"}
  - {name: Length, bits: 16, value: 7, about: "Length in 32-bit words minus one (7 → 8 words = 32 bytes)"}
  - {name: SSRC of Packet Sender, short: Sender SSRC, bits: 32, value: "0x7b201104", about: "SSRC of the receiver sending this report"}
  - {name: SSRC_1 (Source Reported), short: SSRC_1, bits: 32, value: "0x3a91c04f", about: "SSRC of the remote media stream being measured"}
  - {name: Fraction Lost, short: Frac, bits: 8, value: 5, highlight: true, about: "Loss since last report as fraction/256 (5/256 ≈ 2.0%)"}
  - {name: Cumulative Packets Lost, short: Cumul Lost, bits: 24, value: 12, about: "Total packets lost since the start of the stream"}
  - {name: Extended Highest Seq Received, short: Ext High Seq, bits: 32, value: 4250, about: "Low 16 bits: highest seq seen; high 16 bits: wraparound count"}
  - {name: Interarrival Jitter, short: Jitter, bits: 32, value: 160, highlight: true, about: "Smoothed variation in packet spacing, in RTP timestamp units (160 / 8000 = 20 ms)"}
  - {name: Last SR Timestamp, short: LSR, bits: 32, value: "0x1a2b3c4d", about: "Middle 32 bits of NTP timestamp from the last Sender Report"}
  - {name: Delay Since Last SR, short: DLSR, bits: 32, value: 6553, about: "Time since receiving that SR, in units of 1/65536 s (≈ 100 ms)"}
```

Notice how clever **Last SR timestamp (LSR)** and **Delay Since Last Sender Report (DLSR)** are.
Alice stamps her SR with her Network Time Protocol (NTP) clock. Bob echoes the middle 32 bits in
`LSR` and records how long he waited before replying in `DLSR`. When Bob's RR arrives at Alice at
time $A$, she calculates round-trip time (RTT) with $\text{RTT} = A - \text{LSR} - \text{DLSR}$.
Her own clock cancels out any offset, so the two phones do not need synchronised clocks.

```show
title: "RTCP Sender Report and Receiver Report measuring call health"
text: "Watch Alice and Bob exchange RTCP SR and RR packets on port RTP+1 so Alice learns Bob's loss, jitter and round-trip delay."
simplifies: "One report each way. RTCP is normally sent about every 5 seconds and bundled with SDES; Bob is also sending audio, so in a real call his report block rides in his own Sender Report rather than a separate RR."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice :16385"}
    bob: {at: [460, 120], kind: phone, label: "bob :20001"}
  links: [alice-bob]
tables:
  "What Alice learns":
    columns: [about Alice's audio at Bob, value, from field]
    rows: []
simulate:
  - caption: "Alice sends an RTCP Sender Report (PT 200) containing her NTP timestamp (T1) and total packets sent (250)."
    send:
      - path: [alice, bob]
        label: "RTCP SR (PT 200)"
        color: "#1c7ed6"
        pdu: {proto: RTCP SR, PT: 200, SSRC: "0x3a91c04f", NTP ts: T1, Pkts sent: 250}
  - caption: "Bob replies with an RTCP Receiver Report (PT 201) reporting 5/256 (~2%) fraction lost, 160 samples (20 ms) jitter, LSR=T1 and DLSR=100 ms."
    send:
      - path: [bob, alice]
        label: "RTCP RR (PT 201)"
        color: "#2b8a3e"
        pdu: {proto: RTCP RR, PT: 201, Frac lost: "5/256 (2%)", Jitter: "160 (20 ms)", LSR: T1, DLSR: 100 ms}
        new: [Frac lost, Jitter]
        tag: [Frac lost, Jitter]
    tables: {"What Alice learns": {set: [["Packet loss", "2.0% (5/256)", "Fraction lost"], ["Jitter", "20 ms (160/8000)", "Jitter"], ["Round trip", "A − LSR − DLSR", "LSR, DLSR"]]}}
  - caption: "What you end with: Alice now knows how her audio is arriving at Bob (2% lost, 20 ms jitter), and computes the round-trip time from her own clock: arrival time A minus LSR minus DLSR. Nothing is resent; RTCP is for monitoring, and the lab voip-rtp-quality-jitter-and-loss reads these reports on a real call."
```

## DTMF: how keypad digits cross a VoIP call

**The problem.** You call your bank's Interactive Voice Response (IVR) menu and hear "Press 5 for
support". On the old analogue phone network, pressing a keypad digit (`0`–`9`, `*`, `#`, `A`–`D`)
played two pure sine waves into the audio—for `5`, 770 Hz and 1,336 Hz. On VoIP, compressed speech
codecs like G.729 or low-bitrate Opus are tuned for human vocal tracts. They **distort pure sine
waves**, so the bank's IVR misses your digit or hears it twice.

**The fix.** VoIP supports three ways to carry DTMF:

| Method | Where it travels | Survives G.729 / Opus? | Pros & cons |
|---|---|---|---|
| **RFC 4733 (`telephone-event`)** | Inside the **RTP** stream (dynamic PT, e.g. `101`) | **Yes** | **Modern standard.** Stays synchronised with audio, survives compression, never lost by SIP proxies. |
| **SIP `INFO`** (RFC 6086 / `dtmf-relay`) | On the **SIP** signalling path | **Yes** | Travels out-of-band over SIP; can arrive out of sync with RTP or be rejected by intermediaries. |
| **In-band audio** | Encoded inside the voice payload itself | **No** (G.711 only) | Works only on uncompressed G.711; mangled by compressed codecs and packet loss. |

Under **RFC 4733** (which replaced RFC 2833), pressing `5` sends a tiny **4-byte event payload**
inside RTP packets marked with the negotiated `telephone-event` payload type (commonly `101`).
While the key is held, the phone sends updates every 20 ms with a growing `Duration`. When the key
is released, it sends **three redundant packets with the `E` (End) bit set to `1`** (RFC 4733
§2.5.1.4) so one lost UDP packet does not leave the digit stuck on.

```figure
type: header
title: "RFC 4733 RTP telephone-event payload (4 bytes) for digit '5'"
note: "Layout from RFC 4733 §2.3. Carried as the payload of an RTP packet with dynamic PT (e.g. 101)."
fields:
  - {name: Event, bits: 8, value: 5, highlight: true, about: "DTMF digit code: 0-9 = digits, 10 = *, 11 = #, 12-15 = A-D"}
  - {name: End, short: E, bits: 1, value: 1, highlight: true, about: "1 on the final packet(s) of the tone (sent 3× for reliability)"}
  - {name: Reserved, short: R, bits: 1, value: 0, about: "Must be 0"}
  - {name: Volume, bits: 6, value: 10, about: "Power level in -dBm0 (10 means -10 dBm0)"}
  - {name: Duration, bits: 16, value: 1280, about: "Tone length in timestamp units (1280 / 8000 = 160 ms)"}
```

```show
title: "Sending DTMF digit '5' with RFC 4733 (RTP PT 101)"
text: "Alice presses '5' for 160 ms during an IVR call. Watch the RTP stream switch briefly from PT 0 (voice) to PT 101 (event 5) with three E=1 end packets."
simplifies: "8 kHz clock; intermediate duration packets are summarised into three steps."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    ivr: {at: [460, 120], kind: host, label: "bank IVR"}
  links: [alice-ivr]
tables:
  "IVR digit detector":
    columns: [RTP PT, event, E bit, duration]
    rows: []
simulate:
  - caption: "Alice presses '5'. Her phone sends an RTP packet with PT 101, M=1 (start of event), Event=5, E=0, Duration=160 (20 ms). Timestamp freezes at the start of the tone (8000)."
    send:
      - path: [alice, ivr]
        label: "PT 101 · Ev=5 · E=0"
        color: "#1c7ed6"
        pdu: {proto: RFC 4733, PT: 101, Event: 5, End: 0, Duration: "160 (20 ms)", Timestamp: 8000}
        tag: [Event, End, Duration]
    tables: {"IVR digit detector": {set: [[101, "digit 5", 0, "20 ms (started)"]]}}
  - caption: "While Alice holds the key, packets continue with the SAME timestamp (8000) and increasing Duration (320, 480... up to 1280 = 160 ms)."
    send:
      - path: [alice, ivr]
        label: "PT 101 · dur=960"
        color: "#1c7ed6"
        pdu: {proto: RFC 4733, PT: 101, Event: 5, End: 0, Duration: "960 (120 ms)", Timestamp: 8000}
        new: [Duration]
    tables: {"IVR digit detector": {set: [[101, "digit 5", 0, "120 ms (held)"]]}}
  - caption: "Alice releases '5'. Her phone sends the final packet (E=1, Duration=1280) THREE times in a row so one lost UDP packet cannot leave the digit stuck on. The IVR registers one digit '5', 160 ms long, and the stream goes back to PT 0 voice packets."
    send:
      - path: [alice, ivr]
        label: "PT 101 · E=1 (×3)"
        color: "#2b8a3e"
        pdu: {proto: RFC 4733, PT: 101, Event: 5, End: 1, Duration: "1280 (160 ms)", Repeat: "3 packets"}
        new: [End, Duration]
        tag: [Event, End, Duration]
    ports: {ivr:alice: {text: "digit 5 OK", tone: ok}}
    tables: {"IVR digit detector": {set: [[101, "digit 5", 1, "160 ms (complete)"]]}}
```

```quiz
question: "During a G.711 call (8 kHz), Bob's receiver sees packet seq 500 (timestamp 10000) followed by packet seq 501 (timestamp 18160, Marker=1). What happened?"
choices:
  - text: "Fifty packets were lost in the network"
    why: "Sequence numbers increment by 1 per packet sent; 500 → 501 means zero packets were lost."
  - text: "The sender paused transmission for 1 second of silence (VAD), then started a new talkspurt"
    correct: true
    why: "Seq advanced by only +1 (no loss), while timestamp jumped by 8,160 samples (160 for packet 500's own 20 ms, then 8,000 = 1 second of silence at 8 kHz) and M=1 marked the start of the new talkspurt."
  - text: "The codec switched from G.711 to Opus mid-call"
    why: "A codec change would change the Payload Type field, not just jump the timestamp by 1 second."
```

```quiz
question: "Why does an RFC 4733 sender transmit the final DTMF packet (with E=1) three times?"
choices:
  - text: "To make the tone play three times louder on the far end"
    why: "All three packets carry the same RTP timestamp and Duration, so the receiver treats them as redundant copies of the same end-of-digit event."
  - text: "Because RTP runs over UDP, and losing the single E=1 packet could leave the receiver unsure when the digit ended"
    correct: true
    why: "RFC 4733 §2.5.1.4 says the final packet SHOULD be sent three times to protect end-of-event detection against UDP packet loss."
  - text: "Because SIP proxies drop the first two RTP packets"
    why: "SIP proxies do not carry RTP packets at all."
```

```quiz
question: "A company's phone system uses G.729 on its WAN trunks, and callers report that pressing digits in external IVR menus fails randomly. In the SDP capture, neither side offered telephone-event (RFC 4733). Why did DTMF fail?"
choices:
  - text: "Without RFC 4733 or SIP INFO, digits fell back to in-band audio, which G.729's speech compression distorts"
    correct: true
    why: "G.729 is optimised for human speech, not pure dual-tone sine waves; in-band DTMF tones get mangled so the remote IVR cannot decode them."
  - text: "G.729 does not support RTCP Receiver Reports"
    why: "RTCP carries quality statistics, not DTMF digits."
  - text: "G.729 only uses odd UDP ports"
    why: "RTP uses even ports (with RTCP on odd ports) regardless of whether the codec is G.711 or G.729."
```

*In the labs:* `voip-sip-registration-and-first-call` reads an SDP offer and answer between `pjsua`
and Asterisk; `voip-rtp-quality-jitter-and-loss` reads the RTCP reports the two ends send each other;
the `voip-media` series reads a call refused with `488` and its SDP (`voip-media-codec-negotiation`),
then keys digits into a PBX menu as RFC 4733 telephone events, as SIP INFO and as in-band tones
(`voip-media-dtmf`).

## Check your understanding

1. Which two lines in an SDP offer tell the far end *where* to send its RTP audio packets?

   <details class="deeper"><summary>Answer</summary>

   The `c=` (Connection Data) line gives the destination IP address, and the `m=audio` line gives
   the destination UDP port.

   </details>

2. Why does the RTP header need *both* a 16-bit Sequence Number and a 32-bit Timestamp?

   <details class="deeper"><summary>Answer</summary>

   The Sequence Number increments by 1 per packet to detect packet loss and restore order; the
   Timestamp advances by audio samples so the receiver knows the exact playout timing even across
   silence gaps or variable frame sizes.

   </details>

3. How can RTCP calculate round-trip time (RTT) between two phones whose wall clocks are not
   synchronised?

   <details class="deeper"><summary>Answer</summary>

   The receiver echoes the sender's SR timestamp in `LSR` and reports its own internal processing
   delay in `DLSR`. The sender subtracts `LSR` and `DLSR` from its own local arrival clock $A$,
   cancelling out any clock offset between the two phones.

   </details>

4. Why is RFC 4733 (`telephone-event`) preferred over both in-band audio and SIP `INFO` for DTMF?

   <details class="deeper"><summary>Answer</summary>

   Unlike in-band audio, RFC 4733 encodes digits as structured event codes that survive compressed
   codecs like G.729 and Opus. Unlike SIP `INFO`, it travels inside the RTP media stream so it
   stays synchronised with voice and works even when SIP proxies do not stay in the path.

   </details>

## Where you'll see this

- `voip-reading-nat-traversal`: explains what breaks when the private IP inside SDP's `c=` line
  cannot be reached across a Network Address Translation (NAT) router.
- `voip-reading-voice-quality-and-qos`: uses RTCP's `Fraction Lost` and `Interarrival Jitter`
  fields to monitor voice quality across the network.
- `voip-reading-sip-security`: shows how Secure Real-time Transport Protocol (SRTP) encrypts the
  RTP payload and swaps `RTP/AVP` for `RTP/SAVP` in SDP.

## Reference

- [RFC 8866](https://www.rfc-editor.org/rfc/rfc8866): SDP: Session Description Protocol (obsoletes RFC 4566; §5 syntax for `v=`, `o=`, `c=`, `m=`, `a=`)
- [RFC 3264](https://www.rfc-editor.org/rfc/rfc3264): An Offer/Answer Model with the Session Description Protocol (SDP)
- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550): RTP: A Transport Protocol for Real-Time Applications (§5.1 RTP fixed header, §6.4.1–6.4.2 RTCP SR/RR and RTT calculation)
- [RFC 3551](https://www.rfc-editor.org/rfc/rfc3551): RTP Profile for Audio and Video Conferences with Minimal Control (Table 4 static payload types)
- [RFC 4733](https://www.rfc-editor.org/rfc/rfc4733): RTP Payload for DTMF Digits, Telephony Tones, and Telephony Signals (§2.3 payload format, §2.5.1.4 3× end-packet retransmission)
- [RFC 5761](https://www.rfc-editor.org/rfc/rfc5761): Multiplexing RTP Data and Control Packets on a Single Port (`a=rtcp-mux`)
- [RFC 6086](https://www.rfc-editor.org/rfc/rfc6086): Session Initiation Protocol (SIP) INFO Method and Package Framework
- [RFC 7587 §4.2](https://www.rfc-editor.org/rfc/rfc7587#section-4.2): Opus 48 kHz RTP clock rate
