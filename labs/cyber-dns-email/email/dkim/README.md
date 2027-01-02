# DKIM: a signature on the message

## Introduction

**What this lab does.** The Sender Policy Framework (SPF) checks which server sent a message, but only
for the domain in the envelope, and an attacker can simply use a domain of its own there.
`dnsmail-email-spf` showed SPF at work, and `dnsmail-reading-email-auth` explained the second check,
DomainKeys Identified Mail (DKIM): the sending domain signs the message itself and publishes the public
key in the Domain Name System (DNS). This lab signs `pyite.lab`'s mail and shows what the signature
proves at `partner.lab`, and what a mailing list does to it.

**Where it came from.** DKIM merged two earlier designs from two companies; the fold "two companies'
designs become one" in Concepts below tells how. Its current text is Request for Comments (RFC) 6376,
from September 2011 ([RFC 6376](https://www.rfc-editor.org/rfc/rfc6376.html)). Since February 2024,
Google requires senders of more than 5,000 messages a day to Gmail to have both SPF and DKIM ([Google's
sender guidelines](https://support.google.com/a/answer/81126)).

**Where this lab fits.** This is the second lab of the `email` series, after `dnsmail-email-spf`.
`dnsmail-email-dmarc` then ties SPF and DKIM to the From line the reader sees, and
`dnsmail-email-transport` protects the delivery itself.

## Before you start

- `dnsmail-email-spf`: pyite.lab's Sender Policy Framework (SPF) record, and mx2 refusing SPF failures.
- `dnsmail-reading-email-auth`: what DomainKeys Identified Mail (DKIM) signs, and what breaks it.
- `hardening-crypto-tls-certificates`: key pairs, and why a private key stays private.

## Scenario

mx2 now refuses mail from servers pyite.lab's SPF record doesn't list. The attacker adapts: it keeps
`From: Dana Boss <ceo@pyite.lab>` on the letter, but puts its own look-alike domain in the envelope.
You make mta1 sign every message pyite.lab sends, publish the public key in the Domain Name System
(DNS), and see what a signature proves at partner.lab, and what a mailing list does to it.

| Node | Address | Role in this lab |
|---|---|---|
| `mta1` | `192.168.3.10` | signs pyite.lab's mail (rspamd's `dkim_signing`) |
| `ns1` | `192.168.1.10` | publishes the public key under `_domainkey.pyite.lab` |
| `mx2` | `192.168.6.10` | verifies signatures (rspamd's `dkim` module) |
| `fwd1` | `192.168.7.10` | `team@lists.partner.lab` forwards to carol; `news@lists.partner.lab` adds a footer first |
| `attacker` | `198.51.100.10` | sends with `MAIL FROM` in `pyite-lab.example` |

The other nodes are as in `dnsmail-email-spf`.

## Concepts for this lab

### Signing and selectors

The signer hashes the body, puts that hash in `bh=`, then signs the chosen header fields together with
the `DKIM-Signature` header itself, and puts the signature in `b=` (Request for Comments, RFC, 6376 §3.7). `d=` is the domain
that takes responsibility; `s=`, the *selector*, says which of its keys was used. A verifier fetches the
key from a text (TXT) record at `<selector>._domainkey.<domain>` (§3.6.2). Selectors let one domain hold
several keys: one per sending service, and an old and a new one while a key is replaced.

Signers must use `rsa-sha256` with RSA (Rivest-Shamir-Adleman) keys of at least 1024 bits, and should
use 2048 (RFC 8301 §3). A 2048-bit public key is about 400 characters of Base64; one string in a TXT
record holds at most 255 (RFC 1035 §3.3), so the record is split into several strings that the
verifier joins (RFC 6376 §3.6.2.2).

Software that can't join the pieces has slowed stronger keys down. Widely used DNS configuration software
handled only one string per record, and an RSA key much longer than 1024 bits doesn't fit in one. RFC 8301 gives this as a practical
limit on key sizes, and notes that 1024-bit signatures were common and stronger ones weren't ([RFC 8301
§1](https://www.rfc-editor.org/rfc/rfc8301.html#section-1)).

### Why DKIM works this way

Ways to sign mail existed already, for people: OpenPGP, and the secure form of Multipurpose Internet
Mail Extensions (MIME), S/MIME. DKIM's authors list where they chose differently ([RFC 6376
§1](https://www.rfc-editor.org/rfc/rfc6376.html#section-1)):

- The signature goes in a header field, so that a reader whose program knows nothing about it isn't
  confused by odd text in the body.
- There is no dependency on a certificate authority or on a new service for handing out keys: the
  key is published in the domain's own DNS.
- A failed signature doesn't force a rejection.
- It signs for a domain, not a person, so a company can switch it on at its server without touching
  a single laptop.

Each choice has a cost. DKIM hides nothing: the message is as readable as before. The key is only as
trustworthy as the DNS answer that carries it, unless the zone is signed with the DNS Security
Extensions (DNSSEC). And since a failed signature proves nothing by itself, a forger loses nothing by
sending none at all. Domain-based Message Authentication, Reporting, and
Conformance (DMARC) later added a way for a domain to say what a failure should mean.

<details class="deeper"><summary>Going deeper: two companies' designs become one</summary>

DKIM merged two earlier designs: DomainKeys, from Yahoo!, and Identified Internet Mail, from Cisco. An
industry consortium produced the merged version in 2004, and an IETF working group then refined and
standardized it ([dkim.org](http://dkim.org/info/dkim-faq.html)).

The DomainKeys design was written down later for the record, by Mark Delany of Yahoo!, as a historic
document that calls itself a primary source of DKIM ([RFC
4870](https://www.rfc-editor.org/rfc/rfc4870.html)). Its name lives on in the DNS label where you publish the
key in this lab.

</details>

### Who may change the key record

Anyone who can change `s2026._domainkey.pyite.lab` can sign as pyite.lab. ns1 lets mta1 change that one
part of the zone with its own Transaction Signature (TSIG) key (RFC 8945), a shared secret for DNS
updates, and nothing else:

```text
update-policy { grant local-ddns zonesub any; grant mta1-dkim subdomain _domainkey.pyite.lab. TXT; };
```

`grant mta1-dkim subdomain _domainkey.pyite.lab. TXT` lets the holder of the key `mta1-dkim` change TXT
records at and below `_domainkey.pyite.lab`, and nothing else in the zone (BIND's `update-policy`). The
key is in `/root/dkim-update.key` on mta1, a lab test secret.

TSIG uses one secret known to both sides, which is simple and fast. It suits a pair like this, where one
mail server updates one name server. It doesn't scale to servers that talk to many others, because the
number of shared keys grows with the square of the number of parties ([RFC 8945
§1.1](https://www.rfc-editor.org/rfc/rfc8945.html#section-1.1)). DNSSEC, which anyone must be able to check,
uses key pairs instead.

## Part 1 — SPF passes for the wrong domain

**Predict.** The attacker sends with `MAIL FROM:<ceo@pyite-lab.example>` from `198.51.100.10`, and
pyite-lab.example's SPF record lists that address. What does mx2's SPF check say?

Run **Defense test: a forged From with a look-alike envelope** from **Tests**, then **mx2: rspamd's last verdicts**:

```text
scan qid=487BF4C0894 ip=198.51.100.10 envelope_from=ceo@pyite-lab.example header_from=ceo@pyite.lab action=no action symbols=[…,FORGED_SENDER{ceo@pyite.lab;ceo@pyite-lab.example;},R_SPF_ALLOW{+ip4:198.51.100.10;},…,R_DKIM_NA{},…]
```

`R_SPF_ALLOW`: SPF passed, honestly, for pyite-lab.example. carol's mailbox shows the same message as
Dana Boss's, with `spf=pass … smtp.mailfrom=ceo@pyite-lab.example`. `FORGED_SENDER` only notes that the
two senders differ, which is also true of most mailing lists. Nothing ties the From line to pyite.lab yet.

```show
title: SMTP on mx2's link
text: Run Defense test - a forged From with a look-alike envelope, then alice writes to carol, while this card is live.
live:
  link: mx2:eth1
  filter: SMTP
```

```show
title: "What happened: a look-alike envelope under a forged From line"
text: Step through the defense test as mx2's rspamd logged it.
tables:
  "mx2: rspamd's verdict":
    columns: [item, value]
    rows: []
simulate:
  - caption: The attacker's server, 198.51.100.10, connects to mx2. The envelope says MAIL FROM ceo@pyite-lab.example, the attacker's own look-alike domain.
    send: [{path: [attacker, mx2], label: "envelope: pyite-lab.example", color: "#c92a2a", pdu: {proto: SMTP command, Command: "MAIL FROM", Address: "<ceo@pyite-lab.example>"}}]
    tables: {"mx2: rspamd's verdict": {set: [[envelope_from, ceo@pyite-lab.example]]}}
  - caption: Inside the message, the From line says ceo@pyite.lab, Dana Boss. That is the line carol reads.
    send: [{path: [attacker, mx2], label: "From: ceo@pyite.lab", color: "#c92a2a"}]
    tables: {"mx2: rspamd's verdict": {set: [[header_from, ceo@pyite.lab]]}}
  - caption: rspamd's SPF check passes, R_SPF_ALLOW, for pyite-lab.example. FORGED_SENDER notes only that the two senders differ, which most mailing lists do too.
    tables: {"mx2: rspamd's verdict": {set: [[SPF, pass for pyite-lab.example], [FORGED_SENDER, senders differ]]}}
  - caption: rspamd's action is no action. The message lands in carol's mailbox as Dana Boss's, with spf=pass, and nothing yet ties its From line to pyite.lab.
    ports: {mx2:eth1: {text: no action, tone: warn}}
    tables: {"mx2: rspamd's verdict": {set: [[action, no action]]}}
```

```quiz
question: "Why does SPF pass for the attacker's message?"
choices:
  - text: "SPF checks the envelope domain, pyite-lab.example, whose own record lists the attacker's address"
    correct: true
    why: "SPF answers only 'may this address send for the envelope's domain?'. The From line isn't part of the question."
  - text: "mx2 doesn't check SPF for mail from 198.51.100.10"
    why: "It does: R_SPF_ALLOW is that check's result."
  - text: "pyite.lab's -all doesn't apply to external servers"
    why: "pyite.lab's record is never consulted; the envelope names another domain."
```

## Part 2 — Sign at mta1

**Task 1.** Make a 2048-bit key pair for selector `s2026`, readable by rspamd only, and tell rspamd to
sign pyite.lab's mail with it:

```bash on:mta1
mkdir -p /var/lib/rspamd/dkim
rspamadm dkim_keygen -d pyite.lab -s s2026 -b 2048 -k /var/lib/rspamd/dkim/pyite.lab.s2026.key > /root/s2026.txt
chown rspamd:rspamd /var/lib/rspamd/dkim/pyite.lab.s2026.key
chmod 600 /var/lib/rspamd/dkim/pyite.lab.s2026.key
cat > /etc/rspamd/local.d/dkim_signing.conf <<'CONF'
domain {
  pyite.lab {
    selector = "s2026";
    path = "/var/lib/rspamd/dkim/pyite.lab.s2026.key";
  }
}
CONF
kill -HUP $(pgrep -f 'rspamd: main')
```

`rspamadm dkim_keygen` writes the private key to `-k` and prints the DNS record to standard output
(kept in `/root/s2026.txt`). Mode `600` with owner `rspamd`: only the signer reads it. rspamd signs mail
from addresses in `local_addrs` (mta1's own and alice's network) when the From domain is in this list.

```show
title: Signed, but no key to check it with
text: Simulated. alice's mail after Task 1, before Task 2.
start:
  ports:
    mta1:eth1: {text: "signs s2026", tone: info}
simulate:
  - caption: alice's computer hands her mail to mta1. rspamd hashes the body, signs it with the new private key, and adds DKIM-Signature.
    send: [{path: [clients, r1, mta1], label: "alice's mail"}]
  - caption: mta1 delivers it to mx2 with the signature on top.
    send: [{path: [mta1, r1, attacker, mx2], label: "DKIM-Signature d=pyite.lab s=s2026", pdu: {proto: DKIM-Signature, d: pyite.lab, s: s2026, a: rsa-sha256}}]
  - caption: mx2 asks for TXT s2026._domainkey.pyite.lab. There is no such record yet, so it can't check anything.
    send: [{path: [mx2, attacker, r1, resolver], label: "TXT s2026._domainkey?", pdu: {proto: DNS query, Name: s2026._domainkey.pyite.lab, Type: TXT}}]
    ports: {mx2:eth1: {text: "dkim=none (no key)", tone: warn}}
```

Run **alice writes to carol** and read the new header in carol's copy:

```text
DKIM-Signature: v=1; a=rsa-sha256; c=relaxed/relaxed; d=pyite.lab; s=s2026; t=1797600090;
	h=from:from:reply-to:subject:subject:date:date:message-id:message-id:to:to:cc;
	bh=ufhECHOdJLnTcSVCWNytzNIuXkPrvpq5cBkIC//F5vg=; b=p7iEgWsuMcNsVbtrOqa8eEgQ…
```

Each header name in `h=` appears twice: the second, which has no field to match, signs that no
further copy may be added (RFC 6376 §5.4.2), so nobody can slip in a second From line. Its
`Authentication-Results` says `dkim=none ("invalid DKIM record") header.d=pyite.lab header.s=s2026`:
mx2 found the signature but no key to check it with.

```quiz
question: "Why is the private key mode 600 and owned by rspamd?"
choices:
  - text: "Anyone who reads it can sign mail as pyite.lab, and DMARC will trust that signature"
    correct: true
    why: "The key is the domain's identity for DKIM. A leaked key means replacing it under a new selector."
  - text: "rspamd refuses to start otherwise"
    why: "rspamd only needs to read it; the mode protects the key from everyone else."
  - text: "So that mx2 can fetch it"
    why: "mx2 fetches the public key from DNS; the private key never leaves mta1."
```

## Part 3 — Publish the key, and break it with a list

**Task 2.** Publish the public key, using mta1's own update key:

```bash on:mta1
p=$(openssl rsa -in /var/lib/rspamd/dkim/pyite.lab.s2026.key -pubout -outform DER 2>/dev/null | base64 -w0)
nsupdate -k /root/dkim-update.key <<NS
server 192.168.1.10
zone pyite.lab
update delete s2026._domainkey.pyite.lab. TXT
update add s2026._domainkey.pyite.lab. 30 TXT "v=DKIM1; k=rsa; p=$(echo "$p" | cut -c1-200)" "$(echo "$p" | cut -c201-)"
send
NS
```

`openssl rsa -pubout -outform DER` takes the public half in binary; `base64 -w0` writes it on one line.
`cut` splits it into two strings. Run **alice writes to carol** again:

```text
Authentication-Results: mx2.partner.lab; dkim=pass header.d=pyite.lab header.s=s2026 header.b=KbhlnjKU; dmarc=none; spf=pass (…) smtp.mailfrom=alice@pyite.lab
```

Now run **alice writes to the news list**. fwd1's list adds a footer and sends the post to carol from
its own envelope address, `news-bounces@lists.partner.lab`:

```show
title: The list keeps the signature and changes the body
text: Simulated. alice's post to news@lists.partner.lab.
start:
  ports:
    fwd1:eth1: {text: "adds a footer", tone: warn}
simulate:
  - caption: mta1 signs alice's post (bh = the hash of her body) and sends it to fwd1, the MX of lists.partner.lab.
    send: [{path: [mta1, r1, fwd1], label: "signed post", pdu: {proto: DKIM-Signature, d: pyite.lab, s: s2026, bh: "hash of alice's body"}}]
  - caption: The list appends its footer and resends to carol with MAIL FROM news-bounces@lists.partner.lab.
    send: [{path: [fwd1, r1, attacker, mx2], label: "post + footer", color: "#e8590c"}]
  - caption: mx2 hashes the body it got. It isn't the body that was signed, so the signature fails. SPF passes, for lists.partner.lab.
    ports: {mx2:eth1: {text: "dkim=fail", tone: bad}}
```

```show
title: Two results for one signature, in carol's mailbox
text: rspamd's Authentication-Results on mx2 for alice's direct mail and for her post through the list.
simplifies: "Only each message's Authentication-Results line, from the README's run; the date and sender lines are cut, the SPF reason of the direct mail too, and long lines are broken."
scene: {type: terminal, host: "mx2", prompt: "#", from: "dnsmail-email-dkim README run, rspamd on mx2 (mailbox carol)"}
simulate:
  - caption: After Task 2, alice writes to carol directly. The key is in DNS now, and the body is the one mta1 signed, so the signature checks out.
    run:
      cmd: mailbox carol | head -24
      out: |
        mx2.partner.lab; dkim=pass header.d=pyite.lab header.s=s2026 header.b=KbhlnjKU;
          dmarc=none; spf=pass (…) smtp.mailfrom=alice@pyite.lab
      hl: {"dkim=pass": ok}
  - caption: The same signature, after the list added its footer. mx2 hashed the body it got, the hash isn't the one signed (bh=), so the check fails on the body hash.
    run:
      cmd: mailbox carol | head -24
      out: |
        dkim=fail ("body hash did not verify") header.d=pyite.lab header.s=s2026
          header.b=RPioGjzn; dmarc=none;
      hl: {"body hash did not verify": bad}
  - caption: SPF passes, but for the list's own envelope domain, lists.partner.lab, not for pyite.lab. Neither result vouches for alice's From line any more.
    run:
      out: |
        spf=pass (mx2.partner.lab: domain of news-bounces@lists.partner.lab
          designates 192.168.7.10 as permitted sender) smtp.mailfrom=news-bounces@lists.partner.lab
      hl: {"news-bounces@lists.partner.lab": warn}
```

```text
dkim=fail ("body hash did not verify") header.d=pyite.lab header.s=s2026 header.b=RPioGjzn; dmarc=none;
spf=pass (mx2.partner.lab: domain of news-bounces@lists.partner.lab designates 192.168.7.10 as permitted sender) smtp.mailfrom=news-bounces@lists.partner.lab
```

`c=relaxed/relaxed` forgives changed whitespace, not new text (RFC 6376 §3.4.4). Run **alice writes to
team@lists.partner.lab** too: the plain forward keeps alice's envelope, so SPF fails at mx2 and the
rule from `dnsmail-email-spf` refuses it, though its signature is intact. The bounce is in alice's
mailbox on mx1 (**pyite.lab mailboxes**). `dnsmail-email-dmarc` fixes that.

Why forgive anything at all? Because mail servers do tidy up messages on the way, and most signers don't
mind small changes, while a few want any change to be noticed. The authors therefore defined two
settings for the header and two for the body ([RFC 6376
§3.4](https://www.rfc-editor.org/rfc/rfc6376.html#section-3.4)). "Relaxed" was meant for harmless rewrapping
and spacing. A footer is not a spacing or wrapping change, so neither setting lets it through.

### What happened

In our run alice's direct mail went from `dkim=none` (no signature), to `dkim=none ("invalid DKIM
record")` (signed, no key published), to `dkim=pass`. The list copy failed on the body hash, and the
forward was refused for SPF while carrying a valid signature.

```quiz
question: "Suppose mta1 added l=<body length> to its signatures, so the list's footer no longer broke them. What's the risk?"
choices:
  - text: "Anyone can append their own text, a link for example, to a message signed by pyite.lab"
    correct: true
    why: "l= signs only the first N bytes of the body. RFC 6376 §8.2 warns that additions after them still verify."
  - text: "None: the original text is still protected"
    why: "It is, but the reader can't tell which part was signed."
  - text: "The signature becomes too large for DNS"
    why: "l= is in the message header; the key record doesn't change."
```

## Security lens

- A signature proves which domain signed, not that the From line matches: the attacker can sign its own
  messages as `pyite-lab.example` and still write `From: ceo@pyite.lab`. DMARC's alignment check closes that.
- The private key is the domain's mail identity. Rotate it by publishing a new selector, switching the
  signer, and removing the old record after a few days. `dig TXT s2026._domainkey.pyite.lab` shows what
  receivers see.
- Whoever can update `_domainkey` can sign as you: keep those updates on a narrow key, as ns1's
  `update-policy` does, and watch ns1's log for updates (`grep update /var/log/named.log`).
- A signed message can be *replayed*: sent again, unchanged, to many recipients. The signature still
  verifies, so receivers also look at volume and reputation.

## Summary

- You made a key pair, set mta1 to sign pyite.lab's mail, and published the public key in DNS under
  a selector.
- The look-alike envelope passed SPF honestly, because SPF asks only about the envelope's domain.
- A signature shows which domain signed, and that the body and the signed headers are unchanged. It
  doesn't show that the From header is true.
- The receiver builds the key's name in DNS from the selector and domain that the signature itself
  carries. With no key there, it can check nothing.
- A list that adds a footer changes the body, so the body hash no longer matches. A plain forward
  leaves the signature intact.
- Relaxed canonicalization forgives changes in spacing, not new text.
- The private key is the domain's mail identity, and so is the right to change its key record. You
  kept each with a single holder.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Selector | The name that says which of a domain's keys made a signature | Signing and selectors |
| Signing domain | The domain that takes responsibility for the message | Signing and selectors |
| Body hash | The fingerprint of the body that the signature covers | Signing and selectors |
| TSIG | A secret shared by two parties, used here to allow DNS updates | Who may change the key record |
| Update policy | BIND's rules for which key may change which names and record types | Who may change the key record |
| Canonicalization | Normalizing a message before hashing it, so that harmless changes don't matter | Part 3 — Publish the key, and break it with a list |
| Replay | Sending a signed message again, unchanged, to many recipients | Security lens |

## Verify

```console
labctl check dnsmail-email-dkim
```

## Further consideration

1. pyite.lab's newsletter service, ticket system and office suite all send as pyite.lab. Would you give
   each its own selector and key, or share one? What does each choice cost when one service is breached?
2. Ed25519 signatures (RFC 8463) are much shorter. Why do signers that use them still add an RSA
   signature next to them?

## Reference

- [RFC 6376](https://www.rfc-editor.org/rfc/rfc6376.html): DKIM; §3.4 canonicalization, §3.5 the signature header, §3.6 the key record, §3.7 hashing, §5.4.2 signing absent headers, §8.2 the l= risk (Concepts, Parts 2–3)
- [RFC 8301 §3](https://www.rfc-editor.org/rfc/rfc8301.html#section-3): rsa-sha256 only, 1024-bit minimum, 2048 recommended (Concepts)
- [RFC 8463](https://www.rfc-editor.org/rfc/rfc8463.html): Ed25519-SHA256 for DKIM (Further consideration)
- [RFC 8945](https://www.rfc-editor.org/rfc/rfc8945.html): TSIG, keys for DNS updates (Concepts)
- [RFC 1035 §3.3](https://www.rfc-editor.org/rfc/rfc1035.html#section-3.3): character-strings of at most 255 octets (Concepts)
- [rspamd: DKIM signing module](https://docs.rspamd.com/modules/dkim_signing): domain, selector and path (Part 2)
- [rspamd: DKIM module](https://docs.rspamd.com/modules/dkim): verification and the R_DKIM_ symbols (Parts 1, 3)
- [BIND 9 reference: update-policy](https://bind9.readthedocs.io/en/v9.18.49/reference.html): grant rules by key, name and type (Concepts)
- [BIND 9: nsupdate](https://bind9.readthedocs.io/en/v9.18.49/manpages.html#nsupdate-dynamic-dns-update-utility): `-k` with a TSIG key file (Part 3)
- D. Crocker, T. Hansen and M. Kucherawy, [RFC 6376 §1](https://www.rfc-editor.org/rfc/rfc6376.html#section-1), September 2011: how DKIM differs from earlier ways of signing mail (Introduction, Concepts)
- [dkim.org: frequently asked questions](http://dkim.org/info/dkim-faq.html): the merger of DomainKeys and Identified Internet Mail (Concepts)
- M. Delany, [RFC 4870, DomainKeys](https://www.rfc-editor.org/rfc/rfc4870.html), May 2007, Historic: Yahoo!'s design and DKIM's primary source (Concepts)
- [Google: Email sender guidelines](https://support.google.com/a/answer/81126): SPF and DKIM for bulk senders, from February 2024 (Introduction)
