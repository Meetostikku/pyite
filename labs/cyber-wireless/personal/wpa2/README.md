# WPA2-Personal and the captured handshake

## Scenario

A small office runs one Wi-Fi network, **pyite-staff**, protected with WPA2-Personal — Wi-Fi
Protected Access 2 (WPA2) in its shared-passphrase mode: everyone types the same passphrase. Two
laptops are on it, and behind the access point sit the gateway (`gw`) and a staff server (`srv1`).
Somewhere in range is an uninvited machine, `attacker`, with a radio in monitor mode and no
passphrase at all.

In this lab you join the network, watch the four-way handshake that WPA2 runs when a client
connects, capture that handshake off the air, and crack the passphrase offline. Then you fix the
real weakness — the passphrase itself — and show that the same attack now fails. Everything here
stays inside the lab's simulated radios; the frames never leave it.

The access point is deliberately a "dumb" AP: it bridges the Wi-Fi onto the wired local area network
(LAN) and is not the gateway. `gw` routes and hands out addresses by the Dynamic Host Configuration
Protocol (DHCP). That is how most real small networks are built, and it keeps the Wi-Fi security
separate from the routing.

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
simplifies: One client joining; the beacons, probe and open-system auth that come first are not drawn.
stage:
  nodes:
    ap: {at: [140, 130], label: ap1, kind: router}
    sta: {at: [520, 130], label: laptop1, kind: host}
  links:
    - {ap-sta: air}
simulate:
  - caption: "Message 1 of 4: the AP sends its random number, the ANonce."
    send: [{path: [ap, sta], label: "EAPOL 1 - ANonce", color: "#1c7ed6"}]
  - caption: "Message 2: the client sends its own number (SNonce) and a MIC. Both sides can now compute the PTK from PSK, both nonces and both MAC addresses."
    send: [{path: [sta, ap], label: "EAPOL 2 - SNonce+MIC", color: "#1c7ed6"}]
  - caption: "Message 3: the AP checks the MIC, confirms, and delivers the group key (GTK), protected under the new PTK."
    send: [{path: [ap, sta], label: "EAPOL 3 - GTK+MIC", color: "#2f9e44"}]
  - caption: "Message 4: the client acknowledges. From here traffic is encrypted with CCMP."
    send: [{path: [sta, ap], label: "EAPOL 4 - ack", color: "#2f9e44"}]
```

The important detail for the next Part: the PTK is derived from the PSK plus the two nonces plus the
two MAC (Media Access Control) addresses. The nonces and MAC addresses travel **in the clear**. The
MIC (Message Integrity Code) in message 2 is computed with the PTK. So anyone who captures the
handshake has every input to the PTK except the PSK — and the MIC to check a guess against.

## Part 2 — Capturing the handshake and cracking it

The passphrase on this network is `summer2024`. It is not written anywhere a client sends it, so you
might think it is safe. It is not, because of the handshake.

Run **sensor: watch the air for a handshake** in Tests. It puts the sensor's monitor radio into a
`tcpdump` that prints EAPOL frames. While it runs, reconnect a client (the attack below does this for
you) and you will see the four key frames go by. The card below shows the real frames this lab's
sensor records:

```show
title: The same handshake, captured off the air
text: The sensor's monitor radio (mon0) records every frame in range. Filtered to EAPOL, these are the handshake frames from this lab.
live: {link: sensor:mon0, filter: "ether proto 0x888e"}
```

Now the attack. Run **Capture and crack the staff passphrase** in Tests. This runs on `attacker`,
and the script `/root/crack-wifi.sh` is readable there. In order, it:

1. sniffs one beacon to learn the AP's BSSID — the Basic Service Set Identifier, which is the AP
   radio's MAC address (no passphrase needed; beacons are public);
2. forges a **broadcast deauthentication** frame from that BSSID. WPA2 without Protected Management
   Frames does not authenticate management frames, so every client believes it and disconnects;
3. captures on `mon0` while the clients immediately reconnect, recording their fresh handshakes;
4. runs `aircrack-ng` with a word list against the capture.

Because `summer2024` is an ordinary word in the list, the result is fast and blunt:

```
EAPOL frames captured: 160
KEY FOUND! [ summer2024 ]
```

aircrack-ng does offline what the client does online: for each candidate word it derives the PTK from
the captured nonces and MACs, computes the MIC over message 2, and compares it to the captured MIC.
A match is the passphrase. No traffic is sent to the network during the guessing — it is pure
computation against the captured file, so there is nothing to rate-limit or lock out. One captured
handshake is enough, and the deauthentication means the attacker does not even have to wait for a
client to reconnect on its own.

## Task 1 — Replace the weak passphrase

The fix is not a different protocol here (that is the next lab). WPA2-PSK's strength is entirely the
passphrase: the only unknown in the whole derivation. A word that appears in any list falls in under a
second. A long, unpredictable passphrase is not in any list and cannot be guessed in any useful time.

**Task 1.** Change the staff passphrase from `summer2024` to a long, unguessable one on the access
point and on both laptops, and reconnect the clients. (`labctl solve wifi-personal-wpa2 --task 1`
applies a worked solution: it sets `correcthorsebatterystaple7Q` on `ap1`, `laptop1` and `laptop2`,
reloads the AP and reconnects.)

Run **Capture and crack the staff passphrase** again. The attacker still captures a perfectly good
handshake — the deauthentication still works, nothing about the capture changed — but the word list
runs out:

```
EAPOL frames captured: 160
KEY NOT FOUND
RESULT: no key found in the word list
```

```show
title: Why the fix works, and what it does not fix
text: The same attack, the same capture. Only the passphrase's place in the search space changed.
simplifies: One capture; the attacker tries each word against the MIC in message 2.
stage:
  nodes:
    cap: {at: [140, 130], label: handshake, kind: router}
    atk: {at: [520, 130], label: attacker, kind: host}
  links:
    - {cap-atk: reads}
simulate:
  - caption: "Weak: summer2024 is in the word list, so a derived MIC matches almost at once."
    ports: {atk:cap: {text: "KEY FOUND", tone: bad}}
  - caption: "Strong: correcthorsebatterystaple7Q is in no list. The capture is still valid; the search just never finds it."
    ports: {atk:cap: {text: "no key", tone: ok}}
```

## Verify

```
labctl check wifi-personal-wpa2
```

The baseline checks confirm `laptop1` is still associated and still reaches `srv1` after the change.
The task check runs the capture-and-crack attack and passes only when it finds **no** key.

## Security lens

WPA2-Personal has one secret shared by everyone and never changed: the passphrase. The four-way
handshake is designed so the passphrase is never transmitted, but it leaks every *other* input to the
key derivation in the clear, and hands an attacker a MIC to test guesses against. That turns Wi-Fi
cracking into an **offline** problem, where defences like lockouts and rate limits do not apply, and
the attacker can force the handshake to happen on demand with a forged deauthentication. The only
thing standing between a passive listener and your traffic is how hard the passphrase is to guess.
`summer2024` and `correcthorsebatterystaple7Q` take the same handshake; only one survives the word
list. Length and unpredictability are the control.

Everyone sharing one key has a second cost. Anyone who has the passphrase — a former employee, a
guest who was told it once — can decrypt others' sessions after capturing their handshakes, because
the PSK is the root of every client's keys. The next lab replaces the shared secret with WPA3
(Wi-Fi Protected Access 3) and its per-session exchange, which removes the offline attack entirely.

## Further consideration

- A long passphrase defeats a *word list*. What stops an attacker simply trying every possible
  string? Work out roughly how the number of possibilities grows with length, and why 8 random
  characters is already a very different problem from a dictionary word.
- The attacker forced a reconnect with a deauthentication. What if it just waited? Which everyday
  events (morning arrivals, a device waking from sleep) hand it a handshake with no action at all?
- WPA2-Personal gives every device the same key. List the operational problems that creates for an
  office when someone leaves, separate from the cracking weakness.

## Reference

- IEEE Std 802.11-2020, Clause 12 (Security): the four-way handshake, PTK/GTK derivation, and the
  EAPOL-Key frames (public overview pages).
- Wi-Fi Alliance, WPA2 / WPA3 program pages (public): what WPA2-Personal is and its PSK model.
- `hostapd` and `wpa_supplicant` documentation and `hostapd.conf` comments (`wpa`, `wpa_key_mgmt`,
  `rsn_pairwise`, `wpa_passphrase`).
- `aircrack-ng` documentation: offline WPA/WPA2 handshake cracking with a word list.
- Measured in this lab (hostapd/wpa_supplicant 2.10, aircrack-ng 1.7 on mac80211_hwsim): `summer2024`
  recovered from a captured handshake; `correcthorsebatterystaple7Q` not found by the same word list.
