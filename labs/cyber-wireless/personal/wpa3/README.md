# WPA3-Personal: SAE and protected management frames

## Scenario

The previous lab showed WPA2-Personal's problem: a captured four-way handshake can be cracked
offline, and a forged deauthentication hands the attacker that handshake on demand. The fix there
was a stronger passphrase. This lab fixes the protocol.

You start where the last lab began — the staff Wi-Fi `pyite-staff` (its SSID, or network name, the
Service Set Identifier) on Wi-Fi Protected Access 2 with a Pre-Shared Key (WPA2-PSK), with `laptop1`
and the older `laptop2` connected.
You migrate the network to WPA3-Personal — Wi-Fi Protected Access 3 (WPA3) — which replaces the
handshake with **SAE** (Simultaneous Authentication of Equals, the "Dragonfly" exchange) and turns on
**PMF** (Protected Management Frames). Then you see the trade-off
that choice makes for a client too old to speak WPA3, and why the "transition mode" that would
re-admit it reopens the very attack you just closed.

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
time, which the access point (AP) can rate-limit or lock out, exactly the defence WPA2's offline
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

## Part 2 — Migrate to WPA3-SAE

**Task 1.** Move the staff Wi-Fi to WPA3-Personal: set the access point to SAE with mandatory PMF,
and set `laptop1` to SAE. `labctl solve wifi-personal-wpa3 --task 1` applies a worked solution: on
`ap1` it sets `wpa_key_mgmt=SAE`, `ieee80211w=2` (PMF required) and an `sae_password`, and on
`laptop1` it sets `key_mgmt=SAE` with `ieee80211w=2`, then reconnects.

Run **laptop1: Wi-Fi status** again:

```
key_mgmt=SAE
pmf=1
mgmt_group_cipher=BIP
sae_group=19
wpa_state=COMPLETED
```

`key_mgmt=SAE` is WPA3-Personal. `pmf=1` means management frames are now protected, and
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

## Part 3 — Protected management frames and the deauthentication

In the WPA2 lab, the attacker forced a reconnect with a forged deauthentication, because WPA2 does
not authenticate management frames: anyone can spoof the AP's address and send a "disconnect". PMF
(802.11w) signs management frames with the session keys, so a forged one fails the check.

Run **sensor: watch the air**, then run **Deauthenticate every client (broadcast)** in Tests. It
forges a broadcast deauthentication from the AP's address. Check `laptop1` afterwards with **laptop1:
Wi-Fi status** and **laptop1: reach the staff server**: it stays `COMPLETED` and still reaches
`srv1`. Measured in this lab, the SAE client with `ieee80211w=2` logs the frame as an *unprotected
deauthentication* and ignores it; a client without PMF (the radios hand-over measured this on a
WPA2 station) obeys the frame, drops, and reconnects about 17 ms later — a gap the attacker can
reopen at will.

```show
title: A forged deauth meets PMF
text: "The attacker spoofs the AP and broadcasts a deauthentication. Measured here: the SAE client ignores it; a non-PMF client obeys."
simplifies: One broadcast deauth; the non-PMF client's quick reconnection is not drawn.
stage:
  nodes:
    atk: {at: [300, 20], label: attacker, kind: host}
    ap: {at: [80, 170], label: ap1, kind: router}
    l1: {at: [320, 210], label: "laptop1 SAE+PMF", kind: host}
    l2: {at: [560, 150], label: "laptop2 WPA2", kind: host}
  links:
    - {atk-l1: forged}
    - {atk-l2: forged}
    - {ap-l1: air}
    - {ap-l2: air}
simulate:
  - caption: "The attacker spoofs the AP's address and broadcasts a deauthentication to the clients."
    send: [{path: [atk, l1], label: "deauth", color: "#c92a2a"}, {path: [atk, l2], label: "deauth", color: "#c92a2a"}]
  - caption: "laptop1 checks the frame against its management-frame protection, finds it unprotected, and stays associated."
    ports: {l1:ap: {text: "ignored", tone: ok}}
  - caption: "laptop2 has no PMF, so it believes the frame and drops, then reconnects moments later."
    ports: {l2:ap: {text: "knocked off", tone: bad}}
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

> This downgrade is explained here from published research; it is not run in this lab. Building the
> rogue same-SSID access point and a dual-mode victim is the job of the rogue-AP lab in the
> enterprise series.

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

- SAE makes a wrong password fail online. Why does that single change neutralise the enormous speed
  advantage an attacker had with WPA2's offline cracking?
- Transition mode is convenient and widely deployed. For a given network, how would you decide when
  the convenience is worth reopening the WPA2 attack surface, and what would you monitor if you had
  to run it?
- PMF stopped the deauthentication. Name a management frame an attacker might still forge usefully,
  and think about what PMF does and does not cover.

## Reference

- IEEE Std 802.11-2020: SAE (Clause 12.4), Protected Management Frames / Management Frame Protection
  (802.11w, Clause 12.5) and the BIP cipher (public overview pages).
- RFC 7664, "Dragonfly Key Exchange": the commit/confirm exchange SAE is based on (public).
- Wi-Fi Alliance, WPA3 Specification and WPA3 program pages (public): WPA3-Personal, SAE, required PMF,
  and transition-mode guidance.
- Mathy Vanhoef and Eyal Ronen, "Dragonblood: Analyzing the Dragonfly Handshake of WPA3 and EAP-pwd"
  (IEEE S&P 2019; public paper): transition-mode downgrade and early-SAE side channels.
- `hostapd` / `wpa_supplicant` documentation and `hostapd.conf` comments (`wpa_key_mgmt=SAE`,
  `ieee80211w`, `sae_password`, `sae_require_mfp`).
- Measured in this lab (hostapd/wpa_supplicant 2.10 on mac80211_hwsim): after migration `laptop1`
  reports `key_mgmt=SAE`, `pmf=1`, `sae_group=19`, and ignores a forged broadcast deauthentication;
  `laptop2` (WPA2-only) cannot join the SAE-only BSS. Non-PMF deauthentication behaviour is from the
  radios hand-over's measurements.
