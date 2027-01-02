# Hold and resume: a re-INVITE

## Introduction

**Where we are.** This series, *SIP call flow, message by message*, follows what a Session
Initiation Protocol (SIP) call does between "hello" and "goodbye". Its first lab,
`voip-call-flow-ringing-and-cancel`, made a phone ring and showed the ways a call can end before
anyone answers. Now the call is up, and someone wants to change it.

**The problem.** Putting a call on hold means stopping the audio for a while without hanging up,
and later starting it again. The two phones have to agree on that change inside the call that
already exists, and neither side should lose the call if the change is refused.

**Where it came from.** SIP's answer is to send the call's `INVITE` again, a re-INVITE, with a new
description of the audio. How that description says "on hold" changed over time. SIP's first
standard, RFC 2543 of March 1999 (Request for Comments, the Internet's numbered standards), did it
with a dead address, `0.0.0.0`. The offer/answer rules of RFC 3264, June 2002, replaced that with a
direction on each media line, and the Concepts section explains why
([RFC 3264 §8.4](https://www.rfc-editor.org/rfc/rfc3264.html#section-8.4)).

**Where this lab fits.** It is the second of three labs in the call-flow series of the Internet Protocol (IP) telephony
module, after `voip-call-flow-ringing-and-cancel` and before `voip-call-flow-transfer`. The
readings `voip-reading-sip-call-flow` and `voip-reading-sdp-and-rtp` cover re-INVITE and SDP (the
Session Description Protocol) in theory.

## Before you start

- `voip-call-flow-ringing-and-cancel`: provisional and final responses, dialogs, the two legs of a call through the PBX (private branch exchange).

## Scenario

bob's phone now rings like a real one. Next, alice wants to put a call on hold while she checks
something, and take it back afterwards.

You'll see that hold is not a special message at all. It's the same INVITE that set the call up, sent
again inside the call with one line of its media description changed. Then you'll find out what the held
phone hears, and fix it.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua), rings until answered | `10.0.2.12/24`, gateway `10.0.2.1` |
| `carol` | desk phone, extension 1003 (pjsua), answers at once | `10.0.3.13/24`, gateway `10.0.3.1` |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 → alice; eth3 → bob; eth4 → carol |
| `pbx` | Asterisk 20 PBX | `10.0.10.10/24`, gateway `10.0.10.1` |

This lab calls carol, whose phone still answers at once, so you don't have to answer by hand.

### What's real here

The SIP (Session Initiation Protocol) messages and the voice packets are real; Asterisk is the PBX
software many offices run. What stands in for the real world:

- **The phones are programs.** Each phone node runs `pjsua`, a command-line phone from the open-source
  pjproject, with no speaker or microphone. Instead of a voice, each plays a test tone into its calls:
  alice 440 Hz, bob 660 Hz, carol 880 Hz. That makes it easy to tell whose audio is whose.
- **Hold is a command, not a button.** A desk phone has a hold key; here you type
  `phone cli "call hold"`. The phone then sends exactly what a desk phone would.
- **Everything runs on one computer**, so the gaps between messages are tiny.

The `show` cards animate the same exchanges, and each lists what it leaves out.

### Your tools

`phone cli "call hold"` on a phone puts its current call on hold, and `phone cli "call reinvite"` takes it
off hold. `phone cli` passes one command to pjsua's own command line. `phone call 1003` calls carol and
`phone hangup` hangs up.

Capture on the `alice`–`r1` link with the **SIP** preset. Task 1 writes an answer into
`/root/answers/hold-direction` on `alice`; Task 2 changes the PBX.

## Concepts for this lab

The readings `voip-reading-sip-call-flow` and `voip-reading-sdp-and-rtp` explain these in depth.

### SDP: how two phones agree on the audio

SIP sets a call up, but the audio itself travels separately, in RTP (Real-time Transport Protocol)
packets. To agree where those packets go, the INVITE carries a short text description in SDP (Session
Description Protocol): "send my audio to this address and port, in one of these codecs".

This works as an **offer** and an **answer** (RFC 3264, Request for Comments 3264). One side offers a description; the other answers
with its own, picking from what was offered. The `200 OK` to alice's INVITE carries the PBX's answer.

### A re-INVITE changes a call that already exists

Once a dialog is up, either side can send another INVITE inside it, a **re-INVITE** (RFC 3261 §14;
RFC 3261 is the SIP standard). It's like calling someone back on the same line to say
"let's change something", without hanging up.

A re-INVITE carries the same Call-ID and tags as the dialog, which is how the other side knows it belongs
to this call. It has the next CSeq number and a new SDP offer. If the other side accepts, the new
description replaces the old one; if it refuses, the call carries on as before.

A re-INVITE can move the media to another address or change the codec. Here it changes which way the
media flows.

Both sides may try a re-INVITE at the same moment, for example two people pressing hold at once.
Each side then refuses the other's INVITE with 491 Request Pending, and waits a random time before
trying again: between 2.1 and 4 seconds for the side that created the Call-ID, between 0 and 2
seconds for the other ([RFC 3261 §14.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-14.1)).
The two ranges don't overlap, so the two sides retry at different times.

### The direction attributes

Every media line in SDP has a direction (RFC 3264 §5.1, §6.1; RFC 8866 §6.7). Each side speaks for
itself:

| Attribute | Means, from the sender of the SDP |
|---|---|
| `a=sendrecv` | I send and I receive (the default) |
| `a=sendonly` | I'll send, but don't send to me |
| `a=recvonly` | I'll receive, but I won't send |
| `a=inactive` | nothing either way |

The answer mirrors the offer. If alice says "I'll send, don't send to me" (`sendonly`), the PBX replies
"fine, I'll receive and not send" (`recvonly`), or `inactive`.

**Why hold is a direction, not a dead address.** SIP's first version, RFC 2543, put a call on hold by
setting the SDP connection address to 0.0.0.0. RFC 3264 no longer recommends that, for three stated
reasons: it stops RTCP (the RTP Control Protocol, which carries reports on the stream) from being used
on held streams, it doesn't work with IPv6 (Internet Protocol version 6), and it breaks media that runs over a connection.

Every phone must still understand an address of 0.0.0.0 when it receives one, and read it as "send
nothing" ([RFC 3264 §8.4](https://www.rfc-editor.org/rfc/rfc3264.html#section-8.4)).

The same section notes that hold is set separately for each direction, and that a phone receiving a
hold offer should not answer by putting its own side on hold automatically, since some third-party
call control setups break when it does.

### Version numbers in SDP

The `o=` (origin) line of an SDP ends in a session id and a **version**. A new offer in the same session
keeps the id and increases the version by one (RFC 3264 §8). That tells the other side "this is a change",
not a repeat of the old offer.

## Part 1 — Hold is a re-INVITE

### The idea

Holding a call means "stop sending me your voice for now", and usually "play the other person something
else meanwhile".

alice's phone does that by sending a new SDP offer inside the existing dialog. Everything stays the same,
the address, the port and the codecs, except one line: `a=sendonly`. The PBX answers with `a=recvonly`:
"fine, I won't send to you". Taking the call back is another re-INVITE, with `a=sendrecv` again.

```show
title: alice puts carol on hold
text: Step through a hold and a resume on alice's leg. The table tracks what alice's SDP says.
simplifies: Only alice's leg is shown. The digits of the o= version are cut to the last three, and the call's own setup, its 401 challenge and the ACK for the resume are left out.
tables:
  "alice's leg":
    columns: [message, "o= version", alice says]
    rows: [["INVITE (call set up)", "…065", sendrecv]]
simulate:
  - caption: alice presses hold. Her phone sends a re-INVITE in the same dialog, one CSeq higher, with the SDP version one higher and the stream marked sendonly.
    send:
      - path: [alice, r1, pbx]
        label: re-INVITE (hold)
        color: "#e67700"
        pdu: {proto: SIP INVITE, Call-ID: "same as the call", CSeq: "+1 INVITE", "o= version": "+1", "a=": sendonly}
        new: [CSeq, "o= version", "a="]
    tables: {"alice's leg": {set: [["re-INVITE (hold)", "…066", sendonly]]}}
  - caption: The PBX accepts and mirrors the direction, recvonly. alice acknowledges. The call is held; nothing else about it changed.
    send:
      - {path: [pbx, r1, alice], label: 200 OK (recvonly), color: "#2b8a3e", pdu: {proto: SIP 200 OK, "a=": recvonly}}
      - {path: [alice, r1, pbx], label: ACK, color: "#1c7ed6", at: 0.9}
  - caption: alice takes the call back with one more re-INVITE, sendrecv again, and the PBX answers sendrecv.
    send:
      - {path: [alice, r1, pbx], label: re-INVITE (resume), color: "#1c7ed6", pdu: {proto: SIP INVITE, CSeq: "+2 INVITE", "a=": sendrecv}}
      - {path: [pbx, r1, alice], label: 200 OK (sendrecv), color: "#2b8a3e", at: 0.9}
    tables: {"alice's leg": {set: [["re-INVITE (resume)", "…067", sendrecv]]}}
  - caption: The call is back where it started. Three INVITEs, one dialog; each changed only the direction and the version.
```

```show
title: Hold and resume, message by message
text: The same hold and resume as a ladder, with the numbers from one run of this lab. carol is on the right; watch what reaches her.
simplifies: The call's own setup and its 401 challenge are left out, and the o= lines are cut to the version number. The times are seconds into the capture on the alice–r1 link.
scene:
  type: ladder
  parties: [alice, pbx, carol]
  from: "this lab's capture on alice–r1 and pbx–r1, Asterisk 20 and pjsua"
start:
  mark: {carol: {text: in the call, tone: ok}}
simulate:
  - caption: At 3.0011 s alice presses hold. Her phone sends a new INVITE inside the same call (a re-INVITE) to the PBX's Contact address, CSeq 24599. Her SDP version goes up by one and the direction says she will only send (sendonly).
    send:
      - from: alice
        to: pbx
        label: hold, please (re-INVITE)
        pdu: {proto: SIP INVITE, Request-URI: "sip:10.0.10.10:5060", CSeq: 24599 INVITE, "o= version": "4006381066", "a=": sendonly}
        new: [CSeq, "o= version", "a="]
  - caption: The PBX mirrors it and will only receive (recvonly). Its own version is one higher too, and alice acknowledges.
    send:
      - from: pbx
        to: alice
        label: "OK, receive only (200 OK)"
        pdu: {proto: SIP 200 OK, CSeq: 24599 INVITE, "o= version": "4006381068", "a=": recvonly}
      - {from: alice, to: pbx, label: got it (ACK), at: 0.9, pdu: {proto: SIP ACK, CSeq: 24599 ACK}}
    mark: {alice: {text: on hold, tone: warn}}
  - caption: Nothing goes to carol. A capture on the pbx–r1 link showed no re-INVITE on her leg; the PBX decides itself what she hears (Part 2).
    mark: {carol: {text: not told, tone: info}}
  - caption: At 5.0004 s alice takes the call back with CSeq 24600, sending and receiving again (sendrecv). The PBX answers sendrecv and the call is as it was.
    send:
      - from: alice
        to: pbx
        label: take it back (re-INVITE)
        pdu: {proto: SIP INVITE, CSeq: 24600 INVITE, "o= version": "4006381067", "a=": sendrecv}
        new: [CSeq, "o= version", "a="]
      - from: pbx
        to: alice
        label: "OK, both ways (200 OK)"
        at: 0.9
        pdu: {proto: SIP 200 OK, CSeq: 24600 INVITE, "o= version": "4006381069", "a=": sendrecv}
      - {from: alice, to: pbx, label: got it (ACK), at: 1.8}
    mark: {alice: null}
```

### See it

Start a capture on the `alice`–`r1` link with the **SIP** preset. Call carol, put her on hold, then take
her back:

```show
title: Hold and resume, live
text: Press ▶ Live, call 1003 from alice, then hold and resume. Three INVITEs share one Call-ID.
live:
  link: alice:eth1
  filter: udp port 5060
  match: INVITE|200|ACK|BYE
```

```bash on:alice
phone call 1003
```

```bash on:alice
phone cli "call hold"
```

```bash on:alice
phone cli "call reinvite"
```

The capture, one line per message. Each line shows the time, who sent it, the message and its CSeq, and,
for messages that carry SDP, the `o=` line and the direction. Your numbers will differ; the 401 challenge
is trimmed:

```text
0.0006  alice → pbx   INVITE sip:1003@10.0.10.10   CSeq 24598 INVITE   o=- 4006381065 4006381065   a=sendrecv
0.0038  pbx → alice   200 OK                       CSeq 24598 INVITE   o=- 4006381065 4006381067   a=sendrecv
0.0040  alice → pbx   ACK                          CSeq 24598 ACK
3.0011  alice → pbx   INVITE sip:10.0.10.10:5060   CSeq 24599 INVITE   o=- 4006381065 4006381066   a=sendonly
3.0025  pbx → alice   200 OK                       CSeq 24599 INVITE   o=- 4006381065 4006381068   a=recvonly
3.0030  alice → pbx   ACK                          CSeq 24599 ACK
5.0004  alice → pbx   INVITE sip:10.0.10.10:5060   CSeq 24600 INVITE   o=- 4006381065 4006381067   a=sendrecv
5.0012  pbx → alice   200 OK                       CSeq 24600 INVITE   o=- 4006381065 4006381069   a=sendrecv
5.0015  alice → pbx   ACK                          CSeq 24600 ACK
```

Read an `o=` line, for example `o=- 4006381065 4006381066`, field by field (RFC 8866 §5.2):

| Field | Value | Meaning |
|---|---|---|
| username | `-` | none given |
| session id | `4006381065` | stays the same for the whole call |
| version | `4006381066` | goes up by one with each new offer |

(The rest of the line, the sender's address, is trimmed here.)

Two more lines of SDP didn't change in any of alice's three offers:

- `c=IN IP4 10.0.1.11`: the connection address, where alice wants her audio sent (her own address).
- `m=audio 4014 RTP/AVP 0 96 97 98 3 99 8 9 120 121 122`: one audio stream, on alice's port 4014, carried
  in RTP. The numbers are the codecs she offers, each as a *payload type* number. The PBX allows only
  G.711 µ-law (`allow=ulaw` in its configuration), which is payload type 0 (RFC 3551).

**Predict:** while alice holds the call, does her phone stop sending RTP packets to the PBX?

**Task 1.** Find the direction attribute in the SDP of alice's hold re-INVITE (the one at 3.0011) and write
it, the word after `a=`, into `/root/answers/hold-direction` on `alice`. Replace `<direction>` with that
word:

```bash on:alice
echo <direction> > /root/answers/hold-direction
```

Hang up when you're done: `phone hangup`.

### What happened

- **Same dialog, next CSeq.** The hold INVITE (CSeq 24599) and the resume (24600) follow the call's own
  INVITE (24598).
- **Sent to the PBX's address, not the number.** Their Request-URI is `sip:10.0.10.10:5060`, the PBX's
  Contact, the address the PBX gave in its `200 OK`. That's how a request inside a dialog is addressed
  (RFC 3261 §12.2): it goes to the other side's Contact, not to the number dialed.
- **One attribute changed.** Address, port and codec list stayed the same; only `a=sendrecv` became
  `a=sendonly`. The `o=` version went up by one each time (…065, …066, …067), as RFC 3264 §8 requires.
  Holding with `sendonly` is what RFC 3264 §8.4 describes.
- **The PBX mirrored it.** Its answer said `a=recvonly`, then `a=sendrecv` again on resume. Its own `o=`
  version counts up on its side (…067, …068, …069).
- **No challenge this time.** The re-INVITEs weren't answered with `401`. The dialog was already
  authenticated when it was set up: Asterisk challenges the initial INVITE.
- **alice kept sending.** That answers the Predict: `sendonly` means "I send". A capture of RTP on alice's
  link showed her packets flowing to the PBX during the hold, 50 a second.
- **The PBX kept sending too.** Asterisk went on sending carol's audio to alice, even though its answer
  said `recvonly`; alice's phone, which asked for hold, ignores it. RFC 3264 §6.1 says a `recvonly` side
  shouldn't send, so treat that as this PBX's behavior, not the rule.
- **carol's leg saw nothing.** A capture on the `pbx`–`r1` link showed no re-INVITE to carol. The PBX kept
  her leg as it was and decided itself what to play into it. That's Part 2.

```quiz
question: "alice's hold re-INVITE had the same Call-ID as the call. Why does that matter?"
choices:
  - text: "It puts the INVITE inside the existing dialog, so it changes this call instead of starting a new one"
    correct: true
    why: "Call-ID and the two tags identify the dialog. A re-INVITE carries them all, plus the next CSeq."
  - text: "It doesn't: the PBX looks at the SDP only"
    why: "An INVITE without the dialog's identifiers would be a brand new call to carol."
  - text: "Call-IDs must never change during a day"
    why: "Every new call gets a new Call-ID; only requests within one dialog share it."
```

```quiz
question: "alice offered `a=sendonly`. What does the PBX's answer of `a=recvonly` promise?"
choices:
  - text: "The PBX will receive alice's media and shouldn't send any to her"
    correct: true
    why: "Each side's attribute speaks for itself: media may flow only from alice to the PBX. (This Asterisk sent anyway; alice's phone ignored it.)"
  - text: "The PBX will stop receiving from alice"
    why: "That would be sendonly or inactive from the PBX. recvonly says it still receives."
  - text: "The call will be dropped"
    why: "The re-INVITE was accepted with 200 OK; the dialog carries on with a new media direction."
```

## Part 2 — What the held phone hears

### The idea

alice's re-INVITE only changed alice's leg. carol's phone is on another leg. The PBX is a B2BUA
(back-to-back user agent): it ends alice's call and places its own call to carol, and joins the two. So
the PBX decides what carol gets while she waits.

Asterisk's answer is **music on hold**. It stops passing alice's audio to carol and plays a recording into
carol's leg instead (Asterisk's res_musiconhold module). Which recording comes from a *class*, a named
set of files, in `/etc/asterisk/musiconhold.conf`. This PBX has no class at all yet.

```show
title: Who sends what during hold
text: Step through the media on both legs, before and after the PBX has a music-on-hold class.
simplifies: The PBX's 200 OK to the re-INVITE and the RTP alice keeps sending during the hold are left out. The audio is G.711 µ-law, the only codec this PBX allows.
tables:
  "media to carol":
    columns: [moment, carol hears]
    rows: []
simulate:
  - caption: Talking. The PBX relays alice's 440 Hz tone to carol and carol's 880 Hz tone to alice.
    send:
      - {path: [alice, r1, pbx], label: RTP 440 Hz, color: "#1c7ed6"}
      - {path: [pbx, r1, carol], label: RTP 440 Hz, color: "#1c7ed6", at: 0.6}
      - {path: [carol, r1, pbx], label: RTP 880 Hz, color: "#7048e8", at: 0.3}
      - {path: [pbx, r1, alice], label: RTP 880 Hz, color: "#7048e8", at: 0.9}
    tables: {"media to carol": {set: [["talking", "alice's tone"]]}}
  - caption: alice holds. The PBX stops passing her tone to carol and asks for music on hold on carol's leg, but finds no class to play. It keeps sending RTP to carol, 50 packets a second, every payload byte 0xFF, which is silence in G.711 µ-law.
    send:
      - {path: [alice, r1, pbx], label: re-INVITE sendonly, color: "#e67700"}
      - {path: [pbx, r1, carol], label: RTP silence, color: "#868e96", at: 0.6}
    tables: {"media to carol": {set: [["held, no class", "silence (every byte 0xFF)"]]}}
  - caption: After Task 2 gives the PBX a [default] class pointing at Asterisk's recordings, the same hold plays music into carol's leg.
    send:
      - {path: [pbx, r1, carol], label: RTP music, color: "#2b8a3e"}
    tables: {"media to carol": {set: [["held, class default", "music from /var/lib/asterisk/moh"]]}}
  - caption: When alice resumes, the PBX stops the music and passes her tone to carol again. Throughout, the hold only ever touched alice's leg.
    send:
      - {path: [alice, r1, pbx], label: re-INVITE sendrecv, color: "#1c7ed6"}
      - {path: [pbx, r1, carol], label: RTP 440 Hz, color: "#1c7ed6", at: 0.6}
    tables: {"media to carol": {set: [["resumed", "alice's tone"]]}}
```

### See it

**Predict:** this PBX has no music-on-hold class. When alice holds, will carol's phone stop receiving RTP,
or receive something?

Call carol and hold again, then read the end of the PBX's log (`tail -n 5` prints its last five lines):

```bash on:alice
phone call 1003
```

```bash on:alice
phone cli "call hold"
```

```bash on:pbx
tail -n 5 /var/log/asterisk/messages
```

```text
[Dec 16 03:36:35] VERBOSE[248][C-00000004] channel.c: Music class default requested but no musiconhold loaded.
```

The line says: at that time, for this call, Asterisk was asked to play the music class named `default`,
but no music on hold is set up.

On carol's link, the authors looked at one of the PBX's RTP packets during the hold, in hex (with
`tcpdump -X`). After the 12-byte RTP header, the payload is all `ff`, which is silence in G.711 µ-law.
Packets still arrive 50 a second.

Hang up (`phone hangup` on alice). The recordings are already on the PBX, in Asterisk's sounds
directory. List them:

```bash on:pbx
ls /var/lib/asterisk/moh
```

**Task 2.** Give the PBX a music-on-hold class called `default` that plays the files in that directory,
then load it:

```bash on:pbx
cat > /etc/asterisk/musiconhold.conf <<'CONF'
[default]
mode=files
directory=moh
CONF
asterisk -rx "moh reload"
asterisk -rx "moh show classes"
```

| Part | Meaning |
|---|---|
| `cat > … <<'CONF'` … `CONF` | write the lines between the two `CONF` markers into `musiconhold.conf`, replacing what was there |
| `[default]` | the class's name; `default` is the one Asterisk asked for in the log above |
| `mode=files` | play sound files from a directory, one after another |
| `directory=moh` | the directory, relative to Asterisk's sounds path `/var/lib/asterisk`, so `/var/lib/asterisk/moh` |
| `moh reload` | read `musiconhold.conf` again, without restarting Asterisk |
| `moh show classes` | list the classes Asterisk has loaded; `default` should be there |

Call carol and hold once more. The log now says the music started, on carol's channel:

```text
[Dec 16 03:37:29] VERBOSE[278][C-00000007] res_musiconhold.c: Started music on hold, class 'default', on channel 'PJSIP/1003-0000000e'
[Dec 16 03:37:31] VERBOSE[278][C-00000007] res_musiconhold.c: Stopped music on hold on PJSIP/1003-0000000e
```

`PJSIP/1003-0000000e` is carol's channel, Asterisk's word for one leg: the SIP driver, carol's endpoint
`1003`, and a running number. The second line is from the resume, `phone cli "call reinvite"`. The payload
on carol's link is no longer a block of `ff` bytes: it's encoded music.

### What happened

- **Hold asks for music on the other leg.** When alice's hold re-INVITE arrived, Asterisk asked for the
  `default` music class on carol's channel (`PJSIP/1003-…`).
- **With no class, silence.** That answers the Predict. Asterisk logged the missing class and fed carol
  silence. The RTP stream never stopped, so carol's phone saw no gap, just nothing to hear.
- **A class is just a list of files.** `mode=files` with `directory=moh` plays the sound files (WAV,
  Waveform Audio File Format) in `/var/lib/asterisk/moh` in turn. `moh reload` read the file again
  without a restart, so the next hold found the class.
- **Resume stops it.** alice's `sendrecv` re-INVITE ended the music, and the PBX passed alice's tone to
  carol again.

```quiz
question: "alice put the call on hold. Which leg did the PBX play music into?"
choices:
  - text: "carol's: the held party hears the music; alice's leg is the one that asked for hold"
    correct: true
    why: "The log names carol's channel (PJSIP/1003-…). alice chose sendonly so the PBX stops sending to her."
  - text: "alice's, so she knows the call is held"
    why: "The PBX answered alice with recvonly: it promised not to send to her."
  - text: "Both legs"
    why: "Only the held party waits. The phone that pressed hold is busy elsewhere."
```

## Security lens

- A re-INVITE can move a call's media to any address in its SDP. Someone who can inject a request into
  the dialog could redirect the audio to a machine of their own. They need the dialog's Call-ID, tags and
  the next CSeq, all readable on this plain-UDP (User Datagram Protocol) LAN (local area network).
- Asterisk checks that a re-INVITE comes from the endpoint the dialog belongs to and challenges it like
  any INVITE. `pjsip set logger on` on `pbx` shows every re-INVITE and its source.
- Music on hold plays files from disk. Keep `directory=` on a path only the PBX can write, or callers may
  hear whatever someone drops there.
- Encrypting signaling with SIP over TLS (Transport Layer Security), in `voip-reading-sip-security`,
  hides the dialog identifiers an injected re-INVITE needs.

## Summary

- Hold has no message of its own. It is an INVITE sent again inside the call, with one line of the
  media description changed.
- You held a call and took it back, and saw three INVITEs share one Call-ID while the CSeq and the
  SDP version went up by one each time.
- A direction attribute speaks for the side that sends it. An offer to send only is answered with
  receive only.
- The old way of holding, an address of 0.0.0.0, still has to be understood but is no longer
  recommended.
- Only the leg of the phone that pressed hold carries the change. The PBX decides by itself what the
  held phone hears.
- You gave the PBX a music-on-hold class. Before that, the held phone received a steady stream of
  silence.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Re-INVITE | an INVITE inside an existing dialog, to change the call | A re-INVITE changes a call that already exists |
| Offer and answer | the pair of descriptions that agree on the media | SDP: how two phones agree on the audio |
| Direction attribute | the SDP line that says who sends and who receives | The direction attributes |
| Send only, receive only | the two directions used by a hold and its answer | The direction attributes; Part 1 |
| SDP version | the number that goes up by one with each new offer | Version numbers in SDP |
| Request Pending | the 491 answer when both sides change the call at once | A re-INVITE changes a call that already exists |
| Music on hold | the recording the PBX plays to the held phone | Part 2 |
| Music class | a named set of recordings | Part 2 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-call-flow-hold
```

## Further consideration

1. Some phones hold with `a=inactive` instead of `a=sendonly`. What can't the PBX do then that it could
   with `sendonly`?
2. With direct media (the first SIP lab, Part 4), the phones send RTP to each other. Who would play music
   on hold then, and what must the PBX do first?

## Reference

- [RFC 3261 §14](https://www.rfc-editor.org/rfc/rfc3261.html#section-14): modifying an existing session with a re-INVITE; §12.2, requests inside a dialog (Part 1)
- [RFC 3264 §8.4](https://www.rfc-editor.org/rfc/rfc3264.html#section-8.4): RFC 2543's 0.0.0.0 hold and the three reasons it is no longer recommended; hold set per direction; don't answer held SDP with held SDP (Concepts, Introduction)
- [RFC 2543](https://www.rfc-editor.org/rfc/rfc2543.html): SIP's first standard, March 1999 (Introduction)
- [RFC 3261 §14.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-14.1): 491 Request Pending and the random retry timers, 2.1–4 s for the Call-ID owner, 0–2 s otherwise (Concepts)
- [RFC 3264](https://www.rfc-editor.org/rfc/rfc3264.html): the offer/answer model, direction attributes in offer and answer (§5.1, §6.1), modifying a session and the `o=` version (§8), putting a stream on hold (§8.4) (Concepts, Parts 1, 2); June 2002 (Introduction)
- [RFC 8866](https://www.rfc-editor.org/rfc/rfc8866.html): the `o=` line (§5.2), the `sendrecv`, `sendonly`, `recvonly` and `inactive` attributes (§6.7) (Part 1)
- [RFC 3551](https://www.rfc-editor.org/rfc/rfc3551.html): payload type 0, G.711 µ-law (PCMU) (Part 1)
- [RFC 6337 §5.3](https://www.rfc-editor.org/rfc/rfc6337.html#section-5.3): hold and resume in practice (Part 1)
- [Asterisk sample musiconhold.conf](https://github.com/asterisk/asterisk/blob/master/configs/samples/musiconhold.conf.sample): classes, `mode=files`, `directory=` (Part 2)
- [Asterisk documentation: MusicOnHold application](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/MusicOnHold/): playing a class to a channel (Part 2)
