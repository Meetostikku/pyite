# From WEP to WPA3

The primer (`wifi-primer`) left you with an uncomfortable fact: on Wi-Fi, every frame is heard by
everyone on the channel, and the management frames that set up a connection are sent in the clear.
So wireless security has two jobs that a cable did for free. It must make the traffic unreadable to
the people who can hear it (confidentiality), and it must let a client and an access point prove to
each other who they are, without a wire that only they share (authentication). This lesson follows
twenty-five years of trying to do both: the broken first attempt, the one that worked but had a
sharp edge, and the one that finally closed it.

Every mechanism here is one you will run in a lab, so read for the *why*: what each generation fixed,
and the weakness that forced the next.

## Concepts for this lab

- **WEP (Wired Equivalent Privacy).** The first 802.11 encryption, now broken and removed from the standard.
- **WPA / WPA2 / WPA3 (Wi-Fi Protected Access).** The three generations that replaced it.
- **PSK (Pre-Shared Key).** The "personal" mode: one passphrase everyone types, versus "enterprise", where each user has their own login.
- **PMK (Pairwise Master Key).** The root secret a session's keys are derived from.
- **PTK (Pairwise Transient Key).** The per-session key that encrypts one client's unicast traffic.
- **GTK (Group Temporal Key).** The shared key that encrypts broadcast and multicast to every client.
- **4-way handshake.** The four messages that turn a shared PMK into fresh PTK and GTK.
- **CCMP.** WPA2's encryption, built on the AES block cipher; it provides confidentiality and integrity.
- **SAE (Simultaneous Authentication of Equals).** WPA3-Personal's password exchange, which removes offline guessing.
- **PMF (Protected Management Frames).** Signing of management frames so a disconnect cannot be forged.
- **EAP (Extensible Authentication Protocol).** The framework enterprise Wi-Fi uses to carry a real login or certificate.

## Why the medium forces the design

Picture the problem concretely. You sit in a café; so does an attacker with a laptop in monitor
mode. Every frame your laptop sends to the access point, the attacker's radio also receives —
nothing stops it, because that is how radio works. If your traffic is to stay private, it must be
*encrypted* before it leaves your antenna, with a key the attacker does not have. And because the
attacker can also transmit, your laptop must be sure the "access point" it is talking to is the real
one, and the access point must be sure you are allowed on. On a cable these were physical facts; on
the air they must be built from cryptography. Every generation below is a different attempt at those
two jobs.

```mermaid
flowchart LR
  WEP["WEP 1997<br/>RC4, static key<br/>broken"] --> WPA["WPA 2003<br/>TKIP stopgap"]
  WPA --> WPA2["WPA2 2004<br/>CCMP + 4-way<br/>handshake"]
  WPA2 --> WPA3["WPA3 2018<br/>SAE + PMF"]
```

## WEP, and why it fell

WEP, shipped with the first 802.11 products in 1997, used the RC4 stream cipher with a static key
that everyone shared and that rarely changed. A stream cipher turns a key into a long pseudo-random
*keystream* and exclusive-ORs it with the data; its one rule is that you must never reuse a
keystream.

WEP broke that rule. It mixed the static key with a 24-bit *initialization vector* (IV)
sent in the clear, and 24 bits is small: on a busy network the same IV comes round within hours, so
two frames share a keystream and combining them cancels it, leaving the two plaintexts tangled
together and recoverable. Worse, in 2001 Fluhrer,
Mantin and Shamir showed the key itself could be recovered from enough frames, because of how RC4
used those IVs. Within a few years, tools cracked WEP keys in minutes. WEP is removed from the
current standard; it survives only as a warning.

The lesson that carried forward: a shared static key, and a cipher used carelessly, cannot protect a
medium everyone can hear.

```show
title: Why WEP fell, and what replaced it
text: Step through WEP's two weak points, then the generations that fixed them.
simplifies: "How the RC4 key was recovered is left out; the point is the reused keystream and the static key."
scene:
  type: lanes
  from: "this lesson; Fluhrer, Mantin and Shamir (2001); IEEE 802.11-2020 §12"
  lanes: [{wep: WEP (1997)}, {wpa: WPA (2003)}, {wpa2: WPA2 (2004)}]
  slots: [{cipher: cipher}, {key: keys}, {status: status}]
simulate:
  - caption: "WEP uses RC4, a stream cipher, with one static key that everyone shares and that rarely changes. A stream cipher's one rule: never reuse a keystream."
    mark: {wep.cipher: {text: RC4 stream cipher, tone: info}, wep.key: {text: "static, shared", tone: warn}}
  - caption: "Each frame mixes the static key with a 24-bit IV sent in the clear. On a busy network an IV comes round within hours, so two frames share a keystream."
    mark: {wep.key: {text: "24-bit IV repeats", tone: bad}}
  - caption: "In 2001 Fluhrer, Mantin and Shamir showed the key itself could be recovered from enough frames. Within a few years, tools did it in minutes."
    mark: {wep.status: {text: "broken", tone: bad}}
  - caption: "WPA (2003) was a stopgap: it kept the RC4 hardware but added TKIP, with per-packet keys and a real integrity check."
    mark: {wpa.cipher: {text: "RC4 + TKIP", tone: warn}, wpa.key: {text: per-packet keys, tone: ok}, wpa.status: {text: stopgap, tone: warn}}
  - caption: "WPA2 (2004) replaced the cipher with CCMP, built on AES: confidentiality and a strong integrity check. The 4-way handshake gives each client a fresh key per session."
    mark: {wpa2.cipher: {text: "CCMP (AES)", tone: ok}, wpa2.key: {text: fresh per session, tone: ok}, wpa2.status: {text: has held up, tone: ok}}
  - caption: "In the end WEP was removed from the current standard. Its lesson carried forward: a shared static key and a carelessly used cipher can't protect a medium everyone hears."
    mark: {wep.status: {text: removed from 802.11, tone: muted}}
```

## WPA2: keys from a password

WPA (2003) was a stopgap that kept the RC4 hardware but wrapped it in TKIP (Temporal Key Integrity
Protocol), with per-packet keys and a real integrity check. WPA2 (2004) replaced the cipher
entirely with **CCMP**, built on the AES block cipher, which gives both confidentiality and a strong
integrity check so a frame cannot be altered unnoticed. CCMP has held up; the interesting part of
WPA2 is not the cipher but how everyone gets a key.

In WPA2-**Personal**, everyone knows one passphrase. That passphrase is *not* used directly.
Instead, the passphrase and the network's SSID are run through PBKDF2 (a deliberately slow function,
4096 iterations of HMAC-SHA1 in 802.11) to produce a 256-bit **Pairwise Master Key**. The PMK is the
same for everyone who knows the passphrase, so by itself it would give every client the same
keystream — the WEP mistake again. The **4-way handshake** fixes that: it uses the shared PMK to
derive a *fresh, unique* key for each client's session, without ever sending the PMK or the
passphrase over the air.

```show
title: The WPA2 4-way handshake derives per-session keys
text: Step through how a shared PMK becomes a unique PTK for this client, and a shared GTK for broadcast.
simplifies: "One real join on the pinned image, read from the laptop's wpa_supplicant debug log. Nonces are cut to their first 6 bytes; the MICs, the RSN element and the key-derivation function are left out. Both sides already hold the PMK from the passphrase."
scene:
  type: ladder
  from: "throwaway run of wifi-personal-wpa2: wpa_supplicant 2.10 -dd on laptop1 (hwsim)"
  parties: [{sta: "laptop (supplicant)"}, {ap: "ap1 (authenticator)"}]
start:
  mark: {sta: {text: has PMK, tone: info}, ap: {text: has PMK, tone: info}}
tables:
  "keys each side holds":
    columns: [side, PMK, ANonce, SNonce, PTK, GTK]
    rows:
      - [laptop, "yes", "—", "own", "—", "—"]
      - [ap1, "yes", "own", "—", "—", "—"]
simulate:
  - caption: ap1 sends message 1 with ANonce, a fresh random number. The laptop now has both nonces, both MAC addresses and the PMK, so it computes the PTK.
    send:
      - {from: ap, to: sta, label: "1/4: ap1's random number (ANonce)", pdu: {proto: EAPOL-Key 1 of 4, Key Info: "0x008a Pairwise, Ack", ANonce: "66 15 81 10 a0 e0 …", MIC: "none"}, tag: [ANonce]}
    tables: {"keys each side holds": {set: [[laptop, "yes", "got", "own", "derived", "—"]]}}
  - caption: "Message 2: the laptop returns SNonce with a MIC computed under the new PTK. ap1 now has both nonces too, derives the same PTK, and the matching MIC proves the laptop knew the PMK."
    send:
      - {from: sta, to: ap, label: "2/4: laptop's number + proof (MIC)", pdu: {proto: EAPOL-Key 2 of 4, Key Info: "0x010a Pairwise, MIC", SNonce: "25 1e 89 93 a5 b7 …", MIC: HMAC-SHA1}, tag: [SNonce, MIC], new: [SNonce, MIC]}
    tables: {"keys each side holds": {set: [[ap1, "yes", "own", "got", "derived", "own"]]}}
  - caption: "Message 3: ap1 sends the GTK (encrypted under the PTK) and tells the laptop to install the keys. Its MIC proves ap1 also knew the PMK."
    send:
      - {from: ap, to: sta, label: "3/4: install + group key (GTK)", pdu: {proto: EAPOL-Key 3 of 4, Key Info: "0x13ca Install, Ack, MIC, Secure, Encr", Key Data: "GTK, encrypted (48 bytes)"}, tag: [Key Data]}
    tables: {"keys each side holds": {set: [[laptop, "yes", "got", "own", "installed", "got"]]}}
  - caption: "Message 4 confirms, and both sides switch on encryption. The laptop's log ends with Key negotiation completed [PTK=CCMP GTK=CCMP]."
    send:
      - {from: sta, to: ap, label: "4/4: keys installed (ack)", pdu: {proto: EAPOL-Key 4 of 4, Key Info: "0x030a MIC, Secure"}}
    mark: {sta: {text: "encrypting (CCMP)", tone: ok}}
```

Two nonces (one random number from each side) mean the PTK is different every time, even with the
same passphrase. The MIC (message integrity code) in messages 2 and 3 is each side proving it could
compute the PTK, which means it knew the PMK, which means it knew the passphrase — without either
ever revealing it. The GTK is shared because a broadcast goes to everyone at once.

```quiz
question: "Why does the 4-way handshake use a nonce from each side rather than just one?"
choices:
  - text: "So the PTK is unique to this session: neither side alone can force a key that was used before"
    correct: true
    why: "Each nonce is fresh and random; mixing both means replaying one side's value cannot reproduce an old PTK or its keystream."
  - text: "To send the passphrase safely"
    why: "The passphrase is never sent; the handshake proves knowledge of the PMK derived from it, using the nonces and a MIC."
  - text: "Because AES requires two keys"
    why: "AES uses one key here; the two nonces are about freshness of the derived PTK, not a cipher requirement."
```

## KRACK: reusing a key that should be used once

In 2017 Mathy Vanhoef and Frank Piessens published **KRACK** (Key Reinstallation Attacks). The
4-way handshake's message 3 can be lost and resent, and the standard said to reinstall the key when
it arrives. An attacker on the path could *replay* message 3, forcing the client to reinstall the
same PTK and, crucially, reset the packet-number counter CCMP uses as a nonce. A reused CCMP nonce
means a reused keystream — the WEP mistake, reached a different way — which let the attacker decrypt
or replay frames. KRACK was a flaw in the protocol's state machine, not the cipher, so it hit almost
every device at once; it was fixed by patches that refuse to reinstall an already-installed key.
It is why you keep clients updated, and part of why WPA3 reworked the exchange.

```show
title: KRACK, and the patch that closed it
text: Step through why a repeated message 3 reused a key, and what the patched client does instead.
simplifies: "Only message 3 of the 4-way handshake is drawn; how someone on the path repeats it is left out. The counter is CCMP's packet number, used as its nonce."
scene:
  type: ladder
  from: "Vanhoef and Piessens, KRACK (ACM CCS 2017); IEEE 802.11-2020 §12"
  parties: [{sta: "laptop (client)"}, {ap: "ap1"}]
simulate:
  - caption: "Message 3 of the 4-way handshake arrives, and the laptop installs its PTK. CCMP's packet-number counter starts, and each frame gets a fresh nonce."
    send:
      - {from: ap, to: sta, label: "3/4: install the keys", pdu: {proto: EAPOL-Key 3 of 4, Key Info: "Install, Ack, MIC"}}
    mark: {sta: {text: "PTK installed, counting", tone: ok}}
  - caption: "Message 3 can be lost and resent, and the standard said to reinstall the key when it arrives. A repeated message 3 made an unpatched client reinstall the same PTK and reset its counter."
    send:
      - {from: ap, to: sta, label: "3/4 again (repeated)", color: "#c92a2a"}
    mark: {sta: {text: "unpatched: counter reset", tone: bad}}
  - caption: "A reset counter means a reused nonce, and a reused nonce means a reused keystream: the WEP mistake, reached another way. The flaw was in the protocol's state machine, not the cipher."
    mark: {ap: {text: "cipher unchanged (CCMP)", tone: info}}
  - caption: "The fix is a patch: a client refuses to reinstall a key that is already installed, so a repeated message 3 changes nothing and the counter keeps counting."
    send:
      - {from: ap, to: sta, label: "3/4 again (repeated)", color: "#c92a2a", drop: "key already installed"}
    mark: {sta: {text: "patched: no reinstall", tone: ok}}
  - caption: "In the end KRACK hit almost every device at once and was fixed by updates, which is why you keep clients updated. It is also part of why WPA3 reworked the exchange."
    mark: {sta: {text: "keep clients updated", tone: ok}, ap: null}
```

## The weakness that WPA2-Personal cannot patch

KRACK was fixable. The deeper problem with WPA2-Personal is in the design. Everything the 4-way
handshake sends — both nonces, both MAC addresses, and the MIC — is visible to any radio in range. A
recording of one handshake holds every input to the key derivation except the PMK. So a guess at the
passphrase can be checked offline: compute PMK = PBKDF2(passphrase, SSID), derive the PTK, compute
what the MIC *would* have been, and compare it to the recorded MIC. A match is the passphrase. The
network never sees the guesses, so lockouts and rate limits can't help; only the passphrase's length
and rarity can.

```show
title: Why a short passphrase falls, and the fix
text: One recorded handshake is enough to check guesses offline. A long passphrase, then SAE and PMF, take that away.
simplifies: "The real MIC is computed over the full EAPOL-Key frame; shown as one step. The PMKs are PBKDF2-HMAC-SHA1 over the SSID pyite-staff (4096 rounds), computed with python3 hashlib, cut to 8+8 hex digits."
scene:
  type: table
  from: "python3 hashlib PBKDF2 on the lab's SSID; fixes from IEEE Std 802.11-2020 (SAE, PMF)"
tables:
  "checking guesses against one recording":
    columns: [guess, "PMK = PBKDF2(guess, SSID)", "same as the network's?"]
    rows: []
  "the fix, in three layers":
    columns: [measure, what it removes]
    rows: []
simulate:
  - caption: A laptop joins, and any radio on the channel can record the four handshake frames. Nothing more is needed from the network.
  - caption: A guess that is wrong gives a different PMK, so its MIC won't match the recorded one.
    tables: {"checking guesses against one recording": {set: [["password1", "d0925df3…52d2fa3b", "no"]]}}
  - caption: "The lab's real passphrase, summer2024, is a common word with a year. Any list of common passwords holds it, and its PMK is the network's."
    tables: {"checking guesses against one recording": {set: [["summer2024", "e6f543ae…78c23256", "yes: guessed"]]}}
    mark: {"checking guesses against one recording": {summer2024: bad}}
  - caption: "The fix. A long passphrase is in no list; WPA3's SAE leaves nothing in a recording to check guesses against; PMF stops unsigned disconnects that force a new handshake."
    tables: {"the fix, in three layers": {set: [["long passphrase (20+ chars)", guessing from a list], ["WPA3-Personal (SAE)", offline guessing at all], ["protected frames (PMF)", forced rejoins]]}}
    mark: {"the fix, in three layers": {"long passphrase (20+ chars)": ok, "WPA3-Personal (SAE)": ok, "protected frames (PMF)": ok}}
```

This is why WPA2-Personal is only as strong as its passphrase. `wifi-personal-wpa2` shows a recorded
handshake in the lab, with the measured time a short passphrase lasted, and replaces it with a long
one; `wifi-personal-wpa3` moves to SAE with PMF.

```quiz
question: "An attacker captures a WPA2-Personal handshake but the passphrase is 20 random characters. What protects the network?"
choices:
  - text: "Only the passphrase's length and randomness: the offline guess space is too large to search"
    correct: true
    why: "The capture gives every input but the PMK; the defense is that PBKDF2 over a huge, unpredictable passphrase cannot be brute-forced in practice."
  - text: "The handshake is encrypted, so the capture is useless"
    why: "The nonces, MACs and MIC are in the clear; the attacker needs none of them hidden, only the passphrase, which they guess."
  - text: "The AP will lock the attacker out after the capture"
    why: "The attacker never contacts the AP again; the guessing is entirely offline, so there is nothing for the AP to lock out."
```

## WPA3-Personal: SAE removes the offline guess

WPA3-Personal (2018) keeps the familiar "everyone types one passphrase" but changes how that
passphrase becomes a PMK. Instead of PBKDF2 alone, it uses **SAE**, Simultaneous Authentication of
Equals, a password-authenticated key exchange based on the Dragonfly protocol (RFC 7664). The point
of SAE is that a captured exchange gives an attacker *nothing to test a guess against*. Each side
commits to a value derived from the password using a live, random secret, then confirms; the maths
(a discrete-log problem over an elliptic curve) means that verifying a password guess requires a
fresh exchange with the real access point. So guessing becomes *online*: one guess, one try against
the AP, which can rate-limit and log. The offline word-list attack that beats WPA2-Personal simply
does not apply.

```show
title: SAE commit and confirm
text: Step through how both sides agree a PMK that a listener cannot use to guess the password.
simplifies: The elliptic-curve maths is summarized as "a value derived from the password and a random secret". A full SAE exchange has anti-clogging and group negotiation not shown.
stage:
  nodes:
    sta: {at: [60, 130], kind: host, label: laptop}
    ap: {at: [460, 130], icon: "📡", label: ap1}
  links:
    - sta-ap
start:
  ports:
    sta:ap: {text: "knows passphrase", tone: info}
    ap:sta: {text: "knows passphrase", tone: info}
simulate:
  - caption: "Commit: each side sends a value built from the passphrase and its own fresh random secret. Neither value reveals the passphrase, and a listener cannot test a guess against them."
    send:
      - {from: sta, to: ap, label: "Commit", color: "#1c7ed6", pdu: {proto: "SAE Commit", Scalar: "from secret", Element: "from passphrase"}}
      - {from: ap, to: sta, label: "Commit", color: "#1c7ed6", at: 0.6, pdu: {proto: "SAE Commit", Scalar: "from secret", Element: "from passphrase"}}
  - caption: "Confirm: each side proves it derived the same shared secret, which is only possible if both knew the passphrase. A wrong passphrase fails here, and the attacker had to be live to try it."
    send:
      - {from: sta, to: ap, label: "Confirm", color: "#2b8a3e", pdu: {proto: "SAE Confirm", "proves": "same key"}}
      - {from: ap, to: sta, label: "Confirm", color: "#2b8a3e", at: 0.6, pdu: {proto: "SAE Confirm", "proves": "same key"}}
  - caption: Both now hold a shared PMK. The ordinary 4-way handshake still runs on top of it to derive the PTK and GTK, exactly as in WPA2.
    ports:
      sta:ap: {text: "PMK agreed", tone: ok}
      ap:sta: {text: "PMK agreed", tone: ok}
```

WPA3 also requires **Protected Management Frames** (PMF, standardized as 802.11w). PMF signs
management frames such as *deauthentication* and *disassociation*, so an attacker can no longer forge
a "disconnect" to knock a client off — the forged frame has no valid signature and is ignored. Under
WPA2, PMF was optional and rarely on, so the deauth attack worked against almost everyone; under
WPA3 it is mandatory. You will see both in `wifi-personal-wpa3`: SAE in the capture, and a forged
deauth that fails against a PMF client but still knocks off a WPA2 one.

```quiz
question: "Why can't the offline word-list attack from the WPA2 lab work against WPA3-Personal?"
choices:
  - text: "SAE's captured exchange gives no value an attacker can test a password guess against offline"
    correct: true
    why: "Verifying a guess needs a fresh, live exchange with the AP, so guessing is online and can be rate-limited; there is nothing to grind through offline."
  - text: "WPA3 uses a longer passphrase"
    why: "WPA3 allows the same passphrases; the difference is SAE's exchange, not passphrase length."
  - text: "WPA3 encrypts the handshake so it cannot be captured"
    why: "The SAE frames can be captured; the protection is mathematical — the capture cannot be used to test guesses offline."
```

## Dragonblood and transition mode

WPA3 is not magic. In 2019 Vanhoef and Ronen published **Dragonblood**, a set of attacks on early SAE
implementations: timing and cache side channels that leaked information about the password, and
downgrade attacks. The side channels were implementation bugs, fixed in later `hostapd` and
`wpa_supplicant` releases. The downgrade is structural and worth understanding.

To let old and new devices share one network, many access points run **transition mode**: one SSID
offering both WPA3-SAE and WPA2-PSK. A client that supports WPA3 is supposed to prefer it. But an
attacker can stand up a rogue access point with the same SSID offering *only* WPA2, and a
transition-mode client may join it with WPA2 — at which point the attacker has a capturable WPA2
handshake and is back to offline guessing. The network "supports WPA3", yet a password can still be
cracked. The defenses are to move off transition mode once clients are upgraded, or to use SAE-only
networks where you can. Whether this downgrade can be reproduced on the lab's simulated radios is
measured by the lab; where it can, `wifi-personal-wpa3` shows it, and where it cannot, it is explained
with the sources here.

```show
title: Dragonblood's two lessons, and their fixes
text: Step through the bugs that updates fixed, then the downgrade that only a setting removes.
simplifies: "The side channels and the downgrade are summarized to why they matter; how they were carried out is left out."
scene:
  type: table
  from: "Vanhoef and Ronen, Dragonblood (IEEE S&P 2020); this lesson"
tables:
  "Dragonblood":
    columns: [issue, kind, defense]
    rows: []
simulate:
  - caption: "In 2019 Vanhoef and Ronen showed that early SAE code leaked information about the password through timing and cache side channels."
    tables: {"Dragonblood": {set: [["SAE side channels", "implementation bug", "not yet fixed"]]}}
    mark: {"Dragonblood": {"SAE side channels": bad}}
  - caption: "Those were bugs in the implementations, and later hostapd and wpa_supplicant releases fixed them. The defense is to stay updated."
    tables: {"Dragonblood": {set: [["SAE side channels", "implementation bug", "updated hostapd, wpa_supplicant"]]}}
    mark: {"Dragonblood": {"SAE side channels": ok}}
  - caption: "Transition mode lets old and new devices share one network: one SSID offers both WPA3-SAE and WPA2-PSK. A WPA3 client is supposed to prefer SAE."
    tables: {"Dragonblood": {set: [["transition mode", "design: SAE + WPA2-PSK", "WPA2 still on offer"]]}}
    mark: {"Dragonblood": {"transition mode": warn}}
  - caption: "The weakness is structural: a look-alike access point offering only WPA2 can lead a transition-mode client down to WPA2, and WPA2's offline guessing is back."
    tables: {"Dragonblood": {set: [["transition mode", "design: SAE + WPA2-PSK", "leaves WPA2 to fall back to"]]}}
    mark: {"Dragonblood": {"transition mode": bad}}
  - caption: "In the end the fix is a setting, not a patch: move off transition mode once the clients are upgraded, or use SAE-only networks where you can."
    tables: {"Dragonblood": {set: [["SAE-only network", "setting", "no WPA2 to fall back to"]]}}
    mark: {"Dragonblood": {"SAE-only network": ok}}
```

## Open networks, made less open

A café's "open" network has no passphrase, so under WPA2 every frame is in the clear to everyone.
**Enhanced Open**, the Wi-Fi Alliance's name for **OWE** (Opportunistic Wireless Encryption, RFC
8110), fixes the obvious half of that: it runs an unauthenticated Diffie-Hellman key exchange when a
client joins, so each client gets its own encryption even though there is no password. It stops the
passive eavesdropper on the next table from reading your traffic. What it does *not* do is prove the
access point is genuine — there is no password or certificate to check — so an evil twin can still
lure clients. Enhanced Open is strictly better than a plain open network and is the right choice for
a guest SSID; it is not a substitute for a password or a login. You will try it in
`wifi-personal-guest`, if the lab image's `hostapd` was built with OWE support.

```show
title: An open network, and Enhanced Open
text: Step through what OWE adds to a café's open network, and what it still can't prove.
simplifies: "The unauthenticated Diffie-Hellman exchange is one line; how it is carried in the association frames is left out."
scene:
  type: table
  from: "RFC 8110 (OWE); this lesson"
tables:
  "open, and Enhanced Open":
    columns: [question, open network, Enhanced Open (OWE)]
    rows: []
simulate:
  - caption: "Neither has a passphrase: anyone can join, as on any café network."
    tables: {"open, and Enhanced Open": {set: [[passphrase, none, none]]}}
  - caption: "On an open network every frame is in the clear. OWE runs an unauthenticated Diffie-Hellman exchange as a client joins, so each client gets its own encryption."
    tables: {"open, and Enhanced Open": {set: [[encryption, "none: all in the clear", "own key per client"]]}}
    mark: {"open, and Enhanced Open": {encryption: {open network: bad, "Enhanced Open (OWE)": ok}}}
  - caption: "So the passive eavesdropper at the next table can read your traffic on the open network, and can't with OWE."
    tables: {"open, and Enhanced Open": {set: [[next-table listener, "reads your traffic", "can't read it"]]}}
    mark: {"open, and Enhanced Open": {next-table listener: {open network: bad, "Enhanced Open (OWE)": ok}}}
  - caption: "Neither proves the access point is genuine: there is no password or certificate to check, so an evil twin can still lure clients."
    tables: {"open, and Enhanced Open": {set: [[AP proven genuine, "no", "no: evil twin still works"]]}}
    mark: {"open, and Enhanced Open": {AP proven genuine: warn}}
  - caption: "In the end Enhanced Open is strictly better than a plain open network and the right choice for a guest SSID, but not a substitute for a password or a login."
```

## Enterprise Wi-Fi: a login, not a shared secret

Personal mode's weakness is the shared passphrase: everyone has it, so no one is individually
identified and changing it means changing it everywhere. **Enterprise** mode (WPA2-Enterprise and
WPA3-Enterprise) replaces the passphrase with **802.1X**, the same port-based access control you met
on the wire in `security-access-control-dot1x`, now carried over the air. The access point stops
being the thing that checks identity; it becomes an *authenticator* that relays an **EAP**
conversation between the client (the *supplicant*) and a RADIUS server (the *authentication server*).
Each user logs in with their own credentials, and the PMK is delivered per session from the server.

The crucial, often-missed point is direction. In a method like PEAP-MSCHAPv2, the *client* must
check the *server's* certificate and name before it sends its credentials. If it does not, an evil
twin with the same SSID can run its own EAP server, collect the client's inner exchange (identity and
a crackable MSCHAPv2 response), and the user never knows. The fix is to configure the client with the
CA that should have signed the server's certificate and the name it must match (`ca_cert` and
`domain_suffix_match` in `wpa_supplicant`). **EAP-TLS** avoids the problem differently: the client
authenticates with its own certificate, so there is no password to steal at all, and a lost device's
certificate can be revoked.

```show
title: An evil twin, and the certificate check that stops it
text: Step through why a client that does not check the server certificate hands its login to an attacker.
simplifies: The EAP and TLS exchanges are summarized to the decision that matters. hwsim has no signal strength, so the twin succeeds by being chosen, not by being louder.
stage:
  nodes:
    sta: {at: [60, 130], kind: host, label: laptop}
    twin: {at: [420, 50], icon: "📡", label: "attacker twin"}
    real: {at: [420, 210], icon: "📡", label: "real ap1 → RADIUS"}
  links:
    - sta-twin
    - sta-real
simulate:
  - caption: The twin advertises the real SSID and runs its own EAP server. The laptop begins PEAP and the twin offers a certificate the laptop did not ask to verify.
    send:
      - {from: twin, to: sta, label: "EAP: server certificate", color: "#e8590c", pdu: {proto: "EAP-PEAP", Certificate: "attacker's", "checked?": "no"}}
  - caption: "A client that does not check the certificate continues and sends its inner MSCHAPv2 exchange. The twin logs the identity and the response — enough to crack the password offline."
    send:
      - {from: sta, to: twin, label: "identity + MSCHAPv2", color: "#c92a2a", pdu: {proto: "EAP-MSCHAPv2", Identity: alice, "NT-Response": captured}}
  - caption: "A client configured with ca_cert and domain_suffix_match checks the certificate first. The twin's certificate is not signed by the expected CA, so the laptop stops before phase 2 and no credentials leak."
    send:
      - {from: twin, to: sta, label: "EAP: server certificate", color: "#e8590c", drop: "cert not trusted", pdu: {proto: "EAP-PEAP", Certificate: "attacker's", "checked?": "yes"}}
```

WPA3-Enterprise also defines an optional 192-bit security mode for high-security networks, aligning
cipher and key sizes; the exact suite is left to the standard and not needed for the labs. You will
build enterprise Wi-Fi in the `wifi-enterprise` series: PEAP first, then the evil twin, then EAP-TLS.

```quiz
question: "In enterprise PEAP, what must the client check, and why does it matter most?"
choices:
  - text: "The server's certificate and name, because otherwise an evil twin collects the client's login"
    correct: true
    why: "The client sends credentials inside the tunnel to whatever server it trusts; without checking the certificate it will trust an attacker's server."
  - text: "The signal strength of the access point"
    why: "Signal strength says nothing about identity; an attacker can be as strong as the real AP (and on these labs, exactly as strong)."
  - text: "That the SSID matches"
    why: "The SSID is trivially copied by the twin; it is exactly what the attack relies on, so matching it proves nothing."
```

## Dates and guidance

A few facts to anchor the timeline. The Wi-Fi Alliance introduced WPA3 in 2018 and made it mandatory
for newly Wi-Fi CERTIFIED devices in 2020; PMF is required wherever WPA3 is used, and the 6 GHz band
requires WPA3 outright. For written guidance, NIST Special Publication 800-153, *Guidelines for
Securing Wireless Local Area Networks (WLANs)* (February 2012), still frames the operational advice
(separate guest networks, monitor for rogue APs, use enterprise authentication where you can), though
it predates WPA3. NIST SP 800-97, the older detailed guide to 802.11i, was **withdrawn on
2025-12-31** as out of date, so it is named here only so you know not to cite it for current practice.

```show
title: The dates to anchor, and which guide to cite
text: Step through the timeline in order, from the NIST WLAN guide to the withdrawal of the older one.
simplifies: "Four dates from this section; the Wi-Fi Alliance and NIST pages give the details."
scene:
  type: table
  from: "Wi-Fi Alliance: security; NIST SP 800-153 (February 2012); NIST SP 800-97 (withdrawn)"
tables:
  "timeline":
    columns: [when, what, for you]
    rows: []
simulate:
  - caption: "February 2012: NIST SP 800-153, Guidelines for Securing WLANs. Its operational advice still holds: separate guest networks, watch for rogue APs, enterprise login where you can. It predates WPA3."
    tables: {"timeline": {set: [["Feb 2012", "NIST SP 800-153", "advice holds; predates WPA3"]]}}
    mark: {"timeline": {"Feb 2012": ok}}
  - caption: "2018: the Wi-Fi Alliance introduces WPA3. PMF is required wherever WPA3 is used."
    tables: {"timeline": {set: [["2018", "WPA3 introduced", "PMF required with it"]]}}
  - caption: "2020: WPA3 becomes mandatory for newly Wi-Fi CERTIFIED devices. The 6 GHz band requires WPA3 outright."
    tables: {"timeline": {set: [["2020", "WPA3 mandatory, new devices", "6 GHz requires WPA3"]]}}
    mark: {"timeline": {"2020": ok}}
  - caption: "In the end, NIST SP 800-97, the older detailed guide to 802.11i, was withdrawn on 2025-12-31 as out of date: don't cite it for current practice."
    tables: {"timeline": {set: [["2025-12-31", "NIST SP 800-97 withdrawn", "don't cite it"]]}}
    mark: {"timeline": {"2025-12-31": muted}}
```

## Check your understanding

1. Both WEP and KRACK ended in "a keystream was reused". Where did the reuse come from in each?

   <details class="deeper"><summary>Answer</summary>

   WEP reused keystreams because its 24-bit IV was too small and the base key was static, so the same
   IV (hence keystream) recurred within hours. KRACK caused reuse by replaying 4-way-handshake message
   3, forcing a client to reinstall the PTK and reset CCMP's packet-number nonce, so a nonce — and
   thus a keystream — repeated. Same end, different cause: a design limit versus a state-machine flaw.

   </details>

2. Why is capturing one WPA2-Personal handshake enough to attack it, while capturing one SAE exchange
   is not?

   <details class="deeper"><summary>Answer</summary>

   The WPA2 handshake exposes every input to the key derivation except the PMK, so an attacker can
   test passphrase guesses offline against the captured MIC. SAE's exchange exposes no value that lets
   a guess be tested without a fresh, live exchange with the AP, so guessing is online and
   rate-limited.

   </details>

3. A network advertises "WPA3" but old laptops still connect. What might be true, and what is the
   risk?

   <details class="deeper"><summary>Answer</summary>

   It is probably in transition mode, offering both WPA3-SAE and WPA2-PSK under one SSID. A rogue AP
   offering only WPA2 with the same SSID can lure a transition-mode client down to WPA2, capture its
   handshake and guess offline. Moving to SAE-only once clients support it removes the downgrade.

   </details>

4. A guest network uses Enhanced Open. A user worries it is "just an open network". What is better,
   and what is still missing?

   <details class="deeper"><summary>Answer</summary>

   Better: each client gets its own encryption from an unauthenticated key exchange (OWE), so the
   passive eavesdropper on the next table cannot read the traffic. Missing: there is no proof the AP
   is genuine, so an evil twin can still lure clients. It beats a plain open network but does not
   authenticate anyone.

   </details>

5. In enterprise PEAP, the access point never learns the user's password. Who checks it, and what is
   the client's one critical job?

   <details class="deeper"><summary>Answer</summary>

   The RADIUS authentication server checks the credentials; the AP only relays the EAP conversation.
   The client's critical job is to verify the server's certificate and name before sending its inner
   credentials, so an evil twin's EAP server cannot collect them.

   </details>

## Where you'll see this

- `wifi-personal-wpa2`: capture the 4-way handshake and run the offline word-list attack.
- `wifi-personal-wpa3`: SAE in the capture, PMF, and a forged deauth that fails against a PMF client.
- `wifi-personal-guest`: Enhanced Open (OWE) and client isolation on a guest SSID.
- `wifi-enterprise-peap`: 802.1X over the air with PEAP-MSCHAPv2 and per-user VLANs.
- `wifi-enterprise-evil-twin`: the certificate-check attack shown above.
- `wifi-enterprise-eap-tls`: client certificates, with nothing to steal, and revocation.

## Reference

- [IEEE 802.11-2020](https://ieeexplore.ieee.org/document/9363693): §12 (security: CCMP, the 4-way handshake and the PMK/PTK/GTK hierarchy, SAE, management frame protection); Annex J (PBKDF2 for the PSK, 4096 iterations). WEP appears here only as deprecated.
- [IEEE 802.1X-2020](https://ieeexplore.ieee.org/document/9018454): port-based network access control, the supplicant/authenticator/authentication-server roles used by enterprise Wi-Fi
- [RFC 7664](https://www.rfc-editor.org/rfc/rfc7664): Dragonfly, the key exchange SAE is built on
- [RFC 8110](https://www.rfc-editor.org/rfc/rfc8110): Opportunistic Wireless Encryption (OWE), the basis of Enhanced Open
- [KRACK Attacks](https://www.krackattacks.com/): Vanhoef and Piessens, "Key Reinstallation Attacks: Forcing Nonce Reuse in WPA2" (ACM CCS 2017)
- [Dragonblood](https://wpa3.mathyvanhoef.com/): Vanhoef and Ronen, "Dragonblood: Analyzing the Dragonfly Handshake of WPA3 and EAP-pwd" (IEEE S&P 2020): the side channels and transition-mode downgrade
- [Fluhrer, Mantin and Shamir (2001)](https://link.springer.com/chapter/10.1007/3-540-45537-X_1): "Weaknesses in the Key Scheduling Algorithm of RC4", the attack that broke WEP
- [Wi-Fi Alliance: security](https://www.wi-fi.org/discover-wi-fi/security): WPA3 introduced 2018, mandatory for certified devices from 2020, PMF required, 6 GHz requires WPA3
- [NIST SP 800-153](https://csrc.nist.gov/pubs/sp/800/153/final): Guidelines for Securing Wireless Local Area Networks (WLANs), February 2012
- [NIST SP 800-97 (withdrawn)](https://csrc.nist.gov/pubs/sp/800/97/final): withdrawn 2025-12-31; named here only to note it is no longer current guidance
- hostapd and wpa_supplicant documentation ([w1.fi](https://w1.fi/)): `ca_cert`, `domain_suffix_match`, SAE and PMF (`ieee80211w`) configuration referenced by the labs
