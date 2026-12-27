# Who may send as you: SPF, DKIM, DMARC and secure transport

Anyone can send an email that says it comes from your boss. The Simple Mail Transfer Protocol (SMTP),
which carries every email between servers, has no idea who is allowed to use a domain's name. Three
records in the Domain Name System (DNS) were added over twenty years to fix that, each answering a
different question, and two more make sure that the delivery itself can't be read or changed on the
way. This lesson explains all five, the way a receiving server uses them, and where each one stops.
`dnsmail-primer` gave the short version; the labs in `dnsmail-email` build every piece on two lab
domains, `pyite.lab` and `partner.lab`, with an attacker in between.

## How mail is delivered

### Servers, hops and the MX record

When alice at `pyite.lab` writes to carol at `partner.lab`, her mail program hands the message to her
own organization's outgoing server, a Mail Transfer Agent (MTA): `mta1` in the labs. `mta1` asks DNS
which server takes mail for `partner.lab`. The answer is a Mail Exchanger (MX) record:

```text
$ dig +short MX partner.lab
10 mx2.partner.lab.
```

The number is a preference (lower is tried first); the name is the server. `mta1` opens a Transmission
Control Protocol (TCP) connection to `mx2.partner.lab` on port 25 and hands the message over. That is
one *hop*. Mail can take several: a list server, a forwarder or a security gateway each receive the
message and send it on. Every server that takes the message adds a `Received:` line at the top, so the
lines read bottom-up are the path the message took (RFC 5321 §4.4):

```text
Received: from mta1.pyite.lab (unknown [192.168.3.10])
        by mx2.partner.lab (Postfix) with ESMTPS id E194D4C0845
        for <carol@partner.lab>; Fri, 18 Dec 2026 13:05:52 +0000 (UTC)
```

`from` is the name the sender gave and, in brackets, the address the connection really came from.
`by` is the server that wrote the line. `with ESMTPS` means the hop used Extended SMTP over TLS
(Transport Layer Security, encryption); `ESMTP` alone means it was sent in clear.

### The envelope and the letter

An SMTP delivery has two layers, and the difference matters for everything that follows. Think of a
paper letter: the envelope has an address and a return address that the post office reads; inside, the
letter has its own letterhead and signature that only the reader sees. Nothing forces the two to agree.

| Layer | Where | What it says | Who reads it |
|---|---|---|---|
| Envelope | SMTP commands `MAIL FROM:` and `RCPT TO:` (RFC 5321 §3.3) | where bounces go, and who to deliver to | the servers |
| Message | header fields `From:`, `To:`, `Subject:` (RFC 5322 §3.6) | who wrote it, as the reader's mail program shows it | the person |

Here is the session `curl` holds with `mx2` in `dnsmail-email-spf` when the attacker forges a mail from
the boss (lines starting `>` are the client's, `<` the server's):

```text
< 220 mx2.partner.lab ESMTP
> EHLO attacker
< 250-mx2.partner.lab
< 250-STARTTLS
> MAIL FROM:<ceo@pyite.lab>              the envelope sender
< 250 2.1.0 Ok
> RCPT TO:<carol@partner.lab>            the envelope recipient
< 250 2.1.5 Ok
> DATA
< 354 End data with <CR><LF>.<CR><LF>
> From: Dana Boss <ceo@pyite.lab>              the header carol sees
> Subject: Urgent: wire transfer today
< 250 2.0.0 Ok: queued as 4D0BA494D6C
```

Neither `ceo@pyite.lab` was checked. SMTP accepts both from anyone who connects (RFC 5321 §7.1 says so
in its security section). The receiver's server adds an `Authentication-Results:` header (RFC 8601)
that records what it checked and how it came out; with nothing published, it reads `spf=none`,
`dkim=none`, `dmarc=none`.

```show
title: The envelope and the letter travel together, unchecked
text: Step through one ordinary message from alice to carol, and what each server was told.
simplifies: The EHLO answers and the TLS setup between the servers are left out; the letter's body is cut.
scene:
  type: ladder
  from: "dnsmail-email-spf, throwaway run: curl -v on clients, Postfix logs on mta1 and mx2"
  parties: [{clients: "alice's computer"}, {mta1: mta1.pyite.lab}, {mx2: mx2.partner.lab}]
tables:
  "what the servers were told":
    columns: [field, value, read by]
    rows: []
simulate:
  - caption: alice's mail program connects to her own server, mta1, and gives the envelope sender, the return address the servers use for bounces.
    send:
      - {from: mta1, to: clients, label: "hello: 220 mta1.pyite.lab ESMTP"}
      - {from: clients, to: mta1, label: "sender: MAIL FROM:<alice@pyite.lab>", at: 0.6, pdu: {proto: SMTP command, Command: "MAIL FROM", Address: "<alice@pyite.lab>"}}
      - {from: mta1, to: clients, label: "accepted: 250 2.1.0 Ok", at: 1.2}
    tables: {"what the servers were told": {set: [[envelope sender, "alice@pyite.lab", the servers]]}}
  - caption: Then the envelope recipient.
    send:
      - {from: clients, to: mta1, label: "for: RCPT TO:<carol@partner.lab>"}
      - {from: mta1, to: clients, label: "accepted: 250 2.1.5 Ok", at: 0.6}
    tables: {"what the servers were told": {set: [[envelope recipient, "carol@partner.lab", the servers]]}}
  - caption: After DATA comes the letter itself, with its own From header. Nothing ties it to the envelope; here they agree only because alice wrote both.
    send:
      - {from: clients, to: mta1, label: "the letter comes next: DATA"}
      - {from: clients, to: mta1, label: "From: Alice <alice@pyite.lab> …", color: "#e8590c", at: 0.6, pdu: {proto: SMTP message, From: "Alice <alice@pyite.lab>", To: carol@partner.lab, Subject: "Lunch on Friday? 19:45:08"}}
      - {from: mta1, to: clients, label: "queued: 250 2.0.0 … A9D06542B95", at: 1.2}
    tables: {"what the servers were told": {set: [[header From, "Alice <alice@pyite.lab>", carol]]}}
  - caption: mta1 hands the message to mx2, the server for partner.lab, with the same envelope sender. mx2 queues it under its own ID.
    send:
      - {from: mta1, to: mx2, label: "passes it on: MAIL FROM:<alice@…>"}
      - {from: mx2, to: mta1, label: "queued: 250 2.0.0 … 062B0542CA0", at: 0.8}
  - caption: mx2 records what it checked in Authentication-Results. In this run pyite.lab had published only SPF, so the envelope's domain passed, and nothing looked at the From header at all.
    mark: {mx2: {text: "SPF passed, no DKIM", tone: info}}
```

```quiz
question: "A message shows From: Dana Boss <ceo@pyite.lab>, but its envelope sender was bounce@mailer.example. Which one does the reader see?"
choices:
  - text: "The From header, ceo@pyite.lab"
    correct: true
    why: "Mail programs show the header From. The envelope sender only decides where bounces go, and most people never see it."
  - text: "The envelope sender, because the servers checked it"
    why: "Servers use the envelope for routing and bounces; SMTP itself checks neither."
  - text: "Both, side by side"
    why: "Some programs show 'on behalf of' hints, but the From header is what the reader takes as the sender."
```

### Why nobody checked: from 1982 to 2015

Picture the mail system of 1982. Jonathan Postel's RFC 821 (August 1982), the first SMTP standard,
says the argument to `MAIL FROM` is a reverse-path that names who the mail is from, and a return route
for error notices. Nothing in it checks that claim, and it has no security section at all. Any host
could name any sender, and the receiving server would take it.

That openness was abused once mail carried advertising in bulk. RFC 2505 (February 1999), a Best
Current Practice for mail servers, says unsolicited bulk mail had grown considerably in a short time and
had become a serious threat to Internet mail. It warns that the name a server gives in its `HELO` greeting
and the `MAIL FROM` address are easily and often forged, so a server can't rely on them to decide whom
to relay for. Its first advice was to stop relaying mail for strangers; nothing yet let a domain say who
might use its name.

The fixes came one question at a time, each published in DNS by the domain owner. **SPF (RFC 4408,
Experimental, April 2006) let a domain list the servers allowed to use it in the envelope; DKIM (RFC
4871, May 2007) let a domain sign the letter and take responsibility for it; DMARC (RFC 7489, March
2015) tied both to the From header the reader sees and let the domain say what to do on failure.** SPF
moved to the Standards Track as RFC 7208 (2014), and DKIM's current text is RFC 6376 (2011). The next
three Parts follow that order.

```show
title: From "any sender" to three checks
text: Step through the documents that took SMTP from trusting every sender to three checks in DNS.
simplifies: "Sender ID, a rival to SPF named in RFC 4408's note from the IETF's steering group, and the reporting RFCs are left out; dates are the publication months on each RFC."
scene: {type: table, from: "RFC 821 (1982), RFC 2505 (1999), RFC 4408 (2006), RFC 4871 (2007), RFC 7489 (2015), RFC 9989 (2026)"}
tables:
  "who may send as a domain":
    columns: [year, RFC, what it says or adds]
    rows: []
simulate:
  - caption: "1982: RFC 821's MAIL FROM names who the mail is from, and nothing checks it. Any host can claim any sender."
    tables: {"who may send as a domain": {set: [["1982", "RFC 821 (SMTP)", "MAIL FROM taken on trust"]]}}
    mark: {"who may send as a domain": {"1982": bad}}
  - caption: "1999: RFC 2505 calls bulk unsolicited mail a serious threat, and says the greeting name and MAIL FROM are easily and often forged."
    tables: {"who may send as a domain": {set: [["1999", "RFC 2505 (BCP 30)", "senders easily forged"]]}}
    mark: {"who may send as a domain": {"1999": bad}}
  - caption: "2006: SPF lets the domain publish which servers may use it in the envelope sender."
    tables: {"who may send as a domain": {set: [["2006", "RFC 4408 (SPF)", "allowed servers, envelope"]]}}
    mark: {"who may send as a domain": {"2006": warn}}
  - caption: "2007: DKIM lets the domain sign the message, so a receiver can check who took responsibility for it."
    tables: {"who may send as a domain": {set: [["2007", "RFC 4871 (DKIM)", "a signature on the letter"]]}}
    mark: {"who may send as a domain": {"2007": warn}}
  - caption: "2015: DMARC ties SPF and DKIM to the From header and publishes a policy. In the end, RFC 9989 (2026) made DMARC a standard."
    tables: {"who may send as a domain": {set: [["2015", "RFC 7489 (DMARC)", "From must align; a policy"], ["2026", "RFC 9989 (DMARC)", "DMARC on Standards Track"]]}}
    mark: {"who may send as a domain": {"2015": ok, "2026": ok}}
```

## SPF: which servers may send for a domain

### The idea

The Sender Policy Framework (SPF, RFC 7208) lets a domain publish, in DNS, the list of servers allowed to
use it in the **envelope** sender. The receiving server takes the domain of `MAIL FROM`, fetches that
domain's TXT record, and compares the connecting address with the list. It's like a company telling the
post office "our letters only ever leave from these two post boxes".

```text
pyite.lab.  30  IN  TXT  "v=spf1 ip4:192.168.3.10 -all"
```

The record is read left to right, one *mechanism* at a time; the first one that matches decides
(RFC 7208 §4.6.2). Each mechanism has a *qualifier* in front: `+` (pass, the default), `-` (fail),
`~` (softfail) or `?` (neutral).

| Mechanism | Matches when the sending address is | Example |
|---|---|---|
| `ip4:` / `ip6:` | in this address or prefix | `ip4:192.168.3.10`, `ip4:192.0.2.0/24` |
| `a` / `mx` | an address of this domain's A records, or of its MX hosts | `mx` (our inbound servers send too) |
| `include:` | allowed by another domain's SPF record | `include:_spf.mailer.example` (a mailing service) |
| `all` | anything: the catch-all at the end | `-all` (everything else fails) |

So for `v=spf1 ip4:192.168.3.10 -all`, a connection from `192.168.3.10` passes, and every other address
fails. A receiver turns that into one of seven results (RFC 7208 §2.6): `pass`, `fail`, `softfail`,
`neutral`, `none` (no record), `temperror` (DNS timed out) and `permerror` (the record is broken).

### `-all` or `~all`, and the 10-lookup limit

`-all` is "fail": the domain says plainly that other servers aren't it. `~all` is "softfail": "probably
not us", which receivers usually take as a hint rather than a reason to refuse. Domains often start with
`~all` while they find every service that sends in their name (a newsletter tool, a ticket system), then
move to `-all`.

Every `include`, `a`, `mx`, `ptr`, `exists` and `redirect` costs DNS lookups, and the receiver must stop
after 10 of them and return `permerror` (RFC 7208 §4.6.4). The limit protects receivers from a record
that makes them do a lot of work. A domain that includes five mailing services, each including others,
crosses it without noticing, and then SPF stops working for all its mail at once.

### What SPF doesn't do

SPF checks only the envelope. It says nothing about the `From:` header carol sees. An attacker who owns
`pyite-lab.example` can publish SPF for its own server, send with `MAIL FROM:<ceo@pyite-lab.example>`
and `From: Dana Boss <ceo@pyite.lab>`, and SPF passes, for the attacker's domain. And when a server forwards a
message without changing the envelope, the next receiver sees the forwarder's address, which isn't in
the original domain's list, so SPF fails for perfectly good mail.

```show
title: "SPF: the receiver checks the envelope's domain against its own DNS"
text: Step through mx2 checking two deliveries that both say they are from pyite.lab.
simplifies: The resolver's own lookups and caching are left out; rspamd stands for mx2's checking software.
stage:
  nodes:
    mta1: {at: [60, 60], kind: server, label: 192.168.3.10}
    attacker: {at: [60, 230], kind: server, label: 198.51.100.10}
    mx2: {at: [420, 145], kind: server, label: mx2 + rspamd}
    dns: {at: [760, 145], kind: cloud, label: DNS (resolver)}
  links: [mta1-mx2, attacker-mx2, mx2-dns]
tables:
  "mx2: SPF results":
    columns: [from address, MAIL FROM, result]
    rows: []
simulate:
  - caption: mta1 delivers alice's mail. The envelope sender is alice@pyite.lab, so mx2 asks for pyite.lab's SPF record.
    send:
      - {from: mta1, to: mx2, label: "MAIL FROM alice@", pdu: {proto: SMTP command, Command: "MAIL FROM", Address: "<alice@pyite.lab>"}}
      - {from: mx2, to: dns, label: "TXT pyite.lab?", pdu: {proto: DNS query, Name: pyite.lab, Type: TXT}}
  - caption: The answer lists 192.168.3.10, and ends in -all. The connection came from 192.168.3.10, so the first mechanism matches.
    send: [{from: dns, to: mx2, label: "v=spf1 ip4:… -all", color: "#2b8a3e", pdu: {proto: DNS answer, Name: pyite.lab, TXT: "v=spf1 ip4:192.168.3.10 -all"}}]
    tables: {"mx2: SPF results": {set: [["192.168.3.10", "alice@pyite.lab", "pass"]]}}
  - caption: The attacker sends with the same envelope domain from 198.51.100.10. No mechanism lists that address, so -all decides.
    send: [{from: attacker, to: mx2, label: "MAIL FROM ceo@", color: "#c92a2a", pdu: {proto: SMTP command, Command: "MAIL FROM", Address: "<ceo@pyite.lab>"}}]
    tables: {"mx2: SPF results": {set: [["198.51.100.10", "ceo@pyite.lab", "fail"]]}}
  - caption: With its own look-alike domain in the envelope, the attacker passes SPF, for pyite-lab.example. The From header still says pyite.lab, and SPF never looked at it.
    send: [{from: attacker, to: mx2, label: "MAIL FROM ceo@pyite-lab…", color: "#e8590c", pdu: {proto: SMTP command, Command: "MAIL FROM", Address: "<ceo@pyite-lab.example>"}}]
    tables: {"mx2: SPF results": {set: [["198.51.100.10 ", "ceo@pyite-lab.example", "pass (for the attacker's domain)"]]}}
```

```quiz
question: "pyite.lab publishes v=spf1 ip4:192.168.3.10 -all. A newsletter service at 203.0.113.5 starts sending pyite.lab's newsletters with MAIL FROM news@pyite.lab. What do receivers' SPF checks say?"
choices:
  - text: "fail: 203.0.113.5 isn't listed, and -all fails the rest"
    correct: true
    why: "The record must list every sender in the envelope's name, often with include: for a service; this is why domains collect senders before moving to -all."
  - text: "pass: SPF only checks the From header, which is right"
    why: "SPF checks the envelope sender's domain against the connecting address; the header is DMARC's business."
  - text: "none: the service has no SPF record of its own"
    why: "The domain checked is the envelope's, pyite.lab, which does have a record."
```

## DKIM: a signature on the message

### The idea

DomainKeys Identified Mail (DKIM, RFC 6376) works on the letter, not the envelope. The sending server
computes a digital signature over the message body and chosen header fields with a private key, and adds
it as a `DKIM-Signature:` header. The public key is published in DNS. Any receiver can fetch it and check
that the signature fits the message: then it knows that the domain in the signature's `d=` tag signed
it, and that the signed parts weren't changed on the way. A wax seal on a letter is the old version: the
seal's crest says whose it is, and a broken seal shows tampering.

Here is the signature `mta1` adds in `dnsmail-email-dkim`, shortened:

```text
DKIM-Signature: v=1; a=rsa-sha256; c=relaxed/relaxed; d=pyite.lab; s=s2026; t=1797598957;
        h=from:from:reply-to:subject:subject:date:date:message-id:message-id:to:to:cc;
        bh=kG1u0rJb1XmW…; b=Z7LiJiEuv8…
```

| Tag | Meaning (RFC 6376 §3.5) |
|---|---|
| `v=1` | the version |
| `a=rsa-sha256` | the algorithm: an RSA (Rivest-Shamir-Adleman) signature over a SHA-256 (Secure Hash Algorithm) hash |
| `c=relaxed/relaxed` | canonicalisation of the header and of the body: how whitespace is normalized before hashing |
| `d=pyite.lab` | the signing domain: who takes responsibility for the message |
| `s=s2026` | the selector: which of the domain's keys to fetch |
| `h=` | the header fields that are signed, in order; a name listed twice also signs that no second copy is added later |
| `bh=` | the hash of the body |
| `b=` | the signature itself, over the listed headers and the `DKIM-Signature` header with `b=` empty |

The receiver fetches the key from `<selector>._domainkey.<domain>`:

```text
$ dig +short TXT s2026._domainkey.pyite.lab
"v=DKIM1; k=rsa; p=MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA…" "…IDAQAB"
```

`k=rsa` is the key type and `p=` the public key, in Base64. A 2048-bit key doesn't fit the 255-character
limit of one TXT string, so it is published as several strings that the receiver joins. Selectors exist so
a domain can have several keys at once: one per sending service, and a new one during a key change.

### Which keys

RFC 8301 (2018) retired the older `rsa-sha1`: signers must use `rsa-sha256`, with RSA keys of at least 1024
bits, and should use at least 2048. RFC 8463 added `ed25519-sha256`, with much shorter keys, but a signer
that uses it alone today risks receivers that can't verify it, so it is usually added next to an RSA
signature.

### What breaks a signature

Any change to the body or a signed header after signing makes the check fail. *Relaxed* canonicalisation
(RFC 6376 §3.4.2, §3.4.4) forgives changes in whitespace and header case, which some servers make; it
doesn't forgive a mailing list that adds a footer or puts `[team]` in the subject. The `l=` tag, which
signs only the first N bytes of the body, would survive a footer, but anyone can then append their own
text to a signed message, so RFC 6376 §8.2 warns against it. In `dnsmail-email-dkim`, the
`news@lists.partner.lab` list adds a footer and mx2 reports `dkim=fail ("body hash did not verify")`.

```show
title: "DKIM: sign at the sender, verify at the receiver, break at a list"
text: Step through one signed message going directly, and one through a list that adds a footer.
simplifies: The hash and signature are named, not computed; the list resends with its own envelope sender, as list software does.
stage:
  nodes:
    mta1: {at: [60, 60], kind: server, label: mta1 (signs)}
    dns: {at: [420, 0], kind: cloud, label: DNS}
    mx2: {at: [780, 60], kind: server, label: mx2 (verifies)}
    list: {at: [420, 220], kind: server, label: news list (footer)}
  links: [mta1-mx2, mx2-dns, mta1-list, list-mx2]
tables:
  "mx2: DKIM results":
    columns: [path, body hash, result]
    rows: []
simulate:
  - caption: mta1 hashes the body (bh=), signs the hash and the listed headers with pyite.lab's private key (b=), and adds the DKIM-Signature header.
    send: [{from: mta1, to: mx2, label: "signed message", pdu: {proto: DKIM-Signature, d: pyite.lab, s: s2026, a: rsa-sha256, bh: "hash of the body"}}]
  - caption: mx2 reads d= and s= and fetches the public key from s2026._domainkey.pyite.lab.
    send:
      - {from: mx2, to: dns, label: "TXT s2026._domainkey?", pdu: {proto: DNS query, Name: s2026._domainkey.pyite.lab, Type: TXT}}
      - {from: dns, to: mx2, label: "v=DKIM1; k=rsa; p=…", color: "#2b8a3e"}
  - caption: The body hashes to bh= and the signature checks out with the key. dkim=pass for d=pyite.lab.
    tables: {"mx2: DKIM results": {set: [[direct, matches, "pass"]]}}
  - caption: The same message posted to the news list. The list appends its footer to the body and sends it on.
    send:
      - {from: mta1, to: list, label: "signed message"}
      - {from: list, to: mx2, label: "message + footer", color: "#e8590c", pdu: {proto: DKIM-Signature, d: pyite.lab, s: s2026, bh: "hash of the old body"}}
  - caption: mx2 hashes the new body. It no longer matches bh=, so the signature fails, though nobody meant harm.
    tables: {"mx2: DKIM results": {set: [[via the list, "doesn't match", "fail (body hash)"]]}}
```

```quiz
question: "An attacker copies a real DKIM-signed message from pyite.lab and changes the amount in the body before resending it. What does the receiver find?"
choices:
  - text: "dkim=fail: the body no longer hashes to bh="
    correct: true
    why: "The signature covers the body hash; changing one character changes the hash, and the attacker can't sign a new one without the private key."
  - text: "dkim=pass: the signature header is still there and the key in DNS is real"
    why: "The key is real, but it verifies a signature over the original content, not over the changed one."
  - text: "dkim=none: copied signatures are ignored"
    why: "Receivers check any signature they find; this one is present and fails."
```

## DMARC: tie the checks to the From header

### Alignment

Neither SPF nor DKIM looks at the `From:` header carol reads. Domain-based Message Authentication,
Reporting, and Conformance (DMARC) closes that gap. It was first published in 2015 as RFC 7489, an
Informational document; RFC 9989 (May 2026) makes it a standard and replaces RFC 7489 and RFC 9091.

A message passes DMARC when SPF or DKIM passes **for a domain aligned with the `From:` domain**
(RFC 9989 §3.2.10, §4.4):

| Mode | Aligned when | Tag |
|---|---|---|
| relaxed (default) | both domains have the same Organizational Domain: `mail.pyite.lab` and `pyite.lab` align | `adkim=r`, `aspf=r` |
| strict | the domains are identical | `adkim=s`, `aspf=s` |

The Organizational Domain is the registered domain above which the names belong to someone else.
RFC 7489 found it with a Public Suffix List; RFC 9989 replaces that with a *DNS tree walk*: the receiver
queries for DMARC records at the parent names, and a record can mark itself as the top of an
organization (`psd=` tag, §4.10).

So the attacker's look-alike trick fails DMARC: SPF passes, but for `pyite-lab.example`, which isn't
aligned with `From: ceo@pyite.lab`; and there is no `pyite.lab` signature.

### The policy record

A domain publishes its policy as a TXT record at `_dmarc.<domain>`:

```text
_dmarc.pyite.lab.  30  IN  TXT  "v=DMARC1; p=reject; rua=mailto:dmarc-reports@pyite.lab"
```

| Tag | Meaning (RFC 9989 §4.7) |
|---|---|
| `v=DMARC1` | the version; must come first |
| `p=` | what the domain asks receivers to do with mail that fails: `none` (just report), `quarantine` (treat as suspicious, usually the spam folder), `reject` |
| `sp=` | the same for subdomains; `p=` applies if absent |
| `np=` | for subdomains that don't exist in DNS (new in 9989): a favorite of spoofers |
| `rua=` | where to send aggregate reports (`mailto:` addresses) |
| `ruf=` / `fo=` | where and when to send reports on single failures |
| `adkim=` / `aspf=` | alignment mode, `r` or `s` |
| `t=y` | test mode (new in 9989): apply one level below the published policy |
| `psd=` | whether this is a public suffix domain's record (new in 9989) |

RFC 9989 removed three tags of RFC 7489 (Appendix C.5.2): `pct` (apply the policy to a percentage of
mail), `rf` and `ri`. `pct` was reliably applied only at 0 and 100, so `t=y` takes its place
(Appendix A.6). Older software still reads `pct`: rspamd 3.8, the one in the labs, does.

### Receivers decide, and report

The policy is a request. RFC 9989 §7.2 says receivers MUST NOT reject solely because of `p=reject`, and
without other knowledge should treat such mail as quarantined, because mailing lists and forwarders make
good mail fail too. Many large receivers do reject; in `dnsmail-email-dmarc`, mx2 is told to reject,
and the lab's text says where that differs from the RFC's advice.

Aggregate reports (RFC 9990) are what make DMARC usable. Every day, each receiver sends the domain an
XML (Extensible Markup Language) document: for each sending address, how many messages, their SPF and
DKIM results, alignment and what was done. A domain starts at `p=none`, reads the reports for weeks,
finds every legitimate sender that fails (the forgotten ticket system), fixes it, and only then moves to
`quarantine` and `reject`. One row of the report mx2 sends in the lab:

```text
<record>
  <row><source_ip>198.51.100.10</source_ip><count>1</count>
    <policy_evaluated><disposition>reject</disposition><dkim>fail</dkim><spf>fail</spf></policy_evaluated></row>
  <identifiers><envelope_from>pyite.lab</envelope_from><header_from>pyite.lab</header_from></identifiers>
  <auth_results><spf><domain>pyite.lab</domain><result>fail</result></spf></auth_results>
</record>
```

```show
title: Three gates on one message
text: Step through mx2 deciding on the attacker's look-alike message, gate by gate.
simplifies: The DNS lookups behind each gate are left out; the order shown is the order rspamd reports them, not a rule of the RFCs.
stage:
  nodes:
    attacker: {at: [40, 130], kind: server, label: attacker}
    spf: {at: [260, 130], icon: "🚪", label: SPF}
    dkim: {at: [480, 130], icon: "🚪", label: DKIM}
    dmarc: {at: [700, 130], icon: "🚪", label: DMARC}
    carol: {at: [920, 130], icon: "✉", label: carol}
  links: [attacker-spf, spf-dkim, dkim-dmarc, dmarc-carol]
tables:
  "mx2: verdict":
    columns: [check, domain, result, "aligned with From?"]
    rows: []
simulate:
  - caption: SPF checks the envelope, ceo@pyite-lab.example, against the attacker's own record. It passes, for pyite-lab.example.
    send: [{from: attacker, to: spf, label: "MAIL FROM pyite-lab.example", color: "#e8590c"}]
    tables: {"mx2: verdict": {set: [[SPF, pyite-lab.example, pass, "no"]]}}
  - caption: DKIM finds no signature at all.
    send: [{from: spf, to: dkim, label: "no DKIM-Signature"}]
    tables: {"mx2: verdict": {set: [[DKIM, "-", none, "no"]]}}
  - caption: DMARC looks up _dmarc.pyite.lab, the From domain. Neither pass is aligned with it, so DMARC fails, and the policy is p=reject.
    send: [{from: dkim, to: dmarc, label: "p=reject", color: "#c92a2a", drop: "DMARC fail"}]
    tables: {"mx2: verdict": {set: [[DMARC, pyite.lab, "fail: reject", "-"]]}}
  - caption: mx2 answers 554 at the end of DATA. carol never sees the message, and pyite.lab's next aggregate report shows one rejected message from 198.51.100.10.
```

```quiz
question: "A message has From: alice@pyite.lab, SPF passes for bounces.mailer.example, and DKIM passes for d=pyite.lab. What is the DMARC result for pyite.lab?"
choices:
  - text: "pass: one aligned pass is enough, and DKIM's d=pyite.lab is aligned"
    correct: true
    why: "DMARC needs SPF or DKIM to pass for an aligned domain; here DKIM does. This is how mailing services send in a customer's name."
  - text: "fail: SPF must be aligned too"
    why: "Either one is enough (RFC 9989 §4.4)."
  - text: "none: the envelope domain has no DMARC record"
    why: "DMARC looks up the From header's domain, pyite.lab."
```

## Forwarding and mailing lists

Forwarding is the oldest trouble for all three. Here are the cases the lab shows, at `fwd1`:

| Path | SPF | DKIM | DMARC |
|---|---|---|---|
| a plain forward that keeps alice's envelope (`team@lists.partner.lab`) | **fail**: the forwarder's address isn't in pyite.lab's record | pass: nothing changed | **pass**, on DKIM |
| a list that adds a footer and sends from its own envelope (`news@lists.partner.lab`) | pass, for `lists.partner.lab` (not aligned) | **fail**: body changed | **fail** |

That is why RFC 9989 says a domain with `p=reject` must sign with DKIM and not rely on SPF alone (§7.4,
§8), and why a receiver that refuses every SPF failure early (RFC 9989 §7.1 warns about `-all` and early
rejection) loses forwarded mail that DMARC would have passed. Forwarders can rewrite the envelope sender
(Sender Rewriting Scheme, SRS) to pass SPF for themselves; lists often rewrite the `From:` to their own
address. Authenticated Received Chain (ARC, RFC 8617) lets each hop sign what it saw ("DKIM passed when it
reached me"), so a later receiver that trusts that hop can accept the message anyway. ARC is still
Experimental, and RFC 9989 notes that no method has yet seen widespread adoption.

```show
title: A forward keeps the signature and loses SPF
text: Step through alice's mail to team@lists.partner.lab, forwarded to carol.
simplifies: One forwarder; the bounce message's own path is left out.
stage:
  nodes:
    mta1: {at: [40, 130], kind: server, label: mta1 192.168.3.10}
    fwd1: {at: [400, 30], kind: server, label: fwd1 192.168.7.10}
    mx2: {at: [760, 130], kind: server, label: mx2}
  links: [mta1-fwd1, fwd1-mx2]
tables:
  "mx2: the forwarded copy":
    columns: [check, result, why]
    rows: []
simulate:
  - caption: mta1 sends alice's signed mail to team@lists.partner.lab. fwd1 accepts it and finds that team means carol@partner.lab.
    send: [{from: mta1, to: fwd1, label: "MAIL FROM alice@", pdu: {proto: SMTP command, Command: "MAIL FROM", Address: "<alice@pyite.lab>"}}]
  - caption: fwd1 sends it on unchanged, with alice's envelope sender, from its own address.
    send: [{from: fwd1, to: mx2, label: "MAIL FROM alice@ (from fwd1)", color: "#e8590c"}]
  - caption: SPF fails, since 192.168.7.10 isn't in pyite.lab's record. DKIM passes, since the message is unchanged.
    tables: {"mx2: the forwarded copy": {set: [[SPF, fail, "fwd1 isn't listed"], [DKIM, "pass, d=pyite.lab", unchanged]]}}
  - caption: DMARC passes on the aligned DKIM signature. A receiver that rejected every SPF failure would have bounced this message; one that waits for DMARC delivers it.
    tables: {"mx2: the forwarded copy": {set: [[DMARC, pass, "DKIM aligned"]]}}
```

## Transport: encryption that can be switched off

### Opportunistic STARTTLS

The checks above say who sent a message. They don't stop someone on the path from reading it. SMTP adds
encryption with the `STARTTLS` command (RFC 3207): the server lists `250-STARTTLS` in its answer to `EHLO`,
the client sends `STARTTLS`, and both switch to TLS on the same connection. Between servers it is
*opportunistic*: a sender uses it if offered and sends in clear if not, because refusing would lose mail
to every server without TLS. Most senders also accept any certificate, since there is no rule for which
name a mail server's certificate should carry.

That makes it easy to switch off. An attacker on the path deletes the `STARTTLS` line from the server's
answer; the sender thinks the server can't encrypt and sends in clear. RFC 3207 §6 describes exactly this
attack, and RFC 7672 §1.3.1 says no TLS feature alone can prevent it. In `dnsmail-email-transport` the
attacker does it with a 50-line Python proxy, and the only trace at carol's side is `with ESMTP` instead
of `with ESMTPS` in the `Received:` line, from the attacker's address.

```show
title: STARTTLS stripped on the path
text: Step through mta1's delivery to mx2 while the attacker sits in between.
simplifies: The attacker's proxy is drawn as one node on the path; TCP and DNS are left out.
stage:
  nodes:
    mta1: {at: [40, 130], kind: server, label: mta1}
    attacker: {at: [400, 130], kind: server, label: attacker's proxy}
    mx2: {at: [760, 130], kind: server, label: mx2}
  links: [mta1-attacker, attacker-mx2]
start:
  ports:
    mta1:attacker: {text: "TLS: may", tone: warn}
simulate:
  - caption: mx2 answers EHLO with its extensions, STARTTLS among them.
    send: [{from: mx2, to: attacker, label: "250-STARTTLS", pdu: {proto: SMTP reply, Code: "250", Lines: "PIPELINING, SIZE, STARTTLS, …"}}]
  - caption: The proxy deletes that one line and passes the rest on.
    send: [{from: attacker, to: mta1, label: "250 (no STARTTLS)", color: "#c92a2a", pdu: {proto: SMTP reply, Code: "250", Lines: "PIPELINING, SIZE, …"}}]
  - caption: mta1, set to opportunistic TLS, carries on in clear. The proxy reads and could change every line, the message included.
    send: [{path: [mta1, attacker, mx2], label: "DATA in clear", color: "#e8590c"}]
  - caption: With DANE, mta1 knows from a signed TLSA record that mx2 must offer TLS with one particular key, so it stops and keeps the mail queued instead.
    ports: {mta1:attacker: {text: "TLS: dane", tone: ok}}
    send: [{from: mta1, to: attacker, label: "QUIT", color: "#2b8a3e", drop: "TLS required"}]
```

### DANE and MTA-STS

Two standards tell a sender in advance that a domain's servers must use TLS:

- **DANE for SMTP** (DNS-Based Authentication of Named Entities, RFC 7672). The receiving domain publishes
  a TLSA record at `_25._tcp.<mx host>` with the server's key or certificate. It must be signed with the
  DNS Security Extensions (DNSSEC), and the sender's resolver must validate it, otherwise the same attacker
  could just remove the TLSA record too. A sender that finds a validated TLSA record must use TLS and
  check the key against it. `dnsmail-reading-dnssec` explains the signatures this relies on.
- **MTA-STS** (SMTP MTA Strict Transport Security, RFC 8461). The domain publishes a TXT record and a
  policy file over HTTPS, and certificates are checked against public certificate authorities (CAs). It
  needs no DNSSEC, but an attacker who can block the first policy lookup can still downgrade a sender that
  has none cached (RFC 8461 §10.2). Where both exist, a failed DANE check wins (RFC 8461 §2).

A TLSA record has three numbers before the data (RFC 7672 §3.1):

```text
_25._tcp.mx2.partner.lab.  30  IN  TLSA  3 1 1 2cf85c8c8298e430ed0b435414117790903b420e33753897827f074d5bd1c79a
```

| Field | Value here | Meaning |
|---|---|---|
| usage | `3` DANE-EE | the server's own key must match; no CA, no name check, no expiry check (§3.1.1) |
| selector | `1` SPKI | match the public key (SubjectPublicKeyInfo), so a renewed certificate with the same key still matches |
| matching type | `1` SHA-256 | the data is the key's SHA-256 hash |

Usage `2` (DANE-TA) pins a CA of the domain's own instead. Usages `0` and `1` add public CA checks, which
RFC 7672 says SMTP clients treat as unusable (§3.1.3).

```quiz
question: "mx2 publishes a TLSA record, but partner.lab's zone isn't signed with DNSSEC. What does a DANE-aware sender do?"
choices:
  - text: "Ignores the TLSA record and falls back to opportunistic TLS"
    correct: true
    why: "Without validation the record could have been forged or removed by the attacker, so RFC 7672 makes it unusable; only a validated record makes TLS mandatory."
  - text: "Requires TLS anyway, since the record exists"
    why: "An unsigned record proves nothing, and an attacker could just as well remove it."
  - text: "Refuses to send at all"
    why: "Unsigned TLSA isn't an error; it is simply ignored."
```

## Why every domain needs all three now

Since February 2024, Google and Yahoo require every sender to their users to have SPF or DKIM, and bulk
senders (Google: more than 5,000 messages a day to Gmail) to have SPF **and** DKIM, a DMARC record of at
least `p=none`, and a `From:` domain aligned with one of them (Google's sender guidelines; Yahoo's sender
best practices). Google also requires TLS for transmission. A domain without these records sees its mail
filtered or refused at the largest mailbox providers, which turned DMARC from a security project into a
deliverability one.

For an organization, NIST SP 800-177 Rev. 1, "Trustworthy Email" (National Institute of Standards and
Technology, February 2019), is the deployment guide: SPF, DKIM, DMARC, TLS between servers and DANE,
with recommendations for each. It cites RFC 7489, which RFC 9989 has since replaced, so read its DMARC
tags against the new RFC.

```mermaid
flowchart TD
  M["message arrives at mx2"] --> S{"SPF: envelope domain<br/>allows this address?"}
  M --> K{"DKIM: valid signature?<br/>which d= ?"}
  S --> A{"DMARC: is a pass<br/>aligned with From?"}
  K --> A
  A -->|yes| D["deliver, dmarc=pass"]
  A -->|no| P{"policy p= of<br/>the From domain"}
  P -->|none| D2["deliver, report it"]
  P -->|quarantine| Q["spam folder"]
  P -->|reject| R["554 at end of DATA"]
```

## Check your understanding

1. A colleague says "we have SPF with -all, so nobody can spoof our domain". What do you show them?

   <details class="deeper"><summary>Answer</summary>

   A message with a look-alike envelope domain of the attacker's own and your domain in the `From:`
   header: SPF passes for the attacker's domain and never looks at `From:`. Only DMARC ties the two
   together.

   </details>

2. Your aggregate reports show your own newsletter service failing DMARC from 203.0.113.0/24. What do you
   check, and in which order, before moving to `p=reject`?

   <details class="deeper"><summary>Answer</summary>

   Whether the service signs with DKIM as your domain (a selector you publish), and whether its envelope
   domain is yours and listed in your SPF. One aligned pass is enough; DKIM is the robust choice, since
   it survives forwarding.

   </details>

3. A partner's mail stops arriving after they moved to `p=reject`, but only for messages that went
   through your internal mailing list. Where do you look first?

   <details class="deeper"><summary>Answer</summary>

   At what the list changes: a footer or subject tag breaks DKIM, and the list's own envelope makes SPF
   unaligned. The `Authentication-Results` of a bounced copy, and the list's settings, tell you which.

   </details>

4. Why can't the receiver simply require TLS from every sending server, and what does DANE need that
   MTA-STS doesn't?

   <details class="deeper"><summary>Answer</summary>

   Many servers still have no TLS or no usable certificate, so a blanket rule loses mail; the sender
   needs a per-domain signal that the attacker can't remove. DANE gets it from DNSSEC-signed TLSA
   records; MTA-STS from an HTTPS policy and public CAs, with a weaker first lookup.

   </details>

## Where you'll see this

- `dnsmail-email-spf`: the forged boss, an SPF record with `-all`, and mx2 refusing SPF failures.
- `dnsmail-email-dkim`: a look-alike envelope that passes SPF, signing with a selector, and a list footer
  breaking the body hash.
- `dnsmail-email-dmarc`: `p=none` with aggregate reports, then `reject`, and a forward that survives on
  DKIM.
- `dnsmail-email-transport`: STARTTLS stripped on the path, and DANE with a signed TLSA record.
- `dnsmail-dnssec-sign` and `dnsmail-dnssec-chain`: the signatures and the validating resolver DANE stands on.

## Reference

- [RFC 5321 §3.3, §4.4, §7.1](https://www.rfc-editor.org/rfc/rfc5321): SMTP transactions, Received lines, no sender authentication (How mail is delivered)
- [RFC 5322 §3.6](https://www.rfc-editor.org/rfc/rfc5322#section-3.6): the From and other header fields
- Jonathan B. Postel, [RFC 821](https://www.rfc-editor.org/rfc/rfc821), August 1982: the MAIL command's reverse-path, with no check of the sender and no security section (why nobody checked)
- G. Lindberg, [RFC 2505 (BCP 30), Anti-Spam Recommendations for SMTP MTAs](https://www.rfc-editor.org/rfc/rfc2505), February 1999: the growth of bulk unsolicited mail, the `HELO` name and `MAIL From` easily forged, stop unauthorized relaying (why nobody checked)
- [RFC 4408](https://www.rfc-editor.org/rfc/rfc4408) (April 2006, Experimental, obsoleted by RFC 7208 in April 2014): §1 forged sender identities as the problem SPF addresses (why nobody checked)
- [RFC 4871](https://www.rfc-editor.org/rfc/rfc4871) (May 2007, obsoleted by RFC 6376 in September 2011): §1 a signing domain claiming responsibility for a message (why nobody checked)
- [RFC 7489](https://www.rfc-editor.org/rfc/rfc7489) (March 2015, Informational): §1 alignment with the From domain, policy and reporting on top of SPF and DKIM (why nobody checked)
- [RFC 8601](https://www.rfc-editor.org/rfc/rfc8601): the Authentication-Results header
- [RFC 7208 §2.6, §4.6, §5](https://www.rfc-editor.org/rfc/rfc7208): SPF results, evaluation, the 10-lookup limit, mechanisms
- [RFC 6376 §3.4, §3.5, §8.2](https://www.rfc-editor.org/rfc/rfc6376): DKIM canonicalisation, signature tags, the l= risk
- [RFC 8301 §3](https://www.rfc-editor.org/rfc/rfc8301#section-3): rsa-sha256 only, key sizes
- [RFC 8463](https://www.rfc-editor.org/rfc/rfc8463): Ed25519 signatures for DKIM
- [RFC 9989](https://www.rfc-editor.org/rfc/rfc9989): DMARC (May 2026, obsoletes RFC 7489 and 9091): alignment §3.2.10 and §4.4, tags §4.7, tree walk §4.10, rejection §7.2, interoperability §7.4, removed tags Appendix A.6 and C.5
- [RFC 9990](https://www.rfc-editor.org/rfc/rfc9990): DMARC aggregate reports, the XML format
- [RFC 8617](https://www.rfc-editor.org/rfc/rfc8617): ARC (Experimental)
- [RFC 3207 §6](https://www.rfc-editor.org/rfc/rfc3207#section-6): STARTTLS and the stripping attack
- [RFC 7672 §1.3.1, §3.1](https://www.rfc-editor.org/rfc/rfc7672): DANE for SMTP, downgrade, TLSA usages
- [RFC 8461 §2, §10.2](https://www.rfc-editor.org/rfc/rfc8461): MTA-STS, its relation to DANE, downgrade on first lookup
- [Google: Email sender guidelines](https://support.google.com/a/answer/81126): requirements from February 2024
- [Yahoo: Sender best practices](https://senders.yahooinc.com/best-practices/): requirements from February 2024
- [NIST SP 800-177 Rev. 1, Trustworthy Email](https://csrc.nist.gov/pubs/sp/800/177/r1/final): the deployment guide (February 2019)
- [rspamd DMARC module](https://docs.rspamd.com/modules/dmarc): pct sampling, forced actions, reports in Redis (the lab's receiver)
