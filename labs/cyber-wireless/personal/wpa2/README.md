# WPA2-Personal and the captured handshake

## Scenario

A small office runs one Wi-Fi network, **pyite-staff**, protected with WPA2-Personal — Wi-Fi
Protected Access 2 (WPA2) in its shared-passphrase mode: everyone types the same passphrase. Two
laptops are on it, and behind the access point sit the gateway (`gw`) and a staff server (`srv1`).
A `sensor` with a radio in monitor mode records what is on the air, as a wireless monitoring
system would.

In this lab you join the network, watch the four-way handshake that WPA2 runs when a client
connects, and see that handshake recorded off the air by a radio that never joined. Then you learn
why that recording makes a short passphrase weak, and fix it: a long passphrase now, then Wi-Fi
Protected Access 3 (WPA3) with SAE (Simultaneous Authentication of Equals) and protected management
frames in the next lab. Everything here stays inside the lab's simulated
radios; the frames never leave it.

The access point is deliberately a "dumb" AP: it bridges the Wi-Fi onto the wired local area network
(LAN) and is not the gateway. `gw` routes and hands out addresses by the Dynamic Host Configuration
Protocol (DHCP). That is how most real small networks are built, and it keeps the Wi-Fi security
separate from the routing.

## Concepts for this lab

**One passphrase, one key for everyone.** In WPA2-Personal every device on the network is given the
same passphrase, 8 to 63 characters long. Neither the access point nor the client uses the passphrase
directly. Both turn it into a 256-bit **Pairwise Master Key (PMK)** with a slow, salted function,
PBKDF2-SHA1: the passphrase is mixed with the network's name (the Service Set Identifier, SSID, is the salt) 4096 times. The
SSID as salt means the same passphrase on two networks with different names gives two different keys.
The 4096 rounds make each guess cost a little work. Neither changes the basic fact: the PMK is fixed for
as long as the passphrase and SSID are, and everyone holding the passphrase can compute it.

**Session keys come from a handshake.** The PMK is never used to encrypt traffic. Each time a client
joins, the AP and the client run the **four-way handshake**: they swap two random numbers (nonces) and
mix them with the PMK and both devices' MAC (Media Access Control) addresses into a **Pairwise Transient Key (PTK)**, used for this
session only. The AP also hands over the **Group Temporal Key (GTK)** for broadcast traffic. Traffic is
then encrypted with **CCMP** (Counter Mode with CBC-MAC Protocol), a mode of the Advanced Encryption Standard (AES).

**Offline against online guessing.** A guess is *online* when every try goes to the real system, which
can slow it down or lock it out after a few failures. A guess is *offline* when the guesser has a copy of
something to check each guess against on their own computer, at the speed of that computer, with nobody
watching. Part 2 shows that a recorded WPA2 handshake is such a copy. That is the central weakness of
WPA2-Personal, and the reason the passphrase's length matters so much.

**Management frames.** Wi-Fi has data frames (your traffic) and management frames (beacons, joins and
disconnects). In WPA2 without Protected Management Frames (PMF, defined in IEEE 802.11w; IEEE is the Institute of Electrical and Electronics Engineers, which writes the Wi-Fi standards), a disconnect frame is
not signed, so a client cannot tell a real one from a forged one. The next lab turns PMF on.

**A monitor radio.** A Wi-Fi card in *monitor mode* receives every frame on its channel, including
frames addressed to others, without joining the network. Wireless intrusion-detection sensors work this
way, and so does this lab's `sensor`.

## Part 1 — Joining the Wi-Fi and the four-way handshake

Open **Tests** and run **laptop1: Wi-Fi status**. `wpa_supplicant` reports the connection:

```
ssid=pyite-staff
freq=2437
pairwise_cipher=CCMP
group_cipher=CCMP
key_mgmt=WPA2-PSK
wpa_state=COMPLETED
ip_address=192.168.10.185
```

Read it field by field. `freq=2437` is channel 6 in the 2.4 GHz band. `key_mgmt=WPA2-PSK` is
WPA2-Personal — WPA2 with a Pre-Shared Key (WPA2-PSK), one PSK for everyone, derived from the
passphrase. `CCMP` is the
cipher that actually encrypts your traffic (AES-based). `wpa_state=COMPLETED` means the client has
finished associating and running the handshake, and `ip_address` shows it then got a DHCP lease
over the bridged AP. Run **laptop1: reach the staff server** and you will see it reach `srv1` at
192.168.30.10 through `gw`.

So the client is on. But what happened in the moment it joined? Both the AP and the client already
hold the same PSK. They never send it. Instead they run a **four-way handshake** that proves each
side knows the PSK and derives a fresh set of encryption keys for this session — the Pairwise
Transient Key (PTK) for unicast and the Group Temporal Key (GTK) for broadcast. The handshake
rides in four EAPOL (Extensible Authentication Protocol over LAN) key frames.

```show
title: The four-way handshake sets up the keys
text: Both sides already know the passphrase. The handshake proves it without ever sending it, and derives fresh session keys.
simplifies: "One join by laptop1, read from its own wpa_supplicant debug log. Nonces are cut to their first 6 bytes; the MICs, the RSN element and the encrypted key data are left out. The scan, Open System authentication and association that come first are not drawn."
scene:
  type: ladder
  from: "wifi-personal-wpa2, wpa_supplicant 2.10 -dd on laptop1 (mac80211_hwsim)"
  parties: [{ap: "ap1 …:ad:01:00"}, {sta: "laptop1 …:ad:03:00"}]
simulate:
  - caption: "Message 1 of 4: ap1 sends its random number, the ANonce. laptop1 picks its own (the SNonce) and now has every input: the PSK, both nonces and both MAC addresses. It derives the session key (PTK, pairwise transient key)."
    send:
      - {from: ap, to: sta, label: "1/4: ap1's random number (ANonce)", pdu: {proto: EAPOL-Key 1 of 4, Key Info: "0x008a Pairwise, Ack", Replay counter: "1", ANonce: "66 15 81 10 a0 e0 …"}, tag: [ANonce]}
    mark: {sta: {text: "has its PTK", tone: info}}
  - caption: "Message 2: laptop1 sends the SNonce and a MIC made with the new PTK. ap1 derives the same PTK; the MIC matches only if laptop1 knew the passphrase."
    send:
      - {from: sta, to: ap, label: "2/4: laptop's number + proof (MIC)", pdu: {proto: EAPOL-Key 2 of 4, Key Info: "0x010a Pairwise, MIC", Replay counter: "1", SNonce: "25 1e 89 93 a5 b7 …", MIC: HMAC-SHA1}, tag: [SNonce, MIC], new: [SNonce, MIC]}
  - caption: "Message 3: ap1 tells laptop1 to install the key and sends the group key (GTK), encrypted under the PTK. Its own MIC proves ap1 knew the passphrase too."
    send:
      - {from: ap, to: sta, label: "3/4: install + group key (GTK)", pdu: {proto: EAPOL-Key 3 of 4, Key Info: "0x13ca Install, Ack, MIC, Secure, Encr", Replay counter: "2", Key Data: "GTK, encrypted (48 bytes)"}, new: [Key Data]}
  - caption: "Message 4: laptop1 acknowledges and installs both keys. Its log says Key negotiation completed [PTK=CCMP GTK=CCMP]: from here traffic is encrypted."
    send:
      - {from: sta, to: ap, label: "4/4: keys installed (ack)", pdu: {proto: EAPOL-Key 4 of 4, Key Info: "0x030a MIC, Secure", Replay counter: "2"}}
    mark: {sta: {text: "encrypting (CCMP)", tone: ok}}
```

The important detail for the next Part: the PTK is derived from the PSK plus the two nonces plus the
two MAC (Media Access Control) addresses. The nonces and MAC addresses travel **in the clear**. The
MIC (Message Integrity Code) in message 2 is computed with the PTK. So anyone who captures the
handshake has every input to the PTK except the PSK — and the MIC to check a guess against.

```quiz
question: "The four-way handshake ends with both sides holding the same session key. What did they send each other to get there?"
choices:
  - text: "The passphrase, encrypted with the access point's key"
    why: "The passphrase, and the PMK made from it, are never sent. Both sides already hold the PMK."
  - text: "Two random numbers (the nonces) and proofs (MICs) made with the new key"
    correct: true
    why: "Each side mixes both nonces, both MAC addresses and the PMK into the PTK; the MICs prove each knew the PMK."
  - text: "Nothing: the key is derived from the MAC addresses alone"
    why: "The MAC addresses are one input, but without the nonces and the PMK there is no session key."
```

## Part 2 — Why a short passphrase is weak

The passphrase on this network is `summer2024`. No client ever sends it, so it can look safe. The
handshake is why it is not.

Run **sensor: watch the air for a handshake** in Tests, and while it runs, **laptop1: join the Wi-Fi
again** (`wpa_cli -p /run/wpa reassociate`). The sensor's monitor radio has no passphrase and never joins, yet it prints
the four key frames as they go by. The card below shows the real frames this lab's sensor records:

```show
title: The same handshake, recorded off the air
text: The sensor's monitor radio (mon0) records every frame in range. Filtered to EAPOL, these are the handshake frames from this lab.
live: {link: sensor:mon0, filter: "ether proto 0x888e"}
```

Everything in that recording except the PSK is in the clear: both nonces, both MAC addresses, and the
MIC of message 2. Whoever holds the recording can take a guess at the passphrase, derive the PTK from
it, compute the MIC and compare. That happens **offline**, on the recorder's own computer, so the
network never sees the guesses: there is no lockout and no rate limit, only the speed of the computer.
One recorded handshake is enough.

A short passphrase is therefore only as strong as it is rare. In a run of this lab, guessing against
one recorded handshake from a 20-word list of common passwords:

```show
title: One recorded handshake, two passphrases
text: The figures from one measured run of this lab. The guessing is never a learner step; it was run once to measure it.
simplifies: "One run on the pinned image (mac80211_hwsim); the guessing ran on one CPU core of the lab VM. A real guesser uses lists of millions of words and a GPU."
scene:
  type: table
  from: "wifi-personal-wpa2, measured run in the lab VM (aircrack-ng 1.7, 2026-12-21)"
tables:
  "guessing against one recorded handshake":
    columns: [passphrase, "in a common-password list?", time to guess, result]
    rows: []
simulate:
  - caption: "summer2024 is an ordinary word with a year, and it was in the list. The match came back in 0.021 s."
    tables: {"guessing against one recorded handshake": {set: [[summer2024, "yes", "0.021 s", found]]}}
    mark: {"guessing against one recorded handshake": {summer2024: bad}}
  - caption: "The same recording after Task 1. correcthorsebatterystaple7Q is in no list; the whole list ran out in 0.018 s without a match."
    tables: {"guessing against one recorded handshake": {set: [[correcthorsebatterystaple7Q, "no", "0.018 s (list done)", not found]]}}
    mark: {"guessing against one recorded handshake": {correcthorsebatterystaple7Q: ok}}
```

A second weakness makes it worse. WPA2 does not protect management frames, so a disconnect frame
with the access point's address is believed by every client, whoever sent it. Clients rejoin at
once, and each rejoin is a fresh handshake on the air. Protected Management Frames (PMF, 802.11w)
close that, and the next lab turns them on.

```quiz
question: "Why can't the access point's lockout or rate limit protect a WPA2-Personal passphrase after a handshake has been recorded?"
choices:
  - text: "Because WPA2 access points have no lockout setting"
    why: "Whether the AP has one is beside the point: the guesses never reach it."
  - text: "Because the guesses are checked against the recording on the guesser's own computer, so the network never sees them"
    correct: true
    why: "That is offline guessing: each guess is tested by recomputing the MIC from the recorded handshake."
  - text: "Because the recording contains the passphrase in an encoded form"
    why: "The passphrase is not in the recording. The recording only lets a guess be tested."
```

## Part 3 — Replace the weak passphrase

WPA2-PSK's strength is entirely the passphrase: it is the only unknown in the whole derivation. A
word that appears in a list falls quickly, as measured above. A long, unpredictable passphrase is in
no list and can't be guessed in any useful time.

**Task 1.** Change the staff passphrase from `summer2024` to a long, unguessable one, at least 20
characters, on the access point and on both laptops, and reconnect the clients. (`labctl solve
wifi-personal-wpa2 --task 1` applies a worked solution: it sets `correcthorsebatterystaple7Q` on `ap1`,
`laptop1` and `laptop2`, reloads the AP and reconnects.)

Run **laptop1: Wi-Fi status** and **laptop1: reach the staff server** again: the laptops are back on
with the new passphrase. Run **sensor: watch the air for a handshake** and **laptop1: join the Wi-Fi again** once
more. The sensor still records a complete handshake; nothing about the recording changed. What
changed is the second row of the card above: the same guessing finds nothing.

```show
title: The fix, in three layers
text: What each measure removes, from this lab to the next.
simplifies: Three settings, each named by what it does; the next lab, wifi-personal-wpa3, turns on the last two and shows them working.
scene:
  type: table
  from: "IEEE Std 802.11-2020 (SAE, PMF); hostapd.conf comments (wpa_passphrase, wpa_key_mgmt, ieee80211w)"
tables:
  "staff Wi-Fi, best practice":
    columns: [measure, setting, what it removes]
    rows: []
simulate:
  - caption: This lab. A long passphrase in no list. The handshake can still be recorded, but guessing it offline gets nowhere.
    tables: {"staff Wi-Fi, best practice": {set: [["long passphrase (20+ chars)", "wpa_passphrase=…", guessing from a list]]}}
    mark: {"staff Wi-Fi, best practice": {"long passphrase (20+ chars)": ok}}
  - caption: "Next lab. WPA3-Personal's SAE (Simultaneous Authentication of Equals) leaves nothing in the recording to guess against: a wrong guess fails online, one try at a time."
    tables: {"staff Wi-Fi, best practice": {set: [["WPA3-Personal (SAE)", "wpa_key_mgmt=SAE", offline guessing at all]]}}
    mark: {"staff Wi-Fi, best practice": {"WPA3-Personal (SAE)": ok}}
  - caption: Next lab. Protected Management Frames make clients ignore a disconnect frame nobody signed, so nobody can force them to rejoin.
    tables: {"staff Wi-Fi, best practice": {set: [["protected frames (PMF)", "ieee80211w=2", forged disconnects]]}}
    mark: {"staff Wi-Fi, best practice": {"protected frames (PMF)": ok}}
```

```quiz
question: "After Task 1, the sensor still records a complete handshake. Why is the network nevertheless safe from the guessing in the measured run?"
choices:
  - text: "The new passphrase changes the handshake so that it can no longer be recorded"
    why: "Nothing about the recording changed; the frames are the same shape."
  - text: "A long, unpredictable passphrase is in no word list, so testing guesses against the recording finds nothing in useful time"
    correct: true
    why: "The passphrase is the only unknown; its length and unpredictability are the whole of WPA2-Personal's strength."
  - text: "The longer passphrase turns on PMF"
    why: "PMF is a separate setting (ieee80211w), turned on in the next lab."
```

## Verify

```
labctl check wifi-personal-wpa2
```

The baseline checks confirm `laptop1` is still associated and still reaches `srv1` after the change.
The task check reads `ap1`'s configuration and passes when the staff passphrase is no longer
`summer2024` and is at least 20 characters long.

## Security lens

WPA2-Personal has one secret shared by everyone and never changed: the passphrase. The four-way
handshake is designed so the passphrase is never transmitted, but every *other* input to the key
derivation goes in the clear, with a MIC to test guesses against. Guessing becomes an **offline**
problem, where lockouts and rate limits do not apply, and without PMF a forged disconnect makes
clients run the handshake again on demand. With WPA2-Personal, the only control left is how hard the
passphrase is to guess. `summer2024` and `correcthorsebatterystaple7Q` give the same handshake; only
one is in a list. Use a long, unpredictable passphrase, and move to WPA3-SAE with PMF.

Everyone sharing one key has a second cost. Anyone who has the passphrase — a former employee, a
guest who was told it once — can decrypt others' sessions after capturing their handshakes, because
the PSK is the root of every client's keys. The next lab replaces the shared secret with WPA3
(Wi-Fi Protected Access 3) and its per-session exchange, which removes the offline guessing entirely.

## Further consideration

- A long passphrase defeats a *word list*. What stops someone simply trying every possible
  string? Work out roughly how the number of possibilities grows with length, and why 8 random
  characters is already a very different problem from a dictionary word.
- PMF stops forged disconnects. Which everyday events (morning arrivals, a device waking from
  sleep) put a fresh handshake on the air anyway, and why does that make the passphrase, or SAE, the
  real control?
- WPA2-Personal gives every device the same key. List the operational problems that creates for an
  office when someone leaves, separate from the guessing weakness.

## Reference

- [IEEE Std 802.11-2024](https://standards.ieee.org/ieee/802.11/10548/), the current Wi-Fi standard, which supersedes 802.11-2020; its page links the IEEE GET Program for access: the four-way handshake, PTK and GTK derivation and the EAPOL-Key frames (security clause)
- [hostapd.conf, the annotated example configuration](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf): `wpa_passphrase` (8 to 63 characters, converted to the PSK with the SSID), `wpa_key_mgmt=WPA-PSK`, `rsn_pairwise`, `ieee80211w`
- [wpa_passphrase.c in the hostap source](https://w1.fi/cgit/hostap/plain/wpa_supplicant/wpa_passphrase.c): the passphrase-to-PSK derivation, `pbkdf2_sha1(passphrase, ssid, …, 4096, psk, 32)`: PBKDF2-SHA1, the SSID as salt, 4096 iterations, a 32-byte key
- [Wi-Fi Alliance, Security](https://www.wi-fi.org/discover-wi-fi/security): WPA2 and WPA3, and PMF required in WPA3
- [KRACK attacks](https://www.krackattacks.com/): the 2017 key-reinstallation weakness in the four-way handshake, fixed by patching clients and access points
- [NIST SP 800-153, Guidelines for Securing Wireless Local Area Networks (2012)](https://csrc.nist.gov/pubs/sp/800/153/final): WLAN security configuration and monitoring
- Measured in this lab (hostapd/wpa_supplicant 2.10 on mac80211_hwsim, aircrack-ng 1.7, 2026-12-21): the guessing times for `summer2024` and `correcthorsebatterystaple7Q` against one recorded handshake.
