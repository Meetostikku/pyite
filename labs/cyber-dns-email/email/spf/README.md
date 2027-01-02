# SPF: which servers may send for a domain

## Introduction

**What this lab does.** The Simple Mail Transfer Protocol (SMTP) lets any server name any sender, so a
message can claim to come from a domain it has nothing to do with. `dnsmail-primer` showed why, and
`dnsmail-reading-email-auth` how three checks published in the Domain Name System (DNS) answer it one
question at a time. The first is the Sender Policy Framework (SPF): a domain lists, in DNS, the servers
that may use its name in the envelope of a message. This lab publishes that list for `pyite.lab` and
makes the receiving server act on it.

**Where it came from.** SPF grew out of work that began in the summer of 2003 and was in use before it
was first written down as Request for Comments (RFC) 4408 in 2006; its current text is RFC 7208 (April 2014). The people behind
it are in the fold "where SPF came from" in Concepts below. Since February 2024, Google
requires every sender to Gmail to set up SPF or DomainKeys Identified Mail (DKIM) ([Google's sender
guidelines](https://support.google.com/a/answer/81126)).

**Where this lab fits.** This is the first of four labs in the `email` series of the DNS and email
security module: `dnsmail-email-spf` (this lab), `dnsmail-email-dkim`, `dnsmail-email-dmarc` and
`dnsmail-email-transport`. Each one adds a control to the same two mail domains, `pyite.lab` and
`partner.lab`.

## Before you start

- `dnsmail-reading-email-auth`: the envelope and the letter, and what the Sender Policy Framework
  (SPF), DomainKeys Identified Mail (DKIM) and Domain-based Message Authentication, Reporting, and
  Conformance (DMARC) each check.
- `basics-dns`: text (TXT) and Mail Exchanger (MX) records, and asking a resolver with `dig`.
- `dnsmail-primer`: the resolver and the authoritative server in a lab like this one.
- How a mail server hands a message on, one command at a time. The reading above shows a whole session.

## Scenario

alice works at `pyite.lab`; carol works at the partner company `partner.lab`. Their two mail servers
talk across `r1`, and the `attacker` sits on the path to carol's server `mx2`, with its own domain
`pyite-lab.example`. This morning carol got a payment request "from" pyite.lab's boss, Dana. It was forged. Your job is to make
pyite.lab say, in the Domain Name System (DNS), which server sends its mail,
and to make mx2 refuse mail that breaks that rule.

| Node | Interface | Address | Role |
|---|---|---|---|
| `ns1` | eth1 | `192.168.1.10/24` | authoritative DNS for `pyite.lab`, `partner.lab` and `pyite-lab.example` (BIND) |
| `resolver` | eth1 | `192.168.2.10/24` | the validating resolver every node uses (Unbound) |
| `mta1` | eth1 | `192.168.3.10/24` | `mta1.pyite.lab`: pyite.lab's outgoing mail server (Postfix and rspamd) |
| `mx1` | eth1 | `192.168.4.10/24` | `mx1.pyite.lab`: pyite.lab's incoming mail, alice's mailbox (Postfix) |
| `clients` | eth1 | `192.168.5.10/24` | alice's computer |
| `mx2` | eth1 | `192.168.6.10/24` | `mx2.partner.lab`: carol's mail server (Postfix and rspamd) |
| `fwd1` | eth1 | `192.168.7.10/24` | `lists.partner.lab`: partner.lab's forwards and mailing list |
| `attacker` | eth1 / eth2 | `198.51.100.10/24`, `192.168.6.1/24` | the way into partner.lab's mail network, and the attacker |
| `r1` | eth1–eth7 | `.1` in each network above | the router between them (FRR) |

`198.51.100.0/24` is a documentation range (Request for Comments, RFC, 5737). The attacker's `pyite-lab.example` (`mail`,
`198.51.100.10`) uses the `.example` name reserved for examples (RFC 2606).

## Concepts for this lab

### Who checks what

mta1 runs Postfix, the Mail Transfer Agent (MTA) that sends and receives mail, with rspamd as a
*milter* (mail filter): Postfix hands every message to rspamd before saying yes, and rspamd answers
with an action (`no action`, `add header`, `reject`).

mx2 is set up the same way. rspamd checks SPF, DKIM and DMARC itself and writes what it found into an
`Authentication-Results:` header (RFC 8601), which carol's mailbox shows:

```text
Authentication-Results: mx2.partner.lab;
	dkim=none;
	spf=none (mx2.partner.lab: domain of ceo@pyite.lab has no SPF policy when checking 198.51.100.10) smtp.mailfrom=ceo@pyite.lab;
	dmarc=none
```

`smtp.mailfrom` is the envelope sender, the `MAIL FROM` address: the identity SPF checks here
(RFC 7208 §2.4; it can also check the name the client gave in `HELO`, §2.3). rspamd also logs one line a message in `/var/log/rspamd/rspamd.log`, set up
in this lab to start `scan qid=` with the queue id, address, both senders, the action and the
*symbols*: rspamd's names for what it found, such as `R_SPF_FAIL{-all;}`.

### What the record says

An SPF record is a TXT record at the domain itself, read left to right; the first mechanism that
matches the sending address decides (RFC 7208 §4.6.2, §5). `ip4:192.168.3.10` matches that one
address. `-all` at the end matches everything else with the qualifier `-`: fail. `~all` would say
softfail instead, a hint rather than a verdict (§2.6.5). The receiver may do at most 10 DNS lookups
for one record (§4.6.4); `ip4:` costs none.

### Why it looks the way it does

Mail was built so that any host could speak for any domain. The first SPF standard calls that desirable
in some circumstances and a major obstacle to reducing spam ([RFC 4408
§1](https://www.rfc-editor.org/rfc/rfc4408.html#section-1)). SPF's approach is simple: the owner of a domain
already controls its DNS, so the owner lists the servers there. The effect is that no new service is
needed, and a receiver can start checking on its own.

Why a plain text record and not a type of its own? When SPF was developed in 2003, getting a new DNS
type assigned was much harder than it is now, and many servers and management tools couldn't handle one.
A special type was tried later and dropped, because senders and receivers were never both required to
use the same one ([RFC 7208 §3.1](https://www.rfc-editor.org/rfc/rfc7208.html#section-3.1)). The effect is
that the record shares its name with every other text record a domain publishes, so a receiver has to
pick it out by its opening words, v=spf1.

The limit of 10 lookups protects third parties more than the receiver. Without it, an attacker could
publish a record full of a victim's names, send mail to thousands of servers, and have all of them
question the victim's DNS at once. The authors conclude that the limits "need to be quite low" ([RFC
7208 §11.1](https://www.rfc-editor.org/rfc/rfc7208.html#section-11.1)).

<details class="deeper"><summary>Going deeper: where SPF came from</summary>

SPF had been in development since the summer of 2003 and was in use beyond its developers from December
of that year, more than two years before RFC 4408 described it ([RFC 4408
§1.1](https://www.rfc-editor.org/rfc/rfc4408.html#section-1.1)).

The current standard credits most of the writing to Meng Weng Wong, Mark Lentczner and Wayne Schlitt. It
names two parent designs, one by Hadmut Danisch and one by Gordon Fecyk, and traces the idea of checking
a sender through DNS further back, to messages by Paul Vixie, who built on a suggestion by Jim Miller,
and by David Green ([RFC 7208 §13](https://www.rfc-editor.org/rfc/rfc7208.html#section-13)).

</details>

## Part 1 — A forged boss, and a policy

**Predict.** Nothing in DNS mentions mail senders for pyite.lab yet. Will mx2 take a message from the
attacker's server that says `MAIL FROM:<ceo@pyite.lab>`?

```show
title: SMTP on mx2's link
text: Run Defense test - a forged mail from ceo@pyite.lab while this card is live, then alice writes to carol.
live:
  link: mx2:eth1
  filter: SMTP
```

Run **Defense test: a forged mail from ceo@pyite.lab** from **Tests**. mx2 answers `250 2.0.0 Ok: queued as …`.
Open **carol's mailbox** from the web links (or run **carol's mailbox**): the message is there,
`Dana Boss <ceo@pyite.lab>`, with `spf=none`. Its `Received:` line says it came from `198.51.100.10`,
but nothing told mx2 that pyite.lab's mail never comes from there.

**Task 1.** Publish pyite.lab's SPF policy on ns1. Only mta1, `192.168.3.10`, sends pyite.lab's mail:

```bash on:ns1
nsupdate -l <<'NS'
zone pyite.lab
update delete pyite.lab. TXT
update add pyite.lab. 30 TXT "v=spf1 ip4:192.168.3.10 -all"
send
NS
```

`nsupdate -l` changes the zone on the server itself, with the local key BIND makes for that
(`update-policy { grant local-ddns … }` in `/etc/bind/named.conf`). Check it from alice's computer:

```bash on:clients
dig +short TXT pyite.lab
```

```text
"v=spf1 ip4:192.168.3.10 -all"
```

Run **alice writes to carol**, then the defense test again, and compare the two results in carol's mailbox:

```text
spf=pass (mx2.partner.lab: domain of alice@pyite.lab designates 192.168.3.10 as permitted sender) smtp.mailfrom=alice@pyite.lab
spf=fail (mx2.partner.lab: domain of ceo@pyite.lab does not designate 198.51.100.10 as permitted sender) smtp.mailfrom=ceo@pyite.lab
```

The forged message still arrived, with `spf=fail`. SPF gives the receiver a verdict; what it does
with that verdict is the receiver's own decision (RFC 7208 §8.4).

The RFC leaves it to local policy and doesn't give a reason there. What the sender can't know is what happens to its
mail later: mail that a forwarder passes on can fail SPF through no fault of the sender
([RFC 7208 Appendix D](https://www.rfc-editor.org/rfc/rfc7208.html#appendix-D)). The effect is that only the receiver can weigh both. A softfail is weaker still: the
domain doubts the host but won't commit itself, and a receiver should not reject on that result alone
([RFC 7208 §8.5](https://www.rfc-editor.org/rfc/rfc7208.html#section-8.5)).

```show
title: "What happened: the forged boss, before and after pyite.lab's SPF record"
text: Step through the defense test, alice's mail and the defense test again, as carol's mailbox recorded them.
tables:
  "carol's mailbox":
    columns: [message, sent from, SPF]
    rows: []
simulate:
  - caption: Before Task 1. The attacker's server, 198.51.100.10, hands mx2 a message with MAIL FROM ceo@pyite.lab.
    send: [{path: [attacker, mx2], label: "MAIL FROM ceo@pyite.lab", color: "#c92a2a"}]
  - caption: rspamd on mx2 asks the resolver for pyite.lab's TXT records. pyite.lab has no SPF policy, so the result is spf=none, and mx2 queues the message for carol.
    send: [{path: [mx2, attacker, r1, resolver], label: "TXT pyite.lab?", pdu: {proto: DNS query, Name: pyite.lab, Type: TXT}}]
    tables: {"carol's mailbox": {set: [[forged boss, 198.51.100.10, none]]}}
  - caption: Task 1 adds pyite.lab's SPF record on ns1. It names one sender, 192.168.3.10, which is mta1.
    ports: {ns1:eth1: {text: "SPF: mta1 only", tone: ok}}
  - caption: alice's computer hands her mail to mta1, and mta1 delivers it to mx2 from 192.168.3.10.
    send:
      - {path: [clients, r1, mta1], label: "alice's mail"}
      - {path: [mta1, r1, attacker, mx2], label: "MAIL FROM alice@pyite.lab", at: 1.6}
  - caption: rspamd looks up pyite.lab's record again. It designates 192.168.3.10 as a permitted sender, so spf=pass.
    send: [{path: [mx2, attacker, r1, resolver], label: "TXT pyite.lab?", pdu: {proto: DNS query, Name: pyite.lab, Type: TXT}}]
    tables: {"carol's mailbox": {set: [[alice, 192.168.3.10, pass]]}}
  - caption: The defense test again, from 198.51.100.10. The record doesn't designate that address, so spf=fail, and the message still lands in carol's mailbox. SPF gave mx2 a verdict; acting on it is mx2's decision.
    send: [{path: [attacker, mx2], label: "MAIL FROM ceo@pyite.lab", color: "#c92a2a"}]
    tables: {"carol's mailbox": {set: [[forged boss again, 198.51.100.10, fail]]}}
```

```quiz
question: "pyite.lab's record is v=spf1 ip4:192.168.3.10 -all. Which result does a message with MAIL FROM alice@pyite.lab get when it arrives from 192.168.7.10?"
choices:
  - text: "fail: no mechanism matches 192.168.7.10, so -all decides"
    correct: true
    why: "-all matches every address the earlier mechanisms didn't. Keep 192.168.7.10 in mind: it is fwd1."
  - text: "none: the address has no SPF record"
    why: "SPF looks up the envelope domain, pyite.lab, not the address."
  - text: "pass: alice is a real user"
    why: "SPF knows nothing about users, only which addresses may send for the domain."
```

## Part 2 — mx2 acts on the verdict

**Why.** carol can't read `Authentication-Results`; she reads the From line. A verdict helps only if
the server acts on it.

**How.** rspamd's `force_actions` module turns an expression of symbols into an action. The rule
below says: when `R_SPF_FAIL` is present, reject, with this text. Postfix then answers the client
`554 5.7.1` at the end of the message (the milter replies after `DATA`), so the sending server
keeps the message and tells its own user.

```show
title: mx2 refuses an SPF failure at the end of DATA
text: Simulated. The same forged message, after Task 2.
simulate:
  - caption: The attacker gives MAIL FROM ceo@pyite.lab and carol as the recipient. mx2 still says 250 to both; the checks run on the whole message.
    send: [{path: [attacker, mx2], label: "MAIL FROM ceo@pyite.lab", pdu: {proto: SMTP command, Command: "MAIL FROM", Address: "<ceo@pyite.lab>"}}]
  - caption: rspamd asks the resolver for pyite.lab's TXT record. 198.51.100.10 isn't in it, so R_SPF_FAIL, and the force_actions rule says reject.
    send: [{path: [mx2, attacker, r1, resolver], label: "TXT pyite.lab?", pdu: {proto: DNS query, Name: pyite.lab, Type: TXT}}]
  - caption: Postfix answers the end of DATA with 554 and the rule's text. Nothing reaches carol's mailbox.
    send: [{path: [mx2, attacker], label: "refused: 554 5.7.1 SPF fail", color: "#c92a2a", pdu: {proto: SMTP reply, Code: "554 5.7.1", Text: "SPF fail - this server may not send…"}}]
```

```show
title: The refusal, line by line
text: The SMTP dialog curl -v printed for the spoof after Task 2, and mx2's verdict between DATA and the answer.
simplifies: mx2's EHLO answer is cut to two of its eleven lines; the message text and the DNS lookup behind the verdict are left out.
scene:
  type: ladder
  from: "dnsmail-email-spf, fresh run (both tasks solved), curl -v on attacker, rspamd 3.8.4 log"
  parties: [{attacker: "attacker"}, {mx2: "mx2.partner.lab"}]
simulate:
  - caption: The attacker's server, 198.51.100.10, connects to port 25. mx2 greets it and lists its extensions.
    send:
      - {from: mx2, to: attacker, label: "220 mx2.partner.lab ESMTP"}
      - {from: attacker, to: mx2, label: "hello: EHLO attacker", at: 0.6}
      - {from: mx2, to: attacker, label: "its features: 250-STARTTLS … CHUNKING", at: 1.2}
  - caption: The envelope (MAIL FROM and RCPT TO) names ceo@pyite.lab as sender and carol as recipient. mx2 says 250 to both; nothing is checked yet.
    send:
      - {from: attacker, to: mx2, label: "sender: MAIL FROM:<ceo@pyite.lab>", pdu: {proto: SMTP command, Command: "MAIL FROM", Address: "<ceo@pyite.lab>"}}
      - {from: mx2, to: attacker, label: "accepted: 250 2.1.0 Ok", at: 0.6}
      - {from: attacker, to: mx2, label: "for: RCPT TO:<carol@partner.lab>", at: 1.2}
      - {from: mx2, to: attacker, label: "accepted: 250 2.1.5 Ok", at: 1.8}
  - caption: DATA, and the message with its From line. mx2 takes the whole message before it answers.
    send:
      - {from: attacker, to: mx2, label: "the letter comes next: DATA"}
      - {from: mx2, to: attacker, label: "go ahead: 354 End data with …", at: 0.6}
      - {from: attacker, to: mx2, label: "From: Dana Boss <ceo@pyite.lab> …", color: "#e8590c", at: 1.2}
  - caption: Now rspamd checks it. 198.51.100.10 isn't in pyite.lab's record, so R_SPF_FAIL, and the force_actions rule turns that into reject.
    mark: {mx2: {text: "SPF failed: reject", tone: bad}}
  - caption: Postfix answers the end of DATA with 554 and the rule's text. Nothing reaches carol; the sending server keeps the message.
    send:
      - {from: mx2, to: attacker, label: "refused: 554 5.7.1 SPF fail", color: "#c92a2a", pdu: {proto: SMTP reply, Code: "554 5.7.1", Text: "SPF fail: this server may not send mail…"}}
```

**Task 2.** On mx2, reject SPF failures:

```bash on:mx2
cat > /etc/rspamd/local.d/force_actions.conf <<'CONF'
rules {
  SPF_FAIL_REJECT {
    action = "reject";
    expression = "R_SPF_FAIL";
    message = "SPF fail: this server may not send mail for the sender's domain";
  }
}
CONF
kill -HUP $(pgrep -f 'rspamd: main')
```

`local.d/` files add to rspamd's shipped settings without editing them; `kill -HUP` makes the main
process reload them. RFC 7208 §8.4 suggests code 550 for an SPF rejection; a reject at the end of
`DATA` through Postfix's milter comes out as 554, which means the same to the sender: a permanent
failure. Run the defense test again:

```text
< 554 5.7.1 SPF fail: this server may not send mail for the sender's domain
```

and read mx2's verdict (**mx2: rspamd's last verdicts**):

```text
scan qid=1705A4C08A5 ip=198.51.100.10 envelope_from=ceo@pyite.lab header_from=ceo@pyite.lab action=reject symbols=[…,R_SPF_FAIL{-all;},…,FORCE_ACTION_SPF_FAIL_REJECT{reject;},…]
```

### What happened

In our run the spoof was delivered with `spf=none`, then with `spf=fail`, and refused only after
Task 2. `R_SPF_FAIL{-all;}` names the mechanism that matched. alice's mail kept passing, since it
comes from the one address in the record.

Refusing early has a hidden cost once a domain uses DMARC. If a server refuses the message on SPF before
it reads the content, a valid DKIM signature is never looked at, and the refusal never appears in the
domain's DMARC reports ([RFC 9989 §7.1](https://www.rfc-editor.org/rfc/rfc9989.html#section-7.1)). mx2
decides at the end of the message, so it could still look. The rule you just wrote tells it not to, and
the DMARC lab later in this series puts that right.

```quiz
question: "pyite.lab used ~all instead of -all. What would carol's server see for the spoof?"
choices:
  - text: "spf=softfail, and the rule on R_SPF_FAIL would not fire"
    correct: true
    why: "~all gives softfail (rspamd's R_SPF_SOFTFAIL), a weaker statement many receivers only score."
  - text: "spf=fail, the same as before"
    why: "The qualifier decides the result: ~ is softfail, - is fail."
  - text: "spf=pass, because ~ means any"
    why: "~ is a qualifier, not a match-all; all still matches only what earlier mechanisms didn't."
```

## Security lens

- The attacker can still put `From: ceo@pyite.lab` on mail with **its own** envelope domain: SPF passes
  for `pyite-lab.example` and never looks at the From line. `dnsmail-email-dkim` shows it.
- Rejecting on SPF alone throws away good mail that a forwarder resends with the original envelope.
  Watch mx2's log for refusals from forwarders: `grep milter-reject /var/log/postfix.log`.
- A domain that never sends mail should still say so: `v=spf1 -all`, so nobody can use it in an envelope.
- SPF is only as narrow as its record. `include:` for a big mailing service authorizes every other
  customer of that service too.

## Summary

- You published an SPF record that names pyite.lab's one sending server and says that all others
  fail.
- SPF compares the connecting address with the record of the envelope sender's domain. The first
  mechanism that matches decides.
- A verdict changes nothing by itself. The forged message still arrived marked as a failure, until
  you told mx2 to refuse SPF failures.
- Whether to refuse is the receiver's decision, because only the receiver can weigh what else it
  knows about a message.
- A softfail is a hint, and a receiver should not reject on it alone.
- A receiver makes at most 10 DNS lookups for one record. The limit keeps forgers from turning
  receivers against a victim's DNS.
- SPF never looks at the From header, and rejecting on SPF alone also loses good mail that a
  forwarder resends.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Envelope sender | The return address the sending server gives, whose domain SPF checks | Who checks what |
| SPF record | A TXT record that lists the servers allowed to send for a domain | What the record says |
| Mechanism | One term of the record, such as an address, that matches or doesn't | What the record says |
| Qualifier | The sign in front of a mechanism that sets its result, such as fail or softfail | What the record says |
| Milter | A mail filter that Postfix asks before it accepts a message | Who checks what |
| Symbol | rspamd's name for something it found in a message | Who checks what |
| Authentication-Results | The header in which a receiver records what it checked | Who checks what |

## Verify

```console
labctl check dnsmail-email-spf
```

## Further consideration

1. pyite.lab adds a ticket system, a newsletter service and a cloud office suite, each with its own
   `include:`. How do you find out whether the record crosses the 10-lookup limit, and what do you do
   if it does?
2. mx2 rejects SPF failures before carol sees them. What would you lose, and gain, by marking them as
   spam instead?

## Reference

- [RFC 7208](https://www.rfc-editor.org/rfc/rfc7208.html): SPF; §2.4 the MAIL FROM identity, §2.6 results, §4.6 evaluation and the 10-lookup limit, §5 mechanisms, §8.4 fail handling (Concepts, Parts 1–2)
- [RFC 8601](https://www.rfc-editor.org/rfc/rfc8601.html): the Authentication-Results header (Concepts)
- [rspamd: force_actions module](https://docs.rspamd.com/modules/force_actions): rules, expression and message (Part 2)
- [rspamd: SPF module](https://docs.rspamd.com/modules/spf): the R_SPF_ symbols (Parts 1–2)
- [Postfix: MILTER_README](https://www.postfix.org/MILTER_README.html): how Postfix asks a milter, and when it replies (Concepts, Part 2)
- [BIND 9: nsupdate](https://bind9.readthedocs.io/en/v9.18.49/manpages.html#nsupdate-dynamic-dns-update-utility): `-l` local updates (Part 1)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html) and [RFC 2606](https://www.rfc-editor.org/rfc/rfc2606.html): documentation addresses and the `.example` name (Scenario)
- M. Wong and W. Schlitt, [RFC 4408](https://www.rfc-editor.org/rfc/rfc4408.html), April 2006: §1 the problem, §1.1 SPF's development from 2003 (Introduction, Concepts)
- S. Kitterman, [RFC 7208](https://www.rfc-editor.org/rfc/rfc7208.html), April 2014: §3.1 why a TXT record, §8.5 softfail, §11.1 why the limits are low, §13 contributors and parent designs, Appendix D forwarding and mediators (Concepts, Part 1)
- [RFC 9989 §7.1](https://www.rfc-editor.org/rfc/rfc9989.html#section-7.1): early SPF rejection and DMARC (Part 2)
- [Google: Email sender guidelines](https://support.google.com/a/answer/81126): SPF or DKIM for every sender, from February 2024 (Introduction)
