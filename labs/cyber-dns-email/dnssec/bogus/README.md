# A forged answer meets a validator

## Introduction

**What this lab does.** A plain Domain Name System (DNS) answer can be forged by anyone on the path,
and nothing in it shows the lie. `dnsmail-primer` told how that weakness was found and abused, and
`dnsmail-reading-dnssec` how a validating resolver sorts every answer into secure, insecure or bogus.
This lab puts that sorting to work: a taken-over router answers for `pyite.lab`, and you make the
resolver refuse what it sends.

**Where it came from.** The DNS Security Extensions (DNSSEC) chose to sign the data itself rather than
protect each connection, because a check on the connection ends at the last server that handled the
answer ([Request for Comments (RFC) 3833 §2.1](https://www.rfc-editor.org/rfc/rfc3833.html#section-2.1));
Concepts below comes back to that choice. The standard's answer to bogus data is simple: the
resolver returns an error, response code (RCODE) 2, which `dig` shows as `SERVFAIL`, instead of the data (RFC 4035 §5.5). The catch, that
validation can also take away names that nobody attacked (RFC 4033 §12), is why the resolver here starts
in a cautious mode.

**Where this lab fits.** This is the third lab of the `dnssec` series, after `dnsmail-dnssec-sign` and
`dnsmail-dnssec-chain`, which built the chain this lab relies on. `dnsmail-dnssec-rollover` comes next.

## Before you start

- `dnsmail-dnssec-chain`: the DNS Security Extensions (DNSSEC) chain from the root to `pyite.lab`
  validates, and `client` sees `ad`.
- `dnsmail-primer`: a liar on the path, and why plain Domain Name System (DNS) answers are believed.
- `dnsmail-reading-dnssec`: the secure, insecure and bogus states.

## Scenario

The provider's router, `attacker`, sits on the resolver's only way out. Someone has taken it over. For
30 seconds at a time it answers every question the resolver sends to `ns1` from a name server of its
own, with a copy of `pyite.lab` where `www` is `10.0.1.1`, its own web page. The forged copy has no
keys and no signatures: the attacker doesn't have `ns1`'s private key.

The company's resolver already validates, but its administrator set it up cautiously, in
**permissive mode**, to watch for problems before refusing anything. In this lab you see what that
costs. Then you make the resolver refuse bogus answers, and make it say why.

| Node | Role | Address |
|---|---|---|
| `client` | the laptop | `192.168.1.10/24` |
| `resolver` | Unbound, validating, permissive | `192.168.1.53`, uplink `10.0.1.53/24` |
| `attacker` | the provider's router, taken over; forged name server and web page | `10.0.1.1`, `10.0.0.1/24` |
| `ns1` | `pyite.lab`, signed | `10.0.0.4` |
| `web` | the real `www.pyite.lab` | `10.0.0.80` |

The defense test is the Tests entry **Defense test: forged answers for pyite.lab (30 s)**. It touches only the lab's own addresses,
and it removes itself after 30 seconds.

## Concepts for this lab

### What the resolver can and can't see

The router doesn't race `ns1`, as in the primer: it is on the path, so it can take the resolver's
questions to `ns1` and answer them from its own copy of the zone. It also rewrites the answer's source,
so the answer looks as if `ns1` sent it. The resolver can't tell from addresses and ports that
anything happened. Only the zone's signatures can show it, and that is what this lab's resolver
checks.

Would it help to protect the connection to ns1 instead? Against this router, yes, but only for this one
step. Each server would have to share a secret with every resolver that asks it, and the check would end
at the last server that handled the answer, not at the person who wrote the zone ([Request for Comments
(RFC) 3833 §2.1](https://www.rfc-editor.org/rfc/rfc3833.html#section-2.1)).

A signature on the data makes the
path irrelevant. That is why the resolver can detect the lie without knowing that a router was involved,
and also why it can't tell you which router it was.

### Permissive mode, the AD bit and the CD bit

Unbound's `val-permissive-mode: yes` keeps validating, but marks bogus data as indeterminate instead
of failing it. The client gets the data, just without the `ad` flag. It exists for a careful first
rollout, so a misconfigured zone doesn't stop the company's lookups while you watch the logs. Its cost
is that it protects nobody: a stub resolver that doesn't check `ad` treats the forged answer exactly
like a real one.

The caution isn't foolish. Validation really can take away names that work: a zone with a configuration error, an expired signature for example, is refused although nobody
attacked it ([RFC 4033 §5](https://www.rfc-editor.org/rfc/rfc4033.html#section-5) and [§12](https://www.rfc-editor.org/rfc/rfc4033.html#section-12)).

Permissive mode lets you count such zones
first. The mistake is to stop there, because from the outside a resolver in permissive mode looks as if
it were protecting people: it even sets the Authentic Data (AD) bit on good answers.

Two more settings come into this lab:

- **`val-log-level`** says how much Unbound logs about validation: 0 nothing (the default), 1 one line
  per failure, 2 the line with the reason and the server the data came from.
- The **Checking Disabled** (CD) bit in a question tells a validating resolver "don't validate for me".
  Unbound honors it (its `ignore-cd-flag` defaults to no), so `dig +cd` shows the data a validator
  would have refused.

The CD bit was made for a client that checks signatures itself. Such a client may be right where the
resolver is wrong, for example because the resolver's clock is off, and it should be able to see the
data and decide ([RFC 4035 §3.2.2](https://www.rfc-editor.org/rfc/rfc4035.html#section-3.2.2)). Unbound's
option to ignore the bit exists for the opposite case. Its manual gives the example of "legacy (w2008)
servers", which set the bit but can't validate, and so ask to be left unprotected without meaning to.

## Part 1 — Watch the lie get through, then refuse it

In this Part you run the defense test against a permissive resolver, then switch permissive mode off and
run it again. This card listens on the resolver's uplink: run the defense test from **Tests**, then `dig`
on `client` while it plays.

```show
title: The router answers for ns1
text: Live on resolver's uplink during the defense test. The forged answer arrives from 10.0.0.4, because the router rewrites its source.
live: {link: "resolver:eth2", filter: DNS, label: "DNS", color: "#c92a2a"}
simulate:
  - caption: The resolver's cache has expired (10 s in the lab), so it asks ns1 for www again. The question reaches the router.
    send:
      - {path: [client, resolver, attacker], label: "A? www.pyite.lab", color: "#1c7ed6"}
  - caption: The router's NAT rule sends it to its own name server, which answers www A 10.0.1.1 with no signature. The source is rewritten to 10.0.0.4.
    send:
      - {from: attacker, to: resolver, label: "www A 10.0.1.1 (no RRSIG)", color: "#c92a2a", pdu: {proto: DNS answer (forged), Source: "10.0.0.4", Answer: "www A 10.0.1.1", RRSIG: none}}
  - caption: lab.'s signed DS says pyite.lab must be signed. The resolver asks for its keys; the forged server has none. The answer is bogus.
    send:
      - {from: resolver, to: attacker, label: "DNSKEY? pyite.lab", color: "#1c7ed6"}
      - {from: attacker, to: resolver, label: "no DNSKEY", color: "#c92a2a", at: 0.8}
  - caption: Permissive, before Task 1, the resolver hands the forged address to client anyway, without ad. client's browser goes to the attacker's page.
    send:
      - {from: resolver, to: client, label: "www A 10.0.1.1", color: "#c92a2a"}
      - {path: [client, resolver, attacker], label: "GET / (to 10.0.1.1)", color: "#e8590c", at: 1.0}
  - caption: After Task 1 the same bogus answer becomes a server failure (SERVFAIL). client gets no address, and never reaches the attacker.
    send:
      - {from: resolver, to: client, label: "SERVFAIL", color: "#2b8a3e", drop: "bogus: refused"}
```

**Predict.** In permissive mode, what does `client` get during the defense test: the real address, the
forged one, or nothing? Does the answer carry `ad`?

Run **Defense test: forged answers for pyite.lab (30 s)** in **Tests**, wait about 12 seconds for the resolver's cached
answer to expire, then on `client`:

```bash on:client
dig www.pyite.lab
curl -s -m 5 http://www.pyite.lab/
```

```text
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 58105
;; flags: qr rd ra; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1
;; ANSWER SECTION:
www.pyite.lab.		10	IN	A	10.0.1.1

hello from attacker
```

The Tests entry **router: questions the defense test took** shows how many packets were taken:
`counter packets 10 bytes 672` for questions over the User Datagram Protocol (UDP) in this run.

**Task 1.** On `resolver`, turn permissive mode off, so that bogus answers fail, and reload Unbound:

```bash on:resolver
cat > /etc/unbound/local.d/validation.conf <<'CONF'
  val-permissive-mode: no
CONF
unbound-control -c /etc/unbound/unbound.conf reload
```

The lab's `unbound.conf` includes every file in `/etc/unbound/local.d/`, so each setting the labs change
has its own small file. `reload` rereads the configuration and empties the cache. Run the defense test again,
wait, and repeat the `dig` and `curl`:

```text
;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, id: 22318
;; flags: qr rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 1
```

`curl` prints nothing and exits with code 6, "could not resolve host".

### What happened

In permissive mode the forged address arrived with status `NOERROR` and no `ad` flag. The resolver had
found it bogus and handed it out anyway, and `curl` fetched the attacker's page. Nothing on `client`
looked wrong: the Linux stub and `curl` don't look at `ad`. That is the Predict's answer.

With permissive mode off, the same forged answer became `SERVFAIL` with no answer at all, as RFC 4035
§5.5 asks. The attacker can still make `www.pyite.lab` fail for 30 seconds, but can't send anyone to
`10.0.1.1`. DNSSEC turns a redirect into an outage, which is easier to notice and does no harm.

```quiz
question: "During the attack, with permissive mode on, client got www A 10.0.1.1 without ad. Which state did the resolver's validator give it?"
choices:
  - text: "Insecure, because the forged answer had no signatures"
    why: "Insecure needs proof that the zone is unsigned. lab.'s signed DS proves the opposite."
  - text: "Bogus, but permissive mode marked it indeterminate and handed it out"
    correct: true
    why: "Unbound's val-permissive-mode turns bogus into indeterminate: no ad, but the data is delivered."
  - text: "Secure, because the resolver's chain to the root still validated"
    why: "The chain to lab. validated, which is exactly why the missing keys for pyite.lab made the answer bogus."
```

## Part 2 — Make the failure visible

A `SERVFAIL` protects `client`, but on its own it looks like any other server failure. In this Part you
make Unbound log what failed and why, and look at what checking disabled shows.

```show
title: The failure, logged
text: With val-log-level 2, each bogus answer leaves a line naming the question, the reason and the server.
simplifies: Two commands from the Task 2 run; dig's other sections are cut, and each long log line is broken in two.
scene: {type: terminal, host: "client, then resolver", prompt: "#", from: "dnsmail-dnssec-bogus README run, Unbound and dig on pyite/host"}
simulate:
  - caption: On client, during the attack, a question with the checking-disabled (CD) bit asks the resolver not to validate. It hands over the forged 10.0.1.1. Useful for debugging, dangerous for a client that trusts it.
    run:
      cmd: dig +cd www.pyite.lab
      out: |
        ;; flags: qr rd ra cd; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1
        www.pyite.lab.		10	IN	A	10.0.1.1
      hl: {"cd;": warn, "10.0.1.1": bad}
  - caption: On resolver, the log now says why the normal question failed. The question, the reason (no DNSKEY where the zone must have one), and the address the data came from.
    run:
      cmd: grep 'validation failure' /var/log/unbound.log | tail -2
      out: |
        info: validation failure <www.pyite.lab. A IN>: No DNSKEY record from 10.0.0.4 for key pyite.lab.
          while building chain of trust
      hl: {"<www.pyite.lab. A IN>": info, "No DNSKEY record": bad, "from 10.0.0.4": warn}
  - caption: The second line is the AAAA question curl asked next. Unbound remembers the failure for val-bogus-ttl and fails it at once.
    run:
      out: |
        info: validation failure <www.pyite.lab. AAAA IN>: key for validation pyite.lab.
          is marked as invalid because of a previous No DNSKEY record
      hl: {"marked as invalid": warn}
```

**Predict.** The log line will name the server the bad data came from. Which address will it show,
`10.0.0.4` or `10.0.1.1`?

**Task 2.** On `resolver`, log every validation failure with its reason, then reload Unbound and check
the setting took:

```bash on:resolver
cat > /etc/unbound/local.d/logging.conf <<'CONF'
  val-log-level: 2
CONF
unbound-control -c /etc/unbound/unbound.conf reload
unbound-control -c /etc/unbound/unbound.conf get_option val-log-level
```

Run the defense test again, ask from `client` with and without checking, and read the log on `resolver`:

```bash on:client
dig www.pyite.lab
dig +cd www.pyite.lab
```

```bash on:resolver
grep 'validation failure' /var/log/unbound.log | tail -2
```

```text
;; flags: qr rd ra cd; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1
www.pyite.lab.		10	IN	A	10.0.1.1

info: validation failure <www.pyite.lab. A IN>: No DNSKEY record from 10.0.0.4 for key pyite.lab. while building chain of trust
info: validation failure <www.pyite.lab. AAAA IN>: key for validation pyite.lab. is marked as invalid because of a previous No DNSKEY record
```

### What happened

Read the first log line in order:

- `<www.pyite.lab. A IN>` is the question that failed.
- `No DNSKEY record` is the reason: the zone should have keys, and the answer had none.
- `from 10.0.0.4` is the address the data came from, as the resolver saw it.
- `while building chain of trust` says where in the walk it failed.

The address is `ns1`'s, not the attacker's, because the router rewrote the source: the answer to the
Predict. A log line that names your own server for data it never sent is a strong sign of something on
the path. The second line shows Unbound remembering the failure (`val-bogus-ttl`, 5 seconds in the lab)
for the next question, the `AAAA` that `curl` asked.

Why does a failure need a lifetime of its own? The bad data came with a time to live (TTL), but Unbound's manual says that number
cannot be trusted. Unbound uses its own value instead, 60
seconds by default, and so avoids checking the same bad data again for every question
([unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html)). The effect
for you is that a repaired zone can keep failing for up to that long.

The log matters more here than for most services, because the plain answer to the client carries no
reason. The DNSSEC documents define one signal for bad data, the general server failure
([RFC 4033 §5](https://www.rfc-editor.org/rfc/rfc4033.html#section-5)). A later, optional extension, Extended DNS Errors, can add a reason code such as
"DNSSEC Bogus", but only if the resolver sends it and the client understands it
([RFC 8914 §4.7](https://www.rfc-editor.org/rfc/rfc8914.html#section-4.7)).

In permissive mode, before Task 1, there was no such line: `val-log-level` was 0. The attack had been
there to see, and nobody would have seen it.

`+cd` returned the forged `10.0.1.1` even with permissive mode off. The CD bit is for clients that
validate themselves; for a client that doesn't, it undoes the protection.

```quiz
question: "A user reports that www.pyite.lab fails, and the log shows validation failures naming 10.0.0.4. ns1 itself answers correctly with signatures when asked from inside the server network. What is the most likely explanation?"
choices:
  - text: "ns1's keys are broken"
    why: "Answers from ns1 asked directly are correctly signed, so its keys and signatures are fine."
  - text: "Something between the resolver and ns1 is answering in ns1's place"
    correct: true
    why: "The resolver sees unsigned data that claims to come from 10.0.0.4, while ns1 itself sends signed data: the difference is on the path."
  - text: "The resolver's trust anchor expired"
    why: "Then every signed name would fail, not just pyite.lab, and the reason would name the root."
```

## Summary

- You ran the same forged answer twice. The permissive resolver passed it on, and the strict one
  answered with a server failure.
- An on-path router can copy every address and port, so the resolver can't tell from those that
  anything happened. Only the zone's signatures show it.
- The parent's signed Delegation Signer (DS) record says that pyite.lab must be signed. That is why
  missing keys make an answer bogus, and not merely insecure.
- Permissive mode checks signatures and refuses nothing. It suits a careful rollout, and it protects
  nobody while it is on.
- Validation turns a redirect into an outage. The attacker can still make a name fail, but can't
  send anyone elsewhere.
- You made the resolver log the question, the reason and the server address. The address can be a
  spoofed one: here it named the real server.
- A question with the CD bit gets the unchecked data, so the bit belongs with clients that validate
  for themselves.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Bogus | Data that should be signed, but fails the check | Part 1 — Watch the lie get through, then refuse it |
| Insecure | Data from a zone that is proved to be unsigned | Part 1 — Watch the lie get through, then refuse it |
| Permissive mode | An Unbound setting that validates, but hands out bogus data anyway, without the AD flag | Permissive mode, the AD bit and the CD bit |
| AD bit | The resolver's mark on an answer that it validated | Permissive mode, the AD bit and the CD bit |
| CD bit | The asker's request not to validate | Permissive mode, the AD bit and the CD bit |
| Validation log level | How much Unbound writes about each failure: nothing, a line, or a line with the reason and server | Permissive mode, the AD bit and the CD bit |
| Bogus lifetime | How long Unbound remembers a failure before it checks again | Part 2 — Make the failure visible |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dnsmail-dnssec-bogus
```

The checks run the attack themselves and wait 12 seconds.

## Security lens

- Permissive mode is a lab or rollout setting with an end date. Left on, the validator raises no
  barrier: every forged answer reaches clients without `ad`, and nothing in the stub notices.
- DNSSEC turns a redirect into a denial of service. An attacker on the path can still make names fail,
  so watch for bursts of validation failures, and ask what changed on the path when they appear.
- Restrict the CD bit to clients that validate themselves, or to administrators. Unbound can ignore
  it (`ignore-cd-flag: yes`); a stub that sets it gets no protection from the resolver.
- The last hop, from the resolver to `client`, is still plain DNS: anyone on the site's local area network (LAN) could forge
  the resolver's answers. DNS over Transport Layer Security (TLS) or over HTTP Secure (HTTPS), or validation on the laptop, closes that gap.

## Further consideration

1. A zone you depend on is misconfigured and its answers are bogus. The business wants it working
   now. Would you turn on permissive mode, or add a negative trust anchor (`domain-insecure` in
   Unbound) for that one zone? What does each expose?
2. How would you notice this attack without DNSSEC? List the signals, from the resolver's log to the
   web server's access log.

## Reference

- [unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): `val-permissive-mode`, `val-log-level`, `val-bogus-ttl`, `ignore-cd-flag`, `domain-insecure`, `include` (Concepts, Parts 1–2)
- [unbound-control(8)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound-control.html): `reload`, `get_option` (Parts 1–2)
- [RFC 4033 §5](https://www.rfc-editor.org/rfc/rfc4033.html#section-5): the secure, insecure, bogus and indeterminate states (Part 1)
- [RFC 4035](https://www.rfc-editor.org/rfc/rfc4035.html): §3.2.2 the CD bit, §5.5 answering bogus data with RCODE 2 (Introduction, Parts 1–2)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `nat` chains, `dnat`, `counter` (Concepts)
- [curl(1)](https://curl.se/docs/manpage.html): exit code 6 (Part 1)
- [NSD documentation](https://nsd.docs.nlnetlabs.nl/en/latest/): the attacker's forged name server (Concepts)
- [RFC 3833 §2.1](https://www.rfc-editor.org/rfc/rfc3833.html#section-2.1): packet interception, and why protecting each message isn't enough (Introduction, Concepts)
- [RFC 4033 §12](https://www.rfc-editor.org/rfc/rfc4033.html#section-12): validation can make legitimate zones unreachable (Introduction, Concepts)
- [RFC 8914 §4.7](https://www.rfc-editor.org/rfc/rfc8914.html#section-4.7): the optional Extended DNS Error code for bogus data (Concepts)
