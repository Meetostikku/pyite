# Finding rogue access points

## Introduction

**What a rogue access point is.** A rogue access point (AP) is any AP on or near your network that
you did not approve. It may copy your network's name to lure devices, or it may be a cheap AP that
someone plugged into a wall socket so they could use their phone.

Why does an unapproved AP matter so much? A firewall guards the door between your network and the outside. A rogue AP on
your local area network (LAN) is a second door *behind* it: the US National Institute of Standards and Technology (NIST) calls it a backdoor into the
wired network that bypasses the firewall ([Special Publication (SP) 800-153 §3.1.1](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-153.pdf)). The person who
plugged it in usually meant no harm, and the effect is the same.

**How the gap is closed.** Wi-Fi itself can't stop anyone from putting an AP on the air, so the
defense is to watch the air and the wires. NIST's guidelines for securing wireless networks, SP 800-153
from 2012, describe
sensors that listen for access points and the things a monitoring system should detect
([SP 800-153 §3.2 and §3.3](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-153.pdf)).
This lab builds such a sensor, compares what it hears with a list of the APs you approved, and then
finds a rogue on the wired side and shuts it off.

**Where this lab fits.** This lab of the Wireless security module stands on its own, after the Personal
and Enterprise series. `wifi-enterprise-evil-twin` shows the same threat from the client's side, where
the laptop refuses the twin; here you find it from the network's side.

## Scenario

Your company runs one wireless network, `pyite-corp`. But the airwaves are open to anyone: an attacker
can broadcast your network name, its Service Set Identifier (SSID), from their own access point (an evil twin), and a well-meaning employee can
plug a cheap open access point into a wall socket so they can use their phone — bridging the whole
corporate local area network (LAN) to anyone in the parking lot.

In this lab you build a small **wireless intrusion detection system
(WIDS)** sensor, teach it which access points are yours, and catch three things that should not be on
your network. The radios are simulated and every one is heard at the same strength, so you will rely on
what the APs *say* about themselves, not on how loud they are.

| Node | Role | Notes |
|---|---|---|
| ap1 | the authorized AP | `pyite-corp`, Wi-Fi Protected Access 2 (WPA2), channel 6 |
| sensor | the WIDS | scans the air (wlan0) and captures frames (mon0) |
| attacker | evil twin / deauth | `pyite-corp` open, channel 11 |
| rogue | LAN-side rogue | open `free-wifi`, wired into sw1 |
| sw1 | the LAN switch | the rogue is on port eth2 |

## Before you start

- From the primer: beacons, a network's name and the access point's radio address, channels, and monitor mode.
- How an Ethernet switch learns which device address is on which port.
- Helpful, not required: the evil-twin lab, which shows the same threat from the client's side.

## Concepts for this lab

**What a rogue AP is, and the kinds.** A rogue access point is any AP on or near your network that you
did not approve. Three kinds matter here:

- An **evil twin** copies your SSID to lure clients (you met one in `wifi-enterprise-evil-twin`). It
  need not touch your LAN at all; it lives in the air.
- A **LAN-side rogue** is an unsanctioned AP someone plugged into your wired network. It may advertise a
  completely different SSID, but because it is bridged onto your LAN, anyone who joins it is *inside*
  your network, past the firewall.
- A **security downgrade** is an AP offering your SSID with weaker (or no) security, hoping clients join
  it in the clear.

**How a WIDS tells friend from foe.** Every AP announces itself in beacon frames with four facts a
sensor can read by scanning:

- its **Basic Service Set Identifier (BSSID)**, the Media Access Control (MAC) address of its radio. This is the
  identity your allowlist is keyed on, although it can be forged too;
- its **SSID**, the network name, which anyone can copy;
- its **channel**;
- its **security**: open, WPA2 or Wi-Fi Protected Access 3 (WPA3), read from the beacon's Robust Security Network
  (RSN) information element.

A WIDS keeps an **allowlist** of the BSSIDs you approved and compares every AP it hears against it:

- an unknown BSSID advertising *your* SSID → an evil twin;
- one of *your* BSSIDs now advertising weaker security → a downgrade;
- an unknown open SSID → a rogue to investigate, especially if it is also on your LAN.

Signal strength is deliberately *not* on that list. A twin can be made louder than the real AP, so "the
strong one is real" is exactly backwards. BSSID and security are what you compare.

**What the comparison can't prove.** Every one of those facts comes from the AP's own beacon, which nobody signs. An 802.11
sender reports its own address, and early 802.11 had no way to check it
([Bellardo and Savage 2003, §3.1](https://www.usenix.org/conference/12th-usenix-security-symposium/80211-denial-service-attacks-real-vulnerabilities-and)). So a mismatch proves something is wrong, but a match does *not* prove
that all is well: a careful twin copies the BSSID as well.

The allowlist catches careless attackers and honest employees, which is a lot. For the rest
you need a second kind of evidence, such as the wired side, a BSSID heard in two places at once, or a sensor
that spots a device using another's identity, which NIST lists among the things a monitoring system
should detect ([NIST SP 800-153 §3.3](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-153.pdf)).

**What a sensor costs and can't see.** A dedicated sensor is often completely passive: it only listens. Fixed ones
depend on your infrastructure for power and wired access. Many APs can also do some of the work as a secondary function
([NIST SP 800-153 §3.2](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-153.pdf)). Sensors only sample the traffic they are in range of, and someone who only listens sends nothing for them to hear. A clean report means that nobody was *transmitting* where and when you looked.

**The wired side.** The air tells you a rogue *exists*; it does not tell you *where* it is plugged in.
For that you use the switch. An access point bridged to the LAN shows up in the switch's **MAC address
table** (you met this in `switching-mac`): the port it is on learns the rogue's MAC — and often several
MACs at once, because every device behind the rogue is learned on that one port. Find the port, and you
have found the wall socket.

Signal strength does have a use here, as a measuring tape rather than a proof of identity. Several sensors that hear the
same transmitter can estimate how far away it is from each of them, and so where it is
([NIST SP 800-153 §3.3](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-153.pdf)). For a twin that never touches your wires, that is how you find the room it is in. These simulated radios
all hear each other equally well, so you can't try it in this lab.

**Containment is limited by law.** The tempting response — have your APs flood deauthentication frames
at the rogue to knock its clients off — is a form of **jamming** (the regulator's own term is *Wi-Fi blocking*), and it is restricted.

In the United States the
Federal Communications Commission (FCC) penalized a hotel operator for doing this to its own guests in 2014, and then
warned every commercial operator not to do the same ([FCC, 2015](https://docs.fcc.gov/public/attachments/DA-15-113A1.pdf)).
Both rest on Section 333 of the Communications Act, not on a rule about hotels, so check with a lawyer before you turn on
any product's automatic containment.

The lawful containment for a LAN-side rogue is to shut the switch port it is on, which is
what you will do. Containing a twin that never touches your LAN is a matter of locating it physically
and of making clients refuse it (the certificate checks from the enterprise labs).

<details class="deeper"><summary>Going deeper: the hotel case behind the warning</summary>

In October 2014 Marriott agreed to pay
$600,000 because staff at its Gaylord Opryland hotel in Nashville had used a Wi-Fi monitoring system to disconnect
guests' personal hotspots ([FCC, 2014](https://docs.fcc.gov/public/attachments/DOC-329743A1.pdf)). The FCC's warning to every commercial
operator followed in January 2015 ([FCC, 2015](https://docs.fcc.gov/public/attachments/DA-15-113A1.pdf)).

</details>

## Part 1 — Build the sensor and the allowlist

A WIDS is only as good as its list of what is authorized. Start from a clean baseline — only the
corporate AP on the air — and record it.

```show
title: Three access points, three BSSIDs — only one is yours
text: The sensor reads each AP's BSSID, SSID and security and checks them against the allowlist.
simplifies: Three APs and one sensor; a real site has many APs and the sensor sweeps every channel on a timer.
stage:
  nodes:
    s: {at: [60, 130], label: sensor}
    ap: {at: [360, 40], label: "ap1 (yours)"}
    tw: {at: [360, 140], kind: host, label: "twin"}
    rg: {at: [360, 240], kind: host, label: "rogue"}
  links:
    - s-ap
    - s-tw
    - s-rg
simulate:
- caption: "ap1's beacon: BSSID on the allowlist, SSID pyite-corp, WPA2 — authorized."
  send:
    - {from: ap, to: s, label: "beacon pyite-corp WPA2", color: "#2b8a3e", pdu: {proto: "802.11 Beacon", BSSID: "02:…:a (allowed)", SSID: pyite-corp, Privacy: WPA2}}
  ports: {s:ap: {text: "OK", tone: ok}}
- caption: "The twin's beacon — same SSID, but an unknown BSSID and no security. Evil twin."
  send:
    - {from: tw, to: s, label: "beacon pyite-corp OPEN", color: "#c92a2a", pdu: {proto: "802.11 Beacon", BSSID: "02:…:e (unknown)", SSID: pyite-corp, Privacy: OPEN}}
  ports: {s:tw: {text: "ALERT twin", tone: bad}}
- caption: "The rogue's beacon — an unknown open SSID. A rogue to locate, and it is on the LAN."
  send:
    - {from: rg, to: s, label: "beacon free-wifi OPEN", color: "#c92a2a", pdu: {proto: "802.11 Beacon", BSSID: "02:…:f (unknown)", SSID: free-wifi, Privacy: OPEN}}
  ports: {s:rg: {text: "ALERT rogue", tone: bad}}
```

**Task 1.** On the sensor, write the allowlist `/root/wids/authorised.yaml` from a baseline scan, and on
sw1 record the known LAN devices. Apply the Task 1 solution, which scans, picks the WPA2 `pyite-corp` AP
as authorized, and saves its BSSID. (It reads the BSSID from the running AP — the platform assigns each
radio its MAC, so you never hard-code it.)

**Observe.** Run **sensor: scan and classify the air**. With only ap1 up you should see one line:
`OK authorised: … pyite-corp (WPA2)`. The sensor now knows your one AP; anything else is suspect.

```quiz
question: "Why does the WIDS compare an AP's BSSID, rather than its SSID or signal strength, with its list?"
choices:
  - text: "The SSID is unique to each AP"
    why: "The SSID is just a name; any AP can broadcast any SSID, which is how a twin works."
  - text: "The BSSID is what the allowlist is keyed on, so an AP whose BSSID is not on it raises an alarm"
    correct: true
    why: "A copied SSID or a strong signal raises no alarm; an unlisted BSSID does. A match is not proof, though: a careful attacker can forge the BSSID too."
  - text: "A stronger signal always means the real AP"
    why: "A twin can be made louder; signal strength is exactly the wrong thing to trust."
```

## Part 2 — Catch the twin and the rogue

Now put the two airborne threats up and let the sensor classify them.

```show
title: One scan, two alerts
text: With the allowlist in place, the twin and the rogue each trip a different rule.
simplifies: The sensor sweeps channels on a timer; here it classifies what a single sweep heard.
stage:
  nodes:
    s: {at: [60, 130], label: sensor}
    tw: {at: [420, 50], kind: host, label: twin}
    rg: {at: [420, 210], kind: host, label: rogue}
  links:
    - s-tw
    - s-rg
simulate:
  - caption: "The twin: corporate SSID from an unknown BSSID, and open where you run WPA2."
    send:
      - {from: tw, to: s, label: "pyite-corp OPEN", color: "#c92a2a"}
    ports: {s:tw: {text: "ALERT twin", tone: bad}}
  - caption: "The rogue: an unknown open SSID — and the wired side will show it is on the LAN."
    send:
      - {from: rg, to: s, label: "free-wifi OPEN", color: "#c92a2a"}
    ports: {s:rg: {text: "ALERT rogue", tone: bad}}
```

**Run the defense tests.** From **Tests**, run **Defense test: a look-alike pyite-corp appears** (attacker) and **Defense test: an unapproved AP joins the LAN**
(rogue). Then run **sensor: scan and classify the air** again.

**Observe.** The sensor now prints, alongside the authorized line:
`ALERT evil-twin: unknown … advertises corporate SSID pyite-corp and weak security (OPEN)` and
`ALERT rogue-open: unknown … "free-wifi"`. The twin triggers on both counts: your SSID from a BSSID you
never approved, and security weaker than your real network. The rogue triggers because it is an unknown
open network. Neither is distinguishable by signal — both are heard at the same −30 dBm as ap1.

```quiz
question: "The evil twin copies pyite-corp exactly. What in its beacon still gives it away to the WIDS?"
choices:
  - text: "Its SSID is slightly misspelled"
    why: "It copied the SSID exactly; the WIDS cannot rely on a typo."
  - text: "Its BSSID is not on the allowlist, and its security is weaker than the real network's"
    correct: true
    why: "The radio's MAC is not one you approved, and OPEN where you run WPA2 is a second red flag."
  - text: "It transmits on the same channel as ap1"
    why: "The twin is on channel 11, ap1 on 6; in any case channel alone does not identify a rogue."
```

## Part 3 — Locate the LAN rogue and shut it off

The air told you a rogue called `free-wifi` exists. The switch tells you where it is plugged in.

```show
title: The air says a rogue exists; the switch says where
text: The MAC address table ties the rogue's radio to one physical port, which you then shut.
simplifies: The switch learns many MACs; here we follow the one unknown MAC the rogue brought onto eth2.
stage:
  nodes:
    rg: {at: [60, 130], kind: host, label: rogue}
    sw: {at: [340, 130], label: sw1}
    up: {at: [620, 130], kind: server, label: LAN}
  links:
    - rg-sw
    - sw-up
simulate:
  - caption: "The rogue bridges clients onto the LAN; its unknown MAC is learned on port eth2."
    send:
      - {from: rg, to: sw, label: "unknown MAC", color: "#c92a2a"}
      - {from: sw, to: up, label: "onto the LAN", color: "#c92a2a"}
    ports: {sw:rg: {text: "eth2 learns it", tone: bad}}
  - caption: "You shut eth2. The rogue is off the wire; the airborne twin is untouched, by design."
    ports: {sw:rg: {text: "eth2 down", tone: ok}}
```

**Find it.** Run **sw1: MAC table and unknown devices**. The rogue's MAC appears on port **eth2**, and
it is not on the known-good list you saved in Task 1 — the WIDS flags it as `unknown-mac on eth2`. That
is the wall socket.

**Task 2.** On sw1, take port eth2 down. Apply the Task 2 solution (`ip link set eth2 down`).

**Observe.** Run the wired-side check again: the unknown MAC is gone and the rogue no longer bridges to
the LAN. You contained it the lawful way — at the port — without jamming the air. The over-the-air twin
is still there (it never touched your LAN), which is the right outcome: you cannot lawfully jam it, so
you locate it physically and rely on clients refusing it.

```quiz
question: "You shut port eth2 and the free-wifi rogue is off the LAN, but the evil twin is still on the air. Why not stop the twin the same way?"
choices:
  - text: "The twin is not plugged into any of your switch ports, so there is no port to shut"
    correct: true
    why: "A twin lives in the air; your switch has no link to it. You locate it and make clients reject it."
  - text: "The twin is on an allowlisted port"
    why: "The twin is not on your wired network at all; it is not in the MAC table."
  - text: "Shutting a port also disables Wi-Fi"
    why: "Shutting eth2 only disconnects that wired port; it has no effect on the twin's own radio."
```

## Summary

- You built a sensor with an allowlist, caught an evil twin and an open rogue on the air, found the rogue's switch port and shut it.
- A rogue on your LAN is a second door behind the firewall. An evil twin need not touch your LAN at all.
- The sensor compares each access point's BSSID, SSID, channel and security with what you approved. Signal strength is not evidence of identity.
- A mismatch proves something is wrong. A match doesn't prove all is well, because a beacon isn't signed and a BSSID can be forged.
- The air tells you that a rogue exists. The switch's MAC address table tells you which port it is on.
- Shutting the switch port is lawful containment. Knocking clients off with deauthentication frames is restricted by law.
- A twin that never touches your wires has no port to shut: locate it, and make clients refuse it.
- A sensor hears only what transmits in its range, on the channel it is listening to.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Rogue access point | Any access point on or near your network that you did not approve | Concepts for this lab |
| Evil twin | A rogue that copies your SSID to lure clients | Concepts for this lab |
| LAN-side rogue | An unapproved access point plugged into your wired network | Concepts for this lab |
| Security downgrade | Your SSID offered with weaker or no security | Concepts for this lab |
| WIDS | Wireless intrusion detection system: sensors that compare what is on the air with what you approved | Concepts for this lab |
| Allowlist | The list of BSSIDs you approved | Concepts for this lab |
| MAC address table | The switch's record of which MAC address it learned on which port | Concepts for this lab |
| Containment | Cutting a rogue off, here by shutting its switch port | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check wifi-rogue
```

## Security lens

- Rogue detection rests on BSSID, SSID, channel and security — never signal strength, which an attacker
  controls. Keep the allowlist current: every new AP you deploy must be added, or the WIDS cries wolf.
- The air finds *that* a rogue exists; the switch's MAC table finds *where* a LAN-side one is. An AP on
  a port usually shows several MACs at once — a useful tell. See it: **sw1: MAC table and unknown
  devices**.
- Containment is legally constrained: shutting the rogue's switch port is lawful; jamming a neighbor's
  AP with deauthentication frames is not (the fold "the hotel case behind the warning" in Concepts has the FCC's 2014 case). Protected Management Frames also
  make the deauth trick fail against modern clients.
- A deauthentication burst is itself a sign of an attack in progress; a monitor sensor can count it (run
  **Defense test: a burst of disconnect frames**, then **sensor: count deauth frames**). Alert on it, but do not
  answer it in kind.

## Further consideration

1. Your allowlist is by BSSID, and BSSIDs are easy for an attacker to *spoof* in a beacon. What extra
   evidence (timing, information-element fingerprints, the wired side) would let you catch a twin that
   copies not just your SSID but one of your real BSSIDs?
2. A WIDS that scans on a timer can miss a twin that appears only briefly, and a sensor on one channel
   misses other channels while it listens. How would you place and schedule sensors across a building so
   that a short-lived rogue on any channel is still seen, without needing a sensor per channel per room?

## Reference

- [IEEE 802.11 overview](https://www.ieee802.org/11/): beacon frames, BSSID, SSID and the RSN element (Concepts).
- [NIST SP 800-153](https://csrc.nist.gov/pubs/sp/800/153/final): WLAN security, rogue AP detection and the wired-side check (Concepts, Part 3).
- [FCC Enforcement Advisory on Wi-Fi blocking (2015, DA 15-113)](https://docs.fcc.gov/public/attachments/DA-15-113A1.pdf): why jamming a rogue or personal hotspot is unlawful (Security lens).
- [aircrack-ng documentation](https://www.aircrack-ng.org/documentation.html): monitor-mode capture of management frames (Part 3).
- [iw documentation](https://wireless.wiki.kernel.org/en/users/documentation/iw): scanning and reading BSS information (Part 1).
- [NIST SP 800-153, full text](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-153.pdf): §3.1.1 (rogue APs as a backdoor), §3.2 (sensors), §3.3 (what to detect, locating by signal) (Concepts).
- Bellardo and Savage, ["802.11 Denial-of-Service Attacks: Real Vulnerabilities and Practical Solutions"](https://www.usenix.org/conference/12th-usenix-security-symposium/80211-denial-service-attacks-real-vulnerabilities-and), USENIX Security Symposium 2003: §3.1, 802.11 addresses are self-reported (Concepts).
- [FCC news release, 3 October 2014](https://docs.fcc.gov/public/attachments/DOC-329743A1.pdf): Marriott to pay $600,000 over Wi-Fi blocking (Concepts).
- [FCC Enforcement Advisory No. 2015-01, 27 January 2015](https://docs.fcc.gov/public/attachments/DA-15-113A1.pdf): Wi-Fi blocking is prohibited, under Section 333 of the Communications Act (Concepts).
