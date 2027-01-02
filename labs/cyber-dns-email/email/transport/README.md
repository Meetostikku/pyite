# STARTTLS stripped, and DANE for SMTP

## Introduction

**What this lab does.** The checks of the last three labs decide who may send as a domain. They don't
stop anyone on the path from reading the message, or from changing how it is delivered. Mail between
servers is encrypted with Transport Layer Security (TLS) only when both sides agree to it, and
`dnsmail-reading-email-auth` showed how easily that agreement is switched off. This lab strips the
encryption from a delivery, then publishes the receiving server's key in a record signed with the
Domain Name System Security Extensions (DNSSEC), and makes the sender insist on it: DNS-Based
Authentication of Named Entities (DANE) for the Simple Mail Transfer Protocol (SMTP).

**Where it came from.** Encryption came to SMTP as an optional extension, STARTTLS, in February 2002
([Request for Comments (RFC) 3207](https://www.rfc-editor.org/rfc/rfc3207.html)); Concepts below explains
why it had to stay optional. Publishing a server's key in DNS followed once DNS answers could be signed:
the TLSA record in August 2012 ([RFC 6698](https://www.rfc-editor.org/rfc/rfc6698.html)), and its use
between mail servers in October 2015 ([RFC 7672](https://www.rfc-editor.org/rfc/rfc7672.html)). Since
February 2024, Google also requires a TLS connection for sending to Gmail ([Google's sender
guidelines](https://support.google.com/a/answer/81126)).

**Where this lab fits.** This is the last lab of the `email` series, after `dnsmail-email-spf`,
`dnsmail-email-dkim` and `dnsmail-email-dmarc`. It stands on the signed zones and the validating
resolver of `dnsmail-dnssec-sign` and `dnsmail-dnssec-chain`.

## Before you start

- `dnsmail-email-dmarc`: who may send as pyite.lab is settled; now the delivery itself.
- `dnsmail-dnssec-sign` and `dnsmail-dnssec-chain`: zones signed with the Domain Name System Security
  Extensions (DNSSEC), and a resolver that validates them (the `ad` flag).
- `hardening-crypto-tls-certificates`: keys, certificates and what a Transport Layer Security (TLS)
  client checks.
- `dnsmail-reading-email-auth`: opportunistic STARTTLS in the Simple Mail Transfer Protocol (SMTP),
  DNS-Based Authentication of Named Entities (DANE) and SMTP MTA Strict Transport Security (MTA-STS).

## Scenario

All of partner.lab's mail reaches mx2 through `attacker`, which routes `192.168.6.0/24`. Today mta1 and
mx2 encrypt with TLS whenever mx2 offers it, and nothing more. The attacker
can switch that off without either side noticing. You publish mx2's key in a signed Domain Name System (DNS) record and make
mta1 insist on it.

| Node | Address | Role in this lab |
|---|---|---|
| `mta1` | `192.168.3.10` | Postfix's SMTP client, `smtp_tls_security_level = may` at the start |
| `mx2` | `192.168.6.10` | offers STARTTLS with a self-signed P-256 certificate made at boot (`/etc/postfix/tls/mx2.crt`) |
| `attacker` | `198.51.100.10` / `192.168.6.1` | the router in front of mx2, where the lab's defense test removes STARTTLS |
| `ns1` | `192.168.1.10` | `partner.lab` signed with DNSSEC, `dnssec-policy default` |
| `resolver` | `192.168.2.10` | validates `partner.lab` against a trust anchor it reads from ns1 at boot |

## Concepts for this lab

### Opportunistic TLS

SMTP adds encryption with `STARTTLS` (Request for Comments, RFC, 3207): the server lists it
in its `EHLO` answer, the client sends `STARTTLS`, and both start TLS on the same connection. Postfix's
`smtp_tls_security_level = may` uses TLS when offered and sends in clear when not, and accepts any
certificate, which the log calls `Untrusted TLS connection`. Deleting `250-STARTTLS` from the server's
answer is enough to make the client send in clear (RFC 3207 §6; RFC 7672 §1.3.1).

Why build it so that it can be refused? Because mail had to keep flowing. The standard forbids a public
mail server from insisting on STARTTLS, so that the extension doesn't damage the interoperability of
Internet mail ([RFC 3207 §4](https://www.rfc-editor.org/rfc/rfc3207.html#section-4)). A server that insisted
would cut itself off from every sender without TLS.

Something is gained even so. A listener who only records traffic gets nothing from an encrypted session.
Opportunistic TLS fails against someone who can change the traffic, and that is the attacker in this
lab.

### DANE for SMTP

DANE puts the server's key in a TLSA record at
`_25._tcp.<MX host>` (RFC 7672 §2.2.3). If the client finds a **DNSSEC-validated** TLSA record, it must
use TLS and the server's key must match, or it doesn't deliver (§2.2). `3 1 1` means DANE-EE (the
server's own key, no certificate authority, no name or expiry check, §3.1.1), selector SPKI
(SubjectPublicKeyInfo, the public key alone) and SHA-256.

### Why the web's answer doesn't fit mail

A browser refuses a bad certificate, so why not a mail server? The authors of DANE for SMTP give four
reasons ([RFC 7672 §1.3](https://www.rfc-editor.org/rfc/rfc7672.html#section-1.3)):

- Nothing announces that TLS is expected. A web address says https; a mail address says nothing.
- The server's name comes from a Mail Exchanger (MX) record. Without DNSSEC an attacker can forge that
  record, and a perfect certificate for the wrong name proves nothing.
- Agreeing on settings with each partner works for a few partners and not for the whole Internet.
- A mail server has nobody to click OK. It would have to trust every certificate authority that any
  correspondent uses, and each of those can issue a certificate for any domain.

DANE answers all four with one signed record. Because the record is signed, its absence can be proved
too, so an attacker can't simply remove it.

The form used here, 3 1 1, is the one RFC 7672 recommends for most servers. It pins the key and ignores
the certificate's dates and names, so mail doesn't stop because a certificate ran out, and the record
can stay the same when a certificate is renewed with the same key ([RFC 7672
§3.1.1](https://www.rfc-editor.org/rfc/rfc7672.html#section-3.1.1)). The date that counts is the end of the
DNSSEC signature over the record. What you take on in return is a duty to change DNS and the key
together.

DANE also narrows whom you trust. A public authority can vouch for any name, while in DNSSEC only the
zones above partner.lab can vouch for its keys ([RFC 6698
§1.1](https://www.rfc-editor.org/rfc/rfc6698.html#section-1.1)).

Postfix turns this on with two settings (Postfix TLS_README, "DANE TLS authentication"):
`smtp_dns_support_level = dnssec`, so it trusts the `ad` flag of its resolver, and
`smtp_tls_security_level = dane`, so a validated TLSA record makes TLS mandatory.

## Part 1 — What mta1 does when STARTTLS goes missing

**Predict.** If the attacker deletes one line from mx2's answer, will mta1 notice?

Run **mta1 sends carol a message**, then **mta1: TLS of the last deliveries**:

```text
Untrusted TLS connection established to mx2.partner.lab[192.168.6.10]:25: TLSv1.3 with cipher TLS_AES_256_GCM_SHA384 (256/256 bits) key-exchange X25519 server-signature ECDSA (prime256v1) server-digest SHA256
```

`Untrusted`: encrypted, but mta1 checked nothing about the key. Now run **Defense test: STARTTLS removed on the path
(one connection)**, then **mta1 sends carol a message** again:

```show
title: SMTP on mx2's link during the defense test
text: Run Defense test - STARTTLS removed on the path, then mta1 sends carol a message, while this card is live.
live:
  link: mx2:eth1
  filter: SMTP
```

```text
to=<carol@partner.lab>, relay=mx2.partner.lab[192.168.6.10]:25, delay=0.1, delays=0.02/0.01/0.02/0.05, dsn=2.0.0, status=sent (250 2.0.0 Ok: queued as E28014C0E99)
```

Delivered, and readable on the way. **router: what the defense test changed** shows `connection from
192.168.3.10` and `stripped: 250-STARTTLS`. carol's copy is the only other trace:

```text
Received: from mta1.pyite.lab (unknown [198.51.100.10])
	by mx2.partner.lab (Postfix) with ESMTP id E28014C0E99
```

`with ESMTP`, not `ESMTPS`, and from the router's address, not mta1's: something on the path made the
connection to mx2. For the defender, that `Received:` line is the clue to look for.

```show
title: "What happened: STARTTLS removed between mta1 and mx2"
text: Step through the second delivery, during the defense test.
tables:
  "The delivery, as logged":
    columns: [where, what it shows]
    rows: []
simulate:
  - caption: mta1 connects to mx2 on port 25. The attacker, the router in front of mx2, catches the connection and opens its own to mx2.
    send:
      - {path: [mta1, r1, attacker], label: "connect :25"}
      - {path: [attacker, mx2], label: "connect :25", color: "#c92a2a", at: 1.4}
    ports: {attacker:eth1: {text: "intercepts :25", tone: bad}}
  - caption: mx2 greets and answers EHLO with its extensions, 250-STARTTLS among them. The answer goes to the attacker.
    send: [{path: [mx2, attacker], label: "EHLO answer: 250-STARTTLS", color: "#2b8a3e"}]
  - caption: The attacker passes the answer on to mta1 with that one line deleted.
    send: [{path: [attacker, r1, mta1], label: "EHLO answer, no STARTTLS", color: "#c92a2a"}]
    tables: {"The delivery, as logged": {set: [[attacker, "stripped: 250-STARTTLS"]]}}
  - caption: mta1 sees no STARTTLS offer and sends the message in clear, readable on the way. The attacker hands it on to mx2.
    send:
      - {path: [mta1, r1, attacker], label: "message, in clear", color: "#e8590c"}
      - {path: [attacker, mx2], label: "message, in clear", color: "#e8590c", at: 1.4}
  - caption: mx2 queues it and the 250 goes back to mta1, which logs status=sent. carol's copy says with ESMTP, not ESMTPS, from the router's address.
    send: [{path: [mx2, attacker, r1, mta1], label: "250 Ok: queued", color: "#2b8a3e"}]
    tables: {"The delivery, as logged": {set: [[mta1, status=sent], [carol's Received, "ESMTP, from 198.51.100.10"]]}}
```

```quiz
question: "Why does mta1 send in clear instead of refusing?"
choices:
  - text: "Opportunistic TLS treats a server without STARTTLS as a normal, older server"
    correct: true
    why: "Refusing would lose mail to every server without TLS, so 'may' falls back to clear, and the attacker uses that."
  - text: "The attacker broke the TLS encryption"
    why: "TLS never started; the attacker only removed the offer."
  - text: "mx2's certificate is self-signed"
    why: "mta1 doesn't check certificates at level may; it would have used TLS with that certificate."
```

## Part 2 — Publish mx2's key, signed

**Task 1.** Publish a TLSA record for mx2's port 25, from mx2's own certificate, with mx2's update
key (ns1 grants it `_25._tcp.mx2.partner.lab` TLSA and nothing else):

```bash on:mx2
h=$(openssl x509 -in /etc/postfix/tls/mx2.crt -noout -pubkey | openssl pkey -pubin -outform DER | openssl dgst -sha256 -r | cut -d' ' -f1)
nsupdate -k /root/tlsa-update.key <<NS
server 192.168.1.10
zone partner.lab
update delete _25._tcp.mx2.partner.lab. TLSA
update add _25._tcp.mx2.partner.lab. 30 TLSA 3 1 1 $h
send
NS
```

The pipeline takes the certificate's public key (`-pubkey`), in binary (`-outform DER`), and hashes it
with SHA-256 (`-r` prints the hash first). ns1 signs the new record itself (`dnssec-policy default`).
Ask the resolver:

```bash on:clients
dig +dnssec TLSA _25._tcp.mx2.partner.lab
```

```text
;; flags: qr rd ra ad; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
_25._tcp.mx2.partner.lab. 20	IN	TLSA	3 1 1 FEC0FC96DABD4A9B539F91717AD61CCA782F5308271BD3D320432D7A 596D2C9E
_25._tcp.mx2.partner.lab. 20	IN	RRSIG	TLSA 13 5 30 20270101075437 20261218122434 45579 partner.lab. ZJ1zfbm+…
```

`ad`: the resolver validated the answer. `RRSIG … 13` is the signature, algorithm 13 (Elliptic Curve Digital
Signature Algorithm, ECDSA, P-256 with SHA-256). Your hash differs: mx2 makes a new key at every start.

```show
title: The TLSA record and its proof
text: Simulated. mta1 looks up mx2 before connecting.
simulate:
  - caption: mta1 asks its resolver for the MX of partner.lab and the TLSA record of mx2's port 25, with the DNSSEC OK bit.
    send: [{path: [mta1, r1, resolver], label: "TLSA _25._tcp.mx2?", pdu: {proto: DNS query, Name: _25._tcp.mx2.partner.lab, Type: TLSA}}]
  - caption: The resolver gets the record and its RRSIG from ns1 and checks the chain up to its trust anchor.
    send: [{path: [resolver, r1, ns1], label: "TLSA + RRSIG"}]
  - caption: It answers with ad set. mta1 now knows mx2 must offer TLS, with exactly this key.
    send: [{path: [resolver, r1, mta1], label: "3 1 1 … (ad)", color: "#2b8a3e"}]
```

```show
title: The TLSA record and its proof, as dig prints it
text: The validated answer mta1 will rely on, asked from alice's computer through the same resolver.
simplifies: dig's other sections are cut, and the long record lines are broken in two.
scene: {type: terminal, host: "clients", prompt: "#", from: "dnsmail-email-transport README run, dig on pyite/host"}
simulate:
  - caption: The flags line has ad (authenticated data). The resolver checked the answer's signatures up to its trust anchor.
    run:
      cmd: dig +dnssec TLSA _25._tcp.mx2.partner.lab
      out: ";; flags: qr rd ra ad; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1"
      hl: {" ad;": ok}
  - caption: "The record itself. 3 1 1: usage 3 (DANE-EE, this exact server key), selector 1 (the public key), type 1 (its SHA-256 hash)."
    run:
      out: |
        _25._tcp.mx2.partner.lab. 20	IN	TLSA	3 1 1
          FEC0FC96DABD4A9B539F91717AD61CCA782F5308271BD3D320432D7A 596D2C9E
      hl: {"3 1 1": info}
  - caption: Its signature (RRSIG), algorithm 13 (ECDSA P-256), by key 45579 of partner.lab. ns1 signed the record itself when mx2 sent the update.
    run:
      out: |
        _25._tcp.mx2.partner.lab. 20	IN	RRSIG	TLSA 13 5 30 20270101075437 20261218122434
          45579 partner.lab. ZJ1zfbm+…
      hl: {"TLSA 13": ok, "45579 partner.lab.": ok}
```

```quiz
question: "Why would a TLSA record without DNSSEC be useless against this attacker?"
choices:
  - text: "The attacker sits on the path and could remove or change the record as easily as the STARTTLS line"
    correct: true
    why: "Only a validated answer proves the record is the domain's; RFC 7672 treats unvalidated TLSA as absent."
  - text: "TLSA records only work with public certificate authorities"
    why: "Usage 3, DANE-EE, uses no certificate authority at all."
  - text: "Postfix can't read unsigned records"
    why: "It reads them; at level dane it just doesn't act on them."
```

## Part 3 — Make mta1 insist

**Task 2.** Turn on DANE in mta1's SMTP client:

```bash on:mta1
postconf -e 'smtp_dns_support_level = dnssec' 'smtp_tls_security_level = dane'
postfix reload
```

Run **mta1 sends carol a message**:

```text
Verified TLS connection established to mx2.partner.lab[192.168.6.10]:25: TLSv1.3 with cipher TLS_AES_256_GCM_SHA384 (256/256 bits) key-exchange X25519 server-signature ECDSA (prime256v1 raw public key) server-digest SHA256
```

`Verified`: the key matched the TLSA record. `raw public key`: since `3 1 1` pins the key alone, the
two sides used a bare key instead of a certificate (RFC 7250). Now strip again, then send:

```text
to=<carol@partner.lab>, relay=mx2.partner.lab[192.168.6.10]:25, delay=0.01, delays=0.01/0/0.01/0, dsn=4.7.4, status=deferred (TLS is required, but was not offered by host mx2.partner.lab[192.168.6.10])
```

```show
title: Stripped STARTTLS, with DANE
text: Simulated. The attacker strips again after Task 2.
start:
  ports:
    mta1:eth1: {text: "TLS: dane", tone: ok}
simulate:
  - caption: mx2 offers STARTTLS; the attacker's proxy deletes the line.
    send: [{path: [mx2, attacker], label: "250-STARTTLS"}, {path: [attacker, r1, mta1], label: "250 (no STARTTLS)", color: "#c92a2a"}]
  - caption: mta1 has a validated TLSA record for mx2, so TLS is required. It quits and keeps the message queued (4.7.4, try again later).
    send: [{path: [mta1, r1, attacker], label: "QUIT", color: "#2b8a3e", drop: "TLS required"}]
```

```show
title: mta1's own log, before and during the strip
text: The two lines mta1's Postfix logged after Task 2. The defender reads only its own server.
simplifies: "The log lines from the README's run, with the date and process name cut and long lines broken."
scene: {type: terminal, host: "mta1", prompt: "#", from: "dnsmail-email-transport README run, Postfix log on mta1"}
simulate:
  - caption: A normal delivery. Verified means mx2's key matched the validated TLSA record. raw public key means a bare key was used instead of a certificate (RFC 7250), since 3 1 1 pins the key alone.
    run:
      cmd: grep -E 'TLS connection established|status=' /var/log/postfix.log | tail -6
      out: |
        Verified TLS connection established to mx2.partner.lab[192.168.6.10]:25: TLSv1.3
          with cipher TLS_AES_256_GCM_SHA384 (256/256 bits) key-exchange X25519
          server-signature ECDSA (prime256v1 raw public key) server-digest SHA256
      hl: {"Verified TLS connection": ok, "raw public key": info}
  - caption: With STARTTLS stripped again, mta1 won't send in clear. dsn=4.7.4 is a temporary failure, so the message stays queued and mta1 tries again later.
    run:
      cmd: grep -E 'TLS connection established|status=' /var/log/postfix.log | tail -6
      out: |
        to=<carol@partner.lab>, relay=mx2.partner.lab[192.168.6.10]:25, delay=0.01,
          delays=0.01/0/0.01/0, dsn=4.7.4, status=deferred (TLS is required,
          but was not offered by host mx2.partner.lab[192.168.6.10])
      hl: {"status=deferred": ok, "TLS is required": ok}
```

`dsn=4.7.4` is a temporary failure: **mta1: the queue** shows the message waiting, and mta1 retries
every 15 to 60 s here. Once the attacker stops, the next try goes out encrypted.

### What happened

In our run the stripped delivery went from `status=sent` in clear to `status=deferred`, and normal
deliveries from `Untrusted` to `Verified`. Nothing changed on mx2 except one DNS record.

```quiz
question: "mx2 gets a new key but nobody updates the TLSA record. What happens to mail from mta1?"
choices:
  - text: "mta1 defers it: the key no longer matches the validated record"
    correct: true
    why: "That is DANE working as designed. Publish the new key's record before switching keys (RFC 7672 §4: publish both, wait for caches, then switch)."
  - text: "mta1 falls back to opportunistic TLS"
    why: "A validated TLSA record makes authentication mandatory; there's no fallback."
  - text: "Nothing: TLSA is only checked once"
    why: "It is looked up and checked for every connection."
```

## Security lens

- Without DANE or MTA-STS (RFC 8461), anyone on the path can read and change mail between servers and
  nobody is told. Look for it in `Received:` lines: `with ESMTP` between your own servers is a warning.
- DANE moves trust to DNSSEC: whoever can change partner.lab's zone, or its keys at the parent, can
  change the TLSA record. Protect those update keys like the mail server's own key.
- A broken TLSA record stops your inbound mail from DANE senders. Monitor it: compare
  `dig +short TLSA _25._tcp.mx2.partner.lab` with the hash of the live key after every certificate change.
- TLS between servers protects one hop. Each server on the way still reads the message in clear.

Where a domain can't sign its zone, MTA-STS is the alternative. It was written for that case, and it
accepts a risk of downgrade in exchange ([RFC 8461
§2](https://www.rfc-editor.org/rfc/rfc8461.html#section-2)). The risk is greatest on first contact, before
the sender has stored a policy, so its authors ask for policies that senders keep as long as is
practical ([RFC 8461 §10.2](https://www.rfc-editor.org/rfc/rfc8461.html#section-10.2)).

## Summary

- You published mx2's key in a signed DNS record and made mta1 insist on it, so a delivery that used
  to fall back to clear text now waits in the queue.
- Opportunistic TLS encrypts when the other server offers it. An attacker on the path only has to
  delete the offer.
- It was built that way so that mail keeps flowing to servers without TLS. It still defeats someone
  who only listens.
- The one trace of the stripped delivery on the receiving side was a Received line that showed no
  TLS and an unexpected address.
- A validated TLSA record makes TLS mandatory, with one particular key. Without DNSSEC the attacker
  could remove the record as easily as the offer.
- The form used here pins the public key and ignores the certificate's names and dates, so DNS and
  the key must change together.
- MTA-STS serves domains that can't sign their zone, and accepts a weaker first contact in exchange.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| STARTTLS | The SMTP command that turns a clear connection into an encrypted one | Opportunistic TLS |
| Opportunistic TLS | Encrypt if offered, otherwise send in clear | Opportunistic TLS |
| Downgrade | Removing the offer of encryption, so that both sides go on without it | Part 1 — What mta1 does when STARTTLS goes missing |
| DANE | Publishing a server's key in DNSSEC-signed DNS | DANE for SMTP |
| TLSA record | The DNS record that holds the key's hash, and how to match it | DANE for SMTP |
| Raw public key | A bare key used in TLS in place of a certificate | Part 3 — Make mta1 insist |
| Deferred | Kept in the sender's queue after a temporary failure, to be tried again | Part 3 — Make mta1 insist |
| MTA-STS | A policy on a web server that asks senders to use TLS, checked with public authorities | Security lens |

## Verify

```console
labctl check dnsmail-email-transport
```

## Further consideration

1. mx2's operator wants to replace its key every 90 days without losing mail from DANE senders. In what
   order do the TLSA record and the key change, and how long must each step wait (think of the record's 30 s time to live, TTL)?
2. partner.lab can't sign its zone. MTA-STS needs no DNSSEC: what does it cost instead, and what can an
   attacker still do on the very first delivery?

## Reference

- [RFC 3207 §6](https://www.rfc-editor.org/rfc/rfc3207.html#section-6): STARTTLS and the stripping attack (Concepts, Part 1)
- [RFC 7672](https://www.rfc-editor.org/rfc/rfc7672.html): DANE for SMTP; §1.3.1 downgrade, §2.2 TLS discovery, §2.2.3 TLSA lookup, §3.1.1 DANE-EE, §4 server key management (Concepts, Parts 2–3)
- [RFC 6698](https://www.rfc-editor.org/rfc/rfc6698.html): the TLSA record and its fields (Part 2)
- [RFC 7250](https://www.rfc-editor.org/rfc/rfc7250.html): raw public keys in TLS (Part 3)
- [RFC 8461](https://www.rfc-editor.org/rfc/rfc8461.html): MTA-STS (Security lens, Further consideration)
- [RFC 8624](https://www.rfc-editor.org/rfc/rfc8624.html): DNSSEC algorithm numbers, 13 is ECDSA P-256 SHA-256; since obsoleted by RFC 9904 (Part 2)
- [Postfix: TLS_README](https://www.postfix.org/TLS_README.html): client security levels may and dane, DANE support (Concepts, Part 3)
- [Postfix: postconf(5)](https://www.postfix.org/postconf.5.html): `smtp_tls_security_level`, `smtp_dns_support_level` (Part 3)
- P. Hoffman, [RFC 3207 §4](https://www.rfc-editor.org/rfc/rfc3207.html#section-4), February 2002: STARTTLS, and why a public server must not require it (Introduction, Concepts)
- V. Dukhovni and W. Hardaker, [RFC 7672 §1.3](https://www.rfc-editor.org/rfc/rfc7672.html#section-1.3), October 2015: four reasons the web's certificate model doesn't fit mail (Concepts)
- [RFC 6698 §1.1](https://www.rfc-editor.org/rfc/rfc6698.html#section-1.1): any authority can issue for any name, and how DANE limits that (Concepts)
- [RFC 8461](https://www.rfc-editor.org/rfc/rfc8461.html): §2 why MTA-STS exists beside DANE, §10.2 blocking policy discovery (Security lens)
- [RFC 6698](https://www.rfc-editor.org/rfc/rfc6698.html) (August 2012) and [RFC 7672](https://www.rfc-editor.org/rfc/rfc7672.html) (October 2015): the TLSA record, and DANE for SMTP (Introduction)
- [Google: Email sender guidelines](https://support.google.com/a/answer/81126): TLS for transmission, from February 2024 (Introduction)
