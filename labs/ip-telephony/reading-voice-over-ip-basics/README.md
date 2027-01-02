# Voice over IP basics: codecs, packets, delay and quality

## Introduction

**What it is.** When you speak into a phone or laptop, your voice is a smooth sound wave in air. An Internet
Protocol (IP) network cannot carry a continuous wave. It only moves small packets of bytes.

**Voice over IP (VoIP)** bridges that gap. A phone slices your speech into tiny pieces, turns each
piece into numbers, and wraps those numbers in network headers. Those packets then cross the same
links that carry web pages and email. At the far end, the other phone catches the packets, smooths
out uneven arrival times, and plays the sound wave back into an earpiece.

**The problem it solves.** A live call has one hard rule that web browsing does not: it cannot pause to wait for a missing
packet. This lesson walks through the whole chain:

- how speech becomes packets (sampling, codecs, and packet size);
- how much bandwidth a call really uses once you count every header;
- how delay, jitter, and packet loss affect what you hear;
- how engineers turn those network numbers into a single call-quality score.

**Where it came from.** Voice over packets is older than the Internet itself. Danny Cohen of
the University of Southern California's Information Sciences Institute wrote the specification of a
Network Voice Protocol for real-time speech across the ARPANET, the research network that came
before the Internet. By his account in Request for Comments (RFC) 741, the protocol was first
implemented in December 1973. In August 1974 it carried real-time packet voice between the
Information Sciences Institute and the Massachusetts Institute of Technology's Lincoln Laboratory,
and in January 1976 it ran a voice conference among four sites.

Two problems shaped it. Speech had to be squeezed hard: the protocol used vocoders such as linear
predictive coding, whose peak rate RFC 741 puts at 3,490 bit/s. And a conversation can't wait. Among
the protocol's design goals, RFC 741 lists **avoiding end-to-end retransmission**, keeping the
maximum delay low, and recovering from the loss of any message without catastrophic effects. The
card at the start of the first section steps through those two rules.

**Where it's used today.** The copper telephone network is being retired, and the `pstn` module's
last reading, `pstn-reading-the-road-to-ip-telephony`, tells how. Mobile calls on 4G use voice over
LTE (VoLTE), whose GSMA IR.92 profile carries telephony over the IP Multimedia Subsystem (IMS). And
every WebRTC endpoint, the kind of voice engine built into web browsers, must implement the Opus and
G.711 codecs (RFC 7874 §3), so a browser tab can place a call too.

**Where this lesson fits.** This is the first lesson of the IP telephony module, after the public
telephone network lessons of the `pstn` module. It covers the media side of a call. The readings
that follow add the signaling: `voip-reading-sip-fundamentals`, then `voip-reading-sip-call-flow`
and `voip-reading-sdp-and-rtp`. The first hands-on lab is `voip-sip-registration-and-first-call`.

## Before you start

This is the first reading of the module, so it assumes no telephony. It does assume you know what an
IP packet, a UDP header and an Ethernet frame are, and that a router holds packets in a queue when a
link is busy. Two protocols are named here and taught in later readings: SIP, which sets a call up,
and SDP, the text in which two phones agree on a codec.

## From sound wave to bits: sampling and codecs

Two decisions from the first packet-voice experiments, in the 1970s, are still the core of VoIP:
**compress the voice, and never stop the call to resend a lost packet**. Codecs in this section
trade bandwidth against quality; later sections show why a lost voice packet stays lost.
(The Introduction tells the story of those experiments, and this card steps through it.)

```show
title: "1973–1974: packet voice on the ARPANET"
text: Step through the Network Voice Protocol carrying compressed speech, losing one packet and carrying on.
simplifies: Two hosts and one network cloud stand for the ARPANET sites and their packet switches; the packet sizes and timing are illustrative.
stage:
  nodes:
    isi: {at: [40, 120], kind: host, label: USC-ISI}
    net: {at: [330, 120], kind: cloud, label: ARPANET}
    ll: {at: [620, 120], kind: host, label: Lincoln Laboratory}
  links: [isi-net, net-ll]
simulate:
  - caption: "At USC-ISI, a vocoder compresses speech hard: its linear predictive coding peaks at about 3,490 bit/s, a small fraction of the 64 kbit/s the phone network uses."
    send:
      - {path: [isi, net, ll], label: "voice 1 (vocoded)", color: "#1c7ed6"}
  - caption: "The next packet is lost in the network."
    send:
      - {path: [isi, net, ll], label: "voice 2", color: "#c92a2a", drop: lost}
  - caption: "The protocol avoids end-to-end retransmission. Asking for voice 2 again would delay everything after it, so the receiver plays on."
    send:
      - {path: [isi, net, ll], label: "voice 3", color: "#1c7ed6"}
    ports: {ll:net: {text: no resend, tone: info}}
  - caption: "The conversation continues with a brief gap. Today's VoIP keeps the same two rules: compress the voice, and let a lost packet stay lost."
    send:
      - {path: [isi, net, ll], label: "voice 4", color: "#2b8a3e"}
    ports: {ll:net: {text: call goes on, tone: ok}}
```

**The problem.** A microphone outputs a smooth analog voltage that rises and falls with your
voice. A packet network needs discrete numbers, and those numbers must be compact enough to carry
dozens or hundreds of calls on one link.

**The fix.** Two steps turn a sound wave into bits: **sampling** and **quantizing**.

First, the phone **samples** the voltage at a steady beat. Think of taking snapshots of a wave's
height thousands of times a second. By the Nyquist-Shannon sampling theorem, capturing frequencies
up to $f$ requires at least $2f$ samples per second. Traditional Public Switched Telephone Network
(PSTN) narrowband telephony carries human speech from 300 Hz to 3,400 Hz, so it samples at
**8,000 Hz (8 kHz)** — one snapshot every 0.125 milliseconds (ms).

Second, the phone **quantizes** each snapshot into a fixed-size number. **G.711**, a standard from
the International Telecommunication Union Telecommunication Standardization Sector (ITU-T), uses
8-bit logarithmic companding. It gives finer precision to quiet sounds and coarser steps to loud
ones. North America and Japan use μ-law (`PCMU`), while Europe and most of the rest of the world
use A-law (`PCMA`). At 8,000 samples per second and 8 bits per sample, raw voice takes
**64 kbit/s**.

A **codec** (short for coder-decoder) is the algorithm that compresses those samples at the sender
and rebuilds audio at the receiver. Compressing further saves bandwidth, but it costs processor
work and **algorithmic delay**. Algorithmic delay is the time the encoder must wait to collect a
full speech frame—and sometimes "look ahead" into the next frame—before compressing it.

```mermaid
flowchart LR
  M["Microphone<br/>(analog wave)"] --> S["Sampler<br/>(e.g. 8 kHz)"]
  S --> C["Codec<br/>(G.711 / G.729 / Opus)"]
  C --> P["Packetizer<br/>(20 ms = 160 B for G.711)"]
  P --> N["RTP / UDP / IP<br/>packets onto LAN"]
```

Three codecs dominate modern VoIP networks, each making a different trade-off (each one is carried
inside **Real-time Transport Protocol (RTP)** packets with a payload type number):

| Codec | Standard | Sampling rate | Payload bit rate | Frame size / look-ahead | RTP payload type | Typical use |
|---|---|---|---|---|---|---|
| **G.711** (`PCMU` / `PCMA`) | ITU-T G.711 | 8 kHz (narrowband) | 64 kbit/s | Sample-by-sample (0.125 ms) / 0 ms | 0 (`PCMU`), 8 (`PCMA`) | Local Area Network (LAN), Session Initiation Protocol (SIP) trunks, universal fallback |
| **G.729** | ITU-T G.729 | 8 kHz (narrowband) | 8 kbit/s | 10 ms / 5 ms (15 ms algorithmic) | 18 | Legacy low-bandwidth Wide Area Network (WAN) links |
| **Opus** | Request for Comments (RFC) 6716 | 8–48 kHz (narrowband to fullband) | 6–510 kbit/s (variable) | 2.5–60 ms (default 20 ms) / 2.5–6.5 ms | Dynamic (96–127) | WebRTC, mobile, modern softphones |

Each codec fits a different job:

- **G.711** needs almost zero central processing unit (CPU) work and adds virtually no algorithmic
  delay. That makes it the universal baseline on Local Area Networks (LANs) and Session Initiation
  Protocol (SIP) trunks.
- **G.729** shrinks the voice payload eightfold to 8 kbit/s by modeling the human vocal tract
  using Conjugate-Structure Algebraic-Code-Excited Linear Prediction (CS-ACELP). The cost is 15 ms
  of algorithmic delay and poor clarity on music or keypad tones.
- **Opus** (RFC 6716) combines the SILK speech codec layer, optimized for speech, and a music-optimized layer
  (Constrained Energy Lapped Transform, CELT). It adjusts its bit rate on the fly to match the link
  and supports wideband (16 kHz) and fullband (48 kHz) audio, which sound much clearer than
  narrowband PSTN speech.

```show
title: Same 20 ms of speech, three different codecs
text: Compare the payload bytes and packet rate produced by G.711, G.729 and Opus (at 24 kbit/s) for a 20 ms packetization interval.
simplifies: One direction of a single call over IPv4, counted at Layer 3 (Ethernet adds 18 bytes more per packet); silence suppression (VAD) is off so packets flow at a steady 50 packets/s.
stage:
  nodes:
    p1: {at: [40, 110], kind: phone, label: "alice · phone"}
    r1: {at: [260, 110], label: "wan router"}
    p2: {at: [480, 110], kind: phone, label: "bob · phone"}
  links:
    - {p1-r1: "LAN"}
    - {r1-p2: "WAN"}
tables:
  "Codec comparison (20 ms, 50 pps)":
    columns: [codec, payload, L3 pkt, L3 rate]
    rows: []
simulate:
  - caption: "With G.711 (PCMU, PT 0), alice's phone packs 160 bytes of uncompressed companded speech into each 20 ms packet. Adding 40 bytes of IPv4+UDP+RTP headers makes a 200-byte IP packet: 80.0 kbit/s at Layer 3."
    send:
      - path: [p1, r1, p2]
        label: "RTP G.711 (200 B)"
        color: "#e8590c"
        pdu: {proto: RTP/UDP/IPv4, Codec: "G.711 PCMU (PT 0)", Interval: 20 ms, Payload: 160 B, IPv4+UDP+RTP: 40 B, Total L3: 200 B}
        tag: [Codec, Payload, Total L3]
    tables: {"Codec comparison (20 ms, 50 pps)": {set: [[G.711, 160 B, 200 B, 80.0 kbit/s]]}}
  - caption: "Switching to G.729 (PT 18) packs two 10 ms compressed frames (20 bytes) per 20 ms packet. The same 40 bytes of headers now outweigh the speech 2-to-1, giving a 60-byte IP packet (24.0 kbit/s)."
    send:
      - path: [p1, r1, p2]
        label: "RTP G.729 (60 B)"
        color: "#2b8a3e"
        pdu: {proto: RTP/UDP/IPv4, Codec: "G.729 (PT 18)", Interval: 20 ms, Payload: 20 B, IPv4+UDP+RTP: 40 B, Total L3: 60 B}
        new: [Codec, Payload, Total L3]
        tag: [Codec, Payload, Total L3]
    tables: {"Codec comparison (20 ms, 50 pps)": {set: [[G.729, 20 B, 60 B, 24.0 kbit/s]]}}
  - caption: "With Opus at 24 kbit/s (a dynamic payload type, such as the 111 used in the SDP lesson), 20 ms of speech takes 60 bytes. The IP packet is 100 bytes (40.0 kbit/s): half the bandwidth of G.711, and Opus can carry wideband audio that G.711 cannot."
    send:
      - path: [p1, r1, p2]
        label: "RTP Opus (100 B)"
        color: "#1c7ed6"
        pdu: {proto: RTP/UDP/IPv4, Codec: "Opus 24k (PT 111)", Interval: 20 ms, Payload: 60 B, IPv4+UDP+RTP: 40 B, Total L3: 100 B}
        new: [Codec, Payload, Total L3]
        tag: [Codec, Payload, Total L3]
    tables: {"Codec comparison (20 ms, 50 pps)": {set: [[Opus 24k, 60 B, 100 B, 40.0 kbit/s]]}}
  - caption: "What you end with: the 40 bytes of headers are the same on every packet, whatever the codec. Compare the rows: shrinking the speech from 160 B to 20 B cut the IP rate only from 80 to 24 kbit/s, because 40 of G.729's 60 bytes are headers. Budget a call by its packet, not by its codec rate; the next section adds Ethernet's 18 bytes too."
```

**Why Opus has two layers.** RFC 6716, which defines Opus, gives the reason for two layers in one
codec: linear prediction codes the low frequencies of speech more efficiently than a transform (the
modified discrete cosine transform) does, while the transform wins for music and for the higher
frequencies of speech. A codec with both can cover a wider range than either alone, and can combine
them for better quality.

The speech layer is based on Skype's SILK codec, though the version
in Opus is changed enough that it can't talk to the original SILK. The transform layer, CELT, isn't
used for speech at wideband or below, where it doesn't help, but is the one meant for music. The
RFC makes the decoder's source code, not the prose, the normative part, because the decoder does
integer and fixed-point arithmetic that must be done exactly, including rounding
([RFC 6716 §1](https://www.rfc-editor.org/rfc/rfc6716.html#section-1), §2). Jean-Marc Valin and Timothy
Terriberry of Mozilla and Koen Vos of Skype wrote RFC 6716, published in September 2012.

### Opus on the wire: one clock, many settings

G.711 and G.729 are fixed: one bit rate, one audio band, one payload type from RFC 3551. Opus is a
family of settings, so the phones agree on more than its name. Three rules from RFC 7587 explain what
you see in a capture.

**The payload type is always dynamic.** Opus has no fixed number. Each call's Session Description
Protocol (SDP) maps one from 96 to 127 with a line such as `a=rtpmap:111 opus/48000/2`, and RFC 7587 §7
requires `48000` and `2` there even for a mono narrowband call.

**The RTP clock always runs at 48 kHz.** RFC 7587 §4.1 says the RTP timestamp counts at 48,000 per
second in every Opus mode, whatever audio band is really coded. So 20 ms of Opus moves the timestamp
by 960 (Table 2 in §4.2), where 20 ms of G.711 moves it by 160. Steps of 960 in a capture mean Opus at 20 ms.

**The receiver states its wishes in `a=fmtp`.** RFC 7587 §6.1 defines optional parameters, each one a
hint from the side that receives:

| Parameter | What the receiver is asking for | Default if absent |
|---|---|---|
| `maxplaybackrate` | the highest sample rate it can play, for example 16000 for wideband | 48000 |
| `maxaveragebitrate` | the highest average bit rate it wants, in bit/s | the mode's maximum |
| `useinbandfec` | `1` if it can use Opus's in-band Forward Error Correction (FEC) | 0 |
| `usedtx` | `1` if it prefers Discontinuous Transmission (DTX) during silence | 0 |
| `ptime` / `maxptime` | preferred and largest packet duration, in ms | 20 / 120 |

How many bits does good Opus speech need? For 20 ms frames, RFC 7587 §3.1.1 lists these "sweet
spots": 8 to 12 kbit/s for narrowband speech, 16 to 20 kbit/s for wideband speech, and 28 to 40 kbit/s
for fullband speech.

Opus also runs with a variable bit rate (VBR) by default (RFC 6716 §2.1.8), so the payload size
changes from packet to packet and a bandwidth figure is an average, not a constant. With DTX on, RFC
6716 §2.1.9 sends only one frame every 400 ms during silence, and the decoder fills the gaps with
comfort noise. Its algorithmic delay ranges from 5 ms to 65.2 ms depending on the mode (RFC 6716
§2), so the default setting is not the lowest-delay one.

## Packetization and real per-call bandwidth

**The problem.** Engineers who budget "64 kbit/s per G.711 call" or "8 kbit/s per G.729 call" run
out of bandwidth as soon as calls scale up. Voice packets are tiny, and every single packet carries
a full stack of network headers.

**The fix.** Pack a short slice of speech into each packet, then count every header from the
payload outward. The duration of speech in one packet is the **packetization interval (`ptime`)**
— most commonly **20 ms**, which produces 50 packets per second.

Each IPv4 voice packet carries four layers of overhead:

- **RTP header:** 12 bytes (RFC 3550 §5.1).
- **User Datagram Protocol (UDP) header:** 8 bytes (RFC 768).
- **IPv4 header:** 20 bytes (RFC 791). Together, RTP + UDP + IPv4 add **40 bytes** per packet
  (or **60 bytes** over IPv6, whose header is 40 bytes).
- **Ethernet Layer 2 overhead:** 14 bytes for the Ethernet header plus 4 bytes for the Frame Check
  Sequence (FCS), making **18 bytes** (or 22 bytes with a 4-byte Institute of Electrical and
  Electronics Engineers (IEEE) 802.1Q Virtual LAN (VLAN) tag).

```figure
type: stack
title: One 20 ms G.711 voice frame on Ethernet (218 bytes at Layer 2)
note: "Header sizes from IEEE 802.3, RFC 791 (IPv4), RFC 768 (UDP) and RFC 3550 §5.1 (RTP)."
layers:
  - {name: Ethernet, bytes: 14, note: "Dst/Src MAC + EtherType 0x0800"}
  - {name: IPv4, bytes: 20, note: "Protocol 17 (UDP), DSCP EF"}
  - {name: UDP, bytes: 8, note: "Even RTP ports, e.g. 16384 → 20000"}
  - {name: RTP, bytes: 12, note: "PT 0, seq, timestamp, SSRC", highlight: true}
  - {name: G.711 payload, bytes: 160, note: "20 ms of 8 kHz speech (50 pps)", highlight: true}
  - {name: Ethernet FCS, bytes: 4, note: "CRC-32 trailer"}
```

To calculate bandwidth in one direction, multiply the total packet size (in bits) by the packet
rate:

```text
Example — G.711 (64 kbit/s) with 20 ms packetization (50 packets/second):
  Payload         = 64,000 bit/s × 0.020 s = 1,280 bits = 160 bytes
  L3 packet (IPv4)= 160 + 12 (RTP) + 8 (UDP) + 20 (IPv4) = 200 bytes
  L3 bandwidth    = 200 bytes × 8 bits/byte × 50 pps     = 80,000 bit/s (80.0 kbit/s)
  L2 frame (Eth)  = 200 + 14 (Eth hdr) + 4 (FCS)         = 218 bytes
  L2 bandwidth    = 218 bytes × 8 bits/byte × 50 pps     = 87,200 bit/s (87.2 kbit/s)

Example — G.729 (8 kbit/s) with 20 ms packetization (50 packets/second):
  Payload         = 8,000 bit/s × 0.020 s  = 160 bits = 20 bytes
  L3 packet (IPv4)= 20 + 40 (IPv4+UDP+RTP) = 60 bytes
  L3 bandwidth    = 60 × 8 × 50            = 24,000 bit/s (24.0 kbit/s)
  L2 frame (Eth)  = 60 + 18 (Eth+FCS)      = 78 bytes
  L2 bandwidth    = 78 × 8 × 50            = 31,200 bit/s (31.2 kbit/s)
```

Notice the surprise with G.729. The codec itself only produces 8 kbit/s of speech, yet at Layer 2
over Ethernet it uses **31.2 kbit/s** in each direction. That is nearly **four times** the codec
rate, because 58 bytes of headers wrap every 20 bytes of speech. A two-way call sends that rate in
*both* directions.

| Codec | Packetization | Packets/s | Payload | L3 IPv4 packet | L3 IPv4 rate | L2 Ethernet rate (with FCS) |
|---|---|---|---|---|---|---|
| G.711 (64k) | 10 ms | 100 pps | 80 B | 120 B | 96.0 kbit/s | 110.4 kbit/s |
| G.711 (64k) | **20 ms** | **50 pps** | **160 B** | **200 B** | **80.0 kbit/s** | **87.2 kbit/s** |
| G.711 (64k) | 40 ms | 25 pps | 320 B | 360 B | 72.0 kbit/s | 75.6 kbit/s |
| G.729 (8k) | **20 ms** | **50 pps** | **20 B** | **60 B** | **24.0 kbit/s** | **31.2 kbit/s** |
| Opus (24k) | **20 ms** | **50 pps** | **60 B** | **100 B** | **40.0 kbit/s** | **47.2 kbit/s** |

Why not pack 40 ms or 60 ms of speech into every packet to cut header overhead? Because
packetization interval is a three-way trade-off:

1. **Delay:** waiting 40 ms to fill a packet adds 20 ms more one-way delay than waiting 20 ms.
2. **Loss impact:** losing one 20 ms packet drops a brief sound that **Packet Loss Concealment
   (PLC)** can usually hide. Losing one 60 ms packet wipes out an entire syllable.
3. **Overhead:** shrinking to 10 ms halves packetization delay, but it doubles the packet rate
   (100 pps) and doubles the header tax.

20 ms is the common choice, a compromise among the three. The standard backs this up. The RTP audio profile sets the default packetization interval at 20 ms,
or one codec frame if that is longer, and states the trade-off in a sentence: the interval sets the
minimum end-to-end delay, and longer packets bring less header overhead but more delay and more
noticeable loss.

It allows longer packets for non-interactive uses such as lectures, or on links with severe
bandwidth limits, and asks every receiver to accept packets holding anywhere from 0 to 200 ms of
audio, so a phone that sends 30 or 40 ms packets should still be understood ([RFC 3551
§4.2](https://www.rfc-editor.org/rfc/rfc3551.html#section-4.2)).

```show
title: "The packetization trade-off: 10 ms vs 20 ms vs 40 ms"
text: Step through how changing ptime on a G.711 call changes packet rate, bandwidth, delay and the cost of a single lost packet.
simplifies: One direction of a G.711 call over IPv4; propagation and queuing delay are omitted so packetization delay is clear.
stage:
  nodes:
    p1: {at: [40, 110], kind: phone, label: "sender"}
    net: {at: [260, 110], kind: cloud, label: "IP network"}
    p2: {at: [480, 110], kind: phone, label: "receiver"}
  links: [p1-net, net-p2]
tables:
  "G.711 packetization":
    columns: [ptime, packets/s, L3 rate, wait to fill, speech lost per drop]
    rows: []
simulate:
  - caption: "At 10 ms (100 packets a second), each packet carries only 80 B of speech. The phone waits just 10 ms to fill a packet (packetization delay), but 40 B of headers are paid 100 times a second, pushing Layer 3 bandwidth to 96.0 kbit/s."
    send:
      - path: [p1, net, p2]
        label: "10 ms (120 B)"
        color: "#1c7ed6"
        pdu: {proto: RTP G.711, ptime: 10 ms, Rate: 100 pps, Payload: 80 B, L3 size: 120 B}
        tag: [ptime, Rate, L3 size]
    tables: {"G.711 packetization": {set: [["10 ms", 100, 96.0 kbit/s, "10 ms", "10 ms"]]}}
  - caption: "At 20 ms (50 packets a second), the usual default, headers are paid half as often (80.0 kbit/s). If one packet is lost, 20 ms of speech goes with it: short enough for Packet Loss Concealment (the receiver guessing the missing sound) to hide."
    send:
      - path: [p1, net, p2]
        label: "20 ms (200 B)"
        color: "#2b8a3e"
        pdu: {proto: RTP G.711, ptime: 20 ms, Rate: 50 pps, Payload: 160 B, L3 size: 200 B}
        new: [ptime, Rate, L3 size]
        tag: [ptime, Rate, L3 size]
    tables: {"G.711 packetization": {set: [["20 ms", 50, 80.0 kbit/s, "20 ms", "20 ms (concealable)"]]}}
  - caption: "At 40 ms (25 packets a second), Layer 3 bandwidth drops to 72.0 kbit/s, but the phone now waits 40 ms to fill each packet (20 ms more delay). Suppose this one is lost on the way: it takes 40 ms of speech with it, a gap harder to hide."
    send:
      - path: [p1, net]
        label: "40 ms (360 B)"
        color: "#c92a2a"
        drop: "lost: 40 ms of speech"
        pdu: {proto: RTP G.711, ptime: 40 ms, Rate: 25 pps, Payload: 320 B, L3 size: 360 B}
        new: [ptime, Rate, L3 size]
        tag: [ptime, Rate, L3 size]
    tables: {"G.711 packetization": {set: [["40 ms", 25, 72.0 kbit/s, "40 ms", "40 ms (harder to hide)"]]}}
  - caption: "What you end with: bigger packets save header bandwidth (96 → 80 → 72 kbit/s) but add delay and lose more speech per drop. 20 ms is the usual compromise. The lab voip-rtp-quality-jitter-and-loss moves a real call from 20 ms to 40 ms packets and reads the rate change."
```

```show
title: "The same three packet sizes measured on a real call"
text: "One phone called another three times, sending G.711 at 10, 20 and then 40 ms per packet. Watch what a capture on the receiver counts."
simplifies: "8 s of one direction of each call, captured on the receiving phone. Packet sizes are IP packets (IPv4 + UDP + RTP + speech); the Ethernet header is left out. The rates are worked out from the counts."
scene:
  type: table
  from: "throwaway run: two pjsua 2.14.1 phones on pyite/voip, --ptime 10/20/40, tshark 4.2.2 on bob"
tables:
  "what the capture counts":
    columns: [ptime, packets in 8 s, IP packet, timestamp step, IP rate]
    rows: []
simulate:
  - caption: "At 10 ms: 800 packets in 7.98 s, 100 a second. Each IP packet is 120 bytes: 40 bytes of headers and 80 of speech. The RTP timestamp goes up 80 per packet, 80 samples at 8000 a second. 120 bytes × 8 × 100 a second is 96 kbit/s."
    tables: {"what the capture counts": {set: [["10 ms", "800", "120 B", "+80", "96 kbit/s"]]}}
  - caption: "At 20 ms: 400 packets, 50 a second, each 200 bytes (the same 40 bytes of headers, 160 of speech), timestamp +160. That is 80 kbit/s."
    tables: {"what the capture counts": {set: [["20 ms", "400", "200 B", "+160", "80 kbit/s"]]}}
  - caption: "At 40 ms: 200 packets, 25 a second, each 360 bytes, timestamp +320: 72 kbit/s. What you end with: the speech is the same 64 kbit/s each time; the headers are what change, 32, then 16, then 8 kbit/s, which is the trade-off in the card above, measured."
    tables: {"what the capture counts": {set: [["40 ms", "200", "360 B", "+320", "72 kbit/s"]]}}
    mark: {"what the capture counts": {"20 ms": info}}
```

### One recipe for any codec

Every row of the bandwidth table comes from the same four steps, so you can work out a codec that is
not in the table:

1. **Payload per packet** = codec bit rate × packetization interval ÷ 8. That gives bytes of speech.
2. **IP packet** = payload + 12 (RTP) + 8 (UDP) + 20 (IPv4). Use 40 instead of 20 for IPv6.
3. **Packets per second** = 1,000 ÷ packetization interval in ms.
4. **Rate** = packet bytes × 8 × packets per second. Add 18 bytes per packet first for Ethernet with
   its FCS, or 22 with an 802.1Q tag.

Try it on Opus at 16 kbit/s, inside the wideband sweet spot of RFC 7587 §3.1.1, at 20 ms. The payload
is 16,000 × 0.020 ÷ 8 = **40 bytes**. The IPv4 packet is 40 + 40 = **80 bytes**, and at 50 packets a
second that is 80 × 8 × 50 = **32.0 kbit/s** at Layer 3. On Ethernet each frame is 98 bytes, so
**39.2 kbit/s**.

Compare G.729 at 31.2 kbit/s on the same Ethernet: for 8 kbit/s more, the Opus call carries twice
the audio band (8 kHz of audio instead of narrowband's 4 kHz, RFC 6716 Table 1).

The recipe gives the rate while someone is talking, in one direction. Opus with VBR or DTX, and a
phone that sends RFC 3389 comfort-noise frames in pauses, send less in silence, but plan for the
talking rate: both people can talk at once.

<details class="deeper"><summary>Going deeper: IPv6, VLAN tags, Virtual Private Network (VPN) tunnels and Layer 1 overhead</summary>

Every extra header adds `bytes × 8 × pps` to the bit rate. At 50 packets/s (20 ms):

- **IPv6** replaces the 20-byte IPv4 header with a 40-byte IPv6 header: +20 bytes = **+8.0 kbit/s**
  (G.711 L3 rises from 80.0 to 88.0 kbit/s).
- **IEEE 802.1Q VLAN tag** adds 4 bytes at Layer 2: **+1.6 kbit/s** (G.711 Ethernet rises from
  87.2 to 88.8 kbit/s).
- **IPsec tunnel mode** adds an outer IPv4 header, an Encapsulating Security Payload (ESP) header,
  an Initialization Vector (IV), padding, and an Integrity Check Value (ICV). That typically adds
  50–60 bytes per packet, or **+20 to +24 kbit/s** per call direction.
- **Ethernet Layer 1 wire time** also includes an 8-byte preamble/Start Frame Delimiter and a
  12-byte Interframe Gap (+20 bytes = +8.0 kbit/s on the wire). That matters when calculating
  exact link load on busy trunks.

</details>

```quiz
question: "A branch office has 10 concurrent bidirectional G.729 calls (20 ms packetization) over an IPv4 Ethernet WAN handoff. Roughly how much Layer 2 bandwidth (including Ethernet header and FCS) do they use in each direction?"
choices:
  - text: "About 80 kbit/s (10 × 8 kbit/s)"
    why: "8 kbit/s counts only the compressed G.729 payload and ignores the 58 bytes of Ethernet, IPv4, UDP and RTP headers on every 20-byte packet."
  - text: "About 312 kbit/s (10 × 31.2 kbit/s)"
    correct: true
    why: "Each 20 ms G.729 frame is 20 B payload + 40 B IPv4/UDP/RTP + 18 B Ethernet/FCS = 78 bytes at 50 pps = 31.2 kbit/s per call, or 312 kbit/s for 10 calls in each direction."
  - text: "About 872 kbit/s (10 × 87.2 kbit/s)"
    why: "87.2 kbit/s per call is the Layer 2 rate for G.711 (160 B payload), not G.729 (20 B payload)."
```

```quiz
question: "In a capture of an Opus call, the RTP timestamp goes up by 960 from one packet to the next, and the SDP says a=rtpmap:111 opus/48000/2. The call is narrowband speech. What is the packetization interval?"
choices:
  - text: "120 ms, because narrowband audio is sampled at 8,000 per second"
    why: "That would be true for G.711, but RFC 7587 §4.1 says the Opus RTP clock runs at 48,000 per second in every mode, whatever band is coded."
  - text: "20 ms, because the Opus RTP clock is always 48 kHz and 960 ÷ 48,000 = 0.020 s"
    correct: true
    why: "RFC 7587 §4.1 fixes the Opus RTP clock at 48 kHz, and its Table 2 lists a timestamp increment of 960 for a 20 ms frame."
  - text: "It cannot be known, because Opus timestamps are random"
    why: "RTP timestamps advance with the media clock (RFC 3550 §5.1); for Opus that clock is 48 kHz (RFC 7587 §4.1)."
```

## Latency: the one-way delay budget

**The problem.** When you load a web page, an extra 200 ms of delay barely shows. On a live phone
call, **one-way delay** (latency — the time from your microphone to the other person's earpiece)
breaks the rhythm of conversation. You finish a sentence, hear silence, start speaking again, and
collide with the other person's delayed reply.

**The fix.** **ITU-T G.114** sets classic planning bounds for **one-way** mouth-to-ear delay.
(These three bands come from its 1996 edition; the current edition keeps 400 ms as the planning
limit and shows most users are satisfied below about 150 ms.)

- **0 to 150 ms:** acceptable for most user applications; conversation feels immediate.
- **150 to 400 ms:** acceptable if operators accept the impact (noticeable hesitation on
  interactive speech, as on some satellite or intercontinental paths).
- **Above 400 ms:** unacceptable for general network planning.

Every step along the path spends part of that 150 ms budget:

| Delay component | Typical value (20 ms G.711) | What drives it |
|---|---|---|
| Codec algorithmic + look-ahead | ~0.1 ms (G.711), 15 ms (G.729) | Codec design |
| Packetization | 20 ms | Time to collect one packet of speech (`ptime`) |
| Serialization | < 0.1 ms (100M/1G), 1.6 ms (1 Mbit/s) | Packet size divided by link speed |
| Propagation | ~5 ms per 1,000 km in fiber | Speed of light in glass (~200,000 km/s) |
| Router queuing | 0–50+ ms | Congestion on shared links without Quality of Service (QoS) |
| Jitter buffer playout | 20–60 ms | Cushion held at receiver to absorb jitter |

Add up a healthy transcontinental call across 4,000 km of fiber (20 ms propagation): 20 ms
packetization + 20 ms propagation + 5 ms queuing + 40 ms jitter buffer = **85 ms** one-way. That
sits comfortably inside 150 ms. Now let a congested router queue hold 90 ms of file-transfer
packets instead of 5 ms (bufferbloat). Total one-way delay jumps to **170 ms**, pushing the call
into talk-over territory.

```show
title: Spending the 150 ms one-way delay budget
text: Watch a single voice packet accumulate delay at each stage — first on a healthy path, then when a congested WAN queue adds 90 ms.
simplifies: One direction of a G.711 20 ms call; serialization and codec processing are rounded to 0 ms on gigabit links.
stage:
  nodes:
    p1: {at: [40, 110], kind: phone, label: "alice"}
    r1: {at: [220, 110], label: "edge router"}
    r2: {at: [400, 110], label: "remote router"}
    p2: {at: [580, 110], kind: phone, label: "bob"}
  links:
    - {p1-r1: "LAN"}
    - {r1-r2: "4000 km WAN"}
    - {r2-p2: "LAN"}
tables:
  "One-way delay budget (target ≤ 150 ms)":
    columns: [stage, healthy, congested]
    rows: []
simulate:
  - caption: "alice's phone records 20 ms of speech before sending packet #1. Already 20 ms of the 150 ms budget is spent before the packet leaves the phone."
    send:
      - path: [p1, r1]
        label: "RTP #1 (20 ms)"
        color: "#2b8a3e"
        pdu: {proto: Delay budget, Stage: Packetization, Added: "+20 ms", Running total: 20 ms}
        tag: [Stage, Added, Running total]
    tables: {"One-way delay budget (target ≤ 150 ms)": {set: [[Packetization, 20 ms, 20 ms]]}}
  - caption: "Healthy path: r1 forwards the packet immediately (5 ms queuing) across 4,000 km of fiber (20 ms propagation). Running total at r2 is 45 ms. (The congested column stays empty until the last step.)"
    send:
      - path: [r1, r2]
        label: "RTP #1 (45 ms)"
        color: "#2b8a3e"
        pdu: {proto: Delay budget, Stage: "WAN + queue", Added: "+25 ms", Running total: 45 ms}
        new: [Stage, Added, Running total]
        tag: [Stage, Added, Running total]
    tables: {"One-way delay budget (target ≤ 150 ms)": {set: [["Queue + WAN", 25 ms, "—"]]}}
  - caption: "bob's phone holds the packet for 40 ms in its jitter buffer before playout. Total one-way delay is 85 ms — well inside ITU-T G.114's 150 ms bound."
    send:
      - path: [r2, p2]
        label: "playout (85 ms)"
        color: "#2b8a3e"
        pdu: {proto: Delay budget, Stage: Jitter buffer, Added: "+40 ms", Running total: 85 ms}
        new: [Stage, Added, Running total]
        tag: [Stage, Added, Running total]
    ports: {p2:r2: {text: "85 ms · good", tone: ok}}
    tables: {"One-way delay budget (target ≤ 150 ms)": {set: [["Jitter buffer", 40 ms, 40 ms], [Total, "85 ms (ok)", "—"]]}}
  - caption: "Now a large backup fills r1's WAN queue, adding 90 ms of queuing delay (110 ms across the WAN). Total one-way delay jumps to 170 ms, past the 150 ms band, so alice and bob start talking over each other. Only the queue changed: that is the delay QoS removes by letting voice skip the queue (the voice-quality-and-QoS lesson)."
    ports: {r1:r2: {text: "queue 90 ms", tone: bad}, p2:r2: {text: "170 ms · slow", tone: warn}}
    send:
      - path: [r1, r2, p2]
        label: "RTP #2 (170 ms)"
        color: "#c92a2a"
        pdu: {proto: Delay budget, Stage: Congested WAN, Added: "+110 ms", Running total: 170 ms}
        new: [Stage, Added, Running total]
        tag: [Stage, Added, Running total]
    tables: {"One-way delay budget (target ≤ 150 ms)": {set: [["Queue + WAN", 25 ms, 110 ms], [Total, "85 ms (ok)", "170 ms (>150)"]]}}
```

## Jitter and the jitter buffer

**The problem.** Alice's phone sends packets like a metronome: one every 20 ms (at 0 ms, 20 ms,
40 ms, 60 ms). Along the path, router queues swell and shrink as bursty web and video traffic
shares the same links. Packet #2 might arrive 15 ms after packet #1, while packet #3 arrives
45 ms later. That uneven spacing between arriving packets is **jitter**. A speaker cannot speed up
or slow down speech to match irregular arrivals. If a packet is missing when its 20 ms playout
slot arrives, the audio breaks.

**The fix.** The receiver puts a **jitter buffer**—a small holding queue—in front of the decoder.
Instead of playing packet #1 the instant it arrives, the phone holds it for a short cushion (say
40 ms) before starting playout. Now, if packet #3 is delayed by 25 ms in a router queue, it still
lands inside the cushion and plays right on time.

```show
title: Jitter buffer absorbing delay variation — and overflowing when jitter spikes
text: "Follow four RTP packets sent 20 ms apart. The receiver uses a 40 ms fixed jitter buffer: packet #3 arrives late but on time for playout; packet #4 arrives too late and is discarded."
simplifies: Fixed 40 ms jitter buffer; timestamps advance by 160 samples per 20 ms packet (8 kHz G.711).
stage:
  nodes:
    p1: {at: [40, 110], kind: phone, label: "sender (20 ms clock)"}
    r1: {at: [260, 110], label: "variable queue"}
    p2: {at: [480, 110], kind: phone, label: "receiver (40 ms JB)"}
  links: [p1-r1, r1-p2]
tables:
  "Receiver jitter buffer (40 ms target)":
    columns: [seq, sent, arrived, outcome]
    rows: []
simulate:
  - caption: "Packet #1 leaves at t=0 ms and arrives at t=20 ms (20 ms transit). The receiver holds it for 40 ms and schedules playout for t=60 ms."
    send:
      - path: [p1, r1, p2]
        label: "seq 1 (t=20)"
        color: "#2b8a3e"
        pdu: {proto: RTP, Seq: 1, Timestamp: 160, Transit: 20 ms, Playout: "t=60 ms"}
        tag: [Seq, Transit, Playout]
    ports: {p2:r1: {text: "JB: 1 pkt", tone: ok}}
    tables: {"Receiver jitter buffer (40 ms target)": {set: [[1, "0 ms", "20 ms", "buffered → play t=60"]]}}
  - caption: "Packet #2 leaves at t=20 ms and arrives cleanly at t=40 ms. It queues behind #1 and plays at t=80 ms."
    send:
      - path: [p1, r1, p2]
        label: "seq 2 (t=40)"
        color: "#2b8a3e"
        pdu: {proto: RTP, Seq: 2, Timestamp: 320, Transit: 20 ms, Playout: "t=80 ms"}
        new: [Seq, Timestamp, Playout]
        tag: [Seq, Transit, Playout]
    ports: {p2:r1: {text: "JB: 2 pkts", tone: ok}}
    tables: {"Receiver jitter buffer (40 ms target)": {set: [[2, "20 ms", "40 ms", "buffered → play t=80"]]}}
  - caption: "A burst hits r1. Packet #3 (sent at t=40 ms) suffers +30 ms of extra queuing delay and arrives at t=90 ms. Because its playout slot is t=100 ms, the 40 ms buffer absorbs the spike with 10 ms to spare."
    ports: {r1:p2: {text: "burst +30 ms", tone: warn}}
    send:
      - path: [p1, r1, p2]
        label: "seq 3 (t=90)"
        color: "#e8590c"
        pdu: {proto: RTP, Seq: 3, Timestamp: 480, Transit: 50 ms, Playout: "t=100 ms"}
        new: [Seq, Transit, Playout]
        tag: [Seq, Transit, Playout]
    tables: {"Receiver jitter buffer (40 ms target)": {set: [[3, "40 ms", "90 ms", "late but OK → play t=100"]]}}
  - caption: "A bigger spike adds +55 ms to packet #4 (sent at t=60 ms, due to play at t=120 ms). It arrives at t=135 ms, 15 ms after its playout slot already passed, so the receiver throws it away (a late discard). No router lost it, yet the listener hears a gap: too much jitter becomes packet loss."
    ports: {r1:p2: {text: "spike +55 ms", tone: bad}, p2:r1: {text: "late discard!", tone: bad}}
    send:
      - path: [p1, r1, p2]
        label: "seq 4 (t=135)"
        color: "#c92a2a"
        drop: "past playout (t=120)"
        pdu: {proto: RTP, Seq: 4, Timestamp: 640, Transit: 75 ms, Playout: "missed t=120"}
        new: [Seq, Transit, Playout]
        tag: [Seq, Transit, Playout]
    tables: {"Receiver jitter buffer (40 ms target)": {set: [[4, "60 ms", "135 ms", "dropped (late)"]]}}
```

```show
title: "Jitter on a real call: eight packets and a 40 ms buffer"
text: "Alice's packets leave every 20 ms; netem on her side adds 30 ms ± 25 ms of delay. Watch when eight of them reach Bob, and which ones a 40 ms buffer would still play."
simplifies: "Extra delay is each packet's arrival time minus its send time (from its RTP timestamp), counted from the call's least-delayed packet. The 40 ms buffer is the example above, worked out on the capture; pjsua's own buffer adapts, and its numbers are not shown. Send times are ms after packet 25053."
scene:
  type: lanes
  lanes: [{sent: sent by alice}, {arrive: extra delay}, {play: 40 ms buffer}]
  slots: [{p54: "#25054"}, {p55: "#25055"}, {p56: "#25056"}, {p57: "#25057"}, {p58: "#25058"}, {p59: "#25059"}, {p60: "#25060"}, {p61: "#25061"}]
  from: "throwaway run: two pjsua 2.14.1 phones on pyite/voip, netem delay 30ms 25ms, tshark 4.2.2 on bob"
simulate:
  - caption: "Alice's phone sends like a metronome: packets 25054 to 25061 leave 20 ms apart, as their RTP timestamps say (160 samples each)."
    mark: {sent.p54: {text: 20 ms, tone: muted}, sent.p55: {text: 40 ms, tone: muted}, sent.p56: {text: 60 ms, tone: muted}, sent.p57: {text: 80 ms, tone: muted}, sent.p58: {text: 100 ms, tone: muted}, sent.p59: {text: 120 ms, tone: muted}, sent.p60: {text: 140 ms, tone: muted}, sent.p61: {text: 160 ms, tone: muted}}
  - caption: "On the way each one gets a different extra delay, from 5.0 ms to 46.1 ms. That spread is jitter."
    mark: {arrive.p54: {text: +45.1 ms, tone: warn}, arrive.p55: {text: +12.1 ms, tone: ok}, arrive.p56: {text: +5.1 ms, tone: ok}, arrive.p57: {text: +25.3 ms, tone: ok}, arrive.p58: {text: +46.1 ms, tone: warn}, arrive.p59: {text: +15.3 ms, tone: ok}, arrive.p60: {text: +5.0 ms, tone: ok}, arrive.p61: {text: +41.6 ms, tone: warn}}
  - caption: "So they arrive out of order: 25055 reached Bob 13 ms before 25054, and 25059 and 25060 both before 25058. The sequence numbers let Bob's phone put them back in order."
    pins: {now: p55}
  - caption: "A fixed 40 ms buffer plays each packet 40 ms after its least-delayed time. Five of these eight arrive in time. 25054, 25058 and 25061 came more than 40 ms late and would be thrown away."
    mark: {play.p54: {text: too late, tone: bad}, play.p55: {text: plays, tone: ok}, play.p56: {text: plays, tone: ok}, play.p57: {text: plays, tone: ok}, play.p58: {text: too late, tone: bad}, play.p59: {text: plays, tone: ok}, play.p60: {text: plays, tone: ok}, play.p61: {text: too late, tone: bad}}
  - caption: "Over the whole call, 176 of 848 packets came more than 40 ms late, and the worst was 52.6 ms. What you end with: a buffer has to be deeper than the jitter, or packets arrive and are still lost. That is why phones grow their buffer when jitter rises, and pay for it in delay."
    pins: {now: p61}
```

Notice the key lesson from step 4: **excessive jitter turns into packet loss**. No router dropped
packet #4, yet the listener still hears a gap because it arrived after its playout deadline.

Phones build jitter buffers in two ways:

- **Fixed jitter buffer:** holds a constant cushion (for example 40 ms). It is simple and
  predictable, but it adds unnecessary delay when the network is calm and drops packets when jitter
  spikes past 40 ms.
- **Adaptive jitter buffer:** tracks recent jitter and grows the buffer during spikes, then shrinks
  it in the silences between bursts of speech (talkspurts) so the listener does not hear pitch
  glitches. Most modern softphones and WebRTC engines use adaptive buffers.

```quiz
question: "A call has 0% network packet loss, yet the receiver's statistics show 4% discarded voice packets and users report choppy speech. What is the most likely cause?"
choices:
  - text: "The sender's codec bit rate is higher than the link speed"
    why: "If the link were saturated, routers would drop packets in the network rather than delivering them with 0% network loss."
  - text: "Jitter spikes are pushing packets past the receiver's jitter buffer playout deadline"
    correct: true
    why: "A packet that arrives after its scheduled playout time is useless to the decoder and is discarded by the jitter buffer — turning jitter into effective packet loss."
  - text: "TCP retransmissions are arriving out of order"
    why: "VoIP media runs over UDP/RTP, not TCP; voice packets are never retransmitted by the transport layer."
```

## Packet loss, concealment and why voice does not use TCP

**The problem.** When a web browser misses a Transmission Control Protocol (TCP) segment, TCP
pauses and asks for a resend. Why doesn't VoIP do the same?

**The fix.** Check the timing. On a path with a 100 ms round-trip time (RTT), noticing a missing
20 ms voice packet, asking for a resend, and receiving the copy takes well over 100 ms. By then,
the jitter buffer has already moved five packets past that moment. Waiting would freeze the whole
conversation (head-of-line blocking). So VoIP carries media over **UDP** and accepts that lost
packets stay lost.

Instead of resending, receivers mask isolated drops in two ways:

- **Packet Loss Concealment (PLC):** when one 20 ms packet vanishes, the decoder estimates the
  missing waveform from the previous packet (as in ITU-T G.711 Appendix I) and blends smoothly into
  the next packet. A single 20 ms drop (around 1% random loss) is often barely noticeable.
- **In-band Forward Error Correction (FEC):** modern codecs like **Opus** (RFC 6716 §2.1.7) can
  tuck a low-bit-rate backup copy of frame $N$ inside packet $N+1$. If packet $N$ is lost, the
  receiver recovers the speech from packet $N+1$, at the cost of one extra frame (20 ms) of delay.

Both methods break down under **burst loss**—three or more consecutive packets dropped by a full
tail-drop queue or a Wi-Fi roam. With no neighboring audio left to bridge the gap, the listener
hears harsh dropouts or metallic garble.

```show
title: Isolated drop (concealed) vs burst loss (audible gap)
text: Compare how the receiver handles a single missing packet (PLC or Opus FEC) versus three consecutive packets lost in a queue drop.
simplifies: G.711 with PLC for single drops; Opus in-band FEC is only named in step 2. Real PLC quality depends on the codec and on what the speech was doing.
stage:
  nodes:
    p1: {at: [40, 110], kind: phone, label: "sender"}
    r1: {at: [260, 110], label: "router (queue)"}
    p2: {at: [480, 110], kind: phone, label: "receiver (PLC)"}
  links: [p1-r1, r1-p2]
tables:
  "Listener audio":
    columns: [packets, network, heard by listener]
    rows: []
simulate:
  - caption: "Packet #10 arrives normally, then packet #11 is dropped on the way. One 20 ms slice of speech is missing, and nobody will resend it (voice runs over UDP)."
    send:
      - path: [p1, r1, p2]
        label: "seq 10"
        color: "#2b8a3e"
        pdu: {proto: RTP, Seq: 10, Duration: 20 ms}
      - path: [p1, r1]
        label: "seq 11"
        color: "#c92a2a"
        drop: "link error"
        at: 0.4
        pdu: {proto: RTP, Seq: 11, Duration: 20 ms}
    tables: {"Listener audio": {set: [["seq 11", "1 pkt lost (20 ms)", "awaiting #12"]]}}
  - caption: "Packet #12 arrives on time. PLC synthesizes a smooth 20 ms bridge between #10 and #12 (or Opus recovers #11 from FEC inside #12). The listener barely notices."
    send:
      - path: [p1, r1, p2]
        label: "seq 12"
        color: "#2b8a3e"
        pdu: {proto: RTP, Seq: 12, Duration: 20 ms, Recovery: "PLC / Opus FEC"}
        new: [Recovery]
        tag: [Seq, Recovery]
    ports: {p2:r1: {text: "PLC masked", tone: ok}}
    tables: {"Listener audio": {set: [["seq 11", "1 pkt lost (20 ms)", "smooth (concealed)"]]}}
  - caption: "Later a full queue drops packets #20, #21 and #22 in a row (60 ms of speech). With no neighboring audio left to bridge that long a gap, concealment can't hide it: the listener hears a dropout or garble. Bursts, not the average loss rate, are what callers notice."
    send:
      - path: [p1, r1]
        label: "seq 20–22"
        color: "#c92a2a"
        drop: "3 pkts lost (60 ms)"
        pdu: {proto: RTP, Seq: "20, 21, 22", Duration: "60 ms burst"}
        tag: [Seq, Duration]
    ports: {p2:r1: {text: "60 ms dropout", tone: bad}}
    tables: {"Listener audio": {set: [["seq 20–22", "3 pkts lost (60 ms)", "audible gap / garble"]]}}
```

## Measuring quality: MOS and the E-model

**The problem.** Engineers measure milliseconds and percentages, while callers simply say "the line
sounds terrible". How do you turn delay, jitter, loss, and codec choice into one number that
predicts how happy callers will be?

**The fix.** Two standards bridge network metrics and human perception:

1. **Mean Opinion Score (MOS, ITU-T P.800):** a panel of human listeners rates speech on a 1-to-5
   Absolute Category Rating scale: **5** Excellent, **4** Good, **3** Fair, **2** Poor, **1** Bad.
   Even a spotless narrowband G.711 call tops out around **MOS 4.4** because narrowband cuts off
   frequencies above 3.4 kHz. The E-model below puts clean G.729 at about **R 82, MOS 4.1**.
2. **The E-model (ITU-T G.107):** you cannot put human listeners on every router, so the E-model
   estimates quality mathematically. It produces a **transmission rating factor `R`** from 0 to 100
   for narrowband speech:

```text
R = R0 - Is - Id - Ie-eff + A
```

- **`R0`** (94.77 with G.107's default values): the baseline signal-to-noise ratio. With every
  input at its default, `R` starts at **93.2** for narrowband.
- **`Is`**: impairments that happen alongside speech, such as quantization noise and sidetone (the
  faint echo of your own voice fed back into your earpiece).
- **`Id`**: impairment from **one-way delay**. It stays near zero up to about 100 ms, then climbs
  steeply.
- **`Ie-eff`**: **effective equipment impairment**. It combines the codec's baseline loss of
  fidelity (`Ie` is 0 for G.711 and 10 to 11 for G.729 per ITU-T G.113 Appendix I) with **packet
  loss**, where each percent of loss subtracts sharply.
- **`A`**: **advantage factor** (0 for wired phones, up to 10–20 when users accept lower quality
  in return for mobility or remote access).

| R-factor (ITU-T G.107) | Approximate MOS | User satisfaction (ITU-T G.109) |
|---|---|---|
| 90–100 | 4.3–4.5 | Very satisfied |
| 80–89 | 4.0–4.3 | Satisfied |
| 70–79 | 3.6–4.0 | Some users dissatisfied |
| 60–69 | 3.1–3.6 | Many users dissatisfied |
| 50–59 | 2.6–3.1 | Nearly all users dissatisfied |
| < 50 | < 2.6 | Not recommended |

```show
title: How the E-model reacts to codec, delay and loss
text: Watch the narrowband R-factor and estimated MOS drop as impairments stack up on a call.
simplifies: G.107's default inputs (R starts at 93.2, A = 0). Real R also depends on echo control and on how bursty the loss is, so step 3 shows the direction, not a value.
stage:
  nodes:
    p1: {at: [40, 110], kind: phone, label: "caller"}
    net: {at: [260, 110], kind: cloud, label: "network path"}
    p2: {at: [480, 110], kind: phone, label: "callee"}
  links: [p1-net, net-p2]
tables:
  "E-model estimate":
    columns: [scenario, R-factor, est. MOS, G.109 verdict]
    rows: []
simulate:
  - caption: "Baseline: G.711 on a clean LAN, delay well under 100 ms, no loss. The codec impairment (Ie) is 0 and the delay impairment (Id) is near zero, so R stays at about 93: MOS about 4.4, very satisfied. Narrowband audio is why it is not 5."
    send:
      - path: [p1, net, p2]
        label: "G.711 · short · 0%"
        color: "#2b8a3e"
        pdu: {proto: E-model, Codec: "G.711 (Ie 0)", Delay: "< 100 ms", Loss: "0%", R: "~93"}
        tag: [Codec, Delay, R]
    ports: {p2:net: {text: "MOS ~4.4", tone: ok}}
    tables: {"E-model estimate": {set: [["G.711 clean", "~93", "~4.4", "very satisfied"]]}}
  - caption: "Switch to G.729 on the same clean path. G.729 squeezes speech harder, so its codec impairment is about 10 to 11 and R drops to about 82 (MOS about 4.1): still in the satisfied band."
    send:
      - path: [p1, net, p2]
        label: "G.729 · short · 0%"
        color: "#1c7ed6"
        pdu: {proto: E-model, Codec: "G.729 (Ie ~11)", Delay: "< 100 ms", Loss: "0%", R: "~82"}
        new: [Codec, R]
        tag: [Codec, Delay, R]
    ports: {p2:net: {text: "MOS ~4.1", tone: ok}}
    tables: {"E-model estimate": {set: [["G.729 clean", "~82", "~4.1", "satisfied"]]}}
  - caption: "Now the path gets long (well past 100 ms one way) and loses a few percent of packets. Id climbs once delay passes about 100 ms, and every percent of loss adds to Ie-eff, so R falls below 82 into a lower band. How far depends on the exact delay, loss pattern and echo control."
    send:
      - path: [p1, net, p2]
        label: "G.729 · long · loss"
        color: "#c92a2a"
        pdu: {proto: E-model, Codec: "G.729 (Ie ~11)", Delay: "> 100 ms", Loss: "a few %", R: "< 82"}
        new: [Delay, Loss, R]
        tag: [Delay, Loss, R]
    ports: {p2:net: {text: "MOS lower", tone: bad}}
    tables: {"E-model estimate": {set: [["G.729 long + loss", "< 82", "< 4.1", "fewer satisfied"]]}}
  - caption: "What you end with: R adds up the damage from codec, delay and loss into one number, and the table above turns it into a MOS and a satisfaction band. Codec choice sets the ceiling; delay and loss on the network pull the call down from there."
```

```show
title: When a WAN link runs out of room for voice
text: One G.711 call fits easily on a 2 Mbit/s branch line, until a backup upload fills the same line and its queue.
simplifies: One direction on the branch line, Layer 2 rate at 20 ms packets. The queue is r1's single first-in, first-out (FIFO) queue of up to 100 packets, as in the QoS lab; no priority queue yet.
stage:
  nodes:
    p1: {at: [40, 50], kind: phone, label: "office phone"}
    pc1: {at: [40, 190], kind: host, label: "backup PC"}
    r1: {at: [260, 120], label: "branch router"}
    r2: {at: [480, 120], label: "HQ router"}
  links:
    - p1-r1
    - pc1-r1
    - {r1-r2: "2 Mbit/s"}
tables:
  "r1 → r2 line (2 Mbit/s)":
    columns: [traffic, rate on the line, what a voice packet meets]
    rows: []
simulate:
  - caption: "One G.711 call needs 87.2 kbit/s at Layer 2 (from the bandwidth table above): a small slice of the 2 Mbit/s line. Each voice packet finds the queue empty and leaves at once."
    send:
      - path: [p1, r1, r2]
        label: "G.711 · 87.2 kbit/s"
        color: "#2b8a3e"
    ports: {r1:r2: {text: "queue empty", tone: ok}}
    tables: {"r1 → r2 line (2 Mbit/s)": {set: [["1× G.711 call", "87.2 kbit/s", "empty queue, no wait"]]}}
  - caption: "The backup PC starts an upload. Its TCP keeps sending faster until packets are lost, so r1's queue for the line fills up: about 100 packets, roughly 0.6 s of sending at 2 Mbit/s."
    send:
      - path: [pc1, r1]
        label: "bulk upload (TCP)"
        color: "#e8590c"
    ports: {r1:r2: {text: "queue full", tone: bad}}
    tables: {"r1 → r2 line (2 Mbit/s)": {set: [["bulk upload", "the rest of the line", "(not voice)"]]}}
  - caption: "The next voice packet joins the back of that queue. It waits behind the upload, far past the 150 ms one-way budget, and when the queue is completely full it is simply dropped (tail drop)."
    send:
      - path: [p1, r1]
        label: "G.711 voice"
        color: "#c92a2a"
        drop: "queue full"
    tables: {"r1 → r2 line (2 Mbit/s)": {set: [["1× G.711 call", "87.2 kbit/s", "long wait or drop"]]}}
  - caption: "What you end with: the line had plenty of bandwidth for the call; what broke it was sharing one queue with bulk data. The fix is a priority lane for voice, in the voice-quality-and-QoS lesson and the lab voip-qos-priority-queue, which runs this exact upload."
```

```quiz
question: "Why does a phone using G.711 over a spotless LAN with 0% loss and 20 ms delay still score around MOS 4.4 rather than 5.0?"
choices:
  - text: "Because RTP over UDP has no checksum"
    why: "UDP over IPv4/IPv6 does carry a checksum, and zero packets were corrupted or lost."
  - text: "Because G.711 is a narrowband (8 kHz) codec that cuts off speech frequencies above 3.4 kHz"
    correct: true
    why: "Narrowband telephony discards high-frequency sibilants and harmonics, so even an unimpaired G.711 call caps near R ≈ 93 (MOS ~4.4). Wideband codecs like Opus can sound noticeably fuller."
  - text: "Because ITU-T P.800 only goes from 1 to 4.5"
    why: "The P.800 Absolute Category Rating scale runs from 1 (Bad) to 5 (Excellent)."
```

```quiz
question: "A company switches its WAN calls from 20 ms packetization to 40 ms packetization to save bandwidth. Which two trade-offs should the engineer expect?"
choices:
  - text: "Lower bandwidth per call, but +20 ms extra one-way delay and twice as much speech lost per dropped packet"
    correct: true
    why: "Halving the packet rate from 50 pps to 25 pps cuts header overhead in half, but the phone must wait 40 ms to fill each packet and every drop now erases 40 ms of audio."
  - text: "Higher bandwidth per call, because each packet is twice as large"
    why: "Payload bytes per second stay identical; sending half as many packets cuts the total header bytes per second, so bandwidth decreases."
  - text: "Zero effect on delay, because the codec bit rate did not change"
    why: "Packetization delay equals the packetization interval, so doubling ptime from 20 ms to 40 ms directly adds 20 ms of one-way delay."
```

*In the labs:* `voip-sip-registration-and-first-call` captures a first call and the RTP it carries;
`voip-rtp-quality-jitter-and-loss` reads the RTP Control Protocol (RTCP) quality reports both ends
send each other, adds loss and then jitter, and changes how much sound goes in each packet;
`voip-qos-priority-queue` fills a slow WAN with an upload until the call breaks up, then gives the
voice a priority lane.

## Summary

- A phone samples the voice, turns each sample into a number, compresses the numbers with a codec
  and puts a short slice of speech in each packet.
- G.711 costs 64 kbit/s and adds almost no delay. G.729 cuts that to 8 kbit/s and adds 15 ms. Opus
  adjusts its bit rate and audio band to the link.
- Budget a call by its packet, not its codec rate: every packet also carries 40 bytes of IPv4, UDP
  and RTP headers, plus 18 bytes on Ethernet.
- Packets of 20 ms are the usual compromise. Larger ones save headers, but they add delay and lose
  more speech per drop.
- One-way delay up to 150 ms is acceptable for most users, and above 400 ms is unacceptable for
  planning. Packetization, distance, queues and the jitter buffer all spend from that budget.
- A jitter buffer trades delay for smooth playout. A packet that arrives after its playout time is
  thrown away, so too much jitter becomes loss.
- A lost voice packet isn't sent again, because the copy would come too late. Concealment and
  forward error correction hide single losses, but not bursts.
- The E-model adds up the damage from codec, delay and loss into one R value, which maps to a MOS.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Codec | the algorithm that compresses speech at the sender and rebuilds it at the receiver | From sound wave to bits |
| Algorithmic delay | the time an encoder must wait to collect a full frame, and sometimes part of the next one | From sound wave to bits |
| Packetization interval (ptime) | how much speech goes in one packet, usually 20 ms | Packetization and real per-call bandwidth |
| Latency (one-way delay) | the time from the speaker's microphone to the listener's earpiece | Latency: the one-way delay budget |
| Jitter | uneven spacing between packets that were sent evenly | Jitter and the jitter buffer |
| Jitter buffer | a small holding queue in front of the decoder that absorbs jitter | Jitter and the jitter buffer |
| Packet loss concealment (PLC) | estimating the sound of a missing packet from the audio before it | Packet loss, concealment and why voice does not use TCP |
| Forward error correction (FEC) | a low-rate copy of one frame carried in the next packet | Packet loss, concealment and why voice does not use TCP |
| MOS | Mean Opinion Score, a listening-panel rating from 1 (bad) to 5 (excellent) | Measuring quality: MOS and the E-model |
| R-factor | the E-model's quality estimate, from 0 to 100 for narrowband speech | Measuring quality: MOS and the E-model |

## Check your understanding

1. Why does G.729 consume nearly four times its 8 kbit/s codec rate on an Ethernet LAN at 20 ms
   packetization?

   <details class="deeper"><summary>Answer</summary>

   At 20 ms packetization (50 packets/s), each G.729 packet carries only 20 bytes of voice payload,
   wrapped in 12 bytes RTP + 8 bytes UDP + 20 bytes IPv4 + 14 bytes Ethernet header + 4 bytes FCS
   = 58 bytes of headers (78 bytes total, or 31.2 kbit/s).

   </details>

2. Why do VoIP phones send media over UDP instead of TCP?

   <details class="deeper"><summary>Answer</summary>

   Voice is real-time: by the time TCP detects a missing packet and retransmits it across a round
   trip, its playout time has already passed, and TCP's in-order delivery would stall every
   subsequent packet behind it.

   </details>

3. How can a network with 0% packet loss still cause audio dropouts at the receiver?

   <details class="deeper"><summary>Answer</summary>

   Large jitter spikes delay packets past their scheduled playout deadline in the receiver's jitter
   buffer, forcing the receiver to discard them as late arrivals.

   </details>

4. What does ITU-T G.114 say about a call whose one-way mouth-to-ear delay is 220 ms?

   <details class="deeper"><summary>Answer</summary>

   It sits in the 150–400 ms band: usable if operators accept the impact, but past the 150 ms
   threshold where interactive conversation feels effortless, so speakers begin talking over each
   other.

   </details>

## Where you'll see this

- `voip-reading-sdp-and-rtp`: how endpoints negotiate G.711, G.729 or Opus in Session Description Protocol (SDP) and how RTP
  sequence numbers and timestamps drive the jitter buffer.
- `voip-reading-voice-quality-and-qos`: how Differentiated Services Code Point (DSCP) Expedited Forwarding (EF) and priority queuing
  protect that 150 ms delay budget on shared links (linking back to `labs/qos`).
- `voip-reading-troubleshooting-voip`: diagnosing choppy audio, jitter spikes and codec mismatches
  in Wireshark's VoIP analysis.

## Reference

- [ITU-T G.711](https://www.itu.int/rec/T-REC-G.711): Pulse code modulation (PCM) of voice frequencies (8 kHz, 64 kbit/s μ-law and A-law; Appendix I packet loss concealment)
- [ITU-T G.729](https://www.itu.int/rec/T-REC-G.729): Coding of speech at 8 kbit/s using CS-ACELP (10 ms frame, 5 ms look-ahead)
- [RFC 6716](https://www.rfc-editor.org/rfc/rfc6716.html): Definition of the Opus Audio Codec (authors JM. Valin, K. Vos and T. Terriberry, September 2012; §1 why two layers (linear prediction versus transform) and why the decoder source code is normative; §2 SILK-based layer modified and not compatible with Skype's SILK, CELT layer not used for speech at wideband or below, bit rates 6–510 kbit/s, algorithmic delay 5–65.2 ms, Table 1 audio bandwidths; §2.1.7 in-band FEC; §2.1.8 VBR default; §2.1.9 DTX one frame per 400 ms; 2.5–60 ms frames)
- [RFC 7587](https://www.rfc-editor.org/rfc/rfc7587.html): RTP Payload Format for the Opus Speech and Audio Codec (§3.1.1 bit-rate sweet spots, §4.1 48 kHz RTP clock for every mode, §4.2 Table 2 timestamp increments, §6.1 `a=fmtp` parameters and defaults, §7 `opus/48000/2`)
- [RFC 3389](https://www.rfc-editor.org/rfc/rfc3389.html): RTP Payload for Comfort Noise (comfort noise and DTX for codecs without their own)
- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html): RTP: A Transport Protocol for Real-Time Applications (§5.1 fixed 12-byte header, §6.4.1 interarrival jitter)
- [RFC 3551](https://www.rfc-editor.org/rfc/rfc3551.html): RTP Profile for Audio and Video Conferences with Minimal Control (Table 4 static payload types: 0 PCMU, 8 PCMA, 18 G729; §4.2 default 20 ms packetization interval or one frame, trade-off of delay, overhead and loss, receivers accept 0 to 200 ms)
- [ITU-T G.114](https://www.itu.int/rec/T-REC-G.114): One-way transmission time (0–150 ms, 150–400 ms, >400 ms planning bounds)
- [ITU-T G.107](https://www.itu.int/rec/T-REC-G.107) and [ITU-T G.109](https://www.itu.int/rec/T-REC-G.109): The E-model rating factor R and speech transmission quality categories
- [ITU-T G.113](https://www.itu.int/rec/T-REC-G.113): Appendix I, provisional equipment impairment factors (Ie) per codec
- [ITU-T P.800](https://www.itu.int/rec/T-REC-P.800): Methods for subjective determination of transmission quality (Mean Opinion Score, 1–5 scale)
- D. Cohen, ["Specifications for the Network Voice Protocol (NVP)", RFC 741](https://www.rfc-editor.org/rfc/rfc741.html), November 1977: first implemented December 1973, the sites, LPC at a 3,490 bit/s peak, design goals including avoidance of end-to-end retransmission and recovery from loss (Introduction)
- H. Schulzrinne, ["Historical Notes" on RTP and packet voice](https://www.cs.columbia.edu/~hgs/rtp/history.html), Columbia University: August 1974 USC/ISI–MIT Lincoln Laboratory packet voice, January 1976 four-site voice conference (Introduction)
- [GSMA IR.92 v24.0](https://www.gsma.com/newsroom/wp-content/uploads//IR.92-v24.0-2.pdf): IMS Profile for Voice and SMS, §1.1: IMS telephony over LTE (Introduction)
- [RFC 7874 §3](https://www.rfc-editor.org/rfc/rfc7874.html#section-3): WebRTC endpoints are required to implement Opus and G.711 (Introduction)
