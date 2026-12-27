# WPA3-Personal: SAE and protected management frames

## Scenario

The previous lab showed WPA2-Personal's problem: a recorded four-way handshake lets a short
passphrase be guessed offline, and an unsigned disconnect frame makes clients run the handshake again
on demand. The fix there was a long passphrase. This lab fixes the protocol.

You start where the last lab began — the staff Wi-Fi `pyite-staff` (its SSID, or network name, the
Service Set Identifier) on Wi-Fi Protected Access 2 with a Pre-Shared Key (WPA2-PSK), with `laptop1`
and the older `laptop2` connected.
You migrate the network to WPA3-Personal — Wi-Fi Protected Access 3 (WPA3) — which replaces the
handshake with **SAE** (Simultaneous Authentication of Equals, the "Dragonfly" exchange) and turns on
**PMF** (Protected Management Frames). Then you see the trade-off
that choice makes for a client too old to speak WPA3, and why the "transition mode" that would
re-admit it reopens the very attack you just closed.

## Concepts for this lab

**What WPA3-Personal changes, and what it keeps.** WPA3-Personal keeps one password shared by everyone
and keeps the four-way handshake that hands out the session keys. What it replaces is where the
handshake's master key comes from. In WPA2 the Pairwise Master Key (PMK) is computed straight from the
passphrase, so a recording of the handshake lets anyone test guesses. In WPA3 the PMK comes out of a
new exchange that runs first: **SAE** (Simultaneous Authentication of Equals), based on the Dragonfly
key exchange of Request for Comments (RFC) 7664.

**A password-authenticated key exchange.** SAE belongs to a family called password-authenticated key
exchanges. Both sides prove they know the same password and agree on a fresh key, and a listener who
records the whole exchange learns nothing that lets them test a guess. The only way to try a password
is to run the exchange with the real access point, once per guess. Each SAE run also produces a new
PMK, so no two sessions share a master key.

**Protected Management Frames.** Management frames run the network: beacons announce it, and
association and disconnect (deauthentication and disassociation) frames join and leave it. IEEE (the Institute of Electrical and Electronics Engineers) amendment 802.11w
added **PMF**, which signs the unicast management frames with the session keys and the broadcast ones
with a group key and the BIP (Broadcast/Multicast Integrity Protocol) cipher, so a client can drop a
disconnect frame nobody signed. `hostapd` sets it with `ieee80211w`: 0 off, 1 optional, 2 required.
WPA3 makes PMF mandatory.

**Transition mode.** An access point in *transition mode* offers WPA3-SAE and WPA2-PSK on the same
network name at once, so old clients can still join. It is a migration aid, and Part 4 shows its cost.

## Part 1 — SAE replaces the pre-shared-key handshake

Run **laptop1: Wi-Fi status** in Tests. Before the migration it reports `key_mgmt=WPA2-PSK`, exactly
as in the previous lab. The weakness was not the passphrase alone; it was that the four-way handshake
leaks every input to the key derivation except the passphrase, and gives an attacker a value (the
MIC — Message Integrity Code) to test guesses against offline.

SAE removes the offline test. Instead of deriving keys straight from the Pre-Shared Key (PSK), both
sides run a short exchange based on the discrete-logarithm problem (the IETF's Request for Comments
7664, RFC 7664, "Dragonfly"). Each
sends a **commit** built from the password and a fresh random value; from the two commits both
compute the same Pairwise Master Key (PMK). Then each sends a **confirm** token proving it holds the
key. A listener who captures both commits cannot work backwards to the password: there is no hash to
grind through a word list. A wrong password fails at the confirm step — **online**, one attempt at a
time, which the access point (AP) can rate-limit or lock out, exactly the defense WPA2's offline
attack skipped.

```show
title: "SAE: commit, then confirm"
text: SAE proves both sides know the password without sending anything a listener can test offline.
simplifies: One client; the elliptic-curve maths behind each commit is not drawn.
stage:
  nodes:
    ap: {at: [140, 130], label: ap1, kind: router}
    sta: {at: [520, 130], label: laptop1, kind: host}
  links:
    - {ap-sta: air}
simulate:
  - caption: "Commit (client): a scalar and element derived from the password and a fresh random value."
    send: [{path: [sta, ap], label: "commit", color: "#1c7ed6"}]
  - caption: "Commit (AP): the AP sends its own. Neither commit reveals the password to a listener."
    send: [{path: [ap, sta], label: "commit", color: "#1c7ed6"}]
  - caption: "From the two commits each side derives the same PMK. A captured pair of commits cannot be turned back into the password."
    ports: {sta:ap: {text: "PMK derived", tone: ok}}
  - caption: "Confirm: each sends a token proving it holds the key. A wrong password fails here, online, one guess at a time."
    send: [{path: [sta, ap], label: "confirm", color: "#2f9e44"}]
```

```quiz
question: "Someone records a complete SAE exchange between laptop1 and ap1. What can they do with it?"
choices:
  - text: "Test password guesses against it offline, as with WPA2"
    why: "That is exactly what SAE removes: nothing in the recording lets a guess be checked."
  - text: "Nothing useful for guessing the password: each guess has to be a new exchange with the real access point"
    correct: true
    why: "A wrong password fails at the confirm step, online, where the AP can throttle or refuse further tries."
  - text: "Read the password from the commit messages"
    why: "The commits are built from the password and a fresh random value; the password cannot be read back from them."
```

## Part 2 — Migrate to WPA3-SAE

**Task 1.** Move the staff Wi-Fi to WPA3-Personal: set the access point to SAE with mandatory PMF,
and set `laptop1` to SAE. `labctl solve wifi-personal-wpa3 --task 1` applies a worked solution: on
`ap1` it sets `wpa_key_mgmt=SAE`, `ieee80211w=2` (PMF required) and an `sae_password`, and on
`laptop1` it sets `key_mgmt=SAE` with `ieee80211w=2`, then reconnects.

Run **laptop1: Wi-Fi status** again:

```
key_mgmt=SAE
pmf=2
mgmt_group_cipher=BIP
sae_group=19
wpa_state=COMPLETED
```

`key_mgmt=SAE` is WPA3-Personal. `pmf=2` means management frames are now protected and required, and
`mgmt_group_cipher` names the cipher that signs them. `sae_group=19` is the elliptic curve the
Dragonfly exchange used. Run **laptop1: reach the staff server** to confirm it still reaches `srv1`. The
passphrase did not change — only the protocol did — and the offline attack from the previous lab is
gone, because there is no longer a crackable four-way handshake for this client.

```show
title: The same network, WPA2 then WPA3
text: Only the AP's key management and the client's settings change. The SSID and the passphrase stay the same.
simplifies: The association and the SAE exchange itself are not redrawn here.
stage:
  nodes:
    ap: {at: [140, 130], label: ap1, kind: router}
    sta: {at: [520, 130], label: laptop1, kind: host}
  links:
    - {ap-sta: air}
simulate:
  - caption: "Before: WPA2-PSK. A captured handshake cracks offline; a forged deauthentication knocks the client off."
    ports: {ap:sta: {text: "WPA2-PSK", tone: warn}}
  - caption: "After: WPA3-SAE with mandatory PMF. No offline attack on the exchange, and management frames are protected."
    ports: {ap:sta: {text: "WPA3-SAE", tone: ok}}
```

```quiz
question: "After the migration the passphrase is the same as before. Why is the offline guessing from the previous lab no longer possible for laptop1?"
choices:
  - text: "Because SAE now produces the master key, and a recorded SAE exchange gives nothing to test guesses against"
    correct: true
    why: "The four-way handshake still runs, but its PMK comes from SAE, not from the passphrase alone."
  - text: "Because the four-way handshake no longer runs"
    why: "It still runs after SAE, to hand out the session and group keys."
  - text: "Because PMF encrypts the passphrase"
    why: "PMF protects management frames; it has nothing to do with the passphrase."
```

## Part 3 — Protected management frames and the deauthentication

WPA2 does not authenticate management frames: a "disconnect" (deauthentication) frame carrying the
AP's address is believed by every client, whoever sent it. PMF (802.11w) protects management frames
with the session keys, so a client can tell a real one from one that nobody signed.

What that changes was measured once in a run of this lab, with one broadcast deauthentication frame
that carried ap1's address but did not come from ap1; it is a figure here, not a step for you. The
SAE client with `ieee80211w=2` logged the frame as an *unprotected deauthentication* and ignored it:
it stayed `COMPLETED` and still reached `srv1`. A client without PMF (the radios hand-over measured
this on a WPA2 station) obeyed the frame, dropped, and reconnected about 17 ms later, and anyone in
range can repeat that at will. Check `laptop1` yourself with **laptop1: Wi-Fi status**: after the
migration it reports `pmf=2`.

```show
title: A forged deauth meets PMF
text: "A deauthentication with ap1's address that ap1 never sent. Measured here: the SAE client ignores it; a non-PMF client obeys."
simplifies: One broadcast deauth; the non-PMF client's quick reconnection is not drawn.
stage:
  nodes:
    atk: {at: [300, 20], label: "unsigned frame", kind: host}
    ap: {at: [80, 170], label: ap1, kind: router}
    l1: {at: [320, 210], label: "laptop1 SAE+PMF", kind: host}
    l2: {at: [560, 150], label: "laptop2 WPA2", kind: host}
  links:
    - {atk-l1: forged}
    - {atk-l2: forged}
    - {ap-l1: air}
    - {ap-l2: air}
simulate:
  - caption: "A deauthentication frame with ap1's address, which ap1 never sent, reaches both clients."
    send: [{path: [atk, l1], label: "deauth", color: "#c92a2a"}, {path: [atk, l2], label: "deauth", color: "#c92a2a"}]
  - caption: "laptop1 checks the frame against its management-frame protection, finds it unprotected, and stays associated."
    ports: {l1:ap: {text: "ignored", tone: ok}}
  - caption: "laptop2 has no PMF, so it believes the frame and drops, then reconnects moments later."
    ports: {l2:ap: {text: "knocked off", tone: bad}}
```

```quiz
question: "A client with ieee80211w=2 receives a broadcast deauthentication that carries ap1's address but no valid signature. What does it do?"
choices:
  - text: "Disconnects, because the frame carries the AP's address"
    why: "That is what a client without PMF does; the address alone proves nothing."
  - text: "Ignores the frame as unprotected and stays associated"
    correct: true
    why: "With PMF required, management frames must be protected; an unsigned one is dropped, as laptop1 logged in the measured run."
  - text: "Switches to WPA2 to stay compatible"
    why: "PMF has no fallback; ieee80211w=2 means protection is required."
```

## Part 4 — The legacy trade-off, and transition-mode downgrade

Run **laptop2: Wi-Fi status**. `laptop2` only speaks WPA2, and the AP is now SAE-only, so it keeps
scanning and never rejoins. That is the honest cost of SAE-only: devices too old for WPA3 are locked
out.

The tempting fix is **transition mode**: configure the AP to offer SAE *and* WPA2-PSK under the same
SSID, so new clients use WPA3 and old ones use WPA2. But a network is only as strong as the weakest
option it accepts. Every WPA2 client still runs the crackable four-way handshake, so the offline
attack from the previous lab is back for those clients.

Worse, a dual-mode client can be *downgraded*: an attacker stands up a rogue access point advertising
the same SSID with WPA2-PSK only, often louder than the real one. A client willing to use WPA2 for
that SSID will associate and run the WPA2 handshake, which the attacker captures. This is the
transition-mode weakness that the Dragonblood research (Vanhoef & Ronen, 2019) set out, alongside
other downgrade and side-channel issues in early SAE. SAE-only closes it: a client that never offers
WPA2 for the SSID has nothing to be downgraded to.

> This downgrade is explained here from published research; it is not run in this lab. Spotting a
> look-alike access point on the air is the job of the `wifi-rogue` lab.

```show
title: Why transition mode reopens the door
text: Offering SAE and WPA2-PSK together lets old clients join - and lets an attacker herd a dual-mode client onto WPA2.
simplifies: Illustrative, from published research; this downgrade is not run in this lab.
stage:
  nodes:
    cli: {at: [300, 20], label: dual-mode client, kind: host}
    good: {at: [110, 180], label: real AP SAE+PSK, kind: router}
    rogue: {at: [520, 180], label: rogue AP PSK only, kind: router}
  links:
    - {cli-good: air}
    - {cli-rogue: same SSID}
simulate:
  - caption: "A rogue AP advertises the same SSID but offers only WPA2-PSK, often with a stronger signal."
    ports: {rogue:cli: {text: "WPA2 only", tone: warn}}
  - caption: "A transition-mode client accepts WPA2 for this SSID, associates, and runs the crackable handshake - captured."
    send: [{path: [cli, rogue], label: "WPA2 handshake", color: "#c92a2a"}]
  - caption: "SAE-only closes this: the client never offers WPA2 for the SSID, so there is nothing to downgrade to."
    ports: {good:cli: {text: "SAE only", tone: ok}}
```

```quiz
question: "Why does running an SAE-only network, rather than transition mode, protect a client that supports both WPA2 and WPA3?"
choices:
  - text: "Because an SAE-only network is invisible to rogue access points"
    why: "A rogue can still copy the network's name; what matters is what the client will accept."
  - text: "Because a client set to SAE-only for that network never offers WPA2, so a look-alike WPA2 access point has nothing to downgrade it to"
    correct: true
    why: "Transition mode lets a dual-mode client accept WPA2 for the network, which a same-name WPA2 AP can exploit; SAE-only removes that option."
  - text: "Because SAE-only uses a longer passphrase"
    why: "The passphrase does not change; only the accepted key management does."
```

## Verify

```
labctl check wifi-personal-wpa3
```

The baseline check confirms `laptop1` reaches `srv1` before and after the migration. The task check
confirms `laptop1` authenticates with SAE.

## Security lens

WPA3-Personal fixes WPA2-Personal's two structural problems at once. SAE removes the offline
dictionary attack: the password is bound into a discrete-logarithm exchange, so a captured handshake
cannot be ground against a word list, and a wrong guess fails online where it can be throttled.
Mandatory PMF removes the forged-deauthentication lever, so an attacker can no longer force the
handshake to happen or knock clients off at will.

The catch is compatibility. SAE-only locks out devices that cannot speak WPA3, and the usual answer —
transition mode — quietly undoes both fixes for every WPA2 client it admits, and exposes dual-mode
clients to an active downgrade onto WPA2. The secure path is to move clients to WPA3 and then run
SAE-only, accepting that genuinely old hardware must be replaced or segregated rather than papered
over with a mixed-mode SSID. WPA3-Personal still shares one password among everyone, so the
operational point from the last lab stands: a shared secret is a shared secret. What WPA3 removes is
the ability to attack that secret offline or from across the room without it.

## Further consideration

- SAE makes a wrong password fail online. Why does that single change neutralize the enormous speed
  advantage an attacker had with WPA2's offline cracking?
- Transition mode is convenient and widely deployed. For a given network, how would you decide when
  the convenience is worth reopening the WPA2 attack surface, and what would you monitor if you had
  to run it?
- PMF stopped the unsigned deauthentication. Which management frames does PMF protect, and which
  (beacons and probe responses before association, for example) does it not?

## Reference

- [IEEE Std 802.11-2024](https://standards.ieee.org/ieee/802.11/10548/), the current Wi-Fi standard, which supersedes 802.11-2020; its page links the IEEE GET Program for access: SAE, Protected Management Frames (originally amendment 802.11w) and the BIP cipher (security clause)
- [RFC 7664, Dragonfly Key Exchange](https://www.rfc-editor.org/rfc/rfc7664): the commit and confirm exchange SAE is based on
- [Wi-Fi Alliance, Security](https://www.wi-fi.org/discover-wi-fi/security): WPA3 requires PMF
- [Wi-Fi Alliance, "Wi-Fi Alliance introduces Wi-Fi CERTIFIED WPA3 security" (2018)](https://www.wi-fi.org/news-events/newsroom/wi-fi-alliance-introduces-wi-fi-certified-wpa3-security): WPA3-Personal uses SAE
- [Dragonblood (Vanhoef and Ronen, 2019)](https://wpa3.mathyvanhoef.com/): the transition-mode downgrade and side channels in early SAE implementations
- [hostapd.conf, the annotated example configuration](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf): `wpa_key_mgmt=SAE`, `ieee80211w` (0 off, 1 optional, 2 required), `sae_password`, `sae_require_mfp`, and transition mode (SAE and WPA-PSK together)
- Measured in this lab (hostapd/wpa_supplicant 2.10 on mac80211_hwsim): after migration `laptop1`
  reports `key_mgmt=SAE`, `pmf=2`, `sae_group=19`, and ignores a forged broadcast deauthentication;
  `laptop2` (WPA2-only) cannot join the SAE-only network. Non-PMF deauthentication behavior is from the
  radios hand-over's measurements.
