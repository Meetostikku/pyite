# SIP security: TLS, SRTP, toll fraud, scanning, hijack and STIR/SHAKEN

Any Session Initiation Protocol (SIP) server exposed on User Datagram Protocol (UDP) port 5060
gets probed by automated scanners sweeping the Internet. Unlike a public web server, a compromised
Private Branch Exchange (PBX) can be turned into cash overnight by placing thousands of
premium-rate international calls (**toll fraud**).

Unencrypted SIP and Real-time Transport Protocol (RTP) also let any passive eavesdropper listen to
calls and capture password hashes. Securing Internet Protocol (IP) telephony—Voice over IP
(VoIP)—therefore has two halves:

- **encrypting the traffic:** protecting SIP signalling with Transport Layer Security (TLS) and
  audio media with Secure Real-time Transport Protocol (SRTP);
- **stopping abuse:** defending against Digest cracking, extension scanning, registration
  hijacking, toll fraud, and caller-ID spoofing.

## Encrypting signalling: SIP over TLS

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
protects SIP signalling**. RTP audio travels in separate UDP packets and stays unencrypted unless
you also enable **SRTP**.

```show
title: "Cleartext SIP/UDP vs SIP over TLS 1.3 (port 5061)"
text: "Compare what an on-path eavesdropper sees on UDP 5060 versus TLS 5061."
simplifies: "Single hop from phone to PBX; TLS 1.3 handshake is summarised into one setup step."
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
  - caption: "Over TLS 1.3 (TCP 5061): Alice verifies the PBX certificate and sends SIP inside encrypted TLS records. The sniffer sees only IP addresses, port 5061 and ciphertext. What you end with: the signalling is private on this hop (each proxy still decrypts it), but the audio is a separate RTP stream that TLS doesn't touch; that needs SRTP, next."
    send:
      - path: [alice, tap, pbx]
        label: "SIP/TLS 1.3 (:5061)"
        color: "#2b8a3e"
        pdu: {proto: TLS 1.3, Port: "TCP 5061", Payload: "encrypted ciphertext"}
        new: [Payload]
    ports: {tap:alice: {text: "encrypted", tone: ok}}
    tables: {"What the sniffer reads": {set: [["TLS 5061", "hidden", "hidden (ciphertext)"]]}}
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
text: "Compare SDES (key inside TLS-protected SDP) against DTLS-SRTP (key derived directly on the media UDP port, invisible even to SIP proxies)."
simplifies: "Single SIP proxy between Alice and Bob; cipher negotiation details are abbreviated."
stage:
  nodes:
    alice: {at: [40, 120], kind: phone, label: "alice"}
    proxy: {at: [260, 40], kind: server, label: "SIP proxy"}
    bob: {at: [480, 120], kind: phone, label: "bob"}
  links: [alice-proxy, proxy-bob, alice-bob]
tables:
  "Who sees the SRTP key?":
    columns: [method, "SIP proxy sees key?", "forward secrecy?"]
    rows: []
simulate:
  - caption: "SDES (RFC 4568): Alice puts a=crypto: inline:<key> inside SDP over SIP/TLS. The SIP proxy decrypts TLS to route the INVITE, so the proxy sees the SRTP key (and over cleartext UDP, any sniffer sees it too!)."
    send:
      - path: [alice, proxy, bob]
        label: "INVITE (a=crypto: <key>)"
        color: "#e8590c"
        pdu: {proto: SDES / SDP, Profile: "RTP/SAVP", Key: "inline:WVNfX19z..."}
    tables: {"Who sees the SRTP key?": {set: [[SDES, "Yes (in SDP)", No]]}}
  - caption: "DTLS-SRTP (RFC 5763/5764): SDP carries only a=fingerprint:sha-256 (no keys!). Alice and Bob run a DTLS handshake directly on the media UDP port, verify fingerprints, and derive SRTP keys the SIP proxy never sees. What you end with: both encrypt the audio; with DTLS-SRTP nobody in the signalling path ever holds the key, and fresh keys per call give forward secrecy."
    send:
      - path: [alice, proxy, bob]
        label: "INVITE (a=fingerprint)"
        color: "#1c7ed6"
        pdu: {proto: SDP, Fingerprint: "sha-256:AB:CD:..."}
      - path: [alice, bob]
        label: "DTLS handshake → SRTP"
        color: "#2b8a3e"
        at: 0.7
        pdu: {proto: DTLS-SRTP, Key Exchange: "ECDHE on media port", Media: "SRTP encrypted"}
    ports: {alice:bob: {text: "DTLS-SRTP OK", tone: ok}}
    tables: {"Who sees the SRTP key?": {set: [[DTLS-SRTP, "No (media path only)", Yes]]}}
```

## Digest weaknesses, SIP scanning, registration hijack and toll fraud

**The problem.** Even without listening to calls, attackers target VoIP servers around the clock
because a single hijacked account can run up large international call charges before anyone
notices.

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
  - caption: "What you end with: the scanner gets a few guesses, not millions, and the PBX stops seeing its traffic at all. A ban only slows guessing down, so strong passwords stay the real defence; a scanner can also switch to another IP."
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

**The problem.** `P-Asserted-Identity` (Lesson 7) only works inside a bilateral **Trust Domain**
between two networks that already trust each other. Across the global Public Switched Telephone Network (PSTN) — where thousands of
carriers interconnect — robocallers routinely spoof any `From:` number they want (neighbour
spoofing, fake bank numbers).

**The fix.** **Secure Telephone Identity Revisited (STIR)** (RFC 8224, RFC 8225) and
**Signature-based Handling of Asserted information using toKENs (SHAKEN)**—the North American
framework from the Alliance for Telecommunications Industry Solutions (ATIS) and the SIP Forum
(RFC 8588)—add **public-key cryptography** to SIP Caller ID:

1. **Originating Authentication Service (AS):** when Alice places a call, her carrier's AS creates
   a **Personal Assertion Token (PASSporT)** (RFC 8225), a signed JavaScript Object Notation (JSON)
   Web Token. It contains the calling number, destination number, timestamp, and an **Attestation
   Level**, attached to the SIP `INVITE` in an **`Identity:`** header (RFC 8224):
   - **Attestation A (Full):** the carrier knows the customer *and* verified they own that exact
     phone number.
   - **Attestation B (Partial):** the carrier knows the customer, but cannot verify they own that
     specific calling number (for example, an enterprise PBX presenting a number from another
     carrier).
   - **Attestation C (Gateway):** the carrier received the call from an external or international
     gateway and cannot verify the caller.
2. **Terminating Verification Service (VS):** the callee's carrier fetches the signing carrier's
   public certificate from the Uniform Resource Locator (URL) in `Identity:` (`info=<https://...>`).
   It checks the digital signature against the trusted Governance Authority chain and passes the
   verified status (often shown as a "Verified" checkmark) to the callee's phone.

```mermaid
sequenceDiagram
  participant C1 as Originating Carrier (AS)
  participant CA as Certificate Repo (HTTPS)
  participant C2 as Terminating Carrier (VS)
  participant B as Callee Phone
  C1->>C2: INVITE + Identity: <signed PASSporT, attest=A, info=cert-url>
  C2->>CA: Fetch signing carrier certificate
  CA-->>C2: X.509 cert (chained to Governance Authority)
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
  - caption: "Carrier B's Verification Service fetches Carrier A's certificate via HTTPS, checks that it chains to the Governance Authority, and verifies the signature."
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

```quiz
question: "An administrator turns on SDES (a=crypto: in SDP) for SRTP audio encryption, but leaves SIP signalling on cleartext UDP port 5060. Is the call's audio safely encrypted against a passive eavesdropper?"
choices:
  - text: "Yes — because SRTP encrypts every RTP packet with AES-128"
    why: "AES-128 is strong, but SDES transmits the AES master key and salt inside the SDP body."
  - text: "No — because SDES sends the SRTP master key in Base64 inside the unencrypted SIP INVITE, so any sniffer can decode the key and decrypt the audio"
    correct: true
    why: "RFC 4568 explicitly requires signalling confidentiality (SIP over TLS) whenever SDES is used, otherwise the key itself is exposed in cleartext."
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
  - text: "Level A means the originating carrier authenticated the customer AND verified they are authorised to use that calling number; Level C means the call arrived from an external gateway and the carrier cannot verify the caller"
    correct: true
    why: "Attestation A (Full) gives the strongest assurance that the calling number is not spoofed, whereas C (Gateway) only records where the call entered the carrier's network."
  - text: "Level A is for emergency 911 calls only; Level C is for normal calls"
    why: "Attestation A, B and C apply to all ordinary PSTN/SIP calls signed by STIR/SHAKEN."
```

*In the labs:* the `voip-secure` series starts from a REGISTER and an INVITE read in an eavesdropper's
capture on the office Local Area Network (LAN), moves the signalling into TLS on the Asterisk PBX
and both phones (`voip-secure-tls`), then moves the voice into SRTP keyed through SDES
(`voip-secure-srtp`), until the capture holds nothing she can use. No lab runs a REGISTER scan yet.

## Check your understanding

1. Why does SIP over TLS alone NOT encrypt the audio of a phone call?

   <details class="deeper"><summary>Answer</summary>

   TLS on port 5061 only encrypts the SIP signalling messages (`INVITE`, `200 OK`, `BYE`). RTP
   media flows separately over UDP and requires SRTP (with SDES or DTLS-SRTP) for encryption.

   </details>

2. Why is MD5 Digest authentication over UDP port 5060 vulnerable even though the password is never
   sent in cleartext?

   <details class="deeper"><summary>Answer</summary>

   A passive sniffer captures both the server's `nonce` (in `401`) and the phone's MD5 `response`
   hash (in `Authorization`), then runs an offline dictionary or brute-force attack at billions of
   guesses per second without touching the server again.

   </details>

3. Name three defences that together stop SIP scanning and toll fraud on a public PBX.

   <details class="deeper"><summary>Answer</summary>

   Strong random SIP passwords (or IP/mTLS allowlists), rate-limiting / fail2ban at the SBC or
   firewall, isolating `[from-trunk]` from outbound dial-plan contexts, and restricting/capping
   international and premium-rate dialling.

   </details>

4. What problem does STIR/SHAKEN solve that `P-Asserted-Identity` (RFC 3325) cannot?

   <details class="deeper"><summary>Answer</summary>

   `P-Asserted-Identity` relies on a bilateral Trust Domain between two cooperating networks and
   must be stripped at untrusted borders. STIR/SHAKEN uses public-key digital signatures
   (PASSporT) so a terminating carrier can cryptographically verify Caller ID across untrusted
   transit networks.

   </details>

## Where you'll see this

- `voip-reading-troubleshooting-voip`: how TLS and SRTP affect packet captures (and how to
  troubleshoot encrypted calls using SBC/PBX SIP logs and `sngrep`).
- `labs/22-security`: general threat modelling, defence in depth, TLS and firewall controls that
  complement VoIP security.

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261): SIP (§18.1.1 and §19.1.2, default port 5061 for TLS)
- [RFC 8446](https://www.rfc-editor.org/rfc/rfc8446) and [RFC 5630](https://www.rfc-editor.org/rfc/rfc5630): TLS 1.3 and the `sips:` URI scheme
- [RFC 3711](https://www.rfc-editor.org/rfc/rfc3711): The Secure Real-time Transport Protocol (SRTP) (§3.1 packet format)
- [RFC 7714](https://www.rfc-editor.org/rfc/rfc7714): AES-GCM Authenticated Encryption in the Secure Real-time Transport Protocol (SRTP)
- [RFC 4568](https://www.rfc-editor.org/rfc/rfc4568): Session Description Protocol (SDP) Security Descriptions for Media Streams (SDES)
- [RFC 5763](https://www.rfc-editor.org/rfc/rfc5763) and [RFC 5764](https://www.rfc-editor.org/rfc/rfc5764): Framework for Establishing an SRTP Security Context Using DTLS (DTLS-SRTP)
- [RFC 8760](https://www.rfc-editor.org/rfc/rfc8760): SIP Digest Access Authentication Using SHA-256 and SHA-512/256
- [RFC 8224](https://www.rfc-editor.org/rfc/rfc8224), [RFC 8225](https://www.rfc-editor.org/rfc/rfc8225) and [RFC 8588](https://www.rfc-editor.org/rfc/rfc8588): Authenticated Identity Management in SIP (STIR), PASSporT, and SHAKEN
- [ATIS-1000074: Signature-based Handling of Asserted information using toKENs (SHAKEN)](https://www.atis.org/sti-ga/resources/): the SHAKEN framework, attestation levels A, B and C
