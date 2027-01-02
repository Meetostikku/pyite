# Codec negotiation: 488, transcoding and wideband

## Introduction

**What this series is about.** A phone call carries two kinds of traffic. The Session Initiation
Protocol (SIP) sets the call up, and the voice itself travels in Real-time Transport Protocol (RTP)
packets. Inside the SIP messages, each side describes the voice it can take in a short text block,
the Session Description Protocol (SDP). This series, *SDP offer and answer: codecs and DTMF*, is
about what happens when those descriptions don't match: first the voice format, then the keypad
digits, the DTMF (dual-tone multi-frequency) tones.

**The problem in this lab.** Two phones can only talk if they use the same codec, the
coder-decoder that turns sound into bytes and back. A phone that offers only formats the other side
can't take has to be refused, or someone in the middle has to translate.

**Where it came from.** SDP was not written for phone calls: it began in 1998 as a description of
multicast sessions, and the rules for two parties to agree, the offer/answer model of RFC 3264 (Request for Comments 3264),
arrived separately in 2002. `voip-reading-sdp-and-rtp` tells who wrote them and why.

**Where this lab fits.** It is the first of two labs in the media series of the Internet Protocol
(IP) telephony module, after the call-flow series (`voip-call-flow-transfer` is its last lab) and
before `voip-media-dtmf`, which sends keypad digits over the G.722 call this lab ends with. The
reading `voip-reading-sdp-and-rtp` covers SDP and RTP in full.

## Before you start

This lab assumes you can follow a call as a ladder of messages, and know that each side sends a
text block that describes the voice it can take. These lessons cover that:

- `voip-sip-registration-and-first-call`: the call ladder, the SDP (Session Description Protocol)
  offer and answer, and the voice through the PBX (private branch exchange).
- `voip-reading-sdp-and-rtp`: payload types, `rtpmap` lines and codecs.

## Scenario

The office bought a new desk phone for `alice` from a European supplier. It registers fine, but
every call she makes fails at once.

The reason is the voice format. The phone only speaks G.711 A-law, the European flavor of digital
telephone voice. The office PBX has been set to allow only µ-law, the North American flavor. The
two can't understand each other.

You'll read the refusal in a capture, then fix it two ways. First you let the PBX translate between
the two. Then you give both phones a format they share: a wideband one that sounds better than
either.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua), offers only G.711 A-law | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua), offers its full codec list | `10.0.2.12/24`, gateway `10.0.2.1` |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 `10.0.1.1/24` → alice; eth3 `10.0.2.1/24` → bob |
| `pbx` | Asterisk 20 PBX: registrar, dial plan, media | `10.0.10.10/24`, gateway `10.0.10.1` |

### What's real here

The signaling, the voice packets and the PBX are real. Asterisk is PBX software many offices run,
and it really refuses, translates and relays the calls you capture. `r1` is an ordinary router
running FRRouting (FRR); it only forwards packets between the three networks.

Three things stand in for the real world:

- **The phones are programs.** `alice` and `bob` run `pjsua`, a command-line phone from the
  open-source pjproject. They have no speaker or microphone; each plays a test tone file into its
  calls instead. You drive them with the `phone` command (for example `phone call 1002`).
- **The "European" phone is a setting.** alice's pjsua could speak many codecs. Its configuration
  file, `/etc/pyite/phone.cfg`, switches all of them off except G.711 A-law, so it behaves like a phone
  that only knows A-law. Part 3 switches one back on.
- **Everything runs on one computer.** The links are short and virtual, so the times you measure
  are fractions of a millisecond. A real network adds its own delay.

The animated cards draw what the captures show, with some messages left out; each card says what it
skips. The `ios-xe` block in Part 1 shows how a Cisco voice gateway sets the same thing, for
comparison only: there is no Cisco device in this lab.

## Concepts for this lab

These are the short versions this lab needs. `voip-reading-sdp-and-rtp` explains SDP and the Real-time
Transport Protocol (RTP) in full.

### A codec, and why there are so many

A **codec** (coder-decoder) turns sound into bytes and back. Two phones can only talk if they use
the same one, just as two people need a shared language.

The phone network's own codec is **G.711**, a Recommendation of the ITU-T (International
Telecommunication Union Telecommunication Standardization Sector). It takes 8000 samples a second,
8 bits each: 64 kbit/s.

Each 8-bit sample is *companded*: squeezed so quiet sounds get finer steps than loud ones. There
are two squeezing curves. North America and Japan use **µ-law**; Europe and most of the world use
**A-law**. Both have the same bit rate and the same sound quality, but the bytes differ. A µ-law
phone playing A-law bytes would play noise.

### Payload types: a number for each codec

Every RTP packet carries a **payload type** number in its header. It
says which codec the voice inside is in.

Some numbers are fixed by RFC (Request for Comments) 3551. PCM (pulse code modulation) is G.711's
way of coding, so its two flavors are named PCMU (PCM mu-law) and PCMA (PCM A-law):

| Payload type | Name | Codec |
|---|---|---|
| 0 | `PCMU` | G.711 µ-law |
| 8 | `PCMA` | G.711 A-law |
| 9 | `G722` | G.722 |
| 96–127 | *dynamic* | whatever the call's SDP says |

A dynamic number means nothing on its own. An SDP `a=rtpmap` line gives it a meaning for one call
(RFC 3551 §3). In this lab, for example, alice's phone uses 120 for keypad digits.

**G.722** is a better codec in the same 64 kbit/s. It samples 16000 times a second and carries sound
up to 7 kHz, where G.711 stops at 3.4 kHz. That is *wideband* voice: speech sounds fuller and
clearer. G.722 has one historical quirk you'll meet in Part 3.

### Offer and answer

Before a call, the two sides agree on a codec. The SDP offer/answer model (RFC 3264) works like
ordering from a menu. The caller lists what it can take; the other side picks from that list. The
rules this lab uses:

- The offer's `m=` line lists the formats the offerer can receive, **in order of preference**, the
  first preferred (§5.1).
- The answerer picks from that list. If a stream has **no format in common**, the answerer rejects
  it with port 0. If no stream has one, "the entire offered session is rejected" (§6.1).
- In SIP (Session Initiation Protocol), that rejection is a **488 Not Acceptable Here** response
  (RFC 3261 §21.4.26).
- Payload type numbers describe what the *receiver* expects. For a codec the offer numbered, the
  answer SHOULD use the same number (§6.1).

**Why SDP needed an offer/answer model at all.** SDP was "originally conceived as a way to describe
multicast sessions carried on the Mbone" (the multicast backbone). In a
multicast session everyone shares one view: one group address, one set of codecs. A two-party call
is different.

It needs two addresses, one per side, and its codecs have to be found as the overlap of what each
side supports. SDP could describe that, but it said nothing about how the two sides agree. RFC 3264
added the offer/answer rules to fill that gap
([RFC 3264 §1](https://www.rfc-editor.org/rfc/rfc3264.html#section-1)).

Two of its rules exist so that both sides end up on the same page. The answer must carry exactly as
many m= lines as the offer, so that streams can be matched up by their order. That is why a
refused stream stays in the answer with port 0 instead of disappearing
([RFC 3264 §6](https://www.rfc-editor.org/rfc/rfc3264.html#section-6)).

The second rule: the answerer is asked to keep
the offer's codec order unless it has a reason not to, because that "helps assure that the same
codec is used in both directions"
([RFC 3264 §6.1](https://www.rfc-editor.org/rfc/rfc3264.html#section-6.1)).

### A PBX negotiates twice

Asterisk is a back-to-back user agent (B2BUA). alice's call ends at the PBX, and the PBX places a
second, separate call to bob. Each of these two calls is one **leg** of the whole. Think of an
interpreter between two people: each person only ever talks to the interpreter.

So there are **two** negotiations: alice with the PBX, and the PBX with bob. Each phone's section
in `pjsip.conf`, the PBX's SIP configuration file, has an `allow=` list. That list is the codecs
the PBX accepts on that phone's leg of the call.

If the two legs end up with different codecs, the PBX has to **transcode**. It decodes every packet
from one leg and encodes it again for the other.

## Part 1 — No codec in common

### The idea

alice's phone offers one voice codec, PCMA. The PBX's `allow=` list for 1001 is `ulaw` only. By RFC
3264 there is nothing to answer with, so the PBX must refuse the call. You'll find the refusal on
the wire and the proof in the configuration.

### See it

**Predict:** alice's offer and the PBX's `allow` list share no voice codec. Which SIP response will
alice get, and will bob's phone see anything at all?

Start a capture on the `alice`–`r1` link with the **SIP** preset, which shows only the call
signaling. Then run **alice calls bob for 5 seconds** in **Tests**, or type the call yourself:

```show
title: The refusal, live
text: Press ▶ Live, then call bob from alice. Watch for the 488.
live:
  link: alice:eth1
  filter: SIP
  match: INVITE|401|100|488|ACK
```

```bash on:alice
phone call 1002
```

`phone call 1002` tells alice's phone to call number 1002 at the PBX. It sends an INVITE, the SIP
request that starts a call.

The ladder, as measured in this lab:

```text
03:33:16.076745  alice → pbx   INVITE sip:1002@10.0.10.10
03:33:16.077341  pbx → alice   401 Unauthorized
03:33:16.077452  alice → pbx   ACK
03:33:16.077526  alice → pbx   INVITE sip:1002@10.0.10.10      (with Authorization)
03:33:16.077818  pbx → alice   100 Trying
03:33:16.078357  pbx → alice   488 Not Acceptable Here
03:33:16.078415  alice → pbx   ACK
```

Read it top to bottom. Each line is the time, who sent the message to whom, and the message:

1. alice's first INVITE gets **401 Unauthorized**: the PBX asks her to prove who she is, as in
   `voip-sip-registration-and-first-call`. She confirms she got it with an ACK (Acknowledgment).
2. Her second INVITE carries her credentials. The PBX accepts them and says **100 Trying**: "I'm
   working on it."
3. Then comes the PBX's final answer to the call, and alice acknowledges it.

Open the second INVITE (the one with Authorization) and find its body, the SDP offer. The lines
that matter (your port may differ):

```text
m=audio 4002 RTP/AVP 8 120
c=IN IP4 10.0.1.11
a=rtpmap:8 PCMA/8000
a=rtpmap:120 telephone-event/8000
```

| Line | What it says |
|---|---|
| `m=audio 4002 RTP/AVP 8 120` | The media line. An audio stream; alice receives it on UDP (User Datagram Protocol) port 4002; plain RTP under the audio/video profile of RFC 3551 (`RTP/AVP`); and the payload types she can receive, most preferred first: 8, then 120. |
| `c=IN IP4 10.0.1.11` | The connection: send the audio to this IPv4 address (`IN` means Internet). |
| `a=rtpmap:8 PCMA/8000` | Payload type 8 is PCMA, G.711 A-law, on an 8000 Hz clock. |
| `a=rtpmap:120 telephone-event/8000` | Payload type 120 is telephone-event: keypad digits, not voice (the next lab). |

So alice offers exactly one voice codec. Now look at what the PBX allows:

```bash on:pbx
asterisk -rx "pjsip show endpoint 1001" | grep -E "^ allow  "
```

```vendors
ios-xe:
  cmd: |
    # CUBE: an ordered codec list, applied to a dial peer (the Asterisk allow= list)
    voice class codec 10
     codec preference 1 g711ulaw
    dial-peer voice 1 voip
     voice-class codec 10
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/voice/cube/ios-xe/config/ios-xe-book/m_voi-negt-aud-code.html
```

| Part | What it does |
|---|---|
| `asterisk -rx "…"` | Connects to the running Asterisk (`-r`, remote), runs one command (`-x`), prints the answer and exits. |
| `pjsip show endpoint 1001` | Everything the PBX has set for endpoint 1001, alice's phone. |
| `grep -E "^ allow  "` | Keeps only the line that starts with a space, `allow` and two spaces: the allow list. |

```text
 allow                              : (ulaw)
```

The codecs the PBX accepts on alice's leg are in the brackets: only `ulaw`, G.711 µ-law. alice
offered only A-law.

**Task 1.** Write the status code the PBX answered with into `/root/answers/refusal` on `alice`. The
`echo … >` line writes it into the file the check reads:

```bash on:alice
echo <the status code> > /root/answers/refusal
```

### What happened

```show
title: An offer with nothing in common
text: Step through the call you just captured. The challenge is answered as usual; then the PBX reads the SDP and gives up.
simplifies: The headers are left out except the ones this Part is about; the real messages are a fraction of a millisecond apart.
scene:
  type: ladder
  parties: [alice, pbx]
  from: "this lab's capture on alice–r1, Asterisk 20 and pjsua"
tables:
  "pbx: endpoint 1001":
    columns: [setting, value]
    rows:
      - ["codecs it may use (allow)", ulaw]
simulate:
  - caption: "alice's call request (INVITE) offers one voice format, A-law (payload type 8, PCMA), plus type 120 for keypad digits (telephone-event)."
    send:
      - from: alice
        to: pbx
        label: "call, with an offer (INVITE)"
        color: "#1c7ed6"
        pdu: {proto: SDP offer in INVITE, c=: IN IP4 10.0.1.11, m=: audio 4002 RTP/AVP 8 120, rtpmap: "8 PCMA/8000, 120 telephone-event"}
        tag: [m=]
  - caption: As always, the PBX first asks alice to prove who she is (401). She acknowledges that and sends the call again with her password digest.
    send:
      - {from: pbx, to: alice, label: "prove it's you (401 Unauthorized)", color: "#c92a2a"}
      - {from: alice, to: pbx, label: got it (ACK), color: "#1c7ed6", at: 0.9}
      - {from: alice, to: pbx, label: "call again, with proof (INVITE)", color: "#1c7ed6", at: 1.8}
  - caption: "The PBX says it is working on it (100 Trying), then compares the offer with its list, allow=ulaw. Nothing matches, and keypad digits alone are no call, so it refuses: 488 Not Acceptable Here."
    send:
      - {from: pbx, to: alice, label: working on it (100 Trying), color: "#868e96"}
      - from: pbx
        to: alice
        label: "no codec in common (488)"
        color: "#c92a2a"
        at: 0.9
        pdu: {proto: SIP 488 Not Acceptable Here, CSeq: 14942 INVITE, Content-Length: 0}
  - caption: alice acknowledges the failure, and the call is over before it started. bob's phone never heard of it.
    send:
      - {from: alice, to: pbx, label: got it (ACK), color: "#1c7ed6"}
```

The PBX refused the call within a millisecond of the authenticated INVITE. It never got as far as
the dial plan, the PBX's rules for where a number goes. You can check: `tail
/var/log/asterisk/messages` has no `Dial` line (the dial-plan step that would call bob), and bob's
link saw nothing.

Why so fast? Negotiating the media is the first thing Asterisk does with an INVITE. RFC 3264 §6.1
leaves it no choice: with no format in common, the session is rejected.

The 488 also doesn't say what the PBX *would* accept. Its body is empty (`Content-Length: 0`). RFC
3261 §21.4.26 says it MAY carry an SDP listing what the server supports, but Asterisk leaves that
out. So the only way to learn the PBX's list is to look at its configuration, as you did.

`telephone-event` doesn't rescue the call. It carries keypad digits, not voice, so a stream with
only that in common still has no voice codec.

A real phone would show "call failed" with no hint why. The 488 is your first clue. The SDP in the
INVITE, next to the endpoint's `allow` list, is the proof.

```quiz
question: "alice's INVITE is refused with 488. Where is the mismatch?"
choices:
  - text: "alice offered only PCMA, and the PBX allows only ulaw for 1001"
    correct: true
    why: "The answerer must pick a format from the offer. With none it allows, RFC 3264 §6.1 rejects the session, and SIP says so with 488."
  - text: "bob's phone doesn't support PCMA"
    why: "bob was never asked: the PBX refused alice's leg before it placed any call to bob."
  - text: "alice's password is wrong"
    why: "That would be a 401 or 403 to the second INVITE. Here the second INVITE got 100 Trying, so it was authenticated."
```

```quiz
question: "Which payload type numbers in alice's offer could the PBX have answered with to make a call?"
choices:
  - text: "Only 8 (PCMA), and only if it allowed alaw"
    correct: true
    why: "8 is the only voice format offered. 120 is telephone-event, which carries digits, not sound."
  - text: "Any number, as long as it says which codec it means in its answer"
    why: "The answer has to choose from the offer. A codec the offerer didn't list is one it can't receive."
  - text: "0 (PCMU), because the PBX prefers it"
    why: "alice didn't offer 0. The PBX's preference counts only among formats in the offer."
```

## Part 2 — The PBX translates

### The idea

The quickest fix is on the PBX, because you don't have to touch the phone. Let alice's leg use
A-law too.

bob's endpoint still allows only µ-law, so the PBX's call to bob will use PCMU. The PBX then holds
two legs with different codecs, and it has to translate between them. Asterisk has a direct
translator between the two G.711 laws (`codec_a_mu`). It can also show what each translation costs,
with `core show translation`.

**Task 2.** Let the PBX accept A-law on alice's leg only. Add `allow=alaw` to the `[1001](phone)`
section. That section takes its settings from the `[phone]` template, which has `allow=ulaw`; a
second `allow` line adds to the list rather than replacing it. Then reload Asterisk's SIP stack:

```bash on:pbx
grep -q '^allow=alaw$' /etc/asterisk/pjsip.conf || sed -i '/^\[1001\](phone)/a allow=alaw' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "pjsip show endpoint 1001" | grep -E "^ allow  "
```

| Part | What it does |
|---|---|
| `grep -q '^allow=alaw$' …` | Checks, quietly (`-q`), whether the file already has the line `allow=alaw`. |
| `\|\|` | Runs the next command only if the check failed, so running the task twice doesn't add the line twice. |
| `sed -i '/^\[1001\](phone)/a allow=alaw' …` | Edits the file in place (`-i`): after (`a`) the line `[1001](phone)`, add the line `allow=alaw`. |
| `module reload res_pjsip.so` | Makes PJSIP, the SIP stack Asterisk uses, read `pjsip.conf` again. |
| `pjsip show endpoint 1001 …` | Shows the allow list again. It should now list both `ulaw` and `alaw`. |

**Predict:** in the capture on the `pbx`–`r1` link, which payload type will alice's RTP carry, and
which will bob's?

Run **alice calls bob for 15 seconds**. While it is up, run **What is the PBX doing with the
call?** Or, on `pbx` during the call:

```bash on:pbx
for c in $(asterisk -rx "core show channels concise" | cut -d! -f1); do asterisk -rx "core show channel $c" | grep -E "^ *(Name|NativeFormats|WriteTranscode|ReadTranscode):"; done
asterisk -rx "bridge show all"
```

In Asterisk, each leg of a call is a **channel**, and a **bridge** joins two channels together.

| Part | What it does |
|---|---|
| `core show channels concise` | One line per channel, fields separated by `!`. |
| `cut -d! -f1` | Keeps the first `!`-separated field: the channel's name. |
| `for c in …; do …; done` | Runs the command inside once for each channel name. |
| `core show channel $c` | The full details of one channel. |
| `grep -E "^ *(Name\|NativeFormats\|…):"` | Keeps only the four lines about the channel's name and codecs. |
| `bridge show all` | Every bridge, with how it moves the voice between its channels. |

### What happened

```show
title: Two legs, two codecs
text: Step through the call you just made, now that the PBX allows alaw for alice. The table follows what core show channel reports.
simplifies: The 401 challenge and 100 Trying are left out; one packet stands for each 50-per-second stream.
tables:
  "pbx: channels":
    columns: [channel, native format, translates]
    rows: []
simulate:
  - caption: alice offers PCMA (8) again. This time 1001's allow list contains alaw, so the PBX can accept the leg.
    send:
      - path: [alice, r1, pbx]
        label: INVITE (offer 8 120)
        color: "#1c7ed6"
        pdu: {proto: SDP offer in INVITE, m=: audio 4006 RTP/AVP 8 120}
    tables: {"pbx: channels": {set: [[PJSIP/1001, alaw, "-"]]}}
  - caption: Before answering alice, the PBX calls bob. His endpoint allows only ulaw, so the PBX offers PCMU (0), with its own number for telephone-event, 101.
    send:
      - path: [pbx, r1, bob]
        label: INVITE (offer 0 101)
        color: "#1c7ed6"
        pdu: {proto: SDP offer in INVITE, c=: IN IP4 10.0.10.10, m=: audio 10060 RTP/AVP 0 101}
      - path: [bob, r1, pbx]
        label: 200 OK (answer 0 101)
        color: "#2b8a3e"
        at: 0.9
    tables: {"pbx: channels": {set: [[PJSIP/1002, ulaw, "-"]]}}
  - caption: The PBX answers alice with PCMA, keeping her number 120 for telephone-event as RFC 3264 asks.
    send:
      - path: [pbx, r1, alice]
        label: 200 OK (answer 8 120)
        color: "#2b8a3e"
        pdu: {proto: SDP answer in 200 OK, c=: IN IP4 10.0.10.10, m=: audio 10092 RTP/AVP 8 120}
  - caption: "The call is up, with a different codec on each leg. alice's A-law packets arrive at the PBX, which decodes each one and encodes it again as µ-law for bob, and the other way for bob's voice. The translates column shows the conversion on the way out to each phone."
    send:
      - {path: [alice, r1, pbx], label: "RTP PT 8", color: "#e8590c"}
      - {path: [pbx, r1, bob], label: "RTP PT 0", color: "#e8590c", at: 1.4}
      - {path: [bob, r1, pbx], label: "RTP PT 0", color: "#c2255c", at: 0.2}
      - {path: [pbx, r1, alice], label: "RTP PT 8", color: "#c2255c", at: 1.6}
    tables:
      "pbx: channels":
        set:
          - [PJSIP/1001, alaw, "ulaw → alaw"]
          - [PJSIP/1002, ulaw, "alaw → ulaw"]
```

The call now works. The SDP, measured on the `pbx`–`r1` link:

```text
alice → pbx   INVITE   m=audio 4006 RTP/AVP 8 120
pbx → bob     INVITE   m=audio 10060 RTP/AVP 0 101    a=rtpmap:0 PCMU/8000  a=rtpmap:101 telephone-event/8000
bob → pbx     200 OK   m=audio 4000 RTP/AVP 0 101
pbx → alice   200 OK   m=audio 10092 RTP/AVP 8 120    a=rtpmap:8 PCMA/8000  a=ptime:20
```

Two things stand out:

- **The PBX wrote its own offer to bob.** It didn't pass alice's offer through. It built a new one
  from bob's `allow` list, so it holds only PCMU.
- **Digit numbers differ per leg.** In its answer to alice, the PBX reused her number, 120, for
  telephone-event (RFC 3264 §6.1). On bob's leg it used its own, 101. Dynamic numbers belong to one
  leg; nothing requires them to match across a B2BUA.

(`a=ptime:20` in the answer means 20 ms of audio per packet, RFC 8866.)

And the PBX's channels, during the call:

```text
  NativeFormats: (alaw)                     PJSIP/1001 (alice)
 WriteTranscode: Yes (ulaw@8000)->(alaw@8000)
  ReadTranscode: No
  NativeFormats: (ulaw)                     PJSIP/1002 (bob)
 WriteTranscode: Yes (alaw@8000)->(ulaw@8000)
  ReadTranscode: No
Bridge-ID                            Chans Type            Technology      Duration
b2f894cc-0349-491e-924e-58febf400207     2 basic           simple_bridge   00:00:03
```

| Field | What it means here |
|---|---|
| `NativeFormats` | The codec the channel speaks with its phone: `alaw` towards alice, `ulaw` towards bob. |
| `WriteTranscode: Yes (ulaw@8000)->(alaw@8000)` | Audio written out to alice's channel is converted from µ-law to A-law, both at 8000 Hz. |
| `ReadTranscode: No` | Audio read in from the phone is taken in its own format, unconverted. |
| `Chans 2` | The bridge joins two channels, alice's and bob's. |
| `Technology simple_bridge` | How the bridge moves the voice: through Asterisk itself. |

So each channel reads its own native format and translates on the way *out*. What's written to
alice is converted from bob's µ-law to A-law.

The bridge technology is the telling part. In `voip-sip-registration-and-first-call` it was
`native_rtp`. A native RTP bridge forwards packets untouched, which is impossible when the two legs
speak different codecs. With `simple_bridge`, every packet goes up into Asterisk to be decoded and
encoded again.

```show
title: Two legs, two codecs, as the PBX prints them
text: Step through what the PBX printed about its two channels and the bridge, during the call above.
simplifies: "The command is the loop above, shortened to its core: it runs once per channel, and grep keeps the codec lines. The Name lines are left out."
scene:
  type: terminal
  host: "root@pbx"
  prompt: "#"
  from: "this lab's run, Asterisk 20 core show channel and bridge show all during the call"
simulate:
  - caption: "alice's leg, channel PJSIP/1001. It talks to her phone in A-law (alaw). Sound going out to her is turned from µ-law into A-law first: that is the translation."
    run:
      cmd: asterisk -rx "core show channel $c"
      out: |2
          NativeFormats: (alaw)
         WriteTranscode: Yes (ulaw@8000)->(alaw@8000)
          ReadTranscode: No
      hl: {"NativeFormats: (alaw)": info, "WriteTranscode: Yes (ulaw@8000)->(alaw@8000)": warn}
  - caption: "bob's leg, PJSIP/1002, is the mirror image. It talks µ-law (ulaw) to his phone, and A-law sound from alice is turned into µ-law on the way out. Nothing is converted on the way in (ReadTranscode: No)."
    run:
      out: |2
          NativeFormats: (ulaw)
         WriteTranscode: Yes (alaw@8000)->(ulaw@8000)
          ReadTranscode: No
      hl: {"NativeFormats: (ulaw)": info, "WriteTranscode: Yes (alaw@8000)->(ulaw@8000)": warn}
  - caption: "The bridge joins the two channels. Its technology is simple_bridge: every packet goes through Asterisk to be converted. With one codec on both legs it would be native_rtp, packets passed on untouched."
    run:
      cmd: asterisk -rx "bridge show all"
      out: |
        Bridge-ID                            Chans Type            Technology      Duration
        b2f894cc-0349-491e-924e-58febf400207     2 basic           simple_bridge   00:00:03
      hl: {"simple_bridge": warn}
```

What does that cost? `core show translation paths alaw` lists the chain for each target:

```text
	alaw:8000        To ulaw:8000       : (alaw@8000)->(ulaw@8000)
	alaw:8000        To gsm:8000        : (alaw@8000)->(slin@8000)->(gsm@8000)
```

A-law to µ-law is one step, a table lookup per byte. To most other codecs Asterisk goes through
`slin` (signed linear, raw 16-bit samples) first: two steps.

`core show translation` prints a cost for every pair: 9150 for alaw to ulaw here, 15000 for alaw to
gsm. Lower is cheaper, and Asterisk picks the cheapest path.

For one call that's nothing. For hundreds of calls through one PBX, transcoding costs CPU (central
processing unit) time and adds a little delay. Between lossy codecs, it also loses quality at every
step. That's why it's the fallback, not the plan.

```quiz
question: "During the transcoded call, which codec do alice's RTP packets carry on the alice–r1 link?"
choices:
  - text: "PCMA, payload type 8, in both directions"
    correct: true
    why: "alice's leg was negotiated with PCMA. The PBX converts bob's µ-law into A-law before it sends to her."
  - text: "PCMU, payload type 0, because bob's endpoint allows only ulaw"
    why: "bob's limit applies to bob's leg. Each leg of a B2BUA has its own negotiation and its own codec."
  - text: "PCMA towards the PBX, PCMU back"
    why: "Then alice's phone would receive a format she never offered. RFC 3264 lets each side send only what the other listed."
```

```quiz
question: "Why does the bridge show `simple_bridge` now, not `native_rtp`?"
choices:
  - text: "The two legs use different codecs, so Asterisk has to decode and re-encode every packet itself"
    correct: true
    why: "A native RTP bridge only relays packets between the legs. Different codecs need the frames inside Asterisk, where the translator runs."
  - text: "alice's phone is in a different subnet from bob's"
    why: "They were in different subnets in the first lab too, where the bridge was native_rtp. Addresses don't decide the bridge type."
  - text: "Asterisk always uses simple_bridge for G.711"
    why: "The first lab bridged two G.711 µ-law legs with native_rtp. Same codec on both legs is what allows it."
```

## Part 3 — A codec both phones share: G.722 end to end

### The idea

The better fix is no translation at all: one codec the whole way. While we're at it, pick a better
one. Both phones support G.722, and so does the PBX (`codec_g722`).

That takes two changes. The PBX must allow G.722, first in the list, for both phones. And alice's
phone must have G.722 switched back on.

**Task 3.** Allow G.722 first for every phone on the PBX, then enable it on alice's phone.

```bash on:pbx
sed -i 's/^allow=ulaw$/allow=g722,ulaw/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "pjsip show endpoint 1001" | grep -E "^ allow  "
```

| Part | What it does |
|---|---|
| `sed -i 's/^allow=ulaw$/allow=g722,ulaw/' …` | Replaces (`s/old/new/`) the line `allow=ulaw` with `allow=g722,ulaw`. That line is in the `[phone]` template, so the change reaches both phones, with G.722 first. Your `allow=alaw` from Task 2 stays. |
| `module reload …`, `pjsip show endpoint …` | Reload and check, as in Task 2. |

On alice, remove the line that disables G.722 and add it after PCMA, then restart the phone. In
pjsua, the codec added last gets the highest priority, so G.722 goes to the top of alice's offer.

```bash on:alice
sed -i '/^--dis-codec G722$/d' /etc/pyite/phone.cfg
grep -q '^--add-codec G722$' /etc/pyite/phone.cfg || echo '--add-codec G722' >> /etc/pyite/phone.cfg
phone restart
phone cli "audio codec" | head -2
```

| Part | What it does |
|---|---|
| `sed -i '/^--dis-codec G722$/d' …` | Deletes (`d`) the line `--dis-codec G722`, which switched G.722 off. |
| `grep -q … \|\| echo '--add-codec G722' >> …` | If the file doesn't already have `--add-codec G722`, appends it (`>>`) at the end. |
| `phone restart` | Stops and starts pjsua so it reads its configuration again. |
| `phone cli "audio codec" \| head -2` | Asks the phone for its audio codec list; `head -2` keeps the first two lines. |

**Predict:** which bridge technology will `bridge show all` report now, and will either channel
say `WriteTranscode: Yes`?

Capture on the `alice`–`r1` link with the **Voice** preset, which shows the signaling and the
voice packets together. Run **alice calls bob for 15 seconds** and **What is the PBX doing with the
call?** again.

```show
title: Wideband voice, live
text: Press ▶ Live, then call bob from alice. The RTP should now say `G722`.
live:
  link: alice:eth1
  filter: Voice
  match: INVITE|UPDATE|G722|200
```

### What happened

```show
title: One codec, end to end
text: Step through the call you just made, with G.722 allowed on both legs. Watch the payload type and the bridge.
simplifies: The 401 challenge, 100 Trying and alice's `UPDATE` are left out; one packet stands for each stream.
start:
  ports: {"pbx:eth1": {text: native_rtp, tone: muted}}
simulate:
  - caption: alice now offers G.722 first (payload type 9), then PCMA.
    send:
      - path: [alice, r1, pbx]
        label: INVITE (offer 9 8 120)
        color: "#1c7ed6"
        pdu: {proto: SDP offer in INVITE, m=: audio 4000 RTP/AVP 9 8 120, rtpmap: "9 G722/8000"}
  - caption: The PBX offers bob G.722 first too, and bob, who offers everything, answers with it.
    send:
      - {path: [pbx, r1, bob], label: INVITE (offer 9 0 101), color: "#1c7ed6"}
      - {path: [bob, r1, pbx], label: 200 OK (answer 9 101), color: "#2b8a3e", at: 0.9}
  - caption: The PBX answers alice with G.722. Both legs speak the same codec, so no translation is needed, and the bridge can be native_rtp.
    send:
      - {path: [pbx, r1, alice], label: 200 OK (answer 9 …), color: "#2b8a3e"}
    ports: {"pbx:eth1": {text: native_rtp, tone: ok}}
  - caption: "G.722 packets run both ways and the PBX relays them as they are. 20 ms of G.722 is 160 bytes, the same size as G.711. The end result: wideband voice, and no decoding on the PBX."
    send:
      - {path: [alice, r1, pbx], label: "RTP PT 9", color: "#e8590c", pdu: {proto: RTP, payload type: 9 G722, payload: 160 bytes, timestamp step: 160}}
      - {path: [pbx, r1, bob], label: "RTP PT 9", color: "#e8590c", at: 1.4}
```

The call came up in G.722, but with one extra step in the middle.

Measured in this lab, alice offered `9 8 120`, and the PBX's answer listed `9 8 120` too: G.722
first, but PCMA still allowed. pjsua then sent an `UPDATE`, a SIP request that changes a call's
session (RFC 3311), with a new offer of just `9 120`. The PBX accepted.

Why? pjsua's `lock_codec` setting, on by default: "If remote sends SDP answer containing more than
one format or codec in the media line, send re-INVITE or `UPDATE` with just one codec"
(`pjsua.h`). RFC 3264 §7 only says the offerer SHOULD send with the first format of the answer. The
`UPDATE` makes the choice explicit for both sides.

On the PBX:

```text
  NativeFormats: (g722)          WriteTranscode: No     ReadTranscode: No      (both channels)
0f521061-d87a-4e97-ade9-c408f478dfab     2 basic           native_rtp      00:00:04
```

Both channels speak `g722` and neither transcodes. The bridge is `native_rtp` again: same codec on
both legs, so the packets are relayed untouched.

The RTP from the PBX to alice, as `tcpdump -T rtp` shows it:

```text
10.0.10.10.10030 > 10.0.1.11.4002: udp/rtp 160 c9  2733 32960
10.0.10.10.10030 > 10.0.1.11.4002: udp/rtp 160 c9  2734 33120
```

| Field | Value | What it means |
|---|---|---|
| source > destination | `10.0.10.10.10030 > 10.0.1.11.4002` | From the PBX, port 10030, to alice, port 4002 (address, then port). |
| `udp/rtp` | | `-T rtp` told tcpdump to decode the UDP packets as RTP. |
| payload size | `160` | 160 bytes of voice. |
| payload type | `c9` | Payload type 9: G.722. |
| sequence number | `2733`, `2734` | Goes up by one per packet. |
| timestamp | `32960`, `33120` | Goes up by 160 per packet. |

160 bytes of voice every 20 ms is 64 kbit/s, the same as G.711, so the packets are the same size.

Now look at the **timestamp**. It grows by 160 per 20 ms packet. That is an 8000 Hz clock, though
G.722 samples at 16000 Hz. This is the quirk from the Concepts. RFC 3551 §4.5.2 keeps the clock rate
at 8000 Hz for G.722 because RFC 1890 "erroneously assigned" it, and every device has followed it
since. The SDP says it too: `a=rtpmap:9 G722/8000`.

The A-law fix from Task 2 is still in place. If alice's phone ever offers only PCMA again, the PBX
transcodes instead of refusing. Matching codecs is the plan; transcoding is the safety net.

```quiz
question: "alice offers `9 8 120` and bob offers `9 0 101` (via the PBX). Why is there no transcoding now?"
choices:
  - text: "Both legs negotiated G.722, so the PBX can relay packets without decoding them"
    correct: true
    why: "Each leg picked the first codec both sides allow. That was G.722 on both, so the bridge went back to native_rtp."
  - text: "G.722 can't be transcoded"
    why: "Asterisk has codec_g722 and can translate it (it is in core show translation). It just doesn't need to here."
  - text: "The PBX stopped allowing PCMA for alice"
    why: "allow=alaw from Task 2 is still there. G.722 won because it is first in both phones' offers and in the PBX's list."
```

```quiz
question: "G.722 samples 16000 times a second. Why does the RTP timestamp grow by only 160 every 20 ms?"
choices:
  - text: "RFC 3551 fixes G.722's RTP clock at 8000 Hz, a historical mistake kept for compatibility"
    correct: true
    why: "20 ms at 8000 Hz is 160 ticks. The real sampling rate is 16000 Hz, but the payload format's clock rate was assigned as 8000 and never changed."
  - text: "The phone falls back to narrowband audio"
    why: "The packets carry G.722 (payload type 9). The timestamp is a clock count, not a measure of audio bandwidth."
  - text: "Half the packets are lost"
    why: "The sequence numbers go up by one per packet with no gaps. The step is a property of the clock rate."
```

## Security lens

- **Codec downgrade.** Whoever can change an SDP offer in flight can strip the good codecs, or force
  one the PBX must transcode, costing CPU on every call. Here SIP is plain UDP on the LAN (local area
  network), so anyone on alice's LAN could rewrite it. SIP over TLS (Transport Layer Security,
  `voip-secure`) stops that.
- **Transcoding as a denial of service.** A flood of calls that all need transcoding uses up the
  PBX's CPU long before its call limit. Watch `core show channels` and the share of channels with
  `WriteTranscode: Yes`. Limit calls per endpoint, and keep codecs matched.
- **The 488 tells a scanner something.** A refusal for media reasons proves the INVITE got past
  authentication. Treat repeated 488s from one source in `/var/log/asterisk/messages` as worth a
  look, not just noise.
- **Allow lists are policy.** `allow=` is the PBX deciding what it accepts. Keep it short and
  explicit per endpoint, rather than allowing everything "to make calls work".

## Summary

- A codec turns sound into bytes and back, and two phones can talk only if they use the same one.
- In the offer/answer model, the caller lists its codecs in order of preference and the other side picks from that list. With no format in common, a SIP call is refused with 488 Not Acceptable Here.
- You saw that refusal in a capture. The 488 did not say what the PBX would accept, so the proof was the offer's SDP next to the phone's allow list in the PBX's configuration.
- A PBX that is a back-to-back user agent negotiates twice, once per leg, so the two legs can end up with different codecs.
- When they do, the PBX transcodes every packet. That costs CPU time and a little delay, and between lossy codecs it costs quality.
- With G.722 on both phones and the PBX, both legs used the same codec, and the PBX relayed the packets untouched.
- G.722 samples 16000 times a second, but its RTP timestamp runs on an 8000 Hz clock.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Codec | The method that turns sound into bytes and back | A codec, and why there are so many |
| G.711 | The phone network's own codec, 64 kbit/s, in µ-law and A-law flavors | A codec, and why there are so many |
| Payload type | The number in each RTP packet that says which codec the voice is in | Payload types: a number for each codec |
| Dynamic payload type | A number from 96 to 127 that gets its meaning from the call's SDP | Payload types: a number for each codec |
| Wideband | Voice with a wider range of sound than G.711; G.722 carries up to 7 kHz | Payload types: a number for each codec |
| Offer/answer | The rules by which one side lists its formats and the other picks | Offer and answer |
| 488 Not Acceptable Here | The SIP response that refuses a call with no usable media | Offer and answer; Part 1 |
| Back-to-back user agent (B2BUA) | A device that ends one call and places another, as Asterisk does | A PBX negotiates twice |
| Leg | One of the separate calls that meet at the PBX | A PBX negotiates twice |
| Transcoding | Decoding packets from one leg and encoding them again for the other | A PBX negotiates twice; Part 2 |
| Native RTP bridge | A bridge that forwards packets untouched, possible when both legs share a codec | Parts 2 and 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-media-codec-negotiation
```

## Further consideration

1. The office now adds a trunk to a carrier that sends only G.729, which Asterisk here can't
   decode. What would a call from the carrier to bob get, and where would you see it?
2. With direct media on (`direct_media=yes`), could Asterisk still transcode between alice and bob?
   What would it do when their codecs differ?

## Reference

- [RFC 3264 §5.1, §6.1, §7](https://www.rfc-editor.org/rfc/rfc3264.html): the offer/answer model: preference order, rejecting with no format in common, reusing payload type numbers, which format the offerer sends (Parts 1–3)
- J. Rosenberg and H. Schulzrinne, ["An Offer/Answer Model with the Session Description Protocol (SDP)", RFC 3264](https://www.rfc-editor.org/rfc/rfc3264.html), June 2002: §1 SDP first conceived for multicast sessions on the Mbone, why unicast needs agreement; §6 same number of m= lines so streams match by order; §6.1 keep the offer's order so the same codec is used both ways (Concepts)
- [RFC 8866](https://www.rfc-editor.org/rfc/rfc8866.html): SDP: `m=`, `c=`, `a=rtpmap`, `a=ptime` (Parts 1–3)
- [RFC 3261 §21.4.26](https://www.rfc-editor.org/rfc/rfc3261.html#section-21.4.26): 488 Not Acceptable Here (Part 1)
- [RFC 3551 §3, §4.5.2, §4.5.14, Table 4](https://www.rfc-editor.org/rfc/rfc3551.html): static payload types 0, 8 and 9, dynamic 96–127, G.722's 8000 Hz RTP clock, PCMA and PCMU (Concepts, Part 3)
- [ITU-T G.711](https://www.itu.int/rec/T-REC-G.711) and [ITU-T G.722](https://www.itu.int/rec/T-REC-G.722): the codecs (Concepts)
- [RFC 3311](https://www.rfc-editor.org/rfc/rfc3311.html): the SIP `UPDATE` method (Part 3)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `allow`, `disallow`, `codec_prefs_incoming_offer` (Parts 1–3)
- [pjsua source and usage](https://github.com/pjsip/pjproject/tree/master/pjsip-apps/src/pjsua): the phone; `--add-codec`, `--dis-codec` (Part 3)
- [pjsua-lib `pjsua.h` (pjproject 2.14.1)](https://github.com/pjsip/pjproject/blob/2.14.1/pjsip/include/pjsua-lib/pjsua.h): `lock_codec`, the `UPDATE` after a multi-codec answer (Part 3)
