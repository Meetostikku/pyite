# A chain of signatures from the root down

## Introduction

**What this lesson explains.** `dnsmail-primer` ended with one question DNS Security Extensions (DNSSEC) answer: *is this data what
the zone's owner signed?* This lesson shows how the answer is built. A zone signs its records with a
private key, publishes the matching public key, and its parent vouches for that key. Follow the
vouching up to a key you already trust, and you can check any answer below it without trusting the
servers or the network in between.

**Where it came from.** `dnsmail-primer` told how DNSSEC's goals were set, at a design meeting in
1993. The standards took until March 2005 to settle: the set used today, RFCs 4033, 4034 and 4035, is
dated that month ([RFC 4033](https://www.rfc-editor.org/rfc/rfc4033.html)), and the fold at the end of
"Why sign the data, and not the connection" has the versions in between. The chain only became simple
to use in July 2010, when the root itself was signed; a fold in "Keys and the chain of trust" tells that
story.

**Where this lesson fits.** `basics-reading-dhcp-dns` explained the DNS header and its flags. Here three more bits matter: DO, AD and CD
("The three flags" below explains them). You run everything this lesson describes in the `dnssec` series (`dnsmail-dnssec-sign`
to `dnsmail-dnssec-rollover`); the records below come from one run of it, so your key numbers will differ.

## Before you start

- The primer named above: how a forged answer gets believed, and what an on-path attacker can do.
- The reading on DHCP and DNS, also named above: zones, delegation, the DNS header, and how a resolver
  walks from the root down.
- The idea of a hash (a short fingerprint of some data). Signatures and key pairs are explained below.
- Three programs appear in the examples: BIND, a name server that also signs; Unbound, the labs'
  validating resolver; and dig, which asks a DNS question and prints the answer.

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

## Why sign the data, and not the connection

There were two ways to stop forged answers. One was to protect each conversation: the resolver and the
server share a key, and every message between them is authenticated. The other was to sign the records
themselves, once, and let anyone check them later. DNSSEC took the second way.

The published threat analysis explains why. Protecting every message costs processing for each one, and
every pair of parties would need a trust relationship, which for the root's servers would almost
certainly cost too much. The deeper objection is that it checks the wrong thing. It proves only that the
last server handed the answer over unchanged, hop by hop. It doesn't prove that the zone's administrator
wrote it ([RFC 3833 §2.1](https://www.rfc-editor.org/rfc/rfc3833.html#section-2.1)).

So the key belongs to the zone, not to the servers that publish it ([RFC 4033
§3.1](https://www.rfc-editor.org/rfc/rfc4033.html#section-3.1)). Much follows from that. A signed record can
pass through a secondary server or a cache you don't trust and still be checked. The private key doesn't
have to be on any server that answers questions.

And even "no such name" needs a signed proof. DNSSEC separates signing from answering, so it has records that
cover the names that don't exist ([RFC 6781 §5](https://www.rfc-editor.org/rfc/rfc6781.html#section-5)). That is where the strange-looking records at the end
of the next section come from.

The price is real, and the same analysis lists it: a complex protocol, larger answers that make better
amplifiers for an attack, more work for resolvers, and zones that break through small configuration
errors or expired keys ([RFC 3833 §3](https://www.rfc-editor.org/rfc/rfc3833.html#section-3)). It also needs
clocks that roughly agree. Plain DNS only ever counted elapsed time.

<details class="deeper"><summary>Going deeper: from a meeting in 1993 to the documents of 2005</summary>

Work began at an open design meeting in Houston in November 1993 ([RFC 3833
§1](https://www.rfc-editor.org/rfc/rfc3833.html#section-1)). The first standard was RFC 2065 (January 1997),
by Donald Eastlake and Charles Kaufman; RFC 2535 replaced it in March 1999. Neither had the parent's DS
record you read about below: RFC 3658 added it in December 2003, to replace a way of linking parent and
child that took too much traffic between them.

The set used today, RFCs 4033, 4034 and 4035, is dated March 2005 ([RFC
4033](https://www.rfc-editor.org/rfc/rfc4033.html)). The authors of the threat analysis remark that it was
itself published a decade after the work it should have guided, "better late than never".

</details>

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

Two more fields make sense once you think of caches. A cache counts the TTL down while it holds a
record, so the TTL a validator receives is rarely the one that was signed. The signature therefore
carries the **original TTL**, and the validator puts it back before checking ([RFC 4034
§3.1.4](https://www.rfc-editor.org/rfc/rfc4034.html#section-3.1.4)).

The dates are full calendar times, unlike anything else in DNS, where a TTL only says "this many seconds
from now" ([RFC 6781 §4.4](https://www.rfc-editor.org/rfc/rfc6781.html#section-4.4)). A signature can't work
that way: a stored copy would look fresh forever, and an attacker could replay an old answer long after
the zone had changed. A fixed end date limits that. The cost is that a validator whose clock is badly
wrong rejects good answers.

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
the Secure Entry Point (SEP) bit, flags 257, is the one the parent is meant to point at (RFC 4034 §2.1.1). Such a key is called a key-signing key, the KSK in dig's comment
above; "Two jobs, one or two keys" explains the split.

The **key tag** (31863) isn't stored anywhere: it is a checksum of the record (RFC 4034
Appendix B), short enough to put in each RRSIG so the validator knows which key to try.

The number after the flags, the protocol field, is always 3. It tells you nothing: it was kept only for
compatibility with early versions of the record ([RFC 4034
§2.1.5](https://www.rfc-editor.org/rfc/rfc4034.html#section-2.1.5)). The SEP bit is a label for people and
tools, not a rule. It was added so that software could tell which of a zone's keys should be turned into
a DS for the parent ([RFC 3757 §1](https://www.rfc-editor.org/rfc/rfc3757.html#section-1)). Validators don't
treat such a key differently.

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

The DS is the part of DNSSEC that had to be redesigned. In the 1999 version the parent signed the
child's whole key set, so every key change meant sending keys up and signatures back. The DS document
calls that frequent two-way communication, and notes how badly parents and children keep in step anyway:
measurements found that 10 to 30% of delegations listed different name servers on the two sides ([RFC
3658 §1](https://www.rfc-editor.org/rfc/rfc3658.html#section-1)).

With a DS, the child tells the parent only about the key that signs its key set, and changes all its
other keys without asking anyone ([RFC 3658 §2.1](https://www.rfc-editor.org/rfc/rfc3658.html#section-2.1)).
The parent signs one small record of its own. The remaining weakness is the one the labs keep returning
to: two organizations still have to agree about one key, and when they don't, the zone fails.

### NSEC and NSEC3: proving a name does not exist

*How do you sign "there is no such name"?* You can't sign an answer that isn't there, and signing a
fresh "no" for every question would put the private key on every server. So the zone signs, in advance,
statements about the gaps between its names. A Next Secure (NSEC) record says "after `ns1.pyite.lab`
the next name is `www.pyite.lab`, and `ns1` has only these types" (RFC 4034 §4). A question for
`mail.pyite.lab` gets that signed NSEC back: there is nothing between `ns1` and `www`.

The order is what makes this work. Names are sorted, so one signed record covers every name that could
fall in the gap, and a zone needs only as many of these records as it has names.

The side effect is that anyone can **walk** the zone: ask for the NSEC of each name and follow the
"next" pointers until they wrap around, and you have every name. NSEC3 (RFC 5155, March 2008) hashes the
names first, so the chain links hashes, not names:

```text
J40MMFDAH1BMAM30RVVO911U3KVAK0Q6.pyite.lab. 60 IN NSEC3 1 0 0 - T34D5DQO4BLP2UAFS4SSNU8ARKSA5JRI NS SOA MX RRSIG DNSKEY NSEC3PARAM TYPE65534
```

The fields after the type are the hash algorithm (1, SHA-1), the flags (0, no opt-out), the number of
*extra* hash iterations (0) and the salt (`-`, none). Then come the next hash in the chain and the
types at this name (`TYPE65534` is a private record BIND keeps about its signing).

Hashing doesn't make walking impossible: an attacker can collect the hashes and
guess names offline. RFC 9276 (August 2022, BCP 236) therefore says to stop paying for extra protection
that doesn't work: an iterations count of 0 "MUST be used", and operators "SHOULD NOT use a salt" (§3.1).

Validators may treat zones with more iterations as insecure, or fail them (§3.2). Section 3.1 also says to
prefer plain NSEC when you don't need what NSEC3 offers, and the National Institute of Standards and
Technology (NIST) agrees in Special Publication (SP) 800-81 Rev. 3 (March 2026):
the more prudent approach is to use NSEC (§3.8.3).

Why go to the trouble of NSEC3 at all? Because registries needed it. A list of every name in a top-level
domain is a source of likely mail addresses for spammers and a key to registrants' data, which many
registries may have a legal duty to protect. They forbade copying their zones, and NSEC made the rule
impossible to enforce ([RFC 5155 §1.1](https://www.rfc-editor.org/rfc/rfc5155.html#section-1.1)).

<details class="deeper"><summary>Going deeper: opt-out, and why salt and iterations lost their point</summary>

The second reason for NSEC3 was cost. In a zone made almost entirely of delegations to unsigned
children, keeping a signed record for each child is expensive and buys little. The **opt-out** flag lets
one record cover a gap that may contain unsigned delegations, so they can come and go without any new
signature ([RFC 5155 §6](https://www.rfc-editor.org/rfc/rfc5155.html#section-6)). The loss is that the record
no longer proves those delegations absent. For small zones, RFC 9276 recommends against opt-out.

Salt normally stops an attacker from preparing one dictionary of hashes and using it everywhere. In DNS
the full name is hashed, domain included, so every zone already needs a dictionary of its own, and a salt that stays
constant doesn't raise the cost of the attack ([RFC 9276
§2.4](https://www.rfc-editor.org/rfc/rfc9276.html#section-2.4)). Extra iterations slow the attacker a little.
They also slow every server and validator that has to do the same sums, and so help someone who wants to
exhaust their processors ([RFC 9276 §3.1](https://www.rfc-editor.org/rfc/rfc9276.html#section-3.1)).

</details>

<details class="deeper"><summary>Going deeper: walking an NSEC zone</summary>

The lab's root zone is signed with NSEC, like the real root. Ask for a name that isn't there and the
NSEC record in the answer names its neighbors:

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
**key-signing key** (KSK). Splitting them was the classic design, and its reasons are purely operational
(RFC 6781 §3.1). The ZSK can be changed at any time without bothering the parent. The KSK is changed rarely,
because each change means a new DS at the parent.

Since the KSK is also needed rarely, it can be kept
offline, in a safe if you like, while the ZSK stays where the daily work happens.

A **combined signing key** (CSK) does both jobs at once. Validators don't care: they make no distinction
between the kinds of key. RFC 6781 calls a single key reasonable where the risk of theft is low and the
parent takes a new DS promptly, and it warns that a split has a cost of its own, which is more to operate and to get
wrong.

BIND's built-in default policy is one CSK with algorithm 13.
The lab uses both, so you see both: `ns1` signs `pyite.lab` with a CSK, `tld` signs `lab.` with a KSK
and a ZSK, and the lab's root, like the real one, has a KSK and a ZSK with RSA.

| Zone | Keys | Who signs what |
|---|---|---|
| `.` (root) | KSK 20789, ZSK 12990, algorithm 8 | the KSK signs the DNSKEY RRset; the ZSK signs the rest, including the DS for `lab.` |
| `lab.` | KSK 27501, ZSK 50343, algorithm 13 | the same split; the ZSK signs the DS for `pyite.lab` |
| `pyite.lab.` | CSK 61267, algorithm 13 | one key signs everything |

The key tags are from one run of `dnsmail-dnssec-chain` (`rndc dnssec -status` and `delv +vtrace`). Every
run makes new keys, so the records earlier in this lesson, from another run, show other tags.

### Walking up the chain

The validator gets an answer for `www.pyite.lab`, signed by key 61267 of `pyite.lab`. It doesn't know that
key. It needs `pyite.lab`'s DNSKEY RRset, signed by a key in it, and the *parent's* DS for that key. The DS
is signed by `lab.`'s ZSK, so it needs `lab.`'s keys and the root's DS for them, and so on, until it
reaches a key that matches its trust anchor.

A resolver with an empty cache collects the DS records on
the way down: each referral from a signed parent carries the child's DS (RFC 4035 §3.1.4). Then it
fetches the keys. Step through the messages Unbound sent in one run of the lab, and what it could prove
after each:

```show
title: The validator walks up from www.pyite.lab to the root
text: Each question the lab's resolver sent for one lookup with an empty cache, and what it had proved after each answer.
simplifies: The priming query (NS? .) and a key-tag signal to the root are left out; the proved-so-far table follows delv +vtrace's checks, which run once the keys are in.
scene:
  type: ladder
  from: "dnsmail-dnssec-chain, throwaway run: tcpdump on resolver eth2, delv +vtrace on client"
  parties: [{resolver: "resolver (Unbound)"}, {root: "root (.)"}, {tld: "tld (lab.)"}, {ns1: "ns1 (pyite.lab.)"}]
tables:
  "resolver: proved so far":
    columns: [record, signed by, status]
    rows: []
simulate:
  - caption: The resolver asks the root for www.pyite.lab. The root doesn't have it and refers it to lab., with lab.'s key hash (DS) and its signature (RRSIG) by the root's zone-signing key (ZSK) 12990.
    send:
      - {from: resolver, to: root, label: "address of www.pyite.lab? (A?)"}
      - {from: root, to: resolver, label: "ask lab. instead (referral, 3 RRs)", at: 0.8}
    tables: {"resolver: proved so far": {set: [["lab.'s key hash (DS)", "12990 (root ZSK)", waiting]]}}
  - caption: tld refers it to pyite.lab, with pyite.lab's DS, signed by lab.'s ZSK 50343.
    send:
      - {from: resolver, to: tld, label: "address of www.pyite.lab? (A?)"}
      - {from: tld, to: resolver, label: "ask pyite.lab. instead (referral)", at: 0.8}
    tables: {"resolver: proved so far": {set: [["pyite.lab's key hash (DS)", "50343 (lab. ZSK)", waiting]]}}
  - caption: ns1 answers with the address and a signature (RRSIG) by key 61267. Nothing can be checked yet, because the resolver has no keys.
    send:
      - {from: resolver, to: ns1, label: "address of www.pyite.lab? (A?)"}
      - {from: ns1, to: resolver, label: "10.0.0.80 + signature by 61267", color: "#c2255c", at: 0.8, pdu: {proto: DNS answer, Answer: "www.pyite.lab A 10.0.0.80", RRSIG: "A 13 3 60, key 61267"}}
    tables: {"resolver: proved so far": {set: [["www address (A)", "61267 (pyite.lab)", waiting]]}}
  - caption: It asks the root for its set of keys (DNSKEY RRset). Its key-signing key (KSK) 20789 signed it, and 20789 hashes to exactly the DS the resolver was configured with. That set is proved, and so is lab.'s DS.
    send:
      - {from: resolver, to: root, label: "the root's keys? (DNSKEY? .)"}
      - {from: root, to: resolver, label: "two keys, signed by 20789 (DNSKEY)", color: "#2b8a3e", at: 0.8}
    tables: {"resolver: proved so far": {set: [["root's keys (DNSKEY)", "20789 = trust anchor", secure], ["lab.'s key hash (DS)", "12990 (root ZSK)", secure]]}}
  - caption: lab.'s DNSKEY RRset is signed by KSK 27501, which matches the proved DS. That proves ZSK 50343, and so pyite.lab's DS.
    send:
      - {from: resolver, to: tld, label: "lab.'s keys? (DNSKEY? lab.)"}
      - {from: tld, to: resolver, label: "two keys, signed by 27501 (DNSKEY)", color: "#2b8a3e", at: 0.8}
    tables: {"resolver: proved so far": {set: [["lab.'s keys (DNSKEY)", "27501 (matches DS)", secure], ["pyite.lab's key hash (DS)", "50343 (lab. ZSK)", secure]]}}
  - caption: Last, pyite.lab's DNSKEY RRset. CSK 61267 matches its DS, and 61267 signed the address. The resolver answers client with the ad flag set, meaning "I checked this".
    send:
      - {from: resolver, to: ns1, label: "pyite.lab's keys? (DNSKEY?)"}
      - {from: ns1, to: resolver, label: "one key, signed by 61267 (DNSKEY)", color: "#2b8a3e", at: 0.8}
    tables: {"resolver: proved so far": {set: [["pyite.lab's keys (DNSKEY)", "61267 (matches DS)", secure], ["www address (A)", "61267 (pyite.lab)", secure]]}}
    mark: {resolver: {text: "checked: secure (ad)", tone: ok}}
```

`delv +vtrace` prints this walk line by line, which you read in `dnsmail-dnssec-chain`. Notice what the
validator never had to trust: the servers, the network between, or the resolver's cache. A forged
record anywhere on the way breaks a signature, and the walk stops.

### Where the first key comes from

The chain has to end somewhere. The validator's **trust anchor** is configured by hand: for the real
Internet it is the root's key-signing key, which the Internet Assigned Numbers Authority (IANA)
publishes. NIST SP 800-81 Rev. 3 says the root key should be the trust anchor (§4.2.5, Table 2),
because one key then covers every signed name below it.

One anchor is enough only because the root itself is signed, which it has been since July 2010.
Before that, a validator needed a separate anchor for every signed top-level domain (TLD), and
somebody had to keep each one current. The fold below tells how that changed.

<details class="deeper"><summary>Going deeper: from many trust anchors to one</summary>

Picture a validator in 2008 that wants to check names under several signed top-level domains (TLDs),
while the root above them is still unsigned. Each chain stops at its TLD with nowhere to go up to, so
the administrator must install one trust anchor per TLD, by hand, and replace each one whenever that
TLD changes its key. RFC 5074 (November 2007) describes exactly this: with the root and many TLDs
unsigned, a validator had to keep a sizable collection of preconfigured trust anchors.

The stopgaps published those anchors somewhere else. RFC 5074's DNSSEC Lookaside Validation let a
third party publish them outside the DNS tree. From early 2009 IANA ran an Interim Trust Anchor
Repository, where TLD operators listed their keys; ICANN says it took over a hundred listing
requests for dozens of TLDs. Every one of those anchors was another thing to keep current.

The real fix was to sign the root, slowly. From 27 January 2010 the thirteen root servers, one or a few
at a time, served a *deliberately unvalidatable root zone*: signed, but with unusable keys, so
nobody could validate against it yet and the effects of the larger answers could be watched first. The
last server switched on 5 May. On 15 July 2010 the real keys went in and the root's trust anchor was
published. **One key at the top replaced the collection: a validator anchors to the root, and reaches
every signed zone below it through an unbroken chain of DS records.** ICANN retired the interim
repository in January 2011, no longer needed.

```show
title: From many trust anchors to one
text: Step through how validators got from one anchor per TLD to the root's single key (RFC 5074; IANA root DNSSEC launch status updates; ICANN notice of 4 November 2010).
simplifies: "The lookaside registry, the root's key ceremonies and each root server's switch date between the first and the last are left out."
stage:
  nodes:
    itar: {at: [40, 30], icon: "📚", label: IANA interim list}
    root: {at: [360, 30], kind: server, label: root zone}
    validator: {at: [40, 260], kind: host, label: validator}
    tld: {at: [360, 260], kind: server, label: signed TLDs}
  links:
    - validator-tld
    - validator-itar
    - itar-tld
    - validator-root
    - {root-tld: DS}
start:
  links: {validator:root: blocked, validator:itar: down, itar:tld: down}
  ports: {root:validator: {text: unsigned, tone: bad}}
tables:
  "signing the root":
    columns: [when, what happened, anchors a validator needs]
    rows: []
simulate:
  - caption: "RFC 5074, November 2007: the root and many TLDs are unsigned, so a validator keeps a collection of anchors configured by hand (RFC 5074 §1)."
    send:
      - {from: tld, to: validator, label: "each TLD's key, by hand"}
    ports: {validator:tld: {text: 1 per TLD, tone: bad}}
    tables: {"signing the root": {set: [["Nov 2007", "root and many TLDs unsigned", "one per signed TLD"]]}}
  - caption: "From early 2009 IANA's Interim Trust Anchor Repository lists TLD operators' keys: one place to fetch them, but still dozens to keep current (ICANN notice, 4 November 2010)."
    links: {validator:itar: up, itar:tld: up}
    send:
      - {from: tld, to: itar, label: "TLD operators' keys"}
      - {from: itar, to: validator, label: dozens of anchors, at: 0.8}
    ports: {validator:tld: null, validator:itar: {text: dozens to keep, tone: warn}}
    tables: {"signing the root": {set: [["2009", "IANA lists TLD keys", "dozens, from IANA's list"]]}}
  - caption: "27 January to 5 May 2010: all thirteen root servers move to a deliberately unvalidatable root, signed with unusable keys, so the larger answers are tried before anyone relies on them (IANA launch status updates)."
    send:
      - {from: root, to: validator, label: "larger answers, unusable keys", color: "#c92a2a", drop: not validatable}
    ports: {root:validator: {text: keys unusable, tone: warn}}
    tables: {"signing the root": {set: [["Jan–May 2010", "root signed, keys unusable", "still none from the root"]]}}
  - caption: "15 July 2010: the root is signed with its real keys and its trust anchor is published. One anchor now covers every signed zone below an unbroken chain of DS records (IANA launch status updates)."
    links: {validator:root: up}
    send:
      - {from: root, to: validator, label: root trust anchor, color: "#2b8a3e"}
      - {from: root, to: tld, label: DS chain, at: 0.8, color: "#2b8a3e"}
    ports: {root:validator: {text: anchor published, tone: ok}, validator:root: {text: one anchor, tone: ok}}
    tables: {"signing the root": {set: [["15 Jul 2010", "root signed, anchor published", "one: the root's key"]]}}
  - caption: "In the end ICANN retired the interim repository, removing its listings in November 2010 and closing it in January 2011: the signed root had made it unnecessary (ICANN notice, 4 November 2010)."
    links: {validator:itar: down, itar:tld: down}
    ports: {validator:itar: {text: retired, tone: muted}}
    tables: {"signing the root": {set: [["Jan 2011", "interim repository retired", "one: the root's key"]]}}
```

The earlier history, from the 1993 design meeting to the documents of 2005, is in the fold at the
end of "Why sign the data, and not the connection".

</details>

A trust anchor must change when its key changes. RFC 5011 lets a validator learn the next root key
from the current one automatically, and NIST SP 800-81 Rev. 3 §4.2.6 says to turn that on and watch the
logs. The root's key-signing key was last changed in 2026: the Internet Corporation for Assigned Names
and Numbers (ICANN) reports that the new key, KSK-2024 (key
tag 38696), began signing the root zone on 11 October 2026. The lab has its own root and its own anchor,
which you install by hand and check against a second source, the root's web page.

<details class="deeper"><summary>Going deeper: how a validator can safely learn a new root key</summary>

The idea in RFC 5011 is simple: a key you already trust signs the key set that contains the next one.
Taken alone, that would be dangerous, because a thief who stole the current key could introduce a key of
his own. Two rules limit the damage ([RFC 5011 §2](https://www.rfc-editor.org/rfc/rfc5011.html#section-2)).

The first is a waiting time. A validator must keep seeing the new key, properly signed, for at least 30
days before it trusts it ([RFC 5011 §2.4.1](https://www.rfc-editor.org/rfc/rfc5011.html#section-2.4.1)). That
mitigates the risk and gives the owner time to notice. The second is a revoke bit, which only the holder of a key can set on
that key. The owner can cancel a stolen key at once, and the thief can't cancel the owner's other keys.

The method has a consequence you may meet: a validator that was switched off, or restored from an
old image, through the whole change never sees the new key arrive, and has to be given it by hand.

</details>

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

Why does CD exist, if it switches the protection off? It is for an asker that validates for itself. The
two may disagree for good reasons: the resolver's clock may be wrong, or the asker may know of an island of security (a signed zone whose parent holds no DS for it) that the resolver doesn't share ([RFC 4035
§3.2.2](https://www.rfc-editor.org/rfc/rfc4035.html#section-3.2.2)). The bit lets such an asker see the raw
data and judge it, while everyone who relies on the resolver stays protected.

`dig` prints them in lower case on its `flags:` line:

```text
;; flags: qr rd ra ad; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags: do; udp: 1232
```

`qr` is "this is an answer", `rd` and `ra` are recursion desired and available, `ad` is the validator's
verdict, and the `do` on the EDNS line is the question's own DNSSEC OK bit coming back.

```show
title: Three bits between a laptop and its resolver
text: Step through who sets DO, AD and CD, and what each one asks or claims.
simplifies: "One question and answer for each bit; the records themselves and the validation walk are left out. The flags are as dig prints them on its flags: lines."
scene:
  type: ladder
  from: "RFC 4035 §3.2; the dig flags lines in this lesson"
  parties: [{client: "laptop (stub)"}, {resolver: "resolver (validates)"}]
simulate:
  - caption: "The laptop's question carries DO, DNSSEC OK, in its EDNS part: send me the RRSIG, DNSKEY and NSEC records too."
    send:
      - {from: client, to: resolver, label: "A? www.pyite.lab (DO)", pdu: {proto: DNS query, EDNS flags: do, EDNS udp: 1232}, tag: [EDNS flags]}
  - caption: "The resolver checked every signature from its trust anchor down, so it sets AD, Authentic Data, in the answer's header: I checked this."
    send:
      - {from: resolver, to: client, label: "answer, flags qr rd ra ad", color: "#2b8a3e", pdu: {proto: DNS answer, Flags: qr rd ra ad, EDNS flags: do}, new: [Flags], tag: [Flags]}
    mark: {resolver: {text: "validated", tone: ok}}
  - caption: "A question with CD, Checking Disabled, says: don't validate for me; give me the data even if it fails, I'll check it myself."
    send:
      - {from: client, to: resolver, label: "A? www.pyite.lab (CD)", pdu: {proto: DNS query, Flags: rd cd}, new: [Flags]}
      - {from: resolver, to: client, label: "the data, unchecked", at: 0.8}
    mark: {resolver: {text: "not validating (CD)", tone: muted}, client: {text: "checks it itself", tone: info}}
  - caption: "In the end AD is only the resolver's word, worth as much as the path to it: fine on a trusted network or over DNS over TLS, little over a café's Wi-Fi."
    mark: {client: {text: "trusts the path", tone: warn}, resolver: null}
```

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

The DNSSEC documents define only one signal for non-validating clients that get bad data, the general
server failure ([RFC 4033 §5](https://www.rfc-editor.org/rfc/rfc4033.html#section-5)). The effect is that an older client is protected without any change.

The optional Extended DNS Errors extension can add a reason code, such as "DNSSEC Bogus", if the resolver
sends it and the client understands it ([RFC 8914 §4.7](https://www.rfc-editor.org/rfc/rfc8914.html#section-4.7)). Without it, the price is paid in troubleshooting: to the user, a forged answer, an expired
signature and a crashed server look the same, and the reason is found only in the resolver's log.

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

Notice the two columns. Signers can move quickly, since each one decides for its own zone. Validators
have to keep accepting an old algorithm while zones still use it, so algorithms are expected to be
retired step by step ([RFC 9904 §1.2](https://www.rfc-editor.org/rfc/rfc9904.html#section-1.2)). The lists
moved from an RFC to a registry so that the current status is easier to find and to update
([RFC 9904 §1](https://www.rfc-editor.org/rfc/rfc9904.html#section-1)).

```show
title: Which algorithm to sign with
text: Step through RFC 9904's advice for signing algorithms and DS digests, a group at a time.
simplifies: "Only the algorithms in this lesson's table; the IANA registry lists more, and its columns are the current advice."
scene:
  type: table
  from: "RFC 9904 §3 and §4 (November 2025); NIST SP 800-81 Rev. 3 §3.8, Table 1"
tables:
  "signing algorithms":
    columns: [number, algorithm, signing, validation]
    rows: []
  "DS digests":
    columns: [type, digest, use]
    rows: []
simulate:
  - caption: "Three algorithms are RECOMMENDED for signing: 8 (RSA with SHA-256), 13 (ECDSA P-256) and 15 (Ed25519)."
    tables: {"signing algorithms": {set: [["8", RSASHA256, RECOMMENDED, RECOMMENDED], ["13", ECDSAP256SHA256, RECOMMENDED, RECOMMENDED], ["15", ED25519, RECOMMENDED, RECOMMENDED]]}}
    mark: {"signing algorithms": {"8": ok, "13": ok, "15": ok}}
  - caption: "Two more are allowed for signing (MAY): 14 (ECDSA P-384) and 16 (Ed448)."
    tables: {"signing algorithms": {set: [["14", ECDSAP384SHA384, MAY, RECOMMENDED], ["16", ED448, MAY, RECOMMENDED]]}}
    mark: {"signing algorithms": {"14": info, "16": info}}
  - caption: "5 and 10 are NOT RECOMMENDED for signing. Validation stays RECOMMENDED for all of them, so zones still signed the old way keep working while they move."
    tables: {"signing algorithms": {set: [["5", RSASHA1, NOT RECOMMENDED, RECOMMENDED], ["10", RSASHA512, NOT RECOMMENDED, RECOMMENDED]]}}
    mark: {"signing algorithms": {"5": warn, "10": warn}}
  - caption: "For the DS record at the parent, SHA-1 (type 1) MUST NOT be used for new delegations; SHA-256 (type 2) is recommended (§4)."
    tables: {"DS digests": {set: [["1", SHA-1, "MUST NOT (new delegations)"], ["2", SHA-256, RECOMMENDED]]}}
    mark: {"DS digests": {"1": bad, "2": ok}}
  - caption: "In the end a new zone signs with 13 or 15, or 8 where something on the path can't validate the others. NIST prefers the elliptic-curve ones: smaller keys and signatures."
    mark: {"signing algorithms": {"13": ok, "15": ok, "8": info, "14": muted, "16": muted, "5": muted, "10": muted}}
```

## Changing keys: rollovers

Keys are changed on a schedule (NIST SP 800-81 Rev. 3 §3.8.1 suggests one to three years for a key) and at once if one leaks. The difficulty is caches: for a while some resolvers hold
the old keys and some the new, and both must keep validating. RFC 6781 and RFC 7583 name the methods.

**Pre-publication**, for a ZSK (RFC 6781 §4.1.1.1): publish the new key next to the old one, wait until
every cache holding the old DNSKEY RRset has expired it, then sign with the new key, wait until the old
signatures have expired from caches too, then remove the old key. Nobody outside the zone has to act.

```show
title: A zone-signing key rolled by pre-publication
text: lab.'s zone-signing key being replaced in one run of the rollover lab, with the times BIND gave for each change.
simplifies: The lab shrinks the waits to minutes; in a real zone each is at least a TTL plus a margin, hours or days. The cache state is the key manager's view, not read from a resolver.
scene:
  type: lanes
  from: "dnsmail-dnssec-rollover run (its README), rndc dnssec -status lab on tld"
  lanes: [{k38406: 38406 (KSK)}, {z54840: old 54840 (ZSK)}, {z25550: new 25550 (ZSK)}]
  slots: [{t0: "before"}, {t1: "13:41:30 publish"}, {t2: "13:42:45 switch"}, {t3: "13:46:00 remove"}]
simulate:
  - caption: Before the roll. The key-signing key (KSK) signs only the set of keys (DNSKEY RRset); the zone-signing key (ZSK) 54840 signs every other RRset, including the DS for pyite.lab.
    pins: {now: t0}
    mark: {k38406.t0: {text: signs the key set, tone: ok}, z54840.t0: {text: signs the rest, tone: ok}}
  - caption: Publish. The new ZSK 25550 is added to the DNSKEY RRset but signs nothing yet. Some caches still hold the old RRset without it.
    pins: {now: t1}
    mark: {k38406.t1: {text: signs the key set, tone: ok}, z54840.t1: {text: signs the rest, tone: ok}, z25550.t1: {text: published only, tone: info}}
  - caption: Switch, 75 s later, when every cache can have the new RRset. 25550 signs; 54840 stays published, because cached signatures by it must still check.
    pins: {now: t2}
    mark: {k38406.t2: {text: signs the key set, tone: ok}, z54840.t2: {text: published only, tone: muted}, z25550.t2: {text: signs the rest, tone: ok}}
  - caption: Remove. Once the old signatures have left the caches, 54840 goes. Neither the parent nor any resolver was told anything.
    pins: {now: t3}
    mark: {k38406.t3: {text: signs the key set, tone: ok}, z54840.t3: {text: removed, tone: muted}, z25550.t3: {text: signs the rest, tone: ok}}
```

**Double-signature** signs everything with both keys for the overlap, which makes every answer bigger
(RFC 6781 §4.1.1.2). For a KSK the parent has to act, because its DS points at the key. **Double-KSK**
(RFC 7583 §3.3.1) publishes both KSKs, signs the DNSKEY RRset with both, changes the DS, then removes the
old key; **double-DS** (§3.3.2) puts the new DS at the parent first. BIND's DNSSEC guide says it rolls a
CSK by combining the two: pre-publication for its zone-signing role, double-KSK for its key-signing role.

Each method pays in a different coin. For a ZSK, double-signature is the simplest and fastest, but the
zone and its answers grow while both keys sign. Pre-publication has more steps and keeps them small
([RFC 7583 §2.1](https://www.rfc-editor.org/rfc/rfc7583.html#section-2.1)). For a KSK the scarce thing is the
parent's attention: double-KSK needs it once and enlarges the DNSKEY answer, while double-DS keeps that
answer small and needs the parent twice ([RFC 7583
§2.2](https://www.rfc-editor.org/rfc/rfc7583.html#section-2.2)).

### Telling the parent: CDS and CDNSKEY

The parent's DS used to change by a person filling in a form at a registrar. RFC 7344 (September 2014)
and RFC 8078 (March 2017) let the child publish what it wants instead: a Child DS (CDS) record at its
apex, with exactly the DS it would like its parent to hold, signed with its current key. The parent (or
its registry) reads it, checks that it validates from the DS it already has, and copies it.

A CDS of
`0 0 0 00` asks the parent to remove the DS altogether (RFC 8078 §4). CDNSKEY carries the key itself,
for parents that prefer to make the digest.

That check is what makes it safe: a CDS that isn't signed by a key the current DS already trusts is
ignored. `dnsmail-dnssec-rollover` rolls `pyite.lab`'s key this way, with a small script on `tld`
standing in for a registry.

The authors were frank about why this was needed. The exchange with the parent was usually manual, could
take two visits for one key change, and invited mistakes. The "annoyance factor" led operators to avoid
changing keys at all ([RFC 7344 §1](https://www.rfc-editor.org/rfc/rfc7344.html#section-1)). The parent
collects the record by polling its children ([RFC 7344 §1](https://www.rfc-editor.org/rfc/rfc7344.html#section-1)).

The first DS is another matter. There is no chain yet that could prove the request genuine, so RFC 7344
says the method should not be used to enroll a zone. And it inherits the signer's security: whoever
takes over the machine that signs can publish a CDS too ([RFC 7344
§9](https://www.rfc-editor.org/rfc/rfc7344.html#section-9)).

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

EDNS exists because of answers like these. Its authors name DNSSEC signatures, and several IPv6
addresses at once, as data the old limit was too small for ([RFC 6891
§1](https://www.rfc-editor.org/rfc/rfc6891.html#section-1)).

DNS Flag Day 2020 (1 October 2020) agreed on a default EDNS buffer size of 1232 bytes, chosen so that
answers fit in one packet on nearly every network path. An answer that doesn't fit comes back with the TC
(truncated) bit set, and the asker repeats the question over the Transmission Control Protocol (TCP),
where size doesn't matter (`tcp-primer` explains the connection it costs).

That is one more reason to prefer algorithm 13 or 15. Their signatures are 64 bytes, against 256 for
RSA with 2048 bits ([RFC 6605 §4](https://www.rfc-editor.org/rfc/rfc6605.html#section-4) for 13: two
32-byte integers; [RFC 8080 §4](https://www.rfc-editor.org/rfc/rfc8080.html#section-4) for 15). Their
public keys are small too: 32 bytes for 15 ([RFC 8080
§3](https://www.rfc-editor.org/rfc/rfc8080.html#section-3)), and 64 for 13, the two 32-byte coordinates of
a P-256 curve point.

The number itself is simple arithmetic: every IPv6 link must carry packets of 1280 bytes, and 48 of
those go to the IPv6 and UDP headers ([DNS Flag Day 2020](https://www.dnsflagday.net/2020/)).

```show
title: A signed answer that doesn't fit
text: Step through what happens when a signed answer is bigger than the asker's EDNS buffer.
simplifies: "One question and one answer; IP fragments and the TCP handshake are left out, and the answer's real size depends on the zone's keys."
scene:
  type: ladder
  from: "RFC 1035 §4.2.1; DNS Flag Day 2020; the sizes in this lesson"
  parties: [{asker: "resolver (asker)"}, {ns: "authoritative server"}]
simulate:
  - caption: "Classic DNS over UDP was limited to 512 bytes. With EDNS the asker says how much it can take; DNS Flag Day 2020 agreed on a default of 1232 bytes, so answers fit in one packet without IP fragments."
    send:
      - {from: asker, to: ns, label: "DNSKEY? (zone with RSA keys), UDP", pdu: {proto: DNS query over UDP, EDNS udp: 1232, EDNS flags: do}, tag: [EDNS udp]}
  - caption: "The signed answer, with RSA keys and their signatures, doesn't fit in 1232 bytes. The server sets the TC (truncated) bit instead of sending fragments."
    send:
      - {from: ns, to: asker, label: "answer, TC set", color: "#e8590c", pdu: {proto: DNS answer over UDP, TC: 1}, new: [TC]}
    mark: {asker: {text: "truncated: retry", tone: warn}}
  - caption: "The asker repeats the question over TCP, where size doesn't matter. It costs a connection, but the whole signed answer arrives."
    send:
      - {from: asker, to: ns, label: "the same question, over TCP"}
      - {from: ns, to: asker, label: "full signed answer", color: "#2b8a3e", at: 0.8}
    mark: {asker: {text: "complete answer", tone: ok}}
  - caption: "In the end the fix is smaller answers: algorithms 13 and 15 have 64-byte signatures, against 256 bytes for RSA with 2048 bits, and smaller keys too, so more answers fit in one packet."
    mark: {ns: {text: "13 or 15: 64 bytes", tone: ok}}
```

## What an organization is told to do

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

```show
title: What NIST SP 800-81 Rev. 3 asks of a signed zone
text: Step through the six things the guide asks, with the section each comes from.
simplifies: "Six of the guide's DNSSEC recommendations, each cut to one line; the guide gives the reasons and the exceptions."
scene:
  type: table
  from: "NIST SP 800-81 Rev. 3 (March 2026), as cited in this lesson"
tables:
  "the guide asks":
    columns: [do, how, section]
    rows: []
simulate:
  - caption: "Validate on the recursive resolvers, with the root key as the trust anchor, kept up to date automatically."
    tables: {"the guide asks": {set: [[validate, "root key anchor, auto updates", "§4.2.5, §4.2.6"]]}}
  - caption: "Sign with the algorithms of Table 1, protect private keys (the KSK in an HSM where possible), and know how the parent handles a KSK change first."
    tables: {"the guide asks": {set: [[sign, "Table 1 algorithms; KSK in HSM", "§3.8, §3.8.1"]]}}
  - caption: "Keep the signatures over the DNSKEY RRset short-lived: five to seven days."
    tables: {"the guide asks": {set: [[short validity, "DNSKEY RRSIGs: 5 to 7 days", "§3.8.2"]]}}
  - caption: "Prefer NSEC, or NSEC3 with the RFC 9276 settings."
    tables: {"the guide asks": {set: [[prefer NSEC, "or NSEC3 with RFC 9276", "§3.8.3"]]}}
  - caption: "Keep time right: signers and validators both depend on the clock."
    tables: {"the guide asks": {set: [[keep time right, "signers and validators", "§3.8.7"]]}}
  - caption: "In the end, TTLs: hours, 30 minutes to a day, never 30 seconds or less on signed data. The labs ignore this one on purpose, so changes show in seconds."
    tables: {"the guide asks": {set: [[choose TTLs, "30 min to a day; not ≤ 30 s", "§3.7.1"]]}}
    mark: {"the guide asks": {choose TTLs: warn}}
```

## Summary

- DNSSEC signs the data, not the connection. A signed record can pass through servers and caches you
  don't trust and still be checked.
- An RRSIG signs one record set, and is valid only between two calendar dates. If nobody signs
  again, the servers keep answering and the answers stop validating.
- The parent vouches for a child's key with a DS record, a digest of that key. When the two stop
  matching, the zone fails for validators.
- NSEC and NSEC3 prove that a name doesn't exist, by signing the gaps between names in advance.
- A validator works from one trust anchor, the root's key, and checks a DS and a key set at every
  level down to the answer.
- A secure answer has a proved chain, an insecure one has proof that the zone is unsigned, and a
  bogus one should have been signed and fails the check. Validators turn bogus into a server
  failure.
- The AD flag is only the resolver's word, worth as much as the path to that resolver.
- Every key rollover is a series of waits for caches. A zone-signing key can change alone; a key
  that the parent's DS points at needs the parent to act.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| RRset | All the records with the same name, class and type; the unit DNSSEC signs | Words this lesson uses |
| RRSIG | A signature over one RRset, with its dates and the tag of the key that made it | RRSIG: a signature over one RRset |
| DNSKEY | A zone's public key, published at the top of the zone | DNSKEY: the zone's public keys |
| DS | The parent's signed digest of a child's key | DS: the parent's pointer to a child's key |
| NSEC and NSEC3 | Signed records that cover the gaps between names; NSEC3 hashes the names first | NSEC and NSEC3: proving a name does not exist |
| Key-signing key (KSK) | Signs only the set of keys; the parent's DS points at it | Two jobs, one or two keys |
| Zone-signing key (ZSK) | Signs the zone's other records | Two jobs, one or two keys |
| Combined signing key (CSK) | One key that does both jobs | Two jobs, one or two keys |
| Trust anchor | The key, or digest of a key, that a validator is configured to believe | Where the first key comes from |
| Bogus | An answer that should be signed, but whose signatures are missing, expired or wrong | When a check fails: secure, insecure, bogus |
| Pre-publication | Publishing a new key and waiting for caches before signing with it | Changing keys: rollovers |
| CDS | A record in which the child publishes the DS it wants its parent to hold | Telling the parent: CDS and CDNSKEY |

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

- [RFC 4033](https://www.rfc-editor.org/rfc/rfc4033.html): §5 the four validation states and RCODE 2
- [RFC 4034](https://www.rfc-editor.org/rfc/rfc4034.html): §2 DNSKEY (§2.1.1 flags, §2.1.2 protocol), §3 RRSIG, §4 NSEC, §5 DS, Appendix B key tag
- [RFC 4035](https://www.rfc-editor.org/rfc/rfc4035.html): §3.2 the DO, CD and AD bits, §5.3.1 the signature's time window, §5.5 failed validation
- [RFC 5155](https://www.rfc-editor.org/rfc/rfc5155.html) (March 2008): NSEC3, hashed names against zone enumeration
- [RFC 9276](https://www.rfc-editor.org/rfc/rfc9276.html) (August 2022, BCP 236): §3.1 iterations 0 and no salt, §3.2 what validators may do
- [RFC 9904](https://www.rfc-editor.org/rfc/rfc9904.html) (November 2025, obsoletes RFC 8624): §3 algorithm recommendations, §4 DS digest recommendations, moved to the IANA registry
- [IANA: DNSSEC algorithm numbers](https://www.iana.org/assignments/dns-sec-alg-numbers/dns-sec-alg-numbers.xhtml): the registry RFC 9904 points to
- [RFC 6781](https://www.rfc-editor.org/rfc/rfc6781.html) (December 2012): §3.1 KSK and ZSK, §4.1.1.1 pre-publish, §4.1.1.2 double-signature, §4.1.2 KSK rollovers
- [RFC 7583](https://www.rfc-editor.org/rfc/rfc7583.html) (October 2015): §3.2 ZSK and §3.3 KSK rollover timelines (double-KSK, double-DS)
- [RFC 7344](https://www.rfc-editor.org/rfc/rfc7344.html) (September 2014) and [RFC 8078](https://www.rfc-editor.org/rfc/rfc8078.html) (March 2017): CDS and CDNSKEY; §4 the delete request
- [RFC 1035](https://www.rfc-editor.org/rfc/rfc1035.html): §4.2.1 the 512-byte limit for answers over UDP
- [RFC 5011](https://www.rfc-editor.org/rfc/rfc5011.html): automated updates of trust anchors
- [RFC 5074](https://www.rfc-editor.org/rfc/rfc5074.html) (November 2007): §1 DNSSEC Lookaside Validation, and the collection of preconfigured trust anchors an unsigned root forced on validators (Keys and the chain of trust, fold)
- [IANA: Root DNSSEC launch status updates](https://www.iana.org/archive/root-dnssec-launch/launch-status-updates): the deliberately unvalidatable root zone and its unusable keys, the thirteen root servers' switch dates from 27 January to 5 May 2010, the signed root and trust anchor on 15 July 2010 (Keys and the chain of trust, fold)
- [IANA: The root zone is now signed](https://www.iana.org/news/2010/root-zone-now-signed) (15 July 2010): the announcement (Keys and the chain of trust, fold)
- [ICANN: End of life notice for the Interim Trust Anchor Repository](https://www.icann.org/en/announcements/details/end-of-life-notice-for-interim-trust-anchor-repository-itar-4-11-2010-en) (4 November 2010): the interim repository's purpose, its start in 2009, over a hundred listing requests for dozens of TLDs, retirement in January 2011 (Keys and the chain of trust, fold)
- [ICANN: Root zone KSK rollover](https://www.icann.org/resources/pages/ksk-rollover): KSK-2024, key tag 38696, signing since 11 October 2026
- [DNS Flag Day 2020](https://www.dnsflagday.net/2020/): the 1232-byte EDNS buffer size
- [RFC 6605](https://www.rfc-editor.org/rfc/rfc6605.html): §4 an ECDSA signature is r | s, 32 octets each for P-256, and the key is the curve point x | y (why signed answers got big)
- [RFC 8080](https://www.rfc-editor.org/rfc/rfc8080.html): §3 an Ed25519 public key is 32 bytes, §4 its signature is 64 (why signed answers got big)
- [NIST SP 800-81 Rev. 3](https://csrc.nist.gov/pubs/sp/800/81/r3/final) (March 2026): §3.7.1 TTLs, §3.8 Table 1 and key considerations, §3.8.2 validity periods, §3.8.3 NSEC and NSEC3, §3.8.7 time, §4.2.5 and §4.2.6 validation and trust anchors
- [BIND 9.18: DNSSEC guide](https://bind9.readthedocs.io/en/v9.18.41/dnssec-guide.html): rollover methods used by automatic signing
- [Unbound: unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): `val-log-level`, `val-permissive-mode`, trust anchors
- [APNIC: DNSSEC validation statistics](https://stats.labs.apnic.net/dnssec): validation rates by country and network
- D. Atkins and R. Austein, [RFC 3833, Threat Analysis of the Domain Name System](https://www.rfc-editor.org/rfc/rfc3833.html), August 2004: §1 the 1993 meeting, §2.1 why messages aren't protected one by one, §3 the weaknesses of DNSSEC (why sign the data)
- D. Eastlake and C. Kaufman, [RFC 2065](https://www.rfc-editor.org/rfc/rfc2065.html), January 1997, and D. Eastlake, [RFC 2535](https://www.rfc-editor.org/rfc/rfc2535.html), March 1999: the first two versions of DNSSEC (why sign the data)
- O. Gudmundsson, [RFC 3658, Delegation Signer Resource Record](https://www.rfc-editor.org/rfc/rfc3658.html), December 2003: §1 the trouble with the parent signing the child's keys, §2.1 the DS model (DS)
- [RFC 3757](https://www.rfc-editor.org/rfc/rfc3757.html) (April 2004): §1 why the Secure Entry Point flag was added (DNSKEY)
- [RFC 6891 §1](https://www.rfc-editor.org/rfc/rfc6891.html#section-1): why DNS needed EDNS (why signed answers got big)
- [RFC 6781 §5](https://www.rfc-editor.org/rfc/rfc6781.html#section-5): signing is separated from answering, hence records for names that don't exist (why sign the data)
- [RFC 8914 §4.7](https://www.rfc-editor.org/rfc/rfc8914.html#section-4.7): the optional Extended DNS Error code for bogus data (Validation states)
- [RFC 9276](https://www.rfc-editor.org/rfc/rfc9276.html): §2.4 salt and §3.1 publisher advice (NSEC3)
