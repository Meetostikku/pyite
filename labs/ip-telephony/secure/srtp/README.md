# SRTP: hide the voice

## Introduction

**The problem.** TLS (Transport Layer Security) hides a call's signaling, but the voice never went
through it: it travels in its own Real-time Transport Protocol (RTP) packets, in the clear. The
Secure Real-time Transport Protocol (SRTP) encrypts and authenticates those packets, and it needs a
key at both ends. SDP (Session Description Protocol) Security Descriptions (SDES) simply write that
key into the call setup, which is only safe while the signaling itself is protected.

**Where it came from.** `voip-secure-tls` covered the signaling half, and `voip-reading-sip-security`
tells when SRTP was published, in March 2004, and by whom. The way this lab keys it came two years
later. Request for Comments (RFC) 4568 was written by Flemming Andreasen, Mark Baugher and Dan Wing of Cisco Systems and
published in July 2006 ([RFC 4568](https://www.rfc-editor.org/rfc/rfc4568.html)).

**Where this lab fits.** This is the second lab of the secure series, after `voip-secure-tls`, whose
TLS it keeps. The next lab, `voip-secure-dtls`, moves the keys out of the signaling.

## Before you start

This lab assumes the phones already register and call over an encrypted connection, and that you know the
voice travels in packets of its own, to the ports the call setup agreed. These lessons cover that:

- `voip-secure-tls`: TLS (Transport Layer Security) on the signaling, the office CA (certificate
  authority), eve's view of the LAN (local area network).
- `voip-reading-sdp-and-rtp` and `voip-reading-sip-security` explain the ideas in this lab in more
  depth.

On `eve`, `rtp-listen <address> <seconds>` captures the RTP (Real-time Transport Protocol) packets a
phone sends, takes the 160 bytes after
each 12-byte header as µ-law audio, saves it as `/root/heard.wav`, and prints sox's measure of it. Capture
on the `alice`–`sw1` link with the **RTP** preset. Task 1 and Task 4 write answers; Task 2 changes the
PBX (private branch exchange); Task 3 changes both phones.

## Scenario

The phones now register and call over TLS, and eve can't read a single SIP (Session Initiation
Protocol) message any more. But a call is two things: the **signaling** that sets it up, and the
**voice** itself, which never went through TLS. In this lab eve listens to alice's voice anyway, and
then you encrypt it.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua), SIP over TLS | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua), SIP over TLS | `10.0.1.12/24`, gateway `10.0.1.1` |
| `eve` | a laptop on the office LAN that listens | `10.0.1.66/24`, gateway `10.0.1.1` |
| `sw1` | office LAN switch, floods every frame to every port | — |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 `10.0.1.1/24` → office LAN |
| `pbx` | Asterisk 22 PBX, TLS on port 5061 | `10.0.10.10/24`, gateway `10.0.10.1` |

> **What's real here.** The RTP, the SRTP (Secure RTP) encryption and the key exchange are real: Asterisk on the
> PBX and pjsua (a command-line SIP phone) on the phones. Some parts are arranged for the lab:
>
> - **No one talks.** The phones have no microphone. Each plays a steady test tone into every call
>   instead: alice 440 Hz, bob 660 Hz. A tone is easy to measure, so you can tell at once whether eve
>   heard the call or only noise.
> - **eve's listening tool,** `rtp-listen`, is a small script made for this lab. It does by hand what
>   any packet analyzer can do with a captured voice stream: pick out the RTP and turn it into sound.
> - **eve sees everything** because `sw1` floods every frame to her port, as in `voip-secure-tls`.
> - **All media goes through the PBX** (`direct_media=no`), so every call has two legs, each with its
>   own keys.
> - **Part 3's card** replays a run with the phone's safety check turned off. You see that run only in
>   the card; your phones keep the check on.

## Concepts for this lab

### RTP is a separate stream

The voice travels in RTP packets over UDP (User Datagram Protocol). It
goes to the ports the two SDP (Session Description Protocol) bodies agreed, not through the SIP
connection. So TLS on SIP does nothing for it.

Each packet carries:

- a 12-byte RTP header (RFC, Request for Comments, 3550 §5.1);
- here, 20 ms of G.711 µ-law audio: 160 bytes, one byte per sample.

Turning those bytes back into sound needs no key. Anyone who has the packets has the voice.

### SRTP: the same packets, encrypted

SRTP (RFC 3711) changes as little as possible.

- **The header stays readable.** Routers and the receiver still see the sequence number, timestamp
  and SSRC (synchronization source, the number that identifies one stream).
- **The payload is encrypted** (§3.1): the 160 bytes of audio become 160 bytes of ciphertext.
- **An authentication tag is added** after the payload. It is a short checksum that only someone with
  the key can compute, so the receiver can drop packets someone changed or replayed. With an 80-bit
  tag, the default (§5.2), that's 10 extra bytes per packet.

The SDP announces SRTP with the profile `RTP/SAVP` instead of `RTP/AVP` (RFC 3711 §12).

**Why so little changes.** Besides secrecy and integrity, SRTP's stated goals were practical: low
bandwidth cost, keeping RTP header compression working, limited packet growth, low computing cost and
a small memory footprint, and "high tolerance to packet loss and re-ordering"
([RFC 3711 §2](https://www.rfc-editor.org/rfc/rfc3711.html#section-2)). Leaving the header in the clear
and encrypting with an additive stream cipher fits those goals.

The cipher XORs (exclusive-ORs) a keystream, made from the packet's own index, onto the payload. So the
payload keeps its size, and each packet can be decrypted on its own. The trade-off is that a listener
still sees the header: who is sending, how often, and the sequence numbers, as Part 2's capture shows.

### SDES: the keys go in the SDP

Both ends need the same keys. SDES (SDP Security Descriptions, RFC 4568) simply writes them into the
SDP, one `a=crypto` line per option (§4):

```text
a=crypto:1 AES_256_CM_HMAC_SHA1_80 inline:<base64 master key and salt>
```

| Part | Means |
|---|---|
| `1` | a tag, so the answer can say which offer it picked |
| `AES_256_CM_HMAC_SHA1_80` | the crypto suite (RFC 4568 §6.2, RFC 6188), read in three pieces below |
| `inline:…` | the sender's master key and salt, in base64 (binary written as letters and digits) |

The crypto suite name packs in two choices:

- `AES_256_CM`: the voice is encrypted with AES (Advanced Encryption Standard) in counter mode, with a
  256-bit key.
- `HMAC_SHA1_80`: the authentication tag is an HMAC (hash-based message authentication code) built on
  SHA-1 (Secure Hash Algorithm 1), cut to 80 bits.

The **salt** is a second random value mixed into the keys alongside the master key.

Only one master key and salt go in the SDP, yet SRTP needs as many as six keys: encryption keys,
salts and authentication keys, for both the voice packets and their control reports. The spec derives them all from
the master key so that key management "needs to exchange only one master key"
([RFC 3711 §7.1](https://www.rfc-editor.org/rfc/rfc3711.html#section-7.1)).

The salt has a stated job:
the RFC says the master salt guards against off-line key-collision attacks on the key derivation
that could otherwise shrink the effective key size
([RFC 3711 §7.2](https://www.rfc-editor.org/rfc/rfc3711.html#section-7.2)).

Each side sends its **own** key for what it sends: the offer carries alice's key, the answer carries
the other side's. So whoever reads the SDP has both keys. That's the whole weakness: SDES is safe only
when the SIP that carries it is encrypted (RFC 4568 §8.3).

The specification writes that rule in capitals. Without encryption of the SDP, it says, a key sent inline "renders the
SRTP authentication or encryption service useless in practically all circumstances". It also names
a quieter attack: someone who can change an unauthenticated offer can switch encryption off, and the
answerer "might itself send unencrypted SRTP"
([RFC 4568 §8.3](https://www.rfc-editor.org/rfc/rfc4568.html#section-8.3)). Part 3 shows what a
listener gets when the SIP carrying the keys is not inside TLS.

DTLS-SRTP (Datagram TLS for SRTP, RFC 5764) avoids that by agreeing keys on the media path instead;
that's the next lab, `voip-secure-dtls`.

## Part 1 — The voice is still in the clear

### The idea

TLS hid the SDP, so eve no longer reads which ports the voice uses. She doesn't need to: RTP is easy to
spot. Its first byte says version 2, and a phone sends one packet every 20 ms. She filters on alice's
address, drops the SIP ports, and decodes what's left.

```show
title: TLS covers the signaling, not the voice
text: Step through one call. The SIP goes inside TLS to port 5061; the voice goes straight to the PBX's media port.
simplifies: The TLS handshake, the 401 challenge, bob's leg and the replies are left out; one RTP packet stands for 50 a second.
tables:
  "what eve gets":
    columns: [stream, eve sees]
    rows: []
simulate:
  - caption: alice's INVITE travels inside her TLS connection. eve gets a copy, but it's ciphertext, so she can't read which ports the voice will use.
    send:
      - {path: [alice, sw1, r1, pbx], label: TLS (INVITE), color: "#495057", pdu: {proto: TLS application data, destination port: "5061", payload: ciphertext}}
      - {path: [alice, sw1, eve], label: copy, color: "#c92a2a", at: 0.4}
    tables: {"what eve gets": {set: [["SIP", "TLS records only"]]}}
  - caption: The call is up. alice sends RTP to the PBX's media port, 50 packets a second, outside TLS. eve's copy has a readable header and plain audio, so she can turn it back into sound.
    send:
      - path: [alice, sw1, r1, pbx]
        label: RTP voice
        color: "#e8590c"
        pdu: {proto: RTP, version: "2", payload type: 0 (PCMU), header: 12 bytes, payload: 160 bytes of audio}
      - {path: [alice, sw1, eve], label: copy, color: "#c92a2a", at: 0.4}
    tables: {"what eve gets": {set: [["voice", "every packet, decodable"]]}}
```

### See it

```show
title: alice's voice on the LAN, live
text: Press ▶ Live and start a call from alice. The RTP dots run every 20 ms, outside the TLS connection.
live:
  link: alice:eth1
  filter: RTP
```

**Predict:** eve can no longer read the SDP, so she doesn't know which ports alice's voice uses. Can she
still find it, and turn it back into sound?

Start a call that lasts a while, and let eve listen to 3 seconds of alice, then 2 seconds of bob (or
**Tests** → "eve listens to alice's voice"):

```bash on:alice
phone call 1002
```

```bash on:eve
rtp-listen 10.0.1.11 3
rtp-listen 10.0.1.12 2
```

The first argument is the phone whose packets to take (by source address); the second is how many
seconds to listen.

```text
150 RTP packets from 10.0.1.11, UDP payload 172 bytes, payload type 0
RMS     amplitude:     0.354739
Rough   frequency:          438
100 RTP packets from 10.0.1.12, UDP payload 172 bytes, payload type 0
RMS     amplitude:     0.356503
Rough   frequency:          660
```

| Line | Means |
|---|---|
| `150 RTP packets from 10.0.1.11` | how many RTP packets alice sent in the 3 seconds |
| `UDP payload 172 bytes` | the size of each packet's contents: RTP header plus audio |
| `payload type 0` | the codec number from the RTP header |
| `RMS amplitude` | how loud the decoded sound is, on a scale where 1 is the loudest possible |
| `Rough frequency` | sox's estimate of the main pitch of the sound, in hertz |

Hang up: `phone hangup` on alice.

**Task 1.** alice's phone plays a steady tone into its calls instead of a voice. Write its frequency, in
hertz, as eve heard it, into `/root/answers/alice-tone` on `eve`:

```bash on:eve
echo <hertz> > /root/answers/alice-tone
```

### What happened

- **150 packets in 3 seconds:** one every 20 ms, each 172 bytes of UDP payload (12 header + 160 audio).
  bob's 100 packets in 2 seconds are the same rate.
- **eve recovered the sound.** The rough frequency of alice's stream was 438 Hz, of bob's 660 Hz: the
  test tones each phone plays (440 Hz and 660 Hz). With a person talking, `/root/heard.wav` would be
  their voice, playable on any computer. The RMS (root mean square) amplitude, about 0.35, says it's a
  loud, steady signal.
- **She needed nothing from the SIP.** No ports, no codec name: payload type 0 in each RTP header says
  G.711 µ-law (RFC 3551 §6), and the source address says whose voice it is.

So hiding the signaling wasn't enough. The voice needs its own encryption.

```quiz
question: "The signaling is inside TLS. Why could eve still decode alice's voice?"
choices:
  - text: "RTP travels in its own UDP packets, and TLS only covers the SIP connection to port 5061"
    correct: true
    why: "SIP sets the call up; the media goes directly between the phone and the PBX's media port, unencrypted."
  - text: "TLS was misconfigured, so the PBX sent the SDP in the clear"
    why: "The SDP was inside TLS; eve found the stream from its addresses and the RTP version bits."
  - text: "G.711 can't be sent over TLS"
    why: "Any bytes could be; but RTP is designed for UDP, where TLS doesn't run. SRTP is the encryption made for it."
```

## Part 2 — SRTP with SDES keys

### The idea

Turn on SRTP at both ends, and make it compulsory, so no call can quietly fall back to plain RTP.

- **On the PBX,** `media_encryption=sdes` on an endpoint tells Asterisk to offer and accept only
  `RTP/SAVP` with `a=crypto` keys. Asterisk's `res_srtp` module does the encryption.
- **On the phones,** `--use-srtp=2` makes SRTP mandatory (`0` is off, `1` optional).
  `--srtp-secure=1` makes the phone refuse to send SDES keys unless the SIP runs over TLS.
  `pjsua --help` on a phone lists both.

```show
title: alice calls bob with SRTP
text: Step through the call. The PBX is in the middle, so there are two SRTP legs with their own keys.
simplifies: The 401 challenge, 100 Trying, 180 Ringing, the ACKs and RTCP are left out. Every SIP message here travels inside TLS.
tables:
  "keys on the wire":
    columns: [leg, suite, keys carried in]
    rows: []
simulate:
  - caption: alice offers RTP/SAVP with four a=crypto lines, each with a fresh key of hers, inside TLS.
    send:
      - path: [alice, sw1, r1, pbx]
        label: INVITE (a=crypto ×4)
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE in TLS, "m=": "audio 4002 RTP/SAVP 0 …", "a=crypto:1": AES_256_CM_HMAC_SHA1_80, "a=crypto:3": AES_CM_128_HMAC_SHA1_80}
  - caption: The PBX offers bob its own keys, with AES_CM_128 first. bob picks that suite and answers with his key.
    send:
      - {path: [pbx, r1, sw1, bob], label: INVITE (a=crypto ×2), color: "#1c7ed6"}
      - {path: [bob, sw1, r1, pbx], label: 200 OK (a=crypto:1), color: "#2b8a3e", at: 0.9, pdu: {proto: SIP 200 OK in TLS, "a=crypto:1": AES_CM_128_HMAC_SHA1_80}}
    tables: {"keys on the wire": {set: [["PBX–bob", "AES_CM_128_HMAC_SHA1_80", "SDP inside TLS to bob"]]}}
  - caption: The PBX answers alice with the first suite she offered and a key of its own.
    send:
      - {path: [pbx, r1, sw1, alice], label: 200 OK (a=crypto:1), color: "#2b8a3e", pdu: {proto: SIP 200 OK in TLS, "m=": "audio 10086 RTP/SAVP 0 120", "a=crypto:1": AES_256_CM_HMAC_SHA1_80}}
    tables: {"keys on the wire": {set: [["alice–PBX", "AES_256_CM_HMAC_SHA1_80", "SDP inside TLS to alice"]]}}
  - caption: Voice flows as SRTP on both legs. The PBX decrypts alice's packets and re-encrypts them for bob. eve's copies now hold a readable header and ciphertext.
    send:
      - {path: [alice, sw1, r1, pbx], label: SRTP, color: "#e8590c", pdu: {proto: SRTP, header: 12 bytes (clear), payload: 160 bytes (encrypted), auth tag: 10 bytes}}
      - {path: [pbx, r1, sw1, bob], label: SRTP, color: "#e8590c", at: 0.3}
```

**Task 2.** Make the PBX require SRTP with SDES for both phones (one line in their shared template):

```bash on:pbx
sed -i 's/^rewrite_contact=yes$/rewrite_contact=yes\nmedia_encryption=sdes/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "pjsip show endpoint 1001" | grep media_encryption
```

| Command | What it does |
|---|---|
| `sed -i 's/^rewrite_contact=yes$/…\nmedia_encryption=sdes/'` | after the `rewrite_contact=yes` line, add `media_encryption=sdes`. That line is in the `[phone]` template that both 1001 and 1002 use, so one edit covers both phones. |
| `module reload res_pjsip.so` | Asterisk rereads `pjsip.conf` |
| `pjsip show endpoint 1001 \| grep media_encryption` | show 1001's media encryption settings, to check the change took |

**Predict:** the phones still offer plain `RTP/AVP`. What will the PBX say to alice's next call?

```bash on:alice
phone call 1002
```

```text
SIP/2.0 488 Not Acceptable Here
```

The PBX's log (`tail -n 3 /var/log/asterisk/messages`) says why:

```text
ERROR[96] res_pjsip_session.c:  1001: Couldn't negotiate stream 0:audio-0:audio:sendrecv (nothing)
```

Asterisk is saying it couldn't agree on alice's audio stream: she offered only plain RTP, which the PBX
no longer accepts.

**Task 3.** On `alice` and `bob`, make SRTP mandatory and allow SDES keys only over TLS, then restart the
phone:

```bash on:alice
sed -i 's#^--tls-verify-server$#--tls-verify-server\n--use-srtp=2\n--srtp-secure=1#' /etc/pyite/phone.cfg
phone restart
```

```bash on:bob
sed -i 's#^--tls-verify-server$#--tls-verify-server\n--use-srtp=2\n--srtp-secure=1#' /etc/pyite/phone.cfg
phone restart
```

The `sed` adds two lines, `--use-srtp=2` and `--srtp-secure=1`, after the `--tls-verify-server` line
that `voip-secure-tls` put in the phone's options. `phone restart` starts pjsua again with them.

Call again, and listen as eve:

```bash on:alice
phone call 1002
```

```bash on:eve
rtp-listen 10.0.1.11 3
rtp-listen 10.0.1.12 2
```

```text
150 RTP packets from 10.0.1.11, UDP payload 182 bytes, payload type 0
RMS     amplitude:     0.309246
Rough   frequency:         1809
100 RTP packets from 10.0.1.12, UDP payload 182 bytes, payload type 0
RMS     amplitude:     0.307133
Rough   frequency:         1805
```

Compare with Part 1: the same packet counts and payload type, but 182 bytes instead of 172, and a
"frequency" near 1800 Hz on both streams.

### What happened

- **488 first.** With `media_encryption=sdes`, Asterisk had nothing to agree with in an `RTP/AVP` offer,
  so it refused the call (`488 Not Acceptable Here`). That's the point of not being optimistic
  (`media_encryption_optimistic` stays `no`): no silent fallback to plain RTP.
- **Same packets, 10 bytes longer.** Still 50 a second, still a readable header (version 2, payload type
  0, which is why `rtp-listen` still counted them), but 182 bytes: 12 header + 160 encrypted audio + the
  10-byte authentication tag of the `_80` suites.
- **Nothing to hear.** `rtp-listen` decoded the encrypted bytes as if they were audio, and got noise.
  The rough frequency jumped from 438 Hz to about 1800 Hz, and came out the same for two different
  tones: noise, not a tone. Play `/root/heard.wav` and it's hiss.
- **Two legs, two suites.** alice's leg uses `AES_256_CM_HMAC_SHA1_80`, bob's `AES_CM_128_HMAC_SHA1_80`
  (Part 3 shows where to read that). The PBX holds the keys of both and turns one into the other, so the
  voice is in the clear inside the PBX.

```quiz
question: "On eve's capture of an SRTP call, which of these can she still read?"
choices:
  - text: "The RTP header: payload type, sequence number, timestamp and SSRC"
    correct: true
    why: "SRTP encrypts the payload only and authenticates the header, so the header stays readable."
  - text: "The audio, if she knows the codec"
    why: "The payload is encrypted with a key she doesn't have; decoding it gives noise."
  - text: "The keys, because they're in the RTP header"
    why: "The keys travel in the SDP, which is inside TLS here, never in the media packets."
```

```quiz
question: "Between Task 2 and Task 3, alice's call got 488. If the PBX had used media_encryption_optimistic=yes instead, what would have happened?"
choices:
  - text: "The call would have connected with plain RTP, and eve could listen as before"
    correct: true
    why: "Optimistic means encrypt if possible, otherwise carry on without; the phones offered no keys, so there was nothing to encrypt with."
  - text: "The call would have connected with SRTP anyway"
    why: "SRTP needs keys from both sides; a phone that offers no a=crypto line has none to give."
  - text: "The PBX would have retried the call over TLS"
    why: "The signaling was already over TLS; the media profile is what the PBX couldn't agree."
```

## Part 3 — Why SDES needs TLS

### The idea

alice's own phone sees its SIP before encryption, so its log shows the keys. That's the view anyone
on the LAN would have of an SDES call if the SIP weren't inside TLS.

The cards show such a call. It is a run built for this lab, on the series' first lab (`voip-secure-tls`,
where the phones still use plain UDP): the PBX required SDES (`media_encryption=sdes`), and alice's
phone had SRTP on (`--use-srtp=2`) with its TLS check turned off (`--srtp-secure=0`), calling the
PBX's echo test, 600. Your phones keep the check on.

```show
title: The same SDES call over plain UDP
text: Simulated, from a run on voip-secure-tls where the PBX required SDES and alice's phone had --srtp-secure=0 and called 600 over UDP.
simplifies: The 401 challenge and the other a=crypto lines are left out; one SRTP packet stands for the whole stream.
tables:
  "eve holds":
    columns: [item, read from]
    rows: []
simulate:
  - caption: alice's INVITE goes out on UDP 5060 with four a=crypto lines. eve reads them like any other SIP header.
    send:
      - {path: [alice, sw1, r1, pbx], label: INVITE (keys in clear), color: "#c92a2a", pdu: {proto: SIP INVITE (UDP), "a=crypto:1": "AES_256_CM_… inline:ZfbbHU2…"}}
      - {path: [alice, sw1, eve], label: copy, color: "#c92a2a", at: 0.4}
    tables: {"eve holds": {set: [["alice's send key", "a=crypto in the INVITE"]]}}
  - caption: The PBX answers with its own key, also on UDP. Asterisk didn't refuse to send SDES in the clear.
    send:
      - {path: [pbx, r1, sw1, alice], label: 200 OK (key in clear), color: "#c92a2a", pdu: {proto: SIP 200 OK (UDP), "a=crypto:1": "AES_256_CM_… inline:AipMdrQ…"}}
    tables: {"eve holds": {set: [["the PBX's send key", "a=crypto in the 200 OK"]]}}
  - caption: With both keys, eve can decrypt both directions of the SRTP stream. The encryption protects nothing; only TLS around the SIP would have kept the keys from her.
    send:
      - {path: [alice, sw1, eve], label: SRTP (decryptable), color: "#e8590c"}
```

```show
title: The keys, as a capture on the wire prints them
text: The same call as above, as tcpdump on the PBX's LAN port printed it. Step through what anyone who can see this link reads, with no key and no tool beyond tcpdump.
simplifies: "tcpdump -A prints every header and SDP line, and the INVITE twice (the first was challenged with 401); only the lines that carry the media and its keys are kept, and the three a=crypto lines over 100 characters (the 256-bit keys) are left out of the box. The run was on voip-secure-tls, the series' first lab, on Dec 21."
scene:
  type: terminal
  host: "root@pbx"
  prompt: "#"
  from: "voip-secure-tls run, Dec 21: SDES over UDP, tcpdump on pbx eth1, Asterisk 20 and pjsua 2.14.1"
simulate:
  - caption: "alice's INVITE to 600 travels as plain UDP on port 5060. Its SDP asks for secure RTP (RTP/SAVP, the S is for secure) on port 4000."
    run:
      cmd: tcpdump -l -n -A -i eth1 udp port 5060
      out: |
        08:48:13.190347 IP 10.0.1.11.5060 > 10.0.10.10.5060: SIP: INVITE sip:600@10.0.10.10 SIP/2.0
        CSeq: 12787 INVITE
        m=audio 4000 RTP/SAVP 0 96 97 98 3 99 8 9 120 121 122
        c=IN IP4 10.0.1.11
      hl: {"RTP/SAVP": info, "udp port 5060": muted}
  - caption: "Then her offers of a key (SDES, a=crypto), one per encryption suite. After inline: is the key itself, the master key and salt in base64, readable by anyone who sees this packet. (Offers 1 and 2, with 256-bit keys starting inline:ZfbbHU2… and inline:GsZu4VC…, are too wide for this box and are left out.)"
    run:
      out: |
        a=crypto:3 AES_CM_128_HMAC_SHA1_80 inline:yrkLSt7Bf1/hSF2ri6bE4jpr63BGKyucCrKwGP90
        a=crypto:4 AES_CM_128_HMAC_SHA1_32 inline:iHYJrr9xL7CJxCtuDXW8VbXONoYv3InK7PESEChp
      hl: {"inline:yrkLSt7Bf1/hSF2ri6bE4jpr63BGKyucCrKwGP90": bad, "inline:iHYJrr9xL7CJxCtuDXW8VbXONoYv3InK7PESEChp": bad}
  - caption: "The PBX answers over the same plain UDP, accepting secure RTP on its port 10080. Its SDP picks suite 1 and carries its own key the same way, a=crypto:1 AES_256_CM_HMAC_SHA1_80 inline:AipMdrQ… (that line is too wide for this box). Now both keys of the call are on the wire."
    run:
      out: |
        08:48:13.193246 IP 10.0.10.10.5060 > 10.0.1.11.5060: SIP: SIP/2.0 200 OK
        m=audio 10080 RTP/SAVP 0 120
      hl: {"SIP/2.0 200 OK": info, "RTP/SAVP 0 120": info}
  - caption: "alice's phone logs that SRTP started, keyed by SDES with suite 1. The voice is encrypted, but with keys a capture already holds. That is why SDES is only safe when the SIP itself is inside TLS, as your phones require (--srtp-secure=1)."
    run:
      cmd: grep -i -E "SRTP started|keying" /var/log/phone.log | tail -3
      from: "voip-secure-tls run, Dec 21: alice's pjsua log"
      out: |
        08:48:13.193     srtp0xe24e96389b20  ......SRTP started, keying=SDES, crypto=AES_256_CM_HMAC_SHA1_80
      hl: {"keying=SDES, crypto=AES_256_CM_HMAC_SHA1_80": warn}
```

### See it

On `alice`, read the SDP of her last call and the suite her phone started SRTP with:

```bash on:alice
grep -E "^m=audio|^a=crypto|SRTP started" /var/log/phone.log | tail -n 8
```

The `grep` keeps three kinds of line from the phone's log: the `m=audio` media lines, the `a=crypto`
key lines, and the line where pjsua says SRTP started. `tail -n 8` keeps the last call's eight.

```text
m=audio 4002 RTP/SAVP 0 96 97 98 3 99 8 9 120 121 122
a=crypto:1 AES_256_CM_HMAC_SHA1_80 inline:ZUbdB3dFQqbm4CD0BlCLo5nrRCjDC5ZHHkxDXx26KwkQdTBQUUwNovd4aKIlaA==
a=crypto:2 AES_256_CM_HMAC_SHA1_32 inline:9VvtlwqYYkT1grBBwpnDfvGduQuYy8/WylzTBNIK/CSY2Uxy+LIMhxFD0m1YPQ==
a=crypto:3 AES_CM_128_HMAC_SHA1_80 inline:aujrvYkgfBHijKUYpf7cn0k/g8C5Jez80C14mQYk
a=crypto:4 AES_CM_128_HMAC_SHA1_32 inline:RbtfcH3RWFVKTHnpQ0O/zC+awRkTPGaCn8KvUY+w
m=audio 10086 RTP/SAVP 0 120
a=crypto:1 AES_256_CM_HMAC_SHA1_80 inline:bGuiAzqWQtfo31ExRosNyLz/Vca1Xbv0HRYXowYGfMtg1eJrtszE9MZFrbMw8Q==
...SRTP started, keying=SDES, crypto=AES_256_CM_HMAC_SHA1_80
```

| Lines | Means |
|---|---|
| `m=audio 4002 RTP/SAVP …` and four `a=crypto` | alice's offer: SRTP on her port 4002, four suites to choose from, each with its own key |
| `m=audio 10086 RTP/SAVP 0 120` and one `a=crypto:1` | the PBX's answer: its media port 10086, the suite it chose (tag 1) and its own key |
| `SRTP started, keying=SDES, crypto=…` | pjsua started SRTP, keyed through SDES, with that suite |

**Predict:** alice's phone has `--srtp-secure=1`. If she calls over plain UDP, will it send its keys?

Now ask the phone for an SDES call that isn't protected: a plain UDP call to the echo test.
`phone cli` passes a command straight to pjsua, and `call new` dials the URI (Uniform Resource Identifier) given, here with `sip:`
rather than `sips:`:

```bash on:alice
phone cli "call new sip:600@10.0.10.10"
grep ESESSIONINSECURE /var/log/phone.log | tail -n 1
```

```text
pjsua_call.c  .Error initializing media channel: Require secure session/transport (PJSIP_ESESSIONINSECURE) [status=171142]
```

The phone refused to start the call: SRTP was required, and the SIP for this call wasn't secure.

**Task 4.** Write the crypto suite that alice's leg of the call uses (the one the PBX answered with)
into `/root/answers/crypto-suite` on `alice`:

```bash on:alice
echo <suite> > /root/answers/crypto-suite
```

### What happened

- **Keys in plain sight, for those inside.** The `inline:` values are the master keys and salts. The
  128-bit suites' values are 40 base64 characters (30 bytes: a 16-byte key and a 14-byte salt), the
  256-bit ones 64 characters (46 bytes: 32 and 14), as RFC 4568 §6.2 and RFC 6188 set out.
- **The answer picks one.** alice offered four suites; the PBX answered with tag 1,
  `AES_256_CM_HMAC_SHA1_80`, and its own key. On bob's leg the PBX offered `AES_CM_128_HMAC_SHA1_80`
  first, and bob took it.
- **The phone is the guard, not the PBX.** With `--srtp-secure=1` the phone refused to build an SDES
  call on a connection that wasn't TLS (`PJSIP_ESESSIONINSECURE`). In the run in the card above, with that
  check off, the phone sent its keys on UDP and Asterisk answered with its key on UDP too: eve's tcpdump
  printed both `a=crypto` lines. Asterisk's `media_encryption=sdes` doesn't look at the transport.
- **So TLS and SDES come as a pair.** SRTP keeps eve from the voice only while she can't read the SDP;
  TLS keeps her from the SDP. Take away either and the call is open again.

```quiz
question: "An office turns on SRTP with SDES but leaves SIP on UDP. What has it gained against eve?"
choices:
  - text: "Nothing: eve reads both keys from the SDP and decrypts the voice"
    correct: true
    why: "SDES sends each side's key in its SDP; with SIP in the clear, a listener gets them with the packets they protect."
  - text: "The voice is safe, but the signaling isn't"
    why: "The voice is only as safe as its keys, and the keys are in the signaling."
  - text: "eve can't decrypt, because each call has fresh keys"
    why: "Fresh keys help only if she can't read them; here each call hands her its new ones."
```

## Security lens

- **The PBX hears everything.** It terminates SRTP on both legs to bridge the call, so whoever controls
  it (or its debug log: `core set debug` printed the keys in `res_srtp.c` lines while we tested) can
  listen. Keep its logs at a normal level and its access tight.
- **A downgrade needs only one setting.** `media_encryption_optimistic=yes`, or a phone with
  `--use-srtp=1`, would let a call fall back to plain RTP without an error. `asterisk -rx "pjsip show endpoint 1001"`
  shows both settings; the Task 3 check makes the capture prove it.
- **Metadata is still visible.** eve sees who talks to the PBX, when, for how long, and the RTP headers
  (packet rate and size give away the codec). Encryption hides content, not traffic patterns.
- **The UDP transport is still open.** A phone or attacker can still register over UDP; with
  `media_encryption=sdes`, Asterisk would send its key in the clear to them, as Part 3 showed. Removing
  the `[udp]` transport (and restarting Asterisk) closes that.

## Summary

- TLS on the signaling does nothing for the voice, which travels in its own RTP packets. eve rebuilt alice's sound without reading any SIP.
- SRTP encrypts the audio in each packet and adds an authentication tag, but it leaves the RTP header readable.
- With SDES, each side writes the key for what it sends into its SDP, so whoever reads the SDP has the keys.
- You made the PBX require SRTP. It refused a plain offer with 488 instead of falling back, and once both phones used SRTP, eve heard only noise.
- SDES is safe only inside TLS. alice's phone refused to send keys on an insecure connection, but the PBX does not check the transport.
- The PBX decrypts and encrypts again between the two legs, so the voice is in the clear inside it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| RTP payload | The part of a voice packet that holds the audio | RTP is a separate stream |
| SRTP | Secure RTP: the same packets with the payload encrypted | SRTP: the same packets, encrypted |
| Authentication tag | A keyed checksum that lets the receiver drop changed or replayed packets | SRTP: the same packets, encrypted |
| `RTP/SAVP` | The SDP profile that announces SRTP; plain RTP uses `RTP/AVP` | SRTP: the same packets, encrypted |
| SDES | SDP Security Descriptions: keys written into the SDP, one crypto line per option | SDES: the keys go in the SDP |
| Crypto suite | The named choice of cipher and authentication tag | SDES: the keys go in the SDP |
| Master key | The one key sent in the SDP, from which the others are derived | SDES: the keys go in the SDP |
| Salt | A second random value mixed into the keys alongside the master key | SDES: the keys go in the SDP |
| Optimistic encryption | Encrypting if possible and carrying on in the clear if not; off in this lab | Part 2 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-secure-srtp
```

## Further consideration

1. DTLS-SRTP (RFC 5764) agrees SRTP keys in a handshake on the media ports, and the SDP carries only a
   certificate fingerprint. What could eve do with a plain-UDP SDP then, and what could she still do if
   she could also change packets?
2. The PBX decrypts and re-encrypts every call. With `direct_media=yes`, the phones would send media to
   each other; what would have to change about the keys for that to work, and what would the PBX lose?

## Reference

- [RFC 3550 §5.1](https://www.rfc-editor.org/rfc/rfc3550.html#section-5.1): the RTP header (Part 1)
- [RFC 3551 §6](https://www.rfc-editor.org/rfc/rfc3551.html#section-6): payload type 0, PCMU (Part 1)
- M. Baugher, D. McGrew, M. Naslund, E. Carrara and K. Norrman, ["The Secure Real-time Transport Protocol (SRTP)", RFC 3711](https://www.rfc-editor.org/rfc/rfc3711.html), March 2004: the packet format (§3.1), the 80-bit HMAC-SHA1 tag (§5.2), the name `RTP/SAVP` (§12) (Part 2); §1 additive stream cipher; §4.1 the keystream, made from each packet's index, is XORed onto the payload; §2 goals (low bandwidth cost, header compression, limited expansion, tolerance to loss and re-ordering); §7.1 one master key, up to six derived keys; §7.2 the salt against off-line key-collision attacks (Concepts)
- F. Andreasen, M. Baugher and D. Wing, [RFC 4568](https://www.rfc-editor.org/rfc/rfc4568.html), July 2006: SDES, the quotes in Concepts from §8.3; the `a=crypto` attribute (§4), the crypto suites and key lengths (§6.2), why the SDP must be protected (§8.3) (Introduction; Parts 2, 3)
- [RFC 6188](https://www.rfc-editor.org/rfc/rfc6188.html): AES-256 suites for SRTP and SDES (Parts 2, 3)
- [RFC 5764](https://www.rfc-editor.org/rfc/rfc5764.html): DTLS-SRTP (Concepts, Further consideration)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `media_encryption` (`no`, `sdes`, `dtls`), `media_encryption_optimistic` (Part 2)
- [Asterisk documentation: Secure Calling Tutorial](https://docs.asterisk.org/Deployment/Secure-Calling/Secure-Calling-Tutorial/): SRTP with `media_encryption=sdes` over a TLS transport (Part 2)
