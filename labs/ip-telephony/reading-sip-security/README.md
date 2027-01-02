# SIP security: TLS, SRTP, toll fraud, scanning, hijack and STIR/SHAKEN

## Introduction

**The problem.** Any Session Initiation Protocol (SIP) server exposed on User Datagram Protocol (UDP) port 5060
gets probed by automated scanners sweeping the Internet. Unlike a public web server, a compromised
Private Branch Exchange (PBX) can be turned into cash overnight by placing thousands of
premium-rate international calls (**toll fraud**).

Unencrypted SIP and Real-time Transport Protocol (RTP) also let any passive eavesdropper listen to
calls and capture password hashes. Securing Internet Protocol (IP) telephony—Voice over IP
(VoIP)—therefore has two halves:

- **encrypting the traffic:** protecting SIP signaling with Transport Layer Security (TLS) and
  audio media with Secure Real-time Transport Protocol (SRTP);
- **stopping abuse:** defending against Digest cracking, extension scanning, registration
  hijacking, toll fraud, and caller-ID spoofing.

**Where it came from.** The module's first reading, `voip-reading-voice-over-ip-basics`, tells how
voice came to ride in packets. The abuse half of this lesson has a real case behind it.

**A toll-fraud case, 2006: the stolen-routes reseller.** In June 2006 federal prosecutors in New
Jersey charged a man who, they said, posed as a legitimate wholesaler of VoIP service and sold
calling plans to other telecom businesses at deeply discounted prices. According to the indictment,
he could charge so little because he secretly broke into the networks of VoIP providers, including a
Newark company that carries calls for other carriers, and routed his customers' calls through them.

In 2009 the U.S. Department of Justice said the scheme was alleged to have sold more than 10 million
minutes and caused losses of more than $1.4 million in less than a year. The Newark company alone
was billed for more than 500,000 calls it never authorized ([U.S. Department of Justice release, 15
October
2009](https://www.justice.gov/sites/default/files/criminal-ccips/legacy/2012/03/15/penExtra.pdf)).

The defenses each have a date, in the Requests for Comments (RFCs) this lesson follows.

**SRTP, 2004.** RFC 3711 came out in March 2004 from five authors: Mark Baugher and David McGrew of
Cisco Systems, and Mats Naslund, Elisabetta Carrara and Karl Norrman of Ericsson Research ([RFC
3711](https://www.rfc-editor.org/rfc/rfc3711.html)).

**The sips: rules, 2009, and the DTLS update, 2021.** RFC 5630 is from October 2009 ([RFC
5630](https://www.rfc-editor.org/rfc/rfc5630.html)). RFC 8842, which updates the DTLS-SRTP rules, is
from January 2021 ([RFC 8842](https://www.rfc-editor.org/rfc/rfc8842.html)).

**STIR, 2018.** Jon Peterson, Cullen Jennings, Eric Rescorla and Chris Wendt wrote RFC 8224,
published in February 2018 ([RFC 8224](https://www.rfc-editor.org/rfc/rfc8224.html)).

**Where this lesson fits.** It is the ninth reading of the IP telephony module, after
`voip-reading-emergency-calling` and before `voip-reading-webrtc`. The hands-on side is the secure
series: `voip-secure-tls`, `voip-secure-srtp` and `voip-secure-dtls`.

## Before you start

- The SIP fundamentals and SIP call flow readings: REGISTER and the binding it creates, INVITE,
  proxies and B2BUAs, and the digest challenge.
- The SDP and RTP reading: the offer and answer, the RTP header and its sequence number.
- The PBX trunks and numbering reading: dial-plan contexts, trunks and P-Asserted-Identity.
- What a hash, a public key and a certificate are.

## Encrypting signaling: SIP over TLS

**The problem.** Classic SIP over UDP port 5060 sends every header, phone number, Session
Description Protocol (SDP) media port, and Digest challenge in plain text. Anyone on the same
Wi-Fi network or transit path can see who is calling whom, alter `Contact` or SDP addresses, or
harvest Digest hashes.

**The fix.** Run SIP over **Transport Layer Security (TLS)** on Transmission Control Protocol
(TCP) port **5061** (the default TLS port in Request for Comments (RFC) 3261 §18.1.1 and §19.1.2;
TLS 1.3 is RFC 8446). The phone checks the server's X.509 certificate, and on a SIP trunk both
sides often present certificates (**mutual TLS (mTLS)**). Using the `sips:` Uniform Resource Identifier
(URI) scheme (RFC 5630) asks every hop along the path to use TLS.

Keep two limits in mind. First, **SIP over TLS is hop by hop, not end to end.** Think of sealing a
letter between post offices: each proxy or Back-to-Back User Agent (B2BUA) decrypts the SIP
message to read `Route`, `To`, and `Via`, then re-encrypts it for the next hop. Second, TLS **only
protects SIP signaling**. RTP audio travels in separate UDP packets and stays unencrypted unless
you also enable **SRTP**.

**What `sips:` really promises.** Using TLS for one hop is a transport choice. Putting `sips:` (Session
Initiation Protocol Secure, SIPS) in a request's address is a demand about the whole path.

RFC 5630 spells out the rules.

- **Every hop, all the way.** A `sips:` Request-URI means the resource it names is to be contacted
  securely, with TLS on each hop from the caller's user agent to the callee's user agent. RFC 3261
  had allowed a "last-hop exception", letting the final proxy reach the phone without TLS; RFC 5630
  deprecates it, and proxies MUST NOT use it.
- **Fail rather than downgrade.** RFC 5630 explains the difference between `sips:` and merely using
  TLS: with plain `sip:` and TLS you get best effort, the request may or may not travel over TLS on
  each hop. With `sips:` you are saying you would rather the request fail than be delivered without
  TLS. A phone that will not be reached through `sips:` answers `480 (Temporarily Unavailable)`
  with warning 380 "SIPS Not Allowed"; one that does not support `sips:` at all should answer `416
  (Unsupported URI Scheme)`.
- **UDP is not allowed.** RFC 3261 §26.2.2, which RFC 5630 quotes, notes that UDP is not a valid
  transport for `sips:`, and that the old `transport=tls` URI parameter is deprecated because it
  only described one hop.
- **Not just the Request-URI.** A `sips:` URI can appear in `Contact` when a phone registers, in
  `Route`, `Record-Route`, `From`, `To` and more. RFC 5630's example of an "always SIPS" phone
  registers a `sips:` Contact over TLS and rejects any `sip:` request with `480` and warning 381
  "SIPS Required".

Remember what TLS does *not* give you, even with `sips:`: every proxy on the way still reads the
message in the clear. RFC 5630 calls this hop-by-hop security. Protection that survives the proxies
needs something end to end, such as the Secure Telephone Identity Revisited (STIR) signatures at the end of this lesson.

```show
title: "Cleartext SIP/UDP vs SIP over TLS 1.3 (port 5061)"
text: "Compare what an on-path eavesdropper sees on UDP 5060 versus TLS 5061."
simplifies: "Single hop from phone to PBX; TLS 1.3 handshake is summarized into one setup step."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    tap: {at: [260, 120], label: "on-path sniffer"}
    pbx: {at: [480, 120], kind: pbx, label: "PBX"}
  links: [alice-tap, tap-pbx]
tables:
  "What the sniffer reads":
    columns: [transport, "headers & numbers", SDP / auth]
    rows: []
simulate:
  - caption: "Over UDP 5060: the sniffer reads Alice's AoR, Bob's number, the Digest nonce and response hash, and both RTP ports in plain text."
    send:
      - path: [alice, tap, pbx]
        label: "INVITE (UDP :5060)"
        color: "#c92a2a"
        pdu: {proto: SIP/UDP, From: "alice@example.com", To: "+12065550100", Auth: "visible MD5"}
    ports: {tap:alice: {text: "cleartext!", tone: bad}}
    tables: {"What the sniffer reads": {set: [["UDP 5060", "all visible", "Digest & SDP exposed"]]}}
  - caption: "Over TLS 1.3 (TCP 5061): Alice verifies the PBX certificate and sends SIP inside encrypted TLS records. The sniffer sees only IP addresses, port 5061 and ciphertext. What you end with: the signaling is private on this hop (each proxy still decrypts it), but the audio is a separate RTP stream that TLS doesn't touch; that needs SRTP, next."
    send:
      - path: [alice, tap, pbx]
        label: "SIP/TLS 1.3 (:5061)"
        color: "#2b8a3e"
        pdu: {proto: TLS 1.3, Port: "TCP 5061", Payload: "encrypted ciphertext"}
        new: [Payload]
    ports: {tap:alice: {text: "encrypted", tone: ok}}
    tables: {"What the sniffer reads": {set: [["TLS 5061", "hidden", "hidden (ciphertext)"]]}}
```

```show
title: "What a capture on the PBX reads: SIP over UDP, then over TLS"
text: "The same call from alice to 1002 twice, once over UDP and once over TLS. On the PBX, tcpdump prints the packets as text (-A) and grep keeps the SIP lines. Watch what's left in each."
simplifies: "Two runs of the same Asterisk 20 PBX, the TLS one with method=tlsv1_2 as in voip-secure-tls (so TLS 1.2, not 1.3). $SIP_LINES stands for the pattern INVITE sip|SIP/2.0 [0-9]|^From|^To|^Authorization|^c=|^m=. Output is trimmed to the first two messages; long tags are cut with …, and the digest response line is cut short."
scene:
  - {type: terminal, id: udp, host: "pbx · SIP over UDP", prompt: "#", from: "throwaway run: Asterisk 20.9.3 and pjsua 2.14.1 on pyite/voip, SIP over UDP"}
  - {type: terminal, id: tls, host: "pbx · SIP over TLS", prompt: "#", from: "throwaway run: Asterisk 20.9.3 and pjsua 2.14.1 on pyite/voip, TLS 1.2 on 5061"}
simulate:
  - caption: "Over UDP, everything is there in plain text: who calls whom, alice's address and media port from the SDP, and the codecs she offers."
    run:
      udp:
        cmd: 'tcpdump -l -nn -A -s 0 -i eth0 port 5060 | grep -aE "$SIP_LINES"'
        out: |
          07:49:52.296554 IP 192.0.2.10.5060 > 192.0.2.2.5060: SIP: INVITE sip:1002@192.0.2.2 SIP/2.0
          From: "Alice" <sip:1001@192.0.2.2>;tag=1c496be7-…
          To: sip:1002@192.0.2.2
          m=audio 4000 RTP/AVP 0 96 97 98 3 99 8 9 120 121 122
          c=IN IP4 192.0.2.10
          07:49:52.301431 IP 192.0.2.2.5060 > 192.0.2.10.5060: SIP: SIP/2.0 401 Unauthorized
        hl: {"From: \"Alice\" <sip:1001@192.0.2.2>": warn, "c=IN IP4 192.0.2.10": warn}
  - caption: "Her second INVITE carries the digest answer to the 401. The password itself is not in it, but the username, realm, nonce and response are, which is enough to try passwords offline."
    run:
      udp:
        cmd: ""
        out: |
          Authorization: Digest username="1001", realm="asterisk", nonce="1797925792/e9b0…",
            uri="sip:1002@192.0.2.2", response="065a84581aedcd0883361ce2450ccd50", algorithm=MD5, …
        hl: {"response=\"065a84581aedcd0883361ce2450ccd50\"": bad}
  - caption: "Now the TLS call, with the same command on ports 5060 and 5061. grep finds nothing at all: every SIP line is inside encrypted records."
    run:
      tls:
        cmd: 'tcpdump -l -nn -A -s 0 -i eth0 port 5060 or port 5061 | grep -aE "$SIP_LINES"'
        out: ""
  - caption: "What is left to read is addresses, ports and sizes. Alice's phone (port 58211) sends 1378 bytes to 5061, and the PBX answers 587. What you end with: TLS hides who is called, the SDP and the digest; it does not hide that alice talks to the PBX, when and how much."
    run:
      tls:
        cmd: "tcpdump -nn -q -i eth0 port 5061"
        out: |
          08:00:28.371746 IP 192.0.2.10.58211 > 192.0.2.2.5061: tcp 1378
          08:00:28.381511 IP 192.0.2.2.5061 > 192.0.2.10.58211: tcp 587
          08:00:28.381622 IP 192.0.2.10.58211 > 192.0.2.2.5061: tcp 0
          08:00:28.382069 IP 192.0.2.10.58211 > 192.0.2.2.5061: tcp 470
          08:00:28.439517 IP 192.0.2.2.5061 > 192.0.2.20.44331: tcp 940
        hl: {"tcp 1378": info, "192.0.2.20.44331": info}
```

## Encrypting media: SRTP, SDES and DTLS-SRTP

**The problem.** Even with SIP over TLS, plain RTP carries uncompressed G.711 or Opus frames that
Wireshark can play back with a single click. How do we encrypt and authenticate the audio itself
without breaking low-latency UDP delivery?

**The fix.** **Secure Real-time Transport Protocol (SRTP)** (RFC 3711, profile `RTP/SAVP`)
encrypts the audio payload—typically with Advanced Encryption Standard in Counter Mode (AES-CM,
RFC 3711) or AES-GCM (RFC 7714)—and appends an **Authentication Tag** (such as 80 bits with
HMAC-SHA1-80) covering both the header and encrypted payload. The 12-byte RTP header stays
unencrypted so sequence numbers, timestamps, and Synchronization Source (SSRC) still drive jitter
buffers and anti-replay checks (paired with a 32-bit Rollover Counter, ROC).

```figure
type: header
title: "An SRTP packet: cleartext RTP header, encrypted payload and Authentication Tag"
note: "Layout from RFC 3711 §3.1. Encrypted portion is the audio payload; authenticated portion covers header + payload."
fields:
  - {name: "RTP Fixed Header (unencrypted, authenticated)", short: RTP Header, bytes: 12, value: "V=2, PT, Seq, TS, SSRC", about: "Standard 12-byte RTP header left in cleartext"}
  - {name: Encrypted Voice Payload, short: Encrypted Payload, bytes: var, highlight: true, about: "Audio payload encrypted with AES-CM or AES-GCM"}
  - {name: MKI (optional), short: MKI, bytes: 4, about: "Master Key Identifier: optional, length set by key management, usually omitted"}
  - {name: Authentication Tag, short: Auth Tag, bytes: 10, highlight: true, value: "HMAC-SHA1-80", about: "Integrity and anti-replay tag (10 bytes for 80-bit tag)"}
```

How do the two phones agree on SRTP encryption keys? Two methods dominate: **SDP Security
Descriptions (SDES)** and **Datagram Transport Layer Security for SRTP (DTLS-SRTP)**.

| Key exchange | Standard | How keys travel | Forward secrecy? | Where used |
|---|---|---|---|---|
| **SDES** | RFC 4568 | Base64 key inside SDP `a=crypto:` line | No (if TLS or proxy is compromised, key is exposed) | Enterprise desk phones, PBXs, SIP trunks |
| **DTLS-SRTP** | RFC 5763 / 5764 | Datagram Transport Layer Security (DTLS) handshake directly on the media UDP port; SDP carries only `a=fingerprint:` | **Yes** (fresh Elliptic-Curve Diffie-Hellman Ephemeral (ECDHE) keys on the media path) | WebRTC, modern softphones, Session Border Controllers (SBCs) |

```text
Example — SDES key in SDP (RFC 4568; MUST travel over SIP/TLS!)
m=audio 16384 RTP/SAVP 0 101
a=crypto:1 AES_CM_128_HMAC_SHA1_80 inline:WVNfX19zZW1jdGwgKCkgewkyMjA7fQp9CnVubGVz
```

Watch out for the classic **SDES** trap. Enabling `a=crypto:` while leaving SIP on cleartext UDP
5060 is like mailing a locked box with the key taped to the outside: the master key travels in
plain Base64 inside the `INVITE`, so any sniffer can decrypt the call.

**DTLS-SRTP** keeps keys out of SIP altogether. The SDP carries only a Secure Hash Algorithm 256
(SHA-256) hash of each endpoint's certificate (`a=fingerprint:sha-256 ...`), and the two phones
derive fresh SRTP keys directly between themselves on the media UDP port.

```show
title: "SDES over TLS vs DTLS-SRTP key exchange"
text: "Two real calls between the same two pjsua phones: one keyed with SDES, one with DTLS-SRTP. Look at what the INVITE carries and what crosses the media port."
simplifies: "Both calls run SIP over plain UDP on one host (alice on RTP port 4000, bob on 4100) with --srtp-secure=0, so SDES is allowed without TLS: that shows what a sniffer sees when the TLS is missing. Lines are cut at 80 characters, so the longer keys end early. The keys are throwaway ones from this test run."
scene: {type: terminal, host: "root@voip: /root", prompt: "#", from: "pyite/voip dev build: pjsua with DTLS-SRTP on, tcpdump captures sdes.pcap and dtls.pcap (Dec 22 run)"}
simulate:
  - caption: "SDES (RFC 4568): alice's INVITE offers RTP/SAVP and four a=crypto lines, each carrying a master key in Base64 after inline:."
    run:
      cmd: "tcpdump -nn -A -r sdes.pcap dst port 5062 | grep -m5 -E '^(m=audio|a=crypto)' | cut -c1-80"
      out: |
        m=audio 4000 RTP/SAVP 96 97 98 99 3 0 8 9 120 121 122
        a=crypto:1 AES_256_CM_HMAC_SHA1_80 inline:J39PWbZWsLSE2fzmTvq8j4R3kVzbCPpsr6F8+d
        a=crypto:2 AES_256_CM_HMAC_SHA1_32 inline:3NZXzUDvH8wCMMcX//S7eOyndt/Zz8LZ5k6wVz
        a=crypto:3 AES_CM_128_HMAC_SHA1_80 inline:D3K8TvQ0BmFpNqhJ02UbM/6HuaJRDB0kFx80JT
        a=crypto:4 AES_CM_128_HMAC_SHA1_32 inline:MAEmu67wMzkOdw6pBxVXc1UpKtQgW+1YSsqh59
      hl: {"inline:J39PWbZWsLSE2fzmTvq8j4R3kVzbCPpsr6F8+d": bad, "RTP/SAVP": info}
  - caption: "Alice's own log shows the key she encrypts with: the same string as a=crypto:1. Anyone who reads the INVITE holds the call's key, so SDES is only safe when SIP runs over TLS, and even then every SIP proxy that decrypts the TLS sees it."
    run:
      cmd: "grep -o 'TX: .*' sdes-alice.log | cut -c1-80"
      out: "TX: AES_256_CM_HMAC_SHA1_80 key=J39PWbZWsLSE2fzmTvq8j4R3kVzbCPpsr6F8+dk+rg7i7pJU"
      hl: {"J39PWbZWsLSE2fzmTvq8j4R3kVzbCPpsr6F8+d": bad}
  - caption: "The media starts at once: 92-byte SRTP packets both ways, from the first packet."
    run:
      cmd: "tcpdump -nn -r sdes.pcap udp port 4000 | head -3 | cut -c17-"
      out: |
        IP 172.17.0.2.4100 > 172.17.0.2.4000: UDP, length 92
        IP 172.17.0.2.4000 > 172.17.0.2.4100: UDP, length 92
        IP 172.17.0.2.4000 > 172.17.0.2.4100: UDP, length 92
      hl: {"length 92": info}
  - caption: "DTLS-SRTP (RFC 5763/5764): the INVITE offers UDP/TLS/RTP/SAVP, a=setup:actpass and a SHA-256 fingerprint of alice's certificate. There is no a=crypto line and no key anywhere in SIP."
    run:
      cmd: "tcpdump -A -r dtls.pcap dst port 5062 | grep -E '^(m=|a=(crypto|fingerprint|setup))' | cut -c-80"
      out: |
        m=audio 4000 UDP/TLS/RTP/SAVP 96 97 98 99 3 0 8 9 120 121 122
        a=setup:actpass
        a=fingerprint:SHA-256 50:1E:B1:3D:3F:2B:8B:07:E3:E1:7D:7A:D3:62:3D:0A:B4:A7:19:B
      hl: {"UDP/TLS/RTP/SAVP": info, "a=fingerprint:SHA-256": ok}
  - caption: "On the media port, four larger packets come first: the DTLS handshake between the two phones themselves (bob opens it; alice's log says she is the DTLS server). Each checks the other's certificate against the SDP fingerprint. Only then do the 92-byte SRTP packets flow."
    run:
      cmd: "tcpdump -nn -r dtls.pcap udp port 4000 | head -6 | cut -c17-"
      out: |
        IP 172.17.0.2.4100 > 172.17.0.2.4000: UDP, length 222
        IP 172.17.0.2.4000 > 172.17.0.2.4100: UDP, length 1372
        IP 172.17.0.2.4100 > 172.17.0.2.4000: UDP, length 1245
        IP 172.17.0.2.4000 > 172.17.0.2.4100: UDP, length 1061
        IP 172.17.0.2.4100 > 172.17.0.2.4000: UDP, length 92
        IP 172.17.0.2.4000 > 172.17.0.2.4100: UDP, length 92
      hl: {"length 222": warn, "length 1372": warn, "length 1245": warn, "length 1061": warn, "length 92": ok}
  - caption: "What you end with: both calls encrypt the audio, but with DTLS-SRTP the keys were made in the handshake on the media path, so nothing in the signaling path ever held them, and each call gets fresh keys."
    run:
      cmd: "grep -o -E 'DTLS-SRTP negotiation for RTP channel completed!|SRTP started, keying=.*' dtls-alice.log"
      out: |
        DTLS-SRTP negotiation for RTP channel completed!
        SRTP started, keying=DTLS-SRTP, crypto=AES_CM_128_HMAC_SHA1_80
      hl: {"keying=DTLS-SRTP": ok}
```

## Inside SRTP: key derivation, the authentication tag and replay protection (RFC 3711)

**What SRTP was built to be.** The goals of RFC 3711 explain most of what follows. The security
goals are confidentiality of the payloads and integrity of whole packets with replay protection;
each is optional, except that integrity is mandatory for RTCP, because altered reports could disrupt
the media stream.

The practical goals matter as much: keep RTP header compression working, cost little processor time
and memory, add few bytes per packet, and tolerate the loss and reordering of the network
underneath.

The authors say these properties make it suit wired and wireless links alike, and they shape two
choices you see in every capture. The default transforms use an additive stream cipher, for high
throughput and low packet expansion. And the RTP header is sent in the clear so it can still be
compressed, at a cost the RFC admits: an eavesdropper can read the payload type, SSRC and timestamp
([RFC 3711 §2](https://www.rfc-editor.org/rfc/rfc3711.html#section-2), §1, §9.4).

**The problem.** SDES or DTLS hands each phone one secret, a **master key**, plus a **master
salt**. But SRTP needs several different keys: one to encrypt, one to compute the authentication
tag, and a salt for the cipher, and more again for the RTP Control Protocol (RTCP) reports. How
does one secret become all of them, without any extra messages?

**The fix: key derivation.** RFC 3711 §4.3 says every interoperable SRTP implementation MUST derive
its session keys from the master key with a pseudo-random function. Each kind of key has its own
8-bit **label**: `0x00` for the SRTP encryption key, `0x01` for the SRTP authentication key and
`0x02` for the SRTP salting key (`0x03` to `0x05` do the same for the Secure RTP Control Protocol, SRTCP). The label is combined
with the master salt and fed, with the master key, into the function, which by default is AES in
counter mode. Different labels give unrelated keys, and both phones compute the same ones on their
own.

For the default suite, `AES_CM_128_HMAC_SHA1_80`, RFC 4568 gives the sizes: a 128-bit master
key, a 112-bit master salt, a 128-bit encryption key and a 160-bit authentication key. That is why
an SDES `inline:` value is 30 bytes (240 bits) before Base64: key and salt together.

RFC 4568 says that when no key derivation rate is given, the derivation happens once; a rate makes
it repeat every so many packets.

**The packet index.** RTP's sequence number is only 16 bits and wraps after 65,536 packets, about 22
minutes of 20 ms audio. SRTP needs a number that never repeats under one key, so each end keeps a
32-bit **rollover counter (ROC)** that goes up each time the sequence number wraps. The packet index
is i = 2^16 × ROC + SEQ, a 48-bit number. The sequence number comes from the header; the ROC is
not in the packet, and each end keeps its own. RFC 4568 gives
the default key's lifetime as at most 2^48 SRTP packets.

**The authentication tag.** For the default suite the tag is HMAC-SHA1, cut to its leftmost 80
bits, computed with the session authentication key over the **authenticated portion** of the
packet (the RTP header and the encrypted payload) followed by the ROC. The receiver checks the tag
*before* decrypting. Change one bit of the header or the payload and the tags no longer match, and
the packet is dropped. The `_32` suites use a 32-bit tag instead.

**Replay protection.** A captured packet with a valid tag could be sent again later. So each
receiver keeps a **replay list** of the indexes it has already accepted, usually as a sliding window.
RFC 3711 says the window MUST be at least 64 packets. A packet older than the window, or one inside
it that was already received, is rejected.

```show
title: "SRTP from one master key: derive, tag, verify, refuse a replay"
text: "Alice and Bob share one master key and salt. Watch them derive the same session keys, then see what Bob's checks do to a packet that was tampered with and one that was replayed."
simplifies: "One direction of one stream with the default AES_CM_128_HMAC_SHA1_80 suite; SRTCP, the MKI and key refresh are left out. The sequence numbers and the on-path attacker are the lesson's examples; the labels, sizes and window come from RFC 3711 and RFC 4568."
stage:
  nodes:
    alice: {at: [40, 130], kind: phone, label: "alice (sender)"}
    eve: {at: [260, 40], kind: host, label: "on-path attacker"}
    bob: {at: [480, 130], kind: phone, label: "bob (receiver)"}
  links: [alice-bob, eve-bob]
tables:
  "session keys (both ends)":
    columns: [label, key, size]
    rows: []
simulate:
  - caption: "Both phones feed the master key and salt into the key derivation with three labels. They get the same three session keys without sending anything."
    tables: {"session keys (both ends)": {set: [["0x00", encryption key, "128 bits"], ["0x01", authentication key, "160 bits"], ["0x02", salting key, "112 bits"]]}}
  - caption: "Alice sends packet SEQ 1000 with ROC 0, so index 1000. The payload is encrypted; the 80-bit tag covers the header, the encrypted payload and the ROC. Bob's tag matches, he decrypts and plays it."
    send:
      - {path: [alice, bob], label: "SRTP SEQ 1000", color: "#2b8a3e", pdu: {proto: SRTP, SEQ: "1000", Payload: "encrypted", Auth tag: "80-bit HMAC-SHA1"}}
    ports: {bob:alice: {text: "tag OK", tone: ok}}
  - caption: "The attacker changes a few bytes of the next packet on the way. Bob computes the tag himself, it does not match, and he drops the packet before decrypting it."
    send:
      - {path: [eve, bob], label: "SEQ 1001, altered", color: "#c92a2a", drop: "tag mismatch"}
    ports: {bob:eve: {text: "tag fails", tone: bad}}
  - caption: "The attacker resends a copy of packet 1000, valid tag and all. Index 1000 is already in Bob's replay list, so he rejects it. What you end with: one shared secret, separate keys for each job, and a receiver that refuses changed or repeated packets."
    send:
      - {path: [eve, bob], label: "copy of SEQ 1000", color: "#c92a2a", drop: "replay list"}
    ports: {bob:eve: {text: "replay refused", tone: ok}}
```

## DTLS-SRTP up close: the fingerprint check and who keys whom (RFC 5763, RFC 5764, RFC 8842)

**The problem.** With DTLS-SRTP the phones agree on keys in a handshake on the media port. But a
handshake with whom? An attacker who can reach the media port could start one too.

**The fix: tie the handshake to the signaling.** RFC 5763 explains that the certificates in
DTLS-SRTP are used purely to carry each side's public key, so they can be self-signed and made on the
spot. What makes them trustworthy is the `a=fingerprint:` line: a hash of the certificate, sent in
the SDP. The rules are short.

1. **Roles.** RFC 5763 says the offerer MUST use `a=setup:actpass` and be ready for a DTLS
   ClientHello before the answer arrives. The answerer MUST pick `active` or `passive`, and `active`
   is recommended, because then the answer and the handshake can happen at the same time. Whoever is
   active sends the ClientHello. (In the real run above, Bob opened the handshake.)
2. **The check.** The certificate presented in the handshake MUST match the fingerprint received in
   the SDP. If it does not match, the endpoint MUST tear down the media session immediately.
3. **Keys for each direction.** Once the handshake succeeds, RFC 5764 uses a TLS exporter with the
   label `EXTRACTOR-dtls_srtp` to produce four values: a master key and a master salt for the DTLS
   client's direction and another pair for the server's. Each pair goes into the RFC 3711 key
   derivation from the previous Part. Each side encrypts with its own write key and only *decrypts*
   with the other's.
4. **When to start again.** RFC 8842 updates RFC 5763: a new DTLS association is needed when the
   setup roles change, when a fingerprint changes, or when the new `a=tls-id` attribute changes
   value, which lets a re-offer say explicitly "keep the old association" or "make a new one".

**The weak spot is the signaling.** The fingerprint is only as good as the path that carried it.
RFC 5763 says the scheme requires integrity protection on the signaling: SIP Identity gives the
strongest protection, and even hop-by-hop TLS helps against attackers who do not control a proxy.
Because DTLS-SRTP needs signaling *integrity* and not secrecy, a proxy that reads the SDP learns
nothing it can use to decrypt the call, unlike SDES. But a proxy that could *rewrite* the
fingerprint could stand in the middle. That is why PASSporT, the token STIR uses at the end of this
lesson, has an optional `mky` claim that signs the `a=fingerprint` values themselves.

```show
title: "DTLS-SRTP: a fingerprint in SDP, a check on the media port"
text: "Alice offers a fingerprint of her certificate through the proxy; Bob answers with his. Watch the handshake pass the check, and an impostor on the media port fail it."
simplifies: "One proxy carries the SDP; the ICE checks, the DTLS messages and the certificates' other fields are left out. Fingerprints are cut to two bytes, and the impostor is the lesson's example."
stage:
  nodes:
    alice: {at: [40, 150], kind: phone, label: "alice (offerer)"}
    proxy: {at: [260, 40], kind: server, label: "SIP proxy"}
    bob: {at: [480, 150], kind: phone, label: "bob (answerer)"}
    mallory: {at: [260, 240], kind: host, label: "impostor"}
  links: [alice-proxy, proxy-bob, alice-bob, mallory-alice]
tables:
  "alice's check":
    columns: [from SDP, from handshake, result]
    rows: []
simulate:
  - caption: "Alice's offer carries a=setup:actpass and the SHA-256 fingerprint of her self-signed certificate. Bob answers a=setup:active with his own fingerprint, 7A:C4:… The proxy can read both, but they are no secret."
    send:
      - {path: [alice, proxy, bob], label: "offer: actpass, fp", color: "#1c7ed6", pdu: {proto: SDP offer, setup: actpass, fingerprint: "sha-256 50:1E:…"}}
      - {path: [bob, proxy, alice], label: "answer: active, fp", color: "#1c7ed6", at: 0.6, pdu: {proto: SDP answer, setup: active, fingerprint: "sha-256 7A:C4:…"}}
  - caption: "Bob is active, so he sends the DTLS ClientHello on the media port. Alice hashes the certificate Bob presents: 7A:C4:…, the same as in his SDP answer. The handshake completes."
    send:
      - {path: [bob, alice], label: "DTLS handshake", color: "#2b8a3e"}
    tables: {"alice's check": {set: [["bob: 7A:C4:…", "7A:C4:…", "match"]]}}
    ports: {alice:bob: {text: "fingerprint OK", tone: ok}}
  - caption: "Both sides run the exporter EXTRACTOR-dtls_srtp: one master key and salt for the client's direction, one for the server's. Bob sends with the client keys, Alice with the server keys, and the SRTP starts."
    send:
      - {path: [bob, alice], label: "SRTP", color: "#2b8a3e"}
      - {path: [alice, bob], label: "SRTP", color: "#2b8a3e", at: 0.5}
  - caption: "An impostor sends Alice its own handshake on the media port. Its certificate hashes to 3F:09:…, which is in no SDP she received, so she tears the session down. What you end with: the keys never cross the signaling path, and the signaling only has to vouch for whose certificate to expect."
    send:
      - {path: [mallory, alice], label: "DTLS handshake", color: "#c92a2a", drop: "fingerprint mismatch"}
    tables: {"alice's check": {set: [["bob: 7A:C4:…", "3F:09:… (impostor)", "mismatch: tear down"]]}}
    ports: {alice:mallory: {text: "rejected", tone: bad}}
```

## Digest authentication step by step (RFC 3261 §22, RFC 7616, RFC 8760)

**The problem.** A registrar must know the `REGISTER` really comes from extension 1001, but the
password must never cross the network, not even inside TLS, where every proxy could read it.

**The fix: challenge and response.** SIP borrowed the Hypertext Transfer Protocol's (HTTP) Digest scheme (RFC 3261 §22). The server
sends a fresh random value; the phone proves it knows the password by hashing it together with that
value. Here is the whole exchange, as RFC 7616 and RFC 8760 define it today.

1. **The challenge.** Alice's first `REGISTER` has no credentials. The registrar answers `401
   (Unauthorized)` with a `WWW-Authenticate` header: the `realm` (which password database to use),
   a `nonce` (a value the server makes up for this challenge), `qop=auth` and an `algorithm`. A proxy challenges
   the same way with `407 (Proxy Authentication Required)` and `Proxy-Authenticate`. RFC 8760 lets
   the server send several challenges, one per algorithm, in the order it prefers, for example
   SHA-256 first and Message Digest 5 (MD5) second; the phone should use the topmost one it supports.
2. **HA1, the secret part.** The phone hashes `username:realm:password`, here `1001:asterisk:` and the
   password. Only this step uses the password.
3. **HA2, the request part.** It hashes `method:uri`, here `REGISTER:sip:192.0.2.2`, binding the
   answer to this request.
4. **The response.** It hashes `HA1:nonce:nc:cnonce:qop:HA2`. The `cnonce` is a random value of the
   phone's own, which RFC 7616 says is there to foil chosen-plaintext attacks, and `nc` is a nonce
   count, `00000001` the first time a nonce is used; if the server sees the same count twice, the request
   is a replay.
5. **The proof.** Alice sends the `REGISTER` again with an `Authorization` header carrying the
   username, realm, nonce, uri, `nc`, `cnonce`, `qop` and the response. The registrar, which knows
   the password (or a stored HA1), computes the same hashes; if the responses match, it answers
   `200 OK`.

RFC 8760 updated SIP Digest in 2020: it adds SHA-256 and SHA-512/256, whose responses are 64
hexadecimal characters instead of MD5's 32, makes support for `qop` required, and says MD5 remains only for
backward compatibility and is NOT RECOMMENDED. It also warns that offering MD5 next to SHA-256 opens a
downgrade attack, and that the most effective fix is to stop supporting MD5. RFC 8760 also says SIP
must never accept or ask for Basic authentication, which would send the password itself.

What Digest does not do is just as important. It proves the request came from someone who knows the
password; it does not hide the request, and the next Part shows what an eavesdropper can do with a
captured challenge and response.

```show
title: "SIP Digest with SHA-256: from 401 to 200 OK"
text: "Alice registers extension 1001. Follow the three hashes her phone computes from the challenge, and what the registrar checks."
simplifies: "One REGISTER over TLS to one registrar with qop=auth; hashes are cut to 12 of their 64 hex characters, and the password, nonce and cnonce are made-up examples (the password is never sent). The formulas are RFC 7616's."
stage:
  nodes:
    alice: {at: [40, 130], kind: phone, label: "alice (1001)"}
    reg: {at: [480, 130], kind: pbx, label: "registrar"}
  links: [alice-reg]
tables:
  "alice's phone computes":
    columns: [step, hashed text, SHA-256 (first 12)]
    rows: []
simulate:
  - caption: "The first REGISTER has no credentials. The registrar answers 401 with realm asterisk, nonce 5f2c1a9e, qop=auth and SHA-256 listed first, MD5 second."
    send:
      - {path: [alice, reg], label: "REGISTER", color: "#1c7ed6"}
      - {path: [reg, alice], label: "401 + challenge", color: "#e8590c", at: 0.6, pdu: {proto: SIP 401, realm: asterisk, nonce: 5f2c1a9e, algorithm: "SHA-256 (then MD5)"}}
  - caption: "HA1 hashes username, realm and password; HA2 hashes the method and URI. Only HA1 involves the password."
    tables: {"alice's phone computes": {set: [[HA1, "1001:asterisk:(password)", "9047bb34d6ad…"], [HA2, "REGISTER:sip:192.0.2.2", "c3918361d81d…"]]}}
  - caption: "The response hashes HA1, the nonce, nc 00000001, her cnonce 0a4f113b, qop and HA2."
    tables: {"alice's phone computes": {set: [[response, "HA1:nonce:nc:cnonce:auth:HA2", "d60597d34bc5…"]]}}
  - caption: "Alice sends REGISTER again with the Authorization header. The registrar computes the same three hashes from its stored credentials, gets the same response, and answers 200 OK. What you end with: proof that alice knows the password, tied to this nonce and this request, without the password ever leaving her phone."
    send:
      - {path: [alice, reg], label: "REGISTER + Authorization", color: "#1c7ed6", pdu: {proto: SIP REGISTER, nc: "00000001", cnonce: 0a4f113b, response: "d60597d34bc5…"}}
      - {path: [reg, alice], label: "200 OK", color: "#2b8a3e", at: 0.6}
    ports: {alice:reg: {text: "registered", tone: ok}}
```

## Digest weaknesses, SIP scanning, registration hijack and toll fraud

**The problem.** Even without listening to calls, attackers target VoIP servers around the clock
because a single hijacked account can run up large international call charges before anyone
notices.

This section is built on one principle: **a SIP server that will carry a call for anyone who reaches
it is spending its owner's money**. Every path into a PBX or trunk must prove who is calling, and
the bill must be watched as closely as the logs. (The Introduction tells the case behind the card
below.)

```show
title: "Toll fraud: someone else's calls on your bill"
text: Step through calls sold cheaply by a fraudster and carried on a victim's network, then the controls that stop it.
simplifies: One fraudster, one victim carrier and one destination network; how the networks were entered is left out, and the figures are the allegations in the 2009 Department of Justice release.
stage:
  nodes:
    cust: {at: [40, 120], kind: phone, label: "fraudster's customers"}
    fraud: {at: [240, 120], kind: server, label: "fake wholesaler"}
    victim: {at: [470, 120], kind: server, label: victim VoIP carrier}
    pstn: {at: [700, 120], kind: exchange, label: phone network}
  links: [cust-fraud, fraud-victim, victim-pstn]
tables:
  "victim's bill":
    columns: [item, amount]
    rows: []
simulate:
  - caption: "Telecom businesses buy cheap minutes from what looks like a wholesaler, and send their calls to it."
    send:
      - {from: cust, to: fraud, label: calls, color: "#1c7ed6"}
  - caption: "The 'wholesaler' owns no routes. Without the carrier knowing, the calls are pushed through the victim carrier's network to the phone network."
    send:
      - {path: [fraud, victim, pstn], label: unauthorized calls, color: "#c92a2a"}
  - caption: "The victim carrier pays for every call. The Newark company was billed for more than 500,000 calls; the whole scheme sold over 10 million minutes, losing over $1.4 million in under a year."
    tables: {"victim's bill": {set: [[unauthorized calls, "500,000+"], [scheme total, "10 million+ min, $1.4 million+"]]}}
    ports: {victim:fraud: {text: paying for calls, tone: bad}}
  - caption: "The defense: accept calls only from authenticated users and allowlisted trunk peers, cap concurrent calls and destinations, and alert on spend. The unauthorized calls are refused."
    send:
      - {from: fraud, to: victim, label: unauthorized call, color: "#c92a2a", drop: not authenticated}
    ports: {victim:fraud: {text: refused, tone: ok}}
```

Four linked weaknesses explain why VoIP attacks succeed so often:

1. **Offline cracking of Message Digest 5 (MD5) Digest over UDP:** in RFC 3261 Digest auth, the
   server sends `nonce` in `401` and the phone replies with `MD5(HA1:nonce:HA2)`. Any sniffer who
   copies those two UDP packets can test billions of weak passwords **offline** on a Graphics
   Processing Unit (GPU) without touching the server again. **Fix:** enforce TLS, use long random
   SIP passwords (never `1234` or the extension number), and upgrade to SHA-256 Digest (RFC 8760).
2. **SIP scanning (`REGISTER` / `OPTIONS` sweeps):** bots sweep UDP 5060 for open PBXs, find valid
   extensions by spotting servers that reply `401` for real users versus `404` for fake ones, and
   then brute-force passwords. **Fix:** return the same response (`401` or drop) for unknown users,
   use **fail2ban** or SBC rate limits to ban offending IPs, and restrict SIP trunks by IP allowlist.
3. **Registration hijack:** once an attacker steals or guesses Alice's credentials, they send
   `REGISTER` with their own IP in `Contact:`, overwriting Alice's Address of Record (AoR) binding.
   Every call meant for Alice now rings the attacker.
4. **Toll fraud:** using a hijacked extension—or an open PBX dial-plan context—the attacker places
   hundreds of simultaneous calls to expensive international or premium-rate numbers. **Fix:** keep
   `[from-trunk]` separate from outbound contexts, block unneeded country codes, cap concurrent
   calls per extension, and set carrier spend alerts.

**What the PBX itself can do.** Most of these defenses are settings, not products. Asterisk's PJSIP
driver, the SIP stack Asterisk uses in the labs, shows the kinds of knobs to look for in any PBX:

- **Notice the sweep.** Its global options `unidentified_request_count` and
  `unidentified_request_period` say that if that many requests that match no known endpoint arrive
  from one address within that period, Asterisk raises a security event. A log watcher such as
  fail2ban turns those events into firewall blocks.
- **Limit who may connect at all.** Each endpoint can name an `acl`, sections of `acl.conf` listing
  the networks its requests may come from, and a `contact_acl`, which checks the address in the
  request's `Contact` header the same way. An office phone has no business
  registering from another continent; a SIP trunk should accept only its provider's addresses.
- **Limit how many bindings one account can hold.** An address of record's `max_contacts` caps the
  devices that can register to it; with `remove_existing`, a new registration removes enough
  existing contacts to stay within the cap. With a cap of one, a stolen password cannot quietly add
  a second phone alongside the real one.

None of these replace a long random password. They shrink how many guesses a scanner gets, from how
far away, and what a stolen password can do.

```show
title: "Offline MD5 Digest cracking over UDP vs TLS + SHA-256"
text: "See how a passive sniffer captures one 401 nonce and Authorization hash over UDP 5060 and cracks a weak password offline without touching the PBX again."
simplifies: "One REGISTER challenge/response; offline cracking rate depends on password entropy and GPU hardware."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    tap: {at: [260, 120], label: "passive sniffer"}
    pbx: {at: [480, 120], kind: pbx, label: "PBX registrar"}
  links: [alice-tap, tap-pbx]
tables:
  "Captured material":
    columns: [transport, sniffer captures, "offline crack?"]
    rows: []
simulate:
  - caption: "Over UDP 5060: the sniffer copies the server's 401 nonce and Alice's MD5 Authorization response. Even though the password was never sent, the sniffer can try password guesses offline, as fast as its hardware allows, and the server logs nothing."
    send:
      - path: [pbx, tap, alice]
        label: "401 (nonce)"
        color: "#e8590c"
        pdu: {proto: SIP 401, Nonce: "dcd98b71...", Alg: MD5}
      - path: [alice, tap, pbx]
        label: "REGISTER (MD5 resp)"
        color: "#c92a2a"
        at: 0.7
        pdu: {proto: SIP REGISTER, Response: "6629fae4..."}
    ports: {tap:alice: {text: "hash captured", tone: bad}}
    tables: {"Captured material": {set: [["UDP 5060", "nonce + MD5 hash", "Yes (weak pass)"]]}}
  - caption: "Over TLS 1.3, with SHA-256 Digest and a long random password: the sniffer never sees the nonce or the hash, and even a captured hash would resist guessing. What you end with: TLS takes the material away, the strong password makes it useless anyway; use both."
    send:
      - path: [alice, tap, pbx]
        label: "TLS 1.3 (encrypted)"
        color: "#2b8a3e"
        pdu: {proto: SIP/TLS, Auth: "SHA-256 + long random secret", Visible: "ciphertext only"}
    ports: {tap:alice: {text: "nothing captured", tone: ok}}
    tables: {"Captured material": {set: [["TLS 5061", "ciphertext only", "No"]]}}
```

```show
title: "SIP scanner REGISTER sweep and fail2ban-style block"
text: "A bot tries extensions 1000, 1001, 1002 with guessed passwords. After three failed attempts, the SBC / fail2ban bans the scanner's IP."
simplifies: "Three-strike threshold for illustration; real deployments also rate-limit per second and block known scanner User-Agents."
stage:
  nodes:
    bot: {at: [40, 120], kind: host, label: "scanner 198.51.100.77"}
    sbc: {at: [260, 120], kind: server, label: "SBC + fail2ban"}
    pbx: {at: [480, 120], kind: pbx, label: "PBX registrar"}
  links: [bot-sbc, sbc-pbx]
tables:
  "fail2ban tracker (198.51.100.77)":
    columns: [attempts, status, action]
    rows: [[0, watching, allow]]
simulate:
  - caption: "Strikes 1 and 2: the scanner sends REGISTER for ext 1000, then 1001, each with a guessed password. The PBX rejects both (403 Forbidden), and fail2ban, watching the log, counts two failures from 198.51.100.77."
    send:
      - path: [bot, sbc, pbx]
        label: "REGISTER 1000 (guess)"
        color: "#e8590c"
        pdu: {proto: SIP REGISTER, To: "1000@pbx", Auth: "wrong pass"}
      - path: [pbx, sbc, bot]
        label: "403 Forbidden"
        color: "#c92a2a"
        at: 0.6
      - path: [bot, sbc, pbx]
        label: "REGISTER 1001 (guess)"
        color: "#e8590c"
        at: 1.2
      - path: [pbx, sbc, bot]
        label: "403 Forbidden"
        color: "#c92a2a"
        at: 1.8
    tables: {"fail2ban tracker (198.51.100.77)": {set: [[2, warning, "logged failures"]]}}
  - caption: "Strike 3: another bad REGISTER hits the threshold. fail2ban inserts a firewall drop rule for 198.51.100.77; every further packet is dropped silently at the SBC before reaching the PBX."
    send:
      - path: [bot, sbc]
        label: "REGISTER 1002"
        color: "#c92a2a"
        drop: "IP banned (fail2ban)"
        pdu: {proto: Firewall, Src: 198.51.100.77, Action: "DROP (banned)"}
    ports: {sbc:bot: {text: "IP banned", tone: ok}}
    tables: {"fail2ban tracker (198.51.100.77)": {set: [["3+", banned, "dropped at edge"]]}}
  - caption: "What you end with: the scanner gets a few guesses, not millions, and the PBX stops seeing its traffic at all. A ban only slows guessing down, so strong passwords stay the real defense; a scanner can also switch to another IP."
```

```show
title: "Registration hijack and toll-fraud blast stopped by dial-plan controls"
text: "An attacker compromises a weak password on ext 1005, hijacks its registration, and tries to dial a premium international number."
simplifies: "The hijacker's own outbound call is drawn; the inbound calls that now ring the attacker, and other controls such as concurrent-call caps and spend alerts, are left out."
stage:
  nodes:
    eve: {at: [40, 120], kind: host, label: "attacker (stole 1005)"}
    pbx: {at: [260, 120], kind: pbx, label: "PBX"}
    itsp: {at: [480, 120], kind: server, label: "ITSP trunk"}
  links: [eve-pbx, pbx-itsp]
tables:
  "PBX binding & policy":
    columns: [check, state, outcome]
    rows: [["ext 1005 binding", "legit desk phone", normal]]
simulate:
  - caption: "Because ext 1005 had a weak password ('1005'), the attacker passes Digest auth and overwrites 1005's Contact binding with their own IP."
    send:
      - path: [eve, pbx]
        label: "REGISTER 1005 (weak pass)"
        color: "#c92a2a"
        pdu: {proto: SIP REGISTER, AoR: "1005@pbx", Contact: "attacker-ip"}
    tables: {"PBX binding & policy": {set: [["ext 1005 binding", "HIJACKED (attacker)", "calls redirected!"]]}}
  - caption: "The attacker immediately sends an INVITE to an expensive international number. The PBX's outbound dial plan doesn't allow international destinations for ordinary extensions, so it answers 403 Forbidden and the call never reaches the trunk."
    send:
      - path: [eve, pbx]
        label: "INVITE premium intl"
        color: "#c92a2a"
        pdu: {proto: SIP INVITE, Req-URI: "(premium intl number)", Rate: "premium intl"}
      - path: [pbx, eve]
        label: "403 Intl Blocked"
        color: "#2b8a3e"
        at: 0.7
        pdu: {proto: SIP 403, Reason: "Intl blocked by dialplan"}
    ports: {pbx:itsp: {text: "trunk protected", tone: ok}}
    tables: {"PBX binding & policy": {set: [["Outbound intl policy", "blocked", "toll fraud stopped"]]}}
  - caption: "What you end with: the dial plan stopped the bill, but 1005 is still hijacked and calls for it still ring the attacker. Each control covers what the other misses: a strong password would have stopped the hijack, the country block limited the damage."
```

## STIR/SHAKEN: authenticating Caller ID across carriers

**The problem.** `P-Asserted-Identity` (the PBX trunks and numbering reading) only works inside a
bilateral **Trust Domain** between two networks that already trust each other. Across the global
Public Switched Telephone Network (PSTN) — where thousands of carriers interconnect — robocallers
routinely spoof any `From:` number they want (neighbor spoofing, fake bank numbers).

**Why "revisited".** Signing SIP identity had been tried before. RFC 8224 explains why the first
attempt, RFC 4474, had to be replaced. RFC 3261's own tools didn't fit: few phones carry the
end-user certificates that S/MIME (Secure/Multipurpose Internet Mail Extensions) needs, and Digest
only works where the two ends already share a secret.

RFC 4474 signed parts of the request, but it was "misaligned with
deployment realities". Above all it handled telephone numbers badly, though they remain the
identities SIP calls really use, and it signed material that intermediaries routinely changed. RFC
8224 deprecates it, signs a separate token, the PASSporT, instead, and notes that authority over a
telephone number is harder to establish on the Internet than authority over a domain name. It
leaves that credential system to RFC 8226, the certificates that SHAKEN uses
([RFC 8224 §1](https://www.rfc-editor.org/rfc/rfc8224.html#section-1), §3).

**The fix.** **Secure Telephone Identity Revisited (STIR)** (RFC 8224, RFC 8225) and
**Signature-based Handling of Asserted information using toKENs (SHAKEN)**—the North American
framework from the Alliance for Telecommunications Industry Solutions (ATIS) and the SIP Forum
(RFC 8588)—add **public-key cryptography** to SIP Caller ID:

1. **Originating Authentication Service (AS):** when Alice places a call, her carrier's AS creates
   a **Personal Assertion Token (PASSporT)** (RFC 8225), a signed JavaScript Object Notation (JSON)
   Web Token. It contains the calling number, destination number, timestamp, and an **Attestation
   Level**, attached to the SIP `INVITE` in an **`Identity:`** header (RFC 8224):
   - **Attestation A (Full):** the carrier originated the call, has a direct authenticated
     relationship with the customer and can identify them, *and* has established a verified
     association with the calling number: the customer may legitimately use it.
   - **Attestation B (Partial):** the same first two conditions, but *no* verified association with
     the calling number. The carrier can still trace the call to its customer.
   - **Attestation C (Gateway):** the carrier has no relationship with whoever started the call, for
     example a call arriving from an international gateway.
2. **Terminating Verification Service (VS):** the callee's carrier fetches the signing carrier's
   public certificate from the Uniform Resource Locator (URL) in `Identity:` (`info=<https://...>`).
   It checks the digital signature, and that the certificate was issued by a certification authority
   that the SHAKEN governance approved (RFC 8226 calls the root of such a chain a trust anchor), then
   passes the verified status (often shown as a "Verified" checkmark) to the callee's phone.

```mermaid
sequenceDiagram
  participant C1 as Originating Carrier (AS)
  participant CA as Certificate Repo (HTTPS)
  participant C2 as Terminating Carrier (VS)
  participant B as Callee Phone
  C1->>C2: INVITE + Identity: <signed PASSporT, attest=A, info=cert-url>
  C2->>CA: Fetch signing carrier certificate
  CA-->>C2: X.509 cert (issued by an approved CA)
  Note over C2: Verify signature, orig/dest numbers & timestamp
  C2->>B: INVITE (Caller ID Verified ✓)
```

```show
title: "STIR/SHAKEN: signing and verifying Caller ID across untrusted carriers"
text: "Watch Carrier A's Authentication Service sign an INVITE with Attestation A in the Identity header, and Carrier B's Verification Service validate it."
simplifies: "One PASSporT header and one HTTPS certificate fetch; revocation checks (CRL/OCSP) are omitted."
stage:
  nodes:
    c1: {at: [40, 120], kind: server, label: "Carrier A (AS)"}
    ca: {at: [260, 40], kind: server, label: "Cert Repo (HTTPS)"}
    c2: {at: [260, 160], kind: server, label: "Carrier B (VS)"}
    bob: {at: [480, 160], kind: phone, label: "bob's phone"}
  links: [c1-c2, c2-ca, c2-bob]
tables:
  "STIR/SHAKEN verification":
    columns: [field, value, verdict]
    rows: []
simulate:
  - caption: "Carrier A confirms Alice owns +12065550100, signs a PASSporT (attest=A) with its private key, and sends INVITE with the Identity header to Carrier B."
    send:
      - path: [c1, c2]
        label: "INVITE + Identity (A)"
        color: "#1c7ed6"
        pdu: {proto: SIP + STIR, Orig: "+12065550100", Attest: "A (Full)", Header: "Identity: eyJhbG..."}
        tag: [Orig, Attest]
    tables: {"STIR/SHAKEN verification": {set: [["PASSporT", "attest=A", "received"]]}}
  - caption: "Carrier B's Verification Service fetches Carrier A's certificate via HTTPS, checks that an approved certification authority issued it, and verifies the signature."
    send:
      - path: [c2, ca]
        label: "GET cert"
        color: "#1c7ed6"
      - path: [ca, c2]
        label: "Valid X.509 cert"
        color: "#2b8a3e"
        at: 0.6
    tables: {"STIR/SHAKEN verification": {set: [["Signature", "valid (Carrier A)", "verified ✓"]]}}
  - caption: "Carrier B delivers the call to Bob with a verified indicator. What you end with: a calling number Bob's carrier could check, across carriers that don't trust each other. Had anyone changed the number on the way, the signature would no longer match and the check would fail."
    send:
      - path: [c2, bob]
        label: "INVITE (Verified ✓)"
        color: "#2b8a3e"
    ports: {bob:c2: {text: "Verified ✓", tone: ok}}
```

## Inside the Identity header: PASSporT, x5u and the verification checks (RFC 8224, RFC 8225, RFC 8588)

**The problem.** "The carrier signs the call" hides the details that decide whether a verification
passes. What exactly is signed, how does the far carrier find the key, and what does it do when a
check fails?

**The token: PASSporT.** A **Personal Assertion Token (PASSporT)** (RFC 8225) is a JSON Web Token in
three parts: a protected header, a payload of claims, and a signature, each Base64url-encoded and
joined by dots. RFC 8588 gives a SHAKEN example. The header says `"alg":"ES256"` (an Elliptic Curve
Digital Signature Algorithm (ECDSA) signature over the P-256 curve with SHA-256), `"typ":"passport"`,
`"ppt":"shaken"` and `"x5u"`, the HTTP Secure (HTTPS) address of the signer's certificate.

The payload holds `"attest"` (A, B or C), `"dest"` (the called numbers), `"iat"` (issued-at time, in
seconds), `"orig"` (the calling number) and `"origid"`, a Universally Unique Identifier (UUID) that
lets carriers trace where a call entered the network. RFC 8588 says the claim keys MUST appear in
lexicographic order, so both ends rebuild exactly the same bytes to check.

**The header: Identity.** RFC 8224 carries the token in an `Identity` header, followed by
parameters: `info=` gives the certificate's address, `alg=` the algorithm, and `ppt=shaken` the
PASSporT type. The numbers in the token are not copied blindly: the verification service rebuilds
`orig` and `dest` from the `From` and `To` (or `P-Asserted-Identity`) of the INVITE it actually
received. If a proxy changed the calling number on the way, the rebuilt token no longer matches the
signature.

**The checks.** The terminating carrier's verification service:

1. fetches the certificate from the `x5u`/`info` address over HTTPS and checks that it trusts the
   certification authority that issued it;
2. checks that the `iat` is fresh; RFC 8224 recommends allowing sixty seconds, which also blunts
   replays of a captured header;
3. verifies the signature over the header and the rebuilt claims;
4. passes the result toward the callee, who may see it as a "verified" mark.

When something fails, RFC 8224 defines the answers: `428 (Use Identity Header)` when a policy
requires a signature and none came, `436 (Bad Identity Info)` when the certificate cannot be fetched,
`437 (Unsupported Credential)` when it can be fetched but is not supported, for example because its
certification authority is not trusted, and `438 (Invalid Identity
Header)` when the signature does not verify.

```show
title: "Verifying a SHAKEN PASSporT: one good call, one altered number"
text: "Carrier A signs a call from +1 215 555 0121 with attestation A. Watch Carrier B rebuild the token from the INVITE it received, check the time and the signature, and then see the same checks catch a calling number changed in transit."
simplifies: "The numbers, URL and origid are RFC 8588's example; certificate chain and revocation checks are one step, and the transit network is one box. The 60-second window is RFC 8224's recommendation."
stage:
  nodes:
    c1: {at: [40, 150], kind: server, label: "Carrier A (signer)"}
    transit: {at: [250, 150], kind: cloud, label: "transit"}
    c2: {at: [460, 150], kind: server, label: "Carrier B (verifier)"}
    repo: {at: [460, 40], kind: server, label: "cert.example.org"}
    bob: {at: [650, 150], kind: phone, label: "callee"}
  links: [c1-transit, transit-c2, c2-repo, c2-bob]
tables:
  "Carrier B's checks":
    columns: [check, call 1, call 2]
    rows: []
simulate:
  - caption: "Carrier A builds the PASSporT: ES256, ppt shaken, x5u of its certificate; claims in alphabetical order, attest A, dest, iat, orig and origid. It signs it and adds it to the INVITE as the Identity header."
    send:
      - {path: [c1, transit, c2], label: "INVITE + Identity", color: "#1c7ed6", pdu: {proto: PASSporT shaken, attest: A, orig: "12155550121", dest: "12155550131", iat: "1443208345"}, tag: [orig, attest]}
  - caption: "Carrier B fetches the certificate named in x5u over HTTPS. It checks that it trusts the issuing authority and that iat is within 60 seconds, rebuilds orig and dest from the INVITE's own From and To, and verifies the signature."
    send:
      - {path: [c2, repo], label: "GET certificate", color: "#1c7ed6"}
      - {path: [repo, c2], label: "certificate", color: "#2b8a3e", at: 0.6}
    tables: {"Carrier B's checks": {set: [["certificate", "trusted", ""], ["iat fresh", "within 60 s", ""], ["signature", "verifies", ""]]}}
  - caption: "Call 1 goes to the callee marked as verified, attestation A."
    send:
      - {path: [c2, bob], label: "INVITE (verified, A)", color: "#2b8a3e"}
    ports: {bob:c2: {text: "verified A", tone: ok}}
  - caption: "Call 2 carries the same kind of header, but someone in transit changed the From number. Carrier B rebuilds orig from the From it received, the signed bytes differ, and the signature fails: 438 (Invalid Identity Header). What you end with: the signature covers the numbers the callee will see, so changing them breaks it."
    send:
      - {path: [c1, transit], label: "INVITE + Identity", color: "#1c7ed6"}
      - {path: [transit, c2], label: "From changed", color: "#c92a2a", at: 0.5}
      - {path: [c2, transit], label: "438 Invalid Identity", color: "#c92a2a", at: 0.9}
    tables: {"Carrier B's checks": {set: [["certificate", "trusted", "trusted"], ["iat fresh", "within 60 s", "within 60 s"], ["signature", "verifies", "fails (orig differs)"]]}}
    ports: {c2:transit: {text: "438", tone: bad}}
```

```quiz
question: "An administrator turns on SDES (a=crypto: in SDP) for SRTP audio encryption, but leaves SIP signaling on cleartext UDP port 5060. Is the call's audio safely encrypted against a passive eavesdropper?"
choices:
  - text: "Yes — because SRTP encrypts every RTP packet with AES-128"
    why: "AES-128 is strong, but SDES transmits the AES master key and salt inside the SDP body."
  - text: "No — because SDES sends the SRTP master key in Base64 inside the unencrypted SIP INVITE, so any sniffer can decode the key and decrypt the audio"
    correct: true
    why: "RFC 4568 explicitly requires signaling confidentiality (SIP over TLS) whenever SDES is used, otherwise the key itself is exposed in cleartext."
  - text: "Yes — because Base64 is a form of encryption"
    why: "Base64 is a trivial, reversible text encoding, not encryption."
```

```quiz
question: "Why is DTLS-SRTP generally preferred over SDES for end-to-end media confidentiality?"
choices:
  - text: "Because DTLS-SRTP negotiates ephemeral SRTP keys directly on the media port, so intermediate SIP proxies never see the media keys and forward secrecy is preserved"
    correct: true
    why: "With DTLS-SRTP (RFC 5763/5764), SDP only carries certificate fingerprints; the actual SRTP keys are derived directly between the media endpoints."
  - text: "Because DTLS-SRTP does not require RTP headers"
    why: "DTLS-SRTP still encrypts standard SRTP packets with the 12-byte cleartext RTP header."
  - text: "Because DTLS-SRTP eliminates the need for NAT traversal"
    why: "DTLS-SRTP runs over the media path established by ICE/NAT traversal; it does not replace NAT traversal."
```

```quiz
question: "In STIR/SHAKEN, what does Attestation Level A mean compared to Attestation Level C?"
choices:
  - text: "Level A means the call is encrypted with SRTP; Level C means cleartext RTP"
    why: "STIR/SHAKEN attests Caller ID authenticity, not media encryption."
  - text: "Level A means the originating carrier authenticated the customer AND verified they are authorized to use that calling number; Level C means the call arrived from an external gateway and the carrier cannot verify the caller"
    correct: true
    why: "Attestation A (Full) gives the strongest assurance that the calling number is not spoofed, whereas C (Gateway) only records where the call entered the carrier's network."
  - text: "Level A is for emergency 911 calls only; Level C is for normal calls"
    why: "Attestation A, B and C apply to all ordinary PSTN/SIP calls signed by STIR/SHAKEN."
```

```quiz
question: "In a DTLS-SRTP call, the certificate Bob presents in the handshake does not hash to the a=fingerprint value in his SDP answer. What must Alice's phone do?"
choices:
  - text: "Tear down the media session immediately"
    correct: true
    why: "RFC 5763 §5: the certificate presented during the DTLS handshake MUST match the fingerprint exchanged in the SDP, and if it does not, the endpoint MUST tear down the media session immediately."
  - text: "Continue, because self-signed certificates are never trusted anyway"
    why: "RFC 5763 §1 says the certificates may be self-signed: what makes them trustworthy is the fingerprint carried in the signaling, so a mismatch is exactly the attack the check exists for."
  - text: "Fall back to SDES keys in the same SDP"
    why: "A DTLS-SRTP offer (UDP/TLS/RTP/SAVP) carries no a=crypto keys to fall back on; RFC 5763 requires tearing the session down."
```

```quiz
question: "A registrar's 401 lists two WWW-Authenticate headers for the same realm, SHA-256 first and MD5 second. The phone supports both. Which should it use, and what risk does the second header bring?"
choices:
  - text: "MD5, because it is the SIP default"
    why: "RFC 8760 §3: MD5 remains only for backward compatibility and its use is NOT RECOMMENDED."
  - text: "SHA-256, the topmost one it supports; offering MD5 at all leaves room for a downgrade attack"
    correct: true
    why: "RFC 8760 §2.4: the UAC SHOULD use the topmost header field it supports; §3 warns that keeping MD5 opens a downgrade attack, best fixed by not supporting MD5."
  - text: "Either: both give the same 32-character response"
    why: "RFC 8760 §2.2: SHA-256 responses are 64 hexadecimal characters; MD5's are 32."
```

*In the labs:* the `voip-secure` series starts from a REGISTER and an INVITE read in an eavesdropper's
capture on the office Local Area Network (LAN), moves the signaling into TLS on the Asterisk PBX
and both phones (`voip-secure-tls`), then moves the voice into SRTP keyed through SDES
(`voip-secure-srtp`), until the capture holds nothing she can use. No lab runs a REGISTER scan yet.

## Summary

- SIP over TLS hides the signaling on one hop at a time. Every proxy still reads the message, and
  the audio is not covered at all.
- A sips: address asks for TLS on every hop, and for the request to fail rather than travel without
  it.
- SRTP encrypts the audio and adds an authentication tag. The RTP header stays readable but cannot
  be changed unnoticed.
- SDES puts the SRTP key in the SDP, so it is only safe inside TLS, and every proxy on the way sees
  it. DTLS-SRTP makes the keys on the media path and puts only a fingerprint in the SDP.
- One master key and salt give separate keys for each job. The receiver checks the tag first, then
  refuses packets it has already accepted.
- Digest proves that the phone knows the password without sending it. A captured challenge and
  response still allow offline guessing, so the password must be long and random.
- Scanning, hijack and toll fraud are limited by layers: strong passwords, address lists, bans,
  separate dial-plan contexts, call caps and spend alerts.
- STIR/SHAKEN signs the calling and called numbers, so a carrier can check them without already
  trusting the network they came through.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hop-by-hop security | protection between neighbors only; each one decrypts and encrypts again | Encrypting signaling |
| SRTP | RTP with an encrypted payload and an authentication tag | Encrypting media |
| SDES | sending the SRTP key inside the SDP | Encrypting media |
| DTLS-SRTP | making the SRTP keys in a handshake on the media port | Encrypting media; DTLS-SRTP up close |
| Rollover counter (ROC) | each end's own count of how often the RTP sequence number has wrapped | Inside SRTP |
| Replay list | the packet indexes a receiver has already accepted | Inside SRTP |
| Fingerprint | the hash of a certificate, sent in the SDP so the other side can check it | DTLS-SRTP up close |
| Nonce | the value a server makes up for one digest challenge | Digest authentication step by step |
| Registration hijack | replacing a user's binding with the attacker's own address | Digest weaknesses |
| Toll fraud | placing calls that someone else pays for | Digest weaknesses |
| PASSporT | the signed token that carries the calling and called numbers | STIR/SHAKEN; Inside the Identity header |
| Attestation level | how much the signing carrier vouches for: A full, B partial, C gateway | STIR/SHAKEN |

## Check your understanding

1. Why does SIP over TLS alone NOT encrypt the audio of a phone call?

   <details class="deeper"><summary>Answer</summary>

   TLS on port 5061 only encrypts the SIP signaling messages (`INVITE`, `200 OK`, `BYE`). RTP
   media flows separately over UDP and requires SRTP (with SDES or DTLS-SRTP) for encryption.

   </details>

2. Why is MD5 Digest authentication over UDP port 5060 vulnerable even though the password is never
   sent in cleartext?

   <details class="deeper"><summary>Answer</summary>

   A passive sniffer captures both the server's `nonce` (in `401`) and the phone's MD5 `response`
   hash (in `Authorization`), then runs an offline dictionary or brute-force attack at billions of
   guesses per second without touching the server again.

   </details>

3. Name three defenses that together stop SIP scanning and toll fraud on a public PBX.

   <details class="deeper"><summary>Answer</summary>

   Strong random SIP passwords (or IP/mTLS allowlists), rate-limiting / fail2ban at the SBC or
   firewall, isolating `[from-trunk]` from outbound dial-plan contexts, and restricting/capping
   international and premium-rate dialing.

   </details>

4. What problem does STIR/SHAKEN solve that `P-Asserted-Identity` (RFC 3325) cannot?

   <details class="deeper"><summary>Answer</summary>

   `P-Asserted-Identity` relies on a bilateral Trust Domain between two cooperating networks and
   must be stripped at untrusted borders. STIR/SHAKEN uses public-key digital signatures
   (PASSporT) so a terminating carrier can cryptographically verify Caller ID across untrusted
   transit networks.

   </details>

5. In SRTP, why does the receiver need the rollover counter even though it is never in the packet?

   <details class="deeper"><summary>Answer</summary>

   The 16-bit sequence number wraps after 65,536 packets. The packet index, 2^16 × ROC + SEQ (RFC
   3711 §3.3.1), must not repeat under one key, and the authentication tag is computed over the
   packet followed by the ROC, so both ends must keep the same count.

   </details>

6. What does a verification service rebuild before it checks a PASSporT signature, and why?

   <details class="deeper"><summary>Answer</summary>

   It rebuilds the `orig` and `dest` claims from the INVITE it actually received (RFC 8224 §4.1 and
   §6.2). If anyone changed the calling or called number in transit, the rebuilt token differs from
   the signed one and the signature fails (`438 Invalid Identity Header`).

   </details>

## Where you'll see this

- `voip-reading-troubleshooting-voip`: how TLS and SRTP affect packet captures (and how to
  troubleshoot encrypted calls using SBC/PBX SIP logs and `sngrep`).
- `labs/security`: general threat modeling, defense in depth, TLS and firewall controls that
  complement VoIP security.

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html): SIP (§18.1.1 and §19.1.2, default port 5061 for TLS)
- [RFC 8446](https://www.rfc-editor.org/rfc/rfc8446.html) and [RFC 5630](https://www.rfc-editor.org/rfc/rfc5630.html): TLS 1.3 and the `sips:` URI scheme
- [RFC 3711](https://www.rfc-editor.org/rfc/rfc3711.html): The Secure Real-time Transport Protocol (SRTP) (§3.1 packet format)
- [RFC 7714](https://www.rfc-editor.org/rfc/rfc7714.html): AES-GCM Authenticated Encryption in the Secure Real-time Transport Protocol (SRTP)
- [RFC 4568](https://www.rfc-editor.org/rfc/rfc4568.html): Session Description Protocol (SDP) Security Descriptions for Media Streams (SDES)
- [RFC 5763](https://www.rfc-editor.org/rfc/rfc5763.html) and [RFC 5764](https://www.rfc-editor.org/rfc/rfc5764.html): Framework for Establishing an SRTP Security Context Using DTLS (DTLS-SRTP)
- [RFC 8760](https://www.rfc-editor.org/rfc/rfc8760.html): SIP Digest Access Authentication Using SHA-256 and SHA-512/256
- [RFC 8224](https://www.rfc-editor.org/rfc/rfc8224.html), [RFC 8225](https://www.rfc-editor.org/rfc/rfc8225.html) and [RFC 8588](https://www.rfc-editor.org/rfc/rfc8588.html): Authenticated Identity Management in SIP (STIR), PASSporT, and SHAKEN
- [ATIS-1000074: Signature-based Handling of Asserted information using toKENs (SHAKEN)](https://www.atis.org/sti-ga/resources/): the SHAKEN framework, attestation levels A, B and C
- U.S. Attorney's Office, District of New Jersey, ["Computer Hacker Fugitive Extradited for Cybercrimes Relating to VOIP Telephone Services"](https://www.justice.gov/sites/default/files/criminal-ccips/legacy/2012/03/15/penExtra.pdf), U.S. Department of Justice press release, 15 October 2009: the June 2006 complaint, the posing wholesaler, calls routed through providers' networks, 10 million minutes, $1.4 million in under a year, 500,000 unauthorized calls billed to a Newark company (Introduction; Digest weaknesses, SIP scanning, registration hijack and toll fraud)
- M. Baugher, D. McGrew, M. Naslund, E. Carrara and K. Norrman, ["The Secure Real-time Transport Protocol (SRTP)", RFC 3711](https://www.rfc-editor.org/rfc/rfc3711.html), March 2004: §1 additive stream cipher for high throughput and low packet expansion; §2 security and functional goals, SRTCP integrity mandatory, header compression, low cost, loss tolerance, wired and wireless; §9.4 headers in the clear for header compression and what leaks; authors and organizations from Authors' Addresses (What SRTP was built to be; Introduction)
- E. Audet, ["The Use of the SIPS URI Scheme in the Session Initiation Protocol (SIP)", RFC 5630](https://www.rfc-editor.org/rfc/rfc5630.html), October 2009: §3.1.3 and §3.3 SIPS means TLS on each hop and fail rather than downgrade, §3.1.4 UDP not valid and transport=tls deprecated, §5.1.2 480 with warnings 380 and 381 and 416, §5.3 last-hop exception deprecated (Encrypting signaling; Introduction)
- [RFC 3711 §3.2.1, §3.3, §3.3.1, §3.3.2, §4.2 and §4.3](https://www.rfc-editor.org/rfc/rfc3711.html#section-4.3): the ROC and the 48-bit index, verify the tag before decrypting, the replay list (window at least 64), the tag over the authenticated portion and the ROC, key derivation labels 0x00–0x05 (Inside SRTP)
- [RFC 4568 §6.2.1 and §6.3.1](https://www.rfc-editor.org/rfc/rfc4568.html#section-6.2.1): AES_CM_128_HMAC_SHA1_80 key, salt and tag sizes, the 30-byte inline value, 2^48 packet lifetime, a single derivation when no KDR is given (Inside SRTP)
- [RFC 5763 §1, §5 and §8](https://www.rfc-editor.org/rfc/rfc5763.html#section-5): self-signed certificates as key carriers, setup actpass/active/passive, the fingerprint MUST match or the session is torn down, signaling integrity required (DTLS-SRTP up close)
- [RFC 5764 §4.2](https://www.rfc-editor.org/rfc/rfc5764.html#section-4.2): the EXTRACTOR-dtls_srtp exporter and the client and server write keys and salts (DTLS-SRTP up close)
- C. Holmberg and R. Shpount, ["Session Description Protocol (SDP) Offer/Answer Considerations for Datagram Transport Layer Security (DTLS) and Transport Layer Security (TLS)", RFC 8842](https://www.rfc-editor.org/rfc/rfc8842.html), January 2021: §3 when a new DTLS association is needed, §4 the tls-id attribute (DTLS-SRTP up close; Introduction)
- R. Shekh-Yusef, D. Ahrens and S. Bremer (eds.), ["HTTP Digest Access Authentication", RFC 7616](https://www.rfc-editor.org/rfc/rfc7616.html), September 2015: §3.3 the challenge, §3.4 nc and cnonce, §3.4.1–§3.4.3 response, A1 and A2 (Digest authentication step by step)
- [RFC 3261 §22](https://www.rfc-editor.org/rfc/rfc3261.html#section-22): 401 with WWW-Authenticate from user agents and registrars, 407 with Proxy-Authenticate from proxies (Digest authentication step by step)
- [RFC 8760 §2.2–§2.4, §2.6 and §3](https://www.rfc-editor.org/rfc/rfc8760.html#section-2): SHA-256 and SHA-512/256, 64-character responses, several challenges in order of preference, qop support required, no Basic, MD5 NOT RECOMMENDED and the downgrade risk (Digest authentication step by step)
- Asterisk documentation, ["res_pjsip configuration"](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): global `unidentified_request_count` and `unidentified_request_period`, endpoint `acl` and `contact_acl`, AoR `max_contacts` and `remove_existing` (Digest weaknesses, SIP scanning, registration hijack and toll fraud)
- J. Peterson, C. Jennings, E. Rescorla and C. Wendt, ["Authenticated Identity Management in the Session Initiation Protocol (SIP)", RFC 8224](https://www.rfc-editor.org/rfc/rfc8224.html), February 2018: §1 why RFC 3261's mechanisms and RFC 4474 fell short (few end-user certificates, Digest needs a shared secret, telephone numbers handled badly, signed material that intermediaries alter), RFC 4474 deprecated, PASSporT; §3 authority over telephone numbers harder than over domain names, credentials left to RFC 8226; authors from Authors' Addresses (Why "revisited"; Introduction)
- [RFC 8588 §1](https://www.rfc-editor.org/rfc/rfc8588.html#section-1): SHAKEN uses the RFC 8226 certificates for cryptographic validation (Why "revisited")
- [RFC 8226](https://www.rfc-editor.org/rfc/rfc8226.html) and TransNexus, ["TransNexus approved as a SHAKEN Certification Authority"](https://transnexus.com/news/2019/transnexus-sti-ca/), 2019: a certificate chains to a trust anchor the verifier trusts, and the SHAKEN policy administrator approves the certification authorities that issue them (STIR/SHAKEN)
- [RFC 8225 §4, §5 and §5.2.2](https://www.rfc-editor.org/rfc/rfc8225.html#section-5): PASSporT header (typ, alg, x5u), claims (iat, orig, dest) and the optional mky claim for media key fingerprints; ES256 required (DTLS-SRTP up close; Inside the Identity header)
- [RFC 8224 §4, §4.1, §6.2 and §6.2.2](https://www.rfc-editor.org/rfc/rfc8224.html#section-6.2): the Identity header and its info, alg and ppt parameters, orig and dest built from the request, rebuilt and checked by the verifier, sixty-second freshness, 428, 436, 437 and 438 (Inside the Identity header)
- [RFC 8588 §3–§6 and §8](https://www.rfc-editor.org/rfc/rfc8588.html#section-6): attest and origid claims, the example SHAKEN PASSporT, claim keys in lexicographic order (Inside the Identity header)
- STI Governance Authority (ATIS), ["Improper Attestation"](https://sti-ga.atis.org/wp-content/uploads/2023/05/Improper-Attestation-Final.pdf), February 2023, Attachment A: the ATIS-1000074 conditions for Full (A), Partial (B) and Gateway (C) attestation (STIR/SHAKEN)
