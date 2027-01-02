# SDP and RTP: media negotiation, packet headers and DTMF

## Introduction

**What they are and the problem they solve.** The Session Initiation Protocol (SIP) sets up a phone call, but SIP itself knows nothing about
audio codecs, media ports, or keypad tones. To fill that gap, SIP carries a **Session Description
Protocol (SDP)** body inside its messages. Think of SDP as two people agreeing on a shared language
and a meeting room before they start talking.

Once both phones agree, voice packets flow over the **Real-time Transport Protocol (RTP)**. At the
same time, the **RTP Control Protocol (RTCP)** quietly sends back reports on packet loss, jitter,
and delay. This lesson opens up each piece:

**Where they came from.** The `voip-reading-voice-over-ip-basics` lesson told how packet voice began
on the ARPANET in the 1970s, and `voip-reading-sip-fundamentals` how SIP began in 1996. The formats
in this lesson have stories of their own. Mark Handley and Van Jacobson published SDP as RFC 2327 in April 1998 for a session
directory tool on the
Internet's multicast backbone (Mbone) ([RFC 2327 §1](https://www.rfc-editor.org/rfc/rfc2327.html#section-1)).
Jonathan Rosenberg and Henning Schulzrinne added the offer/answer model as RFC 3264 in June 2002
([RFC 3264](https://www.rfc-editor.org/rfc/rfc3264.html)).

RTP is older. At the Internet Engineering Task Force (IETF) meeting in San Diego
in March 1992, audio from the meeting was sent live over User Datagram Protocol (UDP) and IP multicast
to remote listeners as far away as Australia and the United Kingdom, who could ask questions back.
On 17 March the Audio/Video Transport working group met to agree on a common transport protocol for
such tools.

Its minutes record the requirement plainly: the group did not want the Transmission Control
Protocol's (TCP) retransmission and flow control, but it did want sequencing and checksumming. A
strawman header carried a 32-bit timestamp for ordering packets and syncing media. Then came the
catch: a voice stream pauses during silence, so a gap in the timestamps could be silence or loss.
**So the header got a separate sequence number to detect lost packets, next to a timestamp that
marks when each sample was taken.**

That design became RTP, RFC 1889, published in January 1996 by Henning Schulzrinne, with Casner,
Frederick and Jacobson. Its version field still shows the history: version 0 was the protocol first
built into the `vat` audio tool. RFC 3550 later replaced RFC 1889 and kept both fields.

RFC 3550 says RTP follows the principles of application level
framing and integrated layer processing, which D. Clark and D. Tennenhouse proposed in a symposium
paper published in September 1990 ([RFC 3550
§1](https://www.rfc-editor.org/rfc/rfc3550.html#section-1)).

**Where this lesson fits.** This is the fourth reading of the IP telephony module, after
`voip-reading-sip-call-flow`, which named the offer and the answer without opening them. The next
reading, `voip-reading-nat-traversal`, shows what happens to the addresses in SDP when a phone sits
behind a router that rewrites them. The `voip-media-codec-negotiation` and `voip-media-dtmf` labs
put this lesson's codecs and keypad digits on the wire.

## Before you start

- The SIP fundamentals and SIP call flow readings: what a SIP request and response are, the INVITE,
  200 OK and ACK handshake, and re-INVITE.
- The Voice over IP basics reading: codecs, 20 ms packets, jitter and the jitter buffer.
- How a UDP port and an IP address together name where a packet goes.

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
| `a=ptime:20` | Packetization | Preferred milliseconds of audio per packet (20 ms) |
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
text: "Alice's phone prefers G.722 (9), then PCMU (0), then PCMA (8). Bob's phone has no G.722, so it answers with PCMU, the first of hers it can do."
simplifies: "Two pjsua phones call each other directly; 100 Trying is left out. Each phone was set to a short codec list for this run. Times are seconds from the INVITE in a capture on alice."
scene:
  type: ladder
  parties: [{alice: "alice · 192.0.2.10"}, {bob: "bob · 192.0.2.20"}]
  from: "throwaway run: two pjsua 2.14.1 phones on pyite/voip, capture on alice"
tables:
  "where each sends its audio":
    columns: [from, to (address:port), codec]
    rows: []
simulate:
  - caption: "Alice's INVITE carries her SDP offer: receive audio at 192.0.2.10 port 4000, with payload types 9, 0 and 8 in her order of preference, plus 120 for keypad digits (telephone-event)."
    send:
      - {from: alice, to: bob, label: "call, with my offer (INVITE + SDP)", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SDP offer in INVITE, c=: IN IP4 192.0.2.10, m=: audio 4000 RTP/AVP 9 0 8 120, rtpmap: "9 G722, 0 PCMU, 8 PCMA, 120 tel-event"}, new: [m=]}
  - caption: "Bob's phone can't do G.722, so it skips 9 and takes Alice's next choice it supports, 0 (PCMU), plus 120. Its answer in the 200 OK gives its own address: 192.0.2.20 port 4000."
    send:
      - {from: bob, to: alice, label: "answered, my answer (200 OK + SDP)", time: "0.0020 s", color: "#2b8a3e", pdu: {proto: SDP answer in 200 OK, c=: IN IP4 192.0.2.20, m=: audio 4000 RTP/AVP 0 120, rtpmap: "0 PCMU, 120 tel-event"}, new: [m=]}
  - caption: "Alice sends ACK and the audio starts: PCMU, payload type 0, both ways. Each phone sends to the address and port the other wrote in its SDP. G.722 went unused because only one side had it."
    send:
      - {from: alice, to: bob, label: "got it (ACK)", time: "0.0024 s", color: "#1c7ed6"}
      - {from: alice, to: bob, label: "voice (RTP, PT 0)", time: "0.0093 s", color: "#e8590c", at: 0.6, pdu: {proto: RTP, payload type: 0 (PCMU), destination port: 4000}}
      - {from: bob, to: alice, label: "voice (RTP, PT 0)", time: "0.0166 s", color: "#c2255c", at: 1.0}
    tables: {"where each sends its audio": {set: [[alice, "192.0.2.20:4000", PCMU (0)], [bob, "192.0.2.10:4000", PCMU (0)]]}}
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
text: "Two short calls to Bob's phone. In the first, the offer has no codec in common with Bob and fails at once. In the second, the INVITE carries no SDP, so the offer and the answer move to the 200 OK and the ACK."
simplifies: "Two separate runs to the same pjsua phone. In the first, Alice's phone offered only G.722; in the second, the caller was SIPp with a scenario that leaves the SDP out of its INVITE. 100 Trying is left out. Times are seconds from each INVITE."
scene:
  type: ladder
  parties: [{alice: "caller · .10 / .30"}, {bob: "bob · 192.0.2.20"}]
  from: "throwaway runs: pjsua 2.14.1 phones and SIPp 3.7.3 on pyite/voip, captures on each caller"
tables:
  "two calls":
    columns: [call, offer in, answer in, result]
    rows: []
simulate:
  - caption: "Call 1: Alice offers only payload type 9, G.722. Bob's phone has PCMU and PCMA but no G.722."
    send:
      - {from: alice, to: bob, label: "call, offer G.722 only (INVITE)", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SDP offer in INVITE, m=: audio 4000 RTP/AVP 9 120, rtpmap: "9 G722, 120 tel-event"}}
  - caption: "With nothing in common, Bob's phone refuses at once: 488 Not Acceptable Here, with a Warning header saying why, \"No suitable codec for remote offer\". Alice acknowledges and the call is over before it rang."
    send:
      - {from: bob, to: alice, label: "no common codec (488)", time: "0.0014 s", color: "#c92a2a", pdu: {proto: SIP 488 Not Acceptable Here, CSeq: 25101 INVITE, Warning: "399 bob \"No suitable codec…\""}}
      - {from: alice, to: bob, label: "got it (ACK)", time: "0.0017 s", color: "#1c7ed6", at: 0.6}
    tables: {"two calls": {set: [["1: mismatch", INVITE, "(none)", "488, no call"]]}}
  - caption: "Call 2, a late offer: the INVITE has no SDP at all (Content-Length: 0). Bob's phone has nothing to answer, so it makes the offer itself, in its 200 OK: everything it can do, PCMA first."
    send:
      - {from: alice, to: bob, label: "call, no SDP (INVITE)", time: "0.0000 s", color: "#1c7ed6", pdu: {proto: SIP INVITE, CSeq: 1 INVITE, Content-Length: 0}}
      - {from: bob, to: alice, label: "answered, my offer (200 OK + SDP)", time: "0.0029 s", color: "#2b8a3e", at: 0.7, pdu: {proto: SDP offer in 200 OK, c=: IN IP4 192.0.2.20, m=: "audio 4004 RTP/AVP 8 0 96 97 3 98 99 9…"}, new: [m=]}
  - caption: "The caller's answer rides in the ACK: PCMU only, at 192.0.2.30 port 6000. What you end with: with no codec in common a call fails at once with 488, unless a PBX in the middle transcodes. With a late offer the call still settles on one codec; only the messages that carry the offer and the answer change."
    send:
      - {from: alice, to: bob, label: "got it, my answer (ACK + SDP)", time: "0.0031 s", color: "#1c7ed6", pdu: {proto: SDP answer in ACK, c=: IN IP4 192.0.2.30, m=: audio 6000 RTP/AVP 0, rtpmap: 0 PCMU}, new: [m=]}
    tables: {"two calls": {set: [["2: late offer", 200 OK, ACK, "PCMU (0)"]]}}
```

## The offer/answer rules

**The problem.** A call's media can change many times: a codec switch, a video stream added and
dropped, hold and resume. Each change is a new SDP offer and answer. If the two phones ever disagree
about which stream is which, or about which offer an answer belongs to, audio goes to the wrong port
or stops.

**Why offer/answer is a separate RFC.** SDP began as a way to advertise conferences on the
Internet's multicast backbone (Mbone), not to set up phone calls, and its first RFC already said SDP
was not intended for negotiating media encodings ([RFC 2327
§1](https://www.rfc-editor.org/rfc/rfc2327.html#section-1)). A multicast session has one global view
that every listener shares: one address per stream, one list of codecs.

A two-party call has two views. Each side needs its own address, and the codecs must be the overlap
of what both support. RFC 3264 says SDP could describe such sessions but lacked the semantics of how
to agree on them, and it supplies them as the offer/answer model. That is why the rules below live
in RFC 3264, not in SDP itself, and why SDP's current text, RFC 8866, still calls negotiation
outside the scope of session description ([RFC 3264
§1](https://www.rfc-editor.org/rfc/rfc3264.html#section-1)).

**Why SDP is strict, short text.** RFC 8866 explains the format. Text instead of a binary encoding
was chosen for portability, to work over many transports, and so simple text tools could build and
read it. It is deliberately compact, because some transports limit its size. And its strict order
and formatting rules exist because a description might travel by very unreliable means, so most
damage produces a malformed description that is easy to detect and throw away
([RFC 8866 §5](https://www.rfc-editor.org/rfc/rfc8866.html#section-5)).

**The fix.** RFC 3264 sets a handful of strict rules. Think of the `m=` lines as numbered slots on a
form that both sides fill in: a slot can be emptied but never torn out.

- **One open offer at a time** (§4). A phone MUST NOT send a new offer while one it received is
  unanswered, or while its own is unanswered. If both send offers at once, that is **glare**, a word
  RFC 3264 borrows from telephone switches that both tried to seize the same trunk circuit. SIP
  resolves it with `491 Request Pending` and a random wait.
- **The answer mirrors the offer** (§6). It MUST have exactly as many `m=` lines as the offer, in
  the same order, so streams are matched by position. Its `t=` line must equal the offer's.
- **Reject a stream with port 0** (§6). The answerer sets that stream's port to zero, and neither
  side sends media or RTCP for it.
- **At least one common format** (§6.1). An accepted stream must list at least one format from the
  offer, and the same payload type number SHOULD be used for the same codec. Formats are listed in
  order of preference.
- **Version every change** (§8). A new offer keeps the same `o=` line except that its version number
  goes up by exactly one. Same version means same SDP, which is a no-op.
- **Never shrink the list** (§8). A stream is removed by setting its port to zero; a new one goes
  below the others or reuses an emptied slot.

The answer's direction attribute also follows from the offer's (§6.1):

| Offer says | Answer may say |
|---|---|
| `a=sendrecv` (or nothing) | `sendrecv`, `sendonly`, `recvonly` or `inactive` |
| `a=sendonly` | `recvonly` or `inactive` |
| `a=recvonly` | `sendonly` or `inactive` |
| `a=inactive` | `inactive` |

**Hold, by the rules.** RFC 3264 §8.4 puts a stream on hold by marking it `sendonly` if it was
`sendrecv`, or `inactive` if it was `recvonly`. Hold works per direction and per stream. The RFC
adds that the receiver of a held offer SHOULD NOT automatically answer with its own stream on hold,
because some third-party call control setups break when held SDP is answered with held SDP.

RFC 2543 put a call on hold with `c=IN IP4 0.0.0.0`. RFC 3264 no longer recommends it (it stops
RTCP and does not work with IPv6), but a phone MUST still understand it as "send neither RTP nor
RTCP".

```show
title: "RFC 3264's basic exchange: a rejected stream, a version bump and a new slot"
text: "Alice offers audio and two video streams. Bob declines the first video, then later moves his audio port and adds a receive-only stream for telephone events. Watch the m= slots and the o= versions."
simplifies: "Only the o= version and the m= lines are shown; c=, s=, t= and most rtpmap lines are left out. Messages are drawn as bare SDP, not inside INVITE and 200 OK."
scene:
  type: ladder
  from: "RFC 3264 §10.1, Basic Exchange (trimmed)"
  parties: [{alice: "Alice · offerer"}, {bob: "Bob · answerer"}]
tables:
  "m= slots":
    columns: [slot, Alice, Bob]
    rows: []
simulate:
  - caption: "Alice's offer, o= version 2890844526: three m= lines. Audio PCMU on 49170, video H.261 (payload type 31) on 51372, and MPEG video (32) on 53000."
    send:
      - {from: alice, to: bob, label: "offer (3 m= lines)", color: "#1c7ed6", pdu: {proto: SDP offer, o= version: "2890844526", m= 1: audio 49170 RTP/AVP 0, m= 2: video 51372 RTP/AVP 31, m= 3: video 53000 RTP/AVP 32}}
    tables: {"m= slots": {set: [["1 audio", "49170, PCMU", ""], ["2 video", "51372, H261", ""], ["3 video", "53000, MPV", ""]]}}
  - caption: "Bob's answer has exactly three m= lines too. He does not want the first video, so he sets its port to 0: rejected, and no media or RTCP flows for it. Audio comes to him on 49920."
    send:
      - {from: bob, to: alice, label: "answer (slot 2 port 0)", color: "#2b8a3e", pdu: {proto: SDP answer, o= version: "2890844730", m= 1: audio 49920 RTP/AVP 0, m= 2: video 0 RTP/AVP 31, m= 3: video 53000 RTP/AVP 32}, new: [m= 2]}
    tables: {"m= slots": {set: [["1 audio", "49170, PCMU", "49920, PCMU"], ["2 video", "51372, H261", "0 (rejected)"], ["3 video", "53000, MPV", "53000, MPV"]]}}
    mark: {bob: slot 2 rejected}
  - caption: "Later Bob makes a new offer. His o= version goes up by exactly one, to 2890844731. He moves his audio to port 65422, keeps the rejected slot in place with port 0, and adds a fourth m= line below the others: audio for telephone-events, recvonly."
    send:
      - {from: bob, to: alice, label: "new offer (4 m= lines)", color: "#1c7ed6", pdu: {proto: SDP offer, o= version: "2890844731", m= 1: audio 65422 RTP/AVP 0, m= 2: video 0 RTP/AVP 31, m= 4: audio 51434 RTP/AVP 110, a=: recvonly}, new: [o= version, m= 1, m= 4]}
    tables: {"m= slots": {set: [["1 audio", "49170, PCMU", "65422, PCMU"], ["4 audio", "", "51434, events, recvonly"]]}}
  - caption: "Alice accepts with four m= lines. Her own o= version goes up by one, to 2890844527. A recvonly offer must be answered sendonly or inactive; she answers sendonly on 53122. What you end with: slots kept their positions, the dead one stayed as a placeholder, and each change carried a version one higher."
    send:
      - {from: alice, to: bob, label: "answer (slot 4 sendonly)", color: "#2b8a3e", pdu: {proto: SDP answer, o= version: "2890844527", m= 4: audio 53122 RTP/AVP 110, a=: sendonly}, new: [o= version, a=]}
    tables: {"m= slots": {set: [["4 audio", "53122, events, sendonly", "51434, events, recvonly"]]}}
```

```quiz
question: "An offer has three m= lines: audio, video, video. The answerer wants only audio. What must its answer look like?"
choices:
  - text: "Three m= lines in the same order, with port 0 on both video lines"
    correct: true
    why: "RFC 3264 §6: the answer MUST contain exactly the same number of m= lines as the offer, and a stream is rejected by setting its port to zero."
  - text: "One m= line for audio; leaving the video lines out rejects them"
    why: "Streams are matched by position, so the answer MUST keep every m= line. Dropping lines would break the matching."
  - text: "Three m= lines with a=inactive on the video lines"
    why: "inactive keeps a stream set up with no media flowing; rejecting a stream is done with port 0 (RFC 3264 §6)."
```

## The RTP header, field by field

**The problem.** Plain UDP sends packets with no sequence numbers, no timing marks, and no label
saying which codec is inside. If two packets arrive out of order, or if the speaker pauses in
silence, how does the receiver rebuild the audio?

The working group that designed RTP in 1992 saw the catch: a voice stream pauses during silence, so
a gap in the timestamps could be silence or loss. **So the header got a separate sequence number to
detect lost packets, next to a timestamp that marks when each sample was taken.** (The
Introduction tells how that came about.)

```show
title: "Why RTP carries both a sequence number and a timestamp"
text: Step through a talker who pauses, then a packet that is lost, and what each field tells the listener.
simplifies: Three short packets of 20 ms each; real streams start from random sequence numbers and timestamps, and RTP's timestamp counts samples rather than milliseconds.
stage:
  nodes:
    talker: {at: [40, 120], kind: host, label: talker}
    net: {at: [330, 120], kind: cloud, label: IP multicast}
    listener: {at: [620, 120], kind: host, label: remote listener}
  links: [talker-net, net-listener]
tables:
  "listener's view":
    columns: [packet, timestamp, sequence, verdict]
    rows: []
simulate:
  - caption: "Packets go out every 20 ms. The listener sees timestamps 0 and 20, sequence numbers 1 and 2."
    send:
      - {path: [talker, net, listener], label: "seq 1 · ts 0", color: "#1c7ed6"}
      - {path: [talker, net, listener], label: "seq 2 · ts 20", color: "#1c7ed6", at: 0.5}
    tables: {"listener's view": {set: [[a, "0", "1", ok], [b, "20", "2", ok]]}}
  - caption: "The talker pauses, so nothing is sent. The next packet has timestamp 500 but sequence 3: a jump in time with no gap in the count means silence, not loss."
    send:
      - {path: [talker, net, listener], label: "seq 3 · ts 500", color: "#1c7ed6"}
    tables: {"listener's view": {set: [[c, "500", "3", silence before it]]}}
  - caption: "Now one packet is dropped on the way."
    send:
      - {path: [talker, net, listener], label: "seq 4 · ts 520", color: "#c92a2a", drop: lost}
  - caption: "The next arrival is sequence 5. The missing 4 proves a packet was lost, which the timestamps alone could not say. RTP has carried both fields since RFC 1889 in 1996."
    send:
      - {path: [talker, net, listener], label: "seq 5 · ts 540", color: "#2b8a3e"}
    tables: {"listener's view": {set: [[e, "540", "5", "seq 4 lost"]]}}
    ports: {listener:net: {text: loss detected, tone: ok}}
```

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
text: "Alice's phone plays a tone, a second of silence, then the tone again, with silence suppression (VAD) on. Watch the sequence number count packets while the timestamp counts time."
simplifies: "G.711 PCMU at 8000 samples a second, 20 ms (160 samples) per packet. Five of the call's packets are shown; the 88 between the second and the pause are left out. Times are seconds from the first RTP packet in a capture on bob."
scene:
  type: table
  from: "throwaway run: two pjsua 2.14.1 phones on pyite/voip, PCMU with VAD on, tshark 4.2.2 on bob"
tables:
  "RTP packets from alice":
    columns: [seq, timestamp, M bit, sent at]
    rows: []
simulate:
  - caption: "The first packet of the call: sequence number 27747, timestamp 160, and the Marker bit set (M=1): the start of a talkspurt."
    tables: {"RTP packets from alice": {set: [["27747", "160", "1", "0.019 s"]]}}
    mark: {"RTP packets from alice": {"27747": {M bit: info}}}
  - caption: "20 ms later: the sequence number goes up by 1, the timestamp by 160, the samples in one 20 ms packet. The Marker bit is back to 0."
    tables: {"RTP packets from alice": {set: [["27748", "320", "0", "0.039 s"]]}}
  - caption: "The tone stops at 1 s. The silence detector waits a little before it gives up sending, so packets keep coming until 1.80 s: the last is 27836, timestamp 14400. Then the phone sends nothing."
    tables: {"RTP packets from alice": {set: [["27836", "14400", "0", "1.802 s"]]}}
  - caption: "The tone starts again at 2 s. The next packet is 27837: the sequence number went up by just 1, so bob knows nothing was lost. The timestamp jumped by 1760 to 16160: 220 ms of samples, 20 ms for packet 27836 and 200 ms that were never sent. M=1 marks the new talkspurt."
    tables: {"RTP packets from alice": {set: [["27837", "16160", "1", "2.023 s"]]}}
    mark: {"RTP packets from alice": {"27837": {timestamp: warn, M bit: info}}}
  - caption: "And then the steady pattern again: 27838, timestamp 16320, M=0. What you end with: the sequence number counts packets, so gaps in it are losses; the timestamp counts time, so a jump in it is silence."
    tables: {"RTP packets from alice": {set: [["27838", "16320", "0", "2.039 s"]]}}
```

**Why both counters start at a random value.** RFC 3550 says the random
start makes known-plaintext attacks on encryption harder, and asks for it even from a sender that
doesn't encrypt, because its packets may pass through a translator that does. A capture that always
starts at sequence 0 isn't broken, but it is ignoring a SHOULD
([RFC 3550 §5.1](https://www.rfc-editor.org/rfc/rfc3550.html#section-5.1)).

**The other four fields.** The first byte holds three small flags and a count (RFC 3550 §5.1):

- **Padding (`P`)** says extra bytes follow the payload. The last of them holds the count of padding
  bytes to ignore, itself included. Some encryption needs payloads in fixed-size blocks.
- **Extension (`X`)** says one header extension follows the fixed header (§5.3.1).
- **CSRC count (`CC`)** and the **CSRC list** that follows: 0 to 15 Contributing Source identifiers.
  A **mixer**, such as a conference bridge that adds several talkers into one stream, puts its own
  SSRC in the header and lists the SSRCs of the talkers it mixed as CSRCs, which RFC 3550 says allows
  correct talker indication at the receivers. A plain two-party call has `CC = 0`.

The Marker bit's meaning is left to each profile. For audio, RFC 3551 §4.1 says the first packet of a
talkspurt SHOULD have `M = 1` and all others zero, and an application that never suppresses silence
MUST keep it at zero.

**A framework, deliberately unfinished.** RFC 3550's introduction calls RTP "a new style of
protocol". In practice that means RTP is meant to be shaped to each application and often built into
it, rather than run as a separate layer.

The RFC says outright that RTP is "deliberately not complete". It defines only what every real-time
application shares, and leaves the rest to two kinds of companion document: a **profile**, which
maps payload type numbers to encodings (RFC 3551 for audio and video), and a **payload format** for
each codec. Instead of growing options that every receiver must parse, RTP is tailored by changing
or adding header fields as needed. In practice, one header serves G.711, Opus and DTMF alike, and a
codec such as Opus gets its own payload format RFC ([RFC 3550
§1](https://www.rfc-editor.org/rfc/rfc3550.html#section-1)).

### Static versus dynamic payload types

RFC 3551 Table 4 gives classic audio codecs **static payload types**, numbers whose meaning both
sides know even without `a=rtpmap:`:

| PT | Encoding | RTP clock | Note |
|---|---|---|---|
| `0` | `PCMU` (G.711 μ-law) | 8,000 Hz | |
| `3` | `GSM` | 8,000 Hz | |
| `4` | `G723` | 8,000 Hz | |
| `8` | `PCMA` (G.711 A-law) | 8,000 Hz | |
| `9` | `G722` | 8,000 Hz | samples at 16 kHz; 8,000 was assigned in error in RFC 1890 and kept for compatibility (§4.5.2) |
| `13` | `CN` (comfort noise) | 8,000 Hz | RFC 3389: background noise to play during silence |
| `18` | `G729` | 8,000 Hz | |

Newer codecs and events, such as Opus, Adaptive Multi-Rate Wideband (AMR-WB) and RFC 4733 DTMF, use
**dynamic payload types**. RFC 3551 §3 reserves **96–127** for dynamic use; their meaning is set per
session by `a=rtpmap:` in SDP and lasts only for that session. For example, `101` means DTMF only
because SDP said `a=rtpmap:101 telephone-event/8000`. In another call, `101` could be a video codec.

**Why 72 to 76 are off limits.** RTCP's 8-bit packet type sits where RTP's Marker bit and 7-bit
payload type are. An RTP packet with `M = 1` and payload type 72 would read as RTCP type 200, a
Sender Report. RFC 3551 therefore marks **72–76 reserved**, so RTP and RTCP can always be told
apart, and RFC 5761 adds that payload types 64–95 MUST NOT be used when RTP and RTCP share one port
with `a=rtcp-mux`.

## SSRC: a random name for every stream

**The problem.** A receiver may hear several streams at once, and needs a name for each that does
not depend on IP addresses: mixers and translators join networks whose addresses can overlap.

**The fix.** Every source picks a random 32-bit **Synchronization Source (SSRC)** identifier (RFC
3550 §8). An address is not good enough, RFC 3550 warns.

Random numbers can still clash (§8.1). When a thousand sources all start at the
same moment, the worst case, the chance that any two pick the same value is roughly 10⁻⁴. When one
new source joins a thousand that already have unique numbers, it is roughly 2 × 10⁻⁷.

Every RTP implementation MUST still be ready for a collision (§8.2). A collision shows up as packets
with the same SSRC but a different source transport address. A source that finds another source
using its own SSRC MUST send an RTCP `BYE` for the old identifier and pick a new random one. A
receiver that sees two other sources colliding MAY keep one and discard the other until they sort it
out.

```show
title: "An SSRC collision and how it resolves"
text: "Alice and Carol join a conference at the same moment and happen to pick the same random SSRC. Watch the receivers notice, and Alice send BYE and choose a new one."
simplifies: "The SSRC values and addresses are made-up labels, and the shared session is drawn as one cloud. A real collision is rare: RFC 3550 §8.1 puts it near 10⁻⁴ even for 1,000 sources that start together."
stage:
  nodes:
    alice: {at: [40, 60], kind: phone, label: "alice .10"}
    carol: {at: [40, 220], kind: phone, label: "carol .30"}
    net: {at: [330, 140], kind: cloud, label: RTP session}
    bob: {at: [620, 140], kind: phone, label: bob}
  links: [alice-net, carol-net, net-bob]
tables:
  "bob's sources":
    columns: [SSRC, from address, state]
    rows: []
simulate:
  - caption: "Alice starts sending with the random SSRC 0x5a3e9b10. Bob files it under her address."
    send:
      - {path: [alice, net, bob], label: "RTP, SSRC 0x5a3e9b10", color: "#1c7ed6"}
    tables: {"bob's sources": {set: [["0x5a3e9b10", ".10", ok]]}}
  - caption: "Carol starts at the same moment and, by bad luck, picks the same number. Bob now sees one SSRC arriving from two transport addresses: a collision, or a loop."
    send:
      - {path: [carol, net, bob], label: "RTP, SSRC 0x5a3e9b10", color: "#c92a2a"}
      - {path: [carol, net, alice], label: "RTP, SSRC 0x5a3e9b10", color: "#c92a2a", at: 0.4}
    tables: {"bob's sources": {set: [["0x5a3e9b10", ".10 and .30", collision]]}}
    ports: {bob:net: {text: same SSRC twice, tone: bad}}
  - caption: "Alice sees a packet carrying her own SSRC from someone else's address. RFC 3550 §8.2 says she MUST send an RTCP BYE for the old identifier and choose a new random one."
    send:
      - {path: [alice, net, bob], label: "RTCP BYE 0x5a3e9b10", color: "#e8590c"}
    ports: {alice:net: {text: picks a new SSRC, tone: warn}}
  - caption: "Alice carries on as 0x1c47d2e5. Bob has two clean entries again: one SSRC per source. What you end with: random 32-bit names almost never clash, and when they do, a BYE and a fresh number fix it."
    send:
      - {path: [alice, net, bob], label: "RTP, SSRC 0x1c47d2e5", color: "#2b8a3e"}
    tables: {"bob's sources": {set: [["0x5a3e9b10", ".30", ok], ["0x1c47d2e5", ".10", ok]]}}
    ports: {bob:net: {text: two sources again, tone: ok}}
```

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
Her own clock cancels out any offset, so the two phones do not need synchronized clocks.

**What a Sender Report adds.** An SR (RFC 3550 §6.4.1) starts with the same header and the sender's
SSRC, then a 20-byte sender section, then zero or more report blocks like the one above:

- **NTP timestamp** (64 bits): the sender's wall-clock time.
- **RTP timestamp** (32 bits): the same instant on the stream's own RTP clock, with the same random
  starting offset as the data packets. Pairing the two clocks is what RFC 3550 uses to synchronize
  streams with each other, such as one sender's audio with its video.
- **Sender's packet count** and **octet count**: RTP packets and payload bytes sent so far.

**How often reports go.** RFC 3550 §6.2 recommends that RTCP add 5% to the session's bandwidth, a
quarter of it for senders, with a minimum of 5 seconds between reports. In a big session the interval
grows with the number of members, so control traffic stays at 5%.

The reasons are in the same section. In an audio conference the media limits itself, since only one
or two people talk at once, but reports don't: if every member reported at a fixed rate, control
traffic would grow in step with the number of members. So the share is kept **small**, so that it
never gets in the way of carrying the media, and **known**, so it can be included in a bandwidth
reservation and every member can work out its own share.

Giving senders a quarter means that, in a session with many listeners and few talkers, a newcomer
quickly learns who the talkers are. The recommended 5-second minimum keeps a small session from
sending bursts above its share, and stops the interval from shrinking too far during a brief outage,
which would delay recovery when the network heals ([RFC 3550
§6.2](https://www.rfc-editor.org/rfc/rfc3550.html#section-6.2)).

```show
title: "RTCP Sender Report and Receiver Report measuring call health"
text: "Watch Alice and Bob exchange RTCP reports on the port above their RTP port, so Alice learns how her audio arrives at Bob."
simplifies: "Both phones send audio, so each sends Sender Reports with a report block inside. Two of Bob's reports are shown, with the delay and loss that netem added on Alice's sending side for 16 s of the call (40 ms ± 20 ms, 5% loss). Times are seconds from the first packet in a capture on Bob."
scene:
  type: ladder
  parties: [{alice: "alice · RTCP :4001"}, {bob: "bob · RTCP :4001"}]
  from: "throwaway run: two pjsua 2.14.1 phones on pyite/voip, netem on alice, tshark 4.2.2 on bob"
tables:
  "about alice's audio at bob":
    columns: [field, value]
    rows: []
simulate:
  - caption: "Five seconds into the call, Alice sends a Sender Report (packet type 200): her clock (an NTP timestamp) and how much she has sent so far, 253 packets and 40480 bytes."
    send:
      - {from: alice, to: bob, label: "my sending so far (RTCP SR)", time: "5.081 s", color: "#1c7ed6", pdu: {proto: RTCP Sender Report, NTP time: "07:15:13.0769 UTC", packet count: 253, octet count: 40480}}
  - caption: "Bob's Sender Report carries a block about Alice's audio: 0/256 lost since his last report, jitter 4 timestamp units (0.5 ms). LSR echoes the middle of Alice's NTP time, and DLSR says he held it 298 ms. Alice can now work out the round trip from her own clock: arrival time minus LSR minus DLSR."
    send:
      - {from: bob, to: alice, label: "how yours arrives (report block)", time: "5.380 s", color: "#2b8a3e", pdu: {proto: RTCP SR report block, fraction lost: 0/256, cumulative lost: 0, highest seq: 19140, jitter: 4, LSR: "0xa20113af", DLSR: "19567 (298 ms)"}, new: [LSR, DLSR]}
    tables: {"about alice's audio at bob": {set: [[fraction lost, 0/256], [cumulative lost, "0"], [jitter, "4 (0.5 ms)"]]}}
  - caption: "At 13.4 s netem starts delaying and dropping Alice's packets. Bob's next report, at 16.1 s, shows it: 4/256 lost since the last report (about 1.6%), 6 lost since the call began, and jitter up to 106 units, 13.25 ms."
    send:
      - {from: bob, to: alice, label: "how yours arrives (report block)", time: "16.099 s", color: "#c92a2a", pdu: {proto: RTCP SR report block, fraction lost: 4/256, cumulative lost: 6, highest seq: 19675, jitter: 106}, new: [fraction lost, cumulative lost, jitter]}
    tables: {"about alice's audio at bob": {set: [[fraction lost, 4/256], [cumulative lost, "6"], [jitter, "106 (13.25 ms)"]]}}
  - caption: "What you end with: Alice learned about loss and jitter she could never see herself, from Bob's reports every 5 seconds or so. Nothing is resent; RTCP is for watching the call. The lab voip-rtp-quality-jitter-and-loss reads the same reports on a call through a PBX."
```

## How RTCP computes jitter

**The problem.** Jitter is the wobble in packet spacing: sent every 20 ms, packets may arrive 18 ms,
31 ms and 12 ms apart. The receiver cannot read the sender's clock, so it cannot measure each
packet's delay directly.

**The fix: compare spacings, not delays.** RFC 3550 §6.4.1 uses only differences. For each packet
*i*, take the RTP timestamp *S* and the arrival time *R*, counted in the same timestamp units. The
**relative transit time** is *R − S*. It includes an unknown clock offset, but the offset is the same
for every packet, so it drops out when two packets are compared:

$$D(i-1,i) = (R_i - R_{i-1}) - (S_i - S_{i-1})$$

If packets arrive exactly as far apart as they were sent, *D* is zero. The jitter estimate *J* then
moves one sixteenth of the way toward each new |*D*|:

$$J(i) = J(i-1) + \frac{|D(i-1,i)| - J(i-1)}{16}$$

Every implementation MUST use exactly this formula, so a monitor can compare reports from different
products; the 1/16 gain smooths noise while still following real changes. Appendix A.8 gives the C
code. The value
sent in a report block is the integer part, in timestamp units, so divide by the clock rate to get
time: at 8,000 Hz, a jitter of 80 is 10 ms.

```show
title: "Computing interarrival jitter, packet by packet"
text: "Four 20 ms packets at an 8,000 Hz RTP clock. Watch the transit time, D and J change as one packet arrives late."
simplifies: "Made-up arrival times, chosen to show the arithmetic of RFC 3550 §6.4.1 and Appendix A.8; real arrival times come from the receiver's clock. J is kept as a decimal here and reported as its integer part."
stage:
  nodes:
    tx: {at: [40, 120], kind: phone, label: sender}
    net: {at: [330, 120], kind: cloud, label: network}
    rx: {at: [620, 120], kind: phone, label: receiver}
  links: [tx-net, net-rx]
tables:
  "receiver's jitter estimate":
    columns: [packet, S (sent), R (arrived), "transit R − S", "|D|", J]
    rows: []
simulate:
  - caption: "Packet 1: RTP timestamp 0, arrives at 1000 on the receiver's clock. Transit is 1000. That number includes the unknown clock offset, so on its own it means nothing. J starts at 0."
    send:
      - {path: [tx, net, rx], label: "ts 0", color: "#1c7ed6"}
    tables: {"receiver's jitter estimate": {set: [["1", "0", "1000", "1000", "", "0"]]}}
  - caption: "Packet 2: sent 160 units later, arrives 160 units later. Transit is 1000 again, so D = 0 and J stays 0: perfect spacing."
    send:
      - {path: [tx, net, rx], label: "ts 160", color: "#1c7ed6"}
    tables: {"receiver's jitter estimate": {set: [["2", "160", "1160", "1000", "0", "0"]]}}
  - caption: "Packet 3 is held up in a queue: sent at 320, it arrives at 1400. Transit 1080 is 80 more than before, so |D| = 80 (10 ms). J moves a sixteenth of the way: 0 + 80/16 = 5."
    send:
      - {path: [tx, net, rx], label: "ts 320 (late)", color: "#e8590c"}
    tables: {"receiver's jitter estimate": {set: [["3", "320", "1400", "1080", "80", "5"]]}}
    ports: {rx:net: {text: 10 ms late, tone: warn}}
  - caption: "Packet 4 is on time again: sent at 480, arrives at 1480, transit 1000. Compared with the late packet, |D| is 80 once more, so J = 5 + (80 − 5)/16 = 9.69."
    send:
      - {path: [tx, net, rx], label: "ts 480", color: "#1c7ed6"}
    tables: {"receiver's jitter estimate": {set: [["4", "480", "1480", "1000", "80", "9.69"]]}}
  - caption: "A report sent now carries jitter 9: about 1.1 ms at 8,000 Hz. What you end with: one late packet counts twice, once when it is late and once when the next is on time, and the 1/16 gain keeps a single spike from swinging the number far."
    tables: {"receiver's jitter estimate": {set: [["4", "480", "1480", "1000", "80", "9.69 (report: 9)"]]}}
    ports: {rx:net: {text: "jitter 9 units", tone: info}}
```

```quiz
question: "A receiver's jitter estimate is J = 32 (8,000 Hz clock). The next packet's spacing differs from the sender's by |D| = 160. What is the new J?"
choices:
  - text: "40"
    correct: true
    why: "RFC 3550 §6.4.1: J(i) = J(i−1) + (|D| − J(i−1))/16 = 32 + (160 − 32)/16 = 32 + 8 = 40."
  - text: "160"
    why: "J does not jump to the newest |D|; it moves only one sixteenth of the way toward it."
  - text: "96"
    why: "That is the plain average of 32 and 160. RFC 3550 uses a 1/16 gain, not a two-sample average."
```

## DTMF: how keypad digits cross a VoIP call

**The problem.** You call your bank's Interactive Voice Response (IVR) menu and hear "Press 5 for
support". On the old analog phone network, pressing a keypad digit (`0`–`9`, `*`, `#`, `A`–`D`)
played two pure sine waves into the audio—for `5`, 770 Hz and 1,336 Hz. On VoIP, compressed speech
codecs like G.729 or low-bitrate Opus are tuned for human vocal tracts. They **distort pure sine
waves**, so the bank's IVR misses your digit or hears it twice.

**The fix.** VoIP supports three ways to carry DTMF:

| Method | Where it travels | Survives G.729 / Opus? | Pros & cons |
|---|---|---|---|
| **RFC 4733 (`telephone-event`)** | Inside the **RTP** stream (dynamic PT, e.g. `101`) | **Yes** | **Modern standard.** Stays synchronized with audio, survives compression, never lost by SIP proxies. |
| **SIP `INFO`** (RFC 6086 / `dtmf-relay`) | On the **SIP** signaling path | **Yes** | Travels out-of-band over SIP; can arrive out of sync with RTP or be rejected by intermediaries. |
| **In-band audio** | Encoded inside the voice payload itself | **No** (G.711 only) | Works only on uncompressed G.711; mangled by compressed codecs and packet loss. |

Under **RFC 4733** (which replaced RFC 2833), pressing `5` sends a tiny **4-byte event payload**
inside RTP packets marked with the negotiated `telephone-event` payload type (commonly `101`).
While the key is held, the phone sends updates every 20 ms with a growing `Duration`. When the key
is released, it sends **three redundant packets with the `E` (End) bit set to `1`** (RFC 4733
§2.5.1.4) so one lost UDP packet does not leave the digit stuck on.

The event codes come from RFC 4733 §3.2: digits `0`–`9` are codes 0–9, `*` is 10, `#` is 11, and
`A`–`D` are 12–15. The RFC notes that A to D are rarely met outside special applications. The
`a=fmtp:101 0-16` line in the SDP above is the receiver's list of events it accepts; code 16 is a
line flash, which the event registry now marks deprecated. If no list is given, a sender SHOULD
assume only events 0–15.

Four more rules from §2.5.1 explain what you see in a capture:

- Events **share the audio stream's sequence numbers and timestamp base**, which is why the card
  below counts straight through the digit.
- **Every update for one press repeats the first packet's timestamp**, the moment the tone began, and
  only the `Duration` grows.
- The **first packet of an event MUST have the Marker bit set**, the last MUST have `E` set, and the
  ones in between carry neither.
- `Duration` tops out at 0xFFFF (about 8.2 s at 8,000 Hz); a longer event is sent as segments, and
  only the last sets `E`.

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
title: "Sending DTMF digit '5' with RFC 4733 events"
text: "Alice presses 5 during a call. Watch her RTP stream switch from voice (PT 0) to telephone events (PT 120 in this call's SDP) and back."
simplifies: "Two pjsua phones, PCMU. The phone sends a 200 ms key press (duration 1600 at 8000 a second); six of its twelve event packets are shown. Times are seconds from the call's INVITE in a capture on bob."
scene:
  type: table
  from: "throwaway run: two pjsua 2.14.1 phones on pyite/voip, call d_2833 5, tshark 4.2.2 on bob"
tables:
  "RTP packets from alice":
    columns: [seq, PT, timestamp, "M / E", event, duration]
    rows: [["24135", "0 (voice)", "40000", "0", "", ""]]
simulate:
  - caption: "Before the key press: voice packets, payload type 0, timestamp up by 160 each 20 ms. Here 24135, timestamp 40000."
  - caption: "Alice presses 5. The next packet is payload type 120, telephone-event, the number this call's SDP gave it. Event 5, M=1 (a new event), end bit E=0, duration 160: 20 ms so far. Its timestamp, 40160, marks when the tone started."
    tables: {"RTP packets from alice": {set: [["24136", "120 (event)", "40160", "1 / 0", "5", "160"]]}}
    mark: {"RTP packets from alice": {"24136": {"M / E": info, event: info}}}
  - caption: "While the key is held, a packet goes every 20 ms with the same timestamp, 40160, and a growing duration: 320, 480, and so on."
    tables: {"RTP packets from alice": {set: [["24137", "120 (event)", "40160", "0 / 0", "5", "320"], ["24138", "120 (event)", "40160", "0 / 0", "5", "480"]]}}
    mark: {"RTP packets from alice": {"24138": {timestamp: info, duration: info}}}
  - caption: "The key is released at 1600 (200 ms). The end packet (E=1) goes three times, 24145 to 24147, so that one lost UDP packet can't leave the digit stuck on."
    tables: {"RTP packets from alice": {set: [["24145", "120 (event)", "40160", "0 / 1", "5", "1600"], ["24146", "120 (event)", "40160", "0 / 1", "5", "1600"], ["24147", "120 (event)", "40160", "0 / 1", "5", "1600"]]}}
    mark: {"RTP packets from alice": {"24145": {"M / E": ok}, "24146": {"M / E": ok}, "24147": {"M / E": ok}}}
  - caption: "Then voice again: 24148, payload type 0, timestamp 42080. Bob's phone logged one digit: \"Received DTMF digit 5\". The sequence number went up by one every packet, events included, because they share one stream."
    tables: {"RTP packets from alice": {set: [["24148", "0 (voice)", "42080", "0", "", ""]]}}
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
    why: "G.729 is optimized for human speech, not pure dual-tone sine waves; in-band DTMF tones get mangled so the remote IVR cannot decode them."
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

## Summary

- SDP is the text inside SIP messages in which each phone says where it wants to receive audio
  (address and port) and which codecs it can use, in order of preference.
- The answer matches the offer line for line. A stream is refused by setting its port to 0, never by
  leaving its line out.
- With no codec in common, a call fails with 488 unless a PBX in the middle transcodes. A late offer
  moves the offer to the 200 OK and the answer to the ACK.
- In RTP, the sequence number counts packets and shows loss. The timestamp counts samples and shows
  when each packet should play.
- Static payload types such as 0 and 8 always mean the same codec. Numbers from 96 to 127 mean only
  what this call's SDP says.
- Every stream has a random SSRC. If two sources pick the same one, the one that notices sends a BYE
  and picks another.
- RTCP carries reports back: fraction lost, jitter, and two fields that give the round-trip time
  without synchronized clocks.
- Keypad digits travel best as RFC 4733 events inside the RTP stream, because compressed codecs
  distort the tones themselves.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Offer/answer | one side proposes the media, the other accepts or refuses each stream | SDP offer/answer and codec negotiation |
| Late offer | an INVITE without SDP, so the offer comes back in the 200 OK | SDP offer/answer and codec negotiation |
| Transcoding | decoding one codec and encoding another in the middle of a call | SDP offer/answer and codec negotiation |
| Glare | both sides send an offer at the same time | The offer/answer rules |
| Sequence number | the RTP counter that goes up by one per packet | The RTP header, field by field |
| RTP timestamp | the sampling instant of a packet's first sample, on the codec's RTP clock | The RTP header, field by field |
| Marker bit | set on the first packet of speech after silence | The RTP header, field by field |
| Payload type | the number that says which format an RTP packet carries | Static versus dynamic payload types |
| SSRC | the random 32-bit name of one stream | SSRC: a random name for every stream |
| Sender and Receiver Report | the RTCP packets that say what was sent and how it arrived | The RTCP header and reception reports |
| Interarrival jitter | the smoothed change in transit time from packet to packet | How RTCP computes jitter |
| Telephone event | a keypad digit sent as an event code in RTP (RFC 4733) | DTMF: how keypad digits cross a VoIP call |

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
   synchronized?

   <details class="deeper"><summary>Answer</summary>

   The receiver echoes the sender's SR timestamp in `LSR` and reports its own internal processing
   delay in `DLSR`. The sender subtracts `LSR` and `DLSR` from its own local arrival clock $A$,
   canceling out any clock offset between the two phones.

   </details>

4. Why is RFC 4733 (`telephone-event`) preferred over both in-band audio and SIP `INFO` for DTMF?

   <details class="deeper"><summary>Answer</summary>

   Unlike in-band audio, RFC 4733 encodes digits as structured event codes that survive compressed
   codecs like G.729 and Opus. Unlike SIP `INFO`, it travels inside the RTP media stream so it
   stays synchronized with voice and works even when SIP proxies do not stay in the path.

   </details>

## Where you'll see this

- `voip-reading-nat-traversal`: explains what breaks when the private IP inside SDP's `c=` line
  cannot be reached across a Network Address Translation (NAT) router.
- `voip-reading-voice-quality-and-qos`: uses RTCP's `Fraction Lost` and `Interarrival Jitter`
  fields to monitor voice quality across the network.
- `voip-reading-sip-security`: shows how Secure Real-time Transport Protocol (SRTP) encrypts the
  RTP payload and swaps `RTP/AVP` for `RTP/SAVP` in SDP.

## Reference

- [RFC 8866](https://www.rfc-editor.org/rfc/rfc8866.html): SDP: Session Description Protocol (obsoletes RFC 4566; §5 syntax for `v=`, `o=`, `c=`, `m=`, `a=`)
- [RFC 3264](https://www.rfc-editor.org/rfc/rfc3264.html): An Offer/Answer Model with the Session Description Protocol (SDP)
- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html): RTP: A Transport Protocol for Real-Time Applications (§5.1 RTP fixed header, §6.4.1–6.4.2 RTCP SR/RR and RTT calculation)
- [RFC 3551](https://www.rfc-editor.org/rfc/rfc3551.html): RTP Profile for Audio and Video Conferences with Minimal Control (Table 4 static payload types)
- [RFC 4733](https://www.rfc-editor.org/rfc/rfc4733.html): RTP Payload for DTMF Digits, Telephony Tones, and Telephony Signals (§2.3 payload format, §2.5.1.4 3× end-packet retransmission)
- [RFC 5761](https://www.rfc-editor.org/rfc/rfc5761.html): Multiplexing RTP Data and Control Packets on a Single Port (`a=rtcp-mux`)
- [RFC 6086](https://www.rfc-editor.org/rfc/rfc6086.html): Session Initiation Protocol (SIP) INFO Method and Package Framework
- [RFC 7587 §4.2](https://www.rfc-editor.org/rfc/rfc7587.html#section-4.2): Opus 48 kHz RTP clock rate
- IETF Audio/Video Transport working group, ["Minutes, 17 March 1992, San Diego"](https://www.ietf.org/ietf-ftp/ietf/avt/avt-minutes-92mar.txt): the audiocast over UDP and IP multicast to remote sites (Australia to the UK), no TCP-style retransmission, the strawman timestamp, and a separate sequence number because silence leaves gaps (Introduction)
- H. Schulzrinne, S. Casner, R. Frederick and V. Jacobson, ["RTP: A Transport Protocol for Real-Time Applications", RFC 1889](https://www.rfc-editor.org/rfc/rfc1889.html), January 1996: sequence number to detect loss and restore order, timestamp as the sampling instant, version 0 as the protocol first built into vat (Introduction)
- H. Schulzrinne, ["Historical Notes" on RTP](https://www.cs.columbia.edu/~hgs/rtp/history.html), Columbia University: March 1992 first IETF audiocast in San Diego (Introduction)
- M. Handley and V. Jacobson, ["SDP: Session Description Protocol", RFC 2327](https://www.rfc-editor.org/rfc/rfc2327.html), April 1998: §1 SDP for advertising conferences on the Mbone, not intended for negotiating media encodings; authors' names from Appendix C (The offer/answer rules; Introduction)
- [RFC 3264 §1](https://www.rfc-editor.org/rfc/rfc3264.html#section-1): SDP originally conceived for Mbone multicast sessions, unicast needs two addresses and the codec overlap, offer/answer supplies the missing semantics; authors' names from Authors' Addresses (The offer/answer rules; Introduction)
- A. Begen, P. Kyzivat, C. Perkins and M. Handley, ["SDP: Session Description Protocol", RFC 8866](https://www.rfc-editor.org/rfc/rfc8866.html), January 2021: §1 negotiation outside the scope of session description; §5 text chosen for portability, transports and toolkits, deliberately compact, strict ordering so damage is detected (Why SDP is strict, short text)
- [RFC 3550 §1, §5.1 and §6.2](https://www.rfc-editor.org/rfc/rfc3550.html#section-1): RTP follows application level framing and integrated layer processing (Clark and Tennenhouse, "Architectural Considerations for a New Generation of Protocols", September 1990, RFC 3550 reference [10]), deliberately not complete, profiles and payload formats, tailored by header changes rather than options; random initial sequence number and timestamp against known-plaintext attacks; why RTCP is a small, known fraction, a quarter for senders, and a 5 s minimum (RTP header; How often reports go)
- J. Rosenberg and H. Schulzrinne, ["An Offer/Answer Model with the Session Description Protocol (SDP)", RFC 3264](https://www.rfc-editor.org/rfc/rfc3264.html), June 2002: §4 glare; §6, §6.1 answer rules; §8 o= version and m= slots; §8.4 hold; §10.1 example in the card (The offer/answer rules)
- H. Schulzrinne et al., [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html), July 2003: §5.1 P, X, CSRC; §6.2 RTCP interval; §6.4.1 SR and jitter; A.8; §8 SSRC collisions (RTP header; SSRC; jitter)
- H. Schulzrinne and S. Casner, [RFC 3551](https://www.rfc-editor.org/rfc/rfc3551.html), July 2003: §3 dynamic 96–127; §4.1 Marker bit; §4.5.2 G.722 clock; Table 4; 72–76 reserved (payload types)
- R. Zopf, ["Real-time Transport Protocol (RTP) Payload for Comfort Noise (CN)", RFC 3389](https://www.rfc-editor.org/rfc/rfc3389.html), September 2002: payload type 13 (payload types)
- C. Perkins and M. Westerlund, ["Multiplexing RTP Data and Control Packets on a Single Port", RFC 5761](https://www.rfc-editor.org/rfc/rfc5761.html), April 2010: §4 packet type overlap, 64–95 unused with rtcp-mux (payload types)
- H. Schulzrinne and T. Taylor, [RFC 4733](https://www.rfc-editor.org/rfc/rfc4733.html), December 2006: §2.5.1.2, §2.5.1.3 event rules; §3.2 codes; Table 7 (DTMF)
