# Sign a zone

## Introduction

**What this lab does.** The Domain Name System (DNS) was built to believe the first answer that looks
right, and `dnsmail-primer` showed what an attacker does with that. The DNS Security Extensions
(DNSSEC) answer one question instead: *is this data what the zone's owner signed?*
`dnsmail-reading-dnssec` explained the records and the chain of keys that carry the answer. This lab
takes the first step on a real server: it signs one zone, `pyite.lab`, and reads what signing adds.

**Where it came from.** Signing was a separate job from the start. DNSSEC gives the key to the zone,
not to the servers that publish it ([Request for Comments (RFC) 4033
§3.1](https://www.rfc-editor.org/rfc/rfc4033.html#section-3.1)), so a signer is whatever program holds
that key and keeps the signatures fresh. Concepts below shows how that job moved from commands run by
hand to a policy the name server carries out by itself.

**Where it's used today.** The root of the DNS tree has been signed since 15 July 2010 ([Internet
Assigned Numbers Authority (IANA): the root zone is now
signed](https://www.iana.org/news/2010/root-zone-now-signed)), so any zone whose parents are signed can
be checked from one key. For organizations, the National Institute of Standards and Technology (NIST)
Special Publication (SP) 800-81 Rev. 3 (March 2026) asks for zones signed with the algorithms of its
Table 1 and private keys kept protected (§3.8, §3.8.1).

**Where this lab fits.** This is the first of four labs in the `dnssec` series of the DNS and email
security module: `dnsmail-dnssec-sign` (this lab), `dnsmail-dnssec-chain`, `dnsmail-dnssec-bogus` and
`dnsmail-dnssec-rollover`. Here nothing validates yet, because the parent zone doesn't vouch for
`pyite.lab`; the next lab builds that link.

## Before you start

- `dnsmail-reading-dnssec`: the Resource Record Signature (RRSIG), DNS Public Key (DNSKEY), Delegation
  Signer (DS), Next Secure (NSEC) and Next Secure version 3 (NSEC3) records, and what each field means.
- `dnsmail-primer`: what DNS Security Extensions (DNSSEC) prove, and what they don't.
- `basics-reading-dhcp-dns`: zones, delegation and how a resolver walks from the root down.
- Editing configuration files in a Linux terminal. Each command is explained where it is used.

## Scenario

`pyite.lab` belongs to a small company. Its name server `ns1` answers for it, and nothing in its
answers can be checked: anyone who can answer in its place (the series' third lab shows how) is
believed. In this series you build the whole chain that fixes that, from the company's own zone up to
a root. This first lab signs `pyite.lab` on `ns1` with BIND's `dnssec-policy` and reads what signing
added. The zone's parent doesn't vouch for it yet, so nothing validates; that comes in
`dnsmail-dnssec-chain`.

| Node | Role | Address |
|---|---|---|
| `client` | the company's laptop; its resolver is `resolver` | `192.168.1.10/24` |
| `resolver` | the company's resolver (Unbound) and gateway | `192.168.1.53`, uplink `10.0.1.53/24` |
| `attacker` | the provider's router, on the resolver's only path out | `10.0.1.1`, `10.0.0.1/24` |
| `sw1` | the switch that joins the servers | (none) |
| `root` | the lab's root name server (NSD), signed offline with ldns | `10.0.0.2` |
| `tld` | name server for `lab.` (BIND) | `10.0.0.3` |
| `ns1` | name server for `pyite.lab` (BIND) | `10.0.0.4` |
| `web` | `www.pyite.lab`, a web server | `10.0.0.80` |

The root, `lab.` and `pyite.lab` exist only inside the lab. Every timer is shrunk so that changes show
in seconds and minutes (Concepts says by how much).

## Concepts for this lab

### What a signer does

To sign a zone, a signer does four things:

- It makes a key pair.
- It publishes the public key as a DNSKEY record.
- It computes an RRSIG record for every set of records (RRset) in the zone.
- It adds the NSEC3 chain that proves which names don't exist.

Signatures expire, so it must also sign again before they do, and add new signatures whenever a record
changes. Doing that by hand, with `dnssec-keygen` and `dnssec-signzone`, is how DNSSEC started. In
current BIND a **`dnssec-policy`** describes what you want: which keys, how long signatures last, NSEC or
NSEC3. BIND's key manager makes the keys, signs, re-signs and rolls the keys by itself.

Notice what the signer is not: it isn't necessarily the server. In DNSSEC a key belongs to the zone, not
to the machines that answer for it ([Request for Comments (RFC) 4033
§3.1](https://www.rfc-editor.org/rfc/rfc4033.html#section-3.1)). A company can sign on one well-guarded host
and let any number of ordinary servers publish the result, and none of those can change a record without
being caught. The same section says private keys should be stored offline when practical.

This lab does the opposite: ns1 both signs and answers. What that buys is automation, because the key is
at hand whenever a record changes or a signature grows old. What it costs is that a break-in on ns1 is
also a theft of the key.

BIND keeps your zone file as you wrote it. With `inline-signing yes` it writes the signed copy to
`pyite.lab.zone.signed`, plus a journal of changes (`.jnl`), and answers from that copy. So you keep
editing an ordinary zone file. On BIND 9.20, inline signing is what a zone with a `dnssec-policy`
gets anyway: "the use of inline signing is determined by the dnssec-policy", and the default is yes
([BIND 9.20 reference manual: inline-signing](https://bind9.readthedocs.io/en/v9.20.30/reference.html#namedconf-statement-inline-signing)).
Measured in this lab: with the `inline-signing yes;` line left out, `rndc zonestatus pyite.lab` still
says `inline signing: yes` and `pyite.lab.zone.signed` appears. This lab writes the line anyway, so
the zone says what it does.

### The policy this lab uses

A policy is a named block in `named.conf`. Every line below is a choice you will meet again:

```text
dnssec-policy "lab" {
  keys { csk lifetime unlimited algorithm ecdsap256sha256; };
  nsec3param iterations 0 optout no salt-length 0;
  dnskey-ttl 60;  max-zone-ttl 60;
  zone-propagation-delay 5;  publish-safety 10;  retire-safety 10;
  parent-ds-ttl 60;  parent-propagation-delay 10;
  signatures-validity 10m;  signatures-validity-dnskey 10m;
  signatures-refresh 8m;  signatures-jitter 1m;
};
```

- **`keys`**: one **combined signing key** (CSK) that signs everything. `lifetime unlimited` means
  it is never rolled automatically. Algorithm 13, Elliptic Curve Digital Signature Algorithm (ECDSA)
  on curve P-256 with SHA-256, is one of the algorithms RFC 9904 recommends for signing. Its
  signatures are 64 bytes.
- **`nsec3param`**: NSEC3 with 0 extra iterations, no opt-out and no salt, exactly what RFC 9276 asks
  for. Leave the line out and BIND uses NSEC.
- **TTLs**: `dnskey-ttl` is the time to live (TTL) for the DNSKEY records, and `max-zone-ttl` is the
  highest TTL in the zone. BIND needs both to work out how long old data can stay in caches.
- **The delays and safeties**: margins, in seconds, that BIND adds to each wait during a key roll.
  They come back in `dnsmail-dnssec-rollover`.
- **The signature timers**: each signature is valid for 10 minutes (`signatures-validity`). BIND signs
  again when 8 minutes are left (`signatures-refresh`), spreading the work over 1 minute
  (`signatures-jitter`). BIND refuses a refresh time of 90% of the validity or more.

Behind the three signature timers are three separate worries. **Validity** limits how long an old answer
can be replayed, so shorter is safer. **Refresh** is the time you have to repair a broken signer before
anyone notices. The operators' guide suggests re-signing a few days before the end, so that signatures
survive "at least a (long) weekend" ([RFC 6781
§4.4.1](https://www.rfc-editor.org/rfc/rfc6781.html#section-4.4.1)). **Jitter** spreads the end dates, so
that the signatures don't all expire at the same moment.

The NSEC3 line has reasons too. Extra iterations and a salt were meant to make guessing names harder.
Experience showed that extra iterations mostly make work for servers and validators, and that a salt adds
almost nothing: the hash already covers the full name, so it differs from zone to zone, and a salt that
stays the same doesn't raise the cost of the attack ([RFC 9276
§2.4](https://www.rfc-editor.org/rfc/rfc9276.html#section-2.4)).

The lab's values are tiny on purpose. BIND's defaults are a DNSKEY TTL of 1 hour, signatures valid for
two weeks and refreshed 5 days before they expire. National Institute of Standards and Technology (NIST) Special Publication (SP) 800-81 Rev. 3 §3.7.1
suggests TTLs between
1800 and 86400 seconds and calls TTLs of 30 seconds or less problematic. Don't copy these numbers into
a real zone.

Short TTLs do more than add load. Validating one name needs several records from several zones, and if
some of them expire while the validator is still collecting the others, validation can fail. Workshops
saw disruption with TTLs under 5 to 10 minutes ([RFC 6781
§4.4.1](https://www.rfc-editor.org/rfc/rfc6781.html#section-4.4.1)). The lab gets away with it because its
whole tree is only a few servers on one small network.

## Part 1 — Turn signing on

In this Part you give `ns1` the policy and point `pyite.lab` at it. This card listens on the
resolver's uplink, where `client`'s questions to `ns1` cross on their way out: run the `dig`
commands below while it plays.

```show
title: A question to ns1 before and after signing
text: Live on resolver's uplink. Ask ns1 for www with dig +dnssec on client; after Task 1 the answer carries an RRSIG.
live: {link: "resolver:eth2", filter: DNS, label: "DNS", color: "#1c7ed6"}
simulate:
  - caption: Before Task 1, client asks ns1 directly with the DO (DNSSEC OK) bit set. ns1 has nothing to add, so the answer is just the address.
    send:
      - {path: [client, resolver, attacker, sw1, ns1], label: "A? www +do", color: "#1c7ed6"}
      - {path: [ns1, sw1, attacker, resolver, client], label: "www A 10.0.0.80", color: "#e8590c", at: 2.2, pdu: {proto: DNS answer, Flags: "qr aa", Answer: "www A 10.0.0.80", Size: 86 bytes}}
  - caption: After Task 1 the same question gets the address and its signature by key 5692 of pyite.lab. The answer grows from 86 to 191 bytes.
    send:
      - {path: [client, resolver, attacker, sw1, ns1], label: "A? www +do", color: "#1c7ed6"}
      - {path: [ns1, sw1, attacker, resolver, client], label: "www A + RRSIG", color: "#2b8a3e", at: 2.2, pdu: {proto: DNS answer, Flags: "qr aa", Answer: "www A 10.0.0.80", RRSIG: "A 13 3 60, key 5692", Size: 191 bytes}}
  - caption: Through resolver, client still gets no ad flag. The resolver can't prove the key yet, because lab. has no key hash (DS) for pyite.lab.
    send:
      - {path: [client, resolver], label: "A? www", color: "#1c7ed6"}
      - {path: [resolver, client], label: "www A (no ad)", color: "#868e96", at: 0.8}
```

```show
title: The same question, before and after signing
text: dig on client asks ns1 directly, then the resolver. Read the flags line, the answer section and the size.
simplifies: dig's other sections are cut, and the RRSIG's signature is shortened; the key tag is from a fresh run (yours differs).
scene: {type: terminal, host: "client", prompt: "#", from: "dnsmail-dnssec-sign, fresh run, BIND 9.18.49 dig on pyite/host"}
simulate:
  - caption: Before Task 1, client asks ns1 with the DO (DNSSEC OK) bit. ns1 has nothing to add, so the answer is the address alone, 86 bytes.
    run:
      cmd: dig +dnssec www.pyite.lab @10.0.0.4
      out: |
        ;; flags: qr aa rd; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1
        www.pyite.lab.		60	IN	A	10.0.0.80
        ;; MSG SIZE  rcvd: 86
      hl: {"ANSWER: 1": info, "rcvd: 86": info}
  - caption: After Task 1 the same question gets the address and its signature (RRSIG), made by key 57509 of pyite.lab. The answer grows to 191 bytes.
    run:
      cmd: dig +dnssec www.pyite.lab @10.0.0.4
      out: |
        ;; flags: qr aa rd; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
        www.pyite.lab.		60	IN	A	10.0.0.80
        www.pyite.lab.		60	IN	RRSIG	A 13 3 60 20261219185133 20261219174134 57509 pyite.lab. Z3OobYp4…
        ;; MSG SIZE  rcvd: 191
      hl: {"RRSIG": ok, "57509 pyite.lab.": ok, "rcvd: 191": info}
  - caption: Through the resolver the RRSIG comes along, but the flags have no ad (authenticated data). The resolver can't prove the key yet, because lab. has no key hash (DS) for pyite.lab.
    run:
      cmd: dig +dnssec www.pyite.lab
      out: |
        ;; flags: qr rd ra; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
        www.pyite.lab.		10	IN	A	10.0.0.80
        www.pyite.lab.		10	IN	RRSIG	A 13 3 60 20261219185133 20261219174134 57509 pyite.lab. Z3OobYp4…
      hl: {"qr rd ra;": warn}
  - caption: For comparison, the end of dnsmail-dnssec-chain, once the chain reaches a trust anchor. The same question through the resolver has ad.
    run:
      cmd: dig +dnssec www.pyite.lab
      out: |
        ;; flags: qr rd ra ad; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
        www.pyite.lab.		10	IN	A	10.0.0.80
        www.pyite.lab.		10	IN	RRSIG	A 13 3 60 20261219185155 20261219174156 61267 pyite.lab. Udf/XAtR…
      hl: {" ad;": ok}
      from: "dnsmail-dnssec-chain, fresh run (all tasks solved), dig 9.18.49"
```

**Predict.** Once ns1 signs, will `client`'s normal lookups through `resolver` show the `ad` flag?
What would `resolver` need before it could set it?

**Task 1.** On `ns1`, write the policy into `/etc/bind/policy.conf` and give the zone in
`/etc/bind/zones.conf` the policy, inline signing and a key directory. Then tell `named` to read its
configuration again:

```bash on:ns1
cat > /etc/bind/policy.conf <<'CONF'
dnssec-policy "lab" {
  keys { csk lifetime unlimited algorithm ecdsap256sha256; };
  nsec3param iterations 0 optout no salt-length 0;
  dnskey-ttl 60; max-zone-ttl 60;
  zone-propagation-delay 5; publish-safety 10; retire-safety 10;
  parent-ds-ttl 60; parent-propagation-delay 10;
  signatures-validity 10m; signatures-validity-dnskey 10m;
  signatures-refresh 8m; signatures-jitter 1m;
};
CONF
cat > /etc/bind/zones.conf <<'CONF'
zone "pyite.lab" {
  type primary;
  file "/var/bind/pyite.lab.zone";
  dnssec-policy "lab";
  inline-signing yes;
  key-directory "/var/bind/keys";
  parental-agents { 10.0.0.3; };
};
CONF
rndc reconfig
rndc dnssec -status pyite.lab
```

`rndc reconfig` makes `named` reread `named.conf` and the files it includes, and start signing a zone
that has just gained a policy. `parental-agents` names the server BIND asks to see whether the parent
has published the DS yet; it matters in `dnsmail-dnssec-rollover`.

`rndc dnssec -status` prints the key manager's view of each key:

```text
dnssec-policy: lab
current time:  Fri Dec 18 13:39:24 2026

key: 5692 (ECDSAP256SHA256), CSK
  published:      yes - since Fri Dec 18 13:39:14 2026
  key signing:    yes - since Fri Dec 18 13:39:14 2026
  zone signing:   yes - since Fri Dec 18 13:39:14 2026

  No rollover scheduled
  - goal:           omnipresent
  - dnskey:         rumoured
  - ds:             hidden
  - zone rrsig:     rumoured
  - key rrsig:      rumoured
```

Read it line by line:

- `key: 5692` is the key tag (yours will differ).
- `published`, `key signing` and `zone signing` say since when the key has had each job.
- The state lines are where each of the key's records stands in the world's caches. `hidden` means not
  published. `rumoured` means published, but some caches may not have it yet. `omnipresent` means every
  cache that matters has it. `unretentive` means it's being removed.
- After `max-zone-ttl` plus the delays, the DNSKEY and the signatures move to omnipresent.
- `ds: hidden` stays until the parent publishes a DS: BIND can't make that happen itself.

Now look at what BIND made, and ask for a signed answer from `client`:

```bash on:ns1
ls /var/bind /var/bind/keys
```

```bash on:client
dig +dnssec www.pyite.lab @10.0.0.4
dig +multiline pyite.lab DNSKEY @10.0.0.4
dig +short pyite.lab NSEC3PARAM @10.0.0.4
```

```text
/var/bind/keys:
Kpyite.lab.+013+05692.key  Kpyite.lab.+013+05692.private  Kpyite.lab.+013+05692.state

;; flags: qr aa rd; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags: do; udp: 1232
www.pyite.lab.   60  IN  A      10.0.0.80
www.pyite.lab.   60  IN  RRSIG  A 13 3 60 20261218134913 20261218123914 5692 pyite.lab. DypSdwtdm1Nj...

pyite.lab.       60 IN DNSKEY 257 3 13 (
                        kSwc7eTeJ5XnlyVdH6RrSrKfJuPEfLtwLU6jma2EJ418
                        i33Gp9aoc2Eti7zjHyRV82ge3JLQZu7HUbniHojVlg==
                        ) ; KSK; alg = ECDSAP256SHA256 ; key id = 5692
1 0 0 -
```

### What happened

The key's three files are named after the zone, the algorithm (`013`) and the tag:

- `.key` holds the public key as a DNSKEY record.
- `.private` holds the private key, readable only by `named`. It is the file to protect.
- `.state` is the key manager's notes: when the key was made, published and activated, the state
  of each of its records, and `PublishCDS`, the time BIND will start asking the parent for a DS.

The signed copy and its journal are `pyite.lab.zone.signed` and `.signed.jnl`.

The RRSIG reads as in the reading: it covers `A`, uses algorithm 13, has 3 labels and original TTL 60,
and was made by key 5692 of `pyite.lab.`. The window runs from 12:39:14 to 13:49:13. BIND starts it an
hour before the signing time, so a slow clock still accepts it. The window is 10 minutes after signing
plus that hour.

The DNSKEY has flags 257, with the Secure Entry Point (SEP) bit, because a CSK is also the key-signing key.
`1 0 0 -` is NSEC3 with SHA-1, no flags, no extra iterations and no salt.

And the Predict: no `ad` through `resolver`. A validator needs a chain from a trust anchor, and the
resolver has neither an anchor nor a DS for `pyite.lab` in `lab.`.

```quiz
question: "Which file on ns1 would let someone sign forged records for pyite.lab?"
choices:
  - text: "Kpyite.lab.+013+05692.key"
    why: "That is the public key; everyone can fetch the same data as the DNSKEY record."
  - text: "Kpyite.lab.+013+05692.private"
    correct: true
    why: "The private key makes signatures. Whoever holds it can sign anything for the zone, which is why NIST SP 800-81 Rev. 3 asks for strong protection of it."
  - text: "pyite.lab.zone.signed"
    why: "The signed zone holds signatures already made; they can't be reused for different data."
```

## Part 2 — Change the zone and check the result

In this Part you add a mail server to the zone, the way an administrator would on any day, and check
that the whole zone is still signed.

```show
title: A changed record gets a new signature
text: Simulated. The administrator edits the unsigned zone file; BIND signs the change itself.
simulate:
  - caption: The zone file gains mail.pyite.lab and an MX record, with a higher serial. rndc reload tells named about it.
    ports: {ns1:eth1: {text: "serial 2", tone: info}}
  - caption: named reads the change, signs the new RRsets with key 5692 and rebuilds the NSEC3 chain to include the new name. The signed serial is BIND's own.
  - caption: The new name now comes with its own RRSIG.
    send:
      - {path: [client, resolver, attacker, sw1, ns1], label: "A? mail +do", color: "#1c7ed6"}
      - {path: [ns1, sw1, attacker, resolver, client], label: "mail A + RRSIG", color: "#2b8a3e", at: 2.2, pdu: {proto: DNS answer, Answer: "mail A 10.0.0.25", RRSIG: "A 13 3 60, key 5692"}}
```

**Predict.** You edit the unsigned file, not the signed one. Does anything have to be signed by hand?

**Task 2.** Add `mail.pyite.lab` at `10.0.0.25` as the zone's mail server, with a Mail Exchanger (MX) record.
The serial is the third field of the Start of Authority (SOA) record. Raise the serial so
`named` sees the change, then reload the zone:

```bash on:ns1
cat > /var/bind/pyite.lab.zone <<'ZONE'
$TTL 60
@     SOA ns1 admin 2 3600 600 86400 60
@     NS  ns1
@     MX  10 mail
ns1   A   10.0.0.4
www   A   10.0.0.80
mail  A   10.0.0.25
ZONE
rndc reload pyite.lab
```

Then copy the whole signed zone from `ns1` with a zone transfer (`axfr`), and check it with
`dnssec-verify`:

```bash on:ns1
dig +onesoa axfr pyite.lab @127.0.0.1 > /tmp/pyite.lab.axfr
dnssec-verify -o pyite.lab /tmp/pyite.lab.axfr
dnssec-verify -z -o pyite.lab /tmp/pyite.lab.axfr
```

- `-o pyite.lab` names the zone's origin.
- `-z` tells `dnssec-verify` to accept a key-signing key that also signs the zone, as a CSK does.
  Without it, it expects a separate zone-signing key and fails.

```text
The zone is not fully signed for the following algorithms:
 ECDSAP256SHA256
DNSSEC completeness test failed.

Verifying the zone using the following algorithms:
- ECDSAP256SHA256
Zone fully signed:
Algorithm: ECDSAP256SHA256: KSKs: 1 active, 0 stand-by, 0 revoked
                            ZSKs: 0 active, 0 stand-by, 0 revoked
```

### What happened

The transfer holds 26 records of these types:

| Count | Type | Why |
|---|---|---|
| 3 | A | ns1, www, mail |
| 1 | DNSKEY | the CSK |
| 1 | MX | the new mail server |
| 1 | NS, 1 SOA | as before |
| 4 | NSEC3 | one per name that exists (the apex, ns1, www, mail) |
| 1 | NSEC3PARAM | the NSEC3 settings at the apex |
| 13 | RRSIG | one per RRset, NSEC3 records included |
| 1 | TYPE65534 | BIND's own record of signing progress |

TYPE65534 is the private record type BIND uses to note how far signing has got (`sig-signing-type` in
BIND's reference manual, 65534 by default). Validators ignore it.

`dnssec-verify` checks every signature and that every name is covered by the NSEC3 chain. The first run
fails only because it expected a ZSK; `-z` accepts the CSK, and the zone is fully signed. The answer to
the Predict: nothing was signed by hand.

```quiz
question: "Why does the zone have 4 NSEC3 records when it has 4 names (the apex, ns1, www, mail)?"
choices:
  - text: "One per name: each NSEC3 links the hash of one name to the next hash, closing a loop"
    correct: true
    why: "The chain has one link per name that exists. A question for a missing name falls between two hashes, and the record covering that gap proves it doesn't exist."
  - text: "One per record type in the zone"
    why: "The types at a name are listed inside its NSEC3 record, not given their own."
  - text: "Because the policy asked for 4 iterations"
    why: "The policy asked for 0 extra iterations; `1 0 0 -` shows it."
```

## Summary

- You signed pyite.lab by giving BIND a policy. BIND made the key, signed every record set and built
  the NSEC3 chain by itself.
- With inline signing you keep editing the ordinary zone file. BIND writes and serves a signed copy,
  and signs each change when you reload.
- A combined signing key does both jobs, so its DNSKEY carries the flags of a key-signing key.
- Validity limits how long an old answer can be replayed. Refresh is the time you have to repair a
  broken signer, and jitter keeps the signatures from all expiring together.
- You proved the zone complete with a zone transfer and a verification tool, which had to be told to
  accept a combined key.
- A signed zone whose parent has no DS doesn't validate yet. The resolver gave the right address,
  without the Authentic Data (AD) flag.
- Whoever holds the private key file can sign anything for the zone.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| DNSSEC policy | The block in BIND's configuration that says which keys, timers and NSEC3 settings a zone uses | The policy this lab uses |
| Key manager | The part of BIND that makes, publishes, uses and retires keys as the policy says | What a signer does |
| Inline signing | Keeping your zone file as you wrote it, and serving a signed copy beside it | What a signer does |
| Combined signing key (CSK) | One key that signs the key set and everything else | The policy this lab uses |
| Validity | How long each signature counts | The policy this lab uses |
| Refresh | How long before the end of its validity a signature is replaced | The policy this lab uses |
| Jitter | A spread in the end dates, so that signatures don't all expire at once | The policy this lab uses |
| Zone transfer | A copy of a whole zone, fetched from its server | Part 2 — Change the zone and check the result |
| Serial | The number in the zone's SOA record that you raise so that a change is noticed | Part 2 — Change the zone and check the result |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dnsmail-dnssec-sign
```

## Security lens

- Signing protects the data, not the server. Anyone who can change `pyite.lab.zone` on `ns1`, or
  read `Kpyite.lab.+013+05692.private`, can publish signed lies. Guard the signer like a certificate
  authority.
- A signed zone with no DS at its parent is no safer than an unsigned one: validators have no way to
  know it should be signed, so they accept forged answers as insecure. The next lab closes that gap.
- Signatures expire. Automatic signing removes the most common outage (a zone nobody re-signed), but
  only while `named` runs and its clock is right (NIST SP 800-81 Rev. 3 §3.8.7).

## Further consideration

1. The company's zone has 200 names, among them `vpn-staff` and `payroll-test`. Would you sign it
   with NSEC or NSEC3, and what would each let an outsider learn?
2. Why does BIND insist that `signatures-refresh` is well under `signatures-validity`? What happens
   to a resolver that cached a signature just before it expired?

## Reference

- [BIND 9.20 ARM: dnssec-policy](https://bind9.readthedocs.io/en/v9.20.30/reference.html#dnssec-policy-block-grammar): `keys`, `nsec3param`, the TTLs, delays and signature timers, and their defaults (Concepts, Part 1)
- [BIND 9.20 ARM: inline-signing](https://bind9.readthedocs.io/en/v9.20.30/reference.html#namedconf-statement-inline-signing): the signed copy beside the original (Concepts)
- [BIND 9.20: DNSSEC guide](https://bind9.readthedocs.io/en/v9.20.30/dnssec-guide.html): key states, `rndc dnssec -status`, the key files (Part 1)
- [BIND 9.20 ARM: sig-signing-type](https://bind9.readthedocs.io/en/v9.20.30/reference.html#namedconf-statement-sig-signing-type): the private record of signing state (Part 2)
- [dnssec-verify(1)](https://bind9.readthedocs.io/en/v9.20.30/manpages.html#dnssec-verify-dnssec-zone-verification-tool): `-o`, `-z` (Part 2)
- [RFC 4034](https://www.rfc-editor.org/rfc/rfc4034.html): §2 DNSKEY, §3 RRSIG (Part 1)
- [RFC 4035 §5.3.1](https://www.rfc-editor.org/rfc/rfc4035.html#section-5.3.1): the signature's validity window (Part 1)
- [RFC 5155](https://www.rfc-editor.org/rfc/rfc5155.html): NSEC3 and NSEC3PARAM (Parts 1 and 2)
- [RFC 9276 §3.1](https://www.rfc-editor.org/rfc/rfc9276.html#section-3.1): iterations 0, no salt (Concepts)
- [RFC 9904](https://www.rfc-editor.org/rfc/rfc9904.html): algorithm 13 recommended for signing (Concepts)
- [NIST SP 800-81 Rev. 3](https://csrc.nist.gov/pubs/sp/800/81/r3/final): §3.7.1 TTLs, §3.8.7 time (Concepts, Security lens)
- [RFC 4033 §3.1](https://www.rfc-editor.org/rfc/rfc4033.html#section-3.1): the key belongs to the zone, not to its servers; private keys offline when practical (Concepts)
- [RFC 6781 §4.4](https://www.rfc-editor.org/rfc/rfc6781.html#section-4.4): signature validity, the refresh period, jitter and low TTLs (Concepts)
- [IANA: The root zone is now signed](https://www.iana.org/news/2010/root-zone-now-signed) (15 July 2010): the signed root (Introduction)
- [NIST SP 800-81 Rev. 3](https://csrc.nist.gov/pubs/sp/800/81/r3/final) (March 2026): §3.8 Table 1 algorithms and §3.8.1 protected private keys (Introduction)
