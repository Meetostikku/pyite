# Link the chain to the root

## Introduction

**What this lab does.** A signed zone proves nothing on its own: its key vouches only for itself.
`dnsmail-dnssec-sign` signed `pyite.lab` with the DNS Security Extensions (DNSSEC), and
`dnsmail-reading-dnssec` explained how each parent zone vouches for its child with a Delegation Signer
(DS) record, up to one key the validator already trusts, its *trust anchor*. This lab builds that chain
from `pyite.lab` up to a root of its own.

**Where it came from.** The DS record was not in the first DNSSEC standards. It was added in December
2003 to replace an earlier way of linking parent and child; Concepts below says what it replaced
([Request for Comments (RFC) 3658](https://www.rfc-editor.org/rfc/rfc3658.html)). And for years the chain had no single top: until
the real root was signed in July 2010, a validator needed an anchor for each signed top-level domain.
The fold "From many trust anchors to one" in `dnsmail-reading-dnssec` tells that story. Today a
validator starts from the root's anchor, which IANA, the Internet Assigned Numbers Authority, publishes
([IANA: DNSSEC trust anchors](https://www.iana.org/dnssec/files)).

**Where this lab fits.** This is the second lab of the `dnssec` series, after `dnsmail-dnssec-sign`.
When it ends, `client` sees its first validated answer. `dnsmail-dnssec-bogus` then sends a forged
answer at the validator, and `dnsmail-dnssec-rollover` changes keys at both levels.

## Before you start

- `dnsmail-dnssec-sign`: `pyite.lab` is signed on `ns1` with a combined signing key (CSK).
- `dnsmail-reading-dnssec`: the Delegation Signer (DS) record, key-signing and zone-signing keys, and
  how a validator walks up the chain.
- The lab before this one also taught the zone file, its serial and reloading a zone, which you use again here.

## Scenario

`pyite.lab` is signed, but nobody can tell. A validator that meets its DNS Public Key (DNSKEY) has
no reason to believe it: the key vouches only for itself. In this lab you build the chain above it.
`tld` signs `lab.` and publishes a DS for `pyite.lab`. The lab's `root` publishes a DS for `lab.` and
is signed again, offline, with ldns. Then `resolver` and `client` get the root's key as their trust
anchor, and `client` sees the `ad` flag for the first time.

| Node | Role | Address |
|---|---|---|
| `client` | the laptop; its resolver is `resolver` | `192.168.1.10/24` |
| `resolver` | Unbound, validating, still in permissive mode | `192.168.1.53`, uplink `10.0.1.53/24` |
| `attacker` | the provider's router (quiet in this lab) | `10.0.1.1`, `10.0.0.1/24` |
| `root` | the lab root (NSD), signed with ldns-signzone, keys of algorithm 8 | `10.0.0.2` |
| `tld` | `lab.` on BIND | `10.0.0.3` |
| `ns1` | `pyite.lab` on BIND, signed | `10.0.0.4` |
| `web` | `www.pyite.lab` | `10.0.0.80` |

Key tags below are from one run; yours will differ.

## Concepts for this lab

### Three zones, three ways to sign

The chain has three links, and each is signed differently on purpose:

| Zone | Signed by | Keys | Why this way |
|---|---|---|---|
| `pyite.lab.` | BIND on `ns1`, automatically | one CSK, algorithm 13 | the modern default: one key, small Elliptic Curve Digital Signature Algorithm (ECDSA) signatures |
| `lab.` | BIND on `tld`, automatically | a key-signing key (KSK) and a zone-signing key (ZSK), algorithm 13 | the classic split: the ZSK can change without the parent |
| `.` | `ldns-signzone` on `root`, by hand | a KSK and a ZSK, algorithm 8 (Rivest-Shamir-Adleman (RSA) with SHA-256, 2048 bits) | like the real root: an offline signer and RSA keys |

The National Institute of Standards and Technology (NIST) Special Publication (SP) 800-81 Rev. 3
§3.8.1 lists algorithm 8 with keys of at least 2048 bits beside 13, 14, 15 and 16. Request for
Comments (RFC) 9904 recommends 8, 13 and 15 for signing.

### Making a DS

A DS is a digest of the child's key-signing key. Anyone can compute it from the published DNSKEY with
`dnssec-dsfromkey`:

```text
dig +noall +answer pyite.lab DNSKEY @10.0.0.4 | dnssec-dsfromkey -2 -f - pyite.lab
pyite.lab. IN DS 5692 13 2 26F78426CC935C58AA430084F66E3F4F667D501B1AAECC79461508352E27E20A
```

- `-2` asks for digest type 2, SHA-256. RFC 9904 §4 says SHA-1 (type 1) must not be used for a
  delegation.
- `-f -` reads the keys from standard input instead of a key file.
- The last argument is the zone name.

The output is ready to paste into the parent zone. In real life the child sends it to its registrar,
or publishes it as a Child DS (CDS) record for the parent to pick up (`dnsmail-dnssec-rollover`).
Here the parent's administrator is you.

The record looks like a detail, but it is the second attempt of the DNS Security Extensions (DNSSEC). At
first the parent had to sign the child's own key set, so each key change sent keys up and signatures
back down between two organizations. The DS replaced that in 2003. The child reports only the key that
signs its key set, and manages the rest alone ([RFC 3658
§2.1](https://www.rfc-editor.org/rfc/rfc3658.html#section-2.1)). You can see the result in this lab: tld
never needs to know how ns1 runs its zone, only one digest.

There is a cost in the other direction. The parent now holds a statement about a key it doesn't control.
If the child changes that key and the DS stays behind, nothing on either server looks wrong, and only
validators notice.

### NSD and ldns: signing offline

NSD only serves zones; it never signs (its documentation says to sign with an external tool). The
`root` node has `/usr/local/bin/root-sign`, a short script around `ldns-signzone`:

```text
ldns-signzone -o . -i <now - 1 h> -e <now + 30 days> -f root.zone.signed root.zone <KSK> <ZSK>
nsd-control -c /etc/nsd/nsd.conf reload .
```

- `-o .` is the zone's origin.
- `-i` and `-e` give the inception and expiration of every signature.
- `-f` names the output file. The last arguments are the two key files, made with `ldns-keygen`.
- With no `-n`, `ldns-signzone` uses Next Secure (NSEC) records, as the real root does.
- `nsd-control reload .` makes NSD load the new signed file.

The signatures last 30 days, and nothing signs them again unless someone runs `root-sign`. That is
the price of an offline signer; `dnsmail-dnssec-rollover` makes you pay it.

Why would anyone accept that price? Keys on a server connected to the network run a relatively high risk
of theft, and keys kept offline a low one, but keeping them offline costs operational flexibility ([RFC
6781 §3.1](https://www.rfc-editor.org/rfc/rfc6781.html#section-3.1)). How the trade comes out depends on how often a zone changes and how much its owner has to lose.
Splitting the keys is the middle course the guide describes: the key-signing key can be kept offline, on
a smartcard in a safe for example, while the zone-signing key stays at hand for daily changes.

### What each link can and can't vouch for

A chain of signatures always raises the question of who else could forge one. Compare it with the web,
where any certificate authority a browser trusts can issue a certificate for any name. In DNSSEC the
keys of a zone can be vouched for only by its parent, so a dishonest or careless signer can harm the
names below it and no others ([RFC 6698 §1.1](https://www.rfc-editor.org/rfc/rfc6698.html#section-1.1)).
Here, tld could lie about pyite.lab, but not about a zone under another top-level domain.

The other side of that coin is that you can't choose your signers. The root and your top-level domain
are in every chain you have. If either fails, no other authority can stand in for it.

## Part 1 — Sign lab. and publish the DS for pyite.lab

In this Part `tld` signs its zone with two keys and vouches for `ns1`'s key. Everything happens on the
servers' side of the network, so this card is simulated.

```show
title: tld vouches for ns1's key
text: Simulated. The DS for pyite.lab is made from ns1's DNSKEY and published, signed, in lab.
simulate:
  - caption: tld fetches pyite.lab's DNSKEY from ns1 and computes the SHA-256 digest of key 5692.
    send:
      - {path: [tld, sw1, ns1], label: "DNSKEY? pyite.lab", color: "#1c7ed6"}
      - {path: [ns1, sw1, tld], label: "DNSKEY 257 (5692)", color: "#2b8a3e", at: 1.4}
  - caption: The DS goes into lab.'s zone file beside the delegation. BIND signs lab. with KSK 38406 (DNSKEY RRset) and ZSK 54840 (everything else, the DS included).
    ports: {tld:eth1: {text: "lab. signed", tone: ok}}
  - caption: A question for pyite.lab's DS now gets the digest and the parent's signature over it.
    send:
      - {path: [client, resolver, attacker, sw1, tld], label: "DS? pyite.lab +do", color: "#1c7ed6"}
      - {path: [tld, sw1, attacker, resolver, client], label: "DS 5692 13 2 + RRSIG (54840)", color: "#2b8a3e", at: 2.2, pdu: {proto: DNS answer, Answer: "pyite.lab DS 5692 13 2 26F7…", RRSIG: "DS 13 2 60, key 54840"}}
```

**Predict.** The DS for `pyite.lab` lives in `lab.`. Which of `tld`'s two keys signs it?

**Task 1.** On `tld`, give `lab.` a policy with a KSK and a ZSK, add the DS for `pyite.lab` to the
zone, raise the serial and load it:

```bash on:tld
cat > /etc/bind/policy.conf <<'CONF'
dnssec-policy "tld" {
  keys {
    ksk lifetime unlimited algorithm ecdsap256sha256;
    zsk lifetime unlimited algorithm ecdsap256sha256;
  };
  nsec3param iterations 0 optout no salt-length 0;
  dnskey-ttl 60; max-zone-ttl 60;
  zone-propagation-delay 5; publish-safety 10; retire-safety 10;
  parent-ds-ttl 60; parent-propagation-delay 10;
  signatures-validity 10m; signatures-validity-dnskey 10m;
  signatures-refresh 8m; signatures-jitter 1m;
};
CONF
cat > /etc/bind/zones.conf <<'CONF'
zone "lab" {
  type primary;
  file "/var/bind/lab.zone";
  dnssec-policy "tld";
  inline-signing yes;
  key-directory "/var/bind/keys";
};
CONF
dig +noall +answer pyite.lab DNSKEY @10.0.0.4 | dnssec-dsfromkey -2 -f - pyite.lab >> /var/bind/lab.zone
sed -i 's/admin.tld.lab. 1 /admin.tld.lab. 2 /' /var/bind/lab.zone
rndc reconfig
rndc reload lab
```

The `sed` line raises the serial, the first number after the administrator's address in the Start of
Authority (SOA) record, from 1 to 2. Then look at what a resolver would get:

```bash on:client
dig +multiline lab DNSKEY @10.0.0.3
dig +dnssec pyite.lab DS @10.0.0.3
```

```text
lab.   60 IN DNSKEY 257 3 13 ( ... ) ; KSK; alg = ECDSAP256SHA256 ; key id = 38406
lab.   60 IN DNSKEY 256 3 13 ( ... ) ; ZSK; alg = ECDSAP256SHA256 ; key id = 54840

pyite.lab.  60 IN DS     5692 13 2 26F78426CC935C58AA430084F66E3F4F667D501B1AAECC7946150835 2E27E20A
pyite.lab.  60 IN RRSIG  DS 13 2 60 20261218134939 20261218123940 54840 lab. PN7kXp7untSMrWDp...
```

### What happened

`lab.` now has two keys. Flags 257 mark the KSK and 256 the ZSK. The Resource Record Signature (RRSIG)
over the DS was made by key 54840, the ZSK: a DS is an ordinary record of the parent zone. The KSK signs
only `lab.`'s own DNSKEY RRset. That is the answer to the Predict.

The DS digest matches what `dnssec-dsfromkey` printed, split into two groups by `dig` for display.
`rndc dnssec -status lab` on `tld` shows `ds: hidden` for the new KSK: the root doesn't vouch for it
yet.

```quiz
question: "ns1 changes its CSK and nobody updates lab.'s zone file. What breaks?"
choices:
  - text: "Nothing, because tld's ZSK still signs the old DS"
    why: "The signature is valid, but the DS now points at a key ns1 no longer uses."
  - text: "Validation of pyite.lab: the DS in lab. points at a key that is gone, so its answers become bogus"
    correct: true
    why: "A validator must find a DNSKEY matching the DS. When none matches, the chain is broken and pyite.lab's answers fail."
  - text: "Validation of lab., because its ZSK signed a DS that no longer matches"
    why: "lab.'s own data is still correctly signed; only the link down to pyite.lab breaks."
```

## Part 2 — Sign the root

In this Part the root publishes a DS for `lab.` and is signed again, by hand.

```show
title: The root vouches for lab.
text: Simulated. root adds the DS for tld's KSK and runs ldns-signzone again.
simulate:
  - caption: root fetches lab.'s DNSKEY RRset from tld and computes the DS of the KSK 38406.
    send:
      - {path: [root, sw1, tld], label: "DNSKEY? lab", color: "#1c7ed6"}
      - {path: [tld, sw1, root], label: "DNSKEY 257 (38406) 256 (54840)", color: "#2b8a3e", at: 1.4}
  - caption: The DS goes into root.zone, and root-sign signs the whole zone with the RSA keys 7342 (KSK) and 2253 (ZSK), then reloads NSD.
    ports: {root:eth1: {text: "re-signed", tone: ok}}
  - caption: A question for lab.'s DS at the root gets the digest, signed by the root's ZSK.
    send:
      - {path: [client, resolver, attacker, sw1, root], label: "DS? lab +do", color: "#1c7ed6"}
      - {path: [root, sw1, attacker, resolver, client], label: "DS 38406 13 2 + RRSIG (2253)", color: "#2b8a3e", at: 2.2, pdu: {proto: DNS answer, Answer: "lab DS 38406 13 2 31C9…", RRSIG: "DS 8 1 3600, key 2253"}}
```

**Predict.** The root's signature over the DS is much longer than `tld`'s. Why?

**Task 2.** On `root`, append the DS for `tld`'s key-signing key to `/etc/nsd/root.zone`, then sign
the zone again:

```bash on:root
dig +noall +answer lab DNSKEY @10.0.0.3 | dnssec-dsfromkey -2 -f - lab >> /etc/nsd/root.zone
root-sign
dig +dnssec lab DS @10.0.0.2
dig +dnssec nope. @10.0.0.2
```

`dnssec-dsfromkey` prints a DS only for keys with the Secure Entry Point (SEP) flag, so the ZSK is left
out.

```text
root zone signed: 6 signatures, valid until 2027-01-17 13:39:48 UTC
lab.   3600 IN DS     38406 13 2 31C9829010C6009E9A4BC0C89264BCE77138439042E7884C605ADBFE 8784408A
lab.   3600 IN RRSIG  DS 8 1 3600 20270117133948 20261218123948 2253 . XWc6KWgjd8mfB6ARK7CQZDu385...
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN
.       300 IN NSEC   lab. NS SOA RRSIG NSEC DNSKEY
lab.    300 IN NSEC   . NS DS RRSIG NSEC
```

### What happened

The root's RRSIG has algorithm 8, and its signature is 256 bytes: an RSA signature is as long as its
2048-bit key. The ECDSA signatures of `lab.` and `pyite.lab` are 64 bytes. That is the answer to the
Predict, and one reason RFC 9904 and NIST prefer the elliptic-curve algorithms for new zones.

The question for `nope.` shows the root's NSEC chain. The record at `.` says the next name is `lab.`,
and the one at `lab.` wraps around to `.`. Together they prove nothing else exists, and they list the
whole zone. For a root that publishes its delegations anyway, that's fine.

`root-sign` reported 6 signatures, one per signed RRset: the root's SOA, its name server (NS) and
DNSKEY RRsets, the DS for `lab.` and the two NSEC records. The NS record for `lab.` and the address of
`a.root.lab` belong to the delegation, and the root doesn't sign them. Nothing will sign the root again
for 30 days.

## Part 3 — Give the validators a trust anchor

In this Part `resolver` and `client` learn the root's key, and the whole chain can be checked. After
Task 3 this card is live on the resolver's uplink: run `dig` on `client` and watch the resolver ask
for keys and DS records.

```show
title: resolver validates www.pyite.lab from the root down
text: Live on resolver's uplink after Task 3. Run dig www.pyite.lab on client; the resolver's cache lasts 10 s, so wait between tries.
live: {link: "resolver:eth2", filter: DNS, label: "DNS", color: "#1c7ed6"}
simulate:
  - caption: client asks resolver. Its cache is empty, so the resolver walks down from the root, asking for each zone's DNSKEY and DS on the way.
    send:
      - {path: [client, resolver], label: "A? www.pyite.lab", color: "#1c7ed6"}
      - {path: [resolver, attacker, sw1, root], label: "DNSKEY? . / DS? lab", color: "#1c7ed6", at: 0.8}
      - {path: [resolver, attacker, sw1, tld], label: "DNSKEY? lab / DS? pyite.lab", color: "#1c7ed6", at: 1.6}
      - {path: [resolver, attacker, sw1, ns1], label: "DNSKEY? pyite.lab / A? www", color: "#1c7ed6", at: 2.4}
  - caption: Each answer comes back with its RRSIG. The root's key 7342 matches the trust anchor, and every step down checks out.
    send:
      - {path: [ns1, sw1, attacker, resolver], label: "www A + RRSIG", color: "#2b8a3e"}
  - caption: In the end the resolver answers client with the ad flag. delv on client checks the same chain itself.
    send:
      - {path: [resolver, client], label: "www A 10.0.0.80 (ad)", color: "#2b8a3e", pdu: {proto: DNS answer, Flags: "qr rd ra ad", Answer: "www A 10.0.0.80"}}
```

```show
title: The resolver's questions, in the order it sent them
text: Every DNS message on resolver's uplink for one dig from client with an empty cache, as tcpdump printed it.
simplifies: One query the resolver sent alongside, a key-tag signal to the root (NULL? _ta-5135), is left out; the referrals' records are summed up in the labels.
scene:
  type: ladder
  from: "dnsmail-dnssec-chain, fresh run (all tasks solved), tcpdump on resolver eth2"
  parties: [{client: client}, {resolver: "resolver (Unbound)"}, {root: "root (.)"}, {tld: "tld (lab.)"}, {ns1: "ns1 (pyite.lab.)"}]
simulate:
  - caption: client asks for www.pyite.lab with DNSSEC records. The cache was just emptied, so the resolver starts at the root, by asking the root for its own NS set (priming).
    send:
      - {from: client, to: resolver, label: "address of www? (A, +dnssec)"}
      - {from: resolver, to: root, label: "who serves the root? (NS? .)", at: 0.6}
      - {from: root, to: resolver, label: "a.root.lab. + signature (NS, RRSIG)", at: 1.2}
  - caption: It asks the root for the full name. The root refers it to lab., with three records in the authority section. A referral ("ask them instead") in a signed zone carries the child's DS and its RRSIG (RFC 4035 §3.1.4).
    send:
      - {from: resolver, to: root, label: "address of www.pyite.lab? (A?)"}
      - {from: root, to: resolver, label: "ask lab. instead (referral, 3 RRs)", at: 0.8}
  - caption: tld refers it on to pyite.lab the same way, with pyite.lab's DS.
    send:
      - {from: resolver, to: tld, label: "address of www.pyite.lab? (A?)"}
      - {from: tld, to: resolver, label: "ask pyite.lab. instead (referral)", at: 0.8}
  - caption: ns1 answers authoritatively, with the address and its RRSIG.
    send:
      - {from: resolver, to: ns1, label: "address of www.pyite.lab? (A?)"}
      - {from: ns1, to: resolver, label: "10.0.0.80 + signature (A, RRSIG)", at: 0.8, pdu: {proto: DNS answer, Answer: "www A 10.0.0.80", RRSIG: "A 13 3 60, key 61267"}}
  - caption: Now the keys, from the top. The root's DNSKEY RRset holds its key-signing key (KSK) 20789, whose digest is the trust anchor in /etc/unbound/root.key.
    send:
      - {from: resolver, to: root, label: "the root's keys? (DNSKEY? .)"}
      - {from: root, to: resolver, label: "two keys + signature (DNSKEY, RRSIG)", at: 0.8}
    mark: {resolver: {text: "trusts root key 20789", tone: ok}}
  - caption: Then lab.'s keys (KSK 27501, ZSK 50343) and pyite.lab's combined key (CSK) 61267. Each set is checked against the DS that came with the referral above it.
    send:
      - {from: resolver, to: tld, label: "lab.'s keys? (DNSKEY? lab.)"}
      - {from: tld, to: resolver, label: "two keys + signature (DNSKEY, RRSIG)", at: 0.6}
      - {from: resolver, to: ns1, label: "pyite.lab's keys? (DNSKEY?)", at: 1.2}
      - {from: ns1, to: resolver, label: "one key + signature (DNSKEY, RRSIG)", at: 1.8}
  - caption: Every signature checked out, so the resolver answers client with the ad (authenticated data) flag. dig reported a query time of 14 ms.
    send:
      - {from: resolver, to: client, label: "10.0.0.80, checked (ad flag)", color: "#2b8a3e", pdu: {proto: DNS answer, Flags: "qr rd ra ad", Answer: "www A 10.0.0.80"}}
    mark: {resolver: {text: "proven: secure", tone: ok}}
```

**Predict.** Unbound and `delv` both need the root's key. Why not just fetch it from the root when
they start?

**Task 3.** On `resolver`, make a DS of the root's key-signing key and compare it with the one the
root operator publishes on its web page. Then give it to Unbound as its trust anchor:

```bash on:resolver
dig +noall +answer . DNSKEY @10.0.0.2 > /etc/unbound/root.dnskey
dnssec-dsfromkey -2 -f /etc/unbound/root.dnskey . > /etc/unbound/root.key
cat /etc/unbound/root.key
wget -qO- http://10.0.0.2/root-anchors.txt
cat > /etc/unbound/local.d/anchor.conf <<'CONF'
  trust-anchor-file: /etc/unbound/root.key
CONF
unbound-control -c /etc/unbound/unbound.conf reload
```

```text
. IN DS 7342 8 2 FCADC9282E051BEB4CD00CAF75F94C1780202D17448A74C4A79548CEB8A1EA1D
.	3600	IN	DS	7342 8 2 fcadc9282e051beb4cd00caf75f94c1780202d17448a74c4a79548ceb8a1ea1d
```

- `trust-anchor-file` takes DS or DNSKEY records in zone-file format.
- The file goes in `/etc/unbound/local.d/`, which the main `unbound.conf` includes.
- `unbound-control reload` rereads the configuration and empties the cache.

Then give `client` its own anchor for `delv`, the validating lookup tool that comes with BIND, in the
`trust-anchors` format BIND uses:

```bash on:client
mkdir -p /etc/delv
cat > /etc/delv/root.anchor <<'ANCHOR'
trust-anchors {
  . static-ds 7342 8 2 "FCADC9282E051BEB4CD00CAF75F94C1780202D17448A74C4A79548CEB8A1EA1D";
};
ANCHOR
dig www.pyite.lab
delv @192.168.1.53 -a /etc/delv/root.anchor www.pyite.lab A
delv @192.168.1.53 -a /etc/delv/root.anchor +vtrace www.pyite.lab A
```

Put your own root key tag and digest in it, from `/etc/unbound/root.key` on `resolver`.

- `static-ds` is a fixed DS-style anchor: key tag, algorithm, digest type, then the digest in quotes.
- `-a` points `delv` at the file instead of BIND's built-in root key.
- `@192.168.1.53` makes `delv` fetch through the resolver, but check every signature itself.
- `+vtrace` prints each validation step.

```text
;; flags: qr rd ra ad; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1
www.pyite.lab.   10 IN A 10.0.0.80

; fully validated
www.pyite.lab.   10 IN A      10.0.0.80
www.pyite.lab.   10 IN RRSIG  A 13 3 60 20261218134913 20261218123914 5692 pyite.lab. DypSdwtdm1Nj...

;; validating ./DNSKEY: verify rdataset (keyid=7342): success
;; validating ./DNSKEY: marking as secure (DS)
;; validating lab/DS: verify rdataset (keyid=2253): success
;; validating lab/DNSKEY: verify rdataset (keyid=38406): success
;; validating pyite.lab/DS: verify rdataset (keyid=54840): success
;; validating pyite.lab/DNSKEY: verify rdataset (keyid=5692): success
;; validating www.pyite.lab/A: verify rdataset (keyid=5692): success
```

### What happened

`ad` appears on `client`'s answer: the resolver checked the chain. The `+vtrace` lines (shortened above
to the checks) show the order:

- `delv` first fetches every record it needs, walking up from `www` to the root's DNSKEY.
- It then verifies downwards. The root's DNSKEY RRset is signed by 7342, and 7342 matches the anchor.
- The root's ZSK 2253 signed `lab.`'s DS, which matches `lab.`'s KSK 38406.
- `lab.`'s ZSK 54840 signed `pyite.lab`'s DS, which matches CSK 5692.
- 5692 signed the address.

The time to live (TTL) shows 10 because the lab's Unbound caps every cached record at 10 seconds (`cache-max-ttl`).

The Predict: a key fetched from the root proves nothing, because whoever answers the question picks
the key. The anchor has to come from somewhere else and be checked. In the lab that "somewhere else"
is the root's web page, which crosses the same path, so it is only a stand-in. For the real root,
IANA publishes the anchors over HTTP Secure (HTTPS), and RFC 5011 lets a validator follow later changes by itself
(NIST SP 800-81 Rev. 3 §4.2.5, §4.2.6).

```quiz
question: "Unbound here still runs with val-permissive-mode: yes. What does that change now that the chain validates?"
choices:
  - text: "Nothing visible: secure answers get ad either way; only answers that fail validation would still be handed out"
    correct: true
    why: "Permissive mode marks bogus data indeterminate instead of failing it (Unbound's documentation). Good answers are unaffected, which is why it's easy to forget it is on."
  - text: "Unbound doesn't set ad in permissive mode"
    why: "client just saw ad with permissive mode on."
  - text: "Unbound doesn't validate at all in permissive mode"
    why: "It validates and logs; it only declines to refuse what fails. The next lab shows the difference."
```

## Summary

- You linked three zones into one chain: the root vouches for lab., lab. vouches for pyite.lab, and
  pyite.lab signs its own records.
- A DS is a digest of the child's key-signing key. Anyone can compute it from the published key, and
  it counts because the parent publishes and signs it.
- With split keys, the zone-signing key signs the DS records and other data, and the key-signing key
  signs only the key set.
- You signed the root offline. Its private keys can stay off the network, but nothing renews the
  signatures unless somebody runs the signer again.
- A trust anchor has to come from somewhere other than the server it is meant to check. A key
  fetched from the root proves nothing by itself.
- With the anchor in place, the resolver set the Authentic Data (AD) flag for the first time, and
  delv checked the same chain on the laptop itself.
- A parent can lie about the names below it, and about no others.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| DS record | The parent's signed digest of a child's key | Making a DS |
| Key-signing key (KSK) | Signs a zone's own key set; the parent's DS points at it | Three zones, three ways to sign |
| Zone-signing key (ZSK) | Signs the rest of the zone, including the DS records for its children | Three zones, three ways to sign |
| Offline signer | A signer run by hand, away from the servers that answer | NSD and ldns: signing offline |
| Trust anchor | The key, or digest of a key, that a validator believes without proof | Part 3 — Give the validators a trust anchor |
| AD flag | The resolver's statement that it checked the whole chain | Part 3 — Give the validators a trust anchor |
| delv | BIND's lookup tool that validates by itself and prints each step | Part 3 — Give the validators a trust anchor |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dnsmail-dnssec-chain
```

## Security lens

- The trust anchor is the one thing a validator believes without proof. Whoever can change
  `/etc/unbound/root.key` can make the resolver accept a forged root; protect it like a password file.
- Every parent in the chain can sign lies for every name below it. A DS is a statement of trust in the
  child; the root and the top-level domain operators hold that power for everyone.
- An offline signer, like `root` here, keeps the private keys away from the network but must be run
  before the signatures expire. Put its expiry date in your monitoring (`dnsmail-dnssec-rollover`).

## Further consideration

1. The company also owns `pyite.example` at a registrar that accepts DS records only through a web
   form. What has to happen, and in what order, when `ns1` gets a new key?
2. `delv` checked every signature on `client` itself. When is that better than trusting the `ad` flag
   from `resolver`, and what would it cost to do it for every lookup?

## Reference

- [dnssec-dsfromkey(1)](https://bind9.readthedocs.io/en/v9.20.30/manpages.html#dnssec-dsfromkey-dnssec-ds-rr-generation-tool): `-2`, `-f` (Concepts, Parts 1–3)
- [delv(1)](https://bind9.readthedocs.io/en/v9.20.30/manpages.html#delv-dns-lookup-and-validation-utility): `-a`, `+vtrace`, `trust-anchors` with `static-ds` (Part 3)
- [BIND 9.20 ARM: trust-anchors](https://bind9.readthedocs.io/en/v9.20.30/reference.html#trust-anchors-block-grammar): the `static-ds` form (Part 3)
- [ldns-signzone(1)](https://manpages.debian.org/bookworm/ldnsutils/ldns-signzone.1.en.html): `-o`, `-i`, `-e`, `-f`, `-n` (Concepts, Part 2)
- [NSD documentation](https://nsd.docs.nlnetlabs.nl/en/latest/): NSD serves zones signed elsewhere (Concepts)
- [nsd-control(8)](https://nsd.docs.nlnetlabs.nl/en/latest/manpages/nsd-control.html): `reload` (Concepts)
- [unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): `trust-anchor-file`, `val-permissive-mode`, `cache-max-ttl`, `include` (Part 3)
- [unbound-control(8)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound-control.html): `reload` (Part 3)
- [RFC 4034 §5](https://www.rfc-editor.org/rfc/rfc4034.html#section-5): DS (Concepts)
- [RFC 4035 §5](https://www.rfc-editor.org/rfc/rfc4035.html#section-5): authenticating from a trust anchor down (Part 3)
- [RFC 9904](https://www.rfc-editor.org/rfc/rfc9904.html): §3 signing algorithms, §4 DS digest types (Concepts)
- [RFC 5011](https://www.rfc-editor.org/rfc/rfc5011.html): automated trust anchor updates (Part 3)
- [IANA: DNSSEC trust anchors](https://www.iana.org/dnssec/files): the real root's anchors (Introduction, Part 3)
- [NIST SP 800-81 Rev. 3](https://csrc.nist.gov/pubs/sp/800/81/r3/final): §3.8.1 algorithms and keys, §4.2.5–§4.2.6 trust anchors (Concepts, Part 3)
- O. Gudmundsson, [RFC 3658](https://www.rfc-editor.org/rfc/rfc3658.html), December 2003: the DS record and what it replaced (Introduction, Concepts)
- [RFC 6781 §3.1](https://www.rfc-editor.org/rfc/rfc6781.html#section-3.1): keys online and offline, and the split between KSK and ZSK (Concepts)
- [RFC 6698 §1.1](https://www.rfc-editor.org/rfc/rfc6698.html#section-1.1): DNSSEC's chain compared with certificate authorities (Concepts)
