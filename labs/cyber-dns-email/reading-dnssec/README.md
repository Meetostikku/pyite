# A chain of signatures from the root down

`dnsmail-primer` ended with one question DNS Security Extensions (DNSSEC) answer: *is this data what
the zone's owner signed?* This lesson shows how the answer is built. A zone signs its records with a
private key, publishes the matching public key, and its parent vouches for that key. Follow the
vouching up to a key you already trust, and you can check any answer below it without trusting the
servers or the network in between.

`basics-reading-dhcp-dns` explained the DNS header and its flags. Here three more of them matter: the
DO, AD and CD bits. You run everything this lesson describes in the `dnssec` series (`dnsmail-dnssec-sign`
to `dnsmail-dnssec-rollover`); the records below come from one run of it, so your key numbers will differ.

## Words this lesson uses

- **Resource record set** (RRset): all the records with the same name, class and type, such as the two
  addresses of `www`. DNSSEC signs whole RRsets, never single records.
- **Key pair**: a private key that only the signer keeps and a public key anyone may read. A signature
  made with the private key checks out only with the matching public key.
- **Zone apex**: the top name of a zone (`pyite.lab.` for the zone `pyite.lab`), where its keys live.
- **Validator**: the software that checks the signatures. It is usually the recursive resolver, but it can
  also be a program on the laptop itself, like `delv`.
- **Trust anchor**: a key, or a digest of one, that the validator is configured to believe. Everything
  else must be proved from it.

## The records

DNSSEC adds four kinds of record to a zone (RFC 4034). Each answers one question a validator asks.

### RRSIG: a signature over one RRset

*Who signed these records, with which key, and until when?* Every signed RRset comes with a Resource
Record Signature (RRSIG). Here is the one for `www.pyite.lab`'s address, as `dig +dnssec` prints it:

```text
www.pyite.lab.  60 IN A      10.0.0.80
www.pyite.lab.  60 IN RRSIG  A 13 3 60 20261218132445 20261218121446 31863 pyite.lab. UA5k4F1/NX1A...
```

```figure
type: header
title: The RRSIG for www.pyite.lab's address, field by field
note: "Layout from RFC 4034 §3.1. The signature is 64 bytes for algorithm 13."
fields:
  - {name: Type Covered, bits: 16, value: "A (1)", about: "the type of the RRset this signs"}
  - {name: Algorithm, bits: 8, value: 13, highlight: true, about: "ECDSA P-256 with SHA-256"}
  - {name: Labels, bits: 8, value: 3, about: "www, pyite, lab: lets a validator spot a wildcard answer"}
  - {name: Original TTL, bits: 32, value: 60, about: "the TTL as signed; caches count it down, the signature doesn't change"}
  - {name: Signature Expiration, bits: 32, value: "2026-12-18 13:24:45", highlight: true, about: "after this the signature is worthless"}
  - {name: Signature Inception, bits: 32, value: "2026-12-18 12:14:46", about: "before this too"}
  - {name: Key Tag, bits: 16, value: 31863, about: "a short number that says which DNSKEY to try"}
  - {name: "Signer's Name", bytes: var, value: "pyite.lab.", about: "the zone whose key signed"}
  - {name: Signature, bytes: var, about: "the signature itself, over the RRSIG fields and the RRset"}
```

Read the two dates first. They make a window: a validator accepts the signature only between them
(RFC 4035 §5.3.1). BIND started this window an hour before it signed, so a validator whose clock is a
little slow still accepts it, and ends it ten minutes later, because the lab shrinks every timer. A real
zone's signatures run for days or weeks (BIND's default is two weeks). When nobody signs again, the
zone doesn't stop answering: its answers stop *validating*. That is the outage `dnsmail-dnssec-rollover`
makes you live through.

### DNSKEY: the zone's public keys

*Which keys may sign for this zone?* The public keys sit at the apex as DNSKEY records:

```text
pyite.lab.  60 IN DNSKEY 257 3 13 (64 bytes of public key, in Base64) ; KSK; alg = ECDSAP256SHA256 ; key id = 31863
```

```figure
type: header
title: A DNSKEY record of pyite.lab
note: "Layout from RFC 4034 §2.1."
fields:
  - {name: Flags, bits: 16, value: 257, highlight: true, about: "256 = a zone key; +1 = the Secure Entry Point bit, a key-signing key"}
  - {name: Protocol, bits: 8, value: 3, about: "always 3 (RFC 4034 §2.1.2)"}
  - {name: Algorithm, bits: 8, value: 13, about: "ECDSA P-256 with SHA-256"}
  - {name: Public Key, bytes: var, about: "64 bytes for algorithm 13"}
```

The **flags** say what the key is for. Every DNSSEC key has the Zone Key bit (256). A key that also has
the Secure Entry Point (SEP) bit, flags 257, is the one the parent is meant to point at (RFC 4034
§2.1.1). The **key tag** (31863) isn't stored anywhere: it is a checksum of the record (RFC 4034
Appendix B), short enough to put in each RRSIG so the validator knows which key to try.

### DS: the parent's pointer to a child's key

*Does the parent vouch for this key?* A Delegation Signer (DS) record lives in the **parent** zone, next
to the delegation, and holds a digest of the child's key (RFC 4034 §5). It is signed by the parent's key,
so the vouching is itself checkable.

```text
pyite.lab.  60 IN DS  31863 13 2 B10A3046ED199B239A75F9721437DE1333DACAC6FCCBC26487B89558E6D7C274
```

```figure
type: header
title: The DS for pyite.lab, as the lab. zone publishes it
note: "Layout from RFC 4034 §5.1."
fields:
  - {name: Key Tag, bits: 16, value: 31863, about: "which of the child's keys this points at"}
  - {name: Algorithm, bits: 8, value: 13, about: "that key's algorithm"}
  - {name: Digest Type, bits: 8, value: 2, highlight: true, about: "2 = SHA-256"}
  - {name: Digest, bytes: 32, about: "SHA-256 of the child's name and its DNSKEY data"}
```

Why a digest and not the key itself? A digest is short and fixed in size, and the parent never has to
handle the child's key material, only check that it matches. Making one is a single command
(`dnssec-dsfromkey`), which you run in `dnsmail-dnssec-chain`.

### NSEC and NSEC3: proving a name does not exist

*How do you sign "there is no such name"?* You can't sign an answer that isn't there, and signing a
fresh "no" for every question would put the private key on every server. So the zone signs, in advance,
statements about the gaps between its names. A Next Secure (NSEC) record says "after `ns1.pyite.lab`
the next name is `www.pyite.lab`, and `ns1` has only these types" (RFC 4034 §4). A question for
`mail.pyite.lab` gets that signed NSEC back: there is nothing between `ns1` and `www`.

The side effect is that anyone can **walk** the zone: ask for the NSEC of each name and follow the
"next" pointers until they wrap around, and you have every name. NSEC3 (RFC 5155, March 2008) hashes the
names first, so the chain links hashes, not names:

```text
J40MMFDAH1BMAM30RVVO911U3KVAK0Q6.pyite.lab. 60 IN NSEC3 1 0 0 - T34D5DQO4BLP2UAFS4SSNU8ARKSA5JRI NS SOA MX RRSIG DNSKEY NSEC3PARAM TYPE65534
```

The fields after the type are the hash algorithm (1, SHA-1), the flags (0, no opt-out), the number of
*extra* hash iterations (0) and the salt (`-`, none). Then come the next hash in the chain and the
types at this name (`TYPE65534` is a private record BIND keeps about its signing). Hashing doesn't make walking impossible: an attacker can collect the hashes and
guess names offline. RFC 9276 (August 2022, BCP 236) therefore says to stop paying for extra protection
that doesn't work: an iterations count of 0 "MUST be used", and operators "SHOULD NOT use a salt" (§3.1).
Validators may treat zones with more iterations as insecure, or fail them (§3.2). NIST SP 800-81 Rev. 3
(March 2026) goes further: the more prudent approach is to use NSEC (§3.8.3).

<details class="deeper"><summary>Going deeper: walking an NSEC zone</summary>

The lab's root zone is signed with NSEC, like the real root. Ask for a name that isn't there and the
NSEC record in the answer names its neighbours:

```text
dig +dnssec +norec nope. @10.0.0.2
.   300 IN NSEC lab. NS SOA RRSIG NSEC DNSKEY
```

"After the apex `.` comes `lab.`." Repeat with the next name and you have the zone. For a root or a
top-level domain that publishes the list of its children anyway, walking reveals nothing; for a company
zone with names like `vpn-staff` it might.

</details>

## Keys and the chain of trust

### Two jobs, one or two keys

A zone's keys do two jobs. One key signs the zone's ordinary RRsets; it is the **zone-signing key**
(ZSK). Another signs only the DNSKEY RRset, and it is the one the parent's DS points at: the
**key-signing key** (KSK). Splitting them was the classic design (RFC 6781 §3.1): the ZSK can be smaller and
changed often without bothering the parent, while the KSK is changed rarely, because each change means a
new DS at the parent.

A **combined signing key** (CSK) does both jobs at once. With modern elliptic-curve keys the size
argument for splitting is mostly gone, and BIND's built-in default policy is one CSK with algorithm 13.
The lab uses both, so you see both: `ns1` signs `pyite.lab` with a CSK, `tld` signs `lab.` with a KSK
and a ZSK, and the lab's root, like the real one, has a KSK and a ZSK with RSA.

| Zone | Keys | Who signs what |
|---|---|---|
| `.` (root) | KSK 41347, ZSK 5353, algorithm 8 | the KSK signs the DNSKEY RRset; the ZSK signs the rest, including the DS for `lab.` |
| `lab.` | KSK 59366, ZSK 51750, algorithm 13 | the same split; the ZSK signs the DS for `pyite.lab` |
| `pyite.lab.` | CSK 31863, algorithm 13 | one key signs everything |

### Walking up the chain

The validator gets an answer for `www.pyite.lab`, signed by key 31863 of `pyite.lab`. It doesn't know that
key. So it asks for `pyite.lab`'s DNSKEY RRset, checks it is signed by a key in it, and then asks the
*parent* for the DS. The DS is signed by `lab.`'s ZSK, so it asks for `lab.`'s keys, and so on, until it
reaches a key that matches its trust anchor. Step through it:

```show
title: The validator walks up from www.pyite.lab to the root
text: Step through each question a validating resolver asks, and what it checks with each answer.
simplifies: Each question is sent once and answered at once; a real resolver caches each key and DS for its TTL, so most lookups need only the last step. Key tags are from one run of the lab.
stage:
  nodes:
    resolver: {at: [40, 140], label: "resolver (anchor 41347)", kind: server}
    root: {at: [300, 30], label: "root (.)", kind: server}
    tld: {at: [420, 140], label: "tld (lab.)", kind: server}
    ns1: {at: [300, 250], label: "ns1 (pyite.lab.)", kind: server}
  links:
    - resolver-root
    - resolver-tld
    - resolver-ns1
tables:
  "resolver: proved so far":
    columns: [record, signed by, status]
    rows: []
simulate:
  - caption: The resolver gets www.pyite.lab's address with an RRSIG by key 31863 of pyite.lab. It can't check it yet, because it doesn't know that key.
    send:
      - from: ns1
        to: resolver
        label: "www A + RRSIG (key 31863)"
        color: "#c2255c"
        pdu: {proto: DNS answer, Answer: "www.pyite.lab A 10.0.0.80", RRSIG: "A 13, key 31863, pyite.lab."}
    tables: {"resolver: proved so far": {set: [["www A", "31863 (pyite.lab)", "waiting"]]}}
  - caption: It asks ns1 for pyite.lab's DNSKEY RRset. Key 31863 is in it and signed it, but anyone could make a key that signs itself.
    send:
      - {from: resolver, to: ns1, label: "DNSKEY? pyite.lab", color: "#1c7ed6"}
      - {from: ns1, to: resolver, label: "DNSKEY 257 (31863) + RRSIG", color: "#c2255c", at: 0.7}
    tables: {"resolver: proved so far": {set: [["pyite.lab DNSKEY", "31863 (itself)", "waiting"]]}}
  - caption: So it asks the parent, lab., for the DS of pyite.lab. The DS holds the digest of key 31863 and is signed by lab.'s zone-signing key 51750.
    send:
      - {from: resolver, to: tld, label: "DS? pyite.lab", color: "#1c7ed6"}
      - {from: tld, to: resolver, label: "DS 31863 13 2 B10A… + RRSIG (51750)", color: "#c2255c", at: 0.7}
    tables: {"resolver: proved so far": {set: [["pyite.lab DS", "51750 (lab.)", "waiting"]]}}
  - caption: It asks tld for lab.'s DNSKEY RRset (KSK 59366 and ZSK 51750, signed by the KSK), then asks the root for the DS of lab., which points at 59366 and is signed by the root's ZSK.
    send:
      - {from: resolver, to: tld, label: "DNSKEY? lab", color: "#1c7ed6"}
      - {from: resolver, to: root, label: "DS? lab", color: "#1c7ed6", at: 0.7}
    tables: {"resolver: proved so far": {set: [["lab DNSKEY", "59366 (itself)", "waiting"], ["lab DS", "5353 (root)", "waiting"]]}}
  - caption: Last, it asks for the root's DNSKEY RRset. Its key-signing key 41347 hashes to exactly the DS the resolver was configured with. That key is proved.
    send:
      - {from: resolver, to: root, label: "DNSKEY? .", color: "#1c7ed6"}
      - {from: root, to: resolver, label: "DNSKEY 257 (41347) 256 (5353)", color: "#2b8a3e", at: 0.7}
    tables: {"resolver: proved so far": {set: [[". DNSKEY", "41347 = anchor", secure]]}}
  - caption: Now it checks downwards. Each proved key proves the next signature, and each DS proves the next zone's key-signing key.
    tables: {"resolver: proved so far": {set: [["lab DS", "5353 (root)", secure], ["lab DNSKEY", "59366 (itself)", secure], ["pyite.lab DS", "51750 (lab.)", secure], ["pyite.lab DNSKEY", "31863 (itself)", secure]]}}
  - caption: In the end the address is proved too. The resolver answers client with the ad flag set, meaning "I checked this".
    send:
      - {from: ns1, to: resolver, label: "www A (proved)", color: "#2b8a3e"}
    tables: {"resolver: proved so far": {set: [["www A", "31863 (pyite.lab)", secure]]}}
```

`delv +vtrace` prints this walk line by line, which you read in `dnsmail-dnssec-chain`. Notice what the
validator never had to trust: the servers, the network between, or the resolver's cache. A forged
record anywhere on the way breaks a signature, and the walk stops.

### Where the first key comes from

The chain has to end somewhere. The validator's **trust anchor** is configured by hand: for the real
Internet it is the root's key-signing key, which the Internet Assigned Numbers Authority (IANA) publishes.
NIST SP
800-81 Rev. 3 says the root key should be the trust anchor (§4.2.5, Table 2), because one key then covers
every signed name below it.

A trust anchor must change when its key changes. RFC 5011 lets a validator learn the next root key
from the current one automatically, and NIST SP 800-81 Rev. 3 §4.2.6 says to turn that on and watch the
logs. The root's key-signing key was last changed in 2026: ICANN reports that the new key, KSK-2024 (key
tag 38696), began signing the root zone on 11 October 2026. The lab has its own root and its own anchor,
which you install by hand and check against a second source, the root's web page.

## The three flags

A stub resolver and a validating resolver talk about validation with three bits (RFC 4035 §3.2):

| Bit | Where | Set by | Means |
|---|---|---|---|
| DO, DNSSEC OK | in the EDNS (Extension Mechanisms for DNS) part of a question | the asker | "send me the RRSIG, DNSKEY and NSEC records too" |
| AD, Authentic Data | in the header of an answer | a validating resolver | "I checked every signature from my trust anchor down to this" |
| CD, Checking Disabled | in the header of a question | the asker | "don't validate for me; give me the data even if it fails, I'll check it myself" |

A laptop that sees `ad` is trusting the resolver's word, and the path to the resolver. That is fine
when the resolver is on the same trusted network, or reached over DNS over TLS; it means little over a
café's Wi-Fi. `hostnet-config-name-resolution` shows the Linux stub's view of it: "Data is
authenticated: no".

`dig` prints them in lower case on its `flags:` line:

```text
;; flags: qr rd ra ad; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags: do; udp: 1232
```

`qr` is "this is an answer", `rd` and `ra` are recursion desired and available, `ad` is the validator's
verdict, and the `do` on the EDNS line is the question's own DNSSEC OK bit coming back.

## When a check fails: secure, insecure, bogus

RFC 4033 §5 sorts every answer a validator sees into one of four states:

| State | Means | The validator returns |
|---|---|---|
| **secure** | a chain of signatures from a trust anchor proves it | the data, with `ad` |
| **insecure** | there is proof that this zone is *not* signed (its parent has no DS for it) | the data, without `ad` |
| **bogus** | it should be signed (there is a DS), but the signatures are missing, expired or wrong | a server failure (RCODE 2, `SERVFAIL`) |
| **indeterminate** | there is no trust anchor that covers it | the data, without `ad` |

The bogus row is the whole point. A validating resolver doesn't pass on data that fails (RFC 4035 §5.5):
it answers with a server failure, so the lie never reaches the application. An attacker who can't sign
can still make a name fail, but can no longer make it point somewhere else.

```show
title: A forged answer reaches a validating resolver
text: Step through an on-path router answering for ns1 with a forged address, and what the validator does with it.
simplifies: The router answers from its own unsigned copy of pyite.lab, as in dnsmail-dnssec-bogus; the validator already has the root and lab. keys cached.
stage:
  nodes:
    client: {at: [40, 140], label: client, kind: host}
    resolver: {at: [230, 140], label: "resolver (validates)", kind: server}
    router: {at: [420, 140], label: "router (attacker)"}
    ns1: {at: [610, 140], label: "ns1 (pyite.lab.)", kind: server}
  links:
    - client-resolver
    - resolver-router
    - router-ns1
simulate:
  - caption: client asks for www.pyite.lab. The resolver asks ns1, and the question passes the router.
    send:
      - {path: [client, resolver, router], label: "A? www.pyite.lab", color: "#1c7ed6"}
  - caption: The router answers itself, from its own copy of pyite.lab where www is 10.0.1.1. Its copy has no keys and no signatures.
    send:
      - from: router
        to: resolver
        label: "www A 10.0.1.1, no RRSIG"
        color: "#c92a2a"
        pdu: {proto: DNS answer (forged), Answer: "www.pyite.lab A 10.0.1.1", RRSIG: none}
  - caption: The resolver knows from lab.'s signed DS that pyite.lab is signed. It asks for pyite.lab's keys, and the router has none to give.
    send:
      - {from: resolver, to: router, label: "DNSKEY? pyite.lab", color: "#1c7ed6"}
      - {from: router, to: resolver, label: "no DNSKEY", color: "#c92a2a", drop: "chain broken", at: 0.7}
  - caption: In the end the answer is bogus. The resolver logs why and answers client with a server failure; the forged address never arrives.
    send:
      - {from: resolver, to: client, label: "SERVFAIL", color: "#c92a2a"}
```

Unbound names the reason when you ask it to (`val-log-level: 2`). In the lab the line reads:

```text
info: validation failure <www.pyite.lab. A IN>: No DNSKEY record from 10.0.0.4 for key pyite.lab. while building chain of trust
```

The address in it is where the data *claimed* to come from: the router spoofed ns1's address. The CD bit
is the way round the check: an asker that sets it gets the forged data anyway, which is useful for
debugging and dangerous to allow for clients that don't validate themselves.

```quiz
question: "pyite.lab is signed and lab. has its DS. An attacker strips every RRSIG from ns1's answers. What does a validating resolver return for www.pyite.lab?"
choices:
  - text: "The address, without the ad flag, because the answer is now unsigned"
    why: "An unsigned answer is only insecure when there's proof the zone isn't signed. lab.'s signed DS says it is, so missing signatures make it bogus."
  - text: "A server failure (SERVFAIL), because a zone with a DS must have valid signatures"
    correct: true
    why: "The DS proves the zone is signed; stripped signatures can't satisfy it, so the answer is bogus (RFC 4033 §5)."
  - text: "The address with the ad flag, from its cache, forever"
    why: "Cached data expires with its TTL, and the next lookup meets the attacker again."
```

## Which algorithm

The algorithm number in each key and signature says which kind of cryptography it is. Since November
2025 the advice lives in columns of the IANA DNSSEC algorithm registry, set up by RFC 9904, which
obsoletes RFC 8624. RFC 9904 §3 gives these values:

| Number | Algorithm | Use for signing | Use for validation |
|---|---|---|---|
| 5 | `RSASHA1` | NOT RECOMMENDED | RECOMMENDED |
| 8 | `RSASHA256` | RECOMMENDED | RECOMMENDED |
| 10 | `RSASHA512` | NOT RECOMMENDED | RECOMMENDED |
| 13 | `ECDSAP256SHA256` | RECOMMENDED | RECOMMENDED |
| 14 | `ECDSAP384SHA384` | MAY | RECOMMENDED |
| 15 | `ED25519` | RECOMMENDED | RECOMMENDED |
| 16 | `ED448` | MAY | RECOMMENDED |

So a new zone signs with 13 or 15, or with 8 where something on the path can't validate the others.
Validation is recommended for all of them, even the old ones, so that signed zones keep working while
they move. For DS digests, SHA-1 (type 1) MUST NOT be used for new delegations, and SHA-256 (type 2) is
recommended (RFC 9904 §4). NIST SP 800-81 Rev. 3 (§3.8, Table 1) lists the same algorithms with RSA at
2048 bits or more, and prefers the elliptic-curve ones because their keys and signatures are smaller.

## Changing keys: rollovers

Keys are changed on a schedule (NIST SP 800-81 Rev. 3 §3.8.1 suggests one to three years for a key) and at once if one leaks. The difficulty is caches: for a while some resolvers hold
the old keys and some the new, and both must keep validating. RFC 6781 and RFC 7583 name the methods.

**Pre-publication**, for a ZSK (RFC 6781 §4.1.1.1): publish the new key next to the old one, wait until
every cache holding the old DNSKEY RRset has expired it, then sign with the new key, wait until the old
signatures have expired from caches too, then remove the old key. Nobody outside the zone has to act.

```show
title: A zone-signing key rolled by pre-publication
text: Step through lab.'s zone-signing key being replaced, and what a resolver's cache holds at each step.
simplifies: The waits are shown as single steps; each one is at least a TTL plus a safety margin, minutes in the lab and hours or days in a real zone. Key tags are examples.
stage:
  nodes:
    tld: {at: [60, 130], label: "tld (lab.)", kind: server}
    resolver: {at: [400, 130], label: "a resolver's cache", kind: server}
  links:
    - tld-resolver
tables:
  "lab. DNSKEY RRset":
    columns: [key, role, signs]
    rows:
      - ["59366", KSK, "DNSKEY RRset"]
      - ["51750", "ZSK (old)", "every other RRset"]
simulate:
  - caption: Publish. The new ZSK 40112 is added to the DNSKEY RRset, but signs nothing yet.
    send:
      - {from: tld, to: resolver, label: "DNSKEY: 59366, 51750, 40112", color: "#1c7ed6"}
    tables: {"lab. DNSKEY RRset": {set: [["40112", "ZSK (new)", "nothing yet"]]}}
  - caption: Wait. Until every cache has dropped the old DNSKEY RRset (its TTL plus a margin), some resolvers still don't know 40112.
  - caption: Switch. The zone is signed with 40112. Every resolver already has it, so the new signatures validate everywhere.
    send:
      - {from: tld, to: resolver, label: "DS pyite.lab + RRSIG (40112)", color: "#2b8a3e"}
    tables: {"lab. DNSKEY RRset": {set: [["40112", "ZSK (new)", "every other RRset"], ["51750", "ZSK (old)", "nothing"]]}}
  - caption: Wait again, until old signatures by 51750 have expired from caches; they still need 51750 to check.
  - caption: In the end 51750 is removed. The roll is over, and neither the parent nor any resolver had to be told.
    tables: {"lab. DNSKEY RRset": {del: ["51750"]}}
```

**Double-signature** signs everything with both keys for the overlap, which makes every answer bigger
(RFC 6781 §4.1.1.2). For a KSK the parent has to act, because its DS points at the key. **Double-KSK**
(RFC 7583 §3.3.1) publishes both KSKs, signs the DNSKEY RRset with both, changes the DS, then removes the
old key; **double-DS** (§3.3.2) puts the new DS at the parent first. BIND's DNSSEC guide says it rolls a
CSK by combining the two: pre-publication for its zone-signing role, double-KSK for its key-signing role.

### Telling the parent: CDS and CDNSKEY

The parent's DS used to change by a person filling in a form at a registrar. RFC 7344 (September 2014)
and RFC 8078 (March 2017) let the child publish what it wants instead: a Child DS (CDS) record at its
apex, with exactly the DS it would like its parent to hold, signed with its current key. The parent (or
its registry) reads it, checks that it validates from the DS it already has, and copies it. A CDS of
`0 0 0 00` asks the parent to remove the DS altogether (RFC 8078 §4). CDNSKEY carries the key itself,
for parents that prefer to make the digest.

That check is what makes it safe: a CDS that isn't signed by a key the current DS already trusts is
ignored. `dnsmail-dnssec-rollover` rolls `pyite.lab`'s key this way, with a small script on `tld`
standing in for a registry.

```quiz
question: "ns1 rolls its combined key: the new key is published and its CDS is up, but nobody updates the DS at lab. yet. What happens to validation of pyite.lab?"
choices:
  - text: "It fails at once, because the new key has no DS"
    why: "During a double-KSK roll both keys are published and the old one still signs the DNSKEY RRset, so the old DS keeps validating."
  - text: "It keeps working on the old DS, as long as the signer waits for the DS to change before removing the old key"
    correct: true
    why: "That is why BIND checks the parent (parental-agents) or waits to be told (rndc dnssec -checkds) before it withdraws the old key."
  - text: "It keeps working, because the CDS replaces the DS for validators"
    why: "Validators never read CDS. Only the parent does, to decide what DS to publish."
```

## Why signed answers got big

A signature adds bytes to every answer, and a DNSKEY RRset with RSA keys adds many. Classic DNS answers
over UDP were limited to 512 bytes (RFC 1035 §4.2.1); EDNS lets the asker say how big an answer it can take (the `udp:`
value on dig's EDNS line). A large answer over UDP may be split into IP fragments, and fragments are
both lost by firewalls and easier to forge.

DNS Flag Day 2020 (1 October 2020) agreed on a default EDNS buffer size of 1232 bytes, chosen so that
answers fit in one packet on nearly every network path. An answer that doesn't fit comes back with the TC
(truncated) bit set, and the asker repeats the question over the Transmission Control Protocol (TCP),
where size doesn't matter (`tcp-primer` explains the connection it costs). That is one more reason to
prefer algorithm 13 or 15: their keys and signatures are 64 bytes, against 256 for RSA with 2048 bits.

## What an organisation is told to do

NIST SP 800-81 Rev. 3, the *Secure Domain Name System (DNS) Deployment Guide* (March 2026), replaces the
2013 edition. For DNSSEC it asks, among other things:

- **Validate** on the recursive resolvers, with the root key as the trust anchor, kept up to date
  automatically (§4.2.5, §4.2.6).
- **Sign** with the algorithms of its Table 1 (§3.8), keep private keys protected, the key-signing key in a
  hardware security module (HSM) where possible, and know how the parent zone handles a KSK change before starting one (§3.8.1).
- **Keep validity periods short** for the signatures over the DNSKEY RRset, five to seven days (§3.8.2).
- **Prefer NSEC**, or NSEC3 with the RFC 9276 settings (§3.8.3).
- **Keep time right**: signers and validators both depend on the clock (§3.8.7).
- **Choose TTLs** in the order of hours, 30 minutes to a day, and avoid TTLs of 30 seconds or less on
  signed data (§3.7.1). The lab ignores this one on purpose, so that changes show in seconds.

How many resolvers validate? The Asia-Pacific Network Information Centre (APNIC) measures it continuously,
by country and network, at its DNSSEC statistics page (in Reference). Look there for today's figure rather
than trusting one written down.

## Check your understanding

```quiz
question: "lab.'s ZSK is rolled by pre-publication. Which zone has to change something?"
choices:
  - text: "The root, because it must publish a new DS for lab."
    why: "The root's DS points at lab.'s KSK, which doesn't change in a ZSK roll."
  - text: "Only lab. itself"
    correct: true
    why: "The new ZSK is published in lab.'s own DNSKEY RRset, signed by the unchanged KSK, so the chain from the root still holds."
  - text: "pyite.lab, because its DS was signed by the old ZSK"
    why: "The DS is in lab.'s zone, and lab. signs it again with the new ZSK itself."
```

```quiz
question: "A zone was signed once by hand with signatures valid for 30 days, and nobody signed it again. On day 31, what do validating resolvers see?"
choices:
  - text: "Nothing changes, because the servers still answer"
    why: "The servers answer with signatures whose expiration date has passed, and a validator rejects them."
  - text: "Every answer from the zone is bogus, so they return SERVFAIL"
    correct: true
    why: "An expired RRSIG is no proof at all (RFC 4035 §5.3.1), and the parent's DS says the zone must be signed."
  - text: "The answers become insecure and arrive without ad"
    why: "Insecure needs proof that the zone is unsigned. The DS at the parent still proves the opposite."
```

```quiz
question: "Your laptop's stub resolver gets an answer with the ad flag from a resolver across a public Wi-Fi network. What has been proved to the laptop?"
choices:
  - text: "That the answer is authentic, since ad is only set after validation"
    why: "The laptop can't check that the bit is honest: anyone on the path could set it."
  - text: "Only that something claiming to be the resolver says it validated"
    correct: true
    why: "The ad bit is the resolver's word. It is worth as much as the path to the resolver; delv on the laptop would check for itself."
  - text: "Nothing, because ad is ignored by stub resolvers"
    why: "Some stubs do use it, which is exactly why the path to the resolver matters."
```

## Where you'll see this

- `dnsmail-dnssec-sign`: sign `pyite.lab` with a CSK and read its RRSIG, DNSKEY and NSEC3 records.
- `dnsmail-dnssec-chain`: DS records at `lab.` and the root, the trust anchor, `ad` and `delv +vtrace`.
- `dnsmail-dnssec-bogus`: a forged answer, permissive mode, the failure log line and the CD bit.
- `dnsmail-dnssec-rollover`: a ZSK pre-publication roll, a CSK roll with CDS, and expired signatures.
- `dnsmail-primer`: what DNSSEC answers, and what it doesn't.

## Reference

- [RFC 4033](https://www.rfc-editor.org/rfc/rfc4033): §5 the four validation states and RCODE 2
- [RFC 4034](https://www.rfc-editor.org/rfc/rfc4034): §2 DNSKEY (§2.1.1 flags, §2.1.2 protocol), §3 RRSIG, §4 NSEC, §5 DS, Appendix B key tag
- [RFC 4035](https://www.rfc-editor.org/rfc/rfc4035): §3.2 the DO, CD and AD bits, §5.3.1 the signature's time window, §5.5 failed validation
- [RFC 5155](https://www.rfc-editor.org/rfc/rfc5155) (March 2008): NSEC3, hashed names against zone enumeration
- [RFC 9276](https://www.rfc-editor.org/rfc/rfc9276) (August 2022, BCP 236): §3.1 iterations 0 and no salt, §3.2 what validators may do
- [RFC 9904](https://www.rfc-editor.org/rfc/rfc9904) (November 2025, obsoletes RFC 8624): §3 algorithm recommendations, §4 DS digest recommendations, moved to the IANA registry
- [IANA: DNSSEC algorithm numbers](https://www.iana.org/assignments/dns-sec-alg-numbers/dns-sec-alg-numbers.xhtml): the registry RFC 9904 points to
- [RFC 6781](https://www.rfc-editor.org/rfc/rfc6781) (December 2012): §3.1 KSK and ZSK, §4.1.1.1 pre-publish, §4.1.1.2 double-signature, §4.1.2 KSK rollovers
- [RFC 7583](https://www.rfc-editor.org/rfc/rfc7583) (October 2015): §3.2 ZSK and §3.3 KSK rollover timelines (double-KSK, double-DS)
- [RFC 7344](https://www.rfc-editor.org/rfc/rfc7344) (September 2014) and [RFC 8078](https://www.rfc-editor.org/rfc/rfc8078) (March 2017): CDS and CDNSKEY; §4 the delete request
- [RFC 1035](https://www.rfc-editor.org/rfc/rfc1035): §4.2.1 the 512-byte limit for answers over UDP
- [RFC 5011](https://www.rfc-editor.org/rfc/rfc5011): automated updates of trust anchors
- [ICANN: Root zone KSK rollover](https://www.icann.org/resources/pages/ksk-rollover): KSK-2024, key tag 38696, signing since 11 October 2026
- [DNS Flag Day 2020](https://www.dnsflagday.net/2020/): the 1232-byte EDNS buffer size
- [NIST SP 800-81 Rev. 3](https://csrc.nist.gov/pubs/sp/800/81/r3/final) (March 2026): §3.7.1 TTLs, §3.8 Table 1 and key considerations, §3.8.2 validity periods, §3.8.3 NSEC and NSEC3, §3.8.7 time, §4.2.5 and §4.2.6 validation and trust anchors
- [BIND 9.18: DNSSEC guide](https://bind9.readthedocs.io/en/v9.18.41/dnssec-guide.html): rollover methods used by automatic signing
- [Unbound: unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): `val-log-level`, `val-permissive-mode`, trust anchors
- [APNIC: DNSSEC validation statistics](https://stats.labs.apnic.net/dnssec): validation rates by country and network
