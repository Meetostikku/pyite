# DMARC: align the From and set a policy

## Introduction

**What this lab does.** The Sender Policy Framework (SPF) and DomainKeys Identified Mail (DKIM) each
check a domain, but neither checks the one the reader sees, in the From line. `dnsmail-email-dkim`
ended there, and `dnsmail-reading-email-auth` explained the third check, Domain-based Message
Authentication, Reporting, and Conformance (DMARC): it passes only when SPF or DKIM passes for the From
domain, lets that domain publish what a receiver should do when the check fails, and asks receivers to
report what they saw. This lab publishes a DMARC policy for `pyite.lab`, reads the reports, and then
enforces it.

**Where it came from.** DMARC's model is older than its first specification. In 2007 PayPal worked out a private arrangement
with Yahoo! Mail, and later Gmail: the sender said what to do with mail that failed, and the
receivers told it what they saw ([DMARC.org overview](https://dmarc.org/overview/)). It worked well
between large companies. Concepts below explains why that couldn't stay a private arrangement.
The first specification, Request for Comments (RFC) 7489 (March 2015), was Informational; RFC 9989 (May
2026) replaced it on the Standards Track ([RFC 9989](https://www.rfc-editor.org/rfc/rfc9989.html)).
Since February 2024, Google and Yahoo require bulk senders to publish a DMARC record of at least
`p=none` ([Google's sender guidelines](https://support.google.com/a/answer/81126); [Yahoo's sender best
practices](https://senders.yahooinc.com/best-practices/)).

**Where this lab fits.** This is the third lab of the `email` series, after `dnsmail-email-spf` and
`dnsmail-email-dkim`. `dnsmail-email-transport`, the last, moves from who may send to how the message
travels.

## Before you start

- `dnsmail-email-dkim`: mta1 signs pyite.lab's mail with DomainKeys Identified Mail (DKIM), selector `s2026`.
- `dnsmail-email-spf`: pyite.lab's Sender Policy Framework (SPF) record, and mx2's rule that rejects SPF failures.
- `dnsmail-reading-email-auth`: alignment, policies and reports, and what RFC 9989 changed.

## Scenario

pyite.lab's mail now passes SPF and DKIM at partner.lab, and so does the attacker's look-alike: SPF
passes for `pyite-lab.example`. Meanwhile alice's mail to `team@lists.partner.lab` bounces, because mx2
rejects every SPF failure and a forward always fails SPF. You publish a Domain-based Message
Authentication, Reporting, and Conformance (DMARC) policy for pyite.lab, read what partner.lab reports
back, then turn the policy to reject and let mx2 decide on DMARC instead of SPF alone.

| Node | Address | Role in this lab |
|---|---|---|
| `ns1` | `192.168.1.10` | publishes `_dmarc.pyite.lab` |
| `mx2` | `192.168.6.10` | evaluates DMARC (rspamd's `dmarc` module) and sends reports (`pyite-dmarc-report`) |
| `mx1` | `192.168.4.10` | receives the reports in the `dmarc-reports@pyite.lab` mailbox, and alice's bounces |
| `fwd1` | `192.168.7.10` | `team@` forwards unchanged; `news@` adds a footer |
| `attacker` | `198.51.100.10` | sends `From: ceo@pyite.lab` with `MAIL FROM` in `pyite-lab.example` |

## Concepts for this lab

### Alignment

DMARC passes when SPF or DKIM passes **for a domain aligned with the From domain** (RFC 9989 §4.4).
*Relaxed* alignment, the default, needs the same Organizational Domain: `mail.pyite.lab` aligns with
`pyite.lab`. *Strict* needs the same name (§3.2.10). The look-alike spoof's SPF pass is for
`pyite-lab.example`, not aligned, and it has no pyite.lab signature: DMARC fails. alice's forwarded
mail fails SPF but keeps an aligned DKIM pass: DMARC passes.

Why tie everything to the From line, which is the easiest field to forge? Because it is the one people
use to decide who wrote, and the only identifier inside the message that must always be there ([RFC 9989
§4.2](https://www.rfc-editor.org/rfc/rfc9989.html#section-4.2)). A check on anything else would protect a
name the reader never sees.

For the same reason the designers turned down the Sender field, which was
meant for mail sent on behalf of someone else: mail programs don't treat it consistently, and an
attacker could simply put an acceptable name in it ([RFC 9989
§A.3](https://www.rfc-editor.org/rfc/rfc9989.html#appendix-A.3)).

The choice costs something, and it is the list copy in Part 3 that pays. A mailing list changes the
message and sends it on, honestly, under the author's name. Measured against the From line, that looks
the same as a forgery.

### The record and the receiver

The policy is a text (TXT) record at `_dmarc.<From domain>` (RFC 9989 §4.7): `v=DMARC1`, `p=` (`none`,
`quarantine` or `reject`), and `rua=`, the address for aggregate reports. RFC 9989 (May 2026) replaces
RFC 7489; it drops the `pct` tag for `t=y`, a test mode (Appendix A.6, C.5.2). rspamd 3.8.4, the
receiver here, implements RFC 7489 and still reads `pct`.

Why drop a tag that sounds so useful? Receivers applied percentages inaccurately and each in its own
way, except at 0 and 100. Zero did turn out to be useful, because some intermediaries took it as a
signal to handle the mail differently. The new tag keeps those two values under a clearer name ([RFC
9989 Appendix A.6](https://www.rfc-editor.org/rfc/rfc9989.html#appendix-A.6)).

rspamd evaluates DMARC by default but only *acts* on it if told to: its `actions` setting maps
`quarantine` and `reject` to rspamd actions (rspamd DMARC module, forcing actions). RFC 9989 §7.4 says a
receiver MUST NOT reject solely because of `p=reject`; many large receivers combine it with other
signals. This lab's mx2 has no other signals, so you map `reject` to reject and say so in the
Security lens.

The rule protects bystanders. When a list passes on a message from a p=reject domain and a receiver
refuses it, the list's software sees an address that no longer works and may unsubscribe the reader, who
did nothing wrong. The RFC adds, with some resignation, that few receivers follow the advice. Lists have
adapted instead by putting an address of their own in the From line ([RFC 9989
§7.4](https://www.rfc-editor.org/rfc/rfc9989.html#section-7.4)).

### Reports, and our script

A receiver sends each domain that asks a daily aggregate report, an XML (Extensible Markup Language)
document defined in RFC 9990. rspamd keeps the data for its own reports in Redis, a key-value database
this lab doesn't run, and its report sender refused the lab's `.lab` addresses in our trial.

So mx2
has `pyite-dmarc-report`, a script of ours (not part of rspamd): it reads rspamd's `scan` log lines
since its last run, groups them by sending address and result, writes the RFC 9990 XML and mails it.
Run on demand, plain XML instead of the usual gzip attachment.

The reports are half of the reason DMARC exists. It grew out of private arrangements between large companies: the sender said what to do with mail
that failed, and the receivers told it what they saw. That couldn't be arranged one pair at a time
for the whole Internet, so DMARC put both halves
in a Domain Name System (DNS) record that anyone can publish ([RFC 7489
§1](https://www.rfc-editor.org/rfc/rfc7489.html#section-1)).

A domain that skips the reports therefore keeps only the dangerous half. Without them it has little
means of knowing which of its own mail would fail.

## Part 1 — Monitor first

**Task 1.** Publish a monitoring policy on ns1:

```bash on:ns1
nsupdate -l <<'NS'
zone pyite.lab
update delete _dmarc.pyite.lab. TXT
update add _dmarc.pyite.lab. 30 TXT "v=DMARC1; p=none; rua=mailto:dmarc-reports@pyite.lab"
send
NS
```

**Predict.** With `p=none`, what happens to the look-alike spoof?

Run **Defense test: a forged From with a look-alike envelope**, then **alice writes to carol**, and compare mx2's
verdicts (**mx2: rspamd's last verdicts**):

```text
… envelope_from=ceo@pyite-lab.example header_from=ceo@pyite.lab action=no action symbols=[…,R_SPF_ALLOW{+ip4:198.51.100.10:c;},DMARC_POLICY_SOFTFAIL{pyite.lab : SPF not aligned (relaxed), No valid DKIM;none;},…]
```

carol's copy of alice's mail now ends `dmarc=pass (policy=none) header.from=pyite.lab`. The spoof is
still delivered: `p=none` asks only for reports. `DMARC_POLICY_SOFTFAIL` is rspamd's name for "failed,
under `p=none`".

```show
title: SMTP on mx2's link
text: Run Defense test - a forged From with a look-alike envelope while this card is live.
live:
  link: mx2:eth1
  filter: SMTP
```

```show
title: "What happened: the look-alike spoof and alice's mail under p=none"
text: Step through the defense test and alice writes to carol, as mx2 judged them after Task 1.
tables:
  "mx2: DMARC for From pyite.lab":
    columns: [message, SPF, DKIM, DMARC, delivered]
    rows: []
simulate:
  - caption: Task 1 published pyite.lab's policy on ns1 at _dmarc.pyite.lab, p=none, with an address for aggregate reports.
    ports: {ns1:eth1: {text: "DMARC p=none", tone: info}}
  - caption: The attacker's server, 198.51.100.10, sends mx2 the look-alike. Its envelope is in pyite-lab.example; its From line says ceo@pyite.lab.
    send: [{path: [attacker, mx2], label: "From: ceo@pyite.lab", color: "#c92a2a"}]
  - caption: rspamd asks the resolver for the policy at _dmarc.pyite.lab, the From line's domain.
    send: [{path: [mx2, attacker, r1, resolver], label: "TXT _dmarc.pyite.lab?", pdu: {proto: DNS query, Name: _dmarc.pyite.lab, Type: TXT}}]
  - caption: SPF passed, but for pyite-lab.example, which isn't aligned with pyite.lab, and there is no valid DKIM signature, so DMARC fails. Under p=none rspamd logs DMARC_POLICY_SOFTFAIL, takes no action, and carol gets the spoof.
    tables: {"mx2: DMARC for From pyite.lab": {set: [[spoof, pass (not aligned), no valid, fail, "yes"]]}}
    ports: {mx2:eth1: {text: "no action", tone: warn}}
  - caption: alice's mail goes from her computer to mta1, and mta1 delivers it to mx2.
    send:
      - {path: [clients, r1, mta1], label: "alice's mail"}
      - {path: [mta1, r1, attacker, mx2], label: "From: alice@pyite.lab", at: 1.6}
  - caption: "Its checks pass for pyite.lab itself, and carol's copy ends dmarc=pass (policy=none)."
    tables: {"mx2: DMARC for From pyite.lab": {set: [[alice, pass, pass, pass, "yes"]]}}
    ports: {mx2:eth1: null}
```

```quiz
question: "Why does a domain start at p=none instead of going straight to reject?"
choices:
  - text: "To find, from the reports, its own senders that fail before their mail is thrown away"
    correct: true
    why: "A forgotten newsletter or ticket system shows up in the reports as failing rows from its address."
  - text: "Receivers ignore reject until a domain has had p=none for 30 days"
    why: "No such rule exists; receivers read the policy that is published."
  - text: "p=none makes SPF and DKIM checks optional"
    why: "Receivers check them either way; p=none only asks them not to act on failures."
```

## Part 2 — Read the aggregate report

**Task 2.** Have mx2 send its reports now (a real receiver sends once a day):

```bash on:mx2
pyite-dmarc-report
```

On mx1, list the reports with **mx1: the dmarc-reports mailbox**:

```text
dmarc-reports: 1 message(s), newest first
  1  Fri, 18 Dec 2026 13:22:08  dmarc-noreply@partner.lab  Report Domain: pyite.lab Submitter: mx2.partner.lab Report-ID: <96ba0f70ecb1457a@mx2.partner.lab>
```

The subject follows RFC 9990's format. `mailbox dmarc-reports 1` on mx1 shows the XML. Two of its
records:

```text
<record>
  <row><source_ip>198.51.100.10</source_ip><count>1</count>
    <policy_evaluated><disposition>none</disposition><dkim>fail</dkim><spf>fail</spf></policy_evaluated></row>
  <identifiers><envelope_from>pyite-lab.example</envelope_from><header_from>pyite.lab</header_from></identifiers>
  <auth_results><spf><domain>pyite-lab.example</domain><result>pass</result></spf></auth_results>
</record>
<record>
  <row><source_ip>192.168.3.10</source_ip><count>1</count>
    <policy_evaluated><disposition>none</disposition><dkim>pass</dkim><spf>pass</spf></policy_evaluated></row>
  <identifiers><envelope_from>pyite.lab</envelope_from><header_from>pyite.lab</header_from></identifiers>
  <auth_results><dkim><domain>pyite.lab</domain><selector>s2026</selector><result>pass</result></dkim>
    <spf><domain>pyite.lab</domain><result>pass</result></spf></auth_results>
</record>
```

`policy_evaluated` holds the **aligned** results; `auth_results` the raw ones. The first row is the
lesson: SPF passed (`auth_results`) and still counts as failed for DMARC (`policy_evaluated`), because
`pyite-lab.example` isn't pyite.lab.

```show
title: A report goes back to the domain that asked
text: mx2 mailed pyite.lab its aggregate report; these are two of its records, as rows.
simplifies: Two of the report's records, and six of each record's fields; header_from is pyite.lab in both, and count is 1.
scene:
  type: table
  from: "dnsmail-email-dmarc README run, pyite-dmarc-report on mx2 (rspamd 3.8.4)"
tables:
  "report from mx2.partner.lab about pyite.lab":
    columns: ["sent from (source_ip)", "envelope sender", "SPF, any domain", "SPF aligned (evaluated)", "DKIM aligned (evaluated)", "done (disposition)"]
    rows: []
simulate:
  - caption: alice's mail came from mta1, 192.168.3.10. SPF passed for pyite.lab, DKIM passed for d=pyite.lab, and both are aligned with the From.
    tables: {"report from mx2.partner.lab about pyite.lab": {set: [["192.168.3.10", pyite.lab, pass, pass, pass, none]]}}
    mark: {"report from mx2.partner.lab about pyite.lab": {"192.168.3.10": ok}}
  - caption: The look-alike spoof came from 198.51.100.10, with the envelope pyite-lab.example. Its raw SPF result (auth spf in the report) is pass, for the attacker's own domain.
    tables: {"report from mx2.partner.lab about pyite.lab": {set: [["198.51.100.10", pyite-lab.example, pass, fail, fail, none]]}}
    mark: {"report from mx2.partner.lab about pyite.lab": {"198.51.100.10": {"SPF, any domain": ok}}}
  - caption: For DMARC that pass counts as fail, because pyite-lab.example isn't pyite.lab. The evaluated columns are the aligned results.
    mark: {"report from mx2.partner.lab about pyite.lab": {"198.51.100.10": {"SPF aligned (evaluated)": bad, "DKIM aligned (evaluated)": bad}}}
  - caption: Both rows say disposition none, because pyite.lab's policy is still p=none. The report is how pyite.lab learns about the spoof before it enforces.
    mark: {"report from mx2.partner.lab about pyite.lab": {"198.51.100.10": {"done (disposition)": warn}, "192.168.3.10": {"done (disposition)": info}}}
```

```quiz
question: "A row says auth_results spf pass, policy_evaluated spf fail. What does that mean?"
choices:
  - text: "SPF passed for the envelope domain, which isn't aligned with the From domain"
    correct: true
    why: "policy_evaluated is the DMARC view: a pass counts only when aligned."
  - text: "The receiver's two SPF checks disagreed"
    why: "There is one SPF check; the two fields show it raw and after alignment."
  - text: "The report is broken"
    why: "This combination is exactly what reports are for: it shows mail using your From with someone else's envelope."
```

## Part 3 — Enforce

**Task 3.** On mx2, act on DMARC and drop the SPF-only rule; on ns1, publish `p=reject`:

```bash on:mx2
rm -f /etc/rspamd/local.d/force_actions.conf
cat > /etc/rspamd/local.d/dmarc.conf <<'CONF'
actions {
  quarantine = "add header";
  reject = "reject";
}
CONF
kill -HUP $(pgrep -f 'rspamd: main')
```

```bash on:ns1
nsupdate -l <<'NS'
zone pyite.lab
update delete _dmarc.pyite.lab. TXT
update add _dmarc.pyite.lab. 30 TXT "v=DMARC1; p=reject; rua=mailto:dmarc-reports@pyite.lab"
send
NS
```

`add header` puts a spam header on quarantined mail, which a mail program can file in a junk folder.
Wait 30 s for the old record's time to live (TTL) to run out, then run both defense tests, **alice writes to
team@lists.partner.lab**, and **alice writes to the news list**:

```text
… envelope_from=ceo@pyite-lab.example … action=reject symbols=[…,DMARC_POLICY_REJECT{pyite.lab : SPF not aligned (relaxed), No valid DKIM;reject;},…]
… ip=192.168.7.10 envelope_from=alice@pyite.lab … action=no action symbols=[…,DMARC_POLICY_ALLOW_WITH_FAILURES{},R_DKIM_ALLOW{pyite.lab:s=s2026;},…,DMARC_POLICY_ALLOW{pyite.lab;reject;},FORWARDED{team@lists.partner.lab;},…]
… ip=192.168.7.10 envelope_from=news-bounces@lists.partner.lab … action=reject symbols=[DMARC_POLICY_REJECT{pyite.lab : SPF not aligned (relaxed);reject;},…,R_DKIM_REJECT{pyite.lab:s=s2026;},…]
```

carol's copy of the forward says `dkim=pass … spf=fail … dmarc=pass (policy=reject)`. The spoofs get
`554 5.7.1 Spam message rejected`, the list copy is refused with `Action set by DMARC`: rspamd 3.8.4
words the same DMARC rejection differently depending on how it reached it, so read the log, not the text.

```show
title: One policy, three messages
text: Simulated. mx2 after Task 3.
simulate:
  - caption: The look-alike spoof - SPF passes for pyite-lab.example, no pyite.lab signature. Nothing aligned, p=reject.
    send: [{path: [attacker, mx2], label: "From ceo@pyite.lab", color: "#c92a2a", drop: "DMARC reject"}]
  - caption: alice's mail forwarded by team@ - SPF fails (fwd1 isn't in pyite.lab's record), DKIM passes for pyite.lab, which is aligned, so it is delivered.
    send: [{path: [fwd1, r1, attacker, mx2], label: "forward, dkim=pass", color: "#2b8a3e"}]
  - caption: alice's post via news@ - the footer broke DKIM, SPF passes for lists.partner.lab only. Nothing aligned, rejected.
    send: [{path: [fwd1, r1, attacker, mx2], label: "list copy", color: "#e8590c", drop: "DMARC reject"}]
```


```show
title: One policy, three messages, as mx2's verdicts
text: The three verdicts rspamd logged on mx2 after Task 3, one row each.
simplifies: Three log lines cut to their results; the second spoof, with the envelope ceo@pyite.lab, is left out.
scene:
  type: table
  from: "dnsmail-email-dmarc README run, rspamd 3.8.4 log on mx2"
tables:
  "mx2 after Task 3 (p=reject)":
    columns: [message, envelope sender, SPF, "DKIM, pyite.lab", "matches From (aligned)", action]
    rows:
      - [look-alike spoof, ceo@pyite-lab.example, "pass (other domain)", none, "no", reject]
      - [forward via team@, alice@pyite.lab, fail, pass, "yes, DKIM", no action]
      - [list post via news@, news-bounces@lists.partner.lab, "pass (other domain)", "fail (body)", "no", reject]
simulate:
  - caption: "The spoof: SPF passed only for pyite-lab.example and there is no pyite.lab signature. rspamd logs DMARC_POLICY_REJECT: SPF not aligned (relaxed), No valid DKIM."
    mark: {"mx2 after Task 3 (p=reject)": {look-alike spoof: {"matches From (aligned)": bad, action: bad}}}
  - caption: The forward kept alice's envelope, so SPF fails at fwd1's address. The signature is intact and d=pyite.lab is aligned, so DMARC passes and carol gets it.
    mark: {"mx2 after Task 3 (p=reject)": {forward via team@: {SPF: warn, "DKIM, pyite.lab": ok, "matches From (aligned)": ok, action: ok}}}
  - caption: The list's footer broke the signature (R_DKIM_REJECT), and SPF passed for lists.partner.lab only. Nothing aligned, so it is refused.
    mark: {"mx2 after Task 3 (p=reject)": {list post via news@: {"DKIM, pyite.lab": bad, "matches From (aligned)": bad, action: bad}}}
```

### What happened

In our run both spoofs and the list copy were refused, and the forward that `dnsmail-email-dkim`
bounced now reached carol. DMARC rejected less good mail than the SPF rule did, and more forged mail.

```quiz
question: "How could partner.lab's list get alice's posts through pyite.lab's p=reject?"
choices:
  - text: "Rewrite the From to the list's own address, or stop changing the body"
    correct: true
    why: "Lists commonly put their own address in From (keeping alice in Reply-To), or drop footers and subject tags so DKIM survives."
  - text: "Add pyite.lab's SPF include to the list's record"
    why: "SPF is checked for the envelope domain, lists.partner.lab, and still wouldn't align with pyite.lab."
  - text: "Nothing: lists can't work with p=reject"
    why: "They can, but only by changing what they do; ARC (RFC 8617) is a further, experimental option."
```

## Security lens

- `p=reject` stops exact-domain spoofing only. A look-alike From domain (`pyite-lab.example`,
  `pyite.1ab`) passes its own DMARC; users and filters must still spot it.
- Rejecting on `p=reject` alone throws away list mail that the RFC says to treat as quarantined
  (RFC 9989 §7.4). Watch the reports for failing rows from addresses you know: `mailbox dmarc-reports`
  on mx1, then the records with `disposition` `reject`.
- Reports tell an attacker nothing new, but they tell you who sends in your name. Read them before each
  policy step.
- Our report script is a lab tool: real receivers report once a day per domain, gzipped. Report
  addresses outside your own domain need the external domain's consent record (RFC 9990 §4).

## Summary

- You published a policy of none, read what a receiver reported, and then moved to reject and let
  mx2 decide on DMARC in place of SPF alone.
- DMARC passes when SPF or DKIM passes for a domain aligned with the From domain. One aligned pass
  is enough.
- The look-alike spoof passed SPF and still failed DMARC, because the domain that passed wasn't
  aligned with pyite.lab.
- A report shows each result twice, raw and after alignment. A raw pass beside an evaluated fail
  means someone used your From with another envelope domain.
- A policy of none only asks for reports. Its use is to find your own senders that fail before their
  mail is refused.
- The forwarded message failed SPF and passed on DKIM. The list copy failed both, because its footer
  broke the signature.
- The RFC tells receivers not to reject on the policy alone. This lab does so because mx2 has no
  other signals.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Alignment | The domain that passed SPF or DKIM matches the From domain | Alignment |
| Relaxed and strict | Relaxed needs the same Organizational Domain, strict needs the same name | Alignment |
| Policy | What a domain asks receivers to do with failures: none, quarantine or reject | The record and the receiver |
| Test mode | The tag that replaces the old percentage tag in the current standard | The record and the receiver |
| Aggregate report | A summary of a domain's mail, by sending address, that a receiver sends back | Reports, and our script |
| Evaluated result | The report's result after alignment, the one DMARC uses | Part 2 — Read the aggregate report |
| Disposition | What the receiver did with the messages in a report row | Part 2 — Read the aggregate report |

## Verify

```console
labctl check dnsmail-email-dmarc
```

## Further consideration

1. pyite.lab has subdomains that never send mail. Which tags (`sp=`, `np=`) would you set, and why do
   spoofers like names that don't exist?
2. RFC 9989 replaced `pct` with `t=y`. rspamd 3.8.4 still reads `pct`. How would you move a large
   domain from `none` to `reject` with receivers on both versions?

## Reference

- [RFC 9989](https://www.rfc-editor.org/rfc/rfc9989.html): DMARC (May 2026); §3.2.10 alignment, §4.4 the DMARC pass, §4.7 tags, §7.4 why not to reject on the policy alone, Appendix A.6 and C.5.2 the removed pct (Concepts, Part 3)
- [RFC 9990](https://www.rfc-editor.org/rfc/rfc9990.html): aggregate reports, the XML format, §3.1 the XML format, the subject line and gzip, §4 verifying external report addresses (Part 2, Security lens)
- [RFC 8617](https://www.rfc-editor.org/rfc/rfc8617.html): ARC, Experimental (Part 3 quiz)
- [rspamd: DMARC module](https://docs.rspamd.com/modules/dmarc): forcing actions, pct sampling, reports stored in Redis (Concepts, Part 3)
- [rspamd: force_actions module](https://docs.rspamd.com/modules/force_actions): the SPF rule removed in Task 3 (Part 3)
- [RFC 8601](https://www.rfc-editor.org/rfc/rfc8601.html): Authentication-Results, `dmarc=` and `header.from` (Parts 1, 3)
- [RFC 9989](https://www.rfc-editor.org/rfc/rfc9989.html): §4.2 why the From field, §7.4 interoperability with lists and forwarders, Appendix A.3 why not the Sender field (Concepts)
- M. Kucherawy and E. Zwicky, [RFC 7489 §1](https://www.rfc-editor.org/rfc/rfc7489.html#section-1), March 2015: private arrangements that didn't scale, an Informational RFC (Introduction, Concepts)
- [DMARC.org: Overview](https://dmarc.org/overview/): the 2007 arrangement between PayPal, Yahoo! Mail and Gmail (Introduction)
- [Google: Email sender guidelines](https://support.google.com/a/answer/81126) and [Yahoo: Sender best practices](https://senders.yahooinc.com/best-practices/): DMARC of at least `p=none` for bulk senders, from February 2024 (Introduction)
- [RFC 9989](https://www.rfc-editor.org/rfc/rfc9989.html) (May 2026): Standards Track, obsoletes RFC 7489 (Introduction)
