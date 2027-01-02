# EAP-TLS: certificates, not passwords

## Introduction

**Where the last labs left off.** In `wifi-enterprise-peap` each person logged in with a password,
carried by Protected EAP (PEAP), a method of the Extensible Authentication Protocol (EAP). In
`wifi-enterprise-evil-twin` the laptop learned to check the server's certificate, which shut out the
evil twin. alice still has a password, though, and a password can be phished elsewhere, reused or
guessed.

**What EAP-TLS is, and the problem it solves.** EAP with Transport Layer Security (EAP-TLS) removes
the password. Both sides prove who they are with a certificate and the private key that goes with it,
so there is nothing for anyone to capture and guess. The cost is a certificate on every device, and a
way to withdraw one when a device is lost; Concepts explains both.

**Where it came from.** Bernard Aboba and Dan Simon of Microsoft first described EAP-TLS in 1999, for dial-up links
([Request for Comments (RFC) 2716](https://www.rfc-editor.org/rfc/rfc2716.html)).

**Where this lab fits.** This is the third and last lab of the Enterprise series of the Wireless
security module. `wifi-troubleshooting` later puts the personal and enterprise networks together and
asks you to keep them working.

## Scenario

Turning on the certificate check stopped the evil twin — but alice still has a password, and a
password can be phished elsewhere, reused, or guessed. The strongest answer is to have no password to
steal. In this lab the network moves to **EAP-TLS** (Extensible Authentication Protocol with Transport Layer Security): every laptop proves itself with its own certificate from the lab certificate authority (CA), and the server proves itself with its own.

You will require EAP-TLS on the server, give alice a client certificate, and then handle the real-world event this design is built for — a lost laptop — by putting its certificate on a certificate revocation list (CRL) so it can never rejoin.

| Node | Role | Certificate |
|---|---|---|
| laptop1 | alice | client cert `CN=alice`, signed by the lab CA |
| laptop2 | the lost laptop | client cert `CN=laptop2`, to be revoked |
| radius | server | requires EAP-TLS, checks client certs against the CA and the CRL |

## Before you start

- The two previous labs of this series: Protected EAP (PEAP) and the three 802.1X roles, and how the certificate check stops an
  evil twin. alice's laptop keeps that check here.
- Certificates and keys: a certificate holds a public key and a name, its issuer signs it, and its owner keeps
  the matching private key.

## Concepts for this lab

**Mutual certificate authentication.** EAP-TLS (Request for Comments, RFC, 5216, and RFC 9190 for TLS 1.3) is a full TLS
handshake used for network login. Both sides present a certificate and prove they hold its private
key. The server checks that the client's certificate is signed by the trusted CA; the client checks
the server's certificate exactly as in Protected EAP (PEAP) phase 1. There is no password anywhere in the exchange, so
there is nothing for an evil twin — or a database breach, or a shoulder-surfer — to capture. This is
why EAP-TLS is the method high-security networks use.

**Why this design.** The idea was simple: TLS already provides mutual authentication and key exchange, so EAP only had to carry it
([RFC 2716 §1](https://www.rfc-editor.org/rfc/rfc2716.html#section-1)).

Wireless then raised the bar: a login method for the air *must* prove both sides and *must*
produce keys ([RFC 4017 §2.2](https://www.rfc-editor.org/rfc/rfc4017.html#section-2.2)), and EAP-TLS already did both. The 2022 version for
TLS 1.3 makes two things mandatory that were easy to skip before: privacy for the client's identity, and checking for
revoked certificates ([RFC 9190 §1](https://www.rfc-editor.org/rfc/rfc9190.html#section-1)).

**What it costs: a public key infrastructure.** The price is that every device needs a certificate and a private key, issued
by a certificate authority (CA) you run. This is a **public key infrastructure (PKI)**, whose jobs are to issue
(enrollment), renew before expiry, and withdraw (revoke) when a device is lost or an employee leaves.
PEAP needed only a server certificate; EAP-TLS needs one per device. The management is the trade-off
you accept for removing passwords.

**Revocation and the CRL.** A certificate is valid until it expires — which could be years. When a
laptop is lost, you cannot wait for its certificate to expire; you must invalidate it now. The CA
publishes a **certificate revocation list** (CRL, RFC 5280): a signed list of the serial numbers it
has withdrawn. The server checks every client certificate against the current CRL and rejects any that
appears on it.

(The online alternative, the Online Certificate Status Protocol (OCSP), answers one certificate at a time; this lab uses a CRL.)

**Why a list, and why it needs a clock.** Certificates are long-lived statements about who someone is, so an
EAP-TLS server has to be able to ask whether one has been withdrawn since ([RFC 5216 §5.4](https://www.rfc-editor.org/rfc/rfc5216.html#section-5.4)). A CRL is
signed, so it can be copied over any network and kept on any server, and the check works even when the CA can't be
reached.

The price is delay: a revocation counts only once the next list is out and loaded, which can be an hour, a day or a week
([RFC 5280 §3.3](https://www.rfc-editor.org/rfc/rfc5280.html#section-3.3)). OCSP shortens that wait, but it needs an online responder, or a stapled answer from one, to say whether the certificate is still good ([RFC 9190 §1](https://www.rfc-editor.org/rfc/rfc9190.html#section-1)).

Every CRL also carries the date by which the next one is due. What happens when that date passes unnoticed? With the
check on, FreeRADIUS stops accepting logins, unless you tell it to accept an expired list
([FreeRADIUS eap configuration](https://github.com/FreeRADIUS/freeradius-server/blob/v3.2.x/raddb/mods-available/eap)). That is failing *closed*: a forgotten list locks everybody out, instead of
quietly letting the lost laptop in.

**EAP method numbers.** In the status output, `selectedMethod=13` is EAP-TLS, as `25` was PEAP (the
IANA EAP method registry). Seeing 13 is the proof the certificate handshake ran.

## Part 1 — Require EAP-TLS, and log in with a certificate

First make the server demand EAP-TLS and verify client certificates against the lab CA; drop PEAP so a
password login is no longer even offered. Then switch alice's laptop to her client certificate.

```show
title: EAP-TLS — both sides prove themselves with certificates
text: No password is ever sent; each side checks the other's certificate against the CA.
simplifies: The TLS handshake is shown as four steps; key derivation after success is left out.
stage:
  nodes:
    sta: {at: [60, 120], kind: host, label: laptop1 (alice)}
    srv: {at: [520, 120], kind: server, label: radius}
  links:
    - {sta-srv: "EAP-TLS"}
simulate:
- caption: The server sends its certificate; alice's laptop checks it is signed by the lab CA and named radius.lab.
  send:
    - {from: srv, to: sta, label: "server cert (lab CA)", color: "#1c7ed6", pdu: {proto: "TLS Certificate", Subject: "CN=radius.lab", Issuer: "PYITE lab CA"}}
- caption: alice's laptop sends her certificate and proves she holds its private key.
  send:
    - {from: sta, to: srv, label: "client cert CN=alice", color: "#1c7ed6", pdu: {proto: "TLS Certificate", Subject: "CN=alice", Issuer: "PYITE lab CA"}}
- caption: The server checks alice's certificate against the CA and the CRL. Not signed wrongly, not revoked.
  send:
    - {from: srv, to: sta, label: "verify: CA ok, not on CRL", color: "#2b8a3e"}
- caption: Both sides are satisfied. EAP Success — and no password was ever exchanged.
  send:
    - {from: srv, to: sta, label: "EAP Success (method 13)", color: "#2b8a3e"}
```

**Task 1.** On `radius`, set the EAP module's `default_eap_type` to `tls`, remove the PEAP block, point
`ca_file` at the combined CA-and-CRL file and turn on `check_crl`, then restart the server. Apply the
Task 1 solution or edit `/etc/raddb/mods-enabled/eap`.

**Task 2.** On laptop1, switch alice's supplicant to `eap=TLS` with her `client_cert` and
`private_key` (already at `/etc/ssl/lab/`), keeping the `ca_cert` and `domain_suffix_match` from the
last lab. Re-associate.

**Observe.** Run **alice: supplicant status**: `EAP state=SUCCESS`, `selectedMethod=13`. Run **radius:
EAP decisions** to see the server accept `CN=alice` after checking her certificate. A PEAP laptop can
no longer get on this Service Set Identifier (SSID), the network name, at all — the server only offers EAP-TLS now.

An attacker listening to this exchange sees two certificates (which are public) and a TLS handshake.
(With TLS 1.3 even the certificates are encrypted, [RFC 9190 §5.8](https://www.rfc-editor.org/rfc/rfc9190.html#section-5.8).)
There is no challenge/response over a password to capture, so the evil-twin attack of the last lab has
nothing to steal here, even against a laptop that failed to check the server.

```quiz
question: "Why does EAP-TLS defeat the credential-capture an evil twin does against PEAP?"
choices:
  - text: "EAP-TLS encrypts the password with a stronger cipher"
    why: "There is no password in EAP-TLS at all; that is the point."
  - text: "EAP-TLS sends no password; the client proves itself with a private key it never transmits"
    correct: true
    why: "Only certificates (public) and a proof of key possession cross the air; nothing capturable is secret."
  - text: "EAP-TLS hides the client's identity from the server"
    why: "The identity is in the certificate; the defense is the absence of a transmitted secret, not hidden identity."
```

## Part 2 — Revoke a lost laptop

laptop2 was left in a taxi. Its certificate is still cryptographically valid, so it could rejoin —
unless you revoke it. Put its serial number on the CRL and reload the server.

```show
title: A revoked certificate is rejected even though it is otherwise valid
text: The certificate verifies against the CA, but its serial is on the CRL, so the server says no.
simplifies: One revocation; a real CRL holds many serials and is re-issued on a schedule.
stage:
  nodes:
    sta: {at: [60, 120], kind: host, label: "laptop2 (lost)"}
    srv: {at: [520, 120], kind: server, label: radius}
  links:
    - {sta-srv: "EAP-TLS"}
simulate:
- caption: The lost laptop presents its still-unexpired certificate.
  send:
    - {from: sta, to: srv, label: "client cert CN=laptop2", color: "#e8590c", pdu: {proto: "TLS Certificate", Subject: "CN=laptop2", Issuer: "PYITE lab CA"}}
- caption: The CA signature is fine — but the serial is on the CRL.
  send:
    - {from: srv, to: sta, label: "certificate revoked", color: "#c92a2a", drop: "serial on CRL"}
- caption: The server sends Access-Reject. The lost laptop cannot rejoin, with no password to change.
  send:
    - {from: srv, to: sta, label: "Access-Reject", color: "#c92a2a"}
  ports: {srv:sta: {text: "revoked", tone: bad}}
```

**Task 3.** On `radius`, activate the CRL that lists laptop2 and reload. Apply the Task 3 solution; it
swaps in the CRL that revokes `CN=laptop2`, rebuilds the combined CA-and-CRL file, and restarts the
server. laptop2 then tries to re-authenticate and is turned away.

**Observe.** Run **radius: who is revoked** to see laptop2's serial on the list, and **radius: EAP
decisions** to see the `Access-Reject`. On laptop2, the supplicant never reaches `EAP state=SUCCESS`.
alice is unaffected — her certificate is not on the list. You disabled one device, instantly, without
touching anyone else and without any password to reset.

```quiz
question: "laptop2's certificate has not expired and is signed by the lab CA. Why does the server reject it?"
choices:
  - text: "The CA signature failed to verify"
    why: "The signature is fine; the certificate is genuine. Revocation is a separate check."
  - text: "Its serial number is on the CRL, which the server checks after verifying the signature"
    correct: true
    why: "check_crl makes the server reject any certificate whose serial the CA has published as revoked."
  - text: "laptop2 used the wrong EAP method"
    why: "laptop2 uses EAP-TLS like alice; the difference is that its certificate is revoked."
```

## Summary

- You made the server accept only certificate logins, moved alice to a client certificate, and shut out a lost laptop by revoking its certificate.
- In EAP-TLS both sides present a certificate and prove they hold its private key. No password is sent, so an evil twin has nothing to collect.
- The cost is a public key infrastructure: every device needs a certificate that you issue, renew and revoke.
- A lost laptop's certificate is still valid. A certificate revocation list, a signed list of withdrawn serial numbers, is what turns it away.
- The server checks that list only if you turn the check on, and a revocation counts only once the new list is loaded.
- With the check on, an expired list stops all logins, so a forgotten list fails closed.
- Revoking one certificate shuts out one device and leaves everyone else alone.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| EAP-TLS | A login method in which both sides authenticate with certificates | Concepts for this lab |
| Client certificate | The certificate that proves a device's identity, issued by your CA | Concepts for this lab |
| Private key | The secret half of a certificate's key pair; it stays on the device | Concepts for this lab |
| Public key infrastructure (PKI) | What issues, renews and revokes certificates | Concepts for this lab |
| Certificate revocation list (CRL) | The CA's signed list of the serial numbers it has withdrawn | Concepts for this lab |
| OCSP | The online alternative to a list: it answers for one certificate at a time | Concepts for this lab |
| Failing closed | Refusing logins when a check can't be made, instead of letting them through | Concepts for this lab |
| Method 13 | EAP-TLS's number in the client's status output | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check wifi-enterprise-eap-tls
```

## Security lens

- EAP-TLS removes the password, so there is nothing for an evil twin, a breach, or a phishing page to
  steal. The cost is a PKI: one certificate per device, issued, renewed and revoked.
- Revocation is the off switch for a lost or stolen device. Test that your server actually enforces the
  CRL (`check_crl`): the check is off by default, and a server without it, or one still holding an old list that
  hasn't expired, silently accepts revoked devices. See it: **radius: who is revoked** lists the serials in force.
- Private keys must never leave the device. A key on shared storage, in an image, or emailed around is
  a credential an attacker can clone; prefer hardware-backed keys in a Trusted Platform Module (TPM) where you can.
- Certificates expire. A renewal process that lapses locks everyone out at once; one that issues too
  freely undermines the whole model. The CA is now the most valuable thing on the network — protect it
  like one.

## Further consideration

1. A CRL is a snapshot: between re-issues, a freshly revoked certificate may still be accepted until the
   next list is published and loaded. How would OCSP change that trade-off, and what new dependency
   does it introduce that a CRL does not?
2. EAP-TLS needs a private key on every device. For phones and laptops that is manageable; for printers,
   cameras and sensors it often is not. What would you do for devices that cannot hold a client
   certificate, so they still get onto the network without weakening it for everyone else?

## Reference

- [RFC 5216](https://www.rfc-editor.org/rfc/rfc5216.html): EAP-TLS, the mutual-certificate handshake (Part 1).
- [RFC 9190](https://www.rfc-editor.org/rfc/rfc9190.html): EAP-TLS 1.3 (Concepts).
- [RFC 5280](https://www.rfc-editor.org/rfc/rfc5280.html): certificates and CRLs, revocation semantics (Part 2).
- [IANA EAP method types](https://www.iana.org/assignments/eap-numbers/eap-numbers.xhtml): method 13 EAP-TLS (Part 1).
- [FreeRADIUS EAP-TLS / certificate documentation](https://github.com/FreeRADIUS/freeradius-server/blob/v3.2.x/raddb/mods-available/eap): check_crl, ca_file (Parts 1–2).
- [wpa_supplicant.conf documentation](https://w1.fi/cgit/hostap/plain/wpa_supplicant/wpa_supplicant.conf): eap=TLS, client_cert, private_key (Part 1).
- [NIST SP 800-153](https://csrc.nist.gov/pubs/sp/800/153/final): WLAN authentication guidance (Security lens).
- [RFC 2716](https://www.rfc-editor.org/rfc/rfc2716.html): the first EAP-TLS, October 1999, by Aboba and Simon of Microsoft (Introduction, Concepts).
- [RFC 4017](https://www.rfc-editor.org/rfc/rfc4017.html): requirements for EAP methods on wireless networks, §2.2 (Concepts).
