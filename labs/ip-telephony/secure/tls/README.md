# SIP over TLS: hide the signaling

## Introduction

**The problem.** A Session Initiation Protocol (SIP) call is set up in plain text. Anyone who can
see the packets on the way, on a shared office network for example, can read who calls whom, the
phone system's addresses and the digest responses that phones send to prove who they are. The SIP
standard, Request for Comments (RFC) 3261, lists these threats itself (§26). Its answer for the
signaling is Transport Layer Security (TLS), the same kind of encryption web browsers use, run hop
by hop between each phone and its server.

**Where it came from.** `voip-reading-sip-security` tells the story of the defenses of Voice over Internet Protocol (VoIP) and when
each standard came out. This lab meets one part of it closely. RFC 3261 left the meaning of the
secure `sips:` address vague, and RFC 5630, written by François Audet and published in October
2009, set the rules down; Concepts below quotes why.

**Where this lab fits.** This is the first of three labs in the secure series of the IP telephony
module. It hides the signaling. Next, `voip-secure-srtp` hides the voice, and `voip-secure-dtls`
keeps the voice keys out of the signaling altogether. It comes after the dial-plans series, whose
last lab is `voip-dial-plans-caller-id`.

## Before you start

This lab assumes you can read a call's signaling in a capture, and know in outline how a listener or an
impostor attacks a phone call. These lessons cover that:

- `voip-call-flow-hold`: SIP (Session Initiation Protocol) requests and responses, dialogs, and SDP
  (Session Description Protocol).
- `voip-reading-sip-security`: the threats and the two fixes, TLS (Transport Layer Security) and
  SRTP (Secure Real-time Transport Protocol). It explains the ideas in this lab in more depth.

Capture on the `alice`–`sw1` link with the **SIP** preset (it covers ports 5060 and 5061). eve's view is
in her terminal. Task 1 writes an answer on `eve`, Task 2 changes the PBX (private branch exchange), Task 3 changes both
phones.

## Scenario

The office has two desk phones, `alice` (1001) and `bob` (1002), on one LAN (local area network), and an
Asterisk PBX in the server room. Everything works, and everything is in plain
text. `eve`, a laptop plugged into the same switch, only listens.

In this lab you first read a call the way eve does. Then you move the phones' SIP into TLS, until her capture holds nothing she can read.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua) | `10.0.1.12/24`, gateway `10.0.1.1` |
| `eve` | a laptop on the office LAN that listens | `10.0.1.66/24`, gateway `10.0.1.1` |
| `sw1` | office LAN switch, set up to flood every frame to every port | — |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 `10.0.1.1/24` → office LAN |
| `pbx` | Asterisk 22 PBX: registrar, dial plan, media | `10.0.10.10/24`, gateway `10.0.10.1` |

> **What's real here.** The SIP, the digest challenge, the certificates and the TLS are real: Asterisk
> on the PBX and pjsua (a command-line SIP phone) on the phones, with OpenSSL. Three things are
> arranged for the lab:
>
> - **How eve sees the traffic.** `sw1` learns no addresses (its aging time is 0), so it behaves like
>   an old hub or a mirror port: every frame alice or bob sends also comes out of eve's port. On a
>   normal switch, eve would get the same view with ARP (Address Resolution Protocol) spoofing; the
>   security labs show that attack.
> - **The office's CA (certificate authority)** is made by the PBX itself when the lab starts, with new
>   keys on every deploy, so the lab needs no outside service. Its certificates last 30 days.
> - **How the phones get the CA.** They download it from the PBX over plain HTTP (Hypertext Transfer Protocol). Real phones have it
>   built in, or fetch it over a channel that is itself protected (see **Security lens**).

## Concepts for this lab

`voip-reading-sip-security` explains these in depth; this is what the lab uses.

### What plain SIP tells a listener

SIP over UDP (User Datagram Protocol) is plain text, like an email header. Anyone who sees the packets
reads every line:

- who calls whom: the `From` and `To` headers;
- the phone's address and software: `Contact` and `User-Agent`;
- where the voice will go: the SDP body, with the `c=` address and the
  `m=` port and codecs.

### Digest authentication, and what a listener does with it

**The gist:** the phone proves it knows the password without sending it. It mixes the password with a
fresh random value from the PBX and sends only the result.

Step by step (RFC, Request for Comments, 2617 §3.2.2, used by SIP in RFC 3261 §22):

1. The phone sends a REGISTER or INVITE.
2. The PBX refuses it with `401 Unauthorized` and a **nonce**, a random value used once.
3. The phone computes a **hash**, a fixed-size fingerprint of some text, over its username, the realm
   (the PBX's name for its password list), the password, the nonce and the request.
4. It repeats the request with an `Authorization` header that carries that hash as `response`.
5. The PBX computes the same hash with the password it stores. If they match, the phone is in.

The password never crosses the wire. But everything else that went into the hash does. So someone who
records one exchange can try a list of likely passwords against it, at leisure, as fast as their
computer can hash (RFC 2617 §4.7). The hash here is MD5 (Message Digest 5), which is fast to compute,
so weak passwords fall quickly.

### TLS: a private, checked pipe for SIP

TLS runs over TCP (Transmission Control Protocol). It starts with a **handshake**, the opening exchange
in which the two ends agree how to encrypt. Then it does two jobs.

- **It encrypts** everything inside it. A listener sees only TLS records: a 5-byte header (record type,
  version, length) and then ciphertext (RFC 5246 §6.2).
- **It authenticates the server.** The PBX shows a **certificate**: a signed statement that a public key
  belongs to a named server. The phone checks two things. First, that a CA it trusts signed it. Second,
  that the certificate names the address the phone dialed, in its `subjectAltName` field (RFC 5280
  §4.2.1.6).

SIP over TLS uses TCP port 5061 by default (RFC 3261 §26.2.1).

**Why TLS, and not something lower down.** RFC 3261 weighed two ways to protect signaling: TLS and
IPsec (Internet Protocol security, which encrypts at the network layer). It describes IPsec as best where hosts
already trust each other or adding security to the SIP software itself would be hard, and TLS as
"most suited to architectures in which hop-by-hop security is required between hosts with no
pre-existing trust association", trust that is then built from certificates
([RFC 3261 §26.2.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-26.2.1)).

The spec makes TLS a duty for the servers: proxies, redirect servers and registrars MUST implement it, and phones are strongly recommended to
be able to start it ([RFC 3261 §26.3.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-26.3.1)).
The cost is that TLS needs a connection, so SIP moves from UDP to TCP, and each server needs a
certificate the phones can check, which is Part 2's work.

TLS protects one hop: phone to PBX. The PBX decrypts, reads the request and sends it on over a second
connection (RFC 3261 §26.4.3). It's a sealed envelope between two post offices, not between the two
people writing.

### `sips:` instead of `sip:`

A SIP address is a URI (Uniform Resource Identifier), like `sip:1002@10.0.10.10`. Writing it as
`sips:1002@10.0.10.10` asks for TLS on **every** hop to the destination (RFC 3261 §26.2.2, tightened by
RFC 5630 §4).

That tightening had a cause. RFC 5630 opens by saying the
meaning of the secure SIP URI scheme and of TLS were "underspecified" in RFC 3261 "and have been a source of
confusion for implementers" ([RFC 5630 §1](https://www.rfc-editor.org/rfc/rfc5630.html#section-1)). The
fold at the end of this lab shows one case of it, met while this lab was built.

This lab's phones register with `sips:10.0.10.10` and call `sips:1001@10.0.10.10` and
`sips:1002@10.0.10.10`.

<details class="deeper"><summary>Going deeper: <code>transport=tls</code>, and the answer to a <code>sips:</code> request</summary>

- The older `;transport=tls` parameter only says "use TLS for this next hop". RFC 3261 deprecated it,
  and RFC 5630 §5.1.1 tells phones not to use it.
- A `sips:` request also binds the answer: the Contact in a response to it must be a `sips:` URI too
  (RFC 3261 §12.1.1), or the dialog isn't secure. The fold at the end of this lab tells how that bit
  while this lab was built.

</details>

## Part 1 — What eve reads

### The idea

eve does nothing clever: she runs tcpdump, a packet capture tool, on her own port. Because the
signaling is plain UDP on port 5060, the messages arrive as readable text, with the SDP inside.

```show
title: A call in plain SIP, as eve sees it
text: Step through the start of a call. sw1 floods each packet to eve's port too.
simplifies: eve's copy is drawn only for the first INVITE, but sw1 floods every frame to her. 100 Trying, 180 Ringing, the 200 OK to alice and the ACK are left out.
tables:
  "what eve has read":
    columns: [field, value]
    rows: []
simulate:
  - caption: alice dials 1002. Her INVITE crosses sw1 and r1 to the PBX; sw1 floods a copy to eve, who reads the caller, the number and where alice wants her voice sent.
    send:
      - path: [alice, sw1, r1, pbx]
        label: INVITE 1002
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:1002@10.0.10.10", From: "Alice <sip:1001@…>", "c=": "IN IP4 10.0.1.11", "m=": "audio 4000 RTP/AVP 0 …"}
      - {path: [alice, sw1, eve], label: copy, color: "#c92a2a", at: 0.4}
    tables: {"what eve has read": {set: [["caller", "Alice, 1001, 10.0.1.11"], ["called", "1002"], ["alice's media", "10.0.1.11 port 4000, G.711"]]}}
  - caption: The PBX challenges with 401 and a nonce. alice repeats the INVITE with her digest answer, which eve copies too. Every input to the hash except the password is now in eve's capture.
    send:
      - {path: [pbx, r1, sw1, alice], label: 401 nonce, color: "#e67700"}
      - path: [alice, sw1, r1, pbx]
        label: INVITE + Authorization
        color: "#1c7ed6"
        at: 0.9
        pdu: {proto: SIP INVITE, username: "1001", realm: asterisk, algorithm: MD5, response: "6011ce79…"}
        new: [response]
    tables: {"what eve has read": {set: [["digest", "username 1001, nonce, response, MD5"]]}}
  - caption: The PBX calls bob on a second leg; bob answers with his own address. eve now knows who called whom, a hash to attack offline, and both ends of the voice.
    send:
      - {path: [pbx, r1, sw1, bob], label: INVITE, color: "#1c7ed6"}
      - {path: [bob, sw1, r1, pbx], label: 200 OK, color: "#2b8a3e", at: 0.9}
    tables: {"what eve has read": {set: [["bob's media", "10.0.1.12 port 4000"]]}}
```

### See it

Watch alice's link while she calls bob:

```show
title: SIP on the office LAN, live
text: Press ▶ Live, then run the call below on alice. Every message is readable SIP on port 5060.
live:
  link: alice:eth1
  filter: SIP
  match: REGISTER|INVITE|401|200|ACK|BYE
```

Start eve listening for 12 seconds (or use the **Tests** panel, "eve listens to the SIP on the LAN"):

```bash on:eve
timeout 12 tcpdump -l -nn -A -s 0 -i eth1 port 5060 | grep -aE "INVITE sip|SIP/2.0 [0-9]|^From|^To|^Authorization|^c=|^m="
```

| Part | Means |
|---|---|
| `timeout 12` | stop tcpdump after 12 seconds |
| `-l` | print each line at once, so `grep` sees it straight away |
| `-nn` | show addresses and port numbers, not names |
| `-A` | print each packet's contents as text |
| `-s 0` | capture whole packets, not just their first bytes |
| `-i eth1` | listen on eve's LAN port |
| `port 5060` | only packets to or from the plain SIP port |
| `grep -aE "…"` | keep only the interesting lines: request lines, response lines, `From`, `To`, `Authorization`, `c=` and `m=`. `-a` reads binary as text, `-E` allows the `\|` "or" list |

and, within those 12 seconds, call bob (`phone` drives the phone; `phone hangup` ends every call):

```bash on:alice
phone call 1002; sleep 3; phone hangup
```

Trimmed to one copy of each line, eve read (your tags and nonces will differ):

```text
INVITE sip:1002@10.0.10.10 SIP/2.0
From: "Alice" <sip:1001@10.0.10.10>;tag=c8d61176-11db-4b64-a2cd-c701b4cb05d2
To: sip:1002@10.0.10.10
User-Agent: PJSUA v2.14.1 Linux-6.8.0.151/aarch64
m=audio 4000 RTP/AVP 0 96 97 98 3 99 8 9 120 121 122
c=IN IP4 10.0.1.11
SIP/2.0 401 Unauthorized
INVITE sip:1002@10.0.10.10 SIP/2.0
Authorization: Digest username="1001", realm="asterisk", nonce="1797411805/bfe041d6483e83157225ae6aedf80a25", uri="sip:1002@10.0.10.10", response="6011ce79a7ab2ad790b3fb1024d0c4cd", algorithm=MD5, cnonce="0fde5069a78844efa290fe0aa9a0c411", opaque="7074d8a52ec71963", qop=auth, nc=00000001
INVITE sip:1002@10.0.1.12:5060;ob SIP/2.0
SIP/2.0 200 OK
c=IN IP4 10.0.1.12
```

Read it top to bottom; it is the call in order:

| Lines | What eve learns |
|---|---|
| `INVITE sip:1002@…`, `From`, `To` | alice (1001, display name "Alice") is calling 1002 |
| `User-Agent` | the phone's software and version |
| `m=audio 4000 …`, `c=IN IP4 10.0.1.11` | alice wants her voice on 10.0.1.11, port 4000; `0`, first in her list of codecs, is G.711 µ-law (RFC 3551 §6) |
| `401 Unauthorized` | the PBX challenged |
| `Authorization: Digest …` | alice's answer: username, realm, nonce, `response` (the hash), `algorithm`, and the phone's own random value `cnonce` |
| `INVITE sip:1002@10.0.1.12:5060;ob` | the PBX's INVITE to bob's phone, at bob's address |
| `200 OK`, `c=IN IP4 10.0.1.12` | bob answered, and gave his voice address |

**Predict:** if eve has this one `Authorization` line and a list of common passwords, does she need to send
anything to the PBX to find out whether alice's password is on the list?

**Task 1.** Find the hash algorithm in alice's `Authorization` header and write its name into
`/root/answers/digest-algorithm` on `eve`:

```bash on:eve
echo <algorithm> > /root/answers/digest-algorithm
```

### What happened

- **The whole call was readable.** Caller and called number, alice's display name, the phone's software
  version, both phones' addresses and the RTP (Real-time Transport Protocol) ports the voice would use.
  That's enough to know who talks to whom and when, and where to point a second capture for the voice.
- **The digest is an offline puzzle.** eve has the username, realm, nonce, cnonce, nonce count (`nc`),
  `qop`, method, URI and the `response`. Only the password is missing. She can hash each guess the same
  way and compare, without sending a packet, so the PBX never sees an attempt (RFC 2617 §4.7). MD5 is
  fast to compute, so an easy password goes quickly. RFC 8760 adds SHA-256 to SIP digest, which slows a
  guesser down but doesn't stop one.
- **The PBX's leg to bob was readable too.** `sw1` floods every frame, so eve saw the PBX's INVITE to
  bob and bob's `200 OK` with his `c=` line, without being on bob's port.

So the next step is to hide all of it, not just the password.

```quiz
question: "eve recorded one INVITE with alice's Authorization header. What can she do with it on her own laptop?"
choices:
  - text: "Test password guesses against the response until one matches, without contacting the PBX"
    correct: true
    why: "Every input to the hash except the password is in the capture, so each guess can be checked offline."
  - text: "Read alice's password directly from the header"
    why: "The password is never sent; only a hash that depends on it."
  - text: "Nothing: a new nonce for every request makes the old response useless"
    why: "The nonce stops a replay of the same response. It doesn't stop guessing the password behind it."
```

## Part 2 — A certificate and a TLS door on the PBX

### The idea

To hide the signaling, the phones must reach the PBX through TLS. That needs two things on the PBX:

- a **certificate** that proves it's the PBX;
- a **TLS transport**: a listener on port 5061 that uses it.

This PBX made its certificate when the lab started. It created the office's own CA, then a
certificate for itself signed by that CA. The CA's key never leaves the PBX. The CA's certificate is
public, and is on the PBX's provisioning page for the phones to fetch.

Read the PBX's certificate (or **Tests** → "Read the PBX's certificate"):

```bash on:pbx
openssl x509 -in /etc/asterisk/keys/pbx.crt -noout -subject -issuer -dates -ext subjectAltName,extendedKeyUsage
```

`openssl x509` reads a certificate. `-in` names the file, and `-noout` skips printing the certificate
itself. The rest pick the fields to print: `-subject`, `-issuer`, `-dates`, and with `-ext` the
`subjectAltName` and `extendedKeyUsage` extensions.

```text
subject=O=PYITE office, CN=pbx.office.lab
issuer=O=PYITE office, CN=PYITE office lab CA
notBefore=Dec 16 09:13:48 2026 GMT
notAfter=Jan 15 09:13:48 2027 GMT
X509v3 Subject Alternative Name:
    IP Address:10.0.10.10, DNS:pbx.office.lab
X509v3 Extended Key Usage:
    TLS Web Server Authentication
```

| Field | What it says | What a phone does with it |
|---|---|---|
| `subject` | whom the certificate is for: organization (`O`) and name (`CN`) | — |
| `issuer` | who signed it: the office lab CA | looks for this CA in its trusted list; no match, no connection |
| `subjectAltName` | the addresses it's good for: `10.0.10.10` and `pbx.office.lab` | compares with the address it dialed: `10.0.10.10` must be listed |
| `notBefore`/`notAfter` | when it's valid | refuses a certificate outside its dates (this one: 30 days) |
| Extended Key Usage | `TLS Web Server Authentication` | the key may be used by a TLS server |

```show
title: alice opens a TLS connection to the PBX
text: Step through what happens before the first SIP message on port 5061. Each arrow is one flight of the TLS 1.2 handshake; the last one is SIP inside it.
simplifies: "The TCP handshake is left out, and each flight of TLS messages is one arrow (RFC 5246 §7.3 gives the full list). The cipher, the certificate and the record header are from this lab; the 1336-byte segment is from a call in another run of it."
scene:
  type: ladder
  parties: [{alice: alice (phone)}, {pbx: PBX (Asterisk)}]
  from: "this lab: openssl s_client, openssl x509, pjsua log, tcpdump -X; message order RFC 5246 §7.3"
simulate:
  - caption: "alice opens TCP to the PBX's port 5061 and says hello (ClientHello): the TLS versions, up to 1.2, and the cipher suites (sets of encryption methods) she can use."
    send:
      - from: alice
        to: pbx
        label: "hello, here's what I speak (ClientHello)"
        color: "#1c7ed6"
        pdu: {proto: TLS ClientHello, destination port: "5061", version: up to TLS 1.2}
  - caption: "The PBX picks a suite, ECDHE-RSA-AES256-GCM-SHA384, and sends its certificate with its half of the key exchange. alice checks two things: the issuer is the office CA she trusts, and 10.0.10.10 is in the certificate's addresses (subjectAltName)."
    send:
      - from: pbx
        to: alice
        label: "my pick + certificate (ServerHello)"
        color: "#2b8a3e"
        pdu: {proto: TLS ServerHello + Certificate, cipher: ECDHE-RSA-AES256-GCM-SHA384, subject: CN=pbx.office.lab, SAN: "IP:10.0.10.10, DNS:pbx.office.lab", issuer: PYITE office lab CA, valid until: Jan 15 09:13:48 2027 GMT}
        new: [cipher, SAN, issuer]
    mark: {alice: {text: "cert OK", tone: ok}}
  - caption: "alice sends her half of the key exchange (Elliptic-Curve Diffie-Hellman Ephemeral, ECDHE). Both sides now work out the same keys without ever sending them, switch to encryption (ChangeCipherSpec) and prove it with an encrypted Finished."
    send:
      - {from: alice, to: pbx, label: "my key half, now encrypted (Finished)", color: "#1c7ed6"}
      - {from: pbx, to: alice, label: "encrypted too (Finished)", color: "#2b8a3e", at: 0.8}
    mark: {alice: {text: "encrypted", tone: ok}}
  - caption: "Now the SIP goes inside. alice's call leaves as a TLS record: type 23 (application data), version 3.3 (TLS 1.2), 1331 bytes of ciphertext. A listener on the LAN sees this header, the addresses, the ports and the size, and nothing of the SIP."
    send:
      - from: alice
        to: pbx
        label: "the call, sealed (TLS application data)"
        color: "#495057"
        pdu: {proto: TLS application data, record header: 17 03 03 05 33, record type: 23, version: "0x0303 (TLS 1.2)", length: 1331 bytes, payload: ciphertext}
        new: [record type, length]
```

**Task 2.** Give the PBX a TLS transport on port 5061 with its certificate and key, next to the UDP one,
and load it:

```bash on:pbx
cat >> /etc/asterisk/pjsip.conf <<'CONF'

[tls]
type=transport
protocol=tls
bind=0.0.0.0:5061
cert_file=/etc/asterisk/keys/pbx.crt
priv_key_file=/etc/asterisk/keys/pbx.key
method=tlsv1_2
CONF
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "pjsip show transports"
```

`cat >> … <<'CONF'` adds the lines up to `CONF` to the end of `pjsip.conf`. The new section:

| Line | Means |
|---|---|
| `[tls]` | the section's name, shown by `pjsip show transports` |
| `type=transport` | this section is a listener, like the existing `[udp]` one |
| `protocol=tls` | TLS over TCP |
| `bind=0.0.0.0:5061` | listen on every address of the PBX, port 5061 |
| `cert_file` | the PBX's certificate, which it sends to each phone |
| `priv_key_file` | the matching private key, which never leaves the PBX |
| `method=tlsv1_2` | speak TLS 1.2 (see **What happened** for why it's set) |

Then `module reload res_pjsip.so` makes Asterisk reread `pjsip.conf`, and `pjsip show transports` lists
the listeners.

Then connect to it the way a phone would, trusting only the office CA and expecting `10.0.10.10`.

**Predict:** from the certificate you read above, will both checks pass? What would have to be
different for one to fail?

```bash on:pbx
openssl s_client -connect 10.0.10.10:5061 -CAfile /etc/asterisk/keys/ca.crt -verify_ip 10.0.10.10 </dev/null 2>/dev/null | grep -E "^New|Verify return"
```

| Part | Means |
|---|---|
| `openssl s_client -connect 10.0.10.10:5061` | open a TLS connection, as a client, to the new listener |
| `-CAfile /etc/asterisk/keys/ca.crt` | trust only the office CA |
| `-verify_ip 10.0.10.10` | require this IP (Internet Protocol) address in the certificate |
| `</dev/null` | send nothing, so the client closes after the handshake |
| `2>/dev/null \| grep -E "^New\|Verify return"` | hide the diagnostics and keep two lines: the protocol and cipher, and the verdict |

```text
New, TLSv1.2, Cipher is ECDHE-RSA-AES256-GCM-SHA384
    Verify return code: 0 (ok)
```

### What happened

- **The handshake worked.** The first line says TLS 1.2 with the suite
  `ECDHE-RSA-AES256-GCM-SHA384`, the same one the card showed. `Verify return code: 0 (ok)` means both
  checks passed: the issuer is trusted, and `10.0.10.10` is in the certificate. This is the check every
  phone must make. A phone that skips it still gets encryption, but to whoever answers.
- **A second door, same PBX.** `pjsip show transports` lists `tls` on `0.0.0.0:5061` beside `udp` on
  5060. Endpoints don't name a transport: Asterisk answers on whichever one a request arrived on.
- **`method=tlsv1_2` matters.** Without it the transport uses pjproject's default, which Asterisk's
  documentation gives as TLSv1. We tried, on the lab's earlier image (OpenSSL 3.3, Asterisk 20): the
  OpenSSL client on the PBX couldn't complete a handshake with it ("alert protocol version"). With
  `method=tlsv1_3` the PBX spoke TLS 1.3, but the pjsua phones only offered up to TLS 1.2, and their
  handshake failed with "protocol version".
- **Adding is not changing.** The reload loaded the new `[tls]` section. Changing an existing transport
  later (its `method`, say) did nothing until Asterisk restarted. Transports are only reloaded with
  `allow_reload=yes`, which is off by default because it can drop calls (Asterisk res_pjsip docs).

The PBX can now speak TLS. The phones still use UDP until Part 3.

```quiz
question: "A phone trusts the office CA and connects to 10.0.10.10:5061. The server's certificate is signed by that CA but names only pbx.office.lab. What should the phone do?"
choices:
  - text: "Refuse it: the certificate must name the address the phone connected to"
    correct: true
    why: "The signature proves the CA issued it; the subjectAltName proves it was issued for this server. A phone that dials an IP address needs that IP in the certificate."
  - text: "Accept it, because the CA signed it"
    why: "Then any certificate the CA ever issued, for any server, would be accepted for the PBX."
  - text: "Accept it, but only for REGISTER"
    why: "Certificate checks don't depend on the SIP method: the whole connection is trusted or it isn't."
```

## Part 3 — Phones on TLS

### The idea

Each phone needs four things:

1. the office CA's certificate, so it can check the PBX;
2. a TLS transport of its own;
3. an instruction to verify the PBX's certificate;
4. a registrar address and identity in the `sips:` scheme.

Once a phone registers over TLS, the PBX records a `sips:` Contact with `;transport=TLS`. It sends the
phone its calls over that same connection. (This PBX has `rewrite_contact=yes`, which the Asterisk
secure calling tutorial suggests for TLS phones.)

```show
title: After the move to TLS, live
text: Press ▶ Live and call bob from alice. Nothing on port 5060 any more; port 5061 carries TCP segments with encrypted records.
live:
  link: alice:eth1
  filter: SIP
```

**Task 3.** On `alice` and on `bob`, fetch the office CA, move the phone's registrar and its own address
to `sips:`, turn on its TLS transport with certificate checking, and restart it:

```bash on:alice
curl -s -o /etc/pyite/pbx-ca.crt http://10.0.10.10/provision/ca.crt
sed -i -e 's#^--registrar .*#--registrar sips:10.0.10.10#' -e 's#<sip:#<sips:#' /etc/pyite/phone.cfg
sed -i 's#^--no-tcp$#--no-tcp\n--use-tls\n--tls-ca-file /etc/pyite/pbx-ca.crt\n--tls-verify-server#' /etc/pyite/phone.cfg
phone restart
```

```bash on:bob
curl -s -o /etc/pyite/pbx-ca.crt http://10.0.10.10/provision/ca.crt
sed -i -e 's#^--registrar .*#--registrar sips:10.0.10.10#' -e 's#<sip:#<sips:#' /etc/pyite/phone.cfg
sed -i 's#^--no-tcp$#--no-tcp\n--use-tls\n--tls-ca-file /etc/pyite/pbx-ca.crt\n--tls-verify-server#' /etc/pyite/phone.cfg
phone restart
```

`/etc/pyite/phone.cfg` holds the phone's pjsua options, one per line. Line by line:

| Command | What it does |
|---|---|
| `curl -s -o /etc/pyite/pbx-ca.crt http://…/ca.crt` | download the office CA's certificate from the PBX's provisioning page |
| first `sed`, `-e 's#^--registrar .*#…#'` | the registrar line becomes `--registrar sips:10.0.10.10` |
| first `sed`, `-e 's#<sip:#<sips:#'` | the phone's own identity, `--id "Alice <sip:1001@10.0.10.10>"`, becomes `<sips:…>` |
| second `sed` | after the `--no-tcp` line, add three options (`\n` starts a new line) |
| `--use-tls` | open a TLS transport |
| `--tls-ca-file /etc/pyite/pbx-ca.crt` | trust the office CA |
| `--tls-verify-server` | check the PBX's certificate, and refuse it if the check fails |
| `phone restart` | restart pjsua with the new options; it registers again |

alice's log says how the connection went (`grep -E "TLS cipher|verification" /var/log/phone.log`):

```text
pjsua_app.c  TLS cipher used: 0x00C030/ECDHE-RSA-AES256-GCM-SHA384
pjsua_app.c  TLS cert verification result of 10.0.10.10:5061 : OK
```

The same cipher suite as `openssl s_client` used, and the certificate check passed.

And the PBX's view of the phones:

```bash on:pbx
asterisk -rx "pjsip show contacts"
```

```text
  Contact:  1001/sips:1001@10.0.1.11:58951;transport=TLS;o 7f98fa078c NonQual         nan
  Contact:  1002/sips:1002@10.0.1.12:37867;transport=TLS;o b4efc67713 NonQual         nan
```

| Part of alice's line | Means |
|---|---|
| `1001/` | the extension the contact belongs to |
| `sips:1001@10.0.1.11:58951` | where the PBX reaches her: a `sips:` URI, at her address and her connection's port |
| `;transport=TLS` | over TLS |
| `NonQual`, `nan` | the PBX isn't sending OPTIONS to the phones to check them, so there is no status or round-trip time |

**Predict:** both phones now use TLS. If eve runs her listener again and alice calls bob, which of the
lines she read in Part 1 will she still see?

Now run eve's listener again (port 5060 or 5061) and call bob from alice. eve's `grep` finds nothing.
Without the text filter, tcpdump shows only TCP segments to and from port 5061 (another run, so other
client ports):

```text
10.0.1.11.37013 > 10.0.10.10.5061: length 1336
10.0.10.10.5061 > 10.0.1.11.37013: length 588
10.0.10.10.5061 > 10.0.1.12.53751: length 943
10.0.1.12.53751 > 10.0.10.10.5061: length 357
```

Each line is source address and port, `>`, destination address and port, and the length of the data
in the segment. alice (`10.0.1.11`) sends 1336 bytes to the PBX's port 5061; the PBX answers her, then
sends to bob (`10.0.1.12`), who answers.

The first bytes of alice's 1336-byte segment, after the TCP header, are a TLS record header
(`tcpdump -X`): `17 03 03 05 33`.

| Bytes | Means |
|---|---|
| `17` | type 23: application data |
| `03 03` | version 3.3, which is TLS 1.2 |
| `05 33` | length 0x0533: 1331 bytes, the rest of the segment |

Then ciphertext. 5 bytes of header plus 1331 make the 1336.

### What happened

- **Same call, nothing to read.** The INVITE, the 401, the digest answer, both SDPs and the BYE all
  crossed the LAN, but inside TLS records. eve's text filter matched zero lines.
- **`sips:` from end to end.** `phone call 1002` now dials `sips:1002@10.0.10.10` (the helper takes the
  scheme from the registrar line). The PBX's INVITE to bob asks for `sips:1002@10.0.1.12:…`, and bob's
  `200 OK` answers with a `sips:` Contact, as RFC 3261 §12.1.1 requires. (Asterisk cuts the Contact column
  of `pjsip show contacts` at a fixed width, which is why `;ob` shows as `;o`.)
- **The Contact port is the connection's own.** alice's Contact port (58951 above) is the client port
  of her TLS connection, not 5061. The PBX reaches her through that open connection. With
  `rewrite_contact=no` we saw the PBX try a new TLS connection to bob's port 5061 instead, and that
  handshake failed ("alert handshake failure" in the PBX's log).
- **What eve still learns.** Addresses, ports, timing and sizes: when alice talks to the PBX, and that the
  PBX then sends 943 bytes to bob. That's call metadata. And the RTP stream is still there, on its own
  UDP ports, in the clear: the next lab is about that.
- **TLS ends at the PBX.** The PBX decrypted alice's INVITE and re-encrypted a new one to bob. Anyone
  who controls the PBX reads everything; TLS protects the wire, not the server.

```show
title: "What happened: alice calls bob over TLS"
text: "Step through the call after Task 3: what crosses sw1, what eve gets, and where the PBX reads the SIP."
tables:
  "pbx: pjsip show contacts":
    columns: [extension, contact]
    rows:
      - ["1001", "sips:1001@10.0.1.11:58951;transport=TLS"]
      - ["1002", "sips:1002@10.0.1.12:37867;transport=TLS"]
simulate:
  - caption: "alice dials sips:1002@10.0.10.10. Her INVITE, then the 401 and her digest answer, go to the PBX's port 5061 inside TLS records."
    send: [{path: [alice, sw1, r1, pbx], label: "TLS: INVITE", color: "#2b8a3e"}]
  - caption: "sw1 floods every frame, so eve gets a copy. It starts 17 03 03: a TLS 1.2 application-data record, then ciphertext. Her text filter matches nothing."
    send: [{path: [alice, sw1, eve], label: "17 03 03 …", color: "#868e96"}]
    ports: {eve:eth1: {text: "0 SIP lines", tone: ok}}
  - caption: "The PBX decrypts alice's INVITE and sends bob a new one, encrypted again, over bob's own connection: the client port in his Contact, not 5061."
    send: [{path: [pbx, r1, sw1, bob], label: "TLS: INVITE", color: "#2b8a3e"}]
    ports: {bob:eth1: {text: "sips · TLS", tone: ok}}
  - caption: "bob's 200 OK answers with a sips: Contact, inside TLS, and the PBX passes the answer on to alice over hers. eve's copies are ciphertext too."
    send: [{path: [bob, sw1, r1, pbx], label: "TLS: 200 OK", color: "#2b8a3e"}, {path: [pbx, r1, sw1, alice], label: "TLS: 200 OK", color: "#2b8a3e", at: 1.6}]
```

```quiz
question: "After Task 3, what can eve still tell from her capture of a call?"
choices:
  - text: "That alice's and bob's phones exchanged traffic with the PBX at a given time, and roughly how much"
    correct: true
    why: "TLS hides content, not the IP addresses, ports, timing or sizes of the TCP segments."
  - text: "The number alice dialed, because the Request-URI stays outside TLS"
    why: "The whole SIP message, start line included, is inside the TLS record."
  - text: "Nothing at all: TLS hides the packets themselves"
    why: "The packets still cross the LAN; only their payload is encrypted."
```

```quiz
question: "alice's phone has --tls-verify-server, but suppose bob's didn't. What would that expose bob to?"
choices:
  - text: "Anyone who can sit between bob and the PBX could answer his TLS connection and read his SIP"
    correct: true
    why: "Encryption to an unverified server protects against a passive listener only; an active attacker just presents its own certificate."
  - text: "Nothing, because the PBX checks the phone's certificate"
    why: "This PBX doesn't ask phones for certificates (no verify_client); only the phone can check who it's talking to."
  - text: "His calls would fall back to UDP"
    why: "Verification decides whether to trust the server; it doesn't pick the transport."
```

## Security lens

- **The provisioning page is plain HTTP.** The phones fetched the CA over
  port 80. Someone who could change that answer could make the phones trust their own CA. Real phones
  get their CA built in, or over a provisioning channel that is itself authenticated.
  `tcpdump -nn -i eth1 port 80` on `eve` shows the fetch.
- **UDP is still open.** The PBX keeps its `udp` transport on 5060, so a phone set up wrongly, or eve
  herself, can still register and call in the clear. `asterisk -rx "pjsip show contacts"` shows each
  phone's transport; removing the `[udp]` transport (and restarting) closes that door.
- **Digest over TLS is only as good as the password.** TLS hides the challenge from eve, but anyone who
  can reach port 5061 can still guess online. Watch `/var/log/asterisk/messages` for failed
  registrations, and limit who can reach the PBX.
- **A stolen PBX key undoes it all.** With `pbx.key`, an attacker can pose as the PBX. Keep it readable
  only by Asterisk (`ls -l /etc/asterisk/keys`: `-rw-------`), and keep certificates short-lived, as this
  one (30 days) is.

## Summary

- Plain SIP is readable text. eve saw who called whom, the phones' addresses and software, and where the voice would go.
- Digest authentication never sends the password, but one recorded exchange is enough to test guesses offline, where the PBX sees no attempt.
- TLS encrypts the signaling and lets the phone check the PBX's certificate: who signed it, and whether it names the address the phone dialed.
- You added a TLS transport to the PBX and moved both phones to it. After that, eve's text filter matched nothing in the same call.
- A sips address asks for TLS on every hop to the destination, but each server on the way still decrypts the message.
- eve still learns addresses, ports, timing and sizes, and the voice itself is still in the clear.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Digest authentication | Proving you know a password by sending a hash made from it | Digest authentication, and what a listener does with it |
| Nonce | A random value from the PBX, used once, that goes into the hash | Digest authentication, and what a listener does with it |
| Hash | A fixed-size fingerprint of some text | Digest authentication, and what a listener does with it |
| Offline guessing | Testing passwords against a recorded exchange, without contacting the PBX | Digest authentication, and what a listener does with it; Part 1 |
| TLS | Transport Layer Security: an encrypted connection with a server the client can check | TLS: a private, checked pipe for SIP |
| TLS record | The unit TLS sends: a 5-byte header, then ciphertext | TLS: a private, checked pipe for SIP |
| Certificate | A signed statement that a public key belongs to a named server | TLS: a private, checked pipe for SIP |
| CA | Certificate authority: the party that signs certificates | TLS: a private, checked pipe for SIP; Part 2 |
| Hop-by-hop protection | Protection on each connection, not from one caller to the other | TLS: a private, checked pipe for SIP |
| SIPS URI | A SIP address that asks for TLS on every hop | sips: instead of sip: |
| Metadata | What a listener learns without the content: addresses, timing, sizes | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-secure-tls
```

## Further consideration

1. The PBX passes alice's call to bob over a second TLS connection. If bob's leg went to a carrier over
   plain UDP instead, what would a `sips:` URI promise alice, and could the PBX keep that promise?
2. This PBX proves who it is with a certificate, but phones prove who they are with a password. What
   would `verify_client` on the PBX, and a certificate in every phone, change, and what would it cost to run?

## Reference

- [RFC 3261 §22](https://www.rfc-editor.org/rfc/rfc3261.html#section-22): digest authentication in SIP (Part 1)
- [RFC 3261 §12.1.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-12.1.1): the answer to a `sips:` request carries a `sips:` Contact (Concepts, Part 3, Going deeper)
- [RFC 3261 §26](https://www.rfc-editor.org/rfc/rfc3261.html#section-26): threats, TLS (§26.2.1), the SIPS URI and the deprecated `transport=tls` (§26.2.2), TLS is hop-by-hop (§26.4.3) (Parts 1, 3)
- [RFC 2617 §3.2.2, §4.7](https://www.rfc-editor.org/rfc/rfc2617.html): how the digest response is computed, and guessing passwords from overheard responses (Part 1)
- [RFC 8760](https://www.rfc-editor.org/rfc/rfc8760.html): SHA-256 digest for SIP (Part 1)
- F. Audet, ["The Use of the SIPS URI Scheme in the Session Initiation Protocol (SIP)", RFC 5630](https://www.rfc-editor.org/rfc/rfc5630.html), October 2009: `sips:` means TLS on each hop (§4), UAs must not use `transport=tls` (§5.1.1); §1 why it was written: SIPS and TLS underspecified in RFC 3261, a source of confusion (Introduction, Concepts, Going deeper)
- [RFC 3261 §26.2.1 and §26.3.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-26.2.1): TLS versus IPsec and when each suits; servers MUST implement TLS, phones strongly recommended to start it (Concepts)
- [RFC 3551 §6](https://www.rfc-editor.org/rfc/rfc3551.html#section-6): payload type 0, G.711 µ-law (Part 1)
- [RFC 5246 §6.2](https://www.rfc-editor.org/rfc/rfc5246.html#section-6.2): the TLS record layer, content type and version (Part 3)
- [RFC 5280 §4.2.1.6](https://www.rfc-editor.org/rfc/rfc5280.html#section-4.2.1.6): subjectAltName, IP addresses and DNS names (Part 2)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): transport `method` (default TLSv1), `cert_file`, `priv_key_file`, `allow_reload`; endpoint `rewrite_contact` (Parts 2, 3)
- [Asterisk documentation: Secure Calling Tutorial](https://docs.asterisk.org/Deployment/Secure-Calling/Secure-Calling-Tutorial/): a TLS transport, and `rewrite_contact` for TLS phones (Parts 2, 3)
- [tcpdump manual page](https://www.tcpdump.org/manpages/tcpdump.1.html): `-l`, `-nn`, `-A`, `-X`, `-s`, `-i` (Parts 1, 3)
- [OpenSSL manual: openssl-x509](https://docs.openssl.org/3.5/man1/openssl-x509/) and [openssl-s_client](https://docs.openssl.org/3.5/man1/openssl-s_client/): reading a certificate, and testing a TLS server (Part 2)

<details class="deeper">
<summary>Going deeper: a sips: answer needs a sips: Contact</summary>

RFC 3261 §12.1.1: when the request that starts a dialog has a `sips:` Request-URI (or a `sips:` top
Record-Route, or Contact), the Contact in the response **must** be a `sips:` URI. pjproject, the SIP stack
inside Asterisk and pjsua, enforces it: the caller's side ends a "secure dialog" whose `2xx` names a plain
`sip:` Contact, with a BYE that carries `Warning: 381 … "SIPS Required"`.

We hit that while building this lab. pjsua 2.14.1 answered the PBX's `sips:` INVITE with
`Contact: <sip:10.0.1.12:5061;transport=TLS>`: it picked its built-in local TLS account for the call (the
To header names bob's own address, which that account matches better than the registered one), and that
account writes `sip:`. alice's phone showed CONFIRMED, and the PBX hung up in the same second, logging only,
at debug level, "Incomplete SDP negotiation canceled session". With `transport=tls` in plain `sip:` URIs
the same call worked, because no `sips:` request means no secure dialog. This lab's image builds pjsua
with a small patch, so a local account answers a `sips:` request with a `sips:` Contact.

Note that Asterisk itself writes `;transport=TLS` into its own `sips:` Contacts, the form RFC 5630 §5.1.1
tells phones to avoid. On a production system, test `sips:` calls with the exact phones and PBX version
you run, in both directions.

</details>
