# From WEP to WPA3

## Introduction

**What this lesson is about.** The primer (`wifi-primer`) left you with an uncomfortable fact: on Wi-Fi, every frame is heard by
everyone on the channel, and the management frames that set up a connection are sent in the clear.
So wireless security has two jobs that a cable did for free. It must make the traffic unreadable to
the people who can hear it (confidentiality), and it must let a client and an access point prove to
each other who they are, without a wire that only they share (authentication). This lesson follows
twenty-five years of trying to do both: the broken first attempt, the one that worked but had a
sharp edge, and the one that finally closed it.

You will meet most of these mechanisms again in a lab, so read for the *why*: what each generation fixed,
and the weakness that forced the next.

**Where it came from.** This lesson *is* that history, told in order. Wired Equivalent Privacy (WEP)
shipped with the first 802.11 products in 1997 and fell within a few years; Wi-Fi Protected Access
(WPA) and WPA2 replaced it; WPA3 closed the weakness WPA2-Personal couldn't patch. The first section,
"Why the medium forces the design", sets out the two jobs every generation tried to do, and each
section after it tells one generation's origin next to its mechanism.

**Where it's used today.** WPA3 is now mandatory for Wi-Fi CERTIFIED devices, and Protected Management
Frames (PMF) are required for all new certified devices
([Wi-Fi Alliance: security](https://www.wi-fi.org/discover-wi-fi/security)).

**Where this lesson fits.** This is the second lesson of the Wireless security module, after the
primer `wifi-primer`. The labs that follow turn its sections into practice: `wifi-personal-wpa2` and
`wifi-personal-wpa3` for the personal modes, `wifi-personal-guest` for open networks,
`wifi-enterprise-peap`, `wifi-enterprise-evil-twin` and `wifi-enterprise-eap-tls` for enterprise
logins, and `wifi-rogue` for watching the air.

## Before you start

- The primer: stations, access points, the network name (SSID) and the access point's address (BSSID), how a
  client discovers and joins a network, and monitor mode.
- Encryption in general terms: a key turns readable data into unreadable data and back, and a certificate ties
  a name to a key.
- Helpful, not required: port-based access control with 802.1X on a wired switch, and RADIUS. The enterprise
  section explains the parts it needs.

## Concepts for this lab

- **WEP (Wired Equivalent Privacy).** The first 802.11 encryption, now broken, and deprecated in the standard.
- **WPA / WPA2 / WPA3 (Wi-Fi Protected Access).** The three generations that replaced it.
- **PSK (Pre-Shared Key).** The "personal" mode: one passphrase everyone types, versus "enterprise", where each user has their own login.
- **PMK (Pairwise Master Key).** The root secret a session's keys are derived from.
- **PTK (Pairwise Transient Key).** The per-session key that encrypts one client's unicast traffic.
- **GTK (Group Temporal Key).** The shared key that encrypts broadcast and multicast to every client.
- **4-way handshake.** The four messages that turn a shared PMK into fresh PTK and GTK.
- **CCMP (Counter Mode with CBC-MAC Protocol).** WPA2's encryption, built on the Advanced Encryption Standard (AES) block cipher; it provides confidentiality and integrity.
- **SAE (Simultaneous Authentication of Equals).** WPA3-Personal's password exchange, which removes offline guessing.
- **MIC (message integrity code).** A check value computed with a secret key, which shows that a message is genuine and unaltered.
- **PMF (Protected Management Frames).** Protection of management frames so a disconnect cannot be forged.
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

The goals set for WEP were modest. The standard asked it to stop casual eavesdropping, keep strangers off the network
and catch altered messages ([Borisov, Goldberg and Wagner 2001, §2](https://people.eecs.berkeley.edu/~daw/papers/wep-mob01.pdf)).
And the standard left out how to hand out or change keys. That
gap mattered as much as the cipher: if changing the key means visiting every device, nobody changes it.

WEP, shipped with the first 802.11 products in 1997, used the RC4 stream cipher with a static key
that everyone shared and that rarely changed. A stream cipher turns a key into a long pseudo-random
*keystream* and exclusive-ORs it with the data; its one rule is that you must never reuse a
keystream.

WEP broke that rule. It mixed the static key with a 24-bit *initialization vector* (IV)
sent in the clear, and 24 bits is small: on a busy network the same IV comes round within hours, so
two frames share a keystream and combining them cancels it, leaving the two plaintexts tangled
together and recoverable.

Worse, in 2001 Fluhrer, Mantin and Shamir showed the key itself could be recovered from enough frames,
because of how RC4 used those IVs. Within a few years, tools cracked WEP keys in minutes or hours (the fold below has NIST's figures). By 2007 a 104-bit
key fell to under 40,000 frames, which an attacker can provoke in under a minute
([Tews, Weinmann and Pyshkin 2007](https://eprint.iacr.org/2007/120)).

How small is 24 bits in practice? The 2001 analysis by Borisov, Goldberg and Wagner worked it out: a busy
access point uses up every IV in less than half a day, and one that picks IVs at random can expect a repeat
after about 5000 packets, a few minutes of traffic. The standard didn't even require a new IV for each
packet, and some cards started again from zero whenever they were restarted
([Borisov, Goldberg and Wagner 2001, §3](https://people.eecs.berkeley.edu/~daw/papers/wep-mob01.pdf)). So the reuse was not bad luck; the design guaranteed it.

<details class="deeper"><summary>Going deeper: the 2001 papers, and the checksum that didn't protect</summary>

Two papers in one year took WEP apart from two sides.

Borisov, Goldberg and Wagner also looked at how WEP caught altered messages. It used CRC-32, a checksum meant
to find transmission errors. It takes no key, and it is *linear*: change the message in a chosen way and you can work
out how the checksum changes, even through the encryption. A frame could be altered without anyone noticing.
Its replacement in the next generation, a check named Michael, depends on secret keys, and that is what a message integrity code (MIC) is.

Scott Fluhrer of Cisco, with Itsik Mantin and Adi Shamir of the Weizmann Institute, looked at the cipher. RC4
was designed by Ron Rivest in 1987 and was a trade secret until it leaked in 1994. WEP built each packet's key
by joining the secret key to the public IV, and that is what gave the secret away. A longer key hardly
helps: the work grows only in step with the key's length ([Fluhrer, Mantin and Shamir 2001](https://www.cs.cornell.edu/people/egs/615/rc4_ksaproc.pdf)).

</details>

The lesson that carried forward: a shared static key, and a cipher used carelessly, cannot protect a
medium everyone can hear. For you, WEP survives only as a warning; the fold below has its status in the standard.

<details class="deeper"><summary>Going deeper: the short key, the status, and how fast it fell</summary>

WEP's key was 40 bits long
because of US government restrictions on exporting cryptography, in force when the standard was drafted
([Borisov, Goldberg and Wagner 2001, §2](https://people.eecs.berkeley.edu/~daw/papers/wep-mob01.pdf)).

WEP has been *deprecated* in the standard since 802.11i in 2004, CWNP notes. According to its review of a draft of the 2020 edition, the
draft newly labeled it *obsolete*; the task group discussed deleting it and kept it, because
implementations were still in use ([CWNP](https://www.cwnp.com/watch-out-s-now-obsolete.-ieee-802.11-use-terms-obsolete-deprecated)). That comes from a draft, not the published text.

How fast did it fall in practice? NIST says attackers with common tools can sometimes
decipher captured data from a few minutes of recorded traffic; a footnote in the same document says a few hours
([NIST SP 800-97](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-97.pdf)).

</details>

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
  - caption: "In 2001 Fluhrer, Mantin and Shamir showed the key itself could be recovered from enough frames. Within a few years, tools did it in minutes or hours."
    mark: {wep.status: {text: "broken", tone: bad}}
  - caption: "WPA (2003) was a stopgap: it kept the RC4 hardware but added TKIP, with per-packet keys and a real integrity check."
    mark: {wpa.cipher: {text: "RC4 + TKIP", tone: warn}, wpa.key: {text: per-packet keys, tone: ok}, wpa.status: {text: stopgap, tone: warn}}
  - caption: "WPA2 (2004) replaced the cipher with CCMP, built on AES: confidentiality and a strong integrity check. The 4-way handshake gives each client a fresh key per session."
    mark: {wpa2.cipher: {text: "CCMP (AES)", tone: ok}, wpa2.key: {text: fresh per session, tone: ok}, wpa2.status: {text: has held up, tone: ok}}
  - caption: "In the end WEP is deprecated, not removed: a review of a draft of the 2020 standard found it newly marked obsolete. Its lesson carried forward: a shared static key and a carelessly used cipher can't protect a medium everyone hears."
    mark: {wep.status: {text: "deprecated, not removed", tone: muted}}
```

## WPA2: keys from a password

WPA (2003) was a stopgap that kept the RC4 hardware but wrapped it in TKIP (Temporal Key Integrity
Protocol), with per-packet keys and a real integrity check. WPA2 (2004) replaced the cipher
entirely with **CCMP**, built on the AES block cipher, which gives both confidentiality and a strong
integrity check so a frame cannot be altered unnoticed. CCMP has held up; the interesting part of
WPA2 is not the cipher but how everyone gets a key.

Why a stopgap at all? Because the hardware was already sold. TKIP was made so that devices already in use could
be repaired by a software update, while CCMP needs computing power that older equipment couldn't be assumed to
have, so moving to it usually meant replacing something ([NIST SP 800-97 §4.3, historical](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-97.pdf)).

<details class="deeper"><summary>Going deeper: living within old hardware</summary>

TKIP kept RC4 but mixed a new key for every frame, added a counter so that old frames couldn't be replayed, and
added a real integrity check named Michael. Michael had to run on slow, existing processors, and it is much weaker
than such a check normally should be. So TKIP came with a safety net: a device that sees two failed checks
within 60 seconds stops receiving for 60 seconds, which leaves an attacker very few tries
([NIST SP 800-97 §4.3.1, historical](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-97.pdf)).

The net has a price of its own. A defense that stops reception on suspicion could in principle be set off on purpose. That is
the kind of trade a stopgap makes.

The industry didn't wait for the standard. The Wi-Fi Alliance began certifying products as WPA from a draft of the
security amendment, 802.11i, and used the name WPA2 for the version that was finally ratified
([Vanhoef and Piessens 2017, §2.1](https://papers.mathyvanhoef.com/ccs2017.pdf)).

</details>

In WPA2-**Personal**, everyone knows one passphrase. That passphrase is *not* used directly.
Instead, the passphrase and the network's SSID are run through PBKDF2 (a deliberately slow function,
4096 iterations of HMAC-SHA1 in 802.11) to produce a 256-bit **Pairwise Master Key**. The PMK is the
same for everyone who knows the passphrase, so by itself it would give every client the same
keystream — the WEP mistake again.

The **4-way handshake** fixes that. It uses the shared PMK to derive a *fresh, unique* key for each client's
session, without ever sending the PMK or the passphrase over the air. Its four messages travel in EAPOL-Key
frames (EAPOL is Extensible Authentication Protocol over LAN).

Why be slow on purpose, and why mix in the name? Slowness hardly matters to you, who compute the PMK once. It
matters to someone testing millions of guesses, who pays it every time. The SSID serves as a **salt**: a value
that makes the same password give different keys in different places, so one table of precomputed answers
can't serve every network ([RFC 8018 §4](https://www.rfc-editor.org/rfc/rfc8018.html#section-4)). The limit is that the attacker's cost rises only by the
same factor as yours, and a common word is still found early in the list.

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

A *nonce* is a number used only once. Two of them (one random number from each side) mean the PTK is different
every time, even with the same passphrase. The MIC in messages 2 and 3 is each side proving it could
compute the PTK, which means it knew the PMK, which means it knew the passphrase — without either
ever revealing it. The GTK is shared because a broadcast goes to everyone at once.

Each remaining input earns its place too. Mixing in both MAC addresses ties the key to this pair of devices,
which protects against another device taking over the session
([NIST SP 800-97 §4.2.1, historical](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-97.pdf)). The handshake also repeats, now protected by a MIC, the list of
ciphers that the beacon announced without any protection. If someone forged the beacon to make the network
look weaker, the two lists differ and the client gives up
([Vanhoef and Ronen 2020, §2.4](https://papers.mathyvanhoef.com/dragonblood.pdf)). Keep that check in mind: WPA3's transition mode depends on it, and it comes a
little too late.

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
same PTK and reset the packet-number counter CCMP uses as a nonce. A reused CCMP nonce
means a reused keystream — the WEP mistake, reached a different way — which let the attacker decrypt
or replay frames.

KRACK was a flaw in the protocol's state machine (the rules for what to do on each message), not the cipher, so
it hit almost every device at once. It was fixed by patches that refuse to reinstall an already-installed key.
It is why you keep clients updated.

It was not a reason to need WPA3: the authors say the patch works with
unpatched partners, so WPA2 could be repaired where it stood ([krackattacks.com](https://www.krackattacks.com/)), and WPA3 still runs the same
4-way handshake.

How did it hide for so long? The handshake came with the 802.11i amendment, and
researchers had since *proved* it secure. The proofs were not wrong. They showed that the key stays secret and that both
sides are who they claim to be, and KRACK breaks neither. What they left out was the moment a device *installs*
the key, so nobody had asked what happens if it installs it twice
([Vanhoef and Piessens 2017, §1](https://papers.mathyvanhoef.com/ccs2017.pdf)). Resending message 3 is sensible in itself, since frames get lost on
the air. The lesson carries well beyond Wi-Fi: a proof covers what it models, and nothing else.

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
  - caption: "In the end KRACK hit almost every device at once and was fixed by updates, which is why you keep clients updated. WPA2 could be repaired where it stood, and WPA3 still runs the same 4-way handshake."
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
Equals, a password-authenticated key exchange based on the Dragonfly protocol (Request for Comments (RFC) 7664).
The point of SAE is that a captured exchange gives an attacker *nothing to test a guess against*.

Each side commits to a value derived from the password using a live, random secret, then confirms. The math
(a discrete-log problem over an elliptic curve) means that verifying a password guess requires a
fresh exchange with the real access point. So guessing becomes *online*: one guess, one try against
the AP, which can rate-limit and log. The offline word-list attack that beats WPA2-Personal simply
does not apply.

The name comes from *mesh* networks, where devices link to each other with no access point in charge, and which used
SAE first. Either side may start, and both may start at once
([Vanhoef and Ronen 2020, §2](https://papers.mathyvanhoef.com/dragonblood.pdf)). The Wi-Fi Alliance picked it for WPA3 to give stronger protection even
when people choose passwords that fall short of the usual advice
([Wi-Fi Alliance, 2018](https://www.wi-fi.org/news-events/newsroom/wi-fi-alliance-introduces-wi-fi-certified-wpa3-security)).

Dan Harkins designed Dragonfly in 2008, and SAE entered 802.11 in 2011 with the
amendment for mesh networks ([Vanhoef and Ronen 2020, §2](https://papers.mathyvanhoef.com/dragonblood.pdf)).

What does it cost? Heavier computing in every SAE exchange, for the access point as well as the client. And a weak
password is still weak: someone may keep trying live, so RFC 7664 asks implementations to refuse further attempts
for a while after too many failures, and asks users to draw passwords from a large pool. It names no
particular limit ([RFC 7664 §4](https://www.rfc-editor.org/rfc/rfc7664.html#section-4)).

```show
title: SAE commit and confirm
text: Step through how both sides agree a PMK that a listener cannot use to guess the password.
simplifies: The elliptic-curve math is summarized as "a value derived from the password and a random secret". A full SAE exchange has anti-clogging and group negotiation not shown.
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

WPA3 also requires **Protected Management Frames** (PMF, standardized as 802.11w). PMF protects
management frames such as *deauthentication* and *disassociation*, so an attacker can no longer forge
a "disconnect" to knock a client off — the forged frame carries no valid proof and is ignored. Under
WPA2, PMF was optional and rarely on, so the deauthentication attack worked against almost everyone; under
WPA3 it is mandatory.

You will meet both in `wifi-personal-wpa3`: SAE when you migrate a network, and the measured result of a forged
deauthentication that fails against a PMF client but still knocks off a WPA2 one.

PMF can only protect what comes after the keys exist. A client needs beacons and probe responses *before* it
has any key, to choose a network at all, so those stay open to forgery at that point. For ordinary protected
management frames the Wi-Fi Alliance promises two different things: frames to one client can be neither read nor
forged by others, while frames to a group are protected from forging only
([Wi-Fi Alliance: security](https://www.wi-fi.org/discover-wi-fi/security)).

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
downgrade attacks. Some leaks were plain bugs, fixed in later `hostapd` and
`wpa_supplicant` releases. But the authors believe the side-channel leaks in how SAE turns a password into a curve point
are inherent to Dragonfly: software patched after their first report still had a new one
([Vanhoef and Ronen 2020, abstract](https://papers.mathyvanhoef.com/dragonblood.pdf)). The downgrade is structural and worth understanding.

To let old and new devices share one network, many access points run **transition mode**: one SSID
offering both WPA3-SAE and WPA2-PSK. A client that supports WPA3 is supposed to prefer it. But an
attacker can stand up a rogue access point with the same SSID offering *only* WPA2, and a
transition-mode client may join it with WPA2 — at which point the attacker has a capturable WPA2
handshake and is back to offline guessing. The network "supports WPA3", yet a password can still be
cracked.

The defenses are to move off transition mode once clients are upgraded, or to use SAE-only
networks where you can. The lab `wifi-personal-wpa3` weighs this choice. It explains the downgrade from
published research and doesn't run it.

Didn't the handshake check for exactly this? It does. The client notices that the real network offered more, and gives
up. But by then it has already sent a handshake message computed from the password, and one such message is
enough to test guesses against ([Vanhoef and Ronen 2020, §4.1](https://papers.mathyvanhoef.com/dragonblood.pdf)). The detection works; it only comes one
message too late.

The authors suggest that a client should remember that a network once offered SAE and never accept less from it again.
The access point can now ask for this itself. An option called **Transition Disable** tells clients that the
migration is over and that they should turn transition mode off in their saved profile
([hostapd.conf](https://android.googlesource.com/platform/external/wpa_supplicant_8/+/refs/heads/main/hostapd/hostapd.conf)). Without software support, the authors' other advice still holds: two networks with two
different passwords, so that cracking the old one gives away nothing about the new.

<details class="deeper"><summary>Going deeper: how SAE turns a password into a point on a curve</summary>

Both sides must first turn the password into a point on the elliptic curve. The original method was trial and error:
hash the password with a counter, see whether the result is a valid point, and if not, count up and try again. The
number of tries depended on the password, so the *time* taken could reveal something about it. The cure was to
always do at least 40 rounds, which costs far more computing than other methods do
([Vanhoef and Ronen 2020, §4.2](https://papers.mathyvanhoef.com/dragonblood.pdf)).

The authors argue for a method that takes the same steps for every password. hostapd offers one, called
**hash-to-element**, next to the older loop ([hostapd.conf](https://android.googlesource.com/platform/external/wpa_supplicant_8/+/refs/heads/main/hostapd/hostapd.conf)).

Dragonfly had been argued over before. RFC 7664 itself says that consensus in the Internet Research Task Force's
crypto group "was rough" ([RFC 7664 §1](https://www.rfc-editor.org/rfc/rfc7664.html#section-1)).

</details>

```show
title: Dragonblood's two lessons, and their fixes
text: Step through the side channels that updates reduce, then the downgrade that only a setting removes.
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
    tables: {"Dragonblood": {set: [["SAE side channels", "design, and some bugs", "none yet"]]}}
    mark: {"Dragonblood": {"SAE side channels": bad}}
  - caption: "Some leaks were plain bugs, fixed in later hostapd and wpa_supplicant releases. The authors believe the leaks in how SAE encodes the password are inherent to the design: patched software still had a new one. Stay updated."
    tables: {"Dragonblood": {set: [["SAE side channels", "design, and some bugs", "updated hostapd, wpa_supplicant"]]}}
    mark: {"Dragonblood": {"SAE side channels": warn}}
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
8110), fixes the obvious half of that. When a client joins, it runs an unauthenticated Diffie-Hellman key
exchange (a way for two sides to agree on a secret key in public), so each client gets its own encryption even though there is no password. It stops the
passive eavesdropper at the next table from reading your traffic. What it does *not* do is prove the
access point is genuine — there is no password or certificate to check — so an evil twin can still
lure clients.

Enhanced Open is strictly better than a plain open network and is the right choice for
a guest SSID; it is not a substitute for a password or a login. `wifi-personal-guest` comes back to it for a
real guest network. It explains OWE but doesn't run it, because the lab image's `hostapd` doesn't implement OWE.

Why not just write a password on the wall? OWE's RFC starts from
that very practice: a passphrase on a café's chalkboard. It looks like security, but anyone who
has read the board and records your handshake can compute your keys. A key exchange with *no* shared secret
does better against that listener, and asks nothing of the user ([RFC 8110 §2](https://www.rfc-editor.org/rfc/rfc8110.html#section-2)).
Harkins, who designed SAE, also wrote OWE's RFC in 2017, with Warren Kumari ([RFC 8110](https://www.rfc-editor.org/rfc/rfc8110.html)).

The authors are as careful about what it isn't. A device shouldn't show OWE as a secure network, for example with
a lock icon ([RFC 8110 §6](https://www.rfc-editor.org/rfc/rfc8110.html#section-6)). Someone who actively stands between client and access point is not stopped. It protects the
radio link and nothing beyond it ([RFC 8110 §7](https://www.rfc-editor.org/rfc/rfc8110.html#section-7)).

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
conversation between the client (the *supplicant*) and a server that speaks RADIUS (Remote Authentication
Dial-In User Service), the *authentication server*.
Each user logs in with their own credentials, and the PMK is delivered per session from the server.

Why put a server in the middle of a Wi-Fi login? EAP's authors list what the split buys. The access point needn't understand
each login method, so a new method needs no new access points, and credentials and policy live in one
place. They also list the price: the security is harder to analyze, and the key, agreed between client and
server, must somehow reach the access point ([RFC 3748 §2](https://www.rfc-editor.org/rfc/rfc3748.html#section-2)).
Both protocols come from the days of dial-up (the fold below).

<details class="deeper"><summary>Going deeper: dial-up roots, EAP and RADIUS</summary>

EAP was written for the Point-to-Point Protocol (PPP), used on dial-up links
([RFC 2284](https://www.rfc-editor.org/rfc/rfc2284.html)). RADIUS, which carries the login between access point and server, has the same
roots: Livingston Enterprises first developed it for its PortMaster dial-in servers
([RFC 2058](https://www.rfc-editor.org/rfc/rfc2058.html)).

</details>

The often-missed point is direction. A common login method, PEAP-MSCHAPv2, sends a password proof (MSCHAPv2)
through an encrypted tunnel (Protected EAP, PEAP). There the *client* must
check the *server's* certificate and name before it sends its credentials. If it does not, an evil
twin with the same SSID can run its own EAP server, collect the client's inner exchange (identity and
a crackable MSCHAPv2 response), and the user never knows.

The fix is to configure the client with the
certificate authority (CA) that should have signed the server's certificate and the name it must match (`ca_cert` and
`domain_suffix_match` in `wpa_supplicant`). **EAP-TLS** (EAP with Transport Layer Security) avoids the problem differently: the client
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
for newly Wi-Fi CERTIFIED devices on 1 July 2020 ([CSO, quoting the Alliance's Kevin Robinson](https://www.csoonline.com/article/3572555/8-things-your-security-team-needs-to-know-about-wpa3.html)); PMF is required wherever WPA3 is used, and the 6 GHz band
requires WPA3 outright.

For written guidance, NIST Special Publication 800-153, *Guidelines for
Securing Wireless Local Area Networks (WLANs)* (February 2012), still frames the operational advice
(separate guest networks, monitor for rogue APs, use enterprise authentication where you can), though
it predates WPA3. NIST Special Publication 800-97, the older detailed guide to 802.11i, was **withdrawn on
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

## Summary

- Everyone in range hears every frame, so on Wi-Fi both privacy and proof of identity have to come from cryptography.
- WEP failed because it reused keystreams: a static shared key and a 24-bit IV that soon repeated. Later the key itself could be recovered.
- WPA2-Personal turns the passphrase and the SSID into a PMK. The 4-way handshake then turns the PMK, two nonces and two MAC addresses into a fresh PTK for each session.
- One recorded WPA2 handshake is enough to test passphrase guesses offline, so only a long, rare passphrase protects it.
- KRACK made clients reinstall a key and reuse a nonce. It was a flaw in the protocol's state machine, and updates fixed it.
- WPA3-Personal uses SAE. A recording gives nothing to test a guess against, so each guess needs a live exchange with the access point. PMF is mandatory.
- Transition mode keeps WPA2 on offer, so a look-alike WPA2 access point can still lead a client back to offline guessing. SAE-only closes that.
- Enhanced Open encrypts without a password but doesn't prove who the access point is. In enterprise PEAP the client must check the server's certificate and name before it sends a login.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Initialization vector (IV) | The 24-bit value WEP sent in the clear and mixed with its static key | WEP, and why it fell |
| Pre-shared key (PSK) mode | The "personal" mode: one passphrase for everyone | WPA2: keys from a password |
| Pairwise Master Key (PMK) | The root secret a session's keys are derived from | WPA2: keys from a password |
| Pairwise Transient Key (PTK) | The fresh key for one client's session | WPA2: keys from a password |
| Group Temporal Key (GTK) | The shared key for broadcast and multicast | WPA2: keys from a password |
| CCMP | WPA2's AES-based encryption and integrity check | WPA2: keys from a password |
| Nonce | A number used only once, so that derived keys and keystreams never repeat | WPA2: keys from a password |
| Offline guessing | Checking guesses against a recording, without the network seeing them | The weakness that WPA2-Personal cannot patch |
| SAE | WPA3-Personal's password exchange: commit, then confirm | WPA3-Personal: SAE removes the offline guess |
| Protected Management Frames (PMF) | Protection that lets a client ignore a forged disconnect | WPA3-Personal: SAE removes the offline guess |
| Transition mode | One SSID that offers both WPA3-SAE and WPA2-PSK | Dragonblood and transition mode |
| 802.1X and EAP | The access control and login framework of enterprise Wi-Fi, decided by a RADIUS server | Enterprise Wi-Fi: a login, not a shared secret |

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
   passive eavesdropper at the next table cannot read the traffic. Missing: there is no proof the AP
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

- `wifi-personal-wpa2`: record the 4-way handshake, and see how long a short passphrase lasted against offline guessing.
- `wifi-personal-wpa3`: migrating to SAE and PMF, and a measured forged deauthentication that fails against a PMF client.
- `wifi-personal-guest`: client isolation and a firewall for a guest SSID, and what Enhanced Open (OWE) would add.
- `wifi-enterprise-peap`: 802.1X over the air with PEAP-MSCHAPv2 and per-user VLANs.
- `wifi-enterprise-evil-twin`: the certificate-check attack shown above.
- `wifi-enterprise-eap-tls`: client certificates, with nothing to steal, and revocation.

## Reference

- [IEEE 802.11-2020](https://ieeexplore.ieee.org/document/9363693): §12 (security: CCMP, the 4-way handshake and the PMK/PTK/GTK hierarchy, SAE, management frame protection); Annex J (PBKDF2 for the PSK, 4096 iterations). WEP appears here only as deprecated.
- [IEEE 802.1X-2020](https://ieeexplore.ieee.org/document/9018454): port-based network access control, the supplicant/authenticator/authentication-server roles used by enterprise Wi-Fi
- [RFC 7664](https://www.rfc-editor.org/rfc/rfc7664.html): Dragonfly, the key exchange SAE is built on
- [RFC 8110](https://www.rfc-editor.org/rfc/rfc8110.html): Opportunistic Wireless Encryption (OWE), the basis of Enhanced Open
- [KRACK Attacks](https://www.krackattacks.com/): Vanhoef and Piessens, "Key Reinstallation Attacks: Forcing Nonce Reuse in WPA2" (ACM CCS 2017)
- [Dragonblood](https://wpa3.mathyvanhoef.com/): Vanhoef and Ronen, "Dragonblood: Analyzing the Dragonfly Handshake of WPA3 and EAP-pwd" (IEEE S&P 2020): the side channels and transition-mode downgrade
- [Fluhrer, Mantin and Shamir (2001)](https://link.springer.com/chapter/10.1007/3-540-45537-X_1): "Weaknesses in the Key Scheduling Algorithm of RC4", the attack that broke WEP ([readable copy, Cornell University](https://www.cs.cornell.edu/people/egs/615/rc4_ksaproc.pdf))
- [Wi-Fi Alliance: security](https://www.wi-fi.org/discover-wi-fi/security): WPA3 introduced 2018, mandatory for certified devices from 2020, PMF required, 6 GHz requires WPA3
- [NIST SP 800-153](https://csrc.nist.gov/pubs/sp/800/153/final): Guidelines for Securing Wireless Local Area Networks (WLANs), February 2012
- [NIST SP 800-97 (withdrawn)](https://csrc.nist.gov/pubs/sp/800/97/final): withdrawn 2025-12-31; named here only to note it is no longer current guidance
- hostapd and wpa_supplicant documentation ([w1.fi](https://w1.fi/)): `ca_cert`, `domain_suffix_match`, SAE and PMF (`ieee80211w`) configuration referenced by the labs
- Borisov, Goldberg and Wagner, ["Intercepting Mobile Communications: The Insecurity of 802.11"](https://people.eecs.berkeley.edu/~daw/papers/wep-mob01.pdf), MobiCom 2001: WEP's goals, 40-bit keys, IV reuse, the linear checksum
- CWNP, ["Watch Out! It's Now Obsolete"](https://www.cwnp.com/watch-out-s-now-obsolete.-ieee-802.11-use-terms-obsolete-deprecated): a review of a draft of the 2020 edition: WEP deprecated since 2004, newly obsolete in the draft, TKIP still deprecated
- [NIST SP 800-97, full text (withdrawn)](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-97.pdf): §4.2 and §4.3, used here only for the history and design reasons of TKIP, CCMP and the key hierarchy, and for its remark on how fast WEP falls
- Tews, Weinmann and Pyshkin, ["Breaking 104 bit WEP in less than 60 seconds"](https://eprint.iacr.org/2007/120), 2007: under 40,000 frames at 50% success, obtained by re-injection in under a minute
- [Vanhoef and Piessens 2017, the KRACK paper](https://papers.mathyvanhoef.com/ccs2017.pdf): §1 (the proofs), §2.1 (WPA, WPA2 and the drafts of 802.11i)
- [Vanhoef and Ronen 2020, the Dragonblood paper](https://papers.mathyvanhoef.com/dragonblood.pdf): §2 (SAE's history, the downgrade check), §4 (transition mode, SAE's cost)
- [RFC 8018](https://www.rfc-editor.org/rfc/rfc8018.html): PKCS #5, password-based cryptography; §4 on salt and iteration count
- [RFC 3748](https://www.rfc-editor.org/rfc/rfc3748.html): EAP; §2 on its advantages and disadvantages
- [RFC 2284](https://www.rfc-editor.org/rfc/rfc2284.html): "PPP Extensible Authentication Protocol (EAP)", 1998, the first EAP
- [RFC 2058](https://www.rfc-editor.org/rfc/rfc2058.html): the first RADIUS RFC (1997); its acknowledgments name Livingston Enterprises
- [Wi-Fi Alliance introduces WPA3 (2018)](https://www.wi-fi.org/news-events/newsroom/wi-fi-alliance-introduces-wi-fi-certified-wpa3-security): what SAE was chosen for
- CSO, ["8 things your security team needs to know about WPA3"](https://www.csoonline.com/article/3572555/8-things-your-security-team-needs-to-know-about-wpa3.html): the date WPA3 became mandatory
- [hostapd.conf, in Android's copy of the source](https://android.googlesource.com/platform/external/wpa_supplicant_8/+/refs/heads/main/hostapd/hostapd.conf): Transition Disable, and the SAE password methods
