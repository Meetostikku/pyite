# DNS and mail trust whoever answers

## Introduction

**What this module is about.** In `basics-dns` you followed a name from the root of a small Domain Name System (DNS) tree down to its
address, and the lab said DNS Security Extensions (DNSSEC) were "turned off to keep the lab simple".
This module turns them on, and then does the same for mail. It asks two plain questions. When your
computer asks "where is `www.pyite.lab`?", how does it know the answer is true? And when a message says it
is from your bank, who checked?

**The problem.** The short answer to both, as the protocols were first designed, is: nobody. DNS believes the first
answer that looks right, and mail believes whatever the sender writes. This lesson shows why, what
attackers have done with it, and what each control added since then really checks.

**Where it came from.** Before DNS, one file named every host. The Network Information Center kept it, and each host fetched a
copy. In November 1983 Paul Mockapetris wrote that the size of this table, and above all how often it
changed, were "near the limit of manageability", and proposed a database spread over many servers
instead, with local caching ([RFC 882](https://www.rfc-editor.org/rfc/rfc882.html)).

That DNS could be abused was known early. Steven Bellovin of AT&T Bell Laboratories published
"Using the Domain Name System for System Break-ins" in 1995, and his abstract credits Mockapetris
himself with noticing the vulnerability first ([Bellovin
1995](https://www.usenix.org/legacy/publications/library/proceedings/security95/bellovin.html)). It had
been written five years earlier, in 1990 ([RFC 3833
§1](https://www.rfc-editor.org/rfc/rfc3833.html#section-1)).

DNSSEC itself started with a meeting. The first design meeting, in Houston in November 1993, declared DNS data to be "public". That is the
decision behind what DNSSEC does and doesn't promise ([RFC 3833
§1](https://www.rfc-editor.org/rfc/rfc3833.html#section-1)). The story of mail, from the first SMTP standard in 1982,
is told below in "What SMTP was built to trust", and the 2008 work that showed how practical the DNS race was
is in a fold in "The race an off-path attacker runs".

**Where it's used today.** The root of the DNS tree has been signed since 15 July 2010, so a
validating resolver needs just one trust anchor, the root's key ([Internet Assigned Numbers Authority
(IANA): the root zone is now signed](https://www.iana.org/news/2010/root-zone-now-signed)). The root's
key-signing key (KSK) has since been replaced: the newest, KSK-2024, began signing the root zone on 11 October 2026 ([Internet Corporation for Assigned Names and Numbers (ICANN): root zone KSK
rollover](https://www.icann.org/resources/pages/ksk-rollover)). How many resolvers check the signatures
changes over time; the Asia-Pacific Network Information Centre (APNIC) measures it by country and
network ([APNIC DNSSEC statistics](https://stats.labs.apnic.net/dnssec)).

For mail, since February 2024 Google and Yahoo require every sender to their users to have the Sender Policy Framework (SPF) or
DomainKeys Identified Mail (DKIM), and bulk senders to have both, plus a Domain-based Message
Authentication, Reporting, and Conformance (DMARC) record ([Google's sender
guidelines](https://support.google.com/a/answer/81126); [Yahoo's sender
best practices](https://senders.yahooinc.com/best-practices/)). For organizations, the US National
Institute of Standards and Technology (NIST) publishes deployment guides for both: Special Publication
(SP) 800-81 Rev. 3 for DNS (March 2026) and SP 800-177 Rev. 1 for mail (February 2019).

**Where this lesson fits.** This is the first lesson of the DNS and email security module. The two
readings, `dnsmail-reading-dnssec` and `dnsmail-reading-email-auth`, explain the controls in depth; the
`dnssec` series (`dnsmail-dnssec-sign` to `dnsmail-dnssec-rollover`) and the `email` series
(`dnsmail-email-spf` to `dnsmail-email-transport`) build them; `dnsmail-tunnelling` and
`dnsmail-troubleshooting` come last. "The map of this module", near the end, draws the whole route.

## Before you start

- The DNS lab in the basics module, named above: the tree from the root down, a resolver, and its cache.
- IP addresses and ports, and the difference between UDP and TCP.
- The words in the next section. Skip it if you know them.

## Words this lesson uses

- **Stub resolver**: the small DNS client in every computer. It doesn't look names up itself; it asks a
  resolver and trusts what comes back (`hostnet-config-name-resolution` shows Linux's).
- **Recursive resolver** (or just *resolver*): the server that does the lookup for you, asking the root,
  then the top-level domain (TLD), then the zone's own server, and keeping the answers in its **cache**
  for their time to live (TTL).
- **Authoritative server**: a server that holds a **zone** (all the names under one point, like
  `pyite.lab.`) and answers for it from its own data.
- **Record** (resource record): one fact in a zone, such as `www.pyite.lab. 300 IN A 10.0.0.80`: the
  name, the TTL in seconds, the class, the type (`A`, an IPv4 address) and the data.
- **Mail transfer agent**: a mail server that passes messages on with the Simple Mail Transfer Protocol
  (SMTP). A domain's mail exchanger (MX) record names the server that takes its mail.
- **On-path** and **off-path**: an on-path attacker sits where the packets go (a router, a Wi-Fi access
  point) and sees every one of them; an off-path attacker can send packets but can't see the ones it
  wants to fake an answer to.

## What DNS was built to trust

DNS was designed to solve a problem of scale: the single file of host
names that every machine copied was near the limit of what could be managed ([RFC
882](https://www.rfc-editor.org/rfc/rfc882.html)). Trust was a separate question. Looking back, the authors of DNSSEC say
DNS was designed on the assumption that everyone who asks a question gets the same answer, and that all
the data is visible ([RFC 4033 §4](https://www.rfc-editor.org/rfc/rfc4033.html#section-4)). Nothing in the
answer proves who wrote it.

A question normally goes in
one User Datagram Protocol (UDP) packet and the answer comes back in another. UDP has no connection and
no handshake: the resolver accepts the first answer whose details match the question it asked, and the
answer wins whoever sent it.

Why UDP? The original standard prefers it for questions because it has lower overhead and performs
better ([RFC 1035 §4.2](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.2)): one packet each way, and
nothing for the server to remember. The price is what this section is about. A TCP connection opens with
an exchange that a stranger who can't see the packets can only complete by guessing. A UDP answer needs
no such exchange, so faking one takes a single packet.

What has to match? The answer must come back from the address the question went to, to the port it came
from, carry the same 16-bit **query ID** and repeat the same question (RFC 5452 §3). Everything else in
the packet, including every address in it, is taken on trust. The ID sits in the first two bytes of the
DNS header:

```figure
type: header
title: The DNS message header, in a question the resolver sends to ns1
note: "Layout from RFC 1035 §4.1.1; the AD and CD bits from RFC 4035 §3.2 and RFC 6895 §2."
fields:
  - {name: ID, bits: 16, value: "0x1a2b", highlight: true, about: "Query ID: the answer must repeat it"}
  - {name: QR, bits: 1, value: 0, about: "0 a question, 1 an answer"}
  - {name: Opcode, bits: 4, value: 0, about: "0 a standard query"}
  - {name: AA, bits: 1, value: 0, about: "Authoritative Answer"}
  - {name: TC, bits: 1, value: 0, about: "TrunCated: the answer didn't fit, ask again over TCP"}
  - {name: RD, bits: 1, value: 0, about: "Recursion Desired"}
  - {name: RA, bits: 1, value: 0, about: "Recursion Available"}
  - {name: Z, bits: 1, value: 0, about: "reserved, always 0"}
  - {name: AD, bits: 1, value: 0, about: "Authentic Data: a validating resolver checked the signatures"}
  - {name: CD, bits: 1, value: 0, about: "Checking Disabled: don't validate for me"}
  - {name: RCODE, bits: 4, value: 0, about: "Response code: 0 no error, 2 server failure, 3 no such name"}
  - {name: QDCOUNT, bits: 16, value: 1, about: "questions in the message"}
  - {name: ANCOUNT, bits: 16, value: 0, about: "answer records"}
  - {name: NSCOUNT, bits: 16, value: 0, about: "authority records"}
  - {name: ARCOUNT, bits: 16, value: 1, about: "additional records (here the EDNS options)"}
```

Sixteen bits is 65,536 possible IDs. That sounds like a lot, until you remember that a forged answer
costs one small packet and the attacker can send thousands while the real answer is on its way.

### The race an off-path attacker runs

**Cache poisoning** means getting a false record into a resolver's cache, so that every client of that
resolver gets the false answer until it expires. The attacker doesn't need to see the question. It only
needs the resolver to ask one, then floods it with forged answers guessing the ID, hoping one lands
before the real one.

```show
title: A forged answer races the real one
text: Step through an off-path attacker guessing the query ID while ns1's real answer travels.
simplifies: One query and a handful of guesses; a real attack sends thousands of forged answers per query, and repeats with new names until one wins. IDs and ports are examples.
stage:
  nodes:
    client: {at: [40, 130], label: client, kind: host}
    resolver: {at: [250, 130], label: resolver, kind: server}
    ns1: {at: [470, 40], label: "ns1 (pyite.lab)", kind: server}
    attacker: {at: [470, 230], label: "attacker (off-path)"}
  links:
    - client-resolver
    - resolver-ns1
    - resolver-attacker
tables:
  "resolver: cache":
    columns: [name, type, data]
    rows: []
simulate:
  - caption: client asks the resolver for www.pyite.lab. The resolver has no answer cached, so it has to ask ns1.
    send:
      - {from: client, to: resolver, label: "A? www.pyite.lab", color: "#1c7ed6"}
  - caption: The resolver sends its question to ns1 from source port 33001 with query ID 0x1a2b. The attacker can't see this packet.
    send:
      - from: resolver
        to: ns1
        label: "A? www.pyite.lab"
        color: "#1c7ed6"
        pdu: {proto: DNS query, ID: "0x1a2b", Source port: 33001, Question: "www.pyite.lab A"}
  - caption: The attacker sends answers that claim to come from ns1, each with a different guess at the ID. A wrong ID is thrown away.
    send:
      - from: attacker
        to: resolver
        label: "forged: ID 0x0001"
        color: "#c92a2a"
        drop: "wrong ID"
        pdu: {proto: DNS answer (forged), Source address: "ns1's address", ID: "0x0001", Answer: "www A 10.0.1.1"}
  - caption: One guess matches the ID and the port before ns1's answer arrives. The resolver accepts it and caches the attacker's address.
    send:
      - from: attacker
        to: resolver
        label: "forged: ID 0x1a2b"
        color: "#c92a2a"
        pdu: {proto: DNS answer (forged), Source address: "ns1's address", ID: "0x1a2b", Answer: "www A 10.0.1.1"}
        new: [ID]
    tables: {"resolver: cache": {set: [[www.pyite.lab, A, "10.0.1.1 (forged)"]]}}
  - caption: ns1's real answer arrives a moment later. The question has already been answered, so the resolver drops it.
    send:
      - {from: ns1, to: resolver, label: "www A 10.0.0.80", color: "#2b8a3e", drop: "already answered"}
  - caption: In the end client gets the attacker's address, and so does every client that asks this resolver until the record's TTL runs out.
    send:
      - {from: resolver, to: client, label: "www A 10.0.1.1", color: "#c92a2a"}
```

The attacker doesn't have to wait for a question either. Anyone a resolver serves can ask it for the
name to be spoofed, and a name missing from the cache makes the resolver go and ask (RFC 5452 §4.1).
Asking for names that are never cached starts a fresh race every time.

Three weaknesses made this practical: the small ID space, several questions for the same name in
flight at once, and resolvers that always sent from the same source port ([vulnerability note, July
2008](https://www.kb.cert.org/vuls/id/800113)).

<details class="deeper"><summary>Going deeper: who showed that the race was practical</summary>

In 2008 Dan Kaminsky showed how effective and practical it was to forge answers by asking for names
that are never cached. Carnegie Mellon's vulnerability note `VU#800113` (8 July 2008) names the
weaknesses, and vendors shipped random source ports that summer.

</details>

The fix, written down in RFC 5452 (January 2009), was to make the
resolver's **source port** unpredictable as well as the ID, picked from 53 or 1024 and above (§9.2).

The attacker now has to guess the port too, up to about 16 more bits. That lengthens the odds a great
deal, but it is still a guessing game. The authors claimed no more than that: their goal was to make the
existing DNS as secure as possible within the current protocol, while the cryptographic version was being
finished ([RFC 5452 §1](https://www.rfc-editor.org/rfc/rfc5452.html#section-1)). Nothing in the answer proves where it came from.

### A liar on the path

Randomization only helps against an attacker who can't see the question. An attacker *on the path*
(a compromised router at a provider, a hostile Wi-Fi hotspot, malware on your home router) sees the ID
and the port in clear and answers first, every time. Or it lets the question through and rewrites the
answer on its way back. No guessing is needed.

```show
title: An on-path attacker answers for ns1
text: Step through a router on the resolver's path that redirects DNS questions to itself, first without and then with signatures.
simplifies: The router answers from its own server, as the bogus lab does with a redirect rule. Signatures are shown as one check; the next lesson takes them apart.
stage:
  nodes:
    client: {at: [40, 130], label: client, kind: host}
    resolver: {at: [230, 130], label: resolver, kind: server}
    router: {at: [420, 130], label: "router (attacker)"}
    ns1: {at: [610, 130], label: "ns1 (pyite.lab)", kind: server}
  links:
    - client-resolver
    - resolver-router
    - router-ns1
simulate:
  - caption: The resolver asks ns1 for www.pyite.lab. The question passes through the router, which reads the ID and the port in clear.
    send:
      - from: resolver
        to: router
        label: "A? www.pyite.lab"
        color: "#1c7ed6"
        pdu: {proto: DNS query, ID: "0x7c41", Source port: 51877, Question: "www.pyite.lab A"}
  - caption: The router never passes it on. It answers itself, with the right ID and port and ns1's address as the source. Randomization can't help.
    send:
      - from: router
        to: resolver
        label: "www A 10.0.1.1"
        color: "#c92a2a"
        pdu: {proto: DNS answer (forged), Source address: "ns1's address", ID: "0x7c41", Answer: "www A 10.0.1.1"}
  - caption: Without DNSSEC the resolver has no way to tell, so client is sent to the attacker's address.
    send:
      - {from: resolver, to: client, label: "www A 10.0.1.1", color: "#c92a2a"}
  - caption: Now pyite.lab is signed and the resolver validates. The router's answer has no valid signature from pyite.lab's key, so the resolver rejects it.
    send:
      - from: router
        to: resolver
        label: "www A 10.0.1.1, no valid RRSIG"
        color: "#c92a2a"
        drop: "signature fails"
  - caption: In the end the resolver answers client with a server failure instead of a lie. The attacker can still stop the name working, but can't send client elsewhere.
    send:
      - {from: resolver, to: client, label: "SERVFAIL", color: "#c92a2a"}
```

The router in the last steps can still drop every answer, so DNSSEC doesn't keep a name working. What it
changes is the outcome: a lie becomes a failure you can see. You build exactly this attack in
`dnsmail-dnssec-bogus`.

## What SMTP was built to trust

Mail has the same history. SMTP (RFC 5321) moves a message between servers in a short conversation, and
the sender states who it is at every step. Nothing in SMTP checks those statements: RFC 7208's abstract
says plainly that the existing protocols place no restriction on what a sending host uses as its names.

Part of the reason is the goal. The first SMTP standard, in August 1982, set out "to transfer mail
reliably and efficiently" ([RFC 821](https://www.rfc-editor.org/rfc/rfc821.html)), and says nothing about
proving who sent it. The openness is also useful: the current standard names mail sent by one user on behalf of another, and replies
that should go to a special address.

The current standard admits the cost: it calls SMTP mail "inherently insecure" and says even casual
users can write a message that fools a naive reader. It still calls efforts to stop people from setting
other return addresses "largely misguided", because they break those legitimate uses. Real security, it
says, lies in signing the message itself ([RFC 5321
§7.1](https://www.rfc-editor.org/rfc/rfc5321.html#section-7.1)). Keep that tension in mind. Every mail
control in this module has to tell a forger from a legitimate third party, and most of their awkward
corners come from there.

There are two "from" addresses, and they are easy to confuse:

| | Where it is | Who reads it | Standard |
|---|---|---|---|
| **Envelope sender** (`MAIL FROM`, the *reverse-path*) | in the SMTP conversation, not in the message | the servers: bounces go back to it | RFC 5321 §3.3, §4.1.1.2 |
| **Header `From:`** | in the message itself | the person: it is what the mail program shows | RFC 5322 §3.6.2 |

A letter in an envelope is a good picture: the post office reads the return address on the envelope,
you read the signature at the bottom of the letter, and they don't have to match. The picture stops
where mail differs from paper: the sender writes both, freely.

```show
title: A message that says it is from the boss
text: Step through a server outside pyite.lab handing mx1 a message with a forged From line.
simplifies: The SMTP replies (250 OK) and the TCP handshake are left out; the server and names are examples.
stage:
  nodes:
    attacker: {at: [40, 130], label: "attacker's server", kind: server}
    mx1: {at: [280, 130], label: "mx1 (pyite.lab mail)", kind: server}
    alice: {at: [520, 130], label: alice, kind: host}
  links:
    - attacker-mx1
    - mx1-alice
simulate:
  - caption: The sending server names itself. mx1 has no way to check the name with SMTP alone.
    send:
      - from: attacker
        to: mx1
        label: "EHLO mail.example.net"
        color: "#1c7ed6"
        pdu: {proto: SMTP EHLO, Name: mail.example.net}
  - caption: The envelope sender is any address the server likes. Bounces would go there.
    send:
      - from: attacker
        to: mx1
        label: "MAIL FROM:<x@example.net>"
        color: "#1c7ed6"
        pdu: {proto: SMTP MAIL, Reverse-path: "x@example.net"}
  - caption: The recipient is real, so mx1 accepts the message for alice.
    send:
      - from: attacker
        to: mx1
        label: "RCPT TO:<alice@pyite.lab>"
        color: "#1c7ed6"
        pdu: {proto: SMTP RCPT, Forward-path: "alice@pyite.lab"}
  - caption: The message itself carries a From line naming pyite.lab's chief executive. Nothing compares it with the envelope.
    send:
      - from: attacker
        to: mx1
        label: "DATA From: ceo@pyite.lab"
        color: "#c92a2a"
        pdu: {proto: SMTP DATA, "From:": "ceo@pyite.lab", "Subject:": "Urgent: pay this invoice"}
  - caption: In the end alice's mail program shows a message from ceo@pyite.lab. Only the header was forged, and nothing in SMTP checked it.
    send:
      - {from: mx1, to: alice, label: "From: ceo@pyite.lab", color: "#c92a2a"}
```

RFC 9989 (May 2026, the current specification of DMARC) puts it in one line: the `From:` address "has
been trivially forged throughout the history of email" (§4.2). Phishing that impersonates a company is
built on it.

## DNS as a way out

The third abuse is quieter. Almost every network lets its machines resolve names, and a resolver will
forward a question for any name to whichever server is authoritative for it. So a program that wants to
send data out can put the data *in the name*: `mzxw6ytb.t.example.` is a question to the server for
`t.example`, which the program's owner runs, and the answer can carry instructions back.

```show
title: Data leaving in the names of DNS questions
text: Step through malware on a laptop sending data to a server it controls, through the company's own resolver.
simplifies: The data is shown as one short chunk; a real tunnel splits a file into many names. t.example stands for any domain the attacker registers.
stage:
  nodes:
    laptop: {at: [40, 130], label: "laptop (malware)", kind: host}
    resolver: {at: [250, 130], label: "company resolver", kind: server}
    fw: {at: [450, 130], label: "firewall: DNS allowed"}
    evil: {at: [650, 130], label: "ns for t.example", kind: server}
  links:
    - laptop-resolver
    - resolver-fw
    - fw-evil
simulate:
  - caption: The malware encodes a chunk of a file as letters and asks for a name made of them under t.example.
    send:
      - from: laptop
        to: resolver
        label: "TXT? mzxw6ytb.t.example"
        color: "#e8590c"
        pdu: {proto: DNS query, Question: "mzxw6ytb.t.example TXT"}
  - caption: The resolver doesn't know t.example, so it forwards the question to the domain's server. The firewall allows it, because the resolver is allowed to speak DNS.
    send:
      - {path: [resolver, fw, evil], label: "TXT? mzxw6ytb.t.example", color: "#e8590c"}
  - caption: The attacker's server decodes the name, keeps the data and answers with the next instruction in a TXT record.
    send:
      - {path: [evil, fw, resolver, laptop], label: "TXT \"sleep 60\"", color: "#c2255c"}
  - caption: In the end the data left and a command came back, and every packet was an ordinary DNS question to the company's own resolver.
```

MITRE ATT&CK, a public catalog of the techniques attackers use, lists this as `T1071.004`, *Application Layer Protocol: DNS*, used to blend in with
normal traffic. DNSSEC doesn't help here at all: the attacker's zone can be perfectly signed. Spotting it
takes looking at the questions themselves, which is what `dnsmail-tunnelling` does.

## The controls, and the question each answers

Every control below answers one narrow question. Most confusion about DNS and mail security comes from
expecting one of them to answer a different one.

**DNSSEC** (RFC 4033–4035) answers: *is this data what the zone's owner signed?* The owner signs each set
of records with a private key; a resolver that validates checks the signature against a key it reached
by a chain from the root (`dnsmail-reading-dnssec`). It gives no secrecy: RFC 4033 §1 says the extensions
"do not provide confidentiality", and §4 says DNSSEC gives no protection against denial of service.

The missing secrecy was a decision, not an oversight. DNSSEC's designers ruled disclosure out of
scope and asked for two services only: proof that the data is unchanged, and proof of where it came
from. They also required the result to work alongside DNS without security ([RFC 3833
§1](https://www.rfc-editor.org/rfc/rfc3833.html#section-1)). That last demand is why an unsigned zone still resolves today, and why a validator needs a way to tell
"unsigned" from "signature removed".

**Encrypted DNS** (DNS over TLS, DoT, RFC 7858, on port 853; DNS over HTTPS, DoH, RFC 8484) answers: *can
anyone on the path to my resolver read or change my questions?* It protects the link from the stub to
the resolver, the stretch where hotspots and home routers sit. It says nothing about whether the
resolver's answer is true: a resolver that was itself poisoned hands you the poison through an
encrypted tunnel.

It came much later because the view of privacy changed. The authors of DNS over TLS write that privacy
was either not seen as a requirement for DNS, or the network was assumed to be private enough, and that
recent events were changing that view ([RFC 7858 §1](https://www.rfc-editor.org/rfc/rfc7858.html#section-1)).

The two forms make different bargains. DNS over TLS has a port of its own, chosen so that neither side
has to negotiate whether to encrypt, which also leaves less room for a downgrade ([RFC 7858
§3.1](https://www.rfc-editor.org/rfc/rfc7858.html#section-3.1)). An effect of that is that a firewall can see
it and block it.

DNS over HTTPS was designed to stop devices on the path from interfering with DNS, and
to let web applications look up names from a browser ([RFC 8484
§1](https://www.rfc-editor.org/rfc/rfc8484.html#section-1)). It uses ordinary HTTPS, so as an effect your own
firewall can't easily tell it from web browsing either.

**Sender Policy Framework** (SPF, RFC 7208) answers: *may this Internet Protocol (IP) address send mail
for the envelope domain?* The domain publishes the list of its sending servers in DNS. It checks the
envelope (and the `HELO` name), never the `From:` a person sees (§2.2).

**DomainKeys Identified Mail** (DKIM, RFC 6376) answers: *did the domain in `d=` sign these header
fields and this body?* The sending domain signs; the public key is in DNS. A valid signature says
nothing about whether `d=` is the domain in `From:`.

**Domain-based Message Authentication, Reporting and Conformance** (DMARC, RFC 9989) answers: *does the
visible `From:` domain line up with a domain that passed SPF or DKIM, and what does that domain ask
receivers to do when it doesn't?* Its policy is `none`, `quarantine` or `reject` (§4.7), and it asks for
reports.

**DNS-based Authentication of Named Entities** for SMTP (DANE, RFC 7672) and **SMTP MTA Strict Transport
Security** (MTA-STS, RFC 8461) answer: *must the next mail server be reached over Transport Layer
Security (TLS), and with which key or certificate?* Without them, an attacker who removes the server's
offer of `STARTTLS` gets the message in clear text (RFC 7672 §1.3.1).

Why two answers to one question? DANE needs the receiving domain to be signed with DNSSEC. MTA-STS
exists for domains where that is "undesirable or impractical". It relies on certificate authorities
instead, and its authors state the price openly: a risk of malicious downgrades ([RFC 8461
§2](https://www.rfc-editor.org/rfc/rfc8461.html#section-2)).

| Control | The question it answers | What it does not do |
|---|---|---|
| DNSSEC | is this the data the zone owner signed? | hide anything; keep a name working under attack |
| DoT, DoH | can the path to my resolver read or change my questions? | prove the resolver's answer is true |
| SPF | may this address send for the envelope domain? | check the `From:` a person reads; survive forwarding |
| DKIM | did domain `d=` sign these headers and body? | say that `d=` is the `From:` domain |
| DMARC | does `From:` align with an SPF or DKIM pass, and what to do if not? | stop look-alike domains (`pyite-lab.example`) |
| DANE, MTA-STS | must the next hop use TLS, with which key? | protect the message once it is delivered |

Notice how they stack. DANE's records only mean something if they are signed, so DANE needs DNSSEC.
DMARC needs SPF or DKIM underneath. None of them stops a look-alike domain that its owner signs and
authenticates perfectly.

```quiz
question: "A café's Wi-Fi gives you its own resolver, which you reach over DNS over HTTPS. The resolver has a poisoned cache entry for your bank. What protects you?"
choices:
  - text: "DoH, because the answer travels encrypted"
    why: "DoH protects the questions and answers between you and the resolver. The resolver's cached answer is already false, and DoH faithfully delivers it."
  - text: "DNSSEC validation, if the bank's zone is signed and something on your side validates"
    correct: true
    why: "Only a signature check can tell a true record from a false one. A false record for a signed zone has no valid signature, so a validator refuses it."
  - text: "Source-port randomization in the resolver"
    why: "That makes a poisoning race harder to win. Here the race is already won: the false entry is in the cache."
```

```show
title: Each control answers one narrow question
text: Step through the controls one at a time, and what each one checks and doesn't.
simplifies: "Each control is cut to one question, as in the table above; how each one checks is taught in its own lesson and lab."
scene:
  type: table
  from: "this lesson's table; RFC 4033, 7858, 8484, 7208, 6376, 9989, 7672, 8461"
tables:
  "one question each":
    columns: [control, asks, does not]
    rows: []
simulate:
  - caption: "DNSSEC asks whether this is the data the zone's owner signed. It hides nothing (RFC 4033 §1) and can't keep a name working under attack (§4)."
    tables: {"one question each": {set: [[DNSSEC, "data the zone owner signed?", "hide anything; keep it up"]]}}
  - caption: "DNS over TLS and DNS over HTTPS protect the path from your computer to its resolver. They don't prove the resolver's answer is true."
    tables: {"one question each": {set: [["DoT, DoH", "path to resolver protected?", "prove the answer is true"]]}}
  - caption: "SPF asks whether this address may send for the envelope domain. It never checks the From: a person reads, and forwarding breaks it."
    tables: {"one question each": {set: [[SPF, "may this IP send for envelope?", "check the From: people read"]]}}
  - caption: "DKIM asks whether the domain in d= signed these headers and this body. It doesn't say that d= is the From: domain."
    tables: {"one question each": {set: [[DKIM, "did domain d= sign this?", "say d= is the From: domain"]]}}
  - caption: "DMARC asks whether From: lines up with a domain that passed SPF or DKIM, and what to do if not. A look-alike domain passes it."
    tables: {"one question each": {set: [[DMARC, "From: aligned with a pass?", "stop look-alike domains"]]}}
  - caption: "DANE and MTA-STS ask whether the next mail server must be reached over TLS, and with which key. They don't protect a message once delivered."
    tables: {"one question each": {set: [["DANE, MTA-STS", "must next hop use TLS?", "protect mail once delivered"]]}}
  - caption: "In the end they stack: DANE means something only if its records are signed, so it needs DNSSEC, and DMARC needs SPF or DKIM underneath."
    mark: {"one question each": {"DANE, MTA-STS": info, DMARC: info, DNSSEC: ok, SPF: ok, DKIM: ok}}
```

## What goes wrong in practice

Controls fail in ordinary, operational ways, and the labs make you meet each one:

- **Signatures that expire.** A DNSSEC signature has an end date. When the signing process stops, the
  zone keeps being served and every validating resolver starts refusing it a few days later
  (`dnsmail-dnssec-rollover`).
- **A key change the parent never hears about.** The parent zone points at the child's key. Change the
  key without changing the pointer and the zone goes dark for validators.
- **Mail that forwarding breaks.** A mailing list or a forwarding rule resends your message from its own
  servers, so SPF fails at the next hop. DKIM survives if nobody changes the signed parts.
- **Policies left at "monitor".** A DMARC policy of `none` produces reports and protects nobody, which
  is why it is the first step and not the last.

```show
title: Four ordinary ways the controls fail
text: Step through the failures the labs make you meet, and what each one teaches.
simplifies: "One line per failure; the labs show each in full, with the logs and records."
scene:
  type: table
  from: "this lesson's list; dnsmail-dnssec-rollover; RFC 7208, RFC 6376, RFC 9989 §4.7"
tables:
  "what goes wrong":
    columns: [failure, what follows, keep in mind]
    rows: []
simulate:
  - caption: "A DNSSEC signature has an end date. If the signing process stops, the zone is still served, and a few days later every validating resolver refuses it."
    tables: {"what goes wrong": {set: [["signatures expire", "validators refuse the zone", "keep the signer running"]]}}
    mark: {"what goes wrong": {"signatures expire": bad}}
  - caption: "The parent zone points at the child's key. Change the key without changing that pointer and the zone goes dark for validators."
    tables: {"what goes wrong": {set: [["key changed, pointer not", "zone dark for validators", "change the pointer with it"]]}}
    mark: {"what goes wrong": {"key changed, pointer not": bad}}
  - caption: "A mailing list or forwarding rule resends your message from its own servers, so SPF fails at the next hop. DKIM survives if nobody changes the signed parts."
    tables: {"what goes wrong": {set: [["mail forwarded", "SPF fails at the next hop", "DKIM survives if unchanged"]]}}
    mark: {"what goes wrong": {"mail forwarded": warn}}
  - caption: "In the end the quietest failure is a DMARC policy left at none: it produces reports and protects nobody, so it is the first step and not the last."
    tables: {"what goes wrong": {set: [["DMARC left at none", "reports, no protection", "a first step, not the last"]]}}
    mark: {"what goes wrong": {"DMARC left at none": warn}}
```

## The map of this module

```mermaid
flowchart TD
  P["primer (this lesson)"] --> RD["reading: a chain of signatures"]
  RD --> S["dnssec series: sign, chain, bogus, rollover"]
  P --> RE["reading: who may send as you"]
  RE --> E["email series: SPF, DKIM, DMARC, transport"]
  P --> T["tunneling: DNS as a way out"]
  S --> TS["troubleshooting"]
  E --> TS
  T --> TS
```

The labs can be taken in any order, and each one lists what it needs under **Before you start**. The
DNSSEC series signs a small DNS tree like the one in `basics-dns`, from the root down, and then attacks
it and breaks it. The email series builds two mail domains and a partner who forwards mail, and adds SPF,
DKIM, DMARC and a secure transport one at a time. The tunneling lab carries a file out through a
company's resolver and then finds it in the logs.

## Summary

- DNS was designed for scale. A resolver accepts the first answer that matches its question, and
  nothing in a plain answer proves who wrote it.
- An off-path attacker has to guess the query ID and the source port. Random ports lengthen the odds
  of that race, and they prove nothing.
- An on-path attacker sees both numbers and needs no guess. Only a signature on the data lets a
  resolver refuse the forged answer.
- SMTP doesn't check who a sender claims to be. The envelope sender is for the servers, the From
  header is what a person reads, and the two needn't match.
- A resolver carries a question for any name to that name's own server, so data can leave a network
  inside the names themselves.
- Each control answers one narrow question. Most confusion comes from expecting one of them to
  answer another's.
- The controls stack: DANE needs DNSSEC, and DMARC needs SPF or DKIM underneath. None of them stops
  a look-alike domain.
- Controls often fail in ordinary ways: signatures expire, a parent isn't told about a new key,
  forwarding breaks SPF, and a policy stays at monitoring.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Cache poisoning | Getting a false record into a resolver's cache, so that all its clients get the false answer | The race an off-path attacker runs |
| Query ID | The 16-bit number in a DNS question that the answer must repeat | What DNS was built to trust |
| Off-path attacker | Can send packets, but can't see the ones it wants to fake an answer to | Words this lesson uses |
| On-path attacker | Sits where the packets go, and sees every one of them | Words this lesson uses |
| Envelope sender | The return address in the SMTP conversation; bounces go there | What SMTP was built to trust |
| Header From | The sender line inside the message, which the mail program shows | What SMTP was built to trust |
| DNSSEC | Signatures that show whether DNS data is what the zone's owner signed | The controls, and the question each answers |
| Encrypted DNS | DNS over TLS or HTTPS; protects the path between a computer and its resolver | The controls, and the question each answers |
| SPF | A domain's published list of the servers that may send for its envelope domain | The controls, and the question each answers |
| DKIM | A domain's signature over a message's body and chosen headers | The controls, and the question each answers |
| DMARC | Checks that the From domain lines up with an SPF or DKIM pass, and says what to do if not | The controls, and the question each answers |
| DANE and MTA-STS | Two ways to say that the next mail server must be reached over TLS | The controls, and the question each answers |

## Check your understanding

```quiz
question: "A resolver picks a random source port and a random query ID for every question. Which attacker does that stop?"
choices:
  - text: "Both off-path and on-path attackers"
    why: "An on-path attacker sees the port and the ID in the question itself, so there is nothing left to guess."
  - text: "It makes an off-path attacker guess about 32 bits instead of 16, but stops neither for certain"
    correct: true
    why: "It lengthens the odds of the race (RFC 5452 §9.2). It proves nothing about who sent an answer."
  - text: "Only on-path attackers, because they can't see random ports"
    why: "Being on the path means seeing every packet, ports included."
```

```quiz
question: "A message arrives with `MAIL FROM:<bounces@lists.example.org>` and `From: ceo@pyite.lab`. SPF for lists.example.org passes. What does that tell alice?"
choices:
  - text: "That the message really came from pyite.lab's chief executive"
    why: "SPF checked the envelope domain, lists.example.org. It said nothing about the From line alice sees."
  - text: "That the sending server may send for lists.example.org, and nothing about the From line"
    correct: true
    why: "SPF answers one question about the envelope (RFC 7208 §2.2). Tying the result to From is DMARC's job."
  - text: "That the message is spam, because the two domains differ"
    why: "Lists and forwarders send with their own envelope all the time. A difference alone proves nothing either way."
```

```quiz
question: "Malware sends a file out as DNS questions for names under a domain its owner signed with DNSSEC. What does validation at the company resolver do?"
choices:
  - text: "It blocks the tunnel, because the names are random"
    why: "Validation checks signatures, not what names look like. The attacker's zone is signed correctly."
  - text: "Nothing: the answers validate, and the data has already left in the questions"
    correct: true
    why: "DNSSEC protects the integrity of answers. Spotting a tunnel means looking at the questions: their length, randomness and volume."
  - text: "It returns SERVFAIL, because the attacker's key isn't trusted"
    why: "The attacker's zone hangs from the real root through a real DS record, so its chain validates like any other."
```

## Where you'll see this

- `dnsmail-reading-dnssec`: how the signatures, keys and the chain from the root work.
- `dnsmail-dnssec-sign`, `dnsmail-dnssec-chain`: sign a zone, then link it to the root.
- `dnsmail-dnssec-bogus`: the on-path attacker of this lesson, against a validating resolver.
- `dnsmail-dnssec-rollover`: key changes and the expired-signature outage.
- `dnsmail-reading-email-auth` and the email series (`dnsmail-email-spf` to `dnsmail-email-transport`):
  SPF, DKIM, DMARC and secure transport between two mail domains.
- `dnsmail-tunnelling`: data leaving in DNS questions, and how to see it.
- `basics-dns`: the tree, the resolver and the cache this module starts from.

## Reference

- [RFC 1035 §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1): the DNS header and its 16-bit ID
- [RFC 6895 §2](https://www.rfc-editor.org/rfc/rfc6895.html#section-2): the header's flag bits, with AD and CD
- [RFC 5452](https://www.rfc-editor.org/rfc/rfc5452.html) (January 2009): §3 what an answer must match, §9.2 unpredictable source port and ID
- [CERT VU#800113](https://www.kb.cert.org/vuls/id/800113) (8 July 2008): the 2008 cache poisoning weaknesses and source-port randomization (The race an off-path attacker runs, and its fold)
- [RFC 4033](https://www.rfc-editor.org/rfc/rfc4033.html): §1 no confidentiality, §4 services not provided (no denial-of-service protection)
- [RFC 4034](https://www.rfc-editor.org/rfc/rfc4034.html) and [RFC 4035](https://www.rfc-editor.org/rfc/rfc4035.html): DNSSEC records and protocol
- [RFC 7858](https://www.rfc-editor.org/rfc/rfc7858.html) (May 2016): DNS over TLS, port 853, stub to recursive
- [RFC 8484](https://www.rfc-editor.org/rfc/rfc8484.html) (October 2018): DNS over HTTPS
- [RFC 5321](https://www.rfc-editor.org/rfc/rfc5321.html): §2.3.1, §3.3 and §4.1.1.2, the envelope and its reverse-path
- [RFC 5322 §3.6.2](https://www.rfc-editor.org/rfc/rfc5322.html#section-3.6.2): the From header field
- [RFC 7208](https://www.rfc-editor.org/rfc/rfc7208.html) (April 2014): SPF; the abstract, and §2.2 the identities it checks
- [RFC 6376](https://www.rfc-editor.org/rfc/rfc6376.html) (September 2011, STD 76): DKIM signatures and the `d=` domain
- [RFC 9989](https://www.rfc-editor.org/rfc/rfc9989.html) (May 2026, obsoletes RFC 7489 and RFC 9091): DMARC; §4.2 the forged From, §4.7 policies
- [RFC 7672](https://www.rfc-editor.org/rfc/rfc7672.html) (October 2015): DANE for SMTP; §1.3.1 the downgrade to clear text
- [RFC 8461](https://www.rfc-editor.org/rfc/rfc8461.html) (September 2018): MTA-STS
- [MITRE ATT&CK T1071.004](https://attack.mitre.org/techniques/T1071/004/): Application Layer Protocol: DNS
- P. Mockapetris, [RFC 882, Domain Names: Concepts and Facilities](https://www.rfc-editor.org/rfc/rfc882.html), November 1983: the host table near the limit of manageability, and a distributed database instead (Introduction)
- [RFC 1034 §2.1](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.1) and [RFC 1035 §4.2](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.2): one file of names fetched by all hosts; why datagrams are preferred for queries
- Steven M. Bellovin, [Using the Domain Name System for System Break-ins](https://www.usenix.org/legacy/publications/library/proceedings/security95/bellovin.html), 5th USENIX UNIX Security Symposium, 1995: the abstract, DNS abused to subvert system security (Introduction)
- D. Atkins and R. Austein, [RFC 3833, Threat Analysis of the Domain Name System](https://www.rfc-editor.org/rfc/rfc3833.html), August 2004: §1 the 1993 Houston meeting, public data out of scope, the date of Bellovin's paper (The controls, and the question each answers; Introduction)
- J. Postel, [RFC 821](https://www.rfc-editor.org/rfc/rfc821.html), August 1982: the objective of SMTP
- [RFC 5321 §7.1](https://www.rfc-editor.org/rfc/rfc5321.html#section-7.1): mail security and spoofing, and why restricting sender addresses is called misguided
- [IANA: The root zone is now signed](https://www.iana.org/news/2010/root-zone-now-signed) (15 July 2010): the signed root and its trust anchor (Introduction)
- [ICANN: Root zone KSK rollover](https://www.icann.org/resources/pages/ksk-rollover): KSK-2024 signing the root zone since 11 October 2026 (Introduction)
- [APNIC: DNSSEC validation statistics](https://stats.labs.apnic.net/dnssec): validation rates by country and network (Introduction)
- [Google: Email sender guidelines](https://support.google.com/a/answer/81126) and [Yahoo: Sender best practices](https://senders.yahooinc.com/best-practices/): requirements from February 2024 (Introduction)
- [NIST SP 800-81 Rev. 3](https://csrc.nist.gov/pubs/sp/800/81/r3/final) (March 2026) and [NIST SP 800-177 Rev. 1](https://csrc.nist.gov/pubs/sp/800/177/r1/final) (February 2019): the deployment guides for DNS and for mail (Introduction)
