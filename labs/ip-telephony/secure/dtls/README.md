# DTLS-SRTP: keys the signaling never carries

## Introduction

**The problem.** With Session Description Protocol (SDP) Security Descriptions (SDES), the key to a call's encrypted voice travels
inside the call setup. TLS (Transport Layer Security) protects that setup only one hop at a time, so
every SIP (Session Initiation Protocol) server on the path can read the key. DTLS-SRTP (Datagram
Transport Layer Security for the Secure Real-time Transport Protocol) makes the keys on the media
path itself, in a handshake between the two ends, so no server in the middle ever holds them.

**Where it came from.** `voip-secure-srtp` keyed SRTP with SDES, and `voip-reading-sip-security`
tells the wider story of VoIP's defenses. DTLS is TLS adapted to datagrams. Request for Comments (RFC) 6347, version 1.2 of DTLS, was written by Eric Rescorla and Nagendra Modadugu and published in
January 2012 ([RFC 6347](https://www.rfc-editor.org/rfc/rfc6347.html)). Two RFCs of May 2010 define it. David McGrew and Eric Rescorla wrote the DTLS extension
([RFC 5764](https://www.rfc-editor.org/rfc/rfc5764.html)). Jason Fischl, Hannes Tschofenig and Eric
Rescorla wrote the framework that ties it to SIP and the SDP
([RFC 5763](https://www.rfc-editor.org/rfc/rfc5763.html)).

**Where this lab fits.** This is the third and last lab of the secure series, after
`voip-secure-tls` and `voip-secure-srtp`. `voip-reading-webrtc` shows the same handshake keying
every browser call. Next comes `voip-voice-vlan`.

## Before you start

This lab assumes the office's calls already use encrypted voice, with the keys carried in the
call setup messages and those messages encrypted on the way. These lessons cover that:

- `voip-secure-srtp`: SRTP (Secure Real-time Transport Protocol) keyed by `a=crypto` lines in the SDP
  (Session Description Protocol), which is SDES (SDP Security Descriptions), and eve's `rtp-listen`.
- `voip-reading-sip-security` compares SDES and DTLS-SRTP (Datagram Transport Layer Security for SRTP)
  in more depth.

Task 1 changes the PBX (private branch exchange) and writes an answer there, Task 2 changes the PBX,
Task 3 changes both phones, Task 4 writes an answer on `eve`. Capture on the `alice`–`sw1` link: the
**RTP** preset shows the media ports.

## Scenario

The voice is now SRTP and the SIP (Session Initiation Protocol) is inside TLS (Transport Layer
Security), so eve on the LAN (local area network) has neither. But every SDES key still travels in the
SDP (Session Description Protocol), and TLS only protects each hop. In this lab you find the keys
where TLS ends, in the PBX, then move the calls to DTLS-SRTP, where the keys are made on the media path
and never written into SIP at all.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua), SIP over TLS, SRTP | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua), SIP over TLS, SRTP | `10.0.1.12/24`, gateway `10.0.1.1` |
| `eve` | a laptop on the office LAN that listens | `10.0.1.66/24`, gateway `10.0.1.1` |
| `sw1` | office LAN switch, floods every frame to every port | — |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 `10.0.1.1/24` → office LAN |
| `pbx` | Asterisk 22 PBX, TLS on port 5061 | `10.0.10.10/24`, gateway `10.0.10.1` |

> **What's real here.** The DTLS handshakes, the SRTP and the SDP are real: Asterisk with OpenSSL on
> the PBX, and pjsua 2.14.1 built with DTLS-SRTP on the phones. As in the earlier labs, the phones
> play test tones (alice 440 Hz, bob 660 Hz), `sw1` floods every frame to eve, and all media goes
> through the PBX (`direct_media=no`), so a call has two legs and two DTLS handshakes.

## Concepts for this lab

### TLS protects a hop, not the message

TLS on SIP encrypts the connection between two neighbors: alice and the PBX, the PBX and bob. Each
SIP server at the end of a connection decrypts the message, reads it, and sends it on in a new
connection. That is how a PBX or proxy can route a call at all. So with SDES, every SIP server on the
path reads every `a=crypto` key, and so does anything that logs SIP there. RFC (Request for Comments) 4568 says so itself:
with TLS, the keys can't be protected through intermediate entities such as SIP proxies (§3), so it
recommends protecting the SDP end to end (§8.3).

### DTLS-SRTP: a handshake on the media port

DTLS is TLS adapted to UDP (User Datagram Protocol).

**Why a datagram version of TLS was needed.** Plain TLS breaks over a datagram transport for two
reasons. Its integrity check depends on an implicit record number, so one lost record makes every
later one fail to verify. And its handshake, the opening exchange in which the two ends agree on
settings and keys, assumes no message is ever lost. DTLS makes "only the minimal changes to TLS
required to fix this problem": explicit sequence numbers on every record, and retransmission during the
handshake ([RFC 6347 §3](https://www.rfc-editor.org/rfc/rfc6347.html#section-3)).

DTLS-SRTP (RFC 5764) runs a DTLS handshake on the same UDP port as the voice, before the first voice
packet:

- **The ClientHello offers SRTP profiles** in a `use_srtp` extension (§4.1.1, type `0x000e`); the
  ServerHello picks one (§4.1.2).
- **Both sides make the same keys from the handshake** (§4.2): a TLS exporter with the label
  `EXTRACTOR-dtls_srtp` gives each side's master key and salt. The keys are never sent.
- **One port for both.** The receiver looks at the first byte of each packet (§5.1.2): 20 to 63 is
  DTLS, 128 to 191 is RTP or RTCP (the RTP Control Protocol).

**Why DTLS only does the keys.** DTLS could carry the voice itself, so why hand over to SRTP? RFC
5764 gives the reason: DTLS's data transfer is
generic and "less highly optimized for use with RTP than is SRTP", while SRTP has no key management
of its own. DTLS-SRTP joins the two: the DTLS handshake sets up keys, algorithms and parameters, and
SRTP protects the voice ([RFC 5764 §1](https://www.rfc-editor.org/rfc/rfc5764.html#section-1)). The voice
packets on the wire are therefore the same SRTP packets as with SDES; only the way the keys were
made differs.

### What the SDP carries instead

RFC 5763 sets out what the SDP says, and RFC 8842 updates it:

| Line | Means |
|---|---|
| `m=audio 4002 UDP/TLS/RTP/SAVP 0 …` | SRTP keyed by DTLS on this port (the profile name of the RFC 5763 §7.1 examples) |
| `a=fingerprint:SHA-256 A9:8E:…` | a hash of the certificate this side will present in the handshake (RFC 5763 §5) |
| `a=setup:actpass` | the offerer can take either role; RFC 5763 §5 and RFC 8842 §5.2 require it in an offer |
| `a=setup:active` / `passive` | the answerer's choice; the **active** side sends the ClientHello, so it is the DTLS client |

RFC 5763 states its goal: encrypted calls "between devices with no prior relationships", without trusting every signaling
element on the path, and without any extra effort from users or certificates from a well-known
certificate authority (CA) ([RFC 5763 §1](https://www.rfc-editor.org/rfc/rfc5763.html#section-1)).

The certificates can be self-signed (RFC 5763 §1). Trust comes from the SDP instead: the certificate
in the handshake MUST match the fingerprint, or the media is torn down (§5). The fingerprint is only a
hash of a public certificate, so the SDP now holds nothing secret. But it must still arrive unchanged:
someone who could rewrite it could put in their own fingerprint (§8). That's why the SIP stays in TLS.

## Part 1 — SDES keys at the end of each hop

### The idea

eve can't read the SDP on the LAN. The PBX can: it decrypts every SIP message to route it. Its SIP
logger, which an administrator turns on to debug a call, prints each message after TLS, keys included.

```show
title: TLS ends at the PBX, and so does the secret
text: Step through one SDES call. Each TLS connection ends at the PBX, which reads the SDP before it sends it on.
simplifies: The 401 challenge, the ACK and bob's choice of suite are left out; one a=crypto line stands for each SDP.
tables:
  "who can read the keys":
    columns: [where, reads a=crypto]
    rows: []
simulate:
  - caption: alice's INVITE goes out inside TLS. On the LAN, eve sees only TLS records.
    send:
      - {path: [alice, sw1, r1, pbx], label: INVITE in TLS, color: "#1c7ed6", pdu: {proto: SIP INVITE in TLS, "m=": "audio 4000 RTP/SAVP 0 …", "a=crypto:1": "AES_256_CM_… inline:…"}}
      - {path: [alice, sw1, eve], label: copy, color: "#c92a2a", at: 0.4}
    tables: {"who can read the keys": {set: [["eve, on the LAN", "no: TLS records only"]]}}
  - caption: The PBX decrypts the INVITE to route it. Its SIP logger writes the whole message, a=crypto and inline key included, into its log.
    ports: {pbx:eth1: {text: "keys in the log", tone: bad}}
    tables: {"who can read the keys": {set: [["the PBX and its log", "yes: every key"]]}}
  - caption: The PBX offers bob keys of its own, in a new TLS connection, and logs bob's answer too. Any SIP server on the path, a proxy or a session border controller, would hold the keys the same way.
    send:
      - {path: [pbx, r1, sw1, bob], label: INVITE in TLS, color: "#1c7ed6"}
      - {path: [bob, sw1, r1, pbx], label: 200 OK in TLS, color: "#2b8a3e", at: 0.9}
```

### See it

**Predict:** the PBX has used SDES since `voip-secure-srtp`. How many `a=crypto` lines will one call
from alice to bob leave in the PBX's log?

On the PBX, turn on the SIP logger, then call from alice:

```bash on:pbx
asterisk -rx "pjsip set logger on"
```

`asterisk -rx` runs one command in the running Asterisk; `pjsip set logger on` prints every SIP message
the PBX sends or receives, after decryption, into its log (`/var/log/asterisk/messages` here).

```bash on:alice
phone call 1002
```

Wait for the call to connect, then `phone hangup`. Read the log on the PBX:

```bash on:pbx
grep -E "^m=audio|^a=crypto" /var/log/asterisk/messages | cut -c1-110 | tail -n 20
```

The `grep` keeps the SDP's `m=audio` lines (one per SDP) and `a=crypto` lines; `cut` trims each line to
110 characters, and `tail -n 20` keeps the last 20.

```text
m=audio 4000 RTP/SAVP 0 96 97 98 3 99 8 9 120 121 122
a=crypto:1 AES_256_CM_HMAC_SHA1_80 inline:JLQOxHAUlZbYR10eQRathIpfXRBip+UHzUZ3BbgXU7HwTLQ1slqQ5D0b5y/lTg==
a=crypto:2 AES_256_CM_HMAC_SHA1_32 inline:Mb461ar412dNjTP4ccgIKpjUyOrOsvoBLUVtxq0ItL0ckR7zidd0NZmqTq4/pA==
a=crypto:3 AES_CM_128_HMAC_SHA1_80 inline:Tv2wumcoEWSeHamRt5ClYC84qyFKeMnabKDaKU9R
a=crypto:4 AES_CM_128_HMAC_SHA1_32 inline:fSfESVnbjQ0PuU/OOT3xy+Cmo0LzrLs/xbGIuaCU
m=audio 4000 RTP/SAVP 0 96 97 98 3 99 8 9 120 121 122
a=crypto:1 AES_256_CM_HMAC_SHA1_80 inline:JLQOxHAUlZbYR10eQRathIpfXRBip+UHzUZ3BbgXU7HwTLQ1slqQ5D0b5y/lTg==
a=crypto:2 AES_256_CM_HMAC_SHA1_32 inline:Mb461ar412dNjTP4ccgIKpjUyOrOsvoBLUVtxq0ItL0ckR7zidd0NZmqTq4/pA==
a=crypto:3 AES_CM_128_HMAC_SHA1_80 inline:Tv2wumcoEWSeHamRt5ClYC84qyFKeMnabKDaKU9R
a=crypto:4 AES_CM_128_HMAC_SHA1_32 inline:fSfESVnbjQ0PuU/OOT3xy+Cmo0LzrLs/xbGIuaCU
m=audio 10084 RTP/SAVP 0 101
a=crypto:1 AES_CM_128_HMAC_SHA1_80 inline:h9DgL7/ypydZfiL59TrOraQ1G33+9o61egP5x1sc
a=crypto:2 AES_256_CM_HMAC_SHA1_80 inline:MEErdE+oNRLncGWIKIcS0n9mbxmXeTVRSp0O44vfnGNj5TqZhnmzFjXDmGNezQ==
m=audio 4000 RTP/SAVP 0 101
a=crypto:1 AES_CM_128_HMAC_SHA1_80 inline:DlsZb56rX17Yg4oJiBJYDE5RCL7fbbz93C9bUop1
m=audio 10092 RTP/SAVP 0 120
a=crypto:1 AES_256_CM_HMAC_SHA1_80 inline:gPiHDglRw/0WHN1Ub/TnDtX7CUjykmJQjHNiLgLIkvTpQHNREMJs9tt0W902aA==
```

| Lines | Means |
|---|---|
| first two `m=audio 4000 …` and four `a=crypto` each | alice's INVITE, received twice: once before the 401 challenge, once with her credentials |
| `m=audio 10084 …` and two `a=crypto` | the PBX's own offer to bob, with its keys for that leg |
| `m=audio 4000 RTP/SAVP 0 101` and one `a=crypto` | bob's answer, with his key |
| `m=audio 10092 …` and one `a=crypto` | the PBX's answer to alice, with its key for her leg |

**Task 1.** Copy one SDES key from the PBX's log, the base64 text after `inline:`, into
`/root/answers/sdes-key` on `pbx`:

```bash on:pbx
mkdir -p /root/answers
echo <key> > /root/answers/sdes-key
```

### What happened

- **Every key, in plain text.** Twelve `a=crypto` lines for one call: both directions of both legs,
  plus alice's first INVITE, which the PBX challenged with 401 before it took her offer.
- **TLS did its job.** It kept the keys from eve on the LAN. It was never meant to keep them from the
  server it delivers to.
- **That's the SDES design.** Whoever handles the SIP holds the media keys (RFC 4568 §3). On this
  small network that is one PBX you control; through a carrier's proxies it can be several companies.

```quiz
question: "With SIP over TLS and SDES, who can read alice's SRTP keys?"
choices:
  - text: "alice, bob, and every SIP server that decrypts the INVITE on its way"
    correct: true
    why: "TLS is hop by hop; each SIP server decrypts the message to route it, and the SDES keys are in the SDP (RFC 4568 §3)."
  - text: "Only alice and bob, because TLS encrypts end to end"
    why: "TLS runs between neighbors. The PBX ends alice's connection and reads the INVITE."
  - text: "Nobody, because the keys are hashed"
    why: "The inline: value is the master key and salt in base64, not a hash."
```

## Part 2 — The PBX moves to DTLS-SRTP

### The idea

Asterisk's pjsip endpoint has `media_encryption=dtls`, which "will offer DTLS-SRTP setup", and a set of
`dtls_` options (Asterisk res_pjsip documentation):

| Option | Value here | Means |
|---|---|---|
| `media_encryption` | `dtls` | require SRTP keyed by a DTLS handshake |
| `dtls_verify` | `fingerprint` | check that the phone's certificate matches its `a=fingerprint` |
| `dtls_setup` | `actpass` | offer and accept connections: in an offer, let the other side choose |
| `dtls_fingerprint` | `SHA-256` | the hash used for the PBX's own `a=fingerprint` |
| `dtls_cert_file`, `dtls_private_key` | `pbx.crt`, `pbx.key` | the certificate and key the PBX presents: here the same ones as its TLS transport |

```show
title: An SDES offer to a DTLS-only PBX
text: Step through alice's next call after Task 2. She still offers a=crypto keys; the PBX now accepts only a fingerprint.
simplifies: The 401 challenge and the ACK are left out.
start:
  ports: {pbx:eth1: {text: "dtls only", tone: info}}
simulate:
  - caption: alice offers RTP/SAVP with four a=crypto lines, as in voip-secure-srtp.
    send:
      - {path: [alice, sw1, r1, pbx], label: INVITE (a=crypto ×4), color: "#1c7ed6", pdu: {proto: SIP INVITE in TLS, "m=": "audio 4000 RTP/SAVP 0 …", "a=crypto:1": AES_256_CM_HMAC_SHA1_80}}
  - caption: The PBX has nothing to agree with in that offer. It refuses the call with 488 rather than fall back to SDES.
    send:
      - {path: [pbx, r1, sw1, alice], label: 488 Not Acceptable Here, color: "#c92a2a"}
    ports: {alice:eth1: {text: "call refused", tone: bad}}
```

**Task 2.** Replace the PBX's `media_encryption=sdes` line with DTLS-SRTP for both phones:

```bash on:pbx
sed -i 's#^media_encryption=sdes$#media_encryption=dtls\ndtls_verify=fingerprint\ndtls_setup=actpass\ndtls_fingerprint=SHA-256\ndtls_cert_file=/etc/asterisk/keys/pbx.crt\ndtls_private_key=/etc/asterisk/keys/pbx.key#' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "pjsip show endpoint 1001" | grep -E "^ (media_encryption|dtls_)"
```

| Command | What it does |
|---|---|
| `sed -i 's#^media_encryption=sdes$#…#'` | replace that one line, in the `[phone]` template both 1001 and 1002 use, with the six lines of the table above (`\n` starts a new line) |
| `module reload res_pjsip.so` | Asterisk rereads `pjsip.conf` |
| `pjsip show endpoint 1001 \| grep …` | show 1001's media encryption and DTLS settings |

```text
 dtls_auto_generate_cert            : No
 dtls_ca_file                       : 
 dtls_ca_path                       : 
 dtls_cert_file                     : /etc/asterisk/keys/pbx.crt
 dtls_cipher                        : 
 dtls_fingerprint                   : SHA-256
 dtls_private_key                   : /etc/asterisk/keys/pbx.key
 dtls_rekey                         : 0
 dtls_setup                         : actpass
 dtls_verify                        : Fingerprint
 media_encryption                   : dtls
 media_encryption_optimistic        : false
```

**Predict:** the phones still offer SDES. What will the PBX answer alice's next call?

```bash on:alice
phone call 1002
grep -E "^SIP/2.0 [0-9]" /var/log/phone.log | tail -n 3
```

```text
SIP/2.0 401 Unauthorized
SIP/2.0 100 Trying
SIP/2.0 488 Not Acceptable Here
```

The PBX's log (`grep ERROR /var/log/asterisk/messages | tail -n 1`) says why, as in `voip-secure-srtp`:

```text
[Dec 25 22:18:16] ERROR[200] res_pjsip_session.c:  1001: Couldn't negotiate stream 0:audio-0:audio:sendrecv (nothing)
```

### What happened

- **No fallback.** Like `sdes` in the last lab, `dtls` is a requirement, not a preference
  (`media_encryption_optimistic` stays `no`). An offer with only `a=crypto` gets `488 Not Acceptable Here`.
- **`dtls_verify` shows as `Fingerprint`**, the value set (Asterisk 20 printed `Yes` for it). The documented
  values are `no`, `fingerprint`, `certificate` (check the certificate itself, against a CA, certificate
  authority, given in `dtls_ca_file`) and `yes` (both).
- **The PBX's certificate does double duty.** It already identifies the PBX on its TLS transport; now
  it is also the certificate whose hash goes into the PBX's `a=fingerprint`.

```quiz
question: "Why does the PBX answer an SDES offer with 488 instead of using SDES anyway?"
choices:
  - text: "media_encryption=dtls requires DTLS-SRTP, and an offer with only a=crypto lines has no DTLS to agree to"
    correct: true
    why: "Asterisk's res_pjsip documentation: dtls means res_pjsip will offer DTLS-SRTP setup; with media_encryption_optimistic off there is no fallback."
  - text: "The phones' TLS certificates expired"
    why: "Registration and the INVITE still arrive over TLS; the refusal is about the media offer."
  - text: "SDES and DTLS can't be used on the same PBX"
    why: "Each endpoint has its own media_encryption; here both phones share one template."
```

## Part 3 — The phones, the fingerprints and the handshake

### The idea

pjsua's `--srtp-keying` picks the keying method for the offers a phone makes: `0` is SDES (the default),
`1` is DTLS (`pjsua --help`). Keep `--use-srtp=2` (mandatory) and `--srtp-secure=1` (SIP must be TLS):
the fingerprints need the SDP to arrive unchanged.

```show
title: alice calls bob with DTLS-SRTP
text: Step through alice's leg of the call, as her phone log and a capture on alice–sw1 show it. bob's leg runs the same way with the PBX offering.
simplifies: "The 401 challenge, 100 Trying, the ACK and bob's leg are left out; RTCP on the next port up gets its own handshake, not drawn. The DTLS flights are summarized (RFC 6347). The SDP values are from one run of this lab, the use_srtp and cipher values from the hex of the hellos in another (Dec 25)."
tables:
  "alice's leg":
    columns: [item, value]
    rows: []
simulate:
  - caption: alice offers DTLS-SRTP on her port 4002, with a=setup:actpass and the SHA-256 fingerprint of her own certificate. There is no a=crypto line.
    send:
      - {path: [alice, sw1, r1, pbx], label: INVITE (fingerprint), color: "#1c7ed6", pdu: {proto: SIP INVITE in TLS, "m=": "audio 4002 UDP/TLS/RTP/SAVP 0 …", "a=setup": actpass, "a=fingerprint": "SHA-256 A9:8E:CF:B2:…"}}
    tables: {"alice's leg": {set: [["alice offers", "actpass, her fingerprint"]]}}
  - caption: The PBX answers active, with the fingerprint of pbx.crt. Active means the PBX opens the handshake, so it is the DTLS client and alice the server.
    send:
      - {path: [pbx, r1, sw1, alice], label: 200 OK (setup:active), color: "#2b8a3e", pdu: {proto: SIP 200 OK in TLS, "m=": "audio 10004 UDP/TLS/RTP/SAVP 0 120", "a=setup": active, "a=fingerprint": "SHA-256 81:0D:8D:5A:…"}}
    tables: {"alice's leg": {set: [["DTLS client", "the PBX (active)"], ["DTLS server", "alice"]]}}
  - caption: On the media ports, the PBX sends a ClientHello with use_srtp, offering two SRTP profiles. alice answers with a ServerHello that picks one, and her certificate.
    send:
      - {path: [pbx, r1, sw1, alice], label: ClientHello (use_srtp), color: "#7048e8", pdu: {proto: DTLS ClientHello, ports: "10004 → 4002", use_srtp: "0x0001, 0x0002"}}
      - {path: [alice, sw1, r1, pbx], label: ServerHello + cert, color: "#7048e8", at: 0.9, pdu: {proto: DTLS ServerHello, use_srtp: 0x0001, cipher: ECDHE-RSA-AES256-GCM-SHA384}}
    tables: {"alice's leg": {set: [["SRTP profile", "SRTP_AES128_CM_HMAC_SHA1_80"]]}}
  - caption: Each side checks the other's certificate against the fingerprint from the SDP, finishes the handshake, and derives the SRTP keys from it. Then the 182-byte SRTP packets flow on the same port.
    send:
      - {path: [alice, sw1, r1, pbx], label: SRTP, color: "#e8590c", pdu: {proto: SRTP, header: 12 bytes (clear), payload: 160 bytes (encrypted), auth tag: 10 bytes}}
    ports: {alice:eth1: {text: "fingerprint OK", tone: ok}}
```

**Task 3.** On `alice` and `bob`, key SRTP with DTLS, then restart the phone:

```bash on:alice
sed -i 's#^--srtp-secure=1$#--srtp-secure=1\n--srtp-keying=1#' /etc/pyite/phone.cfg
phone restart
```

```bash on:bob
sed -i 's#^--srtp-secure=1$#--srtp-secure=1\n--srtp-keying=1#' /etc/pyite/phone.cfg
phone restart
```

The `sed` adds `--srtp-keying=1` after the `--srtp-secure=1` line that `voip-secure-srtp` put in the
phone's options.

### See it

Call bob from alice, wait for it to connect, hang up, and read what alice's phone logged:

```bash on:alice
phone call 1002
```

```bash on:alice
grep -E "^m=audio|^a=(crypto|setup|fingerprint)|DTLS-SRTP|SRTP started" /var/log/phone.log | tail -n 12 | cut -c1-110
```

```text
a=fingerprint:SHA-256 A9:8E:CF:B2:F0:A8:48:DF:41:29:E1:6C:B9:AB:BE:73:E7:C4:F8:AF:BE:0D:6D:38:1A:81:01:46:36:B
m=audio 4002 UDP/TLS/RTP/SAVP 0 96 97 98 3 99 8 9 120 121 122
a=setup:actpass
a=fingerprint:SHA-256 A9:8E:CF:B2:F0:A8:48:DF:41:29:E1:6C:B9:AB:BE:73:E7:C4:F8:AF:BE:0D:6D:38:1A:81:01:46:36:B
22:23:26.196     dtls0xfbab802ff5e0  DTLS-SRTP RTP channel negotiation initiated as server
m=audio 10004 UDP/TLS/RTP/SAVP 0 120
a=setup:active
a=fingerprint:SHA-256 81:0D:8D:5A:1C:E8:2B:78:C7:56:30:41:39:DA:27:9D:4F:CE:9B:25:2D:71:1A:9D:E3:6E:C5:87:01:E
22:23:26.198     dtls0xfbab802ff5e0  DTLS-SRTP RTCP channel negotiation initiated as server
22:23:26.205     dtls0xfbab802ff5e0 !DTLS-SRTP negotiation for RTP channel completed!
22:23:26.452     srtp0xfbab80256b70  SRTP started, keying=DTLS-SRTP, crypto=AES_CM_128_HMAC_SHA1_80
22:23:26.455     dtls0xfbab802ff5e0  DTLS-SRTP negotiation for RTCP channel completed!
```

| Lines | Means |
|---|---|
| `m=audio 4002 UDP/TLS/RTP/SAVP`, `a=setup:actpass`, `a=fingerprint:SHA-256 A9:8E:…` | alice's offer (the first fingerprint line is the end of her first INVITE, the one challenged with 401) |
| `m=audio 10004 …`, `a=setup:active`, `a=fingerprint:SHA-256 81:0D:…` | the PBX's answer |
| `RTP channel negotiation initiated as server`, then `RTCP …` | alice waits for the ClientHello: the PBX is active. RTP and RTCP each get a handshake |
| `negotiation for RTP channel completed!` | the handshake finished and the certificate matched the PBX's fingerprint |
| `SRTP started, keying=DTLS-SRTP, crypto=AES_CM_128_HMAC_SHA1_80` | the keys came from the handshake |

Is `81:0D:…` really the PBX's certificate? (`cut -c1-110` trimmed the last characters of each fingerprint line.) Hash the file the PBX presents:

```bash on:pbx
openssl x509 -in /etc/asterisk/keys/pbx.crt -noout -fingerprint -sha256
```

`openssl x509` reads a certificate (`-in`), doesn't print the certificate itself (`-noout`), and
prints its SHA-256 fingerprint (`-fingerprint -sha256`).

```text
sha256 Fingerprint=81:0D:8D:5A:1C:E8:2B:78:C7:56:30:41:39:DA:27:9D:4F:CE:9B:25:2D:71:1A:9D:E3:6E:C5:87:01:E3:39:1A
```

### What happened

- **The SDP lost its secret.** No `a=crypto`, no `inline:`. What's left is a port, a role and a hash.
- **The roles follow `a=setup`.** alice offered `actpass`; the PBX chose `active`, the choice RFC 5763
  §5 recommends for an answerer, and sent the ClientHello. On bob's leg the PBX offers and bob answers
  `active`, so there bob is the client.
- **The fingerprint is the PBX's certificate.** The hash in its `a=fingerprint` is the SHA-256 of
  `pbx.crt`, byte for byte. alice's phone checked the certificate in the handshake against it.
- **Same SRTP on the wire.** Still 182-byte packets: SRTP itself didn't change, only how it got its keys.

```quiz
question: "In alice's leg, the PBX's 200 OK says a=setup:active. Which side sends the DTLS ClientHello?"
choices:
  - text: "The PBX: the active side starts the handshake, so it is the DTLS client"
    correct: true
    why: "RFC 5763 §5: whichever party is active must initiate a DTLS handshake by sending a ClientHello."
  - text: "alice, because she made the offer"
    why: "The offerer says actpass and lets the answerer choose; the PBX chose active."
  - text: "Both, and the first ClientHello wins"
    why: "a=setup gives each side one role, so only one sends a ClientHello."
```

## Part 4 — What the listener sees

### The idea

eve can capture every DTLS packet on the media ports. The handshake isn't secret: in DTLS 1.2 the
hellos and certificates go in the clear. What makes it safe is the key exchange in the chosen cipher
suite, ECDHE (Elliptic-Curve Diffie-Hellman Ephemeral): each side sends a public value, keeps a private
one, and both compute the same secret that never crosses the wire. Even if eve had the whole SDP, from
the PBX's log, she would have two certificate hashes and no key.

```show
title: eve's capture of a DTLS-SRTP call
text: Step through what eve holds after one call. Compare the last column with voip-secure-srtp, where the keys were in the SDP.
simplifies: bob's leg is the same and left out; the handshake is reduced to the parts eve can read.
tables:
  "eve holds":
    columns: [item, can she read it]
    rows: []
simulate:
  - caption: The SIP is inside TLS, so eve gets no SDP at all. Suppose she got it anyway, from a debug log like the PBX's in Part 1.
    send:
      - {path: [alice, sw1, eve], label: TLS records, color: "#495057"}
    tables: {"eve holds": {set: [["SDP (if leaked)", "two fingerprints, no key"]]}}
  - caption: The DTLS hellos and certificates cross the LAN in the clear. eve reads the profile the server picked, the cipher suite, and the certificates the fingerprints point to.
    send:
      - {path: [pbx, r1, sw1, eve], label: ClientHello copy, color: "#7048e8"}
      - {path: [alice, sw1, eve], label: ServerHello copy, color: "#7048e8", at: 0.6}
    tables: {"eve holds": {set: [["SRTP profile, cipher", "yes: in the hellos"], ["certificates", "yes: public"]]}}
  - caption: The key exchange is ECDHE. eve sees both public values but neither private one, so she can't compute the secret, and the SRTP stays noise to her.
    send:
      - {path: [alice, sw1, eve], label: SRTP copy, color: "#e8590c"}
    tables: {"eve holds": {set: [["SRTP keys", "no: never sent"]]}}
```

### See it

**Predict:** eve's `rtp-listen` turned SDES-keyed SRTP into noise in the last lab. Does DTLS-SRTP give
her anything more to work with?

On `eve`, capture the DTLS handshake packets, then call from alice:

```bash on:eve
timeout 15 tcpdump -nn -i eth1 -w /tmp/dtls.pcap "udp and udp[8] = 22"
```

| Argument | Means |
|---|---|
| `timeout 15` | stop after 15 seconds |
| `-nn -i eth1 -w /tmp/dtls.pcap` | numeric addresses and ports, capture on `eth1`, save to a file |
| `"udp and udp[8] = 22"` | UDP whose first payload byte (offset 8, after the 8-byte UDP header) is 22, the DTLS record type for handshake messages; by RFC 5764 §5.1.2 nothing else on the port starts with 22 |

```bash on:alice
phone call 1002
```

Back on eve (after the 15 seconds), list the packets, then look inside the ServerHello on alice's leg:

```bash on:eve
tcpdump -nn -r /tmp/dtls.pcap 2>/dev/null | cut -c17-
tcpdump -nn -r /tmp/dtls.pcap -x "src host 10.0.1.11 and udp[21] = 2" 2>/dev/null
```

`-r` reads the file back; `2>/dev/null` hides tcpdump's "reading from file" line; `cut -c17-` drops the
timestamp. `udp[21] = 2` keeps packets whose handshake message type (13 bytes into the record, after the
DTLS record header) is 2, ServerHello; `-x` prints each packet in hexadecimal.

You will see the call's handshake packets in eve's terminal. The output below was captured on alice's
link (`alice` eth1) during one call, with the same filter, not on eve. `sw1` learns no addresses and
floods every frame out of every port, which is why bob's packets to the PBX show up on alice's link too.

```text
IP 10.0.1.12.4002 > 10.0.10.10.10006: UDP, length 222
IP 10.0.1.12.4003 > 10.0.10.10.10007: UDP, length 222
IP 10.0.10.10.10076 > 10.0.1.11.4002: UDP, length 220
IP 10.0.10.10.10077 > 10.0.1.11.4003: UDP, length 220
IP 10.0.1.11.4002 > 10.0.10.10.10076: UDP, length 1372
IP 10.0.1.11.4003 > 10.0.10.10.10077: UDP, length 1372
IP 10.0.10.10.10007 > 10.0.1.12.4003: UDP, length 1200
IP 10.0.10.10.10007 > 10.0.1.12.4003: UDP, length 255
IP 10.0.1.12.4003 > 10.0.10.10.10007: UDP, length 1245
IP 10.0.10.10.10007 > 10.0.1.12.4003: UDP, length 986
IP 10.0.10.10.10077 > 10.0.1.11.4003: UDP, length 1200
IP 10.0.10.10.10077 > 10.0.1.11.4003: UDP, length 153
IP 10.0.1.11.4003 > 10.0.10.10.10077: UDP, length 1262
IP 10.0.10.10.10006 > 10.0.1.12.4002: UDP, length 1200
IP 10.0.10.10.10006 > 10.0.1.12.4002: UDP, length 255
IP 10.0.10.10.10076 > 10.0.1.11.4002: UDP, length 1200
IP 10.0.10.10.10076 > 10.0.1.11.4002: UDP, length 153
IP 10.0.1.12.4002 > 10.0.10.10.10006: UDP, length 1245
IP 10.0.10.10.10006 > 10.0.1.12.4002: UDP, length 986
IP 10.0.1.11.4002 > 10.0.10.10.10076: UDP, length 1262
```

| Packets | Means |
|---|---|
| `10.0.1.12.4002 > 10.0.10.10.10006`, length 222 | bob's ClientHello to the PBX: on bob's leg, bob is active |
| `10.0.10.10.10076 > 10.0.1.11.4002`, length 220 | the PBX's ClientHello to alice: on alice's leg, the PBX is active |
| `10.0.1.11.4002 > …`, length 1372 | alice's whole flight: ServerHello, her certificate, her ECDHE public value, a request for the PBX's certificate |
| lengths 1200 and 153, then 1262 | the PBX's next flight (its certificate and its half of the key exchange) in two packets, then alice's reply that ends the handshake |
| the same on port 4003 | a second handshake, for RTCP |

The first ServerHello from alice in that capture on alice's link starts like this (the first eight lines of 88):

```text
01:08:30.073319 IP 10.0.1.11.4002 > 10.0.10.10.10076: UDP, length 1372
	0x0000:  4500 0578 d19b 4000 4011 44c5 0a00 010b
	0x0010:  0a00 0a0a 0fa2 275c 0564 6b7a 16fe fd00
	0x0020:  0000 0000 0000 0000 5202 0000 4600 0000
	0x0030:  0000 0000 46fe fdd6 322c b017 9a00 e583
	0x0040:  d96f ff84 ec7e b54b a4c4 8a3b f71e 880d
	0x0050:  edf6 a7b5 7984 1d00 c030 0000 1eff 0100
	0x0060:  0100 000b 0004 0300 0102 0023 0000 000e
	0x0070:  0005 0002 0001 0000 1700 0016 fefd 0000
```

The UDP payload starts at `16 fe fd` on line `0x0010`: record type 22 (handshake), version DTLS 1.2.
Two lines down, `02` is the ServerHello. On line `0x0050`, after the random value, `00` (no session ID)
is followed by `c030`, the cipher suite: TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384 (RFC 5289 §3.2). At the
end of line `0x0060`, find `000e`, the `use_srtp` extension type. After it come two lengths (`0005`, then
`0002`) and the profile the server chose. RFC 5764 §4.1.2 names them:

| Value | Profile |
|---|---|
| `0x0001` | `SRTP_AES128_CM_HMAC_SHA1_80` |
| `0x0002` | `SRTP_AES128_CM_HMAC_SHA1_32` |

**Task 4.** Write the name of the profile alice's ServerHello chose into `/root/answers/srtp-profile`
on `eve`:

```bash on:eve
echo <profile> > /root/answers/srtp-profile
```

### What happened

- **The handshake is on the media ports.** Each leg shows two handshakes, one on the RTP port (an even
  number such as 4002) and one on the RTCP port just above it, since these phones don't put RTCP on the
  RTP port.
- **alice's media reaches eve's port.** `sw1` floods every frame to every port. In one run of this lab,
  during a DTLS-SRTP call, eve's own capture of alice's stream read:

  ```text
  150 RTP packets from 10.0.1.11, UDP payload 182 bytes, payload type 0
  RMS     amplitude:     0.311301
  Rough   frequency:         1808
  ```

  The rough frequency is about 1808 Hz, not alice's 440 Hz tone: the audio is encrypted, so it decodes
  to noise.
- **The handshake gives away the negotiation, not the result.** Its hellos carry the offered and chosen
  profiles, the cipher suite and the certificates, all readable without a key. The profile you found matches `crypto=AES_CM_128_HMAC_SHA1_80` in alice's
  log: the same suite under its SDES name.
- **The keys exist only at the two ends.** They come from the ECDHE secret through the exporter
  (RFC 5764 §4.2). The PBX's log, which held every SDES key in Part 1, now holds only fingerprints.
- **The PBX still has the voice.** It is one end of both legs, so it decrypts and re-encrypts. DTLS-SRTP
  takes the keys out of SIP servers that only forward the call, not out of the media endpoint.

```quiz
question: "eve has a copy of the whole SDP of a DTLS-SRTP call and the full DTLS handshake. Why can't she decrypt the voice?"
choices:
  - text: "The SDP holds only certificate fingerprints, and the SRTP keys come from an ECDHE exchange whose private values never cross the wire"
    correct: true
    why: "RFC 5763 §5: the SDP carries the fingerprint; RFC 5764 §4.2: the keys are exported from the DTLS handshake."
  - text: "The handshake is encrypted from the first packet"
    why: "The DTLS 1.2 hellos and certificates are in the clear; eve just read the profile from them."
  - text: "The fingerprint is a secret only the phones know"
    why: "It's a hash of a certificate the handshake itself sends in the clear."
```

```quiz
question: "Why must the SIP stay inside TLS even with DTLS-SRTP?"
choices:
  - text: "Someone who can change the SDP can put in their own fingerprint and sit in the middle of the handshake"
    correct: true
    why: "RFC 5763 §8: the handshake is safe as long as each side can verify the integrity of the SDP it received."
  - text: "DTLS needs the SIP's TLS keys"
    why: "The DTLS handshake is separate; it shares nothing with the SIP's TLS connection."
  - text: "Without TLS the SDP would show the SRTP keys"
    why: "There are no keys in a DTLS-SRTP SDP; the risk is someone changing the fingerprint."
```

## Security lens

- **A changed fingerprint is a hijack.** Someone who can rewrite the SDP (a compromised proxy, plain-UDP
  SIP) can swap in their own fingerprint and relay the media. Keep SIP in TLS, and the phones'
  `--srtp-secure=1`.
- **Logs no longer leak keys, but still leak calls.** `pjsip set logger on` shows who called whom and
  when. Turn it off after debugging: `asterisk -rx "pjsip set logger off"`.
- **The PBX is still an endpoint.** It decrypts every call to bridge it (`direct_media=no`). Whoever
  controls it can listen; keep its access tight.
- **Watch for failed handshakes.** A wrong fingerprint ends the call's media at once. On a phone,
  `grep -i dtls /var/log/phone.log` shows each handshake and why one failed.

## Summary

- TLS protects one hop at a time. The PBX decrypts every SIP message, so you found every SDES key of a call in its log.
- DTLS-SRTP makes the keys in a handshake on the media port, and they are never sent.
- The SDP carries only a certificate fingerprint and a role. It holds no secret, but it must arrive unchanged, so the SIP stays inside TLS.
- You made the PBX require DTLS-SRTP. It refused an SDES offer with 488, and calls worked once both phones used the new method.
- The side that answers active sends the ClientHello. On alice's leg that was the PBX.
- eve could read the handshake's hellos, the cipher suite and the certificates, but not the keys, because the private values of the key exchange never cross the wire.
- The voice packets are the same SRTP as before, and the PBX still decrypts both legs.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hop | One connection between two neighbors on the path of a SIP message | TLS protects a hop, not the message |
| DTLS | TLS adapted to UDP, with numbered records and retransmission in the handshake | DTLS-SRTP: a handshake on the media port |
| DTLS-SRTP | SRTP whose keys come from a DTLS handshake on the media port | DTLS-SRTP: a handshake on the media port |
| ClientHello and ServerHello | The first messages of the handshake: one offers, the other picks | DTLS-SRTP: a handshake on the media port |
| SRTP profile | The named choice of cipher and tag that the handshake agrees on | DTLS-SRTP: a handshake on the media port; Part 4 |
| Key exporter | The TLS function that turns the handshake's secret into SRTP keys | DTLS-SRTP: a handshake on the media port |
| Fingerprint | A hash of the certificate that a side will present | What the SDP carries instead |
| Setup role | Who starts the handshake: active starts it, passive waits, actpass can do either | What the SDP carries instead |
| ECDHE | A key exchange in which each side sends a public value and keeps a private one | Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-secure-dtls
```

## Further consideration

1. With `direct_media=yes`, alice and bob would handshake with each other. What would the PBX then
   hold, and what would an administrator lose when debugging one-way audio?
2. RFC 8842 adds `a=tls-id` to tell a new DTLS association from an old one. When would a phone need a
   new handshake in the middle of a call?

## Reference

- [RFC 5763](https://www.rfc-editor.org/rfc/rfc5763.html): DTLS-SRTP framework, `a=fingerprint` and `a=setup` (§5), self-signed certificates (§1), the profile in the examples (§7.1), why the SDP needs integrity (§8) (Concepts, Parts 3, 4)
- [RFC 5764](https://www.rfc-editor.org/rfc/rfc5764.html): DTLS extension for SRTP, `use_srtp` (§4.1), the profiles (§4.1.2), key export (§4.2), one port for DTLS and RTP (§5.1.2) (Concepts, Parts 3, 4)
- [RFC 8842](https://www.rfc-editor.org/rfc/rfc8842.html): updates RFC 5763: `a=setup:actpass` in every offer (§5.2), `a=tls-id` (§4) (Concepts, Further consideration)
- [RFC 4568](https://www.rfc-editor.org/rfc/rfc4568.html): SDES; hop-by-hop TLS doesn't protect the keys from SIP proxies (§3), end-to-end protection of the SDP (§8.3) (Concepts, Part 1)
- [RFC 6347 §3](https://www.rfc-editor.org/rfc/rfc6347.html#section-3), E. Rescorla and N. Modadugu, January 2012: why TLS breaks on datagrams (record integrity tied to implicit sequence numbers, a handshake that assumes reliable delivery) and DTLS's minimal-change design (Concepts, Introduction)
- [RFC 5764 §1](https://www.rfc-editor.org/rfc/rfc5764.html#section-1), D. McGrew and E. Rescorla, May 2010: DTLS data transfer less optimized for RTP than SRTP; SRTP has no key management; DTLS-SRTP combines them (Concepts, Introduction)
- [RFC 5763 §1](https://www.rfc-editor.org/rfc/rfc5763.html#section-1), J. Fischl, H. Tschofenig and E. Rescorla, May 2010: the goal, devices with no prior relationship, no trust in every signaling element, no CA-signed certificates needed (Concepts, Introduction)
- [RFC 6347](https://www.rfc-editor.org/rfc/rfc6347.html): DTLS 1.2: the record header with its epoch and 48-bit sequence number (§4.1), version `{254, 253}` (`fe fd`, §4.1), the ClientHello and HelloVerifyRequest exchange (§4.2.1) (Parts 3, 4)
- [RFC 5246 §6.2.1](https://www.rfc-editor.org/rfc/rfc5246.html#section-6.2.1) and [§7.4](https://www.rfc-editor.org/rfc/rfc5246.html#section-7.4): TLS 1.2, which DTLS 1.2 builds on: content type 22 for handshake records, handshake type 2 for ServerHello (Part 4)
- [RFC 5289 §3.2](https://www.rfc-editor.org/rfc/rfc5289.html#section-3.2): cipher suite `0xC030`, TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384 (Parts 3, 4)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `media_encryption=dtls`, `dtls_verify`, `dtls_setup`, `dtls_fingerprint`, `dtls_cert_file`, `dtls_private_key` (Part 2)
