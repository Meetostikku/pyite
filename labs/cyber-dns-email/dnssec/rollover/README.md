# Roll the keys, and the outage nobody planned

## Introduction

**What this lab does.** Every DNS Security Extensions (DNSSEC) key is replaced sooner or later, and
every signature expires. A key change is called a *rollover*, and it has to happen while resolvers all
over the world still hold the old key in their caches. `dnsmail-reading-dnssec` explained the usual
methods; this lab runs two of them on the chain that `dnsmail-dnssec-chain` built, and then shows what
happens to a signed zone when nobody signs it again in time.

**Where it came from.** Rollovers are hard enough that the operators' guide gives them a section of
their own ([Request for Comments (RFC) 6781 §4.1](https://www.rfc-editor.org/rfc/rfc6781.html#section-4.1)).
The root's own key-signing key (KSK) shows how slowly a change goes at the top. For the 2018 root
rollover, the new key was made on 27 October 2016; the roll was postponed in September 2017 and took
place on 11 October 2018 ([Internet Corporation for Assigned Names and Numbers (ICANN): 2018 root
zone KSK rollover](https://www.icann.org/resources/pages/ksk-rollover-2018-en)). The next key, KSK-2024, began
signing the root zone on 11 October 2026 ([ICANN: root zone KSK
rollover](https://www.icann.org/resources/pages/ksk-rollover)).

**Where this lab fits.** This is the last lab of the `dnssec` series, after `dnsmail-dnssec-sign`,
`dnsmail-dnssec-chain` and `dnsmail-dnssec-bogus`. It changes a zone-signing key one level up and a
combined key that the parent has to follow, and ends with a monitor for signatures that are about to
expire.

## Before you start

- `dnsmail-dnssec-chain`: the DNS Security Extensions (DNSSEC) chain from the root to `pyite.lab`, and
  how a Delegation Signer (DS) record is made and published.
- `dnsmail-reading-dnssec`: pre-publication and double-KSK rollovers, and Child DS (CDS) records.
- A cache keeps a record until its time to live runs out. Every wait in this lab comes from that.

## Scenario

Keys don't last for ever. The National Institute of Standards and Technology (NIST) Special
Publication (SP) 800-81 Rev. 3 §3.8.1 suggests a lifetime of one to three years, and a leaked key must
go at once. This lab changes two keys while `client` keeps validating:

- `lab.`'s zone-signing key (ZSK), which nobody outside the zone notices.
- `pyite.lab`'s combined signing key (CSK), which its parent must follow. `ns1` publishes a CDS record
  for the new key, and a small script on `tld` plays the registry that copies it into a DS.

Then the root's offline signer turns out not to have run for a month. You'll see what that does to
every lookup, fix it, and write the monitor that would have warned you.

| Node | Role | Address |
|---|---|---|
| `client` | the laptop | `192.168.1.10/24` |
| `resolver` | Unbound, validating and strict | `192.168.1.53`, uplink `10.0.1.53/24` |
| `root` | the lab root, signed with `root-sign` | `10.0.0.2` |
| `tld` | `lab.`, a key-signing key (KSK) and a ZSK; `cds-sync` | `10.0.0.3` |
| `ns1` | `pyite.lab`, one CSK | `10.0.0.4` |

The lab's timers make a roll take minutes. With BIND's defaults the same steps take days.

## Concepts for this lab

### How BIND's key manager waits

A roll is a series of waits for the DNS Public Key (DNSKEY) records and Resource Record Signatures
(RRSIG) to spread. Each lasts until every cache in the world has dropped the data it is
replacing. BIND tracks each of a key's records through four states, the ones `rndc dnssec -status`
prints:

| State | Means |
|---|---|
| `hidden` | not published anywhere |
| `rumoured` | published, but some caches may not have it yet |
| `omnipresent` | every cache that matters has it |
| `unretentive` | withdrawn, but some caches may still hold it |

A record moves from `rumoured` to `omnipresent` once its time to live (TTL) has passed, plus the
`zone-propagation-delay` and the `publish-safety` or `retire-safety` margins. For a key's DS the
parent's TTL counts (`parent-ds-ttl`, `parent-propagation-delay`). In the lab all of them add up to
about a minute. BIND's defaults are hours: a DNSKEY TTL of 1 hour, a parent DS TTL of 1 day.

BIND looks at its keys every minute in this lab (`dnssec-loadkeys-interval 1`; the default is 60
minutes), so each step happens within a minute of its time.

The reason for all this waiting is that a signature and the key that checks it travel separately. A
resolver may have fetched yesterday's key set and today's signature, or the reverse, and both mixtures
must work.

For a ZSK, the rule behind every method is the same: a validator that has a signature in its cache must
also be able to get the key that checks it ([Request for Comments (RFC) 7583 §2.1](https://www.rfc-editor.org/rfc/rfc7583.html#section-2.1)). Waiting longer than needed only slows the
rollover. Not waiting long enough breaks the zone for resolvers that still hold the old half.

### Who has to act

| Key | Method | Who acts |
|---|---|---|
| ZSK | pre-publication (RFC 6781 §4.1.1.1) | the zone only |
| KSK, or a CSK | double-KSK (RFC 7583 §3.3.1) | the zone, then the parent changes the DS |

For the parent's part, RFC 7344 defines CDS and Child DNSKEY (CDNSKEY): the child publishes, at its apex and signed,
the DS it wants. A parent that supports it polls for the record and, if it validates from the DS
already published, copies it. RFC 8078 adds a delete request, `CDS 0 0 0 00`, for a zone that stops
signing. BIND publishes CDS and CDNSKEY records for a key when its DS should go to the parent.

The two methods in the table were chosen for different reasons. For a ZSK, signing everything twice
would be the simplest and fastest, but it enlarges the zone and every answer. Pre-publication takes more
steps and keeps both small ([RFC 7583 §2.1](https://www.rfc-editor.org/rfc/rfc7583.html#section-2.1)). For a
KSK the parent is the slow part, and double-KSK needs it only once. The alternative, double-DS, keeps
the key set smaller and needs the parent twice ([RFC 7583
§2.2](https://www.rfc-editor.org/rfc/rfc7583.html#section-2.2)).

CDS itself was invented because people avoided the job. The exchange with the parent was usually manual,
needed up to two interactions for each change, and its "annoyance factor" kept operators from changing
keys, or made them skip a step ([RFC 7344 §1](https://www.rfc-editor.org/rfc/rfc7344.html#section-1)). The
delete request answers a different fear. Some operators of the Domain Name System (DNS) gave the lack of
a way to turn DNSSEC off as a reason for not turning it on ([RFC 8078
§1.2](https://www.rfc-editor.org/rfc/rfc8078.html#section-1.2)).

`parental-agents { 10.0.0.3; }` on `ns1`'s zone, set in `dnsmail-dnssec-sign`, tells BIND where to
look for the DS itself. When it finds the new DS there, it moves the key's `ds` state on and can retire
the old key.

## Part 1 — Roll lab.'s zone-signing key

In this Part `tld` replaces its ZSK by pre-publication. The card shows the roll as a key timeline: it
happens inside `tld`, and the only traffic is the answers resolvers already get.

```show
title: tld's ZSK, pre-published
text: The new ZSK is published first, signs second, and the old one leaves last. The times are from rndc dnssec -status on tld.
simplifies: Three of each key's state lines; the waits between columns are minutes here, hours or days in a real zone.
scene:
  type: lanes
  from: "dnsmail-dnssec-rollover README run, rndc dnssec -status lab on tld (BIND 9)"
  lanes: [{k38406: 38406 (KSK)}, {z54840: old 54840 (ZSK)}, {z25550: new 25550 (ZSK)}]
  slots: [{t0: "13:39:40"}, {t1: "13:41:30 roll asked"}, {t2: "13:42:45"}, {t3: "13:46:00"}]
simulate:
  - caption: Before Task 1. The key-signing key (KSK) 38406 signs lab.'s set of keys (DNSKEY RRset); the zone-signing key (ZSK) 54840 has signed everything else since 13:39:40.
    pins: {now: t0}
    mark: {k38406.t0: {text: signs the key set, tone: ok}, z54840.t0: {text: signs the zone, tone: ok}}
  - caption: Task 1 asks for a roll of 54840. BIND makes ZSK 25550 and publishes it at once (BIND's dnskey state is rumoured). It signs nothing yet.
    pins: {now: t1}
    mark: {k38406.t1: {text: signs the key set, tone: ok}, z54840.t1: {text: "signs; on its way out", tone: warn}, z25550.t1: {text: published only, tone: info}}
  - caption: 75 s later the new DNSKEY RRset is in every cache, so 25550 takes over signing and 54840 retires. 54840 stays published, so old signatures still check.
    pins: {now: t2}
    mark: {k38406.t2: {text: signs the key set, tone: ok}, z54840.t2: {text: "published, retired", tone: muted}, z25550.t2: {text: signs the zone, tone: ok}}
  - caption: A later status set 54840's removal for 13:46:00, when its last signatures have left the caches. The KSK, and the DS at the root, never changed.
    pins: {now: t3}
    mark: {k38406.t3: {text: signs the key set, tone: ok}, z54840.t3: {text: removed, tone: muted}, z25550.t3: {text: signs the zone, tone: ok}}
```

**Predict.** During the roll, `lab.` publishes three keys. Will `client`'s lookups lose `ad` at any
point?

**Task 1.** On `tld`, find the ZSK's key tag and ask for a roll:

```bash on:tld
rndc dnssec -status lab
rndc dnssec -rollover -key 54840 lab
rndc dnssec -status lab
ls /var/bind/keys
```

Use your own ZSK's tag in place of `54840`. `-rollover -key <tag>` asks the key manager to replace that
key now; it makes the successor, and the policy's waits do the rest.

```text
key: 25550 (ECDSAP256SHA256), ZSK
  published:      yes - since Fri Dec 18 13:41:30 2026
  zone signing:   yes - since Fri Dec 18 13:42:45 2026
  - dnskey:         rumoured
  - zone rrsig:     rumoured

key: 54840 (ECDSAP256SHA256), ZSK
  published:      yes - since Fri Dec 18 13:39:40 2026
  zone signing:   yes - since Fri Dec 18 13:39:40 2026

  Key will retire on Fri Dec 18 13:42:45 2026
  - goal:           hidden
  - dnskey:         omnipresent
  - zone rrsig:     omnipresent

Klab.+013+25550.key  Klab.+013+38406.key  Klab.+013+54840.key   (and their .private and .state)
```

### What happened

The new key 25550 was published at once, with a future start for signing, 75 seconds later. That gap is
the wait for its DNSKEY record to become omnipresent. The old key's `goal` turned to `hidden`: it would
stop signing at 13:42:45, and a later status scheduled its removal for 13:46:00. In between, both keys were
published and the old signatures could still be checked.

`client` never lost `ad`: the Predict's answer. Every signature a resolver held could be checked with a
key it already had. The KSK, and so the DS at the root, didn't change.

```quiz
question: "Why does BIND publish the new ZSK 75 seconds before signing with it?"
choices:
  - text: "So that every resolver has the new key before it meets a signature made with it"
    correct: true
    why: "A resolver holding the old DNSKEY RRset in its cache couldn't check a signature by an unknown key; pre-publication waits out that cache."
  - text: "Because ECDSA keys need time to be generated"
    why: "Generating the key took milliseconds; the gap is the policy's TTLs and margins."
  - text: "Because the root must first publish a DS for the new ZSK"
    why: "A DS points at the KSK. A ZSK roll never involves the parent."
```

## Part 2 — Roll pyite.lab's key, and tell the parent

In this Part `ns1` replaces its CSK. Because the DS in `lab.` points at it, the parent has to follow.
This card is live on the resolver's uplink once you run `dig` for the CDS on `client`.

```show
title: The CSK roll and the parent's DS
text: Live on resolver's uplink when you ask for pyite.lab's CDS from client. The CDS is signed by both the old and the new key.
live: {link: "resolver:eth2", filter: DNS, label: "DNS", color: "#1c7ed6"}
simulate:
  - caption: Task 2 asks for a roll of CSK 5692. BIND publishes CSK 14016 beside it. The old key still signs the DNSKEY RRset, so the DS in lab. still validates.
    ports: {ns1:eth1: {text: "DNSKEY: 5692 14016", tone: info}}
  - caption: About 75 s later BIND replaces the CDS. It now asks for a DS for 14016, and it is signed by both keys.
    send:
      - {path: [client, resolver, attacker, sw1, ns1], label: "CDS? pyite.lab", color: "#1c7ed6"}
      - {path: [ns1, sw1, attacker, resolver, client], label: "CDS 14016 13 2 + 2 RRSIGs", color: "#2b8a3e", at: 2.2, pdu: {proto: DNS answer, Answer: "pyite.lab CDS 14016 13 2 CC11…", RRSIG: "by 5692 and by 14016"}}
  - caption: cds-sync on tld fetches the CDS, checks it against the DS lab. publishes now (5692), and only then writes the DS for 14016.
    send:
      - {path: [tld, sw1, ns1], label: "CDS? (validated)", color: "#1c7ed6"}
    ports: {tld:eth1: {text: "DS 14016", tone: ok}}
  - caption: In the end BIND on ns1 sees the new DS at its parental agent, and the old key 5692 is retired and removed.
    send:
      - {path: [ns1, sw1, tld], label: "DS? pyite.lab", color: "#1c7ed6"}
    ports: {ns1:eth1: {text: "DNSKEY: 14016", tone: ok}}
```

```show
title: The CSK roll and the parent's DS, as a timeline
text: pyite.lab's combined signing key (CSK) replaced, and the DS in lab. following it, with the times ns1 reported.
simplifies: "The README's run: its first roll, 5692 to 14016. The times are from rndc dnssec -status on ns1; cds-sync's run printed no time, so it has none. The waits are minutes here."
scene:
  type: lanes
  from: "dnsmail-dnssec-rollover README run, rndc dnssec -status pyite.lab on ns1, cds-sync on tld"
  lanes: [{c5692: old 5692 (CSK)}, {c14016: new 14016 (CSK)}, {ds: "lab.'s DS"}]
  slots: [{s0: before}, {s1: "13:41:41 roll asked"}, {s2: "13:42:56 new key signs"}, {s3: cds-sync on tld}, {s4: "13:46:11 old key gone"}]
simulate:
  - caption: Before Task 2. CSK 5692 signs everything in pyite.lab, and the key hash (DS) in lab. points at it.
    pins: {now: s0}
    mark: {c5692.s0: {text: signs everything, tone: ok}, ds.s0: {text: points at 5692, tone: ok}}
  - caption: Task 2 asks for the roll. BIND publishes CSK 14016 at once, and it signs the key set from the start, so the CDS (the request to the parent) carries both keys' signatures.
    pins: {now: s1}
    mark: {c5692.s1: {text: signs everything, tone: ok}, c14016.s1: {text: signs the key set, tone: info}, ds.s1: {text: points at 5692, tone: ok}}
  - caption: 75 s later 14016 signs the zone too, and 5692 retires. The CDS now asks for a DS for 14016. The DS in lab. still points at 5692, which is why 5692's signature on the CDS matters.
    pins: {now: s2}
    mark: {c5692.s2: {text: retired, tone: muted}, c14016.s2: {text: signs everything, tone: ok}, ds.s2: {text: points at 5692, tone: warn}}
  - caption: cds-sync on tld validates the CDS from the DS lab. publishes now, then writes the DS for 14016.
    pins: {now: s3}
    mark: {c5692.s3: {text: retired, tone: muted}, c14016.s3: {text: signs everything, tone: ok}, ds.s3: {text: points at 14016, tone: ok}}
  - caption: BIND on ns1 sees the new DS at the parent (its ds state for 5692 is unretentive), and removes 5692 at 13:46:11.
    pins: {now: s4}
    mark: {c5692.s4: {text: removed, tone: muted}, c14016.s4: {text: signs everything, tone: ok}, ds.s4: {text: points at 14016, tone: ok}}
```

**Predict.** `cds-sync` accepts a CDS only if it validates from the DS `lab.` publishes now. Which of
the CDS record's two signatures makes that possible?

**Task 2.** On `ns1`, first check that BIND has seen the current key's DS at the parent: its `ds:` line
must not say `hidden`. Then roll the CSK, and wait until the CDS changes:

```bash on:ns1
rndc dnssec -status pyite.lab
rndc dnssec -rollover -key 5692 pyite.lab
dig +short pyite.lab CDS @127.0.0.1
```

Use your own CSK's tag in place of `5692`.

Repeat the last `dig` every 15 seconds or so until it shows the new key's tag, about 75 seconds. Then
look at it from `client`, and run the registry's part on `tld`:

```bash on:client
dig +dnssec pyite.lab CDS @10.0.0.4
```

```bash on:tld
cds-sync pyite.lab 10.0.0.4
```

```text
pyite.lab.  60 IN CDS    38771 13 2 CC1B8A9EA367ED6614971BFC00B7F53CE873F66115BF7A0067961A2E 71CE40F6
pyite.lab.  60 IN RRSIG  CDS 13 2 60 20261218135831 20261218124831 14016 pyite.lab. nRLvdhnaRSlH...
pyite.lab.  60 IN RRSIG  CDS 13 2 60 20261218135831 20261218124831 38771 pyite.lab. FmmUswdK6jWt...

cds-sync: DS for pyite.lab was: 14016 13 2 CC1162E99F436F4F45BCFBD7E9DBE3B1445A36EE2C625025CFF9BC4CABF82064
cds-sync: DS for pyite.lab now: 38771 13 2 CC1B8A9EA367ED6614971BFC00B7F53CE873F66115BF7A0067961A2E71CE40F6
```

(This output is from a second roll, from 14016 to 38771, in the same run; the first went from 5692 to
14016.) `cds-sync` is about 30 lines of shell on `tld` (`cat /usr/local/bin/cds-sync`):

- It turns the DS that `lab.` publishes now into a trust anchor for `delv`.
- It asks `delv` for `pyite.lab`'s CDS from `ns1`, and refuses unless `delv` says `fully validated`.
- It replaces the DS lines for `pyite.lab` in `lab.zone`, raises the serial and runs `rndc reload lab`.
- It skips a delete request (`0 0 0`), which would remove the DS.

Then watch the old key go:

```bash on:ns1
rndc dnssec -status pyite.lab
```

```text
key: 5692 (ECDSAP256SHA256), CSK
  zone signing:   no
  Key is retired, will be removed on Fri Dec 18 13:46:11 2026
  - ds:             unretentive

key: 14016 (ECDSAP256SHA256), CSK
  published:      yes - since Fri Dec 18 13:41:41 2026
  key signing:    yes - since Fri Dec 18 13:41:41 2026
  zone signing:   yes - since Fri Dec 18 13:42:56 2026
  - ds:             rumoured
```

### What happened

During the roll the CDS was signed twice: by the old key, which the parent's current DS trusts, and by
the new one. The old key's signature is what lets `cds-sync` validate the request: the Predict's answer.
A CDS signed only by an unknown key would ask the parent to trust a stranger.

A real parent has three rules to apply, and ignores the record if any of them fails. The CDS must sit at
the top of the child zone. It must be signed by a key that is in both the current key set and the
current DS. And acting on it must not break the delegation ([RFC 7344
§4.1](https://www.rfc-editor.org/rfc/rfc7344.html#section-4.1)). The effect of the third is a safety net for honest
mistakes: a perfectly signed request for a key that isn't published yet would take the zone down.

The rules can't tell the owner from a thief who holds the current key. Automation makes a good change
easy, and it does the same for a bad one ([RFC 7344
§9](https://www.rfc-editor.org/rfc/rfc7344.html#section-9)).

When BIND saw the new DS at `tld`, the old key's `ds` went to `unretentive`, and the old key was removed
about five minutes after the roll began. In this run BIND also made a third key, 9135, and removed it in
the same second without publishing it.

The check before the roll matters. In an early run of this lab the zone had no `parental-agents`, so
BIND had never seen a DS for the old key, its `ds:` line said `hidden`, and the roll removed the old key
at once. The DS in `lab.` pointed at nothing, and `pyite.lab` turned bogus until the DS was fixed.

```quiz
question: "A registry receives a CDS for example.lab signed only by a key that no DS in its zone points at. What should it do?"
choices:
  - text: "Accept it: the child published it at its own apex"
    why: "Anyone who can answer for the child's name on the path could publish that. Without a validated signature, the request proves nothing."
  - text: "Ignore it, and keep the current DS"
    correct: true
    why: "RFC 7344 has the parent act on CDS only when it validates from the existing DS; otherwise the DS would move to an attacker's key."
  - text: "Remove the DS, because the zone is now inconsistent"
    why: "Removal needs the explicit delete request (RFC 8078), and that too must be validly signed."
```

## Part 3 — The signer that stopped

In this Part you live through the outage an offline signer invites, and write a check that would have
warned you.

```show
title: Signatures that expired
text: Simulated. The root's signatures ended yesterday; every lookup under the root fails, though every server answers.
simulate:
  - caption: The Tests entry Outage drill re-signs the root as if it had last been signed 31 days ago. Its signatures ran out yesterday.
    ports: {root:eth1: {text: "RRSIG expired", tone: bad}}
  - caption: client asks for www.pyite.lab. The resolver fetches the root's keys; their signature is out of date, and so the whole chain is bogus.
    send:
      - {path: [client, resolver], label: "A? www.pyite.lab", color: "#1c7ed6"}
      - {path: [resolver, attacker, sw1, root], label: "DNSKEY? .", color: "#1c7ed6", at: 0.8}
      - {path: [root, sw1, attacker, resolver], label: "DNSKEY + expired RRSIG", color: "#c92a2a", at: 2.4}
  - caption: Every name in the lab now fails with SERVFAIL. ns1, tld and root are all up and answering.
    send:
      - {from: resolver, to: client, label: "SERVFAIL", color: "#c92a2a"}
  - caption: After Task 3, sig-expiry on resolver reads each zone's SOA signature and raises an alert for any zone with less than 5 minutes left. root-sign fixes it.
    ports: {resolver:eth1: {text: "ALERT .", tone: warn}}
```

Run **Outage drill: the root's signer stopped a month ago** in **Tests**, wait 15 seconds, then on
`client`:

```bash on:client
dig www.pyite.lab
dig +cd +dnssec SOA .
```

```text
;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, id: 5172
.    10 IN RRSIG SOA 8 0 3600 20261217134257 20261117134257 2253 . Q83cdwti475T...
```

The resolver's log says why:

```text
info: validation failure <www.pyite.lab. A IN>: signature expired from 10.0.0.2 for trust anchor . while building chain of trust
```

**Predict.** Which zone's signatures would you watch to catch this a week before it happened, and how
much warning would you want?

**Task 3.** On `resolver`, write `/usr/local/bin/sig-expiry`. It asks each zone's own server for its
Start of Authority (SOA) record with signatures, reads the RRSIG's expiration and inception, and prints an alert for any
zone whose signature is not valid now or ends in less than the given number of seconds:

```bash on:resolver
cat > /usr/local/bin/sig-expiry <<'SCRIPT'
#!/bin/sh
# sig-expiry [SECONDS]: each zone's SOA signature, asked of its own server, must be valid now and
# for at least SECONDS more (default 300). Exit 1, and say which zone, if not.
min=${1:-300}; now=$(date -u +%s); rc=0
for z in .@10.0.0.2 lab.@10.0.0.3 pyite.lab.@10.0.0.4; do
  name=${z%@*}; srv=${z#*@}
  sig=$(dig +dnssec +norec +noall +answer SOA "$name" @"$srv" | awk '$4 == "RRSIG" && $5 == "SOA" {print $9, $10; exit}')
  if [ -z "$sig" ]; then echo "ALERT $name: no signature from $srv"; rc=1; continue; fi
  set -- $sig
  exp=$(date -u -D %Y%m%d%H%M%S -d "$1" +%s); inc=$(date -u -D %Y%m%d%H%M%S -d "$2" +%s)
  left=$((exp - now))
  if [ $inc -gt $now ] || [ $left -lt $min ]; then
    echo "ALERT $name: signature valid $2 to $1, $left s left"; rc=1
  else
    echo "ok    $name: signature valid to $1, $left s left"
  fi
done
exit $rc
SCRIPT
chmod +x /usr/local/bin/sig-expiry
sig-expiry 300
```

- `+noall +answer` keeps only the answer section; in it, field 4 is the type, field 5 the type covered.
- Fields 9 and 10 of an RRSIG are its expiration and inception, as `YYYYMMDDHHMMSS` in Coordinated Universal Time (UTC).
- `date -u -D %Y%m%d%H%M%S -d ... +%s` is BusyBox `date`: `-D` gives the input format, and `+%s`
  prints seconds since 1970, so the times can be subtracted.

Then sign the root again on `root`, let the resolver forget the failure, and check:

```bash on:root
root-sign
```

```bash on:resolver
unbound-control -c /etc/unbound/unbound.conf flush_bogus
sig-expiry 300
```

```text
ALERT .: signature valid 20261117134316 to 20261217134316, -86403 s left
ok    lab.: signature valid to 20261218135256, 577 s left
ok    pyite.lab.: signature valid to 20261218135312, 593 s left

root zone signed: 6 signatures, valid until 2027-01-17 13:43:19 UTC

ok    .: signature valid to 20270117134319, 2591997 s left
ok    lab.: signature valid to 20261218135256, 574 s left
ok    pyite.lab.: signature valid to 20261218135312, 590 s left
```

```show
title: The outage and the monitor, in the terminal
text: What client, resolver and root printed in the Part 3 run, from the failure to the fix.
simplifies: dig's output is cut to the status and the root's SOA signature; the commands ran on three nodes.
scene: {type: terminal, host: "client, resolver, root", prompt: "#", from: "dnsmail-dnssec-rollover README run, Part 3 (BIND, Unbound, ldns)"}
simulate:
  - caption: On client, after the drill. Every server answers, and every name fails.
    run:
      cmd: dig www.pyite.lab
      out: ";; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, id: 5172"
      hl: {SERVFAIL: bad}
  - caption: With checking disabled, the root's SOA signature shows why. Its window ran from 17 Nov to 17 Dec, and today is 18 Dec.
    run:
      cmd: dig +cd +dnssec SOA .
      out: ".    10 IN RRSIG SOA 8 0 3600 20261217134257 20261117134257 2253 . Q83cdwti475T..."
      hl: {"20261217134257": bad}
  - caption: On resolver, the log (its one line about this question shown) names the reason and where it failed, at the trust anchor itself.
    run:
      cmd: tail -20 /var/log/unbound.log
      out: |
        info: validation failure <www.pyite.lab. A IN>: signature expired from 10.0.0.2
          for trust anchor . while building chain of trust
      hl: {"signature expired": bad}
  - caption: The monitor from Task 3 reads each zone's SOA signature from its own server. It alerts on the root.
    run:
      cmd: sig-expiry 300
      out: |
        ALERT .: signature valid 20261117134316 to 20261217134316, -86403 s left
        ok    lab.: signature valid to 20261218135256, 577 s left
        ok    pyite.lab.: signature valid to 20261218135312, 593 s left
      hl: {"ALERT .": bad, "577 s left": ok}
  - caption: On root, the zone is signed again, valid for a month.
    run:
      cmd: root-sign
      out: "root zone signed: 6 signatures, valid until 2027-01-17 13:43:19 UTC"
      hl: {"2027-01-17 13:43:19 UTC": ok}
  - caption: After flush_bogus, the monitor finds every zone valid. lab. and pyite.lab always show under 600 s, because BIND re-signs them every few minutes.
    run:
      cmd: sig-expiry 300
      out: |
        ok    .: signature valid to 20270117134319, 2591997 s left
        ok    lab.: signature valid to 20261218135256, 574 s left
        ok    pyite.lab.: signature valid to 20261218135312, 590 s left
      hl: {"2591997 s left": ok}
```

### What happened

Every server stayed up and answered, yet every name failed. An expired signature is no proof at all
(RFC 4035 §5.3.1), and the root's DS chain says the data must be signed. That is why expired signatures
are the outage DNSSEC operators fear most.

Before DNSSEC, a forgotten zone just went on working, because DNS time was always relative: keep this
for so many seconds. Signatures brought in the calendar ([RFC 6781
§4.4](https://www.rfc-editor.org/rfc/rfc6781.html#section-4.4)). A zone nobody touches now breaks on a fixed
date. Resolvers that don't validate keep getting answers while the others fail ([RFC 6781
§4.4.1](https://www.rfc-editor.org/rfc/rfc6781.html#section-4.4.1)), so the outage can look as if it affected
only some people.

The monitor caught it from outside, the way a resolver sees the zone. `lab.` and `pyite.lab` show under
600 seconds left all the time: BIND re-signs them every few minutes with the lab's timers, so with 300
seconds the alert fires only if BIND stops.

For the Predict: watch every zone you sign, and especially
anything signed by hand. Set the threshold well above the time a person needs to fix the signer, nights and weekends included.
NIST SP 800-81 Rev. 3 §3.8.2 suggests five to seven days of validity for the signatures over the DNSKEY
RRset, so a few days' warning is all there is to work with.

The same thinking sets the signer's own margin. The operators' guide suggests replacing signatures a few
days before they end, so that a fault on a Friday evening still leaves valid signatures on Monday: they
should survive "at least a (long) weekend" ([RFC 6781
§4.4.1](https://www.rfc-editor.org/rfc/rfc6781.html#section-4.4.1)). An alert is useful only if it comes
inside that margin, after the signer should have acted and before the signatures run out.

`flush_bogus` empties Unbound's cache of data it found bogus, so the next lookup asks again rather than
waiting out `val-bogus-ttl`.

```quiz
question: "BIND re-signs pyite.lab automatically. Why is it still worth monitoring its signature expiry?"
choices:
  - text: "Automatic signing only works while named runs, its clock is right and it can write its files"
    correct: true
    why: "A stopped server, a full disk or a wrong clock all stop re-signing silently; the monitor sees the result from outside."
  - text: "BIND's signatures expire faster than ldns's"
    why: "The validity is whatever the policy says; here it is shorter only because the lab shrinks it."
  - text: "It isn't; only offline-signed zones need it"
    why: "Signers fail too. The monitor checks the effect, whatever the cause."
```

## Summary

- You rolled two keys while lookups went on validating, and then repaired an outage that no attacker
  had caused.
- Every roll is a series of waits. A resolver that holds a signature must always be able to get the
  key that checks it.
- A zone-signing key can be replaced by the zone alone. A key that the parent's DS points at can't:
  the parent has to follow.
- A CDS record asks the parent for a new DS. The parent acts only if the request is signed by a key
  that its current DS already trusts.
- The signer must see the new DS at the parent before it withdraws the old key. Otherwise the DS
  points at nothing and the zone is bogus.
- When signatures expire, every server still answers and every validating lookup fails.
- You wrote a monitor that reads each zone's signature from outside. Set its threshold above the
  time a person needs to fix the signer, weekends included.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Pre-publication | Publish the new key, wait for caches, sign with it, then remove the old one | Who has to act |
| Double-KSK | Publish both keys and sign the key set with both while the parent changes the DS | Who has to act |
| Omnipresent | BIND's state for a record that every cache that matters has | How BIND's key manager waits |
| Unretentive | BIND's state for a record that is withdrawn, but may still be in some caches | How BIND's key manager waits |
| CDS | The record in which a child publishes the DS it wants | Who has to act |
| Parental agent | The server BIND asks to see which DS the parent publishes | Who has to act |
| Expiration date | The calendar time after which a signature proves nothing | Part 3 — The signer that stopped |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dnsmail-dnssec-rollover
```

The old keys' removal takes several minutes, so the checks look for the new keys and the parent's DS,
not for the old keys' disappearance.

## Security lens

- A KSK or CSK roll is the riskiest routine change in DNSSEC: the parent must follow, and if the old
  key leaves too early the zone is bogus for every validator. Let the signer confirm the DS
  (`parental-agents`, or `rndc dnssec -checkds`) before it withdraws anything.
- CDS automation is safe only because the parent validates the request from the DS it already holds.
  A parent that accepts unsigned CDS lets anyone on the path move a zone's trust.
- Monitor signature expiry from outside, for every zone you sign, with an alert days ahead. The
  outage in Part 3 needs no attacker at all.

## Further consideration

1. `pyite.lab`'s private key leaks today. Which steps of Part 2 would you take, and in what order,
   if you had to stop the stolen key from being trusted as soon as possible? What limits how fast that
   can be?
2. The company's real parent is a registry that doesn't read CDS records. What would replace
   `cds-sync`, and what would you check before telling BIND the DS has changed
   (`rndc dnssec -checkds published`)?

## Reference

- [BIND 9.20: DNSSEC guide](https://bind9.readthedocs.io/en/v9.20.30/dnssec-guide.html): key states, rollovers, CDS, `parental-agents` (Concepts, Parts 1–2)
- [BIND 9.20 ARM: rndc](https://bind9.readthedocs.io/en/v9.20.30/manpages.html#rndc-name-server-control-utility): `dnssec -status`, `-rollover -key`, `-checkds` (Parts 1–2)
- [BIND 9.20 ARM: dnssec-loadkeys-interval](https://bind9.readthedocs.io/en/v9.20.30/reference.html#namedconf-statement-dnssec-loadkeys-interval): how often keys are checked (Concepts)
- [BIND 9.20 ARM: dnssec-policy](https://bind9.readthedocs.io/en/v9.20.30/reference.html#dnssec-policy-block-grammar): TTLs, delays and safeties, and their defaults (Concepts)
- [RFC 6781 §4.1](https://www.rfc-editor.org/rfc/rfc6781.html#section-4.1): pre-publish ZSK and KSK rollovers (Introduction, Concepts, Part 1)
- [RFC 7583 §3](https://www.rfc-editor.org/rfc/rfc7583.html#section-3): rollover timelines, double-KSK (Concepts, Part 2)
- [RFC 7344](https://www.rfc-editor.org/rfc/rfc7344.html): CDS and CDNSKEY, and what the parent must check (Part 2)
- [RFC 8078](https://www.rfc-editor.org/rfc/rfc8078.html): §4 the delete request (Concepts, Part 2)
- [RFC 4035 §5.3.1](https://www.rfc-editor.org/rfc/rfc4035.html#section-5.3.1): expired signatures fail (Part 3)
- [delv(1)](https://bind9.readthedocs.io/en/v9.20.30/manpages.html#delv-dns-lookup-and-validation-utility): `-a`, `+root` (Part 2, `cds-sync`)
- [unbound-control(8)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound-control.html): `flush_bogus` (Part 3)
- [BusyBox date](https://busybox.net/downloads/BusyBox.html#date): `-D` input format (Part 3)
- [NIST SP 800-81 Rev. 3](https://csrc.nist.gov/pubs/sp/800/81/r3/final): §3.8.1 key lifetimes, §3.8.2 validity periods (Scenario, Part 3)
- [RFC 7583 §2](https://www.rfc-editor.org/rfc/rfc7583.html#section-2): what each rollover method costs (Concepts)
- [RFC 6781 §4.4](https://www.rfc-editor.org/rfc/rfc6781.html#section-4.4): absolute time in DNSSEC, the refresh period, and what non-validating resolvers see (Part 3)
- [ICANN: 2018 root zone KSK rollover](https://www.icann.org/resources/pages/ksk-rollover-2018-en): the new key generated on 27 October 2016, the postponement in September 2017, the rollover on 11 October 2018 (Introduction)
- [ICANN: Root zone KSK rollover](https://www.icann.org/resources/pages/ksk-rollover): KSK-2024 signing the root zone since 11 October 2026 (Introduction)
