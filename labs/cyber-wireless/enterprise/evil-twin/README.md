# The evil twin

## Scenario

alice logs in to `pyite-ent` with Protected EAP (PEAP), and it works — but in the last lab her laptop never checked
*who* it was talking to. It trusted whatever server answered. An attacker two desks away now puts a
second access point on the air with the same network name, the Service Set Identifier (SSID) `pyite-ent`, and its own authentication server. In
this lab you play that attacker, watch alice's laptop hand over her password proof, and then turn on
the one setting that makes the attack fail.

| Node | Role | Notes |
|---|---|---|
| laptop1 | alice's laptop (the victim) | PEAP, carried from the peap lab; no server check yet |
| attacker | the evil twin | same SSID, channel 1, its own self-signed server certificate |
| ap1 | the real AP | channel 6 |
| radius | the real server | unchanged |

## Concepts for this lab

**What an evil twin is.** A twin is a rogue access point that copies a real network's SSID so that
devices and people treat it as the genuine one. On a *personal* (pre-shared key, PSK) network a twin is limited: it
cannot complete the 4-way handshake without the passphrase. On an *enterprise* network the twin does
not need the password — it runs its **own** EAP (Extensible Authentication Protocol) server and simply *asks* the client to authenticate.
If the client answers, the twin learns everything the client sends.

**Why PEAP can be turned against you.** Recall Protected EAP (PEAP)'s two phases from the last lab. Phase 1: the server shows a Transport Layer Security (TLS) certificate and the client builds a tunnel to it. Phase 2: the client proves its password
with MSCHAPv2 *inside* the tunnel. The tunnel protects MSCHAPv2 from an eavesdropper — but only if the
client built the tunnel to the **right** server. If the client accepts *any* certificate, it will
happily build the tunnel to the attacker and send the MSCHAPv2 exchange straight to them. MSCHAPv2's
challenge and NT-Response can then be cracked offline (a Request for Comments, RFC 2759, weakness), recovering alice's
password.

**The only defence is on the client.** Nothing the real server or the network does can stop this. The
server is not even involved — the client talks to the twin. The fix is to make the client refuse a
server it cannot verify:

- `ca_cert` pins the issuer: the server's certificate must be signed by the lab certificate authority (CA). The twin's
  certificate is self-signed, so it fails this check.
- `domain_suffix_match` pins the name: the certificate's subject must end in `radius.lab`.

**Two honest caveats about this lab.** First, the radios are simulated and every radio is heard at the
same strength, so the twin cannot be "louder" to lure a device — a real attacker often sends
deauthentication frames to knock clients off the real AP, but this network uses Protected Management
Frames (`ieee80211w`), which makes forged deauths fail. The twin here wins by being reachable when the
client goes looking. Second, you will drive alice's laptop onto the twin's channel deliberately; think
of it as the moment a roaming laptop, or a user picking the network from a list, lands on the twin.

## Part 1 — Run the twin and watch it collect the password proof

Put the attacker's access point on the air. It advertises `pyite-ent` on channel 1, runs hostapd's
built-in EAP server, and presents its self-signed certificate.

```show
title: A laptop that does not check the certificate gives up its MSCHAPv2 proof
text: The twin offers any certificate; alice's laptop accepts it, builds the tunnel to the attacker, and sends the response.
simplifies: The TLS handshake is one step; the captured values are shown as the twin logs them.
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
- caption: Inside the tunnel the laptop sends the identity and its MSCHAPv2 NT-Response. The twin records both.
  send:
    - {from: sta, to: twin, label: "identity: alice", color: "#c92a2a"}
    - {from: sta, to: twin, label: "MSCHAPv2 NT-Response", color: "#c92a2a", pdu: {proto: "EAP-MSCHAPV2", Identity: alice, "NT-Response": "cd a4 30 29 … (24 bytes)"}}
- caption: The attacker now has what they need to crack alice's password offline. No alarm sounded.
  send: []
  ports: {twin:sta: {text: "captured", tone: bad}}
```

**Run it.** From the **Tests** panel, run **Run the evil twin** (on the attacker). Then run **alice
tries the twin** to send alice's laptop at the twin's channel, and finally **attacker: what the twin
collected**.

**Observe.** The twin's log shows the identity `alice` and the MSCHAPv2 **Challenge**,
**Peer-Challenge** and **NT-Response** as hex — exactly the values measured in the platform's wireless
trial. That is enough to mount an offline dictionary attack against alice's password. Notice what did
*not* happen: the real server logged nothing, because it was never contacted. An evil twin is invisible
to the servers you run.

```quiz
question: "The twin never knew alice's password, yet it captured her MSCHAPv2 NT-Response. How?"
choices:
  - text: "It cracked the TLS tunnel in real time"
    why: "It did not need to: the laptop built the tunnel to the twin itself, so the twin saw the inside."
  - text: "alice's laptop built the PEAP tunnel to the twin and sent the response inside it"
    correct: true
    why: "Because the laptop did not verify the certificate, it trusted the twin and tunnelled its credentials to it."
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
    - {from: sta, to: twin, label: "TLS alert: bad certificate", color: "#2b8a3e", drop: "issuer not the lab CA"}
  ports: {sta:twin: {text: "refused", tone: ok}}
- caption: No tunnel, no MSCHAPv2. The attacker gets nothing.
  send: []
```

**Task 1.** On laptop1, add `ca_cert="/etc/ssl/lab/ca.pem"` and `domain_suffix_match="radius.lab"` to
alice's network block and re-associate. Apply the solution, or edit
`/etc/wpa_supplicant/wpa.conf` yourself. The lab CA's certificate is already at `/etc/ssl/lab/ca.pem`.

**Observe.** Run **alice tries the twin** again: it now reports `RESULT refused-twin` and
`CERTCHECK rejected`, and the twin's log shows no new MSCHAPv2 values — the laptop walked away during
the certificate check. alice still logs in to the real AP normally, because the real server's
certificate *is* signed by the lab CA and *does* end in `radius.lab`.

The attack did not change; the client did. This is the central lesson of enterprise Wi-Fi security:
the server's certificate is only a defence if every client is configured to require it. One laptop
with the check turned off is one laptop the attacker can phish.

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check wifi-enterprise-evil-twin
```

## Security lens

- An evil twin on an enterprise network needs no password: it runs its own EAP server and collects
  whatever the client sends. The real servers see nothing, so you cannot detect it from your logs —
  you detect the rogue AP itself (`wifi-rogue`).
- The defence lives entirely on the client: `ca_cert` (pin the issuer) and `domain_suffix_match` (pin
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

- [RFC 2759](https://www.rfc-editor.org/rfc/rfc2759): MSCHAPv2 and why its captured values are crackable (Part 1).
- [RFC 5216](https://www.rfc-editor.org/rfc/rfc5216): EAP-TLS, the certificate model PEAP's phase 1 reuses (Concepts).
- [wpa_supplicant.conf documentation](https://w1.fi/cgit/hostap/plain/wpa_supplicant/wpa_supplicant.conf): ca_cert, domain_suffix_match, ieee80211w (Part 2).
- [hostapd EAP server documentation](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.eap_user): eap_user_file, built-in EAP server (Part 1).
- [NIST SP 800-153](https://csrc.nist.gov/pubs/sp/800/153/final): WLAN security, rogue AP risk (Security lens).
