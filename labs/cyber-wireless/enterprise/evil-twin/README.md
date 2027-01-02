# The evil twin

## Introduction

**Where the last lab left off.** In `wifi-enterprise-peap` alice logged in with Protected EAP (PEAP),
the Extensible Authentication Protocol (EAP) method that runs her password check inside an encrypted
tunnel to the Remote Authentication Dial-In User Service (RADIUS) server. It worked, but her laptop
never checked *which* server it had built the tunnel to.

**What an evil twin is, and how the gap is closed.** An evil twin is an access point that copies a
real network's name, the Service Set Identifier (SSID), so that devices and people take it for the
genuine one. On an enterprise network the danger is that a laptop which accepts any server will send
its login to the twin. The fix is entirely on the client: the laptop checks who issued the server's
certificate and the name written in it, and refuses a server that fails either check. This lab shows
a laptop without that check, then turns the check on and watches the twin get refused.

**Where it came from.** The authors of PEAP version 2 saw this coming. Their 2004 draft has an optional mode in which the client doesn't validate the server's
certificate, and advises against it, because an attacker in the middle could capture the exchange and
guess against it ([PEAPv2 draft, §1](https://www.ietf.org/archive/id/draft-josefsson-pppext-eap-tls-eap-10.txt)).

**Where this lab fits.** This is the second lab of the Enterprise series, after `wifi-enterprise-peap`.
`wifi-enterprise-eap-tls` comes next and removes the password altogether. `wifi-rogue` looks at the same
threat from the other side, with a sensor that watches the air for access points nobody approved.

## Scenario

alice logs in to `pyite-ent` with Protected EAP (PEAP), and it works — but in the last lab her laptop never checked
*who* it was talking to. It trusted whatever server answered. An attacker two desks away now puts a
second access point on the air with the same network name, the Service Set Identifier (SSID) `pyite-ent`, and its own authentication server. In
this lab a one-click defense test puts that fake access point on the air. You see alice's laptop
send it a login attempt, and then turn on the one setting that makes her laptop refuse it.

| Node | Role | Notes |
|---|---|---|
| laptop1 | alice's laptop (the victim) | PEAP, carried from the peap lab; no server check yet |
| attacker | the evil twin | same SSID, channel 1, its own self-signed server certificate |
| ap1 | the real AP | channel 6 |
| radius | the real server | unchanged |

## Before you start

- The previous lab, WPA2-Enterprise with PEAP: the three 802.1X roles, PEAP's two phases, and why its
  password method needs the tunnel around it.
- From the primer: an SSID is a name anyone can copy, and a client finds networks by their beacons.
- What a certificate is: a name and a public key, signed by an issuer. A *self-signed* one is signed only by itself.

## Concepts for this lab

**What an evil twin is.** A twin is a rogue access point that copies a real network's SSID so that
devices and people treat it as the genuine one. On a *personal* (pre-shared key, PSK) network a twin is limited: it
cannot complete the 4-way handshake without the passphrase. On an *enterprise* network the twin does
not need the password — it runs its **own** EAP (Extensible Authentication Protocol) server and simply *asks* the client to authenticate.
If the client answers, the twin learns everything the client sends.

Why is this possible at all? Nothing in a network's announcement is proof. Beacons are sent without
authentication, so anyone can send one with any name ([Vanhoef and Ronen 2020, §2.4](https://papers.mathyvanhoef.com/dragonblood.pdf)). On a personal network
the shared passphrase makes up for that, because the handshake makes *both* sides show they know it. An
enterprise network has no shared passphrase, so the network's proof has to come from somewhere else: the server's certificate.

**Why PEAP can be turned against you.** Recall PEAP's two phases from the last lab:

1. The server shows a Transport Layer Security (TLS) certificate, and the client builds a tunnel to it.
2. The client proves its password *inside* the tunnel with MSCHAPv2, the Microsoft Challenge-Handshake
   Authentication Protocol version 2 (Request for Comments (RFC) 2759).

The tunnel protects MSCHAPv2 from an eavesdropper — but only if the
client built the tunnel to the **right** server. If the client accepts *any* certificate, it will
happily build the tunnel to the attacker and send the MSCHAPv2 exchange straight to them. A collected
MSCHAPv2 exchange can then be attacked offline, by guessing, to recover alice's password.

How much that is worth depends on the password. MSCHAPv2 is only as strong as the
password behind it, as an analysis had shown in 1999 ([Schneier, Mudge and Wagner 1999](https://www.schneier.com/wp-content/uploads/2015/12/paper-pptpv2.pdf)). So the damage
goes past Wi-Fi: a staff password usually opens much more than the wireless network.

**The only defense is on the client.** Nothing the real server or the network does can stop this. The
server is not even involved — the client talks to the twin. The fix is to make the client refuse a
server it cannot verify:

- `ca_cert` pins the issuer: the server's certificate must be signed by the lab certificate authority (CA). The twin's
  certificate is self-signed, so it fails this check.
- `domain_suffix_match` pins the name: the server name in the certificate must end in `radius.lab`.

You need both, because each answers a different question. The issuer check alone accepts *any* certificate that CA has
ever signed, including one for another server. The name check alone accepts a certificate anyone could have written.
The name is compared one label at a time, so a name that merely ends in the same letters
doesn't pass, but a subdomain does. The supplicant looks first at the names in the certificate's Subject Alternative
Name field, and at the older common name only if there are none ([wpa_supplicant.conf](https://android.googlesource.com/platform/external/wpa_supplicant_8/+/refs/heads/main/wpa_supplicant/wpa_supplicant.conf)).

Why isn't this simply the default? wpa_supplicant's documentation says that without a configured CA the
server's certificate is not verified, and calls that insecure ([wpa_supplicant.conf](https://android.googlesource.com/platform/external/wpa_supplicant_8/+/refs/heads/main/wpa_supplicant/wpa_supplicant.conf)). The software can't know which CA is
yours. Someone has to tell it, on every device, and that is the real cost of PEAP.

**Two honest caveats about this lab.**

- The radios are simulated and every radio is heard at the same strength, so the twin cannot be "louder" to
  lure a device. A real attacker often sends deauthentication (forged disconnect) frames to knock clients off
  the real AP, but this network uses Protected Management Frames (PMF, `ieee80211w`), which makes them fail.
  The twin here wins by being reachable when the client goes looking.
- You will drive alice's laptop onto the twin's channel deliberately. Think of it as the moment a roaming
  laptop, or a user picking the network from a list, lands on the twin.

## Part 1 — A laptop that doesn't check the server

The defense test puts a fake access point on the air. It advertises `pyite-ent` on channel 1, answers
logins itself, and presents a self-signed certificate.

```show
title: A laptop that does not check the certificate sends its login to the fake AP
text: The twin offers any certificate; alice's laptop accepts it, builds the tunnel to the fake AP, and sends a login attempt.
simplifies: The TLS handshake is one step; what the login attempt contains is left out.
stage:
  nodes:
    sta: {at: [60, 120], kind: host, label: laptop1 (alice)}
    twin: {at: [520, 120], kind: server, label: "attacker (twin)"}
  links:
    - {sta-twin: pyite-ent}
simulate:
- caption: The twin answers for pyite-ent and offers its self-signed certificate claiming to be radius.lab.
  send:
    - {from: twin, to: sta, label: "TLS: cert CN=radius.lab (self-signed)", color: "#c92a2a", pdu: {proto: "TLS Certificate", Subject: "CN=radius.lab", Issuer: "self (not the lab CA)"}}
- caption: alice's laptop does not check the issuer, so it accepts the certificate and builds the tunnel — to the attacker.
  send:
    - {from: sta, to: twin, label: "TLS tunnel established", color: "#e8590c"}
- caption: Inside the tunnel the laptop sends alice's identity and her MSCHAPv2 login attempt. The fake AP keeps both.
  send:
    - {from: sta, to: twin, label: "identity: alice", color: "#c92a2a"}
    - {from: sta, to: twin, label: "MSCHAPv2 login attempt", color: "#c92a2a"}
- caption: The fake AP collected a login attempt from alice, which can be attacked offline. No alarm sounded anywhere.
  send: []
  ports: {twin:sta: {text: "captured", tone: bad}}
```

**Run it.** From the **Tests** panel, run **Defense test: a look-alike pyite-ent appears**. Then run
**alice tries the twin** to send alice's laptop to the twin's channel, and finally **fake AP: did it
collect a login attempt?**

**Observe.** It reports that the fake AP collected a login attempt from `alice`. Notice what did
*not* happen: the real server logged nothing, because it was never contacted. An evil twin is invisible
to the servers you run.

```quiz
question: "The twin never knew alice's password, yet it collected her MSCHAPv2 login attempt. How?"
choices:
  - text: "It cracked the TLS tunnel in real time"
    why: "It did not need to: the laptop built the tunnel to the twin itself, so the twin saw the inside."
  - text: "alice's laptop built the PEAP tunnel to the twin and sent the response inside it"
    correct: true
    why: "Because the laptop did not verify the certificate, it trusted the twin and tunneled its credentials to it."
  - text: "The twin read the response off the real AP's channel"
    why: "The exchange went to the twin directly; the real AP was not involved at all."
```

## Part 2 — Make the laptop check the server

The fix is two lines in alice's supplicant config. With them, the laptop verifies the certificate
*before* it sends anything secret, and the twin's self-signed certificate fails.

```show
title: With the certificate check on, the tunnel is never built to the twin
text: The laptop rejects the twin's certificate in phase 1, before any password proof exists.
simplifies: Shows only the certificate decision; the real AP's successful login is unchanged.
stage:
  nodes:
    sta: {at: [60, 120], kind: host, label: laptop1 (alice)}
    twin: {at: [520, 120], kind: server, label: "attacker (twin)"}
  links:
    - {sta-twin: pyite-ent}
simulate:
- caption: The twin offers its self-signed certificate again.
  send:
    - {from: twin, to: sta, label: "TLS: cert CN=radius.lab (self-signed)", color: "#c92a2a"}
- caption: ca_cert says the issuer must be the lab CA. It is not. The laptop stops here.
  send:
    - {from: sta, to: twin, label: "TLS alert: unknown CA", color: "#2b8a3e", drop: "issuer not the lab CA"}
  ports: {sta:twin: {text: "refused", tone: ok}}
- caption: No tunnel, no MSCHAPv2. The attacker gets nothing.
  send: []
```

**Task 1.** On laptop1, add `ca_cert="/etc/ssl/lab/ca.pem"` and `domain_suffix_match="radius.lab"` to
alice's network block and re-associate. Apply the solution, or edit
`/etc/wpa_supplicant/wpa.conf` yourself. The lab CA's certificate is already at `/etc/ssl/lab/ca.pem`.

**Observe.** Run **alice tries the twin** again: it now reports `RESULT refused-twin` and
`CERTCHECK rejected`, and **fake AP: did it collect a login attempt?** reports nothing new — the laptop walked away during
the certificate check. alice still logs in to the real AP normally, because the real server's
certificate *is* signed by the lab CA and *does* end in `radius.lab`.

The attack did not change; the client did. This is the central lesson of enterprise Wi-Fi security:
the server's certificate is only a defense if every client is configured to require it. One laptop
with the check turned off is one laptop a fake AP can collect a login from.

```quiz
question: "After the fix, alice refuses the twin but still joins the real AP. What makes the difference?"
choices:
  - text: "The real AP is on a different channel"
    why: "The channel does not decide trust; the laptop would reject a twin on any channel now."
  - text: "The real server's certificate is signed by the lab CA and named radius.lab; the twin's is not"
    correct: true
    why: "ca_cert and domain_suffix_match pass for the real server and fail for the self-signed twin."
  - text: "The twin uses a weaker cipher"
    why: "The rejection happens at certificate verification, before any cipher matters."
```

## Summary

- You put a look-alike network on the air, saw alice's laptop send it a login attempt, and then made the laptop refuse it.
- On an enterprise network a twin needs no password. It runs its own EAP server and asks the client to log in.
- PEAP's tunnel protects the password proof only if it leads to the right server. A client that accepts any certificate builds the tunnel to the attacker.
- The real servers see nothing during the attack, because nobody contacts them.
- The defense is on the client: pin the issuer and pin the server's name. You need both, because each answers a different question.
- Without a configured CA the client's software doesn't verify the server at all, so someone has to set it on every device.
- One laptop with the check turned off is one laptop a fake access point can collect a login from.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Evil twin | A rogue access point that copies a real network's SSID | Concepts for this lab |
| Self-signed certificate | A certificate signed only by itself, not by an authority the client trusts | Before you start |
| Pinning the issuer | Accepting only a server certificate signed by the CA you named | Concepts for this lab |
| Pinning the name | Accepting only a certificate whose server name matches the one you set | Concepts for this lab |
| Login attempt | The identity and MSCHAPv2 exchange the fake access point collects | Part 1 — A laptop that doesn't check the server |
| Defense test | The lab's one-click button that puts the fake access point on the air | Part 1 — A laptop that doesn't check the server |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check wifi-enterprise-evil-twin
```

## Security lens

- An evil twin on an enterprise network needs no password: it runs its own EAP server and collects
  whatever the client sends. The real servers see nothing, so you cannot detect it from your logs —
  you detect the rogue AP itself (`wifi-rogue`).
- The defense lives entirely on the client: `ca_cert` (pin the issuer) and `domain_suffix_match` (pin
  the name). Push them by device policy; never leave it to the user to tick a box.
- MSCHAPv2 inside PEAP is only as safe as the tunnel's endpoint. If you cannot guarantee every client
  verifies the server, move to EAP-TLS (`wifi-enterprise-eap-tls`), where there is no password to
  capture at all.
- Protected Management Frames (`ieee80211w`) stop the forged-deauth trick an attacker would otherwise
  use to herd clients to the twin. Require PMF on enterprise SSIDs.

## Further consideration

1. `domain_suffix_match` checks the certificate's name, and `ca_cert` checks its issuer. An attacker
   who somehow obtained a certificate for `radius.lab` signed by a CA your laptops already trust would
   defeat both. What would you change so that only *your* server's certificate is accepted, not any
   certificate your laptops' CA store happens to trust?
2. You detected nothing from the server side during the attack. If you ran a wireless sensor, what
   exactly would it look for to spot a twin, given that the twin copies your SSID perfectly and (here)
   is heard at the same strength as the real AP?

## Reference

- [RFC 2759](https://www.rfc-editor.org/rfc/rfc2759.html): MSCHAPv2 (Concepts, Part 1).
- [RFC 5216](https://www.rfc-editor.org/rfc/rfc5216.html): EAP-TLS, the certificate model PEAP's phase 1 reuses (Concepts).
- [wpa_supplicant.conf documentation](https://w1.fi/cgit/hostap/plain/wpa_supplicant/wpa_supplicant.conf): ca_cert, domain_suffix_match, ieee80211w (Part 2).
- [NIST SP 800-153](https://csrc.nist.gov/pubs/sp/800/153/final): WLAN security, rogue AP risk (Security lens).
- Vanhoef and Ronen, ["Dragonblood: Analyzing the Dragonfly Handshake of WPA3 and EAP-pwd"](https://papers.mathyvanhoef.com/dragonblood.pdf), IEEE Symposium on Security and Privacy 2020: §2.4, beacons are not authenticated (Concepts).
- Palekar and others, ["Protected EAP Protocol (PEAP) Version 2"](https://www.ietf.org/archive/id/draft-josefsson-pppext-eap-tls-eap-10.txt), Internet-Draft, 2004, expired: what happens without certificate validation (Introduction).
- Schneier, Mudge and Wagner, ["Cryptanalysis of Microsoft's PPTP Authentication Extensions (MS-CHAPv2)"](https://www.schneier.com/wp-content/uploads/2015/12/paper-pptpv2.pdf), 1999 (Concepts).
- [wpa_supplicant.conf, in Android's copy of the source](https://android.googlesource.com/platform/external/wpa_supplicant_8/+/refs/heads/main/wpa_supplicant/wpa_supplicant.conf): how the CA and name checks behave (Concepts).
