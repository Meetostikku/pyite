# Who may send as you: SPF, DKIM, DMARC and secure transport

## Introduction

**What this lesson explains.** Anyone can send an email that says it comes from your boss. The Simple Mail Transfer Protocol
(SMTP), which carries every email between servers, has no idea who is allowed to use a domain's
name. Three checks built on the Domain Name System (DNS) were first published as Requests for Comments (RFCs) between 2006 and
2015 to fix that, each answering a different question. Two more make sure that the delivery itself can't
be read or changed on the way.

**Where it came from.** `dnsmail-primer` showed that SMTP was built to move mail reliably, not to
check who sent it, and "Why nobody checked" below shows what the first standard left out. That openness was abused once mail carried advertising in bulk. RFC 2505 (February 1999), a Best
Current Practice for mail servers, says unsolicited bulk mail had grown considerably in a short time and
had become a serious threat to Internet mail. It warns that the name a server gives in its `HELO` greeting
and the `MAIL FROM` address are easily and often forged, so a server can't rely on them to decide whom
to relay for. Its first advice was to stop relaying mail for strangers; nothing yet let a domain say who
might use its name.

The fixes came one question at a time, each published in DNS by the domain owner. **SPF, the Sender Policy Framework (RFC 4408,
Experimental, April 2006), let a domain list the servers allowed to use it in the envelope; DKIM, DomainKeys Identified Mail (RFC
4871, May 2007), let a domain sign the letter and take responsibility for it; DMARC, Domain-based Message Authentication, Reporting, and Conformance (RFC 7489, March
2015), tied both to the From header the reader sees and let the domain say what to do on failure.** SPF
moved to the Standards Track as RFC 7208 (2014), and DKIM's current text is RFC 6376 (2011).

DMARC itself began as a private arrangement. In 2007 PayPal worked out with Yahoo! Mail, and later
Gmail, what they should do with mail that claimed to be from PayPal and failed the checks
([DMARC.org overview](https://dmarc.org/overview/)). The people behind SPF and DKIM are in the folds of the SPF and DKIM Parts below.

**Where it's used today.** "Why every domain needs all three now", near the end, says what the largest
mailbox providers have required of senders since February 2024.

**Where this lesson fits.** This lesson explains all five, the way a receiving server uses them, and where each one stops.
`dnsmail-primer` gave the short version; the labs in `dnsmail-email` build every piece on two lab
domains, `pyite.lab` and `partner.lab`, with an attacker in between.

## Before you start

- The primer named above: the envelope sender and the From header, and what each control is for.
- DNS records and a resolver: a server asks for a name and a type, such as A, MX or TXT, and gets an
  answer.
- What a private and a public key do: one makes a signature, the other checks it.
- For the last Part only: what a server's TLS certificate is, and that DNS answers can be signed.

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

### Why nobody checked

Picture the mail system of 1982. Jonathan Postel's [RFC 821](https://www.rfc-editor.org/rfc/rfc821.html) (August 1982), the first SMTP standard,
says the argument to `MAIL FROM` is a reverse-path that names who the mail is from, and a return route
for error notices. Nothing in it checks that claim, and it has no security section at all. Any host
could name any sender, and the receiving server would take it.

That was abused once mail carried advertising in bulk. The Introduction tells how, and the card below
steps through the documents and their dates.

```show
title: From "any sender" to three checks
text: Step through the documents that took SMTP from trusting every sender to three checks in DNS (RFC 821, RFC 2505, RFC 4408, RFC 4871, RFC 7489, RFC 9989).
simplifies: "Sender ID, a rival to SPF named in RFC 4408's note from the IETF's steering group, and the reporting RFCs are left out; dates are the publication months on each RFC."
stage:
  nodes:
    sender: {at: [40, 140], kind: server, label: sending host}
    mta: {at: [300, 140], kind: server, label: receiving server}
    reader: {at: [560, 140], kind: host, label: reader}
    owner: {at: [40, 360], kind: operator, label: domain owner}
    dns: {at: [300, 360], kind: cloud, label: "the domain's DNS"}
  links:
    - sender-mta
    - mta-reader
    - mta-dns
    - owner-dns
tables:
  "who may send as a domain":
    columns: [year, RFC, what it says or adds]
    rows: []
simulate:
  - caption: "1982: RFC 821's MAIL FROM names who the mail is from, and nothing checks it. Any host can claim any sender (RFC 821)."
    send:
      - {from: sender, to: mta, label: "MAIL FROM: any sender"}
      - {from: mta, to: reader, label: delivered, at: 0.8}
    ports: {mta:sender: {text: no check, tone: bad}}
    tables: {"who may send as a domain": {set: [["1982", "RFC 821 (SMTP)", "MAIL FROM taken on trust"]]}}
  - caption: "1999: RFC 2505 calls bulk unsolicited mail a serious threat, and says the greeting name and MAIL FROM are easily and often forged (RFC 2505)."
    send:
      - {from: sender, to: mta, label: "forged HELO, MAIL FROM", color: "#c92a2a"}
    ports: {mta:sender: {text: easily forged, tone: bad}}
    tables: {"who may send as a domain": {set: [["1999", "RFC 2505 (BCP 30)", "senders easily forged"]]}}
  - caption: "2006: SPF lets the domain publish which servers may use it in the envelope sender (RFC 4408)."
    send:
      - {from: owner, to: dns, label: "SPF: allowed servers"}
      - {from: mta, to: dns, label: SPF check, at: 0.8}
    ports: {mta:dns: {text: SPF, tone: warn}}
    tables: {"who may send as a domain": {set: [["2006", "RFC 4408 (SPF)", "allowed servers, envelope"]]}}
  - caption: "2007: DKIM lets the domain sign the message, so a receiver can check who took responsibility for it (RFC 4871)."
    send:
      - {from: owner, to: dns, label: DKIM}
      - {from: sender, to: mta, label: signed message, at: 0.8}
    ports: {mta:dns: {text: SPF + DKIM, tone: warn}}
    tables: {"who may send as a domain": {set: [["2007", "RFC 4871 (DKIM)", "a signature on the letter"]]}}
  - caption: "2015: DMARC ties SPF and DKIM to the From header and publishes a policy. In the end, RFC 9989 (2026) made DMARC a standard (RFC 7489; RFC 9989)."
    send:
      - {from: owner, to: dns, label: DMARC policy}
      - {from: mta, to: reader, label: From header checked, at: 0.8, color: "#2b8a3e"}
    ports: {mta:dns: {text: SPF+DKIM+DMARC, tone: ok}, mta:sender: {text: three checks, tone: ok}}
    tables: {"who may send as a domain": {set: [["2015", "RFC 7489 (DMARC)", "From must align; a policy"], ["2026", "RFC 9989 (DMARC)", "DMARC on Standards Track"]]}}
```

Closing the hole was harder than it looks, because the openness has honest uses. The current SMTP
standard names some: one person sending on behalf of another, and replies or errors that should go to a
special address. It calls attempts to forbid other return addresses "largely misguided" for that reason,
and says real mail security lies in signing the messages themselves ([RFC 5321
§7.1](https://www.rfc-editor.org/rfc/rfc5321.html#section-7.1)). Each of the fixes below had to let those
uses through, and where it couldn't, you will find a problem that is still open today.

The fixes came one question at a time, each published in DNS by the domain owner:

- **Sender Policy Framework (SPF)** lists the servers allowed to use the domain in the envelope.
- **DomainKeys Identified Mail (DKIM)** signs the letter, so that a domain takes responsibility for
  it.
- **Domain-based Message Authentication, Reporting, and Conformance (DMARC)** ties both to the From
  header the reader sees, and says what to do on failure.

The next three Parts follow that order.

## SPF: which servers may send for a domain

### The idea

SPF (RFC 7208) lets a domain publish, in DNS, the list of servers allowed to
use it in the **envelope** sender. The receiving server takes the domain of `MAIL FROM`, fetches that
domain's TXT record, and compares the connecting address with the list. It's like a company telling the
post office "our letters only ever leave from these two post boxes".

DNS was the natural place for the list, because whoever runs a domain already controls its records and
nobody else does. Using an ordinary TXT record was less a choice than a necessity. In 2003 a new record
type was hard to obtain, and many DNS servers and management tools couldn't have handled one ([RFC 7208
§3.1](https://www.rfc-editor.org/rfc/rfc7208.html#section-3.1)).

<details class="deeper"><summary>Going deeper: the people behind SPF</summary>

The current standard says it is largely the work of Meng Weng Wong, Mark Lentczner and Wayne Schlitt. It
names proposals by Hadmut Danisch and by Gordon Fecyk as parent designs, and follows the idea back to
messages by Paul Vixie, on a suggestion by Jim Miller, and by David Green ([RFC 7208
§13](https://www.rfc-editor.org/rfc/rfc7208.html#section-13)). SPF had been in development since the summer
of 2003, and was in use beyond its developers by that December ([RFC 4408
§1.1](https://www.rfc-editor.org/rfc/rfc4408.html#section-1.1)).

</details>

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

The limit protects others as well. A forger could publish a record that names a victim's domain many
times, then mail thousands of receivers, each of which would send its questions to the victim. The
authors list several attacks of this kind and conclude that the limits "need to be quite low" ([RFC 7208
§11.1](https://www.rfc-editor.org/rfc/rfc7208.html#section-11.1)). That is a deliberate trade: honest domains
with many suppliers run into a limit that is there to stop dishonest ones.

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

DKIM (RFC 6376) works on the letter, not the envelope. The sending server
computes a digital signature over the message body and chosen header fields with a private key, and adds
it as a `DKIM-Signature:` header. The public key is published in DNS.

Any receiver can fetch it and check
that the signature fits the message: then it knows that the domain in the signature's `d=` tag signed
it, and that the signed parts weren't changed on the way. A wax seal on a letter is the old version: the
seal's crest says whose it is, and a broken seal shows tampering.

Signed mail wasn't new. S/MIME and OpenPGP let one person sign to another, and both ask something of the
people or programs at each end. DKIM moved the job to the servers. Its authors point out that it needs
no certificate authority and no new service for keys, can be introduced one domain at a time, and puts
the signature in a header, where it doesn't confuse a reader whose program ignores it ([RFC 6376
§1](https://www.rfc-editor.org/rfc/rfc6376.html#section-1)).

They gave things up in return. DKIM doesn't hide the message, and a failed signature is not a reason to
refuse it. The RFC lists these as design choices and doesn't say why. The effect of the second one is that
"no valid signature" can't, by itself, mean "forged".

<details class="deeper"><summary>Going deeper: from DomainKeys to DKIM</summary>

DKIM came out of an industry consortium in 2004, which merged Yahoo!'s DomainKeys with Cisco's
Identified Internet Mail. An IETF working group then standardized it ([DKIM
FAQ](http://dkim.org/info/dkim-faq.html)). DomainKeys itself, by Mark Delany of Yahoo!, was published as
a historic document in the same month as the first DKIM standard, May 2007 ([RFC
4870](https://www.rfc-editor.org/rfc/rfc4870.html)).

</details>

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
| `c=relaxed/relaxed` | canonicalization of the header and of the body: how whitespace is normalized before hashing |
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

Selectors also answer a question of trust. A domain can give an advertising company a key of its own for
a limited time, and withdraw it later by removing one record, without touching its main key ([RFC 6376
§3.1](https://www.rfc-editor.org/rfc/rfc6376.html#section-3.1)).

### Which keys

RFC 8301 (2018) retired the older `rsa-sha1`: signers must use `rsa-sha256`, with RSA keys of at least 1024
bits, and should use at least 2048. RFC 8463 added `ed25519-sha256`, with much shorter keys, but a signer
that uses it alone today risks receivers that can't verify it, so it is usually added next to an RSA
signature.

Both changes had plain reasons: SHA-1 had recognized weaknesses, and moving away early gave operators
time before any crisis. The move to longer RSA keys was slowed by something more ordinary. Much DNS
software could store only one string per record, and a key much longer than 1024 bits doesn't fit in one
([RFC 8301 §1](https://www.rfc-editor.org/rfc/rfc8301.html#section-1)).

### What breaks a signature

Any change to the body or a signed header after signing makes the check fail. *Relaxed* canonicalization (RFC 6376 §3.4.2, §3.4.4) forgives changes in whitespace and header case, which some servers make; it
doesn't forgive a mailing list that adds a footer or puts `[team]` in the subject.

The `l=` tag, which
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

Neither SPF nor DKIM looks at the `From:` header carol reads. DMARC closes that gap. It was first published in 2015 as RFC 7489, an
Informational document; RFC 9989 (May 2026) makes it a standard and replaces RFC 7489 and RFC 9091.

DMARC replaces private agreements. Some senders and receivers had agreed in pairs, in private, what to do with
mail that failed the checks. That had to be done by hand, one pair at a time, and it doesn't scale to the
Internet ([RFC 7489 §1](https://www.rfc-editor.org/rfc/rfc7489.html#section-1)). DMARC is the public
version: a policy anyone can publish and a report anyone can ask for.

Why build on the From header, the easiest field to forge? Because it is what readers use to judge who
wrote, and the only identifier in the message that must always be there ([RFC 9989
§4.2](https://www.rfc-editor.org/rfc/rfc9989.html#section-4.2)). A proof about any other name would leave the
reader as easy to fool as before.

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

The older standard had considered climbing the tree and worried about abuse: a forger could send mail
from names with hundreds of parts and make receivers ask a question for each. The new one fixes the
largest number of questions, however long the name is ([RFC 9989 Appendix
A.5](https://www.rfc-editor.org/rfc/rfc9989.html#appendix-A.5)).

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
(Appendix A.6). Older software still reads `pct`: rspamd 3.8, the mail filter that does the checking in the labs, does.

### Receivers decide, and report

The policy is a request. RFC 9989 §7.4 says receivers MUST NOT reject solely because of `p=reject`, and
without other knowledge MUST treat such mail as quarantined, because mailing lists and forwarders make
good mail fail too. Many large receivers do reject; in `dnsmail-email-dmarc`, mx2 is told to reject,
and the lab's text says where that differs from the RFC's advice.

The rule is there for people who did nothing wrong. When a receiver refuses a list's copy of a message,
the list may conclude that the subscriber's address is dead and remove it. The RFC also tells domains
whose users write to mailing lists that they should not publish p=reject, and those that want to anyway
to spend at least a month at p=none and as long again at p=quarantine first ([RFC 9989
§7.4](https://www.rfc-editor.org/rfc/rfc9989.html#section-7.4)).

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
rejection) loses forwarded mail that DMARC would have passed.

Forwarders can rewrite the envelope sender
(Sender Rewriting Scheme, SRS) to pass SPF for themselves; lists often rewrite the `From:` to their own
address.

Authenticated Received Chain (ARC, RFC 8617) lets each hop sign what it saw ("DKIM passed when it
reached me"), so a later receiver that trusts that hop can accept the message anyway. ARC is still
Experimental, and RFC 9989 notes that no method has yet seen widespread adoption.

No side of this can be fixed alone. The author's domain wants every altered copy refused, the list wants
to go on adding its footer, and the receiver can't tell an honest change from a dishonest one.

In
practice the lists gave way: RFC 9989 says list software has generally adopted some rewriting of the
From line, calls that far from ideal, and records that operators treat it as a fact of life ([RFC 9989
§7.4](https://www.rfc-editor.org/rfc/rfc9989.html#section-7.4)). The reader loses a little too, since the
From line of a list message may no longer show its author's own address.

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
the client sends `STARTTLS`, and both switch to TLS on the same connection.

Between servers it is
*opportunistic*: a sender uses it if offered and sends in clear if not, because refusing would lose mail
to every server without TLS. Most senders also accept any certificate, since there is no rule for which
name a mail server's certificate should carry.

That wasn't carelessness. RFC 3207 forbids a public mail server from requiring STARTTLS, to keep
Internet mail working between all servers ([RFC 3207
§4](https://www.rfc-editor.org/rfc/rfc3207.html#section-4)). The certificate problem goes deeper. The name of
the server comes from an MX record, and without DNSSEC an attacker can forge that. And no person is
there to decide when a check fails, so a sender would have to trust every authority that any
correspondent might use ([RFC 7672 §1.3](https://www.rfc-editor.org/rfc/rfc7672.html#section-1.3)).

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

The two reflect different views of whom to trust. DANE's authors object that any public authority can
issue a certificate for any name, while in DNSSEC only the zones above a name can vouch for it ([RFC
6698 §1.1](https://www.rfc-editor.org/rfc/rfc6698.html#section-1.1)). MTA-STS accepts those authorities,
because its purpose is to serve domains for which DNSSEC is "undesirable or impractical". It also has an
optional testing mode, which lets a domain find its failures before they stop any mail.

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

## Summary

- A message has two senders. The envelope sender is for the servers, the From header is for the
  reader, and SMTP checks neither.
- SPF lists the servers that may use a domain in the envelope. It never looks at the From header,
  and it fails when a server forwards mail with the envelope unchanged.
- DKIM signs the body and chosen headers. It survives a plain forward, and breaks when a list
  changes the subject or adds a footer.
- DMARC passes when SPF or DKIM passes for a domain aligned with the From domain. One aligned pass
  is enough.
- A DMARC policy is a request. Start at none, read the reports, fix your own senders, and only then
  ask for quarantine and reject.
- Opportunistic STARTTLS can be switched off by anyone on the path who deletes one line from the
  server's answer.
- DANE and MTA-STS tell a sender in advance that TLS is required. DANE relies on DNSSEC, MTA-STS on
  public certificate authorities.
- The largest mailbox providers now expect SPF, DKIM and DMARC from bulk senders, so a domain
  without them has its mail filtered or refused.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| MX record | Names the server that takes a domain's mail | Servers, hops and the MX record |
| Envelope | The sender and recipient given in the SMTP conversation; only the servers read it | The envelope and the letter |
| SPF | A DNS record that lists the servers allowed to use a domain in the envelope sender | SPF: which servers may send for a domain |
| Softfail | SPF's weaker result: probably not us, a hint and not a verdict | SPF: which servers may send for a domain |
| DKIM | A signature over the body and chosen headers, checked with a key in DNS | DKIM: a signature on the message |
| Selector | The name that says which of a domain's DKIM keys to fetch | DKIM: a signature on the message |
| Canonicalization | How whitespace is normalized before hashing, so that small changes don't break a signature | What breaks a signature |
| Alignment | The domain that passed SPF or DKIM matches the From domain | Alignment |
| Aggregate report | A receiver's daily summary of a domain's mail and how it was judged | Receivers decide, and report |
| ARC | A way for each forwarder to sign what it saw; still experimental | Forwarding and mailing lists |
| Opportunistic TLS | Encrypt if the other server offers it, send in clear if not | Opportunistic STARTTLS |
| TLSA record | The signed DNS record that holds a server's key for DANE | DANE and MTA-STS |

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

- [RFC 5321 §3.3, §4.4, §7.1](https://www.rfc-editor.org/rfc/rfc5321.html): SMTP transactions, Received lines, no sender authentication (How mail is delivered)
- [RFC 5322 §3.6](https://www.rfc-editor.org/rfc/rfc5322.html#section-3.6): the From and other header fields
- Jonathan B. Postel, [RFC 821](https://www.rfc-editor.org/rfc/rfc821.html), August 1982: the MAIL command's reverse-path, with no check of the sender and no security section (Why nobody checked)
- G. Lindberg, [RFC 2505 (BCP 30), Anti-Spam Recommendations for SMTP MTAs](https://www.rfc-editor.org/rfc/rfc2505.html), February 1999: the growth of bulk unsolicited mail, the `HELO` name and `MAIL From` easily forged, stop unauthorized relaying (Introduction)
- [RFC 4408](https://www.rfc-editor.org/rfc/rfc4408.html) (April 2006, Experimental, obsoleted by RFC 7208 in April 2014): §1 forged sender identities as the problem SPF addresses (Introduction)
- [RFC 4871](https://www.rfc-editor.org/rfc/rfc4871.html) (May 2007, obsoleted by RFC 6376 in September 2011): §1 a signing domain claiming responsibility for a message (Introduction)
- [RFC 7489](https://www.rfc-editor.org/rfc/rfc7489.html) (March 2015, Informational): §1 alignment with the From domain, policy and reporting on top of SPF and DKIM (DMARC, Introduction)
- [RFC 8601](https://www.rfc-editor.org/rfc/rfc8601.html): the Authentication-Results header
- [RFC 7208 §2.6, §4.6, §5](https://www.rfc-editor.org/rfc/rfc7208.html): SPF results, evaluation, the 10-lookup limit, mechanisms
- [RFC 6376 §3.4, §3.5, §8.2](https://www.rfc-editor.org/rfc/rfc6376.html): DKIM canonicalization, signature tags, the l= risk
- [RFC 8301 §3](https://www.rfc-editor.org/rfc/rfc8301.html#section-3): rsa-sha256 only, key sizes
- [RFC 8463](https://www.rfc-editor.org/rfc/rfc8463.html): Ed25519 signatures for DKIM
- [RFC 9989](https://www.rfc-editor.org/rfc/rfc9989.html): DMARC (May 2026, obsoletes RFC 7489 and 9091): alignment §3.2.10 and §4.4, tags §4.7, tree walk §4.10, interoperability and why not to reject on the policy alone §7.4, removed tags Appendix A.6 and C.5
- [RFC 9990](https://www.rfc-editor.org/rfc/rfc9990.html): DMARC aggregate reports, the XML format
- [RFC 8617](https://www.rfc-editor.org/rfc/rfc8617.html): ARC (Experimental)
- [RFC 3207 §6](https://www.rfc-editor.org/rfc/rfc3207.html#section-6): STARTTLS and the stripping attack
- [RFC 7672 §1.3.1, §3.1](https://www.rfc-editor.org/rfc/rfc7672.html): DANE for SMTP, downgrade, TLSA usages
- [RFC 8461 §2, §10.2](https://www.rfc-editor.org/rfc/rfc8461.html): MTA-STS, its relation to DANE, downgrade on first lookup
- [Google: Email sender guidelines](https://support.google.com/a/answer/81126): requirements from February 2024
- [Yahoo: Sender best practices](https://senders.yahooinc.com/best-practices/): requirements from February 2024
- [NIST SP 800-177 Rev. 1, Trustworthy Email](https://csrc.nist.gov/pubs/sp/800/177/r1/final): the deployment guide (February 2019)
- [rspamd DMARC module](https://docs.rspamd.com/modules/dmarc): pct sampling, forced actions, reports in Redis (the lab's receiver)
- [RFC 5321 §7.1](https://www.rfc-editor.org/rfc/rfc5321.html#section-7.1): honest uses of another sender's address (why nobody checked)
- [RFC 7208 §3.1, §11.1, §13](https://www.rfc-editor.org/rfc/rfc7208.html): why a TXT record, why the limits are low, contributors (SPF)
- [RFC 6376 §1 and §3.1](https://www.rfc-editor.org/rfc/rfc6376.html): how DKIM differs from S/MIME and OpenPGP, what selectors are for (DKIM)
- [DKIM FAQ](http://dkim.org/info/dkim-faq.html): the merger of DomainKeys and Identified Internet Mail in 2004 (DKIM)
- M. Delany, [RFC 4870](https://www.rfc-editor.org/rfc/rfc4870.html), May 2007, Historic: DomainKeys (DKIM)
- [DMARC.org: Overview](https://dmarc.org/overview/): PayPal's 2007 arrangement with Yahoo! Mail and Gmail (Introduction)
- [RFC 3207 §4](https://www.rfc-editor.org/rfc/rfc3207.html#section-4): a public server must not require STARTTLS (Transport)
- [RFC 6698 §1.1](https://www.rfc-editor.org/rfc/rfc6698.html#section-1.1): certificate authorities compared with DNSSEC's chain (Transport)
