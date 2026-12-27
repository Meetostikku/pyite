# EAP-TLS: certificates, not passwords

## Scenario

Turning on the certificate check stopped the evil twin — but alice still has a password, and a
password can be phished elsewhere, reused, or guessed. The strongest answer is to have no password to
steal. In this lab the network moves to **EAP-TLS** (Extensible Authentication Protocol with Transport Layer Security): every laptop proves itself with its own certificate from the lab certificate authority (CA), and the server proves itself with its. You will require EAP-TLS on the server, give alice a client certificate, and then handle the real-world event this design is built for — a lost laptop — by putting its certificate on a certificate revocation list (CRL) so it can never rejoin.

| Node | Role | Certificate |
|---|---|---|
| laptop1 | alice | client cert `CN=alice`, signed by the lab CA |
| laptop2 | the lost laptop | client cert `CN=laptop2`, to be revoked |
| radius | server | requires EAP-TLS, checks client certs against the CA and the CRL |

## Concepts for this lab

**Mutual certificate authentication.** EAP-TLS (Request for Comments, RFC, 5216, and RFC 9190 for TLS 1.3) is a full TLS
handshake used for network login. Both sides present a certificate and prove they hold its private
key. The server checks that the client's certificate is signed by the trusted CA; the client checks
the server's certificate exactly as in Protected EAP (PEAP) phase 1. There is no password anywhere in the exchange, so
there is nothing for an evil twin — or a database breach, or a shoulder-surfer — to capture. This is
why EAP-TLS is the method high-security networks use.

**What it costs: a public key infrastructure.** The price is that every device needs a certificate and a private key, issued
by a certificate authority (CA) you run. This is a **public key infrastructure (PKI)**, whose jobs are to issue
(enrollment), renew before expiry, and withdraw (revoke) when a device is lost or an employee leaves.
PEAP needed only a server certificate; EAP-TLS needs one per device. The management is the trade-off
you accept for removing passwords.

**Revocation and the CRL.** A certificate is valid until it expires — which could be years. When a
laptop is lost, you cannot wait for its certificate to expire; you must invalidate it now. The CA
publishes a **certificate revocation list** (CRL, RFC 5280): a signed list of the serial numbers it
has withdrawn. The server checks every client certificate against the current CRL and rejects any that
appears on it. (The online alternative, the Online Certificate Status Protocol (OCSP), answers one certificate at a time; this lab uses a CRL.)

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check wifi-enterprise-eap-tls
```

## Security lens

- EAP-TLS removes the password, so there is nothing for an evil twin, a breach, or a phishing page to
  steal. The cost is a PKI: one certificate per device, issued, renewed and revoked.
- Revocation is the off switch for a lost or stolen device. Test that your server actually enforces the
  CRL (`check_crl`) — a server that fetches no CRL, or an expired one, silently accepts revoked
  devices. See it: **radius: who is revoked** lists the serials in force.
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

- [RFC 5216](https://www.rfc-editor.org/rfc/rfc5216): EAP-TLS, the mutual-certificate handshake (Part 1).
- [RFC 9190](https://www.rfc-editor.org/rfc/rfc9190): EAP-TLS 1.3 (Concepts).
- [RFC 5280](https://www.rfc-editor.org/rfc/rfc5280): certificates and CRLs, revocation semantics (Part 2).
- [IANA EAP method types](https://www.iana.org/assignments/eap-numbers/eap-numbers.xhtml): method 13 EAP-TLS (Part 1).
- [FreeRADIUS EAP-TLS / certificate documentation](https://wiki.freeradius.org/config/EAP): check_crl, ca_file (Parts 1–2).
- [wpa_supplicant.conf documentation](https://w1.fi/cgit/hostap/plain/wpa_supplicant/wpa_supplicant.conf): eap=TLS, client_cert, private_key (Part 1).
- [NIST SP 800-153](https://csrc.nist.gov/pubs/sp/800/153/final): WLAN authentication guidance (Security lens).
