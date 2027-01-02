# DTMF: keypad digits as RTP events, SIP INFO and tones

## Introduction

**Where we are.** This series, *SDP offer and answer: codecs and DTMF* (dual-tone
multi-frequency), is about the voice half of a call and the Session Description Protocol (SDP) text
in which two phones agree on it.
`voip-media-codec-negotiation` made two phones agree on a codec. A call also carries something that
is not speech: the keys people press to answer "press 1 for sales".

**The problem.** On the old telephone network, a key press is a sound. DTMF plays two tones at once for each key, and the exchange listens for the pair. Over
an Internet Protocol (IP) network the voice goes through a codec built to keep speech recognizable,
not to keep two exact sine waves exact, so the digit has to travel some other way.

**Where it came from.** The scheme came from the Bell System in the United States. L. Schenker
described it in "Pushbutton Calling with a Two-Group Voice-Frequency Code" in the Bell System
Technical Journal in January 1960 ([Schenker, 1960](https://archive.org/details/bstj39-1-235)). Each
tone passes through its own limiter, which helps the receiver reject speech, and a valid signal must
have exactly one tone from each group (same paper). The Bell System began offering Touch-Tone
service on November 18, 1963, at first only to customers in Carnegie and Greensburg, Pennsylvania
([Hagley Museum](https://hagley.org/research/news/hagley-vault/date-november-18-1963-bell-telephone-began-offering-worlds-first)).

Voice over IP (VoIP) then needed two ways to carry the digit as data: as events in the Real-time
Transport Protocol (RTP) stream, and as Session Initiation Protocol (SIP) messages. **RTP events:** RFC 2833
(Request for Comments 2833) was written by Henning Schulzrinne and Scott Petrack and published in
May 2000. RFC 4733, by Henning Schulzrinne and Tom Taylor, replaced it in December 2006
([RFC 2833](https://www.rfc-editor.org/rfc/rfc2833.html), [RFC 4733](https://www.rfc-editor.org/rfc/rfc4733.html),
title pages). **SIP INFO:** RFC 6086 was written by Christer Holmberg, Eric Burger and Hadriel
Kaplan and published in January 2011. It replaced the first INFO specification, RFC 2976
([RFC 6086](https://www.rfc-editor.org/rfc/rfc6086.html)).

**Where this lab fits.** It is the second and last lab in the media series of the IP telephony
module, after `voip-media-codec-negotiation`. The nat series comes next, from
`voip-nat-signalling`. The reading `voip-reading-sdp-and-rtp` covers keypad digits in more depth.

## Before you start

This lab assumes you can read the offer and answer that set up a call's voice, and know the header of a
voice packet, including the number that says what the packet holds. These lessons cover that:

- `voip-media-codec-negotiation`: the SDP (Session Description Protocol) offer and answer, payload
  types, and the G.722 call this lab starts from.
- `voip-reading-sdp-and-rtp`: the RTP (Real-time Transport Protocol) header.

## Scenario

alice and bob now talk in wideband G.722 through the PBX (private branch exchange). The office adds
a menu on number 500, like the "press 1 for sales" of an automated attendant. It waits for four
digits, logs them, and says them back.

Your job is to get alice's keypad digits into it. You'll send them three ways: as RTP events, as
SIP (Session Initiation Protocol) messages, and as plain sound. You'll read each one on the wire,
and find out which survives what.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 `10.0.1.1/24` → alice; eth3 `10.0.2.1/24` → bob |
| `pbx` | Asterisk 20 PBX with the menu on 500 | `10.0.10.10/24`, gateway `10.0.10.1` |

### What's real here

The PBX, the menu and every packet you capture are real. Asterisk really listens for the digits,
and the menu's log line says what it heard. `r1` is an ordinary router running FRRouting (FRR); it
only forwards packets.

Some things stand in for the real world:

- **No fingers, no keypad.** `alice` runs `pjsua`, a command-line phone from the open-source
  pjproject, driven by the `phone` command. A "key press" is a command you type, such as
  `phone cli "call d_2833 1234"`, which sends the four digits one after another.
- **The tones are a sound file.** alice's phone has no microphone. For Part 3 it plays a prepared
  file, `/root/dtmf-1234.wav`, into the call, the way it plays a test tone in other labs.
- **Some results come from the lab's authors.** Part 3 quotes a test that ran the tones through the
  GSM (Global System for Mobile Communications) codec, and names lower-rate codecs this lab can't run. You won't repeat those; they are there
  so you can compare.
- **Everything runs on one computer.** Times between packets are real, but the links add almost no
  delay of their own.

The animated cards draw what the captures show, with some packets left out; each card says what it
skips. The `ios-xe` block in Part 2 shows how a Cisco voice gateway sets the same thing, for
comparison only: there is no Cisco device here.

## Concepts for this lab

These are the short versions this lab needs. `voip-reading-sdp-and-rtp` covers keypad digits in more depth.

### DTMF: two tones per key

**DTMF** (dual-tone multi-frequency) is what a keypad sends. Each key is two tones played at once:
one from a low group and one from a high group. The pairs come from ITU-T Q.23, the International
Telecommunication Union's Recommendation for push-button telephones:

| | 1209 Hz | 1336 Hz | 1477 Hz |
|---|---|---|---|
| **697 Hz** | 1 | 2 | 3 |
| **770 Hz** | 4 | 5 | 6 |
| **852 Hz** | 7 | 8 | 9 |
| **941 Hz** | * | 0 | # |

Read it like a map: the key `5` is its row, 770 Hz, plus its column, 1336 Hz.

Why two tones and not one? Simple signals are easily imitated by speech and music, so the code uses
two tones, one from each group
([Schenker, 1960](https://archive.org/details/bstj39-1-235)).

On an analog line, the tones *are* the digit: the exchange listens for the pair. Over IP
(Internet Protocol) that breaks, for a simple reason. A voice codec is built to keep speech
recognizable, not to keep two exact sine waves exact.

RFC (Request for Comments) 4733 §1.2 puts it plainly: "low-rate voice codecs cannot be guaranteed
to reproduce these tone signals accurately enough for automatic recognition." So VoIP (voice over
IP) phones usually send the digit as *data*, not as sound.

### Three ways to send a digit

| Method | Carried in | Asterisk `dtmf_mode` | pjsua command |
|---|---|---|---|
| RTP **telephone-event** (RFC 4733) | RTP packets in the media stream, own payload type | `rfc4733` | `call d_2833 1234` |
| SIP **INFO** request | the signaling, one request per digit | `info` | `call d_info 1234` |
| In-band tones | the voice itself | `inband` | play a sound file |

The pjsua command `d_2833` is named after RFC 2833, which RFC 4733 replaced.

**Why digits over SIP INFO have no single standard.** The first INFO spec, RFC 2976, gave a phone
no way to say *which kinds* of INFO content it understood, or to label which kind a given INFO
carried. RFC 6086 lists DTMF among these "legacy INFO usages" and says of it: "All
mechanisms are proprietary and have not been standardized"
([RFC 6086 §2](https://www.rfc-editor.org/rfc/rfc6086.html#section-2)).

RFC 6086 added Info Packages,
which name the content and let each side declare what it accepts. The digit
body you'll see in Part 2 is one of those legacy conventions that phones and PBXs share; this RFC doesn't define it.

On the PBX, the method is set per phone in `pjsip.conf`, with `dtmf_mode`. This PBX starts with
`dtmf_mode=rfc4733` for both phones.

### The menu, and how you'll read its result

The menu on 500 waits up to 10 seconds for four digits (Asterisk's `Read` application). Then it
writes one line to the PBX's log, `/var/log/asterisk/messages`, with this dial-plan step:

```text
NoOp(DIGITS=${DIGITS} READSTATUS=${READSTATUS} MODE=${PJSIP_DTMF_MODE()} CODEC=${CHANNEL(audionativeformat)})
```

`NoOp` does nothing except log its text, with each `${…}` filled in:

| Field | What it holds |
|---|---|
| `DIGITS` | the digits the menu heard (empty if none) |
| `READSTATUS` | `OK` if it got its digits, `TIMEOUT` if the 10 seconds ran out |
| `MODE` | the caller's `dtmf_mode` on the PBX |
| `CODEC` | the voice codec of the caller's leg |

This one line is your scoreboard for all three methods.

## Part 1 — Digits as RTP events

### The idea

The method most phones use is RFC 4733. It sends a key press as a **named event**: "key 1",
rather than the sound of key 1. Events travel in the same RTP stream as the voice, under their own
payload type. That payload type is negotiated in the SDP like a codec: alice's offer has
`a=rtpmap:120 telephone-event/8000`.

Each event packet holds four bytes (RFC 4733 §2.3):

```figure
type: header
title: An RFC 4733 telephone-event payload
note: "Layout from RFC 4733 §2.3; values from alice's first digit in this lab."
fields:
  - {name: Event, bits: 8, value: 1, highlight: true, about: "which key: 0-9 are 0-9, * is 10, # is 11 (§3.2)"}
  - {name: End, short: E, bits: 1, about: "set on the packets that end the event"}
  - {name: Reserved, short: R, bits: 1, value: 0, about: "always 0"}
  - {name: Volume, bits: 6, value: 10, about: "tone power in dBm0 without its sign: -10 dBm0"}
  - {name: Duration, bits: 16, highlight: true, about: "how long so far, in timestamp units"}
```

A key is held down for a while, and the sender doesn't wait for it to be released. It sends an
update every packet interval, like a running commentary: "still 1, held this long so far".

The rules (RFC 4733 §2.5.1) make that robust on a network that can lose packets:

- The first packet of an event has the RTP **marker** bit set (§2.5.1.2). The marker is a one-bit
  flag in the RTP header; here it means "a new event starts".
- Every packet of one event has the **same RTP timestamp**: the moment the key went down. The
  **duration** grows to the total so far (§2.5.1.2).
- The final packet has the **E** (end) bit set. It SHOULD be sent "a total of three times"
  (§2.5.1.4), so losing one doesn't lose the end of the digit.
- The RTP **sequence number** still goes up by one on every packet, repeats included (§2.5.1.6).

```show
title: One key press as RTP events
text: Step through the packets alice's phone sends for the digit 1, as a capture in this lab decoded them. Each row is one packet.
simplifies: "Six of the nine key-down updates (11028 to 11033) are one row; the volume (10, so -10 dBm0 on every packet) and the arrival times are left out."
scene:
  type: table
  from: "this lab's capture on alice–r1 (RTP preset), pjsua and Asterisk 20"
tables:
  "alice → pbx: payload type 120":
    columns: ["sequence (seq)", "marker (M)", timestamp, "key (event)", "end (E)", duration]
    rows: []
simulate:
  - caption: alice presses 1. Her phone stops sending G.722 and sends event 1 instead, marker bit (M) set, duration 160 (20 ms so far).
    tables: {"alice → pbx: payload type 120": {set: [["11026", "1", "32160", "1", "0", "160"]]}}
    mark: {"alice → pbx: payload type 120": {"11026": {"marker (M)": info}}}
  - caption: Every 20 ms an update follows with the same timestamp, the next sequence number and 160 more in the duration. The marker is 0 now.
    tables: {"alice → pbx: payload type 120": {set: [["11027", "0", "32160", "1", "0", "320"], ["11028–11033", "0", "32160", "1", "0", "…"], ["11034", "0", "32160", "1", "0", "1440"]]}}
    mark: {"alice → pbx: payload type 120": {"11034": {duration: info}}}
  - caption: The key is released at duration 1600. That packet has the end bit (E) set.
    tables: {"alice → pbx: payload type 120": {set: [["11035", "0", "32160", "1", "1", "1600"]]}}
    mark: {"alice → pbx: payload type 120": {"11035": {"end (E)": ok, duration: ok}}}
  - caption: The same end packet twice more, 20 ms apart, with new sequence numbers. Losing one or two still ends the digit at the right length. Twelve packets in all, one key press.
    tables: {"alice → pbx: payload type 120": {set: [["11036", "0", "32160", "1", "1", "1600"], ["11037", "0", "32160", "1", "1", "1600"]]}}
    mark: {"alice → pbx: payload type 120": {"11036": {"end (E)": ok}, "11037": {"end (E)": ok}}}
```

### See it

**Predict:** alice keys 1234. When the digit 2 starts, how will its first packet's marker bit and
timestamp compare with the packets of the digit 1?

Capture on the `alice`–`r1` link with the **RTP** preset. Then run **alice keys 1234 into the menu
(RFC 4733)** in **Tests**, or by hand:

```bash on:alice
phone call 500
phone cli "call d_2833 1234"
```

- `phone call 500` calls the menu. The PBX answers at once.
- `phone cli "…"` passes one command to pjsua's own command line.
- `call d_2833 1234` sends the digits 1, 2, 3 and 4 on the current call as RFC 4733 events.

```show
title: Digits in the media stream, live
text: Press ▶ Live, then key 1234 into the menu from alice. Each digit is a burst of event packets in the RTP stream.
live:
  link: alice:eth1
  filter: RTP
  match: Event|DTMF
```

Hang up (`phone hangup`) once the menu has said the digits back. Then read the menu's result: the
last line of the log that contains `DIGITS=`.

```bash on:pbx
grep DIGITS= /var/log/asterisk/messages | tail -n 1
```

```text
... NoOp("PJSIP/1001-00000007", "DIGITS=1234 READSTATUS=OK MODE=rfc4733 CODEC=(g722)") ...
```

The menu heard `1234`, got all four digits in time (`OK`), from a caller set to `rfc4733`, in a
G.722 call. `PJSIP/1001-00000007` is the name of alice's channel, her leg of the call.

Now open the event packets in the capture. The first digit, as measured in this lab:

```text
time      seq    M  timestamp  event  E  vol  duration
4.0079  11026   1    32160      1    0   10     160
4.0279  11027   0    32160      1    0   10     320
 …        …     0    32160      1    0   10     …
4.1671  11034   0    32160      1    0   10    1440
4.1875  11035   0    32160      1    1   10    1600
4.2079  11036   0    32160      1    1   10    1600
4.2275  11037   0    32160      1    1   10    1600
4.2487  11038   1    34080      2    0   10     160      ← the next digit
```

| Column | What it is |
|---|---|
| `time` | seconds since the capture started |
| `seq` | RTP sequence number |
| `M` | the marker bit |
| `timestamp` | RTP timestamp |
| `event` | which key |
| `E` | the end bit |
| `vol` | the volume field: 10 means -10 dBm0 |
| `duration` | how long the key has been down so far, in timestamp units |

**Task 1.** The `duration` counts in timestamp units of telephone-event's clock: the `/8000` in its
`rtpmap`, so 8000 units a second. How many milliseconds did each digit last? Write the number into
`/root/answers/digit-ms` on `alice`:

```bash on:alice
echo <milliseconds> > /root/answers/digit-ms
```

### What happened

Each digit is 12 packets, 20 ms apart. Nine go out while the key is down, with durations 160 to
1440. Then the end packet goes three times, exactly the three of RFC 4733 §2.5.1.4. That's 9 + 3 =
12.

The duration stops at 1600 units: 1600 / 8000 Hz = 0.2 s. The timestamp stays at the key-down
moment (32160) for the whole digit. For the next digit it jumps (to 34080), and the marker bit is
set again: a new event has started.

Each packet's UDP (User Datagram Protocol) Length is 24 bytes: 8 of UDP header, 12 of RTP header and
4 of event.

Three details are easy to miss:

- **The voice stops.** In the capture, alice's G.722 packets (payload type 9) stop at 3.9877 s. The
  event packets take their place, in the same stream to the same port. pjsua sends either a voice
  frame or an event every 20 ms, not both.
- **A clock of its own.** The call is G.722, yet `telephone-event/8000` runs at 8000 Hz. Two
  payload formats in one stream can have different clock rates.
- **Numbers per leg.** alice's leg uses payload type 120, the number she offered. The PBX used its
  own number, 101, on bob's leg (the previous lab's captures). The digit means something only to
  the PBX, which acts on it, so nothing has to match end to end.

```quiz
question: "The network loses alice's first end packet for the digit 1 (sequence 11035). What does the PBX see?"
choices:
  - text: "The digit 1, ending at duration 1600, from one of the two repeats"
    correct: true
    why: "The end packet is sent three times. Either repeat has the E bit and the final duration, so the digit and its length both survive."
  - text: "The digit 1 twice, because the repeats look like a new key press"
    why: "A new key press starts a new event with a new timestamp and the marker bit. The repeats keep timestamp 32160, so they belong to the same event."
  - text: "Nothing: without the first end packet the digit is lost"
    why: "The updates already told the PBX the key is 1 from the first packet on. Losing one end packet is exactly what the repeats are for."
```

```quiz
question: "All twelve packets of the digit 1 carry timestamp 32160. Why don't they count up like voice packets?"
choices:
  - text: "The timestamp marks when the key went down; the duration field says how long it has lasted"
    correct: true
    why: "RFC 4733 keeps the event's start time in the timestamp and grows the duration in each update, so a receiver joining mid-event still knows when it began."
  - text: "Event packets don't use the RTP timestamp at all"
    why: "They do: the timestamp is how the receiver places the digit in time and tells one event from the next (32160, then 34080)."
  - text: "The phone's clock stopped while the key was held"
    why: "The sequence numbers still go up one per packet, 20 ms apart. Only the timestamp is fixed, by design."
```

## Part 2 — Digits as SIP INFO, and a mismatch

### The idea

Some systems want digits in the signaling instead of the media. A call center or a carrier may not
look at the media at all. Or the media may not pass through the box that needs the digits.

SIP's **INFO** method (RFC 6086) carries information in the middle of a call, inside its
**dialog**, SIP's name for the ongoing conversation between the two ends. For DTMF the common body
is `application/dtmf-relay`. It has no RFC of its own, but most phones and PBXs share it. It has two
lines: `Signal=` the key, and `Duration=` in milliseconds.

You'll switch alice's endpoint on the PBX to INFO, then send digits both ways: first as RFC 4733
events, then as INFO.

**Predict:** with `dtmf_mode=info` on alice's endpoint, the PBX no longer puts `telephone-event` in
its SDP answer. What happens when alice's phone tries to send RFC 4733 digits anyway?

**Task 2.** Switch alice's endpoint to SIP INFO, then send the digits both ways:

```bash on:pbx
sed -i '/^\[1001\](phone)/,/^\[1001-auth\]/{/^dtmf_mode=/d}' /etc/asterisk/pjsip.conf
sed -i '/^\[1001\](phone)/a dtmf_mode=info' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "pjsip show endpoint 1001" | grep -E "^ dtmf_mode"
```

```vendors
ios-xe:
  cmd: |
    # CUBE: the DTMF method is set per dial peer (up to six methods, in order)
    dial-peer voice 1 voip
     session protocol sipv2
     dtmf-relay rtp-nte
    # per call: the "Negotiated Dtmf-relay" field
    show sip-ua calls
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/voice/cube/ios-xe/config/ios-xe-book/dtmf-relay.html
```

| Line | What it does |
|---|---|
| `sed -i '/^\[1001\](phone)/,/^\[1001-auth\]/{/^dtmf_mode=/d}' …` | Edits the file in place (`-i`). Between the line `[1001](phone)` and the line `[1001-auth]` (alice's section), it deletes (`d`) any `dtmf_mode=` line. That clears an earlier setting, so the task can be run twice. |
| `sed -i '/^\[1001\](phone)/a dtmf_mode=info' …` | After (`a`) the line `[1001](phone)`, adds `dtmf_mode=info`. alice's own line takes the place of the `[phone]` template's `dtmf_mode=rfc4733`; bob keeps the template's. |
| `asterisk -rx "module reload res_pjsip.so"` | Makes PJSIP, the SIP stack Asterisk uses, read `pjsip.conf` again. |
| `asterisk -rx "pjsip show endpoint 1001" \| grep -E "^ dtmf_mode"` | Shows alice's `dtmf_mode`, which should now be `info`. |

Capture on the `alice`–`r1` link with the **SIP** preset, then:

```bash on:alice
phone call 500
phone cli "call d_2833 1234"
phone cli "call d_info 1234"
```

The second line tries RFC 4733 events, as in Part 1. The third sends the same digits as SIP INFO
requests (`d_info`).

```show
title: Digits in the signaling, live
text: Press ▶ Live, then send 1234 with d_info from alice in a call to 500.
live:
  link: alice:eth1
  filter: SIP
  match: INFO|200
```

### What happened

```show
title: The same digits as SIP INFO
text: Step through what you just ran, with alice's endpoint on dtmf_mode=info.
simplifies: The call setup is left out; the four INFOs really leave within a fraction of a millisecond, and only two of the four 200 OK replies are drawn.
scene:
  type: ladder
  parties: [alice, pbx]
  from: "this lab's capture on alice–r1, Asterisk 20 and pjsua"
simulate:
  - caption: The PBX's answer to alice no longer lists telephone-event, only voice codecs.
    send:
      - from: pbx
        to: alice
        label: "answered, voice only (200 OK)"
        color: "#2b8a3e"
        pdu: {proto: SDP answer in 200 OK, m=: audio 10022 RTP/AVP 9 8}
  - caption: alice's phone would send the key as RTP events (RFC 4733), but refuses by itself, because the other side never agreed to receive telephone-event. Nothing is sent.
    mark: {alice: {text: no key events, tone: bad}}
  - caption: Each digit goes as a SIP message of its own (INFO) inside the call, its body Signal=1 and Duration=160, and so on for 2, 3 and 4.
    send:
      - from: alice
        to: pbx
        label: digit 1 (INFO)
        color: "#1c7ed6"
        pdu: {proto: SIP INFO, Content-Type: application/dtmf-relay, Signal: "1", Duration: "160"}
      - {from: alice, to: pbx, label: digit 2 (INFO), color: "#1c7ed6", at: 0.3}
      - {from: alice, to: pbx, label: digit 3 (INFO), color: "#1c7ed6", at: 0.6}
      - {from: alice, to: pbx, label: digit 4 (INFO), color: "#1c7ed6", at: 0.9}
  - caption: "The PBX answers every INFO with 200 OK and hands the digits to the menu. The result: the events never left the phone, and the INFOs got 1234 through."
    send:
      - {from: pbx, to: alice, label: digit received (200 OK), color: "#2b8a3e"}
      - {from: pbx, to: alice, label: digit received (200 OK), color: "#2b8a3e", at: 0.3}
```

pjsua refused the RFC 4733 digits before sending anything:

```text
pjsua_app_cli.c  Unable to send DTMF: Remote does not support RFC 2833 (PJMEDIA_RTP_EREMNORFC2833) [status=220107]
```

The message comes from pjsua's command-line code (`pjsua_app_cli.c`). It says the far end, the PBX,
doesn't support RFC 2833 events, the older name for RFC 4733.

Why? The PBX's answer had been `m=audio 10022 RTP/AVP 9 8`: voice only, no 120. By RFC 3264 a
sender may only use formats the receiver listed, and pjsua sticks to that.

The caller feels this mismatch directly. Tested with `d_2833` alone, the menu logged `DIGITS=
READSTATUS=TIMEOUT` after its 10 seconds. The caller pressed keys, and nothing happened.

The INFOs, measured: four requests within 0.15 ms of each other, each answered `200 OK`:

```text
INFO sip:10.0.10.10:5060   Content-Type: application/dtmf-relay

Signal=1
Duration=160
```

The menu logged `DIGITS=1234 READSTATUS=OK MODE=info`.

Note what INFO loses. The four digits left together, so the timing between key presses is gone.
The duration is only what the phone claims (160 ms here). For a menu that's fine.

INFO also travels the signaling path, through every proxy. Only boxes that handle the dialog see
it.

One more measured fact: Asterisk took INFO digits in *every* mode tried here. With
`dtmf_mode=rfc4733` (before Task 2) and with `inband`, `d_info 1234` still reached the menu as 1234.
The mode decides what Asterisk *offers and sends*; receiving INFO isn't switched off.

So the mismatch that hurts is the other direction: a phone that can only send RFC 4733, towards a
PBX that doesn't offer telephone-event.

```quiz
question: "alice's endpoint is set to `dtmf_mode=info`. Why can't her phone send RFC 4733 digits?"
choices:
  - text: "The PBX's SDP answer doesn't list telephone-event, so the phone has no agreed payload type to send it in"
    correct: true
    why: "telephone-event is negotiated like a codec. Without it in the answer, RFC 3264 doesn't allow sending it, and pjsua refuses."
  - text: "The PBX drops RTP event packets when its mode is info"
    why: "No event packet ever left alice's phone: pjsua refused before sending, because of the answer it got."
  - text: "RFC 4733 and SIP INFO can't be used in the same call"
    why: "They can. Here Asterisk accepted INFO digits even with dtmf_mode=rfc4733."
```

```quiz
question: "What does the SIP INFO method lose compared with RFC 4733 events?"
choices:
  - text: "When each key was pressed: the four INFOs left within a fraction of a millisecond"
    correct: true
    why: "RFC 4733 places each digit on the media timeline with its own timestamp and duration. The INFO only says which key and a claimed duration."
  - text: "Which key was pressed"
    why: "Signal=1 names the key exactly. What it loses is timing."
  - text: "Reliability: an INFO can be lost without anyone noticing"
    why: "Each INFO is a SIP transaction: it is retransmitted until it gets a response, and here each got 200 OK."
```

## Part 3 — Tones in the voice

### The idea

The oldest way is to send the tones as sound, *in-band*, and let the far end listen, as an
analog exchange does.

alice's phone has a sound file for this, `/root/dtmf-1234.wav`: one second of silence, then the
four dual tones of 1, 2, 3 and 4, 100 ms each. With `dtmf_mode=inband`, the PBX runs a tone
detector on the incoming audio.

**Predict:** the call is G.722 right now, 64 kbit/s of wideband audio, far better than a low-rate
codec. Will the menu hear the tones?

**Task 3.** Make the menu hear alice's in-band tones. On `alice`, play the tone file into calls:

```bash on:alice
sed -i 's#^--play-file .*#--play-file /root/dtmf-1234.wav#' /etc/pyite/phone.cfg
phone restart
```

- `sed -i 's#old#new#'` replaces the `--play-file` line in alice's phone settings. It uses `#`
  instead of `/` to separate the parts, because the new value is a path full of `/`.
- `--play-file` names the sound the phone plays into every call, in place of a voice.
- `phone restart` makes pjsua read its settings again.

On `pbx`, listen in-band, and run **The PBX calls alice into the menu**:

```bash on:pbx
sed -i '/^\[1001\](phone)/,/^\[1001-auth\]/{/^dtmf_mode=/d}' /etc/asterisk/pjsip.conf
sed -i '/^\[1001\](phone)/a dtmf_mode=inband' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "channel originate PJSIP/1001 extension 500@office"
```

The first three lines work as in Task 2, with `inband` this time.
`channel originate PJSIP/1001 extension 500@office` makes the PBX call alice's phone (`PJSIP/1001`)
and, once she answers, connect her to extension 500 in the `office` dial plan: the menu. alice's
phone answers by itself, so the call starts at once.

Wait ten seconds and read the menu's result and the warnings. `grep -E` keeps lines with either
`DIGITS=` or `dsp.c`, and `tail -n 3` shows the last three:

```bash on:pbx
grep -E "DIGITS=|dsp.c" /var/log/asterisk/messages | tail -n 3
```

Then take G.722 off alice's leg so her calls use G.711, and try again. `disallow=g722` removes G.722
from her allow list, leaving `ulaw` and `alaw`:

```bash on:pbx
grep -q '^disallow=g722$' /etc/asterisk/pjsip.conf || sed -i '/^\[1001\](phone)/a disallow=g722' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "channel originate PJSIP/1001 extension 500@office"
```

### What happened

```show
title: Tones in a G.722 call, then in G.711
text: Step through the two calls you just made, first in G.722, then once alice's leg is G.711.
simplifies: One packet stands for the stream of voice; the tone detector is drawn as a chip on the PBX's link.
start:
  ports: {"pbx:eth1": {text: detector on, tone: info}}
simulate:
  - caption: The PBX rings alice into the menu. Her phone answers and plays the tone file into the call, encoded as G.722.
    send:
      - {path: [alice, r1, pbx], label: "RTP PT 9 · tones", color: "#e8590c"}
  - caption: Asterisk's detector can't read G.722 frames. It logs a warning and the menu hears nothing.
    send:
      - {path: [alice, r1, pbx], label: "RTP PT 9 · tones", color: "#c92a2a", drop: "g722 not supported"}
    ports: {"pbx:eth1": {text: TIMEOUT, tone: bad}}
  - caption: "With G.722 taken off alice's leg, the PBX's offer lists only ulaw and alaw; alice answers PCMA. The same tones, now A-law, and the menu hears 1234. The file never changed; only the codec did."
    send:
      - {path: [alice, r1, pbx], label: "RTP PT 8 · tones", color: "#e8590c"}
    ports: {"pbx:eth1": {text: DIGITS=1234, tone: ok}}
```

In G.722 the menu timed out, and Asterisk said why:

```text
WARNING[516][C-00000009] dsp.c: Can only do DSP on signed-linear, alaw or ulaw frames (g722 not supported)
... "DIGITS= READSTATUS=TIMEOUT MODE=inband ..."
```

`dsp.c` is Asterisk's DSP (digital signal processing) code, its tone detector. It works on raw
samples (signed-linear) or on G.711 only. It doesn't decode other codecs just to listen.

The same warning appeared for GSM, the mobile network's full-rate codec, tested with alice offering only GSM.

With G.722 removed (`disallow=g722` leaves `ulaw|alaw`), alice's leg was A-law. The menu logged
`DIGITS=1234 READSTATUS=OK MODE=inband CODEC=(alaw)`.

So in this lab, the in-band failure is not the textbook one. The textbook (RFC 4733 §1.2) says a
low-rate codec mangles the tones.

To test that, the lab's authors passed the tone file through GSM and back with `sox` (`sox
dtmf-1234.wav x.gsm; sox x.gsm -b 16 back.wav`), and played it into a G.711 call. The menu still
heard 1234. Full-rate GSM (13 kbit/s) kept these clean, loud, 100 ms tones well enough.

The codecs that RFC 4733 names as rendering tones "unintelligible" are lower-rate ones, such as
G.723.1 (§3.1), which this lab can't run. What did break here, every time, was the detector not
reading the codec at all.

Either way, the lesson for a design is the same. In-band DTMF works only if every hop keeps the
audio in a form the listener can read. In practice that means G.711 end to end, no lossy
transcoding and no silence suppression. RFC 4733 events don't depend on the codec at all.

```quiz
question: "In this lab, why did the menu miss the tones in the G.722 call?"
choices:
  - text: "Asterisk's tone detector only reads signed-linear, A-law or µ-law audio, and logged that it couldn't read G.722"
    correct: true
    why: "The dsp.c warning says so. Taking G.722 off alice's leg made the call A-law, and the same tones were detected."
  - text: "G.722's compression distorted the tones beyond recognition"
    why: "The detector never looked at them. Even tones passed through GSM, a lower-rate codec, were detected once the call itself was G.711."
  - text: "The phone doesn't send audio while in a call to a menu"
    why: "It played its sound file; with the call in A-law, the same file gave DIGITS=1234."
```

```quiz
question: "A branch office reaches the PBX over a carrier that transcodes every call to a low-rate codec. Which DTMF method should its phones use for the menus?"
choices:
  - text: "RFC 4733 events, which don't depend on the voice codec"
    correct: true
    why: "The digit travels as data in its own payload type, so no codec in the path can blur it, as long as each hop passes or re-creates the events."
  - text: "In-band tones, because every phone can send them"
    why: "Low-rate codecs are exactly what RFC 4733 §1.2 warns about, and a detector may not read the codec at all, as this lab showed."
  - text: "It makes no difference which one"
    why: "Part 2 and Part 3 showed two ways to lose the digits entirely: a method the other side didn't agree to, and tones in a codec the listener can't read."
```

## Security lens

- **Digits are secrets.** Callers key PINs (personal identification numbers) and card numbers into
  menus. On this LAN (local area network), RFC 4733 events and INFO bodies are plain text: anyone
  capturing alice's link reads `event 1` or `Signal=1`. Encrypt the media and the signaling
  (`voip-secure`), and keep logs of `DIGITS=` away from wide access.
- **Spoofed digits.** Whoever can send RTP to the PBX's media port, or INFO in the dialog, can
  press keys for the caller. Asterisk's `strictrtp` (in `rtp.conf`) drops RTP from a source other
  than the one a stream started from. A firewall on the RTP port range (`rtp.conf`: 10000–10099)
  narrows who can reach it at all.
- **Toll fraud through menus.** A menu that transfers to a dialed number is a way out to paid
  calls. Grep `/var/log/asterisk/messages` for `DIGITS=` from unknown callers, and give menu
  contexts no route to outside lines.
- **Watch the method.** A silent mode mismatch looks like a broken menu, not an attack. But
  `READSTATUS=TIMEOUT` lines and `dsp.c` warnings in the log are where both show up first.

## Summary

- Each key on a keypad is two tones at once, one from a low group and one from a high group.
- Voice codecs are built for speech, not for exact tones, so VoIP phones usually send digits as data instead of sound.
- As RTP events, a digit is a short run of packets in the voice stream with their own payload type. You read the marker bit on the first packet, a duration that grows, and an end packet sent three times.
- As SIP INFO, a digit is one request on the signaling path. The menu got all four digits, but the timing between key presses was lost.
- A mismatch of methods loses digits silently: the phone could not send RTP events to a PBX that did not offer them, and the menu timed out.
- As tones in the voice, digits reached the menu only when alice's leg used G.711, because Asterisk's tone detector does not read G.722 or GSM.
- RTP events do not depend on the voice codec at all.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| DTMF | Dual-tone multi-frequency: two tones per key, one low and one high | DTMF: two tones per key |
| Telephone-event | A digit sent as data in RTP packets with their own payload type (RFC 4733) | Three ways to send a digit; Part 1 |
| Marker bit | The RTP header bit that is set on the first packet of a new event | Part 1 |
| Duration | How long the key has been down so far, in timestamp units | Part 1 |
| End packet | The last packet of an event, sent three times in case one is lost | Part 1 |
| SIP INFO | A SIP request inside a call; here it carries one digit | Three ways to send a digit; Part 2 |
| Info Package | A named kind of INFO content that each side can declare it accepts (RFC 6086) | Three ways to send a digit |
| In-band tones | The digit's two tones played inside the voice | Three ways to send a digit; Part 3 |
| Tone detector | The part of Asterisk that listens for tones, in raw samples or G.711 only | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-media-dtmf
```

## Further consideration

1. With `direct_media=yes`, the RTP no longer reaches the PBX. Which of the three methods could the
   menu still receive, and why?
2. Asterisk offers `dtmf_mode=auto` (RFC 4733 if the other side offers telephone-event, in-band
   otherwise). Where would that be a good default, and where would it silently fail?

## Reference

- [RFC 4733 §1.2, §2.3, §2.5.1, §3.1, §3.2](https://www.rfc-editor.org/rfc/rfc4733.html): telephone-event: why named events, the payload layout, marker, timestamp and duration, the three end packets, sequence numbers, event codes (Parts 1, 3)
- [RFC 3264 §6.1, §7](https://www.rfc-editor.org/rfc/rfc3264.html): sending only formats the other side listed (Part 2)
- C. Holmberg, E. Burger and H. Kaplan, ["Session Initiation Protocol (SIP) INFO Method and Package Framework", RFC 6086](https://www.rfc-editor.org/rfc/rfc6086.html), January 2011: the SIP INFO method (Part 2); §1 Info Packages; §2 legacy INFO usages, DTMF over INFO proprietary and unstandardized, RFC 2976 could not say which content a phone supports (Concepts, Introduction)
- H. Schulzrinne and S. Petrack, ["RTP Payload for DTMF Digits, Telephony Tones and Telephony Signals", RFC 2833](https://www.rfc-editor.org/rfc/rfc2833.html), May 2000, replaced by RFC 4733 (H. Schulzrinne and T. Taylor, December 2006) (Introduction)
- L. Schenker, ["Pushbutton Calling with a Two-Group Voice-Frequency Code"](https://archive.org/details/bstj39-1-235), *Bell System Technical Journal* 39(1), January 1960, pp. 235-255: signals of simple structure are prone to imitation by speech and music; guard action needs one tone of a valid signal per limiter; one selective circuit per group at a time (Concepts, Introduction)
- [Hagley Museum, November 18, 1963](https://hagley.org/research/news/hagley-vault/date-november-18-1963-bell-telephone-began-offering-worlds-first): Bell Telephone began offering Touch-Tone service on November 18, 1963, initially in Carnegie and Greensburg, Pennsylvania (Introduction)
- [RFC 3550 §5.1](https://www.rfc-editor.org/rfc/rfc3550.html#section-5.1): the RTP header: marker, sequence number, timestamp, SSRC (Part 1)
- [ITU-T Q.23](https://www.itu.int/rec/T-REC-Q.23): DTMF frequency pairs (Concepts)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `dtmf_mode` values rfc4733, inband, info, auto (Parts 2, 3, Further consideration)
- [Asterisk documentation: Read application](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/Read/): the menu's `Read(DIGITS,,4,,,10)` and `READSTATUS` (Concepts)
- [pjsua source and usage](https://github.com/pjsip/pjproject/tree/master/pjsip-apps/src/pjsua): `call d_2833`, `call d_info`, `--play-file` (Parts 1–3)
