# DNS and email security troubleshooting

## Introduction

**What this lab is about.** Security controls in the Domain Name System (DNS) and in mail are built to
say no. A validating resolver refuses an answer it can't prove, and a receiving mail server refuses a
message that fails the sender's published policy. That is what they are for, and it also means that a
mistake anywhere along the way looks, to the person affected, like a name that doesn't exist or a
message that bounces. This lab is practice in finding out which party and which record caused a
refusal, and fixing it without weakening the control.

**Where it came from.** `dnsmail-primer` told the story of these controls, and the two readings,
`dnsmail-reading-dnssec` and `dnsmail-reading-email-auth`, explained how each one decides. Nothing new
is added here: the lab uses the same servers and the same checks as the series before it.

**Where this lab fits.** This is the last lab of the DNS and email security module. It draws on the
`dnssec` series (`dnsmail-dnssec-sign` to `dnsmail-dnssec-rollover`) and the `email` series
(`dnsmail-email-spf` to `dnsmail-email-dmarc`); Before you start names the labs it builds on.

## Before you start

- `dnsmail-dnssec-chain` and `dnsmail-dnssec-rollover`: how a validator follows a chain of keys from a trust anchor down, and how to read each step of it.
- `dnsmail-dnssec-bogus`: what a validating resolver does with data that fails, and the Checking Disabled bit.
- `dnsmail-email-spf`, `dnsmail-email-dkim` and `dnsmail-email-dmarc`: the three checks a receiver runs on a message, and the Authentication-Results header it writes.
- Reading log files, and asking one particular name server a question.

## Scenario

pyite.lab finished its security work a week ago: its Domain Name System (DNS) zones are signed with DNSSEC (the DNS Security Extensions), and its mail carries SPF (Sender Policy Framework), DKIM (DomainKeys Identified Mail) and DMARC (Domain-based Message Authentication, Reporting, and Conformance). This week three tickets came in. The change log says only: "Monday: planned work on mail server `mta1`", "Tuesday: planned work on the shop's servers", "Wednesday: DMARC for pyite.lab moved to `p=reject`, as planned after six months of reports".

1. **Ticket 1, the web team:** "Since Tuesday, about half of our customers say the shop at www.shop.pyite.lab doesn't exist. The other half, and we ourselves, see it fine."
2. **Ticket 2, accounts:** "Since Wednesday our invoices to partner.lab come back. Their postmaster says our mail fails every check they run on it."
3. **Ticket 3, marketing:** "Since Wednesday this week's newsletter bounces at partner.lab. We changed nothing on the newsletter server."

| Node | Address | Role |
|---|---|---|
| `client` | 10.0.0.10 | alice's computer at pyite.lab; it also stands for a customer whose provider runs a validating resolver |
| `resolver` | 10.0.0.53 | a validating recursive resolver (Unbound); every node here asks it |
| `ns1` | 10.0.0.4 | the DNS team's authoritative server (BIND): pyite.lab (signed), partner.lab, and the domains of pyite.lab's mail vendors |
| `web` | 10.0.0.80 | the web team's server: the shop, and the shop's own zone shop.pyite.lab (BIND, signed), delegated from pyite.lab |
| `mta1` | 10.0.0.25 | pyite.lab's mail server (Postfix, with rspamd signing outgoing mail); also pyite.lab's inbound server, with alice's mailbox |
| `news` | 10.0.0.26 | the newsletter server (Postfix); it sends as news@news.pyite.lab |
| `mx2` | 10.0.0.30 | partner.lab's inbound mail server (Postfix, with rspamd checking every message) and carol's mailbox |
| `sw1` | none | one local area network (LAN), a bridge standing in for the Internet |

The resolver trusts pyite.lab's key (its *trust anchor*), as the series' resolver trusts the root's. The mail team's plan is `/root/plan/mail-senders.txt` on `mta1`: who may send as pyite.lab, and the rules for its records. You may change anything on pyite.lab's servers (`ns1`, `web`, `mta1`, `news`). `mx2` belongs to partner.lab: read it, but don't change it. You may not close a ticket by weakening a control:

- The resolver keeps validating every name: no permissive mode, no exceptions for a domain.
- pyite.lab's DMARC policy stays `p=reject`, for the domain and its subdomains.
- pyite.lab's Sender Policy Framework (SPF) record keeps ending in `-all`, and the plan's vendors stay in it the way the plan says.
- DKIM private keys stay readable by the signer only.

### What's real here, and what isn't

- **The DNS and the mail are real.** BIND signs the zones, Unbound validates, Postfix delivers and rspamd checks SPF, DKIM and DMARC, as in the series. The faults behind the tickets are real, and the lab's checks test the running servers from the outside: a lookup from `client`, a message that has to reach carol.
- **The Internet is one LAN.** Every organization's servers sit on `sw1`, and `ns1` answers for every domain but the shop's. The vendors' domains exist only in DNS: no mail is sent from their addresses here.
- **The timers are short.** The resolver keeps an answer at most 20 seconds and a failure 5 seconds, and the zones' records have a time to live (TTL) of 30 to 60 seconds, so a fix shows within a minute rather than hours.
- **The tickets and the change log are a story.** The people and the dates are invented.

## Concepts for this lab

This lab teaches no new protocol. It adds a way to work when a lookup or a message fails a security check: find which party, and which record, gives a different answer than the others expect.

### Ask each server in turn

A validating resolver is the last of several servers that each publish part of an answer. The data for www.shop.pyite.lab comes from the shop's own zone.

Whether that data can be trusted depends on records in every zone above it, up to the trust anchor: each parent publishes a DS (Delegation Signer) record, a digest of the key its child signs with, and each child publishes the DNSKEY (DNS Public Key) records and the RRSIG (Resource Record Signature) records made with them (Request for Comments (RFC) 4034 §2, §3, §5). A validator accepts an answer only if it can follow that chain without a gap (RFC 4035 §5).

So the method is to ask each server yourself, from the bottom up, without recursion (`dig +norec @server`): the child's authoritative server for the data and its keys, then the parent's server for what it says about the child, then the resolver. Look closely at the first level where the answers don't fit together.

The order matters because no single server holds the whole picture. Each one answers correctly from its
own data, and the resolver's verdict depends on all of them. Working upward from the data means that you
always know which level you have already cleared.

```show
title: "Ask each server in turn"
text: "Simulated. The questions to ask, from the server that holds the data up to the resolver the customer uses. The arrows mean 'ask here next'."
simplifies: "One child zone, one parent and one resolver; with more levels, the middle step repeats for each."
stage:
  nodes:
    child: {at: [40, 130], kind: server, label: "child's server"}
    parent: {at: [260, 130], kind: server, label: "parent's server"}
    res: {at: [480, 130], icon: "🔎", label: resolver}
    cust: {at: [680, 130], kind: host, label: customer}
  links:
    - child-parent
    - parent-res
    - res-cust
simulate:
  - caption: "The child's own server, without recursion: does it answer the name, and with which signatures (RRSIG) and keys (DNSKEY)?"
    send: [{from: child, to: parent, label: "data, keys", color: "#1c7ed6"}]
  - caption: "The parent's server: what does it publish about the child? Note the name servers, any DS records, and the signatures over them."
    send: [{from: parent, to: res, label: "DS", color: "#1c7ed6"}]
  - caption: "The resolver: what does it answer, with which status and flags? Then the same question with checking disabled (+cd), and the reason in its log."
    send: [{from: res, to: cust, label: "answer?", color: "#e8590c"}]
```

### Three answers a validating resolver gives

| What the resolver could prove | Status | Flags | With `+cd` |
|---|---|---|---|
| **secure**: a chain from the trust anchor to the data | `NOERROR` | `ad` (Authentic Data, RFC 4035 §3.2.3) | the same data, without `ad` |
| **insecure**: a parent proves the child is not signed (no DS) | `NOERROR` | no `ad` | the same data |
| **bogus**: the chain should exist but doesn't hold | `SERVFAIL`, no data | none | the data, unchecked (Checking Disabled, RFC 4035 §3.2.2) |

A customer whose resolver doesn't validate gets the data in all three cases. That is why a DNSSEC fault often looks like "it works for some people": the people behind validating resolvers see a failure, everyone else sees nothing wrong. Unbound writes the reason for each failure to its log when `val-log-level` is above 0 (unbound.conf(5)), and `delv` validates on the client itself and says which step fails (delv(1)).

You need those logs because a plain answer to the client doesn't say why. The DNSSEC documents define one signal for bogus
data, a server failure ([RFC 4033 §5](https://www.rfc-editor.org/rfc/rfc4033.html#section-5)), and the optional Extended DNS Errors extension that can add a reason
([RFC 8914 §4.7](https://www.rfc-editor.org/rfc/rfc8914.html#section-4.7)) works only if both sides support it. A crashed server gives the same status. Asking
again with checking disabled separates the two: if the data comes back, the server is alive and it was
validation that refused.

### Read Authentication-Results before guessing

A receiver that checks a message writes what it found into an `Authentication-Results:` header field (RFC 8601): one `method=result` entry for each check, with the property it checked. When the receiver rejects a message, nothing is stored, but rspamd logs the same verdicts, one line per message, as symbols with details in braces.

| Check | In Authentication-Results | What it checked | rspamd symbols |
|---|---|---|---|
| SPF (RFC 7208) | `spf=pass` / `fail` / `softfail` / `neutral` / `none` / `permerror` / `temperror`, `smtp.mailfrom=` | the connecting address against the record of the envelope sender's domain | `R_SPF_ALLOW`, `R_SPF_FAIL`, `R_SPF_NA`, ... with the term that matched |
| DKIM (RFC 6376) | `dkim=pass` / `fail` / `permerror` / ..., `header.d=`, `header.s=` | a signature against the public key at `<s=>._domainkey.<d=>` in DNS | `R_DKIM_ALLOW`, `R_DKIM_REJECT`, `R_DKIM_PERMFAIL`, ... with `domain:s=selector` |
| DMARC (RFC 9989) | `dmarc=pass` / `fail`, `(policy=...)`, `header.from=` | whether SPF or DKIM passed for a domain aligned with the `From:` header | `DMARC_POLICY_ALLOW`, `DMARC_POLICY_REJECT`, ... with the reason |

DMARC needs only one of the two: a message passes if SPF passes for an aligned envelope domain *or* DKIM passes for an aligned signing domain (RFC 9989 §4.4). So a message that DMARC rejects has failed both, and a fix for one of them alone may already make it pass. Read every entry, not just the first.

The checks were built to prove different things. SPF is about the connection: which machine delivered
the message, compared with what the envelope's domain has published. DKIM is about the content: whether
the signed parts still match the signature. DMARC adds no proof of its own. It asks whether a proven
name matches the From header, the one field readers see and every message must have ([RFC 9989
§4.2](https://www.rfc-editor.org/rfc/rfc9989.html#section-4.2)). So start from the name each check used,
before you ask whether it passed.

```show
title: "Three checks, one verdict"
text: "Simulated. The order in which to read a receiver's verdict on a message, and the question each entry answers."
simplifies: "One message and one receiver; ARC and the receiver's own scoring are left out."
stage:
  nodes:
    msg: {at: [40, 130], icon: "✉", label: message}
    spf: {at: [280, 40], icon: "🏷", label: "SPF: envelope"}
    dkim: {at: [280, 220], icon: "✍", label: "DKIM: signature"}
    dmarc: {at: [520, 130], icon: "⚖", label: "DMARC: From"}
    out: {at: [720, 130], kind: server, label: verdict}
  links:
    - msg-spf
    - msg-dkim
    - spf-dmarc
    - dkim-dmarc
    - dmarc-out
simulate:
  - caption: "SPF: which address connected, which envelope domain was checked (smtp.mailfrom), and which term of that domain's record matched, if any?"
    send: [{from: msg, to: spf, label: "spf=?", color: "#1c7ed6"}]
  - caption: "DKIM: which domain signed (header.d) with which selector (header.s), and did the key at that name in DNS verify the signature?"
    send: [{from: msg, to: dkim, label: "dkim=?", color: "#1c7ed6"}]
  - caption: "DMARC: is either pass aligned with the From domain? If neither is, the receiver applies the policy it found for the From domain."
    send: [{from: spf, to: dmarc, label: "aligned?", color: "#e8590c"}, {from: dkim, to: dmarc, label: "aligned?", color: "#e8590c", at: 0.3}]
  - caption: "The verdict: delivered, quarantined or rejected. A rejection shows in the sender's log and bounce, with the receiver's reply."
    send: [{from: dmarc, to: out, label: "policy", color: "#2b8a3e"}]
```

### Where a receiver finds the DMARC policy

A receiver looks for the DMARC record of the `From:` domain at `_dmarc.<domain>`. When there is none, it looks further up, to the Organizational Domain, and uses that domain's record for the message (RFC 9989 §4.10, §4.10.1). In that record, `sp=` is the policy for subdomains, and when `sp=` is absent, `p=` applies to them too (RFC 9989 §4.7).

### Your tools

| Question | Tool | Where | What it prints |
|---|---|---|---|
| what does this server publish? | `dig +norec @10.0.0.4 <name> <type>`, `+dnssec` for the signatures | any node | the answer of that one server, without asking anyone else |
| what does the resolver say? | `dig <name>`, then `dig +cd <name>` | `client` | the status, the flags (`ad`?) and the answer, then the same without validation |
| which step of the chain fails? | `delv -a /etc/delv/pyite.anchor +root=pyite.lab +vtrace <name>` | `client` | each key and signature delv checks, from pyite.lab's key down, and `fully validated` or the failure |
| why did the resolver fail? | `tail /var/log/unbound.log` | `resolver` | `validation failure <name type class>:` and the reason |
| what is in the resolver's cache? | `unbound-control -c /etc/unbound/unbound.conf flush_bogus`, `flush_zone <zone>` | `resolver` | removes failed answers, or everything it holds under a zone (records, answers and keys), so the next lookup asks again |
| which keys does a zone have? | `rndc dnssec -status <zone>` | `ns1`, `web` | each key, its role, and the state of its DNSKEY, signatures and DS |
| what digest does a key have? | `dnssec-dsfromkey -2 -f - <zone>` (keys on stdin) | `ns1`, `web` | a DS record for each key-signing key read |
| change a record | `nsupdate -l` on `ns1`; `nsupdate -k /root/dkim-update.key` on `mta1` | `ns1`, `mta1` | BIND applies the change and signs it at once |
| what did mx2 decide? | **mx2: rspamd's last verdicts**, `tail /var/log/postfix.log` | `mx2` | one line per message with its action and symbols; what Postfix accepted or rejected |
| what reached carol? | `mailbox carol`, the **carol's mailbox** page | `mx2` | each message, newest first, with its Authentication-Results |
| how did delivery go? | `tail /var/log/postfix.log`, `mailbox alice`, `mailbox bounce` | `mta1`, `news` | each delivery's status and the remote server's reply; the bounce messages |

## Part 1 — Ticket 1: the shop that half the customers can't find

### Where to look

Start with a customer who sees the problem, and look at every step between that customer and the site. `client` stands for a customer whose provider validates.

1. Reproduce it: **client: the shop's address, through the resolver**, then **client: the same, with checking disabled (+cd)**. Note the status and the flags of each, and read the reason in **resolver: last lines of Unbound's log**.
2. Ask the shop's own server, `web`, for the name and for its keys, without recursion. Then ask the server of the zone above it, `ns1`. Write down what each one says.
3. **web: DNSSEC state of shop.pyite.lab** and `delv` on `client` (**client: validate it here, step by step**) tell the same story from two sides: what the signer believes, and what a validator can prove.

```show
title: "What each level publishes"
text: "Simulated. The records a validator needs at each level, from the trust anchor down to the shop's address."
simplifies: "Only the records the chain uses; the name servers and the zones' other data are left out."
stage:
  nodes:
    anchor: {at: [40, 130], icon: "⚓", label: "trust anchor"}
    pyite: {at: [260, 130], kind: server, label: "ns1: pyite.lab"}
    shop: {at: [480, 130], kind: server, label: "web: shop.pyite.lab"}
    www: {at: [700, 130], kind: host, label: "www.shop A"}
  links:
    - anchor-pyite
    - pyite-shop
    - shop-www
simulate:
  - caption: "The resolver starts from the key it trusts. pyite.lab's DNSKEY set must hold that key and be signed by it."
    send: [{from: anchor, to: pyite, label: "DNSKEY", color: "#1c7ed6"}]
  - caption: "Next, a DS record in pyite.lab, signed by pyite.lab's key, vouches for the level below."
    send: [{from: pyite, to: shop, label: "DS", color: "#1c7ed6"}]
  - caption: "Then shop.pyite.lab's own DNSKEY set, whose keys sign the zone's data."
    send: [{from: shop, to: www, label: "DNSKEY", color: "#e8590c"}]
  - caption: "Last, the address and its signature. The answer gets ad only if every step holds, from the first to the last."
```

**Predict.** Before you run anything: one customer asks for the shop's address through a resolver that validates, another through one that doesn't. Which answers could each of them get, and what would each answer tell you?

**Task 1.** Make the shop resolvable again for customers behind validating resolvers, with the answer validated (`ad`), and with the resolver still validating every name.

When it's done, **client: the shop's address, through the resolver** shows `status: NOERROR`, `ad` in the flags and the address 10.0.0.80, **client: open the shop** prints `hello from web`, and `delv` ends with `; fully validated`. In the runs measured when this lab was built, the resolver went on failing for about a minute after the change, because it still remembered the earlier failure (its log says `is marked as invalid because of a previous` failure); `unbound-control flush_zone shop.pyite.lab` on `resolver` made the next lookup validate at once.

## Part 2 — Ticket 2: invoices that come back

### Where to look

A message that comes back has a reason in two places: the reply the receiver gave the sender, in the sender's log and the bounce, and the receiver's own verdict. Here you have both.

1. Reproduce it with **alice writes to carol**. Read **mta1: the last mail log lines** (the reply from `mx2`) and alice's bounce in **mta1: alice's mailbox (bounces)**.
2. Read the verdict for that message in **mx2: rspamd's last verdicts**. Which checks failed, and what does each symbol's detail in braces say?
3. For each failed check, find out what the receiver used to decide, and set it beside the message `mta1` really sent. **alice writes to herself** and **mta1: alice's newest message, headers and body** show a message exactly as `mta1` sends it, signature included.

```show
title: "Two checks, two records"
text: "Simulated. Where a receiver looks for each record it needs to check a message from pyite.lab, and what it compares."
simplifies: "One message from mta1 to mx2; DMARC's own lookup is left out."
stage:
  nodes:
    mta1: {at: [40, 130], kind: server, label: mta1}
    mx2: {at: [300, 130], kind: server, label: mx2}
    spfrec: {at: [560, 40], icon: "📄", label: "SPF record (TXT)"}
    dkimrec: {at: [560, 220], icon: "🔑", label: "DKIM key (TXT)"}
  links:
    - mta1-mx2
    - mx2-spfrec
    - mx2-dkimrec
simulate:
  - caption: "mta1 connects from its address and sends MAIL FROM alice@pyite.lab, then the message with a DKIM-Signature header carrying d= and s=."
    send: [{from: mta1, to: mx2, label: "MAIL FROM, DKIM-Signature", color: "#1c7ed6"}]
  - caption: "SPF: mx2 fetches the SPF record of the envelope domain and evaluates its terms, left to right, against the connecting address. The first term that matches decides."
    send: [{from: mx2, to: spfrec, label: "TXT?", color: "#e8590c"}]
  - caption: "DKIM: mx2 builds the name <s>._domainkey.<d> from the signature's own tags, fetches the public key there, and verifies the signature with it."
    send: [{from: mx2, to: dkimrec, label: "TXT?", color: "#e8590c"}]
```

**Predict.** DMARC needs only one aligned pass. If you fix the first failure you find, what will **mx2: rspamd's last verdicts** show for alice's next message, and will carol get it?

**Task 2.** Make alice's mail pass both SPF and DKIM at partner.lab, with the SPF record still ending in `-all`, the vendors still in it as the plan says, and the DKIM private keys still readable by rspamd only.

When it's done, alice's next message reaches carol, and its Authentication-Results in **carol's mailbox** reads `dmarc=pass (policy=reject) header.from=pyite.lab`, with both SPF and DKIM passing. The **Checks** panel tests the two separately.

## Part 3 — Ticket 3: the newsletter that bounces

### Where to look

Start from the rejection itself, not from what anyone says did or didn't change.

1. Reproduce it with **news: send this week's newsletter**. Read **news: the last mail log lines** and the bounce in **news: the bounce mailbox**.
2. Read mx2's verdict for the newsletter. Which checks ran, and what does each one report?
3. Look at the newsletter's identities: the envelope sender, the `From:` domain, the server it comes from. For each of SPF and DKIM, work out which name the receiver checked, and how that name relates to the `From:` domain.

```show
title: "From a message to a DMARC verdict"
text: "Simulated. The steps a receiver takes to reach a DMARC verdict on any message."
simplifies: "The lookups are cut to two boxes; Concepts explains the order in which a receiver looks."
stage:
  nodes:
    msg: {at: [40, 130], icon: "✉", label: message}
    sub: {at: [280, 40], icon: "📄", label: "From domain's record"}
    org: {at: [280, 220], icon: "📄", label: "organization's record"}
    eval: {at: [540, 130], icon: "⚖", label: "SPF or DKIM aligned?"}
    out: {at: [740, 130], kind: server, label: verdict}
  links:
    - msg-sub
    - msg-org
    - sub-eval
    - org-eval
    - eval-out
simulate:
  - caption: "The receiver asks for the DMARC record of the From domain itself."
    send: [{from: msg, to: sub, label: "TXT?", color: "#1c7ed6"}]
  - caption: "If it finds none there, it looks at the Organizational Domain."
    send: [{from: msg, to: org, label: "TXT?", color: "#1c7ed6"}]
  - caption: "The message passes if SPF passed for an envelope domain aligned with the From domain, or DKIM passed for an aligned signing domain."
    send: [{from: org, to: eval, label: "policy", color: "#e8590c"}]
  - caption: "If neither did, the receiver applies the policy it found. The bounce and the receiver's log say what it decided."
    send: [{from: eval, to: out, label: "verdict", color: "#2b8a3e"}]
```

**Predict.** Before you read any log: which identities does the newsletter carry, and which of the three checks looks at each one?

**Task 3.** Make this week's newsletter reach carol and pass DMARC, with pyite.lab's policy still `p=reject` for the domain and its subdomains, and with a newsletter forged from any other address still refused.

When it's done, the newsletter's Authentication-Results in **carol's mailbox** reads `dmarc=pass`, and the baseline check that sends a forged newsletter from `mx2`'s own address still gets a `5xx` reply.

## Implementation notes

- **rspamd's SPF is lenient where RFC 7208 is strict.** RFC 7208 §4.6 makes any syntax error in a record a `permerror`, and §4.6.4 limits the terms that cause DNS lookups. rspamd 3.8 logs a term it can't use (`spf error for domain ...: bad spf command ...`, or `spf dns requests limit ... is reached`) and goes on with the rest, so a record that a strict receiver rejects may still pass here. `mx2` sets the lookup limit to the RFC's value (`max_dns_requests` in `/etc/rspamd/local.d/spf.conf`); rspamd's own default is 30.
- **What rspamd remembers.** rspamd keeps an evaluated SPF record for its TTL here (`min_cache_ttl = 5s` on `mx2`), and the resolver keeps any answer 20 seconds at most. So a record you change shows at `mx2` within about half a minute.
- **Organizational Domains in this lab.** rspamd 3.8 finds the Organizational Domain with a public suffix list, as RFC 7489 did, not with RFC 9989's DNS tree walk. `.lab` is in no public suffix list, so `mx2`'s copy of the list (`/etc/rspamd/lab-tld.dat`) adds it. For a name one level below pyite.lab, both methods find pyite.lab.
- **BIND signs every change.** pyite.lab on `ns1` is a dynamic zone with a `dnssec-policy`: `nsupdate` changes it, and BIND signs the new records at once. shop.pyite.lab on `web` is signed inline from `/var/bind/shop.pyite.lab.zone`: after editing that file, raise the serial and run `rndc reload shop.pyite.lab`.
- **The DNSSEC timers are short.** The shop's policy uses minutes where a real zone uses hours or days (dnsmail-dnssec-rollover explains each). After BIND creates a key, the records that depend on it can follow more than a minute later (77 seconds in the run measured for this lab).

## Summary

- You worked three tickets from the symptom to the cause and closed each one with validation, the
  DMARC policy and the SPF ending still in place.
- When a name fails for some people, ask each server yourself, from the zone's own server up to the
  resolver the customer uses.
- A validating resolver gives three kinds of answer: secure with the AD flag, insecure without it,
  and bogus as a server failure.
- Asking again with checking disabled tells a refusal by the validator from a server that is down.
- Read every entry in Authentication-Results. Start from the name each check used, then ask whether
  it passed.
- DMARC passes on one aligned result, from SPF or from DKIM.
- When a message is refused, nothing is stored at the receiver. The evidence is in the bounce, the
  sender's log and the receiver's log.
- A ticket is closed when the test from outside succeeds and no control has been weakened to get
  there.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Trust anchor | The key the resolver believes without proof; here, pyite.lab's own | Scenario |
| Chain of trust | The signed records that link the trust anchor to the data | Ask each server in turn |
| Secure, insecure, bogus | What a validator could prove: signed and checked, proved unsigned, or failed | Three answers a validating resolver gives |
| Checking disabled | A bit in the question that asks for the data without validation | Three answers a validating resolver gives |
| Authentication-Results | The header in which a receiver records each check and its result | Read Authentication-Results before guessing |
| Alignment | The name that SPF or DKIM proved matches the From domain | Read Authentication-Results before guessing |
| Organizational Domain | The domain at the top of an organization's names, where a receiver looks after the From domain itself | Where a receiver finds the DMARC policy |
| Bounce | The message that tells a sender why delivery failed | Your tools |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dnsmail-troubleshooting
```

## Further consideration

1. Some customers saw a problem that the web team couldn't see. What would show the team what every group of customers sees: a test, a monitor, or a step in each change?
2. Several teams run parts of this service. How would you review a planned change so that every team it affects hears of it first?
3. You don't control the servers that receive pyite.lab's mail. How would you test a change to its mail setup before your partners meet it?
4. A domain has collected six months of `p=none` reports. What would you look for in them before you ask receivers to do more?

## Reference

- [RFC 4034](https://www.rfc-editor.org/rfc/rfc4034.html): §2 DNSKEY, §3 RRSIG, §5 DS and the key tag (Concepts, Part 1)
- [RFC 4035](https://www.rfc-editor.org/rfc/rfc4035.html): §3.2.2 the CD bit, §3.2.3 the AD bit, §5 authenticating from a trust anchor down (Concepts, Part 1)
- [RFC 7344](https://www.rfc-editor.org/rfc/rfc7344.html): CDS and CDNSKEY (further reading)
- [RFC 6781 §4.1.2](https://www.rfc-editor.org/rfc/rfc6781.html#section-4.1.2): key rollovers (further reading)
- [unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): `trust-anchor-file`, `val-log-level`, `val-permissive-mode`, `val-bogus-ttl`, `domain-insecure`, `cache-max-ttl` (Scenario, Concepts)
- [unbound-control(8)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound-control.html): `flush_bogus`, `flush_zone`, `list_insecure`, `get_option` (Concepts, Part 1)
- [delv(1)](https://bind9.readthedocs.io/en/v9.18.41/manpages.html#delv-dns-lookup-and-validation-utility): `-a`, `+root`, `+vtrace` (Concepts, Part 1)
- [dnssec-dsfromkey(1)](https://bind9.readthedocs.io/en/v9.18.41/manpages.html#dnssec-dsfromkey-dnssec-ds-rr-generation-tool): `-2`, `-f` (Concepts)
- [BIND 9.18: DNSSEC guide](https://bind9.readthedocs.io/en/v9.18.41/dnssec-guide.html): `dnssec-policy`, key states, `rndc dnssec -status` (Concepts, Implementation notes)
- [nsupdate(1)](https://bind9.readthedocs.io/en/v9.18.41/manpages.html#nsupdate-dynamic-dns-update-utility): `-l`, `-k`, `update add` and `update delete` (Concepts)
- [RFC 7208](https://www.rfc-editor.org/rfc/rfc7208.html): SPF; §2.4 the MAIL FROM identity, §4.6 record evaluation and §4.6.4 the lookup limit, §5 mechanisms, §8 results (Concepts, Part 2, Implementation notes)
- [RFC 6376](https://www.rfc-editor.org/rfc/rfc6376.html): DKIM; §3.5 the signature's `d=` and `s=` tags, §3.6.2.1 the key's name in DNS (Concepts, Part 2)
- [RFC 9989](https://www.rfc-editor.org/rfc/rfc9989.html): DMARC; §4.4 identifier alignment, §4.7 the `p=` and `sp=` tags, §4.10 the DNS tree walk, §4.10.1 policy discovery (Concepts, Part 3)
- [RFC 8601](https://www.rfc-editor.org/rfc/rfc8601.html): the Authentication-Results header field (Concepts)
- [rspamd: SPF module](https://docs.rspamd.com/modules/spf): the symbols and `max_dns_requests`, `min_cache_ttl` (Concepts, Implementation notes)
- [rspamd: DKIM module](https://docs.rspamd.com/modules/dkim): verification and the `R_DKIM_` symbols (Concepts)
- [rspamd: DMARC module](https://docs.rspamd.com/modules/dmarc): the `DMARC_POLICY_` symbols and `actions` (Concepts)
- [Postfix: postconf(5)](https://www.postfix.org/postconf.5.html): `maillog_file`, `mynetworks` (Concepts)
- [RFC 4033 §5](https://www.rfc-editor.org/rfc/rfc4033.html#section-5): one signal for bogus data (Concepts)
- [RFC 8914 §4.7](https://www.rfc-editor.org/rfc/rfc8914.html#section-4.7): the optional Extended DNS Error code for bogus data (Concepts)
- [RFC 9989 §4.2](https://www.rfc-editor.org/rfc/rfc9989.html#section-4.2): why DMARC uses the From header (Concepts)
